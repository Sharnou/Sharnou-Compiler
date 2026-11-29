Set-StrictMode -Version 2.0

$script:ZipCrcTable = New-Object 'System.Int64[]' 256
for ($tableIndex = 0; $tableIndex -lt 256; $tableIndex++) {
    [long]$tableValue = $tableIndex
    for ($bitIndex = 0; $bitIndex -lt 8; $bitIndex++) {
        if (($tableValue -band 1) -ne 0) {
            $tableValue = (($tableValue -shr 1) -bxor 3988292384L)
        }
        else {
            $tableValue = ($tableValue -shr 1)
        }
        $tableValue = $tableValue -band 0xFFFFFFFFL
    }
    $script:ZipCrcTable[$tableIndex] = $tableValue
}

function Read-BaselineU16 {
    param([byte[]]$Bytes,[long]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.LongLength) { throw 'ZIP read exceeds file bounds (U16).' }
    return [int][BitConverter]::ToUInt16($Bytes,[int]$Offset)
}

function Read-BaselineU32 {
    param([byte[]]$Bytes,[long]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.LongLength) { throw 'ZIP read exceeds file bounds (U32).' }
    return [long][BitConverter]::ToUInt32($Bytes,[int]$Offset)
}

function Get-BaselineSha256 {
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Get-BaselineCrc32 {
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]]$Bytes)
    [long]$crc = 4294967295L
    foreach ($value in $Bytes) {
        $index = [int](($crc -bxor [long]$value) -band 255L)
        $crc = ($script:ZipCrcTable[$index] -bxor ($crc -shr 8)) -band 0xFFFFFFFFL
    }
    $crc = ($crc -bxor 4294967295L) -band 0xFFFFFFFFL
    return ('{0:X8}' -f $crc)
}

function ConvertTo-BaselineEntryPath {
    param([Parameter(Mandatory=$true)][string]$EntryName,[int]$MaximumPathLength=1024)
    if ([string]::IsNullOrEmpty($EntryName)) { throw 'ZIP entry path is empty.' }
    if ($EntryName.Length -gt $MaximumPathLength) { throw 'ZIP entry path exceeds the configured length limit.' }
    if ($EntryName.IndexOf([char]0) -ge 0) { throw 'ZIP entry path contains a NUL character.' }
    if ($EntryName.IndexOf([char]92) -ge 0) { throw 'ZIP entry paths must use forward slashes only.' }
    if ($EntryName.StartsWith('/') -or $EntryName.StartsWith('//') -or $EntryName -match '^[A-Za-z]:') {
        throw 'Rooted, UNC and drive-qualified ZIP paths are prohibited.'
    }
    $isDirectory = $EntryName.EndsWith('/')
    $path = if ($isDirectory) { $EntryName.Substring(0,$EntryName.Length-1) } else { $EntryName }
    if ([string]::IsNullOrEmpty($path)) { throw 'ZIP root directory entries are prohibited.' }
    if ($path.Contains('//')) { throw 'ZIP path contains an empty component.' }
    if ($path.IndexOf(':') -ge 0) { throw 'ZIP path contains a colon or alternate-data-stream component.' }
    $normalized = $path.Normalize([Text.NormalizationForm]::FormC)
    if (-not [string]::Equals($normalized,$path,[StringComparison]::Ordinal)) {
        throw 'ZIP path is not Unicode NFC-normalized; refusing ambiguous path aliases.'
    }
    $segments = $path.Split('/')
    foreach ($segment in $segments) {
        if ([string]::IsNullOrEmpty($segment) -or $segment -eq '.' -or $segment -eq '..') {
            throw 'ZIP path contains an empty, dot or traversal component.'
        }
        if ($segment.EndsWith('.') -or $segment.EndsWith(' ')) { throw 'Windows paths ending in a dot or space are prohibited.' }
        $invalidCharacters = '<>:"/|?*'
        foreach ($character in $segment.ToCharArray()) {
            $codePoint = [int]$character
            if ($codePoint -lt 32 -or $codePoint -eq 127 -or $codePoint -eq 92 -or $invalidCharacters.IndexOf($character) -ge 0) {
                throw 'ZIP path contains a Windows-invalid character.'
            }
        }
        if ($segment -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$') {
            throw 'ZIP path contains a reserved Windows device name.'
        }
    }
    return [pscustomobject]@{
        OriginalName = $EntryName
        RelativePath = $path
        CaseFoldKey = $path.Normalize([Text.NormalizationForm]::FormC).ToUpperInvariant()
        IsDirectory = [bool]$isDirectory
    }
}

function Test-BaselineZipExtraFields {
    param([byte[]]$Bytes,[long]$Offset,[int]$Length)
    $cursor = 0
    while ($cursor -lt $Length) {
        if (($Length-$cursor) -lt 4) { throw 'Malformed ZIP extra-field header.' }
        $identifier = Read-BaselineU16 -Bytes $Bytes -Offset ($Offset+$cursor)
        $dataLength = Read-BaselineU16 -Bytes $Bytes -Offset ($Offset+$cursor+2)
        if (($cursor+4+$dataLength) -gt $Length) { throw 'ZIP extra field exceeds its declared area.' }
        if ($identifier -eq 1) { throw 'ZIP64 extra fields are outside the bounded non-ZIP64 archive contract.' }
        if ($identifier -eq 0x7075) { throw 'Unicode path override extra fields are prohibited to prevent path aliasing.' }
        if ($identifier -eq 0x9901) { throw 'Encrypted ZIP entries are prohibited.' }
        $cursor += 4+$dataLength
    }
    if ($cursor -ne $Length) { throw 'ZIP extra-field area has trailing bytes.' }
}

