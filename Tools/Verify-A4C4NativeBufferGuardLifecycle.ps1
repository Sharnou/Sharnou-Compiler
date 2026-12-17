[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [Parameter(Mandatory=$true)][string]$GuardSidecarPath,
    [Parameter(Mandatory=$true)][string]$BufferSidecarPath,
    [Parameter(Mandatory=$true)][string]$LedgerPath,
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter(Mandatory=$true)][string]$RepositoryRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Stop-Guard([string]$Message) { throw "A4-C.4.4 independent guard verifier: $Message" }
function Hash-File([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function U16([byte[]]$B,[int]$O) { if($O -lt 0 -or $O+2 -gt $B.Length){Stop-Guard "U16 out of range at $O"}; return [BitConverter]::ToUInt16($B,$O) }
function U32([byte[]]$B,[int]$O) { if($O -lt 0 -or $O+4 -gt $B.Length){Stop-Guard "U32 out of range at $O"}; return [BitConverter]::ToUInt32($B,$O) }
function Read-I32([byte[]]$B,[int]$O) { if($O -lt 0 -or $O+4 -gt $B.Length){Stop-Guard "I32 out of range at $O"}; return [BitConverter]::ToInt32($B,$O) }
function U64([byte[]]$B,[int]$O) { if($O -lt 0 -or $O+8 -gt $B.Length){Stop-Guard "U64 out of range at $O"}; return [BitConverter]::ToUInt64($B,$O) }
function Rva-ToOffset([object[]]$Sections,[long]$Rva,[int]$Length,[int]$ImageLength) {
    foreach($section in $Sections){
        $start=[long]$section.Rva
        $end=$start+[long]$section.RawSize
        if($Rva -ge $start -and ($Rva+$Length) -le $end){
            $offset=[long]$section.RawPointer+($Rva-$start)
            if($offset+$Length -gt $ImageLength){Stop-Guard 'RVA maps outside final PE file'}
            return [int]$offset
        }
    }
    Stop-Guard ("RVA 0x{0:X8} is not backed by PE raw section bytes" -f $Rva)
}
function Read-AsciiZ([byte[]]$B,[int]$Offset,[int]$Limit=512) {
    if($Offset -lt 0 -or $Offset -ge $B.Length){Stop-Guard "ASCII string outside PE at $Offset"}
    $end=$Offset
    while($end -lt $B.Length -and $end-$Offset -lt $Limit -and $B[$end] -ne 0){$end++}
    if($end -ge $B.Length -or $end-$Offset -ge $Limit){Stop-Guard "Unterminated/overlong PE string at $Offset"}
    return [Text.Encoding]::ASCII.GetString($B,$Offset,$end-$Offset)
}
function Find-Sequence([byte[]]$B,[byte[]]$Pattern,[int]$Start,[int]$End) {
    $hits=[Collections.Generic.List[int]]::new()
    for($p=$Start;$p -le ($End-$Pattern.Length);$p++){
        $equal=$true
        for($i=0;$i -lt $Pattern.Length;$i++){if($B[$p+$i] -ne $Pattern[$i]){$equal=$false;break}}
        if($equal){$hits.Add($p)}
    }
    return ,$hits.ToArray()
}
function Assert-Byte([byte[]]$B,[int]$O,[byte]$Expected,[string]$Context) {
    if($O -lt 0 -or $O -ge $B.Length -or $B[$O] -ne $Expected){Stop-Guard "$Context byte mismatch at $O"}
}
function Assert-Bytes([byte[]]$Actual,[byte[]]$Expected,[string]$Context) {
    if($Actual.Length -ne $Expected.Length){Stop-Guard "$Context length mismatch"}
    for($i=0;$i -lt $Expected.Length;$i++){if($Actual[$i] -ne $Expected[$i]){Stop-Guard "$Context byte mismatch at index $i"}}
}
function New-StoreImm64Sequence([long]$FrameOffset,[UInt64]$Value) {
    $disp=[int32]($FrameOffset-0xF0)
    $a=[byte[]]@(0x48,0xB8)
    $imm=[BitConverter]::GetBytes([UInt64]$Value)
    $b=[byte[]]@(0x48,0x89,0x85)
    $d=[BitConverter]::GetBytes($disp)
    return ,([byte[]]($a+$imm+$b+$d))
}
function New-PayloadZeroInitializationSequence([int]$FrameOffset,[int]$CapacityBytes) {
    if($CapacityBytes -lt 1 -or $CapacityBytes -gt 4096){Stop-Guard "Payload zero-initialization capacity is invalid: $CapacityBytes"}
    $bytes=[Collections.Generic.List[byte]]::new()
    $bytes.AddRange([byte[]]@(0x31,0xC0))
    $offset=$FrameOffset;$remaining=$CapacityBytes
    while($remaining -ge 8){
        $bytes.AddRange([byte[]]@(0x48,0x89,0x85))
        $bytes.AddRange([BitConverter]::GetBytes([int32]($offset-0xF0)))
        $offset+=8;$remaining-=8
    }
    if($remaining -ge 4){
        $bytes.AddRange([byte[]]@(0x89,0x85))
        $bytes.AddRange([BitConverter]::GetBytes([int32]($offset-0xF0)))
        $offset+=4;$remaining-=4
    }
    while($remaining -gt 0){
        $bytes.AddRange([byte[]]@(0xC6,0x85))
        $bytes.AddRange([BitConverter]::GetBytes([int32]($offset-0xF0)))
        $bytes.Add([byte]0x00)
        $offset++;$remaining--
    }
    if($offset -ne ($FrameOffset+$CapacityBytes)){Stop-Guard 'Payload zero-initialization verifier did not cover exact capacity'}
    return ,$bytes.ToArray()
}
function Get-PayloadZeroStorePatterns([int]$FrameOffset,[int]$CapacityBytes) {
    $patterns=[Collections.Generic.List[byte[]]]::new()
    $offset=$FrameOffset;$remaining=$CapacityBytes
    while($remaining -ge 8){
        $patterns.Add([byte[]](@(0x48,0x89,0x85)+[BitConverter]::GetBytes([int32]($offset-0xF0))))
        $offset+=8;$remaining-=8
    }
    if($remaining -ge 4){
        $patterns.Add([byte[]](@(0x89,0x85)+[BitConverter]::GetBytes([int32]($offset-0xF0))))
        $offset+=4;$remaining-=4
    }
    while($remaining -gt 0){
        $patterns.Add([byte[]](@(0xC6,0x85)+[BitConverter]::GetBytes([int32]($offset-0xF0))+@(0x00)))
        $offset++;$remaining--
    }
    return ,$patterns.ToArray()
}
function New-StoreZeroDescriptorSequence([int]$PointerOffset,[int]$CapacityOffset) {
    $disp1=[BitConverter]::GetBytes([int32]($PointerOffset-0xF0))
    $disp2=[BitConverter]::GetBytes([int32]($CapacityOffset-0xF0))
    return ,([byte[]](@(0x31,0xC0,0x48,0x89,0x85)+$disp1+@(0x48,0x89,0x85)+$disp2))
}
function Assert-Range([byte[]]$Text,[int]$Start,[int]$End,[string]$Context) {
    if($Start -lt 0 -or $End -le $Start -or $End -gt $Text.Length){Stop-Guard "$Context code range is outside final .text"}
}
function Assert-EventSequence([byte[]]$Text,[object]$Event,[byte[]]$Expected,[string]$Context) {
    $start=[int]$Event.code_start_offset;$end=[int]$Event.code_end_offset
    Assert-Range -Text $Text -Start $start -End $end -Context $Context
    if(($end-$start) -ne $Expected.Length){Stop-Guard "$Context instruction extent is not exact: expected=$($Expected.Length) actual=$($end-$start)"}
    $actual=[byte[]]::new($end-$start)
    [Buffer]::BlockCopy($Text,$start,$actual,0,$actual.Length)
    Assert-Bytes -Actual $actual -Expected $Expected -Context $Context
}
function Assert-GuardVerifyEvent([byte[]]$Text,[object]$Event,[object]$Object,[object]$Profile,[object]$Failure,[string]$FunctionId) {
    $side=[string]$Event.side
    if($side -notin @('leading','trailing')){Stop-Guard "Unknown guard side '$side' in $FunctionId"}
    $base=if($side -ceq 'leading'){[int]$Object.leading_guard_offset}else{[int]$Object.trailing_guard_offset}
    $words=if($side -ceq 'leading'){@($Profile.leading_words)}else{@($Profile.trailing_words)}
    $expectedLabel=if($side -ceq 'leading'){'__nb_guard_leading_fail_'+($FunctionId -replace '[^A-Za-z0-9_]','_')}else{'__nb_guard_trailing_fail_'+($FunctionId -replace '[^A-Za-z0-9_]','_')}
    if([string]$Event.failure_label -cne $expectedLabel -or [string]$Failure.label -cne $expectedLabel){Stop-Guard "Guard verification is routed to the wrong $side failure label for $FunctionId"}
    $start=[int]$Event.code_start_offset;$end=[int]$Event.code_end_offset
    Assert-Range -Text $Text -Start $start -End $end -Context "Guard verify $side/$($Object.source_name)"
    if(($end-$start) -ne 52){Stop-Guard "Guard verify $side must be two fixed 26-byte compare/branch sequences"}
    for($i=0;$i -lt 2;$i++){
        $p=$start+($i*26)
        $disp=[int32]($base+($i*8)-0xF0)
        Assert-Bytes -Actual ([byte[]]$Text[$p..($p+6)]) -Expected ([byte[]]@(0x48,0x8B,0x85)+[BitConverter]::GetBytes($disp)) -Context "Guard $side/$i frame load"
        Assert-Bytes -Actual ([byte[]]$Text[($p+7)..($p+16)]) -Expected ([byte[]]@(0x49,0xBB)+[BitConverter]::GetBytes([Convert]::ToUInt64([string]$words[$i],16))) -Context "Guard $side/$i expected immediate"
        Assert-Bytes -Actual ([byte[]]$Text[($p+17)..($p+19)]) -Expected ([byte[]]@(0x4C,0x39,0xD8)) -Context "Guard $side/$i compare"
        Assert-Bytes -Actual ([byte[]]$Text[($p+20)..($p+21)]) -Expected ([byte[]]@(0x0F,0x85)) -Context "Guard $side/$i conditional failure branch opcode"
        $relative=Read-I32 -B $Text -O ($p+22)
        $target=$p+26+$relative
        if($target -ne [int]$Failure.code_offset){Stop-Guard "Guard $side/$i conditional branch does not target its exact failure stub"}
    }
}
if($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$'){Stop-Guard 'Expected candidate SHA is malformed'}
$head=$ExpectedHeadSha.ToLowerInvariant()
foreach($path in @($ImagePath,$GuardSidecarPath,$BufferSidecarPath,$LedgerPath)){
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){Stop-Guard "Required evidence is missing: $path"}
}
$image=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath($ImagePath))
$guard=Get-Content -LiteralPath $GuardSidecarPath -Raw -Encoding UTF8|ConvertFrom-Json
$buffer=Get-Content -LiteralPath $BufferSidecarPath -Raw -Encoding UTF8|ConvertFrom-Json
$ledger=Get-Content -LiteralPath $LedgerPath -Raw -Encoding UTF8|ConvertFrom-Json
if([string]$guard.schema -cne 'sharnou.compiler.native-buffer-guard-lifecycle.v1' -or [int]$guard.contract_version -ne 1){Stop-Guard 'Guard lifecycle sidecar schema/version mismatch'}
if([string]$guard.source_commit -cne $head -or [string]$buffer.source_commit -cne $head -or [string]$ledger.source_commit -cne $head){Stop-Guard 'Evidence does not bind the exact tested commit'}
if((Hash-File $ImagePath) -cne [string]$guard.output_image_sha256 -or (Hash-File $ImagePath) -cne [string]$buffer.output_image_sha256){Stop-Guard 'Final executable SHA-256 does not match sidecars'}
if((Hash-File $LedgerPath) -cne [string]$guard.ownership_ledger_sha256 -or (Hash-File $LedgerPath) -cne [string]$buffer.ownership_ledger_sha256){Stop-Guard 'Ownership ledger SHA-256 does not match sidecars'}
if((Hash-File $GuardSidecarPath) -cne [string]$buffer.guard_lifecycle_sidecar_sha256){Stop-Guard 'NativeBuffer frame sidecar does not bind exact guard sidecar hash'}

$profile=$guard.profile
if([string]$profile.schema -cne 'sharnou.native-buffer-guard-profile.v1' -or [int]$profile.contract_version -ne 1 -or [int]$profile.guard_bytes -ne 16){Stop-Guard 'Guard profile version/width mismatch'}
$expectedLeading=@([UInt64]::Parse('D15EA5E0BADC0FF1',[System.Globalization.NumberStyles]::HexNumber),[UInt64]::Parse('4C45414447554152',[System.Globalization.NumberStyles]::HexNumber))
$expectedTrailing=@([UInt64]::Parse('A8F0C3D2496E1B75',[System.Globalization.NumberStyles]::HexNumber),[UInt64]::Parse('545241494C475541',[System.Globalization.NumberStyles]::HexNumber))
$profileLeadingHex=@('D15EA5E0BADC0FF1','4C45414447554152')
$profileTrailingHex=@('A8F0C3D2496E1B75','545241494C475541')
for($i=0;$i -lt 2;$i++){
    if([string]$profile.leading_words[$i] -cne $profileLeadingHex[$i] -or [string]$profile.trailing_words[$i] -cne $profileTrailingHex[$i]){Stop-Guard 'Guard constants differ from immutable v1 pattern'}
}
if([int]$profile.leading_failure_exit_code -ne 196 -or [int]$profile.trailing_failure_exit_code -ne 197 -or [string]$profile.failure_api -cne 'KERNEL32!ExitProcess' -or -not [bool]$profile.payload_zero_initialized -or [bool]$profile.payload_user_access_enabled){Stop-Guard 'Guard failure behavior, payload zero-initialization or user-access boundary changed'}
if([bool]$guard.test_hook_enabled -ne [bool]$buffer.guard_test_intrinsics_enabled){Stop-Guard 'Test-hook state disagrees between sidecars'}

$guardSourceMap=@{}
foreach($sourceRecord in $guard.source_hashes){
    $relative=[string]$sourceRecord.path;$path=Join-Path $RepositoryRoot $relative
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){Stop-Guard "Guard source input missing: $relative"}
    if((Hash-File $path) -cne [string]$sourceRecord.sha256){Stop-Guard "Guard source-input hash mismatch: $relative"}
    if($guardSourceMap.ContainsKey($relative)){Stop-Guard "Duplicate guard source provenance path: $relative"}
    $guardSourceMap[$relative]=[string]$sourceRecord.sha256
}
foreach($required in @('Manifests/NativeScratchContract.v1.json','Manifests/NativeTempContract.v1.json')){
    if(-not $guardSourceMap.ContainsKey($required)){Stop-Guard "Guard sidecar omits scratch contract provenance: $required"}
}

