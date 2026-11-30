#!/usr/bin/env python3
"""Hashmark icon master: a Didone-style navy "#" on a white macOS squircle.

Writes art/icon/hashmark-icon.svg (master, 1024 pt canvas, Apple macOS icon grid:
824 pt tile inset 100 pt) and art/icon/hashmark-icon-small.svg (crossbars 1.5x
thicker, used for the 16 and 32 px sizes so they don't disappear).
"""
import math, os, sys

NAVY = "#13284B"
CANVAS = 1024
TILE = 824
INSET = (CANVAS - TILE) / 2  # 100

def squircle(cx, cy, size, n=5.0, points=360):
    """Superellipse |x|^n + |y|^n = r^n, a close match for Apple's continuous-corner icon shape."""
    r = size / 2
    pts = []
    for i in range(points):
        t = 2 * math.pi * i / points
        c, s = math.cos(t), math.sin(t)
        x = cx + r * math.copysign(abs(c) ** (2 / n), c)
        y = cy + r * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{x:.2f},{y:.2f}")
    return "M" + " L".join(pts) + " Z"

def glyph(bar_scale=1.0):
    """The '#': two thick slanted stems with wedge terminals and two thin crossbars."""
    top, bottom = 268.0, 756.0          # ~59% of the tile height
    height = bottom - top
    mid = (top + bottom) / 2
    k = 0.27                            # slant: x shift per unit of height (≈15°)
    stem = 66.0                         # stem width (horizontal)
    wedge = stem * 0.2                  # terminals cut on a slight upward slope
    gap = 176.0                         # distance between stem centres
    bar = 19.5 * bar_scale              # crossbars: thin but not hairline (high contrast)
    reach = 88.0                        # how far the bars extend past the stems
    bars_y = [top + 0.335 * height, top + 0.655 * height]

    def edge(center, y, side):          # x of a stem edge at height y
        return center + k * (mid - y) + side * stem / 2

    def stem_path(c):
        p = [(edge(c, top + wedge, -1), top + wedge), (edge(c, top, 1), top),
             (edge(c, bottom - wedge, 1), bottom - wedge), (edge(c, bottom, -1), bottom)]
        return p

    def bar_path(y, left_c, right_c):
        y0, y1 = y - bar / 2, y + bar / 2
        return [(edge(left_c, y0, -1) - reach, y0), (edge(right_c, y0, 1) + reach, y0),
                (edge(right_c, y1, 1) + reach, y1), (edge(left_c, y1, -1) - reach, y1)]

    left, right = -gap / 2, gap / 2
    shapes = [stem_path(left), stem_path(right)] + [bar_path(y, left, right) for y in bars_y]
    # Optical centring: centre the ink's bounding box on the tile, nudged up slightly
    # (the eye reads a shape as low when it is mathematically centred).
    xs = [x for s in shapes for x, _ in s]
    ys = [y for s in shapes for _, y in s]
    dx = CANVAS / 2 - (min(xs) + max(xs)) / 2
    dy = CANVAS / 2 - (min(ys) + max(ys)) / 2 - 6
    return ["M" + " L".join(f"{x + dx:.2f},{y + dy:.2f}" for x, y in s) + " Z" for s in shapes]

def svg(bar_scale):
    tile = squircle(CANVAS / 2, CANVAS / 2, TILE)
    ink = "\n    ".join(f'<path d="{d}"/>' for d in glyph(bar_scale))
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" viewBox="0 0 {CANVAS} {CANVAS}">
  <defs>
    <linearGradient id="paper" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#F1F3F7"/>
    </linearGradient>
    <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
      <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.28"/>
    </filter>
  </defs>
  <path d="{tile}" fill="url(#paper)" filter="url(#shadow)"/>
  <path d="{tile}" fill="none" stroke="#000" stroke-opacity="0.08" stroke-width="2"/>
  <g fill="{NAVY}">
    {ink}
  </g>
</svg>
'''

def small_master(size):
    """Hand-tuned, pixel-snapped masters for 16 and 32 px.

    Coordinates are whole pixels on the target grid so crossbars land exactly on
    pixel rows; crossbars are ~2x heavier and stems are never hairlines; the '#'
    fills about 70% of the squircle.
    """
    if size == 16:
        tile_inset = 1.5                      # 13 px tile (Apple grid: 12.9 px)
        top, bottom = 3, 12                   # 9 px tall glyph (~70% of 13)
        stems = [((7, 9), (5, 7)), ((10, 12), (8, 10))]  # (top x0,x1), (bottom x0,x1): 2 px stems
        bars = [(5, 6, 4, 13), (9, 10, 3, 12)]            # (y0, y1, x0, x1): 1 px rows
        wedge = 0
    else:
        tile_inset = 3                        # 26 px tile (Apple grid: 25.75 px)
        top, bottom = 7, 25                   # 18 px tall glyph (~70% of 26)
        stems = [((13, 17), (9, 13)), ((20, 24), (16, 20))]  # 4 px stems
        bars = [(11, 13, 8, 27), (18, 20, 6, 25)]             # 2 px rows
        wedge = 1
    paths = []
    for (t0, t1), (b0, b1) in stems:
        paths.append(f"M{t0},{top + wedge} L{t1},{top} L{b1},{bottom - wedge} L{b0},{bottom} Z")
    for y0, y1, x0, x1 in bars:
        paths.append(f"M{x0},{y0} L{x1},{y0} L{x1},{y1} L{x0},{y1} Z")
    tile = squircle(size / 2, size / 2, size - 2 * tile_inset, points=180)
    ink = "\n    ".join(f'<path d="{d}"/>' for d in paths)
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}">
  <defs>
    <linearGradient id="paper" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#FFFFFF"/>
      <stop offset="1" stop-color="#F1F3F7"/>
    </linearGradient>
  </defs>
  <path d="{tile}" fill="url(#paper)"/>
  <path d="{tile}" fill="none" stroke="#000" stroke-opacity="0.12" stroke-width="{0.5 if size == 16 else 0.75}"/>
  <g fill="{NAVY}" shape-rendering="crispEdges">
    {ink}
  </g>
</svg>
'''

out = sys.argv[1] if len(sys.argv) > 1 else "art/icon"
os.makedirs(out, exist_ok=True)
open(os.path.join(out, "hashmark-icon.svg"), "w").write(svg(1.0))
open(os.path.join(out, "hashmark-icon-32.svg"), "w").write(small_master(32))
open(os.path.join(out, "hashmark-icon-16.svg"), "w").write(small_master(16))
old = os.path.join(out, "hashmark-icon-small.svg")
if os.path.exists(old):
    os.remove(old)
print("wrote", out)
