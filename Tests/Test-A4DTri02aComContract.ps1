[CmdletBinding()]
param(
 [Parameter()][string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot),
 [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
 [Parameter()][string]$ReportPath=(Join-Path $RepositoryRoot 'Build/TRI-0.2A/contract-test-report.json'),
 [switch]$SkipGitHeadCheck
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$RepositoryRoot=[IO.Path]::GetFullPath($RepositoryRoot)
$manifestPath=Join-Path $RepositoryRoot 'Manifests/Win64D3D11ComContracts.v1.json'
$schemaPath=Join-Path $RepositoryRoot 'Schemas/Native/Win64D3D11ComContracts.v1.schema.json'
$modulePath=Join-Path $RepositoryRoot 'Tools/SharnouWin64ComContracts.psm1'
foreach ($path in @($manifestPath,$schemaPath,$modulePath)) { if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "TRI-0.2A required source is missing: $path" } }
if (-not $SkipGitHeadCheck) {
 $head=(& git -C $RepositoryRoot rev-parse HEAD).Trim()
 if ($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha) { throw "Exact-head mismatch: expected=$ExpectedHeadSha actual=$head" }
}
Import-Module -Name $modulePath -Force -ErrorAction Stop
$script:Positive=0
$script:Negative=0
$script:Cases=[Collections.Generic.List[object]]::new()
$script:SchemaPath=$schemaPath
$script:ExpectedHeadSha=$ExpectedHeadSha
$script:ManifestPath=$manifestPath
$script:TempRoot=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-tri02a-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:TempRoot -Force | Out-Null
function New-ComClone {
 param($Object)
 $json=ConvertTo-Json -InputObject $Object -Depth 80
 return (ConvertFrom-Json -InputObject $json -AsHashtable -Depth 80)
}
function Find-ComMethod {
 param($Object,[string]$ContractId)
 $found=@($Object.methods | Where-Object { $_['contractId'] -ceq $ContractId })
 if ($found.Count -ne 1) { throw "Fixture cannot resolve method $ContractId." }
 return $found[0]
}
function Find-ComInterface {
 param($Object,[string]$InterfaceName)
 $found=@($Object.interfaces | Where-Object { $_['name'] -ceq $InterfaceName })
 if ($found.Count -ne 1) { throw "Fixture cannot resolve interface $InterfaceName." }
 return $found[0]
}
function Save-ComMutation {
 param($Object,[string]$Path)
 $json=ConvertTo-Json -InputObject $Object -Depth 80
 [IO.File]::WriteAllText($Path,$json,[Text.UTF8Encoding]::new($false))
}
function Invoke-ComReject {
 param([string]$Name,[scriptblock]$Mutate)
 $copy=New-ComClone $script:Baseline
 try { & $Mutate $copy } catch { throw "Fixture mutation '$Name' failed before semantic validation: $($_.Exception.Message)" }
 $path=Join-Path $script:TempRoot ($Name+'.json')
 Save-ComMutation $copy $path
 $rejected=$false
 try { $null=Test-SharnouWin64ComContract -ManifestPath $path -SchemaPath $script:SchemaPath -ExpectedHeadSha $script:ExpectedHeadSha }
 catch { $rejected=$true }
 if (-not $rejected) { throw "Adversarial mutation was accepted: $Name" }
 $script:Negative++
 $script:Cases.Add([pscustomobject]@{case=$Name;expected='REJECT';actual='REJECT';passed=$true})
}
try {
 $script:Baseline=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable -Depth 80
 $canonicalValidation=Test-SharnouWin64ComContract -ManifestPath $manifestPath -SchemaPath $schemaPath -ExpectedHeadSha $ExpectedHeadSha
 if ($canonicalValidation.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $canonicalValidation.interface_count -ne 16 -or $canonicalValidation.method_count -ne 26) { throw 'Canonical contract positive validation returned an unexpected result.' }
 $script:Positive++
 $script:Cases.Add([pscustomobject]@{case='canonical_manifest_and_schema';expected='PASS';actual='PASS';passed=$true})

 Invoke-ComReject 'wrong_rtv_iid' { param($x) (Find-ComInterface $x 'ID3D11RenderTargetView')['iid']='b0e06fe0-8192-4e1a-b1ca-36d7410268af' }
 Invoke-ComReject 'malformed_guid' { param($x) (Find-ComInterface $x 'ID3D11Device')['iid']='not-a-guid' }
 Invoke-ComReject 'duplicate_iid' { param($x) (Find-ComInterface $x 'ID3D11Device')['iid']=(Find-ComInterface $x 'IUnknown')['iid'] }
 Invoke-ComReject 'broken_dxgi_inheritance_base' { param($x) (Find-ComInterface $x 'IDXGISwapChain')['inheritedSlotCount']=7 }
 Invoke-ComReject 'incorrect_vtable_slot' { param($x) (Find-ComMethod $x 'IDXGISwapChain.Present').slot=9 }
 Invoke-ComReject 'non_slot_aligned_byte_offset' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateBuffer').byteOffset+=1 }
 Invoke-ComReject 'wrong_direct_method_ordinal' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.DrawIndexed').directMethodOrdinal+=1 }
 Invoke-ComReject 'missing_ps_set_shader' { param($x) $x.methods=@($x.methods | Where-Object contractId -CNE 'ID3D11DeviceContext.PSSetShader') }
 Invoke-ComReject 'wrong_ps_set_shader_slot' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.PSSetShader').slot=11 }
 Invoke-ComReject 'unregistered_interface' { param($x) $x.interfaces[0]['name']='ID3D11ArbitraryInterface' }
 Invoke-ComReject 'unregistered_method' { param($x) $copy=New-ComClone $x.methods[0]; $copy.contractId='IUnknown.ArbitraryMethod'; $copy.name='ArbitraryMethod'; $x.methods+=,$copy }
 Invoke-ComReject 'unsigned_hresult' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateBuffer').return.signed=$false }
 Invoke-ComReject 'raw_void_pp_output' { param($x) $p=(Find-ComMethod $x 'ID3D11Device.CreateBuffer').parameters[2]; $p.type='void**'; $p.shape='raw_void_pp' }
 Invoke-ComReject 'untyped_com_out' { param($x) $p=(Find-ComMethod $x 'ID3D11Device.CreateBuffer').parameters[2]; $p.type='ComOut<T>'; $p.targetInterface='T' }
 Invoke-ComReject 'unregistered_queryinterface_iid_target' { param($x) $p=(Find-ComMethod $x 'IUnknown.QueryInterface').parameters[0]; $p['allowedInterfaces']=@($p['allowedInterfaces'])+@('ID3D11Unregistered') }
 Invoke-ComReject 'queryinterface_comout_unconstrained_target' { param($x) (Find-ComMethod $x 'IUnknown.QueryInterface').parameters[1]['targetInterface']='ID3D11Unregistered' }
 Invoke-ComReject 'wrong_getbuffer_iid_and_comout_pair' { param($x) $m=Find-ComMethod $x 'IDXGISwapChain.GetBuffer.Texture2D'; $m.parameters[1]['interface']='ID3D11Buffer'; $m.parameters[1]['type']='IID<ID3D11Buffer>'; if ($m.parameters[1]['interface'] -cne 'ID3D11Buffer' -or $m.parameters[1]['type'] -cne 'IID<ID3D11Buffer>') { throw 'GetBuffer IID mutation did not reach the parameter dictionary.' } }
 Invoke-ComReject 'wrong_present_scalar_type' { param($x) (Find-ComMethod $x 'IDXGISwapChain.Present').parameters[0]['type']='INT' }
 Invoke-ComReject 'wrong_drawindexed_parameter_direction' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.DrawIndexed').parameters[2]['direction']='out' }
 Invoke-ComReject 'wrong_comref_pointer_depth' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.IASetInputLayout').parameters[0]['pointerDepth']=2 }
 Invoke-ComReject 'missing_pipeline_reference_retention' { param($x) $m=Find-ComMethod $x 'ID3D11DeviceContext.IASetInputLayout'; $m['ownershipEffects']=@('borrows_this') }
 Invoke-ComReject 'unsigned_hresult_coercion' { param($x) $m=Find-ComMethod $x 'IDXGISwapChain.Present'; $m['return']['type']='ULONG'; $m['return']['signed']=$false }

 Invoke-ComReject 'getbuffer_missing_iid_pair' { param($x) $m=Find-ComMethod $x 'IDXGISwapChain.GetBuffer.Texture2D'; $p=$m.parameters[2]; $p.Remove('requestedIidFrom') | Out-Null }
 Invoke-ComReject 'oversized_shader_bytecode_buffer' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateVertexShader').parameters[1].maximum=4097 }
 Invoke-ComReject 'misaligned_com_out_cell' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateBuffer').parameters[2].cellAlignmentBytes=4 }
 Invoke-ComReject 'struct_by_value' { param($x) $p=(Find-ComMethod $x 'ID3D11Device.CreateBuffer').parameters[0]; $p.shape='struct_by_value'; $p.byValue=$true; $p.pointerDepth=0 }
 Invoke-ComReject 'native_struct_layout_claim' { param($x) $x.nativeStructReferences[0].fieldLayout='size=24;align=4' }
 Invoke-ComReject 'wrong_this_register' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateBuffer').abi.thisRegister='RDX' }
 Invoke-ComReject 'wrong_register_argument_placement' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateInputLayout').parameters[0].abiLocation.register='R8' }
 Invoke-ComReject 'wrong_stack_argument_placement' { param($x) (Find-ComMethod $x 'ID3D11Device.CreateInputLayout').parameters[3].abiLocation.callerStackOffsetBytes=40 }
 Invoke-ComReject 'unknown_root_property' { param($x) $x['unreviewedCapability']=$true }
 Invoke-ComReject 'unknown_nested_property' { param($x) $x.interfaces[0]['unknown']=$true }
 Invoke-ComReject 'duplicate_method_entry' { param($x) $x.methods+=,(New-ComClone $x.methods[0]) }
 Invoke-ComReject 'map_output_wrong_type' { param($x) $p=(Find-ComMethod $x 'ID3D11DeviceContext.Map').parameters[4]; $p.type='ComOut<ID3D11Buffer>'; $p.shape='typed_com_out_cell'; $p.pointerDepth=2; $p.targetInterface='ID3D11Buffer'; $p.cellSizeBytes=8; $p.cellAlignmentBytes=8; $p.initialValue='null'; $p.direction='out' }
 Invoke-ComReject 'addref_wrong_return_type' { param($x) $m=Find-ComMethod $x 'IUnknown.AddRef'; $m.return.type='HRESULT'; $m.return.signed=$true }
 Invoke-ComReject 'release_missing_ownership_effect' { param($x) (Find-ComMethod $x 'IUnknown.Release').ownershipEffects=@('borrows_this') }
 Invoke-ComReject 'unbounded_vertex_buffer_array' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.IASetVertexBuffers').parameters[2].maximumCount=4294967295 }
 Invoke-ComReject 'depth_view_not_null_only' { param($x) (Find-ComMethod $x 'ID3D11DeviceContext.OMSetRenderTargets').parameters[2].mustBeNull=$false }
 Invoke-ComReject 'unpaired_shader_bytecode_pointer' { param($x) $m=Find-ComMethod $x 'ID3D11Device.CreateVertexShader'; $m.parameters=@($m.parameters | Where-Object name -CNE 'BytecodeLength') }
 Invoke-ComReject 'layout_stage_promoted' { param($x) $x.qualificationBoundary.layoutQualification='ACCEPTED_IN_0_2A' }

 $badSchemaPath=Join-Path $script:TempRoot 'open-schema.json'
 $schemaObject=Get-Content -LiteralPath $schemaPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable -Depth 80
 $schemaObject.'$defs'.parameter.additionalProperties=$true
 [IO.File]::WriteAllText($badSchemaPath,(ConvertTo-Json -InputObject $schemaObject -Depth 80),[Text.UTF8Encoding]::new($false))
 $rejected=$false; try { $null=Test-SharnouWin64ComContract -ManifestPath $manifestPath -SchemaPath $badSchemaPath } catch { $rejected=$true }
 if (-not $rejected) { throw 'Open nested JSON Schema definition was accepted.' }
 $script:Negative++
 $script:Cases.Add([pscustomobject]@{case='open_nested_json_schema';expected='REJECT';actual='REJECT';passed=$true})

 $duplicatePath=Join-Path $script:TempRoot 'duplicate-root-key.json'
 $raw=[IO.File]::ReadAllText($manifestPath,[Text.Encoding]::UTF8)
 $old='  "schema": "sharnou.native.win64-d3d11-com-contracts.v1",'
 $replacement='  "schema": "tampered",'+[Environment]::NewLine+$old
 $raw=$raw.Replace($old,$replacement)
 [IO.File]::WriteAllText($duplicatePath,$raw,[Text.UTF8Encoding]::new($false))
 $rejected=$false; try { $null=Test-SharnouWin64ComContract -ManifestPath $duplicatePath -SchemaPath $schemaPath } catch { $rejected=$true }
 if (-not $rejected) { throw 'Duplicate JSON property mutation was accepted.' }
 $script:Negative++
 $script:Cases.Add([pscustomobject]@{case='duplicate_json_property';expected='REJECT';actual='REJECT';passed=$true})

 $badUtf8=Join-Path $script:TempRoot 'malformed-utf8.json'
 [IO.File]::WriteAllBytes($badUtf8,[byte[]]@(0x7B,0x22,0x78,0x22,0x3A,0xC3,0x28,0x7D))
 $rejected=$false; try { $null=Test-SharnouWin64ComContract -ManifestPath $badUtf8 -SchemaPath $schemaPath } catch { $rejected=$true }
 if (-not $rejected) { throw 'Malformed UTF-8 mutation was accepted.' }
 $script:Negative++
 $script:Cases.Add([pscustomobject]@{case='malformed_utf8';expected='REJECT';actual='REJECT';passed=$true})

 $report=[pscustomobject][ordered]@{
  schema='sharnou.tri-0-2a.contract-test-report.v1'
  candidate_commit=$ExpectedHeadSha
  result='PASS_TRI_0_2A_COM_CONTRACT'
  positive_assertions=$script:Positive
  negative_rejections=$script:Negative
  total_cases=$script:Positive+$script:Negative
  failures=0
  interface_count=$canonicalValidation.interface_count
  method_count=$canonicalValidation.method_count
  semantic_checks=$canonicalValidation.checks
  manifest_sha256=$canonicalValidation.manifest_sha256
  schema_sha256=(Get-FileHash -LiteralPath $schemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
  validator_module_sha256=(Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash.ToLowerInvariant()
  native_runtime_executed=$false
  com_dispatch_emitted=$false
  structure_layout_qualified=$false
  geometry_draw_executed=$false
  cases=@($script:Cases.ToArray())
 }
 $parent=[IO.Path]::GetDirectoryName($ReportPath)
 if (-not [string]::IsNullOrEmpty($parent)) { [IO.Directory]::CreateDirectory($parent) | Out-Null }
 [IO.File]::WriteAllText($ReportPath,(ConvertTo-Json -InputObject $report -Depth 30),[Text.UTF8Encoding]::new($false))
 Write-Host ("TRI-0.2A contract tests: {0} positive + {1} adversarial rejections = {2}; PASS" -f $report.positive_assertions,$report.negative_rejections,$report.total_cases)
 Write-Host "Result: $($report.result)"
 Write-Host "Report: $ReportPath"
} finally {
 if (Test-Path -LiteralPath $script:TempRoot) { Remove-Item -LiteralPath $script:TempRoot -Recurse -Force }
}
