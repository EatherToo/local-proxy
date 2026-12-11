#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:$PATH"

DIST="$ROOT/dist"
APP="$DIST/LocalProxy.app"
STAGING="$DIST/LocalProxy.app.staging"
SWIFT_PKG="$ROOT/apps/macos/LocalProxy"

# Overwriting MacOS/* while a process still maps the old inode causes
# EXC_BAD_ACCESS / CODESIGNING Invalid Page on the next fault (e.g. reopen window).
echo "==> Stopping any running LocalProxy instances"
pkill -x LocalProxy 2>/dev/null || true
pkill -x localproxyd 2>/dev/null || true
pkill -x localproxy-recovery 2>/dev/null || true
# Wait until mappings are gone so we can replace the bundle safely.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if ! pgrep -x LocalProxy >/dev/null 2>&1 \
    && ! pgrep -x localproxyd >/dev/null 2>&1 \
    && ! pgrep -x localproxy-recovery >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done
pkill -9 -x LocalProxy 2>/dev/null || true
pkill -9 -x localproxyd 2>/dev/null || true
pkill -9 -x localproxy-recovery 2>/dev/null || true
sleep 0.2

rm -rf "$STAGING"
CONTENTS="$STAGING/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
mkdir -p "$MACOS" "$RESOURCES"

echo "==> Building Go kernel (darwin/$(uname -m))"
cd "$ROOT"
GOOS=darwin go build -ldflags="-s -w" -o "$MACOS/localproxyd" ./cmd/localproxyd
GOOS=darwin go build -ldflags="-s -w" -o "$MACOS/localproxy-recovery" ./cmd/localproxy-recovery
chmod +x "$MACOS/localproxyd" "$MACOS/localproxy-recovery"

echo "==> Building Swift UI (release)"
cd "$SWIFT_PKG"
swift build -c release --product LocalProxy
BIN="$(swift build -c release --show-bin-path)/LocalProxy"
if [[ ! -x "$BIN" ]]; then
  echo "Swift binary not found at $BIN" >&2
  exit 1
fi
# Resolve SwiftPM arch symlink to a real Mach-O before packaging.
if [[ -L "$BIN" ]]; then
  REAL="$(readlink "$BIN")"
  if [[ "$REAL" != /* ]]; then
    REAL="$(dirname "$BIN")/$REAL"
  fi
  BIN="$REAL"
fi
cp -f "$BIN" "$MACOS/LocalProxy"
chmod +x "$MACOS/LocalProxy"

if [[ -d "$SWIFT_PKG/Resources" ]]; then
  cp -R "$SWIFT_PKG/Resources/." "$RESOURCES/" 2>/dev/null || true
fi
# Ensure shared language packs are present even if SPM resource layout differs.
mkdir -p "$RESOURCES/i18n"
if [[ -d "$ROOT/i18n" ]]; then
  cp -f "$ROOT/i18n/"*.json "$RESOURCES/i18n/" 2>/dev/null || true
fi
# Optional SPM resource bundle copy under Resources only (never at .app root — breaks codesign seal).
# Runtime must NOT use Bundle.module; I18nCatalog loads from Contents/Resources/i18n.
SWIFT_BIN_DIR="$(cd "$SWIFT_PKG" && swift build -c release --show-bin-path)"
SPM_BUNDLE="$SWIFT_BIN_DIR/LocalProxy_LocalProxyKit.bundle"
if [[ -d "$SPM_BUNDLE" ]]; then
  rm -rf "$RESOURCES/LocalProxy_LocalProxyKit.bundle"
  cp -R "$SPM_BUNDLE" "$RESOURCES/LocalProxy_LocalProxyKit.bundle"
fi

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>LocalProxy</string>
  <key>CFBundleIdentifier</key>
  <string>com.localproxy.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Flash Proxy</string>
  <key>CFBundleDisplayName</key>
  <string>Flash Proxy</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
</dict>
</plist>
PLIST

printf 'APPL????' > "$CONTENTS/PkgInfo"

echo "==> Ad-hoc codesign (staging)"
codesign --force --deep --sign - "$STAGING"
codesign --verify --deep --strict "$STAGING"

echo "==> Atomic replace bundle"
rm -rf "$APP"
mv "$STAGING" "$APP"

echo "==> Verifying final bundle"
codesign --verify --deep --strict "$APP"
ls -la "$APP/Contents/MacOS"
file "$APP/Contents/MacOS/LocalProxy" "$APP/Contents/MacOS/localproxyd" "$APP/Contents/MacOS/localproxy-recovery"

echo
echo "Packed: $APP"
echo "Open with: open \"$APP\""
