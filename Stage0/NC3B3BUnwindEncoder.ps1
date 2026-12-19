[CmdletBinding()]
param(
    [string] $ImagePath = '',
    [string] $LedgerPath = '',
    [string] $BinaryOutputPath = '',
    [string] $ManifestOutputPath = '',
    [string] $ExpectedHeadSha = '',
    [string] $HandlerMapPath = '',
    [string] $ScopeMapPath = '',
    [string] $C4ProbeManifestPath = '',
    [switch] $LibraryOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Stop-Unwind {
    param([string] $Message)
    throw "NC.3B.3B UNWIND_INFO encoder: $Message"
}

$handlerDataSerializerPath=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B4B2HandlerData.ps1'))
if(-not (Test-Path -LiteralPath $handlerDataSerializerPath -PathType Leaf)){Stop-Unwind 'NC.3B.4B.2 HandlerData serializer module is missing'}
. $handlerDataSerializerPath

function Get-UnwindSha256 {
    param([byte[]] $Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-UnwindBytes {
    param([byte[]] $Bytes, [int] $Start, [int] $Length)
    if ($Start -lt 0 -or $Length -lt 0 -or ($Start + $Length) -gt $Bytes.Length) {
        Stop-Unwind "byte slice outside source: start=$Start length=$Length size=$($Bytes.Length)"
    }
    $result = [byte[]]::new($Length)
    if ($Length -gt 0) { [Buffer]::BlockCopy($Bytes, $Start, $result, 0, $Length) }
    return ,$result
}

function Read-UnwindPeText {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-Unwind "PE image not found: $Path" }
    $image = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($Path))
    if ($image.Length -lt 0x100 -or $image[0] -ne 0x4D -or $image[1] -ne 0x5A) { Stop-Unwind 'missing or truncated DOS header' }
    $pe = [int][BitConverter]::ToUInt32($image, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $image.Length) { Stop-Unwind 'PE header offset is outside the image' }
    if ($image[$pe] -ne 0x50 -or $image[$pe + 1] -ne 0x45 -or $image[$pe + 2] -ne 0 -or $image[$pe + 3] -ne 0) {
        Stop-Unwind 'invalid PE signature'
    }
    if ([BitConverter]::ToUInt16($image, $pe + 4) -ne 0x8664) { Stop-Unwind 'image machine is not AMD64' }
    $sectionCount = [int][BitConverter]::ToUInt16($image, $pe + 6)
    $optionalSize = [int][BitConverter]::ToUInt16($image, $pe + 20)
    $optional = $pe + 24
    if ($sectionCount -lt 1 -or $sectionCount -gt 96 -or $optionalSize -lt 240 -or ($optional + $optionalSize) -gt $image.Length) {
        Stop-Unwind 'invalid section count or incomplete PE32+ optional header'
    }
    if ([BitConverter]::ToUInt16($image, $optional) -ne 0x020B) { Stop-Unwind 'image optional header is not PE32+' }
    $sectionTable = $optional + $optionalSize
    if (($sectionTable + ($sectionCount * 40)) -gt $image.Length) { Stop-Unwind 'section table exceeds image bounds' }
    $text = $null
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($image, $h, 8).Trim([char[]]@(0))
        if ($name -eq '.text') {
            if ($null -ne $text) { Stop-Unwind 'multiple .text sections are not permitted' }
            $text = [pscustomobject]@{
                virtual_size = [int][BitConverter]::ToUInt32($image, $h + 8)
                rva = [int][BitConverter]::ToUInt32($image, $h + 12)
                raw_size = [int][BitConverter]::ToUInt32($image, $h + 16)
                raw_pointer = [int][BitConverter]::ToUInt32($image, $h + 20)
                characteristics = [UInt32][BitConverter]::ToUInt32($image, $h + 36)
            }
        }
    }
    if ($null -eq $text) { Stop-Unwind 'PE image has no .text section' }
    if ($text.virtual_size -le 0 -or $text.virtual_size -gt $text.raw_size) { Stop-Unwind '.text virtual and raw sizes are inconsistent' }
    if ($text.raw_pointer -lt 0 -or ($text.raw_pointer + $text.raw_size) -gt $image.Length) { Stop-Unwind '.text raw bytes exceed the file' }
    if (($text.characteristics -band 0x20000000) -eq 0 -or ($text.characteristics -band 0x40000000) -eq 0) {
        Stop-Unwind '.text is not both executable and readable'
    }
    $code = Get-UnwindBytes -Bytes $image -Start $text.raw_pointer -Length $text.virtual_size
    return [pscustomobject]@{ image = $image; text = $code; text_rva = $text.rva; text_header = $text }
}

function Get-UnwindRegisterCode {
    param([string] $Register)
    switch ($Register) {
        'RBX' { return 3 }
        'RBP' { return 5 }
        'RSI' { return 6 }
        'RDI' { return 7 }
        'R12' { return 12 }
        'R13' { return 13 }
        'R14' { return 14 }
        'R15' { return 15 }
        default { Stop-Unwind "register '$Register' is not a supported nonvolatile AMD64 GPR" }
    }
}

function Get-UnwindRegisterName {
    param([int] $Code)
    switch ($Code) {
        3 { return 'RBX' }
        5 { return 'RBP' }
        6 { return 'RSI' }
        7 { return 'RDI' }
        12 { return 'R12' }
        13 { return 'R13' }
        14 { return 'R14' }
        15 { return 'R15' }
        default { Stop-Unwind "register code $Code is not a supported nonvolatile AMD64 GPR" }
    }
}

function Get-UnwindProperty {
    param([object] $Object, [string] $Name)
    if ($null -eq $Object -or $null -eq $Object.PSObject.Properties[$Name]) {
        Stop-Unwind "required property '$Name' is missing"
    }
    return $Object.PSObject.Properties[$Name].Value
}

function Add-UnwindSlot {
    param([System.Collections.Generic.List[UInt16]] $Slots, [UInt16] $Value)
    $Slots.Add($Value)
}

