[CmdletBinding()]
param(
    [string] $OutputDirectory = (Join-Path $PSScriptRoot 'Fixtures')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Align-Up64 {
    param([long] $Value, [long] $Alignment)
    if ($Value -lt 0 -or $Alignment -le 0 -or ($Alignment -band ($Alignment - 1)) -ne 0) {
        throw "Invalid alignment request: value=$Value alignment=$Alignment"
    }
    return [long](($Value + $Alignment - 1) -band (-bnot ($Alignment - 1)))
}

function Get-ExpectedFrame {
    param([long] $RequiredLocalBytes, [int] $ExtraPushCount)
    return [long]((Align-Up64 -Value ($RequiredLocalBytes + (8 * $ExtraPushCount)) -Alignment 0x10) - (8 * $ExtraPushCount))
}

$fixtureRoot = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $fixtureRoot | Out-Null
$utf8 = [Text.UTF8Encoding]::new($false)

$matrix = @(
    [pscustomobject]@{ Name='StackProbe_0FF8'; Target=0x0FF8; Slots=241; Buffer=1; Temps=2; ScratchRaw=1; ScratchAligned=0x10; ExtraPushes=1; ExpectedStdout='1'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_1000'; Target=0x1000; Slots=248; Buffer=0; Temps=0; ScratchRaw=0; ScratchAligned=0; ExtraPushes=0; ExpectedStdout='73'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_1008'; Target=0x1008; Slots=242; Buffer=1; Temps=2; ScratchRaw=1; ScratchAligned=0x10; ExtraPushes=1; ExpectedStdout='1'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_3000'; Target=0x3000; Slots=760; Buffer=0; Temps=0; ScratchRaw=0; ScratchAligned=0; ExtraPushes=0; ExpectedStdout='73'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_4008'; Target=0x4008; Slots=1010; Buffer=1; Temps=2; ScratchRaw=1; ScratchAligned=0x10; ExtraPushes=1; ExpectedStdout='1'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_FFFF8'; Target=0xFFFF8; Slots=65521; Buffer=1; Temps=2; ScratchRaw=1; ScratchAligned=0x10; ExtraPushes=1; ExpectedStdout='1'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_100000'; Target=0x100000; Slots=65528; Buffer=0; Temps=0; ScratchRaw=0; ScratchAligned=0; ExtraPushes=0; ExpectedStdout='73'; Reject=$false },
    [pscustomobject]@{ Name='StackProbe_100010_REJECT'; Target=0x100010; Slots=65529; Buffer=0; Temps=0; ScratchRaw=0; ScratchAligned=0; ExtraPushes=0; ExpectedStdout=$null; Reject=$true }
)

$manifestRows = [System.Collections.Generic.List[object]]::new()
foreach ($case in $matrix) {
    [long]$localSlots = $case.Slots
    [long]$tempBytes = [long]16 * [long]$case.Temps
    [long]$scratchPosition = [long]0x80 + ([long]16 * $localSlots) + $tempBytes
    [long]$scratchEnd = $scratchPosition + [long]$case.ScratchAligned
    [long]$requiredLocalBytes = 0

    if ($case.Buffer -eq 1) {
        # One-byte U8 NativeBuffer: 16-byte leading guard + payload + 16-byte
        # trailing guard, rounded to the next 16-byte allocation boundary.
        [long]$bufferBase = Align-Up64 -Value ([Math]::Max([long]0x100, $scratchEnd)) -Alignment 0x10
        [long]$bufferPayload = $bufferBase + 0x10
        [long]$bufferTrailing = $bufferPayload + 1
        [long]$bufferStorageEnd = $bufferTrailing + 0x10
        [long]$bufferNext = Align-Up64 -Value $bufferStorageEnd -Alignment 0x10
        [long]$bufferStorageBytes = $bufferNext - $bufferBase
        if ($bufferStorageBytes -ne 0x30) {
            throw "$($case.Name): one-byte NativeBuffer storage is $bufferStorageBytes bytes, expected 0x30."
        }
        $requiredLocalBytes = $bufferNext
    } else {
        $bufferBase = $null
        $bufferPayload = $null
        $bufferTrailing = $null
        $bufferStorageEnd = $null
        $bufferNext = $null
        $bufferStorageBytes = 0
        $requiredLocalBytes = [Math]::Max([long]0xF8, $scratchEnd)
    }

    [long]$actualFrame = Get-ExpectedFrame -RequiredLocalBytes $requiredLocalBytes -ExtraPushCount ([int]$case.ExtraPushes)
    if ($actualFrame -ne [long]$case.Target) {
        throw ("{0}: fixture arithmetic produced frame 0x{1:X}; expected 0x{2:X} (slots={3}, temps={4}, required=0x{5:X})." -f $case.Name, $actualFrame, $case.Target, $case.Slots, $case.Temps, $requiredLocalBytes)
    }
    if (-not $case.Reject -and ($requiredLocalBytes -gt 0x100000 -or $actualFrame -gt 0x100000)) {
        throw "$($case.Name): positive fixture exceeds the 1 MiB compiler frame policy."
    }
    if ($case.Reject -and $requiredLocalBytes -le 0x100000) {
        throw "$($case.Name): negative fixture does not exceed the 1 MiB frame policy."
    }

    $source = [System.Text.StringBuilder]::new()
    [void]$source.AppendLine('fn probe_target() {')

    if ($case.Buffer -eq 1) {
        [void]$source.AppendLine('    let buffer = sh_native_buffer_u8_write_only(1);')
        $scalarCount = [int]$case.Slots - 2 # descriptor slot plus MemoryFill result slot
    } else {
        $scalarCount = [int]$case.Slots
    }
    if ($scalarCount -lt 1) {
        throw "$($case.Name): no scalar locals remain after descriptor/result slots."
    }

    for ($i = 0; $i -lt $scalarCount; $i++) {
        $initial = ($i % 251) + 1
        [void]$source.AppendLine(("    let v_{0} = {1};" -f $i, $initial))
    }

    $lastIndex = $scalarCount - 1
    # Constant-only assignment avoids introducing a hidden temporary slot.
    [void]$source.AppendLine(("    v_{0} = 73;" -f $lastIndex))

    if ($case.Buffer -eq 1) {
        # The compiler's standard intrinsic identity is sh_memory_fill.
        # Its constant length 1 produces a 1-byte raw / 0x10 aligned scratch
        # extent and preserves its two staged temporary slots and RDI save.
        [void]$source.AppendLine('    let fill_result = sh_memory_fill(1, 90);')
        [void]$source.AppendLine('    return fill_result;')
    } else {
        # Returning the last slot exercises the deepest local without adding
        # expression temporaries to the exact frame calculation.
        [void]$source.AppendLine(("    return v_{0};" -f $lastIndex))
    }

    [void]$source.AppendLine('}')
    [void]$source.AppendLine('let result = probe_target();')
    [void]$source.AppendLine('print(result);')

    $fileName = "$($case.Name).sharnou"
    $sourcePath = Join-Path $fixtureRoot $fileName
    [IO.File]::WriteAllText($sourcePath, $source.ToString(), $utf8)
    $sourceHash = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash.ToLowerInvariant()

    $manifestRows.Add([pscustomobject][ordered]@{
        name = [string]$case.Name
        source_file = $fileName
        source_sha256 = $sourceHash
        reject_before_pe_emission = [bool]$case.Reject
        expected_frame = ('0x{0:X}' -f $actualFrame)
        expected_required_local_bytes = ('0x{0:X}' -f $requiredLocalBytes)
        expected_slot_count = [int]$case.Slots
        expected_temp_slots = [int]$case.Temps
        expected_extra_push_count = [int]$case.ExtraPushes
        expected_saved_nonvolatile_registers = if ($case.ExtraPushes -eq 1) { @('RDI') } else { @() }
        expected_scratch_raw_bytes = [int]$case.ScratchRaw
        expected_scratch_aligned_bytes = [int]$case.ScratchAligned
        expected_nativebuffer_capacity_bytes = [int]$case.Buffer
        nativebuffer_base = if ($null -eq $bufferBase) { $null } else { ('0x{0:X}' -f $bufferBase) }
        nativebuffer_payload = if ($null -eq $bufferPayload) { $null } else { ('0x{0:X}' -f $bufferPayload) }
        nativebuffer_trailing_guard = if ($null -eq $bufferTrailing) { $null } else { ('0x{0:X}' -f $bufferTrailing) }
        nativebuffer_storage_bytes = [int]$bufferStorageBytes
        expected_stdout = $case.ExpectedStdout
        probe_loop_iterations = if ($actualFrame -ge 0x1000) { [int]([Math]::Ceiling($actualFrame / 4096.0) - 1) } else { 0 }
        expected_executed_stack_touches = if ($actualFrame -ge 0x1000) { [int][Math]::Ceiling($actualFrame / 4096.0) } else { 0 }
    })
}

$git = (Get-Command git -ErrorAction Stop).Source
$candidateSha = (& $git -C (Join-Path $PSScriptRoot '..\..') rev-parse HEAD).Trim()
if ($candidateSha -notmatch '^[0-9a-fA-F]{40}$') {
    throw "Unable to capture exact 40-character candidate commit SHA: '$candidateSha'."
}

$manifest = [pscustomobject][ordered]@{
    schema = 'sharnou.a4c4.r1.3.fixture-matrix.v1'
    candidate_commit = $candidateSha.ToLowerInvariant()
    generator_sha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    stack_reserve_bytes = '0x400000'
    stack_commit_bytes = '0x1000'
    frame_limit_bytes = '0x100000'
    fixture_count = $manifestRows.Count
    fixtures = @($manifestRows.ToArray())
}
$manifestPath = Join-Path $fixtureRoot 'R1.3-fixture-manifest.json'
[IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject $manifest -Depth 40), $utf8)

Write-Host ("R1.3 fixtures generated: {0}; candidate={1}" -f $manifestRows.Count, $candidateSha)
Write-Host ("R1.3 fixture manifest: {0}" -f $manifestPath)
