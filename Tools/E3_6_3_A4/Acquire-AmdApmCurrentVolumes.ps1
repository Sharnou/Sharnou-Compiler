[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$CandidateManifestPath,[Parameter(Mandatory=$true)][string]$OutputPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# A3.4.6-B hard stop: AMD APM notice prohibits reverse engineering/disassembly; no verified permission is present.
throw 'SOURCE_ACCESS_DISABLED: AMD source acquisition and AMD APM-derived reverse engineering are excluded. No HTTP request was made.'
Import-Module (Join-Path $PSScriptRoot 'AmdApmBytePin.psm1') -Force -ErrorAction Stop
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$inputManifest=Get-Content -LiteralPath $CandidateManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$refreshCheck=Test-AmdApmRefreshManifest -Manifest $inputManifest
Write-Host ('A4 source manifest contract: PASS; volumes='+$refreshCheck.volume_count+' acquisition candidates='+$refreshCheck.acquisition_candidate_count)
$results=New-Object 'System.Collections.Generic.List[object]'
foreach($candidate in $inputManifest.acquisition_batch){
    Write-Host ('AMD APM Vol'+$candidate.volume+' publication '+$candidate.publication+' revision '+$candidate.revision)
    $results.Add((Invoke-AmdApmDualPin -Candidate $candidate))
}
$pinned=@($results.ToArray()|Where-Object{$_.status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'})
$blocked=@($results.ToArray()|Where-Object{$_.status -ne 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'})
$output=[pscustomobject][ordered]@{
    schema='SHARNOU.AMD_APM_PER_VOLUME_BYTE_PIN_EVIDENCE'
    schema_version='1.0.0'
    repository=[string]$inputManifest.repository
    branch=[string]$inputManifest.branch
    source_head_sha=[string]$env:GITHUB_SHA
    source_workflow_run_id=[string]$env:GITHUB_RUN_ID
    source_workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_candidate_manifest_git_blob_sha1=[string]$inputManifest.source_manifest_git_blob_sha1
    candidate_count=$results.Count
    byte_pinned_count=$pinned.Count
    blocked_count=$blocked.Count
    status=if($blocked.Count -eq 0){'ALL_CANDIDATE_BYTES_PINNED'}else{'PARTIAL'}
    first_transport='System.Net.HttpClient'
    second_transport='System.Net.HttpWebRequest'
    raw_pdf_retained_or_uploaded=$false
    canonical_source_register_modified=$false
    corpus_use_allowed=$false
    corpus_frozen=$false
    decoder_implementation_started=$false
    acquisition_utc=[DateTime]::UtcNow.ToString('o')
    results=@($results.ToArray())
    note='Exact byte identity only. Front-matter use terms, revision histories, errata and corpus eligibility remain separate gates.'
}
$validation=Test-AmdApmEvidenceManifest -Manifest $output -ExpectedHead $env:GITHUB_SHA -ExpectedRunId $env:GITHUB_RUN_ID
Write-Host ('AMD evidence manifest contract: PASS; pinned='+$validation.byte_pinned_count+' blocked='+$validation.blocked_count+' status='+$validation.status)
$dir=Split-Path -Parent $OutputPath
if(-not [string]::IsNullOrWhiteSpace($dir) -and -not(Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force|Out-Null}
$json=$output|ConvertTo-Json -Depth 16
[IO.File]::WriteAllText($OutputPath,($json+[Environment]::NewLine),(New-Object System.Text.UTF8Encoding($false)))
Write-Host ('AMD APM acquisition: '+$pinned.Count+'/2 byte-pinned; '+$blocked.Count+'/2 blocked.')
Write-Host 'No raw PDF bytes retained or uploaded; canonical source register unchanged; corpus use remains disabled.'
