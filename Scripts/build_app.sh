#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Token Pulse.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

SWIFT_BIN="${SWIFT_BIN:-swift}"
EXTRA_SWIFT_FLAGS=()
if [[ -n "${TP_CACHE_DIR:-}" ]]; then
    mkdir -p "$TP_CACHE_DIR/clang" "$TP_CACHE_DIR/tmp" "$TP_CACHE_DIR/swiftpm"
    export CLANG_MODULE_CACHE_PATH="$TP_CACHE_DIR/clang"
    export SWIFT_MODULE_CACHE_PATH="$TP_CACHE_DIR/clang"
    export TMPDIR="$TP_CACHE_DIR/tmp"
    EXTRA_SWIFT_FLAGS+=(--disable-sandbox --cache-path "$TP_CACHE_DIR/swiftpm" -Xswiftc -module-cache-path -Xswiftc "$TP_CACHE_DIR/clang")
fi

# The Command Line Tools with SDK 27+ do not ship the SwiftUIMacros plugin (only full
# Xcode does). Without Xcode, use the macOS 26 SDK when it is installed.
CLT_DIR="/Library/Developer/CommandLineTools"
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == "$CLT_DIR" && -d "$CLT_DIR/SDKs/MacOSX26.sdk" ]]; then
    export SDKROOT="$CLT_DIR/SDKs/MacOSX26.sdk"
fi

# Universal by default. For a faster local build: ARCHS=arm64 ./Scripts/build_app.sh
read -r -a ARCH_LIST <<< "${ARCHS:-arm64 x86_64}"

swift_build() {
    local arch="$1"
    shift
    "$SWIFT_BIN" build -c release --triple "$arch-apple-macosx14.0" \
        --scratch-path "$ROOT_DIR/.build/$arch" \
        ${EXTRA_SWIFT_FLAGS[@]+"${EXTRA_SWIFT_FLAGS[@]}"} "$@"
}

echo "==> Building Token Pulse (release: ${ARCH_LIST[*]})..."
cd "$ROOT_DIR"
APP_BINS=()
CLI_BINS=()
for arch in "${ARCH_LIST[@]}"; do
    swift_build "$arch"
    BIN_DIR="$(swift_build "$arch" --show-bin-path)"
    APP_BINS+=("$BIN_DIR/TokenPulse")
    CLI_BINS+=("$BIN_DIR/tokenpulse-cli")
done

echo "==> Generating AppIcon.icns..."
rm -rf "$DIST_DIR/AppIcon.iconset" "$DIST_DIR/TokenPulse.app" "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"

if [[ -n "${TP_CACHE_DIR:-}" ]]; then
    "$SWIFT_BIN" -module-cache-path "$TP_CACHE_DIR/clang" "$ROOT_DIR/Scripts/generate_icon.swift" "$RES_DIR/AppIcon.icns" "$DIST_DIR/AppIcon-512.png"
else
    "$SWIFT_BIN" "$ROOT_DIR/Scripts/generate_icon.swift" "$RES_DIR/AppIcon.icns" "$DIST_DIR/AppIcon-512.png"
fi

echo "==> Assembling Token Pulse.app bundle..."
VERSION_STR="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
IFS='.' read -r V_MAJ V_MIN V_PAT <<< "$VERSION_STR"
BUILD_NUM="$((V_MAJ * 10000 + V_MIN * 100 + V_PAT))"

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT_DIR/LICENSE" "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$RES_DIR/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION_STR" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUM" "$CONTENTS/Info.plist"
lipo -create "${APP_BINS[@]}" -output "$MACOS_DIR/TokenPulse"
lipo -create "${CLI_BINS[@]}" -output "$MACOS_DIR/tokenpulse-cli"
cp "$MACOS_DIR/tokenpulse-cli" "$DIST_DIR/tokenpulse-cli"

chmod +x "$MACOS_DIR/TokenPulse" "$MACOS_DIR/tokenpulse-cli" "$DIST_DIR/tokenpulse-cli"

echo "==> Code signing bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Done! App bundle ready at: $APP_BUNDLE"
