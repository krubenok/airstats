# Comparing the monitoring agents

The migration gate was lower CPU time under load and lower memory use on the same Mac. Both servers wait for requests when idle.

## Method

Use an Apple silicon Mac with port 9473 free and no active Tailscale Serve route to that port. Run from the repository root. The old agent is rebuilt from the last Go commit in an isolated directory.

```sh
base=$(mktemp -d)
git archive 6c44265 Agent | tar -xf - -C "$base"
(cd "$base/Agent" && go build -trimpath -ldflags="-s -w" -o "$base/go-agent" .)
Scripts/build-agents.sh macos
python3 Scripts/compare-agents.py "$base/go-agent" dist/agents/airstats-agent-macos-universal
```

The script alternates order across four pairs of fresh processes. It measures two idle seconds after startup, primes the 200 ms cold baseline, then requests four new samples at 2.1 second intervals. This interval exercises the same cache miss as a ten-second viewer refresh. Finally, it requests 5,000 cached responses on the same HTTP/1.1 connection. It checks the readings and verifies that the cached bytes stay identical throughout the burst.

CPU is server user plus system time from macOS proc_pid_rusage, converted from Mach ticks and divided by requests in that phase. Active memory is sampled after the four uncached requests, before the burst. Results are medians across runs. These measurements exclude viewer rendering, Tailscale, network transit and cold-start latency. Fresh request times are small enough to vary with system load.

The macOS agent uses the same Mach per-core counter source as the Swift dashboard. During development the previous aggregate counter API sometimes returned unchanged ticks on a rapid restart, leaving the first CPU reading unavailable. The signed library passed 15 successive start, read and stop cycles with the per-core collector.

## Results on Apple M3 Max

The final comparison used the arm64 slices of both universal release binaries. Go 1.27.5 built the baseline and Rust 1.99.1 built the replacement.

| Median per process | Go | Rust |
| --- | ---: | ---: |
| CPU in two idle seconds | 0 µs | 0 µs |
| CPU per fresh request | 254.17 µs | 143.67 µs |
| CPU per cached request | 81.74 µs | 31.66 µs |
| Idle resident memory | 8.48 MiB | 1.94 MiB |
| Idle physical footprint | 3.88 MiB | 1.30 MiB |
| Active resident memory | 9.66 MiB | 2.18 MiB |
| Active physical footprint | 4.24 MiB | 1.37 MiB |

A separate check loaded the signed universal library through RemoteServer in five fresh minimal Swift hosts. The median increase over each host's pre-load baseline after serving one external loopback request was 0.83 MiB resident and 0.23 MiB physical footprint. After stop, 0.80 MiB resident and 0.20 MiB footprint remained. The library stays mapped to protect thread-local destructors. The worker and sockets are closed. These deltas are specific to the test host and do not measure the full SwiftUI application.

## Earlier comparison at 2623394

At commit 2623394, run `Scripts/benchmark-collectors.sh` from the repository root on an Apple silicon Mac with SwiftPM’s Swift Build backend, stable Rust, and port 9473 free. Disable any Serve route to the port first. The script builds the previous Swift collectors from dbac12a and the current checkout with release size optimization. It places the drivers in temporary app bundles and reports the build directory. The driver starts the actual in-process server only for sharing trials.

The following medians come from six alternating pairs on one Mac. The CPU column measures process user and system time in microseconds per local sample. The memory columns show resident size and physical footprint at the end of each trial in MiB. Each trial warms the collectors, then takes 45 samples spaced 20 ms apart. The sharing case adds a local sample and a single HTTP request before those 45 samples. CPU and VM run on each panel tick. Disk and uptime run during warmup and on the extra sharing tick. The menu case exercises CPU alone after warmup. These figures cover the collector driver and exclude rendering, the rest of the app and the Python client.

| Workload | CPU µs before → after | RSS MiB | Footprint MiB |
| --- | ---: | ---: | ---: |
| CPU, menu closed | 226 → 60 | 6.27 → 6.23 | 2.54 → 2.53 |
| CPU and VM, panel | 241 → 70 | 8.30 → 8.20 | 3.68 → 3.57 |
| Panel with sharing | 233 → 77 | 8.99 → 8.88 | 3.85 → 3.75 |

Most of the CPU reduction comes from moving the diagnostic PID enumeration to the thread-count schedule. The first valid reading populates both counts. Panel updates refresh them at most once every three seconds. When the panel is closed, they retain the last values. CPU ticks and VM statistics keep their normal cadence.

To isolate sharing, the second comparison uses the **same executable** with the optimized count schedule on both sides. It toggles whether the Swift collectors connect to Rust, taking 11 samples with one request across eight alternating pairs. CPU was 118 → 116 µs per sample, RSS 8.90 → 8.88 MiB and footprint 3.76 → 3.76 MiB. Treat those differences as noise. First-response latency with a fresh dashboard sample fell from 203.6 to 1.4 ms. The driver checks that the shared CPU fraction matches the dashboard down to 1e-9.

