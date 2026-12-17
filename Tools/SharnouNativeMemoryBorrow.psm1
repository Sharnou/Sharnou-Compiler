Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-SharnouNativeMemoryBorrowKeys {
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
        throw "$Context contains missing, case-drifted or unknown properties."
    }
}

function Assert-SharnouNativeMemoryBorrowJsonNoDuplicateKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][System.Text.Json.JsonElement]$Element,
        [string]$Path = '$'
    )
    if ([string]$Element.ValueKind -ceq 'Object') {
        $names = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $names.Add([string]$property.Name)) {
                throw "Borrow-signature JSON contains duplicate property '$($property.Name)' at $Path."
            }
            Assert-SharnouNativeMemoryBorrowJsonNoDuplicateKeys -Element $property.Value -Path ($Path + '.' + [string]$property.Name)
        }
    }
    elseif ([string]$Element.ValueKind -ceq 'Array') {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Assert-SharnouNativeMemoryBorrowJsonNoDuplicateKeys -Element $item -Path ($Path + '[' + [string]$index + ']')
            $index++
        }
    }
}

function New-SharnouBorrowBufferRule {
    param([string]$Name,[string]$ElementType,[string]$Access,[string]$Descriptor,[int]$Ordinal)
    $width = if ($ElementType -ceq 'I32') { 4 } else { 1 }
    $pointerType = "NativePointer<$ElementType>"
    return [ordered]@{
        name=$Name; kind='native_buffer'; type="NativeBuffer<$ElementType>"; descriptor=$Descriptor
        elementType=$ElementType; elementWidthBytes=$width; access=$Access; nullable=$false
        borrow='synchronous_call'; lifetime='lexical_scope'; minimumAlignment=$width
        abiExpansion=@(
            [ordered]@{ordinal=$Ordinal;role='data_pointer';type=$pointerType;value="$Name.data_pointer"},
            [ordered]@{ordinal=($Ordinal+1);role='length_bytes';type='U64';value="$Name.capacity_bytes"}
        )
    }
}
function New-SharnouBorrowPointerRule {
    param([string]$Name,[string]$ElementType,[string]$Access,[string]$Descriptor)
    $width = if ($ElementType -ceq 'I32') { 4 } else { 1 }
    return [ordered]@{
        name=$Name; kind='native_pointer'; type="NativePointer<$ElementType>"; descriptor=$Descriptor
        elementType=$ElementType; elementWidthBytes=$width; access=$Access; nullable=$false
        borrow='synchronous_call'; lifetime='lexical_scope'; minimumAlignment=$width
        abiExpansion=@([ordered]@{ordinal=0;role='data_pointer';type="NativePointer<$ElementType>";value="$Name.address"})
    }
}
function New-SharnouBorrowReturnRule {
    param([string]$Meaning,[string]$Maximum,[string]$Unit,[object]$ElementWidthBytes,[object]$DivisibleBy)
    return [ordered]@{
        type='DWORD'; meaning=$Meaning; unit=$Unit; maximum=$Maximum
        elementWidthBytes=$ElementWidthBytes; divisibleBy=$DivisibleBy
    }
}

