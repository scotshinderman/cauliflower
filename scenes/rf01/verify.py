"""Check the saved section against the independent column sum and report spatial scale."""
from array import array
from math import isfinite
import struct
import sys

def rho(z):
    pi = 1.0178 ** (287 / 1015) - 9.81 * z / (1015 * 289 * 1.00549)
    return 1e5 * pi ** (1015 / 287 - 1) / (287 * 289 * 1.00549)

n = int(sys.argv[2]) if len(sys.argv)>2 else 96
assert n in (96,192)
weights = [5*rho(k*5+2.5) for k in range(300)]
size = 20 + 4*(n*n+2*300*n)
worst = 0
count = 0
print("min   LWP mean    sd    corr(175m)    corr(350m)   peak|w|")
with open(sys.argv[1], 'rb') as f:
    while raw := f.read(size):
        if len(raw) != size:
            raise ValueError("partial frame")
        t, mean, sd, peak, row = struct.unpack_from('=ffffi',raw)
        a = array('f',raw[20:])
        if t != count*30 or not 0<=row<n or not all(map(isfinite,a)):
            raise ValueError(f"invalid frame {count}")
        count += 1
        p = a[:n*n]
        q = a[n*n+1::2]
        if min(p)<0 or min(q)<0 or abs(sum(p)/len(p)-mean)>.001:
            raise ValueError(f"invalid liquid at {t}")
        for x in range(n):
            path = sum(w*v for w,v in zip(weights,q[x::n]))
            worst = max(worst,abs(path-sum(p[r*n+x] for r in range(row,row+n//96))/(n//96)))
        if t%600==0:
            u = [x-mean for x in p]
            var = sum(x*x for x in u)
            def corr(d):
                d *= n//96
                if var<.01:
                    return float('nan')
                return sum(x*(u[i//n*n+(i+d)%n]+u[(i+n*d)%(n*n)])
                           for i,x in enumerate(u))/(2*var)
            print(f"{t/60:3.0f} {mean:10.3f} {sd:7.3f} {corr(5):12.3f} {corr(10):12.3f} {peak:9.3f}")
print(count,"frames, maximum section vs map discrepancy",worst,"g/m²")
if worst>.002 or count<2:
    raise ValueError("section check failed")
