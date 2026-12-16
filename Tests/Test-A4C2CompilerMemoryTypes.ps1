[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$identityModule = Join-Path $root 'Tools\SharnouNativeTypeIdentity.psm1'
$abiModule = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
$memoryManifest = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
$signatureManifest = Join-Path $root 'Manifests\Win64NativeMemorySignatures.v1.json'
$schemaPath = Join-Path $root 'Schemas\Native\Win64NativeMemorySignatures.v1.schema.json'
$positive = Join-Path $PSScriptRoot 'A4C2\NativePointerTypes.sharnou'
$build = Join-Path $root 'Build\A4C2-CompilerMemoryTypes'
$dll = Join-Path $build 'NativePointerTypes.dll'
$evidencePath = Join-Path $build 'a4c2-compiler-memory-types-evidence.json'

foreach ($path in @($compiler,$verifier,$identityModule,$abiModule,$memoryManifest,$signatureManifest,$schemaPath,$positive)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing A4-C.2 test input: $path" }
}

New-Item -ItemType Directory -Path $build -Force | Out-Null
Import-Module -Name $identityModule -Force -ErrorAction Stop
Import-Module -Name $abiModule -Force -ErrorAction Stop

$script:Positive = [System.Collections.Generic.List[string]]::new()
$script:Negative = [System.Collections.Generic.List[string]]::new()
function Assert-C2 {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) { throw "A4-C.2 positive assertion failed: $Name" }
    $script:Positive.Add($Name)
    Write-Host "PASS: $Name"
}
function Assert-C2Rejected {
    param([scriptblock]$Action,[string]$Name,[string]$ExpectedDiagnostic)
    $caught = $null
    try { $null = & $Action } catch { $caught = [string]$_.Exception.Message }
    if ($null -eq $caught) { throw "A4-C.2 accepted invalid contract: $Name" }
    if ($caught.IndexOf($ExpectedDiagnostic,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "A4-C.2 rejected '$Name' for the wrong reason. Expected '$ExpectedDiagnostic'; actual '$caught'."
    }
    $script:Negative.Add($Name)
    Write-Host "PASS (expected rejection): $Name"
}
function Copy-C2Object {
    param([object]$Object)
    return ($Object | ConvertTo-Json -Depth 32 | ConvertFrom-Json)
}
function Get-C2Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# Load the compiler-owned memory descriptor and closed native-signature registries.
$registry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot $root
$pointerU8 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativePointer<U8>'
$pointerI32 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativePointer<I32>'
$handle = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'Handle'
$integer = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'Integer'
$bufferU8 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativeBuffer<U8>'
$bufferI32 = Get-SharnouNativeTypeIdentity -Registry $registry -TypeName 'NativeBuffer<I32>'

Assert-C2 ($pointerU8.Kind -ceq 'NativePointer' -and $pointerU8.AbiClass -ceq 'Pointer' -and $pointerU8.WidthBits -eq 64 -and $pointerU8.PassByValue -and -not $pointerU8.IsOsHandle) 'NativePointer<U8> has distinct 64-bit data-pointer identity'
Assert-C2 ($pointerI32.Kind -ceq 'NativePointer' -and $pointerI32.WidthBits -eq 64 -and $pointerI32.MemoryDescriptor.PointeeType -ceq 'I32') 'NativePointer<I32> binds exact I32 pointee'
Assert-C2 ($handle.Kind -ceq 'Handle' -and $handle.CanonicalType -ceq 'HANDLE' -and $handle.WidthBits -eq 64 -and $handle.IsOsHandle) 'Handle remains a distinct 64-bit OS resource identity'
Assert-C2 ($integer.Kind -ceq 'Scalar' -and $integer.AbiClass -ceq 'Integer' -and $integer.WidthBits -eq 32 -and $pointerU8.Kind -cne $integer.Kind) 'NativePointer cannot collapse into 32-bit Integer identity'
Assert-C2 ($pointerU8.Kind -cne $handle.Kind -and $pointerU8.CanonicalType -cne $handle.CanonicalType) 'NativePointer cannot collapse into HANDLE identity'
Assert-C2 ($bufferU8.Kind -ceq 'NativeBuffer' -and $bufferU8.AbiClass -ceq 'Aggregate' -and $bufferU8.WidthBits -eq 128 -and -not $bufferU8.PassByValue -and $bufferU8.LocalOnly) 'NativeBuffer<U8> is local-only and prohibited as Win64 by-value argument'
Assert-C2 (@($bufferU8.MemoryDescriptorVariants).Count -eq 2 -and @($bufferU8.PermittedAccessModes).Count -eq 2) 'NativeBuffer<U8> has one canonical identity with distinct reviewed access variants'
Assert-C2 ($bufferI32.Kind -ceq 'NativeBuffer' -and $bufferI32.MemoryDescriptor.ElementType -ceq 'I32' -and -not $bufferI32.PassByValue) 'NativeBuffer<I32> preserves its own identity and is not pass-by-value'
Assert-C2 ($registry.MemoryManifest.limits.maximumBufferBytes -eq 4096 -and $registry.MemoryManifest.limits.guardBytes -eq 16) 'Compiler registry preserves C1 4096-byte and 16-byte guard policy'

$expectedSymbols = @('SharnouProbeReadU8','SharnouProbeReadI32','SharnouProbeReadU8Span','SharnouProbeWriteI32Span')
Assert-C2 ($registry.Signatures.Count -eq 4) 'Exactly four compiler-owned native memory signatures are registered'
foreach ($symbol in $expectedSymbols) {
    $signature = Resolve-SharnouNativeMemorySignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $symbol
    Assert-C2 ($signature.ExecutionStatus -ceq 'DESCRIPTOR_ONLY' -and $signature.CallingConvention -ceq 'MicrosoftX64' -and -not $signature.IsVariadic) "Closed signature $symbol resolves as descriptor-only Microsoft x64"
}
$readU8 = Resolve-SharnouNativeMemorySignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8'
Assert-C2 ($readU8.Parameters[0].Type -ceq 'NativePointer<U8>' -and $readU8.Parameters[0].TypeDescriptor.WidthBits -eq 64 -and $readU8.Parameters[0].TypeDescriptor.Kind -ceq 'NativePointer') 'Closed U8 probe signature carries exact NativePointer descriptor'
$writeSpan = Resolve-SharnouNativeMemorySignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeWriteI32Span'
Assert-C2 ($writeSpan.Parameters[0].Type -ceq 'NativePointer<I32>' -and $writeSpan.Parameters[1].Type -ceq 'U64' -and $writeSpan.Parameters[1].WidthBits -eq 64) 'Bounded I32 span signature separates pointer and unsigned capacity'
Assert-C2 (Assert-SharnouNativeMemorySignatureArgumentTypes -Signature $readU8 -ArgumentTypes @('NativePointer<U8>')) 'Exact pointer signature parameter list accepted'
Assert-C2 (Assert-SharnouNativeMemorySignatureArgumentTypes -Signature $writeSpan -ArgumentTypes @('NativePointer<I32>','U64')) 'Exact pointer/length pair accepted'
Assert-C2Rejected { Assert-SharnouNativeMemorySignatureArgumentTypes -Signature $readU8 -ArgumentTypes @('Integer') } 'scalar cannot satisfy pointer signature' 'must be'
Assert-C2Rejected { Resolve-SharnouNativeMemorySignature -Registry $registry -Module 'KERNEL32.dll' -Symbol 'ReadFile' } 'unregistered module and symbol rejected' 'Unregistered Sharnou native-memory signature'
Assert-C2Rejected { Resolve-SharnouNativeMemorySignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'UnreviewedProbe' } 'unregistered symbol rejected' 'Unregistered Sharnou native-memory signature'

# Verify that the existing ABI planner classifies a pointer and its length separately.
$writePlan = Get-SharnouWin64CallPlan -Signature $writeSpan -ArgumentCount 2
Assert-C2 ($writePlan.Arguments[0].AbiClass -ceq 'Pointer' -and $writePlan.Arguments[0].WidthBits -eq 64 -and $writePlan.Arguments[0].Register -ceq 'RCX') 'NativePointer<I32> is planned as full-width RCX pointer'
Assert-C2 ($writePlan.Arguments[1].WidthBits -eq 64 -and $writePlan.Arguments[1].Register -ceq 'RDX') 'Span capacity is a separate 64-bit RDX integer'
$fiveParameters = [System.Collections.Generic.List[object]]::new()
for ($i=0; $i -lt 5; $i++) {
    if ($i -eq 4) { $d = $pointerI32; $type = 'NativePointer<I32>' }
    else { $d = Get-SharnouWin64TypeDescriptor -TypeName 'U64'; $type = 'U64' }
    $fiveParameters.Add([pscustomobject]@{Ordinal=$i;Name="arg$i";Type=$type;CanonicalType=$d.CanonicalType;TypeDescriptor=$d;AbiClass=$d.AbiClass;WidthBits=$d.WidthBits;Signed=$d.Signed})
}
$syntheticFive = [pscustomobject]@{Version=1;Architecture='AMD64';CallingConvention='MicrosoftX64';IsVariadic=$false;Parameters=$fiveParameters.ToArray();ParameterCount=5;ReturnCanonicalType='U32';ReturnDescriptor=(Get-SharnouWin64TypeDescriptor -TypeName 'U32')}
$fivePlan = Get-SharnouWin64CallPlan -Signature $syntheticFive -ArgumentCount 5
Assert-C2 ($fivePlan.Arguments[4].Location -ceq 'Stack' -and $fivePlan.Arguments[4].StackOffset -eq 0x20 -and $fivePlan.Arguments[4].WidthBits -eq 64 -and $fivePlan.Arguments[4].AbiClass -ceq 'Pointer') 'Fifth NativePointer argument retains 64-bit stack classification at RSP+0x20'

# Mutate a private signature-manifest copy and prove that policy drift fails closed.
$tempRoot = Join-Path $build 'MutationRoot'
$null = New-Item -ItemType Directory -Path (Join-Path $tempRoot 'Tools') -Force
$null = New-Item -ItemType Directory -Path (Join-Path $tempRoot 'Manifests') -Force
Copy-Item -LiteralPath $abiModule -Destination (Join-Path $tempRoot 'Tools\SharnouWin64Abi.psm1') -Force
Copy-Item -LiteralPath $identityModule -Destination (Join-Path $tempRoot 'Tools\SharnouNativeTypeIdentity.psm1') -Force
Copy-Item -LiteralPath $memoryManifest -Destination (Join-Path $tempRoot 'Manifests\Win64NativeMemory.v1.json') -Force
$signatureObject = Get-Content -LiteralPath $signatureManifest -Raw -Encoding UTF8 | ConvertFrom-Json
$mutations = @(
    [pscustomobject]@{Name='unreviewed DLL rejected';Change={param($m) $m.allowedModules=@('KERNEL32.dll')};Expected='module allow-list is closed'},
    [pscustomobject]@{Name='unreviewed symbol rejected';Change={param($m) $m.signatures[0].symbol='UnreviewedSymbol'};Expected='Unregistered native memory module/symbol'},
    [pscustomobject]@{Name='alias substitution rejected';Change={param($m) $m.signatures[0].alias='native_memory_probe_unreviewed'};Expected='differs from its compiler-owned v1 declaration'},
    [pscustomobject]@{Name='NativeBuffer substitution rejected';Change={param($m) $m.signatures[0].parameters[0].type='NativeBuffer<U8>'};Expected='wrong pointer identity/descriptor'},
    [pscustomobject]@{Name='pointee descriptor substitution rejected';Change={param($m) $m.signatures[0].parameters[0].descriptor='NativePointerI32ReadWrite'};Expected='wrong pointer identity/descriptor'},
    [pscustomobject]@{Name='weakened access rejected';Change={param($m) $m.signatures[0].parameters[0].access='write_only'};Expected='weakens access'},
    [pscustomobject]@{Name='nullable pointer rejected';Change={param($m) $m.signatures[0].parameters[0].nullable=$true};Expected='weakens access'},
    [pscustomobject]@{Name='asynchronous borrow rejected';Change={param($m) $m.signatures[0].parameters[0].borrow='async'};Expected='weakens access'},
    [pscustomobject]@{Name='active native execution rejected';Change={param($m) $m.signatures[0].executionStatus='ENABLED'};Expected='differs from its compiler-owned v1 declaration'},
    [pscustomobject]@{Name='duplicate signature rejected';Change={param($m) $m.signatures[1].symbol=$m.signatures[0].symbol};Expected='Native memory symbols and aliases must be unique'}
)
foreach ($mutation in $mutations) {
    $copy = Copy-C2Object $signatureObject
    & $mutation.Change $copy
    $path = Join-Path $tempRoot 'Manifests\Win64NativeMemorySignatures.v1.json'
    [IO.File]::WriteAllText($path,($copy | ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
    Assert-C2Rejected { Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot $tempRoot } $mutation.Name $mutation.Expected
}

# Compile a DLL with typed pointers and a HANDLE parameter, then inspect its raw PE code.
if (Test-Path -LiteralPath $dll) { Remove-Item -LiteralPath $dll -Force }
$compileSucceeded = $true
$compileOutput = @()
try {
    $compileOutput = @(& $compiler -Source $positive -Output $dll -OutputKind DynamicLibrary 2>&1)
    $compileSucceeded = $?
} catch {
    $compileSucceeded = $false
    $compileOutput += [string]$_.Exception.Message
}
if (-not $compileSucceeded -or -not (Test-Path -LiteralPath $dll -PathType Leaf)) {
    throw "A4-C.2 positive compiler fixture failed: $($compileOutput -join [Environment]::NewLine)"
}
Assert-C2 $true 'Compiler emits a DLL for NativePointer<U8>, NativePointer<I32> and HANDLE parameters'
& $verifier -Path $dll -ImageKind DynamicLibrary
if (-not $?) { throw 'A4-C.2 generated dynamic library failed repository PE verification.' }
Assert-C2 $true 'Repository PE verifier accepts typed native pointer/handle DLL'

$nativeAuditPath = $dll + '.native-types.json'
Assert-C2 (Test-Path -LiteralPath $nativeAuditPath -PathType Leaf) 'Compiler emits an AST/native-type identity evidence sidecar'
$nativeAudit = Get-Content -LiteralPath $nativeAuditPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-C2 ($nativeAudit.schema -ceq 'sharnou.compiler.native-type-audit/1' -and $nativeAudit.source_commit -match '^[a-f0-9]{40}$') 'AST type audit binds schema and exact compiler source commit'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'NativePointer<U8>' }).Count -gt 0) 'AST audit records NativePointer<U8> typed expression uses'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'NativePointer<I32>' }).Count -gt 0) 'AST audit records NativePointer<I32> typed expression uses'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'HANDLE' -and $_.is_os_handle }).Count -gt 0) 'AST audit records HANDLE separately from data pointers'
Assert-C2 (@($nativeAudit.identities | Where-Object { $_.canonical_type -ceq 'NativeBuffer<U8>' -and -not $_.pass_by_value -and $_.local_only }).Count -eq 1) 'AST audit records one canonical local-only NativeBuffer<U8> identity'
Assert-C2 (@($nativeAudit.signatures | Where-Object { $_.execution_status -cne 'DESCRIPTOR_ONLY' }).Count -eq 0 -and @($nativeAudit.signatures).Count -eq 4) 'Compiler audit keeps all four memory signatures descriptor-only'

