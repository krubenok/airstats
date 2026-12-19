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

## Sharing the Mac dashboard’s collectors

Run `Scripts/benchmark-collectors.sh` from the repository root on an Apple silicon Mac with SwiftPM’s Swift Build backend, stable Rust, and port 9473 free. Disable any Serve route to the port first. The script builds the previous Swift collectors from dbac12a and the current checkout with release size optimization. It places the drivers in temporary app bundles and reports the build directory. The driver starts the actual in-process server only for sharing trials.

The following medians come from six alternating pairs on one Mac. The CPU column measures process user and system time in microseconds per local sample. The memory columns show resident size and physical footprint at the end of each trial in MiB. Each trial warms the collectors, then takes 45 samples spaced 20 ms apart. The sharing case adds a local sample and a single HTTP request before those 45 samples. CPU and VM run on each panel tick. Disk and uptime run during warmup and on the extra sharing tick. The menu case exercises CPU alone after warmup. These figures cover the collector driver and exclude rendering, the rest of the app and the Python client.

| Workload | CPU µs before → after | RSS MiB | Footprint MiB |
| --- | ---: | ---: | ---: |
| CPU, menu closed | 226 → 60 | 6.27 → 6.23 | 2.54 → 2.53 |
| CPU and VM, panel | 241 → 70 | 8.30 → 8.20 | 3.68 → 3.57 |
| Panel with sharing | 233 → 77 | 8.99 → 8.88 | 3.85 → 3.75 |

Most of the CPU reduction comes from moving the diagnostic PID enumeration to the thread-count schedule. The first valid reading populates both counts. Panel updates refresh them at most once every three seconds. When the panel is closed, they retain the last values. CPU ticks and VM statistics keep their normal cadence.

To isolate sharing, the second comparison uses the **same executable** with the optimized count schedule on both sides. It toggles whether the Swift collectors connect to Rust, taking 11 samples with one request across eight alternating pairs. CPU was 118 → 116 µs per sample, RSS 8.90 → 8.88 MiB and footprint 3.76 → 3.76 MiB. Treat those differences as noise. First-response latency with a fresh dashboard sample fell from 203.6 to 1.4 ms. The driver checks that the shared CPU fraction matches the dashboard down to 1e-9.

Earlier menu-only prototypes that always loaded Rust added about 0.8 MiB RSS dynamically and 0.22 MiB statically. Both were rejected. The shipped path loads Rust only on opt-in. Swift still owns the schedule, local presentation, platform-specific details and fallback readers. Rust reuses fresh measurements for the remote endpoint and samples missing or expired data on demand.

### One-second sampling check

Four alternating pairs used the packaged universal libraries, with 11 panel samples spaced one second apart and fresh loopback requests on the first and last ticks. The driver calls the disk and system collectors on each of these ticks to exercise their caches. This cadence crosses the three-second process and thread count refresh interval. Median CPU was 475 → 256 µs/sample, RSS 9.00 → 8.94 MiB, physical footprint 3.868 → 3.875 MiB, and first request latency 204 → 1.1 ms. The median footprint shift is 8 KiB, half a page on this host and smaller than the variation across runs. Treat memory as unchanged. Individual CPU results overlap. These measurements establish no universal performance guarantee for other hardware or a running GUI.
