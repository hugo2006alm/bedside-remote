import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const bash = process.env.BEDSIDE_TEST_BASH || (process.platform === 'win32' ? 'C:/Program Files/Git/bin/bash.exe' : 'bash');

function run({ mode = 'settle', status = '0', ci = 'true' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'bedside-emulator-'));
  try {
    for (const folder of ['bin', 'sdk/emulator', 'android', 'artifacts/android-package']) mkdirSync(join(dir, folder), { recursive: true });
    const write = (name, value) => { writeFileSync(join(dir, name), value); chmodSync(join(dir, name), 0o755); };
    for (const script of ['android-emulator.sh', 'android-emulator-ready.sh', 'android-anr-evidence.sh', 'android-ui.sh']) {
      copyFileSync(new URL(`../.github/scripts/${script}`, import.meta.url), join(dir, script));
    }
    // Exercise the real distribution validators on branches with streamed captures.
    for (const script of ['validate-android-hierarchy.py', 'validate-android-screenshot.py']) {
      const source = new URL(`../.github/scripts/${script}`, import.meta.url);
      if (existsSync(source)) copyFileSync(source, join(dir, script));
    }
    writeFileSync(join(dir, 'pixel.png'), Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNoaGgAAAMEAYFL09IQAAAAAElFTkSuQmCC', 'base64'));
    write('bin/avdmanager', `#!/usr/bin/env bash
mkdir -p "$ANDROID_AVD_HOME/bedside-ci.avd"
echo hw.cpu.ncore=4 > "$ANDROID_AVD_HOME/bedside-ci.avd/config.ini"
cat >/dev/null
`);
    write('sdk/emulator/emulator', '#!/usr/bin/env bash\necho "EMULATOR $*" >> calls\nexec /bin/sleep 120\n');
    write('bin/sleep', '#!/usr/bin/env bash\nexit 0\n');
    write('android/gradlew', `#!/usr/bin/env bash
echo "TEST $*" >> calls
exit "$FAKE_TEST_STATUS"
`);
    write('artifacts/android-package/distribution.apk', 'synthetic APK');
    write('bin/adb', `#!/usr/bin/env bash
echo "$*" >> calls
case "$*" in
  "-s emulator-5554 shell getprop ro.kernel.qemu") echo 1;;
  "-s emulator-5554 shell getprop sys.boot_completed") echo 1;;
  "-s emulator-5554 shell getprop init.svc.bootanim")
    if [[ "$FAKE_MODE" == boot && ! -f boot-started ]]; then
      touch boot-started
      echo running
    else
      echo stopped
    fi;;
  "-s emulator-5554 shell dumpsys window")
    n=$(cat samples 2>/dev/null || echo 0); n=$((n+1)); echo "$n" > samples
    if [[ "$FAKE_MODE" == anr ]]; then
      echo 'mCurrentFocus=Window{abcd u0 Application Not Responding: com.android.launcher3}'
    elif [[ "$FAKE_MODE" == keyguard && "$n" == 1 ]]; then
      echo 'mCurrentFocus=Window{abcd u0 NotificationShade}'
    elif [[ "$FAKE_MODE" == settle && "$n" == 1 || "$FAKE_MODE" == settle && "$n" == 3 ]]; then
      echo 'mCurrentFocus=null'
    else
      echo 'mCurrentFocus=Window{abcd u0 com.android.launcher3/com.android.launcher3.uioverrides.QuickstepLauncher}'
    fi
    echo 'mFocusedApp=ActivityRecord{abcd u0 com.android.launcher3/.uioverrides.QuickstepLauncher t7}'
    ;;
  "-s emulator-5554 shell wm dismiss-keyguard"|"-s emulator-5554 shell settings put global "*) ;;
  get-serialno) echo emulator-5554;;
  "-s emulator-5554 shell dumpsys activity lastanr") echo 'Synthetic ANR';;
  "-s emulator-5554 logcat -d -b events -s am_anr am_crash") echo 'Synthetic am_anr';;
  "shell wm size") echo 'Physical size: 1080x2400';;
  "shell dumpsys window") echo 'mCurrentFocus=Window{abc u0 com.bedside.remote/.MainActivity}';;
  "shell pm path com.bedside.remote") echo package:/fake.apk;;
  uninstall*|install*|"shell dumpsys package "*|"logcat -c"|"shell am force-stop "*|"shell am start -W "*|"shell uiautomator dump "*|"shell screencap -p "*) ;;
  "shell rm -f /sdcard/bedside-view.xml"|"shell rm -f /sdcard/bedside-view-after.xml") ;;
  "exec-out screencap -p") cat pixel.png;;
  "pull /sdcard/bedside-view.xml "*|"pull /sdcard/bedside-view-after.xml "*)
    echo '<hierarchy><node package="com.bedside.remote"><node package="com.bedside.remote" content-desc="Open devices"/><node package="com.bedside.remote" content-desc="Open media apps"/></node></hierarchy>' > "$3";;
  "pull /sdcard/bedside-screen.png "*) cp pixel.png "$3";;
  "shell pidof com.bedside.remote") echo 1234;;
  "logcat -d -s AndroidRuntime:E") ;;
  *) exit 99;;
esac
`);
    const result = spawnSync(bash, ['-c', 'export PATH="$PWD/bin:$PATH"; export ANDROID_HOME="$PWD/sdk" GITHUB_WORKSPACE="$PWD" RUNNER_TEMP="$PWD"; bash android-emulator.sh'], {
      cwd: dir, encoding: 'utf8', timeout: 20_000,
      env: { ...process.env, GITHUB_ACTIONS: ci, RUNNER_OS: 'Linux', FAKE_MODE: mode, FAKE_TEST_STATUS: status },
    });
    if (result.error) throw result.error;
    let calls = '';
    try { calls = readFileSync(join(dir, 'calls'), 'utf8'); } catch { /* No ADB on refused environments. */ }
    const config = ci === 'true' ? readFileSync(join(dir, 'bedside-avd/bedside-ci.avd/config.ini'), 'utf8') : '';
    return { status: result.status, calls, config, output: result.stdout + result.stderr };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

test('cold boot waits for three consecutive Home focus observations before the full UI entry point', () => {
  const r = run();
  assert.equal(r.status, 0, r.output);
  const [before, after] = r.calls.split('TEST ');
  assert.equal(before.match(/shell dumpsys window/g)?.length, 6);
  assert.match(after, /connectedDebugAndroidTest/);
  assert.match(after, /install .*distribution\.apk/);
  assert.doesNotMatch(r.calls, /input keyevent|dismiss-keyguard/);
});
test('only a focused lock screen gets a single keyguard-specific dismissal', () => {
  const r = run({ mode: 'keyguard' });
  assert.equal(r.status, 0, r.output);
  assert.equal(r.calls.match(/wm dismiss-keyguard/g)?.length, 1);
  assert.doesNotMatch(r.calls, /input keyevent/);
});
test('a startup ANR fails without touching the dialog or running instrumentation, retaining diagnostics', () => {
  const r = run({ mode: 'anr' });
  assert.notEqual(r.status, 0);
  assert.match(r.output, /refusing to dismiss/);
  assert.match(r.calls, /dumpsys activity lastanr/);
  assert.doesNotMatch(r.calls, /TEST |dismiss-keyguard|input keyevent|install /);
});
test('instrumentation failure remains a failure after exact packaged APK smoke test', () => {
  const r = run({ status: '7' });
  assert.equal(r.status, 7, r.output);
  assert.match(r.calls, /install .*distribution\.apk/);
  assert.match(r.calls, /dumpsys activity lastanr/);
});
test('refuses to start the emulator outside the disposable CI runner', () => {
  const r = run({ ci: 'false' });
  assert.notEqual(r.status, 0);
  assert.equal(r.calls, '');
});

test('cold boot retains animation and waits for stopped before checking Home', () => {
  const r = run({ mode: 'boot' });
  assert.equal(r.status, 0, r.output);
  const before = r.calls.split('shell dumpsys window')[0];
  assert.match(r.calls, /EMULATOR .* -no-snapshot/);
  assert.doesNotMatch(r.calls, /-no-boot-anim/);
  assert.equal(before.match(/getprop init[.]svc[.]bootanim/g)?.length, 2);
  assert.deepEqual(r.config.split(/\r?\n/).filter(line => line.startsWith('hw.cpu.ncore=')), ['hw.cpu.ncore=2']);
});