$image = [IO.File]::ReadAllBytes($dll)
$peOffset = [int][BitConverter]::ToUInt32($image,0x3C)
$sectionCount = [int][BitConverter]::ToUInt16($image,$peOffset+6)
$optionalSize = [int][BitConverter]::ToUInt16($image,$peOffset+20)
$sectionTable = $peOffset + 24 + $optionalSize
$textSection = $null
for ($i=0; $i -lt $sectionCount; $i++) {
    $header = $sectionTable + (40*$i)
    $name = [Text.Encoding]::ASCII.GetString($image,$header,8).Trim([char[]]@(0))
    if ($name -ceq '.text') {
        $textSection = [pscustomobject]@{RawOffset=[int][BitConverter]::ToUInt32($image,$header+20);RawSize=[int][BitConverter]::ToUInt32($image,$header+16)}
        break
    }
}
Assert-C2 ($null -ne $textSection -and $textSection.RawOffset -ge 0 -and ($textSection.RawOffset+$textSection.RawSize) -le $image.Length) 'Independent PE reader maps .text within file bounds'
$textBytes = [byte[]]$image[$textSection.RawOffset..($textSection.RawOffset+$textSection.RawSize-1)]
function Contains-C2Bytes {
    param([byte[]]$Haystack,[byte[]]$Needle)
    if ($Needle.Length -gt $Haystack.Length) { return $false }
    for ($offset=0; $offset -le ($Haystack.Length-$Needle.Length); $offset++) {
        $match = $true
        for ($j=0; $j -lt $Needle.Length; $j++) { if ($Haystack[$offset+$j] -ne $Needle[$j]) { $match=$false; break } }
        if ($match) { return $true }
    }
    return $false
}
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0x8D))) 'Generated code contains 64-bit RCX parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0x95))) 'Generated code contains 64-bit RDX parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x4C,0x89,0x85))) 'Generated code contains 64-bit R8 parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x8B,0x85))) 'Generated code contains 64-bit local pointer reload'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0xC1))) 'Generated code contains 64-bit pointer forwarding into RCX'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0xC2))) 'Generated code contains 64-bit pointer forwarding into RDX'

