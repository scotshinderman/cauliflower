"""Crown slices and clear-side tracer reach during the two-turret event."""
from pathlib import Path
import sys
import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import distance_transform_edt

root=Path(sys.argv[1])
sheet=Image.new("RGB",(3*280,4*180),"#18232e")
pen=ImageDraw.Draw(sheet)
for row,t in enumerate((900,920,940,960)):
    original=root.parent/"free-pulsed-flow"/f"flow-{t}.bin"
    shape=(40,128,128)
    flow=np.fromfile(root/original.name,"<f4").reshape(*shape,9)
    if not np.array_equal(flow,np.memmap(original,"<f4","r",shape=flow.shape)):
        raise ValueError("Replay differs from the original event")
    eq=flow[:,:,:,0]
    for col,name in enumerate(("Equilibrium","10 s evaporation","40 s evaporation")):
        q=eq if col==0 else np.fromfile(root/f"passive-{col-1}-{t}.bin","<f4").reshape(shape)
        if not np.isfinite(q).all() or (q<eq-1e-8).any():raise ValueError("Invalid tracer")
        # y = 1190 m, same section through the weaker turret in every frame.
        section=q[8:38,59,40:93]
        gray=np.uint8(255*np.sqrt(np.clip(section[::-1]/.0018,0,1)))
        sheet.paste(Image.fromarray(gray).resize((280,158),Image.Resampling.NEAREST),(col*280,row*180+22))
        pen.text((col*280+5,row*180+4),f"{name}    {t} s")
        core=eq>1e-5
        if col:
            dist=20*distance_transform_edt(~core)
            roi=np.s_[19:34,50:71,65:90]
            extra=(~core[roi])&(q[roi]>1e-5)
            print(t,name,'extra cells',extra.sum(),'95% reach m',np.percentile(dist[roi][extra],95) if extra.any() else 0)
sheet.save(root/"rim.png")
