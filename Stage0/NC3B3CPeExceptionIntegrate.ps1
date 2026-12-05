[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [Parameter(Mandatory=$true)][string]$LedgerPath,
    [Parameter(Mandatory=$true)][string]$UnwindBinaryPath,
    [Parameter(Mandatory=$true)][string]$UnwindManifestPath,
    [Parameter(Mandatory=$true)][string]$LinkMapOutputPath,
    [string]$ExpectedHeadSha='',
    [string]$NativePersonalityManifestPath='',
    [switch]$AllowNativeSehRaiseExceptionTestImport,
    [switch]$AllowNativeSehCatchTransferImportTest
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$handlerDataModule=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Stage0\NC3B4B2HandlerData.ps1'))
if(-not (Test-Path -LiteralPath $handlerDataModule -PathType Leaf)){throw 'NC.3B.4B.2 HandlerData parser module is missing'}
. $handlerDataModule

function Stop-NC3B3C { param([string]$Message) throw "NC.3B.3C PE exception integration: $Message" }
function Get-NC3B3CSha256 {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Align-NC3B3C {
    param([UInt64]$Value,[UInt64]$Alignment)
    if($Alignment -eq 0) { Stop-NC3B3C 'zero alignment is invalid' }
    $remainder=$Value % $Alignment
    if($remainder -eq 0) { return [UInt64]$Value }
    $result=[UInt64]($Value + ($Alignment-$remainder))
    if($result -lt $Value) { Stop-NC3B3C 'alignment arithmetic overflow' }
    return $result
}
function Read-NC3B3CU16 { param([byte[]]$Bytes,[int]$Offset) if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){Stop-NC3B3C "U16 read outside file at $Offset"}; return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset) }
function Read-NC3B3CU32 { param([byte[]]$Bytes,[int]$Offset) if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){Stop-NC3B3C "U32 read outside file at $Offset"}; return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset) }

