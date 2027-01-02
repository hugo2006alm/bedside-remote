import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

// A valid, synthetic 1x1 PNG (no device or private app content).
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNoaGgAAAMEAYFL09IQAAAAAElFTkSuQmCC', 'base64');
const smoke = fileURLToPath(new URL('../.github/scripts/android-ui.sh', import.meta.url));
const posix = { skip: process.platform === 'win32' ? 'The emulator smoke script runs on the Linux CI runner.' : false };

function runSmoke({ captures = ['good'], hierarchies = ['good'], testStatus = 0, crash = false, logFail = false, noPid = false, stale = false, staleHierarchy = false } = {}) {
  const root = mkdtempSync(join(tmpdir(), 'bedside-ui-smoke-'));
  try {
    const bin = join(root, 'bin');
    const output = join(root, 'artifacts/android-ui');
    mkdirSync(bin); mkdirSync(output, { recursive: true });
    mkdirSync(join(root, 'artifacts/android-package'), { recursive: true });
    mkdirSync(join(root, 'android'));
    writeFileSync(join(root, 'artifacts/android-package/example.apk'), 'synthetic APK');
    writeFileSync(join(root, 'android/gradlew'), '#!/usr/bin/env bash\nexit "$FAKE_TEST_STATUS"\n');
    if (stale) writeFileSync(join(output, 'remote.png'), png);
    const validHierarchy = '<hierarchy rotation="0"><node package="com.bedside.remote"><node package="com.bedside.remote" content-desc="Open devices"/><node package="com.bedside.remote" content-desc="Open media apps"/></node></hierarchy>';
    if (staleHierarchy) {
      writeFileSync(join(output, 'view.xml'), validHierarchy);
      writeFileSync(join(output, 'view-after.xml'), validHierarchy);
    }
    // The test can only reach this fake ADB, which recognizes exact smoke commands.
    const adb = `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
const command = args.join(' ');
const root = process.env.GITHUB_WORKSPACE;
fs.appendFileSync(path.join(root, 'adb.log'), JSON.stringify(args) + '\\n');
const bytes = Buffer.from('${png.toString('base64')}', 'base64');
if (command === 'shell wm size') { console.log('Physical size: 1080x2400'); }
else if (command === 'shell pm path com.bedside.remote') { console.log('package:/synthetic/example.apk'); }
else if (command === 'uninstall com.bedside.remote' || (args[0] === 'install' && args[1] === path.join(root, 'artifacts/android-package/example.apk'))) { console.log('Success'); }
else if (command === 'shell dumpsys package com.bedside.remote') { console.log('synthetic package'); }
else if (command === 'logcat -c' || command === 'shell am force-stop com.bedside.remote' || command === 'shell am start -W -n com.bedside.remote/.MainActivity') { }
else if (args[0] === 'shell' && args[1] === 'rm' && args[2] === '-f' && ['/sdcard/bedside-view.xml', '/sdcard/bedside-view-after.xml'].includes(args[3])) { }
else if (args[0] === 'shell' && args[1] === 'uiautomator' && args[2] === 'dump' && ['/sdcard/bedside-view.xml', '/sdcard/bedside-view-after.xml'].includes(args[3])) {
  const idx = args[3] === '/sdcard/bedside-view.xml' ? 0 : 1;
  const modes = JSON.parse(process.env.FAKE_HIERARCHIES);
  const mode = modes[Math.min(idx, modes.length - 1)];
  if (mode === 'dump-fail') process.exit(1);
}
else if (args[0] === 'pull' && ['/sdcard/bedside-view.xml', '/sdcard/bedside-view-after.xml'].includes(args[1])) {
  const idx = args[1] === '/sdcard/bedside-view.xml' ? 0 : 1;
  const modes = JSON.parse(process.env.FAKE_HIERARCHIES);
  const mode = modes[Math.min(idx, modes.length - 1)];
  if (mode === 'pull-fail') process.exit(1);
  let xml = ${JSON.stringify(validHierarchy)};
  if (mode === 'anr') xml = '<hierarchy><node package="android"><node package="android" text="Pixel Launcher isn&apos;t responding"/></node></hierarchy>';
  if (mode === 'mixed') xml = xml.replace('<node package="com.bedside.remote" content-desc="Open devices"', '<node package="android" content-desc="Open devices"');
  if (mode === 'foreign') xml = xml.replaceAll('com.bedside.remote', 'com.bedside.remote.fake');
  if (mode === 'missing-anchors') xml = xml.replace('Open media apps', 'Other');
  if (mode === 'empty') xml = '<hierarchy/>';
  if (mode === 'malformed') xml = '<hierarchy><node';
  if (mode === 'doctype') xml = '<!DOCTYPE hierarchy [<!ENTITY x "com.bedside.remote">]>' + xml;
  if (mode === 'oversize') xml = 'x'.repeat(2 * 1024 * 1024 + 1);
  fs.writeFileSync(args[2], xml);
}
else if (command === 'exec-out screencap -p' || command === 'shell screencap -p /sdcard/bedside-screen.png') {
  const counter = path.join(root, 'capture-count');
  const n = (fs.existsSync(counter) ? Number(fs.readFileSync(counter, 'utf8')) : 0) + 1;
  fs.writeFileSync(counter, String(n));
  const modes = JSON.parse(process.env.FAKE_CAPTURES);
  const mode = modes[Math.min(n - 1, modes.length - 1)];
  if (mode === 'fail') process.exit(1);
  let value = bytes;
  if (mode === 'partial') value = bytes.subarray(0, 24);
  if (mode === 'badcritical') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAEEFCQ0R1bmtub3duIGNyaXRpY2Fs11aSRQAAAAxJREFUeJxjaGhoAAADBAGBS9PSEAAAAABJRU5ErkJggg==', 'base64');
  if (mode === 'badname') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAGFiMUReYdIPAAAADElEQVR4nGNoaGgAAAMEAYFL09IQAAAAAElFTkSuQmCC', 'base64');
  if (mode === 'badreserved') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAGFiY2Gd6DmeAAAADElEQVR4nGNoaGgAAAMEAYFL09IQAAAAAElFTkSuQmCC', 'base64');
  if (mode === 'noncontiguous') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAABUlEQVR4nGNoaNZk0WcAAAAJdEVYdGtleQB2YWx1ZQS+AoQAAAAHSURBVGgAAAMEAYFnF1xjAAAAAElFTkSuQmCC', 'base64');
  if (mode === 'badmetadata') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAXNSR0IEqaPY8AAAAAxJREFUeJxjaGhoAAADBAGBS9PSEAAAAABJRU5ErkJggg==', 'base64');
  if (mode === 'duplicate-meta') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAXNSR0IArs4c6QAAAAFzUkdCAK7OHOkAAAAMSURBVHicY2hoaAAAAwQBgUvT0hAAAAAASUVORK5CYII=', 'base64');
  if (mode === 'late-meta') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNoaGgAAAMEAYFL09IQAAAAA3NCSVQICAjb4U/gAAAAAElFTkSuQmCC', 'base64');
  if (mode === 'valid-meta-split') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAXNSR0IArs4c6QAAAANzQklUCAgI2+FP4AAAAAVJREFUeJxjaGjWZNFnAAAAB0lEQVRoAAADBAGBZxdcYwAAAABJRU5ErkJggg==', 'base64');
  if (mode === 'badcrc') { value = Buffer.from(bytes); value[16] ^= 1; }
  if (mode === 'badstream') value = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAGUlEQVRpbnZhbGlkIGNvbXByZXNzZWQgc3RyZWFtluVnPAAAAABJRU5ErkJggg==', 'base64');
  if (command.startsWith('exec-out')) process.stdout.write(value);
  else fs.writeFileSync(path.join(root, 'device-screen.png'), value);
}
else if (args[0] === 'pull' && args[1] === '/sdcard/bedside-screen.png') { fs.copyFileSync(path.join(root, 'device-screen.png'), args[2]); }
else if (command === 'shell pidof com.bedside.remote') { if (process.env.FAKE_NO_PID === '1') process.exit(1); console.log('1234'); }
else if (command === 'logcat -d -s AndroidRuntime:E') { if (process.env.FAKE_LOG_FAIL === '1') process.exit(1); if (process.env.FAKE_CRASH === '1') console.log('FATAL EXCEPTION: synthetic'); }
else { console.error('Unexpected fake ADB command: ' + command); process.exit(88); }
`;
    writeFileSync(join(bin, 'adb'), adb); chmodSync(join(bin, 'adb'), 0o755);
    writeFileSync(join(bin, 'sleep'), '#!/usr/bin/env bash\n[[ "$1" = 1 ]] || exit 99\nprintf "%s\\n" "$1" >> "$GITHUB_WORKSPACE/sleep.log"\n');
    chmodSync(join(bin, 'sleep'), 0o755);
    const result = spawnSync('bash', ['-c', '[[ $(command -v adb) == "$FAKE_ADB" && $(command -v sleep) == "$FAKE_SLEEP" ]] || exit 99; exec bash "$1"', 'fake-smoke', smoke], {
      cwd: root, encoding: 'utf8', timeout: 30000,
      env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, GITHUB_WORKSPACE: root,
        FAKE_ADB: join(bin, 'adb'), FAKE_SLEEP: join(bin, 'sleep'),
        FAKE_CAPTURES: JSON.stringify(captures), FAKE_HIERARCHIES: JSON.stringify(hierarchies), FAKE_TEST_STATUS: String(testStatus),
        FAKE_CRASH: crash ? '1' : '0', FAKE_LOG_FAIL: logFail ? '1' : '0', FAKE_NO_PID: noPid ? '1' : '0' }
    });
    if (result.error) throw result.error;
    const read = path => existsSync(path) ? readFileSync(path) : undefined;
    return { status: result.status, stderr: result.stderr, stdout: result.stdout,
      screenshot: read(join(output, 'remote.png')), hierarchy: read(join(output, 'view.xml')), afterHierarchy: read(join(output, 'view-after.xml')),
      crashLog: read(join(output, 'crashes.txt')), attempts: Number(read(join(root, 'capture-count')) ?? 0),
      sleeps: read(join(root, 'sleep.log'))?.toString().trim().split('\n') ?? [],
      adbLog: read(join(root, 'adb.log'))?.toString() ?? '' };
  } finally { rmSync(root, { recursive: true, force: true }); }
}

