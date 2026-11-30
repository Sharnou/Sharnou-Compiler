[CmdletBinding()]
param(
    [switch]$RecordExistingGaps
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $repoRoot 'Examples\ControlFlow\IfElse.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\PEVerifierAudit'

foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required PE verifier audit input is missing: $required" }
}
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
$basePath = Join-Path $buildRoot 'AuditBaseline.exe'
if (Test-Path -LiteralPath $basePath -PathType Leaf) { Remove-Item -LiteralPath $basePath -Force }
& $compilerPath -Source $fixturePath -Output $basePath
if (-not (Test-Path -LiteralPath $basePath -PathType Leaf)) { throw 'Compiler did not create the PE verifier audit baseline.' }

$script:Checks = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'
$script:Observations = New-Object 'System.Collections.Generic.List[object]'
function Assert-Audit {
    param([bool]$Condition,[string]$Message)
    $script:Checks++
    if (-not $Condition) {
        $script:Failures.Add($Message)
        Write-Host "FAIL: $Message"
    } else {
        Write-Host "PASS: $Message"
    }
}
function Read-AuditU16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'Audit PE read exceeds file bounds (U16).' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'Audit PE read exceeds file bounds (U32).' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-AuditU64 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'Audit PE read exceeds file bounds (U64).' }
    return [BitConverter]::ToUInt64($Bytes,$Offset)
}
function Set-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'Audit PE write exceeds file bounds (U32).' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
}
function Set-AuditU64 {
    param([byte[]]$Bytes,[int]$Offset,[UInt64]$Value)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'Audit PE write exceeds file bounds (U64).' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,8)
}
function Convert-AuditRvaToOffset {
    param([UInt64]$Rva,[UInt64]$Size,[object[]]$Sections,[int]$FileLength)
    $matches = @($Sections | Where-Object {
        $Rva -ge [UInt64]$_.Rva -and
        ($Rva + $Size) -le ([UInt64]$_.Rva + [UInt64]$_.RawSize)
    })
    if ($matches.Count -ne 1) { throw ('Audit RVA 0x{0:X8} size {1} does not map to exactly one raw section.' -f $Rva,$Size) }
    $offset = [UInt64]$matches[0].RawPointer + ($Rva - [UInt64]$matches[0].Rva)
    if (($offset + $Size) -gt [UInt64]$FileLength) { throw 'Audit RVA mapping exceeds file bounds.' }
    return [int]$offset
}
function Get-AuditPeLayout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Audit input is not a bounded MZ image.' }
    $pe = [int](Read-AuditU32 -Bytes $Bytes -Offset 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length) { throw 'Audit PE header offset is invalid.' }
    if ((Read-AuditU32 -Bytes $Bytes -Offset $pe) -ne 0x00004550) { throw 'Audit PE signature is invalid.' }
    $count = [int](Read-AuditU16 -Bytes $Bytes -Offset ($pe + 6))
    $optionalSize = [int](Read-AuditU16 -Bytes $Bytes -Offset ($pe + 20))
    $opt = $pe + 24
    if ($count -le 0 -or $count -gt 96 -or $optionalSize -lt 240 -or ($opt + $optionalSize) -gt $Bytes.Length) { throw 'Audit PE section/optional-header dimensions are invalid.' }
    if ((Read-AuditU16 -Bytes $Bytes -Offset $opt) -ne 0x020B) { throw 'Audit PE is not PE32+.' }
    $sectionTable = $opt + $optionalSize
    if (($sectionTable + ($count * 40)) -gt $Bytes.Length) { throw 'Audit PE section table exceeds file bounds.' }
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i=0; $i -lt $count; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            VirtualSize=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 8))
            Rva=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 12))
            RawSize=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 16))
            RawPointer=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 20))
        })
    }
    $idata = @($sections | Where-Object Name -eq '.idata')
    if ($idata.Count -ne 1) { throw 'Audit PE requires exactly one .idata section.' }
    $importRva = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($opt + 120))
    $importSize = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($opt + 124))
    $iatRva = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($opt + 208))
    $iatSize = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($opt + 212))
    $importOffset = Convert-AuditRvaToOffset -Rva $importRva -Size $importSize -Sections $sections.ToArray() -FileLength $Bytes.Length
    $descriptors = New-Object 'System.Collections.Generic.List[object]'
    $terminatedDescriptors = $false
    for ($descriptorIndex=0; $descriptorIndex -lt 16; $descriptorIndex++) {
        $d = $importOffset + ($descriptorIndex * 20)
        if (($d + 20) -gt ($importOffset + $importSize)) { throw 'Audit import descriptor array is truncated.' }
        $oft = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset $d)
        $firstThunk = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($d + 16))
        $nameRva = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($d + 12))
        $timestamp = Read-AuditU32 -Bytes $Bytes -Offset ($d + 4)
        $forwarder = Read-AuditU32 -Bytes $Bytes -Offset ($d + 8)
        if ($oft -eq 0 -and $firstThunk -eq 0 -and $nameRva -eq 0 -and $timestamp -eq 0 -and $forwarder -eq 0) {
            $terminatedDescriptors = $true
            break
        }
        $lookupRva = if ($oft -ne 0) { $oft } else { $firstThunk }
        $lookupCount = 0
        $lookupTerminated = $false
        for ($thunkIndex=0; $thunkIndex -lt 128; $thunkIndex++) {
            $lookupEntryRva = $lookupRva + ([UInt64]$thunkIndex * 8)
            $lookupEntryOffset = Convert-AuditRvaToOffset -Rva $lookupEntryRva -Size 8 -Sections $sections.ToArray() -FileLength $Bytes.Length
            if ((Read-AuditU64 -Bytes $Bytes -Offset $lookupEntryOffset) -eq 0) {
                $lookupTerminated = $true
                break
            }
            $lookupCount++
        }
        if (-not $lookupTerminated -or $lookupCount -lt 1 -or $firstThunk -eq 0) { throw 'Audit import lookup table is invalid or unterminated.' }
        $iatSpan = [UInt64](($lookupCount + 1) * 8)
        $iatOffset = Convert-AuditRvaToOffset -Rva $firstThunk -Size $iatSpan -Sections $sections.ToArray() -FileLength $Bytes.Length
        $lookupOffset = Convert-AuditRvaToOffset -Rva $lookupRva -Size $iatSpan -Sections $sections.ToArray() -FileLength $Bytes.Length
        $descriptors.Add([pscustomobject]@{
            Index=$descriptorIndex; DescriptorRva=($importRva + ([UInt64]$descriptorIndex * 20)); DescriptorOffset=$d
            LookupRva=$lookupRva; LookupOffset=$lookupOffset; FirstThunkRva=$firstThunk
            IatOffset=$iatOffset; ApiCount=$lookupCount; IatSpan=$iatSpan
            IatTerminatorOffset=($iatOffset + ($lookupCount * 8))
        })
    }
    if (-not $terminatedDescriptors -or $descriptors.Count -lt 1) { throw 'Audit import descriptor table has no bounded all-zero terminator.' }
    return [pscustomobject]@{
        PeOffset=$pe; OptionalHeaderOffset=$opt; Sections=$sections.ToArray()
        ImportRva=$importRva; ImportSize=$importSize; IatRva=$iatRva; IatSize=$iatSize
        Descriptors=$descriptors.ToArray()
    }
}
function Invoke-AuditVerifier {
    param([string]$Path)
    try {
        & $verifierPath -Path $Path | Out-Null
        return [pscustomobject]@{ Accepted=$true; Message='' }
    } catch {
        return [pscustomobject]@{ Accepted=$false; Message=[string]$_.Exception.Message }
    }
}
function Invoke-AuditMutation {
    param([string]$Name,[scriptblock]$Mutation,[string]$ExpectedDiagnostic)
    $image = [IO.File]::ReadAllBytes($basePath)
    $layout = Get-AuditPeLayout -Bytes $image
    & $Mutation $image $layout
    $mutatedPath = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($mutatedPath,$image)
    $observed = Invoke-AuditVerifier -Path $mutatedPath
    $script:Observations.Add([pscustomobject]@{
        case = $Name
        verifier_accepted_malformed_image = [bool]$observed.Accepted
        diagnostic = [string]$observed.Message
    })
    if ($RecordExistingGaps) {
        $gap = $observed.Accepted
        Assert-Audit $gap ("Pre-fix gap reproduced: verifier accepted malformed PE: $Name")
    } else {
        Assert-Audit (-not $observed.Accepted -and
            $observed.Message -match 'PE verification failed:' -and
            $observed.Message.IndexOf($ExpectedDiagnostic,[StringComparison]::OrdinalIgnoreCase) -ge 0) ("Malformed PE rejected with expected diagnostic: $Name")
    }
}
$baselineResult = Invoke-AuditVerifier -Path $basePath
Assert-Audit $baselineResult.Accepted 'Compiler-generated baseline PE is accepted before mutation.'
if (-not $baselineResult.Accepted) { throw "Baseline PE was rejected; mutation audit cannot continue: $($baselineResult.Message)" }

