"""Hython validation only. Save final public SOP outputs from the unsaved scene."""
import json
from pathlib import Path
import sys
import hou
from shape_cases import validation_cases

dest=Path(sys.argv[1])
dest.mkdir(parents=True,exist_ok=True)
hou.hipFile.load(str(Path.home()/"Downloads/basic_billowy_cloud.hip"),ignore_load_warnings=True)
hou.setFrame(1)
node=hou.node("/obj/simple/cloudshapegenerate1")
metadata=dict(houdini=hou.applicationVersionString(),node=node.path(),cases={})
for name,params in validation_cases():
    node.setParms(params)
    geo=node.geometry()
    if node.errors() or not geo.intrinsicValue("pointcount"):
        raise RuntimeError(str(node.errors()))
    with (dest/(name+".points")).open("w") as f:
        for pt in geo.points():
            print(*pt.position(),pt.attribValue("pscale"),file=f)
    metadata["cases"][name]=params
    print(name,geo.intrinsicValue("pointcount"),flush=True)
(dest/"cases.json").write_text(json.dumps(metadata,indent=2)+"\n")
