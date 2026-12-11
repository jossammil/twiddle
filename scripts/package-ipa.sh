#!/bin/bash
# Builds an unsigned Release Twiddle.ipa for sideloading (LiveContainer, SideStore, AltStore).
# Usage: scripts/package-ipa.sh [output-dir]
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-dist}"
DERIVED="build/device"

command -v xcodegen >/dev/null || { echo "xcodegen is required (brew install xcodegen)"; exit 1; }
xcodegen generate --quiet

xcodebuild \
  -project Twiddle.xcodeproj \
  -scheme Twiddle \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build | (command -v xcbeautify >/dev/null && xcbeautify || cat)

APP="$DERIVED/Build/Products/Release-iphoneos/Twiddle.app"
[ -d "$APP" ] || { echo "Build output not found at $APP"; exit 1; }

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/Payload" "$OUT"
cp -R "$APP" "$STAGE/Payload/"
rm -f "$OUT/Twiddle.ipa"
(cd "$STAGE" && zip -qry "$OLDPWD/$OUT/Twiddle.ipa" Payload)
rm -rf "$STAGE"

echo "Built $OUT/Twiddle.ipa ($(du -h "$OUT/Twiddle.ipa" | cut -f1))"
