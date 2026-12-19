#requires -Version 7.0
<#
.SYNOPSIS
    Policy-locked TRI-0.2C C4 intrinsic registry and Win64 lowering producer.

.DESCRIPTION
    This file is dot-sourced by Stage0/SharnouCompiler.ps1 after the C4 Part-2
    code-unit producer is loaded. It deliberately does not modify the frozen
    sixteen-entry D3D11 structure registry. The two C4 structures are exposed
    as a separate, validated overlay.

    Lowering emits only compiler-owned code bytes and typed linker fixups:
      WritableData  -> .data symbol + addend
      ReadOnlyData  -> .rdata symbol + addend
      CodeAddress   -> .text symbol address (RIP-relative LEA)
      C4Call        -> .text runtime-function call (E8 rel32)

    The compiler linker/PE consumers must implement the latter three C4-specific
    fixup routes before -EnableTri02cC4RuntimeProbe can produce an executable.
    Qualification remains DEFER_NOT_ACCEPTED until final PE and Windows runtime
    evidence are inspected.
#>

function Get-SharnouC4Property {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [switch]$Required
    )
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        if ($Required) { throw "C4 contract object is missing required property '$Name'." }
        return $null
    }
    return $property.Value
}

function Get-SharnouC4Sha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([Convert]::ToHexString($sha.ComputeHash($Bytes))).ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Assert-SharnouC4Equal {
    param([object]$Actual,[object]$Expected,[string]$Context)
    if ($Actual -is [string] -or $Expected -is [string]) {
        if ([string]$Actual -cne [string]$Expected) {
            throw "$Context mismatch: expected='$Expected' actual='$Actual'."
        }
    }
    elseif ($Actual -ne $Expected) {
        throw "$Context mismatch: expected='$Expected' actual='$Actual'."
    }
}

function Get-SharnouC4StructOverlay {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Policy)

    if ([string]$Policy.schema -cne 'sharnou.native.tri02c-com-runtime-probe-policy.v1') {
        throw 'C4 structure overlay rejected a non-C4 policy schema.'
    }
    $expected = [ordered]@{
        C4_TRACE_HEADER_V1 = [pscustomobject]@{
            size=16; alignment=8
            fields=@(
                [pscustomobject]@{name='magic';offset=0;size=8;type='uint64'},
                [pscustomobject]@{name='capacity';offset=8;size=4;type='uint32'},
                [pscustomobject]@{name='cursor';offset=12;size=4;type='atomic_uint32'}
            )
        }
        C4_DIAG_COUNTERS_V1 = [pscustomobject]@{
            size=12; alignment=4
            fields=@(
                [pscustomobject]@{name='dropped_record_counter';offset=0;size=4;type='atomic_uint32'},
                [pscustomobject]@{name='corrupt_refcount_errors';offset=4;size=4;type='atomic_uint32'},
                [pscustomobject]@{name='refcount_saturation_errors';offset=8;size=4;type='atomic_uint32'}
            )
        }
    }
    $nativeTypes = @($Policy.nativeTypes)
    if ($nativeTypes.Count -ne 2) { throw "C4 native type overlay must contain exactly two structures; found $($nativeTypes.Count)." }

    $layouts = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($type in $nativeTypes) {
        $name = [string]$type.name
        if (-not $expected.Contains($name)) { throw "Unknown C4 native structure '$name'." }
        if ($layouts.ContainsKey($name)) { throw "Duplicate C4 native structure '$name'." }
        $want = $expected[$name]
        Assert-SharnouC4Equal $type.sizeBytes $want.size "$name size"
        Assert-SharnouC4Equal $type.alignmentBytes $want.alignment "$name alignment"
        $fields = @($type.fields)
        if ($fields.Count -ne $want.fields.Count) { throw "$name field count mismatch." }
        for ($i=0; $i -lt $fields.Count; $i++) {
            $actual = $fields[$i]; $required = $want.fields[$i]
            Assert-SharnouC4Equal $actual.name $required.name "$name field[$i] name"
            Assert-SharnouC4Equal $actual.offsetBytes $required.offset "$name.$($required.name) offset"
            Assert-SharnouC4Equal $actual.sizeBytes $required.size "$name.$($required.name) size"
            Assert-SharnouC4Equal $actual.type $required.type "$name.$($required.name) type"
        }
        $layouts.Add($name,[pscustomobject][ordered]@{
            Schema='sharnou.compiler.native-struct-layout-descriptor.v1'
            Name=$name
            Kind='struct'
            SizeBytes=[int]$type.sizeBytes
            AlignmentBytes=[int]$type.alignmentBytes
            PointerOnlyAbi=$true
            ByValueAllowed=$false
            Fields=@($type.fields)
            Layout=$type
            Origin='C4_POLICY_OVERLAY'
        })
    }
    foreach ($name in $expected.Keys) {
        if (-not $layouts.ContainsKey($name)) { throw "C4 native structure '$name' is missing from the policy overlay." }
    }
    return [pscustomobject][ordered]@{
        Schema='sharnou.compiler.c4-native-struct-overlay.v1'
        ContractVersion=1
        LayoutCount=$layouts.Count
        Layouts=$layouts
        MutatesFrozenWin64D3D11Registry=$false
        Disposition='DEFER_NOT_ACCEPTED'
    }
}

