#!/usr/bin/env bash
# Read-only diagnostics from the disposable GitHub Actions emulator. Never let
# a diagnostic failure change the original instrumentation exit status.
set -uo pipefail

output="$1"
if [[ "${GITHUB_ACTIONS:-}" != true ]]; then exit 0; fi
serial=$(timeout 10 adb get-serialno) || exit 1
serial=${serial%$'\r'}
[[ "$serial" =~ ^emulator-[0-9]+$ ]] || exit 1
qemu=$(timeout 10 adb -s "$serial" shell getprop ro.kernel.qemu) || exit 1
[[ "${qemu%$'\r'}" == 1 ]] || exit 1

status=0
# Keep the latest ANR reason, process and activity-manager state before
# uninstalling the app or clearing the emulator's log buffers.
timeout 20 adb -s "$serial" shell dumpsys activity lastanr > "$output/instrumentation-lastanr.txt" || status=1
timeout 20 adb -s "$serial" logcat -d -b events -s am_anr am_crash > "$output/instrumentation-anr-events.txt" || status=1
exit "$status"
