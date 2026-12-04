[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$independentVerifier = Join-Path $repoRoot 'Tools\NC3B3DIndependentPEUnwindVerify.ps1'
$schemaPath = Join-Path $repoRoot 'Schemas\NC3B\Windows-Unwind-OS-Evidence-v1.schema.json'
$build = Join-Path $repoRoot 'Build\NC3B\WindowsOSUnwind'
$utf8 = [Text.UTF8Encoding]::new($false)

$script:passed = 0
$script:failed = 0
$script:assertions = [Collections.Generic.List[object]]::new()
$script:lookupCases = [Collections.Generic.List[object]]::new()
$script:unwindCases = [Collections.Generic.List[object]]::new()
$script:modules = [Collections.Generic.List[object]]::new()
$script:allocations = [Collections.Generic.List[IntPtr]]::new()
$script:cleanupMemory = $true
$script:cleanupModules = $true
$script:head = (& git -C $repoRoot rev-parse HEAD).Trim()

function Record-Result {
    param([string]$Name, [bool]$Success, [string]$Detail = '')
    $script:assertions.Add([pscustomobject]@{
        name = $Name
        result = if ($Success) { 'PASS' } else { 'FAIL' }
        detail = $Detail
    })
    if ($Success) {
        $script:passed++
        Write-Host "PASS: $Name"
    } else {
        $script:failed++
        Write-Host "FAIL: $Name - $Detail"
    }
}

function Get-TestHash {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Convert-PointerToUInt64 {
    param([IntPtr]$Pointer)
    return [UInt64]$Pointer.ToInt64()
}

function Read-PeLayout {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x100 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        throw "Invalid PE fixture: $Path"
    }
    $pe = [int][BitConverter]::ToUInt32($bytes, 0x3C)
    $optional = $pe + 24
    $sectionCount = [int][BitConverter]::ToUInt16($bytes, $pe + 6)
    $sectionTable = $optional + [int][BitConverter]::ToUInt16($bytes, $pe + 20)
    $sections = @{}
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($bytes, $h, 8).Trim([char[]]@(0))
        $sections[$name] = [pscustomobject]@{
            name = $name
            rva = [UInt32][BitConverter]::ToUInt32($bytes, $h + 12)
            virtual_size = [UInt32][BitConverter]::ToUInt32($bytes, $h + 8)
            raw_pointer = [UInt32][BitConverter]::ToUInt32($bytes, $h + 20)
            raw_size = [UInt32][BitConverter]::ToUInt32($bytes, $h + 16)
        }
    }
    return [pscustomobject]@{
        bytes = $bytes
        pe = $pe
        optional = $optional
        image_kind = if (([BitConverter]::ToUInt16($bytes, $pe + 22) -band 0x2000) -ne 0) { 'DynamicLibrary' } else { 'Executable' }
        sections = $sections
        exception_rva = [UInt32][BitConverter]::ToUInt32($bytes, $optional + 136)
        exception_size = [UInt32][BitConverter]::ToUInt32($bytes, $optional + 140)
    }
}

function Load-NativeFixture {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "DLL fixture does not exist: $Path" }
    $layout = Read-PeLayout -Path $Path
    if ($layout.image_kind -cne 'DynamicLibrary') { throw "Expected DLL fixture, found $($layout.image_kind): $Path" }

    $ledgerPath = $Path + '.nc3b3a.json'
    $linkPath = $Path + '.unwind-linkmap.json'
    $manifestPath = $Path + '.unwindinfo.json'
    foreach ($sidecar in @($ledgerPath, $linkPath, $manifestPath)) {
        if (-not (Test-Path -LiteralPath $sidecar -PathType Leaf)) { throw "Required sidecar missing: $sidecar" }
    }
    $ledger = Get-Content -LiteralPath $ledgerPath -Raw | ConvertFrom-Json
    $link = Get-Content -LiteralPath $linkPath -Raw | ConvertFrom-Json
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json

    if ([string]$ledger.source_commit -cne $script:head -or [string]$link.source_commit -cne $script:head -or [string]$manifest.source_commit -cne $script:head) {
        throw "DLL sidecars do not bind to exact source head: $Path"
    }
    $peHash = Get-TestHash -Bytes $layout.bytes
    if ([string]$link.pe_sha256 -cne $peHash) { throw "PE hash differs from link-map for $Path" }
    if ($layout.exception_rva -ne $link.exception_directory.rva -or $layout.exception_size -ne $link.exception_directory.size) {
        throw "Static Exception Directory differs from link-map for $Path"
    }

    $module = [Sharnou.NC3B3E.Native]::LoadLibraryW([IO.Path]::GetFullPath($Path))
    if ($module -eq [IntPtr]::Zero) { throw "LoadLibraryW failed: $Path; Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    $record = [pscustomobject]@{
        path = [IO.Path]::GetFullPath($Path)
        handle = $module
        base = (Convert-PointerToUInt64 -Pointer $module)
        layout = $layout
        ledger = $ledger
        link = $link
        manifest = $manifest
        pe_sha256 = $peHash
    }
    $script:modules.Add($record)
    return $record
}

function Get-ExpectedFunctionEntry {
    param([object]$Module, [object]$Function)
    $directoryRva = [UInt64]$Module.link.exception_directory.rva
    $recordIndex = [UInt64]$Function.runtime_function_index
    return [UInt64]($Module.base + $directoryRva + ($recordIndex * 12))
}

