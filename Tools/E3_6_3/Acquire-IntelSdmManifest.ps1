[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string] $OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IntelSourcePin.psm1') -Force -ErrorAction Stop

$head = (& git rev-parse --verify HEAD 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)) { throw 'Cannot resolve the exact checked-out Git HEAD.' }
$head = $head.Trim()
$expectedHead = [string]$env:GITHUB_SHA
if (-not [string]::IsNullOrWhiteSpace($expectedHead) -and
    -not [string]::Equals($head, $expectedHead, [StringComparison]::OrdinalIgnoreCase)) {
    throw "GITHUB_SHA does not match checked-out HEAD: $expectedHead != $head"
}

$documents = @(Get-IntelSdmDocuments)
if ($documents.Count -ne 46) { throw "Expected 46 Intel source documents; found $($documents.Count)." }
$entries = New-Object 'System.Collections.Generic.List[object]'
foreach ($document in $documents) {
    Write-Host ("Acquiring source candidates: {0} ({1})" -f $document.volume, $document.document_id)
    $entry = Get-IntelSdmManifestEntry -Document $document -MinimumBytes 4096
    $entries.Add($entry)
    if ($entry.status -eq 'BYTE_PINNED') {
        Write-Host ("BYTE_PINNED: {0}; bytes={1}; sha256={2}; url={3}" -f $entry.document_id, $entry.byte_length, $entry.sha256, $entry.final_url)
    } else {
        Write-Warning ("BLOCKED: {0}; candidate URLs tried={1}" -f $entry.document_id, @($entry.attempts).Count)
    }
}
$summary = Get-IntelManifestSummary -Entries @($entries.ToArray()) -ExpectedDocumentCount 46
$manifest = [pscustomobject][ordered]@{
    schema = 'SHARNOU.INTEL_SDM_SOURCE_IDENTITY_MANIFEST'
    schema_version = '1.1.0'
    status = $summary.status
    manifest_ledger_complete = $true
    repository = 'Sharnou/Sharnou-Compiler'
    branch = [string]$env:GITHUB_REF_NAME
    head_sha = $head
    workflow_run_id = [string]$env:GITHUB_RUN_ID
    workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
    retrieved_utc = [DateTime]::UtcNow.ToString('o')
    source_set_summary = $summary
    download_policy = 'Raw PDFs are held in memory only; no PDF bytes are written to the workspace or uploaded. Every required candidate has a manifest row; inaccessible documents remain BLOCKED with their HTTP/retrieval attempts and null hashes.'
    document_count = $entries.Count
    documents = @($entries.ToArray() | Sort-Object -Property volume)
}
$json = $manifest | ConvertTo-Json -Depth 12
$encoding = New-Object System.Text.UTF8Encoding($false)
$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
[IO.File]::WriteAllText($OutputPath, ($json + [Environment]::NewLine), $encoding)
Write-Host ("EVIDENCE CAPTURE COMPLETE: {0} pinned; {1} blocked; source-set status {2}." -f $summary.pinned_count, $summary.blocked_count, $summary.status)
