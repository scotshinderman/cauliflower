"""Run Cloud Shape Generate offline. Comparison reads only final reference outputs."""
import argparse
import datetime
import json
import math
from pathlib import Path
import statistics
import subprocess
import tempfile
import time
from shape_cases import DEFAULT, validation_cases

BASE = Path.home() / "Downloads/Cahokia-study/Shape/independent"
BIN = Path("/var/tmp/cahokia-native/Cahokia-study/native/Cahokia.app/Contents/MacOS/Cahokia")


def read(path):
    pts = [tuple(map(float, row.split())) for row in path.read_text().splitlines()]
    if not pts or any(len(p) != 4 or not all(map(math.isfinite, p)) or p[3] <= 0
                      or p[1]+1e-5 < p[3] for p in pts):
        raise ValueError(f"Invalid flattened spheres in {path}")
    return pts


def stats(pts):
    pos = [p[:3] for p in pts]
    radii = [p[3] for p in pts]
    heights = sorted(p[1] for p in pts)
    nearest = [min(math.dist(a,b) for b in pos if a is not b) for a in pos]
    return dict(count=len(pts), radius=statistics.fmean(radii),
                radius_sd=statistics.pstdev(radii), nearest=statistics.fmean(nearest),
                height=statistics.fmean(heights), height90=heights[int(.9*len(pts))],
                top=max(p[1]+p[3] for p in pts),
                span=max(p[0]+p[3] for p in pts)-min(p[0]-p[3] for p in pts))


def mask(pts, axis):
    """Scan-convert projected spheres to a common 0.1-unit lattice."""
    rows = {}
    for p in pts:
        x, y, r = 10*p[0], 10*p[axis], 10*p[3]
        for j in range(math.ceil(y-r),math.floor(y+r)+1):
            w = math.sqrt(max(0, r*r-(j-y)**2))
            rows.setdefault(j,set()).update(range(math.ceil(x-w), math.floor(x+w)+1))
    return rows


def overlap(a,b):
    common = sum(len(v & b[k]) for k,v in a.items() if k in b)
    return common/(sum(map(len,a.values()))+sum(map(len,b.values()))-common)


def benchmark(actual, reference, baseline):
    expected = read(reference)
    other = read(baseline)
    result = dict(reference=str(reference), houdini=stats(expected), baseline=str(baseline))
    for axis, label in [(1,"front"),(2,"top")]:
        target = mask(expected,axis)
        result[label+"_iou"] = overlap(mask(actual,axis),target)
        result[label+"_houdini_iou"] = overlap(mask(other,axis),target)
    return result


def generate(binary, out, params, repeat):
    cmd = [str(params[key]) for key in DEFAULT]
    start = time.monotonic()
    subprocess.run([binary,"shape-generate",out,*cmd],check=True,stdin=subprocess.DEVNULL)
    elapsed = time.monotonic()-start
    path = out/f"shape{params['secniter']}.points"
    if repeat:
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run([binary,"shape-generate",tmp,*cmd],check=True,stdin=subprocess.DEVNULL)
            if any(f.read_bytes() != (Path(tmp)/f.name).read_bytes() for f in out.glob("*.points")):
                raise ValueError(f"Nondeterministic output at {out}")
    return path, elapsed


def summary(records):
    mean = statistics.fmean
    result = {}
    for group in sorted({r["group"] for r in records}):
        rows = [r for r in records if r["group"] == group]
        metrics = {}
        for key in rows[0]["native"]:
            ratios = [r["native"][key]/r["houdini"][key]-1 for r in rows]
            metrics[key] = dict(native=mean(r["native"][key] for r in rows),
                                houdini=mean(r["houdini"][key] for r in rows),
                                mean_abs_percent=100*mean(map(abs,ratios)))
        for key in ["front_iou","top_iou","front_houdini_iou","top_houdini_iou"]:
            metrics[key] = mean(r[key] for r in rows)
        result[group] = dict(cases=len(rows),metrics=metrics)
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--binary",type=Path,default=BIN)
    p.add_argument("--root",type=Path,default=BASE)
    p.add_argument("--suite",action="store_true",help="compare all cases and check determinism")
    p.add_argument("--reference",type=Path,default=BASE/"validation")
    for key, value in DEFAULT.items():
        p.add_argument("--"+key,type=type(value))
    args = p.parse_args()
    chosen = {k:v for k,v in vars(args).items() if k in DEFAULT and v is not None}
    if chosen and args.suite:
        p.error("Use individual parameters or --suite")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
    folder = args.root.resolve()/"runs"/stamp
    folder.mkdir(parents=True)
    jobs = {"native":dict(DEFAULT,**chosen)}
    if args.suite:
        metadata = json.loads((args.reference/"cases.json").read_text())
        jobs = dict(validation_cases())
        if jobs != metadata["cases"]:
            p.error("Reference parameters do not match this suite")
    records = []
    for name,params in jobs.items():
        path,elapsed = generate(args.binary,folder/name,params,args.suite)
        pts = read(path)
        row = dict(schema="cahokia.shape.independent.v1",run=stamp,case=name,
                   parameters=params,points=str(path),seconds=elapsed,native=stats(pts))
        if args.suite:
            group = "new-offset" if name.startswith("offset") else (
                "development" if params["seed"]<=5 else "new-seed")
            row.update(group=group,deterministic=True,houdini_version=metadata["houdini"])
            # Compare each target to a different seed of the same HIP profile.
            prefix=name.rsplit("-",1)[0]
            peers=[k for k in jobs if k.rsplit("-",1)[0]==prefix]
            peer=peers[(peers.index(name)+1)%len(peers)]
            row.update(benchmark(pts,args.reference/(name+".points"),args.reference/(peer+".points")))
        records.append(row)
        line = json.dumps(row,allow_nan=False)
        (path.parent/"shape.json").write_text(json.dumps(row,indent=2)+"\n")
        with (args.root/"runs.jsonl").open("a") as log:
            log.write(line+"\n")
        print(line,flush=True)
    if args.suite:
        from shape_report import report
        report(folder)
        (folder/"summary.json").write_text(json.dumps(summary(records),indent=2)+"\n")


if __name__ == "__main__":
    main()