function Get-SharnouNativeMemoryBorrowExpectedRules {
    [CmdletBinding()]
    param()
    $rules = @{}
    $rules['SharnouProbeReadU8Span'] = [ordered]@{
        Alias='native_memory_borrow_read_u8_span'
        Parameters=@((New-SharnouBorrowBufferRule 'buffer' 'U8' 'read_only' 'NativeBufferU8ReadOnly16' 0))
        Return=(New-SharnouBorrowReturnRule 'bytes_read' 'buffer.capacity_bytes' 'bytes' 1 1)
    }
    $rules['SharnouProbeWriteU8Span'] = [ordered]@{
        Alias='native_memory_borrow_write_u8_span'
        Parameters=@((New-SharnouBorrowBufferRule 'buffer' 'U8' 'write_only' 'NativeBufferU8WriteOnly16' 0))
        Return=(New-SharnouBorrowReturnRule 'bytes_written' 'buffer.capacity_bytes' 'bytes' 1 1)
    }
    $rules['SharnouProbeTransformI32Span'] = [ordered]@{
        Alias='native_memory_borrow_transform_i32_span'
        Parameters=@((New-SharnouBorrowBufferRule 'buffer' 'I32' 'read_write' 'NativeBufferI32ReadWrite4' 0))
        Return=(New-SharnouBorrowReturnRule 'bytes_processed' 'buffer.capacity_bytes' 'bytes' 4 4)
    }
    $rules['SharnouProbeCopyU8Pair'] = [ordered]@{
        Alias='native_memory_borrow_copy_u8_pair'
        Parameters=@(
            (New-SharnouBorrowBufferRule 'source' 'U8' 'read_only' 'NativeBufferU8ReadOnly16' 0),
            (New-SharnouBorrowBufferRule 'destination' 'U8' 'write_only' 'NativeBufferU8WriteOnly16' 2)
        )
        Return=(New-SharnouBorrowReturnRule 'bytes_copied' 'min(source.capacity_bytes,destination.capacity_bytes)' 'bytes' 1 1)
    }
    $rules['SharnouProbeMergeThreeBuffers'] = [ordered]@{
        Alias='native_memory_borrow_merge_three_buffers'
        Parameters=@(
            (New-SharnouBorrowBufferRule 'sourceA' 'U8' 'read_only' 'NativeBufferU8ReadOnly16' 0),
            (New-SharnouBorrowBufferRule 'sourceB' 'U8' 'read_only' 'NativeBufferU8ReadOnly16' 2),
            (New-SharnouBorrowBufferRule 'destination' 'U8' 'write_only' 'NativeBufferU8WriteOnly16' 4)
        )
        Return=(New-SharnouBorrowReturnRule 'bytes_written' 'min(sourceA.capacity_bytes,sourceB.capacity_bytes,destination.capacity_bytes)' 'bytes' 1 1)
    }
    $rules['SharnouProbeReadU8Single'] = [ordered]@{
        Alias='native_memory_borrow_read_u8_single'
        Parameters=@((New-SharnouBorrowPointerRule 'value' 'U8' 'read_only' 'NativePointerU8ReadOnly'))
        Return=(New-SharnouBorrowReturnRule 'element_value' 'not_applicable' 'value' $null $null)
    }
    $rules['SharnouProbeReadWriteI32Single'] = [ordered]@{
        Alias='native_memory_borrow_read_write_i32_single'
        Parameters=@((New-SharnouBorrowPointerRule 'value' 'I32' 'read_write' 'NativePointerI32ReadWrite'))
        Return=(New-SharnouBorrowReturnRule 'status_code' 'not_applicable' 'status' $null $null)
    }
    return $rules
}

