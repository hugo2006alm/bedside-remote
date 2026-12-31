import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const bash = process.env.BEDSIDE_TEST_BASH || (process.platform === 'win32' ? 'C:/Program Files/Git/bin/bash.exe' : 'bash');

function run({ ci = 'true', serial = 'emulator-5554', qemu = '1', fail = '0' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'bedside-anr-'));
  try {
    mkdirSync(join(dir, 'bin'));
    mkdirSync(join(dir, 'out'));
    copyFileSync(new URL('../.github/scripts/android-anr-evidence.sh', import.meta.url), join(dir, 'evidence.sh'));
    writeFileSync(join(dir, 'bin/adb'), `#!/usr/bin/env bash
echo "$*" >> calls
case "$*" in
  get-serialno) echo "$FAKE_SERIAL";;
  "-s $FAKE_SERIAL shell getprop ro.kernel.qemu") echo "$FAKE_QEMU";;
  "-s $FAKE_SERIAL shell dumpsys activity lastanr") echo "Synthetic last ANR"; exit "$FAKE_FAIL";;
  "-s $FAKE_SERIAL logcat -d -b events -s am_anr am_crash") echo "Synthetic am_anr";;
  *) exit 99;;
esac
`);
    chmodSync(join(dir, 'bin/adb'), 0o755);
    const result = spawnSync(bash, ['-c', 'export PATH="$PWD/bin:$PATH"; bash evidence.sh out'], {
      cwd: dir, encoding: 'utf8',
      env: { ...process.env, GITHUB_ACTIONS: ci, FAKE_SERIAL: serial, FAKE_QEMU: qemu, FAKE_FAIL: fail }
    });
    if (result.error) throw result.error;
    const read = path => existsSync(join(dir, path)) ? readFileSync(join(dir, path), 'utf8').trim() : null;
    return { status: result.status, calls: read('calls'), last: read('out/instrumentation-lastanr.txt'), events: read('out/instrumentation-anr-events.txt') };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

test('collects only scoped ANR evidence from an attested disposable emulator', () => {
  const result = run();
  assert.equal(result.status, 0);
  assert.equal(result.last, 'Synthetic last ANR');
  assert.equal(result.events, 'Synthetic am_anr');
  assert.equal(result.calls.split(/\r?\n/).length, 4);
});
test('refuses non-CI and physical devices before reading logs', () => {
  assert.deepEqual(run({ ci: 'false' }), { status: 0, calls: null, last: null, events: null });
  const physical = run({ serial: 'physical' });
  assert.equal(physical.status, 1);
  assert.equal(physical.calls, 'get-serialno');
  assert.equal(physical.last, null);
  const nonEmulator = run({ qemu: '0' });
  assert.equal(nonEmulator.status, 1);
  assert.equal(nonEmulator.events, null);
  assert.equal(nonEmulator.calls.split(/\r?\n/).length, 2);
});
test('still captures events if last ANR is unavailable and reports incomplete diagnostics', () => {
  const result = run({ fail: '1' });
  assert.equal(result.status, 1);
  assert.equal(result.events, 'Synthetic am_anr');
});
