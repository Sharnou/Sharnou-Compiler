Set-StrictMode -Version Latest

$script:C4RegionIdataOffset = 0x1000
$script:C4RegionSize = 0x8000
$script:C4TraceHeaderSize = 192
$script:C4TraceRecordSize = 80
$script:C4TraceMaximumRecords = 128

function Add-C4Slice {
    param([string]$Name,[int]$Size,[int]$Alignment=16)
    if ($script:C4SlicesByName.ContainsKey($Name)) { throw "C4 duplicate data slice: $Name" }
    if ($Size -le 0 -or $Alignment -le 0) { throw "C4 invalid slice extent: $Name" }
    $offset=[int]([Math]::Ceiling([double]$script:C4Cursor/[double]$Alignment)*$Alignment)
    if (($offset+$Size) -gt $script:C4RegionSize) { throw "C4 data region exhausted at $Name" }
    $slice=[pscustomobject][ordered]@{
        name=$Name;local_offset=$offset;idata_offset=($script:C4RegionIdataOffset+$offset);offset=($script:C4RegionIdataOffset+$offset)
        size=$Size;alignment=$Alignment
    }
    $script:C4SlicesByName.Add($Name,$slice)
    $script:C4Slices.Add($slice)
    $script:C4Cursor=$offset+$Size
    return $slice
}

function Set-C4Bytes {
    param([int]$Offset,[byte[]]$Bytes)
    if ($Offset -lt 0 -or ($Offset+$Bytes.Length) -gt $script:C4RegionSize) { throw 'C4 byte initializer escapes region.' }
    [Buffer]::BlockCopy($Bytes,0,$script:C4RegionBytes,$Offset,$Bytes.Length)
}

function Set-C4U32 {
    param([int]$Offset,[UInt32]$Value)
    Set-C4Bytes -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value))
}

function Set-C4U64 {
    param([int]$Offset,[UInt64]$Value)
    Set-C4Bytes -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value))
}

function Get-C4Slice {
    param([string]$Name)
    if (-not $script:C4SlicesByName.ContainsKey($Name)) { throw "C4 missing data slice: $Name" }
    return $script:C4SlicesByName[$Name]
}

function Get-C4ObjectName {
    param([string]$TypeName)
    if ($TypeName -match '^Com(?:Ref|Out|RefArray)<([A-Za-z_][A-Za-z0-9_]*)>$') { $TypeName=$Matches[1] }
    switch ($TypeName) {
        'ID3D11Device' { return 'Device' }
        'ID3D11DeviceContext' { return 'Context' }
        'IDXGISwapChain' { return 'SwapChain' }
        'ID3D11Buffer' { return 'Buffer' }
        'ID3D11Resource' { return 'Buffer' }
        'ID3D11Texture2D' { return 'Texture' }
        'ID3D11RenderTargetView' { return 'RenderTargetView' }
        'ID3D11InputLayout' { return 'InputLayout' }
        'ID3D11VertexShader' { return 'VertexShader' }
        'ID3D11PixelShader' { return 'PixelShader' }
        default { throw "C4 does not provide deterministic object type '$TypeName'." }
    }
}

function New-C4Builder {
    return [pscustomobject]@{
        Bytes=[Collections.Generic.List[byte]]::new()
        Labels=[Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
        Branches=[Collections.Generic.List[object]]::new()
        Fixups=[Collections.Generic.List[object]]::new()
    }
}

function Add-C4Bytes {
    param([object]$Builder,[byte[]]$Bytes)
    $Builder.Bytes.AddRange($Bytes)
}

function Mark-C4Label {
    param([object]$Builder,[string]$Label)
    if ($Builder.Labels.ContainsKey($Label)) { throw "C4 duplicate local label '$Label'." }
    $Builder.Labels.Add($Label,[int]$Builder.Bytes.Count)
}

function Add-C4Branch {
    param([object]$Builder,[byte[]]$Opcode,[string]$Target)
    Add-C4Bytes $Builder $Opcode
    $disp=[int]$Builder.Bytes.Count
    Add-C4Bytes $Builder ([byte[]]@(0,0,0,0))
    $Builder.Branches.Add([pscustomobject]@{disp=$disp;target=$Target})
}

function Add-C4Lea {
    param([object]$Builder,[string]$Register,[object]$Target,[string]$Kind='C4Data')
    switch ($Register) {
        'RAX' { Add-C4Bytes $Builder ([byte[]]@(0x48,0x8D,0x05)) }
        'R10' { Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8D,0x15)) }
        'R11' { Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8D,0x1D)) }
        default { throw "C4 unsupported LEA destination: $Register" }
    }
    $disp=[int]$Builder.Bytes.Count
    Add-C4Bytes $Builder ([byte[]]@(0,0,0,0))
    $Builder.Fixups.Add([pscustomobject]@{disp=$disp;target=$Target;kind=$Kind})
}

function Complete-C4Builder {
    param([object]$Builder)
    foreach ($fixup in $Builder.Branches) {
        if (-not $Builder.Labels.ContainsKey([string]$fixup.target)) { throw "C4 unresolved branch '$($fixup.target)'." }
        $relative=[int]$Builder.Labels[[string]$fixup.target]-([int]$fixup.disp+4)
        $bytes=[BitConverter]::GetBytes([Int32]$relative)
        for ($i=0;$i -lt 4;$i++) { $Builder.Bytes[[int]$fixup.disp+$i]=$bytes[$i] }
    }
    return [pscustomobject]@{bytes=$Builder.Bytes.ToArray();fixups=$Builder.Fixups.ToArray()}
}

function Add-C4Target {
    param(
        [string]$ObjectName,[int]$Slot,[string]$ContractId,[string]$Behavior,
        [string]$OutputObject='',[string]$OutputLocation='',[string]$BindingSource='',
        [int]$BindingOffset=0,[object]$IidItem=$null
    )
    $key=$ObjectName+'|'+$Slot
    if ($script:C4TargetMap.ContainsKey($key)) { throw "C4 duplicate target '$key'." }
    $object=$script:C4ObjectMap[$ObjectName]
    $method=$null
    if ($ContractId -and $script:ComMethodMap.ContainsKey($ContractId)) { $method=$script:ComMethodMap[$ContractId] }
    $target=[pscustomobject][ordered]@{
        object_name=$ObjectName;interface=$object.interface;interface_id=[int]$object.interface_id
        slot=$Slot;contract_id=$ContractId;behavior=$Behavior
        output_object=$OutputObject;output_location=$OutputLocation
        binding_source=$BindingSource;binding_offset=$BindingOffset;iid_item=$IidItem
        argument_count=$(if ($null -ne $method) { 1+@($method.parameters).Count } else { 1 })
        label=('__sharnou_c4_'+$ObjectName+'_slot_'+$Slot)
        start_offset=-1;end_offset=-1;sha256=''
    }
    $script:C4TargetMap.Add($key,$target)
    $script:C4Targets.Add($target)
    return $target
}

