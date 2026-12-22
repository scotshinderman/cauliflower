"""Diagnostics for the hero-thermo command. No geometry or intensity fitting."""
from pathlib import Path
import sys
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap, Normalize
from PIL import Image, ImageDraw, ImageFont

root = Path(sys.argv[1])
original = Path(sys.argv[2])
shape = (300, 384, 384)

def field(name, dims):
    return np.memmap(root / (name + ".f32"), mode="r", dtype="<f4", shape=dims)

rho = field("levels", (300, 4))[:, 0]
b, liquid = np.moveaxis(field("thermo", shape + (2,)), -1, 0)
target = field("target", shape)
# Columns are along the native front view, independent of path tracer noise.
control = target.sum(axis=1, dtype=np.float64)
recovered = liquid.sum(axis=1, dtype=np.float64) * rho[:, None] * 1000
print("Front column L1 / total", np.abs(control-recovered).sum()/control.sum())
print("Buoyancy range (m/s²)", float(b.min()), float(b.max()))
print("Peak liquid (g/kg)", float(liquid.max())*1000)

# Cut through the strongest acceleration and the most water-rich layer.
_, j, _ = np.unravel_index(b.argmax(), shape)
k = (liquid.sum(axis=(1,2))*rho).argmax()
height, depth = 4*k+2, 4*j+2
print("Sections at y, z (m)", depth, height)
fig, axes = plt.subplots(2,1,figsize=(10.4,8.4),dpi=135)
fig.patch.set_facecolor("#101823")
fig.subplots_adjust(left=.095,right=.92,top=.885,bottom=.174,hspace=.42)
fig.text(.095,.957,"Initial buoyancy   /   Seed 999",fontsize=18,color="white",weight="bold")
fig.text(.095,.917,"After horizontal mean removal     •     White contour at 0.02 g/m³ liquid water",
         color="#c4d4e4",fontsize=11)
knots = [-2,0,2,6,10,15]
colors = ["#329de1","#182333","#682b54","#cf5039","#ff9f36","#fff9aa"]
cmap = LinearSegmentedColormap.from_list("buoy",list(zip((np.array(knots)+2)/17,colors)),1024)
norm = Normalize(-2,15)
for ax, data, water, title, yname, extent, limits in [
    (axes[0], b[:,j,:], liquid[:,j,:]*rho[:,None]*1000,
     f"Vertical section   •   y = {depth} m","Height (m)",(0,1536,0,1200),(100,820)),
    (axes[1], b[k], liquid[k]*rho[k]*1000,
     f"Horizontal section   •   z = {height} m","Depth (m)",(0,1536,0,1536),(360,1080))]:
    im=ax.imshow(data*1000,origin="lower",extent=extent,cmap=cmap,norm=norm,
                 interpolation="nearest",aspect="auto")
    ax.contour(water,levels=[.02],origin="lower",extent=extent,colors=["white"],
               linewidths=.65,alpha=.83)
    ax.set_ylim(*limits)
    ax.set_title(title,color="white",loc="left",fontsize=11,pad=8)
    ax.set_ylabel(yname,color="white")
    ax.tick_params(colors="#c4d4e4",labelsize=9)
    for s in ax.spines.values(): s.set_color("#587087")
axes[1].set_xlabel("Horizontal position (m)",color="white")
cb=fig.colorbar(im,cax=fig.add_axes([.095,.074,.825,.023]),orientation="horizontal",
                ticks=knots)
cb.ax.tick_params(colors="white")
cb.set_label("Vertical acceleration  (10⁻³ m/s²)",color="white")
cb.outline.set_visible(False)
fig.savefig(root/"buoyancy.png")
plt.close(fig)

def read(path):
    with path.open("rb") as f:
        assert f.readline().strip()==b"PF"
        w,h=map(int,f.readline().split())
        assert float(f.readline())==-1
        a=np.fromfile(f,"<f4").reshape(h,w,3)[::-1]
        assert np.isfinite(a).all() and a.min()>=0
        return a