if($image.Length -lt 0x200 -or $image[0] -ne 0x4D -or $image[1] -ne 0x5A){Stop-Guard 'Output is not a PE image'}
$pe=[int](U32 $image 0x3C)
if((U32 $image $pe) -ne 0x00004550 -or (U16 $image ($pe+4)) -ne 0x8664){Stop-Guard 'Image must be AMD64'}
$sectionCount=[int](U16 $image ($pe+6));$optional=$pe+24;$optionalSize=[int](U16 $image ($pe+20))
if((U16 $image $optional) -ne 0x020B){Stop-Guard 'Image must be PE32+'}
if((U32 $image ($optional+112)) -ne 0 -or (U32 $image ($optional+116)) -ne 0){Stop-Guard 'Guard test hook image must not contain an export directory'}
$sectionTable=$optional+$optionalSize;$textSection=$null
$sections=[Collections.Generic.List[object]]::new()
for($i=0;$i -lt $sectionCount;$i++){
    $o=$sectionTable+40*$i
    $name=[Text.Encoding]::ASCII.GetString($image,$o,8).Trim([char[]]@(0))
    $section=[pscustomobject]@{Name=$name;VirtualSize=[int](U32 $image ($o+8));RawSize=[int](U32 $image ($o+16));RawPointer=[int](U32 $image ($o+20));Rva=[int](U32 $image ($o+12))}
    $sections.Add($section)
    if($name -ceq '.text'){$textSection=$section}
}
if($null -eq $textSection -or $textSection.VirtualSize -ne [int]$ledger.text_size_bytes){Stop-Guard 'Final .text section length does not match ownership ledger'}
$text=[byte[]]::new($textSection.VirtualSize)
[Buffer]::BlockCopy($image,$textSection.RawPointer,$text,0,$text.Length)
$sha=[Security.Cryptography.SHA256]::Create()
try{$textHash=([BitConverter]::ToString($sha.ComputeHash($text))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
if($textHash -cne [string]$ledger.text_sha256 -or $textHash -cne [string]$guard.text_sha256 -or $textHash -cne [string]$buffer.text_sha256){Stop-Guard 'Final .text bytes disagree with independent ownership/guard sidecars'}

# Resolve the compiler's ExitProcess indirect call against the final PE import table.
$importRva=[long](U32 $image ($optional+112+8))
$importSize=[int](U32 $image ($optional+112+12))
if($importRva -eq 0 -or $importSize -lt 20){Stop-Guard 'Executable import directory is missing'}
$importOffset=Rva-ToOffset -Sections $sections.ToArray() -Rva $importRva -Length 20 -ImageLength $image.Length
$exitProcessIatRvas=[Collections.Generic.List[long]]::new()
for($descriptorIndex=0;$descriptorIndex -lt 128;$descriptorIndex++){
    $d=$importOffset+($descriptorIndex*20)
    if($d+20 -gt $image.Length){Stop-Guard 'Import descriptor table exceeds PE bounds'}
    $originalThunk=[long](U32 $image $d)
    $nameRva=[long](U32 $image ($d+12))
    $firstThunk=[long](U32 $image ($d+16))
    if($originalThunk -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0){break}
    $dllOffset=Rva-ToOffset -Sections $sections.ToArray() -Rva $nameRva -Length 1 -ImageLength $image.Length
    $dllName=Read-AsciiZ -B $image -Offset $dllOffset
    $lookupRva=if($originalThunk -ne 0){$originalThunk}else{$firstThunk}
    for($thunkIndex=0;$thunkIndex -lt 2048;$thunkIndex++){
        $thunkOffset=Rva-ToOffset -Sections $sections.ToArray() -Rva ($lookupRva+($thunkIndex*8)) -Length 8 -ImageLength $image.Length
        $thunk=U64 -B $image -O $thunkOffset
        if($thunk -eq 0){break}
        if(($thunk -band [UInt64]::Parse('8000000000000000',[System.Globalization.NumberStyles]::HexNumber)) -ne 0){continue}
        $byNameOffset=Rva-ToOffset -Sections $sections.ToArray() -Rva ([long]$thunk) -Length 3 -ImageLength $image.Length
        $importName=Read-AsciiZ -B $image -Offset ($byNameOffset+2)
        if($dllName -ieq 'KERNEL32.dll' -and $importName -ceq 'ExitProcess'){$exitProcessIatRvas.Add($firstThunk+($thunkIndex*8))}
    }
}
if($exitProcessIatRvas.Count -ne 1){Stop-Guard "Expected one KERNEL32!ExitProcess IAT slot; found $($exitProcessIatRvas.Count)"}
$exitProcessIatRva=[long]$exitProcessIatRvas[0]

$ledgerFunctions=@{}
foreach($fn in $ledger.functions){$ledgerFunctions[[string]$fn.function_id]=$fn}
$verifiedObjects=0;$verifiedInitializers=0;$verifiedComparisons=0;$verifiedScopeCleanups=0;$verifiedFallbacks=0;$verifiedFailurePaths=0;$verifiedCorruptionHooks=0;$verifiedCallCheckpoints=0
if(@($guard.functions).Count -eq 0){Stop-Guard 'Guard sidecar has no functions'}
foreach($gf in $guard.functions){
    $fid=[string]$gf.function_id
    if(-not $ledgerFunctions.ContainsKey($fid)){Stop-Guard "Guard function $fid absent from ownership ledger"}
    $fn=$ledgerFunctions[$fid]
    $baseFunction=@($buffer.functions|Where-Object{[string]$_.function_id -ceq $fid})
    if($baseFunction.Count -ne 1){Stop-Guard "Frame sidecar does not uniquely contain $fid"}
    $baseFunction=$baseFunction[0]
    if([int]$gf.root_scope_id -lt 0){Stop-Guard "Root scope identity is invalid for $fid"}
    $objects=@($gf.local_objects)
    $events=@($gf.events)
    if($objects.Count -ne @($baseFunction.local_objects).Count -or $objects.Count -ne @($fn.native_buffer_local_objects).Count){Stop-Guard "Object counts disagree across sidecars for $fid"}
    $rootObjects=@($objects|Where-Object{[int]$_.owner_scope_id -eq [int]$gf.root_scope_id})
    foreach($rootObject in $rootObjects){
        if(@($events|Where-Object{$_.kind -ceq 'scope_cleanup' -and [int]$_.source_symbol_id -eq [int]$rootObject.source_symbol_id -and [int]$_.scope_id -eq [int]$gf.root_scope_id}).Count -ne 1){
            Stop-Guard "Root-scope object $($rootObject.source_symbol_id) lacks exactly one cleanup event for $fid"
        }
    }
    $failureLabels=@($gf.failure_labels)
    if($failureLabels.Count -ne 2){Stop-Guard "Function $fid does not have distinct leading/trailing failure labels"}
    $leadingFailure=@($failureLabels|Where-Object{$_.side -ceq 'leading'})
    $trailingFailure=@($failureLabels|Where-Object{$_.side -ceq 'trailing'})
    if($leadingFailure.Count -ne 1 -or $trailingFailure.Count -ne 1){Stop-Guard "Failure labels are not uniquely side-specific for $fid"}
    foreach($failure in @($leadingFailure[0],$trailingFailure[0])){
        if([int]$failure.code_offset -lt [int]$fn.code_start_offset -or [int]$failure.code_offset -ge [int]$fn.code_end_offset){Stop-Guard "Guard failure stub escapes function body for $fid"}
        $status=if($failure.side -ceq 'leading'){196}else{197}
        if([int]$failure.exit_code -ne $status){Stop-Guard "Guard failure exit status mismatch for $fid"}
        $start=[int]$failure.code_offset
        $expectedPrefix=[byte[]]@(0xB9)+[BitConverter]::GetBytes([int32]$status)+[byte[]]@(0x48,0x83,0xEC,0x20)
        if($start+$expectedPrefix.Length -gt $text.Length){Stop-Guard "Guard failure stub extends beyond .text for $fid"}
        Assert-Bytes -Actual ([byte[]]$text[$start..($start+$expectedPrefix.Length-1)]) -Expected $expectedPrefix -Context "Guard failure $($failure.side) status"
        if([int]$text[$start+$expectedPrefix.Length] -ne 0xFF -or [int]$text[$start+$expectedPrefix.Length+1] -ne 0x15){Stop-Guard "Guard failure $($failure.side) is not an indirect ExitProcess call"}
        $callOffset=$start+$expectedPrefix.Length
        if([int]$text[$callOffset] -ne 0xFF -or [int]$text[$callOffset+1] -ne 0x15){Stop-Guard "Guard failure $($failure.side) does not use an indirect import call"}
        $callDisplacement=Read-I32 -B $text -O ($callOffset+2)
        $callTargetRva=[long]$textSection.Rva+[long]$callOffset+6+[long]$callDisplacement
        if($callTargetRva -ne $exitProcessIatRva){Stop-Guard "Guard failure $($failure.side) does not call the final KERNEL32!ExitProcess IAT slot"}
        Assert-Bytes -Actual ([byte[]]$text[($callOffset+6)..($callOffset+10)]) -Expected ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC)) -Context "Guard failure $($failure.side) nonreturning terminal sequence"
        $verifiedFailurePaths++
    }
    foreach($object in $objects){
        $sid=[int]$object.source_symbol_id
        $bufferObject=@($baseFunction.local_objects|Where-Object{[int]$_.source_symbol_id -eq $sid})
        if($bufferObject.Count -ne 1){Stop-Guard "Guard object $sid not bound to base C4 object model"}
        $bufferObject=$bufferObject[0]
        if([string]$object.owner_function_id -cne $fid -or [string]$bufferObject.owner_function_id -cne $fid -or [int]$object.owner_scope_id -ne [int]$bufferObject.owner_scope_id){Stop-Guard "Guard object owner/scope mismatch for symbol $sid"}
        foreach($field in @('leading_guard_offset','payload_offset','trailing_guard_offset','descriptor_pointer_offset','descriptor_capacity_offset')){
            if([long]$object.$field -ne [long]$bufferObject.$field){Stop-Guard "Guard sidecar frame offset mismatch for symbol $sid/$field"}
        }
        $functionStart=[int]$fn.code_start_offset;$functionEnd=[int]$fn.code_end_offset
        $payloadDisp=[int32]([int]$object.payload_offset-0xF0)
        $pointerDisp=[int32]([int]$object.descriptor_pointer_offset-0xF0)
        $capacityDisp=[int32]([int]$object.descriptor_capacity_offset-0xF0)
        $pointerPattern=[byte[]](@(0x48,0x8D,0x85)+[BitConverter]::GetBytes($payloadDisp)+@(0x48,0x89,0x85)+[BitConverter]::GetBytes($pointerDisp))
        $capacityPattern=[byte[]](@(0x48,0xB8)+[BitConverter]::GetBytes([UInt64]$object.capacity_bytes)+@(0x48,0x89,0x85)+[BitConverter]::GetBytes($capacityDisp))
        $pointerHits=Find-Sequence -B $text -Pattern $pointerPattern -Start $functionStart -End $functionEnd
        $capacityHits=Find-Sequence -B $text -Pattern $capacityPattern -Start $functionStart -End $functionEnd
        if($pointerHits.Count -ne 1 -or $capacityHits.Count -ne 1){Stop-Guard "Compiler descriptor does not uniquely target the planner payload/capacity for symbol $sid"}
        $payloadOffset=[int]$object.payload_offset
        $payloadCapacity=[int]$object.capacity_bytes
        $leadingOffset=[int]$object.leading_guard_offset
        $trailingOffset=[int]$object.trailing_guard_offset
        if($leadingOffset+16 -ne $payloadOffset -or $payloadOffset+$payloadCapacity -ne $trailingOffset -or $trailingOffset+16 -gt [int]$object.storage_end_offset){Stop-Guard "Payload/guard boundary geometry is not exact for symbol $sid"}
        $lastInRangeByte=$payloadOffset+$payloadCapacity-1
        if($lastInRangeByte -lt $payloadOffset -or $lastInRangeByte -ge $trailingOffset){Stop-Guard "Last in-range payload byte overlaps a canary for symbol $sid"}
        $payloadDisp=[int32]($payloadOffset-0xF0)
        $payloadLea=[byte[]]@(0x48,0x8D,0x85)+[BitConverter]::GetBytes($payloadDisp)
        $functionStart=[int]$fn.code_start_offset;$functionEnd=[int]$fn.code_end_offset
        $leaHits=Find-Sequence -B $text -Pattern $payloadLea -Start $functionStart -End $functionEnd
        if($leaHits.Count -ne 1){Stop-Guard "Payload descriptor must contain exactly one LEA of the planner payload start for symbol $sid"}
        $payloadInitializers=@($events|Where-Object{$_.kind -ceq 'payload_zero_initialize' -and [int]$_.source_symbol_id -eq $sid})
        if($payloadInitializers.Count -ne 1){Stop-Guard "Payload $sid must have exactly one full-capacity zero-initialization event"}
        $payloadInit=$payloadInitializers[0]
        if([int]$payloadInit.frame_offset -ne $payloadOffset -or [int]$payloadInit.byte_count -ne $payloadCapacity -or [int]$payloadInit.frame_offset+[int]$payloadInit.byte_count -ne $trailingOffset){Stop-Guard "Payload $sid zero-initialization does not match exact declared capacity"}
        $expectedPayloadZero=New-PayloadZeroInitializationSequence -FrameOffset $payloadOffset -CapacityBytes $payloadCapacity
        Assert-EventSequence -Text $text -Event $payloadInit -Expected $expectedPayloadZero -Context "Payload exact-capacity zero initialization $sid"
        $zeroStorePatterns=Get-PayloadZeroStorePatterns -FrameOffset $payloadOffset -CapacityBytes $payloadCapacity
        foreach($pattern in $zeroStorePatterns){
            $patternHits=Find-Sequence -B $text -Pattern $pattern -Start $functionStart -End $functionEnd
            if($patternHits.Count -ne 1){Stop-Guard "Payload $sid has an out-of-contract/duplicate zero-store instruction"}
            $relOffset=[int]$patternHits[0]-[int]$payloadInit.code_start_offset
            if($relOffset -lt 0 -or $relOffset+$pattern.Length -gt ($payloadInit.code_end_offset-$payloadInit.code_start_offset)){Stop-Guard "Payload $sid contains a store outside its exact zero-initialization event"}
        }
        for($frameByte=$payloadOffset;$frameByte -lt $trailingOffset;$frameByte++){
            $disp=[int32]($frameByte-0xF0)
            foreach($loadPattern in @(
                [byte[]](@(0x48,0x8B,0x85)+[BitConverter]::GetBytes($disp)),
                [byte[]](@(0x8B,0x85)+[BitConverter]::GetBytes($disp)),
                [byte[]](@(0x8A,0x85)+[BitConverter]::GetBytes($disp))
            )){
                if((Find-Sequence -B $text -Pattern $loadPattern -Start $functionStart -End $functionEnd).Count -ne 0){Stop-Guard "Payload $sid contains a forbidden read at frame byte $frameByte"}
            }
        }
        $resets=@($events|Where-Object{$_.kind -ceq 'descriptor_reset' -and [int]$_.source_symbol_id -eq $sid})
        if($resets.Count -ne 1){Stop-Guard "Object $sid must have one entry descriptor reset"}
        Assert-EventSequence -Text $text -Event $resets[0] -Expected (New-StoreZeroDescriptorSequence -PointerOffset ([int]$object.descriptor_pointer_offset) -CapacityOffset ([int]$object.descriptor_capacity_offset)) -Context "Descriptor entry reset $sid"
        $initializers=@($events|Where-Object{$_.kind -ceq 'guard_initialize' -and [int]$_.source_symbol_id -eq $sid})
        if($initializers.Count -ne 2){Stop-Guard "Object $sid must initialize exactly two 16-byte guards"}
        $leadingInit=@($initializers|Where-Object{$_.side -ceq 'leading'})
        $trailingInit=@($initializers|Where-Object{$_.side -ceq 'trailing'})
        if($leadingInit.Count -ne 1 -or $trailingInit.Count -ne 1){Stop-Guard "Object $sid does not have one leading and one trailing initializer"}
        if([int]$payloadInit.code_start_offset -ne ([int]$capacityHits[0]+$capacityPattern.Length) -or
            [int]$leadingInit[0].code_start_offset -ne [int]$payloadInit.code_end_offset -or
            [int]$trailingInit[0].code_start_offset -ne [int]$leadingInit[0].code_end_offset){
            Stop-Guard "Object $sid construction order must be descriptor, exact-capacity payload zeroing, leading guard, trailing guard"
        }
        foreach($init in $initializers){
            $side=[string]$init.side
            $offset=if($side -ceq 'leading'){[int]$object.leading_guard_offset}else{[int]$object.trailing_guard_offset}
            $words=if($side -ceq 'leading'){@($expectedLeading)}else{@($expectedTrailing)}
            if([int]$init.frame_offset -ne $offset){Stop-Guard "Guard initialization frame offset is wrong for $sid/$side"}
            $expected=[byte[]]((New-StoreImm64Sequence -FrameOffset $offset -Value ([UInt64]$words[0]))+(New-StoreImm64Sequence -FrameOffset ($offset+8) -Value ([UInt64]$words[1])))
            Assert-EventSequence -Text $text -Event $init -Expected $expected -Context "Guard initialization $sid/$side"
            $verifiedInitializers++
        }
        $verifies=@($events|Where-Object{$_.kind -ceq 'guard_verify' -and [int]$_.source_symbol_id -eq $sid})
        $callCheckpoints=@($events|Where-Object{$_.kind -ceq 'call_checkpoint' -and [int]$_.source_symbol_id -eq $sid})
        foreach($checkpoint in $callCheckpoints){
            $cpStart=[int]$checkpoint.code_start_offset;$cpEnd=[int]$checkpoint.code_end_offset
            Assert-Range -Text $text -Start $cpStart -End $cpEnd -Context "Call checkpoint $sid"
            $activeDisp=[int32]([int]$object.descriptor_pointer_offset-0xF0)
            $activePrefix=[byte[]]@(0x48,0x83,0xBD)+[BitConverter]::GetBytes($activeDisp)+[byte[]]@(0x00,0x0F,0x84)
            Assert-Bytes -Actual ([byte[]]$text[$cpStart..($cpStart+$activePrefix.Length-1)]) -Expected $activePrefix -Context "Call checkpoint active-descriptor gate $sid"
            $skipDisp=Read-I32 -B $text -O ($cpStart+$activePrefix.Length)
            $skipTarget=$cpStart+$activePrefix.Length+4+$skipDisp
            if($skipTarget -ne $cpEnd){Stop-Guard "Call checkpoint inactive path does not target the exact checkpoint end for symbol $sid"}
            $checkpointVerifies=@($verifies|Where-Object{[int]$_.code_start_offset -ge $cpStart -and [int]$_.code_end_offset -le $cpEnd})
            if(@($checkpointVerifies|Where-Object{$_.side -ceq 'leading'}).Count -ne 1 -or @($checkpointVerifies|Where-Object{$_.side -ceq 'trailing'}).Count -ne 1){Stop-Guard "Call checkpoint $sid does not verify both guard sides exactly once"}
            if(@($events|Where-Object{$_.kind -ceq 'descriptor_clear' -and [int]$_.source_symbol_id -eq $sid -and [int]$_.code_start_offset -ge $cpStart -and [int]$_.code_end_offset -le $cpEnd}).Count -ne 0){Stop-Guard "Call checkpoint $sid prematurely clears a live descriptor"}
            $verifiedCallCheckpoints++
        }
        foreach($verify in $verifies){
            $failure=if([string]$verify.side -ceq 'leading'){$leadingFailure[0]}else{$trailingFailure[0]}
            Assert-GuardVerifyEvent -Text $text -Event $verify -Object $object -Profile $profile -Failure $failure -FunctionId $fid
            $verifiedComparisons+=2
        }
        foreach($side in @('leading','trailing')){
            if(@($verifies|Where-Object{$_.side -ceq $side}).Count -lt 2){Stop-Guard "Object $sid lacks both lexical and fallback $side guard checks"}
        }
        $cleanup=@($events|Where-Object{$_.kind -ceq 'scope_cleanup' -and [int]$_.source_symbol_id -eq $sid -and [int]$_.scope_id -eq [int]$object.owner_scope_id})
        if($cleanup.Count -ne 1){Stop-Guard "Object $sid does not have exactly one lexical cleanup event"}
        $scopeVerifies=@($verifies|Where-Object{[int]$_.code_start_offset -ge [int]$cleanup[0].code_start_offset -and [int]$_.code_end_offset -le [int]$cleanup[0].code_end_offset})
        if(@($scopeVerifies|Where-Object{$_.side -ceq 'leading'}).Count -ne 1 -or @($scopeVerifies|Where-Object{$_.side -ceq 'trailing'}).Count -ne 1){Stop-Guard "Scope cleanup for $sid does not verify both guards exactly once"}
        $clears=@($events|Where-Object{$_.kind -ceq 'descriptor_clear' -and [int]$_.source_symbol_id -eq $sid})
        if($clears.Count -ne 2){Stop-Guard "Object $sid must clear its descriptor exactly at lexical and fallback exits"}
        foreach($clear in $clears){
            Assert-EventSequence -Text $text -Event $clear -Expected (New-StoreZeroDescriptorSequence -PointerOffset ([int]$object.descriptor_pointer_offset) -CapacityOffset ([int]$object.descriptor_capacity_offset)) -Context "Descriptor clear $sid"
        }
        $scopeClears=@($clears|Where-Object{[int]$_.code_start_offset -ge [int]$cleanup[0].code_start_offset -and [int]$_.code_end_offset -le [int]$cleanup[0].code_end_offset})
        if($scopeClears.Count -ne 1){Stop-Guard "Object $sid descriptor is not cleared exactly once in its lexical cleanup"}
        $fallback=@($events|Where-Object{$_.kind -ceq 'fallback_active_guard_cleanup' -and [int]$_.source_symbol_id -eq $sid})
        if($fallback.Count -ne 1){Stop-Guard "Object $sid lacks exactly one fallback verification path"}
        $fallbackClears=@($clears|Where-Object{[int]$_.code_start_offset -ge [int]$fallback[0].code_start_offset -and [int]$_.code_end_offset -le [int]$fallback[0].code_end_offset})
        if($fallbackClears.Count -ne 1){Stop-Guard "Object $sid fallback path does not clear its active descriptor exactly once"}
        $fallbackStart=[int]$fallback[0].code_start_offset
        $fallbackVerifies=@($verifies|Where-Object{[int]$_.code_start_offset -ge $fallbackStart -and [int]$_.code_end_offset -le [int]$fallback[0].code_end_offset})
        if(@($fallbackVerifies|Where-Object{$_.side -ceq 'leading'}).Count -ne 1 -or @($fallbackVerifies|Where-Object{$_.side -ceq 'trailing'}).Count -ne 1){Stop-Guard "Fallback cleanup for $sid does not verify both guard sides exactly once"}
        $fallbackDescriptorClear=@($fallbackClears|Where-Object{[int]$_.code_start_offset -ge $fallbackStart -and [int]$_.code_end_offset -le [int]$fallback[0].code_end_offset})
        if($fallbackDescriptorClear.Count -ne 1){Stop-Guard "Fallback cleanup for $sid does not clear the active descriptor exactly once"}
        $disp=[int32]([int]$object.descriptor_pointer_offset-0xF0)
        $expectedPrefix=[byte[]]@(0x48,0x83,0xBD)+[BitConverter]::GetBytes($disp)+[byte[]]@(0x00,0x0F,0x84)
        Assert-Bytes -Actual ([byte[]]$text[$fallbackStart..($fallbackStart+$expectedPrefix.Length-1)]) -Expected $expectedPrefix -Context "Fallback active test $sid"
        $skipDisp=Read-I32 -B $text -O ($fallbackStart+$expectedPrefix.Length)
        $skipTarget=$fallbackStart+$expectedPrefix.Length+4+$skipDisp
        if($skipTarget -lt [int]$fallback[0].code_start_offset -or $skipTarget -gt [int]$fallback[0].code_end_offset){Stop-Guard "Fallback inactive branch escapes local cleanup block for $sid"}
        $verifiedScopeCleanups++;$verifiedFallbacks++;$verifiedObjects++
        $corruption=@($events|Where-Object{$_.kind -ceq 'test_only_corruption' -and [int]$_.source_symbol_id -eq $sid})
        if(-not [bool]$guard.test_hook_enabled -and $corruption.Count -ne 0){Stop-Guard 'Production build contains a test-only guard corruption event'}
        foreach($hook in $corruption){
            $offset=if([string]$hook.side -ceq 'leading'){[int]$object.leading_guard_offset}else{[int]$object.trailing_guard_offset}
            if([int]$hook.frame_offset -ne $offset){Stop-Guard "Test corruption hook escapes exact compiler guard offset for $sid"}
            $expected=New-StoreImm64Sequence -FrameOffset $offset -Value ([UInt64]0)
            Assert-EventSequence -Text $text -Event $hook -Expected ([byte[]]($expected+[byte[]]@(0xB8,0x01,0x00,0x00,0x00))) -Context "Test corruption hook $sid/$($hook.side)"
            $verifiedCorruptionHooks++
        }
    }
}
if(-not [bool]$guard.test_hook_enabled -and $verifiedCorruptionHooks -ne 0){Stop-Guard 'Production guard image unexpectedly enables test-only corruption'}
Write-Host ("A4-C.4.4 independent verifier: PASS; objects={0}; payload_zero_events={1}; guard_initializers={2}; comparison_words={3}; lexical_cleanups={4}; fallback_paths={5}; failure_paths={6}; test_corruptions={7}; call_checkpoints={8}; PE_SHA256={9}" -f $verifiedObjects,(@($guard.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'payload_zero_initialize'}).Count}|Measure-Object -Sum).Sum),$verifiedInitializers,$verifiedComparisons,$verifiedScopeCleanups,$verifiedFallbacks,$verifiedFailurePaths,$verifiedCorruptionHooks,$verifiedCallCheckpoints,(Hash-File $ImagePath))
