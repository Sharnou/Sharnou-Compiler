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
Assert-True ($changeDocument.identity_note -like '*Document Number 252046-085*' -and $changeDocument.revision -eq '085') 'source identity register preserves the resolved 252046-085 cover and revision identity'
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

$syntheticBlocked = New-IntelBlockedManifestEntry -Document $documents[0] -Attempts @(
    [pscustomobject]@{ url=$documents[0].url; http_status=403; content_type='text/html'; outcome='HTTP_BLOCKED'; detail='HTTP 403' }
)
Assert-True ($syntheticBlocked.status -eq 'BLOCKED') 'one inaccessible source receives an explicit BLOCKED row'
Assert-True ($null -eq $syntheticBlocked.sha256 -and $null -eq $syntheticBlocked.byte_length -and $null -eq $syntheticBlocked.final_url) 'BLOCKED rows contain no fabricated byte identity'
$syntheticPinned = New-IntelPdfManifestEntry -Document $documents[1] -Bytes $sample -StatusCode 200 -ContentType 'application/pdf' -FinalUrl $documents[1].url -RetrievedUtc '2026-12-03T00:00:00.0000000Z' -MinimumBytes 16
$syntheticPinned | Add-Member -NotePropertyName status -NotePropertyValue 'BYTE_PINNED' -Force
$syntheticPinned | Add-Member -NotePropertyName successful_candidate_url -NotePropertyValue $documents[1].url -Force
$partialSummary = Get-IntelManifestSummary -Entries @($syntheticPinned,$syntheticBlocked) -ExpectedDocumentCount 2
Assert-True ($partialSummary.status -eq 'PARTIAL' -and $partialSummary.pinned_count -eq 1 -and $partialSummary.blocked_count -eq 1) 'partial acquisition remains PARTIAL when any mandatory document is blocked'
$completeSummary = Get-IntelManifestSummary -Entries @($syntheticPinned) -ExpectedDocumentCount 1
Assert-True ($completeSummary.status -eq 'PASS' -and $completeSummary.complete -eq $true) 'PASS is reserved for a complete inventory with no blocked documents'
Assert-Throws { Get-IntelManifestSummary -Entries @($syntheticPinned,$syntheticBlocked,$syntheticBlocked) -ExpectedDocumentCount 3 } 'duplicate document IDs are rejected from a manifest'
Assert-Throws { Get-IntelManifestSummary -Entries @($syntheticPinned) -ExpectedDocumentCount 2 } 'missing mandatory document rows prevent manifest completion'
Assert-True (@($documents | Where-Object { $_.document_id -eq '332689' })[0].candidate_urls.Count -ge 1) 'inaccessible candidate remains represented with its official URL'
$knownAlternative = @($documents | Where-Object { $_.document_id -eq '336345' })[0]
Assert-True ($knownAlternative.candidate_urls.Count -eq 2 -and $knownAlternative.candidate_urls[1] -like 'https://cdrdv2-public.intel.com/336345/*') 'known official direct PDF alternative is tried after the legacy endpoint'
Assert-True (@($knownAlternative.candidate_urls | Select-Object -Unique).Count -eq $knownAlternative.candidate_urls.Count) 'candidate URL lists are deterministic and duplicate-free'

$sourceRegisterPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Docs\H4.0-E.3.6.2-R3-Official-Source-Pin-Discovery-Register.json'
$sourceRegister = Get-Content -LiteralPath $sourceRegisterPath -Raw -Encoding UTF8 | ConvertFrom-Json
$coverAudit = $sourceRegister.intel.specification_update_discovery.cover_revision_audit
$auditedPins = @($sourceRegister.intel.specification_update_discovery.additional_successful_byte_pins | Where-Object { $null -ne $_.cover_revision_audit })
Assert-True ($coverAudit.status -eq 'COMPLETE_FOR_ALL_12_NEWLY_PINNED_CANDIDATES' -and $coverAudit.audited_candidate_count -eq 12 -and $auditedPins.Count -eq 12) 'A3.4.1-B records a complete cover and revision audit for all twelve additional pins'
$addendumAudit = @($auditedPins | Where-Object { $_.document_id -eq '612204' })[0].cover_revision_audit
Assert-True ($addendumAudit.printed_revision -eq '003' -and $addendumAudit.printed_document_number -eq '612204-003' -and $addendumAudit.status -eq 'CONTENT_IDENTITY_VERIFIED_FILENAME_ALIAS_MISMATCH' -and $addendumAudit.identity_note -like '*612204-002*') '612204 URL filename token is kept distinct from the verified 003 PDF identity'
$jasperAudit = @($auditedPins | Where-Object { $_.document_id -eq '634542' })[0].cover_revision_audit
Assert-True ($jasperAudit.printed_document_number -eq '634542-001' -and $jasperAudit.printed_revision -eq '0.5') '634542 document-number suffix is not misreported as the printed revision'

if ($script:passed -ne 37) { throw "Expected 37 source-manifest regression tests; passed $script:passed." }
Write-Host ("Intel source-manifest tests: {0}/37 PASS" -f $script:passed)