function Encode-UnwindInfoRecord {
    param(
        [Parameter(Mandatory = $true)][int] $SizeOfProlog,
        [Parameter(Mandatory = $true)][int] $FrameRegister,
        [Parameter(Mandatory = $true)][int] $FrameOffset,
        [Parameter(Mandatory = $true)][object[]] $Operations,
        [ValidateSet(0,1,2,3)][int] $HandlerFlags = 0,
        [UInt32] $HandlerRva = 0,
        [string] $HandlerSymbol = ''
    )

    if ($SizeOfProlog -lt 1 -or $SizeOfProlog -gt 255) { Stop-Unwind "SizeOfProlog must be 1..255; got $SizeOfProlog" }
    if ($FrameRegister -ne 5 -or $FrameOffset -ne 15) { Stop-Unwind 'v1 compiler profile requires RBP frame register 5 and scaled frame offset 15' }
    if ($HandlerFlags -eq 0) {
        if ($HandlerRva -ne 0 -or -not [string]::IsNullOrEmpty($HandlerSymbol)) { Stop-Unwind 'Flags-0 records must not carry handler metadata' }
    } elseif ($HandlerRva -eq 0 -or [string]::IsNullOrWhiteSpace($HandlerSymbol)) {
        Stop-Unwind 'EH/UH records require a nonzero image-relative HandlerRVA and resolved symbol'
    }

    $ordered = @($Operations | Sort-Object @{ Expression = { [int]$_.code_offset }; Descending = $true })
    $seenOffsets = [Collections.Generic.HashSet[int]]::new()
    foreach ($op in $ordered) {
        $offset = [int](Get-UnwindProperty -Object $op -Name 'code_offset')
        $instructionStart = [int](Get-UnwindProperty -Object $op -Name 'instruction_start')
        $instructionEnd = [int](Get-UnwindProperty -Object $op -Name 'instruction_end')
        if ($offset -lt 1 -or $offset -gt $SizeOfProlog -or $instructionStart -lt 0 -or $instructionEnd -le $instructionStart -or $offset -ne $instructionEnd) {
            Stop-Unwind "operation has invalid instruction-end CodeOffset: $($op.operation_id)"
        }
        if (-not $seenOffsets.Add($offset)) { Stop-Unwind "duplicate CodeOffset $offset is ambiguous in v1: $($op.operation_id)" }
    }

    $slots = [Collections.Generic.List[UInt16]]::new()
    $decoded = [Collections.Generic.List[object]]::new()
    foreach ($op in $ordered) {
        $name = [string](Get-UnwindProperty -Object $op -Name 'opcode')
        $offset = [int]$op.code_offset
        $opInfo = 0
        $unwindOp = -1
        $register = $null
        $stackOffset = $null
        $operandSlots = 0
        switch ($name) {
            'UWOP_PUSH_NONVOL' {
                $unwindOp = 0
                $register = [int](Get-UnwindProperty -Object $op -Name 'register')
                $null = Get-UnwindRegisterName -Code $register
                $opInfo = $register
            }
            'UWOP_ALLOC_SMALL' {
                $unwindOp = 2
                $allocation = [long](Get-UnwindProperty -Object $op -Name 'allocation_bytes')
                if ($allocation -lt 8 -or $allocation -gt 128 -or ($allocation % 8) -ne 0) {
                    Stop-Unwind "UWOP_ALLOC_SMALL allocation must be 8..128 in multiples of 8; got $allocation"
                }
                $opInfo = [int]($allocation / 8 - 1)
                $stackOffset = $allocation
            }
            'UWOP_ALLOC_LARGE' {
                $unwindOp = 1
                $allocation = [long](Get-UnwindProperty -Object $op -Name 'allocation_bytes')
                if ($allocation -le 128 -or $allocation -gt [UInt32]::MaxValue -or ($allocation % 8) -ne 0) {
                    Stop-Unwind "UWOP_ALLOC_LARGE allocation must be >128, <=UINT32_MAX, and divisible by 8; got $allocation"
                }
                if (($allocation / 8) -le [UInt16]::MaxValue) {
                    $opInfo = 0
                    $operandSlots = 1
                } else {
                    $opInfo = 1
                    $operandSlots = 2
                }
                $stackOffset = $allocation
            }
            'UWOP_SET_FPREG' {
                $unwindOp = 3
                if ($null -ne $op.PSObject.Properties['register'] -and $null -ne $op.register) {
                    if ([int]$op.register -ne 5) { Stop-Unwind 'UWOP_SET_FPREG must name RBP register code 5 in this profile' }
                }
            }
            'UWOP_SAVE_NONVOL' {
                $unwindOp = 4
                $register = [int](Get-UnwindProperty -Object $op -Name 'register')
                $null = Get-UnwindRegisterName -Code $register
                $stackOffset = [long](Get-UnwindProperty -Object $op -Name 'stack_offset')
                if ($stackOffset -lt 0 -or ($stackOffset % 8) -ne 0 -or ($stackOffset / 8) -gt [UInt16]::MaxValue) {
                    Stop-Unwind "UWOP_SAVE_NONVOL offset must be 8-byte scaled and fit 16 bits; got $stackOffset"
                }
                $opInfo = $register
                $operandSlots = 1
            }
            'UWOP_SAVE_NONVOL_FAR' {
                $unwindOp = 5
                $register = [int](Get-UnwindProperty -Object $op -Name 'register')
                $null = Get-UnwindRegisterName -Code $register
                $stackOffset = [long](Get-UnwindProperty -Object $op -Name 'stack_offset')
                if ($stackOffset -lt 0 -or $stackOffset -gt [UInt32]::MaxValue) {
                    Stop-Unwind "UWOP_SAVE_NONVOL_FAR offset must fit UINT32; got $stackOffset"
                }
                $opInfo = $register
                $operandSlots = 2
            }
            default { Stop-Unwind "unsupported v1 opcode '$name'" }
        }

        $opByte = (($opInfo -shl 4) -bor $unwindOp)
        $word = [UInt16]($offset -bor ($opByte -shl 8))
        Add-UnwindSlot -Slots $slots -Value $word
        if ($operandSlots -eq 1) {
            if ($name -eq 'UWOP_ALLOC_LARGE') { $operandValue = [UInt32]($stackOffset / 8) }
            else { $operandValue = [UInt32]($stackOffset / 8) }
            Add-UnwindSlot -Slots $slots -Value ([UInt16]($operandValue -band 0xFFFF))
        } elseif ($operandSlots -eq 2) {
            if ($name -eq 'UWOP_ALLOC_LARGE' -and $opInfo -eq 1) { $operandValue = [UInt32]$stackOffset }
            elseif ($name -eq 'UWOP_SAVE_NONVOL_FAR') { $operandValue = [UInt32]$stackOffset }
            else { Stop-Unwind "internal operand-shape error for $name" }
            Add-UnwindSlot -Slots $slots -Value ([UInt16]($operandValue -band 0xFFFF))
            Add-UnwindSlot -Slots $slots -Value ([UInt16](($operandValue -shr 16) -band 0xFFFF))
        }
        $decoded.Add([pscustomobject][ordered]@{
            operation_id = [string]$op.operation_id
            opcode = $name
            code_offset = $offset
            register = $register
            stack_offset = $stackOffset
            operand_slots = $operandSlots
            unwind_op = $unwindOp
            op_info = $opInfo
        })
    }

    if ($slots.Count -gt 255) { Stop-Unwind "CountOfCodes exceeds 255 slots: $($slots.Count)" }
    $countOfCodes = $slots.Count
    if (($slots.Count % 2) -ne 0) { $slots.Add([UInt16]0) }
    $record = [Collections.Generic.List[byte]]::new()
    $record.Add([byte](1 -bor ($HandlerFlags -shl 3))) # Version 1; EHANDLER/UHANDLER flags only
    $record.Add([byte]$SizeOfProlog)
    $record.Add([byte]$countOfCodes)
    $record.Add([byte]($FrameRegister -bor ($FrameOffset -shl 4)))
    foreach ($slot in $slots) { $record.AddRange([BitConverter]::GetBytes([UInt16]$slot)) }
    $handlerRvaOffset = $null
    if ($HandlerFlags -ne 0) {
        $handlerRvaOffset = $record.Count
        $record.AddRange([BitConverter]::GetBytes([UInt32]$HandlerRva))
    }
    if (($record.Count % 4) -ne 0) { Stop-Unwind 'internal encoder error: UNWIND_INFO record is not DWORD aligned' }

    return [pscustomobject][ordered]@{
        bytes = [byte[]]$record.ToArray()
        size_of_prolog = $SizeOfProlog
        count_of_codes = $countOfCodes
        frame_register = $FrameRegister
        frame_offset = $FrameOffset
        handler_flags = $HandlerFlags
        handler_symbol = if ($HandlerFlags -eq 0) { $null } else { $HandlerSymbol }
        handler_rva = if ($HandlerFlags -eq 0) { $null } else { [UInt32]$HandlerRva }
        handler_rva_offset = $handlerRvaOffset
        operations = @($decoded.ToArray())
        slots_hex = (@($slots | ForEach-Object { '{0:X4}' -f $_ }) -join ' ')
        sha256 = Get-UnwindSha256 -Bytes $record.ToArray()
    }
}

