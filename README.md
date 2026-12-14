# Usage Meter

A small macOS menu bar app that shows how much of your Claude and Codex usage limits you have used, with live status for each session.

![Usage Meter widget](docs/menu-bar-widget.png)

## What it does

- Shows the 5-hour and weekly usage for Claude and Codex at a glance.
- Lists recent sessions and whether each one is working or idle.
- Shows a dock icon with the current usage, with optional visibility settings.
- Runs as a menu bar utility (`LSUIElement`), with no main window.

<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Usage Meter app icon">
</p>

## Requirements

- macOS 13 or later
- Apple Silicon or Intel Mac

## Build

Requires the Xcode command line tools (`swiftc`, `iconutil`, `hdiutil`).

```bash
./build.sh
```

This builds a universal `Usage Meter.app` and a DMG into `dist/` (both git-ignored).

## Project layout

| Path | Purpose |
| --- | --- |
| `Sources/` | Swift source for the app (`main.swift` is the entry point) |
| `Sources/Claude.swift`, `Sources/Codex.swift` | Usage and session data for each provider |
| `Sources/Window.swift`, `Sources/Views.swift` | Menu bar widget and popover UI |
| `Sources/Settings*.swift` | Preferences |
| `make-icon.swift`, `make-logos.swift` | Generate the app icon and provider logos |
| `build.sh` | Build, sign, and package |
