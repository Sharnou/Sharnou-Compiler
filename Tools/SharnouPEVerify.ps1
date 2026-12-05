[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Path,
    [ValidateSet('Executable', 'DynamicLibrary')]
    [string] $ImageKind = 'Executable',
    [switch] $AllowNativeSehRaiseExceptionTestImport,
    [switch] $AllowNativeSehCatchTransferImportTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (($AllowNativeSehRaiseExceptionTestImport -or $AllowNativeSehCatchTransferImportTest) -and $ImageKind -ne 'DynamicLibrary') { throw 'The native SEH test import profiles are valid only for DynamicLibrary images.' }
if ($AllowNativeSehRaiseExceptionTestImport -and $AllowNativeSehCatchTransferImportTest) { throw 'C2B.1 and C3.0 import profiles are mutually exclusive.' }
$handlerDataModule=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Stage0\NC3B4B2HandlerData.ps1'))
if(-not (Test-Path -LiteralPath $handlerDataModule -PathType Leaf)){throw 'NC.3B.4B.2 HandlerData parser module is missing'}
. $handlerDataModule

function Fail-PE {
    param([string] $Message)
    throw "PE verification failed: $Message"
}
function Read-U16 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { Fail-PE '16-bit field is outside file bounds.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}
function Read-U32 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { Fail-PE '32-bit field is outside file bounds.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}
function Read-U64 {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { Fail-PE '64-bit field is outside file bounds.' }
    return [BitConverter]::ToUInt64($Bytes, $Offset)
}
function Align-Up-PE {
    param([UInt64] $Value, [UInt64] $Alignment)
    if ($Alignment -eq 0) { Fail-PE 'Zero alignment.' }
    return [UInt64]([Math]::Ceiling([double]$Value / [double]$Alignment) * [double]$Alignment)
}
function Convert-RvaToOffset {
    param([UInt64] $Rva, [UInt64] $Size, [object[]] $Sections, [int] $FileSize)
    foreach ($section in $Sections) {
        $start = [UInt64]$section.Rva
        $span = [UInt64]$section.RawSize
        if ($Rva -ge $start -and ($Rva + $Size) -le ($start + $span)) {
            $offset = [UInt64]$section.RawPointer + ($Rva - $start)
            if (($offset + $Size) -gt [UInt64]$FileSize) { Fail-PE 'RVA resolves past end of file.' }
            return [int]$offset
        }
    }
    Fail-PE ("RVA 0x{0:X8} size {1} is not backed by section data." -f $Rva, $Size)
}
function Read-AsciiZAtRva {
    param([UInt64] $Rva, [object[]] $Sections, [byte[]] $Bytes)
    $offset = Convert-RvaToOffset -Rva $Rva -Size 1 -Sections $Sections -FileSize $Bytes.Length
    $end = $Bytes.Length
    foreach ($section in $Sections) {
        if ($Rva -ge [UInt64]$section.Rva -and $Rva -lt ([UInt64]$section.Rva + [UInt64]$section.RawSize)) {
            $end = [int]([UInt64]$section.RawPointer + [UInt64]$section.RawSize)
            break
        }
    }
    $builder = [System.Text.StringBuilder]::new()
    for ($i = $offset; $i -lt $end; $i++) {
        if ($Bytes[$i] -eq 0) { return $builder.ToString() }
        if ($Bytes[$i] -gt 127) { Fail-PE 'Import name contains non-ASCII bytes.' }
        $null = $builder.Append([char]$Bytes[$i])
    }
    Fail-PE 'Unterminated import string.'
}
function Assert-RvaRangeWithin {
    param([UInt64] $Rva, [UInt64] $Size, [UInt64] $RegionRva, [UInt64] $RegionSize, [string] $Description)
    if ($Size -eq 0 -or $Rva -lt $RegionRva -or ($Rva + $Size) -gt ($RegionRva + $RegionSize)) {
        Fail-PE "$Description is outside its permitted RVA region."
    }
}
function Read-AsciiZWithinRange {
    param([UInt64] $Rva, [UInt64] $RegionRva, [UInt64] $RegionSize, [object[]] $Sections, [byte[]] $Bytes, [string] $Description)
    Assert-RvaRangeWithin -Rva $Rva -Size 1 -RegionRva $RegionRva -RegionSize $RegionSize -Description $Description
    $regionEnd = $RegionRva + $RegionSize
    $builder = [System.Text.StringBuilder]::new()
    for ($cursor = $Rva; $cursor -lt $regionEnd; $cursor++) {
        $offset = Convert-RvaToOffset -Rva $cursor -Size 1 -Sections $Sections -FileSize $Bytes.Length
        $value = $Bytes[$offset]
        if ($value -eq 0) {
            if ($builder.Length -eq 0) { Fail-PE "$Description is empty." }
            return $builder.ToString()
        }
        if ($value -gt 127) { Fail-PE "$Description contains non-ASCII bytes." }
        $null = $builder.Append([char]$value)
    }
    Fail-PE "$Description is not null-terminated inside the export directory."
}

$file = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
$bytes = [System.IO.File]::ReadAllBytes($file)
if ($bytes.Length -lt 0x400) { Fail-PE 'File is shorter than the PE header region.' }
if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { Fail-PE 'DOS MZ signature is missing.' }
$pe = [int](Read-U32 -Bytes $bytes -Offset 0x3C)
if ($pe -lt 0 -or ($pe + 24) -gt $bytes.Length) { Fail-PE 'PE header offset is invalid.' }
if ($bytes[$pe] -ne 0x50 -or $bytes[$pe + 1] -ne 0x45 -or $bytes[$pe + 2] -ne 0 -or $bytes[$pe + 3] -ne 0) { Fail-PE 'PE signature is invalid.' }
if ((Read-U16 -Bytes $bytes -Offset ($pe + 4)) -ne 0x8664) { Fail-PE 'COFF machine is not AMD64.' }
$sectionCount = [int](Read-U16 -Bytes $bytes -Offset ($pe + 6))
$optionalSize = [int](Read-U16 -Bytes $bytes -Offset ($pe + 20))
$legacySectionCount = if ($ImageKind -eq 'DynamicLibrary') { 5 } else { 4 }
$hasUnwindSections = $sectionCount -eq ($legacySectionCount + 2)
if (($sectionCount -ne $legacySectionCount -and -not $hasUnwindSections) -or $optionalSize -lt 240) {
    Fail-PE "Expected $legacySectionCount legacy sections, optionally followed by .pdata/.xdata, and a complete PE32+ optional header."
}
$fileCharacteristics = [UInt16](Read-U16 -Bytes $bytes -Offset ($pe + 22))
if ($ImageKind -eq 'DynamicLibrary') {
    if (($fileCharacteristics -band 0x2000) -eq 0) { Fail-PE 'IMAGE_FILE_DLL is not set for DynamicLibrary verification.' }
} elseif (($fileCharacteristics -band 0x2000) -ne 0) {
    Fail-PE 'IMAGE_FILE_DLL is set but Executable verification was requested.'
}
$opt = $pe + 24
if ((Read-U16 -Bytes $bytes -Offset $opt) -ne 0x020B) { Fail-PE 'Optional header is not PE32+.' }
$entryRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 16))
$imageBase = Read-U64 -Bytes $bytes -Offset ($opt + 24)
$sectionAlignment = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 32))
$fileAlignment = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 36))
$sizeImage = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 56))
$sizeHeaders = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 60))
$characteristics = [UInt16](Read-U16 -Bytes $bytes -Offset ($opt + 70))
if ($sectionAlignment -ne 0x1000 -or $fileAlignment -ne 0x200) { Fail-PE 'Unexpected PE section or file alignment.' }
if (($characteristics -band 0x0100) -eq 0 -or ($characteristics -band 0x0040) -eq 0) { Fail-PE 'NX or DYNAMIC_BASE is not enabled.' }
if ((Read-U32 -Bytes $bytes -Offset ($opt + 108)) -lt 16) { Fail-PE 'PE data-directory count is less than 16.' }