function Assert-SharnouBorrowScalarEqual {
    param([object]$Actual,[object]$Expected,[string]$Context)
    if ($null -eq $Expected) {
        if ($null -ne $Actual) { throw "$Context must be JSON null." }
    }
    elseif ($Expected -is [bool]) {
        if ($Actual -isnot [bool] -or [bool]$Actual -ne [bool]$Expected) { throw "$Context differs from its compiler-owned value." }
    }
    elseif ($Expected -is [int] -or $Expected -is [long]) {
        if (($Actual -isnot [int] -and $Actual -isnot [long]) -or [long]$Actual -ne [long]$Expected) {
            throw "$Context differs from its compiler-owned integer value."
        }
    }
    else {
        if ([string]$Actual -cne [string]$Expected) { throw "$Context differs from its compiler-owned value." }
    }
}
function Assert-SharnouBorrowParameterMatchesRule {
    param([object]$Actual,[object]$Expected,[string]$Context)
    Assert-SharnouNativeMemoryBorrowKeys -Object $Actual -Expected @(
        'name','kind','type','descriptor','elementType','elementWidthBytes','access',
        'nullable','borrow','lifetime','minimumAlignment','abiExpansion'
    ) -Context $Context
    foreach ($field in @('name','kind','type','descriptor','elementType','elementWidthBytes','access',
                         'nullable','borrow','lifetime','minimumAlignment')) {
        Assert-SharnouBorrowScalarEqual -Actual $Actual.$field -Expected $Expected[$field] -Context "$Context.$field"
    }
    $actualSlots = @($Actual.abiExpansion)
    $expectedSlots = @($Expected.abiExpansion)
    if ($actualSlots.Count -ne $expectedSlots.Count) { throw "$Context ABI expansion slot count is invalid." }
    for ($i=0; $i -lt $expectedSlots.Count; $i++) {
        $actualSlot = $actualSlots[$i]
        $expectedSlot = $expectedSlots[$i]
        Assert-SharnouNativeMemoryBorrowKeys -Object $actualSlot -Expected @('ordinal','role','type','value') -Context "$Context ABI slot $i"
        foreach ($field in @('ordinal','role','type','value')) {
            Assert-SharnouBorrowScalarEqual -Actual $actualSlot.$field -Expected $expectedSlot[$field] -Context "$Context ABI slot $i.$field"
        }
    }
}
function Assert-SharnouBorrowReturnMatchesRule {
    param([object]$Actual,[object]$Expected,[string]$Context)
    Assert-SharnouNativeMemoryBorrowKeys -Object $Actual -Expected @(
        'type','meaning','unit','maximum','elementWidthBytes','divisibleBy'
    ) -Context "$Context returnContract"
    foreach ($field in @('type','meaning','unit','maximum','elementWidthBytes','divisibleBy')) {
        Assert-SharnouBorrowScalarEqual -Actual $Actual.$field -Expected $Expected[$field] -Context "$Context returnContract.$field"
    }
    if ([string]$Actual.meaning -in @('bytes_read','bytes_written','bytes_processed','bytes_copied') -and
        ([string]$Actual.unit -cne 'bytes' -or $null -eq $Actual.elementWidthBytes -or
         $null -eq $Actual.divisibleBy -or [int]$Actual.elementWidthBytes -ne [int]$Actual.divisibleBy)) {
        throw "$Context byte-count return must be expressed in bytes and divisible by its element width."
    }
    if ([string]$Actual.maximum -ceq 'not_applicable' -and
        [string]$Actual.meaning -notin @('element_value','status_code')) {
        throw "$Context only a non-count pointer result may omit a capacity maximum."
    }
}

