#!/usr/bin/env bash
set -uo pipefail

# Calibrate the isolated emulator before running UI interaction tests.
adb shell wm size || exit 1
bash android/gradlew -p android --no-daemon connectedDebugAndroidTest
test_status=$?

output="$GITHUB_WORKSPACE/artifacts/android-ui"
mkdir -p "$output"
# Exercise the exact packaged APK, including release signing and shrinking when
# configured, rather than substituting the debug instrumentation target.
mapfile -t apks < <(find "$GITHUB_WORKSPACE/artifacts/android-package" -maxdepth 1 -name '*.apk')
if [ "${#apks[@]}" -ne 1 ]; then
  echo 'Expected exactly one distribution APK.' >&2
  exit 1
fi
if adb shell pm path com.bedside.remote | grep -q '^package:'; then
  # This is an isolated CI emulator; instrumentation state is disposable.
  adb uninstall com.bedside.remote || exit 1
fi
adb install "${apks[0]}" || exit 1
sha256sum "${apks[0]}" > "$output/apk-sha256.txt"
adb shell dumpsys package com.bedside.remote > "$output/package.txt"
adb logcat -c || exit 1
adb shell am force-stop com.bedside.remote
adb shell am start -W -n com.bedside.remote/.MainActivity || exit 1
# UI Automator waits for an idle window; inspect the actual initial screen.
adb shell uiautomator dump /sdcard/bedside-view.xml || exit 1
adb pull /sdcard/bedside-view.xml "$output/view.xml" || exit 1
# ADB screenshot capture can transiently fail after the activity becomes idle.
# Stream directly to a fresh host file (no stale device-side screenshot/pull),
# retry only this evidence capture and require a complete valid PNG.
capture_screenshot() {
  local target="$1" attempt staged capture_error
  rm -f -- "$target" || return 1
  for attempt in 1 2 3; do
    staged=$(mktemp "$output/.remote.png.XXXXXX") || return 1
    if adb exec-out screencap -p > "$staged"; then
      if python3 "$(dirname "$0")/validate-android-screenshot.py" "$staged"; then
        mv -- "$staged" "$target" || { rm -f -- "$staged"; return 1; }
        echo "Captured valid distribution screenshot (attempt $attempt/3)."
        return 0
      fi
      echo "Screenshot capture attempt $attempt/3 produced invalid PNG evidence." >&2
    else
      capture_error=$?
      echo "Screenshot capture attempt $attempt/3 failed (ADB exit $capture_error)." >&2
    fi
    rm -f -- "$staged" || return 1
    if [[ "$attempt" -lt 3 ]]; then sleep 1 || return 1; fi
  done
  echo 'Required distribution screenshot capture failed after 3 attempts.' >&2
  return 1
}

# Preserve both process and crash evidence even if screenshot capture fails.
capture_status=0
capture_screenshot "$output/remote.png" || capture_status=$?
pid_status=0
adb shell pidof com.bedside.remote || pid_status=$?
adb logcat -d -s AndroidRuntime:E > "$output/crashes.txt" || { echo 'Could not read runtime crash evidence.' >&2; exit 1; }
if grep -q 'FATAL EXCEPTION' "$output/crashes.txt"; then echo 'Distribution app reported a fatal runtime exception.' >&2; exit 1; fi
if [[ "$pid_status" -ne 0 ]]; then echo 'Distribution app process is not running.' >&2; exit 1; fi
if [[ "$capture_status" -ne 0 ]]; then exit "$capture_status"; fi
exit "$test_status"
