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

function Assert-A4C1Rejected {
    param([scriptblock]$Action,[string]$Name)
    $rejected = $false
    try { $null = & $Action } catch { $rejected = $true }
    if (-not $rejected) { throw "A4-C.1 accepted invalid descriptor: $Name" }
    $script:NegativeNames.Add($Name)
    $script:Passed++
    Write-Host "PASS (rejected): $Name"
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
$i32Pointer = Get-SharnouNativeMemoryTypeDescriptor -TypeName 'NativePointerI32ReadWrite' -Definition $types.NativePointerI32ReadWrite
Assert-A4C1 ($i32Pointer.PointeeType -ceq 'I32' -and $i32Pointer.PointeeWidthBytes -eq 4 -and $i32Pointer.PointeeAlignment -eq 4) 'I32 pointer binds pointee width and alignment'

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
$bad.elementCount = 15
Assert-A4C1Rejected { Get-SharnouNativeMemoryTypeDescriptor -TypeName bad -Definition $bad } 'buffer element-count/capacity mismatch'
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
