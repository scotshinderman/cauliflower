"""Validate one complete 180 s release and summarize the common side view."""
import csv
import filecmp
import math
import pathlib
import sys
from array import array

root = pathlib.Path(sys.argv[1])
times = list(range(0, 181, 5))
for name in ['B', 'C']:
    assert filecmp.cmp(root/'A/0.lwc', root/name/'0.lwc', shallow=False)
for name in ['A', 'B', 'C']:
    rows = [list(map(float, line.split())) for line in (root/f'{name}.log').read_text().splitlines()]
    assert [r[0] for r in rows] == times
    assert all(all(map(math.isfinite, r)) and r[3] < 1e-5 and r[4] < 1500 and r[5] > 175 for r in rows)
    assert rows[0][6] < 2e-7
    if name != 'A':
        assert max(abs(r[8]/rows[0][8]-1) for r in rows) < 1e-5
        assert max(abs(r[7]/rows[0][7]-1) for r in rows) < 1e-5
    for t in times:
        assert (root/name/f'{t}.bin').stat().st_size == 608276
        rh = array('f', (root/name/f'{t}.rh').read_bytes())
        assert len(rh) == 192*300 and all(math.isfinite(x) and 0 <= x < 1.001 for x in rh)
    print(name, 'peak |w|', max(r[2] for r in rows), 'm/s, min boundary clearance', min(r[5] for r in rows), 'm')

with (root/'crests.csv').open() as f:
    data = list(csv.DictReader(f))
for case in ['A', 'B', 'C', 'passive']:
    for threshold in ['50', '150', '300']:
        track = [r for r in data if r['case'] == case and r['mg_m3'] == threshold]
        assert list(map(lambda r: int(r['t']), track)) == times
        print(case, threshold, 'mg/m³, head counts', sorted(set(r['heads'] for r in track)),
              'last heights and depth', *(track[-1][k] for k in ['left_top', 'right_top', 'depth']))
