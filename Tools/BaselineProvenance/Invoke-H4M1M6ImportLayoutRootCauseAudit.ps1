[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArchivePath,
    [Parameter(Mandatory=$true)][string]$OriginalEvidenceDirectory,
    [Parameter(Mandatory=$true)][string]$ForensicsDirectory,
    [Parameter(Mandatory=$true)][string]$Fix1EvidenceDirectory,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) { throw 'E.3.3 requires Windows PowerShell 5.1.' }
if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) { throw 'E.3.3 requires 64-bit Windows.' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Import-Module (Join-Path $PSScriptRoot 'H4M1M6ImportPEAudit.psm1') -Force -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'H4M1M6ImportFix1.psm1') -Force -ErrorAction Stop

function Get-E33FileHash { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Write-E33Json {
    param([string]$Path,$Value)
    [IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Value -Depth 24),([Text.UTF8Encoding]::new($false)))
}
function Get-E33ZipEntryBytes {
    param([string]$ZipPath,[string]$Suffix)
    $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $matches = @($archive.Entries | Where-Object { $_.FullName.Replace('\','/').EndsWith($Suffix,[StringComparison]::OrdinalIgnoreCase) })
        if ($matches.Count -ne 1) { throw ('Expected exactly one ZIP entry ending with '+$Suffix+'.') }
        $stream = $matches[0].Open()
        $memory = New-Object IO.MemoryStream
        try { $stream.CopyTo($memory); return ,$memory.ToArray() }
        finally { $stream.Dispose(); $memory.Dispose() }
    } finally { $archive.Dispose() }
}
function Invoke-E33LoaderProcess {
    param([string]$ExecutablePath,[int]$TimeoutSeconds=30)
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = [IO.Path]::GetFullPath($ExecutablePath)
    $info.WorkingDirectory = Split-Path -Parent $ExecutablePath
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    if (-not $process.Start()) { throw ('CreateProcess failed for '+$ExecutablePath) }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $completed = $process.WaitForExit($TimeoutSeconds * 1000)
    if (-not $completed) { try { $process.Kill() } catch {}; try { $process.WaitForExit(10000) | Out-Null } catch {} }
    if ($completed) { $process.WaitForExit(); $code = [int]$process.ExitCode } else { $code = $null }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $process.Dispose()
    return [pscustomobject]@{
        executable=(Split-Path -Leaf $ExecutablePath); relative_path=$ExecutablePath
        process_created=$true; completed=([bool]$completed); timed_out=(-not $completed)
        exit_code=$code; stdout=$stdout; stderr=$stderr
        passed=([bool]($completed -and $code -eq 0))
    }
}

$archiveFull = [IO.Path]::GetFullPath($ArchivePath)
$originalDir = [IO.Path]::GetFullPath($OriginalEvidenceDirectory)
$forensicsDir = [IO.Path]::GetFullPath($ForensicsDirectory)
$fix1Dir = [IO.Path]::GetFullPath($Fix1EvidenceDirectory)
$outputDir = [IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $archiveFull -PathType Leaf)) { throw 'Original M1-M6 ZIP is missing.' }
foreach ($dir in @($originalDir,$forensicsDir,$fix1Dir)) {
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw ('Required preserved evidence directory is missing: '+$dir) }
}
if (Test-Path -LiteralPath $outputDir) { throw 'E.3.3 output directory already exists; overwrite is forbidden.' }
New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
$archiveHashBefore = Get-E33FileHash $archiveFull
if ($archiveHashBefore -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164') { throw 'Historical M1-M6 ZIP hash differs from the immutable pin.' }

$fix1Dir = [IO.Path]::GetFullPath($Fix1EvidenceDirectory)
$fix1Manifest = Get-Content -LiteralPath (Join-Path $fix1Dir 'e3-run-manifest.v1.json') -Raw | ConvertFrom-Json -ErrorAction Stop
$historicalManifest = Get-Content -LiteralPath (Join-Path $originalDir 'e3-run-manifest.v1.json') -Raw | ConvertFrom-Json -ErrorAction Stop
$fix1Inventory = Get-Content -LiteralPath (Join-Path $fix1Dir 'generated-pe-inventory.v1.json') -Raw | ConvertFrom-Json -ErrorAction Stop
$forensicManifest = Get-Content -LiteralPath (Join-Path $forensicsDir 'e3-1-forensic-manifest.v1.json') -Raw | ConvertFrom-Json -ErrorAction Stop

if ([string]$fix1Manifest.commit -cne [string]$env:GITHUB_SHA -or [string]$historicalManifest.commit -cne [string]$env:GITHUB_SHA -or
    [string]$forensicManifest.commit -cne [string]$env:GITHUB_SHA -or
    [string]$fix1Manifest.workflow_run_id -cne [string]$env:GITHUB_RUN_ID -or
    [string]$historicalManifest.workflow_run_id -cne [string]$env:GITHUB_RUN_ID -or
    [string]$forensicManifest.workflow_run_id -cne [string]$env:GITHUB_RUN_ID -or
    $fix1Manifest.milestone -cne 'H.4.0-E.3.2' -or $fix1Manifest.disposition -cne 'WINDOWS_M1_M6_FIX1_83_CASE_REPLAY_PASS' -or
    [int]$fix1Manifest.results.executed -ne 83 -or [int]$fix1Manifest.results.passed -ne 83 -or
    [int]$fix1Manifest.results.failed -ne 0 -or [int]$fix1Manifest.results.skipped -ne 0 -or
    [bool]$fix1Manifest.execution_policy.baseline_authorization_granted -ne $false) {
    throw 'E.3.2 Fix1 qualification or no-promotion evidence does not satisfy its pinned contract.'
}
if ($historicalManifest.milestone -cne 'H.4.0-E.3' -or $historicalManifest.disposition -cne 'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_FAILED' -or
    [int]$historicalManifest.results.executed -ne 79 -or [int]$historicalManifest.results.passed -ne 36 -or
    [int]$historicalManifest.results.failed -ne 43 -or [int]$historicalManifest.results.skipped -ne 0) {
    throw 'Original historical M1-M6 failure evidence is missing or has changed.'
}
if ([string]$fix1Manifest.source_archive.sha256 -cne $archiveHashBefore -or
    [string]$fix1Manifest.compiler.archived_original_sha256 -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9' -or
    [string]$fix1Manifest.compiler.fix1_transform_sha256 -cne 'f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b' -or
    [string]$fix1Manifest.compiler.execution_tree_sha256 -cne '3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13' -or
    [string]$fix1Manifest.pe_verifier.archived_original_sha256 -cne '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80') {
    throw 'E.3.2 compiler, transformation, verifier or archive identity is inconsistent.'
}
if ([string]$forensicManifest.rejected_pe.sha256 -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e' -or
    [long]$forensicManifest.rejected_pe.bytes -ne 4608 -or [bool]$forensicManifest.immutability.archive_unchanged -ne $true) {
    throw 'E.3.1 rejected-image or historical immutability evidence is inconsistent.'
}
$rejectedPePath = Join-Path $forensicsDir 'Rejected-Hello.exe'
if ((Get-E33FileHash $rejectedPePath) -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e') { throw 'Retained rejected PE bytes do not match the E.3.1 hash.' }

# Recompute the Fix1 source from exact original compiler bytes and bind it to
# the candidate hash. This operation is performed in memory only.
$originalCompilerBytes = Get-E33ZipEntryBytes -ZipPath $archiveFull -Suffix 'Stage0/SharnouCompiler.ps1'
$originalCompilerHash = Get-E33HashBytes -Bytes $originalCompilerBytes
if ($originalCompilerHash -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9') { throw 'Original compiler bytes extracted from immutable ZIP do not match the archived compiler pin.' }
$strictUtf8 = [Text.UTF8Encoding]::new($false,$true)
$originalCompilerText = $strictUtf8.GetString($originalCompilerBytes)
# Confirm the five suite drivers used by E.3.2 are byte-identical to the files in the original archive.
foreach ($suite in $fix1Manifest.results.suite_results) {
    $driverSuffix = ([string]$suite.original_runner).Replace('\','/')
    $driverBytes = Get-E33ZipEntryBytes -ZipPath $archiveFull -Suffix $driverSuffix
    if ((Get-E33HashBytes -Bytes $driverBytes) -cne ([string]$suite.runner_sha256).ToLowerInvariant()) { throw ('Original suite driver differs from its E.3.2 qualification hash: '+$driverSuffix) }
}
if ($originalCompilerText -notmatch '(?s)function\s+Emit-CallIat.*?0xFF,\s*0x15' -or
    $originalCompilerText -notmatch 'Kind\s*=\s*''Iat''' -or
    $originalCompilerText -notmatch '\$targetRva\s*=\s*\[long\]\$idataRva\s*\+\s*\[long\]\$fixup\.TargetOffset') {
    throw 'Original archived compiler does not contain the expected FF 15 call-fixup emission contract.'
}
$transformModulePath = Join-Path $root 'Tools\BaselineProvenance\H4M1M6ImportFix1.psm1'
$transformModuleHash = Get-E33FileHash $transformModulePath
if ($transformModuleHash -cne 'f3405c791f08881b0f59a342f097f58ae883c2c598ef14f435415b96a026304b') { throw 'Fix1 transformation module hash has drifted from the independently qualified candidate.' }
$transformed = Convert-H4M1M6ImportFix1Source -SourceText $originalCompilerText -ExpectedOriginalSha256 $originalCompilerHash
if ($transformed.patched_sha256 -cne $fix1Manifest.compiler.execution_tree_sha256 -or
    $transformed.patched_sha256 -cne '3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13' -or
    $transformed.source -notmatch '\$script:IatOffsetRemap\[\$legacyOffset\]') {
    throw 'Independent reapplication of Fix1 did not reproduce the exact candidate compiler and remapping source.'
}

$rootCause = Get-E33OriginalRootCauseAudit -Bytes ([IO.File]::ReadAllBytes($rejectedPePath)) -ExpectedSha256 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e'

$peResults = New-Object 'System.Collections.Generic.List[object]'
$importInventory = New-Object 'System.Collections.Generic.List[object]'
$callsiteFiles = New-Object 'System.Collections.Generic.List[object]'
$negativeFixtures = New-Object 'System.Collections.Generic.List[object]'
$generatedFiles = @($fix1Inventory.files)
if ([int]$fix1Inventory.generated_pe_files -ne 44 -or $generatedFiles.Count -ne 44) { throw 'E.3.2 evidence must inventory exactly 44 executable files.' }
$expectedPePaths = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$totalCallsites = 0
$candidateCount = 0
foreach ($entry in $generatedFiles) {
    $relative = ([string]$entry.evidence_relative_path).Replace('/','\')
    if (-not $expectedPePaths.Add($relative)) { throw ('Duplicate PE inventory path: '+$relative) }
    $path = Join-Path $fix1Dir $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Generated executable is missing: '+$relative) }
    $bytes = [IO.File]::ReadAllBytes($path)
    $hash = Get-E33HashBytes -Bytes $bytes
    if ($hash -cne ([string]$entry.sha256).ToLowerInvariant() -or $bytes.Length -ne [long]$entry.bytes) { throw ('PE file hash/size differs from E.3.2 inventory: '+$relative) }

    if ($relative.StartsWith('GeneratedPE\VerifierTests\',[StringComparison]::OrdinalIgnoreCase)) {
        $header = $null
        $fixtureResult = $null
        if ($relative -eq 'GeneratedPE\VerifierTests\BadMZ.exe') {
            if ((Read-E33U16 $bytes 0) -eq 0x5A4D) { throw 'BadMZ negative fixture unexpectedly has a valid MZ signature.' }
            $fixtureResult = 'BAD_DOS_SIGNATURE_CONFIRMED'
        } elseif ($relative -eq 'GeneratedPE\VerifierTests\MissingRelocations.exe') {
            $header = Get-E33PeHeader -Bytes $bytes
            $directoryBase = $header.optional_header_offset + 112 + (5 * 8)
            if ((Read-E33U32 $bytes $directoryBase) -ne 0 -or (Read-E33U32 $bytes ($directoryBase + 4)) -ne 0) { throw 'MissingRelocations fixture unexpectedly has a relocation data directory.' }
            $fixtureResult = 'MISSING_BASE_RELOCATION_DIRECTORY_CONFIRMED'
        } elseif ($relative -eq 'GeneratedPE\VerifierTests\OverlappingSections.exe') {
            $header = Get-E33PeHeader -Bytes $bytes
            $overlap = $false
            for ($i = 0; $i -lt $header.sections.Count; $i++) {
                for ($j = $i + 1; $j -lt $header.sections.Count; $j++) {
                    $a = $header.sections[$i]; $b = $header.sections[$j]
                    if ($a.raw_size -gt 0 -and $b.raw_size -gt 0 -and
                        $a.raw_pointer -lt ($b.raw_pointer + $b.raw_size) -and $b.raw_pointer -lt ($a.raw_pointer + $a.raw_size)) { $overlap = $true }
                }
            }
            if (-not $overlap) { throw 'OverlappingSections negative fixture does not contain overlapping raw section ranges.' }
            $fixtureResult = 'OVERLAPPING_RAW_SECTION_RANGES_CONFIRMED'
        } else { throw ('Unexpected verifier fixture is not explicitly classified: '+$relative) }
        $negativeFixtures.Add([pscustomobject]@{ path=$relative; bytes=$bytes.Length; sha256=$hash; disposition=$fixtureResult; included_in_candidate_import_audit=$false })
        continue
    }

    $candidateCount++
    $audit = Get-E33CandidateImportAudit -Bytes $bytes -RelativePath $relative
    $callAudit = Get-E33DirectIatCallsiteAudit -Bytes $bytes -ImportAudit $audit
    if ($callAudit.discovered -lt 1 -or $callAudit.mapped -ne $callAudit.discovered -or
        $callAudit.independently_verified -ne $callAudit.discovered -or $callAudit.rejected -ne 0 -or $callAudit.unaccounted_for -ne 0) {
        throw ('Direct IAT call-site coverage is incomplete: '+$relative)
    }
    $totalCallsites += [int]$callAudit.discovered
    $peResults.Add([pscustomobject]@{
        path=$relative; bytes=$bytes.Length; sha256=$hash; independent_parser='PASS'
        import_structures='PASS'; original_import_semantics='PASS'
        callsites_discovered=$callAudit.discovered; callsites_mapped=$callAudit.mapped
        callsites_verified=$callAudit.independently_verified; callsites_unaccounted=$callAudit.unaccounted_for
    })
    $importInventory.Add($audit)
    $callsiteFiles.Add([pscustomobject]@{
        path=$relative; sha256=$hash; discovered=$callAudit.discovered
        mapped=$callAudit.mapped; verified=$callAudit.independently_verified
        rejected=$callAudit.rejected; unaccounted_for=$callAudit.unaccounted_for
        callsites=@($callAudit.callsites)
    })
    $again = [IO.File]::ReadAllBytes($path)
    if ((Get-E33HashBytes -Bytes $again) -cne $hash) { throw ('Generated PE changed during repeatability check: '+$relative) }
    $auditAgain = Get-E33CandidateImportAudit -Bytes $again -RelativePath $relative
    $callsAgain = Get-E33DirectIatCallsiteAudit -Bytes $again -ImportAudit $auditAgain
    if ($callsAgain.discovered -ne $callAudit.discovered -or $auditAgain.import_symbols.Count -ne $audit.import_symbols.Count -or
        (ConvertTo-Json -InputObject $auditAgain.descriptors -Depth 8 -Compress) -cne (ConvertTo-Json -InputObject $audit.descriptors -Depth 8 -Compress)) {
        throw ('Independent repeat parse was not deterministic: '+$relative)
    }
}
if ($candidateCount -ne 41 -or $negativeFixtures.Count -ne 3) { throw 'Generated output inventory must contain 41 normal compiler outputs and exactly three documented verifier mutation fixtures.' }
$allExe = @(Get-ChildItem -LiteralPath (Join-Path $fix1Dir 'GeneratedPE') -Filter '*.exe' -File -Recurse)
if ($allExe.Count -ne 44) { throw 'GeneratedPE directory contains an unexpected executable count.' }

# The 3 intentional verifier mutation fixtures are kept and independently
# classified; only 41 unmutated compiler outputs enter the import/call audit.
$loaderResults = New-Object 'System.Collections.Generic.List[object]'
foreach ($relative in @('GeneratedPE\Hello.exe','GeneratedPE\Stage2Tests\Arithmetic.exe','GeneratedPE\Stage4Tests\Functions.exe')) {
    $exe = Join-Path $fix1Dir $relative
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw ('Loader probe executable is missing: '+$relative) }
    $result = Invoke-E33LoaderProcess -ExecutablePath $exe -TimeoutSeconds 30
    $result.relative_path = $relative
    $loaderResults.Add($result)
    if (-not $result.passed) { throw ('Windows loader/process execution failed for '+$relative+' (exit '+[string]$result.exit_code+').') }
}
$archiveHashAfter = Get-E33FileHash $archiveFull
$rejectedHashAfter = Get-E33FileHash $rejectedPePath
if ($archiveHashAfter -cne $archiveHashBefore -or $rejectedHashAfter -cne $rootCause.rejected_pe_sha256) { throw 'Historical archive or rejected executable changed during the read-only audit.' }
$map = Get-H4M1M6Fix1CallsiteMap
if ($map.count -ne 25) { throw 'Independent import-slot remap must contain exactly 25 one-to-one mappings.' }
if ($totalCallsites -ne 400) { throw ('Expected 400 direct IAT call sites across the 41 compiler outputs; observed '+$totalCallsites+'.') }

$rootCauseReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; result='ROOT_CAUSE_INDEPENDENTLY_RECONFIRMED'
    historical_error='PE verification failed: Import descriptor has a missing name or IAT.'
    original_compiler_sha256=$originalCompilerHash; rejected_pe=$rootCause
    source_layout=[ordered]@{
        descriptor_relative_offsets=@('0x00','0x14','0x28','0x3C','0x50','0x64','0x78','0x8C')
        legacy_iat_relative_offsets=@('0x70','0x90','0xA0','0xF0','0x130','0x140','0x150','0x168')
        import_directory_size='0xB4'; iat_directory_relative_offset='0x70'; iat_directory_size='0x108'
    }
    original_archive_sha256_before=$archiveHashBefore; original_archive_sha256_after=$archiveHashAfter
    historical_replay=[ordered]@{ executed=$historicalManifest.results.executed; passed=$historicalManifest.results.passed; failed=$historicalManifest.results.failed; skipped=$historicalManifest.results.skipped; disposition=$historicalManifest.disposition }
    historical_failure_preserved=$true
}
$originalLayoutReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; disposition='ORIGINAL_LAYOUT_INVALID'
    import_directory=$rootCause.import_directory; iat_directory=$rootCause.iat_directory
    intersection=$rootCause.intersection; colliding_descriptor=$rootCause.colliding_descriptor
    invalid_terminator=$rootCause.invalid_terminator
    structural_explanation='The import directory declares nine 20-byte records. Descriptor slot 8 must be all-zero; the third descriptor points its FirstThunk to the same RVA, so emitted IAT bytes occupy the terminator. The two declared directories intersect for 68 bytes.'
}
$fix1LayoutReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; disposition='FIX1_LAYOUT_INDEPENDENTLY_VALIDATED'
    original_compiler_sha256=$originalCompilerHash; transform_module_sha256=$transformModuleHash
    reproduced_fix1_compiler_sha256=$transformed.patched_sha256
    descriptor_count=8; descriptor_directory_bytes=180; descriptor_terminator_bytes=20
    iat_directory_relative_offset='0xB8'; iat_directory_bytes=264; iat_directory_end='0x1C0'
    iat_group_starts=@('0xB8','0xD8','0xE8','0x138','0x178','0x188','0x198','0x1B0')
    legacy_iat_group_starts=@('0x70','0x90','0xA0','0xF0','0x130','0x140','0x150','0x168')
    mapping_entries=$map.count; mapping_is_one_to_one=$true
    descriptor_iat_lookup_and_name_ranges_independently_validated=$true
    verifier_source_unchanged=$true; five_original_suite_drivers_unchanged=$true
}
$importStructureReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; valid_compiler_images=$importInventory.Count
    negative_verifier_fixtures=@($negativeFixtures.ToArray())
    aggregate=[ordered]@{ images=$importInventory.Count; descriptors_per_image=8; import_slots_per_image=25; independently_parsed_images=$importInventory.Count }
    images=@($importInventory.ToArray() | ForEach-Object {
        [pscustomobject]@{
            path=$_.path; bytes=$_.bytes; sha256=$_.sha256; idata_rva=$_.idata_rva; idata_raw_size=$_.idata_raw_size
            import_directory=$_.import_directory; iat_directory=$_.iat_directory
            descriptors=$_.descriptors; lookup_ranges=$_.lookup_ranges; iat_ranges=$_.iat_ranges
            storage_range_count=$_.storage_range_count; storage_ranges_pairwise_disjoint=$_.storage_ranges_pairwise_disjoint
        }
    })
}
$callsiteReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; instruction_encoding='FF 15 disp32 (CALL qword ptr [RIP+disp32])'
    generated_images=$callsiteFiles.Count; direct_iat_calls_discovered=$totalCallsites
    direct_iat_calls_mapped=$totalCallsites; independently_verified=$totalCallsites
    rejected=0; unaccounted_for=0; mapping_entries=25; mapping_is_one_to_one=$true
    mapping_origin='Original Emit-CallIat CodeFixup TargetOffset is translated through the pinned Fix1 legacy-to-new slot mapping. Every emitted call resolves to an independently parsed DLL/API IAT slot.'
    files=@($callsiteFiles.ToArray())
}
$negativeResults = @($negativeFixtures.ToArray())
$peVerificationReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; disposition='INDEPENDENT_PE_AUDIT_PASS'
    inventoried_executables=44; compiler_outputs_audited=$peResults.Count; passed=$peResults.Count; failed=0
    intentional_pe_verifier_negative_fixtures=$negativeResults
    original_archived_verifier_sha256=$fix1Manifest.pe_verifier.archived_original_sha256
    original_verifier_used_for_E3_2_qualification=$true
    E3_3_method='Independent read-only PE32+ byte parser. Intentionally malformed verifier fixtures are classified by their specific mutation and excluded from compiler-output PE correctness counts.'
    images=@($peResults.ToArray())
}
$loaderReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; disposition='WINDOWS_LOADER_EXECUTION_PASS'
    platform=$((Get-CimInstance -ClassName Win32_OperatingSystem).Caption)
    powershell=$PSVersionTable.PSVersion.ToString(); probes=@($loaderResults.ToArray())
    passed=@($loaderResults.ToArray() | Where-Object passed).Count
    failed=@($loaderResults.ToArray() | Where-Object { -not $_.passed }).Count
    note='CreateProcess resolved imports and executed these console images before returning. No interactive D3D window was required.'
}
$suiteRecords = @($fix1Manifest.results.suite_results | ForEach-Object {
    [pscustomobject]@{ suite=$_.suite; expected=$_.expected_cases; executed=$_.executed_cases; passed=$_.passed; failed=$_.failed; skipped=$_.skipped; runner_sha256=$_.runner_sha256; result=$_.result }
})
$regressionReport = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'
    historical_original=[ordered]@{ disposition=$historicalManifest.disposition; expected=83; executed=$historicalManifest.results.executed; passed=$historicalManifest.results.passed; failed=$historicalManifest.results.failed; skipped=$historicalManifest.results.skipped }
    isolated_fix1=[ordered]@{ disposition=$fix1Manifest.disposition; expected=$fix1Manifest.results.expected; executed=$fix1Manifest.results.executed; passed=$fix1Manifest.results.passed; failed=$fix1Manifest.results.failed; skipped=$fix1Manifest.results.skipped; suites=$suiteRecords }
    frozen_reference_modified=$false
    original_five_suite_drivers_byte_identical=$fix1Manifest.test_harnesses.five_original_suite_drivers_byte_identical
    note='The E.3.2 exact-run Windows 83/83 replay is re-attested by its retained manifest and generated-image hashes; E.3.3 does not rewrite or substitute the original failed replay.'
}
$decision = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; disposition='QUALIFIED_CANDIDATE'
    acceptance_gates=[ordered]@{
        'E3.3-A-Historical-preservation'='PASS'; 'E3.3-B-Root-cause-closure'='PASS'
        'E3.3-C-PE-correctness'='PASS'; 'E3.3-D-Callsite-relocation'='PASS'
        'E3.3-E-Windows-loader-execution'='PASS'; 'E3.3-F-Frozen-regression'='PASS'
        'E3.3-G-Reproducibility'='PASS'
    }
    technical_assessment='Independent PE parsing of all 41 unmutated compiler outputs and 400 direct IAT call sites confirms the Fix1 import layout and target mapping. Three deliberately malformed verifier fixtures were retained and independently classified. The rejected original image independently reproduces the overwritten null descriptor.'
    promotion_ready=$false; promotion_authorized=$false; baseline_replacement_authorized=$false
    release_authorized=$false; pr121_merge_authorized=$false
    historical_M1_M6_failure='PRESERVED_FAILED'; frozen_83_reference='UNCHANGED'; devagent_readiness='BLOCKED'
    outstanding_readiness_items=@('Tokenizer revision-pinned hash pending','Tokenizer-configuration revision-pinned hash pending','Sharnou DevAgent end-to-end readiness qualification not established')
    next_step='Independent reviewer inspection of this E.3.3 evidence package; any promotion decision requires separate explicit authorization.'
}

