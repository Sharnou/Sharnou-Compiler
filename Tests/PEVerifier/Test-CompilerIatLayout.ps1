[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture = Join-Path $root 'Examples\ControlFlow\IfElse.sharnou'
$buildRoot = Join-Path $root 'Build\CompilerIatLayout'
$output = Join-Path $buildRoot 'CanonicalIatLayout.exe'
foreach ($path in @($compiler,$verifier,$fixture)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required IAT-layout test input is missing: $path" }
}

$script:Checks = 0
function Assert-IatLayout {
    param([bool]$Condition,[string]$Message)
    $script:Checks++
    if (-not $Condition) { throw "CA-1.2 FAIL: $Message" }
    Write-Host "PASS: $Message"
}
function Read-IatU16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'PE U16 read exceeds file bounds.' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-IatU32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'PE U32 read exceeds file bounds.' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-IatU64 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'PE U64 read exceeds file bounds.' }
    return [BitConverter]::ToUInt64($Bytes,$Offset)
}
function Convert-IatRvaToOffset {
    param([UInt64]$Rva,[UInt64]$Size,[object[]]$Sections,[int]$FileLength)
    $matches = @($Sections | Where-Object {
        $Rva -ge [UInt64]$_.Rva -and
        ($Rva + $Size) -le ([UInt64]$_.Rva + [UInt64]$_.RawSize)
    })
    if ($matches.Count -ne 1) { throw ('RVA 0x{0:X8} size {1} is not backed by exactly one PE section.' -f $Rva,$Size) }
    $offset = [UInt64]$matches[0].RawPointer + ($Rva - [UInt64]$matches[0].Rva)
    if (($offset + $Size) -gt [UInt64]$FileLength) { throw 'RVA-to-file mapping exceeds PE file bounds.' }
    return [int]$offset
}

New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
if (Test-Path -LiteralPath $output -PathType Leaf) { Remove-Item -LiteralPath $output -Force }
& $compiler -Source $fixture -Output $output
if (-not (Test-Path -LiteralPath $output -PathType Leaf)) { throw 'Stage0 did not produce the canonical IAT test executable.' }
& $verifier -Path $output | Out-Null
Assert-IatLayout $true 'Compiler-generated PE is accepted by the independently hardened verifier.'

$bytes = [IO.File]::ReadAllBytes($output)
if ($bytes.Length -lt 0x400 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'Generated image does not have a bounded MZ header.' }
$pe = [int](Read-IatU32 -Bytes $bytes -Offset 0x3C)
if ((Read-IatU32 -Bytes $bytes -Offset $pe) -ne 0x00004550) { throw 'Generated image PE signature is invalid.' }
$sectionCount = [int](Read-IatU16 -Bytes $bytes -Offset ($pe + 6))
$optionalSize = [int](Read-IatU16 -Bytes $bytes -Offset ($pe + 20))
$optional = $pe + 24
if ((Read-IatU16 -Bytes $bytes -Offset $optional) -ne 0x020B) { throw 'Generated image is not PE32+.' }
$sectionTable = $optional + $optionalSize
$sections = New-Object 'System.Collections.Generic.List[object]'
for ($i=0; $i -lt $sectionCount; $i++) {
    $h = $sectionTable + ($i * 40)
    $name = [Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
    $sections.Add([pscustomobject]@{
        Name=$name
        VirtualSize=[UInt64](Read-IatU32 -Bytes $bytes -Offset ($h + 8))
        Rva=[UInt64](Read-IatU32 -Bytes $bytes -Offset ($h + 12))
        RawSize=[UInt64](Read-IatU32 -Bytes $bytes -Offset ($h + 16))
        RawPointer=[UInt64](Read-IatU32 -Bytes $bytes -Offset ($h + 20))
    })
}
$idata = @($sections | Where-Object Name -eq '.idata')
if ($idata.Count -ne 1) { throw 'Generated image does not contain exactly one .idata section.' }
$idata = $idata[0]

$importRva = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($optional + 120))
$importSize = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($optional + 124))
$iatRva = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($optional + 208))
$iatSize = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($optional + 212))
$importOffset = Convert-IatRvaToOffset -Rva $importRva -Size $importSize -Sections $sections.ToArray() -FileLength $bytes.Length

