[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$identityModule = Join-Path $root 'Tools\SharnouNativeTypeIdentity.psm1'
$layoutModule = Join-Path $root 'Tools\SharnouNativeBufferLayout.psm1'
$objectModule = Join-Path $root 'Tools\SharnouNativeBufferObjectModel.psm1'
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$manifestPath = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
$schemaPath = Join-Path $root 'Schemas\Native\NativeBufferLocalObject.v1.schema.json'
$build = Join-Path $root 'Build\A4C4-NativeBufferObjectModel'
$sourceInputPath = Join-Path $build 'SourceInputs'
$recordPath = Join-Path $build 'native-buffer-local-objects.json'
$layoutPath = Join-Path $build 'native-buffer-frame-layout.json'
$evidencePath = Join-Path $build 'a4c4-native-buffer-object-model-evidence.json'

foreach ($path in @($identityModule,$layoutModule,$objectModule,$manifestPath,$schemaPath,$compilerPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing A4-C.4.2 test input: $path" }
}
$sourceSha = [string]$env:EXPECTED_SOURCE_SHA
if ($sourceSha -notmatch '^[a-fA-F0-9]{40}$') { throw 'EXPECTED_SOURCE_SHA must be the exact 40-character tested commit.' }

New-Item -ItemType Directory -Path $build -Force | Out-Null
New-Item -ItemType Directory -Path $sourceInputPath -Force | Out-Null
Import-Module -Name $layoutModule -Force -Global -ErrorAction Stop
Import-Module -Name $objectModule -Force -ErrorAction Stop
# The object model imports the identity module privately for its own functions.
# Import the same pinned module globally after that dependency load so the test
# can independently construct and adversarially clone the compiler registry.
Import-Module -Name $identityModule -Force -Global -ErrorAction Stop
$identityReader = Get-Command -Name Read-SharnouNativeTypeIdentityRegistry -ErrorAction SilentlyContinue
if ($null -eq $identityReader) { throw 'The compiler-owned identity registry reader was not exported into the test session.' }

$script:Positive = [System.Collections.Generic.List[string]]::new()
$script:Negative = [System.Collections.Generic.List[string]]::new()
function Assert-C42 {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) { throw "A4-C.4.2 assertion failed: $Name" }
    $script:Positive.Add($Name)
    Write-Host "PASS: $Name"
}
function Reject-C42 {
    param([scriptblock]$Action,[string]$Name,[string]$Expected)
    $caught = $null
    try { $null = & $Action } catch { $caught = [string]$_.Exception.Message }
    if ($null -eq $caught) { throw "A4-C.4.2 accepted invalid model state: $Name" }
    if ($caught.IndexOf($Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "A4-C.4.2 rejected '$Name' for the wrong reason. Expected '$Expected'; actual '$caught'."
    }
    $script:Negative.Add($Name)
    Write-Host "PASS (expected rejection): $Name"
}
function Copy-C42Object {
    param([object]$Value)
    return ($Value | ConvertTo-Json -Depth 40 | ConvertFrom-Json)
}
function Get-C42Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function New-C42SingleBufferLayout {
    param([string]$ElementType,[string]$Access,[int]$Capacity,[int]$SymbolId)
    $one = [pscustomobject][ordered]@{
        symbol_id=$SymbolId
        name='unsupported_variant'
        element_type=$ElementType
        capacity_bytes=$Capacity
        descriptor_offset=0x80
        owner_scope_id=1
        owner_function_id='function:42:native_buffer_object_probe'
        access=$Access
    }
    return (New-SharnouNativeBufferFrameLayout -FunctionId 'function:42:native_buffer_object_probe' -FrameBaseOffset 0x1200 -Buffers @($one))
}
function Copy-C42Registry {
    param([object]$Registry)
    $copy = [pscustomobject]@{
        Identities=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
        MemoryManifest=$Registry.MemoryManifest
        MemoryDescriptors=$Registry.MemoryDescriptors
        SignatureManifest=$Registry.SignatureManifest
        Signatures=$Registry.Signatures
        AbiTypes=$Registry.AbiTypes
    }
    foreach ($name in $Registry.Identities.Keys) {
        $copy.Identities.Add([string]$name,(Copy-C42Object $Registry.Identities[$name]))
    }
    return $copy
}

$compilerSource = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
$registry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot $root
$localObjectSchema = Get-Content -LiteralPath $schemaPath -Raw -Encoding UTF8 | ConvertFrom-Json

$pointerU8 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativePointer<U8>'
$pointerI32 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativePointer<I32>'
$handle = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'Handle'
$integer = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'Integer'
$bufferU8 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativeBuffer<U8>'
$bufferI32 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativeBuffer<I32>'

Assert-C42 ($bufferU8.Kind -ceq 'NativeBuffer' -and $bufferU8.CanonicalType -ceq 'NativeBuffer<U8>' -and $bufferU8.AbiClass -ceq 'Aggregate') 'NativeBuffer<U8> remains a distinct aggregate semantic identity'
Assert-C42 ($bufferI32.Kind -ceq 'NativeBuffer' -and $bufferI32.CanonicalType -ceq 'NativeBuffer<I32>' -and $bufferI32.AbiClass -ceq 'Aggregate') 'NativeBuffer<I32> remains a distinct aggregate semantic identity'
Assert-C42 ($bufferU8.WidthBits -eq 128 -and $bufferU8.LocalOnly -and -not $bufferU8.PassByValue) 'NativeBuffer<U8> is a 128-bit local-only descriptor and cannot pass by value'
Assert-C42 ($bufferI32.WidthBits -eq 128 -and $bufferI32.LocalOnly -and -not $bufferI32.PassByValue) 'NativeBuffer<I32> is a 128-bit local-only descriptor and cannot pass by value'
Assert-C42 ($pointerU8.Kind -ceq 'NativePointer' -and $pointerU8.AbiClass -ceq 'Pointer' -and $pointerU8.WidthBits -eq 64) 'NativePointer<U8> remains a separate 64-bit pointer identity'
Assert-C42 ($pointerI32.Kind -ceq 'NativePointer' -and $pointerI32.AbiClass -ceq 'Pointer' -and $pointerI32.WidthBits -eq 64) 'NativePointer<I32> remains a separate 64-bit pointer identity'
Assert-C42 ($handle.Kind -ceq 'Handle' -and $handle.IsOsHandle -and $handle.CanonicalType -ceq 'HANDLE') 'HANDLE remains a distinct OS resource identity'
Assert-C42 ($integer.Kind -ceq 'Scalar' -and $integer.AbiClass -ceq 'Integer' -and $integer.WidthBits -eq 32) 'Integer remains distinct from pointer, handle and buffer identities'
Assert-C42 ($compilerSource.Contains('Import-Module -Name $script:NativeBufferObjectModelModulePath -Force -ErrorAction Stop')) 'Stage0 compiler imports the NativeBuffer local-object model as a compiler-owned subsystem'
$pointerPredicate = [regex]::Match($compilerSource,'(?s)function Test-SharnouNativePointerSourceType\s*\{(.*?)\n\}')
Assert-C42 ($pointerPredicate.Success -and $pointerPredicate.Groups[1].Value.Contains('NativePointer<U8>') -and $pointerPredicate.Groups[1].Value.Contains('NativePointer<I32>') -and -not $pointerPredicate.Groups[1].Value.Contains('NativeBuffer')) 'Compiler pointer-expression predicate never classifies NativeBuffer as a pointer'
Assert-C42 ($registry.MemoryManifest.limits.maximumBufferBytes -eq 4096 -and $registry.MemoryManifest.limits.guardBytes -eq 16) 'C1 memory registry retains 4096-byte maximum and 16-byte guards'
Assert-C42 ($localObjectSchema.'$schema' -ceq 'https://json-schema.org/draft/2020-12/schema' -and $localObjectSchema.additionalProperties -eq $false -and $localObjectSchema.required.Count -eq 49 -and $localObjectSchema.oneOf.Count -eq 3) 'Versioned local-object JSON Schema is closed, requires all 49 fields and admits exactly three C1 variants'
Assert-C42 (@($bufferU8.MemoryDescriptorVariants | Where-Object { $_.ElementType -ceq 'U8' -and $_.Access -ceq 'read_only' }).Count -eq 1) 'U8 read-only variant resolves uniquely from C1 identity registry'
Assert-C42 (@($bufferU8.MemoryDescriptorVariants | Where-Object { $_.ElementType -ceq 'U8' -and $_.Access -ceq 'write_only' }).Count -eq 1) 'U8 write-only variant resolves uniquely from C1 identity registry'
Assert-C42 (@($bufferI32.MemoryDescriptorVariants | Where-Object { $_.ElementType -ceq 'I32' -and $_.Access -ceq 'read_write' }).Count -eq 1) 'I32 read/write variant resolves uniquely from C1 identity registry'

$functionId = 'function:42:native_buffer_object_probe'
$buffers = @(
    [pscustomobject][ordered]@{ symbol_id=41; name='input_bytes'; element_type='U8'; capacity_bytes=1; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$functionId; access='read_only' },
    [pscustomobject][ordered]@{ symbol_id=42; name='output_bytes'; element_type='U8'; capacity_bytes=64; descriptor_offset=0x90; owner_scope_id=2; owner_function_id=$functionId; access='write_only' },
    [pscustomobject][ordered]@{ symbol_id=43; name='words'; element_type='I32'; capacity_bytes=40; descriptor_offset=0xA0; owner_scope_id=2; owner_function_id=$functionId; access='read_write' },
    [pscustomobject][ordered]@{ symbol_id=44; name='maximum_bytes'; element_type='U8'; capacity_bytes=4096; descriptor_offset=0xB0; owner_scope_id=3; owner_function_id=$functionId; access='read_only' }
)
$layout = New-SharnouNativeBufferFrameLayout -FunctionId $functionId -FrameBaseOffset 0x1200 -Buffers $buffers
Assert-C42 (Test-SharnouNativeBufferFrameLayout -Layout $layout) 'C4.1 planner layout is independently valid before object construction'
Assert-C42 ($layout.allocations.Count -eq 4) 'Four distinct compiler symbols map to four planner allocations'

$objects = [System.Collections.Generic.List[object]]::new()
foreach ($buffer in $buffers) {
    $object = New-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -SymbolId ([int]$buffer.symbol_id)
    Assert-C42 (Test-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -Object $object) "Independent object verifier accepts $($buffer.name)"
    Assert-C42 ($object.source_symbol_id -eq $buffer.symbol_id -and $object.source_name -ceq $buffer.name) "Object identity binds exact compiler symbol $($buffer.name)"
    Assert-C42 ($object.owner_function_id -ceq $functionId -and $object.frame_id -ceq $functionId -and $object.owner_scope_id -eq $buffer.owner_scope_id) "Object ownership binds function/frame/lexical scope for $($buffer.name)"
    Assert-C42 ($object.capacity_bytes -eq $buffer.capacity_bytes -and $object.element_count -eq ($buffer.capacity_bytes / $object.element_width_bytes)) "Capacity and quotient-derived element count are exact for $($buffer.name)"
    Assert-C42 ($object.descriptor_size_bytes -eq 16 -and $object.descriptor_alignment -eq 8 -and $object.descriptor_pointer_offset -eq $object.descriptor_offset -and $object.descriptor_capacity_offset -eq ($object.descriptor_offset + 8)) "16-byte descriptor fields are bound for $($buffer.name)"
    Assert-C42 ($object.pass_by_value -eq $false -and $object.local_only -and $object.type_kind -ceq 'NativeBuffer' -and $object.abi_class -ceq 'Aggregate') "Object $($buffer.name) cannot be confused with a pass-by-value pointer"
    Assert-C42 ($object.provenance -ceq 'compiler_local' -and $object.owner -ceq 'caller_frame' -and $object.lifetime -ceq 'lexical_scope' -and $object.borrow -ceq 'synchronous_call' -and -not $object.nullable) "Object $($buffer.name) retains closed provenance/lifetime rules"
    Assert-C42 ($object.guard_bytes -eq 16 -and $object.payload_offset -gt $object.leading_guard_offset -and $object.trailing_guard_offset -ge ($object.payload_offset + $object.capacity_bytes)) "Object $($buffer.name) links C4.1 payload and guard geometry"
    $objects.Add($object)
}
Assert-C42 ($objects[0].memory_descriptor_variant_name -ceq 'NativeBufferU8ReadOnly16') 'U8 read-only object binds its exact manifest variant'
Assert-C42 ($objects[1].memory_descriptor_variant_name -ceq 'NativeBufferU8WriteOnly16') 'U8 write-only object binds its exact manifest variant'
Assert-C42 ($objects[2].memory_descriptor_variant_name -ceq 'NativeBufferI32ReadWrite4') 'I32 read/write object binds its exact manifest variant'
Assert-C42 ($objects[3].capacity_bytes -eq 4096 -and $objects[3].memory_descriptor_template_capacity_bytes -eq 16) 'Runtime local extent derives from planner capacity, not the 16-byte C1 example template'
Assert-C42 ($objects[2].element_count -eq 10 -and $objects[2].element_width_bytes -eq 4) 'I32 count is recomputed from 40 bytes / 4-byte element width'
$objectPropertyNames = @($objects[0].PSObject.Properties.Name | Sort-Object)
$schemaPropertyNames = @($localObjectSchema.properties.PSObject.Properties.Name | Sort-Object)
Assert-C42 (($objectPropertyNames -join '|') -ceq ($schemaPropertyNames -join '|')) 'Runtime object property inventory matches the JSON Schema exactly'
Assert-C42 (($objects[0].descriptor_offset -lt $layout.frame_base_offset) -and ($objects[3].descriptor_offset -lt $layout.frame_base_offset)) 'Descriptor slots are distinct from payload/guard frame region'
Assert-C42 (($objects | ForEach-Object { $_.descriptor_offset } | Sort-Object -Unique).Count -eq 4) 'Each local object has a unique descriptor slot'
Assert-C42 (($objects | ForEach-Object { $_.source_symbol_id } | Sort-Object -Unique).Count -eq 4) 'Each local object has a unique source symbol identity'
Assert-C42 (($objects | Where-Object { $_.canonical_type -like 'NativePointer*' -or $_.abi_class -ceq 'Pointer' }).Count -eq 0) 'No NativeBuffer local object is represented as a NativePointer'
Assert-C42 (@($objects[0].PSObject.Properties.Name | Where-Object { $_ -in @('pointer_value','native_address','absolute_address') }).Count -eq 0) 'Local object metadata contains offsets but no materialized native address'

# The current C1 manifest admits exactly three concrete element/access variants.
# Other element/access combinations are rejected even though the generic policy
# list mentions all three access modes.
foreach ($unsupported in @(
    [pscustomobject]@{Element='U8';Access='read_write';Capacity=16;Id=51},
    [pscustomobject]@{Element='I32';Access='read_only';Capacity=16;Id=52},
    [pscustomobject]@{Element='I32';Access='write_only';Capacity=16;Id=53}
)) {
    $unsupportedLayout = New-C42SingleBufferLayout -ElementType $unsupported.Element -Access $unsupported.Access -Capacity $unsupported.Capacity -SymbolId $unsupported.Id
    Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $registry -Layout $unsupportedLayout -SymbolId $unsupported.Id } "unregistered $($unsupported.Element) $($unsupported.Access) variant" 'must resolve to exactly one C1 descriptor variant'
}
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -SymbolId 999 } 'unknown compiler symbol cannot bind to planner layout' 'exactly one layout request and allocation'

