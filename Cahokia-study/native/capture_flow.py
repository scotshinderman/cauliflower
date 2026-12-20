"""Capture the unmodified VOP outputs and individual flow terms in hython."""
import hou, sys, random
from pathlib import Path
from array import array

root = Path(sys.argv[1]).resolve()
root.mkdir(parents=True,exist_ok=True)
geo = hou.node('/obj').createNode('geo')
stash = geo.createNode('stash')
w = geo.createNode('attribwrangle')
w.setInput(0,stash)
code = ['#include <voplib.h>', 'vector q=@P*(1.0/(2.0*1.82801)), u=q, total=0; float weight=1;']
for j in range(1,8):
    code.append(f"""
    vector f{j}=vector(flownoise(u,0.0));
    v@term{j}=7.0*(weight*(f{j}-.5));
    v@delta{j}=f{j}-vector(noise(u));
    total+=weight*(f{j}-.5);
    v@prefix{j}=7.0*total;
    v@vop{j}=7.0*vop_fbmFlowNoiseVV(q,.1,{j},0,1,0);
    weight*=.1; u*=2;
    """)
w.parm('snippet').set('\n'.join(code))
def run(name,xyz):
    g=hou.Geometry()
    g.createPoints([(0.,0.,0.)]*(len(xyz)//12))
    g.setPointFloatAttribValuesFromString('P',xyz)
    stash.parm('stash').set(g)
    out=w.geometry()
    if w.errors():raise RuntimeError(w.errors())
    with (root/(name+'.bin')).open('wb') as dst:
        dst.write(xyz)
        for j in range(1,8):
            for key in ('term','prefix','vop','delta'):
                raw=out.pointFloatAttribValuesAsString(key+str(j))
                assert len(raw)==len(xyz)
                if key=='delta': print(name,j,max(map(abs,array('f',raw))))
                else:dst.write(raw)
run('surface',(root.parent/'first-pass/surfaceP.bin').read_bytes())
rng=random.Random(2883)
run('validation',array('f',(rng.uniform(-430,430) for _ in range(3*16384))).tobytes())
