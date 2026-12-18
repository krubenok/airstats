"""Usage: python3 Scripts/summary.py results-directory"""
import csv
import statistics
import sys
from pathlib import Path

root = Path(sys.argv[1])
def cpu_time(name):
    seconds = 0.
    for part in (root / f'daemon-{name}.txt').read_text().strip().split(':'):
        seconds = seconds * 60 + float(part)
    return seconds

with (root / 'cpu.csv').open() as f:
    rows = list(csv.DictReader(f))
duration = float(rows[-1]['seconds'])
def average(key):
    total = 0
    previous = 0
    for row in rows:
        now = float(row['seconds'])
        total += float(row[key]) * (now - previous)
        previous = now
    return total / duration

daemon = (cpu_time('end') - cpu_time('start')) * 100 / duration
air, menu = average('air_cpu_pct'), average('istat_cpu_pct')
print(f'{duration:.2f} s. CPU as % of one core')
print(f'AirStats {air:.4f}, iStat user {menu:.4f}, iStat daemon ~{daemon:.4f}, iStat total ~{menu+daemon:.4f}')
print(f'AirStats / iStat = {air/(menu+daemon):.2%}. Target <= 10%.')
for key in ('air_MiB', 'istat_MiB'):
    print(f'{key} median (user processes only) = {statistics.median(float(r[key]) for r in rows):.2f}')
