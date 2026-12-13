"""Make side-by-side 8 m pulse comparisons. Arguments: study root, optional last frame."""
import csv
from pathlib import Path
import shutil
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.signal import find_peaks
from scipy.ndimage import gaussian_filter, label, maximum_filter

ROOT = Path(sys.argv[1])
LAST = int(sys.argv[2]) if len(sys.argv)>2 else 18
OUT = ROOT / "pulse-study"
OUT.mkdir(exist_ok=True)
CASES = [("limited8","Original"), ("stagger8","Staggered"),
         ("together8","Simultaneous"), ("split8","Wider spacing")]
FONT = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 17)


def peaks(height, drop):
    # Same native-grid shoulder region, threshold and smoothing as metrics.py.
    y,x = np.mgrid[:192,:192]
    x,y = 644+8*x-1024, 4+8*y-800
    u,v = x*.838+y*.546, x*.546-y*.838
    h = gaussian_filter(height, 2)
    region = (u>260) & (u<670) & (abs(v)<310)
    candidates = (maximum_filter(h,9)==h) & (h>1200) & region
    groups, count = label(candidates, np.ones((3,3)))
    result = []
    for i in range(1,count+1):
        j,k = np.argwhere(groups==i)[0]
        islands,_ = label(h>=h[j,k]-drop, np.ones((3,3)))
        if h[islands==islands[j,k]].max()<=h[j,k]+.01:
            result.append((644+8*k,4+8*j,round(h[j,k])))
    return sorted(result,key=lambda p:-p[2])


def lip_prominence(path, frame):
    # Pixel prominence of the secondary silhouette bump left of the main
    # turret. The sky is 59 in red. This is a camera-specific measurement.
    with Image.open(path/f"raw-{frame}.pfm.ppm") as im:
        cloud = np.asarray(im)[:,245:455,0] > 100
    outline = np.where(cloud.any(axis=0),360-cloud.argmax(axis=0),0)
    xs,info = find_peaks(outline,prominence=1)
    return int(max((v for x,v in zip(xs+245,info["prominences"]) if 260<=x<=320),default=0))


def inspect():
    base = np.fromfile(ROOT/"limited8/liquid-0.f32","<f4")
    with (OUT/"measurements.csv").open("w",newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["case","seconds","updraft","downdraft","max_divergence","water_drift",
                         "top_cell_m","summits_32m","summits_16m","xyz_32m","front_lip_px"])
        for name,_ in CASES:
            path = ROOT/name
            assert np.array_equal(np.fromfile(path/"liquid-0.f32","<f4"),base)
            feedback,water = [np.loadtxt(path/file,delimiter=",",skiprows=1,ndmin=2)[:LAST+1]
                              for file in ("feedback.csv","water.csv")]
            assert np.isfinite(feedback).all() and np.isfinite(water).all()
            assert np.array_equal(feedback[:,1],np.arange(LAST+1)*5)
            drift = abs(water[:,1]/water[0,1]-1)
            assert drift.max()<1e-5 and feedback[:,-1].max()<1e-5 and water[:,-2:].min()>=0
            heights = np.fromfile(path/"liquid-tops.f32","<f4",count=(LAST+1)*192**2).reshape(-1,192,192)
            assert len(heights)==LAST+1
            counts = []
            for i,h in enumerate(heights):
                p = peaks(h,32)
                counts.append(len(p))
                coords = " | ".join("%d %d %d"%pt for pt in p)
                writer.writerow([name,i*5,*feedback[i,2:4],feedback[i,-1],drift[i],h.max(),
                                 len(p),len(peaks(h,16)),coords,lip_prominence(path,i) if i>=8 else ""])
            print(name, "top",heights.max(),"summits",counts,"drift",drift.max(),"div",feedback[:,-1].max())


def movie(name,view,cases):
    frames = []
    for i in range(LAST+1):
        image = Image.new("RGB",(962,398*(len(cases)//2)),"#122131")
        draw = ImageDraw.Draw(image)
        for k,(mode,title) in enumerate(cases):
            x,y = k%2*482,k//2*398
            with Image.open(ROOT/mode/f"{view}-{i}.pfm.ppm") as im:
                image.paste(im.crop((92,0,572,360)),(x,y+38))
            draw.text((x+15,y+8),title,FONT_COLOR if k else "#d3dbe5",FONT)
            draw.text((x+465,y+8),f"{5*i} s","#c6d4e2",FONT,anchor="ra")
        frames.append(image)
    frames[0].save(OUT/f"{name}.webp",save_all=True,append_images=frames[1:],quality=96,
                   duration=[220]*LAST+[1000],loop=0)
    with Image.open(OUT/f"{name}.webp") as check:
        assert check.n_frames==len(frames)
    frames[-1].save(OUT/f"{name}.png")
    if shutil.which("ffmpeg"):
        with subprocess.Popen(["ffmpeg","-loglevel","error","-y","-f","rawvideo","-pix_fmt","rgb24",
                               "-s",f"{image.width}x{image.height}","-r","5","-i","-","-an","-c:v","libx264",
                               "-crf","15","-pix_fmt","yuv420p","-movflags","+faststart",str(OUT/f"{name}.mp4")],
                              stdin=subprocess.PIPE) as proc:
            for frame in frames+[frames[-1]]*4:
                proc.stdin.write(frame.tobytes())
        assert proc.returncode==0


FONT_COLOR = "#8be4d7"
inspect()
for mode in CASES[1:]:
    movie(mode[0],"raw",[CASES[0],mode])
for name,view in [("front","raw"),("side","side"),("scattering","scatter")]:
    movie(name,view,CASES)
