[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $root 'Build\NC3B\SEH4C3'
$mut=Join-Path $build 'mutations'
$head=(git -C $root rev-parse HEAD).Trim()
$parent='2035d416bc5997175ad9a6f126fd1832d0db5dd9'
$c2b2Parent='e124473d9d7402dd977ce30bf5192c56f3125cbd'
$expectedSdkVersion='10.0.26100.0'
$sdkVersion=$null
$raiseSlot=0xA0;$unwindSlot=0xA8
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid source SHA.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C3.0 exact-head binding failed.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C3.0 requires native Windows AMD64.'}
New-Item -ItemType Directory -Path $build -Force|Out-Null
New-Item -ItemType Directory -Path $mut -Force|Out-Null
$script:passed=0;$script:failed=0;$script:mutationRejections=0;$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Ok,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Ok){'PASS'}else{'FAIL'};detail=$Detail})
 if($Ok){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Read-U16([byte[]]$b,[int]$o){if($o -lt 0 -or $o+2 -gt $b.Length){throw 'U16 out of bounds'};return [UInt16][BitConverter]::ToUInt16($b,$o)}
function Read-U32([byte[]]$b,[int]$o){if($o -lt 0 -or $o+4 -gt $b.Length){throw 'U32 out of bounds'};return [UInt32][BitConverter]::ToUInt32($b,$o)}
function Read-U64([byte[]]$b,[int]$o){if($o -lt 0 -or $o+8 -gt $b.Length){throw 'U64 out of bounds'};return [UInt64][BitConverter]::ToUInt64($b,$o)}
function Hash-Bytes([byte[]]$b){$h=[Security.Cryptography.SHA256]::Create();try{return ([BitConverter]::ToString($h.ComputeHash($b))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
function Rva-Offset([UInt32]$r,[UInt32]$n,[object[]]$s,[int]$fileSize){
 foreach($x in $s){if([UInt64]$r -ge [UInt64]$x.rva -and ([UInt64]$r+[UInt64]$n) -le ([UInt64]$x.rva+[UInt64]$x.raw_size)){
  $o=[UInt64]$x.raw_pointer+([UInt64]$r-[UInt64]$x.rva);if($o+[UInt64]$n -gt [UInt64]$fileSize){throw 'RVA escaped raw file'};return [int]$o
 }}
 throw ('Unbacked RVA 0x{0:X8}' -f $r)
}
function Reject([string]$Name,[scriptblock]$Action,[string]$Text){
 $bad=$false;$why='';try{& $Action|Out-Null}catch{$bad=$true;$why=$_.Exception.Message}
 $ok=$bad -and $why.Contains('PE verification failed:')
 if($ok){$script:mutationRejections++}
 Record-Result $Name $ok $why
}
function Save-Json([string]$p,[object]$o){[IO.File]::WriteAllText($p,($o|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))}
function Parse-SdkDeclaration([string]$HeaderText,[string]$Symbol,[int]$ExpectedParameterCount){
 if([string]::IsNullOrWhiteSpace($HeaderText) -or [string]::IsNullOrWhiteSpace($Symbol)){throw 'SDK declaration parser received an empty input.'}
 if($ExpectedParameterCount -lt 1 -or $ExpectedParameterCount -gt 16){throw 'SDK declaration expected parameter count is outside the bounded range.'}
 $escaped=[regex]::Escape($Symbol)
 $pattern='(?is)\bNTSYSAPI\s+VOID\s+NTAPI\s+'+$escaped+'\s*\((?<parameters>.*?)\)\s*;'
 $declarationMatches=[regex]::Matches($HeaderText,$pattern)
 if($declarationMatches.Count -lt 1 -or $declarationMatches.Count -gt 16){throw "Expected 1..16 SDK NTSYSAPI VOID NTAPI $Symbol declarations; found $($declarationMatches.Count)."}
 $signatures=[Collections.Generic.List[string]]::new()
 $typedHistoryCount=0;$opaqueHistoryCount=0
 $expectedRtlUnwindExPrefix=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue','PCONTEXT ContextRecord')
 $expectedRtlUnwind=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue')
 foreach($match in $declarationMatches){
  $raw=$match.Groups['parameters'].Value
  $raw=[regex]::Replace($raw,'(?s)/\*.*?\*/|//[^\r\n]*',' ')
  $raw=[regex]::Replace($raw,'(?i)\b_(?:In|Out|Inout|In_opt|Out_opt|Inout_opt|Ret_maybenull|Must_inspect_result|When_)[A-Za-z0-9_]*\b',' ')
  $raw=[regex]::Replace($raw,'\s+',' ').Trim()
  $parts=@($raw.Split(',')|ForEach-Object {$_.Trim()}|Where-Object {$_})
  if($parts.Count -ne $ExpectedParameterCount){throw "SDK $Symbol declaration has $($parts.Count) parameters; expected $ExpectedParameterCount."}
  foreach($part in $parts){
   if($part -notmatch '^(?:PVOID|PEXCEPTION_RECORD|PCONTEXT|PUNWIND_HISTORY_TABLE)\s+[A-Za-z_][A-Za-z0-9_]*$'){
    throw "SDK declaration for $Symbol contains an unrecognized parameter declaration: $part"
   }
  }
  if($Symbol -ceq 'RtlUnwindEx'){
   for($i=0;$i -lt 5;$i++){if($parts[$i] -cne $expectedRtlUnwindExPrefix[$i]){throw "SDK RtlUnwindEx fixed parameter $i differs from the Windows x64 declaration contract."}}
   if($parts[5] -ceq 'PUNWIND_HISTORY_TABLE HistoryTable'){$typedHistoryCount++}
   elseif($parts[5] -ceq 'PVOID HistoryTable'){$opaqueHistoryCount++}
   else{throw "SDK RtlUnwindEx HistoryTable parameter has an unsupported declaration: $($parts[5])"}
  }elseif($Symbol -ceq 'RtlUnwind'){
   if(($parts -join ', ') -cne ($expectedRtlUnwind -join ', ')){throw 'SDK RtlUnwind four-parameter fallback signature differs from the expected ABI.'}
  }else{throw "SDK parser has no approved signature profile for $Symbol."}
  $signatures.Add(($parts -join ', '))
 }
 $distinct=@($signatures|Select-Object -Unique)
 if($Symbol -ceq 'RtlUnwindEx'){
  if($typedHistoryCount -lt 1 -or ($typedHistoryCount+$opaqueHistoryCount) -ne $declarationMatches.Count -or $distinct.Count -gt 2){
   Write-Host ('C3.0 SDK RtlUnwindEx declaration diagnostic: occurrences={0}; typed={1}; opaque={2}; variants={3}; signatures={4}' -f
    $declarationMatches.Count,$typedHistoryCount,$opaqueHistoryCount,$distinct.Count,($distinct -join ' || '))
   throw 'SDK RtlUnwindEx declarations do not contain a typed HistoryTable prototype plus only the approved pointer-alias variant.'
  }
  $canonical=($expectedRtlUnwindExPrefix + @('PUNWIND_HISTORY_TABLE HistoryTable')) -join ', '
 }else{
  if($distinct.Count -ne 1){throw "SDK $Symbol declarations are inconsistent after SAL/comment normalization: $($distinct -join ' || ')"}
  $canonical=$distinct[0]
 }
 return [pscustomobject]@{args=$canonical;text=($Symbol+'('+ $canonical +')');declaration_count=$declarationMatches.Count;distinct_signature_count=$distinct.Count;typed_history_count=$typedHistoryCount;opaque_history_count=$opaqueHistoryCount;abi_consistent=$true}
}
function Invoke-Compiler([string]$src,[string]$out,[switch]$personality,[switch]$raise,[switch]$c3,[string]$hm='',[string]$sm=''){
 $p=@{Source=$src;Output=$out;OutputKind='DynamicLibrary'}
 if($personality){$p.EnableNativeSehPersonality=$true};if($raise){$p.EnableNativeSehRaiseExceptionTest=$true};if($c3){$p.EnableNativeSehCatchTransferImportTest=$true}
 if($hm){$p.UnwindHandlerMapPath=$hm};if($sm){$p.UnwindScopeMapPath=$sm}
 & $compiler @p;if(-not $?){throw "Compiler failed: $src"}
}
function Test-NativeLibraryApi {
 if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.0 uses the .NET NativeLibrary API exposed by PowerShell 7 or later.'}
 $required=[Runtime.InteropServices.NativeLibrary]
 if($null -eq $required){throw 'System.Runtime.InteropServices.NativeLibrary is unavailable.'}
 return $true
}
function Read-PEProfileDefault {
 param([string]$Path)
 $b=[IO.File]::ReadAllBytes($Path)
 if($b.Length -lt 512 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A){throw 'Default profile is not an MZ image.'}
 $p=[int](Read-U32 $b 0x3C);if($p -lt 0x40 -or ($p+24) -gt $b.Length -or $b[$p] -ne 0x50 -or $b[$p+1] -ne 0x45){throw 'Default profile PE header is invalid.'}
 if((Read-U16 $b ($p+4)) -ne 0x8664){throw 'Default profile is not AMD64.'}
 $o=$p+24;if((Read-U16 $b $o) -ne 0x20B){throw 'Default profile is not PE32+.'}
 $count=[int](Read-U16 $b ($p+6));$table=$o+[int](Read-U16 $b ($p+20));$sections=@()
 for($i=0;$i -lt $count;$i++){
  $h=$table+$i*40
  $sections+=,[pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0));raw_pointer=(Read-U32 $b ($h+20));raw_size=(Read-U32 $b ($h+16));characteristics=(Read-U32 $b ($h+36))}
 }
 $id=@($sections|Where-Object {$_.name -ceq '.idata'})
 if($id.Count -ne 1){throw 'Default profile must contain exactly one .idata section.'}
 $id=$id[0]
 if([UInt64]$id.raw_pointer+[UInt64]$id.raw_size -gt [UInt64]$b.Length){throw 'Default .idata exceeds file bounds.'}
 $zero=$true
 for($i=0;$i -lt [int]$id.raw_size;$i++){if($b[[int]$id.raw_pointer+$i] -ne 0){$zero=$false;break}}
 $dirs=((Read-U32 $b ($o+120)) -eq 0 -and (Read-U32 $b ($o+124)) -eq 0 -and (Read-U32 $b ($o+208)) -eq 0 -and (Read-U32 $b ($o+212)) -eq 0)
 return [pscustomobject]@{no_imports=($dirs -and $zero);import_directories_zero=$dirs;idata_all_zero=$zero;idata_read_only_non_executable=([UInt32]$id.characteristics -eq [UInt32]0x40000040);sha256=(Hash-Bytes $b)}
}
function Test-C2B1OneImportProfile {
 param([string]$Path)
 $b=[IO.File]::ReadAllBytes($Path);$p=[int](Read-U32 $b 0x3C);$o=$p+24
 if((Read-U16 $b ($p+4)) -ne 0x8664 -or (Read-U16 $b $o) -ne 0x20B){throw 'C2B.1 preservation fixture is not AMD64 PE32+.'}
 $count=[int](Read-U16 $b ($p+6));$table=$o+[int](Read-U16 $b ($p+20));$sections=@()
 for($i=0;$i -lt $count;$i++){
  $h=$table+$i*40
  $sections+=,[pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0));rva=(Read-U32 $b ($h+12));raw_pointer=(Read-U32 $b ($h+20));raw_size=(Read-U32 $b ($h+16));characteristics=(Read-U32 $b ($h+36))}
 }
 $id=@($sections|Where-Object {$_.name -ceq '.idata'});if($id.Count -ne 1){throw 'C2B.1 profile requires one .idata section.'};$id=$id[0];$off=[int]$id.raw_pointer
 if((Read-U32 $b ($o+120)) -ne $id.rva -or (Read-U32 $b ($o+124)) -ne 0x28 -or (Read-U32 $b ($o+208)) -ne ($id.rva+0x80) -or (Read-U32 $b ($o+212)) -ne 0x10){throw 'C2B.1 import/IAT directories changed.'}
 if((Read-U32 $b $off) -ne ($id.rva+0xA0) -or (Read-U32 $b ($off+12)) -ne ($id.rva+0x40) -or (Read-U32 $b ($off+16)) -ne ($id.rva+0x80)){throw 'C2B.1 descriptor tuple changed.'}
 for($i=20;$i -lt 40;$i++){if($b[$off+$i] -ne 0){throw 'C2B.1 null descriptor changed.'}}
 if((Read-U64 $b ($off+0xA0)) -ne ($id.rva+0x60) -or (Read-U64 $b ($off+0xA8)) -ne 0 -or (Read-U64 $b ($off+0x80)) -ne ($id.rva+0x60) -or (Read-U64 $b ($off+0x88)) -ne 0){throw 'C2B.1 ILT/IAT is not exactly one thunk.'}
 if([Text.Encoding]::ASCII.GetString($b,$off+0x40,12) -cne 'KERNEL32.dll' -or $b[$off+0x4C] -ne 0 -or [Text.Encoding]::ASCII.GetString($b,$off+0x62,14) -cne 'RaiseException' -or $b[$off+0x70] -ne 0){throw 'C2B.1 import identity changed.'}
 return [pscustomobject]@{sha256=(Hash-Bytes $b);imported_dll='KERNEL32.dll';imported_symbol='RaiseException';iat_rva=('0x{0:X8}' -f ($id.rva+0x80))}
}

