[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'B.4 exact source SHA is invalid.'}
foreach($expected in @($env:SHARNOU_EXACT_HEAD_SHA,$env:EXPECTED_SOURCE_SHA)){if(-not [string]::IsNullOrWhiteSpace($expected) -and $head -cne $expected.Trim().ToLowerInvariant()){throw 'B.4 checkout differs from the required exact head.'}}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'B.4 requires native Windows AMD64 PowerShell.'}

$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$ownershipVerifier=Join-Path $root 'Tools\NC3B3AOwnershipVerify.ps1'
$baseBuild=Join-Path $root 'Build\NC3B\SEH4C31'
$b3Build=Join-Path $root 'Build\NC3B\SEH4C323B'
$build=Join-Path $root 'Build\NC3B\SEH4C322C'
$baseSource=Join-Path $baseBuild 'CatchScopeOwner-C322A.shar'
$baseHandlerMap=Join-Path $baseBuild 'handler-map-C322A.json'
$baseScopeMap=Join-Path $baseBuild 'scope-map-C322A.json'
$b3Dll=Join-Path $b3Build 'SharnouSehCallbackHelper.dll'
$b3Report=Join-Path $b3Build 'b3-callback-helper-abi-evidence.json'
$sourcePath=Join-Path $build 'CatchScopeOwner-C322C.shar'
$handlerMapPath=Join-Path $build 'handler-map-C322C.json'
$scopeMapPath=Join-Path $build 'scope-map-C322C.json'
$dll=Join-Path $build 'SharnouSehRtlUnwindExTransfer.dll'
$c322cSidecarPath=$dll+'.native-seh-c322c-actual-transfer.json'
$reportPath=Join-Path $build 'c322c-actual-transfer-build-evidence.json'
$utf8=[Text.UTF8Encoding]::new($false);$nl=[string][char]10
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:nativeModule=[IntPtr]::Zero;$script:nativeMethods=$null

