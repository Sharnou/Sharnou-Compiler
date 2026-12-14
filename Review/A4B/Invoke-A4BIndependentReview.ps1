[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $CandidateRoot,
    [Parameter(Mandatory = $true)][string] $ArtifactRoot,
    [Parameter(Mandatory = $true)][string] $Workspace,
    [Parameter(Mandatory = $true)][string] $EvidencePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$CandidateSha = '49f0ec1d2ba198829456f6009507d217bfcbcc44'
$ArtifactId = 16792716766
$ExpectedZipSha256 = '2d26541afab7c9f92c8d49aae6f8b77e729ebdec6ca53f39ed410e4c15d0f70e'
$ExpectedZipBytes = 20010
$ExpectedExeSha256 = 'dcd7182efede8da91701a52a7096c0bc364441a7d774a30b74cd9f272835e1a3'
$ExpectedDllSha256 = '8da302ca75017ef3393129305f1d6c0d28276767575a36c9d8d233be850dcb7a'
$ExpectedEvidenceSha256 = '23cd840000fc2b8300de8943baa5b049dcd6f1e64b98ab972933299c787e9518'

function Assert-Review {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw "INDEPENDENT REVIEW FAILED: $Message" }
}

function Get-Sha256 {
    param([Parameter(Mandatory = $true)][string] $Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Read-U16 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'U16 read exceeds file bounds.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}

function Read-U32 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'U32 read exceeds file bounds.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}

function Read-U64 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'U64 read exceeds file bounds.' }
    return [BitConverter]::ToUInt64($Bytes, $Offset)
}

function Get-PeImage {
    param([Parameter(Mandatory = $true)][string] $Path)

    $bytes = [IO.File]::ReadAllBytes($Path)
    Assert-Review ($bytes.Length -ge 0x400) "PE image is too short: $Path"
    Assert-Review ($bytes[0] -eq 0x4D -and $bytes[1] -eq 0x5A) "MZ signature missing: $Path"

    $peOffset = [int](Read-U32 $bytes 0x3C)
    Assert-Review ($peOffset -ge 0 -and ($peOffset + 24) -le $bytes.Length) "PE header offset invalid: $Path"
    Assert-Review ($bytes[$peOffset] -eq 0x50 -and $bytes[$peOffset + 1] -eq 0x45 -and $bytes[$peOffset + 2] -eq 0 -and $bytes[$peOffset + 3] -eq 0) "PE signature invalid: $Path"
    Assert-Review ((Read-U16 $bytes ($peOffset + 4)) -eq 0x8664) "Machine is not AMD64: $Path"

    $sectionCount = [int](Read-U16 $bytes ($peOffset + 6))
    $optionalSize = [int](Read-U16 $bytes ($peOffset + 20))
    $optionalOffset = $peOffset + 24
    Assert-Review ($optionalSize -ge 240 -and ($optionalOffset + $optionalSize) -le $bytes.Length) "PE32+ optional header is truncated: $Path"
    Assert-Review ((Read-U16 $bytes $optionalOffset) -eq 0x020B) "Optional header is not PE32+: $Path"
    Assert-Review ((Read-U32 $bytes ($optionalOffset + 108)) -ge 16) "PE32+ data-directory count is incomplete: $Path"

    $sectionTable = $optionalOffset + $optionalSize
    Assert-Review (($sectionTable + (40 * $sectionCount)) -le $bytes.Length) "Section table exceeds file size: $Path"
    $sections = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $offset = $sectionTable + (40 * $i)
        $name = [Text.Encoding]::ASCII.GetString($bytes, $offset, 8).Trim([char[]]@(0))
        $virtualSize = [UInt64](Read-U32 $bytes ($offset + 8))
        $virtualAddress = [UInt64](Read-U32 $bytes ($offset + 12))
        $rawSize = [UInt64](Read-U32 $bytes ($offset + 16))
        $rawPointer = [UInt64](Read-U32 $bytes ($offset + 20))
        Assert-Review (($rawPointer + $rawSize) -le [UInt64]$bytes.Length) "Section raw range exceeds file size: $name"
        $sections.Add([pscustomobject]@{
            Name = $name
            VirtualSize = $virtualSize
            VirtualAddress = $virtualAddress
            RawSize = $rawSize
            RawPointer = $rawPointer
            Characteristics = [UInt32](Read-U32 $bytes ($offset + 36))
        })
    }

    return [pscustomobject]@{
        Path = $Path
        Bytes = $bytes
        Machine = [UInt16](Read-U16 $bytes ($peOffset + 4))
        Sections = $sections.ToArray()
        ExportRva = [UInt64](Read-U32 $bytes ($optionalOffset + 112))
        ExportSize = [UInt64](Read-U32 $bytes ($optionalOffset + 116))
        ImportRva = [UInt64](Read-U32 $bytes ($optionalOffset + 120))
        ImportSize = [UInt64](Read-U32 $bytes ($optionalOffset + 124))
    }
}

