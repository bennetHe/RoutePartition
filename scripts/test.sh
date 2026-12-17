#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate

EXTRA_ARGS=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  EXTRA_ARGS+=("DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}")
fi

xcodebuild test \
  -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  "${EXTRA_ARGS[@]}"