test('Android distribution smoke retries a transient screenshot capture failure', posix, () => {
  const result = runSmoke({ captures: ['fail', 'good'] });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.attempts, 2);
  assert.deepEqual(result.sleeps, ['1']);
  assert.deepEqual(result.screenshot, png);
  assert.ok(result.hierarchy && result.crashLog);
  assert.match(result.stderr, /capture attempt 1\/3/i);
});

test('Android screenshot smoke rejects incomplete or CRC-damaged output before recovery', posix, () => {
  const result = runSmoke({ captures: ['partial', 'badcrc', 'good'] });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.attempts, 3);
  assert.deepEqual(result.sleeps, ['1', '1']);
  assert.deepEqual(result.screenshot, png);
  assert.match(result.stderr, /invalid PNG/i);
});

test('Android screenshot smoke fails closed after three unsuccessful captures and removes stale evidence', posix, () => {
  const result = runSmoke({ captures: ['fail'], stale: true });
  assert.notEqual(result.status, 0);
  assert.equal(result.attempts, 3);
  assert.deepEqual(result.sleeps, ['1', '1']);
  assert.equal(result.screenshot, undefined);
  assert.ok(result.hierarchy && result.crashLog);
  assert.match(result.adbLog, /pidof/);
});

test('Android screenshot smoke never accepts a successful ADB exit with repeatedly malformed PNG data', posix, () => {
  for (const mode of ['badcrc', 'badstream']) {
    const result = runSmoke({ captures: [mode] });
    assert.notEqual(result.status, 0, mode);
    assert.equal(result.attempts, 3);
    assert.equal(result.screenshot, undefined);
  }
});

