[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$out = Join-Path $root 'Build\CA492VirtualSectionBounds'
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null

function U16([byte[]]$Bytes, [int]$Offset) {
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}
function U32([byte[]]$Bytes, [int]$Offset) {
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}
function W32([byte[]]$Bytes, [int]$Offset, [UInt32]$Value) {
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 4)
}
function Copy-Bytes([byte[]]$Bytes) {
    $copy = [byte[]]::new($Bytes.Length)
    [Buffer]::BlockCopy($Bytes, 0, $copy, 0, $Bytes.Length)
    return ,$copy
}
function Write-AsciiZ([byte[]]$Bytes, [int]$Offset, [string]$Value) {
    $encoded = [Text.Encoding]::ASCII.GetBytes($Value + [char]0)
    if (($Offset -lt 0) -or (($Offset + $encoded.Length) -gt $Bytes.Length)) {
        throw 'Test fixture string write is outside the file.'
    }
    [Buffer]::BlockCopy($encoded, 0, $Bytes, $Offset, $encoded.Length)
}
function Set-FirstImportDllNameRva([byte[]]$Bytes, [UInt32]$Rva, [int]$NameFieldOffset) {
    W32 $Bytes $NameFieldOffset $Rva
}

$script:results = New-Object 'System.Collections.Generic.List[object]'
function Check([string]$Name, [byte[]]$Bytes, [bool]$ExpectedAccept, [string]$ExpectedDiagnostic) {
    $path = Join-Path $out ($Name + '.exe')
    [IO.File]::WriteAllBytes($path, $Bytes)
    $actualAccept = $true
    $actualDiagnostic = ''
    try {
        $null = @(& $verifier -Path $path 2>&1)
    }
    catch {
        $actualAccept = $false
        $actualDiagnostic = [string]$_.Exception.Message
    }
    if ($actualAccept -ne $ExpectedAccept) {
        throw "CA-4.9.2 $Name acceptance mismatch; expected=$ExpectedAccept; actual=$actualAccept; diagnostic=$actualDiagnostic"
    }
    if (-not $ExpectedAccept -and -not $actualDiagnostic.Contains($ExpectedDiagnostic)) {
        throw "CA-4.9.2 $Name diagnostic mismatch; expected='$ExpectedDiagnostic'; actual='$actualDiagnostic'"
    }
    $script:results.Add([pscustomobject]@{
        name = $Name
        expected_accept = $ExpectedAccept
        actual_accept = $actualAccept
        expected_diagnostic = $ExpectedDiagnostic
        actual_diagnostic = $actualDiagnostic
        sha256 = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    })
    Write-Host "CA-4.9.2 PASS: $Name"
}

& $compiler -Source $fixture -Output (Join-Path $out 'baseline.exe')
$baseline = [IO.File]::ReadAllBytes((Join-Path $out 'baseline.exe'))
$pe = [int](U32 $baseline 0x3c)
$optional = $pe + 24
$optionalSize = [int](U16 $baseline ($pe + 20))
$directories = $optional + 112
if ((U16 $baseline $optional) -ne 0x20b -or $optionalSize -lt 240) {
    throw 'CA-4.9.2 fixture must be a complete PE32+ image.'
}

$sections = @{}
$sectionTable = $optional + $optionalSize
$sectionCount = [int](U16 $baseline ($pe + 6))
for ($i = 0; $i -lt $sectionCount; $i++) {
    $header = $sectionTable + ($i * 40)
    $name = [Text.Encoding]::ASCII.GetString($baseline, $header, 8).Trim([char[]]@(0))
    $sections[$name] = [pscustomobject]@{
        Name = $name
        VirtualSize = [UInt64](U32 $baseline ($header + 8))
        Rva = [UInt64](U32 $baseline ($header + 12))
        RawSize = [UInt64](U32 $baseline ($header + 16))
        RawPointer = [UInt64](U32 $baseline ($header + 20))
    }
}
foreach ($required in @('.text', '.rdata', '.idata', '.reloc', '.pdata', '.xdata')) {
    if (-not $sections.ContainsKey($required)) { throw "Missing expected Stage0 section $required." }
}
foreach ($name in @('.text', '.rdata', '.reloc', '.pdata', '.xdata')) {
    if ($sections[$name].RawSize -le $sections[$name].VirtualSize) {
        throw "Fixture no longer has the raw-alignment padding needed for $name."
    }
}
if ($sections['.idata'].RawSize -ne $sections['.idata'].VirtualSize) {
    throw 'Fixture .idata geometry changed; this test must retain the known no-padding import-section control.'
}

$importRva = [UInt64](U32 $baseline ($directories + 8))
$idata = $sections['.idata']
$importRawOffset = [int]($idata.RawPointer + ($importRva - $idata.Rva))
$firstDllNameField = $importRawOffset + 12
$rdata = $sections['.rdata']

Check 'Clean-Stage0-Baseline' (Copy-Bytes $baseline) $true ''

# A one-byte RVA target on the final declared virtual byte is valid, even when
# the section's raw data has alignment padding after that byte.
foreach ($name in @('.text', '.rdata', '.reloc', '.pdata', '.xdata')) {
    $section = $sections[$name]
    $lastVirtualByte = [UInt32]($section.Rva + $section.VirtualSize - 1)
    $bytes = Copy-Bytes $baseline
    W32 $bytes ($directories + (8 * 8)) $lastVirtualByte
    Check ("GlobalPointer-{0}-Last-Virtual-Byte" -f $name.TrimStart('.')) $bytes $true ''
}

