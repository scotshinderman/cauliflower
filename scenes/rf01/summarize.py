"""Time-averaged full-plane RF01 diagnostics. Values on their native vertical levels."""
import csv,sys
from statistics import mean
with open(sys.argv[1]) as f:
    frames={}
    for row in csv.DictReader(f):
        r={k:float(v) for k,v in row.items()}
        frames.setdefault(int(r["seconds"]),[]).append(r)
assert all(len(v)==300 for v in frames.values())
print('final time',max(frames),'LWP',frames[max(frames)][0]['lwp_g_m2'])
for a,b in ((40,60),(60,90),(90,120),(60,120),(110,120)):
    if max(frames)<60*b:continue
    data=[frames[t] for t in range(60*a,60*b+1,30)]
    def avg(field):
        return [mean(f[k][field] for f in data) for k in range(300)]
    q=avg("qt_g_kg")
    th=avg("thetal_K")
    var=avg("w_variance")
    def peak(i,j):
        k=max(range(i,j),key=var.__getitem__)
        return round(var[k],4),(k+1)*5
    z=next((k*5 for k in range(60,300) if q[k]<8),1500)
    vals=[f[0]["lwp_g_m2"] for f in data]
    print(f'{a}-{b} min  LWP mean {mean(vals):.2f} range {min(vals):.2f}-{max(vals):.2f}, max below/above 420m',peak(0,84),peak(84,180),'zi',z)
    print('z(m)   wvar    qt(g/kg) theta_l(K)')
    for k in (9,39,59,79,99,119,139,159,167,175):
        print('%4d  %.4f  %.3f   %.3f'%((k+1)*5,var[k],q[k],th[k]))
    if a==60 and b==120:
        with open('hour2.csv','w') as f:
            wr=csv.writer(f)
            wr.writerow(['z_face_m','w_variance','z_cell_m','qt_g_kg','thetal_K'])
            for k in range(300):wr.writerow([(k+1)*5,var[k],k*5+2.5,q[k],th[k]])
