#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef PublishDir
  #define PublishDir "..\..\artifacts\windows"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\artifacts"
#endif
#ifndef BrowserCompanionTag
  #define BrowserCompanionTag ""
#endif
[Setup]
AppId={{6036D5F6-3B81-41FC-9943-C6E98D1855D8}
AppName=Bedside Remote
AppVersion={#AppVersion}
AppPublisher=hugo2006alm
AppPublisherURL=https://github.com/hugo2006alm/bedside-remote
DefaultDirName={localappdata}\Programs\Bedside Remote
DefaultGroupName=Bedside Remote
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=bedside-remote-windows-x64-v{#AppVersion}-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\BedsideRemote.Agent\Assets\AppIcon.ico
CloseApplications=yes
CloseApplicationsFilter=BedsideRemote.exe
RestartApplications=no
UsePreviousTasks=no
UninstallDisplayIcon={app}\BedsideRemote.exe
[Tasks]
Name: "startup"; Description: "Start Bedside Remote in the tray after Windows sign-in"; GroupDescription: "First installation only:"; Flags: unchecked; Check: CanConfigureStartup
[Files]
Source: "firefox-setup.html"; Flags: dontcopy
Source: "..\..\browser-extension\config\edge-store-id.txt"; Flags: dontcopy
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\Bedside Remote"; Filename: "{app}\BedsideRemote.exe"
Name: "{group}\Uninstall Bedside Remote"; Filename: "{uninstallexe}"
[Registry]
Root: HKCU; Subkey: "Software\Mozilla\NativeMessagingHosts\com.bedside.remote"; ValueType: string; ValueData: "{app}\native-host.json"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Microsoft\Edge\NativeMessagingHosts\com.bedside.remote"; ValueType: string; ValueData: "{app}\native-host-edge.json"; Flags: uninsdeletekey; Check: HasEdgeStore
[Run]
Filename: "{app}\BedsideRemote.exe"; Description: "Open Bedside Remote"; Flags: nowait postinstall skipifsilent
[UninstallDelete]
Type: files; Name: "{app}\native-host.json"
Type: files; Name: "{app}\native-host-edge.json"
Type: files; Name: "{app}\firefox-setup.html"
[Code]
const
  CompanionTag = '{#BrowserCompanionTag}';
  EdgeHostKey = 'Software\Microsoft\Edge\NativeMessagingHosts\com.bedside.remote';
  LegacyRunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  BrowserAppPaths = 'Software\Microsoft\Windows\CurrentVersion\App Paths\';
  SoftwareUninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6036D5F6-3B81-41FC-9943-C6E98D1855D8}_is1';

var
  CanSetStartup: Boolean;
  BrowserPage: TInputOptionWizardPage;
  EdgeStoreId: String;
  EdgeIdentityRead: Boolean;
  CompanionButton: TNewButton;
  BrowserPath: array[0..2] of String;
  BrowserName: array[0..2] of String;
  AddOnOpened: array[0..2] of Boolean;

function HasEdgeStore(): Boolean;
var
  Lines: TArrayOfString;
  Line, Index: Integer;
  Value: String;
begin
  if not EdgeIdentityRead then begin
    EdgeIdentityRead := True;
    ExtractTemporaryFile('edge-store-id.txt');
    if not LoadStringsFromFile(ExpandConstant('{tmp}\edge-store-id.txt'), Lines) then
      RaiseException('Could not read the Edge Add-ons identity.');
    for Line := 0 to GetArrayLength(Lines) - 1 do begin
      Value := Trim(Lines[Line]);
      if (Value <> '') and (Copy(Value, 1, 1) <> '#') then begin
        if (EdgeStoreId <> '') or (Length(Value) <> 32) then
          RaiseException('Invalid Edge Add-ons identity.');
        for Index := 1 to 32 do
          if (Value[Index] < 'a') or (Value[Index] > 'p') then
            RaiseException('Invalid Edge Add-ons identity.');
        EdgeStoreId := Value;
      end;
    end;
  end;
  Result := EdgeStoreId <> '';
end;

function InitializeSetup(): Boolean;
begin
  CanSetStartup := not RegKeyExists(HKCU, SoftwareUninstallKey)
    and not RegValueExists(HKCU, LegacyRunKey, 'BedsideRemote')
    and not FileExists(ExpandConstant('{localappdata}\BedsideRemote\settings.json'));
  Result := True;
end;

function CanConfigureStartup(): Boolean;
begin
  Result := CanSetStartup;
end;

function IsBrowserExecutable(const FileName, BaseName: String): Boolean;
begin
  { Neither the command line nor the default URL handler comes from the registry. }
  Result := (Length(FileName) > 3) and (FileName[2] = ':') and (FileName[3] = '\')
    and (Pos('"', FileName) = 0) and (CompareText(ExtractFileName(FileName), BaseName) = 0)
    and FileExists(FileName);
end;

function InstalledBrowser(const BaseName, FolderName: String): String;
var
  Candidate: String;
begin
  Result := '';
  if RegQueryStringValue(HKCU, BrowserAppPaths + BaseName, '', Candidate)
    and IsBrowserExecutable(Candidate, BaseName) then begin
    Result := Candidate;
    exit;
  end;
  if RegQueryStringValue(HKLM, BrowserAppPaths + BaseName, '', Candidate)
    and IsBrowserExecutable(Candidate, BaseName) then begin
    Result := Candidate;
    exit;
  end;
  Candidate := ExpandConstant('{autopf}\' + FolderName + '\' + BaseName);
  if IsBrowserExecutable(Candidate, BaseName) then begin
    Result := Candidate;
    exit;
  end;
  Candidate := ExpandConstant('{commonpf32}\' + FolderName + '\' + BaseName);
  if IsBrowserExecutable(Candidate, BaseName) then begin
    Result := Candidate;
    exit;
  end;
  Candidate := ExpandConstant('{localappdata}\Programs\' + FolderName + '\' + BaseName);
  if IsBrowserExecutable(Candidate, BaseName) then
    Result := Candidate;
end;

procedure AddBrowser(const Name, Path: String);
var
  Index: Integer;
begin
  if Path = '' then exit;
  Index := BrowserPage.Add('Add video controls to ' + Name);
  BrowserName[Index] := Name;
  BrowserPath[Index] := Path;
end;

function CompanionUrl(): String;
begin
  Result := 'https://github.com/hugo2006alm/bedside-remote/releases/download/' + CompanionTag
    + '/bedside-remote-extension-' + CompanionTag + '.xpi';
end;

procedure PrepareFirefoxHandoff();
var
  Lines: TArrayOfString;
  Line: Integer;
  Replacements: Integer;
  Text: String;
begin
  ExtractTemporaryFile('firefox-setup.html');
  if not LoadStringsFromFile(ExpandConstant('{tmp}\firefox-setup.html'), Lines) then
    RaiseException('Could not read the Firefox setup page.');
  Replacements := 0;
  for Line := 0 to GetArrayLength(Lines) - 1 do begin
    Text := Lines[Line];
    Replacements := Replacements + StringChangeEx(Text, '@BEDSIDE_SIGNED_XPI@', CompanionUrl(), True);
    Lines[Line] := Text;
  end;
  if (Replacements <> 1) or not SaveStringsToUTF8FileWithoutBOM(ExpandConstant('{app}\firefox-setup.html'), Lines, False) then
    RaiseException('Could not prepare the signed Firefox setup page.');
end;

procedure OpenSignedCompanion(Sender: TObject); forward;

procedure InitializeWizard();
var
  Help: String;
begin
  Help := 'The PC controls are included. Choose every browser you use for YouTube or Netflix. Each browser will ask you to confirm its signed add-on.';
  if not HasEdgeStore() then
    Help := Help + ' Microsoft Edge Add-ons approval is pending for this build.';
  BrowserPage := CreateInputOptionPage(wpSelectTasks, 'Browser video controls (optional)',
    'One setup, both video services.', Help, False, False);
  if CompanionTag <> '' then begin
    AddBrowser('Firefox', InstalledBrowser('firefox.exe', 'Mozilla Firefox'));
    AddBrowser('Zen', InstalledBrowser('zen.exe', 'Zen Browser'));
  end;
  if HasEdgeStore() then
    AddBrowser('Microsoft Edge', InstalledBrowser('msedge.exe', 'Microsoft\Edge\Application'));
  if BrowserPage.CheckListBox.Items.Count = 0 then
    BrowserPage.SubCaptionLabel.Caption := 'No supported signed add-on is available for an installed browser.';
  CompanionButton := TNewButton.Create(WizardForm);
  CompanionButton.Parent := WizardForm;
  CompanionButton.Caption := 'Open selected browser add-ons';
  CompanionButton.SetBounds(ScaleX(18), WizardForm.NextButton.Top, ScaleX(192), WizardForm.NextButton.Height);
  CompanionButton.Anchors := [akLeft, akBottom];
  CompanionButton.OnClick := @OpenSignedCompanion;
  CompanionButton.Visible := False;
end;

procedure CurPageChanged(CurPageID: Integer);
var
  Index: Integer;
  HasSelection: Boolean;
begin
  if CompanionButton = nil then exit;
  HasSelection := False;
  for Index := 0 to BrowserPage.CheckListBox.Items.Count - 1 do
    HasSelection := HasSelection or BrowserPage.Values[Index];
  CompanionButton.Visible := (CurPageID = wpFinished) and HasSelection;
  if CompanionButton.Visible then
    WizardForm.FinishedLabel.Caption := 'The PC app and bridge are installed. Confirm Add in each selected browser. Finish can open the pages for you, without changing your default browser. In Firefox, first use the signed link on the setup page.';
end;

#include "browser-handoff.iss"

function NetflixUsesDefaultEdgeProfile(): Boolean;
begin
  { The Windows Store Netflix PWA shares Edge's profile-specific extensions.
    A known app directory is sufficient. Do not read history or preferences. }
  Result := DirExists(ExpandConstant('{localappdata}\Microsoft\Edge\User Data\Default\Web Applications\Manifest Resources\edhbnieanoeijlkpgkminebadpibapgm'));
end;

procedure OpenSignedCompanion(Sender: TObject);
var
  Index, ResultCode: Integer;
  URL, Name, Executable: String;
begin
  if WizardSilent then exit;
  for Index := 0 to BrowserPage.CheckListBox.Items.Count - 1 do begin
    if BrowserPage.Values[Index] and not AddOnOpened[Index] then begin
      Name := BrowserName[Index];
      Executable := BrowserPath[Index];
      URL := BrowserAddOnUrl(Name, EdgeStoreId, ExpandConstant('{app}\firefox-setup.html'), CompanionUrl());
      if not OpenBrowserAddOn(Name, Executable, URL, NetflixUsesDefaultEdgeProfile(), ResultCode) then begin
        Log('Could not launch ' + Name + '. System error: ' + IntToStr(ResultCode));
        MsgBox('The PC setup is complete, but Setup could not open ' + Name +
          '. Start ' + Name + ' yourself and paste this address in its bar: ' + URL, mbInformation, MB_OK);
      end else
        AddOnOpened[Index] := True;
    end;
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  if (CurPageID = wpFinished) and (CompanionButton <> nil) and CompanionButton.Visible then
    OpenSignedCompanion(CompanionButton);
  Result := True;
end;

function JsonPath(Value: String): String;
begin
  StringChangeEx(Value, '\', '\\', True);
  StringChangeEx(Value, '"', '\"', True);
  Result := Value;
end;
procedure CurStepChanged(CurStep: TSetupStep);
var
  Manifest, OldEdgeManifest: String;
  Lines: TArrayOfString;
  ResultCode: Integer;
begin
  if CurStep = ssPostInstall then begin
    Manifest := '{"name":"com.bedside.remote","description":"Bedside Remote browser bridge","path":"' + JsonPath(ExpandConstant('{app}\BedsideRemote.exe')) + '","type":"stdio","allowed_extensions":["bedside-remote@hugo2006alm"]}';
    SetArrayLength(Lines, 1);
    Lines[0] := Manifest;
    if not SaveStringsToUTF8FileWithoutBOM(ExpandConstant('{app}\native-host.json'), Lines, False) then
      RaiseException('Could not register the browser integration manifest.');
    if HasEdgeStore() then begin
      Lines[0] := '{"name":"com.bedside.remote","description":"Bedside Remote Edge bridge","path":"' + JsonPath(ExpandConstant('{app}\BedsideRemote.exe')) + '","type":"stdio","allowed_origins":["chrome-extension://' + EdgeStoreId + '/"]}';
      if not SaveStringsToUTF8FileWithoutBOM(ExpandConstant('{app}\native-host-edge.json'), Lines, False) then
        RaiseException('Could not register the Edge integration manifest.');
    end else if RegQueryStringValue(HKCU, EdgeHostKey, '', OldEdgeManifest) and
      (CompareText(OldEdgeManifest, ExpandConstant('{app}\native-host-edge.json')) = 0) then begin
      { An older prerelease registered its developer origin. Do not retain it. }
      RegDeleteValue(HKCU, EdgeHostKey, '');
      RegDeleteKeyIfEmpty(HKCU, EdgeHostKey);
      DeleteFile(OldEdgeManifest);
    end;
    if CompanionTag <> '' then PrepareFirefoxHandoff();
    if CanSetStartup and WizardIsTaskSelected('startup') then begin
      if not ExecAsOriginalUser(ExpandConstant('{app}\BedsideRemote.exe'), '--setup-enable-startup',
        '', SW_HIDE, ewWaitUntilTerminated, ResultCode) or (ResultCode <> 0) then begin
        Log('Bedside Remote could not save startup settings. The agent installed normally.');
        if not WizardSilent then
          MsgBox('Bedside Remote is installed. Windows sign-in startup could not be saved.', mbInformation, MB_OK);
      end;
    end;
  end;
end;
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'BedsideRemote');
end;
