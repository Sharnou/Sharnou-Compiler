[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$rawUnwindVerifier = Join-Path $root 'Tools\Verify-A4C4RawPeUnwind.py'
$rawPrologueVerifier = Join-Path $root 'Tools\Verify-A4C4RawPrologueUnwind.py'
$probeDefinition = Join-Path $root 'Stage0\A4BWin64CallBoundaryProbe.ps1'
$dllFixture = Join-Path $PSScriptRoot 'A4\A4BProbeExports.sharnou'
$build = Join-Path $root 'Build\A4B-AlternativeExecution'
$sourcePath = Join-Path $build 'A4BAlternativeCalls.sharnou'
$dllPath = Join-Path $build 'Sharnou.dll'
$exePath = Join-Path $build 'A4BAlternativeExecution.exe'
$reportPath = Join-Path $build 'c6-a4b-alternative-runtime.json'
$rawUnwindReportPath = Join-Path $build 'c6-a4b-raw-pe-unwind.json'
$rawPrologueReportPath = Join-Path $build 'c6-a4b-raw-prologue-unwind.json'
$expectedHead = ([string]$env:EXPECTED_SOURCE_SHA).ToLowerInvariant()
$pwsh = (Get-Command pwsh.exe -ErrorAction Stop).Source
$python = (Get-Command python.exe -ErrorAction Stop).Source
$osInfo = Get-CimInstance Win32_OperatingSystem

function Assert-A4BAlternative {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw "A4-B alternative execution: $Message" }
}
function Get-A4BAlternativeSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Get-WeightedResult {
    param([long[]]$Values)
    [long]$total = 0
    for ($i=0; $i -lt $Values.Count; $i++) {
        $total += [long]($i + 1) * [long]$Values[$i]
    }
    return $total
}
function Get-AlternativeArguments {
    param([int]$Arity)
    $values = [System.Collections.Generic.List[long]]::new()
    for ($ordinal=0; $ordinal -lt $Arity; $ordinal++) {
        # Disjoint 100-value bands make every scalar unique across all arities.
        # All values are outside the accepted baseline sequence 100,117,...,372.
        $value = [long](1001 + ($Arity * 100) + ($ordinal * 3))
        $values.Add($value)
    }
    return ,$values.ToArray()
}
function New-CallText {
    param([string]$Symbol,[long[]]$Arguments)
    return $Symbol + '(' + (($Arguments | ForEach-Object { [string]$_ }) -join ', ') + ')'
}
function Get-RepoRelativePath {
    param([string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $prefix = $root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) {
        throw "Evidence path is outside repository root: $full"
    }
    return $full.Substring($prefix.Length).Replace('\','/')
}

Assert-A4BAlternative ($expectedHead -match '^[a-f0-9]{40}$') 'EXPECTED_SOURCE_SHA must be the exact 40-character candidate commit.'
Assert-A4BAlternative ([Environment]::Is64BitOperatingSystem -and [Environment]::Is64BitProcess) 'Windows x64 is required.'
Assert-A4BAlternative ($osInfo.Caption -match 'Windows Server 2022' -and [int]$osInfo.BuildNumber -eq 20348) 'Windows Server 2022 build 20348 is required.'
$sourceHead = (& git -C $root rev-parse HEAD 2>$null).Trim().ToLowerInvariant()
Assert-A4BAlternative ($LASTEXITCODE -eq 0 -and $sourceHead -ceq $expectedHead) 'working tree HEAD must equal EXPECTED_SOURCE_SHA before compilation.'

foreach ($path in @($compiler,$peVerifier,$rawUnwindVerifier,$rawPrologueVerifier,$probeDefinition,$dllFixture)) {
    Assert-A4BAlternative (Test-Path -LiteralPath $path -PathType Leaf) "required compiler/probe/verifier input missing: $path"
}

if (Test-Path -LiteralPath $build -PathType Container) {
    Remove-Item -LiteralPath $build -Recurse -Force
}
New-Item -ItemType Directory -Path $build -Force | Out-Null

$sourceLines = [System.Collections.Generic.List[string]]::new()
$arityRows = [System.Collections.Generic.List[object]]::new()
$allLeafInputs = [System.Collections.Generic.List[long]]::new()
for ($arity=0; $arity -le 16; $arity++) {
    [long[]]$arguments = Get-AlternativeArguments -Arity $arity
    foreach ($value in $arguments) { $allLeafInputs.Add($value) }
    $sourceLines.Add('print(' + (New-CallText -Symbol "sh_a4b_probe_arity$arity" -Arguments $arguments) + ');')
    $expected = Get-WeightedResult -Values $arguments
    Assert-A4BAlternative ($expected -ge 0 -and $expected -lt 0x7FFFFFFF) "generated arity-$arity expected result is outside the safe DWORD test range."
    $arityRows.Add([pscustomobject][ordered]@{
        arity=$arity
        arguments=@($arguments)
        expected=$expected
    })
}

# Four nested-call trees use input values disjoint from every arity vector and
# from one another. The expected results are computed here from the leaf data.
$nestedRows = [System.Collections.Generic.List[object]]::new()

# Pattern 0: arity2(arity1(5001), 5003).
$nested0Leaf = [long[]]@(5001,5003)
$nested0Outer = [long[]]@($nested0Leaf[0],$nested0Leaf[1])
$nested0Expected = Get-WeightedResult -Values $nested0Outer
$sourceLines.Add('print(sh_a4b_probe_arity2(sh_a4b_probe_arity1(5001), 5003));')
$nestedRows.Add([pscustomobject][ordered]@{case=0;shape='arity2(arity1(x), y)';expression='sh_a4b_probe_arity2(sh_a4b_probe_arity1(5001), 5003)';inputs=@($nested0Leaf);expected=$nested0Expected})
foreach ($value in $nested0Leaf) { $allLeafInputs.Add($value) }

# Pattern 1: arity3(arity1(5101), arity2(5201,5203), 5207).
$nested1Leaf = [long[]]@(5101,5201,5203,5207)
$nested1Inner = Get-WeightedResult -Values ([long[]]@($nested1Leaf[1],$nested1Leaf[2]))
$nested1Outer = [long[]]@($nested1Leaf[0],$nested1Inner,$nested1Leaf[3])
$nested1Expected = Get-WeightedResult -Values $nested1Outer
$sourceLines.Add('print(sh_a4b_probe_arity3(sh_a4b_probe_arity1(5101), sh_a4b_probe_arity2(5201, 5203), 5207));')
$nestedRows.Add([pscustomobject][ordered]@{case=1;shape='arity3(arity1(x), arity2(y,z), w)';expression='sh_a4b_probe_arity3(sh_a4b_probe_arity1(5101), sh_a4b_probe_arity2(5201, 5203), 5207)';inputs=@($nested1Leaf);expected=$nested1Expected})
foreach ($value in $nested1Leaf) { $allLeafInputs.Add($value) }

# Pattern 2: two nested subcalls populate register and stack positions of arity6.
$nested2Leaf = [long[]]@(5301,5303,5305,5307,5311,5313,5317)
$nested2Inner = Get-WeightedResult -Values ([long[]]@($nested2Leaf[4],$nested2Leaf[5]))
$nested2Outer = [long[]]@($nested2Leaf[0],$nested2Leaf[1],$nested2Leaf[2],$nested2Leaf[3],$nested2Inner,$nested2Leaf[6])
$nested2Expected = Get-WeightedResult -Values $nested2Outer
$sourceLines.Add('print(sh_a4b_probe_arity6(5301, sh_a4b_probe_arity1(5303), 5305, 5307, sh_a4b_probe_arity2(5311, 5313), 5317));')
$nestedRows.Add([pscustomobject][ordered]@{case=2;shape='arity6(scalar, arity1(x), scalar, scalar, arity2(y,z), scalar)';expression='sh_a4b_probe_arity6(5301, sh_a4b_probe_arity1(5303), 5305, 5307, sh_a4b_probe_arity2(5311, 5313), 5317)';inputs=@($nested2Leaf);expected=$nested2Expected})
foreach ($value in $nested2Leaf) { $allLeafInputs.Add($value) }

# Pattern 3: arity1/2/3 nested results occupy three separate arity4 arguments.
$nested3Leaf = [long[]]@(5401,5403,5405,5407,5409,5411,5413)
$nested3InnerB = Get-WeightedResult -Values ([long[]]@($nested3Leaf[1],$nested3Leaf[2]))
$nested3InnerC = Get-WeightedResult -Values ([long[]]@($nested3Leaf[3],$nested3Leaf[4],$nested3Leaf[5]))
$nested3Outer = [long[]]@($nested3Leaf[0],$nested3InnerB,$nested3InnerC,$nested3Leaf[6])
$nested3Expected = Get-WeightedResult -Values $nested3Outer
$sourceLines.Add('print(sh_a4b_probe_arity4(sh_a4b_probe_arity1(5401), sh_a4b_probe_arity2(5403, 5405), sh_a4b_probe_arity3(5407, 5409, 5411), 5413));')
$nestedRows.Add([pscustomobject][ordered]@{case=3;shape='arity4(arity1(x), arity2(y,z), arity3(a,b,c), scalar)';expression='sh_a4b_probe_arity4(sh_a4b_probe_arity1(5401), sh_a4b_probe_arity2(5403, 5405), sh_a4b_probe_arity3(5407, 5409, 5411), 5413)';inputs=@($nested3Leaf);expected=$nested3Expected})
foreach ($value in $nested3Leaf) { $allLeafInputs.Add($value) }

$sentinelDwords = [long[]]@(324508639,610839776,1437217740,979140241)
$mixedSource = 'print(sh_a4b_probe_mixed(native_GetCurrentProcess(), 324508639, 610839776, 1437217740, native_GetCurrentProcess(), 979140241));'
$sourceLines.Add($mixedSource)
Assert-A4BAlternative (($allLeafInputs | Select-Object -Unique).Count -eq $allLeafInputs.Count) 'alternative arity/nested vectors contain duplicate scalar inputs.'
Assert-A4BAlternative (@($allLeafInputs | Where-Object { $_ -le 1000 -or $_ -in $sentinelDwords }).Count -eq 0) 'alternative argument vectors collide with sentinel values or the baseline domain.'
[IO.File]::WriteAllLines($sourcePath,$sourceLines.ToArray(),[Text.UTF8Encoding]::new($false))

# Build the Sharnou probe DLL and caller from the exact candidate checkout.
& $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler `
    -Source $dllFixture -Output $dllPath -OutputKind DynamicLibrary -EnableA4BCallBoundaryProbe *> (Join-Path $build 'probe-dll-compile.log')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $dllPath -PathType Leaf)) {
    throw 'Sharnou Stage0 failed to emit the independent A4-B probe DLL.'
}
& $peVerifier -Path $dllPath -ImageKind DynamicLibrary *> (Join-Path $build 'probe-dll-peverify.log')
if (-not $?) { throw 'SharnouPEVerify rejected the independent A4-B probe DLL.' }

& $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler `
    -Source $sourcePath -Output $exePath -EnableA4BCallBoundaryProbe *> (Join-Path $build 'caller-compile.log')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw 'Sharnou Stage0 failed to emit the independent A4-B caller executable.'
}
& $peVerifier -Path $exePath -AllowA4BProbeImports *> (Join-Path $build 'caller-peverify.log')
if (-not $?) { throw 'SharnouPEVerify rejected the independent A4-B caller executable.' }

# Independently decode raw .pdata/.xdata and compare each emitted prologue with
# its unwind operations. Both PE images are bound by their actual SHA-256 bytes.
& $python $rawUnwindVerifier --image $dllPath --image $exePath --out $rawUnwindReportPath --self-test --expected-source-sha $expectedHead *> (Join-Path $build 'raw-pe-unwind.log')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $rawUnwindReportPath -PathType Leaf)) {
    throw 'Independent raw PE/.pdata/.xdata decoder rejected the A4-B DLL or alternative caller.'
}
$rawUnwind = Get-Content -LiteralPath $rawUnwindReportPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-A4BAlternative ($rawUnwind.schema -ceq 'sharnou.r2-1-independent-pe-unwind-evidence.v2') 'raw PE unwind report schema mismatch.'
Assert-A4BAlternative ($rawUnwind.expected_source_sha -ceq $expectedHead) 'raw PE unwind report is not bound to the exact candidate.'
Assert-A4BAlternative (@($rawUnwind.images).Count -eq 2) 'raw PE unwind report must contain the generated DLL and executable.'
foreach ($image in @(@{path=$dllPath;name='Sharnou.dll'},@{path=$exePath;name='A4BAlternativeExecution.exe'})) {
    $row = @($rawUnwind.images | Where-Object { $_.image -ceq $image.name })
    Assert-A4BAlternative ($row.Count -eq 1) "raw PE unwind report is missing/duplicating $($image.name)."
    Assert-A4BAlternative ($row[0].image_sha256 -ceq (Get-A4BAlternativeSha256 $image.path)) "raw PE unwind report hash mismatch for $($image.name)."
    Assert-A4BAlternative ([int]$row[0].exception_directory.record_count -gt 0) "raw PE image $($image.name) has no runtime-function records."
}