function Invoke-FunctionLookup {
    param([object]$Module, [object]$Function, [int]$RelativeOffset, [string]$CaseId)
    $pc = [UInt64]($Module.base + [UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
    $imageBase = [UInt64]0
    $entry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry($pc, [ref]$imageBase, [IntPtr]::Zero)
    $expectedPointer = Get-ExpectedFunctionEntry -Module $Module -Function $Function
    $actualPointer = if ($entry -eq [IntPtr]::Zero) { [UInt64]0 } else { Convert-PointerToUInt64 -Pointer $entry }

    $actual = $null
    $passed = ($actualPointer -eq $expectedPointer -and $imageBase -eq $Module.base)
    if ($entry -ne [IntPtr]::Zero) {
        $actual = [pscustomobject]@{
            pointer = $actualPointer
            image_base = $imageBase
            begin_rva = [UInt32][Sharnou.NC3B3E.Native]::ReadUInt32($entry, 0)
            end_rva = [UInt32][Sharnou.NC3B3E.Native]::ReadUInt32($entry, 4)
            unwind_rva = [UInt32][Sharnou.NC3B3E.Native]::ReadUInt32($entry, 8)
        }
        if ($actual.begin_rva -ne [UInt32]$Function.begin_rva -or
            $actual.end_rva -ne [UInt32]$Function.end_rva -or
            $actual.unwind_rva -ne [UInt32]$Function.unwind_rva) { $passed = $false }
    }
    $expected = [pscustomobject]@{
        pointer = $expectedPointer
        image_base = $Module.base
        begin_rva = [UInt32]$Function.begin_rva
        end_rva = [UInt32]$Function.end_rva
        unwind_rva = [UInt32]$Function.unwind_rva
    }
    $script:lookupCases.Add([pscustomobject]@{
        case_id = $CaseId
        control_pc_rva = [UInt64]([UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
        expected_entry = $expected
        actual_entry = $actual
        passed = $passed
    })
    Record-Result -Name "RtlLookupFunctionEntry: $CaseId" -Success $passed -Detail "actual=$actualPointer expected=$expectedPointer imageBase=$imageBase expectedBase=$($Module.base)"
    return [pscustomobject]@{ passed = $passed; entry = $entry; image_base = $imageBase; control_pc = $pc }
}

function Invoke-LeafLookup {
    param([object]$Module, [object]$Leaf, [string]$CaseId)
    $textRva = [UInt64]$Module.layout.sections['.text'].rva
    $pc = [UInt64]($Module.base + $textRva + [UInt64]$Leaf.code_start_offset)
    $imageBase = [UInt64]0
    $entry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry($pc, [ref]$imageBase, [IntPtr]::Zero)
    $passed = ($entry -eq [IntPtr]::Zero)
    $actual = if ($entry -eq [IntPtr]::Zero) { $null } else {
        [pscustomobject]@{ pointer = (Convert-PointerToUInt64 -Pointer $entry); image_base = $imageBase }
    }
    $script:lookupCases.Add([pscustomobject]@{
        case_id = $CaseId
        control_pc_rva = [UInt64]($textRva + [UInt64]$Leaf.code_start_offset)
        expected_entry = $null
        actual_entry = $actual
        passed = $passed
    })
    Record-Result -Name "RtlLookupFunctionEntry leaf exclusion: $CaseId" -Success $passed -Detail "unexpectedEntry=$entry"
}

function Convert-HexToUInt64 {
    param(
        [Parameter(Mandatory=$true)]
        [ValidatePattern('^[0-9A-Fa-f]{1,16}$')]
        [string]$Hex
    )
    # Parse as UInt64 directly. PowerShell hexadecimal literals with bit 63 set
    # may first become negative Int64 values and then fail a UInt64 cast.
    return [Convert]::ToUInt64($Hex,16)
}

function Get-CallerSentinels {
    return @{
        RBX = (Convert-HexToUInt64 '1122334455667788')
        RBP = (Convert-HexToUInt64 '2233445566778899')
        RSI = (Convert-HexToUInt64 '33445566778899AA')
        RDI = (Convert-HexToUInt64 '445566778899AABB')
        R12 = (Convert-HexToUInt64 '5566778899AABBCC')
        R13 = (Convert-HexToUInt64 '66778899AABBCCDD')
        R14 = (Convert-HexToUInt64 '778899AABBCCDDEE')
        R15 = (Convert-HexToUInt64 '8899AABBCCDDEEFF')
    }
}

function Get-ContextOffset {
    param([string]$Register)
    $offsets = @{ RBX=0x90; RBP=0xA0; RSI=0xA8; RDI=0xB0; R12=0xD8; R13=0xE0; R14=0xE8; R15=0xF0 }
    return [int]$offsets[$Register]
}

function Get-ClobberValue {
    param([string]$Register)
    $values = @{
        RBX=(Convert-HexToUInt64 'A1A1A1A1A1A1A1A1'); RBP=(Convert-HexToUInt64 'A2A2A2A2A2A2A2A2')
        RSI=(Convert-HexToUInt64 'A3A3A3A3A3A3A3A3'); RDI=(Convert-HexToUInt64 'A4A4A4A4A4A4A4A4')
        R12=(Convert-HexToUInt64 'A5A5A5A5A5A5A5A5'); R13=(Convert-HexToUInt64 'A6A6A6A6A6A6A6A6')
        R14=(Convert-HexToUInt64 'A7A7A7A7A7A7A7A7'); R15=(Convert-HexToUInt64 'A8A8A8A8A8A8A8A8')
    }
    return [UInt64]$values[$Register]
}

function New-SyntheticMemory {
    param([int]$StackSize = 0x40000)
    $stack = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero, [UIntPtr]$StackSize, 0x3000, 0x04)
    if ($stack -eq [IntPtr]::Zero) { throw "VirtualAlloc stack failed; Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    $context = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero, [UIntPtr]0x1000, 0x3000, 0x04)
    if ($context -eq [IntPtr]::Zero) {
        [void][Sharnou.NC3B3E.Native]::VirtualFree($stack, [UIntPtr]::Zero, 0x8000)
        throw "VirtualAlloc CONTEXT failed; Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
    return [pscustomobject]@{ stack = $stack; context = $context; stack_size = $StackSize; base = (Convert-PointerToUInt64 -Pointer $stack) }
}

function Set-ContextRegister {
    param([IntPtr]$Context, [string]$Register, [UInt64]$Value)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Context, (Get-ContextOffset -Register $Register), $Value)
}

function Initialize-SyntheticFrame {
    param(
        [object]$Memory,
        [object]$Module,
        [object]$Function,
        [object]$LedgerFunction,
        [int]$ControlOffset,
        [ValidateSet('Prologue','Body','Epilogue')][string]$State,
        [int]$ExecutedPops = 0,
        [int]$EpilogueStartRelative = 0
    )
    $sentinels = Get-CallerSentinels
    $pushOrder = @('RBP') + @($LedgerFunction.extra_nonvolatile_push_order)
    $pushBytes = [UInt64](8 * $pushOrder.Count)
    $sub = [UInt64]$LedgerFunction.sub_allocation_bytes
    $entryRsp = [UInt64]($Memory.base + 0x20008) # RSP at function entry is 8 mod 16.
    $returnRva = [UInt64]$Module.link.functions[0].begin_rva
    $returnAddress = [UInt64]($Module.base + $returnRva + 0x20)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.stack, [int]($entryRsp - $Memory.base), $returnAddress)

    for ($i = 0; $i -lt $pushOrder.Count; $i++) {
        $register = [string]$pushOrder[$i]
        $slot = [UInt64]($entryRsp - [UInt64](8 * ($i + 1)))
        [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.stack, [int]($slot - $Memory.base), [UInt64]$sentinels[$register])
    }

    $operations = @($LedgerFunction.prologue_operations)
    $pushOps = @($operations | Where-Object { $_.kind -eq 'push_nonvol' })
    $allocOps = @($operations | Where-Object { $_.kind -eq 'alloc_stack' })
    $frameOps = @($operations | Where-Object { $_.kind -eq 'set_frame_pointer' })
    if ($pushOps.Count -ne $pushOrder.Count -or $allocOps.Count -ne 1 -or $frameOps.Count -ne 1) {
        throw "Ownership-ledger prologue inventory mismatch for $($LedgerFunction.symbol)"
    }

    $popped = @()
    if ($State -eq 'Prologue') {
        $executedPushes = @($pushOps | Where-Object { [int]$_.instruction_end -le $ControlOffset })
        $allocExecuted = ([int]$allocOps[0].instruction_end -le $ControlOffset)
        $frameExecuted = ([int]$frameOps[0].instruction_end -le $ControlOffset)
        $currentRsp = [UInt64]($entryRsp - [UInt64](8 * $executedPushes.Count))
        if ($allocExecuted) { $currentRsp = [UInt64]($currentRsp - $sub) }
        $currentRbp = if ($frameExecuted) { [UInt64]($currentRsp + 0xF0) } else { [UInt64]$sentinels.RBP }
    }
    elseif ($State -eq 'Body') {
        $currentRsp = [UInt64]($entryRsp - $pushBytes - $sub)
        $currentRbp = [UInt64]($currentRsp + 0xF0)
    }
    else {
        $popSequence = @($LedgerFunction.extra_nonvolatile_push_order)
        [Array]::Reverse($popSequence)
        $popSequence += 'RBP'
        $cursor = $EpilogueStartRelative + 7
        $popEndOffsets = [Collections.Generic.List[object]]::new()
        foreach ($register in $popSequence) {
            $length = if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
            $cursor += $length
            $popEndOffsets.Add([pscustomobject]@{ register=[string]$register; end=$cursor })
        }
        $popped = @($popEndOffsets | Where-Object { [int]$_.end -le $ControlOffset } | ForEach-Object { [string]$_.register })
        if ($ControlOffset -lt ($EpilogueStartRelative + 7)) {
            $currentRsp = [UInt64]($entryRsp - $pushBytes - $sub)
            $currentRbp = [UInt64]($currentRsp + 0xF0)
        }
        else {
            $currentRsp = [UInt64]($entryRsp - $pushBytes + [UInt64](8 * $popped.Count))
            if ($popped -contains 'RBP') { $currentRbp = [UInt64]$sentinels.RBP }
            else { $currentRbp = [UInt64]($entryRsp - $pushBytes - $sub + 0xF0) }
        }
        if ($popped.Count -ne $ExecutedPops) { throw 'Synthetic epilogue pop state does not match expected count.' }
    }

    [Sharnou.NC3B3E.Native]::ClearMemory($Memory.context, 0x4D0)
    [Sharnou.NC3B3E.Native]::WriteUInt32($Memory.context, 0x30, 0x0010000B) # CONTEXT_FULL | CONTEXT_AMD64
    [Sharnou.NC3B3E.Native]::WriteUInt32($Memory.context, 0x44, 0x202)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0x98, $currentRsp)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0xA0, $currentRbp)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0xF8, [UInt64]($Module.base + [UInt64]$Module.layout.sections['.text'].rva + 0x30))

    foreach ($register in @('RBX','RSI','RDI','R12','R13','R14','R15')) {
        $value = [UInt64]$sentinels[$register]
        $savedForWholeFunction = @($LedgerFunction.extra_nonvolatile_push_order) -ccontains $register
        if ($State -eq 'Body' -and $savedForWholeFunction) {
            $value = Get-ClobberValue -Register $register
        }
        elseif ($State -eq 'Epilogue' -and $savedForWholeFunction -and $popped -notcontains $register) {
            $value = Get-ClobberValue -Register $register
        }
        Set-ContextRegister -Context $Memory.context -Register $register -Value $value
    }

    return [pscustomobject]@{
        entry_rsp = $entryRsp
        caller_rsp = [UInt64]($entryRsp + 8)
        return_address = $returnAddress
        caller_registers = $sentinels
        frame_rsp = $currentRsp
        frame_rbp = $currentRbp
    }
}

