[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $BinaryPath,
    [Parameter(Mandatory = $true)][string] $ManifestPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$handlerDataModule=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Stage0\NC3B4B2HandlerData.ps1'))
if(-not (Test-Path -LiteralPath $handlerDataModule -PathType Leaf)){throw 'NC.3B.4B.2 HandlerData parser module is missing'}
. $handlerDataModule

function Stop-Verify { param([string]$Message) throw "NC.3B.3B independent UNWIND_INFO verifier: $Message" }
function Get-Hash {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-Bytes {
    param([byte[]]$Bytes,[int]$Start,[int]$Length)
    if($Start -lt 0 -or $Length -lt 0 -or ($Start+$Length) -gt $Bytes.Length) { Stop-Verify "slice outside binary: $Start+$Length" }
    $slice=[byte[]]::new($Length)
    if($Length -gt 0) { [Buffer]::BlockCopy($Bytes,$Start,$slice,0,$Length) }
    return ,$slice
}
function Get-RegisterName {
    param([int]$Code)
    switch($Code) {
        3 {'RBX'} 5 {'RBP'} 6 {'RSI'} 7 {'RDI'} 12 {'R12'} 13 {'R13'} 14 {'R14'} 15 {'R15'}
        default { Stop-Verify "nonvolatile opcode uses invalid register code $Code" }
    }
}
function Decode-OneRecord {
    param([byte[]]$Bytes,[int]$Offset,[int]$Length,[int]$ManifestVersion)
    if($Length -lt 4 -or ($Length % 4) -ne 0) { Stop-Verify "record at $Offset is not a DWORD-sized UNWIND_INFO record" }
    $record=Get-Bytes -Bytes $Bytes -Start $Offset -Length $Length
    $version=[int]($record[0] -band 0x07)
    $flags=[int]($record[0] -shr 3)
    if($version -ne 1 -or $flags -gt 3) { Stop-Verify "record at $Offset has unsupported version/flags ($version/$flags); CHAININFO is not enabled" }
    $prolog=[int]$record[1]
    $count=[int]$record[2]
    $frameRegister=[int]($record[3] -band 0x0F)
    $frameOffset=[int]($record[3] -shr 4)
    if($prolog -lt 1 -or $frameRegister -ne 5 -or $frameOffset -ne 15) { Stop-Verify "record at $Offset has invalid prologue or frame-register header" }
    $paddedCount=$count + ($count % 2)
    $handlerRvaOffset=4+(2*$paddedCount)
    $baseLength=4+(2*$paddedCount)+$(if($flags -ne 0){4}else{0})
    if($Length -lt $baseLength) { Stop-Verify "record at $Offset is truncated before the HandlerRVA extent" }
    $handlerRva=$null;$handlerDataInfo=$null
    if($flags -ne 0){
        $handlerRva=[UInt32][BitConverter]::ToUInt32($record,$handlerRvaOffset)
        if($handlerRva -eq 0){Stop-Verify "record at $Offset has a zero HandlerRVA"}
        if($ManifestVersion -eq 3){
            $handlerDataOffset=$handlerRvaOffset+4
            try{
                $handlerDataInfo=Read-SHAR-EH-DATA-V1 -Bytes $record -Offset $handlerDataOffset -AvailableLength ($record.Length-$handlerDataOffset) -ExpectedFunctionBeginRva ([UInt32]$script:scopeOwnerBeginRva) -ExpectedFunctionEndRva ([UInt32]$script:scopeOwnerEndRva) -TextRva ([UInt32]$script:scopeTextRva) -TextSize ([UInt64]$script:scopeTextSize)
            }catch{Stop-Verify "record at $Offset has malformed SHAR_EH_DATA_V1: $($_.Exception.Message)"}
            $requiredLength=$handlerDataOffset+$handlerDataInfo.total_size_bytes
        }else{$requiredLength=$baseLength}
    }else{$requiredLength=$baseLength}
    if($Length -ne $requiredLength) { Stop-Verify "record at $Offset length does not equal its HandlerData extent" }
    $ops=[Collections.Generic.List[object]]::new()
    $slots=[Collections.Generic.List[string]]::new()
    $slotIndex=0
    $lastOffset=256
    while($slotIndex -lt $count) {
        $position=4+(2*$slotIndex)
        $word=[int][BitConverter]::ToUInt16($record,$position)
        $codeOffset=$word -band 0xFF
        $opByte=($word -shr 8) -band 0xFF
        $op=$opByte -band 0x0F
        $opInfo=($opByte -shr 4) -band 0x0F
        if($codeOffset -lt 1 -or $codeOffset -gt $prolog -or $codeOffset -ge $lastOffset) {
            Stop-Verify "CodeOffset order/range violation in record at $Offset slot $slotIndex"
        }
        $lastOffset=$codeOffset
        $register=$null
        $stackOffset=$null
        $operandSlots=0
        $opcode=''
        switch($op) {
            0 {
                $opcode='UWOP_PUSH_NONVOL'
                $register=$opInfo
                $null=Get-RegisterName -Code $register
            }
            1 {
                $opcode='UWOP_ALLOC_LARGE'
                if($opInfo -eq 0) {
                    $operandSlots=1
                    if(($slotIndex+1) -ge $count) { Stop-Verify 'truncated ALLOC_LARGE opinfo=0 operand' }
                    $units=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+1)))
                    $stackOffset=[UInt64]($units*8)
                } elseif($opInfo -eq 1) {
                    $operandSlots=2
                    if(($slotIndex+2) -ge $count) { Stop-Verify 'truncated ALLOC_LARGE opinfo=1 operand' }
                    $lo=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+1)))
                    $hi=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+2)))
                    $stackOffset=($hi -shl 16) -bor $lo
                } else { Stop-Verify "reserved ALLOC_LARGE OpInfo $opInfo" }
                if($stackOffset -le 128 -or ($stackOffset % 8) -ne 0) { Stop-Verify 'decoded ALLOC_LARGE size is invalid' }
            }
            2 {
                $opcode='UWOP_ALLOC_SMALL'
                $stackOffset=[int](($opInfo+1)*8)
            }
            3 {
                $opcode='UWOP_SET_FPREG'
                if($opInfo -ne 0) { Stop-Verify 'SET_FPREG OpInfo must be zero' }
                # SET_FPREG carries no register operand; the frame register is in header byte 3.
            }
            4 {
                $opcode='UWOP_SAVE_NONVOL'
                $register=$opInfo
                $null=Get-RegisterName -Code $register
                $operandSlots=1
                if(($slotIndex+1) -ge $count) { Stop-Verify 'truncated SAVE_NONVOL operand' }
                $units=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+1)))
                $stackOffset=[UInt64]($units*8)
            }
            5 {
                $opcode='UWOP_SAVE_NONVOL_FAR'
                $register=$opInfo
                $null=Get-RegisterName -Code $register
                $operandSlots=2
                if(($slotIndex+2) -ge $count) { Stop-Verify 'truncated SAVE_NONVOL_FAR operand' }
                $lo=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+1)))
                $hi=[UInt64][BitConverter]::ToUInt16($record,4+(2*($slotIndex+2)))
                $stackOffset=($hi -shl 16) -bor $lo
            }
            default { Stop-Verify "unsupported UnwindOp $op" }
        }
        for($k=0;$k -le $operandSlots;$k++) {
            $slots.Add(('{0:X4}' -f [BitConverter]::ToUInt16($record,4+(2*($slotIndex+$k)))))
        }
        $ops.Add([pscustomobject]@{
            opcode=$opcode
            code_offset=$codeOffset
            register=$register
            stack_offset=$stackOffset
            operand_slots=$operandSlots
        })
        $slotIndex += 1+$operandSlots
    }
    if(($count % 2) -ne 0) {
        $padding=[BitConverter]::ToUInt16($record,4+(2*$count))
        if($padding -ne 0) { Stop-Verify "record at $Offset has nonzero alignment padding" }
    }
    return [pscustomobject]@{
        version=$version
        flags=$flags
        size_of_prolog=$prolog
        count_of_codes=$count
        frame_register=$frameRegister
        frame_offset=$frameOffset
        handler_rva_offset=if($flags -eq 0){$null}else{$handlerRvaOffset}
        handler_rva=$handlerRva
        handler_data_offset=if($null -eq $handlerDataInfo){$null}else{$handlerRvaOffset+4}
        handler_data_size_bytes=if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.total_size_bytes}
        handler_data_sha256=if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.sha256}
        handler_data_bytes=if($null -eq $handlerDataInfo){$null}else{[byte[]]$handlerDataInfo.bytes}
        handler_scope_count=if($null -eq $handlerDataInfo){$null}else{$handlerDataInfo.scope_count}
        operations=$ops.ToArray()
        slots_hex=$slots -join ' '
        record=$record
    }
}

