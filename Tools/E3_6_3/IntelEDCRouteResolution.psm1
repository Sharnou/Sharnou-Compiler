Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-ApprovedIntelRouteUri {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string] $Url)
    $uri = $null
    if (-not [Uri]::TryCreate($Url,[UriKind]::Absolute,[ref]$uri)) { return $false }
    if ($uri.Scheme -ne 'https' -or -not [string]::IsNullOrEmpty($uri.UserInfo)) { return $false }
    return ($uri.Host -in @('edc.intel.com','cdrdv2-public.intel.com'))
}

function Get-IntelEDCRouteCandidates {
    [CmdletBinding()]
    param()
    @(
        [pscustomobject][ordered]@{ document_id='341079'; title='10th Generation Intel Core Processor Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/ipla/software-development-platforms/client/platforms/ice-lake-ultra-mobile-u/10th-generation-core-processor-specification-update/' }
        [pscustomobject][ordered]@{ document_id='740518'; title='13th Generation Intel Core, 14th Generation Core, Core Processor Series 1 and Series 2, Xeon E 2400 and Xeon 6300 Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products/platforms/details/raptor-lake-s/13th-generation-core-processor-specification-update/' }
        [pscustomobject][ordered]@{ document_id='772415'; title='4th Generation Intel Xeon Processor Scalable Family Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products-and-solutions/processors-and-chipsets/eagle-stream/sapphire-rapids-specification-update/022US/' }
        [pscustomobject][ordered]@{ document_id='793902'; title='5th Generation Intel Xeon Processor Scalable Family Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products-and-solutions/processors-and-chipsets/eagle-stream/emerald-rapids-specification-update/' }
        [pscustomobject][ordered]@{ document_id='820922'; title='Intel Xeon 6700-Series Processor with E-Cores Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products-and-solutions/processors-and-chipsets/sierra-forest/xeon-6700-series-processor-with-e-cores-specification-update/' }
        [pscustomobject][ordered]@{ document_id='827538'; title='Intel Core Ultra 200V Series Processors Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products/platforms/details/lunar-lake-mx/827538/' }
        [pscustomobject][ordered]@{ document_id='835486'; title='Intel Xeon 6900, 6700 and 6500-Series Processors with P-Cores Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products-and-solutions/processors-and-chipsets/birch-stream/xeon-6900-6700-6500-series-processors-with-p-cores-specification-update/' }
        [pscustomobject][ordered]@{ document_id='843306'; title='Intel Xeon 6700P-B and 6500P-B-Series SoC with P-Cores Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products-and-solutions/processors-and-chipsets/granite-rapids-d/xeon-6700p-b-6500p-b-series-soc-with-p-cores-specification-update/' }
        [pscustomobject][ordered]@{ document_id='869992'; title='Intel Core Ultra Series 3 and Intel Arc G3 Processors Specification Update'; route_kind='PUBLIC_EDC_HTML'; url='https://edc.intel.com/content/www/us/en/design/products/platforms/details/panther-lake/core-ultra-processors-series-3-specification-update/' }
        [pscustomobject][ordered]@{ document_id='636674'; title='Intel Atom x6000E Series and Intel Pentium/Celeron N/J Series Specification Update'; route_kind='DIRECT_PUBLIC_CDN_PDF'; url='https://cdrdv2-public.intel.com/636674/636674_Intel_Atom_Pentium_Celeron_Public_SpecUpdate_rev2p2.pdf'; identity_note='Filename identifies historical revision 2.2. Current controlling status is not assumed; retain as a historical route candidate until current EDC revision is reconciled.' }
    )
}

function ConvertTo-IntelMediaType {
    [CmdletBinding()]
    param([AllowNull()][string] $ContentType)

    if ([string]::IsNullOrWhiteSpace($ContentType)) { return '' }
    $separator = $ContentType.IndexOf(';')
    if ($separator -ge 0) { $ContentType = $ContentType.Substring(0,$separator) }
    return $ContentType.Trim().ToLowerInvariant()
}

