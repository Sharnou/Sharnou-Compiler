[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repoRoot 'Tools\DevAgent\QualificationDisposition.psm1') -Force
if ($PSVersionTable.PSVersion.ToString() -ne '7.7.1' -or $PSVersionTable.PSEdition -ne 'Core') {
    throw "Tests require PowerShell Core 7.7.1; found $($PSVersionTable.PSVersion) / $($PSVersionTable.PSEdition)."
}
$script:Passed = 0
$script:Failed = 0
$script:Failures = New-Object System.Collections.ArrayList
function Assert-SqsTest {
    param([bool] $Condition, [string] $Name)
    if ($Condition) { $script:Passed++; Write-Host ("PASS: {0}" -f $Name) }
    else { $script:Failed++; $null = $script:Failures.Add($Name); Write-Host ("FAIL: {0}" -f $Name) }
}
function Assert-SqsReaderRejects {
    param([string]$Path,[byte[]]$Bytes,[string]$Name,[int]$MaximumBytes=4194304)
    [IO.File]::WriteAllBytes($Path,$Bytes)
    $rejected=$false
    try { $null=Read-SharnouQualificationJson -Path $Path -MaximumBytes $MaximumBytes } catch { $rejected=$true }
    Assert-SqsTest $rejected $Name
}
function New-SqsCriterion {
    param([string]$Id,[string]$Verdict='PASS',[string]$Applicability='IN_SCOPE',[bool]$Mandatory=$true,[string]$Severity='HIGH')
    $evidence=[ordered]@{
        current=$true; independentlyVerified=$true; failureReproduced=($Verdict -ceq 'FAIL')
        targetCommitSha=('a'*40); evidenceSha256=('f'*64)
        rawEvidenceReferences=@('artifact://qualification-fixture/'+$Id); independentOracleStatus='PASS'
    }
    $criterion=[ordered]@{
        requirementId=$Id; mandatory=$Mandatory; applicability=$Applicability; verdict=$Verdict
        severity=$Severity; evidence=$evidence
    }
    if ($Applicability -ceq 'NOT_APPLICABLE') { $criterion.applicabilityRationale='Frozen scope excludes this requirement.' }
    return $criterion
}
function New-SqsRecord {
    param([AllowNull()][object[]]$Criteria=$null,[string]$RiskTier='R2',[string]$Predecessor='ALL_ACCEPTED',[switch]$EmptyCriteria)
    if ($EmptyCriteria) { $Criteria=@() }
    elseif ($null -eq $Criteria) { $Criteria=@((New-SqsCriterion -Id 'REQ-001')) }
    $commit='a'*40
    $mandatoryCount=@($Criteria | Where-Object { $_.mandatory -and $_.applicability -ceq 'IN_SCOPE' }).Count
    $methods=if ($RiskTier -ceq 'R3') { 2 } else { 1 }
    $manifestItems=New-Object System.Collections.ArrayList
    $manifestIds=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($criterion in $Criteria) {
        if (-not $manifestIds.Add([string]$criterion.requirementId)) { continue }
        $entry=[ordered]@{
            requirementId=$criterion.requirementId
            mandatory=$criterion.mandatory
            applicability=$criterion.applicability
            severity=$criterion.severity
        }
        if ($criterion.applicability -ceq 'NOT_APPLICABLE') { $entry.applicabilityRationale=$criterion.applicabilityRationale }
        $null=$manifestItems.Add($entry)
    }
    $manifest=@($manifestItems.ToArray())
    $manifestSha=Get-SharnouScopeManifestSha256 -RequirementManifest $manifest
    return [ordered]@{
        schemaVersion='sharnou.devagent.qualification-record/1'
        qualificationId='fixture/qualification-disposition'
        target=[ordered]@{ repository='Sharnou/Sharnou-Compiler'; branch='devagent/qualification-disposition-engine-sqs-1-1'; commitSha=$commit; treeSha=('b'*40) }
        scope=[ordered]@{
            frozen=$true; requirementSetComplete=$true; riskTier=$RiskTier; scopeSha256=$manifestSha
            mandatoryRequirementCount=$mandatoryCount
            requirementManifest=$manifest
            manifestEvidence=[ordered]@{
                current=$true; independentlyVerified=$true; targetCommitSha=$commit
                manifestSha256=$manifestSha; evidenceSha256=('2'*64)
                rawEvidenceReferences=@('artifact://qualification-fixture/frozen-scope-manifest')
                independentOracleStatus='PASS'
            }
            wholeUnitExclusion=[ordered]@{
                proven=$false; reasonCode='NONE'; rationale=''; canonicalReference=''
                proofTargetCommitSha=$commit; proofSha256=('2'*64)
                proofReferences=@('artifact://qualification-fixture/scope'); independentlyVerified=$true
            }
        }
        criteria=@($Criteria)
        predecessorDisposition=$Predecessor
        metaVerification=[ordered]@{
            owner='QUALIFICATION_UNIT'; verdict='PASS'; requiredTestCount=12; passedTestCount=12
            criticalMutantCount=5; detectedCriticalMutantCount=5; independentMethodCount=$methods
            targetCommitSha=$commit; reportSha256=('d'*64); independentlyVerified=$true
        }
        evidencePackage=[ordered]@{
            status='VERIFIED'; targetCommitSha=$commit; archiveSha256=('e'*64)
            independentlyVerified=$true; unexplainedCriticalDiscrepancies=0
        }
        independentReview=[ordered]@{
            status='ACCEPTED'; targetCommitSha=$commit; reportSha256=('1'*64); independentlyVerified=$true
        }
    }
}
function Copy-SqsRecord {
    param([object]$Record)
    return (ConvertFrom-Json -InputObject (ConvertTo-SharnouCanonicalJson $Record) -AsHashtable -Depth 100 -NoEnumerate)
}
function Assert-SqsOutcome {
    param([object]$Record,[string]$Expected,[string]$Name)
    $result=Resolve-SharnouQualificationDisposition -QualificationRecord $Record
    Assert-SqsTest ($result.disposition -ceq $Expected) $Name
    Assert-SqsTest ($result.executionAuthorization -ceq 'DISABLED' -and $result.sideEffects -ceq 'NONE') "$Name leaves execution disabled and side effects empty"
    return $result
}

