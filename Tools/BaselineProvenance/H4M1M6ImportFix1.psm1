Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-H4M1M6ImportFix1Layout {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][int[]]$LegacyIatOffsets,
        [Parameter(Mandatory=$true)][int[]]$ApiCounts,
        [int]$DescriptorCount = 8,
        [int]$IatAlignment = 8,
        [int]$IdataCapacity = 0x800
    )
    if ($LegacyIatOffsets.Count -eq 0 -or $LegacyIatOffsets.Count -ne $ApiCounts.Count) {
        throw 'Fix1 import-layout input cardinality is invalid.'
    }
    if ($DescriptorCount -ne $LegacyIatOffsets.Count) { throw 'Fix1 descriptor count must match the import-set count.' }
    if ($IatAlignment -ne 8) { throw 'AMD64 IAT alignment must be exactly eight bytes.' }
    if ($IdataCapacity -le 0) { throw 'Fix1 .idata capacity must be positive.' }

    $descriptorBytes = [int](($DescriptorCount + 1) * 20)
    $cursor = [int]([Math]::Ceiling($descriptorBytes / [double]$IatAlignment) * $IatAlignment)
    $iatStart = $cursor
    $map = @{}
    $sets = New-Object 'System.Collections.Generic.List[object]'
    $legacySeen = New-Object 'System.Collections.Generic.HashSet[int]'
    for ($i = 0; $i -lt $ApiCounts.Count; $i++) {
        $count = [int]$ApiCounts[$i]
        $legacy = [int]$LegacyIatOffsets[$i]
        if ($count -lt 1 -or $count -gt 4096) { throw ('Invalid API count for import set '+$i+'.') }
        if ($legacy -lt 0 -or $legacy -gt ($IdataCapacity - 8)) { throw ('Legacy IAT base is outside the bounded .idata section for import set '+$i+'.') }
        if (($legacy % 8) -ne 0 -or -not $legacySeen.Add($legacy)) { throw ('Legacy IAT base is duplicate or misaligned for import set '+$i+'.') }
        $newStart = $cursor
        for ($apiIndex = 0; $apiIndex -lt $count; $apiIndex++) {
            $oldSlot = $legacy + ($apiIndex * 8)
            $newSlot = $newStart + ($apiIndex * 8)
            if ($map.ContainsKey($oldSlot)) { throw ('Duplicate legacy IAT slot: '+$oldSlot) }
            $map[$oldSlot] = $newSlot
        }
        $allocationBytes = ($count + 1) * 8
        $sets.Add([pscustomobject]@{
            index=$i
            legacy_iat_offset=$legacy
            iat_offset=$newStart
            api_count=$count
            allocation_bytes=$allocationBytes
            terminator_offset=($newStart + ($count * 8))
            end_offset=($newStart + $allocationBytes)
        })
        $cursor += $allocationBytes
    }
    if ($iatStart -lt $descriptorBytes) { throw 'Fix1 IAT begins before the complete descriptor array and null terminator.' }
    if ($cursor -gt $IdataCapacity) { throw 'Fix1 IAT allocation exceeds the .idata capacity.' }
    if (($iatStart % 8) -ne 0 -or (($cursor - $iatStart) % 8) -ne 0) { throw 'Fix1 IAT directory is not eight-byte aligned.' }

    for ($i = 0; $i -lt $sets.Count; $i++) {
        for ($j = $i + 1; $j -lt $sets.Count; $j++) {
            if ($sets[$i].iat_offset -lt $sets[$j].end_offset -and $sets[$j].iat_offset -lt $sets[$i].end_offset) {
                throw ('Fix1 IAT allocations overlap: '+$i+' and '+$j)
            }
        }
    }
    return [pscustomobject]@{
        descriptor_count=$DescriptorCount
        descriptor_bytes=$descriptorBytes
        descriptor_terminator_offset=($DescriptorCount * 20)
        iat_directory_offset=$iatStart
        iat_directory_size=($cursor - $iatStart)
        iat_directory_end=$cursor
        legacy_to_new_offset_map=$map
        sets=@($sets.ToArray())
    }
}

