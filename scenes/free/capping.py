"""Measure crown width from unlit projections and compare capped and baseline shots."""
from pathlib import Path
import csv
import sys

import numpy as np
from PIL import Image, ImageDraw

root = Path(sys.argv[1])
spacing = 20
times = (540, 660, 720, 840, 960)
sheet = Image.new("RGB", (5*208, 3*238), "#18232e")
draw = ImageDraw.Draw(sheet)
with (root/"free-capped"/"width.csv").open("w") as stream:
    log = csv.writer(stream)
    log.writerow(("case","time_s","top_m","upper_240m_x_span_m"))
    for row, (case, label) in enumerate((("free-128","Original"),("free-capped","Capped"),
                                         ("free-capped-eddies","Capped + eddies"))):
        for path in sorted((root/case).glob("liquid-*.f32")):
            t = int(path.stem.split("-")[1])
            liquid = np.fromfile(path,"<f4").reshape(128,128)
            cloud = liquid>1e-5
            levels = np.flatnonzero(cloud.any(axis=1))
            if len(levels):
                k = levels[-1]
                columns = np.flatnonzero(cloud[max(0,k-12):k+1].any(axis=0))
                log.writerow((case,t,(k+.5)*spacing,(columns[-1]-columns[0]+1)*spacing))
            if t in times:
                x,y = times.index(t)*208,row*238
                draw.text((x+5,y+4),f"{label}    {t} s")
                gray=np.uint8(255*np.sqrt(np.clip(liquid[::-1]/.003,0,1)))
                sheet.paste(Image.fromarray(gray).resize((208,208),Image.Resampling.NEAREST),(x,y+23))
    for col in (3,4):
        draw.text((col*208+7,100),"Original run ended at 720 s",fill="#a9b9c9")
sheet.save(root/"free-capped"/"comparison.png")

frames = []
for t in range(400,961,20):
    frame = Image.new("RGB",(512,284),"#18232e")
    pen = ImageDraw.Draw(frame)
    for col,(case,label) in enumerate((("free-capped","Capped"),("free-capped-eddies","Capped + eddies"))):
        liquid = np.fromfile(root/case/f"liquid-{t}.f32","<f4").reshape(128,128)
        gray = np.uint8(255*np.sqrt(np.clip(liquid[::-1]/.003,0,1)))
        frame.paste(Image.fromarray(gray).resize((256,256),Image.Resampling.NEAREST),(256*col,28))
        pen.text((256*col+5,6),f"{label}    {t} s")
    frames.append(frame)
frames[0].save(root/"free-capped"/"evolution.gif", save_all=True, append_images=frames[1:], duration=180,loop=0)
