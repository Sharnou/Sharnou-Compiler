Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-E33HashBytes {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Read-E33U16 { param([byte[]]$Bytes,[long]$Offset) if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'PE read outside file (U16).' }; return [BitConverter]::ToUInt16($Bytes,[int]$Offset) }
function Read-E33U32 { param([byte[]]$Bytes,[long]$Offset) if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'PE read outside file (U32).' }; return [BitConverter]::ToUInt32($Bytes,[int]$Offset) }
function Read-E33I32 { param([byte[]]$Bytes,[long]$Offset) if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'PE read outside file (I32).' }; return [BitConverter]::ToInt32($Bytes,[int]$Offset) }
function Read-E33U64 { param([byte[]]$Bytes,[long]$Offset) if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'PE read outside file (U64).' }; return [BitConverter]::ToUInt64($Bytes,[int]$Offset) }

function Get-E33PeHeader {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    if ($Bytes.Length -lt 256 -or (Read-E33U16 $Bytes 0) -ne 0x5A4D) { throw 'Missing or truncated MZ header.' }
    $peOffset = [long](Read-E33U32 $Bytes 0x3C)
    if (($peOffset + 24) -gt $Bytes.Length -or (Read-E33U32 $Bytes $peOffset) -ne 0x00004550) { throw 'Missing or truncated PE signature/header.' }
    $machine = Read-E33U16 $Bytes ($peOffset + 4)
    $sectionCount = Read-E33U16 $Bytes ($peOffset + 6)
    $optionalSize = Read-E33U16 $Bytes ($peOffset + 20)
    if ($sectionCount -lt 1 -or $sectionCount -gt 96) { throw 'PE section count is outside the accepted parser bound.' }
    $optionalOffset = $peOffset + 24
    if (($optionalOffset + $optionalSize) -gt $Bytes.Length) { throw 'Optional header exceeds file bounds.' }
    $magic = Read-E33U16 $Bytes $optionalOffset
    if ($magic -ne 0x20B) { throw 'Candidate must be PE32+.' }
    if ($optionalSize -lt 112) { throw 'PE32+ optional header is too short for NumberOfRvaAndSizes.' }
    $numberOfDirectories = Read-E33U32 $Bytes ($optionalOffset + 108)
    if ($numberOfDirectories -lt 13 -or $optionalSize -lt (112 + (13 * 8))) { throw 'PE32+ optional header does not contain Import and IAT directory entries.' }
    $sectionTable = $optionalOffset + $optionalSize
    if (($sectionTable + ([long]$sectionCount * 40)) -gt $Bytes.Length) { throw 'Section table exceeds file bounds.' }
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $at = $sectionTable + ([long]$i * 40)
        $nameBytes = New-Object byte[] 8
        [Array]::Copy($Bytes,[int]$at,$nameBytes,0,8)
        $sectionName = [Text.Encoding]::ASCII.GetString($nameBytes).TrimEnd([char]0)
        $virtualSize = [long](Read-E33U32 $Bytes ($at + 8))
        $virtualAddress = [long](Read-E33U32 $Bytes ($at + 12))
        $rawSize = [long](Read-E33U32 $Bytes ($at + 16))
        $rawPointer = [long](Read-E33U32 $Bytes ($at + 20))
        if ($rawSize -gt 0 -and ($rawPointer + $rawSize) -gt $Bytes.Length) { throw ('Section raw range exceeds file: '+$sectionName) }
        if (($virtualAddress + [Math]::Max($virtualSize,$rawSize)) -gt 0x100000000L) { throw ('Section RVA arithmetic overflows: '+$sectionName) }
        $sections.Add([pscustomobject]@{ name=$sectionName; virtual_size=$virtualSize; virtual_address=$virtualAddress; raw_size=$rawSize; raw_pointer=$rawPointer })
    }
    $idata = @($sections.ToArray() | Where-Object { $_.name -eq '.idata' })
    if ($idata.Count -ne 1) { throw 'Expected exactly one .idata section.' }
    $directoryOffset = $optionalOffset + 112
    return [pscustomobject]@{
        machine=$machine; section_count=$sectionCount; optional_magic=$magic
        optional_header_offset=$optionalOffset; optional_header_size=$optionalSize
        number_of_rva_and_sizes=$numberOfDirectories; sections=@($sections.ToArray())
        idata=$idata[0]
        import_rva=[long](Read-E33U32 $Bytes ($directoryOffset + 8))
        import_size=[long](Read-E33U32 $Bytes ($directoryOffset + 12))
        iat_rva=[long](Read-E33U32 $Bytes ($directoryOffset + (12 * 8)))
        iat_size=[long](Read-E33U32 $Bytes ($directoryOffset + (12 * 8) + 4))
    }
}
function Get-E33RvaFileOffset {
    param([byte[]]$Bytes,$Header,[long]$Rva,[long]$Length=1)
    if ($Rva -lt 0 -or $Length -lt 1 -or ($Rva + $Length) -gt 0x100000000L) { throw 'Invalid RVA range.' }
    $matches = @($Header.sections | Where-Object { $Rva -ge $_.virtual_address -and ($Rva + $Length) -le ($_.virtual_address + $_.raw_size) })
    if ($matches.Count -ne 1) { throw ('RVA range is not uniquely raw-section-backed: '+('0x{0:X}' -f $Rva)) }
    $section = $matches[0]
    $offset = $section.raw_pointer + ($Rva - $section.virtual_address)
    if ($offset -lt 0 -or ($offset + $Length) -gt $Bytes.Length) { throw 'RVA-to-file translation exceeds file bounds.' }
    return [pscustomobject]@{ offset=[long]$offset; section=$section.name }
}
function Read-E33AsciiZ {
    param([byte[]]$Bytes,$Header,[long]$Rva,[int]$Maximum=4096)
    if ($Rva -le 0) { throw 'Required PE ASCII string has a null RVA.' }
    $first = Get-E33RvaFileOffset -Bytes $Bytes -Header $Header -Rva $Rva -Length 1
    $builder = New-Object Text.StringBuilder
    $length = 0
    while ($length -lt $Maximum) {
        $mapped = Get-E33RvaFileOffset -Bytes $Bytes -Header $Header -Rva ($Rva + $length) -Length 1
        $value = [int]$Bytes[[int]$mapped.offset]
        if ($value -eq 0) {
            if ($length -eq 0) { throw 'PE ASCII string is empty.' }
            return [pscustomobject]@{ value=$builder.ToString(); length=($length + 1); section=$first.section }
        }
        if ($value -gt 0x7F -or $value -lt 0x20) { throw 'PE import string contains a non-printable or non-ASCII byte.' }
        [void]$builder.Append([char]$value)
        $length++
    }
    throw 'PE ASCII string did not terminate within the bounded scan.'
}

