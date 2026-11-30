[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixture = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$out = Join-Path $root 'Build\CA410SectionTableAudit'
if (Test-Path -LiteralPath $out -PathType Container) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null
foreach ($required in @($compiler,$verifier,$fixture)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing CA-4.10 input: $required" }
}
$compilerHashBefore = (Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHashBefore = (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash.ToLowerInvariant()
$fixtureHash = (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant()
$driverHash = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$script:cases = New-Object 'System.Collections.Generic.List[object]'
$script:assertions = 0

function U16([byte[]]$b,[int]$o) {
    if ($o -lt 0 -or ($o + 2) -gt $b.Length) { throw "CA-4.10 U16 read out of bounds: $o" }
    [BitConverter]::ToUInt16($b,$o)
}
function U32([byte[]]$b,[int]$o) {
    if ($o -lt 0 -or ($o + 4) -gt $b.Length) { throw "CA-4.10 U32 read out of bounds: $o" }
    [BitConverter]::ToUInt32($b,$o)
}
function W16([byte[]]$b,[int]$o,[UInt16]$v) {
    if ($o -lt 0 -or ($o + 2) -gt $b.Length) { throw "CA-4.10 U16 write out of bounds: $o" }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,2)
}
function W32([byte[]]$b,[int]$o,[UInt32]$v) {
    if ($o -lt 0 -or ($o + 4) -gt $b.Length) { throw "CA-4.10 U32 write out of bounds: $o" }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,4)
}
function Copy-Bytes([byte[]]$b) {
    $copy = [byte[]]::new($b.Length)
    [Buffer]::BlockCopy($b,0,$copy,0,$b.Length)
    return ,$copy
}
function Hash-Bytes([byte[]]$b) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash($b))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-SectionHeaderOffset([byte[]]$b,[string]$wanted) {
    $pe = [int](U32 $b 0x3c)
    $opt = $pe + 24
    $table = $opt + [int](U16 $b ($pe + 20))
    $count = [int](U16 $b ($pe + 6))
    for ($i=0; $i -lt $count; $i++) {
        $h = $table + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0))
        if ($name -ceq $wanted) { return $h }
    }
    throw "CA-4.10 section '$wanted' was not found."
}
function Invoke-Verifier([string]$path) {
    try {
        $output = @(& $verifier -Path $path 2>&1)
        [pscustomobject]@{ accepted=$true; diagnostic=''; output=($output -join [Environment]::NewLine) }
    }
    catch {
        [pscustomobject]@{ accepted=$false; diagnostic=[string]$_.Exception.Message; output='' }
    }
}
function Add-Case {
    param(
        [string]$Name,
        [byte[]]$Bytes,
        [ValidateSet('REJECT','ACCEPT','OBSERVE')][string]$Expectation,
        [string]$ExpectedDiagnostic = '',
        [string]$Classification = 'STAGE0_PROFILE_OR_PE_STRUCTURE',
        [string]$Rationale = '',
        [object[]]$Mutations = @()
    )
    $path = Join-Path $out ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$Bytes)
    $actual = Invoke-Verifier $path
    $diagnosticMatch = $true
    if ($Expectation -eq 'REJECT' -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatch = $actual.diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'REJECT') { $mismatch = $actual.accepted -or (-not $diagnosticMatch) }
    elseif ($Expectation -eq 'ACCEPT') { $mismatch = -not $actual.accepted }
    $changedOffsets = New-Object 'System.Collections.Generic.List[int]'
    $limit = [Math]::Min($script:baseline.Length,$Bytes.Length)
    for ($i=0; $i -lt $limit; $i++) {
        if ($script:baseline[$i] -ne $Bytes[$i]) { $changedOffsets.Add($i) }
    }
    if ($Bytes.Length -gt $script:baseline.Length) {
        for ($i=$script:baseline.Length; $i -lt $Bytes.Length; $i++) { $changedOffsets.Add($i) }
    }
    $record = [pscustomobject]@{
        name=$Name
        classification=$Classification
        expectation=$Expectation
        expected_diagnostic=$ExpectedDiagnostic
        actual_accept=[bool]$actual.accepted
        actual_diagnostic=$actual.diagnostic
        diagnostic_matches=[bool]$diagnosticMatch
        expectation_mismatch=[bool]$mismatch
        rationale=$Rationale
        mutations=@($Mutations)
        changed_byte_offsets=$changedOffsets.ToArray()
        baseline_byte_length=$script:baseline.Length
        mutated_byte_length=$Bytes.Length
        baseline_sha256=$script:baselineHash
        mutated_sha256=(Hash-Bytes $Bytes)
    }
    $script:cases.Add($record)
    $script:assertions++
    Write-Host ('CA-4.10 {0}: expected={1}; actual={2}; mismatch={3}' -f $Name,$Expectation,$(if($actual.accepted){'ACCEPT'}else{'REJECT'}),$mismatch)
}
function Mutation([string]$Field,[int]$Offset,[object]$Old,[object]$New,[string]$Note='') {
    [pscustomobject]@{ field=$Field; file_offset=('0x{0:X}' -f $Offset); old_value=[string]$Old; new_value=[string]$New; note=$Note }
}

