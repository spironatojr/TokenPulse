#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION_FILE="$ROOT_DIR/VERSION"
SWIFT_VERSION_FILE="$ROOT_DIR/Sources/TokenPulseCore/Version.swift"
INFO_PLIST="$ROOT_DIR/Resources/Info.plist"

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <major|minor|patch|X.Y.Z>"
    echo "Current version: $(cat "$VERSION_FILE")"
    exit 1
fi

CURRENT="$(tr -d '[:space:]' < "$VERSION_FILE")"
IFS='.' read -r MAJOR MINOR PATCH <<< "$CURRENT"

case "$1" in
    major)
        NEXT="$((MAJOR + 1)).0.0"
        ;;
    minor)
        NEXT="${MAJOR}.$((MINOR + 1)).0"
        ;;
    patch)
        NEXT="${MAJOR}.${MINOR}.$((PATCH + 1))"
        ;;
    *)
        if [[ ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            echo "Error: Version must follow SemVer (X.Y.Z), got '$1'" >&2
            exit 1
        fi
        NEXT="$1"
        ;;
esac

IFS='.' read -r N_MAJOR N_MINOR N_PATCH <<< "$NEXT"
BUILD_NUM="$((N_MAJOR * 10000 + N_MINOR * 100 + N_PATCH))"

printf '%s\n' "$NEXT" > "$VERSION_FILE"

cat > "$SWIFT_VERSION_FILE" <<EOF
import Foundation

public enum TokenPulseVersion {
    public static let current = "$NEXT"
    public static let buildNumber = "$BUILD_NUM"
}
EOF

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEXT" "$INFO_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUM" "$INFO_PLIST"

echo "Version bumped: $CURRENT -> $NEXT (build $BUILD_NUM)"
echo "Next steps:"
echo "  1. Update CHANGELOG.md for [$NEXT]"
echo "  2. ./Scripts/build_app.sh"
echo "  3. git add VERSION Sources/TokenPulseCore/Version.swift Resources/Info.plist CHANGELOG.md"
echo "  4. git commit -m \"chore(release): v$NEXT\" && git tag -a \"v$NEXT\" -m \"TokenPulse v$NEXT\""
echo "  5. git push origin main --tags"
