"""Compare the Metal restart with the established LMU wide shot."""
from pathlib import Path
import csv
import sys
import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import gaussian_filter1d

root=Path(sys.argv[1])
dest=root/"wide/restart"
dz=float((root/"mesh.txt").read_text().split()[2])
frames=[]
with (dest/"skyline.csv").open("w") as f:
    log=csv.writer(f)
    log.writerow(("seconds","source","central_top_m","central_prominence_above_left_saddle_m"))
    for t in range(0,121,10):
        pair=Image.new("RGB",(1120,198),"#18232e")
        for col,source in enumerate(("LMU archive","Metal restart")):
            if col==0:
                z=np.load(root/"zt.npy")
                field=np.load(root/f"l-{900+t//10}.npy",mmap_mode="r")[64:160].max(axis=0)
                field=field[(52+np.arange(-112,112))%256]
                spacing=25
            else:
                z=(np.arange(192)+.5)*dz
                field=np.fromfile(dest/f"wide-{t}.f32","<f4").reshape(192,128,128)[:,32:80].max(axis=1).T
                field=field[(26+np.arange(-56,56))%128]
                spacing=50
            assert np.isfinite(field).all()
            keep=(z>=650)&(z<=2500)
            z=z[keep];field=field[:,keep]
            xx=(np.arange(len(field))+.5)*spacing-2800
            skyline=gaussian_filter1d(np.where(field>2e-5,z,0).max(axis=1),37.5/spacing,mode="wrap")
            top=skyline[abs(xx)<190].max()
            saddle=skyline[(xx>=-440)&(xx<-140)].min()
            log.writerow((t,source,round(top),round(top-saddle)))
            vals=np.array([np.interp(np.linspace(2350,750,65),z,a) for a in field]).T
            gray=np.uint8(255*np.sqrt(np.clip(vals/.0013,0,1)))
            pair.paste(Image.fromarray(gray).resize((560,160),Image.Resampling.BILINEAR),(560*col,30))
            ImageDraw.Draw(pair).text((560*col+10,8),f"{source}    +{t} s    |    5.6 km")
        frames.append(pair)
frames[0].save(dest/"paired.gif",save_all=True,append_images=frames[1:],duration=[185]*12+[700],loop=0)
sheet=Image.new("RGB",(1120,594))
for row,i in enumerate((0,6,12)):sheet.paste(frames[i],(0,row*198))
sheet.save(dest/"paired.png")
