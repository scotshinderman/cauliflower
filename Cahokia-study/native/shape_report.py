"""Make a static offline comparison of sphere geometry with a common camera."""
from pathlib import Path
import base64
import json
import math
import struct
import sys
import zlib


def png(w,h,pixels):
    def chunk(tag,data):
        return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data))
    raw = b"".join(b"\0"+pixels[i:i+3*w] for i in range(0,len(pixels),3*w))
    return (b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))
            +chunk(b"IDAT",zlib.compress(raw))+chunk(b"IEND",b""))


def draw(pts,w,h,scale):
    pixels = bytearray(bytes((23,34,52))*w*h)
    depth = [-math.inf]*(w*h)
    for px,py,pz,r in pts:
        cx,cy,r=w*.5+scale*px,h-10-scale*py,r*scale
        for y in range(max(0,math.ceil(cy-r)),min(h,int(cy+r)+1)):
            b=(cy-y)/r
            half=r*math.sqrt(max(0,1-b*b))
            for x in range(max(0,math.ceil(cx-half)),min(w,int(cx+half)+1)):
                a=(x-cx)/r
                c=math.sqrt(max(0,1-b*b-a*a))
                i=y*w+x
                z=pz*scale+c*r
                if z>depth[i]:
                    depth[i]=z
                    v=max(0,-.48*a+.76*b+.44*c)
                    pixels[i*3:i*3+3]=bytes((int(86+158*v),int(111+138*v),int(151+103*v)))
    return pixels


def report(root):
    records=[json.loads(f.read_text()) for f in root.glob("*/shape.json")]
    pairs=[]
    for r in records:
        def load(key):
            return [list(map(float,row.split())) for row in Path(r[key]).read_text().splitlines()]
        pairs.append((r,load("reference"),load("points")))
    w,h=500,220
    scale=min(11.,min(min((w/2-5)/(abs(x)+radius),(h-15)/(y+radius))
              for _,a,b in pairs for x,y,z,radius in a+b))
    with (root/"comparison.html").open("w") as f:
        f.write("""<!doctype html><meta charset="utf-8"><title>Cloud Shape Generate</title>
<style>body{background:#101926;color:#eaf1ff;max-width:1040px;margin:32px auto;font:15px system-ui}
header{position:sticky;top:0;background:#101926;padding:12px 0;color:#7be1cd}
section{display:grid;grid-template-columns:1fr 1fr;gap:14px}img{width:100%}
p{color:#b7c6dd}h3{margin:24px 0 6px}article{padding:12px 0;border-top:1px solid #39475a}</style>
<h1>Cloud Shape Generate</h1><p>Front view of flattened spheres at a fixed scale, before Mountain.
Overlap measures the intersection divided by the union of the two silhouettes.
The reference baseline compares two Houdini seeds with the same profile.</p>
<header><section><b>Houdini</b><b>Independent C++</b></section></header>""")
        for r,a,b in sorted(pairs,key=lambda t:(t[0]["case"]!="preset-42",t[0]["case"])):
            title=r["case"]
            f.write(f'<article id="{title}"><h3>{title} &nbsp; · &nbsp; {r["group"]}</h3>')
            f.write("<p>"+" &nbsp; ".join(f"{k} {v}" for k,v in r["parameters"].items())+"</p><section>")
            images=[]
            for pts,key in [(a,"houdini"),(b,"native")]:
                im=draw(pts,w,h,scale)
                images.append(im)
                encoded=base64.b64encode(png(w,h,im)).decode()
                m=r[key]
                f.write(f'<div><img alt="{key} {title}" src="data:image/png;base64,{encoded}">'
                        f'{len(pts)} spheres · mean radius {m["radius"]:.2f} · top {m["top"]:.2f}</div>')
            f.write(f'</section><p>Front overlap {r["front_iou"]:.1%} · Houdini baseline {r["front_houdini_iou"]:.1%} · Top overlap {r["top_iou"]:.1%}</p></article>')
            if title in ("preset-42","offset83-42"):
                both=b"".join(im[i:i+w*3] for i in range(0,w*h*3,w*3) for im in images)
                (root/(title+".png")).write_bytes(png(2*w,h,both))


if __name__=="__main__":
    report(Path(sys.argv[1]))
