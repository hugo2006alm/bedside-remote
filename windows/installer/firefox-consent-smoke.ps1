[CmdletBinding()]
param(
    [ValidateSet('Firefox', 'Zen')][string]$Browser = 'Firefox',
    [string]$EvidenceDirectory,
    [string]$FirefoxHandoffFile
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'This browser acceptance probe is intended only for an isolated GitHub Windows runner.'
}
Add-Type -AssemblyName UIAutomationTypes, UIAutomationClient, System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class BedsideConsentPointer {
    [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    public static void Click(int x, int y) {
        if (!SetCursorPos(x, y)) throw new InvalidOperationException("Could not place runner test pointer.");
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(65);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
}
"@
function Test-TransientBrowserAutomationError([Exception]$Exception) {
    # Gecko can discard its accessible tree while startup windows are replaced.
    # PowerShell wraps the COM failure in a MethodInvocationException.
    for ($cause = $Exception; $cause; $cause = $cause.InnerException) {
        if ($cause.GetType().FullName -eq 'System.Windows.Automation.ElementNotAvailableException') { return $true }
        if ($cause -is [System.Runtime.InteropServices.COMException] -and $cause.HResult -eq -2147220995) { return $true } # CO_E_OBJNOTCONNECTED
    }
    return $false
}
function Test-VisibleBrowserControl($Element) {
    try {
        $bounds = $Element.Current.BoundingRectangle
        if ($bounds.IsEmpty -or $Element.Current.IsOffscreen -or -not $Element.Current.IsEnabled) { return $false }
        $x = $bounds.Left + $bounds.Width / 2
        $y = $bounds.Top + $bounds.Height / 2
        if ([double]::IsNaN($x) -or [double]::IsNaN($y) -or [double]::IsInfinity($x) -or [double]::IsInfinity($y)) { return $false }
        return [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Contains([int]$x, [int]$y)
    } catch { return $false }
}
function Click-BrowserTestButton($Button) {
    if (-not (Test-VisibleBrowserControl $Button)) { return $false }
    try {
        $Button.SetFocus()
        $name = $Button.Current.Name
        $pidOfBrowser = $Button.Current.ProcessId
        $bounds = $Button.Current.BoundingRectangle
        if (-not (Test-VisibleBrowserControl $Button)) { return $false }
        $x = [int]($bounds.Left + $bounds.Width / 2)
        $y = [int]($bounds.Top + $bounds.Height / 2)
        $hit = [System.Windows.Automation.AutomationElement]::FromPoint([System.Windows.Point]::new($x, $y))
        for ($i = 0; $hit -and $i -lt 4; $i++) {
            if ($hit.Current.ProcessId -eq $pidOfBrowser -and $hit.Current.Name -ceq $name) {
                [BedsideConsentPointer]::Click($x, $y)
                return $true
            }
            $hit = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($hit)
        }
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.ProcessId -eq $pidOfBrowser -and $focused.Current.Name -ceq $name) {
            [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
            return $true
        }
        return $false
    } catch { return $false }
}
function Save-DesktopEvidence([string]$Name) {
    if (-not $EvidenceDirectory) { return }
    New-Item -Path $EvidenceDirectory -ItemType Directory -Force | Out-Null
    try {
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $shot = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
        $graphics = [System.Drawing.Graphics]::FromImage($shot)
        try {
            $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
            $shot.Save((Join-Path $EvidenceDirectory $Name), [System.Drawing.Imaging.ImageFormat]::Png)
        } finally { $graphics.Dispose(); $shot.Dispose() }
    } catch { Write-Output "Runner desktop capture was unavailable." }
}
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
    'user_pref("accessibility.uia.enable", true);'
)
$prefs | Set-Content -LiteralPath (Join-Path $profile.FullName 'user.js') -Encoding ascii
# The signed public predecessor uses the same canonical inline GitHub XPI flow.
# Neither profile settings nor the probe change browser signature or install policies.
$url = 'https://github.com/hugo2006alm/bedside-remote/releases/download/v0.5.1-alpha.1/bedside-remote-extension-v0.5.1-alpha.1.xpi'
$target = if ($Browser -eq 'Firefox') {
    $file = (Resolve-Path -LiteralPath $FirefoxHandoffFile).ProviderPath
    if (-not ([IO.File]::ReadAllText($file).Contains('href="' + $url + '"'))) { throw 'Installed Firefox page does not point to the exact signed release fixture.' }
    $file
} else { $url }
$profileArg = '"' + $profile.FullName + '"'
$p = Start-Process -FilePath $exe -ArgumentList @('-new-instance', '-profile', $profileArg, '-new-tab', ('"' + $target + '"')) -PassThru
try {
    $until = [DateTime]::UtcNow.AddSeconds(55)
    $found = $false
    $labels = @()
    $consents = 0
    $firstRunAcknowledged = $false
    $linkClicked = $false
    $sourceApproved = $false
    $diagnostic = [System.Collections.Generic.List[string]]::new()
    do {
        try {
            $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
                [System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition
            )
        } catch {
            if (-not (Test-TransientBrowserAutomationError $_.Exception)) { throw }
            Write-Output "$Browser accessibility tree disconnected; reacquiring top-level windows."
            Start-Sleep -Milliseconds 300
            continue
        }
        $owners = @(Get-CimInstance Win32_Process -Filter "Name='$exeName'" |
            Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($profile.FullName, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
            ForEach-Object { [int]$_.ProcessId })
        $owners = @($owners + $p.Id | Select-Object -Unique)
        $liveWindows = @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($exeName)) -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -in $owners } |
            ForEach-Object { "$($_.Id): $($_.MainWindowTitle) HWND=$($_.MainWindowHandle)" })
        if ($liveWindows) {
            $line = ($liveWindows -join '; ')
            if (-not $diagnostic.Contains($line)) { $diagnostic.Add($line) }
        }
        $elements = @(foreach ($window in $windows) {
            try {
                if ($window.Current.ProcessId -notin $owners) { continue }
                foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) { $element }
            } catch {
                if (-not (Test-TransientBrowserAutomationError $_.Exception)) { throw }
                Write-Output "$Browser accessibility subtree disconnected; polling fresh windows."
            }
        })
        $labels = @($elements | ForEach-Object {
            try { $_.Current.Name } catch {
                if (-not (Test-TransientBrowserAutomationError $_.Exception)) { throw }
            }
        })
        if ($Browser -eq 'Firefox' -and -not $firstRunAcknowledged -and ($labels -contains 'Welcome to Firefox')) {
            $continue = $elements | Where-Object { try { $_.Current.Name -ceq 'Continue' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } catch { $false } } | Select-Object -First 1
            if ($continue -and (Test-VisibleBrowserControl $continue)) {
                Save-DesktopEvidence 'Firefox-first-run.png'
                # Ordinary first-run control in the new disposable CI profile; never the owner's browser.
                if (-not (Click-BrowserTestButton $continue)) { Start-Sleep -Milliseconds 250; continue }
                $firstRunAcknowledged = $true
                Start-Sleep -Seconds 2
                Start-Process -FilePath $exe -ArgumentList @('-profile', $profileArg, '-new-tab', ('"' + $target + '"')) | Out-Null
                continue
            }
        }
        if ($Browser -eq 'Firefox' -and -not $linkClicked) {
            $link = $elements | Where-Object {
                try { $_.Current.Name -ceq 'Add signed Bedside Remote add-on' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Hyperlink -and (Test-VisibleBrowserControl $_) } catch { $false }
            } | Select-Object -First 1
            if ($link) {
                Save-DesktopEvidence 'Firefox-setup-page.png'
                if (-not (Click-BrowserTestButton $link)) { Start-Sleep -Milliseconds 250; continue }
                $linkClicked = $true
                Start-Sleep -Milliseconds 400
                continue
            }
        }
        if ($Browser -eq 'Firefox' -and $linkClicked -and -not $sourceApproved) {
            $allow = $elements | Where-Object {
                try { $_.Current.Name -ceq 'Continue to Installation' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and (Test-VisibleBrowserControl $_) } catch { $false }
            } | Select-Object -First 1
            if ($allow) {
                Save-DesktopEvidence 'Firefox-source-approval.png'
                if (-not (Click-BrowserTestButton $allow)) { Start-Sleep -Milliseconds 250; continue }
                $sourceApproved = $true
                Start-Sleep -Milliseconds 400
                continue
            }
        }
        $add = $elements | Where-Object { try { $_.Current.Name -ceq 'Add' -and $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and (Test-VisibleBrowserControl $_) } catch { $false } } | Select-Object -First 1
        if (($labels | Where-Object { $_ -match '(?i)add Bedside Remote' }) -and $add) {
            Save-DesktopEvidence "$Browser-consent.png"
            # Click the visible, accessible Add button in this disposable profile.
            # Do not use AddonManager, dev mode, or browser-policy overrides.
            if (-not (Click-BrowserTestButton $add)) { Start-Sleep -Milliseconds 250; continue }
            $consents++
            $found = $true
            # Verify the prompt actually closed before entering the native handshake wait.
            # A visual runner can momentarily reject focus during first-run notifications.
            for ($retry = 0; $retry -lt 2; $retry++) {
                Start-Sleep -Milliseconds 750
                if (-not (Test-VisibleBrowserControl $add)) { break }
                if (Click-BrowserTestButton $add) { $consents++ }
            }
            break
        }
        Start-Sleep -Milliseconds 300
    } while ([DateTime]::UtcNow -lt $until)

    if ($EvidenceDirectory) {
        New-Item -Path $EvidenceDirectory -ItemType Directory -Force | Out-Null
        $interesting = @($labels | Where-Object { $_ -match '(?i)Bedside|addon|add.on|install|add$|permission|continue|blocked|prevented' } | Select-Object -Unique -First 30)
        @("Profile test browser: $Browser; windows probed: $($diagnostic.Count); accessible labels: $($labels.Count)") +
            @($diagnostic) + $interesting | Set-Content -LiteralPath (Join-Path $EvidenceDirectory "$Browser-consent.txt") -Encoding utf8
        if (-not $found) { Save-DesktopEvidence "$Browser-blocked.png" }
    }
    if (-not $found) { throw "$Browser did not offer normal Add Bedside Remote consent for the signed XPI link." }
    "$Browser signed-companion prompt observed. Browser approval gestures performed: $consents."
    if ($EvidenceDirectory) {
        $success = Join-Path $EvidenceDirectory "$Browser-bridge.passed"
        $until = [DateTime]::UtcNow.AddSeconds(18)
        do {
            if (Test-Path -LiteralPath $success) {
                Get-Content -LiteralPath $success
                break
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        $extensions = Join-Path $profile.FullName 'extensions.json'
        if (Test-Path -LiteralPath $extensions) {
            (Get-Content -LiteralPath $extensions -Raw | ConvertFrom-Json).addons |
                Where-Object id -eq 'bedside-remote@hugo2006alm' | Select-Object id,version,active,appDisabled |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $EvidenceDirectory "$Browser-installed-companion.json") -Encoding utf8
        }
        Save-DesktopEvidence "$Browser-after-add.png"
        if (-not (Test-Path -LiteralPath $success)) { throw "$Browser did not complete the installed native bridge handshake." }
    }
}
finally {
    Get-CimInstance Win32_Process -Filter "Name='$exeName'" |
        Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($profile.FullName, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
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
