[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\EcosystemCampaign.psm1') -Force
$script:Passed = 0
$script:Failed = 0
$script:Failures = New-Object System.Collections.ArrayList

function Assert-Eco {
    param([bool]$Condition,[string]$Name)
    if ($Condition) {
        $script:Passed++
        Write-Host "PASS: $Name"
    } else {
        $script:Failed++
        $null = $script:Failures.Add($Name)
        Write-Host "FAIL: $Name"
    }
}
function Copy-Eco {
    param([object]$Value)
    return (ConvertFrom-Json -InputObject (ConvertTo-EcosystemCanonicalJson $Value) -ErrorAction Stop)
}
function New-EcoEvidence {
    param([string]$Repository='Sharnou/Sharnou-Compiler',[int]$Number=228)
    $baseSha = 'a' * 40
    $headSha = 'b' * 40
    return [pscustomobject][ordered]@{
        schemaVersion = 'sharnou.devagent.ecosystem-pr-evidence/1'
        repository = $Repository
        number = $Number
        state = 'open'
        draft = $true
        merged = $false
        baseBranch = 'Sharnou-Compiler'
        baseSha = $baseSha
        headBranch = 'devagent/fixture'
        headSha = $headSha
        commitSha = $headSha
        testedHeadSha = $headSha
        workflowRunId = 987654321
        testTotals = [pscustomobject][ordered]@{ passed=42; failed=0; skipped=0; total=42 }
        artifacts = @(
            [pscustomobject][ordered]@{
                name = 'ecosystem-test-results'
                downloadState = 'DOWNLOADED'
                sha256 = ('c' * 64)
                verifiedSha256 = ('c' * 64)
            }
        )
        independentReview = [pscustomobject][ordered]@{
            status = 'PASS'
            reviewedHeadSha = $headSha
            reportSha256 = ('d' * 64)
            verifiedReportSha256 = ('d' * 64)
        }
        ownerAcceptance = [pscustomobject][ordered]@{
            status = 'RECORDED'
            acceptedHeadSha = $headSha
            sourceRecordUrl = 'https://github.com/Sharnou/Sharnou-Compiler/issues/229'
        }
        requiredArtifacts = @('ecosystem-test-results')
    }
}

function Get-TestSha256 {
    param([Parameter(Mandatory=$true)][string]$Text)
    $utf8 = New-Object System.Text.UTF8Encoding($false,$true)
    $bytes = $utf8.GetBytes($Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function New-EcoReferenceSnapshot {
    param([string]$Repository='Sharnou/Sharnou-Compiler',[int]$Number=228,[string]$HeadSha=('b' * 40),[string]$BaseSha=('a' * 40),[string]$HeadBranch='devagent/fixture',[string]$BaseBranch='Sharnou-Compiler')
    $payload = [pscustomobject][ordered]@{
        number=$Number; state='open'; draft=$true; merged=$false
        base=[pscustomobject][ordered]@{ ref=$BaseBranch; sha=$BaseSha }
        head=[pscustomobject][ordered]@{ ref=$HeadBranch; sha=$HeadSha }
    }
    $body = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.github-api-snapshot/1'
        snapshotKind='pull_request'; repository=$Repository; number=$Number
        source='GITHUB_PULL_REQUEST_API_SNAPSHOT'; capturedAtUtc='2026-12-12T12:00:00Z'
        sourceUrl="https://api.github.com/repos/$Repository/pulls/$Number"
        responseBody=$body; responseSha256=(Get-TestSha256 $body)
    }
}
function New-EcoWorkflowSnapshot {
    param([string]$Repository='Sharnou/Sharnou-Compiler',[long]$RunId=987654321,[string]$HeadSha=('b' * 40),[string]$Status='completed',[string]$Conclusion='success')
    $payload = [pscustomobject][ordered]@{ id=$RunId; status=$Status; conclusion=$Conclusion; head_sha=$HeadSha }
    $body = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.github-api-snapshot/1'
        snapshotKind='workflow_run'; repository=$Repository; number=$RunId
        source='GITHUB_ACTIONS_RUN_API_SNAPSHOT'; capturedAtUtc='2026-12-12T12:00:00Z'
        sourceUrl="https://api.github.com/repos/$Repository/actions/runs/$RunId"
        responseBody=$body; responseSha256=(Get-TestSha256 $body)
    }
}

$manifestPath = Join-Path $root 'Projects\DevAgent\EcosystemCampaign.v1.json'
$schemaPath = Join-Path $root 'Schemas\DevAgent\EcosystemCampaign.v1.schema.json'

$runtimeVersion = $PSVersionTable.PSVersion.ToString()
$runtimeEdition = [string]$PSVersionTable.PSEdition
Assert-Eco ($runtimeVersion -eq '7.7.1') 'test suite runs on pinned PowerShell 7.7.1'
Assert-Eco ($runtimeEdition -eq 'Core') 'test suite runs on PowerShell Core, not Windows PowerShell 5.1'
$campaign = Read-EcosystemJsonFile -Path $manifestPath -MaximumBytes 1048576
$schema = Read-EcosystemJsonFile -Path $schemaPath -MaximumBytes 524288

# Independently review the DGA-0.1R artifact package carried by the base branch.
$baselineIndexPath = Join-Path $root 'Docs\ECOSYSTEM-BASELINE-2026-12.json'
$baselineIndex = Read-EcosystemJsonFile -Path $baselineIndexPath -MaximumBytes 1048576
$integrityEntries = @($baselineIndex.integrity.artifacts.PSObject.Properties)
foreach ($entry in $integrityEntries) {
    $relativePath = [string]$entry.Name
    $fullPath = Join-Path $root ($relativePath.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $expected = $entry.Value
    $exists = Test-Path -LiteralPath $fullPath -PathType Leaf
    Assert-Eco $exists ("DGA-0.1R artifact exists: " + $relativePath)
    if ($relativePath -ceq 'Projects/DevAgent/EcosystemCampaign.v1.json') {
        # DGA-0.2 intentionally extends this baseline manifest on its child branch.
        & git cat-file -e ([string]$expected.git_blob_sha) 2>$null
        $baselineObjectExists = ($LASTEXITCODE -eq 0)
        Assert-Eco $baselineObjectExists 'DGA-0.1R campaign manifest baseline Git object remains retained in the repository object database'
        continue
    }
    if ($exists) {
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        $sha256 = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $gitBlobSha = Get-EcosystemGitBlobSha1 -Bytes $bytes
        Assert-Eco ($bytes.Length -eq [int]$expected.utf8_byte_length) ("DGA-0.1R artifact byte length: " + $relativePath + " actual=" + $bytes.Length + " expected=" + $expected.utf8_byte_length)
        Assert-Eco ($sha256 -ceq [string]$expected.sha256) ("DGA-0.1R artifact SHA-256: " + $relativePath + " actual=" + $sha256 + " expected=" + $expected.sha256)
        Assert-Eco ($gitBlobSha -ceq [string]$expected.git_blob_sha) ("DGA-0.1R artifact Git blob SHA-1: " + $relativePath + " actual=" + $gitBlobSha + " expected=" + $expected.git_blob_sha)
    }
}
$candidateManifestBytes = [System.IO.File]::ReadAllBytes($manifestPath)
$candidateManifestBlob = Get-EcosystemGitBlobSha1 -Bytes $candidateManifestBytes
$headManifestBlob = (& git rev-parse 'HEAD:Projects/DevAgent/EcosystemCampaign.v1.json').Trim()
Assert-Eco ($candidateManifestBlob -ceq $headManifestBlob) 'DGA-0.2 candidate manifest bytes match its exact checked-out Git blob'
$candidateManifestSha256 = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
Assert-Eco ($candidateManifestSha256 -match '^[0-9a-f]{64}Assert-Eco ($baselineIndex.current_totals.open_issues -eq $remoteInventory.totals.open_issues) 'DGA-0.1R index issue count matches the captured remote inventory'
Assert-Eco ($campaign.evidenceSnapshot.openIssues -eq $remoteInventory.totals.open_issues) 'universal campaign snapshot issue count matches DGA-0.1R remote inventory'

$schemaResult = Test-EcosystemJsonSchema -Instance $campaign -Schema $schema
$validation = Test-EcosystemCampaignObject -Campaign $campaign -Schema $schema
Assert-Eco $schemaResult.valid 'universal manifest satisfies the implemented JSON Schema 2020-12 vocabulary subset'
Assert-Eco $validation.valid 'universal campaign and cross-contract invariants pass'
if (-not $validation.valid) { foreach ($message in $validation.errors) { Write-Host "VALIDATION DETAIL: $message" } }
Assert-Eco ($validation.milestoneCount -eq 34) 'combined graph includes eleven DGA, eleven GFX, six Pixel Art and six Hybrid 2.5D milestones'
Assert-Eco ($validation.dgaMilestoneCount -eq 11) 'existing DGA milestone inventory is retained without duplication'
Assert-Eco ($validation.workloadMilestoneCount -eq 23) 'existing workload milestone inventory is retained without duplication'
$dga02RecordRows = @($campaign.milestones | Where-Object { $_.id -eq 'DGA-0.2' })[0].records
Assert-Eco (@($dga02RecordRows | Where-Object { $_.kind -eq 'pull_request' -and $_.number -eq 230 }).Count -eq 1) 'DGA-0.2 tracks its existing implementation PR #230'
Assert-Eco $validation.gfxAdapter.valid 'typed GFX adapter validates its embedded source manifest and schema snapshots'
Assert-Eco ($validation.gfxAdapter.milestoneCount -eq 11) 'GFX adapter retains all eleven specialized milestone IDs'
Assert-Eco $validation.gfxAdapter.sourceManifestSchemaValid 'embedded GFX manifest validates against its pinned source schema'
Assert-Eco ($validation.gfxAdapter.liveSourceReFetch -eq 'NOT_RUN') 'adapter report does not claim a live source re-fetch'
Assert-Eco ($validation.gfxAdapter.sourceSchemaStandardsExecution -eq 'NOT_RUN') 'adapter report does not claim an external meta-schema engine run'

$gfx = @($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'gfx-campaign-v1' })[0]
$gfxIds = @($gfx.sourceManifestSnapshot.milestones | ForEach-Object { $_.id })
Assert-Eco (($gfxIds -join ',') -eq 'GFX-0.1,GFX-0.2,GFX-0.3,GFX-0.4,GFX-0.5,GFX-0.6,GFX-A.1,GFX-A.2,GFX-A.3,GFX-0.7,GFX-0.8') 'GFX original order and all IDs are preserved'
Assert-Eco (($gfx.sourceMilestoneIds -join ',') -eq ($gfxIds -join ',')) 'typed adapter ID index matches the embedded source manifest'
Assert-Eco ($gfx.preserveSourceDependencies -and $gfx.preserveAllowedPaths -and $gfx.preservePhysicalGpuGates -and $gfx.preserveOwnerDecisionGates -and $gfx.preserveHardStops) 'all specialized GFX preservation switches remain mandatory'
Assert-Eco ((ConvertTo-EcosystemCanonicalJson $gfx.sourceContinuousImprovementPolicy) -ceq (ConvertTo-EcosystemCanonicalJson $gfx.sourceManifestSnapshot.continuousImprovement)) 'GFX continuous-improvement policy is preserved deterministically'
$sourceWindows = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $_.requiresRealWindowsRuntimeEvidence }).Count
$sourceGpu = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $_.requiresPhysicalGpuEvidence }).Count
$sourcePathRecords = @($gfx.sourceManifestSnapshot.milestones | Where-Object { @($_.allowedPaths).Count -gt 0 }).Count
$sourceOwnerRecords = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $null -ne $_.PSObject.Properties['requiredOwnerDecisions'] }).Count
Assert-Eco ($sourceWindows -gt 0) 'GFX exact-Windows evidence gates are preserved'
Assert-Eco ($sourceGpu -gt 0) 'GFX physical-GPU evidence gates are preserved'
Assert-Eco ($sourcePathRecords -eq 11) 'allowed-path constraints exist for all eleven GFX milestones'
Assert-Eco ($sourceOwnerRecords -eq 11) 'owner-decision gate fields exist for all eleven GFX milestones'
Assert-Eco (($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'pixel-art-engine-v1' }).milestones.Count -eq 6) 'Pixel Art remains a separate six-milestone adapter'
Assert-Eco (($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'hybrid-25d-engine-v1' }).milestones.Count -eq 6) 'Hybrid 2.5D remains a separate six-milestone adapter'

