[CmdletBinding()]
param(
    [Parameter()][string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot),
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter()][string]$ReportPath=(Join-Path $RepositoryRoot 'Build/TRI-0.2B/b5-b6-struct-lowering-report.json'),
    [switch]$SkipGitHeadCheck
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$RepositoryRoot=[IO.Path]::GetFullPath($RepositoryRoot)
$compilerPath=Join-Path $RepositoryRoot 'Stage0/SharnouCompiler.ps1'
$pythonVerifier=Join-Path $RepositoryRoot 'Tools/Verify-Tri02bStructLowering.py'
$rawUnwindVerifier=Join-Path $RepositoryRoot 'Tools/Verify-A4C4RawPrologueUnwind.py'
$manifestPath=Join-Path $RepositoryRoot 'Manifests/Win64D3D11StructLayouts.v1.json'
$fixturePath=Join-Path $RepositoryRoot 'Tests/Fixtures/TRI-0.2B-Field-Stores.sharnou'
$expectedPath=Join-Path $RepositoryRoot 'Tests/Fixtures/TRI-0.2B-Field-Stores.expected.json'
foreach($required in @($compilerPath,$pythonVerifier,$rawUnwindVerifier,$manifestPath,$fixturePath,$expectedPath)){
    if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "B.5/B.6 required source is missing: $required"}
}
if(-not $SkipGitHeadCheck){
    $head=(& git -C $RepositoryRoot rev-parse HEAD).Trim().ToLowerInvariant()
    if($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha.ToLowerInvariant()){
        throw "B.5/B.6 exact-head mismatch: expected=$ExpectedHeadSha actual=$head"
    }
}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess){
    throw 'B.5/B.6 executable qualification requires a Win64 process and OS.'
}
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$python=(Get-Command python.exe -ErrorAction Stop).Source
$workRoot=Join-Path $RepositoryRoot 'Build/TRI-0.2B-B5B6'
if(Test-Path -LiteralPath $workRoot){Remove-Item -LiteralPath $workRoot -Recurse -Force}
New-Item -ItemType Directory -Path $workRoot -Force|Out-Null
$script:CompilerRuns=[Collections.Generic.List[object]]::new()
$script:NegativeCases=[Collections.Generic.List[object]]::new()

function Invoke-Stage0Compile {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$OutputPath
    )
    foreach($stale in @(Get-ChildItem -LiteralPath (Split-Path -Parent $OutputPath) -Filter ((Split-Path -Leaf $OutputPath)+'*') -File -ErrorAction SilentlyContinue)){
        Remove-Item -LiteralPath $stale.FullName -Force
    }
    $psi=[Diagnostics.ProcessStartInfo]::new()
    # Invoke Stage0 through a tiny same-process wrapper so terminating PowerShell
    # errors preserve InvocationInfo and ScriptStackTrace. The previous -File-only
    # child process reduced this to a one-line UInt64 conversion message, which was
    # insufficient to identify the exact failing emitter/metadata path.
    $wrapperPath=Join-Path $workRoot 'Invoke-Stage0WithDiagnosticStack.ps1'
    if(-not(Test-Path -LiteralPath $wrapperPath -PathType Leaf)){
        $wrapper=@'
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$CompilerPath,[Parameter(Mandatory=$true)][string]$SourcePath,[Parameter(Mandatory=$true)][string]$OutputPath)
$ErrorActionPreference='Stop'
try {
    & $CompilerPath -Source $SourcePath -Output $OutputPath
    if(-not $?) { exit 1 }
    exit 0
} catch {
    $record=$_
    [Console]::Error.WriteLine('STAGE0_EXCEPTION_RECORD_BEGIN')
    [Console]::Error.WriteLine(($record | Format-List * -Force | Out-String))
    [Console]::Error.WriteLine('STAGE0_SCRIPT_STACK_BEGIN')
    [Console]::Error.WriteLine([string]$record.ScriptStackTrace)
    [Console]::Error.WriteLine('STAGE0_EXCEPTION_RECORD_END')
    exit 1
}
'@
        [IO.File]::WriteAllText($wrapperPath,$wrapper,[Text.UTF8Encoding]::new($false))
    }
    $psi.FileName=$pwsh
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true
    $psi.RedirectStandardError=$true
    foreach($arg in @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$wrapperPath,'-CompilerPath',$compilerPath,'-SourcePath',$SourcePath,'-OutputPath',$OutputPath)){
        [void]$psi.ArgumentList.Add([string]$arg)
    }
    $psi.Environment['SHARNOU_EXACT_HEAD_SHA']=$ExpectedHeadSha.ToLowerInvariant()
    $process=[Diagnostics.Process]::new()
    $process.StartInfo=$psi
    if(-not $process.Start()){throw "Unable to start Stage0 for '$Name'."}
    $stdoutTask=$process.StandardOutput.ReadToEndAsync()
    $stderrTask=$process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $exitCode=[int]$process.ExitCode
    $stdout=$stdoutTask.GetAwaiter().GetResult()
    $stderr=$stderrTask.GetAwaiter().GetResult()
    $process.Dispose()
    $script:CompilerRuns.Add([pscustomobject]@{
        name=$Name;exit_code=$exitCode;stdout=$stdout;stderr=$stderr
        output_exists=(Test-Path -LiteralPath $OutputPath -PathType Leaf)
    })
    return [pscustomobject]@{exit_code=$exitCode;stdout=$stdout;stderr=$stderr}
}

