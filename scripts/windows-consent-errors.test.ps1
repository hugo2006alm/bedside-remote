param()
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$file = Join-Path $PSScriptRoot '../windows/installer/firefox-consent-smoke.ps1'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$errors)
if ($errors.Count -ne 0) { throw "Consent script contains parser errors: $errors" }
$function = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Test-TransientBrowserAutomationError'
}, $false)
if (-not $function) { throw 'Missing automation error classifier.' }
. ([scriptblock]::Create($function.Extent.Text))
$disconnected = [System.Runtime.InteropServices.COMException]::new('synthetic', [int]0x800401FD)
$wrapped = [System.Exception]::new('wrapper', $disconnected)
$unrelated = [System.Runtime.InteropServices.COMException]::new('synthetic access denied', [int]0x80070005)
if (-not (Test-TransientBrowserAutomationError $disconnected)) { throw 'Disconnected object was not recognized.' }
if (-not (Test-TransientBrowserAutomationError $wrapped)) { throw 'Wrapped disconnection was not recognized.' }
if (Test-TransientBrowserAutomationError $unrelated) { throw 'Unrelated COM error was swallowed.' }
if (Test-TransientBrowserAutomationError ([System.Exception]::new('Object is not connected to server'))) { throw 'Message-only match is not sufficient.' }
'Automation error classification passed.'