function Map-PeRva {
    param(
        [Parameter(Mandatory = $true)][object] $Image,
        [Parameter(Mandatory = $true)][UInt64] $Rva,
        [Parameter(Mandatory = $true)][UInt64] $Length
    )

    if ($Length -eq 0) { throw 'Zero-length RVA mapping is not permitted.' }
    foreach ($section in $Image.Sections) {
        $start = [UInt64]$section.VirtualAddress
        $rawEnd = $start + [UInt64]$section.RawSize
        $requestedEnd = $Rva + $Length
        if ($Rva -ge $start -and $requestedEnd -le $rawEnd) {
            $fileOffset = [UInt64]$section.RawPointer + ($Rva - $start)
            Assert-Review (($fileOffset + $Length) -le [UInt64]$Image.Bytes.Length) 'RVA maps beyond physical file bytes.'
            return [int]$fileOffset
        }
    }
    throw ("RVA 0x{0:X8} is not backed by raw section data." -f $Rva)
}

function Read-PeAsciiZ {
    param([Parameter(Mandatory = $true)][object] $Image, [Parameter(Mandatory = $true)][UInt64] $Rva)

    $builder = [Text.StringBuilder]::new()
    for ($i = 0; $i -lt 512; $i++) {
        $offset = Map-PeRva -Image $Image -Rva ($Rva + [UInt64]$i) -Length 1
        $value = [int]$Image.Bytes[$offset]
        if ($value -eq 0) {
            Assert-Review ($builder.Length -gt 0) 'Empty PE ASCII name encountered.'
            return $builder.ToString()
        }
        Assert-Review ($value -le 0x7F) 'PE name contains non-ASCII data.'
        $null = $builder.Append([char]$value)
    }
    throw 'PE ASCII string did not terminate within 512 bytes.'
}

function Get-PeImports {
    param([Parameter(Mandatory = $true)][object] $Image)

    if ($Image.ImportRva -eq 0 -and $Image.ImportSize -eq 0) {
        return [pscustomobject]@{ Modules = @(); Identities = @() }
    }
    Assert-Review ($Image.ImportRva -gt 0 -and $Image.ImportSize -ge 40) 'Import directory is missing or too short.'
    $directoryOffset = Map-PeRva -Image $Image -Rva $Image.ImportRva -Length $Image.ImportSize
    $directoryEnd = $directoryOffset + [int]$Image.ImportSize
    $modules = [System.Collections.Generic.List[string]]::new()
    $identities = [System.Collections.Generic.List[string]]::new()
    $descriptorTerminated = $false

    for ($descriptorIndex = 0; $descriptorIndex -lt 64; $descriptorIndex++) {
        $descriptorOffset = $directoryOffset + (20 * $descriptorIndex)
        Assert-Review (($descriptorOffset + 20) -le $directoryEnd) 'Import descriptor table has no terminator in its declared range.'
        $lookupRva = [UInt64](Read-U32 $Image.Bytes $descriptorOffset)
        $nameRva = [UInt64](Read-U32 $Image.Bytes ($descriptorOffset + 12))
        $iatRva = [UInt64](Read-U32 $Image.Bytes ($descriptorOffset + 16))

        if ($lookupRva -eq 0 -and $nameRva -eq 0 -and $iatRva -eq 0) {
            $descriptorTerminated = $true
            break
        }
        Assert-Review ($lookupRva -gt 0 -and $nameRva -gt 0 -and $iatRva -gt 0) 'Import descriptor has a missing lookup, name or IAT RVA.'
        $moduleName = Read-PeAsciiZ -Image $Image -Rva $nameRva
        $modules.Add($moduleName)
        $lookupTerminated = $false

        for ($thunkIndex = 0; $thunkIndex -lt 256; $thunkIndex++) {
            $lookupOffset = Map-PeRva -Image $Image -Rva ($lookupRva + [UInt64](8 * $thunkIndex)) -Length 8
            $thunk = [UInt64](Read-U64 $Image.Bytes $lookupOffset)
            if ($thunk -eq 0) {
                $lookupTerminated = $true
                break
            }
            Assert-Review (($thunk -band 0x8000000000000000) -eq 0) "Ordinal import found in $moduleName."
            Assert-Review ($thunk -le [UInt32]::MaxValue) "Non-canonical import-name RVA found in $moduleName."
            $apiName = Read-PeAsciiZ -Image $Image -Rva ($thunk + 2)
            $iatOffset = Map-PeRva -Image $Image -Rva ($iatRva + [UInt64](8 * $thunkIndex)) -Length 8
            $iatInitialValue = [UInt64](Read-U64 $Image.Bytes $iatOffset)
            Assert-Review ($iatInitialValue -eq $thunk) "Initial IAT entry does not match its import lookup entry: $moduleName!$apiName."
            $identities.Add($moduleName + '!' + $apiName)
        }
        Assert-Review $lookupTerminated "Import lookup table did not terminate: $moduleName."
    }
    Assert-Review $descriptorTerminated 'Import descriptor table did not terminate.'
    $unique = @($identities.ToArray() | Sort-Object -Unique)
    Assert-Review ($unique.Count -eq $identities.Count) 'Duplicate import identities found in the PE image.'

    return [pscustomobject]@{
        Modules = @($modules.ToArray() | Sort-Object -Unique)
        Identities = @($identities.ToArray())
    }
}