function ConvertFrom-BaselineZipName {
    param([byte[]]$Bytes,[long]$Offset,[int]$Length,[int]$Flags)
    if ($Length -le 0) { throw 'ZIP entry has an empty encoded filename.' }
    $slice = New-Object byte[] $Length
    [Array]::Copy($Bytes,[int]$Offset,$slice,0,$Length)
    try {
        if (($Flags -band 0x0800) -ne 0) {
            $encoding = [System.Text.UTF8Encoding]::new($false,$true)
            return $encoding.GetString($slice)
        }
        return [Text.Encoding]::GetEncoding(437).GetString($slice)
    }
    catch { throw 'ZIP entry filename cannot be decoded using its declared encoding.' }
}

function Read-BaselineZipLayout {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes,[int]$MaximumEntries=4096,[int]$MaximumPathLength=1024)
    if ($Bytes.LongLength -lt 22) { throw 'ZIP archive is too short to contain an EOCD record.' }
    $minimum = [Math]::Max(0,$Bytes.Length-65557)
    $eocd = -1
    for ($position=$Bytes.Length-22; $position -ge $minimum; $position--) {
        if ($Bytes[$position] -eq 0x50 -and $Bytes[$position+1] -eq 0x4B -and $Bytes[$position+2] -eq 0x05 -and $Bytes[$position+3] -eq 0x06) {
            $commentLength = Read-BaselineU16 -Bytes $Bytes -Offset ($position+20)
            if (($position+22+$commentLength) -eq $Bytes.Length) { $eocd=$position; break }
        }
    }
    if ($eocd -lt 0) { throw 'ZIP EOCD record is missing or has an invalid comment length.' }
    $diskNumber = Read-BaselineU16 -Bytes $Bytes -Offset ($eocd+4)
    $centralDisk = Read-BaselineU16 -Bytes $Bytes -Offset ($eocd+6)
    $entriesOnDisk = Read-BaselineU16 -Bytes $Bytes -Offset ($eocd+8)
    $entryCount = Read-BaselineU16 -Bytes $Bytes -Offset ($eocd+10)
    $centralSize = Read-BaselineU32 -Bytes $Bytes -Offset ($eocd+12)
    $centralOffset = Read-BaselineU32 -Bytes $Bytes -Offset ($eocd+16)
    if ($diskNumber -ne 0 -or $centralDisk -ne 0 -or $entriesOnDisk -ne $entryCount) {
        throw 'Multi-disk ZIP archives are prohibited.'
    }
    if ($entryCount -eq 0xFFFF -or $centralSize -eq 0xFFFFFFFFL -or $centralOffset -eq 0xFFFFFFFFL) {
        throw 'ZIP64 archives are outside the bounded non-ZIP64 archive contract.'
    }
    if ($entryCount -gt $MaximumEntries) { throw 'ZIP entry count exceeds the configured limit.' }
    if (($centralOffset+$centralSize) -ne $eocd) { throw 'ZIP central-directory bounds do not end exactly at EOCD.' }
    if ($centralOffset -lt 0 -or $centralSize -lt 0 -or ($centralOffset+$centralSize) -gt $Bytes.LongLength) {
        throw 'ZIP central-directory range exceeds archive bounds.'
    }

    $records = New-Object 'System.Collections.Generic.List[object]'
    $caseNames = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
    $exactNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $cursor = [long]$centralOffset
    for ($ordinal=0; $ordinal -lt $entryCount; $ordinal++) {
        if (($cursor+46) -gt ($centralOffset+$centralSize)) { throw 'Truncated ZIP central-directory file header.' }
        if ((Read-BaselineU32 -Bytes $Bytes -Offset $cursor) -ne 0x02014B50L) { throw 'Invalid ZIP central-directory file-header signature.' }
        $versionMadeBy = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+4)
        $flags = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+8)
        $method = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+10)
        $crc = Read-BaselineU32 -Bytes $Bytes -Offset ($cursor+16)
        $compressedSize = Read-BaselineU32 -Bytes $Bytes -Offset ($cursor+20)
        $uncompressedSize = Read-BaselineU32 -Bytes $Bytes -Offset ($cursor+24)
        $nameLength = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+28)
        $extraLength = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+30)
        $commentLength = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+32)
        $startDisk = Read-BaselineU16 -Bytes $Bytes -Offset ($cursor+34)
        $externalAttributes = Read-BaselineU32 -Bytes $Bytes -Offset ($cursor+38)
        $localOffset = Read-BaselineU32 -Bytes $Bytes -Offset ($cursor+42)
        $recordLength = 46L+$nameLength+$extraLength+$commentLength
        if (($cursor+$recordLength) -gt ($centralOffset+$centralSize)) { throw 'ZIP central-directory record exceeds its declared size.' }
        if ($startDisk -ne 0) { throw 'ZIP entry references another disk.' }
        if (($flags -band 0x0001) -ne 0 -or ($flags -band 0x0040) -ne 0 -or ($flags -band 0x2000) -ne 0) {
            throw 'Encrypted or masked ZIP entry is prohibited.'
        }
        if (($method -ne 0) -and ($method -ne 8)) { throw 'Only stored and deflate ZIP compression methods are supported.' }
        $allowedFlags = 0x0808
        if ($method -eq 8) { $allowedFlags = 0x080E }
        if (($flags -band (0xFFFF -bxor $allowedFlags)) -ne 0) { throw 'ZIP entry uses unsupported or reserved general-purpose flag bits.' }
        if (($flags -band 0x0008) -ne 0 -and $method -eq 0) { throw 'Data descriptors on stored entries are not accepted by this auditor.' }
        if ($compressedSize -eq 0xFFFFFFFFL -or $uncompressedSize -eq 0xFFFFFFFFL -or $localOffset -eq 0xFFFFFFFFL) {
            throw 'ZIP64 entry sizes or offsets are prohibited.'
        }
        if ($localOffset -ge $centralOffset) { throw 'ZIP local header overlaps or follows the central directory.' }
        Test-BaselineZipExtraFields -Bytes $Bytes -Offset ($cursor+46+$nameLength) -Length $extraLength
        $name = ConvertFrom-BaselineZipName -Bytes $Bytes -Offset ($cursor+46) -Length $nameLength -Flags $flags
        $pathInfo = ConvertTo-BaselineEntryPath -EntryName $name -MaximumPathLength $MaximumPathLength
        if (-not $exactNames.Add($pathInfo.RelativePath)) { throw ('Duplicate ZIP entry path: '+$pathInfo.RelativePath) }
        if ($caseNames.ContainsKey($pathInfo.RelativePath)) { throw ('Windows case-insensitive ZIP path collision: '+$pathInfo.RelativePath) }
        $caseNames.Add($pathInfo.RelativePath,$name)

        $hostOs = ($versionMadeBy -shr 8) -band 0xFF
        $unixMode = [int](($externalAttributes -shr 16) -band 0xFFFF)
        $unixType = $unixMode -band 0xF000
        if ($unixType -eq 0xA000) { throw 'ZIP symlink entries are prohibited.' }
        if ($hostOs -eq 3 -and $unixType -ne 0 -and $unixType -ne 0x8000 -and $unixType -ne 0x4000) {
            throw 'ZIP contains an unsupported Unix special-file entry.'
        }
        if ($hostOs -eq 3 -and $unixType -eq 0x4000 -and -not $pathInfo.IsDirectory) {
            throw 'Unix directory mode does not match the ZIP entry path.'
        }
        if ($hostOs -eq 3 -and $unixType -eq 0x8000 -and $pathInfo.IsDirectory) {
            throw 'Unix regular-file mode conflicts with a directory ZIP entry.'
        }
        if (($externalAttributes -band 0x400) -ne 0) { throw 'ZIP reparse-point entries are prohibited.' }
        if ($pathInfo.IsDirectory -and $uncompressedSize -ne 0) { throw 'ZIP directory entry contains file data.' }

        $local = [long]$localOffset
        if (($local+30) -gt $centralOffset -or (Read-BaselineU32 -Bytes $Bytes -Offset $local) -ne 0x04034B50L) {
            throw 'Invalid or truncated ZIP local-file header.'
        }
        $localFlags = Read-BaselineU16 -Bytes $Bytes -Offset ($local+6)
        $localMethod = Read-BaselineU16 -Bytes $Bytes -Offset ($local+8)
        $localCrc = Read-BaselineU32 -Bytes $Bytes -Offset ($local+14)
        $localCompressed = Read-BaselineU32 -Bytes $Bytes -Offset ($local+18)
        $localUncompressed = Read-BaselineU32 -Bytes $Bytes -Offset ($local+22)
        $localNameLength = Read-BaselineU16 -Bytes $Bytes -Offset ($local+26)
        $localExtraLength = Read-BaselineU16 -Bytes $Bytes -Offset ($local+28)
        if ($localFlags -ne $flags -or $localMethod -ne $method) { throw 'ZIP local and central flags/method differ.' }
        if (($local+30+$localNameLength+$localExtraLength) -gt $centralOffset) { throw 'ZIP local filename/extra data exceeds archive bounds.' }
        Test-BaselineZipExtraFields -Bytes $Bytes -Offset ($local+30+$localNameLength) -Length $localExtraLength
        $localName = ConvertFrom-BaselineZipName -Bytes $Bytes -Offset ($local+30) -Length $localNameLength -Flags $localFlags
        if (-not [string]::Equals($localName,$name,[StringComparison]::Ordinal)) { throw 'ZIP local and central filenames differ.' }
        $descriptor = (($flags -band 0x0008) -ne 0)
        if (-not $descriptor) {
            if ($localCrc -ne $crc -or $localCompressed -ne $compressedSize -or $localUncompressed -ne $uncompressedSize) {
                throw 'ZIP local and central CRC/size values differ.'
            }
        }
        else {
            if (($localCrc -ne 0 -and $localCrc -ne $crc) -or ($localCompressed -ne 0 -and $localCompressed -ne $compressedSize) -or ($localUncompressed -ne 0 -and $localUncompressed -ne $uncompressedSize)) {
                throw 'ZIP descriptor entry has conflicting local CRC/size values.'
            }
        }
        $dataOffset = $local+30+$localNameLength+$localExtraLength
        $dataEnd = $dataOffset+$compressedSize
        if ($dataEnd -gt $centralOffset) { throw 'ZIP compressed entry data exceeds the archive data area.' }
        $extentEnd = $dataEnd
        if ($descriptor) {
            $descriptorOffset = $dataEnd
            $hasSignature = (($descriptorOffset+4) -le $centralOffset -and (Read-BaselineU32 -Bytes $Bytes -Offset $descriptorOffset) -eq 0x08074B50L)
            if ($hasSignature) { $descriptorOffset += 4 }
            if (($descriptorOffset+12) -gt $centralOffset) { throw 'ZIP data descriptor is truncated.' }
            if ((Read-BaselineU32 -Bytes $Bytes -Offset $descriptorOffset) -ne $crc -or
                (Read-BaselineU32 -Bytes $Bytes -Offset ($descriptorOffset+4)) -ne $compressedSize -or
                (Read-BaselineU32 -Bytes $Bytes -Offset ($descriptorOffset+8)) -ne $uncompressedSize) {
                throw 'ZIP data descriptor does not match central-directory values.'
            }
            $extentEnd = $descriptorOffset+12
        }
        $records.Add([pscustomobject]@{
            Ordinal = $ordinal
            OriginalName = $name
            RelativePath = $pathInfo.RelativePath
            CaseFoldKey = $pathInfo.CaseFoldKey
            IsDirectory = $pathInfo.IsDirectory
            Method = $method
            Flags = $flags
            Crc32 = ('{0:X8}' -f $crc)
            CompressedSize = $compressedSize
            UncompressedSize = $uncompressedSize
            LocalOffset = $local
            DataOffset = $dataOffset
            ExtentEnd = $extentEnd
        })
        $cursor += $recordLength
    }
    if ($cursor -ne ($centralOffset+$centralSize)) { throw 'ZIP central directory has an unparsed gap or trailing structure.' }

    $ordered = @($records | Sort-Object -Property LocalOffset)
    for ($index=1; $index -lt $ordered.Count; $index++) {
        if ([long]$ordered[$index-1].ExtentEnd -gt [long]$ordered[$index].LocalOffset) {
            throw 'ZIP local records or compressed data overlap.'
        }
    }
    return @($records.ToArray())
}