function Get-NC3B3CApprovedNativePersonalityLeaf {
    param([string]$ManifestPath,[object]$Ledger,[byte[]]$TextRaw,[UInt32]$TextRva)
    if([string]::IsNullOrWhiteSpace($ManifestPath) -or -not(Test-Path -LiteralPath $ManifestPath -PathType Leaf)){Stop-NC3B3C 'SharnouSehPersonality requires its native personality manifest; leaf fallback is disabled'}
    $nativeBytes=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath($ManifestPath))
    if($nativeBytes.Length -lt 1 -or $nativeBytes.Length -gt 65536){Stop-NC3B3C 'native personality manifest size is outside the 1..65536-byte limit'}
    try{$nativeManifest=[Text.Encoding]::UTF8.GetString($nativeBytes)|ConvertFrom-Json}catch{Stop-NC3B3C ('native personality manifest is invalid JSON: '+$_.Exception.Message)}
    if([int]$nativeManifest.schema_version -ne 1 -or [string]$nativeManifest.profile_id -cne 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1'){Stop-NC3B3C 'unsupported native personality manifest profile'}
    if([string]$nativeManifest.source_commit -cne [string]$Ledger.source_commit -or [string]$nativeManifest.image_kind -cne 'DynamicLibrary' -or [string]$Ledger.image_kind -cne 'DynamicLibrary'){Stop-NC3B3C 'native personality manifest source/image binding mismatch'}
    if([string]$nativeManifest.machine -cne 'AMD64' -or [int]$nativeManifest.pointer_width_bits -ne 64 -or [string]$nativeManifest.calling_convention -cne 'Windows-x64'){Stop-NC3B3C 'native personality manifest machine or ABI mismatch'}
    if([UInt32]$nativeManifest.text_rva -ne $TextRva -or [int]$nativeManifest.text_size_bytes -ne $TextRaw.Length -or [string]$nativeManifest.text_sha256 -cne (Get-NC3B3CSha256 -Bytes $TextRaw)){Stop-NC3B3C 'native personality manifest does not bind the final linked .text bytes/RVA'}
    foreach($flag in @('dispatcher_invocation_enabled','native_dispatch_enabled','filters_enabled','catch_transfer_enabled','cleanup_execution_enabled','cpuid_executed','xgetbv_executed')){if([bool]$nativeManifest.$flag){Stop-NC3B3C "native personality manifest prematurely enables $flag"}}
    $exports=@($nativeManifest.exports);$dups=@($exports|Group-Object {[string]$_.symbol}|Where-Object Count -ne 1)
    if($dups.Count -gt 0){Stop-NC3B3C 'native personality manifest contains duplicate export symbols'}
    $manifestLeaf=@($exports|Where-Object {[string]$_.symbol -ceq 'SharnouSehPersonality'})
    if($manifestLeaf.Count -ne 1){Stop-NC3B3C 'native personality manifest must contain exactly one SharnouSehPersonality entry'}
    $ledgerLeaf=@($Ledger.leaf_ranges|Where-Object {[string]$_.symbol -ceq 'SharnouSehPersonality'})
    if($ledgerLeaf.Count -ne 1){Stop-NC3B3C 'ownership ledger must contain exactly one SharnouSehPersonality leaf range'}
    $m=$manifestLeaf[0];$leaf=$ledgerLeaf[0];$start=[Int64]$leaf.code_start_offset;$end=[Int64]$leaf.code_end_offset
    $selectionObserver=[bool]$nativeManifest.catch_scope_selection_test_enabled
    if($selectionObserver){$expected=[byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xCC,0xC3);$expectedHex='b801000000ccc3'}
    else{$expected=[byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3);$expectedHex='b801000000c3'}
    if([string]$leaf.kind -cne 'native_seh_personality_leaf' -or $start -lt 0 -or $end -le $start -or $end -gt $TextRaw.Length){Stop-NC3B3C 'ownership ledger personality leaf kind/range is invalid'}
    if([Int64]$m.code_start_offset -ne $start -or [Int64]$m.code_end_offset -ne $end -or [int]$m.size_bytes -ne ($end-$start) -or [UInt32]$m.rva -ne ([UInt64]$TextRva+[UInt64]$start)){Stop-NC3B3C 'native personality manifest range/RVA differs from the ownership leaf'}
    if([string]$m.kind -cne 'native_seh_personality_leaf' -or [string]$m.bytes_hex -cne $expectedHex -or [string]$m.sha256 -cne (Get-NC3B3CSha256 -Bytes $expected)){Stop-NC3B3C 'native personality manifest does not describe the fixed ContinueSearch leaf'}
    $properties=@($leaf.required_properties);foreach($required in @('no_call','no_stack_adjustment','no_nonvolatile_clobber','win64_native_leaf')){if($properties -cnotcontains $required){Stop-NC3B3C "personality leaf is missing required ownership property '$required'"}}
    foreach($ownedFunction in @($Ledger.functions)){$functionStart=[Int64]$ownedFunction.code_start_offset;$functionEnd=[Int64]$ownedFunction.code_end_offset;if($functionStart -lt $end -and $start -lt $functionEnd){Stop-NC3B3C 'personality leaf overlaps an ordinary .pdata-owned function range'}}
    $actual=[byte[]]::new([int]($end-$start));[Buffer]::BlockCopy($TextRaw,[int]$start,$actual,0,$actual.Length)
    if(([BitConverter]::ToString($actual)).Replace('-','').ToLowerInvariant() -cne $expectedHex -or (Get-NC3B3CSha256 -Bytes $actual) -cne [string]$m.sha256){Stop-NC3B3C 'native personality manifest does not match final raw .text bytes'}
    return [pscustomobject]@{symbol='SharnouSehPersonality';kind='native_seh_personality_leaf';code_start_offset=[int]$start;code_end_offset=[int]$end;rva=[UInt32]$m.rva}
}
function Write-NC3B3CU16 { param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value) if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){Stop-NC3B3C "U16 write outside image at $Offset"}; [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2) }
function Write-NC3B3CU32 { param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value) if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){Stop-NC3B3C "U32 write outside image at $Offset"}; [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4) }
function Get-NC3B3CSectionName { param([byte[]]$Bytes,[int]$Offset) if($Offset -lt 0 -or ($Offset+8) -gt $Bytes.Length){Stop-NC3B3C 'section header exceeds PE file'}; return [Text.Encoding]::ASCII.GetString($Bytes,$Offset,8).Trim([char[]]@(0)) }
function Get-NC3B3CSectionHeader {
    param([byte[]]$Bytes,[int]$SectionTable,[int]$Index)
    $h=$SectionTable+($Index*40)
    if(($h+40) -gt $Bytes.Length) { Stop-NC3B3C "section header $Index exceeds file" }
    return [pscustomobject]@{
        Header=$h; Name=(Get-NC3B3CSectionName -Bytes $Bytes -Offset $h)
        VirtualSize=[UInt64](Read-NC3B3CU32 -Bytes $Bytes -Offset ($h+8))
        Rva=[UInt64](Read-NC3B3CU32 -Bytes $Bytes -Offset ($h+12))
        RawSize=[UInt64](Read-NC3B3CU32 -Bytes $Bytes -Offset ($h+16))
        RawPointer=[UInt64](Read-NC3B3CU32 -Bytes $Bytes -Offset ($h+20))
        Characteristics=[UInt32](Read-NC3B3CU32 -Bytes $Bytes -Offset ($h+36))
    }
}
function Set-NC3B3CSectionHeader {
    param([byte[]]$Bytes,[int]$Header,[string]$Name,[UInt32]$VirtualSize,[UInt32]$Rva,[UInt32]$RawSize,[UInt32]$RawPointer)
    if($Name.Length -gt 8) { Stop-NC3B3C "section name too long: $Name" }
    $nameBytes=[Text.Encoding]::ASCII.GetBytes($Name)
    [Array]::Clear($Bytes,$Header,40)
    [Buffer]::BlockCopy($nameBytes,0,$Bytes,$Header,$nameBytes.Length)
    Write-NC3B3CU32 -Bytes $Bytes -Offset ($Header+8) -Value $VirtualSize
    Write-NC3B3CU32 -Bytes $Bytes -Offset ($Header+12) -Value $Rva
    Write-NC3B3CU32 -Bytes $Bytes -Offset ($Header+16) -Value $RawSize
    Write-NC3B3CU32 -Bytes $Bytes -Offset ($Header+20) -Value $RawPointer
    Write-NC3B3CU32 -Bytes $Bytes -Offset ($Header+36) -Value ([UInt32]0x40000040)
}
function Copy-NC3B3CBytes {
    param([byte[]]$Destination,[int]$DestinationOffset,[byte[]]$Source)
    if($DestinationOffset -lt 0 -or ($DestinationOffset+$Source.Length) -gt $Destination.Length) { Stop-NC3B3C 'section payload exceeds final PE buffer' }
    if($Source.Length -gt 0) { [Buffer]::BlockCopy($Source,0,$Destination,$DestinationOffset,$Source.Length) }
}

