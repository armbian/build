#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
"""Attach a recovery payload to an Elish Android v0 boot image."""
import argparse
import hashlib
from pathlib import Path
import struct
import sys
import zlib

PAGE_SIZE = 4096
MAX_IMAGE_SIZE = 128 * 1024 * 1024
ELISH_COMPATIBLES = {b"xiaomi,elish", b"xiaomi,elish-boe", b"xiaomi,elish-csot"}


def align(size, boundary):
    return (size + boundary - 1) // boundary * boundary


def boot_image_id(kernel, ramdisk):
    digest = hashlib.sha1()
    for part in (kernel, ramdisk, b""):
        digest.update(part)
        digest.update(struct.pack("<I", len(part)))
    return digest.digest().ljust(32, b"\0")


def root_compatibles(dtb):
    if len(dtb) < 40:
        return []
    magic, size, structure, strings, _, _, _, _, strings_size, structure_size = (
        struct.unpack_from(">10I", dtb)
    )
    if (magic != 0xd00dfeed or size != len(dtb) or
            structure + structure_size > size or strings + strings_size > size):
        return []
    nodes = dtb[structure:structure + structure_size]
    names = dtb[strings:strings + strings_size]
    # The root node starts with FDT_BEGIN_NODE and an empty name.
    if not nodes.startswith(b"\x00\x00\x00\x01\x00\x00\x00\x00"):
        return []
    offset = 8
    while offset + 4 <= len(nodes):
        token, = struct.unpack_from(">I", nodes, offset)
        offset += 4
        if token == 4:  # FDT_NOP
            continue
        if token != 3 or offset + 8 > len(nodes):  # FDT_PROP
            break
        length, name = struct.unpack_from(">II", nodes, offset)
        offset += 8
        if offset + length > len(nodes):
            break
        if names.startswith(b"compatible\0", name):
            return nodes[offset:offset + length].split(b"\0")
        offset += align(length, 4)
    return []


def read_boot_image(path):
    with open(path, "rb") as image_file:
        image = image_file.read(MAX_IMAGE_SIZE + 1)
    if len(image) > MAX_IMAGE_SIZE:
        raise ValueError("Boot image exceeds the 128 MiB budget")
    if len(image) < PAGE_SIZE or image[:8] != b"ANDROID!":
        raise ValueError("Expected an Android boot image")
    kernel_size, kernel_address, ramdisk_size, ramdisk_address, second_size, _, tags_address, page_size, header_version = (
        struct.unpack_from("<9I", image, 8)
    )
    if page_size != PAGE_SIZE or header_version != 0 or second_size:
        raise ValueError("Expected header v0, 4096-byte pages and no second stage")
    if kernel_address != 0x8000 or tags_address != 0x100 or (ramdisk_size and ramdisk_address != 0x1000000):
        raise ValueError("Unexpected Elish boot image load addresses")
    ramdisk_start = PAGE_SIZE + align(kernel_size, PAGE_SIZE)
    if not kernel_size or len(image) != ramdisk_start + align(ramdisk_size, PAGE_SIZE):
        raise ValueError("Android boot image size does not match its header")
    kernel = image[PAGE_SIZE:PAGE_SIZE + kernel_size]
    ramdisk = image[ramdisk_start:ramdisk_start + ramdisk_size]
    if image[576:608] != boot_image_id(kernel, ramdisk):
        raise ValueError("Android boot image checksum mismatch")

    # Elish images append the board DTB to the gzip-compressed U-Boot binary.
    gzip = zlib.decompressobj(16 + zlib.MAX_WBITS)
    gzip.decompress(kernel, 16 * 1024 * 1024)
    if not gzip.eof or ELISH_COMPATIBLES.isdisjoint(root_compatibles(gzip.unused_data)):
        raise ValueError("Expected a U-Boot payload with an Elish device tree")
    return bytearray(image[:PAGE_SIZE]), kernel


def bundle(base, recovery, output, *, fastboot=False):
    header, kernel = read_boot_image(base)
    payload = Path(recovery).read_bytes()
    if fastboot:
        if len(payload) < 4096 or payload[:2] != b"MZ":
            raise ValueError("Expected a recovery UKI")
        header[64:576] = b"elish.fastboot_recovery=1".ljust(512, b"\0")
        header[608:1632] = bytes(1024)
    else:
        if len(payload) < 40 or payload[:4] != b"\xd0\x0d\xfe\xed":
            raise ValueError("Expected a recovery FIT")
        if struct.unpack_from(">I", payload, 4)[0] != len(payload):
            raise ValueError("Recovery FIT size mismatch")
    struct.pack_into("<II", header, 16, len(payload), 0x01000000)
    header[576:608] = boot_image_id(kernel, payload)
    result = header + kernel + bytes(-len(kernel) % PAGE_SIZE)
    result += payload + bytes(-len(payload) % PAGE_SIZE)
    if len(result) > MAX_IMAGE_SIZE:
        raise ValueError("Recovery boot image exceeds the 128 MiB budget")
    Path(output).write_bytes(result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--uki", "--fastboot", dest="uki", action="store_true",
                      help="Bundle a recovery UKI for RAM and slot boot")
    mode.add_argument("--verify", action="store_true", help="Validate an Elish boot image")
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
            bundle(args.base, args.recovery, args.output, fastboot=args.uki)
    except (ValueError, OSError, zlib.error) as error:
        sys.exit(str(error))
