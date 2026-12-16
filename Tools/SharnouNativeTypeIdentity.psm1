Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-SharnouNativeTypeKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Object,
        [Parameter(Mandatory=$true)][string[]]$Expected,
        [Parameter(Mandatory=$true)][string]$Context
    )
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType]) {
        throw "$Context must be a JSON object."
    }
    $actual = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name } | Sort-Object -CaseSensitive)
    $expectedSorted = @($Expected | Sort-Object -CaseSensitive)
    if (($actual -join '|') -cne ($expectedSorted -join '|')) {
        throw "$Context contains missing or unknown properties."
    }
}

function Assert-SharnouNativeMemoryProvenance {
    param([object]$Definition,[string]$Context)
    switch -CaseSensitive ([string]$Definition.provenance) {
        'compiler_local' {
            if ([string]$Definition.owner -cne 'caller_frame' -or [string]$Definition.lifetime -cne 'lexical_scope' -or [string]$Definition.borrow -cne 'synchronous_call') {
                throw "$Context compiler_local provenance requires caller_frame / lexical_scope / synchronous_call."
            }
        }
        'module_static' {
            if ([string]$Definition.owner -cne 'compiler_module' -or [string]$Definition.lifetime -cne 'module_lifetime' -or [string]$Definition.borrow -cne 'synchronous_call') {
                throw "$Context module_static provenance requires compiler_module / module_lifetime / synchronous_call."
            }
        }
        'borrowed_parameter' {
            if ([string]$Definition.owner -cne 'caller' -or [string]$Definition.lifetime -cne 'call_borrowed' -or [string]$Definition.borrow -cne 'synchronous_call') {
                throw "$Context borrowed_parameter provenance requires caller / call_borrowed / synchronous_call."
            }
        }
        default { throw "$Context has unsupported provenance." }
    }
}

function New-SharnouNativeTypeIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][string]$CanonicalType,
        [Parameter(Mandatory=$true)][string]$Kind,
        [Parameter(Mandatory=$true)][string]$AbiClass,
        [Parameter(Mandatory=$true)][int]$WidthBits,
        [Parameter(Mandatory=$true)][bool]$Signed,
        [Parameter(Mandatory=$true)][string]$Extension,
        [bool]$PassByValue = $true,
        [bool]$LocalOnly = $false,
        [object]$MemoryDescriptor = $null
    )
    return [pscustomobject][ordered]@{
        Name=$Name; CanonicalType=$CanonicalType; Kind=$Kind; AbiClass=$AbiClass
        WidthBits=$WidthBits; Signed=$Signed; Extension=$Extension; Supported=$true
        PassByValue=$PassByValue; LocalOnly=$LocalOnly
        IsOsHandle=($Kind -ceq 'Handle'); MemoryDescriptor=$MemoryDescriptor; MemoryDescriptorVariants=@($MemoryDescriptor); PermittedAccessModes=@()
    }
}

function Get-SharnouNativeTypeIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$TypeName
    )
    if (-not $Registry.Identities.ContainsKey([string]$TypeName)) {
        throw "Unknown Sharnou native type identity '$TypeName'."
    }
    return $Registry.Identities[[string]$TypeName]
}

function Get-SharnouNativeTypeIdentityWin64AbiTypeDescriptor {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$TypeName)
    $resolver = Get-Command -Name 'Get-SharnouWin64TypeDescriptor' -ErrorAction Stop
    return (& $resolver -TypeName $TypeName)
}

function Get-SharnouNativeTypeIdentityWin64CallPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Signature,
        [Parameter(Mandatory=$true)][int]$ArgumentCount
    )
    # The ABI planner is imported by this module when the identity registry is
    # built. Invoke it in the same module session state to preserve its exports.
    $planner = Get-Command -Name 'Get-SharnouWin64CallPlan' -ErrorAction Stop
    return (& $planner -Signature $Signature -ArgumentCount $ArgumentCount)
}

