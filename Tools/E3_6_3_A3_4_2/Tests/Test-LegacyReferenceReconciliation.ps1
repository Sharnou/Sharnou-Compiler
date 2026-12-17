[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.2-Legacy-Reference-Reconciliation.json'
if(-not (Test-Path -LiteralPath $path)){throw 'A3.4.2 ledger is missing.'}
$j=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$failed=$false;try{& $Action}catch{$failed=$true};Assert-True $failed $Message}
Assert-True ($j.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_2_LEGACY_REFERENCE_RECONCILIATION') 'ledger schema identity is exact'
Assert-True ($j.status -eq 'DISCOVERY_RECONCILIATION_PARTIAL') 'partial result is fail-closed'
Assert-True ($j.legacy_references.Count -eq 11) 'all eleven legacy URLs are represented'
Assert-True ($j.unlinked_text_candidates.Count -eq 1) 'the unlinked P-core reference is represented'
Assert-True ($j.legacy_references.legacy_ref_id.Count -eq (@($j.legacy_references.legacy_ref_id|Select-Object -Unique).Count)) 'legacy reference IDs are unique'
Assert-True (@($j.legacy_references|Where-Object{[string]::IsNullOrWhiteSpace($_.legacy_url)}).Count -eq 0) 'no legacy URL is silently dropped'
Assert-True (@($j.legacy_references|Where-Object{$_.candidate_documents.Count -eq 0}).Count -eq 0) 'every legacy reference has either a candidate or typed ambiguity candidate'
Assert-True ($j.scope.exact_legacy_redirects_observed -eq 0) 'unobserved legacy redirects are not claimed'
Assert-True ($j.scope.canonical_source_register_modified -eq $false) 'canonical source register remains unchanged'
Assert-True ($j.scope.canonical_source_pin_counts_promoted -eq $false) 'source pin counts are not silently promoted'
Assert-True ($j.scope.new_sha256_claims -eq 0) 'no new SHA-256 claim is fabricated'
Assert-True ($j.scope.legacy_references_accounted -eq 11) 'scope accounting binds all legacy references'
Assert-True ($j.scope.unlinked_text_references -eq 1) 'scope accounting includes the unlinked text reference'
Assert-True (@($j.legacy_references|Where-Object{$_.disposition -eq 'AMBIGUOUS_MULTIPLE_OFFICIAL_DOCUMENT_RECORDS'}).Count -eq 0) '10th Gen duplicate publication ambiguity is closed by alias evidence'
$ten=@($j.legacy_references|Where-Object{$_.legacy_ref_id -eq 'LEG-09'})[0]
Assert-True ($ten.candidate_documents.Count -eq 1 -and $ten.candidate_documents[0].document_id -eq '341079') '10th Gen publication identity resolves to document 341079'
Assert-True ($ten.legacy_content_id_aliases.Count -eq 1 -and $ten.legacy_content_id_aliases[0].content_id -eq '615213') 'legacy content identifier 615213 is preserved as an alias, not a second publication'
$core=$j.unlinked_text_candidates[0]
Assert-True ($core.disposition -eq 'UNRESOLVED_NO_SPECIFICATION_UPDATE_ID_OR_SOURCE_URL') 'P-core document identity remains unresolved'
Assert-True (@($core.exclusions|Where-Object{$_.id -eq '834774'}).Count -eq 1) 'Core Ultra Series 2 is explicitly excluded as a false alias'
Assert-True (@($core.exclusions|Where-Object{$_.id -eq '615781'}).Count -eq 1) 'performance-index record is excluded as a false specification-update ID'
Assert-True (@($j.legacy_references|Where-Object{$_.legacy_ref_id -eq 'LEG-06'}).candidate_documents[0].previous_document_id -eq '335718') 'E3 v6 predecessor ID is preserved'
Assert-True (@($j.legacy_references|Where-Object{$_.legacy_ref_id -eq 'LEG-05'}).candidate_documents[0].previous_document_id -eq '336065') 'Xeon scalable predecessor ID is preserved'
Assert-True (@($j.legacy_references|Where-Object{$_.legacy_ref_id -eq 'LEG-11'}).notes -match '338012.*338013') 'E-2100/E-2200 datasheets are not confused with update 338014'
Assert-True (@($j.legacy_references|Where-Object{$_.legacy_ref_id -eq 'LEG-01'}).notes -match 'restrictive use language') 'document-use terms are flagged without legal conclusion'
Assert-True ($j.governance.owner_approval_required -eq $false -and $j.governance.owner_approval_claimed -eq $false) 'owner attestation is not a prerequisite or claim'
Assert-True (@($j.non_promotion_rules|Where-Object{$_ -match 'Do not merge distinct document IDs'}).Count -eq 1) 'no title-based document-ID merging rule is present'
Assert-True (@($j.legacy_references|ForEach-Object{$_.candidate_documents}|Where-Object{$_.byte_pin_status -match 'NOT_BYTE_PINNED|BLOCKED'}).Count -ge 7) 'new candidates remain blocked from byte-pin promotion'
Assert-True ($j.scope.references_with_existing_canonical_byte_pins -eq 2) 'only two existing canonical pins are reused'
$candidateIds=@($j.legacy_references|ForEach-Object{$_.candidate_documents}|ForEach-Object{[string]$_.document_id}|Select-Object -Unique)
$existingPinIds=@($j.legacy_references|ForEach-Object{$_.candidate_documents}|Where-Object{[string]$_.byte_pin_status -like 'EXISTING_CANONICAL_PIN_*'}|ForEach-Object{[string]$_.document_id}|Select-Object -Unique)
Assert-True ($candidateIds.Count -eq 11 -and $j.scope.candidate_document_ids_identified -eq $candidateIds.Count) 'eleven unique publication document numbers are counted after legacy content-ID alias reconciliation'
Assert-True ($j.scope.candidate_documents_needing_new_byte_pins_or_revision_verification -eq 9 -and $j.scope.candidate_documents_needing_new_byte_pins_or_revision_verification -eq ($candidateIds.Count-$existingPinIds.Count)) 'nine-document new pin/revision workload equals unique publications minus existing canonical pins'

$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json
$bad.legacy_references=$bad.legacy_references|Select-Object -Skip 1
Assert-Rejects {if($bad.legacy_references.Count -ne 11){throw 'legacy row missing'}} 'mutation: missing legacy row is detectable'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json
$bad.scope.canonical_source_pin_counts_promoted=$true
Assert-Rejects {if($bad.scope.canonical_source_pin_counts_promoted -ne $false){throw 'pin count promotion forbidden'}} 'mutation: canonical pin-count promotion rejected'
$bad=$j|ConvertTo-Json -Depth 30|ConvertFrom-Json
$bad.unlinked_text_candidates[0].disposition='MATCHED'
Assert-Rejects {if($bad.unlinked_text_candidates[0].disposition -ne 'UNRESOLVED_NO_SPECIFICATION_UPDATE_ID_OR_SOURCE_URL'){throw 'unlinked record was silently closed'}} 'mutation: unlinked record cannot be silently closed'
if($script:passed -ne 32){throw ('Expected 32 checks; actual '+$script:passed)}
Write-Host ('A3.4.2-C legacy content-ID alias reconciliation tests: '+$script:passed+'/32 PASS')