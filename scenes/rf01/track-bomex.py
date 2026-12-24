"""Track one measured 3D liquid component in a 3.2 km BOMEX batch.
Pass the RF01 executable first. No density masks or shape edits.
"""
import argparse
import csv
import json
import math
import subprocess
from collections import defaultdict
from pathlib import Path
from types import SimpleNamespace

L = 3200.
N = 192
DX = L/N
DT = 10
def wrap(x):
    return (x + L/2) % L - L/2

def bodies(rf01, run, stop):
    data = subprocess.check_output([rf01,'clouds',run,'0',str(stop)])
    by_id, by_time = defaultdict(dict), defaultdict(list)
    for row in csv.DictReader(data.decode().splitlines()):
        cell = SimpleNamespace(**{k:float(v) for k,v in row.items()})
        by_id[int(cell.id)][int(cell.t)] = cell
        by_time[int(cell.t)].append(cell)
    return by_id, by_time

def rank(by_id, by_time):
    # Prefer large persistent bodies with room to distinguish their boundaries.
    scores = []
    for label, track in by_id.items():
        if len(track) < 10 or max(c.mass_kg for c in track.values()) < 250:
            continue
        gaps = []
        for t,c in track.items():
            if c.mass_kg < 150:
                continue
            def gap(p):
                dist = math.hypot(wrap(p.x-c.x), wrap(p.y-c.y))
                return dist - (math.sqrt(p.columns)+math.sqrt(c.columns))*DX/math.sqrt(math.pi)
            gaps.append(min((gap(p) for p in by_time[t] if p.id!=label and p.mass_kg>100),default=1000))
        if not gaps:
            continue
        free = sorted(gaps)[len(gaps)//2]
        peak = max(track.values(),key=lambda c:c.mass_kg)
        score = sum(math.sqrt(c.mass_kg) for c in track.values()) * min(700,max(50,free+150))
        scores.append((score,label,min(track),max(track),int(peak.t),int(peak.mass_kg),
                       int(peak.top),int(free),int(peak.x),int(peak.y)))
    print('score id start last peak_s peak_kg peak_top_m median_gap_m x y')
    for item in sorted(scores,reverse=True)[:12]:
        print(round(item[0]),*item[1:])

def path(track, times, yaw, distance, height, tilt):
    # Unwrap a seam crossing before averaging. A short Gaussian smooths jumps
    # in the center of mass on mergers. Keep the pitch and focal length fixed.
    points=[]
    for c in track.values():
        x,y = c.x,c.y
        if points:
            _,u,v = points[-1]
            x,y = u+wrap(x-u),v+wrap(y-v)
        points.append((c.t,x,y))
    for t in times:
        mid=max(points[0][0],min(points[-1][0],t))
        weights=[math.exp(-.5*((s-mid)/45)**2) for s,x,y in points]
        def mean(i):
            return sum(w*p[i] for w,p in zip(weights,points))/sum(weights)
        a=math.radians(yaw)
        yield t,mean(1)-distance*math.sin(a),mean(2)-distance*math.cos(a),height,yaw,tilt

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('rf01',type=Path)
    ap.add_argument('run',type=Path)
    ap.add_argument('--end',type=int,default=3600)
    ap.add_argument('--start',type=int)
    ap.add_argument('--track',type=int)
    ap.add_argument('--out',type=Path)
    ap.add_argument('--yaw',type=float,default=0)
    ap.add_argument('--distance',type=float,default=1350)
    ap.add_argument('--height',type=float,default=420)
    ap.add_argument('--tilt',type=float,default=-17)
    ap.add_argument('--span',type=int,default=2600)
    ap.add_argument('--width',type=int,default=1024)
    ap.add_argument('--samples',type=int,default=192)
    ap.add_argument('--fps',type=int,default=10)
    ap.add_argument('--stride',type=int,default=10)
    args=ap.parse_args()
    meta=json.loads((args.run/'run.json').read_text())
    if meta['interval_s']!=DT or meta['width']!=N or abs(meta['dx_m']-DX)>1e-5:
        ap.error('Expected the 192² compact batch at 10 s cadence')
    rf01=args.rf01.resolve()
    by_id,by_time=bodies(rf01,args.run,args.end)
    if args.track is None:
        return rank(by_id,by_time)
    track=by_id.get(args.track)
    if not track or not args.out or args.start is None:
        ap.error('Supply a listed --track, --start and fresh --out directory')
    if args.start%DT or args.end%DT or args.stride%DT or args.stride<=0 or args.start>args.end:
        ap.error('Choose saved times at multiples of 10 seconds')
    times=range(args.start,args.end+1,args.stride)
    if args.end<min(track) or args.start>max(track):
        ap.error('Requested interval misses the track')
    args.out.mkdir(parents=True)
    frames=args.out/'frames'
    frames.mkdir()
    with (args.out/'camera.csv').open('w') as f:
        writer=csv.writer(f)
        writer.writerow(['seconds','eye_x','eye_y','eye_z','yaw','tilt','mass_kg','top_m'])
        for i,(t,x,y,z,yaw,tilt) in enumerate(path(track,times,args.yaw,args.distance,args.height,args.tilt)):
            c=track.get(t)
            writer.writerow([t,x,y,z,yaw,tilt,c.mass_kg if c else '',c.top if c else ''])
            f.flush()
            subprocess.run([rf01,'render',args.run/f'{t}.lzfse',frames/f'{i:04d}.png',
                            *map(str,[args.width,args.samples,tilt,64,args.span,x,y,z,yaw]),'filter=1'],check=True)
            print(f'{i+1}/{len(times)}  t={t}',flush=True)
    subprocess.run(['ffmpeg','-v','error','-framerate',str(args.fps),'-i',frames/'%04d.png',
                    '-c:v','libx264','-crf','14','-pix_fmt','yuv420p','-movflags','+faststart',
                    args.out/'tracking.mp4'],check=True)

if __name__=='__main__':
    main()
