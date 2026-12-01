[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$auditDir = Join-Path $root 'Build\CA493ImportDescriptorMetadata'
$auditReportPath = Join-Path $auditDir 'ca4-9-3-import-descriptor-metadata-audit.v1.json'
$ca491ReportPath = Join-Path $root 'Build\CA491VerifierRepair\ca4-9-1-full-mutation-matrix.v1.json'
$ca492ReportPath = Join-Path $root 'Build\CA492VirtualSectionBounds\ca4-9-2-rva-virtual-section-bounds.v1.json'
$out = Join-Path $root 'Build\CA494ImportDescriptorBindingPolicy'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$auditDriverPath = Join-Path $root 'Tests\PEVerifier\Test-ImportDescriptorMetadataAudit.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'

function Get-Hash([string]$path) {
    return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Require([bool]$condition,[string]$message) {
    if (-not $condition) { throw ("CA-4.9.4: " + $message) }
}
function Invoke-CurrentVerifier([string]$path) {
    try {
        $output = @(& $verifierPath -Path $path 2>&1)
        return [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    } catch {
        return [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Read-U32([byte[]]$bytes,[int]$offset) {
    if ($offset -lt 0 -or ($offset + 4) -gt $bytes.Length) { throw 'CA-4.9.4 DWORD read outside image bounds.' }
    return [UInt32][BitConverter]::ToUInt32($bytes,$offset)
}

foreach ($path in @($auditReportPath,$ca491ReportPath,$ca492ReportPath,$verifierPath,$compilerPath,$auditDriverPath,$fixturePath)) {
    Require (Test-Path -LiteralPath $path -PathType Leaf) ("Required input missing: {0}" -f $path)
}
if (Test-Path -LiteralPath $out -PathType Container) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null

$audit = Get-Content -LiteralPath $auditReportPath -Raw | ConvertFrom-Json
$ca491 = Get-Content -LiteralPath $ca491ReportPath -Raw | ConvertFrom-Json
$ca492 = Get-Content -LiteralPath $ca492ReportPath -Raw | ConvertFrom-Json

# CA-4.9.3 is intentionally the immutable pre-repair audit from the exact
# parent candidate. Do not regenerate it with the repaired verifier.
Require ($audit.schema -eq 'ca4-9-3-import-descriptor-metadata-audit.v1') 'Unexpected CA-4.9.3 report schema.'
Require ($audit.disposition -eq 'IMPORT_DESCRIPTOR_METADATA_AUDIT_CAPTURED') 'CA-4.9.3 audit disposition is incomplete.'
Require ($audit.tested_commit -eq '256f109b309898e34c12ed65fcd2e189b3f3d5f3') 'CA-4.9.3 report is not from the pinned pre-repair commit.'
Require ($audit.workflow_run_id -eq '46607268288') 'CA-4.9.3 report is not from the pinned Windows audit run.'
Require ($audit.runner_os -eq 'Windows' -and $audit.powershell_version.StartsWith('5.1')) 'CA-4.9.3 report was not produced on Windows PowerShell 5.1.'
Require ($audit.baseline.descriptor_count -ge 1) 'CA-4.9.3 baseline has no non-null descriptors.'
Require ($audit.cases.Count -eq (1 + ($audit.baseline.descriptor_count * 4) + 2)) 'CA-4.9.3 case count does not match the descriptor matrix.'
Require ($audit.verifier_sha256 -eq '92bfb608c239d8c8582676013772ecd2e6fe537601c94fc46062c3a02511322b') 'Pre-repair verifier hash does not match the pinned CA-4.9.3 identity.'
Require ((Get-Hash $auditReportPath) -eq '97a03bf76a6b7cf2e555c549206ba8363ea3ffa056db3621aabc0ccf07425916') 'CA-4.9.3 report SHA-256 does not match the pinned archived evidence.'
Require ($audit.test_driver_sha256 -eq 'd6b4648890b926cccaea00bb2c907b314ad38e8890813bd346b8ce88610b7053') 'CA-4.9.3 audit driver hash does not match its pinned identity.'
Require ((Get-Hash $compilerPath) -eq $audit.compiler_sha256) 'Stage0 compiler differs from the compiler that emitted the archived CA-4.9.3 images.'
Require ((Get-Hash $fixturePath) -eq $audit.fixture_sha256) 'Fixture differs from the source used to emit the archived CA-4.9.3 images.'
Require ((Get-Hash $auditDriverPath) -eq $audit.test_driver_sha256) 'CA-4.9.3 audit driver source differs from its pinned identity.'

# The CA-4.9.1/4.9.2 controls are freshly rerun in this current workflow.
Require ($ca491.schema -eq 'ca4-9-1-full-mutation-matrix.v1' -and $ca491.case_count -eq 83 -and $ca491.passed -eq 83 -and $ca491.failed -eq 0) 'Inherited CA-4.9.1 matrix is not 83/83.'
Require ($ca491.tested_commit -eq $env:GITHUB_SHA -and $ca491.workflow_run_id -eq $env:GITHUB_RUN_ID) 'CA-4.9.1 report is not bound to this exact Windows workflow run.'
$boundCases = @($ca491.cases | Where-Object { $_.name -eq 'UnsupportedDirectory-BoundImport-Nonzero' })
Require ($boundCases.Count -eq 1 -and -not $boundCases[0].expected_accept -and -not $boundCases[0].actual_accept) 'CA-4.9.1 did not reject a nonzero BoundImport directory.'
Require ($ca492.schema -eq 'ca4-9-2-rva-virtual-section-bounds.v1' -and $ca492.case_count -eq 17 -and $ca492.passed -eq 17 -and $ca492.failed -eq 0) 'Inherited CA-4.9.2 matrix is not 17/17.'
Require ($ca492.tested_commit -eq $env:GITHUB_SHA -and $ca492.workflow_run_id -eq $env:GITHUB_RUN_ID) 'CA-4.9.2 report is not bound to this exact Windows workflow run.'

$script:baseline = [IO.File]::ReadAllBytes((Join-Path $auditDir 'baseline.exe'))
Require ((Get-Hash (Join-Path $auditDir 'baseline.exe')) -eq $audit.baseline.sha256) 'Retained original compiler-output baseline hash differs from the CA-4.9.3 report.'
foreach ($descriptor in @($audit.baseline.descriptors)) {
    Require ($descriptor.time_date_stamp -eq '0x00000000') ("Baseline descriptor {0} does not have zero TimeDateStamp." -f $descriptor.index)
    Require ($descriptor.forwarder_chain -eq '0x00000000') ("Baseline descriptor {0} does not have zero ForwarderChain." -f $descriptor.index)
}

# Prove the repaired verifier accepts a newly emitted, unmodified Stage0 PE.
$freshBaselinePath = Join-Path $out 'fresh-stage0-baseline.exe'
& $compilerPath -Source $fixturePath -Output $freshBaselinePath
Require (Test-Path -LiteralPath $freshBaselinePath -PathType Leaf) 'Stage0 failed to emit a fresh positive-control PE.'
$freshBaselineResult = Invoke-CurrentVerifier $freshBaselinePath
Require ($freshBaselineResult.Accepted) ("Fresh Stage0 positive control was rejected: {0}" -f $freshBaselineResult.Diagnostic)

$caseResults = New-Object 'System.Collections.Generic.List[object]'
$seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
$expectedImages = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$null = $expectedImages.Add('baseline.exe')
$baselineCount = 0
$timestampCount = 0
$forwarderSentinelCount = 0
$forwarderIndexObservationCount = 0
$guardCount = 0

foreach ($case in $audit.cases) {
    Require ($seenNames.Add([string]$case.name)) ("Duplicate CA-4.9.3 case: {0}" -f $case.name)
    $imageName = [string]($case.name + '.exe')
    $null = $expectedImages.Add($imageName)
    $imagePath = Join-Path $auditDir $imageName
    Require (Test-Path -LiteralPath $imagePath -PathType Leaf) ("Archived image missing: {0}" -f $case.name)
    $imageHash = Get-Hash $imagePath
    Require ($imageHash -eq $case.sha256) ("Archived image SHA-256 mismatch: {0}" -f $case.name)
    $imageBytes = [IO.File]::ReadAllBytes($imagePath)
    Require ([long]$imageBytes.Length -eq [long]$case.bytes) ("Archived image length mismatch: {0}" -f $case.name)

    if (-not [string]::IsNullOrEmpty([string]$case.mutated_dword_offset)) {
        $offset = [Convert]::ToInt32(([string]$case.mutated_dword_offset).Substring(2),16)
        $before = Read-U32 $script:baseline $offset
        $after = Read-U32 $imageBytes $offset
        Require ($after -eq [UInt32]$case.mutated_dword_after -and $before -eq [UInt32]$case.mutated_dword_before -and $before -ne $after) ("Mutated DWORD evidence mismatch: {0}" -f $case.name)
        $reportedOffsets = @($case.changed_file_offsets | ForEach-Object { [Convert]::ToInt32(([string]$_).Substring(2),16) })
        $actualOffsets = New-Object 'System.Collections.Generic.List[int]'
        for ($i=0; $i -lt $imageBytes.Length; $i++) {
            if ($script:baseline[$i] -ne $imageBytes[$i]) { $actualOffsets.Add($i) }
        }
        Require ($reportedOffsets.Count -eq $actualOffsets.Count) ("Changed-byte inventory count mismatch: {0}" -f $case.name)
        foreach ($changedOffset in $actualOffsets) {
            Require ($changedOffset -ge $offset -and $changedOffset -lt ($offset + 4)) ("Mutation changed bytes outside its target DWORD: {0}" -f $case.name)
            Require ($reportedOffsets -contains $changedOffset) ("Mutation report omitted changed byte 0x{0:X}: {1}" -f $changedOffset,$case.name)
        }
    } else {
        Require ($case.name -eq 'Clean-Stage0-Baseline') 'Only the clean baseline may omit a mutation DWORD locator.'
        Require ($imageHash -eq $audit.baseline.sha256) 'Clean positive-control image differs from the retained compiler output.'
        Require (@($case.changed_file_offsets).Count -eq 0) 'Clean baseline unexpectedly records changed byte offsets.'
    }

    # Execute the repaired verifier against every retained case image.
    $actual = Invoke-CurrentVerifier $imagePath
    $expected = 'OBSERVATION_ONLY'
    $matched = $true
    $rationale = ''
    if ($case.name -eq 'Clean-Stage0-Baseline') {
        $baselineCount++
        $expected = 'ACCEPT'
        $matched = [bool]$actual.Accepted
        $rationale = 'The pristine Stage0 PE remains accepted.'
    } elseif ($case.name -match '^Descriptor-\d{2}-TimeDateStamp-(00000001|FFFFFFFF)$') {
        $timestampCount++
        $expected = 'REJECT_NONZERO_TIMESTAMP'
        $matched = (-not [bool]$actual.Accepted) -and $actual.Diagnostic.Contains('nonzero TimeDateStamp') -and $actual.Diagnostic.Contains('Stage0 unbound import profile requires zero.')
        $rationale = 'A nonzero binding timestamp is incompatible with the unbound Stage0 profile.'
    } elseif ($case.name -match '^Descriptor-\d{2}-ForwarderChain-FFFFFFFF$') {
        $forwarderSentinelCount++
        $expected = 'ACCEPT_NO_FORWARDERS_SENTINEL'
        $matched = [bool]$actual.Accepted
        $rationale = 'The documented no-forwarders sentinel remains accepted; no ForwarderChain restriction was added.'
    } elseif ($case.name -match '^Descriptor-\d{2}-ForwarderChain-00000001$') {
        $forwarderIndexObservationCount++
        $expected = 'OBSERVATION_ONLY_FORWARDER_INDEX'
        $matched = [bool]$actual.Accepted -and (-not $actual.Diagnostic.Contains('TimeDateStamp'))
        $rationale = 'Record behavior without claiming this isolated value proves forwarder-chain validity or invalidity.'
    } elseif ($case.name -like 'Null-Terminator-*') {
        $guardCount++
        $expected = 'REJECT_NONZERO_NULL_TERMINATOR'
        $matched = (-not [bool]$actual.Accepted) -and $actual.Diagnostic.Contains('Null import descriptor is not fully zeroed.')
        $rationale = 'The pre-existing complete-zero null descriptor guard remains in force.'
    }
    if (-not $matched) {
        throw ("CA-4.9.4 case {0} failed {1}; accepted={2}; diagnostic={3}" -f $case.name,$expected,$actual.Accepted,$actual.Diagnostic)
    }
    $caseResults.Add([pscustomobject]@{
        name=$case.name
        expected=$expected
        pre_repair_verifier_accepted=[bool]$case.verifier_accepted
        repaired_verifier_accepted=[bool]$actual.Accepted
        repaired_verifier_diagnostic=$actual.Diagnostic
        sha256=$imageHash
        bytes=[long]$imageBytes.Length
        matched=[bool]$matched
        rationale=$rationale
    })
}
Require ($baselineCount -eq 1) 'Expected exactly one pristine baseline control.'
Require ($timestampCount -eq ($audit.baseline.descriptor_count * 2)) 'Timestamp rejection matrix is incomplete.'
Require ($forwarderSentinelCount -eq $audit.baseline.descriptor_count) 'No-forwarders sentinel matrix is incomplete.'
Require ($forwarderIndexObservationCount -eq $audit.baseline.descriptor_count) 'Non-sentinel ForwarderChain observations are incomplete.'
Require ($guardCount -eq 2) 'Both null descriptor guard controls are required.'

$actualImages = @(Get-ChildItem -LiteralPath $auditDir -File -Filter '*.exe' | ForEach-Object { $_.Name })
Require ($actualImages.Count -eq $expectedImages.Count) 'CA-4.9.3 executable inventory contains missing or extra images.'
foreach ($name in $actualImages) {
    Require ($expectedImages.Contains($name)) ("Unexpected CA-4.9.3 executable: {0}" -f $name)
}
$allAuditFiles = @(Get-ChildItem -LiteralPath $auditDir -File -Recurse)
Require ($allAuditFiles.Count -eq ($audit.cases.Count + 2)) 'CA-4.9.3 downloaded artifact contains a missing or extra file.'
Require ((Get-Hash (Join-Path $auditDir 'baseline.exe')) -eq $audit.baseline.sha256) 'Duplicate baseline compiler output hash mismatch.'

$verifierHash = Get-Hash $verifierPath
$compilerHash = Get-Hash $compilerPath
$fixtureHash = Get-Hash $fixturePath
$auditReportHash = Get-Hash $auditReportPath
$ca491ReportHash = Get-Hash $ca491ReportPath
$ca492ReportHash = Get-Hash $ca492ReportPath
$auditDriverHash = Get-Hash $auditDriverPath
$driverHash = Get-Hash $PSCommandPath
$freshBaselineHash = Get-Hash $freshBaselinePath
$report = [pscustomobject]@{
    schema='ca4-9-4-unbound-import-timestamp-policy.v1'
    repository='Sharnou/Sharnou-Compiler'
    milestone='CA-4.9.4'
    disposition='STAGE0_UNBOUND_TIMESTAMP_POLICY_VERIFIED'
    tested_commit=$env:GITHUB_SHA
    workflow_run_id=$env:GITHUB_RUN_ID
    workflow_run_attempt=$env:GITHUB_RUN_ATTEMPT
    runner_os=$env:RUNNER_OS
    powershell_version=$PSVersionTable.PSVersion.ToString()
    verifier_sha256=$verifierHash
    compiler_sha256=$compilerHash
    fixture_sha256=$fixtureHash
    test_driver_sha256=$driverHash
    ca493_source_commit='256f109b309898e34c12ed65fcd2e189b3f3d5f3'
    ca493_source_run_id='46607268288'
    ca493_report_sha256=$auditReportHash
    ca493_verifier_sha256=$audit.verifier_sha256
    ca493_test_driver_sha256=$auditDriverHash
    ca491_report_sha256=$ca491ReportHash
    ca492_report_sha256=$ca492ReportHash
    descriptor_count=$audit.baseline.descriptor_count
    ca493_case_count=$audit.cases.Count
    archived_pe_count=$actualImages.Count
    fresh_baseline_sha256=$freshBaselineHash
    verified_case_count=$caseResults.Count
    timestamp_rejection_count=$timestampCount
    forwarder_no_forwarders_positive_count=$forwarderSentinelCount
    forwarder_index_observation_count=$forwarderIndexObservationCount
    null_terminator_guard_count=$guardCount
    policy=[pscustomobject]@{
        non_null_time_date_stamp='MUST_BE_ZERO'
        forwarder_chain='NO_NEW_RESTRICTION; 0xFFFFFFFF no-forwarders sentinel remains accepted; non-sentinel semantics deferred'
        bound_import_directory='UNSUPPORTED; inherited CA-4.9.1 negative control remains rejected'
    }
    case_results=@($caseResults.ToArray())
}
$reportPath = Join-Path $out 'ca4-9-4-unbound-import-timestamp-policy.v1.json'
$report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $reportPath -Encoding UTF8
Write-Host ("CA-4.9.4 PASS: {0} audit cases verified; {1} nonzero timestamps rejected; {2} no-forwarders sentinels accepted; {3} forwarder-index observations recorded; {4} null controls rejected." -f $caseResults.Count,$timestampCount,$forwarderSentinelCount,$forwarderIndexObservationCount,$guardCount)
Write-Host ("CA-4.9.4 report: {0}" -f $reportPath)