function Initialize-SharnouC4ComProbe {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$TracePath)
    if (-not $script:Tri02cComVtableLoweringEnabled) { throw 'C4 requires -EnableTri02cComVtableLowering.' }
    if ($script:OutputKind -cne 'Executable') { throw 'C4 is executable-only.' }
    $traceName=[string]$TracePath
    if ([string]::IsNullOrWhiteSpace($traceName) -or $traceName.Length -gt 180) { throw 'C4 trace filename is empty or exceeds the ANSI path bound.' }
    if ([IO.Path]::GetFileName($traceName) -cne $traceName -or $traceName -in @('.', '..')) { throw 'C4 trace path must be a single relative filename for reproducible clean-runner replay.' }
    if ($traceName.ToCharArray() | Where-Object { [int]$_ -gt 0x7F }) { throw 'C4 trace filename must contain ASCII characters only.' }

    $script:C4TracePath=$traceName
    $script:C4RegionBytes=[byte[]]::new($script:C4RegionSize)
    $script:C4Cursor=0
    $script:C4Slices=[Collections.Generic.List[object]]::new()
    $script:C4SlicesByName=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $script:C4Objects=[Collections.Generic.List[object]]::new()
    $script:C4ObjectMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $script:C4Targets=[Collections.Generic.List[object]]::new()
    $script:C4TargetMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $script:C4VtableStores=[Collections.Generic.List[object]]::new()
    $script:C4OutputCells=[Collections.Generic.List[object]]::new()
    $script:C4ParameterSlices=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $script:C4ArrayInitializers=[Collections.Generic.List[object]]::new()
    $script:C4NamedCells=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $script:C4LeafRanges=[Collections.Generic.List[object]]::new()

    $specs=@(
        @{name='Buffer';interface='ID3D11Buffer';id=1},
        @{name='Device';interface='ID3D11Device';id=2},
        @{name='SwapChain';interface='IDXGISwapChain';id=3},
        @{name='Context';interface='ID3D11DeviceContext';id=4},
        @{name='Texture';interface='ID3D11Texture2D';id=5},
        @{name='RenderTargetView';interface='ID3D11RenderTargetView';id=6},
        @{name='InputLayout';interface='ID3D11InputLayout';id=7},
        @{name='VertexShader';interface='ID3D11VertexShader';id=8},
        @{name='PixelShader';interface='ID3D11PixelShader';id=9}
    )
    foreach ($spec in $specs) {
        $vtable=Add-C4Slice -Name ('vtable_'+$spec.name) -Size (111*8) -Alignment 16
        $object=Add-C4Slice -Name ('object_'+$spec.name) -Size 128 -Alignment 16
        $row=[pscustomobject]@{
            name=$spec.name;interface=$spec.interface;interface_id=[int]$spec.id
            vtable=$vtable;object=$object
        }
        $script:C4Objects.Add($row)
        $script:C4ObjectMap.Add([string]$spec.name,$row)
    }

    $script:C4Trace=Add-C4Slice -Name 'trace' -Size ($script:C4TraceHeaderSize+($script:C4TraceRecordSize*$script:C4TraceMaximumRecords)) -Alignment 16
    $script:C4MappedPayload=Add-C4Slice -Name 'mapped_payload' -Size 64 -Alignment 16
    $script:C4DummyNative=Add-C4Slice -Name 'dummy_native' -Size 512 -Alignment 16
    $script:C4DummyU32=Add-C4Slice -Name 'dummy_u32' -Size 64 -Alignment 16
    $script:C4DummyFloat4=Add-C4Slice -Name 'dummy_float4' -Size 16 -Alignment 16
    $script:C4InvalidIid=Add-C4Slice -Name 'invalid_iid' -Size 16 -Alignment 16
    $script:C4FileHandle=Add-C4Slice -Name 'trace_file_handle' -Size 8 -Alignment 8
    $script:C4BytesWritten=Add-C4Slice -Name 'trace_bytes_written' -Size 4 -Alignment 4
    $pathBytes=[Text.Encoding]::ASCII.GetBytes($traceName)
    $script:C4TracePathSlice=Add-C4Slice -Name 'trace_path' -Size ($pathBytes.Length+1) -Alignment 1
    Set-C4Bytes -Offset $script:C4TracePathSlice.local_offset -Bytes ([byte[]]($pathBytes+[byte]0))
    [Array]::Copy([Text.Encoding]::ASCII.GetBytes('SHC4TRC1'),0,$script:C4RegionBytes,$script:C4Trace.local_offset,8)
    Set-C4U32 ($script:C4Trace.local_offset+8) 1
    Set-C4U32 ($script:C4Trace.local_offset+12) $script:C4TraceHeaderSize
    Set-C4U64 ($script:C4Trace.local_offset+16) 0
    Set-C4U32 ($script:C4Trace.local_offset+24) $script:C4TraceRecordSize
    Set-C4U32 ($script:C4Trace.local_offset+28) $script:C4TraceMaximumRecords
    $badGuid=[Guid]::Parse('11111111-2222-3333-4444-555555555555').ToByteArray()
    Set-C4Bytes -Offset $script:C4InvalidIid.local_offset -Bytes $badGuid

    $bufferIid=Register-Tri02cComGuidBlob -InterfaceName 'ID3D11Buffer'
    $textureIid=Register-Tri02cComGuidBlob -InterfaceName 'ID3D11Texture2D'

    foreach ($obj in $script:C4Objects) {
        $iidItem=$null
        if ($obj.name -ceq 'Buffer') { $iidItem=$bufferIid }
        if ($obj.name -ceq 'Texture') { $iidItem=$textureIid }
        $null=Add-C4Target $obj.name 0 'IUnknown.QueryInterface' 'QueryInterface' '' 'R8' '' 0 $iidItem
        $null=Add-C4Target $obj.name 1 'IUnknown.AddRef' 'AddRef'
        $null=Add-C4Target $obj.name 2 'IUnknown.Release' 'Release'
    }

    $methodTargets=@(
        @{o='Device';id='ID3D11Device.CreateBuffer';b='Create';out='Buffer';loc='R9'},
        @{o='Device';id='ID3D11Device.CreateTexture2D';b='Create';out='Texture';loc='R9'},
        @{o='Device';id='ID3D11Device.CreateRenderTargetView';b='Create';out='RenderTargetView';loc='R9'},
        @{o='Device';id='ID3D11Device.CreateInputLayout';b='Create';out='InputLayout';loc='Stack30'},
        @{o='Device';id='ID3D11Device.CreateVertexShader';b='Create';out='VertexShader';loc='Stack28'},
        @{o='Device';id='ID3D11Device.CreatePixelShader';b='Create';out='PixelShader';loc='Stack28'},
        @{o='SwapChain';id='IDXGISwapChain.Present';b='HResult'},
        @{o='SwapChain';id='IDXGISwapChain.GetBuffer.Texture2D';b='GetBuffer';out='Texture';loc='R9';iid='ID3D11Texture2D'},
        @{o='Context';id='ID3D11DeviceContext.VSSetConstantBuffers';b='Binding';source='R9Array';offset=32},
        @{o='Context';id='ID3D11DeviceContext.PSSetShader';b='Binding';source='RDX';offset=40},
        @{o='Context';id='ID3D11DeviceContext.VSSetShader';b='Binding';source='RDX';offset=48},
        @{o='Context';id='ID3D11DeviceContext.DrawIndexed';b='Noop'},
        @{o='Context';id='ID3D11DeviceContext.Map';b='Map'},
        @{o='Context';id='ID3D11DeviceContext.Unmap';b='Unmap'},
        @{o='Context';id='ID3D11DeviceContext.IASetInputLayout';b='Binding';source='RDX';offset=56},
        @{o='Context';id='ID3D11DeviceContext.IASetVertexBuffers';b='Binding';source='R9Array';offset=64},
        @{o='Context';id='ID3D11DeviceContext.IASetIndexBuffer';b='Binding';source='RDX';offset=72},
        @{o='Context';id='ID3D11DeviceContext.IASetPrimitiveTopology';b='Noop'},
        @{o='Context';id='ID3D11DeviceContext.OMSetRenderTargets';b='Binding';source='R8Array';offset=80},
        @{o='Context';id='ID3D11DeviceContext.RSSetViewports';b='Noop'},
        @{o='Context';id='ID3D11DeviceContext.CopyResource';b='Noop'},
        @{o='Context';id='ID3D11DeviceContext.ClearRenderTargetView';b='Noop'},
        @{o='Context';id='ID3D11DeviceContext.ClearState';b='ClearState'}
    )
    foreach ($entry in $methodTargets) {
        $contract=[string]$entry.id
        if (-not $script:ComMethodMap.ContainsKey($contract)) { throw "C4 manifest contract missing: $contract" }
        $method=$script:ComMethodMap[$contract]
        $iid=$null
        if ($entry.ContainsKey('iid')) {
            if ($entry.iid -ceq 'ID3D11Texture2D') { $iid=$textureIid }
            else { throw "C4 method IID is not registered: $($entry.iid)" }
        }
        $null=Add-C4Target ([string]$entry.o) ([int]$method.slot) $contract ([string]$entry.b) ([string]$entry.out) ([string]$entry.loc) ([string]$entry.source) ([int]$entry.offset) $iid
    }

    foreach ($fn in ($script:Functions.Values | Sort-Object Index)) {
        foreach ($p in @($fn.Parameters)) {
            $key=[string]$fn.Name+'|'+[string]$p.Text
            $type=[string]$p.Type
            if ($type -match '^ComOut<') {
                $cell=Add-C4Slice -Name ('out_'+$fn.Name+'_'+$p.Text) -Size 8 -Alignment 8
                $script:C4ParameterSlices.Add($key,$cell)
                $script:C4OutputCells.Add([pscustomobject]@{
                    name=($fn.Name+'.'+$p.Text);slice=$cell;expected_object=(Get-C4ObjectName $type);failure_case=$false
                })
            } elseif ($type -match '^ComRefArray<') {
                $array=Add-C4Slice -Name ('array_'+$fn.Name+'_'+$p.Text) -Size 8 -Alignment 8
                $script:C4ParameterSlices.Add($key,$array)
                $script:C4ArrayInitializers.Add([pscustomobject]@{slice=$array;object_name=(Get-C4ObjectName $type)})
            }
        }
    }

    foreach ($named in @(
        @{name='sfalse_query';object='Buffer';failure=$false},
        @{name='oom_query';object='Buffer';failure=$true},
        @{name='nointerface_query';object='Buffer';failure=$true},
        @{name='oom_create_buffer';object='Buffer';failure=$true},
        @{name='device_removed_surface';object='Texture';failure=$true},
        @{name='invalid_iid_query';object='Buffer';failure=$true}
    )) {
        $cell=Add-C4Slice -Name ('out_'+$named.name) -Size 8 -Alignment 8
        $script:C4NamedCells.Add([string]$named.name,$cell)
        $script:C4OutputCells.Add([pscustomobject]@{
            name=[string]$named.name;slice=$cell;expected_object=[string]$named.object;failure_case=[bool]$named.failure
        })
    }

    $script:C4RegionItem=[pscustomobject]@{Offset=$script:C4RegionIdataOffset;Bytes=$script:C4RegionBytes}
    $script:C4TraceCursorItem=[pscustomobject]@{Offset=($script:C4Trace.idata_offset+16)}
    $script:C4Enabled=$true
}

