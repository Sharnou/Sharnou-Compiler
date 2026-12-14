[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$probeModule = Join-Path $root 'Stage0\A4BWin64CallBoundaryProbe.ps1'
$dllFixture = Join-Path $PSScriptRoot 'A4\A4BProbeExports.sharnou'
$exeFixture = Join-Path $PSScriptRoot 'A4\A4BProbeCalls.sharnou'
$build = Join-Path $root 'Build\A4B-EmittedCallRuntime'
$dll = Join-Path $build 'Sharnou.dll'
$exe = Join-Path $build 'A4BCallBoundaryRuntime.exe'
$evidencePath = Join-Path $build 'a4b-emitted-call-runtime-evidence.json'

function Assert-A4B {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw $Message }
}

function Read-U16 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'PE U16 read is outside file bounds.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}

function Read-U32 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'PE U32 read is outside file bounds.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}

function Read-U64 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'PE U64 read is outside file bounds.' }
    return [BitConverter]::ToUInt64($Bytes, $Offset)
}

function Get-PEImageInfo {
    param([Parameter(Mandatory = $true)][string] $ImagePath)

    $bytes = [IO.File]::ReadAllBytes($ImagePath)
    Assert-A4B ($bytes.Length -ge 0x400) "PE image is too small: $ImagePath"
    Assert-A4B ($bytes[0] -eq 0x4D -and $bytes[1] -eq 0x5A) "Missing MZ signature: $ImagePath"

    $peOffset = [int](Read-U32 $bytes 0x3C)
    Assert-A4B ($peOffset -ge 0 -and ($peOffset + 24) -le $bytes.Length) "Invalid PE header offset: $ImagePath"
    Assert-A4B ($bytes[$peOffset] -eq 0x50 -and $bytes[$peOffset + 1] -eq 0x45 -and $bytes[$peOffset + 2] -eq 0 -and $bytes[$peOffset + 3] -eq 0) "Invalid PE signature: $ImagePath"
    Assert-A4B ((Read-U16 $bytes ($peOffset + 4)) -eq 0x8664) "Image is not AMD64: $ImagePath"

    $sectionCount = [int](Read-U16 $bytes ($peOffset + 6))
    $optionalSize = [int](Read-U16 $bytes ($peOffset + 20))
    $optionalOffset = $peOffset + 24
    Assert-A4B ((Read-U16 $bytes $optionalOffset) -eq 0x020B) "Image is not PE32+: $ImagePath"
    Assert-A4B ($optionalSize -ge 240) "Optional header is truncated: $ImagePath"

    $sections = [System.Collections.Generic.List[object]]::new()
    $sectionTable = $optionalOffset + $optionalSize
    for ($index = 0; $index -lt $sectionCount; $index++) {
        $header = $sectionTable + (40 * $index)
        Assert-A4B (($header + 40) -le $bytes.Length) 'PE section header is outside the file.'
        $name = [Text.Encoding]::ASCII.GetString($bytes, $header, 8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name = $name
            VirtualSize = [UInt64](Read-U32 $bytes ($header + 8))
            Rva = [UInt64](Read-U32 $bytes ($header + 12))
            RawSize = [UInt64](Read-U32 $bytes ($header + 16))
            RawPointer = [UInt64](Read-U32 $bytes ($header + 20))
        })
    }

    return [pscustomobject]@{
        Path = $ImagePath
        Bytes = $bytes
        OptionalOffset = $optionalOffset
        Sections = $sections.ToArray()
        ImportRva = [UInt64](Read-U32 $bytes ($optionalOffset + 120))
        ImportSize = [UInt64](Read-U32 $bytes ($optionalOffset + 124))
        ExportRva = [UInt64](Read-U32 $bytes ($optionalOffset + 112))
        ExportSize = [UInt64](Read-U32 $bytes ($optionalOffset + 116))
    }
}

function Convert-RvaToFileOffset {
    param(
        [UInt64] $Rva,
        [UInt64] $Size,
        [object[]] $Sections,
        [int] $FileSize
    )
    foreach ($section in $Sections) {
        $start = [UInt64]$section.Rva
        $end = $start + [UInt64]$section.RawSize
        if ($Rva -ge $start -and ($Rva + $Size) -le $end) {
            $offset = [UInt64]$section.RawPointer + ($Rva - $start)
            Assert-A4B (($offset + $Size) -le [UInt64]$FileSize) 'RVA maps beyond end of file.'
            return [int]$offset
        }
    }
    throw ("Unmapped PE RVA 0x{0:X8}." -f $Rva)
}

