#!/usr/bin/env bash
set -euo pipefail
api="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
printf 'Actual emulator API: %s\n' "$api"
test "$api" = 23
# Run the same Dart tests using Flutter's documented Android instrumentation
# entrypoint. The legacy Flutter CLI's device launcher rejects API 23.
flutter_bin="$(realpath "$(command -v flutter)")"
flutter_root="$(dirname "$(dirname "$flutter_bin")")"
printf 'sdk.dir=%s\nflutter.sdk=%s\nflutter.versionName=0.1.0\nflutter.versionCode=1\n' \
  "$ANDROID_SDK_ROOT" "$flutter_root" > android/local.properties
(
  root="$PWD"
  cd android
  ./gradlew --no-daemon :app:connectedDebugAndroidTest \
    -Ptarget="$root/integration_test/api23_compatibility_test.dart"
)
# Compile and install the ordinary app before capturing its visual evidence.
flutter build apk --debug --no-pub --target-platform android-x64
adb install -r build/app/outputs/flutter-apk/app-debug.apk
mkdir -p build/api23-evidence
adb shell am force-stop com.ahmedgalal.electrician
adb shell am start -W -n com.ahmedgalal.electrician/.MainActivity
sleep 4
adb exec-out screencap -p > build/api23-evidence/arabic-shell.png
test -s build/api23-evidence/arabic-shell.png