function Emit-C4LeaData {
    param([string]$Register,[object]$Target,[string]$Kind='C4Data')
    switch($Register) {
        'RAX' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x05)) }
        'R10' { Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8D,0x15)) }
        'R11' { Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8D,0x1D)) }
        default { throw "C4 unsupported LEA register '$Register'." }
    }
    $disp=[int]$script:Code.Count
    Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{Kind=$Kind;DispOffset=$disp;Target=$Target})
}

function Emit-C4LeaCode {
    param([string]$Register,[string]$Label)
    Emit-C4LeaData -Register $Register -Target $Label -Kind 'CodeAddress'
}

function Emit-C4MoveRaxToR10 {
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2))
}

function Emit-C4MaterializeRuntimeState {
    foreach ($obj in $script:C4Objects) {
        Emit-C4LeaData -Register 'R11' -Target $obj.object
        Emit-C4LeaData -Register 'R10' -Target $obj.vtable
        Emit-Bytes -Bytes ([byte[]]@(0x4D,0x89,0x13)) # [R11]=vtable
        Emit-Bytes -Bytes ([byte[]]@(0x49,0xC7,0x43,0x08,0x01,0x00,0x00,0x00)) # refcount=1
        Emit-C4LeaData -Register 'R10' -Target $script:C4TraceCursorItem # trace count field
        Emit-Bytes -Bytes ([byte[]]@(0x4D,0x89,0x53,0x10)) # object+16 = &trace.count
        Emit-Bytes -Bytes ([byte[]]@(0x41,0xC7,0x43,0x18,0x00,0x00,0x00,0x00)) # HRESULT mode
    }
    foreach ($obj in $script:C4Objects) {
        Emit-C4LeaData -Register 'R11' -Target $obj.vtable
        foreach ($target in @($script:C4Targets | Where-Object { $_.object_name -ceq $obj.name } | Sort-Object slot)) {
            $lea=[int]$script:Code.Count
            Emit-C4LeaCode -Register 'R10' -Label ([string]$target.label)
            $store=[int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0x4D,0x89,0x93))
            Emit-I32 -Value ([int]$target.slot*8)
            $script:C4VtableStores.Add([pscustomobject]@{
                object_name=$obj.name;slot=[int]$target.slot;target_label=$target.label
                lea_instruction_offset=$lea;store_instruction_offset=$store
            })
        }
    }
    foreach ($entry in $script:C4ArrayInitializers) {
        Emit-C4LeaData -Register 'R10' -Target $entry.slice
        Emit-C4LeaData -Register 'RAX' -Target $script:C4ObjectMap[[string]$entry.object_name].object
        Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02)) # [R10]=RAX
    }
}

