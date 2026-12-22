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

    The compiler linker/PE consumers now implement the C4-specific fixup routes
    required by -EnableTri02cC4RuntimeProbe. Producer-stage dispositions describe
    only their emitted artifacts; policy qualificationDisposition is the
    authoritative overall C4 state and remains DEFER_NOT_ACCEPTED until CLOSE-02.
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
        StageDisposition='PASS_C4_STRUCT_OVERLAY_CONTRACT_ONLY'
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
    $close01Gate = $Policy.qualificationEvidence.close01Gate
    if ([string]$Policy.candidateReadiness -cne 'READY_FOR_ACCEPTANCE_AUDIT' -or
        [string]$Policy.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
        $close01Gate.candidateEvidenceExecutionAuthorized -ne $true -or
        $close01Gate.qualificationPromotionAuthorized -ne $false) {
        throw 'C4 intrinsic registry requires CLOSE-02 candidate evidence execution without qualification promotion.'
    }
    Assert-SharnouC4Equal $Frame.qualificationDisposition 'DEFER_NOT_ACCEPTED' 'C4 frame disposition'
    Assert-SharnouC4Equal $Policy.enableSwitch '-EnableTri02cC4RuntimeProbe' 'C4 enable switch'
    Assert-SharnouC4Equal $CodeUnit.qualificationDisposition 'DEFER_NOT_ACCEPTED' 'C4 code-unit disposition'
    Assert-SharnouC4Equal $CodeUnit.stageDisposition 'PASS_C4_PART2_CODE_UNIT_GENERATION_ONLY' 'C4 code-unit stage disposition'
    Assert-SharnouC4Equal $CodeUnit.overallQualificationDisposition $Policy.qualificationDisposition 'C4 code-unit overall policy binding'
    if ([int]$CodeUnit.bodyCount -ne 136 -or @($CodeUnit.bodies).Count -ne 136) {
        throw 'C4 intrinsic registry requires the validated 136-body producer result.'
    }
    Assert-SharnouC4Equal $CodeUnit.dispatcher.prologueHex '55 48 89 E5 48 81 EC 80 00 00 00' 'C4 dispatcher prologue'
    Assert-SharnouC4Equal $CodeUnit.dispatcher.unwindInfoHex '01 0B 03 05 0B F2 04 03 01 50 00 00' 'C4 dispatcher UNWIND_INFO'
    Assert-SharnouC4Equal $CodeUnit.dispatcher.epilogueHex '48 81 C4 80 00 00 00 5D C3' 'C4 dispatcher epilogue'

    $intrinsics = @($Policy.intrinsics)
    Assert-SharnouC4Equal $Policy.intrinsicCount 7 'C4 intrinsic policy count'
    if ($intrinsics.Count -ne 7) { throw "C4 intrinsic policy must define seven contracts; found $($intrinsics.Count)." }
    $expected = @(
        [pscustomobject]@{id='C4I001';name='c4_probe_init_frame';args=0;ret='void'},
        [pscustomobject]@{id='C4I002';name='c4_probe_view';args=0;ret='ComRef<T>'},
        [pscustomobject]@{id='C4I003';name='c4_probe_set_hresult_mode';args=2;ret='void'},
        [pscustomobject]@{id='C4I004';name='c4_probe_fixture_ptr';args=1;ret='NativeBufferDataRef<U8>'},
        [pscustomobject]@{id='C4I005';name='c4_probe_trace_header';args=0;ret='NativeStructRef<C4_TRACE_HEADER_V1>'},
        [pscustomobject]@{id='C4I006';name='c4_probe_diag_counters';args=0;ret='NativeStructRef<C4_DIAG_COUNTERS_V1>'},
        [pscustomobject]@{id='C4I007';name='c4_probe_export_frame_stdout';args=0;ret='void'}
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
    $exportPolicy = $byId['C4I007']
    Assert-SharnouC4Equal $exportPolicy.c4ProfileOnly $true 'C4I007 profile gate'
    Assert-SharnouC4Equal $exportPolicy.totalBytes 27040 'C4I007 total bytes'
    Assert-SharnouC4Equal $exportPolicy.chunkBytes 64 'C4I007 chunk size'
    Assert-SharnouC4Equal $exportPolicy.finalChunkBytes 32 'C4I007 final chunk size'
    Assert-SharnouC4Equal $exportPolicy.fullChunkCount 422 'C4I007 full chunk count'
    Assert-SharnouC4Equal $exportPolicy.stackAllocationBytes 224 'C4I007 stack allocation'
    Assert-SharnouC4Equal $exportPolicy.stackBufferOffsetBytes 48 'C4I007 stack buffer offset'
    Assert-SharnouC4Equal $exportPolicy.stackBufferCapacityBytes 129 'C4I007 stack buffer capacity'
    Assert-SharnouC4Equal $exportPolicy.savedStdoutHandleOffsetBytes 184 'C4I007 HANDLE local'
    Assert-SharnouC4Equal $exportPolicy.savedFrameOffsetBytes 192 'C4I007 frame cursor local'
    Assert-SharnouC4Equal $exportPolicy.chunkBytesLocalOffsetBytes 200 'C4I007 chunk local'
    Assert-SharnouC4Equal $exportPolicy.lineLengthLocalOffsetBytes 204 'C4I007 line length local'
    Assert-SharnouC4Equal $exportPolicy.ioScratchOffsetBytes 26592 'C4I007 io_scratch offset'
    Assert-SharnouC4Equal $exportPolicy.getStdHandleIatOffsetBytes 112 'C4I007 GetStdHandle IAT'
    Assert-SharnouC4Equal $exportPolicy.writeFileIatOffsetBytes 120 'C4I007 WriteFile IAT'
    Assert-SharnouC4Equal ([Text.Encoding]::ASCII.GetByteCount([string]$exportPolicy.headerText)) 26 'C4I007 header length'
    Assert-SharnouC4Equal ([Text.Encoding]::ASCII.GetByteCount([string]$exportPolicy.footerText)) 24 'C4I007 footer length'
    Assert-SharnouC4Equal $exportPolicy.outputPointerEscapes $false 'C4I007 pointer escape'
    if (@($exportPolicy.additionalImports).Count -ne 0) { throw 'C4I007 cannot add imports.' }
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
    $materializers = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($row in @(
        [pscustomobject]@{Id='C4M001';Name='c4_null_ptr';ReturnType='NativePtr<T>';ScratchSlots=0;Escape='forbidden'}
        [pscustomobject]@{Id='C4M002';Name='c4_com_array_1';ReturnType='ComRefArray<T>';ScratchSlots=1;AlignmentBytes=16;ExtentBytes=16;RefcountDelta=0;Escape='forbidden'}
        [pscustomobject]@{Id='C4M003';Name='c4_u32_array_1';ReturnType='NativeU32ArrayRef';ScratchSlots=1;AlignmentBytes=16;ExtentBytes=16;Escape='forbidden'}
        [pscustomobject]@{Id='C4M004';Name='c4_float4_from_fixture';ReturnType='NativeFloat4Ref';ScratchSlots=0;AlignmentBytes=16;ExtentBytes=16;FixtureSymbol='__c4i004_rgba_fixture';Escape='forbidden'}
        [pscustomobject]@{Id='C4M005';Name='c4_viewport_1';ReturnType='NativeStructArrayRef<D3D11_VIEWPORT>';ScratchSlots=2;AlignmentBytes=16;ExtentBytes=24;Escape='forbidden'}
        [pscustomobject]@{Id='C4M006';Name='c4_input_element_desc_1';ReturnType='NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>';ScratchSlots=2;AlignmentBytes=16;ExtentBytes=32;SemanticName='POSITION';Escape='forbidden'}
    )){
        if($materializers.ContainsKey([string]$row.Id)){throw "Duplicate C4 materializer contract '$($row.Id)'."}
        $materializers.Add([string]$row.Id,$row)
    }
    if($materializers.Count -ne 6){throw 'C4M001-C4M006 materializer registry must contain exactly six entries.'}
    return [pscustomobject][ordered]@{
        Schema='sharnou.compiler.c4-intrinsic-registry.v1'
        Policy=$Policy
        Frame=$Frame
        Contracts=$Contracts
        CodeUnit=$CodeUnit
        Intrinsics=$byId
        Materializers=$materializers
        InterfaceByName=$interfaceByName
        StructOverlay=$overlay
        RdataFixtureBundle=$fixtures
        WritableDataLayout=$dataLayout
        StageDisposition='PASS_C4_INTRINSIC_REGISTRY_CONTRACT_ONLY'
        CandidateReadiness=[string]$Policy.candidateReadiness
        CandidateEvidenceExecutionAuthorized=[bool]$close01Gate.candidateEvidenceExecutionAuthorized
        QualificationPromotionAuthorized=[bool]$close01Gate.qualificationPromotionAuthorized
        OverallQualificationDisposition=[string]$Policy.qualificationDisposition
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
        Add-SharnouC4InitializerCall -ViewId ([int]$vtable.interfaceViewId) -Vtable $vtable
    }

    # x86-64 store ordering is strong; SFENCE explicitly publishes all frame
    # writes before the state changes to READY=2.
    #
    # Do not encode this as C7 05 disp32 imm32: RIP-relative addressing for
    # that instruction is based on the end of the immediate, while the
    # generic linker fixup intentionally uses disp32-end. Materialize the
    # address with LEA (whose RIP base is disp32-end), then store through R10.
    $script:Code.AddRange([byte[]]@(0x0F,0xAE,0xF8)) # SFENCE
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x15)) 'WritableData' '__c4_probe_init_state' 0 # LEA R10,[RIP+state]
    $script:Code.AddRange([byte[]]@(0x41,0xC7,0x02)) # MOV DWORD PTR [R10],2
    Emit-I32 -Value 2
    Mark-CodeLabel -Label $done
}