function Get-E33Fix1ExpectedImports {
    $groups = New-Object 'System.Collections.Generic.List[object]'
    $groups.Add([pscustomobject]@{ dll='KERNEL32.dll'; legacy=0x70; iat=0xB8; lookup=0x500; apis=[string[]]@('GetStdHandle','WriteFile','ExitProcess') })
    $groups.Add([pscustomobject]@{ dll='USER32.dll'; legacy=0x90; iat=0xD8; lookup=0x520; apis=[string[]]@('wsprintfA') })
    $groups.Add([pscustomobject]@{ dll='KERNEL32.dll'; legacy=0xA0; iat=0xE8; lookup=0x530; apis=[string[]]@('CreateFileA','GetFileSizeEx','ReadFile','CloseHandle','GetModuleHandleA','CreateThread','WaitForSingleObject','CreateMutexA','ReleaseMutex') })
    $groups.Add([pscustomobject]@{ dll='USER32.dll'; legacy=0xF0; iat=0x138; lookup=0x580; apis=[string[]]@('CreateWindowExA','ShowWindow','UpdateWindow','PeekMessageA','TranslateMessage','DispatchMessageA','DestroyWindow') })
    $groups.Add([pscustomobject]@{ dll='D3D11.dll'; legacy=0x130; iat=0x178; lookup=0x5C0; apis=[string[]]@('D3D11CreateDeviceAndSwapChain') })
    $groups.Add([pscustomobject]@{ dll='DXGI.dll'; legacy=0x140; iat=0x188; lookup=0x5D0; apis=[string[]]@('CreateDXGIFactory') })
    $groups.Add([pscustomobject]@{ dll='KERNEL32.dll'; legacy=0x150; iat=0x198; lookup=0x5E0; apis=[string[]]@('QueryPerformanceCounter','QueryPerformanceFrequency') })
    $groups.Add([pscustomobject]@{ dll='USER32.dll'; legacy=0x168; iat=0x1B0; lookup=0x600; apis=[string[]]@('IsWindow') })
    return ,@($groups.ToArray())
}
function Get-H4M1M6Fix1CallsiteMap {
    $groups = Get-E33Fix1ExpectedImports
    $slots = @{}
    $reverse = @{}
    for ($groupIndex = 0; $groupIndex -lt $groups.Count; $groupIndex++) {
        $group = $groups[$groupIndex]
        for ($i = 0; $i -lt $group.apis.Count; $i++) {
            $newOffset = [int]$group.iat + ($i * 8)
            $oldOffset = [int]$group.legacy + ($i * 8)
            if ($slots.ContainsKey([string]$newOffset) -or $reverse.ContainsKey([string]$oldOffset)) { throw 'Fix1 IAT mapping is not one-to-one.' }
            $record = [pscustomobject]@{ new_iat_offset=$newOffset; legacy_iat_offset=$oldOffset; dll=$group.dll; api=$group.apis[$i]; import_group_index=$groupIndex }
            $slots[[string]$newOffset] = $record
            $reverse[[string]$oldOffset] = $record
        }
    }
    if ($slots.Count -ne 25 -or $reverse.Count -ne 25) { throw 'Fix1 must expose exactly 25 unique old-to-new import-slot mappings.' }
    return [pscustomobject]@{ slots_by_new_offset=$slots; slots_by_legacy_offset=$reverse; count=$slots.Count }
}