& $python $rawPrologueVerifier --image $dllPath --image $exePath --out $rawPrologueReportPath --self-test --expected-source-sha $expectedHead *> (Join-Path $build 'raw-prologue-unwind.log')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $rawPrologueReportPath -PathType Leaf)) {
    throw 'Independent raw prologue/instruction-to-unwind verifier rejected the A4-B DLL or alternative caller.'
}
$rawPrologue = Get-Content -LiteralPath $rawPrologueReportPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-A4BAlternative ($rawPrologue.schema -ceq 'sharnou.r2-2-prologue-unwind-evidence.v1') 'raw prologue/unwind report schema mismatch.'
Assert-A4BAlternative ($rawPrologue.expected_source_sha -ceq $expectedHead) 'raw prologue/unwind report is not bound to the exact candidate.'
Assert-A4BAlternative (@($rawPrologue.images).Count -eq 2) 'raw prologue/unwind report must contain the generated DLL and executable.'
foreach ($image in @(@{path=$dllPath;name='Sharnou.dll'},@{path=$exePath;name='A4BAlternativeExecution.exe'})) {
    $row = @($rawPrologue.images | Where-Object { $_.image -ceq $image.name })
    Assert-A4BAlternative ($row.Count -eq 1) "raw prologue/unwind report is missing/duplicating $($image.name)."
    Assert-A4BAlternative ($row[0].image_sha256 -ceq (Get-A4BAlternativeSha256 $image.path)) "raw prologue/unwind report hash mismatch for $($image.name)."
    Assert-A4BAlternative ([int]$row[0].exception_directory.record_count -gt 0) "raw prologue PE image $($image.name) has no runtime-function records."
    Assert-A4BAlternative ([bool]$row[0].all_operations_match) "raw prologue/unwind operations do not match emitted instructions in $($image.name)."
}

