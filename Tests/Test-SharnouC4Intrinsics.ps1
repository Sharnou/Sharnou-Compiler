#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedHeadSha,
    [Parameter(Mandatory)][string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$actualHead = (& git -C $repoRoot rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $actualHead -cne $ExpectedHeadSha) {
    throw "C4 intrinsic test is not running at the requested exact head: expected=$ExpectedHeadSha actual=$actualHead."
}

. (Join-Path $repoRoot 'Stage0/SharnouC4ComDispatcher.ps1')
. (Join-Path $repoRoot 'Stage0/SharnouC4Intrinsics.ps1')

$policy = Get-Content (Join-Path $repoRoot 'Manifests/Tri02cComRuntimeProbePolicy.v1.json') -Raw | ConvertFrom-Json
$frame = Get-Content (Join-Path $repoRoot 'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json') -Raw | ConvertFrom-Json
$contracts = Get-Content (Join-Path $repoRoot 'Manifests/Win64D3D11ComContracts.v1.json') -Raw | ConvertFrom-Json
$close01Gate = $policy.qualificationEvidence.close01Gate
if ([string]$policy.candidateReadiness -cne 'READY_FOR_ACCEPTANCE_AUDIT' -or
    [string]$policy.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
    $close01Gate.candidateEvidenceExecutionAuthorized -ne $true -or
    $close01Gate.qualificationPromotionAuthorized -ne $false) {
    throw 'C4 intrinsics test requires the CLOSE-02 evidence-only two-axis policy.'
}
if ((Get-FileHash -LiteralPath (Join-Path $repoRoot 'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json') -Algorithm SHA256).Hash.ToLowerInvariant() -cne '7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b' -or
    (Get-FileHash -LiteralPath (Join-Path $repoRoot 'Manifests/Win64D3D11ComContracts.v1.json') -Algorithm SHA256).Hash.ToLowerInvariant() -cne 'c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92') {
    throw 'C4 intrinsics test detected mutation of a frozen frame or COM contract manifest.'
}
$codeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath (Join-Path $repoRoot 'Manifests/Tri02cComRuntimeProbePolicy.v1.json') -FrameManifestPath (Join-Path $repoRoot 'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json') -ComContractsPath (Join-Path $repoRoot 'Manifests/Win64D3D11ComContracts.v1.json')
$codeUnitCheck = Test-SharnouC4RuntimeProbeCodeUnit -CodeUnit $codeUnit

$registry = New-SharnouC4IntrinsicRegistry -Policy $policy -Frame $frame -Contracts $contracts -CodeUnit $codeUnit
$script:C4Registry=$registry
if($registry.Materializers.Count -ne 6 -or (@($registry.Materializers.Keys | Sort-Object) -join '|') -cne 'C4M001|C4M002|C4M003|C4M004|C4M005|C4M006'){throw 'C4 materializer registry must contain exactly C4M001-C4M006.'}

# Stage-1-to-Stage-2 bridge: bind all 136 producer body ranges to final .text.
# The 3-byte alignment gap is synthetic here; consumers must verify the actual
# compiler-selected offset and bytes again during the PE build.
$codeBaseOffset = 16
$prefix = [byte[]]::new($codeBaseOffset)
for ($i = 0; $i -lt 13; $i++) { $prefix[$i] = 0xCC }
for ($i = 13; $i -lt 16; $i++) { $prefix[$i] = 0x90 }
$unitBytes = [byte[]]$codeUnit.codeBytes

# Map/Unmap trace fields live at offsets >= 0x80 in the 176-byte record.
# A C7 43 disp8 encoding sign-extends disp8 (0x80 -> -0x80) and addresses
# RBX, not the trace-record pointer in R11. Require REX.B + ModRM 83 + disp32.
$requiredMapUnmapTraceStores = @(
    [pscustomobject]@{Name='Map lease state at +0x80';Bytes=[byte[]]@(0x41,0xC7,0x83,0x80,0x00,0x00,0x00,0x00,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Map payload status at +0x84';Bytes=[byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x01,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Map pData pointer at +0x88';Bytes=[byte[]]@(0x4D,0x89,0x93,0x88,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Map row pitch at +0x90';Bytes=[byte[]]@(0x41,0xC7,0x83,0x90,0x00,0x00,0x00,0x10,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Map depth pitch at +0x94';Bytes=[byte[]]@(0x41,0xC7,0x83,0x94,0x00,0x00,0x00,0x10,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Map busy status at +0x84';Bytes=[byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x02,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Unmap success status at +0x84';Bytes=[byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x00,0x00,0x00,0x00)},
    [pscustomobject]@{Name='Unmap mismatch status at +0x84';Bytes=[byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x01,0x00,0xAD,0xDE)}
)
foreach($expected in $requiredMapUnmapTraceStores){
    $count=0
    for($i=0;$i -le $unitBytes.Length-$expected.Bytes.Length;$i++){
        $match=$true
        for($j=0;$j -lt $expected.Bytes.Length;$j++){
            if($unitBytes[$i+$j] -ne $expected.Bytes[$j]){$match=$false;break}
        }
        if($match){$count++}
    }
    if($count -ne 1){
        throw "C4 Map/Unmap dispatcher must emit exactly one canonical R11 disp32 trace store '$($expected.Name)'; found $count."
    }
}

$resourcePointerStore = [byte[]]@(0x49,0x89,0x43,0x78)
$resourcePointerStoreCount = 0
for($i=0;$i -le $unitBytes.Length-$resourcePointerStore.Length;$i++){
    $match=$true
    for($j=0;$j -lt $resourcePointerStore.Length;$j++){
        if($unitBytes[$i+$j] -ne $resourcePointerStore[$j]){$match=$false;break}
    }
    if($match){$resourcePointerStoreCount++}
}
if($resourcePointerStoreCount -ne 2){throw "C4 Map and Unmap must each publish one pResource pointer at record +0x78; found $resourcePointerStoreCount stores."}

$requiredPipelineSlotCalls = @(6,2,1,0,3,4,5)
foreach($slot in $requiredPipelineSlotCalls){
    $expected = [byte[]]@(0x48,0x8B,0x4D,0xC0,0xBA,[byte]$slot,0x00,0x00,0x00,0x4C,0x8B,0x45,0xF8)
    $count=0
    for($i=0;$i -le $unitBytes.Length-$expected.Length;$i++){
        $match=$true
        for($j=0;$j -lt $expected.Length;$j++){
            if($unitBytes[$i+$j] -ne $expected[$j]){$match=$false;break}
        }
        if($match){$count++}
    }
    if($count -ne 1){throw "C4 pipeline slot $slot must encode a full imm32 followed by R8 pointer load exactly once; found $count."}
}

$pipelineSnapshot = [byte[]]@(0x41,0x8B,0x82,0xA0,0x06,0x00,0x00,0x41,0x89,0x43,0x74)
$pipelineSnapshotCount=0
for($i=0;$i -le $unitBytes.Length-$pipelineSnapshot.Length;$i++){
    $match=$true
    for($j=0;$j -lt $pipelineSnapshot.Length;$j++){
        if($unitBytes[$i+$j] -ne $pipelineSnapshot[$j]){$match=$false;break}
    }
    if($match){$pipelineSnapshotCount++}
}
if($pipelineSnapshotCount -ne 1){throw "C4 dispatcher must snapshot context pipeline_held_count to trace +0x74 exactly once; found $pipelineSnapshotCount."}

$requiredRefcountTraceStores = @(
    [pscustomobject]@{Name='host-anchor pre-call snapshot at record +0x6C';Bytes=[byte[]]@(0x4C,0x8B,0x5D,0xB0,0x41,0x8B,0x4B,0x0C,0x41,0x89,0x4A,0x6C)},
    [pscustomobject]@{Name='host-anchor post-call snapshot at record +0x70';Bytes=[byte[]]@(0x4C,0x8B,0x55,0xB0,0x41,0x8B,0x42,0x0C,0x41,0x89,0x43,0x70)}
)
foreach($expected in $requiredRefcountTraceStores){
    $count=0
    for($i=0;$i -le $unitBytes.Length-$expected.Bytes.Length;$i++){
        $match=$true
        for($j=0;$j -lt $expected.Bytes.Length;$j++){
            if($unitBytes[$i+$j] -ne $expected.Bytes[$j]){$match=$false;break}
        }
        if($match){$count++}
    }
    if($count -ne 1){throw "C4 dispatcher must emit exactly one '$($expected.Name)' sequence; found $count."}
}

# Explicitly reject signed-disp8 encodings for positive record offsets >= 0x80.
# MOV [R11+0x88],R10 must use ModRM 93 + disp32: disp8 0x88 sign-extends
# to -0x78 and writes before the trace record.
$forbiddenMapUnmapTraceStores = @(
    [byte[]]@(0xC7,0x43,0x80,0x00,0x00,0x00,0x00),
    [byte[]]@(0x4D,0x89,0x53,0x88),
    [byte[]]@(0xC7,0x43,0x84,0x01,0x00,0x00,0x00),
    [byte[]]@(0xC7,0x43,0x84,0x02,0x00,0x00,0x00),
    [byte[]]@(0xC7,0x43,0x84,0x00,0x00,0x00,0x00),
    [byte[]]@(0xC7,0x43,0x84,0x01,0x00,0xAD,0xDE),
    [byte[]]@(0xC7,0x43,0x90,0x10,0x00,0x00,0x00),
    [byte[]]@(0xC7,0x43,0x94,0x10,0x00,0x00,0x00)
)
foreach($forbidden in $forbiddenMapUnmapTraceStores){
    for($i=0;$i -le $unitBytes.Length-$forbidden.Length;$i++){
        $match=$true
        for($j=0;$j -lt $forbidden.Length;$j++){
            if($unitBytes[$i+$j] -ne $forbidden[$j]){$match=$false;break}
        }
        if($match){throw 'C4 Map/Unmap dispatcher contains a forbidden signed-disp8 trace store.'}
    }
}
$workerTail = [byte[]]@(0x31,0xC0,0xC3)
$finalText = [byte[]]::new($prefix.Length + $unitBytes.Length + $workerTail.Length)
[Array]::Copy($prefix,0,$finalText,0,$prefix.Length)
[Array]::Copy($unitBytes,0,$finalText,$codeBaseOffset,$unitBytes.Length)
[Array]::Copy($workerTail,0,$finalText,$codeBaseOffset + $unitBytes.Length,$workerTail.Length)

$linkedManifest = New-SharnouC4LinkedProbeManifest -Registry $registry -CodeBaseOffset $codeBaseOffset -FinalTextBytes $finalText -AlignmentGapStart 13 -AlignmentGapLength 3 -SourceCommit $actualHead

if ($linkedManifest.QualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
    $linkedManifest.Manifest.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
    $linkedManifest.StageDisposition -cne 'PASS_LINKED_CODE_UNIT_BINDING_ONLY' -or
    $linkedManifest.OverallQualificationDisposition -cne [string]$policy.qualificationDisposition -or
    $linkedManifest.Manifest.overallQualificationDisposition -cne [string]$policy.qualificationDisposition -or
    $linkedManifest.Manifest.bodyInventory.runtimeFunctions -ne 136 -or
    $linkedManifest.Manifest.bodyInventory.framelessLeaves -ne 135 -or
    $linkedManifest.Manifest.bodies.Count -ne 136 -or
    $linkedManifest.Manifest.dispatcher.helperLabels.Count -lt 6 -or
    $linkedManifest.Manifest.dispatcher.handlerLabels.Count -ne 26 -or
    $linkedManifest.Manifest.dispatcher.mainEpilogueOffset -ne [int]$codeUnit.dispatcher.mainEpilogueOffset -or
    $linkedManifest.Manifest.unwind.total_xdata_bytes -ne 552 -or
    $linkedManifest.Manifest.unwind.alignmentGapPdataEntries -ne 0) {
    throw 'C4 linked-probe manifest did not preserve the frozen 136-body/552-byte unwind contract.'
}
if ($linkedManifest.Manifest.dispatcher.startOffset -ne $codeBaseOffset -or
    $linkedManifest.Manifest.bodies[0].startOffset -ne $codeBaseOffset -or
    $linkedManifest.Manifest.alignmentGap.startOffset -ne 13 -or
    $linkedManifest.Manifest.alignmentGap.sizeBytes -ne 3 -or
    $linkedManifest.Manifest.alignmentGap.runtimeFunctionEntry -ne $false) {
    throw 'C4 linked-probe manifest failed section-relative rebasing or alignment-gap ownership.'
}
if ($linkedManifest.CodeUnitSha256 -cne '0df389f964eaf287652d4a57a4c33be0c01af117c40c0f52bed2f7a940e5f499') {
    throw 'C4 linked-probe manifest is not bound to the frozen linked code-unit digest.'
}

# Independently recompute the digest excluding the integrity block.
$payloadForDigest = [ordered]@{}
foreach ($property in $linkedManifest.Manifest.PSObject.Properties) {
    if ($property.Name -cne 'integrity') { $payloadForDigest[$property.Name] = $property.Value }
}
$canonicalPayload = ConvertTo-Json -InputObject $payloadForDigest -Depth 100 -Compress
$manifestHasher = [Security.Cryptography.SHA256]::Create()
try {
    $manifestDigest = [Convert]::ToHexString($manifestHasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($canonicalPayload))).ToLowerInvariant()
}
finally { $manifestHasher.Dispose() }
if ($manifestDigest -cne [string]$linkedManifest.Manifest.integrity.payloadSha256) {
    throw 'C4 linked-probe manifest payload digest does not reproduce.'
}

# Adversarial mutation: a final-text body byte mismatch must fail closed.
$badBodyText = [byte[]]$finalText.Clone()
$badBodyText[$codeBaseOffset] = [byte]($badBodyText[$codeBaseOffset] -bxor 0x01)
$bodyMutationRejected = $false
try {
    New-SharnouC4LinkedProbeManifest -Registry $registry -CodeBaseOffset $codeBaseOffset -FinalTextBytes $badBodyText -AlignmentGapStart 13 -AlignmentGapLength 3 -SourceCommit $actualHead | Out-Null
}
catch { $bodyMutationRejected = $true }
if (-not $bodyMutationRejected) { throw 'C4 linked-probe manifest accepted a mutated dispatcher byte.' }

# Adversarial mutation: a non-0x90 alignment byte must fail closed.
$badGapText = [byte[]]$finalText.Clone()
$badGapText[14] = 0xCC
$gapMutationRejected = $false
try {
    New-SharnouC4LinkedProbeManifest -Registry $registry -CodeBaseOffset $codeBaseOffset -FinalTextBytes $badGapText -AlignmentGapStart 13 -AlignmentGapLength 3 -SourceCommit $actualHead | Out-Null
}
catch { $gapMutationRejected = $true }
if (-not $gapMutationRejected) { throw 'C4 linked-probe manifest accepted a corrupted alignment NOP.' }

[IO.Directory]::CreateDirectory($OutputDirectory) | Out-Null
$manifestPath = Join-Path $OutputDirectory '.tri02c-c4-probe-manifest.json'
[IO.File]::WriteAllText($manifestPath,$linkedManifest.Json,[Text.UTF8Encoding]::new($false))
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw 'C4 linked-probe manifest was not written to the requested evidence path.'
}
$roundTripManifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$roundTripManifest.schema -cne 'sharnou.native.tri02c-c4-linked-probe-manifest.v1' -or
    [string]$roundTripManifest.integrity.payloadSha256 -cne [string]$linkedManifest.Manifest.integrity.payloadSha256 -or
    [int]$roundTripManifest.bodyInventory.runtimeFunctions -ne 136) {
    throw 'Serialized C4 linked-probe manifest did not round-trip with the exact schema, digest, and body inventory.'
}

if ($registry.Intrinsics.Count -ne 7 -or $registry.StructOverlay.LayoutCount -ne 2) {
    throw 'C4 intrinsic registry count mismatch.'
}
if ($registry.RdataFixtureBundle.Sha256 -cne '9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf') {
    throw 'C4 rdata fixture bundle digest mismatch.'
}
if ($registry.RdataFixtureBundle.LengthBytes -ne 48 -or
    $registry.RdataFixtureBundle.Symbols['__c4i004_dxbc_fixture'].Offset -ne 16 -or
    $registry.RdataFixtureBundle.Symbols['__c4i004_constants_fixture'].Offset -ne 32 -or
    $registry.RdataFixtureBundle.Symbols['__c4i004_rgba_fixture'].Offset -ne 48) {
    throw 'C4 rdata fixture section offsets mismatch.'
}
if ($registry.RdataFixtureBundle.SentinelIsValidDxbc -or $registry.RdataFixtureBundle.RealDirect3DExecutionAllowed) {
    throw 'The opaque 16-byte sentinel was incorrectly authorized for Direct3D execution.'
}
if ($registry.WritableDataLayout.FrameSizeBytes -ne 27040 -or
    $registry.WritableDataLayout.InitializationStateOffsetBytes -ne 27040 -or
    $registry.WritableDataLayout.VirtualSizeBytes -ne 27044) {
    throw 'C4 writable .data layout mismatch.'
}
$writableImage = New-SharnouC4WritableDataImage -Layout $registry.WritableDataLayout
if ($writableImage.Length -ne 27044 -or @($writableImage | Where-Object { $_ -ne 0 }).Count -ne 0) {
    throw 'C4 writable .data image is not exactly sized and zero-initialized.'
}

# Verify the compiler integration insertion contract: one 48-byte fixture at
# .rdata+16, with the 8-byte entry anchor and 8-byte zero pad left untouched.
$script:DataItems = [Collections.Generic.List[object]]::new()
$script:DataMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$script:DataLength = 8
$fixtureItem = Register-SharnouC4RdataFixtureBundle -Registry $registry
if ($fixtureItem.Offset -ne 16 -or $fixtureItem.Bytes.Length -ne 48 -or $script:DataLength -ne 64) {
    throw 'C4 .rdata fixture registration did not reserve the required prefix before ordinary literals.'
}

# A small emitter host exercises the actual C4 producer/lowering functions
# without loading or modifying the live compiler. Its expression and frame
# helpers encode the existing Stage0 instruction contracts.
function Emit-I32 {
    param([long]$Value)
    $script:Code.AddRange([BitConverter]::GetBytes([int32]$Value))
}
function Mark-CodeLabel {
    param([string]$Label)
    if ($script:CodeLabels.ContainsKey($Label)) { throw "Duplicate test code label: $Label" }
    $script:CodeLabels.Add($Label,[int]$script:Code.Count)
    $script:CodeLabelOwners.Add($Label,[string]$script:ActiveContext.FunctionId)
}
function Get-ActiveFailureLabel { return '__c4_test_failure' }
function Emit-JumpConditional {
    param([int]$ConditionCode,[string]$Label)
    $source=[int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0x0F,[byte]$ConditionCode))
    $disp=[int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0,0,0,0))
    $script:CodeFixups.Add([pscustomobject]@{Kind='Code';OwnerFunctionId=[string]$script:ActiveContext.FunctionId;SourceOffset=$source;DispOffset=$disp;Target=$Label;EdgeKind='conditional'})
}
function Emit-Jump {
    param([string]$Label)
    $source=[int]$script:Code.Count;$script:Code.Add([byte]0xE9);$disp=[int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0,0,0,0))
    $script:CodeFixups.Add([pscustomobject]@{Kind='Code';OwnerFunctionId=[string]$script:ActiveContext.FunctionId;SourceOffset=$source;DispOffset=$disp;Target=$Label;EdgeKind='unconditional'})
}
function New-UniqueLabel {
    param([string]$Prefix)
    $label='__'+$Prefix+'_'+[string]$script:UniqueLabel;$script:UniqueLabel++;return $label
}
function Emit-CallIat {
    param([UInt32]$TargetRva)
    $script:Code.AddRange([byte[]]@(0xFF,0x15));$disp=[int]$script:Code.Count
    $script:Code.AddRange([byte[]]@(0,0,0,0))
    $script:CodeFixups.Add([pscustomobject]@{Kind='Iat';OwnerFunctionId=[string]$script:ActiveContext.FunctionId;DispOffset=$disp;TargetOffset=[int]([long]$TargetRva-0x3000)})
}
function Get-TempSlotPosition {
    param([int]$Depth)
    return (0x80 + (16 * $Depth))
}
function Get-TestFrameDisp {
    param([int]$SlotPosition)
    return ($SlotPosition - 0xF0)
}
function Emit-StoreRaxFrame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x48,0x89,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
}
function Emit-StoreEaxFrame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x89,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
}
function Emit-LoadRaxFrame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x48,0x8B,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
}
function Emit-LoadEaxFrame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x8B,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
}

