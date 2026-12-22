<p align="center">
  <img src="./apps/web/public/icon.png" width="128" height="128" alt="MacStats" />
</p>

<h1 align="center">MacStats</h1>

<p align="center">Open-source system monitor for macOS. Lives in the menu bar.</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-macOS%2013%2B-blue">
  <img alt="Language" src="https://img.shields.io/badge/swift-6.3-orange">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green">
</p>

---

## Why

Activity Monitor is heavy and buried in `/Applications/Utilities`; iStat Menus is great but paid. MacStats sits in the middle: CPU, RAM, disk, network, battery and the top processes at a glance, straight from the menu bar.

## What it does

- **Menu bar** — pick any of CPU %, GPU %, temperature, RAM, disk I/O, network rate and, on Macs without a battery, the watts drawn from the outlet. Each one is its own status item, so macOS hides them one by one when the bar gets crowded. Prefer a clean bar? Turn on the plain app icon and drop every metric.
- **Dropdown** — live readouts per domain plus the top processes by CPU / RAM / Disk / Network / Energy. Clicking an icon opens the list already on that metric's tab. Choose which icons open it and which sections it shows.
- **Main window** — Overview, CPU, GPU, Memory, Disk, Network, Battery, Temperature, Fans and a filterable process table, each chart with a `1m / 1h / 24h` switcher.
- **Energy history** — on Macs without a battery, kWh drawn from the outlet per day for the last 30 days, and whether that is a lot. It starts recording when you install it; the days stay on your Mac.
- **Cheap when idle** — the expensive probes (process list, battery, volume capacity, temperature, fans, Wi-Fi, `nettop`) only run while some view needs them. Idle sits around 76 MB and ~0.5 % CPU.
- **Settings** — last tab in the main window sidebar: what shows in the menu bar, which icons open the dropdown and what it contains, and whether MacStats appears in the Dock (off by default).
- **Cores** — a drawing of your chip with every core lit by its load, and the apps that used each kind of core. Under CPU in the dropdown and the main window.
- **Native and offline** — Swift 6 + SwiftUI + AppKit, no dependencies, no accounts, no telemetry. The only outbound call is the public-IP lookup in the Wi-Fi pane.

## Install

Download the `.dmg` from [Releases](../../releases) and drag MacStats to `/Applications`.

The build isn't signed with an Apple Developer ID, so Gatekeeper blocks the first launch. Right-click the app → **Open** → **Open**, or allow it in System Settings → Privacy & Security.

Requires macOS 13+ on Apple Silicon.

## Build from source

```bash
cd apps/macos
./Scripts/run.sh             # debug build + launch
./Scripts/bundle.sh release  # production .app under .build/
```

The repo is a small monorepo: `apps/macos` is the app, `apps/web` the landing page (`npm install && npm run dev`).

Needs the Swift 6.3 toolchain (Xcode 15+). No package dependencies.

## Usage

Click any menu bar item to open the dropdown. The checkboxes at the bottom choose which metrics show in the bar (persisted across restarts). The window icon in the header opens the main window; `⌘Q` quits. There's no settings window, on purpose.

## Limitations

- No SMC voltage / current sensors — the keys vary per chip family. Fan RPM does work.
- Wi-Fi SSID needs Location permission on macOS 13+; without it the pane shows "Connected" but no name.
- Not signed or notarized yet, hence the Gatekeeper override above.
- Apple Silicon only. On Intel the temperature, GPU and fan panes hide themselves.

## Contributing

Issues and PRs welcome, but this is meant to stay small. Before opening one: `swift build -c release` passes and `./Scripts/run.sh` launches cleanly. No tests, manual verification is the bar.

Architecture notes, the sampling design and the tricky Darwin APIs live in [`CLAUDE.md`](./CLAUDE.md) (mirrored at [`AGENTS.md`](./AGENTS.md)).

## Credits

Icon hand-authored. Inspired by [iStat Menus](https://bjango.com/mac/istatmenus/).

## License

MIT. See [LICENSE](./LICENSE).
