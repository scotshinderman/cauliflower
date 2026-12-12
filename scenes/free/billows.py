"""Compare projected crown relief on identical spatial and liquid-water scales."""
from pathlib import Path
import csv
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter1d
from scipy.signal import find_peaks

root = Path(sys.argv[1])
cases = (("free-capped-eddies","Steady"),("free-pulsed","Pulsed"))
if sys.argv[2:] == ["pyro"]:
    cases = (("free-pulsed","Pulsed heat"),("free-pyro","Heat + lift"))
dest = root/cases[1][0]
frames = []
sheet = Image.new("RGB", (1024, 448), "#18232e")
with (dest/"peaks.csv").open("w") as log:
    writer = csv.writer(log)
    writer.writerow(("seconds","case","top_m","peaks","x_locations_m"))
    for t in range(480, 961, 20):
        frame = Image.new("RGB", (512,224), "#18232e")
        pen = ImageDraw.Draw(frame)
        for j,(case,label) in enumerate(cases):
            field = np.fromfile(root/case/f"liquid-{t}.f32","<f4").reshape(128,128)
            # Crop the same 2.0 km x 1.5 km around the updraft in every panel.
            region = field[12:87,14:114]
            gray = np.uint8(255*np.sqrt(np.clip(region[::-1]/.003,0,1)))
            frame.paste(Image.fromarray(gray).resize((256,192),Image.Resampling.NEAREST),(256*j,28))
            pen.text((256*j+5,6),f"{label}    {t} s")
            outline = np.where(field>1e-5,(np.arange(128)[:,None]+.5)*20,0).max(axis=0)
            top = outline.max()
            peaks,_ = find_peaks(gaussian_filter1d(outline,1),prominence=60,distance=5)
            peaks = peaks[outline[peaks]>=top-240]
            writer.writerow((t,label,top,len(peaks)," ".join(str(int(20*x+10)) for x in peaks)))
            if t in (720,800,880,960):
                sheet.paste(frame.crop((j*256,0,(j+1)*256,224)),((t-720)//80*256,j*224))
        frames.append(frame)
frames[0].save(dest/"evolution.gif",save_all=True,append_images=frames[1:],duration=180,loop=0)
sheet.save(dest/"comparison.png")