function Add-NegativeCompileCase {
    param([string]$Name,[string]$SourceText)
    $source=Join-Path $workRoot ($Name+'.sharnou')
    $output=Join-Path $workRoot ($Name+'.exe')
    [IO.File]::WriteAllText($source,$SourceText,[Text.UTF8Encoding]::new($false))
    $run=Invoke-Stage0Compile -Name $Name -SourcePath $source -OutputPath $output
    if($run.exit_code -eq 0){throw "B.5 negative fixture '$Name' unexpectedly compiled."}
    if(Test-Path -LiteralPath $output -PathType Leaf){throw "B.5 negative fixture '$Name' emitted a PE despite semantic rejection."}
    foreach($suffix in @('.nc3b3a.json','.unwindinfo.bin','.unwindinfo.json','.unwind-linkmap.json')){
        if(Test-Path -LiteralPath ($output+$suffix)){throw "B.5 negative fixture '$Name' emitted compiler evidence $suffix."}
    }
    $detail=($run.stderr+[Environment]::NewLine+$run.stdout).Trim()
    $script:NegativeCases.Add([pscustomobject][ordered]@{
        case=$Name;expected='REJECT_BEFORE_PE';actual='REJECT_BEFORE_PE';exit_code=$run.exit_code
        diagnostic=if($detail.Length -gt 1000){$detail.Substring(0,1000)}else{$detail}
    })
}

$fixture=Get-Content -LiteralPath $expectedPath -Raw -Encoding UTF8|ConvertFrom-Json -AsHashtable -Depth 100
if($fixture.schema -cne 'sharnou.tri-0-2b-struct-lowering-fixture.v1' -or @($fixture.objects).Count -ne 14){
    throw 'B.5/B.6 positive fixture identity or object count is invalid.'
}
$positiveSourceHash=(Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
$expectedHash=(Get-FileHash -LiteralPath $expectedPath -Algorithm SHA256).Hash.ToLowerInvariant()
$imagePath=Join-Path $workRoot 'TRI-0.2B-Field-Stores.exe'
$runtimeBytesPath=Join-Path $workRoot 'TRI-0.2B-Field-Stores.runtime.bin'
$compile=Invoke-Stage0Compile -Name 'all_root_structs_nested_fields_and_all_rtv_union_arms' -SourcePath $fixturePath -OutputPath $imagePath
if($compile.exit_code -ne 0 -or -not(Test-Path -LiteralPath $imagePath -PathType Leaf)){
    throw ("B.5/B.6 positive Stage0 compile failed: exit={0}{1}{2}{1}{3}" -f $compile.exit_code,[Environment]::NewLine,$compile.stderr,$compile.stdout)
}
$ledgerPath=$imagePath+'.nc3b3a.json'
$unwindBinaryPath=$imagePath+'.unwindinfo.bin'
$unwindManifestPath=$imagePath+'.unwindinfo.json'
$unwindLinkMapPath=$imagePath+'.unwind-linkmap.json'
foreach($required in @($ledgerPath,$unwindBinaryPath,$unwindManifestPath,$unwindLinkMapPath)){
    if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "Positive NativeStruct PE sidecar is missing: $required"}
}
$ledger=Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8|ConvertFrom-Json -AsHashtable -Depth 100
if($ledger.source_commit -cne $ExpectedHeadSha.ToLowerInvariant() -or $ledger.image_kind -cne 'Executable'){
    throw 'NativeStruct ownership ledger is not bound to the exact executable candidate.'
}
$structOwners=@($ledger.functions|Where-Object { @($_.native_struct_local_objects).Count -gt 0 })
if($structOwners.Count -ne 1 -or @($structOwners[0].native_struct_local_objects).Count -ne 14){
    throw 'NativeStruct ownership ledger does not contain the fourteen positive fixture stack objects in one entry frame.'
}
if($null -eq $structOwners[0].native_struct_address_events){
    throw 'Compiler omitted NativeStructRef local-address machine-code evidence.'
}

