#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
"""Attach a recovery UKI to the ramdisk section of a Kebab boot image."""

import argparse
import hashlib
from pathlib import Path
import struct
import sys
import zlib


PAGE_SIZE = 4096
HEADER_SIZE = 1660
MAX_IMAGE_SIZE = 128 * 1024 * 1024
RAMDISK_ADDRESS = 0x02000000
DTB_ADDRESS = 0x01F00000
RECOVERY_CMDLINE = b"kebab.fastboot_recovery=1"
KEBAB_COMPATIBLES = {b"oneplus,kebab"}


def align(size, boundary=PAGE_SIZE):
    return (size + boundary - 1) // boundary * boundary


def boot_image_id(kernel, ramdisk, dtb):
    digest = hashlib.sha1()
    for part in (kernel, ramdisk, b"", b"", dtb):
        digest.update(part)
        digest.update(struct.pack("<I", len(part)))
    return digest.digest().ljust(32, b"\0")


def fdt_root_properties(dtb):
    if len(dtb) < 40:
        raise ValueError("Truncated DTB")
    (
        magic,
        totalsize,
        off_struct,
        off_strings,
        _off_rsvmap,
        _version,
        _last_comp,
        _boot_cpuid,
        size_strings,
        size_struct,
    ) = struct.unpack_from(">10I", dtb, 0)
    if magic != 0xD00DFEED or totalsize != len(dtb):
        raise ValueError("Invalid DTB header")
    if off_struct + size_struct > totalsize or off_strings + size_strings > totalsize:
        raise ValueError("Invalid DTB offsets")
    strings = dtb[off_strings:off_strings + size_strings]
    end = off_struct + size_struct
    pos = off_struct
    depth = 0
    properties = {}
    while pos + 4 <= end:
        token = struct.unpack_from(">I", dtb, pos)[0]
        pos += 4
        if token == 1:  # FDT_BEGIN_NODE
            nul = dtb.find(b"\0", pos, end)
            if nul < 0:
                raise ValueError("Invalid DTB node")
            pos = align(nul + 1, 4)
            depth += 1
        elif token == 2:  # FDT_END_NODE
            depth -= 1
            if depth < 0:
                raise ValueError("Invalid DTB structure")
        elif token == 3:  # FDT_PROP
            if pos + 8 > end:
                raise ValueError("Truncated DTB property")
            length, nameoff = struct.unpack_from(">II", dtb, pos)
            pos += 8
            if nameoff >= len(strings):
                raise ValueError("Invalid DTB property name")
            nul = strings.find(b"\0", nameoff)
            if nul < 0:
                raise ValueError("Invalid DTB property name")
            name = strings[nameoff:nul]
            if pos + length > end:
                raise ValueError("Truncated DTB property value")
            value = dtb[pos:pos + length]
            pos = align(pos + length, 4)
            if depth == 1:
                properties[name] = value
        elif token == 4:  # FDT_NOP
            continue
        elif token == 9:  # FDT_END
            break
        else:
            raise ValueError("Invalid DTB token")
    return properties


def parse_image(image):
    if len(image) < PAGE_SIZE or image[:8] != b"ANDROID!":
        raise ValueError("Expected an Android boot image")
    if len(image) > MAX_IMAGE_SIZE:
        raise ValueError("Boot image exceeds the 128 MiB budget")
    (
        kernel_size,
        kernel_addr,
        ramdisk_size,
        ramdisk_addr,
        second_size,
        _second_addr,
        tags_addr,
        page_size,
        version,
    ) = struct.unpack_from("<9I", image, 8)
    dtbo_size, dtbo_offset, header_size, dtb_size, dtb_address = struct.unpack_from(
        "<IQIIQ", image, 1632
    )
    if version != 2 or page_size != PAGE_SIZE or header_size != HEADER_SIZE:
        raise ValueError("Expected a v2 header with 4096-byte pages")
    if second_size or dtbo_size or dtbo_offset:
        raise ValueError("Unsupported boot image sections")
    if not kernel_size or not dtb_size:
        raise ValueError("Expected a loader with a kernel and a separate DTB")
    if (
        kernel_addr != 0x8000
        or tags_addr != 0x100
        or dtb_address != DTB_ADDRESS
        or (ramdisk_size and ramdisk_addr != RAMDISK_ADDRESS)
    ):
        raise ValueError("Unexpected Kebab boot image load addresses")
    expected_size = PAGE_SIZE + align(kernel_size) + align(ramdisk_size) + align(dtb_size)
    if len(image) != expected_size:
        raise ValueError("Invalid boot image section lengths")
    return {
        "kernel_size": kernel_size,
        "ramdisk_size": ramdisk_size,
        "ramdisk_addr": ramdisk_addr,
        "dtb_size": dtb_size,
        "dtb_address": dtb_address,
    }


