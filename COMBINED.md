# AirStats Combined

The `combined` branch is a local-first Apple Silicon configuration of AirStats.
The status item shows stacked efficiency and performance CPU history, GPU
history, then upload above download. Open the item for core rings, duplex
traffic, memory pressure and composition, startup disk, temperatures, fans,
battery when present and UTC. Select Details to reach the original AirStats
modules and process lists. Use Settings to customize the item.

The first launch uses a 3 second sample interval. The fork has a separate
bundle ID and settings directory (`~/Library/Application Support/AirStats Combined`).
Launch at login and public IP lookup default to off. The upstream Sparkle
updater is not started. Build this branch again to update it.

## Local checks

Run `swift test`, then `bash Scripts/build.sh release`. Launch the app at
the printed path. This produces a locally signed app, without notarization.
Use `--render panel menuBar --scenario nominal --dark --scale 2 --out preview`
on the executable for fixture images. Live sensor support can be checked with
`--probe cpu gpu thermal --repeat 2`.

## Reproducible comparison

Run the release alongside iStat Menus 7. Keep both items visible, with
settings and dropdowns closed. Wait for history to populate. From the
checkout run the following commands using full Xcode on macOS.

```sh
bash Scripts/compare.sh ../measurements 90
python3 Scripts/summary.py ../measurements
```

Use a fresh directory for each trial. Keep power mode, display configuration
and foreground workload constant. Repeat with both panels open separately
if measuring interactive cost. Never upload raw traces or unfiltered XML.
They can identify unrelated processes and windows.

The CPU phase uses delta user plus system time from proc_pid_rusage and
the Mach timebase. One busy core is 100%. iStat's root daemon is measured
separately using ps TIME to centisecond precision. The CSV column
istat_cpu_pct includes the user processes only. The summary adds the daemon.
Physical footprint excludes that daemon.

The separate Metal phase merges overlapping active GPU intervals by process.
The report lists only processes with attributed activity. An absent process
does not establish zero total GPU cost. WindowServer includes the whole
desktop and its work cannot be assigned to a status item from these data.
The 10% CPU and GPU goals are acceptance criteria, not performance guarantees.

## Live rendering and card details

The graph renderer paints one bitmap at the selected sample rate. A Core
Animation layer presents it without replacing the status button image or
scheduling a second redraw timer. The default is three seconds. Batching
has been removed.

Hover a card for its detail window. It opens on the left when space permits
and follows the screen edges. Click to pin, click again to release. The
network card measures per-process traffic with a short nettop sample only
while open. Public IP lookup stays off until enabled. Wi-Fi and tunnel
details depend on what macOS makes available. The temperature gauges use
active-state GHz estimates on the M3 Max via optional, private IOReport
channels and device-tree tables. Unsupported readings are omitted. Other
hardware and future OS releases may expose different tables.

The networkDetail render surface uses synthetic addresses and traffic.
Try the executable with `--render panel networkDetail menuBar --scenario nominal --dark --scale 2 --out preview`.

## Isolating display overhead

The following runs require an already running local build and the iStat
Menus 7 user LaunchAgent. They temporarily stop each menu item, leave
the iStat helper and daemon running in every phase, and restore both items.
Save settings and leave both panels closed during measurement. Run one
script at a time. Measurements remain local and may take several GB.

```sh
bash Scripts/isolated.sh /absolute/path/to/AirStats.app ../separate
bash Scripts/grouped.sh /absolute/path/to/AirStats.app ../grouped
```

The first records independent CPU and Metal windows for each item and a
control. The second records CPU time with each item alone, then one trace
with three timed 24-second windows. Check windows.log for panel use.
Use the final row of each CPU file, dividing the cumulative status CPU
seconds by elapsed time and multiplying by 100. The daemon is present
even in the control, so compare status to status. WindowServer is a noisy
system-wide measure. If a control exceeds an item window, subtracting that
control cannot yield a credible per-item GPU ratio.
