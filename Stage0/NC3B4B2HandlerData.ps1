Set-StrictMode -Version Latest

function Stop-SharEhData {
    param([Parameter(Mandatory=$true)][string]$Message)
    throw "NC.3B.4B.2 SHAR_EH_DATA_V1 serializer: $Message"
}

function Get-SharEhDataSha256 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Add-SharEhU16 {
    param([Collections.Generic.List[byte]]$Buffer,[UInt16]$Value)
    $Buffer.AddRange([BitConverter]::GetBytes($Value))
}

function Add-SharEhU32 {
    param([Collections.Generic.List[byte]]$Buffer,[UInt32]$Value)
    $Buffer.AddRange([BitConverter]::GetBytes($Value))
}

function ConvertTo-SHAR-EH-DATA-V1 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][object]$OwnerFunction,
        [Parameter(Mandatory=$true)][object[]]$Scopes,
        [Parameter(Mandatory=$true)][Collections.Generic.Dictionary[string,object]]$OwnedCodeBySymbol,
        [Parameter(Mandatory=$true)][UInt32]$TextRva,
        [Parameter(Mandatory=$true)][UInt64]$TextSize
    )

    if(-not [BitConverter]::IsLittleEndian) { Stop-SharEhData 'serializer host is not little-endian' }
    if($Scopes.Count -gt 4096) { Stop-SharEhData "scope count exceeds 4096 for '$($OwnerFunction.symbol)'" }
    $ownerStart=[UInt64]$OwnerFunction.code_start_offset
    $ownerEnd=[UInt64]$OwnerFunction.code_end_offset
    if($ownerStart -ge $ownerEnd -or $ownerEnd -gt $TextSize) { Stop-SharEhData "invalid owner function range for '$($OwnerFunction.symbol)'" }
    $ownerBeginRva=[UInt64]$TextRva+$ownerStart
    $ownerEndRva=[UInt64]$TextRva+$ownerEnd
    if($ownerBeginRva -eq 0 -or $ownerEndRva -gt [UInt32]::MaxValue) { Stop-SharEhData "owner function RVA overflows for '$($OwnerFunction.symbol)'" }

    $normalised=[Collections.Generic.List[object]]::new()
    $siblingOrders=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt $Scopes.Count;$i++) {
        $scope=$Scopes[$i]
        $required=@('protected_begin_offset','protected_end_offset','handler_symbol','filter_symbol','parent_scope_index','kind','flags','lexical_depth','order')
        $names=@($scope.PSObject.Properties.Name | Sort-Object)
        if(($names -join '|') -cne (($required | Sort-Object) -join '|')) {
            Stop-SharEhData "scope $i for '$($OwnerFunction.symbol)' does not have the exact v1 scope fields"
        }

        $protectedBegin=[UInt64]$scope.protected_begin_offset
        $protectedEnd=[UInt64]$scope.protected_end_offset
        $ownerLength=$ownerEnd-$ownerStart
        if($protectedBegin -ge $protectedEnd -or $protectedEnd -gt $ownerLength) {
            Stop-SharEhData "scope $i protected interval is empty or outside '$($OwnerFunction.symbol)'"
        }
        $protectedBeginRva=$ownerBeginRva+$protectedBegin
        $protectedEndRva=$ownerBeginRva+$protectedEnd
        if($protectedBeginRva -gt [UInt32]::MaxValue -or $protectedEndRva -gt [UInt32]::MaxValue) {
            Stop-SharEhData "scope $i protected RVA overflows"
        }

        $handlerSymbol=[string]$scope.handler_symbol
        if([string]::IsNullOrWhiteSpace($handlerSymbol) -or -not $OwnedCodeBySymbol.ContainsKey($handlerSymbol)) {
            Stop-SharEhData "scope $i handler target '$handlerSymbol' is not an owned same-image function"
        }
        $handlerFunction=$OwnedCodeBySymbol[$handlerSymbol]
        $handlerStart=[UInt64]$handlerFunction.code_start_offset
        $handlerEnd=[UInt64]$handlerFunction.code_end_offset
        if($handlerStart -ge $handlerEnd -or $handlerEnd -gt $TextSize) { Stop-SharEhData "scope $i handler target '$handlerSymbol' has an invalid code range" }
        $handlerBeginRva=[UInt64]$TextRva+$handlerStart
        $handlerEndRva=[UInt64]$TextRva+$handlerEnd
        if($handlerBeginRva -eq 0 -or $handlerEndRva -gt [UInt32]::MaxValue) { Stop-SharEhData "scope $i handler target RVA overflows" }

        $filterRva=[UInt64]0
        $filterSymbol=$scope.filter_symbol
        if($null -ne $filterSymbol -and -not [string]::IsNullOrWhiteSpace([string]$filterSymbol)) {
            $filterSymbol=[string]$filterSymbol
            if(-not $OwnedCodeBySymbol.ContainsKey($filterSymbol)) { Stop-SharEhData "scope $i filter target '$filterSymbol' is not an owned same-image function" }
            $filterFunction=$OwnedCodeBySymbol[$filterSymbol]
            $filterStart=[UInt64]$filterFunction.code_start_offset
            $filterEnd=[UInt64]$filterFunction.code_end_offset
            if($filterStart -ge $filterEnd -or $filterEnd -gt $TextSize) { Stop-SharEhData "scope $i filter target '$filterSymbol' has an invalid code range" }
            $filterRva=[UInt64]$TextRva+$filterStart
            if($filterRva -eq 0 -or $filterRva -gt [UInt32]::MaxValue) { Stop-SharEhData "scope $i filter RVA overflows" }
        }

        $parent=[UInt64]$scope.parent_scope_index
        if($parent -gt [UInt32]::MaxValue) { Stop-SharEhData "scope $i parent index exceeds uint32" }
        $kind=[string]$scope.kind
        if($kind -cnotin @('CATCH','CLEANUP')) { Stop-SharEhData "scope $i has unsupported kind '$kind'" }
        if($kind -ceq 'CLEANUP' -and $filterRva -ne 0) { Stop-SharEhData "cleanup scope $i must have FilterRva zero" }
        $flags=[UInt64]$scope.flags
        $depth=[UInt64]$scope.lexical_depth
        $order=[UInt64]$scope.order
        if($flags -ne 0) { Stop-SharEhData "scope $i has unsupported nonzero flags" }
        if($depth -gt [UInt16]::MaxValue -or $order -gt [UInt16]::MaxValue) { Stop-SharEhData "scope $i depth/order exceeds uint16" }

        if($parent -eq [UInt64]4294967295) {
            if($depth -ne 0) { Stop-SharEhData "root scope $i must have lexical depth zero" }
        } else {
            if($parent -ge [UInt64]$i) { Stop-SharEhData "scope $i parent must precede its child" }
            $parentScope=$normalised[[int]$parent]
            if([UInt64]$parentScope.protected_begin_offset -gt $protectedBegin -or
               [UInt64]$parentScope.protected_end_offset -lt $protectedEnd -or
               ([UInt64]$parentScope.protected_begin_offset -eq $protectedBegin -and [UInt64]$parentScope.protected_end_offset -eq $protectedEnd)) {
                Stop-SharEhData "parent scope $parent does not strictly contain child scope $i"
            }
            if($depth -ne ([UInt64]$parentScope.lexical_depth+1)) { Stop-SharEhData "scope $i lexical depth is not parent depth plus one" }
        }
        $siblingKey="$parent|$order"
        if(-not $siblingOrders.Add($siblingKey)) { Stop-SharEhData "duplicate sibling Order $order under parent $parent" }

        $normalised.Add([pscustomobject]@{
            protected_begin_offset=$protectedBegin
            protected_end_offset=$protectedEnd
            protected_begin_rva=[UInt32]$protectedBeginRva
            protected_end_rva=[UInt32]$protectedEndRva
            handler_symbol=$handlerSymbol
            handler_begin_rva=[UInt32]$handlerBeginRva
            handler_end_rva=[UInt32]$handlerEndRva
            filter_symbol=if($filterRva -eq 0){$null}else{[string]$filterSymbol}
            filter_rva=[UInt32]$filterRva
            parent_scope_index=[UInt32]$parent
            kind=$kind
            kind_value=if($kind -ceq 'CATCH'){[UInt16]1}else{[UInt16]2}
            flags=[UInt16]$flags
            lexical_depth=[UInt16]$depth
            order=[UInt16]$order
        })
    }

    $totalSize=[UInt64]32+([UInt64]$Scopes.Count*32)
    if($totalSize -gt 1048576 -or $totalSize -gt [UInt32]::MaxValue) { Stop-SharEhData 'SHAR_EH_DATA_V1 exceeds the 1 MiB profile limit' }
    $bytes=[Collections.Generic.List[byte]]::new()
    Add-SharEhU32 $bytes ([UInt32]0x48454853)
    Add-SharEhU16 $bytes ([UInt16]1)
    Add-SharEhU16 $bytes ([UInt16]32)
    Add-SharEhU32 $bytes ([UInt32]$totalSize)
    Add-SharEhU32 $bytes ([UInt32]$Scopes.Count)
    Add-SharEhU16 $bytes ([UInt16]32)
    Add-SharEhU16 $bytes ([UInt16]0)
    Add-SharEhU32 $bytes ([UInt32]$ownerBeginRva)
    Add-SharEhU32 $bytes ([UInt32]$ownerEndRva)
    Add-SharEhU32 $bytes ([UInt32]0)

    foreach($scope in $normalised) {
        Add-SharEhU32 $bytes ([UInt32]$scope.protected_begin_rva)
        Add-SharEhU32 $bytes ([UInt32]$scope.protected_end_rva)
        Add-SharEhU32 $bytes ([UInt32]$scope.handler_begin_rva)
        Add-SharEhU32 $bytes ([UInt32]$scope.handler_end_rva)
        Add-SharEhU32 $bytes ([UInt32]$scope.filter_rva)
        Add-SharEhU32 $bytes ([UInt32]$scope.parent_scope_index)
        Add-SharEhU16 $bytes ([UInt16]$scope.kind_value)
        Add-SharEhU16 $bytes ([UInt16]$scope.flags)
        Add-SharEhU16 $bytes ([UInt16]$scope.lexical_depth)
        Add-SharEhU16 $bytes ([UInt16]$scope.order)
    }
    if($bytes.Count -ne [int]$totalSize) { Stop-SharEhData "internal serialization size mismatch: $($bytes.Count) != $totalSize" }
    $array=[byte[]]$bytes.ToArray()
    return [pscustomobject]@{
        bytes=$array
        total_size_bytes=[int]$array.Length
        scope_count=[int]$Scopes.Count
        sha256=(Get-SharEhDataSha256 -Bytes $array)
        hex=([BitConverter]::ToString($array)).Replace('-','').ToLowerInvariant()
        scopes=@($normalised.ToArray())
    }
}

