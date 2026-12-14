Set-StrictMode -Version Latest

function Get-A4BWin64CallBoundaryProbeExports {
    $definitions = [System.Collections.Generic.List[object]]::new()
    $shadowOffsets = @(0x08, 0x10, 0x18, 0x20)
    $shadowValues = @(
        [UInt64]0x1122334455667788,
        [UInt64]0x2233445566778899,
        [UInt64]0x33445566778899AA,
        [UInt64]0x445566778899AABB
    )

    for ($argumentCount = 0; $argumentCount -le 16; $argumentCount++) {
        $bytes = [System.Collections.Generic.List[byte]]::new()
        $failureBranches = [System.Collections.Generic.List[int]]::new()

        # At Windows x64 function entry, RSP mod 16 must equal 8.
        $bytes.AddRange([byte[]]@(0x49, 0x89, 0xE2))       # mov r10,rsp
        $bytes.AddRange([byte[]]@(0x49, 0x83, 0xE2, 0x0F)) # and r10,0x0f
        $bytes.AddRange([byte[]]@(0x49, 0x83, 0xFA, 0x08)) # cmp r10,8
        $failureBranches.Add($bytes.Count + 2)
        $bytes.AddRange([byte[]]@(0x0F, 0x85, 0x00, 0x00, 0x00, 0x00)) # jne rel32 failure

        # Prove that all 32 bytes of the caller-provided home area are writable
        # and readable, without touching the first stack-argument slot at RSP+0x28.
        for ($slot = 0; $slot -lt $shadowOffsets.Count; $slot++) {
            $value = [UInt64]$shadowValues[$slot]
            $bytes.AddRange([byte[]]@(0x49, 0xBA))
            $bytes.AddRange([BitConverter]::GetBytes($value))
            $offset = [byte]$shadowOffsets[$slot]
            $bytes.AddRange([byte[]]@(0x4C, 0x89, 0x54, 0x24, $offset)) # mov [rsp+disp8],r10
            $bytes.AddRange([byte[]]@(0x4C, 0x39, 0x54, 0x24, $offset)) # cmp [rsp+disp8],r10
            $failureBranches.Add($bytes.Count + 2)
            $bytes.AddRange([byte[]]@(0x0F, 0x85, 0x00, 0x00, 0x00, 0x00)) # jne rel32 failure
        }

        if ($argumentCount -eq 0) {
            $bytes.AddRange([byte[]]@(0x31, 0xC0)) # xor eax,eax
        } else {
            $bytes.AddRange([byte[]]@(0x8B, 0xC1)) # mov eax,ecx (argument 1)
            for ($ordinal = 1; $ordinal -lt $argumentCount; $ordinal++) {
                switch ($ordinal) {
                    1 { $bytes.AddRange([byte[]]@(0x41, 0x89, 0xD2)) } # mov r10d,edx
                    2 { $bytes.AddRange([byte[]]@(0x45, 0x89, 0xC2)) } # mov r10d,r8d
                    3 { $bytes.AddRange([byte[]]@(0x45, 0x89, 0xCA)) } # mov r10d,r9d
                    default {
                        $stackOffset = 0x28 + (($ordinal - 4) * 8)
                        if ($stackOffset -gt 0x80) { throw "A4-B probe stack offset exceeds its 16-argument bound: $stackOffset." }
                        if ($stackOffset -le 0x7F) {
                            $bytes.AddRange([byte[]]@(0x44, 0x8B, 0x54, 0x24, [byte]$stackOffset)) # mov r10d,[rsp+disp8]
                        } else {
                            $bytes.AddRange([byte[]]@(0x44, 0x8B, 0x94, 0x24))
                            $bytes.AddRange([BitConverter]::GetBytes([Int32]$stackOffset)) # mov r10d,[rsp+disp32]; 0x80 is not a signed disp8
                        }
                    }
                }
                $multiplier = [byte]($ordinal + 1)
                $bytes.AddRange([byte[]]@(0x45, 0x6B, 0xD2, $multiplier)) # imul r10d,r10d,ordinal+1
                $bytes.AddRange([byte[]]@(0x44, 0x01, 0xD0))               # add eax,r10d
            }
        }

        $bytes.Add(0xC3) # ret with EAX as the 32-bit result
        $failureOffset = $bytes.Count
        $bytes.AddRange([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF, 0xC3))
        foreach ($displacementOffset in $failureBranches) {
            $displacement = [Int32]($failureOffset - ($displacementOffset + 4))
            $encodedDisplacement = [BitConverter]::GetBytes($displacement)
            for ($byteIndex = 0; $byteIndex -lt 4; $byteIndex++) {
                $bytes[$displacementOffset + $byteIndex] = $encodedDisplacement[$byteIndex]
            }
        }

        $argumentLocations = [System.Collections.Generic.List[object]]::new()
        for ($ordinal = 0; $ordinal -lt $argumentCount; $ordinal++) {
            if ($ordinal -lt 4) {
                $register = @('RCX', 'RDX', 'R8', 'R9')[$ordinal]
                $argumentLocations.Add([pscustomobject]@{
                    position = $ordinal + 1
                    location = 'register'
                    register = $register
                    stack_offset_from_entry_rsp = $null
                    width_bits = 32
                })
            } else {
                $argumentLocations.Add([pscustomobject]@{
                    position = $ordinal + 1
                    location = 'stack'
                    register = $null
                    stack_offset_from_entry_rsp = (0x28 + (($ordinal - 4) * 8))
                    width_bits = 32
                })
            }
        }

        $definitions.Add([pscustomobject]@{
            symbol = "SharnouProbeArity$argumentCount"
            label = "__sharnou_a4b_probe_arity$argumentCount"
            kind = 'native_a4b_call_boundary_probe_leaf'
            bytes = $bytes.ToArray()
            expected_size_bytes = $bytes.Count
            argument_registers = $argumentLocations.ToArray()
            return_contract = 'DWORD weighted sum: argument i multiplied by its one-based ordinal; 0xFFFFFFFF indicates stack-alignment or shadow-space canary failure.'
        })
    }

    # Mixed-width and real 64-bit pointer/handle qualification leaf.
    # The native HANDLE pseudo-value from GetCurrentProcess is all-one bits;
    # independent expected values are embedded here, not supplied by the call planner.
    $mixedBytes = [System.Collections.Generic.List[byte]]::new()
    $mixedFailureBranches = [System.Collections.Generic.List[int]]::new()
    $mixedBytes.AddRange([byte[]]@(0x49,0x89,0xE2))       # mov r10,rsp
    $mixedBytes.AddRange([byte[]]@(0x49,0x83,0xE2,0x0F)) # and r10,0x0f
    $mixedBytes.AddRange([byte[]]@(0x49,0x83,0xFA,0x08)) # cmp r10,8
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))    # jne failure

    for ($slot = 0; $slot -lt $shadowOffsets.Count; $slot++) {
        $value = [UInt64]$shadowValues[$slot]
        $mixedBytes.AddRange([byte[]]@(0x49,0xBA))
        $mixedBytes.AddRange([BitConverter]::GetBytes($value))
        $offset = [byte]$shadowOffsets[$slot]
        $mixedBytes.AddRange([byte[]]@(0x4C,0x89,0x54,0x24,$offset)) # mov [rsp+disp8],r10
        $mixedBytes.AddRange([byte[]]@(0x4C,0x39,0x54,0x24,$offset)) # cmp [rsp+disp8],r10
        $mixedFailureBranches.Add($mixedBytes.Count + 2)
        $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))
    }

    # Argument 1: 64-bit HANDLE in RCX must be the full pseudo-handle bit pattern.
    $mixedBytes.AddRange([byte[]]@(0x49,0x89,0xCA)) # mov r10,rcx
    $mixedBytes.AddRange([byte[]]@(0x49,0xBB))
    $mixedBytes.AddRange([BitConverter]::GetBytes([UInt64]::MaxValue))
    $mixedBytes.AddRange([byte[]]@(0x4D,0x39,0xDA)) # cmp r10,r11
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    # Arguments 2-4: independently chosen 32-bit values in EDX, R8D and R9D.
    $mixedBytes.AddRange([byte[]]@(0x81,0xFA))
    $mixedBytes.AddRange([BitConverter]::GetBytes([UInt32]0x13579BDF))
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    $mixedBytes.AddRange([byte[]]@(0x41,0x81,0xF8))
    $mixedBytes.AddRange([BitConverter]::GetBytes([UInt32]0x2468ACE0))
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    $mixedBytes.AddRange([byte[]]@(0x41,0x81,0xF9))
    $mixedBytes.AddRange([BitConverter]::GetBytes([UInt32]0x55AA33CC))
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    # Argument 5: full-width HANDLE in caller stack slot 0, at entry RSP+0x28.
    $mixedBytes.AddRange([byte[]]@(0x4C,0x8B,0x54,0x24,0x28)) # mov r10,[rsp+0x28]
    $mixedBytes.AddRange([byte[]]@(0x4D,0x39,0xDA))            # cmp r10,r11
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    # Argument 6: DWORD in caller stack slot 1, at entry RSP+0x30.
    $mixedBytes.AddRange([byte[]]@(0x44,0x8B,0x54,0x24,0x30)) # mov r10d,[rsp+0x30]
    $mixedBytes.AddRange([byte[]]@(0x41,0x81,0xFA))
    $mixedBytes.AddRange([BitConverter]::GetBytes([UInt32]0x3A5C7E91))
    $mixedFailureBranches.Add($mixedBytes.Count + 2)
    $mixedBytes.AddRange([byte[]]@(0x0F,0x85,0,0,0,0))

    $mixedBytes.AddRange([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)) # mov eax,1; ret
    $mixedFailureNames = @(
        'entry_rsp_alignment',
        'shadow_slot_0',
        'shadow_slot_1',
        'shadow_slot_2',
        'shadow_slot_3',
        'register_handle_rcx',
        'register_dword_rdx',
        'register_dword_r8',
        'register_dword_r9',
        'stack_handle_rsp_28',
        'stack_dword_rsp_30'
    )
    $mixedFailureTargets = [System.Collections.Generic.List[int]]::new()
    for ($failureIndex = 0; $failureIndex -lt $mixedFailureBranches.Count; $failureIndex++) {
        $targetOffset = $mixedBytes.Count
        $mixedFailureTargets.Add($targetOffset)
        $failureCode = [UInt32]([Int64]4294901761 + [Int64]$failureIndex)
        $mixedBytes.Add(0xB8) # mov eax,imm32
        $mixedBytes.AddRange([BitConverter]::GetBytes($failureCode))
        $mixedBytes.Add(0xC3) # ret
        $displacementOffset = $mixedFailureBranches[$failureIndex]
        $displacement = [Int32]($targetOffset - ($displacementOffset + 4))
        $encodedDisplacement = [BitConverter]::GetBytes($displacement)
        for ($byteIndex = 0; $byteIndex -lt 4; $byteIndex++) {
            $mixedBytes[$displacementOffset + $byteIndex] = $encodedDisplacement[$byteIndex]
        }
    }

    $definitions.Add([pscustomobject]@{
        symbol = 'SharnouProbeMixed'
        label = '__sharnou_a4b_probe_mixed'
        kind = 'native_a4b_call_boundary_probe_leaf'
        bytes = $mixedBytes.ToArray()
        expected_size_bytes = $mixedBytes.Count
        argument_registers = @(
            [pscustomobject]@{position=1;location='register';register='RCX';stack_offset_from_entry_rsp=$null;width_bits=64;canonical_type='HANDLE'}
            [pscustomobject]@{position=2;location='register';register='RDX';stack_offset_from_entry_rsp=$null;width_bits=32;canonical_type='DWORD'}
            [pscustomobject]@{position=3;location='register';register='R8';stack_offset_from_entry_rsp=$null;width_bits=32;canonical_type='DWORD'}
            [pscustomobject]@{position=4;location='register';register='R9';stack_offset_from_entry_rsp=$null;width_bits=32;canonical_type='DWORD'}
            [pscustomobject]@{position=5;location='stack';register=$null;stack_offset_from_entry_rsp=0x28;width_bits=64;canonical_type='HANDLE'}
            [pscustomobject]@{position=6;location='stack';register=$null;stack_offset_from_entry_rsp=0x30;width_bits=32;canonical_type='DWORD'}
        )
        failure_codes = @($mixedFailureNames | ForEach-Object -Begin {$index=1} -Process {[pscustomobject]@{code=("0x{0:X8}" -f (0xFFFF0000 + $index));check=$_};$index++})
        return_contract = 'DWORD 1 indicates exact full-width HANDLE checks in RCX and stack slot 5, plus exact DWORD checks in RDX/R8/R9 and stack slot 6. Failure codes 0xFFFF0001 through 0xFFFF000B identify the first failing check.'
    })

    return $definitions.ToArray()
}
