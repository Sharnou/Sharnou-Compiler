[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ManifestPath,[Parameter(Mandatory=$true)][string]$SourceRegisterPath,[Parameter(Mandatory=$true)][string]$OutputPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IntelEDCRouteEvidence.psm1') -Force -ErrorAction Stop
$manifest=Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$register=Get-Content -LiteralPath $SourceRegisterPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$report=ConvertTo-IntelRouteEvidenceReconciliation -Manifest $manifest -SourceRegister $register -ExpectedHead 'd9e63fee5750f4cc25394a831423c03c0e634eb1' -ExpectedRunId '47105806491'
$json=$report|ConvertTo-Json -Depth 16
$dir=Split-Path -Parent $OutputPath
if(-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force|Out-Null}
[IO.File]::WriteAllText($OutputPath,($json+[Environment]::NewLine),(New-Object System.Text.UTF8Encoding($false)))
Write-Host 'Intel EDC route evidence reconciliation: PASS'
Write-Host ('Verified public HTML pages: '+$report.verified_public_html_page_count)
Write-Host ('Independent PDF byte matches: '+$report.pdf_byte_identity_match_count)
Write-Host ('Pending revision/errata adjudication: '+$report.route_byte_pin_overlay_count)
Write-Host 'Canonical source register changed: False'
Write-Host 'Overall Intel source set: PARTIAL (not promoted).'