try {
 $c2b2Path=Join-Path $root 'Build\NC3B\SEH4C2B2\c2b2-windows-raiseexception-evidence.json'
 $c2cPath=Join-Path $root 'Build\NC3B\SEH4C2C\c2c-windows-handler-entry-evidence.json'
 foreach($requiredEvidence in @($c2b2Path,$c2cPath)){if(-not(Test-Path -LiteralPath $requiredEvidence -PathType Leaf)){throw "C3.0 predecessor evidence is missing: $requiredEvidence"}}
 $c2b2=Get-Content $c2b2Path -Raw|ConvertFrom-Json
 $c2c=Get-Content $c2cPath -Raw|ConvertFrom-Json
 if($c2b2.source_commit -cne $head -or $c2b2.workflow_commit -cne $head -or $c2b2.result -cne 'PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED' -or $c2b2.failed -ne 0){throw 'C2B.2 is not a passing same-head predecessor.'}
 if($c2c.source_commit -cne $head -or $c2c.workflow_commit -cne $head -or $c2c.result -cne 'PASS_C2C_WINDOWS_HANDLER_ENTRY' -or $c2c.failed -ne 0 -or $c2c.implementation_parent_commit -cne $c2b2Parent){throw 'C2C is not a passing exact-parent predecessor on the current head.'}
 Record-Result 'C2B.2 and C2C predecessor evidence are independently bound to this exact C3 candidate head' ($c2b2.source_commit -ceq $head -and $c2c.source_commit -ceq $head -and $c2c.implementation_parent_commit -ceq $c2b2Parent)
 $os=Get-CimInstance Win32_OperatingSystem
 Record-Result 'Windows Server 2025 AMD64 host' ($os.Caption -match 'Windows Server 2025' -and $env:PROCESSOR_ARCHITECTURE -ceq 'AMD64') $os.Caption
 $sdkRoot=[string]$env:WindowsSdkDir
 if([string]::IsNullOrWhiteSpace($sdkRoot)){
  $pf=[Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
  if([string]::IsNullOrWhiteSpace($pf)){$pf=$env:ProgramFiles}
  if([string]::IsNullOrWhiteSpace($pf)){throw 'Cannot locate Program Files for the installed Windows SDK.'}
  $sdkRoot=Join-Path $pf 'Windows Kits\10'
 }
 $sdkRoot=[IO.Path]::GetFullPath($sdkRoot)
 $sdkVersion=[string]$env:WindowsSDKVersion
 if([string]::IsNullOrWhiteSpace($sdkVersion)){
  # GitHub-hosted Windows runners do not always export WindowsSDKVersion into
  # a plain pwsh job. In that case, accept only the explicitly pinned SDK
  # directory if it is physically installed beneath the resolved SDK root.
  $pinnedInclude=Join-Path $sdkRoot ('Include\'+$expectedSdkVersion)
  if(-not(Test-Path -LiteralPath $pinnedInclude -PathType Container)){
   throw "WindowsSDKVersion is not exported and pinned SDK directory is absent: $pinnedInclude"
  }
  $sdkVersion=$expectedSdkVersion
 }else{
  $sdkVersion=$sdkVersion.Trim().TrimEnd('\')
 }
 if($sdkVersion -cne $expectedSdkVersion){throw "Unsupported Windows SDK $sdkVersion; expected $expectedSdkVersion."}
 $sdkIncludeRoot=Join-Path $sdkRoot ('Include\'+$sdkVersion)
 $header=Join-Path $sdkIncludeRoot 'um\winnt.h'
 $winternlCandidates=@((Join-Path $sdkIncludeRoot 'um\winternl.h'),(Join-Path $sdkIncludeRoot 'shared\winternl.h'))
 $winternlPath=@($winternlCandidates|Where-Object {Test-Path -LiteralPath $_ -PathType Leaf}|Select-Object -First 1)
 if(-not(Test-Path -LiteralPath $header -PathType Leaf) -or $winternlPath.Count -ne 1){throw "Required SDK winnt.h/Winternl.h is missing under $sdkIncludeRoot."}
 $headerBytes=[IO.File]::ReadAllBytes($header);$headerSha=Hash-Bytes $headerBytes;$headerText=[IO.File]::ReadAllText($header)
 $winternlBytes=[IO.File]::ReadAllBytes($winternlPath[0]);$winternlSha=Hash-Bytes $winternlBytes;$winternlText=[IO.File]::ReadAllText($winternlPath[0])
 $ex=Parse-SdkDeclaration $headerText 'RtlUnwindEx' 6;$ru=Parse-SdkDeclaration $headerText 'RtlUnwind' 4
 $types=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue','PCONTEXT ContextRecord','PUNWIND_HISTORY_TABLE HistoryTable')
 $rtlUnwindTypes=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue')
 $allTypes=($ex.args -ceq ($types -join ', '))
 $rtlUnwindTypesMatch=($ru.args -ceq ($rtlUnwindTypes -join ', '))
 $historyAliasProfile=($ex.typed_history_count -ge 1 -and
  ($ex.typed_history_count+$ex.opaque_history_count) -eq $ex.declaration_count -and
  $ex.distinct_signature_count -ge 1 -and $ex.distinct_signature_count -le 2)
 $exCount=($ex.args -split ',').Count;$ruCount=($ru.args -split ',').Count
 $rtlHash=Hash-Bytes ([Text.Encoding]::UTF8.GetBytes($ex.text));$ruHash=Hash-Bytes ([Text.Encoding]::UTF8.GetBytes($ru.text))
 $exceptionRecordOwner=if($headerText.Contains('EXCEPTION_RECORD')){'um/winnt.h'}elseif($winternlText.Contains('EXCEPTION_RECORD')){'Winternl.h'}else{throw 'SDK EXCEPTION_RECORD declaration is missing.'}
 $contextOwner=if($headerText.Contains('_CONTEXT')){'um/winnt.h'}elseif($winternlText.Contains('_CONTEXT')){'Winternl.h'}else{throw 'SDK CONTEXT declaration is missing.'}
 $historyTableOwner=if($headerText.Contains('UNWIND_HISTORY_TABLE')){'um/winnt.h'}elseif($winternlText.Contains('UNWIND_HISTORY_TABLE')){'Winternl.h'}else{throw 'SDK UNWIND_HISTORY_TABLE definition is missing.'}
 if($headerText -notmatch '(?i)\bNTSYSAPI\s+VOID\s+NTAPI\s+RtlUnwindEx\b' -or $headerText -notmatch '(?i)\bNTSYSAPI\s+VOID\s+NTAPI\s+RtlUnwind\b'){throw 'SDK declarations do not preserve the expected NTAPI calling convention.'}
 Record-Result 'Exact Windows SDK header version and SHA-256 captured' ($sdkVersion -ceq '10.0.26100.0' -and $headerSha.Length -eq 64) $header
 Record-Result 'SDK RtlUnwindEx occurrences preserve the exact six-parameter x64 ABI with typed HistoryTable prototype' ($allTypes -and $exCount -eq 6 -and $historyAliasProfile -and $ex.abi_consistent) ('declarations=' + $ex.declaration_count + '; typed=' + $ex.typed_history_count + '; pointer-alias=' + $ex.opaque_history_count)
  Record-Result 'SDK RtlUnwindEx HistoryTable declaration variants are limited to the SDK typed pointer and ABI-equivalent PVOID pointer' ($historyAliasProfile -and $ex.distinct_signature_count -ge 1 -and $ex.distinct_signature_count -le 2)
  Record-Result 'All SDK RtlUnwind declarations normalize to the exact four-parameter fallback signature' ($rtlUnwindTypesMatch -and $ruCount -eq 4 -and $ru.declaration_count -ge 1 -and $ru.distinct_signature_count -eq 1 -and $ru.abi_consistent) ('declarations=' + $ru.declaration_count)
 Record-Result 'winnt.h RtlUnwind alternative has four parameters and was explicitly compared' ($ruCount -eq 4 -and $ru.args.Contains('TargetFrame') -and $ru.args.Contains('TargetIp') -and $ru.args.Contains('ExceptionRecord') -and $ru.args.Contains('ReturnValue'))
 Record-Result 'SDK-owned EXCEPTION_RECORD, CONTEXT and UNWIND_HISTORY_TABLE declarations are present' ($exceptionRecordOwner -and $contextOwner -and $historyTableOwner)
 Record-Result 'RtlUnwindEx pointer contract is checked under the native 64-bit Windows ABI' ([IntPtr]::Size -eq 8 -and [Environment]::Is64BitProcess)

 $src=Join-Path $build 'CatchTransferImportOwner.shar';$dll=Join-Path $build 'CatchTransferImportOwner.dll'
 $hm=Join-Path $build 'handler-map.json';$sm=Join-Path $build 'scope-map.json'
 $source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
'@
 [IO.File]::WriteAllText($src,$source,[Text.UTF8Encoding]::new($false))
 Save-Json $hm ([pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})})
 Save-Json $sm ([pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})})
 Invoke-Compiler -src $src -out $dll -personality -raise -c3 -hm $hm -sm $sm

 $pe=[IO.File]::ReadAllBytes($dll);$peSha=Hash-Bytes $pe
 if($pe.Length -lt 512 -or $pe[0] -ne 0x4D -or $pe[1] -ne 0x5A){throw 'C3.0 output is not an MZ image'}
 $po=[int](Read-U32 $pe 0x3C);if($po -lt 0x40 -or ($po+24) -gt $pe.Length -or $pe[$po] -ne 0x50 -or $pe[$po+1] -ne 0x45){throw 'Invalid PE signature or e_lfanew bounds'}
 if((Read-U16 $pe ($po+4)) -ne 0x8664){throw 'C3.0 final PE machine is not AMD64 (IMAGE_FILE_MACHINE_AMD64)'}
 $n=[int](Read-U16 $pe ($po+6));$op=$po+24;$ops=[int](Read-U16 $pe ($po+20))
 if($ops -lt 0xF0 -or ($op+$ops) -gt $pe.Length -or (Read-U16 $pe $op) -ne 0x20B){throw 'C3.0 output must have a complete PE32+ optional header'}
 $imageSize=Read-U32 $pe ($op+56);$st=$op+$ops
 if([UInt64]$st+([UInt64]$n*40) -gt [UInt64]$pe.Length){throw 'PE section table out of bounds'}
 $sections=@()
 for($i=0;$i -lt $n;$i++){
  $h=$st+$i*40
  $sections+=,[pscustomobject]@{header=$h;name=[Text.Encoding]::ASCII.GetString($pe,$h,8).Trim([char[]]@(0));virtual_size=(Read-U32 $pe ($h+8));rva=(Read-U32 $pe ($h+12));raw_size=(Read-U32 $pe ($h+16));raw_pointer=(Read-U32 $pe ($h+20));characteristics=(Read-U32 $pe ($h+36))}
 }
 $text=@($sections|Where-Object {$_.name -ceq '.text'});$idata=@($sections|Where-Object {$_.name -ceq '.idata'})
 if($text.Count -ne 1 -or $idata.Count -ne 1){throw 'Expected exactly one .text and .idata section'}
 $text=$text[0];$idata=$idata[0]
 $imp=Read-U32 $pe ($op+120);$impSize=Read-U32 $pe ($op+124);$iatRva=Read-U32 $pe ($op+208);$iatSize=Read-U32 $pe ($op+212)
 if($imp -ne $idata.rva -or $impSize -ne 0x28 -or $iatRva -ne ($idata.rva+$raiseSlot) -or $iatSize -ne 0x18){throw 'Import/IAT data directories do not match the two-thunk test profile'}
 if($idata.virtual_size -ne 0x200 -or $idata.raw_size -ne 0x200 -or [UInt32]$idata.characteristics -ne [UInt32]3221225536){throw '.idata size or read/write/non-executable flags are invalid'}
 $io=[int]$idata.raw_pointer
 $null=Rva-Offset ([UInt32]$idata.rva) 0x200 $sections $pe.Length
 $null=Rva-Offset ([UInt32]$imp) 0x28 $sections $pe.Length
 $null=Rva-Offset ([UInt32]$iatRva) 0x18 $sections $pe.Length
 $ilt=Read-U32 $pe $io;$dllRva=Read-U32 $pe ($io+12);$iat=Read-U32 $pe ($io+16)
 if($ilt -ne ($idata.rva+0xC0) -or $dllRva -ne ($idata.rva+0x40) -or $iat -ne ($idata.rva+$raiseSlot) -or (Read-U32 $pe ($io+4)) -ne 0 -or (Read-U32 $pe ($io+8)) -ne 0){throw 'Import descriptor identity is invalid'}
 for($i=20;$i -lt 40;$i++){if($pe[$io+$i] -ne 0){throw 'Null descriptor is not zero'}}
 if((Read-U64 $pe ($io+0xC0)) -ne ($idata.rva+0x60) -or (Read-U64 $pe ($io+0xC8)) -ne ($idata.rva+0x78) -or (Read-U64 $pe ($io+0xD0)) -ne 0){throw 'ILT does not contain exactly RaiseException and RtlUnwindEx'}
 if((Read-U64 $pe ($io+0xA0)) -ne ($idata.rva+0x60) -or (Read-U64 $pe ($io+0xA8)) -ne ($idata.rva+0x78) -or (Read-U64 $pe ($io+0xB0)) -ne 0){throw 'IAT does not mirror exactly two named imports'}
 $dllName=[Text.Encoding]::ASCII.GetString($pe,$io+0x40,12);$raiseName=[Text.Encoding]::ASCII.GetString($pe,$io+0x62,14);$unwindName=[Text.Encoding]::ASCII.GetString($pe,$io+0x7A,11)
 if($dllName -cne 'KERNEL32.dll' -or $pe[$io+0x4C] -ne 0 -or $raiseName -cne 'RaiseException' -or $pe[$io+0x70] -ne 0 -or $unwindName -cne 'RtlUnwindEx' -or $pe[$io+0x85] -ne 0){throw 'Import DLL/symbol spelling or terminators are invalid'}
 $occupied=@([pscustomobject]@{Start=0x00;End=0x28},[pscustomobject]@{Start=0x40;End=0x4D},[pscustomobject]@{Start=0x60;End=0x71},[pscustomobject]@{Start=0x78;End=0x86},[pscustomobject]@{Start=0xA0;End=0xB8},[pscustomobject]@{Start=0xC0;End=0xD8})
 $extraIdata=$false
 for($i=0;$i -lt [int]$idata.raw_size;$i++){$used=$false;foreach($r in $occupied){if($i -ge $r.Start -and $i -lt $r.End){$used=$true;break}};if(-not $used -and $pe[$io+$i] -ne 0){$extraIdata=$true;break}}
 Record-Result 'Raw PE has exactly one KERNEL32.dll import descriptor and a zero null descriptor' ($dllName -ceq 'KERNEL32.dll' -and -not $extraIdata)
 Record-Result 'Raw PE ILT and IAT have exactly two named imports with null terminators' ((Read-U64 $pe ($io+0xD0)) -eq 0 -and (Read-U64 $pe ($io+0xB0)) -eq 0)
 Record-Result 'Raw import-by-name strings are exactly RaiseException and RtlUnwindEx' ($raiseName -ceq 'RaiseException' -and $unwindName -ceq 'RtlUnwindEx')
 & $verifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
 if(-not $?){throw 'Independent raw-PE verifier rejected the C3.0 image'}

 $raiseReportPath=$dll+'.native-seh-raiseexception-callsite.json'
 $unwindReportPath=$dll+'.native-seh-rtlunwindex-callsite.json'
 $manifestPath=$dll+'.native-seh-personality.json'
 $ownershipLedgerPath=[string]($dll + '.nc3b3a.json')
 $unwindInfoJsonPath=[string]($dll + '.unwindinfo.json')
 $unwindInfoBinPath=[string]($dll + '.unwindinfo.bin')
 $unwindLinkMapPath=[string]($dll + '.unwind-linkmap.json')
 $expectedSidecars=@($raiseReportPath,$unwindReportPath,$manifestPath,$ownershipLedgerPath,$unwindInfoJsonPath,$unwindInfoBinPath,$unwindLinkMapPath)
 foreach($sidecarPath in $expectedSidecars){if(-not(Test-Path -LiteralPath $sidecarPath -PathType Leaf)){throw "C3.0 sidecar missing: $sidecarPath (DLL=$dll; build=$build)"}}
 $raiseReport=Get-Content $raiseReportPath -Raw|ConvertFrom-Json;$unwindReport=Get-Content $unwindReportPath -Raw|ConvertFrom-Json;$manifest=Get-Content $manifestPath -Raw|ConvertFrom-Json
 if($raiseReport.source_commit -cne $head -or $raiseReport.workflow_commit -cne $head -or $raiseReport.final_pe_sha256 -cne $peSha -or $raiseReport.iat_rva -ne ($idata.rva+$raiseSlot) -or $raiseReport.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'C2 RaiseException callsite sidecar is not bound to the exact C3 PE/owner/first slot'}
 if($unwindReport.source_commit -cne $head -or $unwindReport.workflow_commit -cne $head -or $unwindReport.final_pe_sha256 -cne $peSha -or $unwindReport.imported_dll -cne 'KERNEL32.dll' -or $unwindReport.imported_symbol -cne 'RtlUnwindEx' -or $unwindReport.iat_rva -ne ($idata.rva+$unwindSlot) -or $unwindReport.owner_symbol -cne $raiseReport.owner_symbol -or $unwindReport.api_invocation_enabled -or $unwindReport.api_executed){throw 'RtlUnwindEx callsite sidecar is invalid or implies API execution'}
 if($manifest.catch_transfer_enabled -or $manifest.cleanup_execution_enabled -or $manifest.native_dispatch_enabled){throw 'C3.0 personality manifest crossed a prohibited dispatch boundary'}
 $callOffset=[int]$unwindReport.callsite_code_offset
 if($callOffset -lt 26 -or ($callOffset+12) -gt [int]$text.virtual_size -or $callOffset -lt [int]$unwindReport.owner_code_start_offset -or ($callOffset+6) -gt [int]$unwindReport.owner_code_end_offset){throw 'RtlUnwindEx callsite or ABI prefix escapes the mapped owner/.text range'}
 $callRva=[UInt32]($text.rva+[UInt32]$callOffset)
 if([int]$text.raw_pointer -ne 0x400){throw 'C3.0 compiler PE .text raw pointer differs from the source callsite finalizer contract.'}
 $callFile=Rva-Offset $callRva 32 $sections $pe.Length
 if(($callFile-26) -lt [int]$text.raw_pointer -or ($callFile+12) -gt ([int]$text.raw_pointer+[int]$text.raw_size)){throw 'RtlUnwindEx ABI prefix/callsite/post-call bytes escape raw .text bounds'}
 $callHex=([BitConverter]::ToString([byte[]]$pe[$callFile..($callFile+5)])).Replace('-','').ToLowerInvariant()
 $disp=[BitConverter]::ToInt32($pe,$callFile+2);$callTarget=[UInt64]([long]$callRva+6+[long]$disp)
 $prefix=([BitConverter]::ToString([byte[]]$pe[($callFile-26)..($callFile-1)])).Replace('-','').ToLowerInvariant()
 $after=([BitConverter]::ToString([byte[]]$pe[($callFile+6)..($callFile+11)])).Replace('-','').ToLowerInvariant()
 Record-Result 'C2 RaiseException callsite targets the first C3 import slot' ($raiseReport.imported_symbol -ceq 'RaiseException' -and $raiseReport.iat_rva -eq ($idata.rva+$raiseSlot))
 Record-Result 'RtlUnwindEx callsite is FF 15 disp32 and targets the second exact IAT slot' ($callHex.Substring(0,4) -ceq 'ff15' -and $callTarget -eq ($idata.rva+$unwindSlot) -and $callHex -ceq $unwindReport.callsite_bytes_hex)
 Record-Result 'RtlUnwindEx six-argument ABI staging is complete: register args, shadow space and stack args' ($prefix -ceq '31c031c931d24531c04531c94883ec3048894424204889442428' -and $after -ceq '4883c43031c0' -and $unwindReport.argument_count -eq 6)

 # Resolve, but never call, either imported API through the actual Windows loader.
 $null=Test-NativeLibraryApi
 $module=[IntPtr]::Zero;$kernel=[IntPtr]::Zero
 $raiseExport=[IntPtr]::Zero;$unwindExport=[IntPtr]::Zero
 $loadedRaise=[IntPtr]::Zero;$loadedUnwind=[IntPtr]::Zero
 $base=[UInt64]0;$loadedRaiseSlot=[UInt64]0;$loadedUnwindSlot=[UInt64]0
 $moduleFreed=$false;$kernelFreed=$false
 try{
  $module=[Runtime.InteropServices.NativeLibrary]::Load([IO.Path]::GetFullPath($dll))
  $kernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
  if($module -eq [IntPtr]::Zero -or $kernel -eq [IntPtr]::Zero){throw 'Windows NativeLibrary.Load failed for the test DLL or Kernel32.'}
  $base=[UInt64]$module.ToInt64()
  $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RaiseException')
  $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RtlUnwindEx')
  $raiseSlotRva=[UInt64]$idata.rva+[UInt64]$raiseSlot
  $unwindSlotRva=[UInt64]$idata.rva+[UInt64]$unwindSlot
  if($base -gt ([UInt64]::MaxValue-$raiseSlotRva) -or $base -gt ([UInt64]::MaxValue-$unwindSlotRva)){throw 'Loaded IAT slot arithmetic overflowed 64-bit address space.'}
  $loadedRaiseSlot=$base+$raiseSlotRva
  $loadedUnwindSlot=$base+$unwindSlotRva
  $loadedRaise=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr]::Add($module,[int]$raiseSlotRva))
  $loadedUnwind=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr]::Add($module,[int]$unwindSlotRva))
  Record-Result 'Live loaded IAT RaiseException slot equals Kernel32 GetExport result' ($raiseExport -ne [IntPtr]::Zero -and $loadedRaise -eq $raiseExport)
  Record-Result 'Live loaded IAT RtlUnwindEx slot equals Kernel32 GetExport result' ($unwindExport -ne [IntPtr]::Zero -and $loadedUnwind -eq $unwindExport)
 }finally{
  if($module -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($module);$moduleFreed=$true}
  if($kernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($kernel);$kernelFreed=$true}
 }

 # Mutations: wrong DLL/API, extra thunk, corrupt IAT, unassigned byte and directory mismatch.
 $b=[byte[]]$pe.Clone();$b[$io+0x40]=0x58;$m=Join-Path $mut 'wrong-dll.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong DLL identity' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();$b[$io+0x7A]=0x58;$m=Join-Path $mut 'wrong-rtlunwindex.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects altered RtlUnwindEx name' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RtlUnwindEx'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xD0,8);$m=Join-Path $mut 'third-ilt.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a third ILT entry' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'exactly RaiseException, RtlUnwindEx'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xB0,8);$m=Join-Path $mut 'third-iat.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a third IAT entry' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'exactly two named thunks'
 $b=[byte[]]$pe.Clone();$b[$io+0x30]=0x7F;$m=Join-Path $mut 'unassigned-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects an unassigned .idata byte' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'unexpected nonzero byte'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xA8,8);$m=Join-Path $mut 'ilt-iat-mismatch.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects IAT/ILT mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import address table must mirror'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0xB0)),0,$b,$op+208,4);$m=Join-Path $mut 'iat-directory-mismatch.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a mismatched IAT data-directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'IAT directories'
 $b=[byte[]]$pe.Clone();$b[$io+0x78]=0x7F;$m=Join-Path $mut 'nonzero-unwind-hint.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a nonzero RtlUnwindEx import hint' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'hint must be zero'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]::Parse('8000000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)),0,$b,$io+0xC8,8);$m=Join-Path $mut 'ordinal-unwind-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects ordinal-only RtlUnwindEx import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x30)),0,$b,$op+124,4);$m=Join-Path $mut 'short-import-directory.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong Import Directory extent' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x1000)),0,$b,$op+208,4);$m=Join-Path $mut 'out-of-range-iat-directory.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range IAT directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]0x14C),0,$b,$po+4,2);$m=Join-Path $mut 'i386-machine.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects non-AMD64 PE machine' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'AMD64'
 # Expanded closed-profile negatives: alternate DLL identity, duplicate/ordinal/name/RVA corruption.
 $b=[byte[]]$pe.Clone();[Array]::Clear($b,$io+0x40,13);$nBytes=[Text.Encoding]::ASCII.GetBytes('ntdll.dll');[Buffer]::BlockCopy($nBytes,0,$b,$io+0x40,$nBytes.Length);$m=Join-Path $mut 'ntdll-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects direct ntdll.dll import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();[Array]::Clear($b,$io+0x40,13);$nBytes=[Text.Encoding]::ASCII.GetBytes('api-ms-win-c');[Buffer]::BlockCopy($nBytes,0,$b,$io+0x40,$nBytes.Length);$m=Join-Path $mut 'apiset-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects API-set contract import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xC8,8);$m=Join-Path $mut 'duplicate-symbol-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects duplicate RaiseException/RtlUnwindEx thunk' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]::Parse('8000000000000001',[Globalization.NumberStyles]::HexNumber)),0,$b,$io+0xC0,8);$m=Join-Path $mut 'ordinal-raiseexception.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects ordinal-only RaiseException import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x300)),0,$b,$io+0x0C,4);$m=Join-Path $mut 'bad-dll-name-rva.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range import DLL-name RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x300)),0,$b,$io,4);$m=Join-Path $mut 'bad-originalfirstthunk.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range OriginalFirstThunk RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0xA8)),0,$b,$io+0x10,4);$m=Join-Path $mut 'bad-firstthunk.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects FirstThunk RVA mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]1),0,$b,$io+0x14,4);$m=Join-Path $mut 'bad-null-descriptor.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects nonzero null descriptor' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'null import descriptor'
 $b=[byte[]]$pe.Clone();$b[$io+0x85]=0x41;$m=Join-Path $mut 'unterminated-import-name.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects missing RtlUnwindEx import-name terminator' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RtlUnwindEx'
 $b=[byte[]]$pe.Clone();$b[$io+0x62]=0x58;$m=Join-Path $mut 'bad-raiseexception-name.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects altered RaiseException import-name' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RaiseException'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x40)),0,$b,$op+120,4);$m=Join-Path $mut 'bad-import-directory-rva.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong import-directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]0x10),0,$b,$op+212,4);$m=Join-Path $mut 'bad-iat-directory-size.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects IAT directory size mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]::Parse('E0000040',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)),0,$b,$idata.header+36,4);$m=Join-Path $mut 'exec-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects executable .idata section' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} '.idata'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]0x100),0,$b,$idata.header+16,4);$m=Join-Path $mut 'truncated-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects truncated .idata raw extent' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} '.idata'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]0x10B),0,$b,$op,2);$m=Join-Path $mut 'pe32-optional-header.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects PE32 optional header in an AMD64 profile' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'PE32+'

 # Preserve C2B.1 one-import profile and the default import-free DLL profile.
 $baseSrc=Join-Path $build 'C2B1Baseline.shar';$baseDll=Join-Path $build 'C2B1Baseline.dll'
 [IO.File]::WriteAllText($baseSrc,"export fn PersonalityHandlerOwner(string left,string right) { return sh_seh_raise_test(); }",[Text.UTF8Encoding]::new($false))
 Invoke-Compiler -src $baseSrc -out $baseDll -personality -raise -hm $hm -sm $sm
 & $verifier -Path $baseDll -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport
 $baseVerifierOk=$?
 $baseProfile=Test-C2B1OneImportProfile -Path $baseDll
 Record-Result 'C2B.1 one-import profile remains independently accepted with exact RaiseException-only IAT' ($baseVerifierOk -and $baseProfile.imported_symbol -ceq 'RaiseException' -and $baseProfile.imported_dll -ceq 'KERNEL32.dll')
 $defaultSrc=Join-Path $build 'DefaultNoImport.shar';$defaultDll=Join-Path $build 'DefaultNoImport.dll';$defaultRepeat=Join-Path $build 'DefaultNoImport-repeat.dll'
 [IO.File]::WriteAllText($defaultSrc,"export fn PersonalityHandlerOwner(string left,string right) { return sh_string_equal(left,right); }",[Text.UTF8Encoding]::new($false))
 Invoke-Compiler -src $defaultSrc -out $defaultDll
 $defaultProfile=Read-PEProfileDefault -Path $defaultDll
 & $verifier -Path $defaultDll -ImageKind DynamicLibrary
 $defaultVerifierOk=$?
 Invoke-Compiler -src $defaultSrc -out $defaultRepeat
 $defaultRepeatSha=Hash-Bytes ([IO.File]::ReadAllBytes($defaultRepeat))
 Record-Result 'Default no-opt-in DynamicLibrary remains import-free with zero IAT and read-only/non-executable zeroed .idata' ($defaultVerifierOk -and $defaultProfile.no_imports -and $defaultProfile.idata_read_only_non_executable)
 Record-Result 'Default no-opt-in DynamicLibrary remains byte-deterministic across repeated builds' ($defaultProfile.sha256 -ceq $defaultRepeatSha)

 $raiseHash=(Get-FileHash -LiteralPath $raiseReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $unwindHash=(Get-FileHash -LiteralPath $unwindReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.3.0';source_commit=$head;workflow_commit=$head;qualified_parent_c2c=$parent
  platform='Windows Server 2025';architecture='AMD64';windows_sdk_version=$sdkVersion;winnt_header_path=$header;winnt_header_sha256=$headerSha
  sdk_include_root=$sdkIncludeRoot;winternl_header_path=$winternlPath[0];winternl_header_sha256=$winternlSha
  exception_record_definition_header=$exceptionRecordOwner;context_definition_header=$contextOwner;unwind_history_table_definition_header=$historyTableOwner;pointer_width_bits=64
  rtlunwindex_declaration=$ex.text;rtlunwindex_declaration_sha256=$rtlHash;rtlunwindex_declaration_occurrence_count=$ex.declaration_count;rtlunwindex_typed_history_occurrence_count=$ex.typed_history_count;rtlunwindex_opaque_history_occurrence_count=$ex.opaque_history_count;rtlunwindex_signature_variant_count=$ex.distinct_signature_count;rtlunwind_declaration=$ru.text;rtlunwind_declaration_sha256=$ruHash;rtlunwind_declaration_occurrence_count=$ru.declaration_count;declaration_abi_consistent=($ex.abi_consistent -and $ru.abi_consistent)
  api_selection='RtlUnwindEx';api_documented_import_dll='KERNEL32.dll';api_documented_import_symbol='RtlUnwindEx'
  final_pe_sha256=$peSha;image_size=$imageSize;import_directory_rva=('0x{0:X8}' -f $imp);import_directory_size=$impSize
  imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx');iat_directory_rva=('0x{0:X8}' -f $iatRva);iat_directory_size=$iatSize
  raiseexception_iat_rva=('0x{0:X8}' -f ($idata.rva+$raiseSlot));rtlunwindex_iat_rva=('0x{0:X8}' -f ($idata.rva+$unwindSlot))
  loaded_module_base_hex=('0x{0:X16}' -f $base)
  raiseexception_iat_slot_address_hex=('0x{0:X16}' -f $loadedRaiseSlot)
  rtlunwindex_iat_slot_address_hex=('0x{0:X16}' -f $loadedUnwindSlot)
  loaded_address_values_invalidated_after_freelibrary=($moduleFreed -and $kernelFreed)
  raiseexception_iat_target_hex=('0x{0:X16}' -f [UInt64]$loadedRaise.ToInt64())
  rtlunwindex_iat_target_hex=('0x{0:X16}' -f [UInt64]$loadedUnwind.ToInt64())
  kernel32_raiseexception_export_hex=('0x{0:X16}' -f [UInt64]$raiseExport.ToInt64())
  kernel32_rtlunwindex_export_hex=('0x{0:X16}' -f [UInt64]$unwindExport.ToInt64())
  raise_callsite_report_sha256=$raiseHash;rtlunwindex_callsite_report_sha256=$unwindHash
  c2c_report_sha256=(Hash-Bytes ([IO.File]::ReadAllBytes($c2cPath)))
  c2b1_single_import_pe_sha256=$baseProfile.sha256
  default_dynamic_library_sha256=$defaultProfile.sha256
  default_dynamic_library_repeat_sha256=$defaultRepeatSha
  raw_import_layout_verified=$true;live_iat_resolution_verified=($loadedRaise -eq $raiseExport -and $loadedUnwind -eq $unwindExport)
  api_invocation_enabled=$false;api_executed=$false;catch_scope_selection_enabled=$false;catch_transfer_enabled=$false
  cleanup_execution_enabled=$false;exception_object_lifecycle_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  default_dynamic_library_no_import_verified=($defaultProfile.no_imports -and $defaultProfile.idata_read_only_non_executable)
  c2b1_single_import_profile_preserved=($baseProfile.imported_symbol -ceq 'RaiseException' -and $baseProfile.imported_dll -ceq 'KERNEL32.dll')
  mutation_rejections=$script:mutationRejections
  passed=$script:passed;failed=$script:failed;total=$script:passed+$script:failed;assertions=@($script:assertions.ToArray())
  result=if($script:failed -eq 0 -and $script:mutationRejections -ge 20){'PASS_C3_API_IMPORT_ADMISSION'}else{'FAIL_C3_API_IMPORT_ADMISSION'}
 }
 $reportPath=Join-Path $build 'c3-api-import-admission-evidence.json';Save-Json $reportPath $report
 Write-Host ("C3.0 API/import admission: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
 Write-Host "Evidence: $reportPath"
 if($script:failed -ne 0 -or $script:mutationRejections -lt 20){throw 'C3.0 API/import admission failed or the required rejection corpus is incomplete.'}
} finally {}

function Invoke-Compiler([string]$src,[string]$out,[switch]$personality,[switch]$raise,[switch]$c3,[string]$hm='',[string]$sm=''){
 $p=@{Source=$src;Output=$out;OutputKind='DynamicLibrary'}
 if($personality){$p.EnableNativeSehPersonality=$true};if($raise){$p.EnableNativeSehRaiseExceptionTest=$true};if($c3){$p.EnableNativeSehCatchTransferImportTest=$true}
 if($hm){$p.UnwindHandlerMapPath=$hm};if($sm){$p.UnwindScopeMapPath=$sm}
 & $compiler @p;if(-not $?){throw "Compiler failed: $src"}
}
function Test-NativeLibraryApi {
 if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.0 uses the .NET NativeLibrary API exposed by PowerShell 7 or later.'}
 $required=[Runtime.InteropServices.NativeLibrary]
 if($null -eq $required){throw 'System.Runtime.InteropServices.NativeLibrary is unavailable.'}
 return $true
}
function Read-PEProfileDefault {
 param([string]$Path)
 $b=[IO.File]::ReadAllBytes($Path)
 if($b.Length -lt 512 -or $b[0] -ne 0x4D -or $b[1] -ne 0x5A){throw 'Default profile is not an MZ image.'}
 $p=[int](Read-U32 $b 0x3C);if($p -lt 0x40 -or ($p+24) -gt $b.Length -or $b[$p] -ne 0x50 -or $b[$p+1] -ne 0x45){throw 'Default profile PE header is invalid.'}
 if((Read-U16 $b ($p+4)) -ne 0x8664){throw 'Default profile is not AMD64.'}
 $o=$p+24;if((Read-U16 $b $o) -ne 0x20B){throw 'Default profile is not PE32+.'}
 $count=[int](Read-U16 $b ($p+6));$table=$o+[int](Read-U16 $b ($p+20));$sections=@()
 for($i=0;$i -lt $count;$i++){
  $h=$table+$i*40
  $sections+=,[pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0));raw_pointer=(Read-U32 $b ($h+20));raw_size=(Read-U32 $b ($h+16));characteristics=(Read-U32 $b ($h+36))}
 }
 $id=@($sections|Where-Object {$_.name -ceq '.idata'})
 if($id.Count -ne 1){throw 'Default profile must contain exactly one .idata section.'}
 $id=$id[0]
 if([UInt64]$id.raw_pointer+[UInt64]$id.raw_size -gt [UInt64]$b.Length){throw 'Default .idata exceeds file bounds.'}
 $zero=$true
 for($i=0;$i -lt [int]$id.raw_size;$i++){if($b[[int]$id.raw_pointer+$i] -ne 0){$zero=$false;break}}
 $dirs=((Read-U32 $b ($o+120)) -eq 0 -and (Read-U32 $b ($o+124)) -eq 0 -and (Read-U32 $b ($o+208)) -eq 0 -and (Read-U32 $b ($o+212)) -eq 0)
 return [pscustomobject]@{no_imports=($dirs -and $zero);import_directories_zero=$dirs;idata_all_zero=$zero;idata_read_only_non_executable=([UInt32]$id.characteristics -eq [UInt32]0x40000040);sha256=(Hash-Bytes $b)}
}
function Test-C2B1OneImportProfile {
 param([string]$Path)
 $b=[IO.File]::ReadAllBytes($Path);$p=[int](Read-U32 $b 0x3C);$o=$p+24
 if((Read-U16 $b ($p+4)) -ne 0x8664 -or (Read-U16 $b $o) -ne 0x20B){throw 'C2B.1 preservation fixture is not AMD64 PE32+.'}
 $count=[int](Read-U16 $b ($p+6));$table=$o+[int](Read-U16 $b ($p+20));$sections=@()
 for($i=0;$i -lt $count;$i++){
  $h=$table+$i*40
  $sections+=,[pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0));rva=(Read-U32 $b ($h+12));raw_pointer=(Read-U32 $b ($h+20));raw_size=(Read-U32 $b ($h+16));characteristics=(Read-U32 $b ($h+36))}
 }
 $id=@($sections|Where-Object {$_.name -ceq '.idata'});if($id.Count -ne 1){throw 'C2B.1 profile requires one .idata section.'};$id=$id[0];$off=[int]$id.raw_pointer
 if((Read-U32 $b ($o+120)) -ne $id.rva -or (Read-U32 $b ($o+124)) -ne 0x28 -or (Read-U32 $b ($o+208)) -ne ($id.rva+0x80) -or (Read-U32 $b ($o+212)) -ne 0x10){throw 'C2B.1 import/IAT directories changed.'}
 if((Read-U32 $b $off) -ne ($id.rva+0xA0) -or (Read-U32 $b ($off+12)) -ne ($id.rva+0x40) -or (Read-U32 $b ($off+16)) -ne ($id.rva+0x80)){throw 'C2B.1 descriptor tuple changed.'}
 for($i=20;$i -lt 40;$i++){if($b[$off+$i] -ne 0){throw 'C2B.1 null descriptor changed.'}}
 if((Read-U64 $b ($off+0xA0)) -ne ($id.rva+0x60) -or (Read-U64 $b ($off+0xA8)) -ne 0 -or (Read-U64 $b ($off+0x80)) -ne ($id.rva+0x60) -or (Read-U64 $b ($off+0x88)) -ne 0){throw 'C2B.1 ILT/IAT is not exactly one thunk.'}
 if([Text.Encoding]::ASCII.GetString($b,$off+0x40,12) -cne 'KERNEL32.dll' -or $b[$off+0x4C] -ne 0 -or [Text.Encoding]::ASCII.GetString($b,$off+0x62,14) -cne 'RaiseException' -or $b[$off+0x70] -ne 0){throw 'C2B.1 import identity changed.'}
 return [pscustomobject]@{sha256=(Hash-Bytes $b);imported_dll='KERNEL32.dll';imported_symbol='RaiseException';iat_rva=('0x{0:X8}' -f ($id.rva+0x80))}
}

