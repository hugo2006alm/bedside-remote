#!/usr/bin/env bash
set -euo pipefail

# The emulator-runner action sends a MENU key immediately after boot_completed.
# That can race Home's first focused window. Keep this cold boot under CI control.
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_OS:-}" == Linux ]]
export ANDROID_AVD_HOME="$RUNNER_TEMP/bedside-avd"
export ANDROID_SERIAL=emulator-5554
output="$GITHUB_WORKSPACE/artifacts/android-ui"
mkdir -p "$ANDROID_AVD_HOME" "$output"
printf 'no\n' | avdmanager create avd --force --name bedside-ci \
  --package 'system-images;android-35;default;x86_64' --device pixel_6
# Replace any profile default rather than appending a conflicting core count.
sed -i '/^[[:space:]]*hw[.]cpu[.]ncore[[:space:]]*=/d' "$ANDROID_AVD_HOME/bedside-ci.avd/config.ini"
printf '\nhw.cpu.ncore=2\n' >> "$ANDROID_AVD_HOME/bedside-ci.avd/config.ini"
# Let bootanim run: readiness explicitly waits for its stopped state.
"$ANDROID_HOME/emulator/emulator" -port 5554 -avd bedside-ci \
  -no-window -gpu swiftshader_indirect -noaudio -camera-back none \
  -no-snapshot > "$output/emulator-startup.log" 2>&1 &
emulator_pid=$!
cleanup() {
  # This is the child process started above, not an arbitrary attached device.
  kill "$emulator_pid" 2>/dev/null || true
  wait "$emulator_pid" 2>/dev/null || true
}
trap cleanup EXIT

if ! bash "$(dirname "$0")/android-emulator-ready.sh" "$output"; then
  bash "$(dirname "$0")/android-anr-evidence.sh" "$output" || true
  exit 1
fi
for setting in window_animation_scale transition_animation_scale animator_duration_scale; do
  timeout 10 adb -s "$ANDROID_SERIAL" shell settings put global "$setting" 0.0
done
bash "$(dirname "$0")/android-ui.sh"
