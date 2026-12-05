Set-StrictMode -Version Latest

function Read-C3U16 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[Parameter(Mandatory=$true)][int]$Offset)
    if($Offset -lt 0 -or [UInt64]$Offset + 2 -gt [UInt64]$Bytes.Length){throw "C3.1 U16 read out of bounds at $Offset."}
    return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-C3U32 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[Parameter(Mandatory=$true)][int]$Offset)
    if($Offset -lt 0 -or [UInt64]$Offset + 4 -gt [UInt64]$Bytes.Length){throw "C3.1 U32 read out of bounds at $Offset."}
    return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-C3U64 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[Parameter(Mandatory=$true)][int]$Offset)
    if($Offset -lt 0 -or [UInt64]$Offset + 8 -gt [UInt64]$Bytes.Length){throw "C3.1 U64 read out of bounds at $Offset."}
    return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)
}

function ConvertFrom-C3SharEhDataV1 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][byte[]]$Bytes,
        [Parameter(Mandatory=$true)][UInt32]$ExpectedFunctionBeginRva,
        [Parameter(Mandatory=$true)][UInt32]$ExpectedFunctionEndRva,
        [Parameter(Mandatory=$true)][UInt32]$TextRva,
        [Parameter(Mandatory=$true)][UInt64]$TextSize,
        [int]$Offset = 0,
        [int]$Length = -1
    )
    if($Offset -lt 0 -or $Offset -gt $Bytes.Length){throw 'C3.1 HandlerData offset is outside the supplied byte range.'}
    if($Length -lt 0){$Length=$Bytes.Length-$Offset}
    if($Length -lt 32 -or [UInt64]$Offset+[UInt64]$Length -gt [UInt64]$Bytes.Length){throw 'C3.1 HandlerData extent is truncated or out of bounds.'}
    $magic=Read-C3U32 $Bytes $Offset
    $version=Read-C3U16 $Bytes ($Offset+4)
    $headerSize=Read-C3U16 $Bytes ($Offset+6)
    $totalSize=Read-C3U32 $Bytes ($Offset+8)
    $scopeCount=Read-C3U32 $Bytes ($Offset+12)
    $entrySize=Read-C3U16 $Bytes ($Offset+16)
    $flags=Read-C3U16 $Bytes ($Offset+18)
    $functionBegin=Read-C3U32 $Bytes ($Offset+20)
    $functionEnd=Read-C3U32 $Bytes ($Offset+24)
    $reserved=Read-C3U32 $Bytes ($Offset+28)
    if($magic -ne [UInt32]0x48454853){throw 'C3.1 HandlerData magic is not SHEH.'}
    if($version -ne 1 -or $headerSize -ne 32 -or $entrySize -ne 32){throw 'C3.1 HandlerData version/header/entry size is unsupported.'}
    if($flags -ne 0 -or $reserved -ne 0){throw 'C3.1 HandlerData flags or reserved word are nonzero.'}
    if($scopeCount -gt 4096){throw 'C3.1 scope count exceeds 4096.'}
    $computedSize=[UInt64]32+([UInt64]$scopeCount*32)
    if($computedSize -gt 1048576 -or $totalSize -ne $computedSize -or $totalSize -ne $Length){
        throw 'C3.1 HandlerData total extent is not exact or exceeds its bounded schema.'
    }
    if($functionBegin -ne $ExpectedFunctionBeginRva -or $functionEnd -ne $ExpectedFunctionEndRva -or $functionBegin -ge $functionEnd){
        throw 'C3.1 HandlerData owner range differs from the active RUNTIME_FUNCTION.'
    }
    $textEnd=[UInt64]$TextRva+$TextSize
    if($textEnd -gt [UInt32]::MaxValue){throw 'C3.1 .text RVA extent overflows the PE32 RVA domain.'}
    $scopes=[Collections.Generic.List[object]]::new()
    $siblingOrders=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt [int]$scopeCount;$i++){
        $p=$Offset+32+($i*32)
        $begin=Read-C3U32 $Bytes $p
        $end=Read-C3U32 $Bytes ($p+4)
        $handlerBegin=Read-C3U32 $Bytes ($p+8)
        $handlerEnd=Read-C3U32 $Bytes ($p+12)
        $filter=Read-C3U32 $Bytes ($p+16)
        $parent=Read-C3U32 $Bytes ($p+20)
        $kind=Read-C3U16 $Bytes ($p+24)
        $scopeFlags=Read-C3U16 $Bytes ($p+26)
        $depth=Read-C3U16 $Bytes ($p+28)
        $order=Read-C3U16 $Bytes ($p+30)
        if($begin -lt $functionBegin -or $begin -ge $end -or $end -gt $functionEnd){throw "C3.1 scope $i has an empty or out-of-owner protected interval."}
        if($handlerBegin -lt $TextRva -or $handlerBegin -ge $handlerEnd -or [UInt64]$handlerEnd -gt $textEnd){
            throw "C3.1 scope $i handler interval is outside executable .text."
        }
        if($filter -ne 0){throw "C3.1 scope $i uses an unsupported nonzero filter RVA."}
        if($kind -notin @(1,2) -or $scopeFlags -ne 0){throw "C3.1 scope $i has an unsupported kind or flags."}
        if($kind -eq 2 -and $filter -ne 0){throw "C3.1 cleanup scope $i carries a filter."}
        if($parent -eq [UInt32]::MaxValue){
            if($depth -ne 0){throw "C3.1 root scope $i must have lexical depth zero."}
        }else{
            if([UInt64]$parent -ge [UInt64]$i){throw "C3.1 scope $i parent index must precede the child."}
            $parentScope=$scopes[[int]$parent]
            if([UInt64]$parentScope.protected_begin_rva -gt [UInt64]$begin -or
               [UInt64]$parentScope.protected_end_rva -lt [UInt64]$end -or
               ([UInt64]$parentScope.protected_begin_rva -eq [UInt64]$begin -and [UInt64]$parentScope.protected_end_rva -eq [UInt64]$end)){
                throw "C3.1 scope $i is not strictly contained by its declared parent."
            }
            if([UInt64]$depth -ne ([UInt64]$parentScope.lexical_depth+1)){throw "C3.1 scope $i lexical depth is not parent depth plus one."}
        }
        $siblingKey=('{0}:{1}' -f $parent,$order)
        if(-not $siblingOrders.Add($siblingKey)){throw "C3.1 duplicate sibling Order $order under parent $parent."}
        $scopes.Add([pscustomobject]@{
            scope_index=$i
            protected_begin_rva=$begin
            protected_end_rva=$end
            handler_begin_rva=$handlerBegin
            handler_end_rva=$handlerEnd
            filter_rva=$filter
            parent_scope_index=$parent
            kind=$kind
            flags=$scopeFlags
            lexical_depth=$depth
            order=$order
        })
    }
    $slice=[byte[]]::new([int]$totalSize)
    [Buffer]::BlockCopy($Bytes,$Offset,$slice,0,[int]$totalSize)
    return [pscustomobject]@{
        schema_version=1
        total_size_bytes=[int]$totalSize
        scope_count=[int]$scopeCount
        function_begin_rva=$functionBegin
        function_end_rva=$functionEnd
        sha256=([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($slice))).Replace('-','').ToLowerInvariant()
        bytes=$slice
        scopes=@($scopes.ToArray())
    }
}

