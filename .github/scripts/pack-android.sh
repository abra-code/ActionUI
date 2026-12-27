#!/bin/bash
# Copies the demo apps' debug-signed APKs into $RUNNER_TEMP/dist, each with its .sha256 file.
#
# Usage: pack-android.sh <ActionUI checkout>/ActionUIAndroid
# Environment: VERSION, RUNNER_TEMP.

dist="$RUNNER_TEMP/dist"
/bin/mkdir -p "$dist" || exit 1
/bin/cp "$1/demoApp/build/outputs/apk/debug/demoApp-debug.apk" "$dist/actionui-demo-$VERSION-android-debug.apk" || exit 1
/bin/cp "$1/addon-testapp/build/outputs/apk/debug/addon-testapp-debug.apk" "$dist/actionui-addon-demo-$VERSION-android-debug.apk" || exit 1
cd "$dist" || exit 1
for file in *.apk; do
    /usr/bin/sha256sum "$file" > "$file.sha256" || exit 1
done
/bin/ls -l