function Convert-H4M1M6ImportFix1Source {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$SourceText,
        [Parameter(Mandatory=$true)][string]$ExpectedOriginalSha256
    )
    $encoding = [System.Text.UTF8Encoding]::new($false,$true)
    $originalBytes = $encoding.GetBytes($SourceText)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $observedHash = ([BitConverter]::ToString($sha.ComputeHash($originalBytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
    if ($observedHash -cne $ExpectedOriginalSha256.ToLowerInvariant()) {
        throw ('Fix1 refuses an unpinned compiler source. Expected '+$ExpectedOriginalSha256+', observed '+$observedHash+'.')
    }

    $newline = if ($SourceText.Contains("`r`n")) { "`r`n" } else { "`n" }
    $importPattern = [regex]::new('(?ms)^\$importSets\s*=\s*@\(\r?\n.*?^\)')
    $importMatches = $importPattern.Matches($SourceText)
    if ($importMatches.Count -ne 1) { throw 'Fix1 expected exactly one original importSets block.' }
    $oldImportBlock = $importMatches[0].Value
    $expectedDescriptors = @(0x00,0x14,0x28,0x3C,0x50,0x64,0x78,0x8C)
    $expectedLookups = @(0x500,0x520,0x530,0x580,0x5C0,0x5D0,0x5E0,0x600)
    $expectedLegacyIat = @(0x70,0x90,0xA0,0xF0,0x130,0x140,0x150,0x168)
    $expectedCounts = @(3,1,9,7,1,1,2,1)
    $computedLayout = Get-H4M1M6ImportFix1Layout -LegacyIatOffsets $expectedLegacyIat -ApiCounts $expectedCounts
    if ($computedLayout.descriptor_bytes -ne 0xB4 -or $computedLayout.iat_directory_offset -ne 0xB8 -or
        $computedLayout.iat_directory_size -ne 0x108 -or $computedLayout.iat_directory_end -ne 0x1C0) {
        throw 'Fix1 computed import storage layout differs from its reviewed PE layout contract.'
    }
    $rowPattern = [regex]::new('^\s*\[pscustomobject\]@\{\s*Descriptor\s*=\s*0x([0-9A-Fa-f]+);\s*Lookup\s*=\s*0x([0-9A-Fa-f]+);\s*Iat\s*=\s*0x([0-9A-Fa-f]+);\s*Dll\s*=\s*\x27[^\x27]+\x27;\s*Names\s*=\s*@\((.*)\)\s*\},?$')
    $rows = New-Object 'System.Collections.Generic.List[object]'
    foreach ($sourceLine in [regex]::Split($oldImportBlock,'\r?\n')) {
        if ($sourceLine -match '^\s*\[pscustomobject\]@\{') {
            $rowMatch = $rowPattern.Match($sourceLine)
            if (-not $rowMatch.Success) { throw ('Fix1 import-set row syntax differs from the reviewed archive: '+$sourceLine) }
            $rows.Add($rowMatch)
        }
    }
    if ($rows.Count -ne 8) { throw ('Fix1 expected exactly eight frozen import-set declarations, observed '+$rows.Count+'.') }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ([Convert]::ToInt32($rows[$i].Groups[1].Value,16) -ne $expectedDescriptors[$i] -or
            [Convert]::ToInt32($rows[$i].Groups[2].Value,16) -ne $expectedLookups[$i] -or
            [Convert]::ToInt32($rows[$i].Groups[3].Value,16) -ne $expectedLegacyIat[$i]) {
            throw ('Fix1 import-set source layout changed at row '+$i+'.')
        }
        $nameMatches = [regex]::Matches($rows[$i].Groups[4].Value, '\x27[^\x27]+\x27')
        if ($nameMatches.Count -ne $expectedCounts[$i]) { throw ('Fix1 API count changed at import-set row '+$i+'.') }
    }

    $iatPropertyPattern = [regex]::new('\bIat = (0x[0-9A-Fa-f]+); Dll =')
    if ($iatPropertyPattern.Matches($oldImportBlock).Count -ne 8) { throw 'Fix1 did not find exactly eight legacy IAT bases.' }
    $newImportBlock = $iatPropertyPattern.Replace($oldImportBlock, [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        return ('LegacyIat = '+$m.Groups[1].Value+'; Iat = 0; Dll =')
    })
    
    $allocator = @'
# H.4.0-E.3.2 Fix1: build one canonical descriptor/IAT allocation map before applying IAT fixups.
$descriptorDirectorySize = [int](($importSets.Count + 1) * 20)
if ($descriptorDirectorySize -ne (($importSets.Count * 20) + 20)) { throw 'Import descriptor terminator reservation is inconsistent.' }
$script:IatOffsetRemap = @{}
$iatCursor = [int]([Math]::Ceiling($descriptorDirectorySize / 8.0) * 8)
$iatDirectoryOffset = $iatCursor
foreach ($set in $importSets) {
    $set.Iat = $iatCursor
    if (($set.Iat % 8) -ne 0) { throw 'Generated IAT base is not eight-byte aligned.' }
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $legacySlot = [int]$set.LegacyIat + ($apiIndex * 8)
        $newSlot = [int]$set.Iat + ($apiIndex * 8)
        if ($script:IatOffsetRemap.ContainsKey($legacySlot)) { throw ('Duplicate legacy IAT fixup slot: '+$legacySlot) }
        $script:IatOffsetRemap[$legacySlot] = $newSlot
    }
    $iatCursor += (($set.Names.Count + 1) * 8)
}
$iatDirectorySize = [int]($iatCursor - $iatDirectoryOffset)
if ($iatDirectoryOffset -lt $descriptorDirectorySize) { throw 'IAT directory begins inside the descriptor array or its null terminator.' }
if ($iatDirectorySize -le 0 -or ($iatDirectoryOffset + $iatDirectorySize) -gt 0x250) { throw 'IAT directory overlaps the reserved DLL-name region or exceeds its bound.' }
if (($iatDirectoryOffset % 8) -ne 0 -or ($iatDirectorySize % 8) -ne 0) { throw 'IAT data directory alignment is invalid.' }
foreach ($fixup in @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' })) {
    if (-not $script:IatOffsetRemap.ContainsKey([int]$fixup.TargetOffset)) {
        throw ('Generated code references an unknown legacy IAT slot: '+[string]$fixup.TargetOffset)
    }
}
'@
    $allocator = $allocator.Replace("`n",$newline)
    $newImportBlock = $newImportBlock.Replace("`n",$newline)

    $withoutImportBlock = $SourceText.Remove($importMatches[0].Index,$importMatches[0].Length)
    $fixupMarker = '# Patch RIP-relative data references, IAT calls, conditional branches, and internal rel32 calls.'
    if ([regex]::Matches($withoutImportBlock,[regex]::Escape($fixupMarker)).Count -ne 1) { throw 'Fix1 expected exactly one code-fixup insertion point.' }
    $insertion = $newImportBlock + $newline + $allocator + $newline + $fixupMarker
    $patched = $withoutImportBlock.Replace($fixupMarker,$insertion)

    $oldFixup = 'elseif ($fixup.Kind -eq ''Iat'') { $targetRva = [long]$idataRva + [long]$fixup.TargetOffset }'
    $newFixup = @'
elseif ($fixup.Kind -eq 'Iat') {
        $legacyOffset = [int]$fixup.TargetOffset
        if (-not $script:IatOffsetRemap.ContainsKey($legacyOffset)) { throw ('Unmapped IAT fixup offset: '+$legacyOffset) }
        $targetRva = [long]$idataRva + [long]$script:IatOffsetRemap[$legacyOffset]
    }
'@
    $newFixup = $newFixup.Replace("`n",$newline).TrimEnd()
    if ([regex]::Matches($patched,[regex]::Escape($oldFixup)).Count -ne 1) { throw 'Fix1 expected exactly one original IAT fixup lowering expression.' }
    $patched = $patched.Replace($oldFixup,$newFixup)

    $oldImportDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 120) -Value $idataRva; Set-U32 -Buffer $image -Offset ($opt + 124) -Value 0xB4'
    $newImportDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 120) -Value $idataRva; Set-U32 -Buffer $image -Offset ($opt + 124) -Value ([UInt32]$descriptorDirectorySize)'
    if ([regex]::Matches($patched,[regex]::Escape($oldImportDirectory)).Count -ne 1) { throw 'Fix1 expected exactly one original import-directory size write.' }
    $patched = $patched.Replace($oldImportDirectory,$newImportDirectory)

    $oldIatDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x108'
    $newIatDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + [long]$iatDirectoryOffset)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value ([UInt32]$iatDirectorySize)'
    if ([regex]::Matches($patched,[regex]::Escape($oldIatDirectory)).Count -ne 1) { throw 'Fix1 expected exactly one original IAT-directory write.' }
    $patched = $patched.Replace($oldIatDirectory,$newIatDirectory)

    $oldStdLibPattern = [regex]::new('(?ms)^\$script:StdLibIatOffsets = @\{\r?\n.*?^\}\r?\n')
    $stdLibMatches = $oldStdLibPattern.Matches($patched)
    if ($stdLibMatches.Count -ne 1) { throw 'Fix1 expected exactly one original standard-library IAT offset table.' }
    $newStdLib = @'
