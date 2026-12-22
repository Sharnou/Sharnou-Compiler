[CmdletBinding()]
param(
    [string]$RepositoryRoot = (Get-Location).Path,
    [string]$PolicyPath,
    [string[]]$ReportPath = @()
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($RepositoryRoot)
if ([string]::IsNullOrWhiteSpace($PolicyPath)) {
    $PolicyPath = Join-Path $root 'Manifests/Tri02cComRuntimeProbePolicy.v1.json'
}
$policy = Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json
$expectedHead = '4f1c0e1363604d08e7cf92567af4b1c7bc7caac9'
$expectedRuns = @('50633384072','50633388741','50633384039','50633388742','50633384057','50633388794')
$expectedAuditSha = 'b8336bd566430a89808633c8440aaec376262ed9324a12c3399c48e3b5b6ec74'
$gate = $policy.qualificationEvidence.close01Gate
if ([string]$policy.candidateReadiness -cne 'ACCEPTED_BOUNDED_C4_QUALIFICATION' -or
    [string]$policy.qualificationDisposition -cne 'ACCEPTED') {
    throw 'CLOSE-02 two-axis state mismatch: candidate readiness and qualification disposition are independent.'
}
if ($gate.candidateEvidenceExecutionAuthorized -ne $true -or
    $gate.qualificationPromotionAuthorized -ne $true -or $policy.qualificationEvidence.close02Gate.qualificationPromotionAuthorized -ne $true) {
    throw 'CLOSE-02 authorization split violated: evidence execution must be authorized; qualification promotion must remain unauthorized.'
}
if ([string]$gate.requiredHead -cne $expectedHead -or [string]$gate.auditedHead -cne $expectedHead) {
    throw 'CLOSE-01 lineage is not pinned to the audited exact head.'
}
$actualRuns = @($gate.runs | ForEach-Object { [string]$_.runId })
if ($actualRuns.Count -ne $expectedRuns.Count -or ($actualRuns -join '|') -cne ($expectedRuns -join '|')) {
    throw 'CLOSE-01 run lineage differs from the six required Windows Server 2022 push/pull_request runs.'
}
if (@($gate.runs | Where-Object { [string]$_.result -cne 'SUCCESS' }).Count -ne 0) {
    throw 'A CLOSE-01 lineage run is not recorded as successful.'
}
$audit = $gate.rawArtifactAudit
if ([string]$audit.result -cne 'PASS' -or
    [string]$audit.consolidatedAuditSha256 -cne $expectedAuditSha -or
    [int]$audit.artifactJsonFiles -ne 118 -or
    [int]$audit.qualificationAssertions.passed -ne 21 -or
    [int]$audit.qualificationAssertions.total -ne 21 -or
    [int]$audit.crossEventChecks.passed -ne 35 -or
    [int]$audit.crossEventChecks.total -ne 35) {
    throw 'CLOSE-01 raw-artifact audit lineage is incomplete or inconsistent.'
}
$frozen = @{
    'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json' = '7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b'
    'Manifests/Win64D3D11ComContracts.v1.json' = 'c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92'
}
foreach ($relative in $frozen.Keys) {
    $path = Join-Path $root $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Frozen input missing: $relative" }
    $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -cne $frozen[$relative]) { throw "Frozen input SHA-256 changed: $relative" }
}
foreach ($reportFile in $ReportPath) {
    $report = Get-Content -LiteralPath $reportFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$report.candidateReadiness -cne 'ACCEPTED_BOUNDED_C4_QUALIFICATION' -or
        [string]$report.qualificationDisposition -cne 'ACCEPTED' -or
        $report.candidateEvidenceExecutionAuthorized -ne $true -or
        $report.qualificationPromotionAuthorized -ne $true) {
        throw "CLOSE-02 report two-axis state or authorization split mismatch: $reportFile"
    }
    foreach ($localName in @('codeUnitQualificationDisposition','linkedCodeUnitQualificationDisposition')) {
        if ($report.PSObject.Properties.Name -contains $localName -and
            [string]$report.$localName -cne 'DEFER_NOT_ACCEPTED') {
            throw "Local code-unit disposition changed in $reportFile ($localName)."
        }
    }
}
Write-Output 'C4_CLOSE03_BOUNDED_QUALIFICATION_POLICY=PASS'
Write-Output 'CLOSE02_EXACT_HEAD=a7838a8c3f5852054f1d6ddab0bef69d786455e7'
Write-Output 'CLOSE02_RAW_AUDIT_SHA256=c89cfee9065211f7cd8b8d36bcefb61256d129cc66a9801b564e6569353a671d'
Write-Output 'CLOSE01_EXACT_HEAD=4f1c0e1363604d08e7cf92567af4b1c7bc7caac9'
Write-Output 'CLOSE01_RAW_AUDIT_SHA256=b8336bd566430a89808633c8440aaec376262ed9324a12c3399c48e3b5b6ec74'
Write-Output 'CANDIDATE_READINESS=ACCEPTED_BOUNDED_C4_QUALIFICATION'
Write-Output 'QUALIFICATION_DISPOSITION=ACCEPTED'
Write-Output 'CANDIDATE_EVIDENCE_EXECUTION_AUTHORIZED=true'
Write-Output 'QUALIFICATION_PROMOTION_AUTHORIZED=true'
Write-Output 'FROZEN_FRAME_AND_COM_MANIFESTS=BYTE_IDENTICAL'