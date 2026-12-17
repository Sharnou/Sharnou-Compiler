Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:ComExpectedInterfaces = [ordered]@{
'IUnknown'=@{iid='00000000-0000-0000-c000-000000000046';parent=$null;inherited=0;own=3}
'IDXGIObject'=@{iid='aec22fb8-76f3-4639-9be0-28eb43a67a2e';parent='IUnknown';inherited=3;own=4}
'IDXGIDeviceSubObject'=@{iid='3d3e0379-f9de-4d58-bb6c-18d62992f1a6';parent='IDXGIObject';inherited=7;own=1}
'IDXGISwapChain'=@{iid='310d36a0-d2e7-4c0a-aa04-6a9d23b8886a';parent='IDXGIDeviceSubObject';inherited=8;own=10}
'ID3D11Device'=@{iid='db6f6ddb-ac77-4e88-8253-819df9bbf140';parent='IUnknown';inherited=3;own=40}
'ID3D11DeviceChild'=@{iid='1841e5c8-16b0-489b-bcc8-44cfb0d5deae';parent='IUnknown';inherited=3;own=4}
'ID3D11View'=@{iid='839d1216-bb2e-412b-b7f4-a9dbebe08ed1';parent='ID3D11DeviceChild';inherited=7;own=1}
'ID3D11Resource'=@{iid='dc8e63f3-d12b-4952-b47b-5e45026a862d';parent='ID3D11DeviceChild';inherited=7;own=3}
'ID3D11Buffer'=@{iid='48570b85-d1ee-4fcd-a250-eb350722b037';parent='ID3D11Resource';inherited=10;own=1}
'ID3D11Texture2D'=@{iid='6f15aaf2-d208-4e89-9ab4-489535d34f9c';parent='ID3D11Resource';inherited=10;own=1}
'ID3D11RenderTargetView'=@{iid='dfdba067-0b8d-4865-875b-d7b4516cc164';parent='ID3D11View';inherited=8;own=1}
'ID3D11DepthStencilView'=@{iid='9fdac92a-1876-48c3-afad-25b94f84a9b6';parent='ID3D11View';inherited=8;own=1}
'ID3D11InputLayout'=@{iid='e4819ddc-4cf0-4025-bd26-5de82a3e07b7';parent='ID3D11DeviceChild';inherited=7;own=0}
'ID3D11VertexShader'=@{iid='3b301d64-d678-4289-8897-22f8928b72f3';parent='ID3D11DeviceChild';inherited=7;own=0}
'ID3D11PixelShader'=@{iid='ea82e40d-51dc-4f33-93d4-db7c9125ae8c';parent='ID3D11DeviceChild';inherited=7;own=0}
'ID3D11DeviceContext'=@{iid='c0bfa96c-e089-44fb-8eaf-26f8796190da';parent='ID3D11DeviceChild';inherited=7;own=108}
}
$script:ComExpectedMethods = [ordered]@{
'IUnknown.QueryInterface'=@{slot=0;returnType='HRESULT';width=32;signed=$true}
'IUnknown.AddRef'=@{slot=1;returnType='ULONG';width=32;signed=$false}
'IUnknown.Release'=@{slot=2;returnType='ULONG';width=32;signed=$false}
'IDXGISwapChain.Present'=@{slot=8;returnType='HRESULT';width=32;signed=$true}
'IDXGISwapChain.GetBuffer.Texture2D'=@{slot=9;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreateBuffer'=@{slot=3;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreateTexture2D'=@{slot=5;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreateRenderTargetView'=@{slot=9;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreateInputLayout'=@{slot=11;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreateVertexShader'=@{slot=12;returnType='HRESULT';width=32;signed=$true}
'ID3D11Device.CreatePixelShader'=@{slot=15;returnType='HRESULT';width=32;signed=$true}
'ID3D11DeviceContext.VSSetConstantBuffers'=@{slot=7;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.PSSetShader'=@{slot=9;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.VSSetShader'=@{slot=11;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.DrawIndexed'=@{slot=12;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.Map'=@{slot=14;returnType='HRESULT';width=32;signed=$true}
'ID3D11DeviceContext.Unmap'=@{slot=15;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.IASetInputLayout'=@{slot=17;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.IASetVertexBuffers'=@{slot=18;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.IASetIndexBuffer'=@{slot=19;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.IASetPrimitiveTopology'=@{slot=24;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.OMSetRenderTargets'=@{slot=33;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.RSSetViewports'=@{slot=44;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.CopyResource'=@{slot=47;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.ClearRenderTargetView'=@{slot=50;returnType='void';width=0;signed=$null}
'ID3D11DeviceContext.ClearState'=@{slot=110;returnType='void';width=0;signed=$null}
}
$script:ComExpectedParameterContracts = [ordered]@{
    'IUnknown.QueryInterface' = @('riid|RegisteredIID<T>|1|in|registered_iid_value', 'ppvObject|ComOut<T>|2|out|typed_com_out_cell')
    'IUnknown.AddRef' = @()
    'IUnknown.Release' = @()
    'IDXGISwapChain.Present' = @('SyncInterval|UINT|1|in|scalar', 'Flags|UINT|2|in|scalar')
    'IDXGISwapChain.GetBuffer.Texture2D' = @('Buffer|UINT|1|in|scalar', 'riid|RegisteredIID<ID3D11Texture2D>|2|in|registered_iid_value', 'ppSurface|ComOut<ID3D11Texture2D>|3|out|typed_com_out_cell')
    'ID3D11Device.CreateBuffer' = @('pDesc|NativeStructRef<D3D11_BUFFER_DESC>|1|in|native_struct_ref_pointer', 'pInitialData|NativeStructRef<D3D11_SUBRESOURCE_DATA>|2|in|native_struct_ref_pointer', 'ppBuffer|ComOut<ID3D11Buffer>|3|out|typed_com_out_cell')
    'ID3D11Device.CreateTexture2D' = @('pDesc|NativeStructRef<D3D11_TEXTURE2D_DESC>|1|in|native_struct_ref_pointer', 'pInitialData|NativeStructRef<D3D11_SUBRESOURCE_DATA>|2|in|native_struct_ref_pointer', 'ppTexture2D|ComOut<ID3D11Texture2D>|3|out|typed_com_out_cell')
    'ID3D11Device.CreateRenderTargetView' = @('pResource|ComRef<ID3D11Resource>|1|in|typed_com_ref', 'pDesc|NativeStructRef<D3D11_RENDER_TARGET_VIEW_DESC>|2|in|native_struct_ref_pointer', 'ppRTView|ComOut<ID3D11RenderTargetView>|3|out|typed_com_out_cell')
    'ID3D11Device.CreateInputLayout' = @('pInputElementDescs|NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>|1|in|bounded_struct_array_pointer', 'NumElements|UINT|2|in|scalar', 'pShaderBytecode|NativeBufferDataRef<U8>|3|in|bounded_buffer_pointer', 'BytecodeLength|U64|4|in|bounded_buffer_length', 'ppInputLayout|ComOut<ID3D11InputLayout>|5|out|typed_com_out_cell')
    'ID3D11Device.CreateVertexShader' = @('pShaderBytecode|NativeBufferDataRef<U8>|1|in|bounded_buffer_pointer', 'BytecodeLength|U64|2|in|bounded_buffer_length', 'pClassLinkage|NullOnly<ID3D11ClassLinkage>|3|in|null_only_interface_slot', 'ppVertexShader|ComOut<ID3D11VertexShader>|4|out|typed_com_out_cell')
    'ID3D11Device.CreatePixelShader' = @('pShaderBytecode|NativeBufferDataRef<U8>|1|in|bounded_buffer_pointer', 'BytecodeLength|U64|2|in|bounded_buffer_length', 'pClassLinkage|NullOnly<ID3D11ClassLinkage>|3|in|null_only_interface_slot', 'ppPixelShader|ComOut<ID3D11PixelShader>|4|out|typed_com_out_cell')
    'ID3D11DeviceContext.VSSetConstantBuffers' = @('StartSlot|UINT|1|in|scalar', 'NumBuffers|UINT|2|in|scalar', 'ppConstantBuffers|ComRefArray<ID3D11Buffer>|3|in|bounded_com_ref_array')
    'ID3D11DeviceContext.PSSetShader' = @('pPixelShader|ComRef<ID3D11PixelShader>|1|in|typed_com_ref', 'ppClassInstances|NullOnlyArray<ID3D11ClassInstance>|2|in|null_only_array', 'NumClassInstances|UINT|3|in|scalar')
    'ID3D11DeviceContext.VSSetShader' = @('pVertexShader|ComRef<ID3D11VertexShader>|1|in|typed_com_ref', 'ppClassInstances|NullOnlyArray<ID3D11ClassInstance>|2|in|null_only_array', 'NumClassInstances|UINT|3|in|scalar')
    'ID3D11DeviceContext.DrawIndexed' = @('IndexCount|UINT|1|in|scalar', 'StartIndexLocation|UINT|2|in|scalar', 'BaseVertexLocation|INT|3|in|scalar')
    'ID3D11DeviceContext.Map' = @('pResource|ComRef<ID3D11Resource>|1|in|typed_com_ref', 'Subresource|UINT|2|in|scalar', 'MapType|D3D11_MAP|3|in|scalar', 'MapFlags|UINT|4|in|scalar', 'pMappedResource|NativeStructRef<D3D11_MAPPED_SUBRESOURCE>|5|out|native_struct_ref_pointer')
    'ID3D11DeviceContext.Unmap' = @('pResource|ComRef<ID3D11Resource>|1|in|typed_com_ref', 'Subresource|UINT|2|in|scalar')
    'ID3D11DeviceContext.IASetInputLayout' = @('pInputLayout|ComRef<ID3D11InputLayout>|1|in|typed_com_ref')
    'ID3D11DeviceContext.IASetVertexBuffers' = @('StartSlot|UINT|1|in|scalar', 'NumBuffers|UINT|2|in|scalar', 'ppVertexBuffers|ComRefArray<ID3D11Buffer>|3|in|bounded_com_ref_array', 'pStrides|NativeU32ArrayRef|4|in|bounded_u32_array_pointer', 'pOffsets|NativeU32ArrayRef|5|in|bounded_u32_array_pointer')
    'ID3D11DeviceContext.IASetIndexBuffer' = @('pIndexBuffer|ComRef<ID3D11Buffer>|1|in|typed_com_ref', 'Format|DXGI_FORMAT|2|in|scalar', 'Offset|UINT|3|in|scalar')
    'ID3D11DeviceContext.IASetPrimitiveTopology' = @('Topology|D3D11_PRIMITIVE_TOPOLOGY|1|in|scalar')
    'ID3D11DeviceContext.OMSetRenderTargets' = @('NumViews|UINT|1|in|scalar', 'ppRenderTargetViews|ComRefArray<ID3D11RenderTargetView>|2|in|bounded_com_ref_array', 'pDepthStencilView|NullOnly<ID3D11DepthStencilView>|3|in|null_only_interface_slot')
    'ID3D11DeviceContext.RSSetViewports' = @('NumViewports|UINT|1|in|scalar', 'pViewports|NativeStructArrayRef<D3D11_VIEWPORT>|2|in|bounded_struct_array_pointer')
    'ID3D11DeviceContext.CopyResource' = @('pDstResource|ComRef<ID3D11Resource>|1|in|typed_com_ref', 'pSrcResource|ComRef<ID3D11Resource>|2|in|typed_com_ref')
    'ID3D11DeviceContext.ClearRenderTargetView' = @('pRenderTargetView|ComRef<ID3D11RenderTargetView>|1|in|typed_com_ref', 'ColorRGBA|NativeFloat4Ref|2|in|fixed_float4_pointer')
    'ID3D11DeviceContext.ClearState' = @()
}
$script:ComExpectedOwnershipEffects = [ordered]@{
    'IUnknown.QueryInterface' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'IUnknown.AddRef' = @('acquires_this_ref')
    'IUnknown.Release' = @('releases_this_ref')
    'IDXGISwapChain.Present' = @('borrows_this')
    'IDXGISwapChain.GetBuffer.Texture2D' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreateBuffer' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreateTexture2D' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreateRenderTargetView' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreateInputLayout' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreateVertexShader' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11Device.CreatePixelShader' = @('borrows_this', 'acquires_typed_out_ref_on_success')
    'ID3D11DeviceContext.VSSetConstantBuffers' = @('borrows_this', 'retains_pipeline_ref:ppConstantBuffers')
    'ID3D11DeviceContext.PSSetShader' = @('borrows_this', 'retains_pipeline_ref:pPixelShader')
    'ID3D11DeviceContext.VSSetShader' = @('borrows_this', 'retains_pipeline_ref:pVertexShader')
    'ID3D11DeviceContext.DrawIndexed' = @('borrows_this')
    'ID3D11DeviceContext.Map' = @('borrows_this', 'creates_mapping_lease_on_success')
    'ID3D11DeviceContext.Unmap' = @('borrows_this', 'consumes_mapping_lease')
    'ID3D11DeviceContext.IASetInputLayout' = @('borrows_this', 'retains_pipeline_ref:pInputLayout')
    'ID3D11DeviceContext.IASetVertexBuffers' = @('borrows_this', 'retains_pipeline_ref:ppVertexBuffers')
    'ID3D11DeviceContext.IASetIndexBuffer' = @('borrows_this', 'retains_pipeline_ref:pIndexBuffer')
    'ID3D11DeviceContext.IASetPrimitiveTopology' = @('borrows_this')
    'ID3D11DeviceContext.OMSetRenderTargets' = @('borrows_this', 'retains_pipeline_ref:ppRenderTargetViews')
    'ID3D11DeviceContext.RSSetViewports' = @('borrows_this')
    'ID3D11DeviceContext.CopyResource' = @('borrows_this')
    'ID3D11DeviceContext.ClearRenderTargetView' = @('borrows_this')
    'ID3D11DeviceContext.ClearState' = @('borrows_this', 'releases_pipeline_refs')
}
function Assert-ComKeys {
    param([System.Collections.IDictionary]$Object,[string[]]$Allowed,[string]$Path)
    if ($null -eq $Object) { throw "$Path must be a JSON object." }
    foreach ($key in $Object.Keys) { if ($key -cnotin $Allowed) { throw "$Path has unknown property '$key'." } }
}
function Assert-ComNoDuplicateProperties {
    param([System.Text.Json.JsonElement]$Element,[string]$Path)
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
        $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $names.Add($property.Name)) { throw "Duplicate JSON key '$($property.Name)' at $Path." }
            Assert-ComNoDuplicateProperties -Element $property.Value -Path ($Path+'.'+$property.Name)
        }
    } elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
        $i=0; foreach ($child in $Element.EnumerateArray()) { Assert-ComNoDuplicateProperties -Element $child -Path ("{0}[{1}]" -f $Path,$i); $i++ }
    }
}
function Read-ComStrictJson {
    param([string]$Path)
    $bytes=[IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { throw "UTF-8 BOM not permitted: $Path" }
    $encoding=[Text.UTF8Encoding]::new($false,$true)
    $text=$encoding.GetString($bytes)
    $doc=[System.Text.Json.JsonDocument]::Parse($text,[System.Text.Json.JsonDocumentOptions]@{AllowTrailingCommas=$false;CommentHandling=[System.Text.Json.JsonCommentHandling]::Disallow;MaxDepth=64})
    try { Assert-ComNoDuplicateProperties -Element $doc.RootElement -Path '$' } finally { $doc.Dispose() }
    return (ConvertFrom-Json -InputObject $text -AsHashtable -Depth 64)
}
function Get-ComExpectedLocation {
    param([int]$Index)
    if ($Index -eq 1) { return @{kind='register';register='RDX'} }
    if ($Index -eq 2) { return @{kind='register';register='R8'} }
    if ($Index -eq 3) { return @{kind='register';register='R9'} }
    return @{kind='stack';callerStackOffsetBytes=(32+8*($Index-4));calleeEntryStackOffsetBytes=(40+8*($Index-4))}
}
function Assert-ComParameter {
    param([System.Collections.IDictionary]$Parameter,[string]$MethodId)
    $allowed=@('name','type','abiIndex','abiLocation','direction','shape','pointerDepth','byValue','nullable','interface','targetInterface','requestedIidFrom','initialValue','cellSizeBytes','cellAlignmentBytes','mustBeNull','countParameter','maximumCount','layoutQualification','logicalType','abiGroup','abiRole','widthBits','signed','minimum','maximum','constant','allowed','allowedInterfaces','targetTypeParameter','elementType','elementWidthBits','elementCount','ownership','enumeration')
    Assert-ComKeys -Object $Parameter -Allowed $allowed -Path "$MethodId parameter"
    if ($Parameter.Contains('byValue') -and $Parameter.byValue -eq $true) { throw "$MethodId.$($Parameter.name): by-value parameter prohibited." }
    if ($Parameter.shape -ceq 'raw_void_pp' -or $Parameter.type -match '^\s*void\s*\*\s*\*') { throw "$MethodId.$($Parameter.name): unrestricted void** prohibited." }
    if ($Parameter.shape -ceq 'scalar') {
        $scalarContracts=@{
            'UINT'=@{width=32;signed=$false}
            'INT'=@{width=32;signed=$true}
            'U64'=@{width=64;signed=$false}
            'D3D11_MAP'=@{width=32;signed=$false}
            'DXGI_FORMAT'=@{width=32;signed=$false}
            'D3D11_PRIMITIVE_TOPOLOGY'=@{width=32;signed=$false}
        }
        $scalarContract=$scalarContracts[[string]$Parameter.type]
        if ($null -eq $scalarContract -or $Parameter.widthBits -ne $scalarContract.width -or $Parameter.signed -ne $scalarContract.signed) { throw "$MethodId.$($Parameter.name): scalar width/signedness does not match the frozen Win64 type." }
    }
    $allowedShapes=@('scalar','registered_iid_value','native_struct_ref_pointer','typed_com_ref','typed_com_out_cell','bounded_struct_array_pointer','bounded_buffer_pointer','bounded_buffer_length','null_only_interface_slot','null_only_array','bounded_com_ref_array','bounded_u32_array_pointer','fixed_float4_pointer')
    if ($Parameter.shape -cnotin $allowedShapes) { throw "$MethodId.$($Parameter.name): unregistered parameter shape '$($Parameter.shape)'." }
    if ($Parameter.shape -ceq 'typed_com_out_cell') {
        if ($Parameter.direction -cne 'out' -or $Parameter.pointerDepth -ne 2 -or $Parameter.cellSizeBytes -ne 8 -or $Parameter.cellAlignmentBytes -ne 8 -or $Parameter.initialValue -cne 'null') { throw "$MethodId.$($Parameter.name): invalid typed ComOut<T> cell." }
        if ([string]::IsNullOrWhiteSpace([string]$Parameter.targetInterface)) { throw "$MethodId.$($Parameter.name): ComOut target interface missing." }
        $expectedOutType="ComOut<$($Parameter.targetInterface)>"
        if ($Parameter.type -cne $expectedOutType) { throw "$MethodId.$($Parameter.name): ComOut type/target interface identity mismatch." }
        if ($Parameter.targetInterface -ceq 'T') {
            if ($MethodId -cne 'IUnknown.QueryInterface' -or $Parameter.name -cne 'ppvObject' -or -not $Parameter.Contains('requestedIidFrom') -or $Parameter.requestedIidFrom -cne 'riid') { throw "$MethodId.$($Parameter.name): generic ComOut<T> is reserved for QueryInterface with its paired RegisteredIID<T>." }
        } elseif (-not $script:ComExpectedInterfaces.Contains($Parameter.targetInterface)) { throw "$MethodId.$($Parameter.name): unregistered ComOut target." }
        if ($MethodId -ceq 'IDXGISwapChain.GetBuffer.Texture2D' -and (-not $Parameter.Contains('requestedIidFrom') -or $Parameter.requestedIidFrom -cne 'riid')) { throw 'IDXGISwapChain.GetBuffer requires a typed ComOut tied to the requested REFIID.' }
        if ($Parameter.Contains('requestedIidFrom') -and $Parameter.requestedIidFrom -and $Parameter.requestedIidFrom -cne 'riid') { throw "$MethodId.$($Parameter.name): ComOut IID must bind to the declared REFIID." }
    }
    if ($Parameter.type -like 'NativeStructRef<*>' -or $Parameter.type -like 'NativeStructArrayRef<*>') {
        if ($Parameter.pointerDepth -ne 1 -or ($Parameter.Contains('byValue') -and $Parameter.byValue -eq $true) -or $Parameter.layoutQualification -cne 'DEFERRED_TO_TRI_0_2B') { throw "$MethodId.$($Parameter.name): NativeStructRef must remain pointer-only and layout-deferred." }
    }
    if ($Parameter.shape -in @('null_only_interface_slot','null_only_array') -and $Parameter.mustBeNull -ne $true) { throw "$MethodId.$($Parameter.name): null-only parameter is not constrained to null." }
    if ($Parameter.shape -ceq 'bounded_buffer_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.abiRole -cne 'data_pointer' -or [string]::IsNullOrWhiteSpace([string]$Parameter.abiGroup))) { throw "$MethodId.$($Parameter.name): bounded buffer pointer must have a length pair." }
    if ($Parameter.shape -ceq 'bounded_buffer_length' -and ($Parameter.abiRole -cne 'length_bytes' -or $Parameter.widthBits -ne 64 -or $Parameter.signed -ne $false -or [string]::IsNullOrWhiteSpace([string]$Parameter.abiGroup) -or $Parameter.minimum -lt 1 -or $Parameter.maximum -gt 4096)) { throw "$MethodId.$($Parameter.name): bounded shader bytecode length must be unsigned U64 within the A4-C 4096-byte ceiling." }
    if ($Parameter.shape -ceq 'typed_com_ref' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false)) { throw "$MethodId.$($Parameter.name): ComRef<T> must remain a single pointer." }
    if ($Parameter.shape -ceq 'registered_iid_value') {
        if ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false) { throw "$MethodId.$($Parameter.name): IID must be a pointer-only reference." }
        if ($Parameter.type -ceq 'RegisteredIID<T>') {
            $actualAllowed=@($Parameter.allowedInterfaces | Sort-Object)
            $expectedAllowed=@($script:ComExpectedInterfaces.Keys | Sort-Object)
            if ($MethodId -cne 'IUnknown.QueryInterface' -or $Parameter.targetTypeParameter -cne 'T' -or ($actualAllowed -join '|') -cne ($expectedAllowed -join '|')) { throw 'QueryInterface RegisteredIID<T> is not constrained to the exact registered IID universe.' }
        } elseif ($Parameter.type -match '^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>
    if ($Parameter.shape -ceq 'null_only_interface_slot' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.type -notmatch '^NullOnly<[^>]+>$')) { throw "$MethodId.$($Parameter.name): null-only COM parameter must remain a typed interface pointer." }
    if ($Parameter.shape -ceq 'null_only_array' -and ($Parameter.pointerDepth -ne 2 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 0)) { throw "$MethodId.$($Parameter.name): null-only interface array contract is invalid." }
    if ($Parameter.shape -ceq 'bounded_com_ref_array') {
        if ($Parameter.pointerDepth -ne 2 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 1 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded COM interface array extent is invalid." }
        if ($Parameter.type -cne "ComRefArray<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): COM array type/interface identity mismatch." }
    }
    if ($Parameter.shape -ceq 'bounded_struct_array_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -lt 1 -or $Parameter.maximumCount -gt 16 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter))) { throw "$MethodId.$($Parameter.name): bounded structure array contract is invalid." }
    if ($Parameter.shape -ceq 'bounded_u32_array_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 1 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter))) { throw "$MethodId.$($Parameter.name): bounded UINT array contract is invalid." }
    if ($Parameter.shape -ceq 'fixed_float4_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.elementType -cne 'FLOAT' -or $Parameter.elementWidthBits -ne 32 -or $Parameter.elementCount -ne 4)) { throw "$MethodId.$($Parameter.name): FLOAT[4] input pointer contract is invalid." }
    if ($Parameter.shape -ceq 'typed_com_ref') {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface)) { throw "$MethodId.$($Parameter.name): unregistered ComRef interface." }
        if ($Parameter.type -cne "ComRef<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): ComRef type/interface identity mismatch." }
    }
    if ($Parameter.shape -ceq 'bounded_com_ref_array') {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface) -or $Parameter.type -cne "ComRefArray<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): bounded COM array identity is not registered." }
        if ([string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded COM array requires a declared count parameter." }
    }
    if ($Parameter.shape -ceq 'bounded_struct_array_pointer' -and [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded structure array requires a count parameter." }
    if ($Parameter.shape -ceq 'bounded_u32_array_pointer' -and [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded scalar array requires a count parameter." }
    if ($Parameter.shape -ceq 'registered_iid_value' -and $Parameter.Contains('interface') -and $Parameter.interface) {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface) -or $Parameter.type -cne "IID<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): IID value does not identify the registered interface." }
    }
    if ($Parameter.abiIndex -lt 1) { throw "$MethodId.$($Parameter.name): explicit ABI index must be >= 1." }
    $expected=Get-ComExpectedLocation -Index ([int]$Parameter.abiIndex)
    foreach ($key in $expected.Keys) { if ($Parameter.abiLocation[$key] -ne $expected[$key]) { throw "$MethodId.$($Parameter.name): Win64 ABI placement mismatch at argument $($Parameter.abiIndex)." } }
}
function Test-SharnouWin64ComContract {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ManifestPath,
        [Parameter(Mandatory=$true)][string]$SchemaPath,
        [Parameter()][string]$ExpectedHeadSha=''
    )
    $manifest=Read-ComStrictJson -Path $ManifestPath
    $schema=Read-ComStrictJson -Path $SchemaPath
    Assert-ComKeys -Object $manifest -Allowed @('schema','contractVersion','target','callingConvention','typeIdentities','interfaces','nativeStructReferences','methods','sdkSources','corrections','exclusions','qualificationBoundary') -Path '$'
    if ($manifest.schema -cne 'sharnou.native.win64-d3d11-com-contracts.v1' -or $manifest.contractVersion -ne 1) { throw 'Unknown TRI-0.2A manifest identity/version.' }
    if ($schema.'$schema' -cne 'https://json-schema.org/draft/2020-12/schema' -or $schema.'$id' -cne 'https://sharnou.dev/schemas/native/win64-d3d11-com-contracts.v1.schema.json' -or $schema.additionalProperties -ne $false -or $schema.type -cne 'object') { throw 'Strict TRI-0.2A JSON Schema identity/root closure mismatch.' }
    foreach ($definitionName in @('target','callingConvention','typeIdentity','interface','nativeStruct','location','parameter','return','method','sdkSources','qualificationBoundary')) {
        $definition=$schema.'$defs'[$definitionName]
        if ($null -eq $definition -or $definition.additionalProperties -ne $false) { throw "JSON Schema definition '$definitionName' is not closed." }
    }
    if ($schema.'$defs'.sdkSources.properties.headers.items.additionalProperties -ne $false) { throw 'SDK header source objects must have closed JSON Schema properties.' }
    Assert-ComKeys -Object $manifest.target -Allowed @('architecture','format','pointerSizeBytes','endianness') -Path 'target'
    Assert-ComKeys -Object $manifest.callingConvention -Allowed @('id','thisRegister','thisAbiIndex','explicitArgumentRegisters','shadowSpaceBytes','callSiteStackAlignmentBytes','argumentSlotBytes','firstStackArgumentCallerOffsetBytes','firstStackArgumentCalleeEntryOffsetBytes','stackOffsetFormula') -Path 'callingConvention'
    if ($manifest.target.architecture -cne 'AMD64' -or $manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSizeBytes -ne 8 -or $manifest.target.endianness -cne 'little') { throw 'Target must be little-endian AMD64 PE32+ with eight-byte pointers.' }
    if ($manifest.callingConvention.id -cne 'MICROSOFT_X64_UNIFIED' -or $manifest.callingConvention.thisRegister -cne 'RCX' -or $manifest.callingConvention.thisAbiIndex -ne 0 -or $manifest.callingConvention.shadowSpaceBytes -ne 32 -or $manifest.callingConvention.callSiteStackAlignmentBytes -ne 16 -or $manifest.callingConvention.argumentSlotBytes -ne 8 -or (($manifest.callingConvention.explicitArgumentRegisters -join ',') -cne 'RDX,R8,R9')) { throw 'Win64 calling-convention contract mismatch.' }
    $checks=0
    $iidSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $interfaceMap=@{}
    if (@($manifest.interfaces).Count -ne $script:ComExpectedInterfaces.Count) { throw 'Interface allowlist count mismatch.' }
    foreach ($iface in @($manifest.interfaces)) {
        Assert-ComKeys -Object $iface -Allowed @('name','iid','parent','inheritance','inheritedSlotCount','ownMethodCount','firstOwnSlot','totalSlotCount','pointerSizeBytes','byteOffsetFormula') -Path "interfaces.$($iface.name)"
        $expected=$script:ComExpectedInterfaces[[string]$iface.name]
        if ($null -eq $expected) { throw "Unregistered interface '$($iface.name)'." }
        if ($iface.iid -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -or $iface.iid -cne $expected.iid) { throw "Malformed or incorrect IID for $($iface.name)." }
        if (-not $iidSet.Add([string]$iface.iid)) { throw "Duplicate IID '$($iface.iid)'." }
        if ($iface.parent -cne $expected.parent -or $iface.inheritance -cne 'single') { throw "Inheritance chain mismatch for $($iface.name)." }
        if ($iface.inheritedSlotCount -ne $expected.inherited -or $iface.firstOwnSlot -ne $expected.inherited -or $iface.ownMethodCount -ne $expected.own -or $iface.totalSlotCount -ne ($expected.inherited+$expected.own) -or $iface.pointerSizeBytes -ne 8 -or $iface.byteOffsetFormula -cne 'slot * 8') { throw "Inherited/own slot arithmetic mismatch for $($iface.name)." }
        $interfaceMap[[string]$iface.name]=$iface; $checks+=7
    }
    foreach ($name in $script:ComExpectedInterfaces.Keys) {
        if (-not $interfaceMap.ContainsKey($name)) { throw "Missing interface '$name'." }
        $parent=$script:ComExpectedInterfaces[$name].parent
        if ($null -ne $parent -and -not $interfaceMap.ContainsKey($parent)) { throw "Missing inheritance parent '$parent'." }
    }
    $types=@($manifest.typeIdentities | ForEach-Object { [string]$_.name })
    if ($types.Count -ne 11 -or (@($types | Select-Object -Unique).Count -ne $types.Count)) { throw 'Compiler-owned type identity set contains duplicates or unexpected entries.' }
    foreach ($type in @('NativeStructRef<T>','ComRef<T>','ComOut<T>','RegisteredIID<T>','NativeStructArrayRef<T>','ComRefArray<T>','NativeU32ArrayRef','NativeFloat4Ref','NativeBuffer<U8>','NativeBuffer<I32>','HANDLE')) {
        if ($type -notin $types) { throw "Missing compiler-owned type identity '$type'." }; $checks++
    }
    if ($types.Count -ne 11) { throw "Unexpected compiler-owned type count: $($types.Count)." }
    foreach ($identity in @($manifest.typeIdentities)) {
        Assert-ComKeys -Object $identity -Allowed @('name','representation','widthBytes','alignmentBytes','byValueAllowed','layoutQualification','distinctFrom','ownership','initialValue','requestedIidMustMatchTarget','rawVoidPointerToPointerAllowed','abiUse','onlyRegisteredMethods','allowedInterfaces') -Path "typeIdentities.$($identity.name)"
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>','ComOut<T>','RegisteredIID<T>') -and ($identity.widthBytes -ne 8 -or $identity.byValueAllowed -ne $false)) { throw "Pointer wrapper $($identity.name) must be eight-byte and pointer-only." }
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>')) {
            foreach ($separate in @('HANDLE','NativePointer<U8>','NativePointer<I32>','NativeBuffer<U8>','NativeBuffer<I32>','Integer','code_pointer')) {
                if ($separate -notin @($identity.distinctFrom)) { throw "$($identity.name) does not preserve separation from $separate." }
            }
        }
        if ($identity.name -ceq 'ComOut<T>' -and ($identity.rawVoidPointerToPointerAllowed -ne $false -or $identity.initialValue -cne 'null' -or $identity.requestedIidMustMatchTarget -ne $true)) { throw 'ComOut<T> must be fail-closed, IID-bound and initialized to null.' }
        if ($identity.name -ceq 'RegisteredIID<T>') {
            $actualAllowed=@($identity.allowedInterfaces | Sort-Object)
            $expectedAllowed=@($script:ComExpectedInterfaces.Keys | Sort-Object)
            if ($identity.widthBytes -ne 8 -or $identity.alignmentBytes -ne 8 -or $identity.byValueAllowed -ne $false -or ($actualAllowed -join '|') -cne ($expectedAllowed -join '|')) { throw 'RegisteredIID<T> must be pointer-only and constrained to the exact registered IID universe.' }
        }
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>','ComOut<T>')) {
            foreach ($separate in @('HANDLE','NativePointer<U8>','NativePointer<I32>','NativeBuffer<U8>','NativeBuffer<I32>','Integer','code_pointer')) {
                if ($separate -notin @($identity.distinctFrom)) { throw "$($identity.name) does not preserve separation from $separate." }
            }
        }
    }
    $structNames=@($manifest.nativeStructReferences | ForEach-Object { [string]$_.name })
    foreach ($name in @('D3D11_BUFFER_DESC','D3D11_SUBRESOURCE_DATA','D3D11_TEXTURE2D_DESC','D3D11_RENDER_TARGET_VIEW_DESC','D3D11_INPUT_ELEMENT_DESC','D3D11_VIEWPORT','D3D11_MAPPED_SUBRESOURCE')) {
        if ($name -notin $structNames) { throw "Missing deferred structure reference '$name'." }; $checks++
    }
    foreach ($record in @($manifest.nativeStructReferences)) {
        Assert-ComKeys -Object $record -Allowed @('name','passedBy','pointerWidthBytes','fieldLayout','layoutQualification') -Path "nativeStructReferences.$($record.name)"
        if ($record.passedBy -cne 'pointer_only' -or $record.pointerWidthBytes -ne 8 -or $record.fieldLayout -cne 'NOT_DEFINED_IN_TRI_0_2A' -or $record.layoutQualification -cne 'DEFERRED_TO_TRI_0_2B') { throw "Structure $($record.name) improperly claims a layout." }
    }
    $methodMap=@{}
    if (@($manifest.methods).Count -ne $script:ComExpectedMethods.Count) { throw 'Method allowlist count mismatch.' }
    foreach ($method in @($manifest.methods)) {
        $id=[string]$method.contractId
        Assert-ComKeys -Object $method -Allowed @('contractId','interface','name','slot','directMethodOrdinal','byteOffset','abi','parameters','return','ownershipEffects') -Path "methods.$id"
        $expected=$script:ComExpectedMethods[$id]
        if ($null -eq $expected) { throw "Unregistered method '$id'." }
        if (-not $script:ComExpectedParameterContracts.Contains($id)) { throw "No frozen parameter signature exists for '$id'." }
        $expectedParameterSpecs=@($script:ComExpectedParameterContracts[$id])
        $actualParameterSpecs=@($method.parameters | ForEach-Object { "$($_['name'])|$($_['type'])|$($_['abiIndex'])|$($_['direction'])|$($_['shape'])" })
        if ($actualParameterSpecs.Count -ne $expectedParameterSpecs.Count) { throw "$id parameter count does not match the frozen SDK signature." }
        for ($signatureIndex=0; $signatureIndex -lt $expectedParameterSpecs.Count; $signatureIndex++) {
            if ($actualParameterSpecs[$signatureIndex] -cne $expectedParameterSpecs[$signatureIndex]) { throw "$id parameter $signatureIndex differs from the frozen SDK signature." }
        }
        if ($methodMap.ContainsKey($id)) { throw "Duplicate method '$id'." }
        $iface=$interfaceMap[[string]$method.interface]
        $methodParts=$id.Split('.')
        $expectedName=[string]$methodParts[1]
        if ($null -eq $iface -or $method.interface -cne $methodParts[0] -or $method.name -cne $expectedName) { throw "Invalid interface/method key '$id'." }
        if ($method.slot -ne $expected.slot -or $method.slot -lt $iface.firstOwnSlot -or $method.slot -ge $iface.totalSlotCount) { throw "Vtable slot mismatch for '$id'." }
        if ($method.directMethodOrdinal -ne ($method.slot-$iface.firstOwnSlot) -or $method.byteOffset -ne (8*$method.slot)) { throw "Vtable slot ordinal/byte offset mismatch for '$id'." }
        Assert-ComKeys -Object $method.abi -Allowed @('callingConvention','thisRegister','thisAbiIndex','shadowSpaceBytes','stackAlignmentBytes','argumentSlotBytes','explicitArgumentPlacement') -Path "methods.$id.abi"
        if ($method.abi.callingConvention -cne 'MICROSOFT_X64_UNIFIED' -or $method.abi.thisRegister -cne 'RCX' -or $method.abi.thisAbiIndex -ne 0 -or $method.abi.shadowSpaceBytes -ne 32 -or $method.abi.stackAlignmentBytes -ne 16 -or $method.abi.argumentSlotBytes -ne 8) { throw "COM this/Win64 ABI metadata mismatch for '$id'." }
        Assert-ComKeys -Object $method.return -Allowed @('type','widthBits','signed') -Path "methods.$id.return"
        if ($method.return.type -cne $expected.returnType -or $method.return.widthBits -ne $expected.width -or $method.return.signed -ne $expected.signed) { throw "Return width/signedness mismatch for '$id'." }
        if ($method.return.type -ceq 'HRESULT' -and ($method.return.widthBits -ne 32 -or $method.return.signed -ne $true)) { throw "HRESULT must be signed 32-bit for '$id'." }
        if ($method.return.type -ceq 'ULONG' -and ($method.return.widthBits -ne 32 -or $method.return.signed -ne $false)) { throw "ULONG must be unsigned 32-bit for '$id'." }
        $last=0; $groups=@{}
        foreach ($parameter in @($method.parameters)) {
            Assert-ComParameter -Parameter $parameter -MethodId $id
            if ($parameter.abiIndex -ne ($last+1)) { throw "$id parameters must occupy contiguous Win64 ABI argument indices." }
            $last=[int]$parameter.abiIndex
            if ($parameter.Contains('abiGroup') -and $parameter.abiGroup) {
                if (-not $groups.ContainsKey([string]$parameter.abiGroup)) { $groups[[string]$parameter.abiGroup]=@() }
                $groups[[string]$parameter.abiGroup]+=,$parameter
            }
            $checks++
        }
        foreach ($groupName in $groups.Keys) {
            $pair=@($groups[$groupName])
            if ($pair.Count -ne 2 -or $pair[0].abiRole -cne 'data_pointer' -or $pair[1].abiRole -cne 'length_bytes' -or $pair[1].abiIndex -ne ($pair[0].abiIndex+1)) { throw "$id bounded argument group '$groupName' is not a pointer/length pair." }
        }
        $comOutParameters=@($method.parameters | Where-Object { $_.shape -ceq 'typed_com_out_cell' })
        foreach ($outParameter in $comOutParameters) {
            if ($outParameter.Contains('requestedIidFrom') -and $outParameter.requestedIidFrom -ceq 'riid' -and $outParameter.targetInterface -cne 'T') {
                $iidParameter=@($method.parameters | Where-Object { $_.Contains('name') -and $_['name'] -ceq 'riid' })
                if ($iidParameter.Count -ne 1 -or $iidParameter[0]['interface'] -cne $outParameter.targetInterface -or $iidParameter[0]['type'] -cne "IID<$($outParameter.targetInterface)>") { throw "$id ComOut target and requested IID do not identify the same registered interface." }
            }
        }
        $effects=@($method.ownershipEffects | ForEach-Object { [string]$_ })
        if (-not $script:ComExpectedOwnershipEffects.Contains($id)) { throw "No frozen COM reference-ownership contract exists for '$id'." }
        $expectedEffects=@($script:ComExpectedOwnershipEffects[$id] | Sort-Object)
        $actualEffects=@($effects | Sort-Object)
        if (($actualEffects -join '|') -cne ($expectedEffects -join '|')) { throw "$id reference-ownership effects differ from the frozen COM contract." }
        if ($id -notin @('IUnknown.AddRef','IUnknown.Release') -and 'borrows_this' -notin $effects) { throw "$id must model the implicit this pointer as a borrowed reference." }
        $hasComOut=@($method.parameters | Where-Object { $_.shape -ceq 'typed_com_out_cell' }).Count -gt 0
        if ($hasComOut -and 'acquires_typed_out_ref_on_success' -notin $effects) { throw "$id has a ComOut parameter but lacks the successful output-reference acquisition effect." }
        if (-not $hasComOut -and 'acquires_typed_out_ref_on_success' -in $effects) { throw "$id claims an output-reference acquisition without a ComOut parameter." }
        if ($id -ceq 'IUnknown.AddRef' -and 'acquires_this_ref' -notin $effects) { throw 'AddRef must record reference acquisition.' }
        if ($id -ceq 'IUnknown.Release' -and 'releases_this_ref' -notin $effects) { throw 'Release must record reference consumption.' }
        if ($id -ceq 'ID3D11DeviceContext.PSSetShader' -and 'retains_pipeline_ref:pPixelShader' -notin $effects) { throw 'PSSetShader must record pipeline reference retention.' }
        if ($id -ceq 'ID3D11DeviceContext.VSSetShader' -and 'retains_pipeline_ref:pVertexShader' -notin $effects) { throw 'VSSetShader must record pipeline reference retention.' }
        if ($id -ceq 'ID3D11DeviceContext.ClearState' -and 'releases_pipeline_refs' -notin $effects) { throw 'ClearState must release pipeline references.' }
        if ($id -ceq 'ID3D11DeviceContext.Map' -and 'creates_mapping_lease_on_success' -notin $effects) { throw 'Map must create a mapping lease on success.' }
        if ($id -ceq 'ID3D11DeviceContext.Unmap' -and 'consumes_mapping_lease' -notin $effects) { throw 'Unmap must consume the mapping lease.' }
        $methodMap[$id]=$method; $checks+=6
    }
    foreach ($id in $script:ComExpectedMethods.Keys) { if (-not $methodMap.ContainsKey($id)) { throw "Missing registered method '$id'." } }
    Assert-ComKeys -Object $manifest.sdkSources -Allowed @('repository','repositoryCommit','repositoryCommitUrl','headers','note') -Path 'sdkSources'
    foreach ($header in @($manifest.sdkSources.headers)) { Assert-ComKeys -Object $header -Allowed @('path','gitBlobSha1','authority','url') -Path 'sdkSources.headers[]' }
    foreach ($correction in @($manifest.corrections)) { Assert-ComKeys -Object $correction -Allowed @('id','subject','resolution') -Path 'corrections[]' }
    Assert-ComKeys -Object $manifest.qualificationBoundary -Allowed @('milestone','kind','implementationChangesAllowed','nativeRuntimeRequired','layoutQualification','comDispatchQualification','geometryDrawQualification') -Path 'qualificationBoundary'
    $source=$manifest.sdkSources
    if ($source.repository -cne 'microsoft/win32metadata' -or $source.repositoryCommit -cne '91b85c95305645db8495f88c016dde0a1f324aab') { throw 'SDK source pin identity changed.' }
    $expectedHeaders=@{'generation/WinSDK/RecompiledIdlHeaders/um/d3d11.h'='073a230d38e7ddd0ac00603ffb9950ba672c527a';'generation/WinSDK/RecompiledIdlHeaders/shared/dxgi.h'='ca732a2232a195ee837eec168320fcb32f031525'}
    foreach ($header in @($source.headers)) {
        if (-not $expectedHeaders.ContainsKey([string]$header.path) -or $header.gitBlobSha1 -cne $expectedHeaders[[string]$header.path]) { throw "Unpinned or changed SDK header source: $($header.path)" }
    }
    if (@($source.headers).Count -ne 2) { throw 'Unexpected SDK source set.' }
    if ($manifest.qualificationBoundary.kind -cne 'CONTRACT_ONLY' -or $manifest.qualificationBoundary.implementationChangesAllowed -ne $false -or $manifest.qualificationBoundary.nativeRuntimeRequired -ne $false -or $manifest.qualificationBoundary.layoutQualification -cne 'DEFERRED_TO_TRI_0_2B') { throw 'TRI-0.2A scope must remain contract-only.' }
    $checks+=8
    return [pscustomobject][ordered]@{
        result='PASS_TRI_0_2A_COM_CONTRACT'
        contract_version=1
        manifest_sha256=(Get-FileHash -LiteralPath $ManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        expected_head_sha=$ExpectedHeadSha
        interface_count=$interfaceMap.Count
        method_count=$methodMap.Count
        explicit_parameter_count=(@($manifest.methods | ForEach-Object { @($_.parameters).Count } | Measure-Object -Sum).Sum)
        checks=$checks
        native_runtime_executed=$false
        com_dispatch_emitted=$false
        structure_layout_qualified=$false
        geometry_draw_executed=$false
    }
}
Export-ModuleMember -Function Test-SharnouWin64ComContract
) {
            $target=$Matches[1]
            if (-not $script:ComExpectedInterfaces.Contains($target) -or -not $Parameter.Contains('interface') -or $Parameter.interface -cne $target -or @($Parameter.allowedInterfaces).Count -ne 1 -or $Parameter.allowedInterfaces[0] -cne $target) { throw "$MethodId.$($Parameter.name): IID generic target does not match one registered interface." }
        } else { throw "$MethodId.$($Parameter.name): IID parameter lacks a registered generic type." }
    }
    if ($Parameter.shape -ceq 'null_only_interface_slot' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.type -notmatch '^NullOnly<[^>]+>$')) { throw "$MethodId.$($Parameter.name): null-only COM parameter must remain a typed interface pointer." }
    if ($Parameter.shape -ceq 'null_only_array' -and ($Parameter.pointerDepth -ne 2 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 0)) { throw "$MethodId.$($Parameter.name): null-only interface array contract is invalid." }
    if ($Parameter.shape -ceq 'bounded_com_ref_array') {
        if ($Parameter.pointerDepth -ne 2 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 1 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded COM interface array extent is invalid." }
        if ($Parameter.type -cne "ComRefArray<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): COM array type/interface identity mismatch." }
    }
    if ($Parameter.shape -ceq 'bounded_struct_array_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -lt 1 -or $Parameter.maximumCount -gt 16 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter))) { throw "$MethodId.$($Parameter.name): bounded structure array contract is invalid." }
    if ($Parameter.shape -ceq 'bounded_u32_array_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.maximumCount -ne 1 -or [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter))) { throw "$MethodId.$($Parameter.name): bounded UINT array contract is invalid." }
    if ($Parameter.shape -ceq 'fixed_float4_pointer' -and ($Parameter.pointerDepth -ne 1 -or $Parameter.byValue -ne $false -or $Parameter.elementType -cne 'FLOAT' -or $Parameter.elementWidthBits -ne 32 -or $Parameter.elementCount -ne 4)) { throw "$MethodId.$($Parameter.name): FLOAT[4] input pointer contract is invalid." }
    if ($Parameter.shape -ceq 'typed_com_ref') {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface)) { throw "$MethodId.$($Parameter.name): unregistered ComRef interface." }
        if ($Parameter.type -cne "ComRef<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): ComRef type/interface identity mismatch." }
    }
    if ($Parameter.shape -ceq 'bounded_com_ref_array') {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface) -or $Parameter.type -cne "ComRefArray<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): bounded COM array identity is not registered." }
        if ([string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded COM array requires a declared count parameter." }
    }
    if ($Parameter.shape -ceq 'bounded_struct_array_pointer' -and [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded structure array requires a count parameter." }
    if ($Parameter.shape -ceq 'bounded_u32_array_pointer' -and [string]::IsNullOrWhiteSpace([string]$Parameter.countParameter)) { throw "$MethodId.$($Parameter.name): bounded scalar array requires a count parameter." }
    if ($Parameter.shape -ceq 'registered_iid_value' -and $Parameter.Contains('interface') -and $Parameter.interface) {
        if (-not $script:ComExpectedInterfaces.Contains([string]$Parameter.interface) -or $Parameter.type -cne "IID<$($Parameter.interface)>") { throw "$MethodId.$($Parameter.name): IID value does not identify the registered interface." }
    }
    if ($Parameter.abiIndex -lt 1) { throw "$MethodId.$($Parameter.name): explicit ABI index must be >= 1." }
    $expected=Get-ComExpectedLocation -Index ([int]$Parameter.abiIndex)
    foreach ($key in $expected.Keys) { if ($Parameter.abiLocation[$key] -ne $expected[$key]) { throw "$MethodId.$($Parameter.name): Win64 ABI placement mismatch at argument $($Parameter.abiIndex)." } }
}
function Test-SharnouWin64ComContract {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ManifestPath,
        [Parameter(Mandatory=$true)][string]$SchemaPath,
        [Parameter()][string]$ExpectedHeadSha=''
    )
    $manifest=Read-ComStrictJson -Path $ManifestPath
    $schema=Read-ComStrictJson -Path $SchemaPath
    Assert-ComKeys -Object $manifest -Allowed @('schema','contractVersion','target','callingConvention','typeIdentities','interfaces','nativeStructReferences','methods','sdkSources','corrections','exclusions','qualificationBoundary') -Path '$'
    if ($manifest.schema -cne 'sharnou.native.win64-d3d11-com-contracts.v1' -or $manifest.contractVersion -ne 1) { throw 'Unknown TRI-0.2A manifest identity/version.' }
    if ($schema.'$schema' -cne 'https://json-schema.org/draft/2020-12/schema' -or $schema.'$id' -cne 'https://sharnou.dev/schemas/native/win64-d3d11-com-contracts.v1.schema.json' -or $schema.additionalProperties -ne $false -or $schema.type -cne 'object') { throw 'Strict TRI-0.2A JSON Schema identity/root closure mismatch.' }
    foreach ($definitionName in @('target','callingConvention','typeIdentity','interface','nativeStruct','location','parameter','return','method','sdkSources','qualificationBoundary')) {
        $definition=$schema.'$defs'[$definitionName]
        if ($null -eq $definition -or $definition.additionalProperties -ne $false) { throw "JSON Schema definition '$definitionName' is not closed." }
    }
    if ($schema.'$defs'.sdkSources.properties.headers.items.additionalProperties -ne $false) { throw 'SDK header source objects must have closed JSON Schema properties.' }
    Assert-ComKeys -Object $manifest.target -Allowed @('architecture','format','pointerSizeBytes','endianness') -Path 'target'
    Assert-ComKeys -Object $manifest.callingConvention -Allowed @('id','thisRegister','thisAbiIndex','explicitArgumentRegisters','shadowSpaceBytes','callSiteStackAlignmentBytes','argumentSlotBytes','firstStackArgumentCallerOffsetBytes','firstStackArgumentCalleeEntryOffsetBytes','stackOffsetFormula') -Path 'callingConvention'
    if ($manifest.target.architecture -cne 'AMD64' -or $manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSizeBytes -ne 8 -or $manifest.target.endianness -cne 'little') { throw 'Target must be little-endian AMD64 PE32+ with eight-byte pointers.' }
    if ($manifest.callingConvention.id -cne 'MICROSOFT_X64_UNIFIED' -or $manifest.callingConvention.thisRegister -cne 'RCX' -or $manifest.callingConvention.thisAbiIndex -ne 0 -or $manifest.callingConvention.shadowSpaceBytes -ne 32 -or $manifest.callingConvention.callSiteStackAlignmentBytes -ne 16 -or $manifest.callingConvention.argumentSlotBytes -ne 8 -or (($manifest.callingConvention.explicitArgumentRegisters -join ',') -cne 'RDX,R8,R9')) { throw 'Win64 calling-convention contract mismatch.' }
    $checks=0
    $iidSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $interfaceMap=@{}
    if (@($manifest.interfaces).Count -ne $script:ComExpectedInterfaces.Count) { throw 'Interface allowlist count mismatch.' }
    foreach ($iface in @($manifest.interfaces)) {
        Assert-ComKeys -Object $iface -Allowed @('name','iid','parent','inheritance','inheritedSlotCount','ownMethodCount','firstOwnSlot','totalSlotCount','pointerSizeBytes','byteOffsetFormula') -Path "interfaces.$($iface.name)"
        $expected=$script:ComExpectedInterfaces[[string]$iface.name]
        if ($null -eq $expected) { throw "Unregistered interface '$($iface.name)'." }
        if ($iface.iid -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -or $iface.iid -cne $expected.iid) { throw "Malformed or incorrect IID for $($iface.name)." }
        if (-not $iidSet.Add([string]$iface.iid)) { throw "Duplicate IID '$($iface.iid)'." }
        if ($iface.parent -cne $expected.parent -or $iface.inheritance -cne 'single') { throw "Inheritance chain mismatch for $($iface.name)." }
        if ($iface.inheritedSlotCount -ne $expected.inherited -or $iface.firstOwnSlot -ne $expected.inherited -or $iface.ownMethodCount -ne $expected.own -or $iface.totalSlotCount -ne ($expected.inherited+$expected.own) -or $iface.pointerSizeBytes -ne 8 -or $iface.byteOffsetFormula -cne 'slot * 8') { throw "Inherited/own slot arithmetic mismatch for $($iface.name)." }
        $interfaceMap[[string]$iface.name]=$iface; $checks+=7
    }
    foreach ($name in $script:ComExpectedInterfaces.Keys) {
        if (-not $interfaceMap.ContainsKey($name)) { throw "Missing interface '$name'." }
        $parent=$script:ComExpectedInterfaces[$name].parent
        if ($null -ne $parent -and -not $interfaceMap.ContainsKey($parent)) { throw "Missing inheritance parent '$parent'." }
    }
    $types=@($manifest.typeIdentities | ForEach-Object { [string]$_.name })
    if ($types.Count -ne 11 -or (@($types | Select-Object -Unique).Count -ne $types.Count)) { throw 'Compiler-owned type identity set contains duplicates or unexpected entries.' }
    foreach ($type in @('NativeStructRef<T>','ComRef<T>','ComOut<T>','RegisteredIID<T>','NativeStructArrayRef<T>','ComRefArray<T>','NativeU32ArrayRef','NativeFloat4Ref','NativeBuffer<U8>','NativeBuffer<I32>','HANDLE')) {
        if ($type -notin $types) { throw "Missing compiler-owned type identity '$type'." }; $checks++
    }
    if ($types.Count -ne 11) { throw "Unexpected compiler-owned type count: $($types.Count)." }
    foreach ($identity in @($manifest.typeIdentities)) {
        Assert-ComKeys -Object $identity -Allowed @('name','representation','widthBytes','alignmentBytes','byValueAllowed','layoutQualification','distinctFrom','ownership','initialValue','requestedIidMustMatchTarget','rawVoidPointerToPointerAllowed','abiUse','onlyRegisteredMethods','allowedInterfaces') -Path "typeIdentities.$($identity.name)"
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>','ComOut<T>') -and ($identity.widthBytes -ne 8 -or $identity.byValueAllowed -ne $false)) { throw "Pointer wrapper $($identity.name) must be eight-byte and pointer-only." }
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>')) {
            foreach ($separate in @('HANDLE','NativePointer<U8>','NativePointer<I32>','NativeBuffer<U8>','NativeBuffer<I32>','Integer','code_pointer')) {
                if ($separate -notin @($identity.distinctFrom)) { throw "$($identity.name) does not preserve separation from $separate." }
            }
        }
        if ($identity.name -ceq 'ComOut<T>' -and ($identity.rawVoidPointerToPointerAllowed -ne $false -or $identity.initialValue -cne 'null' -or $identity.requestedIidMustMatchTarget -ne $true)) { throw 'ComOut<T> must be fail-closed, IID-bound and initialized to null.' }
        if ($identity.name -ceq 'RegisteredIID<T>') {
            $actualAllowed=@($identity.allowedInterfaces | Sort-Object)
            $expectedAllowed=@($script:ComExpectedInterfaces.Keys | Sort-Object)
            if ($identity.widthBytes -ne 8 -or $identity.alignmentBytes -ne 8 -or $identity.byValueAllowed -ne $false -or ($actualAllowed -join '|') -cne ($expectedAllowed -join '|')) { throw 'RegisteredIID<T> must be pointer-only and constrained to the exact registered IID universe.' }
        }
        if ($identity.name -in @('NativeStructRef<T>','ComRef<T>','ComOut<T>')) {
            foreach ($separate in @('HANDLE','NativePointer<U8>','NativePointer<I32>','NativeBuffer<U8>','NativeBuffer<I32>','Integer','code_pointer')) {
                if ($separate -notin @($identity.distinctFrom)) { throw "$($identity.name) does not preserve separation from $separate." }
            }
        }
    }
    $structNames=@($manifest.nativeStructReferences | ForEach-Object { [string]$_.name })
    foreach ($name in @('D3D11_BUFFER_DESC','D3D11_SUBRESOURCE_DATA','D3D11_TEXTURE2D_DESC','D3D11_RENDER_TARGET_VIEW_DESC','D3D11_INPUT_ELEMENT_DESC','D3D11_VIEWPORT','D3D11_MAPPED_SUBRESOURCE')) {
        if ($name -notin $structNames) { throw "Missing deferred structure reference '$name'." }; $checks++
    }
    foreach ($record in @($manifest.nativeStructReferences)) {
        Assert-ComKeys -Object $record -Allowed @('name','passedBy','pointerWidthBytes','fieldLayout','layoutQualification') -Path "nativeStructReferences.$($record.name)"
        if ($record.passedBy -cne 'pointer_only' -or $record.pointerWidthBytes -ne 8 -or $record.fieldLayout -cne 'NOT_DEFINED_IN_TRI_0_2A' -or $record.layoutQualification -cne 'DEFERRED_TO_TRI_0_2B') { throw "Structure $($record.name) improperly claims a layout." }
    }
    $methodMap=@{}
    if (@($manifest.methods).Count -ne $script:ComExpectedMethods.Count) { throw 'Method allowlist count mismatch.' }
    foreach ($method in @($manifest.methods)) {
        $id=[string]$method.contractId
        Assert-ComKeys -Object $method -Allowed @('contractId','interface','name','slot','directMethodOrdinal','byteOffset','abi','parameters','return','ownershipEffects') -Path "methods.$id"
        $expected=$script:ComExpectedMethods[$id]
        if ($null -eq $expected) { throw "Unregistered method '$id'." }
        if (-not $script:ComExpectedParameterContracts.Contains($id)) { throw "No frozen parameter signature exists for '$id'." }
        $expectedParameterSpecs=@($script:ComExpectedParameterContracts[$id])
        $actualParameterSpecs=@($method.parameters | ForEach-Object { "$($_['name'])|$($_['type'])|$($_['abiIndex'])|$($_['direction'])|$($_['shape'])" })
        if ($actualParameterSpecs.Count -ne $expectedParameterSpecs.Count) { throw "$id parameter count does not match the frozen SDK signature." }
        for ($signatureIndex=0; $signatureIndex -lt $expectedParameterSpecs.Count; $signatureIndex++) {
            if ($actualParameterSpecs[$signatureIndex] -cne $expectedParameterSpecs[$signatureIndex]) { throw "$id parameter $signatureIndex differs from the frozen SDK signature." }
        }
        if ($methodMap.ContainsKey($id)) { throw "Duplicate method '$id'." }
        $iface=$interfaceMap[[string]$method.interface]
        $methodParts=$id.Split('.')
        $expectedName=[string]$methodParts[1]
        if ($null -eq $iface -or $method.interface -cne $methodParts[0] -or $method.name -cne $expectedName) { throw "Invalid interface/method key '$id'." }
        if ($method.slot -ne $expected.slot -or $method.slot -lt $iface.firstOwnSlot -or $method.slot -ge $iface.totalSlotCount) { throw "Vtable slot mismatch for '$id'." }
        if ($method.directMethodOrdinal -ne ($method.slot-$iface.firstOwnSlot) -or $method.byteOffset -ne (8*$method.slot)) { throw "Vtable slot ordinal/byte offset mismatch for '$id'." }
        Assert-ComKeys -Object $method.abi -Allowed @('callingConvention','thisRegister','thisAbiIndex','shadowSpaceBytes','stackAlignmentBytes','argumentSlotBytes','explicitArgumentPlacement') -Path "methods.$id.abi"
        if ($method.abi.callingConvention -cne 'MICROSOFT_X64_UNIFIED' -or $method.abi.thisRegister -cne 'RCX' -or $method.abi.thisAbiIndex -ne 0 -or $method.abi.shadowSpaceBytes -ne 32 -or $method.abi.stackAlignmentBytes -ne 16 -or $method.abi.argumentSlotBytes -ne 8) { throw "COM this/Win64 ABI metadata mismatch for '$id'." }
        Assert-ComKeys -Object $method.return -Allowed @('type','widthBits','signed') -Path "methods.$id.return"
        if ($method.return.type -cne $expected.returnType -or $method.return.widthBits -ne $expected.width -or $method.return.signed -ne $expected.signed) { throw "Return width/signedness mismatch for '$id'." }
        if ($method.return.type -ceq 'HRESULT' -and ($method.return.widthBits -ne 32 -or $method.return.signed -ne $true)) { throw "HRESULT must be signed 32-bit for '$id'." }
        if ($method.return.type -ceq 'ULONG' -and ($method.return.widthBits -ne 32 -or $method.return.signed -ne $false)) { throw "ULONG must be unsigned 32-bit for '$id'." }
        $last=0; $groups=@{}
        foreach ($parameter in @($method.parameters)) {
            Assert-ComParameter -Parameter $parameter -MethodId $id
            if ($parameter.abiIndex -ne ($last+1)) { throw "$id parameters must occupy contiguous Win64 ABI argument indices." }
            $last=[int]$parameter.abiIndex
            if ($parameter.Contains('abiGroup') -and $parameter.abiGroup) {
                if (-not $groups.ContainsKey([string]$parameter.abiGroup)) { $groups[[string]$parameter.abiGroup]=@() }
                $groups[[string]$parameter.abiGroup]+=,$parameter
            }
            $checks++
        }
        foreach ($groupName in $groups.Keys) {
            $pair=@($groups[$groupName])
            if ($pair.Count -ne 2 -or $pair[0].abiRole -cne 'data_pointer' -or $pair[1].abiRole -cne 'length_bytes' -or $pair[1].abiIndex -ne ($pair[0].abiIndex+1)) { throw "$id bounded argument group '$groupName' is not a pointer/length pair." }
        }
        $comOutParameters=@($method.parameters | Where-Object { $_.shape -ceq 'typed_com_out_cell' })
        foreach ($outParameter in $comOutParameters) {
            if ($outParameter.Contains('requestedIidFrom') -and $outParameter.requestedIidFrom -ceq 'riid' -and $outParameter.targetInterface -cne 'T') {
                $iidParameter=@($method.parameters | Where-Object { $_.Contains('name') -and $_['name'] -ceq 'riid' })
                if ($iidParameter.Count -ne 1 -or $iidParameter[0]['interface'] -cne $outParameter.targetInterface -or $iidParameter[0]['type'] -cne "IID<$($outParameter.targetInterface)>") { throw "$id ComOut target and requested IID do not identify the same registered interface." }
            }
        }
        $effects=@($method.ownershipEffects | ForEach-Object { [string]$_ })
        if (-not $script:ComExpectedOwnershipEffects.Contains($id)) { throw "No frozen COM reference-ownership contract exists for '$id'." }
        $expectedEffects=@($script:ComExpectedOwnershipEffects[$id] | Sort-Object)
        $actualEffects=@($effects | Sort-Object)
        if (($actualEffects -join '|') -cne ($expectedEffects -join '|')) { throw "$id reference-ownership effects differ from the frozen COM contract." }
        if ($id -notin @('IUnknown.AddRef','IUnknown.Release') -and 'borrows_this' -notin $effects) { throw "$id must model the implicit this pointer as a borrowed reference." }
        $hasComOut=@($method.parameters | Where-Object { $_.shape -ceq 'typed_com_out_cell' }).Count -gt 0
        if ($hasComOut -and 'acquires_typed_out_ref_on_success' -notin $effects) { throw "$id has a ComOut parameter but lacks the successful output-reference acquisition effect." }
        if (-not $hasComOut -and 'acquires_typed_out_ref_on_success' -in $effects) { throw "$id claims an output-reference acquisition without a ComOut parameter." }
        if ($id -ceq 'IUnknown.AddRef' -and 'acquires_this_ref' -notin $effects) { throw 'AddRef must record reference acquisition.' }
        if ($id -ceq 'IUnknown.Release' -and 'releases_this_ref' -notin $effects) { throw 'Release must record reference consumption.' }
        if ($id -ceq 'ID3D11DeviceContext.PSSetShader' -and 'retains_pipeline_ref:pPixelShader' -notin $effects) { throw 'PSSetShader must record pipeline reference retention.' }
        if ($id -ceq 'ID3D11DeviceContext.VSSetShader' -and 'retains_pipeline_ref:pVertexShader' -notin $effects) { throw 'VSSetShader must record pipeline reference retention.' }
        if ($id -ceq 'ID3D11DeviceContext.ClearState' -and 'releases_pipeline_refs' -notin $effects) { throw 'ClearState must release pipeline references.' }
        if ($id -ceq 'ID3D11DeviceContext.Map' -and 'creates_mapping_lease_on_success' -notin $effects) { throw 'Map must create a mapping lease on success.' }
        if ($id -ceq 'ID3D11DeviceContext.Unmap' -and 'consumes_mapping_lease' -notin $effects) { throw 'Unmap must consume the mapping lease.' }
        $methodMap[$id]=$method; $checks+=6
    }
    foreach ($id in $script:ComExpectedMethods.Keys) { if (-not $methodMap.ContainsKey($id)) { throw "Missing registered method '$id'." } }
    Assert-ComKeys -Object $manifest.sdkSources -Allowed @('repository','repositoryCommit','repositoryCommitUrl','headers','note') -Path 'sdkSources'
    foreach ($header in @($manifest.sdkSources.headers)) { Assert-ComKeys -Object $header -Allowed @('path','gitBlobSha1','authority','url') -Path 'sdkSources.headers[]' }
    foreach ($correction in @($manifest.corrections)) { Assert-ComKeys -Object $correction -Allowed @('id','subject','resolution') -Path 'corrections[]' }
    Assert-ComKeys -Object $manifest.qualificationBoundary -Allowed @('milestone','kind','implementationChangesAllowed','nativeRuntimeRequired','layoutQualification','comDispatchQualification','geometryDrawQualification') -Path 'qualificationBoundary'
    $source=$manifest.sdkSources
    if ($source.repository -cne 'microsoft/win32metadata' -or $source.repositoryCommit -cne '91b85c95305645db8495f88c016dde0a1f324aab') { throw 'SDK source pin identity changed.' }
    $expectedHeaders=@{'generation/WinSDK/RecompiledIdlHeaders/um/d3d11.h'='073a230d38e7ddd0ac00603ffb9950ba672c527a';'generation/WinSDK/RecompiledIdlHeaders/shared/dxgi.h'='ca732a2232a195ee837eec168320fcb32f031525'}
    foreach ($header in @($source.headers)) {
        if (-not $expectedHeaders.ContainsKey([string]$header.path) -or $header.gitBlobSha1 -cne $expectedHeaders[[string]$header.path]) { throw "Unpinned or changed SDK header source: $($header.path)" }
    }
    if (@($source.headers).Count -ne 2) { throw 'Unexpected SDK source set.' }
    if ($manifest.qualificationBoundary.kind -cne 'CONTRACT_ONLY' -or $manifest.qualificationBoundary.implementationChangesAllowed -ne $false -or $manifest.qualificationBoundary.nativeRuntimeRequired -ne $false -or $manifest.qualificationBoundary.layoutQualification -cne 'DEFERRED_TO_TRI_0_2B') { throw 'TRI-0.2A scope must remain contract-only.' }
    $checks+=8
    return [pscustomobject][ordered]@{
        result='PASS_TRI_0_2A_COM_CONTRACT'
        contract_version=1
        manifest_sha256=(Get-FileHash -LiteralPath $ManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        expected_head_sha=$ExpectedHeadSha
        interface_count=$interfaceMap.Count
        method_count=$methodMap.Count
        explicit_parameter_count=(@($manifest.methods | ForEach-Object { @($_.parameters).Count } | Measure-Object -Sum).Sum)
        checks=$checks
        native_runtime_executed=$false
        com_dispatch_emitted=$false
        structure_layout_qualified=$false
        geometry_draw_executed=$false
    }
}
Export-ModuleMember -Function Test-SharnouWin64ComContract
