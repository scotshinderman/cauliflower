from PIL import Image,ImageFont,ImageDraw
import sys,subprocess
from pathlib import Path
font=ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',16)
stages=[('vdbfromparticles2','Particle volumes'),('cloudclip3','Base clip'),('cloudadjustdensityprofile2','First density profile'),('cloudbillowynoise3','Billowy noise'),('cloudadjustdensityprofile3','Second density profile'),('cloudclip4','Lower slice'),('volumenoisefog1','Fog noise on lower slice'),('cloudwispynoise2','Wispy noise on lower slice'),('vdbcombine1','Final combined volume')]
def sheet(items,cols,w):
    h=w*9//16
    im=Image.new('RGB',((w+2)*cols-2,(h+36)*((len(items)+cols-1)//cols)),'#142130')
    d=ImageDraw.Draw(im)
    for j,(key,title) in enumerate(items):
        x=j%cols*(w+2);y=j//cols*(h+36)
        a=Image.open('karma.png' if key=='karma' else key+'.pfm.ppm').convert('RGB')
        im.paste(a.resize((w,h),Image.Resampling.LANCZOS),(x,y+36))
        d.text((x+13,y+8),title,font=font,fill='#e8f0fc')
    return im
if 'stages' in sys.argv:
    sheet(stages,3,416).save('all-stages.png')
    sheet([stages[i] for i in [0,3,4,8]],2,512).save('shape.png')
    Image.open('vdbcombine1.pfm.ppm').save('final.png')
if 'karma' in sys.argv:
    sheet([('vdbcombine1','Metal   /   Approximate scattering'),('karma','Karma XPU   /   Physical sky')],2,640).save('comparison.png')
if 'motion' in sys.argv:
    frames=[Image.open('motion/%03d.pfm.ppm'%i).convert('RGB') for i in range(1,74,4)]
    assert len(set(f.tobytes() for f in frames))==19
    frames[0].save('growth.webp',save_all=True,append_images=frames[1:],duration=[166]*18+[750],loop=0,quality=96)
    subprocess.run(['ffmpeg','-y','-loglevel','error','-framerate','6','-pattern_type','glob','-i','motion/*.pfm.ppm','-c:v','libx264','-crf','14','-pix_fmt','yuv420p','-movflags','faststart','growth.mp4'],check=True)