function Get-IntelPageSignals {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string] $Html,[Parameter(Mandatory=$true)][string] $DocumentId)
    $hasId = [regex]::IsMatch($Html,('(?<![0-9])'+[regex]::Escape($DocumentId)+'(?![0-9])'))
    $isPublic = [regex]::IsMatch($Html,'(?i)\bPublic\b')
    $isConfidential = [regex]::IsMatch($Html,'(?i)\bIntel\s+Confidential\b')
    $hasDownloadUi = [regex]::IsMatch($Html,'(?i)Download\s+as\s+PDF')
    $isHtml = [regex]::IsMatch($Html,'(?is)<!doctype\s+html|<html\b')
    [pscustomobject][ordered]@{
        document_id_present=$hasId
        public_classification_present=$isPublic
        confidential_classification_present=$isConfidential
        download_pdf_ui_present=$hasDownloadUi
        html_document_present=$isHtml
        verified_public_page=($hasId -and $isPublic -and -not $isConfidential -and $hasDownloadUi -and $isHtml)
    }
}

function Get-IntelPdfLinksFromHtml {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string] $Html,[Parameter(Mandatory=$true)][string] $BaseUrl)
    $matches=[regex]::Matches($Html,'(?is)(?:href|data-href|data-url|data-download-url|data-pdf-url)\s*=\s*["'']([^"'']+)["'']')
    $found=New-Object 'System.Collections.Generic.List[string]'
    foreach($match in $matches){
        $value=[System.Net.WebUtility]::HtmlDecode([string]$match.Groups[1].Value).Trim()
        if([string]::IsNullOrWhiteSpace($value)){continue}
        if($value.StartsWith('javascript:',[StringComparison]::OrdinalIgnoreCase) -or $value.StartsWith('mailto:',[StringComparison]::OrdinalIgnoreCase)){continue}
        try{$candidate=([Uri]::new([Uri]$BaseUrl,$value)).AbsoluteUri}catch{continue}
        if(-not (Test-ApprovedIntelRouteUri -Url $candidate)){continue}
        if($candidate -match '(?i)\.pdf(?:$|[?#])' -or $candidate -match '(?i)/output/DownloadPdfDocument(?:\?|$)' -or $candidate -match '(?i)/v1/dl/getContent/'){
            if(-not $found.Contains($candidate)){$found.Add($candidate)}
        }
    }
    @($found.ToArray() | Sort-Object)
}

function Assert-IntelPdfBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes)
    if($Bytes.LongLength -lt 4096){throw "PDF payload too short: $($Bytes.LongLength) bytes."}
    $header=[Text.Encoding]::ASCII.GetString($Bytes,0,[Math]::Min(8,$Bytes.Length))
    if(-not $header.StartsWith('%PDF-',[StringComparison]::Ordinal)){throw 'Payload is not a PDF header.'}
    $tailStart=[Math]::Max(0,$Bytes.Length-4096)
    $tail=[Text.Encoding]::ASCII.GetString($Bytes,$tailStart,$Bytes.Length-$tailStart)
    if($tail.IndexOf('%%EOF',[StringComparison]::Ordinal)-lt 0){throw 'PDF EOF marker not found in final 4096 bytes.'}
}

function Get-IntelSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}

