"""WDAS studio comparison at unit exposure, in linear RGB until display."""
from pathlib import Path
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont


root = Path(sys.argv[1])
ref = Path.home() / "Downloads/wdas_cloud/wdas_cloud_mitsuba_scene.exr"

def pfm(name):
    with (root / name).open("rb") as f:
        assert f.readline().strip() == b"PF"
        w,h = map(int, f.readline().split())
        assert float(f.readline()) == -1
        return np.fromfile(f, "<f4").reshape(h,w,3)[::-1]

def display(rgb):
    x = np.clip(rgb,0,1)
    return Image.fromarray(np.rint(255*np.where(x<=.0031308,12.92*x,
                                           1.055*x**(1/2.4)-.055)).astype('uint8'))

font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf",15)
# Optional contact sheet. Each input directory has its own paired linear
# renders. Use the same exposure for every cloud, including Disney.
if len(sys.argv) > 3:
    rows = [arg.split("=", 1) for arg in sys.argv[2:]]
    sheet = Image.new("RGB",(670,36+211*len(rows)),"#171d24")
    caption = ImageDraw.Draw(sheet)
    caption.text((10,9),"Metal preview",font=font,fill="white")
    caption.text((347,9),"Metal path tracing",font=font,fill="white")
    for i,(label,folder) in enumerate(rows):
        y = 36+i*211
        caption.text((10,y+5),label,font=font,fill="#b3d7e9")
        preview = pfm(folder+"/studio.pfm").reshape(180,2,333,2,3).mean((1,3))
        traced = pfm(folder+"/path.pfm")
        sheet.paste(display(preview),(0,y+31))
        sheet.paste(display(traced),(337,y+31))
    sheet.save(root/"seed-comparison.png")
    sys.exit(0)

# Integrate the old 2x2 subpixels before applying the display transfer.
old = pfm("studio.pfm").reshape(180,2,333,2,3).mean((1,3))
new = pfm("path.pfm")
native = len(sys.argv) == 3
if native:
    reference = pfm(Path(sys.argv[2]).resolve() / "path.pfm")
else:
    import mitsuba as mi
    mi.set_variant("scalar_rgb")
    reference = np.array(mi.Bitmap(str(ref)), dtype=np.float32)
assert reference.shape == new.shape == old.shape
sky = np.array([.03,.07,.23])
weights = np.array([.2126,.7152,.0722])
board = Image.new("RGB",(1007,216),"#171d24")
draw = ImageDraw.Draw(board)
for i,(name,img) in enumerate([("Native   /   Preview" if native else "Metal   /   Original",old),("Native   /   Path traced" if native else "Metal   /   Multiple scattering",new),
                               ("Disney   /   Path traced" if native else "Mitsuba   /   Disney reference",reference)]):
    assert np.isfinite(img).all() and img.min() >= 0
    draw.text((i*337+10,10),name,font=font,fill="#fafafb")
    board.paste(display(img),(i*337,36))
    L = img @ weights
    if native: continue  # Different clouds have no pixel correspondence.
    print(name, "mean linear Y",round(L.mean(),6),"above sky",round(L.mean()-sky@weights,6),
          "pixel MAE",round(np.abs(L-reference@weights).mean(),6))
board.save(root/"disney-three.png")
display(new).save(root/"path.png")


# The preview omits the reflector. Repeat with that geometry to distinguish
# the change in transport from the contribution of the diffuse disk.
if not native and (root/"path-no-ground.pfm").exists():
    bare = pfm("path-no-ground.pfm")
    assert np.isfinite(bare).all() and bare.min() >= 0
    print("No disk mean Y", (bare@weights).mean(), "disk change", ((new-bare)@weights).mean())
    draw.rectangle((337,0,669,35), fill="#171d24")
    draw.text((347,10),"Metal   /   Multiple scattering, no disk",font=font,fill="#fafafb")
    board.paste(display(bare),(337,36))
    board.save(root/"disney-no-ground.png")
