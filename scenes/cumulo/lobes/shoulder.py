"""Post-run diagnostic for the small summit between the left and central caps."""
from measure import root, load, heights, summits
from PIL import Image, ImageDraw, ImageFont
import csv
import numpy as np

out=Image.new("RGB",(1260,535),"#10151d")
draw=ImageDraw.Draw(out)
def label(x,y,text,size=17,color="#dde6ef",anchor='la'):
    draw.text((x,y),text,fill=color,font=ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc",size),anchor=anchor)
label(34,17,"A shallow shoulder becomes a distinct summit",26)
label(34,57,"Crown height (m)   /   Fixed section at y = 247 m   /   0.5 threshold",17,"#adbfcd")
colors=['#869ab4','#52cbbb','#ffcf86']
for j,t in enumerate([0,30,60]):
    label(921+j*100,56,str(t)+" s",18,colors[j])
with open(root/"shoulder.csv","w") as f:
    w=csv.writer(f)
    w.writerow(['mode','seconds','threshold','height','x','y','prominence'])
    for k,m in enumerate('BC'):
        x0=80+620*k
        label(x0,101,['B   Buoyancy + pressure','C   Moist convection'][k],20)
        def X(x):return x0+(x-160)*3.1
        def Y(y):return 451-(y-290)*2.5
        for v in [300,320,340,360,380,400]:
            draw.line((X(160),Y(v),X(320),Y(v)),fill='#2a3747')
            label(x0-10,Y(v),str(v),15,'#a2b5cb','rm')
        for x in [160,200,240,280,320]:
            label(X(x),466,str(x),15,'#a2b5cb','ma')
        label(X(240),498,'Horizontal position (m)',16,'#adbfcd','ma')
        for t in (0,15,30,45,60):
            field=load(m,t)
            for q in (.25,.5,.75):
                h=heights(field,q)
                nearby=[p for p in summits(h) if 230<=p[1]<=253 and 232<=p[2]<=265]
                if not nearby:continue
                w.writerow([m,t,q,*nearby[0]])
                if q!=.5 or t%30:continue
                line=h[123]
                color=colors[t//30]
                draw.line([(X(2*i+1),Y(max(290,line[i]))) for i in range(80,160)],fill=color,width=3)
                x=nearby[0][1]
                y=Y(line[x//2])
                draw.ellipse([X(x)-5,y-5,X(x)+5,y+5],fill=color,outline='#10151d')
out.save(root/'shoulder.png')
