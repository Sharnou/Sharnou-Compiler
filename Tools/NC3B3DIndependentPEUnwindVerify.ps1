[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ImagePath,
    [string]$LedgerPath='',
    [string]$LinkMapPath='',
    [string]$ExpectedHeadSha='',
    [string]$ReportPath=''
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Stop-NC3B3D { param([string]$Message) throw "NC.3B.3D independent PE unwind verifier: $Message" }
function Read-NC3D16 { param([byte[]]$Bytes,[UInt64]$Offset) if(($Offset+2) -gt [UInt64]$Bytes.Length){Stop-NC3B3D "U16 outside image at 0x$('{0:X}' -f $Offset)"}; return [UInt16][BitConverter]::ToUInt16($Bytes,[int]$Offset) }
function Read-NC3D32 { param([byte[]]$Bytes,[UInt64]$Offset) if(($Offset+4) -gt [UInt64]$Bytes.Length){Stop-NC3B3D "U32 outside image at 0x$('{0:X}' -f $Offset)"}; return [UInt32][BitConverter]::ToUInt32($Bytes,[int]$Offset) }
function Read-NC3D64 { param([byte[]]$Bytes,[UInt64]$Offset) if(($Offset+8) -gt [UInt64]$Bytes.Length){Stop-NC3B3D "U64 outside image at 0x$('{0:X}' -f $Offset)"}; return [UInt64][BitConverter]::ToUInt64($Bytes,[int]$Offset) }
function Get-NC3DHash { param([byte[]]$Bytes) $sha=[Security.Cryptography.SHA256]::Create();try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()} }
function Get-NC3DSlice { param([byte[]]$Bytes,[UInt64]$Offset,[UInt64]$Length) if(($Offset+$Length) -gt [UInt64]$Bytes.Length -or $Length -gt [Int32]::MaxValue){Stop-NC3B3D "byte slice outside image: offset=$Offset length=$Length"}; $copy=[byte[]]::new([int]$Length);if($Length -gt 0){[Buffer]::BlockCopy($Bytes,[int]$Offset,$copy,0,[int]$Length)};return ,$copy }
function Test-NC3DZeroBytes { param([byte[]]$Bytes) foreach($b in $Bytes){if($b -ne 0){return $false}};return $true }
function Resolve-NC3DRva {
    param([object]$Pe,[UInt64]$Rva,[UInt64]$Length,[string]$Purpose='RVA')
    $end=[UInt64]($Rva+$Length)
    if($end -gt [UInt32]::MaxValue+1) { Stop-NC3B3D "$Purpose RVA range overflows 32 bits" }
    if($Rva -lt $Pe.SizeOfHeaders -and $end -le $Pe.SizeOfHeaders) {
        if($end -gt [UInt64]$Pe.Bytes.Length){Stop-NC3B3D "$Purpose header range is not file-backed"}
        return [UInt64]$Rva
    }
    foreach($section in $Pe.Sections) {
        $rawStart=[UInt64]$section.Rva
        $rawEnd=[UInt64]($section.Rva+$section.RawSize)
        $virtualEnd=[UInt64]($section.Rva+$section.VirtualSize)
        if($Rva -ge $rawStart -and $end -le $rawEnd -and $end -le $virtualEnd) {
            $offset=[UInt64]($section.RawPointer+($Rva-$rawStart))
            if(($offset+$Length) -gt [UInt64]$Pe.Bytes.Length){Stop-NC3B3D "$Purpose mapped raw range exceeds file"}
            return $offset
        }
    }
    Stop-NC3B3D "$Purpose RVA range 0x$('{0:X}' -f $Rva)..0x$('{0:X}' -f $end) is not fully raw-backed by a section"
}
function Read-NC3DCString {
    param([object]$Pe,[UInt64]$Rva,[string]$Purpose)
    $offset=Resolve-NC3DRva -Pe $Pe -Rva $Rva -Length 1 -Purpose $Purpose
    $bytes=[Collections.Generic.List[byte]]::new()
    for($i=0;$i -lt 4096;$i++) {
        $position=$offset+[UInt64]$i
        if($position -ge [UInt64]$Pe.Bytes.Length){Stop-NC3B3D "$Purpose string is unterminated"}
        $b=$Pe.Bytes[[int]$position]
        if($b -eq 0){return [Text.Encoding]::ASCII.GetString($bytes.ToArray())}
        $bytes.Add([byte]$b)
    }
    Stop-NC3B3D "$Purpose string exceeds 4096 bytes without a terminator"
}
function Get-NC3DNonvolatileName {
    param([int]$Code)
    switch($Code){3{'RBX'}5{'RBP'}6{'RSI'}7{'RDI'}12{'R12'}13{'R13'}14{'R14'}15{'R15'}default{Stop-NC3B3D "unsupported nonvolatile GPR code $Code"}}
}
function Read-NC3DPe {
    param([byte[]]$Bytes)
    if($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){Stop-NC3B3D 'invalid/truncated MZ header'}
    $pe=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset 0x3C)
    if(($pe+24) -gt [UInt64]$Bytes.Length){Stop-NC3B3D 'e_lfanew points outside file'}
    if($Bytes[[int]$pe] -ne 0x50 -or $Bytes[[int]($pe+1)] -ne 0x45 -or $Bytes[[int]($pe+2)] -ne 0 -or $Bytes[[int]($pe+3)] -ne 0){Stop-NC3B3D 'invalid PE signature'}
    $machine=Read-NC3D16 -Bytes $Bytes -Offset ($pe+4)
    if($machine -ne 0x8664){Stop-NC3B3D "unsupported COFF Machine 0x$('{0:X4}' -f $machine), expected AMD64"}
    $sectionCount=[int](Read-NC3D16 -Bytes $Bytes -Offset ($pe+6))
    if($sectionCount -lt 1 -or $sectionCount -gt 96){Stop-NC3B3D "invalid NumberOfSections $sectionCount"}
    $characteristics=Read-NC3D16 -Bytes $Bytes -Offset ($pe+22)
    $optionalSize=[UInt64](Read-NC3D16 -Bytes $Bytes -Offset ($pe+20))
    $optional=$pe+24
    if($optionalSize -lt 240 -or ($optional+$optionalSize) -gt [UInt64]$Bytes.Length){Stop-NC3B3D 'truncated PE32+ Optional Header'}
    $magic=Read-NC3D16 -Bytes $Bytes -Offset $optional
    if($magic -ne 0x20B){Stop-NC3B3D "OptionalHeader magic 0x$('{0:X4}' -f $magic) is not PE32+"}
    $sectionAlignment=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($optional+32))
    $fileAlignment=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($optional+36))
    $sizeImage=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($optional+56))
    $sizeHeaders=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($optional+60))
    $directoryCount=[UInt32](Read-NC3D32 -Bytes $Bytes -Offset ($optional+108))
    if($sectionAlignment -lt 0x1000 -or ($sectionAlignment -band ($sectionAlignment-1)) -ne 0){Stop-NC3B3D 'SectionAlignment is not a supported power-of-two page alignment'}
    if($fileAlignment -lt 0x200 -or $fileAlignment -gt 0x10000 -or ($fileAlignment -band ($fileAlignment-1)) -ne 0){Stop-NC3B3D 'FileAlignment is outside supported PE values'}
    if($directoryCount -lt 13 -or $directoryCount -gt [Math]::Floor(($optionalSize-112)/8)){Stop-NC3B3D 'NumberOfRvaAndSizes is inconsistent with OptionalHeader size or lacks required directories'}
    if($sizeHeaders -gt [UInt64]$Bytes.Length -or $sizeHeaders -lt ($optional+$optionalSize+([UInt64]$sectionCount*40))){Stop-NC3B3D 'SizeOfHeaders does not cover the complete section table'}
    if(($sizeHeaders % $fileAlignment) -ne 0){Stop-NC3B3D 'SizeOfHeaders is not FileAlignment-aligned'}
    $table=$optional+$optionalSize
    $sections=[Collections.Generic.List[object]]::new()
    $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$table+([UInt64]$i*40)
        if(($h+40) -gt [UInt64]$Bytes.Length){Stop-NC3B3D "section header $i is truncated"}
        $name=[Text.Encoding]::ASCII.GetString($Bytes,[int]$h,8).Trim([char[]]@(0))
        if([string]::IsNullOrWhiteSpace($name) -or -not $names.Add($name)){Stop-NC3B3D "empty or duplicate section name '$name'"}
        $virtualSize=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($h+8))
        $rva=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($h+12))
        $rawSize=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($h+16))
        $rawPointer=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($h+20))
        $flags=[UInt32](Read-NC3D32 -Bytes $Bytes -Offset ($h+36))
        if($virtualSize -eq 0 -or $rawSize -eq 0){Stop-NC3B3D "zero-sized section '$name' is not admitted"}
        if(($rva % $sectionAlignment) -ne 0 -or ($rawPointer % $fileAlignment) -ne 0 -or ($rawSize % $fileAlignment) -ne 0){Stop-NC3B3D "section '$name' violates PE alignment"}
        if(($rawPointer+$rawSize) -gt [UInt64]$Bytes.Length -or $rawPointer -lt $sizeHeaders){Stop-NC3B3D "section '$name' raw range is truncated or overlaps headers"}
        if(($rva+$virtualSize) -gt $sizeImage -or ($rva+$virtualSize) -gt ([UInt32]::MaxValue+1)){Stop-NC3B3D "section '$name' virtual range exceeds SizeOfImage/RVA space"}
        $sections.Add([pscustomobject]@{Index=$i;Name=$name;Header=$h;VirtualSize=$virtualSize;Rva=$rva;RawSize=$rawSize;RawPointer=$rawPointer;Characteristics=$flags})
    }
    $rawSorted=@($sections.ToArray()|Sort-Object RawPointer)
    for($i=1;$i -lt $rawSorted.Count;$i++){
        if(($rawSorted[$i-1].RawPointer+$rawSorted[$i-1].RawSize) -gt $rawSorted[$i].RawPointer){Stop-NC3B3D "raw section overlap: $($rawSorted[$i-1].Name) and $($rawSorted[$i].Name)"}
    }
    $virtualSorted=@($sections.ToArray()|Sort-Object Rva)
    for($i=1;$i -lt $virtualSorted.Count;$i++){
        if(($virtualSorted[$i-1].Rva+$virtualSorted[$i-1].VirtualSize) -gt $virtualSorted[$i].Rva){Stop-NC3B3D "virtual section overlap: $($virtualSorted[$i-1].Name) and $($virtualSorted[$i].Name)"}
    }
    $sectionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($section in $sections){$sectionMap.Add($section.Name,$section)}
    $imageKind=if(($characteristics -band 0x2000) -ne 0){'DynamicLibrary'}else{'Executable'}
    $expectedNames=if($imageKind -eq 'DynamicLibrary'){@('.text','.rdata','.idata','.reloc','.edata','.pdata','.xdata')}else{@('.text','.rdata','.idata','.reloc','.pdata','.xdata')}
    if($sectionCount -ne $expectedNames.Count){Stop-NC3B3D "$imageKind must have $($expectedNames.Count) sections, found $sectionCount"}
    for($i=0;$i -lt $expectedNames.Count;$i++){
        if($sections[$i].Name -cne $expectedNames[$i]){Stop-NC3B3D "section order mismatch at index $i"}
    }
    foreach($required in $expectedNames){if(-not $sectionMap.ContainsKey($required)){Stop-NC3B3D "missing section '$required'"}}
    $text=$sectionMap['.text'];$idata=$sectionMap['.idata'];$reloc=$sectionMap['.reloc'];$pdata=$sectionMap['.pdata'];$xdata=$sectionMap['.xdata']
    if(($text.Characteristics -band 0x20000000) -eq 0 -or ($text.Characteristics -band 0x40000000) -eq 0 -or ($text.Characteristics -band 0x80000000) -ne 0){Stop-NC3B3D '.text must be readable and executable, but not writable'}
    foreach($section in @($pdata,$xdata)){
        if(($section.Characteristics -band 0x40000040) -ne 0x40000040 -or ($section.Characteristics -band 0xA0000000) -ne 0){Stop-NC3B3D "$($section.Name) must be read-only initialized data and non-executable"}
    }
    if(($pdata.Rva % 4) -ne 0 -or ($xdata.Rva % 4) -ne 0 -or ($pdata.VirtualSize % 12) -ne 0 -or $pdata.VirtualSize -eq 0 -or $xdata.VirtualSize -eq 0){Stop-NC3B3D 'invalid .pdata/.xdata size or alignment'}
    $previousLegacy=if($imageKind -eq 'DynamicLibrary'){$sectionMap['.edata']}else{$reloc}
    $expectedPdata=[UInt64]($previousLegacy.Rva+[UInt64]([Math]::Ceiling([double]$previousLegacy.VirtualSize/[double]$sectionAlignment))*$sectionAlignment)
    $expectedXdata=[UInt64]($pdata.Rva+[UInt64]([Math]::Ceiling([double]$pdata.VirtualSize/[double]$sectionAlignment))*$sectionAlignment)
    if($pdata.Rva -ne $expectedPdata -or $xdata.Rva -ne $expectedXdata){Stop-NC3B3D '.pdata/.xdata are not appended after legacy sections in the canonical order'}
    $last=$xdata
    $expectedImage=[UInt64]($last.Rva+[UInt64]([Math]::Ceiling([double]$last.VirtualSize/[double]$sectionAlignment))*$sectionAlignment)
    if($sizeImage -ne $expectedImage){Stop-NC3B3D 'SizeOfImage does not match final aligned section'}
    $dir=@()
    for($i=0;$i -lt 16;$i++){
        $off=$optional+112+([UInt64]$i*8)
        if(($off+8) -gt ($optional+$optionalSize)){break}
        $dir+=,[pscustomobject]@{Index=$i;Rva=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset $off);Size=[UInt64](Read-NC3D32 -Bytes $Bytes -Offset ($off+4))}
    }
    $relocDirectory=$dir[5]
    if($relocDirectory.Rva -ne $reloc.Rva -or $relocDirectory.Size -eq 0 -or ($relocDirectory.Rva+$relocDirectory.Size) -gt ($reloc.Rva+$reloc.VirtualSize)){Stop-NC3B3D 'Base Relocation directory does not map into .reloc'}
    $exception=$dir[3]
    if($exception.Rva -ne $pdata.Rva -or $exception.Size -ne $pdata.VirtualSize -or ($exception.Size%12) -ne 0 -or $exception.Size -eq 0){Stop-NC3B3D 'Exception Directory index 3 does not exactly describe .pdata'}
    return [pscustomobject]@{
        Bytes=$Bytes;PeOffset=$pe;Optional=$optional;OptionalSize=$optionalSize;SectionTable=$table
        SectionCount=$sectionCount;Characteristics=$characteristics;Machine=$machine;ImageKind=$imageKind
        SectionAlignment=$sectionAlignment;FileAlignment=$fileAlignment;SizeOfHeaders=$sizeHeaders;SizeOfImage=$sizeImage
        DirectoryCount=$directoryCount;Directories=$dir;Sections=$sections.ToArray();SectionMap=$sectionMap
        Text=$text;Idata=$idata;Reloc=$reloc;Pdata=$pdata;Xdata=$xdata;Exception=$exception
    }
}
function Read-NC3DUnwindRecord {
    param([object]$Pe,[UInt64]$UnwindRva,[UInt64]$FunctionBegin,[UInt64]$FunctionEnd)
    if(($UnwindRva%4) -ne 0){Stop-NC3B3D 'UnwindData RVA is not DWORD-aligned'}
    $headerOffset=Resolve-NC3DRva -Pe $Pe -Rva $UnwindRva -Length 4 -Purpose 'UNWIND_INFO header'
    $b=$Pe.Bytes
    $version=[int]($b[[int]$headerOffset] -band 0x07)
    $flags=[int]($b[[int]$headerOffset] -shr 3)
    $prolog=[int]$b[[int]($headerOffset+1)]
    $count=[int]$b[[int]($headerOffset+2)]
    $frameRegister=[int]($b[[int]($headerOffset+3)] -band 0x0F)
    $frameOffset=[int]($b[[int]($headerOffset+3)] -shr 4)
    if($version -ne 1 -or $flags -ne 0){Stop-NC3B3D "unsupported UNWIND_INFO version/flags ($version/$flags)"}
    if($prolog -lt 1 -or $prolog -gt 255 -or $prolog -gt ($FunctionEnd-$FunctionBegin)){Stop-NC3B3D 'SizeOfProlog is outside function extent or v1 bounds'}
    if($count -lt 1 -or $count -gt 255){Stop-NC3B3D 'CountOfCodes must be 1..255 for a nonleaf Sharnou frame'}
    if($frameRegister -ne 5 -or $frameOffset -ne 15){Stop-NC3B3D 'Sharnou v1 frame must declare RBP (5) with FrameOffset 15'}
    $storageSlots=$count+($count%2)
    $recordLength=[UInt64](4+(2*$storageSlots))
    $recordOffset=Resolve-NC3DRva -Pe $Pe -Rva $UnwindRva -Length $recordLength -Purpose 'complete UNWIND_INFO record'
    $ops=[Collections.Generic.List[object]]::new()
    $slot=0;$lastOffset=256
    while($slot -lt $count){
        $slotOffset=$recordOffset+4+([UInt64]$slot*2)
        $word=[UInt16](Read-NC3D16 -Bytes $b -Offset $slotOffset)
        $codeOffset=[int]($word -band 0xFF)
        $opcodeByte=[int]($word -shr 8)
        $unwindOp=$opcodeByte -band 0x0F
        $opInfo=($opcodeByte -shr 4) -band 0x0F
        if($codeOffset -lt 1 -or $codeOffset -gt $prolog -or $codeOffset -ge $lastOffset){Stop-NC3B3D 'UNWIND_CODE primary operations are not in strict descending CodeOffset order'}
        $lastOffset=$codeOffset
        $register=$null;$allocation=$null;$stackOffset=$null;$operandSlots=0;$name=''
        switch($unwindOp){
            0 {$name='UWOP_PUSH_NONVOL';$register=$opInfo;$null=Get-NC3DNonvolatileName -Code $register}
            1 {
                $name='UWOP_ALLOC_LARGE'
                if($opInfo -eq 0){
                    $operandSlots=1
                    if(($slot+1) -ge $count){Stop-NC3B3D 'truncated UWOP_ALLOC_LARGE OpInfo 0 operand'}
                    $allocation=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+2))*8
                }elseif($opInfo -eq 1){
                    $operandSlots=2
                    if(($slot+2) -ge $count){Stop-NC3B3D 'truncated UWOP_ALLOC_LARGE OpInfo 1 operands'}
                    $lo=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+2))
                    $hi=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+4))
                    $allocation=($hi*65536)+$lo
                }else{Stop-NC3B3D 'UWOP_ALLOC_LARGE has reserved OpInfo'}
                if($allocation -le 128 -or ($allocation%8) -ne 0){Stop-NC3B3D 'UWOP_ALLOC_LARGE decoded an invalid allocation'}
            }
            2 {$name='UWOP_ALLOC_SMALL';$allocation=[UInt64](($opInfo+1)*8)}
            3 {$name='UWOP_SET_FPREG';if($opInfo -ne 0){Stop-NC3B3D 'UWOP_SET_FPREG OpInfo must be zero'}}
            4 {
                $name='UWOP_SAVE_NONVOL';$register=$opInfo;$null=Get-NC3DNonvolatileName -Code $register;$operandSlots=1
                if(($slot+1) -ge $count){Stop-NC3B3D 'truncated UWOP_SAVE_NONVOL operand'}
                $stackOffset=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+2))*8
            }
            5 {
                $name='UWOP_SAVE_NONVOL_FAR';$register=$opInfo;$null=Get-NC3DNonvolatileName -Code $register;$operandSlots=2
                if(($slot+2) -ge $count){Stop-NC3B3D 'truncated UWOP_SAVE_NONVOL_FAR operands'}
                $lo=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+2))
                $hi=[UInt64](Read-NC3D16 -Bytes $b -Offset ($slotOffset+4))
                $stackOffset=($hi*65536)+$lo
            }
            default {Stop-NC3B3D "unsupported UNWIND_CODE opcode $unwindOp"}
        }
        if($null -ne $allocation -and $allocation -gt 1048576){Stop-NC3B3D 'decoded stack allocation exceeds Sharnou v1 frame limit'}
        if($null -ne $stackOffset -and $stackOffset -gt 1048576){Stop-NC3B3D 'saved nonvolatile stack offset exceeds Sharnou v1 frame limit'}
        $ops.Add([pscustomobject]@{
            Opcode=$name;UnwindOp=$unwindOp;OpInfo=$opInfo;CodeOffset=$codeOffset;Register=$register
            AllocationBytes=$allocation;StackOffset=$stackOffset;OperandSlots=$operandSlots
        })
        $slot+=1+$operandSlots
    }
    if($slot -ne $count){Stop-NC3B3D 'UNWIND_CODE operand accounting differs from CountOfCodes'}
    if(($count%2) -ne 0){
        $padding=Read-NC3D16 -Bytes $b -Offset ($recordOffset+4+(2*$count))
        if($padding -ne 0){Stop-NC3B3D 'UNWIND_INFO odd-slot padding is not zero'}
    }
    $recordBytes=Get-NC3DSlice -Bytes $b -Offset $recordOffset -Length $recordLength
    return [pscustomobject]@{
        Rva=$UnwindRva;FileOffset=$recordOffset;Length=$recordLength;Bytes=$recordBytes
        Sha256=(Get-NC3DHash -Bytes $recordBytes);Version=$version;Flags=$flags;SizeOfProlog=$prolog
        CountOfCodes=$count;FrameRegister=$frameRegister;FrameOffset=$frameOffset;Operations=$ops.ToArray()
    }
}
function Read-NC3DImports {
    param([object]$Pe)
    $dir=$Pe.Directories[1];$iat=$Pe.Directories[12]
    if($Pe.ImageKind -eq 'DynamicLibrary'){
        if($dir.Rva -ne 0 -or $dir.Size -ne 0 -or $iat.Rva -ne 0 -or $iat.Size -ne 0){Stop-NC3B3D 'restricted no-import DLL must have zero Import and IAT directories'}
        return [pscustomobject]@{Dlls=@();UniqueDlls=@();UniqueApis=@();DescriptorCount=0;ApiCount=0;InventorySha256=(Get-NC3DHash -Bytes ([byte[]]@()))}
    }
    if($dir.Rva -eq 0 -or $dir.Size -lt 20 -or $iat.Rva -eq 0 -or $iat.Size -eq 0){Stop-NC3B3D 'EXE Import/IAT directories are missing or empty'}
    $offset=Resolve-NC3DRva -Pe $Pe -Rva $dir.Rva -Length $dir.Size -Purpose 'Import Directory'
    $imports=[Collections.Generic.List[object]]::new()
    $dllInventory=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $apiInventory=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $terminated=$false
    for($d=0;$d -lt [Math]::Floor($dir.Size/20);$d++){
        $p=$offset+([UInt64]$d*20)
        $oft=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset $p)
        $timestamp=[UInt32](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($p+4))
        $forwarder=[UInt32](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($p+8))
        $nameRva=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($p+12))
        $ft=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($p+16))
        if($oft -eq 0 -and $nameRva -eq 0 -and $ft -eq 0){
            if($timestamp -ne 0 -or $forwarder -ne 0){Stop-NC3B3D 'Null import descriptor is not fully zeroed'}
            $terminated=$true;break
        }
        if($nameRva -eq 0 -or $ft -eq 0){Stop-NC3B3D 'Import descriptor has zero Name or FirstThunk'}
        $dllName=Read-NC3DCString -Pe $Pe -Rva $nameRva -Purpose 'imported DLL name'
        $null=$dllInventory.Add($dllName)
        $thunkRva=if($oft -ne 0){$oft}else{$ft}
        $apis=[Collections.Generic.List[string]]::new()
        $thunkTerminated=$false
        for($i=0;$i -lt 512;$i++){
            $thunkOffset=Resolve-NC3DRva -Pe $Pe -Rva ($thunkRva+([UInt64]$i*8)) -Length 8 -Purpose 'Import Lookup Thunk'
            $entry=Read-NC3D64 -Bytes $Pe.Bytes -Offset $thunkOffset
            if($entry -eq 0){$thunkTerminated=$true;break}
            if(($entry -band 0x8000000000000000) -ne 0){$api='#ORD'+[string]($entry -band 0xFFFF)}
            else{
                $null=Resolve-NC3DRva -Pe $Pe -Rva $entry -Length 3 -Purpose 'Import-by-Name hint'
                $api=Read-NC3DCString -Pe $Pe -Rva ($entry+2) -Purpose 'imported API name'
            }
            $apis.Add($api);$null=$apiInventory.Add($api)
        }
        if(-not $thunkTerminated){Stop-NC3B3D "Import thunk array for '$dllName' has no terminator"}
        if($apis.Count -eq 0){Stop-NC3B3D "Import descriptor '$dllName' has no thunk entries"}
        $imports.Add([pscustomobject]@{Dll=$dllName;Apis=$apis.ToArray()})
    }
    if(-not $terminated){Stop-NC3B3D 'Import descriptor array has no null terminator within directory size'}
    $expectedDlls=@('KERNEL32.dll','USER32.dll','D3D11.dll','DXGI.dll')
    if($dllInventory.Count -ne $expectedDlls.Count){Stop-NC3B3D "EXE must retain exactly four unique imported DLL names; found $($dllInventory.Count) across $($imports.Count) descriptors"}
    foreach($expectedDll in $expectedDlls){if(-not $dllInventory.Contains($expectedDll)){Stop-NC3B3D "Required EXE import DLL '$expectedDll' is missing"}}
    if($apiInventory.Count -ne 25){Stop-NC3B3D "EXE must retain exactly 25 unique imported API names; found $($apiInventory.Count)"}
    $normalized=($imports|ForEach-Object{$_.Dll+':'+($_.Apis -join ',')}) -join ';'
    return [pscustomobject]@{
        Dlls=$imports.ToArray()
        UniqueDlls=@($dllInventory|Sort-Object)
        UniqueApis=@($apiInventory|Sort-Object)
        DescriptorCount=$imports.Count
        ApiCount=$apiInventory.Count
        InventorySha256=(Get-NC3DHash -Bytes ([Text.Encoding]::UTF8.GetBytes($normalized)))
    }
}
function Read-NC3DExports {
    param([object]$Pe)
    $dir=$Pe.Directories[0]
    if($Pe.ImageKind -eq 'Executable'){
        if($dir.Rva -ne 0 -or $dir.Size -ne 0){Stop-NC3B3D 'EXE must not unexpectedly contain an export directory'}
        return [pscustomobject]@{Count=0;InventorySha256=(Get-NC3DHash -Bytes ([byte[]]@()))}
    }
    if($dir.Rva -eq 0 -or $dir.Size -lt 40){Stop-NC3B3D 'DLL export directory is missing or truncated'}
    $off=Resolve-NC3DRva -Pe $Pe -Rva $dir.Rva -Length 40 -Purpose 'Export Directory'
    $ordinalBase=[UInt32](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+16))
    $functions=[UInt32](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+20))
    $names=[UInt32](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+24))
    $funcTable=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+28))
    $nameTable=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+32))
    $ordTable=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($off+36))
    if($functions -lt 1 -or $names -lt 1 -or $names -gt $functions -or $functions -gt 4096){Stop-NC3B3D 'invalid exported function/name counts'}
    $funcOffset=Resolve-NC3DRva -Pe $Pe -Rva $funcTable -Length ([UInt64]$functions*4) -Purpose 'Export Address Table'
    $nameOffset=Resolve-NC3DRva -Pe $Pe -Rva $nameTable -Length ([UInt64]$names*4) -Purpose 'Export Name Pointer Table'
    $ordOffset=Resolve-NC3DRva -Pe $Pe -Rva $ordTable -Length ([UInt64]$names*2) -Purpose 'Export Ordinal Table'
    $exports=[Collections.Generic.List[object]]::new()
    $seenNames=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $previousName=''
    for($i=0;$i -lt $names;$i++){
        $nameRva=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($nameOffset+([UInt64]$i*4)))
        $name=Read-NC3DCString -Pe $Pe -Rva $nameRva -Purpose 'exported symbol name'
        if(-not $seenNames.Add($name)){Stop-NC3B3D "duplicate exported symbol '$name'"}
        if($i -gt 0 -and [StringComparer]::Ordinal.Compare($previousName,$name) -ge 0){Stop-NC3B3D 'export name pointer table is not strictly ordinal-sorted'}
        $previousName=$name
        $ordinalIndex=[UInt16](Read-NC3D16 -Bytes $Pe.Bytes -Offset ($ordOffset+([UInt64]$i*2)))
        if($ordinalIndex -ge $functions){Stop-NC3B3D "export '$name' has out-of-range ordinal index"}
        $functionRva=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($funcOffset+([UInt64]$ordinalIndex*4)))
        if($functionRva -lt $Pe.Text.Rva -or $functionRva -ge ($Pe.Text.Rva+$Pe.Text.VirtualSize)){Stop-NC3B3D "export '$name' points outside .text or is a forwarded export"}
        $exports.Add([pscustomobject]@{Name=$name;Ordinal=[UInt32]($ordinalBase+$ordinalIndex);FunctionRva=$functionRva})
    }
    $normalized=($exports|ForEach-Object{$_.Name+':'+$_.Ordinal+':'+$_.FunctionRva}) -join ';'
    return [pscustomobject]@{Count=$exports.Count;Exports=$exports.ToArray();InventorySha256=(Get-NC3DHash -Bytes ([Text.Encoding]::UTF8.GetBytes($normalized)))}
}
function Read-NC3DRelocations {
    param([object]$Pe)
    $dir=$Pe.Directories[5]
    if($dir.Rva -ne $Pe.Reloc.Rva -or $dir.Size -eq 0 -or $dir.Size -gt $Pe.Reloc.VirtualSize){Stop-NC3B3D 'Base Relocation directory does not map exactly within .reloc'}
    $off=Resolve-NC3DRva -Pe $Pe -Rva $dir.Rva -Length $dir.Size -Purpose 'Base Relocation Directory'
    $cursor=[UInt64]0;$count=0
    while($cursor -lt $dir.Size){
        if(($cursor+8) -gt $dir.Size){Stop-NC3B3D 'truncated base relocation block header'}
        $blockOffset=$off+$cursor
        $page=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset $blockOffset)
        $blockSize=[UInt64](Read-NC3D32 -Bytes $Pe.Bytes -Offset ($blockOffset+4))
        if(($page%0x1000) -ne 0 -or $blockSize -lt 8 -or ($blockSize%2) -ne 0 -or ($cursor+$blockSize) -gt $dir.Size){Stop-NC3B3D 'invalid base relocation block range or alignment'}
        $entries=($blockSize-8)/2
        for($i=0;$i -lt $entries;$i++){
            $entry=[UInt16](Read-NC3D16 -Bytes $Pe.Bytes -Offset ($blockOffset+8+([UInt64]$i*2)))
            $type=($entry -shr 12) -band 0x0F;$rva=[UInt64]($page+($entry -band 0x0FFF))
            if($type -eq 0){continue}
            if($type -ne 10){Stop-NC3B3D "unsupported base relocation type $type"}
            if($rva -ge $Pe.SizeOfImage){Stop-NC3B3D 'DIR64 relocation target lies outside SizeOfImage'}
            $null=Resolve-NC3DRva -Pe $Pe -Rva $rva -Length 8 -Purpose 'DIR64 relocation target'
            $count++
        }
        $cursor+=$blockSize
    }
    if($cursor -ne $dir.Size){Stop-NC3B3D 'base relocation blocks do not consume exact directory size'}
    return [pscustomobject]@{Count=$count;Rva=$dir.Rva;Size=$dir.Size}
}
function Test-NC3DPrologueLedger {
    param([object]$Pe,[object]$Ledger,[object[]]$RuntimeFunctions)
    if([int]$Ledger.schema_version -ne 1 -or [string]$Ledger.image_kind -cne $Pe.ImageKind){Stop-NC3B3D 'NC.3B.3A ledger schema/image kind mismatch'}
    if([string]$Ledger.source_commit -notmatch '^[a-f0-9]{40}$' -or [string]$Ledger.text_sha256 -cne (Get-NC3DHash -Bytes (Get-NC3DSlice -Bytes $Pe.Bytes -Offset $Pe.Text.RawPointer -Length $Ledger.text_size_bytes))){Stop-NC3B3D 'ownership-ledger source or .text digest mismatch'}
    if([int]$Ledger.text_size_bytes -ne [int]$Pe.Text.VirtualSize){Stop-NC3B3D 'ownership-ledger .text size differs from PE'}
    $functionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($fn in $Ledger.functions){$id=[string]$fn.function_id;if($functionMap.ContainsKey($id)){Stop-NC3B3D "duplicate ledger function ID '$id'"};$functionMap.Add($id,$fn)}
    if($functionMap.Count -ne $RuntimeFunctions.Count){Stop-NC3B3D 'independently parsed nonleaf functions differ from ownership ledger function count'}
    foreach($runtime in $RuntimeFunctions){
        $id=[string]$runtime.FunctionId
        if(-not $functionMap.ContainsKey($id)){Stop-NC3B3D "ownership ledger is missing nonleaf function '$id'"}
        $fn=$functionMap[$id]
        if(([UInt64]$Pe.Text.Rva+[UInt64]$fn.code_start_offset) -ne $runtime.BeginRva -or ([UInt64]$Pe.Text.Rva+[UInt64]$fn.code_end_offset) -ne $runtime.EndRva){Stop-NC3B3D "ledger function range mismatch for '$id'"}
        $prologueSize=[int]$fn.prologue_end_offset-[int]$fn.code_start_offset
        if($prologueSize -ne $runtime.Unwind.SizeOfProlog){Stop-NC3B3D "SizeOfProlog differs from byte-owned prologue for '$id'"}
        $rangeBytes=Get-NC3DSlice -Bytes $Pe.Bytes -Offset ($Pe.Text.RawPointer+[UInt64]$fn.code_start_offset) -Length ([UInt64]$fn.code_end_offset-[UInt64]$fn.code_start_offset)
        if((Get-NC3DHash -Bytes $rangeBytes) -cne [string]$fn.range_sha256){Stop-NC3B3D "function range SHA mismatch for '$id'"}
        $prologueBytes=Get-NC3DSlice -Bytes $Pe.Bytes -Offset ($Pe.Text.RawPointer+[UInt64]$fn.code_start_offset) -Length ([UInt64]$prologueSize)
        if((Get-NC3DHash -Bytes $prologueBytes) -cne [string]$fn.prologue_sha256){Stop-NC3B3D "prologue SHA mismatch for '$id'"}
        $ops=@($fn.prologue_operations|Sort-Object {[int]$_.instruction_start})
        $cursor=0
        $expectedPush=@('RBP')+@($fn.extra_nonvolatile_push_order)
        $actualPush=@($ops|Where-Object {$_.kind -eq 'push_nonvol'})
        if($actualPush.Count -ne $expectedPush.Count){Stop-NC3B3D "prologue nonvolatile push inventory mismatch for '$id'"}
        $pushOrdinal=0
        for($i=0;$i -lt $ops.Count;$i++){
            $op=$ops[$i];$start=[int]$op.instruction_start;$end=[int]$op.instruction_end
            if($start -ne $cursor -or $end -le $start -or $end -gt $prologueSize -or [int]$op.code_offset -ne $end){Stop-NC3B3D "prologue operation range/order mismatch for '$id'"}
            $bytes=Get-NC3DSlice -Bytes $Pe.Bytes -Offset ($Pe.Text.RawPointer+[UInt64]$fn.code_start_offset+[UInt64]$start) -Length ([UInt64]($end-$start))
            if((Get-NC3DHash -Bytes $bytes) -cne [string]$op.instruction_sha256){Stop-NC3B3D "operation byte hash mismatch for '$($op.operation_id)'"}
            switch([string]$op.kind){
                'push_nonvol' {
                    $register=[string]$op.register
                    if($actualPush.Count -eq 0){Stop-NC3B3D 'missing expected pushes'}
                    $expectedBytes=[byte[]]@(switch($register){'RBP'{0x55}'RBX'{0x53}'RSI'{0x56}'RDI'{0x57}'R12'{0x41,0x54}'R13'{0x41,0x55}'R14'{0x41,0x56}'R15'{0x41,0x57}default{Stop-NC3B3D "unsupported saved register '$register'"}})
                    $pushBytesMatch=($bytes.Length -eq $expectedBytes.Length)
                    if($pushBytesMatch){for($byteIndex=0;$byteIndex -lt $bytes.Length;$byteIndex++){if($bytes[$byteIndex] -ne $expectedBytes[$byteIndex]){$pushBytesMatch=$false;break}}}
                    if(-not $pushBytesMatch){Stop-NC3B3D "PUSH $register instruction does not match emitted bytes"}
                    if($pushOrdinal -ge $expectedPush.Count -or $register -cne [string]$expectedPush[$pushOrdinal]){Stop-NC3B3D "saved-register push order mismatch for '$id'"}
                    $pushOrdinal++
                }
                'alloc_stack' {
                    if($end-$start -ne 7 -or $bytes[0]-ne 0x48 -or $bytes[1]-ne 0x81 -or $bytes[2]-ne 0xEC){Stop-NC3B3D "SUB RSP encoding invalid for '$id'"}
                    $imm=[Int32][BitConverter]::ToInt32($bytes,3)
                    if($imm -ne [int]$fn.sub_allocation_bytes -or $imm -ne [int]$op.immediate){Stop-NC3B3D "SUB RSP immediate mismatch for '$id'"}
                    $allocationRecord=@($runtime.Unwind.Operations|Where-Object {$_.Opcode -in @('UWOP_ALLOC_SMALL','UWOP_ALLOC_LARGE') -and $_.CodeOffset -eq [int]$op.code_offset})
                    if($allocationRecord.Count -ne 1){Stop-NC3B3D "UNWIND_INFO ALLOC operation does not use SUB instruction-end CodeOffset for '$id'"}
                }
                'set_frame_pointer' {
                    $expected=[byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0,0,0)
                    $frameBytesMatch=($bytes.Length -eq 8)
                    if($frameBytesMatch){for($byteIndex=0;$byteIndex -lt 8;$byteIndex++){if($bytes[$byteIndex] -ne $expected[$byteIndex]){$frameBytesMatch=$false;break}}}
                    if(-not $frameBytesMatch){Stop-NC3B3D "LEA RBP,[RSP+0xF0] mismatch for '$id'"}
                }
                'stack_probe' {
                    if($bytes.Length -ne 40 -or $bytes[0]-ne 0x49 -or $bytes[1]-ne 0x89 -or $bytes[2]-ne 0xE2 -or $bytes[3]-ne 0x49 -or $bytes[4]-ne 0x81 -or $bytes[5]-ne 0xEA -or $bytes[10]-ne 0x48 -or $bytes[11]-ne 0x89 -or $bytes[12]-ne 0xE0 -or $bytes[13]-ne 0x48 -or $bytes[14]-ne 0x2D -or $bytes[15]-ne 0 -or $bytes[16]-ne 0x10 -or $bytes[17]-ne 0 -or $bytes[18]-ne 0 -or $bytes[19]-ne 0x4C -or $bytes[20]-ne 0x39 -or $bytes[21]-ne 0xD0 -or $bytes[22]-ne 0x0F -or $bytes[23]-ne 0x86 -or $bytes[28]-ne 0x85 -or $bytes[29]-ne 0 -or $bytes[30]-ne 0xE9 -or $bytes[35]-ne 0x4C -or $bytes[36]-ne 0x89 -or $bytes[37]-ne 0xD0 -or $bytes[38]-ne 0x85 -or $bytes[39]-ne 0){Stop-NC3B3D "page-probe instruction skeleton mismatch for '$id'"}
                    $probeFrame=[Int32][BitConverter]::ToInt32($bytes,6)
                    if($probeFrame -ne [int]$fn.sub_allocation_bytes){Stop-NC3B3D "page-probe target differs from SUB allocation for '$id'"}
                    $jccDisp=[Int32][BitConverter]::ToInt32($bytes,24)
                    $jmpDisp=[Int32][BitConverter]::ToInt32($bytes,31)
                    if((28+$jccDisp) -ne 35 -or (35+$jmpDisp) -ne 13){Stop-NC3B3D "page-probe branch targets do not match internal loop/final labels for '$id'"}
                }
                'parameter_home' {
                    $position=0
                    while($position -lt $bytes.Length){
                        $length=0
                        if(($position+7) -le $bytes.Length -and $bytes[$position] -eq 0x48 -and $bytes[$position+1] -eq 0x89 -and $bytes[$position+2] -eq 0x8D){$length=7}
                        elseif(($position+7) -le $bytes.Length -and $bytes[$position] -eq 0x48 -and $bytes[$position+1] -eq 0x89 -and $bytes[$position+2] -eq 0x95){$length=7}
                        elseif(($position+7) -le $bytes.Length -and $bytes[$position] -eq 0x4C -and $bytes[$position+1] -eq 0x89 -and @([byte]0x85,[byte]0x8D) -contains $bytes[$position+2]){$length=7}
                        elseif(($position+7) -le $bytes.Length -and $bytes[$position] -eq 0x44 -and $bytes[$position+1] -eq 0x89 -and @([byte]0x85,[byte]0x8D) -contains $bytes[$position+2]){$length=7}
                        elseif(($position+6) -le $bytes.Length -and $bytes[$position] -eq 0x89 -and @([byte]0x8D,[byte]0x95) -contains $bytes[$position+1]){$length=6}
                        else{Stop-NC3B3D "unrecognized parameter-home store instruction at offset $position for '$id'"}
                        $dispOffset=$position+$length-4
                        $disp=[Int32][BitConverter]::ToInt32($bytes,$dispOffset)
                        if($disp -lt -0xF0 -or $disp -ge ([int]$fn.sub_allocation_bytes-0xF0)){Stop-NC3B3D "parameter-home frame displacement is outside allocated frame for '$id'"}
                        $position+=$length
                    }
                }
                default {Stop-NC3B3D "unknown prologue operation kind '$($op.kind)' for '$id'"}
            }
            $cursor=$end
        }
        if($cursor -ne $prologueSize){Stop-NC3B3D "prologue operation records do not consume SizeOfProlog for '$id'"}
        $decodedPushes=@($runtime.Unwind.Operations|Where-Object {$_.Opcode -eq 'UWOP_PUSH_NONVOL'})
        $decodedSaves=@($runtime.Unwind.Operations|Where-Object {$_.Opcode -in @('UWOP_SAVE_NONVOL','UWOP_SAVE_NONVOL_FAR')})
        if($decodedPushes.Count -ne $actualPush.Count){Stop-NC3B3D "UNWIND_INFO PUSH_NONVOL count differs from prologue for '$id'"}
        if($decodedSaves.Count -ne 0){Stop-NC3B3D "UWOP_SAVE_NONVOL state is not admitted by the Sharnou full-function-push v1 policy for '$id'"}
        foreach($p in $actualPush){
            $code=switch([string]$p.register){'RBP'{5}'RBX'{3}'RSI'{6}'RDI'{7}'R12'{12}'R13'{13}'R14'{14}'R15'{15}}
            if(-not (@($runtime.Unwind.Operations|Where-Object {$_.Opcode -eq 'UWOP_PUSH_NONVOL' -and $_.CodeOffset -eq [int]$p.code_offset -and $_.Register -eq $code}).Count -eq 1)){Stop-NC3B3D "UNWIND_INFO does not describe PUSH $($p.register) at exact CodeOffset"}
        }
        $allocation=@($runtime.Unwind.Operations|Where-Object {$_.Opcode -in @('UWOP_ALLOC_SMALL','UWOP_ALLOC_LARGE')})
        if($allocation.Count -ne 1 -or [UInt64]$allocation[0].AllocationBytes -ne [UInt64]$fn.sub_allocation_bytes){Stop-NC3B3D "UNWIND_INFO stack allocation does not match emitted SUB for '$id'"}
        $setFrame=@($runtime.Unwind.Operations|Where-Object {$_.Opcode -eq 'UWOP_SET_FPREG'})
        if($setFrame.Count -ne 1){Stop-NC3B3D "UNWIND_INFO must contain exactly one SET_FPREG for '$id'"}
        if($runtime.Unwind.Operations.Count -ne ($actualPush.Count+2)){Stop-NC3B3D "UNWIND_INFO contains an operation not represented by the admitted prologue state for '$id'"}
        $frameLedger=@($ops|Where-Object {$_.kind -eq 'set_frame_pointer'})[0]
        if($setFrame[0].CodeOffset -ne [int]$frameLedger.code_offset){Stop-NC3B3D "UNWIND_INFO SET_FPREG offset differs from LEA for '$id'"}
    }
    $leaf=@($Ledger.leaf_ranges)
    foreach($leafFn in $leaf){
        $begin=[UInt64]$Pe.Text.Rva+[UInt64]$leafFn.code_start_offset
        $end=[UInt64]$Pe.Text.Rva+[UInt64]$leafFn.code_end_offset
        if($begin -ge $end -or $end -gt ($Pe.Text.Rva+$Pe.Text.VirtualSize)){Stop-NC3B3D "leaf range '$($leafFn.symbol)' is out of .text"}
        if(@($RuntimeFunctions|Where-Object {$_.BeginRva -lt $end -and $begin -lt $_.EndRva}).Count -ne 0){Stop-NC3B3D "true leaf '$($leafFn.symbol)' unexpectedly has a RUNTIME_FUNCTION entry"}
    }
    return [pscustomobject]@{FunctionCount=$functionMap.Count;LeafCount=$leaf.Count}
}
function Verify-NC3DLinkMap {
    param([object]$Pe,[object[]]$RuntimeFunctions,[object]$Imports,[object]$Exports,[object]$Relocations,[string]$Path)
    if([string]::IsNullOrWhiteSpace($Path)){return [pscustomobject]@{Checked=$false}}
    if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){Stop-NC3B3D "link-map not found: $Path"}
    $link=Get-Content -LiteralPath $Path -Raw|ConvertFrom-Json
    $peHash=Get-NC3DHash -Bytes $Pe.Bytes
    if([int]$link.schema_version -ne 1 -or [string]$link.machine -cne 'AMD64' -or [string]$link.image_kind -cne $Pe.ImageKind){Stop-NC3B3D 'link-map schema/machine/image kind differs from parsed PE'}
    if([string]$link.pe_sha256 -cne $peHash){Stop-NC3B3D 'link-map PE SHA-256 does not match serialized image'}
    if(-not [bool]$link.legacy_imports_preserved -or -not [bool]$link.legacy_exports_preserved){Stop-NC3B3D 'link-map does not assert preservation of legacy import/export directories'}
    foreach($pair in @(@('text_section',$Pe.Text),@('pdata_section',$Pe.Pdata),@('xdata_section',$Pe.Xdata))){
        $name=$pair[0];$section=$pair[1];$mapped=$link.$name
        $fieldMap=@{rva='Rva';virtual_size='VirtualSize';raw_pointer='RawPointer';raw_size='RawSize';characteristics='Characteristics'}
        foreach($field in @('rva','virtual_size','raw_pointer','raw_size','characteristics')){
            $sourceField=$fieldMap[$field]
            $mappedValue=[UInt64]$mapped.$field
            $actualValue=[UInt64]$section.PSObject.Properties[$sourceField].Value
            if($mappedValue -ne $actualValue){Stop-NC3B3D "link-map section mismatch: $name field $field"}
        }
    }
    if([UInt64]$link.exception_directory.rva -ne $Pe.Exception.Rva -or [UInt64]$link.exception_directory.size -ne $Pe.Exception.Size -or [int]$link.exception_directory.record_count -ne $RuntimeFunctions.Count){Stop-NC3B3D 'link-map Exception Directory differs from independent PE parse'}
    if([string]$link.runtime_function_table_sha256 -cne (Get-NC3DHash -Bytes (Get-NC3DSlice -Bytes $Pe.Bytes -Offset (Resolve-NC3DRva -Pe $Pe -Rva $Pe.Pdata.Rva -Length $Pe.Pdata.VirtualSize -Purpose '.pdata') -Length $Pe.Pdata.VirtualSize))){Stop-NC3B3D 'link-map .pdata digest differs from actual bytes'}
    if([string]$link.unwind_payload_sha256 -cne (Get-NC3DHash -Bytes (Get-NC3DSlice -Bytes $Pe.Bytes -Offset (Resolve-NC3DRva -Pe $Pe -Rva $Pe.Xdata.Rva -Length $Pe.Xdata.VirtualSize -Purpose '.xdata') -Length $Pe.Xdata.VirtualSize))){Stop-NC3B3D 'link-map .xdata digest differs from actual bytes'}
    $mappedFunctions=@($link.functions)
    if($mappedFunctions.Count -ne $RuntimeFunctions.Count){Stop-NC3B3D 'link-map runtime function count mismatch'}
    for($i=0;$i -lt $RuntimeFunctions.Count;$i++){
        $map=$mappedFunctions[$i];$fn=$RuntimeFunctions[$i]
        if([int]$map.runtime_function_index -ne $i -or [string]$map.function_id -cne [string]$fn.FunctionId -or [UInt64]$map.begin_rva -ne $fn.BeginRva -or [UInt64]$map.end_rva -ne $fn.EndRva -or [UInt64]$map.unwind_rva -ne $fn.UnwindRva -or [string]$map.unwind_sha256 -cne [string]$fn.Unwind.Sha256){Stop-NC3B3D "link-map function record $i differs from independent bytes"}
    }
    return [pscustomobject]@{Checked=$true;Sha256=$peHash;Imports=$Imports.ApiCount;Exports=$Exports.Count;Relocations=$Relocations.Count}
}

