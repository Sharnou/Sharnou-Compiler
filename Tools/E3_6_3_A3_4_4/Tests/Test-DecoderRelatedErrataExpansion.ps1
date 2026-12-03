[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$ledgerPath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.4-Decoder-Related-Errata-Expansion.json'
$j=Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
function Test-Ledger($x){
 if($x.artifact -cne 'SHARNOU.H4.E3.6.3.A3_4_4_INTEL_DECODER_RELATED_ERRATA_EXPANSION'){return $false}
 if($x.status -cne 'PARTIAL_ONE_DOCUMENT_SUMMARY_INVENTORY_AND_TARGETED_DETAIL_SCREEN'){return $false}
 if($x.inventory.document_id -cne '835486-017US' -or $x.inventory.summary_row_count -ne 103 -or $x.inventory.detail_screen_item_count -ne 25){return $false}
 if($x.expansion_document.product_identification.canonical_signature -cne '0x000A06D1' -or $x.expansion_document.product_identification.component_rows.UCC.physical_stepping -cne 'B' -or $x.expansion_document.product_identification.component_rows.XCC.physical_stepping -cne 'B' -or $x.expansion_document.product_identification.component_rows.HCC.physical_stepping -cne 'H'){return $false}
 if(@($x.summary_table_rows).Count -ne 103 -or @($x.summary_table_rows.erratum_id|Select-Object -Unique).Count -ne 103){return $false}
 if($x.expansion_document.errata_summary_table.status_columns.Count -ne 1 -or $x.expansion_document.errata_summary_table.status_columns[0] -cne 'B-Step'){return $false}
 foreach($summaryRow in $x.summary_table_rows){
  $idText=[string]$summaryRow.erratum_id
  $n=[int]$idText.Substring(3)
  if($summaryRow.source_status_column -cne 'B-Step' -or $summaryRow.b_step_status -cne $summaryRow.status -or [int]$summaryRow.source_anchor.html_line -ne (82+$n)){return $false}
  if($summaryRow.cpuid_signature -cne '0x000A06D1' -or @($summaryRow.product_component_stepping_applicability.explicitly_b_step_variants|Where-Object{$_ -notin @('UCC','XCC')}).Count -ne 0){return $false}
  if($summaryRow.product_component_stepping_applicability.unresolved_variants -notcontains 'HCC'){return $false}
 }

 $expectedNewDetailAnchors=@{'GNR38'=@(572,579);'GNR43'=@(611,617);'GNR46'=@(634,640);'GNR53'=@(689,696);'GNR65'=@(788,795);'GNR79'=@(900,911)}
 if(@($x.targeted_detail_adjudications.item_id|Select-Object -Unique).Count -ne 25){return $false}
 foreach($detailId in $expectedNewDetailAnchors.Keys){
  $detail=@($x.targeted_detail_adjudications|Where-Object{$_.item_id -eq $detailId})
  if($detail.Count -ne 1 -or $detail[0].source_anchor.html_detail_lines.Count -ne 2){return $false}
  if([int]$detail[0].source_anchor.html_detail_lines[0] -ne $expectedNewDetailAnchors[$detailId][0] -or [int]$detail[0].source_anchor.html_detail_lines[1] -ne $expectedNewDetailAnchors[$detailId][1]){return $false}
  if($detail[0].technical_classification -cne 'PRODUCT_EXECUTION_ERRATUM' -or $detail[0].creates_decoder_vector -ne $false){return $false}
 }

 if($null -eq $x.decoder_relevance_screen -or $x.decoder_relevance_screen.summary_row_total -ne 103 -or $x.decoder_relevance_screen.active_summary_row_total -ne 102){return $false}
 if($x.decoder_relevance_screen.potentially_instruction_or_feature_adjacent_title_candidates -ne 19 -or $x.decoder_relevance_screen.title_candidates_with_detail_screen -ne 19 -or $x.decoder_relevance_screen.active_rows_title_only_and_detail_deferred -ne 83){return $false}
 if(@($x.decoder_relevance_screen.triage_rows).Count -ne 103 -or @($x.decoder_relevance_screen.triage_rows.erratum_id|Select-Object -Unique).Count -ne 103){return $false}
 if(@($x.decoder_relevance_screen.triage_rows|Where-Object{$_.triage_disposition -eq 'DETAIL_SCREENED_NO_GENERIC_DECODE_RULE_CHANGE'}).Count -ne 19){return $false}
 if(@($x.decoder_relevance_screen.triage_rows|Where-Object{$_.triage_disposition -eq 'TITLE_ONLY_NO_OBVIOUS_INSTRUCTION_ENCODING_VALIDITY_OR_LENGTH_CUE'}).Count -ne 83){return $false}
 if($x.decoder_relevance_screen.corpus_vectors_created -ne 0 -or $x.decoder_relevance_screen.corpus_frozen -ne $false -or $x.decoder_relevance_screen.full_document_detail_review_complete -ne $false){return $false}
 if($x.inventory.pdf_byte_pin_status -cne 'NOT_PINNED' -or $x.expansion_document.pdf_sha256 -ne $null -or $x.expansion_document.pdf_byte_length -ne $null){return $false}
 if($x.governing_policy.canonical_source_register_modified -ne $false -or $x.governing_policy.decoder_vectors_derived -ne $false -or $x.governing_policy.corpus_frozen -ne $false){return $false}
 foreach($r in $x.targeted_detail_adjudications){
  if($r.product_applicability_status.errata_summary_column -cne 'B-Step' -or $r.product_applicability_status.cpuid_signature -cne '0x000A06D1'){return $false}
  if($r.product_applicability_status.exact_applicability_status -cne 'PARTIAL_B_STEP_ONLY_HCC_UNRESOLVED' -or $r.product_applicability_status.unresolved_components -notcontains 'HCC'){return $false}
  $summary=@($x.summary_table_rows|Where-Object{$_.erratum_id -eq $r.item_id})
  if($summary.Count -ne 1 -or $r.product_applicability_status.summary_table_status -cne $summary[0].status){return $false}
  if(@($x.summary_table_rows|Where-Object{$_.erratum_id -eq $r.item_id}).Count -ne 1){return $false}
  if($r.source_document_id -ne '835486-017US' -or @('PRODUCT_EXECUTION_ERRATUM','PLATFORM_SECURITY_OR_MANAGEMENT_ERRATUM') -notcontains $r.technical_classification){return $false}
  if($r.creates_decoder_vector -ne $false -or $r.adjudication_status -notmatch '^PROVISIONAL_PUBLIC_HTML_DETAIL_REVIEW'){return $false}
 }
 $g83=@($x.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR83'})[0]
 if($g83.architectural_decode_rule.invalid_encoding_result -ne 'INVALID_ENCODING' -or $g83.architectural_decode_rule.changed -ne $false -or $g83.product_execution_anomaly.condition -ne 'CR0.TS=1'){return $false}
 $g96=@($x.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR96'})[0]
 if($g96.dprb_boundary.architectural_max_instruction_length -ne 15 -or $g96.dprb_boundary.read_beyond_caller_span_allowed -ne $false){return $false}
 return $true
}
Assert-True ($j.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_4_INTEL_DECODER_RELATED_ERRATA_EXPANSION') 'ledger schema identity is exact'
Assert-True ($j.source_bindings.a3_3_ledger_blob_sha1 -eq '93b36bba3d58b523274aaec0cef075afce9b4c6b') 'A3.3 parent ledger is blob-pinned'
Assert-True ($j.source_bindings.a3_4_3_catalog_blob_sha1 -eq '7be30dd6b35b80b247da1f6484b1f4e3916b8250') 'A3.4.3 parent catalog is blob-pinned'
Assert-True ($j.inventory.document_id -eq '835486-017US') 'correct public EDC document identity is selected'
Assert-True ($j.inventory.summary_row_count -eq 103 -and $j.inventory.active_summary_row_count -eq 102) '103 summary IDs including the removed GNR28 row are retained'
Assert-True (@($j.summary_table_rows.erratum_id|Select-Object -Unique).Count -eq 103) 'all summary row IDs are unique'
Assert-True (@($j.summary_table_rows|Where-Object{$_.erratum_id -eq 'GNR28' -and $_.status -eq 'Removed'}).Count -eq 1) 'removed GNR28 is preserved as Removed, not silently dropped'
Assert-True (@($j.summary_table_rows|Where-Object{$_.erratum_id -eq 'GNR83' -and $_.status -eq 'No Fix'}).Count -eq 1) 'GNR83 summary row status is preserved'
Assert-True ($j.targeted_detail_adjudications.Count -eq 25) 'twenty-five targeted detail records are explicitly represented'
Assert-True ($j.targeted_detail_adjudications.Count -eq 25 -and $j.inventory.detail_screen_item_count -eq 25) 'twenty-five selected erratum details are screened'
Assert-True (@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR102' -and $_.technical_classification -eq 'PLATFORM_SECURITY_OR_MANAGEMENT_ERRATUM' -and $_.creates_decoder_vector -eq $false}).Count -eq 1) 'GNR102 is classified as platform certificate/attestation behavior, not decoder validity'
Assert-True (@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR103' -and $_.technical_classification -eq 'PLATFORM_SECURITY_OR_MANAGEMENT_ERRATUM' -and $_.creates_decoder_vector -eq $false}).Count -eq 1) 'GNR103 is classified as platform management telemetry, not decoder validity'
Assert-True (@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR102' -and $_.source_anchor.html_detail_lines[0] -eq 1091 -and $_.source_anchor.html_detail_lines[1] -eq 1098}).Count -eq 1) 'GNR102 detail anchor is tied to the official 017US HTML page'
Assert-True (@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR103' -and $_.source_anchor.html_detail_lines[0] -eq 1099 -and $_.source_anchor.html_detail_lines[1] -eq 1106}).Count -eq 1) 'GNR103 detail anchor is tied to the official 017US HTML page'
Assert-True ($j.expansion_document.revision_history_status -eq '017US_REVISION_HISTORY_HTML_VERIFIED' -and $j.expansion_document.latest_revision_change -match 'GNR102 and GNR103') 'revision history binds the two new detail rows to 017US'
Assert-True ($j.result.remaining_active_summary_rows_not_detail_adjudicated -eq 77 -and $j.result.full_errata_detail_inventory_complete -eq $false) 'remaining 77 active rows are kept explicitly unadjudicated'

Assert-True (@($j.targeted_detail_adjudications.item_id|Select-Object -Unique).Count -eq 25) 'twenty-five targeted detail IDs are unique'
Assert-True (@($j.cross_document_existing_adjudications.item_id|Select-Object -Unique).Count -eq 5) 'five cross-document source identities are referenced without merging product families'
Assert-True ($j.expansion_document.classification -eq 'Public' -and $j.expansion_document.revision -eq '017US') 'public document metadata and revision are explicit'
Assert-True ($j.expansion_document.pdf_byte_pin_status -eq 'NOT_PINNED' -and $null -eq $j.expansion_document.pdf_sha256) 'public HTML is not misrepresented as a byte pin'
Assert-True ($j.expansion_document.source_use_permission -eq 'NOT_ADJUDICATED') 'source-use permission is explicitly unadjudicated'

Assert-True ($j.result.summary_table_row_anchor_count -eq 103 -and $j.result.b_step_status_column_rows -eq 103) 'all 103 summary rows bind to the official B-Step table and individual HTML anchors'
Assert-True (@($j.summary_table_rows|Where-Object{$_.source_status_column -ne 'B-Step' -or $_.b_step_status -ne $_.status -or -not $_.source_anchor.html_line}).Count -eq 0) 'every summary row has exact status-column and source-line evidence'


Assert-True ($j.expansion_document.product_identification.canonical_signature -eq '0x000A06D1' -and $j.expansion_document.product_identification.cpuid_function -eq 'CPUID.(EAX=1):EAX') 'official product identification is pinned to CPUID signature A06D1'
Assert-True (@($j.expansion_document.errata_summary_table.status_columns).Count -eq 1 -and $j.expansion_document.errata_summary_table.status_columns[0] -eq 'B-Step') 'only the documented B-Step errata status column is claimed'
Assert-True ($j.inventory.product_variants_with_explicit_b_step_status -eq 2 -and $j.inventory.product_variants_unresolved -eq 1) 'UCC/XCC B-step is mapped; HCC H-step remains unresolved'

Assert-True ($j.expansion_document.product_identification.component_rows.UCC.physical_stepping -eq 'B' -and $j.expansion_document.product_identification.component_rows.XCC.physical_stepping -eq 'B' -and $j.expansion_document.product_identification.component_rows.HCC.physical_stepping -eq 'H') 'physical component stepping labels are transcribed without CPUID-based merging'

$statusMismatches=@()
foreach($item in $j.targeted_detail_adjudications){
 $summary=@($j.summary_table_rows|Where-Object{$_.erratum_id -eq $item.item_id})
 if($summary.Count -ne 1 -or $item.product_applicability_status.errata_summary_column -cne 'B-Step' -or $item.product_applicability_status.cpuid_signature -cne '0x000A06D1' -or $item.product_applicability_status.summary_table_status -cne $summary[0].status){$statusMismatches += $item.item_id}
}
Assert-True ($statusMismatches.Count -eq 0) 'each targeted detail carries the exact source B-Step status and CPUID identity'

foreach($id in @('GNR62','GNR70','GNR90','GNR99')){
 $row=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq $id})[0]
 Assert-True ($null -ne $row -and $row.technical_classification -eq 'PRODUCT_EXECUTION_ERRATUM' -and $row.creates_decoder_vector -eq $false) ($id+' remains a product-execution erratum, not a decoder vector')
 Assert-True ($row.source_document_id -eq '835486-017US' -and $row.source_anchor.html_detail_lines.Count -eq 2) ($id+' binds its exact official HTML detail span')
 Assert-True ($row.decoder_oracle_effect -eq 'NO_CHANGE_TO_AMD64_INSTRUCTION_RECOGNITION_VALIDITY_OR_LENGTH') ($id+' cannot alter generic decoder validity or length')
}


Assert-True ($j.decoder_relevance_screen.triage_rows.Count -eq 103 -and $j.decoder_relevance_screen.potentially_instruction_or_feature_adjacent_title_candidates -eq 19) 'all 103 summary titles are triaged and 19 potential instruction/feature candidates isolated'
Assert-True (@($j.decoder_relevance_screen.triage_rows|Where-Object{$_.triage_disposition -eq 'DETAIL_SCREENED_NO_GENERIC_DECODE_RULE_CHANGE'}).Count -eq 19) 'all 19 instruction-adjacent summary candidates have official HTML detail screening'
Assert-True (@($j.decoder_relevance_screen.triage_rows|Where-Object{$_.triage_disposition -eq 'TITLE_ONLY_NO_OBVIOUS_INSTRUCTION_ENCODING_VALIDITY_OR_LENGTH_CUE'}).Count -eq 83 -and $j.decoder_relevance_screen.full_document_detail_review_complete -eq $false) '83 remaining active rows stay title-only and deferred, not silently accepted'
Assert-True ($j.decoder_relevance_screen.corpus_vectors_created -eq 0 -and $j.decoder_relevance_screen.corpus_frozen -eq $false) 'summary-title triage cannot create decoder vectors or freeze the corpus'

Assert-True ($j.governing_policy.decoder_vectors_derived -eq $false -and $j.governing_policy.corpus_frozen -eq $false) 'no vector or corpus promotion is claimed'
foreach($id in @('GNR80','GNR81','GNR93','GNR95')){
 $row=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq $id})[0]
 Assert-True ($null -ne $row -and $row.creates_decoder_vector -eq $false) ($id+' does not create a decoder vector')
 Assert-True ($row.source_document_id -eq '835486-017US' -and $row.source_anchor.html_detail_lines.Count -eq 2) ($id+' binds its official HTML detail span')
 Assert-True ($row.decoder_oracle_effect -eq 'NO_CHANGE_TO_AMD64_INSTRUCTION_RECOGNITION_VALIDITY_OR_LENGTH') ($id+' has no generic instruction decode validity/length impact')
}

foreach($id in @('GNR38','GNR43','GNR46','GNR53','GNR65','GNR79')){
 $row=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq $id})[0]
 Assert-True ($null -ne $row -and $row.technical_classification -eq 'PRODUCT_EXECUTION_ERRATUM' -and $row.creates_decoder_vector -eq $false) ($id+' is classified as product/platform behavior, not a decode vector')
 Assert-True ($row.source_anchor.html_detail_lines.Count -eq 2 -and $row.source_anchor.summary_table_row -eq $id -and $row.source_document_id -eq '835486-017US') ($id+' binds its official EDC HTML detail span')
 Assert-True ($row.decoder_oracle_effect -eq 'NO_CHANGE_TO_AMD64_INSTRUCTION_RECOGNITION_VALIDITY_OR_LENGTH') ($id+' cannot change the generic decoder oracle')
}
foreach($id in @('GNR11','GNR20','GNR61','GNR77')){
 $row=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq $id})[0]
 Assert-True ($null -ne $row -and $row.technical_classification -eq 'PRODUCT_EXECUTION_ERRATUM' -and $row.creates_decoder_vector -eq $false) ($id+' remains product-execution behavior, not a decode vector')
 Assert-True ($row.source_document_id -eq '835486-017US' -and $row.source_anchor.html_detail_lines.Count -eq 2) ($id+' binds its official HTML detail span')
 Assert-True ($row.decoder_oracle_effect -eq 'NO_CHANGE_TO_AMD64_INSTRUCTION_RECOGNITION_VALIDITY_OR_LENGTH') ($id+' does not alter generic decode recognition or length')
}

