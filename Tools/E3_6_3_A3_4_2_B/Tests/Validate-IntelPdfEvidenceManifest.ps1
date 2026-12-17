[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ManifestPath,[Parameter(Mandatory=$true)][string]$ExpectedHead,[Parameter(Mandatory=$true)][string]$ExpectedRunId)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\IntelPdfBytePin.psm1') -Force -ErrorAction Stop
if(-not(Test-Path -LiteralPath $ManifestPath)){throw 'Acquisition evidence manifest is missing.'}
$m=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$r=Test-IntelPdfEvidenceManifest -Manifest $m -ExpectedHead $ExpectedHead -ExpectedRunId $ExpectedRunId
Write-Host ('PASS: exact-head evidence manifest; candidates='+$r.candidate_count+' pinned='+$r.byte_pinned_count+' blocked='+$r.blocked_count+' status='+$r.status)
foreach($row in $m.results){Write-Host ($row.document_id+': '+$row.status+'; first HTTP '+$row.first_status_code+'; second HTTP '+$row.second_status_code)}