function Select-C3CatchScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$HandlerData,
        [Parameter(Mandatory=$true)][UInt32]$ControlPcRva,
        [Parameter(Mandatory=$true)][UInt64]$EstablisherFrame
    )
    if($EstablisherFrame -eq 0){throw 'C3.1 active EstablisherFrame is null.'}
    if($ControlPcRva -lt $HandlerData.function_begin_rva -or $ControlPcRva -ge $HandlerData.function_end_rva){
        throw 'C3.1 ControlPc is outside the current owner RUNTIME_FUNCTION.'
    }
    $eligible=@($HandlerData.scopes|Where-Object {
        $_.kind -eq 1 -and $_.filter_rva -eq 0 -and
        $ControlPcRva -ge $_.protected_begin_rva -and $ControlPcRva -lt $_.protected_end_rva
    })
    if($eligible.Count -eq 0){
        return [pscustomobject]@{
            decision='NO_CANDIDATE'
            selected_scope_index=$null
            selected_handler_begin_rva=$null
            selected_handler_end_rva=$null
            target_frame_candidate_hex=$null
            eligible_scope_indices=@()
            tie_break='NONE'
        }
    }
    $maxDepth=($eligible|Measure-Object -Property lexical_depth -Maximum).Maximum
    $deepest=@($eligible|Where-Object {$_.lexical_depth -eq $maxDepth})
    if($deepest.Count -gt 1){
        $parentSet=@($deepest|ForEach-Object {[UInt32]$_.parent_scope_index}|Sort-Object -Unique)
        if($parentSet.Count -ne 1){throw 'C3.1 same-depth candidates belong to different lexical parents; selection is ambiguous.'}
        $deepest=@($deepest|Sort-Object -Property order,scope_index)
        $tieBreak='LOWEST_SIBLING_ORDER'
    }else{
        $tieBreak='DEEPEST_LEXICAL_SCOPE'
    }
    $selected=$deepest[0]
    return [pscustomobject]@{
        decision='CANDIDATE_SELECTED'
        selected_scope_index=[int]$selected.scope_index
        selected_handler_begin_rva=[UInt32]$selected.handler_begin_rva
        selected_handler_end_rva=[UInt32]$selected.handler_end_rva
        target_frame_candidate_hex=('0x{0:X16}' -f $EstablisherFrame)
        eligible_scope_indices=@($eligible|Sort-Object scope_index|ForEach-Object {[int]$_.scope_index})
        tie_break=$tieBreak
    }
}

