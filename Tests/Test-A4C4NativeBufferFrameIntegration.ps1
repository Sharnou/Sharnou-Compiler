[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\Verify-A4C4NativeBufferFrameIntegration.ps1'
$build = Join-Path $root 'Build\A4C4-NativeBufferFrameIntegration'
$positivePath = Join-Path $build 'PositiveNativeBuffers.sharnou'
$exe = Join-Path $build 'NativeBufferFrameIntegration.exe'
$sourceSha = [string]$env:EXPECTED_SOURCE_SHA
if ($sourceSha -notmatch '^[a-fA-F0-9]{40}$') { throw 'EXPECTED_SOURCE_SHA must be the exact 40-character tested commit.' }
foreach ($path in @($compiler,$verifier)) { if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing frame-integration input: $path" } }
New-Item -ItemType Directory -Path $build -Force | Out-Null
$utf8 = [Text.UTF8Encoding]::new($false)
$positiveFixture = Join-Path $PSScriptRoot 'A4C4\PositiveNativeBufferFrameIntegration.sharnou'
if (-not (Test-Path -LiteralPath $positiveFixture -PathType Leaf)) { throw "Missing positive NativeBuffer fixture: $positiveFixture" }
Copy-Item -LiteralPath $positiveFixture -Destination $positivePath -Force
$script:Positive = [System.Collections.Generic.List[string]]::new()
$script:Negative = [System.Collections.Generic.List[string]]::new()
$script:RawLog = [System.Collections.Generic.List[string]]::new()
function Assert-C43([bool]$Condition,[string]$Name) {
    if (-not $Condition) { throw "A4-C.4.3 assertion failed: $Name" }
    $script:Positive.Add($Name); Write-Host "PASS: $Name"
}
function Reject-C43([string]$Name,[string]$Source,[string]$Expected) {
    $safeName = $Name -replace '[^A-Za-z0-9_-]','_'
    $path = Join-Path $build ("negative-" + $safeName + '.sharnou')
    $outputPath = Join-Path $build ("negative-" + $safeName + '.exe')
    [IO.File]::WriteAllText($path,$Source,$utf8)
    foreach ($candidate in @($outputPath,$outputPath+'.nc3b3a.json',$outputPath+'.unwindinfo.json',$outputPath+'.unwind-linkmap.json',$outputPath+'.native-buffers.json',$outputPath+'.native-buffer-guards.json')) {
        if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate -Force }
    }
    $caught = $null
    try { $null = & $compiler -Source $path -Output $outputPath 2>&1 } catch { $caught = [string]$_.Exception.Message; $script:RawLog.Add(($Name + ': ' + $caught)) }
    if ($null -eq $caught) { throw "Prohibited NativeBuffer source was accepted: $Name" }
    if ($caught.IndexOf($Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "NativeBuffer negative '$Name' failed for the wrong reason. Expected '$Expected'; actual '$caught'."
    }
    foreach ($candidate in @($outputPath,$outputPath+'.nc3b3a.json',$outputPath+'.unwindinfo.json',$outputPath+'.unwind-linkmap.json',$outputPath+'.native-buffers.json',$outputPath+'.native-buffer-guards.json')) {
        if (Test-Path -LiteralPath $candidate) { throw "Rejected source '$Name' left a generated artifact: $candidate" }
    }
    $script:Negative.Add($Name); Write-Host "PASS (source rejected): $Name"
}
foreach ($candidate in @($exe,$exe+'.nc3b3a.json',$exe+'.unwindinfo.bin',$exe+'.unwindinfo.json',$exe+'.unwind-linkmap.json',$exe+'.native-buffers.json',$exe+'.native-buffer-guards.json',$exe+'.native-types.json')) {
    if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate -Force }
}
$compileLog = @(& $compiler -Source $positivePath -Output $exe 2>&1)
$script:RawLog.Add('POSITIVE COMPILER OUTPUT:')
foreach ($line in $compileLog) { $script:RawLog.Add([string]$line) }
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw ("NativeBuffer positive compiler invocation did not create the executable." + [Environment]::NewLine + ($compileLog -join [Environment]::NewLine))
}
Assert-C43 (Test-Path -LiteralPath ($exe+'.native-buffers.json') -PathType Leaf) 'compiler emits NativeBuffer frame-integration sidecar'
Assert-C43 (Test-Path -LiteralPath ($exe+'.nc3b3a.json') -PathType Leaf) 'ownership ledger exists for generated executable'
Assert-C43 (Test-Path -LiteralPath ($exe+'.unwindinfo.json') -PathType Leaf) 'UNWIND_INFO manifest exists'
Assert-C43 (Test-Path -LiteralPath ($exe+'.unwind-linkmap.json') -PathType Leaf) 'final PE exception link map exists'
Assert-C43 (Test-Path -LiteralPath ($exe+'.native-buffer-guards.json') -PathType Leaf) 'compiler emits versioned NativeBuffer guard-lifecycle sidecar'
$guardSidecar = Get-Content -LiteralPath ($exe+'.native-buffer-guards.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-C43 (-not [bool]$guardSidecar.test_hook_enabled) 'ordinary C4.3 build keeps test-only guard mutation intrinsics disabled'
Assert-C43 (@($guardSidecar.functions).Count -eq 2) 'guard lifecycle sidecar binds both frame-owning functions'
& $verifier -ImagePath $exe -SidecarPath ($exe+'.native-buffers.json') -LedgerPath ($exe+'.nc3b3a.json') -UnwindManifestPath ($exe+'.unwindinfo.json') -UnwindBinaryPath ($exe+'.unwindinfo.bin') -LinkMapPath ($exe+'.unwind-linkmap.json') -ExpectedHeadSha $sourceSha -RepositoryRoot $root
$sidecar = Get-Content -LiteralPath ($exe+'.native-buffers.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-C43 ($sidecar.source_commit -ceq $sourceSha.ToLowerInvariant()) 'sidecar binds the exact candidate source SHA'
Assert-C43 (@($sidecar.functions).Count -eq 2) 'main and ordinary function both own NativeBuffer frame records'
$objectCount = (@($sidecar.functions | ForEach-Object { @($_.local_objects).Count } | Measure-Object -Sum).Sum)
Assert-C43 ($objectCount -eq 6) 'six local NativeBuffer objects have compiler-owned object records'
Assert-C43 (@($sidecar.functions | Where-Object { [int]$_.required_local_bytes -gt ([int]$_.scratch_position+[int]$_.scratch_aligned_demand_bytes) }).Count -eq 2) 'NativeBuffer payload and guard regions extend beyond the AST-derived scratch extent'
$runtimeOutput = @(& $exe 2>&1)
$script:RawLog.Add('POSITIVE RUNTIME OUTPUT:')
foreach ($line in $runtimeOutput) { $script:RawLog.Add([string]$line) }
if ($LASTEXITCODE -ne 0) { throw "Generated NativeBuffer executable returned exit code $LASTEXITCODE." }
Assert-C43 (($runtimeOutput -join [Environment]::NewLine) -match '42') 'generated executable runs and preserves normal scalar output'
Assert-C43 ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -match '^[A-Fa-f0-9]{64}$') 'final generated PE has a reproducible SHA-256'

Reject-C43 'zero_capacity' @'
let buffer = sh_native_buffer_u8_read_only(0);
'@ '1..4096'
Reject-C43 'negative_capacity' @'
let buffer = sh_native_buffer_u8_read_only(-1);
'@ '1..4096'
Reject-C43 'capacity_above_4096' @'
let buffer = sh_native_buffer_u8_read_only(4097);
'@ '1..4096'
Reject-C43 'i32_not_element_aligned' @'
let buffer = sh_native_buffer_i32_read_write(6);
'@ 'divisible'
Reject-C43 'dynamic_capacity' @'
let n = 16;
let buffer = sh_native_buffer_u8_read_only(n);
'@ 'compile-time integer constant'
Reject-C43 'constant_overflow' @'
let buffer = sh_native_buffer_u8_read_only(2147483647 + 1);
'@ 'outside the supported signed 32-bit range'
Reject-C43 'copy_alias' @'
let first = sh_native_buffer_u8_read_only(16);
let second = first;
'@ 'initialized directly'
Reject-C43 'reassignment' @'
let first = sh_native_buffer_u8_read_only(16);
first = sh_native_buffer_u8_read_only(32);
'@ 'immutable'
Reject-C43 'print_buffer' @'
let first = sh_native_buffer_u8_read_only(16);
print(first);
'@ 'print does not accept'
Reject-C43 'parameter_by_value' @'
fn consume(NativeBuffer<U8> bytes) {
    return 0;
}
'@ 'cannot be a Win64 function parameter or by-value argument'
Reject-C43 'return_by_value' @'
fn make_buffer() {
    return sh_native_buffer_u8_read_only(16);
}
let value = make_buffer();
'@ 'Function return values must be integers'
Reject-C43 'call_argument' @'
fn consume(int value) {
    return value;
}
let buffer = sh_native_buffer_u8_read_only(16);
let result = consume(buffer);
'@ 'must be Integer'
Reject-C43 'unsupported_expression' @'
let buffer = sh_native_buffer_u8_read_only(16);
let value = buffer + 1;
'@ 'requires integer operands'
$largeLines = [System.Collections.Generic.List[string]]::new()
for ($i=0; $i -lt 256; $i++) { $largeLines.Add(("let buffer_{0} = sh_native_buffer_u8_read_only(4096);" -f $i)) }
Reject-C43 'frame_overflow' ($largeLines -join [Environment]::NewLine) '1 MiB'

$rawLogPath=Join-Path $build 'compiler-and-runtime-raw.log'
[IO.File]::WriteAllLines($rawLogPath,$script:RawLog.ToArray(),$utf8)
$evidence = [pscustomobject][ordered]@{
    schema='sharnou.a4c4-native-buffer-frame-integration-evidence.v1'
    source_commit=$sourceSha.ToLowerInvariant()
    result='PASS_NATIVE_BUFFER_FRAME_AND_DESCRIPTOR_EMISSION'
    positives=@($script:Positive.ToArray())
    negatives=@($script:Negative.ToArray())
    positive_count=$script:Positive.Count
    negative_count=$script:Negative.Count
    total_count=$script:Positive.Count+$script:Negative.Count
    failures=0
    executable_sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    native_buffer_sidecar_sha256=(Get-FileHash -LiteralPath ($exe+'.native-buffers.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath ($exe+'.nc3b3a.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256=(Get-FileHash -LiteralPath ($exe+'.unwindinfo.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_linkmap_sha256=(Get-FileHash -LiteralPath ($exe+'.unwind-linkmap.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    runtime_output=($runtimeOutput -join [Environment]::NewLine)
    raw_log_sha256=(Get-FileHash -LiteralPath $rawLogPath -Algorithm SHA256).Hash.ToLowerInvariant()
    positive_fixture_sha256=(Get-FileHash -LiteralPath $positiveFixture -Algorithm SHA256).Hash.ToLowerInvariant()
}
$evidencePath=Join-Path $build 'a4c4-native-buffer-frame-integration-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.4.3 result: {0} positive checks + {1} negative rejections = {2}, 0 failures." -f $script:Positive.Count,$script:Negative.Count,$evidence.total_count)
Write-Host "Evidence: $evidencePath"
Write-Host "Evidence SHA-256: $((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
