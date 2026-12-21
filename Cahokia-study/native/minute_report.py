"""Compare the seed-999 minute runs. Requires numpy, Pillow and ffmpeg."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import csv
import numpy as np
import subprocess
import sys

root = Path(sys.argv[1])
modes = ['natural', 'enhanced']
white, muted, mint = '#f1f6ff', '#a9bdd3', '#8ce6d1'


def label(im, xy, text, size, color=white, align='lm'):
    font = ImageFont.truetype('/System/Library/Fonts/Supplemental/Arial Bold.ttf', size)
    ImageDraw.Draw(im).text(xy, text, font=font, fill=color, anchor=align)


def raw(key, kind):
    shape = (320, 592, 4) if kind == 'linear' else (300, 384, 4)
    return np.memmap(root / key / (kind + '.f32'), 'f', mode='r').reshape((-1, *shape))


def preview(key, frame):
    rgb = raw(key, 'linear')[frame, :, :, :3]
    assert np.isfinite(rgb).all()
    # One exposure for the entire wedge. Do not normalize individual frames.
    v = np.clip(2 * rgb, 0, 1)
    return Image.fromarray(np.rint(255 * v**(1/2.2)).astype('uint8'))


def canvas(width, height, title, frame):
    im = Image.new('RGB', (width, height), '#101924')
    label(im, (24, 34), title, 29)
    label(im, (width - 24, 34), f'{3*frame:02d} / 60 s', 27, mint, 'rm')
    ImageDraw.Draw(im).rectangle((0, 65, width * frame // 20, 68), fill=mint)
    return im


def grid(frame):
    im = canvas(2048, 862, 'HERO_CLOUD    /    999       •       Thermal core width and edge mixing', frame)
    label(im, (12, 116), 'm/s²', 20, muted)
    for i, width in enumerate([20, 68]):
        left = 76 + 990*i
        label(im, (left+486, 95), f'{width} m', 24, mint, 'mm')
        for j, mode in enumerate(modes):
            x = left + 488*j
            label(im, (x+242, 126), mode.title(), 22, muted, 'mm')
            for r, strength in enumerate([10, 20, 40]):
                y = 150 + r*234
                if not (i or j):
                    label(im, (12, y+114), f'{strength/1000:.2f}', 22)
                pic = preview(f'{width}-{strength}-{mode}', frame)
                im.paste(pic.crop((70, 80, 554, 308)), (x, y))
    return im


def close(frame, width):
    im = canvas(1920, 878, f'{width} m    /    0.04 m/s²       •       Crown and front shoulder', frame)
    for j, mode in enumerate(modes):
        x = 10 + j*956
        label(im, (x+472, 104), mode.title(), 28, muted, 'mm')
        pic = preview(f'{width}-40-{mode}', frame)
        im.paste(pic.crop((186, 88, 422, 272)).resize((944, 736), Image.Resampling.LANCZOS), (x, 136))
    return im


def section(frame, width):
    im = canvas(1920, 676, f'{width} m    /    0.04 m/s²       •       Liquid water and in-plane velocity', frame)
    for j, mode in enumerate(modes):
        x = 10 + j*956
        label(im, (x+472, 100), mode.title(), 26, muted, 'mm')
        data = raw(f'{width}-40-{mode}', 'slice')[frame]
        # Highlight weak condensate separately from the opaque core.
        a = np.sqrt(np.clip(data[62:182, 88:324, 2][::-1]/2, 0, 1))
        rgb = [24, 44, 70] + a[..., None]*[226, 208, 185]
        q = data[62:182, 88:324, 2][::-1]
        rgb[(q >= .001) & (q < .05)] = [34, 144, 144]
        im.paste(Image.fromarray(rgb.astype('uint8')).resize((944,480), Image.Resampling.BILINEAR), (x, 126))
        draw = ImageDraw.Draw(im)
        for k in range(66, 180, 6):
            for i in range(92, 322, 6):
                u = (data[k,i,0]+data[k,i-1,0])/2
                w = (data[k,i,1]+data[k-1,i,1])/2
                a, b = x+2+(i-88)*4, 128+(181-k)*4
                line = (a,b,a+u*22,b-w*22)
                if np.hypot(u,w) < .07:
                    continue
                draw.line(line, '#192230', 4)
                draw.line(line, '#ffc55a', 2)
                c, d = line[2:]
                draw.ellipse((c-2,d-2,c+2,d+2), fill='#ff8258')
    label(im, (24, 640), 'y = 694 m    /    944 × 480 m    /    Teal = 0.001–0.05 g/m³    /    Orange dots mark velocity tips    /    22 px = 1 m/s', 22, muted)
    return im


def movie(name, draw):
    first = draw(0)
    proc = subprocess.Popen(['ffmpeg','-hide_banner','-loglevel','error','-y','-f','rawvideo',
        '-pix_fmt','rgb24','-s',f'{first.width}x{first.height}','-r','4','-i','-',
        '-vf','fps=24','-c:v','libx264','-crf','14','-pix_fmt','yuv420p','-movflags','+faststart',
        str(root/(name+'.mp4'))], stdin=subprocess.PIPE)
    for f in range(21):
        pic = draw(f)
        if f == 20:
            pic.save(root/(name+'.png'))
        proc.stdin.write(pic.tobytes()*(3 if f == 0 else 6 if f == 20 else 1))
    proc.stdin.close()
    if proc.wait():
        raise RuntimeError(name)


def metrics():
    # Fixed vertical section. Follow the upper liquid envelope, measuring
    # vertical and horizontal flow at it. The contour is not a material surface.
    with (root/'comparison.csv').open('w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow(['case', 'seconds', 'liquid_kg', 'max_abs_w', 'peak_div',
                         'top_m', 'rim_up_pct', 'median_rim_w', 'median_abs_rim_u',
                         'crown_span_m', 'section_liquid_kg_per_m'])
        for width in [20, 68]:
            for strength in [10, 20, 40]:
                pair = f'{width}-{strength}-'
                for mode in modes:
                    key = pair + mode
                    slices = raw(key, 'slice')
                    assert len(slices) == len(raw(key, 'linear')) == 21
                    with (root/key/'stats.csv').open() as src:
                        stats = {float(x['seconds']): x for x in csv.DictReader(src)}
                    div = max(float(x['div']) for x in stats.values())
                    assert div < 1e-4
                    for frame, data in enumerate(slices):
                        assert np.isfinite(data).all()
                        q = data[..., 2]
                        h = np.max((q > .05)*np.arange(300)[:, None], axis=0)
                        x = np.where(h >= 120)[0]
                        k = h[x]
                        u = .5*(data[k,x,0] + data[k,x-1,0])
                        w = .5*(data[k,x,1] + data[k-1,x,1])
                        row = stats[frame*3]
                        writer.writerow([key, frame*3, row['liquid_kg'], row['max_w'], div,
                                         (h.max()+1)*4, round(100*np.mean(w>0),1),
                                         round(float(np.median(w)),3),round(float(np.median(abs(u))),3),
                                         4*len(x), round(float(q.sum()*.016),2)])
                for field in ('linear','slice'):
                    assert np.array_equal(*(raw(pair + m, field)[0] for m in modes))


if __name__ == '__main__':
    if len(sys.argv) == 2:
        metrics()
        movie('wedge', grid)
    for width in map(int, sys.argv[2:] or [20,68]):
        movie(f'crown-{width}', lambda f: close(f, width))
        movie(f'section-{width}', lambda f: section(f, width))
