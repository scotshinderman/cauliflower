"""Compare rendered dark gaps on the common map grid. No simulation clock assumed."""
import subprocess,sys
from statistics import median

# One sample per original 35 m cell. Use the same red channel on all blue-white maps.
def maps(x):
    raw = subprocess.check_output(['ffmpeg','-v','error','-i',sys.argv[1],'-vf',
          f'crop=504:504:{x}:108,scale=96:96:flags=area,format=rgb24','-pix_fmt','rgb24','-f','rawvideo','-'])
    assert len(raw)==101*96*96*3
    for start in range(0,len(raw),96*96*3):
        yield raw[start:start+96*96*3:3]

def stats(r):
    # Local thickness from largest all-dark square. No edge wrapping.
    n=96
    dark=sorted(r)[n*n//10]
    lengths=[0]*(n+1)
    largest=0
    for y in range(n):
        last=0
        for x in range(n):
            h=lengths[x+1]
            lengths[x+1]=1+min(lengths[x],h,last) if r[y*n+x]<=dark else 0
            last=h
            largest=max(largest,lengths[x+1])
    return tuple(100*sum(a<=v for a in r)/len(r) for v in (32,48,64))+(largest*35,dark)
print("median dark area % at red <=32,48,64; largest square side in darkest decile (m); decile threshold")
for x in [26,548,1070]:
    print(x,*[round(median(col),2) for col in zip(*(stats(r) for r in maps(x)))])
