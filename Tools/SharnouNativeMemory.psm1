Set-StrictMode -Version Latest

$script:NativeMemoryElementTypes = @{
    U8  = @{ WidthBytes = 1; Alignment = 1; Signed = $false }
    I32 = @{ WidthBytes = 4; Alignment = 4; Signed = $true  }
}

function Assert-SharnouNativeMemoryKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object] $Object,
        [Parameter(Mandatory = $true)][string[]] $Expected,
        [Parameter(Mandatory = $true)][string] $Context
    )
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType]) {
        throw "$Context must be a JSON object."
    }
    $actual = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name })
    $expectedSorted = @($Expected | Sort-Object -CaseSensitive)
    $actualSorted = @($actual | Sort-Object -CaseSensitive)
    if (($actualSorted -join '|') -cne ($expectedSorted -join '|')) {
        throw "$Context contains missing or unknown properties."
    }
}

function Assert-SharnouNativeMemoryJsonNoDuplicateKeys {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object] $Element,[string] $Path = '
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $Provenance,
        [Parameter(Mandatory = $true)][string] $Owner,
        [Parameter(Mandatory = $true)][string] $Lifetime,
        [Parameter(Mandatory = $true)][string] $Borrow,
        [Parameter(Mandatory = $true)][string] $Context
    )
    switch -CaseSensitive ($Provenance) {
        'compiler_local' {
            if ($Owner -cne 'caller_frame' -or $Lifetime -cne 'lexical_scope' -or $Borrow -cne 'synchronous_call') {
                throw "$Context compiler_local provenance requires caller_frame / lexical_scope / synchronous_call."
            }
        }
        'module_static' {
            if ($Owner -cne 'compiler_module' -or $Lifetime -cne 'module_lifetime' -or $Borrow -cne 'synchronous_call') {
                throw "$Context module_static provenance requires compiler_module / module_lifetime / synchronous_call."
            }
        }
        'borrowed_parameter' {
            if ($Owner -cne 'caller' -or $Lifetime -cne 'call_borrowed' -or $Borrow -cne 'synchronous_call') {
                throw "$Context borrowed_parameter provenance requires caller / call_borrowed / synchronous_call."
            }
        }
        default { throw "$Context has unsupported provenance '$Provenance'." }
    }
}

