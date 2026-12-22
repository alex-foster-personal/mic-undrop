#!/bin/bash
# install.sh -- build Mic Undrop, ad-hoc sign it, copy it to /Applications and register its
# bundled launchd agent through the app's own --ensure-agents.
#
#   ./install.sh              install or update
#   ./install.sh --uninstall  unregister the agent and remove the app
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="Mic Undrop.app"
DEST="/Applications/$NAME"
BIN="$DEST/Contents/MacOS/MicUndrop"
LABEL="io.github.alex-foster-personal.mic-undrop"
die() { echo "[ERROR] $*" >&2; exit 1; }

case "${1:-}" in
  ""|--uninstall) ;;
  *) die "usage: $0 [--uninstall]" ;;
esac

# Unregister the installed copy and wait until nothing of it is running. An ad-hoc signature
# changes with every build, so the old registration is dropped before the bundle is replaced.
stop_installed() {
  if [[ -x "$BIN" ]]; then "$BIN" --remove-agents || die "could not unregister the installed agent"; fi
  launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
  # bootout returns before launchd has finished tearing a KeepAlive job down
  local i
  for i in {1..50}; do launchctl print "gui/$UID/$LABEL" >/dev/null 2>&1 || break; sleep 0.1; done
  ! launchctl print "gui/$UID/$LABEL" >/dev/null 2>&1 || die "$LABEL is still loaded 5s after bootout"
  pkill -f "^$DEST/Contents/MacOS/" 2>/dev/null || true
}

if [[ "${1:-}" == "--uninstall" ]]; then
  stop_installed
  rm -rf "$DEST"
  echo "[OK] Mic Undrop removed"
  exit 0
fi

"$HERE/build.sh"
APP="$HERE/build/$NAME"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP" || die "the built app has no valid signature"
"$APP/Contents/MacOS/MicUndrop" --selftest >/dev/null || die "the built app fails its selftest; nothing installed"
stop_installed
rm -rf "$DEST"
ditto "$APP" "$DEST"
"$BIN" --ensure-agents || die "the watcher agent did not come up"
echo "[OK] installed $DEST"