function Resolve-SharnouC4StructRefLayout {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$BaseRegistry,
        [Parameter(Mandatory)][object]$C4Overlay,
        [Parameter(Mandatory)][string]$Name
    )
    if ($null -ne $BaseRegistry -and $null -ne $BaseRegistry.Layouts -and
        $BaseRegistry.Layouts.ContainsKey($Name)) {
        return $BaseRegistry.Layouts[$Name]
    }
    if ($null -ne $C4Overlay -and $null -ne $C4Overlay.Layouts -and
        $C4Overlay.Layouts.ContainsKey($Name)) {
        return $C4Overlay.Layouts[$Name]
    }
    throw "NativeStructRef target '$Name' is not registered in either the frozen D3D11 registry or the C4 overlay."
}

function Get-SharnouC4RdataFixtureBundle {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Frame)

    if ([string]$Frame.schema -cne 'sharnou.native.tri02c-com-runtime-probe-frame.v4_1') {
        throw 'C4 fixture bundle rejected a non-v4.1 frame manifest.'
    }
    $bundle = $Frame.rdataFixtureBundle
    Assert-SharnouC4Equal $bundle.section '.rdata' 'C4 fixture section'
    Assert-SharnouC4Equal $bundle.totalSizeBytes 48 'C4 fixture bundle size'
    Assert-SharnouC4Equal $bundle.alignmentBytes 16 'C4 fixture bundle alignment'
    $bytes = [byte[]]::new(48)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($descriptor in @($bundle.descriptors)) {
        $name = [string]$descriptor.id
        if (-not $seen.Add($name)) { throw "Duplicate C4 fixture descriptor '$name'." }
        if ($descriptor.payloadBytesAvailable -ne $true -or $null -eq $descriptor.payloadBytes) {
            throw "C4 fixture '$name' is not byte-bound in the frame manifest."
        }
        $payload = [byte[]]@($descriptor.payloadBytes | ForEach-Object { [byte]$_ })
        if ($payload.Length -ne [int]$descriptor.sizeBytes) { throw "C4 fixture '$name' payload size mismatch." }
        if ((Get-SharnouC4Sha256 -Bytes $payload) -cne ([string]$descriptor.payloadSha256).ToLowerInvariant()) {
            throw "C4 fixture '$name' payload SHA-256 mismatch."
        }
        $offset = [int]$descriptor.offsetBytes
        if ($offset -lt 0 -or ($offset + $payload.Length) -gt $bytes.Length) {
            throw "C4 fixture '$name' escapes the 48-byte bundle."
        }
        if (($offset % [int]$descriptor.alignmentBytes) -ne 0) {
            throw "C4 fixture '$name' violates its declared alignment."
        }
        [Array]::Copy($payload,0,$bytes,$offset,$payload.Length)
    }
    if ($seen.Count -ne 3) { throw 'C4 fixture bundle must contain exactly the three policy fixtures.' }

    $padding = $bundle.padding
    if ([int]$padding.offsetBytes -ne 24 -or [int]$padding.sizeBytes -ne 8 -or [int]$padding.requiredValue -ne 0) {
        throw 'C4 fixture bundle zero-padding contract changed.'
    }
    $paddingBytes = [byte[]]::new(8)
    if ((Get-SharnouC4Sha256 -Bytes $paddingBytes) -cne ([string]$padding.sha256).ToLowerInvariant()) {
        throw 'C4 fixture bundle zero-padding digest mismatch.'
    }
    [Array]::Copy($paddingBytes,0,$bytes,24,8)

    $bundleHash = Get-SharnouC4Sha256 -Bytes $bytes
    if ($bundleHash -cne ([string]$bundle.canonicalBundleSha256).ToLowerInvariant()) {
        throw "C4 canonical fixture bundle SHA-256 mismatch: $bundleHash."
    }
    $baseOffset = 16 # .rdata[0..7] entry anchor + .rdata[8..15] mandatory zero pad
    $symbols = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($descriptor in @($bundle.descriptors)) {
        $symbols.Add([string]$descriptor.symbol,[pscustomobject]@{
            Symbol=[string]$descriptor.symbol
            Offset=[int]($baseOffset + [int]$descriptor.offsetBytes)
            BundleOffset=[int]$descriptor.offsetBytes
            SizeBytes=[int]$descriptor.sizeBytes
            Sha256=[string]$descriptor.payloadSha256
        })
    }
    Assert-SharnouC4Equal $symbols['__c4i004_dxbc_fixture'].Offset 16 'DXBC-labelled opaque sentinel .rdata offset'
    Assert-SharnouC4Equal $symbols['__c4i004_constants_fixture'].Offset 32 'constants fixture .rdata offset'
    Assert-SharnouC4Equal $symbols['__c4i004_rgba_fixture'].Offset 48 'RGBA fixture .rdata offset'
    return [pscustomobject][ordered]@{
        Schema='sharnou.compiler.c4-rdata-fixture-bundle.v1'
        Section='.rdata'
        SectionOffsetBytes=$baseOffset
        LengthBytes=$bytes.Length
        Bytes=$bytes
        Symbols=$symbols
        Sha256=$bundleHash
        SentinelIsValidDxbc=$false
        RealDirect3DExecutionAllowed=$false
    }
}

