[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'B.3 source HEAD is not a valid exact 40-character SHA.'}
foreach($expected in @($env:SHARNOU_EXACT_HEAD_SHA,$env:EXPECTED_SOURCE_SHA)){
    if(-not [string]::IsNullOrWhiteSpace($expected) -and $head -cne $expected.Trim().ToLowerInvariant()){throw 'B.3 checkout differs from the required exact source head.'}
}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'B.3 runtime ABI probe requires native Windows AMD64 PowerShell.'
}

$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$ownershipVerifier=Join-Path $root 'Tools\NC3B3AOwnershipVerify.ps1'
$baseBuild=Join-Path $root 'Build\NC3B\SEH4C31'
$build=Join-Path $root 'Build\NC3B\SEH4C323B'
$baseSource=Join-Path $baseBuild 'CatchScopeOwner-C322A.shar'
$baseHandlerMap=Join-Path $baseBuild 'handler-map-C322A.json'
$baseScopeMap=Join-Path $baseBuild 'scope-map-C322A.json'
$sourcePath=Join-Path $build 'CatchScopeOwner-C323B.shar'
$handlerMapPath=Join-Path $build 'handler-map-C323B.json'
$scopeMapPath=Join-Path $build 'scope-map-C323B.json'
$dll=Join-Path $build 'SharnouSehCallbackHelper.dll'
$reportPath=Join-Path $build 'b3-callback-helper-abi-evidence.json'
$utf8=[Text.UTF8Encoding]::new($false)
$nl=[string][char]10
$script:passed=0
$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:nativeModule=[IntPtr]::Zero
$script:nativeMethods=$null

