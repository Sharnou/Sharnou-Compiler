[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ManifestPath,[Parameter(Mandatory=$true)][string]$ExpectedHead,[Parameter(Mandatory=$true)][string]$ExpectedRunId)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\AmdApmBytePin.psm1') -Force -ErrorAction Stop
if(-not(Test-Path -LiteralPath $ManifestPath)){throw 'AMD evidence manifest missing.'}
$m=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$r=Test-AmdApmEvidenceManifest -Manifest $m -ExpectedHead $ExpectedHead -ExpectedRunId $ExpectedRunId
Write-Host ('PASS: AMD exact-head evidence; candidates='+$r.candidate_count+' pinned='+$r.byte_pinned_count+' blocked='+$r.blocked_count+' status='+$r.status)
foreach($row in $m.results){Write-Host ('Vol'+$row.volume+' publication '+$row.publication+': '+$row.status+'; HTTP '+$row.first_status_code+'/'+$row.second_status_code)}