try {
 $c2b2Path=Join-Path $root 'Build\NC3B\SEH4C2B2\c2b2-windows-raiseexception-evidence.json'
 $c2cPath=Join-Path $root 'Build\NC3B\SEH4C2C\c2c-windows-handler-entry-evidence.json'
 foreach($requiredEvidence in @($c2b2Path,$c2cPath)){if(-not(Test-Path -LiteralPath $requiredEvidence -PathType Leaf)){throw "C3.0 predecessor evidence is missing: $requiredEvidence"}}
 $c2b2=Get-Content $c2b2Path -Raw|ConvertFrom-Json
 $c2c=Get-Content $c2cPath -Raw|ConvertFrom-Json
 if($c2b2.source_commit -cne $head -or $c2b2.workflow_commit -cne $head -or $c2b2.result -cne 'PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED' -or $c2b2.failed -ne 0){throw 'C2B.2 is not a passing same-head predecessor.'}
 if($c2c.source_commit -cne $head -or $c2c.workflow_commit -cne $head -or $c2c.result -cne 'PASS_C2C_WINDOWS_HANDLER_ENTRY' -or $c2c.failed -ne 0 -or $c2c.implementation_parent_commit -cne $c2b2Parent){throw 'C2C is not a passing exact-parent predecessor on the current head.'}
 Record-Result 'C2B.2 and C2C predecessor evidence are independently bound to this exact C3 candidate head' ($c2b2.source_commit -ceq $head -and $c2c.source_commit -ceq $head -and $c2c.implementation_parent_commit -ceq $c2b2Parent)
 $os=Get-CimInstance Win32_OperatingSystem
 Record-Result 'Windows Server 2025 AMD64 host' ($os.Caption -match 'Windows Server 2025' -and $env:PROCESSOR_ARCHITECTURE -ceq 'AMD64') $os.Caption
 $sdkRoot=[string]$env:WindowsSdkDir
 if([string]::IsNullOrWhiteSpace($sdkRoot)){
  $pf=[Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
  if([string]::IsNullOrWhiteSpace($pf)){$pf=$env:ProgramFiles}
  if([string]::IsNullOrWhiteSpace($pf)){throw 'Cannot locate Program Files for the installed Windows SDK.'}
  $sdkRoot=Join-Path $pf 'Windows Kits\10'
 }
 $sdkRoot=[IO.Path]::GetFullPath($sdkRoot)
 $sdkVersion=[string]$env:WindowsSDKVersion
 if([string]::IsNullOrWhiteSpace($sdkVersion)){
  # GitHub-hosted Windows runners do not always export WindowsSDKVersion into
  # a plain pwsh job. In that case, accept only the explicitly pinned SDK
  # directory if it is physically installed beneath the resolved SDK root.
  $pinnedInclude=Join-Path $sdkRoot ('Include\'+$expectedSdkVersion)
  if(-not(Test-Path -LiteralPath $pinnedInclude -PathType Container)){
   throw "WindowsSDKVersion is not exported and pinned SDK directory is absent: $pinnedInclude"
  }
  $sdkVersion=$expectedSdkVersion
 }else{
  $sdkVersion=$sdkVersion.Trim().TrimEnd('\')
 }
 if($sdkVersion -cne $expectedSdkVersion){throw "Unsupported Windows SDK $sdkVersion; expected $expectedSdkVersion."}
 $sdkIncludeRoot=Join-Path $sdkRoot ('Include\'+$sdkVersion)
 $header=Join-Path $sdkIncludeRoot 'um\winnt.h'
 $winternlCandidates=@((Join-Path $sdkIncludeRoot 'um\winternl.h'),(Join-Path $sdkIncludeRoot 'shared\winternl.h'))
 $winternlPath=@($winternlCandidates|Where-Object {Test-Path -LiteralPath $_ -PathType Leaf}|Select-Object -First 1)
 if(-not(Test-Path -LiteralPath $header -PathType Leaf) -or $winternlPath.Count -ne 1){throw "Required SDK winnt.h/Winternl.h is missing under $sdkIncludeRoot."}
 $headerBytes=[IO.File]::ReadAllBytes($header);$headerSha=Hash-Bytes $headerBytes;$headerText=[IO.File]::ReadAllText($header)
 $winternlBytes=[IO.File]::ReadAllBytes($winternlPath[0]);$winternlSha=Hash-Bytes $winternlBytes;$winternlText=[IO.File]::ReadAllText($winternlPath[0])
 $ex=Parse-SdkDeclaration $headerText 'RtlUnwindEx' 6;$ru=Parse-SdkDeclaration $headerText 'RtlUnwind' 4
 $types=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue','PCONTEXT ContextRecord','PUNWIND_HISTORY_TABLE HistoryTable')
 $rtlUnwindTypes=@('PVOID TargetFrame','PVOID TargetIp','PEXCEPTION_RECORD ExceptionRecord','PVOID ReturnValue')
 $allTypes=($ex.args -ceq ($types -join ', '))
 $rtlUnwindTypesMatch=($ru.args -ceq ($rtlUnwindTypes -join ', '))
 $historyAliasProfile=($ex.typed_history_count -ge 1 -and
  ($ex.typed_history_count+$ex.opaque_history_count) -eq $ex.declaration_count -and
  $ex.distinct_signature_count -ge 1 -and $ex.distinct_signature_count -le 2)
 $exCount=($ex.args -split ',').Count;$ruCount=($ru.args -split ',').Count
 $rtlHash=Hash-Bytes ([Text.Encoding]::UTF8.GetBytes($ex.text));$ruHash=Hash-Bytes ([Text.Encoding]::UTF8.GetBytes($ru.text))
 $exceptionRecordOwner=if($headerText.Contains('EXCEPTION_RECORD')){'um/winnt.h'}elseif($winternlText.Contains('EXCEPTION_RECORD')){'Winternl.h'}else{throw 'SDK EXCEPTION_RECORD declaration is missing.'}
 $contextOwner=if($headerText.Contains('_CONTEXT')){'um/winnt.h'}elseif($winternlText.Contains('_CONTEXT')){'Winternl.h'}else{throw 'SDK CONTEXT declaration is missing.'}
 $historyTableOwner=if($headerText.Contains('UNWIND_HISTORY_TABLE')){'um/winnt.h'}elseif($winternlText.Contains('UNWIND_HISTORY_TABLE')){'Winternl.h'}else{throw 'SDK UNWIND_HISTORY_TABLE definition is missing.'}
 if($headerText -notmatch '(?i)\bNTSYSAPI\s+VOID\s+NTAPI\s+RtlUnwindEx\b' -or $headerText -notmatch '(?i)\bNTSYSAPI\s+VOID\s+NTAPI\s+RtlUnwind\b'){throw 'SDK declarations do not preserve the expected NTAPI calling convention.'}
 Record-Result 'Exact Windows SDK header version and SHA-256 captured' ($sdkVersion -ceq '10.0.26100.0' -and $headerSha.Length -eq 64) $header
 Record-Result 'winnt.h RtlUnwindEx signature has the exact six ordered parameters and approved HistoryTable declaration variants' ($allTypes -and $exCount -eq 6 -and $historyAliasProfile -and $ex.abi_consistent)
 Record-Result 'winnt.h RtlUnwind HistoryTable fallback has the exact four ordered parameters' ($rtlUnwindTypesMatch -and $ruCount -eq 4 -and $ru.abi_consistent)
 Record-Result 'winnt.h RtlUnwind alternative has four parameters and was explicitly compared' ($ruCount -eq 4 -and $ru.args.Contains('TargetFrame') -and $ru.args.Contains('TargetIp') -and $ru.args.Contains('ExceptionRecord') -and $ru.args.Contains('ReturnValue'))
 Record-Result 'SDK-owned EXCEPTION_RECORD, CONTEXT and UNWIND_HISTORY_TABLE declarations are present' ($exceptionRecordOwner -and $contextOwner -and $historyTableOwner)
 Record-Result 'RtlUnwindEx pointer contract is checked under the native 64-bit Windows ABI' ([IntPtr]::Size -eq 8 -and [Environment]::Is64BitProcess)

 $src=Join-Path $build 'CatchTransferImportOwner.shar';$dll=Join-Path $build 'CatchTransferImportOwner.dll'
 $hm=Join-Path $build 'handler-map.json';$sm=Join-Path $build 'scope-map.json'
 $source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
'@
 [IO.File]::WriteAllText($src,$source,[Text.UTF8Encoding]::new($false))
 Save-Json $hm ([pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})})
 Save-Json $sm ([pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})})
 Invoke-Compiler -src $src -out $dll -personality -raise -c3 -hm $hm -sm $sm

 $pe=[IO.File]::ReadAllBytes($dll);$peSha=Hash-Bytes $pe
 if($pe.Length -lt 512 -or $pe[0] -ne 0x4D -or $pe[1] -ne 0x5A){throw 'C3.0 output is not an MZ image'}
 $po=[int](Read-U32 $pe 0x3C);if($po -lt 0x40 -or ($po+24) -gt $pe.Length -or $pe[$po] -ne 0x50 -or $pe[$po+1] -ne 0x45){throw 'Invalid PE signature or e_lfanew bounds'}
 if((Read-U16 $pe ($po+4)) -ne 0x8664){throw 'C3.0 final PE machine is not AMD64 (IMAGE_FILE_MACHINE_AMD64)'}
 $n=[int](Read-U16 $pe ($po+6));$op=$po+24;$ops=[int](Read-U16 $pe ($po+20))
 if($ops -lt 0xF0 -or ($op+$ops) -gt $pe.Length -or (Read-U16 $pe $op) -ne 0x20B){throw 'C3.0 output must have a complete PE32+ optional header'}
 $imageSize=Read-U32 $pe ($op+56);$st=$op+$ops
 if([UInt64]$st+([UInt64]$n*40) -gt [UInt64]$pe.Length){throw 'PE section table out of bounds'}
 $sections=@()
 for($i=0;$i -lt $n;$i++){
  $h=$st+$i*40
  $sections+=,[pscustomobject]@{header=$h;name=[Text.Encoding]::ASCII.GetString($pe,$h,8).Trim([char[]]@(0));virtual_size=(Read-U32 $pe ($h+8));rva=(Read-U32 $pe ($h+12));raw_size=(Read-U32 $pe ($h+16));raw_pointer=(Read-U32 $pe ($h+20));characteristics=(Read-U32 $pe ($h+36))}
 }
 $text=@($sections|Where-Object {$_.name -ceq '.text'});$idata=@($sections|Where-Object {$_.name -ceq '.idata'})
 if($text.Count -ne 1 -or $idata.Count -ne 1){throw 'Expected exactly one .text and .idata section'}
 $text=$text[0];$idata=$idata[0]
 $imp=Read-U32 $pe ($op+120);$impSize=Read-U32 $pe ($op+124);$iatRva=Read-U32 $pe ($op+208);$iatSize=Read-U32 $pe ($op+212)
 if($imp -ne $idata.rva -or $impSize -ne 0x28 -or $iatRva -ne ($idata.rva+$raiseSlot) -or $iatSize -ne 0x18){throw 'Import/IAT data directories do not match the two-thunk test profile'}
 if($idata.virtual_size -ne 0x200 -or $idata.raw_size -ne 0x200 -or [UInt32]$idata.characteristics -ne [UInt32]3221225536){throw '.idata size or read/write/non-executable flags are invalid'}
 $io=[int]$idata.raw_pointer
 $null=Rva-Offset ([UInt32]$idata.rva) 0x200 $sections $pe.Length
 $null=Rva-Offset ([UInt32]$imp) 0x28 $sections $pe.Length
 $null=Rva-Offset ([UInt32]$iatRva) 0x18 $sections $pe.Length
 $ilt=Read-U32 $pe $io;$dllRva=Read-U32 $pe ($io+12);$iat=Read-U32 $pe ($io+16)
 if($ilt -ne ($idata.rva+0xC0) -or $dllRva -ne ($idata.rva+0x40) -or $iat -ne ($idata.rva+$raiseSlot) -or (Read-U32 $pe ($io+4)) -ne 0 -or (Read-U32 $pe ($io+8)) -ne 0){throw 'Import descriptor identity is invalid'}
 for($i=20;$i -lt 40;$i++){if($pe[$io+$i] -ne 0){throw 'Null descriptor is not zero'}}
 if((Read-U64 $pe ($io+0xC0)) -ne ($idata.rva+0x60) -or (Read-U64 $pe ($io+0xC8)) -ne ($idata.rva+0x78) -or (Read-U64 $pe ($io+0xD0)) -ne 0){throw 'ILT does not contain exactly RaiseException and RtlUnwindEx'}
 if((Read-U64 $pe ($io+0xA0)) -ne ($idata.rva+0x60) -or (Read-U64 $pe ($io+0xA8)) -ne ($idata.rva+0x78) -or (Read-U64 $pe ($io+0xB0)) -ne 0){throw 'IAT does not mirror exactly two named imports'}
 $dllName=[Text.Encoding]::ASCII.GetString($pe,$io+0x40,12);$raiseName=[Text.Encoding]::ASCII.GetString($pe,$io+0x62,14);$unwindName=[Text.Encoding]::ASCII.GetString($pe,$io+0x7A,11)
 if($dllName -cne 'KERNEL32.dll' -or $pe[$io+0x4C] -ne 0 -or $raiseName -cne 'RaiseException' -or $pe[$io+0x70] -ne 0 -or $unwindName -cne 'RtlUnwindEx' -or $pe[$io+0x85] -ne 0){throw 'Import DLL/symbol spelling or terminators are invalid'}
 $occupied=@([pscustomobject]@{Start=0x00;End=0x28},[pscustomobject]@{Start=0x40;End=0x4D},[pscustomobject]@{Start=0x60;End=0x71},[pscustomobject]@{Start=0x78;End=0x86},[pscustomobject]@{Start=0xA0;End=0xB8},[pscustomobject]@{Start=0xC0;End=0xD8})
 $extraIdata=$false
 for($i=0;$i -lt [int]$idata.raw_size;$i++){$used=$false;foreach($r in $occupied){if($i -ge $r.Start -and $i -lt $r.End){$used=$true;break}};if(-not $used -and $pe[$io+$i] -ne 0){$extraIdata=$true;break}}
 Record-Result 'Raw PE has exactly one KERNEL32.dll import descriptor and a zero null descriptor' ($dllName -ceq 'KERNEL32.dll' -and -not $extraIdata)
 Record-Result 'Raw PE ILT and IAT have exactly two named imports with null terminators' ((Read-U64 $pe ($io+0xD0)) -eq 0 -and (Read-U64 $pe ($io+0xB0)) -eq 0)
 Record-Result 'Raw import-by-name strings are exactly RaiseException and RtlUnwindEx' ($raiseName -ceq 'RaiseException' -and $unwindName -ceq 'RtlUnwindEx')
 & $verifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
 if(-not $?){throw 'Independent raw-PE verifier rejected the C3.0 image'}

 $raiseReportPath=$dll+'.native-seh-raiseexception-callsite.json'
 $unwindReportPath=$dll+'.native-seh-rtlunwindex-callsite.json'
 $manifestPath=$dll+'.native-seh-personality.json'
 $ownershipLedgerPath=[string]($dll + '.nc3b3a.json')
 $unwindInfoJsonPath=[string]($dll + '.unwindinfo.json')
 $unwindInfoBinPath=[string]($dll + '.unwindinfo.bin')
 $unwindLinkMapPath=[string]($dll + '.unwind-linkmap.json')
 $expectedSidecars=@($raiseReportPath,$unwindReportPath,$manifestPath,$ownershipLedgerPath,$unwindInfoJsonPath,$unwindInfoBinPath,$unwindLinkMapPath)
 foreach($sidecarPath in $expectedSidecars){if(-not(Test-Path -LiteralPath $sidecarPath -PathType Leaf)){throw "C3.0 sidecar missing: $sidecarPath (DLL=$dll; build=$build)"}}
 $raiseReport=Get-Content $raiseReportPath -Raw|ConvertFrom-Json;$unwindReport=Get-Content $unwindReportPath -Raw|ConvertFrom-Json;$manifest=Get-Content $manifestPath -Raw|ConvertFrom-Json
 if($raiseReport.source_commit -cne $head -or $raiseReport.workflow_commit -cne $head -or $raiseReport.final_pe_sha256 -cne $peSha -or $raiseReport.iat_rva -ne ($idata.rva+$raiseSlot) -or $raiseReport.owner_symbol -cne 'PersonalityHandlerOwner'){throw 'C2 RaiseException callsite sidecar is not bound to the exact C3 PE/owner/first slot'}
 if($unwindReport.source_commit -cne $head -or $unwindReport.workflow_commit -cne $head -or $unwindReport.final_pe_sha256 -cne $peSha -or $unwindReport.imported_dll -cne 'KERNEL32.dll' -or $unwindReport.imported_symbol -cne 'RtlUnwindEx' -or $unwindReport.iat_rva -ne ($idata.rva+$unwindSlot) -or $unwindReport.owner_symbol -cne $raiseReport.owner_symbol -or $unwindReport.api_invocation_enabled -or $unwindReport.api_executed){throw 'RtlUnwindEx callsite sidecar is invalid or implies API execution'}
 if($manifest.catch_transfer_enabled -or $manifest.cleanup_execution_enabled -or $manifest.native_dispatch_enabled){throw 'C3.0 personality manifest crossed a prohibited dispatch boundary'}
 $callOffset=[int]$unwindReport.callsite_code_offset
 if($callOffset -lt 26 -or ($callOffset+12) -gt [int]$text.virtual_size -or $callOffset -lt [int]$unwindReport.owner_code_start_offset -or ($callOffset+6) -gt [int]$unwindReport.owner_code_end_offset){throw 'RtlUnwindEx callsite or ABI prefix escapes the mapped owner/.text range'}
 $callRva=[UInt32]($text.rva+[UInt32]$callOffset)
 if([int]$text.raw_pointer -ne 0x400){throw 'C3.0 compiler PE .text raw pointer differs from the source callsite finalizer contract.'}
 $callFile=Rva-Offset $callRva 32 $sections $pe.Length
 if(($callFile-26) -lt [int]$text.raw_pointer -or ($callFile+12) -gt ([int]$text.raw_pointer+[int]$text.raw_size)){throw 'RtlUnwindEx ABI prefix/callsite/post-call bytes escape raw .text bounds'}
 $callHex=([BitConverter]::ToString([byte[]]$pe[$callFile..($callFile+5)])).Replace('-','').ToLowerInvariant()
 $disp=[BitConverter]::ToInt32($pe,$callFile+2);$callTarget=[UInt64]([long]$callRva+6+[long]$disp)
 $prefix=([BitConverter]::ToString([byte[]]$pe[($callFile-26)..($callFile-1)])).Replace('-','').ToLowerInvariant()
 $after=([BitConverter]::ToString([byte[]]$pe[($callFile+6)..($callFile+11)])).Replace('-','').ToLowerInvariant()
 Record-Result 'C2 RaiseException callsite targets the first C3 import slot' ($raiseReport.imported_symbol -ceq 'RaiseException' -and $raiseReport.iat_rva -eq ($idata.rva+$raiseSlot))
 Record-Result 'RtlUnwindEx callsite is FF 15 disp32 and targets the second exact IAT slot' ($callHex.Substring(0,4) -ceq 'ff15' -and $callTarget -eq ($idata.rva+$unwindSlot) -and $callHex -ceq $unwindReport.callsite_bytes_hex)
 Record-Result 'RtlUnwindEx six-argument ABI staging is complete: register args, shadow space and stack args' ($prefix -ceq '31c031c931d24531c04531c94883ec3048894424204889442428' -and $after -ceq '4883c43031c0' -and $unwindReport.argument_count -eq 6)

 # Resolve, but never call, either imported API through the actual Windows loader.
 $null=Test-NativeLibraryApi
 $module=[IntPtr]::Zero;$kernel=[IntPtr]::Zero
 $raiseExport=[IntPtr]::Zero;$unwindExport=[IntPtr]::Zero
 $loadedRaise=[IntPtr]::Zero;$loadedUnwind=[IntPtr]::Zero
 $base=[UInt64]0;$loadedRaiseSlot=[UInt64]0;$loadedUnwindSlot=[UInt64]0
 $moduleFreed=$false;$kernelFreed=$false
 try{
  $module=[Runtime.InteropServices.NativeLibrary]::Load([IO.Path]::GetFullPath($dll))
  $kernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
  if($module -eq [IntPtr]::Zero -or $kernel -eq [IntPtr]::Zero){throw 'Windows NativeLibrary.Load failed for the test DLL or Kernel32.'}
  $base=[UInt64]$module.ToInt64()
  $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RaiseException')
  $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RtlUnwindEx')
  $raiseSlotRva=[UInt64]$idata.rva+[UInt64]$raiseSlot
  $unwindSlotRva=[UInt64]$idata.rva+[UInt64]$unwindSlot
  if($base -gt ([UInt64]::MaxValue-$raiseSlotRva) -or $base -gt ([UInt64]::MaxValue-$unwindSlotRva)){throw 'Loaded IAT slot arithmetic overflowed 64-bit address space.'}
  $loadedRaiseSlot=$base+$raiseSlotRva
  $loadedUnwindSlot=$base+$unwindSlotRva
  $loadedRaise=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr]::Add($module,[int]$raiseSlotRva))
  $loadedUnwind=[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr]::Add($module,[int]$unwindSlotRva))
  Record-Result 'Live loaded IAT RaiseException slot equals Kernel32 GetExport result' ($raiseExport -ne [IntPtr]::Zero -and $loadedRaise -eq $raiseExport)
  Record-Result 'Live loaded IAT RtlUnwindEx slot equals Kernel32 GetExport result' ($unwindExport -ne [IntPtr]::Zero -and $loadedUnwind -eq $unwindExport)
 }finally{
  if($module -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($module);$moduleFreed=$true}
  if($kernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($kernel);$kernelFreed=$true}
 }

 # Mutations: wrong DLL/API, extra thunk, corrupt IAT, unassigned byte and directory mismatch.
 $b=[byte[]]$pe.Clone();$b[$io+0x40]=0x58;$m=Join-Path $mut 'wrong-dll.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong DLL identity' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();$b[$io+0x7A]=0x58;$m=Join-Path $mut 'wrong-rtlunwindex.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects altered RtlUnwindEx name' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RtlUnwindEx'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xD0,8);$m=Join-Path $mut 'third-ilt.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a third ILT entry' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'exactly RaiseException, RtlUnwindEx'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xB0,8);$m=Join-Path $mut 'third-iat.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a third IAT entry' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'exactly two named thunks'
 $b=[byte[]]$pe.Clone();$b[$io+0x30]=0x7F;$m=Join-Path $mut 'unassigned-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects an unassigned .idata byte' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'unexpected nonzero byte'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xA8,8);$m=Join-Path $mut 'ilt-iat-mismatch.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects IAT/ILT mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import address table must mirror'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0xB0)),0,$b,$op+208,4);$m=Join-Path $mut 'iat-directory-mismatch.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a mismatched IAT data-directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'IAT directories'
 $b=[byte[]]$pe.Clone();$b[$io+0x78]=0x7F;$m=Join-Path $mut 'nonzero-unwind-hint.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects a nonzero RtlUnwindEx import hint' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'hint must be zero'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]::Parse('8000000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)),0,$b,$io+0xC8,8);$m=Join-Path $mut 'ordinal-unwind-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects ordinal-only RtlUnwindEx import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x30)),0,$b,$op+124,4);$m=Join-Path $mut 'short-import-directory.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong Import Directory extent' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x1000)),0,$b,$op+208,4);$m=Join-Path $mut 'out-of-range-iat-directory.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range IAT directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]0x14C),0,$b,$po+4,2);$m=Join-Path $mut 'i386-machine.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects non-AMD64 PE machine' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'AMD64'
 # Expanded closed-profile negatives: alternate DLL identity, duplicate/ordinal/name/RVA corruption.
 $b=[byte[]]$pe.Clone();[Array]::Clear($b,$io+0x40,13);$nBytes=[Text.Encoding]::ASCII.GetBytes('ntdll.dll');[Buffer]::BlockCopy($nBytes,0,$b,$io+0x40,$nBytes.Length);$m=Join-Path $mut 'ntdll-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects direct ntdll.dll import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();[Array]::Clear($b,$io+0x40,13);$nBytes=[Text.Encoding]::ASCII.GetBytes('api-ms-win-c');[Buffer]::BlockCopy($nBytes,0,$b,$io+0x40,$nBytes.Length);$m=Join-Path $mut 'apiset-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects API-set contract import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32.dll'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$b,$io+0xC8,8);$m=Join-Path $mut 'duplicate-symbol-import.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects duplicate RaiseException/RtlUnwindEx thunk' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]::Parse('8000000000000001',[Globalization.NumberStyles]::HexNumber)),0,$b,$io+0xC0,8);$m=Join-Path $mut 'ordinal-raiseexception.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects ordinal-only RaiseException import' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'lookup table'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x300)),0,$b,$io+0x0C,4);$m=Join-Path $mut 'bad-dll-name-rva.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range import DLL-name RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x300)),0,$b,$io,4);$m=Join-Path $mut 'bad-originalfirstthunk.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects out-of-range OriginalFirstThunk RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0xA8)),0,$b,$io+0x10,4);$m=Join-Path $mut 'bad-firstthunk.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects FirstThunk RVA mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'KERNEL32/ILT/IAT'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]1),0,$b,$io+0x14,4);$m=Join-Path $mut 'bad-null-descriptor.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects nonzero null descriptor' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'null import descriptor'
 $b=[byte[]]$pe.Clone();$b[$io+0x85]=0x41;$m=Join-Path $mut 'unterminated-import-name.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects missing RtlUnwindEx import-name terminator' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RtlUnwindEx'
 $b=[byte[]]$pe.Clone();$b[$io+0x62]=0x58;$m=Join-Path $mut 'bad-raiseexception-name.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects altered RaiseException import-name' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'RaiseException'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($idata.rva+0x40)),0,$b,$op+120,4);$m=Join-Path $mut 'bad-import-directory-rva.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects wrong import-directory RVA' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]0x10),0,$b,$op+212,4);$m=Join-Path $mut 'bad-iat-directory-size.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects IAT directory size mismatch' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'import/IAT directories'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]::Parse('E0000040',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)),0,$b,$idata.header+36,4);$m=Join-Path $mut 'exec-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects executable .idata section' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} '.idata'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]0x100),0,$b,$idata.header+16,4);$m=Join-Path $mut 'truncated-idata.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects truncated .idata raw extent' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} '.idata'
 $b=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]0x10B),0,$b,$op,2);$m=Join-Path $mut 'pe32-optional-header.dll';[IO.File]::WriteAllBytes($m,$b)
 Reject 'Verifier rejects PE32 optional header in an AMD64 profile' {& $verifier -Path $m -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest} 'PE32+'

 # Preserve C2B.1 one-import profile and the default import-free DLL profile.
 $baseSrc=Join-Path $build 'C2B1Baseline.shar';$baseDll=Join-Path $build 'C2B1Baseline.dll'
 [IO.File]::WriteAllText($baseSrc,"export fn PersonalityHandlerOwner(string left,string right) { return sh_seh_raise_test(); }",[Text.UTF8Encoding]::new($false))
 Invoke-Compiler -src $baseSrc -out $baseDll -personality -raise -hm $hm -sm $sm
 & $verifier -Path $baseDll -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport
 $baseVerifierOk=$?
 $baseProfile=Test-C2B1OneImportProfile -Path $baseDll
 Record-Result 'C2B.1 one-import profile remains independently accepted with exact RaiseException-only IAT' ($baseVerifierOk -and $baseProfile.imported_symbol -ceq 'RaiseException' -and $baseProfile.imported_dll -ceq 'KERNEL32.dll')
 $defaultSrc=Join-Path $build 'DefaultNoImport.shar';$defaultDll=Join-Path $build 'DefaultNoImport.dll';$defaultRepeat=Join-Path $build 'DefaultNoImport-repeat.dll'
 [IO.File]::WriteAllText($defaultSrc,"export fn PersonalityHandlerOwner(string left,string right) { return sh_string_equal(left,right); }",[Text.UTF8Encoding]::new($false))
 Invoke-Compiler -src $defaultSrc -out $defaultDll
 $defaultProfile=Read-PEProfileDefault -Path $defaultDll
 & $verifier -Path $defaultDll -ImageKind DynamicLibrary
 $defaultVerifierOk=$?
 Invoke-Compiler -src $defaultSrc -out $defaultRepeat
 $defaultRepeatSha=Hash-Bytes ([IO.File]::ReadAllBytes($defaultRepeat))
 Record-Result 'Default no-opt-in DynamicLibrary remains import-free with zero IAT and read-only/non-executable zeroed .idata' ($defaultVerifierOk -and $defaultProfile.no_imports -and $defaultProfile.idata_read_only_non_executable)
 Record-Result 'Default no-opt-in DynamicLibrary remains byte-deterministic across repeated builds' ($defaultProfile.sha256 -ceq $defaultRepeatSha)

 $raiseHash=(Get-FileHash -LiteralPath $raiseReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $unwindHash=(Get-FileHash -LiteralPath $unwindReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.3.0';source_commit=$head;workflow_commit=$head;qualified_parent_c2c=$parent
  platform='Windows Server 2025';architecture='AMD64';windows_sdk_version=$sdkVersion;winnt_header_path=$header;winnt_header_sha256=$headerSha
  sdk_include_root=$sdkIncludeRoot;winternl_header_path=$winternlPath[0];winternl_header_sha256=$winternlSha
  exception_record_definition_header=$exceptionRecordOwner;context_definition_header=$contextOwner;unwind_history_table_definition_header=$historyTableOwner;pointer_width_bits=64
  rtlunwindex_declaration=$ex.text;rtlunwindex_declaration_sha256=$rtlHash;rtlunwind_declaration=$ru.text;rtlunwind_declaration_sha256=$ruHash
  api_selection='RtlUnwindEx';api_documented_import_dll='KERNEL32.dll';api_documented_import_symbol='RtlUnwindEx'
  final_pe_sha256=$peSha;image_size=$imageSize;import_directory_rva=('0x{0:X8}' -f $imp);import_directory_size=$impSize
  imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx');iat_directory_rva=('0x{0:X8}' -f $iatRva);iat_directory_size=$iatSize
  raiseexception_iat_rva=('0x{0:X8}' -f ($idata.rva+$raiseSlot));rtlunwindex_iat_rva=('0x{0:X8}' -f ($idata.rva+$unwindSlot))
  loaded_module_base_hex=('0x{0:X16}' -f $base)
  raiseexception_iat_slot_address_hex=('0x{0:X16}' -f $loadedRaiseSlot)
  rtlunwindex_iat_slot_address_hex=('0x{0:X16}' -f $loadedUnwindSlot)
  loaded_address_values_invalidated_after_freelibrary=($moduleFreed -and $kernelFreed)
  raiseexception_iat_target_hex=('0x{0:X16}' -f [UInt64]$loadedRaise.ToInt64())
  rtlunwindex_iat_target_hex=('0x{0:X16}' -f [UInt64]$loadedUnwind.ToInt64())
  kernel32_raiseexception_export_hex=('0x{0:X16}' -f [UInt64]$raiseExport.ToInt64())
  kernel32_rtlunwindex_export_hex=('0x{0:X16}' -f [UInt64]$unwindExport.ToInt64())
  raise_callsite_report_sha256=$raiseHash;rtlunwindex_callsite_report_sha256=$unwindHash
  c2c_report_sha256=(Hash-Bytes ([IO.File]::ReadAllBytes($c2cPath)))
  c2b1_single_import_pe_sha256=$baseProfile.sha256
  default_dynamic_library_sha256=$defaultProfile.sha256
  default_dynamic_library_repeat_sha256=$defaultRepeatSha
  raw_import_layout_verified=$true;live_iat_resolution_verified=($loadedRaise -eq $raiseExport -and $loadedUnwind -eq $unwindExport)
  api_invocation_enabled=$false;api_executed=$false;catch_scope_selection_enabled=$false;catch_transfer_enabled=$false
  cleanup_execution_enabled=$false;exception_object_lifecycle_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  default_dynamic_library_no_import_verified=($defaultProfile.no_imports -and $defaultProfile.idata_read_only_non_executable)
  c2b1_single_import_profile_preserved=($baseProfile.imported_symbol -ceq 'RaiseException' -and $baseProfile.imported_dll -ceq 'KERNEL32.dll')
  mutation_rejections=$script:mutationRejections
  passed=$script:passed;failed=$script:failed;total=$script:passed+$script:failed;assertions=@($script:assertions.ToArray())
  result=if($script:failed -eq 0 -and $script:mutationRejections -ge 20){'PASS_C3_API_IMPORT_ADMISSION'}else{'FAIL_C3_API_IMPORT_ADMISSION'}
 }
 $reportPath=Join-Path $build 'c3-api-import-admission-evidence.json';Save-Json $reportPath $report
 Write-Host ("C3.0 API/import admission: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
 Write-Host "Evidence: $reportPath"
 if($script:failed -ne 0 -or $script:mutationRejections -lt 20){throw 'C3.0 API/import admission failed or the required rejection corpus is incomplete.'}
} finally {}
