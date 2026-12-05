[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
if($head -notmatch '^[a-f0-9]{40}$'){throw 'Invalid B.2 source SHA.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $env:SHARNOU_EXACT_HEAD_SHA.ToLowerInvariant() -cne $head){throw 'B.2 exact-head mismatch.'}
if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){throw 'B.2 requires native AMD64 Windows PowerShell.'}

$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$ownershipVerifier=Join-Path $root 'Tools\NC3B3AOwnershipVerify.ps1'
$aTest=Join-Path $PSScriptRoot 'Test-NC3B4C322A-LandingContract.ps1'
$baseBuild=Join-Path $root 'Build\NC3B\SEH4C31'
$build=Join-Path $root 'Build\NC3B\SEH4C322B'
$baseSource=Join-Path $baseBuild 'CatchScopeOwner-C322A.shar'
$baseHandlerMap=Join-Path $baseBuild 'handler-map-C322A.json'
$baseScopeMap=Join-Path $baseBuild 'scope-map-C322A.json'
$sourcePath=Join-Path $build 'CatchScopeOwner-C322B.shar'
$handlerMapPath=Join-Path $build 'handler-map-C322B.json'
$scopeMapPath=Join-Path $build 'scope-map-C322B.json'
$dll=Join-Path $build 'SharnouSehNonleafCallback.dll'
$reportPath=Join-Path $build 'b2-nonleaf-callback-evidence.json'
$utf8=[Text.UTF8Encoding]::new($false)
$nl=[string][char]10
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host ('PASS: '+$Name)}else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Get-Sha256([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Find-Bytes([byte[]]$Image,[int]$Start,[int]$Length,[byte[]]$Pattern){
    if($Start -lt 0 -or $Length -lt $Pattern.Length -or ($Start+$Length)-gt $Image.Length){return $false}
    for($i=$Start;$i -le ($Start+$Length-$Pattern.Length);$i++){
        $match=$true
        for($j=0;$j -lt $Pattern.Length;$j++){if($Image[$i+$j] -ne $Pattern[$j]){$match=$false;break}}
        if($match){return $true}
    }
    return $false
}
function Convert-Rva([UInt64]$Rva,[UInt64]$Length,[object[]]$Sections,[int]$FileLength){
    foreach($section in $Sections){
        if($Rva -ge [UInt64]$section.Rva -and ($Rva+$Length) -le ([UInt64]$section.Rva+[UInt64]$section.RawSize)){
            $offset=[UInt64]$section.RawPointer+($Rva-[UInt64]$section.Rva)
            if(($offset+$Length)-gt [UInt64]$FileLength){throw 'RVA conversion escaped PE bounds.'}
            return [int]$offset
        }
    }
    throw ('RVA 0x{0:X8} is not backed by PE bytes.' -f $Rva)
}
function Read-Pe([string]$Path){
    $bytes=[IO.File]::ReadAllBytes($Path)
    if($bytes.Length -lt 0x200 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'B.2 image is not MZ.'}
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    if($bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or [BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664){throw 'B.2 image is not AMD64 PE.'}
    $opt=$pe+24
    if([BitConverter]::ToUInt16($bytes,$opt) -ne 0x20B){throw 'B.2 image is not PE32+.'}
    $count=[int][BitConverter]::ToUInt16($bytes,$pe+6)
    $table=$opt+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $count;$i++){
        $h=$table+40*$i
        if($h+40 -gt $bytes.Length){throw 'PE section table truncated.'}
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
    if($text.Count -ne 1){throw 'PE must contain exactly one .text section.'}
    return [pscustomobject]@{Bytes=$bytes;OptionalOffset=$opt;Sections=$sections.ToArray();Text=$text[0]}
}
function Read-RuntimeFunctionAndUnwind([object]$Pe,[object]$LinkRow,[int]$ExpectedFlags,[UInt32]$ExpectedHandlerRva=0){
    $pdata=@($Pe.Sections|Where-Object {$_.Name -ceq '.pdata'})
    $xdata=@($Pe.Sections|Where-Object {$_.Name -ceq '.xdata'})
    if($pdata.Count -ne 1 -or $xdata.Count -ne 1){throw 'B.2 image must contain exactly one .pdata and one .xdata section.'}
    if([UInt32]$pdata[0].VirtualSize -eq 0 -or [UInt32]$pdata[0].VirtualSize -gt [UInt32]$pdata[0].RawSize -or ([UInt32]$pdata[0].VirtualSize % 12) -ne 0){throw 'B.2 .pdata virtual size is not an exact file-backed sequence of 12-byte RUNTIME_FUNCTION records.'}
    $pdataOffset=[int]$pdata[0].RawPointer
    $rowMatches=[Collections.Generic.List[object]]::new()
    $rowCount=[int]([UInt32]$pdata[0].VirtualSize/12)
    for($i=0;$i -lt $rowCount;$i++){
        $offset=$pdataOffset+($i*12)
        $begin=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$offset)
        $end=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$offset+4)
        $unwindRva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$offset+8)
        if($begin -eq [UInt32]$LinkRow.begin_rva -and $end -eq [UInt32]$LinkRow.end_rva -and $unwindRva -eq [UInt32]$LinkRow.unwind_rva){
            $rowMatches.Add([pscustomobject]@{Index=$i;BeginRva=$begin;EndRva=$end;UnwindRva=$unwindRva;RawOffset=$offset})
        }
    }
    if($rowMatches.Count -ne 1){throw ('B.2 raw .pdata must contain exactly one record for '+[string]$LinkRow.symbol+'.')}
    $row=$rowMatches[0]
    $headerOffset=Convert-Rva ([UInt32]$row.UnwindRva) 4 $Pe.Sections $Pe.Bytes.Length
    $header0=[byte]$Pe.Bytes[$headerOffset]
    $version=[int]($header0 -band 0x07)
    $flags=[int]($header0 -shr 3)
    $prologueSize=[int]$Pe.Bytes[$headerOffset+1]
    $codeCount=[int]$Pe.Bytes[$headerOffset+2]
    $frameByte=[byte]$Pe.Bytes[$headerOffset+3]
    $frameRegister=[int]($frameByte -band 0x0F)
    $frameOffset=[int]($frameByte -shr 4)
    $slotCount=$codeCount+($codeCount%2)
    $coreLength=4+(2*$slotCount)
    $recordLength=$coreLength
    if(($flags -band 0x01) -ne 0){$recordLength+=4}
    $infoOffset=Convert-Rva ([UInt32]$row.UnwindRva) ([UInt64]$recordLength) $Pe.Sections $Pe.Bytes.Length
    if($version -ne 1 -or $flags -ne $ExpectedFlags){throw ('B.2 UNWIND_INFO version/flags mismatch for '+[string]$LinkRow.symbol+': version='+$version+' flags='+$flags+'.')}
    if($prologueSize -lt 1 -or $codeCount -lt 1){throw ('B.2 UNWIND_INFO prologue/code count is invalid for '+[string]$LinkRow.symbol+'.')}
    if($frameRegister -ne 5 -or $frameOffset -ne 15){throw ('B.2 UNWIND_INFO frame register/offset is invalid for '+[string]$LinkRow.symbol+'.')}
    $handlerRva=[UInt32]0
    if(($flags -band 0x01) -ne 0){
        if($recordLength -lt ($coreLength+4)){throw 'B.2 EHANDLER record is truncated before its handler RVA.'}
        $handlerRva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$infoOffset+$coreLength)
        if($ExpectedHandlerRva -eq 0 -or $handlerRva -ne $ExpectedHandlerRva){throw ('B.2 EHANDLER RVA does not target the expected callback for '+[string]$LinkRow.symbol+'.')}
    } elseif($ExpectedHandlerRva -ne 0){throw 'B.2 expected an EHANDLER RVA but UNWIND_INFO flags do not contain EHANDLER.'}
    return [pscustomobject]@{
        Symbol=[string]$LinkRow.symbol
        PdataIndex=[int]$row.Index
        BeginRva=[UInt32]$row.BeginRva
        EndRva=[UInt32]$row.EndRva
        UnwindRva=[UInt32]$row.UnwindRva
        Version=$version
        Flags=$flags
        PrologueSize=$prologueSize
        UnwindCodeCount=$codeCount
        FrameRegister=$frameRegister
        FrameOffset=$frameOffset
        HandlerRva=$handlerRva
        RecordLength=$recordLength
        RawUnwindOffset=$infoOffset
    }
}
function Read-Exports($Pe){
    $rva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$Pe.OptionalOffset+112)
    $size=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$Pe.OptionalOffset+116)
    if($rva -eq 0 -or $size -lt 40){throw 'PE export directory missing.'}
    $off=Convert-Rva $rva 40 $Pe.Sections $Pe.Bytes.Length
    $fc=[int][BitConverter]::ToUInt32($Pe.Bytes,$off+20)
    $nc=[int][BitConverter]::ToUInt32($Pe.Bytes,$off+24)
    if($fc -lt 1 -or $fc -gt 4096 -or $nc -lt 1 -or $nc -gt 4096){throw 'PE export count outside bounds.'}
    $fo=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+28)) ([UInt64](4*$fc)) $Pe.Sections $Pe.Bytes.Length
    $no=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+32)) ([UInt64](4*$nc)) $Pe.Sections $Pe.Bytes.Length
    $oo=Convert-Rva ([UInt32][BitConverter]::ToUInt32($Pe.Bytes,$off+36)) ([UInt64](2*$nc)) $Pe.Sections $Pe.Bytes.Length
    $edata=@($Pe.Sections|Where-Object {$_.Name -ceq '.edata'})
    if($edata.Count -ne 1){throw 'PE export section missing.'}
    $limit=[int]($edata[0].RawPointer+$edata[0].RawSize)
    $exports=[Collections.Generic.Dictionary[string,UInt32]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt $nc;$i++){
        $nameRva=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$no+4*$i)
        $nameOff=Convert-Rva $nameRva 1 $Pe.Sections $Pe.Bytes.Length
        $end=$nameOff
        while($end -lt $limit -and $Pe.Bytes[$end] -ne 0){$end++}
        if($end -ge $limit){throw 'Export name is not terminated.'}
        $name=[Text.Encoding]::ASCII.GetString($Pe.Bytes,$nameOff,$end-$nameOff)
        $ordinal=[UInt16][BitConverter]::ToUInt16($Pe.Bytes,$oo+2*$i)
        if($ordinal -ge $fc){throw 'Export ordinal exceeds EAT.'}
        $target=[UInt32][BitConverter]::ToUInt32($Pe.Bytes,$fo+4*$ordinal)
        if($exports.ContainsKey($name)){throw 'Duplicate export name.'}
        $exports.Add($name,$target)
    }
    return $exports
}
function Invoke-Negative([string]$Name,[string]$Source,[string]$MappedHandler='SharnouSehPersonalityNonleaf',[switch]$NoLanding){
    $src=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.shar')
    $out=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.dll')
    $mapPath=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.json')
    $map=Get-Content -LiteralPath $handlerMapPath -Raw|ConvertFrom-Json
    $map.handlers[0].handler_symbol=$MappedHandler
    [IO.File]::WriteAllText($mapPath,($map|ConvertTo-Json -Depth 8),$utf8)
    [IO.File]::WriteAllText($src,$Source+$nl,$utf8)
    $args=@('-Source',$src,'-Output',$out,'-OutputKind','DynamicLibrary','-EnableNativeSehPersonality','-EnableNativeSehRaiseExceptionTest','-EnableNativeSehCatchTransferImportTest','-EnableNativeSehCatchScopeSelectionTest','-EnableNativeSehLandingContractTest','-EnableNativeSehNonleafCallbackTest','-UnwindHandlerMapPath',$mapPath,'-UnwindScopeMapPath',$scopeMapPath)
    if($NoLanding){$args=@($args|Where-Object {$_ -cne '-EnableNativeSehLandingContractTest'})}
    $rejected=$false;$reason=''
    try{& $compiler @args}catch{$rejected=$true;$reason=[string]$_.Exception.Message}
    $noOutput=-not(Test-Path -LiteralPath $out)
    if($rejected -and $noOutput){Record-Result $Name $true $reason}
    else{Record-Result $Name $false 'Invalid callback profile was accepted or emitted a DLL.'}
    foreach($path in @($src,$out,$mapPath)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
}

try{
    foreach($path in @($compiler,$peVerifier,$ownershipVerifier,$aTest)){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required B.2 input missing: $path"}}
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    foreach($path in @($dll,$reportPath)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
    $aLivePath=Join-Path $baseBuild 'c3-2-2-a-live-frame-evidence.json'
    $aC31Path=Join-Path $baseBuild 'c3-1-catch-scope-selection-c322a-evidence.json'
    $aDll=Join-Path $baseBuild 'CatchScopeOwner-C322A.dll'
    $aContract=$aDll+'.native-seh-landing-contract.json'
    $aNativeManifestPath=$aDll+'.native-seh-personality.json'
    foreach($path in @($baseSource,$baseHandlerMap,$baseScopeMap,$aLivePath,$aC31Path,$aDll,$aContract,$aNativeManifestPath)){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required exact-head C3.2.2-A predecessor output missing: $path"}}
    $aLive=Get-Content -LiteralPath $aLivePath -Raw|ConvertFrom-Json
    $aC31=Get-Content -LiteralPath $aC31Path -Raw|ConvertFrom-Json
    $aContractDoc=Get-Content -LiteralPath $aContract -Raw|ConvertFrom-Json
    $aNative=Get-Content -LiteralPath $aNativeManifestPath -Raw|ConvertFrom-Json
    if([string]$aLive.source_commit -cne $head -or [string]$aC31.source_commit -cne $head -or [string]$aContractDoc.source_commit -cne $head -or [string]$aNative.source_commit -cne $head){throw 'C3.2.2-A predecessor evidence does not bind the exact B.2 source head.'}
    if($aLive.result -cne 'PASS_C322A_LIVE_FRAME_BINDING' -or -not $aLive.callback_context_unmodified -or -not $aLive.dispatcher_context_unmodified -or $aLive.callback_observation_count -ne 1){throw 'C3.2.2-A live callback frame binding is not accepted.'}
    if($aC31.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION' -or $aC31.selected_scope_index -ne 2 -or $aC31.selected_function_symbol -cne 'CatchSiblingLow'){throw 'C3.1 catch-scope predecessor result is not the accepted exact selection.'}
    if($aContractDoc.api_invocation_enabled -or $aContractDoc.api_executed -or $aContractDoc.context_modified -or $aContractDoc.transfer_performed -or $aContractDoc.cleanup_executed -or $aContractDoc.exception_object_lifecycle_enabled -or $aContractDoc.cpuid_executed -or $aContractDoc.xgetbv_executed){throw 'C3.2.2-A predecessor safety boundary was crossed.'}
    if($aContractDoc.final_pe_sha256 -cne (Get-Sha256 $aDll)){throw 'C3.2.2-A predecessor DLL does not match its landing-contract hash.'}
    Record-Result 'C3.2.2-A live callback/landing predecessor evidence revalidated at exact B.2 head' $true

    $callback=@'
export fn SharnouSehPersonalityNonleaf(
    pointer ExceptionRecord,
    pointer EstablisherFrame,
    pointer ContextRecord,
    pointer DispatcherContext
) {
    return 1;
}
'@
    $source=[IO.File]::ReadAllText($baseSource)
    if($source -match '(?m)^\s*export\s+fn\s+SharnouSehPersonalityNonleaf\b'){throw 'A fixture already contains the B.2 callback unexpectedly.'}
    [IO.File]::WriteAllText($sourcePath,($source+$nl+$callback+$nl),$utf8)
    $map=Get-Content -LiteralPath $baseHandlerMap -Raw|ConvertFrom-Json
    if([int]$map.schema_version -ne 1 -or @($map.handlers).Count -ne 1 -or [string]$map.handlers[0].function_symbol -cne 'PersonalityHandlerOwner' -or [string]$map.handlers[0].handler_kind -cne 'EHANDLER'){throw 'A handler map is not the expected single-owner EHANDLER map.'}
    $map.handlers[0].handler_symbol='SharnouSehPersonalityNonleaf'
    [IO.File]::WriteAllText($handlerMapPath,($map|ConvertTo-Json -Depth 12),$utf8)
    Copy-Item -LiteralPath $baseScopeMap -Destination $scopeMapPath -Force
    & $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'Compiler did not emit the B.2 nonleaf callback image.'}
    Record-Result 'Compiler emits B.2 callback DynamicLibrary' $true

    & $peVerifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    Record-Result 'Sharnou PE verifier accepts generated C3 import-profile DLL' $true
    & $ownershipVerifier -ImagePath $dll -LedgerPath ($dll+'.nc3b3a.json') -ExpectedHeadSha $head
    Record-Result 'Independent function ownership ledger verification' $true
    $ledger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($dll+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    $native=Get-Content -LiteralPath ($dll+'.native-seh-personality.json') -Raw|ConvertFrom-Json
    $landing=Get-Content -LiteralPath ($dll+'.native-seh-landing-contract.json') -Raw|ConvertFrom-Json
    $raise=Get-Content -LiteralPath ($dll+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $unwind=Get-Content -LiteralPath ($dll+'.native-seh-rtlunwindex-callsite.json') -Raw|ConvertFrom-Json
    foreach($record in @($ledger,$link,$native,$landing,$raise,$unwind)){if([string]$record.source_commit -cne $head){throw 'B.2 output sidecar did not bind the exact source head.'}}
    Record-Result 'All compiler/PE/landing/import sidecars bind exact source SHA' $true

    $cbLedger=@($ledger.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $cbLink=@($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $owner=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($cbLedger.Count -ne 1 -or $cbLink.Count -ne 1 -or $owner.Count -ne 1){throw 'Callback/owner ownership records are absent or duplicated.'}
    $cb=$cbLedger[0];$cbInfo=$cbLink[0];$ownerInfo=$owner[0]
    if([string]$cb.kind -cne 'exported_function' -or [string]$cb.function_id -cne [string]$cbInfo.function_id){throw 'Callback is not one compiler-owned exported function.'}
    if([string]$cbInfo.kind -cne 'nonleaf' -or [UInt32]$cbInfo.begin_rva -eq 0 -or [UInt32]$cbInfo.unwind_rva -eq 0 -or [int]$cbInfo.unwind_size_bytes -lt 8 -or [int]$cbInfo.handler_flags -ne 0){throw 'Callback is not represented as a normal nonleaf .pdata/.xdata function.'}
    $cbRva=[UInt32](0x1000+[int]$cb.code_start_offset)
    if([UInt32]$cbInfo.begin_rva -ne $cbRva -or [UInt32]$cbInfo.end_rva -ne [UInt32](0x1000+[int]$cb.code_end_offset)){throw 'Callback code range differs between ownership and PE link map.'}
    if([int]$ownerInfo.handler_flags -ne 1 -or [string]$ownerInfo.handler_symbol -cne 'SharnouSehPersonalityNonleaf' -or [UInt32]$ownerInfo.handler_rva -ne $cbRva){throw 'The EHANDLER owner does not resolve to the nonleaf callback RVA.'}
    Record-Result 'Callback owns exactly one nonleaf unwind record; owner EHANDLER targets exact callback RVA' $true

    $pe=Read-Pe $dll
    $callbackUnwind=Read-RuntimeFunctionAndUnwind -Pe $pe -LinkRow $cbInfo -ExpectedFlags 0
    $ownerUnwind=Read-RuntimeFunctionAndUnwind -Pe $pe -LinkRow $ownerInfo -ExpectedFlags 1 -ExpectedHandlerRva $cbRva
    if($callbackUnwind.BeginRva -ne $cbRva -or $callbackUnwind.EndRva -ne [UInt32](0x1000+[int]$cb.code_end_offset)){throw 'Raw callback RUNTIME_FUNCTION range differs from its source-owned code range.'}
    if($ownerUnwind.HandlerRva -ne $cbRva){throw 'Raw owner EHANDLER record does not resolve the callback RVA.'}
    Record-Result 'Independent raw .pdata/.xdata parsing proves ordinary callback UNWIND_INFO and owner EHANDLER target' $true
    $exports=Read-Exports $pe
    if(-not $exports.ContainsKey('SharnouSehPersonalityNonleaf') -or [UInt32]$exports['SharnouSehPersonalityNonleaf'] -ne $cbRva){throw 'Actual PE export table does not resolve the new callback to its function entry.'}
    Record-Result 'Raw PE export table resolves the callback to compiler-owned function entry' $true

    $textStart=[int]$pe.Text.RawPointer+[int]$cb.code_start_offset
    $textLength=[int]$cb.code_end_offset-[int]$cb.code_start_offset
    if($textLength -le 0 -or ($textStart+$textLength)-gt ($pe.Text.RawPointer+$pe.Text.RawSize)){throw 'Callback raw .text range is invalid.'}
    $homes=@(
        [pscustomobject]@{Name='RCX';Bytes=([byte[]]@(0x48,0x89,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]-112)))},
        [pscustomobject]@{Name='RDX';Bytes=([byte[]]@(0x48,0x89,0x95)+[byte[]]([BitConverter]::GetBytes([Int32]-96)))},
        [pscustomobject]@{Name='R8';Bytes=([byte[]]@(0x4C,0x89,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]-80)))},
        [pscustomobject]@{Name='R9';Bytes=([byte[]]@(0x4C,0x89,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]-64)))}
    )
    foreach($homeRecord in $homes){if(-not(Find-Bytes $pe.Bytes $textStart $textLength $homeRecord.Bytes)){throw ('Missing qword incoming argument home for '+$homeRecord.Name)};Record-Result ('Callback homes incoming '+$homeRecord.Name+' as a qword') $true}
    if(-not(Find-Bytes $pe.Bytes $textStart $textLength ([byte[]]@(0xB8,0x01,0x00,0x00,0x00)))){throw 'Callback does not return ExceptionContinueSearch (EAX=1).'}
    Record-Result 'Callback returns 32-bit ExceptionContinueSearch value 1' $true

    $c1=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    $aC1=@($aNative.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($c1.Count -ne 1 -or $aC1.Count -ne 1 -or
       [int]$c1[0].size_bytes -le 0 -or
       [int]$c1[0].size_bytes -ne [int]$aC1[0].size_bytes -or
       [string]$c1[0].bytes_hex -cne [string]$aC1[0].bytes_hex){
        throw 'B.2 changed the inherited C3.1 observer personality leaf bytes from the exact A predecessor.'
    }
    $c1Length=[int]$c1[0].size_bytes
    $c1Off=Convert-Rva ([UInt32]$c1[0].rva) $c1Length $pe.Sections $pe.Bytes.Length
    $c1Hex=([BitConverter]::ToString([byte[]]$pe.Bytes[$c1Off..($c1Off+$c1Length-1)])).Replace('-','').ToLowerInvariant()
    if($c1Hex -cne [string]$aC1[0].bytes_hex -or @($link.functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'}).Count -ne 0){
        throw 'B.2 raw PE changed the inherited C3.1 observer leaf or incorrectly added it to .pdata.'
    }
    Record-Result 'Inherited C3.1 observer personality leaf is byte-identical to A and remains a leaf without .pdata' $true

    foreach($pair in @(
        [pscustomobject]@{Doc=$native;Names=@('dispatcher_invocation_enabled','native_dispatch_enabled','catch_transfer_enabled','cleanup_execution_enabled','cpuid_executed','xgetbv_executed')},
        [pscustomobject]@{Doc=$landing;Names=@('api_invocation_enabled','api_executed','context_modified','transfer_performed','catch_code_executed','cleanup_executed','exception_object_lifecycle_enabled','cpuid_executed','xgetbv_executed')},
        [pscustomobject]@{Doc=$raise;Names=@('dispatcher_invocation_enabled','native_dispatch_enabled','catch_transfer_enabled','cleanup_execution_enabled','cpuid_executed','xgetbv_executed')},
        [pscustomobject]@{Doc=$unwind;Names=@('api_invocation_enabled','api_executed','catch_transfer_enabled','cleanup_execution_enabled','cpuid_executed','xgetbv_executed')}
    )){
        foreach($flag in $pair.Names){if($pair.Doc.PSObject.Properties.Name -contains $flag -and [bool]$pair.Doc.$flag){throw "Forbidden safety flag enabled: $flag"}}
    }
    Record-Result 'RtlUnwindEx, dispatcher, CONTEXT mutation, transfer, landing, cleanup and CPUID/XGETBV remain disabled' $true
    Record-Result 'B.2 proves static callback code only and does not directly invoke the callback or claim dispatcher entry' $true
    $script:b2=[pscustomobject]@{Rva=$cbRva;FunctionId=[string]$cb.function_id;PdataIndex=[int]$cbInfo.runtime_function_index;UnwindRva=[UInt32]$cbInfo.unwind_rva;UnwindSize=[int]$cbInfo.unwind_size_bytes;UnwindFlags=[int]$callbackUnwind.Flags;OwnerUnwindFlags=[int]$ownerUnwind.Flags;OwnerHandlerRva=[UInt32]$ownerUnwind.HandlerRva}
}catch{
    Record-Result 'B.2 positive callback/PE qualification' $false $_.Exception.Message
}

$negativeBase=@'
export fn PersonalityHandlerOwner(string left, string right) {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
fn CatchRoot(int value) { return value + 101; }
fn CatchSiblingHigh(int value) { return value + 102; }
fn CatchSiblingLow(int value) { return value + 103; }
fn CleanupMetadataOnly(int value) { return value + 104; }
'@
$cases=@(
    [pscustomobject]@{Name='reject callback with only three Pointer parameters';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer EstablisherFrame, pointer ContextRecord) { return 1; }';ExpectedError='B.2 nonleaf callback must declare exactly four Pointer parameters in the Windows x64 callback slot order.'},
    [pscustomobject]@{Name='reject Integer callback parameter';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, int EstablisherFrame, pointer ContextRecord, pointer DispatcherContext) { return 1; }';ExpectedError='B.2 callback parameters must be Pointer ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext in that exact order.'},
    [pscustomobject]@{Name='reject wrong callback parameter order';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer ContextRecord, pointer EstablisherFrame, pointer DispatcherContext) { return 1; }';ExpectedError='B.2 callback parameters must be Pointer ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext in that exact order.'},
    [pscustomobject]@{Name='reject non-exported callback';Suffix='fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer EstablisherFrame, pointer ContextRecord, pointer DispatcherContext) { return 1; }';ExpectedError='B.2 nonleaf callback must be an explicit DLL export.'},
    [pscustomobject]@{Name='reject wrong callback disposition';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer EstablisherFrame, pointer ContextRecord, pointer DispatcherContext) { return 0; }';ExpectedError='B.2 callback must return the 32-bit EXCEPTION_CONTINUE_SEARCH value 1.'},
    [pscustomobject]@{Name='reject absent callback declaration';Suffix='';ExpectedError='B.2 requires a declared SharnouSehPersonalityNonleaf callback function.'},
    [pscustomobject]@{Name='reject C1 leaf still mapped as EHANDLER';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer EstablisherFrame, pointer ContextRecord, pointer DispatcherContext) { return 1; }';MappedHandler='SharnouSehPersonality';ExpectedError='B.2 EHANDLER map must target SharnouSehPersonalityNonleaf.'},
    [pscustomobject]@{Name='reject missing A landing-contract profile';Suffix='export fn SharnouSehPersonalityNonleaf(pointer ExceptionRecord, pointer EstablisherFrame, pointer ContextRecord, pointer DispatcherContext) { return 1; }';NoLanding=$true;ExpectedError='-EnableNativeSehNonleafCallbackTest requires the DynamicLibrary C3.2.2-A landing-contract profile and all qualified C3.0/C3.1 prerequisites.'}
)
foreach($case in $cases){
    $src=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.shar')
    $out=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.dll')
    $mapPath=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.json')
    $negativeMap=Get-Content -LiteralPath $handlerMapPath -Raw|ConvertFrom-Json
    if($case.PSObject.Properties.Name -contains 'MappedHandler'){$negativeMap.handlers[0].handler_symbol=$case.MappedHandler}
    [IO.File]::WriteAllText($mapPath,($negativeMap|ConvertTo-Json -Depth 8),$utf8)
    [IO.File]::WriteAllText($src,($negativeBase+[string]$case.Suffix+$nl),$utf8)
    $rejected=$false;$reason=''
    try{
        if($case.PSObject.Properties.Name -contains 'NoLanding' -and $case.NoLanding){
            & $compiler -Source $src -Output $out -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehNonleafCallbackTest -UnwindHandlerMapPath $mapPath -UnwindScopeMapPath $scopeMapPath
        } else {
            & $compiler -Source $src -Output $out -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -EnableNativeSehLandingContractTest -EnableNativeSehNonleafCallbackTest -UnwindHandlerMapPath $mapPath -UnwindScopeMapPath $scopeMapPath
        }
    }catch{$rejected=$true;$reason=[string]$_.Exception.Message}
    $noOutput=-not(Test-Path -LiteralPath $out)
    $expectedErrorMatched=$rejected -and $reason -ceq [string]$case.ExpectedError
    if($expectedErrorMatched -and $noOutput){Record-Result $case.Name $true $reason}
    else{
        if(Test-Path -LiteralPath $out){Remove-Item -LiteralPath $out -Force}
        Record-Result $case.Name $false ('Expected compiler diagnostic: '+[string]$case.ExpectedError+'; actual: '+$(if($rejected){$reason}else{'no compiler rejection'})+'; output_absent='+$noOutput)
    }
    foreach($path in @($src,$out,$mapPath)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
}

$expected=16+8
$total=$script:passed+$script:failed
Write-Host ('B.2 nonleaf callback qualification: '+$script:passed+' passed, '+$script:failed+' failed, '+$total+' total.')
if($total -ne $expected -or $script:failed -ne 0){throw ('B.2 expected '+$expected+' passing assertions; actual '+$script:passed+'/'+$total+'.')}
if(-not(Get-Variable -Name b2 -Scope Script -ErrorAction SilentlyContinue)){throw 'B.2 generated PE evidence was not established.'}
$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.C322B2.NONLEAF_CALLBACK_EVIDENCE'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.2'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$head
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    disposition='PASS_B2_NONLEAF_CALLBACK_STATIC_PE_ABI'
    test_count=$total
    passed=$script:passed
    failed=$script:failed
    assertions=@($script:assertions.ToArray())
    callback_symbol='SharnouSehPersonalityNonleaf'
    callback_rva=$script:b2.Rva
    callback_function_id=$script:b2.FunctionId
    callback_pdata_index=$script:b2.PdataIndex
    callback_unwind_rva=$script:b2.UnwindRva
    callback_unwind_size_bytes=$script:b2.UnwindSize
    callback_unwind_flags=$script:b2.UnwindFlags
    owner_unwind_flags=$script:b2.OwnerUnwindFlags
    owner_unwind_handler_rva=$script:b2.OwnerHandlerRva
    callback_parameter_types=@('Pointer','Pointer','Pointer','Pointer')
    callback_argument_registers=@('RCX','RDX','R8','R9')
    callback_returns_exception_continue_search=$true
    c3_1_observer_personality_leaf_bytes=[string]$c1[0].bytes_hex
    c3_1_observer_leaf_unchanged_from_a=$true
    dispatcher_invocation_enabled=$false
    direct_callback_invocation_performed=$false
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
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
    ledger_sha256=(Get-Sha256 ($dll+'.nc3b3a.json'))
    link_map_sha256=(Get-Sha256 ($dll+'.unwind-linkmap.json'))
    native_manifest_sha256=(Get-Sha256 ($dll+'.native-seh-personality.json'))
    landing_contract_sha256=(Get-Sha256 ($dll+'.native-seh-landing-contract.json'))
    raise_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-raiseexception-callsite.json'))
    unwind_callsite_sha256=(Get-Sha256 ($dll+'.native-seh-rtlunwindex-callsite.json'))
    generated_pe_bytes=[int64](Get-Item -LiteralPath $dll).Length
    generated_pe_sha256=(Get-Sha256 $dll)
}
[IO.File]::WriteAllText($reportPath,(($evidence|ConvertTo-Json -Depth 32)+[Environment]::NewLine),$utf8)
Write-Host ('B.2 evidence: PASS; tests='+$total+'; PE SHA-256='+$evidence.generated_pe_sha256)
