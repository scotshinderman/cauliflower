"""Procedural, editable animation test. No changes to the original file."""
from cloudhip import *
import time
motion=geo.createNode('attribwrangle','grow_existing_lobes')
motion.setInput(0,geo.node('flatten1'))
motion.setPosition(geo.node('flatten1').position()+hou.Vector2(3,-0.6))
motion.parm('snippet').set(r"""
// 4 overlapping local growth envelopes. Evaluate in the initial point coordinates.
float t=clamp((@Frame-1)/72.0,0.0,1.0);
vector p=@P;
float upper=smooth(1.0,6.0,p.y);
float core=exp(-dot((p-{5,8,0})/{4,9,5},(p-{5,8,0})/{4,9,5}));
float left=exp(-dot((p-{-1,6,5})/{3,5,4},(p-{-1,6,5})/{3,5,4}));
float right=exp(-dot((p-{12,5,-2})/{4,5,4},(p-{12,5,-2})/{4,5,4}));
float tip=exp(-dot((p-{4.6,9,4})/{2,3,2},(p-{4.6,9,4})/{2,3,2}));
float a=smooth(0.0,0.92,t);
float b=smooth(0.0,0.53,t);
float c=smooth(0.32,1.0,t);
float d=smooth(0.5,1.0,t);
@P.y+=upper*(core*(a-1)*0.39*p.y + left*(3.7*b-2.6)
        + right*(4.4*c-1.5) + tip*(3.2*d-1.6));
@P.x+=upper*(0.55*a*core-1.1*b*left+1.0*c*right-1.1*d*tip);
@P.z+=upper*(1.15*d*tip+0.45*b*left);
@pscale*=max(0.48,1+upper*(core*(a-1)*0.22+left*(0.49*b-0.28)
        +right*(0.56*c-0.28)+tip*(0.61*d-0.32)));
""")
v=geo.node("vdbfromparticles2")
v.setInput(0,motion)
assert motion.geometry() and not motion.errors(),motion.errors()
v.parm('voxelsize').set(0.2)
hou.playbar.setFrameRange(1,73)
hou.playbar.setPlaybackRange(1,73)
hou.hipFile.save(str(Path('growing_cloud.hipnc').resolve()))
out=Path("motion")
out.mkdir(exist_ok=True)
for frame in range(1,74,4):
    hou.setFrame(frame)
    t=time.time()
    g=geo.node("cloudadjustdensityprofile3").geometry()
    assert g is not None and g.intrinsicValue('primitivecount')==1
    file=out/("%03d.vdb"%frame)
    g.saveToFile(str(file.resolve()))
    print(frame,round(time.time()-t,2),g.boundingBox(),flush=True)
