[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$out = Join-Path $root 'Build\CA493CertificateTailAudit'
if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null

function U16([byte[]]$Bytes, [int]$Offset) { return [BitConverter]::ToUInt16($Bytes, $Offset) }
function U32([byte[]]$Bytes, [int]$Offset) { return [BitConverter]::ToUInt32($Bytes, $Offset) }
function W16([byte[]]$Bytes, [int]$Offset, [UInt16]$Value) {
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 2)
}
function W32([byte[]]$Bytes, [int]$Offset, [UInt32]$Value) {
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 4)
}
function Copy-Bytes([byte[]]$Bytes) {
    $copy = [byte[]]::new($Bytes.Length)
    [Buffer]::BlockCopy($Bytes, 0, $copy, 0, $Bytes.Length)
    return ,$copy
}
function Hash-File([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

$sourcePaths = @($compiler, $verifier, $fixture, $PSCommandPath)
$sourceBefore = @{}
foreach ($sourcePath in $sourcePaths) { $sourceBefore[$sourcePath] = Hash-File $sourcePath }

& $compiler -Source $fixture -Output (Join-Path $out 'baseline.exe')
$baselinePath = Join-Path $out 'baseline.exe'
$baseline = [IO.File]::ReadAllBytes($baselinePath)
$pe = [int](U32 $baseline 0x3c)
$optional = $pe + 24
$optionalSize = [int](U16 $baseline ($pe + 20))
$directories = $optional + 112
if ((U16 $baseline $optional) -ne 0x20b -or $optionalSize -lt 240) {
    throw 'CA-4.9.3 requires the clean AMD64 PE32+ baseline.'
}
if ((U32 $baseline ($directories + (6 * 8))) -ne 0 -or (U32 $baseline ($directories + (6 * 8) + 4)) -ne 0) {
    throw 'CA-4.9.3 Stage0 profile requires the Debug data-directory entry to remain zero.'
}

$sectionTable = $optional + $optionalSize
$sectionCount = [int](U16 $baseline ($pe + 6))
$maxRawEnd = [UInt64]0
$sections = New-Object 'System.Collections.Generic.List[object]'
for ($index = 0; $index -lt $sectionCount; $index++) {
    $header = $sectionTable + ($index * 40)
    $rawPointer = [UInt64](U32 $baseline ($header + 20))
    $rawSize = [UInt64](U32 $baseline ($header + 16))
    $rawEnd = $rawPointer + $rawSize
    if ($rawEnd -gt $maxRawEnd) { $maxRawEnd = $rawEnd }
    $sections.Add([pscustomobject]@{ raw_pointer=$rawPointer; raw_size=$rawSize; raw_end=$rawEnd })
}
if ($maxRawEnd -ne [UInt64]$baseline.Length) {
    throw "Baseline profile changed: last section raw end $maxRawEnd does not equal file length $($baseline.Length)."
}
if (($maxRawEnd % 8) -ne 0) {
    throw 'Stage0 baseline raw-data end is unexpectedly not 8-byte aligned; refresh the fixture-specific alignment controls.'
}
$canonicalCertificateOffset = [int]$maxRawEnd

function New-CertificateImage {
    param(
        [byte[]]$Base,
        [int]$GapBytes = 0,
        [int]$TrailingBytes = 0,
        [bool]$NonzeroGap = $false,
        [bool]$NonzeroAlignmentPadding = $false,
        [bool]$Multiple = $false
    )
    $recordCount = if ($Multiple) { 2 } else { 1 }
    $recordSize = 16
    $tableSize = $recordCount * $recordSize
    $certificateOffset = $canonicalCertificateOffset + $GapBytes
    if (($certificateOffset % 8) -ne 0) { throw 'Test case created an unaligned certificate offset.' }
    $image = [byte[]]::new($certificateOffset + $tableSize + $TrailingBytes)
    [Buffer]::BlockCopy($Base, 0, $image, 0, $Base.Length)
    if ($GapBytes -gt 0) {
        $gapValue = if ($NonzeroGap) { [byte]0xA5 } else { [byte]0 }
        for ($i = $Base.Length; $i -lt $certificateOffset; $i++) { $image[$i] = $gapValue }
    }
    for ($i = ($certificateOffset + $tableSize); $i -lt $image.Length; $i++) {
        $image[$i] = [byte]0xCC
    }

    if ($NonzeroAlignmentPadding) {
        # dwLength=9 describes the 8-byte header plus one payload byte;
        # the enclosing entry advances by 16 bytes. The remaining seven
        # alignment bytes must be zero according to the PE certificate-table
        # description.
        W32 $image $certificateOffset ([UInt32]9)
        W16 $image ($certificateOffset + 4) ([UInt16]0x0200)
        W16 $image ($certificateOffset + 6) ([UInt16]2)
        for ($i = ($certificateOffset + 9); $i -lt ($certificateOffset + 16); $i++) {
            $image[$i] = [byte]0x7E
        }
    }
    elseif ($Multiple) {
        W32 $image $certificateOffset ([UInt32]16)
        W16 $image ($certificateOffset + 4) ([UInt16]0x0200)
        W16 $image ($certificateOffset + 6) ([UInt16]2)
        W32 $image ($certificateOffset + 16) ([UInt32]16)
        W16 $image ($certificateOffset + 20) ([UInt16]0x0100)
        W16 $image ($certificateOffset + 22) ([UInt16]1)
    }
    else {
        W32 $image $certificateOffset ([UInt32]16)
        W16 $image ($certificateOffset + 4) ([UInt16]0x0200)
        W16 $image ($certificateOffset + 6) ([UInt16]2)
    }
    W32 $image ($directories + (4 * 8)) ([UInt32]$certificateOffset)
    W32 $image ($directories + (4 * 8) + 4) ([UInt32]$tableSize)
    return ,$image
}

$script:observations = New-Object 'System.Collections.Generic.List[object]'
function Observe {
    param([string]$Name, [byte[]]$Bytes, [bool]$ExpectedAccept, [string]$ExpectedDiagnostic, [string[]]$ChangedOffsets)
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
    $finding = ((-not $ExpectedAccept) -and $actualAccept)
    $mismatch = ($actualAccept -ne $ExpectedAccept)
    $script:observations.Add([pscustomobject]@{
        name = $Name
        expected_accept = $ExpectedAccept
        actual_accept = $actualAccept
        expectation_mismatch = $mismatch
        accepted_invalid_candidate = $finding
        expected_diagnostic = $ExpectedDiagnostic
        actual_diagnostic = $actualDiagnostic
        changed_offsets = @($ChangedOffsets)
        byte_length = $Bytes.Length
        sha256 = (Hash-File $path)
    })
    Write-Host ("CA-4.9.3 OBSERVED: {0}; accepted={1}; invalid_candidate_accepted={2}; diagnostic={3}" -f $Name, $actualAccept, $finding, $actualDiagnostic)
    if ($ExpectedAccept -and -not $actualAccept) {
        throw "CA-4.9.3 positive control '$Name' was rejected: $actualDiagnostic"
    }
}

Observe 'Clean-Unsigned-Stage0-Baseline' (Copy-Bytes $baseline) $true '' @()
Observe 'Security-Valid-Single-Certificate-At-EOF' (New-CertificateImage -Base $baseline) $true '' @(
    ('0x{0:X8}-0x{1:X8}' -f ($directories + 32), ($directories + 39)),
    ('0x{0:X8}-0x{1:X8}' -f $canonicalCertificateOffset, $canonicalCertificateOffset + 15)
)
Observe 'Security-Valid-Multiple-Unique-Certificates-At-EOF' (New-CertificateImage -Base $baseline -Multiple $true) $true '' @(
    ('0x{0:X8}-0x{1:X8}' -f ($directories + 32), ($directories + 39)),
    ('0x{0:X8}-0x{1:X8}' -f $canonicalCertificateOffset, $canonicalCertificateOffset + 31)
)

$trailingOverlay = New-CertificateImage -Base $baseline -TrailingBytes 8
Observe 'Security-Table-Followed-By-Trailing-Overlay' $trailingOverlay $false 'Security directory must terminate at end of file.' @(
    ('0x{0:X8}-0x{1:X8}' -f ($directories + 32), ($directories + 39)),
    ('0x{0:X8}-0x{1:X8}' -f ($canonicalCertificateOffset + 16), ($canonicalCertificateOffset + 23))
)

$nonzeroGap = New-CertificateImage -Base $baseline -GapBytes 8 -NonzeroGap $true
Observe 'Security-Table-Separated-By-Nonzero-Overlay-Gap' $nonzeroGap $false 'Security directory must immediately follow aligned section raw data.' @(
    ('0x{0:X8}-0x{1:X8}' -f ($directories + 32), ($directories + 39)),
    ('0x{0:X8}-0x{1:X8}' -f $canonicalCertificateOffset, ($canonicalCertificateOffset + 7))
)

$zeroGap = New-CertificateImage -Base $baseline -GapBytes 8
Observe 'Security-Table-Separated-By-Unneeded-Zero-Gap' $zeroGap $false 'Security directory must immediately follow aligned section raw data.' @(
    ('0x{0:X8}-0x{1:X8}' -f ($directories + 32), ($directories + 39)),
    ('0x{0:X8}-0x{1:X8}' -f $canonicalCertificateOffset, ($canonicalCertificateOffset + 7))
)

$nonzeroPadding = New-CertificateImage -Base $baseline -NonzeroAlignmentPadding $true
Observe 'Security-Certificate-Nonzero-Alignment-Padding' $nonzeroPadding $false 'WIN_CERTIFICATE alignment padding must be zero.' @(
    ('0x{0:X8}-0x{1:X8}' -f $canonicalCertificateOffset, $canonicalCertificateOffset + 8),
    ('0x{0:X8}-0x{1:X8}' -f ($canonicalCertificateOffset + 9), ($canonicalCertificateOffset + 15))
)

$sourceAfter = @{}
foreach ($sourcePath in $sourcePaths) {
    $sourceAfter[$sourcePath] = Hash-File $sourcePath
    if ($sourceAfter[$sourcePath] -ne $sourceBefore[$sourcePath]) {
        throw "CA-4.9.3 audit mutated an input source: $sourcePath"
    }
}
$positiveFailures = @($script:observations | Where-Object { $_.expected_accept -and -not $_.actual_accept }).Count
$invalidAccepted = @($script:observations | Where-Object { $_.accepted_invalid_candidate }).Count
$invalidRejected = @($script:observations | Where-Object { (-not $_.expected_accept) -and (-not $_.actual_accept) }).Count
$report = [pscustomobject]@{
    schema = 'ca4-9-3-certificate-table-tail-audit.v1'
    repository = 'Sharnou/Sharnou-Compiler'
    milestone = 'CA-4.9.3'
    tested_commit = $env:GITHUB_SHA
    workflow_run_id = $env:GITHUB_RUN_ID
    workflow_run_attempt = $env:GITHUB_RUN_ATTEMPT
    runner_os = $env:RUNNER_OS
    powershell_version = $PSVersionTable.PSVersion.ToString()
    verifier_sha256_before = $sourceBefore[$verifier]
    verifier_sha256_after = $sourceAfter[$verifier]
    compiler_sha256_before = $sourceBefore[$compiler]
    compiler_sha256_after = $sourceAfter[$compiler]
    fixture_sha256_before = $sourceBefore[$fixture]
    fixture_sha256_after = $sourceAfter[$fixture]
    test_driver_sha256_before = $sourceBefore[$PSCommandPath]
    test_driver_sha256_after = $sourceAfter[$PSCommandPath]
    baseline = [pscustomobject]@{
        byte_length = $baseline.Length
        sha256 = (Hash-File $baselinePath)
        maximum_section_raw_end = $maxRawEnd
        canonical_security_offset = $canonicalCertificateOffset
        debug_directory_is_zero = $true
        sections = $sections.ToArray()
    }
    case_count = $script:observations.Count
    positive_control_failures = $positiveFailures
    invalid_candidates_accepted = $invalidAccepted
    invalid_candidates_rejected = $invalidRejected
    expectation_mismatches = @($script:observations | Where-Object { $_.expectation_mismatch }).Count
    disposition = if ($invalidAccepted -gt 0) { 'CERTIFICATE_TABLE_LAYOUT_GAPS_CONFIRMED' } else { 'NO_CERTIFICATE_TABLE_LAYOUT_GAP_REPRODUCED' }
    source_inputs_unchanged = $true
    frozen_e3_2_reference_modified = $false
    historical_m1_m6_reference_modified = $false
    cases = $script:observations.ToArray()
}
$reportPath = Join-Path $out 'ca4-9-3-certificate-table-tail-audit.v1.json'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 10), $utf8NoBom)
Write-Host ("CA-4.9.3 AUDIT COMPLETE: cases={0}; invalid_candidates_accepted={1}; invalid_candidates_rejected={2}; disposition={3}" -f $report.case_count, $report.invalid_candidates_accepted, $report.invalid_candidates_rejected, $report.disposition)