def validate_image(image):
    fields = parse_image(image)
    kernel_size = fields["kernel_size"]
    ramdisk_size = fields["ramdisk_size"]
    dtb_size = fields["dtb_size"]
    ramdisk_offset = PAGE_SIZE + align(kernel_size)
    dtb_offset = ramdisk_offset + align(ramdisk_size)
    kernel = image[PAGE_SIZE:PAGE_SIZE + kernel_size]
    ramdisk = image[ramdisk_offset:ramdisk_offset + ramdisk_size]
    dtb = image[dtb_offset:dtb_offset + dtb_size]
    if kernel[:2] != b"\x1f\x8b":
        raise ValueError("Expected a gzip compressed kernel")
    gzip = zlib.decompressobj(16 + zlib.MAX_WBITS)
    gzip.decompress(kernel, 16 * 1024 * 1024)
    if not gzip.eof:
        raise ValueError("Expected a gzip compressed kernel")
    if dtb[:4] != b"\xd0\x0d\xfe\xed":
        raise ValueError("Expected a flattened device tree in the DTB section")
    if image[576:608] != boot_image_id(kernel, ramdisk, dtb):
        raise ValueError("Android boot image checksum mismatch")
    root = fdt_root_properties(dtb)
    compatible = root.get(b"compatible", b"").rstrip(b"\0").split(b"\0")
    if KEBAB_COMPATIBLES.isdisjoint(compatible) or b"armbian,kebab-boot-dtb" not in root:
        raise ValueError("Expected a Kebab U-Boot DTB")
    if ramdisk_size:
        if ramdisk_size < PAGE_SIZE:
            raise ValueError("Invalid recovery ramdisk section")
        if ramdisk[:2] != b"MZ":
            raise ValueError("Expected a recovery UKI ramdisk")
        cmdline = image[64:576].split(b"\0", 1)[0]
        if RECOVERY_CMDLINE not in cmdline:
            raise ValueError("Unexpected recovery kernel command line")
        return "bundled"
    return "bare"


def read_boot_image(path):
    with open(path, "rb") as image_file:
        image = image_file.read(MAX_IMAGE_SIZE + 1)
    if len(image) > MAX_IMAGE_SIZE:
        raise ValueError("Boot image exceeds the 128 MiB budget")
    validate_image(image)
    return image


def bundle(base, recovery, output):
    image = read_boot_image(base)
    payload = Path(recovery).read_bytes()
    if validate_image(image) != "bare":
        raise ValueError("Expected a loader without a recovery ramdisk")
    if len(payload) < PAGE_SIZE or payload[:2] != b"MZ":
        raise ValueError("Expected a recovery UKI")
    fields = parse_image(image)
    kernel_size = fields["kernel_size"]
    dtb_size = fields["dtb_size"]
    dtb_offset = PAGE_SIZE + align(kernel_size)
    if len(image) + align(len(payload)) > MAX_IMAGE_SIZE:
        raise ValueError("Bundled boot image exceeds 128 MiB")

    kernel = image[PAGE_SIZE:PAGE_SIZE + kernel_size]
    dtb = image[dtb_offset:dtb_offset + dtb_size]
    header = bytearray(image[:PAGE_SIZE])
    struct.pack_into("<II", header, 16, len(payload), RAMDISK_ADDRESS)
    header[64:576] = RECOVERY_CMDLINE.ljust(512, b"\0")
    header[608:1632] = bytes(1024)
    header[576:608] = boot_image_id(kernel, payload, dtb)

    output_image = (
        bytes(header)
        + image[PAGE_SIZE:dtb_offset]
        + payload
        + bytes(align(len(payload)) - len(payload))
        + image[dtb_offset:]
    )
    if validate_image(output_image) != "bundled":
        raise ValueError("Bundled boot image is invalid")
    Path(output).write_bytes(output_image)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--uki", "--fastboot", dest="uki", action="store_true",
                      help="Bundle a recovery UKI for RAM and slot boot")
    mode.add_argument("--verify", action="store_true", help="Validate a Kebab boot image")
    parser.add_argument("base")
    parser.add_argument("recovery", nargs="?")
    parser.add_argument("output", nargs="?")
    args = parser.parse_args()
    try:
        if args.verify:
            if args.recovery is not None:
                parser.error("--verify takes only the image path")
            read_boot_image(args.base)
        else:
            if args.output is None:
                parser.error("bundling requires a recovery payload and output path")
            bundle(args.base, args.recovery, args.output)
    except (ValueError, OSError, zlib.error) as error:
        sys.exit(str(error))
