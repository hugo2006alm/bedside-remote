#ifndef FixtureDir
  #error "Supply a throwaway fixture directory."
#endif
[Setup]
AppName=Bedside Browser Route Smoke
AppVersion=1.0
DefaultDirName={tmp}\BedsideRouteSmokeNoInstall
CreateAppDir=no
Uninstallable=no
PrivilegesRequired=lowest
OutputDir={#FixtureDir}
OutputBaseFilename=bedside-browser-route-smoke
DisableWelcomePage=yes
DisableReadyPage=yes
[Code]
#include "browser-handoff.iss"

procedure CurStepChanged(CurStep: TSetupStep);
var
  ResultCode: Integer;
  Store, Mozilla, Xpi: String;
begin
  if CurStep <> ssPostInstall then exit;
  Xpi := 'https://github.com/hugo2006alm/bedside-remote/releases/download/v0.6.1-alpha.1/bedside-remote-extension-v0.6.1-alpha.1.xpi';
  Store := BrowserAddOnUrl('Microsoft Edge', 'abcdefghijklmnopabcdefghijklmnop', 'not-used.html', Xpi);
  Mozilla := BrowserAddOnUrl('Zen', 'abcdefghijklmnopabcdefghijklmnop', 'not-used.html', Xpi);
  if not OpenBrowserAddOn('Microsoft Edge', '{#FixtureDir}\edge-default\msedge.exe', Store, True, ResultCode) then
    RaiseException('Default Netflix PWA route failed.');
  if not OpenBrowserAddOn('Microsoft Edge', '{#FixtureDir}\edge-other\msedge.exe', Store, False, ResultCode) then
    RaiseException('Normal Edge route failed.');
  if not OpenBrowserAddOn('Zen', '{#FixtureDir}\zen\zen.exe', Mozilla, True, ResultCode) then
    RaiseException('Zen route failed.');
end;