function Read-SharEhScopeMap {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][Collections.Generic.Dictionary[string,object]]$HandlerEntries,
        [Parameter(Mandatory=$true)][object[]]$OwnedFunctions,
        [Parameter(Mandatory=$true)][UInt32]$TextRva,
        [Parameter(Mandatory=$true)][UInt64]$TextSize
    )
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-SharEhData "scope map not found: $Path" }
    $full=[IO.Path]::GetFullPath($Path)
    $raw=[IO.File]::ReadAllBytes($full)
    if($raw.Length -gt 1048576) { Stop-SharEhData 'scope map exceeds the 1 MiB profile limit' }
    try { $map=Get-Content -LiteralPath $full -Raw | ConvertFrom-Json }
    catch { Stop-SharEhData "scope map JSON is invalid: $($_.Exception.Message)" }
    $rootNames=@($map.PSObject.Properties.Name | Sort-Object)
    if(($rootNames -join '|') -cne 'functions|schema_version' -or [int]$map.schema_version -ne 1) {
        Stop-SharEhData 'scope-map root must contain only schema_version=1 and functions'
    }
    $ownedBySymbol=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($fn in $OwnedFunctions) {
        $symbol=[string]$fn.symbol
        if([string]::IsNullOrWhiteSpace($symbol) -or $ownedBySymbol.ContainsKey($symbol)) { Stop-SharEhData "empty or duplicate owned code symbol '$symbol'" }
        $ownedBySymbol.Add($symbol,$fn)
    }
    $entries=@($map.functions)
    if($entries.Count -ne $HandlerEntries.Count -or $entries.Count -lt 1 -or $entries.Count -gt 4096) {
        Stop-SharEhData 'scope-map function count must exactly equal the EH/UH handler-map function count'
    }
    $result=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($entry in $entries) {
        $entryNames=@($entry.PSObject.Properties.Name | Sort-Object)
        if(($entryNames -join '|') -cne 'function_symbol|scopes') { Stop-SharEhData 'each scope-map function entry must contain only function_symbol and scopes' }
        $ownerSymbol=[string]$entry.function_symbol
        if([string]::IsNullOrWhiteSpace($ownerSymbol) -or $result.ContainsKey($ownerSymbol)) { Stop-SharEhData "empty or duplicate scope-map function '$ownerSymbol'" }
        if(-not $HandlerEntries.ContainsKey($ownerSymbol)) { Stop-SharEhData "scope-map function '$ownerSymbol' has no EH/UH handler record" }
        if(-not $ownedBySymbol.ContainsKey($ownerSymbol)) { Stop-SharEhData "scope-map owner '$ownerSymbol' is not an owned function" }
        $scopes=@($entry.scopes)
        if($scopes.Count -gt 4096) { Stop-SharEhData "scope count exceeds 4096 for '$ownerSymbol'" }
        $serialized=ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $ownedBySymbol[$ownerSymbol] -Scopes $scopes -OwnedCodeBySymbol $ownedBySymbol -TextRva $TextRva -TextSize $TextSize
        $result.Add($ownerSymbol,[pscustomobject]@{
            bytes=[byte[]]$serialized.bytes
            total_size_bytes=[int]$serialized.total_size_bytes
            scope_count=[int]$serialized.scope_count
            sha256=[string]$serialized.sha256
            hex=[string]$serialized.hex
            scopes=@($serialized.scopes)
        })
    }
    foreach($symbol in $HandlerEntries.Keys) {
        if(-not $result.ContainsKey($symbol)) { Stop-SharEhData "EH/UH handler function '$symbol' is missing from scope map" }
    }
    return [pscustomobject]@{
        entries=$result
        source_path=$full
        source_sha256=(Get-SharEhDataSha256 -Bytes $raw)
        source_size_bytes=$raw.Length
    }
}
