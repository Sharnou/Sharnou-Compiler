[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$encoder=Join-Path $repoRoot 'Stage0\NC3B3BUnwindEncoder.ps1'
$sidecarVerifier=Join-Path $repoRoot 'Tools\NC3B3BUnwindInfoVerify.ps1'
$peVerifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4B1'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'Candidate is not at expected exact source head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Malformed source commit ID.'}
. $encoder -LibraryOnly
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Assert-Bytes([byte[]]$Actual,[string]$Expected,[string]$Name){
 $hex=([BitConverter]::ToString($Actual)).Replace('-','').ToLowerInvariant()
 Record-Result $Name ($hex -ceq $Expected.ToLowerInvariant()) "expected=$Expected actual=$hex"
}
function Invoke-Reject([string]$Name,[scriptblock]$Action){
 $rejected=$false;$why=''
 try{& $Action|Out-Null}catch{$rejected=$true;$why=$_.Exception.Message}
 Record-Result $Name $rejected $why
}
function New-Op([int]$Offset){
 [pscustomobject]@{operation_id="slot-$Offset";opcode='UWOP_PUSH_NONVOL';code_offset=$Offset;instruction_start=($Offset-1);instruction_end=$Offset;register=5;allocation_bytes=$null;stack_offset=$null}
}
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 $baseOps=@(
  [pscustomobject]@{operation_id='set-fp';opcode='UWOP_SET_FPREG';code_offset=20;instruction_start=19;instruction_end=20;register=5},
  [pscustomobject]@{operation_id='allocate';opcode='UWOP_ALLOC_LARGE';code_offset=12;instruction_start=11;instruction_end=12;allocation_bytes=0x1110},
  [pscustomobject]@{operation_id='push-rbp';opcode='UWOP_PUSH_NONVOL';code_offset=1;instruction_start=0;instruction_end=1;register=5}
 )
 $golden=Encode-UnwindInfoRecord -SizeOfProlog 20 -FrameRegister 5 -FrameOffset 15 -Operations $baseOps
 Assert-Bytes $golden.bytes '011404f514030c0122020150' 'Frozen Flags-0 golden bytes remain unchanged'
 Record-Result 'Flags-0 encoding has no HandlerRVA extension' ($golden.handler_flags -eq 0 -and $null -eq $golden.handler_rva_offset -and $golden.bytes.Length -eq 12)
 foreach($case in @(@{name='EHANDLER';flags=1;header=9},@{name='UHANDLER';flags=2;header=17},@{name='EHANDLER|UHANDLER';flags=3;header=25})){
  $encoded=Encode-UnwindInfoRecord -SizeOfProlog 20 -FrameRegister 5 -FrameOffset 15 -Operations $baseOps -HandlerFlags $case.flags -HandlerRva 0x12345678 -HandlerSymbol 'SyntheticHandler'
  $expected=('{0:X2}1404f514030c012202015078563412' -f $case.header)
  Assert-Bytes $encoded.bytes $expected "$($case.name) header plus little-endian HandlerRVA"
  Record-Result "$($case.name) RVA offset follows even-padded code slots" ($encoded.handler_rva_offset -eq 12 -and [UInt32][BitConverter]::ToUInt32($encoded.bytes,12) -eq 0x12345678)
 }
 $zero=Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 1 -HandlerRva 0x1000 -HandlerSymbol 'SyntheticHandler'
 Record-Result 'CountOfCodes zero yields HandlerRVA offset four' ($zero.handler_rva_offset -eq 4 -and $zero.bytes.Length -eq 8)
 foreach($count in @(1,2,3,4,254,255)){
  $ops=@(for($i=1;$i -le $count;$i++){New-Op $i})
  $encoded=Encode-UnwindInfoRecord -SizeOfProlog 255 -FrameRegister 5 -FrameOffset 15 -Operations $ops -HandlerFlags 2 -HandlerRva 0x1000 -HandlerSymbol 'SyntheticHandler'
  $expectedOffset=4+(2*($count+($count%2)))
  Record-Result "CountOfCodes=$count has correct even-slot RVA offset and DWORD size" ($encoded.handler_rva_offset -eq $expectedOffset -and $encoded.bytes.Length -eq ($expectedOffset+4) -and ($encoded.bytes.Length%4)-eq 0)
 }
 Invoke-Reject 'Reject CHAININFO mask 4' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 4}
 Invoke-Reject 'Reject CHAININFO+EHANDLER mask 5' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 5}
 Invoke-Reject 'Reject CHAININFO+UHANDLER mask 6' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 6}
 Invoke-Reject 'Reject CHAININFO+EHANDLER+UHANDLER mask 7' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 7}
 Invoke-Reject 'Reject unrecognized flag mask 8' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 8}
 Invoke-Reject 'Reject zero HandlerRVA when flags are set' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 1 -HandlerSymbol 'SyntheticHandler'}
 Invoke-Reject 'Reject HandlerRVA when flags are zero' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerRva 0x1000}
 Invoke-Reject 'Reject handler flags without a target symbol' {Encode-UnwindInfoRecord -SizeOfProlog 1 -FrameRegister 5 -FrameOffset 15 -Operations @() -HandlerFlags 2 -HandlerRva 0x1000}

 $sourcePath=Join-Path $build 'SEHHandlerProbe.sharnou';$mapPath=Join-Path $build 'handler-map.json'
 $dllPath=Join-Path $build 'SEHHandlerProbe.dll';$baselinePath=Join-Path $build 'SEHHandlerBaseline.dll'
 $source=@'