function Get-BaselineRole {
    param([string]$RelativePath,[bool]$IsDirectory)
    if ($IsDirectory) { return 'directory' }
    if ($RelativePath -match '^(?i)Tests/.*\.ps1$') { return 'test-script' }
    if ($RelativePath -match '^(?i)Tests/') { return 'test-fixture' }
    if ($RelativePath -match '^(?i)(Stage0|Tools|StdLib)/') { return 'tool-source' }
    if ($RelativePath -match '^(?i)(Docs|Documentation)/' -or $RelativePath -match '(?i)(^|/)(README|CHANGELOG|LICENSE|ARCHITECTURE|TEST_PLAN)(\.|$)' -or $RelativePath -match '(?i)(^|/)(README|CHANGELOG|LICENSE|ARCHITECTURE|TEST_PLAN|TEST-PLAN)(-[A-Z0-9][A-Z0-9._-]*)?\.md$') { return 'documentation' }
    if ($RelativePath -match '^(?i)(Build|Release|Package|baseline)/') { return 'packaging-metadata' }
    return 'other'
}

function Sort-BaselineRecordsOrdinalPath {
    param([AllowEmptyCollection()][object[]]$Records)
    $map = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    $names = New-Object 'System.Collections.Generic.List[string]'
    foreach ($record in $Records) {
        $name = [string]$record.path
        if ($map.ContainsKey($name)) { throw 'Cannot sort inventory records with duplicate paths.' }
        $map.Add($name,$record)
        $names.Add($name)
    }
    $sortedNames = [string[]]$names.ToArray()
    [Array]::Sort($sortedNames,[StringComparer]::Ordinal)
    $ordered = New-Object 'System.Collections.Generic.List[object]'
    foreach ($name in $sortedNames) { $ordered.Add($map[$name]) }
    return ,$ordered.ToArray()
}