function Get-E33CandidateImportAudit {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[Parameter(Mandatory=$true)][string]$RelativePath)
    $header = Get-E33PeHeader -Bytes $Bytes
    if ($header.machine -ne 0x8664) { throw 'Candidate image machine is not AMD64.' }
    $idataRva = [long]$header.idata.virtual_address
    if ($header.import_rva -ne $idataRva -or $header.import_size -ne 180) { throw 'Import directory must contain eight descriptors plus its 20-byte null descriptor.' }
    if ($header.iat_rva -ne ($idataRva + 0xB8) -or $header.iat_size -ne 0x108) { throw 'IAT data-directory extent differs from the allocator contract.' }
    if (($header.iat_rva % 8) -ne 0) { throw 'IAT directory is not eight-byte aligned.' }
    $descriptorMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $header.import_rva -Length $header.import_size
    if ($descriptorMap.section -ne '.idata') { throw 'Import descriptors are not in .idata.' }
    $descriptorRanges = New-Object 'System.Collections.Generic.List[object]'
    $storageRanges = New-Object 'System.Collections.Generic.List[object]'
    $storageRanges.Add([pscustomobject]@{ kind='import-descriptors-and-terminator'; start=$header.import_rva; end=($header.import_rva + $header.import_size) })
    $groups = Get-E33Fix1ExpectedImports
    $symbolSlots = @{}
    $allImports = New-Object 'System.Collections.Generic.List[object]'
    $expectedIatCursor = $header.iat_rva
    $lookupRanges = New-Object 'System.Collections.Generic.List[object]'
    $iatRanges = New-Object 'System.Collections.Generic.List[object]'
    $dllRangesByStart = @{}
    $hintRanges = New-Object 'System.Collections.Generic.List[object]'
    for ($index = 0; $index -lt 8; $index++) {
        $descriptorRva = $header.import_rva + ($index * 20)
        $at = (Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $descriptorRva -Length 20).offset
        $oft = [long](Read-E33U32 $Bytes $at)
        $timestamp = [long](Read-E33U32 $Bytes ($at + 4))
        $forwarder = [long](Read-E33U32 $Bytes ($at + 8))
        $nameRva = [long](Read-E33U32 $Bytes ($at + 12))
        $firstThunk = [long](Read-E33U32 $Bytes ($at + 16))
        if ($oft -eq 0 -or $nameRva -eq 0 -or $firstThunk -eq 0) { throw ('Import descriptor '+$index+' has a null required field.') }
        if ($timestamp -ne 0 -or $forwarder -ne 0) { throw ('Import descriptor '+$index+' has unexpected binding metadata.') }
        if (($oft % 8) -ne 0 -or ($firstThunk % 8) -ne 0) { throw ('Import descriptor '+$index+' has an unaligned thunk RVA.') }
        if ($firstThunk -ne ($idataRva + [long]$groups[$index].iat) -or $oft -ne ($idataRva + [long]$groups[$index].lookup)) { throw ('Import descriptor '+$index+' does not reference its expected lookup/IAT allocation.') }
        if ($firstThunk -ne $expectedIatCursor) { throw 'IAT arrays are not contiguous and ordered in the data-directory span.' }
        $dll = Read-E33AsciiZ -Bytes $Bytes -Header $header -Rva $nameRva
        if ($dll.value -cne $groups[$index].dll) { throw ('Import descriptor '+$index+' DLL identity differs from the reviewed symbol map.') }
        $dllRangesByStart[[string]$nameRva] = [pscustomobject]@{ kind='dll-name'; start=$nameRva; end=($nameRva + $dll.length); value=$dll.value }
        $apiNames = New-Object 'System.Collections.Generic.List[string]'
        $apiCount = $groups[$index].apis.Count
        $lookupLength = [long](($apiCount + 1) * 8)
        $iatLength = $lookupLength
        $lookupMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $oft -Length $lookupLength
        $iatMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $firstThunk -Length $iatLength
        if ($lookupMap.section -ne '.idata' -or $iatMap.section -ne '.idata') { throw 'Lookup or IAT table is not backed by .idata.' }
        for ($apiIndex = 0; $apiIndex -lt $apiCount; $apiIndex++) {
            $lookupValue = [long](Read-E33U64 $Bytes ($lookupMap.offset + ($apiIndex * 8)))
            $iatValue = [long](Read-E33U64 $Bytes ($iatMap.offset + ($apiIndex * 8)))
            if ($lookupValue -le 0 -or $lookupValue -ne $iatValue -or $lookupValue -gt 0x7FFFFFFF) { throw ('Lookup and IAT thunk values differ or are not valid PE32+ name RVAs for '+$dll.value+'.') }
            $hintNameRva = $lookupValue
            if (($hintNameRva % 2) -ne 0) { throw 'PE import-by-name record is not word-aligned.' }
            $hintNameMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $hintNameRva -Length 3
            if ($hintNameMap.section -ne '.idata') { throw 'Import-by-name record is not backed by .idata.' }
            $hint = [int](Read-E33U16 $Bytes $hintNameMap.offset)
            $name = Read-E33AsciiZ -Bytes $Bytes -Header $header -Rva ($hintNameRva + 2)
            $apiName = $name.value
            $hintRanges.Add([pscustomobject]@{ kind='hint-name'; start=$hintNameRva; end=($hintNameRva + 2 + $name.length); api=$apiName; hint=$hint })
            if ($apiName -cne $groups[$index].apis[$apiIndex]) { throw ('Import symbol identity mismatch at '+$dll.value+'!'+$groups[$index].apis[$apiIndex]+'.') }
            $apiNames.Add($apiName)
            $slotRva = $firstThunk + ($apiIndex * 8)
            $legacyRva = $idataRva + [long]$groups[$index].legacy + ($apiIndex * 8)
            if ($symbolSlots.ContainsKey([string]$slotRva)) { throw 'Two import symbols alias the same IAT slot.' }
            $slot = [pscustomobject]@{
                iat_rva=$slotRva; iat_offset=($groups[$index].iat + ($apiIndex * 8))
                legacy_iat_rva=$legacyRva; legacy_iat_offset=($groups[$index].legacy + ($apiIndex * 8))
                dll=$dll.value; api=$apiName; descriptor_index=$index; api_index=$apiIndex
                lookup_thunk_value=('0x{0:X16}' -f $lookupValue); hint=$hint; hint_name_rva=$hintNameRva
            }
            $symbolSlots[[string]$slotRva] = $slot
            $allImports.Add($slot)
        }
        if ((Read-E33U64 $Bytes ($lookupMap.offset + ($apiCount * 8))) -ne 0 -or
            (Read-E33U64 $Bytes ($iatMap.offset + ($apiCount * 8))) -ne 0) { throw ('Missing null thunk terminator for '+$dll.value+'.') }
        $lookupRanges.Add([pscustomobject]@{ kind='lookup-table'; start=$oft; end=($oft + $lookupLength); dll=$dll.value })
        $iatRanges.Add([pscustomobject]@{ kind='iat-table'; start=$firstThunk; end=($firstThunk + $iatLength); dll=$dll.value })
        $expectedIatCursor += $iatLength
        $descriptorRanges.Add([pscustomobject]@{
            index=$index; rva=$descriptorRva; original_first_thunk=$oft; timestamp=$timestamp
            forwarder_chain=$forwarder; name_rva=$nameRva; dll_name=$dll.value
            first_thunk=$firstThunk; api_count=$apiCount; apis=@($apiNames.ToArray())
            lookup_terminator_zero=$true; iat_terminator_zero=$true
        })
    }
    $terminatorRva = $header.import_rva + 160
    $terminatorMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $terminatorRva -Length 20
    $terminatorAllZero = $true
    for ($i = 0; $i -lt 20; $i++) { if ($Bytes[[int]$terminatorMap.offset + $i] -ne 0) { $terminatorAllZero = $false } }
    if (-not $terminatorAllZero) { throw 'Import directory is missing its complete 20-byte all-zero descriptor terminator.' }
    if ($expectedIatCursor -ne ($header.iat_rva + $header.iat_size)) { throw 'IAT directory does not exactly cover every contiguous IAT table and null thunk.' }
    $iatDirectoryMap = Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $header.iat_rva -Length $header.iat_size
    if ($iatDirectoryMap.section -ne '.idata') { throw 'IAT data directory is not .idata-backed.' }
    $storageRanges.Add([pscustomobject]@{ kind='IAT-directory-aggregate'; start=$header.iat_rva; end=($header.iat_rva + $header.iat_size) })
    foreach ($range in $lookupRanges) { $storageRanges.Add($range) }
    foreach ($range in $hintRanges) { $storageRanges.Add($range) }
    foreach ($startKey in $dllRangesByStart.Keys) { $storageRanges.Add($dllRangesByStart[$startKey]) }
    for ($i = 0; $i -lt $storageRanges.Count; $i++) {
        for ($j = $i + 1; $j -lt $storageRanges.Count; $j++) {
            $a = $storageRanges[$i]; $b = $storageRanges[$j]
            if ($a.start -lt $b.end -and $b.start -lt $a.end) { throw ('PE import storage ranges overlap: '+$a.kind+' and '+$b.kind+'.') }
        }
    }
    if ($iatRanges.Count -ne 8 -or $lookupRanges.Count -ne 8 -or $allImports.Count -ne 25) { throw 'Expected eight lookup tables, eight IAT tables and 25 import slots.' }
    return [pscustomobject]@{
        path=$RelativePath; bytes=$Bytes.Length; sha256=(Get-E33HashBytes -Bytes $Bytes)
        machine=('0x{0:X4}' -f $header.machine); optional_header=('0x{0:X4}' -f $header.optional_magic)
        idata_rva=('0x{0:X8}' -f $idataRva); idata_raw_size=$header.idata.raw_size
        import_directory=[pscustomobject]@{ rva=('0x{0:X8}' -f $header.import_rva); size=$header.import_size; descriptors=8; terminator_rva=('0x{0:X8}' -f $terminatorRva); terminator_all_zero=$terminatorAllZero }
        iat_directory=[pscustomobject]@{ rva=('0x{0:X8}' -f $header.iat_rva); size=$header.iat_size; end_rva=('0x{0:X8}' -f ($header.iat_rva + $header.iat_size)); tables=8; slots=25 }
        descriptors=@($descriptorRanges.ToArray()); import_symbols=@($allImports.ToArray())
        lookup_ranges=@($lookupRanges.ToArray()); iat_ranges=@($iatRanges.ToArray())
        storage_range_count=$storageRanges.Count; storage_ranges_pairwise_disjoint=$true
        symbol_slots=$symbolSlots; section=$header.idata
    }
}

