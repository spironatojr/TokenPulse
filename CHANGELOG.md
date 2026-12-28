# Changelog

All notable changes to **Token Pulse** are documented in this file.

This project follows [Semantic Versioning](https://semver.org/) (`MAJOR.MINOR.PATCH`).

## [0.9.1] - 2026-12-28

### Added
- Notice in the panel when a new version is available, with a link to the download. The app checks GitHub once a day, and you can turn this off in Settings.

### Fixed
- The installers now quit every running copy of Token Pulse, so an old version no longer stays open after an update.

## [0.9.0] - 2026-12-28

First public release.

### Added
- Native macOS menu bar app (SwiftUI + AppKit) that tracks usage and rate limits for **Claude Code**, **Antigravity**, and **Codex**.
- `Session` and `Weekly` meters with reset countdowns, per-model markers, and an alert when usage crosses a configurable threshold.
- Breakdown of tokens by day and by model.
- 11 themes, in dark and light variants.
- Global shortcuts to toggle the panel (`⌃⌥X`) and launch your default agent in the terminal (`⌃⌥A`).
- English and Brazilian Portuguese interface, following the macOS language by default.
- `tokenpulse-cli` for checking usage from the terminal.
- Universal DMG (Intel and Apple Silicon) and a `curl` installer.