$script:StdLibIatOffsets = @{}
foreach ($set in $importSets) {
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $apiName = [string]$set.Names[$apiIndex]
        $script:StdLibIatOffsets[$apiName] = [UInt32]([int]$set.Iat + ($apiIndex * 8))
    }
}
'@
    $newStdLib = $newStdLib.Replace("`n",$newline) + $newline
    $patched = $patched.Remove($stdLibMatches[0].Index,$stdLibMatches[0].Length).Insert($stdLibMatches[0].Index,$newStdLib)

    $layoutValidator = @'
# Fail closed if any generated import storage range overlaps another range.
$lookupRanges = New-Object 'System.Collections.Generic.List[object]'
$descriptorRange = [pscustomobject]@{ name='import-descriptors-plus-null'; start=0; end=$descriptorDirectorySize }
$dllNameRange = [pscustomobject]@{ name='dll-names'; start=0x250; end=0x27B }
$apiNameRange = [pscustomobject]@{ name='import-by-name'; start=0x280; end=$nameCursor }
$iatExpectedCursor = $iatDirectoryOffset
for ($setIndex = 0; $setIndex -lt $importSets.Count; $setIndex++) {
    $set = $importSets[$setIndex]
    if ($set.Descriptor -ne ($setIndex * 20)) { throw 'Import descriptor records are not contiguous and ordered.' }
    if ($set.Iat -ne $iatExpectedCursor) { throw 'IAT arrays are not packed contiguously after their null terminators.' }
    $lookupEnd = [int]$set.Lookup + (($set.Names.Count + 1) * 8)
    $iatEnd = [int]$set.Iat + (($set.Names.Count + 1) * 8)
    $iatExpectedCursor = $iatEnd
    $lookupRanges.Add([pscustomobject]@{ name=('lookup-'+$set.Dll+'-'+$set.Descriptor); start=[int]$set.Lookup; end=$lookupEnd })
    if ($lookupEnd -gt $idata.Length -or $iatEnd -gt $idata.Length) { throw 'Import thunk allocation exceeds .idata.' }
    if (($set.Lookup % 8) -ne 0 -or ($set.Iat % 8) -ne 0) { throw 'Import lookup/IAT table alignment is invalid.' }
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $lookupValue = [BitConverter]::ToUInt64($idata,[int]$set.Lookup + ($apiIndex * 8))
        $iatValue = [BitConverter]::ToUInt64($idata,[int]$set.Iat + ($apiIndex * 8))
        if ($lookupValue -eq 0 -or $lookupValue -ne $iatValue) { throw 'Lookup/IAT thunk values do not match or contain an early terminator.' }
    }
    for ($byteIndex = 0; $byteIndex -lt 8; $byteIndex++) {
        if ($idata[[int]$set.Lookup + ($set.Names.Count * 8) + $byteIndex] -ne 0) { throw 'Import lookup table is missing its zero terminator.' }
        if ($idata[[int]$set.Iat + ($set.Names.Count * 8) + $byteIndex] -ne 0) { throw 'Import address table is missing its zero terminator.' }
    }
    $descriptorLookup = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor)
    $descriptorTimestamp = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 4)
    $descriptorForwarder = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 8)
    $descriptorName = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 12)
    $descriptorFirstThunk = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 16)
    switch ($set.Dll) {
        'KERNEL32.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x250) }
        'USER32.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x25D) }
        'D3D11.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x268) }
        'DXGI.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x272) }
        default { throw ('Unsupported DLL in Fix1 import map: '+$set.Dll) }
    }
    if ($descriptorLookup -ne ([UInt32]([long]$idataRva + [long]$set.Lookup)) -or
        $descriptorTimestamp -ne 0 -or $descriptorForwarder -ne 0 -or
        $descriptorName -ne $expectedDllNameRva -or
        $descriptorFirstThunk -ne ([UInt32]([long]$idataRva + [long]$set.Iat))) {
        throw 'Generated import descriptor does not exactly match its allocated lookup table, DLL name and IAT.'
    }
}
if ($iatExpectedCursor -ne ($iatDirectoryOffset + $iatDirectorySize)) { throw 'IAT directory extent does not exactly cover its generated arrays and terminators.' }
$terminatorOffset = $importSets.Count * 20
for ($byteIndex = 0; $byteIndex -lt 20; $byteIndex++) {
    if ($idata[$terminatorOffset + $byteIndex] -ne 0) { throw 'Import descriptor array is missing its complete all-zero null terminator.' }
}
$allRanges = New-Object 'System.Collections.Generic.List[object]'
$allRanges.Add($descriptorRange); $allRanges.Add([pscustomobject]@{ name='IAT-directory'; start=$iatDirectoryOffset; end=($iatDirectoryOffset + $iatDirectorySize) })
$allRanges.Add($dllNameRange); $allRanges.Add($apiNameRange)
foreach ($range in $lookupRanges) { $allRanges.Add($range) }
for ($i = 0; $i -lt $allRanges.Count; $i++) {
    if ($allRanges[$i].start -lt 0 -or $allRanges[$i].end -gt $idata.Length -or $allRanges[$i].end -lt $allRanges[$i].start) { throw ('Import storage range is invalid: '+$allRanges[$i].name) }
    for ($j = $i + 1; $j -lt $allRanges.Count; $j++) {
        if ($allRanges[$i].start -lt $allRanges[$j].end -and $allRanges[$j].start -lt $allRanges[$i].end) {
            throw ('Import storage ranges overlap: '+$allRanges[$i].name+' and '+$allRanges[$j].name)
        }
    }
}
if ($iatDirectoryOffset -lt $descriptorDirectorySize -or ($iatDirectoryOffset + $iatDirectorySize) -gt $idata.Length) { throw 'Import and IAT directories are not disjoint and section-backed.' }
'@
    $layoutValidator = $layoutValidator.Replace("`n",$newline)
    $stdLibMarker = '$script:StdLibIatOffsets = @{}'
    if ([regex]::Matches($patched,[regex]::Escape($stdLibMarker)).Count -ne 1) { throw 'Fix1 standard-library table insertion marker is missing.' }
    $patched = $patched.Replace($stdLibMarker,$layoutValidator+$newline+$stdLibMarker)

    $newBytes = $encoding.GetBytes($patched)
    $newSha = [Security.Cryptography.SHA256]::Create()
    try { $patchedHash = ([BitConverter]::ToString($newSha.ComputeHash($newBytes))).Replace('-','').ToLowerInvariant() }
    finally { $newSha.Dispose() }
    if ($patchedHash -ceq $observedHash) { throw 'Fix1 transformation produced no source change.' }

    return [pscustomobject]@{
        source=$patched
        original_sha256=$observedHash
        patched_sha256=$patchedHash
        transform='H4M1M6_IMPORT_LAYOUT_FIX1'
        descriptor_count=8
        descriptor_directory_bytes=$computedLayout.descriptor_bytes
        iat_directory_offset=$computedLayout.iat_directory_offset
        iat_directory_bytes=$computedLayout.iat_directory_size
        iat_directory_end=$computedLayout.iat_directory_end
        legacy_iat_base_offsets=$expectedLegacyIat
        api_counts=$expectedCounts
        direct_iat_call_sites_remapped_by_generated_fixup_map=$true
        verifier_source_changed=$false
        test_harness_sources_changed=$false
    }
}