function Emit-StoreZero64Frame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x48,0xC7,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
    Emit-I32 0
}
function Emit-LeaRaxFrame {
    param([int]$SlotPosition)
    $script:Code.AddRange([byte[]]@(0x48,0x8D,0x85))
    Emit-I32 (Get-TestFrameDisp $SlotPosition)
}
function Get-FrameDisp {
    param([int]$SlotPosition)
    return (Get-TestFrameDisp $SlotPosition)
}
function Emit-Bytes {
    param([byte[]]$Bytes)
    $script:Code.AddRange($Bytes)
}
function Register-DataConstant {
    param([string]$Value)
    if($script:DataMap.ContainsKey($Value)){return $script:DataMap[$Value]}
    $bytes=[Text.Encoding]::ASCII.GetBytes($Value)
    $itemBytes=[byte[]]::new($bytes.Length+1)
    [Array]::Copy($bytes,0,$itemBytes,0,$bytes.Length)
    $item=[pscustomobject]@{Value=$Value;Offset=$script:DataLength;Bytes=$itemBytes}
    $script:DataItems.Add($item)
    $script:DataMap.Add($Value,$item)
    $script:DataLength += $itemBytes.Length
    return $item
}
function Emit-DataAddress {
    param([object]$DataItem)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x05))
    $dispOffset=[int]$script:Code.Count
    Emit-I32 0
    $script:CodeFixups.Add([pscustomobject]@{Kind='Data';DispOffset=$dispOffset;Target=$DataItem})
}