function Sort-BaselineStringsOrdinal {
    param([AllowEmptyCollection()][string[]]$Values)
    $sorted = [string[]]@($Values)
    [Array]::Sort($sorted,[StringComparer]::Ordinal)
    return ,$sorted
}

function Read-BaselineSha256SidecarBytes {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][byte[]]$Bytes,
        [Parameter(Mandatory=$true)][ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$ExpectedSha256,
        [Parameter(Mandatory=$true)][object[]]$Files
    )
    if ($Bytes.Length -gt 4194304) { throw 'SHA256 sidecar exceeds the configured 4-MiB limit.' }
    $sidecarHash = Get-BaselineSha256 -Bytes $Bytes
    if ($sidecarHash -cne $ExpectedSha256.ToLowerInvariant()) { throw 'Original SHA256 sidecar digest does not match its pinned value.' }
    foreach ($byte in $Bytes) { if ($byte -gt 127) { throw 'SHA256 sidecar must be ASCII.' } }
    $text = [Text.Encoding]::ASCII.GetString($Bytes)
    $map = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
    $lineNumber = 0
    foreach ($line in ($text -split '\r?\n')) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -notmatch '^(?<hash>[A-Fa-f0-9]{64})[ \t]+(?<name>.+?)\s*$') {
            throw ('Malformed SHA256 sidecar line '+$lineNumber+'.')
        }
        $lineHash = [string]$Matches.hash
        $name = [string]$Matches.name
        if ($name.StartsWith('*')) { $name = $name.Substring(1) }
        if ($name.Length -gt 0 -and [int][char]$name[0] -eq 92) { throw 'Escaped or rooted sidecar paths are not supported.' }
        $safe = ConvertTo-BaselineEntryPath -EntryName $name
        if ($safe.IsDirectory) { throw 'SHA256 sidecar must list regular files, not directory entries.' }
        if ($map.ContainsKey($safe.RelativePath)) { throw ('Duplicate SHA256 sidecar path: '+$safe.RelativePath) }
        $map.Add($safe.RelativePath,$lineHash.ToLowerInvariant())
    }
    if ($map.Count -eq 0) { throw 'SHA256 sidecar contains no file records.' }
    $fileMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($file in $Files) { $fileMap.Add([string]$file.path,$file) }
    foreach ($name in $map.Keys) {
        if (-not $fileMap.ContainsKey($name)) { throw ('SHA256 sidecar lists a member absent from the ZIP: '+$name) }
        if ($map[$name] -cne $fileMap[$name].sha256) { throw ('SHA256 sidecar member hash mismatch: '+$name) }
    }
    foreach ($name in $fileMap.Keys) {
        if (-not $map.ContainsKey($name)) { throw ('Original SHA256 sidecar omits a ZIP member: '+$name) }
    }
    return [pscustomobject]@{ sha256=$sidecarHash; entries=$map.Count; format='sha256sum-compatible-strict'; verified=$true }
}

