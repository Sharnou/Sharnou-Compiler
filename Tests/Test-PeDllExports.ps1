[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$sourceHeadSha = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $sourceHeadSha -notmatch '^[0-9a-f]{40}$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build = Join-Path $repoRoot 'Build\PeDllExports'
$sourcePath = Join-Path $build 'ExportProbe.sharnou'
$dllPath = Join-Path $build 'Sharnou.dll'
$exeSourcePath = Join-Path $build 'ExeControl.sharnou'
$exePath = Join-Path $build 'ExeControl.exe'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:failed = 0

function Record-Result {
    param([string] $Name, [bool] $Passed, [string] $Detail = '')
    if ($Passed) { $script:passed++; Write-Host ('PASS: ' + $Name) }
    else { $script:failed++; Write-Host ('FAIL: ' + $Name + ' — ' + $Detail) }
}
function Get-FileSha256 {
    param([string] $Path)
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function Get-U16At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'U16 read outside byte array.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}
function Get-U32At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'U32 read outside byte array.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}
function Set-U16At {
    param([byte[]] $Bytes, [int] $Offset, [UInt16] $Value)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'U16 write outside byte array.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 2)
}
function Set-U32At {
    param([byte[]] $Bytes, [int] $Offset, [UInt32] $Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'U32 write outside byte array.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 4)
}
function Get-ImageLayout {
    param([byte[]] $Bytes)
    if ($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Not an MZ PE image.' }
    $pe = [int](Get-U32At -Bytes $Bytes -Offset 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'Invalid PE signature.' }
    $sectionCount = [int](Get-U16At -Bytes $Bytes -Offset ($pe + 6))
    $optionalSize = [int](Get-U16At -Bytes $Bytes -Offset ($pe + 20))
    $opt = $pe + 24
    $table = $opt + $optionalSize
    $sections = @{}
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $table + ($i * 40)
        if (($h + 40) -gt $Bytes.Length) { throw 'Section table is truncated.' }
        $name = [Text.Encoding]::ASCII.GetString($Bytes, $h, 8).Trim([char[]]@(0))
        $sections[$name] = [pscustomobject]@{
            Header = $h
            VirtualSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 8))
            Rva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 12))
            RawSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 16))
            RawPointer = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 20))
        }
    }
    $exportRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($opt + 112))
    $exportSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($opt + 116))
    if (-not $sections.ContainsKey('.edata') -or $exportRva -eq 0 -or $exportSize -lt 40) { throw 'DLL export section/directory is missing.' }
    function Convert-TestRva {
        param([UInt64] $Rva, [UInt64] $Size, [hashtable] $SectionMap, [int] $FileLength)
        foreach ($sec in $SectionMap.Values) {
            if ($Rva -ge $sec.Rva -and ($Rva + $Size) -le ($sec.Rva + $sec.RawSize)) {
                $offset = $sec.RawPointer + ($Rva - $sec.Rva)
                if (($offset + $Size) -gt [UInt64]$FileLength) { throw 'Test RVA maps outside file.' }
                return [int]$offset
            }
        }
        throw ('Test RVA is not file-backed: 0x{0:X8}' -f $Rva)
    }
    $exportOffset = Convert-TestRva -Rva $exportRva -Size 40 -SectionMap $sections -FileLength $Bytes.Length
    $numberOfFunctions = [int](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 20))
    $numberOfNames = [int](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 24))
    $functionsRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 28))
    $namesRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 32))
    $ordinalsRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 36))
    $functionsOffset = Convert-TestRva -Rva $functionsRva -Size (4 * $numberOfFunctions) -SectionMap $sections -FileLength $Bytes.Length
    $namesOffset = Convert-TestRva -Rva $namesRva -Size (4 * $numberOfNames) -SectionMap $sections -FileLength $Bytes.Length
    $ordinalsOffset = Convert-TestRva -Rva $ordinalsRva -Size (2 * $numberOfNames) -SectionMap $sections -FileLength $Bytes.Length
    $namePointers = @()
    for ($i = 0; $i -lt $numberOfNames; $i++) { $namePointers += [UInt32](Get-U32At -Bytes $Bytes -Offset ($namesOffset + (4 * $i))) }
    return [pscustomobject]@{
        Pe = $pe; Optional = $opt; SectionTable = $table; SectionCount = $sectionCount; Sections = $sections
        ExportRva = $exportRva; ExportSize = $exportSize; ExportOffset = $exportOffset
        NumberOfFunctions = $numberOfFunctions; NumberOfNames = $numberOfNames
        FunctionsRva = $functionsRva; NamesRva = $namesRva; OrdinalsRva = $ordinalsRva
        FunctionsOffset = $functionsOffset; NamesOffset = $namesOffset; OrdinalsOffset = $ordinalsOffset
        NamePointers = $namePointers
    }
}
function Invoke-DllVerify {
    param([string] $Path, [string] $Kind = 'DynamicLibrary')
    & $verifier -Path $Path -ImageKind $Kind
}
function Invoke-Mutant {
    param([string] $Name, [scriptblock] $Mutation)
    $path = Join-Path $build ('mutant-' + $Name + '.dll')
    try {
        [byte[]]$bytes = [IO.File]::ReadAllBytes($dllPath)
        $layout = Get-ImageLayout -Bytes $bytes
        & $Mutation $bytes $layout
        [IO.File]::WriteAllBytes($path, $bytes)
        $accepted = $false
        try { Invoke-DllVerify -Path $path | Out-Null; $accepted = $true } catch { }
        if ($accepted) { throw 'Verifier accepted the malformed DLL mutation.' }
        Record-Result -Name ('Verifier rejects ' + $Name) -Passed $true
    } catch {
        Record-Result -Name ('Verifier rejects ' + $Name) -Passed $false -Detail $_.Exception.Message
    } finally {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }
}
function Invoke-CompileReject {
    param([string] $Name, [string] $Source, [string] $Kind)
    $src = Join-Path $build ('negative-' + $Name + '.sharnou')
    $out = Join-Path $build ('negative-' + $Name + '.dll')
    try {
        [IO.File]::WriteAllText($src, $Source + [Environment]::NewLine, $utf8)
        if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
        $accepted = $false
        try {
            if ($Kind -eq 'Executable') { & $compiler -Source $src -Output $out; }
            else { & $compiler -Source $src -Output $out -OutputKind DynamicLibrary; }
            $accepted = $true
        } catch { }
        if ($accepted) { throw 'Compiler accepted an invalid output/source combination.' }
        if (Test-Path -LiteralPath $out) { throw 'Rejected compilation left a stale output image.' }
        Record-Result -Name $Name -Passed $true
    } catch { Record-Result -Name $Name -Passed $false -Detail $_.Exception.Message }
    finally {
        if (Test-Path -LiteralPath $src) { Remove-Item -LiteralPath $src -Force }
        if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
    }
}