function Get-E33OriginalRootCauseAudit {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[Parameter(Mandatory=$true)][string]$ExpectedSha256)
    $hash = Get-E33HashBytes -Bytes $Bytes
    if ($hash -cne $ExpectedSha256) { throw 'Rejected original PE SHA-256 does not match the preserved forensic pin.' }
    $header = Get-E33PeHeader -Bytes $Bytes
    if ($header.machine -ne 0x8664 -or $header.import_rva -ne 0x3000 -or $header.import_size -ne 0xB4 -or $header.iat_rva -ne 0x3070 -or $header.iat_size -ne 0x108) {
        throw 'Rejected image headers differ from the preserved import/IAT forensic evidence.'
    }
    $intersectionStart = [Math]::Max($header.import_rva,$header.iat_rva)
    $intersectionEnd = [Math]::Min(($header.import_rva + $header.import_size),($header.iat_rva + $header.iat_size))
    $intersection = [long]($intersectionEnd - $intersectionStart)
    $thirdOffset = (Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva ($header.import_rva + 40) -Length 20).offset
    $thirdFirstThunk = [long](Read-E33U32 $Bytes ($thirdOffset + 16))
    $terminatorRva = $header.import_rva + 160
    $terminatorOffset = (Get-E33RvaFileOffset -Bytes $Bytes -Header $header -Rva $terminatorRva -Length 20).offset
    $fields = @(
        (Read-E33U32 $Bytes $terminatorOffset),(Read-E33U32 $Bytes ($terminatorOffset + 4)),
        (Read-E33U32 $Bytes ($terminatorOffset + 8)),(Read-E33U32 $Bytes ($terminatorOffset + 12)),
        (Read-E33U32 $Bytes ($terminatorOffset + 16))
    )
    $raw = ([BitConverter]::ToString($Bytes,[int]$terminatorOffset,20)).Replace('-','').ToLowerInvariant()
    $allZero = (($fields | Where-Object { $_ -ne 0 }).Count -eq 0)
    if ($intersection -ne 68 -or $thirdFirstThunk -ne $terminatorRva -or $allZero -or
        $raw -cne 'b632000000000000c432000000000000d4320000' -or $fields[3] -ne 0 -or $fields[4] -eq 0) {
        throw 'Original import/IAT overlap did not reproduce the independently pinned descriptor-terminator collision.'
    }
    return [pscustomobject]@{
        rejected_pe_sha256=$hash; bytes=$Bytes.Length; machine='AMD64'; optional_header='PE32+'
        import_directory=[pscustomobject]@{ rva='0x00003000'; size=180; end_rva='0x000030B4' }
        iat_directory=[pscustomobject]@{ rva='0x00003070'; size=264; end_rva='0x00003178' }
        intersection=[pscustomobject]@{ start_rva=('0x{0:X8}' -f $intersectionStart); end_rva_exclusive=('0x{0:X8}' -f $intersectionEnd); bytes=$intersection }
        colliding_descriptor=[pscustomobject]@{ index=2; first_thunk_rva=('0x{0:X8}' -f $thirdFirstThunk); terminator_slot_index=8; terminator_slot_rva=('0x{0:X8}' -f $terminatorRva); exact_alias=($thirdFirstThunk -eq $terminatorRva) }
        invalid_terminator=[pscustomobject]@{ raw_hex=$raw; fields=[ordered]@{
            OriginalFirstThunk=('0x{0:X8}' -f $fields[0]); TimeDateStamp=('0x{0:X8}' -f $fields[1])
            ForwarderChain=('0x{0:X8}' -f $fields[2]); Name=('0x{0:X8}' -f $fields[3]); FirstThunk=('0x{0:X8}' -f $fields[4])
        }; all_zero=$allZero }
        result='ROOT_CAUSE_INDEPENDENTLY_RECONFIRMED'
    }
}
function Get-E33DirectIatCallsiteAudit {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,$ImportAudit)
    $header = Get-E33PeHeader -Bytes $Bytes
    $textSections = @($header.sections | Where-Object { $_.name -eq '.text' })
    if ($textSections.Count -ne 1) { throw 'Expected exactly one .text section for call-site analysis.' }
    $text = $textSections[0]
    if ($text.raw_size -lt 6) { throw '.text section is too small for a direct IAT call.' }
    $callSites = New-Object 'System.Collections.Generic.List[object]'
    $unmapped = New-Object 'System.Collections.Generic.List[object]'
    $last = [long]($text.raw_pointer + $text.raw_size - 6)
    for ($offset = [long]$text.raw_pointer; $offset -le $last; $offset++) {
        if ($Bytes[[int]$offset] -eq 0xFF -and $Bytes[[int]($offset + 1)] -eq 0x15) {
            $instructionRva = [long]$text.virtual_address + ($offset - $text.raw_pointer)
            $displacement = [long](Read-E33I32 $Bytes ($offset + 2))
            $nextRva = $instructionRva + 6
            $targetRva = $nextRva + $displacement
            $slot = $null
            if ($ImportAudit.symbol_slots.ContainsKey([string]$targetRva)) { $slot = $ImportAudit.symbol_slots[[string]$targetRva] }
            $record = [pscustomobject]@{
                instruction_rva=('0x{0:X8}' -f $instructionRva); file_offset=('0x{0:X8}' -f $offset)
                instruction_bytes=([BitConverter]::ToString($Bytes,[int]$offset,6)).Replace('-','').ToLowerInvariant()
                opcode='FF15'; displacement=$displacement; next_instruction_rva=('0x{0:X8}' -f $nextRva)
                resolved_target_rva=('0x{0:X8}' -f $targetRva); target_is_iat_slot=($null -ne $slot)
                dll=$(if ($null -ne $slot) { $slot.dll } else { $null })
                api=$(if ($null -ne $slot) { $slot.api } else { $null })
                new_iat_slot_rva=$(if ($null -ne $slot) { ('0x{0:X8}' -f $slot.iat_rva) } else { $null })
                legacy_iat_slot_rva=$(if ($null -ne $slot) { ('0x{0:X8}' -f $slot.legacy_iat_rva) } else { $null })
                import_descriptor_index=$(if ($null -ne $slot) { $slot.descriptor_index } else { $null })
                import_api_index=$(if ($null -ne $slot) { $slot.api_index } else { $null })
            }
            $callSites.Add($record)
            if ($null -eq $slot) { $unmapped.Add($record) }
        }
    }
    if ($unmapped.Count -gt 0) { throw ('Direct IAT call-site audit found '+$unmapped.Count+' unmapped target(s).') }
    return [pscustomobject]@{
        discovered=$callSites.Count; mapped=$callSites.Count; independently_verified=$callSites.Count
        rejected=$unmapped.Count; unaccounted_for=$unmapped.Count
        one_to_one_slot_map_entries=$ImportAudit.symbol_slots.Count; callsites=@($callSites.ToArray())
    }
}
Export-ModuleMember -Function Get-E33HashBytes,Read-E33U16,Read-E33U32,Get-E33PeHeader,Get-H4M1M6Fix1CallsiteMap,Get-E33CandidateImportAudit,Get-E33OriginalRootCauseAudit,Get-E33DirectIatCallsiteAudit
