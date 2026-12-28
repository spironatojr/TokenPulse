#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/dist/Token Pulse.app"

if [[ ! -d "$APP_SRC" ]]; then
    echo "Token Pulse.app not found at $APP_SRC. Run ./Scripts/build_app.sh first."
    exit 1
fi

# Quit any running copy first, or macOS would keep showing the old version.
if pkill -U "$(id -u)" -x TokenPulse; then
    sleep 2
fi

echo "==> Copying Token Pulse.app to /Applications..."
rm -rf "/Applications/TokenPulse.app" "/Applications/Token Pulse.app"
cp -R "$APP_SRC" "/Applications/Token Pulse.app"

echo "==> Installing tokenpulse-cli to ~/.local/bin..."
mkdir -p "$HOME/.local/bin"
cp "$ROOT_DIR/dist/tokenpulse-cli" "$HOME/.local/bin/tokenpulse-cli"
chmod +x "$HOME/.local/bin/tokenpulse-cli"

echo "==> Opening Token Pulse..."
open "/Applications/Token Pulse.app" --args --open
echo "Done! Token Pulse is in /Applications and tokenpulse-cli is in ~/.local/bin."
