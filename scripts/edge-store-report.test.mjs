import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('Edge release gate ties approval to the pinned store identity and exact extension inputs', () => {
  const root = mkdtempSync(join(tmpdir(), 'bedside-edge-approval-'));
  const put = (path, body) => writeFileSync(join(root, path), body);
  const git = (...args) => execFileSync('git', args, { cwd: root });
  const report = () => JSON.parse(execFileSync(process.execPath, [join(root, 'scripts', 'edge-store-report.mjs')], { encoding: 'utf8' }));
  const config = file => 'browser-extension/config/' + file;
  try {
    git('init', '-q');
    for (const dir of ['scripts', 'browser-extension/config', 'browser-extension/src']) mkdirSync(join(root, dir), { recursive: true });
    put('scripts/edge-store-report.mjs', readFileSync(new URL('./edge-store-report.mjs', import.meta.url)));
    put(config('edge-identity.json'), JSON.stringify({ id: 'a'.repeat(32) }));
    put(config('edge-store-id.txt'), '# Pending\n');
    put(config('edge-store-approval.json'), 'null');
    const source = 'browser-extension/src/content.ts';
    put(source, '// Old\n');
    git('add', '--', source);
    const before = report();
    assert.equal(before.signed, false);
    const id = 'b'.repeat(32);
    put(config('edge-store-id.txt'), id);
    assert.equal(report().signed, false, 'Valid format is not evidence of certification');
    put(config('edge-store-approval.json'), JSON.stringify({ extensionId: id, version: '0.6.1', inputSha256: before.inputSha256 }));
    const certified = report();
    assert.equal(certified.signed, true);
    assert.ok(certified.storeUrl.endsWith('/' + id));
    put(source, '// Changed\n');
    assert.equal(report().signed, false, 'New extension code requires fresh store approval');
    put(config('edge-store-id.txt'), 'a'.repeat(32));
    assert.throws(report, /Invalid Edge Add-ons extension ID/);
  } finally { rmSync(root, { recursive: true, force: true }); }
});
