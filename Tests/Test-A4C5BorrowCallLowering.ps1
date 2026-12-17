[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\Verify-A4C5BorrowCallLowering.py'
$manifest=Join-Path $root 'Manifests\Win64NativeMemoryBorrowSignatures.v1.json'
$fixtureRoot=Join-Path $PSScriptRoot 'A4C5.2'
$build=Join-Path $root 'Build\A4C5.3-BorrowCallLowering'
$sourceSha=[string]$env:EXPECTED_SOURCE_SHA
if($sourceSha -notmatch '^[a-fA-F0-9]{40}$'){throw 'EXPECTED_SOURCE_SHA must be the exact 40-character tested commit.'}
foreach($p in @($compiler,$verifier,$manifest)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Missing C5.3 input: $p"}}
$python=(Get-Command python.exe -ErrorAction Stop).Source
$env:SHARNOU_EXACT_HEAD_SHA=$sourceSha
New-Item -ItemType Directory -Path $build -Force|Out-Null
$utf8=[Text.UTF8Encoding]::new($false)
$rows=[Collections.Generic.List[object]]::new()
$raw=[Collections.Generic.List[string]]::new()
$cases=@(
    [pscustomobject]@{File='positive_read_u8_span.sharnou';Symbol='SharnouProbeReadU8Span';Abi=2;Stack=0;Frame=0x20;Return='bounded_byte_count'},
    [pscustomobject]@{File='positive_write_u8_span.sharnou';Symbol='SharnouProbeWriteU8Span';Abi=2;Stack=0;Frame=0x20;Return='bounded_byte_count'},
    [pscustomobject]@{File='positive_transform_i32_span.sharnou';Symbol='SharnouProbeTransformI32Span';Abi=2;Stack=0;Frame=0x20;Return='bounded_byte_count'},
    [pscustomobject]@{File='positive_copy_u8_pair.sharnou';Symbol='SharnouProbeCopyU8Pair';Abi=4;Stack=0;Frame=0x20;Return='bounded_byte_count'},
    [pscustomobject]@{File='positive_merge_three_buffers.sharnou';Symbol='SharnouProbeMergeThreeBuffers';Abi=6;Stack=2;Frame=0x30;Return='bounded_byte_count'},
    [pscustomobject]@{File='positive_read_u8_single.sharnou';Symbol='SharnouProbeReadU8Single';Abi=1;Stack=0;Frame=0x20;Return='unbounded_scalar_value'},
    [pscustomobject]@{File='positive_read_write_i32_single.sharnou';Symbol='SharnouProbeReadWriteI32Single';Abi=1;Stack=0;Frame=0x20;Return='unbounded_scalar_value'}
)
function Assert-C53([bool]$Condition,[string]$Message){if(-not $Condition){throw "C5.3 assertion failed: $Message"};Write-Host "PASS: $Message"}
foreach($case in $cases){
    $fixture=Join-Path $fixtureRoot $case.File
    if(-not(Test-Path -LiteralPath $fixture -PathType Leaf)){throw "Missing C5.3 source fixture: $($case.File)"}
    $name=[IO.Path]::GetFileNameWithoutExtension($case.File)
    $exe=Join-Path $build ($name+'.exe')
    $sidecar=$exe+'.c5-borrow-calls.json'
    $reportPath=Join-Path $build ($name+'.independent-lowering-report.json')
    foreach($stale in @($exe,$sidecar,$reportPath,$exe+'.nc3b3a.json',$exe+'.unwindinfo.bin',$exe+'.unwindinfo.json',$exe+'.unwind-linkmap.json')){
        if(Test-Path -LiteralPath $stale){Remove-Item -LiteralPath $stale -Force}
    }
    $compileLog=Join-Path $build ($name+'.compile.log')
    $compileError=$null
    try{& $compiler -Source $fixture -Output $exe *> $compileLog}catch{$compileError=[string]$_.Exception.Message}
    $compileSucceeded=($null -eq $compileError -and (Test-Path -LiteralPath $exe -PathType Leaf))
    if(-not $compileSucceeded){
        $tail=if(Test-Path -LiteralPath $compileLog){Get-Content -LiteralPath $compileLog -Raw -Encoding UTF8}else{''}
        throw ("C5.3 source fixture failed to link a PE: "+$case.File+[Environment]::NewLine+$compileError+[Environment]::NewLine+$tail)
    }
    Assert-C53 (Test-Path -LiteralPath $sidecar -PathType Leaf) "$($case.Symbol) compiler emits final .c5-borrow-calls.json"
    $callSidecar=Get-Content -LiteralPath $sidecar -Raw -Encoding UTF8|ConvertFrom-Json
    Assert-C53 ($callSidecar.source_commit -ceq $sourceSha.ToLowerInvariant() -and $callSidecar.schema -ceq 'sharnou.compiler.native-memory-borrow-call-lowering.v1') "$($case.Symbol) callsite sidecar is bound to exact source head"
    Assert-C53 ([int]$callSidecar.import_count -eq 36 -and @($callSidecar.imports).Count -eq 7) "$($case.Symbol) sidecar records 29 baseline + seven exact probe imports"
    Assert-C53 ([bool]$callSidecar.executable_import_activation -and [bool]$callSidecar.machine_code_lowering -and -not [bool]$callSidecar.native_probe_runtime_executed -and -not [bool]$callSidecar.probe_dll_pe_emitted) "$($case.Symbol) import/codegen boundary remains static-only"
    Assert-C53 (@($callSidecar.calls).Count -eq 1 -and [string]$callSidecar.calls[0].symbol -ceq $case.Symbol) "$($case.Symbol) one validated source call lowers to the exact import symbol"
    $independentLog=Join-Path $build ($name+'.independent-verifier.log')
    & $python $verifier --image $exe --sidecar $sidecar --manifest $manifest --expected-head $sourceSha --report $reportPath *> $independentLog
    $verifyExit=$LASTEXITCODE
    if($verifyExit -ne 0){
        $detail=Get-Content -LiteralPath $independentLog -Raw -Encoding UTF8
        throw ("Independent C5.3 raw-PE verification failed for "+$case.File+[Environment]::NewLine+$detail)
    }
    if(-not(Test-Path -LiteralPath $reportPath -PathType Leaf)){throw "Independent verifier did not produce a report for $($case.File)."}
    $report=Get-Content -LiteralPath $reportPath -Raw -Encoding UTF8|ConvertFrom-Json
    Assert-C53 ($report.result -ceq 'PASS_A4C5_BORROW_LOWERING' -and $report.candidate_sha -ceq $sourceSha.ToLowerInvariant()) "$($case.Symbol) raw .text and PE import binary independently verify"
    Assert-C53 ([string]$report.symbol -ceq $case.Symbol -and [int]$report.callsite_count -eq 1) "$($case.Symbol) independent verifier identifies the exact callsite"
    Assert-C53 ([int]$report.abi_argument_count -eq $case.Abi -and [int]$report.stack_argument_count -eq $case.Stack -and [int]$report.frame_size -eq $case.Frame) "$($case.Symbol) uses the correct expanded Microsoft x64 placement"
    Assert-C53 ([string]$report.return_check_kind -ceq $case.Return) "$($case.Symbol) emitted its registered DWORD return validation shape"
    if($case.Symbol -ceq 'SharnouProbeMergeThreeBuffers'){
        Assert-C53 ([int]$report.stack_argument_count -eq 2 -and [int]$report.shadow_space_bytes -eq 32 -and [int]$report.frame_size -eq 0x30) 'three-buffer call lowers four register slots plus [RSP+0x20]/[RSP+0x28] with aligned 0x30-byte outgoing frame'
    }
    $rows.Add([pscustomobject][ordered]@{
        fixture=$case.File
        symbol=$case.Symbol
        executable_sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
        callsite_sidecar_sha256=(Get-FileHash -LiteralPath $sidecar -Algorithm SHA256).Hash.ToLowerInvariant()
        independent_report_sha256=(Get-FileHash -LiteralPath $reportPath -Algorithm SHA256).Hash.ToLowerInvariant()
        abi_argument_count=[int]$report.abi_argument_count
        stack_argument_count=[int]$report.stack_argument_count
        frame_size=[int]$report.frame_size
        return_check_kind=[string]$report.return_check_kind
        executable_runtime_executed=$false
    })
    $raw.Add("=== $($case.File) ===")
    $raw.Add((Get-Content -LiteralPath $compileLog -Raw -Encoding UTF8))
    $raw.Add((Get-Content -LiteralPath $independentLog -Raw -Encoding UTF8))
}
$rawPath=Join-Path $build 'c5-3-raw-logs.txt'
[IO.File]::WriteAllLines($rawPath,$raw.ToArray(),$utf8)
$evidence=[pscustomobject][ordered]@{
    schema='sharnou.a4c5-3.win64-borrow-call-lowering-evidence.v1'
    candidate_sha=$sourceSha.ToLowerInvariant()
    c5_2_accepted_base='462e46d5aa5d3877ad3982fc90e3bf246f852ed6'
    result='PASS_WIN64_BORROW_CALL_LOWERING_STATIC'
    signature_count=7
    positive_source_image_count=$rows.Count
    independently_verified_callsite_count=$rows.Count
    c5_probe_import_count=7
    total_import_count=36
    baseline_import_count=29
    all_seven_symbols_exercised=(@($rows | Select-Object -ExpandProperty symbol -Unique).Count -eq 7)
    raw_pe_import_table_verified=$true
    raw_text_callsite_verified=$true
    win64_call_plan_verified=$true
    return_bound_guards_verified=$true
    native_probe_runtime_executed=$false
    probe_dll_pe_emitted=$false
    executable_count=0
    generated_pe_count=$rows.Count
    source_images=@($rows.ToArray())
    raw_log_sha256=(Get-FileHash -LiteralPath $rawPath -Algorithm SHA256).Hash.ToLowerInvariant()
}
$evidencePath=Join-Path $build 'c5-3-borrow-call-lowering-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 32),$utf8)
Write-Host ("C5.3 static lowering: {0} source fixtures, {1} independently verified callsites, 0 executables run." -f $rows.Count,$rows.Count)
Write-Host "Evidence: $evidencePath"
Write-Host "Evidence SHA-256: $((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