function Get-SharnouC4WritableDataLayout {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Policy,[Parameter(Mandatory)][object]$Frame)

    $frameStore = $Policy.frameStorage
    $state = $frameStore.initializationState
    Assert-SharnouC4Equal $frameStore.symbol '__c4_probe_frame' 'C4 writable frame symbol'
    Assert-SharnouC4Equal $frameStore.section '.data' 'C4 writable frame section'
    Assert-SharnouC4Equal $frameStore.sizeBytes 27040 'C4 writable frame size'
    Assert-SharnouC4Equal $frameStore.alignmentBytes 16 'C4 writable frame alignment'
    Assert-SharnouC4Equal $state.symbol '__c4_probe_init_state' 'C4 init-state symbol'
    Assert-SharnouC4Equal $state.section '.data' 'C4 init-state section'
    Assert-SharnouC4Equal $state.sizeBytes 4 'C4 init-state size'
    Assert-SharnouC4Equal $Frame.frame.totalSizeBytes 27040 'C4 frame-manifest size'
    Assert-SharnouC4Equal $Frame.frame.alignmentBytes 16 'C4 frame-manifest alignment'
    $regions = @($Frame.frame.regions)
    $required = @{
        object_headers=0; vtable_storage=1792; trace_header=4032; trace_ring=4048
        mapped_subresource_cell=26576; io_scratch=26592; guid_table=26624; pipeline_table=26880
        dropped_record_counter=26936; corrupt_refcount_errors=26940; refcount_saturation_errors=26944
    }
    foreach ($name in $required.Keys) {
        $region = @($regions | Where-Object { [string]$_.name -ceq $name })
        if ($region.Count -ne 1) { throw "C4 frame region '$name' must occur exactly once." }
        Assert-SharnouC4Equal $region[0].offsetBytes $required[$name] "C4 frame region '$name' offset"
    }
    if ([int]$Frame.frame.zeroTailInvariant.startOffsetBytes -ne 26980 -or
        [int]$Frame.frame.zeroTailInvariant.endOffsetBytesExclusive -ne 27040 -or
        [int]$Frame.frame.zeroTailInvariant.sizeBytes -ne 60) {
        throw 'C4 frame zero-tail invariant changed.'
    }
    return [pscustomobject][ordered]@{
        Section='.data'
        FrameSymbol='__c4_probe_frame'
        FrameOffsetBytes=0
        FrameSizeBytes=27040
        FrameAlignmentBytes=16
        InitializationStateSymbol='__c4_probe_init_state'
        InitializationStateOffsetBytes=27040
        InitializationStateSizeBytes=4
        VirtualSizeBytes=27044
        SectionAlignmentBytes=16
        Characteristics=0xC0000040
    }
}

function New-SharnouC4WritableDataImage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Layout)
    if ($Layout.Section -cne '.data' -or [int]$Layout.FrameSizeBytes -ne 27040 -or
        [int]$Layout.InitializationStateOffsetBytes -ne 27040 -or [int]$Layout.VirtualSizeBytes -ne 27044) {
        throw 'C4 writable-data image rejected an incompatible section layout.'
    }
    # CLR-created arrays are zero-filled. State remains zero until C4I001 wins its CAS.
    return [byte[]]::new([int]$Layout.VirtualSizeBytes)
}

function Register-SharnouC4RdataFixtureBundle {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Registry)

    if ($null -eq $script:DataItems -or $null -eq $script:DataMap -or
        $null -eq $script:DataLength -or $script:DataItems.Count -ne 0 -or
        [int]$script:DataLength -ne 8) {
        throw 'C4 .rdata fixtures must be registered immediately after the 8-byte entry anchor and before ordinary static literals.'
    }
    $bundle = $Registry.RdataFixtureBundle
    if ($bundle.LengthBytes -ne 48 -or $bundle.SectionOffsetBytes -ne 16) {
        throw 'C4 .rdata fixture bundle has an unexpected section-relative placement.'
    }
    $item = [pscustomobject]@{
        Value='__c4i004_fixture_bundle'
        Offset=16
        Bytes=[byte[]]$bundle.Bytes
    }
    $script:DataItems.Add($item)
    $script:DataMap.Add('__c4i004_fixture_bundle',$item)
    $script:DataLength = 64
    $script:C4RdataFixtureBundle = $bundle
    return $item
}

