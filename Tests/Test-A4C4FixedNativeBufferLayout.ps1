[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$positive = Join-Path $PSScriptRoot 'A4C4\PositiveNativeBufferLayout.sharnou'
$build = Join-Path $root 'Build\A4C4-NativeBuffer'
$exe = Join-Path $build 'NativeBufferLayout.exe'
$ledgerPath = $exe + '.nc3b3a.json'
$evidencePath = Join-Path $build 'a4c4-native-buffer-evidence.json'
foreach ($p in @($compiler,$verifier,$positive)) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Missing A4-C.4 input: $p" } }
if ($env:EXPECTED_SOURCE_SHA -notmatch '^[0-9a-fA-F]{40}$') { throw 'A4-C.4 requires EXPECTED_SOURCE_SHA.' }
New-Item -ItemType Directory -Path $build -Force | Out-Null
$script:Passed = 0
$script:Negative = [Collections.Generic.List[object]]::new()
function Assert-C4([bool]$ok,[string]$name) {
    if (-not $ok) { throw "A4-C.4 assertion failed: $name" }
    $script:Passed++
    Write-Host "PASS: $name"
}
function ShaFile([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function ShaBytes([byte[]]$b) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($h.ComputeHash($b))).Replace('-','').ToLowerInvariant() } finally { $h.Dispose() }
}
function U16([byte[]]$b,[int]$o) { if ($o -lt 0 -or $o + 2 -gt $b.Length) { throw 'PE U16 OOB' }; [BitConverter]::ToUInt16($b,$o) }
function U32([byte[]]$b,[int]$o) { if ($o -lt 0 -or $o + 4 -gt $b.Length) { throw 'PE U32 OOB' }; [BitConverter]::ToUInt32($b,$o) }
function FindBytes([byte[]]$hay,[byte[]]$needle) {
    $hits = [Collections.Generic.List[int]]::new()
    for ($i=0; $i -le $hay.Length-$needle.Length; $i++) {
        $ok = $true
        for ($j=0; $j -lt $needle.Length; $j++) { if ($hay[$i+$j] -ne $needle[$j]) { $ok=$false; break } }
        if ($ok) { $hits.Add($i) }
    }
    return @($hits.ToArray())
}
function Align16([int]$n) { [int]([Math]::Ceiling([double]$n / 16.0) * 16.0) }
function FrameDisp([int]$p) { [int]($p - 0xF0) }
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }
$compileLog = @(& $compiler -Source $positive -Output $exe -OutputKind Executable 2>&1)
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw ("Positive A4-C.4 compile failed: " + ($compileLog -join [Environment]::NewLine)) }
& $verifier -Path $exe -ImageKind Executable
if (-not (Test-Path -LiteralPath $ledgerPath -PathType Leaf)) { throw 'A4-C.4 compiler ownership ledger is missing.' }
$ledger = Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-C4 ($ledger.source_commit -ceq $env:EXPECTED_SOURCE_SHA.ToLowerInvariant()) 'Ownership ledger binds exact candidate commit'
$rows = @($ledger.functions | Where-Object { $_.symbol -ceq '__entry' })
Assert-C4 ($rows.Count -eq 1) 'Exactly one executable entry-frame ownership record'
$row = $rows[0]
$bufferRows = @($row.native_buffers)
Assert-C4 ($bufferRows.Count -eq 3) 'Ownership ledger contains all three compiler-owned buffers'
$sourceLines = [IO.File]::ReadAllLines($positive,[Text.Encoding]::UTF8)
$sourceBuffers = [Collections.Generic.List[object]]::new()
foreach ($line in $sourceLines) {
    if ($line -match '^let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*NativeBuffer<([A-Za-z0-9_]+),\s*(read_only|write_only|read_write)>\((\d+)\);$') {
        $element = [string]$Matches[2]
        $width = if ($element -ceq 'U8') { 1 } elseif ($element -ceq 'I32') { 4 } else { throw "Unexpected source element type $element" }
        $capacity = [int]$Matches[4]
        $sourceBuffers.Add([pscustomobject]@{
            Name=[string]$Matches[1]; Element=$element; Access=[string]$Matches[3]
            Width=$width; Capacity=$capacity; Count=[int]($capacity/$width)
        })
    }
}
Assert-C4 ($sourceBuffers.Count -eq 3) 'Independent source parser finds three fixed-capacity constructors'
$slotCursor = 0
$expectedLayouts = [Collections.Generic.List[object]]::new()
foreach ($sourceBuffer in $sourceBuffers) {
    $descriptorSlot = $slotCursor
    $storageStartSlot = $descriptorSlot + 1
    $storageStart = 0x80 + ($storageStartSlot * 16)
    $payload = $storageStart + 16
    $suffix = $payload + $sourceBuffer.Capacity
    $allocatedBytes = Align16 (32 + $sourceBuffer.Capacity)
    $storageSlots = [int]($allocatedBytes / 16)
    $expectedLayouts.Add([pscustomobject]@{
        Name=$sourceBuffer.Name; Element=$sourceBuffer.Element; Access=$sourceBuffer.Access
        Capacity=$sourceBuffer.Capacity; Count=$sourceBuffer.Count; Width=$sourceBuffer.Width; DescriptorSlot=$descriptorSlot
        DescriptorPosition=(0x80+($descriptorSlot*16)); DescriptorCapacityPosition=(0x88+($descriptorSlot*16))
        Prefix=$storageStart; Payload=$payload; Suffix=$suffix; AllocatedBytes=$allocatedBytes
        StorageSlots=$storageSlots
    })
    $slotCursor = $storageStartSlot + $storageSlots
}
Assert-C4 ([int]$row.local_slot_count -eq $slotCursor) 'Independent allocator reproduces descriptor and backing-storage slot count'
Assert-C4 ($bufferRows.Count -eq $expectedLayouts.Count) 'Ledger buffer count equals independent source allocation count'
for ($i=0; $i -lt $expectedLayouts.Count; $i++) {
    $e = $expectedLayouts[$i]; $a = $bufferRows[$i]
    Assert-C4 ([string]$a.name -ceq $e.Name -and [string]$a.element_type -ceq $e.Element -and [string]$a.access -ceq $e.Access) "Buffer $($e.Name) identity and access descriptor"
    Assert-C4 ([int]$a.descriptor_slot -eq $e.DescriptorSlot -and [int]$a.descriptor_position -eq $e.DescriptorPosition -and [int]$a.descriptor_capacity_position -eq $e.DescriptorCapacityPosition) "Buffer $($e.Name) descriptor frame offsets"
    Assert-C4 ([int]$a.prefix_guard_position -eq $e.Prefix -and [int]$a.payload_position -eq $e.Payload -and [int]$a.suffix_guard_position -eq $e.Suffix) "Buffer $($e.Name) two-sided guard/payload offsets"
    Assert-C4 ([int]$a.capacity_bytes -eq $e.Capacity -and [int]$a.element_count -eq $e.Count -and [int]$a.element_width_bytes -eq $e.Width) "Buffer $($e.Name) exact byte capacity and element count"
    Assert-C4 ([int]$a.guard_bytes_each_side -eq 16 -and [int]$a.frame_alignment -eq 16 -and [int]$a.allocated_storage_bytes -eq $e.AllocatedBytes -and [int]$a.allocated_storage_slots -eq $e.StorageSlots) "Buffer $($e.Name) aligned allocation extent and 16-byte guards"
    Assert-C4 ([string]$a.provenance -ceq 'compiler_local' -and [string]$a.owner -ceq 'caller_frame' -and [string]$a.lifetime -ceq 'lexical_scope' -and [string]$a.source_visibility -ceq 'lexical_scope' -and [string]$a.storage_lifetime -ceq 'function_frame' -and [string]$a.borrow -ceq 'disabled_until_a4c5') "Buffer $($e.Name) owner, lexical visibility and function-frame storage metadata"
}
$nodeCount = 4
$tempSlots = [Math]::Max(8,($nodeCount+8))
$required = [int](0x80 + ($slotCursor*16) + ($tempSlots*16) + 0x1010)
$expectedFrame = Align16 $required
Assert-C4 ([int]$row.temp_slots -eq $tempSlots -and [int]$row.required_local_bytes -eq $required) 'Independent frame-footprint recomputation matches ownership ledger'
Assert-C4 ([int]$row.sub_allocation_bytes -eq $expectedFrame -and [int]$row.total_stack_delta_bytes -eq ($expectedFrame+8)) 'Unwindable frame allocation and total stack delta match independent calculation'
Assert-C4 ($expectedFrame -ge 0x1000) 'Maximum-capacity fixture exercises stack-probe frame path'
$bytes = [IO.File]::ReadAllBytes($exe)
$pe = U32 $bytes 0x3C
Assert-C4 ((U16 $bytes ($pe+4)) -eq 0x8664 -and (U16 $bytes ($pe+24)) -eq 0x020B) 'Output is AMD64 PE32+'
$sectionCount = U16 $bytes ($pe+6); $optionalSize = U16 $bytes ($pe+20); $sectionTable = $pe+24+$optionalSize
$sections = [Collections.Generic.List[object]]::new()
for ($i=0; $i -lt $sectionCount; $i++) {
    $off = $sectionTable + (40*$i)
    $name = [Text.Encoding]::ASCII.GetString($bytes,$off,8).Trim([char[]]@(0))
    $sections.Add([pscustomobject]@{Name=$name;VirtualSize=(U32 $bytes ($off+8));Rva=(U32 $bytes ($off+12));RawSize=(U32 $bytes ($off+16));RawPointer=(U32 $bytes ($off+20))})
}
$textSection = @($sections | Where-Object { $_.Name -ceq '.text' })
Assert-C4 ($textSection.Count -eq 1) 'PE contains exactly one .text section'
$textInfo = $textSection[0]
$textBytes = [byte[]]::new([int]$textInfo.VirtualSize)
[Array]::Copy($bytes,[int]$textInfo.RawPointer,$textBytes,0,$textBytes.Length)
Assert-C4 ((ShaBytes $textBytes) -ceq [string]$ledger.text_sha256) 'Independent .text SHA-256 matches ownership ledger'
foreach ($layout in $expectedLayouts) {
    $payloadLea = [byte[]](@(0x48,0x8D,0x85) + [BitConverter]::GetBytes((FrameDisp $layout.Payload)))
    $descriptorStore = [byte[]](@(0x48,0x89,0x85) + [BitConverter]::GetBytes((FrameDisp $layout.DescriptorPosition)))
    $capacityImmediate = [byte[]](@(0x48,0xB8) + [BitConverter]::GetBytes([UInt64]$layout.Capacity) + @(0x48,0x89,0x85) + [BitConverter]::GetBytes((FrameDisp $layout.DescriptorCapacityPosition)))
    Assert-C4 (@(FindBytes $textBytes $payloadLea).Count -eq 2) "Actual initializer and zero-loop LEAs for $($layout.Name) payload match independently computed frame address"
    Assert-C4 (@(FindBytes $textBytes $descriptorStore).Count -eq 1) "Actual qword descriptor-pointer store for $($layout.Name)"
    Assert-C4 (@(FindBytes $textBytes $capacityImmediate).Count -eq 1) "Actual full-width capacity field initialization for $($layout.Name)"
}
$prefixCanary = [Convert]::ToUInt64('A4C4A4C4D15EA5E1',16)
$suffixCanary = [Convert]::ToUInt64('A4C4A4C4BADC0FFE',16)
foreach ($layout in $expectedLayouts) {
    foreach ($guard in @(
        [pscustomobject]@{Position=$layout.Prefix;Value=$prefixCanary},
        [pscustomobject]@{Position=($layout.Prefix+8);Value=$prefixCanary},
        [pscustomobject]@{Position=$layout.Suffix;Value=$suffixCanary},
        [pscustomobject]@{Position=($layout.Suffix+8);Value=$suffixCanary}
    )) {
        $checkLoad = [byte[]](@(0x48,0x8B,0x85)+[BitConverter]::GetBytes((FrameDisp $guard.Position)))
        Assert-C4 (@(FindBytes $textBytes $checkLoad).Count -ge 3) "Generated guard comparison loads frame word at offset $($guard.Position)"
    }
}
Assert-C4 (@(FindBytes $textBytes ([byte[]]@(0x41,0x88,0x02,0x49,0xFF,0xC2,0xFF,0xC9,0x0F,0x85))).Count -eq 3) 'Each buffer has emitted bounded volatile-register zero-initialization loop'
$probePattern = [byte[]](@(0x49,0x89,0xE2,0x49,0x81,0xEA) + [BitConverter]::GetBytes([int]$expectedFrame) + @(0x48,0x89,0xE0,0x48,0x2D,0x00,0x10,0x00,0x00))
Assert-C4 (@(FindBytes $textBytes $probePattern).Count -eq 1) 'Actual machine code contains target-frame calculation and 4-KiB page-probe loop setup'
$allocPattern = [byte[]](@(0x48,0x81,0xEC)+[BitConverter]::GetBytes([int]$expectedFrame))
Assert-C4 (@(FindBytes $textBytes $allocPattern).Count -eq 1) 'Actual stack allocation immediate matches independently derived frame size'
$prologueOps = @($row.prologue_operations | ForEach-Object { [string]$_.kind })
Assert-C4 ($prologueOps -contains 'stack_probe' -and $prologueOps -contains 'alloc_stack') 'Ownership ledger records stack probing and allocation unwind operations'
$runtimeOutput = @(& $exe 2>&1)
$runtimeExit = $LASTEXITCODE
$runtimeText = ($runtimeOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
Assert-C4 ($runtimeExit -eq 0) "Generated image runs successfully (exit=$runtimeExit)"
Assert-C4 ($runtimeText.Contains('A4C4_NATIVE_BUFFER_RUNTIME_OK')) 'Generated image reaches the post-initialization runtime marker'
$negativeCases = @(
    @{Name='zero-capacity';Source='let bad = NativeBuffer<U8, read_only>(0);';Diagnostic='fixed 1..4096 byte v1 limit'},
    @{Name='negative-capacity';Source='let bad = NativeBuffer<U8, read_only>(-1);';Diagnostic='fixed 1..4096 byte v1 limit'},
    @{Name='above-maximum';Source='let bad = NativeBuffer<U8, read_only>(4097);';Diagnostic='fixed 1..4096 byte v1 limit'},
    @{Name='non-divisible-i32';Source='let bad = NativeBuffer<I32, read_write>(6);';Diagnostic='divisible by the 4-byte'},
    @{Name='unknown-element';Source='let bad = NativeBuffer<F32, read_write>(16);';Diagnostic='only U8 and I32'},
    @{Name='unapproved-u8-access';Source='let bad = NativeBuffer<U8, read_write>(16);';Diagnostic='not authorized'},
    @{Name='dynamic-capacity';Source=('let n = 16;' + [Environment]::NewLine + 'let bad = NativeBuffer<U8, read_only>(n);');Diagnostic='compile-time constant'},
    @{Name='capacity-overflow';Source='let bad = NativeBuffer<U8, read_only>(2147483647 + 1);';Diagnostic='outside the supported signed 32-bit range'}
)
foreach ($case in $negativeCases) {
    $sourcePath = Join-Path $build ($case.Name+'.sharnou')
    $outputPath = Join-Path $build ($case.Name+'.exe')
    [IO.File]::WriteAllText($sourcePath,[string]$case.Source,[Text.UTF8Encoding]::new($false))
    if (Test-Path $outputPath) { Remove-Item $outputPath -Force }
    $caught = $null
    try { & $compiler -Source $sourcePath -Output $outputPath -OutputKind Executable *> $null } catch { $caught = [string]$_.Exception.Message }
    Assert-C4 ($null -ne $caught -and $caught.IndexOf([string]$case.Diagnostic,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Negative fixture rejected with expected diagnostic: $($case.Name)"
    Assert-C4 (-not (Test-Path $outputPath)) "Negative fixture emitted no executable: $($case.Name)"
    $script:Negative.Add([pscustomobject]@{name=$case.Name;source_sha256=(ShaFile $sourcePath);diagnostic_fragment=[string]$case.Diagnostic;result='REJECTED_NO_OUTPUT'})
}
$aliasCases = @(
    @{Name='descriptor-alias';Source=('let first = NativeBuffer<U8, read_only>(16);' + [Environment]::NewLine + 'let second = first;');Diagnostic='cannot be copied, aliased'},
    @{Name='descriptor-reassignment';Source=('let first = NativeBuffer<U8, read_only>(16);' + [Environment]::NewLine + 'first = NativeBuffer<U8, read_only>(32);');Diagnostic='cannot be reassigned'},
    @{Name='buffer-parameter';Source='fn take_buffer(NativeBuffer<U8> value) { return 0; }';Diagnostic='compiler-local descriptor and cannot be a Win64 function parameter'},
    @{Name='stale-lexical-scope';Source=('{' + [Environment]::NewLine + 'let scoped = NativeBuffer<U8, read_only>(16);' + [Environment]::NewLine + '}' + [Environment]::NewLine + 'let escaped = scoped;');Diagnostic="Undefined variable 'scoped'."}
)
foreach ($case in $aliasCases) {
    $sourcePath = Join-Path $build ($case.Name+'.sharnou')
    $outputPath = Join-Path $build ($case.Name+'.out')
    [IO.File]::WriteAllText($sourcePath,[string]$case.Source,[Text.UTF8Encoding]::new($false))
    if (Test-Path $outputPath) { Remove-Item $outputPath -Force }
    $kind = if ($case.Name -ceq 'buffer-parameter') { 'DynamicLibrary' } else { 'Executable' }
    $caught = $null
    try { & $compiler -Source $sourcePath -Output $outputPath -OutputKind $kind *> $null } catch { $caught = [string]$_.Exception.Message }
    Assert-C4 ($null -ne $caught -and $caught.IndexOf([string]$case.Diagnostic,[StringComparison]::OrdinalIgnoreCase) -ge 0) "NativeBuffer non-escape rejection: $($case.Name)"
    Assert-C4 (-not (Test-Path $outputPath)) "Rejected non-escape case emitted no image: $($case.Name)"
    $script:Negative.Add([pscustomobject]@{name=$case.Name;source_sha256=(ShaFile $sourcePath);diagnostic_fragment=[string]$case.Diagnostic;result='REJECTED_NO_OUTPUT'})
}
$evidence = [ordered]@{
    schema='sharnou.a4c4.native-buffer-layout-evidence/1'
    source_commit=$env:EXPECTED_SOURCE_SHA.ToLowerInvariant()
    host=[ordered]@{os=[Environment]::OSVersion.VersionString;is_64_bit_os=[Environment]::Is64BitOperatingSystem;powershell=$PSVersionTable.PSVersion.ToString();runtime=[Environment]::Version.ToString()}
    result='PASS_FIXED_STACK_BUFFER_LAYOUT_MACHINE_CODE_GUARDS_AND_RUNTIME'
    positive_assertions=$script:Passed
    negative_cases=@($script:Negative.ToArray())
    output=[ordered]@{
        image_sha256=(ShaFile $exe);text_sha256=(ShaBytes $textBytes);ownership_ledger_sha256=(ShaFile $ledgerPath)
        source_fixture_sha256=(ShaFile $positive);image_size_bytes=(Get-Item -LiteralPath $exe).Length
        frame_size_bytes=[int]$row.sub_allocation_bytes;required_local_bytes=[int]$row.required_local_bytes
        local_slot_count=[int]$row.local_slot_count;temp_slots=[int]$row.temp_slots
        buffers=@($bufferRows);runtime_exit_code=$runtimeExit;runtime_stdout=$runtimeText
        no_new_memory_probe_imports=$true;buffer_by_value_abi=$false;general_indexing_or_dereference_enabled=$false
    }
}
[IO.File]::WriteAllText($evidencePath,($evidence | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
Write-Host "A4-C.4 positive assertions: $($script:Passed)"
Write-Host "A4-C.4 negative cases: $($script:Negative.Count)"
Write-Host "A4-C.4 image SHA-256: $(ShaFile $exe)"
Write-Host "A4-C.4 evidence: $evidencePath"
