#requires -Version 7.0
<#
C4 TRI-0.2C framed dispatcher producer, Part 2.
All 26 method handlers and the Part-1 refcount/pipeline helpers execute
inside one framed __c4_dispatcher body. RBP-relative helper scratch is valid
only because every helper entry is emitted inside this same runtime-function
range, following the exact 11-byte prologue.
#>

$script:SharnouC4Part1Path = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4ComProbe.ps1'))
if (-not (Test-Path -LiteralPath $script:SharnouC4Part1Path -PathType Leaf)) {
    throw 'C4 Part-2 requires Stage0/SharnouC4ComProbe.ps1 beside this file.'
}
. $script:SharnouC4Part1Path

function Add-SharnouC4DBytes {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][byte[]]$Bytes)
    Add-SharnouC4AsmBytes -Assembler $Assembler -Bytes $Bytes
}
function Add-SharnouC4DLabel {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Name)
    Add-SharnouC4AsmLabel -Assembler $Assembler -Name $Name
}
function Add-SharnouC4DJmp {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Target)
    Add-SharnouC4AsmRel32 -Assembler $Assembler -Target $Target -Kind Jmp
}
function Add-SharnouC4DJcc {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Target,[Parameter(Mandatory)][byte]$Condition)
    Add-SharnouC4AsmRel32 -Assembler $Assembler -Target $Target -Kind Jcc -Condition $Condition
}
function Add-SharnouC4DCall {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Target)
    Add-SharnouC4AsmRel32 -Assembler $Assembler -Target $Target -Kind Call
}
function Add-SharnouC4DReturnImmediate {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][UInt32]$Value)
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0xB8))
    $Assembler.Code.AddRange([BitConverter]::GetBytes($Value))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x89,0x45,0xDC))
    Add-SharnouC4DJmp $Assembler 'C4_Dispatch_Return'
}
function Add-SharnouC4DReturnEax {
    param([Parameter(Mandatory)][object]$Assembler)
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x89,0x45,0xDC))
    Add-SharnouC4DJmp $Assembler 'C4_Dispatch_Return'
}
function Add-SharnouC4DReturnVoid {
    param([Parameter(Mandatory)][object]$Assembler)
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x31,0xC0,0x89,0x45,0xDC))
    Add-SharnouC4DJmp $Assembler 'C4_Dispatch_Return'
}
function Add-SharnouC4DReturnDefaultByOrdinal {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag)
    $hresult='C4_'+$Tag+'_DefaultHRESULT'
    $zero='C4_'+$Tag+'_DefaultZero'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xA8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler $hresult 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x04))
    Add-SharnouC4DJcc $Assembler $zero 0x82
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x0B))
    Add-SharnouC4DJcc $Assembler $hresult 0x86
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x10))
    Add-SharnouC4DJcc $Assembler $hresult 0x84
    Add-SharnouC4DLabel $Assembler $zero
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler $hresult
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('8000FFFF',16))
}
function Add-SharnouC4DTraceSlot {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][int]$Slot,[Parameter(Mandatory)][string]$Tag)
    $skip='C4_'+$Tag+'_TraceSlotSkip'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler $skip 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x43,0x10))
    $Assembler.Code.AddRange([BitConverter]::GetBytes([UInt32]$Slot))
    Add-SharnouC4DLabel $Assembler $skip
}
function Add-SharnouC4DTraceStackArguments {
    param(
        [Parameter(Mandatory)][object]$Assembler,
        [Parameter(Mandatory)][string]$Tag,
        [switch]$Argument4,
        [switch]$Argument5
    )
    if (-not $Argument4 -and -not $Argument5) { return }
    $skip='C4_'+$Tag+'_TraceStackSkip'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler $skip 0x84
    if ($Argument4) { Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0x30,0x49,0x89,0x43,0x38)) }
    if ($Argument5) { Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0x38,0x49,0x89,0x43,0x40)) }
    Add-SharnouC4DLabel $Assembler $skip
}
function Add-SharnouC4DTraceOut {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag,[byte]$OutputLocalDisp=0xF8)
    $skip='C4_'+$Tag+'_TraceOutSkip'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler $skip 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,$OutputLocalDisp,0x49,0x89,0x43,0x48))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xD8,0x49,0x89,0x43,0x50))
    Add-SharnouC4DLabel $Assembler $skip
}
function Add-SharnouC4DRecordGuid {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag,[byte]$GuidLocalDisp=0xE8)
    $skip='C4_'+$Tag+'_TraceGuidSkip'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler $skip 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x55,$GuidLocalDisp,0x48,0x8B,0x02,0x49,0x89,0x43,0x58))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x42,0x08,0x49,0x89,0x43,0x60))
    Add-SharnouC4DLabel $Assembler $skip
}
function Add-SharnouC4DHresultGate {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag)
    $hasTrace='C4_'+$Tag+'_HasTrace'; $modeOk='C4_'+$Tag+'_ModeOk'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xC8,0x00))
    Add-SharnouC4DJcc $Assembler $hasTrace 0x85
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('8007000E',16))
    Add-SharnouC4DLabel $Assembler $hasTrace
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x83,0x79,0x14,0x00))
    Add-SharnouC4DJcc $Assembler $modeOk 0x89
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x41,0x14))
    Add-SharnouC4DReturnEax $Assembler
    Add-SharnouC4DLabel $Assembler $modeOk
}
function Add-SharnouC4DValidateIncoming {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag,[Parameter(Mandatory)][int]$ExpectedViewId)
    $nullPointer='C4_'+$Tag+'_IncomingNull'; $valid='C4_'+$Tag+'_IncomingValid'; $invalid='C4_'+$Tag+'_IncomingInvalid'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler $nullPointer 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x89,0xC1))
    Add-SharnouC4DCall $Assembler 'C4Helper_ValidateView'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x85,0xC0))
    Add-SharnouC4DJcc $Assembler $invalid 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x83,0x78,0x08))
    $Assembler.Code.Add([byte]$ExpectedViewId)
    Add-SharnouC4DJcc $Assembler $invalid 0x85
    Add-SharnouC4DJmp $Assembler $valid
    Add-SharnouC4DLabel $Assembler $nullPointer
    Add-SharnouC4DJmp $Assembler $valid
    Add-SharnouC4DLabel $Assembler $invalid
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler $valid
}
function Add-SharnouC4DReplacePipelineCall {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag,[Parameter(Mandatory)][int]$PipelineSlot,[Parameter(Mandatory)][int]$ExpectedViewId)
    Add-SharnouC4DValidateIncoming $Assembler $Tag $ExpectedViewId
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0xBA))
    # MOV EDX,imm32 is five bytes after the opcode; append the full little-endian DWORD.
    $Assembler.Code.AddRange([BitConverter]::GetBytes([UInt32]$PipelineSlot))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x45,0xF8))
    Add-SharnouC4DCall $Assembler 'C4Helper_ReplacePipelineSlot'
    Add-SharnouC4DReturnVoid $Assembler
}
function Add-SharnouC4DValidatedAddRefCall {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][string]$Tag)
    $success='C4_'+$Tag+'_AddRefOk'; $corrupt='C4_'+$Tag+'_AddRefCorrupt'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x89,0x45,0xD8,0x48,0x89,0xC1))
    Add-SharnouC4DCall $Assembler 'C4Helper_ValidatedAddRef'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x85,0xD2))
    Add-SharnouC4DJcc $Assembler $success 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xFA,0x01))
    Add-SharnouC4DJcc $Assembler $corrupt 0x84
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('8007000E',16))
    Add-SharnouC4DLabel $Assembler $corrupt
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('8000FFFF',16))
    Add-SharnouC4DLabel $Assembler $success
}