function Assert-C3HandlerOwner {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]$Scope,
        [Parameter(Mandatory=$true)][object[]]$LedgerFunctions,
        [Parameter(Mandatory=$true)][UInt32]$TextRva,
        [Parameter(Mandatory=$true)][object[]]$RuntimeFunctions,
        [Parameter(Mandatory=$true)][UInt32]$TextCharacteristics
    )
    $imageScnMemExecute=[UInt32]::Parse('20000000',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
    $imageScnMemRead=[UInt32]::Parse('40000000',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
    $imageScnMemWrite=[UInt32]::Parse('80000000',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
    if(($TextCharacteristics -band $imageScnMemExecute) -eq [UInt32]0 -or
       ($TextCharacteristics -band $imageScnMemRead) -eq [UInt32]0 -or
       ($TextCharacteristics -band $imageScnMemWrite) -ne [UInt32]0){
        throw 'C3.1 candidate target .text is not readable/executable/non-writable.'
    }
    $matches=[Collections.Generic.List[object]]::new()
    foreach($fn in $LedgerFunctions){
        $begin=[UInt64]$TextRva+[UInt64]$fn.code_start_offset
        $end=[UInt64]$TextRva+[UInt64]$fn.code_end_offset
        if($begin -gt [UInt32]::MaxValue -or $end -gt [UInt32]::MaxValue){throw 'C3.1 ledger owner RVA arithmetic overflowed.'}
        if($begin -eq [UInt64]$Scope.handler_begin_rva -and $end -eq [UInt64]$Scope.handler_end_rva){
            $matches.Add($fn)
        }
    }
    if($matches.Count -ne 1){throw 'C3.1 HandlerBegin/End do not identify exactly one compiler ownership-ledger function.'}
    $runtime=@($RuntimeFunctions|Where-Object {
        [UInt64]$_.begin_rva -eq [UInt64]$Scope.handler_begin_rva -and
        [UInt64]$_.end_rva -eq [UInt64]$Scope.handler_end_rva
    })
    if($runtime.Count -ne 1){throw 'C3.1 candidate handler is not exactly one .pdata RUNTIME_FUNCTION range.'}
    return [pscustomobject]@{
        symbol=[string]$matches[0].symbol
        function_id=[string]$matches[0].function_id
        handler_begin_rva=[UInt32]$Scope.handler_begin_rva
        handler_end_rva=[UInt32]$Scope.handler_end_rva
        ownership_match_count=$matches.Count
        runtime_function_match_count=$runtime.Count
    }
}

Export-ModuleMember -Function ConvertFrom-C3SharEhDataV1,Select-C3CatchScope,Assert-C3HandlerOwner