function New-SharnouC4IntrinsicRegistry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Policy,
        [Parameter(Mandatory)][object]$Frame,
        [Parameter(Mandatory)][object]$Contracts,
        [Parameter(Mandatory)][object]$CodeUnit
    )
    if ([string]$Policy.schema -cne 'sharnou.native.tri02c-com-runtime-probe-policy.v1' -or
        [string]$Frame.schema -cne 'sharnou.native.tri02c-com-runtime-probe-frame.v4_1' -or
        [string]$Contracts.schema -cne 'sharnou.native.win64-d3d11-com-contracts.v1' -or
        [string]$CodeUnit.schema -cne 'sharnou.native.tri02c-com-runtime-probe-code-unit.v1') {
        throw 'C4 intrinsic registry schema binding mismatch.'
    }
    Assert-SharnouC4Equal $Policy.qualificationDisposition 'DEFER_NOT_ACCEPTED' 'C4 policy disposition'
    Assert-SharnouC4Equal $Frame.qualificationDisposition 'DEFER_NOT_ACCEPTED' 'C4 frame disposition'
    Assert-SharnouC4Equal $Policy.enableSwitch '-EnableTri02cC4RuntimeProbe' 'C4 enable switch'
    Assert-SharnouC4Equal $CodeUnit.qualificationDisposition 'DEFER_NOT_ACCEPTED' 'C4 code-unit disposition'
    if ([int]$CodeUnit.bodyCount -ne 136 -or @($CodeUnit.bodies).Count -ne 136) {
        throw 'C4 intrinsic registry requires the validated 136-body producer result.'
    }
    Assert-SharnouC4Equal $CodeUnit.dispatcher.prologueHex '55 48 89 E5 48 81 EC 80 00 00 00' 'C4 dispatcher prologue'
    Assert-SharnouC4Equal $CodeUnit.dispatcher.unwindInfoHex '01 0B 03 05 0B F2 04 03 01 50 00 00' 'C4 dispatcher UNWIND_INFO'
    Assert-SharnouC4Equal $CodeUnit.dispatcher.epilogueHex '48 81 C4 80 00 00 00 5D C3' 'C4 dispatcher epilogue'

    $intrinsics = @($Policy.intrinsics)
    if ($intrinsics.Count -ne 6) { throw "C4 intrinsic policy must define six contracts; found $($intrinsics.Count)." }
    $expected = @(
        [pscustomobject]@{id='C4I001';name='c4_probe_init_frame';args=0;ret='void'},
        [pscustomobject]@{id='C4I002';name='c4_probe_view';args=0;ret='ComRef<T>'},
        [pscustomobject]@{id='C4I003';name='c4_probe_set_hresult_mode';args=2;ret='void'},
        [pscustomobject]@{id='C4I004';name='c4_probe_fixture_ptr';args=1;ret='NativeBufferDataRef<U8>'},
        [pscustomobject]@{id='C4I005';name='c4_probe_trace_header';args=0;ret='NativeStructRef<C4_TRACE_HEADER_V1>'},
        [pscustomobject]@{id='C4I006';name='c4_probe_diag_counters';args=0;ret='NativeStructRef<C4_DIAG_COUNTERS_V1>'}
    )
    $byId = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($intrinsic in $intrinsics) {
        if ($byId.ContainsKey([string]$intrinsic.id)) { throw "Duplicate C4 intrinsic ID '$($intrinsic.id)'." }
        $byId.Add([string]$intrinsic.id,$intrinsic)
    }
    foreach ($want in $expected) {
        if (-not $byId.ContainsKey($want.id)) { throw "C4 intrinsic '$($want.id)' is missing." }
        $actual = $byId[$want.id]
        Assert-SharnouC4Equal $actual.name $want.name "$($want.id) intrinsic name"
        Assert-SharnouC4Equal @($actual.args).Count $want.args "$($want.id) argument count"
        Assert-SharnouC4Equal $actual.returnType $want.ret "$($want.id) return type"
    }
    Assert-SharnouC4Equal $byId['C4I001'].initializerArgumentCount 9 'C4I001 initializer ABI argument count'
    Assert-SharnouC4Equal $byId['C4I004'].argumentMustBeCompileTimeConstant $true 'C4I004 constant-argument contract'
    if ((@($Contracts.interfaces)).Count -ne 16) { throw 'C4 intrinsic registry requires the sixteen-interface COM contract.' }

    $contractByName = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($interface in $Contracts.interfaces) {
        if ($contractByName.ContainsKey([string]$interface.name)) { throw "Duplicate COM interface '$($interface.name)'." }
        $contractByName.Add([string]$interface.name,$interface)
    }
    $interfaceVtables = @($CodeUnit.interfaceVtables)
    if ($interfaceVtables.Count -ne 16) { throw 'C4 code unit must expose exactly sixteen interface vtables.' }
    $interfaceByName = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $bodySymbols = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($body in @($CodeUnit.bodies)) {
        if (-not $bodySymbols.Add([string]$body.symbol)) { throw "Duplicate C4 runtime body symbol '$($body.symbol)'." }
    }
    $cellIndexes = [Collections.Generic.HashSet[int]]::new()
    $cellCount = 0
    foreach ($vtable in $interfaceVtables) {
        $name = [string]$vtable.name
        if (-not $contractByName.ContainsKey($name) -or $interfaceByName.ContainsKey($name)) {
            throw "C4 code-unit interface '$name' is unknown or duplicated."
        }
        $viewId = [int]$vtable.interfaceViewId
        if ($viewId -lt 1 -or $viewId -gt 16) { throw "Invalid C4 interface view ID for '$name'." }
        $contractInterface = $contractByName[$name]
        if ([int]$contractInterface.totalSlotCount -ne [int]$vtable.totalSlotCount) {
            throw "C4 vtable slot count differs from the COM contract for '$name'."
        }
        foreach ($cell in @($vtable.cells)) {
            $expectedOffset = 1792 + ([int]$cell.cellIndex * 8)
            Assert-SharnouC4Equal $cell.frameOffsetBytes $expectedOffset "$name vtable cell $($cell.slot) frame offset"
            if ([string]::IsNullOrWhiteSpace([string]$cell.targetSymbol) -or -not $bodySymbols.Contains([string]$cell.targetSymbol)) {
                throw "C4 vtable cell $name/$($cell.slot) does not target one of the 136 emitted runtime bodies."
            }
            if ([int]$cell.cellIndex -lt 0 -or [int]$cell.cellIndex -ge 280 -or -not $cellIndexes.Add([int]$cell.cellIndex)) {
                throw 'C4 vtable cell index is out of range or duplicated.'
            }
            $cellCount++
        }
        $interfaceByName.Add($name,$vtable)
    }
    Assert-SharnouC4Equal $cellCount 280 'C4 total vtable cell count'
    if ($cellIndexes.Count -ne 280) { throw 'C4 vtable cell indexes are not a complete 0..279 permutation.' }
    $fixturePolicy = $byId['C4I004'].fixtureOffsetsFromRdataSectionBase
    Assert-SharnouC4Equal $fixturePolicy.'0' 16 'C4I004 fixture 0 .rdata offset'
    Assert-SharnouC4Equal $fixturePolicy.'1' 32 'C4I004 fixture 1 .rdata offset'
    Assert-SharnouC4Equal $fixturePolicy.'2' 48 'C4I004 fixture 2 .rdata offset'
    for ($view=1; $view -le 16; $view++) {
        $entry = @($interfaceVtables | Where-Object { [int]$_.interfaceViewId -eq $view })
        if ($entry.Count -ne 1) { throw "C4 view ID $view does not map to exactly one interface." }
    }

    $overlay = Get-SharnouC4StructOverlay -Policy $Policy
    $fixtures = Get-SharnouC4RdataFixtureBundle -Frame $Frame
    $dataLayout = Get-SharnouC4WritableDataLayout -Policy $Policy -Frame $Frame
    return [pscustomobject][ordered]@{
        Schema='sharnou.compiler.c4-intrinsic-registry.v1'
        Policy=$Policy
        Frame=$Frame
        Contracts=$Contracts
        CodeUnit=$CodeUnit
        Intrinsics=$byId
        InterfaceByName=$interfaceByName
        StructOverlay=$overlay
        RdataFixtureBundle=$fixtures
        WritableDataLayout=$dataLayout
        Disposition='DEFER_NOT_ACCEPTED'
        RuntimeExecuted=$false
    }
}