test('Android smoke preserves failed Compose instrumentation status despite a recovered screenshot', posix, () => {
  const result = runSmoke({ captures: ['fail', 'good'], testStatus: 7 });
  assert.equal(result.status, 7);
  assert.equal(result.attempts, 2);
  assert.deepEqual(result.screenshot, png);
  assert.ok(result.crashLog);
});

test('Android smoke requires live process and crash evidence even with a valid screenshot', posix, () => {
  for (const flags of [{ crash: true }, { logFail: true }, { noPid: true }]) {
    const result = runSmoke(flags);
    assert.notEqual(result.status, 0, JSON.stringify(flags));
    assert.deepEqual(result.screenshot, png);
  }
});

for (const mode of ['badcritical', 'badname', 'badreserved', 'noncontiguous', 'badmetadata', 'duplicate-meta', 'late-meta']) {
  test(`Android screenshot chunk grammar rejects persistent ${mode} even with correct CRCs`, posix, () => {
    const result = runSmoke({ captures: [mode], stale: true });
    assert.notEqual(result.status, 0, mode);
    assert.equal(result.attempts, 3);
    assert.deepEqual(result.sleeps, ['1', '1']);
    assert.equal(result.screenshot, undefined);
    assert.ok(result.crashLog);
    assert.match(result.stderr, /invalid PNG/i);
  });
}

