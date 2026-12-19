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