function Get-SharnouNativeMemoryTypeDescriptor {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $TypeName,
        [Parameter(Mandatory = $true)][object] $Definition,
        [int] $MaximumBufferBytes = 4096,
        [int] $RequiredGuardBytes = 16
    )
    if ($MaximumBufferBytes -lt 1 -or $MaximumBufferBytes -gt 65536) {
        throw 'MaximumBufferBytes must be within 1..65536.'
    }
    if ($RequiredGuardBytes -ne 16) {
        throw 'A4-C.1 v1 fixes the guard extent at exactly 16 bytes.'
    }

    $kind = [string]$Definition.kind
    if ($kind -ceq 'native_pointer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','size','alignment','pointeeType','pointeeWidthBytes','pointeeAlignment',
            'access','nullable','provenance','owner','lifetime','borrow'
        ) -Context "Native pointer '$TypeName'"

        $pointee = [string]$Definition.pointeeType
        if ($pointee -cnotin @('U8','I32')) {
            throw "Native pointer '$TypeName' uses unsupported or non-canonical pointee '$pointee'."
        }
        $element = $script:NativeMemoryElementTypes[$pointee]
        if ($Definition.size -isnot [int] -or [int]$Definition.size -ne 8) {
            throw "Native pointer '$TypeName' must occupy exactly eight bytes."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native pointer '$TypeName' must have eight-byte ABI alignment."
        }
        if ($Definition.pointeeWidthBytes -isnot [int] -or [int]$Definition.pointeeWidthBytes -ne $element.WidthBytes) {
            throw "Native pointer '$TypeName' has an incorrect pointee width."
        }
        if ($Definition.pointeeAlignment -isnot [int] -or [int]$Definition.pointeeAlignment -ne $element.Alignment) {
            throw "Native pointer '$TypeName' has an incorrect pointee alignment."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native pointer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool]) {
            throw "Native pointer '$TypeName' nullable must be a JSON boolean."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native pointer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativePointer<$pointee>"
            Kind = 'NativePointer'
            AbiClass = 'Pointer'
            WidthBits = 64
            SizeBytes = 8
            Alignment = 8
            PointeeType = $pointee
            PointeeWidthBytes = [int]$element.WidthBytes
            PointeeAlignment = [int]$element.Alignment
            Access = $access
            Nullable = [bool]$Definition.nullable
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $true
            IsOsHandle = $false
        }
    }

    if ($kind -ceq 'native_buffer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','descriptorSize','alignment','elementType','elementWidthBytes','access','nullable',
            'extent','capacityBytes','elementCount','provenance','owner','lifetime','borrow','guardBytes'
        ) -Context "Native buffer '$TypeName'"

        $elementType = [string]$Definition.elementType
        if ($elementType -cnotin @('U8','I32')) {
            throw "Native buffer '$TypeName' uses unsupported or non-canonical element type '$elementType'."
        }
        $element = $script:NativeMemoryElementTypes[$elementType]
        if ($Definition.descriptorSize -isnot [int] -or [int]$Definition.descriptorSize -ne 16) {
            throw "Native buffer '$TypeName' must use the 16-byte pointer/byte-capacity descriptor."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native buffer '$TypeName' descriptor alignment must be eight bytes."
        }
        if ($Definition.elementWidthBytes -isnot [int] -or [int]$Definition.elementWidthBytes -ne $element.WidthBytes) {
            throw "Native buffer '$TypeName' has an incorrect element width."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native buffer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool] -or [bool]$Definition.nullable) {
            throw "Native buffer '$TypeName' must be non-null in A4-C.1 v1."
        }
        if ([string]$Definition.extent -cne 'fixed') {
            throw "Native buffer '$TypeName' must have a fixed compile-time extent."
        }
        if ($Definition.capacityBytes -isnot [int]) {
            throw "Native buffer '$TypeName' capacityBytes must be an integer."
        }
        if ([int]$Definition.capacityBytes -lt 1 -or [int]$Definition.capacityBytes -gt $MaximumBufferBytes) {
            throw "Native buffer '$TypeName' capacity is outside 1..$MaximumBufferBytes bytes."
        }
        if (([int]$Definition.capacityBytes % $element.WidthBytes) -ne 0) {
            throw "Native buffer '$TypeName' capacity is not a whole number of elements."
        }
        if ($Definition.elementCount -isnot [int] -or [int]$Definition.elementCount -lt 1) {
            throw "Native buffer '$TypeName' elementCount must be a positive integer."
        }
        if (([int]$Definition.elementCount * $element.WidthBytes) -ne [int]$Definition.capacityBytes) {
            throw "Native buffer '$TypeName' elementCount does not match capacityBytes."
        }
        if ($Definition.guardBytes -isnot [int] -or [int]$Definition.guardBytes -ne $RequiredGuardBytes) {
            throw "Native buffer '$TypeName' must reserve exactly $RequiredGuardBytes guard bytes."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native buffer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativeBuffer<$elementType>"
            Kind = 'NativeBuffer'
            AbiClass = 'Aggregate'
            WidthBits = 128
            DescriptorSizeBytes = 16
            Alignment = 8
            ElementType = $elementType
            ElementWidthBytes = [int]$element.WidthBytes
            Access = $access
            Nullable = $false
            Extent = 'Fixed'
            CapacityBytes = [int]$Definition.capacityBytes
            ElementCount = [int]$Definition.elementCount
            GuardBytes = [int]$Definition.guardBytes
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $false
            LocalOnly = $true
            IsOsHandle = $false
        }
    }

    throw "Unsupported native-memory descriptor kind '$kind' for '$TypeName'."
}