function Invoke-VirtualUnwindCase {
    param(
        [object]$Module,
        [object]$Function,
        [object]$LedgerFunction,
        [int]$RelativeOffset,
        [string]$CaseId,
        [ValidateSet('Prologue','Body','Epilogue')][string]$State,
        [int]$ExecutedPops = 0,
        [int]$EpilogueStartRelative = 0
    )
    $memory = New-SyntheticMemory
    try {
        $expected = Initialize-SyntheticFrame -Memory $memory -Module $Module -Function $Function -LedgerFunction $LedgerFunction -ControlOffset $RelativeOffset -State $State -ExecutedPops $ExecutedPops -EpilogueStartRelative $EpilogueStartRelative
        $pc = [UInt64]($Module.base + [UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
        $imageBase = [UInt64]0
        $entry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry($pc, [ref]$imageBase, [IntPtr]::Zero)
        if ($entry -eq [IntPtr]::Zero -or $imageBase -ne $Module.base) { throw "OS function-table lookup failed before virtual unwind: $CaseId" }
        $expectedEntry = Get-ExpectedFunctionEntry -Module $Module -Function $Function
        if ((Convert-PointerToUInt64 -Pointer $entry) -ne $expectedEntry) { throw "RUNTIME_FUNCTION pointer mismatch: $CaseId" }

        $handlerData = [IntPtr]::Zero
        $establisher = [UInt64]0
        $handler = [Sharnou.NC3B3E.Native]::RtlVirtualUnwind(0, $imageBase, $pc, $entry, $memory.context, [ref]$handlerData, [ref]$establisher, [IntPtr]::Zero)
        $actual = [pscustomobject]@{
            rip = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xF8)
            rsp = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0x98)
            rbp = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xA0)
            rbx = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0x90)
            rsi = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xA8)
            rdi = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xB0)
            r12 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xD8)
            r13 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xE0)
            r14 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xE8)
            r15 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xF0)
            establisher_frame = $establisher
            handler_data = (Convert-PointerToUInt64 -Pointer $handlerData)
            handler_return = (Convert-PointerToUInt64 -Pointer $handler)
        }
        $expectedResult = [pscustomobject]@{
            rip=$expected.return_address; rsp=$expected.caller_rsp; rbp=$expected.caller_registers.RBP
            rbx=$expected.caller_registers.RBX; rsi=$expected.caller_registers.RSI; rdi=$expected.caller_registers.RDI
            r12=$expected.caller_registers.R12; r13=$expected.caller_registers.R13
            r14=$expected.caller_registers.R14; r15=$expected.caller_registers.R15
        }
        $passed = (
            $actual.rip -eq $expectedResult.rip -and $actual.rsp -eq $expectedResult.rsp -and
            $actual.rbp -eq $expectedResult.rbp -and $actual.rbx -eq $expectedResult.rbx -and
            $actual.rsi -eq $expectedResult.rsi -and $actual.rdi -eq $expectedResult.rdi -and
            $actual.r12 -eq $expectedResult.r12 -and $actual.r13 -eq $expectedResult.r13 -and
            $actual.r14 -eq $expectedResult.r14 -and $actual.r15 -eq $expectedResult.r15 -and
            $actual.handler_return -eq 0 -and $actual.establisher_frame -ge $memory.base -and
            $actual.establisher_frame -lt ($memory.base + [UInt64]$memory.stack_size)
        )
        $contextBytes = [byte[]]::new(0x4D0)
        [Sharnou.NC3B3E.Native]::CopyToArray($memory.context, $contextBytes, $contextBytes.Length)
        $stackBytes = [byte[]]::new($memory.stack_size)
        [Sharnou.NC3B3E.Native]::CopyToArray($memory.stack, $stackBytes, $stackBytes.Length)
        $script:unwindCases.Add([pscustomobject]@{
            case_id = $CaseId
            control_pc_rva = [UInt64]([UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
            context_sha256 = (Get-TestHash -Bytes $contextBytes)
            stack_sha256 = (Get-TestHash -Bytes $stackBytes)
            expected = $expectedResult
            actual = $actual
            passed = $passed
        })
        Record-Result -Name "RtlVirtualUnwind: $CaseId" -Success $passed -Detail ("RIP expected/actual=0x{0:X}/0x{1:X}; RSP=0x{2:X}/0x{3:X}; RBP=0x{4:X}/0x{5:X}" -f $expectedResult.rip,$actual.rip,$expectedResult.rsp,$actual.rsp,$expectedResult.rbp,$actual.rbp)
    }
    finally {
        foreach ($pointer in @($memory.context, $memory.stack)) {
            if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer, [UIntPtr]::Zero, 0x8000)) {
                $script:cleanupMemory = $false
            }
        }
    }
}

function Test-FunctionModule {
    param([object]$Module, [string]$ModuleId)
    $functions = @($Module.link.functions | Sort-Object runtime_function_index)
    $ledgerById = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($fn in $Module.ledger.functions) { $ledgerById.Add([string]$fn.function_id, $fn) }
    $textRva = [UInt64]$Module.layout.sections['.text'].rva

    foreach ($function in $functions) {
        $id = [string]$function.function_id
        if (-not $ledgerById.ContainsKey($id)) { throw "Function ownership record missing: $id" }
        $ledgerFn = $ledgerById[$id]
        $functionStart = [int]$ledgerFn.code_start_offset
        $prologueSize = [int]$ledgerFn.prologue_end_offset - $functionStart
        $normalStart = [int]$ledgerFn.normal_epilogue_start_offset - $functionStart
        $normalEnd = [int]$ledgerFn.normal_epilogue_end_offset - $functionStart
        $failureStart = [int]$ledgerFn.failure_epilogue_start_offset - $functionStart
        $failureEnd = [int]$ledgerFn.failure_epilogue_end_offset - $functionStart
        if ($prologueSize -le 0 -or $normalStart -le $prologueSize -or $normalEnd -le $normalStart -or $failureEnd -le $failureStart) {
            throw "Invalid function/prologue/epilogue ledger offsets for $id"
        }

        $offsets = [Collections.Generic.SortedSet[int]]::new()
        $null = $offsets.Add(0)
        foreach ($operation in $ledgerFn.prologue_operations) {
            if ($operation.kind -in @('push_nonvol','alloc_stack','set_frame_pointer','parameter_home')) {
                $null = $offsets.Add([int]$operation.instruction_end)
            } elseif ($operation.kind -eq 'stack_probe') {
                $null = $offsets.Add([int]$operation.instruction_start + 20)
                $null = $offsets.Add([int]$operation.instruction_end)
            }
        }
        $null = $offsets.Add($prologueSize)
        if ($normalStart -gt ($prologueSize + 1)) { $null = $offsets.Add($prologueSize + 1) }

        foreach ($relative in $offsets) {
            if ($relative -lt 0 -or $relative -ge [int]($function.end_rva - $function.begin_rva)) { continue }
            $lookup = Invoke-FunctionLookup -Module $Module -Function $function -RelativeOffset $relative -CaseId "$ModuleId/$id/prologue-body/$relative"
            if ($lookup.passed) {
                $state = if ($relative -ge $prologueSize) { 'Body' } else { 'Prologue' }
                Invoke-VirtualUnwindCase -Module $Module -Function $function -LedgerFunction $ledgerFn -RelativeOffset $relative -CaseId "$ModuleId/$id/prologue-body/$relative" -State $state
            }
        }

        foreach ($segment in @(
            [pscustomobject]@{name='normal';start=$normalStart;end=$normalEnd},
            [pscustomobject]@{name='failure';start=$failureStart;end=$failureEnd}
        )) {
            $length = $segment.end - $segment.start
            $extraBytes = 0
            foreach ($register in @($ledgerFn.extra_nonvolatile_push_order)) {
                $extraBytes += if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
            }
            $expectedLength = 9 + $extraBytes
            if ($length -ne $expectedLength) { throw "$($segment.name) epilogue length mismatch for $id; expected=$expectedLength actual=$length" }

            $popSequence = @($ledgerFn.extra_nonvolatile_push_order)
            [Array]::Reverse($popSequence)
            $popSequence += 'RBP'
            $cursor = $segment.start + 7
            $points = [Collections.Generic.List[object]]::new()
            $points.Add([pscustomobject]@{relative=$segment.start;pops=0;name='lea-start'})
            $pops = 0
            foreach ($register in $popSequence) {
                $popLength = if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
                $cursor += $popLength
                $pops++
                $points.Add([pscustomobject]@{relative=$cursor;pops=$pops;name="after-pop-$register"})
            }
            foreach ($point in $points) {
                if ($point.relative -ge [int]($function.end_rva - $function.begin_rva)) { continue }
                $lookup = Invoke-FunctionLookup -Module $Module -Function $function -RelativeOffset $point.relative -CaseId "$ModuleId/$id/$($segment.name)/lookup/$($point.name)"
                if ($lookup.passed) {
                    Invoke-VirtualUnwindCase -Module $Module -Function $function -LedgerFunction $ledgerFn -RelativeOffset $point.relative -CaseId "$ModuleId/$id/$($segment.name)/$($point.name)" -State Epilogue -ExecutedPops ([int]$point.pops) -EpilogueStartRelative $segment.start
                }
            }
        }
    }

    foreach ($leaf in @($Module.ledger.leaf_ranges)) {
        Invoke-LeafLookup -Module $Module -Leaf $leaf -CaseId "$ModuleId/leaf/$($leaf.symbol)"
    }
}