function Assert-UnwindBytes {
    param([byte[]] $Actual, [byte[]] $Expected, [string] $Description)
    if ($Actual.Length -ne $Expected.Length) {
        Stop-Unwind "$Description length mismatch: actual=$($Actual.Length) expected=$($Expected.Length)"
    }
    for ($i = 0; $i -lt $Expected.Length; $i++) {
        if ($Actual[$i] -ne $Expected[$i]) {
            Stop-Unwind "$Description byte $i mismatch: actual=0x$('{0:X2}' -f $Actual[$i]) expected=0x$('{0:X2}' -f $Expected[$i])"
        }
    }
}

function New-LedgerUnwindOperations {
    param([object] $Function)
    $records = [Collections.Generic.List[object]]::new()
    $pushes = @($Function.prologue_operations | Where-Object { $_.kind -eq 'push_nonvol' })
    $expectedRegisters = @('RBP') + @($Function.extra_nonvolatile_push_order)
    if ($pushes.Count -ne $expectedRegisters.Count) { Stop-Unwind "push operation count does not match saved-register inventory for $($Function.function_id)" }
    for ($i = 0; $i -lt $pushes.Count; $i++) {
        if ([string]$pushes[$i].register -cne [string]$expectedRegisters[$i]) {
            Stop-Unwind "push order mismatch for $($Function.function_id) at index $i"
        }
        $relativeStart = [int]$pushes[$i].instruction_start
        $relativeEnd = [int]$pushes[$i].instruction_end
        $expectedPush = [byte[]]@(switch ([string]$pushes[$i].register) {
            'RBP' { 0x55 }
            'RBX' { 0x53 }
            'RSI' { 0x56 }
            'RDI' { 0x57 }
            'R12' { 0x41,0x54 }
            'R13' { 0x41,0x55 }
            'R14' { 0x41,0x56 }
            'R15' { 0x41,0x57 }
            default { Stop-Unwind "unrecognized prologue push register '$($pushes[$i].register)'" }
        })
        if (($relativeEnd - $relativeStart) -ne $expectedPush.Length) { Stop-Unwind "push instruction extent mismatch for $($Function.function_id)" }
        $records.Add([pscustomobject]@{
            operation_id = [string]$pushes[$i].operation_id
            opcode = 'UWOP_PUSH_NONVOL'
            code_offset = $relativeEnd
            instruction_start = $relativeStart
            instruction_end = $relativeEnd
            register = Get-UnwindRegisterCode -Register ([string]$pushes[$i].register)
            stack_offset = $null
            allocation_bytes = $null
        })
    }

    $allocations = @($Function.prologue_operations | Where-Object { $_.kind -eq 'alloc_stack' })
    if ($allocations.Count -ne 1) { Stop-Unwind "expected exactly one SUB RSP allocation for $($Function.function_id)" }
    $allocation = $allocations[0]
    $allocationBytes = [long]$Function.sub_allocation_bytes
    if ([long]$allocation.immediate -ne $allocationBytes) { Stop-Unwind "allocation operation immediate mismatch for $($Function.function_id)" }
    $records.Add([pscustomobject]@{
        operation_id = [string]$allocation.operation_id
        opcode = if ($allocationBytes -le 128) { 'UWOP_ALLOC_SMALL' } else { 'UWOP_ALLOC_LARGE' }
        code_offset = [int]$allocation.instruction_end
        instruction_start = [int]$allocation.instruction_start
        instruction_end = [int]$allocation.instruction_end
        register = $null
        stack_offset = $null
        allocation_bytes = $allocationBytes
    })

    $frameOperations = @($Function.prologue_operations | Where-Object { $_.kind -eq 'set_frame_pointer' })
    if ($frameOperations.Count -ne 1 -or [string]$frameOperations[0].register -cne 'RBP' -or [int]$frameOperations[0].immediate -ne 0xF0) {
        Stop-Unwind "expected one LEA RBP,[RSP+0xF0] frame-pointer operation for $($Function.function_id)"
    }
    $frame = $frameOperations[0]
    $records.Add([pscustomobject]@{
        operation_id = [string]$frame.operation_id
        opcode = 'UWOP_SET_FPREG'
        code_offset = [int]$frame.instruction_end
        instruction_start = [int]$frame.instruction_start
        instruction_end = [int]$frame.instruction_end
        register = 5
        stack_offset = $null
        allocation_bytes = $null
    })

    foreach ($operation in $Function.prologue_operations) {
        if (@('push_nonvol','alloc_stack','set_frame_pointer','stack_probe','parameter_home') -notcontains [string]$operation.kind) {
            Stop-Unwind "unrecognized prologue operation '$($operation.kind)' for $($Function.function_id)"
        }
    }
    return ,$records.ToArray()
}

if ($LibraryOnly) { return }

if ([string]::IsNullOrWhiteSpace($ImagePath) -or [string]::IsNullOrWhiteSpace($LedgerPath) -or
    [string]::IsNullOrWhiteSpace($BinaryOutputPath) -or [string]::IsNullOrWhiteSpace($ManifestOutputPath)) {
    Stop-Unwind 'ImagePath, LedgerPath, BinaryOutputPath, and ManifestOutputPath are required'
}

