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
        base=[pscustomobject][ordered]@{ ref=$BaseBranch; sha=$BaseSha; repo=[pscustomobject][ordered]@{ full_name=$Repository } }
        head=[pscustomobject][ordered]@{ ref=$HeadBranch; sha=$HeadSha; repo=[pscustomobject][ordered]@{ full_name=$Repository } }
    }
    $body = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.github-api-snapshot/1'
        snapshotKind='pull_request'; repository=$Repository; number=$Number
        source='GITHUB_PULL_REQUEST_API_SNAPSHOT'; httpMethod='GET'; responseStatus=200; capturedAtUtc='2026-12-12T12:00:00Z'
        sourceUrl="https://api.github.com/repos/$Repository/pulls/$Number"
        responseBody=$body; responseSha256=(Get-TestSha256 $body)
    }
}
function New-EcoWorkflowSnapshot {
    param([string]$Repository='Sharnou/Sharnou-Compiler',[long]$RunId=987654321,[string]$HeadSha=('b' * 40),[string]$Status='completed',[string]$Conclusion='success',[string]$HeadBranch='devagent/fixture')
    $payload = [pscustomobject][ordered]@{
        id=$RunId; status=$Status; conclusion=$Conclusion; head_sha=$HeadSha; head_branch=$HeadBranch
        repository=[pscustomobject][ordered]@{ full_name=$Repository }
        head_repository=[pscustomobject][ordered]@{ full_name=$Repository }
    }
    $body = ConvertTo-Json -InputObject $payload -Depth 20 -Compress
    return [pscustomobject][ordered]@{
        schemaVersion='sharnou.devagent.github-api-snapshot/1'
        snapshotKind='workflow_run'; repository=$Repository; number=$RunId
        source='GITHUB_ACTIONS_RUN_API_SNAPSHOT'; httpMethod='GET'; responseStatus=200; capturedAtUtc='2026-12-12T12:00:00Z'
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
$baselineRoot = $env:DGA_BASELINE_ROOT
if ([string]::IsNullOrWhiteSpace($baselineRoot)) { $baselineRoot = $root }
$baselineHeadSha = (& git -C $baselineRoot rev-parse HEAD).Trim()
$baselineHeadExit = $LASTEXITCODE
$expectedBaselineHeadSha = [string]$env:DGA_BASELINE_COMMIT_SHA
Assert-Eco ($baselineHeadExit -eq 0 -and $baselineHeadSha -ceq $expectedBaselineHeadSha) 'DGA-0.1R baseline checkout is pinned to its exact immutable commit'
$baselineIndexPath = Join-Path $baselineRoot 'Docs\ECOSYSTEM-BASELINE-2026-12.json'
$baselineIndex = Read-EcosystemJsonFile -Path $baselineIndexPath -MaximumBytes 1048576
$integrityArtifacts = $baselineIndex['integrity']['artifacts']
$integrityEntries = @($integrityArtifacts.Keys | ForEach-Object { [string]$_ })
foreach ($relativePathValue in $integrityEntries) {
    $relativePath = [string]$relativePathValue
    $fullPath = Join-Path $baselineRoot ($relativePath.Replace('/',[System.IO.Path]::DirectorySeparatorChar))
    $expected = $integrityArtifacts[$relativePath]
    $exists = Test-Path -LiteralPath $fullPath -PathType Leaf
    Assert-Eco $exists ("DGA-0.1R artifact exists: " + $relativePath)
    if ($exists) {
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        $sha256 = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $gitBlobSha = Get-EcosystemGitBlobSha1 -Bytes $bytes
        Assert-Eco ($bytes.Length -eq [int]$expected.utf8_byte_length) ("DGA-0.1R artifact byte length: " + $relativePath + " actual=" + $bytes.Length + " expected=" + $expected.utf8_byte_length)
        Assert-Eco ($sha256 -ceq [string]$expected.sha256) ("DGA-0.1R artifact SHA-256: " + $relativePath + " actual=" + $sha256 + " expected=" + $expected.sha256)
        Assert-Eco ($gitBlobSha -ceq [string]$expected.git_blob_sha) ("DGA-0.1R artifact Git blob SHA-1: " + $relativePath + " actual=" + $gitBlobSha + " expected=" + $expected.git_blob_sha)
    }
}
$remoteInventory = Read-EcosystemJsonFile -Path (Join-Path $baselineRoot 'Docs\ECOSYSTEM-REMOTE-INVENTORY-2026-12.json') -MaximumBytes 4194304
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
Assert-Eco (@($dga02RecordRows | Where-Object { $_.kind -eq 'issue' -and $_.repository -ceq 'Sharnou/Sharnou-Compiler' -and $_.number -eq 237 }).Count -eq 1) 'DGA-0.2 tracks its separate bootstrap independent-review gate #237'
$dga06Node = @($campaign.milestones | Where-Object { $_.id -ceq 'DGA-0.6' })[0]
$dga07Node = @($campaign.milestones | Where-Object { $_.id -ceq 'DGA-0.7' })[0]
$dga09Node = @($campaign.milestones | Where-Object { $_.id -ceq 'DGA-0.9' })[0]
Assert-Eco (@($dga06Node.records | Where-Object { $_.kind -eq 'issue' -and $_.repository -ceq 'Sharnou/Sharnou-Compiler' -and $_.number -eq 234 }).Count -eq 1) 'DGA-0.6 maps to its retained typed patch/rollback issue #234'
Assert-Eco (($dga06Node.dependsOn -join ',') -ceq 'DGA-0.2,DGA-0.3') 'DGA-0.6 preserves the required DGA-0.2/DGA-0.3 dependency order'
Assert-Eco (@($dga07Node.records | Where-Object { $_.kind -eq 'issue' -and $_.repository -ceq 'Sharnou/Sharnou-Compiler' -and $_.number -eq 235 }).Count -eq 1) 'DGA-0.7 maps to its retained broker security issue #235'
Assert-Eco (@($dga07Node.records | Where-Object { $_.kind -eq 'pull_request' -and $_.number -in @(18,24) }).Count -eq 2 -and ($dga07Node.dependsOn -join ',') -ceq 'DGA-0.3,DGA-0.6') 'DGA-0.7 preserves the existing broker candidates and dependency order'
Assert-Eco (@($dga09Node.records | Where-Object { $_.kind -eq 'issue' -and $_.repository -ceq 'Sharnou/Sharnou-Compiler' -and $_.number -eq 236 }).Count -eq 1) 'DGA-0.9 maps to its retained scheduler issue #236'
Assert-Eco (($dga09Node.dependsOn -join ',') -ceq 'DGA-0.6,DGA-0.7,DGA-0.8,DGA-0.8R') 'DGA-0.9 waits for patching, broker, specialist planning and independent reviewer predecessors'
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
$sourceOwnerRecords = @($gfx.sourceManifestSnapshot.milestones | Where-Object {
    if ($_ -is [System.Collections.IDictionary]) {
        @($_.Keys | Where-Object { [string]$_ -ceq 'requiredOwnerDecisions' }).Count -gt 0
    } else {
        $null -ne $_.PSObject.Properties['requiredOwnerDecisions']
    }
}).Count
Assert-Eco ($sourceWindows -gt 0) 'GFX exact-Windows evidence gates are preserved'
Assert-Eco ($sourceGpu -gt 0) 'GFX physical-GPU evidence gates are preserved'
Assert-Eco ($sourcePathRecords -eq 11) 'allowed-path constraints exist for all eleven GFX milestones'
Assert-Eco ($sourceOwnerRecords -eq 11) 'owner-decision gate fields exist for all eleven GFX milestones'

# Compare the embedded GFX adapter with the immutable PR #43 source files,
# checked out by exact commit in the Windows workflow (not a mutable branch).
$gfxSourceRoot = $env:DGA_GFX_SOURCE_ROOT
$gfxSourceReady = -not [string]::IsNullOrWhiteSpace($gfxSourceRoot) -and (Test-Path -LiteralPath $gfxSourceRoot -PathType Container)
Assert-Eco $gfxSourceReady 'exact PR #43 source checkout is present for independent adapter comparison'
if ($gfxSourceReady) {
    $gfxHeadSha = (& git -C $gfxSourceRoot rev-parse HEAD).Trim()
    $gfxHeadExit = $LASTEXITCODE
    Assert-Eco ($gfxHeadExit -eq 0 -and $gfxHeadSha -ceq $gfx.sourceHeadSha) 'GFX source checkout is pinned to the exact PR #43 commit'
    $gfxSourceManifestPath = Join-Path $gfxSourceRoot 'Projects\DevAgent\GfxCampaign.v1.json'
    $gfxSourceSchemaPath = Join-Path $gfxSourceRoot 'Schemas\DevAgent\GfxCampaign.v1.schema.json'
    $gfxSourceManifest = Read-EcosystemJsonFile -Path $gfxSourceManifestPath -MaximumBytes 1048576
    $gfxSourceSchema = Read-EcosystemJsonFile -Path $gfxSourceSchemaPath -MaximumBytes 1048576
    $gfxSourceManifestBlob = (& git -C $gfxSourceRoot rev-parse 'HEAD:Projects/DevAgent/GfxCampaign.v1.json').Trim()
    $gfxSourceManifestGitExit = $LASTEXITCODE
    $gfxSourceSchemaBlob = (& git -C $gfxSourceRoot rev-parse 'HEAD:Schemas/DevAgent/GfxCampaign.v1.schema.json').Trim()
    $gfxSourceSchemaGitExit = $LASTEXITCODE
    Assert-Eco ($gfxSourceManifestGitExit -eq 0 -and $gfxSourceManifestBlob -ceq $gfx.sourceGitBlobSha) 'independent GFX manifest checkout resolves to its exact pinned Git blob'
    Assert-Eco ($gfxSourceSchemaGitExit -eq 0 -and $gfxSourceSchemaBlob -ceq $gfx.sourceSchemaGitBlobSha) 'independent GFX schema checkout resolves to its exact pinned Git blob'
    Assert-Eco ((ConvertTo-EcosystemCanonicalJson $gfxSourceManifest) -ceq (ConvertTo-EcosystemCanonicalJson $gfx.sourceManifestSnapshot)) 'embedded GFX source manifest matches the independently checked-out pinned source exactly'
    Assert-Eco ((ConvertTo-EcosystemCanonicalJson $gfxSourceSchema) -ceq (ConvertTo-EcosystemCanonicalJson $gfx.sourceSchemaSnapshot)) 'embedded GFX source schema matches the independently checked-out pinned source exactly'
}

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
# Parse JSON objects into case-sensitive dictionaries so keys that differ only by
# case are retained exactly instead of being collapsed by PSCustomObject.
$caseKeyJson = '{"id":"lower","ID":"upper"}'
$caseKeyBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($caseKeyJson)
$caseKeyObject = ConvertFrom-EcosystemJsonBytes -Bytes $caseKeyBytes -Label 'case-sensitive property fixture'
$caseKeySchema = ConvertFrom-Json -InputObject '{"type":"object","required":["id","ID"],"properties":{"id":{"const":"lower"},"ID":{"const":"upper"}},"additionalProperties":false}' -AsHashtable -DateKind String -ErrorAction Stop
$caseKeyValidation = Test-EcosystemJsonSchema -Instance $caseKeyObject -Schema $caseKeySchema
Assert-Eco ($caseKeyObject.Count -eq 2 -and $caseKeyObject['id'] -ceq 'lower' -and $caseKeyObject['ID'] -ceq 'upper') 'JSON byte parser preserves property names that differ only by case'
Assert-Eco $caseKeyValidation.valid 'JSON Schema validates both case-distinct object properties independently'
$caseKeyCanonical = ConvertTo-EcosystemCanonicalJson $caseKeyObject
$caseKeyDocument = [System.Text.Json.JsonDocument]::Parse($caseKeyCanonical)
try {
    $caseKeyNames = @($caseKeyDocument.RootElement.EnumerateObject() | ForEach-Object { $_.Name })
    Assert-Eco (($caseKeyNames.Count -eq 2) -and ($caseKeyNames -contains 'id') -and ($caseKeyNames -contains 'ID')) 'canonical JSON preserves both case-distinct object properties'
} finally { $caseKeyDocument.Dispose() }

$uniqueItemsSchema = ConvertFrom-Json -InputObject '{"type":"array","uniqueItems":true,"items":{"type":"string"}}' -DateKind String -ErrorAction Stop
$caseDistinctUniqueItems = Test-EcosystemJsonSchema -Instance @('A','a') -Schema $uniqueItemsSchema
Assert-Eco $caseDistinctUniqueItems.valid 'JSON Schema uniqueItems uses case-sensitive JSON string equality'
$duplicateUniqueItems = Test-EcosystemJsonSchema -Instance @('A','A') -Schema $uniqueItemsSchema
Assert-Eco (-not $duplicateUniqueItems.valid) 'JSON Schema uniqueItems still rejects byte-equivalent duplicate strings'
$caseSensitiveSchema = ConvertFrom-Json -InputObject '{"type":"object","required":["id"],"properties":{"id":{"type":"string"}},"additionalProperties":false}' -DateKind String -ErrorAction Stop
$caseSensitiveInstance = [pscustomobject]@{}
$caseSensitiveInstance | Add-Member -NotePropertyName 'ID' -NotePropertyValue 'wrong-case'
Assert-Eco (-not (Test-EcosystemJsonSchema -Instance $caseSensitiveInstance -Schema $caseSensitiveSchema).valid) 'JSON Schema property names are case-sensitive'
$caseSensitiveObject = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
$caseSensitiveObject.Add('id','lower')
$caseSensitiveObject.Add('ID','upper')
$caseSensitiveJson = ConvertTo-EcosystemCanonicalJson $caseSensitiveObject
$caseSensitiveDocument = [System.Text.Json.JsonDocument]::Parse($caseSensitiveJson)
try {
    $serializedNames = @($caseSensitiveDocument.RootElement.EnumerateObject() | ForEach-Object { $_.Name })
    Assert-Eco (($serializedNames.Count -eq 2) -and ($serializedNames -contains 'id') -and ($serializedNames -contains 'ID')) 'canonical serializer preserves distinct case-sensitive JSON property names'
} finally { $caseSensitiveDocument.Dispose() }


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
$caseDistinctNodes = @(
    [pscustomobject]@{ id='Node'; dependsOn=@() },
    [pscustomobject]@{ id='node'; dependsOn=@() }
)
$caseDistinctDag = Get-EcosystemTopologicalOrder -Nodes $caseDistinctNodes
Assert-Eco ($caseDistinctDag.valid -and $caseDistinctDag.nodeCount -eq 2 -and ($caseDistinctDag.topologicalOrder -join ',') -ceq 'Node,node') 'DAG milestone identity uses case-sensitive ordinal string equality'
$caseDistinctDependencyNodes = @(
    [pscustomobject]@{ id='Root'; dependsOn=@() },
    [pscustomobject]@{ id='root'; dependsOn=@() },
    [pscustomobject]@{ id='Child'; dependsOn=@('Root','root') }
)
$caseDistinctDependencyDag = Get-EcosystemTopologicalOrder -Nodes $caseDistinctDependencyNodes
Assert-Eco ($caseDistinctDependencyDag.valid -and ($caseDistinctDependencyDag.topologicalOrder -join ',') -ceq 'Root,root,Child') 'DAG dependency edges preserve case-sensitive source IDs'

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
$caseMismatchSchema = [ordered]@{ TYPE='string' }
$caseMismatchResult = Test-EcosystemJsonSchema -Instance 'value' -Schema $caseMismatchSchema
Assert-Eco (-not $caseMismatchResult.valid -and (@($caseMismatchResult.errors | Where-Object { $_ -like "*unsupported JSON Schema keyword 'TYPE'*" }).Count -eq 1)) 'reject case-mismatched schema keywords instead of treating them as supported'
$exactTypeSchema = [ordered]@{ type='string' }
Assert-Eco (Test-EcosystemJsonSchema -Instance 'value' -Schema $exactTypeSchema).valid 'accept exact-case supported JSON Schema keywords'

$malformedCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes('{')) } catch { $malformedCaught = $true }
Assert-Eco $malformedCaught 'reject malformed JSON'
$duplicatePropertyCaught = $false
try {
    $duplicateJson = '{"id":"first","id":"second"}'
    $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($duplicateJson)) -Label 'duplicate property fixture'
} catch { $duplicatePropertyCaught = $_.Exception.Message -like '*Duplicate JSON property*' }
Assert-Eco $duplicatePropertyCaught 'reject exact duplicate JSON property names before map materialization'
$escapedDuplicatePropertyCaught = $false
try {
    $escapedDuplicateJson = '{"key":1,"\u006bey":2}'
    $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($escapedDuplicateJson)) -Label 'escaped duplicate property fixture'
} catch { $escapedDuplicatePropertyCaught = $_.Exception.Message -like '*Duplicate JSON property*' }
Assert-Eco $escapedDuplicatePropertyCaught 'reject duplicate decoded property names when one key uses a Unicode escape'
$caseDistinctJson = '{"A":1,"a":2}'
$caseDistinctParsed = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($caseDistinctJson)) -Label 'case-distinct property fixture'
Assert-Eco ($caseDistinctParsed.Count -eq 2 -and $caseDistinctParsed['A'] -eq 1 -and $caseDistinctParsed['a'] -eq 2) 'preserve case-distinct JSON member names under ordinal comparison'
$nestedDuplicatePropertyCaught = $false
try {
    $nestedDuplicateJson = '{"outer":{"value":1,"value":2}}'
    $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($nestedDuplicateJson)) -Label 'nested duplicate property fixture'
} catch { $nestedDuplicatePropertyCaught = $_.Exception.Message -like '*Duplicate JSON property*' }
Assert-Eco $nestedDuplicatePropertyCaught 'reject duplicate property names at nested object depth'
$commentJsonCaught = $false
try {
    $commentJson = '{"value":1/* comments are not RFC JSON */}'
    $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($commentJson)) -Label 'comment fixture'
} catch { $commentJsonCaught = $true }
Assert-Eco $commentJsonCaught 'reject non-standard JSON comments'
$trailingCommaCaught = $false
try {
    $trailingCommaJson = '{"value":1,}'
    $null = ConvertFrom-EcosystemJsonBytes -Bytes ([System.Text.Encoding]::UTF8.GetBytes($trailingCommaJson)) -Label 'trailing comma fixture'
} catch { $trailingCommaCaught = $true }
Assert-Eco $trailingCommaCaught 'reject non-standard JSON trailing commas'
$utf8Caught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xC3,0x28)) } catch { $utf8Caught = $true }
Assert-Eco $utf8Caught 'reject malformed UTF-8 instead of replacing invalid bytes'
$bomCaught = $false
try { $null = ConvertFrom-EcosystemJsonBytes -Bytes ([byte[]](0xEF,0xBB,0xBF,0x7B,0x7D)) } catch { $bomCaught = $true }
Assert-Eco $bomCaught 'reject UTF-8 BOM input'