$canonical1 = ConvertTo-EcosystemCanonicalJson $campaign
$canonical2 = ConvertTo-EcosystemCanonicalJson (ConvertFrom-Json -InputObject $canonical1 -ErrorAction Stop)
$cr = [string][char]13
Assert-Eco ($canonical1 -ceq $canonical2) 'canonical serialize/parse/serialize is idempotent'
Assert-Eco (-not $canonical1.Contains($cr)) 'canonical JSON uses LF line endings only'
$canonicalBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($canonical1)
Assert-Eco (-not ($canonicalBytes.Length -ge 3 -and $canonicalBytes[0] -eq 0xEF -and $canonicalBytes[1] -eq 0xBB -and $canonicalBytes[2] -eq 0xBF)) 'canonical JSON is UTF-8 without BOM'
Assert-Eco ((Get-EcosystemGitBlobSha1 -Bytes ([System.Text.Encoding]::UTF8.GetBytes(('hello' + [string][char]10)))) -ceq 'ce013625030ba8dba906f756967f9e9ca394464a') 'Git blob SHA-1 helper matches a known Git object vector'
$arrayShape = [pscustomobject][ordered]@{ empty=@(); single=@('only'); multiple=@('first','second') }
$arrayShapeJson = ConvertTo-EcosystemCanonicalJson $arrayShape
$arrayShapeParsed = ConvertFrom-Json -InputObject $arrayShapeJson -ErrorAction Stop
Assert-Eco (($arrayShapeParsed.empty -is [System.Array]) -and $arrayShapeParsed.empty.Count -eq 0) 'canonical JSON preserves empty arrays as arrays'
Assert-Eco (($arrayShapeParsed.single -is [System.Array]) -and $arrayShapeParsed.single.Count -eq 1 -and $arrayShapeParsed.single[0] -eq 'only') 'canonical JSON preserves singleton arrays as arrays'
Assert-Eco (($arrayShapeParsed.multiple -is [System.Array]) -and $arrayShapeParsed.multiple.Count -eq 2) 'canonical JSON preserves multi-item arrays and order'

