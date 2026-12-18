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

## Optional display batching

Right-click the status item and select “Refresh Bar Every 30s While Closed”.
The engine still records history at the selected interval. When the CPU,
GPU and network are ready, the closed bar repaints at the first sample
roughly 30 seconds after the last paint. The numbers can be stale between
paints. Opening the panel immediately presents the latest readings and
returns the bar to normal cadence. The option defaults to off. For a
one-launch experiment, start a fresh instance with `-BatchMenuDisplay YES`.
