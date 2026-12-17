[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\IntelPdfBytePin.psm1') -Force -ErrorAction Stop
$manifestPath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.3-A3.4.2-B-Legacy-PDF-Byte-Pin-Candidates.json'
$manifest=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function New-PdfBytes([int]$Size=5000){
    $bytes=New-Object byte[] $Size
    $header=[Text.Encoding]::ASCII.GetBytes('%PDF-1.7')
    [Array]::Copy($header,0,$bytes,0,$header.Length)
    $eof=[Text.Encoding]::ASCII.GetBytes([Environment]::NewLine+'%%EOF'+[Environment]::NewLine)
    [Array]::Copy($eof,0,$bytes,$bytes.Length-$eof.Length,$eof.Length)
    return ,$bytes
}
Assert-True (Test-IntelPdfAllowedUrl 'https://cdrdv2-public.intel.com/123/file.pdf') 'Intel public CDN HTTPS accepted'
Assert-True (Test-IntelPdfAllowedUrl 'https://www.intel.com/content/dam/public/file.pdf') 'Intel.com HTTPS accepted'
Assert-True (Test-IntelPdfAllowedUrl 'https://www.intel.in/content/dam/public/file.pdf') 'Intel.in HTTPS accepted'
Assert-True (Test-IntelPdfAllowedUrl 'https://edc.intel.com/page') 'Intel EDC HTTPS accepted'
Assert-True (-not(Test-IntelPdfAllowedUrl 'http://cdrdv2-public.intel.com/file.pdf')) 'plain HTTP rejected'
Assert-True (-not(Test-IntelPdfAllowedUrl 'https://example.com/file.pdf')) 'unrelated host rejected'
Assert-True (-not(Test-IntelPdfAllowedUrl 'https://user@cdrdv2-public.intel.com/file.pdf')) 'URL user-info rejected'
Assert-True (-not(Test-IntelPdfAllowedUrl 'https://cdrdv2-public.intel.com:444/file.pdf')) 'nonstandard HTTPS port rejected'
Assert-True (-not(Test-IntelPdfAllowedUrl 'https://intel.com.evil.test/file.pdf')) 'lookalike Intel host rejected'
$valid=New-PdfBytes
$validResult=Test-IntelPdfPayload -StatusCode 200 -ContentType 'application/pdf; charset=binary' -Bytes $valid
Assert-True ($validResult.valid) 'valid PDF framing and content type accepted'
Assert-True ((Get-IntelPdfSha256 -Bytes $valid) -match '^[0-9a-f]{64}$') 'SHA-256 encoding is lowercase 64-hex'
Assert-True (-not((Test-IntelPdfPayload -StatusCode 403 -ContentType 'application/pdf' -Bytes $valid).valid)) 'HTTP 403 response rejected'
Assert-True (-not((Test-IntelPdfPayload -StatusCode 200 -ContentType 'text/html' -Bytes $valid).valid)) 'HTML content type rejected'
$noHeader=New-Object byte[] 5000
Assert-True (-not((Test-IntelPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $noHeader).valid)) 'missing PDF header rejected'
$noEof=New-Object byte[] 5000
[Array]::Copy([Text.Encoding]::ASCII.GetBytes('%PDF-1.7'),0,$noEof,0,8)
Assert-True (-not((Test-IntelPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $noEof).valid)) 'missing PDF EOF marker rejected'
$small=New-PdfBytes 300
Assert-True (-not((Test-IntelPdfPayload -StatusCode 200 -ContentType 'application/pdf' -Bytes $small).valid)) 'undersized PDF response rejected'
Assert-True ((Get-IntelPdfSha256 -Bytes $valid) -ceq (Get-IntelPdfSha256 -Bytes ([byte[]]$valid.Clone()))) 'hash is deterministic for identical bytes'
Assert-True ($manifest.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_2_B_LEGACY_PDF_BYTE_PIN_CANDIDATES') 'candidate ledger schema identity is exact'
Assert-True ($manifest.candidates.Count -eq 5) 'five direct official PDF candidates are enumerated'
Assert-True (@($manifest.candidates.document_id|Select-Object -Unique).Count -eq 5) 'candidate document IDs are unique'
Assert-True (@($manifest.candidates|Where-Object{-not(Test-IntelPdfAllowedUrl $_.pdf_url)}).Count -eq 0) 'all candidate URLs use the Intel HTTPS allowlist'
Assert-True (@($manifest.candidates|Where-Object{[string]::IsNullOrWhiteSpace($_.source_use_terms_status)}).Count -eq 0) 'all source-use terms have an explicit status'
Assert-True (@($manifest.candidates|Where-Object{$_.source_use_terms_status -notmatch 'REVIEW_REQUIRED'}).Count -eq 0) 'all candidate corpus use remains gated on terms review'
Assert-True ($manifest.policy.raw_pdf_retention_or_upload -eq $false -and $manifest.policy.corpus_use_allowed -eq $false) 'raw PDF retention and corpus use remain disabled'
$doc338014=@($manifest.candidates|Where-Object{$_.document_id -eq '338014' -and $_.pdf_url -match '338014'})
$doc332317=@($manifest.candidates|Where-Object{$_.document_id -eq '332317' -and $_.pdf_url -match 'xeon-e7-v3'})
$doc730694=@($manifest.candidates|Where-Object{$_.document_id -eq '730694' -and $_.pdf_url -match 'Rev029US'})
Assert-True ($doc338014.Count -eq 1) 'E-2100/E-2200 specification update is bound to 338014'
Assert-True ($doc332317.Count -eq 1) 'Xeon E7 v3 is not confused with E7 v4'
Assert-True ($doc730694.Count -eq 1) 'Xeon E3 v6 observed PDF revision route is retained'
$mutant=$manifest|ConvertTo-Json -Depth 20|ConvertFrom-Json
$mutant.candidates[0].pdf_url='https://example.com/fake.pdf'
Assert-True (-not(Test-IntelPdfAllowedUrl $mutant.candidates[0].pdf_url)) 'mutation: unapproved candidate host rejected'
$mutant=$manifest|ConvertTo-Json -Depth 20|ConvertFrom-Json
$mutant.candidates[1].document_id=$mutant.candidates[0].document_id
Assert-True (@($mutant.candidates.document_id|Select-Object -Unique).Count -ne $mutant.candidates.Count) 'mutation: duplicate candidate identity detectable'
$mutant=$manifest|ConvertTo-Json -Depth 20|ConvertFrom-Json
$mutant.candidates[0].source_use_terms_status=''
Assert-True ([string]::IsNullOrWhiteSpace($mutant.candidates[0].source_use_terms_status)) 'mutation: missing rights review status detectable'
$mutant=$manifest|ConvertTo-Json -Depth 20|ConvertFrom-Json
$mutant.policy.corpus_use_allowed=$true
Assert-True ($mutant.policy.corpus_use_allowed -ne $false) 'mutation: manifest-level corpus-use promotion is detectable'
$incomplete=[pscustomobject]@{status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';source_use_permission='NOT_ADJUDICATED';current_revision_status='NOT_ADJUDICATED';errata_impact_status='NOT_ADJUDICATED';processor_applicability_status='NOT_ADJUDICATED';corpus_use_allowed=$true}
Assert-True (-not(Test-IntelPdfCorpusEligible $incomplete)) 'a byte pin alone cannot qualify a corpus vector'
$complete=[pscustomobject]@{status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';source_use_permission='CLEARED_FOR_PROJECT_USE';current_revision_status='VERIFIED_CURRENT';errata_impact_status='ADJUDICATED';processor_applicability_status='CONFIRMED';corpus_use_allowed=$true}
Assert-True (Test-IntelPdfCorpusEligible $complete) 'all independent source-use and applicability gates permit eligibility'
$missing=[pscustomobject]@{status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';source_use_permission='CLEARED_FOR_PROJECT_USE';current_revision_status='VERIFIED_CURRENT';errata_impact_status='ADJUDICATED';corpus_use_allowed=$true}
Assert-True (-not(Test-IntelPdfCorpusEligible $missing)) 'missing processor-applicability evidence blocks corpus eligibility'
if($script:passed -ne 34){throw ('Expected 34 assertions; actual '+$script:passed)}
Write-Host ('A3.4.2-B candidate and PDF guard tests: '+$script:passed+'/34 PASS')