$bad = Copy-Eco $campaign
$bad.milestones[1].id = 'DGA-0.1R'
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject duplicate milestone IDs'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-0.1R','DGA-0.1R')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject duplicate dependency edges'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-9.9')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject dangling dependencies'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-0.2')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject self-dependencies'
$bad = Copy-Eco $campaign
$bad.milestones[0].dependsOn = @('DGA-0.2')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject dependency cycles'
$disconnected = @(
    [pscustomobject]@{ id='Z-ROOT'; dependsOn=@() },
    [pscustomobject]@{ id='B-ROOT'; dependsOn=@() },
    [pscustomobject]@{ id='A-ROOT'; dependsOn=@() }
)
$disconnectedResult = Get-EcosystemTopologicalOrder -Nodes $disconnected
Assert-Eco ($disconnectedResult.valid -and ($disconnectedResult.topologicalOrder -join ',') -eq 'A-ROOT,B-ROOT,Z-ROOT') 'disconnected roots receive stable ordinal tie-breaking'
$badNodes = @(
    [pscustomobject]@{ id='A'; dependsOn=@('B') },
    [pscustomobject]@{ id='B'; dependsOn=@('A') }
)
Assert-Eco (-not (Get-EcosystemTopologicalOrder -Nodes $badNodes).valid) 'standalone DAG validator rejects a seeded two-node cycle'

$bad = Copy-Eco $campaign
$bad | Add-Member -NotePropertyName unapprovedCapability -NotePropertyValue $true
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject unknown manifest properties'
$bad = Copy-Eco $campaign
$bad.milestones[1].status = 'ACCEPTED'
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject invalid milestone enums'
$bad = Copy-Eco $campaign
$bad.workloadAdapters[0].sourceManifestSnapshot.milestones[0].allowedPaths[0] = '../../outside'
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject unsafe paths using the pinned GFX schema'
$bad = Copy-Eco $campaign
$bad.milestones[0].title = 'X' * 4001
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject oversized bounded fields'
$badSchema = Copy-Eco $schema
$badSchema | Add-Member -NotePropertyName unevaluatedProperties -NotePropertyValue $false
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $campaign -Schema $badSchema).valid) 'fail closed on an unsupported JSON Schema 2020-12 keyword'

$malformedCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes('{')) } catch { $malformedCaught = $true }
Assert-Eco $malformedCaught 'reject malformed JSON'
$utf8Caught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xC3,0x28)) } catch { $utf8Caught = $true }
Assert-Eco $utf8Caught 'reject malformed UTF-8 instead of replacing invalid bytes'
$bomCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xEF,0xBB,0xBF,0x7B,0x7D)) } catch { $bomCaught = $true }
Assert-Eco $bomCaught 'reject UTF-8 BOM input'

$plan = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation
$dgaBaseline = @($plan.milestones | Where-Object { $_.id -eq 'DGA-0.1R' })[0]
$dga02 = @($plan.milestones | Where-Object { $_.id -eq 'DGA-0.2' })[0]
Assert-Eco ($dgaBaseline.state -eq 'NOT_RUN') 'do not infer predecessor acceptance from its manifest declaration or open PR'
Assert-Eco ($dga02.state -eq 'DEFERRED') 'defer DGA-0.2 acceptance while DGA-0.1R lacks exact-head acceptance evidence'
Assert-Eco ($plan.acceptedMilestones.Count -eq 0) 'no milestone is reported ACCEPTED without evidence'
Assert-Eco ($plan.executionState -eq 'DISABLED') 'campaign planner cannot activate process execution'

