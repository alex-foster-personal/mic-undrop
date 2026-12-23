#!/bin/bash
# test_mic_undrop.sh -- the pure rules plus the live CLI contract. ~5s. Changes nothing.
# Run: bash tests/test_mic_undrop.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$HERE/.build/release/MicUndrop"
[[ -x "$BIN" ]] || { echo "[ERROR] build it first: ./build.sh" >&2; exit 2; }
fails=0
check () { if [[ "$2" == "1" ]]; then echo "[PASS] $1"; else echo "[FAIL] $1"; fails=$((fails+1)); fi; }

"$BIN" --selftest || fails=$((fails+1))
echo

# T-live-1: --report is valid JSON carrying every field the panel needs.
report="$("$BIN" --report)"; rc=$?
check "--report exits 0 (clean), 1 (input taken) or 3 (degraded), never 2" "$([[ $rc -eq 0 || $rc -eq 1 || $rc -eq 3 ]] && echo 1 || echo 0)"
check "--report is valid JSON with the fields the panel draws from" \
  "$(echo "$report" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(1 if {"input","output","alerting","reason","switch_targets","findings"} <= set(d) else 0)' 2>/dev/null || echo 0)"

# T-live-2: the exit code agrees with the verdict in the body. A doctor whose exit code
# and output can disagree is worse than no doctor.
check "the exit code agrees with the alerting field in the body" \
  "$(echo "$report" | python3 -c "import json,sys;print(1 if json.load(sys.stdin)['alerting']==($rc==1) else 0)" 2>/dev/null || echo 0)"

# T-live-3: the built-in mic leads --devices, which is the panel's button order.
devices="$("$BIN" --devices)"
if grep -q '^\[built-in\]' <<< "$devices"; then
  check "--devices lists the built-in device first" "$(head -1 <<< "$devices" | grep -qc '^\[built-in\]' && echo 1 || echo 0)"
else
  echo "[SKIP] --devices order: this Mac has no built-in microphone"
fi

# T-live-4: a switch to a device that does not exist must fail loudly and change nothing.
before="$(echo "$report" | python3 -c 'import json,sys;print(json.load(sys.stdin)["input"]["uid"])')"
"$BIN" --switch "definitely-not-a-device-4f2a" >/dev/null 2>&1
check "--switch to an unknown device exits non-zero" "$([[ $? -ne 0 ]] && echo 1 || echo 0)"
after="$("$BIN" --report | python3 -c 'import json,sys;print(json.load(sys.stdin)["input"]["uid"])')"
check "a failed --switch left the input device alone" "$([[ "$before" == "$after" ]] && echo 1 || echo 0)"

# T-live-6: --doctor keeps the report contract. Dry run: a test must never move your microphone.
"$BIN" --doctor --dry-run >/dev/null 2>&1; drc=$?
check "--doctor --dry-run exits 0, 1 or 3" "$([[ $drc -eq 0 || $drc -eq 1 || $drc -eq 3 ]] && echo 1 || echo 0)"

# T-live-7: the README picture's drawing option writes the panel and both symbols, with nothing on screen.
drawn="$(mktemp -d)"
"$BIN" --render-preview "$drawn" >/dev/null 2>&1; prc=$?
check "--render-preview draws the panel and both menu bar symbols" \
  "$([[ $prc -eq 0 && $(wc -c < "$drawn/panel-bright.png") -gt 20000 && -s "$drawn/panel-dim.png" && -s "$drawn/mic-fine.png" && -s "$drawn/mic-taken.png" ]] && echo 1 || echo 0)"
rm -rf "$drawn"

# T-live-5: unknown flags are an error, never a silent fall-through into the watcher.
"$BIN" --nonsense >/dev/null 2>&1
check "an unknown flag exits non-zero instead of starting the watcher" "$([[ $? -ne 0 ]] && echo 1 || echo 0)"

echo
if [[ $fails -eq 0 ]]; then echo "[OK] all checks passed"; else echo "[FAIL] $fails failed"; fi
exit $((fails == 0 ? 0 : 1))