function Read-BaselineSha256Sidecar {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$ExpectedSha256,[Parameter(Mandatory=$true)][object[]]$Files)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'The original SHA256 sidecar file is missing.' }
    $sidecarItem = Get-Item -LiteralPath $Path -Force
    if (($sidecarItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'SHA256 sidecar cannot be a reparse point.' }
    if ($sidecarItem.Length -gt 4194304) { throw 'SHA256 sidecar exceeds the configured 4-MiB limit.' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    return Read-BaselineSha256SidecarBytes -Bytes $bytes -ExpectedSha256 $ExpectedSha256 -Files $Files
}

function ConvertTo-BaselineCanonicalCrc32 {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$Value)
    if ($Value -notmatch '^[0-9A-Fa-f]{8}$') {
        throw 'CRC-32 value must contain exactly eight hexadecimal characters.'
    }
    return $Value.ToUpperInvariant()
}

function New-BaselineArchiveInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ArchivePath,
        [Parameter(Mandatory=$true)][ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$ExpectedSha256,
        [Parameter(Mandatory=$true)][long]$ExpectedSizeBytes,
        [int]$ExpectedEntryCount = -1,
        [string]$PathRootPrefix,
        [string]$SidecarPath,
        [string]$SidecarEntryPath,
        [string]$SidecarRootPrefix,
        [string]$ExpectedSidecarSha256,
        [string]$OutputPath,
        [long]$MaximumArchiveBytes = 67108864,
        [long]$MaximumEntryBytes = 67108864,
        [long]$MaximumTotalUncompressedBytes = 268435456,
        [int]$MaximumEntries = 4096,
        [int]$MaximumPathLength = 1024
    )
    if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) { throw 'Baseline archive path does not identify a regular file.' }
    $fullArchive = [IO.Path]::GetFullPath($ArchivePath)
    $fileInfo = [IO.FileInfo]::new($fullArchive)
    if (($fileInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Baseline archive cannot be a reparse point.' }
    if ($fileInfo.Length -gt $MaximumArchiveBytes) { throw 'Baseline archive exceeds the configured compressed-size limit.' }
    if ($fileInfo.Length -ne $ExpectedSizeBytes) { throw 'Baseline archive byte length does not match its pinned size.' }
    if ($fileInfo.Length -gt [int]::MaxValue) { throw 'Baseline archive exceeds the supported in-memory parser range.' }
    $archiveBytes = [IO.File]::ReadAllBytes($fullArchive)
    $archiveHash = Get-BaselineSha256 -Bytes $archiveBytes
    if ($archiveHash -cne $ExpectedSha256.ToLowerInvariant()) { throw 'Baseline archive SHA-256 does not match its pinned value.' }

    $layout = @(Read-BaselineZipLayout -Bytes $archiveBytes -MaximumEntries $MaximumEntries -MaximumPathLength $MaximumPathLength)
    if ($ExpectedEntryCount -ge 0 -and $layout.Count -ne $ExpectedEntryCount) { throw 'Baseline archive entry count does not match its pinned value.' }
    if ($PathRootPrefix) {
        if (-not $PathRootPrefix.EndsWith('/')) { throw 'PathRootPrefix must end in a forward slash.' }
        if ($SidecarRootPrefix) { throw 'Use PathRootPrefix or SidecarRootPrefix, not both.' }
        $null = ConvertTo-BaselineEntryPath -EntryName $PathRootPrefix.Substring(0,$PathRootPrefix.Length-1)
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($fullArchive)
    $fileRecords = New-Object 'System.Collections.Generic.List[object]'
    $entryRecords = New-Object 'System.Collections.Generic.List[object]'
    [byte[]]$embeddedSidecarBytes = $null
    [long]$totalUncompressed = 0
    try {
        if ($zip.Entries.Count -ne $layout.Count) { throw 'ZIP framework entry inventory differs from the independently parsed central directory.' }
        for ($entryIndex=0; $entryIndex -lt $layout.Count; $entryIndex++) {
            $record = $layout[$entryIndex]
            $entry = $zip.Entries[$entryIndex]
            if (-not [string]::Equals($entry.FullName,$record.OriginalName,[StringComparison]::Ordinal)) {
                throw 'ZIP framework filename interpretation differs from the independently parsed central directory.'
            }
            if ([long]$record.UncompressedSize -gt $MaximumEntryBytes) { throw ('ZIP member exceeds the configured expanded-size limit: '+$record.RelativePath) }
            $stream = $entry.Open()
            $memory = [IO.MemoryStream]::new()
            try {
                $buffer = New-Object byte[] 65536
                [long]$actualLength = 0
                while (($read = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $actualLength += $read
                    if ($actualLength -gt $MaximumEntryBytes) { throw ('ZIP member expands beyond the configured limit: '+$record.RelativePath) }
                    if (($totalUncompressed+$actualLength) -gt $MaximumTotalUncompressedBytes) { throw 'ZIP aggregate expanded size exceeds the configured limit.' }
                    $memory.Write($buffer,0,$read)
                }
                if ($actualLength -ne [long]$record.UncompressedSize) { throw ('ZIP member expanded size mismatch: '+$record.RelativePath) }
                $data = $memory.ToArray()
                if ($SidecarEntryPath -and [string]::Equals($record.RelativePath,$SidecarEntryPath,[StringComparison]::Ordinal)) {
                    $embeddedSidecarBytes = $data
                }
                $actualCrc = Get-BaselineCrc32 -Bytes $data
                if ($actualCrc -cne $record.Crc32) { throw ('ZIP member CRC-32 mismatch: '+$record.RelativePath) }
                $sha256 = Get-BaselineSha256 -Bytes $data
                $totalUncompressed += $actualLength
                $inventoryPath = $record.RelativePath
                $skipRootDirectory = $false
                if ($PathRootPrefix) {
                    if ($record.IsDirectory -and [string]::Equals($record.OriginalName,$PathRootPrefix,[StringComparison]::Ordinal)) {
                        $skipRootDirectory = $true
                    }
                    elseif (-not $record.OriginalName.StartsWith($PathRootPrefix,[StringComparison]::Ordinal)) {
                        throw ('Archive member lies outside PathRootPrefix: '+$record.OriginalName)
                    }
                    else {
                        $inventoryPath = $record.RelativePath.Substring($PathRootPrefix.Length)
                        if ($record.IsDirectory) { $inventoryPath += '/' }
                    }
                }
                if ($skipRootDirectory) { continue }
                $normalizedInfo = ConvertTo-BaselineEntryPath -EntryName $inventoryPath -MaximumPathLength $MaximumPathLength
                $entryObject = [pscustomobject]@{
                    ordinal = $record.Ordinal
                    path = $normalizedInfo.RelativePath
                    originalName = $record.OriginalName
                    caseFoldKey = $normalizedInfo.CaseFoldKey
                    isDirectory = $record.IsDirectory
                    role = Get-BaselineRole -RelativePath $normalizedInfo.RelativePath -IsDirectory $record.IsDirectory
                    byteLength = $actualLength
                    sha256 = $sha256
                    crc32 = $actualCrc.ToLowerInvariant()
                    compressionMethod = $record.Method
                    compressedByteLength = $record.CompressedSize
                }
                $entryRecords.Add($entryObject)
                if (-not $record.IsDirectory) { $fileRecords.Add($entryObject) }
            }
            finally {
                $memory.Dispose()
                $stream.Dispose()
            }
        }
    }
    finally { $zip.Dispose() }

    $sidecarResult = $null
    if ($SidecarPath -and $SidecarEntryPath) { throw 'Specify only one of SidecarPath or SidecarEntryPath.' }
    if ($SidecarPath) {
        if (-not $ExpectedSidecarSha256) { throw 'ExpectedSidecarSha256 is required when SidecarPath is provided.' }
        if ($SidecarRootPrefix) { throw 'SidecarRootPrefix is only valid with SidecarEntryPath.' }
        $sidecarResult = Read-BaselineSha256Sidecar -Path $SidecarPath -ExpectedSha256 $ExpectedSidecarSha256 -Files @($fileRecords.ToArray())
    }
    elseif ($SidecarEntryPath) {
        if (-not $ExpectedSidecarSha256) { throw 'ExpectedSidecarSha256 is required when SidecarEntryPath is provided.' }
        if ($null -eq $embeddedSidecarBytes) { throw 'The requested embedded SHA256 sidecar entry is absent from the ZIP archive.' }
        $safeSidecar = ConvertTo-BaselineEntryPath -EntryName $SidecarEntryPath
        if ($safeSidecar.IsDirectory) { throw 'Embedded SHA256 sidecar path must identify a regular file.' }
        if ($SidecarRootPrefix -and -not $SidecarRootPrefix.EndsWith('/')) { throw 'SidecarRootPrefix must end in a forward slash.' }
        $sidecarFiles = New-Object 'System.Collections.Generic.List[object]'
        foreach ($file in $fileRecords) {
            if ([string]::Equals([string]$file.originalName,$SidecarEntryPath,[StringComparison]::Ordinal)) { continue }
            $filePath = [string]$file.path
            if ($SidecarRootPrefix) {
                if (-not $filePath.StartsWith($SidecarRootPrefix,[StringComparison]::Ordinal)) {
                    throw ('Archive member is outside the configured sidecar root: '+$filePath)
                }
                $filePath = $filePath.Substring($SidecarRootPrefix.Length)
            }
            if ([string]::IsNullOrEmpty($filePath)) { throw 'Sidecar root prefix resolves a file to an empty path.' }
            $sidecarFiles.Add([pscustomobject]@{path=$filePath;sha256=$file.sha256})
        }
        $sidecarResult = Read-BaselineSha256SidecarBytes -Bytes $embeddedSidecarBytes -ExpectedSha256 $ExpectedSidecarSha256 -Files @($sidecarFiles.ToArray())
        $sidecarResult | Add-Member -NotePropertyName entryPath -NotePropertyValue $SidecarEntryPath
        $sidecarResult | Add-Member -NotePropertyName rootPrefix -NotePropertyValue $SidecarRootPrefix
    }
    elseif ($ExpectedSidecarSha256 -or $SidecarRootPrefix) {
        throw 'ExpectedSidecarSha256 or SidecarRootPrefix was supplied without a sidecar source.'
    }

    $inventory = [pscustomobject]@{
        schemaVersion = 1
        audit = [pscustomobject]@{
            engine = 'SharnouBaselineArchiveAudit'
            status = 'INVENTORY_VERIFIED'
            pathRootPrefix = $PathRootPrefix
            maximumArchiveBytes = $MaximumArchiveBytes
            maximumEntryBytes = $MaximumEntryBytes
            maximumTotalUncompressedBytes = $MaximumTotalUncompressedBytes
            maximumEntries = $MaximumEntries
            maximumPathLength = $MaximumPathLength
        }
        sourceArchive = [pscustomobject]@{
            filename = [IO.Path]::GetFileName($fullArchive)
            byteLength = $fileInfo.Length
            sha256 = $archiveHash
            expectedSha256 = $ExpectedSha256.ToLowerInvariant()
            entryCount = $layout.Count
            fileCount = $fileRecords.Count
            totalUncompressedBytes = $totalUncompressed
        }
        sidecar = $sidecarResult
        entries = (Sort-BaselineRecordsOrdinalPath -Records $entryRecords.ToArray())
        files = (Sort-BaselineRecordsOrdinalPath -Records $fileRecords.ToArray())
    }
    if ($OutputPath) {
        $fullOutput = [IO.Path]::GetFullPath($OutputPath)
        if ([string]::Equals($fullOutput,$fullArchive,[StringComparison]::OrdinalIgnoreCase)) { throw 'Inventory output cannot overwrite the source archive.' }
        if (Test-Path -LiteralPath $fullOutput) { throw 'Inventory output already exists; refusing overwrite.' }
        $directory = Split-Path -Parent $fullOutput
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
        $temporary = $fullOutput+'.tmp.'+[guid]::NewGuid().ToString('N')
        try {
            $json = ConvertTo-Json -InputObject $inventory -Depth 12
            [IO.File]::WriteAllText($temporary,$json,([Text.UTF8Encoding]::new($false)))
            [IO.File]::Move($temporary,$fullOutput)
        }
        finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force } }
    }
    return $inventory
}

function Compare-BaselineArchiveInventories {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$LeftInventoryPath,
        [Parameter(Mandatory=$true)][string]$RightInventoryPath,
        [string]$OutputPath
    )
    foreach ($path in @($LeftInventoryPath,$RightInventoryPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Inventory file is missing: '+$path) }
    }
    $left = Get-Content -LiteralPath $LeftInventoryPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $right = Get-Content -LiteralPath $RightInventoryPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $documents = @($left,$right)
    foreach ($document in $documents) {
        if ($document.schemaVersion -ne 1 -or $null -eq $document.files -or $null -eq $document.sourceArchive -or
            [string]$document.sourceArchive.sha256 -notmatch '^[A-Fa-f0-9]{64}$') {
            throw 'Inventory document does not satisfy schema version 1 or has an invalid archive identity.'
        }
        $seenExact = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        $seenWindows = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([StringComparer]::OrdinalIgnoreCase)
        $entryProperty = $document.PSObject.Properties['entries']
        $entries = if ($null -ne $entryProperty -and $null -ne $entryProperty.Value) { @($entryProperty.Value) } else { @($document.files) }
        foreach ($entry in $entries) {
            $isDirectory = $false
            if ($entry.PSObject.Properties['isDirectory']) { $isDirectory = [bool]$entry.isDirectory }
            $originalName = [string]$entry.path
            if ($entry.PSObject.Properties['originalName']) { $originalName = [string]$entry.originalName }
            elseif ($isDirectory) { $originalName += '/' }
            $safe = ConvertTo-BaselineEntryPath -EntryName $originalName
            $inventoryPath = $safe.RelativePath
            $auditProperty = $document.PSObject.Properties['audit']
            $pathRootPrefix = ''
            if ($null -ne $auditProperty -and $auditProperty.Value -and $auditProperty.Value.PSObject.Properties['pathRootPrefix']) {
                $pathRootPrefix = [string]$auditProperty.Value.pathRootPrefix
            }
            if ($pathRootPrefix) {
                if (-not $originalName.StartsWith($pathRootPrefix,[StringComparison]::Ordinal)) {
                    throw 'Original inventory member path is outside its recorded path-root prefix.'
                }
                $inventoryPath = $originalName.Substring($pathRootPrefix.Length)
                if ($isDirectory) { $inventoryPath = $inventoryPath.TrimEnd('/') }
                $null = ConvertTo-BaselineEntryPath -EntryName $(if ($isDirectory) { $inventoryPath+'/' } else { $inventoryPath })
            }
            if ($safe.IsDirectory -ne $isDirectory -or $inventoryPath -cne [string]$entry.path) {
                throw 'Inventory entry path and directory metadata are inconsistent.'
            }
            if (-not $seenExact.Add($safe.RelativePath)) { throw 'Inventory contains duplicate exact paths.' }
            if ($seenWindows.ContainsKey($safe.RelativePath)) { throw 'Inventory contains Windows case-insensitive path collisions.' }
            $seenWindows.Add($safe.RelativePath,$safe.RelativePath)
            if ([string]$entry.sha256 -notmatch '^[A-Fa-f0-9]{64}$') { throw 'Inventory contains an invalid member SHA-256.' }
            if ([long]$entry.byteLength -lt 0) { throw 'Inventory contains a negative member length.' }
            if (-not $isDirectory -and [string]::IsNullOrEmpty([string]$entry.role)) {
                throw 'Inventory file role is missing.'
            }
        }
    }

    $leftEntriesProperty = $left.PSObject.Properties['entries']
    $rightEntriesProperty = $right.PSObject.Properties['entries']
    $leftEntries = if ($null -ne $leftEntriesProperty -and $null -ne $leftEntriesProperty.Value) { @($leftEntriesProperty.Value) } else { @($left.files) }
    $rightEntries = if ($null -ne $rightEntriesProperty -and $null -ne $rightEntriesProperty.Value) { @($rightEntriesProperty.Value) } else { @($right.files) }
    $leftMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    $rightMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($entry in $leftEntries) { $leftMap.Add([string]$entry.path,$entry) }
    foreach ($entry in $rightEntries) { $rightMap.Add([string]$entry.path,$entry) }
    $same = New-Object 'System.Collections.Generic.List[string]'
    $changed = New-Object 'System.Collections.Generic.List[object]'
    $leftOnly = New-Object 'System.Collections.Generic.List[string]'
    $rightOnly = New-Object 'System.Collections.Generic.List[string]'
    [int]$identicalFiles = 0
    foreach ($path in $leftMap.Keys) {
        if (-not $rightMap.ContainsKey($path)) { $leftOnly.Add($path); continue }
        $sameBytes = ($leftMap[$path].sha256 -ceq $rightMap[$path].sha256 -and $leftMap[$path].byteLength -eq $rightMap[$path].byteLength)
        if ($sameBytes) {
            $same.Add($path)
            $leftIsDirectory = $false
            $rightIsDirectory = $false
            if ($leftMap[$path].PSObject.Properties['isDirectory']) { $leftIsDirectory = [bool]$leftMap[$path].isDirectory }
            if ($rightMap[$path].PSObject.Properties['isDirectory']) { $rightIsDirectory = [bool]$rightMap[$path].isDirectory }
            if (-not $leftIsDirectory -and -not $rightIsDirectory) { $identicalFiles++ }
        }
        else {
            $changed.Add([pscustomobject]@{
                path = $path
                leftSha256 = $leftMap[$path].sha256
                rightSha256 = $rightMap[$path].sha256
                leftRole = $leftMap[$path].role
                rightRole = $rightMap[$path].role
            })
        }
    }
    foreach ($path in $rightMap.Keys) { if (-not $leftMap.ContainsKey($path)) { $rightOnly.Add($path) } }

    $allDifferences = New-Object 'System.Collections.Generic.List[object]'
    foreach ($difference in $changed) { $allDifferences.Add($difference) }
    foreach ($path in $leftOnly) {
        $entry = $leftMap[$path]
        $allDifferences.Add([pscustomobject]@{path=$path;leftSha256=$entry.sha256;rightSha256=$null;leftRole=$entry.role;rightRole=$null})
    }
    foreach ($path in $rightOnly) {
        $entry = $rightMap[$path]
        $allDifferences.Add([pscustomobject]@{path=$path;leftSha256=$null;rightSha256=$entry.sha256;leftRole=$null;rightRole=$entry.role})
    }
    $coreRoles = @('test-script','test-fixture','tool-source','other','directory')
    $coreDifference = $false
    foreach ($difference in $allDifferences) {
        if (($difference.leftRole -and $coreRoles -contains $difference.leftRole) -or ($difference.rightRole -and $coreRoles -contains $difference.rightRole)) {
            $coreDifference = $true
        }
    }
    $exactPaths = ($leftMap.Count -eq $rightMap.Count -and $leftOnly.Count -eq 0 -and $rightOnly.Count -eq 0)
    if ($exactPaths -and $changed.Count -eq 0) { $classification='IDENTICAL' }
    elseif (-not $coreDifference) { $classification='EQUIVALENT-CANDIDATE' }
    else { $classification='DIFFERENT' }

    $report = [pscustomobject]@{
        schemaVersion = 1
        classification = $classification
        ownerReviewRequired = ($classification -eq 'EQUIVALENT-CANDIDATE')
        leftArchive = $left.sourceArchive
        rightArchive = $right.sourceArchive
        counts = [pscustomobject]@{
            leftEntries = $leftMap.Count
            rightEntries = $rightMap.Count
            leftFiles = @($left.files).Count
            rightFiles = @($right.files).Count
            identicalEntries = $same.Count
            identicalFiles = $identicalFiles
            changedCommonPaths = $changed.Count
            leftOnlyPaths = $leftOnly.Count
            rightOnlyPaths = $rightOnly.Count
        }
        identicalPaths = (Sort-BaselineStringsOrdinal -Values $same.ToArray())
        changedCommonPaths = (Sort-BaselineRecordsOrdinalPath -Records $changed.ToArray())
        leftOnlyPaths = (Sort-BaselineStringsOrdinal -Values $leftOnly.ToArray())
        rightOnlyPaths = (Sort-BaselineStringsOrdinal -Values $rightOnly.ToArray())
        note = 'Classification is based on full file/directory path and content evidence. EQUIVALENT-CANDIDATE requires explicit owner review; matching suite counts never prove identity.'
    }
    if ($OutputPath) {
        $fullOutput = [IO.Path]::GetFullPath($OutputPath)
        if (Test-Path -LiteralPath $fullOutput) { throw 'Comparison output already exists; refusing overwrite.' }
        $directory = Split-Path -Parent $fullOutput
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
        $temporary = $fullOutput+'.tmp.'+[guid]::NewGuid().ToString('N')
        try {
            [IO.File]::WriteAllText($temporary,(ConvertTo-Json -InputObject $report -Depth 12),([Text.UTF8Encoding]::new($false)))
            [IO.File]::Move($temporary,$fullOutput)
        }
        finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force } }
    }
    return $report
}

Export-ModuleMember -Function New-BaselineArchiveInventory,Compare-BaselineArchiveInventories,ConvertTo-BaselineEntryPath,ConvertTo-BaselineCanonicalCrc32