function Add-SharnouC4Fixup {
    param(
        [Parameter(Mandatory)][ValidateSet('WritableData','ReadOnlyData','CodeAddress','C4Call','Code')][string]$Kind,
        [Parameter(Mandatory)][object]$Target,
        [switch]$Branch,
        [string]$EdgeKind=''
    )
    if ($null -eq $script:CodeFixups -or $null -eq $script:ActiveContext) {
        throw 'C4 lowering requires the compiler code-fixup list and an active owning function.'
    }
    $dispOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0,0,0,0))
    $record = [pscustomobject]@{
        Kind=$Kind
        OwnerFunctionId=[string]$script:ActiveContext.FunctionId
        DispOffset=$dispOffset
        Target=$Target
    }
    if ($Kind -ceq 'C4Call') {
        $record | Add-Member -NotePropertyName SourceOffset -NotePropertyValue ([int]($dispOffset - 1))
        $record | Add-Member -NotePropertyName EdgeKind -NotePropertyValue 'c4_intrinsic_runtime_call'
    }
    if ($Branch) {
        $record | Add-Member -NotePropertyName SourceOffset -NotePropertyValue ([int]($dispOffset - 2))
        $record | Add-Member -NotePropertyName EdgeKind -NotePropertyValue $(if ($EdgeKind) {$EdgeKind} else {'conditional'})
    }
    [void]$script:CodeFixups.Add($record)
}

function Add-SharnouC4RipLea {
    param(
        [Parameter(Mandatory)][byte[]]$Opcode,
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Symbol,
        [int]$Addend=0
    )
    foreach ($b in $Opcode) { [void]$script:Code.Add([byte]$b) }
    $target = [pscustomobject]@{Symbol=$Symbol;Offset=$Addend}
    Add-SharnouC4Fixup -Kind $Kind -Target $target
}

