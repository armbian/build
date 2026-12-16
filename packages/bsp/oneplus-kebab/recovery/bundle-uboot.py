#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
"""Add a recovery UKI to the ramdisk section of the Kebab boot image."""

import argparse
import hashlib
from pathlib import Path
import struct
import sys


PAGE_SIZE = 4096
HEADER_SIZE = 1660
MAX_IMAGE_SIZE = 128 * 1024 * 1024
RAMDISK_ADDRESS = 0x02000000
RECOVERY_CMDLINE = b"kebab.fastboot_recovery=1"


def align(size):
    return (size + PAGE_SIZE - 1) // PAGE_SIZE * PAGE_SIZE


def bundle(base, recovery, output):
    image = Path(base).read_bytes()
    payload = Path(recovery).read_bytes()
    if len(image) < PAGE_SIZE or image[:8] != b"ANDROID!":
        raise ValueError("Expected an Android boot image")
    kernel_size, _, ramdisk_size, _, second_size = struct.unpack_from("<5I", image, 8)
    page_size, version = struct.unpack_from("<2I", image, 36)
    dtbo_size, dtbo_offset, header_size, dtb_size, dtb_address = struct.unpack_from(
        "<IQIIQ", image, 1632
    )
    if version != 2 or page_size != PAGE_SIZE or header_size != HEADER_SIZE:
        raise ValueError("Expected a v2 header with 4096-byte pages")
    if not kernel_size or not dtb_size or ramdisk_size or second_size or dtbo_size or dtbo_offset:
        raise ValueError("Expected a loader with a kernel and a separate DTB")
    dtb_offset = PAGE_SIZE + align(kernel_size)
    if dtb_offset + align(dtb_size) != len(image):
        raise ValueError("Invalid boot image section lengths")
    if not dtb_address or dtb_address + align(dtb_size) > RAMDISK_ADDRESS:
        raise ValueError("The ABL DTB overlaps the recovery load address")
    if len(payload) < PAGE_SIZE or payload[:2] != b"MZ":
        raise ValueError("Expected a recovery UKI")
    if len(image) + align(len(payload)) > MAX_IMAGE_SIZE:
        raise ValueError("Bundled boot image exceeds 128 MiB")

    kernel = image[PAGE_SIZE:PAGE_SIZE + kernel_size]
    dtb = image[dtb_offset:dtb_offset + dtb_size]
    if kernel[:2] != b"\x1f\x8b" or dtb[:4] != b"\xd0\x0d\xfe\xed":
        raise ValueError("Expected a gzip loader and an ABL DTB")

    header = bytearray(image[:PAGE_SIZE])
    struct.pack_into("<II", header, 16, len(payload), RAMDISK_ADDRESS)
    header[64:576] = RECOVERY_CMDLINE.ljust(512, b"\0")
    header[608:1632] = bytes(1024)
    digest = hashlib.sha1()
    for section in (kernel, payload, b"", b"", dtb):
        digest.update(section)
        digest.update(struct.pack("<I", len(section)))
    header[576:608] = digest.digest().ljust(32, b"\0")

    with Path(output).open("wb") as outfile:
        outfile.write(header)
        outfile.write(image[PAGE_SIZE:dtb_offset])
        outfile.write(payload)
        outfile.write(bytes(align(len(payload)) - len(payload)))
        outfile.write(image[dtb_offset:])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("recovery")
    parser.add_argument("output")
    args = parser.parse_args()
    try:
        bundle(args.base, args.recovery, args.output)
    except (ValueError, OSError) as error:
        sys.exit(str(error))
