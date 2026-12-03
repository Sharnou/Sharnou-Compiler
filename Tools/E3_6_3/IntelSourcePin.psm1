Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-IntelSdmDocuments {
    [CmdletBinding()]
    param()
    @(
        [pscustomobject][ordered]@{ volume='1'; document_id='253665-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=600; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 1: Basic Architecture'; identity_note=$null; url='https://cdrdv2-public.intel.com/929351/253665-093-sdm-vol-1.pdf' }
        [pscustomobject][ordered]@{ volume='2A'; document_id='253666-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=697; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 2A (A-L)'; identity_note=$null; url='https://cdrdv2-public.intel.com/929353/253666-093-sdm-vol-2a.pdf' }
        [pscustomobject][ordered]@{ volume='2B'; document_id='253667-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=771; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 2B (M-U)'; identity_note=$null; url='https://cdrdv2-public.intel.com/929354/253667-093-sdm-vol-2b.pdf' }
        [pscustomobject][ordered]@{ volume='2C'; document_id='326018-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=782; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 2C (V)'; identity_note=$null; url='https://cdrdv2-public.intel.com/929355/326018-093-sdm-vol-2c.pdf' }
        [pscustomobject][ordered]@{ volume='2D'; document_id='334569-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=330; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 2D (W-Z)'; identity_note=$null; url='https://cdrdv2-public.intel.com/929356/334569-093-sdm-vol-2d.pdf' }
        [pscustomobject][ordered]@{ volume='3A'; document_id='253668-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=528; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 3A: System Programming Guide Part 1'; identity_note=$null; url='https://cdrdv2-public.intel.com/929359/253668-093-sdm-vol-3a.pdf' }
        [pscustomobject][ordered]@{ volume='3B'; document_id='253669-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=488; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 3B: System Programming Guide Part 2'; identity_note=$null; url='https://cdrdv2-public.intel.com/929360/253669-093-sdm-vol-3b.pdf' }
        [pscustomobject][ordered]@{ volume='3C'; document_id='326019-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=338; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 3C: System Programming Guide Part 3'; identity_note=$null; url='https://cdrdv2-public.intel.com/929361/326019-093-sdm-vol-3c.pdf' }
        [pscustomobject][ordered]@{ volume='3D'; document_id='332831-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=254; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 3D: System Programming Guide Part 4'; identity_note=$null; url='https://cdrdv2-public.intel.com/929362/332831-093-sdm-vol-3d.pdf' }
        [pscustomobject][ordered]@{ volume='4'; document_id='335592-093US'; revision='093'; publication_date='September 2026'; catalog_page_count=596; title='Intel 64 and IA-32 Architectures Software Developer Manual, Volume 4: Model-Specific Registers'; identity_note=$null; url='https://cdrdv2-public.intel.com/929363/335592-093-sdm-vol-4.pdf' }
        [pscustomobject][ordered]@{ volume='DOC-CHANGES'; document_id='252046-085'; revision='085'; publication_date='September 2026'; catalog_page_count=1516; title='Intel SDM Documentation Changes, Document Number 252046-085'; identity_note='Resolved from the exact official linked PDF: cover Document Number 252046-085 and September 2026 date; PDF revision history records -085 as the September 2026 update. Earlier observation of 252046-084 was incorrect and is superseded by the current direct PDF evidence.'; url='https://cdrdv2-public.intel.com/929348/252046-085-sdm-change-document.pdf' }
        [pscustomobject][ordered]@{ volume='SPEC-682436'; document_id='682436-041'; revision='041'; publication_date='October 2026'; catalog_page_count=$null; title='12th Generation Intel Core Processor Specification Update'; identity_note='Product-specific Specification Update discovery seed; no Sharnou CPU SKU profile is selected by A3.0.'; url='https://edc.intel.com/output/DownloadPdfDocument?id=11788' }
        [pscustomobject][ordered]@{ volume='SPEC-792254'; document_id='792254-026'; revision='026'; publication_date='November 2026'; catalog_page_count=$null; title='Intel Core Ultra Processor Specification Update'; identity_note='Product-specific Specification Update discovery seed; CPUID table and full affected SKU scope require exact-byte extraction.'; url='https://edc.intel.com/output/DownloadPdfDocument?id=11864' }
        [pscustomobject][ordered]@{ volume='SPEC-834774'; document_id='834774-025'; revision='025'; publication_date='November 2026'; catalog_page_count=$null; title='Intel Core Ultra Processors (Series 2) Specification Update'; identity_note='Product-specific Specification Update discovery seed; example CPUID mappings do not establish a selected Sharnou SKU profile.'; url='https://edc.intel.com/output/DownloadPdfDocument?id=11866' }
    )
}

function Get-Sha256Hex {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]] $Bytes)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($algorithm.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    } finally {
        $algorithm.Dispose()
    }
}