function Emit-IntegerExpression {
    param([object]$Node)
    if($Node.Kind -ceq 'Call' -and [string]$Node.Builtin -ceq 'C4Intrinsic'){
        Emit-SharnouC4IntrinsicCall -Node $Node -Registry $script:C4Registry
        return
    }
    if ([string]$Node.Type -like 'ComRef<*>' -or [string]$Node.Type -like 'NativeStructRef<*>' -or [string]$Node.Type -like 'NativeBufferDataRef<*>') {
        $script:Code.AddRange([byte[]]@(0x48,0xB8))
        $script:Code.AddRange([BitConverter]::GetBytes([UInt64]0x1122334455667788))
        return
    }
    $value = if ($null -ne $Node.Value) { [int]$Node.Value } else { 0 }
    $script:Code.AddRange([byte[]]@(0xB8))
    Emit-I32 $value
}
function Get-ConstantValue {
    param([object]$Node)
    if ($Node.Kind -eq 'Integer') { return [pscustomobject]@{Known=$true;Type='Integer';Value=[long]$Node.Value} }
    return [pscustomobject]@{Known=$false;Type=[string]$Node.Type;Value=$null}
}
function Reset-TestEmitter {
    $script:Code = [Collections.Generic.List[byte]]::new()
    $script:CodeFixups = [Collections.Generic.List[object]]::new()
    $script:CodeLabels = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    $script:CodeLabelOwners = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $script:ActiveContext = [pscustomobject]@{
        FunctionId='test:function:c4-intrinsics'
        SavedNonvolatileRegisters=@('RDI')
        TempSlots=8
    }
    $script:UniqueLabel = 0
    $script:TempDepth = 0
}


