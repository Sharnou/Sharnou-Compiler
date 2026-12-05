[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C2B1'
$reportPath=Join-Path $build 'nc3b4c2b2-debugger-evidence.json'
$transcriptPath=Join-Path $build 'nc3b4c2b2-debug-event-transcript.json'
$childPath=Join-Path $build 'C2B2-Child.ps1'
$childReport=Join-Path $build 'C2B2-child-preinvoke.json'
$unexpectedReturn=Join-Path $build 'C2B2-child-returned.json'
$dllPath=Join-Path $build 'RaiseExceptionOwner.dll'
$b1ReportPath=Join-Path $build 'nc3b4c2b1-evidence.json'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'C2B.2 requires a full exact source commit SHA.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C2B.2 is not executing at the exact workflow head.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C2B.2 requires native Windows x64 PowerShell on AMD64.'}
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:events=[Collections.Generic.List[object]]::new()
$script:firstChance=0;$script:secondChance=0;$script:initialBreakpoint=0
$script:childExit=[UInt32]0;$script:targetThread=[UInt32]0;$script:envelopePointer=[UInt64]0
function Record-Result([string]$Name,[bool]$Passed,[string]$Details=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};details=$Details})
 if($Passed){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name - $Details"}
}
function New-DynamicAssembly([Reflection.AssemblyName]$Name){
 $method=[Reflection.Emit.AssemblyBuilder].GetMethod('DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,$null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
 if($null -ne $method){return $method.Invoke($null,[object[]]@($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run))}
 return [AppDomain]::CurrentDomain.DefineDynamicAssembly($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function New-NativeInteropType {
 $assembly=New-DynamicAssembly ([Reflection.AssemblyName]::new('SharnouC2B2DebuggerInterop'))
 $module=$assembly.DefineDynamicModule('SharnouC2B2DebuggerInteropModule')
 $builder=$module.DefineType('SharnouC2B2NativeMethods',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
 $attrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
 $preserve=[Reflection.MethodImplAttributes]::PreserveSig
 function Add-PInvoke {
  param($Builder,[string]$MethodName,[string]$EntryPoint,[Type]$ReturnType,[Type[]]$Parameters,[Runtime.InteropServices.CharSet]$CharSet=[Runtime.InteropServices.CharSet]::None)
  $method=$Builder.DefinePInvokeMethod($MethodName,'kernel32.dll',$EntryPoint,$attrs,[Reflection.CallingConventions]::Standard,$ReturnType,$Parameters,[Runtime.InteropServices.CallingConvention]::Winapi,$CharSet)
  $method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor $preserve)
 }
 Add-PInvoke $builder 'LoadLibraryW' 'LoadLibraryW' ([IntPtr]) ([Type[]]@([string])) ([Runtime.InteropServices.CharSet]::Unicode)
 Add-PInvoke $builder 'GetProcAddress' 'GetProcAddress' ([IntPtr]) ([Type[]]@([IntPtr],[string])) ([Runtime.InteropServices.CharSet]::Ansi)
 Add-PInvoke $builder 'GetModuleHandleW' 'GetModuleHandleW' ([IntPtr]) ([Type[]]@([string])) ([Runtime.InteropServices.CharSet]::Unicode)
 Add-PInvoke $builder 'FreeLibrary' 'FreeLibrary' ([bool]) ([Type[]]@([IntPtr]))
 Add-PInvoke $builder 'CreateProcessW' 'CreateProcessW' ([bool]) ([Type[]]@([string],[Text.StringBuilder],[IntPtr],[IntPtr],[bool],[UInt32],[IntPtr],[string],[IntPtr],[IntPtr])) ([Runtime.InteropServices.CharSet]::Unicode)
 Add-PInvoke $builder 'WaitForDebugEvent' 'WaitForDebugEvent' ([bool]) ([Type[]]@([IntPtr],[UInt32]))
 Add-PInvoke $builder 'ContinueDebugEvent' 'ContinueDebugEvent' ([bool]) ([Type[]]@([UInt32],[UInt32],[UInt32]))
 Add-PInvoke $builder 'ReadProcessMemory' 'ReadProcessMemory' ([bool]) ([Type[]]@([IntPtr],[IntPtr],[IntPtr],[UIntPtr],[IntPtr]))
 Add-PInvoke $builder 'TerminateProcess' 'TerminateProcess' ([bool]) ([Type[]]@([IntPtr],[UInt32]))
 Add-PInvoke $builder 'CloseHandle' 'CloseHandle' ([bool]) ([Type[]]@([IntPtr]))
 return $builder.CreateType()
}
function New-StringPairDelegateType([Reflection.Emit.ModuleBuilder]$Module){
 $builder=$Module.DefineType('SharnouC2B2OwnerDelegate',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed,[MulticastDelegate])
 $ctor=$builder.DefineConstructor([Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
 $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
 $invoke=$builder.DefineMethod('Invoke',[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual,[int],[Type[]]@([IntPtr],[UInt32],[IntPtr],[UInt32]))
 $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
 $ctorInfo=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
 $builder.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($ctorInfo,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi)))
 return $builder.CreateType()
}
function Read-RemoteBytes {
 param([Type]$Native,[IntPtr]$Process,[UInt64]$Address,[int]$Length)
 $remoteBuffer=[Runtime.InteropServices.Marshal]::AllocHGlobal($Length)
 $readBuffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
 try{
  [Runtime.InteropServices.Marshal]::WriteInt64($readBuffer,0)
  $ok=$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@($Process,[IntPtr]([Int64]$Address),$remoteBuffer,[UIntPtr]::new([UInt64]$Length),$readBuffer))
  $read=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($readBuffer)
  if(-not $ok -or $read -ne [UInt64]$Length){throw "ReadProcessMemory failed/short read at 0x$('{0:X}' -f $Address): Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error()), bytes=$read"}
  $data=[byte[]]::new($Length);[Runtime.InteropServices.Marshal]::Copy($remoteBuffer,$data,0,$Length);return $data
 }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($remoteBuffer);[Runtime.InteropServices.Marshal]::FreeHGlobal($readBuffer)}
}
$childSource=@'
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$DllPath,[Parameter(Mandatory=$true)][string]$IatRvaHex,[Parameter(Mandatory=$true)][string]$ReportPath,[Parameter(Mandatory=$true)][string]$UnexpectedReturnPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function New-DynamicAssembly([Reflection.AssemblyName]$Name){
 $method=[Reflection.Emit.AssemblyBuilder].GetMethod('DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,$null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
 if($null -ne $method){return $method.Invoke($null,[object[]]@($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run))}
 return [AppDomain]::CurrentDomain.DefineDynamicAssembly($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
$assembly=New-DynamicAssembly ([Reflection.AssemblyName]::new('SharnouC2B2ChildInterop'))
$module=$assembly.DefineDynamicModule('SharnouC2B2ChildInteropModule')
$builder=$module.DefineType('SharnouC2B2ChildNativeMethods',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
$attrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
$preserve=[Reflection.MethodImplAttributes]::PreserveSig
function Add-PInvoke($Name,$Entry,$Ret,[Type[]]$Params,$Charset){
 $m=$builder.DefinePInvokeMethod($Name,'kernel32.dll',$Entry,$attrs,[Reflection.CallingConventions]::Standard,$Ret,$Params,[Runtime.InteropServices.CallingConvention]::Winapi,$Charset)
 $m.SetImplementationFlags($m.GetMethodImplementationFlags() -bor $preserve)
}
Add-PInvoke 'LoadLibraryW' 'LoadLibraryW' ([IntPtr]) ([Type[]]@([string])) ([Runtime.InteropServices.CharSet]::Unicode)
Add-PInvoke 'GetProcAddress' 'GetProcAddress' ([IntPtr]) ([Type[]]@([IntPtr],[string])) ([Runtime.InteropServices.CharSet]::Ansi)
Add-PInvoke 'GetModuleHandleW' 'GetModuleHandleW' ([IntPtr]) ([Type[]]@([string])) ([Runtime.InteropServices.CharSet]::Unicode)
Add-PInvoke 'FreeLibrary' 'FreeLibrary' ([bool]) ([Type[]]@([IntPtr])) ([Runtime.InteropServices.CharSet]::None)
$native=$builder.CreateType()
$load=$native.GetMethod('LoadLibraryW');$get=$native.GetMethod('GetProcAddress');$getModule=$native.GetMethod('GetModuleHandleW')
$moduleArgs=[object[]]@([string][IO.Path]::GetFullPath($DllPath))
$dll=[IntPtr]$load.Invoke($null,$moduleArgs)
if($dll -eq [IntPtr]::Zero){throw "Child LoadLibraryW failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
$kernel=[IntPtr]$getModule.Invoke($null,[object[]]@('kernel32.dll'))
if($kernel -eq [IntPtr]::Zero){throw 'Child GetModuleHandleW(kernel32.dll) returned NULL.'}
$expected=[IntPtr]$get.Invoke($null,[object[]]@($kernel,'RaiseException'))
if($expected -eq [IntPtr]::Zero){throw 'Child GetProcAddress(kernel32, RaiseException) returned NULL.'}
$iatRva=[UInt64]::Parse($IatRvaHex,[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
if($iatRva -gt [Int32]::MaxValue){throw 'C2B.2 IAT RVA exceeds process-local Marshal.ReadIntPtr offset bounds.'}
$resolved=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr($dll,[int]$iatRva)
if($resolved -eq [IntPtr]::Zero -or $resolved -ne $expected){throw 'Loaded PE IAT entry does not resolve to the child process GetProcAddress(kernel32, RaiseException) address.'}
$export=[IntPtr]$get.Invoke($null,[object[]]@($dll,'PersonalityHandlerOwner'))
if($export -eq [IntPtr]::Zero){throw 'Child GetProcAddress(PersonalityHandlerOwner) returned NULL.'}
$delegateBuilder=$module.DefineType('SharnouC2B2OwnerDelegate',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed,[MulticastDelegate])
$ctor=$delegateBuilder.DefineConstructor([Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
$ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
$invoke=$delegateBuilder.DefineMethod('Invoke',[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual,[int],[Type[]]@([IntPtr],[UInt32],[IntPtr],[UInt32]))
$invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
$attrCtor=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
$delegateBuilder.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($attrCtor,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi)))
$delegateType=$delegateBuilder.CreateType()
$call=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($export,$delegateType)
$leftBytes=[Text.Encoding]::ASCII.GetBytes('SHARNOU-C2B2-LEFT')
$rightBytes=[Text.Encoding]::ASCII.GetBytes('SHARNOU-C2B2-RIGHT')
$left=[Runtime.InteropServices.Marshal]::AllocHGlobal($leftBytes.Length)
$right=[Runtime.InteropServices.Marshal]::AllocHGlobal($rightBytes.Length)
try{
 [Runtime.InteropServices.Marshal]::Copy($leftBytes,0,$left,$leftBytes.Length)
 [Runtime.InteropServices.Marshal]::Copy($rightBytes,0,$right,$rightBytes.Length)
 $base=[UInt64]$dll.ToInt64();$resolvedValue=[UInt64]$resolved.ToInt64();$expectedValue=[UInt64]$expected.ToInt64()
 $pre=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B.2';process_id=$PID
  module_base=('0x{0:X16}' -f $base);dll_path=[IO.Path]::GetFullPath($DllPath)
  iat_rva=('0x{0:X8}' -f $iatRva);iat_value=('0x{0:X16}' -f $resolvedValue)
  getproc_raiseexception=('0x{0:X16}' -f $expectedValue)
  export_resolved=$true;input_left_length=$leftBytes.Length;input_right_length=$rightBytes.Length
  invocation_started=$false;source_commit=[string]$env:SHARNOU_EXACT_HEAD_SHA
 }
 [IO.File]::WriteAllText($ReportPath,($pre|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 # This is the real exported Sharnou function. No personality callback or OS exception
 # handler is installed by the child host; the debugger observes the native RaiseException.
 $result=[int]$call.DynamicInvoke([object[]]@($left,[UInt32]$leftBytes.Length,$right,[UInt32]$rightBytes.Length))
 [IO.File]::WriteAllText($UnexpectedReturnPath,("native export unexpectedly returned: "+$result),[Text.UTF8Encoding]::new($false))
 [Environment]::Exit(0xB2B2)
}finally{
 [Runtime.InteropServices.Marshal]::FreeHGlobal($left)
 [Runtime.InteropServices.Marshal]::FreeHGlobal($right)
}
'@
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 if(-not(Test-Path -LiteralPath $dllPath -PathType Leaf) -or -not(Test-Path -LiteralPath $b1ReportPath -PathType Leaf)){throw 'C2B.2 requires the exact C2B.1 DLL and evidence report generated earlier in this same exact-head workflow.'}
 $b1=Get-Content -LiteralPath $b1ReportPath -Raw|ConvertFrom-Json
 if($b1.source_commit -cne $head -or $b1.workflow_commit -cne $head -or $b1.failed -ne 0 -or $b1.result -cne 'PASS_WINDOWS_C2B1_RAISEEXCEPTION_IMPORT_AND_CALLSITE'){throw 'C2B.1 prerequisite report is stale, incomplete or not a pass.'}
 if((Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne $b1.final_dll_sha256){throw 'C2B.1 final DLL hash does not match its exact-head evidence report.'}
 foreach($path in @($childReport,$unexpectedReturn,$reportPath,$transcriptPath)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
 [IO.File]::WriteAllText($childPath,$childSource,[Text.UTF8Encoding]::new($false))
 $native=New-NativeInteropType
 $eventMemory=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
 $startupMemory=[Runtime.InteropServices.Marshal]::AllocHGlobal(104)
 $processInfoMemory=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
 try{
  [byte[]]$zeroEvent=[byte[]]::new(176);[Runtime.InteropServices.Marshal]::Copy($zeroEvent,0,$eventMemory,176)
  [byte[]]$zeroStartup=[byte[]]::new(104);[Runtime.InteropServices.Marshal]::Copy($zeroStartup,0,$startupMemory,104)
  [byte[]]$zeroProcess=[byte[]]::new(24);[Runtime.InteropServices.Marshal]::Copy($zeroProcess,0,$processInfoMemory,24)
  [Runtime.InteropServices.Marshal]::WriteInt32($startupMemory,0,104)
  $pwsh=[IO.Path]::Combine($PSHOME,'pwsh.exe')
  if(-not(Test-Path -LiteralPath $pwsh -PathType Leaf)){throw "C2B.2 child host is missing: $pwsh"}
  $iatHex=[string]$b1.import_directory.iat_rva
  $childArguments=@('-NoLogo','-NoProfile','-NonInteractive','-File',$childPath,$dllPath,$iatHex,$childReport,$unexpectedReturn)
  $quoted=@($childArguments|ForEach-Object {'"'+($_ -replace '"','\"')+'"'})
  $commandLine=[Text.StringBuilder]::new('"'+$pwsh+'" '+($quoted -join ' '))
  $create=$native.GetMethod('CreateProcessW')
  $processInfo=[object[]]@([string]$pwsh,$commandLine,[IntPtr]::Zero,[IntPtr]::Zero,$false,[UInt32]0x08000002,[IntPtr]::Zero,[string]$build,$startupMemory,$processInfoMemory)
  $created=[bool]$create.Invoke($null,$processInfo)
  if(-not $created){throw "CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
  $processHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr($processInfoMemory,0)
  $threadHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr($processInfoMemory,8)
  $processId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfoMemory,16)
  if($processHandle -eq [IntPtr]::Zero -or $threadHandle -eq [IntPtr]::Zero -or $processId -eq 0){throw 'CreateProcessW returned incomplete PROCESS_INFORMATION.'}
  $exitSeen=$false;$eventCount=0;$timer=[Diagnostics.Stopwatch]::StartNew()
  $continueMethod=$native.GetMethod('ContinueDebugEvent');$waitMethod=$native.GetMethod('WaitForDebugEvent')
  try{
   while(-not $exitSeen -and $eventCount -lt 512 -and $timer.Elapsed.TotalSeconds -lt 40){
    [byte[]]$zero=[byte[]]::new(176);[Runtime.InteropServices.Marshal]::Copy($zero,0,$eventMemory,176)
    $ok=[bool]$waitMethod.Invoke($null,[object[]]@($eventMemory,[UInt32]500))
    if(-not $ok){
     $errorCode=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
     if($errorCode -eq 121 -or $errorCode -eq 258){continue}
     throw "WaitForDebugEvent failed: Win32=$errorCode"
    }
    $eventCount++
    $code=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,0)
    $eventPid=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,4)
    $tid=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,8)
    $continueStatus=[UInt32]0x00010002
    $event=[ordered]@{event_code=$code;process_id=$eventPid;thread_id=$tid;continue_status='DBG_CONTINUE'}
    if($eventPid -ne $processId){throw "C2B.2 received a debug event for unexpected PID $eventPid (expected $processId)."}
    if($code -eq 1){
     $exceptionCode=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,16)
     $flags=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,20)
     $address=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($eventMemory,32)
     $parameterCount=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,40)
     $firstChance=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,168)
     $event.exception_code=('0x{0:X8}' -f $exceptionCode);$event.exception_flags=('0x{0:X8}' -f $flags);$event.first_chance=$firstChance
     $event.exception_address=('0x{0:X16}' -f $address);$event.parameter_count=$parameterCount
     if($exceptionCode -eq [UInt32]0x80000003 -and $script:initialBreakpoint -eq 0 -and $script:firstChance -eq 0){
      $script:initialBreakpoint++
      $event.note='initial loader breakpoint only';$event.continue_status='DBG_CONTINUE';$continueStatus=[UInt32]0x00010002
     }elseif($exceptionCode -eq [UInt32]0xE0530001){
      $tag=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($eventMemory,48)
      $envelope=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($eventMemory,56)
      $cookie=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($eventMemory,64)
      $event.parameter0=('0x{0:X16}' -f $tag);$event.parameter1=('0x{0:X16}' -f $envelope);$event.parameter2=('0x{0:X16}' -f $cookie)
      if($flags -ne 1 -or $parameterCount -ne 3 -or $tag -ne [UInt64]0x534841524E4F5531 -or $envelope -eq 0 -or $cookie -ne [UInt64]1128411697){throw 'C2B.2 RaiseException record does not match the exact noncontinuable three-argument Sharnou tag/envelope/cookie contract.'}
      if($firstChance -eq 1){
       $script:firstChance++
       if($script:firstChance -ne 1){throw 'C2B.2 observed duplicate first-chance Sharnou exception events.'}
       $script:targetThread=$tid;$script:envelopePointer=$envelope
       $remote=Read-RemoteBytes -Native $native -Process $processHandle -Address $envelope -Length 32
       $magic=[UInt32][BitConverter]::ToUInt32($remote,0);$size=[UInt16][BitConverter]::ToUInt16($remote,4);$version=[UInt16][BitConverter]::ToUInt16($remote,6)
       $remoteCookie=[UInt64][BitConverter]::ToUInt64($remote,8);$reserved0=[UInt64][BitConverter]::ToUInt64($remote,16);$reserved1=[UInt64][BitConverter]::ToUInt64($remote,24)
       if($magic -ne [UInt32]0x32424853 -or $size -ne 32 -or $version -ne 1 -or $remoteCookie -ne $cookie -or $reserved0 -ne 0 -or $reserved1 -ne 0){throw 'C2B.2 remote stack envelope bytes do not match SHB2 size/version/cookie/reserved-word contract.'}
       if(-not(Test-Path -LiteralPath $childReport -PathType Leaf)){throw 'C2B.2 child pre-invocation loader/IAT report was not committed before RaiseException.'}
       $pre=Get-Content -LiteralPath $childReport -Raw|ConvertFrom-Json
       if($pre.process_id -ne $processId){throw 'C2B.2 child pre-invocation report PID does not match the debugged process.'}
       if($pre.source_commit -cne $head -or -not $pre.export_resolved){throw 'C2B.2 child report does not bind the exact source head or exported owner lookup.'}
       $moduleBase=[UInt64]::Parse(([string]$pre.module_base).Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
       $iatRva=[UInt64]::Parse(([string]$pre.iat_rva).Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
       $expectedIat=[UInt64]::Parse(([string]$pre.getproc_raiseexception).Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
       $reportedIat=[UInt64]::Parse(([string]$pre.iat_value).Substring(2),[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
       $remoteIatBytes=Read-RemoteBytes -Native $native -Process $processHandle -Address ($moduleBase+$iatRva) -Length 8
       $remoteIat=[UInt64][BitConverter]::ToUInt64($remoteIatBytes,0)
       if($remoteIat -eq 0 -or $remoteIat -ne $expectedIat -or $remoteIat -ne $reportedIat){throw 'C2B.2 remote loaded IAT does not resolve to the same-process GetProcAddress(kernel32, RaiseException) address.'}
       $event.envelope_magic=('0x{0:X8}' -f $magic);$event.envelope_size=$size;$event.envelope_version=$version
       $event.module_base=[string]$pre.module_base;$event.iat_rva=[string]$pre.iat_rva
       $event.loaded_iat_value=('0x{0:X16}' -f $remoteIat);$event.getproc_raiseexception=('0x{0:X16}' -f $expectedIat)
       $event.continue_status='DBG_EXCEPTION_NOT_HANDLED';$continueStatus=[UInt32]0x80010001
      }elseif($firstChance -eq 0){
       $script:secondChance++
       if($script:secondChance -ne 1){throw 'C2B.2 observed duplicate second-chance Sharnou exception events.'}
       if($tid -ne $script:targetThread -or $envelope -ne $script:envelopePointer){throw 'C2B.2 second-chance event did not preserve the same originating thread and frame-envelope pointer.'}
       $event.continue_status='DBG_EXCEPTION_NOT_HANDLED';$continueStatus=[UInt32]0x80010001
      }else{throw "C2B.2 unexpected dwFirstChance value: $firstChance"}
     }else{
      $event.continue_status='DBG_EXCEPTION_NOT_HANDLED';$continueStatus=[UInt32]0x80010001
     }
    }elseif($code -eq 5){
     $exitSeen=$true;$script:childExit=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($eventMemory,16)
     $event.exit_code=('0x{0:X8}' -f $script:childExit)
    }
    $script:events.Add([pscustomobject]$event)
    if(-not [bool]$continueMethod.Invoke($null,[object[]]@([UInt32]$eventPid,[UInt32]$tid,[UInt32]$continueStatus))){throw "ContinueDebugEvent failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
   }
   if(-not $exitSeen){[void]$native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($processHandle,[UInt32]0xC2B2));throw 'C2B.2 exceeded its bounded 40-second/512-event debugger loop.'}
  }finally{
   [void]$native.GetMethod('CloseHandle').Invoke($null,[object[]]@($threadHandle))
   [void]$native.GetMethod('CloseHandle').Invoke($null,[object[]]@($processHandle))
  }
 }finally{
  [Runtime.InteropServices.Marshal]::FreeHGlobal($eventMemory)
  [Runtime.InteropServices.Marshal]::FreeHGlobal($startupMemory)
  [Runtime.InteropServices.Marshal]::FreeHGlobal($processInfoMemory)
 }
 Record-Result 'Child loaded the exact C2B.1 final PE with Windows LoadLibraryW before invocation' (Test-Path -LiteralPath $childReport)
 $pre=Get-Content -LiteralPath $childReport -Raw|ConvertFrom-Json
 Record-Result 'Child loader-bound RaiseException IAT value equals same-process GetProcAddress(kernel32, RaiseException)' ([string]$pre.iat_value -ceq [string]$pre.getproc_raiseexception)
 Record-Result 'Parent ReadProcessMemory independently re-read the loaded child IAT slot and matched the resolved export address' (@($script:events|Where-Object {$_.loaded_iat_value}).Count -eq 1)
 Record-Result 'One real first-chance 0xE0530001 event carried three validated Sharnou exception arguments' ($script:firstChance -eq 1)
 Record-Result 'Parent debugger forwarded the original noncontinuable first-chance exception with DBG_EXCEPTION_NOT_HANDLED' (@($script:events|Where-Object {$_.exception_code -eq '0xE0530001' -and $_.first_chance -eq 1 -and $_.continue_status -eq 'DBG_EXCEPTION_NOT_HANDLED'}).Count -eq 1)
 Record-Result 'Remote frame-local envelope bytes were read at first chance and validated without pointer dereference in parent' (@($script:events|Where-Object {$_.envelope_magic -eq '0x32424853'}).Count -eq 1)
 Record-Result 'One corresponding last-chance event reached the debugger after OS search continued' ($script:secondChance -eq 1)
 Record-Result 'Last-chance event retained the originating thread and exact exception argument contract' (@($script:events|Where-Object {$_.exception_code -eq '0xE0530001' -and $_.first_chance -eq 0}).Count -eq 1)
 Record-Result 'Debugger forwarded last-chance exception as unhandled and observed the child process exit' ($exitSeen -and $script:childExit -eq [UInt32]0xE0530001)
 Record-Result 'C2B.2 evidence boundary remains before personality entry, dispatch completion, catch transfer and cleanup' ($script:firstChance -eq 1 -and $script:secondChance -eq 1)
 if(Test-Path -LiteralPath $unexpectedReturn){Record-Result 'Native RaiseException call did not return normally' $false (Get-Content $unexpectedReturn -Raw)}
 else{Record-Result 'Native RaiseException call did not return normally' ($script:firstChance -eq 1)}
 $transcript=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B.2';source_commit=$head;workflow_commit=$head
  child_process_id=$processId;initial_breakpoint_events=$script:initialBreakpoint;first_chance_count=$script:firstChance;second_chance_count=$script:secondChance
  exception_code='0xE0530001';exception_flags='0x00000001';parameter_count=3;tag='0x534841524E4F5531'
  envelope_pointer=('0x{0:X16}' -f $script:envelopePointer);originating_thread_id=$script:targetThread;child_exit_code=('0x{0:X8}' -f $script:childExit)
  first_chance_forwarded_as='DBG_EXCEPTION_NOT_HANDLED';second_chance_forwarded_as='DBG_EXCEPTION_NOT_HANDLED'
  personality_entry_observed=$false;dispatcher_invocation_enabled=$false;native_dispatch_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false
  events=$script:events.ToArray()
 }
 [IO.File]::WriteAllText($transcriptPath,($transcript|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B.2';source_commit=$head;workflow_commit=$head;platform='Windows';architecture='AMD64'
  b1_dll_sha256=$b1.final_dll_sha256;b1_import_rva=$b1.import_directory.rva;b1_iat_rva=$b1.import_directory.iat_rva
  loader=[pscustomobject]@{LoadLibraryW_succeeded=$true;GetProcAddress_owner_succeeded=$true;loaded_iat_equals_kernel32_RaiseException=$true;parent_remote_memory_read_verified=$true}
  exception=[pscustomobject]@{code='0xE0530001';flags=1;parameter_count=3;first_chance_count=$script:firstChance;second_chance_count=$script:secondChance;first_chance_continue_status='DBG_EXCEPTION_NOT_HANDLED';second_chance_continue_status='DBG_EXCEPTION_NOT_HANDLED';envelope_magic='0x32424853';envelope_size=32;envelope_version=1;generation_cookie=1128411697}
  child=[pscustomobject]@{process_id=$processId;originating_thread_id=$script:targetThread;exit_code=('0x{0:X8}' -f $script:childExit)}
  explicit_nonclaims=@('EHANDLER personality entry was not instrumented or observed','C2C actual OS personality invocation remains separate','no catch selection or transfer','no UHANDLER or cleanup execution','no CPUID/XGETBV execution')
  personality_entry_observed=$false;dispatcher_invocation_enabled=$false;native_dispatch_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed);assertions=$script:assertions.ToArray()
  transcript_sha256=(Get-FileHash -LiteralPath $transcriptPath -Algorithm SHA256).Hash.ToLowerInvariant()
  result=$(if($script:failed -eq 0){'PASS_WINDOWS_RAISEEXCEPTION_LOADER_AND_FIRST_SECOND_CHANCE_DEBUGGER'}else{'FAIL'})
 }
 [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 14),[Text.UTF8Encoding]::new($false))
 Write-Host ("C2B.2 result: {0} ({1}/{2})" -f $report.result,$script:passed,($script:passed+$script:failed))
 if($script:failed -ne 0){throw 'C2B.2 failed one or more Windows exact-head assertions.'}
}catch{
 $failure=[pscustomobject]@{schema_version=1;milestone='NC.3B.4C.2B.2';source_commit=$head;workflow_commit=$head;result='FAIL';passed=$script:passed;failed=($script:failed+1);error=$_.Exception.Message;assertions=$script:assertions.ToArray()}
 [IO.File]::WriteAllText($reportPath,($failure|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 throw
}