foreach($path in @($ImagePath,$LedgerPath,$UnwindBinaryPath,$UnwindManifestPath)) {
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-NC3B3C "required input missing: $path" }
}
$imagePathFull=[IO.Path]::GetFullPath($ImagePath)
$ledgerPathFull=[IO.Path]::GetFullPath($LedgerPath)
$binaryPathFull=[IO.Path]::GetFullPath($UnwindBinaryPath)
$manifestPathFull=[IO.Path]::GetFullPath($UnwindManifestPath)
$linkMapPathFull=[IO.Path]::GetFullPath($LinkMapOutputPath)

$image=[IO.File]::ReadAllBytes($imagePathFull)
$ledgerBytes=[IO.File]::ReadAllBytes($ledgerPathFull)
$binary=[IO.File]::ReadAllBytes($binaryPathFull)
$ledger=Get-Content -LiteralPath $ledgerPathFull -Raw | ConvertFrom-Json
$manifest=Get-Content -LiteralPath $manifestPathFull -Raw | ConvertFrom-Json

if($image.Length -lt 0x400 -or $image[0] -ne 0x4D -or $image[1] -ne 0x5A) { Stop-NC3B3C 'invalid or truncated MZ image' }
$pe=[int](Read-NC3B3CU32 -Bytes $image -Offset 0x3C)
if($pe -lt 0 -or ($pe+24) -gt $image.Length) { Stop-NC3B3C 'invalid PE header offset' }
if($image[$pe] -ne 0x50 -or $image[$pe+1] -ne 0x45 -or $image[$pe+2] -ne 0 -or $image[$pe+3] -ne 0) { Stop-NC3B3C 'invalid PE signature' }
if((Read-NC3B3CU16 -Bytes $image -Offset ($pe+4)) -ne 0x8664) { Stop-NC3B3C 'image machine is not AMD64' }
$sectionCount=[int](Read-NC3B3CU16 -Bytes $image -Offset ($pe+6))
$optionalSize=[int](Read-NC3B3CU16 -Bytes $image -Offset ($pe+20))
$optional=$pe+24
if($optionalSize -lt 240 -or ($optional+$optionalSize) -gt $image.Length) { Stop-NC3B3C 'incomplete PE32+ optional header' }
if((Read-NC3B3CU16 -Bytes $image -Offset $optional) -ne 0x020B) { Stop-NC3B3C 'image is not PE32+' }
$imageKind=[string]$ledger.image_kind
$legacyCount=if($imageKind -ceq 'DynamicLibrary'){5}elseif($imageKind -ceq 'Executable'){4}else{Stop-NC3B3C "unsupported ledger image_kind '$imageKind'"}
if($sectionCount -ne $legacyCount) { Stop-NC3B3C "expected pristine $legacyCount-section legacy PE; found $sectionCount (already integrated or malformed)" }
$sectionTable=$optional+$optionalSize
$sizeHeaders=[UInt64](Read-NC3B3CU32 -Bytes $image -Offset ($optional+60))
if(($sectionTable+(($sectionCount+2)*40)) -gt $sizeHeaders) { Stop-NC3B3C 'reserved SizeOfHeaders area cannot hold two appended section headers' }
$sections=[Collections.Generic.List[object]]::new()
for($i=0;$i -lt $sectionCount;$i++) { $sections.Add((Get-NC3B3CSectionHeader -Bytes $image -SectionTable $sectionTable -Index $i)) }
$expectedLegacy=if($imageKind -ceq 'DynamicLibrary'){@('.text','.rdata','.idata','.reloc','.edata')}else{@('.text','.rdata','.idata','.reloc')}
for($i=0;$i -lt $expectedLegacy.Count;$i++) {
    if($sections[$i].Name -cne $expectedLegacy[$i]) { Stop-NC3B3C "legacy section order mismatch at index ${i}: $($sections[$i].Name)" }
}
$text=@($sections | Where-Object Name -ceq '.text')
if($text.Count -ne 1) { Stop-NC3B3C 'exactly one .text section is required' }
$text=$text[0]
$sectionAlignment=[UInt64](Read-NC3B3CU32 -Bytes $image -Offset ($optional+32))
$fileAlignment=[UInt64](Read-NC3B3CU32 -Bytes $image -Offset ($optional+36))
if($sectionAlignment -ne 0x1000 -or $fileAlignment -ne 0x200) { Stop-NC3B3C 'unexpected section/file alignment' }
if(($text.RawPointer+$text.VirtualSize) -gt $image.Length -or $text.VirtualSize -gt $text.RawSize) { Stop-NC3B3C '.text section is out of image bounds' }
if([int]$ledger.schema_version -ne 1 -or ([int]$manifest.schema_version -notin @(1,2,3))) { Stop-NC3B3C 'unsupported ledger or encoder manifest schema version' }
if([int]$manifest.schema_version -eq 1 -and [string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO') { Stop-NC3B3C 'invalid Flags-0 manifest profile' }
if([int]$manifest.schema_version -eq 2 -and ([string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_HANDLER_EXTENSION' -or [string]$manifest.handler_data_profile -cne 'PENDING_NC3B4B2' -or [bool]$manifest.native_dispatch_enabled -or [string]$manifest.handler_map_sha256 -notmatch '^[a-f0-9]{64}$')) { Stop-NC3B3C 'invalid handler manifest profile or premature dispatch enablement' }
if([int]$manifest.schema_version -eq 3 -and ([string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_HANDLER_DATA_V1' -or [string]$manifest.handler_data_profile -cne 'SHAR_EH_DATA_V1' -or [bool]$manifest.native_dispatch_enabled -or [string]$manifest.handler_map_sha256 -notmatch '^[a-f0-9]{64}$' -or [string]$manifest.scope_map_sha256 -notmatch '^[a-f0-9]{64}$' -or [int]$manifest.scope_map_size_bytes -lt 1 -or [int]$manifest.scope_map_size_bytes -gt 1048576)) { Stop-NC3B3C 'invalid SHAR_EH_DATA_V1 manifest profile or premature dispatch enablement' }
if([string]$ledger.image_kind -cne $imageKind -or [string]$manifest.image_kind -cne $imageKind) { Stop-NC3B3C 'ledger/manifest/image kind mismatch' }
$ledgerHead=[string]$ledger.source_commit
if($ledgerHead -notmatch '^[a-f0-9]{40}$' -or [string]$manifest.source_commit -cne $ledgerHead) { Stop-NC3B3C 'ownership ledger and unwind manifest source commit mismatch' }
if(-not [string]::IsNullOrEmpty($ExpectedHeadSha)) {
    if($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$' -or $ledgerHead -cne $ExpectedHeadSha.ToLowerInvariant()) { Stop-NC3B3C 'source head does not match the requested exact head' }
}
if((Get-NC3B3CSha256 -Bytes $ledgerBytes) -cne [string]$manifest.source_ledger_sha256) { Stop-NC3B3C 'ownership-ledger SHA-256 mismatch' }
if((Get-NC3B3CSha256 -Bytes $binary) -cne [string]$manifest.binary_sha256) { Stop-NC3B3C 'UNWIND_INFO binary sidecar SHA-256 mismatch' }
if([int]$manifest.binary_size_bytes -ne $binary.Length -or [int]$manifest.record_count -ne @($manifest.records).Count) { Stop-NC3B3C 'UNWIND_INFO manifest size or record count mismatch' }
if([string]$manifest.text_sha256 -cne [string]$ledger.text_sha256 -or [int]$manifest.text_size_bytes -ne [int]$ledger.text_size_bytes) { Stop-NC3B3C 'encoder manifest and ownership ledger .text binding mismatch' }
if($text.VirtualSize -ne [UInt64]$ledger.text_size_bytes) { Stop-NC3B3C 'PE .text VirtualSize differs from ownership-ledger text size' }
$textRaw=[byte[]]::new([int]$ledger.text_size_bytes)
[Buffer]::BlockCopy($image,[int]$text.RawPointer,$textRaw,0,$textRaw.Length)
if((Get-NC3B3CSha256 -Bytes $textRaw) -cne [string]$ledger.text_sha256) { Stop-NC3B3C 'linked PE .text bytes do not match ownership ledger' }

$functionLedger=@($ledger.functions)
$functionById=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach($fn in $functionLedger) {
    $id=[string]$fn.function_id
    if([string]::IsNullOrWhiteSpace($id) -or $functionById.ContainsKey($id)) { Stop-NC3B3C "duplicate or empty function ID '$id' in ownership ledger" }
    $functionById.Add($id,$fn)
}
$records=@($manifest.records | Sort-Object {[int]$_.code_start_offset})
if($records.Count -lt 1) { Stop-NC3B3C 'initial NC.3B.3C profile requires at least one nonleaf runtime function' }
if($records.Count -ne $functionLedger.Count) { Stop-NC3B3C 'unwind record count does not equal nonleaf ownership function count' }
$runtimeRecords=[Collections.Generic.List[object]]::new()
$previousEnd=[UInt64]0
$first=$true
$expectedSidecarOffset=0
foreach($record in $records) {
    $id=[string]$record.function_id
    if(-not $functionById.ContainsKey($id)) { Stop-NC3B3C "UNWIND_INFO record references unknown function ID '$id'" }
    $fn=$functionById[$id]
    $start=[UInt64]$record.code_start_offset
    $end=[UInt64]$record.code_end_offset
    $recordOffset=[UInt64]$record.sidecar_offset
    $recordSize=[UInt64]$record.record_size_bytes
    if($start -ge $end -or $end -gt $text.VirtualSize) { Stop-NC3B3C "invalid .text function range for '$id'" }
    if(-not $first -and $start -lt $previousEnd) { Stop-NC3B3C "overlapping .text function range at '$id'" }
    if([int]$fn.code_start_offset -ne [int]$record.code_start_offset -or [int]$fn.code_end_offset -ne [int]$record.code_end_offset) { Stop-NC3B3C "ownership and encoder function range mismatch for '$id'" }
    if(($recordOffset % 4) -ne 0 -or $recordOffset -ne $expectedSidecarOffset) { Stop-NC3B3C "noncontiguous or non-DWORD-aligned sidecar offset for '$id'" }
    if($recordSize -lt 8 -or ($recordSize % 4) -ne 0 -or ($recordOffset+$recordSize) -gt $binary.Length) { Stop-NC3B3C "invalid UNWIND_INFO record byte range for '$id'" }
    $raw=[byte[]]::new([int]$recordSize)
    [Buffer]::BlockCopy($binary,[int]$recordOffset,$raw,0,$raw.Length)
    if((Get-NC3B3CSha256 -Bytes $raw) -cne [string]$record.unwind_info_sha256) { Stop-NC3B3C "UNWIND_INFO digest mismatch for '$id'" }
    if([string]$record.unwind_info_hex -cne (([BitConverter]::ToString($raw)).Replace('-','').ToLowerInvariant())) { Stop-NC3B3C "UNWIND_INFO bytes and manifest hex mismatch for '$id'" }
    $handlerFlags=[int]($raw[0] -shr 3)
    if(($raw[0] -band 0x07) -ne 1 -or $handlerFlags -gt 3) { Stop-NC3B3C "unsupported UNWIND_INFO version/flags for '$id'; CHAININFO is not enabled" }
    $paddedCodeSlots=[int]$raw[2]+([int]$raw[2]%2)
    $handlerRvaOffset=4+(2*$paddedCodeSlots)
    $baseRecordLength=4+(2*$paddedCodeSlots)+$(if($handlerFlags -ne 0){4}else{0})
    if([int]$raw[1] -lt 1 -or [int]$raw[2] -lt 1 -or $raw.Length -lt $baseRecordLength) { Stop-NC3B3C "malformed UNWIND_INFO header/record size for '$id'" }
    if(($raw[3] -band 0x0F) -ne 5 -or ($raw[3] -shr 4) -ne 15) { Stop-NC3B3C "unsupported frame-register header for '$id'" }
    $handlerRva=$null;$handlerSymbol=$null;$handlerDataInfo=$null
    if($handlerFlags -ne 0) {
        if([int]$manifest.schema_version -notin @(2,3) -or [int]$record.handler_flags -ne $handlerFlags) { Stop-NC3B3C "handler flags are not bound by a supported v2/v3 manifest for '$id'" }
        $handlerRva=[UInt32][BitConverter]::ToUInt32($raw,$handlerRvaOffset)
        $handlerSymbol=[string]$record.handler_symbol
        if($handlerRva -eq 0 -or [string]::IsNullOrWhiteSpace($handlerSymbol) -or [UInt32]$record.handler_rva -ne $handlerRva -or [int]$record.handler_rva_offset -ne $handlerRvaOffset) { Stop-NC3B3C "HandlerRVA, target symbol or extension offset mismatch for '$id'" }
        $handlerTarget=@($functionLedger | Where-Object { [string]$_.symbol -ceq $handlerSymbol })
        if($handlerTarget.Count -eq 1) {
            $handlerTargetEntry=$handlerTarget[0]
        } elseif($handlerSymbol -ceq 'SharnouSehPersonality') {
            $handlerTargetEntry=Get-NC3B3CApprovedNativePersonalityLeaf -ManifestPath $NativePersonalityManifestPath -Ledger $ledger -TextRaw $textRaw -TextRva ([UInt32]$text.Rva)
        } else {
            Stop-NC3B3C "handler target '$handlerSymbol' is not an approved same-image function or native personality leaf"
        }
        $expectedHandlerRva=[UInt64]$text.Rva+[UInt64]$handlerTargetEntry.code_start_offset
        if($expectedHandlerRva -gt [UInt32]::MaxValue -or $handlerRva -ne [UInt32]$expectedHandlerRva -or $handlerRva -lt $text.Rva -or $handlerRva -ge ($text.Rva+$text.VirtualSize)) { Stop-NC3B3C "handler target '$handlerSymbol' is not the exact same-image executable function/approved leaf entry" }
        if($handlerSymbol -ceq 'SharnouSehPersonality' -and ($handlerTargetEntry.rva -ne $handlerRva -or @($functionLedger | Where-Object { [string]$_.symbol -ceq 'SharnouSehPersonality' }).Count -ne 0)) { Stop-NC3B3C 'personality HandlerRVA must resolve only to its approved leaf and must not have a .pdata owner entry' }
        if([int]$manifest.schema_version -eq 3){
            $handlerDataOffset=$handlerRvaOffset+4
            $handlerDataInfo=Read-SHAR-EH-DATA-V1 -Bytes $raw -Offset $handlerDataOffset -AvailableLength ($raw.Length-$handlerDataOffset) -ExpectedFunctionBeginRva ([UInt32]([UInt64]$text.Rva+$start)) -ExpectedFunctionEndRva ([UInt32]([UInt64]$text.Rva+$end)) -TextRva ([UInt32]$text.Rva) -TextSize ([UInt64]$text.VirtualSize)
            $expectedLength=$handlerDataOffset+$handlerDataInfo.total_size_bytes
            if($raw.Length -ne $expectedLength){Stop-NC3B3C "HandlerData extent does not exactly consume UNWIND_INFO record for '$id'"}
            $expectedFunctionBegin=[UInt64]$text.Rva+$start
            $expectedFunctionEnd=[UInt64]$text.Rva+$end
            if($expectedFunctionBegin -gt [UInt32]::MaxValue -or $expectedFunctionEnd -gt [UInt32]::MaxValue -or [UInt32]$record.function_begin_rva -ne [UInt32]$expectedFunctionBegin -or [UInt32]$record.function_end_rva -ne [UInt32]$expectedFunctionEnd){
                Stop-NC3B3C "SHAR_EH_DATA_V1 manifest owner range mismatch for '$id'"
            }
            if([int]$record.handler_data_offset -ne $handlerDataOffset -or [int]$record.handler_data_size_bytes -ne $handlerDataInfo.total_size_bytes -or [string]$record.handler_data_sha256 -cne $handlerDataInfo.sha256 -or [string]$record.handler_data_hex -cne $handlerDataInfo.hex -or [int]$record.handler_scope_count -ne $handlerDataInfo.scope_count){
                Stop-NC3B3C "SHAR_EH_DATA_V1 manifest fields do not match raw bytes for '$id'"
            }
        }else{
            $expectedLength=$baseRecordLength
            if($raw.Length -ne $expectedLength){Stop-NC3B3C "v2 HandlerRVA record has unexpected trailing data for '$id'"}
        }
    }else{
        $expectedLength=$baseRecordLength
        if($raw.Length -ne $expectedLength){Stop-NC3B3C "Flags-0 record has unexpected trailing data for '$id'"}
        if([int]$manifest.schema_version -in @(2,3)){
            if([int]$record.handler_flags -ne 0 -or $null -ne $record.handler_symbol -or $null -ne $record.handler_rva -or $null -ne $record.handler_rva_offset){Stop-NC3B3C "Flags-0 record has handler metadata for '$id'"}
            if([int]$manifest.schema_version -eq 3 -and ($null -ne $record.handler_data_offset -or $null -ne $record.handler_data_size_bytes -or $null -ne $record.handler_data_sha256 -or $null -ne $record.handler_data_hex -or $null -ne $record.handler_scope_count)){Stop-NC3B3C "Flags-0 record has SHAR_EH_DATA_V1 metadata for '$id'"}
        }
    }
    $runtimeRecords.Add([pscustomobject]@{
        function_id=$id; symbol=[string]$record.symbol
        begin_rva=[UInt32]([UInt64]$text.Rva+$start)
        end_rva=[UInt32]([UInt64]$text.Rva+$end)
        unwind_sidecar_offset=[int]$recordOffset
        unwind_size_bytes=[int]$recordSize
        unwind_info_sha256=[string]$record.unwind_info_sha256
        handler_flags=$handlerFlags;handler_symbol=$handlerSymbol;handler_rva=$handlerRva
        handler_rva_offset=$(if($handlerFlags -eq 0){$null}else{$handlerRvaOffset})
        handler_data_offset=$(if($null -eq $handlerDataInfo){$null}else{$handlerRvaOffset+4})
        handler_data_size_bytes=$(if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.total_size_bytes})
        handler_data_sha256=$(if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.sha256})
        handler_scope_count=$(if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.scope_count})
    })
    $previousEnd=$end
    $first=$false
    $expectedSidecarOffset=[int]($recordOffset+$recordSize)
}
if($expectedSidecarOffset -ne $binary.Length) { Stop-NC3B3C 'UNWIND_INFO binary contains unreferenced trailing bytes' }

$pdataVirtualSize=[UInt64]($runtimeRecords.Count*12)
$xdataVirtualSize=[UInt64]$binary.Length
if($pdataVirtualSize -le 0 -or $xdataVirtualSize -le 0) { Stop-NC3B3C 'empty .pdata/.xdata output is not permitted for this nonleaf image' }
if($pdataVirtualSize -gt [UInt32]::MaxValue -or $xdataVirtualSize -gt [UInt32]::MaxValue) { Stop-NC3B3C 'section virtual size exceeds PE32+ 32-bit section limit' }
$pdataRawSize=Align-NC3B3C -Value $pdataVirtualSize -Alignment $fileAlignment
$xdataRawSize=Align-NC3B3C -Value $xdataVirtualSize -Alignment $fileAlignment
$lastSection=$sections[$sections.Count-1]
$previousVirtualEnd=[UInt64]0
$previousRawEnd=[UInt64]0
foreach($section in $sections) {
    $virtualEnd=[UInt64]($section.Rva+(Align-NC3B3C -Value $section.VirtualSize -Alignment $sectionAlignment))
    $rawEnd=[UInt64]($section.RawPointer+$section.RawSize)
    if($virtualEnd -gt $previousVirtualEnd) { $previousVirtualEnd=$virtualEnd }
    if($rawEnd -gt $previousRawEnd) { $previousRawEnd=$rawEnd }
}
$pdataRva=Align-NC3B3C -Value $previousVirtualEnd -Alignment $sectionAlignment
$xdataRva=[UInt64]($pdataRva+(Align-NC3B3C -Value $pdataVirtualSize -Alignment $sectionAlignment))
$pdataRawPointer=Align-NC3B3C -Value $previousRawEnd -Alignment $fileAlignment
$xdataRawPointer=[UInt64]($pdataRawPointer+$pdataRawSize)
$totalRawSize=[UInt64]($xdataRawPointer+$xdataRawSize)
$sizeOfImage=[UInt64]($xdataRva+(Align-NC3B3C -Value $xdataVirtualSize -Alignment $sectionAlignment))
if($totalRawSize -gt [Int32]::MaxValue -or $sizeOfImage -gt [UInt32]::MaxValue -or $xdataRva -gt [UInt32]::MaxValue) { Stop-NC3B3C 'final PE layout overflows supported file or RVA bounds' }

$pdataBytes=[byte[]]::new([int]$pdataVirtualSize)
$functionMap=[Collections.Generic.List[object]]::new()
for($i=0;$i -lt $runtimeRecords.Count;$i++) {
    $record=$runtimeRecords[$i]
    $unwindRva=[UInt64]($xdataRva+[UInt64]$record.unwind_sidecar_offset)
    if($unwindRva -gt [UInt32]::MaxValue) { Stop-NC3B3C "UNWIND_INFO RVA overflow for '$($record.function_id)'" }
    $offset=$i*12
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$record.begin_rva),0,$pdataBytes,$offset,4)
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$record.end_rva),0,$pdataBytes,$offset+4,4)
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$unwindRva),0,$pdataBytes,$offset+8,4)
    $functionMapEntry=[pscustomobject][ordered]@{
        function_id=$record.function_id; symbol=$record.symbol; kind='nonleaf'; runtime_function_index=$i
        begin_rva=[UInt32]$record.begin_rva; end_rva=[UInt32]$record.end_rva
        unwind_rva=[UInt32]$unwindRva; unwind_sidecar_offset=$record.unwind_sidecar_offset
        unwind_size_bytes=$record.unwind_size_bytes; unwind_sha256=$record.unwind_info_sha256
    }
    if([int]$manifest.schema_version -in @(2,3)){
        $functionMapEntry | Add-Member -NotePropertyName handler_flags -NotePropertyValue ([int]$record.handler_flags)
        $functionMapEntry | Add-Member -NotePropertyName handler_symbol -NotePropertyValue $record.handler_symbol
        $functionMapEntry | Add-Member -NotePropertyName handler_rva -NotePropertyValue $record.handler_rva
        $functionMapEntry | Add-Member -NotePropertyName handler_rva_offset -NotePropertyValue $record.handler_rva_offset
    }
    if([int]$manifest.schema_version -eq 3){
        $functionMapEntry | Add-Member -NotePropertyName handler_data_offset -NotePropertyValue $record.handler_data_offset
        $functionMapEntry | Add-Member -NotePropertyName handler_data_size_bytes -NotePropertyValue $record.handler_data_size_bytes
        $functionMapEntry | Add-Member -NotePropertyName handler_data_sha256 -NotePropertyValue $record.handler_data_sha256
        $functionMapEntry | Add-Member -NotePropertyName handler_scope_count -NotePropertyValue $record.handler_scope_count
    }
    $functionMap.Add($functionMapEntry)

}
$finalImage=[byte[]]::new([int]$totalRawSize)
[Buffer]::BlockCopy($image,0,$finalImage,0,$image.Length)
Copy-NC3B3CBytes -Destination $finalImage -DestinationOffset ([int]$pdataRawPointer) -Source $pdataBytes
Copy-NC3B3CBytes -Destination $finalImage -DestinationOffset ([int]$xdataRawPointer) -Source $binary
$newSectionCount=$sectionCount+2
Write-NC3B3CU16 -Bytes $finalImage -Offset ($pe+6) -Value ([UInt16]$newSectionCount)
$initializedData=[UInt64](Read-NC3B3CU32 -Bytes $finalImage -Offset ($optional+8))
$newInitializedData=[UInt64]($initializedData+$pdataRawSize+$xdataRawSize)
if($newInitializedData -gt [UInt32]::MaxValue) { Stop-NC3B3C 'SizeOfInitializedData overflow' }
Write-NC3B3CU32 -Bytes $finalImage -Offset ($optional+8) -Value ([UInt32]$newInitializedData)
Write-NC3B3CU32 -Bytes $finalImage -Offset ($optional+56) -Value ([UInt32]$sizeOfImage)
$exceptionDirectoryOffset=$optional+112+(3*8)
Write-NC3B3CU32 -Bytes $finalImage -Offset $exceptionDirectoryOffset -Value ([UInt32]$pdataRva)
Write-NC3B3CU32 -Bytes $finalImage -Offset ($exceptionDirectoryOffset+4) -Value ([UInt32]$pdataVirtualSize)
$pdataHeader=$sectionTable+($sectionCount*40)
$xdataHeader=$sectionTable+(($sectionCount+1)*40)
Set-NC3B3CSectionHeader -Bytes $finalImage -Header $pdataHeader -Name '.pdata' -VirtualSize ([UInt32]$pdataVirtualSize) -Rva ([UInt32]$pdataRva) -RawSize ([UInt32]$pdataRawSize) -RawPointer ([UInt32]$pdataRawPointer)
Set-NC3B3CSectionHeader -Bytes $finalImage -Header $xdataHeader -Name '.xdata' -VirtualSize ([UInt32]$xdataVirtualSize) -Rva ([UInt32]$xdataRva) -RawSize ([UInt32]$xdataRawSize) -RawPointer ([UInt32]$xdataRawPointer)