test('Android screenshot chunk grammar permits expected color metadata and consecutive split IDAT', posix, () => {
  const result = runSmoke({ captures: ['valid-meta-split'] });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.attempts, 1);
  assert.deepEqual(result.screenshot, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAAXNSR0IArs4c6QAAAANzQklUCAgI2+FP4AAAAAVJREFUeJxjaGjWZNFnAAAAB0lEQVRoAAADBAGBZxdcYwAAAABJRU5ErkJggg==', 'base64'));
});

test('Distribution requires real Bedside foreground before and after screenshot', posix, () => {
  for (const hierarchies of [['anr', 'good'], ['good', 'anr'], ['mixed', 'good'], ['good', 'foreign'], ['missing-anchors', 'good']]) {
    const result = runSmoke({ hierarchies });
    assert.notEqual(result.status, 0, JSON.stringify(hierarchies));
    assert.deepEqual(result.screenshot, png);
    assert.ok(result.hierarchy && result.afterHierarchy && result.crashLog);
    assert.match(result.stderr, /Invalid distribution hierarchy/);
    if (hierarchies.includes('anr')) assert.match(result.stderr, /Pixel Launcher ANR/);
    assert.match(result.adbLog, /pidof/);
    assert.equal(result.attempts, 1);
  }
});

test('Distribution rejects invalid hierarchy without stale evidence or skipped crash diagnostics', posix, () => {
  for (const mode of ['empty', 'malformed', 'doctype', 'oversize', 'dump-fail', 'pull-fail']) {
    const result = runSmoke({ hierarchies: [mode, 'good'], staleHierarchy: true });
    assert.notEqual(result.status, 0, mode);
    assert.deepEqual(result.screenshot, png);
    assert.ok(result.afterHierarchy && result.crashLog);
    assert.match(result.adbLog, /pidof/);
    if (mode.endsWith('-fail')) assert.equal(result.hierarchy, undefined, mode);
    else assert.ok(result.hierarchy);
  }
});

test('System overlay cannot disguise failed instrumentation or trigger popup dismissal', posix, () => {
  const result = runSmoke({ hierarchies: ['anr', 'anr'], testStatus: 7 });
  assert.equal(result.status, 7);
  assert.match(result.stderr, /Pixel Launcher ANR/);
  assert.ok(result.hierarchy && result.afterHierarchy && result.crashLog);
  assert.deepEqual(result.screenshot, png);
  assert.doesNotMatch(result.adbLog, /input|keyevent|am force-stop com.google/);
});

test('Valid dual hierarchy evidence and screenshot are all required', posix, () => {
  const result = runSmoke();
  assert.equal(result.status, 0, result.stderr);
  assert.ok(result.hierarchy && result.afterHierarchy && result.crashLog);
  assert.deepEqual(result.screenshot, png);
  assert.match(result.stdout, /Verified Bedside distribution hierarchy \(before-screenshot\)/);
  assert.match(result.stdout, /Verified Bedside distribution hierarchy \(after-screenshot\)/);
});
