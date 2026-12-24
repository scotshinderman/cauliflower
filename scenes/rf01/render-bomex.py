"""Render a 30 s BOMEX sequence with the RF01 executable."""
import argparse
from pathlib import Path
import subprocess
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('rf01', type=Path)
parser.add_argument('run', type=Path)
parser.add_argument('output', type=Path)
parser.add_argument('--follow', action='store_true')
parser.add_argument('--end', type=int, default=21600)
parser.add_argument('--start', type=int, default=0)
args = parser.parse_args()
if args.start < 0 or args.start % 30 or args.end % 30 or args.start >= args.end:
    parser.error('Choose increasing times in seconds on the 30 s clock')
frames = args.output / 'frames'
frames.mkdir(parents=True, exist_ok=True)
times = range(args.start, args.end + 1, 30)
for t in times:
    frame = frames / f'{t // 30:04d}.png'
    if frame.exists():
        continue
    volume = args.run / f'{t}.lzfse'
    deadline = time.monotonic() + (1200 if args.follow else 0)
    while not volume.exists():
        if time.monotonic() >= deadline:
            raise FileNotFoundError(volume)
        time.sleep(5)
    subprocess.run([args.rf01.resolve(), 'render', volume, frame, '960', '128', '-12', '64', '3600',
                    'filter=1'], check=True)
    print(t, frame.name, flush=True)
movie = args.output / 'bomex.mp4'
subprocess.run(['ffmpeg','-v','error','-y','-framerate','15','-start_number',str(args.start//30),
                '-i',str(frames/'%04d.png'),'-frames:v',str(len(times)),'-c:v','libx264',
                '-pix_fmt','yuv420p','-crf','15','-movflags','+faststart',str(movie)],check=True)
print(movie)
