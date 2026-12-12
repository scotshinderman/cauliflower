"""Fixed side view of a growing part of the archived LMU shallow cumulus field."""
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter1d
from scipy.signal import find_peaks

root=Path(sys.argv[1])
z=np.load(root/"zt.npy")
levels=(z>=650)&(z<=2500)
z=z[levels]
indices=sorted(i for i in range(900,913) if (root/f"l-{i}.npy").exists())
def volume(i):
    return np.load(root/f"l-{i}.npy",mmap_mode="r")[:,:,levels]
def skyline(section):
    return gaussian_filter1d(np.where(section>2e-5,z,0).max(axis=1),1.5,mode="wrap")
first,last=volume(indices[0]),volume(indices[-1])
best=None
for j in range(0,256,8):
    ys=(j+np.arange(96))%256
    h0,h1=(skyline(v[ys].max(axis=0)) for v in (first,last))
    peaks=find_peaks(np.tile(h1,3),prominence=85,distance=10)[0]-256
    peaks=peaks[(peaks>=0)&(peaks<256)]
    for x in peaks:
        # Require a cloud underneath in the first frame and visible neighbors on both sides.
        start=max(h0[(x+np.arange(-26,27))%256])
        rel=(peaks-x+128)%256-128
        if start<1000 or not ((rel<-10)&(rel>-100)).any() or not ((rel>10)&(rel<100)).any():continue
        score=h1[x]-start
        if best is None or score>best[0]:best=(score,j,x)
_,j,x=best
ys=(j+np.arange(96))%256
xs=(x+np.arange(-112,112))%256
frames=[]; samples=[]
for i in indices:
    section=volume(i)[ys].max(axis=0)[xs]
    heights=skyline(section)
    samples.append(round(heights[105:120].max()))
    zz=np.linspace(2350,750,65)
    values=np.array([np.interp(zz,z,col) for col in section]).T
    gray=np.uint8(255*np.sqrt(np.clip(values/.0013,0,1)))
    panel=Image.fromarray(gray).resize((896,256),Image.Resampling.BILINEAR)
    frame=Image.new("RGB",(896,290),"#17202a")
    frame.paste(panel,(0,34))
    ImageDraw.Draw(frame).text((12,10),f"LMU archived liquid water   |   +{10*(i-indices[0])} s   |   5.6 km wide")
    frames.append(frame)
dest=root/"wide";dest.mkdir(exist_ok=True)
durations=[120*(b-a) for a,b in zip(indices,indices[1:])]+[500]
frames[0].save(dest/"bank.gif",save_all=True,append_images=frames[1:],duration=durations,loop=0)
sheet=Image.new("RGB",(896,870))
for row,k in enumerate([0,len(frames)//2,-1]):sheet.paste(frames[k],(0,row*290))
sheet.save(dest/"bank.png")
print(indices,'y slab, center x',j,x,'central skyline (m)',samples)
