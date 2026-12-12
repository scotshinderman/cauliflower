"""Compare each 3-D crown neighborhood with its adjoining clear-air shell."""
from pathlib import Path
import csv
import sys
import numpy as np
from scipy.ndimage import distance_transform_edt
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import TwoSlopeNorm

root = Path(sys.argv[1])
times = (900,920,940,960)
spacing = 20
z,y,x = np.ogrid[810:1600:20,10:2560:20,10:2560:20]
fig, axes = plt.subplots(2,3,figsize=(11,5.6),sharex=True,sharey=True,layout="constrained")
with (root/"flow.csv").open("w") as stream:
    log=csv.writer(stream)
    log.writerow(("time","lobe","region","cells","w","w_p10","down_fraction","radial_speed","pressure_radial_accel","phase_gkg_min","negative_phase_fraction","buoyancy","upper_air","y_center","descending_evap_gkg_min","rising_evap_gkg_min","inward_and_down_fraction"))
    for t in times:
        fields=np.fromfile(root/f"flow-{t}.bin","<f4").reshape(40,128,128,9)
        q,u,v,w,px,py,phase,b,tracer=fields.transpose(3,0,1,2)
        cloud=q>1e-5
        outside=distance_transform_edt(~cloud)*spacing
        for j,(label,xc) in enumerate((("left",1110),("right",1490))):
            # Locate the center in depth from liquid near the observed projected peaks.
            selected=cloud & (abs(x-xc)<=100) & (z>=1230)
            weights=np.where(selected,q,0)
            yc=float((weights*y).sum()/weights.sum())
            radius=np.hypot(x-xc,y-yc)
            radial=((x-xc)*u+(y-yc)*v)/np.maximum(radius,1)
            pressure=((x-xc)*px+(y-yc)*py)/np.maximum(radius,1)
            half=(x<1300) if j==0 else (x>=1300)
            local=(z>=1190)&(z<=1430)&(radius<340)&half
            for region,mask in (("cloud",local&cloud),("outer_shell",local&~cloud&(outside<=60))):
                avg=lambda f:float(f[mask].mean())
                log.writerow((t,label,region,mask.sum(),avg(w),np.percentile(w[mask],10),avg(w<0),
                              avg(radial),avg(pressure),60000*avg(phase),avg(phase< -1e-7),avg(b),avg(tracer),yc,
                              60000*phase[mask&(w<0)].mean(),60000*phase[mask&(w>=0)].mean(),
                              avg((radial<0)&(w<0))))
            if t!=940:continue
            iy=round((yc-10)/20)
            extent=(0,2560,800,1600)
            omega=np.gradient(u,spacing,axis=0)-np.gradient(w,spacing,axis=2)
            for col,(data,limit,title) in enumerate(((w,4,"Vertical velocity (m/s)"),(omega,.05,"Cross-section vorticity (1/s)"),(phase*60000,.6,"Net condensation (g/kg/min)"))):
                ax=axes[j,col]
                im=ax.imshow(data[:,iy,:],origin="lower",extent=extent,cmap="RdBu_r",norm=TwoSlopeNorm(0,-limit,limit))
                ax.contour(x.ravel(),z.ravel(),q[:,iy,:],levels=[1e-5],colors="#242424",linewidths=.9)
                if col==0:
                    ax.quiver(x.ravel()[::3],z.ravel()[::3],u[::3,iy,::3],w[::3,iy,::3],scale=70,width=.003)
                    ax.set_ylabel(f"{label.capitalize()} slice\nHeight (m)")
                if j==0:ax.set_title(title,fontsize=10)
                if j==1:ax.set_xlabel("Horizontal position (m)")
                ax.set(xlim=(680,1940),ylim=(950,1550))
                if j==1:fig.colorbar(im,ax=axes[:,col],location="bottom",shrink=.7)
fig.suptitle("940 s · two vertical slices through the crown · black line marks cloud water")
fig.savefig(root/"slices.png",dpi=145)
