#!/usr/bin/env python3
"""Generate GridCam AppIcon1024.png with stdlib only.

Design H "Aperture Neon" (pilihan user 2026-12-28): latar teal gelap,
outline grid 2x3 neon, diafragma kamera di tengah.
Usage: make_icon.py <output.png>
"""
import math
import struct
import sys
import zlib

SIZE = 1024
BG = (6, 24, 28)
NEON = (0, 230, 215)
GRID = (0, 200, 190)
DISC = (8, 34, 40)
WHITE = (255, 255, 255)

MARGIN = 110
TOP = 110
GRID_W = SIZE - 2 * MARGIN
GRID_H = SIZE - TOP - MARGIN
CELL_W = GRID_W / 2
CELL_H = GRID_H / 3
CX = CY = SIZE / 2
DISC_R = 230


def rounded_rect_dist(x, y, x0, y0, x1, y1, r):
    """Jarak bertanda ke tepi rounded-rect (negatif di dalam)."""
    cx = (x0 + x1) / 2
    cy = (y0 + y1) / 2
    hx = (x1 - x0) / 2 - r
    hy = (y1 - y0) / 2 - r
    qx = abs(x - cx) - hx
    qy = abs(y - cy) - hy
    ax = max(qx, 0.0)
    ay = max(qy, 0.0)
    return math.hypot(ax, ay) + min(max(qx, qy), 0.0) - r


def segment_dist(x, y, x1, y1, x2, y2):
    dx = x2 - x1
    dy = y2 - y1
    length2 = dx * dx + dy * dy
    t = 0.0 if length2 == 0 else max(0.0, min(1.0, ((x - x1) * dx + (y - y1) * dy) / length2))
    px = x1 + t * dx
    py = y1 + t * dy
    return math.hypot(x - px, y - py)


BLADES = []
for k in range(6):
    a1 = math.radians(k * 60 + 15)
    a2 = math.radians(k * 60 + 95)
    BLADES.append((
        CX + 205 * math.cos(a1), CY + 205 * math.sin(a1),
        CX + 95 * math.cos(a2), CY + 95 * math.sin(a2),
    ))


def pixel(x, y):
    # Cakram diafragma di atas grid.
    dist_center = math.hypot(x - CX, y - CY)
    if dist_center <= DISC_R + 8:
        if abs(dist_center - DISC_R) <= 8:
            return NEON
        if abs(dist_center - 70) <= 6:
            return WHITE
        for x1, y1, x2, y2 in BLADES:
            if segment_dist(x, y, x1, y1, x2, y2) <= 8:
                return NEON
        return DISC

    # Outline sel grid 2x3.
    if MARGIN <= x < MARGIN + GRID_W and TOP <= y < TOP + GRID_H:
        col = int((x - MARGIN) // CELL_W)
        row = int((y - TOP) // CELL_H)
        x0 = MARGIN + col * CELL_W + 8
        y0 = TOP + row * CELL_H + 8
        x1 = MARGIN + (col + 1) * CELL_W - 8
        y1 = TOP + (row + 1) * CELL_H - 8
        if abs(rounded_rect_dist(x, y, x0, y0, x1, y1, 26)) <= 4.5:
            return GRID
    return BG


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
