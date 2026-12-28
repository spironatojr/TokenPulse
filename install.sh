#!/usr/bin/env bash
# Installs or updates Token Pulse from the latest release:
#   curl -fsSL https://raw.githubusercontent.com/spironatojr/TokenPulse/main/install.sh | bash
set -euo pipefail

BASE_URL="${TOKENPULSE_BASE_URL:-https://github.com/spironatojr/TokenPulse/releases/latest/download}"
APP_DIR="${TOKENPULSE_APP_DIR:-/Applications}"
BIN_DIR="${TOKENPULSE_BIN_DIR:-$HOME/.local/bin}"
APP="$APP_DIR/Token Pulse.app"
MIN_MACOS=14
WORK=""

fail() {
    echo "Error: $*" >&2
    exit 1
}

cleanup() {
    [[ -n "$WORK" ]] || return 0
    if [[ -d "$WORK/mnt/Token Pulse.app" ]]; then
        hdiutil detach "$WORK/mnt" -quiet 2>/dev/null || return 0
    fi
    rm -rf "$WORK"
}

# Quits every running copy, wherever it was opened from. Otherwise an old copy outside
# $APP_DIR keeps running and hides the version that was just installed.
quit_running_copies() {
    local uid
    uid="$(id -u)"
    pkill -U "$uid" -x TokenPulse || return 0
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -U "$uid" -x TokenPulse >/dev/null || return 0
        sleep 0.5
    done
    fail "Token Pulse is still running. Quit it and try again."
}

# Everything lives in main so an interrupted download never runs half a script.
main() {
    [[ "$(uname -s)" == "Darwin" ]] || fail "Token Pulse only runs on macOS."
    local version
    version="$(sw_vers -productVersion)"
    [[ "${version%%.*}" -ge "$MIN_MACOS" ]] || fail "macOS $MIN_MACOS or later is required (this Mac runs $version)."
    [[ -w "$APP_DIR" ]] || fail "cannot write to $APP_DIR. Use an administrator account."

    WORK="$(mktemp -d)"
    trap cleanup EXIT

    echo "==> Downloading Token Pulse..."
    curl -fsSL "$BASE_URL/TokenPulse.dmg" -o "$WORK/TokenPulse.dmg" || fail "could not download the DMG."
    curl -fsSL "$BASE_URL/TokenPulse.dmg.sha256" -o "$WORK/TokenPulse.dmg.sha256" || fail "could not download the checksum."
    (cd "$WORK" && shasum -a 256 -c TokenPulse.dmg.sha256 >/dev/null 2>&1) || fail "the DMG checksum does not match."

    mkdir "$WORK/mnt"
    hdiutil attach "$WORK/TokenPulse.dmg" -nobrowse -readonly -quiet -mountpoint "$WORK/mnt" || fail "could not open the DMG."

    echo "==> Installing to $APP..."
    local staged="$APP_DIR/.Token Pulse.app.new"
    rm -rf "$staged"
    ditto "$WORK/mnt/Token Pulse.app" "$staged"
    codesign --verify --deep --strict "$staged" || { rm -rf "$staged"; fail "the app signature is invalid."; }
    quit_running_copies
    rm -rf "$APP"
    mv "$staged" "$APP"

    echo "==> Installing tokenpulse-cli to $BIN_DIR..."
    mkdir -p "$BIN_DIR"
    install -m 755 "$APP/Contents/MacOS/tokenpulse-cli" "$BIN_DIR/tokenpulse-cli"

    if [[ -z "${TOKENPULSE_NO_OPEN:-}" ]]; then
        open "$APP" --args --open
    fi

    echo "Done! Token Pulse $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist") is installed."
    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) echo "To use tokenpulse-cli, add $BIN_DIR to your PATH." ;;
    esac
}

main "$@"