$peText = Read-UnwindPeText -Path $ImagePath
$ledger = Get-Content -LiteralPath $LedgerPath -Raw | ConvertFrom-Json
if ([int]$ledger.schema_version -ne 1) { Stop-Unwind 'unsupported NC.3B.3A ownership ledger schema version' }
if (@('Executable','DynamicLibrary') -notcontains [string]$ledger.image_kind) { Stop-Unwind 'unsupported PE image kind' }
foreach ($flag in @('ranges_sorted_nonoverlapping','all_error_edges_function_local','all_prologues_legal','all_epilogues_legal')) {
    if (-not [bool]$ledger.$flag) { Stop-Unwind "NC.3B.3A ownership prerequisite flag is false: $flag" }
}
if ([string]$ledger.source_commit -notmatch '^[a-f0-9]{40}$') { Stop-Unwind 'ledger source_commit is not a full lowercase SHA-1' }
if (-not [string]::IsNullOrEmpty($ExpectedHeadSha)) {
    if ($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$' -or [string]$ledger.source_commit -cne $ExpectedHeadSha.ToLowerInvariant()) {
        Stop-Unwind 'ledger source_commit differs from expected exact source head'
    }
}
$text = [byte[]]$peText.text
if ([int]$ledger.text_size_bytes -ne $text.Length) { Stop-Unwind 'ledger .text size does not match linked PE image' }
if ([string]$ledger.text_sha256 -cne (Get-UnwindSha256 -Bytes $text)) { Stop-Unwind 'ledger .text SHA-256 does not match linked PE image' }
$functions = @($ledger.functions)
if ($functions.Count -lt 1) { Stop-Unwind 'ownership ledger has no unwindable functions' }
$functionIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($fn in $functions) {
    if (-not $functionIds.Add([string]$fn.function_id)) { Stop-Unwind "duplicate function_id in ownership ledger: $($fn.function_id)" }
}

$allRanges = [Collections.Generic.List[object]]::new()
foreach ($fn in $functions) {
    $start = [int]$fn.code_start_offset
    $end = [int]$fn.code_end_offset
    $prologueEnd = [int]$fn.prologue_end_offset
    if ($start -lt 0 -or $end -le $start -or $end -gt $text.Length) { Stop-Unwind "invalid code range for $($fn.function_id)" }
    if ($prologueEnd -le $start -or ($prologueEnd - $start) -gt 255) { Stop-Unwind "invalid or oversized prologue for $($fn.function_id)" }
    $allRanges.Add([pscustomobject]@{ start = $start; end = $end; id = [string]$fn.function_id })
    $expectedSub = [long]([Math]::Ceiling(([long]$fn.required_local_bytes + (8 * @($fn.extra_nonvolatile_push_order).Count)) / 16.0) * 16) - (8 * @($fn.extra_nonvolatile_push_order).Count)
    $expectedPushed = 8 * (1 + @($fn.extra_nonvolatile_push_order).Count)
    if ([long]$fn.sub_allocation_bytes -ne $expectedSub) { Stop-Unwind "SubAllocationBytes formula mismatch for $($fn.function_id)" }
    if ([long]$fn.pushed_nonvolatile_bytes -ne $expectedPushed) { Stop-Unwind "PushedNonvolatileBytes mismatch for $($fn.function_id)" }
    if ([long]$fn.total_stack_delta_bytes -ne ($expectedPushed + $expectedSub) -or ([long]$fn.total_stack_delta_bytes % 16) -ne 8) {
        Stop-Unwind "TotalStackDeltaBytes or Win64 alignment mismatch for $($fn.function_id)"
    }
    if ([int]$fn.frame_register -ne 5 -or [int]$fn.frame_offset -ne 15 -or [int]$fn.frame_pointer_offset_bytes -ne 0xF0) {
        Stop-Unwind "frame-register anchor mismatch for $($fn.function_id)"
    }
    $rangeBytes = Get-UnwindBytes -Bytes $text -Start $start -Length ($end - $start)
    if ((Get-UnwindSha256 -Bytes $rangeBytes) -cne [string]$fn.range_sha256) { Stop-Unwind "function range hash mismatch for $($fn.function_id)" }
    $prologueBytes = Get-UnwindBytes -Bytes $text -Start $start -Length ($prologueEnd - $start)
    if ((Get-UnwindSha256 -Bytes $prologueBytes) -cne [string]$fn.prologue_sha256) { Stop-Unwind "prologue hash mismatch for $($fn.function_id)" }
    $prologueOperations = @($fn.prologue_operations)
    if ($prologueOperations.Count -lt 3) { Stop-Unwind "too few prologue operations for $($fn.function_id)" }
    $lastOperationEnd = 0
    foreach ($operation in $prologueOperations) {
        $relativeStart = [int]$operation.instruction_start
        $relativeEnd = [int]$operation.instruction_end
        if ($relativeStart -lt $lastOperationEnd -or $relativeEnd -le $relativeStart -or $relativeEnd -gt ($prologueEnd - $start)) {
            Stop-Unwind "unordered or invalid prologue operation range: $($operation.operation_id)"
        }
        if ([int]$operation.code_offset -ne $relativeEnd) { Stop-Unwind "operation CodeOffset is not its instruction-end offset: $($operation.operation_id)" }
        $opStart = $start + $relativeStart
        $opLength = $relativeEnd - $relativeStart
        $opBytes = Get-UnwindBytes -Bytes $text -Start $opStart -Length $opLength
        if ((Get-UnwindSha256 -Bytes $opBytes) -cne [string]$operation.instruction_sha256) {
            Stop-Unwind "prologue operation byte hash mismatch: $($operation.operation_id)"
        }
        $lastOperationEnd = $relativeEnd
    }
    $pushOps = @($prologueOperations | Where-Object { $_.kind -eq 'push_nonvol' })
    $expectedRegisters = @('RBP') + @($fn.extra_nonvolatile_push_order)
    if ($pushOps.Count -ne $expectedRegisters.Count) { Stop-Unwind "nonvolatile push count mismatch for $($fn.function_id)" }
    $pushCursor = 0
    for ($pushIndex = 0; $pushIndex -lt $pushOps.Count; $pushIndex++) {
        $push = $pushOps[$pushIndex]
        if ([string]$push.register -cne [string]$expectedRegisters[$pushIndex] -or [int]$push.instruction_start -ne $pushCursor) {
            Stop-Unwind "nonvolatile push order/offset mismatch for $($fn.function_id)"
        }
        $expectedPushBytes = [byte[]]@(switch ([string]$push.register) {
            'RBP' { 0x55 }
            'RBX' { 0x53 }
            'RSI' { 0x56 }
            'RDI' { 0x57 }
            'R12' { 0x41,0x54 }
            'R13' { 0x41,0x55 }
            'R14' { 0x41,0x56 }
            'R15' { 0x41,0x57 }
            default { Stop-Unwind "unsupported pushed register '$($push.register)' in $($fn.function_id)" }
        })
        $observedPush = Get-UnwindBytes -Bytes $text -Start ($start + [int]$push.instruction_start) -Length ([int]$push.instruction_end - [int]$push.instruction_start)
        Assert-UnwindBytes -Actual $observedPush -Expected $expectedPushBytes -Description "PUSH $($push.register) for $($fn.function_id)"
        $pushCursor = [int]$push.instruction_end
    }
    $probeOps = @($prologueOperations | Where-Object { $_.kind -eq 'stack_probe' })
    if ($probeOps.Count -gt 1) { Stop-Unwind "multiple stack-probe operations for $($fn.function_id)" }
    $allocOps = @($prologueOperations | Where-Object { $_.kind -eq 'alloc_stack' })
    if ($allocOps.Count -ne 1) { Stop-Unwind "expected one allocation operation for $($fn.function_id)" }
    $alloc = $allocOps[0]
    $allocRelativeStart = [int]$alloc.instruction_start
    $allocRelativeEnd = [int]$alloc.instruction_end
    if ($allocRelativeEnd -ne ($allocRelativeStart + 7) -or [int]$alloc.immediate -ne [int]$fn.sub_allocation_bytes) {
        Stop-Unwind "SUB RSP instruction length/immediate mismatch for $($fn.function_id)"
    }
    if ($probeOps.Count -eq 1) {
        if ([int]$probeOps[0].instruction_start -ne $pushCursor -or [int]$probeOps[0].instruction_end -ne $allocRelativeStart) {
            Stop-Unwind "stack probe does not exactly bridge nonvolatile pushes and SUB RSP for $($fn.function_id)"
        }
    } elseif ($allocRelativeStart -ne $pushCursor) {
        Stop-Unwind "unrecorded code exists between nonvolatile pushes and SUB RSP for $($fn.function_id)"
    }
    $allocStart = $start + $allocRelativeStart
    $allocBytes = Get-UnwindBytes -Bytes $text -Start $allocStart -Length 7
    $expectedAlloc = [byte[]]@(0x48,0x81,0xEC) + [BitConverter]::GetBytes([int]$fn.sub_allocation_bytes)
    Assert-UnwindBytes -Actual $allocBytes -Expected $expectedAlloc -Description "SUB RSP immediate for $($fn.function_id)"
    $frameOps = @($prologueOperations | Where-Object { $_.kind -eq 'set_frame_pointer' })
    if ($frameOps.Count -ne 1) { Stop-Unwind "expected one SET_FPREG operation for $($fn.function_id)" }
    if ([int]$frameOps[0].instruction_start -ne $allocRelativeEnd -or [int]$frameOps[0].instruction_end -ne ($allocRelativeEnd + 8)) {
        Stop-Unwind "SET_FPREG instruction is not immediately after SUB RSP for $($fn.function_id)"
    }
    $frameStart = $start + [int]$frameOps[0].instruction_start
    $frameBytes = Get-UnwindBytes -Bytes $text -Start $frameStart -Length 8
    Assert-UnwindBytes -Actual $frameBytes -Expected ([byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0x00,0x00,0x00)) -Description "LEA RBP,[RSP+0xF0] for $($fn.function_id)"
    $homeOps = @($prologueOperations | Where-Object { $_.kind -eq 'parameter_home' })
    if ($homeOps.Count -gt 1) { Stop-Unwind "multiple parameter-home operation groups for $($fn.function_id)" }
    $formalPrologueEnd = [int]$frameOps[0].instruction_end
    if ($homeOps.Count -eq 1) {
        if ([int]$homeOps[0].instruction_start -ne $formalPrologueEnd) { Stop-Unwind "parameter homes do not follow SET_FPREG for $($fn.function_id)" }
        $formalPrologueEnd = [int]$homeOps[0].instruction_end
    }
    if ($prologueEnd -ne ($start + $formalPrologueEnd)) { Stop-Unwind "PrologueEndOffset does not match final prologue instruction for $($fn.function_id)" }
}
$combinedRanges = @($allRanges.ToArray()) + @($ledger.leaf_ranges | ForEach-Object { [pscustomobject]@{ start = [int]$_.code_start_offset; end = [int]$_.code_end_offset; id = [string]$_.symbol } })
$combinedRanges = @($combinedRanges | Sort-Object start)
for ($i = 0; $i -lt $combinedRanges.Count; $i++) {
    if ($combinedRanges[$i].start -lt 0 -or $combinedRanges[$i].end -le $combinedRanges[$i].start -or $combinedRanges[$i].end -gt $text.Length) {
        Stop-Unwind "invalid combined function/leaf range for $($combinedRanges[$i].id)"
    }
    if ($i -gt 0 -and $combinedRanges[$i - 1].end -gt $combinedRanges[$i].start) {
        Stop-Unwind "overlapping function/leaf ranges: $($combinedRanges[$i - 1].id), $($combinedRanges[$i].id)"
    }
}

