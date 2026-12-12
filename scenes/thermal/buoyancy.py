"""Summarize 3-D crown snapshots emitted by storm_crown."""
from pathlib import Path
import sys
import numpy as np
from scipy.ndimage import binary_erosion, label

for path in sorted(Path(sys.argv[1]).glob('*/state-*.bin')):
    data = np.fromfile(path, dtype='<f4')
    profile = data[:384].reshape(96,4)
    th, water, liquid, b = data[384:384+4*96*4096].reshape(4,96,64,64)
    faces = data[384+4*96*4096:].reshape(97,64,64)
    w = (faces[:-1]+faces[1:])/2
    env = profile[:,0,None,None]
    anomaly = th*profile[:,1,None,None]+2490*liquid-env
    z = (np.arange(96)[:,None,None]+.5)*100
    cloud = liquid>1e-5
    top = z[:,0,0][cloud.any(axis=(1,2))].max(initial=0)
    crown = cloud & (z>=top-500)
    edge = crown & ~binary_erosion(cloud)
    core = crown & ~edge
    # Count resolved strong-updraft patches one level below the cloudy summit.
    level = max(0,int(top/100)-1)
    patches,n = label(w[level]>0.5*w[level].max())
    sizes = np.bincount(patches.ravel())[1:]
    print(path.parent.name,path.stem, 'top',top, 'mean w,b,dT',*[round(float(v[crown].mean()),3) for v in (w,b,anomaly)],
          'peak w',round(float(w.max()),2),'edge/core liquid g/kg',
          *[round(float(liquid[m].mean()*1000),3) if m.any() else None for m in (edge,core)],
          'resolved updraft patches',sum(sizes>=4))
