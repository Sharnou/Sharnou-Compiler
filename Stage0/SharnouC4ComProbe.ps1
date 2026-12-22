#requires -Version 7.0
<#
.SYNOPSIS
    C4 TRI-0.2C runtime-probe code-unit producer (Part 1).

.DESCRIPTION
    Dot-source this file to obtain the Part-1 producer functions. It creates
    the frameless interface initializer, 26 contract tail-thunks, 108
    deduplicated fallback-slot thunks, dispatcher-local reference/pipeline
    helpers, and the derived 16-interface / 280-cell vtable map.

    The helpers are embedded inside the single framed __c4_dispatcher body.
    They are not additional independently-unwound functions. This preserves
    the exact 136-body inventory: dispatcher + initializer + 26 contract
    thunks + 108 fallback thunks.

    Contract thunks carry one unresolved internal rel32 to __c4_dispatcher.
    Resolve the fixups only after the dispatcher and Part-1 bytes have their
    final offsets in the .text buffer.
#>

function New-SharnouC4AsmState {
    [CmdletBinding()]
    param()
    return [pscustomobject]@{
        Code   = [System.Collections.Generic.List[byte]]::new()
        Labels = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
        Fixups = [System.Collections.Generic.List[object]]::new()
    }
}

function Add-SharnouC4AsmBytes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object] $Assembler,
        [Parameter(Mandatory)][byte[]] $Bytes
    )
    foreach ($value in $Bytes) { [void]$Assembler.Code.Add([byte]$value) }
}

function Add-SharnouC4AsmLabel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object] $Assembler,
        [Parameter(Mandatory)][string] $Name
    )
    if ($Assembler.Labels.ContainsKey($Name)) { throw "C4 assembler label is duplicated: $Name" }
    $Assembler.Labels.Add($Name, [int]$Assembler.Code.Count)
}

function Add-SharnouC4AsmRel32 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object] $Assembler,
        [Parameter(Mandatory)][string] $Target,
        [Parameter(Mandatory)][ValidateSet('Jmp','Call','Jcc')][string] $Kind,
        [byte] $Condition = 0x84
    )
    switch ($Kind) {
        'Jmp'  { Add-SharnouC4AsmBytes -Assembler $Assembler -Bytes ([byte[]]@(0xE9)) }
        'Call' { Add-SharnouC4AsmBytes -Assembler $Assembler -Bytes ([byte[]]@(0xE8)) }
        'Jcc'  { Add-SharnouC4AsmBytes -Assembler $Assembler -Bytes ([byte[]]@(0x0F, $Condition)) }
    }
    $dispOffset = [int]$Assembler.Code.Count
    Add-SharnouC4AsmBytes -Assembler $Assembler -Bytes ([byte[]]@(0,0,0,0))
    [void]$Assembler.Fixups.Add([pscustomobject]@{
        dispOffset = $dispOffset
        target = $Target
        kind = $Kind
        condition = if ($Kind -eq 'Jcc') { [int]$Condition } else { $null }
    })
}

function Complete-SharnouC4AsmState {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object] $Assembler)
    $bytes = [byte[]]$Assembler.Code.ToArray()
    foreach ($fixup in $Assembler.Fixups) {
        if (-not $Assembler.Labels.ContainsKey([string]$fixup.target)) {
            throw "Unresolved local C4 helper label: $($fixup.target)"
        }
        $targetOffset = [long]$Assembler.Labels[[string]$fixup.target]
        $dispOffset = [int]$fixup.dispOffset
        $displacement = $targetOffset - ([long]$dispOffset + 4)
        if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) {
            throw "C4 helper rel32 overflow: $($fixup.target) displacement=$displacement"
        }
        $patch = [BitConverter]::GetBytes([int32]$displacement)
        [Array]::Copy($patch, 0, $bytes, $dispOffset, 4)
    }
    return [pscustomobject]@{
        Bytes = $bytes
        Labels = $Assembler.Labels
        LocalFixups = @($Assembler.Fixups.ToArray())
    }
}

function Get-SharnouC4Sha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]] $Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-SharnouC4ByteSlice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][byte[]] $Bytes,
        [Parameter(Mandatory)][int] $Start,
        [Parameter(Mandatory)][int] $Length
    )
    if ($Start -lt 0 -or $Length -lt 0 -or ([long]$Start + [long]$Length) -gt $Bytes.Length) {
        throw "C4 body byte range is outside the code buffer: start=$Start length=$Length total=$($Bytes.Length)"
    }
    $slice = [byte[]]::new($Length)
    if ($Length -gt 0) { [Array]::Copy($Bytes, $Start, $slice, 0, $Length) }
    return $slice
}

