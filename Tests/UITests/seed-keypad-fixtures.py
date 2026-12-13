#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Create artificial archives in a fresh simulator's app Documents folder."""
import binascii
import struct
import sys
import zipfile
import zlib
from pathlib import Path


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", binascii.crc32(tag + data))


def tile(digit):
    header = struct.pack(">IIBBBBB", 32, 32, 8, 2, 0, 0, 0)
    scanline = b"\0" + bytes((20 * digit, 220 - 20 * digit, 144)) * 32
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(scanline * 32)) + chunk(b"IEND", b""))


if __name__ == "__main__":
    destination = Path(sys.argv[1])
    destination.mkdir(parents=True, exist_ok=True)
    for name in ("FacetSample.passthm", "FacetLocal.zip"):
        with zipfile.ZipFile(destination / name, "x", compression=zipfile.ZIP_DEFLATED) as archive:
            for digit in range(10):
                archive.writestr(f"Keys/other-{digit}---white.png", tile(digit))
    with (destination / "FacetBroken.passthm").open("xb") as broken:
        broken.write(b"invalid archive")
