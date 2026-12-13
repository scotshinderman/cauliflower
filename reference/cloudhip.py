import hou, pathlib, sys
from pathlib import Path
hou.hipFile.load(str(Path("Freetut_H20_Clouds.hip").resolve()),suppress_save_prompt=True,ignore_load_warnings=True)
hou.setFrame(1)
geo=hou.node('/obj/geo1')
r=geo.node("Render")
def inspect():
 for n in [r.node('camera1'),r.node('karmarendersettings'),r.node('usdrender_rop1'),r.node('cloud')]:
    print(n.name(),[i.name() for i in n.inputs() if i],[(p.name(),p.evalAsString()[:85]) for p in n.parms() if p.name() in 'picture camera primpath resolutionx resolutiony resx resy renderer engine renderengine samples pixel_samples pixelsamples oracle_minsamples oracle_maxsamples volumelimit rendersettings rendersettingsprim rendercommand outputimage overrideoutputimage'.split()])
 for n in geo.children():
    if n.type().name()=='lopnet':continue
    print(n.name(),[i.name() for i in n.inputs() if i])
if __name__=='__main__':inspect()