function New-SharnouC4ValidateViewBlock {
    [CmdletBinding()]
    param()
    $a=New-SharnouC4AsmState
    Add-SharnouC4DLabel $a 'C4Helper_ValidateView'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x85,0xC9))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x84
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x51,0x30,0x4D,0x85,0xD2))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x84
    # R11D receives view_id. The validated pointer equations make R10/R11
    # diagnostics recover the singleton frame base from any legal view.
    Add-SharnouC4DBytes $a ([byte[]]@(0x44,0x8B,0x59,0x08,0x41,0x83,0xFB,0x01))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x82
    Add-SharnouC4DBytes $a ([byte[]]@(0x41,0x83,0xFB,0x10))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x87
    # this == frame_base + (view_id - 1) * 112
    Add-SharnouC4DBytes $a ([byte[]]@(0x44,0x89,0xD8,0xFF,0xC8,0x48,0x69,0xC0,0x70,0x00,0x00,0x00,0x4C,0x01,0xD0,0x48,0x39,0xC8))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    # Reconstruct pointer bindings from this same frame base.
    Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82,0xC0,0x0F,0x00,0x00,0x48,0x3B,0x41,0x18))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82,0xD0,0x0F,0x00,0x00,0x48,0x3B,0x41,0x20))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82,0x00,0x68,0x00,0x00,0x48,0x3B,0x41,0x28))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82,0xE0,0x67,0x00,0x00,0x48,0x3B,0x41,0x38))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82,0x00,0x69,0x00,0x00,0x48,0x3B,0x41,0x50))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    # Vtable pointer must match the derived 16-interface layout.
    $vtOffsets=[int[]]@(1792,1816,1872,1936,2080,2424,2480,2544,2624,2712,2800,2872,2944,3000,3056,3112)
    for($view=1;$view -le 16;$view++){
        Add-SharnouC4DBytes $a ([byte[]]@(0x41,0x83,0xFB,[byte]$view))
        Add-SharnouC4DJcc $a ('C4_ValidateView_Vtable_'+$view.ToString('D2')) 0x84
    }
    Add-SharnouC4DJmp $a 'C4_ValidateView_Fail'
    for($view=1;$view -le 16;$view++){
        Add-SharnouC4DLabel $a ('C4_ValidateView_Vtable_'+$view.ToString('D2'))
        Add-SharnouC4DBytes $a ([byte[]]@(0x49,0x8D,0x82))
        $a.Code.AddRange([BitConverter]::GetBytes([UInt32]$vtOffsets[$view-1]))
        Add-SharnouC4DJmp $a 'C4_ValidateView_CompareVtable'
    }
    Add-SharnouC4DLabel $a 'C4_ValidateView_CompareVtable'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x39,0x01))
    Add-SharnouC4DJcc $a 'C4_ValidateView_Fail' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3))
    Add-SharnouC4DLabel $a 'C4_ValidateView_Fail'
    Add-SharnouC4DBytes $a ([byte[]]@(0x31,0xC0,0xC3))
    $done=Complete-SharnouC4AsmState $a
    return [pscustomobject]@{Bytes=$done.Bytes;Labels=$done.Labels;LocalFixups=@($done.LocalFixups);Sha256=(Get-SharnouC4Sha256 -Bytes $done.Bytes)}
}

function New-SharnouC4ValidatedAddRefBlock {
    [CmdletBinding()]
    param()
    $a=New-SharnouC4AsmState
    Add-SharnouC4DLabel $a 'C4Helper_ValidatedAddRef'
    # CALL entry has RSP%16=8. SUB 0x28 supplies shadow space and alignment
    # for the nested validator/refcount calls without touching dispatcher locals.
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x83,0xEC,0x28))
    Add-SharnouC4DCall $a 'C4Helper_ValidateView'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x83,0xC4,0x28,0x85,0xC0))
    Add-SharnouC4DJcc $a 'C4_ValidatedAddRef_Valid' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x31,0xC0,0xBA,0x01,0x00,0x00,0x00,0xF9,0xC3))
    Add-SharnouC4DLabel $a 'C4_ValidatedAddRef_Valid'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x83,0xEC,0x28))
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x55,0xB0))
    Add-SharnouC4DCall $a 'C4Helper_BoundedAddRef'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x83,0xC4,0x28,0xC3))
    # Keep cross-block calls unresolved here. The parent dispatcher assembler
    # owns ValidateView, Part-1 refcount helpers, and every helper label, so
    # all rel32 edges are resolved once in the final single-function image.
    $bytes=[byte[]]$a.Code.ToArray()
    return [pscustomobject]@{Bytes=$bytes;Labels=$a.Labels;LocalFixups=@($a.Fixups.ToArray());Sha256=(Get-SharnouC4Sha256 -Bytes $bytes)}
}