Earlier menu-only prototypes that always loaded Rust added about 0.8 MiB RSS dynamically and 0.22 MiB statically. Both were rejected. That version loaded Rust only on opt-in. Swift still owns the schedule, local presentation, platform-specific details and fallback readers. Rust reuses fresh measurements for the remote endpoint and samples missing or expired data on demand.

### One-second sampling check

Four alternating pairs used the packaged universal libraries, with 11 panel samples spaced one second apart and fresh loopback requests on the first and last ticks. The driver calls the disk and system collectors on each of these ticks to exercise their caches. This cadence crosses the three-second process and thread count refresh interval. Median CPU was 475 → 256 µs/sample, RSS 9.00 → 8.94 MiB, physical footprint 3.868 → 3.875 MiB, and first request latency 204 → 1.1 ms. The median footprint shift is 8 KiB, half a page on this host and smaller than the variation across runs. Treat memory as unchanged. Individual CPU results overlap. These measurements establish no universal performance guarantee for other hardware or a running GUI.


## Always-on Rust readers

The next comparison uses the optimized Swift path at 2623394 as the baseline. Run `Scripts/benchmark-collectors.sh` at the repository root on an Apple silicon Mac with the Swift Build backend and both macOS Rust targets installed. Leave loopback port 9473 free and disconnect any Serve route to it. The driver uses the same process counters and alternating order described above. Both sides use the same PID enumeration cadence.

The application statically links a freestanding Rust object with an SDK shim. The arm64 Rust object has 616 bytes of text. Its only undefined symbols are Mach cleanup, memcpy and the shim calls. HTTP, the async runtime and the response cache remain in an optional library. Starting and stopping sharing installs and removes an atomic publication callback. The CPU baseline and all four local readers stay in place.

To isolate the reader change, the first prototype retained exactly the same diagnostic PID enumeration as Swift. Six pairs of release drivers, with no HTTP library loaded, gave these medians.

| Workload | CPU µs/sample, Swift → Rust | RSS MiB | Footprint MiB |
| --- | ---: | ---: | ---: |
| Menu CPU | 42.95 → 42.89 | 6.234 → 6.234 | 2.539 → 2.516 |
| Panel CPU and VM | 52.93 → 49.13 | 8.219 → 8.203 | 3.610 → 3.579 |

The original static prototype linked the agent archive and increased menu RSS by about 0.22 MiB. Within measurement noise the small object eliminates that cost. This measures warmed collectors in a test host, excluding SwiftUI, GPU rendering and network transit. Small changes in page counts can come from the linker and allocator.


With sharing enabled, the first short trial mixed a universal server library with a single-architecture build and showed 56 KiB higher RSS. Repeating with matched universal libraries, one local tick per second and HTTP requests ten seconds apart produced these results across 12 alternating pairs. The old version already ran Rust for this workload.

| Shared panel, unchanged PID schedule | 2623394 | Static readers |
| --- | ---: | ---: |
| Median CPU µs/sample | 858 | 964 |
| Mean CPU µs/sample | 866 | 881 |
| RSS MiB | 8.953 | 8.914 |
| Footprint MiB | 3.836 | 3.782 |

The median within-pair CPU difference was +9 µs/sample. The first four pairs gave 797 → 996 µs and the next eight gave 894 → 866 µs. The results were too variable to claim a CPU improvement. The final dashboard therefore also skips a system-wide PID scan on the count refresh path. Only the diagnostic probe displays that total. Public CPUCollector callers retain it by default. The UI's separate top-process list and thread total still use their existing schedules.

### Final dashboard configuration

Skipping the diagnostic scan reduced median CPU from 760 to 547 µs/tick across six one-second pairs with sharing. At that stage RSS was still 56 KiB higher with sharing and 104 KiB higher in the short menu test. The final build also reads the hardware model string from the original IORegistry buffer, compares the exact thread-zone name including its terminator, and delays the dashboard's thread query until the first panel tick. The CLI still collects both counts.

The final 45-tick results below use six alternating pairs, both universal HTTP libraries and the same size-optimized Swift build settings. An extra tick with one loopback request is included in the sharing row. The driver verifies that both versions send the CPU value from that local tick.

| Workload | CPU µs/sample, 2623394 → final | RSS MiB | Physical footprint MiB |
| --- | ---: | ---: | ---: |
| Menu CPU | 47.82 → 48.13 | 6.180 → 6.141 | 2.485 → 2.469 |
| Panel CPU and VM | 202.16 → 177.89 | 8.219 → 8.219 | 3.610 → 3.641 |
| Panel with sharing | 214.46 → 182.24 | 8.906 → 8.906 | 3.782 → 3.797 |

The menu CPU change is under one percent. Panel and sharing physical footprints were two and one 16 KiB pages higher respectively. Page counts and CPU times vary between launches. The panel series was especially variable as the Mac's load changed. Compare within each workload and avoid extrapolating to a percentage of whole-app utilization. The measurements cover Apple silicon only.