# The first raw-only byte is outside the Stage0 logical virtual extent. It must
# fail even though it has a file offset, is below SizeOfImage, and lies within
# SizeOfRawData. Also exercise a deeper raw-padding address for .text.
foreach ($name in @('.text', '.rdata', '.reloc', '.pdata', '.xdata')) {
    $section = $sections[$name]
    $firstRawPaddingByte = [UInt32]($section.Rva + $section.VirtualSize)
    $bytes = Copy-Bytes $baseline
    W32 $bytes ($directories + (8 * 8)) $firstRawPaddingByte
    Check ("GlobalPointer-{0}-First-Raw-Padding-Byte" -f $name.TrimStart('.')) $bytes $false 'not backed by section data.'
}
$text = $sections['.text']
$bytes = Copy-Bytes $baseline
W32 $bytes ($directories + (8 * 8)) ([UInt32]($text.Rva + $text.VirtualSize + 0x40))
Check 'GlobalPointer-Interior-Text-Raw-Padding' $bytes $false 'not backed by section data.'

# The inter-section alignment gap is not owned by either section and must not
# become RVA-backed merely because its address falls below SizeOfImage.
$bytes = Copy-Bytes $baseline
W32 $bytes ($directories + (8 * 8)) ([UInt32]0x1800)
Check 'GlobalPointer-Inter-Section-Alignment-Gap' $bytes $false 'not backed by section data.'

# A directory extent may start in file-backed raw data and still be invalid
# when its end crosses the section's declared virtual extent.
$reloc = $sections['.reloc']
$bytes = Copy-Bytes $baseline
W32 $bytes ($directories + (5 * 8)) ([UInt32]($reloc.Rva + $reloc.VirtualSize - 4))
W32 $bytes ($directories + (5 * 8) + 4) ([UInt32]8)
Check 'BaseRelocation-Range-Crosses-VirtualSize-Into-Raw-Padding' $bytes $false 'Relocation directory is outside .reloc.'

# Import DLL name strings must terminate before the declared virtual extent.
# A normal string wholly inside .rdata is a positive control.
$bytes = Copy-Bytes $baseline
Write-AsciiZ $bytes ([int]($rdata.RawPointer + 0x20)) 'KERNEL32.dll'
Set-FirstImportDllNameRva $bytes ([UInt32]($rdata.Rva + 0x20)) $firstDllNameField
Check 'ImportName-String-Contained-In-VirtualSize' $bytes $true ''

# Start inside VirtualSize, but place the NUL terminator only in raw padding.
# The old raw-size-bounded scan can consume this string; the corrected scan
# must stop at the logical section boundary.
$bytes = Copy-Bytes $baseline
$terminatorCrossingStart = [UInt64]($rdata.Rva + $rdata.VirtualSize - 7)
$terminatorCrossingOffset = [int]($rdata.RawPointer + ($terminatorCrossingStart - $rdata.Rva))
Write-AsciiZ $bytes $terminatorCrossingOffset 'KERNEL32.dll'
Set-FirstImportDllNameRva $bytes ([UInt32]$terminatorCrossingStart) $firstDllNameField
Check 'ImportName-Terminator-In-Raw-Padding' $bytes $false 'Unterminated import string.'

# Starting the string itself in raw padding must fail at the RVA mapping stage.
$bytes = Copy-Bytes $baseline
$paddingStringRva = [UInt32]($rdata.Rva + $rdata.VirtualSize)
$paddingStringOffset = [int]($rdata.RawPointer + $rdata.VirtualSize)
Write-AsciiZ $bytes $paddingStringOffset 'KERNEL32.dll'
Set-FirstImportDllNameRva $bytes $paddingStringRva $firstDllNameField
Check 'ImportName-Starts-In-Raw-Padding' $bytes $false 'not backed by section data.'

$baselineHash = (Get-FileHash -LiteralPath (Join-Path $out 'baseline.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHash = (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash.ToLowerInvariant()
$driverHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$report = [pscustomobject]@{
    schema = 'ca4-9-2-rva-virtual-section-bounds.v1'
    repository = 'Sharnou/Sharnou-Compiler'
    milestone = 'CA-4.9.2'
    tested_commit = $env:GITHUB_SHA
    workflow_run_id = $env:GITHUB_RUN_ID
    workflow_run_attempt = $env:GITHUB_RUN_ATTEMPT
    runner_os = $env:RUNNER_OS
    powershell_version = $PSVersionTable.PSVersion.ToString()
    verifier_sha256 = $verifierHash
    test_driver_sha256 = $driverHash
    baseline = [pscustomobject]@{
        byte_length = $baseline.Length
        sha256 = $baselineHash
        virtual_raw_geometry = @($sections.Values | Sort-Object Rva | ForEach-Object {
            [pscustomobject]@{
                name = $_.Name
                rva = ('0x{0:X8}' -f $_.Rva)
                virtual_size = ('0x{0:X}' -f $_.VirtualSize)
                raw_size = ('0x{0:X}' -f $_.RawSize)
                raw_pointer = ('0x{0:X8}' -f $_.RawPointer)
            }
        })
    }
    case_count = $script:results.Count
    passed = $script:results.Count
    failed = 0
    frozen_e3_2_reference_modified = $false
    historical_m1_m6_reference_modified = $false
    cases = $script:results.ToArray()
}
$reportPath = Join-Path $out 'ca4-9-2-rva-virtual-section-bounds.v1.json'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 10), $utf8NoBom)
Write-Host "CA-4.9.2 PASS: $($script:results.Count) complete virtual-section boundary cases."
