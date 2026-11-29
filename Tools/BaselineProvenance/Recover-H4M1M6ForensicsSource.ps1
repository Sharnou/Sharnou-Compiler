[CmdletBinding()]
param(
    [string]$PayloadPath = (Join-Path $PSScriptRoot 'Invoke-H4M1M6ImportForensics.ps1.gz'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '..\..\Build\H4.0-E3.1-Recovery')
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# E.3.1 source transport recovery only: never extract or execute the historical toolchain here.
function Get-RecoverySha256 {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-RecoveryCrc32 {
    param([byte[]]$Bytes)
    [uint64]$crc = 4294967295
    foreach ($value in $Bytes) {
        $crc = $crc -bxor [uint64]$value
        for ($bit = 0; $bit -lt 8; $bit++) {
            if (($crc -band 1) -ne 0) {
                $crc = (($crc -shr 1) -bxor 3988292384) -band 4294967295
            }
            else {
                $crc = ($crc -shr 1) -band 4294967295
            }
        }
    }
    return [uint32]($crc -bxor 4294967295)
}

$expectedSourceSha256 = '8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3'
$payloadFull = [IO.Path]::GetFullPath($PayloadPath)
$outputFull = [IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $payloadFull -PathType Leaf)) { throw 'E.3.1 compressed source payload is missing.' }
if (Test-Path -LiteralPath $outputFull) { throw 'E.3.1 recovery output directory must be new and empty-by-absence.' }
New-Item -ItemType Directory -Path $outputFull -Force | Out-Null

$payloadBytes = [IO.File]::ReadAllBytes($payloadFull)
if ($payloadBytes.Length -lt 18) { throw 'E.3.1 gzip payload is shorter than its fixed header and trailer.' }
if ($payloadBytes[0] -ne 0x1F -or $payloadBytes[1] -ne 0x8B -or $payloadBytes[2] -ne 8) {
    throw 'E.3.1 payload does not have the required gzip signature and DEFLATE method.'
}
if (($payloadBytes[3] -band 0xE0) -ne 0 -or $payloadBytes[3] -ne 0) {
    throw 'E.3.1 gzip flags are unsupported; optional gzip header fields are not accepted.'
}

$compressedLength = $payloadBytes.Length - 18
if ($compressedLength -le 0) { throw 'E.3.1 gzip payload has no DEFLATE body.' }
$compressedBytes = New-Object byte[] $compressedLength
[Array]::Copy($payloadBytes, 10, $compressedBytes, 0, $compressedLength)

$rawInput = New-Object IO.MemoryStream
$deflate = $null
$expanded = New-Object IO.MemoryStream
try {
    $rawInput.Write($compressedBytes, 0, $compressedBytes.Length)
    $rawInput.Position = 0
    $deflate = New-Object IO.Compression.DeflateStream($rawInput, [IO.Compression.CompressionMode]::Decompress)
    $buffer = New-Object byte[] 4096
    while (($read = $deflate.Read($buffer, 0, $buffer.Length)) -gt 0) {
        if (($expanded.Length + $read) -gt 100000) { throw 'E.3.1 expanded source exceeds its 100000-byte safety limit.' }
        $expanded.Write($buffer, 0, $read)
    }
    $sourceBytes = $expanded.ToArray()
}
finally {
    if ($null -ne $deflate) { $deflate.Dispose() }
    $expanded.Dispose()
    $rawInput.Dispose()
}
if ($sourceBytes.Length -lt 10000 -or $sourceBytes.Length -gt 100000) {
    throw 'E.3.1 expanded source length is outside the reviewed 10000-100000 byte range.'
}
$sourceSha256 = Get-RecoverySha256 -Bytes $sourceBytes
$sourceHashMatches = ($sourceSha256 -ceq $expectedSourceSha256)
if ($sourceBytes[0] -eq 0xEF -and $sourceBytes[1] -eq 0xBB -and $sourceBytes[2] -eq 0xBF) {
    throw 'E.3.1 expanded source unexpectedly contains a UTF-8 BOM.'
}
foreach ($value in $sourceBytes) {
    if ($value -gt 127) { throw 'E.3.1 expanded source contains a non-ASCII byte.' }
}

$storedCrc32 = [BitConverter]::ToUInt32($payloadBytes, $payloadBytes.Length - 8)
$storedSize = [BitConverter]::ToUInt32($payloadBytes, $payloadBytes.Length - 4)
$computedCrc32 = Get-RecoveryCrc32 -Bytes $sourceBytes
$actualSize = [uint32]($sourceBytes.Length -band 0xFFFFFFFF)
$trailerValid = ($storedCrc32 -eq $computedCrc32 -and $storedSize -eq $actualSize)

$sourceDisposition = if ($sourceHashMatches) { 'HASH_PIN_MATCHED' } else { 'HASH_PIN_MISMATCH_UNTRUSTED_CANDIDATE' }
$sourceStem = if ($sourceHashMatches) { 'Invoke-H4M1M6ImportForensics.recovered.ps1' } else { 'Invoke-H4M1M6ImportForensics.candidate-untrusted.ps1' }
$sourcePath = Join-Path $outputFull $sourceStem
$canonicalGzipPath = Join-Path $outputFull ($sourceStem + '.gz')
$manifestPath = Join-Path $outputFull 'e3-1-source-recovery-manifest.v1.json'
[IO.File]::WriteAllBytes($sourcePath, $sourceBytes)

$gzipMemory = New-Object IO.MemoryStream
$gzipWriter = $null
try {
    $gzipWriter = New-Object IO.Compression.GZipStream($gzipMemory, [IO.Compression.CompressionMode]::Compress, $true)
    $gzipWriter.Write($sourceBytes, 0, $sourceBytes.Length)
}
finally {
    if ($null -ne $gzipWriter) { $gzipWriter.Dispose() }
}
$canonicalGzip = $gzipMemory.ToArray()
$gzipMemory.Dispose()
[IO.File]::WriteAllBytes($canonicalGzipPath, $canonicalGzip)

$verifyInput = New-Object IO.MemoryStream
$verifyInput.Write($canonicalGzip, 0, $canonicalGzip.Length)
$verifyInput.Position = 0
$verifyGzip = $null
$verifyExpanded = New-Object IO.MemoryStream
try {
    $verifyGzip = New-Object IO.Compression.GZipStream($verifyInput, [IO.Compression.CompressionMode]::Decompress)
    $verifyGzip.CopyTo($verifyExpanded)
    $verifiedBytes = $verifyExpanded.ToArray()
}
finally {
    if ($null -ne $verifyGzip) { $verifyGzip.Dispose() }
    $verifyExpanded.Dispose()
    $verifyInput.Dispose()
}
$verifiedSha = Get-RecoverySha256 -Bytes $verifiedBytes
if ($verifiedSha -cne $expectedSourceSha256) { throw 'Canonical gzip round-trip failed the pinned expanded-source SHA-256.' }

$sourceText = [Text.Encoding]::ASCII.GetString($sourceBytes)
$manifest = [ordered]@{
    schema_version = 1
    milestone = 'H.4.0-E.3.1'
    recovery_method = 'Raw DEFLATE extraction, exact expanded-source SHA-256 verification, canonical GZipStream re-encoding'
    input_payload = [ordered]@{
        filename = [IO.Path]::GetFileName($payloadFull)
        bytes = $payloadBytes.Length
        sha256 = Get-RecoverySha256 -Bytes $payloadBytes
        raw_deflate_sha256 = Get-RecoverySha256 -Bytes $compressedBytes
        stored_crc32 = ('{0:x8}' -f $storedCrc32)
        computed_crc32 = ('{0:x8}' -f $computedCrc32)
        stored_isize = [uint64]$storedSize
        computed_isize = [uint64]$actualSize
        trailer_valid = [bool]$trailerValid
    }
    expanded_source = [ordered]@{
        filename = [IO.Path]::GetFileName($sourcePath)
        bytes = $sourceBytes.Length
        expected_sha256 = $expectedSourceSha256
        observed_sha256 = $sourceSha256
        hash_pin_matches = [bool]$sourceHashMatches
        powershell_source_encoding = 'ASCII'
        parsed_later_by_windows_powershell_51_preflight = $false
    }
    canonical_payload = [ordered]@{
        filename = [IO.Path]::GetFileName($canonicalGzipPath)
        bytes = $canonicalGzip.Length
        sha256 = Get-RecoverySha256 -Bytes $canonicalGzip
        expanded_sha256_after_round_trip = $verifiedSha
        gzip_trailer_valid = $true
    }
    disposition = if (-not $sourceHashMatches) { 'REJECTED_SOURCE_HASH_MISMATCH' } elseif ($trailerValid) { 'SOURCE_HASH_VERIFIED_TRAILER_VALID' } else { 'SOURCE_HASH_VERIFIED_TRAILER_REPAIRED' }
    source_text_chars = $sourceText.Length
}
[IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject $manifest -Depth 8), ([Text.UTF8Encoding]::new($false)))
Write-Host ('E.3.1 source transport inspection: {0}; expanded SHA-256 {1}; expected match={2}; original gzip trailer valid={3}.' -f $manifest.disposition, $sourceSha256, $sourceHashMatches, $trailerValid)
if (-not $sourceHashMatches) {
    throw ('E.3.1 expanded source SHA-256 mismatch. The untrusted candidate and recovery manifest were retained. Expected {0}; observed {1}.' -f $expectedSourceSha256, $sourceSha256)
}
[pscustomobject]@{
    source_path = $sourcePath
    canonical_gzip_path = $canonicalGzipPath
    manifest_path = $manifestPath
    expanded_source_sha256 = $sourceSha256
    original_gzip_trailer_valid = [bool]$trailerValid
    disposition = [string]$manifest.disposition
}