try {
    $plan = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation
} catch {
    Write-Host "PLANNER_EXCEPTION: $($_.Exception.ToString())"
    Write-Host "PLANNER_STACK: $($_.ScriptStackTrace)"
    throw
}
$planItems = @($plan.milestones)
Write-Host ("PLANNER_DEBUG_IDS: " + (($planItems | ForEach-Object { [string]$_.id }) -join '|'))
$dgaBaseline = @($planItems | Where-Object { $_.id -ceq 'DGA-0.1R' }) | Select-Object -First 1
$dga02 = @($planItems | Where-Object { $_.id -ceq 'DGA-0.2' }) | Select-Object -First 1
Assert-Eco ($null -ne $dgaBaseline -and $dgaBaseline.state -eq 'NOT_RUN') 'do not infer predecessor acceptance from its manifest declaration or open PR'
Assert-Eco ($null -ne $dga02 -and $dga02.state -eq 'DEFERRED') 'defer DGA-0.2 acceptance while DGA-0.1R lacks exact-head acceptance evidence'
Assert-Eco ($plan.acceptedMilestones.Count -eq 0) 'no milestone is reported ACCEPTED without evidence'
Assert-Eco ($plan.executionState -eq 'DISABLED') 'campaign planner cannot activate process execution'
Assert-Eco ($plan.milestones.Count -eq 34) 'readiness planner emits a state for all 34 DGA and workload nodes'
Assert-Eco ($plan.dgaMilestones.Count -eq 11 -and $plan.workloadMilestones.Count -eq 23) 'planner separates eleven DGA states from twenty-three workload states'
$paRoot = @($plan.workloadMilestones | Where-Object { $_.id -eq 'PA-0.1' })[0]
$paNext = @($plan.workloadMilestones | Where-Object { $_.id -eq 'PA-0.2' })[0]
$gfxRoot = @($plan.workloadMilestones | Where-Object { $_.id -eq 'GFX-0.1' })[0]
$gfxNext = @($plan.workloadMilestones | Where-Object { $_.id -eq 'GFX-0.2' })[0]
Assert-Eco ($paRoot.state -eq 'READY' -and $paNext.state -eq 'DEFERRED') 'Pixel Art readiness follows its separate six-node dependency chain'
Assert-Eco ($gfxRoot.state -eq 'NOT_RUN' -and $gfxNext.state -eq 'DEFERRED') 'GFX candidate readiness is tracked without weakening its specialized predecessor gates'


