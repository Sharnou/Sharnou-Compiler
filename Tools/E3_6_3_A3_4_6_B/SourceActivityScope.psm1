Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Assert-SourceActivityPolicy {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$PolicyPath)
    if(-not(Test-Path -LiteralPath $PolicyPath -PathType Leaf)){throw 'SOURCE_ACTIVITY_POLICY_MISSING'}
    $p=Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
    if($p.artifact -cne 'SHARNOU.H4.E3.6.3.A3_4_6_B_SOURCE_USE_ACTIVITY_SCOPE_GATE'){throw 'SOURCE_ACTIVITY_POLICY_SCHEMA_MISMATCH'}
    if($p.repository -cne 'Sharnou/Sharnou-Compiler'){throw 'SOURCE_ACTIVITY_POLICY_REPOSITORY_MISMATCH'}
    if($p.governance.owner_approval_required -ne $false -or $p.governance.owner_approval_claimed -ne $false -or $p.governance.owner_attestation_required -ne $false){throw 'SOURCE_ACTIVITY_POLICY_FABRICATED_OWNER_GATE'}
    if($p.workflow_safety.network_requests_in_a3_4_6_b_workflows -ne 0){throw 'SOURCE_ACTIVITY_POLICY_NETWORK_NOT_DISABLED'}
    if($p.workflow_safety.raw_pdf_retention_or_upload -ne $false){throw 'SOURCE_ACTIVITY_POLICY_RAW_SOURCE_RETENTION_ENABLED'}
    if($p.amd_apm.reverse_engineering_scope -cne 'EXCLUDE_AMD_APM_DERIVED_WORK_PENDING_VERIFIED_PERMISSION_OR_NEW_AUTHORITATIVE_TERMS'){throw 'AMD_SOURCE_SCOPE_NOT_EXCLUDED'}
    if($p.corpus_and_decoder.vector_count -ne 0 -or $p.corpus_and_decoder.status -cne 'NOT_FROZEN' -or $p.corpus_and_decoder.freeze_eligible -ne $false -or $p.corpus_and_decoder.decoder_implementation_authorized -ne $false){throw 'SOURCE_ACTIVITY_POLICY_CORPUS_OR_DECODER_PROMOTED'}
    return $p
}

function Assert-SourceNetworkAcquisitionDisabled {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][ValidateSet('INTEL','AMD')][string]$Authority)
    throw ("SOURCE_ACCESS_DISABLED: " + $Authority + " source acquisition is disabled by A3.4.6-B. No permission scope has been independently adjudicated. No HTTP request was made.")
}

Export-ModuleMember -Function Assert-SourceActivityPolicy,Assert-SourceNetworkAcquisitionDisabled