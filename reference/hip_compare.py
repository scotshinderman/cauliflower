from hip_display import show
from PIL import Image, ImageDraw, ImageFont
from pathlib import Path
import numpy as np
font=ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',17)
items=[('vdbcombine1','Houdini volume'),('native-points/combined','Metal   /   Houdini points'),('generated/combined','Metal   /   Native points')]
for key,title in items:
    show(key,1.5).save(key+'.png')
    if key!='vdbcombine1':
        with Image.open(key+'.pfm.ppm') as im: im.save(key+'-original.png')
def make(keys,w,file):
    h=w*9//16
    out=Image.new('RGB',(len(keys)*(w+2)-2,h+40),'#122132')
    d=ImageDraw.Draw(out)
    for i,k in enumerate(keys):
        name,title=items[k]
        x=i*(w+2)
        d.text((x+14,9),title,font=font,fill='white' if k==0 else '#95e8e4')
        out.paste(Image.open(name+'.png').resize((w,h),Image.Resampling.LANCZOS),(x,40))
    out.save(file)
make([0,1,2],448,'native-comparison.png')
make([0,1],640,'native-pair.png')
make([0,2],640,'independent-pair.png')