# Direct lowering tests for C4M001-C4M006. All temporary objects are tied to
# the current function frame and are never materialized as source locals.
$script:C4RuntimeProbeEnabled=$true
Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new()
$script:ScopeStack.Add(1)
$owner=[string]$script:ActiveContext.FunctionId

function New-TestC4MaterializerNode {
    param([string]$Id,[string]$Name,[string]$Type,[object[]]$Arguments=@(),[string]$Target='')
    return [pscustomobject]@{
        Kind='C4Materializer';C4MaterializerId=$Id;Name=$Name;Type=$Type;Arguments=$Arguments
        C4MaterializerTarget=$Target;C4MaterializerOwnerFunctionId=$owner
        C4MaterializerOwnerScopeId=1;C4MaterializerScratchSlots=(Get-SharnouC4MaterializerScratchSlots $Id)
        Line=1;Column=1
    }
}

$m1=New-TestC4MaterializerNode 'C4M001' 'c4_null_ptr' 'NativePtr<ID3D11ClassLinkage>' @() 'ID3D11ClassLinkage'
$p1=[pscustomobject]@{type='NullOnly<ID3D11ClassLinkage>';shape='null_only_interface_slot'}
$k1=Emit-SharnouC4MaterializerArgument -Node $m1 -Parameter $p1 -ScratchSlotPosition -1
if($k1 -cne 'C4M001_ContractBoundNullPointer' -or [BitConverter]::ToString($script:Code.ToArray()) -cne '31-C0'){throw 'C4M001 null-only lowering mismatch.'}

Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new();$script:ScopeStack.Add(1)
$owner=[string]$script:ActiveContext.FunctionId
$v2=[pscustomobject]@{Kind='Variable';Type='ComRef<ID3D11Buffer>';Name='buffer';Slot=0;OwnerFunctionId=$owner;Line=1;Column=1}
$m2=New-TestC4MaterializerNode 'C4M002' 'c4_com_array_1' 'ComRefArray<ID3D11Buffer>' @($v2) 'ID3D11Buffer'
$p2=[pscustomobject]@{type='ComRefArray<ID3D11Buffer>';shape='bounded_com_ref_array'}
$k2=Emit-SharnouC4MaterializerArgument -Node $m2 -Parameter $p2 -ScratchSlotPosition 0x180
if($k2 -cne 'C4M002_BorrowedComRefSingleElementArray' -or $script:Code.Count -lt 30){throw 'C4M002 borrowed single-element COM array mismatch.'}

Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new();$script:ScopeStack.Add(1)
$v3=[pscustomobject]@{Kind='Integer';Type='Integer';Value=16;Line=1;Column=1}
$m3=New-TestC4MaterializerNode 'C4M003' 'c4_u32_array_1' 'NativeU32ArrayRef' @($v3)
$p3=[pscustomobject]@{type='NativeU32ArrayRef';shape='bounded_u32_array_pointer'}
$k3=Emit-SharnouC4MaterializerArgument -Node $m3 -Parameter $p3 -ScratchSlotPosition 0x180
if($k3 -cne 'C4M003_AlignedSingleU32Array' -or $script:Code.Count -lt 30){throw 'C4M003 aligned U32 array mismatch.'}

Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new();$script:ScopeStack.Add(1)
$f4=[pscustomobject]@{Kind='Call';Builtin='C4Intrinsic';C4IntrinsicId='C4I004';Type='NativeBufferDataRef<U8>';Arguments=@([pscustomobject]@{Kind='Integer';Type='Integer';Value=2;Line=1;Column=1});Line=1;Column=1}
$m4=New-TestC4MaterializerNode 'C4M004' 'c4_float4_from_fixture' 'NativeFloat4Ref' @($f4)
$p4=[pscustomobject]@{type='NativeFloat4Ref';shape='fixed_float4_pointer'}
$k4=Emit-SharnouC4MaterializerArgument -Node $m4 -Parameter $p4 -ScratchSlotPosition -1
$fx=@($script:CodeFixups|Where-Object{$_.Kind -ceq 'ReadOnlyData' -and $_.Target.Symbol -ceq '__c4i004_rgba_fixture'})
if($k4 -cne 'C4M004_ImmutableAlignedRgbaFixturePointer' -or $fx.Count -ne 1){throw 'C4M004 fixture-2 RGBA provenance mismatch.'}

Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new();$script:ScopeStack.Add(1)
$va=@(
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]0;Line=1;Column=1},
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]0;Line=1;Column=1},
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]640;Line=1;Column=1},
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]480;Line=1;Column=1},
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]0;Line=1;Column=1},
 [pscustomobject]@{Kind='Float';Type='Float';Value=[single]1;Line=1;Column=1}
)
$m5=New-TestC4MaterializerNode 'C4M005' 'c4_viewport_1' 'NativeStructArrayRef<D3D11_VIEWPORT>' $va
$p5=[pscustomobject]@{type='NativeStructArrayRef<D3D11_VIEWPORT>';shape='bounded_struct_array_pointer'}
$k5=Emit-SharnouC4MaterializerArgument -Node $m5 -Parameter $p5 -ScratchSlotPosition 0x180
if($k5 -cne 'C4M005_AlignedD3D11ViewportOneElementArray' -or $script:Code.Count -lt 80){throw 'C4M005 viewport layout mismatch.'}