function Get-PeExports {
    param([Parameter(Mandatory = $true)][object] $Image)

    Assert-Review ($Image.ExportRva -gt 0 -and $Image.ExportSize -ge 40) 'Export directory is missing.'
    $exportOffset = Map-PeRva -Image $Image -Rva $Image.ExportRva -Length 40
    $moduleName = Read-PeAsciiZ -Image $Image -Rva ([UInt64](Read-U32 $Image.Bytes ($exportOffset + 12)))
    $functionCount = [int](Read-U32 $Image.Bytes ($exportOffset + 20))
    $nameCount = [int](Read-U32 $Image.Bytes ($exportOffset + 24))
    $functionsRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 28))
    $namesRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 32))
    $ordinalsRva = [UInt64](Read-U32 $Image.Bytes ($exportOffset + 36))
    Assert-Review ($functionCount -eq 19 -and $nameCount -eq 19) 'Probe DLL must expose exactly 19 named exports.'
    $functionsOffset = Map-PeRva -Image $Image -Rva $functionsRva -Length ([UInt64](4 * $functionCount))
    $namesOffset = Map-PeRva -Image $Image -Rva $namesRva -Length ([UInt64](4 * $nameCount))
    $ordinalsOffset = Map-PeRva -Image $Image -Rva $ordinalsRva -Length ([UInt64](2 * $nameCount))
    $textSection = @($Image.Sections | Where-Object { $_.Name -ceq '.text' })
    Assert-Review ($textSection.Count -eq 1) 'Probe DLL has no unique .text section.'

    $exportNames = [System.Collections.Generic.List[string]]::new()
    $targetRvas = [System.Collections.Generic.List[UInt32]]::new()
    for ($i = 0; $i -lt $nameCount; $i++) {
        $nameRva = [UInt64](Read-U32 $Image.Bytes ($namesOffset + (4 * $i)))
        $ordinal = [int](Read-U16 $Image.Bytes ($ordinalsOffset + (2 * $i)))
        Assert-Review ($ordinal -ge 0 -and $ordinal -lt $functionCount) 'Export ordinal exceeds the function table.'
        $targetRva = [UInt32](Read-U32 $Image.Bytes ($functionsOffset + (4 * $ordinal)))
        Assert-Review ($targetRva -ge $textSection[0].VirtualAddress -and $targetRva -lt ($textSection[0].VirtualAddress + $textSection[0].VirtualSize)) 'An export is not an in-range .text function.'
        Assert-Review ($targetRvas -notcontains $targetRva) 'Two export names alias the same code address.'
        $targetRvas.Add($targetRva)
        $exportNames.Add((Read-PeAsciiZ -Image $Image -Rva $nameRva))
    }
    $uniqueNames = @($exportNames.ToArray() | Sort-Object -Unique)
    Assert-Review ($uniqueNames.Count -eq $nameCount) 'Duplicate export names found.'
    return [pscustomobject]@{ ModuleName = $moduleName; Names = @($exportNames.ToArray()) }
}

