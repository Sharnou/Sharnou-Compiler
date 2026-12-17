[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$docsRoot=Join-Path $PSScriptRoot '..\..\..\Docs'
$ledgerPath=Join-Path $docsRoot 'H4.0-E.3.6.3-A3.4.6-A-Source-Use-and-Normative-Scope-Evidence.json'
$registerPath=Join-Path $docsRoot 'H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json'
$l=Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$r=Get-Content -LiteralPath $registerPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Test-SourceScope($x,$sourceRegister){
 if($x.artifact -cne 'SHARNOU.H4.E3.6.3.A3_4_6_SOURCE_USE_AND_NORMATIVE_SCOPE_EVIDENCE'){return $false}
 if($x.source_register_binding.git_blob_sha1 -cne 'dc2267530ee7d72ac79260e2c7bfaf33bf6c2bb3'){return $false}
 if($x.governance.model -cne 'EVIDENCE_ONLY' -or $x.governance.owner_approval_required -ne $false -or $x.governance.owner_approval_claimed -ne $false -or $x.governance.owner_attestation_required -ne $false){return $false}
 $vols=@($x.source_use_assessment.intel_sdm.volumes)
 if($vols.Count -ne 10 -or @($sourceRegister.intel.volumes).Count -ne 10){return $false}
 foreach($v in $vols){
  $match=@($sourceRegister.intel.volumes|Where-Object{$_.document_id -ceq $v.document_id})
  if($match.Count -ne 1 -or $match[0].sha256 -cne $v.sha256 -or [int64]$match[0].byte_length -ne [int64]$v.byte_length){return $false}
  if($v.revision -cne '093' -or $v.sha256 -cnotmatch '^[0-9a-f]{64}$' -or $v.status -cne 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'){return $false}
 }
 $changes=$x.source_use_assessment.intel_sdm.documentation_changes
 if($changes.document_number -cne '252046-085' -or $changes.revision -cne '085' -or $changes.sha256 -cne $sourceRegister.intel.documentation_changes.sha256){return $false}
 if($x.source_use_assessment.intel_sdm.source_use_permission -cne 'NOT_ADJUDICATED' -or $x.source_use_assessment.intel_sdm.derived_corpus_distribution -cne 'NOT_CLEARED' -or $x.source_use_assessment.intel_sdm.technical_disposition -cne 'DEFER'){return $false}
 if($x.source_use_assessment.intel_sdm.general_site_terms.relationship_to_specific_notice -cne 'NOT_ADJUDICATED'){return $false}
 if($x.source_use_assessment.intel_sdm.product_update_835486.pdf_sha256 -ne $null -or $x.source_use_assessment.intel_sdm.product_update_835486.separate_pdf_byte_pin -cne 'NOT_PINNED'){return $false}
 $amd=$x.source_use_assessment.amd_apm
 if($amd.source_use_permission -cne 'NOT_ADJUDICATED' -or $amd.derived_corpus_distribution -cne 'NOT_CLEARED' -or $amd.technical_disposition -cne 'DEFER'){return $false}
 if($amd.volume_inventory.Count -ne 5 -or $amd.acquisition_evidence.candidate_count -ne 2 -or $amd.acquisition_evidence.byte_pinned_count -ne 2){return $false}
 $v2=@($amd.volume_inventory|Where-Object{$_.volume -eq 2})[0]
 $v3=@($amd.volume_inventory|Where-Object{$_.volume -eq 3})[0]
 if($v2.publication -cne '24593' -or $v2.revision -cne '3.46' -or $v2.sha256 -cne 'e4130d5aa26227b6a116d75af9e0f6e5adb4c034ff0d49a3c0fe73c3f49794cf'){return $false}
 if($v3.publication -cne '24594' -or $v3.revision -cne '3.39' -or $v3.sha256 -cne 'b598514b19f204d973040d9867a7ffc48c949009a8b3dc86b20c9188e721ee45'){return $false}
 if(@($amd.volume_inventory|Where-Object{$_.volume -eq 5 -and $_.status -eq 'NDA_RESTRICTED_PUBLIC_SOURCE_NOT_AVAILABLE'}).Count -ne 1){return $false}
 if($x.freeze_gate.corpus_freeze_eligible -ne $false -or $x.freeze_gate.decoder_implementation_authorized -ne $false -or $x.freeze_gate.source_use_permission_cleared -ne $false){return $false}
 if($x.status -cne 'SOURCE_IDENTITY_PARTIALLY_ACCEPTED; SOURCE_USE_AND_DERIVED_CORPUS_DEFERRED'){return $false}
 return $true
}
Assert-True ($l.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_6_SOURCE_USE_AND_NORMATIVE_SCOPE_EVIDENCE') 'A3.4.6-A ledger schema identity is exact'
Assert-True ($l.source_register_binding.git_blob_sha1 -eq 'dc2267530ee7d72ac79260e2c7bfaf33bf6c2bb3') 'canonical source register is blob-bound'
Assert-True ($l.source_use_assessment.intel_sdm.volumes.Count -eq 10 -and $r.intel.volumes.Count -eq 10) 'ten Intel SDM volumes are represented and reconciled'
Assert-True (@($l.source_use_assessment.intel_sdm.volumes|Where-Object{$_.revision -eq '093' -and $_.sha256 -match '^[0-9a-f]{64}'}).Count -eq 10) 'all Intel SDM revision-093 volume digests are present'
Assert-True ($l.source_use_assessment.intel_sdm.documentation_changes.document_number -eq '252046-085' -and $l.source_use_assessment.intel_sdm.documentation_changes.sha256 -eq $r.intel.documentation_changes.sha256) 'Intel Documentation Changes 252046-085 is source-register bound'
Assert-True ($l.source_use_assessment.intel_sdm.technical_disposition -eq 'DEFER' -and $l.source_use_assessment.intel_sdm.source_use_permission -eq 'NOT_ADJUDICATED') 'Intel source-use permission remains deferred'
Assert-True ($l.source_use_assessment.intel_sdm.general_site_terms.section -eq '8.1 Permission to Use') 'general Intel website terms are separately recorded'
Assert-True ($l.source_use_assessment.intel_sdm.product_update_835486.separate_pdf_byte_pin -eq 'NOT_PINNED') '835486 HTML is not misrepresented as a PDF byte pin'
Assert-True ($l.source_use_assessment.amd_apm.combined_document.sha256 -eq $null) 'AMD combined publication SHA-256 remains unclaimed'
Assert-True ($l.source_use_assessment.amd_apm.acquisition_evidence.byte_pinned_count -eq 2) 'A4 exact-byte acquisition records two independently pinned volumes'
Assert-True (@($l.source_use_assessment.amd_apm.volume_inventory|Where-Object{$_.status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'}).Count -eq 2) 'only AMD volumes 2 and 3 are byte-pinned'
Assert-True (@($l.source_use_assessment.amd_apm.volume_inventory|Where-Object{$_.volume -eq 5 -and $_.status -eq 'NDA_RESTRICTED_PUBLIC_SOURCE_NOT_AVAILABLE'}).Count -eq 1) 'NDA-restricted AMD Volume 5 remains excluded'
Assert-True ($l.source_use_assessment.amd_apm.technical_disposition -eq 'DEFER' -and $l.source_use_assessment.amd_apm.source_use_permission -eq 'NOT_ADJUDICATED') 'AMD source-use permission remains deferred'
Assert-True ($l.freeze_gate.corpus_status -eq 'NOT_FROZEN' -and $l.freeze_gate.corpus_freeze_eligible -eq $false -and $l.freeze_gate.decoder_implementation_authorized -eq $false) 'corpus and decoder release gates remain closed'
Assert-True ($l.governance.owner_approval_required -eq $false -and $l.governance.owner_approval_claimed -eq $false -and $l.governance.owner_attestation_required -eq $false) 'no owner attestation or approval is required or claimed'
Assert-True (Test-SourceScope $l $r) 'complete source-use ledger matches canonical source identities'
$bad=$l|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.freeze_gate.corpus_freeze_eligible=$true
Assert-True (-not(Test-SourceScope $bad $r)) 'mutation: corpus-freeze promotion is rejected'
$bad=$l|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.source_use_assessment.amd_apm.source_use_permission='CLEARED'
Assert-True (-not(Test-SourceScope $bad $r)) 'mutation: unsupported AMD permission promotion is rejected'
$bad=$l|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.governance.owner_approval_claimed=$true
Assert-True (-not(Test-SourceScope $bad $r)) 'mutation: fabricated owner approval is rejected'
$bad=$l|ConvertTo-Json -Depth 40|ConvertFrom-Json;$bad.source_use_assessment.intel_sdm.volumes=@($bad.source_use_assessment.intel_sdm.volumes|Select-Object -Skip 1)
Assert-True (-not(Test-SourceScope $bad $r)) 'mutation: missing Intel volume identity is rejected'
if($script:passed -ne 20){throw ('Expected 20 assertions; actual '+$script:passed)}
Write-Host ('A3.4.6-A source-use gate tests: '+$script:passed+'/20 PASS')