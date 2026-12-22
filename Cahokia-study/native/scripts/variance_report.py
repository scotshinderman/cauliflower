"""Summarize the sparse viewer's paired shadow experiment in scene-linear light."""
import csv
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from sampling_report import read_pfm


def smooth(field, radius=4):
    # Pool neighboring *variances*, never blur the rendered radiance.
    d = 2*radius+1
    x = np.pad(field, ((radius+1, radius),)*2).cumsum(0).cumsum(1)
    return (x[d:, d:]-x[d:, :-d]-x[:-d, d:]+x[:-d, :-d]) / (d*d)


def report(root):
    with (root/'moments.bin').open('rb') as f:
        w, h, n = map(int, f.readline().split())
        data = np.fromfile(f, '<f8').reshape(h, w, 6, 5)
    total, sq, paired, cross, replica = np.moveaxis(data, -1, 0)
    if not np.isfinite(data).all():
        raise ValueError('Nonfinite sample sums')
    mean = total/n
    # Sun color and aerial perspective in advanceWalk. All orders have
    # identical RGB ratios within a pixel, so luminance scaling is exact.
    y = (np.arange(h)+.5)/h
    sun = (1-.03-.55*y**2)[:, None, None]*np.array([2.69, 2.50, 1.93])
    lum = sun @ np.array([.2126, .7152, .0722])
    full = read_pfm(root/'full.pfm', (h,w,3))
    fill = read_pfm(root/'fill.pfm', (h,w,3))
    err = abs(full-fill-mean[:,:,5,None]*sun).max()
    print('Max linear reconstruction error', err)
    if err > 1e-4:
        raise ValueError('Sun decomposition failed')
    # Fixed spatial mask from the deterministic fill, independent of sampling.
    mask = np.max(abs(fill-fill[:, :1]),axis=2) > .005
    if not mask.any():
        raise ValueError('No cloud')
    scale = lum[:, :, None]**2
    var = (sq-total*mean)/(n-1)*scale
    shadow = paired/n*scale
    # Cov(X_i, sum X) allocates the cross terms once to each partner.
    cov = (cross-total*mean[:,:,5:])/(n-1)*scale
    den = var[:,:,5][mask].mean()
    if den <= 0:
        raise ValueError('No measured noise')
    avg = lambda v: v[mask].mean(axis=0)
    light = avg(mean*lum[:,:,None])
    scores = np.column_stack([light, light/light[5], avg(var)/den, avg(cov)/den,
                              avg(shadow)/den,
                              avg(shadow)/avg(var), avg(replica/n*lum[:,:,None])])
    names = ['1','2–4','5–16','17+','2+','All']
    with (root/'orders.csv').open('w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(['order','mean_Y','sun_share','standalone_var_over_total',
                         'covariance_share','shadow_var_over_total','shadow_fraction_within_order',
                         'replica_mean_Y'])
        for name, row in zip(names, scores):
            writer.writerow([name, *row])
            print(name, row.round(6))
    print('Pixels', mask.sum(), 'RMS noise', np.sqrt(den/n))
    assert np.isclose(scores[:4,3].sum(),1)

    def encode(rgb):
        a = np.clip(rgb, 0, 1)
        srgb = np.where(a<.0031308, 12.92*a, 1.055*a**(1/2.4)-.055)
        return Image.fromarray(np.rint(255*srgb).astype('uint8'))

    # Use a common scale for all three RMS maps. Clip local negative estimates
    # only for display. The table uses raw, unpooled measurements.
    all_v, vis_v = smooth(var[:,:,5]), smooth(shadow[:,:,5])
    ceiling = np.percentile(np.sqrt(np.maximum(all_v[mask],0)/n),99)
    palette = np.array([[7,14,26],[18,56,94],[40,146,157],[246,186,77],[255,249,213]])
    def heat(v):
        t = np.sqrt(np.maximum(v,0)/n)/ceiling
        rgb = np.stack([np.interp(t,np.linspace(0,1,5),col) for col in palette.T],axis=2)
        return Image.fromarray(rgb.astype('uint8'))

    sheet = Image.new('RGB', (1616, 850), '#0b1421')
    draw = ImageDraw.Draw(sheet)
    def label(x,y,text,size=22,color='#e7eff8',bold=False):
        face = ImageFont.truetype('/System/Library/Fonts/Helvetica.ttc',size,index=int(bold))
        draw.text((x,y), text, font=face, fill=color)

    def panel(col,y,title,img):
        x = 24+col*528
        label(x,y,title,22,bold=True)
        sheet.paste(img.crop((0,107,512,289)), (x,y+37))

    label(24,18,f'Seed 999    /    Sparse Metal    /    {n} samples per pixel',32,bold=True)
    label(24,64,'Sunlight by scattering order     •     Common exposure, with sky and atmospheric fill removed',21,'#a6c6d8')
    for col,k in enumerate([0,4,5]):
        panel(col,108,['Single scattering','Multiple scattering','All scattered sunlight'][col],
              encode(mean[:,:,k,None]*sun))
    label(24,355,'Estimated RMS noise of the rendered mean     •     9 × 9 pixel neighborhoods',21,'#a6c6d8')
    label(1184,355,'0',18)
    for i in range(260):
        color = tuple(int(np.interp(i/259,np.linspace(0,1,5),c)) for c in palette.T)
        draw.line((1212+i,358,1212+i,375),fill=color)
    label(1483,355,f'{ceiling:.3f} Y',18)
    share = scores[5,4]
    titles = [f'Shadow visibility   /   {share:.1%} of variance',
              f'Path and camera   /   {1-share:.1%} of variance', 'Total noise']
    for col,v in enumerate([vis_v,all_v-vis_v,all_v]):
        panel(col,400,titles[col],heat(v))
    label(24,649,'Order',20,'#a6c6d8')
    label(200,649,'Share of sunlight',20,'#a6c6d8')
    label(855,649,'Share of variance including covariance',20,'#a6c6d8')
    for i in range(4):
        y=685+39*i
        label(24,y,names[i],21)
        for x,ratio,color in [(200,scores[i,1],'#7cd7d2'),(855,scores[i,3],'#ffc671')]:
            label(x,y,f'{ratio:.3%}' if ratio < .0001 else f'{ratio:.2%}',20)
            draw.rectangle((x+110,y+6,x+580,y+18),fill='#213248')
            if ratio>0:
                draw.rectangle((x+110,y+6,x+110+470*ratio,y+18),fill=color)
    sheet.save(root/'variance.png')
    sheet = Image.new('RGB',(1616,365),'#0b1421')
    draw=ImageDraw.Draw(sheet)
    label(24,20,'Multiple scattering    /    Common exposure',30,bold=True)
    for col,k in enumerate([1,2,3]):
        panel(col,85,'Orders '+names[k],encode(mean[:,:,k,None]*sun))
    label(24,320,'All panels show the same camera crop and lighting. The deterministic sky and fill are excluded.',20,'#a6c6d8')
    sheet.save(root/'higher-orders.png')
    sheet = Image.new('RGB',(1056,262),'#0b1421')
    draw = ImageDraw.Draw(sheet)
    panel(0,15,'Single scattering',encode(mean[:,:,0,None]*sun))
    panel(1,15,'Single scattering   /   +5 EV',encode(32*mean[:,:,0,None]*sun))
    sheet.save(root/'single.png')


if __name__ == '__main__':
    report(Path(sys.argv[1]))
