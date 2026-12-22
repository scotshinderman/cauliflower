"""Same-input tests for Basic Billowy and an optional accumulated chain."""
import argparse
import datetime
import json
from pathlib import Path
import shutil
import subprocess

STAGES = [
    ("profile1", "cloudadjustdensityprofile1"),
    ("billowy2", "cloudbillowynoise2"),
    ("billowy3", "cloudbillowynoise3"),
    ("profile3", "cloudadjustdensityprofile3"),
]
DEFAULT = Path.home()/"Downloads/Cahokia-study/Billowy"


def report(root, records,reports):
    parts = ['''<!doctype html><meta charset="utf-8"><title>Basic Billowy · VDB comparisons</title>
<style>body{background:#101925;color:#eaf1fa;font:15px system-ui;margin:30px auto;max-width:1440px;padding:0 22px}
header,section{display:grid;grid-template-columns:1fr 1fr;gap:10px}
header{position:sticky;top:0;background:#101925;padding:12px 0;color:#85e7d8}
img{display:block;width:100%}p,summary{color:#bbcfdf}summary{cursor:pointer;padding:10px 0}
article{border-top:1px solid #405065;margin-top:12px}a{color:#98e8db}h2{font-size:19px}</style>
<h1>Basic Billowy · Density and displacement</h1>
<p>Both sides use the same Metal lighting and camera. Each isolated test starts with the preceding Houdini output. The accumulated tests start at cloudclip5 and carry native density forward.</p>
<p>Overlap is the sum of voxel minima divided by the sum of maxima. The unchanged score uses the input without any processing. Mass is total native density relative to Houdini. The slice crosses z = 0.</p>
<header><b>Houdini</b><b>Native C++</b></header>''']
    for row in records:
        paths = [Path(row[k]).relative_to(root) for k in ("expected","output")]
        def pair(suffix):
            return '<section>'+''.join(f'<a href="{p}{suffix}"><img loading="lazy" alt="{p.stem}" src="{p}{suffix}"></a>' for p in paths)+'</section>'
        parts.append(f'''<article><h2>{row["mode"]} · {row["node"]}</h2>
<p>Overlap {row["overlap"]:.4%} &nbsp; · &nbsp; Unchanged {row["unchanged_overlap"]:.4%} &nbsp; · &nbsp; Mass {row["mass_ratio"]:.3f}× &nbsp; · &nbsp; Mean absolute error {row["mae"]:.6g}</p>
{pair(".png")}<details><summary>Compare density slices</summary>{pair(".slice.png")}</details></article>''')
    (reports/"comparison.html").write_text("\n".join(parts))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root",type=Path,default=DEFAULT)
    p.add_argument("--bin-dir",type=Path,default=Path("/var/tmp/cahokia-native/Cahokia-study/native"))
    p.add_argument("--chain",action="store_true",help="also evaluate accumulated native output")
    p.add_argument("--measure",action="store_true",help="score existing VDBs without regenerating")
    p.add_argument("--skip-render",action="store_true")
    p.add_argument("--reports",type=Path,help="optional separate directory for JSON and HTML")
    args = p.parse_args()
    root = args.root.resolve()
    cahokia = args.bin_dir/"Cahokia.app/Contents/MacOS/Cahokia"
    reports = args.reports.resolve() if args.reports else root
    reports.mkdir(parents=True,exist_ok=True)
    reference = root/"reference"
    start = reference/"cloudclip5.vdb"
    stamp = datetime.datetime.now(datetime.timezone.utc).isoformat()
    rows = []
    # The first native profile is identical in both modes. Reuse it.
    for mode in (["native","chain"] if args.chain else ["native"]):
        dest = root/mode
        if not args.measure:
            dest.mkdir(exist_ok=True,parents=True)
        source = start
        for stage, node in STAGES:
            if mode=="chain" and stage=="profile1":
                source = root/"native/profile1.vdb"
                continue
            expected = reference/(node+".vdb")
            output = dest/(stage+".vdb")
            cmd = [cahokia,"billowy","measure" if args.measure else stage,source,output,expected]
            row = json.loads(subprocess.check_output(cmd,text=True))
            if args.measure:
                row["measurement_seconds"] = row.pop("seconds")
            row.update(stage=stage,node=node,run=stamp,mode="Isolated" if mode=="native" else "Accumulated",
                       input=str(source),expected=str(expected),output=str(output))
            line = json.dumps(row,allow_nan=False)
            print(line,flush=True)
            with (reports/"runs.jsonl").open("a") as log:
                log.write(line+"\n")
            rows.append(row)
            source = expected if mode=="native" else output
    (reports/"metrics.json").write_text(json.dumps(rows,indent=2)+"\n")
    if not args.skip_render:
        files = dict.fromkeys(Path(row[k]) for row in rows for k in ("expected","output"))
        needed = [f for f in files if any(not png.exists() or png.stat().st_mtime<f.stat().st_mtime
                  for png in [Path(str(f)+ext) for ext in (".png",".slice.png")])]
        if needed:
            subprocess.run([cahokia,"billowy-preview",*needed],check=True)
        if reports != root:
            for f in files:
                for suffix in (".png",".slice.png"):
                    target=reports/(str(f.relative_to(root))+suffix)
                    target.parent.mkdir(parents=True,exist_ok=True)
                    shutil.copy2(str(f)+suffix,target)
        report(root,rows,reports)


if __name__=="__main__":
    main()
