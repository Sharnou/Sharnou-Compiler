[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $PSScriptRoot 'RuntimeABI\SignatureMarshalling.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\SignatureMarshalling'
$outputPath = Join-Path $buildRoot 'SignatureMarshalling.exe'
$invalidSourcePath = Join-Path $buildRoot 'InvalidArity.sharnou'
$invalidOutputPath = Join-Path $buildRoot 'InvalidArity.exe'
$nl = [string][char]10
$expected = @('73', '108', '719', '261', '1379', '78', '69', '154', '489', '1124', '75943') -join $nl

function Invoke-NativeOutput {
    param([string] $Executable)
    $lines = @(& $Executable 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = (($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13, [char]10))
    if ($exitCode -ne 0) { throw "Native ABI test executable exited with code $exitCode. Output=[$actual]." }
    return $actual
}

try {
    foreach ($required in @($compilerPath, $verifierPath, $fixturePath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required signature-marshalling input is missing: $required" }
    }
    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $fixturePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Compiler did not produce the signature-marshalling PE.' }
    & $verifierPath -Path $outputPath
    $actual = Invoke-NativeOutput -Executable $outputPath
    if (-not [string]::Equals($actual, $expected, [StringComparison]::Ordinal)) {
        throw "Signature-driven ABI runtime output mismatch. Expected=[$expected] Actual=[$actual]."
    }
    Write-Host 'PASS: zero-, one-, two-, three- and four-argument generated calls' -ForegroundColor Green
    Write-Host 'PASS: five-, six-, eight-, twelve- and sixteen-argument generated calls' -ForegroundColor Green
    Write-Host 'PASS: non-symmetric values prove register and stack argument ordering' -ForegroundColor Green
    Write-Host 'PASS: nested calls preserve previously evaluated argument values' -ForegroundColor Green
    Write-Host 'PASS: native executable returns the expected values for all ABI arities' -ForegroundColor Green

    $compilerText = [IO.File]::ReadAllText($compilerPath, [Text.Encoding]::UTF8)
    if ($compilerText -notmatch 'function Get-Win64CallPlan' -or $compilerText -notmatch 'function Emit-Win64GeneratedCall') {
        throw 'Canonical Win64 signature planner or shared direct-call emitter is missing.'
    }
    $callBranch = [regex]::Match($compilerText, '(?s)''Call''\s*\{(.*?)\n\s*default\s*\{ Throw-SourceError')
    if (-not $callBranch.Success -or $callBranch.Groups[1].Value -notmatch 'Emit-Win64GeneratedCall') {
        throw 'Direct Sharnou calls do not route through the signature-driven call emitter.'
    }
    if ($callBranch.Groups[1].Value -match 'Emit-Bytes.*0x89, 0xC1|Emit-Bytes.*0x89, 0xC2|Emit-Bytes.*0x41, 0x89, 0xC0|Emit-Bytes.*0x41, 0x89, 0xC1') {
        throw 'Call-site code still contains inline RCX/RDX/R8/R9 argument setup.'
    }
    Write-Host 'PASS: compiler routes direct calls through canonical ABI planning' -ForegroundColor Green
    Write-Host 'PASS: inline argument-register setup is absent from the direct-call AST branch' -ForegroundColor Green

    [IO.File]::WriteAllText($invalidSourcePath, [string]::Join([char]10, @('fn one(a) { return a; }', 'print(one());')) + [char]10, [Text.Encoding]::ASCII)
    if (Test-Path -LiteralPath $invalidOutputPath) { Remove-Item -LiteralPath $invalidOutputPath -Force }
    $rejected = $false
    try {
        & $compilerPath -Source $invalidSourcePath -Output $invalidOutputPath
    } catch {
        $rejected = $true
    }
    if (-not $rejected) { throw 'Compiler did not reject a direct call with an incorrect argument count.' }
    if (Test-Path -LiteralPath $invalidOutputPath) { throw 'Compiler emitted an executable for an invalid call signature.' }
    Write-Host 'PASS: wrong-arity direct calls fail closed before PE emission' -ForegroundColor Green
    Write-Host 'Signature-driven Win64 call marshalling: PASS' -ForegroundColor Green
}
catch {
    Write-Host "Signature-driven Win64 call marshalling: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
