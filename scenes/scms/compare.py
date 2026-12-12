"""Plot workshop diagnostics. Arguments: output root, SCALE cloud_top.png, QHYD_overlay.05400.png."""
import csv
from pathlib import Path
import sys
import numpy as np
from PIL import Image
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

root, curve, cross = map(Path, sys.argv[1:])
raster = np.asarray(Image.open(curve).convert("L"))
if raster.shape != (2800, 2800):
    raise ValueError("calibration requires original SCALE-SDM cloud_top.png")
# Tick centers read from the distributed plot. Take the median dark pixel
# in the data region at each published 120 s sample (line has finite width).
times = np.arange(0, 10801, 120)
reference = []
for t in times:
    x = round(413 + t * (2388 - 413) / 10000)
    ys = np.flatnonzero(raster[850:2320, x] < 64) + 850
    reference.append((2315 - np.median(ys)) * 8000 / (2315 - 404))
reference = np.array(reference)
# Near the first vertical transition the rasterized line bleeds into the previous sample.
reference[reference < 100] = 0
fig, ax = plt.subplots(figsize=(8, 4.3), layout="constrained")
ax.plot(times / 60, reference / 1000, color="black", label="SCALE–SDM · published figure")
with (root/"comparison.csv").open("w") as out:
    writer = csv.writer(out)
    series = [times, np.round(reference, -1)]
    for folder, label in [("250m","250 m"), ("125m","125 m")]:
        sim = np.genfromtxt(root/folder/"series.csv", names=True, delimiter=",")
        if not np.array_equal(sim["seconds"], times):
            raise ValueError("missing time samples")
        series.append(sim["top_m"])
        ax.plot(times/60, sim["top_m"]/1000, label=f"CloudSim · {label}")
    writer.writerow(["seconds","reference_approx_m","250m","125m"])
    writer.writerows(zip(*series))
ax.axvline(60, color=".6", ls=":", lw=1)
ax.set(xlabel="Elapsed simulation time (min)", ylabel="Cloud top (km)", ylim=(0,8.35), xlim=(0,180))
ax.legend(frameon=False); fig.savefig(root/"cloud-top.png",dpi=160); plt.close(fig)

fig, axes = plt.subplots(2, 2, figsize=(9, 7),layout="constrained")
for col,(folder,n) in enumerate([("250m",40),("125m",80)]):
    a = np.genfromtxt(root/folder/"xz-5400.csv",names=True,delimiter=",")
    for row,(field,cmap,limits,title) in enumerate([
        ("liquid_g_kg","Blues",(0,2),"Liquid water (g/kg)"),
        ("w_m_s","RdBu_r",(-6,6),"Vertical velocity (m/s)")]):
        ax = axes[row,col]
        im = ax.imshow(a[field].reshape(-1,n),origin="lower",extent=(0,10,0,8),cmap=cmap,
                       vmin=limits[0],vmax=limits[1],interpolation="nearest")
        ax.set(xlabel="x (km)",ylabel="Height (km)",title=f"{folder} · {title}")
    fig.colorbar(im,ax=axes[1,col],shrink=.7)
fig.colorbar(axes[0,1].images[0],ax=axes[0,:],shrink=.7)
fig.suptitle("SCMS central vertical slice · 90 minutes")
fig.savefig(root/"central-slices.png",dpi=160)

# The reference image provides geometry without a calibrated grayscale legend.
# Preserve its displayed intensity; do not infer mixing ratio from brightness.
img = np.asarray(Image.open(cross).convert("L"))
if img.shape != (956,1117):
    raise ValueError("expected original workshop central-plane image")
fig, axes = plt.subplots(1,3,figsize=(12,3.9),layout="constrained",sharey=True)
axes[0].imshow(img[159:794,163:958],extent=(0,10,0,8),cmap="gray",vmin=0,vmax=255)
axes[0].set_title("SCALE–SDM · 90 min")
for ax,folder,n,t in zip(axes[1:],["250m","125m"],[40,80],[6000,5400]):
    data=np.genfromtxt(root/folder/f"xz-{t}.csv",names=True,delimiter=",")
    a=data["liquid_g_kg"].reshape(-1,n)
    ax.imshow(a,extent=(0,10,0,8),origin="lower",cmap="gray",vmin=0,vmax=2,
              interpolation="nearest")
    ax.set_title(f"CloudSim {folder} · {t//60} min")
for ax in axes:
    ax.set(xlabel="x (km)",aspect="equal")
axes[0].set_ylabel("Height (km)")
fig.suptitle("Central cloud outline near 40 min after first cloud\nReference grayscale as published; simulation white = 2 g/kg")
fig.savefig(root/"cloud-age.png",dpi=150)
