[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C2B1'
$sourcePath=Join-Path $build 'RaiseExceptionOwner.sharnou'
$dllPath=Join-Path $build 'RaiseExceptionOwner.dll'
$handlerMapPath=Join-Path $build 'handler-map.json'
$scopeMapPath=Join-Path $build 'scope-map.json'
$ledgerPath=$dllPath+'.nc3b3a.json'
$unwindPath=$dllPath+'.unwindinfo.json'
$nativePath=$dllPath+'.native-seh-personality.json'
$linkPath=$dllPath+'.unwind-linkmap.json'
$reportPath=Join-Path $build 'nc3b4c2b1-evidence.json'
$head=(& git -C $repoRoot rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or $head -notmatch '^[a-f0-9]{40}$'){throw 'C2B.1 requires a full exact source SHA.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C2B.1 requires native Windows x64 PowerShell on AMD64.'}
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Passed,[string]$Details=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};details=$Details})
 if($Passed){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name - $Details"}
}
function Read-U16([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+2 -gt $Bytes.Length){throw 'PE U16 read exceeds file bounds.'};return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)}
function Read-U32([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+4 -gt $Bytes.Length){throw 'PE U32 read exceeds file bounds.'};return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)}
function Read-U64([byte[]]$Bytes,[int]$Offset){if($Offset -lt 0 -or $Offset+8 -gt $Bytes.Length){throw 'PE U64 read exceeds file bounds.'};return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)}
function Rva-Offset([UInt64]$Rva,[UInt64]$Length,[object[]]$Sections,[int]$FileLength){
 foreach($s in $Sections){if($Rva -ge [UInt64]$s.rva -and $Rva+$Length -le ([UInt64]$s.rva+[UInt64]$s.raw_size)){
  $offset=[UInt64]$s.raw_pointer+$Rva-[UInt64]$s.rva
  if($offset+$Length -le [UInt64]$FileLength){return [int]$offset}
 }}
 throw ('RVA range outside raw section bytes: 0x{0:X}+0x{1:X}' -f $Rva,$Length)
}
function Read-AsciiRva([byte[]]$Bytes,[UInt64]$Rva,[object[]]$Sections){
 $offset=Rva-Offset $Rva 1 $Sections $Bytes.Length;$builder=[Text.StringBuilder]::new()
 for($i=0;$i -lt 64;$i++){if($offset+$i -ge $Bytes.Length){throw 'Unterminated import string.'};$b=$Bytes[$offset+$i];if($b -eq 0){return $builder.ToString()};if($b -gt 127){throw 'Non-ASCII import string.'};[void]$builder.Append([char]$b)}
 throw 'Import string exceeded 64-byte bound.'
}
function Contains-Bytes([byte[]]$Image,[int]$Start,[int]$Length,[byte[]]$Pattern){
 if($Pattern.Length -eq 0 -or $Start -lt 0 -or $Length -lt 0 -or ($Start+$Length) -gt $Image.Length){return $false}
 for($i=$Start;$i -le ($Start+$Length-$Pattern.Length);$i++){
  $match=$true
  for($j=0;$j -lt $Pattern.Length;$j++){if($Image[$i+$j] -ne $Pattern[$j]){$match=$false;break}}
  if($match){return $true}
 }
 return $false
}
function New-StoreImm64Pattern([int]$Displacement,[UInt64]$Value){
 $p=[Collections.Generic.List[byte]]::new()
 $p.AddRange([byte[]]@(0x48,0xB8));$p.AddRange([BitConverter]::GetBytes([UInt64]$Value))
 $p.AddRange([byte[]]@(0x48,0x89,0x85));$p.AddRange([BitConverter]::GetBytes([Int32]$Displacement))
 return $p.ToArray()
}
function New-StoreZero64Pattern([int]$Displacement){
 $p=[Collections.Generic.List[byte]]::new();$p.AddRange([byte[]]@(0x48,0xC7,0x85))
 $p.AddRange([BitConverter]::GetBytes([Int32]$Displacement));$p.AddRange([byte[]]@(0,0,0,0));return $p.ToArray()
}
function Get-C2BPeLayout([byte[]]$Bytes,[object]$Ledger,[object]$Native){
 if($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){throw 'C2B.1 image is not MZ.'}
 $pe=[int](Read-U32 $Bytes 0x3C)
 if(($pe+24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45 -or (Read-U16 $Bytes ($pe+4)) -ne 0x8664){throw 'C2B.1 PE signature or AMD64 machine is invalid.'}
 $count=[int](Read-U16 $Bytes ($pe+6));$opt=$pe+24;$optSize=[int](Read-U16 $Bytes ($pe+20))
 if((Read-U16 $Bytes $opt) -ne 0x20B -or $optSize -lt 240){throw 'C2B.1 image is not PE32+.'}
 $sections=[Collections.Generic.List[object]]::new()
 for($i=0;$i -lt $count;$i++){$h=$opt+$optSize+$i*40;$sections.Add([pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0));header=$h;rva=(Read-U32 $Bytes ($h+12));virtual_size=(Read-U32 $Bytes ($h+8));raw_size=(Read-U32 $Bytes ($h+16));raw_pointer=(Read-U32 $Bytes ($h+20));flags=(Read-U32 $Bytes ($h+36))})}
 foreach($n in @('.text','.idata','.edata','.pdata','.xdata')){if(@($sections|Where-Object {$_.name -ceq $n}).Count -ne 1){throw "C2B.1 PE must contain exactly one $n section."}}
 $text=@($sections|Where-Object {$_.name -ceq '.text'})[0];$idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0];$pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
 $importRva=Read-U32 $Bytes ($opt+120);$importSize=Read-U32 $Bytes ($opt+124);$iatRva=Read-U32 $Bytes ($opt+208);$iatSize=Read-U32 $Bytes ($opt+212)
 if($importRva -ne [UInt32]$idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ([UInt32]([UInt64]$idata.rva+0x80)) -or $iatSize -ne 0x10){throw 'C2B.1 Import Directory/IAT data directories do not match the canonical bounded profile.'}
 if(($idata.flags -band [UInt32]3221225472) -ne [UInt32]3221225472 -or ($idata.flags -band [UInt32]536870912) -ne 0){throw 'C2B.1 .idata must be readable, writable and non-executable.'}
 $io=Rva-Offset $importRva $importSize $sections.ToArray() $Bytes.Length
 $oft=Read-U32 $Bytes $io;$dllRva=Read-U32 $Bytes ($io+12);$firstThunk=Read-U32 $Bytes ($io+16)
 if($oft -ne ([UInt32]([UInt64]$idata.rva+0xA0)) -or $dllRva -ne ([UInt32]([UInt64]$idata.rva+0x40)) -or $firstThunk -ne ([UInt32]([UInt64]$idata.rva+0x80)) -or (Read-U32 $Bytes ($io+4)) -ne 0 -or (Read-U32 $Bytes ($io+8)) -ne 0){throw 'C2B.1 import descriptor fields are not canonical.'}
 for($i=0;$i -lt 20;$i++){if($Bytes[$io+20+$i] -ne 0){throw 'C2B.1 import directory has a second non-null descriptor.'}}
 if((Read-AsciiRva $Bytes $dllRva $sections.ToArray()) -cne 'KERNEL32.dll'){throw 'C2B.1 import DLL must be exactly KERNEL32.dll.'}
 $hintRva=[UInt64]$idata.rva+0x60;$ilt=Rva-Offset $oft 16 $sections.ToArray() $Bytes.Length;$iat=Rva-Offset $firstThunk 16 $sections.ToArray() $Bytes.Length
 if((Read-U64 $Bytes $ilt) -ne $hintRva -or (Read-U64 $Bytes ($ilt+8)) -ne 0 -or (Read-U64 $Bytes $iat) -ne $hintRva -or (Read-U64 $Bytes ($iat+8)) -ne 0){throw 'C2B.1 ILT/IAT must each contain one name thunk plus a zero terminator.'}
 $hn=Rva-Offset $hintRva 17 $sections.ToArray() $Bytes.Length
 if((Read-U16 $Bytes $hn) -ne 0 -or (Read-AsciiRva $Bytes ($hintRva+2) $sections.ToArray()) -cne 'RaiseException'){throw 'C2B.1 import-by-name must be hint 0 / RaiseException.'}
 $allowed=[bool[]]::new([int]$idata.raw_size)
 foreach($range in @(@(0,40),@(0x40,13),@(0x60,17),@(0x80,16),@(0xA0,16))){for($j=[int]$range[0];$j -lt [int]$range[0]+[int]$range[1];$j++){if($j -ge $allowed.Length){throw '.idata section is smaller than the canonical payload.'};$allowed[$j]=$true}}
 for($j=0;$j -lt $allowed.Length;$j++){if(-not $allowed[$j] -and $Bytes[[int]$idata.raw_pointer+$j] -ne 0){throw 'C2B.1 .idata has unexpected nonzero data or hidden imports.'}}
 $owner=@($Ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 if($owner.Count -ne 1){throw 'C2B.1 ledger must contain exactly one ordinary EHANDLER owner function.'}
 $begin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset;$end=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
 $exceptionRva=Read-U32 $Bytes ($opt+136);$exceptionSize=Read-U32 $Bytes ($opt+140)
 if($exceptionRva -ne [UInt32]$pdata.rva -or $exceptionSize -ne $pdata.virtual_size -or ($exceptionSize%12) -ne 0){throw 'C2B.1 .pdata exception directory is malformed.'}
 $po=Rva-Offset $exceptionRva $exceptionSize $sections.ToArray() $Bytes.Length
 $ownerRecords=0;$ownerUnwind=[UInt32]0
 $personality=[UInt32](@($Native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})[0].rva)
 for($i=0;$i -lt ($exceptionSize/12);$i++){$r=$po+$i*12;$b=Read-U32 $Bytes $r;$e=Read-U32 $Bytes ($r+4);$u=Read-U32 $Bytes ($r+8);if($b -eq [UInt32]$begin -and $e -eq [UInt32]$end){$ownerRecords++;$ownerUnwind=$u};if($personality -ge $b -and $personality -lt $e){throw 'C2B.1 personality leaf must remain outside .pdata.'}}
 if($ownerRecords -ne 1){throw 'C2B.1 owner must have exactly one .pdata RUNTIME_FUNCTION.'}
 $uo=Rva-Offset $ownerUnwind 4 $sections.ToArray() $Bytes.Length;$codeCount=[int]$Bytes[$uo+2];$handlerOffset=4+2*($codeCount+($codeCount%2));$flags=[int]($Bytes[$uo] -shr 3)
 if(($flags -band 1) -eq 0){throw 'C2B.1 owner UNWIND_INFO lacks EHANDLER.'}
 $handlerRva=Read-U32 $Bytes ($uo+$handlerOffset);$handlerData=$uo+$handlerOffset+4
 $handlerDataSize=Read-U32 $Bytes ($handlerData+8);$scopeCount=Read-U32 $Bytes ($handlerData+12)
 if($handlerRva -ne $personality -or $handlerDataSize -ne 32 -or $scopeCount -ne 0){throw 'C2B.1 owner HandlerRVA/HandlerData must remain C2A exact (personality, 32 bytes, zero scopes).'}
 $calls=[Collections.Generic.List[int]]::new()
 for($off=[int]$owner[0].code_start_offset;$off -lt ([int]$owner[0].code_end_offset-6);$off++){$f=[int]$text.raw_pointer+$off;if($Bytes[$f] -eq 0xFF -and $Bytes[$f+1] -eq 0x15){$d=[int][BitConverter]::ToInt32($Bytes,$f+2);if(([long]$text.rva+$off+6+$d) -eq [long]$iatRva){$calls.Add($off)}}}
 if($calls.Count -ne 1){throw "C2B.1 EHANDLER owner must have exactly one FF 15 call to the sole RaiseException IAT entry; found $($calls.Count)."}
 $call=[int]$calls[0];$prefix=$call-30
 if($prefix -lt [int]$owner[0].code_start_offset){throw 'C2B.1 Win64 call-site prefix escapes the EHANDLER owner.'}
 $arrayDisp=[int][BitConverter]::ToInt32($Bytes,([int]$text.raw_pointer+$prefix+19))
 $envelopeDisp=$arrayDisp-32
 $tempBegin=0x80+(2*16)-0xF0 # two String parameters; allocator places temporaries after all formal/local slots
 $tempEnd=[int]$owner[0].sub_allocation_bytes
 if($arrayDisp -ge 0 -or $envelopeDisp -ne $tempBegin -or (-$envelopeDisp+56) -gt $tempEnd){throw 'C2B.1 envelope and array are not disjoint in-frame allocator temporaries below the saved frame/parameter region.'}
 $prefixBytes=[byte[]]@(0xB9,1,0,0x53,0xE0,0xBA,1,0,0,0,0x41,0xB8,3,0,0,0,0x48,0x8D,0x85)
 $pf=[int]$text.raw_pointer+$prefix
 for($i=0;$i -lt $prefixBytes.Length;$i++){if($Bytes[$pf+$i] -ne $prefixBytes[$i]){throw 'C2B.1 call-site RCX/RDX/R8 immediate contract or R9 array LEA is invalid.'}}
 if([int][BitConverter]::ToInt32($Bytes,$pf+19) -ne $arrayDisp){throw 'C2B.1 call-site array pointer displacement changed during raw PE parsing.'}
 $tail=[byte[]]@(0x49,0x89,0xC1,0x48,0x83,0xEC,0x20,0xFF,0x15)
 for($i=0;$i -lt $tail.Length;$i++){if($Bytes[$pf+23+$i] -ne $tail[$i]){throw 'C2B.1 call-site must move array into R9 and reserve 32-byte shadow space before FF 15.'}}
 $callDisp=[int][BitConverter]::ToInt32($Bytes,$pf+32)
 if(([long]$text.rva+$call+6+$callDisp) -ne [long]$iatRva){throw 'C2B.1 actual FF 15 displacement does not resolve to exact IAT RVA.'}
 $post=[byte[]]@(0x48,0x83,0xC4,0x20,0x31,0xC0)
 for($i=0;$i -lt $post.Length;$i++){if($Bytes[$pf+36+$i] -ne $post[$i]){throw 'C2B.1 call site does not restore shadow space and preserve its explicit return path.'}}
 $textStart=[int]$text.raw_pointer+[int]$owner[0].code_start_offset;$textLength=[int]$owner[0].code_end_offset-[int]$owner[0].code_start_offset
 $patterns=@{
  envelope_header=(New-StoreImm64Pattern $envelopeDisp ([UInt64]0x0001002032424853))
  envelope_cookie=(New-StoreImm64Pattern ($envelopeDisp+8) ([UInt64]1128411697))
  envelope_reserved0=(New-StoreZero64Pattern ($envelopeDisp+16))
  envelope_reserved1=(New-StoreZero64Pattern ($envelopeDisp+24))
  argument_tag=(New-StoreImm64Pattern $arrayDisp ([UInt64]0x534841524E4F5531))
  argument_cookie=(New-StoreImm64Pattern ($arrayDisp+16) ([UInt64]1128411697))
 }
 $pointerPattern=[Collections.Generic.List[byte]]::new()
 $pointerPattern.AddRange([byte[]]@(0x48,0x8D,0x85));$pointerPattern.AddRange([BitConverter]::GetBytes([Int32]$envelopeDisp))
 $pointerPattern.AddRange([byte[]]@(0x48,0x89,0x85));$pointerPattern.AddRange([BitConverter]::GetBytes([Int32]($arrayDisp+8)))
 $patterns.envelope_pointer=$pointerPattern.ToArray()
 foreach($entry in $patterns.GetEnumerator()){if(-not (Contains-Bytes $Bytes $textStart $textLength ([byte[]]$entry.Value))){throw "C2B.1 frame-local payload bytes missing: $($entry.Key)"}}
 return [pscustomobject]@{
  sections=$sections.ToArray();text=$text;idata=$idata
  import_rva=[UInt32]$importRva;import_size=[UInt32]$importSize;iat_rva=[UInt32]$iatRva;iat_size=[UInt32]$iatSize
  owner_begin=[UInt32]$begin;owner_end=[UInt32]$end;call_offset=$call;call_rva=[UInt32]([UInt64]$text.rva+$call)
  call_bytes=[BitConverter]::ToString($Bytes,([int]$text.raw_pointer+$call),6).Replace('-',' ')
  array_displacement=$arrayDisp;envelope_displacement=$envelopeDisp;handler_rva=[UInt32]$handlerRva;personality_rva=$personality
  handler_data_size=[UInt32]$handlerDataSize;scope_count=[UInt32]$scopeCount;frame_allocation_bytes=[int]$owner[0].sub_allocation_bytes;frame_payload_verified=$true
 }
}
function Invoke-CompilerReject([string]$Name,[string]$Source,[string[]]$Arguments,[string]$ExpectedDiagnostic){
 $src=Join-Path $build ('reject-'+[Guid]::NewGuid().ToString('N')+'.sharnou');$out=Join-Path $build ('reject-'+[Guid]::NewGuid().ToString('N')+'.dll')
 [IO.File]::WriteAllText($src,$Source,[Text.UTF8Encoding]::new($false));$rejected=$false;$diagnostic='';$compilerParameters=@{Source=$src;Output=$out}
 for($argumentIndex=0;$argumentIndex -lt $Arguments.Count;$argumentIndex++){
  $token=[string]$Arguments[$argumentIndex]
  if(-not $token.StartsWith('-') -or $token.Length -lt 2){throw "Invalid compiler argument token in negative test: $token"}
  $parameterName=$token.Substring(1)
  if(($argumentIndex+1) -lt $Arguments.Count -and -not ([string]$Arguments[$argumentIndex+1]).StartsWith('-')){$compilerParameters[$parameterName]=$Arguments[$argumentIndex+1];$argumentIndex++}
  else{$compilerParameters[$parameterName]=$true}
 }
 try{& $compiler @compilerParameters}catch{$rejected=$true;$diagnostic=$_.Exception.Message}
 $outputs=@($out,($out+'.native-seh-personality.json'),($out+'.nc3b3a.json'),($out+'.unwindinfo.bin'),($out+'.unwindinfo.json'),($out+'.unwind-linkmap.json'))
 $clean=$true;foreach($candidate in $outputs){if(Test-Path -LiteralPath $candidate){$clean=$false}}
 $diagnosticMatches=(-not [string]::IsNullOrWhiteSpace($ExpectedDiagnostic)) -and $diagnostic.Contains($ExpectedDiagnostic)
 $valid=$rejected -and $clean -and $diagnosticMatches -and ($diagnostic -notmatch 'positional parameter cannot be found|ParameterBindingException')
 Record-Result $Name $valid $diagnostic
 foreach($p in @($src)+$outputs){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
}
function Invoke-VerifierReject([string]$Name,[byte[]]$Original,[int]$Offset,[byte[]]$Replacement){
 $copy=[byte[]]::new($Original.Length);[Buffer]::BlockCopy($Original,0,$copy,0,$Original.Length);[Buffer]::BlockCopy($Replacement,0,$copy,$Offset,$Replacement.Length)
 $path=Join-Path $build ('mut-'+[Guid]::NewGuid().ToString('N')+'.dll');[IO.File]::WriteAllBytes($path,$copy);$rejected=$false
 try{& $verifier -Path $path -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport}catch{$rejected=$true}
 Record-Result $Name $rejected
 Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
}
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 if(-not(Test-Path -LiteralPath $compiler -PathType Leaf) -or -not(Test-Path -LiteralPath $verifier -PathType Leaf)){throw 'C2B.1 compiler/PE verifier source is missing.'}
 foreach($p in @($dllPath,$ledgerPath,$unwindPath,$nativePath,$linkPath,$reportPath)){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
 $source=@'
export fn PersonalityHandlerOwner(string envelope, string spare) {
    return sh_seh_raise_test();
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 $handler=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
 $scope=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
 [IO.File]::WriteAllText($handlerMapPath,($handler|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText($scopeMapPath,($scope|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
 if(-not $? -or -not(Test-Path -LiteralPath $dllPath -PathType Leaf)){throw 'Sharnou compiler did not produce the C2B.1 DynamicLibrary.'}
 foreach($p in @($ledgerPath,$unwindPath,$nativePath,$linkPath)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "C2B.1 missing generated evidence sidecar: $p"}}
 $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json;$native=Get-Content -LiteralPath $nativePath -Raw|ConvertFrom-Json
 $bytes=[IO.File]::ReadAllBytes($dllPath);$layout=Get-C2BPeLayout $bytes $ledger $native;$dllHash=(Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
 Record-Result 'Final AMD64 PE32+ has exactly one KERNEL32.dll descriptor and a terminating null descriptor' ($layout.import_size -eq 0x28)
 Record-Result 'Raw Import-by-Name, ILT and IAT encode only RaiseException with exact null terminators' ($layout.iat_size -eq 0x10)
 Record-Result 'Import data directories and loader-writable .idata characteristics match the C2B.1 profile' ($layout.iat_rva -eq ([UInt32]([UInt64]$layout.idata.rva+0x80)))
 Record-Result 'One ordinary .pdata owner retains the C2A HandlerRVA and exact zero-scope 32-byte HandlerData' ($layout.handler_rva -eq $layout.personality_rva -and $layout.handler_data_size -eq 32 -and $layout.scope_count -eq 0)
 Record-Result 'Personality remains an independently manifest-bound leaf outside .pdata' ($layout.personality_rva -ne 0)
 Record-Result 'Exactly one same-owner RIP-relative FF 15 call targets the sole RaiseException IAT entry' ($layout.call_bytes.StartsWith('FF 15 '))
 Record-Result 'Win64 argument setup uses RCX/RDX/R8D/R9 and the exact 32-byte outgoing shadow area' ($layout.call_rva -ge $layout.owner_begin -and $layout.call_rva -lt $layout.owner_end)
 Record-Result '32-byte bounded versioned envelope and 24-byte ULONG_PTR array are emitted in separate compiler temporary slots' ($layout.envelope_displacement -lt 0 -and $layout.array_displacement -eq ($layout.envelope_displacement+32))
 Record-Result 'Raw owner bytes carry exact envelope magic/version/size, cookie, tag, pointer and zeroed reserved words' ($layout.frame_payload_verified)
 Record-Result 'Generated call-site instruction bytes and final DLL hash are available for evidence binding' ($layout.call_bytes -match '^FF 15 [0-9A-F]{2}( [0-9A-F]{2}){3}$' -and $dllHash -match '^[a-f0-9]{64}') $dllHash
 $raw=$bytes;$idataRaw=[int]$layout.idata.raw_pointer;$opt=[int](Read-U32 $raw 0x3C)+24
 Invoke-VerifierReject 'Reject unexpected import DLL name' $raw ($idataRaw+0x40) ([byte[]]@(0x58))
 Invoke-VerifierReject 'Reject unexpected import-by-name symbol' $raw ($idataRaw+0x62) ([byte[]]@(0x58))
 Invoke-VerifierReject 'Reject altered ILT thunk RVA' $raw ($idataRaw+0xA0) ([BitConverter]::GetBytes([UInt64]([UInt64]$layout.idata.rva+0x70)))
 Invoke-VerifierReject 'Reject altered IAT thunk RVA' $raw ($idataRaw+0x80) ([BitConverter]::GetBytes([UInt64]([UInt64]$layout.idata.rva+0x70)))
 Invoke-VerifierReject 'Reject second non-null import descriptor' $raw ($idataRaw+20) ([byte[]]@(1,0,0,0))
 Invoke-VerifierReject 'Reject nonzero hidden .idata payload outside the canonical import map' $raw ($idataRaw+0x1F0) ([byte[]]@(1))
 Invoke-VerifierReject 'Reject Import Directory size inconsistent with two descriptors' $raw ($opt+124) ([BitConverter]::GetBytes([UInt32]20))
 Invoke-VerifierReject 'Reject IAT data directory RVA inconsistent with the sole IAT' $raw ($opt+208) ([BitConverter]::GetBytes([UInt32]([UInt64]$layout.idata.rva+0x70)))
 Invoke-VerifierReject 'Reject .idata section without loader-write permission' $raw ([int]$layout.idata.header+36) ([BitConverter]::GetBytes([UInt32]0x40000040))
 $badCall=[byte[]]::new($raw.Length);[Buffer]::BlockCopy($raw,0,$badCall,0,$raw.Length)
 [Buffer]::BlockCopy([BitConverter]::GetBytes([Int32]0),0,$badCall,([int]$layout.text.raw_pointer+[int]$layout.call_offset+2),4)
 $rejected=$false
 try{$null=Get-C2BPeLayout $badCall $ledger $native}catch{$rejected=$true}
 Record-Result 'Independent raw-PE callsite verifier rejects a tampered FF 15 IAT displacement' $rejected

 # Default no-opt-in DynamicLibrary keeps both import directories absent.
 $compatSource=Join-Path $build 'DefaultDll.sharnou';$compatDll=Join-Path $build 'DefaultDll.dll'
 [IO.File]::WriteAllText($compatSource,"export fn DefaultDll(string left, string right) { return 1; }"+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))
 & $compiler -Source $compatSource -Output $compatDll -OutputKind DynamicLibrary -EnableNativeSehPersonality
 if(-not $? -or -not(Test-Path -LiteralPath $compatDll -PathType Leaf)){throw 'Default import-free DynamicLibrary compatibility compile failed.'}
 & $verifier -Path $compatDll -ImageKind DynamicLibrary
 if(-not $?){throw 'Default no-import DynamicLibrary failed the unmodified strict PE verifier.'}
 $compat=[IO.File]::ReadAllBytes($compatDll);$co=[int](Read-U32 $compat 0x3C)+24
 Record-Result 'Default DynamicLibrary remains import-free without the opt-in C2B profile' ((Read-U32 $compat ($co+120)) -eq 0 -and (Read-U32 $compat ($co+124)) -eq 0 -and (Read-U32 $compat ($co+208)) -eq 0 -and (Read-U32 $compat ($co+212)) -eq 0)
 Remove-Item -LiteralPath $compatDll -Force -ErrorAction SilentlyContinue

 # Compare the default EXE output byte-for-byte against the exact C2A parent compiler.
 # This proves the new DLL-only opt-in profile did not alter the established EXE import set.
 $baseSha='3f3112b69435d232c84e55b25928dd5063d5de3b'
 $baselineCompiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.C2B1Baseline.ps1'
 $paritySource=Join-Path $repoRoot 'Examples\ControlFlow\IfElse.sharnou'
 $parityExe=Join-Path $build 'DefaultExeParity.exe'
 if(-not(Test-Path -LiteralPath $paritySource -PathType Leaf)){throw 'C2B.1 default EXE parity fixture is missing.'}
 $baselineText=(& git -C $repoRoot show "${baseSha}:Stage0/SharnouCompiler.ps1") -join [Environment]::NewLine
 if($LASTEXITCODE -ne 0 -or [string]::IsNullOrEmpty($baselineText)){throw 'Unable to retrieve exact C2A baseline compiler source for EXE parity comparison.'}
 [IO.File]::WriteAllText($baselineCompiler,$baselineText,[Text.UTF8Encoding]::new($false))
 try{
  if(Test-Path $parityExe){Remove-Item $parityExe -Force}
  & $baselineCompiler -Source $paritySource -Output $parityExe
  if(-not $? -or -not(Test-Path $parityExe)){throw 'C2A baseline compiler failed to build the EXE import-parity fixture.'}
  $baselineExeHash=(Get-FileHash -LiteralPath $parityExe -Algorithm SHA256).Hash.ToLowerInvariant()
  Remove-Item $parityExe -Force
  & $compiler -Source $paritySource -Output $parityExe
  if(-not $? -or -not(Test-Path $parityExe)){throw 'C2B.1 compiler failed to build the default EXE import-parity fixture.'}
  $candidateExeHash=(Get-FileHash -LiteralPath $parityExe -Algorithm SHA256).Hash.ToLowerInvariant()
  & $verifier -Path $parityExe
  if(-not $?){throw 'Default EXE output failed PE verification after C2B.1.'}
  Record-Result 'Default EXE final bytes and import inventory are byte-identical to the exact C2A parent compiler' ($candidateExeHash -ceq $baselineExeHash) ("baseline=$baselineExeHash candidate=$candidateExeHash")
 }finally{
  if(Test-Path $baselineCompiler){Remove-Item $baselineCompiler -Force}
  foreach($p in @($parityExe,($parityExe+'.nc3b3a.json'),($parityExe+'.unwindinfo.bin'),($parityExe+'.unwindinfo.json'),($parityExe+'.unwind-linkmap.json'),($parityExe+'.native-seh-personality.json'))){if(Test-Path $p){Remove-Item $p -Force -ErrorAction SilentlyContinue}}
 }
 # Compiler admission and signature negatives; every rejected compile must leave no output image.
 Invoke-CompilerReject 'Reject C2B intrinsic when opt-in profile is disabled' "export fn Invalid(string left, string right) { return sh_seh_raise_test(); }" @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality') "Undefined function or standard-library intrinsic 'sh_seh_raise_test'."
 Invoke-CompilerReject 'Reject C2B switch without C1 personality enablement' $source @('-OutputKind','DynamicLibrary','-EnableNativeSehRaiseExceptionTest') '-EnableNativeSehRaiseExceptionTest requires -EnableNativeSehPersonality.'
 Invoke-CompilerReject 'Reject C2B profile for executable output' $source @('-OutputKind','Executable','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest') '-EnableNativeSehRaiseExceptionTest is supported only with -OutputKind DynamicLibrary.'
 Invoke-CompilerReject 'Reject C2B profile without the EHANDLER owner map' $source @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-UnwindScopeMapPath',$scopeMapPath) 'C2B requires an existing EHANDLER map before code generation.'
 $wrongScope=Join-Path $build 'wrong-scope-map.json'
 $nonzeroScope=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@(1)})}
 [IO.File]::WriteAllText($wrongScope,($nonzeroScope|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 $wrongMap=Join-Path $build 'wrong-handler-map.json'
 $wrong=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='NotTheC1Personality'})}
 [IO.File]::WriteAllText($wrongMap,($wrong|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 Invoke-CompilerReject 'Reject a non-C1 EHANDLER symbol for the C2B owner' $source @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-UnwindHandlerMapPath',$wrongMap,'-UnwindScopeMapPath',$scopeMapPath) 'C2B requires exactly one EHANDLER map entry targeting the C1 SharnouSehPersonality before code generation.'
 Invoke-CompilerReject 'Reject a nonzero-scope C2B diagnostic owner' $source @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-UnwindHandlerMapPath',$handlerMapPath,'-UnwindScopeMapPath',$wrongScope) 'C2B requires exactly one explicit zero-scope owner entry before code generation.'
 Invoke-CompilerReject 'Reject arguments to the zero-argument C2B intrinsic' "export fn PersonalityHandlerOwner(string left, string right) { return sh_seh_raise_test(1); }" @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-UnwindHandlerMapPath',$handlerMapPath,'-UnwindScopeMapPath',$scopeMapPath) "Function 'sh_seh_raise_test' expects 0 argument(s), but received 1."
 Invoke-CompilerReject 'Reject more than one inline RaiseException call in a single test DLL' "export fn PersonalityHandlerOwner(string left, string right) { return sh_seh_raise_test() + sh_seh_raise_test(); }" @('-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-UnwindHandlerMapPath',$handlerMapPath,'-UnwindScopeMapPath',$scopeMapPath) 'C2B permits exactly one Sharnou-generated RaiseException call per test DLL.'

 $evidence=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B.1';source_commit=$head;workflow_commit=$head;platform='Windows';architecture='AMD64';image_kind='DynamicLibrary'
  final_dll_sha256=$dllHash
  import_directory=[pscustomobject]@{rva=('0x{0:X8}' -f $layout.import_rva);size_bytes=$layout.import_size;descriptor_count=1;terminating_null_descriptor=$true;dll='KERNEL32.dll';symbol='RaiseException';hint=0;ilt_rva=('0x{0:X8}' -f ([UInt64]$layout.idata.rva+0xA0));iat_rva=('0x{0:X8}' -f $layout.iat_rva);iat_size_bytes=$layout.iat_size}
  owner=[pscustomobject]@{symbol='PersonalityHandlerOwner';begin_rva=('0x{0:X8}' -f $layout.owner_begin);end_rva=('0x{0:X8}' -f $layout.owner_end);handler_rva=('0x{0:X8}' -f $layout.handler_rva);handler_data_size_bytes=$layout.handler_data_size;scope_count=$layout.scope_count;frame_allocation_bytes=$layout.frame_allocation_bytes}
  call_site=[pscustomobject]@{rva=('0x{0:X8}' -f $layout.call_rva);offset=$layout.call_offset;bytes=$layout.call_bytes;instruction='FF 15 disp32';iat_rva=('0x{0:X8}' -f $layout.iat_rva);exception_code='0xE0530001';flags=1;argument_count=3;registers=@('RCX','RDX','R8D','R9');shadow_space_bytes=32;array_frame_displacement=$layout.array_displacement}
  frame_envelope=[pscustomobject]@{magic='0x32424853';version=1;size_bytes=32;generation_cookie=[UInt64]1128411697;frame_displacement=$layout.envelope_displacement;argument_array_bytes=24;tag='0x534841524E4F5531';argument_array_displacement=$layout.array_displacement;allocator_owned=$true;separate_nonoverlapping_slots=$true}
  capabilities=[pscustomobject]@{windows_loader_executed=$false;raise_exception_executed=$false;personality_entry_observed=$false;dispatcher_invocation_enabled=$false;native_dispatch_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false}
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed);assertions=$script:assertions.ToArray()
  result=$(if($script:failed -eq 0){'PASS_WINDOWS_C2B1_RAISEEXCEPTION_IMPORT_AND_CALLSITE'}else{'FAIL'})
 }
 [IO.File]::WriteAllText($reportPath,($evidence|ConvertTo-Json -Depth 14),[Text.UTF8Encoding]::new($false))
 Write-Host ("C2B.1 result: {0} ({1}/{2})" -f $evidence.result,$script:passed,($script:passed+$script:failed))
 if($script:failed -ne 0){throw 'C2B.1 failed one or more exact-head Windows assertions.'}
}catch{
 $failure=[pscustomobject]@{schema_version=1;milestone='NC.3B.4C.2B.1';source_commit=$head;workflow_commit=$head;result='FAIL';passed=$script:passed;failed=($script:failed+1);error=$_.Exception.Message;assertions=$script:assertions.ToArray()}
 [IO.File]::WriteAllText($reportPath,($failure|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
 throw
}