function Get-C4ArgumentValue {
    param([object]$Function,[object]$Parameter)
    $type=[string]$Parameter.Type
    $key=[string]$Function.Name+'|'+[string]$Parameter.Text
    if ($type -match '^ComRef<') {
        return [pscustomobject]@{kind='slice';slice=$script:C4ObjectMap[(Get-C4ObjectName $type)].object}
    }
    if ($type -match '^ComOut<') {
        if (-not $script:C4ParameterSlices.ContainsKey($key)) { throw "C4 output cell missing: $key" }
        return [pscustomobject]@{kind='slice';slice=$script:C4ParameterSlices[$key]}
    }
    if ($type -match '^ComRefArray<') {
        return [pscustomobject]@{kind='slice';slice=$script:C4ParameterSlices[$key]}
    }
    if ($type -match '^(NullOnly|NullOnlyArray)<') {
        return [pscustomobject]@{kind='integer';value=0}
    }
    if ($type -match '^NativeU32ArrayRef') { return [pscustomobject]@{kind='slice';slice=$script:C4DummyU32} }
    if ($type -match '^NativeFloat4Ref') { return [pscustomobject]@{kind='slice';slice=$script:C4DummyFloat4} }
    if ($type -match '^(NativeStructRef|NativeStructArrayRef|NativeBufferDataRef|NativePointer)<') {
        return [pscustomobject]@{kind='slice';slice=$script:C4DummyNative}
    }
    if ($type -ceq 'String') { throw "C4 has no String parameter marshaller for $key." }
    return [pscustomobject]@{kind='integer';value=0}
}

function Emit-C4InvokeSourceFunction {
    param([string]$Name,[hashtable]$Overrides=@{})
    if (-not $script:Functions.ContainsKey($Name)) { throw "C4 positive source does not contain '$Name'." }
    $fn=$script:Functions[$Name]
    if (@($fn.Parameters).Count -gt 4) { throw "C4 function has more than four source arguments: $Name." }
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
    for ($i=0;$i -lt @($fn.Parameters).Count;$i++) {
        $p=$fn.Parameters[$i]
        if ($Overrides.ContainsKey([string]$p.Text)) {
            $arg=[pscustomobject]@{kind='slice';slice=$Overrides[[string]$p.Text]}
        } else {
            $arg=Get-C4ArgumentValue -Function $fn -Parameter $p
        }
        if ($arg.kind -ceq 'slice') {
            Emit-C4LeaData -Register 'RAX' -Target $arg.slice
        } else {
            if ([long]$arg.value -eq 0) { Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) }
            else { Emit-Bytes -Bytes ([byte[]]@(0xB8));Emit-I32 -Value ([long]$arg.value) }
        }
        Emit-MoveRaxToWin64ArgumentRegister -RegisterIndex $i
    }
    Emit-CallFunction -Name $Name
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
}

function Emit-C4SetHresultMode {
    param([string]$ObjectName,[int]$Mode)
    Emit-C4LeaData -Register 'R11' -Target $script:C4ObjectMap[$ObjectName].object
    Emit-Bytes -Bytes ([byte[]]@(0x41,0xC7,0x43,0x18))
    Emit-I32 -Value $Mode
}

function Emit-C4InvokeInvalidIid {
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4ObjectMap['Buffer'].object
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4InvalidIid
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4NamedCells['invalid_iid_query']
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0,0x4C,0x8B,0x11,0x41,0xFF,0x12))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
}

function Emit-C4WriteTrace {
    $openFail=New-UniqueLabel -Prefix 'c4_open_failed'
    $writeFail=New-UniqueLabel -Prefix 'c4_write_failed'
    $done=New-UniqueLabel -Prefix 'c4_trace_done'
    # CreateFileA(tracePath, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, NORMAL, NULL)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x40))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4TracePathSlice
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0xBA,0x00,0x00,0x00,0x40,0x45,0x33,0xC0,0x45,0x33,0xC9))
    Emit-StackArgumentImmediate -Offset 0x20 -Value 2
    Emit-StackArgumentImmediate -Offset 0x28 -Value 0x80
    Emit-StackArgumentImmediate -Offset 0x30 -Value 0
    Emit-CallIat -TargetRva ([UInt32]0x30A0)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x40,0x48,0x83,0xF8,0xFF))
    Emit-JumpConditional -ConditionCode 0x84 -Label $openFail
    Emit-C4LeaData -Register 'R10' -Target $script:C4FileHandle
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0x02))
    # WriteFile(handle, region, exact size, bytesWritten, NULL)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x30))
    Emit-C4LeaData -Register 'R10' -Target $script:C4FileHandle
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x0A))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4RegionItem
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2,0x41,0xB8))
    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$script:C4RegionSize))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4BytesWritten
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))
    Emit-StackArgumentImmediate -Offset 0x20 -Value 0
    Emit-CallIat -TargetRva ([UInt32]0x3078)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x30,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $writeFail
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
    Emit-C4LeaData -Register 'R10' -Target $script:C4FileHandle
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x0A))
    Emit-CallIat -TargetRva ([UInt32]0x30B8)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
    Emit-Jump -Label $done
    Mark-CodeLabel -Label $openFail
    Mark-CodeLabel -Label $writeFail
    Emit-C4LeaData -Register 'R10' -Target $script:C4Trace
    Emit-Bytes -Bytes ([byte[]]@(0x41,0xC7,0x82))
    Emit-I32 -Value 32
    Emit-I32 -Value 1
    Mark-CodeLabel -Label $done
}

