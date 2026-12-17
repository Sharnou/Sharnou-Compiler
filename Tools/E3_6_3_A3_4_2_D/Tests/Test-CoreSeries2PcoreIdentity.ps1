[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\CoreSeries2PcoreIdentity.psm1') -Force -ErrorAction Stop
$path=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.2-D-Core-Series-2-P-Core-Identity.json'
if(-not(Test-Path -LiteralPath $path)){throw 'A3.4.2-D ledger is missing.'}
$j=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
$r=Test-CoreSeries2PcoreIdentityRecord -Ledger $j
Assert-True ($r.valid -and $r.status -eq 'DEFERRED_NO_PUBLIC_SPECIFICATION_UPDATE_ID_CONFIRMED') 'valid source-unknown record is accepted as DEFER'
Assert-True ($r.source_identity_established -eq $false -and $r.corpus_eligible -eq $false) 'deferred record is not a corpus source'
Assert-True ($r.canonical_source_register_modified -eq $false) 'canonical source register remains unchanged'
Assert-True ($j.source_scope.announcement_date -eq '2026-03-09') 'official product launch date is recorded'
Assert-True (-not [string]::IsNullOrWhiteSpace($j.source_scope.official_product_announcement)) 'official product announcement URL is present'
Assert-True (-not [string]::IsNullOrWhiteSpace($j.source_scope.official_product_family_page)) 'official product-family URL is present'
Assert-True ($j.source_scope.exact_specification_update_document_id -eq $null) 'unverified document ID remains null'
Assert-True ($j.source_scope.exact_official_specification_update_url -eq $null) 'unverified PDF URL remains null'
Assert-True ($j.source_scope.exact_revision -eq $null -and $j.source_scope.source_pdf_sha256 -eq $null) 'revision and PDF hash remain null'
Assert-True (@($j.exclusions|Where-Object{$_.id -eq '834774' -and $_.disposition -eq 'NOT_AN_ALIAS'}).Count -eq 1) 'Core Ultra Series 2 false alias is rejected'
Assert-True (@($j.exclusions|Where-Object{$_.id -eq '615781' -and $_.disposition -eq 'NOT_A_SPECIFICATION_UPDATE'}).Count -eq 1) 'performance-index false source is rejected'
Assert-True (@($j.closure_requirements).Count -eq 5) 'all objective closure criteria are present'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.source_scope.exact_specification_update_document_id='834774'
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: false alias ID is rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.source_scope.exact_official_specification_update_url='https://example.com/guessed.pdf'
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: guessed PDF URL is rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.source_scope.source_pdf_sha256='a'*64
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: fabricated hash is rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.status='PASS'
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: DEFER cannot be promoted to PASS'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.non_promotion.canonical_source_register_modified=$true
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: canonical source register mutation rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.exclusions=@($bad.exclusions|Where-Object{$_.id -ne '834774'})
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: Core Ultra false-alias exclusion removal rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json;$bad.non_promotion.owner_approval_required=$true
Assert-Rejects {Test-CoreSeries2PcoreIdentityRecord -Ledger $bad} 'mutation: owner acceptance gate introduction rejected'
if($script:passed -ne 19){throw ('Expected 19 assertions; actual '+$script:passed)}
Write-Host ('A3.4.2-D P-core identity guard tests: '+$script:passed+'/19 PASS')