function Read-SharnouNativeMemoryBorrowManifest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [string]$MemoryManifestPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'Manifests\Win64NativeMemory.v1.json')
    )
    $fullPath = [IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { throw "Borrow signature manifest is missing: $fullPath" }
    if (-not (Test-Path -LiteralPath $MemoryManifestPath -PathType Leaf)) { throw "Base native-memory manifest is missing: $MemoryManifestPath" }
    if ($PSVersionTable.PSVersion.Major -lt 7) { throw 'C5.1 strict JSON validation requires PowerShell 7 or later.' }

    try { $raw = [IO.File]::ReadAllText($fullPath,[Text.UTF8Encoding]::new($false,$true)) }
    catch { throw "Borrow signature manifest is not valid UTF-8: $($_.Exception.Message)" }
    if ([string]::IsNullOrWhiteSpace($raw) -or $raw[0] -eq [char]0xFEFF) {
        throw 'Borrow signature manifest must be nonempty UTF-8 without a BOM.'
    }

    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($raw)
        Assert-SharnouNativeMemoryBorrowJsonNoDuplicateKeys -Element $document.RootElement
    }
    catch { throw "Borrow signature JSON structural validation failed: $($_.Exception.Message)" }
    finally { if ($null -ne $document) { $document.Dispose() } }
    try { $manifest = ConvertFrom-Json -InputObject $raw -ErrorAction Stop }
    catch { throw "Borrow signature manifest JSON is invalid: $($_.Exception.Message)" }

    Assert-SharnouNativeMemoryBorrowKeys -Object $manifest -Expected @(
        'schema','contractVersion','target','callingConvention','allowedModules','executionStatus','signatures'
    ) -Context 'C5 borrow signature manifest'
    if ([string]$manifest.schema -cne 'sharnou.native.win64-memory-borrow-signatures.v1' -or
        ($manifest.contractVersion -isnot [int] -and $manifest.contractVersion -isnot [long]) -or
        [long]$manifest.contractVersion -ne 1) {
        throw 'Unsupported C5 borrow-signature schema/version.'
    }
    Assert-SharnouNativeMemoryBorrowKeys -Object $manifest.target -Expected @('architecture','format','pointerSize') -Context 'C5 borrow target'
    if ([string]$manifest.target.architecture -cne 'AMD64' -or
        [string]$manifest.target.format -cne 'PE32+' -or
        ($manifest.target.pointerSize -isnot [int] -and $manifest.target.pointerSize -isnot [long]) -or
        [long]$manifest.target.pointerSize -ne 8) {
        throw 'C5 borrow target must be AMD64 PE32+ with eight-byte pointers.'
    }
    if ([string]$manifest.callingConvention -cne 'MICROSOFT_X64_UNIFIED' -or
        [string]$manifest.executionStatus -cne 'C5_BORROW_CONTRACT') {
        throw 'C5 borrow manifest must remain a contract-only Microsoft x64 declaration.'
    }
    $modules = @($manifest.allowedModules | ForEach-Object { [string]$_ })
    if ($modules.Count -ne 1 -or $modules[0] -cne 'SharnouNativeMemoryProbe.dll') {
        throw 'C5 borrow module allow-list must contain only SharnouNativeMemoryProbe.dll.'
    }
    if (@($manifest.signatures).Count -ne 7) { throw 'C5.1 requires exactly seven compiler-owned borrow signatures.' }

    $memoryModule = Join-Path $PSScriptRoot 'SharnouNativeMemory.psm1'
    $abiModule = Join-Path $PSScriptRoot 'SharnouWin64Abi.psm1'
    if (-not (Test-Path -LiteralPath $memoryModule -PathType Leaf) -or
        -not (Test-Path -LiteralPath $abiModule -PathType Leaf)) {
        throw 'C5 borrow validator requires the accepted C1 memory validator and Win64 ABI planner.'
    }
    Import-Module -Name $memoryModule -Force -ErrorAction Stop
    Import-Module -Name $abiModule -Force -ErrorAction Stop
    $memoryRegistry = Read-SharnouNativeMemoryManifest -Path $MemoryManifestPath
    $descriptors = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($descriptor in $memoryRegistry.Descriptors) {
        if ($descriptors.ContainsKey([string]$descriptor.Name)) { throw "Duplicate base memory descriptor '$($descriptor.Name)'." }
        $descriptors.Add([string]$descriptor.Name,$descriptor)
    }

    $expected = Get-SharnouNativeMemoryBorrowExpectedRules
    $expectedOrder = @(
        'SharnouProbeReadU8Span','SharnouProbeWriteU8Span','SharnouProbeTransformI32Span',
        'SharnouProbeCopyU8Pair','SharnouProbeMergeThreeBuffers','SharnouProbeReadU8Single',
        'SharnouProbeReadWriteI32Single'
    )
    if ($expected.Count -ne 7) { throw 'Compiler-owned C5 expected signature table is corrupt.' }
    $signatures = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $aliases = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $symbols = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    for ($entryIndex=0; $entryIndex -lt @($manifest.signatures).Count; $entryIndex++) {
        $entry = $manifest.signatures[$entryIndex]
        Assert-SharnouNativeMemoryBorrowKeys -Object $entry -Expected @(
            'module','symbol','alias','sourceParameters','returnContract'
        ) -Context 'C5 borrow signature'
        $symbol = [string]$entry.symbol
        if ($symbol -cne $expectedOrder[$entryIndex]) {
            throw 'C5 borrow signatures must use the deterministic compiler-owned seven-entry order.'
        }
        if ([string]$entry.module -cne 'SharnouNativeMemoryProbe.dll' -or -not $expected.ContainsKey($symbol)) {
            throw "Unapproved C5 native-memory module/symbol '$($entry.module)!$symbol'."
        }
        $rule = $expected[$symbol]
        if ([string]$entry.alias -cne [string]$rule.Alias) {
            throw "C5 signature '$symbol' alias differs from its compiler-owned alias."
        }
        if (-not $symbols.Add($symbol) -or -not $aliases.Add([string]$entry.alias)) {
            throw 'C5 borrow symbols and aliases must be unique.'
        }

        $actualParameters = @($entry.sourceParameters)
        $expectedParameters = @($rule.Parameters)
        if ($actualParameters.Count -ne $expectedParameters.Count) {
            throw "C5 signature '$symbol' has an incorrect logical source-parameter count."
        }
        $seenParameterNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        for ($i=0; $i -lt $expectedParameters.Count; $i++) {
            $actualParameter = $actualParameters[$i]
            $expectedParameter = $expectedParameters[$i]
            Assert-SharnouBorrowParameterMatchesRule -Actual $actualParameter -Expected $expectedParameter -Context "$symbol parameter $i"
            if (-not $seenParameterNames.Add([string]$actualParameter.name)) {
                throw "C5 signature '$symbol' contains duplicate logical parameter names."
            }
            if (-not $descriptors.ContainsKey([string]$actualParameter.descriptor)) {
                throw "C5 signature '$symbol' references an unknown C1 memory descriptor."
            }
            $baseDescriptor = $descriptors[[string]$actualParameter.descriptor]
            if ([string]$baseDescriptor.CanonicalType -cne [string]$actualParameter.type -or
                [string]$baseDescriptor.Access -cne [string]$actualParameter.access -or
                [string]$baseDescriptor.Borrow -cne 'synchronous_call' -or
                [string]$baseDescriptor.Lifetime -cne 'lexical_scope' -or
                [bool]$baseDescriptor.Nullable -ne $false) {
                throw "C5 signature '$symbol' weakens or changes its accepted C1 descriptor semantics."
            }
            if ([string]$actualParameter.kind -ceq 'native_buffer') {
                if ($baseDescriptor.Kind -cne 'NativeBuffer' -or $baseDescriptor.PassByValue -or
                    [int]$baseDescriptor.ElementWidthBytes -ne [int]$actualParameter.elementWidthBytes -or
                    [string]$baseDescriptor.ElementType -cne [string]$actualParameter.elementType) {
                    throw "C5 signature '$symbol' does not bind a local-only NativeBuffer descriptor."
                }
            }
            else {
                if ($baseDescriptor.Kind -cne 'NativePointer' -or
                    [int]$baseDescriptor.PointeeWidthBytes -ne [int]$actualParameter.elementWidthBytes -or
                    [string]$baseDescriptor.PointeeType -cne [string]$actualParameter.elementType) {
                    throw "C5 signature '$symbol' does not bind the registered NativePointer descriptor."
                }
            }
        }
        Assert-SharnouBorrowReturnMatchesRule -Actual $entry.returnContract -Expected $rule.Return -Context $symbol
        $signature = [pscustomobject][ordered]@{
            Module=[string]$entry.module
            Symbol=$symbol
            Alias=[string]$entry.alias
            SourceParameters=$actualParameters
            ReturnContract=$entry.returnContract
            ExecutionStatus='C5_BORROW_CONTRACT'
            CallingConvention='MICROSOFT_X64_UNIFIED'
        }
        $signatures.Add(([string]$entry.module + '!' + $symbol),$signature)
    }
    foreach ($symbol in $expectedOrder) {
        if (-not $signatures.ContainsKey('SharnouNativeMemoryProbe.dll!' + $symbol)) {
            throw "Missing compiler-owned C5 borrow signature '$symbol'."
        }
    }
    return [pscustomobject][ordered]@{
        Manifest=$manifest; Signatures=$signatures; MemoryRegistry=$memoryRegistry
        ExpectedSignatureCount=7; ExecutionStatus='C5_BORROW_CONTRACT'
    }
}