try {
    $layout = Get-AuditPeLayout -Bytes ([IO.File]::ReadAllBytes($basePath))
    Assert-Audit ($layout.Descriptors.Count -ge 2) 'Baseline PE contains multiple independent import descriptors.'
    Assert-Audit ($layout.IatSize -gt 8) 'Baseline IAT directory contains multiple qword entries.'
    $idataSection = @($layout.Sections | Where-Object Name -eq '.idata')
    if ($idataSection.Count -ne 1) { throw 'Audit baseline has no unique .idata section.' }
    Assert-Audit (($layout.IatRva -ge $idataSection[0].Rva) -and
        (($layout.IatRva + $layout.IatSize) -le ($idataSection[0].Rva + $idataSection[0].VirtualSize))) 'Baseline IAT directory is section-backed.'
    $baselineBytes = [IO.File]::ReadAllBytes($basePath)
    $iatDirectoryEnd = [UInt64]($layout.IatRva + $layout.IatSize)
    foreach ($descriptor in $layout.Descriptors) {
        $descriptorIatEnd = [UInt64]($descriptor.FirstThunkRva + $descriptor.IatSpan)
        Assert-Audit (($descriptor.FirstThunkRva -ge $layout.IatRva) -and ($descriptorIatEnd -le $iatDirectoryEnd)) ("Complete FirstThunk array and terminator are inside the IAT directory for descriptor " + $descriptor.Index)
        for ($thunkIndex = 0; $thunkIndex -lt $descriptor.ApiCount; $thunkIndex++) {
            $lookupValue = Read-AuditU64 -Bytes $baselineBytes -Offset ($descriptor.LookupOffset + ($thunkIndex * 8))
            $iatValue = Read-AuditU64 -Bytes $baselineBytes -Offset ($descriptor.IatOffset + ($thunkIndex * 8))
            Assert-Audit ($lookupValue -eq $iatValue) ("Baseline IAT/lookup entry matches for descriptor " + $descriptor.Index + " API " + $thunkIndex)
        }
        $iatTerminator = Read-AuditU64 -Bytes $baselineBytes -Offset $descriptor.IatTerminatorOffset
        Assert-Audit ($iatTerminator -eq 0) ("Baseline IAT has a zero terminator for descriptor " + $descriptor.Index)
    }
    for ($left = 0; $left -lt $layout.Descriptors.Count; $left++) {
        for ($right = $left + 1; $right -lt $layout.Descriptors.Count; $right++) {
            $leftStart = [UInt64]$layout.Descriptors[$left].FirstThunkRva
            $leftEnd = [UInt64]($leftStart + $layout.Descriptors[$left].IatSpan)
            $rightStart = [UInt64]$layout.Descriptors[$right].FirstThunkRva
            $rightEnd = [UInt64]($rightStart + $layout.Descriptors[$right].IatSpan)
            Assert-Audit (-not ($leftStart -lt $rightEnd -and $rightStart -lt $leftEnd)) ("Baseline FirstThunk arrays are disjoint: descriptors " + $left + " and " + $right)
        }
    }

    Invoke-AuditMutation -Name 'IAT-directory-underreported' -ExpectedDiagnostic 'IAT directory does not cover the complete FirstThunk array and null terminator' -Mutation {
        param($image,$info)
        Set-AuditU32 -Bytes $image -Offset ($info.OptionalHeaderOffset + 212) -Value ([UInt32]8)
    }
    Invoke-AuditMutation -Name 'IAT-directory-overlaps-import-directory' -ExpectedDiagnostic 'Import and IAT data directories overlap' -Mutation {
        param($image,$info)
        Set-AuditU32 -Bytes $image -Offset ($info.OptionalHeaderOffset + 208) -Value ([UInt32]$info.ImportRva)
    }
    Invoke-AuditMutation -Name 'IAT-entry-does-not-match-lookup' -ExpectedDiagnostic 'does not match its lookup entry' -Mutation {
        param($image,$info)
        Set-AuditU64 -Bytes $image -Offset $info.Descriptors[0].IatOffset -Value ([UInt64]0x12345678)
    }
    Invoke-AuditMutation -Name 'IAT-null-terminator-overwritten' -ExpectedDiagnostic 'has a nonzero null terminator' -Mutation {
        param($image,$info)
        Set-AuditU64 -Bytes $image -Offset $info.Descriptors[0].IatTerminatorOffset -Value ([UInt64]1)
    }
    Invoke-AuditMutation -Name 'FirstThunk-arrays-overlap' -ExpectedDiagnostic 'FirstThunk arrays for import descriptor indices' -Mutation {
        param($image,$info)
        if ($info.Descriptors.Count -lt 2) { throw 'Overlap mutation requires at least two import descriptors.' }
        Set-AuditU32 -Bytes $image -Offset ($info.Descriptors[1].DescriptorOffset + 16) -Value ([UInt32]$info.Descriptors[0].FirstThunkRva)
    }

    $observationsArray = [object[]]$script:Observations.ToArray()
    $gapCount = @($observationsArray | Where-Object { $_.verifier_accepted_malformed_image }).Count
    $recordMode = if ($RecordExistingGaps) { 'PRE_FIX' } else { 'POST_FIX' }
    Write-Host ('{0} AUDIT OBSERVATION: {1}/{2} malformed images accepted by verifier.' -f $recordMode,$gapCount,$observationsArray.Count)
    $observationPath = Join-Path $buildRoot 'pe-verifier-iat-integrity-observations.v1.json'
    $observationDocument = [pscustomobject]@{
        schema_version = 1
        audit = 'CA-1-PE-VERIFIER-IAT-INTEGRITY'
        baseline_executable_sha256 = [string]((Get-FileHash -LiteralPath $basePath -Algorithm SHA256).Hash.ToLowerInvariant())
        record_mode = [string]$recordMode
        observations = $observationsArray
        malformed_images_accepted = [int]$gapCount
        malformed_images_tested = [int]$observationsArray.Count
        clean_baseline_accepted = [bool]$baselineResult.Accepted
    }
    $observationJson = ConvertTo-Json -InputObject $observationDocument -Depth 8
    if ($observationJson -isnot [string] -or [string]::IsNullOrWhiteSpace($observationJson)) {
        throw 'IAT integrity observation serialization did not produce a non-empty JSON string.'
    }
    [System.IO.File]::WriteAllText($observationPath,[string]$observationJson,[System.Text.UTF8Encoding]::new($false))
    if (-not (Test-Path -LiteralPath $observationPath -PathType Leaf)) { throw 'IAT integrity observation JSON was not persisted.' }
    $null = Get-Content -LiteralPath $observationPath -Raw | ConvertFrom-Json -ErrorAction Stop
    Write-Host 'IAT integrity observation JSON was written and parsed successfully.'
} catch {
    $script:Failures.Add(("AUDIT EXECUTION ERROR: " + $_.Exception.Message))
    if (-not [string]::IsNullOrWhiteSpace([string]$_.ScriptStackTrace)) { Write-Host ('AUDIT STACK: ' + [string]$_.ScriptStackTrace) }
}

if ($script:Failures.Count -gt 0) {
    Write-Host ('PE verifier audit: {0} checks, {1} failures.' -f $script:Checks,$script:Failures.Count)
    foreach($failure in $script:Failures) { Write-Host (' - '+$failure) }
    throw 'PE verifier integrity audit failed.'
}
Write-Host ('PE verifier audit: {0} checks passed.' -f $script:Checks)