function Emit-SharnouC4ComProbeBootstrap {
    if (-not $script:C4Enabled) { return }
    if ($null -eq $script:ActiveContext -or [string]$script:ActiveContext.FunctionId -cne 'entry:__entry') { throw 'C4 bootstrap must be emitted in the executable entry function.' }
    Emit-C4MaterializeRuntimeState
    foreach ($fn in ($script:Functions.Values | Sort-Object Index)) {
        Emit-C4InvokeSourceFunction -Name ([string]$fn.Name)
    }
    Emit-C4SetHresultMode -ObjectName 'Buffer' -Mode 1
    Emit-C4InvokeSourceFunction -Name 'query_inherited' -Overrides @{output=$script:C4NamedCells['sfalse_query']}
    Emit-C4SetHresultMode -ObjectName 'Buffer' -Mode 3
    Emit-C4InvokeSourceFunction -Name 'query_inherited' -Overrides @{output=$script:C4NamedCells['oom_query']}
    Emit-C4SetHresultMode -ObjectName 'Buffer' -Mode 4
    Emit-C4InvokeSourceFunction -Name 'query_inherited' -Overrides @{output=$script:C4NamedCells['nointerface_query']}
    Emit-C4SetHresultMode -ObjectName 'Buffer' -Mode 0
    Emit-C4InvokeInvalidIid
    Emit-C4SetHresultMode -ObjectName 'Device' -Mode 3
    Emit-C4InvokeSourceFunction -Name 'create_buffer' -Overrides @{output=$script:C4NamedCells['oom_create_buffer']}
    Emit-C4SetHresultMode -ObjectName 'Device' -Mode 0
    Emit-C4SetHresultMode -ObjectName 'SwapChain' -Mode 1
    Emit-C4InvokeSourceFunction -Name 'swapchain_calls' -Overrides @{surface=$script:C4NamedCells['sfalse_query']}
    Emit-C4SetHresultMode -ObjectName 'SwapChain' -Mode 2
    Emit-C4InvokeSourceFunction -Name 'swapchain_calls' -Overrides @{surface=$script:C4NamedCells['device_removed_surface']}
    Emit-C4SetHresultMode -ObjectName 'SwapChain' -Mode 0
    Emit-C4SetHresultMode -ObjectName 'Context' -Mode 3
    Emit-C4InvokeSourceFunction -Name 'map_unmap'
    Emit-C4SetHresultMode -ObjectName 'Context' -Mode 0

    # The final Release is an indirect COM vtable call through the runtime-built
    # writable vtable. No PE static absolute code pointer is emitted.
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
    Emit-C4LeaData -Register 'RAX' -Target $script:C4ObjectMap['Buffer'].object
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1,0x4C,0x8B,0x11,0x41,0xFF,0x52,0x10))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
    Emit-C4WriteTrace
}

function Add-C4TargetTracePrefix {
    param([object]$Builder,[object]$Target)
    # Trace cursor points at the 64-bit count at trace-header offset +16.
    Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8B,0x51,0x10,0x49,0x8B,0x02,0x48,0x3D))
    Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]$script:C4TraceMaximumRecords))
    Add-C4Branch $Builder ([byte[]]@(0x0F,0x83)) 'overflow'
    Add-C4Bytes $Builder ([byte[]]@(0x49,0xFF,0x02,0x4C,0x8B,0xD8)) # inc [r10]; mov r11,rax
    Add-C4Lea $Builder 'R11' $script:C4Trace
    Add-C4Bytes $Builder ([byte[]]@(0x49,0x81,0xC3))
    Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]$script:C4TraceHeaderSize))
    Add-C4Bytes $Builder ([byte[]]@(0x48,0x6B,0xC0))
    Add-C4Bytes $Builder ([byte[]]@($script:C4TraceRecordSize))
    Add-C4Bytes $Builder ([byte[]]@(0x49,0x01,0xC3))
    Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x03))
    Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]$Target.slot))
    Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x43,0x04))
    Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]$Target.interface_id))
    Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x43,0x08))
    Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]$Target.argument_count))
    Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x43,0x0C,0,0,0,0))
    Add-C4Bytes $Builder ([byte[]]@(0x49,0x89,0x4B,0x10,0x49,0x89,0x53,0x18,0x4D,0x89,0x43,0x20,0x4D,0x89,0x4B,0x28))
    if ([int]$Target.argument_count -ge 5) {
        Add-C4Bytes $Builder ([byte[]]@(0x48,0x8B,0x44,0x24,0x28,0x49,0x89,0x43,0x30))
    } else {
        Add-C4Bytes $Builder ([byte[]]@(0x49,0xC7,0x43,0x30,0,0,0,0))
    }
    if ([int]$Target.argument_count -ge 6) {
        Add-C4Bytes $Builder ([byte[]]@(0x48,0x8B,0x44,0x24,0x30,0x49,0x89,0x43,0x38))
    } else {
        Add-C4Bytes $Builder ([byte[]]@(0x49,0xC7,0x43,0x38,0,0,0,0))
    }
    Add-C4Bytes $Builder ([byte[]]@(0x49,0x8B,0x02,0x48,0xFF,0xC8,0x49,0x89,0x43,0x48))
    $obj=$script:C4ObjectMap[[string]$Target.object_name].object
    Add-C4Lea $Builder 'R10' $obj
    Add-C4Bytes $Builder ([byte[]]@(0x4D,0x89,0x5A,0x70,0x4C,0x39,0xD1))
    Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) 'invalid_this'
}