Assert-IatLayout ($importSize -eq 0xF0) 'Import directory reserves eleven descriptors plus one full null descriptor.'
Assert-IatLayout ($importRva -ge $idata.Rva -and ($importRva + $importSize) -le ($idata.Rva + $idata.RawSize)) 'Import directory is wholly backed by .idata.'
Assert-IatLayout ($iatRva -ge $idata.Rva -and ($iatRva + $iatSize) -le ($idata.Rva + $idata.RawSize)) 'IAT directory is wholly backed by .idata.'
Assert-IatLayout (-not ($importRva -lt ($iatRva + $iatSize) -and $iatRva -lt ($importRva + $importSize))) 'Import descriptor directory and IAT data directory do not overlap.'

$descriptorRecords = New-Object 'System.Collections.Generic.List[object]'
$iatRanges = New-Object 'System.Collections.Generic.List[object]'
$apiTotal = 0
$nullDescriptorFound = $false
for ($descriptorIndex=0; $descriptorIndex -lt 16; $descriptorIndex++) {
    $descriptorOffset = $importOffset + ($descriptorIndex * 20)
    if (($descriptorOffset + 20) -gt ($importOffset + $importSize)) { throw 'Import descriptor array is truncated before its null descriptor.' }
    $oft = [UInt64](Read-IatU32 -Bytes $bytes -Offset $descriptorOffset)
    $timestamp = Read-IatU32 -Bytes $bytes -Offset ($descriptorOffset + 4)
    $forwarder = Read-IatU32 -Bytes $bytes -Offset ($descriptorOffset + 8)
    $nameRva = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($descriptorOffset + 12))
    $firstThunk = [UInt64](Read-IatU32 -Bytes $bytes -Offset ($descriptorOffset + 16))
    if ($oft -eq 0 -and $timestamp -eq 0 -and $forwarder -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0) {
        $nullDescriptorFound = $true
        break
    }
    if ($oft -eq 0 -or $nameRva -eq 0 -or $firstThunk -eq 0) { throw ('Import descriptor {0} is missing OFT, Name or FirstThunk.' -f $descriptorIndex) }
    if (($oft % 8) -ne 0 -or ($firstThunk % 8) -ne 0) { throw ('Import descriptor {0} has a misaligned lookup or IAT pointer.' -f $descriptorIndex) }

    $lookupValues = New-Object 'System.Collections.Generic.List[UInt64]'
    $lookupTerminated = $false
    for ($thunkIndex=0; $thunkIndex -lt 128; $thunkIndex++) {
        $lookupRva = $oft + ([UInt64]$thunkIndex * 8)
        $lookupOffset = Convert-IatRvaToOffset -Rva $lookupRva -Size 8 -Sections $sections.ToArray() -FileLength $bytes.Length
        $value = Read-IatU64 -Bytes $bytes -Offset $lookupOffset
        if ($value -eq 0) { $lookupTerminated = $true; break }
        $lookupValues.Add($value)
    }
    if (-not $lookupTerminated -or $lookupValues.Count -eq 0) { throw ('Lookup table for descriptor {0} has no bounded null terminator.' -f $descriptorIndex) }
    $arrayBytes = [UInt64](($lookupValues.Count + 1) * 8)
    $iatEnd = $firstThunk + $arrayBytes
    if ($firstThunk -lt $iatRva -or $iatEnd -gt ($iatRva + $iatSize)) { throw ('IAT directory does not cover descriptor {0} and its null qword.' -f $descriptorIndex) }
    $iatOffset = Convert-IatRvaToOffset -Rva $firstThunk -Size $arrayBytes -Sections $sections.ToArray() -FileLength $bytes.Length
    for ($thunkIndex=0; $thunkIndex -lt $lookupValues.Count; $thunkIndex++) {
        $iatValue = Read-IatU64 -Bytes $bytes -Offset ($iatOffset + ($thunkIndex * 8))
        if ($iatValue -ne $lookupValues[$thunkIndex]) { throw ('IAT/lookup mismatch in descriptor {0}, slot {1}.' -f $descriptorIndex,$thunkIndex) }
    }
    $iatTerminator = Read-IatU64 -Bytes $bytes -Offset ($iatOffset + ($lookupValues.Count * 8))
    if ($iatTerminator -ne 0) { throw ('IAT terminator for descriptor {0} is nonzero.' -f $descriptorIndex) }

    $relativeStart = [int]($firstThunk - $idata.Rva)
    $relativeEnd = [int]($iatEnd - $idata.Rva)
    $iatRanges.Add([pscustomobject]@{ Index=$descriptorIndex; Start=$relativeStart; End=$relativeEnd; ApiCount=$lookupValues.Count })
    $descriptorRecords.Add([pscustomobject]@{ Index=$descriptorIndex; FirstThunk=$relativeStart; ApiCount=$lookupValues.Count })
    $apiTotal += $lookupValues.Count
}
if (-not $nullDescriptorFound) { throw 'Import descriptor table has no fully zeroed 20-byte terminator.' }
Assert-IatLayout ($descriptorRecords.Count -eq 11) 'Exactly eleven import descriptors precede the null descriptor.'
Assert-IatLayout ($apiTotal -eq 33) 'All 33 API imports are represented by independent IAT slots.'

