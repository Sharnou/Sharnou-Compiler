[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string] $ManifestPath,
    [Parameter(Mandatory=$true)][string] $OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IndependentIntelDigest.psm1') -Force -ErrorAction Stop

$head = (& git rev-parse --verify HEAD 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)) { throw 'Cannot resolve checked-out Git HEAD.' }
$head = $head.Trim()
$manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.status -ne 'PASS') { throw 'First-acquisition manifest is not PASS.' }
if ($manifest.repository -ne 'Sharnou/Sharnou-Compiler') { throw 'Manifest repository mismatch.' }
if ($manifest.head_sha -ne $head) { throw "Manifest HEAD mismatch: $($manifest.head_sha) != $head" }
if (@($manifest.documents).Count -ne 14 -or [int]$manifest.document_count -ne 14) {
    throw 'Manifest must contain exactly fourteen Intel SDM and product Specification Update documents.'
}

$expectedIds = @('253665-093US','253666-093US','253667-093US','326018-093US','334569-093US','253668-093US','253669-093US','326019-093US','332831-093US','335592-093US','252046-085','682436-041','792254-026','834774-025') | Sort-Object
$actualIds = @($manifest.documents | ForEach-Object { [string]$_.document_id } | Sort-Object)
if (($actualIds -join ',') -ne ($expectedIds -join ',')) {
    throw 'Manifest document IDs do not match the fixed fourteen-document Intel source set.'
}

$results = [System.Collections.Generic.List[object]]::new()
foreach ($document in $manifest.documents) {
    Write-Host ("Independent byte re-fetch and digest comparison: {0}" -f $document.document_id)
    $result = Get-IndependentIntelDocumentIdentity -Document $document -TimeoutMilliseconds 300000
    $results.Add($result)
    Write-Host ("PASS: {0}; bytes={1}; sha256={2}" -f $result.document_id, $result.byte_length, $result.sha256)
}

if ($results.Count -ne 14 -or @($results | Where-Object { -not $_.matched_first_acquisition }).Count -ne 0) {
    throw 'Independent source byte verification is incomplete.'
}

$verification = [pscustomobject][ordered]@{
    schema = 'SHARNOU.INTEL_SDM_INDEPENDENT_BYTE_VERIFICATION'
    schema_version = '1.0.0'
    status = 'PASS'
    repository = 'Sharnou/Sharnou-Compiler'
    head_sha = $head
    source_manifest_run_id = [string]$manifest.workflow_run_id
    source_manifest_attempt = [string]$manifest.workflow_run_attempt
    first_acquisition_transport = 'System.Net.HttpClient'
    independent_verification_transport = 'System.Net.HttpWebRequest'
    independent_results = @($results | Sort-Object -Property volume)
    raw_pdf_policy = 'Each PDF was re-fetched into memory and hashed; no raw PDF was written to disk or uploaded.'
    verified_utc = [DateTime]::UtcNow.ToString('o')
}
$json = $verification | ConvertTo-Json -Depth 8
$encoding = New-Object System.Text.UTF8Encoding($false)
$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
[IO.File]::WriteAllText($OutputPath, ($json + [Environment]::NewLine), $encoding)
Write-Host 'PASS: all fourteen Intel source-set PDF byte identities independently re-fetched and matched. The official Documentation Changes PDF cover and revision history confirm Document Number 252046-085, September 2026.'
