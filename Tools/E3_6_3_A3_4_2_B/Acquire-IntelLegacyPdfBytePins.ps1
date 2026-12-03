[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$CandidateManifestPath,[Parameter(Mandatory=$true)][string]$OutputPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

# A3.4.6-B hard stop: automated Intel source acquisition is disabled for this public repository.
throw 'SOURCE_ACCESS_DISABLED: INTEL source acquisition is disabled. Source-use and distribution scope are not adjudicated; no HTTP request was made.'
Import-Module (Join-Path $PSScriptRoot 'IntelPdfBytePin.psm1') -Force -ErrorAction Stop
[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
$inputManifest=Get-Content -LiteralPath $CandidateManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
if($inputManifest.artifact -cne 'SHARNOU.H4.E3.6.3.A3_4_2_B_LEGACY_PDF_BYTE_PIN_CANDIDATES'){throw 'Candidate manifest identity mismatch.'}
if($inputManifest.candidates.Count -ne 5){throw 'Expected exactly five explicitly inventoried PDF candidates.'}
$ids=@($inputManifest.candidates|ForEach-Object{[string]$_.document_id})
if(@($ids|Select-Object -Unique).Count -ne 5){throw 'Candidate document IDs are not unique.'}
$results=New-Object 'System.Collections.Generic.List[object]'
foreach($candidate in $inputManifest.candidates){
    Write-Host ('Attempting byte pin for Intel document '+$candidate.document_id)
    $result=Invoke-IntelPdfDualPin -Candidate $candidate
    $results.Add($result)
    Write-Host ($candidate.document_id+': '+$result.status)
}
$pinned=@($results.ToArray()|Where-Object{$_.status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'})
$blocked=@($results.ToArray()|Where-Object{$_.status -ne 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'})
$output=[pscustomobject][ordered]@{
    schema='SHARNOU.INTEL_LEGACY_PDF_BYTE_PIN_EVIDENCE'
    schema_version='1.0.0'
    repository=[string]$inputManifest.repository
    branch=[string]$inputManifest.branch
    source_head_sha=[string]$env:GITHUB_SHA
    source_workflow_run_id=[string]$env:GITHUB_RUN_ID
    source_workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    candidate_manifest_path='Docs/H4.0-E.3.6.3-A3.4.2-B-Legacy-PDF-Byte-Pin-Candidates.json'
    candidate_manifest_git_blob_sha1=[string]$inputManifest.source_crosswalk.git_blob_sha1
    candidate_count=$results.Count
    byte_pinned_count=$pinned.Count
    blocked_count=$blocked.Count
    status=if($blocked.Count -eq 0){'ALL_CANDIDATE_BYTES_PINNED'}else{'PARTIAL'}
    first_transport='System.Net.HttpClient'
    independent_second_transport='System.Net.HttpWebRequest'
    raw_pdf_retained_or_uploaded=$false
    canonical_source_register_modified=$false
    source_use_permission_adjudicated=$false
    corpus_vectors_derived=$false
    corpus_frozen=$false
    decoder_implementation_started=$false
    acquisition_utc=[DateTime]::UtcNow.ToString('o')
    results=@($results.ToArray())
    note='Hashes are recorded only when both independent transports return identical valid PDF bytes. This output does not assert revision currency, rights, applicability or corpus eligibility.'
}
$validation=Test-IntelPdfEvidenceManifest -Manifest $output -ExpectedHead $env:GITHUB_SHA -ExpectedRunId $env:GITHUB_RUN_ID
Write-Host ('Evidence manifest contract: PASS; pinned='+$validation.byte_pinned_count+' blocked='+$validation.blocked_count)
$json=$output|ConvertTo-Json -Depth 16
$dir=Split-Path -Parent $OutputPath
if(-not [string]::IsNullOrWhiteSpace($dir) -and -not(Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force|Out-Null}
[IO.File]::WriteAllText($OutputPath,($json+[Environment]::NewLine),(New-Object System.Text.UTF8Encoding($false)))
Write-Host ('Legacy PDF evidence: '+$pinned.Count+'/'+$results.Count+' byte-pinned; '+$blocked.Count+' remain blocked.')
Write-Host 'No raw PDFs retained or uploaded; canonical register unchanged.'
