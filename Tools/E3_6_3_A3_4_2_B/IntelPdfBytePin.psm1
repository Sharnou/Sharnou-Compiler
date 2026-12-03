Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:IntelHosts = @('www.intel.com','www.intel.in','cdrdv2-public.intel.com','edc.intel.com')

function Test-IntelPdfAllowedUrl {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    $uri=$null
    if(-not [Uri]::TryCreate($Url,[UriKind]::Absolute,[ref]$uri)){return $false}
    if($uri.Scheme -cne 'https' -or $uri.Port -ne 443 -or -not [string]::IsNullOrEmpty($uri.UserInfo)){return $false}
    return ($script:IntelHosts -ccontains $uri.DnsSafeHost.ToLowerInvariant())
}

function Get-IntelPdfSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Test-IntelPdfPayload {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][int]$StatusCode,[Parameter(Mandatory=$true)][string]$ContentType,[Parameter(Mandatory=$true)][byte[]]$Bytes)
    if($StatusCode -ne 200){return [pscustomobject]@{valid=$false;reason='HTTP_STATUS_NOT_200'}}
    $media=($ContentType -split ';',2)[0].Trim().ToLowerInvariant()
    if($media -cne 'application/pdf'){return [pscustomobject]@{valid=$false;reason='CONTENT_TYPE_NOT_PDF'}}
    if($Bytes.Length -lt 4096){return [pscustomobject]@{valid=$false;reason='PDF_PAYLOAD_TOO_SMALL'}}
    $header=[Text.Encoding]::ASCII.GetString($Bytes,0,[Math]::Min(8,$Bytes.Length))
    if(-not $header.StartsWith('%PDF-')){return [pscustomobject]@{valid=$false;reason='PDF_HEADER_MISSING'}}
    $tailLength=[Math]::Min(2048,$Bytes.Length)
    $tail=[Text.Encoding]::ASCII.GetString($Bytes,$Bytes.Length-$tailLength,$tailLength)
    if($tail.IndexOf('%%EOF',[StringComparison]::Ordinal) -lt 0){return [pscustomobject]@{valid=$false;reason='PDF_EOF_MARKER_MISSING'}}
    return [pscustomobject]@{valid=$true;reason='PDF_HEADER_AND_EOF_VALID'}
}

function Read-IntelPdfStream {
    param([Parameter(Mandatory=$true)][IO.Stream]$Stream,[long]$MaxBytes=20971520)
    $memory=New-Object IO.MemoryStream
    $buffer=New-Object byte[] 65536
    try {
        while(($read=$Stream.Read($buffer,0,$buffer.Length)) -gt 0){
            if(($memory.Length+$read) -gt $MaxBytes){throw 'Response exceeds the 20 MiB PDF acquisition limit.'}
            $memory.Write($buffer,0,$read)
        }
        return ,$memory.ToArray()
    } finally { $memory.Dispose() }
}

function Merge-IntelPdfRecord {
    param([System.Collections.IDictionary]$Base,[System.Collections.IDictionary]$Additional,[System.Collections.IDictionary]$Extra)
    $merged=[ordered]@{}
    foreach($key in $Base.Keys){$merged[$key]=$Base[$key]}
    if($null -ne $Additional){foreach($key in $Additional.Keys){$merged[$key]=$Additional[$key]}}
    if($null -ne $Extra){foreach($key in $Extra.Keys){$merged[$key]=$Extra[$key]}}
    return [pscustomobject]$merged
}

function Test-IntelPdfCorpusEligible {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][psobject]$Record)
    $required=@('status','source_use_permission','current_revision_status','errata_impact_status','processor_applicability_status','corpus_use_allowed')
    foreach($name in $required){
        if($Record.PSObject.Properties.Name -notcontains $name){return $false}
    }
    return (
        [string]$Record.status -ceq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED' -and
        [string]$Record.source_use_permission -ceq 'CLEARED_FOR_PROJECT_USE' -and
        [string]$Record.current_revision_status -ceq 'VERIFIED_CURRENT' -and
        [string]$Record.errata_impact_status -ceq 'ADJUDICATED' -and
        [string]$Record.processor_applicability_status -ceq 'CONFIRMED' -and
        $Record.corpus_use_allowed -eq $true
    )
}

