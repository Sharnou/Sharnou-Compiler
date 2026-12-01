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
    if ($Size -eq 0 -or $Rva -gt ([UInt64]::MaxValue - $Size)) {
        Fail-PE 'RVA mapping range is empty or overflows 64-bit arithmetic.'
    }
    $requestedEnd = [UInt64]($Rva + $Size)
    foreach ($section in $Sections) {
        $start = [UInt64]$section.Rva
        $virtualEnd = $start + [UInt64]$section.VirtualSize
        $rawEnd = $start + [UInt64]$section.RawSize
        if ($Rva -ge $start -and $requestedEnd -le $virtualEnd -and $requestedEnd -le $rawEnd) {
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
    $end = -1
    foreach ($section in $Sections) {
        $sectionStart = [UInt64]$section.Rva
        $availableSize = [UInt64]$section.VirtualSize
        if ([UInt64]$section.RawSize -lt $availableSize) {
            $availableSize = [UInt64]$section.RawSize
        }
        $sectionEnd = $sectionStart + $availableSize
        if ($Rva -ge $sectionStart -and $Rva -lt $sectionEnd) {
            $end = [int]([UInt64]$section.RawPointer + $availableSize)
            break
        }
    }
    if ($end -lt $offset) { Fail-PE 'Import string has no bounded virtual and raw-backed section extent.' }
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
if ($sectionCount -ne 6 -or $optionalSize -lt 240) { Fail-PE 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' }
$opt = $pe + 24
if ((Read-U16 -Bytes $bytes -Offset $opt) -ne 0x020B) { Fail-PE 'Optional header is not PE32+.' }
$entryRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 16))
$imageBase = Read-U64 -Bytes $bytes -Offset ($opt + 24)
if (($imageBase % 0x10000) -ne 0) { Fail-PE 'ImageBase is not 64-KiB aligned.' }
$sectionAlignment = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 32))
$fileAlignment = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 36))
$sizeImage = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 56))
$sizeHeaders = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 60))
$characteristics = [UInt16](Read-U16 -Bytes $bytes -Offset ($opt + 70))
if ($sectionAlignment -ne 0x1000 -or $fileAlignment -ne 0x200) { Fail-PE 'Unexpected PE section or file alignment.' }
if (($characteristics -band 0x0100) -eq 0 -or ($characteristics -band 0x0040) -eq 0) { Fail-PE 'NX or DYNAMIC_BASE is not enabled.' }
if (($opt + $optionalSize) -gt $bytes.Length) { Fail-PE 'Optional header extends beyond end of file.' }
$directoryCount = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 108))
$directoryBytes = [UInt64]($optionalSize - 112)
$physicalDirectorySlots = [UInt64][Math]::Floor([double]$directoryBytes / 8.0)
if ($directoryCount -lt 16) { Fail-PE 'PE data-directory count is less than 16.' }
if ($directoryCount -gt $physicalDirectorySlots) { Fail-PE 'NumberOfRvaAndSizes exceeds complete data-directory slots in SizeOfOptionalHeader.' }
if ($directoryCount -gt 16) { Fail-PE 'Stage0 PE profile supports exactly the standard 16 data-directory entries.' }