function Invoke-H4M1M6ImportFix1Patch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$CompilerPath,
        [string]$ExpectedOriginalSha256='ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9'
    )
    $full = [IO.Path]::GetFullPath($CompilerPath)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw 'Fix1 compiler copy does not exist.' }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($bytes.Length -lt 1000 -or ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
        throw 'Fix1 compiler source size or UTF-8 BOM policy is invalid.'
    }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false,$true)
    $source = $strictUtf8.GetString($bytes)
    $result = Convert-H4M1M6ImportFix1Source -SourceText $source -ExpectedOriginalSha256 $ExpectedOriginalSha256
    [IO.File]::WriteAllText($full,$result.source,([System.Text.UTF8Encoding]::new($false)))
    $observed = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($observed -cne $result.patched_sha256) { throw 'Fix1 compiler file hash after write differs from the transformed source hash.' }
    return [pscustomobject]@{
        path=$full
        bytes=(Get-Item -LiteralPath $full).Length
        original_sha256=$result.original_sha256
        patched_sha256=$result.patched_sha256
        transform=$result.transform
        layout=[ordered]@{
            descriptor_count=$result.descriptor_count
            descriptor_directory_bytes=$result.descriptor_directory_bytes
            iat_directory_offset=$result.iat_directory_offset
            iat_directory_bytes=$result.iat_directory_bytes
            iat_directory_end=$result.iat_directory_end
            direct_iat_call_sites_remapped_by_generated_fixup_map=$result.direct_iat_call_sites_remapped_by_generated_fixup_map
        }
        verifier_source_changed=$false
        test_harness_sources_changed=$false
    }
}

