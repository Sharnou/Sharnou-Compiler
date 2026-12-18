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
$syntax=Join-Path $root 'Stage0/SharnouC1ComMethodSyntax.ps1'
$manifestPath=Join-Path $root 'Manifests/Win64D3D11ComContracts.v1.json'
foreach($p in @($compiler,$syntax,$manifestPath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "C.2 dependency is missing: $p"}}
$manifest=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json -Depth 80
if(@($manifest.interfaces).Count -ne 16 -or @($manifest.methods).Count -ne 26){throw 'C.2 requires the frozen 16-interface/26-method registry.'}
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tri02c-c2-'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp -Force|Out-Null
$utf8=[Text.UTF8Encoding]::new($false)
$script:Cases=[Collections.Generic.List[object]]::new()
$script:Positive=0;$script:Negative=0
function Write-C2Source {
    param([string]$Name,[string]$Text)
    $path=Join-Path $temp ($Name+'.sharnou')
    [IO.File]::WriteAllText($path,$Text,$utf8)
    return $path
}
function Invoke-C2Compiler {
    param([string]$Name,[string]$Source,[string]$Output,[switch]$EnableLowering)
    $env:SHARNOU_EXACT_HEAD_SHA=$ExpectedHeadSha.ToLowerInvariant()
    $env:EXPECTED_SOURCE_SHA=$ExpectedHeadSha.ToLowerInvariant()
    $args=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$Source,'-Output',$Output)
    if($EnableLowering){$args+= '-EnableTri02cComVtableLowering'}
    $lines=@(& $pwsh @args 2>&1)
    return [pscustomobject]@{exit_code=[int]$LASTEXITCODE;output_exists=(Test-Path -LiteralPath $Output -PathType Leaf);lines=$lines;text=($lines -join [Environment]::NewLine)}
}
function Get-C2Hex {
    param([byte[]]$Bytes)
    return ([BitConverter]::ToString($Bytes).Replace('-','').ToLowerInvariant())
}
function Get-C2Sha256Bytes {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}
    finally{$sha.Dispose()}
}
try{
    $positiveSource=@'
fn query_inherited(ComRef<ID3D11Buffer> buffer, ComOut<ID3D11Buffer> output) {
    let iid = registered_iid<ID3D11Buffer>();
    let hr = buffer.QueryInterface(iid, com_out<ID3D11Buffer>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn query_intrinsic(ComRef<ID3D11Buffer> buffer, ComOut<ID3D11Buffer> output) {
    let iid = registered_iid<ID3D11Buffer>();
    let hr = com_call(buffer, QueryInterface, iid, com_out<ID3D11Buffer>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn inherited_refcount(ComRef<ID3D11Buffer> buffer) {
    let added = buffer.AddRef();
    return buffer.Release();
}
fn swapchain_calls(ComRef<IDXGISwapChain> chain, ComOut<ID3D11Texture2D> surface) {
    let present = chain.Present(1, 0);
    let iid = registered_iid<ID3D11Texture2D>();
    let getHr = chain.GetBuffer(0, iid, com_out<ID3D11Texture2D>(surface));
    if (getHr >= 0) { surface.Release(); } else { }
    return getHr;
}
fn create_buffer(ComRef<ID3D11Device> device, NativeStructRef<D3D11_BUFFER_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Buffer> output) {
    let hr = device.CreateBuffer(descriptor, initialData, com_out<ID3D11Buffer>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn create_texture(ComRef<ID3D11Device> device, NativeStructRef<D3D11_TEXTURE2D_DESC> descriptor, NativeStructRef<D3D11_SUBRESOURCE_DATA> initialData, ComOut<ID3D11Texture2D> output) {
    let hr = device.CreateTexture2D(descriptor, initialData, com_out<ID3D11Texture2D>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn create_rtv(ComRef<ID3D11Device> device, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_RENDER_TARGET_VIEW_DESC> descriptor, ComOut<ID3D11RenderTargetView> output) {
    let hr = device.CreateRenderTargetView(resource, descriptor, com_out<ID3D11RenderTargetView>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn create_layout(ComRef<ID3D11Device> device, NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC> elements, ComOut<ID3D11InputLayout> output) {
    let shaderBytes = sh_native_buffer_u8_read_only(64);
    let hr = device.CreateInputLayout(elements, 1, shaderBytes, 64, com_out<ID3D11InputLayout>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn create_vertex_shader(ComRef<ID3D11Device> device, NullOnly<ID3D11ClassLinkage> linkage, ComOut<ID3D11VertexShader> output) {
    let shaderBytes = sh_native_buffer_u8_read_only(64);
    let hr = device.CreateVertexShader(shaderBytes, 64, linkage, com_out<ID3D11VertexShader>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn create_pixel_shader(ComRef<ID3D11Device> device, NullOnly<ID3D11ClassLinkage> linkage, ComOut<ID3D11PixelShader> output) {
    let shaderBytes = sh_native_buffer_u8_read_only(64);
    let hr = device.CreatePixelShader(shaderBytes, 64, linkage, com_out<ID3D11PixelShader>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
fn map_unmap(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr >= 0) { context.Unmap(resource, 0); } else { }
    return hr;
}
fn ctx_vs_constants(ComRef<ID3D11DeviceContext> context, ComRefArray<ID3D11Buffer> buffers) {
    context.VSSetConstantBuffers(0, 1, buffers);
    context.ClearState();
    return 0;
}
fn ctx_ps_shader(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11PixelShader> pixelShader, NullOnlyArray<ID3D11ClassInstance> classInstances) {
    context.PSSetShader(pixelShader, classInstances, 0);
    context.ClearState();
    return 0;
}
fn ctx_vs_shader(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11VertexShader> vertexShader, NullOnlyArray<ID3D11ClassInstance> classInstances) {
    context.VSSetShader(vertexShader, classInstances, 0);
    context.ClearState();
    return 0;
}
fn ctx_input_layout(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11InputLayout> layout) {
    context.IASetInputLayout(layout);
    context.ClearState();
    return 0;
}
fn ctx_vertex_buffers(ComRef<ID3D11DeviceContext> context, ComRefArray<ID3D11Buffer> buffers, NativeU32ArrayRef strides, NativeU32ArrayRef offsets) {
    context.IASetVertexBuffers(0, 1, buffers, strides, offsets);
    context.ClearState();
    return 0;
}
fn ctx_index_buffer(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Buffer> indexBuffer) {
    context.IASetIndexBuffer(indexBuffer, 0, 0);
    context.ClearState();
    return 0;
}
fn ctx_topology(ComRef<ID3D11DeviceContext> context) {
    context.IASetPrimitiveTopology(4);
    return 0;
}
fn ctx_render_targets(ComRef<ID3D11DeviceContext> context, ComRefArray<ID3D11RenderTargetView> renderTargets, NullOnly<ID3D11DepthStencilView> depthStencil) {
    context.OMSetRenderTargets(1, renderTargets, depthStencil);
    context.ClearState();
    return 0;
}
fn ctx_viewports(ComRef<ID3D11DeviceContext> context, NativeStructArrayRef<D3D11_VIEWPORT> viewports) {
    context.RSSetViewports(1, viewports);
    return 0;
}
fn ctx_copy_resource(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> destination, ComRef<ID3D11Resource> source) {
    context.CopyResource(destination, source);
    return 0;
}
fn ctx_clear_render_target(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11RenderTargetView> renderTarget, NativeFloat4Ref color) {
    context.ClearRenderTargetView(renderTarget, color);
    return 0;
}
fn ctx_draw_indexed(ComRef<ID3D11DeviceContext> context) {
    context.DrawIndexed(3, 0, 0);
    return 0;
}
fn ctx_clear_state(ComRef<ID3D11DeviceContext> context) {
    context.ClearState();
    return 0;
}
'@
    $source=Write-C2Source -Name 'positive_all_26_frozen_contracts' -Text $positiveSource
    $exe=Join-Path $temp 'positive-all-contracts.exe'
    $run=Invoke-C2Compiler -Name 'positive_all_26_frozen_contracts' -Source $source -Output $exe -EnableLowering
    if($run.exit_code -ne 0 -or -not $run.output_exists){throw "C.2 positive compile failed: $($run.text)"}
    $sidecarPath=$exe+'.tri02c-com-callsites.json'
    if(-not(Test-Path -LiteralPath $sidecarPath -PathType Leaf)){throw 'C.2 positive compile did not emit .tri02c-com-callsites.json.'}
    $sidecar=Get-Content -LiteralPath $sidecarPath -Raw -Encoding UTF8|ConvertFrom-Json -Depth 100
    if($sidecar.schema -cne 'sharnou.compiler.tri-0-2c-com-vtable-callsites.v1' -or
       $sidecar.qualification -cne 'C2_BOUNDED_WIN64_COM_VTABLE_LOWERING' -or
       $sidecar.source_commit -cne $ExpectedHeadSha.ToLowerInvariant() -or
       $sidecar.machine -cne 'AMD64' -or $sidecar.optional_header_magic -cne 'PE32+' -or
       $sidecar.machine_code_lowering -ne $true -or $sidecar.generated_pe_image -ne $true -or
       $sidecar.native_runtime_executed -ne $false -or
       $sidecar.method_contract_count -ne 26 -or
       $sidecar.parsed_call_count -ne $sidecar.emitted_call_count -or
       $sidecar.emitted_call_count -ne @($sidecar.calls).Count){
        throw 'C.2 callsite sidecar identity, PE profile, pre-runtime qualification, or count assertions failed.'
    }
    $expectedIds=@($manifest.methods|ForEach-Object{[string]$_.contractId})
    $actualIds=@($sidecar.calls|ForEach-Object{[string]$_.contract_id}|Sort-Object -Unique)
    foreach($id in $expectedIds){if($actualIds -cnotcontains $id){throw "C.2 callsite sidecar omitted frozen method contract '$id'."}}
    if($actualIds.Count -ne 26){throw "C.2 emitted calls resolve to $($actualIds.Count) unique contracts, expected 26."}
    foreach($call in $sidecar.calls){
        $disp=[int]$call.slot_displacement_bytes
        if($disp -ne ([int]$call.vtable_slot*8)){throw "C.2 slot displacement mismatch for $($call.contract_id)."}
        $expectedCall=if($disp -le 0x7F){'41ff52'+([byte]$disp).ToString('x2')}else{'41ff92'+(Get-C2Hex -Bytes ([BitConverter]::GetBytes([int]$disp)))}
        if([string]$call.exact_call_bytes_hex -cne $expectedCall){throw "C.2 indirect call bytes mismatch for $($call.contract_id): $($call.exact_call_bytes_hex)."}
        if((Get-C2Sha256Bytes -Bytes ([Convert]::FromHexString([string]$call.exact_call_bytes_hex))) -cne [string]$call.exact_call_bytes_sha256){throw "C.2 exact call SHA-256 mismatch for $($call.contract_id)."}
        $dispatchHex=[string]$call.dispatch_bytes_hex
        if((-not $dispatchHex.StartsWith('4c8b11')) -or (-not $dispatchHex.EndsWith($expectedCall))){throw "C.2 dispatch byte range mismatch for $($call.contract_id)."}
        if((Get-C2Sha256Bytes -Bytes ([Convert]::FromHexString([string]$call.sequence_bytes_hex))) -cne [string]$call.sequence_sha256){throw "C.2 staging/dispatch sequence SHA-256 mismatch for $($call.contract_id)."}
        $expectedFrame=if([int]$call.argument_count -le 4){0x20}else{0x30}
        if([int]$call.outgoing_frame_size -ne $expectedFrame -or
           [int]$call.shadow_space_bytes -ne 0x20 -or
           [int]$call.call_site_alignment -ne 16 -or
           @($call.placements).Count -ne [int]$call.argument_count -or
           @($call.staging).Count -ne [int]$call.argument_count){
            throw "C.2 ABI staging/frame metadata mismatch for $($call.contract_id)."
        }
        $p0=@($call.placements|Where-Object ordinal -eq 0)
        if($p0.Count -ne 1 -or $p0[0].location -cne 'Register' -or $p0[0].register -cne 'RCX'){throw "C.2 receiver is not placed in RCX for $($call.contract_id)."}
        foreach($p in $call.placements){
            $ord=[int]$p.ordinal
            if($ord -lt 4){
                $register=@('RCX','RDX','R8','R9')[$ord]
                if($p.location -cne 'Register' -or $p.register -cne $register){throw "C.2 register placement mismatch at $($call.contract_id) ordinal $ord."}
            }else{
                $expectedOffset=0x20+(($ord-4)*8)
                if($p.location -cne 'Stack' -or [int]$p.stack_offset -ne $expectedOffset){throw "C.2 stack placement mismatch at $($call.contract_id) ordinal $ord."}
            }
        }
        $outStages=@($call.staging|Where-Object{$null -ne $_.PSObject.Properties['shape'] -and [string]$_.shape -ceq 'typed_com_out_cell'})
        $outCopies=@($call.out_cell_copybacks)
        if($outStages.Count -ne $outCopies.Count){throw "C.2 output-cell local staging/copyback cardinality mismatch for $($call.contract_id)."}
        foreach($out in $outCopies){
            $localDisp=[int]$out.local_cell_displacement
            $callerDisp=[int]$out.caller_cell_pointer_displacement
            $copyHex=[string]$out.instruction_bytes_hex
            if(([Math]::Abs($localDisp)%8) -ne 0 -or ([Math]::Abs($callerDisp)%8) -ne 0 -or
               $copyHex.Length -ne 34 -or -not $copyHex.StartsWith('4c8b95') -or
               $copyHex.Substring(28,6) -cne '4d891a' -or
               (Get-C2Sha256Bytes -Bytes ([Convert]::FromHexString($copyHex))) -cne [string]$out.instruction_sha256){
                throw "C.2 ComOut local cell zero-init/address/copyback metadata failed for $($call.contract_id)."
            }
            $matchingStage=@($outStages|Where-Object{[int]$_.ordinal -eq [int]$out.ordinal})
            if($matchingStage.Count -ne 1 -or
               $matchingStage[0].staging_kind -cne 'ZeroInitializedLocalComOutCellAddress' -or
               [int]$matchingStage[0].temporary_frame_displacement -ne $localDisp){
                throw "C.2 ComOut argument did not stage the local cell address for $($call.contract_id)."
            }
        }
    }
    foreach($required in @(
        @{id='ID3D11DeviceContext.Map';frame=0x30;stack=2},
        @{id='ID3D11Device.CreateInputLayout';frame=0x30;stack=2},
        @{id='ID3D11DeviceContext.IASetVertexBuffers';frame=0x30;stack=2},
        @{id='ID3D11DeviceContext.ClearState';frame=0x20;stack=0}
    )){
        $rows=@($sidecar.calls|Where-Object contract_id -ceq $required.id)
        $badRows=@($rows|Where-Object{[int]$_.outgoing_frame_size -ne [int]$required.frame -or [int]$_.stack_argument_count -ne [int]$required.stack})
        if($rows.Count -lt 1 -or $badRows.Count -gt 0){throw "C.2 required frame/spill case failed: $($required.id) (calls=$($rows.Count), bad=$($badRows.Count))."}
    }
    $clear=@($sidecar.calls|Where-Object contract_id -ceq 'ID3D11DeviceContext.ClearState')[0]
    if($clear.exact_call_bytes_hex -cne '41ff9270030000' -or [int]$clear.slot_displacement_bytes -ne 0x370){throw 'C.2 ClearState slot-110 disp32 encoding is not exact.'}
    foreach($iid in $sidecar.registered_iids){
        if(([int]$iid.data_offset%16)-ne 0 -or [string]$iid.bytes_hex -notmatch '^[0-9a-f]{32}$' -or
           (Get-C2Sha256Bytes -Bytes ([Convert]::FromHexString([string]$iid.bytes_hex))) -cne [string]$iid.sha256){
            throw "C.2 registered IID blob verification failed: $($iid.key)."
        }
    }
    if(@($sidecar.registered_iids).Count -lt 2){throw 'C.2 did not materialize QueryInterface/GetBuffer GUID blobs.'}
    $image=[IO.File]::ReadAllBytes($exe)
    if($image.Length -lt 0x100 -or $image[0] -ne 0x4D -or $image[1] -ne 0x5A){throw 'C.2 output is not an MZ executable.'}
    $peOffset=[BitConverter]::ToInt32($image,0x3c)
    if($peOffset -lt 0x40 -or $peOffset+26 -gt $image.Length -or
       $image[$peOffset] -ne 0x50 -or $image[$peOffset+1] -ne 0x45 -or
       [BitConverter]::ToUInt16($image,$peOffset+4) -ne 0x8664 -or
       [BitConverter]::ToUInt16($image,$peOffset+24) -ne 0x20b){
        throw 'C.2 generated image is not PE32+ AMD64.'
    }
    $imageSha=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    if($imageSha -cne [string]$sidecar.output_image_sha256){throw 'C.2 sidecar image SHA-256 does not match the generated PE.'}
    if($sidecar.ownership_analysis.sourceCallOwnershipFlowIntegrated -ne $true -or
       $sidecar.ownership_analysis.sourceMapLeaseFlowIntegrated -ne $true){
        throw 'C.2 sidecar lacks integrated ownership and Map/Unmap analyzer evidence.'
    }
    $script:Positive++
    $script:Cases.Add([pscustomobject]@{case='all_26_frozen_method_contracts_lowered';result='PASS';calls=$sidecar.emitted_call_count;unique_contracts=$actualIds.Count;clearstate_disp32=$true;three_six_argument_spills=$true;pe_sha256=$imageSha})

    # Ordinary compiler mode must reject each COM-only type, without creating a PE.
    $defaultCases=[ordered]@{
        'default_comref_rejected'='fn invalid(ComRef<ID3D11Device> value) { return 0; }'
        'default_comout_rejected'='fn invalid(ComOut<ID3D11Buffer> value) { return 0; }'
        'default_registered_iid_rejected'='fn invalid(RegisteredIID<ID3D11Buffer> value) { return 0; }'
        'default_member_call_rejected'='fn invalid(int receiver) { let result = receiver.Present(1, 0); return result; }'
        'default_registered_iid_intrinsic_rejected'='fn invalid() { let iid = registered_iid<ID3D11Buffer>(); return 0; }'
        'default_com_out_intrinsic_rejected'='fn invalid(ComOut<ID3D11Buffer> output) { let cell = com_out<ID3D11Buffer>(output); return 0; }'
        'default_com_call_intrinsic_rejected'='fn invalid(int receiver) { let result = com_call(receiver, Present, 1, 0); return result; }'
    }
    foreach($entry in $defaultCases.GetEnumerator()){
        $src=Write-C2Source -Name $entry.Key -Text $entry.Value
        $out=Join-Path $temp ($entry.Key+'.exe')
        $r=Invoke-C2Compiler -Name $entry.Key -Source $src -Output $out
        if($r.exit_code -eq 0 -or $r.output_exists){throw "Default mode accepted COM-only syntax: $($entry.Key). $($r.text)"}
        $script:Negative++
        $script:Cases.Add([pscustomobject]@{case=$entry.Key;result='REJECTED_WITHOUT_PE';exit_code=$r.exit_code})
    }
    # The manifest permits at most 16 input elements; 17 must be rejected before emission.
    $badLayoutSource=Write-C2Source -Name 'negative_input_layout_element_count_above_maximum' -Text @'
fn invalid_layout(ComRef<ID3D11Device> device, NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC> elements, ComOut<ID3D11InputLayout> output) {
    let shaderBytes = sh_native_buffer_u8_read_only(64);
    let hr = device.CreateInputLayout(elements, 17, shaderBytes, 64, com_out<ID3D11InputLayout>(output));
    if (hr >= 0) { output.Release(); } else { }
    return hr;
}
'@
    $badLayoutExe=Join-Path $temp 'negative-input-layout-count.exe'
    $badLayoutRun=Invoke-C2Compiler -Name 'negative_input_layout_element_count_above_maximum' -Source $badLayoutSource -Output $badLayoutExe -EnableLowering
    if($badLayoutRun.exit_code -eq 0 -or $badLayoutRun.output_exists){throw "C.2 accepted CreateInputLayout NumElements=17 despite the frozen maximum of 16. $($badLayoutRun.text)"}
    $script:Negative++
    $script:Cases.Add([pscustomobject]@{case='input_layout_element_count_above_manifest_maximum';result='REJECTED_BY_C2_CONTRACT_BOUND';maximum=16})

    # Full C.1 ownership/Map-lease analysis must reject an unclosed successful Map before PE emission.
    $badLease=@'
fn invalid_map(ComRef<ID3D11DeviceContext> context, ComRef<ID3D11Resource> resource, NativeStructRef<D3D11_MAPPED_SUBRESOURCE> mapped) {
    let hr = context.Map(resource, 0, 0, 0, mapped);
    if (hr >= 0) { } else { }
    return hr;
}
'@
    $leaseSource=Write-C2Source -Name 'negative_unclosed_map_lease' -Text $badLease
    $leaseExe=Join-Path $temp 'negative-unclosed-map.exe'
    $leaseRun=Invoke-C2Compiler -Name 'negative_unclosed_map_lease' -Source $leaseSource -Output $leaseExe -EnableLowering
    $diagPath=$leaseExe+'.tri02c-com-diagnostics.json'
    if($leaseRun.exit_code -eq 0 -or $leaseRun.output_exists -or -not(Test-Path -LiteralPath $diagPath -PathType Leaf)){
        throw "C.2 ownership/lease gate failed to reject pre-emission or emit its diagnostic report: $($leaseRun.text)"
    }
    $diag=Get-Content -LiteralPath $diagPath -Raw -Encoding UTF8|ConvertFrom-Json -Depth 64
    $diagCodes=@($diag.diagnostics|ForEach-Object{[string]$_.code})
    if($diag.semantic_gate -cne 'PRE_FRAME_ALLOCATION_C2' -or $diagCodes.Count -lt 1 -or
       @($diagCodes|Where-Object{$_ -match '^COM-0(0[1-9]|1[0-2])$'}).Count -lt 1){
        throw 'C.2 failed to preserve a structured COM-001..COM-012 pre-frame diagnostic.'
    }
    $script:Negative++
    $script:Cases.Add([pscustomobject]@{case='unclosed_map_lease_rejected_before_frame_and_pe';result='REJECTED_PRE_FRAME_ALLOCATION';diagnostic_codes=$diagCodes})

    $report=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-c2-lowering-tests.v1'
        candidate_commit=$ExpectedHeadSha.ToLowerInvariant()
        result='PASS_TRI_0_2C_C2_BOUNDED_WIN64_COM_VTABLE_LOWERING'
        interface_count=16;method_contract_count=26
        positive_source_cases=$script:Positive;negative_source_cases=$script:Negative
        emitted_call_count=[int]$sidecar.emitted_call_count;unique_contract_count=$actualIds.Count
        outgoing_frames_verified=$true;clearstate_slot110_disp32_verified=$true
        registered_iid_blobs_verified=$true;ownership_pre_frame_gate_verified=$true
        machine_code_lowering=$true;generated_pe_image=$true;native_runtime_executed=$false
        pe_sha256=$imageSha;sidecar_sha256=(Get-FileHash -LiteralPath $sidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
        cases=@($script:Cases.ToArray())
    }
    $parent=Split-Path -Parent $ReportPath
    New-Item -ItemType Directory -Path $parent -Force|Out-Null
    [IO.File]::WriteAllText($ReportPath,($report|ConvertTo-Json -Depth 64),$utf8)
    $artifactRoot=Join-Path (Split-Path -Parent $ReportPath) 'artifacts'
    New-Item -ItemType Directory -Path $artifactRoot -Force|Out-Null
    Copy-Item -LiteralPath $exe -Destination (Join-Path $artifactRoot 'positive-all-contracts.exe') -Force
    Copy-Item -LiteralPath $sidecarPath -Destination (Join-Path $artifactRoot 'positive-all-contracts.tri02c-com-callsites.json') -Force
    Copy-Item -LiteralPath $ReportPath -Destination (Join-Path $artifactRoot 'c2-lowering-report.json') -Force
    $report|ConvertTo-Json -Depth 6
}
catch{
    Write-Host ("TRI-0.2C C.2 lowering test failure: "+$_.Exception.Message)
    if($_.ScriptStackTrace){Write-Host $_.ScriptStackTrace}
    throw
}
finally{
    if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}
}
