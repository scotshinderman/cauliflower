"""Run in a temporary hython process. No changes are saved to the HIP."""
from pathlib import Path
import hou, sys, json
from array import array

root = Path(sys.argv[1]).resolve()
fog = root.parent/'reference/cloudadjustdensityprofile1.vdb'
hou.hipFile.load(str(Path.home()/'Downloads/basic_billowy_cloud.hip'),ignore_load_warnings=True)
hou.setFrame(1)
obj=hou.node('/obj/simple')
node=obj.node('cloudbillowynoise2')
reader=obj.createNode('file')
reader.parm('file').set(str(fog))
node.setInput(0,reader)
node.parm('niters').set(1)
node.allowEditingOfContents()
end=node.node('foreach_end1')
vop=node.node('billowy_displacement')
print('iterations',end.parm('iterations').eval(),flush=True)
assert end.parm('iterations').eval()==1
g=end.geometry()
print(end.errors(),[p.attribValue('name') for p in g.prims()],flush=True)
node.geometry().saveToFile(str(root/'houdini.vdb'))
print('output saved',flush=True)
for path in ['surface','prep_volumes','billowy_displacement']:
    m=node.node(path)
    print(path,[p.attribValue('name') for p in m.geometry().prims()],flush=True)
# Sample the actual intermediate grids in VEX at common input voxel centers.
# The noise feedback output is the average of signed motion and prior weight.
nodepts=node.createNode('stash')
geo=hou.Geometry()
buf=(root/'sites.bin').read_bytes()
geo.createPoints([(0.,0.,0.)]*(len(buf)//12))
geo.setPointFloatAttribValuesFromString("P",buf)
nodepts.parm('stash').set(geo)
w=node.createNode('attribwrangle')
for idx,x in enumerate([nodepts,node.node('surface'),node.node('prep_volumes'),vop]):
    w.setInput(idx,x)
w.parm('snippet').set("""
#include <voplib.h>
v@normal = normalize(volumegradient(1,"surface",@P));
v@surfaceP = volumesamplev(1,"cpt",@P);
f@prior = volumesample(2,"noise",v@surfaceP);
f@amount = 2*volumesample(3,"noise",@P)-f@prior;
v@disp = -v@normal * f@amount;
f@observed = volumesample(3,"density",@P);
f@checkvalue = volumesample(2,"density",@P+v@disp);
v@advected = v@surfaceP + 7.0*vop_fbmFlowNoiseVV(v@surfaceP/(2*1.82801),0.1,6,0,1,0);
""")
data=w.geometry()
print(w.errors(),flush=True)
assert not w.errors()
for key in ['normal','surfaceP','prior','amount','disp','observed','checkvalue','advected']:
    raw=data.pointFloatAttribValuesAsString(key)
    (root/(key+'.bin')).write_bytes(raw)
    a=array('f',raw)
    print(key,len(a),min(a),max(a),sum(a)/len(a),flush=True)
