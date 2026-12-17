[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string] $ManifestPath,
    [Parameter(Mandatory=$true)][string] $OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IntelSourcePin.psm1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $PSScriptRoot 'IndependentIntelDigest.psm1') -Force -ErrorAction Stop

$head = (& git rev-parse --verify HEAD 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)) { throw 'Cannot resolve checked-out Git HEAD.' }
$head = $head.Trim()
$manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($manifest.status -notin @('PASS','PARTIAL')) { throw "Unknown source-manifest status: $($manifest.status)" }
if ($manifest.manifest_ledger_complete -ne $true) { throw 'Source manifest is not a complete per-document ledger.' }
if ($manifest.repository -ne 'Sharnou/Sharnou-Compiler') { throw 'Manifest repository mismatch.' }
if ($manifest.head_sha -ne $head) { throw "Manifest HEAD mismatch: $($manifest.head_sha) != $head" }
$expectedDocuments = @(Get-IntelSdmDocuments)
$expectedIds = @($expectedDocuments | ForEach-Object { [string]$_.document_id } | Sort-Object)
$actualIds = @($manifest.documents | ForEach-Object { [string]$_.document_id } | Sort-Object)
if (@($manifest.documents).Count -ne $expectedDocuments.Count -or ($actualIds -join ',') -ne ($expectedIds -join ',')) {
    throw 'Manifest document IDs/count do not match the committed source inventory exactly.'
}
$summary = Get-IntelManifestSummary -Entries @($manifest.documents) -ExpectedDocumentCount $expectedDocuments.Count
if ($summary.status -ne $manifest.status) { throw 'Manifest status does not match per-document status rows.' }

$results = New-Object 'System.Collections.Generic.List[object]'
foreach ($document in $manifest.documents) {
    if ($document.status -eq 'BLOCKED') {
        $results.Add([pscustomobject][ordered]@{
            document_id = [string]$document.document_id
            volume = [string]$document.volume
            status = 'BLOCKED_REMAINS_UNPINNED'
            byte_length = $null
            sha256 = $null
            acquisition_attempt_count = @($document.attempts).Count
            source_blocker = $document.blocker
        })
        continue
    }
    Write-Host ("Independent byte re-fetch and digest comparison: {0}" -f $document.document_id)
    $result = Get-IndependentIntelDocumentIdentity -Document $document -TimeoutMilliseconds 300000
    $results.Add($result)
    Write-Host ("INDEPENDENT PASS: {0}; bytes={1}; sha256={2}" -f $result.document_id, $result.byte_length, $result.sha256)
}
$pinnedCount = @($manifest.documents | Where-Object { $_.status -eq 'BYTE_PINNED' }).Count
$verifiedCount = @($results | Where-Object { $_.status -eq 'PASS' }).Count
if ($verifiedCount -ne $pinnedCount) { throw "Independent verification mismatch: $verifiedCount verified vs $pinnedCount acquired." }
$verificationStatus = if ($summary.blocked_count -eq 0) { 'PASS' } else { 'PARTIAL' }
$verification = [pscustomobject][ordered]@{
    schema = 'SHARNOU.INTEL_SDM_INDEPENDENT_BYTE_VERIFICATION'
    schema_version = '1.1.0'
    status = $verificationStatus
    manifest_ledger_complete = $true
    repository = 'Sharnou/Sharnou-Compiler'
    head_sha = $head
    source_manifest_run_id = [string]$manifest.workflow_run_id
    source_manifest_attempt = [string]$manifest.workflow_run_attempt
    first_acquisition_transport = 'System.Net.HttpClient'
    independent_verification_transport = 'System.Net.HttpWebRequest'
    source_set_summary = $summary
    pinned_document_count = $pinnedCount
    independently_verified_document_count = $verifiedCount
    blocked_document_count = $summary.blocked_count
    independent_results = @($results.ToArray() | Sort-Object -Property document_id)
    raw_pdf_policy = 'Every BYTE_PINNED document was re-fetched into memory using HttpWebRequest and matched exact byte length and SHA-256; blocked documents retain null hash/length and are not represented as verified. No raw PDF was written to disk or uploaded.'
    verified_utc = [DateTime]::UtcNow.ToString('o')
}
$json = $verification | ConvertTo-Json -Depth 12
$encoding = New-Object System.Text.UTF8Encoding($false)
$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
[IO.File]::WriteAllText($OutputPath, ($json + [Environment]::NewLine), $encoding)
Write-Host ("INDEPENDENT EVIDENCE CAPTURE COMPLETE: verified {0}/{1} acquired documents; source set {2}; blocked {3} remain outside PASS." -f $verifiedCount, $pinnedCount, $verificationStatus, $summary.blocked_count)
