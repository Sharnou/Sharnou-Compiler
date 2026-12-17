Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Test-CoreSeries2PcoreIdentityRecord {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][psobject]$Ledger)
    if($Ledger.artifact -cne 'SHARNOU.H4.E3.6.3.A3_4_2_D_CORE_SERIES_2_P_CORE_IDENTITY_ADJUDICATION'){throw 'Unexpected A3.4.2-D ledger identity.'}
    if($Ledger.schema_version -cne '1.0.0'){throw 'Unsupported A3.4.2-D schema version.'}
    if($Ledger.repository -cne 'Sharnou/Sharnou-Compiler' -or $Ledger.branch -cne 'audit/h4-e36-2-decoder-contract'){throw 'Repository or branch binding mismatch.'}
    if($Ledger.status -cne 'DEFERRED_NO_PUBLIC_SPECIFICATION_UPDATE_ID_CONFIRMED'){throw 'Unresolved P-core identity cannot be promoted.'}
    if([string]$Ledger.source_scope.source_topic -cne 'Intel Core Series 2 processors with P-cores'){throw 'Unexpected product family scope.'}
    foreach($field in @('exact_specification_update_document_id','exact_specification_update_title','exact_official_specification_update_url','exact_revision','exact_publication_date','source_pdf_sha256','source_pdf_byte_length')){
        if($null -ne $Ledger.source_scope.$field -and [string]$Ledger.source_scope.$field -ne ''){throw ('Unverified source identity field must remain null: '+$field)}
    }
    if($Ledger.non_promotion.document_id_inferred -ne $false -or $Ledger.non_promotion.revision_inferred -ne $false -or $Ledger.non_promotion.pdf_url_guessed -ne $false -or $Ledger.non_promotion.sha256_claimed -ne $false){throw 'An unverified source identifier, URL, revision or hash has been promoted.'}
    if($Ledger.non_promotion.canonical_source_register_modified -ne $false -or $Ledger.non_promotion.canonical_source_pin_counts_promoted -ne $false){throw 'A3.4.2-D must not modify the canonical source register or pin counts.'}
    if($Ledger.non_promotion.corpus_vectors_derived -ne $false -or $Ledger.non_promotion.corpus_use_allowed -ne $false){throw 'An unresolved source cannot enter the corpus.'}
    if($Ledger.non_promotion.owner_approval_required -ne $false -or $Ledger.non_promotion.owner_approval_claimed -ne $false){throw 'Owner approval is not a technical prerequisite or an inferred event.'}
    $ex834=@($Ledger.exclusions|Where-Object{$_.id -ceq '834774' -and $_.disposition -ceq 'NOT_AN_ALIAS'})
    $ex615=@($Ledger.exclusions|Where-Object{$_.id -ceq '615781' -and $_.disposition -ceq 'NOT_A_SPECIFICATION_UPDATE'})
    if($ex834.Count -ne 1 -or $ex615.Count -ne 1){throw 'False-alias exclusions 834774 and 615781 must both remain explicit.'}
    if(@($Ledger.closure_requirements).Count -ne 5){throw 'A3.4.2-D closure criteria are incomplete.'}
    if(@($Ledger.identity_review.findings).Count -lt 4){throw 'Identity disposition lacks sufficient evidence-bound findings.'}
    if($Ledger.identity_review.disposition -cne 'DEFER'){throw 'Identity disposition must remain DEFER until authoritative catalog evidence exists.'}
    return [pscustomobject]@{valid=$true;status=[string]$Ledger.status;source_identity_established=$false;canonical_source_register_modified=$false;corpus_eligible=$false;closure_requirements=@($Ledger.closure_requirements).Count}
}
Export-ModuleMember -Function Test-CoreSeries2PcoreIdentityRecord