Export-ModuleMember -Function Get-H4M1M6ImportFix1Layout,Convert-H4M1M6ImportFix1Source,Invoke-H4M1M6ImportFix1Patch
)
    $rows = New-Object 'System.Collections.Generic.List[object]'
    foreach ($sourceLine in [regex]::Split($oldImportBlock,'\r?\n')) {
        if ($sourceLine -match '^\s*\[pscustomobject\]@\{') {
            $rowMatch = $rowPattern.Match($sourceLine)
            if (-not $rowMatch.Success) { throw ('Fix1 import-set row syntax differs from the reviewed archive: '+$sourceLine) }
            $rows.Add($rowMatch)
        }
    }
    if ($rows.Count -ne 8) { throw ('Fix1 expected exactly eight frozen import-set declarations, observed '+$rows.Count+'.') }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ([Convert]::ToInt32($rows[$i].Groups[1].Value,16) -ne $expectedDescriptors[$i] -or
            [Convert]::ToInt32($rows[$i].Groups[2].Value,16) -ne $expectedLookups[$i] -or
            [Convert]::ToInt32($rows[$i].Groups[3].Value,16) -ne $expectedLegacyIat[$i]) {
            throw ('Fix1 import-set source layout changed at row '+$i+'.')
        }
        $nameMatches = [regex]::Matches($rows[$i].Groups[4].Value, '\x27[^\x27]+\x27')
        if ($nameMatches.Count -ne $expectedCounts[$i]) { throw ('Fix1 API count changed at import-set row '+$i+'.') }
    }

    $iatPropertyPattern = [regex]::new('\bIat = (0x[0-9A-Fa-f]+); Dll =')
    if ($iatPropertyPattern.Matches($oldImportBlock).Count -ne 8) { throw 'Fix1 did not find exactly eight legacy IAT bases.' }
    $newImportBlock = $iatPropertyPattern.Replace($oldImportBlock, [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        return ('LegacyIat = '+$m.Groups[1].Value+'; Iat = 0; Dll =')
    })
    
    $allocator = @'
