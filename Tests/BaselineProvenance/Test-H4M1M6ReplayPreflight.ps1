[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$modulePath = Join-Path $root 'Tools\BaselineProvenance\H4M1M6Replay.psm1'
$runnerPath = Join-Path $root 'Tools\BaselineProvenance\Invoke-H4M1M6OriginalReplay.ps1'
Import-Module -Name $modulePath -Force -ErrorAction Stop
$passed = 0
function Assert-E3 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
}
$contract = @(Get-H4M1M6ReplaySuiteContract)
Assert-E3 ($contract.Count -eq 5) 'E.3 must define exactly five frozen original M1-M6 suites.'
$sum = ($contract | Measure-Object -Property ExpectedCases -Sum).Sum
Assert-E3 ($sum -eq 83) 'E.3 original suite totals must remain exactly 83.'
$expected = @{stage2=25;stage4=20;'pe-verifier'=4;stage5=25;stage6=9}
$expectedPaths = @{
    stage2='Tests\Test-Stage2.ps1'
    stage4='Tests\Test-Stage4.ps1'
    'pe-verifier'='Tests\Test-PEVerifier.ps1'
    stage5='Tests\Test-Stage5.ps1'
    stage6='Tests\Test-Stage6.ps1'
}
foreach ($suite in $contract) {
    Assert-E3 ($suite.ExpectedCases -eq $expected[$suite.Id]) ('Unexpected original case count for '+$suite.Id)
    Assert-E3 ($suite.Runner -ceq $expectedPaths[$suite.Id]) ('E.3 runner is not the original archive runner: '+$suite.Id)
    Assert-E3 ($suite.OriginalRunner -ceq $suite.Runner) ('E.3 must not substitute a rewritten suite runner: '+$suite.Id)
    Assert-E3 (-not [IO.Path]::IsPathRooted($suite.Runner)) ('Original suite runner must remain archive-relative: '+$suite.Id)
    Assert-E3 (-not [string]::IsNullOrWhiteSpace($suite.SuccessMarker)) ('Suite success marker is missing: '+$suite.Id)
}

$e2ManifestPath = Join-Path $root 'Tests\BaselineProvenance\windows-real-archive-evidence.v1.json'
$e2 = Get-Content -LiteralPath $e2ManifestPath -Raw | ConvertFrom-Json
Assert-E3 ($e2.evidence_package.sha256 -eq '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6') 'E.3 immutable source package pin drifted.'
Assert-E3 ($e2.inputs.m1_m6.sha256 -eq '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164') 'E.3 original M1-M6 archive pin drifted.'
Assert-E3 ($e2.inputs.m1_m6.embedded_sidecar.sha256 -eq '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9') 'E.3 original sidecar pin drifted.'
Assert-E3 ($e2.evidence_state.e3_m1_m6_83_case_replay -eq 'EXECUTED_FAILED_79_OF_83_36_PASS_43_FAIL_4_BLOCKED') 'E.3 must preserve the observed failed replay disposition.'
Assert-E3 ($e2.evidence_state.e3_1_import_descriptor_forensics -eq 'IMPLEMENTED_NOT_YET_EXECUTED') 'E.3.1 must remain pending until Windows evidence is inspected.'
Assert-E3 ($e2.evidence_state.e3_1_exact_head_windows_qualification -eq 'PENDING') 'E.3.1 exact-head Windows qualification remains pending.'
Assert-E3 ($e2.evidence_state.e4_historical_m6_fix1_adjudication -eq 'NOT_STARTED') 'E.3 must not open E.4.'
Assert-E3 ($e2.evidence_state.h4_0_f -eq 'CLOSED_NOT_STARTED') 'E.3 must not open H.4.0-F.'
Assert-E3 (Test-Path -LiteralPath $runnerPath -PathType Leaf) 'E.3 original replay runner is missing.'

