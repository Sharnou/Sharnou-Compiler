[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$modulePath = Join-Path $root 'Tools\SharnouNativeMemory.psm1'
$abiModulePath = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
$manifestPath = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
$build = Join-Path $root 'Build\A4C1-NativeMemory'
New-Item -ItemType Directory -Path $build -Force | Out-Null

foreach ($path in @($modulePath,$abiModulePath,$manifestPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing A4-C.1 input: $path" }
}

Import-Module $modulePath -Force
Import-Module $abiModulePath -Force

$script:Passed = 0
$script:PositiveNames = [System.Collections.Generic.List[string]]::new()
$script:NegativeNames = [System.Collections.Generic.List[string]]::new()

function Assert-A4C1 {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) { throw "FAIL: $Name" }
    $script:Passed++
    $script:PositiveNames.Add($Name)
    Write-Host "PASS: $Name"
}

$script:ExpectedRejectionFragments = @{
    'pointer width truncation' = 'exactly eight bytes'
    'pointer ABI alignment mismatch' = 'eight-byte ABI alignment'
    'unsupported pointee type' = 'unsupported or non-canonical pointee'
    'pointee width substitution' = 'incorrect pointee width'
    'pointee alignment substitution' = 'incorrect pointee alignment'
    'unregistered pointer access mode' = 'unsupported access mode'
    'non-boolean nullability' = 'nullable must be a JSON boolean'
    'pointer owner/provenance mismatch' = 'requires caller_frame'
    'pointer lifetime mismatch' = 'requires caller_frame'
    'asynchronous retention rejected' = 'requires caller_frame'
    'unknown pointer field rejected' = 'missing or unknown properties'
    'missing pointer field rejected' = 'missing or unknown properties'
    'buffer element-width substitution' = 'incorrect element width'
    'unsupported buffer element type' = 'unsupported or non-canonical element'
    'buffer element-count/capacity mismatch' = 'does not equal the exact bounded capacity count'
    'buffer element-count overflow' = 'does not equal the exact bounded capacity count'
    'zero-capacity buffer' = 'capacity is outside'
    'negative-capacity buffer' = 'capacity is outside'
    'over-limit buffer capacity' = 'capacity is outside'
    'dynamic/unbounded buffer extent' = 'fixed compile-time extent'
    'nullable buffer rejected' = 'must be non-null'
    'guard extent drift' = 'reserve exactly'
    'buffer descriptor-size mismatch' = '16-byte pointer/byte-capacity descriptor'
    'buffer owner/provenance mismatch' = 'requires caller_frame'
    'unknown buffer field rejected' = 'missing or unknown properties'
    'missing buffer guard field rejected' = 'missing or unknown properties'
    'unregistered buffer access mode' = 'unsupported access mode'
    'manifest rejects HANDLE as memory pointee' = 'unsupported or non-canonical pointee'
    'manifest rejects unbounded capacity policy' = 'outside the fixed 1..4096 byte v1 policy'
    'manifest rejects capacity policy widened above 4096 bytes' = 'outside the fixed 1..4096 byte v1 policy'
    'descriptor validator rejects caller-widened capacity ceiling' = 'MaximumBufferBytes must be within 1..4096'
    'manifest rejects duplicate JSON property names' = 'duplicate property'
    'manifest rejects malformed UTF-8' = 'not valid UTF-8'
}

function Assert-A4C1Rejected {
    param([scriptblock]$Action,[string]$Name)
    if (-not $script:ExpectedRejectionFragments.ContainsKey($Name)) {
        throw "A4-C.1 negative assertion has no expected diagnostic: $Name"
    }
    $caughtMessage = $null
    try { $null = & $Action } catch { $caughtMessage = [string]$_.Exception.Message }
    if ($null -eq $caughtMessage) {
        throw "A4-C.1 accepted invalid descriptor: $Name"
    }
    $expectedFragment = [string]$script:ExpectedRejectionFragments[$Name]
    if ($caughtMessage.IndexOf($expectedFragment,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "A4-C.1 rejected '$Name' for an unexpected reason. Expected diagnostic fragment '$expectedFragment'; actual '$caughtMessage'."
    }
    $script:NegativeNames.Add($Name)
    $script:Passed++
    Write-Host "PASS (rejected for expected diagnostic): $Name"
}

function Copy-A4C1Object {
    param([object]$Value)
    return ($Value | ConvertTo-Json -Depth 20 | ConvertFrom-Json)
}

$loaded = Read-SharnouNativeMemoryManifest -Path $manifestPath
$manifest = $loaded.Manifest
$types = $manifest.types

Assert-A4C1 ($manifest.schema -ceq 'sharnou.native.win64-memory.v1') 'versioned native-memory manifest schema'
Assert-A4C1 ($manifest.target.architecture -ceq 'AMD64' -and $manifest.target.format -ceq 'PE32+') 'AMD64 PE32+ target identity'
Assert-A4C1 ($loaded.MaximumBufferBytes -eq 4096 -and $loaded.GuardBytes -eq 16) 'global capacity and guard policy'
Assert-A4C1 ($loaded.Descriptors.Count -eq 5) 'exact reviewed descriptor inventory'

$u8Pointer = Get-SharnouNativeMemoryTypeDescriptor -TypeName 'NativePointerU8ReadOnly' -Definition $types.NativePointerU8ReadOnly
Assert-A4C1 ($u8Pointer.CanonicalType -ceq 'NativePointer<U8>' -and $u8Pointer.AbiClass -ceq 'Pointer' -and $u8Pointer.WidthBits -eq 64) 'NativePointer<U8> is a distinct 64-bit ABI pointer'
Assert-A4C1 ($u8Pointer.Kind -ceq 'NativePointer' -and -not $u8Pointer.IsOsHandle -and $u8Pointer.PassByValue) 'NativePointer is not an OS HANDLE'
$handle = Get-SharnouWin64TypeDescriptor -TypeName 'HANDLE'
Assert-A4C1 ($handle.Kind -ceq 'Handle' -and $handle.AbiClass -ceq 'Pointer' -and $handle.CanonicalType -ceq 'HANDLE') 'existing HANDLE identity remains unchanged and distinct'
$scalarI32 = Get-SharnouWin64TypeDescriptor -TypeName 'I32'
Assert-A4C1 ($scalarI32.Kind -ceq 'Scalar' -and $scalarI32.AbiClass -ceq 'Integer' -and $scalarI32.WidthBits -eq 32 -and $u8Pointer.Kind -cne $scalarI32.Kind) 'NativePointer remains distinct from scalar I32'
$i32Pointer = Get-SharnouNativeMemoryTypeDescriptor -TypeName 'NativePointerI32ReadWrite' -Definition $types.NativePointerI32ReadWrite
Assert-A4C1 ($i32Pointer.PointeeType -ceq 'I32' -and $i32Pointer.PointeeWidthBytes -eq 4 -and $i32Pointer.PointeeAlignment -eq 4 -and $i32Pointer.Kind -cne $scalarI32.Kind) 'I32 pointer binds pointee width, alignment and scalar separation'

$u8Buffer = Get-SharnouNativeMemoryTypeDescriptor -TypeName 'NativeBufferU8ReadOnly16' -Definition $types.NativeBufferU8ReadOnly16
Assert-A4C1 ($u8Buffer.CanonicalType -ceq 'NativeBuffer<U8>' -and $u8Buffer.DescriptorSizeBytes -eq 16) 'NativeBuffer is a 16-byte pointer/capacity descriptor'
Assert-A4C1 ($u8Buffer.AbiClass -ceq 'Aggregate' -and -not $u8Buffer.PassByValue -and $u8Buffer.LocalOnly) 'NativeBuffer is local-only and cannot be passed by value'
Assert-A4C1 ($u8Buffer.CapacityBytes -eq 16 -and $u8Buffer.ElementCount -eq 16 -and $u8Buffer.GuardBytes -eq 16) 'U8 buffer capacity, count and guard are exact'
$i32Buffer = Get-SharnouNativeMemoryTypeDescriptor -TypeName 'NativeBufferI32ReadWrite4' -Definition $types.NativeBufferI32ReadWrite4
Assert-A4C1 ($i32Buffer.CapacityBytes -eq 16 -and $i32Buffer.ElementCount -eq 4 -and $i32Buffer.ElementWidthBytes -eq 4) 'I32 buffer count matches byte capacity'

$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.size = 4
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointer width truncation'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.alignment = 4
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointer ABI alignment mismatch'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.pointeeType = 'VOID'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unsupported pointee type'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.pointeeWidthBytes = 4
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointee width substitution'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.pointeeAlignment = 4
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointee alignment substitution'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.access = 'execute'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unregistered pointer access mode'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.nullable = 'false'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'non-boolean nullability'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.owner = 'global'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointer owner/provenance mismatch'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.lifetime = 'process_forever'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'pointer lifetime mismatch'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.borrow = 'async'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'asynchronous retention rejected'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad | Add-Member -NotePropertyName unreviewed -NotePropertyValue $true
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unknown pointer field rejected'
$bad = Copy-A4C1Object $types.NativePointerU8ReadOnly
$bad.PSObject.Properties.Remove('nullable')
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'missing pointer field rejected'

$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.elementWidthBytes = 4
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer element-width substitution'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.elementType = 'HANDLE'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unsupported buffer element type'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.elementCount = 15
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer element-count/capacity mismatch'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.capacityBytes = -16
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'negative-capacity buffer'
$bad = Copy-A4C1Object $types.NativeBufferI32ReadWrite4
$bad.elementCount = [long]::MaxValue
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer element-count overflow'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.capacityBytes = 0
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'zero-capacity buffer'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.capacityBytes = 8192
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad -MaximumBufferBytes 4096 } 'over-limit buffer capacity'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.extent = 'dynamic'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'dynamic/unbounded buffer extent'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.nullable = $true
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'nullable buffer rejected'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.guardBytes = 8
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'guard extent drift'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.descriptorSize = 8
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer descriptor-size mismatch'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.owner = 'module'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer owner/provenance mismatch'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad | Add-Member -NotePropertyName unbounded -NotePropertyValue $true
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unknown buffer field rejected'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.PSObject.Properties.Remove('guardBytes')
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'missing buffer guard field rejected'
$bad = Copy-A4C1Object $types.NativeBufferU8WriteOnly16
$bad.access = 'read_exec'
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'unregistered buffer access mode'

$manifestCopy = Copy-A4C1Object $manifest
$manifestCopy.types.NativePointerU8ReadOnly.pointeeType = 'HANDLE'
$tempManifest = Join-Path $build 'invalid-native-memory-manifest.json'
[IO.File]::WriteAllText($tempManifest,($manifestCopy | ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Assert-A4C1Rejected { Read-SharnouNativeMemoryManifest -Path $tempManifest } 'manifest rejects HANDLE as memory pointee'

$manifestCopy = Copy-A4C1Object $manifest
$manifestCopy.limits.maximumBufferBytes = 1048576
[IO.File]::WriteAllText($tempManifest,($manifestCopy | ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Assert-A4C1Rejected { Read-SharnouNativeMemoryManifest -Path $tempManifest } 'manifest rejects unbounded capacity policy'

$manifestCopy = Copy-A4C1Object $manifest
$manifestCopy.limits.maximumBufferBytes = 8192
[IO.File]::WriteAllText($tempManifest,($manifestCopy | ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Assert-A4C1Rejected { Read-SharnouNativeMemoryManifest -Path $tempManifest } 'manifest rejects capacity policy widened above 4096 bytes'

Assert-A4C1Rejected {
    Get-SharnouNativeMemoryTypeDescriptor -TypeName 'widened' -Definition $types.NativeBufferU8ReadOnly16 -MaximumBufferBytes 8192
} 'descriptor validator rejects caller-widened capacity ceiling'

$originalManifestText = [IO.File]::ReadAllText($manifestPath)
$duplicateManifestText = $originalManifestText.Replace('"kind": "native_pointer"', '"kind": "native_pointer", "kind": "native_pointer"')
[IO.File]::WriteAllText($tempManifest,$duplicateManifestText,[Text.UTF8Encoding]::new($false))
Assert-A4C1Rejected { Read-SharnouNativeMemoryManifest -Path $tempManifest } 'manifest rejects duplicate JSON property names'

$manifestBytes = [IO.File]::ReadAllBytes($manifestPath)
$invalidUtf8 = [byte[]]@(0xC3,0x28) + $manifestBytes
[IO.File]::WriteAllBytes($tempManifest,$invalidUtf8)
Assert-A4C1Rejected { Read-SharnouNativeMemoryManifest -Path $tempManifest } 'manifest rejects malformed UTF-8'

$negativeFixtureHash = (Get-FileHash $tempManifest -Algorithm SHA256).Hash.ToLowerInvariant()

$manifestBytes = [IO.File]::ReadAllBytes($manifestPath)
$sha = [Security.Cryptography.SHA256]::Create()
try { $manifestHash = ([BitConverter]::ToString($sha.ComputeHash($manifestBytes))).Replace('-','').ToLowerInvariant() }
finally { $sha.Dispose() }
$moduleHash = (Get-FileHash $modulePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testHash = (Get-FileHash $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$sourceSha = (git -C $root rev-parse HEAD).Trim()

$report = [ordered]@{
    schema = 'sharnou.a4c1.native-memory-contract-evidence/1'
    source_head_sha = $sourceSha
    powershell_version = [string]$PSVersionTable.PSVersion
    powershell_edition = [string]$PSVersionTable.PSEdition
    framework_description = [Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
    operating_system = [Environment]::OSVersion.VersionString
    process_architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
    negative_fixture_sha256 = $negativeFixtureHash
    manifest_sha256 = $manifestHash
    module_sha256 = $moduleHash
    test_sha256 = $testHash
    positive_assertions = $script:PositiveNames.Count
    negative_assertions = $script:NegativeNames.Count
    total_assertions = $script:Passed
    failed_assertions = 0
    result = 'PASS_CONTRACT_ONLY'
    positive_names = @($script:PositiveNames.ToArray())
    rejected_mutations = @($script:NegativeNames.ToArray())
}
$evidencePath = Join-Path $build 'a4c1-native-memory-contract-evidence.json'
[IO.File]::WriteAllText($evidencePath,($report | ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))

Write-Host "A4-C.1 result: PASS_CONTRACT_ONLY ($($script:Passed) assertions, $($script:NegativeNames.Count) negative cases)."
Write-Host "Evidence: $evidencePath"
