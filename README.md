# TopStats for macOS

A native macOS menu bar monitor for **CPU, GPU, memory and network**, with a
details panel in Activity Monitor's visual language. The macOS sibling of
[omarchy-topstats](https://github.com/KaplanHalil/omarchy-topstats), written in
Swift and SwiftUI.

<p align="center">
  <img src="docs/preview.png" alt="TopStats panel" width="560">
</p>

<p align="center">
  <img src="docs/memory.png" alt="Memory" width="200">
  <img src="docs/gpu.png" alt="GPU" width="200">
  <img src="docs/network.png" alt="Network" width="200">
</p>

## Features

- **Per-core CPU bars coloured by cluster**: Super orange, Performance purple,
  Efficiency turquoise. Clusters are read from the chip, so new tiers appear
  automatically.
- CPU Load history stacked by cluster, plus Activity Monitor's System / User split.
- GPU utilization, renderer and tiler as ring gauges, with GPU memory.
- Memory used / pressure / swap gauges, a green-yellow-red pressure graph, and
  the App, Wired, Compressed and Cached breakdown.
- Network receive/send rates on a calmer 3-second clock, with a mirrored graph.
- Top three apps by CPU or memory, with helper processes folded into their app.
- Light and dark mode. No root, no daemon, no network connections, no dependencies.

## Install

Requires macOS 14+ and Xcode or just the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/KaplanHalil/macos-topstats.git
cd macos-topstats
make install
```

This builds `TopStats.app`, copies it to `/Applications` and opens it. Turn on
**Open at login** in Settings to start it with your Mac.

## Use

- **Click** CPU, GPU, RAM or NET: open that tab. Click again to close.
- **Right-click**: open Activity Monitor.
- **← / →**, **h / l** or **1 – 4**: switch tabs. **r** refresh apps, **s** settings, **Esc** close.

## Settings

| Setting | Default | Options |
| --- | --- | --- |
| CPU / GPU percentage, memory used, network rates | on | Show or hide each in the menu bar |
| CPU meter | Per core | Per core or a single stacked meter |
| Update every | 1 s | 0.5, 1, 2, 5 s |
| Network every | 3 s | 1, 2, 3, 5 s |
| Open at login | off | Registers a login item |

## How it reads data

| Metric | Source |
| --- | --- |
| CPU | `host_processor_info` per-core ticks |
| Core clusters | `IODeviceTree:/cpus` and `hw.perflevelN.name` |
| Memory | `host_statistics64`, `vm.swapusage`, `kern.memorystatus_level` |
| GPU | IOKit `IOAccelerator` → `PerformanceStatistics` |
| Network | `NET_RT_IFLIST2` counters for `en*` and the primary interface |
| Apps | `proc_listallpids` + `proc_pid_rusage` |

Other users' processes, per-app GPU usage and CPU temperature need root or
private APIs on macOS, so they are left out.

## Build

```bash
make app        # build/TopStats.app
make run        # build and open
make snapshot   # render every tab to PNGs in build/snapshots
```

## Remove

Quit TopStats from its panel and delete `/Applications/TopStats.app`.

## License

MIT. See [LICENSE](LICENSE).
