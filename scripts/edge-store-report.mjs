import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const read = file => readFileSync(new URL(file, root));
const inputs = execFileSync('git', ['ls-files', '-z', '--', 'browser-extension/src', 'browser-extension/static',
  'browser-extension/scripts/build.mjs', 'browser-extension/package.json', 'browser-extension/package-lock.json',
  'android/app/src/main/res/font', 'android/app/src/main/assets/licenses/*-OFL.txt', 'LICENSE'],
{ cwd: fileURLToPath(root), encoding: 'utf8' }).split('\0').filter(Boolean).sort();
const hash = createHash('sha256');
for (const name of inputs) {
  const blob = read(name);
  // Git normalizes these source files to LF. Assets with binary contents are hashed as-is.
  const input = /\.(?:css|html|json|mjs|svg|ts|txt)$/.test(name) || name === 'LICENSE'
    ? Buffer.from(blob.toString('utf8').replace(/\r\n/g, '\n')) : blob;
  hash.update(name + '\0' + input.length + '\0').update(input);
}
const inputSha256 = hash.digest('hex');
if (process.argv.includes('--fingerprint')) {
  console.log(inputSha256);
} else {
  const ids = read('browser-extension/config/edge-store-id.txt').toString('utf8')
    .split('\n').map(line => line.trim()).filter(line => line && !line.startsWith('#'));
  const developmentId = JSON.parse(read('browser-extension/config/edge-identity.json')).id;
  if (ids.length > 1 || (ids[0] && (!/^[a-p]{32}$/.test(ids[0]) || ids[0] === developmentId)))
    throw new Error('Invalid Edge Add-ons extension ID.');
  const approval = JSON.parse(read('browser-extension/config/edge-store-approval.json'));
  if (approval && (!ids[0] || approval.extensionId !== ids[0] || !/^\d+\.\d+\.\d+$/.test(approval.version)
    || !/^[0-9a-f]{64}$/.test(approval.inputSha256))) throw new Error('Invalid Edge Add-ons approval metadata.');
  console.log(JSON.stringify(approval && approval.inputSha256 === inputSha256
    ? { component: 'edge', signed: true, storeUrl: 'https://microsoftedge.microsoft.com/addons/detail/bedside-remote/' + ids[0],
        version: approval.version, inputSha256 }
    : { component: 'edge', signed: false, inputSha256, reason: 'Official Edge Add-ons approval of the current companion is pending. No developer package is distributed as a release download.' }));
}
