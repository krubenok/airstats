# Remote monitoring

AirStats can watch up to 12 machines from the menu panel. The standalone agent and Mac app share one Rust monitoring core. The Mac app can watch other machines while sharing its own readings. Headless installations need no Mac, desktop session, database or cloud account beyond your existing tailnet.

## Set up a machine

First, connect Tailscale and check that your [tailnet policy](https://tailscale.com/docs/features/tailscale-serve) limits TCP 9474 to the intended viewers. Enable MagicDNS and HTTPS if needed.

### Mac desktop

1. In the bundled app, open **Settings → Remote** and click **Share via Tailscale**. This starts local sharing and configures Tailscale Serve. If Tailscale asks for approval, follow the link and try again.
2. Copy the machine name shown under **This Mac**. On the viewing Mac, paste it into **Settings → Remote**, click **Add**, then **Test**.

AirStats looks for Tailscale in Applications and the CLI in the standard Homebrew locations. Setup runs on demand without a resident helper. If you prefer to configure Serve yourself, turn on **Share locally on this Mac** and expand **Manual setup**. AirStats leaves pre-existing routes under your control.

**Turning off sharing** removes a route AirStats created if the current Tailscale node and dedicated route still match. If Tailscale is offline or the route changed, local sharing stops and the route may need manual cleanup. Quitting AirStats stops the listener but leaves the background Serve route in place for the next launch. Turn off sharing before uninstalling or changing accounts.

### Headless or manual setup

1. For headless installations, run the standalone executable for your OS and architecture. It runs in the foreground as an ordinary user. On Linux, make the downloaded binary executable with `chmod +x airstats-agent-linux-amd64` or its arm64 equivalent. For a headless Mac use the separate `airstats-agent-macos-universal` binary. On Windows, run the corresponding .exe from PowerShell. A service manager can keep it running after logout.
2. Check `tailscale serve status` before using port 9474. On the monitored machine, run the following [Serve command](https://tailscale.com/docs/reference/tailscale-cli/serve) and follow any prompts.

   ```sh
   tailscale serve --bg --https=9474 http://127.0.0.1:9473
   ```

3. On the viewing Mac, add the full hostname from the printed address in **Settings → Remote**, for example `studio.example.ts.net`. Omit the scheme, port and path. Select **Test**, then open the menu panel. Hover over a row for the full hostname and uptime. A failed request clears the readings and retries with increasing delays up to a minute.

The viewer also accepts a top-level setting before the first table in config.toml.

```toml
remoteHosts = ["studio.example.ts.net", "server.example.ts.net"]
```

## Access and troubleshooting

The server binds to IPv4 loopback only. Local processes can read it. Tailscale Serve terminates HTTPS and enforces your tailnet access policy. **Anyone allowed to reach that port can read the metrics.** Do not enable Funnel or expose the listener through a public proxy. The custom header prevents simple browser requests and is not a password. No process names, addresses, files, serial numbers, credentials or hostnames are returned. There is no control API.

For a local check on the monitored machine, run the first command. For a remote check, substitute your hostname in the second. Use curl.exe in Windows PowerShell.

```sh
curl -fsS -H 'X-AirStats: 1' http://127.0.0.1:9473/v1/stats
curl -fsS -H 'X-AirStats: 1' https://studio.example.ts.net:9474/v1/stats
```

For manual cleanup, verify that the route is dedicated to AirStats with `tailscale serve status`, remove it with `tailscale serve --https=9474 off`, then stop the agent. A leftover route still forwards to port 9473. Another local program could subsequently claim that port. Removing a machine in the viewer only stops this viewer's requests.

## Resource use and readings

The single-threaded Rust server waits for requests without a sampling timer. It shares a two-second cache among clients. The Mac dashboard always uses the same Rust readers for CPU ticks, VM statistics, root filesystem statistics and uptime. When sharing is enabled, a new response reuses CPU and VM readings less than four seconds old and root volume readings less than fifteen seconds old. Each missing or expired value is sampled on demand. Uptime comes directly from the monotonic clock. This lets the Mac answer while local sampling is paused. The standalone agent and CPU fallback measure between requests, taking a 200 ms baseline when there is no prior counter sample within 30 seconds. The viewer waits ten seconds between successful requests while the panel is open. Testing a connection performs one request. The server can still answer when the Mac is locked and awake.

Version 1 returns `os`, `uptime` in seconds, and fractions from 0 through 1 for `cpu`, `memory` and `disk`. Missing fields display a dash. CPU uses aggregate system counters. Windows systems with more than 64 logical processors may report just the calling processor group. Memory is an estimate based on available physical RAM on Windows, MemAvailable on Linux, and free plus inactive pages on macOS. It can differ from the local dashboard. Disk usage is based on space available to the agent on the root or Windows system volume. Run on the host for host readings. Container namespaces can change what is measured.

## Build

Use stable Rust with Cargo and the checked-in lockfile. On macOS install Xcode command line tools for the Mach APIs. From the repository root, run `cargo test --locked --manifest-path Agent/Cargo.toml` and `cargo build --locked --release --manifest-path Agent/Cargo.toml` for a native build. The standalone binary is `Agent/target/release/airstats-agent` (add .exe on Windows).

To build the distribution files for both x86-64 and ARM64, install the targets for the build host and run `Scripts/build-agents.sh` from Bash. Output goes to `dist/agents`.

| Host | Target setup |
| --- | --- |
| macOS | `rustup target add aarch64-apple-darwin x86_64-apple-darwin` |
| Linux | `rustup target add x86_64-unknown-linux-musl aarch64-unknown-linux-musl` |
| Windows with Visual Studio C++ build tools for both architectures | `rustup target add x86_64-pc-windows-msvc aarch64-pc-windows-msvc` |

On macOS, `Scripts/build.sh release` bundles and signs a universal library in Contents/Frameworks. No agent process is launched. A plain SwiftPM build supports viewing only. Run the [benchmark](BENCHMARK.md) to compare CPU and memory with the former Go implementation.

For unattended Linux operation, copy the appropriate executable to /usr/local/bin/airstats-agent and install [the example unit](airstats-agent.service) in /etc/systemd/system. Run `sudo systemctl daemon-reload` and `sudo systemctl enable --now airstats-agent`. Windows Task Scheduler can run the console program at startup under a dedicated account. For headless macOS use a launchd job with the absolute path to the standalone agent and no arguments.
