"""Create matched pairs, close-ups and a local stage browser."""
from pathlib import Path
import csv,subprocess,sys
root=Path(sys.argv[1])
titles=['Clip the base','Separate the lower band','Retain the upper body','Modulate the lower fog',
        'Advect wisps in six steps','Double wisp density','Merge by maximum','HERO_CLOUD · Sharpen']
parts=['''<!doctype html><meta charset="utf-8"><title>Basic Billowy · HERO_CLOUD</title>
<style>body{background:#101722;color:#e8eff8;font:16px/1.48 system-ui;max-width:1600px;margin:auto;padding:2vw}
p{max-width:930px;color:#beccdc}a,summary{color:#84e3d4}summary{cursor:pointer;padding:10px 0}
header{background:#101722;display:flex;position:sticky;top:0;padding:10px 0}header b{width:50%}
img{width:100%;display:block}h2{font-size:21px;margin-bottom:0}section{scroll-margin-top:50px}
nav{display:flex;gap:15px;flex-wrap:wrap}small{color:#beccdc}</style>
<h1>Basic Billowy · From the base to HERO_CLOUD</h1>
<p>Frame 1, fixed orthographic camera and the same Metal lighting throughout. Each branch continues from its own second density profile. The native branch started at the clipped Houdini particle VDB. The body bypasses the wisp processing and returns at the maximum merge.</p>
<p>Overlap compares the sum of voxel minima with the sum of maxima in world space. Only positive density contributes to the score and image. The saved VDBs retain signed results. Click any pair for full resolution.</p>
<nav><a href="#HERO_CLOUD">Final</a><a href="#cloudwispynoise1">Wisps</a><a href="#vdbcombine4">Merge</a><a href="metrics.csv">Metrics</a><a href="../corrected-chain/comparison.html">Earlier stages</a></nav>
<header><b>Houdini</b><b>Native C++</b></header>''']
def pair(k,ext='',crop=False):
    dst=k+('-base' if crop else ext)+'.png'
    command=['ffmpeg','-v','error','-y']
    for branch in ['reference','chain']:
        command+=['-i',root/branch/(k+'.vdb'+ext+'.png')]
    f='[0]crop=1200:196:48:510[a];[1]crop=1200:196:48:510[b];[a][b]hstack' if crop else 'hstack'
    subprocess.run(command+['-filter_complex',f,'-frames:v','1',root/dst],check=True)
    return f'<a href="{dst}"><img src="{dst}" alt="{dst}"></a>'
rows=list(csv.DictReader((root/'metrics.csv').open()))
assert len(rows)==len(titles)
for i,(row,label) in enumerate(zip(rows,titles),1):
    k=row['stage']
    parts.append(f'''<section id="{k}"><h2>{i:02} · {label}</h2><p>{k} · Density overlap {float(row["overlap"]):.2%} · Native mass {float(row["mass_ratio"]):.2%} of reference</p>
{pair(k)}<details {'open' if i in (5,8) else ''}><summary>Inspect the base</summary>{pair(k,crop=True)}</details>
<details><summary>Central slice</summary>{pair(k,'.slice')}</details></section>''')
(root/'comparison.html').write_text('\n'.join(parts))
