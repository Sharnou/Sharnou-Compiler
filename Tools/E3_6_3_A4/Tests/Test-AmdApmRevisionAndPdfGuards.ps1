[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\AmdApmBytePin.psm1') -Force -ErrorAction Stop
$manifestPath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A4-AMD-APM-Revision-Refresh.json'
$m=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
function New-PdfBytes([int]$Size=5000){
 $bytes=New-Object byte[] $Size
 $h=[Text.Encoding]::ASCII.GetBytes('%PDF-1.7');[Array]::Copy($h,0,$bytes,0,$h.Length)
 $e=[Text.Encoding]::ASCII.GetBytes(([char]10+'%%EOF'+[char]10));[Array]::Copy($e,0,$bytes,$bytes.Length-$e.Length,$e.Length)
 return ,$bytes
}
Assert-True (Test-AmdOfficialUrl 'https://docs.amd.com/api/khub/documents/test/content') 'official AMD Docs HTTPS accepted'
Assert-True (-not(Test-AmdOfficialUrl 'http://docs.amd.com/api/file.pdf')) 'plain HTTP rejected'
Assert-True (-not(Test-AmdOfficialUrl 'https://example.com/fake.pdf')) 'unrelated host rejected'
Assert-True (-not(Test-AmdOfficialUrl 'https://user@docs.amd.com/file.pdf')) 'URL user-info rejected'
Assert-True (-not(Test-AmdOfficialUrl 'https://docs.amd.com:444/file.pdf')) 'nonstandard HTTPS port rejected'
Assert-True (-not(Test-AmdOfficialUrl 'https://docs.amd.com.evil.test/file.pdf')) 'lookalike host rejected'
$pdf=New-PdfBytes
Assert-True ((Test-AmdPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $pdf).valid) 'PDF framing and media type accepted'
Assert-True ((Test-AmdPdfPayload -StatusCode 200 -ContentType 'application/octet-stream' -Bytes $pdf).valid) 'octet-stream accepted only with valid PDF framing'
Assert-True (-not((Test-AmdPdfPayload -StatusCode 403 -ContentType 'application/pdf' -Bytes $pdf).valid)) 'HTTP 403 rejected'
Assert-True (-not((Test-AmdPdfPayload -StatusCode 200 -ContentType 'text/html' -Bytes $pdf).valid)) 'HTML response rejected'
$bad=New-Object byte[] 5000
Assert-True (-not((Test-AmdPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $bad).valid)) 'missing PDF header rejected'
$noEof=New-Object byte[] 5000
[Array]::Copy([Text.Encoding]::ASCII.GetBytes('%PDF-1.7'),0,$noEof,0,8)
Assert-True (-not((Test-AmdPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $noEof).valid)) 'missing PDF EOF marker rejected'
$small=New-PdfBytes 300
Assert-True (-not((Test-AmdPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $small).valid)) 'undersized PDF rejected'
Assert-True ((Get-AmdSha256 -Bytes $pdf) -match '^[0-9a-f]{64}$') 'SHA-256 is lowercase 64-hex'
Assert-True ((Get-AmdSha256 -Bytes $pdf) -ceq (Get-AmdSha256 -Bytes ([byte[]]$pdf.Clone()))) 'SHA-256 is deterministic'
Assert-True ($m.artifact -eq 'SHARNOU.H4.E3.6.3.A4_AMD_APM_REVISION_REFRESH_AND_SOURCE_ACQUISITION') 'A4 ledger identity exact'
Assert-True ($m.volumes.Count -eq 5) 'all five AMD APM volumes are accounted for'
Assert-True ($m.acquisition_batch.Count -eq 2) 'only two official-page-confirmed candidates enter batch'
Assert-True ($m.volumes[1].current_revision -eq '3.46' -and $m.volumes[1].official_document_id -eq '24593pub') 'Vol2 Rev3.46 official metadata is recorded'
Assert-True ($m.volumes[2].current_revision -eq '3.39' -and $m.volumes[2].official_document_id -eq '24594pub') 'Vol3 Rev3.39 official metadata is recorded'
Assert-True ($m.volumes[0].candidate_revision -eq '3.25' -and $m.volumes[0].status -eq 'OFFICIAL_REVISION_3_24_LOCATED_CANDIDATE_3_25_UNVERIFIED') 'Vol1 Rev3.25 remains secondary-only beside official 3.24 page'
Assert-True ($m.volumes[3].candidate_revision -eq '3.27' -and $m.volumes[3].status -eq 'OFFICIAL_REVISION_3_26_LOCATED_CANDIDATE_3_27_UNVERIFIED') 'Vol4 Rev3.27 remains secondary-only beside official 3.26 page'
Assert-True ($m.volumes[4].source_use_permission -eq 'BLOCKED_NDA_TERMS_REVIEW') 'Vol5 NDA source-use gate is explicit'
Assert-True ($m.policy.raw_pdf_retention_or_upload -eq $false -and $m.policy.corpus_use_allowed -eq $false) 'raw PDF retention and corpus use disabled'
Assert-True (@($m.acquisition_batch|Where-Object{-not(Test-AmdOfficialUrl $_.pdf_url)}).Count -eq 0) 'both acquisition endpoints use official AMD HTTPS'
Assert-True ($m.prior_baseline.combined_sha256 -eq 'NOT_OBTAINED') 'combined-manual digest is not fabricated'
Assert-True ($m.consolidated_publication_discovery.publication_number -eq '40332') 'AMD consolidated APM document identity is recorded'
Assert-True ($m.consolidated_publication_discovery.revision -eq '4.09' -and $m.consolidated_publication_discovery.publication_date -eq 'March 2026') 'official combined manual revision/date are recorded'
Assert-True ($m.consolidated_publication_discovery.document_classification -eq 'AMD_PUBLIC_USE_MARKING_PRESENT') 'AMD Public Use marking is captured without claiming licence clearance'
Assert-True ($m.consolidated_publication_discovery.extracted_per_volume_identity_observation.revision -eq '3.24' -and $m.consolidated_publication_discovery.extracted_per_volume_identity_observation.publication -eq '24592') 'consolidated front matter identifies Vol1 24592 Rev3.24'
Assert-True ($m.volumes[0].last_official_revision_located -eq '3.24' -and $m.volumes[0].status -eq 'OFFICIAL_REVISION_3_24_LOCATED_CANDIDATE_3_25_UNVERIFIED') 'Vol1 secondary 3.25 candidate remains unverified against official 3.24 page'
Assert-True ($m.volumes[3].last_official_revision_located -eq '3.26' -and $m.volumes[3].status -eq 'OFFICIAL_REVISION_3_26_LOCATED_CANDIDATE_3_27_UNVERIFIED') 'Vol4 secondary 3.27 candidate remains unverified against official 3.26 page'
Assert-True ($m.consolidated_publication_discovery.terms_observed.reverse_engineering_or_disassembly_prohibited_notice -eq $true) 'AMD reverse-engineering/disassembly notice is preserved as a source-use flag'
Assert-True ($m.consolidated_publication_discovery.terms_observed.no_ip_license_granted -eq $true -and $m.consolidated_publication_discovery.terms_observed.unauthorized_copy_alter_distribution_transmission_performance_display_or_other_use_prohibited -eq $true) 'AMD no-IP-license and restricted-use notices are captured'
Assert-True ($m.consolidated_publication_discovery.terms_observed.source_use_permission -eq 'NOT_ADJUDICATED' -and $m.policy.corpus_use_allowed -eq $false) 'AMD consolidated public-use marking does not silently authorize corpus use'
$valid=Test-AmdApmRefreshManifest -Manifest $m
Assert-True ($valid.valid -and $valid.volume_count -eq 5 -and $valid.acquisition_candidate_count -eq 2) 'A4 source manifest validator accepts the bounded acquisition scope'
$bad=$m|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.volumes[4].source_use_permission='PUBLIC'
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: Vol5 NDA gate cannot be silently promoted'
$bad=$m|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.acquisition_batch += $bad.volumes[4]
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: NDA Vol5 cannot enter public acquisition batch'
$bad=$m|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.volumes[0].status='OFFICIAL_PAGE_CONFIRMED'
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: secondary Vol1 candidate cannot be promoted to official'
$bad=$m|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.acquisition_batch[0].pdf_url='https://example.com/fake.pdf'
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: non-AMD document endpoint rejected'
$bad=$m|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.consolidated_publication_discovery.terms_observed.source_use_permission='CLEARED_FOR_PROJECT_USE'
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: AMD 40332 terms cannot be silently promoted to project use'
$bad=$m|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.volumes[0].last_official_revision_located='3.25'
Assert-Rejects {Test-AmdApmRefreshManifest -Manifest $bad} 'mutation: unverified Vol1 secondary revision cannot replace official 3.24 identity'
if($script:passed -ne 42){throw ('Expected 42 assertions; actual '+$script:passed)}
Write-Host ('A4 AMD APM source/revision/PDF tests: '+$script:passed+'/42 PASS')