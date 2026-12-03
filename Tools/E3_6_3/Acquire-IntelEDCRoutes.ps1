[CmdletBinding()]
param([Parameter(Mandatory=$true)][string] $OutputPath)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module -Name (Join-Path $PSScriptRoot 'IntelEDCRouteResolution.psm1') -Force -ErrorAction Stop

$head=(& git rev-parse --verify HEAD 2>$null)
if($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($head)){throw 'Cannot resolve exact checked-out Git HEAD.'}
$head=$head.Trim()
$expected=[string]$env:GITHUB_SHA
if(-not [string]::IsNullOrWhiteSpace($expected) -and -not [string]::Equals($head,$expected,[StringComparison]::OrdinalIgnoreCase)){throw "GITHUB_SHA mismatch: $expected != $head"}

$candidates=@(Get-IntelEDCRouteCandidates)
if($candidates.Count -ne 10){throw "Expected 10 permitted public route candidates; found $($candidates.Count)."}
$results=New-Object 'System.Collections.Generic.List[object]'
foreach($candidate in $candidates){
    Write-Host ("Route audit: {0} ({1})" -f $candidate.document_id,$candidate.route_kind)
    try{
        $first=Get-IntelHttpClientBytes -Url $candidate.url
        $second=Get-IntelHttpWebRequestBytes -Url $candidate.url
        $result=ConvertTo-IntelRouteResult -Candidate $candidate -First $first -Second $second
    }catch{
        $result=[pscustomobject][ordered]@{document_id=[string]$candidate.document_id;candidate_route=[string]$candidate.url;route_kind=[string]$candidate.route_kind;status='ROUTE_RETRIEVAL_ERROR';reason=$_.Exception.Message;first_http_status=$null;second_http_status=$null;first_sha256=$null;second_sha256=$null;independent_match=$false}
    }
    $results.Add($result)
    Write-Host ("{0}: {1}" -f $candidate.document_id,$result.status)
}
$confidential=[pscustomobject][ordered]@{document_id='631123';status='INTEL_CONFIDENTIAL_HARD_BLOCK';route_access_attempted=$false;reason='Official EDC classification is Intel Confidential. No fetch, download, access-control bypass, hash claim or corpus derivation was attempted.'}
$unlocated=@('332689','334663','338025','613537','615213','714069','714071','914196','917802') | ForEach-Object {
    [pscustomobject][ordered]@{document_id=$_;status='NO_PUBLIC_EDC_PAGE_ROUTE_CONFIRMED_IN_DISCOVERY_PASS';route_access_attempted=$false;reason='No verified public EDC HTML route was found in this discovery pass. The earlier HTTP 403 remains only an observed response; confidentiality is not inferred.'}
}
$verifiedPages = @($results | Where-Object {
    ($_.PSObject.Properties.Name -contains 'independent_semantic_match') -and $_.independent_semantic_match -eq $true
}).Count
$directPins = @($results | Where-Object {
    $_.status -eq 'PUBLIC_DIRECT_PDF_ROUTE_BYTE_IDENTITY_REVERIFIED'
}).Count
foreach ($routeResult in $results) {
    if ($routeResult.PSObject.Properties.Name -contains 'direct_pdf_byte_results') {
        $directPins += @($routeResult.direct_pdf_byte_results | Where-Object { $_.status -eq 'PASS' }).Count
    }
}
$unresolved = @($results | Where-Object {
    $pageVerified = ($_.PSObject.Properties.Name -contains 'independent_semantic_match') -and $_.independent_semantic_match -eq $true
    -not $pageVerified -and $_.status -ne 'PUBLIC_DIRECT_PDF_ROUTE_BYTE_IDENTITY_REVERIFIED'
}).Count
$manifest=[pscustomobject][ordered]@{
    schema='SHARNOU.INTEL_EDC_PUBLIC_ROUTE_RESOLUTION';schema_version='1.0.0';status=if($unresolved -eq 0 -and $unlocated.Count -eq 0){'PASS'}else{'PARTIAL'}
    repository='Sharnou/Sharnou-Compiler';branch=[string]$env:GITHUB_REF_NAME;head_sha=$head;workflow_run_id=[string]$env:GITHUB_RUN_ID;workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    retrieval_policy='Unauthenticated GET only. Cookies, default credentials, preauthentication and login redirects are not used. Only official edc.intel.com and cdrdv2-public.intel.com hosts are accepted. Redirects leaving these hosts fail closed.'
    data_policy='HTML/PDF bytes are held in memory only. Only byte length, SHA-256 and metadata are emitted; no HTML or PDF bytes are written to disk or uploaded.'
    candidate_count=$candidates.Count;public_html_verified_count=$verifiedPages;public_direct_pdf_byte_pin_count=$directPins;route_unresolved_count=$unresolved
    confidential_hard_block=$confidential;candidates_without_public_route=@($unlocated);route_results=@($results.ToArray())
    source_set_note='A public HTML route or Download as PDF UI is not equivalent to a byte-pinned PDF. Any document without a directly resolved PDF endpoint stays outside the byte-pin PASS count.'
    captured_utc=[DateTime]::UtcNow.ToString('o')
}
$json=$manifest | ConvertTo-Json -Depth 12
$encoding=New-Object System.Text.UTF8Encoding($false)
$directory=Split-Path -Parent $OutputPath
if(-not [string]::IsNullOrWhiteSpace($directory) -and -not (Test-Path -LiteralPath $directory)){New-Item -ItemType Directory -Path $directory -Force | Out-Null}
[IO.File]::WriteAllText($OutputPath,($json+[Environment]::NewLine),$encoding)
Write-Host ("Route ledger complete: {0} public HTML confirmed, {1} direct PDF byte identity verified, {2} route records unresolved." -f $verifiedPages,$directPins,$unresolved)
