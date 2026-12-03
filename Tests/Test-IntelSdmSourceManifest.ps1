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
Assert-True ($documents.Count -eq 46) 'source table contains 46 Intel SDM and product Specification Update PDFs'
Assert-True ((@($documents | Select-Object -First 14 | ForEach-Object { $_.document_id }) -join ',') -eq '253665-093US,253666-093US,253667-093US,326018-093US,334569-093US,253668-093US,253669-093US,326019-093US,332831-093US,335592-093US,252046-085,682436-041,792254-026,834774-025') 'base Intel manual and three original Specification Update identities remain pinned and ordered'
Assert-True ((@($documents.url | Select-Object -Unique).Count) -eq 46) 'all source URLs are unique and fixed'
$changeDocument = @($documents | Where-Object { $_.document_id -eq '252046-085' })[0]
Assert-True ($changeDocument.identity_note -like '*Resolved from the exact official linked PDF*') 'documentation-change identity is resolved from the official linked PDF cover and revision history'
Assert-True ($changeDocument.revision -eq '085') 'documentation-change document is normalized to the verified 085 revision'
$specUpdates = @($documents | Where-Object { $_.volume -like 'SPEC-*' })
Assert-True ($specUpdates.Count -eq 35) '35 linked Intel product Specification Update candidates are explicitly classified'
$candidateDocuments = @($documents | Where-Object { $_.volume -like 'SPEC-CANDIDATE-*' })
Assert-True ($candidateDocuments.Count -eq 32) '32 previously unpinned linked Intel Specification Update candidates are added'
$expectedCandidateIds = @('332689','334663','336345','336562','337346','338025','338848','338854','341079','612204','613537','615213','631123','634542','634808','634897','636674','637780','709192','714069','714071','740518','764616','772415','793902','820922','827538','835486','843306','869992','914196','917802')
Assert-True ((@($candidateDocuments.document_id | Sort-Object) -join ',') -eq ($expectedCandidateIds -join ',')) 'all 32 numeric candidate IDs match the pinned census in deterministic order'
Assert-True (@($candidateDocuments | Where-Object { $_.revision -ne 'NOT_YET_READ_FROM_PDF' -or $_.publication_date -ne 'NOT_YET_READ_FROM_PDF' }).Count -eq 0) 'unknown document revisions and dates are not guessed before PDF cover analysis'
$verifierText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\Tools\E3_6_3\Verify-IntelSdmManifest.ps1'))
Assert-True ($verifierText -like '*Document Number 252046-085*' -and $verifierText -notlike '*identity conflict remains*') 'verification output preserves the resolved 252046-085 document identity'
Assert-True (@($documents | Where-Object { $_.volume -in @('1','3A','3B','3C','3D','4') }).Count -eq 6) 'all remaining Intel architecture, system-programming, and MSR volumes are present'
Assert-True (@($documents | Where-Object { $_.volume -eq 'DOC-CHANGES' }).Count -eq 1) 'exactly one documentation-change source is registered'

$parseErrors = @()
[System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\Tools\E3_6_3\Verify-IntelSdmManifest.ps1'),
    [ref]$null,
    [ref]$parseErrors
) | Out-Null
Assert-True ($parseErrors.Count -eq 0) 'independent verification script parses under Windows PowerShell 5.1'

$parseErrors = @()
[System.Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $PSScriptRoot '..\Tools\E3_6_3\Acquire-IntelSdmManifest.ps1'),
    [ref]$null,
    [ref]$parseErrors
) | Out-Null
Assert-True ($parseErrors.Count -eq 0) 'raw byte acquisition script parses under Windows PowerShell 5.1'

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

if ($script:passed -ne 25) { throw "Expected 25 source-manifest regression tests; passed $script:passed." }
Write-Host ("Intel source-manifest tests: {0}/25 PASS" -f $script:passed)