function Resolve-SharnouNativeMemoryBorrowSignature {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Module,
        [Parameter(Mandatory=$true)][string]$Symbol
    )
    if ([string]$Module -cne 'SharnouNativeMemoryProbe.dll') {
        throw "Unapproved C5 native-memory module '$Module'."
    }
    $key = $Module + '!' + $Symbol
    if (-not $Registry.Signatures.ContainsKey($key)) { throw "Unregistered C5 borrow signature '$key'." }
    return $Registry.Signatures[$key]
}

function Get-SharnouNativeMemoryBorrowCallPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Module,
        [Parameter(Mandatory=$true)][string]$Symbol
    )
    $signature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $Registry -Module $Module -Symbol $Symbol
    $abiParameters = [System.Collections.Generic.List[object]]::new()
    $logicalMap = [System.Collections.Generic.List[object]]::new()
    $ordinal = 0

    foreach ($sourceParameter in $signature.SourceParameters) {
        foreach ($slot in @($sourceParameter.abiExpansion)) {
            if ([int]$slot.ordinal -ne $ordinal) { throw "C5 signature '$Symbol' ABI ordinals must be contiguous and source ordered." }
            if ([string]$slot.type -match '^NativePointer<') {
                $typeDescriptor = [pscustomobject]@{
                    Name=[string]$slot.type; CanonicalType=[string]$slot.type; Kind='NativePointer'
                    AbiClass='Pointer'; WidthBits=64; Signed=$false; Extension='None'; Supported=$true
                }
            }
            elseif ([string]$slot.type -ceq 'U64') {
                $typeDescriptor = Get-SharnouWin64TypeDescriptor -TypeName 'U64'
            }
            else { throw "Unsupported C5 ABI expansion type '$($slot.type)'." }

            if ([string]$slot.role -ceq 'length_bytes' -and
                ([string]$slot.type -cne 'U64' -or [string]$slot.value -cne ([string]$sourceParameter.name + '.capacity_bytes'))) {
                throw "C5 length slot for '$($sourceParameter.name)' is not derived from that same NativeBuffer capacity."
            }
            if ([string]$slot.role -ceq 'data_pointer' -and
                [string]$slot.value -cnotin @(([string]$sourceParameter.name + '.data_pointer'),([string]$sourceParameter.name + '.address'))) {
                throw "C5 data-pointer slot for '$($sourceParameter.name)' is not derived from that source parameter."
            }

            $abiParameters.Add([pscustomobject]@{
                Ordinal=$ordinal
                Name=([string]$sourceParameter.name + '.' + [string]$slot.role)
                CanonicalType=[string]$slot.type
                TypeDescriptor=$typeDescriptor
                AbiClass=$typeDescriptor.AbiClass
                WidthBits=$typeDescriptor.WidthBits
                Signed=$typeDescriptor.Signed
            })
            $logicalMap.Add([pscustomobject]@{
                Ordinal=$ordinal
                SourceParameter=[string]$sourceParameter.name
                SourceKind=[string]$sourceParameter.kind
                Role=[string]$slot.role
                SourceExpression=[string]$slot.value
                CanonicalType=[string]$slot.type
            })
            $ordinal++
        }
    }

    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName 'DWORD'
    $abiSignature = [pscustomobject]@{
        Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'; IsVariadic=$false
        Parameters=$abiParameters.ToArray(); ParameterCount=$abiParameters.Count
        ReturnCanonicalType='DWORD'; ReturnDescriptor=$returnDescriptor
    }
    $plan = Get-SharnouWin64CallPlan -Signature $abiSignature -ArgumentCount $abiParameters.Count
    if ($plan.ShadowSpaceBytes -ne 0x20 -or $plan.CallSiteAlignment -ne 16 -or
        ($plan.FrameSize % 16) -ne 0 -or $plan.FrameSize -lt 0x20) {
        throw "C5 signature '$Symbol' produced an invalid Microsoft x64 outgoing call frame."
    }

    $placements = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $plan.Arguments.Count; $i++) {
        $argument = $plan.Arguments[$i]
        $mapping = $logicalMap[$i]
        $placements.Add([pscustomobject][ordered]@{
            Ordinal=$argument.Ordinal
            SourceParameter=$mapping.SourceParameter
            SourceKind=$mapping.SourceKind
            Role=$mapping.Role
            SourceExpression=$mapping.SourceExpression
            CanonicalType=$argument.CanonicalType
            Location=$argument.Location
            Register=$argument.Register
            StackOffset=$argument.StackOffset
        })
    }
    return [pscustomobject][ordered]@{
        Module=$signature.Module; Symbol=$signature.Symbol; ExecutionStatus=$signature.ExecutionStatus
        LogicalParameterCount=@($signature.SourceParameters).Count; AbiArgumentCount=$abiParameters.Count
        Arguments=$placements.ToArray(); ShadowSpaceBytes=$plan.ShadowSpaceBytes
        StackArgumentCount=$plan.StackArgumentCount; StackArgumentBytes=$plan.StackArgumentBytes
        FrameSize=$plan.FrameSize; CallSiteAlignment=$plan.CallSiteAlignment
        ReturnRegister=$plan.ReturnRegister; ReturnContract=$signature.ReturnContract; CallPlan=$plan
    }
}