function Add-C4HresultSelection {
    param([object]$Builder,[string]$Prefix)
    $map=@(
        @{mode=0;name='ok';bytes=[byte[]]@(0x31,0xC0)},
        @{mode=1;name='sfalse';bytes=[byte[]]@(0xB8,0x01,0,0,0)},
        @{mode=2;name='removed';bytes=[byte[]]@(0xB8,0x05,0,0x7A,0x88)},
        @{mode=3;name='oom';bytes=[byte[]]@(0xB8,0x0E,0,0x07,0x80)},
        @{mode=4;name='nointerface';bytes=[byte[]]@(0xB8,0x02,0,0,0x80)}
    )
    Add-C4Bytes $Builder ([byte[]]@(0x8B,0x41,0x18))
    foreach ($item in $map) {
        Add-C4Bytes $Builder ([byte[]]@(0x83,0xF8,[byte]$item.mode))
        Add-C4Branch $Builder ([byte[]]@(0x0F,0x84)) ($Prefix+'_'+$item.name)
    }
    Add-C4Bytes $Builder ([byte[]]@(0xB8,0x05,0,0,0x80))
    Add-C4Branch $Builder ([byte[]]@(0xE9)) ($Prefix+'_done')
    foreach ($item in $map) {
        Mark-C4Label $Builder ($Prefix+'_'+$item.name)
        Add-C4Bytes $Builder $item.bytes
        Add-C4Branch $Builder ([byte[]]@(0xE9)) ($Prefix+'_done')
    }
    Mark-C4Label $Builder ($Prefix+'_done')
}

function Add-C4OutputCellAddress {
    param([object]$Builder,[string]$Location)
    switch ($Location) {
        'R8' { Add-C4Bytes $Builder ([byte[]]@(0x4D,0x89,0xC2)) } # r10 = r8
        'R9' { Add-C4Bytes $Builder ([byte[]]@(0x4D,0x89,0xCA)) } # r10 = r9
        'Stack28' { Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8B,0x54,0x24,0x28)) }
        'Stack30' { Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8B,0x54,0x24,0x30)) }
        default { throw "C4 invalid ComOut ABI location '$Location'." }
    }
}

function Add-C4GuidComparison {
    param([object]$Builder,[object]$IidItem,[string]$FailureLabel,[string]$GuidRegister='RDX')
    if ($null -eq $IidItem) { Add-C4Branch $Builder ([byte[]]@(0xE9)) $FailureLabel; return }
    Add-C4Lea $Builder 'R10' $IidItem 'Data'
    if ($GuidRegister -ceq 'R8') {
        Add-C4Bytes $Builder ([byte[]]@(0x49,0x8B,0x00,0x49,0x3B,0x02))
        Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) $FailureLabel
        Add-C4Bytes $Builder ([byte[]]@(0x49,0x8B,0x40,0x08,0x49,0x3B,0x42,0x08))
    } elseif ($GuidRegister -ceq 'RDX') {
        Add-C4Bytes $Builder ([byte[]]@(0x48,0x8B,0x02,0x49,0x3B,0x02))
        Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) $FailureLabel
        Add-C4Bytes $Builder ([byte[]]@(0x48,0x8B,0x42,0x08,0x49,0x3B,0x42,0x08))
    } else { throw 'C4 unsupported IID argument register.' }
    Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) $FailureLabel
}