function Read-AsciiZAtRva {
    param([UInt64] $Rva, [object[]] $Sections, [byte[]] $Bytes)
    $offset = Convert-RvaToFileOffset -Rva $Rva -Size 1 -Sections $Sections -FileSize $Bytes.Length
    $sectionEnd = $Bytes.Length
    foreach ($section in $Sections) {
        if ($Rva -ge [UInt64]$section.Rva -and $Rva -lt ([UInt64]$section.Rva + [UInt64]$section.RawSize)) {
            $sectionEnd = [int]([UInt64]$section.RawPointer + [UInt64]$section.RawSize)
            break
        }
    }
    $builder = [Text.StringBuilder]::new()
    for ($cursor = $offset; $cursor -lt $sectionEnd; $cursor++) {
        if ($Bytes[$cursor] -eq 0) { return $builder.ToString() }
        if ($Bytes[$cursor] -gt 127) { throw 'Non-ASCII PE import/export string encountered.' }
        $null = $builder.Append([char]$Bytes[$cursor])
    }
    throw 'Unterminated PE import/export string.'
}

function Get-PEImportIdentities {
    param([Parameter(Mandatory = $true)][object] $Image)

    $identities = [System.Collections.Generic.List[string]]::new()
    $modules = [System.Collections.Generic.List[string]]::new()
    if ($Image.ImportRva -eq 0 -and $Image.ImportSize -eq 0) {
        return [pscustomobject]@{ Modules = @(); Identities = @() }
    }
    Assert-A4B ($Image.ImportRva -gt 0 -and $Image.ImportSize -ge 20) 'Malformed PE import directory.'
    $directoryOffset = Convert-RvaToFileOffset -Rva $Image.ImportRva -Size $Image.ImportSize -Sections $Image.Sections -FileSize $Image.Bytes.Length
    $terminated = $false

    for ($descriptorIndex = 0; $descriptorIndex -lt 16; $descriptorIndex++) {
        $descriptor = $directoryOffset + (20 * $descriptorIndex)
        Assert-A4B (($descriptor + 20) -le ($directoryOffset + $Image.ImportSize)) 'Import descriptor exceeds the declared import directory.'
        $lookupRva = [UInt64](Read-U32 $Image.Bytes $descriptor)
        $nameRva = [UInt64](Read-U32 $Image.Bytes ($descriptor + 12))
        $iatRva = [UInt64](Read-U32 $Image.Bytes ($descriptor + 16))
        if ($lookupRva -eq 0 -and $nameRva -eq 0 -and $iatRva -eq 0) {
            $terminated = $true
            break
        }
        Assert-A4B ($lookupRva -gt 0 -and $nameRva -gt 0 -and $iatRva -gt 0) 'Incomplete import descriptor.'
        $module = Read-AsciiZAtRva -Rva $nameRva -Sections $Image.Sections -Bytes $Image.Bytes
        $modules.Add($module)
        $lookupTerminated = $false
        for ($thunkIndex = 0; $thunkIndex -lt 128; $thunkIndex++) {
            $thunkOffset = Convert-RvaToFileOffset -Rva ($lookupRva + [UInt64](8 * $thunkIndex)) -Size 8 -Sections $Image.Sections -FileSize $Image.Bytes.Length
            $thunk = [UInt64](Read-U64 $Image.Bytes $thunkOffset)
            if ($thunk -eq 0) {
                $lookupTerminated = $true
                break
            }
            Assert-A4B ($thunk -le [UInt32]::MaxValue) 'Ordinal or non-canonical import thunk encountered.'
            $hintNameRva = $thunk + 2
            $api = Read-AsciiZAtRva -Rva $hintNameRva -Sections $Image.Sections -Bytes $Image.Bytes
            $identities.Add($module + '!' + $api)
            $null = Convert-RvaToFileOffset -Rva ($iatRva + [UInt64](8 * $thunkIndex)) -Size 8 -Sections $Image.Sections -FileSize $Image.Bytes.Length
        }
        Assert-A4B $lookupTerminated "Import lookup table is not null-terminated for $module."
    }

    Assert-A4B $terminated 'Import descriptor table is not null-terminated.'
    return [pscustomobject]@{
        Modules = @($modules.ToArray() | Sort-Object -Unique)
        Identities = @($identities.ToArray() | Sort-Object -Unique)
    }
}

