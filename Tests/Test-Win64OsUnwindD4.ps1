[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$abiModule = Join-Path $repoRoot 'Tools\SharnouWin64Abi.psm1'
$osUnwindModule = Join-Path $repoRoot 'Tools\SharnouWin64OsUnwind.psm1'
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $PSScriptRoot 'RuntimeABI\Win64OsUnwindD4.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\Win64OsUnwindD4'
$outputPath = Join-Path $buildRoot 'Win64OsUnwindD4.exe'

foreach ($required in @($abiModule,$osUnwindModule,$compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "D.4 input is missing: $required" }
}
Import-Module -Name $abiModule -Force -ErrorAction Stop
Import-Module -Name $osUnwindModule -Force -ErrorAction Stop

$script:Passed = 0
$script:Failed = 0
function Assert-D4 {
    param([bool] $Condition,[string] $Name)
    if ($Condition) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function New-D4Signature {
    param([object] $Manifest,[object] $Import)
    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Import.ParameterTypes.Count; $i++) {
        $typeName = [string]$Import.ParameterTypes[$i]
        $definition = $Manifest.Types.PSObject.Properties[$typeName]
        if ($null -eq $definition) { throw "D.4 import type is not declared: $typeName" }
        $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $definition.Value
        $parameters.Add([pscustomobject]@{
            Ordinal=$i; Name="arg$i"; CanonicalType=$descriptor.CanonicalType
            TypeDescriptor=$descriptor; AbiClass=$descriptor.AbiClass
            WidthBits=$descriptor.WidthBits; Signed=$descriptor.Signed
        })
    }
    $returnProperty = $Manifest.Types.PSObject.Properties[[string]$Import.ReturnType]
    if ($null -eq $returnProperty) { throw "D.4 return type is not declared: $($Import.ReturnType)" }
    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Import.ReturnType) -TypeDefinition $returnProperty.Value
    return [pscustomobject]@{
        Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'; IsVariadic=$false
        Parameters=$parameters.ToArray(); ParameterCount=$parameters.Count
        ReturnCanonicalType=$returnDescriptor.CanonicalType; ReturnDescriptor=$returnDescriptor
    }
}

try {
    $manifest = Get-SharnouWin64OsUnwindAbiManifest
    $lookup = $manifest.Imports | Where-Object Name -ceq 'RtlLookupFunctionEntry' | Select-Object -First 1
    $virtual = $manifest.Imports | Where-Object Name -ceq 'RtlVirtualUnwind' | Select-Object -First 1
    $lookupPlan = Get-SharnouWin64CallPlan -Signature (New-D4Signature -Manifest $manifest -Import $lookup) -ArgumentCount 3
    $virtualPlan = Get-SharnouWin64CallPlan -Signature (New-D4Signature -Manifest $manifest -Import $virtual) -ArgumentCount 8
    Assert-D4 ($lookup.ParameterTypes.Count -eq 3 -and $lookupPlan.Arguments.Count -eq 3) 'D.4 retains the typed three-argument RtlLookupFunctionEntry contract'
    Assert-D4 ($virtual.ParameterTypes.Count -eq 8 -and $virtualPlan.Arguments.Count -eq 8 -and $virtualPlan.FrameSize -eq 0x40) 'D.4 retains the selected SDK eight-argument RtlVirtualUnwind call plan'

    $compilerText = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
    $fixtureText = [IO.File]::ReadAllText($fixturePath,[Text.Encoding]::UTF8)
    Assert-D4 ($compilerText.Contains('function Emit-Win64OsUnwindD4Probe') -and $compilerText.Contains("'Win64OsUnwindD4Probe'")) 'D.4 probe is an explicit compiler builtin, not a test-only external native shim'
    Assert-D4 ($compilerText.Contains('$prologueOffsets = @(0,1,4,9,14,21,24,31,38,45,52,59,66,73)')) 'D.4 pins every planned prologue unwind-code boundary'
    Assert-D4 ($compilerText.Contains("Name='function-body'") -and $compilerText.Contains('controlled body-state PC, after the complete prologue')) 'D.4 includes a controlled body ControlPc after the prologue'
    Assert-D4 ($compilerText.Contains('d4_inner_epilogue_mov_') -and $compilerText.Contains('d4_inner_epilogue_add_rsp') -and $compilerText.Contains('d4_inner_epilogue_pop_rbp') -and $compilerText.Contains('d4_inner_epilogue_ret')) 'D.4 labels every nonvolatile restore and each canonical epilogue boundary'
    Assert-D4 ($compilerText.Contains('Mark-CodeLabel -Label ''d4_inner_epilogue_add_rsp''') -and $compilerText.Contains('Mark-CodeLabel -Label ''d4_inner_epilogue_pop_rbp''') -and $compilerText.Contains('Mark-CodeLabel -Label ''d4_inner_epilogue_ret''')) 'D.4 exposes ADD RSP, POP RBP and RET as separate PC locations'
    Assert-D4 ($fixtureText.Contains('fn d4_outer()') -and $fixtureText.Contains('fn d4_inner()') -and $fixtureText.Contains('sh_win64_unwind_d3_outer_frame()') -and $fixtureText.Contains('sh_win64_unwind_d3_inner_frame()')) 'D.4 exercises generated inner/outer frames and independent nonvolatile sentinels'

    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $fixturePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Stage0 did not emit the D.4 control-PC executable.' }
    & $verifierPath -Path $outputPath
    Assert-D4 (Test-Path -LiteralPath $outputPath -PathType Leaf) 'D.4 executable passed the independent AMD64 PE and unwind metadata verifier'

    $lines = @(& $outputPath 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = @(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    $numbers = [System.Collections.Generic.List[int]]::new()
    foreach ($line in $actual) {
        $number = 0
        if ([int]::TryParse([string]$line,[ref]$number)) { $numbers.Add($number) }
    }
    $expectedMarkers = @(500..524)
    $observedMarkers = @($numbers.ToArray() | Where-Object { $_ -ge 500 -and $_ -le 524 })
    $resultValues = @($numbers.ToArray() | Where-Object { $_ -lt 500 -or $_ -gt 524 })

    if ($exitCode -ne 0) { throw "D.4 executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    Assert-D4 (($observedMarkers -join ',') -ceq ($expectedMarkers -join ',')) 'all 25 prologue/body/epilogue ControlPc cases passed in the required order'
    if ($resultValues.Count -ne 1 -or $resultValues[0] -ne 1) {
        Write-Host ("D.4 runtime result values: [{0}]" -f ($resultValues -join ',')) -ForegroundColor Yellow
    }
    Assert-D4 ($resultValues.Count -eq 1 -and $resultValues[0] -eq 1) 'every ControlPc recovered independent caller RIP/RSP/RBP and all seven nonvolatile GPR sentinels'
    Write-Host ("D.4 completed runtime markers: [{0}]" -f ($observedMarkers -join ','))
    Write-Host ''
    Write-Host ("H.4.0-D.4 Control-PC unwind conformance: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
}
catch {
    Write-Host "H.4.0-D.4: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