function Read-SharnouNativeMemoryManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Path)

    $fullPath = [IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Native-memory manifest is missing: $fullPath"
    }
    try {
        $strictUtf8 = [Text.UTF8Encoding]::new($false, $true)
        $raw = [IO.File]::ReadAllText($fullPath, $strictUtf8)
    } catch {
        throw "Native-memory manifest is not valid UTF-8: $($_.Exception.Message)"
    }
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'Native-memory manifest is empty.' }
    if ($raw[0] -eq [char]0xFEFF) { throw 'Native-memory manifest must not contain a UTF-8 BOM.' }
    if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'A4-C.1 strict JSON validation requires PowerShell Core 7 or later.' }

    $jsonDocument = $null
    try {
        $jsonDocument = [System.Text.Json.JsonDocument]::Parse($raw)
        Assert-SharnouNativeMemoryJsonNoDuplicateKeys -Element $jsonDocument.RootElement -Path '
    Assert-SharnouNativeMemoryKeys -Object $manifest -Expected @('schema','contractVersion','target','limits','types') -Context 'Native-memory manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory.v1' -or $manifest.contractVersion -isnot [int] -or [int]$manifest.contractVersion -ne 1) {
        throw 'Unsupported native-memory schema/version.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.target -Expected @('architecture','format','pointerSize') -Context 'Native-memory target'
    if ([string]$manifest.target.architecture -cne 'AMD64' -or [string]$manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSize -isnot [int] -or [int]$manifest.target.pointerSize -ne 8) {
        throw 'Native-memory manifest requires AMD64 PE32+ with eight-byte pointers.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.limits -Expected @('maximumBufferBytes','guardBytes','allowedElementTypes','allowedAccessModes') -Context 'Native-memory limits'
    if ($manifest.limits.maximumBufferBytes -isnot [int] -or [int]$manifest.limits.maximumBufferBytes -lt 1 -or [int]$manifest.limits.maximumBufferBytes -gt 65536) {
        throw 'Native-memory maximumBufferBytes is outside the supported policy bound.'
    }
    if ($manifest.limits.guardBytes -isnot [int] -or [int]$manifest.limits.guardBytes -ne 16) {
        throw 'Native-memory guardBytes must be exactly 16 in v1.'
    }
    $allowedElements = @($manifest.limits.allowedElementTypes | ForEach-Object { [string]$_ })
    if (($allowedElements -join '|') -cne 'U8|I32') {
        throw 'Native-memory element allow-list must be exactly U8|I32.'
    }
    $allowedAccess = @($manifest.limits.allowedAccessModes | ForEach-Object { [string]$_ })
    if (($allowedAccess -join '|') -cne 'read_only|write_only|read_write') {
        throw 'Native-memory access allow-list is invalid.'
    }
    if ($null -eq $manifest.types) { throw 'Native-memory manifest has no types object.' }
    $typeEntries = @($manifest.types.PSObject.Properties)
    if ($typeEntries.Count -ne 5) { throw 'Native-memory v1 manifest must contain exactly five reviewed descriptors.' }

    $descriptors = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $typeEntries) {
        $descriptors.Add((Get-SharnouNativeMemoryTypeDescriptor -TypeName ([string]$entry.Name) -Definition $entry.Value -MaximumBufferBytes ([int]$manifest.limits.maximumBufferBytes) -RequiredGuardBytes ([int]$manifest.limits.guardBytes)))
    }
    return [pscustomobject][ordered]@{
        Manifest = $manifest
        Descriptors = $descriptors.ToArray()
        MaximumBufferBytes = [int]$manifest.limits.maximumBufferBytes
        GuardBytes = [int]$manifest.limits.guardBytes
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeMemoryKeys',
    'Get-SharnouNativeMemoryTypeDescriptor',
    'Read-SharnouNativeMemoryManifest'
)
)

    $kind = [string]$Element.ValueKind
    if ($kind -ceq 'Object') {
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $names.Add([string]$property.Name)) {
                throw "Native-memory JSON contains duplicate property '$($property.Name)' at $Path."
            }
            Assert-SharnouNativeMemoryJsonNoDuplicateKeys -Element $property.Value -Path ($Path + '.' + [string]$property.Name)
        }
    } elseif ($kind -ceq 'Array') {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Assert-SharnouNativeMemoryJsonNoDuplicateKeys -Element $item -Path ($Path + '[' + [string]$index + ']')
            $index++
        }
    }
}

function Assert-SharnouNativeMemoryProvenance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $Provenance,
        [Parameter(Mandatory = $true)][string] $Owner,
        [Parameter(Mandatory = $true)][string] $Lifetime,
        [Parameter(Mandatory = $true)][string] $Borrow,
        [Parameter(Mandatory = $true)][string] $Context
    )
    switch -CaseSensitive ($Provenance) {
        'compiler_local' {
            if ($Owner -cne 'caller_frame' -or $Lifetime -cne 'lexical_scope' -or $Borrow -cne 'synchronous_call') {
                throw "$Context compiler_local provenance requires caller_frame / lexical_scope / synchronous_call."
            }
        }
        'module_static' {
            if ($Owner -cne 'compiler_module' -or $Lifetime -cne 'module_lifetime' -or $Borrow -cne 'synchronous_call') {
                throw "$Context module_static provenance requires compiler_module / module_lifetime / synchronous_call."
            }
        }
        'borrowed_parameter' {
            if ($Owner -cne 'caller' -or $Lifetime -cne 'call_borrowed' -or $Borrow -cne 'synchronous_call') {
                throw "$Context borrowed_parameter provenance requires caller / call_borrowed / synchronous_call."
            }
        }
        default { throw "$Context has unsupported provenance '$Provenance'." }
    }
}