function Add-C4TargetBehavior {
    param([object]$Builder,[object]$Target)
    switch ([string]$Target.behavior) {
        'AddRef' {
            Add-C4Bytes $Builder ([byte[]]@(0xB8,0x01,0,0,0,0xF0,0x48,0x0F,0xC1,0x41,0x08,0xFF,0xC0))
        }
        'Release' {
            Add-C4Bytes $Builder ([byte[]]@(0x48,0xC7,0xC0,0xFF,0xFF,0xFF,0xFF,0xF0,0x48,0x0F,0xC1,0x41,0x08,0xFF,0xC8))
        }
        'QueryInterface' {
            Add-C4GuidComparison $Builder $Target.iid_item 'qi_nointerface'
            Add-C4HresultSelection $Builder 'qi_hr'
            Add-C4Bytes $Builder ([byte[]]@(0x41,0x89,0xC2,0x85,0xC0))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x88)) 'qi_failed'
            Add-C4Bytes $Builder ([byte[]]@(0x49,0x89,0x08,0xF0,0x48,0xFF,0x41,0x08,0x44,0x89,0xD0))
            Add-C4Branch $Builder ([byte[]]@(0xE9)) 'qi_done'
            Mark-C4Label $Builder 'qi_nointerface'
            Add-C4Bytes $Builder ([byte[]]@(0xB8,0x02,0,0,0x80))
            Add-C4Branch $Builder ([byte[]]@(0xE9)) 'qi_done'
            Mark-C4Label $Builder 'qi_failed'
            Mark-C4Label $Builder 'qi_done'
        }
        { $_ -in @('Create','GetBuffer') } {
            if ($Target.behavior -ceq 'GetBuffer') {
                Add-C4GuidComparison $Builder $Target.iid_item 'create_nointerface' 'R8'
            }
            Add-C4HresultSelection $Builder 'create_hr'
            Add-C4Bytes $Builder ([byte[]]@(0x41,0x89,0xC3,0x85,0xC0))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x88)) 'create_failed'
            Add-C4OutputCellAddress $Builder ([string]$Target.output_location)
            Add-C4Lea $Builder 'RAX' $script:C4ObjectMap[[string]$Target.output_object].object
            Add-C4Bytes $Builder ([byte[]]@(0x49,0x89,0x02,0xF0,0x48,0xFF,0x40,0x08,0x44,0x89,0xD8))
            Add-C4Branch $Builder ([byte[]]@(0xE9)) 'create_done'
            if ($Target.behavior -ceq 'GetBuffer') {
                Mark-C4Label $Builder 'create_nointerface'
                Add-C4Bytes $Builder ([byte[]]@(0xB8,0x02,0,0,0x80))
                Add-C4Branch $Builder ([byte[]]@(0xE9)) 'create_done'
            }
            Mark-C4Label $Builder 'create_failed'
            Mark-C4Label $Builder 'create_done'
        }
        'HResult' {
            Add-C4HresultSelection $Builder 'present_hr'
        }
        'Map' {
            Add-C4HresultSelection $Builder 'map_hr'
            Add-C4Bytes $Builder ([byte[]]@(0x41,0x89,0xC2,0x85,0xC0))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x88)) 'map_done'
            Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8B,0x54,0x24,0x30))
            Add-C4Lea $Builder 'RAX' $script:C4MappedPayload
            Add-C4Bytes $Builder ([byte[]]@(0x49,0x89,0x02,0x41,0xC7,0x42,0x08,0x10,0,0,0,0x41,0xC7,0x42,0x0C,0x10,0,0,0))
            Add-C4Bytes $Builder ([byte[]]@(0x48,0x89,0x51,0x58,0x44,0x89,0x41,0x60,0xC7,0x41,0x68,0x01,0,0,0,0x31,0xC0))
            Mark-C4Label $Builder 'map_done'
        }
        'Unmap' {
            Add-C4Bytes $Builder ([byte[]]@(0x83,0x79,0x68,0x01))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) 'unmap_bad'
            Add-C4Bytes $Builder ([byte[]]@(0x48,0x39,0x51,0x58))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) 'unmap_bad'
            Add-C4Bytes $Builder ([byte[]]@(0x44,0x39,0x41,0x60))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x85)) 'unmap_bad'
            Add-C4Bytes $Builder ([byte[]]@(0xC7,0x41,0x68,0,0,0,0,0x48,0xC7,0x41,0x58,0,0,0,0,0xC7,0x41,0x60,0,0,0))
            Add-C4Branch $Builder ([byte[]]@(0xE9)) 'unmap_done'
            Mark-C4Label $Builder 'unmap_bad'
            Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x43,0x0C,0x02,0,0,0))
            Add-C4Lea $Builder 'R10' $script:C4Trace
            Add-C4Bytes $Builder ([byte[]]@(0x41,0xC7,0x82))
            Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]32))
            Add-C4Bytes $Builder ([BitConverter]::GetBytes([UInt32]4))
            Mark-C4Label $Builder 'unmap_done'
            Add-C4Bytes $Builder ([byte[]]@(0x31,0xC0))
        }
        'Binding' {
            switch ([string]$Target.binding_source) {
                'RDX' { Add-C4Bytes $Builder ([byte[]]@(0x49,0x89,0xD2)) }
                'R9Array' { Add-C4Bytes $Builder ([byte[]]@(0x4D,0x8B,0x11)) }
                'R8Array' { Add-C4Bytes $Builder ([byte[]]@(0x4D,0x8B,0x10)) }
                default { throw "C4 unknown pipeline binding source '$($Target.binding_source)'." }
            }
            Add-C4Bytes $Builder ([byte[]]@(0x4C,0x89,0x51,[byte]$Target.binding_offset,0x4D,0x85,0xD2))
            Add-C4Branch $Builder ([byte[]]@(0x0F,0x84)) 'binding_done'
            Add-C4Bytes $Builder ([byte[]]@(0xF0,0x49,0xFF,0x42,0x08,0x31,0xC0))
            Mark-C4Label $Builder 'binding_done'
        }
        'ClearState' {
            foreach ($offset in @(32,40,48,56,64,72,80)) {
                $skip='clear_skip_'+$offset
                Add-C4Bytes $Builder ([byte[]]@(0x4C,0x8B,0x51,[byte]$offset,0x4D,0x85,0xD2))
                Add-C4Branch $Builder ([byte[]]@(0x0F,0x84)) $skip
                Add-C4Bytes $Builder ([byte[]]@(0xF0,0x49,0xFF,0x4A,0x08,0x48,0xC7,0x41,[byte]$offset,0,0,0,0))
                Mark-C4Label $Builder $skip
            }
            Add-C4Bytes $Builder ([byte[]]@(0x31,0xC0))
        }
        default { Add-C4Bytes $Builder ([byte[]]@(0x31,0xC0)) }
    }
}

function New-C4TargetCode {
    param([object]$Target)
    $builder=New-C4Builder
    Add-C4TargetTracePrefix $builder $Target
    Add-C4TargetBehavior $builder $Target
    # Normal return path writes RAX to the trace record and returns. RCX remains
    # the expected COM object throughout every supported leaf behaviour.
    Add-C4Bytes $builder ([byte[]]@(0x48,0x89,0x41,0x78,0x4C,0x8B,0x59,0x70,0x49,0x89,0x43,0x40,0xC3))
    Mark-C4Label $builder 'invalid_this'
    Add-C4Bytes $builder ([byte[]]@(0xB8,0x05,0,0,0x80))
    Add-C4Lea $builder 'R10' $script:C4ObjectMap[[string]$Target.object_name].object
    Add-C4Bytes $builder ([byte[]]@(0x4D,0x8B,0x5A,0x70,0x49,0x89,0x43,0x40,0xC3))
    Mark-C4Label $builder 'overflow'
    Add-C4Lea $builder 'R10' $script:C4Trace
    Add-C4Bytes $builder ([byte[]]@(0x41,0xC7,0x82))
    Add-C4Bytes $builder ([BitConverter]::GetBytes([UInt32]32))
    Add-C4Bytes $builder ([BitConverter]::GetBytes([UInt32]2))
    Add-C4Bytes $builder ([byte[]]@(0xB8,0x05,0,0,0x80,0xC3))
    return (Complete-C4Builder $builder)
}

function Emit-SharnouC4ComProbeTargets {
    if (-not $script:C4Enabled) { return }
    foreach ($target in $script:C4Targets) {
        $built=New-C4TargetCode -Target $target
        $start=[int]$script:Code.Count
        Mark-CodeLabel -Label ([string]$target.label)
        foreach ($fixup in $built.fixups) {
            $script:CodeFixups.Add([pscustomobject]@{
                Kind=[string]$fixup.kind;DispOffset=($start+[int]$fixup.disp);Target=$fixup.target
            })
        }
        Emit-Bytes -Bytes ([byte[]]$built.bytes)
        $target.start_offset=$start
        $target.end_offset=[int]$script:Code.Count
        $script:C4LeafRanges.Add($target)
        $script:LeafCodeRanges.Add([pscustomobject]@{
            symbol=[string]$target.label;kind='c4_runtime_com_target'
            code_start_offset=$start;code_end_offset=[int]$script:Code.Count
            required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber','exact_this_validation','bounded_trace_write')
        })
    }
}