$evidence = New-EcoEvidence
$referenceSnapshot = New-EcoReferenceSnapshot
$workflowSnapshot = New-EcoWorkflowSnapshot
$good = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results')
Assert-Eco ($good.valid -and $good.status -eq 'ACCEPTED') 'qualify only when independently hashed PR and workflow API response snapshots bind to the same head'
$refSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $referenceSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco ($refSnapshotResult.valid -and $refSnapshotResult.responseSha256 -eq $referenceSnapshot.responseSha256) 'independently recompute the raw GitHub PR API response SHA-256'
$workflowSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $workflowSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 987654321 -SnapshotKind 'workflow_run'
Assert-Eco ($workflowSnapshotResult.valid -and $workflowSnapshotResult.payload.head_sha -eq ('b' * 40)) 'independently parse and verify the Actions workflow-run API response'
$badEvidence = Copy-Eco $evidence
$badEvidence.headSha = 'e' * 40
$stale = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $stale.valid -and $stale.status -eq 'STALE') 'reject evidence head that differs from the raw PR API head'
$badEvidence = Copy-Eco $evidence
$badEvidence.commitSha = ''
$missingCommit = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingCommit.valid -and $missingCommit.status -eq 'STALE') 'reject missing exact tested commit SHA'
$badEvidence = Copy-Eco $evidence
$badEvidence.baseBranch = 'unexpected-base'
$baseMismatch = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $baseMismatch.valid -and $baseMismatch.status -eq 'BLOCKED') 'reject PR base branch mismatch against the independent API payload'
$badEvidence = Copy-Eco $evidence
$badEvidence.headBranch = 'unexpected-head'
$headBranchMismatch = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $headBranchMismatch.valid -and $headBranchMismatch.status -eq 'BLOCKED') 'reject PR head branch mismatch against the independent API payload'
$missingArtifact = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results','windows-runtime-capture')
Assert-Eco (-not $missingArtifact.valid -and $missingArtifact.status -eq 'BLOCKED') 'reject missing required artifacts'
$badEvidence = Copy-Eco $evidence
$badEvidence.artifacts[0].verifiedSha256 = 'e' * 64
$badDigest = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results')
Assert-Eco (-not $badDigest.valid) 'reject mismatched artifact SHA-256 evidence envelope'
$badEvidence = Copy-Eco $evidence
$badEvidence.testTotals = $null
$missingTotals = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingTotals.valid) 'reject missing test totals'
$badEvidence = Copy-Eco $evidence
$badEvidence.PSObject.Properties.Remove('independentReview')
$missingReview = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingReview.valid -and $missingReview.status -eq 'BLOCKED') 'reject absent independent review'
$badEvidence = Copy-Eco $evidence
$badEvidence.PSObject.Properties.Remove('ownerAcceptance')
$missingOwnerAcceptance = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco ($missingOwnerAcceptance.valid -and $missingOwnerAcceptance.status -eq 'OWNER_REVIEW') 'technical pass without owner acceptance remains OWNER_REVIEW'
$badEvidence = Copy-Eco $evidence
$badEvidence.ownerAcceptance.acceptedHeadSha = 'f' * 40
$wrongOwnerHead = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco ($wrongOwnerHead.valid -and $wrongOwnerHead.status -eq 'OWNER_REVIEW') 'owner acceptance attached to a different head cannot qualify the current head'
$ownerReview = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequireOwnerAcceptance $false
Assert-Eco ($ownerReview.valid -and $ownerReview.status -eq 'OWNER_REVIEW') 'technical evidence alone yields OWNER_REVIEW, never ACCEPTED'
$badEvidence = Copy-Eco $evidence
$badEvidence.workflowRunId = 0
$noRun = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $null
Assert-Eco (-not $noRun.valid -and $noRun.status -eq 'NOT_RUN') 'classify missing workflow evidence as NOT_RUN'
$runningSnapshot = New-EcoWorkflowSnapshot -Status 'in_progress' -Conclusion ''
$running = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $runningSnapshot
Assert-Eco (-not $running.valid -and $running.status -eq 'IN_PROGRESS') 'classify independently captured in-progress workflow as IN_PROGRESS'
$unknownSnapshot = New-EcoWorkflowSnapshot -Status 'completed' -Conclusion 'unrecognized'
$inconclusive = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $unknownSnapshot
Assert-Eco (-not $inconclusive.valid -and $inconclusive.status -eq 'INCONCLUSIVE') 'classify unknown workflow conclusion as INCONCLUSIVE'
$badWorkflowHead = New-EcoWorkflowSnapshot -HeadSha ('e' * 40)
$staleWorkflow = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $badWorkflowHead
Assert-Eco (-not $staleWorkflow.valid -and $staleWorkflow.status -eq 'STALE') 'reject workflow run whose exact head differs from the PR API head'
$badReference = Copy-Eco $referenceSnapshot
$badReference.responseSha256 = 'e' * 64
$badRefs = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $badReference -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $badRefs.valid -and $badRefs.status -eq 'BLOCKED') 'recompute and reject a tampered raw PR API response digest'
$badReference = Copy-Eco $referenceSnapshot
$badReference.sourceUrl = 'https://api.github.com/repos/attacker/repo/pulls/228'
$badUrl = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $badReference -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $badUrl.valid -and $badUrl.status -eq 'BLOCKED') 'reject a PR API response snapshot whose source URL does not match resource identity'
$missingReference = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $null -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingReference.valid -and $missingReference.status -eq 'BLOCKED') 'missing independent PR API response snapshot never qualifies evidence'
$missingWorkflowSnapshot = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $null
Assert-Eco (-not $missingWorkflowSnapshot.valid -and $missingWorkflowSnapshot.status -eq 'INCONCLUSIVE') 'missing independent workflow API response remains INCONCLUSIVE'