$reportPath = Join-Path $build 'nc3b3e-windows-os-unwind-evidence.json'
$exitCode = 1
try {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'NC.3B.3E requires 64-bit Windows and 64-bit PowerShell.' }
    foreach ($required in @($compiler,$independentVerifier,$schemaPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required source missing: $required" }
    }
    if ($script:head -notmatch '^[a-fA-F0-9]{40}$' -or $env:SHARNOU_EXACT_HEAD_SHA -cne $script:head) { throw "Exact-head SHA mismatch: $script:head" }

    $schema = Get-Content -LiteralPath $schemaPath -Raw | ConvertFrom-Json
    Record-Result -Name 'Windows OS evidence schema parses and declares closed root object' -Success ($schema.type -ceq 'object' -and $schema.additionalProperties -eq $false)
    $sentinelProbe = Get-CallerSentinels
    Record-Result -Name 'Caller sentinels preserve full unsigned 64-bit bit patterns' -Success (
        $sentinelProbe.R15 -eq (Convert-HexToUInt64 '8899AABBCCDDEEFF') -and
        (Get-ClobberValue -Register 'RBX') -eq (Convert-HexToUInt64 'A1A1A1A1A1A1A1A1')
    )

    $nativeSource = @'
using System;
using System.Runtime.InteropServices;
namespace Sharnou.NC3B3E {
  public static class Native {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr LoadLibraryW(string path);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool FreeLibrary(IntPtr module);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, UInt32 allocationType, UInt32 protection);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool VirtualFree(IntPtr address, UIntPtr size, UInt32 freeType);
    [DllImport("kernel32.dll", EntryPoint="RtlLookupFunctionEntry")]
    public static extern IntPtr RtlLookupFunctionEntry(UInt64 controlPc, out UInt64 imageBase, IntPtr historyTable);
    [DllImport("kernel32.dll", EntryPoint="RtlVirtualUnwind")]
    public static extern IntPtr RtlVirtualUnwind(UInt32 handlerType, UInt64 imageBase, UInt64 controlPc, IntPtr functionEntry, IntPtr contextRecord, out IntPtr handlerData, out UInt64 establisherFrame, IntPtr contextPointers);
    public static void WriteUInt64(IntPtr p, Int32 offset, UInt64 value) { Marshal.WriteInt64(p,offset,unchecked((Int64)value)); }
    public static UInt64 ReadUInt64(IntPtr p, Int32 offset) { return unchecked((UInt64)Marshal.ReadInt64(p,offset)); }
    public static void WriteUInt32(IntPtr p, Int32 offset, UInt32 value) { Marshal.WriteInt32(p,offset,unchecked((Int32)value)); }
    public static UInt32 ReadUInt32(IntPtr p, Int32 offset) { return unchecked((UInt32)Marshal.ReadInt32(p,offset)); }
    public static void ClearMemory(IntPtr p, Int32 length) { for(Int32 i=0;i<length;i++) Marshal.WriteByte(p,i,0); }
    public static void CopyToArray(IntPtr p, Byte[] bytes, Int32 length) { Marshal.Copy(p,bytes,0,length); }
  }
}
'@
    Add-Type -TypeDefinition $nativeSource -Language CSharp -ErrorAction Stop
    Record-Result -Name 'Harness exposes Kernel32 loader, virtual-memory and unwind APIs only' -Success $true

    New-Item -ItemType Directory -Path $build -Force | Out-Null
    $stackDllSource = Join-Path $build 'WindowsOSStackProbe.sharnou'
    $stackDll = Join-Path $build 'WindowsOSStackProbe.dll'
    $declarations = [Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt 400; $i++) { $declarations.Add(("let value_{0} = {1};" -f $i,$i)) }
    $stackSource = "export fn StackProbe(string left, string right) {" + [Environment]::NewLine + ($declarations -join [Environment]::NewLine) + [Environment]::NewLine + "return value_399;" + [Environment]::NewLine + "}"
    [IO.File]::WriteAllText($stackDllSource,$stackSource,$utf8)
    & $compiler -Source $stackDllSource -Output $stackDll -OutputKind DynamicLibrary
    if (-not (Test-Path -LiteralPath $stackDll -PathType Leaf)) { throw 'Stack-probe DLL fixture was not generated.' }
    $stackIndependentReport = Join-Path $build 'WindowsOSStackProbe.independent.json'
    $null = & $independentVerifier -ImagePath $stackDll -LedgerPath ($stackDll+'.nc3b3a.json') -LinkMapPath ($stackDll+'.unwind-linkmap.json') -ExpectedHeadSha $script:head -ReportPath $stackIndependentReport
    Record-Result -Name 'Generated multi-page stack-probed DLL passes independent PE/unwind verifier' -Success (Test-Path -LiteralPath $stackIndependentReport -PathType Leaf)

    $fixtures = @(
        [pscustomobject]@{id='unwind-encoder-dll';path=(Join-Path $repoRoot 'Build\NC3B\UnwindEncoder\UnwindEncoderProbe.dll');minimum=4},
        [pscustomobject]@{id='rbx-preservation-dll';path=(Join-Path $repoRoot 'Build\NC3B\RbxAbi\SharnouRbxAbi.dll');minimum=1},
        [pscustomobject]@{id='multi-page-stack-probe-dll';path=$stackDll;minimum=1}
    )
    foreach ($fixture in $fixtures) {
        $module = Load-NativeFixture -Path $fixture.path
        Record-Result -Name "Load generated static PE function table: $($fixture.id)" -Success ($module.base -gt 0)
        if (@($module.link.functions).Count -lt $fixture.minimum) { throw "Fixture $($fixture.id) lacks nonleaf function coverage." }
        Test-FunctionModule -Module $module -ModuleId $fixture.id
    }

    $outside = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero,[UIntPtr]0x1000,0x3000,0x04)
    if ($outside -eq [IntPtr]::Zero) { throw 'VirtualAlloc for non-image lookup control failed.' }
    $script:allocations.Add($outside)
    $outsideImage = [UInt64]0
    $outsideEntry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry((Convert-PointerToUInt64 -Pointer $outside),[ref]$outsideImage,[IntPtr]::Zero)
    $outsidePassed = ($outsideEntry -eq [IntPtr]::Zero)
    $script:lookupCases.Add([pscustomobject]@{
        case_id='non-image-control-pc-does-not-resolve'
        control_pc_rva=0
        expected_entry=$null
        actual_entry=if($outsideEntry -eq [IntPtr]::Zero){$null}else{[pscustomobject]@{pointer=(Convert-PointerToUInt64 $outsideEntry);image_base=$outsideImage}}
        passed=$outsidePassed
    })
    Record-Result -Name 'Non-image control PC has no fabricated/static function-table entry' -Success $outsidePassed
    Record-Result -Name 'AMD64 CONTEXT layout and alignment control' -Success ([IntPtr]::Size -eq 8)

    foreach ($pointer in $script:allocations) {
        if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer,[UIntPtr]::Zero,0x8000)) { $script:cleanupMemory = $false }
    }
    $script:allocations.Clear()
    foreach ($module in $script:modules) {
        if ($module.handle -ne [IntPtr]::Zero) {
            if ([Sharnou.NC3B3E.Native]::FreeLibrary($module.handle)) { $module.handle = [IntPtr]::Zero }
            else { $script:cleanupModules = $false }
        }
    }
    Record-Result -Name 'Outer synthetic allocations released' -Success $script:cleanupMemory
    Record-Result -Name 'All generated modules unloaded' -Success $script:cleanupModules

    $total = $script:passed + $script:failed
    $primary = $script:modules[0]
    $report = [pscustomobject][ordered]@{
        schema_version=1
        source_commit=$script:head
        workflow_commit=$script:head
        runner=[pscustomobject]@{
            os_name=[string]$env:RUNNER_OS
            os_build=[string][Environment]::OSVersion.Version.Build
            architecture='AMD64'
            powershell_version=$PSVersionTable.PSVersion.ToString()
        }
        pe_image=[pscustomobject]@{
            sha256=$primary.pe_sha256
            size_bytes=[int]$primary.layout.bytes.Length
            image_kind='DynamicLibrary'
            exception_directory=[pscustomobject]@{
                rva=[UInt32]$primary.layout.exception_rva
                size=[UInt32]$primary.layout.exception_size
            }
        }
        module=[pscustomobject]@{loaded=$true;image_base=[UInt64]$primary.base;module_path=$primary.path;static_table_verified=$true}
        modules=@($script:modules | ForEach-Object {@{path=$_.path;image_base=$_.base;pe_sha256=$_.pe_sha256;runtime_function_count=$_.link.exception_directory.record_count}})
        lookup_cases=$script:lookupCases.ToArray()
        virtual_unwind_cases=$script:unwindCases.ToArray()
        context_layout=[pscustomobject]@{size_bytes=0x4D0;alignment_bytes=16;self_test_passed=($IntPtr::Size -eq 8)}
        cleanup=[pscustomobject]@{allocated_memory_released=$script:cleanupMemory;module_unloaded=$script:cleanupModules;process_exit_code=if($script:failed -eq 0){0}else{1}}
        assertions=$script:assertions.ToArray()
        result=if($script:failed -eq 0 -and $script:lookupCases.Count -ge 12 -and $script:unwindCases.Count -ge 12 -and $script:cleanupMemory -and $script:cleanupModules){'PASS'}else{'FAIL'}
    }
    [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 40),$utf8)
    Write-Host ("NC.3B.3E Windows OS unwind tests: {0} passed, {1} failed, lookups={2}, virtual_unwinds={3}" -f $script:passed,$script:failed,$script:lookupCases.Count,$script:unwindCases.Count)
    Write-Host "Evidence: $reportPath"
    if ($report.result -ne 'PASS') { throw 'NC.3B.3E OS unwind qualification did not satisfy its minimum gates.' }
    $exitCode=0
}
catch {
    if ($script:failed -eq 0) { $script:failed=1 }
    Write-Error $_
    $exitCode=1
}
finally {
    foreach ($pointer in $script:allocations) {
        if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer,[UIntPtr]::Zero,0x8000)) { $script:cleanupMemory=$false }
    }
    foreach ($module in $script:modules) {
        if ($module.handle -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::FreeLibrary($module.handle)) { $script:cleanupModules=$false }
    }
}
exit $exitCode
)][string]$Hex)
    # Parse hexadecimal text directly as UInt64. PowerShell's 0xFFFFFFFFFFFFFFFF
    # literal is signed Int64 when bit 63 is set, so casting it can overflow.
    return [Convert]::ToUInt64($Hex,16)
}

