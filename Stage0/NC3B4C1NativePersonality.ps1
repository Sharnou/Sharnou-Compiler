Set-StrictMode -Version Latest

function Get-NC3B4C1NativeLeafExports {
    $personality=[byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)
    $abiProbe=[byte[]]@(0x89,0xC8,0x31,0xD0,0x44,0x31,0xC0,0x44,0x31,0xC8,0xC3)
    $stackProbe=[byte[]]@(
        0x48,
        0x89,
        0xE0,
        0x83,
        0xE0,
        0x0F,
        0x83,
        0xF8,
        0x08,
        0x0F,
        0x94,
        0xC0,
        0x0F,
        0xB6,
        0xC0,
        0x49,
        0xBA,
        0x88,
        0x77,
        0x66,
        0x55,
        0x44,
        0x33,
        0x22,
        0x11,
        0x4C,
        0x89,
        0x54,
        0x24,
        0x08,
        0x49,
        0xBA,
        0x11,
        0x22,
        0x33,
        0x44,
        0x55,
        0x66,
        0x77,
        0x88,
        0x4C,
        0x89,
        0x54,
        0x24,
        0x10,
        0x49,
        0xBA,
        0x11,
        0x00,
        0xFF,
        0xEE,
        0xDD,
        0xCC,
        0xBB,
        0xAA,
        0x4C,
        0x89,
        0x54,
        0x24,
        0x18,
        0x49,
        0xBA,
        0x88,
        0x99,
        0xAA,
        0xBB,
        0xCC,
        0xDD,
        0xEE,
        0xFF,
        0x4C,
        0x89,
        0x54,
        0x24,
        0x20,
        0x4C,
        0x8B,
        0x5C,
        0x24,
        0x08,
        0x4C,
        0x33,
        0x5C,
        0x24,
        0x10,
        0x4C,
        0x33,
        0x5C,
        0x24,
        0x18,
        0x4C,
        0x33,
        0x5C,
        0x24,
        0x20,
        0x49,
        0xBA,
        0x00,
        0xCC,
        0x00,
        0x44,
        0x00,
        0x44,
        0x00,
        0xCC,
        0x4D,
        0x39,
        0xD3,
        0x0F,
        0x94,
        0xC1,
        0x0F,
        0xB6,
        0xC9,
        0x23,
        0xC1,
        0xC3
    )
    return @(
        [pscustomobject]@{
            symbol='SharnouSehPersonality'
            label='__sharnou_seh_personality_leaf'
            kind='native_seh_personality_leaf'
            bytes=$personality
            expected_size_bytes=$personality.Length
            argument_registers=@(
                [pscustomobject]@{position=1;register='RCX';bits=64;semantic='PEXCEPTION_RECORD pointer'},
                [pscustomobject]@{position=2;register='RDX';bits=64;semantic='ULONG64 EstablisherFrame'},
                [pscustomobject]@{position=3;register='R8';bits=64;semantic='PCONTEXT pointer'},
                [pscustomobject]@{position=4;register='R9';bits=64;semantic='PDISPATCHER_CONTEXT pointer'}
            )
            return_contract='EXCEPTION_CONTINUE_SEARCH (1), 32-bit EAX'
        },
        [pscustomobject]@{
            symbol='SharnouSehAbiProbe'
            label='__sharnou_seh_abi_probe_leaf'
            kind='native_seh_abi_probe_leaf'
            bytes=$abiProbe
            expected_size_bytes=$abiProbe.Length
            argument_registers=@(
                [pscustomobject]@{position=1;register='RCX';bits=64;semantic='probe operand 1'},
                [pscustomobject]@{position=2;register='RDX';bits=64;semantic='probe operand 2'},
                [pscustomobject]@{position=3;register='R8';bits=64;semantic='probe operand 3'},
                [pscustomobject]@{position=4;register='R9';bits=64;semantic='probe operand 4'}
            )
            return_contract='XOR of low 32 bits of RCX/RDX/R8/R9, zero-extended through EAX'
        },
        [pscustomobject]@{
            symbol='SharnouSehStackProbe'
            label='__sharnou_seh_stack_probe_leaf'
            kind='native_seh_stack_probe_leaf'
            bytes=$stackProbe
            expected_size_bytes=$stackProbe.Length
            argument_registers=@(
                [pscustomobject]@{position=1;register='RCX';bits=64;semantic='unused stack probe slot 1'},
                [pscustomobject]@{position=2;register='RDX';bits=64;semantic='unused stack probe slot 2'},
                [pscustomobject]@{position=3;register='R8';bits=64;semantic='unused stack probe slot 3'},
                [pscustomobject]@{position=4;register='R9';bits=64;semantic='unused stack probe slot 4'}
            )
            return_contract='1 only when entry RSP mod 16 equals 8 and all 32 bytes of caller shadow space are writable/readable'
        }
    )
}

function Get-NC3B4C1Sha256Hex {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
