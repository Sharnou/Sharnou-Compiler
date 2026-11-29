Set-StrictMode -Version Latest

function Get-SharnouWin64OsUnwindAbiManifest {
    $types = [ordered]@{
        DWORD = [pscustomobject]@{ kind='scalar'; size=4; signed=$false }
        DWORD64 = [pscustomobject]@{ kind='scalar'; size=8; signed=$false }
        PCONTEXT = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PDWORD64 = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PUNWIND_HISTORY_TABLE = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PRUNTIME_FUNCTION = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PVOID_PTR = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PKNONVOLATILE_CONTEXT_POINTERS = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        PEXCEPTION_ROUTINE = [pscustomobject]@{ kind='pointer'; size=8; alignment=8 }
        VOID = [pscustomobject]@{ kind='void' }
    }
    $imports = @(
        [pscustomobject]@{
            Module='KERNEL32.dll'; Name='RtlCaptureContext'
            ParameterTypes=@('PCONTEXT'); ReturnType='VOID'; IatOffset=[UInt32]0x1B0
        },
        [pscustomobject]@{
            Module='KERNEL32.dll'; Name='RtlLookupFunctionEntry'
            ParameterTypes=@('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE')
            ReturnType='PRUNTIME_FUNCTION'; IatOffset=[UInt32]0x1B8
        },
        [pscustomobject]@{
            Module='KERNEL32.dll'; Name='RtlVirtualUnwind'
            ParameterTypes=@('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS')
            ReturnType='PEXCEPTION_ROUTINE'; IatOffset=[UInt32]0x1C0
        }
    )
    return [pscustomobject]@{
        Schema='sharnou.devagent.win64-os-unwind.v1'
        Architecture='AMD64'
        CallingConvention='MicrosoftX64'
        Types=[pscustomobject]$types
        Imports=$imports
    }
}

function Get-SharnouAmd64ContextLayout {
    $fields = @(
        [pscustomobject]@{ Name='ContextFlags'; Offset=0x30; Size=4 },
        [pscustomobject]@{ Name='Rbx'; Offset=0x90; Size=8 },
        [pscustomobject]@{ Name='Rsp'; Offset=0x98; Size=8 },
        [pscustomobject]@{ Name='Rbp'; Offset=0xA0; Size=8 },
        [pscustomobject]@{ Name='Rsi'; Offset=0xA8; Size=8 },
        [pscustomobject]@{ Name='Rdi'; Offset=0xB0; Size=8 },
        [pscustomobject]@{ Name='R12'; Offset=0xD8; Size=8 },
        [pscustomobject]@{ Name='R13'; Offset=0xE0; Size=8 },
        [pscustomobject]@{ Name='R14'; Offset=0xE8; Size=8 },
        [pscustomobject]@{ Name='R15'; Offset=0xF0; Size=8 },
        [pscustomobject]@{ Name='Rip'; Offset=0xF8; Size=8 }
    )
    return [pscustomobject]@{ Architecture='AMD64'; Size=0x4D0; Alignment=16; Fields=$fields }
}

function Assert-SharnouAmd64ContextStorage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][byte[]] $Buffer,
        [Parameter(Mandatory=$true)][int] $Offset,
        [Parameter(Mandatory=$true)][int] $Length,
        [Parameter(Mandatory=$true)][UInt64] $Address
    )
    $layout = Get-SharnouAmd64ContextLayout
    if ($Offset -lt 0) { throw 'AMD64 CONTEXT storage offset is negative.' }
    if ($Length -ne $layout.Size) { throw "AMD64 CONTEXT storage length must be exactly 0x$('{0:X}' -f $layout.Size) bytes." }
    $end = [Int64]$Offset + [Int64]$Length
    if ($end -lt $Offset -or $end -gt [Int64]$Buffer.LongLength) {
        throw 'AMD64 CONTEXT storage exceeds its owning buffer.'
    }
    if ($Address -eq 0) {
        throw 'AMD64 CONTEXT owner address must be non-null.'
    }
    $offsetAddress = [UInt64]$Offset
    if ($Address -gt ([UInt64]::MaxValue - $offsetAddress)) {
        throw 'AMD64 CONTEXT effective address overflows the owner address space.'
    }
    $contextAddress = [UInt64]($Address + $offsetAddress)
    if (($contextAddress -band [UInt64]0x0F) -ne 0) {
        throw 'AMD64 CONTEXT effective address must be 16-byte aligned.'
    }
    foreach ($field in $layout.Fields) {
        $fieldEnd = [Int64]$field.Offset + [Int64]$field.Size
        if ($field.Offset -lt 0 -or $fieldEnd -gt $layout.Size) {
            throw "AMD64 CONTEXT field '$($field.Name)' exceeds the pinned structure bounds."
        }
        if (($Offset + [Int64]$field.Offset + [Int64]$field.Size) -gt $end) {
            throw "AMD64 CONTEXT field '$($field.Name)' exceeds the supplied storage range."
        }
    }
    return $true
}
Export-ModuleMember -Function Get-SharnouWin64OsUnwindAbiManifest, Get-SharnouAmd64ContextLayout, Assert-SharnouAmd64ContextStorage
