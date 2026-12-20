"""Render the viewer's Disney density with Mitsuba 3. RGB files are scene linear."""
import sys, time, struct, os
from pathlib import Path
import numpy as np
import mitsuba as mi
mi.set_variant(os.getenv('MI_VARIANT','scalar_rgb'))
root=Path(sys.argv[1])
width,spp,batch=map(int,sys.argv[2:5])
T=mi.ScalarTransform4f
vol=root/'density.vol'
with vol.open('rb') as f:
    x,y,z=struct.unpack('<3f',f.read(48)[36:])
print(mi.__version__,mi.variant(),x,y,z,flush=True)
grid=mi.load_dict(dict(type='gridvolume',filename=str(vol),to_world=T.scale([x,y,z])))
print(grid.max(),grid.bbox(),flush=True)
def scene(depth):
    medium=dict(type='heterogeneous',sigma_t=grid,scale=1.62,albedo=1.,
                phase=dict(type='hg',g=.877))
    config=dict(type='scene',integrator=dict(type='volpath',max_depth=depth,rr_depth=int(os.getenv("RR_DEPTH","8"))),
        sensor=dict(type='orthographic',to_world=T.look_at(origin=[x/2,y/2,z+10],target=[x/2,y/2,0],up=[0,1,0]) @ T.scale([x/2]*3),
          film=dict(type='hdrfilm',width=width,height=width*5//8,rfilter=dict(type='box'))),
        sun=dict(type='directional',direction=[.49,-.86,.04],irradiance=dict(type='rgb',value=[2.69,2.50,1.93])),
        cloud=dict(type='cube',to_world=T.translate([x/2,y/2,z/2]) @ T.scale([x/2,y/2,z/2]),
                   bsdf=dict(type='null'),interior=medium))
    return mi.load_dict(config)
for arg in sys.argv[5:]:
    depth=int(arg)
    sc=scene(depth)
    print(sc.bbox(),sc.sensors()[0].sample_ray(0.,.5,[.5,.5],[.5,.5])[0],flush=True)
    start=time.monotonic()
    accum=0.
    for i in range(0,spp,batch):
        n=min(spp-i,batch)
        frame=np.array(mi.render(sc,seed=int(os.getenv("FIRST_SEED","1000"))+i,spp=n))
        if not np.isfinite(frame).all() or frame.max()<=0:
            raise RuntimeError('Invalid radiance batch')
        accum=accum+frame*n
        mean=accum/(i+n)
        print(depth,i+n,round(time.monotonic()-start,2),mean.mean(),mean.max(),flush=True)
        np.save(root/f'mi{depth}_{width}.npy',mean)

