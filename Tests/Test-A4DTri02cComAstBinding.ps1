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
    return [pscustomobject]@{exit_code=$exit;output_exists=(Test-Path -LiteralPath $output -PathType Leaf);audit_path=$audit;audit_exists=(Test-Path -LiteralPath $audit -PathType Leaf);text=($lines -join [Environment]::NewLine)}
}
try{
    $positiveSource=@'
fn create_buffer(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    return hr;
}
fn query_inherited(ComRef<ID3D11Buffer> buffer, ComOut<ID3D11Buffer> output) {
    let iid = registered_iid<ID3D11Buffer>();
    return com_call(buffer, QueryInterface, iid, com_out<ID3D11Buffer>(output));
}
fn inherited_refcount(ComRef<ID3D11Buffer> buffer) {
    let added = buffer.AddRef();
    return buffer.Release();
}
fn dxgi_calls(ComRef<IDXGISwapChain> chain, ComOut<ID3D11Texture2D> surface) {
    let present = chain.Present(1, 0);
    let iid = registered_iid<ID3D11Texture2D>();
    return chain.GetBuffer(0, iid, com_out<ID3D11Texture2D>(surface));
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
       $audit.resolvedComMethodCallCount -ne 7 -or $audit.machineCodeLowering -ne $false -or
       $audit.generatedPeImage -ne $false -or $audit.nativeRuntimeExecuted -ne $false){
        throw 'C1 positive AST audit failed exact-head, contract-closure, call-count, or pre-emission assertions.'
    }
    $ids=@($audit.comMethodCalls | ForEach-Object {[string]$_.contract_id})
    foreach($expected in @('ID3D11Device.CreateBuffer','IUnknown.QueryInterface','IUnknown.AddRef','IUnknown.Release','IDXGISwapChain.Present','IDXGISwapChain.GetBuffer.Texture2D','ID3D11DeviceContext.ClearState')){
        if($ids -cnotcontains $expected){throw "C1 AST audit omitted resolved method contract '$expected'."}
    }
    $inherited=@($audit.comMethodCalls | Where-Object inherited_dispatch -eq $true)
    if($inherited.Count -ne 3 -or @($inherited | Where-Object vtable_slot -in @(0,1,2)).Count -ne 3){
        throw 'Inherited IUnknown dispatch did not resolve QueryInterface/AddRef/Release to slots 0/1/2.'
    }
    if(@($audit.comExpressions | Where-Object kind -eq 'RegisteredIID').Count -ne 2 -or
       @($audit.comExpressions | Where-Object kind -eq 'ComOut').Count -ne 3){
        throw 'Typed registered_iid/com_out expressions were not fully represented in the audit.'
    }
    $positive++
    $cases.Add([pscustomobject]@{case='member_and_com_call_all_required_intrinsics_inherited_iunknown';expected='PASS';actual='PASS';resolved_calls=$ids.Count;inherited_iunknown_calls=$inherited.Count})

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
        interface_count=16;method_contract_count=26;resolved_method_contract_count=26;resolved_method_call_count=7
        positive_source_cases=$positive;negative_source_cases=$negative
        pre_emission_only=$true;machine_code_lowering=$false;generated_pe_image=$false;native_runtime_executed=$false
        source_call_ownership_flow_integrated=$false;source_map_lease_flow_integrated=$false
        cases=@($cases.ToArray())
    }
    $parent=Split-Path -Parent $ReportPath;New-Item -ItemType Directory -Path $parent -Force|Out-Null
    [IO.File]::WriteAllText($ReportPath,($report|ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    $report|ConvertTo-Json -Depth 6
}
catch{Write-Host ("TRI-0.2C C1 AST binding test failure: "+$_.Exception.Message);if($_.ScriptStackTrace){Write-Host $_.ScriptStackTrace};throw}
finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