$expectedFirstThunkOffsets = @(0x70,0x90,0xA0,0xF0,0x130,0x140,0x150,0x168,0x178,0x1A0,0x1B0)
$expectedApiCounts = @(3,1,9,7,1,1,2,1,4,1,3)
for ($i=0; $i -lt 11; $i++) {
    Assert-IatLayout ($descriptorRecords[$i].FirstThunk -eq $expectedFirstThunkOffsets[$i]) ('Descriptor {0} uses its reviewed non-overlapping FirstThunk base.' -f $i)
    Assert-IatLayout ($descriptorRecords[$i].ApiCount -eq $expectedApiCounts[$i]) ('Descriptor {0} retains its reviewed API count.' -f $i)
}
Assert-IatLayout ($iatRanges[7].End -eq $iatRanges[8].Start) 'Descriptor 7 null qword ends exactly where descriptor 8 IAT begins.'
Assert-IatLayout ($iatRanges[8].End -eq $iatRanges[9].Start) 'Descriptor 8 IAT including terminator ends exactly where descriptor 9 begins.'
Assert-IatLayout ($iatRanges[9].End -eq $iatRanges[10].Start) 'Descriptor 9 IAT including terminator ends exactly where descriptor 10 begins.'

$sorted = @($iatRanges.ToArray() | Sort-Object Start)
$cursor = [int]($iatRva - $idata.Rva)
foreach ($range in $sorted) {
    if ($range.Start -ne $cursor) { throw ('IAT ranges have a gap or overlap before descriptor {0}.' -f $range.Index) }
    $cursor = $range.End
}
Assert-IatLayout ($cursor -eq (($iatRva - $idata.Rva) + $iatSize)) 'IAT directory exactly covers the packed eleven arrays and all terminators.'
Assert-IatLayout (($iatRva - $idata.Rva) -eq 0x70 -and $iatSize -eq 0x160) 'IAT directory is derived as .idata+0x70 through .idata+0x1D0.'

$hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host ("CA-1.2 compiler IAT layout: {0} checks passed; 0 failed. PE SHA-256 {1}" -f $script:Checks,$hash) -ForegroundColor Green