$evidenceSchemaPath = Join-Path $root 'Schemas\DevAgent\EcosystemEvidenceBundle.v1.schema.json'
$evidenceSchema = Read-EcosystemJsonFile -Path $evidenceSchemaPath -MaximumBytes 1048576
$bundleEvidence = New-EcoEvidence -Number 230
$bundleReference = New-EcoReferenceSnapshot -Number 230
$bundleWorkflow = New-EcoWorkflowSnapshot
$bundle = [pscustomobject][ordered]@{
    schemaVersion='sharnou.devagent.evidence-bundle/1'
    evidenceRecords=@($bundleEvidence)
    referenceSnapshots=@($bundleReference)
    workflowSnapshots=@($bundleWorkflow)
}
$bundleValidation = Test-EcosystemJsonSchema -Instance $bundle -Schema $evidenceSchema
Assert-Eco $bundleValidation.valid 'versioned evidence bundle satisfies its closed JSON Schema'
$badBundle = Copy-Eco $bundle
$badBundle | Add-Member -NotePropertyName untrustedCommand -NotePropertyValue 'run arbitrary process'
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $badBundle -Schema $evidenceSchema).valid) 'reject unknown evidence bundle properties'
$bundlePath = $env:DGA_EVIDENCE_BUNDLE_PATH
if ([string]::IsNullOrWhiteSpace($bundlePath)) { $bundlePath = Join-Path $env:TEMP 'DGA-0.2-TestEvidenceBundle.json' }
$bundlePath = [System.IO.Path]::GetFullPath($bundlePath)
$bundleParent = [System.IO.Path]::GetDirectoryName($bundlePath)
if (-not (Test-Path -LiteralPath $bundleParent -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($bundleParent) }
[System.IO.File]::WriteAllText($bundlePath,(ConvertTo-EcosystemCanonicalJson $bundle),(New-Object System.Text.UTF8Encoding($false)))
$bundleRoundTrip = Read-EcosystemJsonFile -Path $bundlePath -MaximumBytes 4194304
Assert-Eco ($bundleRoundTrip.schemaVersion -eq 'sharnou.devagent.evidence-bundle/1' -and $bundleRoundTrip.referenceSnapshots.Count -eq 1 -and $bundleRoundTrip.workflowSnapshots.Count -eq 1) 'serialize and read the bounded evidence bundle with PR and workflow snapshots'

$moduleText = [System.IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\EcosystemCampaign.psm1'))
$entryText = [System.IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\Invoke-EcosystemCampaign.ps1'))
$forbidden = '(?i)\b(Start-Process|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|Start-Job|cmd\.exe|powershell\.exe|pwsh\.exe)\b'
Assert-Eco (-not [regex]::IsMatch($moduleText,$forbidden)) 'validator module contains no process, shell, job or network invocation'
Assert-Eco (-not [regex]::IsMatch($entryText,$forbidden)) 'entry point contains no process, shell, job or network invocation'
Assert-Eco ($entryText -match "executionState\s*=\s*'DISABLED'") 'entry point reports execution as disabled'
Assert-Eco ($entryText -match "sideEffects\s*=\s*\$\(if") 'entry point reports output-file side effects truthfully'

Write-Host ''
Write-Host ("DGA-0.2 tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed + $script:Failed))

$summary = [pscustomobject][ordered]@{
    schemaVersion = 'sharnou.devagent.ecosystem-test-summary/1'
    campaignId = 'sharnou.portfolio'
    testSuite = 'DGA-0.2'
    passed = $script:Passed
    failed = $script:Failed
    total = ($script:Passed + $script:Failed)
    result = $(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    failures = @($script:Failures.ToArray())
    runtime = 'POWERSHELL_CORE_7_7_1_REQUIRED'
}
$summaryPath = $env:DGA_TEST_SUMMARY_PATH
if ([string]::IsNullOrWhiteSpace($summaryPath)) { $summaryPath = Join-Path $env:TEMP 'DGA-0.2-TestSummary.json' }
$summaryPath = [System.IO.Path]::GetFullPath($summaryPath)
$summaryParent = [System.IO.Path]::GetDirectoryName($summaryPath)
if (-not (Test-Path -LiteralPath $summaryParent -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($summaryParent) }
$summaryBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-EcosystemCanonicalJson $summary))
[System.IO.File]::WriteAllBytes($summaryPath,$summaryBytes)

if ($script:Failed -ne 0) { exit 1 }
exit 0
) 'DGA-0.2 candidate manifest has a measured SHA-256 digest'

$remoteInventory = Read-EcosystemJsonFile -Path (Join-Path $root 'Docs\ECOSYSTEM-REMOTE-INVENTORY-2026-12.json') -MaximumBytes 4194304
Assert-Eco ($baselineIndex.current_totals.open_issues -eq $remoteInventory.totals.open_issues) 'DGA-0.1R index issue count matches the captured remote inventory'
Assert-Eco ($campaign.evidenceSnapshot.openIssues -eq $remoteInventory.totals.open_issues) 'universal campaign snapshot issue count matches DGA-0.1R remote inventory'

$schemaResult = Test-EcosystemJsonSchema -Instance $campaign -Schema $schema
$validation = Test-EcosystemCampaignObject -Campaign $campaign -Schema $schema
Assert-Eco $schemaResult.valid 'universal manifest satisfies the implemented JSON Schema 2020-12 vocabulary subset'
Assert-Eco $validation.valid 'universal campaign and cross-contract invariants pass'
if (-not $validation.valid) { foreach ($message in $validation.errors) { Write-Host "VALIDATION DETAIL: $message" } }
Assert-Eco ($validation.milestoneCount -eq 34) 'combined graph includes eleven DGA, eleven GFX, six Pixel Art and six Hybrid 2.5D milestones'
Assert-Eco ($validation.dgaMilestoneCount -eq 11) 'existing DGA milestone inventory is retained without duplication'
Assert-Eco ($validation.workloadMilestoneCount -eq 23) 'existing workload milestone inventory is retained without duplication'
$dga02RecordRows = @($campaign.milestones | Where-Object { $_.id -eq 'DGA-0.2' })[0].records
Assert-Eco (@($dga02RecordRows | Where-Object { $_.kind -eq 'pull_request' -and $_.number -eq 230 }).Count -eq 1) 'DGA-0.2 tracks its existing implementation PR #230'
Assert-Eco $validation.gfxAdapter.valid 'typed GFX adapter validates its embedded source manifest and schema snapshots'
Assert-Eco ($validation.gfxAdapter.milestoneCount -eq 11) 'GFX adapter retains all eleven specialized milestone IDs'
Assert-Eco $validation.gfxAdapter.sourceManifestSchemaValid 'embedded GFX manifest validates against its pinned source schema'
Assert-Eco ($validation.gfxAdapter.liveSourceReFetch -eq 'NOT_RUN') 'adapter report does not claim a live source re-fetch'
Assert-Eco ($validation.gfxAdapter.sourceSchemaStandardsExecution -eq 'NOT_RUN') 'adapter report does not claim an external meta-schema engine run'

$gfx = @($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'gfx-campaign-v1' })[0]
$gfxIds = @($gfx.sourceManifestSnapshot.milestones | ForEach-Object { $_.id })
Assert-Eco (($gfxIds -join ',') -eq 'GFX-0.1,GFX-0.2,GFX-0.3,GFX-0.4,GFX-0.5,GFX-0.6,GFX-A.1,GFX-A.2,GFX-A.3,GFX-0.7,GFX-0.8') 'GFX original order and all IDs are preserved'
Assert-Eco (($gfx.sourceMilestoneIds -join ',') -eq ($gfxIds -join ',')) 'typed adapter ID index matches the embedded source manifest'
Assert-Eco ($gfx.preserveSourceDependencies -and $gfx.preserveAllowedPaths -and $gfx.preservePhysicalGpuGates -and $gfx.preserveOwnerDecisionGates -and $gfx.preserveHardStops) 'all specialized GFX preservation switches remain mandatory'
Assert-Eco ((ConvertTo-EcosystemCanonicalJson $gfx.sourceContinuousImprovementPolicy) -ceq (ConvertTo-EcosystemCanonicalJson $gfx.sourceManifestSnapshot.continuousImprovement)) 'GFX continuous-improvement policy is preserved deterministically'
$sourceWindows = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $_.requiresRealWindowsRuntimeEvidence }).Count
$sourceGpu = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $_.requiresPhysicalGpuEvidence }).Count
$sourcePathRecords = @($gfx.sourceManifestSnapshot.milestones | Where-Object { @($_.allowedPaths).Count -gt 0 }).Count
$sourceOwnerRecords = @($gfx.sourceManifestSnapshot.milestones | Where-Object { $null -ne $_.PSObject.Properties['requiredOwnerDecisions'] }).Count
Assert-Eco ($sourceWindows -gt 0) 'GFX exact-Windows evidence gates are preserved'
Assert-Eco ($sourceGpu -gt 0) 'GFX physical-GPU evidence gates are preserved'
Assert-Eco ($sourcePathRecords -eq 11) 'allowed-path constraints exist for all eleven GFX milestones'
Assert-Eco ($sourceOwnerRecords -eq 11) 'owner-decision gate fields exist for all eleven GFX milestones'
Assert-Eco (($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'pixel-art-engine-v1' }).milestones.Count -eq 6) 'Pixel Art remains a separate six-milestone adapter'
Assert-Eco (($campaign.workloadAdapters | Where-Object { $_.adapterId -eq 'hybrid-25d-engine-v1' }).milestones.Count -eq 6) 'Hybrid 2.5D remains a separate six-milestone adapter'

