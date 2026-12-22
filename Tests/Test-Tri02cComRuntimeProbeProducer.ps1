[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedHeadSha,
    [Parameter(Mandatory)][string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$outputRoot = [IO.Path]::GetFullPath((Join-Path $repositoryRoot $OutputDirectory))
New-Item -ItemType Directory -Path $outputRoot -Force | Out-Null

$actualHead = (& git -C $repositoryRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $actualHead -cne $ExpectedHeadSha.ToLowerInvariant()) {
    throw ("Exact-head mismatch. Expected " + $ExpectedHeadSha + "; got " + $actualHead + ".")
}

$part1Path = Join-Path $repositoryRoot 'Stage0/SharnouC4ComProbe.ps1'
$part2Path = Join-Path $repositoryRoot 'Stage0/SharnouC4ComDispatcher.ps1'
$policyPath = Join-Path $repositoryRoot 'Manifests/Tri02cComRuntimeProbePolicy.v1.json'
$framePath = Join-Path $repositoryRoot 'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json'
$contractsPath = Join-Path $repositoryRoot 'Manifests/Win64D3D11ComContracts.v1.json'

foreach ($path in @($part1Path, $part2Path, $policyPath, $framePath, $contractsPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ("Required C4 producer input missing: " + $path) }
}
$policy = Get-Content -LiteralPath $policyPath -Raw -Encoding UTF8 | ConvertFrom-Json
$close01Gate = $policy.qualificationEvidence.close01Gate
if ([string]$policy.schema -cne 'sharnou.native.tri02c-com-runtime-probe-policy.v1' -or
    [string]$policy.candidateReadiness -cne 'READY_FOR_ACCEPTANCE_AUDIT' -or
    [string]$policy.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
    $close01Gate.candidateEvidenceExecutionAuthorized -ne $true -or
    $close01Gate.qualificationPromotionAuthorized -ne $false) {
    throw 'C4 producer requires the CLOSE-02 evidence-only two-axis policy.'
}
foreach ($path in @($part1Path, $part2Path)) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$parseErrors) | Out-Null
    if (@($parseErrors).Count -ne 0) {
        $detail = @($parseErrors | ForEach-Object {
            "line $($_.Extent.StartLineNumber):$($_.Extent.StartColumnNumber) $($_.Message)"
        }) -join '; '
        throw ("PowerShell parser failure in " + $path + ": " + $detail)
    }
}

. $part2Path

$codeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath $policyPath -FrameManifestPath $framePath -ComContractsPath $contractsPath
$staticResult = Test-SharnouC4RuntimeProbeCodeUnit -CodeUnit $codeUnit
if ([string]$codeUnit.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
    [string]$codeUnit.stageDisposition -cne 'PASS_C4_PART2_CODE_UNIT_GENERATION_ONLY' -or
    [string]$codeUnit.overallQualificationDisposition -cne [string]$policy.qualificationDisposition -or
    [string]$staticResult.stageDisposition -cne 'PASS_STATIC_CODE_UNIT_INVARIANTS_ONLY' -or
    [string]$staticResult.qualificationDisposition -cne [string]$policy.qualificationDisposition -or
    [string]$staticResult.codeUnitQualificationDisposition -cne 'DEFER_NOT_ACCEPTED') {
    throw 'C4 producer stage, linked-code-unit local state, and overall policy disposition are not independently bound.'
}

$expectedPrologue = '55 48 89 E5 48 81 EC 80 00 00 00'
$expectedEpilogue = '48 81 C4 80 00 00 00 5D C3'
$expectedUnwind = '01 0B 03 05 0B F2 04 03 01 50 00 00'

if ([int]$codeUnit.bodyCount -ne 136) { throw ("Expected 136 runtime bodies; got " + $codeUnit.bodyCount + ".") }
if ([int]$codeUnit.methodImplementationCount -ne 26) { throw 'Expected exactly 26 implemented COM methods.' }
if ([int]$codeUnit.rel32.count -ne 26 -or -not $codeUnit.rel32.allResolved) {
    throw 'Expected 26 fully resolved external contract-thunk rel32 fixups.'
}
if (@($codeUnit.dispatcher.handlerLabels).Count -ne 26) { throw 'Expected 26 dispatcher handler labels.' }
if (@($codeUnit.bodies | Where-Object { $_.kind -ceq 'dispatcher' }).Count -ne 1) { throw 'Dispatcher body inventory mismatch.' }
if (@($codeUnit.bodies | Where-Object { $_.kind -ceq 'frameless_initializer' }).Count -ne 1) { throw 'Initializer body inventory mismatch.' }
if (@($codeUnit.bodies | Where-Object { $_.kind -ceq 'contract_thunk' }).Count -ne 26) { throw 'Contract thunk body inventory mismatch.' }
if (@($codeUnit.bodies | Where-Object { $_.kind -ceq 'fallback_thunk' }).Count -ne 108) { throw 'Fallback thunk body inventory mismatch.' }

