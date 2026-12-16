[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [Parameter(Mandatory=$true)][string]$SidecarPath,
    [Parameter(Mandatory=$true)][string]$LedgerPath,
    [Parameter(Mandatory=$true)][string]$UnwindManifestPath,
    [Parameter(Mandatory=$true)][string]$UnwindBinaryPath,
    [Parameter(Mandatory=$true)][string]$LinkMapPath,
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter(Mandatory=$true)][string]$RepositoryRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Stop-C43([string]$Message) { throw "A4-C.4.3 independent verifier: $Message" }
function Hash-Bytes([byte[]]$Bytes) {
    $h=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($h.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $h.Dispose() }
}
function Hash-File([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function U16([byte[]]$Bytes,[int]$Offset) {
    if($Offset -lt 0 -or $Offset+2 -gt $Bytes.Length){Stop-C43 "U16 read outside image at $Offset"}
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function U32([byte[]]$Bytes,[int]$Offset) {
    if($Offset -lt 0 -or $Offset+4 -gt $Bytes.Length){Stop-C43 "U32 read outside image at $Offset"}
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Find-Pattern([byte[]]$Haystack,[byte[]]$Needle,[int]$Start,[int]$End) {
    $hits=[System.Collections.Generic.List[int]]::new()
    for($i=$Start;$i -le ($End-$Needle.Length);$i++){
        $match=$true
        for($j=0;$j -lt $Needle.Length;$j++){if($Haystack[$i+$j] -ne $Needle[$j]){$match=$false;break}}
        if($match){$hits.Add($i)}
    }
    return ,$hits.ToArray()
}
function Align-Up64([long]$Value,[int]$Alignment) {
    $r=$Value % $Alignment
    if($r -eq 0){return [long]$Value}
    return [long]($Value+($Alignment-$r))
}
function Rva-ToFileOffset([object[]]$Sections,[UInt64]$Rva,[UInt64]$Length,[int]$ImageLength) {
    foreach($section in $Sections){
        $start=[UInt64]$section.Rva
        $rawEnd=$start+[UInt64]$section.RawSize
        if($Rva -ge $start -and ($Rva+$Length) -le $rawEnd){
            $offset=[UInt64]$section.RawPointer+($Rva-$start)
            if($offset+$Length -gt [UInt64]$ImageLength){Stop-C43 'RVA mapped beyond file bounds'}
            return [int]$offset
        }
    }
    Stop-C43 ("RVA 0x{0:X8} is not backed by section raw bytes" -f $Rva)
}

if($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$'){Stop-C43 'Expected source SHA is malformed'}
$head=$ExpectedHeadSha.ToLowerInvariant()
foreach($path in @($ImagePath,$SidecarPath,$LedgerPath,$UnwindManifestPath,$UnwindBinaryPath,$LinkMapPath)){
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){Stop-C43 "Required output is missing: $path"}
}
$image=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath($ImagePath))
$sidecar=Get-Content -LiteralPath $SidecarPath -Raw -Encoding UTF8|ConvertFrom-Json
$ledger=Get-Content -LiteralPath $LedgerPath -Raw -Encoding UTF8|ConvertFrom-Json
$unwind=Get-Content -LiteralPath $UnwindManifestPath -Raw -Encoding UTF8|ConvertFrom-Json
$link=Get-Content -LiteralPath $LinkMapPath -Raw -Encoding UTF8|ConvertFrom-Json
if([string]$sidecar.schema -cne 'sharnou.compiler.native-buffer-frame-integration.v1' -or [int]$sidecar.contract_version -ne 1){Stop-C43 'Unsupported NativeBuffer sidecar schema/version'}
if([string]$sidecar.source_commit -cne $head -or [string]$ledger.source_commit -cne $head -or [string]$unwind.source_commit -cne $head -or [string]$link.source_commit -cne $head){Stop-C43 'Output metadata does not bind the exact expected source SHA'}
if((Hash-File $ImagePath) -cne [string]$sidecar.output_image_sha256){Stop-C43 'Final PE SHA-256 differs from NativeBuffer sidecar'}
if((Hash-File $LedgerPath) -cne [string]$sidecar.ownership_ledger_sha256){Stop-C43 'Ownership ledger SHA-256 differs from NativeBuffer sidecar'}
if((Hash-File $UnwindManifestPath) -cne [string]$sidecar.unwind_manifest_sha256){Stop-C43 'UNWIND_INFO manifest SHA-256 differs from NativeBuffer sidecar'}
if((Hash-File $UnwindBinaryPath) -cne [string]$sidecar.unwind_binary_sha256){Stop-C43 'Raw UNWIND_INFO binary SHA-256 differs from NativeBuffer sidecar'}
if((Hash-File $LedgerPath) -cne [string]$unwind.source_ledger_sha256){Stop-C43 'UNWIND_INFO manifest does not bind the exact ownership ledger'}
if((Hash-File $UnwindBinaryPath) -cne [string]$unwind.binary_sha256){Stop-C43 'Raw UNWIND_INFO binary hash differs from encoder manifest'}
if((Hash-File $LinkMapPath) -cne [string]$sidecar.unwind_linkmap_sha256){Stop-C43 'Final unwind link-map SHA-256 differs from NativeBuffer sidecar'}
if((Hash-File $ImagePath) -cne [string]$link.pe_sha256){Stop-C43 'Final PE SHA-256 differs from the unwind link map'}
$sourceHashMap=@{}
foreach($sourceRecord in $sidecar.source_hashes){
    $sourceRelative=[string]$sourceRecord.path;$path=Join-Path $RepositoryRoot $sourceRelative
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){Stop-C43 "Source input no longer exists: $sourceRelative"}
    if((Hash-File $path) -cne [string]$sourceRecord.sha256){Stop-C43 "Source-input SHA-256 mismatch: $sourceRelative"}
    if($sourceHashMap.ContainsKey($sourceRelative)){Stop-C43 "Duplicate source provenance path: $sourceRelative"}
    $sourceHashMap[$sourceRelative]=[string]$sourceRecord.sha256
}
foreach($requiredContract in @('Manifests/NativeScratchContract.v1.json','Manifests/NativeTempContract.v1.json')){
    if(-not $sourceHashMap.ContainsKey($requiredContract)){Stop-C43 "NativeBuffer sidecar omits scratch-planning contract provenance: $requiredContract"}
}
if($image.Length -lt 0x200 -or $image[0] -ne 0x4D -or $image[1] -ne 0x5A){Stop-C43 'Image is not a PE image'}
$pe=[int](U32 $image 0x3C)
if((U32 $image $pe) -ne 0x00004550 -or (U16 $image ($pe+4)) -ne 0x8664){Stop-C43 'PE signature or AMD64 machine mismatch'}
$sectionCount=[int](U16 $image ($pe+6))
$optionalSize=[int](U16 $image ($pe+20))
$optional=$pe+24
if((U16 $image $optional) -ne 0x020B){Stop-C43 'Optional header is not PE32+'}
$sectionTable=$optional+$optionalSize
$sections=[System.Collections.Generic.List[object]]::new()
for($i=0;$i -lt $sectionCount;$i++){
    $o=$sectionTable+40*$i
    $name=[Text.Encoding]::ASCII.GetString($image,$o,8).Trim([char[]]@(0))
    $sections.Add([pscustomobject]@{
        Name=$name;VirtualSize=[UInt32](U32 $image ($o+8));Rva=[UInt32](U32 $image ($o+12))
        RawSize=[UInt32](U32 $image ($o+16));RawPointer=[UInt32](U32 $image ($o+20))
    })
}
foreach($requiredName in @('.text','.pdata','.xdata')){
    if(@($sections|Where-Object{$_.Name -ceq $requiredName}).Count -ne 1){Stop-C43 "Expected exactly one $requiredName section"}
}
$text=@($sections|Where-Object{$_.Name -ceq '.text'})[0]
$pdata=@($sections|Where-Object{$_.Name -ceq '.pdata'})[0]
$xdata=@($sections|Where-Object{$_.Name -ceq '.xdata'})[0]
$textBytes=[byte[]]::new([int]$ledger.text_size_bytes)
if([int]$text.VirtualSize -ne $textBytes.Length){Stop-C43 'PE .text VirtualSize disagrees with ownership ledger'}
[Buffer]::BlockCopy($image,[int]$text.RawPointer,$textBytes,0,$textBytes.Length)
if((Hash-Bytes $textBytes) -cne [string]$ledger.text_sha256 -or [string]$sidecar.text_sha256 -cne [string]$ledger.text_sha256){Stop-C43 'Final .text bytes do not match sidecar and ownership ledger'}

$exceptionRva=[UInt32](U32 $image ($optional+112+(3*8)))
$exceptionSize=[UInt32](U32 $image ($optional+112+(3*8)+4))
if($exceptionRva -ne [UInt32]$link.exception_directory.rva -or $exceptionSize -ne [UInt32]$link.exception_directory.size){Stop-C43 'PE exception directory does not match final unwind link map'}
if($exceptionSize -ne $pdata.VirtualSize -or ($exceptionSize % 12) -ne 0){Stop-C43 'Exception directory size does not match .pdata runtime-function records'}
if([UInt32]$pdata.Rva -ne $exceptionRva -or [UInt32]$xdata.Rva -ne [UInt32]$link.xdata_section.rva -or [UInt32]$pdata.Rva -ne [UInt32]$link.pdata_section.rva){Stop-C43 'Final PE .pdata/.xdata RVAs differ from unwind link map'}
$pdataBytes=[byte[]]::new([int]$pdata.VirtualSize)
$xdataBytes=[byte[]]::new([int]$xdata.VirtualSize)
[Buffer]::BlockCopy($image,[int]$pdata.RawPointer,$pdataBytes,0,$pdataBytes.Length)
[Buffer]::BlockCopy($image,[int]$xdata.RawPointer,$xdataBytes,0,$xdataBytes.Length)
if((Hash-Bytes $pdataBytes) -cne [string]$link.pdata_section.sha256 -or (Hash-Bytes $xdataBytes) -cne [string]$link.xdata_section.sha256){Stop-C43 'Final .pdata/.xdata section hashes differ from link map'}

$functionMap=@{}
foreach($item in $link.functions){$functionMap[[string]$item.function_id]=$item}
$functionById=@{}
foreach($fn in $ledger.functions){$functionById[[string]$fn.function_id]=$fn}
$runtimeFunctionCount=[int]($exceptionSize/12)
if($runtimeFunctionCount -ne @($unwind.records).Count -or $runtimeFunctionCount -ne @($link.functions).Count -or $runtimeFunctionCount -ne @($ledger.functions).Count){Stop-C43 'Ownership ledger, unwind manifest, link map and .pdata function counts differ'}
for($i=0;$i -lt $runtimeFunctionCount;$i++){
    $pdataOffset=[int]$pdata.RawPointer+($i*12)
    $begin=[UInt32](U32 $image $pdataOffset)
    $end=[UInt32](U32 $image ($pdataOffset+4))
    $unwindRva=[UInt32](U32 $image ($pdataOffset+8))
    $candidate=@($unwind.records|Where-Object{[UInt32]([long]$text.Rva+[long]$_.code_start_offset) -eq $begin})
    if($candidate.Count -ne 1){Stop-C43 "Runtime function $i has no unique unwind manifest record"}
    $record=$candidate[0];$id=[string]$record.function_id
    if(-not $functionById.ContainsKey($id) -or -not $functionMap.ContainsKey($id)){Stop-C43 "Function '$id' is absent from ledger or final link map"}
    $fn=$functionById[$id];$mapFn=$functionMap[$id]
    if($begin -ne ([UInt32]([long]$text.Rva+[long]$fn.code_start_offset)) -or $end -ne ([UInt32]([long]$text.Rva+[long]$fn.code_end_offset))){Stop-C43 "Final .pdata function interval differs for $id"}
    if($begin -ne [UInt32]$mapFn.begin_rva -or $end -ne [UInt32]$mapFn.end_rva){Stop-C43 "PE and link-map function interval differs for $id"}
    $expectedUnwindRva=[UInt32]([long]$xdata.Rva+[long]$record.sidecar_offset)
    if($unwindRva -ne $expectedUnwindRva -or $unwindRva -ne [UInt32]$mapFn.unwind_rva){Stop-C43 "UNWIND_INFO RVA mismatch for $id"}
    $unwindBytes=[Convert]::FromHexString([string]$record.unwind_info_hex)
    if((Hash-Bytes $unwindBytes) -cne [string]$record.unwind_info_sha256){Stop-C43 "Unwind record hash mismatch for $id"}
    $unwindOffset=Rva-ToFileOffset -Sections $sections -Rva $unwindRva -Length ([UInt64]$unwindBytes.Length) -ImageLength $image.Length
    for($j=0;$j -lt $unwindBytes.Length;$j++){if($image[$unwindOffset+$j] -ne $unwindBytes[$j]){Stop-C43 "Final .xdata bytes differ from manifest for $id at byte $j"}}
    $allocOp=@($record.operation_records|Where-Object{$_.opcode -in @('UWOP_ALLOC_SMALL','UWOP_ALLOC_LARGE')})
    if($allocOp.Count -ne 1 -or [long]$allocOp[0].stack_offset -ne [long]$fn.sub_allocation_bytes){Stop-C43 "UNWIND_INFO allocation does not encode the actual stack reservation for $id"}
}
$plannerObjectCount=0
foreach($sideFunction in $sidecar.functions){
    $id=[string]$sideFunction.function_id
    if(-not $functionById.ContainsKey($id)){Stop-C43 "NativeBuffer sidecar function '$id' is absent from ownership ledger"}
    $fn=$functionById[$id];$layout=$sideFunction.frame_layout
    if($null -eq $layout -or [string]$layout.schema -cne 'sharnou.native-buffer-frame-layout.v1'){Stop-C43 "Function '$id' has no C4.1 planner layout"}
    $scratchEnd=[long]$sideFunction.scratch_position+[long]$sideFunction.scratch_aligned_demand_bytes
    $expectedBufferBase=[long][Math]::Max([long]0x100,$scratchEnd);$rem=$expectedBufferBase%16
    if($rem -ne 0){$expectedBufferBase+=16-$rem}
    if([string]$layout.function_id -cne $id -or [long]$layout.frame_base_offset -ne $expectedBufferBase){Stop-C43 "Planner base is not derived from the AST-planned scratch end for $id"}
    if([int]$fn.slot_count -ne [int]$sideFunction.slot_count -or [int]$fn.temp_slots -ne [int]$sideFunction.temp_slots -or [int]$fn.temp_high_water_slots -ne [int]$sideFunction.temp_high_water_slots -or [int]$fn.scratch_position -ne [int]$sideFunction.scratch_position -or [int]$fn.scratch_demand_bytes -ne [int]$sideFunction.scratch_demand_bytes -or [int]$fn.scratch_aligned_demand_bytes -ne [int]$sideFunction.scratch_aligned_demand_bytes){Stop-C43 "AST temp/scratch ownership differs for $id"}
    if([string]$sideFunction.scratch_plan.scratch_contract_sha256 -cne [string]$sourceHashMap['Manifests/NativeScratchContract.v1.json'] -or [string]$sideFunction.scratch_plan.temporary_contract_sha256 -cne [string]$sourceHashMap['Manifests/NativeTempContract.v1.json']){Stop-C43 "Scratch planner contract digest mismatch for $id"}
    $base=[long]$layout.frame_base_offset;$cursor=$base
    $requests=@($layout.requested_buffers);$allocations=@($layout.allocations)
    if($requests.Count -ne $allocations.Count -or $requests.Count -ne @($sideFunction.local_objects).Count){Stop-C43 "Planner requests, allocations and objects disagree for $id"}
    $seenIds=[Collections.Generic.HashSet[int]]::new();$seenNames=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);$seenSlots=[Collections.Generic.HashSet[int]]::new()
    foreach($q in $requests){
        $row=@($allocations|Where-Object{[int]$_.symbol_id -eq [int]$q.symbol_id})
        $obj=@($sideFunction.local_objects|Where-Object{[int]$_.source_symbol_id -eq [int]$q.symbol_id})
        if($row.Count -ne 1 -or $obj.Count -ne 1){Stop-C43 "Planner/object binding is not unique for symbol $($q.symbol_id)"}
        $row=$row[0];$obj=$obj[0];$idNum=[int]$q.symbol_id
        if(-not $seenIds.Add($idNum) -or -not $seenNames.Add([string]$q.name) -or -not $seenSlots.Add([int]$q.descriptor_offset)){Stop-C43 "Duplicate symbol/name/descriptor slot in $id"}
        if([string]$q.owner_function_id -cne $id -or [string]$row.owner_function_id -cne $id -or [string]$obj.owner_function_id -cne $id){Stop-C43 "Function ownership mismatch for symbol $idNum"}
        if([int]$q.owner_scope_id -ne [int]$obj.owner_scope_id -or [string]$obj.lifetime -cne 'lexical_scope' -or [string]$obj.owner -cne 'caller_frame' -or [string]$obj.borrow -cne 'synchronous_call' -or [string]$obj.provenance -cne 'compiler_local'){Stop-C43 "Lexical ownership/provenance mismatch for symbol $idNum"}
        if([bool]$obj.pass_by_value -or -not [bool]$obj.local_only -or [bool]$obj.is_os_handle -or [int]$obj.descriptor_size_bytes -ne 16 -or [int]$obj.guard_bytes -ne 16){Stop-C43 "NativeBuffer ABI/policy flags are invalid for symbol $idNum"}
        $width=if([string]$q.element_type -ceq 'U8'){1}elseif([string]$q.element_type -ceq 'I32'){4}else{0}
        if($width -eq 0 -or [int]$q.capacity_bytes -lt 1 -or [int]$q.capacity_bytes -gt 4096 -or ([int]$q.capacity_bytes % $width) -ne 0){Stop-C43 "Element/capacity policy violation for symbol $idNum"}
        $elementCount=[int]([int]$q.capacity_bytes/$width)
        if([int]$q.element_count -ne $elementCount -or [int]$obj.element_count -ne $elementCount){Stop-C43 "Element count was not recomputed from byte capacity for symbol $idNum"}
        $elementAlignment=if($width -eq 1){1}else{4}
        $payload=Align-Up64 ($cursor+16) $elementAlignment
        $leading=$payload-16;$trailing=$payload+[int]$q.capacity_bytes;$storageEnd=$trailing+16;$next=Align-Up64 $storageEnd 16
        $expected=@{
            descriptor_offset=[int]$q.descriptor_offset
            descriptor_pointer_offset=[int]$q.descriptor_offset
            descriptor_capacity_offset=([int]$q.descriptor_offset+8)
            leading_guard_offset=[int]$leading
            payload_offset=[int]$payload
            trailing_guard_offset=[int]$trailing
            storage_end_offset=[int]$storageEnd
            next_allocation_offset=[int]$next
            capacity_bytes=[int]$q.capacity_bytes
        }
        foreach($key in $expected.Keys){
            if([long]$row.$key -ne [long]$expected[$key] -or [long]$obj.$key -ne [long]$expected[$key]){Stop-C43 "Independent layout recomputation mismatch at '$key' for symbol $idNum"}
        }
        if([string]$obj.canonical_type -cne "NativeBuffer<$($q.element_type)>" -or [string]$obj.access -cne [string]$q.access -or [int]$obj.source_symbol_id -ne $idNum -or [string]$obj.source_name -cne [string]$q.name){Stop-C43 "Canonical object binding mismatch for symbol $idNum"}
        $start=[int]$fn.code_start_offset;$end=[int]$fn.code_end_offset
        $payloadDisp=[int]$payload-0xF0;$descDisp=[int]$q.descriptor_offset-0xF0;$capDisp=[int]$q.descriptor_offset+8-0xF0
        $lea=[byte[]]@(0x48,0x8D,0x85)+[BitConverter]::GetBytes([int32]$payloadDisp)
        $storePtr=[byte[]]@(0x48,0x89,0x85)+[BitConverter]::GetBytes([int32]$descDisp)
        $movCapacity=[byte[]]@(0x48,0xB8)+[BitConverter]::GetBytes([UInt64]([int]$q.capacity_bytes))
        $storeCapacity=[byte[]]@(0x48,0x89,0x85)+[BitConverter]::GetBytes([int32]$capDisp)
        $ptrHits=Find-Pattern -Haystack $textBytes -Needle ([byte[]]($lea+$storePtr)) -Start $start -End $end
        $capHits=Find-Pattern -Haystack $textBytes -Needle ([byte[]]($movCapacity+$storeCapacity)) -Start $start -End $end
        if($ptrHits.Count -ne 1 -or $capHits.Count -ne 1){Stop-C43 "Expected exactly one descriptor pointer and capacity store sequence for symbol $idNum"}
        $plannerObjectCount++;$cursor=$next
    }
    if([int]$layout.frame_end_offset -ne [int]$cursor -or [int]$layout.buffer_storage_bytes -ne ([int]$cursor-[int]$base)){Stop-C43 "Independent planner frame-end recomputation mismatch for $id"}
    $required=[Math]::Max([long]$base,[long]$cursor)
    if([long]$sideFunction.required_local_bytes -ne $required -or [long]$fn.required_local_bytes -ne $required){Stop-C43 "RequiredLocalBytes omits payload/guard reservation for $id"}
    $extraPushBytes=[long]$fn.pushed_nonvolatile_bytes-8
    $expectedSub=([long][Math]::Ceiling(($required+$extraPushBytes)/16.0)*16)-$extraPushBytes
    $probeOps=@($fn.prologue_operations|Where-Object{$_.kind -ceq 'stack_probe'})
    if(([long]$fn.sub_allocation_bytes -ge 0x1000 -and $probeOps.Count -ne 1) -or ([long]$fn.sub_allocation_bytes -lt 0x1000 -and $probeOps.Count -ne 0)){Stop-C43 "Stack-probe operation does not match actual frame size for $id"}
    if([long]$sideFunction.sub_allocation_bytes -ne [long]$fn.sub_allocation_bytes -or [long]$fn.sub_allocation_bytes -ne $expectedSub -or [long]$fn.sub_allocation_bytes -lt $required -or [long]$fn.sub_allocation_bytes -gt 0x100000){Stop-C43 "Stack allocation does not include the actual buffer extent for $id"}
    if([long]$sideFunction.total_stack_delta_bytes -ne [long]$fn.total_stack_delta_bytes -or ([long]$fn.total_stack_delta_bytes%16) -ne 8){Stop-C43 "Total Win64 stack delta/alignment mismatch for $id"}
}
Write-Host ("A4-C.4.3 independent verifier: PASS; buffer_objects={0}; runtime_functions={1}; PE_SHA256={2}" -f $plannerObjectCount,$runtimeFunctionCount,(Hash-File $ImagePath))