function New-SharnouC4InitializerBytes {
    [CmdletBinding()]
    param()

    # Microsoft x64 ABI, frameless leaf:
    # RCX=obj header, RDX=vtable, R8D=view id, R9=trace ring.
    # [RSP+28]=trace header, [RSP+30]=IID table, [RSP+38]=canonical pool,
    # [RSP+40]=map backing, [RSP+48]=pipeline table.
    # Only volatile RAX/R10 and incoming argument registers are used.
    $a = New-SharnouC4AsmState
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x89,0x11))                         # mov [rcx],rdx
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x44,0x89,0x41,0x08))                   # mov [rcx+08],r8d
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0x41,0x83,0xF8,0x01))         # xor eax,eax; cmp r8d,1
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x0F,0x94,0xC0,0x89,0x41,0x0C))         # sete al; mov [rcx+0c],eax
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xC7,0x41,0x10,0,0,0,0))                # pipeline_held_count=0
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xC7,0x41,0x14,0,0,0,0))                # hresult_mode=0
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x54,0x24,0x28,0x4C,0x89,0x51,0x18)) # trace header
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x89,0x49,0x20))                   # trace ring from R9
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x54,0x24,0x30,0x4C,0x89,0x51,0x28)) # IID table
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x54,0x24,0x38,0x4C,0x89,0x51,0x30)) # canonical child pool
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x54,0x24,0x40,0x4C,0x89,0x51,0x38)) # map backing
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xC7,0x41,0x40,0,0,0,0))              # lease state idle
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xC7,0x41,0x44,0,0,0,0))              # lease subresource zero
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0xC7,0x41,0x48,0,0,0,0))         # lease resource null
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x54,0x24,0x48,0x4C,0x89,0x51,0x50)) # pipeline table
    # Header reserved qwords [58..6f] must remain zero.
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0xC7,0x41,0x58,0,0,0,0))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0xC7,0x41,0x60,0,0,0,0))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0xC7,0x41,0x68,0,0,0,0))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xC3))
    $completed = Complete-SharnouC4AsmState $a
    if ($completed.Bytes.Length -lt 1 -or $completed.Bytes[$completed.Bytes.Length - 1] -ne 0xC3) {
        throw 'C4 initializer must terminate with RET.'
    }
    if (@($completed.LocalFixups).Count -ne 0) {
        throw 'C4 initializer must be frameless and contain no internal calls or branches.'
    }
    return $completed.Bytes
}

