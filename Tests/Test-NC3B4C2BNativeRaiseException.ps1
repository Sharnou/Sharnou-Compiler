[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C2B'
$sourcePath=Join-Path $build 'RaiseExceptionOwner.sharnou'
$dllPath=Join-Path $build 'RaiseExceptionOwner.dll'
$handlerMapPath=Join-Path $build 'handler-map.json'
$scopeMapPath=Join-Path $build 'scope-map.json'
$ledgerPath=$dllPath+'.nc3b3a.json'
$unwindPath=$dllPath+'.unwindinfo.json'
$nativePath=$dllPath+'.native-seh-personality.json'
$linkPath=$dllPath+'.unwind-linkmap.json'
$childPath=Join-Path $build 'C2B-Child.ps1'
$transcriptPath=Join-Path $build 'debug-event-transcript.json'
$reportPath=Join-Path $build 'nc3b4c2b-evidence.json'
$head=(& git -C $repoRoot rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'C2B requires a full exact source commit SHA.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C2B requires native Windows x64 PowerShell on AMD64.'}
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:events=[Collections.Generic.List[object]]::new()
$script:firstChance=0;$script:lastChance=0;$script:childExit=[UInt32]0
function Record-Result([string]$Name,[bool]$Passed,[string]$Details=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};details=$Details})
 if($Passed){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name - $Details"}
}
function Read-U16([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+2 -gt $Bytes.Length){throw 'C2B PE U16 read exceeds file bounds.'};return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)}
function Read-U32([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+4 -gt $Bytes.Length){throw 'C2B PE U32 read exceeds file bounds.'};return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)}
function Read-U64([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+8 -gt $Bytes.Length){throw 'C2B PE U64 read exceeds file bounds.'};return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)}
function Rva-Offset([UInt64]$Rva,[UInt64]$Length,[object[]]$Sections,[int]$FileLength){
 foreach($s in $Sections){if($Rva -ge [UInt64]$s.rva -and $Rva+$Length -le ([UInt64]$s.rva+[UInt64]$s.raw_size)){
  $offset=[UInt64]$s.raw_pointer+$Rva-[UInt64]$s.rva
  if($offset+$Length -le [UInt64]$FileLength){return [int]$offset}
 }}
 throw ('RVA range outside raw section bytes: 0x{0:X}+0x{1:X}' -f $Rva,$Length)
}
function Read-AsciiRva([byte[]]$Bytes,[UInt64]$Rva,[object[]]$Sections){
 $offset=Rva-Offset $Rva 1 $Sections $Bytes.Length
 $b=New-Object Text.StringBuilder
 for($i=0;$i -lt 64;$i++){if($offset+$i -ge $Bytes.Length){throw 'Unterminated C2B import string.'};$v=$Bytes[$offset+$i];if($v -eq 0){return $b.ToString()};if($v -gt 127){throw 'Non-ASCII C2B import string.'};[void]$b.Append([char]$v)}
 throw 'C2B import string exceeded 64 bytes.'
}
function Get-C2BPeLayout([byte[]]$Bytes,[object]$Ledger,[object]$Native){
 if($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){throw 'C2B image is not MZ.'}
 $pe=[int](Read-U32 $Bytes 0x3C)
 if($Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45 -or (Read-U16 $Bytes ($pe+4)) -ne 0x8664){throw 'C2B PE signature or AMD64 machine is invalid.'}
 $count=[int](Read-U16 $Bytes ($pe+6));$opt=$pe+24;$optSize=[int](Read-U16 $Bytes ($pe+20))
 if((Read-U16 $Bytes $opt) -ne 0x20B -or $optSize -lt 240){throw 'C2B image is not PE32+.'}
 $sections=[Collections.Generic.List[object]]::new()
 for($i=0;$i -lt $count;$i++){
  $h=$opt+$optSize+$i*40
  $sections.Add([pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0));header=$h;rva=(Read-U32 $Bytes ($h+12));raw_size=(Read-U32 $Bytes ($h+16));raw_pointer=(Read-U32 $Bytes ($h+20));flags=(Read-U32 $Bytes ($h+36));virtual_size=(Read-U32 $Bytes ($h+8))})
 }
 foreach($n in @('.text','.idata','.edata','.pdata','.xdata')){if(@($sections|Where-Object {$_.name -ceq $n}).Count -ne 1){throw "C2B PE must contain exactly one $n section."}}
 $text=@($sections|Where-Object {$_.name -ceq '.text'})[0];$idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0];$pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
 $importRva=Read-U32 $Bytes ($opt+120);$importSize=Read-U32 $Bytes ($opt+124);$iatRva=Read-U32 $Bytes ($opt+208);$iatSize=Read-U32 $Bytes ($opt+212)
 if($importRva -ne [UInt32]$idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ([UInt32]([UInt64]$idata.rva+0x80)) -or $iatSize -ne 0x10){throw 'C2B PE import/IAT data directories are not the exact single-import layout.'}
 if(($idata.flags -band 0xC0000000) -ne 0xC0000000 -or ($idata.flags -band 0x20000000) -ne 0){throw 'C2B .idata must be RW/NX.'}
 $io=Rva-Offset $importRva $importSize $sections.ToArray() $Bytes.Length
 $oft=Read-U32 $Bytes $io;$dllRva=Read-U32 $Bytes ($io+12);$firstThunk=Read-U32 $Bytes ($io+16)
 if($oft -ne ([UInt32]([UInt64]$idata.rva+0xA0)) -or $dllRva -ne ([UInt32]([UInt64]$idata.rva+0x40)) -or $firstThunk -ne ([UInt32]([UInt64]$idata.rva+0x80)) -or (Read-U32 $Bytes ($io+4)) -ne 0 -or (Read-U32 $Bytes ($io+8)) -ne 0){throw 'C2B import descriptor fields are not canonical.'}
 for($i=0;$i -lt 20;$i++){if($Bytes[$io+20+$i] -ne 0){throw 'C2B import descriptor has a second non-null entry.'}}
 if((Read-AsciiRva $Bytes $dllRva $sections.ToArray()) -cne 'KERNEL32.dll'){throw 'C2B import DLL is not KERNEL32.dll.'}
 $hintRva=[UInt64]$idata.rva+0x60
 $ilt=Rva-Offset $oft 16 $sections.ToArray() $Bytes.Length
 $iat=Rva-Offset $firstThunk 16 $sections.ToArray() $Bytes.Length
 if((Read-U64 $Bytes $ilt) -ne $hintRva -or (Read-U64 $Bytes ($ilt+8)) -ne 0 -or (Read-U64 $Bytes $iat) -ne $hintRva -or (Read-U64 $Bytes ($iat+8)) -ne 0){throw 'C2B ILT and IAT must each contain one named thunk and one null thunk.'}
 $hn=Rva-Offset $hintRva 17 $sections.ToArray() $Bytes.Length
 if((Read-U16 $Bytes $hn) -ne 0 -or (Read-AsciiRva $Bytes ($hintRva+2) $sections.ToArray()) -cne 'RaiseException'){throw 'C2B import-by-name is not hint 0 / RaiseException.'}
 $allowed=[bool[]]::new([int]$idata.raw_size)
 foreach($r in @(@(0,40),@(0x40,13),@(0x60,17),@(0x80,16),@(0xA0,16))){for($j=[int]$r[0];$j -lt [int]$r[0]+[int]$r[1];$j++){if($j -ge $allowed.Length){throw 'C2B .idata extent is too small.'};$allowed[$j]=$true}}
 for($j=0;$j -lt $allowed.Length;$j++){if(-not $allowed[$j] -and $Bytes[[int]$idata.raw_pointer+$j] -ne 0){throw 'C2B .idata contains unapproved nonzero data.'}}
 $owner=@($Ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 if($owner.Count -ne 1){throw 'C2B ownership ledger must contain exactly one RaiseException owner.'}
 $begin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset;$end=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
 $excRva=Read-U32 $Bytes ($opt+136);$excSize=Read-U32 $Bytes ($opt+140)
 if($excRva -ne [UInt32]$pdata.rva -or $excSize -ne $pdata.virtual_size -or ($excSize%12) -ne 0){throw 'C2B exception directory/.pdata extent invalid.'}
 $po=Rva-Offset $excRva $excSize $sections.ToArray() $Bytes.Length
 $ownerRecords=0;$ownerUnwind=[UInt32]0
 $personality=[UInt32](@($Native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})[0].rva)
 for($i=0;$i -lt ($excSize/12);$i++){$r=$po+$i*12;$b=Read-U32 $Bytes $r;$e=Read-U32 $Bytes ($r+4);$u=Read-U32 $Bytes ($r+8);if($b -eq [UInt32]$begin -and $e -eq [UInt32]$end){$ownerRecords++;$ownerUnwind=$u};if($personality -ge $b -and $personality -lt $e){throw 'C2B personality leaf must not acquire an invented RUNTIME_FUNCTION.'}}
 if($ownerRecords -ne 1){throw 'C2B owner must have exactly one runtime-function record.'}
 $uo=Rva-Offset $ownerUnwind 4 $sections.ToArray() $Bytes.Length
 $codes=[int]$Bytes[$uo+2];$handlerOffset=4+2*($codes+($codes%2));$flags=[int]($Bytes[$uo] -shr 3)
 if(($flags -band 1) -eq 0 -or (Read-U32 $Bytes ($uo+$handlerOffset)) -ne $personality){throw 'C2B owner UNWIND_INFO must have EHANDLER pointing at the C1 personality leaf.'}
 $hd=$uo+$handlerOffset+4
 if((Read-U32 $Bytes ($hd+8)) -ne 32 -or (Read-U32 $Bytes ($hd+12)) -ne 0){throw 'C2B owner HandlerData must be exact zero-scope 32-byte SHAR_EH_DATA_V1.'}
 $calls=[Collections.Generic.List[int]]::new()
 for($off=[int]$owner[0].code_start_offset;$off -lt ([int]$owner[0].code_end_offset-6);$off++){
  $f=[int]$text.raw_pointer+$off
  if($Bytes[$f] -eq 0xFF -and $Bytes[$f+1] -eq 0x15){$disp=[int][BitConverter]::ToInt32($Bytes,$f+2);if(([long]$text.rva+$off+6+$disp) -eq [long]$iatRva){$calls.Add($off)}}
 }
 if($calls.Count -ne 1){throw 'C2B owner must contain exactly one indirect call through its RaiseException IAT slot.'}
 $call=[int]$calls[0];$start=$call-30;$base=[int]$text.raw_pointer+$start
 if($start -lt [int]$owner[0].code_start_offset){throw 'C2B call ABI prefix exceeds owner frame.'}
 $prefix=[byte[]]@(0xB9,1,0,0x53,0xE0,0xBA,1,0,0,0,0x41,0xB8,3,0,0,0,0x48,0x8D,0x85)
 for($j=0;$j -lt $prefix.Length;$j++){if($Bytes[$base+$j] -ne $prefix[$j]){throw 'C2B call-site argument-register/exception-code sequence is malformed.'}}
 $dispFrame=[int][BitConverter]::ToInt32($Bytes,$base+19)
 if($dispFrame -ge 0 -or -$dispFrame -gt [int]$owner[0].sub_allocation_bytes){throw 'C2B three-element exception argument array is not stored in the owner stack frame.'}
 $tail=[byte[]]@(0x49,0x89,0xC1,0x48,0x83,0xEC,0x20,0xFF,0x15)
 for($j=0;$j -lt $tail.Length;$j++){if($Bytes[$base+23+$j] -ne $tail[$j]){throw 'C2B call site must pass args in R9 and reserve Win64 32-byte shadow space.'}}
 $callDisp=[int][BitConverter]::ToInt32($Bytes,$base+32)
 if(([long]$text.rva+$call+6+$callDisp) -ne [long]$iatRva){throw 'C2B FF 15 displacement does not target the final IAT slot.'}
 $post=[byte[]]@(0x48,0x83,0xC4,0x20,0x31,0xC0)
 for($j=0;$j -lt $post.Length;$j++){if($Bytes[$base+36+$j] -ne $post[$j]){throw 'C2B call site does not restore shadow space and define the debugger-handled return path.'}}
 return [pscustomobject]@{sections=$sections.ToArray();text=$text;idata=$idata;import_rva=$importRva;import_size=$importSize;iat_rva=$iatRva;iat_size=$iatSize;iat_offset=$iat;dll_name='KERNEL32.dll';api='RaiseException';owner_begin=[UInt32]$begin;owner_end=[UInt32]$end;call_offset=$call;call_rva=[UInt32]([UInt64]$text.rva+$call);frame_displacement=$dispFrame;personality_rva=$personality;handler_rva=[UInt32]$personality;handler_data_size=[UInt32](Read-U32 $Bytes ($hd+8));handler_scope_count=[UInt32](Read-U32 $Bytes ($hd+12))}
}
$childSource=@'
param([string]$DllPath,[UInt64]$IatRva,[UInt64]$Cookie)
$ErrorActionPreference='Stop'
$hostSource=@"
using System;
using System.Runtime.InteropServices;
[UnmanagedFunctionPointer(CallingConvention.Winapi)]
public delegate int C2BOwner(IntPtr envelope, UInt64 envelopeLength, IntPtr spare, UInt64 spareLength);
public static class C2BChild {
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern IntPtr LoadLibraryW(string path);
 [DllImport("kernel32.dll",CharSet=CharSet.Ansi,SetLastError=true)] public static extern IntPtr GetProcAddress(IntPtr module,string name);
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] public static extern IntPtr GetModuleHandleW(string name);
 public static int Invoke(string path,UInt64 iatRva,UInt64 cookie) {
  IntPtr envelope=Marshal.AllocHGlobal(40); byte[] clear=new byte[40]; Marshal.Copy(clear,0,envelope,40);
  Marshal.WriteInt32(envelope,0,unchecked((int)0x32424853)); Marshal.WriteInt32(envelope,4,1); Marshal.WriteInt64(envelope,8,unchecked((long)cookie));
  IntPtr module=LoadLibraryW(path); if(module==IntPtr.Zero)return 80;
  Marshal.WriteInt64(envelope,16,module.ToInt64());
  if(iatRva>Int32.MaxValue)return 81;
  IntPtr resolved=Marshal.ReadIntPtr(module,unchecked((int)iatRva)); IntPtr kernel=GetModuleHandleW("kernel32.dll");
  IntPtr expected=kernel==IntPtr.Zero?IntPtr.Zero:GetProcAddress(kernel,"RaiseException");
  Marshal.WriteInt64(envelope,24,resolved.ToInt64()); Marshal.WriteInt64(envelope,32,expected.ToInt64());
  if(resolved==IntPtr.Zero||expected==IntPtr.Zero||resolved!=expected)return 82;
  IntPtr entry=GetProcAddress(module,"PersonalityHandlerOwner"); if(entry==IntPtr.Zero)return 83;
  C2BOwner owner=(C2BOwner)Marshal.GetDelegateForFunctionPointer(entry,typeof(C2BOwner));
  try { int result=owner(envelope,40,IntPtr.Zero,0); GC.KeepAlive(owner); return 84; }
  catch(SEHException){GC.KeepAlive(owner);return 85;}
  catch(Exception){GC.KeepAlive(owner);return 86;}
 }
}
"@
if(-not('C2BChild' -as [type])){Add-Type -TypeDefinition $hostSource -Language CSharp}
[Environment]::Exit([C2BChild]::Invoke($DllPath,$IatRva,$Cookie))
'@
$debugSource=@'
using System;
using System.Runtime.InteropServices;
using System.Text;
[StructLayout(LayoutKind.Sequential)]
public struct C2B_EXCEPTION_RECORD {
 public UInt32 Code; public UInt32 Flags; public IntPtr Nested; public IntPtr Address; public UInt32 ParameterCount; public UInt32 Alignment;
 [MarshalAs(UnmanagedType.ByValArray,SizeConst=15)] public UInt64[] Parameters;
}
[StructLayout(LayoutKind.Sequential)]
public struct C2B_EXCEPTION_INFO { public C2B_EXCEPTION_RECORD Record; public UInt32 FirstChance; }
[StructLayout(LayoutKind.Explicit,Size=176)]
public struct C2B_DEBUG_EVENT { [FieldOffset(0)] public UInt32 Code; [FieldOffset(4)] public UInt32 ProcessId; [FieldOffset(8)] public UInt32 ThreadId; [FieldOffset(16)] public C2B_EXCEPTION_INFO Exception; [FieldOffset(16)] public UInt32 ExitCode; }
[StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
public struct C2B_STARTUPINFO {
 public UInt32 cb; public string reserved; public string desktop; public string title;
 public UInt32 x;public UInt32 y;public UInt32 xSize;public UInt32 ySize;public UInt32 xChars;public UInt32 yChars;public UInt32 fill;public UInt32 flags;
 public UInt16 show;public UInt16 reserved2;public IntPtr reservedPtr;public IntPtr stdin;public IntPtr stdout;public IntPtr stderr;
}
[StructLayout(LayoutKind.Sequential)]
public struct C2B_PROCESS_INFO { public IntPtr process;public IntPtr thread;public UInt32 processId;public UInt32 threadId; }
public static class C2BDebug {
 [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
 public static extern bool CreateProcessW(string app,StringBuilder cmd,IntPtr pa,IntPtr ta,bool inherit,UInt32 flags,IntPtr env,string cwd,ref C2B_STARTUPINFO si,out C2B_PROCESS_INFO pi);
 [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] public static extern bool WaitForDebugEvent(out C2B_DEBUG_EVENT ev,UInt32 ms);
 [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] public static extern bool ContinueDebugEvent(UInt32 pid,UInt32 tid,UInt32 status);
 [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] public static extern bool ReadProcessMemory(IntPtr process,IntPtr address,[Out] byte[] buffer,UIntPtr size,out UIntPtr read);
 [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] public static extern bool TerminateProcess(IntPtr process,UInt32 code);
 [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] public static extern bool CloseHandle(IntPtr handle);
 public static byte[] ReadRemote(IntPtr process,UInt64 address,int size) {
  byte[] data=new byte[size];UIntPtr read;
  if(!ReadProcessMemory(process,new IntPtr(unchecked((long)address)),data,new UIntPtr((UInt32)size),out read)||read.ToUInt64()!=(UInt64)size)throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"ReadProcessMemory failed.");
  return data;
 }
}
'@
try {
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 if(-not(Test-Path -LiteralPath $compiler -PathType Leaf) -or -not(Test-Path -LiteralPath $verifier -PathType Leaf)){throw 'C2B compiler or PE verifier is missing.'}
 foreach($p in @($dllPath,$ledgerPath,$unwindPath,$nativePath,$linkPath,$reportPath,$transcriptPath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
 $source=@'
export fn PersonalityHandlerOwner(string envelope, string spare) {
    return sh_seh_raise_exception(envelope, 1128411697);
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 $handler=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
 $scope=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
 [IO.File]::WriteAllText($handlerMapPath,($handler|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText($scopeMapPath,($scope|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
 if(-not $?){throw 'Sharnou compiler failed to generate C2B test DLL.'}
 foreach($p in @($dllPath,$ledgerPath,$unwindPath,$nativePath,$linkPath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required C2B output missing: $p"}}
 $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
 $native=Get-Content -LiteralPath $nativePath -Raw|ConvertFrom-Json
 $layout=Get-C2BPeLayout ([IO.File]::ReadAllBytes($dllPath)) $ledger $native
 $dllHash=(Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
 Record-Result 'Raw PE import table is exactly KERNEL32.dll!RaiseException with canonical ILT/IAT and null terminators' ($layout.import_size -eq 0x28 -and $layout.iat_size -eq 0x10)
 Record-Result '.idata is loader-writable and non-executable only in the explicit C2B profile' (($layout.idata.flags -band 0xC0000000) -eq 0xC0000000 -and ($layout.idata.flags -band 0x20000000) -eq 0)
 Record-Result 'EHANDLER owner metadata points at the exact C1 personality leaf and carries zero-scope HandlerData' ($layout.handler_rva -eq $layout.personality_rva -and $layout.handler_data_size -eq 32 -and $layout.handler_scope_count -eq 0)
 Record-Result 'RaiseException indirect call is emitted inside the function owner range and targets the final IAT slot' ($layout.call_rva -ge $layout.owner_begin -and $layout.call_rva -lt $layout.owner_end)
 Record-Result 'Sharnou-generated Win64 call loads code/flags/count in RCX/RDX/R8 and array pointer in R9' ($layout.frame_displacement -lt 0)
 Record-Result 'Generated call reserves and restores all 32 bytes of Win64 shadow space' ($layout.call_offset -gt 0)
 Record-Result 'Final native DLL hash is available for exact evidence binding' ($dllHash -match '^[a-f0-9]{64}') $dllHash

 # Mutation rejection is driven by the production PE verifier's closed C2B import profile.
 $raw=[IO.File]::ReadAllBytes($dllPath);$idataRaw=[int]$layout.idata.raw_pointer;$opt=[int](Read-U32 $raw 0x3C)+24
 function Reject-Mutation([string]$Name,[int]$Offset,[byte[]]$Replacement){
  $copy=[byte[]]::new($raw.Length);[Buffer]::BlockCopy($raw,0,$copy,0,$raw.Length);[Buffer]::BlockCopy($Replacement,0,$copy,$Offset,$Replacement.Length)
  $temp=Join-Path $build ('mutation-'+[Guid]::NewGuid().ToString('N')+'.dll');[IO.File]::WriteAllBytes($temp,$copy);$rejected=$false
  try{& $verifier -Path $temp -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport 2>&1|Out-Null}catch{$rejected=$true}
  Record-Result $Name $rejected
  Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
 }
 Reject-Mutation 'Reject altered KERNEL32.dll import identity' ($idataRaw+0x40) ([byte[]]@(0x58))
 Reject-Mutation 'Reject altered RaiseException API name' ($idataRaw+0x62) ([byte[]]@(0x58))
 Reject-Mutation 'Reject an additional non-null import descriptor' ($idataRaw+20) ([byte[]]@(1,0,0,0))
 Reject-Mutation 'Reject hidden nonzero .idata data outside the exact import payload' ($idataRaw+0x1F0) ([byte[]]@(1))
 Reject-Mutation 'Reject malformed Import Directory extent' ($opt+124) ([BitConverter]::GetBytes([UInt32]20))
 Reject-Mutation 'Reject malformed IAT directory RVA' ($opt+208) ([BitConverter]::GetBytes([UInt32]([UInt64]$layout.idata.rva+0x70)))
 Reject-Mutation 'Reject removal of the C2B loader-write permission' ([int]$layout.idata.header+36) ([BitConverter]::GetBytes([UInt32]0x40000040))
 $copy=[byte[]]::new($raw.Length);[Buffer]::BlockCopy($raw,0,$copy,0,$raw.Length)
 [Buffer]::BlockCopy([BitConverter]::GetBytes([Int32]0),0,$copy,([int]$layout.text.raw_pointer+[int]$layout.call_offset+2),4)
 $badTarget=Join-Path $build 'wrong-call-target.dll';[IO.File]::WriteAllBytes($badTarget,$copy);$rejected=$false
 try{$null=Get-C2BPeLayout ([IO.File]::ReadAllBytes($badTarget)) $ledger $native}catch{$rejected=$true}
 Record-Result 'Independent raw-PE decoder rejects an altered FF 15 displacement that no longer references the only RaiseException IAT thunk' $rejected
 Remove-Item -LiteralPath $badTarget -Force -ErrorAction SilentlyContinue

 # A default C1 DynamicLibrary must continue to have an empty import/IAT directory.
 $compatSource=Join-Path $build 'NoImportCompatibility.sharnou';$compatDll=Join-Path $build 'NoImportCompatibility.dll'
 [IO.File]::WriteAllText($compatSource,"export fn NoImportCompatibility(string left, string right) { return 1; }"+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
 & $compiler -Source $compatSource -Output $compatDll -OutputKind DynamicLibrary -EnableNativeSehPersonality
 if(-not $?){throw 'Default no-import C1 compatibility DLL did not compile.'}
 & $verifier -Path $compatDll -ImageKind DynamicLibrary
 if(-not $?){throw 'Default no-import C1 compatibility DLL failed strict PE verification.'}
 $compat=[IO.File]::ReadAllBytes($compatDll);$co=[int](Read-U32 $compat 0x3C)+24
 Record-Result 'Default C1 DynamicLibrary remains import-free with zero Import Directory and IAT' ((Read-U32 $compat ($co+120)) -eq 0 -and (Read-U32 $compat ($co+124)) -eq 0 -and (Read-U32 $compat ($co+208)) -eq 0 -and (Read-U32 $compat ($co+212)) -eq 0)

 # Child performs LoadLibrary/GetProcAddress and verifies the loader-bound IAT address.
 # Only Sharnou-emitted code calls RaiseException; the host contains no such import or call.
 [IO.File]::WriteAllText($childPath,$childSource,[Text.UTF8Encoding]::new($false))
 if(-not('C2BDebug' -as [type])){Add-Type -TypeDefinition $debugSource -Language CSharp}
 $powershell=[IO.Path]::Combine($PSHOME,'pwsh.exe');if(-not(Test-Path $powershell)){throw "C2B child PowerShell host missing: $powershell"}
 $cookie=[UInt64]1128411697
 $childArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',$childPath,$dllPath,[string]$layout.iat_rva,[string]$cookie)
 $quoted=@($childArgs|ForEach-Object {'"'+($_ -replace '"','\"')+'"'})
 $cmd='"'+$powershell+'" '+($quoted -join ' ')
 $si=[C2B_STARTUPINFO]::new();$si.cb=[UInt32][Runtime.InteropServices.Marshal]::SizeOf([type][C2B_STARTUPINFO])
 $pi=[C2B_PROCESS_INFO]::new()
 if(-not [C2BDebug]::CreateProcessW($powershell,[Text.StringBuilder]::new($cmd),[IntPtr]::Zero,[IntPtr]::Zero,$false,[UInt32]0x08000002,[IntPtr]::Zero,$build,[ref]$si,[ref]$pi)){throw "CreateProcessW debugger launch failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
 $exitSeen=$false;$firstSeen=$false;$initialBreakpoint=$false;$eventsSeen=0;$timer=[Diagnostics.Stopwatch]::StartNew()
 try{
  while(-not $exitSeen -and $eventsSeen -lt 512 -and $timer.Elapsed.TotalSeconds -lt 35){
   $ev=[C2B_DEBUG_EVENT]::new()
   if(-not [C2BDebug]::WaitForDebugEvent([ref]$ev,500)){
    $err=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if($err -eq 121 -or $err -eq 258){continue}
    throw "WaitForDebugEvent failed: Win32=$err"
   }
   $eventsSeen++;$status=[UInt32]0x80010001
   $item=[ordered]@{event_code=[UInt32]$ev.Code;process_id=[UInt32]$ev.ProcessId;thread_id=[UInt32]$ev.ThreadId;continue_status='DBG_EXCEPTION_NOT_HANDLED'}
   if($ev.Code -eq 1){
    $record=$ev.Exception.Record;$code=[UInt32]$record.Code
    if($code -eq [UInt32]0x80000003 -and -not $initialBreakpoint -and -not $firstSeen){
     $initialBreakpoint=$true;$status=[UInt32]0x00010002;$item.continue_status='DBG_CONTINUE';$item.note='initial process breakpoint'
    }elseif($code -eq [UInt32]0xE0530001){
     $item.exception_code='0xE0530001';$item.exception_flags=[UInt32]$record.Flags;$item.first_chance=[UInt32]$ev.Exception.FirstChance
     $item.parameter_count=[UInt32]$record.ParameterCount;$item.exception_address=('0x{0:X}' -f [UInt64]$record.Address.ToInt64())
     if($ev.Exception.FirstChance -eq 1){
      $script:firstChance++;if($script:firstChance -ne 1){throw 'More than one C2B first-chance software exception was observed.'}
      if($record.Flags -ne 1 -or $record.ParameterCount -ne 3 -or $null -eq $record.Parameters -or $record.Parameters.Length -lt 3){throw 'C2B ExceptionRecord flags or ULONG_PTR count is invalid.'}
      if($record.Parameters[0] -ne [UInt64]0x534841524E4F5531 -or $record.Parameters[1] -eq 0 -or $record.Parameters[2] -ne $cookie){throw 'C2B exception parameters are not tag, non-null envelope pointer, and generation cookie.'}
      $remote=[C2BDebug]::ReadRemote($pi.process,$record.Parameters[1],40)
      $magic=[UInt32][BitConverter]::ToUInt32($remote,0);$version=[UInt32][BitConverter]::ToUInt32($remote,4)
      $remoteCookie=[UInt64][BitConverter]::ToUInt64($remote,8);$moduleBase=[UInt64][BitConverter]::ToUInt64($remote,16)
      $loadedIat=[UInt64][BitConverter]::ToUInt64($remote,24);$expected=[UInt64][BitConverter]::ToUInt64($remote,32)
      if($magic -ne 0x32424853 -or $version -ne 1 -or $remoteCookie -ne $cookie -or $moduleBase -eq 0 -or $loadedIat -eq 0 -or $expected -eq 0 -or $loadedIat -ne $expected){throw 'C2B remote envelope or loader-resolved RaiseException IAT proof is invalid.'}
      $address=[UInt64]$record.Address.ToInt64()
      $firstSeen=$true;$item.parameter0=('0x{0:X16}' -f $record.Parameters[0]);$item.envelope_pointer=('0x{0:X16}' -f $record.Parameters[1]);$item.generation_cookie=('0x{0:X16}' -f $record.Parameters[2])
      $item.loaded_iat_target=('0x{0:X}' -f $loadedIat);$item.expected_api_target=('0x{0:X}' -f $expected);$item.module_base=('0x{0:X}' -f $moduleBase)
      $item.continue_status='DBG_EXCEPTION_NOT_HANDLED';$status=[UInt32]0x80010001
     }else{$script:lastChance++;$item.continue_status='DBG_EXCEPTION_NOT_HANDLED';$status=[UInt32]0x80010001}
    }else{$item.exception_code=('0x{0:X8}' -f $code);$item.continue_status='DBG_EXCEPTION_NOT_HANDLED';$status=[UInt32]0x80010001}
   }elseif($ev.Code -eq 5){
    $exitSeen=$true;$script:childExit=[UInt32]$ev.ExitCode;$item.exit_code=('0x{0:X8}' -f $script:childExit)
   }
   $script:events.Add([pscustomobject]$item)
   if(-not [C2BDebug]::ContinueDebugEvent($ev.ProcessId,$ev.ThreadId,$status)){throw "ContinueDebugEvent failed: Win32=$([Runtime.InteropServices.Marshal]::GetLastWin32Error())"}
  }
  if(-not $exitSeen){[void][C2BDebug]::TerminateProcess($pi.process,[UInt32]0xC2B0);throw 'C2B debugger exceeded its 35-second/512-event bound.'}
 }finally{
  if($pi.thread -ne [IntPtr]::Zero){[void][C2BDebug]::CloseHandle($pi.thread)}
  if($pi.process -ne [IntPtr]::Zero){[void][C2BDebug]::CloseHandle($pi.process)}
 }
 Record-Result 'Windows debugger observed exactly one first-chance 0xE0530001 from the generated owner function' ($firstSeen -and $script:firstChance -eq 1)
 Record-Result 'Parent debugger forwarded the real noncontinuable RaiseException event to Windows with DBG_EXCEPTION_NOT_HANDLED' ($firstSeen)
 Record-Result 'Debugger-validated exception arguments include Sharnou tag, live envelope pointer, and generation cookie' ($firstSeen)
 Record-Result 'Child loader-resolved IAT entry equals GetProcAddress(kernel32, RaiseException)' (@($script:events|Where-Object {$_.loaded_iat_target}).Count -eq 1)
 Record-Result 'C2B completed a bounded debugger session and observed child process exit' ($exitSeen -and $eventsSeen -lt 512)
 $transcript=[pscustomobject]@{schema_version=1;milestone='NC.3B.4C.2B';source_commit=$head;first_chance_count=$script:firstChance;last_chance_count=$script:lastChance;initial_breakpoint_seen=$initialBreakpoint;child_exit_code=('0x{0:X8}' -f $script:childExit);dispatcher_personality_entry_observed=$false;handler_entry_instrumented=$false;native_dispatch_enabled=$false;events=$script:events.ToArray()}
 [IO.File]::WriteAllText($transcriptPath,($transcript|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 $evidence=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B';source_commit=$head;workflow_commit=$head;platform='Windows';architecture='AMD64'
  final_dll_sha256=$dllHash;import_dll='KERNEL32.dll';import_symbol='RaiseException';import_rva=('0x{0:X8}' -f $layout.import_rva);import_size_bytes=$layout.import_size;iat_rva=('0x{0:X8}' -f $layout.iat_rva);iat_size_bytes=$layout.iat_size
  owner_begin_rva=('0x{0:X8}' -f $layout.owner_begin);owner_end_rva=('0x{0:X8}' -f $layout.owner_end);call_rva=('0x{0:X8}' -f $layout.call_rva);exception_code='0xE0530001';exception_flags=1;argument_count=3;shadow_space_bytes=32
  first_chance_count=$script:firstChance;last_chance_count=$script:lastChance;first_chance_forwarded_as='DBG_EXCEPTION_NOT_HANDLED';child_exit_code=('0x{0:X8}' -f $script:childExit)
  personality_entry_observed=$false;dispatcher_invocation_enabled=$false;native_dispatch_enabled=$false;filters_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed);assertions=$script:assertions.ToArray();transcript_sha256=(Get-FileHash -LiteralPath $transcriptPath -Algorithm SHA256).Hash.ToLowerInvariant()
  result=$(if($script:failed -eq 0){'PASS_WINDOWS_NATIVE_RAISEEXCEPTION_AND_FIRST_CHANCE_DEBUG_EVENT'}else{'FAIL'})
 }
 [IO.File]::WriteAllText($reportPath,($evidence|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 Write-Host ("C2B result: {0} ({1}/{2})" -f $evidence.result,$script:passed,($script:passed+$script:failed))
 if($script:failed -ne 0){throw 'C2B failed one or more exact-head Windows assertions.'}
} catch {
 $failure=[pscustomobject]@{schema_version=1;milestone='NC.3B.4C.2B';source_commit=$head;result='FAIL';passed=$script:passed;failed=($script:failed+1);error=$_.Exception.Message;assertions=$script:assertions.ToArray()}
 [IO.File]::WriteAllText($reportPath,($failure|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 throw
}
