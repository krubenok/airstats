"""Summarize per-process union of active GPU intervals from xctrace metal-gpu-intervals XML."""
import collections
import sys
import xml.etree.ElementTree as ET

cache = {}
spans = collections.defaultdict(list)
for _, element in ET.iterparse(sys.argv[1]):
    if "id" in element.attrib:
        cache[element.attrib['id']] = (element.text,element.get('fmt'))
    if element.tag != 'row':
        continue
    def field(index, attr=0):
        node = element[index]
        return cache.get(node.get('ref', node.get('id')), (None,None))[attr]
    if field(7,1) == 'Active' and field(10,1):
        start = int(field(0))
        spans[field(10,1)].append((start,start+int(field(1))))
    element.clear()
print("process,intervals,active_ms")
for process, items in sorted(spans.items()):
    total = end = 0
    for a,b in sorted(items):
        total += max(0,b-max(a,end))
        end = max(end,b)
    print(f'{process},{len(items)},{total/1e6:.6f}')
