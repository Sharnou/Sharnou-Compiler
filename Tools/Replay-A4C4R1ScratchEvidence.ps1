[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$RepositoryRoot,
    [Parameter(Mandatory=$true)][string]$ArtifactRoot,
    [Parameter(Mandatory=$true)][string]$CandidateCommit,
    [Parameter(Mandatory=$true)][string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($RepositoryRoot)
$artifact = [IO.Path]::GetFullPath($ArtifactRoot)
$manifestPath = Join-Path $artifact 'artifact-manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'Downloaded artifact manifest is missing.' }
$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.schema -cne 'sharnou.a4c4-r1.1-source-and-evidence-manifest.v1') { throw 'Unexpected evidence manifest schema.' }
if ($manifest.candidate_commit -cne $CandidateCommit.ToLowerInvariant()) { throw 'Artifact candidate SHA differs from the workflow SHA.' }
$checkedOut = (& git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $checkedOut -cne $CandidateCommit.ToLowerInvariant()) { throw 'Replay checkout is not the exact workflow candidate commit.' }

$checked = 0
foreach ($record in @($manifest.files)) {
    $relativeArtifact = [string]$record.artifact_path
    $file = Join-Path $artifact ($relativeArtifact -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Artifact member missing: $relativeArtifact" }
    $item = Get-Item -LiteralPath $file
    if ([long]$item.Length -ne [long]$record.bytes) { throw "Artifact member size mismatch: $relativeArtifact" }
    $sha = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sha -cne [string]$record.sha256) { throw "Artifact member SHA-256 mismatch: $relativeArtifact" }
    if ($record.kind -ceq 'source') {
        $repoPath = [string]$record.repository_path
        $checkoutPath = Join-Path $root ($repoPath -replace '/', [IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $checkoutPath -PathType Leaf)) { throw "Exact-head source file missing from checkout: $repoPath" }
        $blob = (& git -C $root hash-object -- $repoPath).Trim().ToLowerInvariant()
        if ($LASTEXITCODE -ne 0 -or $blob -cne [string]$record.git_blob_sha1) { throw "Source Git blob mismatch: $repoPath" }
        $checkoutSha = (Get-FileHash -LiteralPath $checkoutPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($checkoutSha -cne $sha) { throw "Artifact source bytes differ from exact-head checkout: $repoPath" }
    } elseif ($record.kind -cne 'evidence') {
        throw "Unknown artifact file kind: $($record.kind)"
    }
    $checked++
}
$contractPath = Join-Path $artifact 'Source/Manifests/NativeScratchContract.v1.json'
$contract = Get-Content -LiteralPath $contractPath -Raw -Encoding UTF8 | ConvertFrom-Json
$windowProbe = @($contract.emitter_cases | Where-Object {$_.builtin -ceq 'WindowProbe'})
if ($windowProbe.Count -ne 1 -or [long]$windowProbe[0].scratch_byte_extent -ne 48) { throw 'Replayed artifact does not contain the corrected WindowProbe 48-byte scratch entry.' }
$ps51 = Get-Content -LiteralPath (Join-Path $artifact 'Evidence/ps51/test-report.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$ps7 = Get-Content -LiteralPath (Join-Path $artifact 'Evidence/ps7/test-report.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($ps51.candidate_commit -cne $CandidateCommit.ToLowerInvariant() -or $ps7.candidate_commit -cne $CandidateCommit.ToLowerInvariant()) { throw 'PowerShell test reports are not bound to the workflow SHA.' }
if ($ps51.negative_fixture_count -ne 6 -or $ps7.negative_fixture_count -ne 6) { throw 'Not all five negative fixtures were exercised by both PowerShell versions.' }

$report = [ordered]@{
    schema = 'sharnou.a4c4-r1.1-independent-artifact-replay.v1'
    disposition = 'PASS_ARTIFACT_SOURCE_AND_EVIDENCE_REPLAY_ONLY'
    candidate_commit = $CandidateCommit.ToLowerInvariant()
    checked_file_count = $checked
    source_file_count = [int]$manifest.source_file_count
    evidence_file_count = [int]$manifest.evidence_file_count
    window_probe_transitive_extent_bytes = 48
    powershell_51_negative_fixtures = [int]$ps51.negative_fixture_count
    powershell_7_negative_fixtures = [int]$ps7.negative_fixture_count
    no_frame_planner_qualification = $true
    no_stack_probe_qualification = $true
    parent_c4_accepted = $false
}
$outputDirectory = Split-Path -Parent ([IO.Path]::GetFullPath($OutputPath))
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) { New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null }
[IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputPath), (ConvertTo-Json -InputObject $report -Depth 30), [Text.UTF8Encoding]::new($false))
Write-Host "PASS_INDEPENDENT_A4_C4_R1_1_ARTIFACT_REPLAY files=$checked"