function Assert-SharnouNativeMemorySignatureArgumentTypes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Signature,
        [Parameter(Mandatory=$true)][string[]]$ArgumentTypes
    )
    if ($ArgumentTypes.Count -ne $Signature.ParameterCount) {
        throw "Native memory signature '$($Signature.Module)!$($Signature.Symbol)' expects $($Signature.ParameterCount) argument(s), received $($ArgumentTypes.Count)."
    }
    for ($i=0; $i -lt $ArgumentTypes.Count; $i++) {
        if ([string]$ArgumentTypes[$i] -cne [string]$Signature.Parameters[$i].Type) {
            throw "Argument $($i+1) of '$($Signature.Module)!$($Signature.Symbol)' must be '$($Signature.Parameters[$i].Type)', not '$($ArgumentTypes[$i])'."
        }
    }
    return $true
}

function Resolve-SharnouNativeMemorySignature {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Module,
        [Parameter(Mandatory=$true)][string]$Symbol
    )
    $key = $Module + '!' + $Symbol
    if (-not $Registry.Signatures.ContainsKey($key)) {
        throw "Unregistered Sharnou native-memory signature '$key'."
    }
    return $Registry.Signatures[$key]
}

function Get-SharnouNativeMemoryDescriptorV1 {
    param([string]$TypeName,[object]$Definition,[int]$MaximumBufferBytes,[int]$GuardBytes)
    $elements = @{ U8=@{Width=1;Alignment=1}; I32=@{Width=4;Alignment=4} }
    if ([string]$Definition.kind -ceq 'native_pointer') {
        Assert-SharnouNativeTypeKeys $Definition @('kind','size','alignment','pointeeType','pointeeWidthBytes','pointeeAlignment','access','nullable','provenance','owner','lifetime','borrow') "Native pointer '$TypeName'"
        $p = [string]$Definition.pointeeType
        if (-not $elements.ContainsKey($p)) { throw "Unsupported native pointer pointee '$p'." }
        $e = $elements[$p]
        if ([int]$Definition.size -ne 8 -or [int]$Definition.alignment -ne 8) { throw "Native pointer '$TypeName' must be 64-bit and eight-byte aligned." }
        if ([int]$Definition.pointeeWidthBytes -ne $e.Width -or [int]$Definition.pointeeAlignment -ne $e.Alignment) { throw "Native pointer '$TypeName' pointee width/alignment mismatch." }
        if ([string]$Definition.access -notin @('read_only','write_only','read_write')) { throw "Unsupported access mode for '$TypeName'." }
        if ($Definition.nullable -isnot [bool]) { throw "Native pointer '$TypeName' nullability must be boolean." }
        Assert-SharnouNativeMemoryProvenance $Definition "Native pointer '$TypeName'"
        return [pscustomobject][ordered]@{
            Name=$TypeName; CanonicalType="NativePointer<$p>"; Kind='NativePointer'
            AbiClass='Pointer'; WidthBits=64; SizeBytes=8; Alignment=8
            PointeeType=$p; PointeeWidthBytes=$e.Width; PointeeAlignment=$e.Alignment
            Access=[string]$Definition.access; Nullable=[bool]$Definition.nullable
            Provenance=[string]$Definition.provenance; Owner=[string]$Definition.owner
            Lifetime=[string]$Definition.lifetime; Borrow=[string]$Definition.borrow
            Supported=$true; PassByValue=$true; IsOsHandle=$false; Signed=$false; Extension='None'
        }
    }
    if ([string]$Definition.kind -ceq 'native_buffer') {
        Assert-SharnouNativeTypeKeys $Definition @('kind','descriptorSize','alignment','elementType','elementWidthBytes','access','nullable','extent','capacityBytes','elementCount','provenance','owner','lifetime','borrow','guardBytes') "Native buffer '$TypeName'"
        $eType = [string]$Definition.elementType
        if (-not $elements.ContainsKey($eType)) { throw "Unsupported native buffer element type '$eType'." }
        $e = $elements[$eType]
        if ([int]$Definition.descriptorSize -ne 16 -or [int]$Definition.alignment -ne 8) { throw "Native buffer '$TypeName' must be a 16-byte local descriptor aligned to eight bytes." }
        if ([int]$Definition.elementWidthBytes -ne $e.Width) { throw "Native buffer '$TypeName' has incorrect element width." }
        if ([string]$Definition.access -notin @('read_only','write_only','read_write')) { throw "Unsupported buffer access mode for '$TypeName'." }
        if ($Definition.nullable -isnot [bool] -or [bool]$Definition.nullable) { throw "Native buffer '$TypeName' must be non-null." }
        if ([string]$Definition.extent -cne 'fixed') { throw "Native buffer '$TypeName' requires a fixed extent." }
        $capacity = [long]$Definition.capacityBytes
        if ($capacity -lt 1 -or $capacity -gt $MaximumBufferBytes -or ($capacity % $e.Width) -ne 0) { throw "Native buffer '$TypeName' has invalid bounded capacity." }
        $count = [long]$Definition.elementCount
        $expectedCount = [long]($capacity / [long]$e.Width)
        if ($count -lt 1 -or $count -ne $expectedCount) { throw "Native buffer '$TypeName' has invalid element count." }
        if ([int]$Definition.guardBytes -ne $GuardBytes) { throw "Native buffer '$TypeName' guard size mismatch." }
        Assert-SharnouNativeMemoryProvenance $Definition "Native buffer '$TypeName'"
        return [pscustomobject][ordered]@{
            Name=$TypeName; CanonicalType="NativeBuffer<$eType>"; Kind='NativeBuffer'
            AbiClass='Aggregate'; WidthBits=128; DescriptorSizeBytes=16; Alignment=8
            ElementType=$eType; ElementWidthBytes=$e.Width; Access=[string]$Definition.access
            Nullable=$false; CapacityBytes=[int]$capacity; ElementCount=[int]$count; GuardBytes=$GuardBytes
            Provenance=[string]$Definition.provenance; Owner=[string]$Definition.owner
            Lifetime=[string]$Definition.lifetime; Borrow=[string]$Definition.borrow
            Supported=$true; PassByValue=$false; LocalOnly=$true; IsOsHandle=$false
            Signed=$false; Extension='Rejected'
        }
    }
    throw "Unsupported native memory descriptor kind for '$TypeName'."
}