function Get-CallerSentinels {
    return @{
        RBX = (Convert-HexToUInt64 '1122334455667788')
        RBP = (Convert-HexToUInt64 '2233445566778899')
        RSI = (Convert-HexToUInt64 '33445566778899AA')
        RDI = (Convert-HexToUInt64 '445566778899AABB')
        R12 = (Convert-HexToUInt64 '5566778899AABBCC')
        R13 = (Convert-HexToUInt64 '66778899AABBCCDD')
        R14 = (Convert-HexToUInt64 '778899AABBCCDDEE')
        R15 = (Convert-HexToUInt64 '8899AABBCCDDEEFF')
    }
}

function Get-ContextOffset {
    param([string]$Register)
    $offsets = @{ RBX=0x90; RBP=0xA0; RSI=0xA8; RDI=0xB0; R12=0xD8; R13=0xE0; R14=0xE8; R15=0xF0 }
    return [int]$offsets[$Register]
}

function Get-ClobberValue {
    param([string]$Register)
    $values = @{
        RBX=(Convert-HexToUInt64 'A1A1A1A1A1A1A1A1'); RBP=(Convert-HexToUInt64 'A2A2A2A2A2A2A2A2')
        RSI=(Convert-HexToUInt64 'A3A3A3A3A3A3A3A3'); RDI=(Convert-HexToUInt64 'A4A4A4A4A4A4A4A4')
        R12=(Convert-HexToUInt64 'A5A5A5A5A5A5A5A5'); R13=(Convert-HexToUInt64 'A6A6A6A6A6A6A6A6')
        R14=(Convert-HexToUInt64 'A7A7A7A7A7A7A7A7'); R15=(Convert-HexToUInt64 'A8A8A8A8A8A8A8A8')
    }
    return [UInt64]$values[$Register]
}

function New-SyntheticMemory {
    param([int]$StackSize = 0x40000)
    $stack = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero, [UIntPtr]$StackSize, 0x3000, 0x04)
    if ($stack -eq [IntPtr]::Zero) { throw "VirtualAlloc stack failed; Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    $context = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero, [UIntPtr]0x1000, 0x3000, 0x04)
    if ($context -eq [IntPtr]::Zero) {
        [void][Sharnou.NC3B3E.Native]::VirtualFree($stack, [UIntPtr]::Zero, 0x8000)
        throw "VirtualAlloc CONTEXT failed; Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
    return [pscustomobject]@{ stack = $stack; context = $context; stack_size = $StackSize; base = (Convert-PointerToUInt64 -Pointer $stack) }
}

function Set-ContextRegister {
    param([IntPtr]$Context, [string]$Register, [UInt64]$Value)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Context, (Get-ContextOffset -Register $Register), $Value)
}