$evidence = New-EcoEvidence
$referenceSnapshot = New-EcoReferenceSnapshot
$workflowSnapshot = New-EcoWorkflowSnapshot
$good = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results')
Assert-Eco ($good.valid -and $good.status -eq 'OWNER_REVIEW' -and $good.qualificationBoundary -eq 'REVIEW_AND_OWNER_API_PROVENANCE_PENDING') 'validate technical PR/workflow evidence but retain OWNER_REVIEW until review and owner API provenance are verified'
$wrongExpectedHead = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $workflowSnapshot -RequiredArtifacts @('ecosystem-test-results') -ExpectedHeadSha ('c' * 40)
Assert-Eco ($wrongExpectedHead.status -eq 'STALE') 'reject current PR API head when it differs from a workload-pinned candidate head'
$wrongWorkflowHeadRepository = Copy-Eco $workflowSnapshot
$wrongWorkflowPayload = ConvertFrom-Json -InputObject $wrongWorkflowHeadRepository.responseBody -DateKind String -ErrorAction Stop
$wrongWorkflowPayload.head_repository.full_name = 'Attacker/Fork'
$wrongWorkflowHeadRepository.responseBody = ConvertTo-EcosystemCanonicalJson $wrongWorkflowPayload
$wrongWorkflowHeadRepository.responseSha256 = Get-TestSha256 $wrongWorkflowHeadRepository.responseBody
$wrongForkWorkflow = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $wrongWorkflowHeadRepository
Assert-Eco (-not $wrongForkWorkflow.valid -and $wrongForkWorkflow.status -eq 'BLOCKED') 'reject Actions evidence associated with a different PR head repository'