$canonical1 = ConvertTo-EcosystemCanonicalJson $campaign
$canonical2 = ConvertTo-EcosystemCanonicalJson (ConvertFrom-Json -InputObject $canonical1 -ErrorAction Stop)
$cr = [string][char]13
Assert-Eco ($canonical1 -ceq $canonical2) 'canonical serialize/parse/serialize is idempotent'
Assert-Eco (-not $canonical1.Contains($cr)) 'canonical JSON uses LF line endings only'
$canonicalBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($canonical1)
Assert-Eco (-not ($canonicalBytes.Length -ge 3 -and $canonicalBytes[0] -eq 0xEF -and $canonicalBytes[1] -eq 0xBB -and $canonicalBytes[2] -eq 0xBF)) 'canonical JSON is UTF-8 without BOM'
Assert-Eco ((Get-EcosystemGitBlobSha1 -Bytes ([System.Text.Encoding]::UTF8.GetBytes(('hello' + [string][char]10)))) -ceq 'ce013625030ba8dba906f756967f9e9ca394464a') 'Git blob SHA-1 helper matches a known Git object vector'
$arrayShape = [pscustomobject][ordered]@{ empty=@(); single=@('only'); multiple=@('first','second') }
$arrayShapeJson = ConvertTo-EcosystemCanonicalJson $arrayShape
$arrayShapeParsed = ConvertFrom-Json -InputObject $arrayShapeJson -ErrorAction Stop
Assert-Eco (($arrayShapeParsed.empty -is [System.Array]) -and $arrayShapeParsed.empty.Count -eq 0) 'canonical JSON preserves empty arrays as arrays'
Assert-Eco (($arrayShapeParsed.single -is [System.Array]) -and $arrayShapeParsed.single.Count -eq 1 -and $arrayShapeParsed.single[0] -eq 'only') 'canonical JSON preserves singleton arrays as arrays'
Assert-Eco (($arrayShapeParsed.multiple -is [System.Array]) -and $arrayShapeParsed.multiple.Count -eq 2) 'canonical JSON preserves multi-item arrays and order'

$bad = Copy-Eco $campaign
$bad.milestones[1].id = 'DGA-0.1R'
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject duplicate milestone IDs'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-0.1R','DGA-0.1R')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject duplicate dependency edges'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-9.9')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject dangling dependencies'
$bad = Copy-Eco $campaign
$bad.milestones[1].dependsOn = @('DGA-0.2')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject self-dependencies'
$bad = Copy-Eco $campaign
$bad.milestones[0].dependsOn = @('DGA-0.2')
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject dependency cycles'
$disconnected = @(
    [pscustomobject]@{ id='Z-ROOT'; dependsOn=@() },
    [pscustomobject]@{ id='B-ROOT'; dependsOn=@() },
    [pscustomobject]@{ id='A-ROOT'; dependsOn=@() }
)
$disconnectedResult = Get-EcosystemTopologicalOrder -Nodes $disconnected
Assert-Eco ($disconnectedResult.valid -and ($disconnectedResult.topologicalOrder -join ',') -eq 'A-ROOT,B-ROOT,Z-ROOT') 'disconnected roots receive stable ordinal tie-breaking'
$badNodes = @(
    [pscustomobject]@{ id='A'; dependsOn=@('B') },
    [pscustomobject]@{ id='B'; dependsOn=@('A') }
)
Assert-Eco (-not (Get-EcosystemTopologicalOrder -Nodes $badNodes).valid) 'standalone DAG validator rejects a seeded two-node cycle'