function Read-SharnouNativeTypeIdentityRegistry {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$RepositoryRoot)

    $root = [IO.Path]::GetFullPath($RepositoryRoot)
    $abiPath = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
    $memoryManifestPath = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
    $signatureManifestPath = Join-Path $root 'Manifests\Win64NativeMemorySignatures.v1.json'
    foreach ($required in @($abiPath,$memoryManifestPath,$signatureManifestPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required native type input is missing: $required" }
    }
    Import-Module -Name $abiPath -Force -ErrorAction Stop

    $memoryRaw = [IO.File]::ReadAllText($memoryManifestPath,[Text.UTF8Encoding]::new($false,$true))
    if ([string]::IsNullOrWhiteSpace($memoryRaw) -or $memoryRaw[0] -eq [char]0xFEFF) { throw 'Native memory manifest must be nonempty UTF-8 without BOM.' }
    $memoryManifest = ConvertFrom-Json -InputObject $memoryRaw -ErrorAction Stop
    Assert-SharnouNativeTypeKeys $memoryManifest @('schema','contractVersion','target','limits','types') 'Native memory manifest'
    if ([string]$memoryManifest.schema -cne 'sharnou.native.win64-memory.v1' -or [int]$memoryManifest.contractVersion -ne 1) { throw 'Unsupported native memory manifest schema/version.' }
    Assert-SharnouNativeTypeKeys $memoryManifest.target @('architecture','format','pointerSize') 'Native memory target'
    if ($memoryManifest.target.architecture -cne 'AMD64' -or $memoryManifest.target.format -cne 'PE32+' -or [int]$memoryManifest.target.pointerSize -ne 8) { throw 'Native memory manifest requires AMD64 PE32+.' }
    Assert-SharnouNativeTypeKeys $memoryManifest.limits @('maximumBufferBytes','guardBytes','allowedElementTypes','allowedAccessModes') 'Native memory limits'
    if ([int]$memoryManifest.limits.maximumBufferBytes -ne 4096 -or [int]$memoryManifest.limits.guardBytes -ne 16) { throw 'Native memory v1 maximum capacity must be 4096 bytes with a 16-byte guard.' }
    if ((@($memoryManifest.limits.allowedElementTypes | ForEach-Object { [string]$_ }) -join '|') -cne 'U8|I32') { throw 'Native memory element allow-list must be exactly U8|I32.' }
    if ((@($memoryManifest.limits.allowedAccessModes | ForEach-Object { [string]$_ }) -join '|') -cne 'read_only|write_only|read_write') { throw 'Native memory access allow-list is invalid.' }
    $expectedTypeNames = @('NativePointerU8ReadOnly','NativePointerI32ReadWrite','NativeBufferU8ReadOnly16','NativeBufferU8WriteOnly16','NativeBufferI32ReadWrite4')
    Assert-SharnouNativeTypeKeys $memoryManifest.types $expectedTypeNames 'Native memory type inventory'
    $nativeDescriptors = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in $memoryManifest.types.PSObject.Properties) {
        $nativeDescriptors.Add((Get-SharnouNativeMemoryDescriptorV1 -TypeName ([string]$entry.Name) -Definition $entry.Value -MaximumBufferBytes 4096 -GuardBytes 16))
    }

    $identities = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $identities.Add('Integer',(New-SharnouNativeTypeIdentity -Name 'Integer' -CanonicalType 'I32' -Kind 'Scalar' -AbiClass 'Integer' -WidthBits 32 -Signed $true -Extension 'SignExtend'))
    $identities.Add('String',(New-SharnouNativeTypeIdentity -Name 'String' -CanonicalType 'String' -Kind 'StringPair' -AbiClass 'StringPair' -WidthBits 128 -Signed $false -Extension 'None' -PassByValue $false -LocalOnly $true))
    $identities.Add('Handle',(New-SharnouNativeTypeIdentity -Name 'Handle' -CanonicalType 'HANDLE' -Kind 'Handle' -AbiClass 'Pointer' -WidthBits 64 -Signed $false -Extension 'None'))
    foreach ($descriptor in $nativeDescriptors) {
        $typeName = [string]$descriptor.CanonicalType
        if ($descriptor.Kind -ceq 'NativePointer') {
            $identity = New-SharnouNativeTypeIdentity -Name $typeName -CanonicalType $typeName -Kind 'NativePointer' -AbiClass 'Pointer' -WidthBits 64 -Signed $false -Extension 'None' -MemoryDescriptor $descriptor
            if ($identities.ContainsKey($typeName)) { throw "Duplicate Sharnou native pointer identity '$typeName'." }
            $identities.Add($typeName,$identity)
        } else {
            # Multiple manifest descriptors may be policy variants of the same
            # canonical local-only buffer type (for example read-only and write-only).
            if ($identities.ContainsKey($typeName)) {
                $existing = $identities[$typeName]
                if ($existing.Kind -cne 'NativeBuffer' -or $existing.PassByValue -or -not $existing.LocalOnly) {
                    throw "Conflicting Sharnou native type identity '$typeName'."
                }
                $existing.MemoryDescriptorVariants = @($existing.MemoryDescriptorVariants) + @($descriptor)
                $existing.PermittedAccessModes = @($existing.MemoryDescriptorVariants | ForEach-Object { [string]$_.Access } | Sort-Object -Unique)
            } else {
                $identity = New-SharnouNativeTypeIdentity -Name $typeName -CanonicalType $typeName -Kind 'NativeBuffer' -AbiClass 'Aggregate' -WidthBits 128 -Signed $false -Extension 'Rejected' -PassByValue $false -LocalOnly $true -MemoryDescriptor $descriptor
                $identity.PermittedAccessModes = @([string]$descriptor.Access)
                $identities.Add($typeName,$identity)
            }
        }
    }

    $signatureRaw = [IO.File]::ReadAllText($signatureManifestPath,[Text.UTF8Encoding]::new($false,$true))
    if ([string]::IsNullOrWhiteSpace($signatureRaw) -or $signatureRaw[0] -eq [char]0xFEFF) { throw 'Native memory signature manifest must be nonempty UTF-8 without BOM.' }
    $manifest = ConvertFrom-Json -InputObject $signatureRaw -ErrorAction Stop
    Assert-SharnouNativeTypeKeys $manifest @('schema','contractVersion','target','callingConvention','allowedModules','signatures') 'Native memory signature manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory-signatures.v1' -or [int]$manifest.contractVersion -ne 1) { throw 'Unsupported native memory signature schema/version.' }
    Assert-SharnouNativeTypeKeys $manifest.target @('architecture','format','pointerSize') 'Native memory signature target'
    if ($manifest.target.architecture -cne 'AMD64' -or $manifest.target.format -cne 'PE32+' -or [int]$manifest.target.pointerSize -ne 8) { throw 'Native memory signature target must be AMD64 PE32+.' }
    if ([string]$manifest.callingConvention -cne 'MICROSOFT_X64_UNIFIED') { throw 'Native memory signature calling convention is unsupported.' }
    if ((@($manifest.allowedModules | ForEach-Object { [string]$_ }) -join '|') -cne 'SharnouNativeMemoryProbe.dll') { throw 'Native memory signature module allow-list is closed.' }
    if (@($manifest.signatures).Count -ne 4) { throw 'Native memory signature v1 requires exactly four entries.' }

    $expected = @{
        SharnouProbeReadU8 = @{ Alias='native_memory_probe_read_u8'; Types=@('NativePointer<U8>'); Descriptors=@('NativePointerU8ReadOnly'); Access=@('read_only'); Return='DWORD' }
        SharnouProbeReadI32 = @{ Alias='native_memory_probe_read_i32'; Types=@('NativePointer<I32>'); Descriptors=@('NativePointerI32ReadWrite'); Access=@('read_write'); Return='DWORD' }
        SharnouProbeReadU8Span = @{ Alias='native_memory_probe_read_u8_span'; Types=@('NativePointer<U8>','U64'); Descriptors=@('NativePointerU8ReadOnly',$null); Access=@('read_only',$null); Return='DWORD' }
        SharnouProbeWriteI32Span = @{ Alias='native_memory_probe_write_i32_span'; Types=@('NativePointer<I32>','U64'); Descriptors=@('NativePointerI32ReadWrite',$null); Access=@('read_write',$null); Return='DWORD' }
    }
    $signatures = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $seenSymbols = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $seenAliases = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($entry in $manifest.signatures) {
        Assert-SharnouNativeTypeKeys $entry @('module','symbol','alias','parameters','returnType','executionStatus') 'Native memory signature entry'
        if ([string]$entry.module -cne 'SharnouNativeMemoryProbe.dll' -or -not $expected.ContainsKey([string]$entry.symbol)) { throw "Unregistered native memory module/symbol '$($entry.module)!$($entry.symbol)'." }
        $rule = $expected[[string]$entry.symbol]
        if ([string]$entry.alias -cne $rule.Alias -or [string]$entry.returnType -cne $rule.Return -or [string]$entry.executionStatus -cne 'DESCRIPTOR_ONLY') { throw "Native memory signature '$($entry.symbol)' differs from its compiler-owned v1 declaration." }
        $parameters = @($entry.parameters)
        if ($parameters.Count -ne $rule.Types.Count) { throw "Native memory signature '$($entry.symbol)' has an incorrect parameter count." }
        $parameterDescriptors = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            if ($null -eq $rule.Descriptors[$i]) {
                Assert-SharnouNativeTypeKeys $parameter @('type','widthBits','signed') 'Native memory scalar length parameter'
                if ([string]$parameter.type -cne 'U64' -or [int]$parameter.widthBits -ne 64 -or [bool]$parameter.signed) { throw 'Native memory span length must be unsigned U64.' }
                $abi = Get-SharnouWin64TypeDescriptor -TypeName 'U64'
                $sourceType = 'U64'
            } else {
                Assert-SharnouNativeTypeKeys $parameter @('type','descriptor','access','nullable','borrow') 'Native memory pointer parameter'
                $typeIdentity = [string]$parameter.type
                if ($typeIdentity -cne [string]$rule.Types[$i] -or [string]$parameter.descriptor -cne [string]$rule.Descriptors[$i]) { throw "Native memory signature '$($entry.symbol)' has a wrong pointer identity/descriptor binding." }
                if (-not $identities.ContainsKey($typeIdentity)) { throw "Unknown native memory pointer identity '$typeIdentity'." }
                $identity = $identities[$typeIdentity]
                if ($identity.Kind -cne 'NativePointer' -or -not $identity.PassByValue -or $identity.WidthBits -ne 64 -or $identity.AbiClass -cne 'Pointer') { throw "Native memory signature '$($entry.symbol)' requires a distinct 64-bit NativePointer ABI argument." }
                $memoryDescriptor = $identity.MemoryDescriptor
                if ([string]$parameter.access -cne [string]$memoryDescriptor.Access -or [bool]$parameter.nullable -ne [bool]$memoryDescriptor.Nullable -or [string]$parameter.borrow -cne 'synchronous_call') { throw "Native memory signature '$($entry.symbol)' weakens access, nullability or synchronous-borrow policy." }
                $abi = $identity
                $sourceType = $typeIdentity
            }
            $parameterDescriptors.Add([pscustomobject][ordered]@{
                Ordinal=$i; Name="arg$i"; Type=$sourceType; CanonicalType=$sourceType
                TypeDescriptor=$abi; AbiClass=$abi.AbiClass; WidthBits=$abi.WidthBits; Signed=$abi.Signed
            })
        }
        if (-not $seenSymbols.Add([string]$entry.symbol) -or -not $seenAliases.Add([string]$entry.alias)) { throw 'Native memory symbols and aliases must be unique.' }
        $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$entry.returnType)
        if ($returnDescriptor.AbiClass -ne 'Integer' -or $returnDescriptor.WidthBits -ne 32) { throw "Native memory signature '$($entry.symbol)' must return 32-bit DWORD." }
        $signature = [pscustomobject][ordered]@{
            Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'; IsVariadic=$false
            Module=[string]$entry.module; Symbol=[string]$entry.symbol; Alias=[string]$entry.alias
            Parameters=$parameterDescriptors.ToArray(); ParameterCount=$parameterDescriptors.Count
            ReturnType='Integer'; ReturnCanonicalType=$returnDescriptor.CanonicalType
            ReturnWidthBits=$returnDescriptor.WidthBits; ReturnSigned=$returnDescriptor.Signed
            ReturnDescriptor=$returnDescriptor; ExecutionStatus='DESCRIPTOR_ONLY'
        }
        $signatures.Add(([string]$entry.module + '!' + [string]$entry.symbol),$signature)
    }
    foreach ($symbol in $expected.Keys) {
        if (-not $signatures.ContainsKey('SharnouNativeMemoryProbe.dll!' + $symbol)) { throw "Missing compiler-owned native memory signature '$symbol'." }
    }

    return [pscustomobject][ordered]@{
        Identities=$identities; MemoryManifest=$memoryManifest; MemoryDescriptors=$nativeDescriptors.ToArray()
        SignatureManifest=$manifest; Signatures=$signatures
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeTypeKeys',
    'Get-SharnouNativeTypeIdentity',
    'Get-SharnouNativeTypeIdentityWin64CallPlan',
    'Get-SharnouNativeTypeIdentityWin64AbiTypeDescriptor',
    'Read-SharnouNativeTypeIdentityRegistry',
    'Resolve-SharnouNativeMemorySignature',
    'Assert-SharnouNativeMemorySignatureArgumentTypes'
)