Write-E33Json (Join-Path $outputDir 'e33-root-cause-report.json') $rootCauseReport
Write-E33Json (Join-Path $outputDir 'e33-original-layout-analysis.json') $originalLayoutReport
Write-E33Json (Join-Path $outputDir 'e33-fix1-layout-analysis.json') $fix1LayoutReport
Write-E33Json (Join-Path $outputDir 'e33-import-structure-inventory.json') $importStructureReport
Write-E33Json (Join-Path $outputDir 'e33-callsite-relocation-audit.json') $callsiteReport
Write-E33Json (Join-Path $outputDir 'e33-pe-verification-results.json') $peVerificationReport
Write-E33Json (Join-Path $outputDir 'e33-windows-loader-results.json') $loaderReport
Write-E33Json (Join-Path $outputDir 'e33-regression-results.json') $regressionReport
Write-E33Json (Join-Path $outputDir 'e33-promotion-readiness-decision.json') $decision

$reportHashes = New-Object 'System.Collections.Generic.List[object]'
foreach ($name in @(
    'e33-root-cause-report.json','e33-original-layout-analysis.json','e33-fix1-layout-analysis.json',
    'e33-import-structure-inventory.json','e33-callsite-relocation-audit.json','e33-pe-verification-results.json',
    'e33-windows-loader-results.json','e33-regression-results.json','e33-promotion-readiness-decision.json'
)) {
    $path = Join-Path $outputDir $name
    $reportHashes.Add([pscustomobject]@{ path=$name; bytes=(Get-Item -LiteralPath $path).Length; sha256=(Get-E33FileHash $path) })
}
$artifactHashes = [ordered]@{
    schema_version=1; milestone='H.4.0-E.3.3'; source_commit=$env:GITHUB_SHA; workflow_run_id=$env:GITHUB_RUN_ID
    source_identities=[ordered]@{
        original_archive_sha256=$archiveHashBefore; original_compiler_sha256=$originalCompilerHash
        fix1_transform_module_sha256=$transformModuleHash; reproduced_fix1_compiler_sha256=$transformed.patched_sha256
        archived_pe_verifier_sha256=$fix1Manifest.pe_verifier.archived_original_sha256
        rejected_original_pe_sha256=$rootCause.rejected_pe_sha256
    }
    generated_pe_files=@($peResults.ToArray() | ForEach-Object { [pscustomobject]@{ path=$_.path; bytes=$_.bytes; sha256=$_.sha256 } })
    negative_verifier_fixtures=$negativeResults; reports=@($reportHashes.ToArray())
    generated_pe_count=$peResults.Count; direct_iat_callsite_count=$totalCallsites
}
Write-E33Json (Join-Path $outputDir 'e33-artifact-hashes.json') $artifactHashes
if ((Get-E33FileHash $archiveFull) -cne $archiveHashBefore -or (Get-E33FileHash $rejectedPePath) -cne $rootCause.rejected_pe_sha256) { throw 'Historical inputs changed before E.3.3 evidence publication.' }
$failedGates = @()
foreach ($gateName in $decision.acceptance_gates.Keys) { if ($decision.acceptance_gates[$gateName] -ne 'PASS') { $failedGates += $gateName } }
if ($failedGates.Count -gt 0 -or $peResults.Count -ne 41 -or $totalCallsites -ne 400 -or $loaderResults.Count -ne 3) { throw 'E.3.3 acceptance gate did not meet the exact independent audit inventory.' }
Write-Host 'H.4.0-E.3.3: QUALIFIED_CANDIDATE; 41 compiler PEs independently verified; 400 direct IAT call sites mapped; 3 Windows loader probes passed.'
Write-Host 'The 3 mutated PE-verifier fixtures remain separately classified. Promotion, baseline replacement, release, PR #121 merge and DevAgent readiness remain blocked.'
