[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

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
if ($sectionCount -ne 6 -or $optionalSize -ne 240) { Fail-PE 'Expected exactly six sections and a 240-byte PE32+ optional header.' }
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
if (($characteristics -band 0x8140) -ne 0x8140) { Fail-PE 'DYNAMIC_BASE, NX_COMPAT, and TERMINAL_SERVER_AWARE must all be enabled.' }
if ((Read-U32 -Bytes $bytes -Offset ($opt + 108)) -ne 16) { Fail-PE 'PE data-directory count must be exactly 16.' }

$sectionTable = $opt + $optionalSize
$expectedHeaders = Align-Up-PE -Value ([UInt64]($sectionTable + ($sectionCount * 40))) -Alignment $fileAlignment
if ($sizeHeaders -ne $expectedHeaders) { Fail-PE ("SizeOfHeaders is not the exact aligned header/table extent (expected 0x{0:X}, got 0x{1:X})." -f $expectedHeaders,$sizeHeaders) }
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
$expectedSectionNames = @('.text', '.rdata', '.idata', '.reloc', '.pdata', '.xdata')
$actualSectionNames = @($sections | ForEach-Object { [string]$_.Name })
for ($sectionIndex = 0; $sectionIndex -lt $expectedSectionNames.Count; $sectionIndex++) {
    if ($actualSectionNames.Count -ne $expectedSectionNames.Count -or $actualSectionNames[$sectionIndex] -cne $expectedSectionNames[$sectionIndex]) {
        Fail-PE ("PE sections must appear in exact order .text/.rdata/.idata/.reloc/.pdata/.xdata; index {0} is '{1}'." -f $sectionIndex,$actualSectionNames[$sectionIndex])
    }
}
$expectedRawPointer = $sizeHeaders
foreach ($section in $sections) {
    if ([UInt64]$section.RawPointer -ne $expectedRawPointer) { Fail-PE ("Section '{0}' raw data is not placed directly after the previous aligned section." -f $section.Name) }
    $expectedRawPointer = [UInt64]$section.RawPointer + [UInt64]$section.RawSize
}
if ($expectedRawPointer -ne [UInt64]$bytes.Length) { Fail-PE 'The file has trailing bytes or the final section raw extent is inaccurate.' }

$text = $sections | Where-Object Name -eq '.text' | Select-Object -First 1
$rdata = $sections | Where-Object Name -eq '.rdata' | Select-Object -First 1
$idata = $sections | Where-Object Name -eq '.idata' | Select-Object -First 1
$reloc = $sections | Where-Object Name -eq '.reloc' | Select-Object -First 1
$pdata = $sections | Where-Object Name -eq '.pdata' | Select-Object -First 1
$xdata = $sections | Where-Object Name -eq '.xdata' | Select-Object -First 1
if ($text.Rva -ne 0x1000) { Fail-PE '.text must start at RVA 0x1000.' }
$expectedRdata = $text.Rva + (Align-Up-PE -Value $text.VirtualSize -Alignment $sectionAlignment)
$expectedIdata = $rdata.Rva + (Align-Up-PE -Value $rdata.VirtualSize -Alignment $sectionAlignment)
$expectedReloc = $idata.Rva + (Align-Up-PE -Value $idata.VirtualSize -Alignment $sectionAlignment)
$expectedPdata = $reloc.Rva + (Align-Up-PE -Value $reloc.VirtualSize -Alignment $sectionAlignment)
$expectedXdata = $pdata.Rva + (Align-Up-PE -Value $pdata.VirtualSize -Alignment $sectionAlignment)
if ($rdata.Rva -ne $expectedRdata -or $idata.Rva -ne $expectedIdata -or $reloc.Rva -ne $expectedReloc -or $pdata.Rva -ne $expectedPdata -or $xdata.Rva -ne $expectedXdata) { Fail-PE 'Section RVAs do not follow the aligned preceding sections.' }
$expectedSizeImage = $xdata.Rva + (Align-Up-PE -Value $xdata.VirtualSize -Alignment $sectionAlignment)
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
if (($idata.Flags -band [UInt32]3221225472) -ne [UInt32]3221225472) { Fail-PE '.idata must be readable and writable.' }
if (($reloc.Flags -band 0x02000000) -eq 0) { Fail-PE '.reloc must be discardable.' }
foreach ($section in @($pdata, $xdata)) { if (($section.Flags -band 0x40000000) -eq 0 -or ($section.Flags -band 0xA0000000) -ne 0) { Fail-PE "$($section.Name) must be read-only initialized data." } }
if ($entryRva -lt $text.Rva -or $entryRva -ge ($text.Rva + $text.VirtualSize)) { Fail-PE 'Entry point is outside .text.' }

$exceptionRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 136))
$exceptionSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 140))
if ($exceptionRva -ne [UInt64]$pdata.Rva -or $exceptionSize -ne [UInt64]$pdata.VirtualSize -or $exceptionSize -lt 12 -or ($exceptionSize % 12) -ne 0) {
    Fail-PE 'x64 exception directory must cover the complete .pdata runtime-function table.'
}
$exceptionOffset = Convert-RvaToOffset -Rva $exceptionRva -Size $exceptionSize -Sections $sections.ToArray() -FileSize $bytes.Length
$runtimeFunctionCount = [int]($exceptionSize / 12)
$previousEndRva = [UInt64]0
$previousBeginRva = [UInt64]0
$stackProbeInstructionPrefix = [byte[]]@(0x55, 0x48, 0x89, 0xE5, 0xB8)
$stackAllocOpcode = [byte[]]@(0x48, 0x81, 0xEC)
$stackProbeCompare = [byte[]]@(0x49, 0x81, 0xFB, 0x00, 0x10, 0x00, 0x00)
$stackProbeSubPointer = [byte[]]@(0x49, 0x81, 0xEA, 0x00, 0x10, 0x00, 0x00)
$stackProbeTouch = [byte[]]@(0x41, 0xF6, 0x02, 0x00)
$stackProbeSubRemaining = [byte[]]@(0x49, 0x81, 0xEB, 0x00, 0x10, 0x00, 0x00)
$stackProbeSubTail = [byte[]]@(0x4D, 0x29, 0xDA)
$stackProbeHelperRva = [Int64]-1
$unwindRanges = [System.Collections.Generic.List[object]]::new()
$nonvolatileRegisters = @(3,5,6,7,12,13,14,15)
for ($runtimeIndex = 0; $runtimeIndex -lt $runtimeFunctionCount; $runtimeIndex++) {
    $runtimeOffset = $exceptionOffset + ($runtimeIndex * 12)
    $beginRva = [UInt64](Read-U32 -Bytes $bytes -Offset $runtimeOffset)
    $endRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($runtimeOffset + 4))
    $unwindRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($runtimeOffset + 8))
    if ($beginRva -lt $text.Rva -or $endRva -le $beginRva -or $endRva -gt ($text.Rva + $text.VirtualSize)) {
        Fail-PE ("RUNTIME_FUNCTION {0} has an invalid .text range." -f $runtimeIndex)
    }
    if ($runtimeIndex -gt 0 -and ($beginRva -le $previousBeginRva -or $beginRva -lt $previousEndRva)) {
        Fail-PE 'RUNTIME_FUNCTION BeginAddress values must be strictly ascending and ranges must not overlap.'
    }
    $previousBeginRva = $beginRva
    $previousEndRva = $endRva
    if ($unwindRva -lt $xdata.Rva -or ($unwindRva + 4) -gt ($xdata.Rva + $xdata.VirtualSize) -or ($unwindRva % 4) -ne 0) {
        Fail-PE 'RUNTIME_FUNCTION unwind RVA is outside .xdata or is not 4-byte aligned.'
    }
    $unwindOffset = Convert-RvaToOffset -Rva $unwindRva -Size 4 -Sections $sections.ToArray() -FileSize $bytes.Length
    $versionFlags = [int]$bytes[$unwindOffset]
    $version = $versionFlags -band 0x07
    $flags = $versionFlags -shr 3
    $prologSize = [int]$bytes[$unwindOffset + 1]
    $countOfCodes = [int]$bytes[$unwindOffset + 2]
    $frameRegister = [int]($bytes[$unwindOffset + 3] -band 0x0F)
    $frameOffset = [int]($bytes[$unwindOffset + 3] -shr 4)
    if ($version -ne 1 -or $flags -ne 0) { Fail-PE 'Only version-1, non-chained x64 UNWIND_INFO is supported.' }
    if ($prologSize -ne 21 -or $prologSize -ge ($endRva - $beginRva)) { Fail-PE 'UNWIND_INFO prologue size is invalid for the generated stack-probe frame.' }
    if ($frameRegister -ne 5 -or $frameOffset -ne 0) { Fail-PE 'UNWIND_INFO must describe the generated RBP frame register and zero frame offset.' }
    if ($countOfCodes -lt 4 -or $countOfCodes -gt 32) { Fail-PE 'UNWIND_INFO has an unsupported unwind-code slot count.' }
    $physicalCodeSlots = [int]([Math]::Ceiling([double]$countOfCodes / 2.0) * 2)
    $unwindSize = 4 + ($physicalCodeSlots * 2)
    if (($unwindRva + $unwindSize) -gt ($xdata.Rva + $xdata.VirtualSize)) { Fail-PE 'UNWIND_INFO code array exceeds .xdata.' }
    $textOffset = Convert-RvaToOffset -Rva $beginRva -Size ([UInt64]$prologSize) -Sections $sections.ToArray() -FileSize $bytes.Length
    $slotIndex = 0
    $lastCodeOffset = 256
    $frameSize = 0
    $allocationCount = 0
    $frameSetCount = 0
    $rbpPushCount = 0
    $frameSetCodeOffset = 0
    $rbpPushCodeOffset = 0
    $savedNonvolatileRanges = [System.Collections.Generic.List[int]]::new()
    $unwindSaveRegisters = [System.Collections.Generic.HashSet[int]]::new()
    while ($slotIndex -lt $countOfCodes) {
        $codeOffset = [int]$bytes[$unwindOffset + 4 + ($slotIndex * 2)]
        $operationByte = [int]$bytes[$unwindOffset + 5 + ($slotIndex * 2)]
        $operation = $operationByte -band 0x0F
        $opInfo = $operationByte -shr 4
        if ($codeOffset -le 0 -or $codeOffset -gt $prologSize -or $codeOffset -ge $lastCodeOffset) { Fail-PE 'UNWIND_CODE offsets must be valid and strictly descending within the prologue.' }
        $lastCodeOffset = $codeOffset
        switch ($operation) {
            0 { # UWOP_PUSH_NONVOL
                if ($opInfo -notin $nonvolatileRegisters) { Fail-PE 'UWOP_PUSH_NONVOL names a volatile or unsupported register.' }
                if (-not $unwindSaveRegisters.Add($opInfo)) { Fail-PE 'UNWIND_INFO saves the same nonvolatile register more than once.' }
                if ($opInfo -eq 5) { $rbpPushCount++; $rbpPushCodeOffset = $codeOffset }
                $slotIndex++
            }
            1 { # UWOP_ALLOC_LARGE
                if ($allocationCount -ne 0 -or $opInfo -notin @(0,1)) { Fail-PE 'UWOP_ALLOC_LARGE has duplicate allocation or invalid OpInfo.' }
                $allocationCount++
                if ($opInfo -eq 0) {
                    if (($slotIndex + 1) -ge $countOfCodes) { Fail-PE 'UWOP_ALLOC_LARGE scaled form is missing its extra slot.' }
                    $frameSize = [int](Read-U16 -Bytes $bytes -Offset ($unwindOffset + 4 + (($slotIndex + 1) * 2))) * 8
                    $slotIndex += 2
                } else {
                    if (($slotIndex + 2) -ge $countOfCodes) { Fail-PE 'UWOP_ALLOC_LARGE far form is missing its two extra slots.' }
                    $frameSize = [int](Read-U32 -Bytes $bytes -Offset ($unwindOffset + 4 + (($slotIndex + 1) * 2)))
                    $slotIndex += 3
                }
                if ($frameSize -lt 0x1000 -or $frameSize -gt 0x100000 -or ($frameSize % 16) -ne 0) { Fail-PE 'UWOP_ALLOC_LARGE frame allocation is outside the compiler frame policy.' }
                if ($opInfo -eq 0 -and $frameSize -gt 0x7FFF8) { Fail-PE 'UWOP_ALLOC_LARGE scaled form overflows its 16-bit size slot.' }
                if ($opInfo -eq 1 -and $frameSize -le 0x7FFF8) { Fail-PE 'UWOP_ALLOC_LARGE 32-bit form is non-canonical for this frame size.' }
            }
            2 { # UWOP_ALLOC_SMALL
                if ($allocationCount -ne 0) { Fail-PE 'UNWIND_INFO contains multiple stack-allocation operations.' }
                $allocationCount++
                $frameSize = (8 * $opInfo) + 8
                if ($frameSize -gt 128 -or ($frameSize % 8) -ne 0) { Fail-PE 'UWOP_ALLOC_SMALL has an invalid allocation size.' }
                $slotIndex++
            }
            3 { # UWOP_SET_FPREG
                if ($opInfo -ne 0 -or $frameRegister -eq 0) { Fail-PE 'UWOP_SET_FPREG has invalid OpInfo or no frame register.' }
                $frameSetCount++
                $frameSetCodeOffset = $codeOffset
                $slotIndex++
            }
            4 { # UWOP_SAVE_NONVOL
                if ($opInfo -notin $nonvolatileRegisters -or ($slotIndex + 1) -ge $countOfCodes) { Fail-PE 'UWOP_SAVE_NONVOL has an invalid register or missing offset slot.' }
                if (-not $unwindSaveRegisters.Add($opInfo)) { Fail-PE 'UNWIND_INFO saves the same nonvolatile register more than once.' }
                $saveOffset = [int](Read-U16 -Bytes $bytes -Offset ($unwindOffset + 4 + (($slotIndex + 1) * 2))) * 8
                $savedNonvolatileRanges.Add($saveOffset)
                $slotIndex += 2
            }
            5 { # UWOP_SAVE_NONVOL_FAR
                if ($opInfo -notin $nonvolatileRegisters -or ($slotIndex + 2) -ge $countOfCodes) { Fail-PE 'UWOP_SAVE_NONVOL_FAR has an invalid register or missing offset slots.' }
                if (-not $unwindSaveRegisters.Add($opInfo)) { Fail-PE 'UNWIND_INFO saves the same nonvolatile register more than once.' }
                $saveOffset = [int](Read-U32 -Bytes $bytes -Offset ($unwindOffset + 4 + (($slotIndex + 1) * 2)))
                $savedNonvolatileRanges.Add($saveOffset)
                $slotIndex += 3
            }
            default { Fail-PE ("Unsupported x64 unwind operation {0}." -f $operation) }
        }
    }
    if ($allocationCount -ne 1 -or $frameSetCount -ne 1 -or $rbpPushCount -ne 1) { Fail-PE 'UNWIND_INFO must contain one stack allocation, one frame-register setup, and one RBP nonvolatile save.' }
    if ($frameSetCodeOffset -ne 4 -or $rbpPushCodeOffset -ne 1) { Fail-PE 'UWOP_SET_FPREG and UWOP_PUSH_NONVOL offsets do not match the emitted RBP prologue.' }
    foreach ($saveOffset in $savedNonvolatileRanges) { if ($saveOffset -lt 0 -or ($saveOffset + 8) -gt $frameSize -or ($saveOffset % 8) -ne 0) { Fail-PE 'UWOP_SAVE_NONVOL stack offset is outside or unaligned within the allocated frame.' } }
    if (($countOfCodes % 2) -ne 0) {
        if ($bytes[$unwindOffset + 4 + ($countOfCodes * 2)] -ne 0 -or $bytes[$unwindOffset + 5 + ($countOfCodes * 2)] -ne 0) { Fail-PE 'UNWIND_INFO alignment padding is not zero.' }
    }
    $unwindRanges.Add([pscustomobject]@{ Start=[UInt64]$unwindRva; End=([UInt64]$unwindRva + [UInt64]$unwindSize); Index=$runtimeIndex })

    # The generated prologue saves RBP, calls the private leaf stack probe,
    # then performs a fixed allocation; each semantic opcode is cross-checked.
    for ($byteIndex = 0; $byteIndex -lt $stackProbeInstructionPrefix.Length; $byteIndex++) {
        if ($bytes[$textOffset + $byteIndex] -ne $stackProbeInstructionPrefix[$byteIndex]) { Fail-PE 'Function prologue does not start with the expected frame-pointer and stack-probe instructions.' }
    }
    $encodedFrameSize = [BitConverter]::ToInt32($bytes, $textOffset + 5)
    if ($encodedFrameSize -ne $frameSize -or $bytes[$textOffset + 9] -ne 0xE8) { Fail-PE 'Stack-probe call or allocation immediate is invalid.' }
    for ($byteIndex = 0; $byteIndex -lt $stackAllocOpcode.Length; $byteIndex++) {
        if ($bytes[$textOffset + 14 + $byteIndex] -ne $stackAllocOpcode[$byteIndex]) { Fail-PE 'Fixed stack allocation opcode is invalid.' }
    }
    $allocImmediate = [BitConverter]::ToInt32($bytes, $textOffset + 17)
    if ($allocImmediate -ne $frameSize) { Fail-PE 'Final SUB RSP allocation and UNWIND_INFO frame sizes do not match.' }
    $callDisplacement = [BitConverter]::ToInt32($bytes, $textOffset + 10)
    $currentProbeTarget = [Int64]$beginRva + 14 + [Int64]$callDisplacement
    if ($stackProbeHelperRva -lt 0) { $stackProbeHelperRva = $currentProbeTarget }
    elseif ($currentProbeTarget -ne $stackProbeHelperRva) { Fail-PE 'Generated functions do not share the same stack-probe helper.' }
}
if ($runtimeFunctionCount -lt 1) { Fail-PE 'At least the PE entry point must have unwind metadata.' }
for ($rangeIndex = 0; $rangeIndex -lt $unwindRanges.Count; $rangeIndex++) {
    for ($otherIndex = $rangeIndex + 1; $otherIndex -lt $unwindRanges.Count; $otherIndex++) {
        $a = $unwindRanges[$rangeIndex]; $b = $unwindRanges[$otherIndex]
        if ($a.Start -lt $b.End -and $b.Start -lt $a.End) { Fail-PE 'Distinct RUNTIME_FUNCTION entries share overlapping .xdata UNWIND_INFO records.' }
    }
}
if ($stackProbeHelperRva -lt [Int64]$previousEndRva -or $stackProbeHelperRva -ge ([Int64]$text.Rva + [Int64]$text.VirtualSize)) { Fail-PE 'Stack-probe helper is not located after the managed function ranges inside .text.' }
# The private x64 stack-probe helper is a leaf routine. It preserves RAX,
# register arguments, nonvolatile registers, and RSP; only R10/R11 and flags
# are volatile. Validate every opcode and rel32 target in its page-walk loop.
$probeHelperOffset = Convert-RvaToOffset -Rva ([UInt64]$stackProbeHelperRva) -Size 63 -Sections $sections.ToArray() -FileSize $bytes.Length
$helperPatterns = @(
    [pscustomobject]@{ Offset = 0; Bytes = [byte[]]@(0x49, 0x89, 0xE2) },
    [pscustomobject]@{ Offset = 3; Bytes = [byte[]]@(0x49, 0x89, 0xC3) },
    [pscustomobject]@{ Offset = 6; Bytes = [byte[]]@(0x49, 0x83, 0xEB, 0x08) },
    [pscustomobject]@{ Offset = 10; Bytes = $stackProbeCompare },
    [pscustomobject]@{ Offset = 17; Bytes = [byte[]]@(0x0F, 0x82) },
    [pscustomobject]@{ Offset = 23; Bytes = $stackProbeSubPointer },
    [pscustomobject]@{ Offset = 30; Bytes = $stackProbeTouch },
    [pscustomobject]@{ Offset = 34; Bytes = $stackProbeSubRemaining },
    [pscustomobject]@{ Offset = 41; Bytes = [byte[]]@(0xE9) },
    [pscustomobject]@{ Offset = 46; Bytes = [byte[]]@(0x4D, 0x85, 0xDB) },
    [pscustomobject]@{ Offset = 49; Bytes = [byte[]]@(0x0F, 0x84) },
    [pscustomobject]@{ Offset = 55; Bytes = $stackProbeSubTail },
    [pscustomobject]@{ Offset = 58; Bytes = $stackProbeTouch },
    [pscustomobject]@{ Offset = 62; Bytes = [byte[]]@(0xC3) }
)
foreach ($pattern in $helperPatterns) {
    for ($byteIndex = 0; $byteIndex -lt $pattern.Bytes.Length; $byteIndex++) {
        if ($bytes[$probeHelperOffset + $pattern.Offset + $byteIndex] -ne $pattern.Bytes[$byteIndex]) { Fail-PE 'Private stack-probe helper instruction sequence is malformed.' }
    }
}
$probeBelowDisp = [BitConverter]::ToInt32($bytes, $probeHelperOffset + 19)
$probeBelowTarget = 23 + $probeBelowDisp
$probeLoopDisp = [BitConverter]::ToInt32($bytes, $probeHelperOffset + 42)
$probeLoopTarget = 46 + $probeLoopDisp
$probeDoneDisp = [BitConverter]::ToInt32($bytes, $probeHelperOffset + 51)
$probeDoneTarget = 55 + $probeDoneDisp
if ($probeBelowTarget -ne 46 -or $probeLoopTarget -ne 10 -or $probeDoneTarget -ne 62) { Fail-PE 'Private stack-probe helper branch fixups do not target the page loop, tail probe, and return correctly.' }

