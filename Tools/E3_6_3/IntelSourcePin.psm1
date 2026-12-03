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
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-332689'; document_id='332689'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='6th Gen Intel Processor Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/332689' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-334663'; document_id='334663'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='7th and 8th Generation Intel Core Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/334663' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-336345'; document_id='336345'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Atom C3000 Processor Product Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/336345' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-336562'; document_id='336562'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Pentium Silver and Intel Celeron Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/336562' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-337346'; document_id='337346'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='8th and 9th Generation Intel Core Processor Family Spec Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/337346' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-338025'; document_id='338025'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='8th Generation Intel Core Processor Families Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/338025' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-338848'; document_id='338848'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='2nd Generation Intel Xeon Processor Scalable Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/338848' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-338854'; document_id='338854'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon D-2100 Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/338854' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-341079'; document_id='341079'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='10th Gen Intel Core Processor Families Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/341079' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-612204'; document_id='612204'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Atom Processor E3900 Specification Update Addendum'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/612204' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-613537'; document_id='613537'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon Processor Scalable Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/613537' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-615213'; document_id='615213'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='10th Gen Intel Core Processor Families Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/615213' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-631123'; document_id='631123'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='11th Gen Intel Core Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/631123' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-634542'; document_id='634542'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Pentium Silver and Intel Celeron Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/634542' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-634808'; document_id='634808'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='11th Generation Intel(R) Core(TM) Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/634808' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-634897'; document_id='634897'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='3rd Generation Intel Xeon Scalable Processors Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/634897' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-636674'; document_id='636674'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Atom x6000E Series, and Intel Pentium and Celeron N and J Series Processors for Internet of Things (IoT) Applications'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/636674' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-637780'; document_id='637780'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='3rd Generation Intel Xeon Processor Scalable Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/637780' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-709192'; document_id='709192'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon E-2300 Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/709192' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-714069'; document_id='714069'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon D-1700 and D-1800 Processor Family Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/714069' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-714071'; document_id='714071'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon D-2700 Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/714071' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-740518'; document_id='740518'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='13th/14th Gen Intel Core Processor Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/740518' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-764616'; document_id='764616'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Processors and Intel Core i3 N-Series'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/764616' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-772415'; document_id='772415'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='4th Gen Intel Xeon Scalable Processors Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/772415' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-793902'; document_id='793902'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='5th Gen Intel Xeon Scalable Processors Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/793902' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-820922'; document_id='820922'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon 6700 Series Processors with E-cores Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/820922' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-827538'; document_id='827538'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Core Ultra 200 V Series Processor'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/827538' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-835486'; document_id='835486'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon 6900/6700/6500 Series Processors with P-cores Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/835486' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-843306'; document_id='843306'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon 6700P-B/6500P-B-Series SoC with P-Cores Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/843306' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-869992'; document_id='869992'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Core Ultra Processors (Series 3) Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/869992' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-914196'; document_id='914196'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Core Processors (Series 3) Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/914196' }
        [pscustomobject][ordered]@{ volume='SPEC-CANDIDATE-917802'; document_id='917802'; revision='NOT_YET_READ_FROM_PDF'; publication_date='NOT_YET_READ_FROM_PDF'; catalog_page_count=$null; title='Intel Xeon 6900E+ Series Processors Specification Update'; identity_note='Candidate discovered in pinned Intel microcode release-note snapshot d71fe4e2f0f70a49ebbac7f2c7e915f181361974; current revision and product scope must be confirmed from the exact PDF.'; url='https://cdrdv2-public.intel.com/v1/dl/getContent/917802' }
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
