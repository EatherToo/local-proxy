#!/usr/bin/env bash
# Build (optional) LocalProxy.app then pack a drag-install DMG.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/LocalProxy.app"
STAGE="$DIST/dmg-stage"
VOL_NAME="Flash Proxy"
DMG_NAME="FlashProxy-0.1.0-macos"
DMG_RW="$DIST/${DMG_NAME}.rw.dmg"
DMG_OUT="$DIST/${DMG_NAME}.dmg"

BUILD_APP=1
if [[ "${1:-}" == "--skip-build" ]]; then
  BUILD_APP=0
fi

if [[ "$BUILD_APP" -eq 1 ]] || [[ ! -d "$APP" ]]; then
  bash "$ROOT/scripts/package-macos.sh"
fi

if [[ ! -d "$APP/Contents/MacOS/LocalProxy" ]] && [[ ! -x "$APP/Contents/MacOS/LocalProxy" ]]; then
  echo "Missing app binary: $APP/Contents/MacOS/LocalProxy" >&2
  exit 1
fi

echo "==> Staging DMG contents"
rm -rf "$STAGE" "$DMG_RW" "$DMG_OUT"
mkdir -p "$STAGE"
# Copy preserves codesign; avoid mutating the source app.
ditto "$APP" "$STAGE/Flash Proxy.app"
ln -s /Applications "$STAGE/Applications"

echo "==> Creating compressed DMG"
# UDZO = zlib-compressed read-only image suitable for sharing.
hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_OUT"

rm -rf "$STAGE"
codesign --verify --deep --strict "$APP" >/dev/null

SIZE="$(du -h "$DMG_OUT" | awk '{print $1}')"
SHASUM="$(shasum -a 256 "$DMG_OUT" | awk '{print $1}')"

echo
echo "DMG: $DMG_OUT"
echo "Size: $SIZE"
echo "SHA-256: $SHASUM"
echo
echo "Note: still ad-hoc signed. Recipients may need:"
echo "  xattr -dr com.apple.quarantine \"/Applications/Flash Proxy.app\""
echo "  then right-click → Open"