function Get-PEExportNames {
    param([Parameter(Mandatory = $true)][object] $Image)

    Assert-A4B ($Image.ExportRva -gt 0 -and $Image.ExportSize -ge 40) 'DLL export directory is missing.'
    $exportOffset = Convert-RvaToFileOffset -Rva $Image.ExportRva -Size 40 -Sections $Image.Sections -FileSize $Image.Bytes.Length
    $moduleNameRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 12))
    $numberOfFunctions = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 20))
    $numberOfNames = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 24))
    $functionsRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 28))
    $namesRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 32))
    $ordinalsRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 36))
    Assert-A4B ($numberOfFunctions -eq $numberOfNames -and $numberOfNames -eq 19) 'DLL must expose exactly one anchor, seventeen arity probes and one mixed pointer/handle probe.'
    $moduleName = Read-AsciiZAtRva -Rva $moduleNameRva -Sections $Image.Sections -Bytes $Image.Bytes
    Assert-A4B ($moduleName -ceq 'Sharnou.dll') 'DLL export identity is not Sharnou.dll.'

    $functionOffset = Convert-RvaToFileOffset -Rva $functionsRva -Size (4 * $numberOfFunctions) -Sections $Image.Sections -FileSize $Image.Bytes.Length
    $nameOffset = Convert-RvaToFileOffset -Rva $namesRva -Size (4 * $numberOfNames) -Sections $Image.Sections -FileSize $Image.Bytes.Length
    $ordinalOffset = Convert-RvaToFileOffset -Rva $ordinalsRva -Size (2 * $numberOfNames) -Sections $Image.Sections -FileSize $Image.Bytes.Length
    $text = $Image.Sections | Where-Object Name -eq '.text' | Select-Object -First 1
    $names = [System.Collections.Generic.List[string]]::new()
    $targets = [System.Collections.Generic.HashSet[UInt32]]::new()

    for ($index = 0; $index -lt [int]$numberOfNames; $index++) {
        $entryNameRva = [UInt64](Read-U32 $Image.Bytes ($nameOffset + (4 * $index)))
        $name = Read-AsciiZAtRva -Rva $entryNameRva -Sections $Image.Sections -Bytes $Image.Bytes
        $ordinal = [UInt64](Read-U16 $Image.Bytes ($ordinalOffset + (2 * $index)))
        Assert-A4B ($ordinal -lt $numberOfFunctions) "Export ordinal is outside the function table: $name."
        $functionRva = [UInt32](Read-U32 $Image.Bytes ($functionOffset + (4 * [int]$ordinal)))
        Assert-A4B ($functionRva -ge $text.Rva -and $functionRva -lt ($text.Rva + $text.VirtualSize)) "Export does not point into .text: $name."
        Assert-A4B $targets.Add($functionRva) "Multiple export names alias the same function: $name."
        $names.Add($name)
    }
    return [pscustomobject]@{ ModuleName = $moduleName; Names = @($names.ToArray()) }
}

foreach ($requiredPath in @($compiler, $verifier, $probeModule, $dllFixture, $exeFixture)) {
    Assert-A4B (Test-Path -LiteralPath $requiredPath -PathType Leaf) "Required A4-B runtime test input is missing: $requiredPath"
}
Assert-A4B ([Environment]::Is64BitOperatingSystem) 'A4-B native call execution requires a 64-bit Windows host.'

New-Item -ItemType Directory -Path $build -Force | Out-Null
foreach ($stale in @($dll, $exe, $evidencePath)) {
    if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force }
}

try {
    & $compiler -Source $dllFixture -Output $dll -OutputKind DynamicLibrary -EnableA4BCallBoundaryProbe
    if (-not $?) { throw 'Stage0 failed while emitting the A4-B Sharnou probe DLL.' }
} catch {
    throw "A4-B probe DLL emission failed: $($_.Exception.Message)"
}
Assert-A4B (Test-Path -LiteralPath $dll -PathType Leaf) 'Stage0 did not create the A4-B probe DLL.'
& $verifier -Path $dll -ImageKind DynamicLibrary
if (-not $?) { throw 'Independent repository PE verifier rejected the A4-B probe DLL.' }

try {
    & $compiler -Source $exeFixture -Output $exe -EnableA4BCallBoundaryProbe
    if (-not $?) { throw 'Stage0 failed while emitting the A4-B caller executable.' }
} catch {
    throw "A4-B caller executable emission failed: $($_.Exception.Message)"
}
Assert-A4B (Test-Path -LiteralPath $exe -PathType Leaf) 'Stage0 did not create the A4-B caller executable.'
& $verifier -Path $exe -AllowA4BProbeImports
if (-not $?) { throw 'Independent repository PE verifier rejected the A4-B caller executable.' }

