import numpy as np
from PIL import Image
from pathlib import Path
def show(key,exposure):
    with open(key+'.pfm','rb') as f:
        assert f.readline().strip()==b'PF'
        w,h=map(int,f.readline().split())
        assert float(f.readline())<0
        a=np.fromfile(f,'<f4').reshape(h,w,3)[::-1]
    x=a*exposure
    t=np.clip((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0,1)
    v=np.where(t<=.0031308,t*12.92,1.055*t**(1/2.4)-.055)
    return Image.fromarray(np.round(v*255).astype('uint8'))
if __name__=='__main__':
    for key in ['vdbcombine1','diffuse']:
        show(key,1.5).save(key+'-filmic.png')