Assert-True (Test-Ledger $j) 'complete ledger invariants pass'
$g83=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR83'})[0]
Assert-True ($g83.architectural_decode_rule.invalid_encoding_result -eq 'INVALID_ENCODING') 'GNR83 illegal VEX.vvvv remains architecturally invalid'
Assert-True ($g83.product_execution_anomaly.condition -eq 'CR0.TS=1') 'GNR83 CR0.TS condition is preserved'
Assert-True ($g83.decoder_oracle_effect -eq 'NO_CHANGE_TO_ARCHITECTURAL_INSTRUCTION_RECOGNITION_OR_VALIDITY') 'GNR83 does not alter decoder validity'
$g96=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR96'})[0]
Assert-True ($g96.dprb_boundary.architectural_max_instruction_length -eq 15 -and -not $g96.dprb_boundary.read_beyond_caller_span_allowed) 'GNR96 cannot weaken the 15-byte/no-overread boundary'
$g71=@($j.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR71'})[0]
Assert-True ($g71.decoder_oracle_effect -eq 'NO_CHANGE_TO_ARCHITECTURAL_INSTRUCTION_RECOGNITION_OR_VALIDITY') 'VMREAD/VMWRITE erratum remains outside generic decoder validity'
Assert-True (@($j.cross_document_existing_adjudications|Where-Object{$_.item_id -eq 'MTL084' -and $_.source_document_id -eq '792254-026'}).Count -eq 1) 'MTL084 cross-reference points to the pinned 792254 source'
Assert-True (@($j.cross_document_existing_adjudications|Where-Object{$_.item_id -eq 'ARL079' -and $_.source_document_id -eq '834774-025'}).Count -eq 1) 'ARL079 cross-reference points to the pinned 834774 source'
$mtl69=@($j.cross_document_existing_adjudications|Where-Object{$_.item_id -eq 'MTL069'})[0]
Assert-True ($mtl69.corresponding_new_detail_item_id -eq 'GNR62' -and $mtl69.source_pdf_sha256 -eq '281466c1d6a65aff00937e5ed1e9034ed13705bd5020d50ee8dabe92c9c94f6a') 'GNR62 is linked to the byte-pinned MTL069 REP string-operation erratum'
Assert-True ($mtl69.no_cross_document_merge -eq $true -and $mtl69.no_new_decoder_vector -eq $true) 'same-behavior product families remain separate and do not create duplicate vectors'
Assert-True (@($j.cross_document_existing_adjudications|Where-Object{$_.item_id -in @('MTL078','ARL067') -and $_.corresponding_new_detail_item_id -eq 'GNR76' -and $_.no_cross_document_merge -eq $true}).Count -eq 2) 'GNR76 links both prior instruction-timeout VM-exit errata without merging source identities'

$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.expansion_document.pdf_sha256='a'*64
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'Unpinned source hash was promoted'}} 'mutation: unpinned 835486 cannot acquire a fabricated hash'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.targeted_detail_adjudications[0].creates_decoder_vector=$true
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'erratum created a vector'}} 'mutation: errata do not create decode vectors without a normative rule change'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.targeted_detail_adjudications[0].technical_classification='DECODE_RULE_CHANGE'
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'classification promoted'}} 'mutation: product execution erratum cannot be silently reclassified'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.targeted_detail_adjudications[4].dprb_boundary.read_beyond_caller_span_allowed=$true
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'DPRB overread allowed'}} 'mutation: GNR96 cannot authorize caller-span overread'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.summary_table_rows=@($bad.summary_table_rows|Select-Object -Skip 1)
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'summary row missing'}} 'mutation: missing summary row is detected'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.targeted_detail_adjudications[0].product_applicability_status.unresolved_components=@()
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'HCC silently mapped'}} 'mutation: HCC cannot inherit B-Step status through shared CPUID'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.summary_table_rows[0].source_anchor.html_line=999
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'summary HTML anchor altered'}} 'mutation: summary table row anchors are integrity checked'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.governing_policy.corpus_frozen=$true
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'corpus frozen'}} 'mutation: corpus freeze cannot be promoted by errata inventory'

$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json
$bad.targeted_detail_adjudications=@($bad.targeted_detail_adjudications|Where-Object{$_.item_id -ne 'GNR79'})
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'new targeted detail missing'}} 'mutation: required GNR79 detail record cannot be removed'
$bad=$j|ConvertTo-Json -Depth 40|ConvertFrom-Json
$bad.targeted_detail_adjudications|Where-Object{$_.item_id -eq 'GNR38'}|ForEach-Object{$_.source_anchor.html_detail_lines[0]=573}
Assert-Rejects {if(-not(Test-Ledger $bad)){throw 'official detail anchor changed'}} 'mutation: GNR38 official detail anchor is integrity checked'
if($script:passed -ne 108){throw ('Expected 108 assertions; actual '+$script:passed)}
Write-Host ('A3.4.4 Intel errata expansion tests: '+$script:passed+'/108 PASS')