function Add-SharnouC4Branch {
    param([Parameter(Mandatory)][string]$Target,[ValidateSet('Jmp','Je','Jne')][string]$Kind)
    $source = [int]$script:Code.Count
    switch ($Kind) {
        'Jmp' { $script:Code.Add([byte]0xE9) }
        'Je'  { $script:Code.AddRange([byte[]]@(0x0F,0x84)) }
        'Jne' { $script:Code.AddRange([byte[]]@(0x0F,0x85)) }
    }
    $dispOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0,0,0,0))
    [void]$script:CodeFixups.Add([pscustomobject]@{
        Kind='Code';OwnerFunctionId=[string]$script:ActiveContext.FunctionId
        SourceOffset=$source;DispOffset=$dispOffset;Target=$Target
        EdgeKind=if ($Kind -eq 'Jmp') {'unconditional'} else {'conditional'}
    })
}

function Add-SharnouC4CodeAddress {
    param([Parameter(Mandatory)][string]$Symbol)
    # LEA R11,[RIP+disp32] -- no absolute VA and no DIR64 relocation.
    $script:Code.AddRange([byte[]]@(0x4C,0x8D,0x1D))
    Add-SharnouC4Fixup -Kind CodeAddress -Target $Symbol
}

function Add-SharnouC4DataImmediate64 {
    param([Parameter(Mandatory)][int]$Offset,[Parameter(Mandatory)][UInt64]$Value)
    $script:Code.AddRange([byte[]]@(0x48,0xB8))
    $script:Code.AddRange([BitConverter]::GetBytes($Value))
    $script:Code.AddRange([byte[]]@(0x49,0x89,0x82))
    Emit-I32 -Value $Offset
}

function Add-SharnouC4DataImmediate32 {
    param([Parameter(Mandatory)][int]$Offset,[Parameter(Mandatory)][UInt32]$Value)
    $script:Code.AddRange([byte[]]@(0x41,0xC7,0x82))
    Emit-I32 -Value $Offset
    Emit-I32 -Value ([long]$Value)
}

function Add-SharnouC4InitializerCall {
    param([Parameter(Mandatory)][int]$ViewId,[Parameter(Mandatory)][object]$Vtable)
    # The active function's ordinary prologue keeps RSP 16-byte aligned. 0x50
    # bytes provide exactly 0x20 shadow + five qword stack arguments.
    $script:Code.AddRange([byte[]]@(0x48,0x81,0xEC,0x50,0x00,0x00,0x00))
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x0D)) 'WritableData' '__c4_probe_frame' (($ViewId - 1) * 112)
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x15)) 'WritableData' '__c4_probe_frame' ([int]$Vtable.vtableFrameOffsetBytes)
    $script:Code.AddRange([byte[]]@(0x41,0xB8))
    $script:Code.AddRange([BitConverter]::GetBytes([UInt32]$ViewId))
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x0D)) 'WritableData' '__c4_probe_frame' 4048
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 4032
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x44,0x24,0x20))
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 26624
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x44,0x24,0x28))
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 0
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x44,0x24,0x30))
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 26592
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x44,0x24,0x38))
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 26880
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x44,0x24,0x40))
    $script:Code.Add([byte]0xE8)
    Add-SharnouC4Fixup -Kind C4Call -Target 'SharnouC4_InitProbeInterface'
    $script:Code.AddRange([byte[]]@(0x48,0x81,0xC4,0x50,0x00,0x00,0x00))
}

