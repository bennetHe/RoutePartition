#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate

EXTRA_ARGS=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  EXTRA_ARGS+=("DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}")
fi

xcodebuild \
  -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath build \
  "${EXTRA_ARGS[@]}" \
  build

echo "Built: $(pwd)/build/Build/Products/Debug/RouteBar Pro.app"
echo "Copy the app to /Applications before starting the system extension for the first time."
