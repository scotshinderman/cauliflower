"""Compare corresponding boundary samples. All scalar displacement values are signed."""
import csv,json,math,statistics as st,sys
from pathlib import Path
root=Path(sys.argv[1])
with (root/'fields.csv').open() as f:
    rows=csv.reader(f)
    data=dict(zip(next(rows),zip(*(map(float,row) for row in rows))))
def stats(v):
    a=sorted(v)
    return dict(mean=st.fmean(a),rms=math.sqrt(st.fmean(x*x for x in a)),median=st.median(a),
                p95=a[int(.95*len(a))],max=a[-1])
def delta(a,b):
    return stats(abs(x-y) for x,y in zip(data[a],data[b]))
def corr(a,b):
    x,y=data[a],data[b]
    return (st.fmean(i*j for i,j in zip(x,y))-st.fmean(x)*st.fmean(y))/(st.pstdev(x)*st.pstdev(y))
def vectors(key):
    return list(zip(*(data[key+c] for c in 'xyz')))
n,h=vectors('nN'),vectors('hN')
hd,nd=vectors('hD'),vectors('nD')
def vectorError(norm,noise):
    return stats(math.dist(d,[-s*x for x in v]) for d,v,s in zip(hd,norm,data[noise]))
result=dict(count=len(hd),volume=json.loads((root/'volume.json').read_text()))
result['normalDegrees']=stats(data['angle'])
result['closestPoint']=stats(data['cptError'])
result['flowPosition']=stats(data['flowError'])
result['densityMAE']={k:delta('hDensity',k)['mean'] for k in ['nDensity','normalSwap','noiseSwap','flowSwap','houdiniCheck']}
result['reconstruction']=dict(native=delta('nDensity','nativeCheck'),houdini=delta('hDensity','houdiniCheck'),vex=stats(data['vexCheck']))
result['vector']={'native':stats(math.dist(a,b) for a,b in zip(hd,nd)),
                  'houdiniNormal':vectorError(h,'nNoise'),'houdiniAmount':vectorError(n,'hNoise'),
                  'houdiniCpt':vectorError(n,'commonCptNoise'),'houdiniFlow':vectorError(n,'commonFlowNoise')}
result['noise']={k:dict(mean=st.fmean(data[k]),sd=st.pstdev(data[k]),correlation=corr('hNoise',k),
                        rmsError=delta('hNoise',k)['rms']) for k in ['hNoise','nNoise','commonCptNoise','commonFlowNoise']}
(root/'metrics.json').write_text(json.dumps(result,indent=2)+'\n')
print(json.dumps(result))
