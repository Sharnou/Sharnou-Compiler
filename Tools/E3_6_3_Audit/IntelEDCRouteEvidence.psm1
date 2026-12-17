Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
function Assert-IntelEvidenceCondition { param([bool]$Condition,[string]$Message); if (-not $Condition) { throw $Message } }
function Test-IntelEvidenceHash { param([AllowNull()][string]$Value); return ($Value -cmatch '^[0-9a-f]{64}$') }
function Test-IntelEvidenceUrl {
    param([AllowNull()][string]$Value)
    $uri=$null
    if (-not [Uri]::TryCreate($Value,[UriKind]::Absolute,[ref]$uri)) { return $false }
    return ($uri.Scheme -eq 'https' -and $uri.Host -in @('edc.intel.com','cdrdv2-public.intel.com') -and [string]::IsNullOrEmpty($uri.UserInfo))
}
function ConvertTo-IntelRouteEvidenceReconciliation {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Manifest,[Parameter(Mandatory=$true)]$SourceRegister,[Parameter(Mandatory=$true)][string]$ExpectedHead,[Parameter(Mandatory=$true)][string]$ExpectedRunId)
    Assert-IntelEvidenceCondition ($Manifest.schema -eq 'SHARNOU.INTEL_EDC_PUBLIC_ROUTE_RESOLUTION') 'Unexpected route-evidence schema.'
    Assert-IntelEvidenceCondition ($Manifest.schema_version -eq '1.0.0' -and $Manifest.status -eq 'PARTIAL') 'Unsupported schema or invalid partial-status preservation.'
    Assert-IntelEvidenceCondition ($Manifest.repository -eq 'Sharnou/Sharnou-Compiler' -and $Manifest.branch -eq 'audit/h4-e36-2-decoder-contract') 'Route artifact repository or branch mismatch.'
    Assert-IntelEvidenceCondition ($Manifest.head_sha -eq $ExpectedHead -and [string]$Manifest.workflow_run_id -eq $ExpectedRunId) 'Route artifact source identity mismatch.'
    Assert-IntelEvidenceCondition ([int]$Manifest.candidate_count -eq 10 -and [int]$Manifest.public_html_verified_count -eq 9 -and [int]$Manifest.public_direct_pdf_byte_pin_count -eq 4 -and [int]$Manifest.route_unresolved_count -eq 1) 'Route artifact aggregate counts mismatch.'

    $routeIds=@('341079','740518','772415','793902','820922','827538','835486','843306','869992','636674')
    $pageIds=@('341079','740518','772415','793902','820922','827538','835486','843306','869992')
    $pinIds=@('341079','740518','827538','869992')
    $noPdfIds=@('772415','793902','820922','835486','843306')
    $unlocatedIdsExpected=@('332689','334663','338025','613537','615213','714069','714071','914196','917802')
    $blockedIdsExpected=@('332689','334663','338025','341079','613537','615213','631123','636674','714069','714071','740518','772415','793902','820922','827538','835486','843306','869992','914196','917802')

    $routes=@($Manifest.route_results)
    Assert-IntelEvidenceCondition ($routes.Count -eq 10) 'Expected ten route results.'
    $ids=@($routes | ForEach-Object { [string]$_.document_id })
    Assert-IntelEvidenceCondition ((@($ids | Sort-Object -Unique) -join ',') -eq (@($routeIds | Sort-Object -Unique) -join ',')) 'Route IDs are missing, duplicated or unexpected.'

    $pages=@($routes | Where-Object { ($_.PSObject.Properties.Name -contains 'independent_semantic_match') -and $_.independent_semantic_match -eq $true })
    $actualPageIds=@($pages | ForEach-Object { [string]$_.document_id })
    Assert-IntelEvidenceCondition ((@($actualPageIds | Sort-Object -Unique) -join ',') -eq (@($pageIds | Sort-Object -Unique) -join ',')) 'The nine independently verified public EDC pages do not match the expected IDs.'
    foreach($page in $pages) {
        Assert-IntelEvidenceCondition ($page.first_page_signals.verified_public_page -eq $true -and $page.second_page_signals.verified_public_page -eq $true) ("Page identity signals failed: " + $page.document_id)
        Assert-IntelEvidenceCondition ($page.raw_html_retained_or_uploaded -eq $false) ("Raw HTML retention is not permitted: " + $page.document_id)
        Assert-IntelEvidenceCondition (Test-IntelEvidenceUrl ([string]$page.candidate_route)) ("Unapproved EDC page host: " + $page.document_id)
    }

    $pdfPasses=New-Object 'System.Collections.Generic.List[object]'
    foreach($route in $routes) {
        if($route.PSObject.Properties.Name -contains 'direct_pdf_byte_results') {
            foreach($pdf in @($route.direct_pdf_byte_results)) {
                if($null -ne $pdf -and $pdf.status -eq 'PASS') {
                    Assert-IntelEvidenceCondition ($pdf.independent_match -eq $true -and [string]$pdf.document_id -eq [string]$route.document_id) 'PDF result is not independently bound to its route document.'
                    Assert-IntelEvidenceCondition ([int]$pdf.first_http_status -eq 200 -and [int]$pdf.second_http_status -eq 200) 'Both PDF responses must be HTTP 200.'
                    Assert-IntelEvidenceCondition ([string]$pdf.first_content_type -eq 'application/pdf' -and [string]$pdf.second_content_type -eq 'application/pdf') 'Both PDF responses must be application/pdf.'
                    Assert-IntelEvidenceCondition ([string]$pdf.first_transport -eq 'System.Net.HttpClient' -and [string]$pdf.second_transport -eq 'System.Net.HttpWebRequest') 'Independent transport identities mismatch.'
                    Assert-IntelEvidenceCondition (Test-IntelEvidenceHash ([string]$pdf.sha256)) 'Malformed PDF SHA-256.'
                    Assert-IntelEvidenceCondition ([string]$pdf.first_sha256 -ceq [string]$pdf.sha256 -and [string]$pdf.second_sha256 -ceq [string]$pdf.sha256) 'PDF SHA-256 values differ.'
                    Assert-IntelEvidenceCondition ([int64]$pdf.first_byte_length -gt 4096 -and [int64]$pdf.second_byte_length -eq [int64]$pdf.first_byte_length -and [int64]$pdf.byte_length -eq [int64]$pdf.first_byte_length) 'PDF byte lengths differ or are invalid.'
                    Assert-IntelEvidenceCondition (Test-IntelEvidenceUrl ([string]$pdf.requested_url)) 'PDF URL host is not approved.'
                    $firstOk=Test-IntelEvidenceUrl ([string]$pdf.first_final_url)
                    $secondOk=Test-IntelEvidenceUrl ([string]$pdf.second_final_url)
                    Assert-IntelEvidenceCondition ($firstOk -and $secondOk) 'PDF redirect left approved Intel HTTPS hosts.'
                    $pdfPasses.Add($pdf)
                }
            }
        }
    }
    $actualPinIds=@($pdfPasses | ForEach-Object { [string]$_.document_id })
    Assert-IntelEvidenceCondition ($pdfPasses.Count -eq 4 -and ((@($actualPinIds | Sort-Object -Unique) -join ',') -eq (@($pinIds | Sort-Object -Unique) -join ','))) 'The four PDF byte matches do not match the observed document IDs.'

    foreach($id in $noPdfIds) {
        $entry=@($routes | Where-Object { [string]$_.document_id -eq $id })
        Assert-IntelEvidenceCondition ($entry.Count -eq 1 -and $entry[0].status -eq 'PUBLIC_EDC_PAGE_VERIFIED_PDF_ENDPOINT_NOT_EXPOSED') ("Page-only evidence was incorrectly upgraded for " + $id)
        Assert-IntelEvidenceCondition (@($entry[0].direct_pdf_byte_results).Count -eq 0) ("An unexposed PDF endpoint was guessed for " + $id)
    }
    $direct=@($routes | Where-Object { [string]$_.document_id -eq '636674' })
    Assert-IntelEvidenceCondition ($direct.Count -eq 1 -and $direct[0].status -eq 'DIRECT_PDF_ROUTE_NOT_BYTE_PINNED') 'Historical direct-PDF document 636674 must remain unpinned.'
    Assert-IntelEvidenceCondition ($direct[0].revision_currency -eq 'NOT_ADJUDICATED' -and $direct[0].independent_match -eq $false) 'Historical route cannot claim current revision or independent match.'
    Assert-IntelEvidenceCondition (($direct[0].PSObject.Properties.Name -notcontains 'sha256') -and ($direct[0].PSObject.Properties.Name -notcontains 'byte_length')) 'Unpinned document cannot claim a canonical digest or byte length.'

    $unlocated=@($Manifest.candidates_without_public_route)
    $actualUnlocated=@($unlocated | ForEach-Object { [string]$_.document_id })
    Assert-IntelEvidenceCondition ($unlocated.Count -eq 9 -and ((@($actualUnlocated | Sort-Object -Unique) -join ',') -eq (@($unlocatedIdsExpected | Sort-Object -Unique) -join ','))) 'No-public-route candidate inventory mismatch.'
    foreach($item in $unlocated) {
        Assert-IntelEvidenceCondition ($item.status -eq 'NO_PUBLIC_EDC_PAGE_ROUTE_CONFIRMED_IN_DISCOVERY_PASS' -and $item.route_access_attempted -eq $false) ("Unlocated candidate was misclassified or fetched: " + $item.document_id)
    }
    $conf=$Manifest.confidential_hard_block
    Assert-IntelEvidenceCondition ([string]$conf.document_id -eq '631123' -and $conf.status -eq 'INTEL_CONFIDENTIAL_HARD_BLOCK' -and $conf.route_access_attempted -eq $false) 'Confidential document 631123 must remain unaccessed and blocked.'

    $discovery=$SourceRegister.intel.specification_update_discovery
    Assert-IntelEvidenceCondition ($null -ne $discovery) 'Canonical source register lacks the specification-update ledger.'
    $current=$discovery.current_result
    Assert-IntelEvidenceCondition ([int]$current.expected_candidate_count -eq 35 -and [int]$current.candidate_pinned_total -eq 15) 'Canonical numeric source baseline changed; manual re-audit required.'
    Assert-IntelEvidenceCondition ([int]$current.full_46_document_inventory_pinned -eq 26 -and [int]$current.full_46_document_inventory_blocked -eq 20) 'Canonical overall source baseline changed; manual re-audit required.'
    $blocked=@($discovery.blocked_candidates)
    $blockedIds=@($blocked | ForEach-Object { [string]$_.document_id })
    Assert-IntelEvidenceCondition ($blocked.Count -eq 20 -and ((@($blockedIds | Sort-Object -Unique) -join ',') -eq (@($blockedIdsExpected | Sort-Object -Unique) -join ','))) 'Canonical blocked-candidate identity set changed.'
    $alreadyPinned=@($discovery.original_seed_pins + $discovery.additional_successful_byte_pins | ForEach-Object { [string]$_.document_id })
    foreach($id in $pinIds) {
        Assert-IntelEvidenceCondition ($blockedIds -contains $id -and $alreadyPinned -notcontains $id) ("Route source is missing from the previous blocker ledger or duplicates an existing pin: " + $id)
    }

    $overlay=New-Object 'System.Collections.Generic.List[object]'
    foreach($pdf in $pdfPasses) {
        $route=@($routes | Where-Object { [string]$_.document_id -eq [string]$pdf.document_id })[0]
        $overlay.Add([pscustomobject][ordered]@{
            document_id=[string]$pdf.document_id;route_page_url=[string]$route.candidate_route;pdf_url=[string]$pdf.requested_url
            byte_length=[int64]$pdf.byte_length;sha256=[string]$pdf.sha256
            first_transport=[string]$pdf.first_transport;second_transport=[string]$pdf.second_transport
            independent_byte_match=$true;revision='NOT_ADJUDICATED';publication_date='NOT_ADJUDICATED'
            cover_revision_audit='NOT_RUN';errata_impact_audit='NOT_RUN';canonical_register_integration='PENDING'
            status='BYTE_IDENTITY_REVERIFIED_REVISION_NOT_ADJUDICATED'
        })
    }
    [pscustomobject][ordered]@{
        schema='SHARNOU.INTEL_EDC_ROUTE_EVIDENCE_RECONCILIATION';schema_version='1.0.0';status='PASS';source_set_status='PARTIAL'
        repository='Sharnou/Sharnou-Compiler';source_branch=[string]$Manifest.branch;source_head_sha=[string]$Manifest.head_sha
        source_workflow_run_id=[string]$Manifest.workflow_run_id;source_workflow_attempt=[string]$Manifest.workflow_run_attempt
        source_artifact_id=15720895110;source_artifact_sha256='bbbc503b33c26d0eb8191887b588e7847a5d9ecf25e2315b5703c6841b93c85e'
        candidate_route_count=10;verified_public_html_page_count=9;pdf_byte_identity_match_count=4
        verified_pages_without_pdf_endpoint_count=5;direct_pdf_route_not_pinned_count=1
        candidates_without_public_page_route_count=9;confidential_hard_block_count=1
        source_register_blocked_candidate_count_before_integration=20;source_register_numeric_pins_before_integration=15
        source_register_total_pins_before_integration=26;route_byte_pin_overlay_count=$overlay.Count
        route_byte_pin_overlay=@($overlay.ToArray());canonical_source_register_modified=$false
        revision_and_errata_adjudication_complete=$false;corpus_vectors_derived=$false;corpus_frozen=$false
        decoder_implementation_started=$false;physical_read_qualification_run=$false
        note='PASS means the immutable route artifact reconciled without contradictions. It does not promote the four route-byte identities into canonical pin totals; revision, cover, errata and catalog completeness remain separate gates.'
        reconciled_utc=[DateTime]::UtcNow.ToString('o')
    }
}
Export-ModuleMember -Function ConvertTo-IntelRouteEvidenceReconciliation, Test-IntelEvidenceUrl, Test-IntelEvidenceHash