if([UInt32](Read-NC3B3CU32 -Bytes $finalImage -Offset ($optional+152)) -ne [UInt32](Read-NC3B3CU32 -Bytes $image -Offset ($optional+152)) -or
   [UInt32](Read-NC3B3CU32 -Bytes $finalImage -Offset ($optional+156)) -ne [UInt32](Read-NC3B3CU32 -Bytes $image -Offset ($optional+156))) {
    Stop-NC3B3C 'base relocation directory index 5 changed during exception integration'
}
foreach($directoryIndex in @(0,1,5,12)) {
    $directoryOffset=$optional+112+($directoryIndex*8)
    for($byteIndex=0;$byteIndex -lt 8;$byteIndex++) {
        if($finalImage[$directoryOffset+$byteIndex] -ne $image[$directoryOffset+$byteIndex]) { Stop-NC3B3C "legacy PE data directory $directoryIndex changed unexpectedly" }
    }
}
for($i=0;$i -lt $image.Length;$i++) {
    if(($i -ge ($pe+6) -and $i -lt ($pe+8)) -or
       ($i -ge ($optional+8) -and $i -lt ($optional+12)) -or
       ($i -ge ($optional+56) -and $i -lt ($optional+60)) -or
       ($i -ge $exceptionDirectoryOffset -and $i -lt ($exceptionDirectoryOffset+8)) -or
       ($i -ge $pdataHeader -and $i -lt ($pdataHeader+40)) -or
       ($i -ge $xdataHeader -and $i -lt ($xdataHeader+40))) { continue }
    if($finalImage[$i] -ne $image[$i]) { Stop-NC3B3C "legacy image byte changed unexpectedly at file offset 0x$('{0:X}' -f $i)" }
}