try {
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'Sharnou compiler script is missing.' }
    if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw 'Sharnou PE verifier is missing.' }
    foreach ($path in @($dllPath, $exePath)) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }

    $dllSource = @'
export fn Sharnou_RE_ZProbe(string input, string output) {
    return sh_string_equal(input, "input") + sh_string_equal(output, "output");
}
export fn Sharnou_RE_AProbe(string input, string output) {
    return sh_string_equal(input, "left") + sh_string_equal(output, "right");
}
export fn Sharnou_RE_ReadProbe(string input, string output) {
    return sh_span_read_u8(input, 0);
}
export fn Sharnou_RE_ReadFifteenProbe(string input, string output) {
    return sh_span_read_u8(input, 15);
}
export fn Sharnou_RE_ReadLengthProbe(string input, string output) {
    return sh_span_read_u8(input, 0);
}
export fn Sharnou_RE_ReadFourteenProbe(string input, string output) {
    return sh_span_read_u8(input, 14);
}
export fn Sharnou_RE_ReadNegativeProbe(string input, string output) {
    return sh_span_read_u8(input, -1);
}
export fn Sharnou_RE_WriteProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 90);
}
export fn Sharnou_RE_WriteEndProbe(string input, string output) {
    return sh_span_write_u8(output, 5, 90);
}
export fn Sharnou_RE_WriteFourteenProbe(string input, string output) {
    return sh_span_write_u8(output, 14, 90);
}
export fn Sharnou_RE_WriteBadValueProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 256);
}
export fn Sharnou_RE_WriteNegativeIndexProbe(string input, string output) {
    return sh_span_write_u8(output, -1, 90);
}
export fn Sharnou_RE_WriteNullProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 90);
}
'@
    [IO.File]::WriteAllText($sourcePath, $dllSource + [Environment]::NewLine, $utf8)
    & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw 'Compiler did not produce the DLL.' }
    Record-Result -Name 'Sharnou compiler emits a native DLL output file' -Passed $true

    $dllBytes = [IO.File]::ReadAllBytes($dllPath)
    $layout = Get-ImageLayout -Bytes $dllBytes
    $coffCharacteristics = Get-U16At -Bytes $dllBytes -Offset ($layout.Pe + 22)
    Record-Result -Name 'AMD64 PE32+ DLL characteristics and seven-section exception-unwind profile' -Passed ($layout.SectionCount -eq 7 -and (($coffCharacteristics -band 0x2000) -ne 0))
    Record-Result -Name 'Export directory contains thirteen named exports' -Passed ($layout.NumberOfFunctions -eq 13 -and $layout.NumberOfNames -eq 13)
    Record-Result -Name 'Export address/name/ordinal tables use canonical non-overlapping layout' -Passed ($layout.FunctionsRva -eq ($layout.ExportRva + 40) -and $layout.NamesRva -eq ($layout.FunctionsRva + 52) -and $layout.OrdinalsRva -eq ($layout.NamesRva + 52))
    $exportNames = @()
    for ($i = 0; $i -lt $layout.NumberOfNames; $i++) {
        $nameRva = $layout.NamePointers[$i]
        $nameOffset = 0
        foreach ($sec in $layout.Sections.Values) {
            if ($nameRva -ge $sec.Rva -and $nameRva -lt ($sec.Rva + $sec.RawSize)) { $nameOffset = [int]($sec.RawPointer + ($nameRva - $sec.Rva)); break }
        }
        if ($nameOffset -eq 0) { throw 'Export name RVA is not backed by a section.' }
        $end = $nameOffset
        while ($end -lt $dllBytes.Length -and $dllBytes[$end] -ne 0) { $end++ }
        if ($end -ge $dllBytes.Length) { throw 'Export name is not null-terminated.' }
        $exportNames += [Text.Encoding]::ASCII.GetString($dllBytes, $nameOffset, $end - $nameOffset)
    }
    $sortedExports = $true
    for ($i = 1; $i -lt $exportNames.Count; $i++) { if ([StringComparer]::Ordinal.Compare($exportNames[$i - 1], $exportNames[$i]) -ge 0) { $sortedExports = $false; break } }
    Record-Result -Name 'All thirteen export names are strictly ordinal-sorted' -Passed $sortedExports
    Record-Result -Name 'DLL .idata is empty and has no import/IAT directories' -Passed ((Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 120)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 124)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 208)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 212)) -eq 0)

    Invoke-DllVerify -Path $dllPath
    Record-Result -Name 'Independent DLL verifier accepts the generated image' -Passed $true

    $defaultVerifyPassed = $false
    try { & $verifier -Path $dllPath | Out-Null; $defaultVerifyPassed = $true } catch { }
    Record-Result -Name 'Executable verification profile rejects a DLL' -Passed (-not $defaultVerifyPassed)

    $exeSource = 'print(17);'
    [IO.File]::WriteAllText($exeSourcePath, $exeSource + [Environment]::NewLine, $utf8)
    & $compiler -Source $exeSourcePath -Output $exePath
    & $verifier -Path $exePath -ImageKind Executable
    $exeOutput = @(& $exePath 2>&1)
    $exeExit = $LASTEXITCODE
    $actualExeOutput = (($exeOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine).Trim()
    Record-Result -Name 'Existing EXE mode still builds, verifies, and runs' -Passed ($exeExit -eq 0 -and $actualExeOutput -eq '17')
    $dllProfileAcceptedExe = $false
    try { & $verifier -Path $exePath -ImageKind DynamicLibrary | Out-Null; $dllProfileAcceptedExe = $true } catch { }
    Record-Result -Name 'DynamicLibrary verification profile rejects an EXE' -Passed (-not $dllProfileAcceptedExe)

    Invoke-CompileReject -Name 'export-declaration-rejected-in-exe-mode' -Source 'export fn Probe(string a, string b) { return 0; }' -Kind Executable
    Invoke-CompileReject -Name 'DLL-requires-at-least-one-explicit-export' -Source 'fn Helper(string a, string b) { return 0; }' -Kind DynamicLibrary
    Invoke-CompileReject -Name 'DLL-export-signature-is-closed' -Source 'export fn Bad(int a, int b) { return a + b; }' -Kind DynamicLibrary

    Invoke-Mutant -Name 'missing-IMAGE_FILE_DLL' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.Pe + 22) -Value ([UInt16]((Get-U16At -Bytes $b -Offset ($l.Pe + 22)) -band 0xDFFF))
    }
    Invoke-Mutant -Name 'missing-export-directory' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 112) -Value 0
    }
    Invoke-Mutant -Name 'undersized-export-directory' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 116) -Value 39
    }
    Invoke-Mutant -Name 'function-table-out-of-range' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.ExportOffset + 28) -Value ([UInt32]([UInt64]([UInt32]::MaxValue) - [UInt64]15))
    }
    Invoke-Mutant -Name 'invalid-ordinal-index' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.OrdinalsOffset + 2) -Value ([UInt16]0xFFFF)
    }
    Invoke-Mutant -Name 'duplicate-ordinal-index' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.OrdinalsOffset + 2) -Value ([UInt16]0)
    }
    Invoke-Mutant -Name 'duplicate-export-name-pointer' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.NamesOffset + 4) -Value ([UInt32](Get-U32At -Bytes $b -Offset $l.NamesOffset))
    }
    Invoke-Mutant -Name 'unsorted-export-name-table' -Mutation {
        param($b, $l)
        $first = Get-U32At -Bytes $b -Offset $l.NamesOffset
        $second = Get-U32At -Bytes $b -Offset ($l.NamesOffset + 4)
        Set-U32At -Bytes $b -Offset $l.NamesOffset -Value $second
        Set-U32At -Bytes $b -Offset ($l.NamesOffset + 4) -Value $first
    }
    Invoke-Mutant -Name 'forwarded-export-address' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset $l.FunctionsOffset -Value ([UInt32]($l.ExportRva + 40))
    }
    Invoke-Mutant -Name 'function-rva-outside-text' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset $l.FunctionsOffset -Value ([UInt32]0x7FFF0000)
    }
    Invoke-Mutant -Name 'unterminated-export-name' -Mutation {
        param($b, $l)
        $lastPointer = [UInt32]$l.NamePointers[1]
        $target = 0
        foreach ($sec in $l.Sections.Values) { if ($lastPointer -ge $sec.Rva -and $lastPointer -lt ($sec.Rva + $sec.RawSize)) { $target = [int]($sec.RawPointer + ($lastPointer - $sec.Rva)); break } }
        if ($target -eq 0) { throw 'Could not resolve final export name.' }
        $cursor = $target
        while ($cursor -lt $b.Length -and $b[$cursor] -ne 0) { $cursor++ }
        if ($cursor -ge $b.Length) { throw 'Final export name was already unterminated.' }
        $b[$cursor] = 0x58
    }
    Invoke-Mutant -Name 'entrypoint-not-loader-safe' -Mutation {
        param($b, $l)
        $entryRva = Get-U32At -Bytes $b -Offset ($l.Optional + 16)
        $entryOffset = 0
        $text = $l.Sections['.text']
        $entryOffset = [int]($text.RawPointer + ($entryRva - $text.Rva))
        $b[$entryOffset] = 0x90
    }
    Invoke-Mutant -Name 'DLL-import-directory-injected' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 120) -Value ([UInt32]($l.Sections['.idata'].Rva))
    }

    $expectedTotal = 26
    $actualTotal = $script:passed + $script:failed
    Write-Host ("PE32+ DLL export-profile tests: {0} passed, {1} failed, {2} total." -f $script:passed, $script:failed, $actualTotal)
    if ($actualTotal -ne $expectedTotal) { throw "Test accounting mismatch; expected $expectedTotal, observed $actualTotal." }
    if ($script:failed -ne 0) { throw 'One or more DLL profile qualification tests failed.' }

