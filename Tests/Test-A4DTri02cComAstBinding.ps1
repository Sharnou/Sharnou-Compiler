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
$compiler=Join-Path $root 'Stage0/SharnouCompiler.ps1'
$helper=Join-Path $root 'Stage0/SharnouC1ComMethodSyntax.ps1'
$manifest=Join-Path $root 'Manifests/Win64D3D11ComContracts.v1.json'
foreach($p in @($compiler,$helper,$manifest)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "C1 AST binding dependency is missing: $p"}}
$m=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8|ConvertFrom-Json -Depth 80
if(@($m.interfaces).Count -ne 16 -or @($m.methods).Count -ne 26){throw 'C1 binding test requires exactly 16 interfaces and 26 method contracts.'}
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tri02c-c1-binding-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp -Force|Out-Null
$positive=0;$negative=0
$cases=[Collections.Generic.List[object]]::new()
function Invoke-C1BindingFixture {
    param([string]$Name,[string]$SourceText)
    $source=Join-Path $temp ($Name+'.sharnou')
    $output=Join-Path $temp ($Name+'.exe')
    [IO.File]::WriteAllText($source,$SourceText,[Text.UTF8Encoding]::new($false))
    $env:SHARNOU_EXACT_HEAD_SHA=$ExpectedHeadSha.ToLowerInvariant()
    $lines=@(& $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler -Source $source -Output $output -Tri02cComAstOnly 2>&1)
    $exit=[int]$LASTEXITCODE
    $audit=$output+'.tri02c-com-ast.json'
    $diagnostics=$output+'.tri02c-com-diagnostics.json'
    return [pscustomobject]@{exit_code=$exit;output_exists=(Test-Path -LiteralPath $output -PathType Leaf);audit_path=$audit;audit_exists=(Test-Path -LiteralPath $audit -PathType Leaf);diagnostic_path=$diagnostics;diagnostic_exists=(Test-Path -LiteralPath $diagnostics -PathType Leaf);text=($lines -join [Environment]::NewLine)}
}
try{
    $positiveSource=@'
fn create_buffer(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
        output.Release();
    } else {
    }
    return hr;
}
fn query_inherited(ComRef<ID3D11Buffer> buffer, ComOut<ID3D11Buffer> output) {
    let iid = registered_iid<ID3D11Buffer>();
    let hr = com_call(buffer, QueryInterface, iid, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
        output.Release();
    } else {
    }
    return hr;
}
fn inherited_refcount(ComRef<ID3D11Buffer> buffer) {
    let added = buffer.AddRef();
    return buffer.Release();
}
fn dxgi_calls(ComRef<IDXGISwapChain> chain, ComOut<ID3D11Texture2D> surface) {
    let present = chain.Present(1, 0);
    let iid = registered_iid<ID3D11Texture2D>();
    let getHr = chain.GetBuffer(0, iid, com_out<ID3D11Texture2D>(surface));
    if (getHr >= 0) {
        surface.Release();
    } else {
    }
    return getHr;
}
fn context_clear(ComRef<ID3D11DeviceContext> context) {
    context.ClearState();
    return 0;
}
'@
    $r=Invoke-C1BindingFixture -Name 'positive_member_and_com_call_inherited_dispatch' -SourceText $positiveSource
    if($r.exit_code -ne 0 -or $r.output_exists -or -not $r.audit_exists){throw "C1 positive method-call fixture failed: $($r.text)"}
    $audit=Get-Content -LiteralPath $r.audit_path -Raw -Encoding UTF8|ConvertFrom-Json -Depth 80
    if($audit.semanticGate -cne 'PRE_EMISSION_C1' -or $audit.sourceCommit -cne $ExpectedHeadSha.ToLowerInvariant() -or
       $audit.interfaceCount -ne 16 -or $audit.methodContractCount -ne 26 -or
       $audit.methodContractResolverComplete -ne $true -or $audit.methodContractResolutionCount -ne 26 -or
       $audit.resolvedComMethodCallCount -ne 10 -or $audit.sourceCallOwnershipFlowIntegrated -ne $true -or
       $audit.sourceMapLeaseFlowIntegrated -ne $true -or $audit.ownershipAnalysis.controlFlowEvaluator -cne 'C1-M1-M4' -or
       $audit.machineCodeLowering -ne $false -or $audit.generatedPeImage -ne $false -or $audit.nativeRuntimeExecuted -ne $false){
        throw 'C1 positive AST audit failed exact-head, contract-closure, call-count, or pre-emission assertions.'
    }
    $ids=@($audit.comMethodCalls | ForEach-Object {[string]$_.contract_id})
    foreach($expected in @('ID3D11Device.CreateBuffer','IUnknown.QueryInterface','IUnknown.AddRef','IUnknown.Release','IDXGISwapChain.Present','IDXGISwapChain.GetBuffer.Texture2D','ID3D11DeviceContext.ClearState')){
        if($ids -cnotcontains $expected){throw "C1 AST audit omitted resolved method contract '$expected'."}
    }
    $inherited=@($audit.comMethodCalls | Where-Object inherited_dispatch -eq $true)
    if($inherited.Count -ne 6 -or @($inherited | ForEach-Object {[int]$_.vtable_slot} | Sort-Object -Unique).Count -ne 3){
        throw 'Inherited IUnknown dispatch did not resolve QueryInterface/AddRef/Release to slots 0/1/2.'
    }
    if(@($audit.comExpressions | Where-Object kind -eq 'RegisteredIID').Count -ne 2 -or
       @($audit.comExpressions | Where-Object kind -eq 'ComOut').Count -ne 3){
        throw 'Typed registered_iid/com_out expressions were not fully represented in the audit.'
    }
    $positive++
    $cases.Add([pscustomobject]@{case='member_and_com_call_all_required_intrinsics_inherited_iunknown';expected='PASS';actual='PASS';resolved_calls=$ids.Count;inherited_iunknown_calls=$inherited.Count})


    # C1-M1..M4: exercise source-level ownership, both HRESULT predicates,
    # pipeline retention/replacement/ClearState, and exact Map lease pairing.
    $flowPositiveSource=@'