function Assert-SharnouNativeMemoryBorrowAstArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Module,
        [Parameter(Mandatory=$true)][string]$Symbol,
        [Parameter(Mandatory=$true)][object[]]$AstArguments,
        [Parameter(Mandatory=$true)][object]$CallSiteContext
    )
    $signature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $Registry -Module $Module -Symbol $Symbol
    Assert-SharnouNativeMemoryBorrowKeys -Object $CallSiteContext -Expected @('ownerFunctionId','activeLexicalScopeIds') -Context 'C5 AST call-site context'
    if ([string]::IsNullOrWhiteSpace([string]$CallSiteContext.ownerFunctionId)) { throw 'C5 AST call-site owner function identity is missing.' }
    $activeScopes = @($CallSiteContext.activeLexicalScopeIds | ForEach-Object { [string]$_ })
    if ($activeScopes.Count -eq 0 -or @($activeScopes | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        throw 'C5 AST call-site must carry a nonempty active lexical-scope chain.'
    }
    $expectedParameters = @($signature.SourceParameters)
    if (@($AstArguments).Count -ne $expectedParameters.Count) {
        throw "C5 AST logical argument count mismatch for '$Symbol'; raw pointer/length injection is not permitted."
    }
    $seenSymbols = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    for ($i=0; $i -lt $expectedParameters.Count; $i++) {
        $expected = $expectedParameters[$i]
        $node = $AstArguments[$i]
        Assert-SharnouNativeMemoryBorrowKeys -Object $node -Expected @(
            'nodeKind','type','descriptor','elementType','elementWidthBytes','access','nullable',
            'borrow','lifetime','minimumAlignment','capacityBytes','elementCount','symbolId',
            'ownerFunctionId','declaredScopeId'
        ) -Context "C5 AST argument $i"
        $expectedNodeKind = if ([string]$expected.kind -ceq 'native_buffer') { 'NativeBufferVariable' } else { 'NativePointerVariable' }
        if ([string]$node.nodeKind -cne $expectedNodeKind) {
            throw "C5 AST argument '$($expected.name)' must be a '$expectedNodeKind'; by-value aggregates and raw pointer/length pairs are rejected."
        }
        foreach ($field in @('type','descriptor','elementType','elementWidthBytes','access','nullable','borrow','lifetime','minimumAlignment')) {
            Assert-SharnouBorrowScalarEqual -Actual $node.$field -Expected $expected[$field] -Context ("C5 AST argument '{0}.{1}" -f $expected.name,$field)
        }
        if ([string]$node.ownerFunctionId -cne [string]$CallSiteContext.ownerFunctionId) {
            throw "C5 AST argument '$($expected.name)' is not owned by the current function."
        }
        if ([string]::IsNullOrWhiteSpace([string]$node.symbolId) -or -not $seenSymbols.Add([string]$node.symbolId)) {
            throw 'C5 AST argument symbols must be nonempty and non-aliased within one call.'
        }
        if ([string]$node.declaredScopeId -cnotin $activeScopes) {
            throw "C5 AST argument '$($expected.name)' is outside its active lexical lifetime."
        }
        if ([string]$expected.kind -ceq 'native_buffer') {
            if (($node.capacityBytes -isnot [int] -and $node.capacityBytes -isnot [long]) -or
                [long]$node.capacityBytes -lt 1 -or [long]$node.capacityBytes -gt 4096) {
                throw "C5 AST buffer '$($expected.name)' capacity must be a bounded compile-time integer in 1..4096."
            }
            if (($node.elementCount -isnot [int] -and $node.elementCount -isnot [long]) -or
                ([long]$node.capacityBytes % [long]$expected.elementWidthBytes) -ne 0 -or
                [long]$node.elementCount -ne ([long]$node.capacityBytes / [long]$expected.elementWidthBytes)) {
                throw "C5 AST buffer '$($expected.name)' element count/capacity relationship is invalid."
            }
        }
        else {
            if ($null -ne $node.capacityBytes -or $null -ne $node.elementCount) {
                throw "C5 NativePointer '$($expected.name)' cannot acquire an unregistered capacity or length."
            }
        }
    }
    return $true
}