function Emit-SharnouC4InitFrame {
    param([Parameter(Mandatory)][object]$Registry)

    if (@($script:ActiveContext.SavedNonvolatileRegisters | Where-Object { [string]$_ -ceq 'RDI' }).Count -ne 1) {
        throw 'C4I001 clobbers RDI for REP STOSQ; the owning function prologue must save RDI so Windows unwind can restore it on every exceptional edge.'
    }
    $prefix = '__c4i001_' + [string]$script:UniqueLabel
    $script:UniqueLabel++
    $retry = $prefix + '_retry'
    $spin = $prefix + '_spin'
    $initialize = $prefix + '_initialize'
    $done = $prefix + '_done'

    # Atomic 0 -> 1 ownership. A caller observing 2 returns; one observing 1
    # spins with PAUSE; an unexpected state is treated as corrupted state.
    Mark-CodeLabel -Label $retry
    $script:Code.AddRange([byte[]]@(0x31,0xC0,0x41,0xBB,0x01,0x00,0x00,0x00,0xF0,0x44,0x0F,0xB1,0x1D))
    Add-SharnouC4Fixup -Kind WritableData -Target ([pscustomobject]@{Symbol='__c4_probe_init_state';Offset=0})
    Add-SharnouC4Branch -Target $initialize -Kind Je
    $script:Code.AddRange([byte[]]@(0x83,0xF8,0x02))
    Add-SharnouC4Branch -Target $done -Kind Je
    $script:Code.AddRange([byte[]]@(0x83,0xF8,0x01))
    Add-SharnouC4Branch -Target $spin -Kind Je
    $script:Code.AddRange([byte[]]@(0x85,0xC0))
    Add-SharnouC4Branch -Target $retry -Kind Je
    $script:Code.AddRange([byte[]]@(0x0F,0x0B)) # UD2: impossible/corrupt state

    Mark-CodeLabel -Label $spin
    $script:Code.AddRange([byte[]]@(0xF3,0x90,0x8B,0x05))
    Add-SharnouC4Fixup -Kind WritableData -Target ([pscustomobject]@{Symbol='__c4_probe_init_state';Offset=0})
    $script:Code.AddRange([byte[]]@(0x83,0xF8,0x02))
    Add-SharnouC4Branch -Target $done -Kind Je
    $script:Code.AddRange([byte[]]@(0x83,0xF8,0x01))
    Add-SharnouC4Branch -Target $spin -Kind Je
    $script:Code.AddRange([byte[]]@(0x85,0xC0))
    Add-SharnouC4Branch -Target $retry -Kind Je
    $script:Code.AddRange([byte[]]@(0x0F,0x0B))

    Mark-CodeLabel -Label $initialize
    Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x3D)) 'WritableData' '__c4_probe_frame' 0 # LEA RDI,[RIP+frame]
    $script:Code.AddRange([byte[]]@(0x31,0xC0,0xB9,0x34,0x0D,0x00,0x00,0xFC,0xF3,0x48,0xAB)) # 3380 qwords = 27040 bytes
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x15)) 'WritableData' '__c4_probe_frame' 0 # R10 = frame base
    $magic = [BitConverter]::ToUInt64([Text.Encoding]::ASCII.GetBytes('SHC4TRAC'),0)
    Add-SharnouC4DataImmediate64 -Offset 4032 -Value $magic
    Add-SharnouC4DataImmediate32 -Offset 4040 -Value ([UInt32]128)

    # GUID table uses Windows GUID in-memory byte order, not textual byte order.
    $contractsByName = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($interface in $Registry.Contracts.interfaces) { $contractsByName.Add([string]$interface.name,$interface) }
    foreach ($vtable in @($Registry.CodeUnit.interfaceVtables | Sort-Object interfaceViewId)) {
        $name = [string]$vtable.name
        $viewId = [int]$vtable.interfaceViewId
        $guid = [Guid]::Parse([string]$contractsByName[$name].iid).ToByteArray()
        if ($guid.Length -ne 16) { throw "C4 IID for '$name' is not a 16-byte GUID." }
        $guidOffset = 26624 + (($viewId - 1) * 16)
        Add-SharnouC4DataImmediate64 -Offset $guidOffset -Value ([BitConverter]::ToUInt64($guid,0))
        Add-SharnouC4DataImmediate64 -Offset ($guidOffset + 8) -Value ([BitConverter]::ToUInt64($guid,8))
    }

    # Each of the 280 frame vtable cells is a RIP-relative code pointer. This
    # deliberately creates no absolute VA and therefore no C4 DIR64 relocation.
    foreach ($vtable in @($Registry.CodeUnit.interfaceVtables | Sort-Object interfaceViewId)) {
        foreach ($cell in @($vtable.cells | Sort-Object cellIndex)) {
            Add-SharnouC4CodeAddress -Symbol ([string]$cell.targetSymbol)
            $script:Code.AddRange([byte[]]@(0x4D,0x89,0x9A))
            Emit-I32 -Value ([int]$cell.frameOffsetBytes)
        }
    }

    # Sixteen unrolled nine-argument initializer calls. Caller stack offsets
    # are +20,+28,+30,+38,+40; the callee observes +28..+48 after CALL.
    foreach ($vtable in @($Registry.CodeUnit.interfaceVtables | Sort-Object interfaceViewId)) {
        Emit-SharnouC4InitializerCall -ViewId ([int]$vtable.interfaceViewId) -Vtable $vtable
    }

    # x86-64 store ordering is strong; SFENCE explicitly publishes all frame
    # writes before the state changes to READY=2.
    $script:Code.AddRange([byte[]]@(0x0F,0xAE,0xF8,0xC7,0x05))
    Add-SharnouC4Fixup -Kind WritableData -Target ([pscustomobject]@{Symbol='__c4_probe_init_state';Offset=0})
    Emit-I32 -Value 2
    Mark-CodeLabel -Label $done
}