function Emit-SharnouC4WriteFileCall {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$FailureLabel,[int]$FixedLength=0,[int]$LengthStackOffset=-1)
    if (($FixedLength -le 0 -and $LengthStackOffset -lt 0) -or ($FixedLength -gt 0 -and $LengthStackOffset -ge 0)) { throw 'C4I007 requires exactly one WriteFile length source.' }
    $script:Code.AddRange([byte[]]@(0x48,0x8B,0x8C,0x24,0xB8,0,0,0))
    $script:Code.AddRange([byte[]]@(0x48,0x8D,0x54,0x24,0x30))
    if ($FixedLength -gt 0) {
        $script:Code.AddRange([byte[]]@(0x41,0xB8)); Emit-I32 -Value $FixedLength
    } else {
        $script:Code.AddRange([byte[]]@(0x44,0x8B,0x84,0x24,[byte]$LengthStackOffset,0,0,0))
    }
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x1D)) 'WritableData' '__c4_probe_frame' 26592
    $script:Code.AddRange([byte[]]@(0x4D,0x89,0xD9))
    $script:Code.AddRange([byte[]]@(0x48,0xC7,0x44,0x24,0x20,0,0,0,0))
    Emit-CallIat -TargetRva ([UInt32]0x3078)
    $failed=New-UniqueLabel -Prefix 'c4i007_write_failed'
    $succeeded=New-UniqueLabel -Prefix 'c4i007_write_succeeded'
    $script:Code.AddRange([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failed
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x1D)) 'WritableData' '__c4_probe_frame' 26592
    if ($FixedLength -gt 0) {
        $script:Code.AddRange([byte[]]@(0x41,0x81,0x3B)); Emit-I32 -Value $FixedLength
    } else {
        $script:Code.AddRange([byte[]]@(0x8B,0x84,0x24,[byte]$LengthStackOffset,0,0,0,0x41,0x39,0x03))
    }
    Emit-JumpConditional -ConditionCode 0x85 -Label $failed
    $script:Code.AddRange([byte[]]@(0x49,0xC7,0x03,0,0,0,0))
    Emit-Jump -Label $succeeded
    Mark-CodeLabel -Label $failed
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x1D)) 'WritableData' '__c4_probe_frame' 26592
    $script:Code.AddRange([byte[]]@(0x49,0xC7,0x03,0,0,0,0))
    Emit-Jump -Label $FailureLabel
    Mark-CodeLabel -Label $succeeded
}

