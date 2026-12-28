#!/usr/bin/env bash
# Builds dist/TokenPulse.dmg from dist/Token Pulse.app (run build_app.sh first).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Token Pulse.app"
DMG="$DIST_DIR/TokenPulse.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Token Pulse.app not found. Run ./Scripts/build_app.sh first." >&2
    exit 1
fi

ARCHS_FOUND="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/TokenPulse")"
if [[ "$ARCHS_FOUND" != *arm64* || "$ARCHS_FOUND" != *x86_64* ]]; then
    echo "The app is not universal (found: $ARCHS_FOUND). Run ./Scripts/build_app.sh without ARCHS." >&2
    exit 1
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP_BUNDLE" "$STAGING/Token Pulse.app"
ln -s /Applications "$STAGING/Applications"

echo "==> Creating TokenPulse.dmg..."
hdiutil create -volname "Token Pulse" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG"
hdiutil verify "$DMG"
(cd "$DIST_DIR" && shasum -a 256 TokenPulse.dmg > TokenPulse.dmg.sha256)

echo "==> Done: $DMG"
