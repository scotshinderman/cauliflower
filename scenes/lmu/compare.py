"""Assemble the archive and continuation renders using a common camera and exposure."""
from pathlib import Path
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from PIL import Image

root=Path(sys.argv[1])
fig,axes=plt.subplots(2,4,figsize=(13,4.3),layout="constrained")
for i,(name,label) in enumerate([("archive","Archived LES"),("metal","CloudSim")]):
    for j,t in enumerate((0,10,30,60)):
        ax=axes[i,j]
        ax.imshow(Image.open(root/f"{name}-{t}.pfm.ppm"))
        ax.set_xticks([]);ax.set_yticks([])
        if i==0: ax.set_title(f"+{t} s")
        if j==0: ax.set_ylabel(label)
fig.suptitle("One minute from an established shallow cumulus field · 2 km view")
fig.text(.5,0,"Source: Jakub & Gregor (2022), LMU · DOI 10.57970/5d0k9-q2n86 · CC BY 4.0. Remapped and rendered with CloudSim.",ha="center",fontsize=8)
fig.savefig(root/"continuation.png",dpi=140,bbox_inches="tight",pad_inches=.15)
