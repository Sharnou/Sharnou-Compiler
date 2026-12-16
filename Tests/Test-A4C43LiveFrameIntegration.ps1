[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$positive = Join-Path $PSScriptRoot 'A4C43\PositiveLiveNativeBufferFrame.sharnou'
$build = Join-Path $root 'Build\A4C43-LiveFrame'
$exe = Join-Path $build 'LiveNativeBufferFrame.exe'
$metadataPath = $exe + '.native-buffers.json'
$ledgerPath = $exe + '.nc3b3a.json'
$unwindPath = $exe + '.unwindinfo.json'
$linkMapPath = $exe + '.unwind-linkmap.json'
foreach ($path in @($compiler,$peVerifier,$positive)) { if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing C4.3 input: $path" } }
if ($env:EXPECTED_SOURCE_SHA -notmatch '^[0-9a-fA-F]{40}$') { throw 'C4.3 requires EXPECTED_SOURCE_SHA.' }
New-Item -ItemType Directory -Path $build -Force | Out-Null
$script:C43AssertionCount = 0
$script:C43RejectedFixtures = [Collections.Generic.List[object]]::new()
function Assert-C43([bool]$ok,[string]$name) {
    if (-not $ok) { throw "A4-C.4.3 assertion failed: $name" }
    $script:C43AssertionCount++
    Write-Host "PASS: $name"
}
function Get-Sha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Get-ByteSha256([byte[]]$data) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash($data))).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
}
function U16([byte[]]$b,[int]$o) { if ($o -lt 0 -or $o+2 -gt $b.Length) { throw 'PE U16 out of range' }; [BitConverter]::ToUInt16($b,$o) }
function U32([byte[]]$b,[int]$o) { if ($o -lt 0 -or $o+4 -gt $b.Length) { throw 'PE U32 out of range' }; [BitConverter]::ToUInt32($b,$o) }
function Align16([long]$n) { [long]([Math]::Ceiling([double]$n/16.0)*16.0) }
function FrameDisp([int]$position) { [int]($position-0xF0) }
function RvaToRaw([uint32]$rva,[object[]]$sections) {
    foreach($section in $sections) {
        $span=[Math]::Max([uint32]$section.VirtualSize,[uint32]$section.RawSize)
        if($rva -ge $section.Rva -and [long]$rva -lt ([long]$section.Rva+[long]$span)) {
            $delta=[long]$rva-[long]$section.Rva
            if($delta -ge $section.RawSize) { throw ("RVA 0x{0:X} has no raw backing" -f $rva) }
            return [int]([long]$section.RawPointer+$delta)
        }
    }
    throw ("Unmapped PE RVA 0x{0:X}" -f $rva)
}
function Assert-BytesAt([byte[]]$actual,[int]$offset,[byte[]]$expected,[string]$label) {
    if($offset -lt 0 -or ($offset+$expected.Length) -gt $actual.Length) { throw "Instruction range out of bounds: $label" }
    for($i=0;$i -lt $expected.Length;$i++) { if($actual[$offset+$i] -ne $expected[$i]) { throw "Machine-code mismatch at $label byte $i" } }
}
function Compile-Reject([string]$name,[string]$source,[string]$diagnostic) {
    $sourcePath=Join-Path $build ($name+'.sharnou')
    $outputPath=Join-Path $build ($name+'.exe')
    [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
    if(Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    $caught=$null
    try { & $compiler -Source $sourcePath -Output $outputPath -OutputKind Executable 2>&1 | Out-String | Out-Null } catch { $caught=[string]$_.Exception.Message }
    Assert-C43 ($null -ne $caught -and $caught.IndexOf($diagnostic,[StringComparison]::OrdinalIgnoreCase) -ge 0) "Rejected: $name"
    Assert-C43 (-not (Test-Path -LiteralPath $outputPath)) "No PE emitted: $name"
    $script:C43RejectedFixtures.Add([pscustomobject]@{name=$name;source_sha256=(Get-Sha256 $sourcePath);diagnostic=$diagnostic;result='REJECTED_NO_IMAGE'})
}
if(Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }
$compileOutput=@(& $compiler -Source $positive -Output $exe -OutputKind Executable 2>&1)
if(-not(Test-Path -LiteralPath $exe -PathType Leaf)) { throw ("C4.3 positive compile failed: "+($compileOutput -join [Environment]::NewLine)) }
& $peVerifier -Path $exe -ImageKind Executable
foreach($path in @($metadataPath,$ledgerPath,$unwindPath,$linkMapPath)) { if(-not(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing compiler evidence sidecar: $path" } }
$meta=Get-Content -LiteralPath $metadataPath -Raw -Encoding UTF8 | ConvertFrom-Json
$ledger=Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
$unwind=Get-Content -LiteralPath $unwindPath -Raw -Encoding UTF8 | ConvertFrom-Json
$linkMap=Get-Content -LiteralPath $linkMapPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-C43 ($meta.schema -ceq 'sharnou.compiler.native-buffer-live-frame-evidence.v1') 'Versioned live-frame evidence schema'
Assert-C43 ($meta.source_commit -ceq $env:EXPECTED_SOURCE_SHA.ToLowerInvariant()) 'Sidecar source identity binds exact candidate SHA'
Assert-C43 ((Get-Sha256 $exe) -ceq $meta.image_sha256) 'Sidecar binds final PE image hash'
Assert-C43 ((Get-Sha256 $ledgerPath) -ceq $meta.ownership_ledger_sha256) 'Sidecar binds NC.3B.3A ownership ledger'
Assert-C43 ((Get-Sha256 ($exe+'.unwindinfo.bin')) -ceq $meta.unwind_binary_sha256) 'Sidecar binds emitted UNWIND_INFO bytes'
Assert-C43 ((Get-Sha256 $unwindPath) -ceq $meta.unwind_manifest_sha256) 'Sidecar binds unwind manifest'
Assert-C43 ((Get-Sha256 $linkMapPath) -ceq $meta.unwind_linkmap_sha256) 'Sidecar binds final unwind/PE link map'
Assert-C43 ($meta.payload_or_guard_bytes_initialized -eq $false -and $meta.payload_or_guard_bytes_inspected -eq $false) 'C4.3 does not initialize or inspect payload/guard bytes'
Assert-C43 ($meta.native_buffer_by_value_abi_enabled -eq $false -and $meta.native_buffer_borrow_enabled -eq $false -and $meta.indexing_or_dereference_enabled -eq $false) 'C4.3 retains strict no-borrow/no-index/no-dereference boundary'
$plannerPath=Join-Path $root 'Tools\SharnouNativeBufferLayout.psm1'
$objectPath=Join-Path $root 'Tools\SharnouNativeBufferObjectModel.psm1'
$schemaPath=Join-Path $root 'Schemas\Native\NativeBufferLocalObject.v1.schema.json'
Assert-C43 ((Get-Sha256 $plannerPath) -ceq $meta.planner_module_sha256) 'Accepted C4.1 planner exact module hash'
Assert-C43 ((Get-Sha256 $objectPath) -ceq $meta.object_model_module_sha256) 'Accepted C4.2 object model exact module hash'
Assert-C43 ((Get-Sha256 $schemaPath) -ceq $meta.object_schema_sha256) 'Accepted C4.2 schema exact hash'
$sourceText=[IO.File]::ReadAllText($positive,[Text.Encoding]::UTF8)
$sourceMatches=[regex]::Matches($sourceText,'(?m)^\s*let\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*NativeBuffer<(U8|I32),\s*(read_only|write_only|read_write)>\((\d+)\);\s*$')
Assert-C43 ($sourceMatches.Count -eq 6) 'Positive source fixture contains six closed-form NativeBuffer declarations'
$allObjects=[Collections.Generic.List[object]]::new()
$allEmissions=[Collections.Generic.List[object]]::new()
foreach($function in @($meta.functions)) {
    $id=[string]$function.function_id
    $ledgerFunctions=@($ledger.functions | Where-Object { [string]$_.function_id -ceq $id })
    Assert-C43 ($ledgerFunctions.Count -eq 1) "Exactly one NC.3B.3A record for $id"
    $frame=$function.planner_layout
    Assert-C43 ($frame.schema -ceq 'sharnou.native-buffer-frame-layout.v1' -and $frame.function_id -ceq $id) "C4.1 planner identity for $id"
    Assert-C43 ([int]$function.required_local_bytes -eq [int]$frame.frame_end_offset -and [int]$function.frame_base_offset -eq [int]$frame.frame_base_offset) "Planner end offset is the live local-frame allocation boundary for $id"
    $requests=@($frame.requested_buffers); $allocations=@($frame.allocations); $objects=@($function.local_objects); $emissions=@($function.descriptor_emissions)
    Assert-C43 ($requests.Count -gt 0 -and $requests.Count -eq $allocations.Count -and $requests.Count -eq $objects.Count -and $requests.Count -eq $emissions.Count) "Request/allocation/object/emission counts agree for $id"
    $cursor=[long]$frame.frame_base_offset
    for($i=0;$i -lt $requests.Count;$i++) {
        $request=$requests[$i]; $allocation=$allocations[$i]; $object=$objects[$i]; $emission=$emissions[$i]
        $width=if([string]$request.element_type -ceq 'U8'){1}else{4}
        $capacity=[long]$request.capacity_bytes
        Assert-C43 ($capacity -ge 1 -and $capacity -le 4096 -and ($capacity%$width)-eq 0) "Closed element/capacity contract $($request.name)"
        Assert-C43 ([int]$request.element_width_bytes -eq $width -and [int]$request.element_count -eq ($capacity/$width)) "Request element count recomputed independently for $($request.name)"
        $payloadMinimum=$cursor+16
        $remainder=$payloadMinimum%$width
        $payload=$payloadMinimum
        if($remainder -ne 0) { $payload += ($width-$remainder) }
        $leading=$payload-16
        $trailing=$payload+$capacity
        $storageEnd=$trailing+16
        $next=Align16 $storageEnd
        Assert-C43 ([int]$allocation.descriptor_offset -eq [int]$request.descriptor_offset -and [int]$request.descriptor_offset -ge 0x80 -and ([int]$request.descriptor_offset%16)-eq 0) "Descriptor slot is aligned and independently linked for $($request.name)"
        Assert-C43 ([int]$allocation.leading_guard_offset -eq $leading -and [int]$allocation.payload_offset -eq $payload -and [int]$allocation.trailing_guard_offset -eq $trailing -and [int]$allocation.storage_end_offset -eq $storageEnd -and [int]$allocation.next_allocation_offset -eq $next) "C4.1 guarded payload layout independently recomputed for $($request.name)"
        Assert-C43 ([string]$object.source_name -ceq [string]$request.name -and [int]$object.source_symbol_id -eq [int]$request.symbol_id -and [string]$object.owner_function_id -ceq $id -and [string]$object.owner_function_id -ceq [string]$request.owner_function_id -and [int]$object.owner_scope_id -eq [int]$request.owner_scope_id) "C4.2 object identity and source owner binding for $($request.name)"
        Assert-C43 ([string]$object.canonical_type -ceq "NativeBuffer<$($request.element_type)>" -and [int]$object.capacity_bytes -eq $capacity -and [string]$object.access -ceq [string]$request.access -and [bool]$object.local_only -and -not [bool]$object.pass_by_value) "C4.2 closed type/access/ABI identity for $($request.name)"
        Assert-C43 ([int]$object.descriptor_offset -eq [int]$request.descriptor_offset -and [int]$object.descriptor_pointer_offset -eq [int]$request.descriptor_offset -and [int]$object.descriptor_capacity_offset -eq ([int]$request.descriptor_offset+8) -and [int]$object.payload_offset -eq $payload) "Object descriptor and payload offsets agree with independent planner replay for $($request.name)"
        Assert-C43 ([int]$emission.payload_offset -eq $payload -and [int]$emission.descriptor_pointer_offset -eq [int]$request.descriptor_offset -and [int]$emission.descriptor_capacity_offset -eq ([int]$request.descriptor_offset+8) -and [int]$emission.capacity_bytes -eq $capacity) "Emission record uses verified object offsets for $($request.name)"
        $cursor=$next
        $allObjects.Add($object); $allEmissions.Add($emission)
    }
    Assert-C43 ($cursor -eq [long]$frame.frame_end_offset) "Independent frame-end calculation matches C4.1 planner for $id"
    Assert-C43 ([int]$function.buffer_storage_bytes -eq ($cursor-[long]$frame.frame_base_offset)) "Exact frame extension byte count for $id"
    $owner=$ledgerFunctions[0]
    $pushCount=@($owner.extra_nonvolatile_push_order).Count
    $expectedSub=[long](Align16 ([long]$function.required_local_bytes + 8*$pushCount) - 8*$pushCount)
    Assert-C43 ([int]$function.sub_allocation_bytes -eq $expectedSub -and [int]$owner.sub_allocation_bytes -eq $expectedSub) "Windows x64 stack allocation independently recomputed for $id"
    $pushBytes=8*(1+$pushCount)
    Assert-C43 ([int]$function.total_stack_delta_bytes -eq ($pushBytes+$expectedSub) -and [int]$owner.total_stack_delta_bytes -eq ($pushBytes+$expectedSub) -and (($pushBytes+$expectedSub)%16)-eq 8) "Win64 stack delta/alignment independently recomputed for $id"
    Assert-C43 ([bool]$function.stack_probe_required -eq ($expectedSub -ge 0x1000)) "Stack-probe decision derives from actual enlarged frame for $id"
    $operations=@($owner.prologue_operations | ForEach-Object { [string]$_.kind })
    Assert-C43 ($operations -contains 'alloc_stack' -and (($expectedSub -lt 0x1000) -or ($operations -contains 'stack_probe'))) "NC.3B prologue records actual stack allocation/probe for $id"
}
Assert-C43 ($allObjects.Count -eq 6 -and $allEmissions.Count -eq 6) 'Every source NativeBuffer has one object and actual descriptor emission'
$image=[IO.File]::ReadAllBytes($exe)
$pe=U32 $image 0x3C
Assert-C43 ((U16 $image ($pe+4)) -eq 0x8664 -and (U16 $image ($pe+24)) -eq 0x020B) 'Final generated image is AMD64 PE32+'
$sectionCount=U16 $image ($pe+6); $optionalSize=U16 $image ($pe+20); $optional=$pe+24; $sectionTable=$optional+$optionalSize
$sections=[Collections.Generic.List[object]]::new()
for($i=0;$i -lt $sectionCount;$i++) {
    $offset=$sectionTable+(40*$i)
    $name=[Text.Encoding]::ASCII.GetString($image,$offset,8).Trim([char[]]@(0))
    $sections.Add([pscustomobject]@{Name=$name;VirtualSize=(U32 $image ($offset+8));Rva=(U32 $image ($offset+12));RawSize=(U32 $image ($offset+16));RawPointer=(U32 $image ($offset+20))})
}
$textSection=@($sections | Where-Object { $_.Name -ceq '.text' })
Assert-C43 ($textSection.Count -eq 1) 'Final image has exactly one .text section'
$textBytes=[byte[]]::new([int]$textSection[0].VirtualSize)
[Array]::Copy($image,[int]$textSection[0].RawPointer,$textBytes,0,$textBytes.Length)
Assert-C43 ((Get-ByteSha256 $textBytes) -ceq [string]$meta.text_sha256) 'Final .text SHA-256 independently recomputed'
foreach($function in @($meta.functions)) {
    foreach($emission in @($function.descriptor_emissions)) {
        $expected=[Collections.Generic.List[byte]]::new()
        $expected.AddRange([byte[]]@(0x48,0x8D,0x85)); $expected.AddRange([BitConverter]::GetBytes((FrameDisp ([int]$emission.payload_offset))))
        $expected.AddRange([byte[]]@(0x48,0x89,0x85)); $expected.AddRange([BitConverter]::GetBytes((FrameDisp ([int]$emission.descriptor_pointer_offset))))
        $expected.AddRange([byte[]]@(0x48,0xB8)); $expected.AddRange([BitConverter]::GetBytes([UInt64]([int]$emission.capacity_bytes)))
        $expected.AddRange([byte[]]@(0x48,0x89,0x85)); $expected.AddRange([BitConverter]::GetBytes((FrameDisp ([int]$emission.descriptor_capacity_offset))))
        Assert-C43 ([int]$emission.code_end_offset-[int]$emission.code_start_offset -eq $expected.Count) "Descriptor sequence has exact instruction length for symbol $($emission.source_symbol_id)"
        Assert-BytesAt -actual $textBytes -offset ([int]$emission.code_start_offset) -expected $expected.ToArray() -label "symbol $($emission.source_symbol_id) descriptor initializers"
        $start=[int]$emission.code_start_offset; $length=[int]$emission.code_end_offset-$start
        $actualRange=[byte[]]::new($length); [Array]::Copy($textBytes,$start,$actualRange,0,$length)
        Assert-C43 ((Get-ByteSha256 $actualRange) -ceq [string]$emission.instruction_bytes_sha256) "Raw descriptor code-range hash matches sidecar for symbol $($emission.source_symbol_id)"
    }
}
$exceptionRva=U32 $image ($optional+112+24)
$exceptionSize=U32 $image ($optional+112+28)
Assert-C43 ($exceptionRva -gt 0 -and $exceptionSize -gt 0 -and ($exceptionSize%12)-eq 0) 'PE exception directory contains aligned RUNTIME_FUNCTION records'
$pdataRaw=RvaToRaw $exceptionRva $sections.ToArray()
foreach($function in @($meta.functions)) {
    $owner=@($ledger.functions | Where-Object { [string]$_.function_id -ceq [string]$function.function_id })[0]
    $begin=[uint32](0x1000+[int]$owner.code_start_offset)
    $end=[uint32](0x1000+[int]$owner.code_end_offset)
    $matches=0; $unwindRva=[uint32]0
    for($offset=0;$offset -lt $exceptionSize;$offset+=12) {
        if((U32 $image ($pdataRaw+$offset)) -eq $begin -and (U32 $image ($pdataRaw+$offset+4)) -eq $end) { $matches++; $unwindRva=U32 $image ($pdataRaw+$offset+8) }
    }
    Assert-C43 ($matches -eq 1 -and $unwindRva -gt 0) "Exactly one .pdata function entry binds the actual frame for $($function.function_id)"
    $unwindRaw=RvaToRaw $unwindRva $sections.ToArray()
    $versionFlags=$image[$unwindRaw]
    $version=$versionFlags -band 0x07
    $prologueSize=[int]$image[$unwindRaw+1]
    $codeSlots=[int]$image[$unwindRaw+2]
    $frameInfo=[int]$image[$unwindRaw+3]
    Assert-C43 ($version -eq 1 -and (($versionFlags -shr 3)-eq 0)) "UNWIND_INFO v1 flags-zero record for $($function.function_id)"
    Assert-C43 ($prologueSize -eq ([int]$owner.prologue_end_offset-[int]$owner.code_start_offset)) "UNWIND_INFO prologue size matches emitted bytes for $($function.function_id)"
    Assert-C43 (($frameInfo -band 0x0F)-eq 5 -and (($frameInfo -shr 4)-eq 15)) "UNWIND_INFO frame register/offset matches RBP frame for $($function.function_id)"
    $index=0; $allocation=$null; $setFrame=$false
    while($index -lt $codeSlots) {
        $codeOffset=$unwindRaw+4+(2*$index)
        $opByte=[int]$image[$codeOffset+1]
        $op=$opByte -band 0x0F
        $info=($opByte -shr 4)
        switch($op) {
            0 { $index+=1 }
            1 {
                if($info -eq 0) { $allocation=[int](U16 $image ($codeOffset+2))*8; $index+=2 }
                elseif($info -eq 1) { $allocation=[int](U32 $image ($codeOffset+2)); $index+=3 }
                else { throw "Invalid UWOP_ALLOC_LARGE opinfo $info" }
            }
            2 { $allocation=($info*8)+8; $index+=1 }
            3 { $setFrame=$true; $index+=1 }
            4 { $index+=2 }
            5 { $index+=3 }
            8 { $index+=2 }
            9 { $index+=3 }
            10 { $index+=1 }
            default { throw "Unknown unwind opcode $op in raw .xdata" }
        }
    }
    Assert-C43 ($setFrame -and $allocation -eq [int]$function.sub_allocation_bytes) "Decoded .xdata allocation and frame-register operations match stack size for $($function.function_id)"
}
$runtime=@(& $exe 2>&1)
$runtimeExit=$LASTEXITCODE
$runtimeText=($runtime | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
Assert-C43 ($runtimeExit -eq 0) "Generated executable exits successfully ($runtimeExit)"
$entryRows=@($ledger.functions | Where-Object { [string]$_.symbol -ceq '__entry' })
$localRows=@($ledger.functions | Where-Object { [string]$_.function_id -ceq 'function:0:build_local_frame' })
Assert-C43 ($entryRows.Count -eq 1 -and $localRows.Count -eq 1) 'Ownership ledger exposes entry and positive Sharnou function ranges'
$entry=$entryRows[0]; $target=[int]$localRows[0].code_start_offset; $calls=[Collections.Generic.List[int]]::new()
$entryStart=[int]$entry.code_start_offset; $entryEnd=[int]$entry.code_end_offset
for($offset=$entryStart;$offset -le ($entryEnd-5);$offset++) {
    if($textBytes[$offset] -eq 0xE8) {
        $relative=[BitConverter]::ToInt32($textBytes,$offset+1)
        if(($offset+5+$relative) -eq $target) { $calls.Add($offset) }
    }
}
Assert-C43 ($calls.Count -eq 1) 'Actual entry-frame CALL rel32 targets the Sharnou-generated buffer-owning function'
Write-Host "C4.3 runtime output (informational): [$runtimeText]"
Assert-C43 ($runtimeExit -eq 0) 'Generated caller and buffer-owning function execute without runtime failure'
$negative=@(
    @{Name='zero-capacity';Source='let bad = NativeBuffer<U8, read_only>(0);';Diagnostic='1..4096'},
    @{Name='negative-capacity';Source='let bad = NativeBuffer<U8, read_only>(-1);';Diagnostic='1..4096'},
    @{Name='over-capacity';Source='let bad = NativeBuffer<U8, read_only>(4097);';Diagnostic='1..4096'},
    @{Name='non-integer-capacity';Source='let bad = NativeBuffer<U8, read_only>("16");';Diagnostic='integer constant'},
    @{Name='nonconstant-capacity';Source=('let count = 16;'+[Environment]::NewLine+'let bad = NativeBuffer<U8, read_only>(count);');Diagnostic='compile-time constant'},
    @{Name='nonconstant-function-result';Source=('fn capacity() { return 16; }'+[Environment]::NewLine+'let bad = NativeBuffer<U8, read_only>(capacity());');Diagnostic='compile-time constant'},
    @{Name='i32-non-divisible';Source='let bad = NativeBuffer<I32, read_write>(6);';Diagnostic='divisible by the 4-byte'},
    @{Name='unregistered-element';Source='let bad = NativeBuffer<F32, read_write>(16);';Diagnostic='U8 and I32'},
    @{Name='unregistered-access-pair';Source='let bad = NativeBuffer<I32, read_only>(16);';Diagnostic='not one of the exact C1-registered variants'},
    @{Name='arithmetic-overflow';Source='let bad = NativeBuffer<U8, read_only>(2147483647 + 1);';Diagnostic='outside the supported signed 32-bit range'},
    @{Name='descriptor-alias';Source=('let first = NativeBuffer<U8, read_only>(16);'+[Environment]::NewLine+'let second = first;');Diagnostic='cannot be copied, aliased'},
    @{Name='descriptor-reassignment';Source=('let first = NativeBuffer<U8, read_only>(16);'+[Environment]::NewLine+'first = NativeBuffer<U8, read_only>(32);');Diagnostic='cannot be reassigned'},
    @{Name='buffer-by-value-parameter';Source='fn take(NativeBuffer<U8> buffer) { return 0; }';Diagnostic='cannot be a Win64 function parameter'},
    @{Name='buffer-return';Source=('fn leak() {'+[Environment]::NewLine+'let local = NativeBuffer<U8, read_only>(16);'+[Environment]::NewLine+'return local;'+[Environment]::NewLine+'}');Diagnostic='cannot be copied, aliased'}
)
foreach($case in $negative) { Compile-Reject -name $case.Name -source $case.Source -diagnostic $case.Diagnostic }
Assert-C43 (@($meta.functions | Where-Object { [bool]$_.stack_probe_required }).Count -eq @($meta.functions).Count) 'Mandatory baseline scratch reservation routes every generated C4.3 frame through stack probing'
$evidence=[ordered]@{
    schema='sharnou.compiler.a4c43-live-frame-test-evidence.v1'
    source_commit=$env:EXPECTED_SOURCE_SHA.ToLowerInvariant()
    host=[ordered]@{os=[Environment]::OSVersion.VersionString;powershell=$PSVersionTable.PSVersion.ToString();is_64_bit_os=[Environment]::Is64BitOperatingSystem}
    result='PASS_LIVE_C4_PLANNER_FRAME_DESCRIPTORS_AND_UNWIND'
    positive_assertions=$script:C43AssertionCount
    negative_cases=@($script:C43RejectedFixtures.ToArray())
    generated_image_sha256=(Get-Sha256 $exe)
    live_frame_sidecar_sha256=(Get-Sha256 $metadataPath)
    ownership_ledger_sha256=(Get-Sha256 $ledgerPath)
    unwind_manifest_sha256=(Get-Sha256 $unwindPath)
    unwind_linkmap_sha256=(Get-Sha256 $linkMapPath)
    runtime_exit_code=$runtimeExit
    runtime_output=$runtimeText
    buffers=@($allObjects.ToArray())
    descriptor_emissions=@($allEmissions.ToArray())
    final_pdata_directory=[ordered]@{rva=$exceptionRva;size=$exceptionSize;runtime_functions=[int]($exceptionSize/12)}
    below_threshold_fixture='NOT_REPRESENTABLE: existing compiler frame sizing reserves 0x1010 bytes before buffer storage'
    guard_initialization='EXCLUDED_FROM_C4.3'
}
$evidencePath=Join-Path $build 'a4c43-live-frame-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
Write-Host "A4-C.4.3 positive assertions: $($script:C43AssertionCount)"
Write-Host "A4-C.4.3 negative cases: $($script:C43RejectedFixtures.Count)"
Write-Host "A4-C.4.3 image SHA-256: $(Get-Sha256 $exe)"
Write-Host "A4-C.4.3 evidence: $evidencePath"
