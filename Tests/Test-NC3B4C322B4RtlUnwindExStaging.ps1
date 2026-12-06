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
$build=Join-Path $root 'Build\NC3B\SEH4C323B4'
$baseSource=Join-Path $baseBuild 'CatchScopeOwner-C322A.shar'
$baseHandlerMap=Join-Path $baseBuild 'handler-map-C322A.json'
$baseScopeMap=Join-Path $baseBuild 'scope-map-C322A.json'
$b3Dll=Join-Path $b3Build 'SharnouSehCallbackHelper.dll'
$b3Report=Join-Path $b3Build 'b3-callback-helper-abi-evidence.json'
$sourcePath=Join-Path $build 'CatchScopeOwner-C323B4.shar'
$handlerMapPath=Join-Path $build 'handler-map-C323B4.json'
$scopeMapPath=Join-Path $build 'scope-map-C323B4.json'
$dll=Join-Path $build 'SharnouSehRtlUnwindExStaging.dll'
$b4SidecarPath=$dll+'.native-seh-b4-rtlunwindex-staging.json'
$reportPath=Join-Path $build 'b4-rtlunwindex-staging-evidence.json'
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

try{
    foreach($p in @($compiler,$peVerifier,$ownershipVerifier,$baseSource,$baseHandlerMap,$baseScopeMap,$b3Dll,$b3Report)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('Required predecessor/input is missing: '+$p)}}
    $b3=Get-Content -LiteralPath $b3Report -Raw|ConvertFrom-Json
    if([string]$b3.source_head_sha -cne $head -or [string]$b3.disposition -cne 'PASS_B3_CALLBACK_HELPER_ABI' -or [int]$b3.failed -ne 0 -or [int]$b3.passed -ne [int]$b3.test_count -or [string]$b3.generated_pe_sha256 -cne (Get-Sha256 $b3Dll)){throw 'B.4 requires the freshly qualified B.3 callback/helper predecessor on this exact SHA.'}
    Record-Result 'B.3 exact-head predecessor and generated DLL SHA-256 revalidated' $true

    New-Item -ItemType Directory -Path $build -Force|Out-Null
    foreach($p in @($dll,$reportPath,$b4SidecarPath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
    $aDll=Join-Path $baseBuild 'CatchScopeOwner-C322A.dll'
    $aContract=$aDll+'.native-seh-landing-contract.json'
    $aLivePath=Join-Path $baseBuild 'c3-2-2-a-live-frame-evidence.json'
    $aC31Path=Join-Path $baseBuild 'c3-1-catch-scope-selection-c322a-evidence.json'
    $aNativePath=$aDll+'.native-seh-personality.json'
    foreach($p in @($aDll,$aContract,$aLivePath,$aC31Path,$aNativePath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('Required accepted C3.2.2-A predecessor input missing: '+$p)}}
    $ac=Get-Content -LiteralPath $aContract -Raw|ConvertFrom-Json;$al=Get-Content -LiteralPath $aLivePath -Raw|ConvertFrom-Json;$ac31=Get-Content -LiteralPath $aC31Path -Raw|ConvertFrom-Json;$an=Get-Content -LiteralPath $aNativePath -Raw|ConvertFrom-Json
    foreach($doc in @($ac,$al,$ac31,$an)){if([string]$doc.source_commit -cne $head){throw 'C3.2.2-A/C3.1 predecessor source SHA mismatch.'}}
    if($al.result -cne 'PASS_C322A_LIVE_FRAME_BINDING' -or -not $al.callback_context_unmodified -or -not $al.dispatcher_context_unmodified -or $al.callback_observation_count -ne 1 -or $ac31.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION' -or $ac31.selected_scope_index -ne 2 -or $ac31.selected_function_symbol -cne 'CatchSiblingLow'){throw 'C3.2.2-A/C3.1 live-frame or catch-selection evidence is not accepted.'}
    if($ac.api_invocation_enabled -or $ac.api_executed -or $ac.context_modified -or $ac.transfer_performed -or $ac.cleanup_executed -or $ac.final_pe_sha256 -cne (Get-Sha256 $aDll)){throw 'C3.2.2-A predecessor safety or DLL digest validation failed.'}
    Record-Result 'C3.2.2-A live-frame/landing and C3.1 catch-selection remain exact-head and disabled' $true

    $baseText=[IO.File]::ReadAllText($baseSource)
    if($baseText -match '(?m)^\s*export\s+fn\s+SharnouSehPersonalityNonleaf\b'){throw 'A fixture unexpectedly contains the B.2 callback.'}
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
    if([int]$map.schema_version -ne 1 -or @($map.handlers).Count -ne 1 -or [string]$map.handlers[0].function_symbol -cne 'PersonalityHandlerOwner' -or [string]$map.handlers[0].handler_kind -cne 'EHANDLER'){throw 'B.4 fixture must inherit exactly one C3.2.2-A EHANDLER mapping.'}
    $map.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
    [IO.File]::WriteAllText($handlerMapPath,($map|ConvertTo-Json -Depth 12),$utf8)
    Copy-Item -LiteralPath $baseScopeMap -Destination $scopeMapPath -Force
    $env:SHARNOU_EXACT_HEAD_SHA=$head
    & $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableInternalAbiTestIntrinsics -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -EnableNativeSehCallbackHelperAbiTest -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'B.4 compiler did not emit the staged DynamicLibrary.'}
    Record-Result 'Compiler emits B.4 callback/helper DynamicLibrary and quarantined staging island' $true
    & $peVerifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    Record-Result 'Independent PE verifier accepts B.4 output' $true
    & $ownershipVerifier -ImagePath $dll -LedgerPath ($dll+'.nc3b3a.json') -ExpectedHeadSha $head
    Record-Result 'Independent ownership verifier accepts B.4 output' $true

    $pe=Read-Pe $dll
    $ledger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($dll+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    $landing=Get-Content -LiteralPath ($dll+'.native-seh-landing-contract.json') -Raw|ConvertFrom-Json
    $raise=Get-Content -LiteralPath ($dll+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $legacy=Get-Content -LiteralPath ($dll+'.native-seh-rtlunwindex-callsite.json') -Raw|ConvertFrom-Json
    if(-not(Test-Path -LiteralPath $b4SidecarPath -PathType Leaf)){throw 'B.4 staging sidecar was not emitted.'}
    $b4=Get-Content -LiteralPath $b4SidecarPath -Raw|ConvertFrom-Json
    foreach($doc in @($ledger,$link,$landing,$raise,$legacy)){if([string]$doc.source_commit -cne $head){throw 'Generated predecessor/B.4 sidecar source SHA mismatch.'}}
    Record-Result 'B.4 and inherited sidecars are exact-head bound' $true

    if([string]$b4.schema_id -cne 'SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_EVIDENCE' -or [string]$b4.milestone -cne 'NC.3B.4C.3.2.2-B.4' -or [string]$b4.source_commit -cne $head -or [string]$b4.final_pe_sha256 -cne (Get-Sha256 $dll) -or [string]$b4.owner_symbol -cne 'SharnouSehCallbackHelper'){throw 'B.4 staging sidecar identity, source, owner or final PE hash is invalid.'}
    foreach($flag in @('api_invocation_enabled','api_executed','dispatcher_invocation_enabled','context_modified','control_transfer_performed','catch_landing_executed','cleanup_executed','exception_object_lifecycle_enabled','cpuid_executed','xgetbv_executed')){if([bool]$b4.$flag){throw ('Forbidden B.4 action flag is enabled: '+$flag)}}
    if([int]$b4.argument_count -ne 6 -or [int]$b4.callsite_stack_allocation_bytes -ne 48 -or [int]$b4.caller_shadow_space_bytes -ne 32 -or [int]$b4.stack_argument_bytes -ne 16 -or [int]$b4.stack_argument_offsets[0] -ne 0x20 -or [int]$b4.stack_argument_offsets[1] -ne 0x28 -or -not $b4.call_area_restored){throw 'B.4 six-argument 48-byte call-area metadata is invalid.'}
    if([int]$b4.helper_body_rsp_mod16 -ne 0 -or [int]$b4.pre_call_rsp_mod16 -ne 0 -or [int]$b4.function_entry_rsp_mod16 -ne 8 -or ([int]$b4.helper_pushed_nonvolatile_bytes+[int]$b4.helper_sub_allocation_bytes) -ne [int]$b4.helper_stack_delta_bytes){throw 'B.4 stack alignment derivation failed.'}
    if([string]$b4.call_instruction -cne 'FF 15 disp32 ; call qword ptr [rip+disp32]' -or
       [string]$b4.imported_dll -cne 'KERNEL32.dll' -or [string]$b4.imported_symbol -cne 'RtlUnwindEx' -or
       [int]$b4.iat_slot_offset -ne 0xA8 -or [string]$b4.callsite_bytes_hex -notmatch '^ff15[a-f0-9]{8}$'){
        throw 'B.4 call instruction, import symbol, IAT slot or raw callsite encoding is invalid.'
    }

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){
        throw 'B.4 sidecar does not identify the exact KERNEL32 RtlUnwindEx FF15 callsite/IAT slot.'
    }
    Record-Result 'B.4 call metadata identifies exact KERNEL32 RtlUnwindEx import and +0xA8 IAT slot' $true
    Record-Result 'B.4 staging sidecar binds final PE and 48-byte call-area alignment' $true

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){throw 'B.4 call instruction, import symbol, IAT slot or raw callsite encoding is invalid.'}

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){
        throw 'B.4 sidecar does not identify the exact KERNEL32 RtlUnwindEx FF15 callsite/IAT slot.'
    }
    Record-Result 'B.4 call metadata identifies exact KERNEL32 RtlUnwindEx import and +0xA8 IAT slot' $true
    Record-Result 'B.4 staging sidecar binds final PE and 48-byte call-area alignment' $true

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){
        throw 'B.4 call instruction, import symbol, IAT slot or raw callsite encoding is invalid.'
    }

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){
        throw 'B.4 sidecar does not identify the exact KERNEL32 RtlUnwindEx FF15 callsite/IAT slot.'
    }
    Record-Result 'B.4 call metadata identifies exact KERNEL32 RtlUnwindEx import and +0xA8 IAT slot' $true
    Record-Result 'B.4 staging sidecar binds final PE and 48-byte call-area alignment' $true

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){throw 'B.4 call instruction, import symbol, IAT slot or raw callsite encoding is invalid.'}

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
){
        throw 'B.4 sidecar does not identify the exact KERNEL32 RtlUnwindEx FF15 callsite/IAT slot.'
    }
    Record-Result 'B.4 call metadata identifies exact KERNEL32 RtlUnwindEx import and +0xA8 IAT slot' $true
    Record-Result 'B.4 staging sidecar binds final PE and 48-byte call-area alignment' $true

    $cb=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    $hl=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper' -and $_.function_id -ceq [string]$b4.owner_function_id})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $hl.Count -ne 1 -or [int]($hl[0].handler_flags) -ne 0){throw 'B.4 helper/callback ownership and ordinary nonleaf link metadata are not unique.'}
    $callbackRow=$cb[0];$helperRow=$hf[0]
    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    $callbackIat=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIat=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIat.Count -ne 0 -or $helperIat.Count -ne 1 -or [int]$helperIat[0] -ne ($textStart+[int]$b4.callsite_code_offset)){throw 'B.4 must contain exactly one helper-owned FF15 call and no callback IAT call.'}
    Record-Result 'One helper-owned FF15 callsite exists; exported callback has no IAT call' $true

    $branchFile=$textStart+[int]$b4.branch_around_offset
    $callFile=$textStart+[int]$b4.callsite_code_offset
    if($pe.Bytes[$branchFile] -ne 0xE9){throw 'B.4 quarantine does not start with a near unconditional JMP.'}
    $branchDisp=[BitConverter]::ToInt32($pe.Bytes,$branchFile+1)
    $branchTarget=[Int64]$b4.branch_around_offset+5+[Int64]$branchDisp
    if($branchTarget -ne [Int64]$b4.quarantine_resume_offset -or [int]$b4.branch_around_offset+5 -ne [int]$b4.quarantine_start_offset -or [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or [int]$b4.quarantine_resume_offset -ne [int]$helperRow.normal_epilogue_start_offset){throw 'B.4 E9 does not skip the entire island to the helper epilogue.'}
    $edges=@($ledger.branch_edges)
    $incoming=@($edges|Where-Object {[string]$_.target_function_id -ceq [string]$helperRow.function_id -and [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset})
    $skip=@($edges|Where-Object {[string]$_.source_function_id -ceq [string]$helperRow.function_id -and [int]$_.source_offset -eq [int]$b4.branch_around_offset -and [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset})
    if($incoming.Count -ne 0 -or $skip.Count -ne 1){throw 'B.4 quarantine contains an inbound code edge or lacks the single skip edge.'}
    Record-Result 'B.4 raw JMP and compiler ledger prove the call island is unreachable by fallthrough or incoming edges' $true

    $callBytes=[byte[]]$pe.Bytes[$callFile..($callFile+5)]
    if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15){throw 'B.4 callsite is not FF 15 disp32.'}
    $callRva=[UInt64](0x1000+[int]$b4.callsite_code_offset)
    $callDisp=[BitConverter]::ToInt32($callBytes,2)
    $iatRva=[UInt64]([long]$callRva+6+[long]$callDisp)
    if($iatRva -ne [UInt64]$b4.iat_rva -or $iatRva -ne [UInt64]([long]$pe.Idata.Rva+0xA8)){throw 'B.4 FF15 displacement does not target the KERNEL32 RtlUnwindEx IAT slot.'}
    Record-Result 'B.4 direct import-indirect call decodes to KERNEL32 RtlUnwindEx IAT +0xA8' $true

    $o=@{context=$textStart+[int]$b4.context_load_offset;alloc=$textStart+[int]$b4.stack_allocation_offset;contextStore=$textStart+[int]$b4.context_store_offset;history=$textStart+[int]$b4.history_store_offset;frame=$textStart+[int]$b4.target_frame_load_offset;targetIp=$textStart+[int]$b4.target_ip_lea_offset;exception=$textStart+[int]$b4.exception_record_load_offset;retval=$textStart+[int]$b4.return_value_load_offset;restore=$textStart+[int]$b4.stack_restore_offset}
    $expected=@(
        @{p=$o.context;b=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp)));n='original ContextRecord load'},
        @{p=$o.alloc;b=[byte[]]@(0x48,0x83,0xEC,0x30);n='SUB RSP,48'},
        @{p=$o.contextStore;b=[byte[]]@(0x48,0x89,0x44,0x24,0x20);n='ContextRecord stack arg 5'},
        @{p=$o.history;b=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);n='NULL HistoryTable stack arg 6'},
        @{p=$o.frame;b=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp)));n='EstablisherFrame in RCX'},
        @{p=$o.exception;b=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp)));n='ExceptionRecord in R8'},
        @{p=$o.retval;b=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));n='64-bit ReturnValue in R9'},
        @{p=$o.restore;b=[byte[]]@(0x48,0x83,0xC4,0x30);n='ADD RSP,48'}
    )
    foreach($item in $expected){for($i=0;$i -lt $item.b.Length;$i++){if($pe.Bytes[$item.p+$i] -ne $item.b[$i]){throw ('B.4 raw instruction mismatch: '+$item.n)}}}
    if($o.alloc -ge $o.contextStore -or $o.contextStore -ge $o.history -or $o.history -ge $o.frame -or $o.frame -ge $o.targetIp -or $o.targetIp -ge $o.exception -or $o.exception -ge $o.retval -or $o.retval -ge $callFile -or $callFile+6 -gt $o.restore){throw 'B.4 six arguments are not staged in the required order before CALL.'}
    Record-Result 'Raw x64 bytes prove all six RtlUnwindEx arguments in exact source/order/locations' $true

    if($pe.Bytes[$o.targetIp] -ne 0x48 -or $pe.Bytes[$o.targetIp+1] -ne 0x8D -or $pe.Bytes[$o.targetIp+2] -ne 0x15){throw 'B.4 TargetIp is not RIP-relative LEA RDX.'}
    $targetDisp=[BitConverter]::ToInt32($pe.Bytes,$o.targetIp+3)
    $targetRva=[Int64](0x1000+[int]$b4.target_ip_lea_offset+7+[Int64]$targetDisp)
    if($targetRva -ne [Int64](0x1000+[int]$b4.landing_offset) -or [int]$b4.landing_offset -ne [int]$landing.landing_offset){throw 'B.4 TargetIp differs from the exact C3.2.2-A landing label.'}
    $landingOwner=@($ledger.functions|Where-Object {$_.function_id -ceq [string]$b4.landing_owner_function_id -and $_.symbol -ceq [string]$b4.landing_owner_symbol})
    if($landingOwner.Count -ne 1 -or [string]$b4.landing_owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 TargetIp is not owned by the mapped EHANDLER function.'}
    Record-Result 'RDX TargetIp resolves to the exact C3.2.2-A owner-local landing address' $true

    $importRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+120)
    $importSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+124)
    $iatDirRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+208)
    $iatDirSize=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$pe.OptionalOffset+212)
    if($importRva -ne [UInt32]$pe.Idata.Rva -or $importSize -ne 0x28 -or $iatDirRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iatDirSize -ne 0x18){throw 'B.4 PE import/IAT data directories do not match the two-symbol KERNEL32 contract.'}
    $desc=Convert-Rva $importRva 40 $pe.Sections $pe.Bytes.Length
    $iltRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc)
    $dllNameRva=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+12)
    $iatBase=[UInt32][BitConverter]::ToUInt32($pe.Bytes,$desc+16)
    $dllOff=Convert-Rva $dllNameRva 1 $pe.Sections $pe.Bytes.Length
    if((Read-AsciiZ $pe.Bytes $dllOff ($dllOff+[int]$pe.Idata.RawSize)) -cne 'KERNEL32.dll' -or $iatBase -ne [UInt32]([UInt64]$pe.Idata.Rva+0xA0) -or $iltRva -ne [UInt32]([UInt64]$pe.Idata.Rva+0xC0)){throw 'B.4 import descriptor does not bind to the expected KERNEL32 ILT/IAT.'}
    for($i=20;$i -lt 40;$i++){if($pe.Bytes[$desc+$i] -ne 0){throw 'B.4 PE contains a second non-null import descriptor.'}}
    $ilt=Convert-Rva $iltRva 24 $pe.Sections $pe.Bytes.Length
    $names=[Collections.Generic.List[string]]::new()
    for($i=0;$i -lt 2;$i++){$hintRva=[UInt32][BitConverter]::ToUInt64($pe.Bytes,$ilt+8*$i);if($hintRva -eq 0){throw 'B.4 ILT ended before two imported API names.'};$hint=Convert-Rva $hintRva 3 $pe.Sections $pe.Bytes.Length;$names.Add((Read-AsciiZ $pe.Bytes ($hint+2) ($hint+66)))}
    if(($names -join ',') -cne 'RaiseException,RtlUnwindEx'){throw 'B.4 import lookup table is not exactly RaiseException then RtlUnwindEx.'}
    Record-Result 'Raw PE import table binds KERNEL32.dll!RtlUnwindEx by name at the expected IAT slot' $true

    if([bool]$b4.api_invocation_enabled -or [bool]$b4.api_executed -or [bool]$legacy.api_invocation_enabled -or [bool]$legacy.api_executed -or [string]$legacy.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'B.4 or inherited C3.0 RtlUnwindEx probe crossed its disabled execution boundary.'}
    Record-Result 'B.4 and C3.0 RtlUnwindEx calls remain API-disabled and unexecuted' $true

    # After the static proof, execute only the ordinary callback path. The E9 skip
    # must bypass the entire staged island; no RtlUnwindEx invocation is attempted.
    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW');$get=$script:nativeMethods.GetMethod('GetProcAddress')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the B.4 DLL for the callback normal-path probe.'}
    $sentinels=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $ptrs=[Collections.Generic.List[IntPtr]]::new()
    foreach($name in $sentinels){$rva=Get-StringRva $pe $name;$address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva;if(($address -shr 32) -eq 0){throw 'B.4 runtime sentinel is not a full-width 64-bit pointer.'};$ptrs.Add([IntPtr]$address)}
    if(@($ptrs|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -ne 4){throw 'B.4 runtime sentinels are not distinct.'}
    $getArgs=[object[]]::new(2);$getArgs[0]=$script:nativeModule;$getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'B.4 callback export could not be resolved.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$ptrs[0];$p1=$ptrs[1];$p2=$ptrs[2];$p3=$ptrs[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('B.4 normal callback/helper path returned '+$correct+' instead of 1; quarantine branch did not preserve the normal path.')}
    Record-Result 'Windows direct callback returns normally while skipping the quarantined RtlUnwindEx island' $true
    $swapped=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    if($swapped -ne 0){throw 'B.4 callback/helper no longer rejects swapped B.3 pointer order.'}
    Record-Result 'B.4 normal callback path preserves B.3 pointer-order rejection behavior' $true
}catch{
    Record-Result 'B.4 six-argument RtlUnwindEx staging qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# B.4 must fail closed if its fully qualified B.3/C3.0/A predecessor profile is absent.
$negativeOut=Join-Path $build 'negative-b4-profile.dll';$negative=$false;$diagnostic=''
try{& $compiler -Source $sourcePath -Output $negativeOut -OutputKind DynamicLibrary -EnableNativeSehRtlUnwindExStagingTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath}
catch{$negative=$true;$diagnostic=[string]$_.Exception.Message}
if($negative -and $diagnostic.Contains('-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile') -and -not(Test-Path -LiteralPath $negativeOut)){
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $true
}else{
    Record-Result 'Reject B.4 without qualified B.3/C3.0/A prerequisites and emit no DLL' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $negativeOut)))
    if(Test-Path -LiteralPath $negativeOut){Remove-Item -LiteralPath $negativeOut -Force}
}

