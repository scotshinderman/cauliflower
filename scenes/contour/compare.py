"""Compose the two fixed-camera Metal runs with the photographed upper outline."""
import csv
from pathlib import Path
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw

root = Path(sys.argv[1])
trace = [(102,190),(145,149),(175,98),(198,86),(218,57),(242,44),
         (285,54),(330,53),(368,62),(400,85)]
sheet = Image.new("RGB", (888, 3*260))
rows = []
encoder = subprocess.Popen([
    "ffmpeg","-loglevel","error","-y","-f","rawvideo","-pix_fmt","rgb24",
    "-s","1332x390","-r","8","-i","-","-c:v","libx264","-pix_fmt","yuv420p",
    str(root/"comparison.mp4")], stdin=subprocess.PIPE)
for frame in range(37):
    pair = Image.new("RGB", (1332,390))
    for branch, mode in enumerate(("off","on")):
        image = Image.open(root/f"shot-{mode}"/f"frame-{frame}.pfm.ppm")
        w,h = image.size
        points = [(round(x*w/500),round(y*h/281)) for x,y in trace]
        red = np.asarray(image)[:,:,0].astype(float)
        mask = red > red[0,0]+15
        xs = np.arange(points[0][0],points[-1][0]+1)
        target = np.interp(xs,*zip(*points))
        occupied = mask[:,xs].any(axis=0)
        tops = np.where(occupied,mask[:,xs].argmax(axis=0),h)
        rows.append((frame*20,mode,float(occupied.mean()),float(np.abs(tops-target).mean())))
        pen = ImageDraw.Draw(image)
        for a,b in zip(points,points[1:]):
            pen.line((a,b),fill=(255,175,65),width=1)
        pair.paste(image,(branch*w,30))
        ImageDraw.Draw(pair).text((branch*w+12,8),f"Feedback {mode}     {frame*20} s",fill="white")
    encoder.stdin.write(pair.tobytes())
    if frame in (12,24,36):
        sheet.paste(pair.resize((888,260)),(0,(frame//12-1)*260))
encoder.stdin.close()
if encoder.wait():
    raise RuntimeError("ffmpeg failed")
sheet.save(root/"comparison.jpg",quality=92)
with (root/"silhouette.csv").open("w") as stream:
    writer=csv.writer(stream)
    writer.writerow(("time_s","feedback","occupied_fraction","mean_abs_height_error_px"))
    writer.writerows(rows)