$directoryNames = @('Export','Import','Resource','Exception','Security','BaseRelocation','Debug','Architecture','GlobalPointer','TLS','LoadConfiguration','BoundImport','IAT','DelayImport','CLR','Reserved')
$directoryEntries = New-Object 'System.Collections.Generic.List[object]'
for ($directoryIndex = 0; $directoryIndex -lt [int]$directoryCount; $directoryIndex++) {
    $directoryOffset = $opt + 112 + ($directoryIndex * 8)
    $address = [UInt64](Read-U32 -Bytes $bytes -Offset $directoryOffset)
    $directorySize = [UInt64](Read-U32 -Bytes $bytes -Offset ($directoryOffset + 4))
    if ($directoryIndex -in @(7,15) -and ($address -ne 0 -or $directorySize -ne 0)) {
        Fail-PE ("Reserved PE data-directory entry '$($directoryNames[$directoryIndex])' must be zero.")
    }
    if ($directoryIndex -eq 8) {
        if ($directorySize -ne 0) { Fail-PE 'GlobalPointer data-directory Size must be zero.' }
        if ($address -ne 0) { $directoryEntries.Add([pscustomobject]@{ Index=$directoryIndex; Name='GlobalPointer'; Address=$address; Size=$directorySize }) }
        continue
    }
    if (($address -eq 0) -xor ($directorySize -eq 0)) {
        Fail-PE ("PE data-directory entry '$($directoryNames[$directoryIndex])' has a half-zero address/size pair.")
    }
    if ($address -eq 0 -and $directorySize -eq 0) { continue }
    if ($directoryIndex -eq 4) {
        if (($address % 8) -ne 0) { Fail-PE 'Security directory file offset is not 8-byte aligned.' }
        $securityEnd = $address + $directorySize
        if ($securityEnd -lt $address -or $securityEnd -gt [UInt64]$bytes.Length) { Fail-PE 'Security directory file-offset range exceeds file bounds.' }
        $seenCertificateRevisions = [System.Collections.Generic.HashSet[UInt16]]::new()
        $seenCertificateTypes = [System.Collections.Generic.HashSet[UInt16]]::new()
        $certificateCursor = $address
        while ($certificateCursor -lt $securityEnd) {
            if (($certificateCursor + 8) -gt $securityEnd) { Fail-PE 'WIN_CERTIFICATE header is truncated.' }
            $certificateLength = [UInt64](Read-U32 -Bytes $bytes -Offset ([int]$certificateCursor))
            $certificateRevision = Read-U16 -Bytes $bytes -Offset ([int]($certificateCursor + 4))
            $certificateType = Read-U16 -Bytes $bytes -Offset ([int]($certificateCursor + 6))
            if ($certificateLength -lt 8 -or $certificateRevision -notin @(0x0100,0x0200) -or $certificateType -eq 0) {
                Fail-PE 'WIN_CERTIFICATE header fields or dwLength are invalid.'
            }
            if (-not $seenCertificateRevisions.Add([UInt16]$certificateRevision)) {
                Fail-PE 'WIN_CERTIFICATE wRevision values are not unique.'
            }
            if (-not $seenCertificateTypes.Add([UInt16]$certificateType)) {
                Fail-PE 'WIN_CERTIFICATE wCertificateType values are not unique.'
            }
            $paddedLength = [UInt64]([Math]::Ceiling([double]$certificateLength / 8.0) * 8.0)
            if (($certificateCursor + $paddedLength) -gt $securityEnd) { Fail-PE 'WIN_CERTIFICATE padded length exceeds Security directory size.' }
            $recordEnd = $certificateCursor + $certificateLength
            $paddedEnd = $certificateCursor + $paddedLength
            for ($paddingCursor = $recordEnd; $paddingCursor -lt $paddedEnd; $paddingCursor++) {
                if ($bytes[[int]$paddingCursor] -ne 0) {
                    Fail-PE 'WIN_CERTIFICATE alignment padding must be zero.'
                }
            }
            $certificateCursor += $paddedLength
        }
        if ($certificateCursor -ne $securityEnd) { Fail-PE 'WIN_CERTIFICATE padded lengths do not sum to Security directory size.' }
        $directoryEntries.Add([pscustomobject]@{ Index=4; Name='Security'; Address=$address; Size=$directorySize })
        continue
    }
    if ($directoryIndex -notin @(1,3,5,12)) {
        Fail-PE ("Stage0 PE profile does not support nonzero '$($directoryNames[$directoryIndex])' data directory.")
    }
    $directoryEntries.Add([pscustomobject]@{ Index=$directoryIndex; Name=$directoryNames[$directoryIndex]; Address=$address; Size=$directorySize })
}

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
$sectionTableEnd = [UInt64]($sectionTable + ($sectionCount * 40))
if ($sectionTableEnd -gt [UInt64]$bytes.Length) { Fail-PE 'Complete section-header table is outside the file.' }
$expectedSizeHeaders = Align-Up-PE -Value $sectionTableEnd -Alignment $fileAlignment
if ($sizeHeaders -ne $expectedSizeHeaders -or ($sizeHeaders % $fileAlignment) -ne 0 -or $sizeHeaders -gt [UInt64]$bytes.Length) {
    Fail-PE 'SizeOfHeaders does not match the complete aligned PE header and section table.'
}

