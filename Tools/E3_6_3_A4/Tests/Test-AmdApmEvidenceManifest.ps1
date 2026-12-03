[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\AmdApmBytePin.psm1') -Force -ErrorAction Stop
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Assert-Rejects{param([scriptblock]$Action,[string]$Message);$rejected=$false;try{& $Action}catch{$rejected=$true};Assert-True $rejected $Message}
function New-Sample{
 $ids=@('24593','24594')
 $rows=@($ids|ForEach-Object{
  $url='https://docs.amd.com/api/khub/documents/'+$_+'/content'
  [pscustomobject]@{volume=if($_ -eq '24593'){2}else{3};publication=$_;status='BLOCKED_HTTP_403';requested_pdf_url=$url;first_final_url=$url;second_final_url=$url;first_transport='System.Net.HttpClient';second_transport='System.Net.HttpWebRequest';first_status_code=403;second_status_code=403;source_use_permission='NOT_ADJUDICATED';corpus_use_allowed=$false}
 })
 [pscustomobject]@{schema='SHARNOU.AMD_APM_PER_VOLUME_BYTE_PIN_EVIDENCE';schema_version='1.0.0';repository='Sharnou/Sharnou-Compiler';branch='audit/h4-e36-2-decoder-contract';source_head_sha='1234567890abcdef1234567890abcdef12345678';source_workflow_run_id='12345';candidate_count=2;byte_pinned_count=0;blocked_count=2;status='PARTIAL';first_transport='System.Net.HttpClient';second_transport='System.Net.HttpWebRequest';raw_pdf_retained_or_uploaded=$false;canonical_source_register_modified=$false;corpus_use_allowed=$false;results=$rows}
}
$s=New-Sample
$r=Test-AmdApmEvidenceManifest -Manifest $s -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id
Assert-True ($r.valid -and $r.candidate_count -eq 2 -and $r.blocked_count -eq 2 -and $r.byte_pinned_count -eq 0 -and $r.status -eq 'PARTIAL') 'two blocked official documents validate as PARTIAL'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.source_head_sha='0'*40
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'wrong source head rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.source_workflow_run_id='999'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'wrong workflow run rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results=@($bad.results|Select-Object -Skip 1)
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'missing volume row rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[1].publication='24593'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'duplicate publication identity rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].requested_pdf_url='https://example.com/fake.pdf'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'unapproved route host rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].second_transport='System.Net.HttpClient'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'blocked evidence row transport provenance mismatch rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].corpus_use_allowed=$true
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'corpus-use promotion rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.blocked_count=1
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'aggregate count mismatch rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.status='ALL_CANDIDATE_BYTES_PINNED'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'false all-pinned status rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.raw_pdf_retained_or_uploaded=$true
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'raw PDF retention rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].status='UNKNOWN'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'unknown row status rejected'
$partial=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json
$row=$partial.results[0]
$row.status='BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED';$row.first_status_code=200;$row.second_status_code=200
Add-Member -InputObject $row -NotePropertyName sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName first_sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName second_sha256 -NotePropertyValue ('a'*64)
Add-Member -InputObject $row -NotePropertyName byte_length -NotePropertyValue 5000
Add-Member -InputObject $row -NotePropertyName first_byte_length -NotePropertyValue 5000
Add-Member -InputObject $row -NotePropertyName second_byte_length -NotePropertyValue 5000
Add-Member -InputObject $row -NotePropertyName first_content_type -NotePropertyValue 'application/pdf'
Add-Member -InputObject $row -NotePropertyName second_content_type -NotePropertyValue 'application/pdf'
$partial.byte_pinned_count=1;$partial.blocked_count=1
$ok=Test-AmdApmEvidenceManifest -Manifest $partial -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id
Assert-True ($ok.byte_pinned_count -eq 1 -and $ok.blocked_count -eq 1) 'one byte-pinned document can be retained in a PARTIAL batch'
$partial.results[0].second_sha256='b'*64
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $partial -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'independent SHA mismatch rejected'
$bad=$s|ConvertTo-Json -Depth 20|ConvertFrom-Json;$bad.results[0].first_final_url='https://example.com/redirect.pdf'
Assert-Rejects {Test-AmdApmEvidenceManifest -Manifest $bad -ExpectedHead $s.source_head_sha -ExpectedRunId $s.source_workflow_run_id} 'unapproved final redirect rejected'
if($script:passed -ne 15){throw ('Expected 15 assertions; actual '+$script:passed)}
Write-Host ('A4 AMD evidence-manifest mutation tests: '+$script:passed+'/15 PASS')