# H.4.0-E.3.2 Fix1: build one canonical descriptor/IAT allocation map before applying IAT fixups.
$descriptorDirectorySize = [int](($importSets.Count + 1) * 20)
if ($descriptorDirectorySize -ne (($importSets.Count * 20) + 20)) { throw 'Import descriptor terminator reservation is inconsistent.' }
$script:IatOffsetRemap = @{}
$iatCursor = [int]([Math]::Ceiling($descriptorDirectorySize / 8.0) * 8)
$iatDirectoryOffset = $iatCursor
foreach ($set in $importSets) {
    $set.Iat = $iatCursor
    if (($set.Iat % 8) -ne 0) { throw 'Generated IAT base is not eight-byte aligned.' }
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $legacySlot = [int]$set.LegacyIat + ($apiIndex * 8)
        $newSlot = [int]$set.Iat + ($apiIndex * 8)
        if ($script:IatOffsetRemap.ContainsKey($legacySlot)) { throw ('Duplicate legacy IAT fixup slot: '+$legacySlot) }
        $script:IatOffsetRemap[$legacySlot] = $newSlot
    }
    $iatCursor += (($set.Names.Count + 1) * 8)
}
$iatDirectorySize = [int]($iatCursor - $iatDirectoryOffset)
if ($iatDirectoryOffset -lt $descriptorDirectorySize) { throw 'IAT directory begins inside the descriptor array or its null terminator.' }
if ($iatDirectorySize -le 0 -or ($iatDirectoryOffset + $iatDirectorySize) -gt 0x250) { throw 'IAT directory overlaps the reserved DLL-name region or exceeds its bound.' }
if (($iatDirectoryOffset % 8) -ne 0 -or ($iatDirectorySize % 8) -ne 0) { throw 'IAT data directory alignment is invalid.' }
foreach ($fixup in @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' })) {
    if (-not $script:IatOffsetRemap.ContainsKey([int]$fixup.TargetOffset)) {
        throw ('Generated code references an unknown legacy IAT slot: '+[string]$fixup.TargetOffset)
    }
}
'@
    $allocator = $allocator.Replace("`n",$newline)
    $newImportBlock = $newImportBlock.Replace("`n",$newline)

    $withoutImportBlock = $SourceText.Remove($importMatches[0].Index,$importMatches[0].Length)
    $fixupMarker = '# Patch RIP-relative data references, IAT calls, conditional branches, and internal rel32 calls.'
    if ([regex]::Matches($withoutImportBlock,[regex]::Escape($fixupMarker)).Count -ne 1) { throw 'Fix1 expected exactly one code-fixup insertion point.' }
    $insertion = $newImportBlock + $newline + $allocator + $newline + $fixupMarker
    $patched = $withoutImportBlock.Replace($fixupMarker,$insertion)

    $oldFixup = 'elseif ($fixup.Kind -eq ''Iat'') { $targetRva = [long]$idataRva + [long]$fixup.TargetOffset }'
    $newFixup = @'
elseif ($fixup.Kind -eq 'Iat') {
        $legacyOffset = [int]$fixup.TargetOffset
        if (-not $script:IatOffsetRemap.ContainsKey($legacyOffset)) { throw ('Unmapped IAT fixup offset: '+$legacyOffset) }
        $targetRva = [long]$idataRva + [long]$script:IatOffsetRemap[$legacyOffset]
    }
'@
    $newFixup = $newFixup.Replace("`n",$newline).TrimEnd()
    if ([regex]::Matches($patched,[regex]::Escape($oldFixup)).Count -ne 1) { throw 'Fix1 expected exactly one original IAT fixup lowering expression.' }
    $patched = $patched.Replace($oldFixup,$newFixup)

    $oldImportDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 120) -Value $idataRva; Set-U32 -Buffer $image -Offset ($opt + 124) -Value 0xB4'
    $newImportDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 120) -Value $idataRva; Set-U32 -Buffer $image -Offset ($opt + 124) -Value ([UInt32]$descriptorDirectorySize)'
    if ([regex]::Matches($patched,[regex]::Escape($oldImportDirectory)).Count -ne 1) { throw 'Fix1 expected exactly one original import-directory size write.' }
    $patched = $patched.Replace($oldImportDirectory,$newImportDirectory)

    $oldIatDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x108'
    $newIatDirectory = 'Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + [long]$iatDirectoryOffset)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value ([UInt32]$iatDirectorySize)'
    if ([regex]::Matches($patched,[regex]::Escape($oldIatDirectory)).Count -ne 1) { throw 'Fix1 expected exactly one original IAT-directory write.' }
    $patched = $patched.Replace($oldIatDirectory,$newIatDirectory)

    $oldStdLibPattern = [regex]::new('(?ms)^\$script:StdLibIatOffsets = @\{\r?\n.*?^\}\r?\n')
    $stdLibMatches = $oldStdLibPattern.Matches($patched)
    if ($stdLibMatches.Count -ne 1) { throw 'Fix1 expected exactly one original standard-library IAT offset table.' }
    $newStdLib = @'