$multiCandidateCampaign = [pscustomobject]@{
    campaignId='dga-multi-pr-test'
    milestones=@([pscustomobject]@{
        id='DGA-MULTI'; title='Multi-PR evidence completeness'; status='CANDIDATE_OPEN_REVIEW_PENDING'; dependsOn=@()
        records=@(
            [pscustomobject]@{ kind='pull_request'; repository='Sharnou/Sharnou-Compiler'; number=228 },
            [pscustomobject]@{ kind='pull_request'; repository='Sharnou/Sharnou-Compiler'; number=229 }
        )
    })
    workloadAdapters=@()
}
$multiCandidateValidation = [pscustomobject]@{ valid=$true; topologicalOrder=@('DGA-MULTI') }
$multiCandidatePlan = Get-EcosystemCampaignPlan -Campaign $multiCandidateCampaign -Validation $multiCandidateValidation -EvidenceRecords @($evidence) -ReferenceSnapshots @($referenceSnapshot) -WorkflowSnapshots @($workflowSnapshot)
Assert-Eco ($multiCandidatePlan.milestones[0].state -eq 'NOT_RUN') 'require evidence for every candidate PR instead of selecting only the first evidenced PR'

$blockedCandidateEvidence = Copy-Eco $evidence
$blockedCandidateEvidence.baseBranch = 'attacker/branch'
$multiCandidateBlockedPlan = Get-EcosystemCampaignPlan -Campaign $multiCandidateCampaign -Validation $multiCandidateValidation -EvidenceRecords @($blockedCandidateEvidence) -ReferenceSnapshots @($referenceSnapshot) -WorkflowSnapshots @($workflowSnapshot)
Assert-Eco ($multiCandidateBlockedPlan.milestones[0].state -eq 'BLOCKED') 'do not hide a known blocked candidate behind another missing candidate PR record'

