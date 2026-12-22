"""Capture the last Basic Billowy nodes in an unsaved frame-one HIP."""
from pathlib import Path
import itertools
import sys,hou
root=Path(sys.argv[1]).resolve()
notes=root/'notes'
out=root/'reference'
for d in (notes,out):d.mkdir(exist_ok=True,parents=True)
hou.hipFile.load(str(Path.home()/'Downloads/basic_billowy_cloud.hip'),ignore_load_warnings=True)
hou.setFrame(1)
obj=hou.node('/obj/simple')
reader=obj.createNode('file')
reader.parm('file').set(str(root.parent/'reference/cloudadjustdensityprofile3.vdb'))
obj.node('cloudclip1').setInput(0,reader)
keys='cloudclip1 cloudclip2 blast1 convertvdb6 vdbfrompolygons2 vdbactivate4 volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 blast2 convertvdb1 volumeblur convertvdb2 HERO_CLOUD'.split()
for key in keys:
    node=obj.node(key)
    with (notes/(key+'.txt')).open('w') as f:
        for c in (node,)+node.children():
            print('NODE',c.name(),c.type().name(),[p.name() for p in c.inputs() if p],file=f)
            for p in c.parms():
                if p.name().startswith('folder') or (c!=node and p.isAtDefault()):continue
                try: print(p.name(),p.evalAsString(),file=f)
                except hou.Error:pass
# The second output is the retained upper body.
body=obj.createNode('null')
body.setInput(0,obj.node('cloudclip2'),1)
for key in keys:
    node=obj.node(key)
    print('Cooking',key,flush=True)
    g=node.geometry()
    if node.errors():raise RuntimeError(node.errors())
    print(g.boundingBox(),g.intrinsicValue('primitivecount'),[(p.attribValue('name'),str(p.type()),p.resolution()) for p in itertools.islice(g.iterPrims(),4) if hasattr(p,'resolution')],flush=True)
    if key in ('cloudclip1','cloudclip2','vdbfrompolygons2','vdbactivate4','volumenoisefog1','cloudwispynoise1','volumewrangle2','vdbcombine4','HERO_CLOUD'):
        g.saveToFile(str(out/(key+'.vdb')))
    if key=='cloudclip2':
        body.geometry().saveToFile(str(out/'body.vdb'))