function New-SharnouC4DispatcherHelperBlock {
    [CmdletBinding()]
    param()

    $a = New-SharnouC4AsmState

    # BoundedAddRef: RCX=view header. EAX=count, EDX=status (0/1/2),
    # CF=0 success / CF=1 failure. All updates use a bounded LOCK CMPXCHG.
    Add-SharnouC4AsmLabel $a 'C4Helper_BoundedAddRef'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x59,0x30))                   # mov r11,[rcx+30]
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Retry'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x45,0x8B,0x53,0x0C,0x45,0x85,0xD2)) # mov r10d,[r11+0c]; test
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Corrupt' Jcc 0x84               # jz corrupt
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x41,0x81,0xFA,0xFE,0xFF,0xFF,0xFF)) # cmp r10d,fffffffe
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Corrupt' Jcc 0x87               # ja corrupt (ffffffff)
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Saturated' Jcc 0x84             # je saturated
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x44,0x89,0xD0,0x41,0x8D,0x52,0x01)) # eax=r10d; edx=r10d+1
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xF0,0x41,0x0F,0xB1,0x53,0x0C))       # lock cmpxchg [r11+0c],edx
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Retry' Jcc 0x85                 # jne retry
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0xD0,0x4C,0x39,0xD9))         # eax=new; cmp rcx,r11 (view 1 is authoritative)
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Success' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))                   # update only noncanonical view snapshot
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Success'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xD2,0xF8,0xC3))             # edx=0; clc; ret
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Corrupt'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x89,0xDA,0xF0,0x41,0xFF,0x82,0x3C,0x69,0x00,0x00)) # R10=frame; exact LOCK INC corrupt diagnostic
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0x4C,0x39,0xD9))         # corrupt: do not store over canonical atomic count
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Corrupt_NoSnapshot' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Corrupt_NoSnapshot'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xBA,0x01,0x00,0x00,0x00,0xF9,0xC3))
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Saturated'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x89,0xDA,0xF0,0x41,0xFF,0x82,0x40,0x69,0x00,0x00)) # R10=frame; exact LOCK INC saturation diagnostic
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xB8,0xFE,0xFF,0xFF,0xFF,0x4C,0x39,0xD9))
    Add-SharnouC4AsmRel32 $a 'C4Helper_AddRef_Saturated_NoSnapshot' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))
    Add-SharnouC4AsmLabel $a 'C4Helper_AddRef_Saturated_NoSnapshot'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xBA,0x02,0x00,0x00,0x00,0xF9,0xC3))

    # BoundedRelease: host-owned anchor count 1 is never decremented.
    Add-SharnouC4AsmLabel $a 'C4Helper_BoundedRelease'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x8B,0x59,0x30))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Retry'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x45,0x8B,0x53,0x0C,0x45,0x85,0xD2))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Corrupt' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x41,0x81,0xFA,0xFE,0xFF,0xFF,0xFF))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Corrupt' Jcc 0x87
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x41,0x83,0xFA,0x01))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Anchor' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x44,0x89,0xD0,0x41,0x8D,0x52,0xFF))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xF0,0x41,0x0F,0xB1,0x53,0x0C))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Retry' Jcc 0x85
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0xD0,0x4C,0x39,0xD9))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Success' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Success'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xD2,0xF8,0xC3))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Anchor'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0x4C,0x39,0xD9))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Anchor_NoSnapshot' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Anchor_NoSnapshot'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xD2,0xF8,0xC3))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Corrupt'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x89,0xDA,0xF0,0x41,0xFF,0x82,0x3C,0x69,0x00,0x00))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0x4C,0x39,0xD9))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Release_Corrupt_NoSnapshot' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x89,0x41,0x0C))
    Add-SharnouC4AsmLabel $a 'C4Helper_Release_Corrupt_NoSnapshot'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xBA,0x01,0x00,0x00,0x00,0xF9,0xC3))

    # ReplacePipelineSlot: RCX=context, EDX=slot[0..6], R8=new pointer.
    # Persistent scratch is outside the dispatcher outgoing-call home area:
    # [RBP-40]=context and [RBP-28]=slot. AddRef precedes publication;
    # XCHG is atomic; occupancy changes only for nullness transitions.
    Add-SharnouC4AsmLabel $a 'C4Helper_ReplacePipelineSlot'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x83,0xFA,0x07))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_Done' Jcc 0x83                # jae unsupported
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x89,0x4D,0xC0,0x89,0x55,0xD8))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x85,0xC0))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_Publish' Jcc 0x84             # null incoming
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4C,0x89,0xC1))                     # mov rcx,r8
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xEC,0x28))                # nested-call shadow space + Win64 alignment
    Add-SharnouC4AsmRel32 $a 'C4Helper_BoundedAddRef' Call
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x41,0x0F,0x92,0xC1))                # setc r9b before stack restore
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xC4,0x28,0x45,0x84,0xC9)) # restore RSP; test r9b
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_AcquireFailed' Jcc 0x85       # jnz: do not publish
    Add-SharnouC4AsmLabel $a 'C4Helper_Replace_Publish'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x4C,0x8B,0x59,0x50,0x8B,0x55,0xD8,0x4C,0x89,0xC0))
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x49,0x87,0x04,0xD3))                # xchg [r11+rdx*8],rax
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x85,0xC0))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_OldNonNull' Jcc 0x85
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x85,0xC0))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_AfterOccupancy' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xF0,0xFF,0x41,0x10))                # LOCK INC occupancy
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_AfterOccupancy' Jmp
    Add-SharnouC4AsmLabel $a 'C4Helper_Replace_OldNonNull'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x4D,0x85,0xC0))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_AfterOccupancy' Jcc 0x85
    Add-SharnouC4AsmBytes $a ([byte[]]@(0xF0,0xFF,0x49,0x10))                # LOCK DEC occupancy
    Add-SharnouC4AsmLabel $a 'C4Helper_Replace_AfterOccupancy'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x85,0xC0))
    Add-SharnouC4AsmRel32 $a 'C4Helper_Replace_Done' Jcc 0x84
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x89,0xC1))                     # RCX=old pointer
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xEC,0x28))
    Add-SharnouC4AsmRel32 $a 'C4Helper_BoundedRelease' Call
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xC4,0x28))
    Add-SharnouC4AsmLabel $a 'C4Helper_Replace_Done'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0xC3))
    Add-SharnouC4AsmLabel $a 'C4Helper_Replace_AcquireFailed'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0xC3))

    # ClearPipeline: atomically exchange each of seven slots with null.
    # Every non-null removed pointer gets one occupancy decrement and one
    # bounded Release. No unconditional zero of the aggregate counter.
    Add-SharnouC4AsmLabel $a 'C4Helper_ClearPipeline'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x89,0x4D,0xC0,0x4C,0x8B,0x59,0x50,0x4D,0x85,0xDB))
    Add-SharnouC4AsmRel32 $a 'C4Helper_ClearPipeline_Done' Jcc 0x84
    for ($slot = 0; $slot -lt 7; $slot++) {
        $nextLabel = 'C4Helper_ClearPipeline_Next_' + $slot.ToString('D1')
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0))
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x49,0x87,0x43,[byte]($slot * 8))) # xchg [r11+disp8],rax
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x85,0xC0))
        Add-SharnouC4AsmRel32 $a $nextLabel Jcc 0x84
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0xF0,0xFF,0x49,0x10)) # context; LOCK DEC occupancy
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x89,0xC1))               # RCX=removed pointer
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xEC,0x28))          # nested-call shadow space + alignment
        Add-SharnouC4AsmRel32 $a 'C4Helper_BoundedRelease' Call
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x83,0xC4,0x28))
        Add-SharnouC4AsmBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x4C,0x8B,0x59,0x50)) # restore context/table
        Add-SharnouC4AsmLabel $a $nextLabel
    }
    Add-SharnouC4AsmLabel $a 'C4Helper_ClearPipeline_Done'
    Add-SharnouC4AsmBytes $a ([byte[]]@(0x31,0xC0,0xC3))

    $completed = Complete-SharnouC4AsmState $a
    foreach ($required in @('C4Helper_BoundedAddRef','C4Helper_BoundedRelease','C4Helper_ReplacePipelineSlot','C4Helper_ClearPipeline')) {
        if (-not $completed.Labels.ContainsKey($required)) {
            throw "C4 dispatcher helper block omitted required symbol: $required"
        }
    }

    return [pscustomobject]@{
        Bytes = $completed.Bytes
        Labels = $completed.Labels
        LabelsAreRelativeToHelperBlock = $true
        LocalRel32Fixups = @($completed.LocalFixups)
        LocalRel32FixupsAlreadyResolved = $true
        Sha256 = (Get-SharnouC4Sha256 -Bytes $completed.Bytes)
        EmbeddedInDispatcher = $true
        SeparateRuntimeFunctionBodies = 0
        ScratchContract = [pscustomobject]@{
            savedContext = '[RBP-0x40]'
            savedSlot = '[RBP-0x28]'
            dispatcherOwnedLocalsPreserved = @('[RBP-0x50] frame_base','[RBP-0x58] ordinal','[RBP-0x38] trace_pointer','[RBP-0x2C] sequence_index')
            outgoingHomeAreaNotUsedForPersistentScratch = $true
        }
        LocalRel32FixupsResolved = $true
    }
}