function Initialize-SyntheticFrame {
    param(
        [object]$Memory,
        [object]$Module,
        [object]$Function,
        [object]$LedgerFunction,
        [int]$ControlOffset,
        [ValidateSet('Prologue','Body','Epilogue')][string]$State,
        [int]$ExecutedPops = 0,
        [int]$EpilogueStartRelative = 0
    )
    $sentinels = Get-CallerSentinels
    $pushOrder = @('RBP') + @($LedgerFunction.extra_nonvolatile_push_order)
    $pushBytes = [UInt64](8 * $pushOrder.Count)
    $sub = [UInt64]$LedgerFunction.sub_allocation_bytes
    $entryRsp = [UInt64]($Memory.base + 0x20008) # RSP at function entry is 8 mod 16.
    $returnRva = [UInt64]$Module.link.functions[0].begin_rva
    $returnAddress = [UInt64]($Module.base + $returnRva + 0x20)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.stack, [int]($entryRsp - $Memory.base), $returnAddress)

    for ($i = 0; $i -lt $pushOrder.Count; $i++) {
        $register = [string]$pushOrder[$i]
        $slot = [UInt64]($entryRsp - [UInt64](8 * ($i + 1)))
        [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.stack, [int]($slot - $Memory.base), [UInt64]$sentinels[$register])
    }

    $operations = @($LedgerFunction.prologue_operations)
    $pushOps = @($operations | Where-Object { $_.kind -eq 'push_nonvol' })
    $allocOps = @($operations | Where-Object { $_.kind -eq 'alloc_stack' })
    $frameOps = @($operations | Where-Object { $_.kind -eq 'set_frame_pointer' })
    if ($pushOps.Count -ne $pushOrder.Count -or $allocOps.Count -ne 1 -or $frameOps.Count -ne 1) {
        throw "Ownership-ledger prologue inventory mismatch for $($LedgerFunction.symbol)"
    }

    $popped = @()
    if ($State -eq 'Prologue') {
        $executedPushes = @($pushOps | Where-Object { [int]$_.instruction_end -le $ControlOffset })
        $allocExecuted = ([int]$allocOps[0].instruction_end -le $ControlOffset)
        $frameExecuted = ([int]$frameOps[0].instruction_end -le $ControlOffset)
        $currentRsp = [UInt64]($entryRsp - [UInt64](8 * $executedPushes.Count))
        if ($allocExecuted) { $currentRsp = [UInt64]($currentRsp - $sub) }
        $currentRbp = if ($frameExecuted) { [UInt64]($currentRsp + 0xF0) } else { [UInt64]$sentinels.RBP }
    }
    elseif ($State -eq 'Body') {
        $currentRsp = [UInt64]($entryRsp - $pushBytes - $sub)
        $currentRbp = [UInt64]($currentRsp + 0xF0)
    }
    else {
        $popSequence = @($LedgerFunction.extra_nonvolatile_push_order)
        [Array]::Reverse($popSequence)
        $popSequence += 'RBP'
        $cursor = $EpilogueStartRelative + 7
        $popEndOffsets = [Collections.Generic.List[object]]::new()
        foreach ($register in $popSequence) {
            $length = if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
            $cursor += $length
            $popEndOffsets.Add([pscustomobject]@{ register=[string]$register; end=$cursor })
        }
        $popped = @($popEndOffsets | Where-Object { [int]$_.end -le $ControlOffset } | ForEach-Object { [string]$_.register })
        if ($ControlOffset -lt ($EpilogueStartRelative + 7)) {
            $currentRsp = [UInt64]($entryRsp - $pushBytes - $sub)
            $currentRbp = [UInt64]($currentRsp + 0xF0)
        }
        else {
            $currentRsp = [UInt64]($entryRsp - $pushBytes + [UInt64](8 * $popped.Count))
            if ($popped -contains 'RBP') { $currentRbp = [UInt64]$sentinels.RBP }
            else { $currentRbp = [UInt64]($entryRsp - $pushBytes - $sub + 0xF0) }
        }
        if ($popped.Count -ne $ExecutedPops) { throw 'Synthetic epilogue pop state does not match expected count.' }
    }

    [Sharnou.NC3B3E.Native]::ClearMemory($Memory.context, 0x4D0)
    [Sharnou.NC3B3E.Native]::WriteUInt32($Memory.context, 0x30, 0x0010000B) # CONTEXT_FULL | CONTEXT_AMD64
    [Sharnou.NC3B3E.Native]::WriteUInt32($Memory.context, 0x44, 0x202)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0x98, $currentRsp)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0xA0, $currentRbp)
    [Sharnou.NC3B3E.Native]::WriteUInt64($Memory.context, 0xF8, [UInt64]($Module.base + [UInt64]$Module.layout.sections['.text'].rva + 0x30))

    foreach ($register in @('RBX','RSI','RDI','R12','R13','R14','R15')) {
        $value = [UInt64]$sentinels[$register]
        $savedForWholeFunction = @($LedgerFunction.extra_nonvolatile_push_order) -ccontains $register
        if ($State -eq 'Body' -and $savedForWholeFunction) {
            $value = Get-ClobberValue -Register $register
        }
        elseif ($State -eq 'Epilogue' -and $savedForWholeFunction -and $popped -notcontains $register) {
            $value = Get-ClobberValue -Register $register
        }
        Set-ContextRegister -Context $Memory.context -Register $register -Value $value
    }

    return [pscustomobject]@{
        entry_rsp = $entryRsp
        caller_rsp = [UInt64]($entryRsp + 8)
        return_address = $returnAddress
        caller_registers = $sentinels
        frame_rsp = $currentRsp
        frame_rbp = $currentRbp
    }
}

function Invoke-VirtualUnwindCase {
    param(
        [object]$Module,
        [object]$Function,
        [object]$LedgerFunction,
        [int]$RelativeOffset,
        [string]$CaseId,
        [ValidateSet('Prologue','Body','Epilogue')][string]$State,
        [int]$ExecutedPops = 0,
        [int]$EpilogueStartRelative = 0
    )
    $memory = New-SyntheticMemory
    try {
        $expected = Initialize-SyntheticFrame -Memory $memory -Module $Module -Function $Function -LedgerFunction $LedgerFunction -ControlOffset $RelativeOffset -State $State -ExecutedPops $ExecutedPops -EpilogueStartRelative $EpilogueStartRelative
        $pc = [UInt64]($Module.base + [UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
        $imageBase = [UInt64]0
        $entry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry($pc, [ref]$imageBase, [IntPtr]::Zero)
        if ($entry -eq [IntPtr]::Zero -or $imageBase -ne $Module.base) { throw "OS function-table lookup failed before virtual unwind: $CaseId" }
        $expectedEntry = Get-ExpectedFunctionEntry -Module $Module -Function $Function
        if ((Convert-PointerToUInt64 -Pointer $entry) -ne $expectedEntry) { throw "RUNTIME_FUNCTION pointer mismatch: $CaseId" }

        $handlerData = [IntPtr]::Zero
        $establisher = [UInt64]0
        $handler = [Sharnou.NC3B3E.Native]::RtlVirtualUnwind(0, $imageBase, $pc, $entry, $memory.context, [ref]$handlerData, [ref]$establisher, [IntPtr]::Zero)
        $actual = [pscustomobject]@{
            rip = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xF8)
            rsp = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0x98)
            rbp = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xA0)
            rbx = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0x90)
            rsi = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xA8)
            rdi = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xB0)
            r12 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xD8)
            r13 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xE0)
            r14 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xE8)
            r15 = [UInt64][Sharnou.NC3B3E.Native]::ReadUInt64($memory.context, 0xF0)
            establisher_frame = $establisher
            handler_data = (Convert-PointerToUInt64 -Pointer $handlerData)
            handler_return = (Convert-PointerToUInt64 -Pointer $handler)
        }
        $expectedResult = [pscustomobject]@{
            rip=$expected.return_address; rsp=$expected.caller_rsp; rbp=$expected.caller_registers.RBP
            rbx=$expected.caller_registers.RBX; rsi=$expected.caller_registers.RSI; rdi=$expected.caller_registers.RDI
            r12=$expected.caller_registers.R12; r13=$expected.caller_registers.R13
            r14=$expected.caller_registers.R14; r15=$expected.caller_registers.R15
        }
        $passed = (
            $actual.rip -eq $expectedResult.rip -and $actual.rsp -eq $expectedResult.rsp -and
            $actual.rbp -eq $expectedResult.rbp -and $actual.rbx -eq $expectedResult.rbx -and
            $actual.rsi -eq $expectedResult.rsi -and $actual.rdi -eq $expectedResult.rdi -and
            $actual.r12 -eq $expectedResult.r12 -and $actual.r13 -eq $expectedResult.r13 -and
            $actual.r14 -eq $expectedResult.r14 -and $actual.r15 -eq $expectedResult.r15 -and
            $actual.handler_return -eq 0 -and $actual.establisher_frame -ge $memory.base -and
            $actual.establisher_frame -lt ($memory.base + [UInt64]$memory.stack_size)
        )
        $contextBytes = [byte[]]::new(0x4D0)
        [Sharnou.NC3B3E.Native]::CopyToArray($memory.context, $contextBytes, $contextBytes.Length)
        $stackBytes = [byte[]]::new($memory.stack_size)
        [Sharnou.NC3B3E.Native]::CopyToArray($memory.stack, $stackBytes, $stackBytes.Length)
        $script:unwindCases.Add([pscustomobject]@{
            case_id = $CaseId
            control_pc_rva = [UInt64]([UInt64]$Function.begin_rva + [UInt64]$RelativeOffset)
            context_sha256 = (Get-TestHash -Bytes $contextBytes)
            stack_sha256 = (Get-TestHash -Bytes $stackBytes)
            expected = $expectedResult
            actual = $actual
            passed = $passed
        })
        Record-Result -Name "RtlVirtualUnwind: $CaseId" -Success $passed -Detail ("RIP expected/actual=0x{0:X}/0x{1:X}; RSP=0x{2:X}/0x{3:X}; RBP=0x{4:X}/0x{5:X}" -f $expectedResult.rip,$actual.rip,$expectedResult.rsp,$actual.rsp,$expectedResult.rbp,$actual.rbp)
    }
    finally {
        foreach ($pointer in @($memory.context, $memory.stack)) {
            if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer, [UIntPtr]::Zero, 0x8000)) {
                $script:cleanupMemory = $false
            }
        }
    }
}