$script:StdLibIatOffsets = @{}
foreach ($set in $importSets) {
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $apiName = [string]$set.Names[$apiIndex]
        $script:StdLibIatOffsets[$apiName] = [UInt32]([int]$set.Iat + ($apiIndex * 8))
    }
}
'@
    $newStdLib = $newStdLib.Replace("`n",$newline) + $newline
    $patched = $patched.Remove($stdLibMatches[0].Index,$stdLibMatches[0].Length).Insert($stdLibMatches[0].Index,$newStdLib)

    $layoutValidator = @'
# Fail closed if any generated import storage range overlaps another range.
$lookupRanges = New-Object 'System.Collections.Generic.List[object]'
$descriptorRange = [pscustomobject]@{ name='import-descriptors-plus-null'; start=0; end=$descriptorDirectorySize }
$dllNameRange = [pscustomobject]@{ name='dll-names'; start=0x250; end=0x27B }
$apiNameRange = [pscustomobject]@{ name='import-by-name'; start=0x280; end=$nameCursor }
$iatExpectedCursor = $iatDirectoryOffset
for ($setIndex = 0; $setIndex -lt $importSets.Count; $setIndex++) {
    $set = $importSets[$setIndex]
    if ($set.Descriptor -ne ($setIndex * 20)) { throw 'Import descriptor records are not contiguous and ordered.' }
    if ($set.Iat -ne $iatExpectedCursor) { throw 'IAT arrays are not packed contiguously after their null terminators.' }
    $lookupEnd = [int]$set.Lookup + (($set.Names.Count + 1) * 8)
    $iatEnd = [int]$set.Iat + (($set.Names.Count + 1) * 8)
    $iatExpectedCursor = $iatEnd
    $lookupRanges.Add([pscustomobject]@{ name=('lookup-'+$set.Dll+'-'+$set.Descriptor); start=[int]$set.Lookup; end=$lookupEnd })
    if ($lookupEnd -gt $idata.Length -or $iatEnd -gt $idata.Length) { throw 'Import thunk allocation exceeds .idata.' }
    if (($set.Lookup % 8) -ne 0 -or ($set.Iat % 8) -ne 0) { throw 'Import lookup/IAT table alignment is invalid.' }
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $lookupValue = [BitConverter]::ToUInt64($idata,[int]$set.Lookup + ($apiIndex * 8))
        $iatValue = [BitConverter]::ToUInt64($idata,[int]$set.Iat + ($apiIndex * 8))
        if ($lookupValue -eq 0 -or $lookupValue -ne $iatValue) { throw 'Lookup/IAT thunk values do not match or contain an early terminator.' }
    }
    for ($byteIndex = 0; $byteIndex -lt 8; $byteIndex++) {
        if ($idata[[int]$set.Lookup + ($set.Names.Count * 8) + $byteIndex] -ne 0) { throw 'Import lookup table is missing its zero terminator.' }
        if ($idata[[int]$set.Iat + ($set.Names.Count * 8) + $byteIndex] -ne 0) { throw 'Import address table is missing its zero terminator.' }
    }
    $descriptorLookup = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor)
    $descriptorTimestamp = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 4)
    $descriptorForwarder = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 8)
    $descriptorName = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 12)
    $descriptorFirstThunk = [BitConverter]::ToUInt32($idata,[int]$set.Descriptor + 16)
    switch ($set.Dll) {
        'KERNEL32.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x250) }
        'USER32.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x25D) }
        'D3D11.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x268) }
        'DXGI.dll' { $expectedDllNameRva = [UInt32]([long]$idataRva + 0x272) }
        default { throw ('Unsupported DLL in Fix1 import map: '+$set.Dll) }
    }
    if ($descriptorLookup -ne ([UInt32]([long]$idataRva + [long]$set.Lookup)) -or
        $descriptorTimestamp -ne 0 -or $descriptorForwarder -ne 0 -or
        $descriptorName -ne $expectedDllNameRva -or
        $descriptorFirstThunk -ne ([UInt32]([long]$idataRva + [long]$set.Iat))) {
        throw 'Generated import descriptor does not exactly match its allocated lookup table, DLL name and IAT.'
    }
}
if ($iatExpectedCursor -ne ($iatDirectoryOffset + $iatDirectorySize)) { throw 'IAT directory extent does not exactly cover its generated arrays and terminators.' }
$terminatorOffset = $importSets.Count * 20
for ($byteIndex = 0; $byteIndex -lt 20; $byteIndex++) {
    if ($idata[$terminatorOffset + $byteIndex] -ne 0) { throw 'Import descriptor array is missing its complete all-zero null terminator.' }
}
$allRanges = New-Object 'System.Collections.Generic.List[object]'
$allRanges.Add($descriptorRange); $allRanges.Add([pscustomobject]@{ name='IAT-directory'; start=$iatDirectoryOffset; end=($iatDirectoryOffset + $iatDirectorySize) })
$allRanges.Add($dllNameRange); $allRanges.Add($apiNameRange)
foreach ($range in $lookupRanges) { $allRanges.Add($range) }
for ($i = 0; $i -lt $allRanges.Count; $i++) {
    if ($allRanges[$i].start -lt 0 -or $allRanges[$i].end -gt $idata.Length -or $allRanges[$i].end -lt $allRanges[$i].start) { throw ('Import storage range is invalid: '+$allRanges[$i].name) }
    for ($j = $i + 1; $j -lt $allRanges.Count; $j++) {
        if ($allRanges[$i].start -lt $allRanges[$j].end -and $allRanges[$j].start -lt $allRanges[$i].end) {
            throw ('Import storage ranges overlap: '+$allRanges[$i].name+' and '+$allRanges[$j].name)
        }
    }
}
if ($iatDirectoryOffset -lt $descriptorDirectorySize -or ($iatDirectoryOffset + $iatDirectorySize) -gt $idata.Length) { throw 'Import and IAT directories are not disjoint and section-backed.' }
'@
    $layoutValidator = $layoutValidator.Replace("`n",$newline)
    $stdLibMarker = '$script:StdLibIatOffsets = @{}'
    if ([regex]::Matches($patched,[regex]::Escape($stdLibMarker)).Count -ne 1) { throw 'Fix1 standard-library table insertion marker is missing.' }
    $patched = $patched.Replace($stdLibMarker,$layoutValidator+$newline+$stdLibMarker)

    $newBytes = $encoding.GetBytes($patched)
    $newSha = [Security.Cryptography.SHA256]::Create()
    try { $patchedHash = ([BitConverter]::ToString($newSha.ComputeHash($newBytes))).Replace('-','').ToLowerInvariant() }
    finally { $newSha.Dispose() }
    if ($patchedHash -ceq $observedHash) { throw 'Fix1 transformation produced no source change.' }

    return [pscustomobject]@{
        source=$patched
        original_sha256=$observedHash
        patched_sha256=$patchedHash
        transform='H4M1M6_IMPORT_LAYOUT_FIX1'
        descriptor_count=8
        descriptor_directory_bytes=$computedLayout.descriptor_bytes
        iat_directory_offset=$computedLayout.iat_directory_offset
        iat_directory_bytes=$computedLayout.iat_directory_size
        iat_directory_end=$computedLayout.iat_directory_end
        legacy_iat_base_offsets=$expectedLegacyIat
        api_counts=$expectedCounts
        direct_iat_call_sites_remapped_by_generated_fixup_map=$true
        verifier_source_changed=$false
        test_harness_sources_changed=$false
    }
}