function Assert-ImagePair {
    param([Parameter(Mandatory = $true)][string] $Directory, [string] $Label)

    $exePath = Join-Path $Directory 'A4BCallBoundaryRuntime.exe'
    $dllPath = Join-Path $Directory 'Sharnou.dll'
    Assert-Review (Test-Path -LiteralPath $exePath -PathType Leaf) "$Label caller executable is missing."
    Assert-Review (Test-Path -LiteralPath $dllPath -PathType Leaf) "$Label probe DLL is missing."
    $exeImage = Get-PeImage -Path $exePath
    $dllImage = Get-PeImage -Path $dllPath
    $exeImports = Get-PeImports -Image $exeImage
    $dllImports = Get-PeImports -Image $dllImage
    $dllExports = Get-PeExports -Image $dllImage

    Assert-Review ($dllImports.Identities.Count -eq 0 -and $dllImports.Modules.Count -eq 0) "$Label probe DLL imports an unexpected dependency."
    Assert-Review ($dllExports.ModuleName -ceq 'Sharnou.dll') "$Label probe DLL export module name is wrong."
    $expectedExports = @('SharnouA4BProbeAnchor') + @(0..16 | ForEach-Object { "SharnouProbeArity$_" }) + @('SharnouProbeMixed')
    $expectedExports = @($expectedExports | Sort-Object -CaseSensitive)
    $actualExports = @($dllExports.Names | Sort-Object -CaseSensitive)
    Assert-Review (($actualExports -join '|') -ceq ($expectedExports -join '|')) "$Label probe DLL export names do not exactly match the 19 expected entries."

    Assert-Review ($exeImports.Modules.Count -eq 5) "$Label caller does not have exactly five imported modules."
    $moduleNames = @($exeImports.Modules | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
    $expectedModules = @('d3d11.dll','dxgi.dll','kernel32.dll','sharnou.dll','user32.dll')
    Assert-Review (($moduleNames -join '|') -ceq ($expectedModules -join '|')) "$Label caller module set differs from the exact four baseline Windows DLLs plus Sharnou.dll."
    Assert-Review ($exeImports.Identities.Count -eq 47) "$Label caller does not have exactly 47 import identities."
    $probeImports = @($exeImports.Identities | Where-Object { $_.StartsWith('Sharnou.dll!', [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -CaseSensitive)
    $expectedProbeImports = @(0..16 | ForEach-Object { "Sharnou.dll!SharnouProbeArity$_" }) + @('Sharnou.dll!SharnouProbeMixed')
    $expectedProbeImports = @($expectedProbeImports | Sort-Object -CaseSensitive)
    Assert-Review (($probeImports -join '|') -ceq ($expectedProbeImports -join '|')) "$Label caller probe import set is not exactly arities 0–16 plus mixed HANDLE."
    Assert-Review (($exeImports.Identities.Count - $probeImports.Count) -eq 29) "$Label caller baseline import count is not 29."

    return [pscustomobject]@{
        executable_sha256 = Get-Sha256 -Path $exePath
        dll_sha256 = Get-Sha256 -Path $dllPath
        executable_import_modules = @($exeImports.Modules)
        executable_import_count = $exeImports.Identities.Count
        probe_imports = @($probeImports)
        dll_export_names = @($actualExports)
        dll_import_count = $dllImports.Identities.Count
    }
}

function Invoke-AndCheckRuntime {
    param(
        [Parameter(Mandatory = $true)][string] $ExecutablePath,
        [Parameter(Mandatory = $true)][string] $WorkingDirectory,
        [Parameter(Mandatory = $true)][int] $Seed,
        [Parameter(Mandatory = $true)][int] $Step,
        [Parameter(Mandatory = $true)][long[]] $NestedExpected
    )

    Push-Location $WorkingDirectory
    try {
        $lines = @(& $ExecutablePath 2>&1)
        $exitCode = [int]$LASTEXITCODE
    } finally {
        Pop-Location
    }
    $values = @($lines | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' })
    Assert-Review ($exitCode -eq 0) "Runtime executable exited with code $exitCode."
    Assert-Review ($values.Count -eq 22) "Runtime output count $($values.Count) differs from expected 22."

    $arityResults = [System.Collections.Generic.List[object]]::new()
    for ($arity = 0; $arity -le 16; $arity++) {
        [long]$expected = 0
        for ($ordinal = 0; $ordinal -lt $arity; $ordinal++) {
            $expected += [long](($ordinal + 1) * ($Seed + ($Step * $ordinal)))
        }
        [long]$actual = 0
        Assert-Review ([long]::TryParse([string]$values[$arity], [ref]$actual)) "Arity $arity did not return a decimal integer."
        Assert-Review ($actual -eq $expected) "Arity $arity returned $actual; expected $expected."
        $arityResults.Add([pscustomobject]@{ arity=$arity; expected=$expected; actual=$actual })
    }

    $nestedResults = [System.Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt 4; $index++) {
        [long]$actual = 0
        $runtimeIndex = 17 + $index
        Assert-Review ([long]::TryParse([string]$values[$runtimeIndex], [ref]$actual)) "Nested result $index is not an integer."
        Assert-Review ($actual -eq $NestedExpected[$index]) "Nested result $index returned $actual; expected $($NestedExpected[$index])."
        $nestedResults.Add([pscustomobject]@{ case=$index; expected=$NestedExpected[$index]; actual=$actual })
    }

    [long]$mixed = 0
    Assert-Review ([long]::TryParse([string]$values[21], [ref]$mixed)) 'Mixed HANDLE/DWORD result is not an integer.'
    Assert-Review ($mixed -eq 1) "Mixed HANDLE/DWORD verification returned $mixed instead of 1."

    return [pscustomobject]@{
        exit_code = $exitCode
        runtime_output_count = $values.Count
        arity_results = $arityResults.ToArray()
        nested_results = $nestedResults.ToArray()
        mixed_handle_dword_result = $mixed
    }
}

# Confirm this review is tied to the exact source tree claimed by A4-B.
$actualCandidateSha = (git -C $CandidateRoot rev-parse HEAD).Trim().ToLowerInvariant()
Assert-Review ($actualCandidateSha -ceq $CandidateSha) "Candidate checkout is $actualCandidateSha, not $CandidateSha."
Assert-Review ([Environment]::Is64BitOperatingSystem -and [Environment]::Is64BitProcess) 'Independent runtime reproduction requires a 64-bit Windows process.'

# Verify the retained workflow artifact through the GitHub artifact API metadata.
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept = 'application/vnd.github+json'
    'X-GitHub-Api-Version' = '2022-11-28'
}
$artifactMetadataUrl = "https://api.github.com/repos/$env:GITHUB_REPOSITORY/actions/artifacts/$ArtifactId"
$artifactMetadata = Invoke-RestMethod -Method Get -Uri $artifactMetadataUrl -Headers $headers
Assert-Review ($artifactMetadata.id -eq $ArtifactId) 'Artifact API returned a different artifact ID.'
Assert-Review ($artifactMetadata.name -ceq 'a4b-emitted-call-runtime-49f0ec1d2ba198829456f6009507d217bfcbcc44') 'Artifact name does not match the exact A4-B source head.'
Assert-Review ([int64]$artifactMetadata.size_in_bytes -eq $ExpectedZipBytes) 'Artifact byte length differs from the recorded ZIP length.'
Assert-Review ($artifactMetadata.digest -ceq ("sha256:" + $ExpectedZipSha256)) 'GitHub artifact digest differs from the recorded SHA-256.'
Assert-Review (-not [bool]$artifactMetadata.expired) 'Original A4-B artifact has expired.'
Assert-Review ($artifactMetadata.workflow_run.head_sha -ceq $CandidateSha) 'Original artifact was not produced by the exact candidate source head.'

$originalEvidencePath = Join-Path $ArtifactRoot 'a4b-emitted-call-runtime-evidence.json'
$originalExePath = Join-Path $ArtifactRoot 'A4BCallBoundaryRuntime.exe'
$originalDllPath = Join-Path $ArtifactRoot 'Sharnou.dll'
foreach ($path in @($originalEvidencePath,$originalExePath,$originalDllPath)) {
    Assert-Review (Test-Path -LiteralPath $path -PathType Leaf) "Downloaded original artifact member is missing: $path"
}
Assert-Review ((Get-Sha256 $originalEvidencePath) -ceq $ExpectedEvidenceSha256) 'Original runtime evidence JSON hash is wrong.'
Assert-Review ((Get-Sha256 $originalExePath) -ceq $ExpectedExeSha256) 'Original caller executable hash is wrong.'
Assert-Review ((Get-Sha256 $originalDllPath) -ceq $ExpectedDllSha256) 'Original probe DLL hash is wrong.'
$originalEvidence = Get-Content -LiteralPath $originalEvidencePath -Raw | ConvertFrom-Json
Assert-Review ($originalEvidence.source_head_sha -ceq $CandidateSha) 'Original evidence JSON source SHA does not match.'
Assert-Review ($originalEvidence.runtime_exit_code -eq 0) 'Original evidence records a nonzero runtime exit code.'
Assert-Review ($originalEvidence.probe_arities_executed -eq 17) 'Original evidence does not record all 17 arities.'
Assert-Review ($originalEvidence.compiler_sha256 -ceq (Get-Sha256 (Join-Path $CandidateRoot 'Stage0\SharnouCompiler.ps1'))) 'Compiler source hash differs from the source-bound evidence.'
Assert-Review ($originalEvidence.pe_verifier_sha256 -ceq (Get-Sha256 (Join-Path $CandidateRoot 'Tools\SharnouPEVerify.ps1'))) 'PE verifier source hash differs from the source-bound evidence.'
Assert-Review ($originalEvidence.probe_definition_sha256 -ceq (Get-Sha256 (Join-Path $CandidateRoot 'Stage0\A4BWin64CallBoundaryProbe.ps1'))) 'Probe definition source hash differs from the source-bound evidence.'

# Independently parse both downloaded images using this review's separate PE reader.
$originalPe = Assert-ImagePair -Directory $ArtifactRoot -Label 'Original uploaded'
$originalRuntime = Invoke-AndCheckRuntime -ExecutablePath $originalExePath -WorkingDirectory $ArtifactRoot -Seed 100 -Step 17 -NestedExpected ([long[]]@(500,137,449,228))

# Build a second caller and a second probe DLL from the exact pinned compiler source.
# Its 0–16 calls use a different argument sequence, so the review is not limited to
# replaying the primary fixture's expected values or using its PE parser.
New-Item -ItemType Directory -Path $Workspace -Force | Out-Null
$freshDll = Join-Path $Workspace 'Sharnou.dll'
$freshExe = Join-Path $Workspace 'A4BCallBoundaryRuntime.exe'
$compiler = Join-Path $CandidateRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $CandidateRoot 'Tools\SharnouPEVerify.ps1'
$dllSource = Join-Path $CandidateRoot 'Tests\A4\A4BProbeExports.sharnou'
Assert-Review (Test-Path -LiteralPath $compiler -PathType Leaf) 'Pinned Stage0 compiler source is missing.'
Assert-Review (Test-Path -LiteralPath $verifier -PathType Leaf) 'Pinned PE verifier source is missing.'

& $compiler -Source $dllSource -Output $freshDll -OutputKind DynamicLibrary -EnableA4BCallBoundaryProbe
Assert-Review (Test-Path -LiteralPath $freshDll -PathType Leaf) 'Pinned compiler did not re-emit the independent probe DLL.'
& $verifier -Path $freshDll -ImageKind DynamicLibrary

$sourceLines = [System.Collections.Generic.List[string]]::new()
for ($arity = 0; $arity -le 16; $arity++) {
    $argumentStrings = [System.Collections.Generic.List[string]]::new()
    for ($ordinal = 0; $ordinal -lt $arity; $ordinal++) {
        $argumentStrings.Add([string](701 + (31 * $ordinal)))
    }
    $arguments = $argumentStrings -join ', '
    $sourceLines.Add("print(sh_a4b_probe_arity$arity($arguments));")
}
$sourceLines.Add('print(sh_a4b_probe_arity2(sh_a4b_probe_arity1(701), 9001));')
$sourceLines.Add('print(sh_a4b_probe_arity3(sh_a4b_probe_arity1(7), sh_a4b_probe_arity2(11, 13), 17));')
$sourceLines.Add('print(sh_a4b_probe_arity6(19, sh_a4b_probe_arity1(23), 29, 31, sh_a4b_probe_arity2(37, 41), 43));')
$sourceLines.Add('print(sh_a4b_probe_arity4(sh_a4b_probe_arity1(2), sh_a4b_probe_arity2(3, 5), sh_a4b_probe_arity3(7, 11, 13), 17));')
$sourceLines.Add('print(sh_a4b_probe_mixed(native_GetCurrentProcess(), 324508639, 610839776, 1437217740, native_GetCurrentProcess(), 979140241));')
$independentSource = Join-Path $Workspace 'A4BIndependentCalls.sharnou'
[IO.File]::WriteAllLines($independentSource, $sourceLines.ToArray(), [Text.ASCIIEncoding]::new())

& $compiler -Source $independentSource -Output $freshExe -EnableA4BCallBoundaryProbe
Assert-Review (Test-Path -LiteralPath $freshExe -PathType Leaf) 'Pinned compiler did not emit the independent caller executable.'
& $verifier -Path $freshExe -AllowA4BProbeImports

$freshPe = Assert-ImagePair -Directory $Workspace -Label 'Independently rebuilt'
$freshNestedExpected = [long[]]@(18703,132,1129,300)
$freshRuntime = Invoke-AndCheckRuntime -ExecutablePath $freshExe -WorkingDirectory $Workspace -Seed 701 -Step 31 -NestedExpected $freshNestedExpected

$evidence = [ordered]@{
    schema = 'sharnou-a4b-independent-review/1'
    candidate_source_sha = $CandidateSha
    original_workflow_run_id = 49355889216
    original_artifact_id = $ArtifactId
    original_artifact_zip_sha256 = $ExpectedZipSha256
    original_artifact_bytes = $ExpectedZipBytes
    original_executable_sha256 = $ExpectedExeSha256
    original_probe_dll_sha256 = $ExpectedDllSha256
    original_artifact_independent_pe_review = $originalPe
    original_binary_reexecution = $originalRuntime
    independent_rebuild = [ordered]@{
        compiler_source_sha256 = Get-Sha256 $compiler
        probe_definition_source_sha256 = Get-Sha256 (Join-Path $CandidateRoot 'Stage0\A4BWin64CallBoundaryProbe.ps1')
        caller_source_sha256 = Get-Sha256 $independentSource
        pe_review = $freshPe
        runtime = $freshRuntime
    }
    host = [ordered]@{
        os = [Environment]::OSVersion.VersionString
        process_architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
        is_64_bit_process = [Environment]::Is64BitProcess
    }
    conclusions = @(
        'Original source-bound Windows caller and probe DLL hashes match the retained workflow evidence.',
        'Original caller binary was independently parsed and executed again on this Windows host.',
        'A second caller and probe DLL were rebuilt from the exact pinned Stage0 source.',
        'The second caller exercised arities 0 through 16 with a distinct argument pattern, four nested call expressions, and the mixed HANDLE/DWORD probe.',
        'Both PE import/export tables were parsed by this review script rather than the primary runtime test parser.'
    )
}
New-Item -ItemType Directory -Path (Split-Path -Parent $EvidencePath) -Force | Out-Null
[IO.File]::WriteAllText($EvidencePath, ($evidence | ConvertTo-Json -Depth 16), [Text.UTF8Encoding]::new($false))

Write-Host 'INDEPENDENT REVIEW: original artifact hashes and exact-source binding PASS.' -ForegroundColor Green
Write-Host 'INDEPENDENT REVIEW: original artifact PE imports/exports independently parsed PASS.' -ForegroundColor Green
Write-Host 'INDEPENDENT REVIEW: original artifact executed again on independent Windows runner PASS.' -ForegroundColor Green
Write-Host 'INDEPENDENT REVIEW: independent caller and probe DLL rebuilt from exact pinned Stage0 source PASS.' -ForegroundColor Green
Write-Host 'INDEPENDENT REVIEW: alternate 0–16 argument pattern, nested calls and mixed HANDLE/DWORD runtime PASS.' -ForegroundColor Green
Write-Host "Independent evidence: $EvidencePath" -ForegroundColor Green