$stdoutPath = Join-Path $build 'caller.stdout.txt'
$stderrPath = Join-Path $build 'caller.stderr.txt'
$process = Start-Process -FilePath $exePath -WorkingDirectory $build -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
if (-not (Test-Path -LiteralPath $stdoutPath -PathType Leaf)) { [IO.File]::WriteAllBytes($stdoutPath,[byte[]]@()) }
if (-not (Test-Path -LiteralPath $stderrPath -PathType Leaf)) { [IO.File]::WriteAllBytes($stderrPath,[byte[]]@()) }
$stdoutLines = @(Get-Content -LiteralPath $stdoutPath -Encoding UTF8 | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' })
$stderrText = Get-Content -LiteralPath $stderrPath -Raw -Encoding UTF8
Assert-A4BAlternative ($process.ExitCode -eq 0) "independent caller exited with code $($process.ExitCode)."
Assert-A4BAlternative ([string]::IsNullOrWhiteSpace($stderrText)) 'independent caller wrote unexpected stderr.'
Assert-A4BAlternative ($stdoutLines.Count -eq 22) "expected 22 results (17 arities, four nested cases, one mixed ABI); observed $($stdoutLines.Count)."

$observedArityRows = [System.Collections.Generic.List[object]]::new()
for ($index=0; $index -lt 17; $index++) {
    [long]$actual = 0
    Assert-A4BAlternative ([long]::TryParse($stdoutLines[$index],[ref]$actual)) "arity-$index result is not an integer."
    $expected = [long]$arityRows[$index].expected
    Assert-A4BAlternative ($actual -eq $expected) "arity-$index mismatch: expected $expected, observed $actual."
    $observedArityRows.Add([pscustomobject][ordered]@{
        arity=$index
        symbol="sh_a4b_probe_arity$index"
        arguments=$arityRows[$index].arguments
        expected=$expected
        actual=$actual
        passed=$true
    })
}

$observedNestedRows = [System.Collections.Generic.List[object]]::new()
for ($index=0; $index -lt 4; $index++) {
    [long]$actual = 0
    Assert-A4BAlternative ([long]::TryParse($stdoutLines[17+$index],[ref]$actual)) "nested case-$index result is not an integer."
    $expected = [long]$nestedRows[$index].expected
    Assert-A4BAlternative ($actual -eq $expected) "nested case-$index mismatch: expected $expected, observed $actual."
    $observedNestedRows.Add([pscustomobject][ordered]@{
        case=$index
        shape=$nestedRows[$index].shape
        expression=$nestedRows[$index].expression
        inputs=$nestedRows[$index].inputs
        expected=$expected
        actual=$actual
        passed=$true
    })
}

[long]$mixedActual = 0
Assert-A4BAlternative ([long]::TryParse($stdoutLines[21],[ref]$mixedActual)) 'mixed HANDLE/DWORD result is not an integer.'
Assert-A4BAlternative ($mixedActual -eq 1) 'mixed HANDLE/DWORD sentinel verification did not return one.'

$sourceHeadAfter = (& git -C $root rev-parse HEAD 2>$null).Trim().ToLowerInvariant()
Assert-A4BAlternative ($LASTEXITCODE -eq 0 -and $sourceHeadAfter -ceq $expectedHead) 'repository HEAD changed during alternative execution.'

$report = [ordered]@{
    schema='sharnou.a4-c6.a4b-alternative-execution.v1'
    candidate_sha=$sourceHeadAfter
    runner_os=[string]$env:RUNNER_OS
    runner_image=[string]$env:ImageOS
    windows_build=[string]$osInfo.BuildNumber
    process_architecture=[Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
    compiler_sha256=Get-A4BAlternativeSha256 $compiler
    pe_verifier_sha256=Get-A4BAlternativeSha256 $peVerifier
    raw_pe_unwind_verifier_sha256=Get-A4BAlternativeSha256 $rawUnwindVerifier
    raw_prologue_unwind_verifier_sha256=Get-A4BAlternativeSha256 $rawPrologueVerifier
    probe_definition_sha256=Get-A4BAlternativeSha256 $probeDefinition
    dll_fixture_sha256=Get-A4BAlternativeSha256 $dllFixture
    generated_source_sha256=Get-A4BAlternativeSha256 $sourcePath
    probe_dll_path=(Get-RepoRelativePath $dllPath)
    probe_dll_sha256=Get-A4BAlternativeSha256 $dllPath
    exe_path=(Get-RepoRelativePath $exePath)
    exe_sha256=Get-A4BAlternativeSha256 $exePath
    exit_code=[int]$process.ExitCode
    stdout_path=(Get-RepoRelativePath $stdoutPath)
    stdout_sha256=Get-A4BAlternativeSha256 $stdoutPath
    stdout_line_count=$stdoutLines.Count
    stderr_sha256=Get-A4BAlternativeSha256 $stderrPath
    arity_count=$observedArityRows.Count
    arities=@($observedArityRows.ToArray())
    nested_call_count=$observedNestedRows.Count
    nested_calls=@($observedNestedRows.ToArray())
    alternative_scalar_input_count=$allLeafInputs.Count
    alternative_scalar_inputs=@($allLeafInputs.ToArray())
    alternative_scalar_inputs_unique=(($allLeafInputs | Select-Object -Unique).Count -eq $allLeafInputs.Count)
    mixed_handle_dword=[ordered]@{
        result=$mixedActual
        passed=$true
        handle_value='0xFFFFFFFFFFFFFFFF'
        preserved_sentinel_dwords=@($sentinelDwords)
        handle_argument_positions=@('RCX','entry RSP+0x28')
        dword_argument_positions=@('RDX','R8','R9','entry RSP+0x30')
    }
    total_results=$stdoutLines.Count
    pe_verification=[ordered]@{
        sharnou_pe_verifier_passed=$true
        raw_pe_unwind_schema=$rawUnwind.schema
        raw_pe_unwind_report_path=(Get-RepoRelativePath $rawUnwindReportPath)
        raw_pe_unwind_report_sha256=Get-A4BAlternativeSha256 $rawUnwindReportPath
        raw_pe_image_count=@($rawUnwind.images).Count
        raw_pe_images=@($rawUnwind.images | ForEach-Object { [pscustomobject][ordered]@{
            image=$_.image
            image_sha256=$_.image_sha256
            runtime_function_count=[int]$_.exception_directory.record_count
        } })
        raw_prologue_unwind_schema=$rawPrologue.schema
        raw_prologue_unwind_report_path=(Get-RepoRelativePath $rawPrologueReportPath)
        raw_prologue_unwind_report_sha256=Get-A4BAlternativeSha256 $rawPrologueReportPath
        raw_prologue_image_count=@($rawPrologue.images).Count
        raw_prologue_images=@($rawPrologue.images | ForEach-Object { [pscustomobject][ordered]@{
            image=$_.image
            image_sha256=$_.image_sha256
            runtime_function_count=[int]$_.exception_directory.record_count
            all_operations_match=[bool]$_.all_operations_match
        } })
        all_prologue_operations_match=$true
    }
    disposition='PASS_A4B_ALTERNATIVE_INPUT_EXECUTION'
}
[IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 40),[Text.UTF8Encoding]::new($false))
Write-Host 'A4-B independent alternative-input execution: PASS' -ForegroundColor Green
Write-Host '17 arities + four nested expressions + exact mixed HANDLE/DWORD sentinels: PASS' -ForegroundColor Green
Write-Host "PE verifier + raw .pdata/.xdata + instruction/prologue unwind checks: PASS" -ForegroundColor Green
Write-Host "Evidence: $reportPath" -ForegroundColor Green
