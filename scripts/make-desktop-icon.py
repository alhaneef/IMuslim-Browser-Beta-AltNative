#!/usr/bin/env python3
"""make-desktop-icon.py — generate the AltNative desktop icon (pure Python).

BismiLLAH Ar-Rahman Ar-Raheem.

Produces icons/imuslim.png: a deep-green rounded square with a white crescent
moon and star, drawn with plain math into a raw RGBA pixel buffer and encoded
as PNG with zlib (no third-party imaging dependency). This is a fresh asset
authored for the AltNative edition.

Usage: make-desktop-icon.py [SIZE] [OUT]
  defaults: 512  desktop/icons/imuslim.png
"""

import math
import struct
import sys
import zlib


def write_png(width, height, pixels, out_path):
    """pixels: list of rows, each row a list of (r, g, b, a) tuples."""
    raw = bytearray()
    for row in pixels:
        raw.append(0)  # filter: none
        for (r, g, b, a) in row:
            raw.extend((r, g, b, a))
    def chunk(tag, data):
        payload = struct.pack(">I", len(data)) + tag + data
        payload += struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        return payload
    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", header)
           + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
           + chunk(b"IEND", b""))
    with open(out_path, "wb") as handle:
        handle.write(png)


def inside_rounded_square(x, y, size, radius):
    """True when (x, y) lies inside the rounded square [0,size)^2."""
    if x < 0 or y < 0 or x >= size or y >= size:
        return False
    rx = min(x, size - 1 - x)
    ry = min(y, size - 1 - y)
    if rx >= radius or ry >= radius:
        return True
    dx = radius - rx
    dy = radius - ry
    return dx * dx + dy * dy <= radius * radius


def inside_circle(x, y, cx, cy, r):
    dx = x - cx
    dy = y - cy
    return dx * dx + dy * dy <= r * r


def inside_star(x, y, cx, cy, outer_r, inner_r, points, rotation):
    """Point-in-star via the standard polygon ray test over star vertices."""
    vertices = []
    for i in range(points * 2):
        radius = outer_r if i % 2 == 0 else inner_r
        angle = rotation + math.pi * i / points
        vertices.append((cx + radius * math.sin(angle), cy - radius * math.cos(angle)))
    inside = False
    j = len(vertices) - 1
    for i in range(len(vertices)):
        xi, yi = vertices[i]
        xj, yj = vertices[j]
        if ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi) + xi):
            inside = not inside
        j = i
    return inside


def main():
    size = int(sys.argv[1]) if len(sys.argv) > 1 else 512
    out = sys.argv[2] if len(sys.argv) > 2 else "desktop/icons/imuslim.png"

    deep_green = (18, 64, 47, 255)       # #12402F — the edition's green
    white = (244, 239, 230, 255)         # #F4EFE6 — parchment white
    radius = int(size * 0.18)

    cx = size * 0.50
    cy = size * 0.50
    outer_r = size * 0.30
    cut_r = size * 0.24
    cut_cx = size * 0.62                 # cut circle offset -> crescent opening right
    cut_cy = size * 0.44

    star_cx = size * 0.66
    star_cy = size * 0.50
    star_outer = size * 0.09
    star_inner = size * 0.036

    rows = []
    for y in range(size):
        row = []
        for x in range(size):
            if not inside_rounded_square(x, y, size, radius):
                row.append((0, 0, 0, 0))
                continue
            in_crescent = inside_circle(x, y, cx, cy, outer_r) and not inside_circle(x, y, cut_cx, cut_cy, cut_r)
            in_star = inside_star(x, y, star_cx, star_cy, star_outer, star_inner, 5, 0.0)
            row.append(white if (in_crescent or in_star) else deep_green)
        rows.append(row)

    write_png(size, size, rows, out)
    print("icon written: %s (%dx%d)" % (out, size, size))


if __name__ == "__main__":
    main()