# No probe module import or pointer runtime was added in this descriptor-only milestone.
Assert-C2 (([Text.Encoding]::ASCII.GetString($image) -notmatch 'SharnouNativeMemoryProbe\.dll|native_memory_probe_')) 'Descriptor-only signature manifest does not add PE imports or probe aliases'

# Invalid source types must fail before output image creation.
$negativeCases = @(
    [pscustomobject]@{File='RejectIntegerToNativePointer.sharnou';Expected='must be NativePointer<U8>'},
    [pscustomobject]@{File='RejectHandleToNativePointer.sharnou';Expected='must be NativePointer<U8>'},
    [pscustomobject]@{File='RejectWrongPointee.sharnou';Expected='must be NativePointer<I32>'},
    [pscustomobject]@{File='RejectNativeBufferByValue.sharnou';Expected='NativeBuffer<T> is a compiler-local descriptor'},
    [pscustomobject]@{File='RejectHandleToInteger.sharnou';Expected='must be Integer'},
    [pscustomobject]@{File='RejectPointerPrint.sharnou';Expected='print does not accept native handle or memory-pointer'},
    [pscustomobject]@{File='RejectPointerAssignment.sharnou';Expected='Assignment changes variable'}
)
foreach ($case in $negativeCases) {
    $sourcePath = Join-Path $PSScriptRoot ('A4C2\' + $case.File)
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { throw "Missing negative source fixture: $sourcePath" }
    $outputPath = Join-Path $build ([IO.Path]::GetFileNameWithoutExtension($case.File) + '.dll')
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    $succeeded = $true
    $output = @()
    try {
        $output = @(& $compiler -Source $sourcePath -Output $outputPath -OutputKind DynamicLibrary 2>&1)
        $succeeded = $?
    } catch {
        $succeeded = $false
        $output += [string]$_.Exception.Message
    }
    $outputText = $output -join [Environment]::NewLine
    if ($succeeded) { throw "Invalid A4-C.2 fixture compiled successfully: $($case.File)" }
    if (Test-Path -LiteralPath $outputPath -PathType Leaf) { throw "Invalid A4-C.2 fixture emitted an output image: $($case.File)" }
    if ($outputText.IndexOf($case.Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "A4-C.2 fixture '$($case.File)' failed for an unexpected diagnostic. Expected '$($case.Expected)'. Actual: $outputText"
    }
    $script:Negative.Add("source rejects $($case.File)")
    Write-Host "PASS (source-located diagnostic): $($case.File)"
}

$sourceHead = (git -C $root rev-parse HEAD).Trim()
$report = [ordered]@{
    schema = 'sharnou.a4c2.compiler-memory-types-evidence/1'
    source_head_sha = $sourceHead
    powershell_version = [string]$PSVersionTable.PSVersion
    module_sha256 = Get-C2Sha256 $identityModule
    memory_manifest_sha256 = Get-C2Sha256 $memoryManifest
    signature_manifest_sha256 = Get-C2Sha256 $signatureManifest
    signature_schema_sha256 = Get-C2Sha256 $schemaPath
    test_sha256 = Get-C2Sha256 $PSCommandPath
    native_type_audit_sha256 = Get-C2Sha256 $nativeAuditPath
    positive_assertions = $script:Positive.Count
    negative_assertions = $script:Negative.Count
    total_assertions = $script:Positive.Count + $script:Negative.Count
    failed_assertions = 0
    native_memory_signatures = 4
    emitted_probe_imports = 0
    execution_status = 'DESCRIPTOR_ONLY'
    result = 'PASS_TYPE_IDENTITY_AND_SIGNATURE_BINDING'
    positive_names = @($script:Positive.ToArray())
    negative_names = @($script:Negative.ToArray())
}
[IO.File]::WriteAllText($evidencePath,($report | ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.2 compiler native memory types: {0} positive + {1} negative; PASS." -f $script:Positive.Count,$script:Negative.Count)
Write-Host "Evidence: $evidencePath"
) 'AST type audit binds schema and exact compiler source commit'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'NativePointer<U8>' }).Count -gt 0) 'AST audit records NativePointer<U8> typed expression uses'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'NativePointer<I32>' }).Count -gt 0) 'AST audit records NativePointer<I32> typed expression uses'
Assert-C2 (@($nativeAudit.ast_type_uses | Where-Object { $_.canonical_type -ceq 'HANDLE' -and $_.is_os_handle }).Count -gt 0) 'AST audit records HANDLE separately from data pointers'
Assert-C2 (@($nativeAudit.identities | Where-Object { $_.canonical_type -ceq 'NativeBuffer<U8>' -and -not $_.pass_by_value -and $_.local_only }).Count -eq 1) 'AST audit records one canonical local-only NativeBuffer<U8> identity'
Assert-C2 (@($nativeAudit.signatures | Where-Object { $_.execution_status -cne 'DESCRIPTOR_ONLY' }).Count -eq 0 -and @($nativeAudit.signatures).Count -eq 4) 'Compiler audit keeps all four memory signatures descriptor-only'