function Get-IntelPdfViaHttpClient {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    if(-not (Test-IntelPdfAllowedUrl $Url)){throw 'Initial HttpClient URL is outside the Intel HTTPS allowlist.'}
    Add-Type -AssemblyName System.Net.Http
    $handler=[System.Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    $handler.UseDefaultCredentials=$false
    $handler.PreAuthenticate=$false
    $client=[System.Net.Http.HttpClient]::new($handler)
    $client.Timeout=[TimeSpan]::FromSeconds(45)
    $current=$Url
    try {
        for($hop=0;$hop -le 5;$hop++){
            if(-not (Test-IntelPdfAllowedUrl $current)){throw 'HttpClient redirect left the Intel HTTPS allowlist.'}
            $uri=[Uri]$current
            $request=[System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,$uri)
            $request.Headers.UserAgent.ParseAdd('Sharnou-Intel-EDC-Byte-Audit/1.0')
            $request.Headers.Accept.ParseAdd('application/pdf')
            $response=$null
            try {
                $response=$client.SendAsync($request,[System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
                $status=[int]$response.StatusCode
                if($status -in @(301,302,303,307,308)){
                    $location=$response.Headers.Location
                    if($null -eq $location -or $hop -eq 5){throw 'HttpClient redirect is missing or exceeds the five-hop limit.'}
                    $current=([Uri]::new($uri,$location)).AbsoluteUri
                    continue
                }
                $contentType=''
                if($null -ne $response.Content.Headers.ContentType){$contentType=$response.Content.Headers.ContentType.ToString()}
                $stream=$response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                try{$bytes=Read-IntelPdfStream -Stream $stream}finally{$stream.Dispose()}
                return [pscustomobject]@{transport='System.Net.HttpClient';status_code=$status;content_type=$contentType;final_url=$current;redirect_count=$hop;bytes=$bytes}
            } finally {
                if($null -ne $response){$response.Dispose()}
                $request.Dispose()
            }
        }
        throw 'HttpClient did not return a terminal response.'
    } finally { $client.Dispose();$handler.Dispose() }
}

function Get-IntelPdfViaHttpWebRequest {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Url)
    if(-not (Test-IntelPdfAllowedUrl $Url)){throw 'Initial HttpWebRequest URL is outside the Intel HTTPS allowlist.'}
    $current=$Url
    for($hop=0;$hop -le 5;$hop++){
        if(-not (Test-IntelPdfAllowedUrl $current)){throw 'HttpWebRequest redirect left the Intel HTTPS allowlist.'}
        $request=[Net.HttpWebRequest]::Create([Uri]$current)
        $request.Method='GET'
        $request.AllowAutoRedirect=$false
        $request.Timeout=45000
        $request.ReadWriteTimeout=45000
        $request.UserAgent='Sharnou-Intel-EDC-Byte-Audit/1.0'
        $request.Accept='application/pdf'
        $response=$null
        try {
            $response=[Net.HttpWebResponse]$request.GetResponse()
        } catch [Net.WebException] {
            if($null -ne $_.Exception.Response){$response=[Net.HttpWebResponse]$_.Exception.Response}
            else {
                return [pscustomobject]@{transport='System.Net.HttpWebRequest';status_code=0;content_type='';final_url=$current;redirect_count=$hop;bytes=@();transport_error=$_.Exception.Status.ToString()}
            }
        }
        try {
            $status=[int]$response.StatusCode
            if($status -in @(301,302,303,307,308)){
                $location=$response.Headers['Location']
                if([string]::IsNullOrWhiteSpace($location) -or $hop -eq 5){throw 'HttpWebRequest redirect is missing or exceeds the five-hop limit.'}
                $current=([Uri]::new([Uri]$current,$location)).AbsoluteUri
                continue
            }
            $stream=$response.GetResponseStream()
            try{$bytes=Read-IntelPdfStream -Stream $stream}finally{$stream.Dispose()}
            return [pscustomobject]@{transport='System.Net.HttpWebRequest';status_code=$status;content_type=$response.ContentType;final_url=$current;redirect_count=$hop;bytes=$bytes}
        } finally { if($null -ne $response){$response.Dispose()} }
    }
    throw 'HttpWebRequest did not return a terminal response.'
}

function Invoke-IntelPdfDualPin {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][pscustomobject]$Candidate)
    $base=[ordered]@{
        document_id=[string]$Candidate.document_id
        title=[string]$Candidate.title
        requested_url=[string]$Candidate.pdf_url
        observed_revision=[string]$Candidate.observed_revision
        observed_publication_date=[string]$Candidate.observed_publication_date
        identity_confidence=[string]$Candidate.identity_confidence
        source_use_terms_status=[string]$Candidate.source_use_terms_status
        source_use_permission='NOT_ADJUDICATED'
        current_revision_status='NOT_ADJUDICATED'
        errata_impact_status='NOT_ADJUDICATED'
        processor_applicability_status='NOT_ADJUDICATED'
        corpus_use_allowed=$false
    }
    $url=[string]$Candidate.pdf_url
    if(-not (Test-IntelPdfAllowedUrl $url)){
        return (Merge-IntelPdfRecord $base ([ordered]@{status='BLOCKED_UNAPPROVED_URL';reason='URL is outside the closed Intel HTTPS host allowlist.'}))
    }
    try{$first=Get-IntelPdfViaHttpClient -Url $url}
    catch{return (Merge-IntelPdfRecord $base ([ordered]@{status='BLOCKED_FIRST_TRANSPORT_ERROR';reason=$_.Exception.Message}))}
    try{$second=Get-IntelPdfViaHttpWebRequest -Url $url}
    catch{return (Merge-IntelPdfRecord $base ([ordered]@{status='BLOCKED_SECOND_TRANSPORT_ERROR';reason=$_.Exception.Message;first_status_code=$first.status_code}))}

    $firstCheck=Test-IntelPdfPayload -StatusCode $first.status_code -ContentType $first.content_type -Bytes $first.bytes
    $secondCheck=Test-IntelPdfPayload -StatusCode $second.status_code -ContentType $second.content_type -Bytes $second.bytes
    $common=[ordered]@{
        first_transport=$first.transport;second_transport=$second.transport
        first_status_code=$first.status_code;second_status_code=$second.status_code
        first_content_type=$first.content_type;second_content_type=$second.content_type
        first_final_url=$first.final_url;second_final_url=$second.final_url
        first_redirect_count=$first.redirect_count;second_redirect_count=$second.redirect_count
        first_byte_length=[int64]$first.bytes.Length;second_byte_length=[int64]$second.bytes.Length
        first_pdf_validation=$firstCheck.reason;second_pdf_validation=$secondCheck.reason
    }
    if(-not $firstCheck.valid -or -not $secondCheck.valid){
        $status='BLOCKED_RESPONSE_NOT_VALID_PDF'
        if($first.status_code -eq 403 -or $second.status_code -eq 403){$status='BLOCKED_HTTP_403'}
        $extra=[ordered]@{status=$status;reason=('First: '+$firstCheck.reason+'; second: '+$secondCheck.reason)}
        return (Merge-IntelPdfRecord -Base $base -Additional $common -Extra $extra)
    }
    $firstHash=Get-IntelPdfSha256 -Bytes $first.bytes
    $secondHash=Get-IntelPdfSha256 -Bytes $second.bytes
    if($first.bytes.Length -ne $second.bytes.Length -or $firstHash -cne $secondHash){
        $extra=[ordered]@{status='BLOCKED_INDEPENDENT_BYTE_MISMATCH';first_sha256=$firstHash;second_sha256=$secondHash;reason='Independent transports returned different exact bytes.'}
        return (Merge-IntelPdfRecord -Base $base -Additional $common -Extra $extra)
    }
    $extra=[ordered]@{
        status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED'
        byte_length=[int64]$first.bytes.Length
        sha256=$firstHash
        first_sha256=$firstHash
        second_sha256=$secondHash
        independent_byte_match=$true
        raw_pdf_retained_or_uploaded=$false
        note='Byte identity only; cover/revision currency, errata, product applicability and source-use terms require separate review.'
    }
    return (Merge-IntelPdfRecord -Base $base -Additional $common -Extra $extra)
}

Export-ModuleMember -Function Test-IntelPdfAllowedUrl,Get-IntelPdfSha256,Test-IntelPdfPayload,Test-IntelPdfCorpusEligible,Invoke-IntelPdfDualPin