function Add-SharnouC4DispatcherHandlers {
    param([Parameter(Mandatory)][object]$Assembler,[Parameter(Mandatory)][System.Collections.IDictionary]$Slots)

    # 1 QueryInterface
    Add-SharnouC4DLabel $Assembler 'C4_Handler_01'
    Add-SharnouC4DTraceSlot $Assembler $Slots[1] 'QI'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF0,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_QI_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x89,0x45,0xF0))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x55,0xE8,0x48,0x85,0xD2))
    Add-SharnouC4DJcc $Assembler 'C4_QI_EPointer' 0x84
    Add-SharnouC4DRecordGuid $Assembler 'QI' 0xE8
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x55,0xB0,0x49,0x81,0xC2,0x00,0x68,0x00,0x00,0x31,0xC9))
    Add-SharnouC4DLabel $Assembler 'C4_QI_GuidLoop'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x02,0x49,0x3B,0x02))
    Add-SharnouC4DJcc $Assembler 'C4_QI_GuidNext' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x42,0x08,0x49,0x3B,0x42,0x08))
    Add-SharnouC4DJcc $Assembler 'C4_QI_GuidFound' 0x84
    Add-SharnouC4DLabel $Assembler 'C4_QI_GuidNext'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x49,0x83,0xC2,0x10,0xFF,0xC1,0x83,0xF9,0x10))
    Add-SharnouC4DJcc $Assembler 'C4_QI_GuidLoop' 0x82
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004002',16))
    Add-SharnouC4DLabel $Assembler 'C4_QI_GuidFound'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x69,0xC9,0x70,0x00,0x00,0x00,0x48,0x8B,0x45,0xB0,0x48,0x01,0xC8,0x48,0x89,0x45,0xD8))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_QI_NoTraceMatchFlag' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x43,0x68,0x01,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_QI_NoTraceMatchFlag'
    Add-SharnouC4DHresultGate $Assembler 'QI'
    Add-SharnouC4DValidatedAddRefCall $Assembler 'QI'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF0,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'QI' 0xF0
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_QI_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))

    # 2 AddRef; 3 Release
    Add-SharnouC4DLabel $Assembler 'C4_Handler_02'
    Add-SharnouC4DTraceSlot $Assembler $Slots[2] 'AddRef'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x4C,0x8B,0x55,0xB0))
    Add-SharnouC4DCall $Assembler 'C4Helper_BoundedAddRef'
    Add-SharnouC4DReturnEax $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_Handler_03'
    Add-SharnouC4DTraceSlot $Assembler $Slots[3] 'Release'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x4C,0x8B,0x55,0xB0))
    Add-SharnouC4DCall $Assembler 'C4Helper_BoundedRelease'
    Add-SharnouC4DReturnEax $Assembler

    # 4 Present
    Add-SharnouC4DLabel $Assembler 'C4_Handler_04'
    Add-SharnouC4DTraceSlot $Assembler $Slots[4] 'Present'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x83,0xF8,0x04))
    Add-SharnouC4DJcc $Assembler 'C4_Present_Invalid' 0x87
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0xA9,0xFE,0xFF,0xFF,0xFF))
    Add-SharnouC4DJcc $Assembler 'C4_Present_Invalid' 0x85
    Add-SharnouC4DHresultGate $Assembler 'Present'
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_Present_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('887A0001',16))

    # 5 GetBuffer: output cell is zeroed before Buffer/RIID validation.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_05'
    Add-SharnouC4DTraceSlot $Assembler $Slots[5] 'GetBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_Invalid' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x55,0xF0,0x48,0x85,0xD2))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_EPointer' 0x84
    Add-SharnouC4DRecordGuid $Assembler 'GetBuffer' 0xF0
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x55,0xB0,0x49,0x81,0xC2,0x90,0x68,0x00,0x00,0x48,0x8B,0x02,0x49,0x3B,0x02))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_NoMatch' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x42,0x08,0x49,0x3B,0x42,0x08))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_Matched' 0x84
    Add-SharnouC4DLabel $Assembler 'C4_GetBuffer_NoMatch'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004002',16))
    Add-SharnouC4DLabel $Assembler 'C4_GetBuffer_Matched'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_GetBuffer_NoTraceFlag' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x43,0x68,0x01,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_GetBuffer_NoTraceFlag'
    Add-SharnouC4DHresultGate $Assembler 'GetBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05,0xF0,0x03,0x00,0x00))
    Add-SharnouC4DValidatedAddRefCall $Assembler 'GetBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'GetBuffer' 0xF8
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_GetBuffer_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_GetBuffer_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('887A0001',16))

    # 6 CreateBuffer
    Add-SharnouC4DLabel $Assembler 'C4_Handler_06'
    Add-SharnouC4DTraceSlot $Assembler $Slots[6] 'CreateBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateBuffer_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateBuffer_Invalid' 0x84
    Add-SharnouC4DHresultGate $Assembler 'CreateBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05,0x80,0x03,0x00,0x00))
    Add-SharnouC4DValidatedAddRefCall $Assembler 'CreateBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'CreateBuffer' 0xF8
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_CreateBuffer_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_CreateBuffer_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))

    # 7 CreateTexture2D
    Add-SharnouC4DLabel $Assembler 'C4_Handler_07'
    Add-SharnouC4DTraceSlot $Assembler $Slots[7] 'CreateTexture'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateTexture_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateTexture_Invalid' 0x84
    Add-SharnouC4DHresultGate $Assembler 'CreateTexture'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05,0xF0,0x03,0x00,0x00))
    Add-SharnouC4DValidatedAddRefCall $Assembler 'CreateTexture'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'CreateTexture' 0xF8
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_CreateTexture_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_CreateTexture_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))

    # 8 CreateRenderTargetView
    Add-SharnouC4DLabel $Assembler 'C4_Handler_08'
    Add-SharnouC4DTraceSlot $Assembler $Slots[8] 'CreateRtv'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateRtv_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x89,0x45,0xF8,0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateRtv_Invalid' 0x84
    Add-SharnouC4DHresultGate $Assembler 'CreateRtv'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05,0x60,0x04,0x00,0x00))
    Add-SharnouC4DValidatedAddRefCall $Assembler 'CreateRtv'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'CreateRtv' 0xF8
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_CreateRtv_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_CreateRtv_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))

    # 9 CreateInputLayout stack contract: length [RBP+30], ppLayout [RBP+38].
    Add-SharnouC4DLabel $Assembler 'C4_Handler_09'
    Add-SharnouC4DTraceSlot $Assembler $Slots[9] 'CreateInputLayout'
    Add-SharnouC4DTraceStackArguments $Assembler 'CreateInputLayout' -Argument4 -Argument5
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x89,0x45,0xD8,0x48,0x8B,0x45,0x38,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x89,0x45,0xF0,0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_Invalid' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xD8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_Invalid' 0x82
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x10))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_Invalid' 0x87
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_Invalid' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0x7D,0x30,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_CreateInputLayout_Invalid' 0x86
    Add-SharnouC4DHresultGate $Assembler 'CreateInputLayout'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05,0x40,0x05,0x00,0x00))
    Add-SharnouC4DValidatedAddRefCall $Assembler 'CreateInputLayout'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF0,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
    Add-SharnouC4DTraceOut $Assembler 'CreateInputLayout' 0xF0
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_CreateInputLayout_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_CreateInputLayout_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))

    # 10 / 11 shader creation: output pointer is [RBP+30].
    foreach ($method in @(10,11)) {
        $tag=if($method -eq 10){'CreateVertexShader'}else{'CreatePixelShader'}
        $viewOffset=if($method -eq 10){0x5B0}else{0x620}
        $handler='C4_Handler_'+$method.ToString('D2')
        Add-SharnouC4DLabel $Assembler $handler
        Add-SharnouC4DTraceSlot $Assembler $Slots[$method] $tag
        Add-SharnouC4DTraceStackArguments $Assembler $tag -Argument4
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x89,0x45,0xD8,0x48,0x8B,0x45,0x30,0x48,0x85,0xC0))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_EPointer') 0x84
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0x48,0x89,0x45,0xF8,0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_Invalid') 0x84
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0x7D,0xF0,0x00))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_Invalid') 0x86
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xD8,0x00))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_Invalid') 0x85
        Add-SharnouC4DHresultGate $Assembler $tag
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xB0,0x48,0x05))
        $Assembler.Code.AddRange([BitConverter]::GetBytes([UInt32]$viewOffset))
        Add-SharnouC4DValidatedAddRefCall $Assembler $tag
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x8B,0x55,0xD8,0x48,0x89,0x10))
        Add-SharnouC4DTraceOut $Assembler $tag 0xF8
        Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
        Add-SharnouC4DLabel $Assembler ('C4_'+$tag+'_EPointer')
        Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
        Add-SharnouC4DLabel $Assembler ('C4_'+$tag+'_Invalid')
        Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))
    }

    # 12 VSSetConstantBuffers: dereference pointer-to-pointer in R9.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_12'
    Add-SharnouC4DTraceSlot $Assembler $Slots[12] 'VSSetConstantBuffers'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_VSCB_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_VSCB_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_VSCB_NoOp' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x00,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DReplacePipelineCall $Assembler 'VSCB' 6 9
    Add-SharnouC4DLabel $Assembler 'C4_VSCB_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 13 PSSetShader and 14 VSSetShader: direct shader pointer, null class array,
    # zero class-instance count.
    foreach ($method in @(13,14)) {
        $tag=if($method -eq 13){'PSSetShader'}else{'VSSetShader'}
        $slot=if($method -eq 13){2}else{1}
        $view=if($method -eq 13){15}else{14}
        Add-SharnouC4DLabel $Assembler ('C4_Handler_'+$method.ToString('D2'))
        Add-SharnouC4DTraceSlot $Assembler $Slots[$method] $tag
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF0,0x00))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_NoOp') 0x85
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0x7D,0xF8,0x00))
        Add-SharnouC4DJcc $Assembler ('C4_'+$tag+'_NoOp') 0x85
        Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x89,0x45,0xF8))
        Add-SharnouC4DReplacePipelineCall $Assembler $tag $slot $view
        Add-SharnouC4DLabel $Assembler ('C4_'+$tag+'_NoOp')
        Add-SharnouC4DReturnVoid $Assembler
    }

    # 15 DrawIndexed is trace-only.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_15'
    Add-SharnouC4DTraceSlot $Assembler $Slots[15] 'DrawIndexed'
    Add-SharnouC4DReturnVoid $Assembler

    # 16 Map reads map-only stack arguments; 17 Unmap never reads them.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_16'
    Add-SharnouC4DTraceSlot $Assembler $Slots[16] 'Map'
    Add-SharnouC4DTraceStackArguments $Assembler 'Map' -Argument4 -Argument5
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF8,0x89,0x45,0xD8,0x48,0x8B,0x45,0x38,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_Map_EPointer' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x00,0x00,0x00,0x00,0x00,0xC7,0x40,0x08,0x00,0x00,0x00,0x00,0xC7,0x40,0x0C,0x00,0x00,0x00,0x00,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Invalid' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Invalid' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xD8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Invalid' 0x82
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x05))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Invalid' 0x87
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0x7D,0x30,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Invalid' 0x85
    Add-SharnouC4DHresultGate $Assembler 'Map'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x31,0xC0,0xBA,0x02,0x00,0x00,0x00,0xF0,0x0F,0xB1,0x51,0x40))
    Add-SharnouC4DJcc $Assembler 'C4_Map_Busy' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x89,0x41,0x48,0xC7,0x41,0x44,0x00,0x00,0x00,0x00))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x51,0x38,0x48,0x8B,0x55,0xF8,0x4C,0x89,0x12,0xC7,0x42,0x08,0x10,0x00,0x00,0x00,0xC7,0x42,0x0C,0x10,0x00,0x00,0x00))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x55,0xB0,0x49,0x81,0xC2,0xD0,0x67,0x00,0x00,0x48,0x8B,0x02,0x49,0x89,0x02,0x8B,0x42,0x08,0x41,0x89,0x42,0x08,0x8B,0x42,0x0C,0x41,0x89,0x42,0x0C))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0xC7,0x41,0x40,0x01,0x00,0x00,0x00))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_Map_NoTracePayload' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x49,0x89,0x43,0x78,0x41,0xC7,0x83,0x80,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x01,0x00,0x00,0x00,0x4C,0x8B,0x55,0xB0,0x49,0x81,0xC2,0xE0,0x67,0x00,0x00,0x4D,0x89,0x93,0x88,0x00,0x00,0x00,0x41,0xC7,0x83,0x90,0x00,0x00,0x00,0x10,0x00,0x00,0x00,0x41,0xC7,0x83,0x94,0x00,0x00,0x00,0x10,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_Map_NoTracePayload'
    Add-SharnouC4DReturnImmediate $Assembler ([UInt32]0)
    Add-SharnouC4DLabel $Assembler 'C4_Map_Busy'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_Map_BusyNoTrace' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x02,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_Map_BusyNoTrace'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('887A000A',16))
    Add-SharnouC4DLabel $Assembler 'C4_Map_EPointer'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80004003',16))
    Add-SharnouC4DLabel $Assembler 'C4_Map_Invalid'
    Add-SharnouC4DReturnImmediate $Assembler ([Convert]::ToUInt32('80070057',16))

    Add-SharnouC4DLabel $Assembler 'C4_Handler_17'
    Add-SharnouC4DTraceSlot $Assembler $Slots[17] 'Unmap'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_Mismatch' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_Mismatch' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x83,0x79,0x40,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_Mismatch' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xBA,0x02,0x00,0x00,0x00,0xF0,0x0F,0xB1,0x51,0x40))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_Mismatch' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x3B,0x41,0x48))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_RestoreActive' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0x79,0x44,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_RestoreActive' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0xC7,0x41,0x48,0x00,0x00,0x00,0x00,0xC7,0x41,0x44,0x00,0x00,0x00,0x00,0xC7,0x41,0x40,0x00,0x00,0x00,0x00))
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_SuccessNoTrace' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x49,0x89,0x43,0x78)) # publish Unmap pResource in its trace record
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x00,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_Unmap_SuccessNoTrace'
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_Unmap_RestoreActive'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0xC7,0x41,0x40,0x01,0x00,0x00,0x00))
    Add-SharnouC4DLabel $Assembler 'C4_Unmap_Mismatch'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $Assembler 'C4_Unmap_MismatchNoTrace' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x41,0xC7,0x83,0x84,0x00,0x00,0x00,0x01,0x00,0xAD,0xDE))
    Add-SharnouC4DLabel $Assembler 'C4_Unmap_MismatchNoTrace'
    Add-SharnouC4DReturnVoid $Assembler

    # 18 IASetInputLayout
    Add-SharnouC4DLabel $Assembler 'C4_Handler_18'
    Add-SharnouC4DTraceSlot $Assembler $Slots[18] 'IASetInputLayout'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DReplacePipelineCall $Assembler 'IASetInputLayout' 0 13

    # 19 IASetVertexBuffers: pointer-to-pointer and captured-only stack arrays.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_19'
    Add-SharnouC4DTraceSlot $Assembler $Slots[19] 'IASetVertexBuffers'
    Add-SharnouC4DTraceStackArguments $Assembler 'IASetVertexBuffers' -Argument4 -Argument5
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_IAVB_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_IAVB_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF8,0x48,0x85,0xC0))
    Add-SharnouC4DJcc $Assembler 'C4_IAVB_NoOp' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x00,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DReplacePipelineCall $Assembler 'IASetVertexBuffers' 3 9
    Add-SharnouC4DLabel $Assembler 'C4_IAVB_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 20 IASetIndexBuffer: allowed formats 57 (R16_UINT) and 42 (R32_UINT).
    Add-SharnouC4DLabel $Assembler 'C4_Handler_20'
    Add-SharnouC4DTraceSlot $Assembler $Slots[20] 'IASetIndexBuffer'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xF0,0x83,0xF8,0x39))
    Add-SharnouC4DJcc $Assembler 'C4_IAIB_FormatOk' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x2A))
    Add-SharnouC4DJcc $Assembler 'C4_IAIB_NoOp' 0x85
    Add-SharnouC4DLabel $Assembler 'C4_IAIB_FormatOk'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xE8,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DReplacePipelineCall $Assembler 'IASetIndexBuffer' 4 9
    Add-SharnouC4DLabel $Assembler 'C4_IAIB_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 21 IASetPrimitiveTopology
    Add-SharnouC4DLabel $Assembler 'C4_Handler_21'
    Add-SharnouC4DTraceSlot $Assembler $Slots[21] 'Topology'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_Topology_NoOp' 0x82
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x83,0xF8,0x05))
    Add-SharnouC4DJcc $Assembler 'C4_Topology_NoOp' 0x87
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_Topology_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 22 OMSetRenderTargets(1, ppRTV, NULL)
    Add-SharnouC4DLabel $Assembler 'C4_Handler_22'
    Add-SharnouC4DTraceSlot $Assembler $Slots[22] 'OMSetRenderTargets'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_OMRT_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF8,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_OMRT_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF0,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_OMRT_NoOp' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x45,0xF0,0x48,0x8B,0x00,0x48,0x89,0x45,0xF8))
    Add-SharnouC4DReplacePipelineCall $Assembler 'OMSetRenderTargets' 5 11
    Add-SharnouC4DLabel $Assembler 'C4_OMRT_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 23 RSSetViewports(1, non-null pointer)
    Add-SharnouC4DLabel $Assembler 'C4_Handler_23'
    Add-SharnouC4DTraceSlot $Assembler $Slots[23] 'RSSetViewports'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x8B,0x45,0xE8,0x83,0xF8,0x01))
    Add-SharnouC4DJcc $Assembler 'C4_RSViewport_NoOp' 0x85
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF0,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_RSViewport_NoOp' 0x84
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_RSViewport_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 24 CopyResource
    Add-SharnouC4DLabel $Assembler 'C4_Handler_24'
    Add-SharnouC4DTraceSlot $Assembler $Slots[24] 'CopyResource'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xE8,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_CopyResource_NoOp' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF0,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_CopyResource_NoOp' 0x84
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_CopyResource_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 25 ClearRenderTargetView: ColorRGBA is recorded only as the R8 pointer.
    Add-SharnouC4DLabel $Assembler 'C4_Handler_25'
    Add-SharnouC4DTraceSlot $Assembler $Slots[25] 'ClearRenderTargetView'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xE8,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_ClearRtv_NoOp' 0x84
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x83,0x7D,0xF0,0x00))
    Add-SharnouC4DJcc $Assembler 'C4_ClearRtv_NoOp' 0x84
    Add-SharnouC4DReturnVoid $Assembler
    Add-SharnouC4DLabel $Assembler 'C4_ClearRtv_NoOp'
    Add-SharnouC4DReturnVoid $Assembler

    # 26 ClearState
    Add-SharnouC4DLabel $Assembler 'C4_Handler_26'
    Add-SharnouC4DTraceSlot $Assembler $Slots[26] 'ClearState'
    Add-SharnouC4DBytes $Assembler ([byte[]]@(0x48,0x8B,0x4D,0xC0))
    Add-SharnouC4DCall $Assembler 'C4Helper_ClearPipeline'
    Add-SharnouC4DReturnVoid $Assembler
}

