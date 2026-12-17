#!/usr/bin/env bash
# Builds an unsigned Release app for compile verification and uploads a zip.
# This artifact is NOT a runnable system-extension package: macOS will not load
# unsigned/uncertified Network Extension system extensions.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/ci-common.sh
source "$ROOT/scripts/ci-common.sh"

ensure_xcodegen
VERSION="$(resolve_version)"
DERIVED="${DERIVED_DATA_PATH:-$ROOT/build}"
mkdir -p "$DERIVED" "$ROOT/dist"

echo "==> xcodegen generate"
xcodegen generate

echo "==> Unsigned Release build (CODE_SIGNING_ALLOWED=NO)"
set -o pipefail
xcodebuild \
  -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build 2>&1 | tee "$DERIVED/xcodebuild-unsigned.log"

APP_PATH="$DERIVED/Build/Products/Release/RouteBar Pro.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Build succeeded but app was not found at: $APP_PATH" >&2
  exit 1
fi

ZIP_PATH="$ROOT/dist/RouteBarPro-${VERSION}-unsigned.zip"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"
echo "==> Created $ZIP_PATH"
echo "NOTE: unsigned zip is for compile verification only; it cannot load the system extension."
