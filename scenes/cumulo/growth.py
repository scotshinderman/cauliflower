"""Make the native animation and the crown comparison from linear PFM frames."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import subprocess
import numpy as np
import sys

root=Path(sys.argv[1])
font=ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',18)

def display(key,index):
    with (root/f'{key}-{index}.pfm').open('rb') as f:
        assert f.readline().strip()==b'PF'
        w,h=map(int,f.readline().split())
        assert (w,h)==(960,540) and float(f.readline())<0
        radiance=np.fromfile(f,'<f4').reshape(h,w,3)[::-1]
    assert np.isfinite(radiance).all() and radiance.min()>=0
    x=radiance*1.5
    y=np.clip(x*(2.51*x+.03)/(x*(2.43*x+.59)+.14),0,1)
    y=np.where(y<=.0031308,y*12.92,1.055*y**(1/2.4)-.055)
    return Image.fromarray(np.round(y*255).astype('uint8'))

def encode(name,frames):
    w,h=frames[0].size
    args=['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}',
          '-r','15','-i','-','-c:v','libx264','-crf','14','-pix_fmt','yuv420p','-movflags',
          '+faststart',str(root/f'{name}.mp4')]
    with subprocess.Popen(args,stdin=subprocess.PIPE) as proc:
        for frame in frames:
            proc.stdin.write(frame.tobytes())
    assert proc.returncode==0
    frames[0].save(root/f'{name}.webp',save_all=True,append_images=frames[1:],duration=[67]*60+[850],loop=0,quality=94,method=4)
    with Image.open(root/f'{name}.webp') as check:
        assert check.n_frames==61
    frames[-1].save(root/f'{name}.png')

full,paired=[],[]
for index in range(61):
    fixed,moving=[display(key,index) for key in ('fixed','moving')]
    if index==0:
        assert np.array_equal(np.asarray(fixed),np.asarray(moving))
    if index>0:
        assert not np.array_equal(np.asarray(full[-1]),np.asarray(moving))
    assert np.all(np.asarray(moving)[:6]==np.asarray(moving)[0,0])
    full.append(moving)
    pair=Image.new('RGB',(1042,464),'#122132')
    pen=ImageDraw.Draw(pair)
    for x,title,im,color in [(0,'Fixed noise',fixed,'#e0eaf6'),(522,'Noise carried by the lobes',moving,'#9ee6dd')]:
        pen.text((x+16,10),title,color,font)
        pair.paste(im.crop((210,0,730,422)),(x,42))
    paired.append(pair)
encode('crown',full)
encode('noise-comparison',paired)
