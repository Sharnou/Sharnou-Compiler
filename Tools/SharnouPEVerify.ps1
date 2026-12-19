[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Path,
    [ValidateSet('Executable', 'DynamicLibrary')]
    [string] $ImageKind = 'Executable',
    [switch] $AllowA4BProbeImports,
    [switch] $AllowC5BorrowImports,
    [switch] $RequireC5ProbeDll,
    [string] $C4ProbeManifestPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$handlerDataModule=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Stage0\NC3B4B2HandlerData.ps1'))
if(-not (Test-Path -LiteralPath $handlerDataModule -PathType Leaf)){throw 'NC.3B.4B.2 HandlerData parser module is missing'}
. $handlerDataModule

function Fail-PE {
    param([string] $Message)
    throw "PE verification failed: $Message"
}
if (($AllowA4BProbeImports -or $AllowC5BorrowImports) -and $ImageKind -ne 'Executable') {
    Fail-PE 'Compiler probe imports are valid only for an executable test profile.'
}
if ($RequireC5ProbeDll -and $ImageKind -ne 'DynamicLibrary') {
    Fail-PE '-RequireC5ProbeDll is valid only for DynamicLibrary verification.'
}
if (-not [string]::IsNullOrWhiteSpace($C4ProbeManifestPath) -and ($ImageKind -ne 'Executable' -or $AllowA4BProbeImports -or $AllowC5BorrowImports -or $RequireC5ProbeDll)) {
    Fail-PE 'C4 runtime-probe verification is an isolated Executable profile.'
}
if ($RequireC5ProbeDll -and ($AllowA4BProbeImports -or $AllowC5BorrowImports)) {
    Fail-PE 'The C5.4 no-import DLL profile cannot be combined with executable probe-import profiles.'
}
if ($AllowA4BProbeImports -and $AllowC5BorrowImports) {
    Fail-PE 'A4-B call-boundary probe imports and C5 native-memory probe imports are mutually exclusive profiles.'
}
function Get-Sha256Hex {
    param([Parameter(Mandatory)][byte[]]$Data)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Data))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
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
$hasC4Profile = -not [string]::IsNullOrWhiteSpace($C4ProbeManifestPath)
$c4Manifest = $null
$c4ManifestBytes = $null
$c4BodiesByBeginRva = [Collections.Generic.Dictionary[UInt32,object]]::new()
if ($hasC4Profile) {
    if (-not (Test-Path -LiteralPath $C4ProbeManifestPath -PathType Leaf)) { Fail-PE "C4 linked manifest does not exist: $C4ProbeManifestPath" }
    $c4ManifestBytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($C4ProbeManifestPath))
    $c4Manifest = [Text.Encoding]::UTF8.GetString($c4ManifestBytes) | ConvertFrom-Json -Depth 100
    if ([string]$c4Manifest.schema -cne 'sharnou.native.tri02c-c4-linked-probe-manifest.v1' -or [string]$c4Manifest.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED') {
        Fail-PE 'C4 linked manifest schema or qualification disposition is invalid.'
    }
    $c4Payload = [ordered]@{}
    foreach ($property in $c4Manifest.PSObject.Properties) { if ($property.Name -cne 'integrity') { $c4Payload[$property.Name] = $property.Value } }
    $c4Canonical = ConvertTo-Json -InputObject $c4Payload -Depth 100 -Compress
    if ([string]$c4Manifest.integrity.algorithm -cne 'SHA-256' -or [string]$c4Manifest.integrity.payloadSha256 -cne (Get-Sha256Hex -Data ([Text.Encoding]::UTF8.GetBytes($c4Canonical)))) {
        Fail-PE 'C4 linked manifest payload integrity digest does not reproduce.'
    }
    if ([int]$c4Manifest.bodyInventory.runtimeFunctions -ne 136 -or @($c4Manifest.bodies).Count -ne 136 -or [int]$c4Manifest.codeLengthBytes -ne 7848 -or [int]$c4Manifest.unwind.total_xdata_bytes -ne 552) {
        Fail-PE 'C4 linked manifest does not satisfy the frozen 136-body/7,848-byte/552-byte contract.'
    }
}
if ($bytes.Length -lt 0x400) { Fail-PE 'File is shorter than the PE header region.' }
if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { Fail-PE 'DOS MZ signature is missing.' }
$pe = [int](Read-U32 -Bytes $bytes -Offset 0x3C)
if ($pe -lt 0 -or ($pe + 24) -gt $bytes.Length) { Fail-PE 'PE header offset is invalid.' }
if ($bytes[$pe] -ne 0x50 -or $bytes[$pe + 1] -ne 0x45 -or $bytes[$pe + 2] -ne 0 -or $bytes[$pe + 3] -ne 0) { Fail-PE 'PE signature is invalid.' }
if ((Read-U16 -Bytes $bytes -Offset ($pe + 4)) -ne 0x8664) { Fail-PE 'COFF machine is not AMD64.' }
$sectionCount = [int](Read-U16 -Bytes $bytes -Offset ($pe + 6))
$optionalSize = [int](Read-U16 -Bytes $bytes -Offset ($pe + 20))
$legacySectionCount = if ($ImageKind -eq 'DynamicLibrary' -or $hasC4Profile) { 5 } else { 4 }
$hasUnwindSections = $sectionCount -eq ($legacySectionCount + 2)
if (($sectionCount -ne $legacySectionCount -and -not $hasUnwindSections) -or $optionalSize -lt 240) {
    Fail-PE "Expected $legacySectionCount legacy sections, optionally followed by .pdata/.xdata, and a complete PE32+ optional header."
}
$fileCharacteristics = [UInt16](Read-U16 -Bytes $bytes -Offset ($pe + 22))
if ($ImageKind -eq 'DynamicLibrary') {
    if (($fileCharacteristics -band 0x2000) -eq 0) { Fail-PE 'IMAGE_FILE_DLL is not set for DynamicLibrary verification.' }
    if ($RequireC5ProbeDll -and $fileCharacteristics -ne 0x2022) { Fail-PE 'C5.4 DLL COFF characteristics must equal 0x2022.' }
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
$requiredSectionNames = if ($hasC4Profile) { @('.text', '.rdata', '.data', '.idata', '.reloc') } elseif ($ImageKind -eq 'DynamicLibrary') { @('.text', '.rdata', '.idata', '.reloc', '.edata') } else { @('.text', '.rdata', '.idata', '.reloc') }
if ($hasUnwindSections) { $requiredSectionNames += @('.pdata', '.xdata') }
foreach ($name in $requiredSectionNames) { if (-not $seenNames.Contains($name)) { Fail-PE "Missing required section '$name'." } }
for ($sectionIndex = 0; $sectionIndex -lt $requiredSectionNames.Count; $sectionIndex++) {
    if ($sections[$sectionIndex].Name -cne $requiredSectionNames[$sectionIndex]) {
        Fail-PE "Section order mismatch at index ${sectionIndex}: expected '$($requiredSectionNames[$sectionIndex])', found '$($sections[$sectionIndex].Name)'."
    }
}

$text = $sections | Where-Object Name -eq '.text' | Select-Object -First 1
$rdata = $sections | Where-Object Name -eq '.rdata' | Select-Object -First 1
$c4Data = if ($hasC4Profile) { $sections | Where-Object Name -eq '.data' | Select-Object -First 1 } else { $null }
$idata = $sections | Where-Object Name -eq '.idata' | Select-Object -First 1
$reloc = $sections | Where-Object Name -eq '.reloc' | Select-Object -First 1
$edata = if ($ImageKind -eq 'DynamicLibrary') { $sections | Where-Object Name -eq '.edata' | Select-Object -First 1 } else { $null }
$pdata = if ($hasUnwindSections) { $sections | Where-Object Name -eq '.pdata' | Select-Object -First 1 } else { $null }
$xdata = if ($hasUnwindSections) { $sections | Where-Object Name -eq '.xdata' | Select-Object -First 1 } else { $null }
if ($text.Rva -ne 0x1000) { Fail-PE '.text must start at RVA 0x1000.' }
$expectedRdata = $text.Rva + (Align-Up-PE -Value $text.VirtualSize -Alignment $sectionAlignment)
$expectedIdata = if ($hasC4Profile) {
    $c4Data.Rva + (Align-Up-PE -Value $c4Data.VirtualSize -Alignment $sectionAlignment)
} else {
    $rdata.Rva + (Align-Up-PE -Value $rdata.VirtualSize -Alignment $sectionAlignment)
}
$expectedReloc = $idata.Rva + (Align-Up-PE -Value $idata.VirtualSize -Alignment $sectionAlignment)
if ($rdata.Rva -ne $expectedRdata -or ($hasC4Profile -and $c4Data.Rva -ne ($rdata.Rva + (Align-Up-PE -Value $rdata.VirtualSize -Alignment $sectionAlignment))) -or $idata.Rva -ne $expectedIdata -or $reloc.Rva -ne $expectedReloc) {
    Fail-PE 'Section RVAs do not follow the aligned preceding sections.'
}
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

if ($hasC4Profile) {
    $textRawOffset = Convert-RvaToOffset -Rva $text.Rva -Size $text.VirtualSize -Sections $sections.ToArray() -FileSize $bytes.Length
    $textBytes = [byte[]]::new([int]$text.VirtualSize)
    [Buffer]::BlockCopy($bytes,$textRawOffset,$textBytes,0,$textBytes.Length)
    if ([int]$c4Manifest.finalTextLengthBytes -ne $textBytes.Length -or
        (Get-Sha256Hex -Data $textBytes) -cne [string]$c4Manifest.finalTextSha256) {
        Fail-PE 'C4 manifest final .text length/SHA-256 does not bind the PE raw .text bytes.'
    }
    $codeBase = [int]$c4Manifest.codeBaseOffset
    $codeLength = [int]$c4Manifest.codeLengthBytes
    if ($codeBase -le 0 -or ($codeBase % 16) -ne 0 -or $codeLength -ne 7848 -or
        ($codeBase + $codeLength) -gt $textBytes.Length) {
        Fail-PE 'C4 linked code-unit range is not the frozen positive 16-byte-aligned 7,848-byte .text range.'
    }
    $codeBytes = [byte[]]::new($codeLength)
    [Buffer]::BlockCopy($textBytes,$codeBase,$codeBytes,0,$codeLength)
    if ((Get-Sha256Hex -Data $codeBytes) -cne [string]$c4Manifest.codeUnitSha256) {
        Fail-PE 'C4 linked code-unit SHA-256 differs from raw PE .text.'
    }

    $gap = $c4Manifest.alignmentGap
    $gapStart = [int]$gap.startOffset
    $gapLength = [int]$gap.sizeBytes
    if ($gapLength -lt 0 -or $gapLength -gt 15 -or
        [int]$gap.pdataEntryCount -ne 0 -or $gap.runtimeFunctionEntry -ne $false) {
        Fail-PE 'C4 alignment gap must be 0..15 NOP bytes with no fabricated .pdata entry.'
    }
    if ($gapLength -eq 0) {
        if ($gapStart -ne -1 -or [int]$gap.endOffset -ne $codeBase) {
            Fail-PE 'Zero-length C4 alignment gap must use startOffset=-1 and end at codeBaseOffset.'
        }
    } else {
        if ($gapStart -lt 0 -or ($gapStart + $gapLength) -ne $codeBase -or
            [int]$gap.endOffset -ne $codeBase -or [string]$gap.fillByteHex -cne '90') {
            Fail-PE 'C4 alignment gap does not end exactly at the linked code base.'
        }
        for ($gapIndex = $gapStart; $gapIndex -lt ($gapStart + $gapLength); $gapIndex++) {
            if ($textBytes[$gapIndex] -ne 0x90) { Fail-PE "C4 alignment gap contains a non-NOP byte at .text+$gapIndex." }
        }
    }

    $bodyRows = @($c4Manifest.bodies | Sort-Object { [int]$_.startOffset })
    if ($bodyRows.Count -ne 136 -or [int]$c4Manifest.bodyInventory.dispatcher -ne 1 -or
        [int]$c4Manifest.bodyInventory.framelessInitializer -ne 1 -or
        [int]$c4Manifest.bodyInventory.contractTailJumpThunks -ne 26 -or
        [int]$c4Manifest.bodyInventory.fallbackThunks -ne 108 -or
        [int]$c4Manifest.bodyInventory.framelessLeaves -ne 135) {
        Fail-PE 'C4 raw PE body-kind inventory is not 1 dispatcher + 1 initializer + 26 tail-jump thunks + 108 fallback thunks.'
    }
    $kindCounts = @{ dispatcher=0; frameless_initializer=0; contract_thunk=0; fallback_thunk=0 }
    $bodyBySymbol = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $c4BodiesByBeginRva.Clear()
    $previousBodyEnd = $codeBase
    foreach ($body in $bodyRows) {
        $symbol = [string]$body.symbol
        $kind = [string]$body.kind
        $start = [int]$body.startOffset
        $end = [int]$body.endOffset
        $size = [int]$body.sizeBytes
        if (-not $kindCounts.ContainsKey($kind) -or [string]::IsNullOrWhiteSpace($symbol) -or
            $bodyBySymbol.ContainsKey($symbol) -or $start -lt $codeBase -or $size -le 0 -or
            $end -le $start -or ($end - $start) -ne $size -or
            $end -gt ($codeBase + $codeLength) -or $start -lt $previousBodyEnd) {
            Fail-PE "C4 manifest contains an invalid, duplicate, overlapping, or out-of-range body '$symbol'."
        }
        $previousBodyEnd = $end
        $kindCounts[$kind]++
        $bodyRaw = [byte[]]::new($size)
        [Buffer]::BlockCopy($textBytes,$start,$bodyRaw,0,$size)
        if ((Get-Sha256Hex -Data $bodyRaw) -cne [string]$body.sha256) {
            Fail-PE "C4 raw PE body SHA-256 differs from its manifest record: $symbol."
        }
        $beginRva = [UInt32]([UInt64]$text.Rva + [UInt64]$start)
        $endRva = [UInt32]([UInt64]$text.Rva + [UInt64]$end)
        if ($c4BodiesByBeginRva.ContainsKey($beginRva)) { Fail-PE "Duplicate C4 BeginAddress for '$symbol'." }
        $bodyBySymbol.Add($symbol,$body)
        $c4BodiesByBeginRva.Add($beginRva,[pscustomobject]@{ Body=$body; EndRva=$endRva; RawBytes=$bodyRaw })
        $expectedUnwindHex = if ($kind -ceq 'dispatcher') { '010b03050bf2040301500000' } else { '01000000' }
        if (([string]$body.unwindInfoHex -replace '\s','').ToLowerInvariant() -cne $expectedUnwindHex -or
            [int]$body.unwindOperationCount -ne $(if ($kind -ceq 'dispatcher') { 3 } else { 0 })) {
            Fail-PE "C4 body has unexpected frozen UNWIND_INFO metadata: $symbol."
        }
        switch ($kind) {
            'dispatcher' {
                if ($symbol -cne '__c4_dispatcher' -or $start -ne $codeBase -or $size -lt 20) {
                    Fail-PE 'C4 dispatcher identity/range is invalid.'
                }
                $prologue = [byte[]]@(0x55,0x48,0x89,0xE5,0x48,0x81,0xEC,0x80,0x00,0x00,0x00)
                for ($j=0; $j -lt $prologue.Length; $j++) {
                    if ($bodyRaw[$j] -ne $prologue[$j]) { Fail-PE 'C4 dispatcher raw prologue differs from PUSH RBP / MOV RBP,RSP / SUB RSP,0x80.' }
                }
                $epilogueAt = [int]$c4Manifest.dispatcher.mainEpilogueOffset
                $epilogue = [byte[]]@(0x48,0x81,0xC4,0x80,0x00,0x00,0x00,0x5D,0xC3)
                if ($epilogueAt -lt 11 -or ($epilogueAt + $epilogue.Length) -gt $size) {
                    Fail-PE 'C4 dispatcher epilogue offset escapes its body.'
                }
                for ($j=0; $j -lt $epilogue.Length; $j++) {
                    if ($bodyRaw[$epilogueAt + $j] -ne $epilogue[$j]) { Fail-PE 'C4 dispatcher raw epilogue differs from the frozen 0x80-frame sequence.' }
                }
            }
            'frameless_initializer' {
                if ($symbol -cne 'SharnouC4_InitProbeInterface' -or $bodyRaw[$size - 1] -ne 0xC3) {
                    Fail-PE 'C4 initializer is not the exact named RET-terminated frameless body.'
                }
            }
            'contract_thunk' {
                if ($size -ne 11 -or $bodyRaw[0] -ne 0x41 -or $bodyRaw[1] -ne 0xBA -or $bodyRaw[6] -ne 0xE9) {
                    Fail-PE "C4 contract thunk is not the 11-byte MOV R10D,ordinal / JMP rel32 template: $symbol."
                }
                $ordinalText = $symbol.Substring('__c4_contract_thunk_'.Length)
                $ordinal = 0
                if ($ordinalText -notmatch '^\d{2}if ($ImageKind -eq 'Executable') {
    if (($idata.Flags -band [UInt32]3221225472) -ne [UInt32]3221225472) { Fail-PE '.idata must be readable and writable.' }
    if ($hasC4Profile) {
        if ($c4Data.VirtualSize -lt 27044 -or ($c4Data.Flags -band [UInt32]0xC0000040) -ne [UInt32]0xC0000040 -or ($c4Data.Flags -band [UInt32]0x20000000) -ne 0) {
            Fail-PE 'C4 .data must be at least 27,044 bytes, initialized/read/write, and non-executable.'
        }
        if ($rdata.VirtualSize -lt 64 -or $rdata.RawSize -lt 64) { Fail-PE 'C4 .rdata is too small for the reserved 48-byte fixture bundle at +16.' }
        $fixtureBytes = [byte[]]::new(48)
        [Buffer]::BlockCopy($bytes,[int]$rdata.RawPointer+16,$fixtureBytes,0,48)
        if ((Get-Sha256Hex -Data $fixtureBytes) -cne '9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf') {
            Fail-PE 'C4 .rdata+16 fixture bundle SHA-256 mismatch.'
        }
    }
} else {
    if (($idata.Flags -band 0x40000000) -eq 0 -or ($idata.Flags -band 0xA0000000) -ne 0) { Fail-PE 'DLL .idata must be read-only and non-executable.' }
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
        if ($hasC4Profile -and $c4BodiesByBeginRva.ContainsKey([UInt32]$begin)) {
            $c4Runtime = $c4BodiesByBeginRva[[UInt32]$begin]
            if ($end -ne [UInt64]$c4Runtime.EndRva) { Fail-PE "C4 RUNTIME_FUNCTION end does not match manifest body $($c4Runtime.Body.symbol)." }
            $isDispatcher = [string]$c4Runtime.Body.kind -ceq 'dispatcher'
            $expectedRecord = if ($isDispatcher) {
                [byte[]]@(0x01,0x0B,0x03,0x05,0x0B,0xF2,0x04,0x03,0x01,0x50,0x00,0x00)
            } else {
                [byte[]]@(0x01,0x00,0x00,0x00)
            }
            $recordLength = $expectedRecord.Length
            if (($unwind - $xdata.Rva + $recordLength) -gt $xdata.VirtualSize) {
                Fail-PE "C4 UNWIND_INFO record escapes .xdata for $($c4Runtime.Body.symbol)."
            }
            $fullOffset = Convert-RvaToOffset -Rva $unwind -Size $recordLength -Sections $sections.ToArray() -FileSize $bytes.Length
            $actualRecord = [byte[]]::new($recordLength)
            [Buffer]::BlockCopy($bytes,$fullOffset,$actualRecord,0,$recordLength)
            if ([BitConverter]::ToString($actualRecord) -cne [BitConverter]::ToString($expectedRecord)) {
                Fail-PE "C4 raw UNWIND_INFO bytes differ from the frozen dispatcher/frameless record for $($c4Runtime.Body.symbol)."
            }
            if ($isDispatcher) {
                if ($header[1] -ne 0x0B -or $header[2] -ne 3 -or $header[3] -ne 0x05) {
                    Fail-PE 'C4 dispatcher UNWIND_INFO must declare SizeOfProlog=0x0B, CountOfCodes=3, RBP frame register with zero offset.'
                }
                $codeA = [UInt16](Read-U16 -Bytes $bytes -Offset ($fullOffset + 4))
                $codeB = [UInt16](Read-U16 -Bytes $bytes -Offset ($fullOffset + 6))
                $codeC = [UInt16](Read-U16 -Bytes $bytes -Offset ($fullOffset + 8))
                if ($codeA -ne [UInt16]0xF20B -or $codeB -ne [UInt16]0x0304 -or $codeC -ne [UInt16]0x5001) {
                    Fail-PE 'C4 dispatcher unwind operations do not decode to ALLOC_SMALL 0x80, SET_FPREG, PUSH_NONVOL RBP.'
                }
            } elseif ($header[1] -ne 0 -or $header[2] -ne 0 -or $header[3] -ne 0) {
                Fail-PE "C4 frameless leaf UNWIND_INFO header is not 01 00 00 00 for $($c4Runtime.Body.symbol)."
            }
            $xdataRanges.Add([pscustomobject]@{ Start=$unwind; End=($unwind+$recordLength) })
            $previousBegin = $begin
            $previousEnd = $end
            continue
        }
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
    if ($hasC4Profile -and @($c4BodiesByBeginRva.Keys).Count -ne 136) { Fail-PE 'C4 .pdata mapping did not retain all 136 manifest-bound body ranges.' }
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
$foundImportIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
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
        if ($thunkValue -gt [UInt32]::MaxValue) {
            Fail-PE ("Ordinal or invalid import entry is unsupported: dll='{0}', descriptor={1}, thunk={2}, lookupRva=0x{3:X8}, value=0x{4:X16}." -f $dllName, $descriptorIndex, $thunkIndex, $lookupRva, $thunkValue)
        }
        $hintOffset = Convert-RvaToOffset -Rva ([UInt64]$thunkValue) -Size 3 -Sections $sections.ToArray() -FileSize $bytes.Length
        $importName = Read-AsciiZAtRva -Rva ($thunkValue + 2) -Sections $sections.ToArray() -Bytes $bytes
        if ([string]::IsNullOrWhiteSpace($importName)) {
            $hintNameOffset = Convert-RvaToOffset -Rva ($thunkValue + 2) -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
            $sample = [BitConverter]::ToString($bytes, $hintNameOffset, [Math]::Min(8, $bytes.Length - $hintNameOffset))
            Fail-PE ("Import-by-name record has an empty API name: dll='{0}', descriptor={1}, thunk={2}, lookupRva=0x{3:X8}, hintNameRva=0x{4:X8}, fileOffset=0x{5:X8}, bytes={6}." -f $dllName, $descriptorIndex, $thunkIndex, $lookupRva, ($thunkValue + 2), $hintNameOffset, $sample)
        }
        $null = $foundImports.Add($importName)
        $null = $foundImportIdentities.Add($dllName + '!' + $importName)
        $iatEntryRva = $firstThunk + ([UInt64]$thunkIndex * 8)
        $null = Convert-RvaToOffset -Rva $iatEntryRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
    }
    if (-not $thunkTerminated) { Fail-PE "Import lookup table for '$dllName' has no null thunk." }
    $descriptorIndex++
}
if ($AllowA4BProbeImports) {
    if ($foundDlls.Count -ne 5) { Fail-PE 'A4-B test profile must contain exactly five import DLL descriptors.' }
    if ($foundImports.Count -ne 47) { Fail-PE 'A4-B test profile must contain exactly the 29 baseline APIs plus 18 probe exports.' }
    if (-not $foundDlls.Contains('Sharnou.dll')) { Fail-PE 'A4-B test profile is missing its compiler-owned Sharnou.dll probe dependency.' }
    if ($foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5 native-memory probe dependency is forbidden in the A4-B profile.' }
} elseif ($AllowC5BorrowImports) {
    if ($foundDlls.Count -ne 5) { Fail-PE 'C5.3 profile must contain exactly four Windows system DLLs plus SharnouNativeMemoryProbe.dll.' }
    if ($foundImports.Count -ne 36) { Fail-PE 'C5.3 profile must contain exactly the 29 baseline APIs plus seven closed native-memory probe imports.' }
    if (-not $foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5.3 profile is missing SharnouNativeMemoryProbe.dll.' }
    if ($foundDlls.Contains('Sharnou.dll')) { Fail-PE 'A4-B probe dependency is forbidden in the C5.3 profile.' }
    $expectedC5Symbols=@(
        'SharnouProbeReadU8Span',
        'SharnouProbeWriteU8Span',
        'SharnouProbeTransformI32Span',
        'SharnouProbeCopyU8Pair',
        'SharnouProbeMergeThreeBuffers',
        'SharnouProbeReadU8Single',
        'SharnouProbeReadWriteI32Single'
    )
    $c5Identities=@($foundImportIdentities | Where-Object { $_.StartsWith('SharnouNativeMemoryProbe.dll!',[StringComparison]::OrdinalIgnoreCase) })
    if ($c5Identities.Count -ne 7) { Fail-PE 'C5.3 profile contains an unexpected or duplicated native-memory probe identity.' }
    foreach($symbol in $expectedC5Symbols){
        if(-not $foundImportIdentities.Contains('SharnouNativeMemoryProbe.dll!'+$symbol)){
            Fail-PE "C5.3 profile is missing exact closed import 'SharnouNativeMemoryProbe.dll!$symbol'."
        }
    }
} else {
    if ($foundDlls.Count -ne 4) { Fail-PE 'Production executable profile must contain exactly four Windows system DLL descriptors.' }
    if ($foundImports.Count -ne 29) { Fail-PE 'Production executable profile must contain exactly the 29 compiler-owned baseline APIs.' }
    if ($foundDlls.Contains('Sharnou.dll')) { Fail-PE 'Sharnou.dll probe dependency is forbidden outside the explicit A4-B test profile.' }
    if ($foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5 native-memory probe dependency is forbidden outside the explicit C5.3 profile.' }
}
foreach ($dll in @('KERNEL32.dll', 'USER32.dll', 'D3D11.dll', 'DXGI.dll')) { if (-not $foundDlls.Contains($dll)) { Fail-PE "Missing required DLL '$dll'." } }
foreach ($identity in @('KERNEL32.dll!GetCurrentProcess','KERNEL32.dll!GetProcessId','KERNEL32.dll!GetCurrentProcessId','KERNEL32.dll!IsProcessorFeaturePresent')) {
    if (-not $foundImportIdentities.Contains($identity)) { Fail-PE "Missing required compiler-owned native import '$identity'." }
}
foreach ($api in @('GetStdHandle', 'WriteFile', 'ExitProcess', 'wsprintfA', 'CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex', 'CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow', 'D3D11CreateDeviceAndSwapChain', 'CreateDXGIFactory', 'QueryPerformanceCounter', 'QueryPerformanceFrequency', 'IsWindow', 'GetCurrentProcess', 'GetProcessId', 'GetCurrentProcessId', 'IsProcessorFeaturePresent')) {
    if (-not $foundImports.Contains($api)) { Fail-PE "Missing required imported API '$api'." }
}
if ($AllowA4BProbeImports) {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeApi = "SharnouProbeArity$probeArity"
        if (-not $foundImportIdentities.Contains('Sharnou.dll!' + $probeApi)) {
            Fail-PE "A4-B test profile is missing exact probe import 'Sharnou.dll!$probeApi'."
        }
    }
    if (-not $foundImportIdentities.Contains('Sharnou.dll!SharnouProbeMixed')) {
        Fail-PE "A4-B test profile is missing exact mixed-width import 'Sharnou.dll!SharnouProbeMixed'."
    }
    $probeIdentities = @($foundImportIdentities | Where-Object { $_.StartsWith('Sharnou.dll!', [StringComparison]::OrdinalIgnoreCase) })
    if ($probeIdentities.Count -ne 18) { Fail-PE 'A4-B test profile contains an unexpected or duplicate Sharnou.dll probe import identity.' }
}
} else {
    if ($importRva -ne 0 -or $importSize -ne 0 -or $iatRva -ne 0 -or $iatSize -ne 0) {
        Fail-PE 'EXPORTED-1 DLL profile must not carry import or IAT directories.'
    }
    if ($relocSize -lt 12 -or $relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) {
        Fail-PE 'DLL base-relocation directory is missing or outside .reloc.'
    }
    $idataOffset = [int]$idata.RawPointer
    for ($i = 0; $i -lt [int]$idata.RawSize; $i++) {
        if ($bytes[$idataOffset + $i] -ne 0) { Fail-PE 'No-import DLL .idata section must be all zero bytes.' }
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
    if ($RequireC5ProbeDll -and ($numberOfFunctions -ne 7 -or $numberOfNames -ne 7)) {
        Fail-PE 'C5.4 probe DLL must expose exactly seven named exports and seven function RVAs.'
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
    $expectedModuleName = if ($RequireC5ProbeDll) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }
    if ($moduleName -cne $expectedModuleName) { Fail-PE "DLL export name must be the canonical $expectedModuleName identity." }
    $expectedC5Exports = @(
        'SharnouProbeCopyU8Pair',
        'SharnouProbeMergeThreeBuffers',
        'SharnouProbeReadU8Single',
        'SharnouProbeReadU8Span',
        'SharnouProbeReadWriteI32Single',
        'SharnouProbeTransformI32Span',
        'SharnouProbeWriteU8Span'
    )
    $parsedExportNames = [System.Collections.Generic.List[string]]::new()
    $stringCursor = $moduleNameRva + [UInt64]$moduleName.Length + 1
    $lastName = $null
    $functionTargets = [System.Collections.Generic.HashSet[UInt32]]::new()
    $namesOffset = Convert-RvaToOffset -Rva $namesRva -Size (4 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length
    $ordinalsOffset = Convert-RvaToOffset -Rva $ordinalsRva -Size (2 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length
    $functionsOffset = Convert-RvaToOffset -Rva $functionsRva -Size (4 * $numberOfFunctions) -Sections $sections.ToArray() -FileSize $bytes.Length
    for ($index = 0; $index -lt [int]$numberOfNames; $index++) {
        $nameRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($namesOffset + (4 * $index)))
        if ($nameRva -ne $stringCursor) { Fail-PE 'Export strings are overlapping, reordered, or contain unaccounted gaps.' }
        $exportName = Read-AsciiZWithinRange -Rva $nameRva -RegionRva $exportRva -RegionSize $exportSize -Sections $sections.ToArray() -Bytes $bytes -Description 'Export name'
        if ($exportName -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Fail-PE 'Export name is not a permitted ASCII identifier.' }
        $parsedExportNames.Add($exportName)
        if ($null -ne $lastName -and [StringComparer]::Ordinal.Compare($lastName, $exportName) -ge 0) {
            Fail-PE 'Export name pointer table is not strictly ordinal-sorted or contains a duplicate.'
        }
        $ordinalIndex = [UInt64](Read-U16 -Bytes $bytes -Offset ($ordinalsOffset + (2 * $index)))
        if ($ordinalIndex -ne [UInt64]$index) { Fail-PE 'Export name-to-ordinal mapping is invalid, duplicated, or nondeterministic.' }
        $functionRva = [UInt32](Read-U32 -Bytes $bytes -Offset ($functionsOffset + (4 * $ordinalIndex)))
        if ($functionRva -eq 0 -or $functionRva -lt $text.Rva -or $functionRva -ge ($text.Rva + $text.VirtualSize)) {
            Fail-PE 'Export function RVA is null or does not resolve inside executable .text.'
        }
        if (-not $functionTargets.Add($functionRva)) { Fail-PE 'Multiple named exports alias the same function RVA in the canonical profile.' }
        $null = Convert-RvaToOffset -Rva $functionRva -Size 1 -Sections $sections.ToArray() -FileSize $bytes.Length
        $stringCursor += [UInt64]$exportName.Length + 1
        $lastName = $exportName
    }
    if ($stringCursor -ne ($exportRva + $exportSize)) { Fail-PE 'Export directory contains trailing or unreferenced bytes.' }
    if ($RequireC5ProbeDll) {
        if (($parsedExportNames.ToArray() -join '|') -cne ($expectedC5Exports -join '|')) {
            Fail-PE 'C5.4 DLL exports do not equal the exact seven registered symbols in ordinal-sorted order.'
        }
    }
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
    Write-Host ("PE verifier: PASS - AMD64 PE32+ DLL, {0} sections, {1} named exports, {2} runtime functions, no OS imports." -f $sectionCount, $numberOfNames, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0})) -ForegroundColor Green
} else {
    Write-Host ("PE verifier: PASS - AMD64 PE32+, {0} sections, {1} DLLs, {2} APIs, {3} runtime functions." -f $sectionCount, $foundDlls.Count, $foundImports.Count, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0})) -ForegroundColor Green
}
 -or -not [int]::TryParse($ordinalText,[ref]$ordinal) -or
                    [BitConverter]::ToUInt32($bodyRaw,2) -ne [UInt32]$ordinal -or $ordinal -lt 1 -or $ordinal -gt 26) {
                    Fail-PE "C4 contract thunk ordinal does not match its symbol: $symbol."
                }
                $tailTarget = [long]$start + 11L + [long][BitConverter]::ToInt32($bodyRaw,7)
                if ($tailTarget -ne [int]$c4Manifest.dispatcher.startOffset) {
                    Fail-PE "C4 contract thunk does not raw-decode to __c4_dispatcher: $symbol."
                }
            }
            'fallback_thunk' {
                if ($size -ne 6 -or [BitConverter]::ToString($bodyRaw) -cne 'B8-01-40-00-80-C3') {
                    Fail-PE "C4 fallback thunk is not the exact MOV EAX,E_NOTIMPL / RET leaf: $symbol."
                }
            }
        }
    }
    if ($kindCounts.dispatcher -ne 1 -or $kindCounts.frameless_initializer -ne 1 -or
        $kindCounts.contract_thunk -ne 26 -or $kindCounts.fallback_thunk -ne 108) {
        Fail-PE 'C4 raw PE body inventory has duplicate or missing body kinds.'
    }
    $dispatcherRows = @($bodyRows | Where-Object { [string]$_.kind -ceq 'dispatcher' -and [string]$_.symbol -ceq '__c4_dispatcher' })
    if ($dispatcherRows.Count -ne 1 -or
        [int]$c4Manifest.dispatcher.startOffset -ne [int]$dispatcherRows[0].startOffset -or
        [int]$c4Manifest.dispatcher.endOffset -ne [int]$dispatcherRows[0].endOffset) {
        Fail-PE 'C4 dispatcher manifest summary does not match its raw body inventory.'
    }
    foreach ($label in @($c4Manifest.dispatcher.helperLabels) + @($c4Manifest.dispatcher.handlerLabels)) {
        $labelOffset = [int]$label.textOffset
        if ($labelOffset -lt [int]$dispatcherRows[0].startOffset -or
            $labelOffset -ge [int]$dispatcherRows[0].endOffset) {
            Fail-PE "C4 dispatcher-owned helper/handler label escapes __c4_dispatcher: $($label.name)."
        }
    }
    $handlerNames = @($c4Manifest.dispatcher.handlerLabels | ForEach-Object { [string]$_.name } | Sort-Object)
    $expectedHandlerNames = @(1..26 | ForEach-Object { 'C4_Handler_' + $_.ToString('D2') } | Sort-Object)
    if (($handlerNames -join '|') -cne ($expectedHandlerNames -join '|') -or
        @($c4Manifest.dispatcher.helperLabels | ForEach-Object { [string]$_.name } | Sort-Object -Unique).Count -lt 6) {
        Fail-PE 'C4 dispatcher helper/handler label inventory is incomplete or noncanonical.'
    }
    foreach ($edge in @($c4Manifest.c4CallEdges)) {
        $source = [int]$edge.sourceOffset
        $target = [int]$edge.targetOffset
        $targetSymbol = [string]$edge.targetSymbol
        if ($source -lt 0 -or ($source + 5) -gt $codeBase -or
            $textBytes[$source] -ne 0xE8 -or
            [string]::IsNullOrWhiteSpace([string]$edge.sourceFunctionId) -or
            -not $bodyBySymbol.ContainsKey($targetSymbol) -or
            $target -ne [int]$bodyBySymbol[$targetSymbol].startOffset) {
            Fail-PE 'C4 source CALL rel32 is unowned or targets outside the 136-body inventory.'
        }
        $decodedTarget = [long]$source + 5L + [long][BitConverter]::ToInt32($textBytes,$source + 1)
        if ($decodedTarget -ne $target) { Fail-PE 'C4 source CALL rel32 does not resolve to its manifest-bound runtime body.' }
    }
    if ($textBytes.Length -lt 3 -or
        [BitConverter]::ToString($textBytes,$textBytes.Length - 3,3) -cne '31-C0-C3') {
        Fail-PE 'C4 .text does not preserve the final __sharnou_worker 31 C0 C3 tail.'
    }
}
if ($ImageKind -eq 'Executable') {
    if (($idata.Flags -band [UInt32]3221225472) -ne [UInt32]3221225472) { Fail-PE '.idata must be readable and writable.' }
    if ($hasC4Profile) {
        if ($c4Data.VirtualSize -lt 27044 -or ($c4Data.Flags -band [UInt32]0xC0000040) -ne [UInt32]0xC0000040 -or ($c4Data.Flags -band [UInt32]0x20000000) -ne 0) {
            Fail-PE 'C4 .data must be at least 27,044 bytes, initialized/read/write, and non-executable.'
        }
        if ($rdata.VirtualSize -lt 64 -or $rdata.RawSize -lt 64) { Fail-PE 'C4 .rdata is too small for the reserved 48-byte fixture bundle at +16.' }
        $fixtureBytes = [byte[]]::new(48)
        [Buffer]::BlockCopy($bytes,[int]$rdata.RawPointer+16,$fixtureBytes,0,48)
        if ((Get-Sha256Hex -Data $fixtureBytes) -cne '9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf') {
            Fail-PE 'C4 .rdata+16 fixture bundle SHA-256 mismatch.'
        }
    }
} else {
    if (($idata.Flags -band 0x40000000) -eq 0 -or ($idata.Flags -band 0xA0000000) -ne 0) { Fail-PE 'DLL .idata must be read-only and non-executable.' }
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
$foundImportIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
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
        if ($thunkValue -gt [UInt32]::MaxValue) {
            Fail-PE ("Ordinal or invalid import entry is unsupported: dll='{0}', descriptor={1}, thunk={2}, lookupRva=0x{3:X8}, value=0x{4:X16}." -f $dllName, $descriptorIndex, $thunkIndex, $lookupRva, $thunkValue)
        }
        $hintOffset = Convert-RvaToOffset -Rva ([UInt64]$thunkValue) -Size 3 -Sections $sections.ToArray() -FileSize $bytes.Length
        $importName = Read-AsciiZAtRva -Rva ($thunkValue + 2) -Sections $sections.ToArray() -Bytes $bytes
        if ([string]::IsNullOrWhiteSpace($importName)) {
            $hintNameOffset = Convert-RvaToOffset -Rva ($thunkValue + 2) -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
            $sample = [BitConverter]::ToString($bytes, $hintNameOffset, [Math]::Min(8, $bytes.Length - $hintNameOffset))
            Fail-PE ("Import-by-name record has an empty API name: dll='{0}', descriptor={1}, thunk={2}, lookupRva=0x{3:X8}, hintNameRva=0x{4:X8}, fileOffset=0x{5:X8}, bytes={6}." -f $dllName, $descriptorIndex, $thunkIndex, $lookupRva, ($thunkValue + 2), $hintNameOffset, $sample)
        }
        $null = $foundImports.Add($importName)
        $null = $foundImportIdentities.Add($dllName + '!' + $importName)
        $iatEntryRva = $firstThunk + ([UInt64]$thunkIndex * 8)
        $null = Convert-RvaToOffset -Rva $iatEntryRva -Size 8 -Sections $sections.ToArray() -FileSize $bytes.Length
    }
    if (-not $thunkTerminated) { Fail-PE "Import lookup table for '$dllName' has no null thunk." }
    $descriptorIndex++
}
if ($AllowA4BProbeImports) {
    if ($foundDlls.Count -ne 5) { Fail-PE 'A4-B test profile must contain exactly five import DLL descriptors.' }
    if ($foundImports.Count -ne 47) { Fail-PE 'A4-B test profile must contain exactly the 29 baseline APIs plus 18 probe exports.' }
    if (-not $foundDlls.Contains('Sharnou.dll')) { Fail-PE 'A4-B test profile is missing its compiler-owned Sharnou.dll probe dependency.' }
    if ($foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5 native-memory probe dependency is forbidden in the A4-B profile.' }
} elseif ($AllowC5BorrowImports) {
    if ($foundDlls.Count -ne 5) { Fail-PE 'C5.3 profile must contain exactly four Windows system DLLs plus SharnouNativeMemoryProbe.dll.' }
    if ($foundImports.Count -ne 36) { Fail-PE 'C5.3 profile must contain exactly the 29 baseline APIs plus seven closed native-memory probe imports.' }
    if (-not $foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5.3 profile is missing SharnouNativeMemoryProbe.dll.' }
    if ($foundDlls.Contains('Sharnou.dll')) { Fail-PE 'A4-B probe dependency is forbidden in the C5.3 profile.' }
    $expectedC5Symbols=@(
        'SharnouProbeReadU8Span',
        'SharnouProbeWriteU8Span',
        'SharnouProbeTransformI32Span',
        'SharnouProbeCopyU8Pair',
        'SharnouProbeMergeThreeBuffers',
        'SharnouProbeReadU8Single',
        'SharnouProbeReadWriteI32Single'
    )
    $c5Identities=@($foundImportIdentities | Where-Object { $_.StartsWith('SharnouNativeMemoryProbe.dll!',[StringComparison]::OrdinalIgnoreCase) })
    if ($c5Identities.Count -ne 7) { Fail-PE 'C5.3 profile contains an unexpected or duplicated native-memory probe identity.' }
    foreach($symbol in $expectedC5Symbols){
        if(-not $foundImportIdentities.Contains('SharnouNativeMemoryProbe.dll!'+$symbol)){
            Fail-PE "C5.3 profile is missing exact closed import 'SharnouNativeMemoryProbe.dll!$symbol'."
        }
    }
} else {
    if ($foundDlls.Count -ne 4) { Fail-PE 'Production executable profile must contain exactly four Windows system DLL descriptors.' }
    if ($foundImports.Count -ne 29) { Fail-PE 'Production executable profile must contain exactly the 29 compiler-owned baseline APIs.' }
    if ($foundDlls.Contains('Sharnou.dll')) { Fail-PE 'Sharnou.dll probe dependency is forbidden outside the explicit A4-B test profile.' }
    if ($foundDlls.Contains('SharnouNativeMemoryProbe.dll')) { Fail-PE 'C5 native-memory probe dependency is forbidden outside the explicit C5.3 profile.' }
}
foreach ($dll in @('KERNEL32.dll', 'USER32.dll', 'D3D11.dll', 'DXGI.dll')) { if (-not $foundDlls.Contains($dll)) { Fail-PE "Missing required DLL '$dll'." } }
foreach ($identity in @('KERNEL32.dll!GetCurrentProcess','KERNEL32.dll!GetProcessId','KERNEL32.dll!GetCurrentProcessId','KERNEL32.dll!IsProcessorFeaturePresent')) {
    if (-not $foundImportIdentities.Contains($identity)) { Fail-PE "Missing required compiler-owned native import '$identity'." }
}
foreach ($api in @('GetStdHandle', 'WriteFile', 'ExitProcess', 'wsprintfA', 'CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex', 'CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow', 'D3D11CreateDeviceAndSwapChain', 'CreateDXGIFactory', 'QueryPerformanceCounter', 'QueryPerformanceFrequency', 'IsWindow', 'GetCurrentProcess', 'GetProcessId', 'GetCurrentProcessId', 'IsProcessorFeaturePresent')) {
    if (-not $foundImports.Contains($api)) { Fail-PE "Missing required imported API '$api'." }
}
if ($AllowA4BProbeImports) {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeApi = "SharnouProbeArity$probeArity"
        if (-not $foundImportIdentities.Contains('Sharnou.dll!' + $probeApi)) {
            Fail-PE "A4-B test profile is missing exact probe import 'Sharnou.dll!$probeApi'."
        }
    }
    if (-not $foundImportIdentities.Contains('Sharnou.dll!SharnouProbeMixed')) {
        Fail-PE "A4-B test profile is missing exact mixed-width import 'Sharnou.dll!SharnouProbeMixed'."
    }
    $probeIdentities = @($foundImportIdentities | Where-Object { $_.StartsWith('Sharnou.dll!', [StringComparison]::OrdinalIgnoreCase) })
    if ($probeIdentities.Count -ne 18) { Fail-PE 'A4-B test profile contains an unexpected or duplicate Sharnou.dll probe import identity.' }
}
} else {
    if ($importRva -ne 0 -or $importSize -ne 0 -or $iatRva -ne 0 -or $iatSize -ne 0) {
        Fail-PE 'EXPORTED-1 DLL profile must not carry import or IAT directories.'
    }
    if ($relocSize -lt 12 -or $relocRva -lt $reloc.Rva -or ($relocRva + $relocSize) -gt ($reloc.Rva + $reloc.VirtualSize)) {
        Fail-PE 'DLL base-relocation directory is missing or outside .reloc.'
    }
    $idataOffset = [int]$idata.RawPointer
    for ($i = 0; $i -lt [int]$idata.RawSize; $i++) {
        if ($bytes[$idataOffset + $i] -ne 0) { Fail-PE 'No-import DLL .idata section must be all zero bytes.' }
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
    if ($RequireC5ProbeDll -and ($numberOfFunctions -ne 7 -or $numberOfNames -ne 7)) {
        Fail-PE 'C5.4 probe DLL must expose exactly seven named exports and seven function RVAs.'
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
    $expectedModuleName = if ($RequireC5ProbeDll) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }
    if ($moduleName -cne $expectedModuleName) { Fail-PE "DLL export name must be the canonical $expectedModuleName identity." }
    $expectedC5Exports = @(
        'SharnouProbeCopyU8Pair',
        'SharnouProbeMergeThreeBuffers',
        'SharnouProbeReadU8Single',
        'SharnouProbeReadU8Span',
        'SharnouProbeReadWriteI32Single',
        'SharnouProbeTransformI32Span',
        'SharnouProbeWriteU8Span'
    )
    $parsedExportNames = [System.Collections.Generic.List[string]]::new()
    $stringCursor = $moduleNameRva + [UInt64]$moduleName.Length + 1
    $lastName = $null
    $functionTargets = [System.Collections.Generic.HashSet[UInt32]]::new()
    $namesOffset = Convert-RvaToOffset -Rva $namesRva -Size (4 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length
    $ordinalsOffset = Convert-RvaToOffset -Rva $ordinalsRva -Size (2 * $numberOfNames) -Sections $sections.ToArray() -FileSize $bytes.Length
    $functionsOffset = Convert-RvaToOffset -Rva $functionsRva -Size (4 * $numberOfFunctions) -Sections $sections.ToArray() -FileSize $bytes.Length
    for ($index = 0; $index -lt [int]$numberOfNames; $index++) {
        $nameRva = [UInt64](Read-U32 -Bytes $bytes -Offset ($namesOffset + (4 * $index)))
        if ($nameRva -ne $stringCursor) { Fail-PE 'Export strings are overlapping, reordered, or contain unaccounted gaps.' }
        $exportName = Read-AsciiZWithinRange -Rva $nameRva -RegionRva $exportRva -RegionSize $exportSize -Sections $sections.ToArray() -Bytes $bytes -Description 'Export name'
        if ($exportName -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Fail-PE 'Export name is not a permitted ASCII identifier.' }
        $parsedExportNames.Add($exportName)
        if ($null -ne $lastName -and [StringComparer]::Ordinal.Compare($lastName, $exportName) -ge 0) {
            Fail-PE 'Export name pointer table is not strictly ordinal-sorted or contains a duplicate.'
        }
        $ordinalIndex = [UInt64](Read-U16 -Bytes $bytes -Offset ($ordinalsOffset + (2 * $index)))
        if ($ordinalIndex -ne [UInt64]$index) { Fail-PE 'Export name-to-ordinal mapping is invalid, duplicated, or nondeterministic.' }
        $functionRva = [UInt32](Read-U32 -Bytes $bytes -Offset ($functionsOffset + (4 * $ordinalIndex)))
        if ($functionRva -eq 0 -or $functionRva -lt $text.Rva -or $functionRva -ge ($text.Rva + $text.VirtualSize)) {
            Fail-PE 'Export function RVA is null or does not resolve inside executable .text.'
        }
        if (-not $functionTargets.Add($functionRva)) { Fail-PE 'Multiple named exports alias the same function RVA in the canonical profile.' }
        $null = Convert-RvaToOffset -Rva $functionRva -Size 1 -Sections $sections.ToArray() -FileSize $bytes.Length
        $stringCursor += [UInt64]$exportName.Length + 1
        $lastName = $exportName
    }
    if ($stringCursor -ne ($exportRva + $exportSize)) { Fail-PE 'Export directory contains trailing or unreferenced bytes.' }
    if ($RequireC5ProbeDll) {
        if (($parsedExportNames.ToArray() -join '|') -cne ($expectedC5Exports -join '|')) {
            Fail-PE 'C5.4 DLL exports do not equal the exact seven registered symbols in ordinal-sorted order.'
        }
    }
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
    Write-Host ("PE verifier: PASS - AMD64 PE32+ DLL, {0} sections, {1} named exports, {2} runtime functions, no OS imports." -f $sectionCount, $numberOfNames, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0})) -ForegroundColor Green
} else {
    Write-Host ("PE verifier: PASS - AMD64 PE32+, {0} sections, {1} DLLs, {2} APIs, {3} runtime functions." -f $sectionCount, $foundDlls.Count, $foundImports.Count, $(if($hasUnwindSections){[int]($exceptionSize/12)}else{0})) -ForegroundColor Green
}