function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Get-Sha256([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Find-Bytes([byte[]]$Image,[int]$Start,[int]$Length,[byte[]]$Pattern){
    if($Start -lt 0 -or $Length -lt $Pattern.Length -or ($Start+$Length) -gt $Image.Length){return $false}
    for($i=$Start;$i -le ($Start+$Length-$Pattern.Length);$i++){
        $same=$true
        for($j=0;$j -lt $Pattern.Length;$j++){if($Image[$i+$j] -ne $Pattern[$j]){$same=$false;break}}
        if($same){return $true}
    }
    return $false
}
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
function Read-Pe([string]$Path){
    $bytes=[IO.File]::ReadAllBytes($Path)
    if($bytes.Length -lt 0x200 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'B.3 image is not an MZ image.'}
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    if($pe -lt 0 -or ($pe+24)-gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or [BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664){throw 'B.3 image is not an AMD64 PE image.'}
    $opt=$pe+24
    if([BitConverter]::ToUInt16($bytes,$opt) -ne 0x20B){throw 'B.3 image is not PE32+.'}
    $count=[int][BitConverter]::ToUInt16($bytes,$pe+6)
    $table=$opt+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $count;$i++){
        $h=$table+(40*$i)
        if(($h+40)-gt $bytes.Length){throw 'PE section table is truncated.'}
        $sections.Add([pscustomobject]@{
            Name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            VirtualSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+8)
            Rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12)
            RawSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+16)
            RawPointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20)
            Characteristics=[UInt32][BitConverter]::ToUInt32($bytes,$h+36)
        })
    }
    $text=@($sections|Where-Object {$_.Name -ceq '.text'})
    $data=@($sections|Where-Object {$_.Name -ceq '.rdata'})
    if($text.Count -ne 1 -or $data.Count -ne 1){throw 'B.3 PE must contain exactly one .text and one .rdata section.'}
    return [pscustomobject]@{Bytes=$bytes;OptionalOffset=$opt;Sections=$sections.ToArray();Text=$text[0];Data=$data[0]}
}
function Read-RuntimeFunctionAndUnwind([object]$Pe,[object]$LinkRow,[int]$ExpectedFlags=0,[UInt32]$ExpectedHandlerRva=0){
    $pdata=@($Pe.Sections|Where-Object {$_.Name -ceq '.pdata'})
    $xdata=@($Pe.Sections|Where-Object {$_.Name -ceq '.xdata'})
    if($pdata.Count -ne 1 -or $xdata.Count -ne 1){throw 'B.3 PE must contain exactly one .pdata and one .xdata section.'}
    if([UInt32]$pdata[0].VirtualSize -eq 0 -or [UInt32]$pdata[0].VirtualSize -gt [UInt32]$pdata[0].RawSize -or ([UInt32]$pdata[0].VirtualSize % 12) -ne 0){throw 'B.3 .pdata size is not an exact sequence of file-backed 12-byte records.'}
    $records=[Collections.Generic.List[object]]::new()
    $rows=[int]([UInt32]$pdata[0].VirtualSize/12)
    for($i=0;$i -lt $rows;$i++){
        $off=[int]$pdata[0].RawPointer+(12*$i)
        $begin=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off)
        $end=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+4)
        $unwind=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+8)
        if($begin -eq [UInt32]$LinkRow.begin_rva -and $end -eq [UInt32]$LinkRow.end_rva -and $unwind -eq [UInt32]$LinkRow.unwind_rva){
            $records.Add([pscustomobject]@{Index=$i;BeginRva=$begin;EndRva=$end;UnwindRva=$unwind})
        }
    }
    if($records.Count -ne 1){throw ('Expected exactly one raw RUNTIME_FUNCTION record for '+[string]$LinkRow.symbol+'.')}
    $row=$records[0]
    $off=Convert-Rva ([UInt32]$row.UnwindRva) 4 $Pe.Sections $Pe.Bytes.Length
    $h0=[byte]$Pe.Bytes[$off]
    $version=[int]($h0 -band 7)
    $flags=[int]($h0 -shr 3)
    $prologue=[int]$Pe.Bytes[$off+1]
    $count=[int]$Pe.Bytes[$off+2]
    $frame=[byte]$Pe.Bytes[$off+3]
    $frameReg=[int]($frame -band 0x0F)
    $frameOffset=[int]($frame -shr 4)
    $slotCount=$count+($count%2)
    $recordLength=4+(2*$slotCount)
    if(($flags -band 1)-ne 0){$recordLength+=4}
    $infoOff=Convert-Rva ([UInt32]$row.UnwindRva) ([UInt64]$recordLength) $Pe.Sections $Pe.Bytes.Length
    if($version -ne 1 -or $flags -ne $ExpectedFlags -or $prologue -lt 1 -or $count -lt 1 -or $frameReg -ne 5 -or $frameOffset -ne 15){
        throw ('Invalid UNWIND_INFO header for '+[string]$LinkRow.symbol+'.')
    }
    $handler=[UInt32]0
    if(($flags -band 1)-ne 0){
        $handler=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$infoOff+$recordLength-4)
        if($ExpectedHandlerRva -eq 0 -or $handler -ne $ExpectedHandlerRva){throw 'EHANDLER RVA mismatch.'}
    } elseif($ExpectedHandlerRva -ne 0){throw 'Expected EHANDLER is absent.'}
    $pushRegs=[Collections.Generic.List[int]]::new()
    $decoded=[Collections.Generic.List[object]]::new()
    $slot=0
    while($slot -lt $count){
        $slotOff=$infoOff+4+(2*$slot)
        $codeOffset=[int]$Pe.Bytes[$slotOff]
        $opByte=[byte]$Pe.Bytes[$slotOff+1]
        $op=[int]($opByte -band 0x0F)
        $opInfo=[int]($opByte -shr 4)
        $decoded.Add([pscustomobject]@{CodeOffset=$codeOffset;Operation=$op;OpInfo=$opInfo;Slot=$slot})
        if($op -eq 0){$pushRegs.Add($opInfo);$slot++}
        elseif($op -eq 1){if($opInfo -eq 0){$slot+=2}else{$slot+=3}}
        elseif($op -eq 4 -or $op -eq 8){$slot+=2}
        elseif($op -eq 5 -or $op -eq 9){$slot+=3}
        else{$slot++}
    }
    if($slot -ne $count){throw ('UNWIND_INFO operation spans beyond declared code slots for '+[string]$LinkRow.symbol+'.')}
    return [pscustomobject]@{
        Symbol=[string]$LinkRow.symbol;PdataIndex=[int]$row.Index;BeginRva=$row.BeginRva;EndRva=$row.EndRva
        UnwindRva=$row.UnwindRva;Version=$version;Flags=$flags;PrologueSize=$prologue;UnwindCodeCount=$count
        FrameRegister=$frameReg;FrameOffset=$frameOffset;HandlerRva=$handler;RawUnwindOffset=$infoOff
        PushRegisterNumbers=$pushRegs.ToArray();DecodedCodes=$decoded.ToArray()
    }
}
function Read-Exports([object]$Pe){
    $rva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$Pe.OptionalOffset+112)
    $size=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$Pe.OptionalOffset+116)
    if($rva -eq 0 -or $size -lt 40){throw 'PE export directory is absent.'}
    $off=Convert-Rva $rva 40 $Pe.Sections $Pe.Bytes.Length
    $fc=[int][BitConverter]::ToUInt32($Pe.Bytes,$off+20)
    $nc=[int][BitConverter]::ToUInt32($Pe.Bytes,$off+24)
    if($fc -lt 1 -or $fc -gt 4096 -or $nc -lt 1 -or $nc -gt 4096){throw 'PE export counts are outside bounds.'}
    $fo=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+28)) ([UInt64](4*$fc)) $Pe.Sections $Pe.Bytes.Length
    $no=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+32)) ([UInt64](4*$nc)) $Pe.Sections $Pe.Bytes.Length
    $oo=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+36)) ([UInt64](2*$nc)) $Pe.Sections $Pe.Bytes.Length
    $edata=@($Pe.Sections|Where-Object {$_.Name -ceq '.edata'})
    if($edata.Count -ne 1){throw 'PE export section is missing.'}
    $limit=[int]($edata[0].RawPointer+$edata[0].RawSize)
    $result=[Collections.Generic.Dictionary[string,UInt32]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt $nc;$i++){
        $nameRva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$no+4*$i)
        $nameOff=Convert-Rva $nameRva 1 $Pe.Sections $Pe.Bytes.Length
        $end=$nameOff
        while($end -lt $limit -and $Pe.Bytes[$end] -ne 0){$end++}
        if($end -ge $limit){throw 'PE export name is not NUL-terminated.'}
        $name=[Text.Encoding]::ASCII.GetString($Pe.Bytes,$nameOff,$end-$nameOff)
        $ord=[UInt16][BitConverter]::ToUInt16($Pe.Bytes,$oo+2*$i)
        if($ord -ge $fc){throw 'PE export ordinal exceeds the export address table.'}
        $target=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$fo+4*$ord)
        if($result.ContainsKey($name)){throw 'PE export table contains a duplicate name.'}
        $result.Add($name,$target)
    }
    return $result
}
function Get-StringRva([object]$Pe,[string]$Value){
    $valueBytes=[Text.Encoding]::ASCII.GetBytes($Value)
    $pattern=[byte[]]::new($valueBytes.Length+1)
    [Array]::Copy($valueBytes,0,$pattern,0,$valueBytes.Length)
    $matches=@(Get-PatternOffsets -Image $Pe.Bytes -Start ([int]$Pe.Data.RawPointer) -Length ([int]$Pe.Data.RawSize) -Pattern $pattern)
    if($matches.Count -ne 1){throw ('Sentinel string must occur exactly once in .rdata: '+$Value)}
    return [UInt32]([UInt64]$Pe.Data.Rva+[UInt64]($matches[0]-[int]$Pe.Data.RawPointer))
}
function New-DynamicAssembly([string]$Name){
    $assemblyName=[Reflection.AssemblyName]::new($Name)
    $method=[Reflection.Emit.AssemblyBuilder].GetMethod(
        'DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,
        $null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
    if($null -ne $method){return $method.Invoke($null,[object[]]@($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run))}
    return [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function New-NativeInteropType{
    $assembly=New-DynamicAssembly 'SharnouB3NativeInterop'
    $module=$assembly.DefineDynamicModule('SharnouB3NativeInteropModule')
    $attrs=[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed
    $tb=$module.DefineType('SharnouB3NativeMethods',$attrs)
    $pinvoke=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve=[Reflection.MethodImplAttributes]::PreserveSig
    $load=$tb.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$pinvoke,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
    $load.SetImplementationFlags($load.GetMethodImplementationFlags() -bor $preserve)
    $get=$tb.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$pinvoke,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi)
    $get.SetImplementationFlags($get.GetMethodImplementationFlags() -bor $preserve)
    $free=$tb.DefinePInvokeMethod('FreeLibrary','kernel32.dll','FreeLibrary',$pinvoke,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $free.SetImplementationFlags($free.GetMethodImplementationFlags() -bor $preserve)
    return $tb.CreateType()
}
function New-CallbackDelegateType{
    $assembly=New-DynamicAssembly 'SharnouB3CallbackDelegate'
    $module=$assembly.DefineDynamicModule('SharnouB3CallbackDelegateModule')
    $attrs=[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed
    $tb=$module.DefineType('SharnouB3CallbackDelegate',$attrs,[MulticastDelegate])
    $ctorAttrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor=$tb.DefineConstructor($ctorAttrs,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
    $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $invokeAttrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke=$tb.DefineMethod('Invoke',$invokeAttrs,[int],[Type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr]))
    $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $ctorInfo=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $attribute=[Reflection.Emit.CustomAttributeBuilder]::new($ctorInfo,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi))
    $tb.SetCustomAttribute($attribute)
    return $tb.CreateType()
}
function Invoke-Negative([string]$Name,[string]$Source,[string]$ExpectedText,[switch]$MalformedProfile){
    $src=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.shar')
    $out=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.dll')
    $mapPath=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.json')
    $map=Get-Content -LiteralPath $baseHandlerMap -Raw|ConvertFrom-Json
    $map.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
    [IO.File]::WriteAllText($mapPath,($map|ConvertTo-Json -Depth 12),$utf8)
    [IO.File]::WriteAllText($src,$Source+$nl,$utf8)
    $rejected=$false
    $diagnostic=''
    try{
        if($MalformedProfile){
            & $compiler -Source $src -Output $out -OutputKind DynamicLibrary -EnableNativeSehCallbackHelperAbiTest -UnwindHandlerMapPath $mapPath -UnwindScopeMapPath $baseScopeMap
        }else{
            & $compiler -Source $src -Output $out -OutputKind DynamicLibrary -EnableInternalAbiTestIntrinsics -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -EnableNativeSehCallbackHelperAbiTest -UnwindHandlerMapPath $mapPath -UnwindScopeMapPath $baseScopeMap
        }
    }catch{$rejected=$true;$diagnostic=[string]$_.Exception.Message}
    $noOutput=-not(Test-Path -LiteralPath $out)
    $expected=$rejected -and $diagnostic.Contains($ExpectedText)
    if($expected -and $noOutput){Record-Result $Name $true}
    else{Record-Result $Name $false ('Expected compiler diagnostic fragment=['+$ExpectedText+']; actual=['+$diagnostic+']; output_absent='+$noOutput)}
    foreach($p in @($src,$out,$mapPath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
}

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

try{
    foreach($required in @($compiler,$peVerifier,$ownershipVerifier,$baseSource,$baseHandlerMap,$baseScopeMap)){
        if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw ('Required B.3 input is missing: '+$required)}
    }
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    foreach($stale in @($dll,$reportPath)){if(Test-Path -LiteralPath $stale){Remove-Item -LiteralPath $stale -Force}}
    $aDll=Join-Path $baseBuild 'CatchScopeOwner-C322A.dll'
    $aContract=$aDll+'.native-seh-landing-contract.json'
    $aLivePath=Join-Path $baseBuild 'c3-2-2-a-live-frame-evidence.json'
    $aC31Path=Join-Path $baseBuild 'c3-1-catch-scope-selection-c322a-evidence.json'
    $aNativePath=$aDll+'.native-seh-personality.json'
    foreach($required in @($aDll,$aContract,$aLivePath,$aC31Path,$aNativePath)){if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw ('Required accepted C3.2.2-A predecessor output is missing: '+$required)}}
    $aContractDoc=Get-Content -LiteralPath $aContract -Raw|ConvertFrom-Json
    $aLive=Get-Content -LiteralPath $aLivePath -Raw|ConvertFrom-Json
    $aC31=Get-Content -LiteralPath $aC31Path -Raw|ConvertFrom-Json
    $aNative=Get-Content -LiteralPath $aNativePath -Raw|ConvertFrom-Json
    foreach($predecessorDoc in @($aContractDoc,$aLive,$aC31,$aNative)){
        if([string]$predecessorDoc.source_commit -cne $head){throw 'Accepted C3.2.2-A predecessor evidence does not bind the exact B.3 source head.'}
    }
    if($aLive.result -cne 'PASS_C322A_LIVE_FRAME_BINDING' -or -not $aLive.callback_context_unmodified -or -not $aLive.dispatcher_context_unmodified -or $aLive.callback_observation_count -ne 1){throw 'C3.2.2-A live callback-frame predecessor is not accepted.'}
    if($aC31.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION' -or $aC31.selected_scope_index -ne 2 -or $aC31.selected_function_symbol -cne 'CatchSiblingLow'){throw 'C3.1 catch-scope predecessor does not match its accepted result.'}
    if($aContractDoc.api_invocation_enabled -or $aContractDoc.api_executed -or $aContractDoc.context_modified -or $aContractDoc.transfer_performed -or $aContractDoc.cleanup_executed){throw 'C3.2.2-A predecessor crossed a disabled safety boundary.'}
    if($aContractDoc.final_pe_sha256 -cne (Get-Sha256 $aDll)){throw 'C3.2.2-A predecessor DLL hash mismatch.'}
    Record-Result 'Revalidate exact-head C3.2.2-A live-frame/landing predecessor' $true

    $baseText=[IO.File]::ReadAllText($baseSource)
    if($baseText -match '(?m)^\s*export\s+fn\s+SharnouSehPersonalityNonleaf\b'){throw 'C3.2.2-A fixture unexpectedly contains the B.2 callback.'}
    $source=$baseText+$nl+$helper+$nl+$callback+$nl
    [IO.File]::WriteAllText($sourcePath,$source,$utf8)
    $map=Get-Content -LiteralPath $baseHandlerMap -Raw|ConvertFrom-Json
    if([int]$map.schema_version -ne 1 -or @($map.handlers).Count -ne 1 -or [string]$map.handlers[0].function_symbol -cne 'PersonalityHandlerOwner' -or [string]$map.handlers[0].handler_kind -cne 'EHANDLER'){
        throw 'B.3 source fixture does not inherit the exact single-owner EHANDLER mapping.'
    }
    $map.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
    [IO.File]::WriteAllText($handlerMapPath,($map|ConvertTo-Json -Depth 12),$utf8)
    Copy-Item -LiteralPath $baseScopeMap -Destination $scopeMapPath -Force
    $env:SHARNOU_EXACT_HEAD_SHA=$head
    & $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableInternalAbiTestIntrinsics -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -EnableNativeSehCallbackHelperAbiTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'Compiler did not emit the B.3 callback/helper DynamicLibrary.'}
    Record-Result 'Compiler emits B.3 callback/helper DynamicLibrary' $true
    & $peVerifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    Record-Result 'Independent Sharnou PE verifier accepts B.3 output' $true
    & $ownershipVerifier -ImagePath $dll -LedgerPath ($dll+'.nc3b3a.json') -ExpectedHeadSha $head
    Record-Result 'Independent function ownership verifier accepts B.3 output' $true

    $pe=Read-Pe $dll
    $ledger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($dll+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    $native=Get-Content -LiteralPath ($dll+'.native-seh-personality.json') -Raw|ConvertFrom-Json
    $landing=Get-Content -LiteralPath ($dll+'.native-seh-landing-contract.json') -Raw|ConvertFrom-Json
    $raise=Get-Content -LiteralPath ($dll+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $unwind=Get-Content -LiteralPath ($dll+'.native-seh-rtlunwindex-callsite.json') -Raw|ConvertFrom-Json
    foreach($sidecar in @($ledger,$link,$native,$landing,$raise,$unwind)){
        if([string]$sidecar.source_commit -cne $head){throw 'B.3 generated sidecar does not bind the exact checked-out source SHA.'}
    }
    Record-Result 'Ownership, link-map, native manifest, landing and import sidecars bind the exact source SHA' $true

    $callbackLedger=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $helperLedger=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper'})
    $callbackLink=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $helperLink=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper'})
    if($callbackLedger.Count -ne 1 -or $helperLedger.Count -ne 1 -or $callbackLink.Count -ne 1 -or $helperLink.Count -ne 1){throw 'B.3 callback/helper ownership and unwind-link records must each be unique.'}
    $callbackRow=$callbackLedger[0];$helperRow=$helperLedger[0]
    $callbackInfo=$callbackLink[0];$helperInfo=$helperLink[0]
    if([string]$callbackRow.function_id -cne [string]$callbackInfo.function_id -or [string]$helperRow.function_id -cne [string]$helperInfo.function_id){throw 'B.3 ownership identities differ from unwind-link identities.'}
    if([string]$callbackInfo.kind -cne 'nonleaf' -or [string]$helperInfo.kind -cne 'nonleaf' -or [int]$callbackInfo.handler_flags -ne 0 -or [int]$helperInfo.handler_flags -ne 0){throw 'Callback and helper must each own a normal nonleaf runtime-function record without language-handler flags.'}
    if([int]$callbackRow.code_end_offset -le [int]$callbackRow.code_start_offset -or [int]$helperRow.code_end_offset -le [int]$helperRow.code_start_offset){throw 'Callback/helper code range is empty or reversed.'}
    if([int]$callbackRow.code_start_offset -lt [int]$helperRow.code_end_offset -and [int]$helperRow.code_start_offset -lt [int]$callbackRow.code_end_offset){throw 'Callback/helper owned code ranges overlap.'}
    Record-Result 'Callback and helper have unique, non-overlapping compiler-owned nonleaf ranges' $true

    $callbackUnwind=Read-RuntimeFunctionAndUnwind -Pe $pe -LinkRow $callbackInfo -ExpectedFlags 0
    $helperUnwind=Read-RuntimeFunctionAndUnwind -Pe $pe -LinkRow $helperInfo -ExpectedFlags 0
    if($callbackUnwind.BeginRva -ne [UInt32](0x1000+[int]$callbackRow.code_start_offset) -or $callbackUnwind.EndRva -ne [UInt32](0x1000+[int]$callbackRow.code_end_offset)){throw 'Raw callback .pdata/.xdata range differs from owned code range.'}
    if($helperUnwind.BeginRva -ne [UInt32](0x1000+[int]$helperRow.code_start_offset) -or $helperUnwind.EndRva -ne [UInt32](0x1000+[int]$helperRow.code_end_offset)){throw 'Raw helper .pdata/.xdata range differs from owned code range.'}
    Record-Result 'Independent raw .pdata/.xdata decoding validates callback and helper runtime-function records' $true

    $exports=Read-Exports $pe
    $callbackRva=[UInt32](0x1000+[int]$callbackRow.code_start_offset)
    $helperRva=[UInt32](0x1000+[int]$helperRow.code_start_offset)
    if(-not $exports.ContainsKey('SharnouSehPersonalityNonleaf') -or [UInt32]$exports['SharnouSehPersonalityNonleaf'] -ne $callbackRva){throw 'PE export table does not resolve the callback to its compiler-owned entry.'}
    if($exports.ContainsKey('SharnouSehCallbackHelper')){throw 'B.3 helper unexpectedly expanded the public DLL export surface.'}
    Record-Result 'Raw export table exposes callback only; helper remains internal' $true

    $textStart=[int]$pe.Text.RawPointer
    $callbackStart=$textStart+[int]$callbackRow.code_start_offset
    $callbackLength=[int]$callbackRow.code_end_offset-[int]$callbackRow.code_start_offset
    $helperStart=$textStart+[int]$helperRow.code_start_offset
    $helperLength=[int]$helperRow.code_end_offset-[int]$helperRow.code_start_offset
    if($callbackLength -le 0 -or $helperLength -le 0 -or ($callbackStart+$callbackLength)-gt ($textStart+[int]$pe.Text.RawSize) -or ($helperStart+$helperLength)-gt ($textStart+[int]$pe.Text.RawSize)){throw 'Callback/helper raw .text ranges are invalid.'}
    $homePatterns=@(
        [byte[]]@(0x48,0x89,0x8D,0x90,0xFF,0xFF,0xFF),
        [byte[]]@(0x48,0x89,0x95,0xA0,0xFF,0xFF,0xFF),
        [byte[]]@(0x4C,0x89,0x85,0xB0,0xFF,0xFF,0xFF),
        [byte[]]@(0x4C,0x89,0x8D,0xC0,0xFF,0xFF,0xFF)
    )
    foreach($range in @(@{Name='callback';Start=$callbackStart;Length=$callbackLength},@{Name='helper';Start=$helperStart;Length=$helperLength})){
        foreach($pattern in $homePatterns){
            if(-not(Find-Bytes $pe.Bytes $range.Start $range.Length $pattern)){throw ('Missing full-width incoming argument home in '+$range.Name+'.')}
        }
    }
    Record-Result 'Callback and helper each home all four incoming parameters with 64-bit stores' $true

    $callEdges=@($ledger.branch_edges|Where-Object {$_.edge_kind -ceq 'call' -and $_.source_function_id -ceq [string]$callbackRow.function_id -and $_.target_function_id -ceq [string]$helperRow.function_id})
    if($callEdges.Count -ne 1){throw 'Callback must contain exactly one compiler-owned direct call edge to the exact helper function ID.'}
    $callOffset=[int]$callEdges[0].source_offset
    $callFileOffset=$textStart+$callOffset
    if($callOffset -lt [int]$callbackRow.code_start_offset -or $callOffset+5 -gt [int]$callbackRow.code_end_offset -or $pe.Bytes[$callFileOffset] -ne 0xE8){throw 'Callback-to-helper call is not one five-byte direct E8 rel32 call inside callback ownership.'}
    $disp=[BitConverter]::ToInt32($pe.Bytes,$callFileOffset+1)
    $actualTarget=[Int64]$callOffset+5+[Int64]$disp
    if($actualTarget -ne [Int64]$helperRow.code_start_offset -or [UInt32](0x1000+$actualTarget) -ne $helperRva){throw 'Decoded callback call displacement does not target the exact helper entry RVA.'}
    Record-Result 'Decoded E8 rel32 call targets the exact internal helper entry' $true

    $homeLoads=@(
        [byte[]]@(0x48,0x8B,0x85,0x90,0xFF,0xFF,0xFF),
        [byte[]]@(0x48,0x8B,0x85,0xA0,0xFF,0xFF,0xFF),
        [byte[]]@(0x48,0x8B,0x85,0xB0,0xFF,0xFF,0xFF),
        [byte[]]@(0x48,0x8B,0x85,0xC0,0xFF,0xFF,0xFF)
    )
    $movePatterns=@(
        [byte[]]@(0x48,0x89,0xC1),
        [byte[]]@(0x48,0x89,0xC2),
        [byte[]]@(0x49,0x89,0xC0),
        [byte[]]@(0x49,0x89,0xC1)
    )
    $homePositions=[Collections.Generic.List[int]]::new()
    $movePositions=[Collections.Generic.List[int]]::new()
    for($i=0;$i -lt 4;$i++){
        $homeMatches=Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength $homeLoads[$i]
        $homeBeforeCall=@($homeMatches|Where-Object {$_ -lt $callFileOffset})
        $moveMatches=Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength $movePatterns[$i]
        $moveBeforeCall=@($moveMatches|Where-Object {$_ -lt $callFileOffset})
        if($homeBeforeCall.Count -ne 1 -or $moveBeforeCall.Count -ne 1){throw 'Callback must use exactly one qword home reload and one matching register transfer for each argument.'}
        $homePositions.Add([int]$homeBeforeCall[0])
        $movePositions.Add([int]$moveBeforeCall[0])
    }
    for($i=1;$i -lt 4;$i++){
        if($homePositions[$i] -le $homePositions[$i-1] -or $movePositions[$i] -le $movePositions[$i-1]){
            throw 'Callback must evaluate and marshal all four pointer arguments in declaration order.'
        }
    }
    if($homePositions[3] -ge $movePositions[0]){
        throw 'Callback must capture all four original qword pointer arguments before overwriting the Win64 argument registers.'
    }
    if($movePositions[3] -ge $callFileOffset){throw 'The fourth argument register transfer does not precede CALL.'}
    Record-Result 'Raw callback instructions capture qword pointer values and marshal exact RCX/RDX/R8/R9 order' $true

    if($callFileOffset -lt 4 -or $callFileOffset+9 -gt $pe.Bytes.Length -or
       -not(Find-Bytes $pe.Bytes ($callFileOffset-4) 4 ([byte[]]@(0x48,0x83,0xEC,0x20)) ) -or
       -not(Find-Bytes $pe.Bytes ($callFileOffset+5) 4 ([byte[]]@(0x48,0x83,0xC4,0x20)) )){
        throw 'Direct helper call lacks its exact 32-byte shadow allocation/restoration sequence.'
    }
    Record-Result 'Callsite reserves and restores exactly 32 bytes of Win64 shadow space' $true

    $callbackDelta=[int]$callbackRow.total_stack_delta_bytes
    $callbackBodyRsp=[int]((8-($callbackDelta%16)+16)%16)
    $callAllocation=32
    $preCallRsp=[int](($callbackBodyRsp-($callAllocation%16)+16)%16)
    $helperDelta=[int]$helperRow.total_stack_delta_bytes
    $helperBodyRsp=[int]((8-($helperDelta%16)+16)%16)
    if($callbackDelta%16 -ne 8 -or $callbackBodyRsp -ne 0 -or $preCallRsp -ne 0 -or
       [int]$callbackRow.sub_allocation_bytes -lt 32 -or $callAllocation -ne 32){
        throw 'Callback owner/callsite stack alignment or shadow-space derivation failed.'
    }
    if($helperDelta%16 -ne 8 -or $helperBodyRsp -ne 0 -or [int]$helperRow.sub_allocation_bytes -lt 32){
        throw 'Helper entry/body stack alignment derivation failed.'
    }
    Record-Result 'Derived callback pre-CALL RSP mod 16 = 0 and helper body RSP mod 16 = 0' $true

    $expectedNonvol=@('RBX','RSI','RDI','R12','R13','R14','R15')
    $pushOps=@($helperRow.prologue_operations|Where-Object {$_.kind -ceq 'push_nonvol'})
    $pushRegisters=@($pushOps|ForEach-Object {[string]$_.register})
    if($pushRegisters.Count -ne 8 -or $pushRegisters[0] -cne 'RBP'){throw 'Helper prologue does not save the frame register plus all seven Windows nonvolatile GPRs.'}
    for($i=0;$i -lt $expectedNonvol.Count;$i++){if($pushRegisters[$i+1] -cne $expectedNonvol[$i]){throw 'Helper prologue nonvolatile save order differs from the compiler contract.'}}
    $epilogueStart=$textStart+[int]$helperRow.normal_epilogue_start_offset
    $epilogueLength=[int]$helperRow.normal_epilogue_end_offset-[int]$helperRow.normal_epilogue_start_offset
    $expectedPopSuffix=[byte[]]@(0x41,0x5F,0x41,0x5E,0x41,0x5D,0x41,0x5C,0x5F,0x5E,0x5B,0x5D,0xC3)
    if($epilogueLength -lt $expectedPopSuffix.Length -or -not(Find-Bytes $pe.Bytes ($epilogueStart+$epilogueLength-$expectedPopSuffix.Length) $expectedPopSuffix.Length $expectedPopSuffix)){
        throw 'Helper normal epilogue does not restore R15/R14/R13/R12/RDI/RSI/RBX/RBP in reverse save order.'
    }
    Record-Result 'Helper prologue/epilogue save and restore every nonvolatile GPR' $true

    $unwindPushes=@($helperUnwind.PushRegisterNumbers)
    $expectedRegisterNumbers=@(5,3,6,7,12,13,14,15)
    if($unwindPushes.Count -ne 8){throw 'Helper UNWIND_INFO does not describe exactly eight nonvolatile pushes.'}
    foreach($registerNumber in $expectedRegisterNumbers){if(@($unwindPushes|Where-Object {$_ -eq $registerNumber}).Count -ne 1){throw ('Helper UNWIND_INFO is missing or duplicates pushed register number '+$registerNumber+'.')}}
    Record-Result 'Independent UNWIND_INFO decoding records RBP and all seven nonvolatile pushes' $true

    $clobberPatterns=@(
        [byte[]]@(0x48,0xBB,0x11,0x11,0x22,0x22,0x33,0x33,0x44,0x44),
        [byte[]]@(0x48,0xBE,0x22,0x22,0x33,0x33,0x44,0x44,0x55,0x55),
        [byte[]]@(0x48,0xBF,0x33,0x33,0x44,0x44,0x55,0x55,0x66,0x66),
        [byte[]]@(0x49,0xBC,0x44,0x44,0x55,0x55,0x66,0x66,0x77,0x77),
        [byte[]]@(0x49,0xBD,0x55,0x55,0x66,0x66,0x77,0x77,0x88,0x88),
        [byte[]]@(0x49,0xBE,0x66,0x66,0x77,0x77,0x88,0x88,0x99,0x99),
        [byte[]]@(0x49,0xBF,0x77,0x77,0x88,0x88,0x99,0x99,0xAA,0xAA)
    )
    foreach($pattern in $clobberPatterns){if(-not(Find-Bytes $pe.Bytes $helperStart $helperLength $pattern)){throw 'Helper nonvolatile-register clobber probe is missing a required register encoding.'}}
    Record-Result 'Generated helper actively clobbers all seven nonvolatile GPRs under compiler-managed save/restore' $true

    $c1=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    $aC1=@($aNative.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($c1.Count -ne 1 -or $aC1.Count -ne 1 -or [string]$c1[0].bytes_hex -cne [string]$aC1[0].bytes_hex -or [int]$c1[0].size_bytes -ne [int]$aC1[0].size_bytes){
        throw 'B.3 altered the inherited C1 observer personality leaf bytes.'
    }
    $c1Raw=Convert-Rva ([UInt32]$c1[0].rva) ([UInt64]$c1[0].size_bytes) $pe.Sections $pe.Bytes.Length
    $c1Actual=([BitConverter]::ToString([byte[]]$pe.Bytes[$c1Raw..($c1Raw+[int]$c1[0].size_bytes-1)])).Replace('-','').ToLowerInvariant()
    if($c1Actual -cne [string]$aC1[0].bytes_hex -or @($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'}).Count -ne 0){throw 'B.3 raw PE changed the frozen C1 leaf or added a .pdata runtime-function row for it.'}
    Record-Result 'C1 personality leaf remains byte-identical to accepted A and remains outside .pdata' $true

    $callbackCode=@($pe.Bytes[$callbackStart..($callbackStart+$callbackLength-1)])
    $helperCode=@($pe.Bytes[$helperStart..($helperStart+$helperLength-1)])
    $callbackIndirectCalls=@(Get-PatternOffsets $pe.Bytes $callbackStart $callbackLength ([byte[]]@(0xFF,0x15)))
    $helperIndirectCalls=@(Get-PatternOffsets $pe.Bytes $helperStart $helperLength ([byte[]]@(0xFF,0x15)))
    if($callbackIndirectCalls.Count -ne 0 -or $helperIndirectCalls.Count -ne 0){
        throw 'B.3 callback/helper ranges contain an indirect IAT call; no OS import call is permitted in this path.'
    }
    if([string]$unwind.owner_symbol -cne 'PersonalityHandlerOwner' -or $unwind.api_invocation_enabled -or $unwind.api_executed -or
       [string]$raise.owner_symbol -cne 'PersonalityHandlerOwner' -or $raise.dispatcher_invocation_enabled -or $raise.api_executed){
        throw 'Inherited C3 import probe is not confined to its predecessor owner or its invocation flags are enabled.'
    }
    Record-Result 'B.3 callback/helper contain no IAT call; inherited RtlUnwindEx probe remains owner-local and disabled' $true

    $script:nativeMethods=New-NativeInteropType
    $load=$script:nativeMethods.GetMethod('LoadLibraryW')
    $get=$script:nativeMethods.GetMethod('GetProcAddress')
    $free=$script:nativeMethods.GetMethod('FreeLibrary')
    $script:nativeModule=[IntPtr]$load.Invoke([object]$null,[object[]]@([string]$dll))
    if($script:nativeModule -eq [IntPtr]::Zero){throw 'LoadLibraryW could not map the generated B.3 PE for a direct ABI probe.'}
    $runtimeSentinelNames=@('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
    $runtimePointers=[Collections.Generic.List[IntPtr]]::new()
    $pointerHex=[Collections.Generic.List[string]]::new()
    foreach($name in $runtimeSentinelNames){
        $rva=Get-StringRva $pe $name
        $address=[Int64]$script:nativeModule.ToInt64()+[Int64]$rva
        if(($address -shr 32) -eq 0){throw 'B.3 sentinel address does not exercise a nonzero pointer high half.'}
        $runtimePointers.Add([IntPtr]$address)
        $pointerHex.Add(('0x{0:X16}' -f [UInt64]$address))
    }
    $uniqueAddresses=@($runtimePointers|ForEach-Object {$_.ToInt64()}|Select-Object -Unique)
    if($uniqueAddresses.Count -ne 4){throw 'B.3 four runtime sentinel pointers are not distinct.'}
    Record-Result 'Four distinct high-half 64-bit runtime sentinel addresses are prepared from the mapped PE' $true

    $getArgs=[object[]]::new(2)
    $getArgs[0]=$script:nativeModule
    $getArgs[1]='SharnouSehPersonalityNonleaf'
    $entry=[IntPtr]$get.Invoke([object]$null,$getArgs)
    if($entry -eq [IntPtr]::Zero){throw 'GetProcAddress did not resolve the exact callback export.'}
    $delegateType=New-CallbackDelegateType
    $callbackDelegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,$delegateType)
    $p0=$runtimePointers[0];$p1=$runtimePointers[1];$p2=$runtimePointers[2];$p3=$runtimePointers[3]
    $correct=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p3)
    if($correct -ne 1){throw ('Correct ordered callback/helper pointer observer returned '+$correct+' instead of the success disposition 1.')}
    Record-Result 'Runtime callback-to-helper observer receives all four original sentinel pointers in exact order' $true

    $swap12=[int]$callbackDelegate.Invoke($p0,$p2,$p1,$p3)
    $swap23=[int]$callbackDelegate.Invoke($p0,$p1,$p3,$p2)
    $wrongFirst=[int]$callbackDelegate.Invoke($p1,$p1,$p2,$p3)
    $wrongLast=[int]$callbackDelegate.Invoke($p0,$p1,$p2,$p2)
    if($swap12 -ne 0 -or $swap23 -ne 0 -or $wrongFirst -ne 0 -or $wrongLast -ne 0){
        throw 'Runtime helper observer accepted a swapped or substituted original callback pointer.'
    }
    Record-Result 'Runtime observer rejects swapped ContextRecord/EstablisherFrame and DispatcherContext substitutions' $true

    foreach($doc in @($native,$landing,$raise,$unwind)){
        foreach($flag in @('dispatcher_invocation_enabled','native_dispatch_enabled','direct_callback_invocation_performed','rtl_unwind_ex_invocation_enabled','api_invocation_enabled','api_executed','rtl_unwind_ex_executed','context_modified','transfer_performed','catch_transfer_enabled','catch_landing_executed','catch_code_executed','cleanup_execution_enabled','cleanup_executed','exception_object_lifecycle_enabled','cpuid_executed','xgetbv_executed')){
            if($doc.PSObject.Properties.Name -contains $flag -and [bool]$doc.$flag){throw ('Forbidden B.3 safety flag enabled: '+$flag)}
        }
    }
    Record-Result 'No dispatcher, RtlUnwindEx, CONTEXT mutation, transfer, catch, cleanup, exception-object, CPUID or XGETBV action enabled' $true

    $script:probe=[pscustomobject]@{
        CallbackRva=$callbackRva;HelperRva=$helperRva
        CallbackFunctionId=[string]$callbackRow.function_id;HelperFunctionId=[string]$helperRow.function_id
        CallbackPdataIndex=[int]$callbackUnwind.PdataIndex;HelperPdataIndex=[int]$helperUnwind.PdataIndex
        CallbackUnwindRva=[UInt32]$callbackUnwind.UnwindRva;HelperUnwindRva=[UInt32]$helperUnwind.UnwindRva
        CallOffset=$callOffset;CallRva=[UInt32](0x1000+$callOffset)
        CallBytesHex=([BitConverter]::ToString([byte[]]$pe.Bytes[$callFileOffset..($callFileOffset+4)])).Replace('-','').ToLowerInvariant()
        CallbackStackDelta=$callbackDelta;CallbackBodyRspMod16=$callbackBodyRsp;CallAllocationBytes=$callAllocation;CallPreRspMod16=$preCallRsp
        HelperStackDelta=$helperDelta;HelperBodyRspMod16=$helperBodyRsp
        HelperNonvolatileSaved=@($pushRegisters);HelperUnwindPushRegisters=@($unwindPushes)
        SentinelPointerHex=@($pointerHex.ToArray());CorrectReturn=$correct;Swapped12Return=$swap12;Swapped23Return=$swap23;WrongFirstReturn=$wrongFirst;WrongLastReturn=$wrongLast
    }
}catch{
    Record-Result 'B.3 callback/helper qualification execution' $false $_.Exception.Message
}finally{
    if($script:nativeModule -ne [IntPtr]::Zero -and $null -ne $script:nativeMethods){
        try{$script:nativeMethods.GetMethod('FreeLibrary').Invoke([object]$null,[object[]]@($script:nativeModule))|Out-Null}catch{}
        $script:nativeModule=[IntPtr]::Zero
    }
}

# Negative source corpus: the compiler must reject each malformed helper profile,
# and every rejection is bound to a compiler diagnostic plus absence of a DLL.
if((Test-Path -LiteralPath $baseSource -PathType Leaf) -and (Test-Path -LiteralPath $baseHandlerMap -PathType Leaf)){
    $negativeBase=[IO.File]::ReadAllText($baseSource)
    $positiveSource=$negativeBase+$nl+$helper+$nl+$callback+$nl
    $cases=[Collections.Generic.List[object]]::new()

    $missingHelper=$negativeBase+$nl+$callback.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return 1;')+$nl
    $cases.Add([pscustomobject]@{Name='reject absent callback helper declaration';Source=$missingHelper;Expected='B.3 requires one declared SharnouSehCallbackHelper function.'})

    $duplicateHelper=$positiveSource+$nl+$helper+$nl
    $cases.Add([pscustomobject]@{Name='reject duplicate callback helper declarations';Source=$duplicateHelper;Expected="Function 'SharnouSehCallbackHelper' is already defined in another module or scope."})

    $undefinedHelper=$positiveSource.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return SharnouSehCallbackHelperMissing(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);')
    $cases.Add([pscustomobject]@{Name='reject undefined callback helper symbol';Source=$undefinedHelper;Expected="Undefined function or standard-library intrinsic 'SharnouSehCallbackHelperMissing'."})

    $wrongCount=$positiveSource.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord);')
    $cases.Add([pscustomobject]@{Name='reject callback/helper argument count mismatch';Source=$wrongCount;Expected="Function 'SharnouSehCallbackHelper' expects 4 argument(s), but received 3."})

    $integerSwap=$positiveSource.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return SharnouSehCallbackHelper(ExceptionRecord, 7, ContextRecord, DispatcherContext);')
    $cases.Add([pscustomobject]@{Name='reject Integer substitution for an opaque pointer';Source=$integerSwap;Expected="Argument 2 of 'SharnouSehCallbackHelper' must be Pointer, not Integer."})

    $stringSwap=$positiveSource.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, "B3_SENTINEL_CONTEXT", DispatcherContext);')
    $cases.Add([pscustomobject]@{Name='reject String substitution for an opaque pointer';Source=$stringSwap;Expected="Argument 3 of 'SharnouSehCallbackHelper' must be Pointer, not String."})

    $pointerAsInteger=$positiveSource.Replace('pointer HelperContextRecord','int HelperContextRecord').Replace('sh_pointer_equal(HelperContextRecord, sh_string_data("B3_SENTINEL_CONTEXT"))','sh_pointer_equal(HelperEstablisherFrame, sh_string_data("B3_SENTINEL_CONTEXT"))')
    $cases.Add([pscustomobject]@{Name='reject Pointer argument passed to an Integer helper slot';Source=$pointerAsInteger;Expected="Argument 3 of 'SharnouSehCallbackHelper' must be Integer, not Pointer."})

    $wrongOrder=$positiveSource.Replace('return SharnouSehCallbackHelper(ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext);','return SharnouSehCallbackHelper(ExceptionRecord, ContextRecord, EstablisherFrame, DispatcherContext);')
    $cases.Add([pscustomobject]@{Name='reject ContextRecord/EstablisherFrame argument permutation';Source=$wrongOrder;Expected='B.3 callback helper arguments must be the original ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext Pointer values in exact order.'})

    $badHelper=@'
fn SharnouSehCallbackHelper(
    pointer HelperExceptionRecord,
    pointer HelperEstablisherFrame,
    pointer HelperContextRecord,
    pointer HelperDispatcherContext
) {
    return "B3_BAD_RETURN";
}
'@
    $badReturn=$positiveSource.Replace($helper,$badHelper)
    $cases.Add([pscustomobject]@{Name='reject String helper return type';Source=$badReturn;Expected='Function return values are Integer-only'})

    $badProfilePath=Join-Path $build ('negative-profile-'+[Guid]::NewGuid().ToString('N')+'.shar')
    $badProfileOut=[IO.Path]::ChangeExtension($badProfilePath,'.dll')
    try{
        [IO.File]::WriteAllText($badProfilePath,$positiveSource,$utf8)
        $mapForProfile=Get-Content -LiteralPath $baseHandlerMap -Raw|ConvertFrom-Json
        $mapForProfile.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
        $mapForProfilePath=Join-Path $build ('negative-profile-map-'+[Guid]::NewGuid().ToString('N')+'.json')
        [IO.File]::WriteAllText($mapForProfilePath,($mapForProfile|ConvertTo-Json -Depth 12),$utf8)
        $rejected=$false;$diagnostic=''
        try{& $compiler -Source $badProfilePath -Output $badProfileOut -OutputKind DynamicLibrary -EnableNativeSehCallbackHelperAbiTest -UnwindHandlerMapPath $mapForProfilePath -UnwindScopeMapPath $baseScopeMap}
        catch{$rejected=$true;$diagnostic=[string]$_.Exception.Message}
        if($rejected -and $diagnostic.Contains('-EnableNativeSehCallbackHelperAbiTest requires the B.2 DynamicLibrary callback profile and -EnableInternalAbiTestIntrinsics.') -and -not(Test-Path -LiteralPath $badProfileOut)){
            Record-Result 'reject malformed B.3 profile without B.2/internal-intrinsic prerequisites' $true
        }else{
            Record-Result 'reject malformed B.3 profile without B.2/internal-intrinsic prerequisites' $false ('diagnostic=['+$diagnostic+']; output_absent='+(-not(Test-Path -LiteralPath $badProfileOut)))
        }
        foreach($p in @($badProfilePath,$badProfileOut,$mapForProfilePath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
    }catch{Record-Result 'reject malformed B.3 profile without B.2/internal-intrinsic prerequisites' $false $_.Exception.Message}

    foreach($case in $cases){Invoke-Negative -Name $case.Name -Source $case.Source -ExpectedText $case.Expected}
}else{
    Record-Result 'B.3 negative corpus prerequisites available' $false 'Base fixture/map unavailable.'
}

$total=$script:passed+$script:failed
Write-Host ('B.3 callback-to-helper ABI qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($script:failed -ne 0 -or $total -lt 30){throw ('B.3 qualification failed or has insufficient assertion coverage: '+$script:passed+'/'+$total+'.')}
if(-not(Get-Variable -Name probe -Scope Script -ErrorAction SilentlyContinue)){throw 'B.3 runtime/PE probe evidence was not established.'}

$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.C322B3.CALLBACK_HELPER_ABI_EVIDENCE'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.3'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    source_branch=if(-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)){$env:GITHUB_HEAD_REF}else{$env:GITHUB_REF_NAME}
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B3_CALLBACK_HELPER_ABI'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    calling_convention='Windows-x64'
    callback_symbol='SharnouSehPersonalityNonleaf'
    helper_symbol='SharnouSehCallbackHelper'
    callback_rva=$script:probe.CallbackRva
    helper_rva=$script:probe.HelperRva
    callback_function_id=$script:probe.CallbackFunctionId
    helper_function_id=$script:probe.HelperFunctionId
    callback_pdata_index=$script:probe.CallbackPdataIndex
    helper_pdata_index=$script:probe.HelperPdataIndex
    callback_unwind_rva=$script:probe.CallbackUnwindRva
    helper_unwind_rva=$script:probe.HelperUnwindRva
    callback_helper_call_rva=$script:probe.CallRva
    callback_helper_call_bytes_hex=$script:probe.CallBytesHex
    argument_registers=@('RCX','RDX','R8','R9')
    argument_names=@('ExceptionRecord','EstablisherFrame','ContextRecord','DispatcherContext')
    argument_type='Pointer'
    arguments_homed_as_qwords=$true
    helper_observer='FOUR_POSITIONAL_FULL_WIDTH_POINTER_EQUALITY_CHECKS'
    observer_dereferenced_pointer_values=$false
    borrowed_windows_records_modified=$false
    runtime_direct_probe_executed=$true
    runtime_direct_probe_is_not_windows_dispatcher_proof=$true
    runtime_sentinel_pointer_hex=$script:probe.SentinelPointerHex
    runtime_correct_order_return=$script:probe.CorrectReturn
    runtime_swapped_12_return=$script:probe.Swapped12Return
    runtime_swapped_23_return=$script:probe.Swapped23Return
    runtime_wrong_first_return=$script:probe.WrongFirstReturn
    runtime_wrong_last_return=$script:probe.WrongLastReturn
    callback_stack_delta_bytes=$script:probe.CallbackStackDelta
    callback_body_rsp_mod16=$script:probe.CallbackBodyRspMod16
    helper_call_stack_allocation_bytes=$script:probe.CallAllocationBytes
    helper_call_shadow_space_bytes=32
    helper_call_stack_argument_bytes=0
    helper_call_pre_call_rsp_mod16=$script:probe.CallPreRspMod16
    helper_stack_delta_bytes=$script:probe.HelperStackDelta
    helper_body_rsp_mod16=$script:probe.HelperBodyRspMod16
    helper_nonvolatile_registers_saved=@($script:probe.HelperNonvolatileSaved)
    helper_unwind_push_register_numbers=@($script:probe.HelperUnwindPushRegisters)
    helper_nonvolatile_register_probe_enabled=$true
    c3_1_observer_personality_leaf_unchanged=$true
    c3_1_observer_personality_leaf_added_to_pdata=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    dispatcher_invocation_enabled=$false
    native_dispatch_enabled=$false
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
    unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
    generated_pe_bytes=[Int64](Get-Item -LiteralPath $dll).Length
    generated_pe_sha256=(Get-Sha256 $dll)
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.3 evidence: PASS; tests='+$total+'; PE SHA-256='+$evidence.generated_pe_sha256)
