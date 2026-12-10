"""Draws the placeholder app icon (1024x1024, no transparency, as iOS requires).

Run:  python tools/make_icon.py
"""
from pathlib import Path
from PIL import Image, ImageDraw

SIZE = 1024
OUT = Path(__file__).resolve().parent.parent / "Sunlo/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

TOP = (244, 146, 84)     # warm saffron
BOTTOM = (178, 58, 22)   # deep burnt orange

# Vertical gradient background
img = Image.new("RGB", (SIZE, SIZE))
px = img.load()
for y in range(SIZE):
    t = y / (SIZE - 1)
    row = tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3))
    for x in range(SIZE):
        px[x, y] = row

# Draw at 4x and scale down for smooth edges
S = 4
layer = Image.new("L", (SIZE * S, SIZE * S), 0)
d = ImageDraw.Draw(layer)

# A symmetric sound wave of rounded bars
heights = [0.16, 0.30, 0.48, 0.30, 0.62, 0.30, 0.48, 0.30, 0.16]
bar_w = 52 * S
gap = 34 * S
total = len(heights) * bar_w + (len(heights) - 1) * gap
x0 = (SIZE * S - total) // 2
cy = SIZE * S // 2
for i, h in enumerate(heights):
    half = int(h * SIZE * S / 2)
    x = x0 + i * (bar_w + gap)
    d.rounded_rectangle([x, cy - half, x + bar_w, cy + half], radius=bar_w // 2, fill=255)

mask = layer.resize((SIZE, SIZE), Image.LANCZOS)
img.paste((255, 247, 240), (0, 0), mask)

OUT.parent.mkdir(parents=True, exist_ok=True)
img.save(OUT, "PNG")
print(f"Saved {OUT}")
