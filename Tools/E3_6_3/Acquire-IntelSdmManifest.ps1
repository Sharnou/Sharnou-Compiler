[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)]
    [string] $OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IntelSourcePin.psm1') -Force -ErrorAction Stop

$head = (& git rev-parse --verify HEAD 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)) {
    throw 'Cannot resolve the exact checked-out Git HEAD.'
}
$head = $head.Trim()
$expectedHead = [string]$env:GITHUB_SHA
if (-not [string]::IsNullOrWhiteSpace($expectedHead) -and
    -not [string]::Equals($head, $expectedHead, [StringComparison]::OrdinalIgnoreCase)) {
    throw "GITHUB_SHA does not match checked-out HEAD: $expectedHead != $head"
}

$documents = @(Get-IntelSdmDocuments)
if ($documents.Count -ne 14) { throw "Expected fourteen Intel SDM/manual and product Specification Update documents; found $($documents.Count)." }

$entries = [System.Collections.Generic.List[object]]::new()
foreach ($document in $documents) {
    $completed = $false
    $lastFailure = $null
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            Write-Host ("Acquiring {0} ({1}) - attempt {2}/3" -f $document.volume, $document.document_id, $attempt)
            $entry = Get-IntelSdmManifestEntry -Document $document -MinimumBytes 131072
            $entries.Add($entry)
            Write-Host ("PASS: {0} {1}; bytes={2}; sha256={3}" -f $entry.volume, $entry.document_id, $entry.byte_length, $entry.sha256)
            $completed = $true
            break
        } catch {
            $lastFailure = $_
            Write-Warning ("Attempt {0} failed for {1}: {2}" -f $attempt, $document.document_id, $_.Exception.Message)
            if ($attempt -lt 3) { Start-Sleep -Seconds 3 }
        }
    }
    if (-not $completed) { throw "BLOCKED: failed to retrieve and validate $($document.document_id) after three attempts: $lastFailure" }
}
if ($entries.Count -ne 14) { throw "Manifest is incomplete: expected 14 documents, found $($entries.Count)." }

$manifest = [pscustomobject][ordered]@{
    schema = 'SHARNOU.INTEL_SDM_SOURCE_IDENTITY_MANIFEST'
    schema_version = '1.0.0'
    status = 'PASS'
    repository = 'Sharnou/Sharnou-Compiler'
    branch = [string]$env:GITHUB_REF_NAME
    head_sha = $head
    workflow_run_id = [string]$env:GITHUB_RUN_ID
    workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
    retrieved_utc = [DateTime]::UtcNow.ToString('o')
    download_policy = 'Raw PDFs are held in memory only; no PDF bytes are written to the workspace or uploaded.'
    document_count = $entries.Count
    documents = @($entries | Sort-Object -Property volume)
}

$json = $manifest | ConvertTo-Json -Depth 8
$encoding = New-Object System.Text.UTF8Encoding($false)
$directory = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
[IO.File]::WriteAllText($OutputPath, ($json + [Environment]::NewLine), $encoding)
Write-Host ("PASS: wrote metadata-only source manifest with {0} exact PDF byte identities." -f $entries.Count)