$handlerEntries = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$handlerMapBytes = $null
if (-not [string]::IsNullOrWhiteSpace($HandlerMapPath)) {
    if (-not (Test-Path -LiteralPath $HandlerMapPath -PathType Leaf)) { Stop-Unwind "handler map not found: $HandlerMapPath" }
    $handlerMapPathFull = [IO.Path]::GetFullPath($HandlerMapPath)
    $handlerMapBytes = [IO.File]::ReadAllBytes($handlerMapPathFull)
    if ($handlerMapBytes.Length -gt 1048576) { Stop-Unwind 'handler map exceeds the 1 MiB profile limit' }
    $handlerMap = Get-Content -LiteralPath $handlerMapPathFull -Raw | ConvertFrom-Json
    $rootNames = @($handlerMap.PSObject.Properties.Name | Sort-Object)
    if (($rootNames -join '|') -cne 'handlers|schema_version') { Stop-Unwind 'handler-map root must contain only schema_version and handlers' }
    if ([int]$handlerMap.schema_version -ne 1) { Stop-Unwind 'unsupported handler-map schema version' }
    $functionBySymbol = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($candidate in $functions) {
        $candidateSymbol = [string]$candidate.symbol
        if ([string]::IsNullOrWhiteSpace($candidateSymbol) -or $functionBySymbol.ContainsKey($candidateSymbol)) { Stop-Unwind "empty or duplicate owned symbol '$candidateSymbol'" }
        $functionBySymbol.Add($candidateSymbol, $candidate)
    }
    $mapEntries = @($handlerMap.handlers)
    if ($mapEntries.Count -lt 1 -or $mapEntries.Count -gt 4096) { Stop-Unwind 'handler map must contain 1..4096 entries' }
    foreach ($mapping in $mapEntries) {
        $entryNames = @($mapping.PSObject.Properties.Name | Sort-Object)
        if (($entryNames -join '|') -cne 'function_symbol|handler_kind|handler_symbol') { Stop-Unwind 'each handler-map entry must contain only function_symbol, handler_kind and handler_symbol' }
        $functionSymbol = [string](Get-UnwindProperty -Object $mapping -Name 'function_symbol')
        $handlerSymbol = [string](Get-UnwindProperty -Object $mapping -Name 'handler_symbol')
        $kind = [string](Get-UnwindProperty -Object $mapping -Name 'handler_kind')
        if ([string]::IsNullOrWhiteSpace($functionSymbol) -or [string]::IsNullOrWhiteSpace($handlerSymbol)) { Stop-Unwind 'handler map symbols must be nonempty' }
        if (@('EHANDLER','UHANDLER','BOTH') -cnotcontains $kind) { Stop-Unwind "unsupported handler kind '$kind'; CHAININFO is not admitted" }
        if ($handlerEntries.ContainsKey($functionSymbol)) { Stop-Unwind "duplicate handler map entry for '$functionSymbol'" }
        if (-not $functionBySymbol.ContainsKey($functionSymbol)) { Stop-Unwind "unknown mapped unwind function '$functionSymbol'" }
        if (-not $functionBySymbol.ContainsKey($handlerSymbol)) { Stop-Unwind "handler target '$handlerSymbol' is not an owned same-image function" }
        $target = $functionBySymbol[$handlerSymbol]
        $targetStart = [UInt64]$target.code_start_offset
        $targetEnd = [UInt64]$target.code_end_offset
        if ($targetStart -ge $targetEnd -or $targetEnd -gt [UInt64]$text.Length) { Stop-Unwind "handler target '$handlerSymbol' is outside .text" }
        $rva64 = [UInt64]$peText.text_rva + $targetStart
        if ($rva64 -eq 0 -or $rva64 -gt [UInt32]::MaxValue) { Stop-Unwind "handler target '$handlerSymbol' has invalid image-relative RVA" }
        $flags = switch ($kind) { 'EHANDLER' {1} 'UHANDLER' {2} 'BOTH' {3} }
        $handlerEntries.Add($functionSymbol, [pscustomobject]@{flags=[int]$flags;handler_symbol=$handlerSymbol;handler_rva=[UInt32]$rva64})
    }
}
$scopeMapData=$null
if(-not [string]::IsNullOrWhiteSpace($ScopeMapPath)){
    if($handlerEntries.Count -eq 0){Stop-Unwind 'ScopeMapPath requires a nonempty EH/UH HandlerMapPath'}
    $ownedCodeFunctions=@($functions)+@($ledger.leaf_ranges)
    $scopeMapData=Read-SharEhScopeMap -Path $ScopeMapPath -HandlerEntries $handlerEntries -OwnedFunctions $ownedCodeFunctions -TextRva ([UInt32]$peText.text_rva) -TextSize ([UInt64]$text.Length)
}

