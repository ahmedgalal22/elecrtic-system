#!/usr/bin/env bash
set -euo pipefail
badging="$("$ANDROID_SDK_ROOT/build-tools/37.0.0/aapt" dump badging "$1")"
grep -E "^(package:|sdkVersion:|targetSdkVersion:)" <<< "$badging"
grep -Fx "sdkVersion:'23'" <<< "$badging"
grep -Fx "targetSdkVersion:'37'" <<< "$badging"
