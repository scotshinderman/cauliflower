"""Physical checks on 17.5 m LWP. Compare equal times, independent of the renderer."""
import sys
from array import array
from math import sqrt
from statistics import mean,median
n=192
h=n*n
size=20+4*(h+n*600)

def fields(path):
    with open(path,'rb') as f:
        while len(raw:=f.read(size))==size:
            a=array('f',raw)
            yield int(a[0]),a[5:5+h]

def coarse_variance(p):
    # Fraction of spatial variance retained by 420 m square averages.
    # Offset the periodic bins by 1/2 a block on each axis to reduce aliasing.
    avg=sum(p)/h
    var=sum((x-avg)**2 for x in p)/h
    if var<1e-6:return 0
    sums=0
    for dy in (0,12):
        for dx in (0,12):
            blocks=[0.]*64
            for y in range(n):
                b=((y+dy)%n//24)*8
                for i in range(y*n,(y+1)*n):blocks[b+(i+dx)%n//24]+=p[i]
            sums+=sum((x/576-avg)**2 for x in blocks)
    return sums/(256*var)

def measure(p):
    return (sum(p)/h,100*p.count(0.)/h,100*sum(x<10 for x in p)/h,
            100*sum(x<20 for x in p)/h,100*coarse_variance(p))

def report(path):
    print(path)
    rows=[(t,measure(p)) for t,p in fields(path) if 2400<=t<=5400]
    print("minutes, frames, mean g/m2, zero %, <10 %, <20 %, 420m variance %")
    for a,b in [(40,60),(60,90),(40,90)]:
        data=[r for t,r in rows if a*60<=t<=b*60]
        if data:print(a,b,len(data),*[round(mean(col),3) for col in zip(*data)])
for path in sys.argv[1:]:report(path)
