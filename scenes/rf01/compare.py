"""Compare matched physical scales in RF01 recordings using only the standard library."""
from array import array
from math import sqrt
from statistics import mean
from sys import argv

def read(file,n):
    size=20+4*(n*n+2*300*n)
    with open(file,"rb") as f:
        while buf:=f.read(size):
            if len(buf)!=size: raise ValueError("incomplete frame")
            a=array("f",buf)
            yield a[0],a[5:5+n*n],a[5+n*n::2]

def coarsen(p,w):
    # Fine section already averages in y. Average paired columns in x.
    return ([(p[i]+p[i+1]+p[i+192]+p[i+193])*.25 for y in range(0,192,2)
             for i in range(y*192,y*192+192,2)],
            [(w[i]+w[i+1])*.5 for i in range(0,len(w),2)])

def differences(p,n,d):
    return sqrt(sum((x-p[i//n*n+(i+d)%n])**2+(x-p[(i+n*d)%(n*n)])**2
                    for i,x in enumerate(p))/(2*n*n))

def corr(p,q):
    a=mean(p);b=mean(q)
    return sum((x-a)*(y-b) for x,y in zip(p,q))/sqrt(sum((x-a)**2 for x in p)*sum((y-b)**2 for y in q))

def measures(file,n,lo,hi):
    prev=[]
    samples=[]
    for t,p,w in read(file,n):
        if t<60*lo or t>60*hi: continue
        native=differences(p,n,1)
        if n==192:p,w=coarsen(p,w)
        # Vertical velocities at the faces from 600 to 840 m inclusive.
        w=w[119*96:168*96]
        rms=sqrt(sum(x*x for x in w)/len(w))
        # Opposite vertical motions 140 m apart, both at least 0.4 m/s.
        pairs=sum(abs(x)>.4 and x*w[i//96*96+(i+4)%96]<0 and
                  abs(w[i//96*96+(i+4)%96])>.4 for i,x in enumerate(w))/len(w)
        samples.append((native,differences(p,96,2),rms,pairs*100,
                        corr(p,prev[-2]) if len(prev)>=2 else None))
        prev.append(p)
    if len(samples)!=2*(hi-lo)+1:raise ValueError("missing time range")
    return [round(mean(x for x in c if x!=None),4) for c in zip(*samples)]

print("minutes  dx    native_jump 70m_jump rms_w opposing_pct correlation_60s")
for lo,hi in [(40,60),(60,90),(40,90)]:
    for n,file in [(192 if "--fine-pair" in argv else 96,argv[1]),(192,argv[2])]:
        print(lo,hi,3360/n,*measures(file,n,lo,hi))
