[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$integrator=Join-Path $repoRoot 'Stage0\NC3B3CPeExceptionIntegrate.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C2B1'
$temp=Join-Path $build 'mutations'
$sourcePath=Join-Path $build 'RaiseExceptionOwner.shar'
$dllPath=Join-Path $build 'RaiseExceptionOwner.dll'
$defaultDllPath=Join-Path $build 'RaiseExceptionDefault.dll'
$handlerMapPath=Join-Path $build 'handler-map.json'
$scopeMapPath=Join-Path $build 'scope-map.json'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C2B.1 test is not bound to the exact workflow head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid exact source commit.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C2B.1 requires native 64-bit AMD64 Windows PowerShell.'}
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Read-U16([byte[]]$Bytes,[int]$Offset){
 if($Offset -lt 0 -or $Offset+2 -gt $Bytes.Length){throw "U16 read outside PE at $Offset"}
 return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32([byte[]]$Bytes,[int]$Offset){
 if($Offset -lt 0 -or $Offset+4 -gt $Bytes.Length){throw "U32 read outside PE at $Offset"}
 return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-U64([byte[]]$Bytes,[int]$Offset){
 if($Offset -lt 0 -or $Offset+8 -gt $Bytes.Length){throw "U64 read outside PE at $Offset"}
 return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)
}
function Get-Sha256([byte[]]$Bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
 finally{$sha.Dispose()}
}
function Convert-RvaToOffset([UInt32]$Rva,[UInt32]$Length,[object[]]$Sections,[int]$FileLength){
 foreach($section in $Sections){
  if([UInt64]$Rva -ge [UInt64]$section.rva -and ([UInt64]$Rva+[UInt64]$Length) -le ([UInt64]$section.rva+[UInt64]$section.raw_size)){
   $offset=[UInt64]$section.raw_pointer+([UInt64]$Rva-[UInt64]$section.rva)
   if($offset+[UInt64]$Length -gt [UInt64]$FileLength){throw 'RVA conversion escaped the file.'}
   return [int]$offset
  }
 }
 throw ('RVA 0x{0:X8} is not backed by section raw bytes.' -f $Rva)
}
function Invoke-Reject([string]$Name,[scriptblock]$Action,[string]$ExpectedFailure=''){
 $rejected=$false;$why=''
 try{& $Action|Out-Null}catch{$rejected=$true;$why=$_.Exception.Message}
 $valid=$rejected -and ([string]::IsNullOrEmpty($ExpectedFailure) -or $why.Contains($ExpectedFailure))
 if($rejected -and -not $valid){$why='Rejected for the wrong reason: '+$why}
 Record-Result $Name $valid $why
}
function Write-JsonNoBom([string]$Path,[object]$Value){
 [IO.File]::WriteAllText($Path,($Value|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
}
function Invoke-Compiler([string]$SourceFile,[string]$OutputFile,[ValidateSet('Executable','DynamicLibrary')][string]$OutputKind='DynamicLibrary',[switch]$EnableRaise,[switch]$EnablePersonality,[string]$HandlerPath='',[string]$stringScopePath=''){
 $compilerParameters=@{Source=$SourceFile;Output=$OutputFile;OutputKind=$OutputKind}
 if($EnablePersonality){$compilerParameters['EnableNativeSehPersonality']=$true}
 if($EnableRaise){$compilerParameters['EnableNativeSehRaiseExceptionTest']=$true}
 if($HandlerPath){$compilerParameters['UnwindHandlerMapPath']=$HandlerPath}
 if($stringScopePath){$compilerParameters['UnwindScopeMapPath']=$stringScopePath}
 & $compiler @compilerParameters
 if(-not $?){throw "Sharnou compiler rejected fixture $SourceFile"}
}
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 New-Item -ItemType Directory -Path $temp -Force|Out-Null
 if(-not(Test-Path -LiteralPath $compiler -PathType Leaf) -or -not(Test-Path -LiteralPath $verifier -PathType Leaf) -or -not(Test-Path -LiteralPath $integrator -PathType Leaf)){throw 'Required Sharnou compiler, integrator or PE verifier source is missing.'}
 $source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test();
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 $handlerMap=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
 $scopeMap=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
 Write-JsonNoBom $handlerMapPath $handlerMap
 Write-JsonNoBom $scopeMapPath $scopeMap

 # The supported profile emits one inline intrinsic in the same exported frame
 # that owns the C2A EHANDLER record. It is compiled, not executed by this gate.
 Invoke-Compiler -SourceFile $sourcePath -OutputFile $dllPath -EnableRaise -EnablePersonality -HandlerPath $handlerMapPath -stringScopePath $scopeMapPath
 $callsitePath=$dllPath+'.native-seh-raiseexception-callsite.json'
 $nativePath=$dllPath+'.native-seh-personality.json'
 $ledgerPath=$dllPath+'.nc3b3a.json'
 $unwindPath=$dllPath+'.unwindinfo.json'
 $linkPath=$dllPath+'.unwind-linkmap.json'
 $sidecarPath=$dllPath+'.unwindinfo.bin'
 foreach($p in @($dllPath,$callsitePath,$nativePath,$ledgerPath,$unwindPath,$linkPath,$sidecarPath)){
  if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required C2B.1 output is missing: $p"}
 }
 & $verifier -Path $dllPath -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport
 if(-not $?){throw 'Independent Sharnou PE verifier rejected the C2B.1 one-import DLL profile.'}
 $expectedExceptionCode=[UInt32]::Parse('E0530001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
 $pe=[IO.File]::ReadAllBytes($dllPath)
 $peOffset=[int](Read-U32 $pe 0x3C)
 if($pe[0] -ne 0x4D -or $pe[1] -ne 0x5A -or $pe[$peOffset] -ne 0x50 -or $pe[$peOffset+1] -ne 0x45){throw 'C2B.1 compiler output is not a valid raw PE image.'}
 $optional=$peOffset+24
 $sectionCount=[int](Read-U16 $pe ($peOffset+6))
 $optionalSize=[int](Read-U16 $pe ($peOffset+20))
 $sectionTable=$optional+$optionalSize
 $sections=@()
 for($i=0;$i -lt $sectionCount;$i++){
  $h=$sectionTable+($i*40)
  $sections+=,[pscustomobject]@{
   name=[Text.Encoding]::ASCII.GetString($pe,$h,8).Trim([char[]]@(0))
   virtual_size=(Read-U32 $pe ($h+8));rva=(Read-U32 $pe ($h+12))
   raw_size=(Read-U32 $pe ($h+16));raw_pointer=(Read-U32 $pe ($h+20))
   characteristics=(Read-U32 $pe ($h+36))
  }
 }
 $text=@($sections|Where-Object {$_.name -ceq '.text'})
 $idata=@($sections|Where-Object {$_.name -ceq '.idata'})
 $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})
 if($text.Count -ne 1 -or $idata.Count -ne 1 -or $pdata.Count -ne 1){throw 'C2B.1 final PE must contain unique .text, .idata and .pdata sections.'}
 $text=$text[0];$idata=$idata[0];$pdata=$pdata[0]
 $importRva=Read-U32 $pe ($optional+120)
 $importSize=Read-U32 $pe ($optional+124)
 $exceptionRva=Read-U32 $pe ($optional+136)
 $exceptionSize=Read-U32 $pe ($optional+140)
 $iatRva=Read-U32 $pe ($optional+208)
 $iatSize=Read-U32 $pe ($optional+212)
 $importOffset=Convert-RvaToOffset -Rva $importRva -Length $importSize -Sections $sections -FileLength $pe.Length
 $descriptorDll=Read-U32 $pe ($importOffset+12)
 $lookupRva=Read-U32 $pe $importOffset
 $firstThunk=Read-U32 $pe ($importOffset+16)
 $descriptorTimestamp=Read-U32 $pe ($importOffset+4)
 $descriptorForwarder=Read-U32 $pe ($importOffset+8)
 $nullDescriptorZero=$true
 for($i=20;$i -lt 40;$i++){if($pe[$importOffset+$i] -ne 0){$nullDescriptorZero=$false}}
 $dllOffset=Convert-RvaToOffset -Rva $descriptorDll -Length 13 -Sections $sections -FileLength $pe.Length
 $dllName=[Text.Encoding]::ASCII.GetString($pe,$dllOffset,12)
 $dllNameNull=$pe[$dllOffset+12] -eq 0
 $iltOffset=Convert-RvaToOffset -Rva $lookupRva -Length 16 -Sections $sections -FileLength $pe.Length
 $iatOffset=Convert-RvaToOffset -Rva $firstThunk -Length 16 -Sections $sections -FileLength $pe.Length
 $iltFirst=Read-U64 $pe $iltOffset;$iltNull=Read-U64 $pe ($iltOffset+8)
 $iatFirst=Read-U64 $pe $iatOffset;$iatNull=Read-U64 $pe ($iatOffset+8)
 $hintNameRva=[UInt32]$iltFirst
 $hintNameOffset=Convert-RvaToOffset -Rva $hintNameRva -Length 17 -Sections $sections -FileLength $pe.Length
 $hint=Read-U16 $pe $hintNameOffset
 $importName=[Text.Encoding]::ASCII.GetString($pe,$hintNameOffset+2,14)
 $importNameNull=$pe[$hintNameOffset+16] -eq 0
 $idataWritable=($idata.characteristics -band 0x80000000) -ne 0
 $idataExecutable=($idata.characteristics -band 0x20000000) -ne 0
 $idataExactFlags=([UInt32]$idata.characteristics -eq [UInt32]3221225536)
 $expectedDirs=($importRva -eq $idata.rva -and $importSize -eq 0x28 -and $iatRva -eq ($idata.rva+0x80) -and $iatSize -eq 0x10)
 $expectedDescriptor=($lookupRva -eq ($idata.rva+0xA0) -and $descriptorDll -eq ($idata.rva+0x40) -and $firstThunk -eq ($idata.rva+0x80) -and $descriptorTimestamp -eq 0 -and $descriptorForwarder -eq 0 -and $nullDescriptorZero)
 $expectedThunk=($iltFirst -eq ($idata.rva+0x60) -and $iltNull -eq 0 -and $iatFirst -eq ($idata.rva+0x60) -and $iatNull -eq 0 -and $hint -eq 0 -and $importName -ceq 'RaiseException' -and $importNameNull)
 Record-Result 'Final raw PE import and IAT directories are exact and bounded' ($expectedDirs -and $idata.virtual_size -eq 0x200 -and $idata.raw_size -eq 0x200)
 Record-Result 'Final raw PE has one KERNEL32.dll descriptor and a fully zero null descriptor' ($expectedDescriptor -and $dllName -ceq 'KERNEL32.dll' -and $dllNameNull)
 Record-Result 'Final raw PE ILT and IAT each contain only RaiseException and a null terminator' ($expectedThunk)
 Record-Result '.idata has exact read/write initialized-data flags and remains non-executable' ($idataWritable -and -not $idataExecutable -and $idataExactFlags)

 # Validate unused .idata bytes independently: only descriptors, DLL/API names, ILT and IAT may be nonzero.
 $occupied=@(
  [pscustomobject]@{Start=0x00;End=0x28},
  [pscustomobject]@{Start=0x40;End=0x4D},
  [pscustomobject]@{Start=0x60;End=0x71},
  [pscustomobject]@{Start=0x80;End=0x90},
  [pscustomobject]@{Start=0xA0;End=0xB0}
 )
 $idataOffset=[int]$idata.raw_pointer;$unexpectedIdata=$false
 for($i=0;$i -lt [int]$idata.raw_size;$i++){
  $used=$false;foreach($r in $occupied){if($i -ge $r.Start -and $i -lt $r.End){$used=$true;break}}
  if(-not $used -and $pe[$idataOffset+$i] -ne 0){$unexpectedIdata=$true;break}
 }
 Record-Result 'All unassigned .idata bytes are zero' (-not $unexpectedIdata)

 $callsite=Get-Content -LiteralPath $callsitePath -Raw|ConvertFrom-Json
 $native=Get-Content -LiteralPath $nativePath -Raw|ConvertFrom-Json
 $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
 $unwind=Get-Content -LiteralPath $unwindPath -Raw|ConvertFrom-Json
 $link=Get-Content -LiteralPath $linkPath -Raw|ConvertFrom-Json
 $owner=@($ledger.functions|Where-Object {$_.function_id -ceq $callsite.owner_function_id -and $_.symbol -ceq 'PersonalityHandlerOwner'})
 $linkedOwner=@($link.functions|Where-Object {$_.function_id -ceq $callsite.owner_function_id})
 if($owner.Count -ne 1 -or $linkedOwner.Count -ne 1){throw 'C2B.1 callsite owner is not uniquely present in ownership ledger and final PE link map.'}
 $callOffset=[int]$callsite.callsite_code_offset
 $callRva=[UInt32]($text.rva+$callOffset)
 $callFileOffset=Convert-RvaToOffset -Rva $callRva -Length 12 -Sections $sections -FileLength $pe.Length
 $callBytes=[byte[]]$pe[$callFileOffset..($callFileOffset+11)]
 $callInstructionBytes=[byte[]]$pe[$callFileOffset..($callFileOffset+5)]
 $callInstructionHex=([BitConverter]::ToString($callInstructionBytes)).Replace('-','').ToLowerInvariant()
 $displacement=[BitConverter]::ToInt32($callBytes,2)
 $callTarget=[UInt64]([long]$callRva+6+[long]$displacement)
 $callsiteContained=($callOffset -ge [int]$owner[0].code_start_offset -and ($callOffset+6) -le [int]$owner[0].code_end_offset)

 # Reconstruct the compiler's complete pre-call byte stream. This checks the raw
 # machine code for every argument register, frame-local envelope/vector and shadow area.
 $expectedPrefix=[Collections.Generic.List[byte]]::new()
 $envelopePosition=[int]$callsite.envelope_frame_offset
 $argumentsPosition=[int]$callsite.argument_vector_frame_offset
 $generationCookie=[UInt64]::Parse('C2B1000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
 $abiTag=[UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
 foreach($store in @(
  [pscustomobject]@{slot=$envelopePosition;value=[UInt32]0x564E4553},
  [pscustomobject]@{slot=($envelopePosition+4);value=[UInt32]0x00180001},
  [pscustomobject]@{slot=($envelopePosition+8);value=[UInt32]24},
  [pscustomobject]@{slot=($envelopePosition+12);value=[UInt32]0}
 )){
  $expectedPrefix.AddRange([byte[]]@(0xC7,0x85))
  $expectedPrefix.AddRange([BitConverter]::GetBytes([int32]($store.slot-0xF0)))
  $expectedPrefix.AddRange([BitConverter]::GetBytes([UInt32]$store.value))
 }
 foreach($store64 in @(
  [pscustomobject]@{slot=($envelopePosition+16);value=$generationCookie},
  [pscustomobject]@{slot=$argumentsPosition;value=$abiTag}
 )){
  $expectedPrefix.AddRange([byte[]]@(0x48,0xB8))
  $expectedPrefix.AddRange([BitConverter]::GetBytes([UInt64]$store64.value))
  $expectedPrefix.AddRange([byte[]]@(0x48,0x89,0x85))
  $expectedPrefix.AddRange([BitConverter]::GetBytes([int32]($store64.slot-0xF0)))
 }
 $expectedPrefix.AddRange([byte[]]@(0x48,0x8D,0x85))
 $expectedPrefix.AddRange([BitConverter]::GetBytes([int32]($envelopePosition-0xF0)))
 $expectedPrefix.AddRange([byte[]]@(0x48,0x89,0x85))
 $expectedPrefix.AddRange([BitConverter]::GetBytes([int32](($argumentsPosition+8)-0xF0)))
 $expectedPrefix.AddRange([byte[]]@(0x48,0xB8))
 $expectedPrefix.AddRange([BitConverter]::GetBytes([UInt64]$generationCookie))
 $expectedPrefix.AddRange([byte[]]@(0x48,0x89,0x85))
 $expectedPrefix.AddRange([BitConverter]::GetBytes([int32](($argumentsPosition+16)-0xF0)))
 $expectedPrefix.AddRange([byte[]]@(0xB9,0x01,0x00,0x53,0xE0))
 $expectedPrefix.AddRange([byte[]]@(0xBA,0x01,0x00,0x00,0x00))
 $expectedPrefix.AddRange([byte[]]@(0x41,0xB8,0x03,0x00,0x00,0x00))
 $expectedPrefix.AddRange([byte[]]@(0x4C,0x8D,0x8D))
 $expectedPrefix.AddRange([BitConverter]::GetBytes([int32]($argumentsPosition-0xF0)))
 $expectedPrefix.AddRange([byte[]]@(0x48,0x83,0xEC,0x20))
 $prefixFileOffset=$callFileOffset-$expectedPrefix.Count
 $expectedPrefixMatches=$prefixFileOffset -ge [int]$text.raw_pointer
 if($expectedPrefixMatches){
  for($i=0;$i -lt $expectedPrefix.Count;$i++){
   if($pe[$prefixFileOffset+$i] -ne $expectedPrefix[$i]){$expectedPrefixMatches=$false;break}
  }
 }
 $shadowAfter=($pe[$callFileOffset+6] -eq 0x48 -and $pe[$callFileOffset+7] -eq 0x83 -and $pe[$callFileOffset+8] -eq 0xC4 -and $pe[$callFileOffset+9] -eq 0x20)
 $postCall=$pe[$callFileOffset+10] -eq 0x31 -and $pe[$callFileOffset+11] -eq 0xC0
 $callAlignment=(([int]$owner[0].total_stack_delta_bytes % 16) -eq 8)
 Record-Result 'FF 15 disp32 callsite is inside mapped EHANDLER owner range and resolves to its IAT slot' ($callsiteContained -and $callInstructionHex.Substring(0,4) -ceq 'ff15' -and $callTarget -eq $iatRva -and $callsite.callsite_rva -eq $callRva -and $callsite.callsite_bytes_hex -ceq $callInstructionHex)
 Record-Result 'Raw .text proves ECX/EDX/R8D/R9 setup, frame-local envelope/vector, shadow and alignment' ($expectedPrefixMatches -and $callAlignment -and $shadowAfter -and $postCall -and $callsite.caller_shadow_space_bytes -eq 32 -and $callsite.callsite_stack_alignment_bytes -eq 16)

 # Parse final .pdata/.xdata rather than trusting the integrator's sidecar claim.
 $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})
 if($xdata.Count -ne 1 -or $exceptionSize -le 0 -or ($exceptionSize%12)-ne 0){throw 'C2B.1 final PE has no canonical .pdata/.xdata runtime-function directory.'}
 $pdataOffset=Convert-RvaToOffset -Rva ([UInt32]$exceptionRva) -Length ([UInt32]$exceptionSize) -Sections $sections -FileLength $pe.Length
 $ownerRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_start_offset)
 $ownerEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_end_offset)
 $personality=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 if($personality.Count -ne 1){throw 'C2B.1 personality manifest does not contain exactly one C1 leaf.'}
 $personalityRva=[UInt32]$personality[0].rva
 $personalityEnd=[UInt32]($personalityRva+[UInt32]$personality[0].size_bytes)
 $foundOwner=$false;$personalityHasRuntimeFunction=$false;$ownerUnwindRva=[UInt32]0
 for($i=0;$i -lt [int]($exceptionSize/12);$i++){
  $row=$pdataOffset+($i*12)
  $begin=Read-U32 $pe $row;$end=Read-U32 $pe ($row+4);$unwindRva=Read-U32 $pe ($row+8)
  if($begin -eq $ownerRva -and $end -eq $ownerEndRva){$foundOwner=$true;$ownerUnwindRva=$unwindRva}
  if($personalityRva -lt $end -and $begin -lt $personalityEnd){$personalityHasRuntimeFunction=$true}
 }
 if(-not $foundOwner){throw 'C2B.1 raw .pdata lacks the exact mapped owner RUNTIME_FUNCTION.'}
 $unwindOffset=Convert-RvaToOffset -Rva $ownerUnwindRva -Length 4 -Sections $sections -FileLength $pe.Length
 $unwindCodeCount=[int]$pe[$unwindOffset+2]
 $handlerOffset=4+2*($unwindCodeCount+($unwindCodeCount%2))
 $rawHandlerFlags=[int]($pe[$unwindOffset] -shr 3)
 $rawHandlerRva=Read-U32 $pe ($unwindOffset+$handlerOffset)
 $handlerDataOffset=$unwindOffset+$handlerOffset+4
 $handlerDataMagic=Read-U32 $pe $handlerDataOffset
 $handlerDataVersion=Read-U16 $pe ($handlerDataOffset+4)
 $handlerDataHeaderSize=Read-U16 $pe ($handlerDataOffset+6)
 $handlerDataTotalSize=Read-U32 $pe ($handlerDataOffset+8)
 $handlerScopeCount=Read-U32 $pe ($handlerDataOffset+12)
 Record-Result 'Raw .pdata/.xdata contain the exact owner EHANDLER, C1 HandlerRVA and zero-scope SHAR_EH_DATA_V1' ($foundOwner -and -not $personalityHasRuntimeFunction -and ($rawHandlerFlags -band 1) -ne 0 -and $rawHandlerRva -eq $personalityRva -and $rawHandlerRva -eq [UInt32]$linkedOwner[0].handler_rva -and $handlerDataMagic -eq 0x48454853 -and $handlerDataVersion -eq 1 -and $handlerDataHeaderSize -eq 32 -and $handlerDataTotalSize -eq 32 -and $handlerScopeCount -eq 0)
 Record-Result 'C2A HandlerRVA remains linked and dispatch remains disabled' ($linkedOwner[0].handler_symbol -ceq 'SharnouSehPersonality' -and [UInt32]$linkedOwner[0].handler_rva -gt 0 -and $callsite.handler_rva -eq $linkedOwner[0].handler_rva -and $callsite.handler_symbol -ceq 'SharnouSehPersonality' -and $exceptionRva -eq $pdata.rva -and $unwind.native_dispatch_enabled -eq $false -and $link.native_dispatch_enabled -eq $false)
 Record-Result 'Callsite evidence is source/head/image bound and dispatch remains disabled' ($callsite.source_commit -ceq $head -and $callsite.workflow_commit -ceq $head -and $ledger.source_commit -ceq $head -and $native.source_commit -ceq $head -and $callsite.final_pe_sha256 -ceq (Get-Sha256 $pe) -and -not $callsite.handler_entry_observed -and -not $callsite.dispatcher_invocation_enabled -and -not $callsite.native_dispatch_enabled -and -not $callsite.catch_transfer_enabled -and -not $callsite.cleanup_execution_enabled -and -not $callsite.cpuid_executed -and -not $callsite.xgetbv_executed)

 # Mutations must be rejected by the independent raw-PE verifier.
 $mutDll=Join-Path $temp 'extra-import-dll-name.dll';$mutBytes=[byte[]]$pe.Clone();$mutBytes[$idataOffset+0x40]=0x58;[IO.File]::WriteAllBytes($mutDll,$mutBytes)
 Invoke-Reject 'Verifier rejects an altered KERNEL32 DLL identity' {& $verifier -Path $mutDll -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport} 'exactly KERNEL32.dll'
 $mutIlt=Join-Path $temp 'extra-import-ilt.dll';$mutBytes=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$mutBytes,$idataOffset+0xA8,8);[IO.File]::WriteAllBytes($mutIlt,$mutBytes)
 Invoke-Reject 'Verifier rejects a second non-null ILT entry' {& $verifier -Path $mutIlt -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport} 'exactly one named thunk'
 $mutIat=Join-Path $temp 'extra-import-iat.dll';$mutBytes=[byte[]]$pe.Clone();[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]($idata.rva+0x60)),0,$mutBytes,$idataOffset+0x88,8);[IO.File]::WriteAllBytes($mutIat,$mutBytes)
 Invoke-Reject 'Verifier rejects a second non-null IAT entry' {& $verifier -Path $mutIat -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport} 'exactly one named thunk'
 $mutName=Join-Path $temp 'altered-api-name.dll';$mutBytes=[byte[]]$pe.Clone();$mutBytes[$hintNameOffset+2]=0x58;[IO.File]::WriteAllBytes($mutName,$mutBytes)
 Invoke-Reject 'Verifier rejects a changed imported API name' {& $verifier -Path $mutName -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport} 'exactly RaiseException'

 # The legacy/default DLL profile must continue to carry no imports and a zero-filled .idata.
 $defaultSource=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_string_equal(left, right);
}
'@
 $defaultSourcePath=Join-Path $build 'RaiseExceptionDefault.shar'
 [IO.File]::WriteAllText($defaultSourcePath,$defaultSource,[Text.UTF8Encoding]::new($false))
 Invoke-Compiler -SourceFile $defaultSourcePath -OutputFile $defaultDllPath
 & $verifier -Path $defaultDllPath -ImageKind DynamicLibrary
 if(-not $?){throw 'Default no-import DLL was rejected by the strict verifier.'}
 $defaultBytes=[IO.File]::ReadAllBytes($defaultDllPath)
 $defaultPe=[int](Read-U32 $defaultBytes 0x3C);$defaultOpt=$defaultPe+24
 $defaultSectionTable=$defaultOpt+[int](Read-U16 $defaultBytes ($defaultPe+20))
 $defaultIdata=$null
 for($i=0;$i -lt [int](Read-U16 $defaultBytes ($defaultPe+6));$i++){
  $h=$defaultSectionTable+($i*40)
  if([Text.Encoding]::ASCII.GetString($defaultBytes,$h,8).Trim([char[]]@(0)) -ceq '.idata'){$defaultIdata=[pscustomobject]@{raw_pointer=(Read-U32 $defaultBytes ($h+20));raw_size=(Read-U32 $defaultBytes ($h+16))}}
 }
 $defaultZero=$true
 if($null -eq $defaultIdata){throw 'Default DynamicLibrary has no .idata section.'}
 for($i=0;$i -lt [int]$defaultIdata.raw_size;$i++){if($defaultBytes[[int]$defaultIdata.raw_pointer+$i] -ne 0){$defaultZero=$false;break}}
 Record-Result 'Default DynamicLibrary retains zero import/IAT directories and zero .idata' ((Read-U32 $defaultBytes ($defaultOpt+120)) -eq 0 -and (Read-U32 $defaultBytes ($defaultOpt+124)) -eq 0 -and (Read-U32 $defaultBytes ($defaultOpt+208)) -eq 0 -and (Read-U32 $defaultBytes ($defaultOpt+212)) -eq 0 -and $defaultZero)

 # Fail closed: only explicit profile, mapped EHANDLER owner, and one intrinsic call.
 Invoke-Reject 'C2B.1 opt-in rejects a missing personality flag' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'missing-personality.dll') -EnableRaise -HandlerPath $handlerMapPath -stringScopePath $scopeMapPath
 } 'requires -EnableNativeSehPersonality'
 Invoke-Reject 'C2B.1 opt-in rejects an Executable output kind' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'wrong-kind.exe') -OutputKind Executable -EnablePersonality -EnableRaise -HandlerPath $handlerMapPath -stringScopePath $scopeMapPath
 } 'restricted to -OutputKind DynamicLibrary'
 Invoke-Reject 'C2B.1 opt-in rejects a missing handler map' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'missing-handler-map.dll') -EnableRaise -EnablePersonality -stringScopePath $scopeMapPath
 } 'requires an existing -UnwindHandlerMapPath'
 Invoke-Reject 'C2B.1 opt-in rejects a missing scope map' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'missing-scope-map.dll') -EnableRaise -EnablePersonality -HandlerPath $handlerMapPath
 } 'requires an existing -UnwindScopeMapPath'
 Invoke-Reject 'Ordinary no-import DLL cannot call the hidden test intrinsic' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'hidden-intrinsic.dll')
 } "Undefined function or standard-library intrinsic 'sh_seh_raise_test'."
 $badMap=$handlerMap|ConvertTo-Json -Depth 8|ConvertFrom-Json
 $badMap.handlers[0].handler_symbol='SharnouSehAbiProbe'
 $badHandlerPath=Join-Path $temp 'wrong-handler-map.json';Write-JsonNoBom $badHandlerPath $badMap
 Invoke-Reject 'C2B.1 rejects an EHANDLER map that targets a non-personality export' {
  Invoke-Compiler -SourceFile $sourcePath -OutputFile (Join-Path $temp 'wrong-handler-target.dll') -EnableRaise -EnablePersonality -HandlerPath $badHandlerPath -stringScopePath $scopeMapPath
 } 'must target the approved SharnouSehPersonality leaf'
 $twoCallSource=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test() + sh_seh_raise_test();
}
'@
 $twoCallPath=Join-Path $temp 'two-calls.shar';[IO.File]::WriteAllText($twoCallPath,$twoCallSource,[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'C2B.1 rejects multiple RaiseException intrinsic callsites' {
  Invoke-Compiler -SourceFile $twoCallPath -OutputFile (Join-Path $temp 'two-calls.dll') -EnableRaise -EnablePersonality -HandlerPath $handlerMapPath -stringScopePath $scopeMapPath
 } 'exactly one sh_seh_raise_test() call'
 $outsideSource=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_string_equal(left, right);
}
export fn OtherOwner(string left, string right) {
    return sh_seh_raise_test();
}
'@
 $outsidePath=Join-Path $temp 'outside-owner.shar';[IO.File]::WriteAllText($outsidePath,$outsideSource,[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'C2B.1 rejects a RaiseException call outside the mapped owner frame' {
  Invoke-Compiler -SourceFile $outsidePath -OutputFile (Join-Path $temp 'outside-owner.dll') -EnableRaise -EnablePersonality -HandlerPath $handlerMapPath -stringScopePath $scopeMapPath
 } 'permitted only inside the mapped EHANDLER owner'

 $report=[pscustomobject][ordered]@{
  schema_version=1;milestone='NC.3B.4C.2B.1';source_commit=$head;workflow_commit=$head
  platform=$env:RUNNER_OS;architecture=$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=@($script:assertions.ToArray())
  owner_symbol='PersonalityHandlerOwner';handler_symbol='SharnouSehPersonality';handler_rva=[UInt32]$callsite.handler_rva
  callsite_rva=$callRva;callsite_code_offset=$callOffset;callsite_bytes_hex=$callsite.callsite_bytes_hex
  exception_code='0xE0530001';exception_flags='EXCEPTION_NONCONTINUABLE';exception_parameter_count=3
  abi_tag_hex='534841524E4F5531';generation_cookie_hex='C2B1000000000001'
  imported_dll='KERNEL32.dll';imported_symbol='RaiseException';import_directory_size_bytes=40;iat_directory_size_bytes=16
  default_dynamic_library_no_import_profile_verified=$true
  final_pe_sha256=(Get-Sha256 $pe)
  handler_entry_observed=$false;dispatcher_invocation_enabled=$false;native_dispatch_enabled=$false
  catch_transfer_enabled=$false;cleanup_execution_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0){'PASS_C2B1_RAISEEXCEPTION_IMPORT_EMITTER'}else{'FAIL_C2B1_RAISEEXCEPTION_IMPORT_EMITTER'}
 }
 $reportPath=Join-Path $build 'c2b1-raiseexception-emitter-evidence.json'
 Write-JsonNoBom $reportPath $report
 Write-Host ("C2B.1 RaiseException import emitter: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
 Write-Host "Evidence: $reportPath"
 if($script:failed -ne 0){throw 'C2B.1 RaiseException import/emitter qualification failed.'}
} finally {
 if(Test-Path -LiteralPath $temp -PathType Container){Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
}