fn create_release_ge(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
        output.Release();
    } else {
    }
    return hr;
}
fn create_release_lt(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr < 0) {
    } else {
        output.Release();
    }
    return hr;
}
fn map_unmap_pair(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr >= 0) {
        context.Unmap(resource, 0);
    } else {
    }
    return hr;
}
fn pipeline_shaders(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11VertexShader> vertexShader, ComRef<ID3D11PixelShader> pixelShader, NullOnlyArray<ID3D11ClassInstance> classInstances) {
    context.VSSetShader(vertexShader, classInstances, 0);
    context.PSSetShader(pixelShader, classInstances, 0);
    context.ClearState();
    return 0;
}
fn pipeline_vertex_buffers(ComRef<ID3D11DeviceContext> context, ComRefArray<ID3D11Buffer> vertexBuffers, NativeU32ArrayRef strides, NativeU32ArrayRef offsets) {
    context.IASetVertexBuffers(0, 1, vertexBuffers, strides, offsets);
    context.ClearState();
    return 0;
}
fn pipeline_index_buffer(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Buffer> indexBuffer) {
    context.IASetIndexBuffer(indexBuffer, 0, 0);
    context.ClearState();
    return 0;
}
fn pipeline_layout_targets_clear(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11InputLayout> inputLayout, ComRefArray<ID3D11RenderTargetView> renderTargets, NullOnly<ID3D11DepthStencilView> depthStencil) {
    context.IASetInputLayout(inputLayout);
    context.OMSetRenderTargets(1, renderTargets, depthStencil);
    context.ClearState();
    return 0;
}
fn pipeline_layout_replacement(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11InputLayout> firstLayout, ComRef<ID3D11InputLayout> secondLayout) {
    context.IASetInputLayout(firstLayout);
    context.IASetInputLayout(secondLayout);
    context.ClearState();
    return 0;
}
'@
    $flow=$null
    $flow=Invoke-C1BindingFixture -Name 'positive_ownership_hresult_pipeline_map' -SourceText $flowPositiveSource
    if($flow.exit_code -ne 0 -or $flow.output_exists -or -not $flow.audit_exists -or $flow.diagnostic_exists){
        throw "C1-M1..M4 positive ownership/pipeline/Map fixture failed: $($flow.text)"
    }
    $flowAudit=Get-Content -LiteralPath $flow.audit_path -Raw -Encoding UTF8|ConvertFrom-Json -Depth 96
    $analysis=$flowAudit.ownershipAnalysis
    if($flowAudit.sourceCallOwnershipFlowIntegrated -ne $true -or $flowAudit.sourceMapLeaseFlowIntegrated -ne $true -or
       $analysis.callsVisited -ne 19 -or $analysis.hresultBranchRefinements -ne 3 -or
       $analysis.mapLeaseStarts -ne 1 -or $analysis.mapLeaseEnds -ne 1 -or
       $analysis.addRefEffects -ne 0 -or $analysis.releaseEffects -ne 2 -or
       $analysis.functionReports.Count -ne 9 -or $analysis.functionReports.Where({$_.ownership_balanced -ne $true}).Count -ne 0){
        throw ("C1-M1..M4 positive ledger report mismatch: calls={0}; branchRefinements={1}; mapStarts={2}; mapEnds={3}; addRefs={4}; releases={5}; functions={6}; unbalanced={7}." -f $analysis.callsVisited,$analysis.hresultBranchRefinements,$analysis.mapLeaseStarts,$analysis.mapLeaseEnds,$analysis.addRefEffects,$analysis.releaseEffects,$analysis.functionReports.Count,@($analysis.functionReports|Where-Object {$_.ownership_balanced -ne $true}).Count)
    }
    $cases.Add([pscustomobject]@{case='C1-M1-M4_HRESULT_pipeline_and_Map_Unmap_positive';expected='PASS';actual='PASS';calls=$analysis.callsVisited;branch_refinements=$analysis.hresultBranchRefinements;map_starts=$analysis.mapLeaseStarts;map_ends=$analysis.mapLeaseEnds})

    $flowNegativeSources=[ordered]@{
        'release_on_hresult_failure'=@{code='COM-004';source=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr < 0) {
        output.Release();
    } else {
    }
    return hr;
}
'@}
        'release_borrowed_reference'=@{code='COM-005';source=@'
fn invalid(ComRef<ID3D11Buffer> borrowed) {
    return borrowed.Release();
}
'@}
        'double_release_owned_reference'=@{code='COM-006';source=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
        output.Release();
        output.Release();
    } else {
    }
    return hr;
}
'@}
        'use_after_release_owned_reference'=@{code='COM-007';source=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
        output.Release();
        output.AddRef();
    } else {
    }
    return hr;
}
'@}
        'owned_reference_leak_at_branch_exit'=@{code='COM-008';source=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) {
    } else {
    }
    return hr;
}
'@}
        'pipeline_join_mismatch'=@{code='COM-011';source=@'
fn invalid(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11InputLayout> layout) {
    if (1 >= 0) {
        context.IASetInputLayout(layout);
    } else {
    }
    context.ClearState();
    return 0;
}
'@}
        'Map_unmap_on_failed_hresult'=@{code='COM-010';source=@'
fn invalid(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr < 0) {
        context.Unmap(resource, 0);
    } else {
    }
    return hr;
}
'@}
        'pipeline_retention_without_ClearState'=@{code='COM-009';source=@'
fn invalid(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11InputLayout> layout) {
    context.IASetInputLayout(layout);
    return 0;
}
'@}
        'unclosed_Map_lease'=@{code='COM-010';source=@'
fn invalid(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr >= 0) {
    } else {
    }
    return hr;
}
'@}
        'wrong_subresource_Unmap'=@{code='COM-010';source=@'
fn invalid(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr >= 0) {
        context.Unmap(resource, 1);
    } else {
    }
    return hr;
}
'@}
    }
    $flowNegativeCount=0
    foreach($entry in $flowNegativeSources.GetEnumerator()){
        $n=Invoke-C1BindingFixture -Name $entry.Key -SourceText $entry.Value.source
        if($n.exit_code -eq 0 -or $n.output_exists -or $n.audit_exists -or -not $n.diagnostic_exists){
            throw "C1 semantic negative '$($entry.Key)' did not reject with a structured diagnostic sidecar. $($n.text)"
        }
        $diag=Get-Content -LiteralPath $n.diagnostic_path -Raw -Encoding UTF8|ConvertFrom-Json -Depth 24
        if(@($diag.diagnostics).Count -ne 1 -or [string]$diag.diagnostics[0].code -cne [string]$entry.Value.code -or
           [string]$diag.diagnostics[0].severity -cne 'error' -or $null -eq $diag.diagnostics[0].sourceLocation){
            throw "C1 semantic negative '$($entry.Key)' emitted an invalid diagnostic; expected $($entry.Value.code)."
        }
        $flowNegativeCount++
        $cases.Add([pscustomobject]@{case=$entry.Key;expected=$entry.Value.code;actual=$diag.diagnostics[0].code;structured_diagnostic=$true;pe_generated=$false})
    }

    $negativeSources=[ordered]@{
        'derived_method_on_iunknown'=@'
fn invalid(ComRef<IUnknown> value) {
    return value.Present(0, 0);
}
'@
        'unrelated_method_on_buffer'=@'
fn invalid(ComRef<ID3D11Buffer> value) {
    return value.DrawIndexed(1, 0, 0);
}
'@
        'wrong_createbuffer_out_identity'=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Texture2D> output) {
    return device.CreateBuffer(descriptor, initialData, com_out<ID3D11Texture2D>(output));
}
'@
        'queryinterface_iid_out_mismatch'=@'
fn invalid(ComRef<ID3D11Buffer> value, ComOut<ID3D11Texture2D> output) {
    let iid = registered_iid<ID3D11Buffer>();
    return com_call(value, QueryInterface, iid, com_out<ID3D11Texture2D>(output));
}
'@
        'wrong_present_argument_count'=@'
fn invalid(ComRef<IDXGISwapChain> chain) {
    return chain.Present(1);
}
'@
        'arbitrary_vtable_slot'=@'
fn invalid(ComRef<ID3D11Device> device) {
    return com_call(device, 3);
}
'@
        'unregistered_registered_iid'=@'
fn invalid(ComRef<ID3D11Buffer> value, ComOut<ID3D11Buffer> output) {
    let iid = registered_iid<IUnregistered>();
    return com_call(value, QueryInterface, iid, com_out<ID3D11Buffer>(output));
}
'@
        'com_out_wrong_cell_type'=@'
fn invalid(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Texture2D> output) {
    return device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
}
'@
    }
    foreach($entry in $negativeSources.GetEnumerator()){
        $n=Invoke-C1BindingFixture -Name $entry.Key -SourceText $entry.Value
        if($n.exit_code -eq 0 -or $n.output_exists -or $n.audit_exists){throw "C1 negative fixture '$($entry.Key)' was not rejected before PE/audit output. $($n.text)"}
        $negative++
        $cases.Add([pscustomobject]@{case=$entry.Key;expected='REJECT';actual='REJECT';exit_code=$n.exit_code;pe_generated=$false})
    }
    $report=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-c1-ast-binding-tests.v1'
        candidate_commit=$ExpectedHeadSha.ToLowerInvariant()
        result='PASS_TRI_0_2C_C1_METHOD_AST_AND_INHERITED_RESOLUTION'
        interface_count=16;method_contract_count=26;resolved_method_contract_count=26;resolved_method_call_count=$ids.Count
        positive_source_cases=$positive;negative_source_cases=$negative
        flow_positive_source_cases=1;flow_negative_source_cases=$flowNegativeCount
        source_call_ownership_flow_integrated=$true;source_map_lease_flow_integrated=$true
        pre_emission_only=$true;machine_code_lowering=$false;generated_pe_image=$false;native_runtime_executed=$false
        cases=@($cases.ToArray())
    }
    $parent=Split-Path -Parent $ReportPath;New-Item -ItemType Directory -Path $parent -Force|Out-Null
    [IO.File]::WriteAllText($ReportPath,($report|ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    $report|ConvertTo-Json -Depth 6
}
catch{Write-Host ("TRI-0.2C C1 AST binding test failure: "+$_.Exception.Message);if($_.ScriptStackTrace){Write-Host $_.ScriptStackTrace};throw}
finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
