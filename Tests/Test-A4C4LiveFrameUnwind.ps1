[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$fixture = Join-Path $PSScriptRoot 'A4C4.3\NativeBufferLiveFramePositive.sharnou'
$build = Join-Path $root 'Build\A4C4-LiveFrameUnwind'
$exe = Join-Path $build 'NativeBufferLiveFrame.exe'
$frameAuditPath = $exe + '.native-buffer-frames.json'
$ledgerPath = $exe + '.nc3b3a.json'
$unwindPath = $exe + '.unwindinfo.json'
$linkMapPath = $exe + '.unwind-linkmap.json'

foreach ($path in @($compiler,$fixture)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing A4-C.4.3 input: $path" }
}
$sourceSha = [string]$env:EXPECTED_SOURCE_SHA
if ($sourceSha -notmatch '^[a-fA-F0-9]{40}$') { throw 'EXPECTED_SOURCE_SHA must be the exact 40-character candidate commit.' }
New-Item -ItemType Directory -Path $build -Force | Out-Null

$script:Positive = 0
$script:Negative = 0
$script:Failed = 0
function Assert-C43 {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) { $script:Failed++; throw "A4-C.4.3 assertion failed: $Name" }
    $script:Positive++
    Write-Host "PASS: $Name"
}
function Reject-C43 {
    param([string]$Name,[string]$Source,[string]$ExpectedDiagnostic)
    $caseDir = Join-Path $build ('negative-' + $Name)
    New-Item -ItemType Directory -Path $caseDir -Force | Out-Null
    $sourcePath = Join-Path $caseDir 'case.sharnou'
    $outputPath = Join-Path $caseDir 'should-not-exist.exe'
    [IO.File]::WriteAllText($sourcePath,$Source,[Text.UTF8Encoding]::new($false))
    $messages = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compiler -Source $sourcePath -Output $outputPath -OutputKind Executable 2>&1
    $exitCode = $LASTEXITCODE
    $joined = ($messages | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    if ($exitCode -eq 0 -or $joined.IndexOf($ExpectedDiagnostic,[StringComparison]::OrdinalIgnoreCase) -lt 0 -or (Test-Path -LiteralPath $outputPath)) {
        $script:Failed++
        throw ("A4-C.4.3 negative case '{0}' did not fail closed. exit={1}{2}{3}" -f $Name,$exitCode,[Environment]::NewLine,$joined)
    }
    $script:Negative++
    Write-Host "PASS (rejected): $Name"
}

$compileOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compiler -Source $fixture -Output $exe -OutputKind Executable 2>&1
$compileExit = $LASTEXITCODE
if ($compileExit -ne 0) {
    throw ("A4-C.4.3 positive compiler invocation failed with exit={0}{1}{2}" -f $compileExit,[Environment]::NewLine,(($compileOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine))
}
Assert-C43 (Test-Path -LiteralPath $exe -PathType Leaf) 'Stage0 emitted actual AMD64 executable'
foreach ($sidecar in @($frameAuditPath,$ledgerPath,$unwindPath,$linkMapPath)) {
    Assert-C43 (Test-Path -LiteralPath $sidecar -PathType Leaf) "actual emitted sidecar exists: $(Split-Path -Leaf $sidecar)"
}

$runOutput = & $exe 2>&1
$runExit = $LASTEXITCODE
Assert-C43 ($runExit -eq 0) "actual generated executable exits zero (exit=$runExit)"

$frameAudit = Get-Content -LiteralPath $frameAuditPath -Raw | ConvertFrom-Json
$ledger = Get-Content -LiteralPath $ledgerPath -Raw | ConvertFrom-Json
$unwind = Get-Content -LiteralPath $unwindPath -Raw | ConvertFrom-Json
$linkMap = Get-Content -LiteralPath $linkMapPath -Raw | ConvertFrom-Json
Assert-C43 ($frameAudit.schema -ceq 'sharnou.compiler.native-buffer-live-frame-audit/1') 'live-frame audit schema'
Assert-C43 ($frameAudit.source_commit -ceq $sourceSha) 'live-frame audit binds exact source commit'
Assert-C43 ($frameAudit.output_image_sha256 -ceq (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()) 'live-frame audit binds final executable bytes'
Assert-C43 ($frameAudit.ownership_ledger_sha256 -ceq (Get-FileHash -LiteralPath $ledgerPath -Algorithm SHA256).Hash.ToLowerInvariant()) 'live-frame audit binds ownership ledger'
Assert-C43 ($frameAudit.unwind_manifest_sha256 -ceq (Get-FileHash -LiteralPath $unwindPath -Algorithm SHA256).Hash.ToLowerInvariant()) 'live-frame audit binds unwind manifest'
Assert-C43 ($frameAudit.unwind_link_map_sha256 -ceq (Get-FileHash -LiteralPath $linkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()) 'live-frame audit binds final PE unwind link map'

$frames = @($frameAudit.frames)
Assert-C43 ($frames.Count -eq 2) 'both executable entry and function frames own NativeBuffer declarations'
$bufferCount = 0
$initializationCount = 0
$functionIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($frame in $frames) {
    Assert-C43 ($functionIds.Add([string]$frame.function_id)) "unique frame identity $($frame.function_id)"
    $allocations = @($frame.native_buffer_layout.allocations)
    $objects = @($frame.native_buffer_objects)
    $initializations = @($frame.descriptor_initializations)
    Assert-C43 ($allocations.Count -gt 0 -and $allocations.Count -eq $objects.Count -and $objects.Count -eq $initializations.Count) "layout/object/initialization counts agree in $($frame.function_id)"
    $bufferCount += $allocations.Count
    $initializationCount += $initializations.Count

    $expectedBase = [int]([Math]::Ceiling(($frame.scratch_position + 0x1010) / 16.0) * 16)
    Assert-C43 ([int]$frame.native_buffer_layout.frame_base_offset -eq $expectedBase) "payload allocation begins after the entire legacy scratch reservation in $($frame.function_id)"
    Assert-C43 ([int]$frame.required_local_bytes -eq [int]$frame.native_buffer_layout.frame_end_offset) "live frame reservation reaches planned final buffer end in $($frame.function_id)"
    Assert-C43 ([int]$frame.sub_allocation_bytes -ge [int]$frame.required_local_bytes) "stack allocation contains all buffer payload and guards in $($frame.function_id)"
    $extraPushes = @($frame.prologue_operations | Where-Object { $_.kind -eq 'push_nonvol' -and $_.register -cne 'RBP' }).Count
    $expectedSub = [int]([Math]::Ceiling(([int]$frame.required_local_bytes + (8 * $extraPushes)) / 16.0) * 16) - (8 * $extraPushes)
    Assert-C43 ([int]$frame.sub_allocation_bytes -eq $expectedSub) "Win64 stack allocation formula includes enlarged NativeBuffer frame in $($frame.function_id)"
    Assert-C43 ([int]$frame.total_stack_delta_bytes -eq (8 * (1 + $extraPushes) + [int]$frame.sub_allocation_bytes)) "total stack delta matches frame allocation in $($frame.function_id)"
    Assert-C43 (([int]$frame.total_stack_delta_bytes % 16) -eq 8) "Win64 caller-entry alignment preserved in $($frame.function_id)"
    $probeOps = @($frame.prologue_operations | Where-Object { $_.kind -eq 'stack_probe' })
    Assert-C43 ($probeOps.Count -eq 1) "large native frame records exactly one stack probe in $($frame.function_id)"
    $allocOps = @($frame.prologue_operations | Where-Object { $_.kind -eq 'alloc_stack' })
    Assert-C43 ($allocOps.Count -eq 1 -and [int]$allocOps[0].immediate -eq [int]$frame.sub_allocation_bytes) "prologue allocation opcode ledger matches actual frame size in $($frame.function_id)"

    $ledgerFunction = @($ledger.functions | Where-Object { [string]$_.function_id -ceq [string]$frame.function_id })
    Assert-C43 ($ledgerFunction.Count -eq 1) "ownership ledger contains one matching function record in $($frame.function_id)"
    Assert-C43 ([int]$ledgerFunction[0].required_local_bytes -eq [int]$frame.required_local_bytes) "ownership ledger binds final NativeBuffer local extent in $($frame.function_id)"
    Assert-C43 ([int]$ledgerFunction[0].sub_allocation_bytes -eq [int]$frame.sub_allocation_bytes) "ownership ledger binds SUB RSP in $($frame.function_id)"
    Assert-C43 ([int]$ledgerFunction[0].total_stack_delta_bytes -eq [int]$frame.total_stack_delta_bytes) "ownership ledger binds Win64 stack delta in $($frame.function_id)"
    $unwindRecord = @($unwind.records | Where-Object { [string]$_.function_id -ceq [string]$frame.function_id })
    Assert-C43 ($unwindRecord.Count -eq 1) "UNWIND_INFO manifest has one record for $($frame.function_id)"
    $peFunction = @($linkMap.functions | Where-Object { [string]$_.function_id -ceq [string]$frame.function_id })
    Assert-C43 ($peFunction.Count -eq 1) "final PE unwind link map has one function for $($frame.function_id)"
    Assert-C43 ([int]$peFunction[0].end_rva -gt [int]$peFunction[0].begin_rva) "final PE runtime-function range is nonempty for $($frame.function_id)"

    for ($i=0; $i -lt $allocations.Count; $i++) {
        $a = $allocations[$i]; $o = $objects[$i]; $init = $initializations[$i]
        Assert-C43 ([int]$o.descriptor_offset -eq [int]$a.descriptor_offset) "descriptor slot agrees with layout for $($a.name)"
        Assert-C43 ([int]$o.payload_offset -eq [int]$a.payload_offset) "payload stack offset agrees with layout for $($a.name)"
        Assert-C43 ([int]$o.capacity_bytes -eq [int]$a.capacity_bytes) "capacity remains exact for $($a.name)"
        Assert-C43 ([int]$o.leading_guard_offset -eq [int]$a.leading_guard_offset -and [int]$o.trailing_guard_offset -eq [int]$a.trailing_guard_offset) "both guard regions are reserved for $($a.name)"
        Assert-C43 ([int]$init.source_symbol_id -eq [int]$a.symbol_id -and [int]$init.capacity_bytes -eq [int]$a.capacity_bytes) "descriptor initialization is bound to the source object for $($a.name)"
        Assert-C43 ([int]$init.code_length -eq 31 -and [string]$init.code_sha256 -match '^[a-f0-9]{64}$') "descriptor pointer/capacity instruction sequence is recorded for $($a.name)"
    }
}
Assert-C43 ($bufferCount -eq 6 -and $initializationCount -eq 6) 'six local buffers across entry and nested function scopes'
Assert-C43 (@($frames | Where-Object { $_.native_buffer_layout.allocations.Count -eq 4 }).Count -eq 1) 'entry frame contains four NativeBuffer objects'
Assert-C43 (@($frames | Where-Object { $_.native_buffer_layout.allocations.Count -eq 2 }).Count -eq 1) 'nested function frame contains two NativeBuffer objects'
Assert-C43 ([int]($frames | Measure-Object -Property sub_allocation_bytes -Maximum).Maximum -gt 0x1000) 'actual NativeBuffer frame exceeds a page and requires stack probing'

$negativeCases = @(
    @{ Name='zero'; Source='let b = sh_native_buffer_u8_read_only(0);'; Diagnostic='range 1..4096' },
    @{ Name='negative'; Source='let b = sh_native_buffer_u8_read_only(-1);'; Diagnostic='range 1..4096' },
    @{ Name='over-limit'; Source='let b = sh_native_buffer_u8_write_only(4097);'; Diagnostic='range 1..4096' },
    @{ Name='i32-misaligned'; Source='let b = sh_native_buffer_i32_read_write(6);'; Diagnostic='divisible by its 4-byte element width' },
    @{ Name='dynamic-capacity'; Source=('let capacity = 32;' + [Environment]::NewLine + 'let b = sh_native_buffer_u8_read_only(capacity);'); Diagnostic='compile-time constant integer expression' },
    @{ Name='wrong-arity'; Source='let b = sh_native_buffer_u8_read_only(4, 8);'; Diagnostic='exactly one compile-time capacity argument' },
    @{ Name='wrong-type'; Source='let b = sh_native_buffer_u8_read_only("8");'; Diagnostic='capacity must be an integer constant expression' },
    @{ Name='unregistered-profile'; Source='let b = sh_native_buffer_i32_write_only(16);'; Diagnostic='Undefined function or standard-library intrinsic' },
    @{ Name='read-as-value'; Source=('let b = sh_native_buffer_u8_read_only(8);' + [Environment]::NewLine + 'print(b);'); Diagnostic='not a first-class value' },
    @{ Name='copy-assignment'; Source=('let b = sh_native_buffer_u8_read_only(8);' + [Environment]::NewLine + 'b = sh_native_buffer_u8_read_only(8);'); Diagnostic='cannot be assigned or copied' },
    @{ Name='parameter-by-value'; Source='fn bad(NativeBuffer<U8> value) { return 0; }'; Diagnostic='cannot be a Win64 function parameter' }
)
foreach ($case in $negativeCases) {
    Reject-C43 -Name $case.Name -Source $case.Source -ExpectedDiagnostic $case.Diagnostic
}

$raw = [ordered]@{
    schema='sharnou.a4c4.3-live-frame-unwind-evidence.v1'
    source_commit=$sourceSha
    executable_sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    frame_audit_sha256=(Get-FileHash -LiteralPath $frameAuditPath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ledgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256=(Get-FileHash -LiteralPath $unwindPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_link_map_sha256=(Get-FileHash -LiteralPath $linkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()
    runtime_exit_code=$runExit
    frame_count=$frames.Count
    buffer_count=$bufferCount
    descriptor_initialization_count=$initializationCount
    positive_assertions=$script:Positive
    negative_rejections=$script:Negative
    total_assertions=($script:Positive + $script:Negative)
    failures=$script:Failed
    result='PASS_LIVE_NATIVEBUFFER_FRAME_AND_UNWIND_CANDIDATE'
    boundary=@(
        'payload and guard areas are reserved in the actual function frame',
        'the 16-byte local pointer/capacity descriptor is initialized',
        'the exact allocated frame is consumed by the existing stack-probe and Win64 unwind path',
        'payload/guard bytes are not initialized or checked in this child',
        'NativeBuffer indexing, dereference, arithmetic, parameter/return, pass-by-value and native borrowing remain disabled'
    )
}
$evidencePath = Join-Path $build 'a4c4-live-frame-unwind-evidence.json'
[IO.File]::WriteAllText($evidencePath,($raw | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.4.3: positive={0}; negative={1}; total={2}; frames={3}; buffers={4}; runtime_exit={5}" -f $script:Positive,$script:Negative,$raw.total_assertions,$frames.Count,$bufferCount,$runExit)
Write-Host "A4C43_EVIDENCE_SHA256=$((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
Write-Host "A4C43_RESULT=$($raw.result)"

# Child processes used by negative fixtures deliberately exit non-zero. Reset the
# PowerShell native exit status after all expected rejections have been verified.
$global:LASTEXITCODE = 0