if ([string]$codeUnit.dispatcher.prologueHex -cne $expectedPrologue) { throw 'Dispatcher prologue metadata mismatch.' }
if ([string]$codeUnit.dispatcher.epilogueHex -cne $expectedEpilogue) { throw 'Dispatcher epilogue metadata mismatch.' }
if ([string]$codeUnit.dispatcher.unwindInfoHex -cne $expectedUnwind) { throw 'Dispatcher UNWIND_INFO metadata mismatch.' }
if ([int]$codeUnit.dispatcher.helperFrameContract.dispatcherFrameSizeBytes -ne 128) { throw 'Dispatcher frame allocation is not 0x80.' }
if ([string]$codeUnit.dispatcher.helperFrameContract.outgoingHomeArea -cne '[RBP-0x80..RBP-0x61]') { throw 'Dispatcher outgoing home-area boundary mismatch.' }
if (-not $codeUnit.helperPreconditions.dispatcherRSPIs16ByteAlignedAtCallSites -or
    -not $codeUnit.helperPreconditions.dispatcherOutgoingHomeAreaDoesNotOverlapPersistentLocals -or
    -not $codeUnit.helperPreconditions.dispatcherOutgoingHomeAreaUsedByTopLevelCalls) {
    throw 'Dispatcher call-frame preconditions were not retained.'
}
if ([int]$codeUnit.traceContract.capacity -ne 128 -or
    [int]$codeUnit.traceContract.recordSizeBytes -ne 176 -or
    [string]$codeUnit.traceContract.publication -cne 'SFENCE_then_magic_qword_store_last') {
    throw 'Trace publication/capacity contract mismatch.'
}

$bytes = [byte[]]$codeUnit.codeBytes
if ($bytes.Length -lt 20) { throw 'Linked code unit is unexpectedly short.' }
$prologueHex = [BitConverter]::ToString($bytes, 0, 11).Replace('-', ' ')
$epilogueOffset = [int]$codeUnit.dispatcher.mainEpilogueOffset
if ($epilogueOffset -lt 11 -or ($epilogueOffset + 9) -gt $bytes.Length) { throw 'Dispatcher epilogue offset is outside the linked code unit.' }
$epilogueHex = [BitConverter]::ToString($bytes, $epilogueOffset, 9).Replace('-', ' ')
if ($prologueHex -cne $expectedPrologue) { throw ("Raw linked bytes have wrong prologue: " + $prologueHex) }
if ($epilogueHex -cne $expectedEpilogue) { throw ("Raw linked bytes have wrong epilogue: " + $epilogueHex) }

$sha = [Security.Cryptography.SHA256]::Create()
try {
    $codeSha256 = [Convert]::ToHexString($sha.ComputeHash($bytes)).ToLowerInvariant()
} finally {
    $sha.Dispose()
}
$codePath = Join-Path $outputRoot 'c4-com-runtime-probe-code.bin'
[IO.File]::WriteAllBytes($codePath, $bytes)

$sourceHashes = [ordered]@{}
foreach ($item in @(
    @{ name='Part1'; path=$part1Path },
    @{ name='Part2'; path=$part2Path },
    @{ name='Policy'; path=$policyPath },
    @{ name='FrameManifest'; path=$framePath },
    @{ name='ComContracts'; path=$contractsPath }
)) {
    $sourceHashes[$item.name] = (Get-FileHash -LiteralPath $item.path -Algorithm SHA256).Hash.ToLowerInvariant()
}
if ($sourceHashes.FrameManifest -cne '7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b' -or
    $sourceHashes.ComContracts -cne 'c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92') {
    throw 'C4 producer input manifests differ from the frozen v4.1 frame or COM contract SHA-256.'
}

$report = [ordered]@{
    schema = 'sharnou.native.tri02c-com-runtime-probe-producer-evidence.v1'
    result = 'PASS_C4_PART2_136_BODY_LINK'
    candidateHeadSha = $actualHead
    candidateReadiness = [string]$policy.candidateReadiness
    candidateEvidenceExecutionAuthorized = [bool]$close01Gate.candidateEvidenceExecutionAuthorized
    qualificationPromotionAuthorized = [bool]$close01Gate.qualificationPromotionAuthorized
    stageDisposition = 'PASS_C4_PART2_136_BODY_LINK_ONLY'
    qualificationScope = 'PART2_CODE_UNIT_GENERATION_AND_STATIC_INVARIANTS_ONLY'
    qualificationDisposition = [string]$policy.qualificationDisposition
    sourceHashes = $sourceHashes
    codeBytesSha256 = $codeSha256
    codeLengthBytes = [int]$bytes.Length
    bodyCount = [int]$codeUnit.bodyCount
    bodyInventory = [ordered]@{
        dispatcher = 1
        framelessInitializer = 1
        contractThunks = 26
        fallbackThunks = 108
    }
    dispatcherHandlers = [int]$codeUnit.methodImplementationCount
    externalRel32FixupCount = [int]$codeUnit.rel32.count
    externalRel32AllResolved = [bool]$codeUnit.rel32.allResolved
    prologueHex = $prologueHex
    epilogueHex = $epilogueHex
    unwindInfoHex = $expectedUnwind
    dispatcherFrameBytes = 128
    outgoingHomeArea = '[RBP-0x80..RBP-0x61]'
    traceCapacity = 128
    traceRecordBytes = 176
    recordPublication = 'SFENCE_then_magic_qword_store_last'
    staticInvariantResult = [string]$staticResult.result
    powerShellParsedOnWindows = $true
    runtimeExecuted = $false
    peImageGenerated = $false
    codeUnitQualificationDisposition = 'DEFER_NOT_ACCEPTED'
}
$reportPath = Join-Path $outputRoot 'c4-producer-report.json'
$reportJson = $report | ConvertTo-Json -Depth 24
[IO.File]::WriteAllText($reportPath, $reportJson + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))

Write-Output 'PASS: C4 Part-2 generated 136-body linked code unit.'
Write-Output 'PASS: 26 external rel32 fixups resolved; 26 method handlers present.'
Write-Output 'PASS: 128-byte dispatcher frame / exact UNWIND_INFO / trace publication contract.'
Write-Output ("CODE_SHA256=" + $codeSha256)
Write-Output ("STAGE_DISPOSITION=PASS_C4_PART2_136_BODY_LINK_ONLY; OVERALL_QUALIFICATION=" + $policy.qualificationDisposition + ' (no PE or native runtime execution)')
