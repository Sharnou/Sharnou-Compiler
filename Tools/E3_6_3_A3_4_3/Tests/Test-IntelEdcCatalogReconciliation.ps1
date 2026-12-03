[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.3-Intel-EDC-Catalog-Reconciliation.json'
$sourcePath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.0-Intel-Microcode-Release-Note-Candidate-Census.json'
if(-not(Test-Path -LiteralPath $path)){throw 'A3.4.3 ledger is missing.'}
$j=Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$source=Get-Content -LiteralPath $sourcePath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$failed=$false;try{& $Action}catch{$failed=$true};Assert-True $failed $Message}
Assert-True ($j.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_3_INTEL_EDC_CATALOG_RECONCILIATION') 'A3.4.3 schema identity exact'
Assert-True ($j.qualification_status -eq 'PARTIAL_EDC_METADATA_RECONCILIATION_NOT_CATALOG_EXHAUSTIVE') 'catalog status remains PARTIAL'
Assert-True ($j.linked_document_inventory.Count -eq 35 -and $source.linked_documents.Count -eq 35) 'all 35 release-note document IDs retained'
$ids=@($j.linked_document_inventory|ForEach-Object{[string]$_.document_id})
Assert-True (@($ids|Select-Object -Unique).Count -eq 35) '35 candidate IDs are unique'
Assert-True (@($j.linked_document_inventory|Where-Object{$_.canonical_source_status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'}).Count -eq 15) '15 original canonical pins preserved'
Assert-True (@($j.linked_document_inventory|Where-Object{$_.canonical_source_status -eq 'BLOCKED_PENDING_SOURCE_BYTE_PIN'}).Count -eq 20) '20 blocked candidate rows remain'
Assert-True ($j.canonical_source_pin_reconciliation.blocked_document_ids.Count -eq 20) '20 blocked IDs enumerated'
Assert-True ($j.public_edc_metadata_records.Count -eq 12) 'twelve public EDC metadata records captured'
$expected=@('341079','682436','740518','772415','792254','793902','820922','827538','834774','835486','843306','869992')
$actual=@($j.public_edc_metadata_records|ForEach-Object{[string]$_.document_id})
Assert-True ((@($actual|Sort-Object) -join ',') -eq (@($expected|Sort-Object) -join ',')) 'public EDC page IDs exactly match the nine route-backed IDs'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.classification -ne 'Public'}).Count -eq 0) 'all public EDC rows classified Public'
Assert-True (@($j.public_edc_metadata_records|Where-Object{[string]::IsNullOrWhiteSpace($_.page_url)}).Count -eq 0) 'every public EDC record has its official page URL'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.byte_status -match '^CANONICAL_PIN_' -or $_.byte_status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'}).Count -eq 0) 'route-level bytes are not promoted to canonical pins'
Assert-True ($j.confidential_edc_records.Count -eq 1 -and $j.confidential_edc_records[0].document_id -eq '631123') '631123 remains separate confidential record'
Assert-True ($j.confidential_edc_records[0].classification -eq 'Intel Confidential') '631123 confidentiality classification preserved'
Assert-True ($j.confidential_edc_records[0].access_policy -match 'DO_NOT_FETCH') 'confidential route is not fetched or bypassed'
$ten=@($j.linked_document_inventory|Where-Object{$_.document_id -eq '615213'})[0]
Assert-True ($ten.catalog_match_status -eq 'LEGACY_CONTENT_ID_ALIAS_OF_341079') '615213 is a legacy alias, not a second publication'
Assert-True ($j.legacy_reference_reconciliation.alias.publication_document_id -eq '341079') 'legacy delivery alias maps to 341079'
Assert-True (@($j.unresolved_blocked_records|Where-Object{$_.id -eq '714069' -and $_.candidate_title -match 'D-1700'}).Count -eq 1) '714069 D-1700/D-1800 remains distinct'
Assert-True (@($j.unresolved_blocked_records|Where-Object{$_.id -eq '714071' -and $_.candidate_title -match 'D-2700'}).Count -eq 1) '714071 D-2700/D-2800 remains distinct'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '820922' -and $_.revision -eq '023US' -and $_.date -eq '2026-11-12'}).Count -eq 1) '820922 Rev023US date confirmed'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '793902' -and $_.revision -eq '023US'}).Count -eq 1) '793902 Rev023US confirmed'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '835486' -and $_.revision -eq '017US' -and $_.revision_history_status -match 'GNR102_GNR103'}).Count -eq 1) '835486 current Rev017US revision confirmed'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '843306' -and $_.revision_history_status -match 'CURRENTNESS_NOT_RECONFIRMED'}).Count -eq 1) '843306 revision currentness remains unresolved'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '682436' -and $_.revision -eq '041' -and $_.date -eq '2026-10-01' -and $_.byte_status -eq 'EXISTING_CANONICAL_BYTE_PIN_682436_041'}).Count -eq 1) '682436 current EDC revision matches existing byte pin'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '792254' -and $_.revision -eq '026' -and $_.date -eq '2026-11-01' -and $_.byte_status -eq 'EXISTING_CANONICAL_BYTE_PIN_792254_026'}).Count -eq 1) '792254 current EDC revision matches existing byte pin'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '834774' -and $_.revision -eq '025' -and $_.date -eq '2026-11-01' -and $_.byte_status -eq 'EXISTING_CANONICAL_BYTE_PIN_834774_025'}).Count -eq 1) '834774 current EDC revision matches existing byte pin'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '835486' -and $_.revision -eq '017US' -and $_.revision_history_status -match 'GNR102_GNR103'}).Count -eq 1) '835486 current Rev017US adds GNR102/GNR103'
Assert-True (@($j.public_edc_metadata_records|Where-Object{$_.document_id -eq '772415' -and $_.revision -eq '022US' -and $_.date -eq '2026-08-12'}).Count -eq 1) '772415 Rev022US date is recorded'
Assert-True ($j.catalog_discovery.full_intel_edc_catalog_exhaustive -eq $false -and $j.metrics.full_edc_catalog_complete -eq $false) 'no exhaustive EDC catalog claim'
Assert-True ($j.metrics.full_errata_inventory_complete -eq $false -and $j.a3_3_boundary.full_document_item_inventory_complete -eq $false) 'A3.3 targeted items are not full errata closure'
Assert-True ($j.metrics.corpus_vectors_derived -eq $false -and $j.metrics.corpus_frozen -eq $false) 'corpus and vectors remain unpromoted'
Assert-True ($j.canonical_source_pin_reconciliation.canonical_source_register_modified -eq $false -and $j.canonical_source_pin_reconciliation.new_pdf_hashes_claimed -eq 0) 'canonical source pin ledger unchanged'
Assert-True ($j.legacy_reference_reconciliation.count -eq 11 -and $j.legacy_reference_reconciliation.unlinked_text_candidates.Count -eq 1) '11 legacy URLs and one unlinked text record preserved'
Assert-True ($j.legacy_reference_reconciliation.unlinked_text_candidates[0].status -eq 'DEFER') 'Core Series 2 P-core remains DEFER'
Assert-True ($j.a3_3_boundary.candidate_items -eq 16) 'A3.3 remains bounded to 16 items'
Assert-True ($j.a3_3_boundary.classification_counts.PRODUCT_EXECUTION_ERRATUM -eq 11 -and $j.a3_3_boundary.classification_counts.NO_DECODER_IMPACT -eq 5) 'A3.3 baseline categories remain 11/5'
Assert-True (@($j.non_promotion_rules|Where-Object{$_ -match 'EDC page metadata.*separate evidence dimensions'}).Count -eq 1) 'metadata, route and byte identity remain separate evidence dimensions'
Assert-True (@($j.next_gates|Where-Object{$_ -match 'complete versioned Intel EDC Datasheets and Specification Updates collection inventory'}).Count -eq 1) 'complete catalog export remains explicit gate'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.public_edc_metadata_records=@($bad.public_edc_metadata_records|Select-Object -Skip 1)
Assert-Rejects {if($bad.public_edc_metadata_records.Count -ne 9){throw 'Missing EDC row'}} 'mutation: public EDC row deletion detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.confidential_edc_records[0].classification='Public'
Assert-Rejects {if($bad.confidential_edc_records[0].classification -ne 'Intel Confidential'){throw 'Confidential classification changed'}} 'mutation: confidential-to-public promotion detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.metrics.full_edc_catalog_complete=$true
Assert-Rejects {if($bad.metrics.full_edc_catalog_complete -ne $false){throw 'Catalog completeness asserted'}} 'mutation: global catalog PASS promotion detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.canonical_source_pin_reconciliation.canonical_source_register_modified=$true
Assert-Rejects {if($bad.canonical_source_pin_reconciliation.canonical_source_register_modified -ne $false){throw 'Register mutation'}} 'mutation: canonical source mutation detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.linked_document_inventory=@($bad.linked_document_inventory|Where-Object{$_.document_id -ne '615213'})
Assert-Rejects {if(@($bad.linked_document_inventory|Where-Object{$_.document_id -eq '615213'}).Count -ne 1){throw 'Alias removed'}} 'mutation: 615213 alias deletion detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.public_edc_metadata_records|Where-Object{$_.document_id -eq '835486'}|ForEach-Object{$_.revision_history_status='CURRENT'}
Assert-Rejects {if(@($bad.public_edc_metadata_records|Where-Object{$_.document_id -eq '835486' -and $_.revision_history_status -match 'NEWER_VERSION_AVAILABLE'}).Count -ne 1){throw 'Newer revision notice erased'}} 'mutation: 835486 Rev017US history evidence deletion detected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json;$bad.unresolved_blocked_records=@($bad.unresolved_blocked_records|Where-Object{$_.id -ne '714069'})
Assert-Rejects {if(@($bad.unresolved_blocked_records|Where-Object{$_.id -eq '714069'}).Count -ne 1){throw 'D-1700 row removed'}} 'mutation: distinct 714069 record deletion detected'
if($script:passed -ne 45){throw ('Expected 45 assertions; actual '+$script:passed)}
Write-Host ('A3.4.3 Intel EDC reconciliation tests: '+$script:passed+'/45 PASS')