$incompleteSequenceCampaign = [pscustomobject]@{
    campaignId='dga-incomplete-sequence-test'
    milestones=@([pscustomobject]@{
        id='DGA-SEQUENCE'; title='Incomplete candidate sequence'; status='CANDIDATE_SEQUENCE_INCOMPLETE'; dependsOn=@()
        records=@([pscustomobject]@{ kind='pull_request'; repository='Sharnou/Sharnou-Compiler'; number=228 })
    })
    workloadAdapters=@()
}
$incompleteSequenceValidation = [pscustomobject]@{ valid=$true; topologicalOrder=@('DGA-SEQUENCE') }
$incompleteSequencePlan = Get-EcosystemCampaignPlan -Campaign $incompleteSequenceCampaign -Validation $incompleteSequenceValidation -EvidenceRecords @($evidence) -ReferenceSnapshots @($referenceSnapshot) -WorkflowSnapshots @($workflowSnapshot)
Assert-Eco ($incompleteSequencePlan.milestones[0].state -eq 'INCONCLUSIVE') 'do not qualify any component of a declared incomplete candidate sequence as the whole milestone'

$refSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $referenceSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco ($refSnapshotResult.valid -and $refSnapshotResult.responseSha256 -eq $referenceSnapshot.responseSha256) 'independently recompute the raw GitHub PR API response SHA-256'
$duplicateApiSnapshot = Copy-Eco $referenceSnapshot
$duplicateApiSnapshot.responseBody = '{"number":228,"number":228}'
$duplicateApiSnapshot.responseSha256 = Get-TestSha256 $duplicateApiSnapshot.responseBody
$duplicateApiCheck = Get-EcoVerifiedApiSnapshot -Snapshot $duplicateApiSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco (-not $duplicateApiCheck.valid -and (@($duplicateApiCheck.errors | Where-Object { $_ -like '*Duplicate JSON property*' }).Count -gt 0)) 'reject duplicate properties in raw GitHub API response snapshots'
$writeMethodSnapshot = Copy-Eco $referenceSnapshot
$writeMethodSnapshot.httpMethod = 'POST'
$writeMethod = Get-EcoVerifiedApiSnapshot -Snapshot $writeMethodSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco (-not $writeMethod.valid -and (@($writeMethod.errors | Where-Object { $_ -like '*HTTP method must be GET*' }).Count -gt 0)) 'reject non-GET methods in read-only evidence snapshots'
$notFoundSnapshot = Copy-Eco $referenceSnapshot
$notFoundSnapshot.responseStatus = 404
$notFound = Get-EcoVerifiedApiSnapshot -Snapshot $notFoundSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -SnapshotKind 'pull_request'
Assert-Eco (-not $notFound.valid -and (@($notFound.errors | Where-Object { $_ -like '*status must be 200*' }).Count -gt 0)) 'reject unsuccessful HTTP responses as qualifying API evidence'

