param(
    [Parameter(Mandatory = $true)][ValidateSet('Firefox', 'Zen')][string]$Browser,
    [Parameter(Mandatory = $true)][string]$Installer,
    [Parameter(Mandatory = $true)][string]$EvidenceDirectory
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'This browser/installer integration harness needs a disposable Windows CI runner.'
}
$target = Join-Path (Resolve-Path -LiteralPath $env:RUNNER_TEMP).ProviderPath "Bedside $Browser host João"
if (Test-Path -LiteralPath $target) { throw 'Browser harness target must be fresh.' }
$probe = Join-Path (New-Item -Path $EvidenceDirectory -ItemType Directory -Force).FullName "$Browser-bridge"
$pipe = $null
try {
    $setup = Start-Process -FilePath (Resolve-Path -LiteralPath $Installer).ProviderPath -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', ('/DIR="' + $target + '"')) -WindowStyle Hidden -Wait -PassThru
    if ($setup.ExitCode -ne 0) { throw 'Bedside browser test installation failed.' }
    $harness = Join-Path $env:GITHUB_WORKSPACE 'windows/BedsideRemote.IntegrationTests/bin/Release/net10.0-windows10.0.19041.0/BedsideRemote.IntegrationTests.dll'
    $pipe = Start-Process -FilePath 'dotnet.exe' -ArgumentList @(('"' + $harness + '"'), '--wait-browser-handshake', ('"' + $probe + '"')) -WindowStyle Hidden -PassThru
    $until = [DateTime]::UtcNow.AddSeconds(12)
    while (-not (Test-Path -LiteralPath "$probe.ready") -and [DateTime]::UtcNow -lt $until -and -not $pipe.HasExited) { Start-Sleep -Milliseconds 250 }
    if (-not (Test-Path -LiteralPath "$probe.ready")) { throw 'Handshake fixture did not start.' }
    $script = Join-Path $PSScriptRoot 'firefox-consent-smoke.ps1'
    if ($Browser -eq 'Firefox') {
        powershell.exe -NoProfile -File $script -Browser Firefox -FirefoxHandoffFile (Join-Path $target 'firefox-setup.html') -EvidenceDirectory "$EvidenceDirectory"
    } else {
        powershell.exe -NoProfile -File $script -Browser Zen -EvidenceDirectory "$EvidenceDirectory"
    }
    if ($LASTEXITCODE -ne 0) { throw "$Browser companion consent or native messaging failed." }
} finally {
    if ($pipe -and -not $pipe.HasExited) { $pipe.Kill() }
    $uninstall = Join-Path $target 'unins000.exe'
    if (Test-Path -LiteralPath $uninstall) {
        $removed = Start-Process -FilePath $uninstall -ArgumentList @('/VERYSILENT', '/NORESTART') -WindowStyle Hidden -Wait -PassThru
        if ($removed.ExitCode -ne 0) { throw 'Browser test uninstall failed.' }
    }
}