if(-not (Test-Path -LiteralPath $BinaryPath -PathType Leaf)) { Stop-Verify "binary not found: $BinaryPath" }
if(-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) { Stop-Verify "manifest not found: $ManifestPath" }
$binary=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath($BinaryPath))
$manifest=Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
$manifestVersion=[int]$manifest.schema_version
if($manifestVersion -eq 1){
    if([string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO'){Stop-Verify 'unsupported v1 manifest profile'}
}elseif($manifestVersion -eq 2){
    if([string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_HANDLER_EXTENSION' -or [string]$manifest.handler_data_profile -cne 'PENDING_NC3B4B2' -or [bool]$manifest.native_dispatch_enabled -or [string]$manifest.handler_map_sha256 -notmatch '^[a-f0-9]{64}$'){
        Stop-Verify 'invalid handler manifest profile or premature dispatch enablement'
    }
}elseif($manifestVersion -eq 3){
    if([string]$manifest.encoder_profile -cne 'AMD64_UNWIND_INFO_V1_HANDLER_DATA_V1' -or [string]$manifest.handler_data_profile -cne 'SHAR_EH_DATA_V1' -or [bool]$manifest.native_dispatch_enabled -or [string]$manifest.handler_map_sha256 -notmatch '^[a-f0-9]{64}$' -or [string]$manifest.scope_map_sha256 -notmatch '^[a-f0-9]{64}$' -or [int]$manifest.scope_map_size_bytes -lt 1 -or [int]$manifest.scope_map_size_bytes -gt 1048576 -or [UInt32]$manifest.text_rva -eq 0){
        Stop-Verify 'invalid v3 SHAR_EH_DATA_V1 manifest profile or dispatch enablement'
    }
}else{Stop-Verify "unsupported manifest schema version $manifestVersion"}
if([string]$manifest.source_commit -notmatch '^[a-f0-9]{40}$' -or [string]$manifest.text_sha256 -notmatch '^[a-f0-9]{64}$') { Stop-Verify 'manifest source/text digest is malformed' }
if([string]$manifest.binary_sha256 -cne (Get-Hash -Bytes $binary)) { Stop-Verify 'binary sidecar digest does not match manifest' }
if([int]$manifest.binary_size_bytes -ne $binary.Length) { Stop-Verify 'binary sidecar size does not match manifest' }
if(-not [bool]$manifest.records_dword_aligned -or [bool]$manifest.pe_exception_directory_emitted -or [bool]$manifest.pe_pdata_emitted -or [bool]$manifest.pe_xdata_emitted) {
    Stop-Verify 'manifest claims invalid alignment or premature PE exception-directory integration'
}
$records=@($manifest.records)
if($records.Count -ne [int]$manifest.record_count -or $records.Count -lt 1) { Stop-Verify 'manifest record count mismatch or empty record set' }
$cursor=0
$previousCodeStart=-1
foreach($item in $records) {
    if([int]$item.sidecar_offset -ne $cursor) { Stop-Verify "record $($item.function_id) sidecar offset is not contiguous" }
    if([int]$item.code_start_offset -lt $previousCodeStart -or [int]$item.code_end_offset -le [int]$item.code_start_offset) {
        Stop-Verify "record $($item.function_id) code-range ordering is invalid"
    }
    $previousCodeStart=[int]$item.code_start_offset
    $length=[int]$item.record_size_bytes
    if($manifestVersion -eq 3){
        $expectedOwnerBegin=[UInt64]$manifest.text_rva+[UInt64]$item.code_start_offset
        $expectedOwnerEnd=[UInt64]$manifest.text_rva+[UInt64]$item.code_end_offset
        if($expectedOwnerBegin -gt [UInt32]::MaxValue -or $expectedOwnerEnd -gt [UInt32]::MaxValue -or [UInt32]$item.function_begin_rva -ne [UInt32]$expectedOwnerBegin -or [UInt32]$item.function_end_rva -ne [UInt32]$expectedOwnerEnd){
            Stop-Verify "manifest owning RVA range mismatch for $($item.function_id)"
        }
        $script:scopeOwnerBeginRva=[UInt32]$item.function_begin_rva
        $script:scopeOwnerEndRva=[UInt32]$item.function_end_rva
        $script:scopeTextRva=[UInt32]$manifest.text_rva
        $script:scopeTextSize=[UInt64]$manifest.text_size_bytes
    }else{
        $script:scopeOwnerBeginRva=[UInt32]0
        $script:scopeOwnerEndRva=[UInt32]0
        $script:scopeTextRva=[UInt32]0
        $script:scopeTextSize=[UInt64]0
    }
    $decoded=Decode-OneRecord -Bytes $binary -Offset $cursor -Length $length -ManifestVersion $manifestVersion
    if($manifestVersion -eq 1 -and $decoded.flags -ne 0){Stop-Verify 'v1 manifest cannot describe nonzero handler flags'}
    if($manifestVersion -eq 2){
        if([int]$item.handler_flags -ne $decoded.flags){Stop-Verify "handler flags mismatch for $($item.function_id)"}
        if($decoded.flags -eq 0){
            if($null -ne $item.handler_symbol -or $null -ne $item.handler_rva -or $null -ne $item.handler_rva_offset){Stop-Verify "Flags-0 handler metadata mismatch for $($item.function_id)"}
        }elseif([string]::IsNullOrWhiteSpace([string]$item.handler_symbol) -or [UInt32]$item.handler_rva -ne [UInt32]$decoded.handler_rva -or [int]$item.handler_rva_offset -ne [int]$decoded.handler_rva_offset){
            Stop-Verify "handler symbol/RVA/offset mismatch for $($item.function_id)"
        }
    }
    if($manifestVersion -eq 3){
        if([int]$item.handler_flags -ne $decoded.flags){Stop-Verify "handler flags mismatch for $($item.function_id)"}
        if($decoded.flags -eq 0){
            if($null -ne $item.handler_symbol -or $null -ne $item.handler_rva -or $null -ne $item.handler_rva_offset -or
               $null -ne $item.handler_data_offset -or $null -ne $item.handler_data_size_bytes -or $null -ne $item.handler_data_sha256 -or $null -ne $item.handler_data_hex -or $null -ne $item.handler_scope_count){
                Stop-Verify "Flags-0 record carries handler or SHAR_EH_DATA_V1 metadata for $($item.function_id)"
            }
        }else{
            if([string]::IsNullOrWhiteSpace([string]$item.handler_symbol) -or [UInt32]$item.handler_rva -ne [UInt32]$decoded.handler_rva -or [int]$item.handler_rva_offset -ne [int]$decoded.handler_rva_offset){
                Stop-Verify "handler symbol/RVA/offset mismatch for $($item.function_id)"
            }
            if([int]$item.handler_data_offset -ne $decoded.handler_data_offset -or [int]$item.handler_data_size_bytes -ne $decoded.handler_data_size_bytes -or [string]$item.handler_data_sha256 -cne $decoded.handler_data_sha256 -or [int]$item.handler_scope_count -ne $decoded.handler_scope_count){
                Stop-Verify "HandlerData manifest size/digest/offset/scope-count mismatch for $($item.function_id)"
            }
            $actualDataHex=([BitConverter]::ToString($decoded.handler_data_bytes)).Replace('-','').ToLowerInvariant()
            if([string]$item.handler_data_hex -cne $actualDataHex){Stop-Verify "HandlerData hex mismatch for $($item.function_id)"}
        }
    }
    $slice=[byte[]]$decoded.record
    if([string]$item.unwind_info_sha256 -cne (Get-Hash -Bytes $slice)) { Stop-Verify "record digest mismatch for $($item.function_id)" }
    $hex=([BitConverter]::ToString($slice)).Replace('-','').ToLowerInvariant()
    if([string]$item.unwind_info_hex -cne $hex) { Stop-Verify "record hex mismatch for $($item.function_id)" }
    if([int]$item.count_of_codes -ne $decoded.count_of_codes -or [int]$item.prologue_size -ne $decoded.size_of_prolog) {
        Stop-Verify "header/manifest field mismatch for $($item.function_id)"
    }
    if([int]$item.frame_register -ne $decoded.frame_register -or [int]$item.frame_offset -ne $decoded.frame_offset) {
        Stop-Verify "frame-register/offset mismatch for $($item.function_id)"
    }
    $expectedOps=@($item.operation_records)
    if($expectedOps.Count -ne $decoded.operations.Count) { Stop-Verify "decoded operation count mismatch for $($item.function_id)" }
    for($i=0;$i -lt $expectedOps.Count;$i++) {
        $a=$expectedOps[$i]; $b=$decoded.operations[$i]
        if([string]$a.opcode -cne [string]$b.opcode -or [int]$a.code_offset -ne [int]$b.code_offset -or
            (($null -eq $a.register) -ne ($null -eq $b.register)) -or
            ($null -ne $a.register -and [int]$a.register -ne [int]$b.register) -or
            (($null -eq $a.stack_offset) -ne ($null -eq $b.stack_offset)) -or
            ($null -ne $a.stack_offset -and [UInt64]$a.stack_offset -ne [UInt64]$b.stack_offset) -or
            [int]$a.operand_slots -ne [int]$b.operand_slots) {
            Stop-Verify "decoded operation mismatch for $($item.function_id) at index $i"
        }
    }
    $cursor += $length
}
if($cursor -ne $binary.Length) { Stop-Verify 'unreferenced or trailing bytes remain in the binary sidecar' }
Write-Host ("NC.3B.3B independent UNWIND_INFO verifier: PASS; records={0}; bytes={1}; sha256={2}" -f $records.Count,$binary.Length,$manifest.binary_sha256)
