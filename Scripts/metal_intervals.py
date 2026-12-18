"""Process-filtered active GPU intervals in Instruments trace-relative nanoseconds."""
from collections import defaultdict
from xml.etree import ElementTree as ET


def active_intervals(source):
    cache = {}
    spans = defaultdict(list)
    last = 0
    for _, row in ET.iterparse(source):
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
    for events in spans.values():
        events.sort()
    return spans, last


def union_ms(items, start, stop):
    end = start
    total = 0
    for a,b in items:
        if a >= stop: break
        total += max(0, min(stop,b) - max(a,end))
        end = max(end,b)
    return round(total/1e6,6)
