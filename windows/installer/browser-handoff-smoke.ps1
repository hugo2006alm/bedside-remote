param([Parameter(Mandatory = $true)][string]$Compiler)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([System.IO.Path]::GetTempPath()) ('Bedside handoff ' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$root = (Resolve-Path -LiteralPath $root).Path
$source = Join-Path $root 'Recorder.cs'
@"
using System.Diagnostics;
using System.IO;

internal static class Recorder
{
    private static void Main(string[] args)
    {
        string exe = Process.GetCurrentProcess().MainModule.FileName;
        File.WriteAllLines(exe + ".hit", args);
    }
}
"@ | Set-Content -LiteralPath $source -Encoding utf8
$dotnetFrameworkCompiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$helper = Join-Path $root 'Recorder.exe'
& $dotnetFrameworkCompiler /nologo /target:winexe "/out:$helper" $source
if ($LASTEXITCODE) { throw 'Browser route recorder did not compile.' }
$paths = @('edge-default\msedge.exe', 'edge-other\msedge.exe', 'zen\zen.exe')
foreach ($relative in $paths) {
    $exe = Join-Path $root $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $exe) | Out-Null
    Copy-Item -LiteralPath $helper -Destination $exe
}
& $Compiler "/DFixtureDir=$root" (Join-Path $PSScriptRoot 'browser-handoff-smoke.iss')
if ($LASTEXITCODE) { throw 'Browser route smoke installer did not compile.' }
$installer = Join-Path $root 'bedside-browser-route-smoke.exe'
$p = Start-Process -FilePath $installer -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') -WindowStyle Hidden -Wait -PassThru
if ($p.ExitCode) { throw 'Browser route smoke installer failed.' }
$store = 'https://microsoftedge.microsoft.com/addons/detail/bedside-remote/abcdefghijklmnopabcdefghijklmnop'
$xpi = 'https://github.com/hugo2006alm/bedside-remote/releases/download/v0.6.1-alpha.1/bedside-remote-extension-v0.6.1-alpha.1.xpi'
$expected = @{
    'edge-default\msedge.exe' = @('--new-window', '--profile-directory=Default', $store)
    'edge-other\msedge.exe' = @('--new-window', $store)
    'zen\zen.exe' = @('-new-tab', $xpi)
}
foreach ($relative in $paths) {
    $marker = Join-Path $root ($relative + '.hit')
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while (!(Test-Path -LiteralPath $marker) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path -LiteralPath $marker)) { throw "$relative was never launched directly by Setup." }
    $actual = @(Get-Content -LiteralPath $marker)
    if (($actual -join "`n") -cne ($expected[$relative] -join "`n")) { throw "$relative received unexpected browser arguments." }
}
Write-Output 'PASS: compiled Setup launched the specified msedge.exe and zen.exe stubs with separate URLs and the correct Netflix PWA profile argument.'
