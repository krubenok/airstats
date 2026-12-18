"""Align CPU bursts with active GPU intervals. Event associations are not exclusive costs."""
from bisect import bisect_left
from datetime import datetime
from pathlib import Path
from random import Random
from statistics import mean, median
from xml.etree import ElementTree as ET
import csv
import sys

from metal_intervals import active_intervals, union_ms

MS = 1_000_000
SECOND = 1000 * MS


def regular_events(rows):
    # Form bursts in user + system time. Use the longest 3s train, independent
    # of GPU activity. Drop irregular maintenance work or spurious extra wakes.
    bursts = []
    for stamp, delta in rows:
        if delta < 0.25:
            continue
        if not bursts or stamp - bursts[-1][1] > 40*MS:
            bursts.append([stamp, stamp, 0])
        bursts[-1][1] = stamp
        bursts[-1][2] += delta
    chains = []
    for stamp, _, total in bursts:
        if total >= 1:
            chain = max((c for c in chains if 2750*MS <= stamp-c[-1] <= 3250*MS),
                        key=len, default=[])
            chains.append(chain + [stamp])
    events = max(chains, key=len, default=[])
    if len(events) < 6:
        raise ValueError("No regular refresh train detected")
    return events


def estimate(values):
    rng = Random(142)
    means = sorted(mean(rng.choices(values, k=len(values))) for _ in range(5000))
    return [round(v, 6) for v in (mean(values), median(values), means[124], means[4874])]


def phase_controls(intervals, triggers, start, stop):
    """Compare the entire train to 50 other phases of the same cadence.

    Preserve timing jitter and stay inside this condition. Shifting by more
    than 250 ms keeps controls clear of the measured 100 ms windows.
    """
    merged = []
    for a, b in intervals:
        if merged and merged[-1][1] >= a:
            merged[-1][1] = max(b, merged[-1][1])
        else:
            merged.append([a,b])
    ends = [b for a,b in merged]
    centers = [t for t in triggers if start <= t-1515*MS and t+1585*MS <= stop]
    if not centers:
        raise ValueError("No complete phase controls")
    def busy(t):
        a, b = t-15*MS, t+85*MS
        first = bisect_left(ends, a)
        last = bisect_left(ends, b)
        return union_ms(merged[first:last+1], a, b)
    offsets = [i for i in range(-1500,1501,50) if abs(i)>250 or i==0]
    return [(delta, len(centers), mean(busy(t+delta*MS) for t in centers)) for delta in offsets]


def run(root):
    origin = datetime.fromisoformat(ET.parse(root/'toc.xml').findtext('.//start-date')).timestamp()
    spans, last = active_intervals(root/'metal-gpu-intervals.xml')
    with (root/'events.csv').open('w') as events, (root/'phases.csv').open('w') as phases, \
            (root/'offsets.csv').open('w') as offsets:
        shifted = csv.writer(offsets)
        shifted.writerow(['mode','shift_ms','n','mean_WindowServer_ms'])
        out = csv.writer(events)
        out.writerow(['mode', 'trigger', 'elapsed_s', 'window_ms', 'before_ms', 'during_ms',
                      'after_ms', 'excess_ms'])
        totals = csv.writer(phases)
        totals.writerow(['mode','seconds','status_cpu_ms','cpu_pct','WindowServer_gpu_ms',
                         'AirStats_gpu_ms','iStat_gpu_ms','triggers','median_period_s'])
        for mode in ('air','neither','istat'):
            with (root/(mode+'.csv')).open() as f:
                rows = [(round((float(r['epoch'])-origin)*SECOND), float(r['cpu_delta_ms']))
                        for r in csv.DictReader(f)]
            start, end = rows[0][0], rows[-1][0]
            if not 0 <= start < end <= last:
                raise ValueError("Incomplete Metal trace")
            cpu = sum(d for _,d in rows)
            seconds = (end-start)/SECOND
            gpu = [union_ms(spans[k], start, end) for k in ('WindowServer','AirStats','iStat')]
            if mode == 'neither':
                triggers = list(range(start + 1500*MS, end, 3*SECOND))
                method = 'placebo'
            else:
                triggers = regular_events(rows)
                method = 'CPU'
            period = median([(b-a)/SECOND for a,b in zip(triggers,triggers[1:])])
            summary = [mode, seconds, round(cpu,6), round(cpu/seconds/10,6), *gpu, len(triggers), period]
            totals.writerow(summary)
            print(summary)
            controls = phase_controls(spans['WindowServer'], triggers, start, end)
            for shift, n, value in controls:
                shifted.writerow([mode, shift, n, round(value, 6)])
            actual = next(v for d, _, v in controls if d == 0)
            other = sorted(v for d, _, v in controls if d != 0)
            print('  observed, shifted median, range, shifts >= observed', actual, median(other),
                  min(other), max(other), sum(v >= actual for v in other))
            for width in (100, 50, 200):
                values = []
                for t in triggers:
                    # Account for sampling latency. Require both matched control
                    # windows to lie fully inside the same stable phase.
                    a = t - 15*MS
                    b = a + width*MS
                    offset = 750*MS
                    if a-offset < start or b+offset > end:
                        continue
                    samples = [union_ms(spans['WindowServer'],a+d,b+d) for d in (-offset,0,offset)]
                    excess = samples[1] - (samples[0]+samples[2])/2
                    out.writerow([mode, method, (t-start)/SECOND, width, *samples, round(excess,7)])
                    values.append(excess)
                print('  width, N, mean, median, bootstrap bounds', width, len(values), *estimate(values))


if __name__ == '__main__':
    run(Path(sys.argv[1]))