$sectionTable = $opt + $optionalSize
$sections = [System.Collections.Generic.List[object]]::new()
$seenNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
for ($index = 0; $index -lt $sectionCount; $index++) {
    $h = $sectionTable + ($index * 40)
    if (($h + 40) -gt $bytes.Length) { Fail-PE 'Section header lies outside the file.' }
    $name = [System.Text.Encoding]::ASCII.GetString($bytes, $h, 8).Trim([char[]]@(0))
    $virtualSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($h + 8))
    $rva = [UInt64](Read-U32 -Bytes $bytes -Offset ($h + 12))
    $rawSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($h + 16))
    $rawPointer = [UInt64](Read-U32 -Bytes $bytes -Offset ($h + 20))
    $flags = [UInt32](Read-U32 -Bytes $bytes -Offset ($h + 36))
    if (-not $seenNames.Add($name)) { Fail-PE "Duplicate section '$name'." }
    if (($rva % $sectionAlignment) -ne 0 -or $rawSize -eq 0 -or ($rawSize % $fileAlignment) -ne 0) { Fail-PE "Section '$name' alignment or size is invalid." }
    if ($virtualSize -eq 0 -or $virtualSize -gt $rawSize) { Fail-PE "Section '$name' virtual size is invalid." }
    if (($rawPointer % $fileAlignment) -ne 0 -or $rawPointer -lt $sizeHeaders) { Fail-PE "Section '$name' raw pointer is invalid." }
    if (($rawPointer + $rawSize) -gt [UInt64]$bytes.Length -or ($rva + $virtualSize) -gt $sizeImage) { Fail-PE "Section '$name' exceeds its image bounds." }
    $sections.Add([pscustomobject]@{ Name = $name; VirtualSize = $virtualSize; Rva = $rva; RawSize = $rawSize; RawPointer = $rawPointer; Flags = $flags })
}
$requiredSectionNames = if ($ImageKind -eq 'DynamicLibrary') { @('.text', '.rdata', '.idata', '.reloc', '.edata') } else { @('.text', '.rdata', '.idata', '.reloc') }
if ($hasUnwindSections) { $requiredSectionNames += @('.pdata', '.xdata') }
foreach ($name in $requiredSectionNames) { if (-not $seenNames.Contains($name)) { Fail-PE "Missing required section '$name'." } }
for ($sectionIndex = 0; $sectionIndex -lt $requiredSectionNames.Count; $sectionIndex++) {
    if ($sections[$sectionIndex].Name -cne $requiredSectionNames[$sectionIndex]) {
        Fail-PE "Section order mismatch at index ${sectionIndex}: expected '$($requiredSectionNames[$sectionIndex])', found '$($sections[$sectionIndex].Name)'."
    }
}

