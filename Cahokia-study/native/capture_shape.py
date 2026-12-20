"""hython only. Query independent primitive SOPs, then cook the HDA for scoring."""
import json
from pathlib import Path
import sys
import hou
from shape_replay import evaluate

binary, ref, value, output = sys.argv[1:]
ref = Path(ref)
ref.mkdir(parents=True, exist_ok=True)
lift = float(value)
hou.hipFile.load(str(Path.home()/"Downloads/basic_billowy_cloud.hip"), ignore_load_warnings=True)
hou.setFrame(1)
node = hou.node("/obj/simple/cloudshapegenerate1")
line = node.node("cloudshapefromline1")
scratch = hou.node("/obj").createNode("geo")
stash = scratch.createNode("stash")
data = dict(lift=lift, houdini=hou.applicationVersionString(), node=node.path(), queries={}, stages=[])


def send(pts):
    g = hou.Geometry()
    g.addAttrib(hou.attribType.Point, "pscale", 1.0)
    g.addAttrib(hou.attribType.Point, "idx", 0)
    for i, pt in enumerate(g.createPoints(pts)):
        pt.setAttribValue("idx", i)
    stash.parm("stash").set(g)


def noise(source):
    # Copy evaluated controls, with no connections to the HDA's geometry.
    sop = scratch.createNode("attribnoise::2.0")
    sop.setInput(0, stash)
    t = hou.parmTemplateType
    for p in source.parms():
        dest = sop.parm(p.name())
        if dest and not p.isAtDefault() and not p.isLocked() and p.parmTemplate().type() in (
                t.Float, t.Int, t.Toggle, t.String, t.Menu):
            dest.set(p.eval())
    return sop


guide = noise(node.node("mountain1"))
scale = noise(line.node("attribnoisefloat1"))
secondary = noise(line.node("attribadjustfloat3/attribnoise1"))
sort = scratch.createNode("sort")
sort.setInput(0, stash)
sort.setParms({"ptsort": 6, "pointseed": 32})
wrangle = scratch.createNode("attribwrangle")
wrangle.setInput(0, stash)


def stream(k, count):
    # Probe Sort on numbered dummy points and VEX random functions on IDs.
    send([(0, 0, 0)]*count)
    code = f"vector seed=set(0,{31+k},@ptnum); f@gate=rand(@ptnum,{32+k});"
    code += "".join(f"v@u{i}=random_sobol(seed,{i});" for i in range(5))
    wrangle.parm("snippet").set(code)
    ids = sort.geometry().pointIntAttribValues("idx")
    g = wrangle.geometry()
    return [[j, p.attribValue("gate")] + [a for i in range(5) for a in p.attribValue(f"u{i}")]
            for j, p in zip(ids, g.points())]


def respond(name, count, coords):
    if name.startswith("stream"):
        rows = stream(int(name[-1]), count)
    else:
        pts = [tuple(map(float, row.split())) for row in coords]
        send(pts)
        if name == "perlin":
            rows = [[x-y for x, y in zip(p.position(), pt)]
                    for p, pt in zip(guide.geometry().points(), pts)]
        elif name == "scloud":
            rows = [[p.attribValue("pscale")] for p in scale.geometry().points()]
        else:
            secondary.parm("offset").set(31+10*(int(name[-1])-1))
            rows = [[p.attribValue("__aanoise")] for p in secondary.geometry().points()]
    if len(rows) != count:
        raise RuntimeError(f"Invalid {name} response")
    reply = "".join(" ".join(map(str, row))+"\n" for row in rows)
    data["queries"][name] = dict(count=count, coords=coords, reply=reply)
    return reply


def save(name, sop):
    g = sop.geometry()
    with (ref/(name+".points")).open("w") as f:
        for p in g.points():
            print(*p.position(), p.attribValue("pscale"), file=f)
    data["stages"].append(name)


evaluate(binary, output, lift, respond)
node.parm("secdisp").set(lift)
for k in (1, 2, 3):
    node.parm("secniter").set(k)
    save(f"shape{k}", node)
if lift == 1:
    # Compiled inner nodes can report stale loop metadata. Cook each pass
    # explicitly in this unsaved process after taking the public HDA outputs.
    node.allowEditingOfContents()
    line.allowEditingOfContents()
    for name, path in [("curve", "CURVE"), ("roots", "pointreplicate1"),
                       ("secondary", "pointreplicate3")]:
        save(name, line.node(path))
    end = line.node("repeat_end1")
    iterations = end.parm("iterations")
    iterations.deleteAllKeyframes()
    for k in (1, 2, 3):
        iterations.set(k)
        save(f"pass{k}", end)
(ref/"samples.json").write_text(json.dumps(data)+"\n")
