"""Make synchronized comparisons from cumulo study directories and liquid_render output."""
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFont

root = Path(sys.argv[1])
dest = root / "shoulder-study"
dest.mkdir(exist_ok=True)
font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 16)
cases = [("baseline16", "16 m   /   Original"), ("limited16", "16 m   /   Limited + mixing"),
         ("limited8", "8 m   /   Limited + mixing")]

def compare(name, panels, last=18):
    width = 408 if len(panels)==3 else 510
    height = int(width*360/510)
    frames = []
    for i in range(last+1):
        sheet = Image.new("RGB", (len(panels)*(width+2)-2, height+36), "#152535")
        draw = ImageDraw.Draw(sheet)
        for j, (mode, source, title) in enumerate(panels):
            x = (width+2)*j
            draw.text((x+12,8),title,"white",font)
            draw.text((x+width-12,8),f"{i*5} s","#91dce0",font,anchor="ra")
            with Image.open(root/mode/f"{source}-{i}.pfm.ppm") as im:
                box = (248,0,560,220) if source=="frame" else (65,0,575,360)
                sheet.paste(im.crop(box).resize((width,height),Image.Resampling.LANCZOS),(x,36))
        frames.append(sheet)
    frames[0].save(dest/f"{name}.webp",save_all=True,append_images=frames[1:],
                   duration=[175]*last+[850],loop=0,quality=96)
    with Image.open(dest/f"{name}.webp") as movie:
        assert movie.n_frames == len(frames)
    still=Image.new("RGB",(sheet.width,sheet.height*2))
    for j,k in enumerate([12,last]):
        still.paste(frames[k],(0,j*sheet.height))
    still.save(dest/f"{name}.png")

for name,view in [("transport","raw"),("side","side")]:
    compare(name,[(mode,view,title) for mode,title in cases])
compare("lighting",[("limited8","raw","Original lighting"),("limited8","scatter","Iterated scattering")])
compare("seeded",[("limited16","raw","16 m   /   Broad circulation"),("seeded16","raw","16 m   /   Added initial eddies")])
compare("hybrid",[("limited8","raw","8 m   /   Liquid field"),("limited8","frame","Hybrid crown   /   Wider view")],15)
