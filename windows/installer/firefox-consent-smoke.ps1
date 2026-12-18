[CmdletBinding()]
param([string]$EvidenceDirectory)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'This browser acceptance probe is intended only for an isolated GitHub Windows runner.'
}
Add-Type -AssemblyName UIAutomationTypes, UIAutomationClient
$firefox = Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe'
if (-not (Test-Path -LiteralPath $firefox -PathType Leaf)) { throw 'Firefox is missing from the test image.' }
$runner = (Resolve-Path -LiteralPath $env:RUNNER_TEMP).ProviderPath
$profile = New-Item -ItemType Directory -Path (Join-Path $runner ('bedside-consent-' + [Guid]::NewGuid().ToString('N')))
$prefs = @(
    'user_pref("browser.aboutwelcome.enabled", false);'
    'user_pref("browser.shell.checkDefaultBrowser", false);'
    'user_pref("browser.startup.homepage_override.mstone", "ignore");'
    'user_pref("browser.startup.firstrunSkipsHomepage", true);'
)
$prefs | Set-Content -LiteralPath (Join-Path $profile.FullName 'user.js') -Encoding ascii
# Current approved public signed predecessor. Same canonical inline GitHub XPI route
# sent by Setup; Firefox validates Mozilla's signature under its normal rules.
$url = 'https://github.com/hugo2006alm/bedside-remote/releases/download/v0.5.1-alpha.1/bedside-remote-extension-v0.5.1-alpha.1.xpi'
$p = Start-Process -FilePath $firefox -ArgumentList @('-no-remote', '-new-instance', '-profile', ('"' + $profile.FullName + '"'), '-new-tab', ('"' + $url + '"')) -PassThru
try {
    $windowCondition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'MozillaWindowClass'
    )
    $until = [DateTime]::UtcNow.AddSeconds(45)
    $found = $false
    $labels = @()
    do {
        $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
            [System.Windows.Automation.TreeScope]::Children, $windowCondition
        )
        $owners = @(Get-CimInstance Win32_Process -Filter "Name='firefox.exe'" |
            Where-Object { $_.CommandLine -and $_.CommandLine.Contains($profile.FullName) } |
            ForEach-Object { [int]$_.ProcessId })
        $labels = @(foreach ($window in $windows) {
            try {
                if ($window.Current.ProcessId -notin $owners) { continue }
                foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
                    $name = $element.Current.Name
                    if ($name) { $name }
                }
            } catch [System.Windows.Automation.ElementNotAvailableException] { }
        })
        if (($labels | Where-Object { $_ -match '(?i)add Bedside Remote' }) -and ($labels -contains 'Add')) {
            $found = $true
            break
        }
        Start-Sleep -Milliseconds 300
    } while ([DateTime]::UtcNow -lt $until)

    if ($EvidenceDirectory) {
        New-Item -Path $EvidenceDirectory -ItemType Directory -Force | Out-Null
        $labels | Where-Object { $_ -match '(?i)Bedside|addin|add.on|install|add$|permission' } |
            Select-Object -Unique -First 30 | Set-Content -LiteralPath (Join-Path $EvidenceDirectory 'firefox-consent.txt') -Encoding utf8
    }
    if (-not $found) { throw 'Firefox did not offer normal Add Bedside Remote consent for the signed XPI link.' }
    'PASS: signed Firefox companion opens a normal Add prompt. The probe did not accept it or alter browser security.'
}
finally {
    Get-CimInstance Win32_Process -Filter "Name='firefox.exe'" |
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