function Get-IntelHttpClientBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string] $Url,[int] $TimeoutSeconds=90,[int] $MaximumRedirects=5)
    if(-not (Test-ApprovedIntelRouteUri -Url $Url)){throw "Unapproved initial route: $Url"}
    Add-Type -AssemblyName System.Net.Http
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $handler=[System.Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    $handler.UseDefaultCredentials=$false
    $handler.PreAuthenticate=$false
    $client=[System.Net.Http.HttpClient]::new($handler)
    $client.Timeout=[TimeSpan]::FromSeconds($TimeoutSeconds)
    $hops=New-Object 'System.Collections.Generic.List[object]'
    $current=$Url
    try{
        for($index=0;$index -le $MaximumRedirects;$index++){
            if(-not (Test-ApprovedIntelRouteUri -Url $current)){throw "Redirect left approved Intel hosts: $current"}
            $request=[System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get,[Uri]$current)
            $request.Headers.UserAgent.ParseAdd('Sharnou-Intel-EDC-Public-Route-Audit/1.0')
            $response=$null
            try{
                $response=$client.SendAsync($request,[System.Net.Http.HttpCompletionOption]::ResponseContentRead).GetAwaiter().GetResult()
                $status=[int]$response.StatusCode
                $contentType=$null
                if($null -ne $response.Content.Headers.ContentType){$contentType=$response.Content.Headers.ContentType.MediaType}
                $bytes=$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
                $hops.Add([pscustomobject]@{url=$current;status=$status;content_type=$contentType})
                if($status -in @(301,302,303,307,308)){
                    $location=$response.Headers.Location
                    if($null -eq $location){throw "Redirect $status has no Location header."}
                    if($index -eq $MaximumRedirects){throw 'Intel route exceeded redirect limit.'}
                    $current=([Uri]::new([Uri]$current,$location)).AbsoluteUri
                    if(-not (Test-ApprovedIntelRouteUri -Url $current)){throw "Redirect target is not an approved Intel host: $current"}
                    continue
                }
                return [pscustomobject][ordered]@{requested_url=$Url;final_url=$current;status=$status;content_type=$contentType;bytes=[byte[]]$bytes;redirect_hops=@($hops.ToArray());transport='System.Net.HttpClient'}
            }finally{if($null -ne $response){$response.Dispose()};$request.Dispose()}
        }
    }finally{$client.Dispose();$handler.Dispose()}
    throw 'HTTP route did not return a terminal response.'
}

function Get-IntelHttpWebRequestBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string] $Url,[int] $TimeoutMilliseconds=90000,[int] $MaximumRedirects=5)
    if(-not (Test-ApprovedIntelRouteUri -Url $Url)){throw "Unapproved initial route: $Url"}
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    $hops=New-Object 'System.Collections.Generic.List[object]'
    $current=$Url
    for($index=0;$index -le $MaximumRedirects;$index++){
        if(-not (Test-ApprovedIntelRouteUri -Url $current)){throw "Redirect left approved Intel hosts: $current"}
        $request=[Net.HttpWebRequest]::Create([Uri]$current)
        $request.Method='GET'
        $request.UserAgent='Sharnou-Intel-EDC-Public-Route-Audit/1.0'
        $request.Accept='text/html,application/pdf,application/xhtml+xml'
        $request.AllowAutoRedirect=$false
        $request.UseDefaultCredentials=$false
        $request.PreAuthenticate=$false
        $request.CookieContainer=$null
        $request.Timeout=$TimeoutMilliseconds
        $request.ReadWriteTimeout=$TimeoutMilliseconds
        $response=$null
        try{
            try{$response=[Net.HttpWebResponse]$request.GetResponse()}catch [Net.WebException]{if($null -ne $_.Exception.Response){$response=[Net.HttpWebResponse]$_.Exception.Response}else{throw}}
            $status=[int]$response.StatusCode
            $contentType=[string]$response.ContentType
            $stream=$response.GetResponseStream()
            $memory=[IO.MemoryStream]::new()
            try{if($null -ne $stream){$stream.CopyTo($memory)};$bytes=$memory.ToArray()}finally{if($null -ne $stream){$stream.Dispose()};$memory.Dispose()}
            $hops.Add([pscustomobject]@{url=$current;status=$status;content_type=$contentType})
            if($status -in @(301,302,303,307,308)){
                $location=[string]$response.Headers['Location']
                if([string]::IsNullOrWhiteSpace($location)){throw "Redirect $status has no Location header."}
                if($index -eq $MaximumRedirects){throw 'Intel route exceeded redirect limit.'}
                $current=([Uri]::new([Uri]$current,$location)).AbsoluteUri
                if(-not (Test-ApprovedIntelRouteUri -Url $current)){throw "Redirect target is not an approved Intel host: $current"}
                continue
            }
            return [pscustomobject][ordered]@{requested_url=$Url;final_url=$current;status=$status;content_type=$contentType;bytes=[byte[]]$bytes;redirect_hops=@($hops.ToArray());transport='System.Net.HttpWebRequest'}
        }finally{if($null -ne $response){$response.Dispose()};$request.Abort()}
    }
    throw 'HTTP route did not return a terminal response.'
}