$bad = Copy-Eco $campaign
$bad | Add-Member -NotePropertyName unapprovedCapability -NotePropertyValue $true
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject unknown manifest properties'
$bad = Copy-Eco $campaign
$bad.milestones[1].status = 'ACCEPTED'
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject invalid milestone enums'
$bad = Copy-Eco $campaign
$bad.workloadAdapters[0].sourceManifestSnapshot.milestones[0].allowedPaths[0] = '../../outside'
Assert-Eco (-not (Test-EcosystemCampaignObject -Campaign $bad -Schema $schema).valid) 'reject unsafe paths using the pinned GFX schema'
$bad = Copy-Eco $campaign
$bad.milestones[0].title = 'X' * 4001
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $bad -Schema $schema).valid) 'reject oversized bounded fields'
$badSchema = Copy-Eco $schema
$badSchema | Add-Member -NotePropertyName unevaluatedProperties -NotePropertyValue $false
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $campaign -Schema $badSchema).valid) 'fail closed on an unsupported JSON Schema 2020-12 keyword'

$malformedCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes('{')) } catch { $malformedCaught = $true }
Assert-Eco $malformedCaught 'reject malformed JSON'
$utf8Caught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xC3,0x28)) } catch { $utf8Caught = $true }
Assert-Eco $utf8Caught 'reject malformed UTF-8 instead of replacing invalid bytes'
$bomCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xEF,0xBB,0xBF,0x7B,0x7D)) } catch { $bomCaught = $true }
Assert-Eco $bomCaught 'reject UTF-8 BOM input'

$plan = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation
$dgaBaseline = @($plan.milestones | Where-Object { $_.id -eq 'DGA-0.1R' })[0]
$dga02 = @($plan.milestones | Where-Object { $_.id -eq 'DGA-0.2' })[0]
Assert-Eco ($dgaBaseline.state -eq 'NOT_RUN') 'do not infer predecessor acceptance from its manifest declaration or open PR'
Assert-Eco ($dga02.state -eq 'DEFERRED') 'defer DGA-0.2 acceptance while DGA-0.1R lacks exact-head acceptance evidence'
Assert-Eco ($plan.acceptedMilestones.Count -eq 0) 'no milestone is reported ACCEPTED without evidence'
Assert-Eco ($plan.executionState -eq 'DISABLED') 'campaign planner cannot activate process execution'

$evidence = New-EcoEvidence
$referenceSnapshot = New-EcoReferenceSnapshot
$workflowSnapshot = New-EcoWorkflowSnapshot
$good = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results')
Assert-Eco ($good.valid -and $good.status -eq 'ACCEPTED') 'qualify only when independently hashed PR and workflow API response snapshots bind to the same head'
$refSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $referenceSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco ($refSnapshotResult.valid -and $refSnapshotResult.responseSha256 -eq $referenceSnapshot.responseSha256) 'independently recompute the raw GitHub PR API response SHA-256'
$workflowSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $workflowSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 987654321 -SnapshotKind 'workflow_run'
Assert-Eco ($workflowSnapshotResult.valid -and $workflowSnapshotResult.payload.head_sha -eq ('b' * 40)) 'independently parse and verify the Actions workflow-run API response'
$badEvidence = Copy-Eco $evidence
$badEvidence.headSha = 'e' * 40
$stale = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $stale.valid -and $stale.status -eq 'STALE') 'reject evidence head that differs from the raw PR API head'
$badEvidence = Copy-Eco $evidence
$badEvidence.commitSha = ''
$missingCommit = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingCommit.valid -and $missingCommit.status -eq 'STALE') 'reject missing exact tested commit SHA'
$badEvidence = Copy-Eco $evidence
$badEvidence.baseBranch = 'unexpected-base'
$baseMismatch = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $baseMismatch.valid -and $baseMismatch.status -eq 'BLOCKED') 'reject PR base branch mismatch against the independent API payload'
$badEvidence = Copy-Eco $evidence
$badEvidence.headBranch = 'unexpected-head'
$headBranchMismatch = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $headBranchMismatch.valid -and $headBranchMismatch.status -eq 'BLOCKED') 'reject PR head branch mismatch against the independent API payload'
$missingArtifact = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results','windows-runtime-capture')
Assert-Eco (-not $missingArtifact.valid -and $missingArtifact.status -eq 'BLOCKED') 'reject missing required artifacts'
$badEvidence = Copy-Eco $evidence
$badEvidence.artifacts[0].verifiedSha256 = 'e' * 64
$badDigest = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results')
Assert-Eco (-not $badDigest.valid) 'reject mismatched artifact SHA-256 evidence envelope'
$badEvidence = Copy-Eco $evidence
$badEvidence.testTotals = $null
$missingTotals = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingTotals.valid) 'reject missing test totals'
$badEvidence = Copy-Eco $evidence
$badEvidence.PSObject.Properties.Remove('independentReview')
$missingReview = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingReview.valid -and $missingReview.status -eq 'BLOCKED') 'reject absent independent review'
$badEvidence = Copy-Eco $evidence
$badEvidence.PSObject.Properties.Remove('ownerAcceptance')
$missingOwnerAcceptance = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco ($missingOwnerAcceptance.valid -and $missingOwnerAcceptance.status -eq 'OWNER_REVIEW') 'technical pass without owner acceptance remains OWNER_REVIEW'
$badEvidence = Copy-Eco $evidence
$badEvidence.ownerAcceptance.acceptedHeadSha = 'f' * 40
$wrongOwnerHead = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot
Assert-Eco ($wrongOwnerHead.valid -and $wrongOwnerHead.status -eq 'OWNER_REVIEW') 'owner acceptance attached to a different head cannot qualify the current head'
$ownerReview = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequireOwnerAcceptance $false
Assert-Eco ($ownerReview.valid -and $ownerReview.status -eq 'OWNER_REVIEW') 'technical evidence alone yields OWNER_REVIEW, never ACCEPTED'
$badEvidence = Copy-Eco $evidence
$badEvidence.workflowRunId = 0
$noRun = Test-EcosystemEvidenceObject -Evidence $badEvidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $null
Assert-Eco (-not $noRun.valid -and $noRun.status -eq 'NOT_RUN') 'classify missing workflow evidence as NOT_RUN'
$runningSnapshot = New-EcoWorkflowSnapshot -Status 'in_progress' -Conclusion ''
$running = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $runningSnapshot
Assert-Eco (-not $running.valid -and $running.status -eq 'IN_PROGRESS') 'classify independently captured in-progress workflow as IN_PROGRESS'
$unknownSnapshot = New-EcoWorkflowSnapshot -Status 'completed' -Conclusion 'unrecognized'
$inconclusive = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $unknownSnapshot
Assert-Eco (-not $inconclusive.valid -and $inconclusive.status -eq 'INCONCLUSIVE') 'classify unknown workflow conclusion as INCONCLUSIVE'
$badWorkflowHead = New-EcoWorkflowSnapshot -HeadSha ('e' * 40)
$staleWorkflow = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $badWorkflowHead
Assert-Eco (-not $staleWorkflow.valid -and $staleWorkflow.status -eq 'STALE') 'reject workflow run whose exact head differs from the PR API head'
$badReference = Copy-Eco $referenceSnapshot
$badReference.responseSha256 = 'e' * 64
$badRefs = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $badReference -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $badRefs.valid -and $badRefs.status -eq 'BLOCKED') 'recompute and reject a tampered raw PR API response digest'
$badReference = Copy-Eco $referenceSnapshot
$badReference.sourceUrl = 'https://api.github.com/repos/attacker/repo/pulls/228'
$badUrl = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $badReference -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $badUrl.valid -and $badUrl.status -eq 'BLOCKED') 'reject a PR API response snapshot whose source URL does not match resource identity'
$missingReference = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $null -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $missingReference.valid -and $missingReference.status -eq 'BLOCKED') 'missing independent PR API response snapshot never qualifies evidence'
$missingWorkflowSnapshot = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $null
Assert-Eco (-not $missingWorkflowSnapshot.valid -and $missingWorkflowSnapshot.status -eq 'INCONCLUSIVE') 'missing independent workflow API response remains INCONCLUSIVE'