function Get-SharnouNativeMemoryTypeDescriptor {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $TypeName,
        [Parameter(Mandatory = $true)][object] $Definition,
        [int] $MaximumBufferBytes = 4096,
        [int] $RequiredGuardBytes = 16
    )
    if ($MaximumBufferBytes -lt 1 -or $MaximumBufferBytes -gt 65536) {
        throw 'MaximumBufferBytes must be within 1..65536.'
    }
    if ($RequiredGuardBytes -ne 16) {
        throw 'A4-C.1 v1 fixes the guard extent at exactly 16 bytes.'
    }

    $kind = [string]$Definition.kind
    if ($kind -ceq 'native_pointer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','size','alignment','pointeeType','pointeeWidthBytes','pointeeAlignment',
            'access','nullable','provenance','owner','lifetime','borrow'
        ) -Context "Native pointer '$TypeName'"

        $pointee = [string]$Definition.pointeeType
        if ($pointee -cnotin @('U8','I32')) {
            throw "Native pointer '$TypeName' uses unsupported or non-canonical pointee '$pointee'."
        }
        $element = $script:NativeMemoryElementTypes[$pointee]
        if ($Definition.size -isnot [int] -or [int]$Definition.size -ne 8) {
            throw "Native pointer '$TypeName' must occupy exactly eight bytes."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native pointer '$TypeName' must have eight-byte ABI alignment."
        }
        if ($Definition.pointeeWidthBytes -isnot [int] -or [int]$Definition.pointeeWidthBytes -ne $element.WidthBytes) {
            throw "Native pointer '$TypeName' has an incorrect pointee width."
        }
        if ($Definition.pointeeAlignment -isnot [int] -or [int]$Definition.pointeeAlignment -ne $element.Alignment) {
            throw "Native pointer '$TypeName' has an incorrect pointee alignment."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native pointer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool]) {
            throw "Native pointer '$TypeName' nullable must be a JSON boolean."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native pointer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativePointer<$pointee>"
            Kind = 'NativePointer'
            AbiClass = 'Pointer'
            WidthBits = 64
            SizeBytes = 8
            Alignment = 8
            PointeeType = $pointee
            PointeeWidthBytes = [int]$element.WidthBytes
            PointeeAlignment = [int]$element.Alignment
            Access = $access
            Nullable = [bool]$Definition.nullable
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $true
            IsOsHandle = $false
        }
    }

    if ($kind -ceq 'native_buffer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','descriptorSize','alignment','elementType','elementWidthBytes','access','nullable',
            'extent','capacityBytes','elementCount','provenance','owner','lifetime','borrow','guardBytes'
        ) -Context "Native buffer '$TypeName'"

        $elementType = [string]$Definition.elementType
        if ($elementType -cnotin @('U8','I32')) {
            throw "Native buffer '$TypeName' uses unsupported or non-canonical element type '$elementType'."
        }
        $element = $script:NativeMemoryElementTypes[$elementType]
        if ($Definition.descriptorSize -isnot [int] -or [int]$Definition.descriptorSize -ne 16) {
            throw "Native buffer '$TypeName' must use the 16-byte pointer/byte-capacity descriptor."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native buffer '$TypeName' descriptor alignment must be eight bytes."
        }
        if ($Definition.elementWidthBytes -isnot [int] -or [int]$Definition.elementWidthBytes -ne $element.WidthBytes) {
            throw "Native buffer '$TypeName' has an incorrect element width."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native buffer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool] -or [bool]$Definition.nullable) {
            throw "Native buffer '$TypeName' must be non-null in A4-C.1 v1."
        }
        if ([string]$Definition.extent -cne 'fixed') {
            throw "Native buffer '$TypeName' must have a fixed compile-time extent."
        }
        if ($Definition.capacityBytes -isnot [int]) {
            throw "Native buffer '$TypeName' capacityBytes must be an integer."
        }
        if ([int]$Definition.capacityBytes -lt 1 -or [int]$Definition.capacityBytes -gt $MaximumBufferBytes) {
            throw "Native buffer '$TypeName' capacity is outside 1..$MaximumBufferBytes bytes."
        }
        if (([int]$Definition.capacityBytes % $element.WidthBytes) -ne 0) {
            throw "Native buffer '$TypeName' capacity is not a whole number of elements."
        }
        if ($Definition.elementCount -isnot [int] -or [int]$Definition.elementCount -lt 1) {
            throw "Native buffer '$TypeName' elementCount must be a positive integer."
        }
        if (([int]$Definition.elementCount * $element.WidthBytes) -ne [int]$Definition.capacityBytes) {
            throw "Native buffer '$TypeName' elementCount does not match capacityBytes."
        }
        if ($Definition.guardBytes -isnot [int] -or [int]$Definition.guardBytes -ne $RequiredGuardBytes) {
            throw "Native buffer '$TypeName' must reserve exactly $RequiredGuardBytes guard bytes."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native buffer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativeBuffer<$elementType>"
            Kind = 'NativeBuffer'
            AbiClass = 'Aggregate'
            WidthBits = 128
            DescriptorSizeBytes = 16
            Alignment = 8
            ElementType = $elementType
            ElementWidthBytes = [int]$element.WidthBytes
            Access = $access
            Nullable = $false
            Extent = 'Fixed'
            CapacityBytes = [int]$Definition.capacityBytes
            ElementCount = [int]$Definition.elementCount
            GuardBytes = [int]$Definition.guardBytes
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $false
            LocalOnly = $true
            IsOsHandle = $false
        }
    }

    throw "Unsupported native-memory descriptor kind '$kind' for '$TypeName'."
}

