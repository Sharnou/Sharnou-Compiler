[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$verifier=Join-Path $repoRoot 'Tools\NC3B3DIndependentPEUnwindVerify.ps1'
$schemaPath=Join-Path $repoRoot 'Schemas\NC3B\PE-Unwind-Verifier-Report-v1.schema.json'
$testRoot=Join-Path $repoRoot 'Build\NC3B\IndependentPEUnwind'
$mutationRoot=Join-Path $testRoot 'mutations'
$utf8=[Text.UTF8Encoding]::new($false)
$script:passed=0
$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$script:positiveCases=[Collections.Generic.List[object]]::new()
$script:mutations=[Collections.Generic.List[object]]::new()
$script:firstReport=$null
$script:head=(& git -C $repoRoot rev-parse HEAD).Trim()

function Record-Result {
    param([string]$Name,[bool]$Success,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host "PASS: $Name"}
    else{$script:failed++;Write-Host "FAIL: $Name - $Detail"}
}
function Get-TestHash {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Get-TestHex {
    param([byte[]]$Bytes)
    return ([BitConverter]::ToString($Bytes)).Replace('-','').ToLowerInvariant()
}
function Get-U16 {
    param([byte[]]$Bytes,[int]$Offset)
    if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){throw "Test U16 read outside file at $Offset"}
    return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Get-U32 {
    param([byte[]]$Bytes,[int]$Offset)
    if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){throw "Test U32 read outside file at $Offset"}
    return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
}
function Set-U16 {
    param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value)
    if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){throw "Test U16 write outside file at $Offset"}
    $before=[byte[]]::new(2);[Buffer]::BlockCopy($Bytes,$Offset,$before,0,2)
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2)
    return [pscustomobject]@{offset=$Offset;before_hex=(Get-TestHex $before);after_hex=(Get-TestHex ([byte[]]$Bytes[$Offset..($Offset+1)]))}
}
function Set-U32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){throw "Test U32 write outside file at $Offset"}
    $before=[byte[]]::new(4);[Buffer]::BlockCopy($Bytes,$Offset,$before,0,4)
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
    return [pscustomobject]@{offset=$Offset;before_hex=(Get-TestHex $before);after_hex=(Get-TestHex ([byte[]]$Bytes[$Offset..($Offset+3)]))}
}
function Set-Byte {
    param([byte[]]$Bytes,[int]$Offset,[byte]$Value)
    if($Offset -lt 0 -or $Offset -ge $Bytes.Length){throw "Test byte write outside file at $Offset"}
    $before=[byte]$Bytes[$Offset];$Bytes[$Offset]=$Value
    return [pscustomobject]@{offset=$Offset;before_hex=('{0:X2}' -f $before).ToLowerInvariant();after_hex=('{0:X2}' -f $Value).ToLowerInvariant()}
}
function Read-ImageLayout {
    param([byte[]]$Bytes)
    $pe=[int](Get-U32 -Bytes $Bytes -Offset 0x3C)
    $optional=$pe+24
    $sectionCount=[int](Get-U16 -Bytes $Bytes -Offset ($pe+6))
    $sectionTable=$optional+[int](Get-U16 -Bytes $Bytes -Offset ($pe+20))
    $sections=[Collections.Generic.List[object]]::new()
    $map=@{}
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$sectionTable+($i*40)
        if(($h+40) -gt $Bytes.Length){throw 'Fixture section header outside image'}
        $name=[Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $section=[pscustomobject]@{
            name=$name;header=$h
            virtual_size=[UInt32](Get-U32 $Bytes ($h+8))
            rva=[UInt32](Get-U32 $Bytes ($h+12))
            raw_size=[UInt32](Get-U32 $Bytes ($h+16))
            raw_pointer=[UInt32](Get-U32 $Bytes ($h+20))
            characteristics=[UInt32](Get-U32 $Bytes ($h+36))
        }
        $sections.Add($section);$map[$name]=$section
    }
    return [pscustomobject]@{
        bytes=$Bytes;pe=$pe;optional=$optional;section_count=$sectionCount;section_table=$sectionTable
        map=$map;sections=$sections.ToArray()
        exception_rva=[UInt32](Get-U32 $Bytes ($optional+136))
        exception_size=[UInt32](Get-U32 $Bytes ($optional+140))
    }
}
function Convert-RvaToOffset {
    param([object]$Layout,[UInt64]$Rva,[UInt64]$Length)
    foreach($section in $Layout.sections){
        if($Rva -ge $section.rva -and ($Rva+$Length) -le ([UInt64]$section.rva+[UInt64]$section.virtual_size) -and
            ($Rva+$Length) -le ([UInt64]$section.rva+[UInt64]$section.raw_size)){
            $offset=[UInt64]$section.raw_pointer+($Rva-[UInt64]$section.rva)
            if(($offset+$Length) -gt $Layout.bytes.Length){throw 'Fixture RVA not raw backed'}
            return [int]$offset
        }
    }
    throw ('Fixture RVA 0x{0:X8} is not raw backed.' -f $Rva)
}
function Invoke-IndependentVerify {
    param([string]$Image,[string]$Ledger,[string]$LinkMap='',[string]$Report='')
    $args=@('-ImagePath',$Image,'-LedgerPath',$Ledger,'-ExpectedHeadSha',$script:head)
    if(-not [string]::IsNullOrWhiteSpace($LinkMap)){$args+=@('-LinkMapPath',$LinkMap)}
    if(-not [string]::IsNullOrWhiteSpace($Report)){$args+=@('-ReportPath',$Report)}
    return (& $verifier @args)
}
function Invoke-Mutant {
    param([string]$Name,[scriptblock]$Mutation,[string]$Source=$script:dllPath)
    $bytes=[IO.File]::ReadAllBytes($Source)
    $layout=Read-ImageLayout -Bytes $bytes
    $change=& $Mutation $bytes $layout
    if($null -eq $change){throw "Mutation '$Name' did not produce byte-change metadata"}
    $mutantPath=Join-Path $mutationRoot ("mutant-"+$Name+".dll")
    $ledgerSource=$Source+'.nc3b3a.json'
    if(-not(Test-Path -LiteralPath $ledgerSource -PathType Leaf)){throw "Missing source ownership ledger for mutation: $ledgerSource"}
    try{
        [IO.File]::WriteAllBytes($mutantPath,$bytes)
        [IO.File]::Copy($ledgerSource,$mutantPath+'.nc3b3a.json',$true)
        $rejected=$false;$diagnostic=''
        try{ $null=Invoke-IndependentVerify -Image $mutantPath -Ledger ($mutantPath+'.nc3b3a.json') }
        catch{$rejected=$true;$diagnostic=$_.Exception.Message}
        Record-Result -Name "Reject malformed PE mutation: $Name" -Success $rejected -Detail $diagnostic
        if(-not $rejected){throw "Independent verifier accepted malformed mutation '$Name'."}
        $script:mutations.Add([pscustomobject]@{
            case_id=$Name;offset=[int]$change.offset;before_hex=[string]$change.before_hex;after_hex=[string]$change.after_hex
            rejected=$true;diagnostic=$diagnostic;sha256=(Get-TestHash -Bytes $bytes)
        })
    }finally{
        foreach($p in @($mutantPath,$mutantPath+'.nc3b3a.json')){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}
    }
}
try{
    if(-not(Test-Path -LiteralPath $verifier -PathType Leaf) -or -not(Test-Path -LiteralPath $schemaPath -PathType Leaf)){throw 'Independent verifier or report schema is missing.'}
    $schema=Get-Content -LiteralPath $schemaPath -Raw|ConvertFrom-Json
    Record-Result -Name 'NC.3B.3D report JSON schema parses and has a closed root object' -Success ($schema.type -ceq 'object' -and $schema.additionalProperties -eq $false)
    $head=(& git -C $repoRoot rev-parse HEAD).Trim()
    if($head -notmatch '^[a-fA-F0-9]{40}$' -or $env:SHARNOU_EXACT_HEAD_SHA -cne $head){throw "NC.3B.3D exact-head binding mismatch: $head"}
    New-Item -ItemType Directory -Path $testRoot -Force|Out-Null
    New-Item -ItemType Directory -Path $mutationRoot -Force|Out-Null

    $positive=@(
        [pscustomobject]@{id='multi-function-dll';path=(Join-Path $repoRoot 'Build\NC3B\UnwindEncoder\UnwindEncoderProbe.dll');kind='DynamicLibrary'},
        [pscustomobject]@{id='entry-executable';path=(Join-Path $repoRoot 'Build\NC3B\UnwindEncoder\UnwindEncoderEntry.exe');kind='Executable'},
        [pscustomobject]@{id='ownership-dll';path=(Join-Path $repoRoot 'Build\NC3B\FunctionOwnership\FunctionOwnershipProbe.dll');kind='DynamicLibrary'},
        [pscustomobject]@{id='ownership-entry';path=(Join-Path $repoRoot 'Build\NC3B\FunctionOwnership\EntryOwnershipProbe.exe');kind='Executable'},
        [pscustomobject]@{id='multi-page-stack-probe';path=(Join-Path $repoRoot 'Build\NC3B\LargeStackFrame.exe');kind='Executable'},
        [pscustomobject]@{id='rbx-callee-preservation';path=(Join-Path $repoRoot 'Build\NC3B\RbxAbi\SharnouRbxAbi.dll');kind='DynamicLibrary'},
        [pscustomobject]@{id='dll-export-profile';path=(Join-Path $repoRoot 'Build\PeDllExports\Sharnou.dll');kind='DynamicLibrary'},
        [pscustomobject]@{id='exe-import-profile';path=(Join-Path $repoRoot 'Build\PeDllExports\ExeControl.exe');kind='Executable'},
        [pscustomobject]@{id='string-pointer-length-abi';path=(Join-Path $repoRoot 'Build\StringPointerLengthAbi\StringPointerLengthAbi.exe');kind='Executable'},
        [pscustomobject]@{id='stage7a-function-control-flow';path=(Join-Path $repoRoot 'Build\Stage7A\FunctionControlFlow.exe');kind='Executable'}
    )
    foreach($fixture in $positive){
        if(-not(Test-Path -LiteralPath $fixture.path -PathType Leaf)){Record-Result -Name "Positive PE fixture exists: $($fixture.id)" -Success $false -Detail $fixture.path;continue}
        try{
            $reportPath=Join-Path $testRoot ($fixture.id+'.independent-report.json')
            $null=Invoke-IndependentVerify -Image $fixture.path -Ledger ($fixture.path+'.nc3b3a.json') -LinkMap ($fixture.path+'.unwind-linkmap.json') -Report $reportPath
            $report=Get-Content -LiteralPath $reportPath -Raw|ConvertFrom-Json
            if($report.image_kind -cne $fixture.kind -or $report.result -cne 'PASS'){throw "Parser report kind/result mismatch for $($fixture.id)"}
            Record-Result -Name "Independent raw-byte PE/unwind parse: $($fixture.id)" -Success $true
            $script:positiveCases.Add([pscustomobject]@{case_id=$fixture.id;passed=$true;pe_sha256=(Get-TestHash -Bytes ([IO.File]::ReadAllBytes($fixture.path)))})
            if($null -eq $script:firstReport){$script:firstReport=$report}
        }catch{
            Record-Result -Name "Independent raw-byte PE/unwind parse: $($fixture.id)" -Success $false -Detail $_.Exception.Message
        }
    }
    $script:dllPath=Join-Path $repoRoot 'Build\NC3B\UnwindEncoder\UnwindEncoderProbe.dll'
    if(-not(Test-Path -LiteralPath $script:dllPath -PathType Leaf)){throw 'Primary four-function DLL fixture is unavailable for adversarial mutation tests.'}
    $layout=Read-ImageLayout -Bytes ([IO.File]::ReadAllBytes($script:dllPath))
    $pdataOffset=Convert-RvaToOffset -Layout $layout -Rva $layout.map['.pdata'].rva -Length $layout.map['.pdata'].virtual_size
    $xdataOffset=Convert-RvaToOffset -Layout $layout -Rva $layout.map['.xdata'].rva -Length $layout.map['.xdata'].virtual_size
    $firstBegin=[UInt32](Get-U32 ([IO.File]::ReadAllBytes($script:dllPath)) $pdataOffset)
    $firstEnd=[UInt32](Get-U32 ([IO.File]::ReadAllBytes($script:dllPath)) ($pdataOffset+4))
    $firstUnwind=[UInt32](Get-U32 ([IO.File]::ReadAllBytes($script:dllPath)) ($pdataOffset+8))
    $dllBytes=[IO.File]::ReadAllBytes($script:dllPath)
    $firstUnwindOffset=Convert-RvaToOffset -Layout $layout -Rva $firstUnwind -Length 4
    $firstCodeCount=[int]$dllBytes[$firstUnwindOffset+2]
    $firstOperationOffset=$firstUnwindOffset+4
    $firstWord=[UInt16](Get-U16 $dllBytes $firstOperationOffset)
    $secondWord=[UInt16](Get-U16 $dllBytes ($firstOperationOffset+2))
    $oddRecord=$null
    $largeAllocRecord=$null
    for($i=0;$i -lt [int]($layout.exception_size/12);$i++){
        $p=$pdataOffset+($i*12)
        $u=[UInt32](Get-U32 $dllBytes ($p+8))
        $uoff=Convert-RvaToOffset -Layout $layout -Rva $u -Length 4
        $count=[int]$dllBytes[$uoff+2]
        $record=[pscustomobject]@{p=$p;unwindRva=$u;unwindOffset=$uoff;count=$count}
        if(($count%2) -eq 1 -and $null -eq $oddRecord){$oddRecord=$record}
        $slot=0
        while($slot -lt $count){
            $w=[UInt16](Get-U16 $dllBytes ($uoff+4+($slot*2)))
            $opByte=[int]($w -shr 8);$op=$opByte -band 0x0F;$opInfo=($opByte -shr 4) -band 0x0F
            if($op -eq 1 -and $null -eq $largeAllocRecord){$largeAllocRecord=[pscustomobject]@{record=$record;slot=$slot;opInfo=$opInfo}}
            $slots=if($op -eq 1 -and $opInfo -eq 0){1}elseif($op -eq 1 -and $opInfo -eq 1){2}elseif($op -eq 4){1}elseif($op -eq 5){2}else{0}
            $slot+=1+$slots
        }
    }
    if($null -eq $oddRecord -or $null -eq $largeAllocRecord){throw 'Mutation seed lacks an odd-slot record or ALLOC_LARGE operation.'}

    Invoke-Mutant -Name 'invalid-mz-signature' -Mutation {param($b,$l) Set-Byte $b 0 0}
    Invoke-Mutant -Name 'invalid-pe-signature' -Mutation {param($b,$l) $pe=[int](Get-U32 $b 0x3C);Set-Byte $b $pe 0}
    Invoke-Mutant -Name 'non-amd64-machine' -Mutation {param($b,$l) $pe=[int](Get-U32 $b 0x3C);Set-U16 $b ($pe+4) 0x014C}
    Invoke-Mutant -Name 'non-pe32plus-optional-header' -Mutation {param($b,$l) $pe=[int](Get-U32 $b 0x3C);Set-U16 $b ($pe+24) 0x010B}
    Invoke-Mutant -Name 'truncated-section-table' -Mutation {param($b,$l) Set-U16 $b ($l.pe+6) 0xFFFF}
    Invoke-Mutant -Name 'duplicate-pdata-section-name' -Mutation {param($b,$l) $h=$l.map['.xdata'].header;$old=[byte[]]$b[$h..($h+7)];$name=[Text.Encoding]::ASCII.GetBytes('.pdata');[Array]::Clear($b,$h,8);[Buffer]::BlockCopy($name,0,$b,$h,$name.Length);[pscustomobject]@{offset=$h;before_hex=(Get-TestHex $old);after_hex=(Get-TestHex ([byte[]]$b[$h..($h+7)]))}}
    Invoke-Mutant -Name 'missing-xdata-section' -Mutation {param($b,$l) $h=$l.map['.xdata'].header;$old=[byte[]]$b[$h..($h+7)];$name=[Text.Encoding]::ASCII.GetBytes('.xxdata');[Array]::Clear($b,$h,8);[Buffer]::BlockCopy($name,0,$b,$h,$name.Length);[pscustomobject]@{offset=$h;before_hex=(Get-TestHex $old);after_hex=(Get-TestHex ([byte[]]$b[$h..($h+7)]))}}
    Invoke-Mutant -Name 'writable-xdata' -Mutation {param($b,$l) Set-U32 $b ($l.map['.xdata'].header+36) ([UInt32]3221225536)}
    Invoke-Mutant -Name 'exception-directory-rva-outside-image' -Mutation {param($b,$l) Set-U32 $b ($l.optional+136) 0x7FFFFFFF}
    Invoke-Mutant -Name 'exception-size-not-multiple-of-12' -Mutation {param($b,$l) Set-U32 $b ($l.optional+140) ($l.exception_size+4)}
    Invoke-Mutant -Name 'exception-directory-points-to-xdata' -Mutation {param($b,$l) Set-U32 $b ($l.optional+136) $l.map['.xdata'].rva}
    Invoke-Mutant -Name 'exception-directory-exceeds-pdata' -Mutation {param($b,$l) Set-U32 $b ($l.optional+140) ($l.map['.pdata'].virtual_size+12)}
    Invoke-Mutant -Name 'runtime-begin-equals-end' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;$begin=Get-U32 $b $o;Set-U32 $b ($o+4) $begin}
    Invoke-Mutant -Name 'runtime-begin-greater-than-end' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;$end=Get-U32 $b ($o+4);Set-U32 $b $o ($end+1)}
    Invoke-Mutant -Name 'runtime-records-unsorted' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$tmp=[byte[]]::new(12);[Buffer]::BlockCopy($b,$o,$tmp,0,12);[Buffer]::BlockCopy($b,$o+12,$b,$o,12);[Buffer]::BlockCopy($tmp,0,$b,$o+12,12);[pscustomobject]@{offset=$o;before_hex='record0+record1';after_hex='record1+record0'}}
    Invoke-Mutant -Name 'runtime-record-duplicate-begin' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$begin=Get-U32 $b $o;Set-U32 $b ($o+12) $begin}
    Invoke-Mutant -Name 'runtime-ranges-overlap' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$begin=Get-U32 $b $o;Set-U32 $b ($o+12) ($begin+1)}
    Invoke-Mutant -Name 'runtime-begin-outside-text' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;Set-U32 $b $o 0}
    Invoke-Mutant -Name 'unwinddata-unaligned' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;$u=Get-U32 $b ($o+8);Set-U32 $b ($o+8) ($u+1)}
    Invoke-Mutant -Name 'unwinddata-outside-xdata' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;Set-U32 $b ($o+8) ($l.map['.xdata'].rva+$l.map['.xdata'].virtual_size+4)}
    Invoke-Mutant -Name 'truncated-unwind-header' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12;Set-U32 $b ($o+8) ($l.map['.xdata'].rva+$l.map['.xdata'].virtual_size-2)}
    Invoke-Mutant -Name 'unsupported-unwind-version' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $oddRecord.unwindRva 4;Set-Byte $b $x 2}
    Invoke-Mutant -Name 'unsupported-unwind-flags' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $oddRecord.unwindRva 4;Set-Byte $b $x 9}
    Invoke-Mutant -Name 'truncated-unwind-code-array' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $oddRecord.unwindRva 4;Set-Byte $b ($x+2) 255}
    Invoke-Mutant -Name 'nonzero-unwind-alignment-slot' -Mutation {param($b,$l) $x=$oddRecord.unwindOffset+4+(2*$oddRecord.count);Set-U16 $b $x 1}
    Invoke-Mutant -Name 'unsupported-unwind-opcode' -Mutation {param($b,$l) $x=$oddRecord.unwindOffset+5;$old=[byte]$b[$x];$new=[byte](($old -band 0xF0)-bor 0x06);Set-Byte $b $x $new}
    Invoke-Mutant -Name 'truncated-alloc-large-operand' -Mutation {param($b,$l) $x=$largeAllocRecord.record.unwindOffset+2;Set-Byte $b ($largeAllocRecord.record.unwindOffset+2) ([byte]($largeAllocRecord.record.count - 1))}
    Invoke-Mutant -Name 'codeoffset-exceeds-prologue' -Mutation {param($b,$l) $x=$oddRecord.unwindOffset+4;Set-Byte $b $x 255}
    Invoke-Mutant -Name 'frame-register-invalid' -Mutation {param($b,$l) $x=$oddRecord.unwindOffset+3;$old=[byte]$b[$x];Set-Byte $b $x ([byte](($old -band 0xF0)-bor 4))}
    Invoke-Mutant -Name 'frame-offset-invalid' -Mutation {param($b,$l) $x=$oddRecord.unwindOffset+3;$old=[byte]$b[$x];Set-Byte $b $x ([byte](($old -band 0x0F)-bor 0xE0))}
    Invoke-Mutant -Name 'xdata-raw-pointer-past-file' -Mutation {param($b,$l) Set-U32 $b ($l.map['.xdata'].header+20) ([UInt32]($b.Length+0x200))}
    Invoke-Mutant -Name 'size-of-image-mismatch' -Mutation {param($b,$l) Set-U32 $b ($l.optional+56) ((Get-U32 $b ($l.optional+56))+0x1000)}
    Invoke-Mutant -Name 'base-relocation-directory-outside-reloc' -Mutation {param($b,$l) Set-U32 $b ($l.optional+152) 0x7FFFFFFF}

    $mutantLink=$dllPath+'.unwind-linkmap.json'
    $badLink=Join-Path $mutationRoot 'bad-linkmap.json'
    $linkObject=Get-Content -LiteralPath $mutantLink -Raw|ConvertFrom-Json
    $linkObject.pe_sha256=('0'*64)
    [IO.File]::WriteAllText($badLink,($linkObject|ConvertTo-Json -Depth 20),$utf8)
    $mapRejected=$false;$mapDiagnostic=''
    try{$null=Invoke-IndependentVerify -Image $dllPath -Ledger ($dllPath+'.nc3b3a.json') -LinkMap $badLink}
    catch{$mapRejected=$true;$mapDiagnostic=$_.Exception.Message}
    Record-Result -Name 'Reject link-map SHA-256 that disagrees with parsed PE bytes' -Success $mapRejected -Detail $mapDiagnostic
    if($mapRejected){$script:mutations.Add([pscustomobject]@{case_id='link-map-pe-hash-mismatch';offset=0;before_hex='original';after_hex='0000000000000000000000000000000000000000000000000000000000000000';rejected=$true;diagnostic=$mapDiagnostic;sha256=(Get-TestHash -Bytes ([IO.File]::ReadAllBytes($dllPath)))})}
    Remove-Item -LiteralPath $badLink -Force

    $total=$script:passed+$script:failed
    $first=$script:firstReport
    $evidence=[pscustomobject][ordered]@{
        schema_version=1
        source_commit=$script:head
        verifier_commit=$script:head
        pe_sha256=if($null -ne $first){[string]$first.pe_sha256}else{(Get-TestHash -Bytes ([IO.File]::ReadAllBytes($dllPath)))}
        image_kind=if($null -ne $first){[string]$first.image_kind}else{'DynamicLibrary'}
        pe_parse=if($null -ne $first){$first.pe_parse}else{[pscustomobject]@{machine='AMD64';optional_magic='PE32+';section_count=7;sections=@()}}
        exception_directory=if($null -ne $first){$first.exception_directory}else{[pscustomobject]@{rva=0;size=0;record_count=0}}
        runtime_functions=if($null -ne $first){$first.runtime_functions}else{@()}
        positive_cases=$script:positiveCases.ToArray()
        mutations=$script:mutations.ToArray()
        result=if($script:failed -eq 0 -and $script:positiveCases.Count -ge 6 -and $script:mutations.Count -ge 28){'PASS'}else{'FAIL'}
        assertions=$script:assertions.ToArray()
    }
    $evidencePath=Join-Path $testRoot 'nc3b3d-independent-pe-unwind-evidence.json'
    [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 32),$utf8)
    Write-Host ("NC.3B.3D independent PE unwind verifier tests: {0} passed, {1} failed, {2} total; positive={3}; mutations={4}" -f $script:passed,$script:failed,$total,$script:positiveCases.Count,$script:mutations.Count)
    Write-Host "Evidence: $evidencePath"
    if($script:failed -ne 0 -or $script:positiveCases.Count -lt 6 -or $script:mutations.Count -lt 28){throw 'NC.3B.3D independent verifier qualification failed.'}
}catch{
    if($script:failed -eq 0){$script:failed=1}
    Write-Host ("NC.3B.3D independent PE unwind verifier tests: {0} passed, {1} failed, {2} total" -f $script:passed,$script:failed,($script:passed+$script:failed))
    Write-Error $_
    exit 1
}
