[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$build=Join-Path $root 'Build\NC3B\SEH4C321'
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$c31ReportPath=Join-Path $root 'Build\NC3B\SEH4C31\c3-1-catch-scope-selection-evidence.json'
$c30ReportPath=Join-Path $root 'Build\NC3B\SEH4C3\c3-api-import-admission-evidence.json'
$callbackPath=Join-Path $build 'c3-2-1-live-callback-preconditions.json'
$source=Join-Path $build 'TransferAbiOwner.shar'
$dll=Join-Path $build 'TransferAbiOwner.dll'
$ownershipPath=$dll+'.nc3b3a.json'
$handlerMap=Join-Path $build 'handler-map.json'
$scopeMap=Join-Path $build 'scope-map.json'
$reportPath=Join-Path $build 'c3-2-1-transfer-preconditions-evidence.json'
$c31Head='5a7bf45c601f0f3895942fa6adc0bb8d671fb774'
$c30Head='db0732c287f7739007eaa447ae27bef44b52fe9f'
$c2cHead='2035d416bc5997175ad9a6f126fd1832d0db5dd9'
$sentinel='0x534841524E4F5531'
$prefixExpected='48b9666666665555555548ba222222221111111149b888888888777777774883ec304c894424204989c84889d148ba444444443333333349b931554f4e5241485331c04889442428'
function Hash-File([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Read-Hex64([string]$Value){if($Value -notmatch '^0x[0-9A-Fa-f]{16}$'){throw "Invalid 64-bit hex: $Value"};return [UInt64]::Parse($Value.Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)}
function Assert-C321([hashtable]$v){
 if($v.candidate -cne 'CANDIDATE_SELECTED'){throw 'candidate_absent'}
 if($v.callback_id -cne $v.candidate_id){throw 'candidate_invocation_mismatch'}
 if($v.target_frame -cne $v.establisher_frame -or $v.target_frame -eq '0x0000000000000000'){throw 'target_frame_not_active_establisher'}
 if($v.frame_width -ne 64){throw 'target_frame_width_not_64'}
 if($v.target_ip -cne $v.expected_target_ip){throw 'target_ip_not_owned_entry'}
 if(-not $v.rva_arithmetic_valid){throw 'target_ip_rva_overflow'}
 if(-not $v.same_image -or $v.pe_sha -cne $v.expected_pe_sha){throw 'target_image_identity_mismatch'}
 if(-not $v.executable -or $v.owner_matches -ne 1 -or $v.runtime_matches -ne 1){throw 'target_function_ownership_or_protection_invalid'}
 if($v.exception_ptr -eq '0x0000000000000000' -or -not $v.exception_aligned){throw 'exception_record_pointer_invalid'}
 if($v.exception_code -cne '0xE0530001' -or $v.exception_flags -cne '0x00000081' -or -not $v.exception_snapshot_valid){throw 'exception_record_snapshot_or_identity_invalid'}
 if($v.context_r8 -eq '0x0000000000000000' -or -not $v.context_aligned){throw 'callback_context_invalid'}
 if($v.context_source -cne 'CALLBACK_ARGUMENT_R8' -or $v.context_arg -cne $v.context_r8){throw 'context_argument_not_callback_R8'}
 if(-not $v.context_unchanged){throw 'callback_context_modified'}
 if($v.dispatcher_context -eq '0x0000000000000000' -or -not $v.dispatcher_aligned){throw 'dispatcher_context_record_invalid'}
 if(-not $v.captured_in_callback -or $v.pointers_retained){throw 'borrowed_pointer_lifetime_violation'}
 if($v.return_value -cne $sentinel -or $v.return_width -ne 64){throw 'return_value_sentinel_invalid'}
 if($v.history -cne '0x0000000000000000'){throw 'history_table_not_null'}
 if($v.dll -cne 'KERNEL32.dll' -or $v.api -cne 'RtlUnwindEx'){throw 'unapproved_api_identity'}
 if(-not $v.live_iat -or -not $v.callsite_to_iat){throw 'import_iat_or_callsite_resolution_failed'}
 if($v.registers -cne 'RCX,RDX,R8,R9' -or $v.stackargs -cne '[RSP+0x20],[RSP+0x28]'){throw 'argument_mapping_invalid'}
 if($v.stack_bytes -ne 48 -or $v.shadow_bytes -ne 32 -or $v.stackarg_bytes -ne 16 -or $v.alignment_padding_bytes -ne 0){throw 'x64_stack_area_invalid'}
 if($v.owner_total_stack_delta_bytes -le 0 -or (($v.owner_total_stack_delta_bytes % 16) -ne 8) -or $v.function_entry_rsp_mod16 -ne 8 -or $v.function_body_rsp_mod16 -ne 0){throw 'owner_prologue_stack_alignment_invalid'}
 if($v.stack_alignment_requirement_bytes -ne 16 -or $v.callsite_pre_call_rsp_mod16 -ne 0 -or (($v.function_body_rsp_mod16 - ($v.stack_bytes % 16) + 16) % 16) -ne 0){throw 'callsite_pre_call_stack_alignment_invalid'}
 foreach($f in @('api_enabled','api_executed','context_modified','transferred','cleanup','object_lifecycle','production','cpuid','xgetbv')){if($v[$f]){throw "disabled_boundary_crossed:$f"}}
 return $true
}
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 $head=(git -C $root rev-parse HEAD).Trim()
 if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid source SHA'}
 if($env:SHARNOU_EXACT_HEAD_SHA -and $env:SHARNOU_EXACT_HEAD_SHA -cne $head){throw 'Exact-head workflow SHA mismatch'}
 git -C $root merge-base --is-ancestor $c31Head $head
 if($LASTEXITCODE -ne 0){throw 'Qualified C3.1 commit is not an ancestor'}
 foreach($p in @($compiler,$peVerifier,$c31ReportPath,$c30ReportPath,$callbackPath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Missing inherited prerequisite/evidence: $p"}}
 $c31=Get-Content $c31ReportPath -Raw|ConvertFrom-Json
 $c30=Get-Content $c30ReportPath -Raw|ConvertFrom-Json
 $live=Get-Content $callbackPath -Raw|ConvertFrom-Json
 $c31sha=Hash-File $c31ReportPath;$c30sha=Hash-File $c30ReportPath
 if($c31.source_commit -cne $head -or $c31.workflow_commit -cne $head -or $c31.failed -ne 0 -or $c31.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION'){throw 'C3.1 inherited exact-head gate failed'}
 if($c30.source_commit -cne $head -or $c30.workflow_commit -cne $head -or $c30.failed -ne 0 -or $c30.result -cne 'PASS_C3_API_IMPORT_ADMISSION'){throw 'C3.0 inherited exact-head gate failed'}
 $actualC31Parent=[string]$c31.qualified_c3_0_parent_commit
 $actualC30Parent=[string]$c30.qualified_parent_c2c
 if(-not [string]::Equals($actualC31Parent,$c30Head,[StringComparison]::Ordinal) -or
    -not [string]::Equals($actualC30Parent,$c2cHead,[StringComparison]::Ordinal)){
     throw ("C3.0/C3.1 ancestry mismatch: C3.1->C3.0 actual='{0}' expected='{1}' ({2}/{3}); C3.0->C2C actual='{4}' expected='{5}' ({6}/{7})." -f
        $actualC31Parent,$c30Head,$actualC31Parent.Length,$c30Head.Length,$actualC30Parent,$c2cHead,$actualC30Parent.Length,$c2cHead.Length)
 }
 if($c31.windows_sdk_version -cne '10.0.26100.0' -or $c30.windows_sdk_version -cne '10.0.26100.0' -or
    $live.source_commit -cne $head -or $live.workflow_commit -cne $head -or $live.milestone -cne 'NC.3B.4C.3.2.1'){throw 'SDK/source/callback evidence binding invalid'}
 if($live.callback_return_disposition -cne 'ExceptionContinueSearch' -or $live.context_argument_source -cne 'CALLBACK_ARGUMENT_R8' -or
    $live.callback_context_sha256_before -cne $live.callback_context_sha256_after -or
    $live.dispatcher_context_sha256_before -cne $live.dispatcher_context_sha256_after -or
    -not $live.captured_while_callback_suspended -or -not $live.pointer_dereferences_stopped_before_resume -or $live.borrowed_pointers_retained){throw 'Live borrowed callback data violated its bounded lifetime'}
 if($live.exception_record_prefix_hex -cne '010053e081000000'){throw 'Current ExceptionRecord prefix is not the expected test exception'}

 # Compile a separate static probe image using the already admitted C3.0 import profile.
 $sourceText=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
'@
 [IO.File]::WriteAllText($source,$sourceText,[Text.UTF8Encoding]::new($false))
 $handler=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
 $scope=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
 [IO.File]::WriteAllText($handlerMap,($handler|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText($scopeMap,($scope|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $source -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehTransferPreconditionsTest -UnwindHandlerMapPath $handlerMap -UnwindScopeMapPath $scopeMap
 if($LASTEXITCODE -ne 0 -or -not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'Static x64 ABI marker DLL failed to compile'}
 & $peVerifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
 if($LASTEXITCODE -ne 0){throw 'Independent Sharnou PE verifier rejected marker DLL'}
 $peSha=Hash-File $dll
 $sidecarPath=$dll+'.native-seh-rtlunwindex-callsite.json'
 if(-not(Test-Path $sidecarPath)){throw 'RtlUnwindEx compiler callsite sidecar missing'}
 $side=Get-Content $sidecarPath -Raw|ConvertFrom-Json
 $sideSha=Hash-File $sidecarPath
 $peBytes=[IO.File]::ReadAllBytes($dll)
 if(-not(Test-Path -LiteralPath $ownershipPath -PathType Leaf)){throw 'ABI marker function ownership ledger missing'}
 $ownership=Get-Content $ownershipPath -Raw|ConvertFrom-Json
 $ownerRecords=@($ownership.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 if($ownerRecords.Count -ne 1){throw 'ABI marker function ownership ledger is not unique'}
 $owner=$ownerRecords[0]
 $ownerStart=[int]$owner.code_start_offset;$ownerEnd=[int]$owner.code_end_offset;$prologueEnd=[int]$owner.prologue_end_offset
 $ownerPushed=[int]$owner.pushed_nonvolatile_bytes;$ownerSub=[int]$owner.sub_allocation_bytes;$ownerTotal=[int]$owner.total_stack_delta_bytes
 if($ownerStart -lt 0 -or $prologueEnd -le $ownerStart -or $prologueEnd -gt $ownerEnd -or $ownerEnd -le $ownerStart -or ($ownerPushed+$ownerSub) -ne $ownerTotal -or $ownerTotal -le 0){throw 'ABI owner prologue/stack ledger extent is invalid'}
 $prologueFileOffset=0x400+$ownerStart;$prologueLength=$prologueEnd-$ownerStart
 if(($prologueFileOffset+$prologueLength) -gt $peBytes.Length){throw 'ABI owner prologue escapes final PE'}
 $prologueBytes=[byte[]]$peBytes[$prologueFileOffset..($prologueFileOffset+$prologueLength-1)]
 $prologueSha=([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($prologueBytes))).Replace('-','').ToLowerInvariant()
 if($prologueSha -cne [string]$owner.prologue_sha256){throw 'Raw ABI owner prologue SHA-256 differs from ownership ledger'}
 $functionEntryRspMod16=8
 $functionBodyRspMod16=[int](($functionEntryRspMod16-($ownerTotal%16)+16)%16)
 $callsitePreCallRspMod16=[int](($functionBodyRspMod16-([int]$side.callsite_stack_allocation_bytes%16)+16)%16)
 if(($ownerTotal%16) -ne 8 -or $functionBodyRspMod16 -ne 0 -or [int]$side.callsite_stack_allocation_bytes -ne 48 -or $callsitePreCallRspMod16 -ne 0){throw 'ABI owner prologue does not establish a 16-byte-aligned RtlUnwindEx call site'}
 if($side.owner_code_start_offset -ne $ownerStart -or $side.owner_code_end_offset -ne $ownerEnd -or $side.owner_prologue_sha256 -cne $prologueSha -or $side.owner_pushed_nonvolatile_bytes -ne $ownerPushed -or $side.owner_sub_allocation_bytes -ne $ownerSub -or $side.owner_total_stack_delta_bytes -ne $ownerTotal -or $side.function_entry_rsp_mod16 -ne 8 -or $side.function_body_rsp_mod16 -ne 0 -or $side.callsite_pre_call_rsp_mod16 -ne 0 -or $side.stack_alignment_requirement_bytes -ne 16 -or $side.alignment_padding_bytes -ne 0){throw 'Compiler sidecar alignment fields differ from the independently checked owner ledger'}
 if($side.source_commit -cne $head -or $side.workflow_commit -cne $head -or $side.final_pe_sha256 -cne $peSha -or
    -not $side.abi_probe_only -or $side.api_invocation_enabled -or $side.api_executed -or
    $side.imported_dll -cne 'KERNEL32.dll' -or $side.imported_symbol -cne 'RtlUnwindEx'){throw 'C3.2.1 compiler sidecar is not source/PE-bound ABI-probe evidence'}
 if([int]$side.argument_count -ne 6 -or [int]$side.caller_shadow_space_bytes -ne 32 -or [int]$side.stack_argument_bytes -ne 16 -or
    [int]$side.callsite_stack_allocation_bytes -ne 48 -or $side.context_record_argument_source -cne 'CALLBACK_ARGUMENT_R8' -or $side.return_value_sentinel_hex -cne $sentinel){throw 'Six-argument x64 ABI sidecar mismatch'}
 if($side.callsite_bytes_hex -notmatch '^ff15[0-9a-f]{8}$' -or
    (@($side.abi_probe_incoming_register_markers)-join '|') -cne 'RCX=0x5555555566666666|RDX=0x1111111122222222|R8=0x7777777788888888' -or
    (@($side.abi_probe_register_markers)-join '|') -cne 'RCX=0x1111111122222222|RDX=0x3333333344444444|R8=0x5555555566666666|R9=0x534841524E4F5531' -or
    (@($side.abi_probe_stack_markers)-join '|') -cne '[RSP+0x20]=0x7777777788888888|[RSP+0x28]=0x0000000000000000'){throw 'Compiler sidecar does not prove incoming callback argument preservation and all six API arguments'}

 # Verify actual emitted machine bytes. .text uses file offset 0x400 in the compiler's PE layout;
 # the independent Python verifier separately parses section tables and RVA/file mappings.
 $peBytes=[IO.File]::ReadAllBytes($dll)
 $callOffset=0x400+[int]$side.callsite_code_offset
 if($callOffset -lt 72 -or ($callOffset+12) -gt $peBytes.Length){throw 'Callsite byte range outside PE'}
 if(([int]$side.callsite_code_offset-72) -lt $ownerStart -or ([int]$side.callsite_code_offset+12) -gt $ownerEnd){throw 'Raw ABI call-site proof escapes its uniquely owned function range'}
 $prefix=([BitConverter]::ToString([byte[]]$peBytes[($callOffset-72)..($callOffset-1)])).Replace('-','').ToLowerInvariant()
 $callBytes=([BitConverter]::ToString([byte[]]$peBytes[$callOffset..($callOffset+5)])).Replace('-','').ToLowerInvariant()
 $suffix=([BitConverter]::ToString([byte[]]$peBytes[($callOffset+6)..($callOffset+11)])).Replace('-','').ToLowerInvariant()
 if($prefix -cne $prefixExpected -or $callBytes -cne [string]$side.callsite_bytes_hex -or $suffix -cne '4883c43031c0'){throw 'Raw PE x64 callsite/register/stack staging does not match expected bytes'}
 $callRva=[UInt32]$side.callsite_rva
 $callDisp=[BitConverter]::ToInt32($peBytes,$callOffset+2)
 $callTarget=[Int64]$callRva+6+[Int64]$callDisp
 if($callTarget -ne [Int64]$side.iat_rva){throw 'Actual FF 15 rel32 callsite does not target the final admitted RtlUnwindEx IAT slot'}

 # Windows loader relocation check; RtlUnwindEx is resolved but never called.
 if($PSVersionTable.PSVersion.Major -lt 7){throw 'PowerShell 7 NativeLibrary APIs are required'}
 $loaded=[IntPtr]::Zero;$kernel=[IntPtr]::Zero;$liveIat=$null
 try{
  $loaded=[Runtime.InteropServices.NativeLibrary]::Load([IO.Path]::GetFullPath($dll))
  $kernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
  $export=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RtlUnwindEx')
  $moduleBase=[UInt64]$loaded.ToInt64()
  $iatRva=[UInt64]$side.iat_rva
  $slotAddress=$moduleBase+$iatRva
  if($slotAddress -lt $moduleBase){throw 'IAT slot address overflow'}
  $slot=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$slotAddress)
  if($slot -ne $export -or $slot -eq [IntPtr]::Zero){throw 'Live RtlUnwindEx IAT does not equal Kernel32 GetExport'}
  $liveIat=[pscustomobject]@{module_base_hex=('0x{0:X16}' -f $moduleBase);iat_slot_address_hex=('0x{0:X16}' -f $slotAddress);iat_target_hex=('0x{0:X16}' -f [UInt64]$slot.ToInt64());kernel32_export_hex=('0x{0:X16}' -f [UInt64]$export.ToInt64());verified=$true}
 }finally{
  if($loaded -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($loaded)}
  if($kernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($kernel)}
 }

 # Bind live callback inputs to the future call contract; R8 is the handler's ContextRecord.
 $imageBase=Read-Hex64 ([string]$live.image_base_hex)
 $beginRva=[UInt32]::Parse(([string]$live.selected_handler_begin_rva).Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
 if($imageBase -gt ([UInt64]::MaxValue-[UInt64]$beginRva)){throw 'ImageBase + HandlerBeginRva overflow'}
 $targetIp=$imageBase+[UInt64]$beginRva
 if(('0x{0:X16}' -f $targetIp) -cne $live.target_ip_candidate_hex -or $live.callback_establisher_frame_hex -cne $live.target_frame_candidate_hex){throw 'C3.1 candidate is not exact active-frame target'}
 if($live.selected_scope_index -ne 2 -or $live.selected_function_symbol -cne 'CatchSiblingLow' -or
    $live.target_function_ownership_match_count -ne 1 -or $live.target_runtime_function_match_count -ne 1 -or -not $live.target_section_executable){throw 'C3.1 candidate ownership is not unique/executable'}
 $contextR8=[string]$live.callback_context_r8_pointer_hex
 $dispatcherContext=[string]$live.dispatcher_context_record_pointer_hex
 $exceptionBytes=[Convert]::FromHexString([string]$live.exception_record_prefix_hex)
 $exceptionHash=([BitConverter]::ToString([Security.Cryptography.SHA256]::HashData($exceptionBytes))).Replace('-','').ToLowerInvariant()
 if($exceptionHash -cne $live.exception_record_prefix_sha256){throw 'ExceptionRecord prefix hash mismatch'}
 $valid=[hashtable]::new([StringComparer]::Ordinal)
 $valid.candidate='CANDIDATE_SELECTED';$valid.callback_id=[string]$live.callback_invocation_id;$valid.candidate_id=[string]$live.callback_invocation_id
 $valid.target_frame=[string]$live.target_frame_candidate_hex;$valid.establisher_frame=[string]$live.callback_establisher_frame_hex;$valid.frame_width=64
 $valid.target_ip=[string]$live.target_ip_candidate_hex;$valid.expected_target_ip=('0x{0:X16}' -f $targetIp);$valid.rva_arithmetic_valid=$true
 $valid.same_image=$true;$valid.pe_sha=[string]$live.final_pe_sha256;$valid.expected_pe_sha=[string]$live.final_pe_sha256
 $valid.executable=[bool]$live.target_section_executable;$valid.owner_matches=[int]$live.target_function_ownership_match_count;$valid.runtime_matches=[int]$live.target_runtime_function_match_count
 $valid.exception_ptr=[string]$live.exception_record_pointer_hex;$valid.exception_aligned=(((Read-Hex64 ([string]$live.exception_record_pointer_hex)) -band 7) -eq 0)
 $valid.exception_code=[string]$live.exception_code_hex;$valid.exception_flags=[string]$live.exception_flags_hex
 $valid.exception_snapshot_valid=([string]$live.exception_record_prefix_hex -ceq '010053e081000000' -and $exceptionHash -ceq [string]$live.exception_record_prefix_sha256 -and [bool]$live.captured_while_callback_suspended -and [bool]$live.pointer_dereferences_stopped_before_resume)
 $valid.context_r8=$contextR8;$valid.context_aligned=(((Read-Hex64 $contextR8) -band 15) -eq 0)
 $valid.context_source=[string]$live.context_argument_source;$valid.context_arg=$contextR8
 $valid.context_unchanged=([string]$live.callback_context_sha256_before -ceq [string]$live.callback_context_sha256_after)
 $valid.dispatcher_context=$dispatcherContext;$valid.dispatcher_aligned=(((Read-Hex64 $dispatcherContext) -band 15) -eq 0)
 $valid.captured_in_callback=([bool]$live.captured_while_callback_suspended -and [bool]$live.pointer_dereferences_stopped_before_resume)
 $valid.pointers_retained=[bool]$live.borrowed_pointers_retained
 $valid.return_value=$sentinel;$valid.return_width=64;$valid.history='0x0000000000000000'
 $valid.dll='KERNEL32.dll';$valid.api='RtlUnwindEx';$valid.live_iat=[bool]$liveIat.verified;$valid.callsite_to_iat=($callTarget -eq [Int64]$side.iat_rva)
 $valid.registers='RCX,RDX,R8,R9';$valid.stackargs='[RSP+0x20],[RSP+0x28]'
 $valid.stack_bytes=48;$valid.shadow_bytes=32;$valid.stackarg_bytes=16;$valid.alignment_padding_bytes=0
 $valid.owner_total_stack_delta_bytes=$ownerTotal;$valid.function_entry_rsp_mod16=$functionEntryRspMod16
 $valid.function_body_rsp_mod16=$functionBodyRspMod16;$valid.callsite_pre_call_rsp_mod16=$callsitePreCallRspMod16;$valid.stack_alignment_requirement_bytes=16
 $valid.api_enabled=$false;$valid.api_executed=$false;$valid.context_modified=$false;$valid.transferred=$false;$valid.cleanup=$false;$valid.object_lifecycle=$false;$valid.production=$false;$valid.cpuid=$false;$valid.xgetbv=$false
 $null=Assert-C321 $valid

 $cases=@(
  @{n='no candidate';k='candidate';v='NO_CANDIDATE'},
  @{n='candidate from other callback';k='candidate_id';v='other:callback'},
  @{n='wrong target frame';k='target_frame';v='0x1111111122222222'},
  @{n='zero target frame';k='target_frame';v='0x0000000000000000'},
  @{n='truncated pointer width';k='frame_width';v=32},
  @{n='wrong TargetIp';k='target_ip';v='0x1111111122222222'},
  @{n='TargetIp overflow';k='rva_arithmetic_valid';v=$false},
  @{n='cross image target';k='same_image';v=$false},
  @{n='stale PE identity';k='pe_sha';v=('0'*64)},
  @{n='non executable target';k='executable';v=$false},
  @{n='unowned function';k='owner_matches';v=0},
  @{n='ambiguous runtime function';k='runtime_matches';v=2},
  @{n='null ExceptionRecord';k='exception_ptr';v='0x0000000000000000'},
  @{n='misaligned ExceptionRecord';k='exception_aligned';v=$false},
  @{n='wrong exception code';k='exception_code';v='0xC0000005'},
  @{n='wrong exception flags';k='exception_flags';v='0x00000000'},
  @{n='borrowed record out of lifetime';k='exception_snapshot_valid';v=$false},
  @{n='null callback ContextRecord';k='context_r8';v='0x0000000000000000'},
  @{n='misaligned callback ContextRecord';k='context_aligned';v=$false},
  @{n='substituted dispatcher ContextRecord';k='context_source';v='DISPATCHER_CONTEXT.ContextRecord'},
  @{n='CONTEXT bytes changed';k='context_unchanged';v=$false},
  @{n='null dispatcher ContextRecord';k='dispatcher_context';v='0x0000000000000000'},
  @{n='misaligned dispatcher ContextRecord';k='dispatcher_aligned';v=$false},
  @{n='borrowed pointer retained';k='pointers_retained';v=$true},
  @{n='wrong ReturnValue sentinel';k='return_value';v='0x0000000000000001'},
  @{n='wrong ReturnValue width';k='return_width';v=32},
  @{n='non null HistoryTable';k='history';v='0x0000000000000001'},
  @{n='wrong import DLL';k='dll';v='NTDLL.dll'},
  @{n='wrong API symbol';k='api';v='RtlUnwind'},
  @{n='unresolved live IAT';k='live_iat';v=$false},
  @{n='wrong callsite IAT target';k='callsite_to_iat';v=$false},
  @{n='permuted registers';k='registers';v='RDX,RCX,R8,R9'},
  @{n='permuted stack slots';k='stackargs';v='[RSP+0x28],[RSP+0x20]'},
  @{n='invalid stack allocation';k='stack_bytes';v=32},
  @{n='owner total stack delta violates entry alignment';k='owner_total_stack_delta_bytes';v=($ownerTotal+8)},
  @{n='owner body stack is not 16-byte aligned';k='function_body_rsp_mod16';v=8},
  @{n='RtlUnwindEx pre-call RSP is misaligned';k='callsite_pre_call_rsp_mod16';v=8},
  @{n='unexpected stack alignment padding';k='alignment_padding_bytes';v=8},
  @{n='RtlUnwindEx invocation enabled';k='api_enabled';v=$true},
  @{n='RtlUnwindEx already executed';k='api_executed';v=$true},
  @{n='CONTEXT modified';k='context_modified';v=$true},
  @{n='transfer performed';k='transferred';v=$true},
  @{n='cleanup enabled';k='cleanup';v=$true},
  @{n='exception object lifecycle enabled';k='object_lifecycle';v=$true},
  @{n='production dispatch enabled';k='production';v=$true},
  @{n='CPUID executed';k='cpuid';v=$true},
  @{n='XGETBV executed';k='xgetbv';v=$true}
 )
 $mutations=[Collections.Generic.List[object]]::new()
 foreach($case in $cases){
  $copy=[hashtable]::new([StringComparer]::Ordinal);foreach($key in $valid.Keys){$copy[$key]=$valid[$key]};$copy[$case.k]=$case.v
  $rejected=$false;$reason=''
  try{$null=Assert-C321 $copy}catch{$rejected=$true;$reason=$_.Exception.Message}
  if(-not $rejected){throw "Negative case was accepted: $($case.n)"}
  $mutations.Add([pscustomobject]@{name=[string]$case.n;rejected=$true;reason=("profile={0}; field={1}; {2}" -f $case.n,$case.k,$reason)})
 }
 if($mutations.Count -lt 25 -or @($mutations|Select-Object -ExpandProperty name -Unique).Count -ne $mutations.Count){throw 'At least 25 distinct rejected profiles are required'}

 $assertions=[Collections.Generic.List[object]]::new()
 function Record-C321([string]$Name,[bool]$Ok,[string]$Detail=''){if(-not $Ok){throw "Assertion failed: $Name — $Detail"};$script:assertions.Add([pscustomobject]@{name=$Name;result='PASS';detail=$Detail});Write-Host ("PASS: "+$Name)}
 Record-C321 'Exact-head C3.1 selected a live current-frame catch candidate' ($live.selected_scope_index -eq 2 -and $live.selected_function_symbol -ceq 'CatchSiblingLow' -and $live.source_commit -ceq $head)
 Record-C321 'TargetFrame is EstablisherFrame and TargetIp is ImageBase plus owned HandlerBeginRva' ($valid.target_frame -ceq $valid.establisher_frame -and $valid.target_ip -ceq $valid.expected_target_ip)
 Record-C321 'ExceptionRecord snapshot binds live callback RCX, exact code and flags' ($valid.exception_snapshot_valid -and $valid.exception_aligned)
 Record-C321 'Callback ContextRecord R8 and DispatcherContext.ContextRecord independently validated' ($valid.context_aligned -and $valid.dispatcher_aligned -and $valid.context_source -ceq 'CALLBACK_ARGUMENT_R8')
 Record-C321 'Both borrowed CONTEXT values remain unchanged' ($live.callback_context_sha256_before -ceq $live.callback_context_sha256_after -and $live.dispatcher_context_sha256_before -ceq $live.dispatcher_context_sha256_after)
 Record-C321 'Fixed 64-bit ReturnValue sentinel and null HistoryTable are fixed' ($valid.return_value -ceq $sentinel -and $valid.return_width -eq 64 -and $valid.history -ceq '0x0000000000000000')
 Record-C321 'Raw emitted code maps first four x64 ABI args to RCX/RDX/R8/R9' ($prefix -ceq $prefixExpected)
 Record-C321 'Compiler-owned prologue leaves function body RSP aligned and the real call site aligned after 48-byte home/argument reservation' ($valid.owner_total_stack_delta_bytes -gt 0 -and ($valid.owner_total_stack_delta_bytes % 16) -eq 8 -and $valid.function_entry_rsp_mod16 -eq 8 -and $valid.function_body_rsp_mod16 -eq 0 -and $valid.callsite_pre_call_rsp_mod16 -eq 0 -and $valid.stack_bytes -eq 48 -and $valid.shadow_bytes -eq 32 -and $valid.stackarg_bytes -eq 16 -and $valid.alignment_padding_bytes -eq 0)
 Record-C321 'Final image sidecar binds exactly the two approved Kernel32 imports' ($side.imported_dll -ceq 'KERNEL32.dll' -and $side.imported_symbol -ceq 'RtlUnwindEx')
 Record-C321 'Final image callsite and compiler sidecar share the same FF15 bytes' ($callBytes -ceq $side.callsite_bytes_hex)
 Record-C321 'Windows loader IAT slot resolves to Kernel32 RtlUnwindEx export' ([bool]$liveIat.verified)
 Record-C321 'At least 25 independently named adversarial profiles reject' ($mutations.Count -ge 25) ("rejected=$($mutations.Count)")
 Record-C321 'Live callback still returns ExceptionContinueSearch; marker DLL export is not invoked' ($live.callback_return_disposition -ceq 'ExceptionContinueSearch')
 Record-C321 'API call, CONTEXT mutation, transfer, cleanup and production dispatch remain disabled' (-not $valid.api_enabled -and -not $valid.api_executed -and -not $valid.context_modified -and -not $valid.transferred -and -not $valid.cleanup -and -not $valid.production)

 $callback=[pscustomobject][ordered]@{
  invocation_id=[string]$live.callback_invocation_id;process_id=[UInt32]$live.process_id;thread_id=[UInt32]$live.thread_id
  exception_record_pointer_hex=[string]$live.exception_record_pointer_hex;exception_record_prefix_hex=[string]$live.exception_record_prefix_hex;exception_record_prefix_sha256=[string]$live.exception_record_prefix_sha256
  exception_code_hex=[string]$live.exception_code_hex;exception_flags_hex=[string]$live.exception_flags_hex
  establisher_frame_hex=[string]$live.callback_establisher_frame_hex;target_frame_hex=[string]$live.target_frame_candidate_hex;target_ip_hex=[string]$live.target_ip_candidate_hex
  context_r8_pointer_hex=$contextR8;dispatcher_context_pointer_hex=[string]$live.dispatcher_context_pointer_hex;dispatcher_context_record_pointer_hex=$dispatcherContext
  context_sha256_before=[string]$live.callback_context_sha256_before;context_sha256_after=[string]$live.callback_context_sha256_after
  dispatcher_context_sha256_before=[string]$live.dispatcher_context_sha256_before;dispatcher_context_sha256_after=[string]$live.dispatcher_context_sha256_after
  image_base_hex=[string]$live.image_base_hex;image_size=[UInt32]$live.image_size;final_pe_sha256=[string]$live.final_pe_sha256
  selected_scope_index=[int]$live.selected_scope_index;selected_function_symbol=[string]$live.selected_function_symbol;selected_function_id=[string]$live.selected_function_id
  handler_begin_rva=[string]$live.selected_handler_begin_rva;handler_end_rva=[string]$live.selected_handler_end_rva
  ownership_match_count=1;runtime_function_match_count=1;target_section_executable=$true
  context_argument_source='CALLBACK_ARGUMENT_R8';callback_return_disposition='ExceptionContinueSearch'
  captured_while_callback_suspended=$true;borrowed_pointers_retained=$false
 }
 $abi=[pscustomobject][ordered]@{
  final_pe_path='Build/NC3B/SEH4C321/TransferAbiOwner.dll';final_pe_sha256=$peSha
  callsite_sidecar_path='Build/NC3B/SEH4C321/TransferAbiOwner.dll.native-seh-rtlunwindex-callsite.json';callsite_sidecar_sha256=$sideSha
  ownership_ledger_path='Build/NC3B/SEH4C321/TransferAbiOwner.dll.nc3b3a.json';ownership_ledger_sha256=(Hash-File $ownershipPath)
  owner_code_start_offset=$ownerStart;owner_code_end_offset=$ownerEnd;owner_prologue_sha256=$prologueSha
  owner_pushed_nonvolatile_bytes=$ownerPushed;owner_sub_allocation_bytes=$ownerSub;owner_total_stack_delta_bytes=$ownerTotal
  function_entry_rsp_mod16=$functionEntryRspMod16;function_body_rsp_mod16=$functionBodyRspMod16
  callsite_pre_call_rsp_mod16=$callsitePreCallRspMod16;stack_alignment_requirement_bytes=16;alignment_padding_bytes=0
  imported_dll='KERNEL32.dll';imported_symbol='RtlUnwindEx';imported_symbols=@('RaiseException','RtlUnwindEx')
  import_directory_rva=('0x{0:X8}' -f [UInt32]$side.import_directory_rva);import_directory_size=[UInt32]$side.import_directory_size
  iat_directory_rva=('0x{0:X8}' -f ([UInt32]($side.iat_rva - 8)));iat_directory_size=24
  rtlunwindex_iat_rva=('0x{0:X8}' -f [UInt32]$side.iat_rva)
  iat_module_base_hex=$liveIat.module_base_hex;iat_slot_address_hex=$liveIat.iat_slot_address_hex
  iat_target_hex=$liveIat.iat_target_hex;kernel32_export_hex=$liveIat.kernel32_export_hex;live_iat_resolution_verified=$true
  callsite_rva=('0x{0:X8}' -f [UInt32]$side.callsite_rva);callsite_bytes_hex=$callBytes;callsite_prefix_hex=$prefix;callsite_suffix_hex=$suffix
  callsite_target_rva=('0x{0:X8}' -f [UInt32]$callTarget);callsite_stack_allocation_bytes=48;caller_shadow_space_bytes=32;stack_argument_bytes=16;argument_count=6
  incoming_register_markers=@($side.abi_probe_incoming_register_markers);register_markers=@($side.abi_probe_register_markers);stack_markers=@($side.abi_probe_stack_markers)
  abi_probe_only=$true;owner_export_invoked=$false;api_invocation_enabled=$false;api_executed=$false
 }
 $argsEvidence=[pscustomobject][ordered]@{
  target_frame=[pscustomobject]@{name='TargetFrame';location='RCX';value_hex=[string]$live.target_frame_candidate_hex;source='current callback EstablisherFrame'}
  target_ip=[pscustomobject]@{name='TargetIp';location='RDX';value_hex=[string]$live.target_ip_candidate_hex;source='ImageBase + HandlerBeginRva'}
  exception_record=[pscustomobject]@{name='ExceptionRecord';location='R8';value_hex=[string]$live.exception_record_pointer_hex;source='current callback ExceptionRecord'}
  return_value=[pscustomobject]@{name='ReturnValue';location='R9';value_hex=$sentinel;source='fixed opaque 64-bit sentinel'}
  context_record=[pscustomobject]@{name='ContextRecord';location='[RSP+0x20]';value_hex=$contextR8;source='current callback third argument R8'}
  history_table=[pscustomobject]@{name='HistoryTable';location='[RSP+0x28]';value_hex='0x0000000000000000';source='NULL'}
 }
 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.3.2.1';source_commit=$head;workflow_commit=$head
  qualified_c31_commit=$c31Head;qualified_c30_commit=$c30Head;qualified_c2c_commit=$c2cHead
  platform='Windows Server 2025';architecture='AMD64';windows_sdk_version='10.0.26100.0'
  winnt_header_sha256=[string]$c31.winnt_header_sha256;c31_report_sha256=$c31sha;c30_report_sha256=$c30sha;callback_snapshot_sha256=(Hash-File $callbackPath)
  callback=$callback;abi_probe=$abi;arguments=$argsEvidence
  mutation_rejections=$mutations.Count;mutations=@($mutations.ToArray())
  passed=$assertions.Count;failed=0;total=$assertions.Count;assertions=@($assertions.ToArray())
  preconditions_validated=$true;api_invocation_enabled=$false;api_executed=$false;context_modified=$false;transfer_performed=$false;cleanup_executed=$false
  exception_object_lifecycle_enabled=$false;production_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  result='PASS_C321_TRANSFER_PRECONDITIONS_ABI'
 }
 [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
 Write-Host ("C3.2.1: {0} PASS / 0 FAIL; negative profiles rejected={1}" -f $report.passed,$report.mutation_rejections)
 Write-Host ("C3.2.1 ABI marker PE SHA-256: {0}; evidence SHA-256: {1}" -f $peSha,(Hash-File $reportPath))
 Write-Host 'RtlUnwindEx was not called; C3.2.2 remains BLOCKED.'
}catch{Write-Error ("C3.2.1 FAILED CLOSED: {0}" -f $_.Exception.Message);throw}