function Read-SharnouNativeMemoryManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Path)

    $fullPath = [IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Native-memory manifest is missing: $fullPath"
    }
    $raw = [IO.File]::ReadAllText($fullPath, [Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'Native-memory manifest is empty.' }
    if ($raw[0] -eq [char]0xFEFF) { throw 'Native-memory manifest must not contain a UTF-8 BOM.' }

    try {
        $manifest = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    } catch {
        throw "Native-memory manifest JSON is invalid: $($_.Exception.Message)"
    }

    Assert-SharnouNativeMemoryKeys -Object $manifest -Expected @('schema','contractVersion','target','limits','types') -Context 'Native-memory manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory.v1' -or $manifest.contractVersion -isnot [int] -or [int]$manifest.contractVersion -ne 1) {
        throw 'Unsupported native-memory schema/version.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.target -Expected @('architecture','format','pointerSize') -Context 'Native-memory target'
    if ([string]$manifest.target.architecture -cne 'AMD64' -or [string]$manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSize -isnot [int] -or [int]$manifest.target.pointerSize -ne 8) {
        throw 'Native-memory manifest requires AMD64 PE32+ with eight-byte pointers.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.limits -Expected @('maximumBufferBytes','guardBytes','allowedElementTypes','allowedAccessModes') -Context 'Native-memory limits'
    if ($manifest.limits.maximumBufferBytes -isnot [int] -or [int]$manifest.limits.maximumBufferBytes -lt 1 -or [int]$manifest.limits.maximumBufferBytes -gt 65536) {
        throw 'Native-memory maximumBufferBytes is outside the supported policy bound.'
    }
    if ($manifest.limits.guardBytes -isnot [int] -or [int]$manifest.limits.guardBytes -ne 16) {
        throw 'Native-memory guardBytes must be exactly 16 in v1.'
    }
    $allowedElements = @($manifest.limits.allowedElementTypes | ForEach-Object { [string]$_ })
    if (($allowedElements -join '|') -cne 'U8|I32') {
        throw 'Native-memory element allow-list must be exactly U8|I32.'
    }
    $allowedAccess = @($manifest.limits.allowedAccessModes | ForEach-Object { [string]$_ })
    if (($allowedAccess -join '|') -cne 'read_only|write_only|read_write') {
        throw 'Native-memory access allow-list is invalid.'
    }
    if ($null -eq $manifest.types) { throw 'Native-memory manifest has no types object.' }
    $typeEntries = @($manifest.types.PSObject.Properties)
    if ($typeEntries.Count -ne 5) { throw 'Native-memory v1 manifest must contain exactly five reviewed descriptors.' }

    $descriptors = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $typeEntries) {
        $descriptors.Add((Get-SharnouNativeMemoryTypeDescriptor -TypeName ([string]$entry.Name) -Definition $entry.Value -MaximumBufferBytes ([int]$manifest.limits.maximumBufferBytes) -RequiredGuardBytes ([int]$manifest.limits.guardBytes)))
    }
    return [pscustomobject][ordered]@{
        Manifest = $manifest
        Descriptors = $descriptors.ToArray()
        MaximumBufferBytes = [int]$manifest.limits.maximumBufferBytes
        GuardBytes = [int]$manifest.limits.guardBytes
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeMemoryKeys',
    'Get-SharnouNativeMemoryTypeDescriptor',
    'Read-SharnouNativeMemoryManifest'
)

    } catch {
        throw "Native-memory manifest JSON/duplicate-key validation failed: $($_.Exception.Message)"
    } finally {
        if ($null -ne $jsonDocument) { $jsonDocument.Dispose() }
    }

    try {
        $manifest = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    } catch {
        throw "Native-memory manifest JSON is invalid: $($_.Exception.Message)"
    }

    Assert-SharnouNativeMemoryKeys -Object $manifest -Expected @('schema','contractVersion','target','limits','types') -Context 'Native-memory manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory.v1' -or $manifest.contractVersion -isnot [int] -or [int]$manifest.contractVersion -ne 1) {
        throw 'Unsupported native-memory schema/version.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.target -Expected @('architecture','format','pointerSize') -Context 'Native-memory target'
    if ([string]$manifest.target.architecture -cne 'AMD64' -or [string]$manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSize -isnot [int] -or [int]$manifest.target.pointerSize -ne 8) {
        throw 'Native-memory manifest requires AMD64 PE32+ with eight-byte pointers.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.limits -Expected @('maximumBufferBytes','guardBytes','allowedElementTypes','allowedAccessModes') -Context 'Native-memory limits'
    if ($manifest.limits.maximumBufferBytes -isnot [int] -or [int]$manifest.limits.maximumBufferBytes -lt 1 -or [int]$manifest.limits.maximumBufferBytes -gt 65536) {
        throw 'Native-memory maximumBufferBytes is outside the supported policy bound.'
    }
    if ($manifest.limits.guardBytes -isnot [int] -or [int]$manifest.limits.guardBytes -ne 16) {
        throw 'Native-memory guardBytes must be exactly 16 in v1.'
    }
    $allowedElements = @($manifest.limits.allowedElementTypes | ForEach-Object { [string]$_ })
    if (($allowedElements -join '|') -cne 'U8|I32') {
        throw 'Native-memory element allow-list must be exactly U8|I32.'
    }
    $allowedAccess = @($manifest.limits.allowedAccessModes | ForEach-Object { [string]$_ })
    if (($allowedAccess -join '|') -cne 'read_only|write_only|read_write') {
        throw 'Native-memory access allow-list is invalid.'
    }
    if ($null -eq $manifest.types) { throw 'Native-memory manifest has no types object.' }
    $typeEntries = @($manifest.types.PSObject.Properties)
    if ($typeEntries.Count -ne 5) { throw 'Native-memory v1 manifest must contain exactly five reviewed descriptors.' }

    $descriptors = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $typeEntries) {
        $descriptors.Add((Get-SharnouNativeMemoryTypeDescriptor -TypeName ([string]$entry.Name) -Definition $entry.Value -MaximumBufferBytes ([int]$manifest.limits.maximumBufferBytes) -RequiredGuardBytes ([int]$manifest.limits.guardBytes)))
    }
    return [pscustomobject][ordered]@{
        Manifest = $manifest
        Descriptors = $descriptors.ToArray()
        MaximumBufferBytes = [int]$manifest.limits.maximumBufferBytes
        GuardBytes = [int]$manifest.limits.guardBytes
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeMemoryKeys',
    'Get-SharnouNativeMemoryTypeDescriptor',
    'Read-SharnouNativeMemoryManifest'
)
)

    $kind = [string]$Element.ValueKind
    if ($kind -ceq 'Object') {
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $names.Add([string]$property.Name)) {
                throw "Native-memory JSON contains duplicate property '$($property.Name)' at $Path."
            }
            Assert-SharnouNativeMemoryJsonNoDuplicateKeys -Element $property.Value -Path ($Path + '.' + [string]$property.Name)
        }
    } elseif ($kind -ceq 'Array') {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Assert-SharnouNativeMemoryJsonNoDuplicateKeys -Element $item -Path ($Path + '[' + [string]$index + ']')
            $index++
        }
    }
}

