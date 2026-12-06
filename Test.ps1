[CmdletBinding()]
param(
    [switch] $RequireNativeRuntime
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$testScript = Join-Path $PSScriptRoot 'Tests\Test-Stage7A.ps1'
if (-not (Test-Path -LiteralPath $testScript -PathType Leaf)) { throw "Test suite is missing: $testScript" }

$nativeWindowsHost = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
if ($RequireNativeRuntime -and -not $nativeWindowsHost) {
    throw 'Native Windows runtime tests were required, but this host is not Windows. Use a Windows x64 host or GitHub Actions runner.'
}

try {
    if ($RequireNativeRuntime) {
        & $testScript -RequireNativeRuntime
    } else {
        & $testScript
    }

    if ($nativeWindowsHost) {
        Write-Host 'Combined result: PASS' -ForegroundColor Green
    } else {
        Write-Warning 'Portable build, PE, parser and instruction checks completed; native Windows runtime cases were skipped.'
        Write-Host 'Combined result: INCOMPLETE - run .\Test.ps1 -RequireNativeRuntime on Windows x64 for full qualification.' -ForegroundColor Yellow
    }
} catch {
    Write-Host "Combined result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
