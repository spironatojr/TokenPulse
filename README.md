<h1 align="center">Token Pulse</h1>

<p align="center">
  Your Claude Code, Codex, Antigravity, Grok, and Kimi limits, right in the macOS menu bar.
</p>

<p align="center">
  <img src="docs/screenshots/panel.png" width="380" alt="Token Pulse panel showing session and weekly usage for Claude, Antigravity, and Codex">
</p>

Token Pulse is a small native app that shows how much of your AI coding limits you have used, when they reset, and where your tokens went.

## Features

- **Session and weekly meters** for each agent, with reset countdowns and markers for model-specific limits.
- **Add only what you use:** click **+** to connect Claude Code, Codex, Antigravity, Grok, or Kimi Code.
- **Limit alerts:** the menu bar icon turns red when any limit reaches 80%, 90%, or 95%. You choose the threshold.
- **Token breakdown** by day and by model, including input, output, and cache.
- **11 themes:** Tokyo Night, Catppuccin, Ristretto, Gruvbox, Nord, Everforest, Kanagawa, Matte Black, Catppuccin Latte, Rosé Pine Dawn, and Flexoki Light.
- **One-key launch:** open your default agent in Ghostty, Terminal, or iTerm from anywhere.
- **Update notice** when a new version is out.
- **Command line tool** for checking usage without leaving the terminal.
- **English and Brazilian Portuguese**, following your macOS language.

## Screenshots

| Breakdown | Add an agent | Settings |
|:---:|:---:|:---:|
| <img src="docs/screenshots/breakdown.png" width="260" alt="Tokens by day and by model"> | <img src="docs/screenshots/add.png" width="260" alt="Page for adding an agent"> | <img src="docs/screenshots/settings.png" width="260" alt="Settings"> |

| Catppuccin | Gruvbox | Rosé Pine Dawn |
|:---:|:---:|:---:|
| <img src="docs/screenshots/panel-catppuccin.png" width="260" alt="Panel in the Catppuccin theme"> | <img src="docs/screenshots/panel-gruvbox.png" width="260" alt="Panel in the Gruvbox theme"> | <img src="docs/screenshots/panel-rose-pine-dawn.png" width="260" alt="Panel in the Rosé Pine Dawn theme"> |

*Screenshots use sample data.*

## Install

Requires **macOS 14 (Sonoma) or later**, on Intel or Apple Silicon. You also need an account with at least one of the supported agents.

### DMG

1. Download [**TokenPulse.dmg**](https://github.com/spironatojr/TokenPulse/releases/latest/download/TokenPulse.dmg).
2. Open it and drag **Token Pulse** to **Applications**.
3. Open the app. Token Pulse is not notarized by Apple, so macOS may block the first launch. If it does, go to **System Settings > Privacy & Security** and click **Open Anyway**.

### Terminal

Installs the app in `/Applications` and `tokenpulse-cli` in `~/.local/bin`:

```bash
curl -fsSL https://raw.githubusercontent.com/spironatojr/TokenPulse/main/install.sh | bash
```

### Update

Run the terminal command again, or download the new DMG and replace the app in **Applications**. If you use the DMG, quit Token Pulse first so the old version does not keep running.

### Uninstall

Quit Token Pulse, then run:

```bash
rm -rf "/Applications/Token Pulse.app" ~/.local/bin/tokenpulse-cli ~/.local/state/tokenpulse
```

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌃⌥X` | Open or close the panel (global, configurable) |
| `⌃⌥A` | Launch your default agent ★ in the terminal (global, configurable) |
| `R` | Refresh |
| `1`–`5` | Select an agent |
| `⌃↑` / `⌃↓` | Reorder agents |
| `Esc` | Close the panel |

## Command line

```bash
tokenpulse-cli status                 # current usage
tokenpulse-cli usage-update --force   # refresh now
tokenpulse-cli json                   # machine-readable output
tokenpulse-cli themes                 # available themes
```

## Where the data comes from

Token Pulse gets limits through each agent's command line tool or its provider's usage endpoint, using your existing sign-in. It reads token history from the files those tools keep on your Mac.

| Agent | Limits | History |
|---|---|---|
| Claude Code | `claude /usage` or the Anthropic usage endpoint | `~/.claude/projects` |
| Antigravity | `agy -p /usage` | Local Antigravity history and conversations |
| Codex | `codex app-server`, with the ChatGPT usage endpoint as a fallback | `~/.codex/sessions` |
| Grok | The xAI billing endpoint the Grok CLI uses | `~/.grok/sessions` |
| Kimi Code | The Kimi usage endpoint the Kimi CLI uses | `~/.kimi-code/sessions` |

Token Pulse never renews or changes the Grok and Kimi sign-ins. When one lapses, the panel keeps the last limits until you open that agent again.

Results are cached in `~/.local/state/tokenpulse`.

Once a day, the app also asks GitHub for the latest release so it can tell you about new versions. You can turn this off in **Settings**.

## Build from source

You need the Command Line Tools (`xcode-select --install`) or Xcode. Command Line Tools 27 do not include the `SwiftUIMacros` plugin, so without Xcode the build script uses the macOS 26 SDK if it is installed.

```bash
git clone https://github.com/spironatojr/TokenPulse.git
cd TokenPulse
./Scripts/build_app.sh             # universal app in dist/
./InstallToApplications.command    # install the app and the CLI
./Scripts/make_dmg.sh              # optional: create dist/TokenPulse.dmg
```

To build faster for your Mac only, run `ARCHS="$(uname -m)" ./Scripts/build_app.sh`.

To regenerate the screenshots, run `"dist/Token Pulse.app/Contents/MacOS/TokenPulse" --render-preview docs/screenshots`.

## Acknowledgements

The panel design is based on the agents panel in [Omarchy](https://github.com/omacom/omarchy). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Token Pulse is an independent project, not affiliated with Anthropic, Google, OpenAI, xAI, or Moonshot AI.

## License

[MIT](LICENSE)