$dllImage = Get-PEImageInfo -ImagePath $dll
$dllImports = Get-PEImportIdentities -Image $dllImage
Assert-A4B ($dllImports.Modules.Count -eq 0 -and $dllImports.Identities.Count -eq 0) 'Sharnou probe DLL unexpectedly imports an OS or third-party module.'
$dllExports = Get-PEExportNames -Image $dllImage
$expectedExports = @('SharnouA4BProbeAnchor') + @(0..16 | ForEach-Object { "SharnouProbeArity$_" }) + @('SharnouProbeMixed')
$expectedExports = @($expectedExports | Sort-Object -CaseSensitive)
$actualExports = @($dllExports.Names | Sort-Object -CaseSensitive)
Assert-A4B (($actualExports -join '|') -ceq ($expectedExports -join '|')) 'DLL export names do not exactly match the anchor, arities 0–16 and mixed HANDLE probe.'

$exeImage = Get-PEImageInfo -ImagePath $exe
$exeImports = Get-PEImportIdentities -Image $exeImage
Assert-A4B ($exeImports.Modules.Count -eq 5) 'Probe executable must import exactly four baseline Windows DLLs plus Sharnou.dll.'
$expectedProbeImports = @(0..16 | ForEach-Object { "Sharnou.dll!SharnouProbeArity$_" }) + @('Sharnou.dll!SharnouProbeMixed')
$actualProbeImports = @($exeImports.Identities | Where-Object { $_.StartsWith('Sharnou.dll!', [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -CaseSensitive)
$expectedProbeImports = @($expectedProbeImports | Sort-Object -CaseSensitive)
Assert-A4B (($actualProbeImports -join '|') -ceq ($expectedProbeImports -join '|')) 'Executable does not import exactly the 17 arity probes plus the mixed HANDLE probe.'
Assert-A4B ($exeImports.Modules -contains 'Sharnou.dll') 'Probe executable is missing its Sharnou.dll dependency.'

$runtimeLines = @()
$runtimeExitCode = -1
Push-Location $build
try {
    $runtimeLines = @(& $exe 2>&1)
    $runtimeExitCode = $LASTEXITCODE
} finally {
    Pop-Location
}
$runtimeValues = @($runtimeLines | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' })
Assert-A4B ($runtimeExitCode -eq 0) "A4-B caller executable returned exit code $runtimeExitCode."
Assert-A4B ($runtimeValues.Count -eq 22) "A4-B caller emitted $($runtimeValues.Count) values; expected 17 arity results, four nested-call results and one mixed-width result."

$runtimeResults = [System.Collections.Generic.List[object]]::new()
for ($arity = 0; $arity -le 16; $arity++) {
    $expected = [long]0
    for ($ordinal = 0; $ordinal -lt $arity; $ordinal++) {
        $argument = 100 + (17 * $ordinal)
        $expected += [long](($ordinal + 1) * $argument)
    }
    $actual = [long]0
    Assert-A4B ([long]::TryParse([string]$runtimeValues[$arity], [ref]$actual)) "Runtime result for arity $arity is not a decimal integer."
    Assert-A4B ($actual -eq $expected) "Arity $arity returned $actual; expected weighted result $expected. This detects register/stack-slot ordering errors, missing stack arguments, and probe alignment/shadow-space failures."
    $runtimeResults.Add([pscustomobject]@{
        arity = $arity
        expected = $expected
        actual = $actual
        passed = $true
    })
}

$nestedExpected = @(500, 137, 449, 228)
$nestedResults = [System.Collections.Generic.List[object]]::new()
for ($nestedIndex = 0; $nestedIndex -lt $nestedExpected.Count; $nestedIndex++) {
    $actualNested = [long]0
    $runtimeIndex = 17 + $nestedIndex
    Assert-A4B ([long]::TryParse([string]$runtimeValues[$runtimeIndex], [ref]$actualNested)) "Nested native-call result $nestedIndex is not a decimal integer."
    Assert-A4B ($actualNested -eq [long]$nestedExpected[$nestedIndex]) "Nested native-call expression $nestedIndex returned $actualNested; expected $($nestedExpected[$nestedIndex])."
    $nestedResults.Add([pscustomobject]@{
        case = $nestedIndex
        expected = [long]$nestedExpected[$nestedIndex]
        actual = $actualNested
        passed = $true
    })
}

# The mixed HANDLE probe is the final line in the caller fixture, after 17 arities and four nested-call results.
$mixedActual = [long]0
Assert-A4B ([long]::TryParse([string]$runtimeValues[21], [ref]$mixedActual)) 'Mixed HANDLE/DWORD result is not a decimal integer.'
if ($mixedActual -ne 1) {
    $mixedFailureNames = @('entry_rsp_alignment','shadow_slot_0','shadow_slot_1','shadow_slot_2','shadow_slot_3','register_handle_rcx','register_dword_rdx','register_dword_r8','register_dword_r9','stack_handle_rsp_28','stack_dword_rsp_30')
    $mixedCode = [UInt32]([long]$mixedActual -band 0xFFFFFFFFL)
    $failureIndex = [long]$mixedCode - 4294901761
    $failureName = if ($failureIndex -ge 0 -and $failureIndex -lt $mixedFailureNames.Count) { $mixedFailureNames[[int]$failureIndex] } else { 'unknown_probe_failure' }
    throw ("Mixed HANDLE/DWORD call returned {0} (0x{1:X8}); first failed probe check: {2}." -f $mixedActual,$mixedCode,$failureName)
}

$sourceHead = ''
try { $sourceHead = (git -C $root rev-parse HEAD).Trim() } catch { $sourceHead = '' }
if ($sourceHead -notmatch '^[a-fA-F0-9]{40}$') { $sourceHead = '0000000000000000000000000000000000000000' }
$evidence = [ordered]@{
    schema = 'sharnou-a4b-emitted-call-runtime-evidence/1'
    source_head_sha = $sourceHead.ToLowerInvariant()
    compiler_sha256 = (Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
    pe_verifier_sha256 = (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash.ToLowerInvariant()
    probe_definition_sha256 = (Get-FileHash -LiteralPath $probeModule -Algorithm SHA256).Hash.ToLowerInvariant()
    probe_dll_sha256 = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
    caller_executable_sha256 = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    host_os = [Environment]::OSVersion.VersionString
    process_architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
    image_machine = 'AMD64'
    calling_convention = 'Microsoft x64'
    dll_has_no_imports = $true
    dll_export_count = $dllExports.Names.Count
    caller_import_module_count = $exeImports.Modules.Count
    probe_import_count = $actualProbeImports.Count
    probe_arities_executed = 17
    runtime_exit_code = $runtimeExitCode
    runtime_values = $runtimeResults.ToArray()
    nested_native_call_test_count = $nestedResults.Count
    nested_native_call_results = $nestedResults.ToArray()
    mixed_pointer_handle_abi_test_count = 1
    mixed_pointer_handle_result = [ordered]@{
        expected = 1
        actual = $mixedActual
        passed = ($mixedActual -eq 1)
        handle_argument_positions = @('RCX','entry RSP+0x28')
        dword_argument_positions = @('RDX','R8','R9','entry RSP+0x30')
        handle_value = '0xFFFFFFFFFFFFFFFF'
    }
    stack_alignment_checked_at_callee_entry = $true
    all_32_shadow_space_bytes_written_and_read = $true
    probe_leaf_uses_only_volatile_registers = $true
    stack_arguments_read_by_probe_from_entry_rsp_plus_0x28_through_0x80 = $true
    caller_continued_after_each_call = $true
    caller_rsp_restoration_checked_after_each_call = $true
    caller_local_canary_checked_after_each_call = $true
    nonvolatile_gpr_sentinels_checked = @('RBX','RBP','RSI','RDI','R12','R13','R14','R15')
    independently_parsed_pe_imports_and_exports = $true
    repository_pe_verifier_passed = $true
}
[IO.File]::WriteAllText($evidencePath, ($evidence | ConvertTo-Json -Depth 12), [Text.UTF8Encoding]::new($false))

Write-Host 'PASS: Sharnou compiler emitted the 0-16 argument probe DLL and caller executable.' -ForegroundColor Green
Write-Host 'PASS: exact export/import allowlists independently parsed from both PE images.' -ForegroundColor Green
Write-Host 'PASS: 17 native arities executed with weighted register/stack argument results.' -ForegroundColor Green
Write-Host 'PASS: four nested native-call expression chains executed with expected results.' -ForegroundColor Green
Write-Host 'PASS: mixed 64-bit HANDLE values preserved in RCX and stack slot 5 alongside DWORD arguments in all register and stack positions.' -ForegroundColor Green
Write-Host 'PASS: probe checked entry RSP alignment and all 32 bytes of Win64 shadow space.' -ForegroundColor Green
Write-Host 'PASS: compiler test profile checked caller RSP restoration, caller-local canary integrity, and RBX/RBP/RSI/RDI/R12-R15 preservation after every call.' -ForegroundColor Green
Write-Host "A4-B emitted-call runtime: 17 arities + 4 nested expressions + mixed HANDLE/DWORD probe passed, 0 failed. Evidence: $evidencePath" -ForegroundColor Green
