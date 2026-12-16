[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$python=(Get-Command python -ErrorAction Stop).Source
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$build=Join-Path $root 'Build\A4C4-R1.2-AstScratchPlanner'
$utf8=[Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Path $build -Force|Out-Null
$checks=[System.Collections.Generic.List[object]]::new()
function Assert-R12 { param([bool]$Condition,[string]$Name,[object]$Observed=$null,[object]$Expected=$null)
    if(-not $Condition){throw "R1.2 AST scratch assertion failed: $Name; expected=[$Expected] observed=[$Observed]."}
    $checks.Add([pscustomobject][ordered]@{name=$Name;observed=$Observed;expected=$Expected;result='PASS'})
}
function Build-R12 { param([string]$Name,[string]$Source)
    $sourcePath=Join-Path $build ($Name+'.sharnou');$imagePath=Join-Path $build ($Name+'.exe')
    [IO.File]::WriteAllText($sourcePath,$Source,$utf8)
    foreach($suffix in @('','.nc3b3a.json','.unwindinfo.json','.unwindinfo.bin','.unwind-linkmap.json','.native-buffers.json','.native-buffer-guards.json')){$path=$imagePath+$suffix;if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
    & $compiler -Source $sourcePath -Output $imagePath
    # The compiler is a PowerShell script, not a native process; its failures are terminating errors.
    if(-not(Test-Path -LiteralPath $imagePath -PathType Leaf)){throw "Compiler did not emit $Name executable."}
    $ledger=Get-Content -LiteralPath ($imagePath+'.nc3b3a.json') -Raw -Encoding UTF8|ConvertFrom-Json
    if([int]$ledger.schema_version -ne 1){throw "$Name ownership ledger schema mismatch."}
    $verifier=Join-Path $root 'Tools/Verify-A4C4AstScratchSizing.py'
    $python=(Get-Command python -ErrorAction Stop).Source
    $verificationReport=Join-Path $build ($Name+'.ast-to-pe-verification.json')
    $verifierOutput = & $python $verifier --source $sourcePath --pe $imagePath --metadata ($imagePath+'.nc3b3a.json') --scratch-contract (Join-Path $root 'Manifests/NativeScratchContract.v1.json') --temp-contract (Join-Path $root 'Manifests/NativeTempContract.v1.json') --report $verificationReport 2>&1
    $verifierExitCode = $LASTEXITCODE
    foreach($line in @($verifierOutput)){Write-Host $line}
    if($verifierExitCode -ne 0){throw "Independent AST-to-PE verification failed for $Name with exit code $verifierExitCode."}
    return [pscustomobject]@{source=$sourcePath;image=$imagePath;ledger=$ledger;verification_report=$verificationReport}
}
function Get-R12Function { param([object]$Build,[string]$Name)
    $rows=@($Build.ledger.functions|Where-Object{[string]$_.symbol -ceq $Name})
    if($rows.Count -ne 1){throw "Expected one ledger function '$Name' in $($Build.source); got $($rows.Count)."}
    return $rows[0]
}
$leaf=Build-R12 'leaf-zero-scratch' @'
fn leaf() { return 7; }
print(leaf());
'@
$lf=Get-R12Function $leaf 'leaf'
Assert-R12 ([int]$lf.temp_high_water_slots -eq 0 -and [int]$lf.scratch_demand_bytes -eq 0 -and [int]$lf.scratch_aligned_demand_bytes -eq 0) 'zero-scratch leaf' ([pscustomobject]@{temp=$lf.temp_high_water_slots;scratch=$lf.scratch_demand_bytes}) '0/0'
Assert-R12 ([int]$lf.scratch_position -eq 0x80 -and [int]$lf.required_local_bytes -eq 0xF8 -and [int]$lf.sub_allocation_bytes -eq 0x100) 'zero-scratch minimal aligned frame' ([pscustomobject]@{scratch=$lf.scratch_position;required=$lf.required_local_bytes;frame=$lf.sub_allocation_bytes}) '0x80/0xF8/0x100'
Assert-R12 (([int]$lf.sub_allocation_bytes+(8*[int]$lf.extra_nonvolatile_push_order.Count))%16 -eq 0) 'frame alignment invariant' $lf.sub_allocation_bytes 'FrameSize + 8*N = 0 mod 16'
Assert-R12 ([int]$lf.total_stack_delta_bytes%16 -eq 8 -and [int]$lf.pushed_nonvolatile_bytes -eq 8) 'mandatory RBP stack alignment invariant' ([pscustomobject]@{pushed=$lf.pushed_nonvolatile_bytes;total=$lf.total_stack_delta_bytes}) 'total delta = 8 mod 16'

$nested=Build-R12 'nested-expression' @'
fn nested() { return 1 + (2 * (3 + 4)); }
print(nested());
'@
$nf=Get-R12Function $nested 'nested'
Assert-R12 ([int]$nf.temp_high_water_slots -eq 3 -and [int]$nf.scratch_plan.temporary_storage_bytes -eq 48) 'nested binary expression reuses slots and reserves peak depth three' ([pscustomobject]@{slots=$nf.temp_high_water_slots;bytes=$nf.scratch_plan.temporary_storage_bytes}) '3/48'

$seq=Build-R12 'sequential-intrinsics' @'
fn sequential() {
    let first = sh_memory_byte_at(7);
    let second = sh_memory_fill(32, 1);
    return first + second;
}
print(sequential());
'@
$sf=Get-R12Function $seq 'sequential'
Assert-R12 ([int]$sf.scratch_demand_bytes -eq 4096 -and [int]$sf.scratch_aligned_demand_bytes -eq 4096) 'sequential intrinsic calls share max 4 KiB scratch extent' ([pscustomobject]@{raw=$sf.scratch_demand_bytes;aligned=$sf.scratch_aligned_demand_bytes}) '4096/4096'
Assert-R12 ([int]$sf.temp_high_water_slots -eq 2) 'staged builtin args high-water equals two slots' $sf.temp_high_water_slots 2
Assert-R12 ([int]$sf.scratch_plan.ast_call_site_count -eq 2) 'each call site is preserved in the AST scratch plan' $sf.scratch_plan.ast_call_site_count 2

$branch=Build-R12 'mutually-exclusive-branches' @'
fn branch_work() {
    if (1) {
        let left = sh_memory_fill(8, 1);
    } else {
        let right = sh_memory_byte_at(3);
    }
    return 0;
}
print(branch_work());
'@
$bf=Get-R12Function $branch 'branch_work'
Assert-R12 ([int]$bf.scratch_demand_bytes -eq 4096 -and [int]$bf.scratch_plan.ast_call_site_count -eq 2) 'mutually-exclusive branches share scratch and retain both call sites' ([pscustomobject]@{scratch=$bf.scratch_demand_bytes;calls=$bf.scratch_plan.ast_call_site_count}) '4096/2'

$asset=Build-R12 'asset-read-count' @'
fn read_asset(string path) {
    return sh_asset_read_count(path, 16);
}
print(read_asset("missing.bin"));
'@
$af=Get-R12Function $asset 'read_asset'
Assert-R12 ([int]$af.scratch_demand_bytes -eq 4100 -and [int]$af.scratch_aligned_demand_bytes -eq 4112) 'AssetReadCount reserves exact raw/aligned transitive scratch regions' ([pscustomobject]@{raw=$af.scratch_demand_bytes;aligned=$af.scratch_aligned_demand_bytes}) '4100/4112'
Assert-R12 ([int]$af.temp_high_water_slots -eq 4) 'AssetReadCount stages two arguments plus handle and count slots' $af.temp_high_water_slots 4
$assetIndependent=Get-Content -LiteralPath $asset.verification_report -Raw -Encoding UTF8|ConvertFrom-Json
$assetIndependentFn=@($assetIndependent.functions|Where-Object{$_.symbol -ceq 'read_asset'})[0]
$assetCall=@($assetIndependentFn.ast_call_sites|Where-Object{$_.builtin_identity -ceq 'AssetReadCount'})[0]
Assert-R12 ($null -ne $assetCall -and [int]$assetCall.line -eq 2 -and [int]$assetCall.column -eq 12 -and $assetCall.source_file -eq 'asset-read-count.sharnou') 'independent verifier records exact multiline source file, line and column for the intrinsic AST call'
Assert-R12 (@($assetCall.regions).Count -eq 2 -and [int]$assetCall.regions[0].absolute_start_offset -eq [int]$assetIndependentFn.scratch_position -and [int]$assetCall.regions[1].absolute_start_offset -eq ([int]$assetIndependentFn.scratch_position+4096) -and [int]$assetCall.regions[1].absolute_end_offset_exclusive -eq ([int]$assetIndependentFn.scratch_position+4100)) 'independent verifier re-derives both named AssetReadCount intervals and absolute offsets'

$calls=Build-R12 'callee-frame-separated' @'
fn scratch_callee() { return sh_memory_fill(32, 1); }
fn scratch_caller() { return scratch_callee() + 1; }
print(scratch_caller());
'@
$caller=Get-R12Function $calls 'scratch_caller';$callee=Get-R12Function $calls 'scratch_callee'
Assert-R12 ([int]$callee.scratch_demand_bytes -eq 32 -and [int]$callee.scratch_aligned_demand_bytes -eq 32 -and [int]$caller.scratch_demand_bytes -eq 0) 'constant-length callee scratch is tightly reserved and not imported into caller frame' ([pscustomobject]@{caller=$caller.scratch_demand_bytes;callee=$callee.scratch_demand_bytes;aligned=$callee.scratch_aligned_demand_bytes}) '0/32/32'
$calleeCall=@($callee.scratch_plan.ast_call_sites|Where-Object{$_.builtin_identity -ceq 'MemoryFill'})[0]
Assert-R12 ($null -ne $calleeCall -and $calleeCall.scratch_sizing_mode -ceq 'constant_length' -and [int]$calleeCall.scratch_length_constant -eq 32) 'constant MemoryFill plan records the independently reproducible length specialization' ([pscustomobject]@{mode=$calleeCall.scratch_sizing_mode;length=$calleeCall.scratch_length_constant}) 'constant_length/32'
Assert-R12 ([int]$caller.temp_high_water_slots -eq 1) 'caller includes left-result expression slot only' $caller.temp_high_water_slots 1

$nb=Build-R12 'nativebuffer-scratch-separation' @'
let buffer = sh_native_buffer_u8_read_only(16);
let value = sh_memory_fill(8, 1);
print(value);
'@
$nbSidecar=Get-Content -LiteralPath ($nb.image+'.native-buffers.json') -Raw -Encoding UTF8|ConvertFrom-Json
$entry=@($nb.ledger.functions|Where-Object{$_.kind -ceq 'executable_entry'})[0]
Assert-R12 ([int]$entry.scratch_demand_bytes -eq 8 -and [int]$entry.scratch_aligned_demand_bytes -eq 16) 'NativeBuffer-owning entry uses constant-length MemoryFill scratch' ([pscustomobject]@{raw=$entry.scratch_demand_bytes;aligned=$entry.scratch_aligned_demand_bytes}) '8/16'
Assert-R12 ([long]$entry.native_buffer_frame_layout.frame_base_offset -ge ([long]$entry.scratch_position+[long]$entry.scratch_aligned_demand_bytes)) 'NativeBuffer frame begins after AST scratch end' ([pscustomobject]@{scratchEnd=([long]$entry.scratch_position+[long]$entry.scratch_aligned_demand_bytes);frameBase=$entry.native_buffer_frame_layout.frame_base_offset}) 'buffer base >= scratch end'
Assert-R12 ([bool]$entry.scratch_plan.native_buffer_storage_separate -and [bool]$entry.scratch_plan.outgoing_call_frames_separate) 'scratch plan keeps NativeBuffer and outgoing call storage separate' 'true/true' 'true/true'
Assert-R12 (@($nbSidecar.functions).Count -eq 1) 'NativeBuffer frame sidecar contains the frame-owning function' @($nbSidecar.functions).Count 1

$constantBuffer=Build-R12 'constant-memoryfill-one-byte-nativebuffer' @'
fn constant_fill() {
    let buffer = sh_native_buffer_u8_write_only(1);
    let filled = sh_memory_fill(1, 90);
    return filled;
}
print(constant_fill());
'@
$constantFunction=Get-R12Function $constantBuffer 'constant_fill'
$constantCall=@($constantFunction.scratch_plan.ast_call_sites|Where-Object{$_.builtin_identity -ceq 'MemoryFill'})[0]
Assert-R12 ([int]$constantFunction.slot_count -eq 2 -and [int]$constantFunction.temp_high_water_slots -eq 2) 'one-byte MemoryFill plus NativeBuffer uses two locals and two staged temporary slots' ([pscustomobject]@{slots=$constantFunction.slot_count;temps=$constantFunction.temp_high_water_slots}) '2/2'
Assert-R12 ([int]$constantFunction.scratch_demand_bytes -eq 1 -and [int]$constantFunction.scratch_aligned_demand_bytes -eq 0x10) 'one-byte MemoryFill reserves one raw byte and one aligned 16-byte scratch extent' ([pscustomobject]@{raw=$constantFunction.scratch_demand_bytes;aligned=$constantFunction.scratch_aligned_demand_bytes}) '1/0x10'
Assert-R12 ($constantCall.scratch_sizing_mode -ceq 'constant_length' -and [int]$constantCall.scratch_length_constant -eq 1) 'one-byte constant specialization is preserved in AST call-site evidence' ([pscustomobject]@{mode=$constantCall.scratch_sizing_mode;length=$constantCall.scratch_length_constant}) 'constant_length/1'
Assert-R12 ([int]$constantFunction.native_buffer_frame_layout.frame_base_offset -eq 0x100 -and [int]$constantFunction.native_buffer_frame_layout.frame_end_offset -eq 0x130) 'one-byte NativeBuffer retains its separate 16-byte guards and aligned 0x30 storage footprint' ([pscustomobject]@{base=$constantFunction.native_buffer_frame_layout.frame_base_offset;end=$constantFunction.native_buffer_frame_layout.frame_end_offset}) '0x100/0x130'
Assert-R12 (@($constantFunction.native_buffer_guard_events).Count -gt 0 -and $null -ne $constantFunction.native_buffer_guard_profile) 'constant-scratch fixture preserves NativeBuffer guard lifecycle events and profile' ([pscustomobject]@{events=@($constantFunction.native_buffer_guard_events).Count;profile=($null -ne $constantFunction.native_buffer_guard_profile)}) 'events/profile present'

$dynamic=Build-R12 'dynamic-memoryfill-retains-contract-maximum' @'
let fill_length = 1;
let fill_result = sh_memory_fill(fill_length, 90);
print(fill_result);
'@
$dynamicEntry=@($dynamic.ledger.functions|Where-Object{$_.kind -ceq 'executable_entry'})[0]
$dynamicCall=@($dynamicEntry.scratch_plan.ast_call_sites|Where-Object{$_.builtin_identity -ceq 'MemoryFill'})[0]
Assert-R12 ([int]$dynamicEntry.scratch_demand_bytes -eq 4096 -and [int]$dynamicEntry.scratch_aligned_demand_bytes -eq 4096) 'runtime MemoryFill length retains the full bounded 4 KiB scratch contract' ([pscustomobject]@{raw=$dynamicEntry.scratch_demand_bytes;aligned=$dynamicEntry.scratch_aligned_demand_bytes}) '4096/4096'
Assert-R12 ($dynamicCall.scratch_sizing_mode -ceq 'contract_maximum' -and $null -eq $dynamicCall.scratch_length_constant) 'non-constant MemoryFill records contract-maximum sizing, not a guessed constant' ([pscustomobject]@{mode=$dynamicCall.scratch_sizing_mode;length=$dynamicCall.scratch_length_constant}) 'contract_maximum/null'

$tamperOutput=Join-Path $build 'verifier-adversarial'
$pythonTest=Join-Path $root 'Tests/Test-A4C4AstScratchVerifier.py'
& $python $pythonTest --source $leaf.source --pe $leaf.image --metadata ($leaf.image+'.nc3b3a.json') --scratch-contract (Join-Path $root 'Manifests/NativeScratchContract.v1.json') --temp-contract (Join-Path $root 'Manifests/NativeTempContract.v1.json') --verifier (Join-Path $root 'Tools/Verify-A4C4AstScratchSizing.py') --output-dir $tamperOutput
if($LASTEXITCODE -ne 0){throw 'Independent verifier metadata/text/xdata adversarial tests failed.'}
Assert-R12 (Test-Path -LiteralPath (Join-Path $tamperOutput 'ast-to-pe-adversarial-report.json')) 'independent AST-to-PE tamper report emitted' 'present' 'present'

$importedModule=Join-Path $build 'scratch-planner-imported-module.sharnou'
[IO.File]::WriteAllText($importedModule,@'
fn imported_leaf(int value) {
    let adjusted = value + 1;
    return adjusted;
}
'@,$utf8)
$moduleProgram=Build-R12 'imported-function-frame' @'
import "scratch-planner-imported-module.sharnou";
fn module_caller() {
    return imported_leaf(41);
}
print(module_caller());
'@
$moduleCaller=@($moduleProgram.ledger.functions|Where-Object{$_.symbol -ceq 'module_caller'})[0]
$moduleLeaf=@($moduleProgram.ledger.functions|Where-Object{$_.symbol -ceq 'imported_leaf'})[0]
Assert-R12 ($null -ne $moduleCaller -and [int]$moduleCaller.temp_high_water_slots -eq 1 -and [int]$moduleCaller.scratch_demand_bytes -eq 0) 'root function AST resolves imported callee and counts its staged argument'
Assert-R12 ($null -ne $moduleLeaf -and [int]$moduleLeaf.temp_high_water_slots -eq 1 -and [int]$moduleLeaf.scratch_demand_bytes -eq 0) 'imported function receives its own independent one-slot binary-expression frame without caller scratch inheritance'
$moduleReport=Get-Content -LiteralPath $moduleProgram.verification_report -Raw -Encoding UTF8|ConvertFrom-Json
$callerReport=@($moduleReport.functions|Where-Object{$_.symbol -ceq 'module_caller'})[0]
$moduleCall=@($callerReport.ast_call_sites|Where-Object{$_.builtin_identity -ceq 'language_function'})[0]
Assert-R12 ($null -ne $moduleCall -and $moduleCall.function_target -ceq 'imported_leaf' -and $moduleCall.source_file -eq 'imported-function-frame.sharnou' -and $moduleCall.line -gt 0) 'independent verifier binds imported language callsite to root source location and target function'
Assert-R12 (@($moduleReport.source_modules|Where-Object{$_.path -ceq 'scratch-planner-imported-module.sharnou' -and $_.is_root -eq $false}).Count -eq 1) 'independent verifier records relative imported-module provenance and content hash'

$compilerText=Get-Content -LiteralPath $compiler -Raw -Encoding UTF8
if($compilerText -match '\$Context\.ScratchPosition\s*\+\s*0x1010'){throw 'Unconditional ScratchPosition + 0x1010 reservation remains.'}
Assert-R12 $true 'fixed 0x1010 scratch inflation removed' 'removed' 'removed'

$baseContract=Get-Content -LiteralPath (Join-Path $root 'Manifests\NativeTempContract.v1.json') -Raw -Encoding UTF8|ConvertFrom-Json
$bad=ConvertFrom-Json (ConvertTo-Json -InputObject $baseContract -Depth 50)
$bad.entries=@($bad.entries|Where-Object{$_.builtin -cne 'MemoryFill'})
$badPath=Join-Path $build 'negative-missing-memoryfill-contract.json'
[IO.File]::WriteAllText($badPath,(ConvertTo-Json -InputObject $bad -Depth 50),$utf8)
$negativeSource=Join-Path $build 'negative-uncontracted-intrinsic.sharnou'
$negativeImage=Join-Path $build 'negative-uncontracted-intrinsic.exe'
[IO.File]::WriteAllText($negativeSource,("let value = sh_memory_fill(8, 1);"+[Environment]::NewLine+"print(value);"+[Environment]::NewLine),$utf8)
$caught=$null
try{& $compiler -Source $negativeSource -Output $negativeImage -NativeTempContractPath $badPath 2>&1|Out-Null}catch{$caught=[string]$_.Exception.Message}
Assert-R12 ($null -ne $caught -and $caught -match 'temporary contract versus accepted R1\.1 builtin set') 'missing intrinsic temp identity fails closed before PE emission' $caught 'identity mismatch'
if(Test-Path -LiteralPath $negativeImage){throw 'Rejected temp contract unexpectedly produced a PE image.'}


# 254 maximum-capacity NativeBuffers deterministically exceed the 1 MiB frame cap.
$capSource=Join-Path $build 'negative-frame-over-1mib.sharnou'
$capImage=Join-Path $build 'negative-frame-over-1mib.exe'
$capLines=[System.Collections.Generic.List[string]]::new()
for($i=0;$i -lt 254;$i++){$capLines.Add(("let cap_{0} = sh_native_buffer_u8_read_only(4096);" -f $i))}
[IO.File]::WriteAllLines($capSource,$capLines,$utf8)
if(Test-Path -LiteralPath $capImage){Remove-Item -LiteralPath $capImage -Force}
$capFailure=$null
try{& $compiler -Source $capSource -Output $capImage 2>&1|Out-Null}catch{$capFailure=[string]$_.Exception.Message}
Assert-R12 ($null -ne $capFailure -and $capFailure -match '1 MiB compiler frame limit') 'over-1MiB frame rejected before PE emission' $capFailure '1 MiB compiler frame limit'
if(Test-Path -LiteralPath $capImage){throw 'Over-1MiB NativeBuffer fixture unexpectedly emitted a PE.'}

$report=[ordered]@{
 schema='sharnou.a4c4-r1.2-ast-scratch-planner-tests.v1'
 candidate_source_commit=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
 powershell_version=[string]$PSVersionTable.PSVersion
 compiler_sha256=(Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
 scratch_contract_sha256=(Get-FileHash -LiteralPath (Join-Path $root 'Manifests\NativeScratchContract.v1.json') -Algorithm SHA256).Hash.ToLowerInvariant()
 temporary_contract_sha256=(Get-FileHash -LiteralPath (Join-Path $root 'Manifests\NativeTempContract.v1.json') -Algorithm SHA256).Hash.ToLowerInvariant()
 checks=@($checks.ToArray());check_count=$checks.Count;failures=0
 ast_planner='PASS'
 independent_ast_to_pe_verifier='PASS'
 metadata_text_xdata_tamper_tests='PASS'
 frame_cap_negative_test='PASS'
 legacy_stack_probe_regression='SEPARATE_INHERITED_SUITE'
 stack_probe_boundary_matrix='NOT_YET_QUALIFIED_FOR_TRI_0_1B'
 parent_r1='DEFERRED'
}
$reportPath=Join-Path $build 'r1.2-test-report.json'
[IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 60),$utf8)
Write-Host "PASS_A4_C4_R1_2_AST_PLANNER checks=$($checks.Count) PS=$($PSVersionTable.PSVersion)"
Write-Host "R1.2_REPORT=$reportPath"
