[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PSScriptRoot '..\SourceActivityScope.psm1') -Force -ErrorAction Stop
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
$policyPath=Join-Path $repoRoot 'Docs\H4.0-E.3.6.3-A3.4.6-B-Source-Use-Activity-Scope-Gate.json'
$intelScript=Join-Path $repoRoot 'Tools\E3_6_3_A3_4_2_B\Acquire-IntelLegacyPdfBytePins.ps1'
$amdScript=Join-Path $repoRoot 'Tools\E3_6_3_A4\Acquire-AmdApmCurrentVolumes.ps1'
$intelWorkflow=Join-Path $repoRoot '.github\workflows\intel-legacy-pdf-byte-pin.yml'
$amdWorkflow=Join-Path $repoRoot '.github\workflows\amd-apm-per-volume-byte-pin.yml'
$p=Assert-SourceActivityPolicy -PolicyPath $policyPath
$intel=Get-Content -LiteralPath $intelScript -Raw -Encoding UTF8
$amd=Get-Content -LiteralPath $amdScript -Raw -Encoding UTF8
$iw=Get-Content -LiteralPath $intelWorkflow -Raw -Encoding UTF8
$aw=Get-Content -LiteralPath $amdWorkflow -Raw -Encoding UTF8
$script:passed=0
function Assert-True { param([bool]$Condition,[string]$Message); if(-not $Condition){throw $Message}; $script:passed++; Write-Host ('PASS: '+$Message) }
function Assert-Rejects { param([scriptblock]$Action,[string]$Message); $failed=$false; try{& $Action}catch{$failed=$true}; Assert-True $failed $Message }

Assert-True ($p.artifact -eq 'SHARNOU.H4.E3.6.3.A3_4_6_B_SOURCE_USE_ACTIVITY_SCOPE_GATE') 'source-activity policy schema identity is exact'
Assert-True ($p.governance.owner_approval_required -eq $false -and $p.governance.owner_attestation_required -eq $false -and $p.governance.financial_commitment_required -eq $false) 'no owner declaration, signature or financial commitment is required'
Assert-True ($p.intel_sdm.pinned_volume_count -eq 10 -and $p.intel_sdm.identity_status -eq 'ACCEPTED_IDENTITY_ONLY') 'Intel SDM byte identities remain accepted only within identity scope'
Assert-True (@($p.intel_sdm.website_terms.clauses|Where-Object{$_.section -eq '4.1.14'}).Count -eq 1) 'Intel automated-search restriction is recorded'
Assert-True (@($p.intel_sdm.website_terms.clauses|Where-Object{$_.section -eq '4.1.16'}).Count -eq 1) 'Intel data-mining restriction is recorded'
Assert-True (@($p.intel_sdm.website_terms.clauses|Where-Object{$_.section -eq '4.1.17'}).Count -eq 1) 'Intel systematic-download restriction is recorded'
Assert-True ($p.intel_sdm.website_terms.relationship_to_specific_sdm_notice -eq 'NOT_ADJUDICATED') 'Intel terms interaction is not presented as a legal conclusion'
Assert-True ($p.intel_sdm.source_activity_dispositions.automated_source_acquisition -eq 'BLOCKED') 'automated Intel source acquisition remains blocked'
Assert-True ($p.intel_sdm.source_activity_dispositions.public_derived_vector_corpus -eq 'DEFER') 'public derived corpus remains deferred'
Assert-True ($p.amd_apm.controlling_notice.observed_restrictions -contains 'The notice states: Reverse engineering or disassembly is prohibited.') 'AMD reverse-engineering prohibition is preserved'
Assert-True ($p.amd_apm.reverse_engineering_scope -like 'EXCLUDE_AMD_APM_DERIVED_WORK*') 'AMD APM-derived reverse engineering is excluded pending permission or new terms'
Assert-True ($p.amd_apm.byte_identity.volume_2.status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED' -and $p.amd_apm.byte_identity.volume_3.status -eq 'BYTE_PINNED_AND_INDEPENDENTLY_REVERIFIED') 'AMD Vol2/Vol3 byte identities are preserved as historical evidence'
Assert-True ($p.amd_apm.byte_identity.volume_5.status -eq 'NDA_RESTRICTED_EXCLUDED') 'NDA-restricted AMD Volume 5 remains excluded'
Assert-True ($p.workflow_safety.network_requests_in_a3_4_6_b_workflows -eq 0) 'A3.4.6-B declares zero source network requests'
Assert-True ($p.corpus_and_decoder.vector_count -eq 0 -and $p.corpus_and_decoder.status -eq 'NOT_FROZEN') 'corpus remains empty and unfrozen'
Assert-True (-not $p.corpus_and_decoder.decoder_implementation_authorized) 'decoder authorization is not inferred'
Assert-True ($intel -match 'SOURCE_ACCESS_DISABLED: INTEL') 'Intel acquisition script has a hard pre-network stop'
Assert-True ($amd -match 'SOURCE_ACCESS_DISABLED: AMD') 'AMD acquisition script has a hard pre-network stop'
Assert-True (-not $iw.Contains('& .\\Tools\\E3_6_3_A3_4_2_B\\Acquire-IntelLegacyPdfBytePins.ps1')) 'Intel workflow does not invoke acquisition'
Assert-True (-not $aw.Contains('& .\\Tools\\E3_6_3_A4\\Acquire-AmdApmCurrentVolumes.ps1')) 'AMD workflow does not invoke acquisition'
Assert-True (-not $iw.Contains('actions/upload-artifact@v4')) 'Intel source-acquisition workflow no longer uploads artifacts'
Assert-True (-not $aw.Contains('actions/upload-artifact@v4')) 'AMD source-acquisition workflow no longer uploads artifacts'
Assert-Rejects { Assert-SourceNetworkAcquisitionDisabled -Authority INTEL } 'Intel network acquisition gate always fails closed'
Assert-Rejects { Assert-SourceNetworkAcquisitionDisabled -Authority AMD } 'AMD network acquisition gate always fails closed'
$bad=$p|ConvertTo-Json -Depth 40|ConvertFrom-Json
$bad.workflow_safety.network_requests_in_a3_4_6_b_workflows=1
$temp=Join-Path $env:TEMP ('bad-source-policy-'+[Guid]::NewGuid().ToString('N')+'.json')
try{[IO.File]::WriteAllText($temp,($bad|ConvertTo-Json -Depth 40),(New-Object System.Text.UTF8Encoding($false)));Assert-Rejects {Assert-SourceActivityPolicy -PolicyPath $temp} 'mutation: any enabled source request is rejected'}finally{Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}
$bad=$p|ConvertTo-Json -Depth 40|ConvertFrom-Json
$bad.governance.owner_approval_claimed=$true
$temp=Join-Path $env:TEMP ('bad-source-policy-'+[Guid]::NewGuid().ToString('N')+'.json')
try{[IO.File]::WriteAllText($temp,($bad|ConvertTo-Json -Depth 40),(New-Object System.Text.UTF8Encoding($false)));Assert-Rejects {Assert-SourceActivityPolicy -PolicyPath $temp} 'mutation: fabricated owner approval is rejected'}finally{Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}
if($script:passed -ne 26){throw ('Expected 26 checks; actual '+$script:passed)}
Write-Host ('A3.4.6-B source-activity scope tests: '+$script:passed+'/26 PASS')