# Forged object-record fields must be detected against the C1 identity registry
# and the independently revalidated C4.1 planner output.
$mutations = @(
    @{Name='descriptor size changed';Field='descriptor_size_bytes';Value=8},
    @{Name='descriptor alignment changed';Field='descriptor_alignment';Value=16},
    @{Name='canonical type changed to pointer';Field='canonical_type';Value='NativePointer<U8>'},
    @{Name='semantic kind changed';Field='type_kind';Value='NativePointer'},
    @{Name='ABI class changed to pointer';Field='abi_class';Value='Pointer'},
    @{Name='width changed';Field='width_bits';Value=64},
    @{Name='pass-by-value enabled';Field='pass_by_value';Value=$true},
    @{Name='local-only disabled';Field='local_only';Value=$false},
    @{Name='OS-handle flag enabled';Field='is_os_handle';Value=$true},
    @{Name='storage changed to heap';Field='storage_kind';Value='Heap'},
    @{Name='descriptor variant forged';Field='memory_descriptor_variant_name';Value='UnreviewedVariant'},
    @{Name='element width changed';Field='element_width_bytes';Value=2},
    @{Name='element alignment changed';Field='element_alignment';Value=8},
    @{Name='access mode changed';Field='access';Value='read_write'},
    @{Name='nullable enabled';Field='nullable';Value=$true},
    @{Name='extent made dynamic';Field='extent';Value='dynamic'},
    @{Name='capacity changed';Field='capacity_bytes';Value=2},
    @{Name='element count changed';Field='element_count';Value=2},
    @{Name='guard width changed';Field='guard_bytes';Value=8},
    @{Name='provenance changed';Field='provenance';Value='numeric_address'},
    @{Name='owner changed';Field='owner';Value='unknown'},
    @{Name='lifetime changed';Field='lifetime';Value='module_lifetime'},
    @{Name='borrow changed';Field='borrow';Value='async'},
    @{Name='scope owner changed';Field='owner_scope_id';Value=99},
    @{Name='function owner changed';Field='owner_function_id';Value='function:999:foreign'},
    @{Name='frame ID changed';Field='frame_id';Value='other-frame'},
    @{Name='descriptor slot changed';Field='descriptor_offset';Value=0x88},
    @{Name='pointer field offset changed';Field='descriptor_pointer_offset';Value=0x90},
    @{Name='capacity field offset changed';Field='descriptor_capacity_offset';Value=0x98},
    @{Name='leading guard offset changed';Field='leading_guard_offset';Value=0x500},
    @{Name='payload offset changed';Field='payload_offset';Value=0x510},
    @{Name='trailing guard offset changed';Field='trailing_guard_offset';Value=0x520},
    @{Name='frame end linkage changed';Field='planner_frame_end_offset';Value=0x9999}
)
foreach ($mutation in $mutations) {
    $copy = Copy-C42Object $objects[0]
    $copy.PSObject.Properties[$mutation.Field].Value = $mutation.Value
    Reject-C42 { Test-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -Object $copy } $mutation.Name 'does not match the independently recomputed value'
}
$copy = Copy-C42Object $objects[0]
$copy | Add-Member -NotePropertyName forged_extra -NotePropertyValue 1
Reject-C42 { Test-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -Object $copy } 'unknown object property' 'missing or unknown properties'
$copy = Copy-C42Object $objects[0]
$copy.PSObject.Properties.Remove('borrow')
Reject-C42 { Test-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -Object $copy } 'missing object property' 'missing or unknown properties'
$copy = Copy-C42Object $objects[0]
$copy.schema = 'sharnou.compiler.native-buffer-local-object.v2'
Reject-C42 { Test-SharnouNativeBufferLocalObject -Registry $registry -Layout $layout -Object $copy } 'schema mutation' 'does not match the independently recomputed value'

