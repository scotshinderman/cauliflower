"""Build a temporary version of the project renderer with the HIP scene camera."""
from pathlib import Path
from math import sin,cos,radians
import sys,subprocess
src=Path(sys.argv[1]).resolve()
shader=(src/'shaders/Renderer.metal').read_text()
rx,ry=map(radians,(16.253869969,22.430340557))
f=(-sin(ry)*cos(rx),sin(rx),-cos(ry)*cos(rx))
sun=tuple(float(v) for v in sys.argv[2:5]) or (.273548,.916363,-.292320)
shader=shader[:shader.index('    float3 eye=')]+f'''    float3 eye=float3(25.1828894,-9.74721377,50.22435003);
    float3 f=normalize(float3{f}),cameraUp=float3(0,1,0);
    float3 sun=normalize(float3{sun});
    '''+shader[shader.index('float3 right='):]
shader=shader.replace("tan(54.43f*M_PI_F/360)","0.414214f")
# On a rectangular grid, discard rays beyond each incoming face before reflection.
shader=shader.replace('for(int axis=0;axis<3;++axis) {','if(any(cell>=n)) return;\n        for(int axis=0;axis<3;++axis) {')
Path('hip.metal').write_text(shader)
Path('main.mm').write_text((src/'src/RenderMain.mm').read_text().replace('argv[2]);','argv[2],0,0,getenv("HIP_SCATTER")!=nullptr);'))
Path('hip.mm').write_text((src/'src/Renderer.mm').read_text().replace('{666,360}','{640,360}').replace('v.n[0]!=v.n[1] || v.n[0]!=v.n[2]', 'v.n[0]<v.n[1] || v.n[0]<v.n[2]').replace('a cubic grid','isotropic voxels and X longest'))
# Clamp signed intermediate noise only for display. Source VDBs remain untouched.
Path('readgrid.cpp').write_text((src/'src/Volume.cpp').read_text().replace('if (!(d>=0) || !std::isfinite(d))','if (!std::isfinite(d))').replace('push_back(d);','push_back(std::max(d,0.f));'))
subprocess.run(['clang++','-O2','-std=c++17','-fobjc-arc','-I'+str(src/'src'),'-I/opt/homebrew/include','-L/opt/homebrew/lib','-DRENDER_SHADER="'+str(Path('hip.metal').resolve())+'"','main.mm','readgrid.cpp','hip.mm','-lopenvdb','-ltbb','-framework','Metal','-framework','Foundation','-o','hip_render'],check=True)
