"""Track the original three prominent caps, rejecting ambiguous matches.

For each summit take a horizontal slice 10 m below its current top.
Report the area-equivalent diameter of the connected cross section in
that plane. Do not assign a shared section to two independent lobes.
"""
from measure import root, load, heights, summits
import csv
import numpy as np
from scipy import ndimage
from scipy.optimize import linear_sum_assignment

def sections(field, threshold, peaks):
    result=[]
    for z,x,y,_ in peaks:
        cell=(z-10)/2-.5
        lo=int(cell)
        plane=(1-cell+lo)*field[lo]+(cell-lo)*field[lo+1]
        mask=plane>=threshold
        components,_=ndimage.label(mask,structure=np.ones((3,3)))
        label=components[y//2,x//2]
        others=[components[py//2,px//2] for pz,px,py,_ in peaks if (px,py)!=(x,y)]
        if not label or label in others:raise ValueError('ambiguous cross section')
        area=4*np.count_nonzero(components==label)
        result.append(round(float(2*np.sqrt(area/np.pi)),2))
    return result

def track(mode,threshold,writer):
    prior=None
    for t in range(0,61,5):
        if not (root/mode/f'{t}.f32').exists():return
        field=load(mode,t)
        peaks=[p for p in summits(heights(field,threshold)) if p[-1]>=6]
        if prior is None:
            matched=peaks[:3]
        else:
            distances=np.linalg.norm(np.array(prior)[:,None,1:3]-np.array(peaks)[None,:,1:3],axis=2)
            ii,jj=linear_sum_assignment(distances)
            if len(ii)!=3 or np.max(distances[ii,jj])>16:raise ValueError('ambiguous summit')
            matched=[peaks[j] for j in jj]
        diameters=sections(field,threshold,matched)
        for label,(z,x,y,drop),d in zip(['highest','left','rear'],matched,diameters):
            writer.writerow([mode,t,threshold,label,z,x,y,drop if drop!=z else '',d])
        prior=matched

if __name__=='__main__':
    with open(root/'caps.csv','w') as output:
        writer=csv.writer(output)
        writer.writerow(['mode','seconds','threshold','initial_cap','top_m','x_m','y_m','drop_m','diameter_m'])
        for mode in 'BC':
            for threshold in [.25,.50,.75]:
                track(mode,threshold,writer)