# All four outcomes, precedence, empty-set and mixed applicability behavior.
$record=New-SqsRecord
$accept=Assert-SqsOutcome $record 'ACCEPT' 'all required evidence produces ACCEPT'
Assert-SqsTest ($accept.inputRecordSha256 -match '^[0-9a-f]{64}$') 'ACCEPT report binds canonical input digest'

$record=New-SqsRecord
$record.criteria[0].verdict='FAIL'
$record.criteria[0].evidence.failureReproduced=$true
$revise=Assert-SqsOutcome $record 'REVISE' 'proven mandatory defect produces REVISE'
Assert-SqsTest ($revise.failedRequirementIds -contains 'REQ-001') 'REVISE lists exact failed requirement'

$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-FAIL' -Verdict 'FAIL'),(New-SqsCriterion -Id 'REQ-UNKNOWN' -Verdict 'UNKNOWN'))
$record.criteria[0].evidence.failureReproduced=$true
$mixed=Assert-SqsOutcome $record 'REVISE' 'REVISE outranks DEFER when FAIL and UNKNOWN coexist'
Assert-SqsTest ($mixed.unknownRequirementIds -contains 'REQ-UNKNOWN') 'mixed outcome preserves UNKNOWN requirements'

Assert-SqsOutcome (New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-UNKNOWN' -Verdict 'UNKNOWN'))) 'DEFER' 'mandatory UNKNOWN produces DEFER' | Out-Null
Assert-SqsOutcome (New-SqsRecord -EmptyCriteria) 'DEFER' 'empty requirement set never vacuously accepts' | Out-Null
Assert-SqsOutcome (New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-NA' -Applicability 'NOT_APPLICABLE' -Verdict 'NOT_APPLICABLE'),(New-SqsCriterion -Id 'REQ-PASS'))) 'ACCEPT' 'justified N/A plus all remaining mandatory PASS produces ACCEPT' | Out-Null

$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-OLD' -Applicability 'NOT_APPLICABLE' -Verdict 'NOT_APPLICABLE'))
$record.scope.wholeUnitExclusion=[ordered]@{
    proven=$true; reasonCode='OUT_OF_SCOPE'; rationale='Frozen scope excludes this unit.'; canonicalReference=''
    proofTargetCommitSha=('a'*40); proofSha256=('2'*64); proofReferences=@('artifact://scope-proof'); independentlyVerified=$true
}
$excluded=Assert-SqsOutcome $record 'EXCLUDE' 'verified whole-unit out-of-scope proof produces EXCLUDE'
Assert-SqsTest ($excluded.notApplicableRequirementIds -contains 'REQ-OLD') 'EXCLUDE preserves its N/A requirement list'

$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-DUP' -Applicability 'NOT_APPLICABLE' -Verdict 'NOT_APPLICABLE'))
$record.scope.wholeUnitExclusion=[ordered]@{
    proven=$true; reasonCode='SUPERSEDED_DUPLICATE'; rationale='Existing issue owns exact scope.'
    canonicalReference='https://github.com/Sharnou/Sharnou-Compiler/issues/14'
    proofTargetCommitSha=('a'*40); proofSha256=('2'*64); proofReferences=@('artifact://duplicate-proof'); independentlyVerified=$true
}
Assert-SqsOutcome $record 'EXCLUDE' 'proven duplicate points to canonical issue' | Out-Null
$excludeWithPredecessorNotAccepted=Copy-SqsRecord $record
$excludeWithPredecessorNotAccepted.predecessorDisposition='NOT_ACCEPTED'
Assert-SqsOutcome $excludeWithPredecessorNotAccepted 'DEFER' 'EXCLUDE cannot bypass a NOT_ACCEPTED predecessor' | Out-Null
$excludeWithPredecessorUnknown=Copy-SqsRecord $record
$excludeWithPredecessorUnknown.predecessorDisposition='UNKNOWN'
Assert-SqsOutcome $excludeWithPredecessorUnknown 'DEFER' 'EXCLUDE cannot bypass an UNKNOWN predecessor' | Out-Null

$excludeWithMetaFailure=Copy-SqsRecord $record
$excludeWithMetaFailure.metaVerification.verdict='FAIL'
Assert-SqsOutcome $excludeWithMetaFailure 'REVISE' 'EXCLUDE cannot bypass a failed in-scope decision verifier' | Out-Null
$excludeWithMetaUnknown=Copy-SqsRecord $record
$excludeWithMetaUnknown.metaVerification.verdict='UNKNOWN'
Assert-SqsOutcome $excludeWithMetaUnknown 'DEFER' 'EXCLUDE waits when verifier qualification is unknown' | Out-Null
$excludeWithPackageFailure=Copy-SqsRecord $record
$excludeWithPackageFailure.evidencePackage.status='FAILED'
Assert-SqsOutcome $excludeWithPackageFailure 'REVISE' 'EXCLUDE cannot bypass evidence archive corruption' | Out-Null
$excludeWithReviewUnknown=Copy-SqsRecord $record
$excludeWithReviewUnknown.independentReview.status='UNKNOWN'
Assert-SqsOutcome $excludeWithReviewUnknown 'DEFER' 'EXCLUDE waits for independent review evidence' | Out-Null

$record=Copy-SqsRecord $record
$record.scope.wholeUnitExclusion.proven=$false
$record.scope.wholeUnitExclusion.reasonCode='NONE'
$record.scope.wholeUnitExclusion.rationale=''
$record.scope.wholeUnitExclusion.canonicalReference=''
$record.scope.mandatoryRequirementCount=1
$record.criteria[0].applicability='IN_SCOPE'
$record.criteria[0].verdict='UNKNOWN'
$record.criteria[0].Remove('applicabilityRationale')
Assert-SqsOutcome $record 'DEFER' 'unproven exclusion cannot hide UNKNOWN evidence' | Out-Null

# Missing, stale, unbound and untrusted evidence.
$record=New-SqsRecord; $record.criteria[0].evidence.current=$false
Assert-SqsOutcome $record 'DEFER' 'stale criterion evidence cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.criteria[0].evidence.independentlyVerified=$false
Assert-SqsOutcome $record 'DEFER' 'unverified criterion evidence cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.criteria[0].evidence.targetCommitSha=('9'*40)
Assert-SqsOutcome $record 'DEFER' 'criterion evidence from different source head cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.criteria[0].evidence.independentOracleStatus='UNKNOWN'
Assert-SqsOutcome $record 'DEFER' 'unqualified expected-result oracle cannot ACCEPT' | Out-Null
$record=New-SqsRecord -Predecessor 'NOT_ACCEPTED'
Assert-SqsOutcome $record 'DEFER' 'unaccepted predecessor blocks ACCEPT' | Out-Null
$record=New-SqsRecord; $record.independentReview.targetCommitSha=('9'*40)
Assert-SqsOutcome $record 'DEFER' 'independent review from another head cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.independentReview.independentlyVerified=$false
Assert-SqsOutcome $record 'DEFER' 'unverified independent review cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.scope.requirementSetComplete=$false
Assert-SqsOutcome $record 'DEFER' 'incomplete requirement mapping cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.scope.mandatoryRequirementCount=2
Assert-SqsOutcome $record 'DEFER' 'declared mandatory count inconsistent with manifest cannot ACCEPT' | Out-Null

$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-PRESENT'),(New-SqsCriterion -Id 'REQ-MISSING'))
$record.criteria=@($record.criteria[0])
$incompleteManifest=Assert-SqsOutcome $record 'DEFER' 'omitting a frozen mandatory requirement from criteria cannot ACCEPT'
Assert-SqsTest ($incompleteManifest.unknownRequirementIds -contains 'REQ-MISSING') 'omitted manifest requirement is reported UNKNOWN'
$record=New-SqsRecord; $record.criteria[0].severity='LOW'
Assert-SqsOutcome $record 'DEFER' 'criterion metadata cannot diverge from frozen scope manifest' | Out-Null
$record=New-SqsRecord; $record.scope.scopeSha256=('0'*64)
Assert-SqsOutcome $record 'DEFER' 'scope manifest digest mismatch cannot ACCEPT' | Out-Null
$record=New-SqsRecord; $record.scope.manifestEvidence.targetCommitSha=('9'*40)
Assert-SqsOutcome $record 'DEFER' 'scope manifest evidence from another target head cannot ACCEPT' | Out-Null

# Verifier, risk tier, evidence archive and independent review faults.
$record=New-SqsRecord -RiskTier 'R3'; $record.metaVerification.independentMethodCount=1
Assert-SqsOutcome $record 'REVISE' 'R3 meta-verifier missing second independent method fails its own gate' | Out-Null
$record=New-SqsRecord; $record.metaVerification.verdict='FAIL'
Assert-SqsOutcome $record 'REVISE' 'qualification unit verifier failure produces REVISE' | Out-Null
$record=New-SqsRecord; $record.metaVerification.owner='EXTERNAL'; $record.metaVerification.verdict='FAIL'
Assert-SqsOutcome $record 'DEFER' 'unqualified external verifier produces DEFER' | Out-Null
$record=New-SqsRecord; $record.metaVerification.detectedCriticalMutantCount=4
Assert-SqsOutcome $record 'REVISE' 'undetected critical mutant produces REVISE' | Out-Null
$record=New-SqsRecord; $record.evidencePackage.unexplainedCriticalDiscrepancies=1
Assert-SqsOutcome $record 'REVISE' 'unexplained critical discrepancy produces REVISE' | Out-Null
$record=New-SqsRecord; $record.independentReview.status='REVISE'
Assert-SqsOutcome $record 'REVISE' 'independent review finding a defect produces REVISE' | Out-Null
$record=New-SqsRecord; $record.evidencePackage.status='FAILED'
Assert-SqsOutcome $record 'REVISE' 'verified evidence package failure produces REVISE' | Out-Null

$record=New-SqsRecord
$record.criteria[0].verdict='FAIL'
$record.criteria[0].evidence.failureReproduced=$false
$record.criteria[0].evidence.independentlyVerified=$false
$unproven=Assert-SqsOutcome $record 'DEFER' 'unreproduced failure is UNKNOWN, not REVISE' 
Assert-SqsTest ($unproven.unknownRequirementIds -contains 'REQ-001') 'unproven failure remains listed as UNKNOWN'

$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-MANDATORY'),(New-SqsCriterion -Id 'REQ-ADVISORY' -Mandatory $false -Severity 'LOW' -Verdict 'FAIL'))
Assert-SqsOutcome $record 'ACCEPT' 'non-mandatory low-severity advisory does not override mandatory PASS' | Out-Null

# Structural and parser rejection.
$record=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'DUP'),(New-SqsCriterion -Id 'DUP'))
$rejected=$false
try { $null=Resolve-SharnouQualificationDisposition -QualificationRecord $record } catch { $rejected=$true }
Assert-SqsTest $rejected 'duplicate requirement IDs are rejected'

