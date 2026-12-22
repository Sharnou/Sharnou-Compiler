[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptRoot = $PSScriptRoot
$repoRoot = Split-Path -Parent (Split-Path -Parent $scriptRoot)
$manifestPath = Join-Path $scriptRoot 'manifest.json'
$payloadPath = Join-Path $scriptRoot 'M6-83Cases.payload.json.gz.b64'
$expectedSourceArchiveSha256 = '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'
$expectedBundleSha256 = '3dd1d7417874159c0bc625edbbc1e8cee1ae7d8a6ea42f30b4dd80ba92102748'
$expectedDigestTableSha256 = 'aae5a311dc096e9f7ad65cb9a9a43dea6d19f164eeeacd67737ebf30b58c9858'
$strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function Get-Sha256Hex {
    param([Parameter(Mandatory = $true)][byte[]] $Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-FileSha256 {
    param([Parameter(Mandatory = $true)][string] $Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Assert-TextBytes {
    param(
        [Parameter(Mandatory = $true)][byte[]] $Bytes,
        [Parameter(Mandatory = $true)][string] $Path,
        [switch] $RequireAscii
    )

    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        throw "UTF-8 BOM is forbidden: $Path"
    }
    for ($index = 0; $index -lt $Bytes.Length; $index++) {
        if ($Bytes[$index] -eq 0x00) {
            throw "NUL byte is forbidden: $Path (offset $index)"
        }
        if ($RequireAscii -and $Bytes[$index] -gt 0x7F) {
            throw "Non-ASCII byte is forbidden by policy: $Path (offset $index)"
        }
    }
    try {
        [void]$strictUtf8.GetString($Bytes)
    }
    catch [System.Text.DecoderFallbackException] {
        throw "Invalid UTF-8 byte sequence: $Path. $($_.Exception.Message)"
    }
}

function Test-RequiresAscii {
    param([Parameter(Mandatory = $true)][string] $RelativePath)

    $path = $RelativePath.Replace('\', '/')
    $leaf = [System.IO.Path]::GetFileName($path)
    $extension = [System.IO.Path]::GetExtension($leaf).ToLowerInvariant()
    if ($path -match '(?i)(^|/)(manifests?|schemas?)/') { return $true }
    if ($leaf -match '(?i)(^|[._-])(manifest|schema)([._-]|$)') { return $true }
    if ($leaf -match '(?i)^sha256sums\.txt$') { return $true }
    if ($extension -in @('.b64', '.sha256')) { return $true }
    return $false
}

$workRoot = $null
try {
    foreach ($required in @($manifestPath, $payloadPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Milestone 6 baseline input is missing: $required"
        }
    }

    $manifestBytes = [System.IO.File]::ReadAllBytes($manifestPath)
    Assert-TextBytes -Bytes $manifestBytes -Path 'Tests/BaselineM6/manifest.json' -RequireAscii
    $manifestJson = $strictUtf8.GetString($manifestBytes)
    $manifest = $manifestJson | ConvertFrom-Json

    if ([int]$manifest.schema_version -ne 2) { throw 'Unsupported baseline manifest schema version.' }
    if ([int]$manifest.total_cases -ne 83) { throw "Baseline manifest case total must be 83; found $($manifest.total_cases)." }
    if ([string]$manifest.source_archive.sha256 -ne $expectedSourceArchiveSha256) { throw 'Frozen M1-M6 archive identity mismatch.' }
    if ([string]$manifest.bundle.sha256 -ne $expectedBundleSha256) { throw 'Frozen M1-M6 payload identity mismatch.' }
    if ($manifest.members_verified_against_original_sha256_manifest -ne $true) { throw 'Original sidecar verification is not asserted by the manifest.' }
    if ([string]$manifest.source_sha256_manifest.sha256 -ne '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9') {
        throw 'Original SHA256SUMS.txt digest does not match its audited source identity.'
    }
    if ([int]$manifest.source_sha256_manifest.entries -ne 125 -or [string]$manifest.source_sha256_manifest.result -ne 'PASS') {
        throw 'Original SHA256SUMS.txt audit is incomplete.'
    }
    foreach ($counter in @('failed', 'malformed_rows', 'duplicate_rows', 'missing_members', 'unlisted_members', 'hash_mismatches')) {
        if ([int]$manifest.source_sha256_manifest.verification.$counter -ne 0) {
            throw "Original sidecar audit contains non-zero $counter."
        }
    }
    if ([int]$manifest.source_sha256_manifest.verification.verified -ne 125) {
        throw 'Original sidecar audit did not verify all 125 members.'
    }

    $digestRows = @($manifest.original_vs_fix1_digest_table)
    if ($digestRows.Count -ne 125) {
        throw "Original-vs-Fix1 digest table must contain 125 rows; found $($digestRows.Count)."
    }
    $digestLookup = @{}
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $canonicalTable = New-Object System.Text.StringBuilder
    foreach ($row in $digestRows) {
        $relativePath = [string]$row.path
        if ([string]::IsNullOrWhiteSpace($relativePath) -or [System.IO.Path]::IsPathRooted($relativePath) -or $relativePath -match '(^|/)\.\.(/|$)') {
            throw "Unsafe original sidecar path in reconciliation table: $relativePath"
        }
        if ($relativePath.Contains('\')) { throw "Non-canonical path separator in reconciliation table: $relativePath" }
        if (-not [regex]::IsMatch([string]$row.original_sha256, '^[0-9a-f]{64}$') -or
            -not [regex]::IsMatch([string]$row.fix1_sha256, '^[0-9a-f]{64}$')) {
            throw "Invalid SHA-256 value in reconciliation row: $relativePath"
        }
        if (-not $seenPaths.Add($relativePath)) { throw "Duplicate or case-colliding sidecar path: $relativePath" }
        $digestLookup.Add($relativePath, $row)
        [void]$canonicalTable.Append($relativePath).Append("`t").Append([string]$row.original_sha256).Append("`t").Append([string]$row.fix1_sha256).Append("`n")
    }

    $actualTableSha256 = Get-Sha256Hex -Bytes ([System.Text.Encoding]::ASCII.GetBytes($canonicalTable.ToString()))
    if ($actualTableSha256 -ne $expectedDigestTableSha256 -or
        $actualTableSha256 -ne [string]$manifest.original_vs_fix1_digest_table_sha256) {
        throw "Original-vs-Fix1 digest table integrity mismatch. Expected $expectedDigestTableSha256; actual $actualTableSha256."
    }

    $fix1DifferenceRows = @($manifest.fix1_reconciliation.differences)
    if ($fix1DifferenceRows.Count -ne 1) { throw 'Fix1 reconciliation must identify exactly one transformed archive member.' }
    $fix1Row = $digestLookup['Stage0/SharnouCompiler.ps1']
    if ($null -eq $fix1Row -or
        [string]$fix1Row.original_sha256 -ne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9' -or
        [string]$fix1Row.fix1_sha256 -ne '3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13') {
        throw 'The archived original compiler vs. Fix1 compiler digest difference is not correctly represented.'
    }
    $difference = $fix1DifferenceRows[0]
    if ([string]$difference.path -ne 'Stage0/SharnouCompiler.ps1' -or
        [string]$difference.original_sha256 -ne [string]$fix1Row.original_sha256 -or
        [string]$difference.fix1_sha256 -ne [string]$fix1Row.fix1_sha256) {
        throw 'Fix1 change table does not match the complete original-vs-Fix1 digest table.'
    }
    if ([string]$manifest.fix1_reconciliation.transform_module_sha256 -ne 'f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b') {
        throw 'Fix1 transform module digest mismatch.'
    }

    $bundleBytesOnDisk = [System.IO.File]::ReadAllBytes($payloadPath)
    Assert-TextBytes -Bytes $bundleBytesOnDisk -Path 'Tests/BaselineM6/M6-83Cases.payload.json.gz.b64' -RequireAscii
    $encodedPayload = $strictUtf8.GetString($bundleBytesOnDisk).Trim()
    $compressedBytes = [Convert]::FromBase64String($encodedPayload)
    $actualBundleSha256 = Get-Sha256Hex -Bytes $compressedBytes
    if ($actualBundleSha256 -ne $expectedBundleSha256) {
        throw "Milestone 6 bundle SHA-256 mismatch. Expected $expectedBundleSha256; received $actualBundleSha256."
    }
    if ($compressedBytes.Length -ne [int]$manifest.bundle.compressed_size_bytes) {
        throw "Milestone 6 bundle size mismatch. Expected $($manifest.bundle.compressed_size_bytes); received $($compressedBytes.Length)."
    }

    $inputStream = [System.IO.MemoryStream]::new($compressedBytes)
    $gzipStream = [System.IO.Compression.GZipStream]::new($inputStream, [System.IO.Compression.CompressionMode]::Decompress)
    $uncompressedStream = [System.IO.MemoryStream]::new()
    try {
        $gzipStream.CopyTo($uncompressedStream)
        $payloadBytes = $uncompressedStream.ToArray()
    }
    finally {
        $uncompressedStream.Dispose()
        $gzipStream.Dispose()
        $inputStream.Dispose()
    }
    Assert-TextBytes -Bytes $payloadBytes -Path 'M6-83Cases.payload.json' -RequireAscii
    $payloadJson = $strictUtf8.GetString($payloadBytes)
    $payload = $payloadJson | ConvertFrom-Json

    if ($payload.files.Count -ne [int]$manifest.bundle.file_count -or $payload.files.Count -ne 88) {
        throw "Baseline member count mismatch. Expected 88; received $($payload.files.Count)."
    }

    $workRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('Sharnou-M6-Baseline-' + [Guid]::NewGuid().ToString('N'))
    if (Test-Path -LiteralPath $workRoot) { throw "Refusing to reuse an existing temporary path: $workRoot" }
    $null = New-Item -ItemType Directory -Path $workRoot -Force
    $resolvedWorkRoot = [System.IO.Path]::GetFullPath($workRoot).TrimEnd([char[]]@('\', '/')) + [System.IO.Path]::DirectorySeparatorChar
    $verifiedMemberCount = 0
    $memberPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($member in $payload.files) {
        $relativePath = ([string]$member.path).Replace('\', '/')
        if ([string]::IsNullOrWhiteSpace($relativePath) -or [System.IO.Path]::IsPathRooted($relativePath) -or
            $relativePath -match '(^|/)\.\.(/|$)' -or $relativePath.Contains(':')) {
            throw "Unsafe baseline member path: $relativePath"
        }
        if ($relativePath -notmatch '^(Tests|Examples|StdLib)/') { throw "Unexpected baseline member root: $relativePath" }
        if (-not $memberPaths.Add($relativePath)) { throw "Duplicate or case-colliding payload member path: $relativePath" }

        $digestRow = $digestLookup[$relativePath]
        if ($null -eq $digestRow -or [string]$digestRow.path -cne $relativePath) {
            throw "Payload member is absent from the original sidecar table or path casing differs: $relativePath"
        }

        $memberText = [string]$member.content
        $memberBytes = $utf8NoBom.GetBytes($memberText)
        Assert-TextBytes -Bytes $memberBytes -Path $relativePath -RequireAscii:(Test-RequiresAscii -RelativePath $relativePath)
        $actualMemberSha256 = Get-Sha256Hex -Bytes $memberBytes
        if ($actualMemberSha256 -ne [string]$member.sha256) {
            throw "Restored payload member's embedded digest is invalid: $relativePath"
        }
        if ($actualMemberSha256 -ne [string]$digestRow.original_sha256) {
            throw "Restored payload member differs from original SHA256SUMS.txt: $relativePath"
        }
        if ($actualMemberSha256 -ne [string]$digestRow.fix1_sha256) {
            throw "Restored payload member differs from the Fix1 reconciliation digest: $relativePath"
        }

        $destination = [System.IO.Path]::GetFullPath((Join-Path $workRoot ($relativePath.Replace('/', [System.IO.Path]::DirectorySeparatorChar))))
        if (-not $destination.StartsWith($resolvedWorkRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Restored member escapes the isolated temporary root: $relativePath"
        }
        $destinationDirectory = Split-Path -Parent $destination
        $null = New-Item -ItemType Directory -Path $destinationDirectory -Force
        [System.IO.File]::WriteAllBytes($destination, $memberBytes)
        $verifiedMemberCount++
    }

    if ($verifiedMemberCount -ne 88) { throw "Original/Fix1 provenance reconciliation did not verify all 88 members; verified $verifiedMemberCount." }
    Write-Host 'PASS: 88/88 restored payload members match the embedded original sidecar digest table and Fix1 digest table.'
    Write-Host 'PASS: 125/125 original sidecar rows are pinned; the only original-vs-Fix1 difference is the isolated Stage0 compiler transform.'

    $stage2OriginalPath = Join-Path $workRoot 'Tests\Test-Stage2.ps1'
    $stage2AdaptedPath = Join-Path $workRoot 'Tests\Test-Stage2-Current.ps1'
    $stage2FixtureSource = Join-Path $workRoot 'Tests\Negative\UnsupportedSyntax.sharnou'
    $stage2PositiveDirectory = Join-Path $workRoot 'Tests\Positive'
    $stage2PositiveFixture = Join-Path $stage2PositiveDirectory 'IfStatementNowSupported.sharnou'
    if (-not (Test-Path -LiteralPath $stage2OriginalPath -PathType Leaf)) { throw 'Stage 2 baseline suite was not restored.' }
    if (-not (Test-Path -LiteralPath $stage2FixtureSource -PathType Leaf)) { throw 'Frozen Stage 2 compatibility fixture is missing.' }

    $stage2Text = [System.IO.File]::ReadAllText($stage2OriginalPath, $strictUtf8)
    $obsoleteNegativeEntry = "    [pscustomobject]@{ Name = 'Unsupported statement syntax'; File = 'UnsupportedSyntax.sharnou' },"
    $positiveMarker = '$positiveCases = @('
    $currentPositiveEntry = "    [pscustomobject]@{ Name = 'If statement supported by Stage 7A'; File = 'IfStatementNowSupported.sharnou'; Expected = 'unsupported' },"
    if (-not $stage2Text.Contains($obsoleteNegativeEntry) -or -not $stage2Text.Contains($positiveMarker)) {
        throw 'Frozen Stage 2 case layout changed; refusing an unreviewed compatibility rewrite.'
    }
    $stage2Text = $stage2Text.Replace($obsoleteNegativeEntry, '')
    $stage2Text = $stage2Text.Replace($positiveMarker, $positiveMarker + [Environment]::NewLine + $currentPositiveEntry)
    [System.IO.File]::WriteAllText($stage2AdaptedPath, $stage2Text, $utf8NoBom)
    $null = New-Item -ItemType Directory -Path $stage2PositiveDirectory -Force
    Copy-Item -LiteralPath $stage2FixtureSource -Destination $stage2PositiveFixture -Force
    Write-Host 'Compatibility adapter: archived test script and fixture are preserved; only the isolated temporary Stage 2 harness is adjusted for Stage 7A if support.'

    $compilerSource = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
    $verifierSource = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
    $graphicsSource = Join-Path $repoRoot 'StdLib\Graphics.sharnou'
    foreach ($required in @($compilerSource, $verifierSource, $graphicsSource)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Current repository tool is missing: $required" }
    }

    $compilerDirectory = Join-Path $workRoot 'Stage0'
    $verifierDirectory = Join-Path $workRoot 'Tools'
    $stdLibDirectory = Join-Path $workRoot 'StdLib'
    $null = New-Item -ItemType Directory -Path $compilerDirectory -Force
    $null = New-Item -ItemType Directory -Path $verifierDirectory -Force
    $null = New-Item -ItemType Directory -Path $stdLibDirectory -Force
    $compilerPath = Join-Path $compilerDirectory 'SharnouCompiler.ps1'
    $verifierPath = Join-Path $verifierDirectory 'SharnouPEVerify.ps1'
    Copy-Item -LiteralPath $compilerSource -Destination $compilerPath -Force
    Copy-Item -LiteralPath $verifierSource -Destination $verifierPath -Force
    Copy-Item -LiteralPath $graphicsSource -Destination (Join-Path $stdLibDirectory 'Graphics.sharnou') -Force

    Write-Host ('Current Stage 0 compiler SHA-256: ' + (Get-FileSha256 -Path $compilerSource))
    Write-Host ('Current PE verifier SHA-256: ' + (Get-FileSha256 -Path $verifierSource))
    Write-Host ('Current Graphics intrinsic adapter SHA-256: ' + (Get-FileSha256 -Path $graphicsSource))
    Write-Host ('Frozen M1-M6 archive SHA-256: ' + $expectedSourceArchiveSha256)
    Write-Host ('Original sidecar digest: ' + [string]$manifest.source_sha256_manifest.sha256)
    Write-Host ('Restored historical suite members: ' + $verifiedMemberCount)

    $buildDirectory = Join-Path $workRoot 'Build'
    $null = New-Item -ItemType Directory -Path $buildDirectory -Force
    $helloSource = Join-Path $workRoot 'Examples\Hello.sharnou'
    $helloExecutable = Join-Path $buildDirectory 'Hello.exe'
    & $compilerPath -Source $helloSource -Output $helloExecutable
    if (-not (Test-Path -LiteralPath $helloExecutable -PathType Leaf)) {
        throw 'Current compiler did not produce the PE verifier positive-test input.'
    }

    $caseTotal = 0
    # Keep the archived M1-M6 four-parameter rejection behavior scoped to this
    # frozen-suite replay; the normal compiler ABI supports up to 16 integer args.
    $previousLegacyArityMode = [Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6')
    [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6', '1', 'Process')
    try {
        foreach ($suite in $manifest.suites) {
            $suitePath = Join-Path $workRoot ([string]$suite.path.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
            if ([string]$suite.path -eq 'Tests/Test-Stage2.ps1') { $suitePath = $stage2AdaptedPath }
            if (-not (Test-Path -LiteralPath $suitePath -PathType Leaf)) { throw "Historical regression suite is missing: $suitePath" }

            Write-Host ''
            Write-Host ('=== Historical baseline suite: ' + $suite.path + ' (' + $suite.cases + ' cases) ===')
            & $suitePath
            $suiteSucceeded = $?
            $global:LASTEXITCODE = 0
            if (-not $suiteSucceeded) { throw "Historical regression suite reported failure: $($suite.path)" }
            $caseTotal += [int]$suite.cases
        }
    }
    finally {
        [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6', $previousLegacyArityMode, 'Process')
    }
    if ($caseTotal -ne 83) { throw "Historical regression accounting mismatch. Expected 83; recorded $caseTotal." }
    $global:LASTEXITCODE = 0
    Write-Host ''
    Write-Host 'Milestone 6 historical regression baseline: PASS (83/83).' -ForegroundColor Green
}
catch {
    Write-Host ('Milestone 6 historical regression baseline: FAIL - ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
finally {
    if ($workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) {
        Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