# Preserve stdout as raw bytes. Do not route binary output through PowerShell's
# text pipeline or encoding conversions.
$runInfo=[Diagnostics.ProcessStartInfo]::new()
$runInfo.FileName=$imagePath
$runInfo.UseShellExecute=$false
$runInfo.CreateNoWindow=$true
$runInfo.RedirectStandardOutput=$true
$runInfo.RedirectStandardError=$true
$runtime=[Diagnostics.Process]::new()
$runtime.StartInfo=$runInfo
if(-not $runtime.Start()){throw 'Unable to start generated NativeStruct executable.'}
$stderrTask=$runtime.StandardError.ReadToEndAsync()
$runtimeOutput=[IO.File]::Create($runtimeBytesPath)
try{$runtime.StandardOutput.BaseStream.CopyTo($runtimeOutput);$runtimeOutput.Flush()}finally{$runtimeOutput.Dispose()}
$runtime.WaitForExit()
$runtimeExit=[int]$runtime.ExitCode
$runtimeStderr=$stderrTask.GetAwaiter().GetResult()
$runtime.Dispose()
if($runtimeExit -ne 0){throw "Generated NativeStruct executable failed: exit=$runtimeExit; stderr=$runtimeStderr"}
$runtimeByteCount=[long](Get-Item -LiteralPath $runtimeBytesPath).Length
$manifest=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json -AsHashtable -Depth 100
$layoutSizes=@{}
foreach($layout in $manifest.layouts){$layoutSizes[[string]$layout.name]=[int]$layout.sizeBytes}
$expectedByteCount=[long]0
foreach($item in $fixture.objects){
    if(-not $layoutSizes.ContainsKey([string]$item.type)){throw "Fixture references unknown root layout $($item.type)"}
    $expectedByteCount += $layoutSizes[[string]$item.type]
}
if($runtimeByteCount -ne $expectedByteCount){
    throw "Runtime dump byte count differs from independently sized object list: expected=$expectedByteCount actual=$runtimeByteCount"
}

