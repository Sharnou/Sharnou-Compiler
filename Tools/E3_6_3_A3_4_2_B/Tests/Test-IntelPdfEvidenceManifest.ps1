[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\IntelPdfBytePin.psm1') -Force -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
function New-Sample{
    $ids=@('714071','334663','730694','332317','338014')
    $rows=@($ids|ForEach-Object{[pscustomobject]@{
        document_id=$_;status='BLOCKED_HTTP_403'
        requested_url=('https://cdrdv2-public.intel.com/'+$_+'/candidate.pdf')
        first_final_url=('https://cdrdv2-public.intel.com/'+$_+'/candidate.pdf')
        second_final_url=('https://cdrdv2-public.intel.com/'+$_+'/candidate.pdf')
        first_transport='System.Net.HttpClient';second_transport='System.Net.HttpWebRequest'
        first_status_code=403;second_status_code=403;first_byte_length=0;second_byte_length=0
        source_use_permission='NOT_ADJUDICATED';corpus_use_allowed=$false
    }})
    [pscustomobject]@{
        schema='SHARNOU.INTEL_LEGACY_PDF_BYTE_PIN_EVIDENCE';schema_version='1.0.0'
        repository='Sharnou/Sharnou-Compiler';branch='audit/h4-e36-2-decoder-contract'
        source_head_sha='c66a23de1014e3e2cfc68296089f134796485b78';source_workflow_run_id='47119083458'
        candidate_count=5;byte_pinned_count=0;blocked_count=5;status='PARTIAL'
        first_transport='System.Net.HttpClient';independent_second_transport='System.Net.HttpWebRequest'
        raw_pdf_retained_or_uploaded=$false;canonical_source_register_modified=$false
        source_use_permission_adjudicated=$false;corpus_frozen=$false;decoder_implementation_started=$false
        results=$rows
    }
}
$sample=New-Sample
$r=Test-IntelPdfEvidenceManifest -Manifest $sample -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'
Assert-True ($r.valid -and $r.candidate_count -eq 5 -and $r.blocked_count -eq 5 -and $r.byte_pinned_count -eq 0) 'five-row 403 evidence is accepted as PARTIAL'
Assert-True ($r.status -eq 'PARTIAL') 'blocked access never becomes a source-set PASS'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.source_head_sha='0'*40
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'wrong acquisition head rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.source_workflow_run_id='1'
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'wrong acquisition run rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results=@($bad.results|Select-Object -Skip 1)
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'missing source row rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[1].document_id=$bad.results[0].document_id
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'duplicate document ID rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;Add-Member -InputObject $bad.results[0] -NotePropertyName sha256 -NotePropertyValue ('a'*64)
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'blocked row cannot claim a canonical hash'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].corpus_use_allowed=$true
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'corpus-use promotion rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].second_transport='System.Net.HttpClient'
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'transport provenance mismatch rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.blocked_count=4
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'aggregate count mismatch rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.status='ALL_CANDIDATE_BYTES_PINNED'
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'false source-set PASS rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;Add-Member -InputObject $bad.results[0] -NotePropertyName bytes -NotePropertyValue ([byte[]](1,2,3))
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'raw PDF bytes cannot appear in JSON evidence'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.raw_pdf_retained_or_uploaded=$true
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'raw PDF retention rejected'
$bad=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].status='UNKNOWN'
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $bad -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'unknown row status rejected'
$partial=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json
$row=$partial.results[0]
$row.status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';$row.first_status_code=200;$row.second_status_code=200
Add-Member -InputObject $row -NotePropertyName first_content_type -NotePropertyValue 'application/pdf'
Add-Member -InputObject $row -NotePropertyName second_content_type -NotePropertyValue 'application/pdf'
Add-Member -InputObject $row -NotePropertyName first_sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName second_sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName byte_length -NotePropertyValue 5000
$row.first_byte_length=5000;$row.second_byte_length=5000
$partial.byte_pinned_count=1;$partial.blocked_count=4
$accepted=Test-IntelPdfEvidenceManifest -Manifest $partial -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'
Assert-True ($accepted.byte_pinned_count -eq 1 -and $accepted.blocked_count -eq 4) 'partial results may contain a single independently verified pin'
$partial.results[0].second_sha256='b'*64
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $partial -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'independent SHA mismatch rejected'
$partial=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json
$partial.results[0].first_status_code=200;$partial.results[0].second_status_code=200
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $partial -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'HTTP-403 status without HTTP-403 response rejected'
$partial=$sample|ConvertTo-Json -Depth 20|ConvertFrom-Json
$partial.results[0].first_final_url='https://example.com/fake.pdf'
Assert-Rejects {Test-IntelPdfEvidenceManifest -Manifest $partial -ExpectedHead 'c66a23de1014e3e2cfc68296089f134796485b78' -ExpectedRunId '47119083458'} 'redirect outside Intel HTTPS allowlist rejected'
if($script:passed -ne 18){throw ('Expected 18 assertions; actual '+$script:passed)}
Write-Host ('A3.4.2-B byte-evidence artifact tests: '+$script:passed+'/18 PASS')