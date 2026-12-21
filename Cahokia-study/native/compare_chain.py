"""Compare the calibrated, accumulated Basic Billowy branch in fixed framing."""
import argparse, json, os, shutil, subprocess
from pathlib import Path
from billowy import DEFAULT, STAGES

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--root',type=Path,default=DEFAULT)
parser.add_argument('--bin-dir',type=Path,default=Path('/var/tmp/cahokia-native/Cahokia-study/native'))
parser.add_argument('--report-only',action='store_true')
args=parser.parse_args()
root=args.root.resolve()
cahokia=args.bin_dir/'Cahokia.app/Contents/MacOS/Cahokia'
dest=root/'corrected-chain'
ref=dest/'reference'
chain=dest/'chain'
for d in [ref,chain]: d.mkdir(exist_ok=True,parents=True)
env=dict(os.environ,CAHOKIA_FLOW_BASIS=str(root/'flow/basis.bin'),
         CAHOKIA_XNOISE_BASIS=str(root.parent/'Mountain/reference/basis.bin'))
source=root/'reference/cloudclip5.vdb'
parts=['''<!doctype html><meta charset="utf-8"><title>Basic Billowy · Four stages</title>
<style>
body{background:#101620;color:#e8eff8;font:16px/1.55 system-ui;max-width:1536px;margin:auto;padding:2vw}
h1{font-size:30px;margin-bottom:4px}p{max-width:960px;color:#bbcadd;margin:0 0 14px}
header{position:sticky;top:0;display:flex;background:#101620;padding:12px 0;color:#84ddcf;z-index:1}
header b{width:50%}h2{font-size:20px;margin:12px 0 3px}img{display:block;width:100%}
summary{cursor:pointer;padding:10px 0;color:#a6c7e6}article{border-bottom:1px solid #344255;padding:12px 0}
a{color:#84ddcf}nav{display:flex;gap:20px;flex-wrap:wrap}article{scroll-margin-top:50px}
</style>
<h1>Basic Billowy · Four stages</h1>
<p>Frame 1 starts from the same clipped Houdini VDB. Each native stage uses its own preceding result.
Both columns use the same Metal renderer, lighting and camera. Select an image for full resolution.
Overlap sums voxel minima and divides by the sum of maxima.</p>
<nav><a href="#profile1">Density</a><a href="#billowy2">Large lobes</a><a href="#billowy3">Fine detail</a><a href="#profile3">Final profile</a><a href="metrics.json">Measurements</a></nav>
<header><b>Houdini density</b><b>Native density</b></header>''']
labels=['First density profile','Billowy Noise 2 · Four iterations','Billowy Noise 3 · Fine detail with Worley erosion','Second density profile']
rows=[]
def image(name):
    return f'<a href="{name}.png"><img alt="{name}" src="{name}.png"></a>'
for index,(stage,node) in enumerate(STAGES):
    target=ref/(stage+'.vdb')
    output=chain/(stage+'.vdb')
    log=chain/(stage+'.json')
    if not args.report_only:
        shutil.copyfile(root/'reference'/(node+'.vdb'),target)
        line=subprocess.check_output([cahokia,'billowy',stage,source,output,target],text=True,env=env)
        log.write_text(line)
        subprocess.run([cahokia,'billowy-preview',target,output],check=True)
    row=json.loads(log.read_text())
    assert row['stage']==stage
    row.update(node=node,input=str(source),output=str(output),expected=str(target))
    rows.append(row)
    source=output
    for suffix,crop in [('',None),('-detail','crop=580:460:248:102'),('-slice',None)]:
        ext='.slice.png' if suffix=='-slice' else '.png'
        filt=f'[0:v]{crop}[l];[1:v]{crop}[r];[l][r]hstack' if crop else 'hstack'
        subprocess.run(['ffmpeg','-y','-v','error','-i',str(target)+ext,'-i',str(output)+ext,
                        '-filter_complex',filt,'-frames:v','1',dest/(stage+suffix+'.png')],check=True)
    parts.append(f'''<article id="{stage}"><h2>0{index+1} · {labels[index]}</h2>
<p>{node} · Density overlap {row['overlap']:.3%} · Native mass {row['mass_ratio']:.2%} of Houdini</p>
{image(stage)}
<details {'open' if index==3 else ''}><summary>Inspect crown and left shoulder</summary>{image(stage+'-detail')}</details>
<details><summary>Central density slice</summary>{image(stage+'-slice')}</details></article>''')
parts.append('<p>Stops before the wispy branch, final blur and HERO_CLOUD. The native fine pass uses approximate cellular noise.</p>')
(dest/'comparison.html').write_text('\n'.join(parts))
(dest/'metrics.json').write_text(json.dumps(rows,indent=2)+'\n')