try {
    $baselinePath = Join-Path $out 'baseline.exe'
    & $compiler -Source $fixture -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not produce the CA-4.10 baseline PE.' }
    $script:baseline = [IO.File]::ReadAllBytes($baselinePath)
    $script:baselineHash = Hash-Bytes $script:baseline
    if ($script:baseline.Length -lt 0x400) { throw 'Stage0 baseline is shorter than the minimum PE header region.' }
    $expectedSizeOfCode=[UInt64]0
    $expectedInitializedData=[UInt64]0
    $expectedBaseOfCode=[UInt64]::MaxValue
    $expectedUninitializedData=[UInt64]0
    $codeSections=New-Object 'System.Collections.Generic.List[object]'
    foreach($sectionName in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')){
        $sectionHeader=Get-SectionHeaderOffset -Bytes $script:baseline -Wanted $sectionName
        $sectionFlags=[UInt32](U32 $script:baseline ($sectionHeader+36))
        $sectionRawSize=[UInt64](U32 $script:baseline ($sectionHeader+16))
        $sectionRva=[UInt64](U32 $script:baseline ($sectionHeader+12))
        if(($sectionFlags -band 0x20) -ne 0){
            $expectedSizeOfCode += $sectionRawSize
            if($sectionRva -lt $expectedBaseOfCode){$expectedBaseOfCode=$sectionRva}
            $codeSections.Add($sectionName)
        }
        if(($sectionFlags -band 0x40) -ne 0){$expectedInitializedData += $sectionRawSize}
    }
    if($expectedBaseOfCode -eq [UInt64]::MaxValue){throw 'Stage0 baseline has no IMAGE_SCN_CNT_CODE section.'}
    if((U32 $script:baseline ($opt+4)) -ne $expectedSizeOfCode){throw 'Stage0 SizeOfCode does not equal the summed raw size of its code sections.'}
    if((U32 $script:baseline ($opt+8)) -ne $expectedInitializedData){throw 'Stage0 SizeOfInitializedData does not equal the summed raw size of initialized-data sections.'}
    if((U32 $script:baseline ($opt+12)) -ne $expectedUninitializedData){throw 'Stage0 SizeOfUninitializedData does not match its empty uninitialized-data section set.'}
    if((U32 $script:baseline ($opt+20)) -ne $expectedBaseOfCode){throw 'Stage0 BaseOfCode does not match the lowest-RVA code section.'}
    if ($script:baseline[0] -ne 0x4d -or $script:baseline[1] -ne 0x5a) { throw 'Stage0 baseline has no MZ signature.' }
    $pe = [int](U32 $script:baseline 0x3c)
    $opt = $pe + 24
    $optionalSize = [int](U16 $script:baseline ($pe + 20))
    $sectionCount = [int](U16 $script:baseline ($pe + 6))
    $table = $opt + $optionalSize
    $tableEnd = $table + ($sectionCount * 40)
    $coffFlagsOffset = $pe + 22
    if ((U16 $script:baseline ($pe + 4)) -ne 0x8664 -or (U16 $script:baseline $opt) -ne 0x20b) { throw 'CA-4.10 fixture must be AMD64 PE32+.' }
    if ($sectionCount -ne 6 -or $optionalSize -ne 240) { throw 'CA-4.10 fixture baseline is not the expected six-section 240-byte PE32+ Stage0 image.' }
    $sections = @{}
    foreach ($name in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')) {
        $h = Get-SectionHeaderOffset -Bytes $script:baseline -Wanted $name
        $sections[$name] = [pscustomobject]@{
            header=$h
            virtual_size=[UInt32](U32 $script:baseline ($h+8))
            rva=[UInt32](U32 $script:baseline ($h+12))
            raw_size=[UInt32](U32 $script:baseline ($h+16))
            raw_pointer=[UInt32](U32 $script:baseline ($h+20))
            characteristics=[UInt32](U32 $script:baseline ($h+36))
        }
    }
    $baselineVerification = Invoke-Verifier $baselinePath
    if (-not $baselineVerification.accepted) { throw ('Clean Stage0 PE was rejected by the current verifier: ' + $baselineVerification.diagnostic) }
    Add-Case -Name 'Clean-Stage0-Baseline' -Bytes (Copy-Bytes $script:baseline) -Expectation ACCEPT -Classification 'POSITIVE_CONTROL' -Rationale 'Unmodified Stage0 output must remain accepted.' 
    Add-Case 'Xdata-RawExtent-Ends-Exactly-At-EOF' (Copy-Bytes $script:baseline) ACCEPT -Classification 'POSITIVE_CONTROL_RAW_END_AT_EOF' -Rationale 'The final .xdata section raw extent ends exactly at file EOF (0x1E00); this is a valid boundary, not an out-of-file range.'

    # Section-header table order is independently constrained for images: headers
    # must follow ascending section RVA. Swap the complete .text and .rdata rows.
    $b = Copy-Bytes $script:baseline
    $tmp = [byte[]]::new(40)
    [Buffer]::BlockCopy($b,$sections['.text'].header,$tmp,0,40)
    [Buffer]::BlockCopy($b,$sections['.rdata'].header,$b,$sections['.text'].header,40)
    [Buffer]::BlockCopy($tmp,0,$b,$sections['.rdata'].header,40)
    Add-Case -Name 'SectionTable-TextRdata-Rows-Reordered' -Bytes $b -Expectation REJECT -Classification 'PE_NORMATIVE_SECTION_TABLE_ORDER' -Rationale 'PE image section headers are required to appear in ascending RVA order, as does the section data. The mutation reorders records without altering any record contents.' -ExpectedDiagnostic 'Section headers are not in ascending RVA order.' -Mutations @((Mutation 'IMAGE_SECTION_HEADER row order' $sections['.text'].header '.text before .rdata' '.rdata before .text' 'Two complete 40-byte records exchanged.'))
    # Keep every section's raw payload intact while relocating them into a file
    # order that contradicts their ascending RVA order (.rdata precedes .text).
    $b=[byte[]]::new($script:baseline.Length+0x400)
    [Buffer]::BlockCopy($script:baseline,0,$b,0,0x400)
    [Buffer]::BlockCopy($script:baseline,0xA00,$b,0x400,0x200)
    [Buffer]::BlockCopy($script:baseline,0x400,$b,0xA00,0x600)
    [Buffer]::BlockCopy($script:baseline,0xC00,$b,0x1000,0x600)
    [Buffer]::BlockCopy($script:baseline,0x1800,$b,0x1C00,0x200)
    [Buffer]::BlockCopy($script:baseline,0x1A00,$b,0x1E00,0x200)
    [Buffer]::BlockCopy($script:baseline,0x1C00,$b,0x2000,0x200)
    foreach($rawMove in @(
        @{name='.text';pointer=0xA00},@{name='.rdata';pointer=0x400},@{name='.idata';pointer=0x1000},
        @{name='.reloc';pointer=0x1C00},@{name='.pdata';pointer=0x1E00},@{name='.xdata';pointer=0x2000}
    )) { W32 $b ($sections[$rawMove.name].header+20) ([UInt32]$rawMove.pointer) }
    Add-Case 'SectionRawData-TextRdata-Payloads-Reordered' $b REJECT 'Section raw data is not in ascending RVA order.' -Classification 'PE_NORMATIVE_SECTION_FILE_ORDER' -Rationale 'All six section payloads are preserved byte-for-byte and remain aligned, bounded and non-overlapping, but the file order of .rdata and .text is reversed relative to their RVAs.' -Mutations @((Mutation 'IMAGE_SECTION_HEADER.PointerToRawData (.text/.rdata/.idata/.reloc/.pdata/.xdata)' $sections['.text'].header '0x400/0xA00/0xC00/0x1800/0x1A00/0x1C00' '0xA00/0x400/0x1000/0x1C00/0x1E00/0x2000' 'Section payloads moved together; this is a coordinated layout mutation with original content preserved.')))
    
    # The verifier should reject duplicate section identities and impossible counts.
    $b = Copy-Bytes $script:baseline
    [Buffer]::BlockCopy($b,$sections['.text'].header,$b,$sections['.rdata'].header,8)
    Add-Case -Name 'SectionTable-Duplicate-Text-Name' -Bytes $b -Expectation REJECT -ExpectedDiagnostic "Duplicate section '.text'." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.Name (.rdata)' $sections['.rdata'].header '.rdata' '.text'))
    foreach ($count in @(5,7)) {
        $b = Copy-Bytes $script:baseline; W16 $b ($pe+6) ([UInt16]$count)
        Add-Case -Name "COFF-NumberOfSections-$count" -Bytes $b -Expectation REJECT -ExpectedDiagnostic 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' -Mutations @((Mutation 'IMAGE_FILE_HEADER.NumberOfSections' ($pe+6) 6 $count))
    }

    $b=Copy-Bytes $script:baseline; W16 $b ($pe+20) ([UInt16]7500)
    Add-Case 'OptionalHeader-Fits-But-SectionTable-Truncated' $b REJECT 'Section header lies outside the file.' -Mutations @((Mutation 'IMAGE_FILE_HEADER.SizeOfOptionalHeader' ($pe+20) $optionalSize 7500 'Optional header ends before EOF, but the shifted complete section table cannot fit.'))

    # Section RVA/virtual-size and raw-offset/file-extent boundaries.
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+8) ([UInt32]0)
    Add-Case 'Text-VirtualSize-Zero' $b REJECT "Section '.text' virtual size is invalid." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.VirtualSize (.text)' ($sections['.text'].header+8) $($sections['.text'].virtual_size) 0))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+8) ([UInt32]4294967295)
    Add-Case 'Text-VirtualSize-U32-Max' $b REJECT "Section '.text' virtual size is invalid." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.VirtualSize (.text)' ($sections['.text'].header+8) $($sections['.text'].virtual_size) '0xFFFFFFFF'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+12) ([UInt32]0x1001)
    Add-Case 'Text-RVA-Not-SectionAligned' $b REJECT "Section '.text' alignment or size is invalid." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.VirtualAddress (.text)' ($sections['.text'].header+12) $($sections['.text'].rva) '0x1001'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+12) ([UInt32]0xfffff000)
    Add-Case 'Text-RVA-Exceeds-Image' $b REJECT "Section '.text' exceeds its image bounds." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.VirtualAddress (.text)' ($sections['.text'].header+12) $($sections['.text'].rva) '0xFFFFF000'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+16) ([UInt32]0)
    Add-Case 'Text-RawSize-Zero' $b REJECT "Section '.text' alignment or size is invalid." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.SizeOfRawData (.text)' ($sections['.text'].header+16) $($sections['.text'].raw_size) 0))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.text'].header+20) ([UInt32]0x200)
    Add-Case 'Text-RawPointer-In-Header' $b REJECT "Section '.text' raw pointer is invalid." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.PointerToRawData (.text)' ($sections['.text'].header+20) $($sections['.text'].raw_pointer) '0x200'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.xdata'].header+20) ([UInt32]0x1e00)
    Add-Case 'Xdata-RawExtent-Beyond-EOF' $b REJECT "Section '.xdata' exceeds its image bounds." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.PointerToRawData (.xdata)' ($sections['.xdata'].header+20) $($sections['.xdata'].raw_pointer) '0x1E00'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.idata'].header+20) ([UInt32]0x0a00)
    Add-Case 'Idata-RawRange-Overlaps-Rdata' $b REJECT "Raw sections '.rdata' and '.idata' overlap." -Mutations @((Mutation 'IMAGE_SECTION_HEADER.PointerToRawData (.idata)' ($sections['.idata'].header+20) $($sections['.idata'].raw_pointer) '0xA00'))
    $b=Copy-Bytes $script:baseline; W32 $b ($sections['.rdata'].header+12) ([UInt32]0x1000)
    Add-Case 'Rdata-RVA-Aliases-Text' $b REJECT 'Section RVAs do not follow the aligned preceding sections.' -Mutations @((Mutation 'IMAGE_SECTION_HEADER.VirtualAddress (.rdata)' ($sections['.rdata'].header+12) $($sections['.rdata'].rva) '0x1000'))

    # Image-level extent and header geometry.
    $sizeImageOffset=$opt+56
    $b=Copy-Bytes $script:baseline; W32 $b $sizeImageOffset ([UInt32]0x8000)
    Add-Case 'OptionalHeader-SizeOfImage-TooLarge' $b REJECT 'SizeOfImage does not match the final aligned section.' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.SizeOfImage' $sizeImageOffset '0x7000' '0x8000'))
    $sizeHeadersOffset=$opt+60
    $b=Copy-Bytes $script:baseline; W32 $b $sizeHeadersOffset ([UInt32]0x200)
    Add-Case 'OptionalHeader-SizeOfHeaders-Understates-Table' $b REJECT 'SizeOfHeaders does not match the complete aligned PE header and section table.' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.SizeOfHeaders' $sizeHeadersOffset '0x400' '0x200'))

    # COFF flags and loader-visible image metadata.
    $flags=[UInt16](U16 $script:baseline $coffFlagsOffset)
    $b=Copy-Bytes $script:baseline; W16 $b $coffFlagsOffset ([UInt16]($flags -bor 0x0001))
    Add-Case 'COFF-RelocationsStripped-With-DynamicBase' $b REJECT 'IMAGE_FILE_RELOCS_STRIPPED conflicts with the Stage0 relocation-enabled image profile.' -Classification 'STAGE0_LOADER_CONTRACT' -Rationale 'The COFF flag says base relocations are stripped, while the image contains a populated Base Relocation directory and asserts DYNAMIC_BASE.' -Mutations @((Mutation 'IMAGE_FILE_HEADER.Characteristics' $coffFlagsOffset ('0x{0:X4}' -f $flags) ('0x{0:X4}' -f ($flags -bor 1))))
    foreach ($bit in @(0x2000,0x1000)) {
        $label=if($bit -eq 0x2000){'DLL'}else{'SYSTEM'}
        $b=Copy-Bytes $script:baseline; W16 $b $coffFlagsOffset ([UInt16]($flags -bor $bit))
        Add-Case "COFF-Characteristics-$label" $b REJECT "Stage0 emits an executable image, not IMAGE_FILE_$label." -Classification 'STAGE0_LOADER_CONTRACT' -Mutations @((Mutation 'IMAGE_FILE_HEADER.Characteristics' $coffFlagsOffset ('0x{0:X4}' -f $flags) ('0x{0:X4}' -f ($flags -bor $bit))))
    }
    $win32VersionOffset=$opt+52
    $b=Copy-Bytes $script:baseline; W32 $b $win32VersionOffset ([UInt32]1)
    Add-Case 'OptionalHeader-Win32VersionValue-Reserved' $b REJECT 'Win32VersionValue is reserved and must be zero.' -Classification 'PE_NORMATIVE_RESERVED_FIELD' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.Win32VersionValue' $win32VersionOffset 0 1))
    $loaderFlagsOffset=$opt+104
    $b=Copy-Bytes $script:baseline; W32 $b $loaderFlagsOffset ([UInt32]1)
    Add-Case 'OptionalHeader-LoaderFlags-Reserved' $b REJECT 'LoaderFlags is reserved and must be zero.' -Classification 'PE_NORMATIVE_RESERVED_FIELD' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.LoaderFlags' $loaderFlagsOffset 0 1))
    foreach($item in @(
        @{name='SizeOfCode';offset=$opt+4;old=('0x{0:X}' -f $expectedSizeOfCode);new=('0x{0:X}' -f ($expectedSizeOfCode+0x200));value=[UInt32]($expectedSizeOfCode+0x200)},
        @{name='SizeOfInitializedData';offset=$opt+8;old=('0x{0:X}' -f $expectedInitializedData);new=('0x{0:X}' -f ($expectedInitializedData-0x200));value=[UInt32]($expectedInitializedData-0x200)},
        @{name='SizeOfUninitializedData';offset=$opt+12;old=('0x{0:X}' -f $expectedUninitializedData);new='0x200';value=[UInt32]0x200},
        @{name='BaseOfCode';offset=$opt+20;old=('0x{0:X}' -f $expectedBaseOfCode);new=('0x{0:X}' -f ($expectedBaseOfCode+0x1000));value=[UInt32]($expectedBaseOfCode+0x1000)}
    )){
        $b=Copy-Bytes $script:baseline; W32 $b $item.offset $item.value
        Add-Case "OptionalHeader-$($item.name)-Summary-Mismatch" $b REJECT "Stage0 $($item.name) does not match the emitted section layout." -Classification 'STAGE0_EMITTER_SUMMARY_CONSISTENCY' -Rationale 'Expected value is computed from the actual clean Stage0 section table and characteristics; PE32+ does not contain BaseOfData.' -Mutations @((Mutation "IMAGE_OPTIONAL_HEADER.$($item.name)" $item.offset $item.old $item.new))
    }
    $checksumOffset=$opt+64
    $b=Copy-Bytes $script:baseline; W32 $b $checksumOffset ([UInt32]0x12345678)
    Add-Case 'OptionalHeader-Checksum-Nonzero-Unrecomputed' $b OBSERVE -Classification 'LOADER_POLICY_OBSERVATION' -Rationale 'Checksum validation is loader-context dependent; Windows validates image checksums for drivers, boot-loaded DLLs, and certain critical-process DLLs, not every ordinary executable. Do not treat a nonzero unrecomputed checksum as universally invalid.' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.CheckSum' $checksumOffset 0 '0x12345678'))
    $subsystemOffset=$opt+68
    $b=Copy-Bytes $script:baseline; W16 $b $subsystemOffset ([UInt16]2)
    Add-Case 'OptionalHeader-Subsystem-GUI-Variant' $b OBSERVE -Classification 'LEGAL_PE_VARIANT' -Rationale 'Windows GUI and CUI subsystem values are both valid image modes; Stage0 currently emits CUI. Record whether the current Stage0 verifier enforces its compiler-specific subsystem contract.' -Mutations @((Mutation 'IMAGE_OPTIONAL_HEADER.Subsystem' $subsystemOffset 3 2))

    # e_lfanew points to the PE signature. A relocated 0x40-aligned PE header is
    # a useful positive control; the same structure at 0x84 violates the documented
    # eight-byte alignment shown by the Microsoft PE image layout.
    $b=Copy-Bytes $script:baseline
    [Buffer]::BlockCopy($b,0x80,$b,0x40,($tableEnd-0x80))
    W32 $b 0x3c ([UInt32]0x40)
    Add-Case 'DOS-e_lfanew-Relocated-To-0x40' $b ACCEPT -Classification 'POSITIVE_CONTROL_LEGAL_HEADER_POSITION' -Rationale 'The PE signature, COFF header, optional header and complete section table are relocated together; e_lfanew is updated. The header remains eight-byte aligned.' -Mutations @((Mutation 'IMAGE_DOS_HEADER.e_lfanew' 0x3c '0x80' '0x40' 'Coordinated header block relocation 0x80..section table end to 0x40.'))
    $b=Copy-Bytes $script:baseline
    [Buffer]::BlockCopy($b,0x80,$b,0x84,($tableEnd-0x80))
    W32 $b 0x3c ([UInt32]0x84)
    Add-Case 'DOS-e_lfanew-Unaligned-0x84' $b REJECT 'PE header offset is not eight-byte aligned.' -Classification 'PE_NORMATIVE_HEADER_ALIGNMENT' -Rationale 'The PE image layout specifies the PE header on an eight-byte boundary. The complete header block is relocated by four bytes, preserving all internal fields and section data.' -Mutations @((Mutation 'IMAGE_DOS_HEADER.e_lfanew' 0x3c '0x80' '0x84' 'Coordinated header block relocation by +4 bytes.'))
    $b=Copy-Bytes $script:baseline; W32 $b 0x3c ([UInt32]($script:baseline.Length-8))
    Add-Case 'DOS-e_lfanew-Header-Exceeds-EOF' $b REJECT 'PE header offset is invalid.' -Mutations @((Mutation 'IMAGE_DOS_HEADER.e_lfanew' 0x3c '0x80' ('0x{0:X}' -f ($script:baseline.Length-8))))

    # A legal raw-file gap is allowed. Shift .idata and all later raw sections by
    # one FileAlignment block without changing any section data or RVA geometry.
    $b=[byte[]]::new($script:baseline.Length+0x200)
    [Buffer]::BlockCopy($script:baseline,0,$b,0,0xC00)
    [Buffer]::BlockCopy($script:baseline,0xC00,$b,0xE00,($script:baseline.Length-0xC00))
    foreach($name in @('.idata','.reloc','.pdata','.xdata')){
        W32 $b ($sections[$name].header+20) ([UInt32]($sections[$name].raw_pointer+0x200))
    }
    Add-Case 'RawSections-Valid-0x200-InterSection-Gap' $b ACCEPT -Classification 'POSITIVE_CONTROL_LEGAL_RAW_GAP' -Rationale 'Adds one aligned 0x200-byte raw-file gap before .idata and shifts all following section data and raw pointers; section order, contents, bounds and RVA layout remain valid.' -Mutations @((Mutation 'PointerToRawData (.idata/.reloc/.pdata/.xdata)' ($sections['.idata'].header+20) '0xC00/0x1800/0x1A00/0x1C00' '0xE00/0x1A00/0x1C00/0x1E00' 'The .idata through .xdata raw payload is moved as a single preserved block.'))
    
    # Header padding and unreferenced overlay are intentionally observations:
    # PE readers commonly ignore these bytes; strict Stage0 emission is a separate policy.
    $b=Copy-Bytes $script:baseline; $b[0x280]=0xa5
    Add-Case 'HeaderSlack-Nonzero-Byte' $b OBSERVE -Classification 'LEGAL_PE_PADDING_OBSERVATION' -Rationale 'Nonzero data in the unused aligned header gap is not automatically a PE structural violation. Record the current verifier behavior without imposing a zero-padding rule.' -Mutations @((Mutation 'Header slack byte' 0x280 0 0xa5))
    $b=[byte[]]::new($script:baseline.Length+16)
    [Buffer]::BlockCopy($script:baseline,0,$b,0,$script:baseline.Length)
    [Buffer]::BlockCopy([Text.Encoding]::ASCII.GetBytes('SHARNOU-OVERLAY!'),0,$b,$script:baseline.Length,16)
    Add-Case 'FileOverlay-Unreferenced-16-Bytes' $b OBSERVE -Classification 'LEGAL_PE_OVERLAY_OBSERVATION' -Rationale 'An unreferenced trailing overlay is reported as an observation; do not equate it with section raw data or the Security certificate table.' -Mutations @((Mutation 'Trailing overlay' $script:baseline.Length 'EOF' '16 unreferenced bytes'))

    # COFF and optional-header summary expectations are explicitly Stage0 contract
    # probes derived from the unmodified emitter output, not generic PE rejection rules.
    $compilerHashAfter = (Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifier -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($compilerHashBefore -ne $compilerHashAfter) { throw 'CA-4.10 audit unexpectedly modified the Stage0 compiler.' }
    if ($verifierHashBefore -ne $verifierHashAfter) { throw 'CA-4.10 audit unexpectedly modified the PE verifier.' }
    $mismatches = @($script:cases | Where-Object { $_.expectation_mismatch }).Count
    $unexpectedAcceptances = @($script:cases | Where-Object { $_.expectation -eq 'REJECT' -and $_.actual_accept }).Count
    $unexpectedRejections = @($script:cases | Where-Object { $_.expectation -eq 'ACCEPT' -and -not $_.actual_accept }).Count
    $positiveControls = @($script:cases | Where-Object { $_.expectation -eq 'ACCEPT' }).Count
    $positiveFailures = @($script:cases | Where-Object { $_.expectation -eq 'ACCEPT' -and -not $_.actual_accept }).Count
    if ($positiveFailures -ne 0) { throw "CA-4.10 audit harness invalid: $positiveFailures legal positive controls were rejected." }
    $disposition = if ($unexpectedAcceptances -gt 0) { 'SECTION_TABLE_OR_IMAGE_GEOMETRY_GAPS_CONFIRMED' } elseif ($mismatches -gt 0) { 'EXPECTATION_OR_DIAGNOSTIC_MISMATCH_REQUIRES_REVIEW' } else { 'NO_GAP_REPRODUCED_IN_TESTED_SCOPE' }
    $report = [ordered]@{
        schema='ca4-10-section-table-and-image-geometry-audit.v1'
        audit='CA-4.10-PE-SECTION-TABLE-ORDER-AND-IMAGE-FILE-EXTENT'
        mode='PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
        repository='Sharnou/Sharnou-Compiler'
        branch=[string]$env:GITHUB_REF_NAME
        tested_commit=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        runner_os=[string]$env:RUNNER_OS
        powershell_version=$PSVersionTable.PSVersion.ToString()
        compiler_sha256=$compilerHashBefore
        verifier_sha256=$verifierHashBefore
        fixture_sha256=$fixtureHash
        test_driver_sha256=$driverHash
        baseline=[ordered]@{
            byte_length=$script:baseline.Length
            sha256=$script:baselineHash
            pe_offset=('0x{0:X}' -f $pe)
            machine=('0x{0:X4}' -f (U16 $script:baseline ($pe+4)))
            coff_characteristics=('0x{0:X4}' -f (U16 $script:baseline $coffFlagsOffset))
            optional_header_size=$optionalSize
            section_count=$sectionCount
            section_table_offset=('0x{0:X}' -f $table)
            section_table_end=('0x{0:X}' -f $tableEnd)
            size_of_image=('0x{0:X}' -f (U32 $script:baseline ($opt+56)))
            size_of_headers=('0x{0:X}' -f (U32 $script:baseline ($opt+60)))
            sections=@($sections.GetEnumerator() | Sort-Object Key | ForEach-Object { [pscustomobject]@{name=$_.Key;header_offset=('0x{0:X}' -f $_.Value.header);virtual_size=('0x{0:X}' -f $_.Value.virtual_size);rva=('0x{0:X}' -f $_.Value.rva);raw_size=('0x{0:X}' -f $_.Value.raw_size);raw_pointer=('0x{0:X}' -f $_.Value.raw_pointer);raw_end=('0x{0:X}' -f ([UInt64]$_.Value.raw_pointer+[UInt64]$_.Value.raw_size));characteristics=('0x{0:X8}' -f $_.Value.characteristics) } })
        }
        case_count=$script:cases.Count
        assertions=$script:assertions
        expectation_mismatches=$mismatches
        unexpected_acceptances=$unexpectedAcceptances
        unexpected_rejections=$unexpectedRejections
        positive_control_count=$positiveControls
        positive_control_failures=$positiveFailures
        disposition=$disposition
        compiler_modified=$false
        verifier_modified=$false
        frozen_e3_2_reference_modified=$false
        historical_m1_m6_reference_modified=$false
        cases=$script:cases.ToArray()
    }
    $reportPath=Join-Path $out 'ca-4-10-section-table-and-image-geometry-audit.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 14),[Text.UTF8Encoding]::new($false,$true))
    $parsed=Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([int]$parsed.case_count -ne $script:cases.Count -or [int]$parsed.expectation_mismatches -ne $mismatches) { throw 'CA-4.10 JSON report does not match in-memory observations.' }
    Write-Host ('PASS: CA-4.10 audit completed; cases={0}; unexpected acceptances={1}; unexpected rejections={2}; disposition={3}' -f $script:cases.Count,$unexpectedAcceptances,$unexpectedRejections,$disposition)
    Write-Host ('Evidence: {0}' -f $reportPath)
}
catch {
    Write-Host ('CA-4.10 section-table/image-geometry audit failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