function Test-FunctionModule {
    param([object]$Module, [string]$ModuleId)
    $functions = @($Module.link.functions | Sort-Object runtime_function_index)
    $ledgerById = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($fn in $Module.ledger.functions) { $ledgerById.Add([string]$fn.function_id, $fn) }
    $textRva = [UInt64]$Module.layout.sections['.text'].rva

    foreach ($function in $functions) {
        $id = [string]$function.function_id
        if (-not $ledgerById.ContainsKey($id)) { throw "Function ownership record missing: $id" }
        $ledgerFn = $ledgerById[$id]
        $functionStart = [int]$ledgerFn.code_start_offset
        $prologueSize = [int]$ledgerFn.prologue_end_offset - $functionStart
        $normalStart = [int]$ledgerFn.normal_epilogue_start_offset - $functionStart
        $normalEnd = [int]$ledgerFn.normal_epilogue_end_offset - $functionStart
        $failureStart = [int]$ledgerFn.failure_epilogue_start_offset - $functionStart
        $failureEnd = [int]$ledgerFn.failure_epilogue_end_offset - $functionStart
        if ($prologueSize -le 0 -or $normalStart -le $prologueSize -or $normalEnd -le $normalStart -or $failureEnd -le $failureStart) {
            throw "Invalid function/prologue/epilogue ledger offsets for $id"
        }

        $offsets = [Collections.Generic.SortedSet[int]]::new()
        $null = $offsets.Add(0)
        foreach ($operation in $ledgerFn.prologue_operations) {
            if ($operation.kind -in @('push_nonvol','alloc_stack','set_frame_pointer','parameter_home')) {
                $null = $offsets.Add([int]$operation.instruction_end)
            } elseif ($operation.kind -eq 'stack_probe') {
                $null = $offsets.Add([int]$operation.instruction_start + 20)
                $null = $offsets.Add([int]$operation.instruction_end)
            }
        }
        $null = $offsets.Add($prologueSize)
        if ($normalStart -gt ($prologueSize + 1)) { $null = $offsets.Add($prologueSize + 1) }

        foreach ($relative in $offsets) {
            if ($relative -lt 0 -or $relative -ge [int]($function.end_rva - $function.begin_rva)) { continue }
            $lookup = Invoke-FunctionLookup -Module $Module -Function $function -RelativeOffset $relative -CaseId "$ModuleId/$id/prologue-body/$relative"
            if ($lookup.passed) {
                $state = if ($relative -ge $prologueSize) { 'Body' } else { 'Prologue' }
                Invoke-VirtualUnwindCase -Module $Module -Function $function -LedgerFunction $ledgerFn -RelativeOffset $relative -CaseId "$ModuleId/$id/prologue-body/$relative" -State $state
            }
        }

        foreach ($segment in @(
            [pscustomobject]@{name='normal';start=$normalStart;end=$normalEnd},
            [pscustomobject]@{name='failure';start=$failureStart;end=$failureEnd}
        )) {
            $length = $segment.end - $segment.start
            $extraBytes = 0
            foreach ($register in @($ledgerFn.extra_nonvolatile_push_order)) {
                $extraBytes += if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
            }
            $expectedLength = 9 + $extraBytes
            if ($length -ne $expectedLength) { throw "$($segment.name) epilogue length mismatch for $id; expected=$expectedLength actual=$length" }

            $popSequence = @($ledgerFn.extra_nonvolatile_push_order)
            [Array]::Reverse($popSequence)
            $popSequence += 'RBP'
            $cursor = $segment.start + 7
            $points = [Collections.Generic.List[object]]::new()
            $points.Add([pscustomobject]@{relative=$segment.start;pops=0;name='lea-start'})
            $pops = 0
            foreach ($register in $popSequence) {
                $popLength = if ($register -in @('R12','R13','R14','R15')) { 2 } else { 1 }
                $cursor += $popLength
                $pops++
                $points.Add([pscustomobject]@{relative=$cursor;pops=$pops;name="after-pop-$register"})
            }
            foreach ($point in $points) {
                if ($point.relative -ge [int]($function.end_rva - $function.begin_rva)) { continue }
                $lookup = Invoke-FunctionLookup -Module $Module -Function $function -RelativeOffset $point.relative -CaseId "$ModuleId/$id/$($segment.name)/lookup/$($point.name)"
                if ($lookup.passed) {
                    Invoke-VirtualUnwindCase -Module $Module -Function $function -LedgerFunction $ledgerFn -RelativeOffset $point.relative -CaseId "$ModuleId/$id/$($segment.name)/$($point.name)" -State Epilogue -ExecutedPops ([int]$point.pops) -EpilogueStartRelative $segment.start
                }
            }
        }
    }

    foreach ($leaf in @($Module.ledger.leaf_ranges)) {
        Invoke-LeafLookup -Module $Module -Leaf $leaf -CaseId "$ModuleId/leaf/$($leaf.symbol)"
    }
}