function New-SharnouC4BodyRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Symbol,
        [Parameter(Mandatory)][string] $Kind,
        [Parameter(Mandatory)][int] $StartOffset,
        [Parameter(Mandatory)][byte[]] $BodyBytes,
        [object[]] $InternalRel32Fixups = @(),
        [object[]] $ResolvedTargets = @(),
        [string] $Sha256State = 'FINAL_NO_EXTERNAL_FIXUPS'
    )
    return [pscustomobject]@{
        symbol = $Symbol
        kind = $Kind
        startOffset = $StartOffset
        endOffset = [int]($StartOffset + $BodyBytes.Length)
        sizeBytes = [int]$BodyBytes.Length
        sha256 = (Get-SharnouC4Sha256 -Bytes $BodyBytes)
        sha256State = $Sha256State
        internalRel32Fixups = @($InternalRel32Fixups)
        resolvedTargets = @($ResolvedTargets)
    }
}

function New-SharnouC4ComProbePart1 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $PolicyPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $FrameManifestPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string] $ComContractsPath,
        [Parameter(Mandatory)][ValidateRange(1,2147483647)][int] $CodeBaseOffset
    )

    foreach ($path in @($PolicyPath,$FrameManifestPath,$ComContractsPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "C4 Part-1 input file is missing: $path" }
    }
    try {
        $policy = Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        $frame = Get-Content -LiteralPath $FrameManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        $contracts = Get-Content -LiteralPath $ComContractsPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    }
    catch { throw "C4 Part-1 could not parse a required JSON contract: $($_.Exception.Message)" }

    if ($policy.schema -cne 'sharnou.native.tri02c-com-runtime-probe-policy.v1') { throw 'C4 Part-1 policy schema mismatch.' }
    if ($frame.schema -cne 'sharnou.native.tri02c-com-runtime-probe-frame.v4_1') { throw 'C4 Part-1 frame-manifest schema mismatch.' }
    if ($contracts.schema -cne 'sharnou.native.win64-d3d11-com-contracts.v1') { throw 'C4 Part-1 COM-contract schema mismatch.' }
    if ($policy.enableSwitch -cne '-EnableTri02cC4RuntimeProbe') { throw 'C4 Part-1 enable-switch binding differs from the committed policy.' }
    $close01Gate = $policy.qualificationEvidence.close01Gate
    if ([string]$policy.candidateReadiness -cne 'READY_FOR_ACCEPTANCE_AUDIT' -or
        [string]$policy.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or
        $close01Gate.candidateEvidenceExecutionAuthorized -ne $true -or
        $close01Gate.qualificationPromotionAuthorized -ne $false) {
        throw 'C4 Part-1 rejected a policy that is not in the CLOSE-02 evidence-only authorization state.'
    }
    if ([int]$frame.frame.totalSizeBytes -ne 27040 -or [int]$frame.frame.alignmentBytes -ne 16) {
        throw 'C4 Part-1 requires the exact v4.1 27,040-byte, 16-byte-aligned frame.'
    }
    if ([int]$policy.codeUnit.expectedBodyCount -ne 136) { throw 'C4 policy body inventory no longer describes the required 136-body image.' }
    if ([int]$policy.codeUnit.bodyInventory.contractThunks.count -ne 26 -or
        [int]$policy.codeUnit.bodyInventory.fallbackThunks.count -ne 108 -or
        [int]$policy.codeUnit.bodyInventory.initializer.count -ne 1 -or
        [int]$policy.codeUnit.bodyInventory.dispatcher.count -ne 1) {
        throw 'C4 policy body inventory changed; stop and reconcile the producer contract.'
    }

    $vtableRegion = @($frame.frame.regions | Where-Object { $_.name -ceq 'vtable_storage' })
    $headerRegion = @($frame.frame.regions | Where-Object { $_.name -ceq 'object_headers' })
    if ($vtableRegion.Count -ne 1 -or [int]$vtableRegion[0].offsetBytes -ne 1792 -or
        [int]$vtableRegion[0].sizeBytes -ne 2240 -or [int]$vtableRegion[0].count -ne 280 -or
        [int]$vtableRegion[0].strideBytes -ne 8) {
        throw 'C4 Part-1 vtable storage region is not the frozen 280-cell frame region.'
    }
    if ($headerRegion.Count -ne 1 -or [int]$headerRegion[0].offsetBytes -ne 0 -or
        [int]$headerRegion[0].count -ne 16 -or [int]$headerRegion[0].strideBytes -ne 112) {
        throw 'C4 Part-1 object-header region is not the frozen 16 x 112-byte region.'
    }

    # Translate 1-based C4 policy ordinals to the pinned COM contract IDs.
    $ordinalByContract = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
    foreach ($entry in $policy.methodPolicies.PSObject.Properties) {
        $ordinal = [int]$entry.Name
        $contractId = [string]$entry.Value.contract
        if ($ordinal -lt 1 -or $ordinal -gt 26 -or [string]::IsNullOrWhiteSpace($contractId)) {
            throw "Invalid policy method entry: $($entry.Name)"
        }
        if ($ordinalByContract.ContainsKey($contractId)) { throw "Duplicate policy contract ordinal: $contractId" }
        $ordinalByContract.Add($contractId, $ordinal)
    }
    if ($ordinalByContract.Count -ne 26 -or @($contracts.methods).Count -ne 26) {
        throw 'C4 Part-1 requires a one-to-one 26-method contract/policy mapping.'
    }

    $directMethodByInterfaceSlot = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($method in $contracts.methods) {
        $contractId = [string]$method.contractId
        if (-not $ordinalByContract.ContainsKey($contractId)) { throw "COM contract method has no policy ordinal: $contractId" }
        $slotKey = ([string]$method.interface) + '|' + ([int]$method.slot).ToString()
        if ($directMethodByInterfaceSlot.ContainsKey($slotKey)) { throw "Duplicate direct COM contract cell: $slotKey" }
        $directMethodByInterfaceSlot.Add($slotKey, [pscustomobject]@{
            ordinal = [int]$ordinalByContract[$contractId]
            contractId = $contractId
        })
    }

    # The committed policy binds its vtable source to codeUnit.interfaces[].cells
    # but leaves that array derived. Generate it from the pinned COM inheritance
    # graph and assert the exact 280 / 71 / 209 / 108 dimensions.
    $slotMaps = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    $interfaces = [System.Collections.Generic.List[object]]::new()
    $fallbackSlots = [System.Collections.Generic.SortedSet[int]]::new()
    $cellCursor = 0
    $supportedCellCount = 0
    $fallbackCellCount = 0

    foreach ($interface in $contracts.interfaces) {
        $name = [string]$interface.name
        $slots = [System.Collections.Generic.Dictionary[int,object]]::new()
        if ($null -ne $interface.parent) {
            $parentName = [string]$interface.parent
            if (-not $slotMaps.ContainsKey($parentName)) { throw "COM interface list is not topologically ordered: $name parent=$parentName" }
            foreach ($pair in $slotMaps[$parentName].GetEnumerator()) { $slots.Add([int]$pair.Key, $pair.Value) }
        }

        foreach ($method in @($contracts.methods | Where-Object { $_.interface -ceq $name })) {
            $key = $name + '|' + ([int]$method.slot).ToString()
            if (-not $directMethodByInterfaceSlot.ContainsKey($key)) { throw "Missing normalized policy method for $key" }
            $slots[[int]$method.slot] = $directMethodByInterfaceSlot[$key]
        }

        $cells = [System.Collections.Generic.List[object]]::new()
        $totalSlots = [int]$interface.totalSlotCount
        $interfaceViewId = [int]$interfaces.Count + 1
        for ($slot = 0; $slot -lt $totalSlots; $slot++) {
            if ($slots.ContainsKey($slot)) {
                $binding = $slots[$slot]
                $ordinal = [int]$binding.ordinal
                $targetSymbol = '__c4_contract_thunk_' + $ordinal.ToString('D2')
                $cell = [pscustomobject]@{
                    interface = $name
                    interfaceViewId = $interfaceViewId
                    slot = $slot
                    cellIndex = $cellCursor
                    frameOffsetBytes = [int](1792 + ($cellCursor * 8))
                    kind = 'contract'
                    methodOrdinal = $ordinal
                    contractId = [string]$binding.contractId
                    targetSymbol = $targetSymbol
                }
                $supportedCellCount++
            }
            else {
                [void]$fallbackSlots.Add($slot)
                $targetSymbol = '__c4_fallback_vtable_slot_' + $slot.ToString('D3')
                $cell = [pscustomobject]@{
                    interface = $name
                    interfaceViewId = $interfaceViewId
                    slot = $slot
                    cellIndex = $cellCursor
                    frameOffsetBytes = [int](1792 + ($cellCursor * 8))
                    kind = 'fallback'
                    methodOrdinal = $null
                    contractId = $null
                    targetSymbol = $targetSymbol
                }
                $fallbackCellCount++
            }
            [void]$cells.Add($cell)
            $cellCursor++
        }

        $vtableOffset = [int](1792 + (($cellCursor - $totalSlots) * 8))
        [void]$interfaces.Add([pscustomobject]@{
            name = $name
            interfaceViewId = $interfaceViewId
            parent = $interface.parent
            totalSlotCount = $totalSlots
            vtableFrameOffsetBytes = $vtableOffset
            cells = @($cells.ToArray())
        })
        $slotMaps.Add($name, $slots)
    }

    if ($interfaces.Count -ne 16 -or $cellCursor -ne 280 -or
        $supportedCellCount -ne 71 -or $fallbackCellCount -ne 209 -or
        $fallbackSlots.Count -ne 108) {
        throw ("Derived C4 vtable matrix mismatch: interfaces={0}, cells={1}, supported={2}, fallbackCells={3}, fallbackSlots={4}" -f
            $interfaces.Count,$cellCursor,$supportedCellCount,$fallbackCellCount,$fallbackSlots.Count)
    }

    $initializerBytes = New-SharnouC4InitializerBytes
    if ($initializerBytes.Length -lt 1) { throw 'C4 interface initializer emitted no bytes.' }

    $code = [System.Collections.Generic.List[byte]]::new()
    $bodies = [System.Collections.Generic.List[object]]::new()
    $externalFixups = [System.Collections.Generic.List[object]]::new()

    $initializerStart = [int]$code.Count
    $code.AddRange([byte[]]$initializerBytes)
    [void]$bodies.Add((New-SharnouC4BodyRecord -Symbol 'SharnouC4_InitProbeInterface' -Kind 'frameless_initializer' -StartOffset ([int]($CodeBaseOffset + $initializerStart)) -BodyBytes $initializerBytes))

    # One tail thunk per policy ordinal. R10D carries the 1-based method
    # ordinal; the E9 displacement is resolved against the single dispatcher.
    for ($ordinal = 1; $ordinal -le 26; $ordinal++) {
        $thunkBuilder = [System.Collections.Generic.List[byte]]::new()
        $thunkBuilder.AddRange([byte[]]@(0x41,0xBA))
        $thunkBuilder.AddRange([BitConverter]::GetBytes([UInt32]$ordinal))
        $thunkBuilder.AddRange([byte[]]@(0xE9,0,0,0,0))
        $thunkBytes = [byte[]]$thunkBuilder.ToArray()
        if ($thunkBytes.Length -ne 11 -or $thunkBytes[0] -ne 0x41 -or $thunkBytes[1] -ne 0xBA -or $thunkBytes[6] -ne 0xE9) {
            throw "C4 contract thunk encoding invariant failed for ordinal $ordinal."
        }

        $start = [int]$code.Count
        $code.AddRange($thunkBytes)
        $symbol = '__c4_contract_thunk_' + $ordinal.ToString('D2')
        $fixup = [pscustomobject]@{
            sourceDispOffset = [int]($CodeBaseOffset + $start + 7)
            sourceBodySymbol = $symbol
            targetSymbol = '__c4_dispatcher'
            kind = 'tail_jmp_rel32'
            resolved = $false
            resolvedTargetOffset = $null
        }
        [void]$externalFixups.Add($fixup)
        $bodyFixup = [pscustomobject]@{ dispOffsetInBody = 7; targetSymbol = '__c4_dispatcher'; kind = 'tail_jmp_rel32' }
        $targetRecord = [pscustomobject]@{ targetSymbol = '__c4_dispatcher'; resolved = $false; targetOffset = $null }
        [void]$bodies.Add((New-SharnouC4BodyRecord -Symbol $symbol -Kind 'contract_thunk' -StartOffset ([int]($CodeBaseOffset + $start)) -BodyBytes $thunkBytes -InternalRel32Fixups @($bodyFixup) -ResolvedTargets @($targetRecord) -Sha256State 'PRE_LINK_REL32_PLACEHOLDER'))
    }

    # Fallback thunks are deduplicated by global vtable slot number.
    foreach ($slot in $fallbackSlots) {
        $fallbackBytes = [byte[]]@(0xB8,0x01,0x40,0x00,0x80,0xC3) # mov eax,80004001h; ret
        $start = [int]$code.Count
        $code.AddRange($fallbackBytes)
        $symbol = '__c4_fallback_vtable_slot_' + ([int]$slot).ToString('D3')
        [void]$bodies.Add((New-SharnouC4BodyRecord -Symbol $symbol -Kind 'fallback_thunk' -StartOffset ([int]($CodeBaseOffset + $start)) -BodyBytes $fallbackBytes))
    }

    if ($bodies.Count -ne 135 -or $externalFixups.Count -ne 26) {
        throw "C4 Part-1 body count mismatch: expected 135 (dispatcher excluded), got $($bodies.Count)."
    }

    $helperBlock = New-SharnouC4DispatcherHelperBlock
    $codeBytes = [byte[]]$code.ToArray()

    return [pscustomobject]@{
        schema = 'sharnou.native.tri02c-com-runtime-probe-part1.v1'
        producerState = 'GENERATED_SOURCE_CANDIDATE_NOT_EXECUTED_OR_QUALIFIED'
        policySchema = [string]$policy.schema
        candidateReadiness = [string]$policy.candidateReadiness
        qualificationDisposition = [string]$policy.qualificationDisposition
        candidateEvidenceExecutionAuthorized = [bool]$close01Gate.candidateEvidenceExecutionAuthorized
        qualificationPromotionAuthorized = [bool]$close01Gate.qualificationPromotionAuthorized
        frameSchema = [string]$frame.schema
        comContractsSchema = [string]$contracts.schema
        codeBaseOffset = [int]$CodeBaseOffset
        codeBytesArePart1Fragment = $true
        bodyAndRel32OffsetsAreAbsoluteInFinalText = $true
        codeBytes = $codeBytes
        codeLengthBytes = [int]$codeBytes.Length
        bodies = @($bodies.ToArray())
        bodyCountExcludingDispatcher = [int]$bodies.Count
        externalRel32Fixups = @($externalFixups.ToArray())
        helperBlock = $helperBlock
        interfaceVtables = @($interfaces.ToArray())
        vtableSummary = [pscustomobject]@{
            interfaceCount = [int]$interfaces.Count
            totalCells = [int]$cellCursor
            supportedCells = [int]$supportedCellCount
            fallbackCells = [int]$fallbackCellCount
            distinctFallbackSlotThunks = [int]$fallbackSlots.Count
            frameVtableOffsetBytes = 1792
            frameVtableSizeBytes = 2240
        }
        requiredDispatcherSymbols = @('__c4_dispatcher','C4Helper_BoundedAddRef','C4Helper_BoundedRelease','C4Helper_ReplacePipelineSlot','C4Helper_ClearPipeline')
        insertionContract = [pscustomobject]@{
            bodyOrder = 'dispatcher, initializer, 26 contract thunks, 108 fallback thunks'
            part1CodeStartsAfterDispatcher = $true
            insertionBoundary = 'before___sharnou_worker'
            workerTailHex = '31 C0 C3'
            helpersEmbeddedInDispatcher = $true
            exactTotalBodyCountAfterPart2 = 136
        }
    }
}

