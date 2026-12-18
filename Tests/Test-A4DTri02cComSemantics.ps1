[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$RepositoryRoot,
 [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
 [Parameter(Mandatory=$true)][string]$ReportPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($RepositoryRoot)
if($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$'){throw 'ExpectedHeadSha must be a full commit SHA.'}
$comModule=Join-Path $root 'Tools/SharnouWin64ComContracts.psm1'
$semModule=Join-Path $root 'Tools/SharnouWin64ComSemantics.psm1'
Import-Module $comModule -Force -ErrorAction Stop
Import-Module $semModule -Force -ErrorAction Stop
$comReport=Test-SharnouWin64ComContract -ManifestPath (Join-Path $root 'Manifests/Win64D3D11ComContracts.v1.json') -SchemaPath (Join-Path $root 'Schemas/Native/Win64D3D11ComContracts.v1.schema.json') -ExpectedHeadSha $ExpectedHeadSha
if($comReport.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $comReport.interface_count -ne 16 -or $comReport.method_count -ne 26){throw 'Frozen TRI-0.2A COM contract did not validate as 16 interfaces / 26 methods.'}
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tri02c-c1-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp -Force|Out-Null
$cases=[Collections.Generic.List[object]]::new()
$positive=0;$negative=0;$stateChecks=0
function Invoke-CompilerFixture {
 param([string]$Name,[string]$Text)
 $source=Join-Path $temp ($Name+'.sharnou')
 $output=Join-Path $temp ($Name+'.exe')
 [IO.File]::WriteAllText($source,$Text,[Text.UTF8Encoding]::new($false))
 $env:SHARNOU_EXACT_HEAD_SHA=$ExpectedHeadSha.ToLowerInvariant()
 $lines=@(& $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $root 'Stage0/SharnouCompiler.ps1') -Source $source -Output $output -Tri02cComAstOnly 2>&1)
 $exit=[int]$LASTEXITCODE
 $audit=$output+'.tri02c-com-ast.json'
 [pscustomobject]@{name=$Name;exit_code=$exit;source=$source;output=$output;audit=$audit;output_exists=(Test-Path -LiteralPath $output -PathType Leaf);audit_exists=(Test-Path -LiteralPath $audit -PathType Leaf);text=($lines -join [Environment]::NewLine)}
}
function Add-Positive {
 param([string]$Name,[string]$Text,[int]$ExpectedSymbols)
 $r=Invoke-CompilerFixture $Name $Text
 if($r.exit_code -ne 0 -or $r.output_exists -or -not $r.audit_exists){throw "C.1 positive '$Name' failed: $($r.text)"}
 $a=Get-Content -LiteralPath $r.audit -Raw -Encoding UTF8|ConvertFrom-Json -Depth 80
 if($a.semanticGate -cne 'PRE_EMISSION_C1' -or $a.sourceCommit -cne $ExpectedHeadSha.ToLowerInvariant() -or $a.interfaceCount -ne 16 -or $a.methodContractCount -ne 26 -or $a.resolvedComSymbolCount -ne $ExpectedSymbols -or $a.machineCodeLowering -ne $false -or $a.generatedPeImage -ne $false -or $a.nativeRuntimeExecuted -ne $false){throw "C.1 positive '$Name' audit violates exact-head/pre-emission contract."}
 $script:positive++
 $script:cases.Add([pscustomobject]@{case=$Name;expected='PASS';actual='PASS';symbols=$ExpectedSymbols;pe_generated=$false})
 return $a
}
function Add-Negative {
 param([string]$Name,[string]$Text)
 $r=Invoke-CompilerFixture $Name $Text
 if($r.exit_code -eq 0 -or $r.output_exists -or $r.audit_exists){throw "C.1 negative '$Name' was not rejected before emission. $($r.text)"}
 $script:negative++
 $script:cases.Add([pscustomobject]@{case=$Name;expected='REJECT';actual='REJECT';exit_code=$r.exit_code;diagnostic=if($r.text.Length -gt 700){$r.text.Substring($r.text.Length-700)}else{$r.text};pe_generated=$false})
}
function Assert-Throws {
 param([string]$Name,[scriptblock]$Action)
 $threw=$false;try{& $Action}catch{$threw=$true}
 if(-not $threw){throw "Ownership adversarial test '$Name' unexpectedly succeeded."}
 $script:stateChecks++
}
try {
 $interfaces=@('IUnknown','IDXGIObject','IDXGIDeviceSubObject','IDXGISwapChain','ID3D11Device','ID3D11DeviceChild','ID3D11View','ID3D11Resource','ID3D11Buffer','ID3D11Texture2D','ID3D11RenderTargetView','ID3D11DepthStencilView','ID3D11InputLayout','ID3D11VertexShader','ID3D11PixelShader','ID3D11DeviceContext')
 $sourceLines=[Collections.Generic.List[string]]::new()
 for($i=0;$i -lt $interfaces.Count;$i++){
  $n=$interfaces[$i]
  $sourceLines.Add(("fn com_type_{0:D2}(ComRef<{1}> receiver, ComOut<{1}> output, RegisteredIID<{1}> iid) {{ return 0; }}" -f $i,$n))
 }
 $sourceLines.Add('fn layout_interop(NativeStructRef<D3D11_BUFFER_DESC> descriptor, ComRef<ID3D11Device> device) { return 0; }')
 $audit=Add-Positive -Name 'all_16_registered_interfaces_and_three_typed_wrappers' -Text ($sourceLines -join [Environment]::NewLine) -ExpectedSymbols 49
 if(@($audit.registeredInterfaces).Count -ne 16 -or @($audit.methodContracts).Count -ne 26){throw 'C.1 audit omitted registered interface or method contract rows.'}
 foreach($row in $audit.registeredInterfaces){if($row.name -eq 'ID3D11Buffer' -and $row.parent -cne 'ID3D11Resource'){throw 'ID3D11Buffer inheritance edge changed.'};if($row.name -eq 'ID3D11Texture2D' -and $row.parent -cne 'ID3D11Resource'){throw 'ID3D11Texture2D inheritance edge changed.'};if($row.name -eq 'IDXGISwapChain' -and $row.parent -cne 'IDXGIDeviceSubObject'){throw 'IDXGISwapChain inheritance edge changed.'}}
 $negativeCases=@(
  @{name='unknown_comref_interface';source='fn bad(ComRef<ID3D11Unknown> value) { return 0; }'},
  @{name='unknown_comout_interface';source='fn bad(ComOut<UnknownInterface> value) { return 0; }'},
  @{name='unknown_registered_iid';source='fn bad(RegisteredIID<NotRegistered> value) { return 0; }'},
  @{name='comref_missing_generic';source='fn bad(ComRef value) { return 0; }'},
  @{name='comout_malformed_generic';source='fn bad(ComOut<ID3D11Device value) { return 0; }'},
  @{name='registered_iid_malformed_generic';source='fn bad(RegisteredIID<> value) { return 0; }'},
  @{name='comref_native_pointer_confusion';source='fn bad(ComRef<NativePointer<U8>> value) { return 0; }'},
  @{name='comout_native_buffer_confusion';source='fn bad(ComOut<NativeBuffer<U8>> value) { return 0; }'},
  @{name='comref_as_native_structref';source='fn bad(NativeStructRef<ComRef<ID3D11Device>> value) { return 0; }'},
  @{name='raw_void_pointer';source='fn bad(void* raw) { return 0; }'},
  @{name='integer_cast_from_comref';source='fn bad(ComRef<ID3D11Device> value) { let raw = (int)value; return raw; }'}
 )
 foreach($n in $negativeCases){Add-Negative -Name $n.name -Text $n.source}
 # Owned-reference accounting: AddRef creates tokens, Release consumes exactly one.
 $l=New-SharnouComOwnershipLedger
 Register-SharnouComReference -Ledger $l -Symbol 'device' -Interface 'ID3D11Device' -State 'borrowed'
 Assert-Throws 'borrowed_release' {Release-SharnouComReferenceToken -Ledger $l -Symbol 'device'}
 if((Add-SharnouComReferenceToken -Ledger $l -Symbol 'device') -ne 1){throw 'AddRef did not create exactly one token.'}
 if((Add-SharnouComReferenceToken -Ledger $l -Symbol 'device') -ne 2){throw 'Second AddRef did not increment token count.'}
 if((Release-SharnouComReferenceToken -Ledger $l -Symbol 'device') -ne 1){throw 'Release did not decrement one token.'}
 if((Release-SharnouComReferenceToken -Ledger $l -Symbol 'device') -ne 0){throw 'Final Release did not consume final token.'}
 Assert-Throws 'double_release_and_use_after_release' {Release-SharnouComReferenceToken -Ledger $l -Symbol 'device'}
 $stateChecks++
 # ComOut: success acquires one token; failed HRESULT preserves null; invalid failure output rejected.
 $o=New-SharnouComOwnershipLedger
 Register-SharnouComReference -Ledger $o -Symbol 'created' -Interface 'ID3D11Buffer' -State 'uninitialized'
 $null=Complete-SharnouComOut -Ledger $o -Symbol 'created' -HResultSucceeded $true -OutputWasInitiallyNull $true -OutputIsNull $false -ExpectedInterface 'ID3D11Buffer'
 if($o.References['created'].State -cne 'owned' -or $o.References['created'].Tokens -ne 1){throw 'Successful ComOut did not acquire one owned token.'}
 $null=Release-SharnouComReferenceToken -Ledger $o -Symbol 'created'
 Register-SharnouComReference -Ledger $o -Symbol 'failed' -Interface 'ID3D11Texture2D' -State 'uninitialized'
 $null=Complete-SharnouComOut -Ledger $o -Symbol 'failed' -HResultSucceeded $false -OutputWasInitiallyNull $true -OutputIsNull $true -ExpectedInterface 'ID3D11Texture2D'
 if($o.References['failed'].State -cne 'null'){throw 'Failed HRESULT did not preserve null ComOut state.'}
 Assert-Throws 'failed_hresult_nonnull_output' {Complete-SharnouComOut -Ledger $o -Symbol 'failed' -HResultSucceeded $false -OutputWasInitiallyNull $true -OutputIsNull $false -ExpectedInterface 'ID3D11Texture2D'}
 Assert-Throws 'comout_wrong_interface' {Complete-SharnouComOut -Ledger $o -Symbol 'failed' -HResultSucceeded $false -OutputWasInitiallyNull $true -OutputIsNull $true -ExpectedInterface 'ID3D11Buffer'}
 Assert-Throws 'comout_not_null_initialized' {Complete-SharnouComOut -Ledger $o -Symbol 'failed' -HResultSucceeded $false -OutputWasInitiallyNull $false -OutputIsNull $true -ExpectedInterface 'ID3D11Texture2D'}
 $stateChecks+=3
 # Pipeline owns an independent retain; ClearState releases it without consuming caller's token.
 $p=New-SharnouComOwnershipLedger
 Register-SharnouComReference -Ledger $p -Symbol 'shader' -Interface 'ID3D11VertexShader' -State 'owned' -Tokens 1
 Set-SharnouComPipelineBinding -Ledger $p -Slot 'VS.Shader' -Symbol 'shader'
 if($p.References['shader'].Tokens -ne 2 -or $p.References['shader'].PipelineRetains -ne 1){throw 'Pipeline bind did not retain exactly one COM reference.'}
 $null=Release-SharnouComReferenceToken -Ledger $p -Symbol 'shader'
 Clear-SharnouComPipelineBindings -Ledger $p
 if($p.References['shader'].Tokens -ne 0 -or $p.References['shader'].PipelineRetains -ne 0){throw 'ClearState did not release pipeline retention.'}
 # Map/Unmap exact (resource,subresource,scope) lease behavior.
 $m=New-SharnouComOwnershipLedger
 Register-SharnouComReference -Ledger $m -Symbol 'resource' -Interface 'ID3D11Resource' -State 'borrowed'
 if(-not (Start-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 3 -HResultSucceeded $true -ScopeId 7)){throw 'Successful Map did not create lease.'}
 Assert-Throws 'duplicate_map' {Start-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 3 -HResultSucceeded $true -ScopeId 7}
 Assert-Throws 'unmap_wrong_scope' {End-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 3 -ScopeId 8}
 End-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 3 -ScopeId 7
 Assert-Throws 'duplicate_unmap' {End-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 3 -ScopeId 7}
 Assert-Throws 'unmatched_unmap' {End-SharnouComMapLease -Ledger $m -ResourceSymbol 'resource' -Subresource 4 -ScopeId 7}
 $stateChecks+=4
 # Failure and success branches cannot be merged if their ownership states differ.
 $left=New-SharnouComOwnershipLedger;$right=New-SharnouComOwnershipLedger
 Register-SharnouComReference -Ledger $left -Symbol 'out' -Interface 'ID3D11Buffer' -State 'null'
 Register-SharnouComReference -Ledger $right -Symbol 'out' -Interface 'ID3D11Buffer' -State 'owned' -Tokens 1
 Assert-Throws 'branch_join_state_mismatch' {Assert-SharnouComOwnershipJoin -LeftLedger $left -RightLedger $right}
 $stateChecks++
 $null=Assert-SharnouComOwnershipBalanced -Ledger $l
 $null=Assert-SharnouComOwnershipBalanced -Ledger $o
 $null=Assert-SharnouComOwnershipBalanced -Ledger $p
 if($m.MapLeases.Count -ne 0){throw 'Map lease remained active after Unmap.'}
 $script:cases.Add([pscustomobject]@{case='linear_ownership_comout_pipeline_map_lease_state_machine';expected='PASS';actual='PASS';state_checks=$stateChecks})
 $report=[pscustomobject][ordered]@{
  schema='sharnou.compiler.tri-0-2c-c1-semantic-tests.v1';candidate_commit=$ExpectedHeadSha.ToLowerInvariant()
  result='PASS_TRI_0_2C_C1_TYPED_COM_IDENTITIES_AND_OWNERSHIP_LEDGER'
  interface_count=$comReport.interface_count;method_contract_count=$comReport.method_count
  positive_source_cases=$positive;negative_source_cases=$negative;ownership_state_checks=$stateChecks
  resolved_com_type_symbols=@($audit.symbols).Count;com_out_cell_size_bytes=8;com_out_cell_alignment_bytes=8
  pre_emission_only=$true;machine_code_lowering=$false;generated_pe_image=$false;native_runtime_executed=$false
  source_call_ownership_flow_integrated=$false;source_map_lease_flow_integrated=$false
  cases=@($cases.ToArray())
 }
 $parent=Split-Path -Parent $ReportPath;New-Item -ItemType Directory -Path $parent -Force|Out-Null
 [IO.File]::WriteAllText($ReportPath,($report|ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
 $report|ConvertTo-Json -Depth 5
}
catch{Write-Host ("TRI-0.2C C.1 test failure: "+$_.Exception.Message);if($_.ScriptStackTrace){Write-Host $_.ScriptStackTrace};throw}
finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
