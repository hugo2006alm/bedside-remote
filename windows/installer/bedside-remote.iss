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
  if CompanionTag = '' then exit;
  Help := 'The PC controls are included. Add the signed companion only in the browser you use for videos. '
    + 'That browser will ask you to approve it. Edge has no signed store version and is not modified.';
  BrowserPage := CreateInputOptionPage(wpSelectTasks, 'Browser video controls (optional)',
    'One installer. Only the browser you choose.', Help, True, False);
  BrowserPage.Add('Skip browser controls');
  AddBrowser('Firefox', InstalledBrowser('firefox.exe', 'Mozilla Firefox'));
  AddBrowser('Zen', InstalledBrowser('zen.exe', 'Zen Browser'));
  if BrowserPage.CheckListBox.Items.Count = 1 then
    BrowserPage.SubCaptionLabel.Caption := 'No supported Firefox or Zen installation was found.';
  BrowserPage.SelectedValueIndex := 0;
  CompanionButton := TNewButton.Create(WizardForm);
  CompanionButton.Parent := WizardForm;
  CompanionButton.Caption := 'Open signed browser add-on';
  CompanionButton.SetBounds(ScaleX(18), WizardForm.NextButton.Top, ScaleX(192), WizardForm.NextButton.Height);
  CompanionButton.Anchors := [akLeft, akBottom];
  CompanionButton.OnClick := @OpenSignedCompanion;
  CompanionButton.Visible := False;
end;

function SelectedBrowser(): Integer;
begin
  Result := 0;
  if BrowserPage <> nil then Result := BrowserPage.SelectedValueIndex;
end;

procedure CurPageChanged(CurPageID: Integer);
var
  Index: Integer;
begin
  if CompanionButton = nil then exit;
  Index := SelectedBrowser();
  CompanionButton.Visible := (CurPageID = wpFinished) and (Index > 0);
  if CompanionButton.Visible then begin
    if BrowserName[Index] = 'Firefox' then
      WizardForm.FinishedLabel.Caption := 'Bedside Remote and its PC bridge are installed. Open the Firefox add-on page below, use its signed link, then confirm in Firefox. If you see a welcome screen, finish it first.'
    else
      WizardForm.FinishedLabel.Caption := 'Bedside Remote and its PC bridge are installed. Open the signed add-on below, then choose Add in '
        + BrowserName[Index] + '. If the browser shows a welcome screen first, finish it and use the same button again before you close Setup.';
  end;
end;

procedure OpenSignedCompanion(Sender: TObject);
var
  Index, ResultCode: Integer;
  URL: String;
begin
  if WizardSilent then exit;
  Index := SelectedBrowser();
  if Index <= 0 then exit;
  if BrowserName[Index] = 'Firefox' then
    URL := ExpandConstant('{app}\firefox-setup.html')
  else URL := CompanionUrl();
  if not ExecAsOriginalUser(BrowserPath[Index], '-new-tab "' + URL + '"', '', SW_SHOWNORMAL, ewNoWait, ResultCode) then begin
    Log('Could not launch the selected browser. System error: ' + IntToStr(ResultCode));
    MsgBox('The PC setup is complete, but Setup could not open ' + BrowserName[Index] +
      '. The signed companion is available in the matching Bedside Remote release.', mbInformation, MB_OK);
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
    Lines[0] := '{"name":"com.bedside.remote","description":"Bedside Remote Edge bridge","path":"' + JsonPath(ExpandConstant('{app}\BedsideRemote.exe')) + '","type":"stdio","allowed_origins":["chrome-extension://lggdbmfkngfahhnmmibhmefgfgkgngkf/"]}';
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