function Complete-SharnouC4ProbeLink {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][byte[]] $CodeBytes,
        [Parameter(Mandatory)][object[]] $Fixups,
        [Parameter(Mandatory)][System.Collections.IDictionary] $Symbols,
        [Parameter(Mandatory)][object[]] $Bodies
    )

    $linked = [byte[]]::new($CodeBytes.Length)
    [Array]::Copy($CodeBytes, 0, $linked, 0, $CodeBytes.Length)
    $seenDispOffsets = [System.Collections.Generic.HashSet[int]]::new()

    if ($Bodies.Count -ne 136) { throw "C4 final linker requires the complete 136-body inventory; received $($Bodies.Count)." }
    if ($Fixups.Count -ne 26) { throw "C4 final linker expected 26 contract-thunk fixups; received $($Fixups.Count)." }

    $dispatcherBodies = @($Bodies | Where-Object { $_.symbol -ceq '__c4_dispatcher' -and $_.kind -ceq 'dispatcher' })
    $initializerBodies = @($Bodies | Where-Object { $_.symbol -ceq 'SharnouC4_InitProbeInterface' -and $_.kind -ceq 'frameless_initializer' })
    $contractBodies = @($Bodies | Where-Object { $_.kind -ceq 'contract_thunk' })
    $fallbackBodies = @($Bodies | Where-Object { $_.kind -ceq 'fallback_thunk' })
    if ($dispatcherBodies.Count -ne 1 -or $initializerBodies.Count -ne 1 -or
        $contractBodies.Count -ne 26 -or $fallbackBodies.Count -ne 108) {
        throw ("C4 final linker body classes mismatch: dispatcher={0}, initializer={1}, contract={2}, fallback={3}" -f
            $dispatcherBodies.Count,$initializerBodies.Count,$contractBodies.Count,$fallbackBodies.Count)
    }
    if (-not ($Symbols.Keys -ccontains '__c4_dispatcher')) { throw 'C4 dispatcher code label is unresolved.' }
    $dispatcherOffset = [int]$Symbols['__c4_dispatcher']
    if ([int]$dispatcherBodies[0].startOffset -ne $dispatcherOffset) {
        throw 'C4 dispatcher symbol does not identify the dispatcher runtime-function body start.'
    }

    $orderedBodies = @($Bodies | Sort-Object -Property startOffset)
    if ($orderedBodies[0].symbol -cne '__c4_dispatcher' -or $orderedBodies[1].symbol -cne 'SharnouC4_InitProbeInterface') {
        throw 'C4 runtime bodies are not in the frozen dispatcher/initializer/thunk order.'
    }
    for ($i = 0; $i -lt 26; $i++) {
        $expectedSymbol = '__c4_contract_thunk_' + ($i + 1).ToString('D2')
        if ($orderedBodies[$i + 2].symbol -cne $expectedSymbol) {
            throw "C4 contract thunk body order mismatch at ordinal $($i + 1)."
        }
    }
    $previousEnd = -1
    foreach ($body in $orderedBodies) {
        $bodyStart = [int]$body.startOffset
        $bodyLength = [int]$body.sizeBytes
        $bodyEnd = [long]$bodyStart + [long]$bodyLength
        if ($bodyStart -lt 0 -or $bodyLength -le 0 -or $bodyEnd -gt $linked.Length -or $bodyStart -lt $previousEnd) {
            throw "C4 runtime body range is invalid or overlapping: $($body.symbol)"
        }
        $previousEnd = [int]$bodyEnd
    }

    foreach ($body in $fallbackBodies) {
        if ([int]$body.sizeBytes -ne 6) { throw "C4 fallback thunk has an unexpected size: $($body.symbol)" }
        $fallbackBytes = Get-SharnouC4ByteSlice -Bytes $linked -Start ([int]$body.startOffset) -Length 6
        if ([BitConverter]::ToString($fallbackBytes) -cne 'B8-01-40-00-80-C3') {
            throw "C4 fallback thunk does not return the frozen E_NOTIMPL HRESULT: $($body.symbol)"
        }
    }
    $initializerBytes = Get-SharnouC4ByteSlice -Bytes $linked -Start ([int]$initializerBodies[0].startOffset) -Length ([int]$initializerBodies[0].sizeBytes)
    if ($initializerBytes[$initializerBytes.Length - 1] -ne 0xC3) { throw 'C4 frameless initializer has no RET terminator.' }

    $seenOwners = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    foreach ($fixup in $Fixups) {
        $dispOffset = [int]$fixup.sourceDispOffset
        $targetSymbol = [string]$fixup.targetSymbol
        if ($fixup.kind -cne 'tail_jmp_rel32' -or $targetSymbol -cne '__c4_dispatcher') {
            throw "Unsupported C4 external fixup contract: $($fixup.kind) -> $targetSymbol"
        }
        if ($dispOffset -lt 1 -or ([long]$dispOffset + 4) -gt $linked.Length) { throw "C4 rel32 fixup source is outside final .text: $dispOffset" }
        if (-not $seenDispOffsets.Add($dispOffset)) { throw "C4 rel32 fixup has duplicate displacement owner: $dispOffset" }
        if (-not ($Symbols.Keys -ccontains $targetSymbol)) { throw "C4 rel32 target is unresolved: $targetSymbol" }

        $ownerSymbol = [string]$fixup.sourceBodySymbol
        if (-not $seenOwners.Add($ownerSymbol)) { throw "Duplicate C4 contract-thunk fixup owner: $ownerSymbol" }
        $owners = @($Bodies | Where-Object { $_.symbol -ceq $ownerSymbol })
        if ($owners.Count -ne 1 -or $owners[0].kind -cne 'contract_thunk') {
            throw "C4 rel32 fixup does not identify exactly one contract-thunk body: $ownerSymbol"
        }
        $owner = $owners[0]
        $bodyStart = [int]$owner.startOffset
        if ($dispOffset -ne ($bodyStart + 7) -or [int]$owner.sizeBytes -ne 11) {
            throw "C4 contract-thunk displacement is not at its frozen +7 offset: $ownerSymbol"
        }
        if ($linked[$bodyStart] -ne 0x41 -or $linked[$bodyStart + 1] -ne 0xBA -or $linked[$bodyStart + 6] -ne 0xE9) {
            throw "C4 contract-thunk opcode template is corrupt: $ownerSymbol"
        }
        $expectedOrdinalText = $ownerSymbol.Substring($ownerSymbol.Length - 2, 2)
        $expectedOrdinal = [int]$expectedOrdinalText
        $encodedOrdinal = [BitConverter]::ToUInt32($linked, $bodyStart + 2)
        if ($encodedOrdinal -ne [UInt32]$expectedOrdinal -or $expectedOrdinal -lt 1 -or $expectedOrdinal -gt 26) {
            throw "C4 contract-thunk ordinal immediate mismatch: $ownerSymbol"
        }

        $targetOffset = [long]$Symbols[$targetSymbol]
        if ($targetOffset -lt 0 -or $targetOffset -ge $linked.Length -or $targetOffset -ge $bodyStart) {
            throw "C4 dispatcher target must precede its thunks and remain inside .text: $targetSymbol=$targetOffset"
        }
        $displacement = $targetOffset - ([long]$dispOffset + 4)
        if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) {
            throw "C4 rel32 signed displacement overflow: $targetSymbol displacement=$displacement"
        }

        $patch = [BitConverter]::GetBytes([int32]$displacement)
        [Array]::Copy($patch, 0, $linked, $dispOffset, 4)
        $fixup.resolved = $true
        $fixup.resolvedTargetOffset = [int]$targetOffset
        $fixup.displacement = [int]$displacement
    }
    if ($seenOwners.Count -ne 26) { throw 'C4 final linker did not resolve all 26 unique contract thunks.' }

    foreach ($body in $Bodies) {
        $slice = Get-SharnouC4ByteSlice -Bytes $linked -Start ([int]$body.startOffset) -Length ([int]$body.sizeBytes)
        $body.sha256 = Get-SharnouC4Sha256 -Bytes $slice
        $body.sha256State = 'FINAL_LINKED_BYTES'
        foreach ($bodyTarget in @($body.resolvedTargets)) {
            $matching = @($Fixups | Where-Object {
                $_.sourceBodySymbol -ceq [string]$body.symbol -and
                $_.targetSymbol -ceq [string]$bodyTarget.targetSymbol
            })
            if ($matching.Count -eq 1 -and $matching[0].resolved) {
                $bodyTarget.resolved = $true
                $bodyTarget.targetOffset = [int]$matching[0].resolvedTargetOffset
            }
        }
    }

    if (@($Fixups | Where-Object { -not $_.resolved }).Count -ne 0) {
        throw 'C4 rel32 linker returned with unresolved internal fixups.'
    }
    return [pscustomobject]@{
        codeBytes = $linked
        fixups = @($Fixups)
        bodies = @($Bodies)
        allRel32Resolved = $true
    }
}

