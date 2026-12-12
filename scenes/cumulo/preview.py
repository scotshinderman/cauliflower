"""Assemble the modeled cloud stages and motion from the cumulo executable."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

dest = Path(sys.argv[1])
def load(name):
    with Image.open(dest / f"{name}.pfm.ppm") as image:
        return image.copy()

frames = [load(f"frame-{i}") for i in range(25)]
assert all(a.tobytes() != b.tobytes() for a, b in zip(frames, frames[1:]))
frames[0].save(dest / "growth.webp", save_all=True, append_images=frames[1:],
               duration=[110]*24+[700], loop=0, quality=94)
stages = [("base", "Modeled bank and shoulder"), ("layer-1", "First displacement"),
          ("layer-2", "Second displacement"), ("frame-12", "Three layers and edge advection")]
sheet = Image.new("RGB", (1110, 648), "#18232e")
for i, (name, label) in enumerate(stages):
    x, y = i % 2 * 555, i // 2 * 324
    sheet.paste(load(name).resize((555, 300), Image.Resampling.LANCZOS), (x, y + 24))
    ImageDraw.Draw(sheet).text((x + 8, y + 6), label)
sheet.save(dest / "stages.png")
