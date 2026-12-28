#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
open "$ROOT_DIR/dist/Token Pulse.app" --args --open