function Test-SharnouC4ComProbePart1 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object] $Part1)

    if ($Part1.schema -cne 'sharnou.native.tri02c-com-runtime-probe-part1.v1') { throw 'Not a Sharnou C4 Part-1 producer result.' }
    if ([int]$Part1.bodyCountExcludingDispatcher -ne 135 -or
        @($Part1.bodies | Where-Object { $_.kind -eq 'frameless_initializer' }).Count -ne 1 -or
        @($Part1.bodies | Where-Object { $_.kind -eq 'contract_thunk' }).Count -ne 26 -or
        @($Part1.bodies | Where-Object { $_.kind -eq 'fallback_thunk' }).Count -ne 108) {
        throw 'C4 Part-1 emitted-body inventory does not match 1 + 26 + 108.'
    }
    if ([int]$Part1.vtableSummary.interfaceCount -ne 16 -or
        [int]$Part1.vtableSummary.totalCells -ne 280 -or
        [int]$Part1.vtableSummary.supportedCells -ne 71 -or
        [int]$Part1.vtableSummary.fallbackCells -ne 209 -or
        [int]$Part1.vtableSummary.distinctFallbackSlotThunks -ne 108) {
        throw 'C4 Part-1 vtable-cell inventory does not match the pinned COM contracts.'
    }
    if ($Part1.externalRel32Fixups.Count -ne 26 -or
        @($Part1.externalRel32Fixups | Where-Object { $_.targetSymbol -cne '__c4_dispatcher' }).Count -ne 0) {
        throw 'C4 contract thunk rel32 fixup inventory is invalid.'
    }
    foreach ($body in $Part1.bodies) {
        if ($body.sizeBytes -le 0 -or $body.endOffset -le $body.startOffset) { throw "C4 body has an invalid range: $($body.symbol)" }
    }
    return [pscustomobject]@{
        result = 'PASS_STATIC_PART1_INVARIANTS'
        runtimeExecuted = $false
        powerShellParsedOnWindows = $false
        bodyCountExcludingDispatcher = [int]$Part1.bodyCountExcludingDispatcher
        unresolvedDispatcherRel32Fixups = [int]$Part1.externalRel32Fixups.Count
        vtableSummary = $Part1.vtableSummary
        helperBlockBytes = [int]$Part1.helperBlock.Bytes.Length
        helperBlockSha256 = [string]$Part1.helperBlock.Sha256
        candidateReadiness = [string]$Part1.candidateReadiness
        qualificationDisposition = [string]$Part1.qualificationDisposition
        candidateEvidenceExecutionAuthorized = [bool]$Part1.candidateEvidenceExecutionAuthorized
        qualificationPromotionAuthorized = [bool]$Part1.qualificationPromotionAuthorized
        stageDisposition = 'PASS_STATIC_PART1_INVARIANTS_ONLY'
        qualificationScope = 'PART1_PRODUCER_CONTRACT_ONLY'
    }
}