$workflowSnapshotResult = Get-EcoVerifiedApiSnapshot -Snapshot $workflowSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 987654321 -SnapshotKind 'workflow_run'
Assert-Eco ($workflowSnapshotResult.valid -and $workflowSnapshotResult.payload.head_sha -eq ('b' * 40)) 'independently parse and verify the Actions workflow-run API response'
$largeWorkflowSnapshot = New-EcoWorkflowSnapshot -RunId 3000000000
$largeWorkflowCheck = Get-EcoVerifiedApiSnapshot -Snapshot $largeWorkflowSnapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 3000000000 -SnapshotKind 'workflow_run'
Assert-Eco ($largeWorkflowCheck.valid -and [long]$largeWorkflowCheck.payload.id -eq 3000000000) 'support 64-bit GitHub Actions workflow-run identifiers'

$oversizedUtf8Snapshot = New-EcoWorkflowSnapshot
$oversizedUtf8Snapshot.responseBody = '"' + ('é' * 524300) + '"'
$oversizedUtf8Snapshot.responseSha256 = Get-TestSha256 $oversizedUtf8Snapshot.responseBody
$oversizedUtf8 = Get-EcoVerifiedApiSnapshot -Snapshot $oversizedUtf8Snapshot -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 987654321 -SnapshotKind 'workflow_run'
Assert-Eco (-not $oversizedUtf8.valid -and (@($oversizedUtf8.errors | Where-Object { $_ -like '*one-megabyte UTF-8 byte bound*' }).Count -gt 0)) 'enforce API snapshot size limits on UTF-8 bytes, not character count'