try{
    $path=[IO.Path]::GetFullPath($ImagePath)
    $bytes=[IO.File]::ReadAllBytes($path)
    $pe=Read-NC3DPe -Bytes $bytes
    $peHash=Get-NC3DHash -Bytes $bytes
    $ledgerPathFull=$LedgerPath
    if([string]::IsNullOrWhiteSpace($ledgerPathFull) -and (Test-Path -LiteralPath ($path+'.nc3b3a.json'))){$ledgerPathFull=$path+'.nc3b3a.json'}
    $linkPathFull=$LinkMapPath
    if([string]::IsNullOrWhiteSpace($linkPathFull) -and (Test-Path -LiteralPath ($path+'.unwind-linkmap.json'))){$linkPathFull=$path+'.unwind-linkmap.json'}
    if([string]::IsNullOrWhiteSpace($ledgerPathFull) -or -not(Test-Path -LiteralPath $ledgerPathFull -PathType Leaf)){Stop-NC3B3D 'the exact NC.3B.3A ownership ledger is required for prologue instruction-boundary cross-checks'}
    $pdataOffset=Resolve-NC3DRva -Pe $pe -Rva $pe.Pdata.Rva -Length $pe.Pdata.VirtualSize -Purpose '.pdata array'
    $runtime=[Collections.Generic.List[object]]::new()
    $previousBegin=[UInt64]0;$previousEnd=[UInt64]0
    $unwindRanges=[Collections.Generic.List[object]]::new()
    $recordCount=[int]($pe.Exception.Size/12)
    for($i=0;$i -lt $recordCount;$i++){
        $p=$pdataOffset+([UInt64]$i*12)
        $begin=[UInt64](Read-NC3D32 -Bytes $bytes -Offset $p)
        $end=[UInt64](Read-NC3D32 -Bytes $bytes -Offset ($p+4))
        $unwind=[UInt64](Read-NC3D32 -Bytes $bytes -Offset ($p+8))
        if($begin -ge $end -or $begin -lt $pe.Text.Rva -or $end -gt ($pe.Text.Rva+$pe.Text.VirtualSize)){Stop-NC3B3D "RUNTIME_FUNCTION[$i] range is invalid or outside .text"}
        if($i -gt 0 -and ($begin -le $previousBegin -or $begin -lt $previousEnd)){Stop-NC3B3D 'RUNTIME_FUNCTION table is not strictly sorted and nonoverlapping'}
        $unwindRecord=Read-NC3DUnwindRecord -Pe $pe -UnwindRva $unwind -FunctionBegin $begin -FunctionEnd $end
        $relativeStart=$begin-$pe.Text.Rva
        $relativeEnd=$end-$pe.Text.Rva
        $runtime.Add([pscustomobject]@{
            Index=$i;BeginRva=$begin;EndRva=$end;UnwindRva=$unwind
            FunctionId=$null;Unwind=$unwindRecord;CodeStartOffset=$relativeStart;CodeEndOffset=$relativeEnd
        })
        $unwindRanges.Add([pscustomobject]@{Start=$unwind;End=($unwind+$unwindRecord.Length)})
        $previousBegin=$begin;$previousEnd=$end
    }
    $sortedUnwind=@($unwindRanges.ToArray()|Sort-Object Start)
    for($i=1;$i -lt $sortedUnwind.Count;$i++){
        if($sortedUnwind[$i].Start -lt $sortedUnwind[$i-1].End){Stop-NC3B3D 'referenced UNWIND_INFO records overlap'}
    }
    $imports=Read-NC3DImports -Pe $pe
    $exports=Read-NC3DExports -Pe $pe
    $relocations=Read-NC3DRelocations -Pe $pe
    $ledger=Get-Content -LiteralPath $ledgerPathFull -Raw|ConvertFrom-Json
    if([string]$ledger.source_commit -notmatch '^[a-f0-9]{40}$'){Stop-NC3B3D 'ledger source_commit is not a full lowercase SHA-1'}
    if(-not [string]::IsNullOrWhiteSpace($ExpectedHeadSha) -and [string]$ledger.source_commit -cne $ExpectedHeadSha.ToLowerInvariant()){Stop-NC3B3D 'ownership ledger source_commit differs from requested exact head'}
    # Bind parsed RUNTIME_FUNCTION entries to symbol/function IDs only after the byte parse.
    $functions=@($ledger.functions|Sort-Object code_start_offset)
    if($functions.Count -ne $runtime.Count){Stop-NC3B3D 'ownership-ledger function count differs from parsed RUNTIME_FUNCTION count'}
    for($i=0;$i -lt $runtime.Count;$i++){$runtime[$i].FunctionId=[string]$functions[$i].function_id}
    $ledgerReport=Test-NC3DPrologueLedger -Pe $pe -Ledger $ledger -RuntimeFunctions $runtime.ToArray()
    $linkReport=Verify-NC3DLinkMap -Pe $pe -RuntimeFunctions $runtime.ToArray() -Imports $imports -Exports $exports -Relocations $relocations -Path $linkPathFull
    $report=[pscustomobject][ordered]@{
        schema_version=1
        source_commit=[string]$ledger.source_commit
        verifier_commit=(& git -C (Split-Path -Parent $PSScriptRoot) rev-parse HEAD).Trim()
        pe_sha256=$peHash
        image_kind=$pe.ImageKind
        pe_parse=[pscustomobject]@{
            machine='AMD64';optional_magic='PE32+';section_count=$pe.SectionCount
            sections=@($pe.Sections|ForEach-Object{[pscustomobject]@{name=$_.Name;rva=$_.Rva;virtual_size=$_.VirtualSize;raw_pointer=$_.RawPointer;raw_size=$_.RawSize;characteristics=$_.Characteristics}})
            import_dll_count=$imports.Dlls.Count;import_api_count=$imports.ApiCount;import_inventory_sha256=$imports.InventorySha256
            export_count=$exports.Count;export_inventory_sha256=$exports.InventorySha256
            relocation_count=$relocations.Count
        }
        exception_directory=[pscustomobject]@{rva=$pe.Exception.Rva;size=$pe.Exception.Size;record_count=$runtime.Count}
        runtime_functions=@($runtime|ForEach-Object{[pscustomobject]@{
            begin_rva=$_.BeginRva;end_rva=$_.EndRva;unwind_rva=$_.UnwindRva
            version=$_.Unwind.Version;flags=$_.Unwind.Flags;size_of_prolog=$_.Unwind.SizeOfProlog
            count_of_codes=$_.Unwind.CountOfCodes
            decoded_operations=@($_.Unwind.Operations|ForEach-Object{[pscustomobject]@{
                opcode=$_.Opcode;code_offset=$_.CodeOffset;register=$_.Register
                allocation_bytes=$_.AllocationBytes;stack_offset=$_.StackOffset;operand_slots=$_.OperandSlots
            }})
            valid=$true
        }})
        ledger_crosscheck=[pscustomobject]@{function_count=$ledgerReport.FunctionCount;leaf_count=$ledgerReport.LeafCount}
        link_map_crosscheck=$linkReport
        positive_cases=@()
        mutations=@()
        result='PASS'
    }
    if(-not [string]::IsNullOrWhiteSpace($ReportPath)){
        $reportPath=[IO.Path]::GetFullPath($ReportPath)
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($reportPath))|Out-Null
        [IO.File]::WriteAllText($reportPath,($report|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
    }
    Write-Host ("NC.3B.3D independent PE unwind verifier: PASS; kind={0}; sections={1}; runtime_functions={2}; imports={3}; exports={4}; PE_SHA256={5}" -f $pe.ImageKind,$pe.SectionCount,$runtime.Count,$imports.ApiCount,$exports.Count,$peHash)
    return $report
}catch{
    throw $_
}
