#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen not found. Install it with: brew install xcodegen"
  exit 1
fi

xcodegen generate
echo "Generated RouteBarPro.xcodeproj"
echo "Next: open RouteBarPro.xcodeproj (set the Team / signing for both targets), or run bash scripts/build.sh"
