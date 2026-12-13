"""Pack the profile control and growth wedge. Arguments: --branch folder, study root."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import numpy as np
import subprocess, sys

previous, out = map(Path, sys.argv[1:3])
font = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',17)
variants = [('profile','A    Original motion'), ('roll','B    Stronger roll'),
            ('bank','C    Staggered towers'), ('fork','D    Nested growth')]

def frame(key, index):
    folder = previous if key=='previous' else out/key
    with (folder/f'moving-{index}.pfm').open('rb') as f:
        assert f.readline().strip()==b'PF'
        assert f.readline().split()==[b'960',b'540'] and float(f.readline())<0
        x=np.fromfile(f,'<f4').reshape(540,960,3)[::-1]*1.5
    assert np.isfinite(x).all() and x.min()>=0
    y=np.clip(x*(2.51*x+.03)/(x*(2.43*x+.59)+.14),0,1)
    rgb=np.where(y<=.0031308,12.92*y,1.055*y**(1/2.4)-.055)
    data=np.round(rgb*255).astype('uint8')
    assert (data[:5]==data[0,0]).all()
    return Image.fromarray(data)

def sheet(items, crop=False):
    w,h=(620,460) if crop else (560,315)
    image=Image.new('RGB',(2*w+2,(h+38)*(len(items)//2)),'#122133')
    draw=ImageDraw.Draw(image)
    for j,(im,title) in enumerate(items):
        x,y=j%2*(w+2),j//2*(h+38)
        view=im.crop((170,0,790,460)) if crop else im.resize((w,h),Image.Resampling.LANCZOS)
        image.paste(view,(x,y+38))
        draw.text((x+15,y+8),title,font=font,fill='#e2edf8' if not j else '#91e7db')
    return image

def encode(name,frames,loop=False):
    assert len(frames)==61
    w,h=frames[0].size
    args=['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}',
          '-r','15','-i','-','-c:v','libx264','-crf','14','-pix_fmt','yuv420p',
          '-movflags','faststart',str(out/f'{name}.mp4')]
    with subprocess.Popen(args,stdin=subprocess.PIPE) as proc:
        for im in frames:
            proc.stdin.write(im.tobytes())
    assert proc.returncode==0
    if loop:
        frames[0].save(out/f'{name}.webp',save_all=True,append_images=frames[1:],
                       duration=[67]*60+[850],loop=0,quality=94,method=4)
        with Image.open(out/f'{name}.webp') as check:
            assert check.n_frames==61
    frames[-1].save(out/f'{name}.png')

if 'density' in sys.argv:
    encode('density',[sheet([(frame('previous',i),'Previous profile'),
                              (frame('profile',i),'Two-pass profile')],True) for i in range(61)],True)
else:
    rows=[]
    for i in range(61):
        items=[(frame(key,i),label) for key,label in variants]
        if i==0:
            assert all(np.array_equal(np.asarray(im),np.asarray(items[0][0])) for im,_ in items)
        rows.append(sheet(items))
    encode('wedge',rows,True)
    del rows
    for key,_ in variants:
        encode(key,[frame(key,i) for i in range(61)])
