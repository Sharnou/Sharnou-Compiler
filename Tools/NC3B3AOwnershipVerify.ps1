[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [Parameter(Mandatory=$true)][string]$LedgerPath,
    [string]$ExpectedHeadSha = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Stop-Verify { param([string]$Message) throw "NC.3B.3A independent verifier: $Message" }
function Get-Sha256Bytes {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-ByteSlice {
    param([byte[]]$Bytes,[int]$Start,[int]$Length)
    if($Start -lt 0 -or $Length -lt 0 -or ($Start+$Length) -gt $Bytes.Length) { Stop-Verify "byte slice outside .text: $Start+$Length / $($Bytes.Length)" }
    $result=[byte[]]::new($Length)
    if($Length -gt 0) { [Buffer]::BlockCopy($Bytes,$Start,$result,0,$Length) }
    return ,$result
}
function Assert-True { param([bool]$Condition,[string]$Message) if(-not $Condition) { Stop-Verify $Message } }
function Assert-Bytes {
    param([byte[]]$Actual,[byte[]]$Expected,[string]$Message)
    if($Actual.Length -ne $Expected.Length) { Stop-Verify "$Message (length $($Actual.Length) != $($Expected.Length))" }
    for($i=0;$i -lt $Expected.Length;$i++) { if($Actual[$i] -ne $Expected[$i]) { Stop-Verify "$Message (byte ${i}: 0x$('{0:X2}' -f $Actual[$i]) != 0x$('{0:X2}' -f $Expected[$i]))" } }
}
function Get-PushBytes {
    param([string]$Register)
    switch($Register) {
        'RBX' { return [pscustomobject]@{ Bytes = [byte[]]@(0x53) } }
        'RSI' { return [pscustomobject]@{ Bytes = [byte[]]@(0x56) } }
        'RDI' { return [pscustomobject]@{ Bytes = [byte[]]@(0x57) } }
        'R12' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x54) } }
        'R13' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x55) } }
        'R14' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x56) } }
        'R15' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x57) } }
        default { Stop-Verify "unsupported pushed nonvolatile register '$Register'" }
    }
}
function Get-PopBytes {
    param([string]$Register)
    switch($Register) {
        'RBX' { return [pscustomobject]@{ Bytes = [byte[]]@(0x5B) } }
        'RSI' { return [pscustomobject]@{ Bytes = [byte[]]@(0x5E) } }
        'RDI' { return [pscustomobject]@{ Bytes = [byte[]]@(0x5F) } }
        'R12' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x5C) } }
        'R13' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x5D) } }
        'R14' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x5E) } }
        'R15' { return [pscustomobject]@{ Bytes = [byte[]]@(0x41,0x5F) } }
        default { Stop-Verify "unsupported popped nonvolatile register '$Register'" }
    }
}
function Test-Epilogue {
    param([byte[]]$Text,[object]$Function,[int]$StartOffset,[int]$EndOffset,[string]$Name)
    $expected=[System.Collections.Generic.List[byte]]::new()
    $expected.AddRange([byte[]]@(0x48,0x8D,0xA5))
    $expected.AddRange([BitConverter]::GetBytes([int]([int]$Function.sub_allocation_bytes - 0xF0)))
    $registers=@($Function.extra_nonvolatile_push_order)
    for($i=$registers.Count-1;$i -ge 0;$i--) { $popBytes = (Get-PopBytes -Register ([string]$registers[$i])).Bytes
        $expected.AddRange($popBytes) }
    $expected.AddRange([byte[]]@(0x5D,0xC3))
    Assert-True ($EndOffset -eq ($StartOffset+$expected.Count)) "$Name epilogue end offset does not match its instruction sequence length"
    $actual=Get-ByteSlice -Bytes $Text -Start $StartOffset -Length $expected.Count
    Assert-Bytes -Actual $actual -Expected $expected.ToArray() -Message "$Name is not the exact legal LEA/reverse-POP/POP-RBP/RET epilogue"
}
function Get-TextFromPe {
    param([byte[]]$Image)
    Assert-True ($Image.Length -ge 0x100) 'image is too small for PE headers'
    Assert-True ($Image[0] -eq 0x4D -and $Image[1] -eq 0x5A) 'missing MZ signature'
    $pe=[BitConverter]::ToInt32($Image,0x3C)
    Assert-True ($pe -ge 0 -and ($pe+24) -le $Image.Length) 'invalid PE header offset'
    Assert-True ($Image[$pe] -eq 0x50 -and $Image[$pe+1] -eq 0x45 -and $Image[$pe+2] -eq 0 -and $Image[$pe+3] -eq 0) 'missing PE signature'
    Assert-True ([BitConverter]::ToUInt16($Image,$pe+4) -eq 0x8664) 'machine is not AMD64'
    Assert-True ([BitConverter]::ToUInt16($Image,$pe+24) -eq 0x020B) 'optional header is not PE32+'
    $count=[BitConverter]::ToUInt16($Image,$pe+6)
    $optionalSize=[BitConverter]::ToUInt16($Image,$pe+20)
    $table=$pe+24+$optionalSize
    $text=$null
    for($i=0;$i -lt $count;$i++) {
        $h=$table+($i*40)
        if(($h+40) -gt $Image.Length) { Stop-Verify 'section table exceeds file length' }
        $name=[Text.Encoding]::ASCII.GetString($Image,$h,8).Trim([char[]]@(0))
        if($name -eq '.text') {
            $text=[pscustomobject]@{
                VirtualSize=[int][BitConverter]::ToUInt32($Image,$h+8)
                RVA=[int][BitConverter]::ToUInt32($Image,$h+12)
                RawSize=[int][BitConverter]::ToUInt32($Image,$h+16)
                RawPointer=[int][BitConverter]::ToUInt32($Image,$h+20)
            }
            break
        }
    }
    Assert-True ($null -ne $text) 'PE has no .text section'
    Assert-True ($text.VirtualSize -gt 0 -and $text.VirtualSize -le $text.RawSize) '.text virtual/raw sizes are inconsistent'
    Assert-True (($text.RawPointer+$text.RawSize) -le $Image.Length) '.text raw bytes exceed image'
    $bytes=Get-ByteSlice -Bytes $Image -Start $text.RawPointer -Length $text.VirtualSize
    return [pscustomobject]@{ Header=$text; Bytes=$bytes }
}

