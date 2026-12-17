[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$fixtureRoot=Join-Path $PSScriptRoot 'A4C5.2'
$build=Join-Path $root 'Build\A4C5.2-AstBorrowBinding'
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$sourceSha=[string]$env:EXPECTED_SOURCE_SHA
if($sourceSha -notmatch '^[a-fA-F0-9]{40}$'){throw 'EXPECTED_SOURCE_SHA must be the exact 40-character tested commit.'}
if(-not(Test-Path -LiteralPath $compiler -PathType Leaf)){throw 'Stage0 compiler source is missing.'}
New-Item -ItemType Directory -Path $build -Force|Out-Null
$env:SHARNOU_EXACT_HEAD_SHA=$sourceSha
$utf8=[Text.UTF8Encoding]::new($false)
$positive=[Collections.Generic.List[object]]::new()
$negative=[Collections.Generic.List[object]]::new()
$raw=[Collections.Generic.List[string]]::new()
function Assert-C52([bool]$Condition,[string]$Name){if(-not $Condition){throw "C5.2 assertion failed: $Name"};Write-Host "PASS: $Name"}
function Invoke-C52Compiler([string]$Fixture,[string]$OutputBase,[bool]$AstOnly){
    $log=$OutputBase+'.stdout-stderr.log'
    $commandArgs=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$Fixture,'-Output',$OutputBase)
    if($AstOnly){$commandArgs+='-C5BorrowAstOnly'}
    & $pwsh @commandArgs *> $log
    $code=$LASTEXITCODE
    $text=if(Test-Path -LiteralPath $log -PathType Leaf){Get-Content -LiteralPath $log -Raw -Encoding UTF8}else{''}
    $raw.Add(($OutputBase+': exit='+$code));$raw.Add($text)
    return [pscustomobject]@{ExitCode=$code;Log=$log;Text=$text}
}
function Assert-NoC52Pe([string]$OutputBase,[string]$Label){
    foreach($path in @($OutputBase,$OutputBase+'.c5-borrow-ast.json',$OutputBase+'.native-types.json',$OutputBase+'.nc3b3a.json',$OutputBase+'.unwindinfo.bin',$OutputBase+'.unwindinfo.json',$OutputBase+'.unwind-linkmap.json',$OutputBase+'.native-buffers.json',$OutputBase+'.native-buffer-guards.json')){
        if(Test-Path -LiteralPath $path){throw "$Label left an output artifact despite pre-emission rejection: $path"}
    }
}
$positiveCases=@(
    [pscustomobject]@{File='positive_read_u8_span.sharnou';Alias='native_memory_borrow_read_u8_span';Symbol='SharnouProbeReadU8Span';ArgCount=1;Kinds=@('native_buffer');Access=@('read_only');Types=@('NativeBuffer<U8>')},
    [pscustomobject]@{File='positive_write_u8_span.sharnou';Alias='native_memory_borrow_write_u8_span';Symbol='SharnouProbeWriteU8Span';ArgCount=1;Kinds=@('native_buffer');Access=@('write_only');Types=@('NativeBuffer<U8>')},
    [pscustomobject]@{File='positive_transform_i32_span.sharnou';Alias='native_memory_borrow_transform_i32_span';Symbol='SharnouProbeTransformI32Span';ArgCount=1;Kinds=@('native_buffer');Access=@('read_write');Types=@('NativeBuffer<I32>')},
    [pscustomobject]@{File='positive_copy_u8_pair.sharnou';Alias='native_memory_borrow_copy_u8_pair';Symbol='SharnouProbeCopyU8Pair';ArgCount=2;Kinds=@('native_buffer','native_buffer');Access=@('read_only','write_only');Types=@('NativeBuffer<U8>','NativeBuffer<U8>')},
    [pscustomobject]@{File='positive_merge_three_buffers.sharnou';Alias='native_memory_borrow_merge_three_buffers';Symbol='SharnouProbeMergeThreeBuffers';ArgCount=3;Kinds=@('native_buffer','native_buffer','native_buffer');Access=@('read_only','read_only','write_only');Types=@('NativeBuffer<U8>','NativeBuffer<U8>','NativeBuffer<U8>')},
    [pscustomobject]@{File='positive_read_u8_single.sharnou';Alias='native_memory_borrow_read_u8_single';Symbol='SharnouProbeReadU8Single';ArgCount=1;Kinds=@('native_pointer');Access=@('read_only');Types=@('NativePointer<U8>')},
    [pscustomobject]@{File='positive_read_write_i32_single.sharnou';Alias='native_memory_borrow_read_write_i32_single';Symbol='SharnouProbeReadWriteI32Single';ArgCount=1;Kinds=@('native_pointer');Access=@('read_write');Types=@('NativePointer<I32>')}
)
$observedSymbols=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach($case in $positiveCases){
    $fixture=Join-Path $fixtureRoot $case.File
    if(-not(Test-Path -LiteralPath $fixture -PathType Leaf)){throw "Missing C5.2 positive fixture: $($case.File)"}
    $safe=[IO.Path]::GetFileNameWithoutExtension($case.File)
    $output=Join-Path $build ($safe+'.exe')
    Assert-NoC52Pe $output $safe
    $run=Invoke-C52Compiler -Fixture $fixture -OutputBase $output -AstOnly $true
    if($run.ExitCode -ne 0){throw ("C5.2 positive fixture failed: "+$case.File+[Environment]::NewLine+$run.Text)}
    $auditPath=$output+'.c5-borrow-ast.json'
    if(-not(Test-Path -LiteralPath $auditPath -PathType Leaf)){throw "C5.2 positive did not produce an AST audit: $($case.File)"}
    $audit=Get-Content -LiteralPath $auditPath -Raw -Encoding UTF8|ConvertFrom-Json
    if([string]$audit.sourceCommit -cne $sourceSha.ToLowerInvariant()){throw "C5.2 audit has the wrong source commit: $($case.File)"}
    if([string]$audit.semanticGate -cne 'PRE_EMISSION' -or [bool]$audit.executableImportActivation -or [bool]$audit.probeDllPeEmission -or [bool]$audit.machineCodeLowering -or [bool]$audit.generatedPeImage){throw "C5.2 audit violated the no-emission boundary: $($case.File)"}
    if([int]$audit.signatureCount -ne 7 -or [int]$audit.callCount -ne 1 -or @($audit.calls).Count -ne 1){throw "C5.2 audit cardinality is invalid: $($case.File)"}
    $call=@($audit.calls)[0]
    if([string]$call.astNodeKind -cne 'NativeMemoryBorrowCall' -or [string]$call.alias -cne $case.Alias -or [string]$call.symbol -cne $case.Symbol){throw "C5.2 AST resolved the wrong symbol: $($case.File)"}
    if(@($call.arguments).Count -ne $case.ArgCount -or [int]$call.logicalArgumentCount -ne $case.ArgCount){throw "C5.2 logical argument count differs: $($case.File)"}
    for($i=0;$i -lt $case.ArgCount;$i++){
        $arg=$call.arguments[$i]
        if([string]$arg.astNodeKind -cne 'NativeMemoryBorrowArg' -or [int]$arg.argumentOrdinal -ne $i -or [string]$arg.sourceAstNodeKind -cne 'Variable'){throw "C5.2 child node kind/ordinal/source AST identity mismatch: $($case.File), argument $i"}
        if([string]$arg.kind -cne $case.Kinds[$i] -or [string]$arg.type -cne $case.Types[$i] -or [string]$arg.access -cne $case.Access[$i]){throw "C5.2 type/access binding mismatch: $($case.File), argument $i"}
        if([string]::IsNullOrWhiteSpace([string]$arg.descriptor) -or [string]::IsNullOrWhiteSpace([string]$arg.ownerFunctionId) -or [string]::IsNullOrWhiteSpace([string]$arg.declaredScopeId)){throw "C5.2 argument lost descriptor/owner/scope identity: $($case.File)"}
        if([string]$arg.ownerFunctionId -cne [string]$call.functionId -or [string]$arg.declaredScopeId -cnotin @($call.activeLexicalScopeIds|ForEach-Object{[string]$_})){throw "C5.2 lexical ownership is inconsistent: $($case.File)"}
        if($case.Kinds[$i] -ceq 'native_buffer'){
            if([int]$arg.capacityBytes -lt 1 -or [int]$arg.elementCount -lt 1 -or [string]$arg.dataPointer.capacitySource -cne 'same_native_buffer_local_object'){throw "C5.2 data pointer and capacity do not derive from one local object: $($case.File)"}
            if([int]$arg.dataPointer.payloadOffset -lt 1 -or [string]$arg.dataPointer.frameId -cne [string]$call.functionId){throw "C5.2 payload frame provenance is invalid: $($case.File)"}
        }else{
            if($null -ne $arg.capacityBytes -or $null -ne $arg.elementCount -or [string]::IsNullOrWhiteSpace([string]$arg.dataPointer.provenance)){throw "C5.2 NativePointer capacity/provenance is invalid: $($case.File)"}
        }
    }
    if(Test-Path -LiteralPath $output -PathType Leaf){throw "C5.2 AST-only positive created a PE: $($case.File)"}
    $null=$observedSymbols.Add([string]$call.symbol)
    $positive.Add([pscustomobject]@{fixture=$case.File;alias=$case.Alias;symbol=$case.Symbol;logical_arguments=$case.ArgCount;audit_sha256=(Get-FileHash -LiteralPath $auditPath -Algorithm SHA256).Hash.ToLowerInvariant();source_sha256=(Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant()})
    Write-Host "PASS: bound $($case.Symbol) without PE emission"
}
Assert-C52 ($observedSymbols.Count -eq 7) 'all seven registered symbols bind from source fixtures'

$negativeCases=@(
    [pscustomobject]@{Name='decoupled_pointer_length';Files=@('negative_decoupled_pointer_length.sharnou');Expected='expects 1 argument(s)'},
    [pscustomobject]@{Name='raw_integer_or_pointer';Files=@('negative_raw_integer.sharnou','negative_raw_pointer.sharnou');Expected='must be NativeBuffer<U8>'},
    [pscustomobject]@{Name='by_value_buffer_pass';Files=@('negative_by_value_buffer_parameter.sharnou');Expected='must be Integer'},
    [pscustomobject]@{Name='wrong_access_mode';Files=@('negative_wrong_access.sharnou');Expected='violates the registered type, descriptor, access'},
    [pscustomobject]@{Name='wrong_element_type';Files=@('negative_wrong_element_type.sharnou');Expected='must be NativeBuffer<I32>'},
    [pscustomobject]@{Name='expired_lexical_scope';Files=@('negative_expired_scope.sharnou');Expected='buffer'},
    [pscustomobject]@{Name='cross_function_escape';Files=@('negative_cross_function_escape.sharnou');Expected='must be NativePointer<U8>'},
    [pscustomobject]@{Name='unregistered_alias';Files=@('negative_unregistered_alias.sharnou');Expected='Unregistered compiler-owned native-memory borrow alias'}
)
foreach($case in $negativeCases){
    $categoryRuns=[Collections.Generic.List[object]]::new()
    foreach($file in $case.Files){
        $fixture=Join-Path $fixtureRoot $file
        if(-not(Test-Path -LiteralPath $fixture -PathType Leaf)){throw "Missing C5.2 negative fixture: $file"}
        $safe=$case.Name+'_'+[IO.Path]::GetFileNameWithoutExtension($file)
        $output=Join-Path $build ($safe+'.exe')
        Assert-NoC52Pe $output $safe
        $run=Invoke-C52Compiler -Fixture $fixture -OutputBase $output -AstOnly $false
        if($run.ExitCode -eq 0){throw "Prohibited C5.2 source was accepted: $file"}
        if($run.Text.IndexOf($case.Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0){throw ("Negative fixture failed for wrong reason: "+$file+"; expected="+$case.Expected+[Environment]::NewLine+$run.Text)}
        Assert-NoC52Pe $output $safe
        $categoryRuns.Add([pscustomobject]@{fixture=$file;exit_code=$run.ExitCode;expected_rejection=$case.Expected;log=$run.Log;source_sha256=(Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant()})
        Write-Host "PASS (pre-emission source rejection): $file"
    }
    $negative.Add([pscustomobject]@{category=$case.Name;fixture_count=$categoryRuns.Count;fixtures=@($categoryRuns.ToArray())})
}
$rejectedFixtureCount=(@($negative|ForEach-Object{@($_.fixtures).Count}|Measure-Object -Sum).Sum)
Assert-C52 ($negative.Count -eq 8 -and $rejectedFixtureCount -eq 9) 'all eight negative categories and nine adversarial source fixtures reject before emission'
$rawLog=Join-Path $build 'c5-2-compiler-raw.log'
[IO.File]::WriteAllLines($rawLog,$raw.ToArray(),$utf8)
$evidence=[pscustomobject][ordered]@{
    schema='sharnou.a4c5-2.ast-borrow-binding-evidence.v1'
    candidate_sha=$sourceSha.ToLowerInvariant()
    c5_1_accepted_base='a96d11d62ede18d326d9e504ac139ebca8e3c17c'
    result='PASS_AST_PRE_EMISSION'
    semantic_gate='PRE_EMISSION'
    signature_count=7
    positive_count=$positive.Count
    distinct_positive_symbols=$observedSymbols.Count
    negative_category_count=$negative.Count
    rejected_fixture_count=$rejectedFixtureCount
    executable_import_activation=$false
    probe_dll_pe_emission=$false
    machine_code_lowering=$false
    generated_pe_image_count=0
    positives=@($positive.ToArray())
    negatives=@($negative.ToArray())
    raw_log_sha256=(Get-FileHash -LiteralPath $rawLog -Algorithm SHA256).Hash.ToLowerInvariant()
}
$evidencePath=Join-Path $build 'c5-2-ast-borrow-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 40),$utf8)
Write-Host ("C5.2 result: {0} positive signatures + {1} negative categories ({2} source fixtures), zero PE images." -f $positive.Count,$negative.Count,$rejectedFixtureCount)
Write-Host "Evidence: $evidencePath"
Write-Host "Evidence SHA-256: $((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
