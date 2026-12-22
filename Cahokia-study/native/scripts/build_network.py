"""Convert the study HIP inventory to a read-only top-level graph."""
from pathlib import Path
import json
import sys

lanes = [
    "cloudshapegenerate1 mountain1 vdbfromparticles1 cloudclip5 cloudadjustdensityprofile1 cloudbillowynoise2 cloudbillowynoise3 cloudadjustdensityprofile3 cloudclip1",
    "cloudclip2 vdbactivate4 volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 volumeslice4 - HERO_CLOUD cloud_multiscatter cloud_occlusion",
    "blast1 convertvdb6 vdbfrompolygons2 - - blast2 convertvdb1 volumeblur convertvdb2 volumeambientocclusion1 HERO_CLOUD_AMBIEND_OCCLUSION"
]
positions = {name: [col, i+2 if col==0 else 10-i] for col,lane in enumerate(lanes)
             for i,name in enumerate(lane.split()) if name != "-"}
nodes = {}
for line in Path(sys.argv[1]).read_text().splitlines():
    if " <-" in line and not line.startswith(" "):
        name, inputs = line.split(" <-")
        nodes[name] = dict(name=name, inputs=inputs.split(), at=positions[name], parameters=[])
    elif line.strip():
        key, _, value = line.strip().partition(" ")
        if not key.startswith("folder"):
            nodes[name]["parameters"].append([key,value.strip()])
assert len(nodes)==28 and all(i in nodes for n in nodes.values() for i in n["inputs"])
print(json.dumps([nodes[k] for k in positions], indent=2))
