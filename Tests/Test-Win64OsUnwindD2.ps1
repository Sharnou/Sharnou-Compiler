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
function Get-Win64SdkRtlVirtualUnwindDeclaration {
    $sdkRoot = [string]$env:WindowsSdkDir
    if ([string]::IsNullOrWhiteSpace($sdkRoot)) {
        $programFilesX86 = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
        if ([string]::IsNullOrWhiteSpace($programFilesX86)) { $programFilesX86 = 'C:\Program Files (x86)' }
        $sdkRoot = Join-Path $programFilesX86 'Windows Kits\10'
    }
    $sdkVersion = ([string]$env:WindowsSDKVersion).TrimEnd('\')
    $versions = @()
    if (-not [string]::IsNullOrWhiteSpace($sdkVersion)) { $versions += $sdkVersion }
    $versions += @('10.0.26100.0','10.0.22621.0')
    $candidates = [System.Collections.Generic.List[string]]::new()
    foreach($version in ($versions | Select-Object -Unique)){
        foreach($subdir in @('um','shared','km')){
            $candidates.Add((Join-Path $sdkRoot ("Include\{0}\{1}\winnt.h" -f $version,$subdir)))
            $candidates.Add((Join-Path $sdkRoot ("Include\{0}\{1}\ntamd64.h" -f $version,$subdir)))
        }
    }
    foreach($path in $candidates){
        if(-not (Test-Path -LiteralPath $path -PathType Leaf)){continue}
        $header=[IO.File]::ReadAllText($path)
        $matches=[regex]::Matches($header,'(?is)\bRtlVirtualUnwind\s*\((?<parameters>[^;]*?)\)\s*;')
        foreach($match in $matches){
            $parameters=@($match.Groups['parameters'].Value.Split(',') | ForEach-Object {$_.Trim()})
            if($parameters.Count -ge 5 -and $parameters[4] -match '\bContextRecord\b'){
                return [pscustomobject]@{Path=$path;Parameters=$parameters;Text=$match.Value}
            }
        }
    }
    throw "Could not locate the selected Windows SDK RtlVirtualUnwind declaration under '$sdkRoot'."
}
function Read-U16At {
    param([byte[]] $Bytes,[int] $Offset)
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32At {
    param([byte[]] $Bytes,[int] $Offset)
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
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
    $sdkUnwindDeclaration=Get-Win64SdkRtlVirtualUnwindDeclaration
    Write-Host ("D.2 selected Windows SDK header: {0}" -f $sdkUnwindDeclaration.Path)
    Write-Host ("D.2 SDK RtlVirtualUnwind parameter count: {0}" -f $sdkUnwindDeclaration.Parameters.Count)
    Write-Host ("D.2 SDK RtlVirtualUnwind parameters: {0}" -f ($sdkUnwindDeclaration.Parameters -join ' | '))
    Assert-D2 ($sdkUnwindDeclaration.Parameters.Count -eq 8 -and
        $sdkUnwindDeclaration.Parameters[5] -match '\bPVOID\s*\*\s*HandlerData\b' -and
        $sdkUnwindDeclaration.Parameters[6] -match '\bPDWORD64\s+EstablisherFrame\b' -and
        $sdkUnwindDeclaration.Parameters[7] -match '\bPKNONVOLATILE_CONTEXT_POINTERS\s+ContextPointers\b') 'selected AMD64 SDK declares HandlerData, EstablisherFrame and ContextPointers as parameters 6-8'
    $manifest=Get-SharnouWin64OsUnwindAbiManifest
    $lookup=$manifest.Imports | Where-Object Name -ceq 'RtlLookupFunctionEntry' | Select-Object -First 1
    $virtual=$manifest.Imports | Where-Object Name -ceq 'RtlVirtualUnwind' | Select-Object -First 1
    Assert-D2 ($null -ne $lookup -and ($lookup.ParameterTypes -join ',') -ceq 'DWORD64,PDWORD64,PUNWIND_HISTORY_TABLE' -and $lookup.ReturnType -ceq 'PRUNTIME_FUNCTION') 'RtlLookupFunctionEntry exact AMD64 signature'
    Assert-D2 ($null -ne $virtual -and ($virtual.ParameterTypes -join ',') -ceq 'DWORD,DWORD64,DWORD64,PRUNTIME_FUNCTION,PCONTEXT,PVOID_PTR,PDWORD64,PKNONVOLATILE_CONTEXT_POINTERS' -and $virtual.ReturnType -ceq 'PEXCEPTION_ROUTINE') 'RtlVirtualUnwind exact eight-parameter AMD64 SDK signature'

    $lookupPlan=Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $lookup) -ArgumentCount 3
    Assert-D2 ($lookupPlan.Arguments[0].Register -ceq 'RCX' -and $lookupPlan.Arguments[1].Register -ceq 'RDX' -and $lookupPlan.Arguments[2].Register -ceq 'R8' -and $lookupPlan.ReturnClass -ceq 'Pointer') 'lookup ControlPc/ImageBase/history arguments use shared planner and pointer return'
    $virtualPlan=Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $virtual) -ArgumentCount 8
    Assert-D2 ($virtualPlan.Arguments[0].Register -ceq 'RCX' -and $virtualPlan.Arguments[1].Register -ceq 'RDX' -and $virtualPlan.Arguments[2].Register -ceq 'R8' -and $virtualPlan.Arguments[3].Register -ceq 'R9') 'virtual-unwind first four arguments use RCX/RDX/R8/R9'
    Assert-D2 ($virtualPlan.Arguments[4].StackOffset -eq 0x20 -and $virtualPlan.Arguments[5].StackOffset -eq 0x28 -and $virtualPlan.Arguments[6].StackOffset -eq 0x30 -and $virtualPlan.Arguments[7].StackOffset -eq 0x38 -and $virtualPlan.FrameSize -eq 0x40) 'virtual-unwind ContextRecord/HandlerData/EstablisherFrame/ContextPointers use the four SDK stack slots'
    Assert-D2Rejected { Get-SharnouWin64CallPlan -Signature (New-D2Signature -Manifest $manifest -Import $virtual) -ArgumentCount 9 } 'ninth unsupported argument rejected'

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

    # Emit an independent byte-level summary of the actual image's exception
    # directory before execution. This distinguishes a valid OS lookup from
    # malformed RUNTIME_FUNCTION/UNWIND_INFO data that the verifier might miss.
    $image=[IO.File]::ReadAllBytes($outputPath)
    $pe=[int](Read-U32At -Bytes $image -Offset 0x3C)
    $optional=$pe+24
    $optionalSize=[int](Read-U16At -Bytes $image -Offset ($pe+20))
    $sectionTable=$optional+$optionalSize
    $sections=@{}
    $sectionCount=[int](Read-U16At -Bytes $image -Offset ($pe+6))
    for($sectionIndex=0;$sectionIndex -lt $sectionCount;$sectionIndex++){
        $header=$sectionTable+($sectionIndex*40)
        $name=[Text.Encoding]::ASCII.GetString($image,$header,8).Trim([char[]]@(0))
        $sections[$name]=[pscustomobject]@{
            Rva=[UInt32](Read-U32At -Bytes $image -Offset ($header+12))
            VirtualSize=[UInt32](Read-U32At -Bytes $image -Offset ($header+8))
            RawPointer=[UInt32](Read-U32At -Bytes $image -Offset ($header+20))
        }
    }
    foreach($requiredSection in @('.text','.pdata','.xdata')){
        if(-not $sections.ContainsKey($requiredSection)){throw "D.2 diagnostic PE is missing $requiredSection."}
    }
    $exceptionRva=[UInt32](Read-U32At -Bytes $image -Offset ($optional+136))
    $exceptionSize=[UInt32](Read-U32At -Bytes $image -Offset ($optional+140))
    if($exceptionRva -ne $sections['.pdata'].Rva -or
       $exceptionSize -ne $sections['.pdata'].VirtualSize -or
       ($exceptionSize%12) -ne 0 -or
       $exceptionSize -ne 24){
        throw "D.2 PE must contain exactly two bounded RUNTIME_FUNCTION entries; RVA=$exceptionRva size=$exceptionSize."
    }
    $pdataOffset=[int]$sections['.pdata'].RawPointer
    $xdata=$sections['.xdata']
    for($runtimeIndex=0;$runtimeIndex -lt 2;$runtimeIndex++){
        $record=$pdataOffset+($runtimeIndex*12)
        $begin=[UInt32](Read-U32At -Bytes $image -Offset $record)
        $end=[UInt32](Read-U32At -Bytes $image -Offset ($record+4))
        $unwindRva=[UInt32](Read-U32At -Bytes $image -Offset ($record+8))
        if($begin -lt $sections['.text'].Rva -or $end -le $begin -or
           $end -gt ($sections['.text'].Rva+$sections['.text'].VirtualSize) -or
           $unwindRva -lt $xdata.Rva -or $unwindRva -ge ($xdata.Rva+$xdata.VirtualSize)){
            throw "D.2 RUNTIME_FUNCTION $runtimeIndex has an out-of-section range or unwind RVA."
        }
        $unwindOffset=[int]($xdata.RawPointer+($unwindRva-$xdata.Rva))
        $versionFlags=[int]$image[$unwindOffset]
        $prologueSize=[int]$image[$unwindOffset+1]
        $codeCount=[int]$image[$unwindOffset+2]
        $frameByte=[int]$image[$unwindOffset+3]
        $codeHex=[BitConverter]::ToString($image,$unwindOffset+4,[Math]::Min(16,($xdata.VirtualSize-($unwindRva-$xdata.Rva))-4))
        Write-Host ("D.2 PE unwind[{0}]: begin=0x{1:X8} end=0x{2:X8} xdata=0x{3:X8} ver={4} flags={5} prolog={6} count={7} frame=0x{8:X2} codes={9}" -f $runtimeIndex,$begin,$end,$unwindRva,($versionFlags -band 7),($versionFlags -shr 3),$prologueSize,$codeCount,$frameByte,$codeHex)
        if(($versionFlags -band 7) -ne 1 -or ($versionFlags -shr 3) -ne 0 -or
           $prologueSize -ne 21 -or $codeCount -ne 4 -or $frameByte -ne 0x05){
            throw "D.2 RUNTIME_FUNCTION $runtimeIndex has unexpected version/flags/prologue/code-count/frame-register metadata."
        }
    }

    $lines=@(& $outputPath 2>&1)
    $exitCode=$LASTEXITCODE
    $actual=@(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    if ($exitCode -ne 0) { throw "D.2 native executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    Write-Host ("D.2 diagnostic stage output: [{0}]" -f ($actual -join ','))
    Assert-D2 ($actual.Count -ge 1 -and $actual[-1] -ceq '1') 'real Windows RtlVirtualUnwind recovered the exact independent caller oracle; all frame and canary checks passed'

    Write-Host ''
    Write-Host ("H.4.0-D.2 one-frame Windows OS unwind: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
}
catch {
    Write-Host "H.4.0-D.2: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