if(-not (Test-Path -LiteralPath $ImagePath -PathType Leaf)) { Stop-Verify "image not found: $ImagePath" }
if(-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) { Stop-Verify "ownership ledger not found: $LedgerPath" }
$image=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath($ImagePath))
$ledger=Get-Content -LiteralPath $LedgerPath -Raw | ConvertFrom-Json
# The default ABI admits only the six-byte MOV EAX,1; RET personality leaf.
# The seven-byte MOV EAX,1; INT3; RET observer is allowed only when the exact,
# compiler-emitted C3.1 test manifest is present and independently bound to this
# ledger's source SHA and the same linked .text bytes.
$selectionObserver=$false
$nativeManifest=$null
$nativeManifestPath=[IO.Path]::GetFullPath($ImagePath+'.native-seh-personality.json')
if(Test-Path -LiteralPath $nativeManifestPath -PathType Leaf){
    $nativeManifestBytes=[IO.File]::ReadAllBytes($nativeManifestPath)
    Assert-True ($nativeManifestBytes.Length -ge 1 -and $nativeManifestBytes.Length -le 65536) 'native personality manifest size is outside the 1..65536-byte bound'
    try{$nativeManifest=[Text.Encoding]::UTF8.GetString($nativeManifestBytes)|ConvertFrom-Json -ErrorAction Stop}
    catch{Stop-Verify ('native personality manifest JSON is invalid: '+$_.Exception.Message)}
    Assert-True ([int]$nativeManifest.schema_version -eq 1 -and [string]$nativeManifest.profile_id -ceq 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1') 'native personality manifest profile is unsupported'
    Assert-True ([string]$nativeManifest.source_commit -ceq [string]$ledger.source_commit) 'native personality manifest source commit differs from ownership ledger'
    $selectionObserver=[bool]$nativeManifest.catch_scope_selection_test_enabled
    foreach($flag in @('dispatcher_invocation_enabled','native_dispatch_enabled','filters_enabled','catch_transfer_enabled','cleanup_execution_enabled','cpuid_executed','xgetbv_executed')){
        Assert-True (-not [bool]$nativeManifest.$flag) "native personality manifest prematurely enables $flag"
    }
    if($selectionObserver){
        Assert-True ([string]$nativeManifest.direct_callback_test_profile -ceq 'ENABLED_BY_TEST_ONLY') 'C3.1 observer leaf is not in the explicit test-only profile'
        Assert-True ([string]$ledger.image_kind -ceq 'DynamicLibrary' -and [string]$nativeManifest.image_kind -ceq 'DynamicLibrary') 'C3.1 observer personality is restricted to DynamicLibrary'
        Assert-True ([int]$nativeManifest.text_size_bytes -eq [int]$ledger.text_size_bytes -and
            [string]$nativeManifest.text_sha256 -ceq [string]$ledger.text_sha256) 'C3.1 observer manifest does not bind the exact ownership-ledger .text identity'
    }
}
Assert-True ([int]$ledger.schema_version -eq 1) 'unsupported ownership ledger schema version'
Assert-True (@('Executable','DynamicLibrary') -contains [string]$ledger.image_kind) 'invalid image kind'
Assert-True ([string]$ledger.source_commit -match '^[a-f0-9]{40}$') 'source_commit is not a full lowercase SHA-1'
if(-not [string]::IsNullOrEmpty($ExpectedHeadSha)) {
    Assert-True ([string]$ledger.source_commit -ceq $ExpectedHeadSha.ToLowerInvariant()) 'ledger source_commit differs from exact qualified head'
}
foreach($flag in @('ranges_sorted_nonoverlapping','all_error_edges_function_local','all_prologues_legal','all_epilogues_legal')) {
    Assert-True ([bool]$ledger.$flag) "ledger does not assert $flag"
}
$peText=Get-TextFromPe -Image $image
$text=[byte[]]$peText.Bytes
if($null -ne $nativeManifest){
    Assert-True ([UInt32]$nativeManifest.text_rva -eq [UInt32]$peText.Header.VirtualAddress) 'native personality manifest .text RVA differs from the actual PE section'
    Assert-True ([int]$nativeManifest.text_size_bytes -eq $text.Length -and [string]$nativeManifest.text_sha256 -ceq (Get-Sha256Bytes -Bytes $text)) 'native personality manifest .text bytes differ from the actual PE section'
}
Assert-True ([int]$ledger.text_size_bytes -eq $text.Length) '.text size does not match ledger'
Assert-True ([string]$ledger.text_sha256 -ceq (Get-Sha256Bytes -Bytes $text)) '.text SHA-256 does not match the linked image'
$functions=@($ledger.functions)
Assert-True ($functions.Count -ge 1) 'ownership ledger has no unwindable function records'
$byId=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$failureLabels=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$combined=[Collections.Generic.List[object]]::new()
foreach($fn in $functions) {
    $id=[string]$fn.function_id
    Assert-True (-not [string]::IsNullOrWhiteSpace($id)) 'function_id is empty'
    Assert-True (-not $byId.ContainsKey($id)) "duplicate function_id '$id'"
    $byId.Add($id,$fn)
    Assert-True ([string]$fn.failure_label -match '^(__entry_runtime_fail|__runtime_fail_fn_[0-9]+)$') "function $id has invalid/absent private failure label"
    Assert-True ($failureLabels.Add([string]$fn.failure_label)) "duplicate failure label '$($fn.failure_label)'"
    $start=[int]$fn.code_start_offset; $proEnd=[int]$fn.prologue_end_offset
    $normalStart=[int]$fn.normal_epilogue_start_offset; $normalEnd=[int]$fn.normal_epilogue_end_offset
    $failLabel=[int]$fn.failure_label_offset; $failureStart=[int]$fn.failure_epilogue_start_offset
    $failureEnd=[int]$fn.failure_epilogue_end_offset; $end=[int]$fn.code_end_offset
    Assert-True ($start -ge 0 -and $start -lt $proEnd) "invalid function start/prologue range for $id"
    Assert-True (($proEnd-$start) -le 255) "prologue exceeds UNWIND_INFO SizeOfProlog for $id"
    Assert-True ($proEnd -le $normalStart -and $normalStart -lt $normalEnd) "normal epilogue boundaries are invalid for $id"
    Assert-True ($normalEnd -le $failLabel -and $failLabel -lt $failureStart) "failure block is missing or reversed for $id"
    Assert-True ($failureStart -lt $failureEnd -and $failureEnd -eq $end -and $end -le $text.Length) "failure epilogue/code-end boundaries are invalid for $id"
    $combined.Add([pscustomobject]@{Start=$start;End=$end;Id=$id})
    Assert-True ([int]$fn.frame_register -eq 5 -and [int]$fn.frame_offset -eq 15 -and [int]$fn.frame_pointer_offset_bytes -eq 0xF0) "frame-register contract mismatch for $id"
    $extra=@($fn.extra_nonvolatile_push_order)
    Assert-True ($extra.Count -le 7) "too many saved nonvolatile GPRs for $id"
    $expectedPush=8*(1+$extra.Count)
    Assert-True ([int]$fn.pushed_nonvolatile_bytes -eq $expectedPush) "pushed nonvolatile byte count mismatch for $id"
    $required=[int]$fn.required_local_bytes
    $n=$extra.Count
    $expectedSub=([int]([Math]::Ceiling(($required+(8*$n))/16.0)*16))-(8*$n)
    Assert-True ([int]$fn.sub_allocation_bytes -eq $expectedSub) "sub-allocation formula mismatch for $id"
    Assert-True ([int]$fn.sub_allocation_bytes -gt 0xF0 -and ([int]$fn.sub_allocation_bytes%8) -eq 0) "sub-allocation cannot contain frame anchor for $id"
    Assert-True ([int]$fn.total_stack_delta_bytes -eq ($expectedPush+$expectedSub)) "total stack delta mismatch for $id"
    Assert-True (([int]$fn.total_stack_delta_bytes%16) -eq 8) "entry/body stack alignment invariant mismatch for $id"
    $prologue=Get-ByteSlice -Bytes $text -Start $start -Length ($proEnd-$start)
    Assert-True ([string]$fn.prologue_sha256 -ceq (Get-Sha256Bytes -Bytes $prologue)) "prologue SHA-256 mismatch for $id"
    $ownedRange=Get-ByteSlice -Bytes $text -Start $start -Length ($end-$start)
    Assert-True ([string]$fn.range_sha256 -ceq (Get-Sha256Bytes -Bytes $ownedRange)) "function range SHA-256 mismatch for $id"
    for($scan=0;$scan -lt ($prologue.Length-1);$scan++) {
        Assert-True (-not ($prologue[$scan] -eq 0xFF -and $prologue[$scan+1] -eq 0x15)) "IAT CALL instruction appears inside formal prologue for $id"
    }
    Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length 1) -Expected ([byte[]]@(0x55)) -Message "mandatory PUSH RBP missing for $id"
    $pushCursor=$start+1
    foreach($register in $extra) {
        $push=(Get-PushBytes -Register ([string]$register)).Bytes
        Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $pushCursor -Length $push.Length) -Expected $push -Message "prologue PUSH $register missing or misordered for $id"
        $pushCursor += $push.Length
    }
    $ops=@($fn.prologue_operations)
    $pushOps=@($ops | Where-Object { $_.kind -eq 'push_nonvol' })
    Assert-True ($ops.Count -ge (3+$extra.Count)) "prologue operation ledger is incomplete for $id"
    Assert-True ($pushOps.Count -eq (1+$extra.Count)) "push_nonvol operation count mismatch for $id"
    $expectedPushRegisters=@('RBP')+$extra
    $expectedPushOffset=0
    for($pushIndex=0;$pushIndex -lt $expectedPushRegisters.Count;$pushIndex++) {
        $register=[string]$expectedPushRegisters[$pushIndex]
        if($register -eq 'RBP') { $pushBytes=[byte[]]@(0x55) } else { $pushBytes=(Get-PushBytes -Register $register).Bytes }
        Assert-True ([string]$pushOps[$pushIndex].register -ceq $register) "push_nonvol ledger order mismatch for $id"
        Assert-True ([int]$pushOps[$pushIndex].instruction_start -eq $expectedPushOffset) "push_nonvol ledger start mismatch for $id"
        Assert-True ([int]$pushOps[$pushIndex].instruction_end -eq ($expectedPushOffset+$pushBytes.Length)) "push_nonvol ledger extent mismatch for $id"
        $expectedPushOffset += $pushBytes.Length
    }
    $sortedOperationStarts=@($ops | ForEach-Object { [int]$_.instruction_start } | Sort-Object)
    for($opIndex=0;$opIndex -lt $ops.Count;$opIndex++) {
        Assert-True ([int]$ops[$opIndex].instruction_start -eq [int]$sortedOperationStarts[$opIndex]) "prologue operation ledger is not in emission order for $id"
    }
    $allocationOps=@($ops | Where-Object { $_.kind -eq 'alloc_stack' })
    $frameOps=@($ops | Where-Object { $_.kind -eq 'set_frame_pointer' })
    Assert-True ($allocationOps.Count -eq 1) "expected exactly one alloc_stack operation for $id"
    Assert-True ([int]$allocationOps[0].immediate -eq [int]$fn.sub_allocation_bytes) "alloc_stack immediate mismatch for $id"
    Assert-True ($frameOps.Count -eq 1) "expected exactly one frame-pointer operation for $id"
    Assert-True ([int]$frameOps[0].immediate -eq 0xF0 -and [string]$frameOps[0].register -ceq 'RBP') "frame-pointer operation metadata mismatch for $id"
    foreach($op in $ops) {
        Assert-True (@('push_nonvol','stack_probe','alloc_stack','set_frame_pointer','parameter_home') -contains [string]$op.kind) "unknown prologue operation kind '$($op.kind)' for $id"
        Assert-True ([int]$op.instruction_start -ge 0 -and [int]$op.instruction_end -le ($proEnd-$start)) "prologue operation escapes formal prologue for $id"
        $opStart=$start+[int]$op.instruction_start
        $opEnd=$start+[int]$op.instruction_end
        Assert-True ($op.instruction_end -gt $op.instruction_start -and [int]$op.code_offset -eq [int]$op.instruction_end) "invalid instruction-end offset for $($op.operation_id)"
        $opBytes=Get-ByteSlice -Bytes $text -Start $opStart -Length ($opEnd-$opStart)
        Assert-True ([string]$op.instruction_sha256 -ceq (Get-Sha256Bytes -Bytes $opBytes)) "prologue operation hash mismatch for $($op.operation_id)"
    }
    $frameOp=$frameOps[0]
    $frameStart=$start+[int]$frameOp.instruction_start
    Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $frameStart -Length 8) -Expected ([byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0x00,0x00,0x00)) -Message "LEA RBP,[RSP+0xF0] not emitted for $id"
    $allocOp=$allocationOps[0]
    $allocStart=$start+[int]$allocOp.instruction_start
    Assert-True ($allocStart -ge $pushCursor) "stack allocation precedes required nonvolatile pushes for $id"
    $probeOps=@($ops | Where-Object { $_.kind -eq 'stack_probe' })
    Assert-True ($probeOps.Count -le 1) "more than one stack-probe operation recorded for $id"
    if($probeOps.Count -eq 1) {
        $probeStart=$start+[int]$probeOps[0].instruction_start
        $probeEnd=$start+[int]$probeOps[0].instruction_end
        Assert-True ($probeStart -eq $pushCursor -and $probeEnd -eq $allocStart) "stack-probe operation does not exactly bridge pushes and allocation for $id"
    } else {
        Assert-True ($allocStart -eq $pushCursor) "unrecorded code exists between nonvolatile pushes and stack allocation for $id"
    }
    $frameOp=$frameOps[0]
    $frameStart=$start+[int]$frameOp.instruction_start
    Assert-True ($frameStart -eq ($allocStart+7)) "frame pointer is not established immediately after SUB RSP for $id"
    $homeOps=@($ops | Where-Object { $_.kind -eq 'parameter_home' })
    Assert-True ($homeOps.Count -le 1) "multiple parameter-home operation groups recorded for $id"
    if($homeOps.Count -eq 1) {
        Assert-True ([int]$homeOps[0].instruction_start -eq ($frameStart+8-$start)) "parameter homes do not follow frame-pointer establishment for $id"
        Assert-True ($proEnd -eq ($start+[int]$homeOps[0].instruction_end)) "prologue end does not follow final parameter home for $id"
    } else {
        Assert-True ($proEnd -eq ($frameStart+8)) "prologue end does not immediately follow frame-pointer establishment for $id"
    }
    Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $allocStart -Length 7) -Expected ([byte[]]@(0x48,0x81,0xEC)+[BitConverter]::GetBytes([int]$fn.sub_allocation_bytes)) -Message "SUB RSP allocation bytes mismatch for $id"
    Test-Epilogue -Text $text -Function $fn -StartOffset $normalStart -EndOffset $normalEnd -Name "$id normal"
    Test-Epilogue -Text $text -Function $fn -StartOffset $failureStart -EndOffset $failureEnd -Name "$id failure"
    Assert-True ([int]$fn.failure_label_offset -ge [int]$fn.normal_epilogue_end_offset) "failure label overlaps normal epilogue for $id"
    if([string]$fn.kind -eq 'executable_entry') {
        Assert-True ([int]$fn.entry_initialization_start_offset -ge $proEnd) 'executable startup API initialization remains inside the formal prologue'
        Assert-True ([int]$fn.entry_initialization_end_offset -gt [int]$fn.entry_initialization_start_offset) 'executable startup initialization range is empty'
    }
}
$combined=@($combined.ToArray())+@($ledger.leaf_ranges | ForEach-Object { [pscustomobject]@{Start=[int]$_.code_start_offset;End=[int]$_.code_end_offset;Id=[string]$_.symbol} })
$combined=@($combined | Sort-Object Start)
for($i=0;$i -lt $combined.Count;$i++) {
    Assert-True ($combined[$i].Start -ge 0 -and $combined[$i].End -gt $combined[$i].Start -and $combined[$i].End -le $text.Length) "invalid code range for $($combined[$i].Id)"
    if($i -gt 0) { Assert-True ($combined[$i-1].End -le $combined[$i].Start) "code ranges overlap: $($combined[$i-1].Id) and $($combined[$i].Id)" }
}
foreach($leaf in @($ledger.leaf_ranges)) {
    $start=[int]$leaf.code_start_offset; $len=[int]$leaf.code_end_offset-$start
    switch([string]$leaf.symbol) {
        '__dllmain' { Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)) -Message 'DllMain leaf is not the exact TRUE-return stub' }
        '__sharnou_worker' { Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0x31,0xC0,0xC3)) -Message 'worker callback is not the exact zero-return leaf' }
        'SharnouSehPersonality' {
            if($selectionObserver){
                Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xCC,0xC3)) -Message 'C3.1 test personality must be the exact compiler-emitted MOV EAX,1; INT3; RET observation leaf'
            }else{
                Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)) -Message 'SEH personality must be the exact ContinueSearch leaf stub'
            }
        }
        'SharnouSehAbiProbe' { Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0x89,0xC8,0x31,0xD0,0x44,0x31,0xC0,0x44,0x31,0xC8,0xC3)) -Message 'SEH ABI probe must use RCX/RDX/R8/R9 low-DWORD slots and return EAX' }
        'SharnouSehStackProbe' { Assert-Bytes -Actual (Get-ByteSlice -Bytes $text -Start $start -Length $len) -Expected ([byte[]]@(0x48,0x89,0xE0,0x83,0xE0,0x0F,0x83,0xF8,0x08,0x0F,0x94,0xC0,0x0F,0xB6,0xC0,0x49,0xBA,0x88,0x77,0x66,0x55,0x44,0x33,0x22,0x11,0x4C,0x89,0x54,0x24,0x08,0x49,0xBA,0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0x4C,0x89,0x54,0x24,0x10,0x49,0xBA,0x11,0x00,0xFF,0xEE,0xDD,0xCC,0xBB,0xAA,0x4C,0x89,0x54,0x24,0x18,0x49,0xBA,0x88,0x99,0xAA,0xBB,0xCC,0xDD,0xEE,0xFF,0x4C,0x89,0x54,0x24,0x20,0x4C,0x8B,0x5C,0x24,0x08,0x4C,0x33,0x5C,0x24,0x10,0x4C,0x33,0x5C,0x24,0x18,0x4C,0x33,0x5C,0x24,0x20,0x49,0xBA,0x00,0xCC,0x00,0x44,0x00,0x44,0x00,0xCC,0x4D,0x39,0xD3,0x0F,0x94,0xC1,0x0F,0xB6,0xC9,0x23,0xC1,0xC3)) -Message 'SEH stack probe must validate 16-byte caller alignment and write/read all 32 bytes of caller shadow space' }        default { Stop-Verify "unrecognized leaf range '$($leaf.symbol)'" }
    }
}
foreach($edge in @($ledger.branch_edges)) {
    $source=[int]$edge.source_offset; $target=[int]$edge.target_offset
    $sourceId=[string]$edge.source_function_id; $targetId=[string]$edge.target_function_id
    Assert-True ($byId.ContainsKey($sourceId)) "branch source '$sourceId' is unowned"
    $owner=$byId[$sourceId]
    Assert-True ($source -ge [int]$owner.code_start_offset -and $source -lt [int]$owner.code_end_offset) "branch source offset is outside $sourceId"
    if([string]$edge.edge_kind -ne 'call' -and [string]$edge.target_label -ceq [string]$owner.failure_label) {
        Assert-True ($target -eq [int]$owner.failure_label_offset) "private failure-label destination offset mismatch for $sourceId"
    }
    if([string]$edge.edge_kind -eq 'call') {
        Assert-True ($byId.ContainsKey($targetId)) "call target '$targetId' is not a compiler function"
        $targetFn=$byId[$targetId]
        Assert-True ($target -eq [int]$targetFn.code_start_offset) "call target does not identify $targetId entry"
        $bytes=Get-ByteSlice -Bytes $text -Start $source -Length 5
        Assert-True ($bytes[0] -eq 0xE8) "call edge at .text+$source is not CALL rel32"
        $actualTarget=$source+5+[BitConverter]::ToInt32($bytes,1)
        Assert-True ($actualTarget -eq $target) "CALL rel32 displacement does not reach $targetId"
    } else {
        Assert-True ($sourceId -ceq $targetId) "cross-function branch edge from $sourceId to $targetId"
        Assert-True ($target -ge [int]$owner.code_start_offset -and $target -lt [int]$owner.code_end_offset) "branch target is outside owner range $sourceId"
        if([string]$edge.edge_kind -eq 'conditional') {
            $bytes=Get-ByteSlice -Bytes $text -Start $source -Length 6
            Assert-True ($bytes[0] -eq 0x0F -and (($bytes[1] -band 0xF0) -eq 0x80)) "conditional edge at .text+$source is not Jcc rel32"
            $actualTarget=$source+6+[BitConverter]::ToInt32($bytes,2)
        } elseif([string]$edge.edge_kind -eq 'unconditional') {
            $bytes=Get-ByteSlice -Bytes $text -Start $source -Length 5
            Assert-True ($bytes[0] -eq 0xE9) "unconditional edge at .text+$source is not JMP rel32"
            $actualTarget=$source+5+[BitConverter]::ToInt32($bytes,1)
        } else { Stop-Verify "unknown branch edge kind '$($edge.edge_kind)'" }
        Assert-True ($actualTarget -eq $target) "branch displacement at .text+$source does not reach target offset $target"
    }
}
Write-Host ("NC.3B.3A independent verifier: PASS; functions={0}; leaves={1}; branches/calls={2}; text_sha256={3}" -f $functions.Count,@($ledger.leaf_ranges).Count,@($ledger.branch_edges).Count,$ledger.text_sha256)
