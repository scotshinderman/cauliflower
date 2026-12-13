from cloudhip import *
from pxr import UsdGeom,Usd
vdb=Path('vdbcombine1.vdb').resolve()
assert vdb.is_file()
source=geo.createNode('file','readback')
source.parm('file').set(str(vdb))
r.node('cloud').parm('soppath').set(source.path())
s=r.node('karmarendersettings')
rop=r.node('usdrender_rop1')
print('settings',s.path(),rop.inputs(),s.parmTuple('resolution').eval())
for n,v in [('resolutionx',640),('pathtracedsamples',48),('picture',str(Path('karma.exr').resolve()))]:
    s.parm(n).set(v)
print('resolution',s.parmTuple('resolution').eval())
stage=s.stage()
for p in stage.Traverse():
    if p.GetTypeName() in ('Camera','DistantLight','Volume','OpenVDBAsset'):
        print(p.GetPath(),p.GetTypeName(),UsdGeom.Xformable(p).ComputeLocalToWorldTransform(Usd.TimeCode(1)) if p.IsA(UsdGeom.Xformable) else '')
        print([(a.GetName(),str(a.Get(1))[:90]) for a in p.GetAttributes() if a.GetName() in ('filePath','horizontalAperture','verticalAperture','focalLength','fieldName','inputs:intensity')])
print('warnings',s.warnings(),s.errors())
if 'render' in sys.argv:
    rop.parm('outputimage').set(str(Path('karma.exr').resolve()))
    rop.parm('execute').pressButton()
    print(rop.warnings(),rop.errors())