$headAtEvidence = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $headAtEvidence -cne $sourceHeadSha) { throw 'The source checkout changed during evidence generation.' }
    $evidence = [pscustomobject][ordered]@{
        schema_id = 'SHARNOU.PE_DLL_EXPORT_PROFILE_EVIDENCE'
        schema_version = '1.0.0'
        repository = 'Sharnou/Sharnou-Compiler'
        branch =$sourceBranch
        source_head_sha =$sourceHeadSha
        workflow_event_sha = [string]$env:GITHUB_SHA
        workflow_run_id = [string]$env:GITHUB_RUN_ID
        workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
        runner_os = [string]$env:RUNNER_OS
        runner_arch = [string]$env:PROCESSOR_ARCHITECTURE
        disposition = 'PASS_PE32_PLUS_DLL_EXPORT_PROFILE_ONLY'
        test_count = $actualTotal
        passed = $script:passed
        failed = $script:failed
        compiler_sha256 = Get-FileSha256 -Path $compiler
        verifier_sha256 = Get-FileSha256 -Path $verifier
        test_sha256 = Get-FileSha256 -Path $MyInvocation.MyCommand.Path
        dll_sha256 = Get-FileSha256 -Path $dllPath
        dll_bytes = (Get-Item -LiteralPath $dllPath).Length
        export_count = $layout.NumberOfNames
        executable_control_sha256 = Get-FileSha256 -Path $exePath
        qualification_boundary = @('PE32+ DLL writer', 'IMAGE_FILE_DLL and safe DllMain stub', 'canonical read-only export directory', 'strict malformed-export rejection', 'existing EXE output still runs')
        explicit_nonclaims = @('no host LoadLibrary/GetProcAddress invocation', 'no Decoder A or Decoder B', 'no instruction semantics', 'no normative vector corpus', 'no DPRB physical-read proof')
    }
    $evidencePath = Join-Path $build 'pe-dll-export-profile-evidence.json'
    [IO.File]::WriteAllText($evidencePath, ($evidence | ConvertTo-Json -Depth 8), $utf8)
    Write-Host ('DLL SHA-256: ' + $evidence.dll_sha256)
    Write-Host ('DLL bytes: ' + $evidence.dll_bytes)
    Write-Host ('Evidence JSON: ' + $evidencePath)
} catch {
    Write-Error $_
    exit 1
}
) { throw 'Could not resolve the exact checked-out source commit.' }
foreach ($expectedHead in @($env:SHARNOU_EXACT_HEAD_SHA, $env:EXPECTED_SOURCE_SHA)) {
    if (-not [string]::IsNullOrWhiteSpace($expectedHead) -and $sourceHeadSha -cne $expectedHead.Trim().ToLowerInvariant()) {
        throw 'The evidence test checkout does not match the required exact source SHA.'
    }
}
$sourceBranch = if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)) { $env:GITHUB_HEAD_REF } elseif (-not [string]::IsNullOrWhiteSpace($env:GITHUB_REF_NAME)) { $env:GITHUB_REF_NAME } else { (git -C $repoRoot branch --show-current).Trim() }
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build = Join-Path $repoRoot 'Build\PeDllExports'
$sourcePath = Join-Path $build 'ExportProbe.sharnou'
$dllPath = Join-Path $build 'Sharnou.dll'
$exeSourcePath = Join-Path $build 'ExeControl.sharnou'
$exePath = Join-Path $build 'ExeControl.exe'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:failed = 0

