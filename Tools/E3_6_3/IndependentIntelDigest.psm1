Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-IndependentSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes)

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Assert-DocumentByteIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] $Document,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes
    )

    if ([int64]$Bytes.LongLength -ne [int64]$Document.byte_length) {
        throw "Byte length mismatch for $($Document.document_id): expected $($Document.byte_length), received $($Bytes.LongLength)."
    }

    $actual = Get-IndependentSha256 -Bytes $Bytes
    if (-not [String]::Equals($actual, [string]$Document.sha256, [StringComparison]::OrdinalIgnoreCase)) {
        throw "SHA-256 mismatch for $($Document.document_id): expected $($Document.sha256), received $actual."
    }

    if ($Bytes.Length -lt 16) { throw "PDF payload too short for $($Document.document_id)." }
    $header = [Text.Encoding]::ASCII.GetString($Bytes, 0, [Math]::Min(8, $Bytes.Length))
    if (-not $header.StartsWith('%PDF-', [StringComparison]::Ordinal)) {
        throw "PDF header invalid for $($Document.document_id)."
    }
    $tailStart = [Math]::Max(0, $Bytes.Length - 4096)
    $tail = [Text.Encoding]::ASCII.GetString($Bytes, $tailStart, $Bytes.Length - $tailStart)
    if ($tail.IndexOf('%%EOF', [StringComparison]::Ordinal) -lt 0) {
        throw "PDF EOF marker missing for $($Document.document_id)."
    }

    return $actual
}

function Get-IndependentIntelDocumentIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] $Document,
        [int] $TimeoutMilliseconds = 300000
    )

    $allowed = @{
        '253665-093US' = 'https://cdrdv2-public.intel.com/929351/253665-093-sdm-vol-1.pdf'
        '253666-093US' = 'https://cdrdv2-public.intel.com/929353/253666-093-sdm-vol-2a.pdf'
        '253667-093US' = 'https://cdrdv2-public.intel.com/929354/253667-093-sdm-vol-2b.pdf'
        '326018-093US' = 'https://cdrdv2-public.intel.com/929355/326018-093-sdm-vol-2c.pdf'
        '334569-093US' = 'https://cdrdv2-public.intel.com/929356/334569-093-sdm-vol-2d.pdf'
        '253668-093US' = 'https://cdrdv2-public.intel.com/929359/253668-093-sdm-vol-3a.pdf'
        '253669-093US' = 'https://cdrdv2-public.intel.com/929360/253669-093-sdm-vol-3b.pdf'
        '326019-093US' = 'https://cdrdv2-public.intel.com/929361/326019-093-sdm-vol-3c.pdf'
        '332831-093US' = 'https://cdrdv2-public.intel.com/929362/332831-093-sdm-vol-3d.pdf'
        '335592-093US' = 'https://cdrdv2-public.intel.com/929363/335592-093-sdm-vol-4.pdf'
        '252046-085' = 'https://cdrdv2-public.intel.com/929348/252046-085-sdm-change-document.pdf'
        '682436-041' = 'https://edc.intel.com/output/DownloadPdfDocument?id=11788'
        '792254-026' = 'https://edc.intel.com/output/DownloadPdfDocument?id=11864'
        '834774-025' = 'https://edc.intel.com/output/DownloadPdfDocument?id=11866'
        '332689' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/332689'
        '334663' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/334663'
        '336345' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/336345'
        '336562' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/336562'
        '337346' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/337346'
        '338025' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/338025'
        '338848' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/338848'
        '338854' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/338854'
        '341079' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/341079'
        '612204' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/612204'
        '613537' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/613537'
        '615213' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/615213'
        '631123' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/631123'
        '634542' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/634542'
        '634808' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/634808'
        '634897' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/634897'
        '636674' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/636674'
        '637780' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/637780'
        '709192' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/709192'
        '714069' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/714069'
        '714071' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/714071'
        '740518' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/740518'
        '764616' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/764616'
        '772415' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/772415'
        '793902' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/793902'
        '820922' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/820922'
        '827538' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/827538'
        '835486' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/835486'
        '843306' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/843306'
        '869992' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/869992'
        '914196' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/914196'
        '917802' = 'https://cdrdv2-public.intel.com/v1/dl/getContent/917802'
    }

    if (-not $allowed.ContainsKey([string]$Document.document_id)) {
        throw "Unapproved Intel document ID: $($Document.document_id)"
    }
    if (-not [String]::Equals([string]$Document.requested_url, [string]$allowed[[string]$Document.document_id], [StringComparison]::Ordinal)) {
        throw "Requested URL does not match the hard-coded official URL for $($Document.document_id)."
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $request = [Net.HttpWebRequest]::Create([Uri]$Document.requested_url)
    $request.Method = 'GET'
    $request.UserAgent = 'Sharnou-Independent-Source-Digest-Check/1.0'
    $request.Accept = 'application/pdf, application/octet-stream;q=0.9'
    $request.Timeout = $TimeoutMilliseconds
    $request.ReadWriteTimeout = $TimeoutMilliseconds
    $request.AllowAutoRedirect = $true

    $response = $null
    $stream = $null
    $memory = $null
    try {
        $response = $request.GetResponse()
        $status = [int]$response.StatusCode
        if ($status -ne 200) { throw "Unexpected HTTP status $status for $($Document.document_id)." }
        $contentType = [string]$response.ContentType
        if ($contentType -and $contentType -notin @('application/pdf','application/octet-stream','binary/octet-stream')) {
            throw "Unexpected content type $contentType for $($Document.document_id)."
        }

        $stream = $response.GetResponseStream()
        $memory = [IO.MemoryStream]::new()
        $stream.CopyTo($memory)
        $bytes = $memory.ToArray()
        $actualSha = Assert-DocumentByteIdentity -Document $Document -Bytes $bytes

        [pscustomobject][ordered]@{
            document_id = [string]$Document.document_id
            volume = [string]$Document.volume
            requested_url = [string]$Document.requested_url
            final_url = [string]$response.ResponseUri.AbsoluteUri
            http_status = $status
            content_type = $contentType
            byte_length = [int64]$bytes.LongLength
            sha256 = $actualSha
            matched_first_acquisition = $true
            verifier_transport = 'System.Net.HttpWebRequest'
            retrieved_utc = [DateTime]::UtcNow.ToString('o')
            raw_pdf_retained_or_uploaded = $false
        }
    } finally {
        if ($null -ne $memory) { $memory.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
        if ($null -ne $response) { $response.Dispose() }
        $request.Abort()
    }
}

Export-ModuleMember -Function Get-IndependentSha256, Assert-DocumentByteIdentity, Get-IndependentIntelDocumentIdentity
