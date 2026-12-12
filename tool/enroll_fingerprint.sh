#!/usr/bin/env bash
# Best-effort fingerprint enrolment on the API 23 emulator.
#
# The emulator's virtual sensor only reports a touch once a finger has really
# been enrolled through the system UI, so this script sets a device PIN and then
# drives the Settings enrolment screens. It never fails the build: when the
# device cannot be prepared the probe reports the check as unverified.
set -uo pipefail

log() { printf 'FINGERPRINT %s\n' "$*"; }

if ! adb shell pm list features 2>/dev/null | grep -q 'fingerprint'; then
  log "UNVERIFIED emulator image reports no fingerprint feature"
  exit 0
fi

adb shell locksettings set-pin 1234 >/dev/null 2>&1 || {
  log "UNVERIFIED locksettings is unavailable on this image"
  exit 0
}
log "device PIN set for enrolment"

open_settings() {
  adb shell am start -a android.settings.SECURITY_SETTINGS >/dev/null 2>&1
  sleep 3
}

# Finds a node by text and taps its centre. Fails silently when absent.
tap_text() {
  local wanted="$1"
  adb shell uiautomator dump /sdcard/window.xml >/dev/null 2>&1 || return 1
  local coords
  coords=$(adb shell cat /sdcard/window.xml 2>/dev/null | python3 - "$wanted" <<'PY'
import re, sys
wanted = sys.argv[1]
xml = sys.stdin.read()
for node in re.finditer(r'<node[^>]*>', xml):
    tag = node.group(0)
    text = re.search(r'text="([^"]*)"', tag)
    if not text or text.group(1).strip() != wanted:
        continue
    bounds = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
    if not bounds:
        continue
    x1, y1, x2, y2 = map(int, bounds.groups())
    print((x1 + x2) // 2, (y1 + y2) // 2)
    break
PY
)
  [ -n "$coords" ] || return 1
  # shellcheck disable=SC2086
  adb shell input tap $coords
  sleep 2
  return 0
}

enrolled() {
  adb shell dumpsys fingerprint 2>/dev/null | grep -Eqi 'Enrolled: *true|numEnrolled *= *[1-9]'
}

open_settings
for label in "Fingerprint" "البصمة" "Add fingerprint" "إضافة بصمة"; do
  tap_text "$label" || true
  if enrolled; then break; fi
done

for attempt in $(seq 1 40); do
  adb -e emu finger touch 1 >/dev/null 2>&1 || adb emu finger touch 1 >/dev/null 2>&1 || true
  sleep 1
  if enrolled; then
    log "ENROLLED after ${attempt} touches"
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1 || true
    adb shell am force-stop com.android.settings >/dev/null 2>&1 || true
    exit 0
  fi
done

log "UNVERIFIED enrolment did not complete on this image"
adb shell am force-stop com.android.settings >/dev/null 2>&1 || true
exit 0