$moduleText = Get-Content -LiteralPath $modulePath -Raw
$runnerText = Get-Content -LiteralPath $runnerPath -Raw
Assert-E3 ([regex]::Matches($moduleText,'SuccessMarker=').Count -eq 5) 'Every original suite must pin exactly one success marker.'
foreach ($scriptPath in @($modulePath,$runnerPath)) {
    $scriptTokens = $null
    $scriptErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$scriptTokens,[ref]$scriptErrors) | Out-Null
    $scriptErrorSummary = @($scriptErrors | ForEach-Object { 'line '+[string]$_.Extent.StartLineNumber+': '+[string]$_.Message }) -join '; '
    Assert-E3 ($scriptErrors.Count -eq 0) ('E.3 PowerShell source parses under Windows PowerShell 5.1: '+(Split-Path -Leaf $scriptPath)+'; '+$scriptErrorSummary)
}
$runnerContracts = @(
    'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_PASS',
    'e2Manifest.outputs_sha256',
    'e2Manifest.tool_sha256.$toolName',
    'Same-run E.2 outer evidence package byte identity',
    '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164',
    '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9',
    'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9',
    '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80',
    'archived_original_executed=([bool](-not $Fix1ImportLayout))',
    'original_archive_toolchain_used=([bool](-not $Fix1ImportLayout))',
    'M1-M6-execution-tree-copy.v1.json',
    'duplicateCaseNames -eq 0',
    'successMarkerMatches.Count -eq 1',
    'ReadToEndAsync()',
    'WaitForExit($TimeoutSeconds * 1000)',
    'case_results=@($caseResultsAll.ToArray())',
    'evidence-file-inventory.v1.json',
    'Fix1ImportLayout',
    'H4M1M6ImportFix1.psm1',
    'WINDOWS_M1_M6_FIX1_83_CASE_REPLAY_PASS',
    'execution_tree_is_fix1_candidate',
    'fix1_evidence_substituted=([bool]$Fix1ImportLayout)'
)
foreach ($contractText in $runnerContracts) {
    Assert-E3 ($runnerText.Contains($contractText)) ('E.3 runner must preserve original-toolchain and provenance contract: '+$contractText)
}
foreach ($forbidden in @('Invoke-Expression','H4Compatibility','elif (1)','Test.ps1','Build.ps1','Run.ps1','Dev.ps1','current_h4_compiler_used=$true','current_h4_pe_verifier_used=$true')) {
    Assert-E3 (-not $runnerText.Contains($forbidden)) ('E.3 must not rewrite or substitute original suite/toolchain inputs: '+$forbidden)
}
Assert-E3 ($runnerText.Contains("original_source_sha256")) 'E.3 run manifest includes original test-harness source hashes.'
Assert-E3 ($runnerText.Contains("GeneratedPE")) 'E.3 run manifest includes generated PE hashes.'
Assert-E3 ($runnerText.Contains('if ($Fix1ImportLayout)')) 'E.3.2 Fix1 is an explicit opt-in branch; original E.3 remains the default.'
Assert-E3 ($runnerText.Contains('Invoke-H4M1M6ImportFix1Patch')) 'E.3.2 applies Fix1 only to the isolated execution-tree compiler.'
Assert-E3 ($runnerText.Contains('five_original_suite_drivers_byte_identical=$true')) 'E.3.2 preserves the exact original five test drivers.'
Assert-E3 ($runnerText.Contains('Get-E3Sha256 -Path $rejectedPePath')) 'E.3.2 verifies the retained same-run rejected PE bytes before compiler transformation.'
Assert-E3 ($runnerText.Contains('lastDescriptor.raw_hex')) 'E.3.2 verifies the same-run raw bytes of the malformed descriptor before compiler transformation.'
Assert-E3 ($runnerText.Contains('forensicReport.import_iat_intersection.byte_count')) 'E.3.2 verifies the parser report records the 68-byte import/IAT overlap.'
$archiveInvariantToken = 'original_archive_bytes_modified=$false'
Assert-E3 ($runnerText.Contains($archiveInvariantToken)) 'E.3 preserves original archive bytes.'
$compilerPathToken = 'Join-Path $pristineRoot ''Stage0\SharnouCompiler.ps1'''
Assert-E3 ($runnerText.Contains($compilerPathToken)) 'E.3 binds and executes the original archived compiler path.'
$verifierPathToken = 'Join-Path $pristineRoot ''Tools\SharnouPEVerify.ps1'''
Assert-E3 ($runnerText.Contains($verifierPathToken)) 'E.3 binds and executes the original archived PE verifier path.'
Write-Host ('H.4.0-E.3 original replay preflight: {0} assertions passed.' -f $passed)
