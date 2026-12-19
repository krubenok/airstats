<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png">
  <img src="docs/logo-light.png" alt="" width="104">
</picture>

<h3>AirStats</h3>

An ultra lightweight macOS system monitor.

<hr width="140">

</div>

AirStats is a system monitor for the Mac menu bar. It reads CPU, memory, GPU, network,
disk, battery, temperature, process and host statistics from the kernel and shows them in
three places: the menu bar itself, a panel that drops down when you click the status item,
and a desktop widget you can leave on screen.

Open **Settings → Remote** to [monitor Linux, Windows and macOS machines over a tailnet](Agent/README.md). AirStats always uses the same Rust readers for CPU ticks, VM statistics, root filesystem statistics and uptime. Only the HTTP server loads on demand. The same core runs as a standalone agent on headless machines.

It is built to be genuinely light. A menu bar monitor runs all day, every day, so AirStats
holds a few megabytes and a fraction of a percent of one core rather than the tens of
megabytes its peers take. It has no Dock icon, and reads the system through Mach, IOKit,
sysctl and CoreWLAN.

## Requirements

- macOS 14 or later
- Intel or Apple silicon

## Install

This is the [combined edition](COMBINED.md). Download
[AirStats.dmg](https://github.com/krubenok/airstats/releases/latest/download/AirStats.dmg)
from [GitHub Releases](https://github.com/krubenok/airstats/releases), open the image
and drag AirStats to Applications. The universal app includes Intel and Apple silicon.
Updates for this edition are distributed through GitHub Releases. The upstream
Homebrew cask and Sparkle feed serve a different build.

For verification and the automated signing process, see [Releasing](RELEASING.md).

## Configuration

Edit `~/.config/airstats/config.toml` or select a different TOML file under
**Settings → About**. See [XDG paths, validation and mise integration](COMBINED.md#configuration).

## Build from source

The universal build has been verified with Xcode 27 on Apple silicon. Older Xcode and
macOS build environments may work, but have not been verified. The macOS 26 SDK enables
Liquid Glass; builds with an earlier SDK use AirStats' existing material and sheen fallback.

```sh
# Install stable Rust with rustup, then add both macOS architectures.
rustup target add aarch64-apple-darwin x86_64-apple-darwin
app="$(Scripts/build.sh release | tail -n 1)"
open "$app"
```

`Scripts/build.sh` builds both architectures, wraps them in one universal `.app` bundle,
copies `Sparkle.framework` and the universal Rust library into `Contents/Frameworks`, and signs it ad hoc. macOS grants a
status item only to a signed bundle with `LSUIElement` set. Run the script with no
argument for a debug build.

An ad-hoc signature is enough to run a build you made yourself, and not enough to travel:
macOS refuses an ad-hoc bundle that arrived over the internet. `Scripts/release.sh` is what
produces the download above, signing with a Developer ID certificate and stapling Apple's
notarization ticket to the `.dmg`.

## Source layout

| Path | What lives there |
| --- | --- |
| `Sources/AirStatKit` | Collectors, the sampling engine, settings, formatting. No UI. |
| `Sources/AirStatUI` | Menu bar drawing, panel, desktop widget, settings window, charts, design system. |
| `Sources/AirStats` | The executable, app delegate, and the probe and render commands. |
| `Tests/AirStatKitTests` | Contract tests for the collectors, plus settings and formatting. |
| `Scripts/build.sh` | Builds the binary and assembles the `.app`. |
| `Scripts/release.sh` | Signs, notarizes and packages the `.dmg` that ships. |
| `Scripts/next-release-version.sh` | Calculates the next UTC release version from git tags. |
| `Scripts/benchmark.py` | Samples the menu bar monitors on your Mac over one shared window. |

`AirStatKit` never imports SwiftUI or AppKit, which is what lets the tests and the probe
run in a windowless process.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) has the checks to run before a pull request and the
house rules.

## Contact

Bugs and feature requests go on the [issue tracker](https://github.com/byrencheema/airstats/issues).
For anything private, email [hello@airstats.app](mailto:hello@airstats.app).

## License

MIT. See [LICENSE](LICENSE).
