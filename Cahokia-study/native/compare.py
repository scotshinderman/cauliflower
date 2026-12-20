"""Compare CLI PPM/PFM output against the original study and motion renders."""
import argparse
import array
from pathlib import Path
import subprocess

p = argparse.ArgumentParser()
p.add_argument("output", type=Path)
p.add_argument("--study", type=Path, default=Path.home()/"Downloads/Cahokia-study")
p.add_argument("--linear", type=Path, help="Optional folder with original check/partial/masked PFM files")
a = p.parse_args()

def pixels(name, reference):
    test = (a.output/(name+".ppm")).read_bytes().split(b"\n",3)[3]
    expected = subprocess.check_output(["ffmpeg","-v","error","-i",reference,"-f","rawvideo","-pix_fmt","rgb24","-"])
    if test != expected:
        assert len(test)==len(expected)
        delta = [abs(x-y) for x,y in zip(test,expected) if x!=y]
        print(name, len(delta), "different channels, maximum",max(delta))
        return False
    print(name,"identical RGB")
    return True

def radiance(name):
    old = (a.linear/(name+".pfm")).read_bytes()
    new = (a.output/(name+".pfm")).read_bytes()
    if old != new:
        x,y = (array.array('f',data.split(b"\n",3)[3]) for data in (old,new))
        print(name, "maximum linear error", max(abs(i-j) for i,j in zip(x,y)))
        return False
    print(name, "identical linear RGB")
    return True

ok=True
for name,ref in [("partial","partial"),("check","render"),("masked","masked")]:
    ok &= pixels(name,a.study/(ref+".png"))
    if a.linear:
        ok &= radiance(name)
for frame in [0,72,144]:
    ok &= pixels(f"partial-{frame}",a.study/"Experiment1/frames"/f"{frame:04}.ppm")
raise SystemExit(0 if ok else 1)
