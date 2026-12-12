"""Prepare the 2.5-hour LMU snapshot on a uniform MAC mesh; retain the whole periodic domain."""
from pathlib import Path
import sys
import numpy as np
from scipy.interpolate import interp1d
from scipy.ndimage import uniform_filter

root=Path(sys.argv[1])
def read(k): return np.load(root/(k+".npy"),mmap_mode="r")
def save(k,a): np.asarray(a,dtype="<f4").tofile(root/(k+".f32"))
n=128
nz=192
zf=np.linspace(0,read("zm")[-2],nz+1)
zc=.5*(zf[:-1]+zf[1:])
def remap(a,component=""):
    # Source order y,x,z; each coarse horizontal face coincides with a fine face.
    if component=="u":
        a=.5*(a[::2,1::2]+a[1::2,1::2])
        a=np.concatenate([a[:,-1:],a],axis=1)
    elif component=="v":
        a=.5*(a[1::2,::2]+a[1::2,1::2])
        a=np.concatenate([a[-1:],a],axis=0)
    else:
        a=.25*(a[::2,::2]+a[1::2,::2]+a[::2,1::2]+a[1::2,1::2])
    source=read("zm" if component=="w" else "zt")
    dest=zf if component=="w" else zc
    a=interp1d(source,a,axis=-1,bounds_error=True)(dest).transpose(2,0,1)
    return a.astype("f4")
for k in "uvw": save(k,remap(read(k+"-900"),k))
qmix=read("q-900")
rain=read("r-900")
print("total water, rain ranges",qmix.min(),qmix.max(),rain.min(),rain.max())
if np.max(rain)>1e-7: raise ValueError("rain handling needs review")
q=remap(qmix/(1+qmix))
th=remap(read("t-900"))
p=remap(read("p-900"))
pi=(p/1e5)**(287/1004)
rho=np.interp(zc,read("zt"),read("dn0")).astype("f4")
save("rho",rho)
for delta in (0,10,30,60):
    liquid=remap(read(f"l-{900+delta//10}"))
    save("ref"+str(delta),liquid)
    if delta==0: l=remap(read("l-900")/(1+qmix))
    if delta in (0,60):
        mass=(liquid*rho[:,None,None]).sum(axis=0)
        if delta==0: first=mass
        else:
            gain=uniform_filter(mass-first,size=16,mode="wrap")
            j,i=np.unravel_index(np.argmax(gain),gain.shape)
            np.savetxt(root/"roi.txt",[i,j],fmt="%d")
            print("growing-region center x,y",i,j)
env=np.column_stack([(th+2490*l/pi).mean(axis=(1,2)),(q-l).mean(axis=(1,2)),
                     (p.mean(axis=(1,2))/1e5)**(287/1004),p.mean(axis=(1,2))])
save("profile",env); save("q",q);save("theta",th-300)
height=-1/np.polyfit(zc,np.log(rho),1)[0]
(root/"mesh.txt").write_text(f"{n} {nz} {zf[1]} {height}\n")
