Set-StrictMode -Version Latest

function New-A4C5ProbeBuilder {
    return [pscustomobject]@{
        Bytes = [System.Collections.Generic.List[byte]]::new()
        Labels = [System.Collections.Generic.Dictionary[string,int]]::new([System.StringComparer]::Ordinal)
        Fixups = [System.Collections.Generic.List[object]]::new()
    }
}

function Add-A4C5ProbeBytes {
    param(
        [Parameter(Mandatory=$true)][object]$Builder,
        [Parameter(Mandatory=$true)][byte[]]$Bytes
    )
    $Builder.Bytes.AddRange($Bytes)
}

function Mark-A4C5ProbeLabel {
    param(
        [Parameter(Mandatory=$true)][object]$Builder,
        [Parameter(Mandatory=$true)][string]$Label
    )
    if ($Builder.Labels.ContainsKey($Label)) { throw "C5.4 duplicate code label '$Label'." }
    $Builder.Labels.Add($Label,[int]$Builder.Bytes.Count)
}

function Add-A4C5ProbeBranch {
    param(
        [Parameter(Mandatory=$true)][object]$Builder,
        [Parameter(Mandatory=$true)][byte[]]$Opcode,
        [Parameter(Mandatory=$true)][string]$Target
    )
    if ($Opcode.Length -notin @(1,2)) { throw 'C5.4 branch opcode must be one or two bytes.' }
    $Builder.Bytes.AddRange($Opcode)
    $displacementOffset = [int]$Builder.Bytes.Count
    $Builder.Bytes.AddRange([byte[]]@(0,0,0,0))
    $Builder.Fixups.Add([pscustomobject]@{displacement_offset=$displacementOffset;target=$Target})
}

function Complete-A4C5ProbeBuilder {
    param([Parameter(Mandatory=$true)][object]$Builder)
    foreach ($fixup in $Builder.Fixups) {
        if (-not $Builder.Labels.ContainsKey([string]$fixup.target)) {
            throw "C5.4 unresolved branch label '$($fixup.target)'."
        }
        $nextInstruction = [int]$fixup.displacement_offset + 4
        $displacement = [int]$Builder.Labels[[string]$fixup.target] - $nextInstruction
        $encoded = [BitConverter]::GetBytes([Int32]$displacement)
        for ($i=0; $i -lt 4; $i++) {
            $Builder.Bytes[[int]$fixup.displacement_offset + $i] = $encoded[$i]
        }
    }
    if ($Builder.Bytes.Count -le 0) { throw 'C5.4 native probe leaf cannot be empty.' }
    return ,$Builder.Bytes.ToArray()
}

function New-A4C5ProbeLeaf {
    param(
        [Parameter(Mandatory=$true)][string]$Symbol,
        [Parameter(Mandatory=$true)][string]$Label,
        [Parameter(Mandatory=$true)][byte[]]$Bytes,
        [Parameter(Mandatory=$true)][string]$Operation,
        [Parameter(Mandatory=$true)][string]$ReturnContract,
        [Parameter(Mandatory=$true)][object[]]$Arguments
    )
    return [pscustomobject][ordered]@{
        symbol=$Symbol
        label=$Label
        kind='native_c5_memory_probe_leaf'
        bytes=$Bytes
        expected_size_bytes=$Bytes.Length
        operation=$Operation
        return_contract=$ReturnContract
        argument_registers=$Arguments
        required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber','bounds_checked_before_access')
    }
}