$total=$script:passed+$script:failed
Write-Host ('B.4 six-argument RtlUnwindEx staging qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 18){throw ('B.4 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_QUALIFICATION'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.4'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B4_RTLUNWINDEx_STAGING_QUARANTINED'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    predecessor_b3_source_sha=$head
    predecessor_b3_generated_pe_sha256=(Get-Sha256 $b3Dll)
    generated_pe_sha256=(Get-Sha256 $dll)
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    staging_sidecar_sha256=(Get-Sha256 $b4SidecarPath)
    staging_callsite_rva=[UInt32]$b4.callsite_rva
    staging_callsite_bytes_hex=[string]$b4.callsite_bytes_hex
    staging_iat_rva=[UInt32]$b4.iat_rva
    staging_target_ip_rva=[UInt32]$targetRva
    staging_owner_symbol=[string]$b4.owner_symbol
    staging_quarantine_start_offset=[int]$b4.quarantine_start_offset
    staging_quarantine_end_offset=[int]$b4.quarantine_end_offset
    staging_quarantine_resume_offset=[int]$b4.quarantine_resume_offset
    imported_dll='KERNEL32.dll'
    imported_symbol='RtlUnwindEx'
    argument_count=6
    argument_sources=@(
        [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'},
        [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_C3_2_2_A_OWNER_LOCAL_LANDING_LABEL'},
        [pscustomobject]@{position=3;location='R8';source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'},
        [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE'},
        [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'},
        [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE'}
    )
    call_area_allocation_bytes=48
    caller_shadow_space_bytes=32
    stack_argument_bytes=16
    stack_argument_offsets=@(0x20,0x28)
    helper_body_rsp_mod16=[int]$b4.helper_body_rsp_mod16
    pre_call_rsp_mod16=[int]$b4.pre_call_rsp_mod16
    call_area_restored=$true
    quarantine_proven=$true
    quarantine_proof='UNCONDITIONAL_E9_SKIP_NO_INBOUND_COMPILER_EDGE_NO_FALLTHROUGH'
    runtime_direct_callback_probe_executed=$true
    runtime_probe_did_not_invoke_rtlunwindex=$true
    runtime_correct_order_return=$correct
    runtime_swapped_pointer_return=$swapped
    api_invocation_enabled=$false
    api_executed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    compiler_sha256=(Get-Sha256 $compiler)
    pe_verifier_sha256=(Get-Sha256 $peVerifier)
    ownership_verifier_sha256=(Get-Sha256 $ownershipVerifier)
    test_sha256=(Get-Sha256 $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 $sourcePath)
    handler_map_sha256=(Get-Sha256 $handlerMapPath)
    scope_map_sha256=(Get-Sha256 $scopeMapPath)
    ownership_ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    unwind_link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    legacy_unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.4 evidence: PASS; assertions='+$total+'; RtlUnwindEx staged/quarantined; API not invoked.')