$b6ReportPath=Join-Path $workRoot 'struct-lowering-report.json'
& $python $pythonVerifier --image $imagePath --ledger $ledgerPath --manifest $manifestPath --fixture $expectedPath --runtime-bytes $runtimeBytesPath --expected-source-sha $ExpectedHeadSha --out $b6ReportPath
$pythonExit=[int]$LASTEXITCODE
if($pythonExit -ne 0){throw "Independent TRI-0.2B raw .text/memory verifier failed (exit=$pythonExit)."}
$b6=Get-Content -LiteralPath $b6ReportPath -Raw -Encoding UTF8|ConvertFrom-Json -Depth 100
if($b6.result -cne 'PASS_TRI_0_2B_B5_B6_NATIVE_STRUCT_LOWERING' -or
   $b6.candidate_commit -cne $ExpectedHeadSha.ToLowerInvariant() -or
   $b6.generated_pe_image -ne $true -or $b6.native_runtime_executed -ne $true -or
   $b6.object_count -ne 14 -or $b6.root_structure_count -ne 7 -or
   $b6.rtv_outer_union_arms_covered -ne 8 -or $b6.typed_field_store_count -ne 68 -or
   $b6.native_struct_ref_address_count -ne 14 -or $b6.runtime_bytes_observed -ne $expectedByteCount -or
   $b6.typed_dword_store_count -ne 65 -or $b6.typed_qword_store_count -ne 3 -or
   $b6.zero_init_dword_store_count -ne 79 -or $b6.dword_immediates_verified -ne 65 -or
   $b6.signed_int32_field_count -ne 1 -or $b6.unsigned_uint32_high_range_field_count -ne 1 -or
   $b6.native_d3d11_invoked -ne $false -or $b6.com_dispatch_executed -ne $false){
    throw 'Independent TRI-0.2B B.5/B.6 verification report failed its exact qualification boundary.'
}

# This independent R2.2 decoder re-derives .pdata/.xdata unwind operations
# from raw PE bytes and matches them against emitted prologue instructions.
$unwindReportPath=Join-Path $workRoot 'raw-prologue-unwind-report.json'
& $python $rawUnwindVerifier --image $imagePath --out $unwindReportPath --expected-source-sha $ExpectedHeadSha --self-test --unwind-sidecar $unwindManifestPath --linkmap-sidecar $unwindLinkMapPath
$unwindExit=[int]$LASTEXITCODE
if($unwindExit -ne 0){throw "Independent raw PE prologue/unwind verifier failed (exit=$unwindExit)."}
$unwind=Get-Content -LiteralPath $unwindReportPath -Raw -Encoding UTF8|ConvertFrom-Json -Depth 100
if($unwind.schema -cne 'sharnou.r2-2-prologue-unwind-evidence.v1' -or
   @($unwind.images).Count -ne 1 -or
   $unwind.images[0].all_operations_match -ne $true -or
   $unwind.images[0].exception_directory.record_count -lt 1 -or
   @($unwind.raw_mutation_rejections).Count -lt 1 -or
   $unwind.sidecar_co_mutation.raw_report_unchanged -ne $true){
    throw 'Independent .pdata/.xdata and raw-prologue correspondence report is incomplete.'
}

$negativeFixtures=@(
    @{name='unknown_native_struct_field';source='let value = NativeStruct<D3D11_BUFFER_DESC>(); value.NotAField = 1;'},
    @{name='unknown_nested_sample_desc_field';source='let value = NativeStruct<D3D11_TEXTURE2D_DESC>(); value.SampleDesc.NotAField = 1;'},
    @{name='conflicting_rtv_union_arms';source='let value = NativeStruct<D3D11_RENDER_TARGET_VIEW_DESC>(); value.Texture2D.MipSlice = 1; value.Texture3D.MipSlice = 2;'},
    @{name='conflicting_nested_buffer_union_arms';source='let value = NativeStruct<D3D11_RENDER_TARGET_VIEW_DESC>(); value.Buffer.FirstElement = 1; value.Buffer.ElementOffset = 2;'},
    @{name='pointer_field_rejects_integer';source='let value = NativeStruct<D3D11_SUBRESOURCE_DATA>(); value.pSysMem = 7;'},
    @{name='unsigned_uint_field_rejects_negative_constant';source='let value = NativeStruct<D3D11_BUFFER_DESC>(); value.ByteWidth = -1;'},
    @{name='unsigned_uint_field_rejects_overflow_constant';source='let value = NativeStruct<D3D11_BUFFER_DESC>(); value.ByteWidth = 4294967296;'},
    @{name='float_field_rejects_integer';source='let value = NativeStruct<D3D11_VIEWPORT>(); value.Width = 720;'},
    @{name='native_struct_by_value_parameter';source='fn bad(D3D11_BUFFER_DESC value) { return 0; }'},
    @{name='native_struct_constructor_by_value_parameter';source='fn bad(NativeStruct<D3D11_BUFFER_DESC> value) { return 0; }'},
    @{name='native_struct_local_copy';source='let value = NativeStruct<D3D11_BUFFER_DESC>(); let copied = value;'},
    @{name='native_struct_by_value_return';source='fn bad() { let value = NativeStruct<D3D11_BUFFER_DESC>(); return value; }'}
)
foreach($case in $negativeFixtures){Add-NegativeCompileCase -Name $case.name -SourceText $case.source}
if($script:NegativeCases.Count -ne $negativeFixtures.Count){throw 'B.5 negative compile matrix count mismatch.'}