$c4Manifest=$null
$c4ManifestBytes=$null
$c4Records=[Collections.Generic.List[object]]::new()
if(-not [string]::IsNullOrWhiteSpace($C4ProbeManifestPath)) {
    if(-not (Test-Path -LiteralPath $C4ProbeManifestPath -PathType Leaf)) { Stop-Unwind "C4 linked manifest not found: $C4ProbeManifestPath" }
    $c4ManifestPathFull=[IO.Path]::GetFullPath($C4ProbeManifestPath)
    $c4ManifestBytes=[IO.File]::ReadAllBytes($c4ManifestPathFull)
    $c4Manifest=[Text.Encoding]::UTF8.GetString($c4ManifestBytes) | ConvertFrom-Json
    $c4PayloadForHash=[ordered]@{}
    foreach($property in $c4Manifest.PSObject.Properties) { if($property.Name -cne 'integrity') { $c4PayloadForHash[$property.Name]=$property.Value } }
    $c4CanonicalPayload=ConvertTo-Json -InputObject $c4PayloadForHash -Depth 100 -Compress
    if([string]$c4Manifest.integrity.algorithm -cne 'SHA-256' -or [string]$c4Manifest.integrity.payloadSha256 -cne (Get-UnwindSha256 -Bytes ([Text.Encoding]::UTF8.GetBytes($c4CanonicalPayload)))) { Stop-Unwind 'C4 linked manifest payload integrity digest mismatch' }
    if([string]$c4Manifest.schema -cne 'sharnou.native.tri02c-c4-linked-probe-manifest.v1' -or [string]$c4Manifest.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED') { Stop-Unwind 'C4 linked manifest schema/disposition mismatch' }
    if([int]$c4Manifest.bodyInventory.runtimeFunctions -ne 136 -or @($c4Manifest.bodies).Count -ne 136 -or [int]$c4Manifest.codeLengthBytes -ne 7848) { Stop-Unwind 'C4 manifest does not contain the exact 136-body/7,848-byte code unit' }
    if([int]$c4Manifest.unwind.total_xdata_bytes -ne 552 -or [int]$c4Manifest.unwind.pdataRuntimeFunctionCount -ne 136) { Stop-Unwind 'C4 manifest xdata/pdata totals differ from the frozen 552/136 contract' }
    if([int]$c4Manifest.codeBaseOffset -le 0 -or ([int]$c4Manifest.codeBaseOffset % 16) -ne 0 -or ([int]$c4Manifest.codeBaseOffset+[int]$c4Manifest.codeLengthBytes) -gt $text.Length) { Stop-Unwind 'C4 linked code unit escapes .text or is not positively 16-byte aligned' }
    $gapStart=[int]$c4Manifest.alignmentGap.startOffset; $gapLength=[int]$c4Manifest.alignmentGap.sizeBytes
    if($gapLength -lt 0 -or $gapLength -gt 15 -or [int]$c4Manifest.alignmentGap.pdataEntryCount -ne 0 -or $c4Manifest.alignmentGap.runtimeFunctionEntry -ne $false) { Stop-Unwind 'C4 alignment gap metadata is invalid or claims a pdata record' }
    if($gapLength -eq 0) { if($gapStart -ne -1) { Stop-Unwind 'zero-length C4 alignment gap must use startOffset=-1' } }
    else {
        if($gapStart -lt 0 -or ($gapStart+$gapLength) -ne [int]$c4Manifest.codeBaseOffset) { Stop-Unwind 'C4 alignment gap does not end at code-unit base' }
        $gapBytes=Get-UnwindBytes -Bytes $text -Start $gapStart -Length $gapLength
        foreach($gapByte in $gapBytes) { if($gapByte -ne 0x90) { Stop-Unwind 'C4 alignment gap contains a non-NOP byte' } }
    }
    $c4Code=Get-UnwindBytes -Bytes $text -Start ([int]$c4Manifest.codeBaseOffset) -Length ([int]$c4Manifest.codeLengthBytes)
    if((Get-UnwindSha256 -Bytes $c4Code) -cne [string]$c4Manifest.codeUnitSha256) { Stop-Unwind 'C4 linked code-unit hash differs from raw .text' }
    if((Get-UnwindSha256 -Bytes $text) -cne [string]$c4Manifest.finalTextSha256) { Stop-Unwind 'C4 final .text hash differs from linked manifest' }
    $dispatcher=@($c4Manifest.bodies | Where-Object { $_.kind -ceq 'dispatcher' -and $_.symbol -ceq '__c4_dispatcher' })
    if($dispatcher.Count -ne 1) { Stop-Unwind 'C4 unwind inventory must contain exactly one dispatcher' }
    $expectedDispatcher=[byte[]]@(0x01,0x0B,0x03,0x05,0x0B,0xF2,0x04,0x03,0x01,0x50,0x00,0x00)
    $expectedLeaf=[byte[]]@(0x01,0x00,0x00,0x00)
    foreach($body in @($c4Manifest.bodies | Sort-Object { [int]$_.startOffset })) {
        $previousC4End=if($null -eq $previousC4End){[int]$c4Manifest.codeBaseOffset}else{[int]$previousC4End}
        $symbol=[string]$body.symbol; $start=[int]$body.startOffset; $end=[int]$body.endOffset
        if($start -lt [int]$c4Manifest.codeBaseOffset -or $end -le $start -or $end -gt ([int]$c4Manifest.codeBaseOffset+[int]$c4Manifest.codeLengthBytes) -or $start -lt [int]$previousC4End) { Stop-Unwind "invalid, overlapping, or unordered C4 runtime function range: $symbol" }
        $previousC4End=$end
        $rawBody=Get-UnwindBytes -Bytes $text -Start $start -Length ($end-$start)
        if((Get-UnwindSha256 -Bytes $rawBody) -cne [string]$body.sha256) { Stop-Unwind "C4 body SHA-256 mismatch: $symbol" }
        if([string]$body.kind -ceq 'dispatcher') {
            if($start -ne [int]$c4Manifest.codeBaseOffset) { Stop-Unwind 'C4 dispatcher does not begin at code-unit base' }
            Assert-UnwindBytes -Actual (Get-UnwindBytes -Bytes $text -Start $start -Length 11) -Expected ([byte[]]@(0x55,0x48,0x89,0xE5,0x48,0x81,0xEC,0x80,0x00,0x00,0x00)) -Description 'C4 dispatcher 0x80-frame prologue'
            $epilogueOffset=$start+[int]$c4Manifest.dispatcher.mainEpilogueOffset
            Assert-UnwindBytes -Actual (Get-UnwindBytes -Bytes $text -Start $epilogueOffset -Length 9) -Expected ([byte[]]@(0x48,0x81,0xC4,0x80,0x00,0x00,0x00,0x5D,0xC3)) -Description 'C4 dispatcher main epilogue'
            $unwindBytes=$expectedDispatcher        } else {
            if([string]$body.unwindInfoHex -cne '01 00 00 00' -or [int]$body.unwindOperationCount -ne 0) { Stop-Unwind "C4 frameless runtime body has unexpected unwind operations: $symbol" }
            $unwindBytes=$expectedLeaf
        }
        if([string]$body.unwindInfoHex -replace '\s','' -cne ([BitConverter]::ToString($unwindBytes)).Replace('-','')) { Stop-Unwind "C4 UNWIND_INFO bytes differ from frozen record for $symbol" }
    }
    if(@($c4Manifest.bodies | Where-Object { $_.kind -ceq 'frameless_initializer' }).Count -ne 1 -or @($c4Manifest.bodies | Where-Object { $_.kind -ceq 'contract_thunk' }).Count -ne 26 -or @($c4Manifest.bodies | Where-Object { $_.kind -ceq 'fallback_thunk' }).Count -ne 108) { Stop-Unwind 'C4 body-kind inventory mismatch' }
}
$binary = [Collections.Generic.List[byte]]::new()
$manifestRecords = [Collections.Generic.List[object]]::new()
foreach ($fn in ($functions | Sort-Object code_start_offset)) {
    $prologueSize = [int]$fn.prologue_end_offset - [int]$fn.code_start_offset
    $operationRecords = New-LedgerUnwindOperations -Function $fn
    $handlerFlags=0;$handlerSymbol='';$handlerRva=[UInt32]0
    if($handlerEntries.ContainsKey([string]$fn.symbol)){
        $config=$handlerEntries[[string]$fn.symbol];$handlerFlags=[int]$config.flags
        $handlerSymbol=[string]$config.handler_symbol;$handlerRva=[UInt32]$config.handler_rva
    }
    $encoded = Encode-UnwindInfoRecord -SizeOfProlog $prologueSize -FrameRegister ([int]$fn.frame_register) -FrameOffset ([int]$fn.frame_offset) -Operations $operationRecords -HandlerFlags $handlerFlags -HandlerRva $handlerRva -HandlerSymbol $handlerSymbol
    $handlerDataInfo=$null
    $recordBytes=[Collections.Generic.List[byte]]::new()
    $recordBytes.AddRange([byte[]]$encoded.bytes)
    if($null -ne $scopeMapData -and $handlerFlags -ne 0){
        if(-not $scopeMapData.entries.ContainsKey([string]$fn.symbol)){Stop-Unwind "missing SHAR_EH_DATA_V1 entry for '$($fn.symbol)'"} 
        $handlerDataInfo=$scopeMapData.entries[[string]$fn.symbol]
        $recordBytes.AddRange([byte[]]$handlerDataInfo.bytes)
    }
    $recordArray=[byte[]]$recordBytes.ToArray()
    $recordDigest=Get-UnwindSha256 -Bytes $recordArray
    $offset = $binary.Count
    $binary.AddRange($recordArray)
    $recordEntry = [pscustomobject][ordered]@{
        function_id = [string]$fn.function_id
        symbol = [string]$fn.symbol
        code_start_offset = [int]$fn.code_start_offset
        code_end_offset = [int]$fn.code_end_offset
        prologue_size = $prologueSize
        frame_register = [int]$encoded.frame_register
        frame_offset = [int]$encoded.frame_offset
        count_of_codes = [int]$encoded.count_of_codes
        sidecar_offset = $offset
        record_size_bytes = [int]$recordArray.Length
        unwind_info_hex = ([BitConverter]::ToString($recordArray)).Replace('-', '').ToLowerInvariant()
        unwind_info_sha256 = [string]$recordDigest
        operation_records = @($encoded.operations)
        slots_hex = [string]$encoded.slots_hex
    }
    if($handlerEntries.Count -gt 0){
        $recordEntry | Add-Member -NotePropertyName handler_flags -NotePropertyValue ([int]$encoded.handler_flags)
        $recordEntry | Add-Member -NotePropertyName handler_symbol -NotePropertyValue $encoded.handler_symbol
        $recordEntry | Add-Member -NotePropertyName handler_rva -NotePropertyValue $encoded.handler_rva
        $recordEntry | Add-Member -NotePropertyName handler_rva_offset -NotePropertyValue $encoded.handler_rva_offset
    }
    if($null -ne $scopeMapData){
        $recordEntry | Add-Member -NotePropertyName handler_data_offset -NotePropertyValue $(if($null -eq $handlerDataInfo){$null}else{[int]$encoded.handler_rva_offset+4})
        $recordEntry | Add-Member -NotePropertyName handler_data_size_bytes -NotePropertyValue $(if($null -eq $handlerDataInfo){$null}else{[int]$handlerDataInfo.total_size_bytes})
        $recordEntry | Add-Member -NotePropertyName handler_data_sha256 -NotePropertyValue $(if($null -eq $handlerDataInfo){$null}else{[string]$handlerDataInfo.sha256})
        $recordEntry | Add-Member -NotePropertyName handler_data_hex -NotePropertyValue $(if($null -eq $handlerDataInfo){$null}else{[string]$handlerDataInfo.hex})
        $recordEntry | Add-Member -NotePropertyName handler_scope_count -NotePropertyValue $(if($null -eq $handlerDataInfo){$null}else{[int]$handlerDataInfo.scope_count})
        $recordEntry | Add-Member -NotePropertyName function_begin_rva -NotePropertyValue ([UInt32]([UInt64]$peText.text_rva+[UInt64]$fn.code_start_offset))
        $recordEntry | Add-Member -NotePropertyName function_end_rva -NotePropertyValue ([UInt32]([UInt64]$peText.text_rva+[UInt64]$fn.code_end_offset))
    }
    $manifestRecords.Add($recordEntry)
}
if($null -ne $c4Manifest) {
    $dispatcherRecordBytes=[byte[]]@(0x01,0x0B,0x03,0x05,0x0B,0xF2,0x04,0x03,0x01,0x50,0x00,0x00)
    $leafRecordBytes=[byte[]]@(0x01,0x00,0x00,0x00)
    foreach($body in @($c4Manifest.bodies | Sort-Object { [int]$_.startOffset })) {
        $recordBytes=if([string]$body.kind -ceq 'dispatcher'){$dispatcherRecordBytes}else{$leafRecordBytes}
        if(($binary.Count % 4) -ne 0) { Stop-Unwind 'ordinary unwind sidecar ended at a non-DWORD boundary before C4 append' }
        $offset=$binary.Count
        $binary.AddRange([byte[]]$recordBytes)
        $c4Entry=[pscustomobject][ordered]@{
            symbol=[string]$body.symbol
            kind=[string]$body.kind
            code_start_offset=[int]$body.startOffset
            code_end_offset=[int]$body.endOffset
            prologue_size=if([string]$body.kind -ceq 'dispatcher'){11}else{0}
            count_of_codes=if([string]$body.kind -ceq 'dispatcher'){3}else{0}
            frame_register=if([string]$body.kind -ceq 'dispatcher'){5}else{0}
            frame_offset=0
            sidecar_offset=$offset
            record_size_bytes=$recordBytes.Length
            unwind_info_hex=([BitConverter]::ToString($recordBytes)).Replace('-','').ToLowerInvariant()
            unwind_info_sha256=Get-UnwindSha256 -Bytes $recordBytes
            independent_runtime_function=$true
        }
        $c4Records.Add($c4Entry)
    }
    if($c4Records.Count -ne 136) { Stop-Unwind "C4 unwind record count must equal 136; actual=$($c4Records.Count)" }
    $c4Bytes=[int]($c4Records | Measure-Object -Property record_size_bytes -Sum).Sum
    if($c4Bytes -ne 552) { Stop-Unwind "C4 xdata contribution must equal 552 bytes; actual=$c4Bytes" }
}
$ledgerBytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($LedgerPath))
$manifest = [pscustomobject][ordered]@{
    schema_version = 1
    encoder_profile = 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO'
    image_kind = [string]$ledger.image_kind
    source_commit = [string]$ledger.source_commit
    text_sha256 = [string]$ledger.text_sha256
    text_size_bytes = [int]$ledger.text_size_bytes
    source_ledger_sha256 = Get-UnwindSha256 -Bytes $ledgerBytes
    binary_sha256 = Get-UnwindSha256 -Bytes $binary.ToArray()
    binary_size_bytes = [int]$binary.Count
    records_dword_aligned = $true
    record_count = [int]$manifestRecords.Count
    records = @($manifestRecords.ToArray())
    c4_runtime_function_count = [int]$c4Records.Count
    c4_xdata_bytes = if($null -eq $c4Manifest){0}else{[int]($c4Records | Measure-Object -Property record_size_bytes -Sum).Sum}
    c4_records = @($c4Records.ToArray())
    c4_linked_manifest_sha256 = if($null -eq $c4ManifestBytes){$null}else{Get-UnwindSha256 -Bytes $c4ManifestBytes}
    leaf_ranges_omitted = @($ledger.leaf_ranges | ForEach-Object { [pscustomobject]@{ symbol = [string]$_.symbol; reason = 'verified leaf function has no stack allocation or nonvolatile save and needs no UNWIND_INFO' } })
    pe_exception_directory_emitted = $false
    pe_pdata_emitted = $false
    pe_xdata_emitted = $false
}
if($handlerEntries.Count -gt 0){
    $manifest.schema_version=2
    $manifest.encoder_profile='AMD64_UNWIND_INFO_V1_HANDLER_EXTENSION'
    $manifest | Add-Member -NotePropertyName handler_data_profile -NotePropertyValue 'PENDING_NC3B4B2'
    $manifest | Add-Member -NotePropertyName native_dispatch_enabled -NotePropertyValue $false
    $mapHasher=[Security.Cryptography.SHA256]::Create()
    try{$mapDigest=([BitConverter]::ToString($mapHasher.ComputeHash($handlerMapBytes))).Replace('-','').ToLowerInvariant()}finally{$mapHasher.Dispose()}
    $manifest | Add-Member -NotePropertyName handler_map_sha256 -NotePropertyValue $mapDigest
}
if($null -ne $scopeMapData){
    $manifest.schema_version=3
    $manifest.encoder_profile='AMD64_UNWIND_INFO_V1_HANDLER_DATA_V1'
    $manifest.handler_data_profile='SHAR_EH_DATA_V1'
    $manifest | Add-Member -NotePropertyName scope_map_sha256 -NotePropertyValue ([string]$scopeMapData.source_sha256)
    $manifest | Add-Member -NotePropertyName text_rva -NotePropertyValue ([UInt32]$peText.text_rva)
    $manifest | Add-Member -NotePropertyName scope_map_size_bytes -NotePropertyValue ([int]$scopeMapData.source_size_bytes)
    $manifest.native_dispatch_enabled=$false
}
$binaryPath = [IO.Path]::GetFullPath($BinaryOutputPath)
$manifestPath = [IO.Path]::GetFullPath($ManifestOutputPath)
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($binaryPath)) | Out-Null
[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($manifestPath)) | Out-Null
[IO.File]::WriteAllBytes($binaryPath, $binary.ToArray())
[IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 24), [Text.UTF8Encoding]::new($false))
Write-Host ("NC.3B.3B UNWIND_INFO encoder: PASS; functions={0}; bytes={1}; binary_sha256={2}" -f $manifestRecords.Count,$binary.Count,$manifest.binary_sha256)
Write-Host ("UNWIND_INFO sidecars: $binaryPath ; $manifestPath")
