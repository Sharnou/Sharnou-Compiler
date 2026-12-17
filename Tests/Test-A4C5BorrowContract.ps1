[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$modulePath = Join-Path $root 'Tools\SharnouNativeMemoryBorrow.psm1'
$abiPath = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
$manifestPath = Join-Path $root 'Manifests\Win64NativeMemoryBorrowSignatures.v1.json'
$schemaPath = Join-Path $root 'Schemas\Native\Win64NativeMemoryBorrowSignatures.v1.schema.json'
$memoryPath = Join-Path $root 'Manifests\Win64NativeMemory.v1.json'
$descriptorSignaturesPath = Join-Path $root 'Manifests\Win64NativeMemorySignatures.v1.json'
$build = Join-Path $root 'Build\A4C5.1-BorrowContract'
New-Item -ItemType Directory -Path $build -Force | Out-Null

foreach ($path in @($modulePath,$abiPath,$manifestPath,$schemaPath,$memoryPath,$descriptorSignaturesPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing C5.1 contract input: $path" }
}
Import-Module -Name $modulePath -Force -ErrorAction Stop

$script:Passed = 0
$script:PositiveNames = [System.Collections.Generic.List[string]]::new()
$script:NegativeNames = [System.Collections.Generic.List[string]]::new()

function Assert-C5Positive {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) { throw "C5.1 assertion failed: $Name" }
    $script:Passed++
    $script:PositiveNames.Add($Name)
    Write-Host "PASS: $Name"
}
function Assert-C5Rejected {
    param([scriptblock]$Action,[string]$Name)
    $caught = $false
    $message = ''
    try { $null = & $Action } catch { $caught = $true; $message = [string]$_.Exception.Message }
    if (-not $caught) { throw "C5.1 accepted invalid case: $Name" }
    $script:Passed++
    $script:NegativeNames.Add($Name)
    Write-Host "PASS (rejected): $Name — $message"
}
function Copy-C5Object {
    param([object]$Value)
    $json = ConvertTo-Json -InputObject $Value -Depth 40
    $copy = ConvertFrom-Json -InputObject $json
    if ($Value -is [array]) { return ,$copy }
    return $copy
}
function Save-C5Mutation {
    param([object]$Value,[string]$Name)
    $path = Join-Path $build ($Name + '.json')
    [IO.File]::WriteAllText($path,($Value | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    return $path
}
function New-C5AstArguments {
    param([object]$Signature,[int]$CapacityBytes = 16)
    $nodes = [System.Collections.Generic.List[object]]::new()
    $index = 0
    foreach ($parameter in $Signature.SourceParameters) {
        $isBuffer = ([string]$parameter.kind -ceq 'native_buffer')
        $capacity = if ($isBuffer) { $CapacityBytes } else { $null }
        $count = if ($isBuffer) { [int]($CapacityBytes / [int]$parameter.elementWidthBytes) } else { $null }
        $node = [pscustomobject][ordered]@{
            nodeKind = $(if ($isBuffer) { 'NativeBufferVariable' } else { 'NativePointerVariable' })
            type = [string]$parameter.type
            descriptor = [string]$parameter.descriptor
            elementType = [string]$parameter.elementType
            elementWidthBytes = [int]$parameter.elementWidthBytes
            access = [string]$parameter.access
            nullable = [bool]$parameter.nullable
            borrow = [string]$parameter.borrow
            lifetime = [string]$parameter.lifetime
            minimumAlignment = [int]$parameter.minimumAlignment
            capacityBytes = $capacity
            elementCount = $count
            symbolId = ("symbol-{0}-{1}" -f $parameter.name,$index)
            ownerFunctionId = 'fn-main'
            declaredScopeId = 'scope-main'
        }
        $nodes.Add($node)
        $index++
    }
    return ,$nodes.ToArray()
}

$memoryHash = (Get-FileHash -LiteralPath $memoryPath -Algorithm SHA256).Hash.ToLowerInvariant()
$descriptorSignatureHash = (Get-FileHash -LiteralPath $descriptorSignaturesPath -Algorithm SHA256).Hash.ToLowerInvariant()
Assert-C5Positive ($memoryHash -ceq '377b976b9cfcccf0a54378af34c2e5180771ed7606f413abf55b6753ee3f3703') 'accepted C1 memory manifest remains byte-identical'
Assert-C5Positive ($descriptorSignatureHash -ceq '34289ee7adb87b03b1d11d3048f474f96ffa835cfc718d22dde27416da9ae253') 'accepted C2 DESCRIPTOR_ONLY signature manifest remains byte-identical'

$schemaRaw = [IO.File]::ReadAllText($schemaPath,[Text.UTF8Encoding]::new($false,$true))
$schemaDocument = [System.Text.Json.JsonDocument]::Parse($schemaRaw)
try {
    $schemaRoot = $schemaDocument.RootElement
    Assert-C5Positive (-not $schemaRoot.GetProperty('additionalProperties').GetBoolean()) 'C5 schema closes top-level properties'
    Assert-C5Positive ($schemaRoot.GetProperty('properties').GetProperty('executionStatus').GetProperty('const').GetString() -ceq 'C5_BORROW_CONTRACT') 'C5 schema records contract-only status'
    Assert-C5Positive ($schemaRoot.GetProperty('properties').GetProperty('signatures').GetProperty('minItems').GetInt32() -eq 7) 'C5 schema requires seven signature entries'
}
finally { $schemaDocument.Dispose() }

$registry = Read-SharnouNativeMemoryBorrowManifest -Path $manifestPath -MemoryManifestPath $memoryPath
Assert-C5Positive ($registry.ExpectedSignatureCount -eq 7 -and $registry.Signatures.Count -eq 7) 'exact seven-entry compiler-owned signature registry'
Assert-C5Positive ($registry.ExecutionStatus -ceq 'C5_BORROW_CONTRACT') 'new records remain contract-only'
Assert-C5Positive (@($registry.Manifest.allowedModules).Count -eq 1 -and $registry.Manifest.allowedModules[0] -ceq 'SharnouNativeMemoryProbe.dll') 'closed one-module probe allow-list'

$expectedOrder = @(
    'SharnouProbeReadU8Span',
    'SharnouProbeWriteU8Span',
    'SharnouProbeTransformI32Span',
    'SharnouProbeCopyU8Pair',
    'SharnouProbeMergeThreeBuffers',
    'SharnouProbeReadU8Single',
    'SharnouProbeReadWriteI32Single'
)
$expectedAbiCounts = @{
    SharnouProbeReadU8Span = 2
    SharnouProbeWriteU8Span = 2
    SharnouProbeTransformI32Span = 2
    SharnouProbeCopyU8Pair = 4
    SharnouProbeMergeThreeBuffers = 6
    SharnouProbeReadU8Single = 1
    SharnouProbeReadWriteI32Single = 1
}
$callPlans = [System.Collections.Generic.List[object]]::new()
foreach ($symbol in $expectedOrder) {
    $plan = Get-SharnouNativeMemoryBorrowCallPlan -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $symbol
    $count = [int]$expectedAbiCounts[$symbol]
    Assert-C5Positive ($plan.AbiArgumentCount -eq $count) "$symbol expands to $count Win64 ABI slots"
    Assert-C5Positive ($plan.ShadowSpaceBytes -eq 0x20 -and $plan.CallSiteAlignment -eq 16 -and ($plan.FrameSize % 16) -eq 0) "$symbol reserves 32-byte home space and a 16-byte-aligned outgoing frame"
    Assert-C5Positive ($plan.ReturnRegister -ceq 'RAX') "$symbol returns DWORD in RAX"

    $registers = @('RCX','RDX','R8','R9')
    for ($i=0; $i -lt [Math]::Min(4,$count); $i++) {
        Assert-C5Positive ($plan.Arguments[$i].Location -ceq 'Register' -and $plan.Arguments[$i].Register -ceq $registers[$i]) "$symbol ABI ordinal $i uses $($registers[$i])"
    }
    for ($i=4; $i -lt $count; $i++) {
        $offset = 0x20 + (($i - 4) * 8)
        Assert-C5Positive ($plan.Arguments[$i].Location -ceq 'Stack' -and $plan.Arguments[$i].StackOffset -eq $offset) "$symbol ABI ordinal $i uses stack offset 0x$('{0:X}' -f $offset)"
    }

    if ($symbol -ceq 'SharnouProbeMergeThreeBuffers') {
        Assert-C5Positive ($plan.FrameSize -eq 0x30 -and $plan.StackArgumentCount -eq 2 -and $plan.StackArgumentBytes -eq 16) 'six-argument call frame is 0x30 bytes: home space plus two stack slots'
        Assert-C5Positive ($plan.Arguments[4].SourceParameter -ceq 'destination' -and $plan.Arguments[4].Role -ceq 'data_pointer' -and $plan.Arguments[4].StackOffset -eq 0x20) 'third buffer pointer is passed at RSP+0x20'
        Assert-C5Positive ($plan.Arguments[5].SourceParameter -ceq 'destination' -and $plan.Arguments[5].Role -ceq 'length_bytes' -and $plan.Arguments[5].StackOffset -eq 0x28) 'third buffer byte length is passed at RSP+0x28'
    }
    if ($symbol -ceq 'SharnouProbeCopyU8Pair') {
        Assert-C5Positive ($plan.Arguments[0].SourceExpression -ceq 'source.data_pointer' -and $plan.Arguments[1].SourceExpression -ceq 'source.capacity_bytes') 'source pointer and byte length derive from one logical source node'
        Assert-C5Positive ($plan.Arguments[2].SourceExpression -ceq 'destination.data_pointer' -and $plan.Arguments[3].SourceExpression -ceq 'destination.capacity_bytes') 'destination pointer and byte length derive from one logical destination node'
    }
    $callPlans.Add($plan)
}

$callSite = [pscustomobject][ordered]@{
    ownerFunctionId = 'fn-main'
    activeLexicalScopeIds = @('scope-main','scope-root')
}
foreach ($symbol in $expectedOrder) {
    $signature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $symbol
    $ast = New-C5AstArguments -Signature $signature -CapacityBytes 16
    Assert-C5Positive (Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $symbol -AstArguments $ast -CallSiteContext $callSite) "$symbol accepts exactly one typed logical AST node per source parameter"
}

Assert-C5Positive (Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -ReturnCount 16 -BufferCapacities @{buffer=16}) 'U8 result equal to capacity is valid'
Assert-C5Positive (Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeTransformI32Span' -ReturnCount 12 -BufferCapacities @{buffer=16}) 'I32 byte count is divisible by four and within capacity'
Assert-C5Positive (Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeCopyU8Pair' -ReturnCount 8 -BufferCapacities @{source=16;destination=8}) 'two-buffer count is bounded by the smaller capacity'
Assert-C5Positive (Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeMergeThreeBuffers' -ReturnCount 12 -BufferCapacities @{sourceA=16;sourceB=12;destination=14}) 'three-buffer count is bounded by the smallest capacity'

Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -ReturnCount 17 -BufferCapacities @{buffer=16} } 'U8 returned count above capacity'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeTransformI32Span' -ReturnCount 14 -BufferCapacities @{buffer=16} } 'I32 returned count not divisible by four'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeTransformI32Span' -ReturnCount 20 -BufferCapacities @{buffer=16} } 'I32 returned count above capacity'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeCopyU8Pair' -ReturnCount 9 -BufferCapacities @{source=16;destination=8} } 'two-buffer returned count above destination capacity'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeMergeThreeBuffers' -ReturnCount 13 -BufferCapacities @{sourceA=16;sourceB=12;destination=14} } 'three-buffer returned count above minimum capacity'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowReturnCount -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeCopyU8Pair' -ReturnCount 1 -BufferCapacities @{source=16;destination=8;extra=4} } 'unused return-bound capacity rejected'

$readSignature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span'
$readAst = New-C5AstArguments -Signature $readSignature -CapacityBytes 16
$badAst = Copy-C5Object $readAst
$badAst[0].nodeKind = 'NativePointerVariable'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'raw pointer supplied instead of a logical NativeBuffer'
$badAst = Copy-C5Object $readAst
$badAst[0].nodeKind = 'NativeBufferValue'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'NativeBuffer aggregate passed by value'
$badAst = @($readAst) + @([pscustomobject]@{nodeKind='IndependentLength'})
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'user-supplied decoupled length expression'
$badAst = Copy-C5Object $readAst
$badAst[0].access = 'read_write'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'wrong access mode in AST'
$badAst = Copy-C5Object $readAst
$badAst[0].elementType = 'I32'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'wrong element type in AST'
$badAst = Copy-C5Object $readAst
$badAst[0].nullable = $true
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'nullable NativeBuffer AST node'
$badAst = Copy-C5Object $readAst
$badAst[0].declaredScopeId = 'scope-ended'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'expired lexical lifetime'
$badAst = Copy-C5Object $readAst
$badAst[0].ownerFunctionId = 'fn-other'
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'cross-function pointer or buffer escape'
$badAst = Copy-C5Object $readAst
$badAst[0].capacityBytes = 4097
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'AST buffer capacity beyond 4096'
$badAst = Copy-C5Object $readAst
$badAst[0].elementCount = 15
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Span' -AstArguments $badAst -CallSiteContext $callSite } 'AST buffer element count differs from capacity'
$i32Signature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeTransformI32Span'
$badAst = New-C5AstArguments -Signature $i32Signature -CapacityBytes 14
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeTransformI32Span' -AstArguments $badAst -CallSiteContext $callSite } 'I32 capacity not divisible by element width'
$pairSignature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeCopyU8Pair'
$pairAst = New-C5AstArguments -Signature $pairSignature -CapacityBytes 16
$badAst = Copy-C5Object $pairAst
$badAst[1].symbolId = $badAst[0].symbolId
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeCopyU8Pair' -AstArguments $badAst -CallSiteContext $callSite } 'aliased logical buffer symbols rejected'
$singlePointerSignature = Resolve-SharnouNativeMemoryBorrowSignature -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Single'
$badAst = New-C5AstArguments -Signature $singlePointerSignature
$badAst[0].nullable = $true
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Single' -AstArguments $badAst -CallSiteContext $callSite } 'nullable NativePointer rejected'
$badAst = New-C5AstArguments -Signature $singlePointerSignature
$badAst[0].capacityBytes = 1
Assert-C5Rejected { Assert-SharnouNativeMemoryBorrowAstArguments -Registry $registry -Module 'SharnouNativeMemoryProbe.dll' -Symbol 'SharnouProbeReadU8Single' -AstArguments $badAst -CallSiteContext $callSite } 'unregistered NativePointer length/capacity rejected'

$manifestRaw = [IO.File]::ReadAllText($manifestPath,[Text.UTF8Encoding]::new($false,$true))
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].module = 'Unapproved.dll'
$mutation = Save-C5Mutation $bad 'mutation-unapproved-module'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'unapproved DLL module'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].access = 'write_only'
$mutation = Save-C5Mutation $bad 'mutation-wrong-access'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'wrong descriptor access mode'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].abiExpansion[1].value = 'userLength'
$mutation = Save-C5Mutation $bad 'mutation-decoupled-length'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'length parameter decoupled from buffer capacity'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].nullable = $true
$mutation = Save-C5Mutation $bad 'mutation-nullable'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'nullable pointer or buffer entry'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[2].returnContract.divisibleBy = 2
$mutation = Save-C5Mutation $bad 'mutation-i32-return-divisor'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'I32 return divisor weakened'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0] | Add-Member -NotePropertyName retention -NotePropertyValue 'callee_retained'
$mutation = Save-C5Mutation $bad 'mutation-retention-field'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'callee-retention field injection'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0] | Add-Member -NotePropertyName callback -NotePropertyValue $true
$mutation = Save-C5Mutation $bad 'mutation-callback-field'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'callback field injection'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].abiExpansion[1].ordinal = 0
$mutation = Save-C5Mutation $bad 'mutation-duplicate-ordinal'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'duplicate ABI ordinal'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].abiExpansion[0].type = 'NativeBuffer<U8>'
$mutation = Save-C5Mutation $bad 'mutation-buffer-by-value'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'NativeBuffer aggregate ABI slot'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[1].alias = $bad.signatures[0].alias
$mutation = Save-C5Mutation $bad 'mutation-duplicate-alias'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'duplicate signature alias'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[1].symbol = $bad.signatures[0].symbol
$mutation = Save-C5Mutation $bad 'mutation-duplicate-symbol'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'duplicate signature symbol'
$bad = Copy-C5Object $registry.Manifest
$bad.executionStatus = 'ACTIVE_IMPORT'
$mutation = Save-C5Mutation $bad 'mutation-activation'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'manifest activation rejected'
$bad = Copy-C5Object $registry.Manifest
$bad.allowedModules = @('SharnouNativeMemoryProbe.dll','kernel32.dll')
$mutation = Save-C5Mutation $bad 'mutation-expanded-module-allowlist'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'module allow-list expansion'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].borrow = 'asynchronous'
$mutation = Save-C5Mutation $bad 'mutation-async-borrow'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'asynchronous borrow rejected'
$bad = Copy-C5Object $registry.Manifest
$bad.signatures[0].sourceParameters[0].lifetime = 'module_lifetime'
$mutation = Save-C5Mutation $bad 'mutation-lifetime-escape'
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutation -MemoryManifestPath $memoryPath } 'module lifetime escape rejected'

