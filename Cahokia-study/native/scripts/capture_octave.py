"""hython: evaluate only the 4D xnoised primitive, with no advection or distortion."""
import hou, random, sys
from array import array
from pathlib import Path

root = Path(sys.argv[1])
root.mkdir(exist_ok=True, parents=True)
xyz = array('f')
xyz.frombytes((root.parent/'first-pass/surfaceP.bin').read_bytes())
geo = hou.node('/obj').createNode('geo')
stash = geo.createNode('stash')
probe = geo.createNode('attribwrangle')
probe.setInput(0, stash)
probe.parm('snippet').set("""
vector4 p = set(@P.x,@P.y,@P.z,f@layer);
vector4 d = 0;
float v = 0;
xnoised(p,v,d.x,d.y,d.z,d.w);
f@value = v;
p@deriv = d;
""")

def sample(name, points):
    g = hou.Geometry()
    g.createPoints([p[:3] for p in points])
    g.addAttrib(hou.attribType.Point,'layer',0.)
    g.setPointFloatAttribValues('layer',[p[3] for p in points])
    stash.parm('stash').set(g)
    out = probe.geometry()
    if probe.errors(): raise RuntimeError(probe.errors())
    v = out.pointFloatAttribValues('value')
    d = out.pointFloatAttribValues('deriv')
    rows = array('f')
    for i,p in enumerate(points):
        rows.extend((*p,v[i],*d[4*i:4*i+4]))
    (root/(name+'.bin')).write_bytes(rows.tobytes())
    print(name,len(points),list(rows[:9]))

rng = random.Random(2718)
sample('probe',[(0.,)*4]+[tuple(rng.uniform(-2,2) for _ in range(4)) for i in range(4096)])
for w in [0,10]:
    sample('layer'+str(w),[tuple(x/1.82801 for x in xyz[i:i+3])+(float(w),) for i in range(0,len(xyz),3)])
rng = random.Random(96781)
sample('validation',[tuple(rng.uniform(-80,80) for _ in range(4)) for i in range(32768)])
