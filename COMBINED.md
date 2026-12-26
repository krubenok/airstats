# AirStats Combined

The `main` branch of `krubenok/airstats` is a local-first Apple Silicon configuration of AirStats.
The status item shows stacked efficiency and performance CPU history, GPU
history, then upload above download. Open the item for core rings, duplex
traffic, memory pressure and composition, startup disk, temperatures, fans,
battery when present and UTC. Select Details to reach the original AirStats
modules and process lists. Use Settings to customize the item.

The first launch uses a 3 second sample interval. Launch at login and public IP
lookup default to off. Updates come from GitHub Releases.

Open **Settings → Remote** to [monitor Linux, Windows and macOS machines over a tailnet](Agent/README.md). AirStats always uses the same Rust readers for CPU ticks, VM statistics, root filesystem statistics and uptime. Only the HTTP server loads on demand. The same core runs as a standalone agent on headless machines.

## Configuration

AirStats reads and writes `$XDG_CONFIG_HOME/airstats/config.toml`. An unset,
empty or relative base directory falls back to `~/.config/airstats/config.toml`.
The first launch seeds a missing default file from your existing settings.
Upgrades from the original edition copy missing JSON settings and history
from the AirStats support directory without replacing existing fork data.
The local JSON, history and a backup of the preceding TOML stay under
`~/Library/Application Support/AirStats Combined/`.

**Settings → About → TOML Configuration** shows the active path. Choose an
existing file to make it the persistent source, including at login. Use **Reload**
after manual edits or a Git pull. **Use XDG Default** clears the saved override.
The path precedence is `--config FILE`, `AIRSTATS_CONFIG`, the saved selection,
then XDG. For login with a custom shell environment, use the file picker or
a symlink in the default location.

```sh
air=/Applications/AirStats.app/Contents/MacOS/AirStats
"$air" --config-path
"$air" --export-config > ~/AirStats-example.toml
"$air" --check-config ~/AirStats-example.toml
# Quit any running instance first to try a different file for one session.
"$air" --config ~/AirStats-example.toml
```

Export to a **different** file. The shell truncates the destination before the
command starts. The export contains every current setting, including menu
items, notification rules, keyboard bindings and theme colors. For example,
a small file can specify only these overrides.

```toml
[general]
launchAtLogin = true
updateInterval = 3
fetchesPublicIP = false

[menuBar]
usesCombinedItem = true

[[menuBar.items]]
metric = "cpuUsage"
style = "graph"
showsCaption = false

[[menuBar.items]]
metric = "gpuUsage"
style = "graph"
showsCaption = false

[[menuBar.items]]
metric = "networkThroughput"
style = "stackedPair"
showsCaption = false
```

Omitted settings inherit the combined defaults. Readouts without an explicit
ID keep their menu bar positions across reloads using the metric and its
occurrence within the list. Give repeated readouts explicit UUIDs to preserve
their identities when reordering them. Lists replace the corresponding
defaults, with disabled rules added for missing notification metrics. The tables
are `general`, `menuBar`, `panel`, `charts`, `desktopWidget`, `notifications`,
`shortcuts.bindings` and `theme.metrics`. Widget coordinates appear after
positioning it. To define a shortcut, set `keyCode`, `modifierFlags` and
`characters` under a binding such as `[shortcuts.bindings.togglePanel]`.
Other action keys are `toggleOverlay`, `toggleMenuBarItem` and `openSettings`.
The OS owns login authorization and notification permissions.

Settings edits write a complete, sorted TOML document after a short debounce.
This expands defaults and removes comments. Opening or quitting without edits
leaves the file alone. If the source changes on disk, AirStats refuses to
overwrite it. Reload to accept the on-disk version. Invalid files produce a
diagnostic in About. AirStats does no periodic configuration polling.

With mise, use a symlink so UI edits follow the link into the repository. Review
the Git diff before committing. The app never commits or pushes changes.

```toml
[dotfiles]
"~/.config/airstats/config.toml" = { source = "dotfiles/.config/airstats/config.toml", mode = "symlink" }
```

## Local checks

Run `Scripts/build-collectors.sh` before `swift test`, then `bash Scripts/build.sh release`. Launch the app at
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

## Comparing individual redraws

The sensor card compares CPU and GPU temperatures, with independent
range controls for temperature and GPU load. Scrub a plot to see values.
The UTC card compares two clocks, including weekday rollovers. Click a
row or step by an hour, then choose Now to return to the current time.
Use `--render sensorsDetail clockDetail --dark --light --scale 2 --out preview`
for synthetic previews.

Run these separately with the same prerequisites as the isolation tests.
Each command temporarily stops the two menu items and restores them on exit.
The GPU test needs full Xcode and several GB of free space. Avoid interacting
with the menus or changing the foreground workload while recording.