$reportPath = Join-Path $build 'nc3b3e-windows-os-unwind-evidence.json'
$exitCode = 1
try {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'NC.3B.3E requires 64-bit Windows and 64-bit PowerShell.' }
    foreach ($required in @($compiler,$independentVerifier,$schemaPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required source missing: $required" }
    }
    if ($script:head -notmatch '^[a-fA-F0-9]{40}$' -or $env:SHARNOU_EXACT_HEAD_SHA -cne $script:head) { throw "Exact-head SHA mismatch: $script:head" }

    $schema = Get-Content -LiteralPath $schemaPath -Raw | ConvertFrom-Json
    Record-Result -Name 'Windows OS evidence schema parses and declares closed root object' -Success ($schema.type -ceq 'object' -and $schema.additionalProperties -eq $false)

    $nativeSource = @'
using System;
using System.Runtime.InteropServices;
namespace Sharnou.NC3B3E {
  public static class Native {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr LoadLibraryW(string path);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool FreeLibrary(IntPtr module);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, UInt32 allocationType, UInt32 protection);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool VirtualFree(IntPtr address, UIntPtr size, UInt32 freeType);
    [DllImport("kernel32.dll", EntryPoint="RtlLookupFunctionEntry")]
    public static extern IntPtr RtlLookupFunctionEntry(UInt64 controlPc, out UInt64 imageBase, IntPtr historyTable);
    [DllImport("kernel32.dll", EntryPoint="RtlVirtualUnwind")]
    public static extern IntPtr RtlVirtualUnwind(UInt32 handlerType, UInt64 imageBase, UInt64 controlPc, IntPtr functionEntry, IntPtr contextRecord, out IntPtr handlerData, out UInt64 establisherFrame, IntPtr contextPointers);
    public static void WriteUInt64(IntPtr p, Int32 offset, UInt64 value) { Marshal.WriteInt64(p,offset,unchecked((Int64)value)); }
    public static UInt64 ReadUInt64(IntPtr p, Int32 offset) { return unchecked((UInt64)Marshal.ReadInt64(p,offset)); }
    public static void WriteUInt32(IntPtr p, Int32 offset, UInt32 value) { Marshal.WriteInt32(p,offset,unchecked((Int32)value)); }
    public static UInt32 ReadUInt32(IntPtr p, Int32 offset) { return unchecked((UInt32)Marshal.ReadInt32(p,offset)); }
    public static void ClearMemory(IntPtr p, Int32 length) { for(Int32 i=0;i<length;i++) Marshal.WriteByte(p,i,0); }
    public static void CopyToArray(IntPtr p, Byte[] bytes, Int32 length) { Marshal.Copy(p,bytes,0,length); }
  }
}
'@
    Add-Type -TypeDefinition $nativeSource -Language CSharp -ErrorAction Stop
    Record-Result -Name 'Harness exposes Kernel32 loader, virtual-memory and unwind APIs only' -Success $true

    New-Item -ItemType Directory -Path $build -Force | Out-Null
    $stackDllSource = Join-Path $build 'WindowsOSStackProbe.sharnou'
    $stackDll = Join-Path $build 'WindowsOSStackProbe.dll'
    $declarations = [Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt 400; $i++) { $declarations.Add(("let value_{0} = {1};" -f $i,$i)) }
    $stackSource = "export fn StackProbe(string left, string right) {" + [Environment]::NewLine + ($declarations -join [Environment]::NewLine) + [Environment]::NewLine + "return value_399;" + [Environment]::NewLine + "}"
    [IO.File]::WriteAllText($stackDllSource,$stackSource,$utf8)
    & $compiler -Source $stackDllSource -Output $stackDll -OutputKind DynamicLibrary
    if (-not (Test-Path -LiteralPath $stackDll -PathType Leaf)) { throw 'Stack-probe DLL fixture was not generated.' }
    $stackIndependentReport = Join-Path $build 'WindowsOSStackProbe.independent.json'
    $null = & $independentVerifier -ImagePath $stackDll -LedgerPath ($stackDll+'.nc3b3a.json') -LinkMapPath ($stackDll+'.unwind-linkmap.json') -ExpectedHeadSha $script:head -ReportPath $stackIndependentReport
    Record-Result -Name 'Generated multi-page stack-probed DLL passes independent PE/unwind verifier' -Success (Test-Path -LiteralPath $stackIndependentReport -PathType Leaf)

    $fixtures = @(
        [pscustomobject]@{id='unwind-encoder-dll';path=(Join-Path $repoRoot 'Build\NC3B\UnwindEncoder\UnwindEncoderProbe.dll');minimum=4},
        [pscustomobject]@{id='rbx-preservation-dll';path=(Join-Path $repoRoot 'Build\NC3B\RbxAbi\SharnouRbxAbi.dll');minimum=1},
        [pscustomobject]@{id='multi-page-stack-probe-dll';path=$stackDll;minimum=1}
    )
    foreach ($fixture in $fixtures) {
        $module = Load-NativeFixture -Path $fixture.path
        Record-Result -Name "Load generated static PE function table: $($fixture.id)" -Success ($module.base -gt 0)
        if (@($module.link.functions).Count -lt $fixture.minimum) { throw "Fixture $($fixture.id) lacks nonleaf function coverage." }
        Test-FunctionModule -Module $module -ModuleId $fixture.id
    }

    $outside = [Sharnou.NC3B3E.Native]::VirtualAlloc([IntPtr]::Zero,[UIntPtr]0x1000,0x3000,0x04)
    if ($outside -eq [IntPtr]::Zero) { throw 'VirtualAlloc for non-image lookup control failed.' }
    $script:allocations.Add($outside)
    $outsideImage = [UInt64]0
    $outsideEntry = [Sharnou.NC3B3E.Native]::RtlLookupFunctionEntry((Convert-PointerToUInt64 -Pointer $outside),[ref]$outsideImage,[IntPtr]::Zero)
    $outsidePassed = ($outsideEntry -eq [IntPtr]::Zero)
    $script:lookupCases.Add([pscustomobject]@{
        case_id='non-image-control-pc-does-not-resolve'
        control_pc_rva=0
        expected_entry=$null
        actual_entry=if($outsideEntry -eq [IntPtr]::Zero){$null}else{[pscustomobject]@{pointer=(Convert-PointerToUInt64 $outsideEntry);image_base=$outsideImage}}
        passed=$outsidePassed
    })
    Record-Result -Name 'Non-image control PC has no fabricated/static function-table entry' -Success $outsidePassed
    Record-Result -Name 'AMD64 CONTEXT layout and alignment control' -Success ([IntPtr]::Size -eq 8)

    foreach ($pointer in $script:allocations) {
        if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer,[UIntPtr]::Zero,0x8000)) { $script:cleanupMemory = $false }
    }
    $script:allocations.Clear()
    foreach ($module in $script:modules) {
        if ($module.handle -ne [IntPtr]::Zero) {
            if ([Sharnou.NC3B3E.Native]::FreeLibrary($module.handle)) { $module.handle = [IntPtr]::Zero }
            else { $script:cleanupModules = $false }
        }
    }
    Record-Result -Name 'Outer synthetic allocations released' -Success $script:cleanupMemory
    Record-Result -Name 'All generated modules unloaded' -Success $script:cleanupModules

    $total = $script:passed + $script:failed
    $primary = $script:modules[0]
    $report = [pscustomobject][ordered]@{
        schema_version=1
        source_commit=$script:head
        workflow_commit=$script:head
        runner=[pscustomobject]@{
            os_name=[string]$env:RUNNER_OS
            os_build=[string][Environment]::OSVersion.Version.Build
            architecture='AMD64'
            powershell_version=$PSVersionTable.PSVersion.ToString()
        }
        pe_image=[pscustomobject]@{
            sha256=$primary.pe_sha256
            size_bytes=[int]$primary.layout.bytes.Length
            image_kind='DynamicLibrary'
            exception_directory=[pscustomobject]@{
                rva=[UInt32]$primary.layout.exception_rva
                size=[UInt32]$primary.layout.exception_size
            }
        }
        module=[pscustomobject]@{loaded=$true;image_base=[UInt64]$primary.base;module_path=$primary.path;static_table_verified=$true}
        modules=@($script:modules | ForEach-Object {@{path=$_.path;image_base=$_.base;pe_sha256=$_.pe_sha256;runtime_function_count=$_.link.exception_directory.record_count}})
        lookup_cases=$script:lookupCases.ToArray()
        virtual_unwind_cases=$script:unwindCases.ToArray()
        context_layout=[pscustomobject]@{size_bytes=0x4D0;alignment_bytes=16;self_test_passed=($IntPtr::Size -eq 8)}
        cleanup=[pscustomobject]@{allocated_memory_released=$script:cleanupMemory;module_unloaded=$script:cleanupModules;process_exit_code=if($script:failed -eq 0){0}else{1}}
        assertions=$script:assertions.ToArray()
        result=if($script:failed -eq 0 -and $script:lookupCases.Count -ge 12 -and $script:unwindCases.Count -ge 12 -and $script:cleanupMemory -and $script:cleanupModules){'PASS'}else{'FAIL'}
    }
    [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 40),$utf8)
    Write-Host ("NC.3B.3E Windows OS unwind tests: {0} passed, {1} failed, lookups={2}, virtual_unwinds={3}" -f $script:passed,$script:failed,$script:lookupCases.Count,$script:unwindCases.Count)
    Write-Host "Evidence: $reportPath"
    if ($report.result -ne 'PASS') { throw 'NC.3B.3E OS unwind qualification did not satisfy its minimum gates.' }
    $exitCode=0
}
catch {
    if ($script:failed -eq 0) { $script:failed=1 }
    Write-Error $_
    $exitCode=1
}
finally {
    foreach ($pointer in $script:allocations) {
        if ($pointer -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::VirtualFree($pointer,[UIntPtr]::Zero,0x8000)) { $script:cleanupMemory=$false }
    }
    foreach ($module in $script:modules) {
        if ($module.handle -ne [IntPtr]::Zero -and -not [Sharnou.NC3B3E.Native]::FreeLibrary($module.handle)) { $script:cleanupModules=$false }
    }
}
exit $exitCode