function Emit-SharnouC4ExportFrameStdout {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Registry)
    if (-not $Registry.Intrinsics.ContainsKey('C4I007')) { throw 'C4I007 is not registered.' }
    Emit-SharnouC4RequireReady
    $failureCleanup=New-UniqueLabel -Prefix 'c4i007_failure_cleanup'
    $successContinuation=New-UniqueLabel -Prefix 'c4i007_success_continuation'
    $chunkLoop=New-UniqueLabel -Prefix 'c4i007_chunk_loop'
    $fullChunk=New-UniqueLabel -Prefix 'c4i007_full_chunk'
    $chunkReady=New-UniqueLabel -Prefix 'c4i007_chunk_ready'
    $byteLoop=New-UniqueLabel -Prefix 'c4i007_byte_loop'
    $bytesComplete=New-UniqueLabel -Prefix 'c4i007_bytes_complete'
    $highDigit=New-UniqueLabel -Prefix 'c4i007_high_digit'
    $highDone=New-UniqueLabel -Prefix 'c4i007_high_done'
    $lowDigit=New-UniqueLabel -Prefix 'c4i007_low_digit'
    $lowDone=New-UniqueLabel -Prefix 'c4i007_low_done'
    $footer=New-UniqueLabel -Prefix 'c4i007_footer'

    $script:Code.AddRange([byte[]]@(0x48,0x81,0xEC,0xE0,0,0,0))
    $script:Code.AddRange([byte[]]@(0x48,0xC7,0x44,0x24,0x20,0,0,0,0))
    $script:Code.AddRange([byte[]]@(0xB9,0xF5,0xFF,0xFF,0xFF))
    Emit-CallIat -TargetRva ([UInt32]0x3070)
    $script:Code.AddRange([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failureCleanup
    $script:Code.AddRange([byte[]]@(0x48,0x83,0xF8,0xFF))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failureCleanup
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x84,0x24,0xB8,0,0,0))
    $script:Code.AddRange([byte[]]@(0xC7,0x84,0x24,0xC0,0,0,0,0,0,0,0))

    $header=[Text.Encoding]::ASCII.GetBytes([string]$Registry.Intrinsics['C4I007'].headerText)
    if ($header.Length -ne 26) { throw 'C4I007 header length must be exactly 26.' }
    for($i=0;$i -lt $header.Length;$i++) { $script:Code.AddRange([byte[]]@(0xC6,0x44,0x24,[byte](0x30+$i),$header[$i])) }
    Emit-SharnouC4WriteFileCall -FailureLabel $failureCleanup -FixedLength 26

    Mark-CodeLabel -Label $chunkLoop
    $script:Code.AddRange([byte[]]@(0x8B,0x84,0x24,0xC0,0,0,0))
    $script:Code.Add([byte]0x3D); Emit-I32 -Value 27040
    Emit-JumpConditional -ConditionCode 0x84 -Label $footer
    Emit-JumpConditional -ConditionCode 0x87 -Label $failureCleanup
    $script:Code.Add([byte]0x3D); Emit-I32 -Value 27008
    Emit-JumpConditional -ConditionCode 0x82 -Label $fullChunk
    $script:Code.AddRange([byte[]]@(0xC7,0x84,0x24,0xC8,0,0,0,0x20,0,0,0))
    $script:Code.AddRange([byte[]]@(0xC7,0x84,0x24,0xCC,0,0,0,0x41,0,0,0))
    Emit-Jump -Label $chunkReady
    Mark-CodeLabel -Label $fullChunk
    $script:Code.AddRange([byte[]]@(0xC7,0x84,0x24,0xC8,0,0,0,0x40,0,0,0))
    $script:Code.AddRange([byte[]]@(0xC7,0x84,0x24,0xCC,0,0,0,0x81,0,0,0))
    Mark-CodeLabel -Label $chunkReady

    $script:Code.AddRange([byte[]]@(0x44,0x8B,0x94,0x24,0xC0,0,0,0))
    Add-SharnouC4RipLea ([byte[]]@(0x4C,0x8D,0x1D)) 'WritableData' '__c4_probe_frame' 0
    $script:Code.AddRange([byte[]]@(0x8B,0x8C,0x24,0xC8,0,0,0))
    $script:Code.AddRange([byte[]]@(0x31,0xD2))
    Mark-CodeLabel -Label $byteLoop
    $script:Code.AddRange([byte[]]@(0x39,0xCA))
    Emit-JumpConditional -ConditionCode 0x83 -Label $bytesComplete
    $script:Code.AddRange([byte[]]@(0x43,0x0F,0xB6,0x04,0x13))
    $script:Code.AddRange([byte[]]@(0x41,0x89,0xC0))
    $script:Code.AddRange([byte[]]@(0xC1,0xE8,0x04,0x83,0xE0,0x0F,0x83,0xF8,0x09))
    Emit-JumpConditional -ConditionCode 0x86 -Label $highDigit
    $script:Code.AddRange([byte[]]@(0x04,0x37)); Emit-Jump -Label $highDone
    Mark-CodeLabel -Label $highDigit
    $script:Code.AddRange([byte[]]@(0x04,0x30)); Mark-CodeLabel -Label $highDone
    $script:Code.AddRange([byte[]]@(0x88,0x44,0x54,0x30))
    $script:Code.AddRange([byte[]]@(0x44,0x89,0xC0,0x83,0xE0,0x0F,0x83,0xF8,0x09))
    Emit-JumpConditional -ConditionCode 0x86 -Label $lowDigit
    $script:Code.AddRange([byte[]]@(0x04,0x37)); Emit-Jump -Label $lowDone
    Mark-CodeLabel -Label $lowDigit
    $script:Code.AddRange([byte[]]@(0x04,0x30)); Mark-CodeLabel -Label $lowDone
    $script:Code.AddRange([byte[]]@(0x88,0x44,0x54,0x31))
    $script:Code.AddRange([byte[]]@(0x41,0xFF,0xC2))
    $script:Code.AddRange([byte[]]@(0xFF,0xC2))
    Emit-Jump -Label $byteLoop

    Mark-CodeLabel -Label $bytesComplete
    $script:Code.AddRange([byte[]]@(0xC6,0x44,0x54,0x30,0x0A))
    $script:Code.AddRange([byte[]]@(0x44,0x89,0x94,0x24,0xC0,0,0,0))
    Emit-SharnouC4WriteFileCall -FailureLabel $failureCleanup -LengthStackOffset 0xCC
    Emit-Jump -Label $chunkLoop

    Mark-CodeLabel -Label $footer
    $footerBytes=[Text.Encoding]::ASCII.GetBytes([string]$Registry.Intrinsics['C4I007'].footerText)
    if ($footerBytes.Length -ne 24) { throw 'C4I007 footer length must be 24.' }
    for($i=0;$i -lt $footerBytes.Length;$i++) { $script:Code.AddRange([byte[]]@(0xC6,0x44,0x24,[byte](0x30+$i),$footerBytes[$i])) }
    Emit-SharnouC4WriteFileCall -FailureLabel $failureCleanup -FixedLength 24
    $script:Code.AddRange([byte[]]@(0x48,0x81,0xC4,0xE0,0,0,0))
    $script:Code.AddRange([byte[]]@(0x31,0xC0))
    Emit-Jump -Label $successContinuation
    Mark-CodeLabel -Label $failureCleanup
    $script:Code.AddRange([byte[]]@(0x48,0x81,0xC4,0xE0,0,0,0))
    Emit-Jump -Label (Get-ActiveFailureLabel)
    Mark-CodeLabel -Label $successContinuation
}