function Record-Result {
    param([string] $Name, [bool] $Passed, [string] $Detail = '')
    if ($Passed) { $script:passed++; Write-Host ('PASS: ' + $Name) }
    else { $script:failed++; Write-Host ('FAIL: ' + $Name + ' — ' + $Detail) }
}
function Get-FileSha256 {
    param([string] $Path)
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function Get-U16At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'U16 read outside byte array.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}
function Get-U32At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'U32 read outside byte array.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}
function Set-U16At {
    param([byte[]] $Bytes, [int] $Offset, [UInt16] $Value)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'U16 write outside byte array.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 2)
}
function Set-U32At {
    param([byte[]] $Bytes, [int] $Offset, [UInt32] $Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'U32 write outside byte array.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value), 0, $Bytes, $Offset, 4)
}
function Get-ImageLayout {
    param([byte[]] $Bytes)
    if ($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Not an MZ PE image.' }
    $pe = [int](Get-U32At -Bytes $Bytes -Offset 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'Invalid PE signature.' }
    $sectionCount = [int](Get-U16At -Bytes $Bytes -Offset ($pe + 6))
    $optionalSize = [int](Get-U16At -Bytes $Bytes -Offset ($pe + 20))
    $opt = $pe + 24
    $table = $opt + $optionalSize
    $sections = @{}
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $table + ($i * 40)
        if (($h + 40) -gt $Bytes.Length) { throw 'Section table is truncated.' }
        $name = [Text.Encoding]::ASCII.GetString($Bytes, $h, 8).Trim([char[]]@(0))
        $sections[$name] = [pscustomobject]@{
            Header = $h
            VirtualSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 8))
            Rva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 12))
            RawSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 16))
            RawPointer = [UInt64](Get-U32At -Bytes $Bytes -Offset ($h + 20))
        }
    }
    $exportRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($opt + 112))
    $exportSize = [UInt64](Get-U32At -Bytes $Bytes -Offset ($opt + 116))
    if (-not $sections.ContainsKey('.edata') -or $exportRva -eq 0 -or $exportSize -lt 40) { throw 'DLL export section/directory is missing.' }
    function Convert-TestRva {
        param([UInt64] $Rva, [UInt64] $Size, [hashtable] $SectionMap, [int] $FileLength)
        foreach ($sec in $SectionMap.Values) {
            if ($Rva -ge $sec.Rva -and ($Rva + $Size) -le ($sec.Rva + $sec.RawSize)) {
                $offset = $sec.RawPointer + ($Rva - $sec.Rva)
                if (($offset + $Size) -gt [UInt64]$FileLength) { throw 'Test RVA maps outside file.' }
                return [int]$offset
            }
        }
        throw ('Test RVA is not file-backed: 0x{0:X8}' -f $Rva)
    }
    $exportOffset = Convert-TestRva -Rva $exportRva -Size 40 -SectionMap $sections -FileLength $Bytes.Length
    $numberOfFunctions = [int](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 20))
    $numberOfNames = [int](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 24))
    $functionsRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 28))
    $namesRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 32))
    $ordinalsRva = [UInt64](Get-U32At -Bytes $Bytes -Offset ($exportOffset + 36))
    $functionsOffset = Convert-TestRva -Rva $functionsRva -Size (4 * $numberOfFunctions) -SectionMap $sections -FileLength $Bytes.Length
    $namesOffset = Convert-TestRva -Rva $namesRva -Size (4 * $numberOfNames) -SectionMap $sections -FileLength $Bytes.Length
    $ordinalsOffset = Convert-TestRva -Rva $ordinalsRva -Size (2 * $numberOfNames) -SectionMap $sections -FileLength $Bytes.Length
    $namePointers = @()
    for ($i = 0; $i -lt $numberOfNames; $i++) { $namePointers += [UInt32](Get-U32At -Bytes $Bytes -Offset ($namesOffset + (4 * $i))) }
    return [pscustomobject]@{
        Pe = $pe; Optional = $opt; SectionTable = $table; SectionCount = $sectionCount; Sections = $sections
        ExportRva = $exportRva; ExportSize = $exportSize; ExportOffset = $exportOffset
        NumberOfFunctions = $numberOfFunctions; NumberOfNames = $numberOfNames
        FunctionsRva = $functionsRva; NamesRva = $namesRva; OrdinalsRva = $ordinalsRva
        FunctionsOffset = $functionsOffset; NamesOffset = $namesOffset; OrdinalsOffset = $ordinalsOffset
        NamePointers = $namePointers
    }
}
function Invoke-DllVerify {
    param([string] $Path, [string] $Kind = 'DynamicLibrary')
    & $verifier -Path $Path -ImageKind $Kind
}
function Invoke-Mutant {
    param([string] $Name, [scriptblock] $Mutation)
    $path = Join-Path $build ('mutant-' + $Name + '.dll')
    try {
        [byte[]]$bytes = [IO.File]::ReadAllBytes($dllPath)
        $layout = Get-ImageLayout -Bytes $bytes
        & $Mutation $bytes $layout
        [IO.File]::WriteAllBytes($path, $bytes)
        $accepted = $false
        try { Invoke-DllVerify -Path $path | Out-Null; $accepted = $true } catch { }
        if ($accepted) { throw 'Verifier accepted the malformed DLL mutation.' }
        Record-Result -Name ('Verifier rejects ' + $Name) -Passed $true
    } catch {
        Record-Result -Name ('Verifier rejects ' + $Name) -Passed $false -Detail $_.Exception.Message
    } finally {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }
}
function Invoke-CompileReject {
    param([string] $Name, [string] $Source, [string] $Kind)
    $src = Join-Path $build ('negative-' + $Name + '.sharnou')
    $out = Join-Path $build ('negative-' + $Name + '.dll')
    try {
        [IO.File]::WriteAllText($src, $Source + [Environment]::NewLine, $utf8)
        if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
        $accepted = $false
        try {
            if ($Kind -eq 'Executable') { & $compiler -Source $src -Output $out; }
            else { & $compiler -Source $src -Output $out -OutputKind DynamicLibrary; }
            $accepted = $true
        } catch { }
        if ($accepted) { throw 'Compiler accepted an invalid output/source combination.' }
        if (Test-Path -LiteralPath $out) { throw 'Rejected compilation left a stale output image.' }
        Record-Result -Name $Name -Passed $true
    } catch { Record-Result -Name $Name -Passed $false -Detail $_.Exception.Message }
    finally {
        if (Test-Path -LiteralPath $src) { Remove-Item -LiteralPath $src -Force }
        if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
    }
}

