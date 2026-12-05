[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$encoder=Join-Path $repoRoot 'Stage0\NC3B3BUnwindEncoder.ps1'
$sidecarVerifier=Join-Path $repoRoot 'Tools\NC3B3BUnwindInfoVerify.ps1'
$peVerifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4B2'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'NC.3B.4B.2 is not running at the bound exact source head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid exact source commit.'}
. $encoder -LibraryOnly
if(-not [BitConverter]::IsLittleEndian){throw 'NC.3B.4B.2 requires a little-endian Windows runner.'}

$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Invoke-Reject([string]$Name,[scriptblock]$Action){
 $rejected=$false;$why=''
 try{& $Action|Out-Null}catch{$rejected=$true;$why=$_.Exception.Message}
 Record-Result $Name $rejected $why
}
function Set-TestU16([byte[]]$Bytes,[int]$Offset,[UInt16]$Value){[Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2)}
function Set-TestU32([byte[]]$Bytes,[int]$Offset,[UInt32]$Value){[Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)}
function Get-TestSha256([byte[]]$Bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function New-Scope([UInt64]$Begin,[UInt64]$End,[string]$Handler,[object]$Filter,[UInt64]$Parent,[string]$Kind,[UInt64]$Depth,[UInt64]$Order,[UInt64]$Flags=0){
 [pscustomobject]@{
  protected_begin_offset=$Begin;protected_end_offset=$End
  handler_symbol=$Handler;filter_symbol=$Filter
  parent_scope_index=$Parent;kind=$Kind;flags=$Flags;lexical_depth=$Depth;order=$Order
 }
}
function New-TestOwnedMap {
 $dict=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
 $dict.Add('Owner',[pscustomobject]@{symbol='Owner';code_start_offset=[UInt64]0;code_end_offset=[UInt64]0x100})
 $dict.Add('Handler',[pscustomobject]@{symbol='Handler';code_start_offset=[UInt64]0x1000;code_end_offset=[UInt64]0x1040})
 $dict.Add('Filter',[pscustomobject]@{symbol='Filter';code_start_offset=[UInt64]0x1100;code_end_offset=[UInt64]0x1120})
 return ,$dict
}
function New-GoldenScopes {
 @(
  (New-Scope 16 128 'Handler' 'Filter' ([UInt64]4294967295) 'CATCH' 0 7),
  (New-Scope 32 64 'Handler' $null 0 'CLEANUP' 1 3)
 )
}
function Invoke-CompilerReject([string]$Name,[string]$SourcePath,[string]$HandlerMapPath,[string]$ScopeMapPath,[string]$OutputPath){
 $rejected=$false;$why=''
 try{
  & $compiler -Source $SourcePath -Output $OutputPath -OutputKind DynamicLibrary -UnwindHandlerMapPath $HandlerMapPath -UnwindScopeMapPath $ScopeMapPath 2>$null
  if(-not $?) { $rejected=$true;$why='compiler returned a failed status' }
 }catch{$rejected=$true;$why=$_.Exception.Message}
 $clean=-not(Test-Path -LiteralPath $OutputPath)
 Record-Result "Reject malformed scope map: $Name" ($rejected -and $clean) "rejected=$rejected output_absent=$clean $why"
}

try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null

 # Normative fixed-vector serialization, independent of the compiler/linker.
 $owned=New-TestOwnedMap
 $owner=$owned['Owner']
 $golden=ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes (New-GoldenScopes) -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000)
 $goldenHex='53484548010020006000000002000000200000000010000000110000000000001010000080100000002000004020000000210000ffffffff01000000000007002010000040100000002000004020000000000000000000000200000001000300'
 Record-Result 'Golden SHAR_EH_DATA_V1 vector is exactly 96 bytes' ($golden.total_size_bytes -eq 96 -and $golden.hex -ceq $goldenHex) "size=$($golden.total_size_bytes) hex=$($golden.hex)"
 Record-Result 'Golden vector SHA-256 is stable' ($golden.sha256 -ceq '8349c3525ef71d253f3d141ab1ea7da80016573758fb07419b7b130d6c5185a4') $golden.sha256
 Record-Result 'Magic/version/header/total/count/entry-size fields match normative offsets' (
  [UInt32][BitConverter]::ToUInt32($golden.bytes,0) -eq 0x48454853 -and
  [UInt16][BitConverter]::ToUInt16($golden.bytes,4) -eq 1 -and
  [UInt16][BitConverter]::ToUInt16($golden.bytes,6) -eq 32 -and
  [UInt32][BitConverter]::ToUInt32($golden.bytes,8) -eq 96 -and
  [UInt32][BitConverter]::ToUInt32($golden.bytes,12) -eq 2 -and
  [UInt16][BitConverter]::ToUInt16($golden.bytes,16) -eq 32
 )
 Record-Result 'First scope writes fixed-width RVA and parent-sentinel fields' (
  [UInt32][BitConverter]::ToUInt32($golden.bytes,32) -eq 0x1010 -and
  [UInt32][BitConverter]::ToUInt32($golden.bytes,48) -eq 0x2100 -and
  [UInt32][BitConverter]::ToUInt32($golden.bytes,52) -eq [UInt32]4294967295 -and
  [UInt16][BitConverter]::ToUInt16($golden.bytes,56) -eq 1
 )
 $roundTrip=Read-SHAR-EH-DATA-V1 -Bytes $golden.bytes -Offset 0 -AvailableLength $golden.bytes.Length -ExpectedFunctionBeginRva ([UInt32]0x1000) -ExpectedFunctionEndRva ([UInt32]0x1100) -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000)
 Record-Result 'Serializer output round-trips through bounded parser' ($roundTrip.total_size_bytes -eq 96 -and $roundTrip.scope_count -eq 2 -and $roundTrip.sha256 -ceq $golden.sha256 -and $roundTrip.scopes[1].parent_scope_index -eq 0)
 $empty=ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes @() -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000)
 Record-Result 'Zero-scope HandlerData is exactly the 32-byte header' ($empty.total_size_bytes -eq 32 -and [UInt32][BitConverter]::ToUInt32($empty.bytes,12) -eq 0)

 # Upper scope-count boundary and fixed record-size formula.
 $maxScopes=[Collections.Generic.List[object]]::new()
 for($i=0;$i -lt 4096;$i++){ $maxScopes.Add((New-Scope 0 256 'Handler' $null ([UInt64]4294967295) 'CATCH' 0 ([UInt64]$i))) }
 $maxData=ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $maxScopes.ToArray() -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000)
 Record-Result '4096 scopes are accepted at the exact count boundary' ($maxData.scope_count -eq 4096 -and $maxData.total_size_bytes -eq 131104 -and $maxData.total_size_bytes -le 1048576)
 $tooMany=[Collections.Generic.List[object]]::new()
 for($i=0;$i -lt 4097;$i++){ $tooMany.Add((New-Scope 0 256 'Handler' $null ([UInt64]4294967295) 'CATCH' 0 ([UInt64]($i%65536)))) }
 Invoke-Reject 'scope count 4097 exceeds the v1 maximum' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $tooMany.ToArray() -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }

 # Serializer-side fail-closed graph/range validation.
 $valid=New-GoldenScopes
 $bad=New-GoldenScopes;$bad[0].protected_end_offset=0
 Invoke-Reject 'empty protected interval' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].protected_end_offset=257
 Invoke-Reject 'protected interval outside owner' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].handler_symbol='MissingHandler'
 Invoke-Reject 'unknown handler symbol' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].filter_symbol='MissingFilter'
 Invoke-Reject 'unknown filter symbol' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[1].parent_scope_index=1
 Invoke-Reject 'forward parent index' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[1].protected_begin_offset=16;$bad[1].protected_end_offset=128
 Invoke-Reject 'parent scope must strictly contain child' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[1].lexical_depth=2
 Invoke-Reject 'child lexical depth must equal parent plus one' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=@(
  (New-Scope 0 128 'Handler' $null ([UInt64]4294967295) 'CATCH' 0 7),
  (New-Scope 32 64 'Handler' $null ([UInt64]4294967295) 'CATCH' 0 7)
 )
 Invoke-Reject 'sibling order must be unique under the same parent' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].flags=1
 Invoke-Reject 'scope flags must be zero in v1' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[1].filter_symbol='Filter'
 Invoke-Reject 'cleanup scopes must have FilterRva zero' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].kind='UNKNOWN'
 Invoke-Reject 'unknown scope kind' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 $bad=New-GoldenScopes;$bad[0].lexical_depth=1
 Invoke-Reject 'root lexical depth must be zero' { ConvertTo-SHAR-EH-DATA-V1 -OwnerFunction $owner -Scopes $bad -OwnedCodeBySymbol $owned -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }

 # Raw-byte parser adversarial cases mutate one semantic field at a time.
 $mutations=@(
  @{name='bad magic';apply={param($b) $b[0]=0}},
  @{name='bad version';apply={param($b) Set-TestU16 $b 4 2}},
  @{name='bad HeaderSize';apply={param($b) Set-TestU16 $b 6 31}},
  @{name='bad TotalSize';apply={param($b) Set-TestU32 $b 8 95}},
  @{name='bad ScopeCount';apply={param($b) Set-TestU32 $b 12 3}},
  @{name='bad ScopeEntrySize';apply={param($b) Set-TestU16 $b 16 16}},
  @{name='nonzero header flags';apply={param($b) Set-TestU16 $b 18 1}},
  @{name='wrong owner BeginRva';apply={param($b) Set-TestU32 $b 20 0x1001}},
  @{name='nonzero Reserved';apply={param($b) Set-TestU32 $b 28 1}},
  @{name='protected range outside owner';apply={param($b) Set-TestU32 $b 32 0x0FFF}},
  @{name='empty handler range';apply={param($b) Set-TestU32 $b 44 0x2000}},
  @{name='unknown Kind';apply={param($b) Set-TestU16 $b 56 3}},
  @{name='nonzero scope flags';apply={param($b) Set-TestU16 $b 58 1}},
  @{name='root depth not zero';apply={param($b) Set-TestU16 $b 60 1}},
  @{name='parent does not precede child';apply={param($b) Set-TestU32 $b 84 1}},
  @{name='cleanup FilterRva nonzero';apply={param($b) Set-TestU32 $b 80 0x2100}},
  @{name='duplicate sibling order';apply={param($b) Set-TestU32 $b 84 ([UInt32]4294967295);Set-TestU16 $b 92 0;Set-TestU16 $b 94 7}}
 )
 foreach($case in $mutations){
  $copy=[byte[]]$golden.bytes.Clone()
  & $case.apply $copy
  Invoke-Reject "raw parser rejects $($case.name)" { Read-SHAR-EH-DATA-V1 -Bytes $copy -Offset 0 -AvailableLength $copy.Length -ExpectedFunctionBeginRva ([UInt32]0x1000) -ExpectedFunctionEndRva ([UInt32]0x1100) -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 }
 Invoke-Reject 'raw parser rejects truncated HandlerData' { Read-SHAR-EH-DATA-V1 -Bytes $golden.bytes -Offset 0 -AvailableLength 64 -ExpectedFunctionBeginRva ([UInt32]0x1000) -ExpectedFunctionEndRva ([UInt32]0x1100) -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }
 Invoke-Reject 'raw parser rejects wrong owner FunctionEndRva' { Read-SHAR-EH-DATA-V1 -Bytes $golden.bytes -Offset 0 -AvailableLength $golden.bytes.Length -ExpectedFunctionBeginRva ([UInt32]0x1000) -ExpectedFunctionEndRva ([UInt32]0x1101) -TextRva ([UInt32]0x1000) -TextSize ([UInt64]0x2000) }

 # Actual compiler -> sidecar -> PE integration with a separate no-map Flags-0 baseline.
 $sourcePath=Join-Path $build 'SEHHandlerDataProbe.sharnou'
 $handlerMapPath=Join-Path $build 'handler-map.json'
 $scopeMapPath=Join-Path $build 'scope-map.json'
 $baselinePath=Join-Path $build 'SEHHandlerDataBaseline.dll'
 $dllPath=Join-Path $build 'SEHHandlerDataProbe.dll'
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
 & $compiler -Source $sourcePath -Output $baselinePath -OutputKind DynamicLibrary
 if(-not $?){throw 'No-map Flags-0 baseline compile failed.'}
 $ledger=Get-Content ($baselinePath+'.nc3b3a.json') -Raw|ConvertFrom-Json
 $ledgerBySymbol=@{};foreach($fn in $ledger.functions){$ledgerBySymbol[[string]$fn.symbol]=$fn}
 foreach($fn in $ledger.leaf_ranges){$ledgerBySymbol[[string]$fn.symbol]=$fn}
 foreach($name in @('Alpha','Beta','Inner','Outer')){
  if(-not $ledgerBySymbol.ContainsKey($name)){throw "Expected test function '$name' is absent from ownership output."}
 }
 $handlerMap=[pscustomobject]@{schema_version=1;handlers=@(
  [pscustomobject]@{function_symbol='Alpha';handler_kind='EHANDLER';handler_symbol='Outer'},
  [pscustomobject]@{function_symbol='Beta';handler_kind='UHANDLER';handler_symbol='Outer'},
  [pscustomobject]@{function_symbol='Inner';handler_kind='BOTH';handler_symbol='Outer'}
 )}
 [IO.File]::WriteAllText($handlerMapPath,($handlerMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 $alphaLength=[UInt64]$ledgerBySymbol['Alpha'].code_end_offset-[UInt64]$ledgerBySymbol['Alpha'].code_start_offset
 $betaLength=[UInt64]$ledgerBySymbol['Beta'].code_end_offset-[UInt64]$ledgerBySymbol['Beta'].code_start_offset
 $innerLength=[UInt64]$ledgerBySymbol['Inner'].code_end_offset-[UInt64]$ledgerBySymbol['Inner'].code_start_offset
 if($alphaLength -lt 4 -or $betaLength -lt 2 -or $innerLength -lt 2){throw 'Compiler generated a test function too short for a protected scope fixture.'}
 $scopeMap=[pscustomobject]@{schema_version=1;functions=@(
  [pscustomobject]@{function_symbol='Alpha';scopes=@(
   (New-Scope 0 $alphaLength 'Outer' $null ([UInt64]4294967295) 'CLEANUP' 0 0),
   (New-Scope 1 ($alphaLength-1) 'Outer' 'Beta' 0 'CATCH' 1 1)
  )},
  [pscustomobject]@{function_symbol='Beta';scopes=@(
   (New-Scope 0 $betaLength 'Outer' 'Outer' ([UInt64]4294967295) 'CATCH' 0 0)
  )},
  [pscustomobject]@{function_symbol='Inner';scopes=@(
   (New-Scope 0 $innerLength 'Outer' $null ([UInt64]4294967295) 'CLEANUP' 0 0)
  )}
 )}
 [IO.File]::WriteAllText($scopeMapPath,($scopeMap|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
 if(-not $?){throw 'SHAR_EH_DATA_V1 compiler integration failed.'}
 $manifest=Get-Content ($dllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $baselineManifest=Get-Content ($baselinePath+'.unwindinfo.json') -Raw|ConvertFrom-Json
 $link=Get-Content ($dllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
 Record-Result 'Mapped PE selects manifest v3 and SHAR_EH_DATA_V1 profile' ($manifest.schema_version -eq 3 -and $manifest.encoder_profile -ceq 'AMD64_UNWIND_INFO_V1_HANDLER_DATA_V1' -and $manifest.handler_data_profile -ceq 'SHAR_EH_DATA_V1')
 Record-Result 'Native dispatch remains disabled in manifest and link map' (-not [bool]$manifest.native_dispatch_enabled -and -not [bool]$link.native_dispatch_enabled)
 Record-Result 'Handler map and scope map provenance digests are present' ($manifest.handler_map_sha256 -match '^[a-f0-9]{64}$' -and $manifest.scope_map_sha256 -match '^[a-f0-9]{64}$' -and $manifest.scope_map_size_bytes -eq (Get-Item $scopeMapPath).Length -and $link.scope_map_sha256 -ceq $manifest.scope_map_sha256)
 Record-Result 'No-map build remains frozen manifest v1' ($baselineManifest.schema_version -eq 1 -and $baselineManifest.encoder_profile -ceq 'AMD64_UNWIND_INFO_V1_FLAGS_ZERO')
 $outerNew=@($manifest.records|Where-Object {$_.symbol -ceq 'Outer'})[0]
 $outerOld=@($baselineManifest.records|Where-Object {$_.symbol -ceq 'Outer'})[0]
 Record-Result 'Flags-0 Outer bytes remain byte-identical to no-map baseline' ($outerNew.unwind_info_hex -ceq $outerOld.unwind_info_hex)
 Record-Result 'Exactly three handler-bearing records carry serialized HandlerData' (@($manifest.records|Where-Object {$null -ne $_.handler_data_size_bytes -and $_.handler_data_size_bytes -ge 32}).Count -eq 3)
 Record-Result 'Scope counts match the authored catch/cleanup tree' (
  (@($manifest.records|Where-Object {$_.symbol -ceq 'Alpha'})[0].handler_scope_count -eq 2) -and
  (@($manifest.records|Where-Object {$_.symbol -ceq 'Beta'})[0].handler_scope_count -eq 1) -and
  (@($manifest.records|Where-Object {$_.symbol -ceq 'Inner'})[0].handler_scope_count -eq 1)
 )
 & $sidecarVerifier -BinaryPath ($dllPath+'.unwindinfo.bin') -ManifestPath ($dllPath+'.unwindinfo.json')
 & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
 Record-Result 'PE link map v3 records SHAR_EH_DATA_V1 profile and scope-map provenance' ($link.schema_version -eq 3 -and $link.handler_data_profile -ceq 'SHAR_EH_DATA_V1' -and -not [bool]$link.native_dispatch_enabled)

 # Re-open the actual linked PE and verify the emitted HandlerData is contiguous after HandlerRVA.
 $peBytes=[IO.File]::ReadAllBytes($dllPath)
 $peOffset=[int][BitConverter]::ToUInt32($peBytes,0x3C);$optional=$peOffset+24
 $sectionCount=[int][BitConverter]::ToUInt16($peBytes,$peOffset+6)
 $sectionTable=$optional+[int][BitConverter]::ToUInt16($peBytes,$peOffset+20)
 $sections=@{}
 for($i=0;$i -lt $sectionCount;$i++){
  $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($peBytes,$h,8).Trim([char[]]@(0))
  $sections[$name]=[pscustomobject]@{
   rva=[UInt32][BitConverter]::ToUInt32($peBytes,$h+12)
   vsize=[UInt32][BitConverter]::ToUInt32($peBytes,$h+8)
   raw=[UInt32][BitConverter]::ToUInt32($peBytes,$h+20)
   flags=[UInt32][BitConverter]::ToUInt32($peBytes,$h+36)
  }
 }
 $textSection=$sections['.text'];$xdataSection=$sections['.xdata'];$pdataSection=$sections['.pdata']
 $functionBySymbol=@{};foreach($fn in $ledger.functions){$functionBySymbol[[string]$fn.symbol]=$fn}
 foreach($item in $manifest.records){
  $mapped=@($link.functions|Where-Object {$_.function_id -ceq $item.function_id})[0]
  $recordOffset=[UInt64]$mapped.unwind_rva-[UInt64]$xdataSection.rva+[UInt64]$xdataSection.raw
  $flags=[int]($peBytes[[int]$recordOffset] -shr 3)
  Record-Result "PE handler flags agree for $($item.symbol)" ($flags -eq [int]$item.handler_flags -and ($peBytes[[int]$recordOffset] -band 7) -eq 1)
  if($flags -ne 0){
   $count=[int]$peBytes[([int]$recordOffset+2)]
   $rvaOffset=4+(2*($count+($count%2)))
   $handlerRva=[UInt32][BitConverter]::ToUInt32($peBytes,[int]$recordOffset+$rvaOffset)
   $handlerDataStart=[int]$recordOffset+$rvaOffset+4
   $handlerDataSize=[int]$item.handler_data_size_bytes
   $data=[byte[]]::new($handlerDataSize);[Buffer]::BlockCopy($peBytes,$handlerDataStart,$data,0,$handlerDataSize)
   $handlerTarget=$functionBySymbol[[string]$item.handler_symbol]
   $expectedHandler=[UInt64]$textSection.rva+[UInt64]$handlerTarget.code_start_offset
   $runtimeIndex=[int]$mapped.runtime_function_index
   $pdataOffset=[UInt64]$pdataSection.raw+([UInt64]$runtimeIndex*12)
   $functionBegin=[UInt32][BitConverter]::ToUInt32($peBytes,[int]$pdataOffset)
   $functionEnd=[UInt32][BitConverter]::ToUInt32($peBytes,([int]$pdataOffset+4))
   $read=($xdataSection.flags -band 0x40000000)-ne 0
   $write=($xdataSection.flags -band 0x80000000)-ne 0
   $execute=($xdataSection.flags -band 0x20000000)-ne 0
   Record-Result "HandlerData is immediately after HandlerRVA for $($item.symbol)" ($item.handler_data_offset -eq ($rvaOffset+4) -and ([BitConverter]::ToUInt32($peBytes,$handlerDataStart) -eq 0x48454853))
   Record-Result "HandlerRVA resolves to same-image handler target for $($item.symbol)" ($handlerRva -eq [UInt32]$expectedHandler)
   Record-Result "HandlerData owning function RVAs agree with .pdata for $($item.symbol)" ([UInt32][BitConverter]::ToUInt32($data,20) -eq $functionBegin -and [UInt32][BitConverter]::ToUInt32($data,24) -eq $functionEnd -and $functionBegin -eq [UInt32]$item.function_begin_rva -and $functionEnd -eq [UInt32]$item.function_end_rva)
   Record-Result "HandlerData digest and exact size agree for $($item.symbol)" ((Get-TestSha256 $data) -ceq $item.handler_data_sha256 -and $data.Length -eq $item.handler_data_size_bytes)
   Record-Result "HandlerData resides in readable non-writable non-executable .xdata ($($item.symbol))" ($read -and -not $write -and -not $execute)
   Record-Result "Link map HandlerData metadata agrees for $($item.symbol)" ($mapped.handler_data_sha256 -ceq $item.handler_data_sha256 -and $mapped.handler_data_size_bytes -eq $item.handler_data_size_bytes -and $mapped.handler_scope_count -eq $item.handler_scope_count)
  }
 }

 # Fail closed on invalid scope maps before any output PE is committed.
 $badScopeCases=@(
  @{name='unknown scope owner';mutate={param($obj) $obj.functions[0].function_symbol='AbsentOwner'}},
  @{name='unknown scope handler';mutate={param($obj) $obj.functions[0].scopes[0].handler_symbol='AbsentHandler'}},
  @{name='forward parent index';mutate={param($obj) $obj.functions[0].scopes[1].parent_scope_index=1}},
  @{name='cleanup filter must be zero';mutate={param($obj) $obj.functions[0].scopes[0].filter_symbol='Beta'}},
  @{name='scope range must stay in owner';mutate={param($obj) $obj.functions[0].scopes[0].protected_end_offset=999999}}
 )
 foreach($case in $badScopeCases){
  $badObj=Get-Content $scopeMapPath -Raw|ConvertFrom-Json
  & $case.mutate $badObj
  $badPath=Join-Path $build ('bad-scope-'+[Guid]::NewGuid().ToString('N')+'.json')
  $badOutput=Join-Path $build ('bad-scope-'+[Guid]::NewGuid().ToString('N')+'.dll')
  [IO.File]::WriteAllText($badPath,($badObj|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
  Invoke-CompilerReject $case.name $sourcePath $handlerMapPath $badPath $badOutput
  if(Test-Path -LiteralPath $badPath){Remove-Item $badPath -Force}
 }

 $evidence=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4B.2';source_commit=$head;workflow_commit=$head
  platform=[string]$env:RUNNER_OS;architecture=[string]$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=$script:assertions.ToArray()
  format='SHAR_EH_DATA_V1';header_size_bytes=32;scope_entry_size_bytes=32;maximum_scope_count=4096;maximum_total_size_bytes=1048576
  handler_data_emitted=$true;native_dispatch_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0 -and ($script:passed+$script:failed) -ge 35){'PASS_SHAR_EH_DATA_V1_SERIALIZER'}else{'FAIL_SHAR_EH_DATA_V1_SERIALIZER'}
 }
 $evidencePath=Join-Path $build 'nc3b4b2-evidence.json'
 [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
 Write-Host "NC.3B.4B.2: $($script:passed) PASS / $($script:failed) FAIL"
 if($script:failed -ne 0 -or ($script:passed+$script:failed) -lt 35){throw 'SHAR_EH_DATA_V1 serializer qualification failed.'}
}catch{
 if($script:failed -eq 0){$script:failed=1}
 Write-Error $_
 exit 1
}