# The certificate table is a file-offset structure and is not mapped into the image.
# Reject aliases into PE headers or section raw data; keep this distinct from RVA
# directory mapping and from Authenticode signature verification.
$securityDirectory = $directoryEntries | Where-Object { $_.Index -eq 4 } | Select-Object -First 1
if ($null -ne $securityDirectory) {
    $securityStart = [UInt64]$securityDirectory.Address
    $securityEnd = $securityStart + [UInt64]$securityDirectory.Size
    if ($securityStart -lt [UInt64]$sizeHeaders) {
        Fail-PE 'Security directory file range overlaps PE headers or section raw data.'
    }
    foreach ($section in $sections) {
        $rawStart = [UInt64]$section.RawPointer
        $rawEnd = $rawStart + [UInt64]$section.RawSize
        if ($securityStart -lt $rawEnd -and $rawStart -lt $securityEnd) {
            Fail-PE 'Security directory file range overlaps PE headers or section raw data.'
        }
    }

    # Stage0 emits no Debug directory and does not define an overlay region.
    # Its attribute certificate table therefore starts at the 8-byte-aligned
    # end of section raw data and terminates the image file. Keep this a
    # Stage0-profile rule; the general PE format permits Debug data immediately
    # after the certificate table when a supported Debug directory is present.
    $maximumSectionRawEnd = [UInt64]0
    foreach ($section in $sections) {
        $sectionRawEnd = [UInt64]$section.RawPointer + [UInt64]$section.RawSize
        if ($sectionRawEnd -gt $maximumSectionRawEnd) {
            $maximumSectionRawEnd = $sectionRawEnd
        }
    }
    $expectedSecurityStart = Align-Up-PE -Value $maximumSectionRawEnd -Alignment ([UInt64]8)
    if ($securityStart -ne $expectedSecurityStart) {
        Fail-PE 'Security directory must begin at the 8-byte-aligned end of section raw data.'
    }
    for ($alignmentOffset = $maximumSectionRawEnd; $alignmentOffset -lt $securityStart; $alignmentOffset++) {
        if ($bytes[[int]$alignmentOffset] -ne 0) {
            Fail-PE 'Security directory alignment padding must be zero.'
        }
    }
    if ($securityEnd -ne [UInt64]$bytes.Length) {
        Fail-PE 'Security directory must terminate at end of file.'
    }
}

# GlobalPointer is an RVA to an image value, not an extent: Size must remain zero,
# but the nonzero RVA must still identify a raw-backed location in this Stage0 image.
$globalPointerDirectory = $directoryEntries | Where-Object { $_.Index -eq 8 } | Select-Object -First 1
if ($null -ne $globalPointerDirectory) {
    $globalPointerRva = [UInt64]$globalPointerDirectory.Address
    if ($globalPointerRva -ge [UInt64]$sizeImage) { Fail-PE 'GlobalPointer RVA is outside SizeOfImage.' }
    $null = Convert-RvaToOffset -Rva $globalPointerRva -Size 1 -Sections $sections.ToArray() -FileSize $bytes.Length
}
foreach ($name in @('.text', '.rdata', '.idata', '.reloc', '.pdata', '.xdata')) { if (-not $seenNames.Contains($name)) { Fail-PE "Missing section '$name'." } }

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
if (($idata.Flags -band [UInt32]3221225472) -ne [UInt32]3221225472 -or ($idata.Flags -band 0x20000000) -ne 0) { Fail-PE '.idata must be readable and writable but not executable.' }
if (($reloc.Flags -band 0x40) -eq 0 -or ($reloc.Flags -band 0x40000000) -eq 0 -or ($reloc.Flags -band 0xA0000000) -ne 0 -or ($reloc.Flags -band 0x02000000) -eq 0) { Fail-PE '.reloc must be read-only initialized data and discardable.' }
foreach ($section in @($pdata, $xdata)) { if (($section.Flags -band 0x40000000) -eq 0 -or ($section.Flags -band 0xA0000000) -ne 0) { Fail-PE "$($section.Name) must be read-only initialized data." } }
if ($entryRva -lt $text.Rva -or $entryRva -ge ($text.Rva + $text.VirtualSize)) { Fail-PE 'Entry point is outside .text.' }

# Validate every supported RVA directory before consumers read it. First
# retain widened image bounds, then preserve directory ownership diagnostics,
# and finally require the complete range to be virtual and raw-backed.
# Security is a file-offset structure; GlobalPointer is handled as a one-byte RVA.
$directoryOwners = @{
    1  = [pscustomobject]@{ Name='.idata'; Diagnostic='Import directory is outside .idata.' }
    3  = [pscustomobject]@{ Name='.pdata'; Diagnostic='x64 exception directory must cover the complete .pdata runtime-function table.' }
    5  = [pscustomobject]@{ Name='.reloc'; Diagnostic='Relocation directory is outside .reloc.' }
    12 = [pscustomobject]@{ Name='.idata'; Diagnostic='IAT directory is outside .idata.' }
}
foreach ($directory in $directoryEntries) {
    if ($directory.Index -eq 4 -or $directory.Index -eq 8) { continue }
    $startRva = [UInt64]$directory.Address
    $rangeSize = [UInt64]$directory.Size
    $endRva = $startRva + $rangeSize
    if ($endRva -le $startRva -or $endRva -gt [UInt64]$sizeImage) {
        Fail-PE ("$($directory.Name) directory RVA range overflows or exceeds SizeOfImage.")
    }
    $owner = $directoryOwners[[int]$directory.Index]
    if ($null -eq $owner) { continue }
    $startSection = $sections |
        Where-Object { $startRva -ge [UInt64]$_.Rva -and $startRva -lt ([UInt64]$_.Rva + [UInt64]$_.VirtualSize) } |
        Select-Object -First 1
    if ($null -eq $startSection) {
        # A raw-padding or inter-section-gap RVA remains a generic mapping error.
        $null = Convert-RvaToOffset -Rva $startRva -Size $rangeSize -Sections $sections.ToArray() -FileSize $bytes.Length
        continue
    }
    if ($startSection.Name -ne $owner.Name) { Fail-PE $owner.Diagnostic }
    $ownerEnd = [UInt64]$startSection.Rva + [UInt64]$startSection.VirtualSize
    if ($endRva -gt $ownerEnd) { Fail-PE $owner.Diagnostic }
    $null = Convert-RvaToOffset -Rva $startRva -Size $rangeSize -Sections $sections.ToArray() -FileSize $bytes.Length
}

$exceptionRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 136))
$exceptionSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($opt + 140))
if ($exceptionRva -ne [UInt64]$pdata.Rva -or $exceptionSize -ne [UInt64]$pdata.VirtualSize -or $exceptionSize -lt 12 -or ($exceptionSize % 12) -ne 0) {
    Fail-PE 'x64 exception directory must cover the complete .pdata runtime-function table.'
}
$exceptionOffset = Convert-RvaToOffset -Rva $exceptionRva -Size $exceptionSize -Sections $sections.ToArray() -FileSize $bytes.Length
$runtimeFunctionCount = [int]($exceptionSize / 12)
# Stage0's current PE contract emits __entry as the first code range and the
# first RUNTIME_FUNCTION. Reject entrypoints that skip its prologue or target
# a private leaf helper with no managed unwind record.
$firstRuntimeFunctionBeginRva = [UInt64](Read-U32 -Bytes $bytes -Offset $exceptionOffset)
if ($entryRva -ne $firstRuntimeFunctionBeginRva) {
    Fail-PE 'Entry point does not match the first RUNTIME_FUNCTION.BeginAddress.'
}
$previousEndRva = [UInt64]0
$stackProbeInstructionPrefix = [byte[]]@(0x55, 0x48, 0x89, 0xE5, 0xB8)
$stackAllocOpcode = [byte[]]@(0x48, 0x81, 0xEC)
$stackProbeCompare = [byte[]]@(0x49, 0x81, 0xFB, 0x00, 0x10, 0x00, 0x00)
$stackProbeSubPointer = [byte[]]@(0x49, 0x81, 0xEA, 0x00, 0x10, 0x00, 0x00)
$stackProbeTouch = [byte[]]@(0x41, 0xF6, 0x02, 0x00)
$stackProbeSubRemaining = [byte[]]@(0x49, 0x81, 0xEB, 0x00, 0x10, 0x00, 0x00)
$stackProbeSubTail = [byte[]]@(0x4D, 0x29, 0xDA)
$previousEndRva = [UInt64]0
$stackProbeHelperRva = [Int64]-1
for ($runtimeIndex = 0; $runtimeIndex -lt $runtimeFunctionCount; $runtimeIndex++) {
    $runtimeOffset = $exceptionOffset + ($runtimeIndex * 12)
    $beginRva = [UInt64](Read-U32 -Bytes $bytes -Offset $runtimeOffset)
    $endRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($runtimeOffset + 4))
    $unwindRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($runtimeOffset + 8))
    if ($beginRva -lt $text.Rva -or $endRva -le $beginRva -or $endRva -gt ($text.Rva + $text.VirtualSize)) {
        Fail-PE ("RUNTIME_FUNCTION {0} has an invalid .text range." -f $runtimeIndex)
    }
    if ($runtimeIndex -gt 0 -and $beginRva -lt $previousEndRva) { Fail-PE 'RUNTIME_FUNCTION entries are not sorted and non-overlapping.' }
    $previousEndRva = $endRva
    if ($unwindRva -lt $xdata.Rva -or ($unwindRva + 4) -gt ($xdata.Rva + $xdata.VirtualSize)) { Fail-PE 'RUNTIME_FUNCTION unwind RVA is outside .xdata.' }
    $unwindOffset = Convert-RvaToOffset -Rva $unwindRva -Size 4 -Sections $sections.ToArray() -FileSize $bytes.Length
    $versionFlags = [int]$bytes[$unwindOffset]
    $version = $versionFlags -band 0x07
    $flags = $versionFlags -shr 3
    $prologSize = [int]$bytes[$unwindOffset + 1]
    $countOfCodes = [int]$bytes[$unwindOffset + 2]
    $frameRegister = [int]($bytes[$unwindOffset + 3] -band 0x0F)
    $frameOffset = [int]($bytes[$unwindOffset + 3] -shr 4)
    if ($version -ne 1 -or $flags -ne 0) { Fail-PE 'Only version-1, non-chained x64 UNWIND_INFO is supported.' }
    if ($prologSize -notin @(21,73) -or $prologSize -ge ($endRva - $beginRva)) { Fail-PE 'UNWIND_INFO prologue size is invalid.' }
    if ($frameRegister -ne 5 -or $frameOffset -ne 0) { Fail-PE 'UNWIND_INFO must describe the generated RBP frame register.' }
    if ($countOfCodes -notin @(4,5,18,19)) { Fail-PE 'UNWIND_INFO has an unsupported unwind-code slot count.' }
    $hasSavedNonvolatiles = $countOfCodes -in @(18,19)
    if (($hasSavedNonvolatiles -and $prologSize -ne 73) -or (-not $hasSavedNonvolatiles -and $prologSize -ne 21)) { Fail-PE 'UNWIND_INFO prologue length does not match its nonvolatile-save operation count.' }
    $physicalCodeSlots = [int]([Math]::Ceiling([double]$countOfCodes / 2.0) * 2)
    $unwindSize = 4 + ($physicalCodeSlots * 2)
    if (($unwindRva + $unwindSize) -gt ($xdata.Rva + $xdata.VirtualSize)) { Fail-PE 'UNWIND_INFO code array exceeds .xdata.' }
    $saveRecords = [System.Collections.Generic.List[object]]::new()
    $seenSavedRegisters = [System.Collections.Generic.HashSet[int]]::new()
    $allocFound = $false
    $setFrameFound = $false
    $pushRbpFound = $false
    $allocInfo = -1
    $frameSize = 0
    $slotIndex = 0
    $previousCodeOffset = 256
    while ($slotIndex -lt $countOfCodes) {
        $codeSlotOffset = $unwindOffset + 4 + ($slotIndex * 2)
        $codeOffset = [int]$bytes[$codeSlotOffset]
        $opByte = [int]$bytes[$codeSlotOffset + 1]
        $operation = $opByte -band 0x0F
        $opInfo = $opByte -shr 4
        if ($codeOffset -gt $previousCodeOffset) { Fail-PE 'UNWIND_CODE entries are not sorted in descending prologue-offset order.' }
        $previousCodeOffset = $codeOffset

        switch ($operation) {
            4 { # UWOP_SAVE_NONVOL: one following slot contains scaled frame offset
                if (-not $hasSavedNonvolatiles -or ($slotIndex + 1) -ge $countOfCodes) { Fail-PE 'UWOP_SAVE_NONVOL is unexpected or truncated.' }
                if ($opInfo -notin @(3,6,7,12,13,14,15)) { Fail-PE 'UWOP_SAVE_NONVOL names an unsupported/nonvolatile register.' }
                if (-not $seenSavedRegisters.Add($opInfo)) { Fail-PE 'UWOP_SAVE_NONVOL duplicates a nonvolatile register.' }
                if ($codeOffset -lt 31 -or $codeOffset -gt 73 -or (($codeOffset - 31) % 7) -ne 0) { Fail-PE 'UWOP_SAVE_NONVOL code offset does not match the generated store sequence.' }
                $scaledOffset = [UInt64](Read-U16 -Bytes $bytes -Offset ($codeSlotOffset + 2))
                $saveOffset = $scaledOffset * 8
                if (($saveOffset + 8) -gt 0x1010 -or ($saveOffset % 8) -ne 0) { Fail-PE 'UWOP_SAVE_NONVOL slot lies outside the bounded compiler scratch frame.' }
                $saveRecords.Add([pscustomobject]@{ Register=$opInfo; CodeOffset=$codeOffset; SaveOffset=$saveOffset })
                $slotIndex += 2
            }
            1 { # UWOP_ALLOC_LARGE
                if ($allocFound -or $codeOffset -ne 21 -or $opInfo -notin @(0,1)) { Fail-PE 'UWOP_ALLOC_LARGE has invalid code offset or operation information.' }
                $allocFound = $true
                $allocInfo = $opInfo
                if ($opInfo -eq 0) {
                    if (($slotIndex + 1) -ge $countOfCodes) { Fail-PE 'UWOP_ALLOC_LARGE scaled form is truncated.' }
                    $frameSize = [int](Read-U16 -Bytes $bytes -Offset ($codeSlotOffset + 2)) * 8
                    $slotIndex += 2
                } else {
                    if (($slotIndex + 2) -ge $countOfCodes) { Fail-PE 'UWOP_ALLOC_LARGE 32-bit form is truncated.' }
                    $frameSize = [int](Read-U32 -Bytes $bytes -Offset ($codeSlotOffset + 2))
                    $slotIndex += 3
                }
            }
            3 { # UWOP_SET_FPREG
                $expectedFrameSetOffset = if ($hasSavedNonvolatiles) { 24 } else { 4 }
                if ($setFrameFound -or $codeOffset -ne $expectedFrameSetOffset -or $opInfo -ne 0) {
                    Fail-PE 'UWOP_SET_FPREG does not match the generated frame-base establishment instruction.'
                }
                $setFrameFound = $true
                $slotIndex++
            }
            0 { # UWOP_PUSH_NONVOL RBP
                if ($pushRbpFound -or $codeOffset -ne 1 -or $opInfo -ne 5) { Fail-PE 'UWOP_PUSH_NONVOL RBP is malformed.' }
                $pushRbpFound = $true
                $slotIndex++
            }
            default { Fail-PE "UNWIND_INFO uses unsupported unwind operation $operation." }
        }
    }
    if (-not $allocFound -or -not $setFrameFound -or -not $pushRbpFound) { Fail-PE 'UNWIND_INFO is missing a required allocation, frame-register, or RBP-push operation.' }
    if ($hasSavedNonvolatiles -and $seenSavedRegisters.Count -ne 7) { Fail-PE 'D.3 UNWIND_INFO must restore all seven saved nonvolatile GPRs.' }
    if (-not $hasSavedNonvolatiles -and $seenSavedRegisters.Count -ne 0) { Fail-PE 'Unexpected nonvolatile-save records in a standard frame.' }
    if ($frameSize -lt 0x1000 -or $frameSize -gt 0x100000 -or ($frameSize % 16) -ne 0) { Fail-PE 'UNWIND_INFO frame allocation is outside the compiler frame policy.' }
    if ($allocInfo -eq 0 -and $frameSize -gt 0x7FFF8) { Fail-PE 'UWOP_ALLOC_LARGE scaled form overflows its 16-bit size slot.' }
    if ($allocInfo -eq 1 -and $frameSize -le 0x7FFF8) { Fail-PE 'UWOP_ALLOC_LARGE 32-bit form is non-canonical for this frame size.' }
    if (($countOfCodes % 2) -ne 0) {
        if ($bytes[$unwindOffset + 4 + ($countOfCodes * 2)] -ne 0 -or $bytes[$unwindOffset + 5 + ($countOfCodes * 2)] -ne 0) { Fail-PE 'UNWIND_INFO alignment padding is not zero.' }
    }

    # Validate the generated prologue: save RBP, pass the fixed allocation in
    # RAX, call the private leaf probe helper, then perform one fixed SUB RSP.
    $textOffset = Convert-RvaToOffset -Rva $beginRva -Size ([UInt64]$prologSize) -Sections $sections.ToArray() -FileSize $bytes.Length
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
    if ($hasSavedNonvolatiles) {
        # D.3 re-establishes RBP as the lowest address of its fixed allocation
        # immediately after SUB RSP. This keeps UWOP_SAVE_NONVOL offsets
        # unsigned and relative to the advertised RBP frame base.
        $postAllocationFramePointer = [byte[]]@(0x48, 0x89, 0xE5)
        for ($byteIndex = 0; $byteIndex -lt $postAllocationFramePointer.Length; $byteIndex++) {
            if ($bytes[$textOffset + 21 + $byteIndex] -ne $postAllocationFramePointer[$byteIndex]) {
                Fail-PE 'D.3 frame register is not re-established from post-allocation RSP before nonvolatile saves.'
            }
        }
        $saveMachineSpecs = @(
            [pscustomobject]@{ Register=3; Bytes=[byte[]]@(0x48,0x89,0x9D) },
            [pscustomobject]@{ Register=6; Bytes=[byte[]]@(0x48,0x89,0xB5) },
            [pscustomobject]@{ Register=7; Bytes=[byte[]]@(0x48,0x89,0xBD) },
            [pscustomobject]@{ Register=12; Bytes=[byte[]]@(0x4C,0x89,0xA5) },
            [pscustomobject]@{ Register=13; Bytes=[byte[]]@(0x4C,0x89,0xAD) },
            [pscustomobject]@{ Register=14; Bytes=[byte[]]@(0x4C,0x89,0xB5) },
            [pscustomobject]@{ Register=15; Bytes=[byte[]]@(0x4C,0x89,0xBD) }
        )
        $machineSaveOffsets = @{}
        for ($saveIndex=0; $saveIndex -lt $saveMachineSpecs.Count; $saveIndex++) {
            $spec = $saveMachineSpecs[$saveIndex]
            $instructionOffset = $textOffset + 24 + ($saveIndex * 7)
            for ($byteIndex=0; $byteIndex -lt $spec.Bytes.Length; $byteIndex++) {
                if ($bytes[$instructionOffset + $byteIndex] -ne $spec.Bytes[$byteIndex]) { Fail-PE 'D.3 nonvolatile save instruction opcode/order is invalid.' }
            }
            $displacement = [Int64][BitConverter]::ToInt32($bytes,$instructionOffset + 3)
            $saveOffset = $displacement
            if ($saveOffset -lt 0 -or ($saveOffset + 8) -gt $frameSize -or ($saveOffset % 8) -ne 0) { Fail-PE 'D.3 nonvolatile save instruction uses an out-of-frame or misaligned post-allocation RBP slot.' }
            if ($machineSaveOffsets.ContainsKey([int]$spec.Register)) { Fail-PE 'D.3 machine prologue saves one register twice.' }
            $machineSaveOffsets[[int]$spec.Register] = $saveOffset
        }
        if ($prologSize -ne (24 + ($saveMachineSpecs.Count * 7))) { Fail-PE 'D.3 prologue does not end after post-allocation frame-base setup and seven fixed-width save instructions.' }
        foreach ($record in $saveRecords) {
            if (-not $machineSaveOffsets.ContainsKey([int]$record.Register) -or
                [Int64]$machineSaveOffsets[[int]$record.Register] -ne [Int64]$record.SaveOffset) {
                Fail-PE 'D.3 UWOP_SAVE_NONVOL register/stack offset does not match the actual prologue store.'
            }
        }
    }
    $callDisplacement = [BitConverter]::ToInt32($bytes, $textOffset + 10)
    $currentProbeTarget = [Int64]$beginRva + 14 + [Int64]$callDisplacement
    if ($stackProbeHelperRva -lt 0) { $stackProbeHelperRva = $currentProbeTarget }
    elseif ($currentProbeTarget -ne $stackProbeHelperRva) { Fail-PE 'Generated functions do not share the same stack-probe helper.' }
}
if ($runtimeFunctionCount -lt 1) { Fail-PE 'At least the PE entry point must have unwind metadata.' }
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
# Keep these semantic ownership checks explicit and widened before any raw-backed
# mapping is attempted. This preserves stable directory-specific diagnostics.
$idataStartRva = [UInt64]$idata.Rva
$idataVirtualEndRva = [UInt64]($idataStartRva + [UInt64]$idata.VirtualSize)
$importDirectoryEnd = [UInt64]([UInt64]$importRva + [UInt64]$importSize)
$iatDirectoryEnd = [UInt64]([UInt64]$iatRva + [UInt64]$iatSize)
if ([UInt64]$importRva -lt $idataStartRva -or $importDirectoryEnd -gt $idataVirtualEndRva) {
    Fail-PE 'Import directory is outside .idata.'
}
if ([UInt64]$iatRva -lt $idataStartRva -or $iatDirectoryEnd -gt $idataVirtualEndRva) {
    Fail-PE 'IAT directory is outside .idata.'
}
if ($importRva -lt $iatDirectoryEnd -and $iatRva -lt $importDirectoryEnd) {
    Fail-PE 'Import and IAT data directories overlap.'
}
if ($relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) { Fail-PE 'Relocation directory is outside .reloc.' }
$importOffset = Convert-RvaToOffset -Rva $importRva -Size $importSize -Sections $sections.ToArray() -FileSize $bytes.Length
$foundDlls = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$foundImports = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$iatRanges = New-Object 'System.Collections.Generic.List[object]'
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
    if (($lookupRva % 8) -ne 0 -or ($firstThunk % 8) -ne 0) {
        Fail-PE "Import lookup and FirstThunk tables for '$dllName' are not eight-byte aligned."
    }
    $lookupValues = New-Object 'System.Collections.Generic.List[UInt64]'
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
        $lookupValues.Add([UInt64]$thunkValue)
    }
    if (-not $thunkTerminated) { Fail-PE "Import lookup table for '$dllName' has no null thunk." }
    $iatArraySize = [UInt64](($lookupValues.Count + 1) * 8)
    $iatEndRva = [UInt64]($firstThunk + $iatArraySize)
    if ($firstThunk -lt $iatRva -or $iatEndRva -gt $iatDirectoryEnd) {
        Fail-PE ("IAT directory does not cover the complete FirstThunk array and null terminator for import descriptor index {0}." -f $descriptorIndex)
    }
    $iatOffset = Convert-RvaToOffset -Rva $firstThunk -Size $iatArraySize -Sections $sections.ToArray() -FileSize $bytes.Length
    $iatRanges.Add([pscustomobject]@{
        DescriptorIndex = $descriptorIndex
        Dll = $dllName
        StartRva = $firstThunk
        EndRva = $iatEndRva
        RawOffset = $iatOffset
        ApiCount = $lookupValues.Count
        LookupValues = $lookupValues.ToArray()
    })
    $descriptorIndex++
}
for ($left = 0; $left -lt $iatRanges.Count; $left++) {
    for ($right = $left + 1; $right -lt $iatRanges.Count; $right++) {
        if ($iatRanges[$left].StartRva -lt $iatRanges[$right].EndRva -and
            $iatRanges[$right].StartRva -lt $iatRanges[$left].EndRva) {
            Fail-PE ("FirstThunk arrays for import descriptor indices {0} and {1} overlap." -f $iatRanges[$left].DescriptorIndex, $iatRanges[$right].DescriptorIndex)
        }
    }
}
foreach ($iatRange in $iatRanges) {
    for ($thunkIndex = 0; $thunkIndex -lt $iatRange.ApiCount; $thunkIndex++) {
        $iatEntryOffset = $iatRange.RawOffset + ($thunkIndex * 8)
        $iatValue = Read-U64 -Bytes $bytes -Offset $iatEntryOffset
        $lookupValue = [UInt64]$iatRange.LookupValues[$thunkIndex]
        if ($iatValue -ne $lookupValue) {
            Fail-PE ("IAT entry {0} for import descriptor index {1} does not match its lookup entry." -f $thunkIndex, $iatRange.DescriptorIndex)
        }
    }
    $iatTerminatorOffset = $iatRange.RawOffset + ($iatRange.ApiCount * 8)
    $iatTerminator = Read-U64 -Bytes $bytes -Offset $iatTerminatorOffset
    if ($iatTerminator -ne 0) {
        Fail-PE ("IAT array for import descriptor index {0} has a nonzero null terminator." -f $iatRange.DescriptorIndex)
    }
}
if ($foundDlls.Count -ne 5) { Fail-PE ("Expected exactly five reviewed Windows system DLL import descriptors, found {0}." -f $foundDlls.Count) }
foreach ($dll in @('KERNEL32.dll', 'USER32.dll', 'D3D11.dll', 'DXGI.dll', 'Ws2_32.dll')) { if (-not $foundDlls.Contains($dll)) { Fail-PE "Missing required DLL '$dll'." } }
$requiredApis = @('GetStdHandle', 'WriteFile', 'ExitProcess', 'wsprintfA', 'CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex', 'CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow', 'D3D11CreateDeviceAndSwapChain', 'CreateDXGIFactory', 'QueryPerformanceCounter', 'QueryPerformanceFrequency', 'IsWindow', 'GetCurrentProcess', 'GetProcessId', 'GetCurrentProcessId', 'IsProcessorFeaturePresent', 'WSAGetLastError', 'RtlCaptureContext', 'RtlLookupFunctionEntry', 'RtlVirtualUnwind')
foreach ($api in $requiredApis) { if (-not $foundImports.Contains($api)) { Fail-PE "Missing required imported API '$api'." } }
if ($foundImports.Count -ne $requiredApis.Count) { Fail-PE ("Unexpected or duplicate import names: expected {0}, found {1}." -f $requiredApis.Count, $foundImports.Count) }
$relocOffset = Convert-RvaToOffset -Rva $relocRva -Size $relocSize -Sections $sections.ToArray() -FileSize $bytes.Length
$pageRva = [UInt64](Read-U32 -Bytes $bytes -Offset $relocOffset)
$blockSize = [UInt64](Read-U32 -Bytes $bytes -Offset ($relocOffset + 4))
if ($blockSize -ne 12 -or $relocSize -ne 12) { Fail-PE 'Expected one 12-byte base-relocation block.' }
if (($pageRva % 0x1000) -ne 0) { Fail-PE 'Base relocation block PageRVA is not 4-KiB aligned.' }
$entry = Read-U16 -Bytes $bytes -Offset ($relocOffset + 8)
$padding = Read-U16 -Bytes $bytes -Offset ($relocOffset + 10)
$relocType = $entry -shr 12
$relocTarget = $pageRva + [UInt64]($entry -band 0x0FFF)
if ($relocType -ne 10 -or $relocTarget -ne $rdata.Rva -or $padding -ne 0) { Fail-PE 'Base relocation does not contain one DIR64 relocation for the .rdata anchor.' }
$anchorOffset = Convert-RvaToOffset -Rva $rdata.Rva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
$anchor = Read-U64 -Bytes $bytes -Offset $anchorOffset
if ($anchor -ne ($imageBase + $entryRva)) { Fail-PE 'Relocation anchor does not equal ImageBase + entry-point RVA.' }

Write-Host ("PE verifier: PASS - AMD64 PE32+, 6 sections, {0} DLLs, {1} APIs, x64 unwind and stack probing verified." -f $foundDlls.Count, $foundImports.Count) -ForegroundColor Green