$report=[pscustomobject][ordered]@{
    schema='sharnou.compiler.tri-0-2b-b5-b6-test-report.v1'
    candidate_commit=$ExpectedHeadSha.ToLowerInvariant()
    result='PASS_TRI_0_2B_B5_B6_NATIVE_STRUCT_LOWERING'
    positive_cases=1
    negative_case_count=$script:NegativeCases.Count
    total_cases=1+$script:NegativeCases.Count
    generated_pe_image=$true
    native_runtime_executed=$true
    native_d3d11_invoked=$false
    com_dispatch_executed=$false
    gpu_readback_executed=$false
    root_struct_count=7
    rtv_union_arms=8
    native_struct_object_count=14
    typed_field_store_count=[int]$b6.typed_field_store_count
    typed_dword_store_count=[int]$b6.typed_dword_store_count
    typed_qword_store_count=[int]$b6.typed_qword_store_count
    dword_immediates_verified=[int]$b6.dword_immediates_verified
    signed_int32_field_count=[int]$b6.signed_int32_field_count
    unsigned_uint32_high_range_field_count=[int]$b6.unsigned_uint32_high_range_field_count
    native_struct_zero_init_dword_count=[int]$b6.zero_init_dword_store_count
    native_struct_ref_address_count=[int]$b6.native_struct_ref_address_count
    runtime_dump_bytes=[long]$runtimeByteCount
    runtime_dump_sha256=(Get-FileHash -LiteralPath $runtimeBytesPath -Algorithm SHA256).Hash.ToLowerInvariant()
    expected_fixture_sha256=$expectedHash
    positive_source_sha256=$positiveSourceHash
    image_sha256=(Get-FileHash -LiteralPath $imagePath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ledgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    independent_raw_text_verifier='Tools/Verify-Tri02bStructLowering.py'
    independent_unwind_verifier='Tools/Verify-A4C4RawPrologueUnwind.py'
    unwind_result='PASS_RAW_PE_PROLOGUE_UNWIND_CORRESPONDENCE'
    unwind_runtime_function_count=[int]$unwind.images[0].exception_directory.record_count
    compiler_runs=@($script:CompilerRuns.ToArray())
    negative_case_results=@($script:NegativeCases.ToArray())
    evidence_files=@(
        [pscustomobject]@{path='TRI-0.2B-Field-Stores.exe';sha256=(Get-FileHash -LiteralPath $imagePath -Algorithm SHA256).Hash.ToLowerInvariant()},
        [pscustomobject]@{path='TRI-0.2B-Field-Stores.runtime.bin';sha256=(Get-FileHash -LiteralPath $runtimeBytesPath -Algorithm SHA256).Hash.ToLowerInvariant()},
        [pscustomobject]@{path='TRI-0.2B-Field-Stores.exe.nc3b3a.json';sha256=(Get-FileHash -LiteralPath $ledgerPath -Algorithm SHA256).Hash.ToLowerInvariant()},
        [pscustomobject]@{path='raw-prologue-unwind-report.json';sha256=(Get-FileHash -LiteralPath $unwindReportPath -Algorithm SHA256).Hash.ToLowerInvariant()}
    )
}
$parent=Split-Path -Parent $ReportPath
New-Item -ItemType Directory -Path $parent -Force|Out-Null
[IO.File]::WriteAllText($ReportPath,($report|ConvertTo-Json -Depth 100),[Text.UTF8Encoding]::new($false))
$report|ConvertTo-Json -Depth 5
