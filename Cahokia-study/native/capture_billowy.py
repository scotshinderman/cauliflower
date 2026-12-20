"""Capture the unmodified Basic Billowy chain at the four stage boundaries."""
import hou,sys
from pathlib import Path
out=Path(sys.argv[1])
out.mkdir(exist_ok=True,parents=True)
hou.hipFile.load(str(Path.home()/'Downloads/basic_billowy_cloud.hip'),ignore_load_warnings=True)
hou.setFrame(1)
for key in ['cloudclip5','cloudadjustdensityprofile1','cloudbillowynoise2','cloudbillowynoise3','cloudadjustdensityprofile3']:
    n=hou.node('/obj/simple/'+key)
    with (out/(key+'.txt')).open('w') as f:
        for p in n.parms():
            try: print(p.name(),p.evalAsString(),file=f)
            except hou.Error: pass
        n.allSubChildren(sync_delayed_definition=True)
        for c in n.children():
            print('NODE',c.name(),c.type().name(),[p.name() for p in c.inputs() if p],file=f)
            for p in c.parms():
                if not p.isAtDefault() and len(str(p.rawValue()))<150:
                    try:print(' ',p.name(),p.evalAsString(),file=f)
                    except hou.Error:pass
    print('Cooking',key,flush=True)
    g=n.geometry()
    print(n.errors(),[(p.attribValue('name'),str(p.type())) for p in g.prims()][:5],flush=True)
    if n.errors():raise RuntimeError(n.errors())
    g.saveToFile(str(out/(key+'.vdb')))
    if '--clip-only' in sys.argv[2:]:
        break
