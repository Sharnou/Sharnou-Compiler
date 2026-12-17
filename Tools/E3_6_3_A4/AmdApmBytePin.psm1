Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:AmdAllowedHosts=@('docs.amd.com')

function Test-AmdOfficialUrl {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    $uri=$null
    if(-not [Uri]::TryCreate($Url,[UriKind]::Absolute,[ref]$uri)){return $false}
    if($uri.Scheme -cne 'https' -or $uri.Port -ne 443 -or -not [string]::IsNullOrEmpty($uri.UserInfo)){return $false}
    return ($script:AmdAllowedHosts -ccontains $uri.DnsSafeHost.ToLowerInvariant())
}
function Test-AmdSha256 {
    param([AllowNull()][string]$Value)
    if($null -eq $Value -or $Value.Length -ne 64){return $false}
    foreach($ch in $Value.ToCharArray()){$n=[int]$ch;if(($n -lt 48 -or $n -gt 57) -and ($n -lt 97 -or $n -gt 102)){return $false}}
    return $true
}
function Get-AmdSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Test-AmdPdfPayload {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][int]$StatusCode,[Parameter(Mandatory=$true)][string]$ContentType,[Parameter(Mandatory=$true)][byte[]]$Bytes)
    if($StatusCode -ne 200){return [pscustomobject]@{valid=$false;reason='HTTP_STATUS_NOT_200'}}
    $media=($ContentType -split ';',2)[0].Trim().ToLowerInvariant()
    if($media -notin @('application/pdf','application/octet-stream')){return [pscustomobject]@{valid=$false;reason='CONTENT_TYPE_NOT_PDF'}}
    if($Bytes.Length -lt 4096){return [pscustomobject]@{valid=$false;reason='PDF_PAYLOAD_TOO_SMALL'}}
    $header=[Text.Encoding]::ASCII.GetString($Bytes,0,[Math]::Min(8,$Bytes.Length))
    if(-not $header.StartsWith('%PDF-')){return [pscustomobject]@{valid=$false;reason='PDF_HEADER_MISSING'}}
    $tailLength=[Math]::Min(4096,$Bytes.Length)
    $tail=[Text.Encoding]::ASCII.GetString($Bytes,$Bytes.Length-$tailLength,$tailLength)
    if($tail.IndexOf('%%EOF',[StringComparison]::Ordinal) -lt 0){return [pscustomobject]@{valid=$false;reason='PDF_EOF_MARKER_MISSING'}}
    return [pscustomobject]@{valid=$true;reason='PDF_HEADER_AND_EOF_VALID'}
}
function Test-AmdApmRefreshManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][psobject]$Manifest)
    if($Manifest.artifact -cne 'SHARNOU.H4.E3.6.3.A4_AMD_APM_REVISION_REFRESH_AND_SOURCE_ACQUISITION' -or $Manifest.schema_version -cne '1.0.0'){throw 'A4 candidate manifest identity/version mismatch.'}
    if($Manifest.repository -cne 'Sharnou/Sharnou-Compiler' -or $Manifest.branch -cne 'audit/h4-e36-2-decoder-contract'){throw 'A4 repository/branch identity mismatch.'}
    if($Manifest.volumes.Count -ne 5 -or $Manifest.acquisition_batch.Count -ne 2){throw 'A4 must inventory five volumes and acquire only two official-page-verified candidates.'}
    $expectedIds=@('24592','24593','24594','26568','26569')
    $ids=@($Manifest.volumes|ForEach-Object{[string]$_.publication})
    if(@($ids|Select-Object -Unique).Count -ne 5 -or ((@($ids|Sort-Object) -join ',') -cne (@($expectedIds|Sort-Object) -join ','))){throw 'A4 volume publication identity set mismatch.'}
    $batchIds=@($Manifest.acquisition_batch|ForEach-Object{[string]$_.publication})
    if(@($batchIds|Select-Object -Unique).Count -ne 2 -or ((@($batchIds|Sort-Object) -join ',') -cne '24593,24594')){throw 'Only Vol2 and Vol3 are eligible for this acquisition batch.'}
    foreach($candidate in $Manifest.acquisition_batch){
        if(-not (Test-AmdOfficialUrl ([string]$candidate.pdf_url)) -or -not (Test-AmdOfficialUrl ([string]$candidate.official_page))){throw 'A4 acquisition URL/page is not on docs.amd.com HTTPS.'}
    }
    $v1=@($Manifest.volumes|Where-Object{$_.publication -eq '24592'})[0]
    $v4=@($Manifest.volumes|Where-Object{$_.publication -eq '26568'})[0]
    $v5=@($Manifest.volumes|Where-Object{$_.publication -eq '26569'})[0]
    if($v1.status -cne 'OFFICIAL_REVISION_3_24_LOCATED_CANDIDATE_3_25_UNVERIFIED' -or $v1.candidate_revision -cne '3.25' -or $v1.last_official_revision_located -cne '3.24'){throw 'Vol1 official 3.24 identity and secondary-only 3.25 candidate must remain distinct.'}
    if($v4.status -cne 'OFFICIAL_REVISION_3_26_LOCATED_CANDIDATE_3_27_UNVERIFIED' -or $v4.candidate_revision -cne '3.27' -or $v4.last_official_revision_located -cne '3.26'){throw 'Vol4 official 3.26 identity and secondary-only 3.27 candidate must remain distinct.'}
    if($v5.source_use_permission -cne 'BLOCKED_NDA_TERMS_REVIEW' -or $v5.publication -cne '26569'){throw 'Vol5 NDA source-use blocker must remain explicit.'}
    $combined=$Manifest.consolidated_publication_discovery
    if($null -eq $combined -or $combined.publication_number -cne '40332' -or $combined.revision -cne '4.09'){throw 'Official combined AMD APM 40332 Rev4.09 discovery record is missing.'}
    if($combined.combined_pdf_sha256 -ne $null -or $Manifest.prior_baseline.combined_sha256 -cne 'NOT_OBTAINED'){throw 'Combined AMD publication must not acquire a fabricated byte hash.'}
    if($combined.terms_observed.reverse_engineering_or_disassembly_prohibited_notice -ne $true -or $combined.terms_observed.no_ip_license_granted -ne $true -or $combined.terms_observed.unauthorized_copy_alter_distribution_transmission_performance_display_or_other_use_prohibited -ne $true){throw 'AMD combined-publication source-use notices are incomplete.'}
    if($combined.terms_observed.source_use_permission -cne 'NOT_ADJUDICATED' -or $Manifest.policy.source_use_permission -cne 'NOT_ADJUDICATED' -or $Manifest.policy.corpus_use_allowed -ne $false){throw 'AMD source-use/corpus permission must remain unadjudicated and blocked.'}
    if($Manifest.policy.raw_pdf_retention_or_upload -ne $false -or $Manifest.policy.canonical_source_register_modified -ne $false){throw 'A4 must not retain PDFs or mutate canonical pins.'}
    return [pscustomobject]@{valid=$true;volume_count=5;acquisition_candidate_count=2;eligible_publications=@('24593','24594')}
}
function Read-AmdPdfStream {
    param([Parameter(Mandatory=$true)][IO.Stream]$Stream,[long]$MaxBytes=41943040)
    $memory=New-Object IO.MemoryStream
    $buffer=New-Object byte[] 65536
    try{
        while(($read=$Stream.Read($buffer,0,$buffer.Length)) -gt 0){
            if(($memory.Length+$read) -gt $MaxBytes){throw 'AMD PDF response exceeds the 40 MiB in-memory limit.'}
            $memory.Write($buffer,0,$read)
        }
        return ,$memory.ToArray()
    }finally{$memory.Dispose()}
}
function Get-AmdPdfHttpClient {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    if(-not (Test-AmdOfficialUrl $Url)){throw 'Initial AMD URL is outside the official HTTPS host allowlist.'}
    Add-Type -AssemblyName System.Net.Http
    $handler=[System.Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    $handler.UseDefaultCredentials=$false
    $handler.PreAuthenticate=$false
    $client=[System.Net.Http.HttpClient]::new($handler)
    $client.Timeout=[TimeSpan]::FromSeconds(60)
    $current=$Url
    try{
        for($hop=0;$hop -le 5;$hop++){
            if(-not (Test-AmdOfficialUrl $current)){throw 'HttpClient redirect left the official AMD host allowlist.'}
            $uri=[Uri]$current
            $request=[System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,$uri)
            $request.Headers.UserAgent.ParseAdd('Sharnou-AMD-APM-Source-Audit/1.0')
            $request.Headers.Accept.ParseAdd('application/pdf')
            $response=$null
            try{
                $response=$client.SendAsync($request,[System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
                $status=[int]$response.StatusCode
                if($status -in @(301,302,303,307,308)){
                    $loc=$response.Headers.Location
                    if($null -eq $loc -or $hop -eq 5){throw 'HttpClient redirect missing or exceeds five-hop limit.'}
                    $current=([Uri]::new($uri,$loc)).AbsoluteUri
                    continue
                }
                $type=''
                if($null -ne $response.Content.Headers.ContentType){$type=$response.Content.Headers.ContentType.ToString()}
                $stream=$response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                try{$bytes=Read-AmdPdfStream -Stream $stream}finally{$stream.Dispose()}
                return [pscustomobject]@{transport='System.Net.HttpClient';status_code=$status;content_type=$type;final_url=$current;redirect_count=$hop;bytes=$bytes}
            }finally{
                if($null -ne $response){$response.Dispose()}
                $request.Dispose()
            }
        }
        throw 'HttpClient did not return a terminal response.'
    }finally{$client.Dispose();$handler.Dispose()}
}
function Get-AmdPdfHttpWebRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    if(-not (Test-AmdOfficialUrl $Url)){throw 'Initial HttpWebRequest URL is outside the official AMD host allowlist.'}
    $current=$Url
    for($hop=0;$hop -le 5;$hop++){
        if(-not (Test-AmdOfficialUrl $current)){throw 'HttpWebRequest redirect left the official AMD host allowlist.'}
        $request=[Net.HttpWebRequest]::Create([Uri]$current)
        $request.Method='GET';$request.AllowAutoRedirect=$false
        $request.Timeout=60000;$request.ReadWriteTimeout=60000
        $request.UserAgent='Sharnou-AMD-APM-Source-Audit/1.0';$request.Accept='application/pdf'
        $response=$null
        try{$response=[Net.HttpWebResponse]$request.GetResponse()}
        catch [Net.WebException]{
            if($null -ne $_.Exception.Response){$response=[Net.HttpWebResponse]$_.Exception.Response}
            else{return [pscustomobject]@{transport='System.Net.HttpWebRequest';status_code=0;content_type='';final_url=$current;redirect_count=$hop;bytes=@();transport_error=$_.Exception.Status.ToString()}}
        }
        try{
            $status=[int]$response.StatusCode
            if($status -in @(301,302,303,307,308)){
                $loc=$response.Headers['Location']
                if([string]::IsNullOrWhiteSpace($loc) -or $hop -eq 5){throw 'HttpWebRequest redirect missing or exceeds five-hop limit.'}
                $current=([Uri]::new([Uri]$current,$loc)).AbsoluteUri
                continue
            }
            $stream=$response.GetResponseStream()
            try{$bytes=Read-AmdPdfStream -Stream $stream}finally{$stream.Dispose()}
            return [pscustomobject]@{transport='System.Net.HttpWebRequest';status_code=$status;content_type=$response.ContentType;final_url=$current;redirect_count=$hop;bytes=$bytes}
        }finally{if($null -ne $response){$response.Dispose()}}
    }
    throw 'HttpWebRequest did not return a terminal response.'
}
function Merge-AmdEvidenceRecord {
    param([System.Collections.IDictionary]$Base,[AllowNull()][System.Collections.IDictionary]$Additional,[AllowNull()][System.Collections.IDictionary]$Extra)
    $merged=[ordered]@{}
    foreach($key in $Base.Keys){$merged[$key]=$Base[$key]}
    if($null -ne $Additional){foreach($key in $Additional.Keys){$merged[$key]=$Additional[$key]}}
    if($null -ne $Extra){foreach($key in $Extra.Keys){$merged[$key]=$Extra[$key]}}
    return [pscustomobject]$merged
}
function Invoke-AmdApmDualPin {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][pscustomobject]$Candidate)
    $base=[ordered]@{
        volume=[int]$Candidate.volume;publication=[string]$Candidate.publication;title=[string]$Candidate.title
        revision=[string]$Candidate.revision;release_date=[string]$Candidate.release_date
        official_page=[string]$Candidate.official_page;requested_pdf_url=[string]$Candidate.pdf_url
        source_use_permission='NOT_ADJUDICATED';revision_history_adjudicated=$false
        errata_impact_adjudicated=$false;corpus_use_allowed=$false
    }
    if(-not(Test-AmdOfficialUrl ([string]$Candidate.pdf_url))){return (Merge-AmdEvidenceRecord $base $null ([ordered]@{status='BLOCKED_UNAPPROVED_URL';reason='PDF URL is outside docs.amd.com HTTPS.'}))}
    try{$first=Get-AmdPdfHttpClient -Url ([string]$Candidate.pdf_url)}
    catch{return (Merge-AmdEvidenceRecord $base $null ([ordered]@{status='BLOCKED_FIRST_TRANSPORT_ERROR';reason=$_.Exception.Message}))}
    try{$second=Get-AmdPdfHttpWebRequest -Url ([string]$Candidate.pdf_url)}
    catch{return (Merge-AmdEvidenceRecord $base ([ordered]@{first_status_code=$first.status_code;first_final_url=$first.final_url}) ([ordered]@{status='BLOCKED_SECOND_TRANSPORT_ERROR';reason=$_.Exception.Message}))}
    $firstCheck=Test-AmdPdfPayload -StatusCode $first.status_code -ContentType $first.content_type -Bytes ([byte[]]$first.bytes)
    $secondCheck=Test-AmdPdfPayload -StatusCode $second.status_code -ContentType $second.content_type -Bytes ([byte[]]$second.bytes)
    $common=[ordered]@{
        first_transport=$first.transport;second_transport=$second.transport
        first_status_code=[int]$first.status_code;second_status_code=[int]$second.status_code
        first_content_type=$first.content_type;second_content_type=$second.content_type
        first_final_url=$first.final_url;second_final_url=$second.final_url
        first_redirect_count=$first.redirect_count;second_redirect_count=$second.redirect_count
        first_byte_length=[int64]$first.bytes.Length;second_byte_length=[int64]$second.bytes.Length
        first_pdf_validation=$firstCheck.reason;second_pdf_validation=$secondCheck.reason
    }
    if(-not $firstCheck.valid -or -not $secondCheck.valid){
        $status='BLOCKED_RESPONSE_NOT_VALID_PDF'
        if($first.status_code -eq 403 -or $second.status_code -eq 403){$status='BLOCKED_HTTP_403'}
        return (Merge-AmdEvidenceRecord $base $common ([ordered]@{status=$status;reason=('first='+$firstCheck.reason+'; second='+$secondCheck.reason)}))
    }
    $hash1=Get-AmdSha256 -Bytes ([byte[]]$first.bytes);$hash2=Get-AmdSha256 -Bytes ([byte[]]$second.bytes)
    if($first.bytes.Length -ne $second.bytes.Length -or $hash1 -cne $hash2){
        return (Merge-AmdEvidenceRecord $base $common ([ordered]@{status='BLOCKED_INDEPENDENT_BYTE_MISMATCH';first_sha256=$hash1;second_sha256=$hash2;reason='Independent AMD transports returned different bytes.'}))
    }
    return (Merge-AmdEvidenceRecord $base $common ([ordered]@{status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';byte_length=[int64]$first.bytes.Length;sha256=$hash1;first_sha256=$hash1;second_sha256=$hash2;raw_pdf_retained_or_uploaded=$false;note='Exact bytes only; revision history, errata, use terms and corpus eligibility are separate gates.'}))
}
function Test-AmdApmEvidenceManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][psobject]$Manifest,[Parameter(Mandatory=$true)][string]$ExpectedHead,[Parameter(Mandatory=$true)][string]$ExpectedRunId)
    if($Manifest.schema -cne 'SHARNOU.AMD_APM_PER_VOLUME_BYTE_PIN_EVIDENCE' -or $Manifest.schema_version -cne '1.0.0'){throw 'AMD evidence schema mismatch.'}
    if($Manifest.repository -cne 'Sharnou/Sharnou-Compiler' -or $Manifest.branch -cne 'audit/h4-e36-2-decoder-contract'){throw 'AMD repository/branch mismatch.'}
    if($Manifest.source_head_sha -cne $ExpectedHead -or [string]$Manifest.source_workflow_run_id -cne $ExpectedRunId){throw 'AMD exact-head/run binding mismatch.'}
    if($Manifest.first_transport -cne 'System.Net.HttpClient' -or $Manifest.second_transport -cne 'System.Net.HttpWebRequest'){throw 'AMD transport pair mismatch.'}
    if($Manifest.raw_pdf_retained_or_uploaded -ne $false -or $Manifest.canonical_source_register_modified -ne $false -or $Manifest.corpus_use_allowed -ne $false){throw 'AMD acquisition cannot retain PDFs, mutate canonical pins or grant corpus permission.'}
    $expected=@('24593','24594');$rows=@($Manifest.results)
    if($rows.Count -ne 2 -or [int]$Manifest.candidate_count -ne 2){throw 'AMD evidence must contain exactly two rows.'}
    $ids=@($rows|ForEach-Object{[string]$_.publication})
    if(@($ids|Select-Object -Unique).Count -ne 2 -or ((@($ids|Sort-Object) -join ',') -cne (@($expected|Sort-Object) -join ','))){throw 'AMD publication IDs missing or duplicated.'}
    $pinned=0;$blocked=0
    foreach($row in $rows){
        if([string]$row.first_transport -cne 'System.Net.HttpClient' -or [string]$row.second_transport -cne 'System.Net.HttpWebRequest'){throw ('AMD row transport provenance mismatch: '+$row.publication+'.')}
        if($row.source_use_permission -cne 'NOT_ADJUDICATED' -or $row.corpus_use_allowed -ne $false){throw 'AMD source-use/corpus gate was promoted.'}
        foreach($field in @('requested_pdf_url','first_final_url','second_final_url')){
            if($row.PSObject.Properties.Name -contains $field){if(-not(Test-AmdOfficialUrl ([string]$row.$field))){throw ('AMD final URL is not allowlisted: '+$field)}}
        }
        if($row.status -ceq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'){
            $pinned++
            if($row.first_transport -cne 'System.Net.HttpClient' -or $row.second_transport -cne 'System.Net.HttpWebRequest'){throw 'AMD pin transport pair mismatch.'}
            if([string]$row.first_status_code -ne '200' -or [string]$row.second_status_code -ne '200'){throw 'AMD pin lacks two HTTP 200 responses.'}
            if(-not(Test-AmdSha256 ([string]$row.sha256)) -or $row.first_sha256 -cne $row.sha256 -or $row.second_sha256 -cne $row.sha256){throw 'AMD SHA-256 mismatch.'}
            if([int64]$row.byte_length -le 4096 -or [int64]$row.first_byte_length -ne [int64]$row.byte_length -or [int64]$row.second_byte_length -ne [int64]$row.byte_length){throw 'AMD byte length mismatch.'}
            if([string]$row.first_content_type -notmatch '^application/(pdf|octet-stream)' -or [string]$row.second_content_type -notmatch '^application/(pdf|octet-stream)'){throw 'AMD response content type is invalid.'}
        }else{$blocked++;if([string]$row.status -notmatch '^BLOCKED_'){throw 'Unknown AMD blocker status.'}}
    }
    if([int]$Manifest.byte_pinned_count -ne $pinned -or [int]$Manifest.blocked_count -ne $blocked){throw 'AMD aggregate count mismatch.'}
    $status=if($blocked -eq 0){'ALL_CANDIDATE_BYTES_PINNED'}else{'PARTIAL'}
    if($Manifest.status -cne $status){throw 'AMD aggregate status mismatch.'}
    return [pscustomobject]@{valid=$true;candidate_count=2;byte_pinned_count=$pinned;blocked_count=$blocked;status=$status}
}
Export-ModuleMember -Function Test-AmdOfficialUrl,Test-AmdSha256,Get-AmdSha256,Test-AmdPdfPayload,Test-AmdApmRefreshManifest,Invoke-AmdApmDualPin,Test-AmdApmEvidenceManifest