Reset-TestEmitter
$script:ActiveContext | Add-Member -NotePropertyName SlotCount -NotePropertyValue 0 -Force
$script:ActiveContext | Add-Member -NotePropertyName ScratchPosition -NotePropertyValue 0x200 -Force
$script:ActiveContext | Add-Member -NotePropertyName SubAllocationBytes -NotePropertyValue 0x400 -Force
$script:ScopeStack=[Collections.Generic.List[int]]::new();$script:ScopeStack.Add(1)
$m6=New-TestC4MaterializerNode 'C4M006' 'c4_input_element_desc_1' 'NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>' @()
$p6=[pscustomobject]@{type='NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>';shape='bounded_struct_array_pointer'}
$k6=Emit-SharnouC4MaterializerArgument -Node $m6 -Parameter $p6 -ScratchSlotPosition 0x180
if($k6 -cne 'C4M006_AlignedPositionInputElement' -or -not $script:DataMap.ContainsKey('POSITION') -or
   @($script:CodeFixups|Where-Object{$_.Kind -ceq 'Data' -and $_.Target.Value -ceq 'POSITION'}).Count -ne 1){throw 'C4M006 POSITION descriptor mismatch.'}

Reset-TestEmitter
$initNode = [pscustomobject]@{C4IntrinsicId='C4I001';Type='Void';Arguments=@()}
Emit-SharnouC4IntrinsicCall -Node $initNode -Registry $registry
$initCalls = @($script:CodeFixups | Where-Object { $_.Kind -ceq 'C4Call' })
$initCodePointers = @($script:CodeFixups | Where-Object { $_.Kind -ceq 'CodeAddress' })
$initDataFixups = @($script:CodeFixups | Where-Object { $_.Kind -ceq 'WritableData' })
if ($initCalls.Count -ne 16 -or $initCodePointers.Count -ne 280 -or $initDataFixups.Count -lt 20) {
    throw "C4I001 fixup inventory mismatch: calls=$($initCalls.Count), codeAddresses=$($initCodePointers.Count), writableData=$($initDataFixups.Count)."
}
foreach ($call in $initCalls) {
    if ($script:Code[[int]$call.SourceOffset] -ne 0xE8 -or
        [string]$call.Target -cne 'SharnouC4_InitProbeInterface' -or
        [int]$call.DispOffset -ne ([int]$call.SourceOffset + 1)) {
        throw 'C4I001 initializer call fixup is not an E8 rel32 to SharnouC4_InitProbeInterface.'
    }
}
foreach ($pointer in $initCodePointers) {
    $at = [int]$pointer.DispOffset
    if ($script:Code[$at-3] -ne 0x4C -or $script:Code[$at-2] -ne 0x8D -or $script:Code[$at-1] -ne 0x1D) {
        throw 'C4I001 vtable cell pointer is not encoded as RIP-relative LEA R11.'
    }
}
$zeroSequence = [byte[]]@(0xB9,0x34,0x0D,0x00,0x00,0xFC,0xF3,0x48,0xAB)
$zeroFound = $false
for ($i=0; $i -le ($script:Code.Count - $zeroSequence.Length); $i++) {
    $match = $true
    for ($j=0; $j -lt $zeroSequence.Length; $j++) { if ($script:Code[$i+$j] -ne $zeroSequence[$j]) { $match=$false; break } }
    if ($match) { $zeroFound=$true; break }
}
if (-not $zeroFound) { throw 'C4I001 does not zero exactly 27,040 bytes through REP STOSQ.' }
$initStateFixups=@($script:CodeFixups | Where-Object {
    $_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_init_state'
})
if ($initStateFixups.Count -lt 3) {
    throw 'C4I001 missing atomic state acquire/read/release fixups.'
}
$publishFixups=@($initStateFixups | Where-Object {
    $at=[int]$_.DispOffset
    $at -ge 3 -and $script:Code[$at-3] -eq 0x4C -and
    $script:Code[$at-2] -eq 0x8D -and $script:Code[$at-1] -eq 0x15
})
if($publishFixups.Count -ne 1){
    throw 'C4I001 READY publication must use one LEA R10,[RIP+state] relocation, not a trailing-immediate RIP-relative store.'
}
$publishAt=[int]$publishFixups[0].DispOffset
$publishStore=[byte[]]@(0x41,0xC7,0x02,0x02,0x00,0x00,0x00)
if(($publishAt+4+$publishStore.Length) -gt $script:Code.Count){
    throw 'C4I001 READY publication store is truncated.'
}
for($i=0;$i -lt $publishStore.Length;$i++){
    if($script:Code[$publishAt+4+$i] -ne $publishStore[$i]){
        throw 'C4I001 READY publication must store DWORD 2 through the resolved R10 state pointer.'
    }
}