function Get-SharnouBorrowMaximumParameterNames {
    param([Parameter(Mandatory=$true)][string]$Expression)
    if ($Expression -ceq 'not_applicable') { return @() }
    $matches = [regex]::Matches($Expression,'([A-Za-z][A-Za-z0-9]*)\.capacity_bytes')
    $names = @($matches | ForEach-Object { [string]$_.Groups[1].Value })
    $unique = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($name in $names) {
        if (-not $unique.Add($name)) { throw "Duplicate buffer name in C5 return maximum expression '$Expression'." }
    }
    if ($names.Count -eq 0) { throw "Unsupported C5 return maximum expression '$Expression'." }
    return $names
}

function Assert-SharnouNativeMemoryBorrowReturnCount {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$Registry,
        [Parameter(Mandatory=$true)][string]$Module,
        [Parameter(Mandatory=$true)][string]$Symbol,
        [Parameter(Mandatory=$true)][long]$ReturnCount,
        [Parameter(Mandatory=$true)][System.Collections.IDictionary]$BufferCapacities
    )
    $signature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $Registry -Module $Module -Symbol $Symbol
    $contract = $signature.ReturnContract
    $names = @(Get-SharnouBorrowMaximumParameterNames -Expression ([string]$contract.maximum))
    if ($names.Count -eq 0) { throw "C5 signature '$Symbol' does not return a bounded byte count." }
    if ($ReturnCount -lt 0 -or $ReturnCount -gt 4294967295) { throw 'C5 return value is outside unsigned DWORD range.' }
    if ($BufferCapacities.Count -ne $names.Count) { throw 'C5 return-bound capacity set must contain exactly the referenced logical buffers.' }
    $maximum = [long]::MaxValue
    foreach ($name in $names) {
        if (-not $BufferCapacities.Contains($name)) { throw "C5 return bound is missing capacity for '$name'." }
        $capacity = $BufferCapacities[$name]
        if (($capacity -isnot [int] -and $capacity -isnot [long]) -or [long]$capacity -lt 1 -or [long]$capacity -gt 4096) {
            throw "C5 return-bound capacity '$name' is outside 1..4096 bytes."
        }
        $maximum = [Math]::Min($maximum,[long]$capacity)
    }
    $divisor = [int]$contract.divisibleBy
    if ($divisor -lt 1 -or ($ReturnCount % $divisor) -ne 0) {
        throw "C5 return count for '$Symbol' is not divisible by its $divisor-byte element width."
    }
    if ($ReturnCount -gt $maximum) { throw "C5 return count for '$Symbol' exceeds the derived buffer capacity bound $maximum." }
    return $true
}

Export-ModuleMember -Function @(
    'Assert-SharnouNativeMemoryBorrowKeys',
    'Read-SharnouNativeMemoryBorrowManifest',
    'Resolve-SharnouNativeMemoryBorrowSignature',
    'Get-SharnouNativeMemoryBorrowCallPlan',
    'Assert-SharnouNativeMemoryBorrowAstArguments',
    'Assert-SharnouNativeMemoryBorrowReturnCount'
)
