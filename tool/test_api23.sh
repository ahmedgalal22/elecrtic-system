#!/usr/bin/env bash
set -euo pipefail
api="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
printf 'Actual emulator API: %s\n' "$api"
test "$api" = 23
mkdir -p build/api23-evidence
bash tool/android_pdf_receiver/install.sh
# Maven Central sometimes answers 429 while Gradle resolves the Kotlin plugin;
# that is a transient network failure, so the build is retried before failing.
for attempt in 1 2 3; do
  if flutter build apk --dart-define=PDF_DEVICE_INTERACTION=true --debug --no-pub --target-platform android-x64 --target tool/api23_probe.dart; then
    break
  fi
  printf 'APK build attempt %s failed; retrying in 30s\n' "$attempt"
  sleep 30
  if [ "$attempt" = 3 ]; then
    printf 'APK build failed three times\n'
    exit 1
  fi
done
apk=build/app/outputs/flutter-apk/app-debug.apk
bash tool/check_apk_sdk.sh "$apk"
adb install -r "$apk"
package_path="$(adb shell pm path com.ahmedgalal.electrician | tr -d '\r')"
grep -q '^package:' <<< "$package_path"

logs() { adb logcat -d -v brief flutter:I AndroidRuntime:E '*:S' > "$1"; }

wait_for_done() {
  local file="$1"
  for ((i = 0; i < 150; i++)); do
    logs "$file"
    if grep -q 'API23_PROBE DONE' "$file"; then return 0; fi
    sleep 2
  done
  return 1
}

adb logcat -c
launch="$(adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity | tr -d '\r')"
printf '%s\n' "$launch"
grep -Eq '^Status:[[:space:]]+ok' <<< "$launch"

# Feed the emulator's virtual sensor in case a biometric prompt appears.
(
  for ((i = 0; i < 420; i++)); do
    adb -e emu finger touch 1 >/dev/null 2>&1 || adb emu finger touch 1 >/dev/null 2>&1 || true
    sleep 2
  done
) >/dev/null 2>&1 &
finger_loop=$!

# The host driver only steers the system dialogs; the probe's own assertions are
# what fail the build, so a dialog that does not land is recorded, not fatal.
python3 tool/drive_pdf_roundtrip.py || printf 'PDF dialog driver did not finish\n'

if ! wait_for_done build/api23-evidence/device.log; then
  cat build/api23-evidence/device.log
  kill "$finger_loop" 2>/dev/null || true
  exit 1
fi
cat build/api23-evidence/device.log
grep -F 'API23_PROBE DONE' build/api23-evidence/device.log
grep -q 'fail=0' build/api23-evidence/device.log
grep -q 'API23_PROBE PIN_CONFIGURED' build/api23-evidence/device.log
adb exec-out screencap -p > build/api23-evidence/arabic-shell.png
test -s build/api23-evidence/arabic-shell.png

# A real process restart must land on the lock screen, not on the data.
adb shell am force-stop com.ahmedgalal.electrician
adb logcat -c
launch2="$(adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity | tr -d '\r')"
printf '%s\n' "$launch2"
grep -Eq '^Status:[[:space:]]+ok' <<< "$launch2"
for ((i = 0; i < 90; i++)); do
  logs build/api23-evidence/device2.log
  if grep -q 'LOCK_SCREEN_SHOWN' build/api23-evidence/device2.log; then break; fi
  sleep 1
done
grep -q 'LOCK_SCREEN_SHOWN' build/api23-evidence/device2.log
adb exec-out screencap -p > build/api23-evidence/lock-secure.png
test -s build/api23-evidence/lock-secure.png
python3 tool/png_luma.py build/api23-evidence/lock-secure.png --max 20
if ! wait_for_done build/api23-evidence/device2.log; then
  cat build/api23-evidence/device2.log
  kill "$finger_loop" 2>/dev/null || true
  exit 1
fi
cat build/api23-evidence/device2.log
grep -q 'API23_PROBE DONE' build/api23-evidence/device2.log
grep -q 'fail=0' build/api23-evidence/device2.log
grep -q 'the stored PIN unlocks the app after a restart' build/api23-evidence/device2.log
# Optional: a device credential plus a real enrolled finger. This runs last
# because setting a device PIN can put the emulator behind its keyguard, and it
# must not affect the evidence above. It never fails the build: the probe states
# the biometric result honestly, including "unverified" when nothing enrolled.
bash tool/enroll_fingerprint.sh || true
adb shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
adb shell input text 1234 >/dev/null 2>&1 || true
adb shell input keyevent 66 >/dev/null 2>&1 || true
adb shell am force-stop com.ahmedgalal.electrician || true
adb logcat -c
if adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity >/dev/null 2>&1; then
  if wait_for_done build/api23-evidence/device3.log; then
    grep -E 'API23_BIOMETRIC|biometric' build/api23-evidence/device3.log || true
  else
    printf 'BIOMETRIC third launch did not finish\n'
  fi
fi
kill "$finger_loop" 2>/dev/null || true
wait "$finger_loop" 2>/dev/null || true
