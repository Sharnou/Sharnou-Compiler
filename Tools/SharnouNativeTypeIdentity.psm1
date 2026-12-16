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
        Name = $Name
        CanonicalType = $CanonicalType
        Kind = $Kind
        AbiClass = $AbiClass
        WidthBits = $WidthBits
        Signed = $Signed
        Extension = $Extension
        Supported = $true
        PassByValue = $PassByValue
        LocalOnly = $LocalOnly
        IsOsHandle = ($Kind -ceq 'Handle')
        MemoryDescriptor = $MemoryDescriptor
    }
}

function Get-SharnouNativeTypeIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$TypeName
    )
    $identity = $Registry.Identities[[string]$TypeName]
    if ($null -eq $identity) {
        throw "Unknown Sharnou native type identity '$TypeName'."
    }
    return $identity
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

function Read-SharnouNativeTypeIdentityRegistry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$RepositoryRoot
    )

    $root = [IO.Path]::GetFullPath($RepositoryRoot)
    $abiPath = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
    $memoryPath = Join-Path $root 'Tools\SharnouNativeMemory.psm1'
    $memoryManifestPath = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
    $signatureManifestPath = Join-Path $root 'Manifests\Win64NativeMemorySignatures.v1.json'
    foreach ($required in @($abiPath,$memoryPath,$memoryManifestPath,$signatureManifestPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
            throw "Required native type identity input is missing: $required"
        }
    }

    Import-Module -Name $abiPath -Force -ErrorAction Stop
    Import-Module -Name $memoryPath -Force -ErrorAction Stop
    $memory = Read-SharnouNativeMemoryManifest -Path $memoryManifestPath

    $identities = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $i32 = Get-SharnouWin64TypeDescriptor -TypeName 'I32'
    $identities.Add('Integer',(New-SharnouNativeTypeIdentity -Name 'Integer' -CanonicalType 'I32' -Kind 'Scalar' -AbiClass 'Integer' -WidthBits 32 -Signed $true -Extension 'SignExtend'))
    $identities.Add('String',(New-SharnouNativeTypeIdentity -Name 'String' -CanonicalType 'String' -Kind 'StringPair' -AbiClass 'StringPair' -WidthBits 128 -Signed $false -Extension 'None' -PassByValue $false -LocalOnly $true))

    $handle = Get-SharnouWin64TypeDescriptor -TypeName 'HANDLE'
    $identities.Add('Handle',(New-SharnouNativeTypeIdentity -Name 'Handle' -CanonicalType 'HANDLE' -Kind 'Handle' -AbiClass 'Pointer' -WidthBits 64 -Signed $false -Extension 'None'))

    foreach ($descriptor in $memory.Descriptors) {
        if ($descriptor.Kind -ceq 'NativePointer') {
            $typeName = [string]$descriptor.CanonicalType
            $wrapped = New-SharnouNativeTypeIdentity -Name $typeName -CanonicalType $typeName -Kind 'NativePointer' -AbiClass 'Pointer' -WidthBits 64 -Signed $false -Extension 'None' -PassByValue $true -MemoryDescriptor $descriptor
            if ($identities.ContainsKey($typeName)) { throw "Duplicate Sharnou type identity '$typeName'." }
            $identities.Add($typeName,$wrapped)
        }
        elseif ($descriptor.Kind -ceq 'NativeBuffer') {
            $typeName = [string]$descriptor.CanonicalType
            $wrapped = New-SharnouNativeTypeIdentity -Name $typeName -CanonicalType $typeName -Kind 'NativeBuffer' -AbiClass 'Aggregate' -WidthBits 128 -Signed $false -Extension 'Rejected' -PassByValue $false -LocalOnly $true -MemoryDescriptor $descriptor
            if ($identities.ContainsKey($typeName)) { throw "Duplicate Sharnou type identity '$typeName'." }
            $identities.Add($typeName,$wrapped)
        }
    }

    foreach ($requiredType in @('NativePointer<U8>','NativePointer<I32>','NativeBuffer<U8>','NativeBuffer<I32>','Handle','Integer','String')) {
        if (-not $identities.ContainsKey($requiredType)) { throw "Required Sharnou type identity '$requiredType' is not registered." }
    }

    $raw = [IO.File]::ReadAllText($signatureManifestPath,[Text.UTF8Encoding]::new($false,$true))
    if ([string]::IsNullOrWhiteSpace($raw) -or $raw[0] -eq [char]0xFEFF) {
        throw 'Native memory signature manifest must be nonempty UTF-8 without BOM.'
    }
    $manifest = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    Assert-SharnouNativeTypeKeys $manifest @('schema','contractVersion','target','callingConvention','allowedModules','signatures') 'Native memory signature manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory-signatures.v1' -or [int]$manifest.contractVersion -ne 1) {
        throw 'Unsupported native memory signature schema/version.'
    }
    Assert-SharnouNativeTypeKeys $manifest.target @('architecture','format','pointerSize') 'Native memory signature target'
    if ($manifest.target.architecture -cne 'AMD64' -or $manifest.target.format -cne 'PE32+' -or [int]$manifest.target.pointerSize -ne 8) {
        throw 'Native memory signatures require AMD64 PE32+ with eight-byte pointers.'
    }
    if ([string]$manifest.callingConvention -cne 'MICROSOFT_X64_UNIFIED') {
        throw 'Native memory signatures require MICROSOFT_X64_UNIFIED.'
    }
    $modules = @($manifest.allowedModules | ForEach-Object { [string]$_ })
    if (($modules -join '|') -cne 'SharnouNativeMemoryProbe.dll') {
        throw 'Native memory signature module allow-list must contain only SharnouNativeMemoryProbe.dll.'
    }
    if (@($manifest.signatures).Count -ne 4) {
        throw 'Native memory signature v1 must contain exactly four reviewed descriptor-only signatures.'
    }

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
        if ([string]$entry.module -cne 'SharnouNativeMemoryProbe.dll' -or -not $expected.ContainsKey([string]$entry.symbol)) {
            throw "Unregistered native memory module/symbol '$($entry.module)!$($entry.symbol)'."
        }
        $rule = $expected[[string]$entry.symbol]
        if ([string]$entry.alias -cne $rule.Alias -or [string]$entry.returnType -cne $rule.Return -or [string]$entry.executionStatus -cne 'DESCRIPTOR_ONLY') {
            throw "Native memory signature '$($entry.symbol)' differs from its compiler-owned version-1 declaration."
        }
        $parameters = @($entry.parameters)
        if ($parameters.Count -ne $rule.Types.Count) { throw "Native memory signature '$($entry.symbol)' has an incorrect parameter count." }
        $parameterDescriptors = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            if ($null -eq $rule.Descriptors[$i]) {
                Assert-SharnouNativeTypeKeys $parameter @('type','widthBits','signed') "Native scalar parameter $i"
                if ([string]$parameter.type -cne 'U64' -or [int]$parameter.widthBits -ne 64 -or [bool]$parameter.signed) {
                    throw "Native scalar length parameter for '$($entry.symbol)' must be unsigned U64."
                }
                $abi = Get-SharnouWin64TypeDescriptor -TypeName 'U64'
                $typeIdentity = 'U64'
                $sourceType = 'U64'
            }
            else {
                Assert-SharnouNativeTypeKeys $parameter @('type','descriptor','access','nullable','borrow') "Native pointer parameter $i"
                $typeIdentity = [string]$parameter.type
                if ($typeIdentity -cne [string]$rule.Types[$i] -or [string]$parameter.descriptor -cne [string]$rule.Descriptors[$i]) {
                    throw "Native memory signature '$($entry.symbol)' has a wrong pointer identity/descriptor binding."
                }
                $identity = Get-SharnouNativeTypeIdentity -Registry ([pscustomobject]@{Identities=$identities}) -TypeName $typeIdentity
                if ($identity.Kind -cne 'NativePointer' -or -not $identity.PassByValue -or $identity.WidthBits -ne 64 -or $identity.AbiClass -cne 'Pointer') {
                    throw "Native memory signature '$($entry.symbol)' requires a distinct 64-bit NativePointer ABI argument."
                }
                $memoryDescriptor = $identity.MemoryDescriptor
                if ([string]$parameter.access -cne [string]$memoryDescriptor.Access -or
                    [bool]$parameter.nullable -ne [bool]$memoryDescriptor.Nullable -or
                    [string]$parameter.borrow -cne 'synchronous_call') {
                    throw "Native memory signature '$($entry.symbol)' weakens access, nullability or synchronous-borrow policy."
                }
                $abi = $identity
                $sourceType = $typeIdentity
            }
            $parameterDescriptors.Add([pscustomobject][ordered]@{
                Ordinal=$i
                Name="arg$i"
                Type=$sourceType
                CanonicalType=$typeIdentity
                TypeDescriptor=$abi
                AbiClass=$abi.AbiClass
                WidthBits=$abi.WidthBits
                Signed=$abi.Signed
            })
        }
        if (-not $seenSymbols.Add([string]$entry.symbol) -or -not $seenAliases.Add([string]$entry.alias)) {
            throw 'Native memory symbols and aliases must be unique.'
        }
        $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$entry.returnType)
        if ($returnDescriptor.AbiClass -ne 'Integer' -or $returnDescriptor.WidthBits -ne 32) {
            throw "Native memory signature '$($entry.symbol)' must return the reviewed 32-bit status type."
        }
        $signature = [pscustomobject][ordered]@{
            Version=1
            Architecture='AMD64'
            CallingConvention='MicrosoftX64'
            IsVariadic=$false
            Module=[string]$entry.module
            Symbol=[string]$entry.symbol
            Alias=[string]$entry.alias
            Parameters=$parameterDescriptors.ToArray()
            ParameterCount=$parameterDescriptors.Count
            ReturnType='Integer'
            ReturnCanonicalType=$returnDescriptor.CanonicalType
            ReturnWidthBits=$returnDescriptor.WidthBits
            ReturnSigned=$returnDescriptor.Signed
            ReturnDescriptor=$returnDescriptor
            ExecutionStatus='DESCRIPTOR_ONLY'
        }
        $key = [string]$entry.module + '!' + [string]$entry.symbol
        $signatures.Add($key,$signature)
    }
    foreach ($symbol in $expected.Keys) {
        if (-not $signatures.ContainsKey('SharnouNativeMemoryProbe.dll!' + $symbol)) {
            throw "Missing compiler-owned native memory signature '$symbol'."
        }
    }

    return [pscustomobject][ordered]@{
        Identities=$identities
        MemoryManifest=$memory.Manifest
        MemoryDescriptors=$memory.Descriptors
        SignatureManifest=$manifest
        Signatures=$signatures
        SignatureByAlias=$seenAliases
    }
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeTypeKeys',
    'Get-SharnouNativeTypeIdentity',
    'Read-SharnouNativeTypeIdentityRegistry',
    'Resolve-SharnouNativeMemorySignature',
    'Assert-SharnouNativeMemorySignatureArgumentTypes'
)