function Get-A4C5NativeMemoryProbeExports {
    [CmdletBinding()]
    param()

    $spanArguments = @(
        [pscustomobject]@{position=1;register='RCX';width_bits=64;semantic='borrowed data pointer'},
        [pscustomobject]@{position=2;register='RDX';width_bits=64;semantic='capacity_bytes'}
    )
    $pairArguments = @(
        [pscustomobject]@{position=1;register='RCX';width_bits=64;semantic='source data pointer'},
        [pscustomobject]@{position=2;register='RDX';width_bits=64;semantic='source capacity_bytes'},
        [pscustomobject]@{position=3;register='R8';width_bits=64;semantic='destination data pointer'},
        [pscustomobject]@{position=4;register='R9';width_bits=64;semantic='destination capacity_bytes'}
    )
    $mergeArguments = @(
        [pscustomobject]@{position=1;register='RCX';width_bits=64;semantic='sourceA data pointer'},
        [pscustomobject]@{position=2;register='RDX';width_bits=64;semantic='sourceA capacity_bytes'},
        [pscustomobject]@{position=3;register='R8';width_bits=64;semantic='sourceB data pointer'},
        [pscustomobject]@{position=4;register='R9';width_bits=64;semantic='sourceB capacity_bytes'},
        [pscustomobject]@{position=5;register='[RSP+0x28]';width_bits=64;semantic='destination data pointer'},
        [pscustomobject]@{position=6;register='[RSP+0x30]';width_bits=64;semantic='destination capacity_bytes'}
    )
    $singleArguments = @(
        [pscustomobject]@{position=1;register='RCX';width_bits=64;semantic='borrowed scalar pointer'}
    )

    # ReadU8Span: checksum all bytes within [0, capacity_bytes), leave the
    # caller's storage unchanged, and return the bounded byte count in EAX.
    $read = New-A4C5ProbeBuilder
    Add-A4C5ProbeBytes $read ([byte[]]@(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)) # cmp rdx,4096
    Add-A4C5ProbeBranch $read ([byte[]]@(0x0F,0x87)) 'invalid'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x48,0x85,0xD2)) # test rdx,rdx
    Add-A4C5ProbeBranch $read ([byte[]]@(0x0F,0x84)) 'done'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x48,0x85,0xC9)) # test rcx,rcx
    Add-A4C5ProbeBranch $read ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x49,0x89,0xCA,0x49,0x01,0xD2)) # r10=rcx; r10+=rdx
    Add-A4C5ProbeBranch $read ([byte[]]@(0x0F,0x82)) 'invalid' # jc
    Add-A4C5ProbeBytes $read ([byte[]]@(0x45,0x31,0xC0))       # xor r8d,r8d
    Add-A4C5ProbeBytes $read ([byte[]]@(0x45,0x31,0xC9))       # xor r9d,r9d
    Mark-A4C5ProbeLabel $read 'loop'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x4C,0x3B,0xC2))       # cmp r8,rdx
    Add-A4C5ProbeBranch $read ([byte[]]@(0x0F,0x83)) 'done'   # jae done
    Add-A4C5ProbeBytes $read ([byte[]]@(0x4E,0x0F,0xB6,0x14,0x01)) # movzx r10d,byte [rcx+r8]
    Add-A4C5ProbeBytes $read ([byte[]]@(0x45,0x01,0xD1))       # add r9d,r10d
    Add-A4C5ProbeBytes $read ([byte[]]@(0x49,0xFF,0xC0))       # inc r8
    Add-A4C5ProbeBranch $read ([byte[]]@(0xE9)) 'loop'
    Mark-A4C5ProbeLabel $read 'done'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x89,0xD0,0xC3))       # mov eax,edx; ret
    Mark-A4C5ProbeLabel $read 'invalid'
    Add-A4C5ProbeBytes $read ([byte[]]@(0x31,0xC0,0xC3))       # xor eax,eax; ret
    $readBytes=Complete-A4C5ProbeBuilder $read

    # WriteU8Span: deterministic pattern (index*13 + 0x5A) mod 256.
    # The loop tests index < length before every store and never reads payload.
    $write = New-A4C5ProbeBuilder
    Add-A4C5ProbeBytes $write ([byte[]]@(0x48,0x81,0xFA,0x00,0x10,0x00,0x00)) # cmp rdx,4096
    Add-A4C5ProbeBranch $write ([byte[]]@(0x0F,0x87)) 'invalid'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x48,0x85,0xD2)) # test rdx,rdx
    Add-A4C5ProbeBranch $write ([byte[]]@(0x0F,0x84)) 'done'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x48,0x85,0xC9)) # test rcx,rcx
    Add-A4C5ProbeBranch $write ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x49,0x89,0xCA,0x49,0x01,0xD2))
    Add-A4C5ProbeBranch $write ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x45,0x31,0xC0))      # xor r8d,r8d
    Mark-A4C5ProbeLabel $write 'loop'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x4C,0x3B,0xC2))      # cmp r8,rdx
    Add-A4C5ProbeBranch $write ([byte[]]@(0x0F,0x83)) 'done'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x45,0x89,0xC2))      # mov r10d,r8d
    Add-A4C5ProbeBytes $write ([byte[]]@(0x45,0x6B,0xD2,0x0D)) # imul r10d,r10d,13
    Add-A4C5ProbeBytes $write ([byte[]]@(0x41,0x80,0xC2,0x5A)) # add r10b,0x5A
    Add-A4C5ProbeBytes $write ([byte[]]@(0x4E,0x88,0x14,0x01)) # mov byte [rcx+r8],r10b
    Add-A4C5ProbeBytes $write ([byte[]]@(0x49,0xFF,0xC0))      # inc r8
    Add-A4C5ProbeBranch $write ([byte[]]@(0xE9)) 'loop'
    Mark-A4C5ProbeLabel $write 'done'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x89,0xD0,0xC3))      # mov eax,edx; ret
    Mark-A4C5ProbeLabel $write 'invalid'
    Add-A4C5ProbeBytes $write ([byte[]]@(0x31,0xC0,0xC3))
    $writeBytes=Complete-A4C5ProbeBuilder $write

    # TransformI32Span: require a byte count divisible by four, then perform
    # one checked 4-byte load/store per iteration. Return processed bytes.
    $transform = New-A4C5ProbeBuilder
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x48,0x81,0xFA,0x00,0x10,0x00,0x00))
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x87)) 'invalid'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0xF6,0xC2,0x03))  # test dl,3
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x85)) 'invalid'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x48,0x85,0xD2))
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x84)) 'done'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x48,0x85,0xC9))
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x49,0x89,0xCA,0x49,0x01,0xD2))
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x45,0x31,0xC0)) # xor r8d,r8d
    Mark-A4C5ProbeLabel $transform 'loop'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x4C,0x3B,0xC2)) # cmp r8,rdx
    Add-A4C5ProbeBranch $transform ([byte[]]@(0x0F,0x83)) 'done'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x4E,0x8B,0x14,0x01)) # mov r10d,[rcx+r8]
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x41,0x81,0xC2,0x04,0x03,0x02,0x01)) # add r10d,0x01020304
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x4E,0x89,0x14,0x01)) # mov [rcx+r8],r10d
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x49,0x83,0xC0,0x04)) # add r8,4
    Add-A4C5ProbeBranch $transform ([byte[]]@(0xE9)) 'loop'
    Mark-A4C5ProbeLabel $transform 'done'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x89,0xD0,0xC3)) # mov eax,edx; ret
    Mark-A4C5ProbeLabel $transform 'invalid'
    Add-A4C5ProbeBytes $transform ([byte[]]@(0x31,0xC0,0xC3)) # xor eax,eax; ret
    $transformBytes=Complete-A4C5ProbeBuilder $transform

    # CopyU8Pair: process min(source length, destination capacity) bytes.
    $copy = New-A4C5ProbeBuilder
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x49,0x3B,0xD1))       # cmp rdx,r9
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x49,0x0F,0x47,0xD1)) # cmova rdx,r9
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x48,0x81,0xFA,0x00,0x10,0x00,0x00))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x87)) 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x48,0x85,0xD2))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x84)) 'done'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x48,0x85,0xC9))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x4D,0x85,0xC0))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x49,0x89,0xCA,0x49,0x01,0xD2))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x4D,0x89,0xC3,0x49,0x01,0xD3))
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x31,0xC0))            # xor eax,eax
    Mark-A4C5ProbeLabel $copy 'loop'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x48,0x3B,0xC2))       # cmp rax,rdx
    Add-A4C5ProbeBranch $copy ([byte[]]@(0x0F,0x83)) 'done'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x44,0x0F,0xB6,0x14,0x01)) # movzx r10d,byte [rcx+rax]
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x45,0x88,0x14,0x00)) # mov byte [r8+rax],r10b
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x48,0xFF,0xC0))       # inc rax
    Add-A4C5ProbeBranch $copy ([byte[]]@(0xE9)) 'loop'
    Mark-A4C5ProbeLabel $copy 'done'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0xC3))                 # ret (EAX holds count)
    Mark-A4C5ProbeLabel $copy 'invalid'
    Add-A4C5ProbeBytes $copy ([byte[]]@(0x31,0xC0,0xC3))
    $copyBytes=Complete-A4C5ProbeBuilder $copy

    # MergeThreeBuffers: stack arguments are read as full 64-bit pointer/length
    # values from entry RSP+0x28 and RSP+0x30. Destination receives (A+B) mod 256.
    $merge = New-A4C5ProbeBuilder
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4C,0x8B,0x54,0x24,0x28)) # mov r10,[rsp+0x28]
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4C,0x8B,0x5C,0x24,0x30)) # mov r11,[rsp+0x30]
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x49,0x3B,0xD1))           # cmp rdx,r9
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x49,0x0F,0x47,0xD1))     # cmova rdx,r9
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x49,0x3B,0xD3))           # cmp rdx,r11
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x49,0x0F,0x47,0xD3))     # cmova rdx,r11
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x48,0x81,0xFA,0x00,0x10,0x00,0x00))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x87)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x48,0x85,0xD2))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x84)) 'done'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x48,0x85,0xC9))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4D,0x85,0xC0))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4D,0x85,0xD2))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x84)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x49,0x89,0xCB,0x49,0x01,0xD3))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4D,0x89,0xC3,0x49,0x01,0xD3))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x4D,0x89,0xD3,0x49,0x01,0xD3))
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x82)) 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x31,0xC0))                # xor eax,eax
    Mark-A4C5ProbeLabel $merge 'loop'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x48,0x3B,0xC2))          # cmp rax,rdx
    Add-A4C5ProbeBranch $merge ([byte[]]@(0x0F,0x83)) 'done'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x44,0x0F,0xB6,0x0C,0x01)) # movzx r9d,byte [rcx+rax]
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x45,0x0F,0xB6,0x1C,0x00)) # movzx r11d,byte [r8+rax]
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x45,0x00,0xD9))          # add r9b,r11b
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x45,0x88,0x0C,0x02))     # mov byte [r10+rax],r9b
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x48,0xFF,0xC0))          # inc rax
    Add-A4C5ProbeBranch $merge ([byte[]]@(0xE9)) 'loop'
    Mark-A4C5ProbeLabel $merge 'done'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x89,0xD0,0xC3))           # mov eax,edx; ret
    Mark-A4C5ProbeLabel $merge 'invalid'
    Add-A4C5ProbeBytes $merge ([byte[]]@(0x31,0xC0,0xC3))
    $mergeBytes=Complete-A4C5ProbeBuilder $merge

    $readSingle = [byte[]]@(0x0F,0xB6,0x01,0xC3) # movzx eax,byte [rcx]; ret
    $readWriteSingle = [byte[]]@(0x8B,0x01,0x83,0xC0,0x07,0x89,0x01,0xB8,0x01,0x00,0x00,0x00,0xC3)

    return @(
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeReadU8Span' -Label '__sharnou_c5_probe_read_u8_span' -Bytes $readBytes -Operation 'bounds_checked_u8_read_checksum' -ReturnContract 'DWORD bytes_read; capacity_bytes above 4096 returns zero; otherwise EAX equals capacity_bytes' -Arguments $spanArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeWriteU8Span' -Label '__sharnou_c5_probe_write_u8_span' -Bytes $writeBytes -Operation 'bounds_checked_u8_write_pattern_13x_plus_5a' -ReturnContract 'DWORD bytes_written; capacity_bytes above 4096 returns zero; otherwise EAX equals capacity_bytes' -Arguments $spanArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeTransformI32Span' -Label '__sharnou_c5_probe_transform_i32_span' -Bytes $transformBytes -Operation 'bounds_checked_i32_add_0x01020304' -ReturnContract 'DWORD bytes_processed; non-divisible byte lengths return zero' -Arguments $spanArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeCopyU8Pair' -Label '__sharnou_c5_probe_copy_u8_pair' -Bytes $copyBytes -Operation 'bounds_checked_u8_copy_min_capacity' -ReturnContract 'DWORD bytes_copied; EAX equals min(source,destination)' -Arguments $pairArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeMergeThreeBuffers' -Label '__sharnou_c5_probe_merge_three_buffers' -Bytes $mergeBytes -Operation 'bounds_checked_u8_pairwise_sum_stack_arguments' -ReturnContract 'DWORD bytes_written; EAX equals min(sourceA,sourceB,destination)' -Arguments $mergeArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeReadU8Single' -Label '__sharnou_c5_probe_read_u8_single' -Bytes $readSingle -Operation 'read_one_u8' -ReturnContract 'DWORD scalar U8 value' -Arguments $singleArguments),
        (New-A4C5ProbeLeaf -Symbol 'SharnouProbeReadWriteI32Single' -Label '__sharnou_c5_probe_read_write_i32_single' -Bytes $readWriteSingle -Operation 'increment_one_i32_by_7' -ReturnContract 'DWORD status 1 after in-place update' -Arguments $singleArguments)
    )
}
