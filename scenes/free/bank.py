"""Compare the evolving buoyant shoulder with its neutral twin."""
from pathlib import Path
import sys
import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import shift
from scipy.signal import find_peaks

root=Path(sys.argv[1])
frames=[]
sheet=Image.new('RGB',(840,300))
for t in range(0,61,5):
    frame=Image.new('RGB',(840,223),'#18232e')
    for j,case in enumerate(('bank-neutral','bank-warm')):
        a=np.fromfile(root/case/f'bank-{t}.f32','<f4').reshape(60,128,128)
        outline=np.where(a.max(axis=1)>1e-5,510+20*np.arange(60)[:,None],0).max(axis=0)
        peaks=find_peaks(outline,prominence=40)[0]
        print(t,case,'summits',list(zip(10+20*peaks,outline[peaks])),'shoulder',outline[72:83].max())
        d=100*a
        tau=np.zeros_like(d)
        for k in range(58,-1,-1):
            tau[k]=shift(tau[k+1]+26*d[k+1],(.45,.65),order=1,prefilter=False)
        rgb=np.broadcast_to(np.array([.045,.09,.17]),(60,128,3)).copy()
        for y in reversed(range(128)):
            tr=np.exp(-20*d[:,y,:,None])
            light=np.array([.23,.26,.30])+np.exp(-.42*tau[:,y,:,None])*np.array([.80,.77,.71])
            rgb=tr*rgb+(1-tr)*light
        img=Image.fromarray(np.uint8(255*np.clip(rgb[::-1],0,1)**(1/2.2))).resize((420,197),Image.Resampling.BILINEAR)
        frame.paste(img,(420*j,26))
        ImageDraw.Draw(frame).text((420*j+8,6),f"{case[5:].capitalize()} shoulder    {t} s")
    frames.append(frame)
frames[0].save(root/'bank-warm'/'minute.gif',save_all=True,append_images=frames[1:],duration=[180]*12+[650],loop=0)
out=Image.new('RGB',(840,446));out.paste(frames[0]);out.paste(frames[-1],(0,223));out.save(root/'bank-warm'/'comparison.png')
