[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$encoder=Join-Path $repoRoot 'Stage0\NC3B3BUnwindEncoder.ps1'
$integrator=Join-Path $repoRoot 'Stage0\NC3B3CPeExceptionIntegrate.ps1'
$peVerifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\NC3B\SEH4C2A'
$sourcePath=Join-Path $build 'PersonalityHandlerOwner.shar'
$dllPath=Join-Path $build 'PersonalityHandlerOwner.dll'
$handlerMapPath=Join-Path $build 'handler-map.json'
$scopeMapPath=Join-Path $build 'scope-map.json'
$nativeManifestPath=$dllPath+'.native-seh-personality.json'
$ledgerPath=$dllPath+'.nc3b3a.json'
$unwindManifestPath=$dllPath+'.unwindinfo.json'
$sidecarPath=$dllPath+'.unwindinfo.bin'
$linkMapPath=$dllPath+'.unwind-linkmap.json'
$pristineDllPath=Join-Path $build 'PersonalityHandlerOwner-Pristine.dll'
$pristineNativeManifestPath=$pristineDllPath+'.native-seh-personality.json'
$pristineLedgerPath=$pristineDllPath+'.nc3b3a.json'
$pristineUnwindManifestPath=$pristineDllPath+'.unwindinfo.json'
$pristineSidecarPath=$pristineDllPath+'.unwindinfo.bin'
$pristineLinkMapPath=$pristineDllPath+'.unwind-linkmap.json'
$head=(git -C $repoRoot rev-parse HEAD).Trim()
$temp=$null
if($env:SHARNOU_EXACT_HEAD_SHA -and $head -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C2A test is not bound to the exact workflow head.'}
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid exact source commit.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'C2A requires native 64-bit AMD64 Windows PowerShell.'}
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
 $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
 if($Success){$script:passed++;Write-Host "PASS: $Name"}else{$script:failed++;Write-Host "FAIL: $Name — $Detail"}
}
function Get-Sha256([byte[]]$Bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
 finally{$sha.Dispose()}
}
function Read-U16([byte[]]$Bytes,[int]$Offset){
 if($Offset -lt 0 -or $Offset+2 -gt $Bytes.Length){throw "U16 read outside PE at $Offset"}
 return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32([byte[]]$Bytes,[int]$Offset){
 if($Offset -lt 0 -or $Offset+4 -gt $Bytes.Length){throw "U32 read outside PE at $Offset"}
 return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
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
try{
 New-Item -ItemType Directory -Path $build -Force|Out-Null
 if(-not(Test-Path -LiteralPath $compiler -PathType Leaf) -or -not(Test-Path -LiteralPath $encoder -PathType Leaf)){throw 'Required Sharnou compiler/encoder source is missing.'}
 $source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    let equal = sh_string_equal(left, right);
    return equal + 1;
}
'@
 [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
 $handlerMap=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
 $scopeMap=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
 [IO.File]::WriteAllText($handlerMapPath,($handlerMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText($scopeMapPath,($scopeMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
 if(-not $?){throw 'Compiler did not complete the C2A personality HandlerRVA fixture.'}
 foreach($path in @($dllPath,$nativeManifestPath,$ledgerPath,$unwindManifestPath,$sidecarPath,$linkMapPath)){
  if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required compiler output missing: $path"}
 }

 # Build an equivalent pristine PE so integrator mutation tests reach the leaf-validation
 # code path instead of being rejected by the "already integrated" section-count guard.
 & $compiler -Source $sourcePath -Output $pristineDllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality
 if(-not $?){throw 'Compiler did not complete the pristine C2A personality image.'}
 foreach($requiredPath in @($pristineDllPath,$pristineNativeManifestPath,$pristineLedgerPath)){
  if(-not(Test-Path -LiteralPath $requiredPath -PathType Leaf)){throw "Required pristine compiler output missing: $requiredPath"}
 }
 $pristineNative=Get-Content -LiteralPath $pristineNativeManifestPath -Raw|ConvertFrom-Json
 $pristineLedger=Get-Content -LiteralPath $pristineLedgerPath -Raw|ConvertFrom-Json
 $originalNative=Get-Content -LiteralPath $nativeManifestPath -Raw|ConvertFrom-Json
 if($pristineNative.text_sha256 -cne $pristineLedger.text_sha256 -or $pristineNative.text_sha256 -cne $originalNative.text_sha256 -or $pristineLedger.source_commit -cne $head){throw 'Pristine and handler-enabled DLLs do not share the same exact source/.text identity.'}
 # Compiler finalization adds a Flags-0 .pdata/.xdata pair even when no HandlerMap is supplied.
 # Reconstruct the documented five-section linked image by validating and stripping only those
 # two final sections, then clear the Exception Directory and restore PE section accounting.
 $pristineBytes=[IO.File]::ReadAllBytes($pristineDllPath)
 $pristinePeOffset=[int](Read-U32 -Bytes $pristineBytes -Offset 0x3C)
 $pristineOptional=$pristinePeOffset+24
 $pristineSectionCount=[int](Read-U16 -Bytes $pristineBytes -Offset ($pristinePeOffset+6))
 $pristineOptionalSize=[int](Read-U16 -Bytes $pristineBytes -Offset ($pristinePeOffset+20))
 $pristineSectionTable=$pristineOptional+$pristineOptionalSize
 if($pristineSectionCount -ne 7){throw "C2A pristine-strip expects compiler's exact 7-section integrated PE; found $pristineSectionCount"}
 $pristineSections=@()
 for($i=0;$i -lt $pristineSectionCount;$i++){
  $h=$pristineSectionTable+($i*40)
  $pristineSections+=,[pscustomobject]@{
   header=$h;name=[Text.Encoding]::ASCII.GetString($pristineBytes,$h,8).Trim([char[]]@(0))
   virtual_size=(Read-U32 -Bytes $pristineBytes -Offset ($h+8))
   rva=(Read-U32 -Bytes $pristineBytes -Offset ($h+12))
   raw_size=(Read-U32 -Bytes $pristineBytes -Offset ($h+16))
   raw_pointer=(Read-U32 -Bytes $pristineBytes -Offset ($h+20))
  }
 }
 $expectedSectionOrder=@('.text','.rdata','.idata','.reloc','.edata','.pdata','.xdata')
 for($i=0;$i -lt 7;$i++){if($pristineSections[$i].name -cne $expectedSectionOrder[$i]){throw "C2A pristine-strip rejected section order at $i."}}
 $pristineOriginalSections=@($pristineSections[0..4])
 $pristineRawEnd=[UInt64]$pristineOriginalSections[4].raw_pointer+[UInt64]$pristineOriginalSections[4].raw_size
 if($pristineRawEnd -gt [UInt64]$pristineBytes.Length -or $pristineRawEnd -gt [UInt64]$pristineSections[5].raw_pointer){throw 'C2A pristine-strip found overlapping or out-of-file appended .pdata.'}
 $sectionAlignment=[UInt64](Read-U32 -Bytes $pristineBytes -Offset ($pristineOptional+32))
 if($sectionAlignment -ne 0x1000){throw 'C2A pristine-strip requires the expected 0x1000 PE section alignment.'}
 $highestVirtualEnd=[UInt64]0;$initializedRawBytes=[UInt64]0
 foreach($section in $pristineOriginalSections){
  $end=[UInt64]$section.rva+[UInt64]$section.virtual_size
  if($end -gt $highestVirtualEnd){$highestVirtualEnd=$end}
  if($section.name -cne '.text'){$initializedRawBytes += [UInt64]$section.raw_size}
 }
 $restoredSizeOfImage=[UInt64]([Math]::Ceiling([double]$highestVirtualEnd/[double]$sectionAlignment)*[double]$sectionAlignment)
 $restoredInit=[UInt32]$initializedRawBytes
 [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]5),0,$pristineBytes,$pristinePeOffset+6,2)
 [Buffer]::BlockCopy([BitConverter]::GetBytes($restoredInit),0,$pristineBytes,$pristineOptional+8,4)
 [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$restoredSizeOfImage),0,$pristineBytes,$pristineOptional+56,4)
 [Buffer]::BlockCopy([byte[]]::new(8),0,$pristineBytes,$pristineOptional+112+24,8)
 [Array]::Clear($pristineBytes,$pristineSectionTable+(5*40),80)
 [Array]::Resize([ref]$pristineBytes,[int]$pristineRawEnd)
 [IO.File]::WriteAllBytes($pristineDllPath,$pristineBytes)
 & $encoder -ImagePath $pristineDllPath -LedgerPath $pristineLedgerPath -BinaryOutputPath $pristineSidecarPath -ManifestOutputPath $pristineUnwindManifestPath -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $pristineNativeManifestPath
  $pristineUnwind=Get-Content -LiteralPath $pristineUnwindManifestPath -Raw|ConvertFrom-Json
 if(-not $? -or -not(Test-Path -LiteralPath $pristineSidecarPath -PathType Leaf) -or -not(Test-Path -LiteralPath $pristineUnwindManifestPath -PathType Leaf)){throw 'Standalone C2A unwind encoder did not produce sidecars for the pristine PE.'}
 & $integrator -ImagePath $pristineDllPath -LedgerPath $pristineLedgerPath -UnwindBinaryPath $pristineSidecarPath -UnwindManifestPath $pristineUnwindManifestPath -LinkMapOutputPath $pristineLinkMapPath -ExpectedHeadSha $head -NativePersonalityManifestPath $pristineNativeManifestPath
 if(-not $? -or -not(Test-Path -LiteralPath $pristineLinkMapPath -PathType Leaf)){throw 'Standalone C2A PE integration failed for the pristine image.'}
 $manualLink=Get-Content -LiteralPath $pristineLinkMapPath -Raw|ConvertFrom-Json
  Record-Result 'Final PE integrator accepts a pristine image and exact manifest-bound personality leaf' ($manualLink.pe_sha256 -match '^[a-f0-9]{64}$' -and $manualLink.native_dispatch_enabled -eq $false -and $manualLink.exception_directory.record_count -ge 1)
  & $peVerifier -Path $pristineDllPath -ImageKind DynamicLibrary
  if(-not $?){throw 'Independent Sharnou PE verification rejected the separately integrated C2A image.'}
  $native=Get-Content -LiteralPath $nativeManifestPath -Raw|ConvertFrom-Json
 $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
 $unwind=Get-Content -LiteralPath $unwindManifestPath -Raw|ConvertFrom-Json
 $link=Get-Content -LiteralPath $linkMapPath -Raw|ConvertFrom-Json
 $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 $leaf=@($ledger.leaf_ranges|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 $nativeEntry=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 $record=@($unwind.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 $linkEntry=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 Record-Result 'C2A native personality manifest is exact-head AMD64 DynamicLibrary v1' ($native.schema_version -eq 1 -and $native.profile_id -ceq 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1' -and $native.source_commit -ceq $head -and $native.image_kind -ceq 'DynamicLibrary' -and $native.machine -ceq 'AMD64' -and $native.pointer_width_bits -eq 64 -and $native.calling_convention -ceq 'Windows-x64' -and $native.text_sha256 -ceq $ledger.text_sha256 -and $native.text_size_bytes -eq $ledger.text_size_bytes)
 Record-Result 'C1 personality is uniquely owned as a true native leaf, not a function' ($owner.Count -eq 1 -and $leaf.Count -eq 1 -and $nativeEntry.Count -eq 1 -and $leaf[0].kind -ceq 'native_seh_personality_leaf' -and @($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'}).Count -eq 0)
 if($nativeEntry.Count -ne 1 -or $leaf.Count -ne 1 -or $record.Count -ne 1 -or $linkEntry.Count -ne 1){throw 'C2A source/manifest/HandlerData records are not unique.'}
 $leafStart=[int]$leaf[0].code_start_offset;$leafEnd=[int]$leaf[0].code_end_offset
 $expectedLeafHex='b801000000c3'
 Record-Result 'Native personality bytes are exactly MOV EAX,1; RET' ($nativeEntry[0].bytes_hex -ceq $expectedLeafHex -and $nativeEntry[0].size_bytes -eq 6 -and $nativeEntry[0].sha256 -ceq (Get-Sha256 -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3))) -and $leafEnd-$leafStart -eq 6)
 Record-Result 'EHANDLER owner map targets only the approved personality leaf' ($record[0].handler_flags -eq 1 -and $record[0].handler_symbol -ceq 'SharnouSehPersonality' -and $record[0].handler_rva -eq $nativeEntry[0].rva -and $linkEntry[0].handler_symbol -ceq 'SharnouSehPersonality' -and $linkEntry[0].handler_rva -eq $nativeEntry[0].rva)
 Record-Result 'C2A zero-scope SHAR_EH_DATA_V1 is exactly 32 bytes' ($record[0].handler_data_size_bytes -eq 32 -and $record[0].handler_scope_count -eq 0 -and $record[0].handler_data_hex.Length -eq 64)
 Record-Result 'C2A keeps dispatcher, filter, catch and cleanup capability disabled' (-not [bool]$native.dispatcher_invocation_enabled -and -not [bool]$native.native_dispatch_enabled -and -not [bool]$native.filters_enabled -and -not [bool]$native.catch_transfer_enabled -and -not [bool]$native.cleanup_execution_enabled -and -not [bool]$unwind.native_dispatch_enabled -and -not [bool]$link.native_dispatch_enabled)
 & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
 if(-not $?){throw 'Independent Sharnou PE verification rejected C2A image.'}
 
 # Parse final PE bytes independently: prove owner .pdata, HandlerRVA, exact HandlerData
 # and that the six-byte personality leaf remains outside every RUNTIME_FUNCTION.
 $pe=[IO.File]::ReadAllBytes($dllPath)
 if($pe.Length -lt 0x200 -or $pe[0] -ne 0x4D -or $pe[1] -ne 0x5A){throw 'C2A output is not a PE image.'}
 $peOffset=[int](Read-U32 -Bytes $pe -Offset 0x3C)
 $optional=$peOffset+24
 $sectionCount=[int](Read-U16 -Bytes $pe -Offset ($peOffset+6))
 $optionalSize=[int](Read-U16 -Bytes $pe -Offset ($peOffset+20))
 $sectionTable=$optional+$optionalSize
 $sections=@()
 for($i=0;$i -lt $sectionCount;$i++){
  $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($pe,$h,8).Trim([char[]]@(0))
  $sections+=,[pscustomobject]@{name=$name;virtual_size=(Read-U32 $pe ($h+8));rva=(Read-U32 $pe ($h+12));raw_size=(Read-U32 $pe ($h+16));raw_pointer=(Read-U32 $pe ($h+20));characteristics=(Read-U32 $pe ($h+36))}
 }
 $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
 $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
 $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
 $exceptionDir=$optional+112+24
 $exceptionRva=Read-U32 $pe $exceptionDir
 $exceptionSize=Read-U32 $pe ($exceptionDir+4)
 if($exceptionRva -eq 0 -or $exceptionSize -lt 12 -or ($exceptionSize%12)-ne 0){throw 'C2A final PE exception directory is missing or malformed.'}
 $pdataOffset=Convert-RvaToOffset -Rva $exceptionRva -Length $exceptionSize -Sections $sections -FileLength $pe.Length
 $ownerRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_start_offset)
 $ownerEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_end_offset)
 $personalityRva=[UInt32]$nativeEntry[0].rva
 $foundOwner=$false;$leafCovered=$false;$ownerUnwindRva=[UInt32]0
 for($i=0;$i -lt ($exceptionSize/12);$i++){
  $row=$pdataOffset+($i*12)
  $begin=Read-U32 $pe $row;$end=Read-U32 $pe ($row+4);$unwindRva=Read-U32 $pe ($row+8)
  if($begin -eq $ownerRva -and $end -eq $ownerEndRva){$foundOwner=$true;$ownerUnwindRva=$unwindRva}
  if($personalityRva -lt ([UInt64]$end+0) -and ([UInt64]$begin -lt ([UInt64]$personalityRva+6))){$leafCovered=$true}
 }
 if(-not $foundOwner -or $leafCovered){throw 'C2A .pdata must contain the owner only and must not invent a personality RUNTIME_FUNCTION.'}
 $unwindOffset=Convert-RvaToOffset -Rva $ownerUnwindRva -Length 4 -Sections $sections -FileLength $pe.Length
 $codeCount=[int]$pe[$unwindOffset+2]
 $handlerOffset=4+2*($codeCount+($codeCount%2))
 $rawFlags=[int]($pe[$unwindOffset] -shr 3)
 if(($rawFlags -band 1) -eq 0){throw 'C2A owner UNWIND_INFO does not contain EHANDLER.'}
 $peHandlerRva=Read-U32 $pe ($unwindOffset+$handlerOffset)
 $handlerDataOffset=$unwindOffset+$handlerOffset+4
 $handlerDataSize=Read-U32 $pe ($handlerDataOffset+8)
 $scopeCount=Read-U32 $pe ($handlerDataOffset+12)
 $handlerData=[byte[]]::new([int]$handlerDataSize)
 [Buffer]::BlockCopy($pe,$handlerDataOffset,$handlerData,0,$handlerData.Length)
 $handlerDataHash=Get-Sha256 -Bytes $handlerData
 Record-Result 'Raw final PE .pdata contains exact owner RUNTIME_FUNCTION and no personality entry' ($foundOwner -and -not $leafCovered -and $pdata.name -ceq '.pdata')
 Record-Result 'Raw final PE UNWIND_INFO sets EHANDLER and HandlerRVA equals native leaf RVA' (($rawFlags -band 1) -ne 0 -and $peHandlerRva -eq $personalityRva -and $personalityRva -eq ([UInt64]$text.rva+[UInt64]$leafStart))
 Record-Result 'Raw final PE HandlerData is bounded 32-byte zero-scope SHAR_EH_DATA_V1' ($handlerDataSize -eq 32 -and $scopeCount -eq 0 -and (Read-U32 $pe $handlerDataOffset) -eq 0x48454853 -and (Read-U16 $pe ($handlerDataOffset+4)) -eq 1 -and (Read-U16 $pe ($handlerDataOffset+6)) -eq 32 -and (Read-U16 $pe ($handlerDataOffset+16)) -eq 32 -and $handlerDataHash -ceq $record[0].handler_data_sha256)
 $xdataRead=($xdata.characteristics -band 0x40000000) -ne 0
 $xdataWrite=($xdata.characteristics -band 0x80000000) -ne 0
 $xdataExecute=($xdata.characteristics -band 0x20000000) -ne 0
 Record-Result '.xdata is readable and neither writable nor executable' ($xdataRead -and -not $xdataWrite -and -not $xdataExecute)
 $textOffset=Convert-RvaToOffset -Rva $personalityRva -Length 6 -Sections $sections -FileLength $pe.Length
 $actualLeaf=([BitConverter]::ToString([byte[]]$pe[$textOffset..($textOffset+5)])).Replace('-','').ToLowerInvariant()
 Record-Result 'Raw final PE .text bytes match the manifest-bound personality leaf' ($actualLeaf -ceq $expectedLeafHex -and $nativeEntry[0].bytes_hex -ceq $actualLeaf)
 Record-Result 'Manifest, ledger, HandlerData and final PE hashes are mutually bound' ($native.text_sha256 -ceq $ledger.text_sha256 -and $nativeEntry[0].sha256 -ceq (Get-Sha256 -Bytes ([byte[]]$pe[$textOffset..($textOffset+5)])) -and $record[0].handler_data_sha256 -ceq $handlerDataHash -and $link.pe_sha256 -ceq (Get-Sha256 -Bytes $pe))
 
 # Negative paths: arbitrary leaves, absent manifest, changed head, altered code and stale offsets/hashes.
 $temp=$build+'.mutation'
 New-Item -ItemType Directory -Path $temp -Force|Out-Null
 $goodManifestText=Get-Content -LiteralPath $nativeManifestPath -Raw
 $goodNative=ConvertFrom-Json $goodManifestText
 $badNative=$goodNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $badNative.source_commit=('0'*40)
 $badManifestPath=Join-Path $temp 'wrong-head.json'
 [IO.File]::WriteAllText($badManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects a native manifest bound to a different source head' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'wrong-head.bin') -ManifestOutputPath (Join-Path $temp 'wrong-head.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $badManifestPath
 } 'source/image binding mismatch'
 $badNative=$goodNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $personalityExport=@($badNative.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 if($personalityExport.Count -ne 1){throw 'Mutation fixture did not find the exact personality export.'}
 $personalityExport[0].bytes_hex='909090909090'
 $badManifestPath=Join-Path $temp 'wrong-bytes.json'
 [IO.File]::WriteAllText($badManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects a personality manifest with altered native bytes' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'wrong-bytes.bin') -ManifestOutputPath (Join-Path $temp 'wrong-bytes.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $badManifestPath
 } 'fixed ContinueSearch leaf'
 $badMap=$handlerMap|ConvertTo-Json -Depth 8|ConvertFrom-Json
 $badMap.handlers[0].handler_symbol='SharnouSehAbiProbe'
 $badMapPath=Join-Path $temp 'arbitrary-leaf-map.json'
 [IO.File]::WriteAllText($badMapPath,($badMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects the ABI-probe leaf as an EHANDLER personality target' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'arbitrary-leaf.bin') -ManifestOutputPath (Join-Path $temp 'arbitrary-leaf.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $badMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $nativeManifestPath
 } 'not an approved same-image function or native personality leaf'
 Invoke-Reject 'Encoder rejects the personality leaf when its manifest is absent' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'missing-manifest.bin') -ManifestOutputPath (Join-Path $temp 'missing-manifest.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath (Join-Path $temp 'absent.json')
 } 'requires its native personality manifest'
 $badNative=$pristineNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $badNative.source_commit=('0'*40)
 $badHeadManifestPath=Join-Path $temp 'integrator-wrong-head.json'
 [IO.File]::WriteAllText($badHeadManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 $integratorWrongHeadImage=Join-Path $temp 'integrator-wrong-head.dll'
 Copy-Item -LiteralPath $pristineDllPath -Destination $integratorWrongHeadImage
 Invoke-Reject 'Final PE integrator independently rejects a stale personality source binding' {
  & $integrator -ImagePath $integratorWrongHeadImage -LedgerPath $pristineLedgerPath -UnwindBinaryPath $pristineSidecarPath -UnwindManifestPath $pristineUnwindManifestPath -LinkMapOutputPath (Join-Path $temp 'integrator-stale-head.json') -ExpectedHeadSha $head -NativePersonalityManifestPath $badHeadManifestPath
 } 'native personality manifest source/image binding mismatch'
 $badUnwind=$pristineUnwind|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $ownerRecord=@($badUnwind.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 if($ownerRecord.Count -ne 1){throw 'C2A integrator mutation could not resolve the owner unwind record.'}
 $ownerRecord[0].handler_symbol='SharnouSehAbiProbe'
 $badUnwindPath=Join-Path $temp 'integrator-arbitrary-leaf.json'
 [IO.File]::WriteAllText($badUnwindPath,($badUnwind|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 $integratorArbitraryImage=Join-Path $temp 'integrator-arbitrary-leaf.dll'
 Copy-Item -LiteralPath $pristineDllPath -Destination $integratorArbitraryImage
 Invoke-Reject 'Final PE integrator independently rejects an arbitrary native leaf as HandlerRVA' {
  & $integrator -ImagePath $integratorArbitraryImage -LedgerPath $pristineLedgerPath -UnwindBinaryPath $pristineSidecarPath -UnwindManifestPath $badUnwindPath -LinkMapOutputPath (Join-Path $temp 'integrator-arbitrary-leaf-linkmap.json') -ExpectedHeadSha $head -NativePersonalityManifestPath $pristineNativeManifestPath
 } 'not an approved same-image function or native personality leaf'
 $integratorMissingImage=Join-Path $temp 'integrator-missing-manifest.dll'
 Copy-Item -LiteralPath $pristineDllPath -Destination $integratorMissingImage
 Invoke-Reject 'Final PE integrator independently rejects a missing native personality manifest' {
  & $integrator -ImagePath $integratorMissingImage -LedgerPath $pristineLedgerPath -UnwindBinaryPath $pristineSidecarPath -UnwindManifestPath $pristineUnwindManifestPath -LinkMapOutputPath (Join-Path $temp 'integrator-missing-manifest.json') -ExpectedHeadSha $head -NativePersonalityManifestPath (Join-Path $temp 'absent.json')
 } 'requires its native personality manifest'
 $integratorTextMutation=Join-Path $temp 'integrator-mutated-text.dll'
 Copy-Item -LiteralPath $pristineDllPath -Destination $integratorTextMutation
 $pristinePe=[IO.File]::ReadAllBytes($pristineDllPath)
 $pristinePeOffset=[int](Read-U32 -Bytes $pristinePe -Offset 0x3C)
 $pristineOptional=$pristinePeOffset+24
 $pristineSectionCount=[int](Read-U16 -Bytes $pristinePe -Offset ($pristinePeOffset+6))
 $pristineSectionTable=$pristineOptional+[int](Read-U16 -Bytes $pristinePe -Offset ($pristinePeOffset+20))
 $pristineText=$null
 for($i=0;$i -lt $pristineSectionCount;$i++){
  $h=$pristineSectionTable+($i*40)
  $name=[Text.Encoding]::ASCII.GetString($pristinePe,$h,8).Trim([char[]]@(0))
  if($name -ceq '.text'){$pristineText=[pscustomobject]@{raw_pointer=(Read-U32 $pristinePe ($h+20))}}
 }
 if($null -eq $pristineText){throw 'Pristine C2A mutation fixture has no .text section.'}
 $mutatedOffset=[int]$pristineText.raw_pointer+$leafStart
 $pristinePe[$mutatedOffset]=$pristinePe[$mutatedOffset] -bxor 0x01
 [IO.File]::WriteAllBytes($integratorTextMutation,$pristinePe)
 Invoke-Reject 'Final PE integrator independently rejects altered raw personality bytes' {
  & $integrator -ImagePath $integratorTextMutation -LedgerPath $pristineLedgerPath -UnwindBinaryPath $pristineSidecarPath -UnwindManifestPath $pristineUnwindManifestPath -LinkMapOutputPath (Join-Path $temp 'integrator-mutated-text-linkmap.json') -ExpectedHeadSha $head -NativePersonalityManifestPath $pristineNativeManifestPath
 } 'linked PE .text bytes do not match ownership ledger'
 $report=[pscustomobject]@{
  schema_version=1;milestone='NC.3B.4C.2A';source_commit=$head;workflow_commit=$head
  platform=$env:RUNNER_OS;architecture=$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=@($script:assertions.ToArray())
  owner_function='PersonalityHandlerOwner';owner_runtime_function_count=$exceptionSize/12
  personality_symbol='SharnouSehPersonality';personality_rva=$personalityRva;personality_size_bytes=6
  handler_flags=$rawFlags;handler_data_size_bytes=$handlerDataSize;handler_scope_count=$scopeCount
  handler_data_sha256=$handlerDataHash;native_personality_sha256=$nativeEntry[0].sha256
  final_pe_sha256=(Get-Sha256 -Bytes $pe)
  native_dispatch_enabled=$false;dispatcher_invocation_enabled=$false;filters_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false
  cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0){'PASS_C2A_NATIVE_PERSONALITY_HANDLER_LEAF'}else{'FAIL_C2A_NATIVE_PERSONALITY_HANDLER_LEAF'}
 }
 $reportPath=Join-Path $build 'nc3b4c2a-handler-leaf-evidence.json'
 [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
 Write-Host ("C2A native personality EHANDLER leaf: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
 Write-Host "Evidence: $reportPath"
 if($script:failed -ne 0){throw 'C2A native personality HandlerRVA qualification failed.'}
} finally {
 if(-not [string]::IsNullOrWhiteSpace([string]$temp) -and (Test-Path -LiteralPath $temp -PathType Container)){Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
}
 -and $manualLink.native_dispatch_enabled -eq $false -and $manualLink.exception_directory.record_count -ge 1)
 & $peVerifier -Path $pristineDllPath -ImageKind DynamicLibrary
 if(-not $?){throw 'Independent Sharnou PE verification rejected the separately integrated C2A image.'}
 $native=Get-Content -LiteralPath $nativeManifestPath -Raw|ConvertFrom-Json
 $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
 $unwind=Get-Content -LiteralPath $unwindManifestPath -Raw|ConvertFrom-Json
 $link=Get-Content -LiteralPath $linkMapPath -Raw|ConvertFrom-Json
 $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 $leaf=@($ledger.leaf_ranges|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 $nativeEntry=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 $record=@($unwind.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 $linkEntry=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
 Record-Result 'C2A native personality manifest is exact-head AMD64 DynamicLibrary v1' ($native.schema_version -eq 1 -and $native.profile_id -ceq 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1' -and $native.source_commit -ceq $head -and $native.image_kind -ceq 'DynamicLibrary' -and $native.machine -ceq 'AMD64' -and $native.pointer_width_bits -eq 64 -and $native.calling_convention -ceq 'Windows-x64' -and $native.text_sha256 -ceq $ledger.text_sha256 -and $native.text_size_bytes -eq $ledger.text_size_bytes)
 Record-Result 'C1 personality is uniquely owned as a true native leaf, not a function' ($owner.Count -eq 1 -and $leaf.Count -eq 1 -and $nativeEntry.Count -eq 1 -and $leaf[0].kind -ceq 'native_seh_personality_leaf' -and @($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'}).Count -eq 0)
 if($nativeEntry.Count -ne 1 -or $leaf.Count -ne 1 -or $record.Count -ne 1 -or $linkEntry.Count -ne 1){throw 'C2A source/manifest/HandlerData records are not unique.'}
 $leafStart=[int]$leaf[0].code_start_offset;$leafEnd=[int]$leaf[0].code_end_offset
 $expectedLeafHex='b801000000c3'
 Record-Result 'Native personality bytes are exactly MOV EAX,1; RET' ($nativeEntry[0].bytes_hex -ceq $expectedLeafHex -and $nativeEntry[0].size_bytes -eq 6 -and $nativeEntry[0].sha256 -ceq (Get-Sha256 -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3))) -and $leafEnd-$leafStart -eq 6)
 Record-Result 'EHANDLER owner map targets only the approved personality leaf' ($record[0].handler_flags -eq 1 -and $record[0].handler_symbol -ceq 'SharnouSehPersonality' -and $record[0].handler_rva -eq $nativeEntry[0].rva -and $linkEntry[0].handler_symbol -ceq 'SharnouSehPersonality' -and $linkEntry[0].handler_rva -eq $nativeEntry[0].rva)
 Record-Result 'C2A zero-scope SHAR_EH_DATA_V1 is exactly 32 bytes' ($record[0].handler_data_size_bytes -eq 32 -and $record[0].handler_scope_count -eq 0 -and $record[0].handler_data_hex.Length -eq 64)
 Record-Result 'C2A keeps dispatcher, filter, catch and cleanup capability disabled' (-not [bool]$native.dispatcher_invocation_enabled -and -not [bool]$native.native_dispatch_enabled -and -not [bool]$native.filters_enabled -and -not [bool]$native.catch_transfer_enabled -and -not [bool]$native.cleanup_execution_enabled -and -not [bool]$unwind.native_dispatch_enabled -and -not [bool]$link.native_dispatch_enabled)
 & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
 if(-not $?){throw 'Independent Sharnou PE verification rejected C2A image.'}
 
 # Parse final PE bytes independently: prove owner .pdata, HandlerRVA, exact HandlerData
 # and that the six-byte personality leaf remains outside every RUNTIME_FUNCTION.
 $pe=[IO.File]::ReadAllBytes($dllPath)
 if($pe.Length -lt 0x200 -or $pe[0] -ne 0x4D -or $pe[1] -ne 0x5A){throw 'C2A output is not a PE image.'}
 $peOffset=[int](Read-U32 -Bytes $pe -Offset 0x3C)
 $optional=$peOffset+24
 $sectionCount=[int](Read-U16 -Bytes $pe -Offset ($peOffset+6))
 $optionalSize=[int](Read-U16 -Bytes $pe -Offset ($peOffset+20))
 $sectionTable=$optional+$optionalSize
 $sections=@()
 for($i=0;$i -lt $sectionCount;$i++){
  $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($pe,$h,8).Trim([char[]]@(0))
  $sections+=,[pscustomobject]@{name=$name;virtual_size=(Read-U32 $pe ($h+8));rva=(Read-U32 $pe ($h+12));raw_size=(Read-U32 $pe ($h+16));raw_pointer=(Read-U32 $pe ($h+20));characteristics=(Read-U32 $pe ($h+36))}
 }
 $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
 $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
 $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
 $exceptionDir=$optional+112+24
 $exceptionRva=Read-U32 $pe $exceptionDir
 $exceptionSize=Read-U32 $pe ($exceptionDir+4)
 if($exceptionRva -eq 0 -or $exceptionSize -lt 12 -or ($exceptionSize%12)-ne 0){throw 'C2A final PE exception directory is missing or malformed.'}
 $pdataOffset=Convert-RvaToOffset -Rva $exceptionRva -Length $exceptionSize -Sections $sections -FileLength $pe.Length
 $ownerRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_start_offset)
 $ownerEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$owner[0].code_end_offset)
 $personalityRva=[UInt32]$nativeEntry[0].rva
 $foundOwner=$false;$leafCovered=$false;$ownerUnwindRva=[UInt32]0
 for($i=0;$i -lt ($exceptionSize/12);$i++){
  $row=$pdataOffset+($i*12)
  $begin=Read-U32 $pe $row;$end=Read-U32 $pe ($row+4);$unwindRva=Read-U32 $pe ($row+8)
  if($begin -eq $ownerRva -and $end -eq $ownerEndRva){$foundOwner=$true;$ownerUnwindRva=$unwindRva}
  if($personalityRva -lt ([UInt64]$end+0) -and ([UInt64]$begin -lt ([UInt64]$personalityRva+6))){$leafCovered=$true}
 }
 if(-not $foundOwner -or $leafCovered){throw 'C2A .pdata must contain the owner only and must not invent a personality RUNTIME_FUNCTION.'}
 $unwindOffset=Convert-RvaToOffset -Rva $ownerUnwindRva -Length 4 -Sections $sections -FileLength $pe.Length
 $codeCount=[int]$pe[$unwindOffset+2]
 $handlerOffset=4+2*($codeCount+($codeCount%2))
 $rawFlags=[int]($pe[$unwindOffset] -shr 3)
 if(($rawFlags -band 1) -eq 0){throw 'C2A owner UNWIND_INFO does not contain EHANDLER.'}
 $peHandlerRva=Read-U32 $pe ($unwindOffset+$handlerOffset)
 $handlerDataOffset=$unwindOffset+$handlerOffset+4
 $handlerDataSize=Read-U32 $pe ($handlerDataOffset+8)
 $scopeCount=Read-U32 $pe ($handlerDataOffset+12)
 $handlerData=[byte[]]::new([int]$handlerDataSize)
 [Buffer]::BlockCopy($pe,$handlerDataOffset,$handlerData,0,$handlerData.Length)
 $handlerDataHash=Get-Sha256 -Bytes $handlerData
 Record-Result 'Raw final PE .pdata contains exact owner RUNTIME_FUNCTION and no personality entry' ($foundOwner -and -not $leafCovered -and $pdata.name -ceq '.pdata')
 Record-Result 'Raw final PE UNWIND_INFO sets EHANDLER and HandlerRVA equals native leaf RVA' (($rawFlags -band 1) -ne 0 -and $peHandlerRva -eq $personalityRva -and $personalityRva -eq ([UInt64]$text.rva+[UInt64]$leafStart))
 Record-Result 'Raw final PE HandlerData is bounded 32-byte zero-scope SHAR_EH_DATA_V1' ($handlerDataSize -eq 32 -and $scopeCount -eq 0 -and (Read-U32 $pe $handlerDataOffset) -eq 0x48454853 -and (Read-U16 $pe ($handlerDataOffset+4)) -eq 1 -and (Read-U16 $pe ($handlerDataOffset+6)) -eq 32 -and (Read-U16 $pe ($handlerDataOffset+16)) -eq 32 -and $handlerDataHash -ceq $record[0].handler_data_sha256)
 $xdataRead=($xdata.characteristics -band 0x40000000) -ne 0
 $xdataWrite=($xdata.characteristics -band 0x80000000) -ne 0
 $xdataExecute=($xdata.characteristics -band 0x20000000) -ne 0
 Record-Result '.xdata is readable and neither writable nor executable' ($xdataRead -and -not $xdataWrite -and -not $xdataExecute)
 $textOffset=Convert-RvaToOffset -Rva $personalityRva -Length 6 -Sections $sections -FileLength $pe.Length
 $actualLeaf=([BitConverter]::ToString([byte[]]$pe[$textOffset..($textOffset+5)])).Replace('-','').ToLowerInvariant()
 Record-Result 'Raw final PE .text bytes match the manifest-bound personality leaf' ($actualLeaf -ceq $expectedLeafHex -and $nativeEntry[0].bytes_hex -ceq $actualLeaf)
 Record-Result 'Manifest, ledger, HandlerData and final PE hashes are mutually bound' ($native.text_sha256 -ceq $ledger.text_sha256 -and $nativeEntry[0].sha256 -ceq (Get-Sha256 -Bytes ([byte[]]$pe[$textOffset..($textOffset+5)])) -and $record[0].handler_data_sha256 -ceq $handlerDataHash -and $link.pe_sha256 -ceq (Get-Sha256 -Bytes $pe))
 
 # Negative paths: arbitrary leaves, absent manifest, changed head, altered code and stale offsets/hashes.
 $temp=$build+'.mutation'
 New-Item -ItemType Directory -Path $temp -Force|Out-Null
 $goodManifestText=Get-Content -LiteralPath $nativeManifestPath -Raw
 $goodNative=ConvertFrom-Json $goodManifestText
 $badNative=$goodNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $badNative.source_commit=('0'*40)
 $badManifestPath=Join-Path $temp 'wrong-head.json'
 [IO.File]::WriteAllText($badManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects a native manifest bound to a different source head' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'wrong-head.bin') -ManifestOutputPath (Join-Path $temp 'wrong-head.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $badManifestPath
 }
 $badNative=$goodNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $personalityExport=@($badNative.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
 if($personalityExport.Count -ne 1){throw 'Mutation fixture did not find the exact personality export.'}
 $personalityExport[0].bytes_hex='909090909090'
 $badManifestPath=Join-Path $temp 'wrong-bytes.json'
 [IO.File]::WriteAllText($badManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects a personality manifest with altered native bytes' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'wrong-bytes.bin') -ManifestOutputPath (Join-Path $temp 'wrong-bytes.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $badManifestPath
 }
 $badMap=$handlerMap|ConvertTo-Json -Depth 8|ConvertFrom-Json
 $badMap.handlers[0].handler_symbol='SharnouSehAbiProbe'
 $badMapPath=Join-Path $temp 'arbitrary-leaf-map.json'
 [IO.File]::WriteAllText($badMapPath,($badMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Encoder rejects the ABI-probe leaf as an EHANDLER personality target' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'arbitrary-leaf.bin') -ManifestOutputPath (Join-Path $temp 'arbitrary-leaf.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $badMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath $nativeManifestPath
 }
 Invoke-Reject 'Encoder rejects the personality leaf when its manifest is absent' {
  & $encoder -ImagePath $dllPath -LedgerPath $ledgerPath -BinaryOutputPath (Join-Path $temp 'missing-manifest.bin') -ManifestOutputPath (Join-Path $temp 'missing-manifest.unwind.json') -ExpectedHeadSha $head -HandlerMapPath $handlerMapPath -ScopeMapPath $scopeMapPath -NativePersonalityManifestPath (Join-Path $temp 'absent.json')
 }
 $badNative=$goodNative|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $badNative.source_commit=('0'*40)
 $badHeadManifestPath=Join-Path $temp 'integrator-wrong-head.json'
 [IO.File]::WriteAllText($badHeadManifestPath,($badNative|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Final PE integrator independently rejects a stale personality source binding' {
  & $integrator -ImagePath $dllPath -LedgerPath $ledgerPath -UnwindBinaryPath $sidecarPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath (Join-Path $temp 'integrator-stale-head.json') -ExpectedHeadSha $head -NativePersonalityManifestPath $badHeadManifestPath
 }
 $badUnwind=$unwind|ConvertTo-Json -Depth 20|ConvertFrom-Json
 $badUnwind.records[0].handler_symbol='SharnouSehAbiProbe'
 $badUnwindPath=Join-Path $temp 'integrator-arbitrary-leaf.json'
 [IO.File]::WriteAllText($badUnwindPath,($badUnwind|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
 Invoke-Reject 'Final PE integrator independently rejects an arbitrary native leaf as HandlerRVA' {
  & $integrator -ImagePath $dllPath -LedgerPath $ledgerPath -UnwindBinaryPath $sidecarPath -UnwindManifestPath $badUnwindPath -LinkMapOutputPath (Join-Path $temp 'integrator-arbitrary-leaf-linkmap.json') -ExpectedHeadSha $head -NativePersonalityManifestPath $nativeManifestPath
 }
 Invoke-Reject 'Final PE integrator independently rejects a missing native personality manifest' {
  & $integrator -ImagePath $dllPath -LedgerPath $ledgerPath -UnwindBinaryPath $sidecarPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath (Join-Path $temp 'integrator-missing-manifest.json') -ExpectedHeadSha $head -NativePersonalityManifestPath (Join-Path $temp 'absent.json')
 }
 $report=[pscustomobject]@{
  schema_version=1;milestone='NC.3B.4C.2A';source_commit=$head;workflow_commit=$head
  platform=$env:RUNNER_OS;architecture=$env:PROCESSOR_ARCHITECTURE
  passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
  assertions=@($script:assertions.ToArray())
  owner_function='PersonalityHandlerOwner';owner_runtime_function_count=$exceptionSize/12
  personality_symbol='SharnouSehPersonality';personality_rva=$personalityRva;personality_size_bytes=6
  handler_flags=$rawFlags;handler_data_size_bytes=$handlerDataSize;handler_scope_count=$scopeCount
  handler_data_sha256=$handlerDataHash;native_personality_sha256=$nativeEntry[0].sha256
  final_pe_sha256=(Get-Sha256 -Bytes $pe)
  native_dispatch_enabled=$false;dispatcher_invocation_enabled=$false;filters_enabled=$false;catch_transfer_enabled=$false;cleanup_execution_enabled=$false
  cpuid_executed=$false;xgetbv_executed=$false
  result=if($script:failed -eq 0){'PASS_C2A_NATIVE_PERSONALITY_HANDLER_LEAF'}else{'FAIL_C2A_NATIVE_PERSONALITY_HANDLER_LEAF'}
 }
 $reportPath=Join-Path $build 'nc3b4c2a-handler-leaf-evidence.json'
 [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
 Write-Host ("C2A native personality EHANDLER leaf: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
 Write-Host "Evidence: $reportPath"
 if($script:failed -ne 0){throw 'C2A native personality HandlerRVA qualification failed.'}
} finally {
 if(-not [string]::IsNullOrWhiteSpace([string]$temp) -and (Test-Path -LiteralPath $temp -PathType Container)){Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
}
