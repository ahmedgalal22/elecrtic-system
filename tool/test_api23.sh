#!/usr/bin/env bash
set -euo pipefail
api="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
printf 'Actual emulator API: %s\n' "$api"
test "$api" = 23
mkdir -p build/api23-evidence
flutter build apk --debug --no-pub --target-platform android-x64 --target tool/api23_probe.dart
apk=build/app/outputs/flutter-apk/app-debug.apk
bash tool/check_apk_sdk.sh "$apk"
install_result="$(adb install -r "$apk")"
printf '%s\n' "$install_result"
grep -Fx 'Success' <<< "$install_result"
adb logcat -c
adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity
for ((i=0; i<110; i++)); do
  adb logcat -d -v brief flutter:I AndroidRuntime:E '*:S' > build/api23-evidence/device.log
  if grep -q 'API23_PROBE DONE' build/api23-evidence/device.log; then break; fi
  sleep 2
done
cat build/api23-evidence/device.log
grep -F 'API23_PROBE DONE pass=6 fail=0' build/api23-evidence/device.log
adb exec-out screencap -p > build/api23-evidence/arabic-shell.png
test -s build/api23-evidence/arabic-shell.png