function Compare-IntelPdfResponsePair {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string] $DocumentId,
        [Parameter(Mandatory=$true)][string] $RequestedUrl,
        [Parameter(Mandatory=$true)] $First,
        [Parameter(Mandatory=$true)] $Second
    )

    $firstType = ConvertTo-IntelMediaType -ContentType ([string]$First.content_type)
    $secondType = ConvertTo-IntelMediaType -ContentType ([string]$Second.content_type)
    $firstBytes = [byte[]]$First.bytes
    $secondBytes = [byte[]]$Second.bytes

    $base = [ordered]@{
        document_id = $DocumentId
        requested_url = $RequestedUrl
        first_http_status = [int]$First.status
        first_content_type = $firstType
        first_final_url = [string]$First.final_url
        first_transport = [string]$First.transport
        second_http_status = [int]$Second.status
        second_content_type = $secondType
        second_final_url = [string]$Second.final_url
        second_transport = [string]$Second.transport
        independent_match = $false
    }

    if ([int]$First.status -ne 200 -or [int]$Second.status -ne 200) {
        $base.status = 'BLOCKED_HTTP_STATUS'
        $base.first_byte_length = $null
        $base.second_byte_length = $null
        $base.first_sha256 = $null
        $base.second_sha256 = $null
        $base.reason = 'Both independent unauthenticated retrievals must return HTTP 200.'
        return [pscustomobject]$base
    }

    $allowedTypes = @('application/pdf','application/octet-stream','binary/octet-stream')
    if ($firstType -notin $allowedTypes -or $secondType -notin $allowedTypes) {
        $base.status = 'BLOCKED_CONTENT_TYPE'
        $base.first_byte_length = $null
        $base.second_byte_length = $null
        $base.first_sha256 = $null
        $base.second_sha256 = $null
        $base.reason = 'Both independent retrievals must return a PDF-compatible content type.'
        return [pscustomobject]$base
    }

    try {
        Assert-IntelPdfBytes -Bytes $firstBytes
        Assert-IntelPdfBytes -Bytes $secondBytes
    } catch {
        $base.status = 'INVALID_PDF_PAYLOAD'
        $base.first_byte_length = [int64]$firstBytes.LongLength
        $base.second_byte_length = [int64]$secondBytes.LongLength
        $base.first_sha256 = $null
        $base.second_sha256 = $null
        $base.reason = $_.Exception.Message
        return [pscustomobject]$base
    }

    $firstHash = Get-IntelSha256 -Bytes $firstBytes
    $secondHash = Get-IntelSha256 -Bytes $secondBytes
    $base.first_byte_length = [int64]$firstBytes.LongLength
    $base.second_byte_length = [int64]$secondBytes.LongLength
    $base.first_sha256 = $firstHash
    $base.second_sha256 = $secondHash

    if ($firstBytes.LongLength -ne $secondBytes.LongLength -or $firstHash -ne $secondHash) {
        $base.status = 'INDEPENDENT_BYTE_IDENTITY_MISMATCH'
        $base.reason = 'The two permitted unauthenticated transports did not return identical PDF bytes.'
        return [pscustomobject]$base
    }

    $base.status = 'PASS'
    $base.sha256 = $firstHash
    $base.byte_length = [int64]$firstBytes.LongLength
    $base.independent_match = $true
    $base.reason = 'The exact PDF byte length and SHA-256 matched across System.Net.HttpClient and System.Net.HttpWebRequest.'
    return [pscustomobject]$base
}

