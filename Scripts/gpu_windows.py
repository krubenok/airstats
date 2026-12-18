"""Read the time windows and Metal trace XML produced by grouped.sh.

Only emit active interval unions for the relevant processes. Keep raw XML private.
"""
import csv
from collections import defaultdict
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
cache = {}
spans = defaultdict(list)
last = 0
for _, row in ET.iterparse(root/'grouped.xml'):
    if row.tag != 'row':
        continue
    def column(i):
        cell = row[i]
        if 'ref' in cell.attrib:
            return cache[cell.get('ref')]
        value = cell.text if i < 2 else cell.get('fmt')
        if 'id' in cell.attrib:
            cache[cell.get('id')] = value
        return value
    # An XML ID may have been defined in a nested field in an earlier row.
    for element in row.iter():
        if element.tag in ('duration','start-time','gpu-state','process') and 'id' in element.attrib:
            cache[element.get('id')] = element.text if element.tag in ('duration','start-time') else element.get('fmt')
    name = column(10) or ''
    if column(7) == 'Active' and name.startswith(('WindowServer (','AirStats (','iStat Menus','com.bjango.')):
        a = int(column(0))
        b = a + int(column(1))
        last = max(last,b)
        key = 'WindowServer' if name.startswith('WindowServer') else 'AirStats' if name.startswith('AirStats') else 'iStat'
        spans[key].append((a,b))
    row.clear()
assert last >= max(t for _,_,t in windows), "Trace did not span the last complete interval"

def union_ms(items, start, stop):
    end = start
    total = 0
    for a,b in items:
        if a >= stop: break
        total += max(0, min(stop,b) - max(a,end))
        end = max(end,b)
    return round(total/1e6,6)

for events in spans.values():
    events.sort()
with (root/'gpu.csv').open('w') as f:
    out = csv.writer(f)
    out.writerow(['item','second','WindowServer_ms','AirStats_ms','iStat_ms'])
    for name,t,end in windows:
        print(name, 'duration 24s', {key:union_ms(events,t,end) for key,events in spans.items()})
        for i in range(24):
            a = t + 1_000_000_000*i
            out.writerow([name,i]+[union_ms(spans.get(k,[]),a,a+1_000_000_000) for k in ('WindowServer','AirStats','iStat')])
