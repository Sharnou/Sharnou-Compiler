[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$RepositoryRoot,
    [Parameter(Mandatory=$true)][string]$CandidateCommit
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($RepositoryRoot)
$head = (& git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0) { throw 'git rev-parse HEAD failed.' }
if ($head -cne $CandidateCommit.ToLowerInvariant()) { throw "Candidate commit mismatch: expected=$CandidateCommit actual=$head" }

$packageRoot = Join-Path $root 'artifacts/a4c4-r1.1'
if (Test-Path -LiteralPath $packageRoot) { Remove-Item -LiteralPath $packageRoot -Recurse -Force }
$sourceRoot = Join-Path $packageRoot 'Source'
$evidenceRoot = Join-Path $packageRoot 'Evidence'
New-Item -ItemType Directory -Path $sourceRoot -Force | Out-Null
New-Item -ItemType Directory -Path $evidenceRoot -Force | Out-Null

$sourcePaths = @(
    'Stage0/SharnouCompiler.ps1',
    'Tools/SharnouWin64Abi.psm1',
    'Tools/SharnouNativeTypeIdentity.psm1',
    'Tools/SharnouNativeBufferLayout.psm1',
    'Tools/SharnouNativeBufferObjectModel.psm1',
    'Docs/A4-C4.3-R1.1-NativeScratchAudit.md',
    'Manifests/NativeScratchContract.v1.json',
    'Schemas/Native/NativeScratchContract.v1.schema.json',
    'Tools/Verify-A4C4R1ScratchContract.ps1',
    'Tools/Test-A4C4R1ScratchContract.ps1',
    'Tools/Package-A4C4R1ScratchEvidence.ps1',
    'Tools/Replay-A4C4R1ScratchEvidence.ps1',
    '.github/workflows/a4-c4-r1-scratch-contract.yml'
)
$evidencePaths = @(
    'artifacts/ps51/verifier-report.json',
    'artifacts/ps51/test-report.json',
    'artifacts/ps51/test.log',
    'artifacts/ps7/verifier-report.json',
    'artifacts/ps7/test-report.json',
    'artifacts/ps7/test.log'
)
$records = [System.Collections.Generic.List[object]]::new()
foreach ($relative in $sourcePaths) {
    $source = Join-Path $root ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Evidence source input missing: $relative" }
    $target = Join-Path $sourceRoot ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination $target -Force
    $gitBlob = (& git -C $root hash-object -- $relative).Trim().ToLowerInvariant()
    if ($LASTEXITCODE -ne 0) { throw "git hash-object failed for $relative" }
    $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
    $records.Add([pscustomobject]@{
        kind = 'source'
        repository_path = $relative
        artifact_path = ('Source/' + $relative)
        git_blob_sha1 = $gitBlob
        sha256 = $hash
        bytes = (Get-Item -LiteralPath $target).Length
    })
}
foreach ($relative in $evidencePaths) {
    $source = Join-Path $root ($relative -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Evidence output missing: $relative" }
    $section = Split-Path -Leaf (Split-Path -Parent $relative)
    $name = Split-Path -Leaf $relative
    $target = Join-Path $evidenceRoot (Join-Path $section $name)
    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
    Copy-Item -LiteralPath $source -Destination $target -Force
    $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
    $records.Add([pscustomobject]@{
        kind = 'evidence'
        repository_path = $relative
        artifact_path = ('Evidence/' + $section + '/' + $name)
        git_blob_sha1 = $null
        sha256 = $hash
        bytes = (Get-Item -LiteralPath $target).Length
    })
}
$manifest = [ordered]@{
    schema = 'sharnou.a4c4-r1.1-source-and-evidence-manifest.v1'
    candidate_commit = $head
    audited_source_commit = '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'
    audited_stage0_git_blob = 'f481752b79b37406369a868fa2be23422661d2b8'
    source_file_count = $sourcePaths.Count
    evidence_file_count = $evidencePaths.Count
    files = @($records.ToArray())
}
$manifestPath = Join-Path $packageRoot 'artifact-manifest.json'
[IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject $manifest -Depth 40), [Text.UTF8Encoding]::new($false))
Write-Host "PACKAGED_A4_C4_R1_1 source=$($sourcePaths.Count) evidence=$($evidencePaths.Count) candidate=$head"