function Get-SharnouC4MaterializerScratchSlots {
    param([string]$MaterializerId)
    switch -CaseSensitive ($MaterializerId) {
        'C4M002' { return 1 }
        'C4M003' { return 1 }
        'C4M005' { return 2 }
        'C4M006' { return 2 }
        default { return 0 }
    }
}

function Emit-SharnouC4MaterializerArgument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Node,
        [Parameter(Mandatory)][object]$Parameter,
        [Parameter(Mandatory)][int]$ScratchSlotPosition
    )
    if(-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry){
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M materializers require the explicit C4 runtime-probe profile.'
    }
    $id=[string]$Node.C4MaterializerId
    if(-not $script:C4Registry.Materializers.ContainsKey($id)){throw "Unregistered C4 materializer '$id'."}
    $contract=$script:C4Registry.Materializers[$id]
    if([string]$Node.Name -cne [string]$contract.Name){
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C4 materializer AST name differs from $id."
    }
    if([string]$Node.C4MaterializerOwnerFunctionId -cne [string]$script:ActiveContext.FunctionId -or
       [int]$Node.C4MaterializerOwnerScopeId -notin @($script:ScopeStack.ToArray())){
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4 materializer escaped its lexical function/scope.'
    }
    $required=[int]$contract.ScratchSlots
    if([int]$Node.C4MaterializerScratchSlots -ne $required){throw "C4 materializer $id scratch extent differs from registry."}
    if($required -gt 0){
        if($ScratchSlotPosition -lt 0 -or ($ScratchSlotPosition % [int]$contract.AlignmentBytes) -ne 0 -or
           ($ScratchSlotPosition+$required*16) -gt [int]$script:ActiveContext.ScratchPosition -or
           ($ScratchSlotPosition+$required*16) -gt [int]$script:ActiveContext.SubAllocationBytes){
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C4 materializer $id lacks a bounded aligned frame extent."
        }
        if($ScratchSlotPosition -lt (0x80+([int]$script:ActiveContext.SlotCount*16))){
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C4 materializer $id overlaps source locals."
        }
    }
    switch -CaseSensitive ($id){
        'C4M001' {
            $nullable=($null -ne $Parameter.PSObject.Properties['nullable'] -and [bool]$Parameter.nullable)
            if(-not $nullable -and [string]$Parameter.shape -notin @('null_only_interface_slot','null_only_array')){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M001 is restricted to nullable/null-only contracts.'
            }
            $m=[regex]::Match([string]$Parameter.type,'^[A-Za-z0-9_]+<([A-Za-z_][A-Za-z0-9_]*)>$')
            if(-not $m.Success -or [string]$m.Groups[1].Value -cne [string]$Node.C4MaterializerTarget -or
               [string]$Node.Type -cne ('NativePtr<'+[string]$Node.C4MaterializerTarget+'>')){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M001 target does not match frozen nullable/null-only parameter.'
            }
            Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
            return 'C4M001_ContractBoundNullPointer'
        }
        'C4M002' {
            $m=[regex]::Match([string]$Parameter.type,'^ComRefArray<([A-Za-z_][A-Za-z0-9_]*)>$')
            $v=$Node.Arguments[0]
            if(-not $m.Success -or [string]$Node.Type -cne [string]$Parameter.type -or
               [string]$v.Type -cne ('ComRef<'+[string]$m.Groups[1].Value+'>') -or
               $v.Kind -cne 'Variable' -or [string]$v.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M002 requires one direct borrowed function-owned ComRef<T>; no AddRef/Release.'
            }
            Emit-StoreZero64Frame -SlotPosition $ScratchSlotPosition
            Emit-StoreZero64Frame -SlotPosition ($ScratchSlotPosition+8)
            Emit-LoadRaxFrame -SlotPosition (0x80+([int]$v.Slot*16))
            Emit-StoreRaxFrame -SlotPosition $ScratchSlotPosition
            Emit-LeaRaxFrame -SlotPosition $ScratchSlotPosition
            return 'C4M002_BorrowedComRefSingleElementArray'
        }
        'C4M003' {
            if([string]$Parameter.type -cne 'NativeU32ArrayRef' -or [string]$Node.Type -cne 'NativeU32ArrayRef'){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M003 only binds NativeU32ArrayRef.'
            }
            $v=Get-ConstantValue -Node $Node.Arguments[0]
            if(-not $v.Known -or $v.Type -cne 'Integer' -or [long]$v.Value -lt 0 -or [long]$v.Value -gt [long][UInt32]::MaxValue){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M003 requires compile-time U32.'
            }
            Emit-StoreZero64Frame -SlotPosition $ScratchSlotPosition
            Emit-StoreZero64Frame -SlotPosition ($ScratchSlotPosition+8)
            Emit-IntegerExpression -Node $Node.Arguments[0]
            Emit-StoreEaxFrame -SlotPosition $ScratchSlotPosition
            Emit-LeaRaxFrame -SlotPosition $ScratchSlotPosition
            return 'C4M003_AlignedSingleU32Array'
        }
        'C4M004' {
            if([string]$Parameter.type -cne 'NativeFloat4Ref' -or [string]$Node.Type -cne 'NativeFloat4Ref'){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M004 only binds ColorRGBA.'
            }
            $fx=$Node.Arguments[0]
            if($fx.Kind -cne 'Call' -or [string]$fx.Builtin -cne 'C4Intrinsic' -or [string]$fx.C4IntrinsicId -cne 'C4I004'){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M004 requires direct fixture-2 C4I004 provenance.'
            }
            $v=Get-ConstantValue -Node $fx.Arguments[0]
            if(-not $v.Known -or [long]$v.Value -ne 2 -or [int]$script:C4Registry.RdataFixtureBundle.Symbols['__c4i004_rgba_fixture'].Offset -ne 48){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M004 binds only .rdata+48 fixture-2.'
            }
            Emit-IntegerExpression -Node $fx
            return 'C4M004_ImmutableAlignedRgbaFixturePointer'
        }
        'C4M005' {
            if([string]$Parameter.type -cne 'NativeStructArrayRef<D3D11_VIEWPORT>' -or [string]$Node.Type -cne [string]$Parameter.type -or @($Node.Arguments).Count -ne 6){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M005 materializes one D3D11_VIEWPORT.'
            }
            foreach($offset in @(0,8,16,24)){Emit-StoreZero64Frame -SlotPosition ($ScratchSlotPosition+$offset)}
            for($i=0;$i -lt 6;$i++){
                $v=$Node.Arguments[$i]
                if($v.Kind -cne 'Float' -or [single]::IsNaN([single]$v.Value) -or [single]::IsInfinity([single]$v.Value)){
                    Throw-SourceError -Line $v.Line -Column $v.Column -Message 'C4M005 requires finite binary32 values.'
                }
                $bits=[BitConverter]::ToUInt32([BitConverter]::GetBytes([single]$v.Value),0)
                Emit-Bytes -Bytes ([byte[]]@(0xB8))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$bits))
                Emit-StoreEaxFrame -SlotPosition ($ScratchSlotPosition+$i*4)
            }
            Emit-LeaRaxFrame -SlotPosition $ScratchSlotPosition
            return 'C4M005_AlignedD3D11ViewportOneElementArray'
        }
        'C4M006' {
            if([string]$Parameter.type -cne 'NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>' -or [string]$Node.Type -cne [string]$Parameter.type -or @($Node.Arguments).Count -ne 0){
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C4M006 materializes one D3D11_INPUT_ELEMENT_DESC.'
            }
            $semantic=Register-DataConstant -Value 'POSITION'
            Emit-DataAddress -DataItem $semantic
            Emit-StoreRaxFrame -SlotPosition $ScratchSlotPosition
            $fields=[UInt32[]]@(0,6,0,0,0,0)
            for($i=0;$i -lt $fields.Length;$i++){
                Emit-Bytes -Bytes ([byte[]]@(0xB8))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$fields[$i]))
                Emit-StoreEaxFrame -SlotPosition ($ScratchSlotPosition+8+$i*4)
            }
            Emit-LeaRaxFrame -SlotPosition $ScratchSlotPosition
            return 'C4M006_AlignedPositionInputElement'
        }
        default {Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Unsupported C4 materializer '$id'."}
    }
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
        'C4I007' {
            if (@($Node.Arguments).Count -ne 0 -or [string]$Node.Type -cne 'Void') { throw 'C4I007 source signature is exactly () -> void.' }
            Emit-SharnouC4ExportFrameStdout -Registry $Registry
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


function New-SharnouC4LinkedProbeManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Registry,
        [Parameter(Mandatory)][ValidateRange(0,2147483647)][int]$CodeBaseOffset,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][byte[]]$FinalTextBytes,
        [ValidateRange(-1,2147483647)][int]$AlignmentGapStart = -1,
        [ValidateRange(0,15)][int]$AlignmentGapLength = 0,
        [string]$SourceCommit = '',
        [object[]]$C4CallEdges = @()
    )

    # Bind producer-owned body metadata to the actual final .text byte array.
    # The returned JSON is immutable as a string and carries a payload digest;
    # the digest is tamper-evident, not a digital signature or authenticity proof.
    if ([string]$Registry.Schema -cne 'sharnou.compiler.c4-intrinsic-registry.v1') {
        throw 'C4 linked-manifest bridge requires the validated C4 intrinsic registry.'
    }
    if ([string]$Registry.StageDisposition -cne 'PASS_C4_INTRINSIC_REGISTRY_CONTRACT_ONLY' -or
        $Registry.RuntimeExecuted -ne $false) {
        throw 'C4 linked-manifest bridge rejected a registry with an invalid producer-stage state.'
    }
    if ($CodeBaseOffset -le 0 -or ($CodeBaseOffset % 16) -ne 0) {
        throw 'C4 code-unit base must be a positive 16-byte-aligned .text section offset.'
    }
    if ($SourceCommit -and $SourceCommit -notmatch '^[0-9a-fA-F]{40}$') {
        throw 'C4 source commit must be empty or a full 40-hex Git commit SHA.'
    }

    if ($AlignmentGapLength -eq 0) {
        if ($AlignmentGapStart -ne -1) {
            throw 'A zero-length C4 alignment gap must use AlignmentGapStart=-1.'
        }
    }
    else {
        if ($AlignmentGapStart -lt 0 -or
            ([long]$AlignmentGapStart + [long]$AlignmentGapLength) -ne $CodeBaseOffset) {
            throw 'C4 alignment gap must be a 1..15-byte range ending exactly at CodeBaseOffset.'
        }
        if (([long]$AlignmentGapStart + [long]$AlignmentGapLength) -gt $FinalTextBytes.Length) {
            throw 'C4 alignment gap escapes the final .text buffer.'
        }
        for ($i = $AlignmentGapStart; $i -lt ($AlignmentGapStart + $AlignmentGapLength); $i++) {
            if ($FinalTextBytes[$i] -ne 0x90) {
                throw "C4 alignment gap contains a non-NOP byte at .text offset $i."
            }
        }
    }

    $codeUnit = $Registry.CodeUnit
    if ($null -eq $codeUnit -or
        [string]$codeUnit.schema -cne 'sharnou.native.tri02c-com-runtime-probe-code-unit.v1') {
        throw 'C4 registry is not bound to the expected linked runtime-probe code unit.'
    }

    $codeBytes = [byte[]]$codeUnit.codeBytes
    if ($codeBytes.Length -ne 7939 -or [int]$codeUnit.codeLengthBytes -ne 7939) {
        throw "C4 linked code-unit length must remain exactly 7,939 bytes; got $($codeBytes.Length)."
    }
    $codeUnitSha256 = Get-SharnouC4Sha256 -Bytes $codeBytes
    # This digest binds the 7,939-byte dispatcher: the corrected Map/Unmap stores
    # plus host-anchored pre/post refcount snapshots at trace offsets 0x6C/0x70.
    $expectedCodeUnitSha256 = '0df389f964eaf287652d4a57a4c33be0c01af117c40c0f52bed2f7a940e5f499'
    if ($codeUnitSha256 -cne $expectedCodeUnitSha256) {
        throw "C4 linked code-unit digest differs from the frozen producer contract: $codeUnitSha256."
    }
    if ([long]$CodeBaseOffset + [long]$codeBytes.Length -gt $FinalTextBytes.Length) {
        throw 'C4 linked code unit escapes the final .text buffer.'
    }

    # Compare the whole code unit, including producer-owned inter-body bytes.
    for ($i = 0; $i -lt $codeBytes.Length; $i++) {
        if ($FinalTextBytes[$CodeBaseOffset + $i] -ne $codeBytes[$i]) {
            throw "Final .text differs from the linked C4 code unit at code-unit offset $i."
        }
    }

    $bodies = @($codeUnit.bodies)
    if ([int]$codeUnit.bodyCount -ne 136 -or $bodies.Count -ne 136) {
        throw "C4 linked manifest requires exactly 136 runtime bodies; found $($bodies.Count)."
    }

    $dispatcherBodies = @($bodies | Where-Object { $_.kind -ceq 'dispatcher' -and $_.symbol -ceq '__c4_dispatcher' })
    $initializerBodies = @($bodies | Where-Object { $_.kind -ceq 'frameless_initializer' -and $_.symbol -ceq 'SharnouC4_InitProbeInterface' })
    $contractBodies = @($bodies | Where-Object { $_.kind -ceq 'contract_thunk' })
    $fallbackBodies = @($bodies | Where-Object { $_.kind -ceq 'fallback_thunk' })
    if ($dispatcherBodies.Count -ne 1 -or $initializerBodies.Count -ne 1 -or
        $contractBodies.Count -ne 26 -or $fallbackBodies.Count -ne 108) {
        throw ('C4 body inventory mismatch: dispatcher={0}, initializer={1}, contract={2}, fallback={3}.' -f
            $dispatcherBodies.Count,$initializerBodies.Count,$contractBodies.Count,$fallbackBodies.Count)
    }

    $codeUnitSymbols = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $previousEnd = -1
    $bodyRows = [Collections.Generic.List[object]]::new()
    $bodyBySymbol = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($body in @($bodies | Sort-Object -Property startOffset)) {
        $symbol = [string]$body.symbol
        $relativeStart = [int]$body.startOffset
        $relativeEnd = [int]$body.endOffset
        $size = [int]$body.sizeBytes
        if ([string]::IsNullOrWhiteSpace($symbol) -or -not $codeUnitSymbols.Add($symbol)) {
            throw "C4 runtime body symbol is empty or duplicated: '$symbol'."
        }
        if ($relativeStart -lt 0 -or $size -le 0 -or
            $relativeEnd -ne ($relativeStart + $size) -or
            $relativeEnd -gt $codeBytes.Length -or $relativeStart -lt $previousEnd) {
            throw "C4 runtime body range is invalid, overlapping, or outside the code unit: $symbol."
        }
        if ([string]$body.sha256State -cne 'FINAL_LINKED_BYTES') {
            throw "C4 runtime body has not reached FINAL_LINKED_BYTES state: $symbol."
        }

        $unitSlice = [byte[]]::new($size)
        [Array]::Copy($codeBytes,$relativeStart,$unitSlice,0,$size)
        $unitDigest = Get-SharnouC4Sha256 -Bytes $unitSlice
        if ($unitDigest -cne ([string]$body.sha256).ToLowerInvariant()) {
            throw "C4 code-unit body digest mismatch: $symbol."
        }

        $textStart = [int]([long]$CodeBaseOffset + [long]$relativeStart)
        $textEnd = [int]([long]$CodeBaseOffset + [long]$relativeEnd)
        $textSlice = [byte[]]::new($size)
        [Array]::Copy($FinalTextBytes,$textStart,$textSlice,0,$size)
        $textDigest = Get-SharnouC4Sha256 -Bytes $textSlice
        if ($textDigest -cne $unitDigest) {
            throw "C4 final .text body bytes do not match the linked producer body: $symbol."
        }

        $bodyRow = [pscustomobject][ordered]@{
            symbol = $symbol
            kind = [string]$body.kind
            codeUnitStartOffset = $relativeStart
            codeUnitEndOffset = $relativeEnd
            startOffset = $textStart
            endOffset = $textEnd
            sizeBytes = $size
            sha256 = $textDigest
            unwindInfoHex = if ($body.kind -ceq 'dispatcher') { '01 0B 03 05 0B F2 04 03 01 50 00 00' } else { '01 00 00 00' }
            unwindOperationCount = if ($body.kind -ceq 'dispatcher') { 3 } else { 0 }
            alignmentGapRuntimeFunction = $false
        }
        [void]$bodyRows.Add($bodyRow)
        $bodyBySymbol.Add($symbol,$body)
        $previousEnd = $relativeEnd
    }

    $dispatcherBody = $dispatcherBodies[0]
    $dispatcherStart = [int]$dispatcherBody.startOffset
    $dispatcherSize = [int]$dispatcherBody.sizeBytes
    if ($dispatcherStart -ne 0 -or $dispatcherSize -lt 20) {
        throw 'C4 dispatcher must begin at code-unit offset zero and contain its frozen prologue/epilogue.'
    }
    $expectedPrologue = [byte[]]@(0x55,0x48,0x89,0xE5,0x48,0x81,0xEC,0x80,0x00,0x00,0x00)
    $expectedEpilogue = [byte[]]@(0x48,0x81,0xC4,0x80,0x00,0x00,0x00,0x5D,0xC3)
    for ($i = 0; $i -lt $expectedPrologue.Length; $i++) {
        if ($codeBytes[$dispatcherStart + $i] -ne $expectedPrologue[$i]) {
            throw 'C4 dispatcher raw prologue differs from the frozen 0x80-frame encoding.'
        }
    }
    $mainEpilogueOffset = [int]$codeUnit.dispatcher.mainEpilogueOffset
    if ($mainEpilogueOffset -lt 11 -or
        ([long]$mainEpilogueOffset + [long]$expectedEpilogue.Length) -gt $dispatcherSize) {
        throw 'C4 dispatcher main epilogue offset is outside the dispatcher body.'
    }
    for ($i = 0; $i -lt $expectedEpilogue.Length; $i++) {
        if ($codeBytes[$mainEpilogueOffset + $i] -ne $expectedEpilogue[$i]) {
            throw 'C4 dispatcher raw epilogue differs from the frozen 0x80-frame encoding.'
        }
    }
    if ([string]$codeUnit.dispatcher.unwindInfoHex -cne '01 0B 03 05 0B F2 04 03 01 50 00 00') {
        throw 'C4 dispatcher UNWIND_INFO metadata differs from the frozen 12-byte record.'
    }

    $labels = $codeUnit.dispatcher.labels
    if ($null -eq $labels -or $labels.Count -lt 1) {
        throw 'C4 dispatcher did not export its internal label map.'
    }
    $requiredHelperLabels = @(
        'C4Helper_ValidateView',
        'C4Helper_ValidatedAddRef',
        'C4Helper_BoundedAddRef',
        'C4Helper_BoundedRelease',
        'C4Helper_ReplacePipelineSlot',
        'C4Helper_ClearPipeline'
    )
    foreach ($name in $requiredHelperLabels) {
        if (-not $labels.ContainsKey($name)) {
            throw "C4 dispatcher is missing required helper label '$name'."
        }
    }

    $helperLabelRows = [Collections.Generic.List[object]]::new()
    $handlerLabelRows = [Collections.Generic.List[object]]::new()
    foreach ($name in @($labels.Keys | Sort-Object -CaseSensitive)) {
        if ($name.StartsWith('C4Helper_',[StringComparison]::Ordinal) -or
            $name.StartsWith('C4_Handler_',[StringComparison]::Ordinal)) {
            $offset = [int]$labels[$name]
            if ($offset -lt 0 -or $offset -ge $dispatcherSize) {
                throw "C4 dispatcher label '$name' does not lie strictly inside __c4_dispatcher."
            }
            $row = [pscustomobject][ordered]@{
                name = [string]$name
                codeUnitOffset = $offset
                textOffset = [int]($CodeBaseOffset + $offset)
            }
            if ($name.StartsWith('C4Helper_',[StringComparison]::Ordinal)) {
                [void]$helperLabelRows.Add($row)
            }
            else {
                [void]$handlerLabelRows.Add($row)
            }
        }
    }
    if ($helperLabelRows.Count -lt $requiredHelperLabels.Count) {
        throw 'C4 dispatcher helper-label export is incomplete.'
    }

    $declaredHandlers = @($codeUnit.dispatcher.handlerLabels)
    $expectedHandlers = @(1..26 | ForEach-Object { 'C4_Handler_' + $_.ToString('D2') })
    if ($declaredHandlers.Count -ne 26 -or
        @($declaredHandlers | Sort-Object -Unique).Count -ne 26 -or
        $handlerLabelRows.Count -ne 26) {
        throw 'C4 dispatcher must expose exactly 26 unique in-range handler labels.'
    }
    for ($i = 0; $i -lt 26; $i++) {
        if ([string]$declaredHandlers[$i] -cne $expectedHandlers[$i] -or
            -not $labels.ContainsKey($expectedHandlers[$i])) {
            throw "C4 dispatcher handler label inventory/order mismatch at ordinal $($i + 1)."
        }
    }

    # Contract-thunk bodies are JMP-rel32 tail calls, not RET-terminated stubs.
    for ($ordinal = 1; $ordinal -le 26; $ordinal++) {
        $symbol = '__c4_contract_thunk_' + $ordinal.ToString('D2')
        if (-not $bodyBySymbol.ContainsKey($symbol)) {
            throw "C4 contract-thunk inventory is missing $symbol."
        }
        $body = $bodyBySymbol[$symbol]
        if ([int]$body.sizeBytes -ne 11) { throw "C4 contract thunk has an invalid size: $symbol." }
        $raw = [byte[]]::new(11)
        [Array]::Copy($codeBytes,[int]$body.startOffset,$raw,0,11)
        if ($raw[0] -ne 0x41 -or $raw[1] -ne 0xBA -or $raw[6] -ne 0xE9 -or
            [BitConverter]::ToUInt32($raw,2) -ne [UInt32]$ordinal) {
            throw "C4 contract thunk opcode/ordinal template mismatch: $symbol."
        }
        $displacement = [BitConverter]::ToInt32($raw,7)
        $decodedTarget = [long]$body.startOffset + 11L + [long]$displacement
        if ($decodedTarget -ne $dispatcherStart) {
            throw "C4 contract thunk does not tail-jump to __c4_dispatcher: $symbol."
        }
    }
    foreach ($body in $fallbackBodies) {
        if ([int]$body.sizeBytes -ne 6) { throw "C4 fallback thunk has an invalid size: $($body.symbol)." }
        $raw = [byte[]]::new(6)
        [Array]::Copy($codeBytes,[int]$body.startOffset,$raw,0,6)
        if ([BitConverter]::ToString($raw) -cne 'B8-01-40-00-80-C3') {
            throw "C4 fallback thunk is not the exact frameless E_NOTIMPL stub: $($body.symbol)."
        }
    }
    $initializer = $initializerBodies[0]
    if ($codeBytes[[int]$initializer.endOffset - 1] -ne 0xC3) {
        throw 'C4 frameless initializer is not RET-terminated.'
    }

    $rel32Targets = @($codeUnit.rel32.targets)
    if ([int]$codeUnit.rel32.count -ne 26 -or
        $codeUnit.rel32.allResolved -ne $true -or $rel32Targets.Count -ne 26) {
        throw 'C4 code unit must expose exactly 26 fully resolved dispatcher tail-jump edges.'
    }
    $seenRel32Sources = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($edge in $rel32Targets) {
        $source = [string]$edge.source
        if (-not $bodyBySymbol.ContainsKey($source) -or
            [string]$bodyBySymbol[$source].kind -cne 'contract_thunk' -or
            [string]$edge.target -cne '__c4_dispatcher' -or
            [int]$edge.targetOffset -ne $dispatcherStart -or
            -not $seenRel32Sources.Add($source)) {
            throw 'C4 linked code-unit rel32 graph contains an edge outside the 136-body inventory.'
        }
    }
    if ($seenRel32Sources.Count -ne 26) {
        throw 'C4 linked code-unit rel32 graph does not cover all 26 contract thunks.'
    }

    $fixture = $Registry.RdataFixtureBundle
    if ([int]$fixture.LengthBytes -ne 48 -or
        [string]$fixture.Sha256 -cne '9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf') {
        throw 'C4 linked manifest rejected the frozen 48-byte .rdata fixture bundle.'
    }
    $writable = $Registry.WritableDataLayout
    if ([int]$writable.FrameSizeBytes -ne 27040 -or
        [int]$writable.VirtualSizeBytes -ne 27044) {
        throw 'C4 linked manifest rejected the frozen 27,044-byte writable .data layout.'
    }

    $callEdgeRows = [Collections.Generic.List[object]]::new()
    $callEdgeSources = [Collections.Generic.HashSet[int]]::new()
    foreach ($edge in @($C4CallEdges)) {
        $sourceOffset = [int]$edge.source_offset
        $targetOffset = [int]$edge.target_offset
        $sourceFunctionId = [string]$edge.source_function_id
        $targetSymbol = [string]$edge.target_symbol
        if ([string]::IsNullOrWhiteSpace($sourceFunctionId) -or
            -not $callEdgeSources.Add($sourceOffset)) {
            throw 'C4 call-edge inventory contains an empty source owner or duplicate source offset.'
        }
        if ($sourceOffset -lt 0 -or ($sourceOffset + 5) -gt $CodeBaseOffset -or
            $FinalTextBytes[$sourceOffset] -ne 0xE8) {
            throw "C4 source call at .text+$sourceOffset is not a complete E8 rel32 preceding the C4 code unit."
        }
        $targetBody = @($bodyRows.ToArray() | Where-Object { [string]$_.symbol -ceq $targetSymbol })
        if ($targetBody.Count -ne 1 -or $targetOffset -ne [int]$targetBody[0].startOffset) {
            throw "C4 source call target '$targetSymbol' is not backed by exactly one rebased C4 body."
        }
        $disp = [BitConverter]::ToInt32($FinalTextBytes,$sourceOffset + 1)
        $decoded = [long]$sourceOffset + 5L + [long]$disp
        if ($decoded -ne $targetOffset) {
            throw "C4 E8 rel32 at .text+$sourceOffset does not decode to '$targetSymbol'."
        }
        [void]$callEdgeRows.Add([pscustomobject][ordered]@{
            sourceOffset=$sourceOffset
            sourceFunctionId=$sourceFunctionId
            targetSymbol=$targetSymbol
            targetOffset=$targetOffset
            edgeKind='c4_intrinsic_runtime_call'
        })
    }

    $manifestPayload = [ordered]@{
        schema = 'sharnou.native.tri02c-c4-linked-probe-manifest.v1'
        producerState = 'GENERATED_LINKED_CODE_NOT_PE_OR_RUNTIME_QUALIFIED'
        stageDisposition = 'PASS_LINKED_CODE_UNIT_BINDING_ONLY'
        candidateReadiness = [string]$Registry.CandidateReadiness
        candidateEvidenceExecutionAuthorized = [bool]$Registry.CandidateEvidenceExecutionAuthorized
        qualificationPromotionAuthorized = [bool]$Registry.QualificationPromotionAuthorized
        qualificationDisposition = 'DEFER_NOT_ACCEPTED'
        overallQualificationDisposition = [string]$Registry.OverallQualificationDisposition
        sourceCommit = $SourceCommit.ToLowerInvariant()
        codeSection = '.text'
        codeBaseOffset = $CodeBaseOffset
        codeLengthBytes = [int]$codeBytes.Length
        codeUnitSha256 = $codeUnitSha256
        finalTextLengthBytes = [int]$FinalTextBytes.Length
        finalTextSha256 = Get-SharnouC4Sha256 -Bytes $FinalTextBytes
        alignmentGap = [ordered]@{
            startOffset = $AlignmentGapStart
            endOffset = if ($AlignmentGapLength -gt 0) { [int]($AlignmentGapStart + $AlignmentGapLength) } else { $CodeBaseOffset }
            sizeBytes = $AlignmentGapLength
            fillByteHex = if ($AlignmentGapLength -gt 0) { '90' } else { $null }
            runtimeFunctionEntry = $false
            pdataEntryCount = 0
        }
        bodyInventory = [ordered]@{
            runtimeFunctions = 136
            dispatcher = 1
            framelessInitializer = 1
            contractTailJumpThunks = 26
            fallbackThunks = 108
            framelessLeaves = 135
        }
        bodies = @($bodyRows.ToArray())
        dispatcher = [ordered]@{
            symbol = '__c4_dispatcher'
            startOffset = [int]($CodeBaseOffset + $dispatcherStart)
            endOffset = [int]($CodeBaseOffset + $dispatcherStart + $dispatcherSize)
            sizeBytes = $dispatcherSize
            mainEpilogueOffset = [int]$codeUnit.dispatcher.mainEpilogueOffset
            prologueHex = '55 48 89 E5 48 81 EC 80 00 00 00'
            epilogueHex = '48 81 C4 80 00 00 00 5D C3'
            unwind_info_hex = '01 0B 03 05 0B F2 04 03 01 50 00 00'
            helperLabels = @($helperLabelRows.ToArray())
            handlerLabels = @($handlerLabelRows.ToArray())
        }
        unwind = [ordered]@{
            dispatcherRecordBytes = 12
            dispatcherUnwindOperationCount = 3
            framelessLeafCount = 135
            framelessLeafRecordBytes = 4
            framelessLeafUnwindOperationCount = 0
            total_xdata_bytes = 552
            pdataRuntimeFunctionCount = 136
            alignmentGapPdataEntries = 0
        }
        c4CallEdges = @($callEdgeRows.ToArray())
        runtimeThunkRel32 = @($rel32Targets | Sort-Object source | ForEach-Object {
            [pscustomobject][ordered]@{
                source = [string]$_.source
                target = [string]$_.target
                codeUnitTargetOffset = [int]$_.targetOffset
                displacement = [int]$_.displacement
            }
        })
        rdataFixtureBundle = [ordered]@{
            section = '.rdata'
            sectionOffsetBytes = 16
            sizeBytes = 48
            sha256 = [string]$fixture.Sha256
        }
        writableData = [ordered]@{
            section = '.data'
            frameSizeBytes = 27040
            initializationStateOffsetBytes = 27040
            virtualSizeBytes = 27044
            characteristics = '0xC0000040'
        }
        traceContract = [ordered]@{
            recordMagic = 'SHC4REC1'
            recordSizeBytes = 176
            capacity = 128
            publication = 'SFENCE_then_magic_qword_store_last'
        }
    }

    $canonicalPayloadJson = ConvertTo-Json -InputObject $manifestPayload -Depth 100 -Compress
    $payloadSha256 = Get-SharnouC4Sha256 -Bytes ([Text.Encoding]::UTF8.GetBytes($canonicalPayloadJson))
    $manifestDocument = [ordered]@{}
    foreach ($key in $manifestPayload.Keys) { $manifestDocument[$key] = $manifestPayload[$key] }
    $manifestDocument['integrity'] = [ordered]@{
        algorithm = 'SHA-256'
        payloadSha256 = $payloadSha256
        scope = 'canonical top-level payload excluding integrity'
        authenticity = 'UNSIGNED_TAMPER_EVIDENT_ONLY'
    }
    $manifestJson = (ConvertTo-Json -InputObject $manifestDocument -Depth 100) + [Environment]::NewLine

    return [pscustomobject]@{
        Manifest = [pscustomobject]$manifestDocument
        Json = $manifestJson
        CanonicalPayloadJson = $canonicalPayloadJson
        PayloadSha256 = $payloadSha256
        CodeUnitSha256 = $codeUnitSha256
        QualificationDisposition = 'DEFER_NOT_ACCEPTED'
        StageDisposition = 'PASS_LINKED_CODE_UNIT_BINDING_ONLY'
        OverallQualificationDisposition = [string]$Registry.OverallQualificationDisposition
    }
}

