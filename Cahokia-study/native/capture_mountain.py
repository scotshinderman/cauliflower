"""Run with hython to capture independent reference outputs from Basic Billowy."""
import json
from pathlib import Path
import sys
import hou

root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
hip = Path(sys.argv[2]) if len(sys.argv)>2 else Path.home()/'Downloads/basic_billowy_cloud.hip'
hou.hipFile.load(str(hip),ignore_load_warnings=True,suppress_save_prompt=True)
hou.setFrame(1)
node = hou.node('/obj/simple/mountain1')
node.allSubChildren(sync_delayed_definition=True)
source = node.inputs()[0]

def capture(geo, path):
    with (root/path).open('w') as f:
        for pt in geo.points():
            print(*pt.position(),pt.attribValue('pscale'),file=f)

capture(source.geometry(),'input.points')
cdf = node.node('compute_cdf').geometry()
print([a.name() for a in cdf.globalAttribs()])
for name in ('NOISE_TYPE_CDF','DESIRED_CDF'):
    vals=cdf.attribValue(name)
    print(name,len(vals),vals[:6],vals[-6:])
    with (root/(name+'.txt')).open('w') as f:
        for a,b in zip(vals[::2],vals[1::2]):
            print(a,b,file=f)

cases={}
for label,octaves,element,rough,amp,raw in [
    ('preset',8,7,.4,3,False),('raw',8,7,.4,3,True),
    ('basis',0,7,.4,3,True),('one',1,7,.4,3,True),
    ('two',2,7,.4,3,True),('alternate',5,4.75,.57,1.8,False)]:
    node.setParms({'oct':octaves,'elementsize':element,'rough':rough,'amplitudev':amp,'outputraw':int(raw)})
    capture(node.geometry(),label+'.points')
    cases[label]=dict(octaves=octaves,element=element,roughness=rough,amplitude=amp,raw=raw,
                      reference=label+'.points',lacunarity=node.evalParm('lac'))
(root/'cases.json').write_text(json.dumps(dict(houdini=hou.applicationVersionString(),hip=str(hip),
    node=node.path(),cases=cases),indent=2)+'\n')
