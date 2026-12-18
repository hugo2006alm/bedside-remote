[CmdletBinding()]
param(
    [ValidateSet('Firefox', 'Zen')][string]$Browser = 'Firefox',
    [string]$EvidenceDirectory
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'This browser acceptance probe is intended only for an isolated GitHub Windows runner.'
}
Add-Type -AssemblyName UIAutomationTypes, UIAutomationClient
$exeName = if ($Browser -eq 'Firefox') { 'firefox.exe' } else { 'zen.exe' }
$folder = if ($Browser -eq 'Firefox') { 'Mozilla Firefox' } else { 'Zen Browser' }
$exe = Join-Path (Join-Path $env:ProgramFiles $folder) $exeName
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "$Browser is missing from this test image." }
$runner = (Resolve-Path -LiteralPath $env:RUNNER_TEMP).ProviderPath
$profile = New-Item -ItemType Directory -Path (Join-Path $runner ('bedside-consent-' + [Guid]::NewGuid().ToString('N')))
$prefs = @(
    'user_pref("browser.aboutwelcome.enabled", false);'
    'user_pref("browser.shell.checkDefaultBrowser", false);'
    'user_pref("browser.startup.homepage_override.mstone", "ignore");'
    'user_pref("browser.startup.firstrunSkipsHomepage", true);'
)
$prefs | Set-Content -LiteralPath (Join-Path $profile.FullName 'user.js') -Encoding ascii
# The signed public predecessor uses the same canonical inline GitHub XPI flow.
# Neither profile settings nor the probe change browser signature or install policies.
$url = 'https://github.com/hugo2006alm/bedside-remote/releases/download/v0.5.1-alpha.1/bedside-remote-extension-v0.5.1-alpha.1.xpi'
$p = Start-Process -FilePath $exe -ArgumentList @('-no-remote', '-new-instance', '-profile', ('"' + $profile.FullName + '"'), '-new-tab', ('"' + $url + '"')) -PassThru
try {
    $windowCondition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'MozillaWindowClass'
    )
    $until = [DateTime]::UtcNow.AddSeconds(55)
    $found = $false
    $labels = @()
    $consents = 0
    do {
        $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
            [System.Windows.Automation.TreeScope]::Children, $windowCondition
        )
        $owners = @(Get-CimInstance Win32_Process -Filter "Name='$exeName'" |
            Where-Object { $_.CommandLine -and $_.CommandLine.Contains($profile.FullName) } |
            ForEach-Object { [int]$_.ProcessId })
        $elements = @(foreach ($window in $windows) {
            try {
                if ($window.Current.ProcessId -notin $owners) { continue }
                foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) { $element }
            } catch [System.Windows.Automation.ElementNotAvailableException] { }
        })
        $labels = @($elements | ForEach-Object { try { $_.Current.Name } catch [System.Windows.Automation.ElementNotAvailableException] {} })
        $add = $elements | Where-Object { try { $_.Current.Name -ceq 'Add' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } catch { $false } } | Select-Object -First 1
        if (($labels | Where-Object { $_ -match '(?i)add Bedside Remote' }) -and $add) {
            if ($Browser -eq 'Zen') {
                # This is the ordinary browser approval control in a disposable profile.
                # Invoke it through accessibility just as a user would; no dev mode, policy or privileged browser API.
                $add.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                $consents++
            }
            $found = $true
            break
        }
        Start-Sleep -Milliseconds 300
    } while ([DateTime]::UtcNow -lt $until)

    if ($EvidenceDirectory) {
        New-Item -Path $EvidenceDirectory -ItemType Directory -Force | Out-Null
        $labels | Where-Object { $_ -match '(?i)Bedside|addin|add.on|install|add$|permission' } |
            Select-Object -Unique -First 30 | Set-Content -LiteralPath (Join-Path $EvidenceDirectory "$Browser-consent.txt") -Encoding utf8
    }
    if (-not $found) { throw "$Browser did not offer normal Add Bedside Remote consent for the signed XPI link." }
    "$Browser signed-companion prompt observed. Browser approval gestures performed: $consents."
    if ($Browser -eq 'Zen') {
        $success = Join-Path $EvidenceDirectory 'zen-bridge.passed'
        $until = [DateTime]::UtcNow.AddSeconds(18)
        do {
            if (Test-Path -LiteralPath $success) {
                Get-Content -LiteralPath $success
                break
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        if (-not (Test-Path -LiteralPath $success)) { throw 'Zen did not complete the installed native bridge handshake.' }
    }
}
finally {
    Get-CimInstance Win32_Process -Filter "Name='$exeName'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.Contains($profile.FullName) } |
        ForEach-Object {
            $owned = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
            if ($owned) {
                $owned.CloseMainWindow() | Out-Null
                if (-not $owned.WaitForExit(3000)) { $owned.Kill() }
            }
        }
    $resolvedProfile = (Resolve-Path -LiteralPath $profile.FullName).ProviderPath
    if ([IO.Path]::GetDirectoryName($resolvedProfile) -ceq $runner -and [IO.Path]::GetFileName($resolvedProfile) -cmatch '^bedside-consent-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolvedProfile -Recurse -Force -ErrorAction SilentlyContinue
    }
}
