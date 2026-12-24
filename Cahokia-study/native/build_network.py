"""Convert the study HIP inventory to a read-only top-level graph."""
from pathlib import Path
import json
import sys

# The app refers to nodes by their place in this list.
order = """
cloudshapegenerate1 mountain1 vdbfromparticles1 cloudclip5 cloudadjustdensityprofile1
cloudbillowynoise2 cloudbillowynoise3 cloudadjustdensityprofile3 cloudclip1
cloudclip2 vdbactivate4 volumenoisefog1 cloudwispynoise1 volumewrangle2 vdbcombine4 volumeslice4
HERO_CLOUD cloud_multiscatter cloud_occlusion
blast1 convertvdb6 vdbfrompolygons2
blast2 convertvdb1 volumeblur convertvdb2 volumeambientocclusion1 HERO_CLOUD_AMBIEND_OCCLUSION
""".split()
# The main chain runs down the middle. Branches that feed it sit on the left
# and side outputs on the right.
left = "blast1 convertvdb6 vdbfrompolygons2".split()
right = "volumeslice4 volumeambientocclusion1 HERO_CLOUD_AMBIEND_OCCLUSION".split()
# Settings without links, clear of the chain.
unlinked = dict(cloud_multiscatter=[2, 0], cloud_occlusion=[2, 1])

def row(name):
    """Longest path from an input, so every link points down."""
    return max((row(i) + 1 for i in nodes[name]["inputs"]), default=0)

def place(name):
    return unlinked.get(name) or [0 if name in left else 2 if name in right else 1, row(name)]

nodes = {}
for line in Path(sys.argv[1]).read_text().splitlines():
    if " <-" in line and not line.startswith(" "):
        name, inputs = line.split(" <-")
        nodes[name] = dict(name=name, inputs=inputs.split(), at=None, parameters=[])
    elif line.strip():
        key, _, value = line.strip().partition(" ")
        if not key.startswith("folder"):
            nodes[name]["parameters"].append([key,value.strip()])
assert len(nodes)==28 and all(i in nodes for n in nodes.values() for i in n["inputs"])
for name, node in nodes.items():
    node["at"] = place(name)
assert len({tuple(n["at"]) for n in nodes.values()}) == len(nodes), "Two nodes share a place"
print(json.dumps([nodes[k] for k in order], indent=2))
