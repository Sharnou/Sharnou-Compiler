[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\SourceActivityScope.psm1') -Force -ErrorAction Stop
$script:passed=0
function Assert-True { param([bool]$Condition,[string]$Message); if(-not $Condition){throw $Message}; $script:passed++; Write-Host ('PASS: '+$Message) }
function Assert-Rejects { param([scriptblock]$Action,[string]$Message); $failed=$false; try{& $Action}catch{$failed=$true}; Assert-True $failed $Message }
Assert-Rejects { Assert-SourceNetworkAcquisitionDisabled -Authority INTEL } 'Intel source retrieval fails closed'
Assert-Rejects { Assert-SourceNetworkAcquisitionDisabled -Authority AMD } 'AMD source retrieval fails closed'
$missing=Join-Path $env:TEMP 'missing-source-activity-policy.json'
Assert-Rejects { Assert-SourceActivityPolicy -PolicyPath $missing } 'missing policy file fails closed'
if($script:passed -ne 3){throw ('Expected 3 assertions; actual '+$script:passed)}
Write-Host ('A3.4.6-B network-disable tests: '+$script:passed+'/3 PASS')