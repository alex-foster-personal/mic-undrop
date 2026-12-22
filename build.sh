#!/bin/bash
# build.sh -- release-build Mic Undrop and assemble "build/Mic Undrop.app".
# Launch: open "build/Mic Undrop.app"   Headless: "build/Mic Undrop.app/Contents/MacOS/MicUndrop" --report
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HERE/build/Mic Undrop.app"
EXE="MicUndrop"
VERSION="${APP_VERSION:-0.0.0-dev}"   # set APP_VERSION and APP_BUILD to stamp a release
BUILD="${APP_BUILD:-0}"
cd "$HERE"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
[[ -x "$BIN_DIR/$EXE" ]] || { echo "[ERROR] build produced no $BIN_DIR/$EXE" >&2; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents"
cp "$BIN_DIR/$EXE" "$APP/Contents/MacOS/$EXE"
# The agent plist the app registers itself with SMAppService (LoginItem.swift, AgentService.swift)
cp "$HERE"/LaunchAgents/*.plist "$APP/Contents/Library/LaunchAgents/"
[[ -f "$HERE/Resources/AppIcon.icns" ]] && cp "$HERE/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Mic Undrop</string>
  <key>CFBundleDisplayName</key><string>Mic Undrop</string>
  <key>CFBundleIdentifier</key><string>io.github.alex-foster-personal.mic-undrop</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "[WARN] ad-hoc signing failed; the app will still run locally"
echo "[OK] built $APP"
