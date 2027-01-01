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
    (Join-Path $PSScriptRoot 'Tests\Test-Stage8C2.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Milestone9A.ps1'),
    (Join-Path $PSScriptRoot 'Tests\Test-Milestone9B.ps1'),
    (Join-Path $PSScriptRoot 'Tools\Invoke-CompilerSkills.ps1')
)
try {
    foreach ($testScript in $testScripts) {
        if (-not (Test-Path -LiteralPath $testScript -PathType Leaf)) { throw "Test suite is missing: $testScript" }
        & $testScript
    }
    $global:LASTEXITCODE = 0
    Write-Host 'Inherited Stage 7A–8C-2, Milestone 9A and Milestone 9B shader validation runners: PASS (Milestone 9A technical disposition is recorded separately in its evidence manifest).' -ForegroundColor Green
} catch {
    Write-Host "Combined Stage 7A + Stage 7B + Stage 7C + Stage 7D + Stage 7E + Stage 8A + Stage 8B + Stage 8C-1 + Stage 8C-2 result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