export fn Alpha(string left, string right) {
    let equal = sh_string_equal(left, right);
    return equal + 1;
}
export fn Beta(string left, string right) {
    let length = sh_string_length(left);
    let divisor = length - 1;
    return length / divisor;
}
fn Inner(int value) {
    let adjusted = value + 3;
    return adjusted / value;
}
fn Outer(int value) {
    let adjusted = value + 2;
    return Inner(adjusted);
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 $map=[pscustomobject]@{schema_version=1;handlers=@(
  [pscustomobject]@{function_symbol='Alpha';handler_kind='EHANDLER';handler_symbol='Outer'},
  [pscustomobject]@{function_symbol='Beta';handler_kind='UHANDLER';handler_symbol='Outer'},
  [pscustomobject]@{function_symbol='Inner';handler_kind='BOTH';handler_symbol='Outer'}
 )}
 [IO.File]::WriteAllText($mapPath,($map|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $sourcePath -Output $baselinePath -OutputKind DynamicLibrary
 if(-not $?){throw 'No-map Flags-0 baseline compile failed.'}
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -UnwindHandlerMapPath $mapPath
 if(-not $?){throw 'EH/UH mapped compiler invocation failed.'}
 $manifest=Get-Content ($dllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $baselineManifest=Get-Content ($baselinePath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $ledger=Get-Content ($dllPath+'.nc3b3a.json') -Raw|ConvertFrom-Json
 $link=Get-Content ($dllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
 Record-Result 'Mapped PE uses manifest v2' ($manifest.schema_version -eq 2 -and $manifest.encoder_profile -ceq 'AMD64_UNWIND_INFO_V1_HANDLER_EXTENSION')
 Record-Result 'Mapped manifest explicitly disables handler-data and dispatch' ($manifest.handler_data_profile -ceq 'PENDING_NC3B4B2' -and -not [bool]$manifest.native_dispatch_enabled)
 Record-Result 'No-map baseline still uses manifest v1' ($baselineManifest.schema_version -eq 1 -and $baselineManifest.encoder_profile -ceq 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO')
 $outerA=@($manifest.records|Where-Object {$_.symbol -ceq 'Outer'})[0]
 $outerB=@($baselineManifest.records|Where-Object {$_.symbol -ceq 'Outer'})[0]
 Record-Result 'Unmodified Flags-0 record matches independently compiled baseline bytes' ($outerA.unwind_info_hex -ceq $outerB.unwind_info_hex)
 Record-Result 'Actual image contains EH-only, UH-only, EH|UH and Flags-0 record fixtures' (
  (@($manifest.records|Where-Object {$_.handler_flags -eq 1}).Count -eq 1) -and
  (@($manifest.records|Where-Object {$_.handler_flags -eq 2}).Count -eq 1) -and
  (@($manifest.records|Where-Object {$_.handler_flags -eq 3}).Count -eq 1) -and
  (@($manifest.records|Where-Object {$_.handler_flags -eq 0}).Count -eq 1)
 )
 & $sidecarVerifier -BinaryPath ($dllPath+'.unwindinfo.bin') -ManifestPath ($dllPath+'.unwindinfo.json')
 & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
 Record-Result 'Link map v2 remains explicitly dispatch-disabled' ($link.schema_version -eq 2 -and $link.handler_data_profile -ceq 'PENDING_NC3B4B2' -and -not [bool]$link.native_dispatch_enabled)

 # Independent byte inspection binds handler RVAs to actual executable code-section entries.
 $bytes=[IO.File]::ReadAllBytes($dllPath);$peOffset=[int][BitConverter]::ToUInt32($bytes,0x3C);$optional=$peOffset+24
 $sectionCount=[int][BitConverter]::ToUInt16($bytes,$peOffset+6);$sectionTable=$optional+[int][BitConverter]::ToUInt16($bytes,$peOffset+20)
 $sections=@{}
 for($i=0;$i -lt $sectionCount;$i++){
  $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
  $sections[$name]=[pscustomobject]@{rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12);vsize=[UInt32][BitConverter]::ToUInt32($bytes,$h+8);raw=[UInt32][BitConverter]::ToUInt32($bytes,$h+20);flags=[UInt32][BitConverter]::ToUInt32($bytes,$h+36)}
 }
 $textSection=$sections['.text'];$xdataSection=$sections['.xdata'];$functionBySymbol=@{}
 foreach($fn in $ledger.functions){$functionBySymbol[[string]$fn.symbol]=$fn}
 foreach($item in $manifest.records){
  $mapped=@($link.functions|Where-Object {$_.function_id -ceq $item.function_id})[0]
  $recordFileOffset=[UInt64]$mapped.unwind_rva-[UInt64]$xdataSection.rva+[UInt64]$xdataSection.raw
  $recordFlags=[int]($bytes[[int]$recordFileOffset] -shr 3)
  Record-Result "PE raw flags match manifest for $($item.symbol)" ($recordFlags -eq [int]$item.handler_flags -and ($bytes[[int]$recordFileOffset] -band 7) -eq 1)
  if($recordFlags -ne 0){
   $count=[int]$bytes[([int]$recordFileOffset+2)]
   $offset=4+(2*($count+($count%2)))
   $observed=[UInt32][BitConverter]::ToUInt32($bytes,[int]($recordFileOffset+$offset))
   $target=$functionBySymbol[[string]$item.handler_symbol]
   $expected=[UInt64]$textSection.rva+[UInt64]$target.code_start_offset
   $exec=($textSection.flags -band 0x20000000)-ne 0;$read=($textSection.flags -band 0x40000000)-ne 0;$write=($textSection.flags -band 0x80000000)-ne 0
   Record-Result "HandlerRVA for $($item.symbol) is exact image-relative function entry" ($observed -eq [UInt32]$expected -and $observed -eq [UInt32]$item.handler_rva -and $observed -ge $textSection.rva -and $observed -lt ($textSection.rva+$textSection.vsize))
   Record-Result "Handler code section is executable/readable and non-writable ($($item.symbol))" ($exec -and $read -and -not $write)
   Record-Result "Link map handler RVA/flags match raw PE bytes ($($item.symbol))" ($mapped.handler_rva -eq $observed -and $mapped.handler_flags -eq $recordFlags)
  }
 }

 # Reject invalid maps and remove partial image outputs on all failures.
 foreach($bad in @(
  @{name='unknown handler target';function='Alpha';kind='EHANDLER';target='NoSuchHandler'},
  @{name='CHAININFO map value';function='Alpha';kind='CHAININFO';target='Outer'},
  @{name='unknown source function';function='NoSuchFunction';kind='UHANDLER';target='Outer'},
  @{name='duplicate function mapping';function='Alpha';kind='EHANDLER';target='Outer';duplicate=$true}
 )){
  $badMapPath=Join-Path $build ('bad-'+[Guid]::NewGuid().ToString('N')+'.json')
  $badOutput=Join-Path $build ('bad-'+[Guid]::NewGuid().ToString('N')+'.dll')
  $entries=@([pscustomobject]@{function_symbol=$bad.function;handler_kind=$bad.kind;handler_symbol=$bad.target})
  if($bad.duplicate){$entries+= [pscustomobject]@{function_symbol=$bad.function;handler_kind='UHANDLER';handler_symbol=$bad.target}}
  [IO.File]::WriteAllText($badMapPath,([pscustomobject]@{schema_version=1;handlers=$entries}|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
  $rejected=$false
  try{& $compiler -Source $sourcePath -Output $badOutput -OutputKind DynamicLibrary -UnwindHandlerMapPath $badMapPath 2>$null}catch{$rejected=$true}
  Record-Result "Fail closed: $($bad.name)" ($rejected -and -not(Test-Path -LiteralPath $badOutput))
  if(Test-Path -LiteralPath $badMapPath){Remove-Item $badMapPath -Force}
 }

 $evidence=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4B.1';source_commit=$head;workflow_commit=$head
  platform=[string]$env:RUNNER_OS;architecture=[string]$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=$script:assertions.ToArray();handler_flags_tested=@(0,1,2,3)
  chaininfo_emission_enabled=$false;handler_data_serialization_enabled=$false
  native_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0 -and ($script:passed+$script:failed) -ge 30){'PASS_EH_UH_ENCODER_INTEGRATION'}else{'FAIL_EH_UH_ENCODER_INTEGRATION'}
 }
 $evidencePath=Join-Path $build 'nc3b4b1-evidence.json'
 [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
 Write-Host "NC.3B.4B.1: $($script:passed) passed / $($script:failed) failed"
 if($script:failed -ne 0 -or ($script:passed+$script:failed) -lt 30){throw 'Exact-head EH/UH qualification failed.'}
}catch{
 if($script:failed -eq 0){$script:failed=1}
 Write-Error $_
 exit 1
}
