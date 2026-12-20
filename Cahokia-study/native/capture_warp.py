"""hython: instrument the installed Cloud Noise fractal on saved surface points."""
from pathlib import Path
import hou, sys, tempfile, json
from array import array

root = Path(sys.argv[1]).resolve()
root.mkdir(parents=True, exist_ok=True)
hou.hipFile.load(str(Path.home()/'Downloads/basic_billowy_cloud.hip'), ignore_load_warnings=True)
hou.setFrame(1)
node = hou.node('/obj/simple/cloudbillowynoise2')
node.parm('advectnoise').set(0)
p = node.node('init_attribs').geometry().point(0)
params = {k:p.attribValue(k) for k in ('elementsize','offset','oct','rough','lac','distort')}
print(params,flush=True)
assert params['offset']==0 and params['oct']==8
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)/'cloud.vfl'
    node.node('billowy_displacement').saveCookCodeToFile(str(path))
    code = path.read_text()
start = code.index('VOP_SNIPPET_cloudnoise1_cloud_fractal(')
fn = code[start:code.index('\n}',start)+2]
# Run the unchanged function as a control. Each prefix has the same stretch
# because all components start at one. Capture the last step of each prefix.
def instrument(s, anchor, change):
    assert s.count(anchor)==1,anchor
    return s.replace(anchor,change)
trace = instrument(fn,'int dofold)','int dofold; export vector4 coord, grad, bend; export float raw)')
trace = instrument(trace,'xnoised(npos, v, dvd.x, dvd.y, dvd.z, dvd.w);','xnoised(npos, v, dvd.x, dvd.y, dvd.z, dvd.w); coord=npos; grad=dvd; raw=v;')
trace = instrument(trace,'sqrt(d) * 2;', 'sqrt(d) * 2; bend=warp;')
trace = trace.replace(fn.split('(')[0],'trace_fractal')
points = (root.parent/'first-pass/surfaceP.bin').read_bytes()
g = hou.Geometry()
g.createPoints([(0.,0.,0.)]*(len(points)//12))
g.setPointFloatAttribValuesFromString('P',points)
geo = hou.node('/obj').createNode('geo')
stash = geo.createNode('stash')
stash.parm('stash').set(g)
wr = geo.createNode('attribwrangle')
wr.setInput(0,stash)
for layer in (0,10):
    for count in range(1,9):
        args = ('2,pos,element,off,1,1.0,'+str(count)+','
                +','.join(str(params[k]) for k in ('lac','rough','distort'))
                +',0,dr,dir,stretch,0')
        snippet = 'function void '+fn+'\nfunction void '+trace+f"""
vector4 pos=set(@P.x,@P.y,@P.z,{layer}.0),coord=0,grad=0,bend=0;
vector element={params['elementsize']},off=0,dir={{1,0,0}},stretch=1;
float dr=0,raw=0,avg=0,control=0;
trace_fractal(avg,{args},coord,grad,bend,raw);
off=0; pos=set(@P.x,@P.y,@P.z,{layer}.0); dr=0; stretch=1;
VOP_SNIPPET_cloudnoise1_cloud_fractal(control,{args});
p@coord=coord; p@grad=grad; p@bend=bend;
f@raw=raw; f@avg=avg; f@control=control;
"""
        wr.parm('snippet').set(snippet)
        out=wr.geometry()
        if wr.errors():raise RuntimeError(str(wr.errors())[:1000])
        def buf(k):return out.pointFloatAttribValuesAsString(k)
        assert buf('avg')==buf('control') and len(buf('raw'))==len(points)//3
        with (root/f'{layer}-{count}.bin').open('wb') as dst:
            for k in ('coord','grad','bend','raw','avg'):dst.write(buf(k))
        print(layer,count,array('f',buf('avg'))[0],flush=True)
(root/'params.json').write_text(json.dumps(params,indent=2))