$badReferenceIdentity = Copy-Eco $referenceSnapshot
$badPrPayload = ConvertFrom-Json -InputObject $badReferenceIdentity.responseBody -DateKind String -ErrorAction Stop
$badPrPayload.base.repo.full_name = 'Attacker/Other-Repository'
$badReferenceIdentity.responseBody = ConvertTo-EcosystemCanonicalJson $badPrPayload
$badReferenceIdentity.responseSha256 = Get-TestSha256 $badReferenceIdentity.responseBody
$badRepositorySnapshot = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $badReferenceIdentity -WorkflowSnapshot $workflowSnapshot
Assert-Eco (-not $badRepositorySnapshot.valid -and $badRepositorySnapshot.status -eq 'BLOCKED') 'reject PR API payload whose base repository identity differs from the expected repository'
$badWorkflowIdentity = Copy-Eco $workflowSnapshot
$badWorkflowPayload = ConvertFrom-Json -InputObject $badWorkflowIdentity.responseBody -DateKind String -ErrorAction Stop
$badWorkflowPayload.repository.full_name = 'Attacker/Other-Repository'
$badWorkflowIdentity.responseBody = ConvertTo-EcosystemCanonicalJson $badWorkflowPayload
$badWorkflowIdentity.responseSha256 = Get-TestSha256 $badWorkflowIdentity.responseBody
$badWorkflowRepository = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $badWorkflowIdentity
Assert-Eco (-not $badWorkflowRepository.valid -and $badWorkflowRepository.status -eq 'BLOCKED') 'reject workflow API payload whose repository identity differs from the expected repository'
$wrongWorkflowBranch = New-EcoWorkflowSnapshot -HeadBranch 'devagent/attacker'
$branchMismatch = Test-EcosystemEvidenceObject -Evidence $evidence -ExpectedRepository 'Sharnou/Sharnou-Compiler' -ExpectedNumber 228 -ReferenceSnapshot $referenceSnapshot -WorkflowSnapshot $wrongWorkflowBranch
Assert-Eco (-not $branchMismatch.valid -and $branchMismatch.status -eq 'BLOCKED') 'reject workflow evidence bound to a different PR source branch'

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
$duplicateEvidenceRejected = $false
try {
    $null = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation -EvidenceRecords @($evidence,$evidence) -ReferenceSnapshots @($referenceSnapshot) -WorkflowSnapshots @($workflowSnapshot)
} catch { $duplicateEvidenceRejected = $_.Exception.Message -like '*Duplicate evidence record*' }
Assert-Eco $duplicateEvidenceRejected 'reject duplicate evidence records for the same repository and PR'

