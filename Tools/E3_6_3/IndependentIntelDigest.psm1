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

    Import-Module -Name (Join-Path $PSScriptRoot 'IntelSourcePin.psm1') -Force -ErrorAction Stop
    $sourceMatches = @(Get-IntelSdmDocuments | Where-Object { [string]$_.document_id -eq [string]$Document.document_id })
    if ($sourceMatches.Count -ne 1) { throw "Document ID is not uniquely present in the committed Intel source table: $($Document.document_id)" }
    $source = $sourceMatches[0]
    if (-not [String]::Equals([string]$Document.requested_url, [string]$source.url, [StringComparison]::Ordinal)) {
        throw "Requested URL does not match committed source table for $($Document.document_id)."
    }
    $allowedUrls = @($source.candidate_urls)
    if ($allowedUrls -notcontains [string]$Document.successful_candidate_url) {
        throw "Successful acquisition URL is not in the committed official candidate set for $($Document.document_id)."
    }
    if ($Document.status -ne 'BYTE_PINNED') { throw "Cannot independently verify non-pinned row $($Document.document_id)." }
    $targetUrl = [string]$Document.successful_candidate_url

    if (-not $allowed.ContainsKey([string]$Document.document_id)) {
        throw "Unapproved Intel document ID: $($Document.document_id)"
    }
    
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $request = [Net.HttpWebRequest]::Create([Uri]$targetUrl)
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
            status = 'PASS'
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
