[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module -Name (Join-Path $PSScriptRoot '..\IntelEDCRouteEvidence.psm1') -Force -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
function Copy-Object($Value){return ($Value|ConvertTo-Json -Depth 30|ConvertFrom-Json)}
function New-PdfPass([string]$Id){
    $hash='a'*64
    [pscustomobject][ordered]@{
        document_id=$Id;requested_url=('https://cdrdv2-public.intel.com/'+$Id+'/specification-update.pdf')
        first_http_status=200;first_content_type='application/pdf';first_final_url=('https://cdrdv2-public.intel.com/'+$Id+'/specification-update.pdf')
        first_transport='System.Net.HttpClient';first_byte_length=6000;first_sha256=$hash
        second_http_status=200;second_content_type='application/pdf';second_final_url=('https://cdrdv2-public.intel.com/'+$Id+'/specification-update.pdf')
        second_transport='System.Net.HttpWebRequest';second_byte_length=6000;second_sha256=$hash
        independent_match=$true;status='PASS';sha256=$hash;byte_length=6000;reason='Synthetic test evidence.'
    }
}
function New-Sample{
    $pinIds=@('341079','740518','827538','869992')
    $pageIds=@('341079','740518','772415','793902','820922','827538','835486','843306','869992')
    $routes=New-Object 'System.Collections.Generic.List[object]'
    foreach($id in $pageIds){
        $pdf=@();$status='PUBLIC_EDC_PAGE_VERIFIED_PDF_ENDPOINT_NOT_EXPOSED'
        if($pinIds -contains $id){$pdf=@(New-PdfPass $id);$status='PUBLIC_EDC_PAGE_AND_PDF_BYTE_IDENTITY_REVERIFIED'}
        $signals=[pscustomobject]@{verified_public_page=$true}
        $routes.Add([pscustomobject][ordered]@{
            document_id=$id;candidate_route=('https://edc.intel.com/content/public/'+$id+'/specification-update/')
            route_kind='PUBLIC_EDC_HTML';status=$status;independent_semantic_match=$true
            first_page_signals=$signals;second_page_signals=$signals;raw_html_retained_or_uploaded=$false;direct_pdf_byte_results=$pdf
        })
    }
    $routes.Add([pscustomobject][ordered]@{
        document_id='636674';candidate_route='https://cdrdv2-public.intel.com/636674/historical.pdf'
        route_kind='DIRECT_PUBLIC_CDN_PDF';status='DIRECT_PDF_ROUTE_NOT_BYTE_PINNED'
        direct_pdf_byte_identity=[pscustomobject]@{status='BLOCKED_HTTP_STATUS';independent_match=$false}
        independent_match=$false;revision_currency='NOT_ADJUDICATED'
    })
    $unlocatedIds=@('332689','334663','338025','613537','615213','714069','714071','914196','917802')
    $unlocated=@($unlocatedIds|ForEach-Object{[pscustomobject]@{document_id=$_;status='NO_PUBLIC_EDC_PAGE_ROUTE_CONFIRMED_IN_DISCOVERY_PASS';route_access_attempted=$false}})
    $blockedIds=@('332689','334663','338025','341079','613537','615213','631123','636674','714069','714071','740518','772415','793902','820922','827538','835486','843306','869992','914196','917802')
    $blocked=@($blockedIds|ForEach-Object{[pscustomobject]@{document_id=$_;status='BLOCKED_HTTP_403'}})
    $existing=@();for($i=0;$i -lt 15;$i++){$existing += [pscustomobject]@{document_id=('PIN'+$i)}}
    $register=[pscustomobject]@{intel=[pscustomobject]@{specification_update_discovery=[pscustomobject]@{
        current_result=[pscustomobject]@{expected_candidate_count=35;candidate_pinned_total=15;full_46_document_inventory_pinned=26;full_46_document_inventory_blocked=20}
        blocked_candidates=$blocked;original_seed_pins=$existing[0..2];additional_successful_byte_pins=$existing[3..14]
    }}}
    $manifest=[pscustomobject][ordered]@{
        schema='SHARNOU.INTEL_EDC_PUBLIC_ROUTE_RESOLUTION';schema_version='1.0.0';status='PARTIAL'
        repository='Sharnou/Sharnou-Compiler';branch='audit/h4-e36-2-decoder-contract'
        head_sha='d9e63fee5750f4cc25394a831423c03c0e634eb1';workflow_run_id='47105806491';workflow_run_attempt='1'
        candidate_count=10;public_html_verified_count=9;public_direct_pdf_byte_pin_count=4;route_unresolved_count=1
        route_results=@($routes.ToArray());candidates_without_public_route=$unlocated
        confidential_hard_block=[pscustomobject]@{document_id='631123';status='INTEL_CONFIDENTIAL_HARD_BLOCK';route_access_attempted=$false}
    }
    [pscustomobject]@{Manifest=$manifest;Register=$register}
}
$sample=New-Sample
$head='d9e63fee5750f4cc25394a831423c03c0e634eb1'
$run='47105806491'
$summary=ConvertTo-IntelRouteEvidenceReconciliation -Manifest $sample.Manifest -SourceRegister $sample.Register -ExpectedHead $head -ExpectedRunId $run
Assert-True ($summary.status -eq 'PASS') 'valid artifact reconciles'
Assert-True ($summary.source_set_status -eq 'PARTIAL') 'partial source scope stays partial'
Assert-True ($summary.route_byte_pin_overlay_count -eq 4) 'four route byte identities are provisional overlay rows'
Assert-True ($summary.canonical_source_register_modified -eq $false) 'canonical register is not mutated'
Assert-True ($summary.revision_and_errata_adjudication_complete -eq $false) 'route pinning does not imply revision or errata closure'

$bad=Copy-Object $sample.Manifest;$bad.head_sha='0'*40
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'wrong artifact head rejected'
$bad=Copy-Object $sample.Manifest;$bad.workflow_run_id='1'
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'wrong artifact run rejected'
$bad=Copy-Object $sample.Manifest;$bad.status='PASS'
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'partial evidence cannot be promoted'
$bad=Copy-Object $sample.Manifest;$bad.route_results+= $bad.route_results[0]
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'duplicate route record rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].second_sha256='b'*64
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'independent SHA-256 mismatch rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].second_byte_length=6001
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'independent byte-length mismatch rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].requested_url='https://example.com/fake.pdf'
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'unapproved PDF host rejected'
$bad=Copy-Object $sample.Manifest;$bad.candidates_without_public_route=@($bad.candidates_without_public_route|Where-Object{$_.document_id -ne '332689'})
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'missing no-public-route row rejected'
$bad=Copy-Object $sample.Manifest;$bad.confidential_hard_block.route_access_attempted=$true
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'confidential source access rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].raw_html_retained_or_uploaded=$true
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'raw HTML retention rejected'
$bad=Copy-Object $sample.Register;$bad.intel.specification_update_discovery.blocked_candidates=@($bad.intel.specification_update_discovery.blocked_candidates|Where-Object{$_.document_id -ne '740518'})
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $sample.Manifest $bad $head $run} 'changed blocker ledger rejected'
$bad=Copy-Object $sample.Manifest;$bad.confidential_hard_block.document_id='740518'
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'wrong confidential document identity rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].first_sha256='z'*64
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'malformed SHA-256 rejected'
$bad=Copy-Object $sample.Manifest;$bad.public_direct_pdf_byte_pin_count=3
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'pin count mismatch rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].first_http_status=403
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'non-200 PDF response rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].direct_pdf_byte_results[0].independent_match=$false
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'false independent-match claim rejected'
$bad=Copy-Object $sample.Manifest;$bad.route_results[0].candidate_route='https://example.com/341079'
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'unapproved EDC page host rejected'
$bad=Copy-Object $sample.Register;$bad.intel.specification_update_discovery.current_result.candidate_pinned_total=19
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $sample.Manifest $bad $head $run} 'unreviewed source count change rejected'
$bad=Copy-Object $sample.Manifest;Add-Member -InputObject $bad.route_results[9] -NotePropertyName sha256 -NotePropertyValue ('a'*64)
Assert-Rejects {ConvertTo-IntelRouteEvidenceReconciliation $bad $sample.Register $head $run} 'failed direct-PDF route cannot claim SHA-256'
if($script:passed -ne 24){throw ('Expected 24 assertions; completed '+$script:passed+'.')}
Write-Host ('Intel EDC route evidence tests: '+$script:passed+'/24 PASS')