$image = [IO.File]::ReadAllBytes($dll)
$peOffset = [int][BitConverter]::ToUInt32($image,0x3C)
$sectionCount = [int][BitConverter]::ToUInt16($image,$peOffset+6)
$optionalSize = [int][BitConverter]::ToUInt16($image,$peOffset+20)
$sectionTable = $peOffset + 24 + $optionalSize
$textSection = $null
for ($i=0; $i -lt $sectionCount; $i++) {
    $header = $sectionTable + (40*$i)
    $name = [Text.Encoding]::ASCII.GetString($image,$header,8).Trim([char[]]@(0))
    if ($name -ceq '.text') {
        $textSection = [pscustomobject]@{RawOffset=[int][BitConverter]::ToUInt32($image,$header+20);RawSize=[int][BitConverter]::ToUInt32($image,$header+16)}
        break
    }
}
Assert-C2 ($null -ne $textSection -and $textSection.RawOffset -ge 0 -and ($textSection.RawOffset+$textSection.RawSize) -le $image.Length) 'Independent PE reader maps .text within file bounds'
$textBytes = [byte[]]$image[$textSection.RawOffset..($textSection.RawOffset+$textSection.RawSize-1)]
function Contains-C2Bytes {
    param([byte[]]$Haystack,[byte[]]$Needle)
    if ($Needle.Length -gt $Haystack.Length) { return $false }
    for ($offset=0; $offset -le ($Haystack.Length-$Needle.Length); $offset++) {
        $match = $true
        for ($j=0; $j -lt $Needle.Length; $j++) { if ($Haystack[$offset+$j] -ne $Needle[$j]) { $match=$false; break } }
        if ($match) { return $true }
    }
    return $false
}
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0x8D))) 'Generated code contains 64-bit RCX parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0x95))) 'Generated code contains 64-bit RDX parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x4C,0x89,0x85))) 'Generated code contains 64-bit R8 parameter home'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x8B,0x85))) 'Generated code contains 64-bit local pointer reload'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0xC1))) 'Generated code contains 64-bit pointer forwarding into RCX'
Assert-C2 (Contains-C2Bytes $textBytes ([byte[]]@(0x48,0x89,0xC2))) 'Generated code contains 64-bit pointer forwarding into RDX'

