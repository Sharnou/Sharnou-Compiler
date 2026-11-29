[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$abiModule = Join-Path $repoRoot 'Tools\SharnouWin64Abi.psm1'
$osUnwindModule = Join-Path $repoRoot 'Tools\SharnouWin64OsUnwind.psm1'
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $PSScriptRoot 'RuntimeABI\Win64OsUnwindD2.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\Win64OsUnwindD2'
$outputPath = Join-Path $buildRoot 'Win64OsUnwindD2.exe'

foreach ($required in @($abiModule,$osUnwindModule,$compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "D.2 input is missing: $required" }
}
Import-Module -Name $abiModule -Force -ErrorAction Stop
Import-Module -Name $osUnwindModule -Force -ErrorAction Stop

$script:Passed = 0
$script:Failed = 0
function Assert-D2 {
    param([bool] $Condition, [string] $Name)
    if ($Condition) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function New-D2Signature {
    param([object] $Manifest, [object] $Import)
    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $Import.ParameterTypes.Count; $i++) {
        $typeName = [string]$Import.ParameterTypes[$i]
        $definition = $Manifest.Types.PSObject.Properties[$typeName]
        if ($null -eq $definition) { throw "D.2 import references undeclared type: $typeName" }
        $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $definition.Value
        $parameters.Add([pscustomobject]@{
            Ordinal=$i; Name=("arg{0}" -f $i); CanonicalType=$descriptor.CanonicalType
            TypeDescriptor=$descriptor; AbiClass=$descriptor.AbiClass
            WidthBits=$descriptor.WidthBits; Signed=$descriptor.Signed
        })
    }
    $returnProperty = $Manifest.Types.PSObject.Properties[[string]$Import.ReturnType]
    if ($null -eq $returnProperty) { throw "D.2 return type undeclared: $($Import.ReturnType)" }
    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Import.ReturnType) -TypeDefinition $returnProperty.Value
    return [pscustomobject]@{
        Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'; IsVariadic=$false
        Parameters=$parameters.ToArray(); ParameterCount=$parameters.Count
        ReturnCanonicalType=$returnDescriptor.CanonicalType; ReturnDescriptor=$returnDescriptor
    }
}
function Assert-D2Rejected {
    param([scriptblock] $Action,[string] $Name)
    $rejected=$false
    try { & $Action | Out-Null } catch { $rejected=$true }
    Assert-D2 $rejected $Name
}

try {
    $manifest=Get-SharnouWin64OsUnwindAbiManifest
    $lookup=$manifest.Imports | Where-Object Name -ceq 'RtlLookupFunctionEntry' | Select-Object -First 1
    $virtual=$manifest.Imports | Where-Object Name -ceq 'RtlVirtualUnwind' | Select-Object -First 1
    Assert-D2 ($null -ne $lookup -and ($lookup.ParameterTypes -join ',') -ceq 'DWORD64,PDWORD64,PUNWIND_HISTORY_TABLE' -and $lookup.ReturnType -ceq 'PRUNTIME_FUNCTION') 'RtlLookupFunctionEntry exact AMD64 signature'
    Assert-D2 ($null -ne $virtual -and ($virtual.ParameterTypes -join ',') -ceq 'DWORD,DWORD64,DWORD64,PRUNTIME_FUNCTION,PCONTEXT,PDWORD64,PKNONVOLATILE_CONTEXT_POINTERS' -and $virtual.ReturnType -ceq 'PEXCEPTION_ROUTINE') 'RtlVirtualUnwind exact seven-argument AMD64 signature'

    $lookupPlan=Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $lookup) -ArgumentCount 3
    Assert-D2 ($lookupPlan.Arguments[0].Register -ceq 'RCX' -and $lookupPlan.Arguments[1].Register -ceq 'RDX' -and $lookupPlan.Arguments[2].Register -ceq 'R8' -and $lookupPlan.ReturnClass -ceq 'Pointer') 'lookup ControlPc/ImageBase/history arguments use shared planner and pointer return'
    $virtualPlan=Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $virtual) -ArgumentCount 7
    Assert-D2 ($virtualPlan.Arguments[0].Register -ceq 'RCX' -and $virtualPlan.Arguments[1].Register -ceq 'RDX' -and $virtualPlan.Arguments[2].Register -ceq 'R8' -and $virtualPlan.Arguments[3].Register -ceq 'R9') 'virtual-unwind first four arguments use RCX/RDX/R8/R9'
    Assert-D2 ($virtualPlan.Arguments[4].StackOffset -eq 0x20 -and $virtualPlan.Arguments[5].StackOffset -eq 0x28 -and $virtualPlan.Arguments[6].StackOffset -eq 0x30 -and $virtualPlan.FrameSize -eq 0x40) 'virtual-unwind stack arguments use exact ABI offsets and 64-byte call area'
    Assert-D2Rejected { Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $virtual) -ArgumentCount 8 } 'non-x64 eighth HandlerData argument rejected'

    $compilerText=[IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
    Assert-D2 ($compilerText -match "Emit-Win64NativeDescriptorCall -Module 'KERNEL32\.dll' -Name 'RtlLookupFunctionEntry'" -and
               $compilerText -match "Emit-Win64NativeDescriptorCall -Module 'KERNEL32\.dll' -Name 'RtlVirtualUnwind'") 'both runtime OS calls use the existing typed descriptor path'
    Assert-D2 ($compilerText -match 'Emit-Win64OsUnwindD2ValidateRuntimeFunction' -and
               $compilerText -match 'GetModuleHandleA') 'runtime entry and image-base identity are validated before virtual unwind'
    Assert-D2 ($compilerText -notmatch 'RtlAddFunctionTable|RtlInstallFunctionTableCallback') 'test does not register dynamic function tables to mask PE metadata'

    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $fixturePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Stage0 did not emit the D.2 one-frame unwind executable.' }
    & $verifierPath -Path $outputPath

    $lines=@(& $outputPath 2>&1)
    $exitCode=$LASTEXITCODE
    $actual=@(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    if ($exitCode -ne 0) { throw "D.2 native executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    Write-Host ("D.2 diagnostic stage output: [{0}]" -f ($actual -join ','))
    Assert-D2 ($actual.Count -ge 1) 'D.2 diagnostic executable reached native output; last marker identifies the failing phase'

    Write-Host ''
    Write-Host ("H.4.0-D.2 one-frame Windows OS unwind: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
}
catch {
    Write-Host "H.4.0-D.2: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
