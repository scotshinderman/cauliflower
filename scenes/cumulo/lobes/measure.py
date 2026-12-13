"""Native-grid crown and water diagnostics. Lengths in m, volumes in m^3."""
import csv
from pathlib import Path
import sys
import numpy as np
from scipy import ndimage

root=Path(sys.argv[1])
n=256
dx=2
def load(mode,s):
    return np.memmap(root/mode/f'{s}.f32',dtype='float32',mode='r',shape=(n,n,n))

def heights(a,threshold):
    # Interpolate the uppermost crossing between cell centers.
    filled=a>=threshold
    ok=filled.any(axis=0)
    z=n-1-np.argmax(filled[::-1],axis=0)
    y,x=np.indices(z.shape)
    below=a[z,y,x]
    above=a[np.minimum(n-1,z+1),y,x]
    frac=(below-threshold)/np.maximum(1.e-8,below-above)
    return np.where(ok,dx*(z+.5+frac),0)

def summits(h):
    # Descend the top surface, recording the saddle where two connected
    # regions first meet. 8-connectivity handles diagonally touching cells.
    height=h.ravel()
    order=np.argsort(-height)
    parent=np.full(len(height),-1,dtype=int)
    def leader(i):
        while parent[i]!=i:
            parent[i]=parent[parent[i]]
            i=parent[i]
        return i
    def entry(i,saddle):
        return (round(float(height[i]),2),int(i%n)*dx+1,int(i//n)*dx+1,round(float(height[i]-saddle),2))
    out=[]
    for i in order:
        if height[i]<=0:break
        parent[i]=i
        top=i
        for j in (i-1,i+1,i-n,i+n,i-n-1,i-n+1,i+n-1,i+n+1):
            if parent[j]<0:continue
            other=leader(j)
            if top==other:continue
            if height[top]<height[other]:top,other=other,top
            if height[other]>height[i]:out.append(entry(other,height[i]))
            parent[other]=top
    out.append(entry(order[0],0))
    return sorted(out,reverse=True)

def metrics(a,threshold):
    # Avoid counting tiny detached remnants as main-cloud lobes.
    mask=a>=threshold
    if any(np.any(np.take(mask,[0,-1],axis=k)) for k in range(3)):
        raise ValueError('cloud reaches boundary')
    h=heights(a,threshold)
    labels,count=ndimage.label(h>0)
    if count>1:
        best=1+np.argmax(np.bincount(labels.ravel())[1:])
        h[labels!=best]=0
    peaks=summits(h)
    return (int(mask.sum())*8,round(float(h.max()),1),
            *(sum(p[-1]>=d for p in peaks) for d in (6,10,16)),[p for p in peaks if p[-1]>=6])

if __name__=='__main__':
    with open(root/'morphology.csv','w') as f:
        w=csv.writer(f)
        w.writerow(['mode','second','threshold','volume','top','peaks6','peaks10','peaks16','summits_z_x_y_prominence'])
        for mode in 'ABC':
            for s in range(0,61,5):
                if not (root/mode/f'{s}.f32').exists():break
                a=load(mode,s)
                for q in (.25,.50,.75):
                    result=metrics(a,q)
                    w.writerow([mode,s,q,*result])
                    if q==.5 and s%15==0: print(mode,s,*result)