# No probe module import or pointer runtime was added in this descriptor-only milestone.
Assert-C2 (([Text.Encoding]::ASCII.GetString($image) -notmatch 'SharnouNativeMemoryProbe\.dll|native_memory_probe_')) 'Descriptor-only signature manifest does not add PE imports or probe aliases'

# Invalid source types must fail before output image creation.
$negativeCases = @(
    [pscustomobject]@{File='RejectIntegerToNativePointer.sharnou';Expected='must be NativePointer<U8>'},
    [pscustomobject]@{File='RejectHandleToNativePointer.sharnou';Expected='must be NativePointer<U8>'},
    [pscustomobject]@{File='RejectWrongPointee.sharnou';Expected='must be NativePointer<I32>'},
    [pscustomobject]@{File='RejectNativeBufferByValue.sharnou';Expected='NativeBuffer<T> is a compiler-local descriptor'},
    [pscustomobject]@{File='RejectHandleToInteger.sharnou';Expected='must be Integer'},
    [pscustomobject]@{File='RejectPointerPrint.sharnou';Expected='print does not accept native handle or memory-pointer'},
    [pscustomobject]@{File='RejectPointerAssignment.sharnou';Expected='Assignment changes variable'}
)
foreach ($case in $negativeCases) {
    $sourcePath = Join-Path $PSScriptRoot ('A4C2\' + $case.File)
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) { throw "Missing negative source fixture: $sourcePath" }
    $outputPath = Join-Path $build ([IO.Path]::GetFileNameWithoutExtension($case.File) + '.dll')
    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    $succeeded = $true
    $output = @()
    try {
        $output = @(& $compiler -Source $sourcePath -Output $outputPath -OutputKind DynamicLibrary 2>&1)
        $succeeded = $?
    } catch {
        $succeeded = $false
        $output += [string]$_.Exception.Message
    }
    $outputText = $output -join [Environment]::NewLine
    if ($succeeded) { throw "Invalid A4-C.2 fixture compiled successfully: $($case.File)" }
    if (Test-Path -LiteralPath $outputPath -PathType Leaf) { throw "Invalid A4-C.2 fixture emitted an output image: $($case.File)" }
    if ($outputText.IndexOf($case.Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "A4-C.2 fixture '$($case.File)' failed for an unexpected diagnostic. Expected '$($case.Expected)'. Actual: $outputText"
    }
    $script:Negative.Add("source rejects $($case.File)")
    Write-Host "PASS (source-located diagnostic): $($case.File)"
}

$sourceHead = (git -C $root rev-parse HEAD).Trim()
$report = [ordered]@{
    schema = 'sharnou.a4c2.compiler-memory-types-evidence/1'
    source_head_sha = $sourceHead
    powershell_version = [string]$PSVersionTable.PSVersion
    module_sha256 = Get-C2Sha256 $identityModule
    memory_manifest_sha256 = Get-C2Sha256 $memoryManifest
    signature_manifest_sha256 = Get-C2Sha256 $signatureManifest
    signature_schema_sha256 = Get-C2Sha256 $schemaPath
    test_sha256 = Get-C2Sha256 $PSCommandPath
    positive_assertions = $script:Positive.Count
    negative_assertions = $script:Negative.Count
    total_assertions = $script:Positive.Count + $script:Negative.Count
    failed_assertions = 0
    native_memory_signatures = 4
    emitted_probe_imports = 0
    execution_status = 'DESCRIPTOR_ONLY'
    result = 'PASS_TYPE_IDENTITY_AND_SIGNATURE_BINDING'
    positive_names = @($script:Positive.ToArray())
    negative_names = @($script:Negative.ToArray())
}
[IO.File]::WriteAllText($evidencePath,($report | ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.2 compiler native memory types: {0} positive + {1} negative; PASS." -f $script:Positive.Count,$script:Negative.Count)
Write-Host "Evidence: $evidencePath"
