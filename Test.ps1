[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$testScripts = @(
    (Join-Path $PSScriptRoot 'Tests\Test-Stage7A.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage7B.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage7C.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage7D.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage7E.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage8A.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage8B.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage8C.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Stage8C2.ps1')
)
try {
    foreach ($testScript in $testScripts) {
        if (-not (Test-Path -LiteralPath $testScript -PathType Leaf)) { throw "Test suite is missing: $testScript" }
        & $testScript
    }
    $global:LASTEXITCODE = 0
    Write-Host 'Combined Stage 7A + Stage 7B + Stage 7C + Stage 7D + Stage 7E + Stage 8A + Stage 8B + Stage 8C-1 + Stage 8C-2 result: PASS' -ForegroundColor Green
} catch {
    Write-Host "Combined Stage 7A + Stage 7B + Stage 7C + Stage 7D + Stage 7E + Stage 8A + Stage 8B + Stage 8C-1 + Stage 8C-2 result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
