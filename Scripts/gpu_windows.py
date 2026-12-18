"""Read the time windows and Metal trace XML produced by grouped.sh.

Only emit active interval unions for the relevant processes. Keep raw XML private.
"""
import csv
from metal_intervals import active_intervals, union_ms
from datetime import datetime
from pathlib import Path
import sys
from xml.etree import ElementTree as ET

root = Path(sys.argv[1])
origin = datetime.fromisoformat(ET.parse(root/'toc.xml').findtext('.//start-date')).timestamp()
with (root/'times.csv').open() as f:
    times = [(name, round((float(t)-origin)*1e9)) for name,t in csv.reader(f)]
windows = [(name, t, t+24_000_000_000) for name,t in times if name != 'end']
assert len(windows) == 3 and min(t for _,t,_ in windows) >= 0
spans, last = active_intervals(root/'grouped.xml')
assert last >= max(t for _,_,t in windows), "Trace did not span the last complete interval"

with (root/'gpu.csv').open('w') as f:
    out = csv.writer(f)
    out.writerow(['item','second','WindowServer_ms','AirStats_ms','iStat_ms'])
    for name,t,end in windows:
        print(name, 'duration 24s', {key:union_ms(events,t,end) for key,events in spans.items()})
        for i in range(24):
            a = t + 1_000_000_000*i
            out.writerow([name,i]+[union_ms(spans.get(k,[]),a,a+1_000_000_000) for k in ('WindowServer','AirStats','iStat')])
