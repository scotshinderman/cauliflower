"""Package the Metal renders and photo into one offline comparison page."""
import base64
import io
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

here = Path(__file__).resolve().parent
root, baseline, photo = map(Path, sys.argv[1:4])
assets = {}
# Optional user references stay in the local study, outside the source tree.
if len(sys.argv) > 4:
    for name in ("day", "rim"):
        raw = (Path(sys.argv[4]) / (name + ".png")).read_bytes()
        assets[name] = "data:image/png;base64," + base64.b64encode(raw).decode()


def filmic(path):
    with path.open("rb") as stream:
        assert stream.readline().strip() == b"PF"
        w, h = map(int, stream.readline().split())
        assert float(stream.readline()) == -1
        x = np.fromfile(stream, "<f4").reshape(h, w, 3)[::-1] * 1.5
    assert np.isfinite(x).all() and x.min() >= 0
    y = np.clip(x * (2.51*x + .03) / (x * (2.43*x + .59) + .14), 0, 1)
    rgb = np.where(y <= .0031308, 12.92*y, 1.055*y**(1/2.4) - .055)
    return Image.fromarray(np.round(rgb*255).astype("uint8"))


def add(name, image):
    buf = io.BytesIO()
    image.save(buf, "PNG")
    assets[name] = "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode()


def sheet(file, items, cols, w, h):
    font = ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", 17)
    canvas = Image.new("RGB", (cols*w, (h+37)*(len(items)//cols)), "#10151d")
    draw = ImageDraw.Draw(canvas)
    for i, (label, image) in enumerate(items):
        x, y = i % cols*w, i // cols*(h+37)
        draw.text((x+12, y+7), label, font=font, fill="#aee5db")
        canvas.paste(image.resize((w, h), Image.Resampling.LANCZOS), (x, y+37))
    canvas.save(root/file)


reference = Image.open(photo).convert("RGB")
add("photo", reference)
for group in ["cloud", "sphere", "bank"]:
    for path in (root/group).glob("*.pfm"):
        add(group+"/"+path.stem, filmic(path))
add("sphere/houdini", filmic(root/"sphere-final.pfm"))
add("cloud/houdini", filmic(root.parent/"vdbcombine1.pfm"))
for i in range(61):
    for key, folder in [("original", baseline), ("guides", root/"sequence")]:
        add(f"{key}/{i}", filmic(folder/f"moving-{i}.pfm"))
        assert i != 45 or assets[f"{key}/45"] == assets["bank/"+key]

study = None
if len(sys.argv) > 5:
    folder = Path(sys.argv[5])
    study = {"summary": json.loads((folder/"summary.json").read_text()), "frames": {}}
    for mode in "ABC":
        for view in ["front", "side", "top"]:
            for t in range(61):
                key = f"{mode}{view}{t}"
                raw = (folder/(key+".png")).read_bytes()
                study["frames"][key] = "data:image/png;base64," + base64.b64encode(raw).decode()
html = (here/"index.html").read_text().replace("ASSETS", json.dumps(assets))
html = html.replace("PHYSICS_DATA", json.dumps(study))
(root/"Cloud Studies.html").write_text(html)
print(len(assets), "images packaged")


def bank(key):
    return filmic(root/"bank"/(key+".pfm"))


sheet("comparison.png", [
    ("Photograph   /   cloud.webp", reference),
    ("Houdini   /   final volume", filmic(root.parent/"vdbcombine1.pfm")),
    ("C   /   original frame 45", bank("original")),
    ("C   /   hybrid with guide translations", bank("guides"))], 2, 540, 304)

names = ["original", "dual", "round", "box", "hybrid", "caps",
         "broad", "tight", "turbulent", "world", "guides"]
sheet("wedge.png", [("cloud.webp", reference.crop((300, 25, 720, 355)))] +
      [(name.capitalize(), bank(name).crop((200, 45, 620, 375))) for name in names], 3, 420, 330)
sheet("motion.png", [(f"{key}   /   {i}", filmic(folder/f"moving-{i}.pfm"))
      for i in (0, 20, 40, 60) for key, folder in [("C", baseline), ("Guides", root/"sequence")]],
      2, 460, 259)
