import { test } from 'node:test';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('consent polling recognizes only stale UI Automation object errors', () => {
  execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-File',
    fileURLToPath(new URL('./windows-consent-errors.test.ps1', import.meta.url))], { stdio: 'pipe' });
});
