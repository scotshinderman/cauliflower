"""Compare linear radiance before exposure. Metrics use unsmoothed radiance without brightness fitting."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from pathlib import Path
import sys
root=Path(sys.argv[1])
def metal(n,w=400):
    k=800//w
    a=np.fromfile(root/f'metal{n}.rgba',np.float32)
    return a.reshape(500//k,k,w,k,4).mean((1,3))
def lum(a):
    return a[...,:3] @ [.2126,.7152,.0722]
def display(rgb):
    x=np.clip(2.2*rgb,0,1)
    return np.round(255*np.where(x<=.0031308,12.92*x,1.055*x**(1/2.4)-.055)).astype('uint8')
def pair(name,a,b,labels):
    h,w=a.shape[:2]
    im=Image.new('RGB',(2*w+4,h+36),'#161c24')
    draw=ImageDraw.Draw(im)
    font=ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf',15)
    for i,rgb in enumerate((a,b)):
        x=i*(w+4)
        im.paste(Image.fromarray(display(rgb)),(x,36))
        draw.text((x+10,9),labels[i],font=font,fill='white')
    im.save(root/(name+'.png'))
a=metal(2,200)
alpha=a[...,3:]
sun=a[...,:3]
ref=np.load(root/'cpu/mi-1_200.npy')
single=np.load(root/'mi2_200.npy')
y=1-(np.arange(125)[:,None,None]+.5)/125
sky=(1-y)*[.085,.108,.229]+y*[.006,.028,.182]
air=.03+.55*(1-y)**2
def finish(L):
    return (L+(1-alpha)*sky)*(1-air)+air*sky
# Match exactly the same sky fill on each side. Metrics below are sun-only.
fill=metal(3,200)[...,:3]-sun
pair('sun',sun,ref,['Metal   /   4 terms','Mitsuba   /   volpath'])
pair('matched',finish(sun+fill),finish(ref+fill),['Metal   /   Viewer','Mitsuba   /   Same fill'])
# Same normalized reconstruction filter on both linear frames. A separate
# overview for comparing broad lighting in the presence of Monte Carlo noise.
def overview(L):
    k=np.exp(-.5*(np.arange(-6,7)/2)**2)
    for axis in (0,1):
        L=np.apply_along_axis(lambda row:np.convolve(np.pad(row,6,mode='edge'),k/k.sum(),'valid'),axis,L)
    return L.repeat(2,0).repeat(2,1)
pair('overview',overview(finish(sun+fill)),overview(finish(ref+fill)),
     ['Metal    /    2 px filter','Mitsuba    /    2 px filter'])
def stats(label,a,b):
    u,v=lum(a),lum(b)
    print(label, 'Metal',round(u.mean(),6),'Mitsuba',round(v.mean(),6),'ratio',round(u.mean()/v.mean(),4))
direct=metal(1,200)
stats('single',direct,single)
stats('all sun',sun,ref)
stats('indirect sun',sun-direct[...,:3],ref-single)
stats('sun with shared fill',sun+fill,ref+fill)
for name,mask in [('directly lit',lum(direct)>.003),('shadowed', (lum(direct)<.0001)&(alpha[:,:,0]>.99))]:
    stats(name,sun[mask],ref[mask])
print('Highest 0.1% of pixels, fraction of Mitsuba radiance',np.sort(lum(ref).ravel())[-25:].sum()/lum(ref).sum())
# Each equal-size batch has a distinct RNG seed. Reconstruct batch means
# from the cumulative RGB means logged by the renderer. Use RGB for both
# sides here because the log does not contain per-channel sums.
log=root/'cpu/log'
if log.exists():
    rows=[line.split() for line in log.read_text().splitlines() if line.startswith('-1 ')]
    n=np.array([int(r[1]) for r in rows])
    totals=n*np.array([float(r[3]) for r in rows])
    batch=np.diff(totals,prepend=0)/np.diff(n,prepend=0)
    print('Batch RGB means',batch)
    print('Quartiles',np.percentile(batch,[25,50,75]))
    print('Relative shortfall vs median batch',1-sun.mean()/np.median(batch))

def studio():
    import mitsuba as mi
    mi.set_variant("scalar_rgb")
    with (root/"studio.pfm").open("rb") as f:
        for i in range(3): f.readline()
        a=np.fromfile(f,"<f4").reshape(360,666,3)[::-1].reshape(180,2,333,2,3).mean((1,3))
    b=np.array(mi.Bitmap(str(Path.home()/"Downloads/wdas_cloud/wdas_cloud_mitsuba_scene.exr")),dtype=np.float32)
    pair('studio',a/2.2,b/2.2,['Metal    /    WDAS camera','Mitsuba    /    WDAS reference'])
    sky=np.array([.03,.07,.23])
    stats("WDAS background subtracted",a-sky,b-sky)
    print('WDAS means',a.mean((0,1)),b.mean((0,1)),np.corrcoef(lum(a).ravel(),lum(b).ravel())[0,1])
studio()

