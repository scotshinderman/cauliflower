"""Run with hython. Capture the sample without saving any changes to the HIP."""
import sys
from pathlib import Path
import hou

downloads = Path.home() / "Downloads"
root = Path(sys.argv[1]) if len(sys.argv)>1 else downloads / "Cahokia-study/Basic"
hip = Path(sys.argv[2]) if len(sys.argv)>2 else downloads / "basic_billowy_cloud.hip"
root.mkdir(parents=True,exist_ok=True)
hou.hipFile.load(str(hip),ignore_load_warnings=True,suppress_save_prompt=True)
hou.setFrame(1)
for name in ("cloudshapegenerate1","mountain1","vdbfromparticles1"):
    node = hou.node("/obj/simple/"+name)
    geo = node.geometry()
    print(name,node.type().name(),geo.intrinsicValue("pointcount"),geo.boundingBox())
    with (root/(name+".txt")).open("w") as out:
        for parm in node.parms():
            try:
                print(parm.name(),parm.eval(),file=out)
            except hou.Error:
                continue
    if name=="vdbfromparticles1":
        geo.saveToFile(str(root / "reference.vdb"))
    else:
        with (root/(name+".points")).open("w") as out:
            for pt in geo.points():
                print(*pt.position(),pt.attribValue("pscale"),file=out)