if ($runtimeFunctionCount -lt 1) { Fail-PE 'At least the PE entry point must have unwind metadata.' }

$importRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 120))
$importSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 124))
$relocRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 152))
$relocSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 156))
$iatRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 208))
$iatSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 212))
if ($importSize -lt 20 -or $relocSize -lt 12 -or $iatSize -lt 8) { Fail-PE 'Import, IAT, or relocation directory is missing.' }
if ($importRva -lt $idata.Rva -or ($importRva + $importSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'Import directory is outside .idata.' }
if ($iatRva -lt $idata.Rva -or ($iatRva + $iatSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'IAT directory is outside .idata.' }
if($iatSize -ne 0x1A0){Fail-PE 'Canonical 43-symbol IAT directory must cover exactly 0x70..0x20F.'}
if ($relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) { Fail-PE 'Relocation directory is outside .reloc.' }
if (($importRva % 4) -ne 0 -or ($importSize % 20) -ne 0 -or ($iatRva % 8) -ne 0 -or ($iatSize % 8) -ne 0) {
    Fail-PE 'Import descriptor, IAT, or ILT directory alignment is invalid.'
}
if ($importSize -lt 40 -or $relocSize -ne 12 -or $iatSize -lt 8) { Fail-PE 'Import, IAT, or relocation directory is missing or has a non-canonical size.' }
if ($importRva -lt $idata.Rva -or ($importRva + $importSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'Import directory is outside .idata.' }
if ($iatRva -lt $idata.Rva -or ($iatRva + $iatSize) -gt ($idata.Rva + $idata.VirtualSize)) { Fail-PE 'IAT directory is outside .idata.' }
if($iatSize -ne 0x1A0){Fail-PE 'Canonical 43-symbol IAT directory must cover exactly 0x70..0x20F.'}
if ($relocRva -ne $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) { Fail-PE 'Relocation directory is outside or does not begin at .reloc.' }
$importOffset = Convert-RvaToOffset -Rva $importRva -Size $importSize -Sections $sections.ToArray() -FileSize $bytes.Length
$idataRanges = [System.Collections.Generic.List[object]]::new()
$idataRanges.Add([pscustomobject]@{ Start=$importRva; End=($importRva+$importSize); Name='Import descriptors' })
$lookupRanges = [System.Collections.Generic.List[object]]::new()
$iatRanges = [System.Collections.Generic.List[object]]::new()
$foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$seenNameRvas = [System.Collections.Generic.HashSet[UInt64]]::new()
$seenDllRvas = [System.Collections.Generic.HashSet[UInt64]]::new()
$descriptorIndex = 0
$minimumIatRva = [UInt64]::MaxValue
$maximumIatEnd = [UInt64]0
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
    if ($oft -eq 0 -or $nameRva -eq 0 -or $firstThunk -eq 0) { Fail-PE ("Import descriptor {0} must supply OriginalFirstThunk, Name, and FirstThunk." -f $descriptorIndex) }
    if (($oft % 8) -ne 0 -or ($firstThunk % 8) -ne 0) { Fail-PE ("Import descriptor {0} ILT/IAT start is not 8-byte aligned." -f $descriptorIndex) }
    if ($oft -eq $firstThunk) { Fail-PE ("Import descriptor {0} reuses the ILT as its IAT." -f $descriptorIndex) }

    $dllName = Read-AsciiZAtRva -Rva $nameRva -Sections $sections.ToArray() -Bytes $bytes
    if ([string]::IsNullOrWhiteSpace($dllName) -or $dllName -notin @('KERNEL32.dll','USER32.dll','D3D11.dll','DXGI.dll')) { Fail-PE ("Import descriptor {0} names an unsupported DLL." -f $descriptorIndex) }
    $expectedDllOffsets=@{'KERNEL32.dll'=0x210;'USER32.dll'=0x21D;'D3D11.dll'=0x228;'DXGI.dll'=0x232}
    if($nameRva -ne ([UInt64]$idata.Rva+[UInt64]$expectedDllOffsets[$dllName])){Fail-PE ("Import descriptor {0} DLL-name record is not at its canonical .idata offset." -f $descriptorIndex)}
    $null = $foundDlls.Add($dllName)
    if ($seenDllRvas.Add([UInt64]$nameRva)) {
        $dllLength = [System.Text.Encoding]::ASCII.GetByteCount($dllName) + 1
        $null = Convert-RvaToOffset -Rva $nameRva -Size ([UInt64]$dllLength) -Sections $sections.ToArray() -FileSize $bytes.Length
        $idataRanges.Add([pscustomobject]@{ Start=$nameRva; End=($nameRva+[UInt64]$dllLength); Name=("DLL name "+$dllName) })
    }

    $thunkTerminated = $false
    $thunkCount = 0
    for ($thunkIndex = 0; $thunkIndex -lt 128; $thunkIndex++) {
        $thunkRva = $oft + ([UInt64]$thunkIndex * 8)
        $thunkOffset = Convert-RvaToOffset -Rva $thunkRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
        $thunkValue = Read-U64 -Bytes $bytes -Offset $thunkOffset
        $iatEntryRva = $firstThunk + ([UInt64]$thunkIndex * 8)
        $iatEntryOffset = Convert-RvaToOffset -Rva $iatEntryRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
        $iatValue = Read-U64 -Bytes $bytes -Offset $iatEntryOffset
        if ($thunkValue -eq 0) {
            if ($iatValue -ne 0) { Fail-PE ("IAT terminator for '$dllName' is nonzero.") }
            $thunkTerminated = $true
            $thunkCount = $thunkIndex + 1
            break
        }
        if ($iatValue -ne $thunkValue) { Fail-PE ("IAT/ILT contents differ before loader binding for '$dllName'.") }
        if ($thunkValue -gt [UInt32]::MaxValue -or ($thunkValue % 2) -ne 0) { Fail-PE 'Import-by-name RVA is invalid or not 2-byte aligned.' }
        if($thunkValue -lt ([UInt64]$idata.Rva+0x240) -or $thunkValue -ge ([UInt64]$idata.Rva+0x540)){Fail-PE 'Hint/Name record is outside the canonical 0x240..0x53F .idata range.'}
        $null = Convert-RvaToOffset -Rva ([UInt64]$thunkValue) -Size 3 -Sections $sections.ToArray() -FileSize $bytes.Length
        $importName = Read-AsciiZAtRva -Rva ($thunkValue + 2) -Sections $sections.ToArray() -Bytes $bytes
        if ([string]::IsNullOrWhiteSpace($importName)) { Fail-PE 'Import-by-name record has an empty API name.' }
        $null = $foundImports.Add($importName)
        if ($seenNameRvas.Add([UInt64]$thunkValue)) {
            $nameLength = [System.Text.Encoding]::ASCII.GetByteCount($importName) + 1
            $recordLength = [UInt64](2 + $nameLength)
            $null = Convert-RvaToOffset -Rva ([UInt64]$thunkValue) -Size $recordLength -Sections $sections.ToArray() -FileSize $bytes.Length
            $idataRanges.Add([pscustomobject]@{ Start=[UInt64]$thunkValue; End=([UInt64]$thunkValue+$recordLength); Name=("Hint/Name "+$importName) })
        }
    }
    if (-not $thunkTerminated -or $thunkCount -lt 2) { Fail-PE "Import lookup table for '$dllName' has no complete null-terminated thunk array." }
    $lookupLength = [UInt64]($thunkCount * 8)
    $iatEnd = $firstThunk + $lookupLength
    if ($firstThunk -lt $iatRva -or $iatEnd -gt ($iatRva + $iatSize)) { Fail-PE ("IAT table for '$dllName' escapes the declared IAT directory.") }
    $lookupRanges.Add([pscustomobject]@{ Start=$oft; End=($oft+$lookupLength); Name=("ILT "+$dllName) })
    $iatRanges.Add([pscustomobject]@{ Start=$firstThunk; End=$iatEnd; Name=("IAT "+$dllName) })
    if ($firstThunk -lt $minimumIatRva) { $minimumIatRva = $firstThunk }
    if ($iatEnd -gt $maximumIatEnd) { $maximumIatEnd = $iatEnd }
    $descriptorIndex++
}
if ($descriptorIndex -ne 9) { Fail-PE ("Expected exactly nine non-null import descriptors, found {0}." -f $descriptorIndex) }
if ($minimumIatRva -ne $iatRva -or ($maximumIatEnd - $minimumIatRva) -ne $iatSize) { Fail-PE 'IAT directory does not exactly cover the non-overlapping import-address tables.' }
foreach ($range in @($lookupRanges) + @($iatRanges)) { $idataRanges.Add($range) }
for ($rangeIndex = 0; $rangeIndex -lt $idataRanges.Count; $rangeIndex++) {
    for ($otherIndex = $rangeIndex + 1; $otherIndex -lt $idataRanges.Count; $otherIndex++) {
        $a = $idataRanges[$rangeIndex]; $b = $idataRanges[$otherIndex]
        if ($a.Start -lt $b.End -and $b.Start -lt $a.End) { Fail-PE ("Import structures overlap: '{0}' and '{1}'." -f $a.Name,$b.Name) }
    }
}
foreach ($dll in @('KERNEL32.dll', 'USER32.dll', 'D3D11.dll', 'DXGI.dll')) { if (-not $foundDlls.Contains($dll)) { Fail-PE "Missing required DLL '$dll'." } }
foreach ($api in @('GetStdHandle', 'WriteFile', 'ExitProcess', 'wsprintfA', 'CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex', 'CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow', 'D3D11CreateDeviceAndSwapChain', 'CreateDXGIFactory', 'QueryPerformanceCounter', 'QueryPerformanceFrequency', 'IsWindow', 'GetProcessHeap', 'HeapAlloc', 'HeapFree', 'GetCommandLineA', 'RtlMoveMemory', 'lstrlenA', 'VirtualAlloc', 'VirtualProtect', 'VirtualFree', 'FlushInstructionCache', 'LoadLibraryA', 'GetProcAddress', 'RtlAddFunctionTable', 'RtlDeleteFunctionTable', 'CreateDirectoryA', 'CreateProcessA', 'GetExitCodeProcess', 'SetHandleInformation')) {
    if (-not $foundImports.Contains($api)) { Fail-PE "Missing required imported API '$api'." }
}
if($foundImports.Count -ne 43){Fail-PE ("Expected exactly 43 distinct imported APIs, found {0}." -f $foundImports.Count)}
$relocOffset = Convert-RvaToOffset -Rva $relocRva -Size $relocSize -Sections $sections.ToArray() -FileSize $bytes.Length
$pageRva = [UInt64](Read-U32 -Bytes $bytes -Offset $relocOffset)
$blockSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($relocOffset + 4))
if ($blockSize -ne 12 -or $relocSize -ne 12 -or ($pageRva % 0x1000) -ne 0) { Fail-PE 'Base relocation block size or page alignment is invalid.' }
$entry = Read-U16 -Bytes $bytes -Offset ($relocOffset + 8)
$padding = Read-U16 -Bytes $bytes -Offset ($relocOffset + 10)
$relocType = $entry -shr 12
$relocTarget = $pageRva + [UInt64]($entry -band 0x0FFF)
if ($relocType -ne 10 -or $pageRva -ne $rdata.Rva -or $relocTarget -ne $rdata.Rva -or $padding -ne 0) { Fail-PE 'Base relocation must contain one page-bounded DIR64 relocation for the .rdata anchor and a zero ABSOLUTE pad.' }
$anchorOffset = Convert-RvaToOffset -Rva $rdata.Rva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
$anchor = Read-U64 -Bytes $bytes -Offset $anchorOffset
if ($anchor -ne ($imageBase + $entryRva)) { Fail-PE 'Relocation anchor does not equal ImageBase + entry-point RVA.' }

Write-Host ("PE verifier: PASS - AMD64 PE32+, 6 sections, {0} DLLs, {1} APIs, x64 unwind and stack probing verified." -f $foundDlls.Count, $foundImports.Count) -ForegroundColor Green