function Invoke-H4M1M6ImportFix1Patch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$CompilerPath,
        [string]$ExpectedOriginalSha256='ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9'
    )
    $full = [IO.Path]::GetFullPath($CompilerPath)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw 'Fix1 compiler copy does not exist.' }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($bytes.Length -lt 1000 -or ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
        throw 'Fix1 compiler source size or UTF-8 BOM policy is invalid.'
    }
    $strictUtf8 = [System.Text.UTF8Encoding]::new($false,$true)
    $source = $strictUtf8.GetString($bytes)
    $result = Convert-H4M1M6ImportFix1Source -SourceText $source -ExpectedOriginalSha256 $ExpectedOriginalSha256
    [IO.File]::WriteAllText($full,$result.source,([System.Text.UTF8Encoding]::new($false)))
    $observed = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($observed -cne $result.patched_sha256) { throw 'Fix1 compiler file hash after write differs from the transformed source hash.' }
    return [pscustomobject]@{
        path=$full
        bytes=(Get-Item -LiteralPath $full).Length
        original_sha256=$result.original_sha256
        patched_sha256=$result.patched_sha256
        transform=$result.transform
        layout=[ordered]@{
            descriptor_count=$result.descriptor_count
            descriptor_directory_bytes=$result.descriptor_directory_bytes
            iat_directory_offset=$result.iat_directory_offset
            iat_directory_bytes=$result.iat_directory_bytes
            iat_directory_end=$result.iat_directory_end
            direct_iat_call_sites_remapped_by_generated_fixup_map=$result.direct_iat_call_sites_remapped_by_generated_fixup_map
        }
        verifier_source_changed=$false
        test_harness_sources_changed=$false
    }
}

Export-ModuleMember -Function Get-H4M1M6ImportFix1Layout,Convert-H4M1M6ImportFix1Source,Invoke-H4M1M6ImportFix1Patch