# Registry adversaries: reject a forged ABI identity, missing variant and ambiguity.
$badRegistry = Copy-C42Registry $registry
$badRegistry.Identities['NativeBuffer<U8>'].PassByValue = $true
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $badRegistry -Layout $layout -SymbolId 41 } 'registry enables NativeBuffer by-value use' 'violates local-only NativeBuffer ABI policy'
$badRegistry = Copy-C42Registry $registry
$badRegistry.Identities['NativeBuffer<U8>'].MemoryDescriptorVariants = @()
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $badRegistry -Layout $layout -SymbolId 41 } 'missing descriptor variant' 'must resolve to exactly one C1 descriptor variant'
$badRegistry = Copy-C42Registry $registry
$variant = Copy-C42Object $badRegistry.Identities['NativeBuffer<U8>'].MemoryDescriptorVariants[0]
$badRegistry.Identities['NativeBuffer<U8>'].MemoryDescriptorVariants = @($badRegistry.Identities['NativeBuffer<U8>'].MemoryDescriptorVariants) + @($variant)
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $badRegistry -Layout $layout -SymbolId 41 } 'ambiguous descriptor variant' 'must resolve to exactly one C1 descriptor variant'
$badRegistry = Copy-C42Registry $registry
$badRegistry.Identities['NativeBuffer<U8>'].MemoryDescriptorVariants[0].GuardBytes = 8
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $badRegistry -Layout $layout -SymbolId 41 } 'registry guard policy tampered' 'violates the closed NativeBuffer object policy'

