#!/usr/bin/env python3
"""Generate MJR GridCam AppIcon1024.png with stdlib only.

Design: navy background, 2x3 photo grid, red banner strip on top.
Usage: make_icon.py <output.png>
"""
import struct
import sys
import zlib

SIZE = 1024
NAVY = (10, 35, 66)
RED = (220, 30, 45)
CELL = (235, 238, 242)
CELL_DARK = (180, 190, 205)
GAP = (255, 255, 255)


def pixel(x, y):
    # Red strip across the very top.
    if y < 46:
        return RED
    # Banner trapezoid hanging from top center.
    banner_top, banner_bottom = 0, 190
    if banner_top <= y < banner_bottom:
        t = (y - banner_top) / (banner_bottom - banner_top)
        half = 300 - int(70 * t)  # narrows toward the bottom
        if abs(x - SIZE // 2) <= half:
            # Red outline near the slanted/bottom edge.
            if abs(x - SIZE // 2) > half - 16 or y > banner_bottom - 18:
                return RED
            return NAVY
    # Grid area.
    margin = 92
    grid_top = 150
    grid_w = SIZE - 2 * margin
    grid_h = SIZE - grid_top - margin
    if margin <= x < margin + grid_w and grid_top <= y < grid_top + grid_h:
        col_w = grid_w // 2
        row_h = grid_h // 3
        col = (x - margin) // col_w
        row = (y - grid_top) // row_h
        lx = (x - margin) % col_w
        ly = (y - grid_top) % row_h
        if lx < 10 or ly < 10:
            return GAP
        return CELL if (col + row) % 2 == 0 else CELL_DARK
    return NAVY


def main():
    out = sys.argv[1]
    raw = bytearray()
    for y in range(SIZE):
        raw.append(0)  # filter: none
        for x in range(SIZE):
            raw.extend(pixel(x, y))

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        c += struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        return c

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(out, "wb") as f:
        f.write(png)
    print(f"wrote {out} ({len(png)} bytes)")


if __name__ == "__main__":
    main()
