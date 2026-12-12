"""Compare two crown feeders at a common height and in fixed 3-D neighborhoods."""
from pathlib import Path
import csv
import sys
import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import distance_transform_edt, label

root = Path(sys.argv[1])
dest = root/"free-shoulder"
cases = (("free-pulsed-flow","Original"),("free-shoulder","Shoulder pulse"))
z,y,x = np.ogrid[810:1600:20,10:2560:20,10:2560:20]
sheet = Image.new("RGB",(960,410),"#19242f")
frames = []
for t in range(480,961,20):
    frame = Image.new("RGB",(480,205),"#19242f")
    draw = ImageDraw.Draw(frame)
    for col,(case,title) in enumerate(cases):
        a = np.fromfile(root/case/f"liquid-{t}.f32","<f4").reshape(128,128)
        gray = np.uint8(255*np.sqrt(np.clip(a[12:87,14:114][::-1]/.003,0,1)))
        frame.paste(Image.fromarray(gray).resize((240,180),Image.Resampling.NEAREST),(240*col,25))
        draw.text((240*col+4,5),f"{title}    {t} s")
        if t in (840,900,940,960):
            sheet.paste(frame.crop((240*col,0,240*(col+1),205)),((840,900,940,960).index(t)*240,205*col))
    frames.append(frame)
frames[0].save(dest/"evolution.gif",save_all=True,append_images=frames[1:],duration=200,loop=0)
sheet.save(dest/"comparison.png")
with (dest/"overlap.csv").open("w") as stream:
    out = csv.writer(stream)
    out.writerow(("case","time_s","left_w","left_cond_gkg_min","right_w","right_cond_gkg_min","separate_feeders","descending_clear_rim_fraction"))
    for case,title in cases:
        for t in (900,920,940,960):
            a=np.fromfile(root/case/f"flow-{t}.bin","<f4").reshape(40,128,128,9)
            q,w,cond=a[...,0],a[...,3],60000*a[...,6]
            cloud=q>1e-5
            band=(z>=1190)&(z<=1370)
            values=[]
            for xc,yc in ((1110,1150),(1490,1190)):
                region=band&cloud&((x-xc)**2+(y-yc)**2<=180**2)
                values.extend((w[region].mean(),cond[region].mean()))
            # Test for distinct feeders at 1250 m. Require an 8-cell patch on
            # each side with centroids separated by at least 200 m.
            k=22
            active=cloud[k]&(w[k]>1)&(cond[k]>.1)&(abs(y[0]-1170)<350)&(abs(x[0]-1300)<450)
            components,n=label(active)
            centers=[]
            for c in range(1,n+1):
                iy,ix=np.nonzero(components==c)
                if ix.size>=8:centers.append(((ix.mean()+.5)*20,(iy.mean()+.5)*20))
            separated=any(i[0]<1300<=j[0] and np.hypot(i[0]-j[0],i[1]-j[1])>=200 for i in centers for j in centers)
            rim=band&~cloud&(distance_transform_edt(~cloud)<=3)&(abs(y-1170)<350)&(abs(x-1300)<450)
            out.writerow((case,t,*values,int(separated),np.mean(w[rim]<0)))