function Assert-ValidPdfBytes {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes)

    if ($Bytes.Length -lt 16) { throw "PDF response is too short: $($Bytes.Length) bytes." }
    $header = [Text.Encoding]::ASCII.GetString($Bytes, 0, [Math]::Min(8, $Bytes.Length))
    if (-not $header.StartsWith('%PDF-', [StringComparison]::Ordinal)) {
        throw 'Downloaded payload does not begin with the PDF file signature.'
    }
    $tailStart = [Math]::Max(0, $Bytes.Length - 4096)
    $tail = [Text.Encoding]::ASCII.GetString($Bytes, $tailStart, $Bytes.Length - $tailStart)
    if ($tail.IndexOf('%%EOF', [StringComparison]::Ordinal) -lt 0) {
        throw 'Downloaded payload has no PDF end-of-file marker in its final 4096 bytes.'
    }
}

function New-IntelPdfManifestEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] $Document,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]] $Bytes,
        [Parameter(Mandatory=$true)][int] $StatusCode,
        [string] $ContentType,
        [Parameter(Mandatory=$true)][string] $FinalUrl,
        [string] $ETag,
        [string] $LastModified,
        [Parameter(Mandatory=$true)][string] $RetrievedUtc,
        [int64] $MinimumBytes = 131072
    )

    if ($Bytes.LongLength -lt $MinimumBytes) {
        throw "PDF payload below minimum size for $($Document.document_id): $($Bytes.LongLength) bytes."
    }
    Assert-ValidPdfBytes -Bytes $Bytes
    if ($ContentType -and $ContentType -notin @('application/pdf','application/octet-stream','binary/octet-stream')) {
        throw "Unexpected content type for $($Document.document_id): $ContentType"
    }

    [pscustomobject][ordered]@{
        volume = $Document.volume
        source_class = if ([string]$Document.volume -like 'SPEC-*') { 'PRODUCT_SPECIFICATION_UPDATE' } elseif ([string]$Document.volume -eq 'DOC-CHANGES') { 'ARCHITECTURE_DOCUMENTATION_CHANGE' } else { 'ARCHITECTURAL_MANUAL' }
        title = $Document.title
        catalog_page_count = $Document.catalog_page_count
        source_identity_note = $Document.identity_note
        document_id = $Document.document_id
        revision = $Document.revision
        publication_date = $Document.publication_date
        requested_url = $Document.url
        final_url = $FinalUrl
        http_status = $StatusCode
        content_type = $ContentType
        byte_length = [int64]$Bytes.LongLength
        sha256 = Get-Sha256Hex -Bytes $Bytes
        etag = $ETag
        last_modified = $LastModified
        retrieved_utc = $RetrievedUtc
        pdf_header_valid = $true
        pdf_eof_marker_valid = $true
        raw_pdf_retained_or_uploaded = $false
    }
}

function Get-IntelSdmManifestEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] $Document,
        [int64] $MinimumBytes = 131072
    )

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.Net.Http

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromMinutes(5)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('Sharnou-Official-Source-Identity-Audit/1.0')
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, [Uri]$Document.url)
    $response = $null

    try {
        $response = $client.SendAsync($request, [System.Net.Http.HttpCompletionOption]::ResponseContentRead).GetAwaiter().GetResult()
        $status = [int]$response.StatusCode
        if (-not $response.IsSuccessStatusCode) {
            throw "HTTP $status retrieving $($Document.document_id) from $($Document.url)"
        }

        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        if ($null -eq $bytes -or $bytes.LongLength -lt $MinimumBytes) {
            throw "Incomplete or undersized response for $($Document.document_id)."
        }

        $contentType = $null
        if ($null -ne $response.Content.Headers.ContentType) {
            $contentType = $response.Content.Headers.ContentType.MediaType
        }
        $finalUrl = $response.RequestMessage.RequestUri.AbsoluteUri
        $etag = if ($null -ne $response.Headers.ETag) { $response.Headers.ETag.ToString() } else { $null }
        $lastModified = if ($null -ne $response.Content.Headers.LastModified) {
            $response.Content.Headers.LastModified.ToUniversalTime().ToString('o')
        } else { $null }

        New-IntelPdfManifestEntry -Document $Document -Bytes $bytes -StatusCode $status -ContentType $contentType -FinalUrl $finalUrl -ETag $etag -LastModified $lastModified -RetrievedUtc ([DateTime]::UtcNow.ToString('o')) -MinimumBytes $MinimumBytes
    } finally {
        if ($null -ne $response) { $response.Dispose() }
        $request.Dispose()
        $client.Dispose()
        $handler.Dispose()
    }
}

Export-ModuleMember -Function Get-IntelSdmDocuments, Get-Sha256Hex, Assert-ValidPdfBytes, New-IntelPdfManifestEntry, Get-IntelSdmManifestEntry
