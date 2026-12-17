[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$matrixPath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.2-R3-Technical-Disposition-Matrix.json'
$docPath=Join-Path $PSScriptRoot '..\..\..\Docs\H4.0-E.3.6.2-R3-Evidence-Only-Technical-Adjudication.md'
if(-not(Test-Path -LiteralPath $matrixPath)){throw 'R3 matrix is missing.'}
if(-not(Test-Path -LiteralPath $docPath)){throw 'R3 adjudication document is missing.'}
$j=Get-Content -LiteralPath $matrixPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
$d=Get-Content -LiteralPath $docPath -Raw -Encoding UTF8
$script:passed=0
function Assert-True{param([bool]$Condition,[string]$Message);if(-not $Condition){throw $Message};$script:passed++;Write-Host ('PASS: '+$Message)}
function Test-OutcomeContract($x){
 if($null -eq $x.rows -or $x.rows.Count -ne 86){return $false}
 $valid=@('ACCEPT','REVISE','DEFER','EXCLUDE')
 if(@($x.rows|Where-Object{$valid -notcontains $_.adjudication_outcome}).Count -ne 0){return $false}
 foreach($r in $x.rows){
  switch($r.technical_disposition){
   'CONTRACT_ENFORCED_TEST_MAPPED' {if($r.adjudication_outcome -ne 'ACCEPT'){return $false}}
   'CLOSED_BY_LATER_MILESTONE' {if($r.adjudication_outcome -ne 'ACCEPT' -or @($r.superseding_evidence).Count -eq 0){return $false}}
   'PARTIAL_EVIDENCE_OR_IMPLEMENTATION_GAP' {if($r.adjudication_outcome -ne 'DEFER' -or @($r.limitation_records).Count -eq 0 -or [string]::IsNullOrWhiteSpace($r.next_gate)){return $false}}
   'DEFERRED_PENDING_EXTERNAL_OR_NATIVE_EVIDENCE' {if($r.adjudication_outcome -ne 'DEFER' -or @($r.limitation_records).Count -eq 0 -or [string]::IsNullOrWhiteSpace($r.next_gate)){return $false}}
   'OPTIONAL_GOVERNANCE_NOT_A_TECHNICAL_PREREQUISITE' {if($r.adjudication_outcome -ne 'EXCLUDE'){return $false}}
   default {return $false}
  }
 }
 return $true
}
Assert-True ($j.artifact -eq 'SHARNOU.H4.E3.6.2.R3.EVIDENCE_ONLY_TECHNICAL_DISPOSITION') 'R3 matrix identity is valid'
Assert-True ($j.rows.Count -eq 86 -and $j.result.requirement_count -eq 86) 'all 86 requirement rows are retained'
Assert-True (@($j.rows.requirement_id|Select-Object -Unique).Count -eq 86) 'requirement identities are unique'
Assert-True ($null -ne $j.governing_policy.technical_adjudication_outcomes -and $j.governing_policy.technical_adjudication_outcomes.Count -eq 4) 'four normative technical outcomes are declared'
Assert-True ((@($j.governing_policy.technical_adjudication_outcomes|ForEach-Object{$_.code}|Sort-Object) -join ',') -eq 'ACCEPT,DEFER,EXCLUDE,REVISE') 'outcome enum is closed and exact'
Assert-True (Test-OutcomeContract $j) 'every row outcome maps correctly to its evidence/implementation state'
$counts=@{ACCEPT=0;REVISE=0;DEFER=0;EXCLUDE=0}
foreach($r in $j.rows){$counts[$r.adjudication_outcome]++}
Assert-True ($counts.ACCEPT -eq 69 -and $counts.REVISE -eq 0 -and $counts.DEFER -eq 16 -and $counts.EXCLUDE -eq 1) 'outcome totals are 69/0/16/1'
Assert-True ($j.result.adjudication_outcome_counts.ACCEPT -eq 69 -and $j.result.adjudication_outcome_counts.REVISE -eq 0 -and $j.result.adjudication_outcome_counts.DEFER -eq 16 -and $j.result.adjudication_outcome_counts.EXCLUDE -eq 1) 'machine summary matches derived row counts'
Assert-True ($j.result.technical_state -eq 'NOT_FULLY_QUALIFIED') 'remaining deferred requirements keep dossier not fully qualified'
Assert-True (@($j.rows|Where-Object{$_.adjudication_outcome -eq 'REVISE'}).Count -eq 0) 'no unsupported defect/contradiction is fabricated'
Assert-True (@($j.rows|Where-Object{$_.adjudication_outcome -eq 'EXCLUDE' -and $_.requirement_id -ne 'R24-008'}).Count -eq 0) 'only optional owner governance is excluded'
Assert-True (@($j.rows|Where-Object{$_.adjudication_outcome -eq 'DEFER' -and @($_.limitation_records).Count -eq 0}).Count -eq 0) 'every deferred row has an explicit limitation'
Assert-True (@($j.rows|Where-Object{$_.adjudication_outcome -eq 'DEFER' -and [string]::IsNullOrWhiteSpace($_.next_gate)}).Count -eq 0) 'every deferred row has a named next gate'
Assert-True (@($j.rows|Where-Object{$_.adjudication_outcome -eq 'ACCEPT' -and $_.technical_disposition -eq 'CONTRACT_ENFORCED_TEST_MAPPED' -and ($_.existing_test_binding_count -lt 1)}).Count -eq 0) 'contract-level acceptances have at least one mapped test'
Assert-True ($j.governing_policy.owner_acceptance_required_for_technical_qualification -eq $false -and $j.governing_policy.owner_acceptance_required_for_corpus_freeze -eq $false -and $j.governing_policy.owner_acceptance_claimed -eq $false) 'owner acceptance is neither required nor claimed'
Assert-True ($d.Contains('## 2. Normative evidence-based adjudication outcomes') -and $d.Contains('ACCEPT') -and $d.Contains('REVISE') -and $d.Contains('DEFER') -and $d.Contains('EXCLUDE')) 'human-readable policy declares all four outcomes'
Assert-True ($d.Contains('Zero rows are marked REVISE')) 'human-readable policy explains the zero-REVISE result'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json
$bad.rows[0].adjudication_outcome='APPROVED'
Assert-True (-not(Test-OutcomeContract $bad)) 'mutation: unknown outcome rejected'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json
$bad.rows[0].adjudication_outcome='DEFER'
Assert-True (-not(Test-OutcomeContract $bad)) 'mutation: contract acceptance cannot be silently deferred without a new evidence classification'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json
$bad.rows[0].existing_test_binding_count=0
Assert-True (@($bad.rows|Where-Object{$_.adjudication_outcome -eq 'ACCEPT' -and $_.technical_disposition -eq 'CONTRACT_ENFORCED_TEST_MAPPED' -and $_.existing_test_binding_count -lt 1}).Count -gt 0) 'mutation: unsupported contract ACCEPT is detectable'
$bad=$j|ConvertTo-Json -Depth 60|ConvertFrom-Json
$bad.rows=@($bad.rows|Select-Object -Skip 1)
Assert-True (-not(Test-OutcomeContract $bad)) 'mutation: deleted requirement row is rejected'
if($script:passed -ne 21){throw ('Expected 21 assertions; actual '+$script:passed)}
Write-Host ('R3 evidence-only adjudication tests: '+$script:passed+'/21 PASS')