$mutationPath = Join-Path $build 'mutation-duplicate-json-key.json'
$duplicateJson = $manifestRaw.Replace('"schema": "sharnou.native.win64-memory-borrow-signatures.v1"','"schema":"wrong","schema": "sharnou.native.win64-memory-borrow-signatures.v1"')
[IO.File]::WriteAllText($mutationPath,$duplicateJson,[Text.UTF8Encoding]::new($false))
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutationPath -MemoryManifestPath $memoryPath } 'duplicate JSON key rejected before ConvertFrom-Json'
$invalidUtf8 = [byte[]]@(0xC3,0x28) + [IO.File]::ReadAllBytes($manifestPath)
[IO.File]::WriteAllBytes($mutationPath,$invalidUtf8)
Assert-C5Rejected { Read-SharnouNativeMemoryBorrowManifest -Path $mutationPath -MemoryManifestPath $memoryPath } 'malformed UTF-8 rejected'

$sourceHead = (git -C $root rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $sourceHead -notmatch '^[a-f0-9]{40}$') { throw 'Unable to identify exact C5.1 source head.' }
if (-not [string]::IsNullOrWhiteSpace($env:EXPECTED_SOURCE_SHA) -and $sourceHead -cne $env:EXPECTED_SOURCE_SHA) {
    throw "C5.1 test source head '$sourceHead' differs from workflow expected head '$env:EXPECTED_SOURCE_SHA'."
}
$schemaHash = (Get-FileHash -LiteralPath $schemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
$manifestHash = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
$moduleHash = (Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$abiHash = (Get-FileHash -LiteralPath $abiPath -Algorithm SHA256).Hash.ToLowerInvariant()

$report = [ordered]@{
    schema = 'sharnou.a4c5-1.borrow-contract-evidence.v1'
    candidate_sha = $sourceHead
    execution_status = 'C5_BORROW_CONTRACT'
    qualification_scope = 'MANIFEST_SCHEMA_STRICT_VALIDATOR_AST_BINDING_ABI_PLACEMENT_AND_RETURN_BOUND_CONTRACT_ONLY'
    executable_import_activation = $false
    generated_pe_images = 0
    native_runtime_executed = $false
    signatures = @($expectedOrder)
    signature_count = $expectedOrder.Count
    call_plans = @($callPlans.ToArray())
    positive_assertions = $script:PositiveNames.Count
    negative_assertions = $script:NegativeNames.Count
    total_assertions = $script:Passed
    failed_assertions = 0
    result = 'PASS_CONTRACT_ONLY'
    positive_names = @($script:PositiveNames.ToArray())
    rejected_mutations = @($script:NegativeNames.ToArray())
    hashes = [ordered]@{
        borrow_manifest_sha256 = $manifestHash
        schema_sha256 = $schemaHash
        validator_module_sha256 = $moduleHash
        win64_abi_module_sha256 = $abiHash
        test_script_sha256 = $testHash
        unchanged_c1_memory_manifest_sha256 = $memoryHash
        unchanged_c2_descriptor_signature_manifest_sha256 = $descriptorSignatureHash
    }
}
$reportPath = Join-Path $build 'c5-1-contract-evidence.json'
[IO.File]::WriteAllText($reportPath,($report | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
Write-Host "PASS C5.1 contract-only suite: assertions=$($script:Passed); positive=$($script:PositiveNames.Count); negative=$($script:NegativeNames.Count); source=$sourceHead"
Write-Host "C5.1 evidence: $reportPath"
