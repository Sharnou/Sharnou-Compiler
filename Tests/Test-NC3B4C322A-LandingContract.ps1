[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if($head -notmatch '^[a-f0-9]{40}$'){throw 'C3.2.2-A exact source SHA is invalid.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $env:SHARNOU_EXACT_HEAD_SHA.ToLowerInvariant() -cne $head){throw 'C3.2.2-A workflow exact-head SHA differs from checked-out source.'}
$build=Join-Path $root 'Build\NC3B\SEH4C31'
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$c31=Join-Path $PSScriptRoot 'Test-NC3B4C31CatchScopeSelection.ps1'
$dll=Join-Path $build 'CatchScopeOwner-C322A.dll'
$contractPath=$dll+'.native-seh-landing-contract.json'
$mapPath=Join-Path $build 'scope-map-C322A.json'
$sourcePath=Join-Path $build 'CatchScopeOwner-C322A.shar'
$handlerMapPath=Join-Path $build 'handler-map-C322A.json'
$livePath=Join-Path $build 'c3-2-2-a-live-frame-evidence.json'
$c31Path=Join-Path $build 'c3-1-catch-scope-selection-c322a-evidence.json'
foreach($required in @($compiler,$c31)){if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "C3.2.2-A required source is missing: $required"}}
& $c31 -EnableLandingContractProfile
if(-not $?){throw 'C3.2.2-A Windows live-frame/C3.1 observer fixture failed.'}
foreach($required in @($dll,($dll+'.nc3b3a.json'),($dll+'.unwind-linkmap.json'),$contractPath,$livePath,$c31Path,$mapPath,$sourcePath,$handlerMapPath)){
    if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "C3.2.2-A required generated evidence is missing: $required"}
}
$contract=Get-Content -LiteralPath $contractPath -Raw|ConvertFrom-Json
$live=Get-Content -LiteralPath $livePath -Raw|ConvertFrom-Json
$c31Evidence=Get-Content -LiteralPath $c31Path -Raw|ConvertFrom-Json
if($contract.source_commit -cne $head -or $live.source_commit -cne $head -or $c31Evidence.source_commit -cne $head){throw 'C3.2.2-A evidence does not bind to this exact source head.'}
if($contract.final_pe_sha256 -cne (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()){throw 'C3.2.2-A landing contract PE hash mismatch.'}
if($c31Evidence.final_pe_sha256 -cne $contract.final_pe_sha256 -or $c31Evidence.selected_scope_index -ne 2 -or $c31Evidence.selected_function_symbol -cne 'CatchSiblingLow'){
    throw 'C3.2.2-A live C3.1 callback evidence does not bind to the exact generated A image and selected catch.'
}
foreach($flag in @('api_invocation_enabled','api_executed','context_modified','transfer_performed','catch_code_executed','cleanup_executed','exception_object_lifecycle_enabled','cpuid_executed','xgetbv_executed')){
    if([bool]$contract.$flag){throw "C3.2.2-A disabled boundary was enabled: $flag"}
}
if($live.result -cne 'PASS_C322A_LIVE_FRAME_BINDING' -or -not $live.callback_context_unmodified -or -not $live.dispatcher_context_unmodified -or $live.callback_observation_count -ne 1){
    throw 'C3.2.2-A live target-frame relationship was not proven from the real C3.1 callback.'
}

# Negative source test: a CLEANUP interval that intersects the owner-local landing
# block must be rejected before a candidate DLL is published.
$scopeMap=Get-Content -LiteralPath $mapPath -Raw|ConvertFrom-Json
$ownerCodeStart=[UInt64]$contract.owner_code_start_offset
$landingRelativeBegin=[UInt64]([UInt64]$contract.landing_offset-$ownerCodeStart)
$landingRelativeEnd=$landingRelativeBegin+[UInt64]$contract.landing_block_size_bytes
$cleanupRows=@($scopeMap.functions|Where-Object {$_.function_symbol -ceq 'PersonalityHandlerOwner'}|ForEach-Object {$_.scopes}|Where-Object {$_.kind -ceq 'CLEANUP'})
if($cleanupRows.Count -ne 1){throw 'C3.2.2-A negative fixture requires exactly one metadata-only CLEANUP interval.'}
$cleanupRows[0].protected_begin_offset=0
$cleanupRows[0].protected_end_offset=$landingRelativeEnd
$mutatedMap=Join-Path $build 'scope-map-C322A-cleanup-overlap.json'
[IO.File]::WriteAllText($mutatedMap,($scopeMap|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
$rejectedDll=Join-Path $build 'C322A-Cleanup-Overlap-Rejected.dll'
if(Test-Path -LiteralPath $rejectedDll){Remove-Item -LiteralPath $rejectedDll -Force}
$cleanupRejected=$false
$cleanupRejectReason=''
try{
    & $compiler -Source $sourcePath -Output $rejectedDll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $mutatedMap
}catch{
    $cleanupRejectReason=$_.Exception.Message
    $cleanupRejected=$cleanupRejectReason -like '*landing overlaps protected CLEANUP metadata*'
}
if(Test-Path -LiteralPath $rejectedDll){Remove-Item -LiteralPath $rejectedDll -Force;throw 'C3.2.2-A compiler published an image with a landing/CLEANUP overlap.'}
if(-not $cleanupRejected){throw ("C3.2.2-A did not reject at the intended CLEANUP-overlap invariant: {0}" -f $cleanupRejectReason)}
Remove-Item -LiteralPath $mutatedMap -Force
Write-Host 'C3.2.2-A source/build harness: PASS; owner-local continuation emitted; live C3.1 frame bound; cleanup-overlap mutation rejected; RtlUnwindEx invocation remains disabled.'
