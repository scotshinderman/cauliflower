"""Compare the archived shoulder and its independently animated rim at matching frames."""
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageChops

original, independent = map(Path, sys.argv[1:3])
titles = sys.argv[3:] or ["Original shoulder", "Independent rim and crest"]
if len(titles) != 2:
    raise ValueError("Supply both shot titles")
frames = []
for i in range(25):
    pair = Image.new("RGB", (920, 364), "#18232e")
    draw = ImageDraw.Draw(pair)
    images = []
    for column, (directory, title) in enumerate(zip((original, independent), titles)):
        with Image.open(directory / f"frame-{i}.pfm.ppm") as image:
            crop = image.crop((110, 15, 570, 351))
        images.append(crop)
        pair.paste(crop, (column * 460, 28))
        draw.text((column * 460 + 10, 8), title)
    peak_difference = max(hi for _, hi in ImageChops.difference(*images).getextrema())
    if (i == 0 and peak_difference > 1) or (i >= 8 and peak_difference < 2):
        raise ValueError(f"Unexpected image difference at frame {i}")
    frames.append(pair)
frames[0].save(independent / "comparison.webp", save_all=True, append_images=frames[1:],
               duration=[110] * 24 + [700], loop=0, quality=95)
sheet = Image.new("RGB", (920, 1092))
for row, idx in enumerate((0, 14, 24)):
    sheet.paste(frames[idx], (0, 364 * row))
sheet.save(independent / "comparison.png")
