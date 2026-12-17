[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module -Name (Join-Path $PSScriptRoot '..\IntelEDCRouteResolution.psm1') -Force -ErrorAction Stop

$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ("PASS: {0}" -f $Message)}
function Assert-False{param([bool]$Condition,[string]$Message);Assert-True (-not $Condition) $Message}

Assert-True (Test-ApprovedIntelRouteUri 'https://edc.intel.com/content/x') 'official EDC HTTPS host accepted'
Assert-True (Test-ApprovedIntelRouteUri 'https://cdrdv2-public.intel.com/123/file.pdf') 'official Intel public CDN HTTPS host accepted'
Assert-False (Test-ApprovedIntelRouteUri 'http://edc.intel.com/content/x') 'plain HTTP rejected'
Assert-False (Test-ApprovedIntelRouteUri 'https://example.com/file.pdf') 'unrelated host rejected'
Assert-False (Test-ApprovedIntelRouteUri 'https://user@edc.intel.com/file.pdf') 'user information in route rejected'
Assert-True ((ConvertTo-IntelMediaType 'text/html; charset=utf-8') -eq 'text/html') 'HTML content type parameters are normalized safely'
Assert-True ((ConvertTo-IntelMediaType 'application/pdf') -eq 'application/pdf') 'PDF content type remains normalized'
$html='<!doctype html><html><head><title>Test</title></head><body><h1>Intel Xeon Processor Specification Update</h1><span>ID</span><span>820922</span><span>Public</span><button>Download as PDF</button></body></html>'
$signals=Get-IntelPageSignals -Html $html -DocumentId '820922'
Assert-True $signals.verified_public_page 'public EDC page requires exact ID, Public class, HTML and PDF UI'
Assert-False (Get-IntelPageSignals -Html $html -DocumentId '820923').verified_public_page 'wrong EDC document ID rejected'
Assert-False (Get-IntelPageSignals -Html ($html -replace 'Public','Intel Confidential') -DocumentId '820922').verified_public_page 'confidential page cannot qualify as public'
Assert-False (Get-IntelPageSignals -Html ($html -replace 'Download as PDF','Download') -DocumentId '820922').verified_public_page 'page without PDF UI not accepted'

$linksHtml='<html><body><a href="/output/DownloadPdfDocument?id=123">Download</a><a href="https://cdrdv2-public.intel.com/12/spec.pdf">PDF</a><a href="https://example.com/no.pdf">External</a></body></html>'
$links=@(Get-IntelPdfLinksFromHtml -Html $linksHtml -BaseUrl 'https://edc.intel.com/content/public/document/')
Assert-True ($links.Count -eq 2) 'only approved Intel PDF routes extracted'
Assert-True ($links -contains 'https://edc.intel.com/output/DownloadPdfDocument?id=123') 'relative official PDF endpoint resolved'
Assert-True ($links -contains 'https://cdrdv2-public.intel.com/12/spec.pdf') 'official CDN PDF endpoint extracted'
Assert-False ($links -contains 'https://example.com/no.pdf') 'unapproved external PDF endpoint discarded'
Assert-True (@(Get-IntelEDCRouteCandidates).Count -eq 10) 'ten explicitly discovered routes are in the candidate inventory'

$pdfText='%PDF-1.7'+[Environment]::NewLine+('x'*5000)+[Environment]::NewLine+'%%EOF'+[Environment]::NewLine
$pdf=[Text.Encoding]::ASCII.GetBytes($pdfText)
$pdfResponse = [pscustomobject]@{ status=200; content_type='application/pdf'; final_url='https://cdrdv2-public.intel.com/test.pdf'; transport='test'; bytes=$pdf }
$pdfIdentity = Compare-IntelPdfResponsePair -DocumentId 'TEST-001' -RequestedUrl 'https://edc.intel.com/output/DownloadPdfDocument?id=1' -First $pdfResponse -Second $pdfResponse
Assert-True ($pdfIdentity.status -eq 'PASS' -and $pdfIdentity.independent_match) 'independent PDF response pair accepted only on exact byte match'
$changedPdf = [byte[]]$pdf.Clone()
$changedPdf[100] = 0x79
$changedResponse = [pscustomobject]@{ status=200; content_type='application/pdf'; final_url='https://cdrdv2-public.intel.com/test.pdf'; transport='test'; bytes=$changedPdf }
$mismatch = Compare-IntelPdfResponsePair -DocumentId 'TEST-001' -RequestedUrl 'https://edc.intel.com/output/DownloadPdfDocument?id=1' -First $pdfResponse -Second $changedResponse
Assert-True ($mismatch.status -eq 'INDEPENDENT_BYTE_IDENTITY_MISMATCH' -and -not $mismatch.independent_match) 'different PDF bytes are never pinned as one identity'
$forbidden = [pscustomobject]@{ status=403; content_type='application/xml'; final_url='https://edc.intel.com/output/DownloadPdfDocument?id=1'; transport='test'; bytes=([byte[]]@()) }
$blocked = Compare-IntelPdfResponsePair -DocumentId 'TEST-001' -RequestedUrl 'https://edc.intel.com/output/DownloadPdfDocument?id=1' -First $forbidden -Second $forbidden
Assert-True ($blocked.status -eq 'BLOCKED_HTTP_STATUS' -and ($blocked.PSObject.Properties.Name -notcontains 'sha256')) 'HTTP access failure remains blocked without a hash claim'
$wrongType = [pscustomobject]@{ status=200; content_type='text/html'; final_url='https://edc.intel.com/output/DownloadPdfDocument?id=1'; transport='test'; bytes=$pdf }
$wrongTypeResult = Compare-IntelPdfResponsePair -DocumentId 'TEST-001' -RequestedUrl 'https://edc.intel.com/output/DownloadPdfDocument?id=1' -First $wrongType -Second $wrongType
Assert-True ($wrongTypeResult.status -eq 'BLOCKED_CONTENT_TYPE') 'HTML response is not treated as a PDF'

Assert-True ((Get-IntelSha256 -Bytes $pdf).Length -eq 64) 'SHA-256 output uses 64 lowercase hex digits'
Assert-True ((Assert-IntelPdfBytes -Bytes $pdf) -eq $null) 'valid PDF signature and EOF markers accepted'
$badPdf=[Text.Encoding]::ASCII.GetBytes('<html>not pdf</html>')
$thrown=$false
try{Assert-IntelPdfBytes -Bytes $badPdf}catch{$thrown=$true}
Assert-True $thrown 'HTML payload rejected as PDF'

if($script:passed -ne 23){throw "Expected 23 route-resolution tests; passed $script:passed."}
Write-Host ("Intel EDC route-resolution tests: {0}/23 PASS" -f $script:passed)
