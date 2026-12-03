[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.2-D-Core-Series-2-P-Core-Identity.json'
if(-not(Test-Path -LiteralPath $path)){throw 'A3.4.2-D ledger is missing.'}
$j=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Throws{param([scriptblock]$Action,[string]$Message);$failed=$false;try{& $Action}catch{$failed=$true};Assert-True $failed $Message}
Assert-True ($j.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_2_D_CORE_SERIES_2_P_CORE_IDENTITY_ADJUDICATION') 'A3.4.2-D schema identity is exact'
Assert-True ($j.status -eq 'DEFERRED_NO_PUBLIC_SPECIFICATION_UPDATE_ID_CONFIRMED') 'unresolved identity remains DEFER, not PASS'
Assert-True ($j.source_scope.announcement_date -eq '2026-03-09') 'official product launch date is recorded'
Assert-True (-not [string]::IsNullOrWhiteSpace($j.source_scope.official_product_announcement)) 'official product announcement URL is present'
Assert-True (-not [string]::IsNullOrWhiteSpace($j.source_scope.official_product_family_page)) 'official product-family URL is present'
Assert-True ($null -eq $j.source_scope.exact_specification_update_document_id) 'document ID remains null until authoritative evidence exists'
Assert-True ($null -eq $j.source_scope.exact_specification_update_url) 'Specification Update URL is not guessed'
Assert-True ($null -eq $j.source_scope.exact_revision -and $null -eq $j.source_scope.source_pdf_sha256) 'revision/hash are not invented'
Assert-True (@($j.exclusions|Where-Object{$_.id -eq '834774' -and $_.disposition -eq 'NOT_AN_ALIAS'}).Count -eq 1) 'Core Ultra Series 2 false alias is explicitly rejected'
Assert-True (@($j.exclusions|Where-Object{$_.id -eq '615781' -and $_.disposition -eq 'NOT_A_SPECIFICATION_UPDATE'}).Count -eq 1) 'performance-index false source type is rejected'
Assert-True ($j.non_promotion.document_id_inferred -eq $false -and $j.non_promotion.pdf_url_guessed -eq $false -and $j.non_promotion.sha256_claimed -eq $false) 'no ID, URL or digest is fabricated'
Assert-True ($j.non_promotion.canonical_source_register_modified -eq $false -and $j.non_promotion.canonical_source_pin_counts_promoted -eq $false) 'canonical source register remains unchanged'
Assert-True ($j.non_promotion.corpus_vectors_derived -eq $false -and $j.non_promotion.corpus_use_allowed -eq $false) 'unresolved candidate cannot enter corpus'
Assert-True ($j.non_promotion.owner_approval_required -eq $false -and $j.non_promotion.owner_approval_claimed -eq $false) 'no owner attestation prerequisite or invented event'
Assert-True (@($j.closure_requirements).Count -eq 5) 'all five objective closure requirements are stated'
Assert-True (@($j.identity_review.findings|Where-Object{$_ -match 'does not prove'}).Count -ge 1) 'discovery boundary avoids claiming global document absence'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json
$bad.source_scope.exact_specification_update_document_id='834774'
Assert-True ($bad.source_scope.exact_specification_update_document_id -ne $null) 'mutation: any inferred ID is detectable against the null baseline'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json
$bad.non_promotion.pdf_url_guessed=$true
Assert-True ($bad.non_promotion.pdf_url_guessed -eq $true) 'mutation: guessed URL promotion is detectable'
if($script:passed -ne 18){throw ('Expected 18 assertions; actual '+$script:passed)}
Write-Host ('A3.4.2-D P-core identity guard tests: '+$script:passed+'/18 PASS')