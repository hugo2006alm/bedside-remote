#!/usr/bin/env bash
set -euo pipefail

# Only observe the disposable CI emulator. Never send input events to a window
# that has not finished starting, or click through an ANR dialog.
[[ "${GITHUB_ACTIONS:-}" == true && "${ANDROID_SERIAL:-}" == emulator-5554 ]]
output="$1"
mkdir -p "$output"
adb_read() { timeout 10 adb -s "$ANDROID_SERIAL" shell "$@" | tr -d '\r'; }
deadline=$((SECONDS + 600))
consecutive=0
keyguard_dismissed=0
while (( SECONDS < deadline )); do
  if [[ "$(adb_read getprop ro.kernel.qemu 2>/dev/null)" == 1 &&
        "$(adb_read getprop sys.boot_completed 2>/dev/null)" == 1 &&
        "$(adb_read getprop init.svc.bootanim 2>/dev/null)" == stopped ]]; then
    if focus=$(adb_read dumpsys window | grep -E 'mCurrentFocus=|mFocusedApp='); then
      printf '%s\n' "$focus" > "$output/startup-focus.txt"
      if grep -Eq 'mCurrentFocus=.*(Application Not Responding|Application Error)' <<< "$focus"; then
        echo 'Emulator started with a system error dialog; refusing to dismiss it.' >&2
        exit 1
      fi
      if grep -Eq 'mCurrentFocus=Window\{[^}]* u0 com\.android\.launcher3/' <<< "$focus" &&
         grep -Eq 'mFocusedApp=ActivityRecord\{[^}]* u0 com\.android\.launcher3/' <<< "$focus"; then
        consecutive=$((consecutive + 1))
        if (( consecutive >= 3 )); then
          echo 'API 35 Home focus stable; starting UI tests.'
          exit 0
        fi
      else
        consecutive=0
        # A focused lock screen can be dismissed using the keyguard-specific
        # WindowManager operation; unlike a generic keyevent this cannot target
        # a launcher window still being created or dismiss an ANR dialog.
        if (( keyguard_dismissed == 0 )) &&
           grep -Eq 'mCurrentFocus=Window\{[^}]* u0 NotificationShade\}' <<< "$focus"; then
          adb_read wm dismiss-keyguard
          keyguard_dismissed=1
        fi
      fi
    else
      consecutive=0
    fi
  else
    consecutive=0
  fi
  sleep 2
done
echo 'Emulator did not reach stable Home focus within the boot deadline.' >&2
exit 1
