#!/usr/bin/env bash
set -euo pipefail
api="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
printf 'Actual emulator API: %s\n' "$api"
test "$api" = 23
mkdir -p build/api23-evidence
bash tool/android_pdf_receiver/install.sh
flutter build apk --dart-define=PDF_DEVICE_INTERACTION=true --debug --no-pub --target-platform android-x64 --target tool/api23_probe.dart
apk=build/app/outputs/flutter-apk/app-debug.apk
bash tool/check_apk_sdk.sh "$apk"
adb install -r "$apk"
package_path="$(adb shell pm path com.ahmedgalal.electrician | tr -d '\r')"
grep -q '^package:' <<< "$package_path"
adb logcat -c
launch="$(adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity | tr -d '\r')"
printf '%s\n' "$launch"
grep -Eq '^Status:[[:space:]]+ok' <<< "$launch"
python3 tool/drive_pdf_roundtrip.py || { adb logcat -d -v brief flutter:I PDF_RECEIVER:I AndroidRuntime:E '*:S' > build/api23-evidence/device.log; cat build/api23-evidence/device.log; exit 1; }
for ((i=0; i<110; i++)); do
  adb logcat -d -v brief flutter:I AndroidRuntime:E '*:S' > build/api23-evidence/device.log
  if grep -q 'API23_PROBE DONE' build/api23-evidence/device.log; then break; fi
  sleep 2
done
cat build/api23-evidence/device.log
adb exec-out screencap -p > build/api23-evidence/arabic-shell.png
test -s build/api23-evidence/arabic-shell.png
grep -F 'API23_PROBE DONE pass=12 fail=0' build/api23-evidence/device.log