$duplicateReferenceRejected = $false
try {
    $null = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation -EvidenceRecords @() -ReferenceSnapshots @($referenceSnapshot,(Copy-Eco $referenceSnapshot)) -WorkflowSnapshots @()
} catch { $duplicateReferenceRejected = $_.Exception.Message -like '*Duplicate PR reference snapshot*' }
Assert-Eco $duplicateReferenceRejected 'reject competing PR reference snapshots for the same repository and PR'

$duplicateWorkflowRejected = $false
try {
    $null = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $validation -EvidenceRecords @() -ReferenceSnapshots @() -WorkflowSnapshots @($workflowSnapshot,(Copy-Eco $workflowSnapshot))
} catch { $duplicateWorkflowRejected = $_.Exception.Message -like '*Duplicate workflow snapshot*' }
Assert-Eco $duplicateWorkflowRejected 'reject competing workflow snapshots for the same repository and run ID'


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

$candidateHeadSha = [string]$env:DGA_EXPECTED_CANDIDATE_SHA
if (-not [string]::IsNullOrWhiteSpace($candidateHeadSha) -and $candidateHeadSha -cnotmatch '^[0-9a-f]{40}    schemaVersion = 'sharnou.devagent.ecosystem-test-summary/1'
    campaignId = 'sharnou.portfolio'
    testSuite = 'DGA-0.2'
    candidateHeadSha = $candidateHeadSha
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
) {
    throw "Expected candidate head SHA must be a 40-character lowercase hexadecimal commit ID: $candidateHeadSha"
}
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