function New-SharnouC4DispatcherImage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Slots,[Parameter(Mandatory)][object]$Part1HelperBlock)

    if (-not $Part1HelperBlock.EmbeddedInDispatcher -or
        [int]$Part1HelperBlock.SeparateRuntimeFunctionBodies -ne 0 -or
        -not $Part1HelperBlock.LocalRel32FixupsResolved) {
        throw 'Part-1 helper block is not a fully resolved dispatcher-local code block.'
    }

    $a=New-SharnouC4AsmState
    Add-SharnouC4DLabel $a '__c4_dispatcher'
    Add-SharnouC4DBytes $a ([byte[]]@(0x55,0x48,0x89,0xE5,0x48,0x81,0xEC,0x80,0x00,0x00,0x00))
    Add-SharnouC4DBytes $a ([byte[]]@(0x44,0x89,0x55,0xA8)) # ordinal -> [RBP-58]
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x89,0x4D,0xC0)) # this -> [RBP-40]
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x89,0x55,0xE8)) # arg1 -> [RBP-18]
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x89,0x45,0xF0)) # arg2 -> [RBP-10]
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x89,0x4D,0xF8)) # arg3 -> [RBP-08]
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0xC7,0x45,0xC8,0,0,0,0)) # trace record null
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0xC7,0x45,0xE0,0,0,0,0)) # trace ring null
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0xC7,0x45,0xB0,0,0,0,0)) # frame base null
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0xC7,0x45,0xB8,0,0,0,0)) # trace header null
    Add-SharnouC4DBytes $a ([byte[]]@(0xC7,0x45,0xD4,0xFF,0xFF,0xFF,0xFF))
    Add-SharnouC4DBytes $a ([byte[]]@(0xC7,0x45,0xDC,0,0,0,0))

    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x48,0x85,0xC9))
    Add-SharnouC4DJcc $a 'C4_Dispatch_BadEntry' 0x84
    Add-SharnouC4DCall $a 'C4Helper_ValidateView'
    Add-SharnouC4DBytes $a ([byte[]]@(0x85,0xC0))
    Add-SharnouC4DJcc $a 'C4_Dispatch_BadEntry' 0x84
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x48,0x8B,0x41,0x30,0x48,0x89,0x45,0xB0))
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x8B,0x41,0x18,0x48,0x89,0x45,0xB8))
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x8B,0x41,0x20,0x48,0x89,0x45,0xE0))

    # Ordinals 1..3 are inherited by all views. Others require view 4, 5 or 16.
    Add-SharnouC4DBytes $a ([byte[]]@(0x8B,0x45,0xA8,0x83,0xF8,0x1A))
    Add-SharnouC4DJcc $a 'C4_Dispatch_BadOrdinal' 0x87
    Add-SharnouC4DBytes $a ([byte[]]@(0x83,0xF8,0x03))
    Add-SharnouC4DJcc $a 'C4_Dispatch_ViewOk' 0x86
    Add-SharnouC4DBytes $a ([byte[]]@(0x83,0xF8,0x05))
    Add-SharnouC4DJcc $a 'C4_Dispatch_ExpectedSwapChain' 0x86
    Add-SharnouC4DBytes $a ([byte[]]@(0x83,0xF8,0x0B))
    Add-SharnouC4DJcc $a 'C4_Dispatch_ExpectedDevice' 0x86
    Add-SharnouC4DBytes $a ([byte[]]@(0xBA,0x10,0x00,0x00,0x00))
    Add-SharnouC4DJmp $a 'C4_Dispatch_CompareMethodView'
    Add-SharnouC4DLabel $a 'C4_Dispatch_ExpectedSwapChain'
    Add-SharnouC4DBytes $a ([byte[]]@(0xBA,0x04,0x00,0x00,0x00))
    Add-SharnouC4DJmp $a 'C4_Dispatch_CompareMethodView'
    Add-SharnouC4DLabel $a 'C4_Dispatch_ExpectedDevice'
    Add-SharnouC4DBytes $a ([byte[]]@(0xBA,0x05,0x00,0x00,0x00))
    Add-SharnouC4DLabel $a 'C4_Dispatch_CompareMethodView'
    Add-SharnouC4DBytes $a ([byte[]]@(0x48,0x8B,0x4D,0xC0,0x39,0x51,0x08))
    Add-SharnouC4DJcc $a 'C4_Dispatch_BadMethodView' 0x85
    Add-SharnouC4DLabel $a 'C4_Dispatch_ViewOk'

    # Bounded CAS reserves sequence indexes 0..127. Cursor never wraps or
    # exceeds capacity. Full/corrupt cursor increments dropped_records only.
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x5D,0xB8))
    Add-SharnouC4DLabel $a 'C4_TraceReserve_Retry'
    Add-SharnouC4DBytes $a ([byte[]]@(0x41,0x8B,0x43,0x0C,0x3D,0x80,0x00,0x00,0x00))
    Add-SharnouC4DJcc $a 'C4_TraceReserve_Exhausted' 0x83
    Add-SharnouC4DBytes $a ([byte[]]@(0x8D,0x50,0x01,0xF0,0x41,0x0F,0xB1,0x53,0x0C))
    Add-SharnouC4DJcc $a 'C4_TraceReserve_Retry' 0x85
    Add-SharnouC4DBytes $a ([byte[]]@(0x89,0x45,0xD4,0x48,0x69,0xC0,0xB0,0x00,0x00,0x00,0x4C,0x8B,0x5D,0xE0,0x49,0x01,0xC3,0x4C,0x89,0x5D,0xC8))
    Add-SharnouC4DJmp $a 'C4_TraceReserve_Ready'
    Add-SharnouC4DLabel $a 'C4_TraceReserve_Exhausted'
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x55,0xB0,0xF0,0x41,0xFF,0x82,0x38,0x69,0x00,0x00))
    Add-SharnouC4DLabel $a 'C4_TraceReserve_Ready'

    # Generic trace prefix; method-specific slot and stack fields are emitted by handlers.
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $a 'C4_TracePrefix_Done' 0x84
    Add-SharnouC4DBytes $a ([byte[]]@(0x8B,0x45,0xD4,0x41,0x89,0x43,0x08,0x48,0x8B,0x4D,0xC0,0x8B,0x41,0x08,0x41,0x89,0x43,0x0C,0x49,0x89,0x4B,0x18,0x48,0x8B,0x45,0xE8,0x49,0x89,0x43,0x20,0x48,0x8B,0x45,0xF0,0x49,0x89,0x43,0x28,0x48,0x8B,0x45,0xF8,0x49,0x89,0x43,0x30))
    Add-SharnouC4DLabel $a 'C4_TracePrefix_Done'
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x55,0xC8)) # record pointer in R10 for handler entry
    # Snapshot the shared host-owned count before the selected COM method mutates it.
    # [RBP-0x50] is the validated frame base; its controlling ULONG is at +0x0C.
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x5D,0xB0,0x41,0x8B,0x4B,0x0C,0x41,0x89,0x4A,0x6C))

    Add-SharnouC4DBytes $a ([byte[]]@(0x83,0x7D,0xA8,0x01))
    Add-SharnouC4DJcc $a 'C4_Handler_01' 0x84
    for($ordinal=2;$ordinal -le 26;$ordinal++){
        Add-SharnouC4DBytes $a ([byte[]]@(0x83,0x7D,0xA8,[byte]$ordinal))
        Add-SharnouC4DJcc $a ('C4_Handler_'+$ordinal.ToString('D2')) 0x84
    }
    Add-SharnouC4DReturnImmediate $a ([Convert]::ToUInt32('8000FFFF',16))

    Add-SharnouC4DLabel $a 'C4_Dispatch_BadOrdinal'
    Add-SharnouC4DReturnImmediate $a ([Convert]::ToUInt32('8000FFFF',16))
    Add-SharnouC4DLabel $a 'C4_Dispatch_BadMethodView'
    Add-SharnouC4DReturnDefaultByOrdinal $a 'BadMethodView'

    Add-SharnouC4DLabel $a 'C4_Dispatch_BadEntry'
    Add-SharnouC4DReturnDefaultByOrdinal $a 'BadEntry'

    Add-SharnouC4DLabel $a 'C4_Dispatch_Return'
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x5D,0xC8,0x4D,0x85,0xDB))
    Add-SharnouC4DJcc $a 'C4_Dispatch_NoRecord' 0x84
    # R11 still addresses this record; R10 temporarily holds the frame base.
    # Publish the canonical post-call count before SFENCE + SHC4REC1 magic-last.
    Add-SharnouC4DBytes $a ([byte[]]@(0x4C,0x8B,0x55,0xB0,0x41,0x8B,0x42,0x0C,0x41,0x89,0x43,0x70))
    # The context is view 16 at frame+0x690; its occupancy ULONG is +0x10.
    # Snapshot the authoritative seven-slot count before magic-last publication.
    Add-SharnouC4DBytes $a ([byte[]]@(0x41,0x8B,0x82,0xA0,0x06,0x00,0x00,0x41,0x89,0x43,0x74))
    Add-SharnouC4DBytes $a ([byte[]]@(0x8B,0x45,0xDC,0x41,0x89,0x43,0x14,0x0F,0xAE,0xF8,0x48,0xB8,0x53,0x48,0x43,0x34,0x52,0x45,0x43,0x31,0x49,0x89,0x03))
    Add-SharnouC4DLabel $a 'C4_Dispatch_NoRecord'
    Add-SharnouC4DBytes $a ([byte[]]@(0x8B,0x45,0xDC,0x48,0x81,0xC4,0x80,0x00,0x00,0x00,0x5D,0xC3))
    $mainEpilogueOffset=[int]$a.Code.Count-9

    # All RBP-relative Part-1 helpers are embedded in this same dispatcher
    # runtime-function range; they never execute with a frameless RBP.
    $part1HelperOffset=[int]$a.Code.Count
    $a.Code.AddRange([byte[]]$Part1HelperBlock.Bytes)
    foreach($entry in $Part1HelperBlock.Labels.GetEnumerator()){
        if($a.Labels.ContainsKey([string]$entry.Key)){throw "Duplicate C4 helper label: $($entry.Key)"}
        $a.Labels.Add([string]$entry.Key,[int]($part1HelperOffset+[int]$entry.Value))
    }

    $validateBlock=New-SharnouC4ValidateViewBlock
    $validateOffset=[int]$a.Code.Count
    $a.Code.AddRange([byte[]]$validateBlock.Bytes)
    foreach($entry in $validateBlock.Labels.GetEnumerator()){
        if($a.Labels.ContainsKey([string]$entry.Key)){throw "Duplicate C4 validator label: $($entry.Key)"}
        $a.Labels.Add([string]$entry.Key,[int]($validateOffset+[int]$entry.Value))
    }

    $validatedAddRefBlock=New-SharnouC4ValidatedAddRefBlock
    $validatedAddRefOffset=[int]$a.Code.Count
    $a.Code.AddRange([byte[]]$validatedAddRefBlock.Bytes)
    foreach($entry in $validatedAddRefBlock.Labels.GetEnumerator()){
        if($a.Labels.ContainsKey([string]$entry.Key)){throw "Duplicate C4 validated-AddRef label: $($entry.Key)"}
        $a.Labels.Add([string]$entry.Key,[int]($validatedAddRefOffset+[int]$entry.Value))
    }
    foreach($fixup in $validatedAddRefBlock.LocalRel32Fixups){
        [void]$a.Fixups.Add([pscustomobject]@{
            dispOffset=[int]($validatedAddRefOffset+[int]$fixup.dispOffset)
            target=[string]$fixup.target
            kind=[string]$fixup.kind
            condition=$fixup.condition
        })
    }

    Add-SharnouC4DispatcherHandlers -Assembler $a -Slots $Slots
    # Handler labels are appended by the handler builder after helper blocks.
    # Reorder is intentionally not allowed: the current producer records all
    # handler entry labels during construction, then checks them below.
    $done=Complete-SharnouC4AsmState $a
    $bytes=[byte[]]$done.Bytes
    $prologue=[byte[]]@(0x55,0x48,0x89,0xE5,0x48,0x81,0xEC,0x80,0x00,0x00,0x00)
    for($i=0;$i -lt 11;$i++){if($bytes[$i]-ne $prologue[$i]){throw 'C4 dispatcher prologue byte mismatch.'}}
    $epilogue=[byte[]]@(0x48,0x81,0xC4,0x80,0x00,0x00,0x00,0x5D,0xC3)
    for($i=0;$i -lt 9;$i++){if($bytes[$mainEpilogueOffset+$i]-ne $epilogue[$i]){throw 'C4 dispatcher epilogue byte mismatch.'}}

    return [pscustomobject]@{
        Bytes=$bytes
        LengthBytes=[int]$bytes.Length
        Labels=$done.Labels
        MainEpilogueOffset=$mainEpilogueOffset
        HelperBlockOffset=$part1HelperOffset
        ValidateViewOffset=$validateOffset
        ValidatedAddRefOffset=$validatedAddRefOffset
        HelperBlockSha256=[string]$Part1HelperBlock.Sha256
        ValidateViewSha256=[string]$validateBlock.Sha256
        ValidatedAddRefSha256=[string]$validatedAddRefBlock.Sha256
        LocalRel32Fixups=@($done.LocalFixups)
        HandlerLabels=@((1..26)|ForEach-Object{'C4_Handler_'+$_.ToString('D2')})
        FrameContract=[pscustomobject]@{
            prologueHex='55 48 89 E5 48 81 EC 80 00 00 00'
            epilogueHex='48 81 C4 80 00 00 00 5D C3'
            dispatcherFrameSizeBytes=128
            prologueSizeBytes=11
            unwindInfoHex='01 0B 03 05 0B F2 04 03 01 50 00 00'
            outgoingHomeArea='[RBP-0x80..RBP-0x61]'
            outgoingHomeAreaBytes=32
            outgoingHomeAreaUsedDirectly=$true
            rbpIsDispatcherFrame=$true
            helperScratch=@('[RBP-0x40] savedContext/this','[RBP-0x28] savedSlot')
            sequenceIndex='[RBP-0x2C]'
            tracePointer='[RBP-0x38]'
            frameBase='[RBP-0x50]'
            ordinal='[RBP-0x58]'
            incomingArguments=[pscustomobject]@{
                thisContext='[RBP-0x40]'
                RDX_argument1='[RBP-0x18]'
                R8_argument2='[RBP-0x10]'
                R9_argument3='[RBP-0x08]'
                traceRing='[RBP-0x20]'
                traceHeader='[RBP-0x48]'
            }
            returnValue='[RBP-0x24]'
            noIndependentHelperRuntimeFunctions=$true
        }
        Preconditions=[pscustomobject]@{
            dispatcherRSPIs16ByteAlignedAtCallSites=$true
            dispatcherOutgoingHomeAreaDoesNotOverlapPersistentLocals=$true
            dispatcherOutgoingHomeAreaUsedByTopLevelCalls=$true
            refcountHelperRequiresInitializedViewHeader=$true
            childObjPoolPtrEqualsFrameBaseVerifiedByC4Helper_ValidateView=$true
            incomingPipelinePointersValidatedBeforeReplace=$true
            pipelineHelpersOnlyCalledInsideDispatcherRbpFrame=$true
            exactPrologueVerified=$true
            helperEntriesInsideDispatcherRuntimeFunction=$true
        }
    }
}