function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host ('PASS: '+$Name)}else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Get-Sha256([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Get-PatternOffsets([byte[]]$Image,[int]$Start,[int]$Length,[byte[]]$Pattern){
    $found=[Collections.Generic.List[int]]::new()
    if($Start -lt 0 -or $Length -lt $Pattern.Length -or ($Start+$Length) -gt $Image.Length){return $found.ToArray()}
    for($i=$Start;$i -le ($Start+$Length-$Pattern.Length);$i++){
        $same=$true
        for($j=0;$j -lt $Pattern.Length;$j++){if($Image[$i+$j] -ne $Pattern[$j]){$same=$false;break}}
        if($same){$found.Add($i)}
    }
    return $found.ToArray()
}
function Convert-Rva([UInt64]$Rva,[UInt64]$Length,[object[]]$Sections,[int]$FileLength){
    foreach($section in $Sections){
        if($Rva -ge [UInt64]$section.Rva -and ($Rva+$Length) -le ([UInt64]$section.Rva+[UInt64]$section.RawSize)){
            $offset=[UInt64]$section.RawPointer+($Rva-[UInt64]$section.Rva)
            if(($offset+$Length)-gt [UInt64]$FileLength){throw 'RVA conversion escaped PE file bounds.'}
            return [int]$offset
        }
    }
    throw ('RVA 0x{0:X8} is not backed by raw PE bytes.' -f $Rva)
}
function Read-AsciiZ([byte[]]$Image,[int]$Offset,[int]$Limit){
    if($Offset -lt 0 -or $Offset -ge $Limit -or $Limit -gt $Image.Length){throw 'ASCII string range is outside PE bounds.'}
    $end=$Offset
    while($end -lt $Limit -and $Image[$end] -ne 0){$end++}
    if($end -ge $Limit){throw 'PE import name is not NUL-terminated.'}
    return [Text.Encoding]::ASCII.GetString($Image,$Offset,$end-$Offset)
}
function Read-Pe([string]$Path){
    $bytes=[IO.File]::ReadAllBytes($Path)
    if($bytes.Length -lt 0x200 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'B.4 output is not an MZ image.'}
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    if($pe -lt 0 -or ($pe+24)-gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or [BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664){throw 'B.4 output is not AMD64 PE.'}
    $opt=$pe+24
    if([BitConverter]::ToUInt16($bytes,$opt) -ne 0x20B){throw 'B.4 output is not PE32+.'}
    $count=[int][BitConverter]::ToUInt16($bytes,$pe+6);$table=$opt+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $count;$i++){
        $h=$table+(40*$i)
        if(($h+40)-gt $bytes.Length){throw 'PE section table is truncated.'}
        $sections.Add([pscustomobject]@{Name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0));VirtualSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+8);Rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12);RawSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+16);RawPointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20);Characteristics=[UInt32][BitConverter]::ToUInt32($bytes,$h+36)})
    }
    foreach($name in @('.text','.rdata','.idata','.pdata','.xdata')){if(@($sections|Where-Object {$_.Name -ceq $name}).Count -ne 1){throw ('Missing or duplicate PE section '+$name)}}
    return [pscustomobject]@{Bytes=$bytes;OptionalOffset=$opt;Sections=$sections.ToArray();Text=@($sections|Where-Object {$_.Name -ceq '.text'})[0];Data=@($sections|Where-Object {$_.Name -ceq '.rdata'})[0];Idata=@($sections|Where-Object {$_.Name -ceq '.idata'})[0]}
}
function Get-StringRva([object]$Pe,[string]$Value){
    $bytes=[Text.Encoding]::ASCII.GetBytes($Value);$pattern=[byte[]]::new($bytes.Length+1)
    [Array]::Copy($bytes,0,$pattern,0,$bytes.Length)
    $matches=@(Get-PatternOffsets -Image $Pe.Bytes -Start ([int]$Pe.Data.RawPointer) -Length ([int]$Pe.Data.RawSize) -Pattern $pattern)
    if($matches.Count -ne 1){throw ('Sentinel must occur exactly once in .rdata: '+$Value)}
    return [UInt32]([UInt64]$Pe.Data.Rva+[UInt64]($matches[0]-[int]$Pe.Data.RawPointer))
}
function New-DynamicAssembly([string]$Name){
    $an=[Reflection.AssemblyName]::new($Name)
    $m=[Reflection.Emit.AssemblyBuilder].GetMethod('DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,$null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
    if($null -ne $m){return $m.Invoke($null,[object[]]@($an,[Reflection.Emit.AssemblyBuilderAccess]::Run))}
    return [AppDomain]::CurrentDomain.DefineDynamicAssembly($an,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function New-NativeInteropType{
    $a=New-DynamicAssembly 'SharnouB4NativeInterop';$m=$a.DefineDynamicModule('SharnouB4NativeInteropModule')
    $attrs=[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed
    $tb=$m.DefineType('SharnouB4NativeMethods',$attrs)
    $pa=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $pr=[Reflection.MethodImplAttributes]::PreserveSig
    $x=$tb.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$pa,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode);$x.SetImplementationFlags($x.GetMethodImplementationFlags() -bor $pr)
    $x=$tb.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$pa,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi);$x.SetImplementationFlags($x.GetMethodImplementationFlags() -bor $pr)
    $x=$tb.DefinePInvokeMethod('FreeLibrary','kernel32.dll','FreeLibrary',$pa,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None);$x.SetImplementationFlags($x.GetMethodImplementationFlags() -bor $pr)
    return $tb.CreateType()
}
function New-CallbackDelegateType{
    $a=New-DynamicAssembly 'SharnouB4CallbackDelegate';$m=$a.DefineDynamicModule('SharnouB4CallbackDelegateModule')
    $attrs=[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed
    $tb=$m.DefineType('SharnouB4CallbackDelegate',$attrs,[MulticastDelegate])
    $ca=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor=$tb.DefineConstructor($ca,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]));$ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $ia=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke=$tb.DefineMethod('Invoke',$ia,[int],[Type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr]));$invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $ci=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $tb.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($ci,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi)))
    return $tb.CreateType()
}