function Write-SharnouC4ComProbeSidecar {
    param([string]$OutputPath,[string]$SourceCommit,[string]$C2SidecarPath,[UInt32]$IdataRva,[int]$WorkerOffset,[byte[]]$CodeBytes)
    if (-not $script:C4Enabled) { return }
    $targetRows=[Collections.Generic.List[object]]::new()
    foreach ($target in $script:C4LeafRanges) {
        $bytes=$script:Code.GetRange([int]$target.start_offset,[int]($target.end_offset-$target.start_offset)).ToArray()
        $hash=[Security.Cryptography.SHA256]::Create()
        try { $digest=([BitConverter]::ToString($hash.ComputeHash($bytes))).Replace('-','').ToLowerInvariant() }
        finally { $hash.Dispose() }
        $target.sha256=$digest
        $targetRows.Add([pscustomobject][ordered]@{
            object_name=$target.object_name;interface=$target.interface;interface_id=$target.interface_id
            slot=$target.slot;contract_id=$target.contract_id;label=$target.label
            argument_count=$target.argument_count;behavior=$target.behavior
            iid_key=$(if ($null -ne $target.iid_item) { [string]$target.iid_item.Value } else { $null })
            iid_data_offset=$(if ($null -ne $target.iid_item) { [int]$target.iid_item.Offset } else { $null })
            start_offset=$target.start_offset;end_offset=$target.end_offset;sha256=$digest
        })
    }
    $vtableRows=[Collections.Generic.List[object]]::new()
    foreach ($obj in $script:C4Objects) {
        $entries=@($script:C4VtableStores | Where-Object { $_.object_name -ceq $obj.name } | Sort-Object slot | ForEach-Object {
            [pscustomobject][ordered]@{
                object_name=$_.object_name;slot=$_.slot;target_label=$_.target_label
                target_text_offset=[int]$script:CodeLabels[[string]$_.target_label]
                lea_instruction_offset=$_.lea_instruction_offset;store_instruction_offset=$_.store_instruction_offset
            }
        })
        $vtableRows.Add([pscustomobject][ordered]@{
            object_name=$obj.name;interface=$obj.interface;interface_id=$obj.interface_id
            local_offset=$obj.vtable.local_offset;slot_count=111;entries=$entries
        })
    }
    $objectRows=@($script:C4Objects | ForEach-Object {
        [pscustomobject][ordered]@{
            name=$_.name;interface=$_.interface;interface_id=$_.interface_id
            object_local_offset=$_.object.local_offset;vtable_local_offset=$_.vtable.local_offset
            refcount_offset=8;trace_cursor_pointer_offset=16;hresult_mode_offset=24
            pipeline_binding_offsets=@(32,40,48,56,64,72,80)
            map_resource_offset=88;map_subresource_offset=96;map_active_offset=104
            current_trace_record_offset=112;last_return_value_offset=120
        }
    })
    $sourceHash=(Get-FileHash -LiteralPath $script:SourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $imageHash=(Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $c2Hash=(Get-FileHash -LiteralPath $C2SidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $textHash=[Security.Cryptography.SHA256]::Create()
    try { $textDigest=([BitConverter]::ToString($textHash.ComputeHash($CodeBytes))).Replace('-','').ToLowerInvariant() }
    finally { $textHash.Dispose() }
    $sidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-com-runtime-probe.v1'
        qualification='C4_SHARNOU_GENERATED_DETERMINISTIC_COM_RUNTIME_PROBE'
        source_commit=$SourceCommit.ToLowerInvariant();source_sha256=$sourceHash
        c2_sidecar_sha256=$c2Hash;output_image_sha256=$imageHash
        machine='AMD64';optional_header_magic='PE32+';output_kind='Executable'
        text_rva=[UInt32]0x1000;text_size_bytes=$CodeBytes.Length;text_sha256=$textDigest
        idata_rva=$IdataRva;idata_region_offset=$script:C4RegionIdataOffset
        data_region_size=$script:C4RegionSize;data_region_sha256=(Get-C4Sha256 -Bytes $script:C4RegionBytes)
        trace_schema='sharnou.compiler.tri-0-2c-c4-runtime-trace.v1'
        trace_magic='5348433454524331';trace_local_offset=$script:C4Trace.local_offset
        trace_header_size=$script:C4TraceHeaderSize;trace_record_size=$script:C4TraceRecordSize
        trace_max_records=$script:C4TraceMaximumRecords
        trace_path=$script:C4TracePath
        worker_offset=$WorkerOffset
        runtime_targets_frameless=$true
        runtime_vtable_pointers_materialized_with_rip_relative_lea=$true
        no_unrelocated_static_code_pointers=$true
        no_handwritten_native_helper=$true;no_external_linker=$true
        objects=$objectRows;vtables=$vtableRows;targets=$targetRows.ToArray()
        output_cells=@($script:C4OutputCells | ForEach-Object {
            [pscustomobject][ordered]@{
                name=$_.name;local_offset=$_.slice.local_offset
                expected_object=$_.expected_object;failure_case=$_.failure_case
            }
        })
        array_initializers=@($script:C4ArrayInitializers | ForEach-Object {
            [pscustomobject][ordered]@{
                local_offset=$_.slice.local_offset;object_name=$_.object_name
                object_local_offset=$script:C4ObjectMap[$_.object_name].object.local_offset
            }
        })
        invalid_iid_local_offset=$script:C4InvalidIid.local_offset
        runtime_probe_executed=$false
    }
    [IO.File]::WriteAllText($OutputPath+'.tri02c-com-runtime-probe.json',($sidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
}

function Get-C4Sha256 {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Generate-SharnouC4ComProbePe {
    [CmdletBinding()]
    param([string]$RepositoryRoot,[string]$SourcePath,[string]$OutputPath,[string]$TracePath,[string]$ExpectedHeadSha)
    $compiler=Join-Path ([IO.Path]::GetFullPath($RepositoryRoot)) 'Stage0/SharnouCompiler.ps1'
    if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'C4 compiler entrypoint is missing.' }
    if ($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$') { throw 'C4 requires the exact full source commit SHA.' }
    $pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
    $env:SHARNOU_EXACT_HEAD_SHA=$ExpectedHeadSha.ToLowerInvariant()
    $env:EXPECTED_SOURCE_SHA=(Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
    & $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler -Source $SourcePath -Output $OutputPath -EnableTri02cComVtableLowering -EnableTri02cComRuntimeProbe -C4TracePath $TracePath
    if ($LASTEXITCODE -ne 0) { throw "C4 compiler failed with exit code $LASTEXITCODE." }
    return [pscustomobject]@{
        pe=$OutputPath;trace=$TracePath
        c2_sidecar=($OutputPath+'.tri02c-com-callsites.json')
        c4_sidecar=($OutputPath+'.tri02c-com-runtime-probe.json')
    }
}