function Assert-SharnouNativeMemoryProvenance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $Provenance,
        [Parameter(Mandatory = $true)][string] $Owner,
        [Parameter(Mandatory = $true)][string] $Lifetime,
        [Parameter(Mandatory = $true)][string] $Borrow,
        [Parameter(Mandatory = $true)][string] $Context
    )
    switch -CaseSensitive ($Provenance) {
        'compiler_local' {
            if ($Owner -cne 'caller_frame' -or $Lifetime -cne 'lexical_scope' -or $Borrow -cne 'synchronous_call') {
                throw "$Context compiler_local provenance requires caller_frame / lexical_scope / synchronous_call."
            }
        }
        'module_static' {
            if ($Owner -cne 'compiler_module' -or $Lifetime -cne 'module_lifetime' -or $Borrow -cne 'synchronous_call') {
                throw "$Context module_static provenance requires compiler_module / module_lifetime / synchronous_call."
            }
        }
        'borrowed_parameter' {
            if ($Owner -cne 'caller' -or $Lifetime -cne 'call_borrowed' -or $Borrow -cne 'synchronous_call') {
                throw "$Context borrowed_parameter provenance requires caller / call_borrowed / synchronous_call."
            }
        }
        default { throw "$Context has unsupported provenance '$Provenance'." }
    }
}