def panel(filename, panes):
    board=Image.new("RGB",(337*len(panes)-4,218),"#101823")
    draw=ImageDraw.Draw(board)
    font=ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf",15)
    for i,(name,a) in enumerate(panes):
        linear=np.clip(a,0,1)
        rgb=np.where(linear<=.0031308,12.92*linear,1.055*linear**(1/2.4)-.055)
        draw.text((i*337+10,10),name,font=font,fill="white")
        board.paste(Image.fromarray(np.rint(255*rgb).astype("uint8")),(i*337,38))
    board.save(root/filename)

if (root/"reconstructed.pfm").exists():
    orig=read(original)
    rec=read(root/"reconstructed.pfm")
    first=("Original   /   HERO_CLOUD",orig)
    last=("Recovered liquid   /   4 m",rec)
    panel("roundtrip.png",[first,last])
    if (root/"target.pfm").exists():
        coarse=read(root/"target.pfm")
        panel("stages.png",[first,("Before thermodynamics   /   4 m",coarse),last])
        for name,a in [("original",orig),("4 m target",coarse),("recovered",rec)]:
            y=a@[.2126,.7152,.0722]
            print(name,"mean linear luminance",y.mean())


if (root/"wedge.csv").exists():
    data = np.genfromtxt(root/"wedge.csv", delimiter=",", names=True)
    fig, axes = plt.subplots(2,3,figsize=(13.8,6.7),dpi=125)
    fig.patch.set_facecolor("#101823")
    fig.subplots_adjust(left=.08,right=.98,top=.795,bottom=.213,hspace=.4,wspace=.07)
    fig.text(.08,.938,"Seed 999   /   Buoyancy at initialization",fontsize=18,color="white",weight="bold")
    fig.text(.08,.875,"Columns vary the buoyancy limit. Rows vary the smoothing width. White line marks 0.02 g/m³ of liquid water.",
             color="#c4d4e4",fontsize=11)
    palette = LinearSegmentedColormap.from_list("wedge",list(zip(
        (np.array([-4,0,4,12,22,34])+4)/38,colors)),1024)
    for row,width in enumerate([20,68]):
        for col,strength in enumerate([10,20,40]):
            ax=axes[row,col]
            a=field(f"b-{width}-{strength}",(300,384))
            record=data[(data['width_m']==width)&(data['strength']==strength/1000)][0]
            if width==68 and strength==20:
                np.testing.assert_array_equal(a,b[:,173,:])
            frame=(0,1536,0,1200)
            im=ax.imshow(a*1000,origin='lower',extent=frame,cmap=palette,
                         vmin=-4,vmax=34,aspect='auto',interpolation='nearest')
            ax.contour(liquid[:,173,:]*rho[:,None]*1000,levels=[.02],origin='lower',extent=frame,
                       linewidths=.5,colors=["white"],alpha=.9)
            ax.set(xlim=(180,1440),ylim=(160,760),xticks=[],yticks=[])
            if row==0:
                ax.set_title(f"Limit   {strength*.001:.2f} m/s²",color='white',pad=10,fontsize=12)
            if col==0:
                ax.set_ylabel(f"{width} m",color="white",fontsize=12,labelpad=10)
            ax.set_xlabel(f"Peak   {record['peak']:.4f} m/s²",color="#d7deed",fontsize=10)
            for spine in ax.spines.values(): spine.set_color('#607892')
    cb=fig.colorbar(im,cax=fig.add_axes([.2,.09,.66,.025]),orientation="horizontal",
                    ticks=[-4,0,4,12,22,34])
    cb.ax.tick_params(colors='white')
    cb.set_label("Buoyancy  (10⁻³ m/s²)    •    Vertical section at y = 694 m",color='white')
    cb.outline.set_visible(False)
    fig.savefig(root/"wedge.png")
