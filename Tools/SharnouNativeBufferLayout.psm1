Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-SharnouBufferObjectKeys {
    param([Parameter(Mandatory=$true)][object]$Object,[Parameter(Mandatory=$true)][string[]]$Expected,[Parameter(Mandatory=$true)][string]$Context)
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType] -or $Object -is [System.Array]) { throw "$Context must be one JSON object." }
    $actual = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name } | Sort-Object -CaseSensitive)
    $wanted = @($Expected | Sort-Object -CaseSensitive)
    if (($actual -join '|') -cne ($wanted -join '|')) { throw "$Context has missing or unknown properties." }
}
function ConvertTo-SharnouBufferInt64 {
    param([object]$Value,[string]$Context)
    if ($Value -isnot [byte] -and $Value -isnot [sbyte] -and $Value -isnot [int16] -and $Value -isnot [uint16] -and $Value -isnot [int32] -and $Value -isnot [uint32] -and $Value -isnot [int64] -and $Value -isnot [uint64]) {
        throw "$Context must be an integer value."
    }
    try { return [Convert]::ToInt64($Value,[System.Globalization.CultureInfo]::InvariantCulture) }
    catch { throw "$Context is outside the supported signed 64-bit range." }
}
function Get-SharnouBufferElementSpec {
    param([string]$ElementType)
    switch -CaseSensitive ($ElementType) {
        'U8'  { return [pscustomobject][ordered]@{ WidthBytes=1; Alignment=1 } }
        'I32' { return [pscustomobject][ordered]@{ WidthBytes=4; Alignment=4 } }
        default { throw "Unsupported NativeBuffer element type '$ElementType'; only U8 and I32 are admitted." }
    }
}
function Add-SharnouBufferOffsetChecked {
    param([long]$Left,[long]$Right,[string]$Context)
    if ($Left -lt 0 -or $Right -lt 0 -or $Left -gt ([long]::MaxValue - $Right)) { throw "$Context overflows the supported frame-offset arithmetic." }
    return [long]($Left + $Right)
}
function Align-SharnouBufferOffsetChecked {
    param([long]$Value,[int]$Alignment,[string]$Context)
    if ($Value -lt 0 -or $Alignment -le 0 -or (($Alignment -band ($Alignment - 1)) -ne 0)) { throw "$Context has an invalid alignment request." }
    $remainder = [long]($Value % $Alignment)
    if ($remainder -eq 0) { return $Value }
    return (Add-SharnouBufferOffsetChecked -Left $Value -Right ([long]($Alignment - $remainder)) -Context $Context)
}
function Assert-SharnouNativeBufferRequest {
    param([object]$Buffer,[int]$Ordinal,[string]$FunctionId,[long]$FrameBaseOffset)
    Assert-SharnouBufferObjectKeys -Object $Buffer -Expected @('symbol_id','name','element_type','capacity_bytes','descriptor_offset','owner_scope_id','owner_function_id','access') -Context "Buffer request #$Ordinal"
    $symbolId = ConvertTo-SharnouBufferInt64 $Buffer.symbol_id "Buffer request #$Ordinal symbol_id"
    $capacity = ConvertTo-SharnouBufferInt64 $Buffer.capacity_bytes "Buffer request #$Ordinal capacity_bytes"
    $descriptor = ConvertTo-SharnouBufferInt64 $Buffer.descriptor_offset "Buffer request #$Ordinal descriptor_offset"
    $scope = ConvertTo-SharnouBufferInt64 $Buffer.owner_scope_id "Buffer request #$Ordinal owner_scope_id"
    $name = [string]$Buffer.name
    $elementType = [string]$Buffer.element_type
    $owner = [string]$Buffer.owner_function_id
    $access = [string]$Buffer.access
    $element = Get-SharnouBufferElementSpec -ElementType $elementType
    if ($symbolId -le 0 -or $symbolId -gt [int]::MaxValue) { throw "Buffer request #$Ordinal has an invalid symbol_id." }
    if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,63}$') { throw "Buffer request #$Ordinal has an invalid source name." }
    if ($capacity -lt 1 -or $capacity -gt 4096) { throw "Buffer '$name' capacity must be in the closed range 1..4096 bytes." }
    if (($capacity % $element.WidthBytes) -ne 0) { throw "Buffer '$name' capacity must be divisible by its element width." }
    if ($descriptor -lt 0x80 -or ($descriptor % 16) -ne 0) { throw "Buffer '$name' descriptor slot must be 16-byte aligned at or above 0x80." }
    if ((Add-SharnouBufferOffsetChecked -Left $descriptor -Right 16 -Context "Buffer '$name' descriptor extent") -gt $FrameBaseOffset) { throw "Buffer '$name' descriptor slot overlaps the buffer frame area." }
    if ($scope -lt 0 -or $scope -gt [int]::MaxValue) { throw "Buffer '$name' has an invalid lexical owner scope." }
    if ($owner -cne $FunctionId) { throw "Buffer '$name' belongs to a different function frame." }
    if ($access -cnotin @('read_only','write_only','read_write')) { throw "Buffer '$name' has an unsupported access mode." }
    return [pscustomobject][ordered]@{
        symbol_id=[int]$symbolId; name=$name; element_type=$elementType
        capacity_bytes=[int]$capacity; descriptor_offset=[int]$descriptor
        owner_scope_id=[int]$scope; owner_function_id=$owner; access=$access
        element_width_bytes=[int]$element.WidthBytes; element_alignment=[int]$element.Alignment
        element_count=[int]($capacity / $element.WidthBytes)
    }
}
function New-SharnouNativeBufferFrameLayout {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$FunctionId,[Parameter(Mandatory=$true)][long]$FrameBaseOffset,[Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$Buffers)
    if ([string]::IsNullOrWhiteSpace($FunctionId) -or $FunctionId.Length -gt 128 -or $FunctionId -notmatch '^[A-Za-z0-9_:/.-]+$') { throw 'FunctionId is not a valid compiler frame identity.' }
    if ($FrameBaseOffset -lt 0x100 -or $FrameBaseOffset -gt 0x100000 -or ($FrameBaseOffset % 16) -ne 0) { throw 'FrameBaseOffset must be 16-byte aligned and within the 1 MiB compiler frame limit.' }
    if ($Buffers.Count -gt 1024) { throw 'A function cannot declare more than 1024 NativeBuffer locals.' }
    $requests = [System.Collections.Generic.List[object]]::new()
    $seenSymbols = [System.Collections.Generic.HashSet[int]]::new()
    $seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $seenDescriptors = [System.Collections.Generic.HashSet[int]]::new()
    for ($i=0; $i -lt $Buffers.Count; $i++) {
        $request = Assert-SharnouNativeBufferRequest -Buffer $Buffers[$i] -Ordinal $i -FunctionId $FunctionId -FrameBaseOffset $FrameBaseOffset
        if (-not $seenSymbols.Add([int]$request.symbol_id)) { throw 'NativeBuffer requests contain a duplicate source symbol identity.' }
        if (-not $seenNames.Add([string]$request.name)) { throw 'NativeBuffer requests contain a duplicate source name.' }
        if (-not $seenDescriptors.Add([int]$request.descriptor_offset)) { throw 'NativeBuffer requests contain duplicate descriptor slots.' }
        $requests.Add($request)
    }
    $cursor = [long]$FrameBaseOffset
    $allocations = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $requests.Count; $i++) {
        $request = $requests[$i]
        $payloadMinimum = Add-SharnouBufferOffsetChecked -Left $cursor -Right 16 -Context "Buffer '$($request.name)' leading guard"
        $payload = Align-SharnouBufferOffsetChecked -Value $payloadMinimum -Alignment ([int]$request.element_alignment) -Context "Buffer '$($request.name)' payload"
        $leading = $payload - 16
        if ($leading -lt $cursor) { throw "Buffer '$($request.name)' leading guard overlaps a previous allocation." }
        $trailing = Add-SharnouBufferOffsetChecked -Left $payload -Right ([long]$request.capacity_bytes) -Context "Buffer '$($request.name)' payload extent"
        $storageEnd = Add-SharnouBufferOffsetChecked -Left $trailing -Right 16 -Context "Buffer '$($request.name)' trailing guard"
        $next = Align-SharnouBufferOffsetChecked -Value $storageEnd -Alignment 16 -Context "Buffer '$($request.name)' next allocation"
        if ($next -gt 0x100000) { throw "NativeBuffer frame layout exceeds the 1 MiB compiler frame limit at '$($request.name)'." }
        $allocations.Add([pscustomobject][ordered]@{
            ordinal=$i; symbol_id=[int]$request.symbol_id; name=[string]$request.name
            element_type=[string]$request.element_type; element_width_bytes=[int]$request.element_width_bytes
            element_alignment=[int]$request.element_alignment; access=[string]$request.access
            capacity_bytes=[int]$request.capacity_bytes; element_count=[int]$request.element_count
            descriptor_offset=[int]$request.descriptor_offset; descriptor_pointer_offset=[int]$request.descriptor_offset
            descriptor_capacity_offset=[int]($request.descriptor_offset + 8)
            leading_guard_offset=[int]$leading; payload_offset=[int]$payload
            trailing_guard_offset=[int]$trailing; storage_end_offset=[int]$storageEnd
            next_allocation_offset=[int]$next
            owner_scope_id=[int]$request.owner_scope_id; owner_function_id=[string]$request.owner_function_id
        })
        $cursor = $next
    }
    return [pscustomobject][ordered]@{
        schema='sharnou.native-buffer-frame-layout.v1'; contract_version=1; function_id=$FunctionId
        frame_base_offset=[int]$FrameBaseOffset; frame_end_offset=[int]$cursor
        buffer_storage_bytes=[int]($cursor - $FrameBaseOffset)
        maximum_frame_bytes=0x100000; maximum_buffer_bytes=4096; guard_bytes=16; alignment=16
        requested_buffers=$requests.ToArray(); allocations=$allocations.ToArray()
    }
}
function Assert-SharnouBufferLayoutEqual {
    param([object]$Actual,[long]$Expected,[string]$Context)
    $actualValue = ConvertTo-SharnouBufferInt64 -Value $Actual -Context $Context
    if ($actualValue -ne $Expected) { throw "$Context does not match the independently recomputed layout." }
}
function Test-SharnouNativeBufferFrameLayout {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Layout)
    Assert-SharnouBufferObjectKeys -Object $Layout -Expected @('schema','contract_version','function_id','frame_base_offset','frame_end_offset','buffer_storage_bytes','maximum_frame_bytes','maximum_buffer_bytes','guard_bytes','alignment','requested_buffers','allocations') -Context 'NativeBuffer frame layout'
    if ([string]$Layout.schema -cne 'sharnou.native-buffer-frame-layout.v1' -or [int]$Layout.contract_version -ne 1) { throw 'Unsupported NativeBuffer frame layout schema/version.' }
    if ([int]$Layout.maximum_frame_bytes -ne 0x100000 -or [int]$Layout.maximum_buffer_bytes -ne 4096 -or [int]$Layout.guard_bytes -ne 16 -or [int]$Layout.alignment -ne 16) { throw 'NativeBuffer frame layout policy constants were altered.' }
    $functionId = [string]$Layout.function_id
    $base = ConvertTo-SharnouBufferInt64 $Layout.frame_base_offset 'Layout frame_base_offset'
    if ([string]::IsNullOrWhiteSpace($functionId) -or $functionId.Length -gt 128 -or $functionId -notmatch '^[A-Za-z0-9_:/.-]+$' -or $base -lt 0x100 -or $base -gt 0x100000 -or ($base % 16) -ne 0) { throw 'NativeBuffer frame identity or base offset is invalid.' }
    $requests = @($Layout.requested_buffers); $rows = @($Layout.allocations)
    if ($requests.Count -ne $rows.Count -or $rows.Count -gt 1024) { throw 'NativeBuffer layout request/allocation counts do not match.' }
    # Independent verifier pass: recalculate the running cursor from request records.
    $symbolSet = [System.Collections.Generic.HashSet[int]]::new()
    $nameSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $descriptorSet = [System.Collections.Generic.HashSet[int]]::new()
    $cursor = [long]$base
    for ($i=0; $i -lt $requests.Count; $i++) {
        $request = $requests[$i]; $row = $rows[$i]
        Assert-SharnouBufferObjectKeys -Object $request -Expected @('symbol_id','name','element_type','capacity_bytes','descriptor_offset','owner_scope_id','owner_function_id','access','element_width_bytes','element_alignment','element_count') -Context "Layout request #$i"
        Assert-SharnouBufferObjectKeys -Object $row -Expected @('ordinal','symbol_id','name','element_type','element_width_bytes','element_alignment','access','capacity_bytes','element_count','descriptor_offset','descriptor_pointer_offset','descriptor_capacity_offset','leading_guard_offset','payload_offset','trailing_guard_offset','storage_end_offset','next_allocation_offset','owner_scope_id','owner_function_id') -Context "Layout allocation #$i"
        $symbol = ConvertTo-SharnouBufferInt64 $request.symbol_id "Request #$i symbol_id"
        $capacity = ConvertTo-SharnouBufferInt64 $request.capacity_bytes "Request #$i capacity"
        $descriptor = ConvertTo-SharnouBufferInt64 $request.descriptor_offset "Request #$i descriptor"
        $scope = ConvertTo-SharnouBufferInt64 $request.owner_scope_id "Request #$i scope"
        $name = [string]$request.name; $elementType = [string]$request.element_type
        $owner = [string]$request.owner_function_id; $access = [string]$request.access
        switch -CaseSensitive ($elementType) {
            'U8'  { $width=1; $elementAlign=1 }
            'I32' { $width=4; $elementAlign=4 }
            default { throw "Layout request #$i has unsupported element type." }
        }
        if ($symbol -le 0 -or $symbol -gt [int]::MaxValue -or $name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,63}$' -or $capacity -lt 1 -or $capacity -gt 4096 -or ($capacity % $width) -ne 0 -or $descriptor -lt 0x80 -or ($descriptor % 16) -ne 0 -or ($descriptor + 16) -gt $base -or $scope -lt 0 -or $scope -gt [int]::MaxValue -or $owner -cne $functionId -or $access -cnotin @('read_only','write_only','read_write')) { throw "Layout request #$i violates the v1 NativeBuffer policy." }
        if (-not $symbolSet.Add([int]$symbol) -or -not $nameSet.Add($name) -or -not $descriptorSet.Add([int]$descriptor)) { throw 'Layout requests contain duplicate symbol/name/descriptor identities.' }
        if ([int]$request.element_width_bytes -ne $width -or [int]$request.element_alignment -ne $elementAlign -or [int]$request.element_count -ne ($capacity / $width)) { throw "Layout request #$i has forged element metadata." }
        $payloadCandidate = $cursor + 16
        $remainder = $payloadCandidate % $elementAlign
        if ($remainder -ne 0) { $payloadCandidate += ($elementAlign - $remainder) }
        $leadingExpected = $payloadCandidate - 16
        $trailingExpected = $payloadCandidate + $capacity
        $endExpected = $trailingExpected + 16
        $nextExpected = $endExpected
        $pad = $nextExpected % 16
        if ($pad -ne 0) { $nextExpected += (16 - $pad) }
        if ($nextExpected -gt 0x100000) { throw 'Recomputed NativeBuffer frame exceeds 1 MiB.' }
        Assert-SharnouBufferLayoutEqual $row.ordinal $i "Allocation #$i ordinal"
        Assert-SharnouBufferLayoutEqual $row.symbol_id $symbol "Allocation #$i symbol_id"
        if ([string]$row.name -cne $name -or [string]$row.element_type -cne $elementType -or [string]$row.access -cne $access -or [string]$row.owner_function_id -cne $owner) { throw "Allocation #$i identity fields do not match its source request." }
        Assert-SharnouBufferLayoutEqual $row.element_width_bytes $width "Allocation #$i element width"
        Assert-SharnouBufferLayoutEqual $row.element_alignment $elementAlign "Allocation #$i element alignment"
        Assert-SharnouBufferLayoutEqual $row.capacity_bytes $capacity "Allocation #$i capacity"
        Assert-SharnouBufferLayoutEqual $row.element_count ($capacity / $width) "Allocation #$i element count"
        Assert-SharnouBufferLayoutEqual $row.descriptor_offset $descriptor "Allocation #$i descriptor"
        Assert-SharnouBufferLayoutEqual $row.descriptor_pointer_offset $descriptor "Allocation #$i pointer field"
        Assert-SharnouBufferLayoutEqual $row.descriptor_capacity_offset ($descriptor + 8) "Allocation #$i capacity field"
        Assert-SharnouBufferLayoutEqual $row.leading_guard_offset $leadingExpected "Allocation #$i leading guard"
        Assert-SharnouBufferLayoutEqual $row.payload_offset $payloadCandidate "Allocation #$i payload"
        Assert-SharnouBufferLayoutEqual $row.trailing_guard_offset $trailingExpected "Allocation #$i trailing guard"
        Assert-SharnouBufferLayoutEqual $row.storage_end_offset $endExpected "Allocation #$i storage end"
        Assert-SharnouBufferLayoutEqual $row.next_allocation_offset $nextExpected "Allocation #$i next cursor"
        Assert-SharnouBufferLayoutEqual $row.owner_scope_id $scope "Allocation #$i owner scope"
        $cursor = $nextExpected
    }
    Assert-SharnouBufferLayoutEqual $Layout.frame_end_offset $cursor 'Frame end'
    Assert-SharnouBufferLayoutEqual $Layout.buffer_storage_bytes ($cursor - $base) 'Buffer storage byte count'
    return $true
}
Export-ModuleMember -Function New-SharnouNativeBufferFrameLayout,Test-SharnouNativeBufferFrameLayout
