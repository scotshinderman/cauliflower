"""Package the full-volume triplet, with independent checks before display."""
import csv
import json
from pathlib import Path
import subprocess
import sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from measure import load, heights, summits, root

dest = root / 'physics'
modes='ABC'
names=['A    Procedural growth','B    Buoyancy + pressure','C    Moist convection']

def relief(h):
    # Linear altitude scale, 10 m isolines. +X is right and the front
    # camera is below the image looking along +Y.
    z=np.flipud(h)
    pixels=np.asarray(Image.fromarray(z.astype('float32')).resize((640,640),Image.Resampling.BILINEAR))
    colors=np.array([[24,33,47],[36,68,107],[52,134,162],[92,213,190],[254,229,144],[255,250,243]])
    anchors=[0,160,240,320,400,512]
    rgb=np.stack([np.interp(pixels,anchors,c) for c in colors.T],axis=-1)
    mask=np.asarray(Image.fromarray((z>0).astype('uint8')).resize((640,640),Image.Resampling.NEAREST))>0
    # Draw only across resolved slopes, without filling sharp cliffs.
    shade=np.minimum(pixels%10,10-pixels%10)/np.maximum(.1,np.hypot(*np.gradient(pixels)))
    rgb*=1-.35*(1-np.minimum(shade,1))[:,:,None]*(shade[:,:,None]>0)
    rgb[~mask]=[16,23,34]
    return Image.fromarray(rgb.astype('uint8'))

def process(mode,start,end):
    for t in range(start,end+1):
        field=load(mode,t)
        if not np.isfinite(field).all():raise ValueError((mode,t,'nonfinite'))
        h=heights(field,.5)
        relief(h).save(dest/f'{mode}top{t}.png')
        (dest/f'{mode}{t}.json').write_text(json.dumps([round(float(h.max()),1),round(float(field.sum(dtype=np.float64)*8))]))

def panel(view,t):
    canvas=Image.new('RGB',(1920,696),'#10151d')
    font=ImageFont.truetype('/System/Library/Fonts/HelveticaNeue.ttc',22)
    draw=ImageDraw.Draw(canvas)
    for i,m in enumerate(modes):
        canvas.paste(Image.open(dest/f'{m}{view}{t}.png'),(i*640,56))
        draw.text((i*640+18,12),names[i],fill='#9bf3de',font=font)
    draw.text((1820,12),f'{t:02d} s',fill='white',font=font)
    return canvas

def verify():
    meta={}
    for m in modes:
        assert np.array_equal(load(m,0),load('A',0))
        for view in ['front','side','top']:
            assert (dest/f'{m}{view}0.png').read_bytes()==(dest/f'A{view}0.png').read_bytes()
        meta[m]=[json.loads((dest/f'{m}{i}.json').read_text()) for i in range(61)]
    assert np.array_equal(load('B',-1),load('C',-1))
    for m in 'BC':
        with (root/m/'stats.csv').open() as f:
            rows=[{k:float(v) for k,v in r.items()} for r in csv.DictReader(f)]
        assert [r['second'] for r in rows]==list(range(61))
        for key in ['tracer']+(['water'] if m=='C' else []):
            err=max(abs(r[key]/rows[0][key]-1) for r in rows)
            print(m,key,'relative drift',err)
            assert err<1.e-4
        for key in ['peak_divergence','peak_residual']:
            peak=max(r[key] for r in rows)
            print(m,key,peak)
            assert peak<=1.01e-5
    (dest/'summary.json').write_text(json.dumps(meta))
    for view in ['front','side']:
        cmd=['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pixel_format','rgb24',
             '-s','1920x696','-framerate','8','-i','-','-c:v','libx264','-crf','14',
             '-pix_fmt','yuv420p','-movflags','faststart',str(root/(view+'.mp4'))]
        with subprocess.Popen(cmd,stdin=subprocess.PIPE) as proc:
            for t in range(61):
                frame=panel(view,t)
                proc.stdin.write(frame.tobytes())
                if t in (0,30,60):frame.save(root/f'{view}{t}.png')
        assert proc.returncode==0
    panel('top',60).save(root/'top60.png')

if __name__=='__main__':
    if sys.argv[2]=='verify':verify()
    else:process(sys.argv[2],int(sys.argv[3]),int(sys.argv[4]))
