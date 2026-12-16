Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:NativeBufferIdentityModule = Join-Path $PSScriptRoot 'SharnouNativeTypeIdentity.psm1'
$script:NativeBufferLayoutModule = Join-Path $PSScriptRoot 'SharnouNativeBufferLayout.psm1'
foreach ($required in @($script:NativeBufferIdentityModule,$script:NativeBufferLayoutModule)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Required NativeBuffer object-model dependency is missing: $required"
    }
}
Import-Module -Name $script:NativeBufferIdentityModule -Force -ErrorAction Stop
Import-Module -Name $script:NativeBufferLayoutModule -Force -ErrorAction Stop

function Assert-SharnouNativeBufferObjectKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Object,
        [Parameter(Mandatory=$true)][string[]]$Expected,
        [Parameter(Mandatory=$true)][string]$Context
    )
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType] -or $Object -is [System.Array]) {
        throw "$Context must be one JSON object."
    }
    $actual = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name } | Sort-Object -CaseSensitive)
    $wanted = @($Expected | Sort-Object -CaseSensitive)
    if (($actual -join '|') -cne ($wanted -join '|')) {
        throw "$Context has missing or unknown properties."
    }
}

function ConvertTo-SharnouNativeBufferModelInt64 {
    param([object]$Value,[string]$Context)
    if ($Value -isnot [byte] -and $Value -isnot [sbyte] -and
        $Value -isnot [int16] -and $Value -isnot [uint16] -and
        $Value -isnot [int32] -and $Value -isnot [uint32] -and
        $Value -isnot [int64] -and $Value -isnot [uint64]) {
        throw "$Context must be an integer."
    }
    try {
        return [Convert]::ToInt64($Value,[System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        throw "$Context is outside signed 64-bit range."
    }
}

function Get-SharnouNativeBufferElementPolicy {
    param([string]$ElementType)
    switch -CaseSensitive ($ElementType) {
        'U8'  { return [pscustomobject][ordered]@{ WidthBytes=1; Alignment=1 } }
        'I32' { return [pscustomobject][ordered]@{ WidthBytes=4; Alignment=4 } }
        default { throw "Unsupported NativeBuffer element type '$ElementType'." }
    }
}

function Get-SharnouNativeBufferModelBinding {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][object]$Layout,
        [Parameter(Mandatory=$true)][int]$SymbolId
    )

    if ($SymbolId -le 0) { throw 'NativeBuffer symbol identity must be a positive integer.' }
    if ($null -eq $Registry -or $null -eq $Registry.Identities -or
        -not $Registry.Identities.ContainsKey('NativeBuffer<U8>') -or
        -not $Registry.Identities.ContainsKey('NativeBuffer<I32>')) {
        throw 'Compiler NativeBuffer identities are missing from the C1/C2 registry.'
    }

    # Re-run the C4.1 planner verifier before consuming any offsets or ownership.
    if (-not (Test-SharnouNativeBufferFrameLayout -Layout $Layout)) {
        throw 'NativeBuffer layout did not pass its independent planner verifier.'
    }

    $limits = $Registry.MemoryManifest.limits
    if ([int]$limits.maximumBufferBytes -ne 4096 -or [int]$limits.guardBytes -ne 16 -or
        (@($limits.allowedElementTypes | ForEach-Object { [string]$_ }) -join '|') -cne 'U8|I32' -or
        (@($limits.allowedAccessModes | ForEach-Object { [string]$_ }) -join '|') -cne 'read_only|write_only|read_write') {
        throw 'The C1 native-memory registry has altered NativeBuffer v1 policy limits.'
    }

    $requests = @($Layout.requested_buffers | Where-Object { [int]$_.symbol_id -eq $SymbolId })
    $allocations = @($Layout.allocations | Where-Object { [int]$_.symbol_id -eq $SymbolId })
    if ($requests.Count -ne 1 -or $allocations.Count -ne 1) {
        throw "NativeBuffer symbol $SymbolId must bind to exactly one layout request and allocation."
    }
    $request = $requests[0]
    $allocation = $allocations[0]
    if ([int]$request.symbol_id -ne [int]$allocation.symbol_id -or
        [string]$request.name -cne [string]$allocation.name -or
        [string]$request.owner_function_id -cne [string]$allocation.owner_function_id -or
        [int]$request.owner_scope_id -ne [int]$allocation.owner_scope_id -or
        [int]$request.descriptor_offset -ne [int]$allocation.descriptor_offset -or
        [int]$request.capacity_bytes -ne [int]$allocation.capacity_bytes -or
        [string]$request.element_type -cne [string]$allocation.element_type -or
        [string]$request.access -cne [string]$allocation.access) {
        throw "NativeBuffer symbol $SymbolId request/allocation linkage is inconsistent."
    }

    $elementType = [string]$request.element_type
    $element = Get-SharnouNativeBufferElementPolicy -ElementType $elementType
    $canonicalType = "NativeBuffer<$elementType>"
    $identity = Get-SharnouNativeTypeIdentity -Registry $Registry -TypeName $canonicalType
    if ($identity.Kind -cne 'NativeBuffer' -or $identity.CanonicalType -cne $canonicalType -or
        $identity.AbiClass -cne 'Aggregate' -or [int]$identity.WidthBits -ne 128 -or
        [bool]$identity.PassByValue -or -not [bool]$identity.LocalOnly -or
        [bool]$identity.IsOsHandle -or -not [bool]$identity.Supported) {
        throw "$canonicalType registry identity violates local-only NativeBuffer ABI policy."
    }

    $variants = @($identity.MemoryDescriptorVariants | Where-Object {
        $_.Kind -ceq 'NativeBuffer' -and
        $_.CanonicalType -ceq $canonicalType -and
        $_.ElementType -ceq $elementType -and
        $_.Access -ceq [string]$request.access
    })
    if ($variants.Count -ne 1) {
        throw "$canonicalType access '$($request.access)' must resolve to exactly one C1 descriptor variant; found $($variants.Count)."
    }
    $variant = $variants[0]
    if ([int]$variant.DescriptorSizeBytes -ne 16 -or [int]$variant.Alignment -ne 8 -or
        [int]$variant.ElementWidthBytes -ne $element.WidthBytes -or
        [int]$variant.CapacityBytes -ne 16 -or
        [int]$variant.ElementCount -ne (16 / $element.WidthBytes) -or
        [bool]$variant.Nullable -or [string]$variant.Provenance -cne 'compiler_local' -or
        [string]$variant.Owner -cne 'caller_frame' -or
        [string]$variant.Lifetime -cne 'lexical_scope' -or
        [string]$variant.Borrow -cne 'synchronous_call' -or
        [int]$variant.GuardBytes -ne 16 -or
        [bool]$variant.PassByValue -or -not [bool]$variant.LocalOnly -or
        [bool]$variant.IsOsHandle -or [string]$variant.AbiClass -cne 'Aggregate' -or
        [int]$variant.WidthBits -ne 128) {
        throw "C1 descriptor variant '$($variant.Name)' violates the closed NativeBuffer object policy."
    }

    $capacity = [int]$request.capacity_bytes
    if ($capacity -lt 1 -or $capacity -gt 4096 -or ($capacity % $element.WidthBytes) -ne 0) {
        throw "NativeBuffer '$($request.name)' has invalid fixed byte capacity."
    }
    $elementCount = [int]($capacity / $element.WidthBytes)
    if ($elementCount -lt 1 -or $elementCount -gt 4096) {
        throw "NativeBuffer '$($request.name)' has invalid derived element count."
    }
    if ([int]$allocation.element_count -ne $elementCount -or
        [int]$allocation.element_width_bytes -ne $element.WidthBytes -or
        [int]$allocation.element_alignment -ne $element.Alignment) {
        throw "NativeBuffer '$($request.name)' planner element metadata is inconsistent."
    }

    $functionId = [string]$Layout.function_id
    $scopeId = [int]$request.owner_scope_id
    $symbolName = [string]$request.name
    if ([string]$request.owner_function_id -cne $functionId -or
        $symbolName -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,63}$' -or
        [int]$request.symbol_id -ne $SymbolId) {
        throw "NativeBuffer '$symbolName' does not have a stable compiler function/symbol owner."
    }

    $objectRecord = [pscustomobject][ordered]@{
        schema='sharnou.compiler.native-buffer-local-object.v1'
        contract_version=1
        object_id=($functionId + ':native-buffer-local:' + [string]$SymbolId)
        source_symbol_id=[int]$SymbolId
        source_name=$symbolName
        canonical_type=$canonicalType
        type_kind='NativeBuffer'
        abi_class='Aggregate'
        width_bits=128
        descriptor_size_bytes=16
        descriptor_alignment=8
        data_pointer_field_width_bytes=8
        byte_capacity_field_width_bytes=8
        pass_by_value=$false
        local_only=$true
        is_os_handle=$false
        storage_kind='StackLocal'
        memory_descriptor_variant_name=[string]$variant.Name
        memory_descriptor_template_capacity_bytes=[int]$variant.CapacityBytes
        memory_descriptor_template_element_count=[int]$variant.ElementCount
        element_type=$elementType
        element_width_bytes=[int]$element.WidthBytes
        element_alignment=[int]$element.Alignment
        access=[string]$request.access
        nullable=$false
        extent='fixed'
        capacity_bytes=$capacity
        element_count=$elementCount
        guard_bytes=16
        provenance='compiler_local'
        owner='caller_frame'
        lifetime='lexical_scope'
        borrow='synchronous_call'
        owner_scope_id=$scopeId
        owner_function_id=$functionId
        frame_id=$functionId
        planner_schema=[string]$Layout.schema
        planner_contract_version=[int]$Layout.contract_version
        planner_frame_base_offset=[int]$Layout.frame_base_offset
        planner_frame_end_offset=[int]$Layout.frame_end_offset
        planner_allocation_ordinal=[int]$allocation.ordinal
        descriptor_offset=[int]$allocation.descriptor_offset
        descriptor_pointer_offset=[int]$allocation.descriptor_pointer_offset
        descriptor_capacity_offset=[int]$allocation.descriptor_capacity_offset
        leading_guard_offset=[int]$allocation.leading_guard_offset
        payload_offset=[int]$allocation.payload_offset
        trailing_guard_offset=[int]$allocation.trailing_guard_offset
        storage_end_offset=[int]$allocation.storage_end_offset
        next_allocation_offset=[int]$allocation.next_allocation_offset
    }

    return [pscustomobject][ordered]@{
        Identity=$identity
        Variant=$variant
        Request=$request
        Allocation=$allocation
        Object=$objectRecord
    }
}

function New-SharnouNativeBufferLocalObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][object]$Layout,
        [Parameter(Mandatory=$true)][ValidateRange(1,2147483647)][int]$SymbolId
    )
    $binding = Get-SharnouNativeBufferModelBinding -Registry $Registry -Layout $Layout -SymbolId $SymbolId
    return $binding.Object
}

function Assert-SharnouNativeBufferModelField {
    param([object]$Actual,[object]$Expected,[string]$Field)
    if ($Expected -is [bool]) {
        if ($Actual -isnot [bool] -or [bool]$Actual -ne [bool]$Expected) {
            throw "NativeBuffer local object field '$Field' does not match the independently recomputed value."
        }
        return
    }
    if ($Expected -is [int] -or $Expected -is [long]) {
        $actualInteger = ConvertTo-SharnouNativeBufferModelInt64 -Value $Actual -Context "NativeBuffer object field '$Field'"
        if ($actualInteger -ne [long]$Expected) {
            throw "NativeBuffer local object field '$Field' does not match the independently recomputed value."
        }
        return
    }
    if ($Actual -isnot [string] -or [string]$Actual -cne [string]$Expected) {
        throw "NativeBuffer local object field '$Field' does not match the independently recomputed value."
    }
}

function Test-SharnouNativeBufferLocalObject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][object]$Layout,
        [Parameter(Mandatory=$true)][object]$Object
    )
    $expectedKeys = @(
        'schema','contract_version','object_id','source_symbol_id','source_name','canonical_type',
        'type_kind','abi_class','width_bits','descriptor_size_bytes','descriptor_alignment',
        'data_pointer_field_width_bytes','byte_capacity_field_width_bytes','pass_by_value',
        'local_only','is_os_handle','storage_kind','memory_descriptor_variant_name',
        'memory_descriptor_template_capacity_bytes','memory_descriptor_template_element_count',
        'element_type','element_width_bytes','element_alignment','access','nullable','extent',
        'capacity_bytes','element_count','guard_bytes','provenance','owner','lifetime','borrow',
        'owner_scope_id','owner_function_id','frame_id','planner_schema','planner_contract_version',
        'planner_frame_base_offset','planner_frame_end_offset','planner_allocation_ordinal',
        'descriptor_offset','descriptor_pointer_offset','descriptor_capacity_offset',
        'leading_guard_offset','payload_offset','trailing_guard_offset','storage_end_offset',
        'next_allocation_offset'
    )
    Assert-SharnouNativeBufferObjectKeys -Object $Object -Expected $expectedKeys -Context 'NativeBuffer local object'

    $symbolId = ConvertTo-SharnouNativeBufferModelInt64 -Value $Object.source_symbol_id -Context 'NativeBuffer source_symbol_id'
    if ($symbolId -lt 1 -or $symbolId -gt [int]::MaxValue) {
        throw 'NativeBuffer local object source_symbol_id is outside the compiler symbol-ID range.'
    }

    # Independent object verifier: bind from the validated input layout and the
    # canonical C1 registry, then compare every object field. No object field is
    # used to select its type, owner, access variant or offsets except symbol_id.
    $binding = Get-SharnouNativeBufferModelBinding -Registry $Registry -Layout $Layout -SymbolId ([int]$symbolId)
    foreach ($property in $binding.Object.PSObject.Properties) {
        $actualProperty = $Object.PSObject.Properties[$property.Name]
        if ($null -eq $actualProperty) {
            throw "NativeBuffer local object field '$($property.Name)' is missing."
        }
        Assert-SharnouNativeBufferModelField -Actual $actualProperty.Value -Expected $property.Value -Field $property.Name
    }
    return $true
}

Export-ModuleMember -Function @(
    'New-SharnouNativeBufferLocalObject',
    'Test-SharnouNativeBufferLocalObject'
)
