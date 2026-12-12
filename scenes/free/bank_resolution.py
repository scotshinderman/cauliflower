"""Compare projected relief and orthogonal views of the buoyant shoulder."""
from pathlib import Path
import csv
import sys
import numpy as np
from PIL import Image,ImageDraw
from scipy.ndimage import gaussian_filter1d,shift
from scipy.signal import find_peaks

root=Path(sys.argv[1])
turbulent=sys.argv[2:]==['turbulence']
cases=[('bank-20m',20,'20 m cells'),('bank-10m',10,'10 m cells')]
if turbulent:
    cases=[('bank-10m',10,'Initially still'),('bank-turbulent',10,'Initial turbulent wind')]
dest=root/cases[-1][0]
frames=[]
with (dest/'relief.csv').open('w') as log:
    writer=csv.writer(log)
    writer.writerow(('seconds','grid_m','case','view','shoulder_top_m','summits_xy_m','prominences_m'))
    for t in range(0,151,15):
        pair=Image.new('RGB',(840,260),'#18232e')
        for col,(case,dx,caption) in enumerate(cases):
            n=2560//dx
            a=np.fromfile(root/case/f'bank-{t}.f32','<f4').reshape(-1,n,n)
            # Analyze both grids at 20 m; horizontal axes are x (front) and y (side).
            common=a if dx==20 else a.reshape(85,2,128,2,128,2).mean(axis=(1,3,5))
            for view,section,low,high in [('front',common[:,40:85].max(1),1280,1830),
                                          ('side',common[:,:,65:91].max(2),860,1580)]:
                skyline=np.where(section>1e-5,510+20*np.arange(85)[:,None],0).max(0)
                peaks,props=find_peaks(gaussian_filter1d(skyline.astype(float),1),distance=3,prominence=30)
                keep=(20*peaks+10>=low)&(20*peaks+10<=high)
                writer.writerow((t,dx,case,view,skyline[low//20:high//20].max(),
                                 list(map(int,20*peaks[keep]+10)),list(np.round(props['prominences'][keep],1).tolist())))
            # Fixed lit view using the native-resolution liquid; same extinction per metre.
            d=a*100
            tau=np.zeros_like(d)
            for k in range(len(d)-2,-1,-1):
                tau[k]=shift(tau[k+1]+1.3*dx*d[k+1],(.45,.65),order=1,prefilter=False)
            rgb=np.broadcast_to(np.array([.045,.09,.17]),(len(d),n,3)).copy()
            for y in reversed(range(n)):
                tr=np.exp(-dx*d[:,y,:,None])
                light=np.array([.23,.26,.30])+np.exp(-.42*tau[:,y,:,None])*np.array([.80,.77,.71])
                rgb=tr*rgb+(1-tr)*light
            img=Image.fromarray(np.uint8(255*np.clip(rgb[::-1],0,1)**(1/2.2)))
            img=img.crop((460//dx,220//dx,2180//dx,1180//dx)).resize((420,234),Image.Resampling.BILINEAR)
            pair.paste(img,(420*col,26))
            ImageDraw.Draw(pair).text((420*col+5,6),f'{caption}    {t} s')
        frames.append(pair)
frames[0].save(dest/'comparison.gif',save_all=True,append_images=frames[1:],duration=[230]*10+[650],loop=0)
sheet=Image.new('RGB',(840,780))
for i,k in enumerate((4,7,10)):sheet.paste(frames[k],(0,260*i))
sheet.save(dest/'comparison.png')

# Height-map summits include lobes hidden behind each other in a side view.
from scipy.ndimage import gaussian_filter, maximum_filter, label
with (dest/'surface_peaks.csv').open('w') as log:
    writer=csv.writer(log)
    writer.writerow(('seconds','grid_m','case','x_m','y_m','height_m'))
    for t in range(0,151,15):
        for case,dx,caption in cases:
            n=2560//dx
            field=np.memmap(root/case/f'bank-{t}.f32',mode='r',dtype='<f4',shape=(1700//dx,n,n))
            cloudy=field>1e-5
            height=np.where(cloudy.any(0),2200-(cloudy[::-1].argmax(0)+.5)*dx,0)
            surface=gaussian_filter(height,20/dx)
            maxima=(surface==maximum_filter(surface,size=1+2*int(40/dx)))&(surface>1280)
            peaks=np.argwhere(maxima)
            for y,x in peaks:
                if not 1280<(x+.5)*dx<1900:continue
                # Reject summits connected to a higher one by a saddle less than 30 m deep.
                groups,_=label(surface>=surface[y,x]-30,np.ones((3,3)))
                if surface[groups==groups[y,x]].max()>surface[y,x]+1e-6:continue
                writer.writerow((t,dx,case,(x+.5)*dx,(y+.5)*dx,round(surface[y,x])))