function Get-IntelPdfRouteEvidence {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string] $DocumentId,
        [Parameter(Mandatory=$true)][string] $Url
    )

    try {
        $first = Get-IntelHttpClientBytes -Url $Url
        $second = Get-IntelHttpWebRequestBytes -Url $Url
        return Compare-IntelPdfResponsePair -DocumentId $DocumentId -RequestedUrl $Url -First $first -Second $second
    } catch {
        [pscustomobject][ordered]@{
            document_id = $DocumentId
            requested_url = $Url
            status = 'BLOCKED_ROUTE_RETRIEVAL_ERROR'
            first_byte_length = $null
            second_byte_length = $null
            first_sha256 = $null
            second_sha256 = $null
            independent_match = $false
            reason = $_.Exception.Message
        }
    }
}

function ConvertTo-IntelRouteResult {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)] $Candidate,[Parameter(Mandatory=$true)] $First,[Parameter(Mandatory=$true)] $Second)
    $firstType=ConvertTo-IntelMediaType -ContentType ([string]$First.content_type)
    $secondType=ConvertTo-IntelMediaType -ContentType ([string]$Second.content_type)
    $firstBytes=[byte[]]$First.bytes
    $secondBytes=[byte[]]$Second.bytes

    if($Candidate.route_kind -eq 'DIRECT_PUBLIC_CDN_PDF'){
        $identity = Compare-IntelPdfResponsePair -DocumentId ([string]$Candidate.document_id) -RequestedUrl ([string]$Candidate.url) -First $First -Second $Second
        $status = if ($identity.status -eq 'PASS') {'PUBLIC_DIRECT_PDF_ROUTE_BYTE_IDENTITY_REVERIFIED'} else {'DIRECT_PDF_ROUTE_NOT_BYTE_PINNED'}
        return [pscustomobject][ordered]@{
            document_id=[string]$Candidate.document_id
            candidate_route=[string]$Candidate.url
            route_kind=[string]$Candidate.route_kind
            status=$status
            direct_pdf_byte_identity=$identity
            first_http_status=$identity.first_http_status
            first_content_type=$identity.first_content_type
            first_final_url=$identity.first_final_url
            first_byte_length=$identity.first_byte_length
            first_sha256=$identity.first_sha256
            first_transport=$identity.first_transport
            second_http_status=$identity.second_http_status
            second_content_type=$identity.second_content_type
            second_final_url=$identity.second_final_url
            second_byte_length=$identity.second_byte_length
            second_sha256=$identity.second_sha256
            second_transport=$identity.second_transport
            independent_match=$identity.independent_match
            revision_currency='NOT_ADJUDICATED'
            reason=$identity.reason
        }
    }

    $pageSignals=$null;$secondSignals=$null;$links=@()
    $pdfEvidence = New-Object 'System.Collections.Generic.List[object]'
    $pdfPasses = @()
    try{
        if($First.status -ne 200 -or $firstType -notin @('text/html','application/xhtml+xml')){throw "First public page response was HTTP $($First.status), content type $firstType."}
        if($Second.status -ne 200 -or $secondType -notin @('text/html','application/xhtml+xml')){throw "Independent public page response was HTTP $($Second.status), content type $secondType."}
        $firstPage=[Text.Encoding]::UTF8.GetString($firstBytes)
        $secondPage=[Text.Encoding]::UTF8.GetString($secondBytes)
        $pageSignals=Get-IntelPageSignals -Html $firstPage -DocumentId $Candidate.document_id
        $secondSignals=Get-IntelPageSignals -Html $secondPage -DocumentId $Candidate.document_id
        if(-not $pageSignals.verified_public_page -or -not $secondSignals.verified_public_page){throw 'EDC HTML did not independently confirm exact ID, Public classification, HTML and Download as PDF UI.'}
        $links1=@(Get-IntelPdfLinksFromHtml -Html $firstPage -BaseUrl $First.final_url)
        $links2=@(Get-IntelPdfLinksFromHtml -Html $secondPage -BaseUrl $Second.final_url)
        $links=@($links1+$links2 | Select-Object -Unique | Sort-Object)
        foreach ($pdfUrl in @($links | Select-Object -First 10)) {
            $pdfEvidence.Add((Get-IntelPdfRouteEvidence -DocumentId $Candidate.document_id -Url $pdfUrl))
        }
        $pdfPasses = @($pdfEvidence | Where-Object { $_.status -eq 'PASS' })
        if ($pdfPasses.Count -gt 0) {
            $status = 'PUBLIC_EDC_PAGE_AND_PDF_BYTE_IDENTITY_REVERIFIED'
            $reason = 'Both EDC page transports verified the public page; at least one exposed PDF endpoint returned exact matching PDF bytes over two independent transports.'
        } elseif ($links.Count -gt 0) {
            $status = 'PUBLIC_EDC_PAGE_AND_PDF_ROUTE_FOUND_BUT_BYTES_BLOCKED'
            $reason = 'Both EDC page transports verified the public page and exposed PDF routes, but no exposed PDF route passed independent byte verification.'
        } else {
            $status='PUBLIC_EDC_PAGE_VERIFIED_PDF_ENDPOINT_NOT_EXPOSED'
            $reason='Both unauthenticated transports confirmed the public EDC page, but the HTML response did not expose a direct PDF endpoint. No guessed endpoint was synthesized.'
        }
    }catch{$status='PUBLIC_EDC_PAGE_NOT_INDEPENDENTLY_VERIFIED';$reason=$_.Exception.Message}

    [pscustomobject][ordered]@{
        document_id=[string]$Candidate.document_id;candidate_route=[string]$Candidate.url;route_kind=[string]$Candidate.route_kind
        status=$status
        first_http_status=$First.status;first_content_type=$firstType;first_final_url=$First.final_url;first_html_byte_length=[int64]$firstBytes.LongLength;first_html_sha256=(Get-IntelSha256 -Bytes $firstBytes);first_page_signals=$pageSignals;first_transport=$First.transport
        second_http_status=$Second.status;second_content_type=$secondType;second_final_url=$Second.final_url;second_html_byte_length=[int64]$secondBytes.LongLength;second_html_sha256=(Get-IntelSha256 -Bytes $secondBytes);second_page_signals=$secondSignals;second_transport=$Second.transport
        independent_semantic_match=($null -ne $pageSignals -and $null -ne $secondSignals -and $pageSignals.verified_public_page -and $secondSignals.verified_public_page)
        pdf_routes_exposed=@($links);direct_pdf_byte_results=@($pdfEvidence.ToArray());verified_pdf_count=$pdfPasses.Count;revision='NOT_ADJUDICATED';revision_currency='NOT_ADJUDICATED';reason=$reason
        redirect_hops_first=@($First.redirect_hops);redirect_hops_second=@($Second.redirect_hops);raw_html_retained_or_uploaded=$false
    }
}

Export-ModuleMember -Function Test-ApprovedIntelRouteUri, Get-IntelEDCRouteCandidates, ConvertTo-IntelMediaType, Get-IntelPageSignals, Get-IntelPdfLinksFromHtml, Assert-IntelPdfBytes, Get-IntelSha256, Get-IntelHttpClientBytes, Get-IntelHttpWebRequestBytes, Compare-IntelPdfResponsePair, Get-IntelPdfRouteEvidence, ConvertTo-IntelRouteResult
