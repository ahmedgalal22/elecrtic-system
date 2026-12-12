#!/usr/bin/env bash
set -euo pipefail
api="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
printf 'Actual emulator API: %s\n' "$api"
test "$api" = 23
flutter test --no-pub --reporter expanded -d emulator-5554 integration_test/api23_compatibility_test.dart
mkdir -p build/api23-evidence
adb shell am force-stop com.ahmedgalal.electrician
adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity
sleep 4
adb exec-out screencap -p > build/api23-evidence/arabic-shell.png
test -s build/api23-evidence/arabic-shell.png