$evidenceSchemaPath = Join-Path $root 'Schemas\DevAgent\EcosystemEvidenceBundle.v1.schema.json'
$evidenceSchema = Read-EcosystemJsonFile -Path $evidenceSchemaPath -MaximumBytes 1048576
$bundleEvidence = New-EcoEvidence -Number 230
$bundleReference = New-EcoReferenceSnapshot -Number 230
$bundleWorkflow = New-EcoWorkflowSnapshot
$bundle = [pscustomobject][ordered]@{
    schemaVersion='sharnou.devagent.evidence-bundle/1'
    evidenceRecords=@($bundleEvidence)
    referenceSnapshots=@($bundleReference)
    workflowSnapshots=@($bundleWorkflow)
}
$bundleValidation = Test-EcosystemJsonSchema -Instance $bundle -Schema $evidenceSchema
Assert-Eco $bundleValidation.valid 'versioned evidence bundle satisfies its closed JSON Schema'
$badBundle = Copy-Eco $bundle
$badBundle | Add-Member -NotePropertyName untrustedCommand -NotePropertyValue 'run arbitrary process'
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $badBundle -Schema $evidenceSchema).valid) 'reject unknown evidence bundle properties'
$bundlePath = $env:DGA_EVIDENCE_BUNDLE_PATH
if ([string]::IsNullOrWhiteSpace($bundlePath)) { $bundlePath = Join-Path $env:TEMP 'DGA-0.2-TestEvidenceBundle.json' }
$bundlePath = [System.IO.Path]::GetFullPath($bundlePath)
$bundleParent = [System.IO.Path]::GetDirectoryName($bundlePath)
if (-not (Test-Path -LiteralPath $bundleParent -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($bundleParent) }
[System.IO.File]::WriteAllText($bundlePath,(ConvertTo-EcosystemCanonicalJson $bundle),(New-Object System.Text.UTF8Encoding($false)))
$bundleRoundTrip = Read-EcosystemJsonFile -Path $bundlePath -MaximumBytes 4194304
Assert-Eco ($bundleRoundTrip.schemaVersion -eq 'sharnou.devagent.evidence-bundle/1' -and $bundleRoundTrip.referenceSnapshots.Count -eq 1 -and $bundleRoundTrip.workflowSnapshots.Count -eq 1) 'serialize and read the bounded evidence bundle with PR and workflow snapshots'

$moduleText = [System.IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\EcosystemCampaign.psm1'))
$entryText = [System.IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\Invoke-EcosystemCampaign.ps1'))
$forbidden = '(?i)\b(Start-Process|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|Start-Job|cmd\.exe|powershell\.exe|pwsh\.exe)\b'
Assert-Eco (-not [regex]::IsMatch($moduleText,$forbidden)) 'validator module contains no process, shell, job or network invocation'
Assert-Eco (-not [regex]::IsMatch($entryText,$forbidden)) 'entry point contains no process, shell, job or network invocation'
Assert-Eco ($entryText -match "executionState\s*=\s*'DISABLED'") 'entry point reports execution as disabled'
Assert-Eco ($entryText -match "sideEffects\s*=\s*\$\(if") 'entry point reports output-file side effects truthfully'

Write-Host ''
Write-Host ("DGA-0.2 tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed + $script:Failed))

$summary = [pscustomobject][ordered]@{
    schemaVersion = 'sharnou.devagent.ecosystem-test-summary/1'
    campaignId = 'sharnou.portfolio'
    testSuite = 'DGA-0.2'
    passed = $script:Passed
    failed = $script:Failed
    total = ($script:Passed + $script:Failed)
    result = $(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    failures = @($script:Failures.ToArray())
    runtime = 'POWERSHELL_CORE_7_7_1_REQUIRED'
}
$summaryPath = $env:DGA_TEST_SUMMARY_PATH
if ([string]::IsNullOrWhiteSpace($summaryPath)) { $summaryPath = Join-Path $env:TEMP 'DGA-0.2-TestSummary.json' }
$summaryPath = [System.IO.Path]::GetFullPath($summaryPath)
$summaryParent = [System.IO.Path]::GetDirectoryName($summaryPath)
if (-not (Test-Path -LiteralPath $summaryParent -PathType Container)) { [void][System.IO.Directory]::CreateDirectory($summaryParent) }
$summaryBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-EcosystemCanonicalJson $summary))
[System.IO.File]::WriteAllBytes($summaryPath,$summaryBytes)

if ($script:Failed -ne 0) { exit 1 }
exit 0