$interfaceName = [string]$contracts.interfaces[0].name
Reset-TestEmitter
$viewNode = [pscustomobject]@{C4IntrinsicId='C4I002';C4TypeArgument=$interfaceName;Type="ComRef<$interfaceName>";Arguments=@()}
Emit-SharnouC4IntrinsicCall -Node $viewNode -Registry $registry
if (@($script:CodeFixups | Where-Object { $_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_frame' -and $_.Target.Offset -eq 0 }).Count -ne 1) {
    throw 'C4I002 did not lower to the first 112-byte interface view.'
}
Mark-CodeLabel -Label '__c4_test_failure'

Reset-TestEmitter
$modeNode = [pscustomobject]@{
    C4IntrinsicId='C4I003';C4TypeArgument=$interfaceName;Type='Void'
    Arguments=@(
        [pscustomobject]@{Kind='Variable';Type="ComRef<$interfaceName>";Value=$null},
        [pscustomobject]@{Kind='Integer';Type='Integer';Value=-7}
    )
}
Emit-SharnouC4IntrinsicCall -Node $modeNode -Registry $registry
if (@($script:CodeFixups | Where-Object { $_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_frame' -and $_.Target.Offset -eq 0 }).Count -ne 1 -or
    @($script:CodeFixups | Where-Object { $_.Kind -ceq 'Code' }).Count -ne 2) {
    throw 'C4I003 does not validate the borrowed view before storing hresult mode.'
}
$storePattern = [byte[]]@(0x41,0x89,0x42,0x14)
$storeFound = $false
for ($i=0; $i -le ($script:Code.Count - $storePattern.Length); $i++) {
    $match=$true
    for($j=0;$j -lt $storePattern.Length;$j++){if($script:Code[$i+$j]-ne $storePattern[$j]){$match=$false;break}}
    if($match){$storeFound=$true;break}
}
if(-not $storeFound){throw 'C4I003 did not store the supplied int32 at object-header offset 0x14.'}
Mark-CodeLabel -Label '__c4_test_failure'

Reset-TestEmitter
$fixtureNode = [pscustomobject]@{
    C4IntrinsicId='C4I004';Type='NativeBufferDataRef<U8>'
    Arguments=@([pscustomobject]@{Kind='Integer';Type='Integer';Value=2})
}
Emit-SharnouC4IntrinsicCall -Node $fixtureNode -Registry $registry
$ro = @($script:CodeFixups | Where-Object { $_.Kind -ceq 'ReadOnlyData' })
if ($ro.Count -ne 1 -or $ro[0].Target.Symbol -cne '__c4i004_rgba_fixture' -or
    [int]$ro[0].Target.Offset -ne 0) {
    throw 'C4I004 fixture ID 2 did not lower to the RGBA fixture symbol.'
}
Mark-CodeLabel -Label '__c4_test_failure'

Reset-TestEmitter
$traceNode = [pscustomobject]@{C4IntrinsicId='C4I005';Type='NativeStructRef<C4_TRACE_HEADER_V1>';Arguments=@()}
Emit-SharnouC4IntrinsicCall -Node $traceNode -Registry $registry
if (@($script:CodeFixups | Where-Object { $_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_frame' -and $_.Target.Offset -eq 4032 }).Count -ne 1) {
    throw 'C4I005 pointer is not frame+0x0FC0.'
}
Mark-CodeLabel -Label '__c4_test_failure'

Reset-TestEmitter
$diagNode = [pscustomobject]@{C4IntrinsicId='C4I006';Type='NativeStructRef<C4_DIAG_COUNTERS_V1>';Arguments=@()}
Emit-SharnouC4IntrinsicCall -Node $diagNode -Registry $registry
if (@($script:CodeFixups | Where-Object { $_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_frame' -and $_.Target.Offset -eq 26936 }).Count -ne 1) {
    throw 'C4I006 pointer is not frame+0x6938.'
}
Mark-CodeLabel -Label '__c4_test_failure'


Reset-TestEmitter
$exportNode=[pscustomobject]@{C4IntrinsicId='C4I007';Type='Void';Arguments=@()}
Emit-SharnouC4IntrinsicCall -Node $exportNode -Registry $registry
Mark-CodeLabel -Label '__c4_test_failure'
$exportIat=@($script:CodeFixups|Where-Object{$_.Kind -ceq 'Iat'})
$getStdCalls=@($exportIat|Where-Object{[int]$_.TargetOffset -eq 0x70})
$writeFileCalls=@($exportIat|Where-Object{[int]$_.TargetOffset -eq 0x78})
if($getStdCalls.Count -ne 1 -or $writeFileCalls.Count -ne 3 -or $exportIat.Count -ne 4){
    throw "C4I007 IAT inventory mismatch: GetStdHandle=$($getStdCalls.Count), WriteFile=$($writeFileCalls.Count)."
}
$subE0=[byte[]]@(0x48,0x81,0xEC,0xE0,0,0,0);$addE0=[byte[]]@(0x48,0x81,0xC4,0xE0,0,0,0)
$subCount=0;$addCount=0
for($i=0;$i -le $script:Code.Count-$subE0.Length;$i++){$match=$true;for($j=0;$j -lt $subE0.Length;$j++){if($script:Code[$i+$j]-ne $subE0[$j]){$match=$false;break}};if($match){$subCount++}}
for($i=0;$i -le $script:Code.Count-$addE0.Length;$i++){$match=$true;for($j=0;$j -lt $addE0.Length;$j++){if($script:Code[$i+$j]-ne $addE0[$j]){$match=$false;break}};if($match){$addCount++}}
if($subCount -ne 1 -or $addCount -ne 2){throw "C4I007 stack restore mismatch: SUB=$subCount ADD=$addCount."}
$ioFixups=@($script:CodeFixups|Where-Object{$_.Kind -ceq 'WritableData' -and $_.Target.Symbol -ceq '__c4_probe_frame' -and [int]$_.Target.Offset -eq 26592})
if($ioFixups.Count -ne 9){throw "C4I007 must recompute io_scratch on success/failure paths for all three writes; found $($ioFixups.Count)."}

$exportCode=[byte[]]$script:Code.ToArray()

# The 32/64-byte chunk lengths are disp32 + imm32 C7 stores. Each encoding
# is exactly 11 bytes; an extra zero between disp32 and imm32 shifts the
# decoder into the following byte-loop and causes a native access violation.
$expectedChunkStores = @(
    [pscustomobject]@{Name='tail chunk byte count';Bytes=[byte[]]@(0xC7,0x84,0x24,0xC8,0,0,0,0x20,0,0,0)},
    [pscustomobject]@{Name='tail output length';Bytes=[byte[]]@(0xC7,0x84,0x24,0xCC,0,0,0,0x41,0,0,0)},
    [pscustomobject]@{Name='full chunk byte count';Bytes=[byte[]]@(0xC7,0x84,0x24,0xC8,0,0,0,0x40,0,0,0)},
    [pscustomobject]@{Name='full output length';Bytes=[byte[]]@(0xC7,0x84,0x24,0xCC,0,0,0,0x81,0,0,0)}
)
foreach($expected in $expectedChunkStores){
    $count=0
    for($i=0;$i -le $exportCode.Length-$expected.Bytes.Length;$i++){
        $match=$true
        for($j=0;$j -lt $expected.Bytes.Length;$j++){
            if($exportCode[$i+$j] -ne $expected.Bytes[$j]){$match=$false;break}
        }
        if($match){$count++}
    }
    if($count -ne 1){
        throw "C4I007 must emit exactly one canonical 11-byte '$($expected.Name)' C7 disp32+imm32 store; found $count."
    }
}
$disp32ModRm=@(0x84,0x8C,0x94,0x9C,0xA4,0xAC,0xB4,0xBC)
$disp8ModRm=@(0x44,0x4C,0x54,0x5C,0x64,0x6C,0x74,0x7C)
foreach($disp in @(0xB8,0xC0,0xC8,0xCC)){
    $d=[BitConverter]::GetBytes([int]$disp)
    $found=$false
    for($i=0;$i -le $exportCode.Length-6;$i++){
        if(($disp32ModRm -contains [int]$exportCode[$i]) -and $exportCode[$i+1] -eq 0x24 -and
           $exportCode[$i+2] -eq $d[0] -and $exportCode[$i+3] -eq 0 -and
           $exportCode[$i+4] -eq 0 -and $exportCode[$i+5] -eq 0){$found=$true;break}
    }
    if(-not $found){throw ("C4I007 [RSP+0x{0:X2}] lacks SIB + disp32." -f $disp)}
    for($i=0;$i -le $exportCode.Length-3;$i++){
        if(($disp8ModRm -contains [int]$exportCode[$i]) -and $exportCode[$i+1] -eq 0x24 -and
           $exportCode[$i+2] -eq [byte]$disp){
            throw ("C4I007 contains signed disp8 for [RSP+0x{0:X2}]." -f $disp)
        }
    }
}
$failureJump=@($script:CodeFixups|Where-Object{$_.Kind -ceq 'Code' -and $_.EdgeKind -ceq 'unconditional' -and $_.Target -ceq '__c4_test_failure'})
if($failureJump.Count -ne 1){throw 'C4I007 failure cleanup must branch to the owning function failure label exactly once.'}
$failureAt=[int]$failureJump[0].SourceOffset
$restore=[byte[]]@(0x48,0x81,0xC4,0xE0,0,0,0)
if($failureAt -lt 7 -or -not ([BitConverter]::ToString($exportCode[($failureAt-7)..($failureAt-1)]) -ceq [BitConverter]::ToString($restore))){
    throw 'C4I007 failure cleanup must restore RSP by 0xE0 before the owning-function failure branch.'
}

[IO.Directory]::CreateDirectory($OutputDirectory) | Out-Null
$report = [pscustomobject][ordered]@{
    schema='sharnou.tri02c.c4-intrinsics-producer-report.v1'
    candidateHeadSha=$actualHead
    stageDisposition='PASS_C4_INTRINSICS_AND_LINKED_MANIFEST_AUDIT_ONLY'
    candidateReadiness=[string]$policy.candidateReadiness
    candidateEvidenceExecutionAuthorized=[bool]$close01Gate.candidateEvidenceExecutionAuthorized
    qualificationPromotionAuthorized=[bool]$close01Gate.qualificationPromotionAuthorized
    qualificationScope='INTRINSIC_AND_LINKED_CODE_UNIT_STAGE_ONLY'
    qualificationDisposition=[string]$policy.qualificationDisposition
    linkedCodeUnitQualificationDisposition=$linkedManifest.QualificationDisposition
    registrySchema=$registry.Schema
    intrinsicCount=$registry.Intrinsics.Count
    c4StructOverlayCount=$registry.StructOverlay.LayoutCount
    rdataFixtureBundleSha256=$registry.RdataFixtureBundle.Sha256
    rdataFixtureBundleBytes=$registry.RdataFixtureBundle.LengthBytes
    writableDataVirtualSizeBytes=$registry.WritableDataLayout.VirtualSizeBytes
    codeUnitBodyCount=$codeUnit.bodyCount
    c4i001=@{initializerCalls=$initCalls.Count;codeAddressFixups=$initCodePointers.Count;writableDataFixups=$initDataFixups.Count;exactFrameZeroingSequence=$zeroFound}
    c4i002='PASS_TYPED_VIEW_ADDRESS'
    c4i003='PASS_VIEW_VALIDATION_AND_HRESULT_MODE_STORE'
    c4i004='PASS_COMPILE_TIME_FIXTURE_ID_AND_RDATA_SYMBOL'
    c4i005='PASS_TRACE_HEADER_POINTER'
    c4i006='PASS_DIAGNOSTIC_COUNTERS_POINTER'
    c4i007='PASS_BOUNDED_STDOUT_HEX_EXPORT_E0_VOLATILE_SAFE'
    codeUnitProducerCheck=$codeUnitCheck.result
    linkedProbeManifest=@{
        schema=$linkedManifest.Manifest.schema
        payloadSha256=$linkedManifest.PayloadSha256
        codeUnitSha256=$linkedManifest.CodeUnitSha256
        bodyCount=$linkedManifest.Manifest.bodyInventory.runtimeFunctions
        helperLabelCount=$linkedManifest.Manifest.dispatcher.helperLabels.Count
        handlerLabelCount=$linkedManifest.Manifest.dispatcher.handlerLabels.Count
        totalXdataBytes=$linkedManifest.Manifest.unwind.total_xdata_bytes
        alignmentGapPdataEntries=$linkedManifest.Manifest.unwind.alignmentGapPdataEntries
        bodyMutationRejected=$bodyMutationRejected
        gapMutationRejected=$gapMutationRejected
        manifestPath=$manifestPath
    }
    runtimeExecuted=$false
    finalPeGenerated=$false
}
$reportPath = Join-Path $OutputDirectory 'c4-intrinsics-report.json'
[IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
Write-Host "C4 intrinsic registry/lowering producer checks completed: $reportPath"
Write-Host ("Stage disposition: PASS_C4_INTRINSICS_AND_LINKED_MANIFEST_AUDIT_ONLY; overall C4 qualification: " + $policy.qualificationDisposition + '. This test does not build a PE or execute native runtime code.')
