#!/usr/bin/env python3
"""Generate a crisp 1024x1024 PNG AppIcon for AntigravityRemote using Python stdlib only."""
import math
import os
import struct
import zlib

SIZE = 1024


def clamp(v: float) -> int:
    return max(0, min(255, int(round(v))))


def blend(bg, fg, alpha: float):
    a = max(0.0, min(1.0, alpha))
    return (
        bg[0] * (1.0 - a) + fg[0] * a,
        bg[1] * (1.0 - a) + fg[1] * a,
        bg[2] * (1.0 - a) + fg[2] * a,
    )


def dist_to_segment(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    dx, dy = bx - ax, by - ay
    denom = dx * dx + dy * dy
    if denom == 0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / denom))
    proj_x = ax + t * dx
    proj_y = ay + t * dy
    return math.hypot(px - proj_x, py - proj_y)


def render_icon(path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw = bytearray()
    cx, cy = SIZE * 0.5, SIZE * 0.5

    # Stylized Antigravity chevron / A-orbit geometry
    top = (cx, SIZE * 0.21)
    left = (SIZE * 0.26, SIZE * 0.77)
    right = (SIZE * 0.74, SIZE * 0.77)
    bar_l = (SIZE * 0.37, SIZE * 0.59)
    bar_r = (SIZE * 0.63, SIZE * 0.59)
    stroke_r = SIZE * 0.048

    for y in range(SIZE):
        raw.append(0)  # PNG filter type 0
        ny = y / float(SIZE - 1)
        for x in range(SIZE):
            nx = x / float(SIZE - 1)

            # Deep space midnight -> indigo gradient
            r = 10.0 + 18.0 * nx + 14.0 * ny
            g = 14.0 + 22.0 * (1.0 - ny) + 12.0 * nx
            b = 34.0 + 48.0 * (1.0 - ny * 0.5) + 26.0 * nx

            # Soft radial nebula glow behind emblem
            d_center = math.hypot(x - cx, y - cy) / SIZE
            glow = math.exp(-d_center * d_center * 8.5)
            r, g, b = blend((r, g, b), (56.0, 148.0, 255.0), glow * 0.42)

            # Outer subtle orbital ring
            ring_dist = abs(math.hypot((x - cx) * 0.92, (y - cy) * 1.15) - SIZE * 0.36)
            if ring_dist < 14.0:
                ring_alpha = max(0.0, 1.0 - ring_dist / 14.0) ** 1.6 * 0.45
                r, g, b = blend((r, g, b), (94.0, 234.0, 212.0), ring_alpha)

            # Main Antigravity 'A' chevron segments
            d1 = dist_to_segment(x, y, top[0], top[1], left[0], left[1])
            d2 = dist_to_segment(x, y, top[0], top[1], right[0], right[1])
            d3 = dist_to_segment(x, y, bar_l[0], bar_l[1], bar_r[0], bar_r[1])
            d_min = min(d1, d2, d3)

            if d_min < stroke_r + 18.0:
                # Cyan-to-violet halo
                halo = max(0.0, 1.0 - max(0.0, d_min - stroke_r) / 18.0)
                r, g, b = blend((r, g, b), (96.0, 210.0, 255.0), halo * 0.35)

            if d_min < stroke_r + 1.5:
                aa = max(0.0, min(1.0, (stroke_r + 1.5 - d_min) / 3.0))
                fg = (
                    225.0 + 30.0 * (1.0 - ny),
                    245.0 - 20.0 * ny,
                    255.0,
                )
                r, g, b = blend((r, g, b), fg, aa)

            # Floating satellite dot (symbolizing remote relay link)
            d_dot = math.hypot(x - SIZE * 0.74, y - SIZE * 0.27)
            if d_dot < 34.0:
                dot_aa = max(0.0, min(1.0, (34.0 - d_dot) / 3.0))
                r, g, b = blend((r, g, b), (52.0, 211.0, 153.0), dot_aa)

            raw.append(clamp(r))
            raw.append(clamp(g))
            raw.append(clamp(b))

    def png_chunk(chunk_type: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    png_bytes = (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", idat)
        + png_chunk(b"IEND", b"")
    )
    with open(path, "wb") as fp:
        fp.write(png_bytes)
    print(f"Generated AppIcon: {path} ({len(png_bytes)} bytes)")


if __name__ == "__main__":
    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "AntigravityRemote",
        "Assets.xcassets",
        "AppIcon.appiconset",
        "AppIcon.png",
    )
    render_icon(out)
