[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$ownershipVerifier=Join-Path $repoRoot 'Tools\NC3B3AOwnershipVerify.ps1'
$schemaPath=Join-Path $repoRoot 'Schemas\NC3B\Sharnou-SEH-Personality-ABI-v1.json'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C1'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C1 test is not bound to the exact workflow head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid exact source commit.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C1 requires native 64-bit AMD64 Windows PowerShell.'}
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Get-Sha256([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Convert-RvaToOffset([UInt64]$Rva,[UInt64]$Length,[object[]]$Sections,[int]$FileLength){
 foreach($section in $Sections){
  if($Rva -ge [UInt64]$section.rva -and ($Rva+$Length) -le ([UInt64]$section.rva+[UInt64]$section.raw_size)){
   $offset=[UInt64]$section.raw_pointer+($Rva-[UInt64]$section.rva)
   if(($offset+$Length)-gt [UInt64]$FileLength){throw 'RVA conversion escaped the file.'}
   return [int]$offset
  }
 }
 throw ('RVA 0x{0:X8} is not backed by section raw bytes.' -f $Rva)
}
function Read-AsciiZ([byte[]]$Bytes,[int]$Offset,[int]$Limit){
 if($Offset -lt 0 -or $Offset -ge $Bytes.Length){throw 'ASCII string offset outside PE bytes.'}
 $end=$Offset
 while($end -lt $Limit -and $Bytes[$end] -ne 0){$end++}
 if($end -ge $Limit){throw 'Unterminated export name.'}
 return [Text.Encoding]::ASCII.GetString($Bytes,$Offset,$end-$Offset)
}
function Get-PeExportLayout([string]$Path){
 $bytes=[IO.File]::ReadAllBytes($Path)
 if($bytes.Length -lt 0x200 -or $bytes[0]-ne 0x4D -or $bytes[1]-ne 0x5A){throw 'Output is not a PE image.'}
 $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
 if($bytes[$pe]-ne 0x50 -or $bytes[$pe+1]-ne 0x45 -or [BitConverter]::ToUInt16($bytes,$pe+4)-ne 0x8664){throw 'Output is not an AMD64 PE image.'}
 $sectionCount=[int][BitConverter]::ToUInt16($bytes,$pe+6);$optional=$pe+24
 if([BitConverter]::ToUInt16($bytes,$optional)-ne 0x20B){throw 'Output is not PE32+.'}
 $optionalSize=[int][BitConverter]::ToUInt16($bytes,$pe+20);$sectionTable=$optional+$optionalSize
 $sections=[Collections.Generic.List[object]]::new()
 for($i=0;$i-lt$sectionCount;$i++){
  $h=$sectionTable+($i*40)
  $sections.Add([pscustomobject]@{
   name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
   virtual_size=[UInt32][BitConverter]::ToUInt32($bytes,$h+8)
   rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12)
   raw_size=[UInt32][BitConverter]::ToUInt32($bytes,$h+16)
   raw_pointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20)
   characteristics=[UInt32][BitConverter]::ToUInt32($bytes,$h+36)
  })
 }
 $sectionArray=$sections.ToArray()
 $edata=@($sectionArray|Where-Object {$_.name -ceq '.edata'})[0]
 $text=@($sectionArray|Where-Object {$_.name -ceq '.text'})[0]
 if($null -eq $edata -or $null -eq $text){throw 'PE is missing .text or .edata.'}
 $exportRva=[UInt32][BitConverter]::ToUInt32($bytes,$optional+112)
 $exportOffset=Convert-RvaToOffset $exportRva 40 $sectionArray $bytes.Length
 $count=[int][BitConverter]::ToUInt32($bytes,$exportOffset+24)
 $functionCount=[int][BitConverter]::ToUInt32($bytes,$exportOffset+20)
 $functionsRva=[UInt32][BitConverter]::ToUInt32($bytes,$exportOffset+28)
 $namesRva=[UInt32][BitConverter]::ToUInt32($bytes,$exportOffset+32)
 $ordinalsRva=[UInt32][BitConverter]::ToUInt32($bytes,$exportOffset+36)
 $functionsOffset=Convert-RvaToOffset $functionsRva (4*$functionCount) $sectionArray $bytes.Length
 $namesOffset=Convert-RvaToOffset $namesRva (4*$count) $sectionArray $bytes.Length
 $ordinalsOffset=Convert-RvaToOffset $ordinalsRva (2*$count) $sectionArray $bytes.Length
 $exports=[Collections.Generic.Dictionary[string,UInt32]]::new([StringComparer]::Ordinal)
 for($i=0;$i-lt$count;$i++){
  $nameRva=[UInt32][BitConverter]::ToUInt32($bytes,$namesOffset+(4*$i))
  $nameOffset=Convert-RvaToOffset $nameRva 1 $sectionArray $bytes.Length
  $name=Read-AsciiZ $bytes $nameOffset ([int]($edata.raw_pointer+$edata.raw_size))
  $ordinal=[UInt16][BitConverter]::ToUInt16($bytes,$ordinalsOffset+(2*$i))
  if($ordinal -ge $functionCount){throw "Export ordinal for '$name' exceeds EAT."}
  $functionRva=[UInt32][BitConverter]::ToUInt32($bytes,$functionsOffset+(4*$ordinal))
  if($exports.ContainsKey($name)){throw "Duplicate export '$name'."}
  $exports.Add($name,$functionRva)
 }
 return [pscustomobject]@{bytes=$bytes;sections=$sectionArray;text=$text;edata=$edata;exports=$exports}
}
function Get-Hex([byte[]]$Bytes){([BitConverter]::ToString($Bytes)).Replace('-','').ToLowerInvariant()}
function Invoke-CompileReject([string]$Name,[string]$Source,[ValidateSet('Executable','DynamicLibrary')][string]$Kind,[switch]$EnableNative){
 $src=Join-Path $build ("negative-"+[Guid]::NewGuid().ToString('N')+".sharnou")
 $out=Join-Path $build ("negative-"+[Guid]::NewGuid().ToString('N')+".dll")
 $exeOut=Join-Path $build ("negative-"+[Guid]::NewGuid().ToString('N')+".exe")
 [IO.File]::WriteAllText($src,$Source,[Text.UTF8Encoding]::new($false))
 $rejected=$false
 try{
  if($Kind -eq 'Executable'){
   if($EnableNative){& $compiler -Source $src -Output $exeOut -OutputKind Executable -EnableNativeSehPersonality}
   else{& $compiler -Source $src -Output $exeOut -OutputKind Executable}
  }else{
   if($EnableNative){& $compiler -Source $src -Output $out -OutputKind DynamicLibrary -EnableNativeSehPersonality}
   else{& $compiler -Source $src -Output $out -OutputKind DynamicLibrary}
  }
 }catch{$rejected=$true}
 $clean=(-not(Test-Path -LiteralPath $out)) -and (-not(Test-Path -LiteralPath $exeOut))
 Record-Result $Name ($rejected -and $clean) 'Invalid native SEH personality configuration was accepted or left an output file.'
 foreach($path in @($src,$out,$exeOut,($out+'.native-seh-personality.json'),($exeOut+'.native-seh-personality.json'))){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
}
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 foreach($file in @($compiler,$peVerifier,$ownershipVerifier,$schemaPath)){if(-not(Test-Path -LiteralPath $file -PathType Leaf)){throw "Required C1 input missing: $file"}}
 $sourcePath=Join-Path $build 'SEHPersonalityProbe.sharnou'
 $dllPath=Join-Path $build 'SEHPersonalityProbe.dll'
 $baselinePath=Join-Path $build 'SEHPersonalityBaseline.dll'
 $source=@'
export fn SharnouSehFixture(string left, string right) {
    return sh_string_equal(left, right);
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 foreach($p in @($dllPath,$baselinePath)){if(Test-Path $p){Remove-Item $p -Force}}
 & $compiler -Source $sourcePath -Output $baselinePath -OutputKind DynamicLibrary
 if(-not $?){throw 'Default non-SEH DynamicLibrary baseline failed to compile.'}
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality
 if(-not $?){throw 'Opt-in native SEH personality DLL failed to compile.'}

 $baseManifest=Get-Content ($baselinePath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $nativeManifest=Get-Content ($dllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $baseLedger=Get-Content ($baselinePath+'.nc3b3a.json') -Raw|ConvertFrom-Json
 $nativeLedger=Get-Content ($dllPath+'.nc3b3a.json') -Raw|ConvertFrom-Json
 $nativeLeaves=Get-Content ($dllPath+'.native-seh-personality.json') -Raw|ConvertFrom-Json
 Record-Result 'Default compiler baseline remains manifest v1 Flags-0 and has no native personality metadata' ($baseManifest.schema_version -eq 1 -and $baseManifest.encoder_profile -ceq 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO' -and -not(Test-Path ($baselinePath+'.native-seh-personality.json')))
 Record-Result 'Opt-in profile emits native personality v1 manifest and keeps dispatch disabled' ($nativeLeaves.schema_version -eq 1 -and $nativeLeaves.profile_id -ceq 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1' -and -not [bool]$nativeLeaves.catch_scope_selection_test_enabled -and -not [bool]$nativeLeaves.native_dispatch_enabled -and -not [bool]$nativeLeaves.dispatcher_invocation_enabled)
 $baseFunction=@($baseLedger.functions|Where-Object {$_.symbol -ceq 'SharnouSehFixture'})[0]
 $nativeFunction=@($nativeLedger.functions|Where-Object {$_.symbol -ceq 'SharnouSehFixture'})[0]
 Record-Result 'Ordinary function entry offset and code-range SHA remain unchanged from the no-opt-in build' ($baseFunction.code_start_offset -eq $nativeFunction.code_start_offset -and $baseFunction.range_sha256 -ceq $nativeFunction.range_sha256)
 Record-Result 'Ordinary Flags-0 UNWIND_INFO bytes remain identical in the opt-in build' ((@($baseManifest.records|Where-Object {$_.symbol -ceq 'SharnouSehFixture'})[0].unwind_info_hex) -ceq (@($nativeManifest.records|Where-Object {$_.symbol -ceq 'SharnouSehFixture'})[0].unwind_info_hex))
 & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
 & $ownershipVerifier -ImagePath $dllPath -LedgerPath ($dllPath+'.nc3b3a.json') -ExpectedHeadSha $head

 $pe=Get-PeExportLayout $dllPath
 $expectedNames=@('SharnouSehFixture','SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
 [Array]::Sort($expectedNames,[StringComparer]::Ordinal)
 $actualNames=[string[]]@($pe.exports.Keys)
 [Array]::Sort($actualNames,[StringComparer]::Ordinal)
 Record-Result 'PE .edata exports exactly the ordinary function and three native C1 leaves' (($actualNames -join '|') -ceq ($expectedNames -join '|'))
 $textFlags=[UInt32]$pe.text.characteristics
 Record-Result 'Native exports reside in the readable executable non-writable .text section' ((($textFlags -band 0x20000000)-ne 0) -and (($textFlags -band 0x40000000)-ne 0) -and (($textFlags -band 0x80000000)-eq 0))
 foreach($leaf in @($nativeLeaves.exports)){
  $rva=[UInt32]$pe.exports[[string]$leaf.symbol]
  $offset=Convert-RvaToOffset $rva ([UInt64]$leaf.size_bytes) $pe.sections $pe.bytes.Length
  $raw=[byte[]]::new([int]$leaf.size_bytes)
  [Buffer]::BlockCopy($pe.bytes,$offset,$raw,0,$raw.Length)
  $hex=Get-Hex $raw
  $sha=[Security.Cryptography.SHA256]::Create()
  try{$digest=([BitConverter]::ToString($sha.ComputeHash($raw))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
  Record-Result "PE export $($leaf.symbol) points to exact manifest RVA and code bytes" ($rva -eq [UInt32]$leaf.rva -and $hex -ceq [string]$leaf.bytes_hex -and $digest -ceq [string]$leaf.sha256)
  Record-Result "PE export $($leaf.symbol) has consistent code range and size" ($raw.Length -eq ([int]$leaf.code_end_offset-[int]$leaf.code_start_offset) -and $raw.Length -eq [int]$leaf.size_bytes)
 }
 $functionMap=Get-Content ($dllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
 Record-Result 'Only ordinary language functions have RUNTIME_FUNCTION records; native helpers remain true leafs' (@($functionMap.functions|Where-Object {$_.symbol -ceq 'SharnouSehFixture'}).Count -eq 1 -and @($functionMap.functions|Where-Object {$_.symbol -in @('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')}).Count -eq 0)

 $hostSource=@'
using System;
using System.Runtime.InteropServices;
[UnmanagedFunctionPointer(CallingConvention.Winapi)]
public delegate int SharnouSehPersonalityCallback(IntPtr exceptionRecord, UInt64 establisherFrame, IntPtr contextRecord, IntPtr dispatcherContext);
[UnmanagedFunctionPointer(CallingConvention.Winapi)]
public delegate UInt32 SharnouSehAbiProbeCallback(UInt64 arg1, UInt64 arg2, UInt64 arg3, UInt64 arg4);
[UnmanagedFunctionPointer(CallingConvention.Winapi)]
public delegate int SharnouSehStackProbeCallback(UInt64 arg1, UInt64 arg2, UInt64 arg3, UInt64 arg4);
public static class SharnouSehC1Host {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
 public static extern IntPtr LoadLibraryW(string path);
 [DllImport("kernel32.dll", CharSet=CharSet.Ansi, SetLastError=true)]
 public static extern IntPtr GetProcAddress(IntPtr module, string name);
 [DllImport("kernel32.dll", SetLastError=true)]
 [return: MarshalAs(UnmanagedType.Bool)]
 public static extern bool FreeLibrary(IntPtr module);
}
'@
 if(-not ('SharnouSehC1Host' -as [type])){Add-Type -TypeDefinition $hostSource -Language CSharp}
 $module=[SharnouSehC1Host]::LoadLibraryW($dllPath)
 if($module -eq [IntPtr]::Zero){throw "LoadLibraryW failed for C1 DLL: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
 try{
  Record-Result 'Windows LoadLibraryW loads the generated native SEH DLL' ($module -ne [IntPtr]::Zero -and [Environment]::Is64BitProcess)
  $personalityAddress=[SharnouSehC1Host]::GetProcAddress($module,'SharnouSehPersonality')
  $abiAddress=[SharnouSehC1Host]::GetProcAddress($module,'SharnouSehAbiProbe')
  $stackAddress=[SharnouSehC1Host]::GetProcAddress($module,'SharnouSehStackProbe')
  Record-Result 'GetProcAddress resolves all three native callback/probe exports' ($personalityAddress -ne [IntPtr]::Zero -and $abiAddress -ne [IntPtr]::Zero -and $stackAddress -ne [IntPtr]::Zero)
  if($personalityAddress -eq [IntPtr]::Zero -or $abiAddress -eq [IntPtr]::Zero -or $stackAddress -eq [IntPtr]::Zero){throw 'One or more native callback exports could not be resolved.'}
  $personality=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($personalityAddress,[SharnouSehPersonalityCallback])
  $abiProbe=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($abiAddress,[SharnouSehAbiProbeCallback])
  $stackProbe=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($stackAddress,[SharnouSehStackProbeCallback])
  Record-Result 'Win64 unmanaged delegates bind the exact four-slot callback signatures' ($null -ne $personality -and $null -ne $abiProbe -and $null -ne $stackProbe)

  $exceptionRecord=[Runtime.InteropServices.Marshal]::AllocHGlobal(0x100)
  $context=[Runtime.InteropServices.Marshal]::AllocHGlobal(0x4D0)
  $dispatcher=[Runtime.InteropServices.Marshal]::AllocHGlobal(0x100)
  $frame=[Runtime.InteropServices.Marshal]::AllocHGlobal(0x100)
  try{
   $zeroSmall=[byte[]]::new(0x100);$zeroContext=[byte[]]::new(0x4D0)
   [Runtime.InteropServices.Marshal]::Copy($zeroSmall,0,$exceptionRecord,$zeroSmall.Length)
   [Runtime.InteropServices.Marshal]::Copy($zeroContext,0,$context,$zeroContext.Length)
   [Runtime.InteropServices.Marshal]::Copy($zeroSmall,0,$dispatcher,$zeroSmall.Length)
   [Runtime.InteropServices.Marshal]::Copy($zeroSmall,0,$frame,$zeroSmall.Length)
   $personalityCalls=0
   foreach($i in 0..5){
    $disposition=[int]$personality.Invoke($exceptionRecord,[UInt64]$frame.ToInt64(),$context,$dispatcher)
    $personalityCalls++
    Record-Result "Direct PEXCEPTION_ROUTINE ABI invocation $($i+1) returns EXCEPTION_CONTINUE_SEARCH" ($disposition -eq 1) "actual=$disposition expected=1"
   }
   $abiCases=@(
    @{a=[Convert]::ToUInt64('1122334455667788',16);b=[Convert]::ToUInt64('8877665544332211',16);c=[Convert]::ToUInt64('AABBCCDDEEFF0011',16);d=[Convert]::ToUInt64('FFEEDDCCBBAA9988',16)},
    @{a=[UInt64]0x0000000010203040;b=[UInt64]0x00000000DEADBEEF;c=[UInt64]0x00000000C001D00D;d=[UInt64]0x0000000076543210},
    @{a=[Convert]::ToUInt64('FFFFFFFF00000001',16);b=[UInt64]0x00000000FFFFFFFF;c=[Convert]::ToUInt64('ABCDEF0100000002',16);d=[UInt64]0x0000000000000004}
   )
   foreach($case in $abiCases){
    $mask=[UInt64]4294967295
    $expected=[UInt32](($case.a -band $mask) -bxor ($case.b -band $mask) -bxor ($case.c -band $mask) -bxor ($case.d -band $mask))
    $observed=[UInt32]$abiProbe.Invoke($case.a,$case.b,$case.c,$case.d)
    Record-Result 'Native ABI probe reads RCX/RDX/R8/R9 and returns low-DWORD XOR in EAX' ($observed -eq $expected) ("observed=0x{0:X8} expected=0x{1:X8}" -f $observed,$expected)
   }
   $stackCalls=0
   foreach($i in 0..11){
    $stackResult=[int]$stackProbe.Invoke([UInt64]$i,[UInt64]($i+1),[UInt64]($i+2),[UInt64]($i+3))
    $stackCalls++
    Record-Result "Native stack probe verifies RSP alignment and all 32 shadow-space bytes through four qword stores/loads (call $($i+1))" ($stackResult -eq 1) "return=$stackResult expected=1"
   }
  }finally{
   foreach($p in @($exceptionRecord,$context,$dispatcher,$frame)){if($p -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($p)}}
  }
  [GC]::KeepAlive($personality);[GC]::KeepAlive($abiProbe);[GC]::KeepAlive($stackProbe)
 }finally{
  if(-not [SharnouSehC1Host]::FreeLibrary($module)){throw "FreeLibrary failed after direct callback tests: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
  Record-Result 'Native SEH DLL unloads cleanly after direct callback invocations' $true
 }

 Invoke-CompileReject 'Reject native SEH personality option on executable output' $source 'Executable' -EnableNative
 $collisionSource=@'
export fn SharnouSehFixture(string left, string right) { return sh_string_equal(left, right); }
fn SharnouSehPersonality(int value) { return value; }
'@
 Invoke-CompileReject 'Reject source redefinition of a reserved native personality leaf symbol' $collisionSource 'DynamicLibrary' -EnableNative
 $noExportSource=@'
fn InternalOnly(int value) { return value; }
'@
 Invoke-CompileReject 'Reject native personality opt-in without an ordinary owned language export' $noExportSource 'DynamicLibrary' -EnableNative

 $nativeManifestPath=$dllPath+'.native-seh-personality.json'
 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.1';source_commit=$head;workflow_commit=$head
  platform='Windows';architecture='AMD64'
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed);assertions=$script:assertions.ToArray()
  dll_sha256=(Get-Sha256 $dllPath);baseline_dll_sha256=(Get-Sha256 $baselinePath);manifest_sha256=(Get-Sha256 $nativeManifestPath)
  personality_direct_calls=$personalityCalls;abi_probe_cases=$abiCases.Count;stack_probe_calls=$stackCalls
  stack_probe_shadow_bytes=32;stack_probe_shadow_slots=4
  callback_return_disposition=1;direct_callback_invoked=$true;dispatcher_invoked=$false;raise_exception_called=$false
  native_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0 -and ($script:passed+$script:failed) -ge 25){'PASS_WINDOWS_NATIVE_SEH_PERSONALITY_ABI'}else{'FAIL_WINDOWS_NATIVE_SEH_PERSONALITY_ABI'}
 }
 $reportPath=Join-Path $build 'nc3b4c1-native-seh-personality-evidence.json'
 [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
 Write-Host "NC.3B.4C.1: $($script:passed) PASS / $($script:failed) FAIL"
 if($script:failed -ne 0 -or ($script:passed+$script:failed) -lt 25){throw 'C1 native SEH personality ABI qualification failed.'}
}catch{
 if($script:failed -eq 0){$script:failed=1}
 Write-Error $_
 exit 1
}
