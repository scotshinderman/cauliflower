"""Compare the native-growth baseline with three matched Metal experiments."""
from pathlib import Path
import sys, subprocess
import numpy as np
from PIL import Image,ImageDraw,ImageFont

baseline,out=map(Path,sys.argv[1:3])
font=ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',18)
cases={'value':baseline,'simplex':out/'same','detail':out/'local','growth':out/'branch'}

def read(key,index):
    with (cases[key]/f'moving-{index}.pfm').open('rb') as f:
        assert f.readline().strip()==b'PF'
        assert f.readline().split()==[b'960',b'540'] and float(f.readline())<0
        a=np.fromfile(f,'<f4').reshape(540,960,3)[::-1]
    assert np.isfinite(a).all() and a.min()>=0
    x=a*1.5
    y=np.clip(x*(2.51*x+.03)/(x*(2.43*x+.59)+.14),0,1)
    rgb=np.where(y<=.0031308,y*12.92,1.055*y**(1/2.4)-.055)
    img=np.round(rgb*255).astype('uint8')
    assert (img[:5]==img[0,0]).all()
    return Image.fromarray(img)

def pair(a,b,titles,wide):
    w,h=(640,360) if wide else (540,414)
    im=Image.new('RGB',(2*w+2,h+42),'#102032')
    draw=ImageDraw.Draw(im)
    for k,frame in enumerate((a,b)):
        x=(w+2)*k
        draw.text((x+15,9),titles[k],fill=('#e4ecf6','#91ebd7')[k],font=font)
        panel=frame.resize((w,h),Image.Resampling.LANCZOS) if wide else frame.crop((205,0,745,h))
        im.paste(panel,(x,42))
    return im

def encode(name,frames):
    w,h=frames[0].size
    cmd=['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}',
         '-r','15','-i','-','-c:v','libx264','-crf','14','-pix_fmt','yuv420p','-movflags',
         '+faststart',str(out/f'{name}.mp4')]
    with subprocess.Popen(cmd,stdin=subprocess.PIPE) as proc:
        for im in frames:
            proc.stdin.write(im.tobytes())
    assert proc.returncode==0
    frames[0].save(out/f'{name}.webp',save_all=True,append_images=frames[1:],
                   duration=[67]*60+[850],loop=0,quality=94,method=4)
    with Image.open(out/f'{name}.webp') as check:
        assert check.n_frames==61
    frames[-1].save(out/f'{name}.png')
    print(name,flush=True)

def compare(name,keys,titles,wide=False):
    frames=[]
    for i in range(61):
        a,b=[read(k,i) for k in keys]
        if not i and 'value' not in keys:
            assert np.array_equal(np.asarray(a),np.asarray(b))
        frames.append(pair(a,b,titles,wide))
    encode(name,frames)

if 'baseline' in sys.argv:
    compare('noise',('value','simplex'),('Value noise','Simplex noise'))
else:
    compare('before-after',('value','growth'),('Previous animation','Simplex with growing shoulders'),True)
    compare('motion',('detail','growth'),('Original motion','Staggered sphere growth'))
    compare('detail',('simplex','detail'),('Simplex noise','Simplex with lobe-local detail'))
    encode('crown',[read('growth',i) for i in range(61)])
