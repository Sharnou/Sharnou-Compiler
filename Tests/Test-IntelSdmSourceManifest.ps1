[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module -Name (Join-Path $PSScriptRoot '..\Tools\E3_6_3\IntelSourcePin.psm1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $PSScriptRoot '..\Tools\E3_6_3\IndependentIntelDigest.psm1') -Force -ErrorAction Stop

$script:passed = 0
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}
function Assert-Throws {
    param([scriptblock]$Action, [string]$Message)
    $thrown = $false
    try { & $Action } catch { $thrown = $true }
    if (-not $thrown) { throw $Message }
    $script:passed++
    Write-Host ("PASS: {0}" -f $Message)
}

$sampleText = @('%PDF-1.7', '1 0 obj', '<< /Type /Catalog >>', 'endobj', '%%EOF') -join [char]10
$sampleText += [char]10
$sample = [Text.Encoding]::ASCII.GetBytes($sampleText)
Assert-ValidPdfBytes -Bytes $sample
Assert-True ((Get-Sha256Hex -Bytes $sample) -eq '904636248025ad20fb9c6bd8b700179a2a42edb5df3636e926c7e09055ee3f75') 'SHA-256 helper matches a fixed known digest'

$documents = @(Get-IntelSdmDocuments)
Assert-True ($documents.Count -eq 4) 'source table contains exactly four instruction-reference volumes'
Assert-True ((@($documents.document_id) -join ',') -eq '253666-093US,253667-093US,326018-093US,334569-093US') 'source document identities are pinned and ordered'
Assert-True ((@($documents.url | Select-Object -Unique).Count) -eq 4) 'source URLs are unique'

$record = New-IntelPdfManifestEntry -Document $documents[0] -Bytes $sample -StatusCode 200 -ContentType 'application/pdf' -FinalUrl $documents[0].url -RetrievedUtc '2026-12-03T00:00:00.0000000Z' -MinimumBytes 16
Assert-True ($record.byte_length -eq $sample.Length) 'manifest records exact raw byte length'
Assert-True ($record.sha256 -eq (Get-Sha256Hex -Bytes $sample)) 'manifest records SHA-256 of exact raw bytes'
Assert-True ($record.raw_pdf_retained_or_uploaded -eq $false) 'manifest states raw PDF bytes are not retained or uploaded'
Assert-True (-not ($record.PSObject.Properties.Name -contains 'bytes')) 'manifest does not embed raw PDF contents'

Assert-Throws { Assert-ValidPdfBytes -Bytes ([Text.Encoding]::ASCII.GetBytes('<html>not a PDF</html>')) } 'HTML error response rejected as non-PDF'
Assert-Throws { Assert-ValidPdfBytes -Bytes ([Text.Encoding]::ASCII.GetBytes('%PDF-1.7 no EOF marker')) } 'truncated PDF without EOF marker rejected'
Assert-Throws { New-IntelPdfManifestEntry -Document $documents[0] -Bytes $sample -StatusCode 200 -ContentType 'text/html' -FinalUrl $documents[0].url -RetrievedUtc '2026-12-03T00:00:00.0000000Z' -MinimumBytes 16 } 'unexpected content type rejected'

$expectedIdentity = [pscustomobject]@{ document_id='fixture.pdf'; byte_length=[int64]$sample.LongLength; sha256=(Get-IndependentSha256 -Bytes $sample) }
Assert-True ((Assert-DocumentByteIdentity -Document $expectedIdentity -Bytes $sample) -eq $expectedIdentity.sha256) 'independent digest verifier accepts exact byte identity'
$wrongHash = [pscustomobject]@{ document_id='fixture.pdf'; byte_length=[int64]$sample.LongLength; sha256=('0' * 64) }
Assert-Throws { Assert-DocumentByteIdentity -Document $wrongHash -Bytes $sample } 'independent digest verifier rejects wrong SHA-256'
$wrongLength = [pscustomobject]@{ document_id='fixture.pdf'; byte_length=([int64]$sample.LongLength + 1); sha256=(Get-IndependentSha256 -Bytes $sample) }
Assert-Throws { Assert-DocumentByteIdentity -Document $wrongLength -Bytes $sample } 'independent digest verifier rejects wrong byte length'

if ($script:passed -ne 14) { throw "Expected 14 source-manifest regression tests; passed $script:passed." }
Write-Host ("Intel source-manifest tests: {0}/14 PASS" -f $script:passed)
