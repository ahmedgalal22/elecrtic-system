#!/usr/bin/env bash
set -euo pipefail
root="$PWD/tool/android_pdf_receiver"
bt="$ANDROID_SDK_ROOT/build-tools/37.0.0"
android="$ANDROID_SDK_ROOT/platforms/android-36/android.jar"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/classes" "$work/dex"
javac -source 8 -target 8 -bootclasspath "$android" -d "$work/classes" "$root/PdfReceiverActivity.java"
jar cf "$work/receiver.jar" -C "$work/classes" .
"$bt/d8" --min-api 23 --lib "$android" --output "$work/dex" "$work/receiver.jar"
"$bt/aapt" package -f -M "$root/AndroidManifest.xml" -I "$android" -F "$work/raw.apk"
(cd "$work/dex" && "$bt/aapt" add "$work/raw.apk" classes.dex)
"$bt/zipalign" -f 4 "$work/raw.apk" "$work/aligned.apk"
keytool -genkeypair -keystore "$work/test.jks" -storepass android -keypass android -alias test -dname CN=Test -keyalg RSA -validity 1
"$bt/apksigner" sign --ks "$work/test.jks" --ks-pass pass:android --out "$work/receiver.apk" "$work/aligned.apk"
adb install "$work/receiver.apk"
adb shell pm path com.electrician.test.pdfreceiver | grep 'package:'
