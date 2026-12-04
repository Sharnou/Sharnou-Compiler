[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$build=Join-Path $repoRoot 'Build\NC3B\UnwindEncoder'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$testRoot=Join-Path $repoRoot 'Build\NC3B\PEExceptionIntegration'
$script:passed=0
$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
$utf8=[Text.UTF8Encoding]::new($false)

function Record-Result {
    param([string]$Name,[bool]$Success,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host "PASS: $Name"}
    else{$script:failed++;Write-Host "FAIL: $Name - $Detail"}
}
function Get-U16 { param([byte[]]$Bytes,[int]$Offset) if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){throw "U16 read outside file: $Offset"}; [UInt16][BitConverter]::ToUInt16($Bytes,$Offset) }
function Get-U32 { param([byte[]]$Bytes,[int]$Offset) if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){throw "U32 read outside file: $Offset"}; [UInt32][BitConverter]::ToUInt32($Bytes,$Offset) }
function Set-U16 { param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value) if($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length){throw "U16 write outside file: $Offset"}; [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2) }
function Set-U32 { param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value) if($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length){throw "U32 write outside file: $Offset"}; [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4) }
function Get-Hash { param([byte[]]$Bytes) $sha=[Security.Cryptography.SHA256]::Create();try{([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()} }
function Read-ImageLayout {
    param([string]$Path)
    $bytes=[IO.File]::ReadAllBytes($Path)
    if($bytes.Length -lt 0x400 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'MZ header missing'}
    $pe=[int](Get-U32 -Bytes $bytes -Offset 0x3C)
    if($bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45){throw 'PE signature missing'}
    $optional=$pe+24;$optionalSize=[int](Get-U16 -Bytes $bytes -Offset ($pe+20))
    $sectionCount=[int](Get-U16 -Bytes $bytes -Offset ($pe+6));$table=$optional+$optionalSize
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$table+($i*40)
        $name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            name=$name;header=$h;virtual_size=[UInt32](Get-U32 $bytes ($h+8));rva=[UInt32](Get-U32 $bytes ($h+12))
            raw_size=[UInt32](Get-U32 $bytes ($h+16));raw_pointer=[UInt32](Get-U32 $bytes ($h+20))
            characteristics=[UInt32](Get-U32 $bytes ($h+36))
        })
    }
    $map=@{};foreach($section in $sections){$map[$section.name]=$section}
    return [pscustomobject]@{
        bytes=$bytes;pe=$pe;optional=$optional;optional_size=$optionalSize;section_table=$table
        section_count=$sectionCount;sections=$sections.ToArray();map=$map
        exception_rva=[UInt32](Get-U32 $bytes ($optional+136))
        exception_size=[UInt32](Get-U32 $bytes ($optional+140))
    }
}
function Convert-RvaToOffset {
    param([object]$Layout,[UInt64]$Rva,[UInt64]$Size)
    foreach($section in $Layout.sections){
        if($Rva -ge $section.rva -and ($Rva+$Size) -le ([UInt64]$section.rva+[UInt64]$section.raw_size)){
            $offset=[UInt64]$section.raw_pointer+($Rva-[UInt64]$section.rva)
            if(($offset+$Size) -gt $Layout.bytes.Length){throw 'RVA not file backed'}
            return [int]$offset
        }
    }
    throw ('RVA 0x{0:X8} is outside raw sections.' -f $Rva)
}
function Invoke-PEVerify {
    param([string]$Path,[string]$Kind)
    & $verifier -Path $Path -ImageKind $Kind
    if(-not $?) { throw 'PE verifier returned failure' }
}
function Invoke-Mutant {
    param([string]$Name,[scriptblock]$Mutation)
    $path=Join-Path $testRoot ("mutant-"+$Name+".dll")
    try{
        $bytes=[IO.File]::ReadAllBytes($dllPath)
        $layout=Read-ImageLayout -Path $dllPath
        & $Mutation $bytes $layout
        [IO.File]::WriteAllBytes($path,$bytes)
        $accepted=$false;$detail=''
        try{Invoke-PEVerify -Path $path -Kind DynamicLibrary;$accepted=$true}catch{$detail=$_.Exception.Message}
        Record-Result -Name ("Independent PE verifier rejects "+$Name) -Success (-not $accepted) -Detail $detail
    }catch{Record-Result -Name ("Mutation "+$Name+" is rejected") -Success $false -Detail $_.Exception.Message}
    finally{if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
}
function Test-PositiveImage {
    param([string]$Path,[string]$Kind,[int]$ExpectedSections,[int]$ExpectedRecords)
    $layout=Read-ImageLayout -Path $Path
    $expectedNames=if($Kind -eq 'DynamicLibrary'){@('.text','.rdata','.idata','.reloc','.edata','.pdata','.xdata')}else{@('.text','.rdata','.idata','.reloc','.pdata','.xdata')}
    Record-Result -Name "$Kind section count and legacy-plus-unwind order" -Success ($layout.section_count -eq $ExpectedSections -and (($layout.sections | ForEach-Object {$_.name}) -join ',') -ceq ($expectedNames -join ','))
    Record-Result -Name "$Kind Exception Directory index 3 matches .pdata exactly" -Success ($layout.exception_rva -eq $layout.map['.pdata'].rva -and $layout.exception_size -eq $ExpectedRecords*12 -and $layout.map['.pdata'].virtual_size -eq $ExpectedRecords*12)
    Record-Result -Name "$Kind .pdata and .xdata section characteristics are RO initialized data" -Success ((($layout.map['.pdata'].characteristics -band 0x40000040) -eq 0x40000040) -and (($layout.map['.pdata'].characteristics -band 0xA0000000) -eq 0) -and (($layout.map['.xdata'].characteristics -band 0x40000040) -eq 0x40000040) -and (($layout.map['.xdata'].characteristics -band 0xA0000000) -eq 0))
    Record-Result -Name "$Kind .pdata raw size is file-aligned and virtual size is a 12-byte multiple" -Success (($layout.map['.pdata'].raw_size % 0x200) -eq 0 -and ($layout.map['.pdata'].virtual_size % 12) -eq 0)
    Record-Result -Name "$Kind .xdata starts at DWORD-aligned RVA" -Success (($layout.map['.xdata'].rva % 4) -eq 0)
    $pdataOffset=Convert-RvaToOffset -Layout $layout -Rva $layout.map['.pdata'].rva -Size $layout.map['.pdata'].virtual_size
    $xdataOffset=Convert-RvaToOffset -Layout $layout -Rva $layout.map['.xdata'].rva -Size $layout.map['.xdata'].virtual_size
    $previousBegin=[UInt64]0;$previousEnd=[UInt64]0;$valid=$true
    for($i=0;$i -lt $ExpectedRecords;$i++){
        $off=$pdataOffset+($i*12)
        $begin=[UInt64](Get-U32 $layout.bytes $off);$end=[UInt64](Get-U32 $layout.bytes ($off+4));$unwind=[UInt64](Get-U32 $layout.bytes ($off+8))
        if($begin -lt $layout.map['.text'].rva -or $end -le $begin -or $end -gt ([UInt64]$layout.map['.text'].rva+$layout.map['.text'].virtual_size)){ $valid=$false }
        if($i -gt 0 -and ($begin -lt $previousBegin -or $begin -lt $previousEnd)){ $valid=$false }
        if(($unwind % 4) -ne 0 -or $unwind -lt $layout.map['.xdata'].rva -or $unwind -ge ($layout.map['.xdata'].rva+$layout.map['.xdata'].virtual_size)){ $valid=$false }
        $uoff=$xdataOffset+($unwind-$layout.map['.xdata'].rva)
        if(($layout.bytes[$uoff] -band 7) -ne 1 -or ($layout.bytes[$uoff] -shr 3) -ne 0){$valid=$false}
        $previousBegin=$begin;$previousEnd=$end
    }
    Record-Result -Name "$Kind RUNTIME_FUNCTION entries are sorted, bounded and reference valid Version-1 UNWIND_INFO" -Success $valid
    $relocRva=[UInt32](Get-U32 $layout.bytes ($layout.optional+152))
    $relocSize=[UInt32](Get-U32 $layout.bytes ($layout.optional+156))
    Record-Result -Name "$Kind legacy Base Relocation directory remains bound to .reloc" -Success ($relocRva -eq $layout.map['.reloc'].rva -and $relocSize -eq 12)
    if($Kind -eq 'Executable'){
        $importRva=[UInt32](Get-U32 $layout.bytes ($layout.optional+120))
        Record-Result -Name 'EXE legacy import directory remains inside .idata' -Success ($importRva -ge $layout.map['.idata'].rva -and $importRva -lt ($layout.map['.idata'].rva+$layout.map['.idata'].virtual_size))
    }else{
        Record-Result -Name 'DLL legacy import and IAT directories remain zero' -Success ((Get-U32 $layout.bytes ($layout.optional+120)) -eq 0 -and (Get-U32 $layout.bytes ($layout.optional+124)) -eq 0 -and (Get-U32 $layout.bytes ($layout.optional+208)) -eq 0 -and (Get-U32 $layout.bytes ($layout.optional+212)) -eq 0)
    }
    Invoke-PEVerify -Path $Path -Kind $Kind
}

try{
    if(-not(Test-Path -LiteralPath $verifier -PathType Leaf)){throw 'PE verifier is missing'}
    foreach($required in @('UnwindEncoderProbe.dll','UnwindEncoderEntry.exe')){
        if(-not(Test-Path -LiteralPath (Join-Path $build $required) -PathType Leaf)){throw "Expected preceding exact-head compiler fixture is missing: $required"}
    }
    New-Item -ItemType Directory -Path $testRoot -Force|Out-Null
    $dllPath=Join-Path $build 'UnwindEncoderProbe.dll'
    $exePath=Join-Path $build 'UnwindEncoderEntry.exe'
    Test-PositiveImage -Path $dllPath -Kind DynamicLibrary -ExpectedSections 7 -ExpectedRecords 4
    Test-PositiveImage -Path $exePath -Kind Executable -ExpectedSections 6 -ExpectedRecords 1

    # These are malformed-image parser tests only. No mutation is ever loaded or executed.
    Invoke-Mutant -Name 'exception-directory-rva-zero' -Mutation {param($b,$l) Set-U32 $b ($l.optional+136) 0}
    Invoke-Mutant -Name 'exception-directory-size-not-multiple-of-12' -Mutation {param($b,$l) Set-U32 $b ($l.optional+140) ($l.exception_size+4)}
    Invoke-Mutant -Name 'exception-directory-size-truncated' -Mutation {param($b,$l) Set-U32 $b ($l.optional+140) ($l.exception_size-4)}
    Invoke-Mutant -Name 'exception-directory-rva-misdirected' -Mutation {param($b,$l) Set-U32 $b ($l.optional+136) ($l.exception_rva+4)}
    Invoke-Mutant -Name 'pdata-virtual-size-not-record-multiple' -Mutation {param($b,$l) Set-U32 $b ($l.map['.pdata'].header+8) ($l.map['.pdata'].virtual_size+1)}
    Invoke-Mutant -Name 'runtime-begin-outside-text' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b $o 0}
    Invoke-Mutant -Name 'runtime-end-before-begin' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b ($o+4) ((Get-U32 $b $o)-1)}
    Invoke-Mutant -Name 'runtime-end-outside-text' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b ($o+4) ($l.map['.text'].rva+$l.map['.text'].virtual_size+1)}
    Invoke-Mutant -Name 'unwind-rva-zero' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b ($o+8) 0}
    Invoke-Mutant -Name 'unwind-rva-unaligned' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b ($o+8) ((Get-U32 $b ($o+8))+1)}
    Invoke-Mutant -Name 'unwind-rva-outside-xdata' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 12; Set-U32 $b ($o+8) ($l.map['.xdata'].rva+$l.map['.xdata'].virtual_size+4)}
    Invoke-Mutant -Name 'unwind-version-unsupported' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 4; $b[$x]=2}
    Invoke-Mutant -Name 'unwind-flags-nonzero' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 4; $b[$x]=9}
    Invoke-Mutant -Name 'unwind-code-offset-zero' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 8; $b[$x+4]=0}
    Invoke-Mutant -Name 'unwind-count-of-codes-zero' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 4; $b[$x+2]=0}
    Invoke-Mutant -Name 'unwind-opcode-reserved' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 8; $b[$x+5]=(($b[$x+5] -band 0xF0)-bor 0x06)}
    Invoke-Mutant -Name 'unwind-frame-register-invalid' -Mutation {param($b,$l) $x=Convert-RvaToOffset $l $l.map['.xdata'].rva 4; $b[$x+3]=(($b[$x+3] -band 0xF0)-bor 4)}
    Invoke-Mutant -Name 'pdata-section-writable' -Mutation {param($b,$l) Set-U32 $b ($l.map['.pdata'].header+36) ([UInt32]3221225536)}
    Invoke-Mutant -Name 'xdata-section-executable' -Mutation {param($b,$l) Set-U32 $b ($l.map['.xdata'].header+36) 0x60000040}
    Invoke-Mutant -Name 'section-count-mismatched' -Mutation {param($b,$l) Set-U16 $b ($l.pe+6) 6}
    Invoke-Mutant -Name 'section-order-swapped' -Mutation {param($b,$l) $a=$l.map['.pdata'].header;$c=$l.map['.xdata'].header;$tmp=[byte[]]::new(40);[Buffer]::BlockCopy($b,$a,$tmp,0,40);[Buffer]::BlockCopy($b,$c,$b,$a,40);[Buffer]::BlockCopy($tmp,0,$b,$c,40)}
    Invoke-Mutant -Name 'pdata-records-unsorted' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$tmp=[byte[]]::new(12);[Buffer]::BlockCopy($b,$o,$tmp,0,12);[Buffer]::BlockCopy($b,$o+12,$b,$o,12);[Buffer]::BlockCopy($tmp,0,$b,$o+12,12)}
    Invoke-Mutant -Name 'pdata-ranges-overlap' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$first=[UInt32](Get-U32 $b $o);Set-U32 $b ($o+12) ($first+1)}
    Invoke-Mutant -Name 'pdata-record-duplicate-begin' -Mutation {param($b,$l) $o=Convert-RvaToOffset $l $l.map['.pdata'].rva 24;$first=[UInt32](Get-U32 $b $o);Set-U32 $b ($o+12) $first}
    Invoke-Mutant -Name 'xdata-raw-pointer-beyond-file' -Mutation {param($b,$l) Set-U32 $b ($l.map['.xdata'].header+20) ([UInt32]($b.Length+0x200))}
    Invoke-Mutant -Name 'legacy-relocation-directory-drift' -Mutation {param($b,$l) Set-U32 $b ($l.optional+156) 16}

    $total=$script:passed+$script:failed
    $evidence=[pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B3C_PE_EXCEPTION_INTEGRATION_EVIDENCE'
        schema_version='1.0.0'
        repository='Sharnou/Sharnou-Compiler'
        source_head_sha=(& git -C $repoRoot rev-parse HEAD).Trim()
        runner_os=[string]$env:RUNNER_OS
        passed=$script:passed;failed=$script:failed;total=$total
        dll_sha256=(Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
        exe_sha256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLowerInvariant()
        assertions=$script:assertions.ToArray()
        explicit_nonclaims=@('mutated PE fixtures were never executed','no Windows OS virtual-unwind qualification in this milestone','no CPUID or XGETBV execution')
        result=if($script:failed -eq 0 -and $total -ge 20){'PASS_NC3B3C_PE_EXCEPTION_INTEGRATION'}else{'FAIL_NC3B3C_PE_EXCEPTION_INTEGRATION'}
    }
    $evidencePath=Join-Path $testRoot 'nc3b3c-pe-exception-integration-evidence.json'
    [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 24),$utf8)
    Write-Host ("NC.3B.3C PE exception integration tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,$total)
    Write-Host "Evidence: $evidencePath"
    if($script:failed -ne 0 -or $total -lt 20){throw 'NC.3B.3C PE exception integration gate failed.'}
}catch{
    if($script:failed -eq 0){$script:failed=1}
    Write-Host ("NC.3B.3C PE exception integration tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,($script:passed+$script:failed))
    Write-Error $_
    exit 1
}
