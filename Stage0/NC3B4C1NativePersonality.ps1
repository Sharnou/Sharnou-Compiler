Set-StrictMode -Version Latest

function Get-NC3B4C1NativeLeafExports {
    $personality=[byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)
    $abiProbe=[byte[]]@(0x89,0xC8,0x31,0xD0,0x44,0x31,0xC0,0x44,0x31,0xC8,0xC3)
    $stackProbe=[byte[]]@(
        0x48,0x89,0xE0,             # mov rax,rsp
        0x83,0xE0,0x0F,             # and eax,0x0f
        0x83,0xF8,0x08,             # cmp eax,8
        0x0F,0x94,0xC0,             # sete al
        0x0F,0xB6,0xC0,             # movzx eax,al
        0xC7,0x44,0x24,0x08,0x11,0x11,0x11,0x11,
        0xC7,0x44,0x24,0x10,0x22,0x22,0x22,0x22,
        0xC7,0x44,0x24,0x18,0x33,0x33,0x33,0x33,
        0xC7,0x44,0x24,0x20,0x44,0x44,0x44,0x44,
        0x8B,0x4C,0x24,0x08,           # mov ecx,[rsp+8]
        0x33,0x4C,0x24,0x10,           # xor ecx,[rsp+10]
        0x33,0x4C,0x24,0x18,           # xor ecx,[rsp+18]
        0x33,0x4C,0x24,0x20,           # xor ecx,[rsp+20]
        0x81,0xF9,0x44,0x44,0x44,0x44, # cmp ecx,expected home-slot XOR
        0x0F,0x94,0xC1,                 # sete cl
        0x0F,0xB6,0xC9,                 # movzx ecx,cl
        0x23,0xC1,                      # and eax,ecx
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
