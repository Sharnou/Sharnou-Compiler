[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$abiModule = Join-Path $repoRoot 'Tools\SharnouWin64Abi.psm1'
$osUnwindModule = Join-Path $repoRoot 'Tools\SharnouWin64OsUnwind.psm1'
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $PSScriptRoot 'RuntimeABI\Win64OsUnwindD1.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\Win64OsUnwindD1'
$outputPath = Join-Path $buildRoot 'Win64OsUnwindD1.exe'

foreach ($required in @($abiModule,$osUnwindModule,$compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "D.1 input is missing: $required" }
}
Import-Module -Name $abiModule -Force -ErrorAction Stop
Import-Module -Name $osUnwindModule -Force -ErrorAction Stop

$script:Passed = 0
$script:Failed = 0
function Assert-D1 {
    param([bool] $Condition, [string] $Name)
    if ($Condition) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function Assert-D1Rejected {
    param([scriptblock] $Action, [string] $Name)
    $rejected = $false
    try { & $Action | Out-Null } catch { $rejected = $true }
    Assert-D1 $rejected $Name
}
function New-D1Signature {
    param([object] $Manifest, [object] $Import)
    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $Import.ParameterTypes.Count; $i++) {
        $typeName = [string]$Import.ParameterTypes[$i]
        $definition = $Manifest.Types.PSObject.Properties[$typeName]
        if ($null -eq $definition) { throw "D.1 import references an undeclared type: $typeName" }
        $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $definition.Value
        $parameters.Add([pscustomobject]@{
            Ordinal=$i; Name=("arg{0}" -f $i); CanonicalType=$descriptor.CanonicalType
            TypeDescriptor=$descriptor; AbiClass=$descriptor.AbiClass
            WidthBits=$descriptor.WidthBits; Signed=$descriptor.Signed
        })
    }
    $returnProperty = $Manifest.Types.PSObject.Properties[[string]$Import.ReturnType]
    if ($null -eq $returnProperty) { throw "D.1 return type is undeclared: $($Import.ReturnType)" }
    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Import.ReturnType) -TypeDefinition $returnProperty.Value
    return [pscustomobject]@{
        Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'; IsVariadic=$false
        Parameters=$parameters.ToArray(); ParameterCount=$parameters.Count
        ReturnCanonicalType=$returnDescriptor.CanonicalType; ReturnDescriptor=$returnDescriptor
    }
}