```sh
bash Scripts/cpu-isolated.sh /absolute/path/to/AirStats.app ../cpu
bash Scripts/attribution.sh /absolute/path/to/AirStats.app ../gpu
python3 -B Scripts/test_attribution.py
```

The CPU test checks process identity every three seconds. The Metal test
captures 48 seconds of AirStats, 24 seconds without either status item,
and 48 seconds of iStat, with gaps for transitions. Each phase checks the
status processes at both boundaries. The CPU probe sleeps 10 ms between
reads. The longest sequence of bursts at 2.75 to 3.25 second intervals
estimates update times. CPU activity is a proxy for presentation. On a
different update cadence the analysis may reject the run.

* `phases.csv` separates active GPU time directly tagged to each app from
  shared WindowServer time. Overlapping channels within each group count once.
* `events.csv` compares a window beginning 15 ms before each trigger with
  equal windows 750 ms earlier and later. The primary window is 100 ms.
  Widths of 50 and 200 ms test sensitivity. The empty phase uses placebo
  events every three seconds. Negative excesses indicate background variation.
* `offsets.csv` slides the same train of 100 ms windows by 50 different
  offsets within each phase. It drops edge events for all shifts together.
  Adjacent shifts overlap. They show timing sensitivity and are correlated.

To repeat analysis on a local capture use `python3 -B Scripts/attribution.py ../gpu`.
Only share the three derived CSVs. The trace, XML and timestamp logs stay
private. A missing direct GPU interval does not exclude compositor work.

## Process lists on hover

CPU and memory share a process collector. On first use the app reads a
baseline and schedules one more process read 160 ms later. It delivers
those rows separately from the timed graphs. Closing the inspector
invalidates the follow-up, while moving directly between CPU and memory
keeps the same counters. The normal timer stays at the configured cadence.

Network takes two short, numeric, per-process nettop readings for its first
list. Subsequent readings reuse the preceding counters about every three
seconds while the inspector is visible. Going back within three seconds
can reuse the last rows. Rates use actual elapsed time. A new PID, changed
name or decreasing counter needs a new baseline. Short first intervals
may capture fewer active apps and can exaggerate short bursts.

To time a cold list with the combined profile on a real Mac, run
`AIRSTATS_TIME_HOVER=1 swift test --filter HoverTimingTests`. Run the test
by itself so other tests are outside the CPU measurement. It prints
elapsed time to first data, CPU time and row counts. CPU and memory share
the same measurement. The network CPU column covers child process time.
The 125 ms pointer dwell and window rendering are outside this test.

## Inspectors and settings

Choose **Settings → Appearance → Panel** to start in Overview or Details.
Click an Overview tile to pin its inspector. Click the tile again to close it.

- **Clock** — Use the plus button to search cities or time zone regions. Save up to eight clocks. Moving the selected hour updates every city for that instant, including daylight saving changes. Choose **Now** to return.
- **Network** — Expand the connection row for session totals, interface counters, Wi-Fi channel and link speed, and active interface addresses and rates. Session totals cover sampled traffic. Interfaces can reset, and VPN traffic may also cross a physical link, so adding all interface rates can double count traffic.
- **Storage** — Expand [**Drive activity and capacity**](docs/storage-detail.png) for read and write operations per second, cumulative device counters, filesystem names, available capacity and purgeable space. The menu bar, overview and low-space alerts use immediately free space. Only expanding this section asks macOS how much additional space it can reclaim. Click a volume to open it in Finder.
- **Battery** — Expand **Power and capacity** for the electrical, temperature and capacity readings your hardware supplies.
- **Notifications** — GPU usage and battery health rules are off by default. Enabling a rule keeps its collector active while the menu is closed. Battery health measures maximum capacity relative to design capacity, independently of the current charge.

To configure clocks in TOML, use time zone identifiers in display order.

```toml
[panel]
startsWithOverview = true
worldClocks = ["America/New_York", "Europe/London", "Asia/Tokyo"]
```

### Feature comparison

[**iStat Menus**](https://bjango.com/mac/istatmenus/) provides detailed connections, GPU rules, world clocks and power readings. [**Stats**](https://github.com/exelban/stats) includes multiple time zones and hardware monitors. [**MenuBar Stats**](https://www.seense.com/menubarstats/) includes battery-health alerts and device controls. AirStats uses its existing snapshots and clock timeline for the features above. It does not probe internet reachability, poll weather services, monitor S.M.A.R.T. status, change fan speeds or manage Bluetooth connections.

For fixture previews of these inspectors, run `AirStats --render clockDetail networkDetail storageDetail batteryDetail --expanded`. This uses example cities and does not modify your settings.
