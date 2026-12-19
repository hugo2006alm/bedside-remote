param(
    [Parameter(Mandatory = $true)][string]$Installer,
    [Parameter(Mandatory = $true)][string]$InstallDirectory,
    [string]$ExpectedExecutableSha256,
    [string]$PreviousInstaller
)
$ErrorActionPreference = 'Stop'
$setupPath = (Resolve-Path -LiteralPath $Installer).Path
$smokePath = [IO.Path]::GetFullPath($InstallDirectory)
$hostKey = 'HKCU:\Software\Mozilla\NativeMessagingHosts\com.bedside.remote'
$edgeHostKey = 'HKCU:\Software\Microsoft\Edge\NativeMessagingHosts\com.bedside.remote'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6036D5F6-3B81-41FC-9943-C6E98D1855D8}_is1'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
function Get-AgentRunEntry {
    if (Test-Path -LiteralPath $runKey) { (Get-Item -LiteralPath $runKey).GetValue('BedsideRemote') }
}
if ((Get-AgentRunEntry) -or (Test-Path -LiteralPath $hostKey) -or (Test-Path -LiteralPath $edgeHostKey) -or (Test-Path -LiteralPath $uninstallKey) -or (Test-Path -LiteralPath $smokePath)) {
    throw 'An existing installation, native registration or target directory is present. Refusing to overwrite it.'
}
$dataDirectory = Join-Path $env:LOCALAPPDATA 'BedsideRemote'
$dataExisted = Test-Path -LiteralPath $dataDirectory
$settingsPath = Join-Path $dataDirectory 'settings.json'
$paired = Join-Path $dataDirectory 'devices.dpapi'
$identity = Join-Path $dataDirectory 'identity.dpapi'
if ((Test-Path -LiteralPath $settingsPath) -or (Test-Path -LiteralPath $paired) -or (Test-Path -LiteralPath $identity)) { throw 'Existing Bedside settings detected. The installer acceptance test requires an isolated disposable Windows user.' }
New-Item -ItemType Directory -Force -Path $dataDirectory | Out-Null
$sentinel = Join-Path $dataDirectory ('installer-smoke-' + [Guid]::NewGuid().ToString('N') + '.txt')
Set-Content -LiteralPath $sentinel -Value 'Preserve data through installation, upgrade and uninstall.' -Encoding utf8
$uninstaller = Join-Path $smokePath 'unins000.exe'
$uninstalled = $false
function Invoke-Silent([string]$Executable, [string[]]$Arguments) {
    $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WindowStyle Hidden -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Installer returned $($process.ExitCode)." }
}
$flags = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', ('/DIR="' + $smokePath + '"'))
try {
    Invoke-Silent $setupPath ($flags + '/TASKS=startup')
    $saved = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
    $runCommand = '"' + (Join-Path $smokePath 'BedsideRemote.exe') + '" --startup'
    if ($saved.startup -ne $true -or $saved.startMinimized -ne $true -or (Get-AgentRunEntry) -cne $runCommand) {
        throw 'Fresh opt-in did not register the agent at sign-in or save tray startup settings.'
    }
    # The exact startup helper must not overwrite data while an agent instance is active.
    $settingsCheck = "$settingsPath.setup-smoke-hold"
    Move-Item -LiteralPath $settingsPath -Destination $settingsCheck
    $identityUser = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $agentMutex = [Threading.Mutex]::new($true, "Local\BedsideRemote-$($identityUser.User.Value)")
    try {
        Invoke-Silent (Join-Path $smokePath 'BedsideRemote.exe') @('--setup-enable-startup')
        if ((Test-Path -LiteralPath $settingsPath) -or (Get-AgentRunEntry) -cne $runCommand) { throw 'Startup helper interfered with a running agent.' }
    } finally {
        $agentMutex.ReleaseMutex()
        $agentMutex.Dispose()
        $identityUser.Dispose()
        Move-Item -LiteralPath $settingsCheck -Destination $settingsPath -Force
    }
    # Opaque stand-ins for existing device data. Setup must never parse or touch these files.
    $fixtures = @{$paired = 'paired-fixture-preserved'; $identity = 'identity-fixture-preserved'}
    foreach ($item in $fixtures.GetEnumerator()) { Set-Content -LiteralPath $item.Key -Value $item.Value -Encoding utf8NoBOM }
    # Emulate an existing custom port and login preference. Upgrades must not overwrite them.
    $saved.port = 18765
    $saved.startMinimized = $false
    $saved | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding utf8NoBOM
    $settingsHash = (Get-FileHash -LiteralPath $settingsPath).Hash
    if ($PreviousInstaller) {
        Invoke-Silent $uninstaller @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')
        if ((Get-AgentRunEntry) -or (Get-FileHash -LiteralPath $settingsPath).Hash -cne $settingsHash) { throw 'Uninstall changed retained data.' }
        Invoke-Silent (Resolve-Path -LiteralPath $PreviousInstaller).ProviderPath $flags
        if ((Get-FileHash -LiteralPath $settingsPath).Hash -cne $settingsHash) { throw 'Previous installer changed existing data.' }
        New-Item -Path $runKey -Force | Out-Null
        New-ItemProperty -Path $runKey -Name 'BedsideRemote' -Value $runCommand -PropertyType String -Force | Out-Null
    }
    for ($pass = 0; $pass -lt 2; $pass++) {
        Invoke-Silent $setupPath ($flags + '/TASKS=startup')
        if ((Get-FileHash -LiteralPath $settingsPath).Hash -cne $settingsHash -or (Get-AgentRunEntry) -cne $runCommand) {
            throw 'Upgrade or repair changed existing settings or login registration.'
        }
        $manifestPath = Join-Path $smokePath 'native-host.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding utf8 | ConvertFrom-Json
        if ($manifest.path -ne (Join-Path $smokePath 'BedsideRemote.exe')) { throw 'Native manifest path is incorrect or Unicode was corrupted.' }
        if ($ExpectedExecutableSha256 -and (Get-FileHash -LiteralPath $manifest.path).Hash -ne $ExpectedExecutableSha256) { throw 'Installed agent differs from the verified packaging input.' }
        if ((Get-Content -LiteralPath (Join-Path $smokePath 'LICENSE.txt') -Raw) -notmatch 'Copyright \(c\) 2026 hugo2006alm') { throw 'The installed project license or owner attribution is missing.' }
        if ($manifest.allowed_extensions.Count -ne 1 -or $manifest.allowed_extensions[0] -ne 'bedside-remote@hugo2006alm') { throw 'Native extension allowlist is incorrect.' }
        foreach ($notice in @('licenses/Haukcode.Mdns/LICENSE', 'licenses/dotnet-runtime/THIRD-PARTY-NOTICES.TXT', 'licenses/aspnetcore-runtime/THIRD-PARTY-NOTICES.TXT', 'licenses/windowsdesktop-runtime/LICENSE')) {
            $noticePath = Join-Path $smokePath $notice
            if (-not (Test-Path -LiteralPath $noticePath) -or (Get-Item -LiteralPath $noticePath).Length -eq 0) { throw "Installed third-party notice is missing: $notice" }
        }
        if ((Get-Item -LiteralPath $hostKey).GetValue('') -ne $manifestPath) { throw 'Current-user native host registration is incorrect.' }
        $edgeManifestPath = Join-Path $smokePath 'native-host-edge.json'
        $storeIds = @(Get-Content -LiteralPath (Join-Path $smokePath 'edge-store-id.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
        if ($storeIds.Count -gt 0) {
            if ($storeIds.Count -ne 1 -or $storeIds[0] -cnotmatch '^[a-p]{32}$') { throw 'Invalid Edge Add-ons ID.' }
            $edgeManifest = Get-Content -LiteralPath $edgeManifestPath -Raw -Encoding utf8 | ConvertFrom-Json
            if ($edgeManifest.path -ne (Join-Path $smokePath 'BedsideRemote.exe') -or $edgeManifest.allowed_origins.Count -ne 1 -or $edgeManifest.allowed_origins[0] -cne "chrome-extension://$($storeIds[0])/") { throw 'Edge native manifest or store origin allowlist is incorrect.' }
            if ((Get-Item -LiteralPath $edgeHostKey).GetValue('') -ne $edgeManifestPath) { throw 'Edge native host registration is incorrect.' }
        } elseif ((Test-Path -LiteralPath $edgeManifestPath) -or (Test-Path -LiteralPath $edgeHostKey)) {
            throw 'An unpublished Edge add-on must not leave a developer bridge installed.'
        }
        if (-not (Test-Path -LiteralPath $sentinel)) { throw 'Installation or upgrade removed app data.' }
        foreach ($item in $fixtures.GetEnumerator()) {
            if ((Get-Content -LiteralPath $item.Key -Raw).Trim() -cne $item.Value) { throw 'Install or upgrade altered opaque pairing data.' }
        }
    }
    Invoke-Silent $uninstaller @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')
    $uninstalled = $true
    if (Test-Path -LiteralPath $hostKey) { throw 'Uninstall did not remove native host registration.' }
    if (Test-Path -LiteralPath $edgeHostKey) { throw 'Uninstall did not remove Edge native host registration.' }
    if ((Get-AgentRunEntry) -or -not (Test-Path -LiteralPath $sentinel) -or (Get-FileHash -LiteralPath $settingsPath).Hash -cne $settingsHash) {
        throw 'Uninstall left the login entry or removed saved data.'
    }
    foreach ($item in $fixtures.GetEnumerator()) {
        if ((Get-Content -LiteralPath $item.Key -Raw).Trim() -cne $item.Value) { throw 'Uninstall altered opaque pairing data.' }
    }
    Write-Output 'PASS: per-user setup, opt-in tray startup, signed-distribution native bridge registration, upgrade/repair, uninstall and data preservation.'
}
finally {
    if (-not $uninstalled -and (Test-Path -LiteralPath $uninstaller)) { Invoke-Silent $uninstaller @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') }
    Remove-Item -LiteralPath $sentinel -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $settingsPath,$paired,$identity -ErrorAction SilentlyContinue
    if (-not $dataExisted -and (Get-ChildItem -LiteralPath $dataDirectory -Force | Measure-Object).Count -eq 0) { Remove-Item -LiteralPath $dataDirectory }
}