function Get-SharnouNativeMemoryTypeDescriptor {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $TypeName,
        [Parameter(Mandatory = $true)][object] $Definition,
        [int] $MaximumBufferBytes = 4096,
        [int] $RequiredGuardBytes = 16
    )
    if ($MaximumBufferBytes -lt 1 -or $MaximumBufferBytes -gt 65536) {
        throw 'MaximumBufferBytes must be within 1..65536.'
    }
    if ($RequiredGuardBytes -ne 16) {
        throw 'A4-C.1 v1 fixes the guard extent at exactly 16 bytes.'
    }

    $kind = [string]$Definition.kind
    if ($kind -ceq 'native_pointer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','size','alignment','pointeeType','pointeeWidthBytes','pointeeAlignment',
            'access','nullable','provenance','owner','lifetime','borrow'
        ) -Context "Native pointer '$TypeName'"

        $pointee = [string]$Definition.pointeeType
        if ($pointee -cnotin @('U8','I32')) {
            throw "Native pointer '$TypeName' uses unsupported or non-canonical pointee '$pointee'."
        }
        $element = $script:NativeMemoryElementTypes[$pointee]
        if ($Definition.size -isnot [int] -or [int]$Definition.size -ne 8) {
            throw "Native pointer '$TypeName' must occupy exactly eight bytes."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native pointer '$TypeName' must have eight-byte ABI alignment."
        }
        if ($Definition.pointeeWidthBytes -isnot [int] -or [int]$Definition.pointeeWidthBytes -ne $element.WidthBytes) {
            throw "Native pointer '$TypeName' has an incorrect pointee width."
        }
        if ($Definition.pointeeAlignment -isnot [int] -or [int]$Definition.pointeeAlignment -ne $element.Alignment) {
            throw "Native pointer '$TypeName' has an incorrect pointee alignment."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native pointer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool]) {
            throw "Native pointer '$TypeName' nullable must be a JSON boolean."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native pointer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativePointer<$pointee>"
            Kind = 'NativePointer'
            AbiClass = 'Pointer'
            WidthBits = 64
            SizeBytes = 8
            Alignment = 8
            PointeeType = $pointee
            PointeeWidthBytes = [int]$element.WidthBytes
            PointeeAlignment = [int]$element.Alignment
            Access = $access
            Nullable = [bool]$Definition.nullable
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $true
            IsOsHandle = $false
        }
    }

    if ($kind -ceq 'native_buffer') {
        Assert-SharnouNativeMemoryKeys -Object $Definition -Expected @(
            'kind','descriptorSize','alignment','elementType','elementWidthBytes','access','nullable',
            'extent','capacityBytes','elementCount','provenance','owner','lifetime','borrow','guardBytes'
        ) -Context "Native buffer '$TypeName'"

        $elementType = [string]$Definition.elementType
        if ($elementType -cnotin @('U8','I32')) {
            throw "Native buffer '$TypeName' uses unsupported or non-canonical element type '$elementType'."
        }
        $element = $script:NativeMemoryElementTypes[$elementType]
        if ($Definition.descriptorSize -isnot [int] -or [int]$Definition.descriptorSize -ne 16) {
            throw "Native buffer '$TypeName' must use the 16-byte pointer/byte-capacity descriptor."
        }
        if ($Definition.alignment -isnot [int] -or [int]$Definition.alignment -ne 8) {
            throw "Native buffer '$TypeName' descriptor alignment must be eight bytes."
        }
        if ($Definition.elementWidthBytes -isnot [int] -or [int]$Definition.elementWidthBytes -ne $element.WidthBytes) {
            throw "Native buffer '$TypeName' has an incorrect element width."
        }
        $access = [string]$Definition.access
        if ($access -cnotin @('read_only','write_only','read_write')) {
            throw "Native buffer '$TypeName' has unsupported access mode '$access'."
        }
        if ($Definition.nullable -isnot [bool] -or [bool]$Definition.nullable) {
            throw "Native buffer '$TypeName' must be non-null in A4-C.1 v1."
        }
        if ([string]$Definition.extent -cne 'fixed') {
            throw "Native buffer '$TypeName' must have a fixed compile-time extent."
        }
        if ($Definition.capacityBytes -isnot [int]) {
            throw "Native buffer '$TypeName' capacityBytes must be an integer."
        }
        if ([int]$Definition.capacityBytes -lt 1 -or [int]$Definition.capacityBytes -gt $MaximumBufferBytes) {
            throw "Native buffer '$TypeName' capacity is outside 1..$MaximumBufferBytes bytes."
        }
        if (([int]$Definition.capacityBytes % $element.WidthBytes) -ne 0) {
            throw "Native buffer '$TypeName' capacity is not a whole number of elements."
        }
        if ($Definition.elementCount -isnot [int] -or [int]$Definition.elementCount -lt 1) {
            throw "Native buffer '$TypeName' elementCount must be a positive integer."
        }
        if (([int]$Definition.elementCount * $element.WidthBytes) -ne [int]$Definition.capacityBytes) {
            throw "Native buffer '$TypeName' elementCount does not match capacityBytes."
        }
        if ($Definition.guardBytes -isnot [int] -or [int]$Definition.guardBytes -ne $RequiredGuardBytes) {
            throw "Native buffer '$TypeName' must reserve exactly $RequiredGuardBytes guard bytes."
        }
        $provenance = [string]$Definition.provenance
        $owner = [string]$Definition.owner
        $lifetime = [string]$Definition.lifetime
        $borrow = [string]$Definition.borrow
        Assert-SharnouNativeMemoryProvenance -Provenance $provenance -Owner $owner -Lifetime $lifetime -Borrow $borrow -Context "Native buffer '$TypeName'"

        return [pscustomobject][ordered]@{
            Name = $TypeName
            CanonicalType = "NativeBuffer<$elementType>"
            Kind = 'NativeBuffer'
            AbiClass = 'Aggregate'
            WidthBits = 128
            DescriptorSizeBytes = 16
            Alignment = 8
            ElementType = $elementType
            ElementWidthBytes = [int]$element.WidthBytes
            Access = $access
            Nullable = $false
            Extent = 'Fixed'
            CapacityBytes = [int]$Definition.capacityBytes
            ElementCount = [int]$Definition.elementCount
            GuardBytes = [int]$Definition.guardBytes
            Provenance = $provenance
            Owner = $owner
            Lifetime = $lifetime
            Borrow = $borrow
            Supported = $true
            PassByValue = $false
            LocalOnly = $true
            IsOsHandle = $false
        }
    }

    throw "Unsupported native-memory descriptor kind '$kind' for '$TypeName'."
}