$peDigest=Get-NC3B3CSha256 -Bytes $finalImage
$pdataDigest=Get-NC3B3CSha256 -Bytes $pdataBytes
$xdataDigest=Get-NC3B3CSha256 -Bytes $binary
$linkMap=[pscustomobject][ordered]@{
    schema_version=[int]$manifest.schema_version
    machine='AMD64'
    image_kind=$imageKind
    source_commit=$ledgerHead
    pe_sha256=$peDigest
    text_section=[pscustomobject]@{rva=[UInt32]$text.Rva;virtual_size=[UInt32]$text.VirtualSize;raw_pointer=[UInt32]$text.RawPointer;raw_size=[UInt32]$text.RawSize;characteristics=[UInt32]$text.Characteristics}
    pdata_section=[pscustomobject]@{rva=[UInt32]$pdataRva;virtual_size=[UInt32]$pdataVirtualSize;raw_pointer=[UInt32]$pdataRawPointer;raw_size=[UInt32]$pdataRawSize;characteristics=[UInt32]0x40000040;sha256=$pdataDigest}
    xdata_section=[pscustomobject]@{rva=[UInt32]$xdataRva;virtual_size=[UInt32]$xdataVirtualSize;raw_pointer=[UInt32]$xdataRawPointer;raw_size=[UInt32]$xdataRawSize;characteristics=[UInt32]0x40000040;sha256=$xdataDigest}
    exception_directory=[pscustomobject]@{rva=[UInt32]$pdataRva;size=[UInt32]$pdataVirtualSize;record_count=[int]$runtimeRecords.Count}
    legacy_imports_preserved=$true
    legacy_exports_preserved=$true
    runtime_function_table_sha256=$pdataDigest
    unwind_payload_sha256=$xdataDigest
    functions=$functionMap.ToArray()
}
if([int]$manifest.schema_version -eq 2){
    $linkMap | Add-Member -NotePropertyName handler_data_profile -NotePropertyValue 'PENDING_NC3B4B2'
    $linkMap | Add-Member -NotePropertyName native_dispatch_enabled -NotePropertyValue $false
}
if([int]$manifest.schema_version -eq 3){
    $linkMap | Add-Member -NotePropertyName handler_data_profile -NotePropertyValue 'SHAR_EH_DATA_V1'
    $linkMap | Add-Member -NotePropertyName native_dispatch_enabled -NotePropertyValue $false
    $linkMap | Add-Member -NotePropertyName scope_map_sha256 -NotePropertyValue ([string]$manifest.scope_map_sha256)
    $linkMap | Add-Member -NotePropertyName scope_map_size_bytes -NotePropertyValue ([int]$manifest.scope_map_size_bytes)
}
$linkMapJson=$linkMap|ConvertTo-Json -Depth 16
$tempImage=$imagePathFull+'.nc3b3c.tmp'
$tempMap=$linkMapPathFull+'.tmp'
$verifierPath=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouPEVerify.ps1'))
try {
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($tempImage))|Out-Null
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($tempMap))|Out-Null
    [IO.File]::WriteAllBytes($tempImage,$finalImage)
    if(-not (Test-Path -LiteralPath $verifierPath -PathType Leaf)) { Stop-NC3B3C 'existing PE verifier is missing' }
    if($imageKind -ceq 'DynamicLibrary' -and $AllowNativeSehCatchTransferImportTest) { & $verifierPath -Path $tempImage -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest }
    elseif($imageKind -ceq 'DynamicLibrary' -and $AllowNativeSehRaiseExceptionTestImport) { & $verifierPath -Path $tempImage -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport }
    elseif($imageKind -ceq 'DynamicLibrary') { & $verifierPath -Path $tempImage -ImageKind DynamicLibrary }
    else { & $verifierPath -Path $tempImage -ImageKind Executable }
    [IO.File]::WriteAllText($tempMap,$linkMapJson,[Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tempImage -Destination $imagePathFull -Force
    Move-Item -LiteralPath $tempMap -Destination $linkMapPathFull -Force
} catch {
    foreach($temp in @($tempImage,$tempMap)) { if(Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue } }
    throw
}
Write-Host ("NC.3B.3C PE exception integration: PASS; kind={0}; runtime_functions={1}; pdata={2} bytes; xdata={3} bytes; PE_SHA256={4}" -f $imageKind,$runtimeRecords.Count,$pdataVirtualSize,$xdataVirtualSize,$peDigest)
Write-Host "NC.3B.3C link map: $linkMapPathFull"