try {
    $manifest = Get-SharnouWin64OsUnwindAbiManifest
    Assert-D1 ($manifest.Schema -ceq 'sharnou.devagent.win64-os-unwind.v1') 'versioned OS-unwind diagnostic contract is pinned'
    Assert-D1 ($manifest.Architecture -ceq 'AMD64' -and $manifest.CallingConvention -ceq 'MicrosoftX64') 'diagnostic imports are explicitly AMD64 MicrosoftX64'
    Assert-D1 (@($manifest.Imports).Count -eq 3) 'diagnostic surface contains exactly three OS unwind imports'
    $expectedNames = @('RtlCaptureContext','RtlLookupFunctionEntry','RtlVirtualUnwind')
    Assert-D1 ((@($manifest.Imports | ForEach-Object { $_.Name }) -join ',') -ceq ($expectedNames -join ',')) 'only the three intended OS unwind imports are declared'

    $capture = $manifest.Imports[0]
    $lookup = $manifest.Imports[1]
    $virtual = $manifest.Imports[2]
    Assert-D1 (($capture.ParameterTypes -join ',') -ceq 'PCONTEXT' -and $capture.ReturnType -ceq 'VOID') 'RtlCaptureContext has one typed PCONTEXT argument and void return'
    Assert-D1 (($lookup.ParameterTypes -join ',') -ceq 'DWORD64,PDWORD64,PUNWIND_HISTORY_TABLE' -and $lookup.ReturnType -ceq 'PRUNTIME_FUNCTION') 'RtlLookupFunctionEntry uses the three-parameter x64 signature'
    Assert-D1 (($virtual.ParameterTypes -join ',') -ceq 'DWORD,DWORD64,DWORD64,PRUNTIME_FUNCTION,PCONTEXT,PVOID_PTR,PDWORD64,PKNONVOLATILE_CONTEXT_POINTERS' -and $virtual.ReturnType -ceq 'PEXCEPTION_ROUTINE') 'RtlVirtualUnwind matches the selected AMD64 Windows SDK eight-parameter declaration'

    $capturePlan = Get-SharnouWin64CallPlan -Signature (New-D1Signature -Manifest $manifest -Import $capture) -ArgumentCount 1
    Assert-D1 ($capturePlan.Arguments[0].Register -ceq 'RCX' -and $capturePlan.Arguments[0].AbiClass -ceq 'Pointer' -and $capturePlan.FrameSize -eq 0x20 -and $capturePlan.ReturnClass -ceq 'Void') 'CaptureContext pointer and void return are lowered through the shared RCX planner'
    $lookupPlan = Get-SharnouWin64CallPlan -Signature (New-D1Signature -Manifest $manifest -Import $lookup) -ArgumentCount 3
    Assert-D1 ($lookupPlan.Arguments[0].WidthBits -eq 64 -and -not $lookupPlan.Arguments[0].Signed -and $lookupPlan.Arguments[1].Register -ceq 'RDX' -and $lookupPlan.Arguments[2].Register -ceq 'R8' -and $lookupPlan.ReturnClass -ceq 'Pointer') 'LookupFunctionEntry DWORD64, pointer arguments and PRUNTIME_FUNCTION return are typed'
    $virtualPlan = Get-SharnouWin64CallPlan -Signature (New-D1Signature -Manifest $manifest -Import $virtual) -ArgumentCount 8
    Assert-D1 ($virtualPlan.Arguments[0].Register -ceq 'RCX' -and $virtualPlan.Arguments[1].Register -ceq 'RDX' -and $virtualPlan.Arguments[2].Register -ceq 'R8' -and $virtualPlan.Arguments[3].Register -ceq 'R9') 'VirtualUnwind first four arguments use the shared GPR planner'
    Assert-D1 ($virtualPlan.Arguments[4].StackOffset -eq 0x20 -and $virtualPlan.Arguments[5].StackOffset -eq 0x28 -and $virtualPlan.Arguments[6].StackOffset -eq 0x30 -and $virtualPlan.Arguments[7].StackOffset -eq 0x38 -and $virtualPlan.FrameSize -eq 0x40) 'VirtualUnwind ContextRecord, HandlerData, EstablisherFrame and ContextPointers use four aligned outgoing stack slots'
    Assert-D1 ($virtualPlan.ReturnClass -ceq 'Pointer' -and $virtualPlan.ReturnRegister -ceq 'RAX') 'VirtualUnwind exception-routine pointer return is represented in RAX'
    Assert-D1Rejected {
        $bad = New-D1Signature -Manifest $manifest -Import $virtual
        Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 9
    } 'ninth unsupported argument is rejected before emission'

    $layout = Get-SharnouAmd64ContextLayout
    Assert-D1 ($layout.Architecture -ceq 'AMD64' -and $layout.Size -eq 0x4D0 -and $layout.Alignment -eq 16) 'AMD64 CONTEXT size and alignment are pinned'
    $expectedFields = @{
        ContextFlags=0x30; Rbx=0x90; Rsp=0x98; Rbp=0xA0; Rsi=0xA8
        Rdi=0xB0; R12=0xD8; R13=0xE0; R14=0xE8; R15=0xF0; Rip=0xF8
    }
    foreach ($field in $layout.Fields) {
        Assert-D1 ($expectedFields.ContainsKey($field.Name) -and $expectedFields[$field.Name] -eq $field.Offset -and ($field.Offset + $field.Size) -le $layout.Size) ("CONTEXT field offset/bound pinned: " + $field.Name)
    }
    $validStorage = [byte[]]::new(0x4D0 + 0x20)
    Assert-D1 ([bool](Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset 0x10 -Length 0x4D0 -Address ([UInt64]0x100000))) 'aligned bounded CONTEXT region accepted inside guarded owner buffer'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset -1 -Length 0x4D0 -Address ([UInt64]0x100000) } 'negative CONTEXT offset rejected'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset 0x10 -Length 0x4CF -Address ([UInt64]0x100000) } 'truncated CONTEXT length rejected'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset 0x10 -Length 0x4D0 -Address ([UInt64]0x100008) } 'misaligned CONTEXT effective address rejected'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset 0x08 -Length 0x4D0 -Address ([UInt64]0x100000) } 'misaligned CONTEXT offset rejected'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer $validStorage -Offset 0x10 -Length 0x4D0 -Address ([UInt64]::MaxValue) } 'CONTEXT effective-address overflow rejected'
    Assert-D1Rejected { Assert-SharnouAmd64ContextStorage -Buffer ([byte[]]::new(0x4D0)) -Offset 0x10 -Length 0x4D0 -Address ([UInt64]0x100000) } 'out-of-owner CONTEXT range rejected'

    $compilerText = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
    Assert-D1 ($compilerText -match 'function Emit-Win64NativeDescriptorCall' -and $compilerText -match 'Get-Win64CallPlan') 'diagnostic imports remain on the existing compiler-owned descriptor/planner path'
    Assert-D1 ($compilerText -match "-Name 'RtlCaptureContext'" -and $compilerText -match 'Get-SharnouWin64OsUnwindAbiManifest') 'Stage0 loads and registers the diagnostic import contract'
    Assert-D1 ($compilerText -match "Name 'RtlVirtualUnwind' -ParameterTypes @\('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS'\)" -and $manifest.Types.PSObject.Properties['PVOID_PTR']) 'Stage0 preserves the SDK HandlerData placeholder in its typed eight-parameter AMD64 call'

    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $fixturePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Stage0 did not emit the D.1 CONTEXT-capture diagnostic PE.' }
    & $verifierPath -Path $outputPath

    $lines = @(& $outputPath 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = @(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    if ($exitCode -ne 0) { throw "D.1 diagnostic executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    Assert-D1 ($actual.Count -eq 1 -and $actual[0] -ceq '1') 'real Windows RtlCaptureContext writes a bounded, aligned AMD64 context without crossing guard regions'

    Write-Host ''
    Write-Host ("H.4.0-D.1 typed OS imports and bounded CONTEXT storage: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
}
catch {
    Write-Host "H.4.0-D.1: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
