from cloudhip import *
import json
stats={}
for key in ['cloudshapegenerate2','flatten1','vdbfromparticles2','cloudclip3','cloudadjustdensityprofile2','cloudbillowynoise3','cloudadjustdensityprofile3','cloudclip4','volumenoisefog1','cloudwispynoise2','vdbcombine1']:
    n=geo.node(key)
    g=n.geometry()
    if g is None: raise RuntimeError((key,n.errors()))
    info=dict(points=g.intrinsicValue('pointcount'),bounds=list(g.boundingBox().minvec())+list(g.boundingBox().maxvec()),animated=n.isTimeDependent(),warnings=n.warnings())
    print(key,info,flush=True)
    if key in ('cloudshapegenerate2','flatten1'):
        g.saveToFile(str(Path(key+'.bgeo.sc').resolve()))
        print([a.name() for a in g.pointAttribs()])
    else:
        print([(p.type().name(),p.attribValue('name'),list(p.resolution())) for p in g.prims()][:4])
        g.saveToFile(str(Path(key+'.vdb').resolve()))
    stats[key]=info
    Path("geometry.json").write_text(json.dumps(stats,indent=2))