function Emit-SharnouC4IntrinsicCall {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Node,
        [Parameter(Mandatory)][object]$Registry
    )
    if ($null -eq $script:Code -or $null -eq $script:CodeFixups -or
        $null -eq $script:ActiveContext -or $null -eq $script:CodeLabels) {
        throw 'C4 intrinsic lowering must run inside the Stage0 code-emission context.'
    }
    $id = [string]$Node.C4IntrinsicId
    if (-not $Registry.Intrinsics.ContainsKey($id)) { throw "Unregistered C4 intrinsic ID '$id'." }
    $owner = [string]$script:ActiveContext.FunctionId
    if ([string]::IsNullOrWhiteSpace($owner)) { throw 'C4 intrinsic has no compiler-owned function owner.' }

    switch ($id) {
        'C4I001' {
            if (@($Node.Arguments).Count -ne 0 -or [string]$Node.Type -cne 'Void') {
                throw 'C4I001 source signature is exactly () -> void.'
            }
            Emit-SharnouC4InitFrame -Registry $Registry
            return
        }
        'C4I002' {
            if (@($Node.Arguments).Count -ne 0) { throw 'C4I002 accepts no source arguments.' }
            $typeName = [string]$Node.C4TypeArgument
            if (-not $Registry.InterfaceByName.ContainsKey($typeName)) { throw "C4I002 type argument '$typeName' is not one of the sixteen COM interfaces." }
            $view = [int]$Registry.InterfaceByName[$typeName].interfaceViewId
            Emit-SharnouC4RequireReady
            Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' (($view - 1) * 112)
            return
        }
        'C4I003' {
            if (@($Node.Arguments).Count -ne 2) { throw 'C4I003 requires (ComRef<T>, int32).' }
            $typeName = [string]$Node.C4TypeArgument
            if (-not $Registry.InterfaceByName.ContainsKey($typeName)) { throw "C4I003 type argument '$typeName' is not one of the sixteen COM interfaces." }
            if ([string]$Node.Arguments[0].Type -cne "ComRef<$typeName>" -or
                [string]$Node.Arguments[1].Type -cne 'Integer') {
                throw 'C4I003 argument types must be ComRef<T> and int32.'
            }
            $baseDepth = [int]$script:TempDepth
            try {
                Emit-IntegerExpression -Node $Node.Arguments[0]
                $viewSlot = Get-TempSlotPosition -Depth $baseDepth
                Emit-StoreRaxFrame -SlotPosition $viewSlot
                $script:TempDepth = $baseDepth + 1
                Emit-IntegerExpression -Node $Node.Arguments[1]
                $modeSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
                Emit-StoreEaxFrame -SlotPosition $modeSlot
                $script:TempDepth = $baseDepth + 2

                Emit-SharnouC4RequireReady
                Emit-LoadRaxFrame -SlotPosition $viewSlot
                $script:Code.AddRange([byte[]]@(0x49,0x89,0xC2)) # MOV R10,RAX
                Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x1D)) 'WritableData' '__c4_probe_frame' (([int]$Registry.InterfaceByName[$typeName].interfaceViewId - 1) * 112)
                $script:Code.AddRange([byte[]]@(0x4D,0x39,0xDA)) # CMP R10,R11
                Emit-JumpConditional -ConditionCode 0x85 -Label (Get-ActiveFailureLabel)
                Emit-LoadEaxFrame -SlotPosition $modeSlot
                $script:Code.AddRange([byte[]]@(0x41,0x89,0x42,0x14)) # MOV [R10+14h],EAX
            }
            finally { $script:TempDepth = $baseDepth }
            return
        }
        'C4I004' {
            if (@($Node.Arguments).Count -ne 1) { throw 'C4I004 requires one uint32 fixture identifier.' }
            $constant = Get-ConstantValue -Node $Node.Arguments[0]
            if (-not $constant.Known -or $constant.Type -cne 'Integer' -or [long]$constant.Value -notin @(0,1,2)) {
                throw 'C4I004 fixture ID must be the compile-time constant 0, 1, or 2.'
            }
            $symbol = switch ([int]$constant.Value) {
                0 { '__c4i004_dxbc_fixture' }
                1 { '__c4i004_constants_fixture' }
                2 { '__c4i004_rgba_fixture' }
            }
            $descriptor = $Registry.RdataFixtureBundle.Symbols[$symbol]
            if ($null -eq $descriptor) { throw "C4I004 fixture symbol '$symbol' is absent from the validated bundle." }
            Emit-SharnouC4RequireReady
            Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'ReadOnlyData' $symbol 0
            return
        }
        'C4I005' {
            if (@($Node.Arguments).Count -ne 0) { throw 'C4I005 accepts no source arguments.' }
            Emit-SharnouC4RequireReady
            Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 4032
            return
        }
        'C4I006' {
            if (@($Node.Arguments).Count -ne 0) { throw 'C4I006 accepts no source arguments.' }
            Emit-SharnouC4RequireReady
            Add-SharnouC4RipLea ([byte[]]@(0x48,0x8D,0x05)) 'WritableData' '__c4_probe_frame' 26936
            return
        }
        default { throw "Unsupported C4 intrinsic ID '$id'." }
    }
}

function Emit-SharnouC4RequireReady {
    $failure = Get-ActiveFailureLabel
    $script:Code.AddRange([byte[]]@(0x8B,0x05)) # MOV EAX,[RIP+init_state]
    Add-SharnouC4Fixup -Kind WritableData -Target ([pscustomobject]@{Symbol='__c4_probe_init_state';Offset=0})
    $script:Code.AddRange([byte[]]@(0x83,0xF8,0x02)) # CMP EAX,2
    Emit-JumpConditional -ConditionCode 0x85 -Label $failure
}

