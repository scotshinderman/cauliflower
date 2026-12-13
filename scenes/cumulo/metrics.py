"""Inspect native liquid tops, water conservation and projection in completed runs."""
from pathlib import Path
import sys
import numpy as np
from scipy.ndimage import gaussian_filter, maximum_filter, label


def summits(h, dx, shoulder):
    # Keep local maxima whose 32 m descent does not reach any higher maximum.
    s = gaussian_filter(h, 16/dx)
    candidates = (maximum_filter(s, 1+2*int(32/dx)) == s) & (s > 1200) & shoulder
    regions, count = label(candidates, np.ones((3, 3)))
    for index in range(1, count+1):
        y, x = np.argwhere(regions == index)[0]
        groups, _ = label(s >= s[y,x]-32, np.ones((3, 3)))
        if s[groups == groups[y,x]].max() <= s[y,x]+.01:
            yield round(s[y,x])


def report(path):
    feedback = np.loadtxt(path/"feedback.csv", delimiter=",", skiprows=1)
    water = np.loadtxt(path/"water.csv", delimiter=",", skiprows=1)
    assert feedback.shape == (31,7) and water.shape == (31,8)
    assert np.isfinite(feedback).all() and np.isfinite(water).all()
    assert np.array_equal(feedback[:,1], np.arange(31)*5)
    drift = abs(water[:,1]/water[0,1]-1).max()
    divergence = feedback[:,-1].max()
    assert drift < 1e-5 and divergence < 1e-5 and water[:,-2:].min() >= 0
    n = 192 if path.name.endswith("8") else 96
    dx = 1536/n
    heights = np.fromfile(path/"liquid-tops.f32", "<f4").reshape(31,n,n)
    y,x = np.mgrid[:n,:n]
    x = 640+(x+.5)*dx-1024
    y = (y+.5)*dx-800
    u,v = x*.838+y*.546, x*.546-y*.838
    shoulder = (u>260) & (u<670) & (abs(v)<310)
    lid = np.flatnonzero(heights.max(axis=(1,2)) >= 1856-dx/2)
    peaks = [list(summits(h,dx,shoulder)) for h in heights[:19]]
    print(path.name, "lid (s)", 5*lid[0] if len(lid) else "clear",
          "max peaks through 90 s", max(map(len,peaks)), "60/90 m", peaks[12], peaks[18],
          "drift %.3g div %.3g" % (drift,divergence))


for mode in ("baseline16","limited16","seeded16","limited8"):
    report(Path(sys.argv[1])/mode)