# A changed or detached layout record cannot be used to authorize an object.
$badLayout = Copy-C42Object $layout
$badLayout.allocations[0].descriptor_offset = 0x90
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $registry -Layout $badLayout -SymbolId 41 } 'detached planner descriptor offset' 'independently recomputed layout'
$badLayout = Copy-C42Object $layout
$badLayout.function_id = 'function:999:foreign'
Reject-C42 { New-SharnouNativeBufferLocalObject -Registry $registry -Layout $badLayout -SymbolId 41 } 'detached planner function identity' 'violates the v1 NativeBuffer policy'

# Preserve immutable test inputs and all reproducibility records with the artifact.
$sourceCopies = @(
    [pscustomobject]@{ Source=$manifestPath; Name='Win64NativeMemory.v1.json' },
    [pscustomobject]@{ Source=$schemaPath; Name='NativeBufferLocalObject.v1.schema.json' },
    [pscustomobject]@{ Source=$identityModule; Name='SharnouNativeTypeIdentity.psm1' },
    [pscustomobject]@{ Source=$layoutModule; Name='SharnouNativeBufferLayout.psm1' },
    [pscustomobject]@{ Source=$objectModule; Name='SharnouNativeBufferObjectModel.psm1' },
    [pscustomobject]@{ Source=$compilerPath; Name='SharnouCompiler.ps1' },
    [pscustomobject]@{ Source=$MyInvocation.MyCommand.Path; Name='Test-A4C4NativeBufferObjectModel.ps1' }
)
foreach ($copy in $sourceCopies) {
    Copy-Item -LiteralPath $copy.Source -Destination (Join-Path $sourceInputPath $copy.Name) -Force
}
[IO.File]::WriteAllText($layoutPath,($layout | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$layoutSha = Get-C42Sha256 $layoutPath
$recordEnvelope = [pscustomobject][ordered]@{
    schema='sharnou.compiler.native-buffer-local-object-set.v1'
    source_commit=$sourceSha.ToLowerInvariant()
    planner_schema=[string]$layout.schema
    planner_function_id=[string]$layout.function_id
    planner_frame_base_offset=[int]$layout.frame_base_offset
    planner_frame_end_offset=[int]$layout.frame_end_offset
    layout_sha256=$layoutSha
    objects=$objects.ToArray()
}
[IO.File]::WriteAllText($recordPath,($recordEnvelope | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$recordSha = Get-C42Sha256 $recordPath

$inputHashes = [pscustomobject][ordered]@{
    memory_manifest_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'Win64NativeMemory.v1.json')
    local_object_schema_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'NativeBufferLocalObject.v1.schema.json')
    identity_module_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'SharnouNativeTypeIdentity.psm1')
    layout_module_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'SharnouNativeBufferLayout.psm1')
    object_model_module_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'SharnouNativeBufferObjectModel.psm1')
    compiler_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'SharnouCompiler.ps1')
    test_sha256=Get-C42Sha256 (Join-Path $sourceInputPath 'Test-A4C4NativeBufferObjectModel.ps1')
    layout_record_sha256=$layoutSha
    object_record_set_sha256=$recordSha
}
$evidence = [pscustomobject][ordered]@{
    schema='sharnou.a4c4-native-buffer-object-model-evidence.v1'
    source_commit=$sourceSha.ToLowerInvariant()
    host=[pscustomobject][ordered]@{
        os=[Environment]::OSVersion.VersionString
        is_64_bit_os=[Environment]::Is64BitOperatingSystem
        powershell=$PSVersionTable.PSVersion.ToString()
        runtime=[Environment]::Version.ToString()
    }
    result='PASS_COMPILER_OWNED_BUFFER_LOCAL_OBJECT_MODEL_ONLY'
    positive_assertions=$script:Positive.Count
    negative_rejections=$script:Negative.Count
    total_assertions=($script:Positive.Count + $script:Negative.Count)
    failures=0
    admitted_variants=@('U8/read_only','U8/write_only','I32/read_write')
    object_count=$objects.Count
    planner=[pscustomobject][ordered]@{
        schema=[string]$layout.schema
        function_id=[string]$layout.function_id
        frame_base_offset=[int]$layout.frame_base_offset
        frame_end_offset=[int]$layout.frame_end_offset
        buffer_storage_bytes=[int]$layout.buffer_storage_bytes
    }
    hashes=$inputHashes
}
$evidenceJson = $evidence | ConvertTo-Json -Depth 32
[IO.File]::WriteAllText($evidencePath,$evidenceJson,[Text.UTF8Encoding]::new($false))

Write-Host "A4-C.4.2 positive assertions: $($script:Positive.Count)"
Write-Host "A4-C.4.2 negative rejections: $($script:Negative.Count)"
Write-Host "A4-C.4.2 total assertions: $($script:Positive.Count + $script:Negative.Count)"
Write-Host "A4-C.4.2 result: PASS_COMPILER_OWNED_BUFFER_LOCAL_OBJECT_MODEL_ONLY"
Write-Host "Layout SHA-256: $layoutSha"
Write-Host "Object record SHA-256: $recordSha"
Write-Host "Evidence SHA-256: $(Get-C42Sha256 $evidencePath)"
