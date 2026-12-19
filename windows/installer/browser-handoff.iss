function BrowserAddOnUrl(const Name, StoreId, FirefoxHelp, MozillaXpi: String): String;
begin
  if Name = 'Microsoft Edge' then begin
    if StoreId = '' then RaiseException('The Edge Add-ons listing is not available.');
    Result := 'https://microsoftedge.microsoft.com/addons/detail/bedside-remote/' + StoreId;
  end else if Name = 'Firefox' then Result := FirefoxHelp
  else Result := MozillaXpi;
end;

function BrowserArguments(const Name, URL: String; NetflixInDefaultProfile: Boolean): String;
begin
  if Name <> 'Microsoft Edge' then begin
    Result := '-new-tab "' + URL + '"';
    exit;
  end;
  Result := '--new-window ';
  if NetflixInDefaultProfile then Result := Result + '--profile-directory=Default ';
  Result := Result + '"' + URL + '"';
end;

function OpenBrowserAddOn(const Name, Executable, URL: String; NetflixInDefaultProfile: Boolean; var ResultCode: Integer): Boolean;
begin
  { Starting a browser EXE is intentional. ShellExec on an HTTPS URL would
    use the system default instead of the browser the user selected. }
  Result := ExecAsOriginalUser(Executable, BrowserArguments(Name, URL, NetflixInDefaultProfile), '', SW_SHOWNORMAL, ewNoWait, ResultCode);
end;
