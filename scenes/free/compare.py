"""Compare unlit, side-on maximum liquid mixing ratio on a fixed physical scale."""
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw

root = Path(sys.argv[1])
frames = []
for t in range(0, 721, 20):
    frame = Image.new("RGB", (512, 284), "#19242f")
    draw = ImageDraw.Draw(frame)
    for column, n in enumerate((64, 128)):
        field = np.fromfile(root/f"free-{n}"/f"liquid-{t}.f32", "<f4").reshape(n,n)
        gray = np.uint8(255*np.sqrt(np.clip(field[::-1]/.003,0,1)))
        frame.paste(Image.fromarray(gray).resize((256,256), Image.Resampling.NEAREST), (column*256,28))
        draw.text((column*256+8,7),f"{2560//n} m cells     {t} s")
    frames.append(frame)
frames[0].save(root/"evolution.gif",save_all=True,append_images=frames[1:],duration=140,loop=0)
sheet = Image.new("RGB",(768,568))
for i,t in enumerate((480,600,720)):
    for row in (0,1):
        sheet.paste(frames[t//20].crop((row*256,0,(row+1)*256,284)), (i*256,row*284))
sheet.save(root/"comparison.png")