$text = $sections | Where-Object Name -eq '.text' | Select-Object -First 1
$rdata = $sections | Where-Object Name -eq '.rdata' | Select-Object -First 1
$idata = $sections | Where-Object Name -eq '.idata' | Select-Object -First 1
$reloc = $sections | Where-Object Name -eq '.reloc' | Select-Object -First 1
$edata = if ($ImageKind -eq 'DynamicLibrary') { $sections | Where-Object Name -eq '.edata' | Select-Object -First 1 } else { $null }
$pdata = if ($hasUnwindSections) { $sections | Where-Object Name -eq '.pdata' | Select-Object -First 1 } else { $null }
$xdata = if ($hasUnwindSections) { $sections | Where-Object Name -eq '.xdata' | Select-Object -First 1 } else { $null }
if ($text.Rva -ne 0x1000) { Fail-PE '.text must start at RVA 0x1000.' }
$expectedRdata = $text.Rva + (Align-Up-PE -Value $text.VirtualSize -Alignment $sectionAlignment)
$expectedIdata = $rdata.Rva + (Align-Up-PE -Value $rdata.VirtualSize -Alignment $sectionAlignment)
$expectedReloc = $idata.Rva + (Align-Up-PE -Value $idata.VirtualSize -Alignment $sectionAlignment)
if ($rdata.Rva -ne $expectedRdata -or $idata.Rva -ne $expectedIdata -or $reloc.Rva -ne $expectedReloc) { Fail-PE 'Section RVAs do not follow the aligned preceding sections.' }
if ($ImageKind -eq 'DynamicLibrary') {
    $expectedEdata = $reloc.Rva + (Align-Up-PE -Value $reloc.VirtualSize -Alignment $sectionAlignment)
    if ($edata.Rva -ne $expectedEdata) { Fail-PE '.edata does not immediately follow the aligned .reloc section.' }
}
$expectedLastLegacyRva = if ($ImageKind -eq 'DynamicLibrary') {
    $edata.Rva + (Align-Up-PE -Value $edata.VirtualSize -Alignment $sectionAlignment)
} else {
    $reloc.Rva + (Align-Up-PE -Value $reloc.VirtualSize -Alignment $sectionAlignment)
}
if ($hasUnwindSections) {
    $expectedPdataRva = $expectedLastLegacyRva
    $expectedXdataRva = $expectedPdataRva + (Align-Up-PE -Value $pdata.VirtualSize -Alignment $sectionAlignment)
    if ($pdata.Rva -ne $expectedPdataRva -or $xdata.Rva -ne $expectedXdataRva) {
        Fail-PE '.pdata/.xdata are not appended after the final legacy section in the prescribed order.'
    }
    $expectedSizeImage = $xdata.Rva + (Align-Up-PE -Value $xdata.VirtualSize -Alignment $sectionAlignment)
} else { $expectedSizeImage = $expectedLastLegacyRva }
if ($sizeImage -ne $expectedSizeImage) { Fail-PE 'SizeOfImage does not match the final aligned section.' }
foreach ($a in $sections) {
    foreach ($b in $sections) {
        if ($a.Name -eq $b.Name) { continue }
        if ($a.RawPointer -lt ($b.RawPointer + $b.RawSize) -and $b.RawPointer -lt ($a.RawPointer + $a.RawSize)) { Fail-PE "Raw sections '$($a.Name)' and '$($b.Name)' overlap." }
        $aSpan = Align-Up-PE -Value $a.VirtualSize -Alignment $sectionAlignment
        $bSpan = Align-Up-PE -Value $b.VirtualSize -Alignment $sectionAlignment
        if ($a.Rva -lt ($b.Rva + $bSpan) -and $b.Rva -lt ($a.Rva + $aSpan)) { Fail-PE "Virtual sections '$($a.Name)' and '$($b.Name)' overlap." }
    }
}
if (($text.Flags -band 0x60000000) -ne 0x60000000 -or ($text.Flags -band 0x80000000) -ne 0) { Fail-PE '.text must be read/execute and not writable.' }
if (($rdata.Flags -band 0x40000000) -eq 0 -or ($rdata.Flags -band 0xA0000000) -ne 0) { Fail-PE '.rdata must be read-only data.' }
if ($ImageKind -eq 'Executable') {
    if (($idata.Flags -band [UInt32]3221225472) -ne [UInt32]3221225472) { Fail-PE '.idata must be readable and writable.' }
} else {
    if ($AllowNativeSehRaiseExceptionTestImport -or $AllowNativeSehCatchTransferImportTest) {
        if ($idata.Flags -ne [UInt32]3221225536) { Fail-PE 'Opt-in native SEH test DLL .idata must have the exact read/write initialized-data characteristics 0xC0000040.' }
    } else {
        if (($idata.Flags -band 0x40000000) -eq 0 -or ($idata.Flags -band 0xA0000000) -ne 0) { Fail-PE 'DLL .idata must be read-only and non-executable.' }
    }
    if (($edata.Flags -band 0x40000000) -eq 0 -or ($edata.Flags -band 0xA0000000) -ne 0) { Fail-PE '.edata must be read-only and non-executable.' }
}
if ($hasUnwindSections) {
    foreach ($unwindSection in @($pdata, $xdata)) {
        if (($unwindSection.Flags -band 0x40000040) -ne 0x40000040 -or ($unwindSection.Flags -band 0xA0000000) -ne 0) {
            Fail-PE "$($unwindSection.Name) must be read-only initialized data and neither writable nor executable."
        }
    }
    if (($pdata.VirtualSize % 12) -ne 0 -or $pdata.RawSize -lt $pdata.VirtualSize -or $xdata.VirtualSize -le 0) {
        Fail-PE '.pdata size must be an exact multiple of 12 and .xdata must be nonempty.'
    }
}
if (($reloc.Flags -band 0x02000000) -eq 0) { Fail-PE '.reloc must be discardable.' }
if ($entryRva -lt $text.Rva -or $entryRva -ge ($text.Rva + $text.VirtualSize)) { Fail-PE 'Entry point is outside .text.' }

$importRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 120))
$importSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 124))
$relocRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 152))
$relocSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 156))
$exceptionRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 136))
$exceptionSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 140))
if (-not $hasUnwindSections) {
    if ($exceptionRva -ne 0 -or $exceptionSize -ne 0) { Fail-PE 'Exception Directory index 3 is nonzero without .pdata/.xdata sections.' }
} else {
    if ($exceptionRva -ne $pdata.Rva -or $exceptionSize -ne $pdata.VirtualSize -or ($exceptionSize % 12) -ne 0 -or $exceptionSize -eq 0) {
        Fail-PE 'Exception Directory index 3 does not exactly describe the .pdata RUNTIME_FUNCTION array.'
    }
    $pdataOffset = Convert-RvaToOffset -Rva $pdata.Rva -Size $pdata.VirtualSize -Sections $sections.ToArray() -FileSize $bytes.Length
    $xdataOffset = Convert-RvaToOffset -Rva $xdata.Rva -Size $xdata.VirtualSize -Sections $sections.ToArray() -FileSize $bytes.Length
    $recordCount = [int]($exceptionSize / 12)
    $previousBegin = [UInt64]0
    $previousEnd = [UInt64]0
    $xdataRanges = [System.Collections.Generic.List[object]]::new()
    for ($runtimeIndex = 0; $runtimeIndex -lt $recordCount; $runtimeIndex++) {
        $recordOffset = $pdataOffset + ($runtimeIndex * 12)
        $begin = [UInt64](Read-U32 -Bytes $bytes -Offset $recordOffset)
        $end = [UInt64](Read-U32 -Bytes $bytes -Offset ($recordOffset + 4))
        $unwind = [UInt64](Read-U32 -Bytes $bytes -Offset ($recordOffset + 8))
        if ($begin -lt $text.Rva -or $end -le $begin -or $end -gt ($text.Rva + $text.VirtualSize)) { Fail-PE "RUNTIME_FUNCTION[$runtimeIndex] range is outside .text." }
        if ($runtimeIndex -gt 0 -and ($begin -lt $previousBegin -or $begin -lt $previousEnd)) { Fail-PE 'RUNTIME_FUNCTION entries are not sorted and nonoverlapping by BeginAddress.' }
        if (($unwind % 4) -ne 0 -or $unwind -lt $xdata.Rva -or ($unwind + 4) -gt ($xdata.Rva + $xdata.VirtualSize)) { Fail-PE "RUNTIME_FUNCTION[$runtimeIndex] UnwindData does not point to aligned .xdata." }
        $unwindOffset = Convert-RvaToOffset -Rva $unwind -Size 4 -Sections $sections.ToArray() -FileSize $bytes.Length
        $header = [byte[]]@($bytes[$unwindOffset], $bytes[$unwindOffset + 1], $bytes[$unwindOffset + 2], $bytes[$unwindOffset + 3])
        $handlerFlags = [int]($header[0] -shr 3)
        if (($header[0] -band 0x07) -ne 1 -or $handlerFlags -gt 3) { Fail-PE "UNWIND_INFO[$runtimeIndex] has unsupported Version/Flags; CHAININFO is not enabled." }
        if ($header[1] -lt 1 -or $header[2] -lt 1 -or ($header[3] -band 0x0F) -ne 5 -or ($header[3] -shr 4) -ne 15) { Fail-PE "UNWIND_INFO[$runtimeIndex] has unsupported prologue/frame header." }
        $countOfCodes = [int]$header[2]
        $paddedCodeSlots = $countOfCodes + ($countOfCodes % 2)
        $handlerRvaOffsetInRecord = 4 + (2 * $paddedCodeSlots)
        $baseRecordLength = $handlerRvaOffsetInRecord + $(if($handlerFlags -ne 0){4}else{0})
        if (($unwind - $xdata.Rva + $baseRecordLength) -gt $xdata.VirtualSize) { Fail-PE "UNWIND_INFO[$runtimeIndex] extends beyond .xdata." }
        $fullOffset = Convert-RvaToOffset -Rva $unwind -Size $baseRecordLength -Sections $sections.ToArray() -FileSize $bytes.Length
        $recordLength=$baseRecordLength
        $lastCodeOffset = 256
        $slot = 0
        while ($slot -lt $countOfCodes) {
            $word = [UInt16](Read-U16 -Bytes $bytes -Offset ($fullOffset + 4 + (2 * $slot)))
            $codeOffset = [int]($word -band 0xFF)
            $opByte = [int]($word -shr 8)
            $unwindOp = $opByte -band 0x0F
            $opInfo = ($opByte -shr 4) -band 0x0F
            if ($codeOffset -lt 1 -or $codeOffset -gt $header[1] -or $codeOffset -ge $lastCodeOffset) { Fail-PE "UNWIND_INFO[$runtimeIndex] CodeOffset order/range is invalid." }
            $lastCodeOffset = $codeOffset
            switch ($unwindOp) {
                0 { if (@(3,5,6,7,12,13,14,15) -notcontains $opInfo) { Fail-PE 'UWOP_PUSH_NONVOL uses a volatile or reserved GPR.' }; $operandSlots = 0 }
                1 {
                    if ($opInfo -eq 0) { $operandSlots = 1 }
                    elseif ($opInfo -eq 1) { $operandSlots = 2 }
                    else { Fail-PE 'UWOP_ALLOC_LARGE has reserved OpInfo.' }
                }
                2 { $operandSlots = 0 }
                3 { if ($opInfo -ne 0) { Fail-PE 'UWOP_SET_FPREG OpInfo must be zero.' }; $operandSlots = 0 }
                4 { if (@(3,5,6,7,12,13,14,15) -notcontains $opInfo) { Fail-PE 'UWOP_SAVE_NONVOL uses a volatile or reserved GPR.' }; $operandSlots = 1 }
                5 { if (@(3,5,6,7,12,13,14,15) -notcontains $opInfo) { Fail-PE 'UWOP_SAVE_NONVOL_FAR uses a volatile or reserved GPR.' }; $operandSlots = 2 }
                default { Fail-PE "UNWIND_INFO[$runtimeIndex] contains unsupported UnwindOp $unwindOp." }
            }
            if (($slot + $operandSlots) -ge $countOfCodes) { Fail-PE "UNWIND_INFO[$runtimeIndex] contains truncated operation operands." }
            $slot += 1 + $operandSlots
        }
        if (($countOfCodes % 2) -ne 0 -and (Read-U16 -Bytes $bytes -Offset ($fullOffset + 4 + (2 * $countOfCodes))) -ne 0) {
            Fail-PE "UNWIND_INFO[$runtimeIndex] alignment padding is nonzero."
        }
        if($handlerFlags -ne 0){
            $handlerRva=[UInt64](Read-U32 -Bytes $bytes -Offset ($fullOffset+$handlerRvaOffsetInRecord))
            if($handlerRva -eq 0){Fail-PE "UNWIND_INFO[$runtimeIndex] has zero HandlerRVA."}
            $handlerSections=@($sections.ToArray()|Where-Object { (($_.Flags -band 0x20000000)-ne 0) -and (($_.Flags -band 0x40000000)-ne 0) -and (($_.Flags -band 0x80000000)-eq 0) -and $handlerRva -ge $_.Rva -and $handlerRva -lt ($_.Rva+$_.VirtualSize) })
            if($handlerSections.Count -ne 1){Fail-PE "UNWIND_INFO[$runtimeIndex] HandlerRVA is not in exactly one executable section of this image."}
            $null=Convert-RvaToOffset -Rva $handlerRva -Size 1 -Sections $sections.ToArray() -FileSize $bytes.Length
            $handlerDataOffsetInRecord=$handlerRvaOffsetInRecord+4
            $handlerDataAbsoluteOffset=$fullOffset+$handlerDataOffsetInRecord
            if(($handlerDataAbsoluteOffset+4) -le ($xdataOffset+$xdata.VirtualSize) -and
               (Read-U32 -Bytes $bytes -Offset $handlerDataAbsoluteOffset) -eq [UInt32]0x48454853){
                $availableData=[UInt64]($xdataOffset+$xdata.VirtualSize-$handlerDataAbsoluteOffset)
                if($availableData -gt [Int32]::MaxValue){Fail-PE 'HandlerData available extent exceeds supported file offsets.'}
                $xdataRead=($xdata.Flags -band 0x40000000)-ne 0
                $xdataWrite=($xdata.Flags -band 0x80000000)-ne 0
                $xdataExecute=($xdata.Flags -band 0x20000000)-ne 0
                if(-not $xdataRead -or $xdataWrite -or $xdataExecute){Fail-PE '.xdata containing SHAR_EH_DATA_V1 must be readable, non-writable, non-executable initialized data.'}
                try{
                    $parsedHandlerData=Read-SHAR-EH-DATA-V1 -Bytes $bytes -Offset $handlerDataAbsoluteOffset -AvailableLength ([int]$availableData) -ExpectedFunctionBeginRva ([UInt32]$begin) -ExpectedFunctionEndRva ([UInt32]$end) -TextRva ([UInt32]$text.Rva) -TextSize ([UInt64]$text.VirtualSize)
                }catch{Fail-PE "UNWIND_INFO[$runtimeIndex] contains malformed SHAR_EH_DATA_V1: $($_.Exception.Message)"}
                $recordLength=$handlerDataOffsetInRecord+$parsedHandlerData.total_size_bytes
                if(($unwind-$xdata.Rva+$recordLength) -gt $xdata.VirtualSize){Fail-PE "UNWIND_INFO[$runtimeIndex] SHAR_EH_DATA_V1 extends beyond .xdata."}
            }
        }
        $xdataRanges.Add([pscustomobject]@{Start=$unwind;End=($unwind+$recordLength)})
        $previousBegin = $begin
        $previousEnd = $end
    }
    $orderedXdata = @($xdataRanges.ToArray() | Sort-Object Start)
    for ($rangeIndex = 1; $rangeIndex -lt $orderedXdata.Count; $rangeIndex++) {
        if ($orderedXdata[$rangeIndex].Start -lt $orderedXdata[$rangeIndex-1].End) { Fail-PE 'Referenced UNWIND_INFO records overlap in .xdata.' }
    }
}
$iatRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 208))
$iatSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 212))
if ($ImageKind -eq 'Executable') {
if ($importSize -lt 20 -or $relocSize -lt 12 -or $iatSize -lt 8) { Fail-PE 'Import, IAT, or relocation directory is missing.' }
if ($importRva -lt $idata.Rva -or ($importRva + $importSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'Import directory is outside .idata.' }
if ($iatRva -lt $idata.Rva -or ($iatRva + $iatSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'IAT directory is outside .idata.' }
if ($relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) { Fail-PE 'Relocation directory is outside .reloc.' }
$importOffset = Convert-RvaToOffset -Rva $importRva -Size $importSize -Sections $sections.ToArray() -FileSize $bytes.Length
$foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$descriptorIndex = 0
while ($true) {
    if ($descriptorIndex -gt 15) { Fail-PE 'Import descriptor array has no null terminator.' }
    $d = $importOffset + ($descriptorIndex * 20)
    if (($d + 20) -gt ($importOffset + $importSize)) { Fail-PE 'Import descriptor array is truncated.' }
    $oft = [UInt64](Read-U32 -Bytes $bytes -Offset $d)
    $nameRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($d + 12))
    $firstThunk = [UInt64](Read-U32 -Bytes $bytes -Offset ($d + 16))
    if ($oft -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0) {
        $timestamp = Read-U32 -Bytes $bytes -Offset ($d + 4)
        $forwarder = Read-U32 -Bytes $bytes -Offset ($d + 8)
        if ($timestamp -ne 0 -or $forwarder -ne 0) { Fail-PE 'Null import descriptor is not fully zeroed.' }
        break
    }
    if ($nameRva -eq 0 -or $firstThunk -eq 0) {
        Fail-PE ("Import descriptor index {0} has missing fields: OFT=0x{1:X8}, NameRva=0x{2:X8}, FirstThunk=0x{3:X8}, descriptorOffset=0x{4:X}." -f $descriptorIndex, $oft, $nameRva, $firstThunk, ($descriptorIndex * 20))
    }
    $dllName = Read-AsciiZAtRva -Rva $nameRva -Sections $sections.ToArray() -Bytes $bytes
    $null = $foundDlls.Add($dllName)
    $lookupRva = if ($oft -ne 0) { $oft } else { $firstThunk }
    $thunkTerminated = $false
    for ($thunkIndex = 0; $thunkIndex -lt 128; $thunkIndex++) {
        $thunkRva = $lookupRva + ([UInt64]$thunkIndex * 8)
        $thunkOffset = Convert-RvaToOffset -Rva $thunkRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
        $thunkValue = Read-U64 -Bytes $bytes -Offset $thunkOffset
        if ($thunkValue -eq 0) { $thunkTerminated = $true; break }
        if ($thunkValue -gt [UInt32]::MaxValue) { Fail-PE 'Ordinal or invalid import entry is unsupported.' }
        $hintOffset = Convert-RvaToOffset -Rva ([UInt64]$thunkValue) -Size 3 -Sections $sections.ToArray() -FileSize $bytes.Length
        $importName = Read-AsciiZAtRva -Rva ($thunkValue + 2) -Sections $sections.ToArray() -Bytes $bytes
        if ([string]::IsNullOrWhiteSpace($importName)) { Fail-PE 'Import-by-name record has an empty API name.' }
        $null = $foundImports.Add($importName)
        $iatEntryRva = $firstThunk + ([UInt64]$thunkIndex * 8)
        $null = Convert-RvaToOffset -Rva $iatEntryRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
    }
    if (-not $thunkTerminated) { Fail-PE "Import lookup table for '$dllName' has no null thunk." }
    $descriptorIndex++
}
if ($foundDlls.Count -lt 4) { Fail-PE 'Expected four Windows system DLL import descriptors.' }
foreach ($dll in @('KERNEL32.dll', 'USER32.dll', 'D3D11.dll', 'DXGI.dll')) { if (-not $foundDlls.Contains($dll)) { Fail-PE "Missing required DLL '$dll'." } }
foreach ($api in @('GetStdHandle', 'WriteFile', 'ExitProcess', 'wsprintfA', 'CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex', 'CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow', 'D3D11CreateDeviceAndSwapChain', 'CreateDXGIFactory', 'QueryPerformanceCounter', 'QueryPerformanceFrequency', 'IsWindow')) {
    if (-not $foundImports.Contains($api)) { Fail-PE "Missing required imported API '$api'." }
}
} else {
    if ($relocSize -lt 12 -or $relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) {
        Fail-PE 'DLL base-relocation directory is missing or outside .reloc.'
    }
    $idataOffset = [int]$idata.RawPointer
    if ($AllowNativeSehCatchTransferImportTest) {
        # C3.0 is a separate closed profile: exactly two named KERNEL32 imports.
        # The RaiseException thunk is retained from C2; RtlUnwindEx is second.
        if ($importRva -ne $idata.Rva -or $importSize -ne 0x28 -or
            $iatRva -ne ($idata.Rva + 0xA0) -or $iatSize -ne 0x18) {
            Fail-PE 'C3.0 import/IAT directories do not match the exact two-import profile.'
        }
        if ($idata.VirtualSize -ne 0x200 -or $idata.RawSize -ne 0x200) {
            Fail-PE 'C3.0 .idata must have the exact 0x200-byte virtual/raw size.'
        }
        $descriptor0 = $idataOffset
        if ((Read-U32 -Bytes $bytes -Offset $descriptor0) -ne ($idata.Rva + 0xC0) -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 4)) -ne 0 -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 8)) -ne 0 -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 12)) -ne ($idata.Rva + 0x40) -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 16)) -ne ($idata.Rva + 0xA0)) {
            Fail-PE 'C3.0 import descriptor is not the exact KERNEL32/ILT/IAT tuple.'
        }
        for ($i = 20; $i -lt 40; $i++) {
            if ($bytes[$idataOffset + $i] -ne 0) { Fail-PE 'C3.0 null import descriptor is not completely zero.' }
        }
        if ((Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xC0)) -ne ($idata.Rva + 0x60) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xC8)) -ne ($idata.Rva + 0x78) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xD0)) -ne 0) {
            Fail-PE 'C3.0 import lookup table must contain exactly RaiseException, RtlUnwindEx and a null terminator.'
        }
        if ((Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xA0)) -ne ($idata.Rva + 0x60) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xA8)) -ne ($idata.Rva + 0x78) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xB0)) -ne 0) {
            Fail-PE 'C3.0 import address table must mirror exactly two named thunks and a null terminator.'
        }
        if ((Read-U16 -Bytes $bytes -Offset ($idataOffset + 0x60)) -ne 0) { Fail-PE 'C3.0 RaiseException import hint must be zero.' }
        if ((Read-U16 -Bytes $bytes -Offset ($idataOffset + 0x78)) -ne 0) { Fail-PE 'C3.0 RtlUnwindEx import hint must be zero.' }
        $dllName = [Text.Encoding]::ASCII.GetString($bytes, $idataOffset + 0x40, 12)
        if ($dllName -cne 'KERNEL32.dll' -or $bytes[$idataOffset + 0x4C] -ne 0) { Fail-PE 'C3.0 import DLL name is not exactly KERNEL32.dll.' }
        $raiseName = [Text.Encoding]::ASCII.GetString($bytes, $idataOffset + 0x62, 14)
        if ($raiseName -cne 'RaiseException' -or $bytes[$idataOffset + 0x70] -ne 0) { Fail-PE 'C3.0 first import-by-name record is not exactly RaiseException.' }
        $unwindName = [Text.Encoding]::ASCII.GetString($bytes, $idataOffset + 0x7A, 11)
        if ($unwindName -cne 'RtlUnwindEx' -or $bytes[$idataOffset + 0x85] -ne 0) { Fail-PE 'C3.0 second import-by-name record is not exactly RtlUnwindEx.' }
        $occupied = @(
            [pscustomobject]@{Start=0x00;End=0x28},
            [pscustomobject]@{Start=0x40;End=0x4D},
            [pscustomobject]@{Start=0x60;End=0x71},
            [pscustomobject]@{Start=0x78;End=0x86},
            [pscustomobject]@{Start=0xA0;End=0xB8},
            [pscustomobject]@{Start=0xC0;End=0xD8}
        )
        for ($i = 0; $i -lt [int]$idata.RawSize; $i++) {
            $isOccupied = $false
            foreach ($range in $occupied) { if ($i -ge $range.Start -and $i -lt $range.End) { $isOccupied = $true; break } }
            if (-not $isOccupied -and $bytes[$idataOffset + $i] -ne 0) {
                Fail-PE ("C3.0 .idata contains unexpected nonzero byte at +0x{0:X}." -f $i)
            }
        }
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0xC0) -Size 24 -Sections $sections.ToArray() -FileSize $bytes.Length
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0xA0) -Size 24 -Sections $sections.ToArray() -FileSize $bytes.Length
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0x60) -Size 17 -Sections $sections.ToArray() -FileSize $bytes.Length
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0x78) -Size 14 -Sections $sections.ToArray() -FileSize $bytes.Length
        $foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $null = $foundDlls.Add($dllName)
        $null = $foundImports.Add($raiseName)
        $null = $foundImports.Add($unwindName)
    } elseif ($AllowNativeSehRaiseExceptionTestImport) {
        # C2B.1 is a closed, opt-in test image profile. It admits exactly one
        # KERNEL32!RaiseException import and keeps the production DLL default inert. It admits exactly one
        # KERNEL32!RaiseException import and keeps the production DLL default inert.
        if ($importRva -ne $idata.Rva -or $importSize -ne 0x28 -or $iatRva -ne ($idata.Rva + 0x80) -or $iatSize -ne 0x10) {
            Fail-PE 'C2B.1 import/IAT directories do not match the exact one-import profile.'
        }
        if ($idata.VirtualSize -ne 0x200 -or $idata.RawSize -ne 0x200) { Fail-PE 'C2B.1 .idata must have the exact 0x200-byte virtual/raw size.' }
        $descriptor0 = $idataOffset
        if ((Read-U32 -Bytes $bytes -Offset $descriptor0) -ne ($idata.Rva + 0xA0) -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 4)) -ne 0 -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 8)) -ne 0 -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 12)) -ne ($idata.Rva + 0x40) -or
            (Read-U32 -Bytes $bytes -Offset ($descriptor0 + 16)) -ne ($idata.Rva + 0x80)) {
            Fail-PE 'C2B.1 import descriptor is not the exact KERNEL32/ILT/IAT tuple.'
        }
        for ($i = 20; $i -lt 40; $i++) { if ($bytes[$idataOffset + $i] -ne 0) { Fail-PE 'C2B.1 null import descriptor is not completely zero.' } }
        if ((Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xA0)) -ne ($idata.Rva + 0x60) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0xA8)) -ne 0) { Fail-PE 'C2B.1 import lookup table must contain exactly one named thunk and a null terminator.' }
        if ((Read-U64 -Bytes $bytes -Offset ($idataOffset + 0x80)) -ne ($idata.Rva + 0x60) -or
            (Read-U64 -Bytes $bytes -Offset ($idataOffset + 0x88)) -ne 0) { Fail-PE 'C2B.1 import address table must contain exactly one named thunk and a null terminator.' }
        if ((Read-U16 -Bytes $bytes -Offset ($idataOffset + 0x60)) -ne 0) { Fail-PE 'C2B.1 RaiseException import hint must be zero.' }
        $dllName = [Text.Encoding]::ASCII.GetString($bytes, $idataOffset + 0x40, 12)
        if ($dllName -cne 'KERNEL32.dll' -or $bytes[$idataOffset + 0x4C] -ne 0) { Fail-PE 'C2B.1 import DLL name is not exactly KERNEL32.dll.' }
        $apiName = [Text.Encoding]::ASCII.GetString($bytes, $idataOffset + 0x62, 14)
        if ($apiName -cne 'RaiseException' -or $bytes[$idataOffset + 0x70] -ne 0) { Fail-PE 'C2B.1 import-by-name record is not exactly RaiseException.' }
        $occupied = @(
            [pscustomobject]@{Start=0x00;End=0x28},
            [pscustomobject]@{Start=0x40;End=0x4D},
            [pscustomobject]@{Start=0x60;End=0x71},
            [pscustomobject]@{Start=0x80;End=0x90},
            [pscustomobject]@{Start=0xA0;End=0xB0}
        )
        for ($i = 0; $i -lt [int]$idata.RawSize; $i++) {
            $isOccupied = $false
            foreach ($range in $occupied) { if ($i -ge $range.Start -and $i -lt $range.End) { $isOccupied = $true; break } }
            if (-not $isOccupied -and $bytes[$idataOffset + $i] -ne 0) { Fail-PE ("C2B.1 .idata contains unexpected nonzero byte at +0x{0:X}." -f $i) }
        }
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0xA0) -Size 16 -Sections $sections.ToArray() -FileSize $bytes.Length
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0x80) -Size 16 -Sections $sections.ToArray() -FileSize $bytes.Length
        $null = Convert-RvaToOffset -Rva ($idata.Rva + 0x60) -Size 17 -Sections $sections.ToArray() -FileSize $bytes.Length
        $foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $null = $foundDlls.Add($dllName)
        $null = $foundImports.Add($apiName)
    } else {
        if ($importRva -ne 0 -or $importSize -ne 0 -or $iatRva -ne 0 -or $iatSize -ne 0) {
            Fail-PE 'EXPORTED-1 DLL profile must not carry import or IAT directories.'
        }
        for ($i = 0; $i -lt [int]$idata.RawSize; $i++) {
            if ($bytes[$idataOffset + $i] -ne 0) { Fail-PE 'No-import DLL .idata section must be all zero bytes.' }
        }
        $foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    }
    $exportRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 112))
    $exportSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 116))
    if ($exportRva -ne $edata.Rva -or $exportSize -ne $edata.VirtualSize -or $exportSize -lt 40) {
        Fail-PE 'Export directory must cover the complete .edata virtual payload exactly.'
    }
    $exportOffset = Convert-RvaToOffset -Rva $exportRva -Size 40 -Sections $sections.ToArray() -FileSize $bytes.Length
    $moduleNameRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 12))
    $ordinalBase = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 16))
    $numberOfFunctions = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 20))
    $numberOfNames = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 24))
    $functionsRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 28))
    $namesRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 32))
    $ordinalsRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($exportOffset + 36))
    if ($ordinalBase -ne 1 -or $numberOfFunctions -eq 0 -or $numberOfFunctions -gt 4096 -or $numberOfNames -ne $numberOfFunctions) {
        Fail-PE 'DLL export counts or ordinal base violate the canonical Sharnou export profile.'
    }
    $expectedFunctionsRva = $exportRva + 40
    $expectedNamesRva = $expectedFunctionsRva + (4 * $numberOfFunctions)
    $expectedOrdinalsRva = $expectedNamesRva + (4 * $numberOfNames)
    if ($functionsRva -ne $expectedFunctionsRva -or $namesRva -ne $expectedNamesRva -or $ordinalsRva -ne $expectedOrdinalsRva) {
        Fail-PE 'Export function, name, and ordinal tables are not in the canonical non-overlapping layout.'
    }
    Assert-RvaRangeWithin -Rva $functionsRva -Size (4 * $numberOfFunctions) -RegionRva $exportRva -RegionSize $exportSize -Description 'Export address table'
    Assert-RvaRangeWithin -Rva $namesRva -Size (4 * $numberOfNames) -RegionRva $exportRva -RegionSize $exportSize -Description 'Export name pointer table'
    Assert-RvaRangeWithin -Rva $ordinalsRva -Size (2 * $numberOfNames) -RegionRva $exportRva -RegionSize $exportSize -Description 'Export ordinal table'
    $moduleName = Read-AsciiZWithinRange -Rva $moduleNameRva -RegionRva $exportRva -RegionSize $exportSize -Sections $sections.ToArray() -Bytes $bytes -Description 'Export DLL name'
    if ($moduleName -cne 'Sharnou.dll') { Fail-PE 'DLL export name must be the canonical Sharnou.dll identity.' }
    $stringCursor = $moduleNameRva + [UInt64]$moduleName.Length + 1
    $lastName = $null
    $functionTargets = [System.Collections.Generic.HashSet[UInt32]]::new()
    for ($index = 0; $index -lt [int]$numberOfNames; $index++) {
        $nameRva = [UInt64](Read-U32 -Bytes $bytes -Offset ((Convert-RvaToOffset -Rva $namesRva -Size (4 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length) + (4 * $index)))
        if ($nameRva -ne $stringCursor) { Fail-PE 'Export strings are overlapping, reordered, or contain unaccounted gaps.' }
        $exportName = Read-AsciiZWithinRange -Rva $nameRva -RegionRva $exportRva -RegionSize $exportSize -Sections $sections.ToArray() -Bytes $bytes -Description 'Export name'
        if ($exportName -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Fail-PE 'Export name is not a permitted ASCII identifier.' }
        if ($null -ne $lastName -and [StringComparer]::Ordinal.Compare($lastName, $exportName) -ge 0) {
            Fail-PE 'Export name pointer table is not strictly ordinal-sorted or contains a duplicate.'
        }
        $ordinalOffset = Convert-RvaToOffset -Rva $ordinalsRva -Size (2 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length
        $ordinalIndex = [UInt64](Read-U16 -Bytes $bytes -Offset ($ordinalOffset + (2 * $index)))
        if ($ordinalIndex -ne [UInt64]$index) { Fail-PE 'Export name-to-ordinal mapping is invalid, duplicated, or nondeterministic.' }
        $functionOffset = Convert-RvaToOffset -Rva $functionsRva -Size (4 * $numberOfFunctions) -Sections $sections.ToArray() -FileSize $bytes.Length
        $functionRva = [UInt32](Read-U32 -Bytes $bytes -Offset ($functionOffset + (4 * $ordinalIndex)))
        if ($functionRva -eq 0 -or $functionRva -lt $text.Rva -or $functionRva -ge ($text.Rva + $text.VirtualSize)) {
            Fail-PE 'Export function RVA is null or does not resolve inside executable .text.'
        }
        if (-not $functionTargets.Add($functionRva)) { Fail-PE 'Multiple named exports alias the same function RVA in the canonical profile.' }
        $null = Convert-RvaToOffset -Rva $functionRva -Size 1 -Sections $sections.ToArray() -FileSize $bytes.Length
        $stringCursor += [UInt64]$exportName.Length + 1
        $lastName = $exportName
    }
    if ($stringCursor -ne ($exportRva + $exportSize)) { Fail-PE 'Export directory contains trailing or unreferenced bytes.' }
    $entryOffset = Convert-RvaToOffset -Rva $entryRva -Size 6 -Sections $sections.ToArray() -FileSize $bytes.Length
    $expectedDllMain = [byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)
    for ($j = 0; $j -lt $expectedDllMain.Length; $j++) {
        if ($bytes[$entryOffset + $j] -ne $expectedDllMain[$j]) { Fail-PE 'DLL entrypoint must be the loader-lock-safe TRUE stub.' }
    }
}
$relocOffset = Convert-RvaToOffset -Rva $relocRva -Size $relocSize -Sections $sections.ToArray() -FileSize $bytes.Length
$pageRva = [UInt64](Read-U32 -Bytes $bytes -Offset $relocOffset)
$blockSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($relocOffset + 4))
if ($blockSize -ne 12 -or $relocSize -ne 12) { Fail-PE 'Expected one 12-byte base-relocation block.' }
$entry = Read-U16 -Bytes $bytes -Offset ($relocOffset + 8)
$padding = Read-U16 -Bytes $bytes -Offset ($relocOffset + 10)
$relocType = $entry -shr 12
$relocTarget = $pageRva + [UInt64]($entry -band 0x0FFF)
if ($relocType -ne 10 -or $relocTarget -ne $rdata.Rva -or $padding -ne 0) { Fail-PE 'Base relocation does not contain one DIR64 relocation for the .rdata anchor.' }
$anchorOffset = Convert-RvaToOffset -Rva $rdata.Rva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
$anchor = Read-U64 -Bytes $bytes -Offset $anchorOffset
if ($anchor -ne ($imageBase + $entryRva)) { Fail-PE 'Relocation anchor does not equal ImageBase + entry-point RVA.' }

if ($ImageKind -eq 'DynamicLibrary') {
    $importLabel = if ($AllowNativeSehCatchTransferImportTest) { 'two KERNEL32.dll!RaiseException/RtlUnwindEx C3.0 test imports' } elseif ($AllowNativeSehRaiseExceptionTestImport) { 'one KERNEL32.dll!RaiseException test import' } else { 'no OS imports' }
    Write-Host ("PE verifier: PASS - AMD64 PE32+ DLL, {0} sections, {1} named exports, {2} runtime functions, {3}." -f $sectionCount, $numberOfNames, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0}),$importLabel) -ForegroundColor Green
} else {
    Write-Host ("PE verifier: PASS - AMD64 PE32+, {0} sections, {1} DLLs, {2} APIs, {3} runtime functions." -f $sectionCount, $foundDlls.Count, $foundImports.Count, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0})) -ForegroundColor Green
}