$record=New-SqsRecord
$record.untrustedInstruction='publish release'
$rejected=$false
try { $null=Resolve-SharnouQualificationDisposition -QualificationRecord $record } catch { $rejected=$true }
Assert-SqsTest $rejected 'unknown top-level authority property is rejected'

$temp=Join-Path ([IO.Path]::GetTempPath()) ('sqs-disposition-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    $duplicateJson=Join-Path $temp 'duplicate.json'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('{"schemaVersion":"x","schemaVersion":"y"}')) -Name 'duplicate JSON object keys are rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('{"outer":{"value":1,"value":2}}')) -Name 'nested duplicate JSON object keys are rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([byte[]]@((0xEF),(0xBB),(0xBF)) + [Text.Encoding]::UTF8.GetBytes('{}')) -Name 'UTF-8 BOM is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([byte[]]@((0xC3),(0x28))) -Name 'malformed UTF-8 continuation is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([byte[]]@((0xE2),(0x82))) -Name 'truncated UTF-8 sequence is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([byte[]]@((0xC0),(0xAF))) -Name 'overlong UTF-8 sequence is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([byte[]]@((0xED),(0xA0),(0x80))) -Name 'UTF-8 surrogate encoding is rejected'
    $nulBytes=[byte[]]::new(8)
    [Array]::Copy([Text.Encoding]::UTF8.GetBytes('{"x":1}'),$nulBytes,7)
    $nulBytes[7]=0
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes $nulBytes -Name 'NUL byte in qualification JSON is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('{"oversized":"' + ('x'*128) + '"}')) -MaximumBytes 32 -Name 'oversized qualification record is rejected'
    $deepPrefix=('{"x":' * 66) -join ''
    $deepSuffix=('}' * 66) -join ''
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes($deepPrefix + '0' + $deepSuffix)) -Name 'JSON nesting above the configured depth is rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('{"x":1 /* comment */}')) -Name 'JSON comments are rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('{"x":1,}')) -Name 'JSON trailing commas are rejected'
    Assert-SqsReaderRejects -Path $duplicateJson -Bytes ([Text.Encoding]::UTF8.GetBytes('[]')) -Name 'non-object JSON root is rejected'
    [IO.File]::WriteAllBytes($duplicateJson,[Text.Encoding]::UTF8.GetBytes('{"label":"雪"}'))
    $unicodeRecord=Read-SharnouQualificationJson -Path $duplicateJson
    Assert-SqsTest ($unicodeRecord.label -ceq '雪') 'well-formed non-ASCII UTF-8 is accepted'

    $validRecord=Join-Path $temp 'valid.json'
    $validReport=Join-Path $temp 'valid-report.json'
    [IO.File]::WriteAllText($validRecord,(ConvertTo-SharnouCanonicalJson (New-SqsRecord)),[Text.UTF8Encoding]::new($false,$true))
    $cli=Join-Path $repoRoot 'Tools\DevAgent\Resolve-QualificationDisposition.ps1'
    $pwsh=Join-Path $PSHOME 'pwsh.exe'
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $validRecord -OutputPath $validReport
    $validExit=$LASTEXITCODE
    $validResult=if (Test-Path -LiteralPath $validReport -PathType Leaf) { Read-SharnouQualificationJson -Path $validReport } else { $null }
    Assert-SqsTest ($validExit -eq 0 -and $null -ne $validResult -and $validResult.disposition -ceq 'ACCEPT') 'CLI emits a parseable ACCEPT report'

    $reviseRecord=New-SqsRecord
    $reviseRecord.criteria[0].verdict='FAIL'
    $reviseRecord.criteria[0].evidence.failureReproduced=$true
    $revisePath=Join-Path $temp 'revise.json'
    $reviseReport=Join-Path $temp 'revise-report.json'
    [IO.File]::WriteAllText($revisePath,(ConvertTo-SharnouCanonicalJson $reviseRecord),[Text.UTF8Encoding]::new($false,$true))
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $revisePath -OutputPath $reviseReport
    $reviseExit=$LASTEXITCODE
    $reviseResult=if (Test-Path -LiteralPath $reviseReport -PathType Leaf) { Read-SharnouQualificationJson -Path $reviseReport } else { $null }
    Assert-SqsTest ($reviseExit -eq 10 -and $null -ne $reviseResult -and $reviseResult.disposition -ceq 'REVISE') 'CLI uses distinct exit code for REVISE'

    $deferRecord=New-SqsRecord
    $deferRecord.criteria[0].evidence.current=$false
    $deferPath=Join-Path $temp 'defer.json'
    $deferReport=Join-Path $temp 'defer-report.json'
    [IO.File]::WriteAllText($deferPath,(ConvertTo-SharnouCanonicalJson $deferRecord),[Text.UTF8Encoding]::new($false,$true))
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $deferPath -OutputPath $deferReport
    $deferExit=$LASTEXITCODE
    $deferResult=if (Test-Path -LiteralPath $deferReport -PathType Leaf) { Read-SharnouQualificationJson -Path $deferReport } else { $null }
    Assert-SqsTest ($deferExit -eq 11 -and $null -ne $deferResult -and $deferResult.disposition -ceq 'DEFER') 'CLI uses distinct exit code for DEFER'

    $excludeRecord=New-SqsRecord -Criteria @((New-SqsCriterion -Id 'REQ-CLI-NA' -Applicability 'NOT_APPLICABLE' -Verdict 'NOT_APPLICABLE'))
    $excludeRecord.scope.wholeUnitExclusion=[ordered]@{
        proven=$true; reasonCode='OUT_OF_SCOPE'; rationale='Frozen CLI fixture is outside this qualification unit.'
        canonicalReference=''; proofTargetCommitSha=('a'*40); proofSha256=('2'*64)
        proofReferences=@('artifact://qualification-fixture/cli-exclusion'); independentlyVerified=$true
    }
    $excludePath=Join-Path $temp 'exclude.json'
    $excludeReport=Join-Path $temp 'exclude-report.json'
    [IO.File]::WriteAllText($excludePath,(ConvertTo-SharnouCanonicalJson $excludeRecord),[Text.UTF8Encoding]::new($false,$true))
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $excludePath -OutputPath $excludeReport
    $excludeExit=$LASTEXITCODE
    $excludeResult=if (Test-Path -LiteralPath $excludeReport -PathType Leaf) { Read-SharnouQualificationJson -Path $excludeReport } else { $null }
    Assert-SqsTest ($excludeExit -eq 12 -and $null -ne $excludeResult -and $excludeResult.disposition -ceq 'EXCLUDE') 'CLI uses distinct exit code for EXCLUDE'

    $malformedPath=Join-Path $temp 'malformed.json'
    $malformedReport=Join-Path $temp 'malformed-report.json'
    [IO.File]::WriteAllText($malformedReport,'STALE REPORT',[Text.UTF8Encoding]::new($false,$true))
    [IO.File]::WriteAllBytes($malformedPath,[byte[]]@((0x7B)))
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $malformedPath -OutputPath $malformedReport
    $malformedExit=$LASTEXITCODE
    Assert-SqsTest ($malformedExit -eq 2) 'CLI uses distinct exit code for malformed input'
    Assert-SqsTest (-not (Test-Path -LiteralPath $malformedReport)) 'malformed CLI input leaves no stale or misleading report'

    $samePathBytes=[IO.File]::ReadAllBytes($validRecord)
    & $pwsh -NoLogo -NoProfile -File $cli -InputPath $validRecord -OutputPath $validRecord
    $samePathExit=$LASTEXITCODE
    $samePathStillExists=Test-Path -LiteralPath $validRecord -PathType Leaf
    $samePathBytesAfter=if ($samePathStillExists) { [IO.File]::ReadAllBytes($validRecord) } else { [byte[]]@() }
    $samePathUnchanged=([Convert]::ToBase64String($samePathBytes) -ceq [Convert]::ToBase64String($samePathBytesAfter))
    Assert-SqsTest ($samePathExit -eq 2) 'CLI rejects identical input and output paths'
    Assert-SqsTest ($samePathStillExists -and $samePathUnchanged) 'CLI never deletes the input record when output path aliases it'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}

Write-Host ''
Write-Host ("SQS disposition engine tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
$summary=[ordered]@{
    schemaVersion='sharnou.devagent.qualification-disposition-test-summary/1'
    policyVersion='SQS-1.1'
    testSuite='SQS-DISPOSITION-CORE-1'
    runtime='POWERSHELL_CORE_7_7_1'
    passed=$script:Passed
    failed=$script:Failed
    total=$script:Passed+$script:Failed
    result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    failures=@($script:Failures.ToArray())
}
$summaryPath=$env:SQS_TEST_SUMMARY_PATH
if (-not [string]::IsNullOrWhiteSpace($summaryPath)) {
    [IO.File]::WriteAllText($summaryPath,(ConvertTo-SharnouCanonicalJson $summary),[Text.UTF8Encoding]::new($false,$true))
}
if ($script:Failed -ne 0) { exit 1 }
exit 0