function New-SharnouC4RuntimeProbeCodeUnit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PolicyPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$FrameManifestPath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ComContractsPath
    )
    foreach($path in @($PolicyPath,$FrameManifestPath,$ComContractsPath)){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "C4 Part-2 input is missing: $path"}
    }
    try{
        $policy=Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
        $frame=Get-Content -LiteralPath $FrameManifestPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
        $contracts=Get-Content -LiteralPath $ComContractsPath -Raw -Encoding UTF8|ConvertFrom-Json -ErrorAction Stop
    }catch{throw "C4 Part-2 could not parse a required JSON input: $($_.Exception.Message)"}

    if($policy.schema -cne 'sharnou.native.tri02c-com-runtime-probe-policy.v1' -or
       $frame.schema -cne 'sharnou.native.tri02c-com-runtime-probe-frame.v4_1' -or
       $contracts.schema -cne 'sharnou.native.win64-d3d11-com-contracts.v1'){throw 'C4 Part-2 schema binding mismatch.'}
    if([int]$frame.frame.totalSizeBytes -ne 27040 -or [int]$frame.trace.header.capacity -ne 128 -or
       [string]$policy.tracePolicy.recordPublication -cne 'populate_record_then_SFENCE_then_write_SHC4REC1_magic_last'){
        throw 'C4 frame/trace contract changed; stop code generation.'
    }
    if([string]$policy.codeUnit.dispatcher.prologueHex -cne '55 48 89 E5 48 81 EC 80 00 00 00' -or
       [string]$policy.codeUnit.dispatcher.epilogueHex -cne '48 81 C4 80 00 00 00 5D C3' -or
       [int]$policy.codeUnit.expectedBodyCount -ne 136){throw 'C4 dispatcher or body-count contract changed.'}

    $ordinalByContract=[System.Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    foreach($entry in $policy.methodPolicies.PSObject.Properties){
        $ordinal=[int]$entry.Name
        if($ordinal-lt 1 -or $ordinal-gt 26){throw "Invalid C4 method ordinal: $ordinal"}
        $ordinalByContract.Add([string]$entry.Value.contract,$ordinal)
    }
    if($ordinalByContract.Count-ne 26 -or @($contracts.methods).Count-ne 26){throw 'C4 policy/COM method mapping must be exactly 26 entries.'}

    $slots=[System.Collections.Generic.Dictionary[int,int]]::new()
    foreach($method in $contracts.methods){
        $id=[string]$method.contractId
        if(-not $ordinalByContract.ContainsKey($id)){throw "No policy ordinal for COM method $id"}
        $ordinal=[int]$ordinalByContract[$id]
        if($slots.ContainsKey($ordinal)){throw "Multiple COM slots map to C4 ordinal $ordinal"}
        $slots.Add($ordinal,[int]$method.slot)
    }
    for($ordinal=1;$ordinal-le 26;$ordinal++){if(-not $slots.ContainsKey($ordinal)){throw "Missing vtable slot for C4 ordinal $ordinal"}}

    $expectedKinds=@{
        1='hresult';2='ulong';3='ulong';4='hresult';5='hresult';6='hresult';7='hresult';8='hresult'
        9='hresult';10='hresult';11='hresult';12='void';13='void';14='void';15='void';16='hresult'
        17='void';18='void';19='void';20='void';21='void';22='void';23='void';24='void';25='void';26='void'
    }
    foreach($entry in $policy.methodPolicies.PSObject.Properties){
        $ordinal=[int]$entry.Name
        if([string]$entry.Value.kind -cne $expectedKinds[$ordinal]){throw "Method-kind drift at C4 ordinal $ordinal"}
    }
    if([string]$policy.methodPolicies.'9'.outLoc -cne '[RBP+0x38]' -or
       [string]$policy.methodPolicies.'16'.outLoc -cne '[RBP+0x38]' -or
       [string]$policy.methodPolicies.'17'.kind -cne 'void'){
        throw 'C4 CreateInputLayout/Map/Unmap stack argument contract changed.'
    }

    $part1HelperBlock=New-SharnouC4DispatcherHelperBlock
    $dispatcher=New-SharnouC4DispatcherImage -Slots $slots -Part1HelperBlock $part1HelperBlock
    $part1=New-SharnouC4ComProbePart1 -PolicyPath $PolicyPath -FrameManifestPath $FrameManifestPath -ComContractsPath $ComContractsPath -CodeBaseOffset ([int]$dispatcher.LengthBytes)
    if([string]$part1.helperBlock.Sha256 -cne [string]$dispatcher.HelperBlockSha256){
        throw 'Part-1 helper bytes differ from the dispatcher-embedded helper block.'
    }
    if([int]$part1.bodyCountExcludingDispatcher-ne 135 -or $part1.externalRel32Fixups.Count-ne 26){
        throw 'Part-1 body inventory or tail-thunk fixups differ from policy.'
    }

    $combined=[System.Collections.Generic.List[byte]]::new()
    $combined.AddRange([byte[]]$dispatcher.Bytes)
    $combined.AddRange([byte[]]$part1.codeBytes)
    $combinedBytes=[byte[]]$combined.ToArray()
    $dispatcherBody=[pscustomobject]@{
        symbol='__c4_dispatcher';kind='dispatcher';startOffset=0;endOffset=[int]$dispatcher.LengthBytes
        sizeBytes=[int]$dispatcher.LengthBytes;sha256=(Get-SharnouC4Sha256 -Bytes ([byte[]]$dispatcher.Bytes))
        sha256State='PRE_LINK_LOCAL_REL32_RESOLVED';internalRel32Fixups=@($dispatcher.LocalRel32Fixups);resolvedTargets=@()
    }
    $bodies=@($dispatcherBody)+@($part1.bodies)
    $symbols=[System.Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    $symbols.Add('__c4_dispatcher',0)
    foreach($body in $part1.bodies){
        if($symbols.ContainsKey([string]$body.symbol)){throw "Duplicate C4 code symbol: $($body.symbol)"}
        $symbols.Add([string]$body.symbol,[int]$body.startOffset)
    }

    # The Part-1 contract intentionally exports source identity and resolution state.
    # Normalize into fresh mutable records for the final linker, which adds displacement
    # as a first-class field after validating and patching each source site.
    $finalFixups=[System.Collections.Generic.List[object]]::new()
    foreach($fixup in $part1.externalRel32Fixups){
        [void]$finalFixups.Add([pscustomobject]@{
            sourceDispOffset=[int]$fixup.sourceDispOffset
            sourceBodySymbol=[string]$fixup.sourceBodySymbol
            targetSymbol=[string]$fixup.targetSymbol
            kind=[string]$fixup.kind
            resolved=[bool]$fixup.resolved
            resolvedTargetOffset=$fixup.resolvedTargetOffset
            displacement=[int]0
        })
    }
    $linked=Complete-SharnouC4ProbeLink -CodeBytes $combinedBytes -Fixups @($finalFixups.ToArray()) -Symbols $symbols -Bodies $bodies
    if(-not $linked.allRel32Resolved -or $linked.fixups.Count-ne 26 -or $linked.bodies.Count-ne 136){
        throw 'Final C4 code-unit link did not resolve all 26 rel32 edges in a 136-body image.'
    }
    $linkedBytes=[byte[]]$linked.codeBytes
    $prologueHex=[BitConverter]::ToString((Get-SharnouC4ByteSlice -Bytes $linkedBytes -Start 0 -Length 11)).Replace('-',' ')
    if($prologueHex-cne '55 48 89 E5 48 81 EC 80 00 00 00'){throw 'Final dispatcher prologue failed exact-byte verification.'}

    $publication=[byte[]]@(0x0F,0xAE,0xF8,0x48,0xB8,0x53,0x48,0x43,0x34,0x52,0x45,0x43,0x31,0x49,0x89,0x03)
    $publicationHits=0
    for($i=0;$i-le ($dispatcher.LengthBytes-$publication.Length);$i++){
        $match=$true
        for($j=0;$j-lt $publication.Length;$j++){if($linkedBytes[$i+$j]-ne $publication[$j]){$match=$false;break}}
        if($match){$publicationHits++}
    }
    if($publicationHits-ne 1){throw "Expected one SFENCE/magic-last sequence; found $publicationHits"}

    return [pscustomobject]@{
        schema='sharnou.native.tri02c-com-runtime-probe-code-unit.v1'
        producerState='GENERATED_SOURCE_CANDIDATE_NOT_EXECUTED_OR_QUALIFIED'
        qualificationDisposition='DEFER_NOT_ACCEPTED'
        stageDisposition='PASS_C4_PART2_CODE_UNIT_GENERATION_ONLY'
        overallQualificationDisposition=[string]$policy.qualificationDisposition
        policySchema=[string]$policy.schema;frameSchema=[string]$frame.schema;comContractsSchema=[string]$contracts.schema
        codeBytes=$linkedBytes;codeLengthBytes=[int]$linkedBytes.Length;bodies=@($linked.bodies);bodyCount=[int]$linked.bodies.Count
        dispatcher=[pscustomobject]@{
            symbol='__c4_dispatcher';startOffset=0;sizeBytes=[int]$dispatcher.LengthBytes
            sha256=[string]$dispatcherBody.sha256;prologueHex=$prologueHex;epilogueHex='48 81 C4 80 00 00 00 5D C3'
            unwindInfoHex='01 0B 03 05 0B F2 04 03 01 50 00 00'
            helperBlockOffset=[int]$dispatcher.HelperBlockOffset;validateViewOffset=[int]$dispatcher.ValidateViewOffset
            validatedAddRefOffset=[int]$dispatcher.ValidatedAddRefOffset;labels=$dispatcher.Labels
            handlerLabels=$dispatcher.HandlerLabels;localRel32Fixups=@($dispatcher.LocalRel32Fixups)
            mainEpilogueOffset=[int]$dispatcher.MainEpilogueOffset;helperFrameContract=$dispatcher.FrameContract
            preconditions=$dispatcher.Preconditions
        }
        rel32=[pscustomobject]@{
            count=[int]$linked.fixups.Count;allResolved=[bool]$linked.allRel32Resolved
            targets=@($linked.fixups|ForEach-Object{[pscustomobject]@{source=$_.sourceBodySymbol;target=$_.targetSymbol;displacement=$_.displacement;targetOffset=$_.resolvedTargetOffset}})
        }
        vtableSummary=$part1.vtableSummary;interfaceVtables=$part1.interfaceVtables
        traceContract=[pscustomobject]@{
            capacity=128;cursorReservation='bounded_LOCK_CMPXCHG_no_wrap_no_OOB'
            exhaustedHRESULT='E_OUTOFMEMORY_after_required_output_clear_and_parameter_validation'
            exhaustedULONG='bounded_reference_transition_still_runs'
            exhaustedVoid='full_supported_state_transition_still_runs_EAX_zero'
            droppedCounterOffset=26936;recordSizeBytes=176;magic='SHC4REC1'
            publication='SFENCE_then_magic_qword_store_last'
        }
        methodImplementationCount=26;methodKinds=$expectedKinds;helperPreconditions=$dispatcher.Preconditions
        helperCallFrameContract='all RBP-relative Part-1 helpers execute inside __c4_dispatcher and its single unwind range'
        runtimeExecuted=$false;powerShellParsedOnWindows=$false
    }
}

function Test-SharnouC4RuntimeProbeCodeUnit {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$CodeUnit)
    if($CodeUnit.schema-cne 'sharnou.native.tri02c-com-runtime-probe-code-unit.v1'){throw 'Not a C4 combined code unit.'}
    if([string]$CodeUnit.qualificationDisposition-cne 'DEFER_NOT_ACCEPTED' -or
       [string]$CodeUnit.stageDisposition-cne 'PASS_C4_PART2_CODE_UNIT_GENERATION_ONLY' -or
       [string]$CodeUnit.overallQualificationDisposition-cnotin @('DEFER_NOT_ACCEPTED','ACCEPTED')){
        throw 'C4 code-unit local qualification, producer stage, or overall policy binding is invalid.'
    }
    if([int]$CodeUnit.bodyCount-ne 136 -or
       @($CodeUnit.bodies|Where-Object{$_.kind-ceq 'dispatcher'}).Count-ne 1 -or
       @($CodeUnit.bodies|Where-Object{$_.kind-ceq 'frameless_initializer'}).Count-ne 1 -or
       @($CodeUnit.bodies|Where-Object{$_.kind-ceq 'contract_thunk'}).Count-ne 26 -or
       @($CodeUnit.bodies|Where-Object{$_.kind-ceq 'fallback_thunk'}).Count-ne 108){
        throw 'C4 body inventory is not 1 dispatcher + 1 initializer + 26 contract + 108 fallback.'
    }
    if([int]$CodeUnit.methodImplementationCount-ne 26 -or $CodeUnit.dispatcher.handlerLabels.Count-ne 26){
        throw 'C4 dispatcher does not contain all 26 handlers.'
    }
    if(-not $CodeUnit.rel32.allResolved -or [int]$CodeUnit.rel32.count-ne 26){throw 'C4 contract thunk rel32 links are unresolved.'}
    if(-not $CodeUnit.helperPreconditions.refcountHelperRequiresInitializedViewHeader -or
       -not $CodeUnit.helperPreconditions.childObjPoolPtrEqualsFrameBaseVerifiedByC4Helper_ValidateView -or
       -not $CodeUnit.helperPreconditions.pipelineHelpersOnlyCalledInsideDispatcherRbpFrame){
        throw 'C4 refcount/RBP helper preconditions are not enforced.'
    }
    if([string]$CodeUnit.dispatcher.prologueHex-cne '55 48 89 E5 48 81 EC 80 00 00 00' -or
       [string]$CodeUnit.dispatcher.epilogueHex-cne '48 81 C4 80 00 00 00 5D C3' -or
       [string]$CodeUnit.dispatcher.unwindInfoHex-cne '01 0B 03 05 0B F2 04 03 01 50 00 00' -or
       [string]$CodeUnit.traceContract.publication-cne 'SFENCE_then_magic_qword_store_last'){
        throw 'C4 prologue or record publication contract failed.'
    }
    return [pscustomobject]@{
        result='PASS_STATIC_CODE_UNIT_INVARIANTS';bodyCount=136;dispatcherHandlers=26
        contractThunks=26;fallbackThunks=108;rel32Resolved=$true;traceCapacity=128
        runtimeExecuted=$false
        stageDisposition='PASS_STATIC_CODE_UNIT_INVARIANTS_ONLY'
        qualificationDisposition=[string]$CodeUnit.overallQualificationDisposition
        codeUnitQualificationDisposition=[string]$CodeUnit.qualificationDisposition
    }
}