function Read-SharnouNativeMemoryManifest {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $Path)

    $fullPath = [IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Native-memory manifest is missing: $fullPath"
    }
    $raw = [IO.File]::ReadAllText($fullPath, [Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { throw 'Native-memory manifest is empty.' }
    if ($raw[0] -eq [char]0xFEFF) { throw 'Native-memory manifest must not contain a UTF-8 BOM.' }

    try {
        $manifest = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    } catch {
        throw "Native-memory manifest JSON is invalid: $($_.Exception.Message)"
    }

    Assert-SharnouNativeMemoryKeys -Object $manifest -Expected @('schema','contractVersion','target','limits','types') -Context 'Native-memory manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory.v1' -or $manifest.contractVersion -isnot [int] -or [int]$manifest.contractVersion -ne 1) {
        throw 'Unsupported native-memory schema/version.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.target -Expected @('architecture','format','pointerSize') -Context 'Native-memory target'
    if ([string]$manifest.target.architecture -cne 'AMD64' -or [string]$manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSize -isnot [int] -or [int]$manifest.target.pointerSize -ne 8) {
        throw 'Native-memory manifest requires AMD64 PE32+ with eight-byte pointers.'
    }
    Assert-SharnouNativeMemoryKeys -Object $manifest.limits -Expected @('maximumBufferBytes','guardBytes','allowedElementTypes','allowedAccessModes') -Context 'Native-memory limits'
    if ($manifest.limits.maximumBufferBytes -isnot [int] -or [int]$manifest.limits.maximumBufferBytes -lt 1 -or [int]$manifest.limits.maximumBufferBytes -gt 65536) {
        throw 'Native-memory maximumBufferBytes is outside the supported policy bound.'
    }
    if ($manifest.limits.guardBytes -isnot [int] -or [int]$manifest.limits.guardBytes -ne 16) {
        throw 'Native-memory guardBytes must be exactly 16 in v1.'
    }
    $allowedElements = @($manifest.limits.allowedElementTypes | ForEach-Object { [string]$_ })
    if (($allowedElements -join '|') -cne 'U8|I32') {
        throw 'Native-memory element allow-list must be exactly U8|I32.'
    }
    $allowedAccess = @($manifest.limits.allowedAccessModes | ForEach-Object { [string]$_ })
    if (($allowedAccess -join '|') -cne 'read_only|write_only|read_write') {
        throw 'Native-memory access allow-list is invalid.'
    }
    if ($null -eq $manifest.types) { throw 'Native-memory manifest has no types object.' }
    $typeEntries = @($manifest.types.PSObject.Properties)
    if ($typeEntries.Count -ne 5) { throw 'Native-memory v1 manifest must contain exactly five reviewed descriptors.' }

    $descriptors = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $typeEntries) {
        $descriptors.Add((Get-SharnouNativeMemoryTypeDescriptor -TypeName ([string]$entry.Name) -Definition $entry.Value -MaximumBufferBytes ([int]$manifest.limits.maximumBufferBytes) -RequiredGuardBytes ([int]$manifest.limits.guardBytes)))
    }
    return [pscustomobject][ordered]@{
        Manifest = $manifest
        Descriptors = $descriptors.ToArray()
        MaximumBufferBytes = [int]$manifest.limits.maximumBufferBytes
        GuardBytes = [int]$manifest.limits.guardBytes
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeMemoryKeys',
    'Get-SharnouNativeMemoryTypeDescriptor',
    'Read-SharnouNativeMemoryManifest'
)