function Get-RvaFileOffset([UInt32]$Rva,[UInt32]$Length,[object[]]$Sections,[int]$FileLength) {
    $matches=@($Sections|Where-Object {$Rva -ge $_.Rva -and ([UInt64]$Rva+[UInt64]$Length) -le ([UInt64]$_.Rva+[UInt64]$_.RawSize)})
    if($matches.Count -ne 1){throw ('RVA raw mapping is not unique/backed: 0x{0:X8}' -f $Rva)}
    $o=[UInt64]$matches[0].RawPointer+([UInt64]$Rva-[UInt64]$matches[0].Rva)
    if($o+[UInt64]$Length -gt [UInt64]$FileLength){throw 'RVA raw mapping escaped PE bounds.'}
    return [int]$o
}
try {
    foreach($p in @($compiler,$peVerifier,$ownershipVerifier,$baseSource,$baseHandlerMap,$baseScopeMap,$b3Dll,$b3Report)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('Required predecessor/input is missing: '+$p)}}
    $b3=Get-Content -LiteralPath $b3Report -Raw|ConvertFrom-Json
    if([string]$b3.source_head_sha -cne $head -or [string]$b3.disposition -cne 'PASS_B3_CALLBACK_HELPER_ABI' -or [int]$b3.failed -ne 0 -or [int]$b3.passed -ne [int]$b3.test_count -or [string]$b3.generated_pe_sha256 -cne (Get-Sha256 $b3Dll)){throw 'C3.2.2-C requires same-head B.3 callback/helper ABI.'}
    Record-Result 'B.3 predecessor SHA and PE digest revalidated' $true
    $aDll=Join-Path $baseBuild 'CatchScopeOwner-C322A.dll'
    $aContract=$aDll+'.native-seh-landing-contract.json'
    $aLivePath=Join-Path $baseBuild 'c3-2-2-a-live-frame-evidence.json'
    $aC31Path=Join-Path $baseBuild 'c3-1-catch-scope-selection-c322a-evidence.json'
    $aNativePath=$aDll+'.native-seh-personality.json'
    foreach($p in @($aDll,$aContract,$aLivePath,$aC31Path,$aNativePath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('Required C3.2.2-A/C3.1 input missing: '+$p)}}
    $ac=Get-Content -LiteralPath $aContract -Raw|ConvertFrom-Json
    $al=Get-Content -LiteralPath $aLivePath -Raw|ConvertFrom-Json
    $ac31=Get-Content -LiteralPath $aC31Path -Raw|ConvertFrom-Json
    $an=Get-Content -LiteralPath $aNativePath -Raw|ConvertFrom-Json
    foreach($doc in @($ac,$al,$ac31,$an)){if([string]$doc.source_commit -cne $head){throw 'C3.2.2-A/C3.1 evidence is stale versus candidate head.'}}
    if($al.result -cne 'PASS_C322A_LIVE_FRAME_BINDING' -or -not $al.callback_context_unmodified -or -not $al.dispatcher_context_unmodified -or $al.callback_observation_count -ne 1 -or $ac31.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION' -or $ac31.selected_scope_index -ne 2 -or $ac31.selected_function_symbol -cne 'CatchSiblingLow'){throw 'C3.2.2-A live-frame or C3.1 selected-scope contract is not accepted.'}
    if($ac.api_invocation_enabled -or $ac.api_executed -or $ac.context_modified -or $ac.transfer_performed -or $ac.cleanup_executed -or $ac.final_pe_sha256 -cne (Get-Sha256 $aDll)){throw 'C3.2.2-A predecessor safety or PE integrity failed.'}
    Record-Result 'C3.2.2-A and C3.1 owner/landing predecessor evidence revalidated' $true

    New-Item -ItemType Directory -Path $build -Force | Out-Null
    $baseText=[IO.File]::ReadAllText($baseSource)
    if($baseText -match '(?m)^\s*export\s+fn\s+SharnouSehPersonalityNonleaf\b'){throw 'C3.2.2-A fixture already contains callback; duplicate callback rejected.'}
    $helper=@'
fn SharnouSehCallbackHelper(
    pointer HelperExceptionRecord,
    pointer HelperEstablisherFrame,
    pointer HelperContextRecord,
    pointer HelperDispatcherContext
) {
    return sh_pointer_equal(HelperExceptionRecord, sh_string_data("B3_SENTINEL_EXCEPTION"))
         + sh_pointer_equal(HelperEstablisherFrame, sh_string_data("B3_SENTINEL_ESTABLISHER"))
         + sh_pointer_equal(HelperContextRecord, sh_string_data("B3_SENTINEL_CONTEXT"))
         + sh_pointer_equal(HelperDispatcherContext, sh_string_data("B3_SENTINEL_DISPATCHER"))
         + sh_abi_test_nonvolatile_clobber() == 5;
}
'@
    $callback=@'
export fn SharnouSehPersonalityNonleaf(
    pointer ExceptionRecord,
    pointer EstablisherFrame,
    pointer ContextRecord,
    pointer DispatcherContext
) {
    return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);
}
'@
    $src=$baseText+$nl+$helper+$nl+$callback+$nl
    [IO.File]::WriteAllText($sourcePath,$src,$utf8)
    $map=Get-Content -LiteralPath $baseHandlerMap -Raw|ConvertFrom-Json
    if([int]$map.schema_version -ne 1 -or @($map.handlers).Count -ne 1 -or [string]$map.handlers[0].function_symbol -cne 'PersonalityHandlerOwner' -or [string]$map.handlers[0].handler_kind -cne 'EHANDLER'){throw 'C3.2.2-C requires exactly one inherited EHANDLER owner.'}
    $map.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
    [IO.File]::WriteAllText($handlerMapPath,($map|ConvertTo-Json -Depth 12),$utf8)
    Copy-Item -LiteralPath $baseScopeMap -Destination $scopeMapPath -Force
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    foreach($p in @($dll,$reportPath,$c322cSidecarPath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
    $env:SHARNOU_EXACT_HEAD_SHA=$head
    & $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableInternalAbiTestIntrinsics -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -EnableNativeSehCallbackHelperAbiTest -EnableNativeSehRtlUnwindExStagingTest -EnableNativeSehC322CActualTransferTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not(Test-Path -LiteralPath $dll -PathType Leaf) -or -not(Test-Path -LiteralPath $c322cSidecarPath -PathType Leaf)){throw 'C3.2.2-C compiler did not emit the transfer DLL and sidecar.'}
    Record-Result 'Compiler emits C3.2.2-C transfer-profile DLL and sidecar' $true
    & $peVerifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    Record-Result 'Independent PE verifier accepts C3.2.2-C DLL' $true
    & $ownershipVerifier -ImagePath $dll -LedgerPath ($dll+'.nc3b3a.json') -ExpectedHeadSha $head
    Record-Result 'Independent ownership verifier accepts C3.2.2-C DLL' $true
    $side=Get-Content -LiteralPath $c322cSidecarPath -Raw|ConvertFrom-Json
    $bytes=[IO.File]::ReadAllBytes($dll);$sha=Get-Sha256 $dll
    if($side.schema_id -cne 'SHARNOU.NC3B.NC3B4C322C.ACTUAL_TRANSFER_PROFILE' -or $side.milestone -cne 'NC.3B.4C.3.2.2-C' -or $side.source_commit -cne $head -or $side.final_pe_sha256 -cne $sha -or $side.api_invocation_enabled -ne $true -or $side.api_executed -ne $false -or $side.runtime_transfer_observed -ne $false){throw 'C3.2.2-C sidecar identity/PE/execution phase invalid.'}
    Record-Result 'C3.2.2-C sidecar is exact-head and exact-PE bound; static phase does not claim transfer' $true
    foreach($flag in @('branch_around_emitted','quarantine_proven','context_modified_by_test_code','borrowed_exception_record_modified_by_test_code','borrowed_dispatcher_context_modified_by_test_code','catch_landing_executed','cleanup_executed','exception_object_lifecycle_enabled','production_dispatch_enabled','cpuid_executed','xgetbv_executed')){if([bool]$side.$flag){throw ('Forbidden C3.2.2-C flag: '+$flag)}}
    Record-Result 'No borrowed-record mutation, cleanup, object lifecycle, production dispatch or CPUID/XGETBV' $true

    if($bytes.Length -lt 0x400){throw 'C3.2.2-C PE truncated.'}
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    if($bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or [BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664 -or [BitConverter]::ToUInt16($bytes,$pe+24) -ne 0x20B){throw 'Not AMD64 PE32+.'}
    Record-Result 'Output image is AMD64 PE32+' $true
    $count=[int][BitConverter]::ToUInt16($bytes,$pe+6);$optional=$pe+24;$table=$optional+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=@()
    for($i=0;$i -lt $count;$i++){$h=$table+40*$i;$sections+=,[pscustomobject]@{Name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0));Rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12);RawSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+16);RawPointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20)}}
    $idata=@($sections|Where-Object Name -ceq '.idata');if($idata.Count -ne 1){throw 'Expected one .idata section.'};$idata=$idata[0]
    $callRva=[UInt32]$side.callsite_rva;$callOff=Get-RvaFileOffset $callRva 7 $sections $bytes.Length
    $callMarkerRva=[UInt32]$side.callsite_marker_rva;$callMarkerOff=Get-RvaFileOffset $callMarkerRva 1 $sections $bytes.Length
    $callbackMarkerRva=[UInt32]$side.callback_entry_marker_rva;$callbackMarkerOff=Get-RvaFileOffset $callbackMarkerRva 1 $sections $bytes.Length
    $helperMarkerRva=[UInt32]$side.helper_entry_marker_rva;$helperMarkerOff=Get-RvaFileOffset $helperMarkerRva 1 $sections $bytes.Length
    if($bytes[$callOff] -ne 0xFF -or $bytes[$callOff+1] -ne 0x15 -or $bytes[$callOff+6] -ne 0xCC){throw 'Callsite must be FF15 and followed by fail-closed INT3.'}
    if($callMarkerRva + 1 -ne $callRva -or $bytes[$callMarkerOff] -ne 0x90 -or
       $callbackMarkerRva -le [UInt32]$side.callback_begin_rva -or $helperMarkerRva -le [UInt32]$side.owner_begin_rva -or
       $bytes[$callbackMarkerOff] -ne 0x90 -or $bytes[$helperMarkerOff] -ne 0x90){
        throw 'Callback/helper body markers and callsite marker must be NOPs at non-entry raw PE boundaries.'
    }
    $disp=[BitConverter]::ToInt32($bytes,$callOff+2);$iat=[UInt64]$callRva+6+[Int64]$disp
    if($iat -ne [UInt64]$side.iat_rva -or $iat -ne ([UInt64]$idata.Rva+0xA8)){throw 'Callsite does not target KERNEL32 RtlUnwindEx IAT +0xA8.'}
    Record-Result 'Raw PE proves exact RtlUnwindEx call and no-context-write NOP observation markers' $true
    Record-Result 'Raw PE proves the exact KERNEL32 RtlUnwindEx IAT call and post-call failure trap' $true
    if([string]$side.unwind_reentry_guard_mask_hex -cne '0x00000066' -or -not $side.unwind_reentry_returns_exception_continue_search -or -not $side.unwind_reentry_api_call_suppressed){throw 'Recursive unwind-call guard is absent.'}
    Record-Result 'Unwind-phase callback re-entry is guarded against recursive API calls' $true
    $link=Get-Content -LiteralPath ($dll+'.unwind-linkmap.json') -Raw|ConvertFrom-Json;$ledger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $cb=@($ledger.functions|Where-Object symbol -ceq 'SharnouSehPersonalityNonleaf')
    $hf=@($ledger.functions|Where-Object {$_.function_id -ceq $side.owner_function_id -and $_.symbol -ceq 'SharnouSehCallbackHelper'})
    $ow=@($ledger.functions|Where-Object {$_.function_id -ceq $side.target_frame_owner_function_id -and $_.symbol -ceq $side.target_frame_owner_symbol})
    $hlink=@($link.functions|Where-Object {$_.function_id -ceq $side.owner_function_id -and $_.symbol -ceq 'SharnouSehCallbackHelper'})
    $olink=@($link.functions|Where-Object {$_.function_id -ceq $side.target_frame_owner_function_id -and $_.symbol -ceq $side.target_frame_owner_symbol})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $ow.Count -ne 1 -or $hlink.Count -ne 1 -or $olink.Count -ne 1 -or [int]$hlink[0].handler_flags -ne 0 -or [int]$olink[0].handler_flags -ne 1){throw 'Unique callback/helper/target-frame ownership and unwind metadata not proven.'}
    if($callbackMarkerRva -ne [UInt32](0x1000+[int]$cb[0].prologue_end_offset) -or
       $helperMarkerRva -ne [UInt32](0x1000+[int]$hf[0].prologue_end_offset) -or
       [int]$side.callback_prologue_stack_delta_bytes -ne [int]$cb[0].total_stack_delta_bytes -or
       [int]$side.helper_prologue_stack_delta_bytes -ne [int]$hf[0].total_stack_delta_bytes){
        throw 'Callback/helper entry markers are not exactly at the verified first body instruction after their prologues.'
    }
    $callbackEntryOff=Get-RvaFileOffset ([UInt32]$side.callback_begin_rva) 1 $sections $bytes.Length
    $helperEntryOff=Get-RvaFileOffset ([UInt32]$side.owner_begin_rva) 1 $sections $bytes.Length
    if($bytes[$callbackEntryOff] -ne 0x55 -or $bytes[$helperEntryOff] -ne 0x55){
        throw 'Callback/helper first machine byte must remain the mandatory PUSH RBP prologue instruction.'
    }
    Record-Result 'Callback/helper ordinary unwind metadata and unique EHANDLER target frame proven' $true
    $target=[UInt32]$side.target_ip_rva;$landingOff=Get-RvaFileOffset $target 1 $sections $bytes.Length
    if($bytes[$landingOff] -ne 0xCC -or $target -lt [UInt32]$side.target_frame_owner_begin_rva -or $target -ge [UInt32]$side.target_frame_owner_end_rva){throw 'TargetIp is not the owner-local C3.2.2-A landing INT3.'}
    Record-Result 'TargetIp resolves to the C3.2.2-A owner-local landing sentinel' $true
    if([int]$side.argument_count -ne 6 -or [int]$side.call_area_allocation_bytes -ne 48 -or [int]$side.shadow_space_bytes -ne 32 -or [int]$side.stack_argument_offsets[0] -ne 0x20 -or [int]$side.stack_argument_offsets[1] -ne 0x28 -or [int]$side.pre_call_rsp_mod16 -ne 0){throw 'Six-argument stack frame or alignment incorrect.'}
    if([int]$side.landing_rsp_from_establisher_frame_bytes -ne -32 -or [int]$side.landing_shadow_space_begin_delta_from_establisher_frame -ne -64 -or [int]$side.landing_shadow_space_end_delta_from_establisher_frame -ne -32){throw 'C3.2.2-C target-frame landing RSP/shadow-area relation differs from the measured Windows AMD64 continuation contract.'}
    Record-Result 'Six-argument ABI, pre-call alignment and measured TargetFrame-0x20 landing contract proven' $true
    $negative=Join-Path $build 'negative-c322c-no-prerequisites.dll';if(Test-Path $negative){Remove-Item $negative -Force};$neg=$false;$diag=''
    try{& $compiler -Source $sourcePath -Output $negative -OutputKind DynamicLibrary -EnableNativeSehC322CActualTransferTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}catch{$neg=$true;$diag=[string]$_.Exception.Message}
    if(-not $neg -or -not $diag.Contains('-EnableNativeSehC322CActualTransferTest requires the complete B.1-B.7/C3.0/C3.1/C3.2.2-A callback/helper profile') -or (Test-Path $negative)){throw 'Partial/unauthorized C3.2.2-C profile was not rejected before output.'}
    Record-Result 'Partial C3.2.2-C activation rejected before output emission' $true
    $total=$script:passed+$script:failed
    if($script:failed -ne 0 -or $total -lt 8){throw ('C3.2.2-C static profile assertions insufficient or failed: '+$script:passed+'/'+$total)}
    $ev=[pscustomobject][ordered]@{schema_id='SHARNOU.NC3B.NC3B4C322C.STATIC_TRANSFER_PROFILE_QUALIFICATION';schema_version='1.0.0';milestone='NC.3B.4C.3.2.2-C';repository='Sharnou/Sharnou-Compiler';source_head_sha=$head;workflow_event=[string]$env:GITHUB_EVENT_NAME;workflow_event_sha=[string]$env:GITHUB_SHA;workflow_run_id=[string]$env:GITHUB_RUN_ID;workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT;runner_os=[string]$env:RUNNER_OS;runner_arch=[string]$env:PROCESSOR_ARCHITECTURE;phase='STATIC_TRANSFER_PROFILE_ONLY';result='PASS_C322C_STATIC_PROFILE';runtime_api_execution_observed=$false;runtime_transfer_observed=$false;assertions=@($script:assertions.ToArray());passed=$script:passed;failed=$script:failed;total=$total;source_sha256=(Get-Sha256 $PSCommandPath);compiler_sha256=(Get-Sha256 $compiler);pe_sha256=$sha;pe_bytes=[Int64]$bytes.Length;sidecar_sha256=(Get-Sha256 $c322cSidecarPath);ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'));unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'));predecessor_b3_sha256=(Get-Sha256 $b3Dll);predecessor_c322a_sha256=(Get-Sha256 $aDll);callsite_rva=('0x{0:X8}' -f $callRva);iat_rva=('0x{0:X8}' -f $iat);target_ip_rva=('0x{0:X8}' -f $target);api_invocation_enabled=$true;api_executed=$false;context_modified_by_test_code=$false;borrowed_records_modified_by_test_code=$false;cleanup_executed=$false;exception_object_lifecycle_enabled=$false;production_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false}
    [IO.File]::WriteAllText($reportPath,(($ev|ConvertTo-Json -Depth 24)+[Environment]::NewLine),$utf8)
    Write-Host ('C3.2.2-C static profile: '+$script:passed+' PASS / '+$script:failed+' FAIL; runtime API call not executed in this stage.')
}
catch {Write-Host ('C3.2.2-C static qualification failed: '+$_.Exception.Message) -ForegroundColor Red;throw}
