#!/usr/bin/env bash
# Packages RouteBar Pro on a macOS runner.
#
# If all signing/notarization secrets are present, produces a Developer ID signed
# and notarized DMG at dist/RouteBarPro-<version>.dmg.
# Otherwise falls back to the unsigned compile-verification zip.
#
# Required env for signed packaging:
#   APPLE_TEAM_ID
#   MACOS_CERT_P12_BASE64        base64 of a Developer ID Application .p12
#   MACOS_CERT_PASSWORD          password for that .p12
#   APPSTORE_CONNECT_API_KEY_ID
#   APPSTORE_CONNECT_API_KEY_ISSUER_ID
#   APPSTORE_CONNECT_API_KEY_P8_BASE64   base64 of AuthKey_<id>.p8
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# shellcheck source=scripts/ci-common.sh
source "$ROOT/scripts/ci-common.sh"

signing_ready=1
for variable in \
  APPLE_TEAM_ID \
  MACOS_CERT_P12_BASE64 \
  MACOS_CERT_PASSWORD \
  APPSTORE_CONNECT_API_KEY_ID \
  APPSTORE_CONNECT_API_KEY_ISSUER_ID \
  APPSTORE_CONNECT_API_KEY_P8_BASE64; do
  if [[ -z "${!variable:-}" ]]; then
    signing_ready=0
    echo "Signing secret missing or empty: $variable"
  fi
done

if [[ "$signing_ready" -ne 1 ]]; then
  echo "==> Signing secrets are not fully configured."
  echo "==> Falling back to unsigned compile-verification artifact."
  bash "$ROOT/scripts/ci-unsigned-build.sh"
  exit 0
fi

ensure_xcodegen
VERSION="$(resolve_version)"
export VERSION
DERIVED="${DERIVED_DATA_PATH:-$ROOT/build}"
RUNNER_TEMP="${RUNNER_TEMP:-$DERIVED/runner-temp}"
mkdir -p "$DERIVED" "$RUNNER_TEMP" "$ROOT/dist" "$DERIVED/logs"

API_KEY_PATH="$RUNNER_TEMP/AuthKey_${APPSTORE_CONNECT_API_KEY_ID}.p8"
CERT_PATH="$RUNNER_TEMP/developer-id-application.p12"
KEYCHAIN_PATH="$RUNNER_TEMP/routebarpro-signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -base64 24)"
trap 'security delete-keychain "$KEYCHAIN_PATH" >/dev/null 2>&1 || true' EXIT

echo "==> Preparing signing keychain and credentials"
printf '%s' "$APPSTORE_CONNECT_API_KEY_P8_BASE64" | base64 -D > "$API_KEY_PATH"
chmod 600 "$API_KEY_PATH"
printf '%s' "$MACOS_CERT_P12_BASE64" | base64 -D > "$CERT_PATH"

security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
security import "$CERT_PATH" -k "$KEYCHAIN_PATH" -P "$MACOS_CERT_PASSWORD" -A
security list-keychain -d user -s "$KEYCHAIN_PATH"
security default-keychain -s "$KEYCHAIN_PATH"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" >/dev/null 2>&1 || true
echo "==> Available signing identities:"
security find-identity -v -p codesigning "$KEYCHAIN_PATH" || true

echo "==> xcodegen generate"
xcodegen generate

ARCHIVE_PATH="$DERIVED/RouteBarPro.xcarchive"
EXPORT_PATH="$DERIVED/export"
EXPORT_OPTIONS="$DERIVED/ExportOptions.plist"
rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH" "$EXPORT_OPTIONS"

echo "==> xcodebuild archive (automatic signing via App Store Connect API key)"
xcodebuild archive \
  -project RouteBarPro.xcodeproj \
  -scheme RouteBarPro \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$DERIVED" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$API_KEY_PATH" \
  -authenticationKeyID "$APPSTORE_CONNECT_API_KEY_ID" \
  -authenticationKeyIssuerID "$APPSTORE_CONNECT_API_KEY_ISSUER_ID" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  CODE_SIGN_STYLE=Automatic 2>&1 | tee "$DERIVED/logs/xcodebuild-archive.log"

cat > "$EXPORT_OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>developer-id</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${APPLE_TEAM_ID}</string>
	<key>stripSwiftSymbols</key>
	<true/>
</dict>
</plist>
EOF

echo "==> xcodebuild -exportArchive (Developer ID)"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -exportPath "$EXPORT_PATH" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$API_KEY_PATH" \
  -authenticationKeyID "$APPSTORE_CONNECT_API_KEY_ID" \
  -authenticationKeyIssuerID "$APPSTORE_CONNECT_API_KEY_ISSUER_ID" 2>&1 | tee "$DERIVED/logs/xcodebuild-export.log"

APP_PATH="$EXPORT_PATH/RouteBar Pro.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Exported app not found at: $APP_PATH" >&2
  exit 1
fi

echo "==> Verifying code signature"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign -d --entitlements :- "$APP_PATH" 2>&1 | tee "$DERIVED/logs/app-entitlements.xml" || true
if [[ -d "$APP_PATH/Contents/Library/SystemExtensions" ]]; then
  echo "Embedded system extensions:"
  ls -la "$APP_PATH/Contents/Library/SystemExtensions"
else
  echo "WARNING: Contents/Library/SystemExtensions not found in exported app" >&2
fi

echo "==> Notarizing app (zipped) so the ticket can be stapled to the app"
APP_ZIP="$DERIVED/RouteBarPro-app.zip"
rm -f "$APP_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$APP_ZIP"
xcrun notarytool submit "$APP_ZIP" \
  --key "$API_KEY_PATH" \
  --key-id "$APPSTORE_CONNECT_API_KEY_ID" \
  --issuer "$APPSTORE_CONNECT_API_KEY_ISSUER_ID" \
  --wait 2>&1 | tee "$DERIVED/logs/notarytool-app.log"
xcrun stapler staple "$APP_PATH"
xcrun stapler validate "$APP_PATH"

echo "==> Creating DMG"
STAGING="$DERIVED/dmg-root"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto "$APP_PATH" "$STAGING/RouteBar Pro.app"
ln -s /Applications "$STAGING/Applications"
DMG_PATH="$ROOT/dist/RouteBarPro-${VERSION}.dmg"
rm -f "$DMG_PATH"
hdiutil create \
  -volname "RouteBar Pro" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH" 2>&1 | tee "$DERIVED/logs/hdiutil.log"

echo "==> Notarizing DMG with notarytool"
xcrun notarytool submit "$DMG_PATH" \
  --key "$API_KEY_PATH" \
  --key-id "$APPSTORE_CONNECT_API_KEY_ID" \
  --issuer "$APPSTORE_CONNECT_API_KEY_ISSUER_ID" \
  --wait 2>&1 | tee "$DERIVED/logs/notarytool-dmg.log"

echo "==> Stapling notarization ticket to DMG"
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "==> Done: $DMG_PATH"