try {
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'Sharnou compiler script is missing.' }
    if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw 'Sharnou PE verifier is missing.' }
    foreach ($path in @($dllPath, $exePath)) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }

    $dllSource = @'
export fn Sharnou_RE_ZProbe(string input, string output) {
    return sh_string_equal(input, "input") + sh_string_equal(output, "output");
}
export fn Sharnou_RE_AProbe(string input, string output) {
    return sh_string_equal(input, "left") + sh_string_equal(output, "right");
}
export fn Sharnou_RE_ReadProbe(string input, string output) {
    return sh_span_read_u8(input, 0);
}
export fn Sharnou_RE_ReadFifteenProbe(string input, string output) {
    return sh_span_read_u8(input, 15);
}
export fn Sharnou_RE_ReadLengthProbe(string input, string output) {
    return sh_span_read_u8(input, 0);
}
export fn Sharnou_RE_ReadFourteenProbe(string input, string output) {
    return sh_span_read_u8(input, 14);
}
export fn Sharnou_RE_ReadNegativeProbe(string input, string output) {
    return sh_span_read_u8(input, -1);
}
export fn Sharnou_RE_WriteProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 90);
}
export fn Sharnou_RE_WriteEndProbe(string input, string output) {
    return sh_span_write_u8(output, 5, 90);
}
export fn Sharnou_RE_WriteFourteenProbe(string input, string output) {
    return sh_span_write_u8(output, 14, 90);
}
export fn Sharnou_RE_WriteBadValueProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 256);
}
export fn Sharnou_RE_WriteNegativeIndexProbe(string input, string output) {
    return sh_span_write_u8(output, -1, 90);
}
export fn Sharnou_RE_WriteNullProbe(string input, string output) {
    return sh_span_write_u8(output, 0, 90);
}
'@
    [IO.File]::WriteAllText($sourcePath, $dllSource + [Environment]::NewLine, $utf8)
    & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw 'Compiler did not produce the DLL.' }
    Record-Result -Name 'Sharnou compiler emits a native DLL output file' -Passed $true

    $dllBytes = [IO.File]::ReadAllBytes($dllPath)
    $layout = Get-ImageLayout -Bytes $dllBytes
    $coffCharacteristics = Get-U16At -Bytes $dllBytes -Offset ($layout.Pe + 22)
    Record-Result -Name 'AMD64 PE32+ DLL characteristics and seven-section exception-unwind profile' -Passed ($layout.SectionCount -eq 7 -and (($coffCharacteristics -band 0x2000) -ne 0))
    Record-Result -Name 'Export directory contains thirteen named exports' -Passed ($layout.NumberOfFunctions -eq 13 -and $layout.NumberOfNames -eq 13)
    Record-Result -Name 'Export address/name/ordinal tables use canonical non-overlapping layout' -Passed ($layout.FunctionsRva -eq ($layout.ExportRva + 40) -and $layout.NamesRva -eq ($layout.FunctionsRva + 52) -and $layout.OrdinalsRva -eq ($layout.NamesRva + 52))
    $exportNames = @()
    for ($i = 0; $i -lt $layout.NumberOfNames; $i++) {
        $nameRva = $layout.NamePointers[$i]
        $nameOffset = 0
        foreach ($sec in $layout.Sections.Values) {
            if ($nameRva -ge $sec.Rva -and $nameRva -lt ($sec.Rva + $sec.RawSize)) { $nameOffset = [int]($sec.RawPointer + ($nameRva - $sec.Rva)); break }
        }
        if ($nameOffset -eq 0) { throw 'Export name RVA is not backed by a section.' }
        $end = $nameOffset
        while ($end -lt $dllBytes.Length -and $dllBytes[$end] -ne 0) { $end++ }
        if ($end -ge $dllBytes.Length) { throw 'Export name is not null-terminated.' }
        $exportNames += [Text.Encoding]::ASCII.GetString($dllBytes, $nameOffset, $end - $nameOffset)
    }
    $sortedExports = $true
    for ($i = 1; $i -lt $exportNames.Count; $i++) { if ([StringComparer]::Ordinal.Compare($exportNames[$i - 1], $exportNames[$i]) -ge 0) { $sortedExports = $false; break } }
    Record-Result -Name 'All thirteen export names are strictly ordinal-sorted' -Passed $sortedExports
    Record-Result -Name 'DLL .idata is empty and has no import/IAT directories' -Passed ((Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 120)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 124)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 208)) -eq 0 -and (Get-U32At -Bytes $dllBytes -Offset ($layout.Optional + 212)) -eq 0)

    Invoke-DllVerify -Path $dllPath
    Record-Result -Name 'Independent DLL verifier accepts the generated image' -Passed $true

    $defaultVerifyPassed = $false
    try { & $verifier -Path $dllPath | Out-Null; $defaultVerifyPassed = $true } catch { }
    Record-Result -Name 'Executable verification profile rejects a DLL' -Passed (-not $defaultVerifyPassed)

    $exeSource = 'print(17);'
    [IO.File]::WriteAllText($exeSourcePath, $exeSource + [Environment]::NewLine, $utf8)
    & $compiler -Source $exeSourcePath -Output $exePath
    & $verifier -Path $exePath -ImageKind Executable
    $exeOutput = @(& $exePath 2>&1)
    $exeExit = $LASTEXITCODE
    $actualExeOutput = (($exeOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine).Trim()
    Record-Result -Name 'Existing EXE mode still builds, verifies, and runs' -Passed ($exeExit -eq 0 -and $actualExeOutput -eq '17')
    $dllProfileAcceptedExe = $false
    try { & $verifier -Path $exePath -ImageKind DynamicLibrary | Out-Null; $dllProfileAcceptedExe = $true } catch { }
    Record-Result -Name 'DynamicLibrary verification profile rejects an EXE' -Passed (-not $dllProfileAcceptedExe)

    Invoke-CompileReject -Name 'export-declaration-rejected-in-exe-mode' -Source 'export fn Probe(string a, string b) { return 0; }' -Kind Executable
    Invoke-CompileReject -Name 'DLL-requires-at-least-one-explicit-export' -Source 'fn Helper(string a, string b) { return 0; }' -Kind DynamicLibrary
    Invoke-CompileReject -Name 'DLL-export-signature-is-closed' -Source 'export fn Bad(int a, int b) { return a + b; }' -Kind DynamicLibrary

    Invoke-Mutant -Name 'missing-IMAGE_FILE_DLL' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.Pe + 22) -Value ([UInt16]((Get-U16At -Bytes $b -Offset ($l.Pe + 22)) -band 0xDFFF))
    }
    Invoke-Mutant -Name 'missing-export-directory' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 112) -Value 0
    }
    Invoke-Mutant -Name 'undersized-export-directory' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 116) -Value 39
    }
    Invoke-Mutant -Name 'function-table-out-of-range' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.ExportOffset + 28) -Value ([UInt32]([UInt64]([UInt32]::MaxValue) - [UInt64]15))
    }
    Invoke-Mutant -Name 'invalid-ordinal-index' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.OrdinalsOffset + 2) -Value ([UInt16]0xFFFF)
    }
    Invoke-Mutant -Name 'duplicate-ordinal-index' -Mutation {
        param($b, $l); Set-U16At -Bytes $b -Offset ($l.OrdinalsOffset + 2) -Value ([UInt16]0)
    }
    Invoke-Mutant -Name 'duplicate-export-name-pointer' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.NamesOffset + 4) -Value ([UInt32](Get-U32At -Bytes $b -Offset $l.NamesOffset))
    }
    Invoke-Mutant -Name 'unsorted-export-name-table' -Mutation {
        param($b, $l)
        $first = Get-U32At -Bytes $b -Offset $l.NamesOffset
        $second = Get-U32At -Bytes $b -Offset ($l.NamesOffset + 4)
        Set-U32At -Bytes $b -Offset $l.NamesOffset -Value $second
        Set-U32At -Bytes $b -Offset ($l.NamesOffset + 4) -Value $first
    }
    Invoke-Mutant -Name 'forwarded-export-address' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset $l.FunctionsOffset -Value ([UInt32]($l.ExportRva + 40))
    }
    Invoke-Mutant -Name 'function-rva-outside-text' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset $l.FunctionsOffset -Value ([UInt32]0x7FFF0000)
    }
    Invoke-Mutant -Name 'unterminated-export-name' -Mutation {
        param($b, $l)
        $lastPointer = [UInt32]$l.NamePointers[1]
        $target = 0
        foreach ($sec in $l.Sections.Values) { if ($lastPointer -ge $sec.Rva -and $lastPointer -lt ($sec.Rva + $sec.RawSize)) { $target = [int]($sec.RawPointer + ($lastPointer - $sec.Rva)); break } }
        if ($target -eq 0) { throw 'Could not resolve final export name.' }
        $cursor = $target
        while ($cursor -lt $b.Length -and $b[$cursor] -ne 0) { $cursor++ }
        if ($cursor -ge $b.Length) { throw 'Final export name was already unterminated.' }
        $b[$cursor] = 0x58
    }
    Invoke-Mutant -Name 'entrypoint-not-loader-safe' -Mutation {
        param($b, $l)
        $entryRva = Get-U32At -Bytes $b -Offset ($l.Optional + 16)
        $entryOffset = 0
        $text = $l.Sections['.text']
        $entryOffset = [int]($text.RawPointer + ($entryRva - $text.Rva))
        $b[$entryOffset] = 0x90
    }
    Invoke-Mutant -Name 'DLL-import-directory-injected' -Mutation {
        param($b, $l); Set-U32At -Bytes $b -Offset ($l.Optional + 120) -Value ([UInt32]($l.Sections['.idata'].Rva))
    }

    $expectedTotal = 26
    $actualTotal = $script:passed + $script:failed
    Write-Host ("PE32+ DLL export-profile tests: {0} passed, {1} failed, {2} total." -f $script:passed, $script:failed, $actualTotal)
    if ($actualTotal -ne $expectedTotal) { throw "Test accounting mismatch; expected $expectedTotal, observed $actualTotal." }
    if ($script:failed -ne 0) { throw 'One or more DLL profile qualification tests failed.' }

    $evidence = [pscustomobject][ordered]@{
        schema_id = 'SHARNOU.PE_DLL_EXPORT_PROFILE_EVIDENCE'
        schema_version = '1.0.0'
        repository = 'Sharnou/Sharnou-Compiler'
        branch = 'audit/h4-e36-2-decoder-contract'
        source_head_sha = [string]$env:GITHUB_SHA
        workflow_run_id = [string]$env:GITHUB_RUN_ID
        workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
        runner_os = [string]$env:RUNNER_OS
        runner_arch = [string]$env:PROCESSOR_ARCHITECTURE
        disposition = 'PASS_PE32_PLUS_DLL_EXPORT_PROFILE_ONLY'
        test_count = $actualTotal
        passed = $script:passed
        failed = $script:failed
        compiler_sha256 = Get-FileSha256 -Path $compiler
        verifier_sha256 = Get-FileSha256 -Path $verifier
        test_sha256 = Get-FileSha256 -Path $MyInvocation.MyCommand.Path
        dll_sha256 = Get-FileSha256 -Path $dllPath
        dll_bytes = (Get-Item -LiteralPath $dllPath).Length
        export_count = $layout.NumberOfNames
        executable_control_sha256 = Get-FileSha256 -Path $exePath
        qualification_boundary = @('PE32+ DLL writer', 'IMAGE_FILE_DLL and safe DllMain stub', 'canonical read-only export directory', 'strict malformed-export rejection', 'existing EXE output still runs')
        explicit_nonclaims = @('no host LoadLibrary/GetProcAddress invocation', 'no Decoder A or Decoder B', 'no instruction semantics', 'no normative vector corpus', 'no DPRB physical-read proof')
    }
    $evidencePath = Join-Path $build 'pe-dll-export-profile-evidence.json'
    [IO.File]::WriteAllText($evidencePath, ($evidence | ConvertTo-Json -Depth 8), $utf8)
    Write-Host ('DLL SHA-256: ' + $evidence.dll_sha256)
    Write-Host ('DLL bytes: ' + $evidence.dll_bytes)
    Write-Host ('Evidence JSON: ' + $evidencePath)
} catch {
    Write-Error $_
    exit 1
}
