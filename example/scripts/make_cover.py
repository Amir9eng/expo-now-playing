"""Draws the example's cover art (assets/cover.png): a gradient with concentric rings, like a record."""
import sys
from PIL import Image, ImageDraw

SIZE = 600
out = sys.argv[1] if len(sys.argv) > 1 else "assets/cover.png"

image = Image.new("RGB", (SIZE, SIZE))
pixels = image.load()
for y in range(SIZE):
    for x in range(SIZE):
        t = (x + y) / (2 * SIZE)
        pixels[x, y] = (int(255 * (1 - t) + 88 * t), int(45 * (1 - t) + 86 * t), int(85 * (1 - t) + 214 * t))

draw = ImageDraw.Draw(image)
center = SIZE // 2
for radius in range(250, 40, -30):
    draw.ellipse([center - radius, center - radius, center + radius, center + radius], outline=(255, 255, 255), width=3)
draw.ellipse([center - 40, center - 40, center + 40, center + 40], fill=(255, 255, 255))
image.save(out, optimize=True)
print("wrote", out)
