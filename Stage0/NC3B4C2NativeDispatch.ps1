Set-StrictMode -Version Latest

function Get-NC3B4C2NativeDispatchLeafDefinition {
    $bytes=[byte[]]@(
        0x81,
        0x39,
        0x02,
        0x00,
        0x53,
        0xE0,
        0x75,
        0x1F,
        0x83,
        0x79,
        0x04,
        0x01,
        0x75,
        0x19,
        0x83,
        0x79,
        0x18,
        0x01,
        0x75,
        0x13,
        0x48,
        0x8B,
        0x41,
        0x20,
        0x48,
        0x85,
        0xC0,
        0x74,
        0x0A,
        0xF0,
        0x48,
        0xFF,
        0x00,
        0xB8,
        0x01,
        0x00,
        0x00,
        0x00,
        0xC3,
        0xB8,
        0x01,
        0x00,
        0x00,
        0x00,
        0xC3
    )
    return [pscustomobject]@{
        symbol='SharnouSehDispatchProbe'
        label='__sharnou_seh_dispatch_probe_leaf'
        kind='native_seh_dispatch_probe_leaf'
        bytes=$bytes
        expected_size_bytes=45
        argument_registers=@(
            [pscustomobject]@{position=1;register='RCX';bits=64;semantic='PEXCEPTION_RECORD pointer'},
            [pscustomobject]@{position=2;register='RDX';bits=64;semantic='ULONG64 EstablisherFrame'},
            [pscustomobject]@{position=3;register='R8';bits=64;semantic='PCONTEXT pointer'},
            [pscustomobject]@{position=4;register='R9';bits=64;semantic='PDISPATCHER_CONTEXT pointer'}
        )
        return_contract='EXCEPTION_CONTINUE_SEARCH (1); for test code 0xE0530002 and one non-null ExceptionInformation[0], atomically increments the qword at ExceptionInformation[0] before returning.'
        exception_code=[UInt32]0xE0530002
        exception_flags=[UInt32]1
        parameter_count=[UInt32]1
        information_index=[UInt32]0
    }
}
