import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8');
const setup = read('windows/installer/bedside-remote.iss');
const storeId = 'njonmppkkahpicnhbalebjbfngjfbcli';
const development = JSON.parse(read('browser-extension/config/edge-identity.json'));
const origins = [`chrome-extension://${storeId}/`, development.origin];

test('installer, repair and executable authorize the same two exact Edge identities', () => {
  const manifest = setup.match(/"allowed_origins":(\[[^\]]+\])/);
  assert.ok(manifest);
  assert.deepEqual(JSON.parse(manifest[1]), origins);
  const repair = read('scripts/repair-browser-integration.ps1').match(/allowed_origins = @\(([^)]+)\)/);
  assert.ok(repair);
  assert.deepEqual([...repair[1].matchAll(/'([^']+)'/g)].map(match => match[1]), origins);
  const bridge = read('windows/BedsideRemote.Agent/NativeBridge.cs');
  assert.deepEqual([...bridge.matchAll(/public const string Edge(?:Development)?Origin = "([^"]+)";/g)].map(match => match[1]), origins);
  assert.match(bridge, /args\[0\] != EdgeOrigin && args\[0\] != EdgeDevelopmentOrigin/);
});

test('unified setup offers multiple explicit browser choices and only official install destinations', () => {
  assert.match(setup, /CreateInputOptionPage\(wpSelectTasks,[\s\S]*?Help, False, False\);/);
  assert.match(setup, /if CompanionTag <> '' then begin\s+AddBrowser\('Firefox',[^\n]+\n\s+AddBrowser\('Zen',[^\n]+\n\s+end;\s+AddBrowser\('Edge',/);
  assert.match(setup, /if WizardSilent or \(BrowserPage = nil\) then exit;/);
  assert.match(setup, /for Index := 0 to BrowserPage\.CheckListBox\.Items\.Count - 1 do begin\s+if BrowserPage\.Values\[Index\] then begin/);
  assert.ok(setup.includes(`EdgeStoreUrl = 'https://microsoftedge.microsoft.com/addons/detail/${storeId}';`));
  assert.match(setup, /Params := '--profile-directory="Default" --new-tab "' \+ URL \+ '"';/);
  assert.match(setup, /ExecAsOriginalUser\(BrowserPath\[Index\], Params/);
  assert.doesNotMatch(setup, /ExtensionInstallForcelist|ExtensionSettings|--load-extension|--disable-extensions|--make-default-browser|Software\\Policies/);
});
