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
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\Bedside Remote"; Filename: "{app}\BedsideRemote.exe"
Name: "{group}\Uninstall Bedside Remote"; Filename: "{uninstallexe}"
[Registry]
Root: HKCU; Subkey: "Software\Mozilla\NativeMessagingHosts\com.bedside.remote"; ValueType: string; ValueData: "{app}\native-host.json"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Microsoft\Edge\NativeMessagingHosts\com.bedside.remote"; ValueType: string; ValueData: "{app}\native-host-edge.json"; Flags: uninsdeletekey
[Run]
Filename: "{app}\BedsideRemote.exe"; Description: "Open Bedside Remote"; Flags: nowait postinstall skipifsilent
[UninstallDelete]
Type: files; Name: "{app}\native-host.json"
Type: files; Name: "{app}\native-host-edge.json"
Type: files; Name: "{app}\firefox-setup.html"
[Code]
const
  CompanionTag = '{#BrowserCompanionTag}';
  EdgeStoreUrl = 'https://microsoftedge.microsoft.com/addons/detail/njonmppkkahpicnhbalebjbfngjfbcli';
  LegacyRunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  BrowserAppPaths = 'Software\Microsoft\Windows\CurrentVersion\App Paths\';
  SoftwareUninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6036D5F6-3B81-41FC-9943-C6E98D1855D8}_is1';

var
  CanSetStartup: Boolean;
  BrowserPage: TInputOptionWizardPage;
  CompanionButton: TNewButton;
  BrowserPath: array[0..2] of String;
  BrowserName: array[0..2] of String;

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
  Help := 'The PC controls are included. Select every installed browser you use for videos. '
    + 'Use Zen or Firefox for YouTube, and Edge for the Netflix Windows app. Each browser will request your approval.';
  BrowserPage := CreateInputOptionPage(wpSelectTasks, 'Browser video controls (optional)',
    'One installer, choose multiple browsers.', Help, False, False);
  if CompanionTag <> '' then begin
    AddBrowser('Firefox', InstalledBrowser('firefox.exe', 'Mozilla Firefox'));
    AddBrowser('Zen', InstalledBrowser('zen.exe', 'Zen Browser'));
  end;
  AddBrowser('Edge', InstalledBrowser('msedge.exe', 'Microsoft\Edge\Application'));
  if BrowserPage.CheckListBox.Items.Count = 0 then
    BrowserPage.SubCaptionLabel.Caption := 'No supported browser installation was found. PC controls are still included.';
  CompanionButton := TNewButton.Create(WizardForm);
  CompanionButton.Parent := WizardForm;
  CompanionButton.Caption := 'Open selected browser add-ons';
  CompanionButton.SetBounds(ScaleX(18), WizardForm.NextButton.Top, ScaleX(216), WizardForm.NextButton.Height);
  CompanionButton.Anchors := [akLeft, akBottom];
  CompanionButton.OnClick := @OpenSignedCompanion;
  CompanionButton.Visible := False;
end;

function AnyBrowserSelected(): Boolean;
var
  Index: Integer;
begin
  Result := False;
  if BrowserPage = nil then exit;
  for Index := 0 to BrowserPage.CheckListBox.Items.Count - 1 do
    if BrowserPage.Values[Index] then Result := True;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CompanionButton = nil then exit;
  CompanionButton.Visible := (CurPageID = wpFinished) and AnyBrowserSelected();
  if CompanionButton.Visible then
    WizardForm.FinishedLabel.Caption := 'Bedside Remote and both PC bridges are installed. Open the selected add-ons below. '
      + 'Approve each browser prompt (Firefox: click its signed link first; Edge: choose Get in the Store). '
      + 'Edge opens the Default profile used by the Netflix Windows app. If a browser shows onboarding, finish it and retry.';
end;

procedure OpenSignedCompanion(Sender: TObject);
var
  Index, ResultCode: Integer;
  URL, Params: String;
begin
  if WizardSilent or (BrowserPage = nil) then exit;
  for Index := 0 to BrowserPage.CheckListBox.Items.Count - 1 do begin
    if BrowserPage.Values[Index] then begin
      if BrowserName[Index] = 'Edge' then begin
        URL := EdgeStoreUrl;
        Params := '--profile-directory="Default" --new-tab "' + URL + '"';
      end else begin
        if BrowserName[Index] = 'Firefox' then
          URL := ExpandConstant('{app}\firefox-setup.html')
        else URL := CompanionUrl();
        Params := '-new-tab "' + URL + '"';
      end;
      if not ExecAsOriginalUser(BrowserPath[Index], Params, '', SW_SHOWNORMAL, ewNoWait, ResultCode) then begin
        Log('Could not launch the selected browser. System error: ' + IntToStr(ResultCode));
        MsgBox('The PC setup is complete, but Setup could not open ' + BrowserName[Index] +
          '. Open this installation destination in that browser: ' + URL, mbInformation, MB_OK);
      end;
    end;
  end;
end;

function JsonPath(Value: String): String;
begin
  StringChangeEx(Value, '\', '\\', True);
  StringChangeEx(Value, '"', '\"', True);
  Result := Value;
end;
procedure CurStepChanged(CurStep: TSetupStep);
var
  Manifest: String;
  Lines: TArrayOfString;
  ResultCode: Integer;
begin
  if CurStep = ssPostInstall then begin
    Manifest := '{"name":"com.bedside.remote","description":"Bedside Remote browser bridge","path":"' + JsonPath(ExpandConstant('{app}\BedsideRemote.exe')) + '","type":"stdio","allowed_extensions":["bedside-remote@hugo2006alm"]}';
    SetArrayLength(Lines, 1);
    Lines[0] := Manifest;
    if not SaveStringsToUTF8FileWithoutBOM(ExpandConstant('{app}\native-host.json'), Lines, False) then
      RaiseException('Could not register the browser integration manifest.');
    Lines[0] := '{"name":"com.bedside.remote","description":"Bedside Remote Edge bridge","path":"' + JsonPath(ExpandConstant('{app}\BedsideRemote.exe')) + '","type":"stdio","allowed_origins":["chrome-extension://njonmppkkahpicnhbalebjbfngjfbcli/","chrome-extension://lggdbmfkngfahhnmmibhmefgfgkgngkf/"]}';
    if not SaveStringsToUTF8FileWithoutBOM(ExpandConstant('{app}\native-host-edge.json'), Lines, False) then
      RaiseException('Could not register the Edge integration manifest.');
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
