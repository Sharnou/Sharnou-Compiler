[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA491FullMutationMatrix'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
$script:checks = 0
$script:cases = New-Object 'System.Collections.Generic.List[object]'
$compilerHashBefore = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHashBefore = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
$fixtureHashBefore = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testHashBefore = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()

foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "CA-4.9 required input is missing: $required" }
}
if (Test-Path -LiteralPath $buildRoot -PathType Container) { Remove-Item -LiteralPath $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

function Assert-CA49 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw "CA-4.9 assertion failed: $Message" }
    $script:checks++
}
function Get-CA49Hash {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Get-CA49BytesHash {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Read-CA49U16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.9 U16 read outside file bounds.' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-CA49U32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.9 U32 read outside file bounds.' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Write-CA49U16 {
    param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.9 U16 write outside file bounds.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2)
}
function Write-CA49U32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.9 U32 write outside file bounds.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
}
function Get-CA49Layout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x200 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4.9 clean image is missing a bounded DOS header.' }
    $pe = [int](Read-CA49U32 -Bytes $Bytes -Offset 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length) { throw 'CA-4.9 PE header offset is outside the file.' }
    if ($Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45 -or $Bytes[$pe + 2] -ne 0 -or $Bytes[$pe + 3] -ne 0) { throw 'CA-4.9 PE signature is invalid.' }
    $machine = Read-CA49U16 -Bytes $Bytes -Offset ($pe + 4)
    $sectionCount = [int](Read-CA49U16 -Bytes $Bytes -Offset ($pe + 6))
    $optionalSize = [int](Read-CA49U16 -Bytes $Bytes -Offset ($pe + 20))
    $optional = $pe + 24
    if ($machine -ne 0x8664 -or (Read-CA49U16 -Bytes $Bytes -Offset $optional) -ne 0x020B) { throw 'CA-4.9 fixture is not AMD64 PE32+.' }
    if ($optionalSize -lt 240 -or ($optional + $optionalSize) -gt $Bytes.Length) { throw 'CA-4.9 optional header is not fully present.' }
    if ((Read-CA49U32 -Bytes $Bytes -Offset ($optional + 108)) -lt 16) { throw 'CA-4.9 Stage0 fixture declares fewer than 16 data directories.' }
    $directoryCount = [UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($optional + 108))
    $directoryOffset = $optional + 112
    $directories = New-Object 'System.Collections.Generic.List[object]'
    $directoryNames = @('Export','Import','Resource','Exception','Security','BaseRelocation','Debug','Architecture','GlobalPointer','TLS','LoadConfiguration','BoundImport','IAT','DelayImport','CLR','Reserved')
    for ($index = 0; $index -lt 16; $index++) {
        $entryOffset = $directoryOffset + ($index * 8)
        $directories.Add([pscustomobject]@{
            Index=$index
            Name=$directoryNames[$index]
            Offset=$entryOffset
            Address=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset $entryOffset)
            Size=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($entryOffset + 4))
        })
    }
    $sectionTable = $optional + $optionalSize
    if (($sectionTable + ($sectionCount * 40)) -gt $Bytes.Length) { throw 'CA-4.9 section table exceeds the clean file.' }
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            Rva=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($h + 12))
            VirtualSize=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($h + 8))
            RawSize=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($h + 16))
            RawPointer=[UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($h + 20))
        })
    }
    $sizeImage = [UInt32](Read-CA49U32 -Bytes $Bytes -Offset ($optional + 56))
    return [pscustomobject]@{
        PeOffset=$pe
        OptionalHeaderOffset=$optional
        OptionalHeaderSize=$optionalSize
        OptionalHeaderEnd=($optional + $optionalSize)
        DirectoryCount=$directoryCount
        DirectoryOffset=$directoryOffset
        Directories=@($directories.ToArray())
        SectionCount=$sectionCount
        SectionTableOffset=$sectionTable
        Sections=@($sections.ToArray())
        SizeOfImage=$sizeImage
        DirectoryNames=$directoryNames
    }
}
function Invoke-CA49Verifier {
    param([string]$Path)
    try {
        $output = @(& $verifierPath -Path $Path 2>&1)
        return [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    }
    catch {
        return [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Add-CA49Mutation {
    param(
        [string]$Name,
        [string]$Classification,
        [string]$Rationale,
        [byte[]]$BaselineBytes,
        [scriptblock]$Mutator,
        [ValidateSet('OBSERVE','MUST_REJECT','MUST_ACCEPT')][string]$Expectation='OBSERVE',
        [string]$ExpectedDiagnostic=''
    )
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    & $Mutator $copy
    if ($Expectation -eq 'OBSERVE') {
        switch ($Classification) {
            'OPTIONAL_HEADER_EXTENT' {
                $Expectation = 'MUST_REJECT'
                $ExpectedDiagnostic = 'NumberOfRvaAndSizes exceeds complete data-directory slots'
            }
            'DIRECTORY_ZERO_PAIR' {
                $Expectation = 'MUST_REJECT'
                if ($Name -match '^Directory-08-GlobalPointer-') {
                    $ExpectedDiagnostic = 'GlobalPointer data-directory Size must be zero.'
                } elseif ($Name -match '^Directory-07-Architecture-' -or $Name -match '^Directory-15-Reserved-') {
                    $entry = if ($Name -match '^Directory-07-') { 'Architecture' } else { 'Reserved' }
                    $ExpectedDiagnostic = "Reserved PE data-directory entry '$entry' must be zero."
                } elseif ($Name -match '^Directory-([0-9]+)-(.+?)-(AddressNonzeroSizeZero|AddressZeroSizeNonzero)
            }
            'UNSUPPORTED_NONZERO_DIRECTORY' {
                $Expectation = 'MUST_REJECT'
                if ($Name -match '^UnsupportedDirectory-[0-9]+-(.+)-Nonzero
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $changed = New-Object 'System.Collections.Generic.List[string]'
    for ($offset=0; $offset -lt $BaselineBytes.Length; $offset++) {
        if ($BaselineBytes[$offset] -ne $copy[$offset]) { $changed.Add(('0x{0:X}' -f $offset)) }
    }
    $diagnosticMatches = $true
    if (-not $actual.Accepted -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatches = $actual.Diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'MUST_REJECT') {
        $mismatch = [bool]$actual.Accepted -or (-not $diagnosticMatches)
    }
    elseif ($Expectation -eq 'MUST_ACCEPT') {
        $mismatch = [bool](-not $actual.Accepted)
    }
    $record = [pscustomobject]@{
        name=$Name
        classification=$Classification
        rationale=$Rationale
        expectation=$Expectation
        expected_rejection_diagnostic=$ExpectedDiagnostic
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        diagnostic_matches=[bool]$diagnosticMatches
        expectation_mismatch=[bool]$mismatch
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@($changed.ToArray())
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; class={2}; expected={3}.' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$Classification,$Expectation)
}
function Add-CA49SecurityOverlayControl {
    param([byte[]]$BaselineBytes,[object]$Layout)
    $minimumOffset = [UInt64]$Layout.SizeOfImage + 0x100
    $fileEnd = [UInt64]$BaselineBytes.Length
    $certificateOffset = [UInt64]([Math]::Ceiling([double][Math]::Max($minimumOffset,$fileEnd) / 8.0) * 8.0)
    if ($certificateOffset -gt [UInt64][Int32]::MaxValue - 16) { throw 'CA-4.9 synthetic certificate offset exceeds supported test file size.' }
    $totalLength = [int]($certificateOffset + 16)
    $copy = [byte[]]::new($totalLength)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    # A 16-byte WIN_CERTIFICATE framing record with a synthetic, non-cryptographic payload.
    Write-CA49U32 -Bytes $copy -Offset ([int]$certificateOffset) -Value ([UInt32]16)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 4) -Value ([UInt16]0x0200)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 6) -Value ([UInt16]0x0002)
    $payload = [System.Text.Encoding]::ASCII.GetBytes('SHARNOU!!')
    [Buffer]::BlockCopy($payload,0,$copy,[int]$certificateOffset + 8,8)
    $securityOffset = [int]$Layout.Directories[4].Offset
    Write-CA49U32 -Bytes $copy -Offset $securityOffset -Value ([UInt32]$certificateOffset)
    Write-CA49U32 -Bytes $copy -Offset ($securityOffset + 4) -Value ([UInt32]16)
    $path = Join-Path $buildRoot 'Security-FileOffset-Bounded-Overlay-Control.exe'
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $record = [pscustomobject]@{
        name='Security-FileOffset-Bounded-Overlay-Control'
        classification='POSITIVE_CONTROL'
        rationale='Security directory address is a file offset, not an RVA; a bounded WIN_CERTIFICATE framing record is appended beyond SizeOfImage. Signature cryptography is intentionally not validated by this structural parser test.'
        expectation='MUST_ACCEPT'
        expectation_mismatch=([bool](-not $actual.Accepted))
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        certificate_file_offset=('0x{0:X}' -f $certificateOffset)
        certificate_size=16
        certificate_end=('0x{0:X}' -f ($certificateOffset + 16))
        size_of_image=('0x{0:X}' -f $Layout.SizeOfImage)
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@(
            ('0x{0:X}' -f $securityOffset),
            ('0x{0:X}' -f ($securityOffset + 4))
        )
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; fileOffset=0x{2:X}, SizeOfImage=0x{3:X}.' -f $record.name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$certificateOffset,$Layout.SizeOfImage)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    Assert-CA49 (Test-Path -LiteralPath $baselinePath -PathType Leaf) 'Stage0 emitted the fresh compiler-generated baseline PE.'
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA49Layout -Bytes $baselineBytes
    $baselineVerify = Invoke-CA49Verifier -Path $baselinePath
    Assert-CA49 ([bool]$baselineVerify.Accepted) ('Clean Stage0 baseline accepted by the current verifier: ' + $baselineVerify.Diagnostic)
    Assert-CA49 ($layout.DirectoryCount -ge 16) 'Stage0 declares at least the 16 PE32+ data-directory entries.'
    Assert-CA49 ($layout.OptionalHeaderSize -ge 240) 'The complete PE32+ optional header physically contains the standard 16-entry directory table.'
    Assert-CA49 ($layout.DirectoryOffset + 128 -le $layout.OptionalHeaderEnd) 'All 16 standard directory entries are physically within SizeOfOptionalHeader.'

    $requiredNames = @('Import','Exception','BaseRelocation','IAT')
    foreach ($name in $requiredNames) {
        $entry = @($layout.Directories | Where-Object { $_.Name -eq $name })[0]
        Assert-CA49 ($entry.Address -ne 0 -and $entry.Size -gt 0) ("Stage0 expected directory '$name' is present and non-empty.")
    }
    $baselinePairMismatches = @($layout.Directories | Where-Object { (($_.Address -eq 0) -xor ($_.Size -eq 0)) })
    Assert-CA49 ($baselinePairMismatches.Count -eq 0) 'Every baseline directory uses an all-zero or fully nonzero address/size pair.'

    $sections = @{}
    foreach ($section in $layout.Sections) { $sections[[string]$section.Name] = $section }
    foreach ($sectionName in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')) {
        Assert-CA49 ($sections.ContainsKey($sectionName)) ("Stage0 baseline contains required section '$sectionName'.")
    }
    $nonzeroDirectories = @($layout.Directories | Where-Object { $_.Address -ne 0 -or $_.Size -ne 0 } | ForEach-Object {
        [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size) }
    })
    $supportedNonzero = @($layout.Directories | Where-Object { $_.Name -in @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Index })
    $unexpectedNonzero = @($layout.Directories | Where-Object { ($_.Address -ne 0 -or $_.Size -ne 0) -and $_.Name -notin @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Name })

    # Existing guard controls: these rules are already enforced by the candidate verifier.
    Add-CA49Mutation -Name 'DirectoryCount-Below-16' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'PE32+ Stage0 contract requires the complete standard 16-entry directory table.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'PE data-directory count is less than 16.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value ([UInt32]15)
    }
    Add-CA49Mutation -Name 'OptionalHeader-Truncated-Before-16-Directories' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'SizeOfOptionalHeader is reduced below the fixed PE32+ optional-header and 16-directory minimum.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' -Mutator {
        param($bytes)
        Write-CA49U16 -Bytes $bytes -Offset ($layout.PeOffset + 20) -Value ([UInt16]239)
    }

    # Audit the count-versus-physical-array gap without moving the section table.
    $excessCount = [UInt32][Math]::Max(17,[int]$layout.DirectoryCount + 1)
    $availableDirectorySlots = [int][Math]::Floor(($layout.OptionalHeaderSize - 112) / 8)
    Assert-CA49 ([int]$excessCount -gt $availableDirectorySlots) 'The directory-count mutation truly exceeds the slots declared by SizeOfOptionalHeader.'
    Add-CA49Mutation -Name 'DirectoryCount-Exceeds-Declared-OptionalHeaderSlots' -Classification 'OPTIONAL_HEADER_EXTENT' -Rationale 'NumberOfRvaAndSizes claims at least one directory beyond the bytes declared by SizeOfOptionalHeader; the optional header still physically contains only 16 entries.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value $excessCount
    }

    # For every one of the 16 entries, test both forbidden half-zero states with one-field mutations.
    foreach ($directory in $layout.Directories) {
        $nonzeroAddress = if ($directory.Address -ne 0) { [UInt32]$directory.Address } else { [UInt32]0x1000 }
        $entryName = [string]$directory.Name
        $index = [int]$directory.Index
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        if ($index -eq 8) {
            # IMAGE_DIRECTORY_ENTRY_GLOBALPTR is exceptional: the PE format defines
            # VirtualAddress as the RVA of the global-pointer value and requires Size=0.
            Add-CA49Mutation -Name 'Directory-08-GlobalPointer-SpecValid-AddressWithZeroSize' -Classification 'SPECIAL_VALID_DIRECTORY_SHAPE' -Rationale 'The Global Ptr data-directory entry is a documented exception to paired nonzero address/size: the RVA is meaningful while Size must be zero. Point it at a raw-backed .rdata value and retain zero Size.' -BaselineBytes $baselineBytes -Expectation 'MUST_ACCEPT' -Mutator {
                param($bytes)
                Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.rdata'].Rva)
            }
        }
        else {
            Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressNonzeroSizeZero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with a nonzero address and zero size is not a valid absent/present pair for this directory type.' -BaselineBytes $baselineBytes -Mutator {
                param($bytes)
                if ($directory.Size -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value $nonzeroAddress }
                else { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]0) }
            }
        }
        Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressZeroSizeNonzero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with zero address and nonzero size is not a valid absent/present pair.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            if ($directory.Address -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1) }
            else { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]0) }
        }
    }

    # The current Stage0 profile emits only Import, Exception, Base Relocation and IAT.
    # Probe each other non-security directory using a valid, file-backed RVA but no implementation.
    foreach ($directory in $layout.Directories) {
        if ($directory.Name -in @('Import','Exception','BaseRelocation','IAT','Security')) { continue }
        if ($directory.Address -ne 0 -or $directory.Size -ne 0) { continue }
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        $index = [int]$directory.Index
        $entryName = [string]$directory.Name
        Add-CA49Mutation -Name ("UnsupportedDirectory-{0:D2}-{1}-Nonzero" -f $index,$entryName) -Classification 'UNSUPPORTED_NONZERO_DIRECTORY' -Rationale 'The compiler Stage0 image profile does not emit this optional directory; its candidate address is a real raw-backed .text RVA so the probe is not merely an out-of-range pointer.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.text'].Rva)
            Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1)
        }
    }

    $exportOffset = [int]$layout.Directories[0].Offset
    $importEntry = $layout.Directories[1]
    $idata = $sections['.idata']
    $text = $sections['.text']
    $gapRva = [UInt64]$text.Rva + [UInt64]$text.RawSize
    $nextSection = @($layout.Sections | Where-Object { [UInt64]$_.Rva -gt [UInt64]$text.Rva } | Sort-Object Rva | Select-Object -First 1)
    Assert-CA49 ($nextSection.Count -eq 1) 'A section exists after .text for a deterministic unmapped-RVA gap probe.'
    Assert-CA49 ($gapRva -lt [UInt64]$nextSection[0].Rva) 'The .text raw extent leaves a gap before the next section RVA.'

    Add-CA49Mutation -Name 'ExportDirectory-Overlaps-ImportDirectory' -Classification 'DIRECTORY_OVERLAP' -Rationale 'The Export directory is redirected into the already occupied Import directory range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$importEntry.Address)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]$importEntry.Size)
    }
    Add-CA49Mutation -Name 'ExportDirectory-Crosses-SizeOfImage' -Classification 'DIRECTORY_IMAGE_BOUNDS' -Rationale 'The candidate Export directory starts within SizeOfImage but its extent crosses the declared image end.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]($layout.SizeOfImage - 8))
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-Size32Overflow' -Classification 'DIRECTORY_ARITHMETIC' -Rationale 'The Export directory RVA plus size exceeds the 32-bit RVA address space.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]4294967280)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x40)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-NotBackedByAnySection' -Classification 'DIRECTORY_RAW_BACKING' -Rationale 'The Export directory points to the first byte after .text raw data, in a gap before the next section RVA.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$gapRva)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]1)
    }

    # Security directory uses a file offset, not an RVA.
    $securityOffset = [int]$layout.Directories[4].Offset
    $outOfFileOffset = [UInt32]([UInt64]$baselineBytes.Length + 0x1000)
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-OutsideFile' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset plus certificate size exceeds the actual file length.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value $outOfFileOffset
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]16)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-Overflow' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset and size overflow the 32-bit file-offset range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]4294967288)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-Misaligned' -Classification 'SECURITY_FILE_ALIGNMENT' -Rationale 'Security directory file offsets must be 8-byte aligned.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF1)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]8)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-CertificateHeader-Truncated' -Classification 'SECURITY_CERTIFICATE_FRAMING' -Rationale 'A bounded Security directory shorter than a WIN_CERTIFICATE header must be rejected.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF8)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]4)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-CertificateLength-Zero' -Classification 'SECURITY_CERTIFICATE_FRAMING' -Rationale 'WIN_CERTIFICATE dwLength must include its complete header.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF0)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]8)
        Write-CA49U32 -Bytes $bytes -Offset 0x1DF0 -Value ([UInt32]0)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF4 -Value ([UInt16]0x0200)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF6 -Value ([UInt16]2)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-CertificateRevision-Invalid' -Classification 'SECURITY_CERTIFICATE_FRAMING' -Rationale 'WIN_CERTIFICATE revision must use a supported revision value.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF0)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]8)
        Write-CA49U32 -Bytes $bytes -Offset 0x1DF0 -Value ([UInt32]8)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF4 -Value ([UInt16]0x0101)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF6 -Value ([UInt16]2)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-CertificateType-Zero' -Classification 'SECURITY_CERTIFICATE_FRAMING' -Rationale 'WIN_CERTIFICATE certificate type must be nonzero.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF0)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]8)
        Write-CA49U32 -Bytes $bytes -Offset 0x1DF0 -Value ([UInt32]8)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF4 -Value ([UInt16]0x0200)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF6 -Value ([UInt16]0)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-CertificatePaddedLength-ExceedsDirectory' -Classification 'SECURITY_CERTIFICATE_FRAMING' -Rationale 'Eight-byte padded WIN_CERTIFICATE framing must fit entirely inside the declared Security directory size.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]0x1DF0)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]9)
        Write-CA49U32 -Bytes $bytes -Offset 0x1DF0 -Value ([UInt32]9)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF4 -Value ([UInt16]0x0200)
        Write-CA49U16 -Bytes $bytes -Offset 0x1DF6 -Value ([UInt16]2)
    }
    Add-CA49SecurityOverlayControl -BaselineBytes $baselineBytes -Layout $layout

    # Existing supported-directory checks are retained as explicit guard controls.
    Add-CA49Mutation -Name 'ImportDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Import directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Import directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$importEntry.Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'ExceptionDirectory-RVA-DoesNotMatch-Pdata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Exception directory no longer starts at .pdata.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'x64 exception directory must cover the complete .pdata runtime-function table.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[3].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'BaseRelocationDirectory-RVA-Outside-Reloc' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Base Relocation directory is moved beyond the .reloc virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Relocation directory is outside .reloc.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[5].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'IATDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported IAT directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'IAT directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[12].Offset) -Value ([UInt32]4294967280)
    }

    $compilerHashAfter = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashAfter = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $testHashAfter = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-CA49 ($compilerHashBefore -ceq $compilerHashAfter) 'Stage0 compiler source remained byte-identical.'
    Assert-CA49 ($verifierHashBefore -ceq $verifierHashAfter) 'PE verifier source remained byte-identical during the audit.'
    Assert-CA49 ($fixtureHashBefore -ceq $fixtureHashAfter) 'Fixture source remained byte-identical.'
    Assert-CA49 ($testHashBefore -ceq $testHashAfter) 'Audit test source remained byte-identical during execution.'

    $guardFailures = @($script:cases | Where-Object { $_.expectation_mismatch }).Count
    $acceptedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and $_.verifier_accepted }).Count
    $rejectedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveFailures = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveControlCount = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') }).Count
    $disposition = if ($acceptedInvalid -gt 0) { 'OPTIONAL_HEADER_OR_DIRECTORY_GAPS_CONFIRMED' } else { 'NO_OPTIONAL_HEADER_OR_DIRECTORY_GAP_REPRODUCED' }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.9-PE32-OPTIONAL-HEADER-AND-DATA-DIRECTORY-INTEGRITY'
        mode='PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
        disposition=$disposition
        repository='Sharnou/Sharnou-Compiler'
        branch=[string]$env:GITHUB_REF_NAME
        commit=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        runner_name=[string]$env:RUNNER_NAME
        windows=[ordered]@{ caption=(Get-CimInstance Win32_OperatingSystem).Caption; version=[Environment]::OSVersion.Version.ToString(); process_bits=([IntPtr]::Size * 8) }
        powershell=$PSVersionTable.PSVersion.ToString()
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        audit_test_sha256=$testHashBefore
        audit_test_sha256_after=$testHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA49Hash -Path $baselinePath)
            pe_offset=('0x{0:X8}' -f $layout.PeOffset)
            optional_header_offset=('0x{0:X8}' -f $layout.OptionalHeaderOffset)
            optional_header_size=$layout.OptionalHeaderSize
            optional_header_end=('0x{0:X8}' -f $layout.OptionalHeaderEnd)
            optional_header_sha256=(Get-CA49BytesHash -Bytes ([byte[]]$baselineBytes[$layout.OptionalHeaderOffset..($layout.OptionalHeaderEnd - 1)]))
            number_of_rva_and_sizes=$layout.DirectoryCount
            data_directory_table_end=('0x{0:X8}' -f ($layout.DirectoryOffset + 128))
            section_table_offset=('0x{0:X8}' -f $layout.SectionTableOffset)
            size_of_image=('0x{0:X8}' -f $layout.SizeOfImage)
            directories=@($layout.Directories | ForEach-Object {
                [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size); entry_file_offset=('0x{0:X8}' -f $_.Offset) }
            })
            nonzero_directories=$nonzeroDirectories
            unsupported_nonzero_directories=$unexpectedNonzero
        }
        mutation_count=$script:cases.Count
        invalid_mutations_accepted=$acceptedInvalid
        invalid_mutations_rejected=$rejectedInvalid
        known_guard_expectation_mismatches=$guardFailures
        positive_control_count=$positiveControlCount
        positive_control_failures=$positiveFailures
        assertions=([int]($script:checks + 3))
        mutations=$script:cases.ToArray()
        frozen_e3_2_reference_modified=$false
        historical_m1_m6_reference_modified=$false
    }
    $reportPath = Join-Path $buildRoot 'ca4-9-1-full-mutation-matrix.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 20),$encoding)
    $parsed = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([string]$parsed.disposition -cne [string]$report.disposition -or
        [int]$parsed.mutation_count -ne $script:cases.Count -or
        [int]$parsed.invalid_mutations_accepted -ne $acceptedInvalid -or
        [int]$parsed.invalid_mutations_rejected -ne $rejectedInvalid -or
        [int]$parsed.known_guard_expectation_mismatches -ne $guardFailures -or
        [int]$parsed.positive_control_count -ne $positiveControlCount -or
        [int]$parsed.positive_control_failures -ne $positiveFailures -or
        [int]$parsed.assertions -ne ([int]$script:checks + 3)) {
        throw 'CA-4.9 serialized audit report does not match observed cases and assertion totals.'
    }
    $script:checks++
    Assert-CA49 ($guardFailures -eq 0) 'Every established pre-existing verifier guard rejected its malformed control with the expected diagnostic.'
    Assert-CA49 ($positiveFailures -eq 0) 'The structurally bounded Security file-offset positive control was accepted.'
    Write-Host ('CA-4.9 disposition: {0}; invalid accepted={1}; invalid rejected={2}; guard mismatches={3}; assertions={4}.' -f $disposition,$acceptedInvalid,$rejectedInvalid,$guardFailures,$script:checks)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host ('PASS: CA-4.9.1 complete CA-4.9 mutation matrix completed; {0} candidate malformed variants were accepted by the unchanged verifier.' -f $acceptedInvalid)
}
catch {
    Write-Host ('CA-4.9.1 verifier repair mutation matrix failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
) {
                    $entry = $matches[1]
                    if ($entry -eq 'Architecture' -or $entry -eq 'Reserved') {
                        $ExpectedDiagnostic = "Reserved PE data-directory entry '$entry' must be zero."
                    } elseif ($entry -eq 'GlobalPointer') {
                        $ExpectedDiagnostic = 'GlobalPointer data-directory Size must be zero.'
                    } else {
                        $ExpectedDiagnostic = "Stage0 PE profile does not support nonzero '$entry' data directory."
                    }
                } else { throw "No exact unsupported-directory diagnostic mapping for $Name" }
            }
            'DIRECTORY_OVERLAP' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_IMAGE_BOUNDS' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_ARITHMETIC' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_RAW_BACKING' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'SECURITY_FILE_BOUNDS' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic='Security directory file-offset range exceeds file bounds.' }
            'SECURITY_FILE_ALIGNMENT' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic='Security directory file offset is not 8-byte aligned.' }
            'SECURITY_CERTIFICATE_FRAMING' {
                $Expectation='MUST_REJECT'
                if ($Name -match 'Header-Truncated') { $ExpectedDiagnostic='WIN_CERTIFICATE header is truncated.' }
                else { $ExpectedDiagnostic='WIN_CERTIFICATE header fields or dwLength are invalid.' }
                if ($Name -match 'PaddedLength') { $ExpectedDiagnostic='WIN_CERTIFICATE padded length exceeds Security directory size.' }
            }
            default { throw "CA-4.9.1 mutation lacks an acceptance policy: $Name ($Classification)" }
        }
    }
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $changed = New-Object 'System.Collections.Generic.List[string]'
    for ($offset=0; $offset -lt $BaselineBytes.Length; $offset++) {
        if ($BaselineBytes[$offset] -ne $copy[$offset]) { $changed.Add(('0x{0:X}' -f $offset)) }
    }
    $diagnosticMatches = $true
    if (-not $actual.Accepted -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatches = $actual.Diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'MUST_REJECT') {
        $mismatch = [bool]$actual.Accepted -or (-not $diagnosticMatches)
    }
    elseif ($Expectation -eq 'MUST_ACCEPT') {
        $mismatch = [bool](-not $actual.Accepted)
    }
    $record = [pscustomobject]@{
        name=$Name
        classification=$Classification
        rationale=$Rationale
        expectation=$Expectation
        expected_rejection_diagnostic=$ExpectedDiagnostic
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        diagnostic_matches=[bool]$diagnosticMatches
        expectation_mismatch=[bool]$mismatch
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@($changed.ToArray())
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; class={2}; expected={3}.' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$Classification,$Expectation)
}
function Add-CA49SecurityOverlayControl {
    param([byte[]]$BaselineBytes,[object]$Layout)
    $minimumOffset = [UInt64]$Layout.SizeOfImage + 0x100
    $fileEnd = [UInt64]$BaselineBytes.Length
    $certificateOffset = [UInt64]([Math]::Ceiling([double][Math]::Max($minimumOffset,$fileEnd) / 8.0) * 8.0)
    if ($certificateOffset -gt [UInt64][Int32]::MaxValue - 16) { throw 'CA-4.9 synthetic certificate offset exceeds supported test file size.' }
    $totalLength = [int]($certificateOffset + 16)
    $copy = [byte[]]::new($totalLength)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    # A 16-byte WIN_CERTIFICATE framing record with a synthetic, non-cryptographic payload.
    Write-CA49U32 -Bytes $copy -Offset ([int]$certificateOffset) -Value ([UInt32]16)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 4) -Value ([UInt16]0x0200)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 6) -Value ([UInt16]0x0002)
    $payload = [System.Text.Encoding]::ASCII.GetBytes('SHARNOU!!')
    [Buffer]::BlockCopy($payload,0,$copy,[int]$certificateOffset + 8,8)
    $securityOffset = [int]$Layout.Directories[4].Offset
    Write-CA49U32 -Bytes $copy -Offset $securityOffset -Value ([UInt32]$certificateOffset)
    Write-CA49U32 -Bytes $copy -Offset ($securityOffset + 4) -Value ([UInt32]16)
    $path = Join-Path $buildRoot 'Security-FileOffset-Bounded-Overlay-Control.exe'
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $record = [pscustomobject]@{
        name='Security-FileOffset-Bounded-Overlay-Control'
        classification='POSITIVE_CONTROL'
        rationale='Security directory address is a file offset, not an RVA; a bounded WIN_CERTIFICATE framing record is appended beyond SizeOfImage. Signature cryptography is intentionally not validated by this structural parser test.'
        expectation='MUST_ACCEPT'
        expectation_mismatch=([bool](-not $actual.Accepted))
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        certificate_file_offset=('0x{0:X}' -f $certificateOffset)
        certificate_size=16
        certificate_end=('0x{0:X}' -f ($certificateOffset + 16))
        size_of_image=('0x{0:X}' -f $Layout.SizeOfImage)
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@(
            ('0x{0:X}' -f $securityOffset),
            ('0x{0:X}' -f ($securityOffset + 4))
        )
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; fileOffset=0x{2:X}, SizeOfImage=0x{3:X}.' -f $record.name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$certificateOffset,$Layout.SizeOfImage)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    Assert-CA49 (Test-Path -LiteralPath $baselinePath -PathType Leaf) 'Stage0 emitted the fresh compiler-generated baseline PE.'
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA49Layout -Bytes $baselineBytes
    $baselineVerify = Invoke-CA49Verifier -Path $baselinePath
    Assert-CA49 ([bool]$baselineVerify.Accepted) ('Clean Stage0 baseline accepted by the current verifier: ' + $baselineVerify.Diagnostic)
    Assert-CA49 ($layout.DirectoryCount -ge 16) 'Stage0 declares at least the 16 PE32+ data-directory entries.'
    Assert-CA49 ($layout.OptionalHeaderSize -ge 240) 'The complete PE32+ optional header physically contains the standard 16-entry directory table.'
    Assert-CA49 ($layout.DirectoryOffset + 128 -le $layout.OptionalHeaderEnd) 'All 16 standard directory entries are physically within SizeOfOptionalHeader.'

    $requiredNames = @('Import','Exception','BaseRelocation','IAT')
    foreach ($name in $requiredNames) {
        $entry = @($layout.Directories | Where-Object { $_.Name -eq $name })[0]
        Assert-CA49 ($entry.Address -ne 0 -and $entry.Size -gt 0) ("Stage0 expected directory '$name' is present and non-empty.")
    }
    $baselinePairMismatches = @($layout.Directories | Where-Object { (($_.Address -eq 0) -xor ($_.Size -eq 0)) })
    Assert-CA49 ($baselinePairMismatches.Count -eq 0) 'Every baseline directory uses an all-zero or fully nonzero address/size pair.'

    $sections = @{}
    foreach ($section in $layout.Sections) { $sections[[string]$section.Name] = $section }
    foreach ($sectionName in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')) {
        Assert-CA49 ($sections.ContainsKey($sectionName)) ("Stage0 baseline contains required section '$sectionName'.")
    }
    $nonzeroDirectories = @($layout.Directories | Where-Object { $_.Address -ne 0 -or $_.Size -ne 0 } | ForEach-Object {
        [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size) }
    })
    $supportedNonzero = @($layout.Directories | Where-Object { $_.Name -in @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Index })
    $unexpectedNonzero = @($layout.Directories | Where-Object { ($_.Address -ne 0 -or $_.Size -ne 0) -and $_.Name -notin @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Name })

    # Existing guard controls: these rules are already enforced by the candidate verifier.
    Add-CA49Mutation -Name 'DirectoryCount-Below-16' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'PE32+ Stage0 contract requires the complete standard 16-entry directory table.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'PE data-directory count is less than 16.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value ([UInt32]15)
    }
    Add-CA49Mutation -Name 'OptionalHeader-Truncated-Before-16-Directories' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'SizeOfOptionalHeader is reduced below the fixed PE32+ optional-header and 16-directory minimum.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' -Mutator {
        param($bytes)
        Write-CA49U16 -Bytes $bytes -Offset ($layout.PeOffset + 20) -Value ([UInt16]239)
    }

    # Audit the count-versus-physical-array gap without moving the section table.
    $excessCount = [UInt32][Math]::Max(17,[int]$layout.DirectoryCount + 1)
    $availableDirectorySlots = [int][Math]::Floor(($layout.OptionalHeaderSize - 112) / 8)
    Assert-CA49 ([int]$excessCount -gt $availableDirectorySlots) 'The directory-count mutation truly exceeds the slots declared by SizeOfOptionalHeader.'
    Add-CA49Mutation -Name 'DirectoryCount-Exceeds-Declared-OptionalHeaderSlots' -Classification 'OPTIONAL_HEADER_EXTENT' -Rationale 'NumberOfRvaAndSizes claims at least one directory beyond the bytes declared by SizeOfOptionalHeader; the optional header still physically contains only 16 entries.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value $excessCount
    }

    # For every one of the 16 entries, test both forbidden half-zero states with one-field mutations.
    foreach ($directory in $layout.Directories) {
        $nonzeroAddress = if ($directory.Address -ne 0) { [UInt32]$directory.Address } else { [UInt32]0x1000 }
        $entryName = [string]$directory.Name
        $index = [int]$directory.Index
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        if ($index -eq 8) {
            # IMAGE_DIRECTORY_ENTRY_GLOBALPTR is exceptional: the PE format defines
            # VirtualAddress as the RVA of the global-pointer value and requires Size=0.
            Add-CA49Mutation -Name 'Directory-08-GlobalPointer-SpecValid-AddressWithZeroSize' -Classification 'SPECIAL_VALID_DIRECTORY_SHAPE' -Rationale 'The Global Ptr data-directory entry is a documented exception to paired nonzero address/size: the RVA is meaningful while Size must be zero. Point it at a raw-backed .rdata value and retain zero Size.' -BaselineBytes $baselineBytes -Expectation 'MUST_ACCEPT' -Mutator {
                param($bytes)
                Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.rdata'].Rva)
            }
        }
        else {
            Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressNonzeroSizeZero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with a nonzero address and zero size is not a valid absent/present pair for this directory type.' -BaselineBytes $baselineBytes -Mutator {
                param($bytes)
                if ($directory.Size -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value $nonzeroAddress }
                else { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]0) }
            }
        }
        Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressZeroSizeNonzero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with zero address and nonzero size is not a valid absent/present pair.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            if ($directory.Address -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1) }
            else { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]0) }
        }
    }

    # The current Stage0 profile emits only Import, Exception, Base Relocation and IAT.
    # Probe each other non-security directory using a valid, file-backed RVA but no implementation.
    foreach ($directory in $layout.Directories) {
        if ($directory.Name -in @('Import','Exception','BaseRelocation','IAT','Security')) { continue }
        if ($directory.Address -ne 0 -or $directory.Size -ne 0) { continue }
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        $index = [int]$directory.Index
        $entryName = [string]$directory.Name
        Add-CA49Mutation -Name ("UnsupportedDirectory-{0:D2}-{1}-Nonzero" -f $index,$entryName) -Classification 'UNSUPPORTED_NONZERO_DIRECTORY' -Rationale 'The compiler Stage0 image profile does not emit this optional directory; its candidate address is a real raw-backed .text RVA so the probe is not merely an out-of-range pointer.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.text'].Rva)
            Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1)
        }
    }

    $exportOffset = [int]$layout.Directories[0].Offset
    $importEntry = $layout.Directories[1]
    $idata = $sections['.idata']
    $text = $sections['.text']
    $gapRva = [UInt64]$text.Rva + [UInt64]$text.RawSize
    $nextSection = @($layout.Sections | Where-Object { [UInt64]$_.Rva -gt [UInt64]$text.Rva } | Sort-Object Rva | Select-Object -First 1)
    Assert-CA49 ($nextSection.Count -eq 1) 'A section exists after .text for a deterministic unmapped-RVA gap probe.'
    Assert-CA49 ($gapRva -lt [UInt64]$nextSection[0].Rva) 'The .text raw extent leaves a gap before the next section RVA.'

    Add-CA49Mutation -Name 'ExportDirectory-Overlaps-ImportDirectory' -Classification 'DIRECTORY_OVERLAP' -Rationale 'The Export directory is redirected into the already occupied Import directory range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$importEntry.Address)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]$importEntry.Size)
    }
    Add-CA49Mutation -Name 'ExportDirectory-Crosses-SizeOfImage' -Classification 'DIRECTORY_IMAGE_BOUNDS' -Rationale 'The candidate Export directory starts within SizeOfImage but its extent crosses the declared image end.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]($layout.SizeOfImage - 8))
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-Size32Overflow' -Classification 'DIRECTORY_ARITHMETIC' -Rationale 'The Export directory RVA plus size exceeds the 32-bit RVA address space.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]4294967280)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x40)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-NotBackedByAnySection' -Classification 'DIRECTORY_RAW_BACKING' -Rationale 'The Export directory points to the first byte after .text raw data, in a gap before the next section RVA.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$gapRva)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]1)
    }

    # Security directory uses a file offset, not an RVA.
    $securityOffset = [int]$layout.Directories[4].Offset
    $outOfFileOffset = [UInt32]([UInt64]$baselineBytes.Length + 0x1000)
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-OutsideFile' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset plus certificate size exceeds the actual file length.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value $outOfFileOffset
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]16)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-Overflow' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset and size overflow the 32-bit file-offset range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]4294967288)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49SecurityOverlayControl -BaselineBytes $baselineBytes -Layout $layout

    # Existing supported-directory checks are retained as explicit guard controls.
    Add-CA49Mutation -Name 'ImportDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Import directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Import directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$importEntry.Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'ExceptionDirectory-RVA-DoesNotMatch-Pdata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Exception directory no longer starts at .pdata.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'x64 exception directory must cover the complete .pdata runtime-function table.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[3].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'BaseRelocationDirectory-RVA-Outside-Reloc' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Base Relocation directory is moved beyond the .reloc virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Relocation directory is outside .reloc.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[5].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'IATDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported IAT directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'IAT directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[12].Offset) -Value ([UInt32]4294967280)
    }

    $compilerHashAfter = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashAfter = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $testHashAfter = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-CA49 ($compilerHashBefore -ceq $compilerHashAfter) 'Stage0 compiler source remained byte-identical.'
    Assert-CA49 ($verifierHashBefore -ceq $verifierHashAfter) 'PE verifier source remained byte-identical during the audit.'
    Assert-CA49 ($fixtureHashBefore -ceq $fixtureHashAfter) 'Fixture source remained byte-identical.'
    Assert-CA49 ($testHashBefore -ceq $testHashAfter) 'Audit test source remained byte-identical during execution.'

    $guardFailures = @($script:cases | Where-Object { $_.expectation_mismatch }).Count
    $acceptedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and $_.verifier_accepted }).Count
    $rejectedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveFailures = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveControlCount = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') }).Count
    $disposition = if ($acceptedInvalid -gt 0) { 'OPTIONAL_HEADER_OR_DIRECTORY_GAPS_CONFIRMED' } else { 'NO_OPTIONAL_HEADER_OR_DIRECTORY_GAP_REPRODUCED' }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.9-PE32-OPTIONAL-HEADER-AND-DATA-DIRECTORY-INTEGRITY'
        mode='PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
        disposition=$disposition
        repository='Sharnou/Sharnou-Compiler'
        branch=[string]$env:GITHUB_REF_NAME
        commit=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        runner_name=[string]$env:RUNNER_NAME
        windows=[ordered]@{ caption=(Get-CimInstance Win32_OperatingSystem).Caption; version=[Environment]::OSVersion.Version.ToString(); process_bits=([IntPtr]::Size * 8) }
        powershell=$PSVersionTable.PSVersion.ToString()
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        audit_test_sha256=$testHashBefore
        audit_test_sha256_after=$testHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA49Hash -Path $baselinePath)
            pe_offset=('0x{0:X8}' -f $layout.PeOffset)
            optional_header_offset=('0x{0:X8}' -f $layout.OptionalHeaderOffset)
            optional_header_size=$layout.OptionalHeaderSize
            optional_header_end=('0x{0:X8}' -f $layout.OptionalHeaderEnd)
            optional_header_sha256=(Get-CA49BytesHash -Bytes ([byte[]]$baselineBytes[$layout.OptionalHeaderOffset..($layout.OptionalHeaderEnd - 1)]))
            number_of_rva_and_sizes=$layout.DirectoryCount
            data_directory_table_end=('0x{0:X8}' -f ($layout.DirectoryOffset + 128))
            section_table_offset=('0x{0:X8}' -f $layout.SectionTableOffset)
            size_of_image=('0x{0:X8}' -f $layout.SizeOfImage)
            directories=@($layout.Directories | ForEach-Object {
                [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size); entry_file_offset=('0x{0:X8}' -f $_.Offset) }
            })
            nonzero_directories=$nonzeroDirectories
            unsupported_nonzero_directories=$unexpectedNonzero
        }
        mutation_count=$script:cases.Count
        invalid_mutations_accepted=$acceptedInvalid
        invalid_mutations_rejected=$rejectedInvalid
        known_guard_expectation_mismatches=$guardFailures
        positive_control_count=$positiveControlCount
        positive_control_failures=$positiveFailures
        assertions=([int]($script:checks + 3))
        mutations=$script:cases.ToArray()
        frozen_e3_2_reference_modified=$false
        historical_m1_m6_reference_modified=$false
    }
    $reportPath = Join-Path $buildRoot 'ca4-9-optional-header-data-directory-audit.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 20),$encoding)
    $parsed = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([string]$parsed.disposition -cne [string]$report.disposition -or
        [int]$parsed.mutation_count -ne $script:cases.Count -or
        [int]$parsed.invalid_mutations_accepted -ne $acceptedInvalid -or
        [int]$parsed.invalid_mutations_rejected -ne $rejectedInvalid -or
        [int]$parsed.known_guard_expectation_mismatches -ne $guardFailures -or
        [int]$parsed.positive_control_count -ne $positiveControlCount -or
        [int]$parsed.positive_control_failures -ne $positiveFailures -or
        [int]$parsed.assertions -ne ([int]$script:checks + 3)) {
        throw 'CA-4.9 serialized audit report does not match observed cases and assertion totals.'
    }
    $script:checks++
    Assert-CA49 ($guardFailures -eq 0) 'Every established pre-existing verifier guard rejected its malformed control with the expected diagnostic.'
    Assert-CA49 ($positiveFailures -eq 0) 'The structurally bounded Security file-offset positive control was accepted.'
    Write-Host ('CA-4.9 disposition: {0}; invalid accepted={1}; invalid rejected={2}; guard mismatches={3}; assertions={4}.' -f $disposition,$acceptedInvalid,$rejectedInvalid,$guardFailures,$script:checks)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host ('PASS: CA-4.9 pre-fix optional-header/data-directory audit completed; {0} candidate malformed variants were accepted by the unchanged verifier.' -f $acceptedInvalid)
}
catch {
    Write-Host ('CA-4.9.1 verifier repair mutation matrix failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
) {
                    $entry = $matches[2]
                    $ExpectedDiagnostic = "PE data-directory entry '$entry' has a half-zero address/size pair."
                } else { throw "No exact diagnostic mapping for mutation $Name" }
            }
            'UNSUPPORTED_NONZERO_DIRECTORY' {
                $Expectation = 'MUST_REJECT'
                if ($Name -match '^UnsupportedDirectory-[0-9]+-(.+)-Nonzero
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $changed = New-Object 'System.Collections.Generic.List[string]'
    for ($offset=0; $offset -lt $BaselineBytes.Length; $offset++) {
        if ($BaselineBytes[$offset] -ne $copy[$offset]) { $changed.Add(('0x{0:X}' -f $offset)) }
    }
    $diagnosticMatches = $true
    if (-not $actual.Accepted -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatches = $actual.Diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'MUST_REJECT') {
        $mismatch = [bool]$actual.Accepted -or (-not $diagnosticMatches)
    }
    elseif ($Expectation -eq 'MUST_ACCEPT') {
        $mismatch = [bool](-not $actual.Accepted)
    }
    $record = [pscustomobject]@{
        name=$Name
        classification=$Classification
        rationale=$Rationale
        expectation=$Expectation
        expected_rejection_diagnostic=$ExpectedDiagnostic
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        diagnostic_matches=[bool]$diagnosticMatches
        expectation_mismatch=[bool]$mismatch
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@($changed.ToArray())
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; class={2}; expected={3}.' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$Classification,$Expectation)
}
function Add-CA49SecurityOverlayControl {
    param([byte[]]$BaselineBytes,[object]$Layout)
    $minimumOffset = [UInt64]$Layout.SizeOfImage + 0x100
    $fileEnd = [UInt64]$BaselineBytes.Length
    $certificateOffset = [UInt64]([Math]::Ceiling([double][Math]::Max($minimumOffset,$fileEnd) / 8.0) * 8.0)
    if ($certificateOffset -gt [UInt64][Int32]::MaxValue - 16) { throw 'CA-4.9 synthetic certificate offset exceeds supported test file size.' }
    $totalLength = [int]($certificateOffset + 16)
    $copy = [byte[]]::new($totalLength)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    # A 16-byte WIN_CERTIFICATE framing record with a synthetic, non-cryptographic payload.
    Write-CA49U32 -Bytes $copy -Offset ([int]$certificateOffset) -Value ([UInt32]16)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 4) -Value ([UInt16]0x0200)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 6) -Value ([UInt16]0x0002)
    $payload = [System.Text.Encoding]::ASCII.GetBytes('SHARNOU!!')
    [Buffer]::BlockCopy($payload,0,$copy,[int]$certificateOffset + 8,8)
    $securityOffset = [int]$Layout.Directories[4].Offset
    Write-CA49U32 -Bytes $copy -Offset $securityOffset -Value ([UInt32]$certificateOffset)
    Write-CA49U32 -Bytes $copy -Offset ($securityOffset + 4) -Value ([UInt32]16)
    $path = Join-Path $buildRoot 'Security-FileOffset-Bounded-Overlay-Control.exe'
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $record = [pscustomobject]@{
        name='Security-FileOffset-Bounded-Overlay-Control'
        classification='POSITIVE_CONTROL'
        rationale='Security directory address is a file offset, not an RVA; a bounded WIN_CERTIFICATE framing record is appended beyond SizeOfImage. Signature cryptography is intentionally not validated by this structural parser test.'
        expectation='MUST_ACCEPT'
        expectation_mismatch=([bool](-not $actual.Accepted))
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        certificate_file_offset=('0x{0:X}' -f $certificateOffset)
        certificate_size=16
        certificate_end=('0x{0:X}' -f ($certificateOffset + 16))
        size_of_image=('0x{0:X}' -f $Layout.SizeOfImage)
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@(
            ('0x{0:X}' -f $securityOffset),
            ('0x{0:X}' -f ($securityOffset + 4))
        )
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; fileOffset=0x{2:X}, SizeOfImage=0x{3:X}.' -f $record.name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$certificateOffset,$Layout.SizeOfImage)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    Assert-CA49 (Test-Path -LiteralPath $baselinePath -PathType Leaf) 'Stage0 emitted the fresh compiler-generated baseline PE.'
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA49Layout -Bytes $baselineBytes
    $baselineVerify = Invoke-CA49Verifier -Path $baselinePath
    Assert-CA49 ([bool]$baselineVerify.Accepted) ('Clean Stage0 baseline accepted by the current verifier: ' + $baselineVerify.Diagnostic)
    Assert-CA49 ($layout.DirectoryCount -ge 16) 'Stage0 declares at least the 16 PE32+ data-directory entries.'
    Assert-CA49 ($layout.OptionalHeaderSize -ge 240) 'The complete PE32+ optional header physically contains the standard 16-entry directory table.'
    Assert-CA49 ($layout.DirectoryOffset + 128 -le $layout.OptionalHeaderEnd) 'All 16 standard directory entries are physically within SizeOfOptionalHeader.'

    $requiredNames = @('Import','Exception','BaseRelocation','IAT')
    foreach ($name in $requiredNames) {
        $entry = @($layout.Directories | Where-Object { $_.Name -eq $name })[0]
        Assert-CA49 ($entry.Address -ne 0 -and $entry.Size -gt 0) ("Stage0 expected directory '$name' is present and non-empty.")
    }
    $baselinePairMismatches = @($layout.Directories | Where-Object { (($_.Address -eq 0) -xor ($_.Size -eq 0)) })
    Assert-CA49 ($baselinePairMismatches.Count -eq 0) 'Every baseline directory uses an all-zero or fully nonzero address/size pair.'

    $sections = @{}
    foreach ($section in $layout.Sections) { $sections[[string]$section.Name] = $section }
    foreach ($sectionName in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')) {
        Assert-CA49 ($sections.ContainsKey($sectionName)) ("Stage0 baseline contains required section '$sectionName'.")
    }
    $nonzeroDirectories = @($layout.Directories | Where-Object { $_.Address -ne 0 -or $_.Size -ne 0 } | ForEach-Object {
        [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size) }
    })
    $supportedNonzero = @($layout.Directories | Where-Object { $_.Name -in @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Index })
    $unexpectedNonzero = @($layout.Directories | Where-Object { ($_.Address -ne 0 -or $_.Size -ne 0) -and $_.Name -notin @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Name })

    # Existing guard controls: these rules are already enforced by the candidate verifier.
    Add-CA49Mutation -Name 'DirectoryCount-Below-16' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'PE32+ Stage0 contract requires the complete standard 16-entry directory table.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'PE data-directory count is less than 16.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value ([UInt32]15)
    }
    Add-CA49Mutation -Name 'OptionalHeader-Truncated-Before-16-Directories' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'SizeOfOptionalHeader is reduced below the fixed PE32+ optional-header and 16-directory minimum.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' -Mutator {
        param($bytes)
        Write-CA49U16 -Bytes $bytes -Offset ($layout.PeOffset + 20) -Value ([UInt16]239)
    }

    # Audit the count-versus-physical-array gap without moving the section table.
    $excessCount = [UInt32][Math]::Max(17,[int]$layout.DirectoryCount + 1)
    $availableDirectorySlots = [int][Math]::Floor(($layout.OptionalHeaderSize - 112) / 8)
    Assert-CA49 ([int]$excessCount -gt $availableDirectorySlots) 'The directory-count mutation truly exceeds the slots declared by SizeOfOptionalHeader.'
    Add-CA49Mutation -Name 'DirectoryCount-Exceeds-Declared-OptionalHeaderSlots' -Classification 'OPTIONAL_HEADER_EXTENT' -Rationale 'NumberOfRvaAndSizes claims at least one directory beyond the bytes declared by SizeOfOptionalHeader; the optional header still physically contains only 16 entries.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value $excessCount
    }

    # For every one of the 16 entries, test both forbidden half-zero states with one-field mutations.
    foreach ($directory in $layout.Directories) {
        $nonzeroAddress = if ($directory.Address -ne 0) { [UInt32]$directory.Address } else { [UInt32]0x1000 }
        $entryName = [string]$directory.Name
        $index = [int]$directory.Index
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        if ($index -eq 8) {
            # IMAGE_DIRECTORY_ENTRY_GLOBALPTR is exceptional: the PE format defines
            # VirtualAddress as the RVA of the global-pointer value and requires Size=0.
            Add-CA49Mutation -Name 'Directory-08-GlobalPointer-SpecValid-AddressWithZeroSize' -Classification 'SPECIAL_VALID_DIRECTORY_SHAPE' -Rationale 'The Global Ptr data-directory entry is a documented exception to paired nonzero address/size: the RVA is meaningful while Size must be zero. Point it at a raw-backed .rdata value and retain zero Size.' -BaselineBytes $baselineBytes -Expectation 'MUST_ACCEPT' -Mutator {
                param($bytes)
                Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.rdata'].Rva)
            }
        }
        else {
            Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressNonzeroSizeZero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with a nonzero address and zero size is not a valid absent/present pair for this directory type.' -BaselineBytes $baselineBytes -Mutator {
                param($bytes)
                if ($directory.Size -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value $nonzeroAddress }
                else { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]0) }
            }
        }
        Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressZeroSizeNonzero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with zero address and nonzero size is not a valid absent/present pair.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            if ($directory.Address -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1) }
            else { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]0) }
        }
    }

    # The current Stage0 profile emits only Import, Exception, Base Relocation and IAT.
    # Probe each other non-security directory using a valid, file-backed RVA but no implementation.
    foreach ($directory in $layout.Directories) {
        if ($directory.Name -in @('Import','Exception','BaseRelocation','IAT','Security')) { continue }
        if ($directory.Address -ne 0 -or $directory.Size -ne 0) { continue }
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        $index = [int]$directory.Index
        $entryName = [string]$directory.Name
        Add-CA49Mutation -Name ("UnsupportedDirectory-{0:D2}-{1}-Nonzero" -f $index,$entryName) -Classification 'UNSUPPORTED_NONZERO_DIRECTORY' -Rationale 'The compiler Stage0 image profile does not emit this optional directory; its candidate address is a real raw-backed .text RVA so the probe is not merely an out-of-range pointer.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.text'].Rva)
            Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1)
        }
    }

    $exportOffset = [int]$layout.Directories[0].Offset
    $importEntry = $layout.Directories[1]
    $idata = $sections['.idata']
    $text = $sections['.text']
    $gapRva = [UInt64]$text.Rva + [UInt64]$text.RawSize
    $nextSection = @($layout.Sections | Where-Object { [UInt64]$_.Rva -gt [UInt64]$text.Rva } | Sort-Object Rva | Select-Object -First 1)
    Assert-CA49 ($nextSection.Count -eq 1) 'A section exists after .text for a deterministic unmapped-RVA gap probe.'
    Assert-CA49 ($gapRva -lt [UInt64]$nextSection[0].Rva) 'The .text raw extent leaves a gap before the next section RVA.'

    Add-CA49Mutation -Name 'ExportDirectory-Overlaps-ImportDirectory' -Classification 'DIRECTORY_OVERLAP' -Rationale 'The Export directory is redirected into the already occupied Import directory range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$importEntry.Address)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]$importEntry.Size)
    }
    Add-CA49Mutation -Name 'ExportDirectory-Crosses-SizeOfImage' -Classification 'DIRECTORY_IMAGE_BOUNDS' -Rationale 'The candidate Export directory starts within SizeOfImage but its extent crosses the declared image end.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]($layout.SizeOfImage - 8))
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-Size32Overflow' -Classification 'DIRECTORY_ARITHMETIC' -Rationale 'The Export directory RVA plus size exceeds the 32-bit RVA address space.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]4294967280)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x40)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-NotBackedByAnySection' -Classification 'DIRECTORY_RAW_BACKING' -Rationale 'The Export directory points to the first byte after .text raw data, in a gap before the next section RVA.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$gapRva)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]1)
    }

    # Security directory uses a file offset, not an RVA.
    $securityOffset = [int]$layout.Directories[4].Offset
    $outOfFileOffset = [UInt32]([UInt64]$baselineBytes.Length + 0x1000)
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-OutsideFile' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset plus certificate size exceeds the actual file length.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value $outOfFileOffset
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]16)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-Overflow' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset and size overflow the 32-bit file-offset range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]4294967288)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49SecurityOverlayControl -BaselineBytes $baselineBytes -Layout $layout

    # Existing supported-directory checks are retained as explicit guard controls.
    Add-CA49Mutation -Name 'ImportDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Import directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Import directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$importEntry.Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'ExceptionDirectory-RVA-DoesNotMatch-Pdata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Exception directory no longer starts at .pdata.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'x64 exception directory must cover the complete .pdata runtime-function table.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[3].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'BaseRelocationDirectory-RVA-Outside-Reloc' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Base Relocation directory is moved beyond the .reloc virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Relocation directory is outside .reloc.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[5].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'IATDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported IAT directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'IAT directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[12].Offset) -Value ([UInt32]4294967280)
    }

    $compilerHashAfter = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashAfter = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $testHashAfter = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-CA49 ($compilerHashBefore -ceq $compilerHashAfter) 'Stage0 compiler source remained byte-identical.'
    Assert-CA49 ($verifierHashBefore -ceq $verifierHashAfter) 'PE verifier source remained byte-identical during the audit.'
    Assert-CA49 ($fixtureHashBefore -ceq $fixtureHashAfter) 'Fixture source remained byte-identical.'
    Assert-CA49 ($testHashBefore -ceq $testHashAfter) 'Audit test source remained byte-identical during execution.'

    $guardFailures = @($script:cases | Where-Object { $_.expectation_mismatch }).Count
    $acceptedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and $_.verifier_accepted }).Count
    $rejectedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveFailures = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveControlCount = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') }).Count
    $disposition = if ($acceptedInvalid -gt 0) { 'OPTIONAL_HEADER_OR_DIRECTORY_GAPS_CONFIRMED' } else { 'NO_OPTIONAL_HEADER_OR_DIRECTORY_GAP_REPRODUCED' }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.9-PE32-OPTIONAL-HEADER-AND-DATA-DIRECTORY-INTEGRITY'
        mode='PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
        disposition=$disposition
        repository='Sharnou/Sharnou-Compiler'
        branch=[string]$env:GITHUB_REF_NAME
        commit=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        runner_name=[string]$env:RUNNER_NAME
        windows=[ordered]@{ caption=(Get-CimInstance Win32_OperatingSystem).Caption; version=[Environment]::OSVersion.Version.ToString(); process_bits=([IntPtr]::Size * 8) }
        powershell=$PSVersionTable.PSVersion.ToString()
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        audit_test_sha256=$testHashBefore
        audit_test_sha256_after=$testHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA49Hash -Path $baselinePath)
            pe_offset=('0x{0:X8}' -f $layout.PeOffset)
            optional_header_offset=('0x{0:X8}' -f $layout.OptionalHeaderOffset)
            optional_header_size=$layout.OptionalHeaderSize
            optional_header_end=('0x{0:X8}' -f $layout.OptionalHeaderEnd)
            optional_header_sha256=(Get-CA49BytesHash -Bytes ([byte[]]$baselineBytes[$layout.OptionalHeaderOffset..($layout.OptionalHeaderEnd - 1)]))
            number_of_rva_and_sizes=$layout.DirectoryCount
            data_directory_table_end=('0x{0:X8}' -f ($layout.DirectoryOffset + 128))
            section_table_offset=('0x{0:X8}' -f $layout.SectionTableOffset)
            size_of_image=('0x{0:X8}' -f $layout.SizeOfImage)
            directories=@($layout.Directories | ForEach-Object {
                [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size); entry_file_offset=('0x{0:X8}' -f $_.Offset) }
            })
            nonzero_directories=$nonzeroDirectories
            unsupported_nonzero_directories=$unexpectedNonzero
        }
        mutation_count=$script:cases.Count
        invalid_mutations_accepted=$acceptedInvalid
        invalid_mutations_rejected=$rejectedInvalid
        known_guard_expectation_mismatches=$guardFailures
        positive_control_count=$positiveControlCount
        positive_control_failures=$positiveFailures
        assertions=([int]($script:checks + 3))
        mutations=$script:cases.ToArray()
        frozen_e3_2_reference_modified=$false
        historical_m1_m6_reference_modified=$false
    }
    $reportPath = Join-Path $buildRoot 'ca4-9-1-full-mutation-matrix.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 20),$encoding)
    $parsed = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([string]$parsed.disposition -cne [string]$report.disposition -or
        [int]$parsed.mutation_count -ne $script:cases.Count -or
        [int]$parsed.invalid_mutations_accepted -ne $acceptedInvalid -or
        [int]$parsed.invalid_mutations_rejected -ne $rejectedInvalid -or
        [int]$parsed.known_guard_expectation_mismatches -ne $guardFailures -or
        [int]$parsed.positive_control_count -ne $positiveControlCount -or
        [int]$parsed.positive_control_failures -ne $positiveFailures -or
        [int]$parsed.assertions -ne ([int]$script:checks + 3)) {
        throw 'CA-4.9 serialized audit report does not match observed cases and assertion totals.'
    }
    $script:checks++
    Assert-CA49 ($guardFailures -eq 0) 'Every established pre-existing verifier guard rejected its malformed control with the expected diagnostic.'
    Assert-CA49 ($positiveFailures -eq 0) 'The structurally bounded Security file-offset positive control was accepted.'
    Write-Host ('CA-4.9 disposition: {0}; invalid accepted={1}; invalid rejected={2}; guard mismatches={3}; assertions={4}.' -f $disposition,$acceptedInvalid,$rejectedInvalid,$guardFailures,$script:checks)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host ('PASS: CA-4.9.1 complete CA-4.9 mutation matrix completed; {0} candidate malformed variants were accepted by the unchanged verifier.' -f $acceptedInvalid)
}
catch {
    Write-Host ('CA-4.9.1 verifier repair mutation matrix failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
) {
                    $entry = $matches[1]
                    if ($entry -eq 'Architecture' -or $entry -eq 'Reserved') {
                        $ExpectedDiagnostic = "Reserved PE data-directory entry '$entry' must be zero."
                    } elseif ($entry -eq 'GlobalPointer') {
                        $ExpectedDiagnostic = 'GlobalPointer data-directory Size must be zero.'
                    } else {
                        $ExpectedDiagnostic = "Stage0 PE profile does not support nonzero '$entry' data directory."
                    }
                } else { throw "No exact unsupported-directory diagnostic mapping for $Name" }
            }
            'DIRECTORY_OVERLAP' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_IMAGE_BOUNDS' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_ARITHMETIC' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'DIRECTORY_RAW_BACKING' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic="Stage0 PE profile does not support nonzero 'Export' data directory." }
            'SECURITY_FILE_BOUNDS' { $Expectation='MUST_REJECT'; $ExpectedDiagnostic='Security directory file-offset range exceeds file bounds.' }
            default { throw "CA-4.9.1 mutation lacks an acceptance policy: $Name ($Classification)" }
        }
    }
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $changed = New-Object 'System.Collections.Generic.List[string]'
    for ($offset=0; $offset -lt $BaselineBytes.Length; $offset++) {
        if ($BaselineBytes[$offset] -ne $copy[$offset]) { $changed.Add(('0x{0:X}' -f $offset)) }
    }
    $diagnosticMatches = $true
    if (-not $actual.Accepted -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatches = $actual.Diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'MUST_REJECT') {
        $mismatch = [bool]$actual.Accepted -or (-not $diagnosticMatches)
    }
    elseif ($Expectation -eq 'MUST_ACCEPT') {
        $mismatch = [bool](-not $actual.Accepted)
    }
    $record = [pscustomobject]@{
        name=$Name
        classification=$Classification
        rationale=$Rationale
        expectation=$Expectation
        expected_rejection_diagnostic=$ExpectedDiagnostic
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        diagnostic_matches=[bool]$diagnosticMatches
        expectation_mismatch=[bool]$mismatch
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@($changed.ToArray())
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; class={2}; expected={3}.' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$Classification,$Expectation)
}
function Add-CA49SecurityOverlayControl {
    param([byte[]]$BaselineBytes,[object]$Layout)
    $minimumOffset = [UInt64]$Layout.SizeOfImage + 0x100
    $fileEnd = [UInt64]$BaselineBytes.Length
    $certificateOffset = [UInt64]([Math]::Ceiling([double][Math]::Max($minimumOffset,$fileEnd) / 8.0) * 8.0)
    if ($certificateOffset -gt [UInt64][Int32]::MaxValue - 16) { throw 'CA-4.9 synthetic certificate offset exceeds supported test file size.' }
    $totalLength = [int]($certificateOffset + 16)
    $copy = [byte[]]::new($totalLength)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    # A 16-byte WIN_CERTIFICATE framing record with a synthetic, non-cryptographic payload.
    Write-CA49U32 -Bytes $copy -Offset ([int]$certificateOffset) -Value ([UInt32]16)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 4) -Value ([UInt16]0x0200)
    Write-CA49U16 -Bytes $copy -Offset ([int]$certificateOffset + 6) -Value ([UInt16]0x0002)
    $payload = [System.Text.Encoding]::ASCII.GetBytes('SHARNOU!!')
    [Buffer]::BlockCopy($payload,0,$copy,[int]$certificateOffset + 8,8)
    $securityOffset = [int]$Layout.Directories[4].Offset
    Write-CA49U32 -Bytes $copy -Offset $securityOffset -Value ([UInt32]$certificateOffset)
    Write-CA49U32 -Bytes $copy -Offset ($securityOffset + 4) -Value ([UInt32]16)
    $path = Join-Path $buildRoot 'Security-FileOffset-Bounded-Overlay-Control.exe'
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA49Verifier -Path $path
    $record = [pscustomobject]@{
        name='Security-FileOffset-Bounded-Overlay-Control'
        classification='POSITIVE_CONTROL'
        rationale='Security directory address is a file offset, not an RVA; a bounded WIN_CERTIFICATE framing record is appended beyond SizeOfImage. Signature cryptography is intentionally not validated by this structural parser test.'
        expectation='MUST_ACCEPT'
        expectation_mismatch=([bool](-not $actual.Accepted))
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        certificate_file_offset=('0x{0:X}' -f $certificateOffset)
        certificate_size=16
        certificate_end=('0x{0:X}' -f ($certificateOffset + 16))
        size_of_image=('0x{0:X}' -f $Layout.SizeOfImage)
        bytes=[long]$copy.Length
        sha256=(Get-CA49Hash -Path $path)
        changed_file_offsets=@(
            ('0x{0:X}' -f $securityOffset),
            ('0x{0:X}' -f ($securityOffset + 4))
        )
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9 {0}: verifier {1}; fileOffset=0x{2:X}, SizeOfImage=0x{3:X}.' -f $record.name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$certificateOffset,$Layout.SizeOfImage)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    Assert-CA49 (Test-Path -LiteralPath $baselinePath -PathType Leaf) 'Stage0 emitted the fresh compiler-generated baseline PE.'
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA49Layout -Bytes $baselineBytes
    $baselineVerify = Invoke-CA49Verifier -Path $baselinePath
    Assert-CA49 ([bool]$baselineVerify.Accepted) ('Clean Stage0 baseline accepted by the current verifier: ' + $baselineVerify.Diagnostic)
    Assert-CA49 ($layout.DirectoryCount -ge 16) 'Stage0 declares at least the 16 PE32+ data-directory entries.'
    Assert-CA49 ($layout.OptionalHeaderSize -ge 240) 'The complete PE32+ optional header physically contains the standard 16-entry directory table.'
    Assert-CA49 ($layout.DirectoryOffset + 128 -le $layout.OptionalHeaderEnd) 'All 16 standard directory entries are physically within SizeOfOptionalHeader.'

    $requiredNames = @('Import','Exception','BaseRelocation','IAT')
    foreach ($name in $requiredNames) {
        $entry = @($layout.Directories | Where-Object { $_.Name -eq $name })[0]
        Assert-CA49 ($entry.Address -ne 0 -and $entry.Size -gt 0) ("Stage0 expected directory '$name' is present and non-empty.")
    }
    $baselinePairMismatches = @($layout.Directories | Where-Object { (($_.Address -eq 0) -xor ($_.Size -eq 0)) })
    Assert-CA49 ($baselinePairMismatches.Count -eq 0) 'Every baseline directory uses an all-zero or fully nonzero address/size pair.'

    $sections = @{}
    foreach ($section in $layout.Sections) { $sections[[string]$section.Name] = $section }
    foreach ($sectionName in @('.text','.rdata','.idata','.reloc','.pdata','.xdata')) {
        Assert-CA49 ($sections.ContainsKey($sectionName)) ("Stage0 baseline contains required section '$sectionName'.")
    }
    $nonzeroDirectories = @($layout.Directories | Where-Object { $_.Address -ne 0 -or $_.Size -ne 0 } | ForEach-Object {
        [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size) }
    })
    $supportedNonzero = @($layout.Directories | Where-Object { $_.Name -in @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Index })
    $unexpectedNonzero = @($layout.Directories | Where-Object { ($_.Address -ne 0 -or $_.Size -ne 0) -and $_.Name -notin @('Import','Exception','BaseRelocation','IAT') } | ForEach-Object { $_.Name })

    # Existing guard controls: these rules are already enforced by the candidate verifier.
    Add-CA49Mutation -Name 'DirectoryCount-Below-16' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'PE32+ Stage0 contract requires the complete standard 16-entry directory table.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'PE data-directory count is less than 16.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value ([UInt32]15)
    }
    Add-CA49Mutation -Name 'OptionalHeader-Truncated-Before-16-Directories' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'SizeOfOptionalHeader is reduced below the fixed PE32+ optional-header and 16-directory minimum.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Expected six sections including x64 unwind tables and a complete PE32+ optional header.' -Mutator {
        param($bytes)
        Write-CA49U16 -Bytes $bytes -Offset ($layout.PeOffset + 20) -Value ([UInt16]239)
    }

    # Audit the count-versus-physical-array gap without moving the section table.
    $excessCount = [UInt32][Math]::Max(17,[int]$layout.DirectoryCount + 1)
    $availableDirectorySlots = [int][Math]::Floor(($layout.OptionalHeaderSize - 112) / 8)
    Assert-CA49 ([int]$excessCount -gt $availableDirectorySlots) 'The directory-count mutation truly exceeds the slots declared by SizeOfOptionalHeader.'
    Add-CA49Mutation -Name 'DirectoryCount-Exceeds-Declared-OptionalHeaderSlots' -Classification 'OPTIONAL_HEADER_EXTENT' -Rationale 'NumberOfRvaAndSizes claims at least one directory beyond the bytes declared by SizeOfOptionalHeader; the optional header still physically contains only 16 entries.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ($layout.OptionalHeaderOffset + 108) -Value $excessCount
    }

    # For every one of the 16 entries, test both forbidden half-zero states with one-field mutations.
    foreach ($directory in $layout.Directories) {
        $nonzeroAddress = if ($directory.Address -ne 0) { [UInt32]$directory.Address } else { [UInt32]0x1000 }
        $entryName = [string]$directory.Name
        $index = [int]$directory.Index
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        if ($index -eq 8) {
            # IMAGE_DIRECTORY_ENTRY_GLOBALPTR is exceptional: the PE format defines
            # VirtualAddress as the RVA of the global-pointer value and requires Size=0.
            Add-CA49Mutation -Name 'Directory-08-GlobalPointer-SpecValid-AddressWithZeroSize' -Classification 'SPECIAL_VALID_DIRECTORY_SHAPE' -Rationale 'The Global Ptr data-directory entry is a documented exception to paired nonzero address/size: the RVA is meaningful while Size must be zero. Point it at a raw-backed .rdata value and retain zero Size.' -BaselineBytes $baselineBytes -Expectation 'MUST_ACCEPT' -Mutator {
                param($bytes)
                Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.rdata'].Rva)
            }
        }
        else {
            Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressNonzeroSizeZero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with a nonzero address and zero size is not a valid absent/present pair for this directory type.' -BaselineBytes $baselineBytes -Mutator {
                param($bytes)
                if ($directory.Size -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value $nonzeroAddress }
                else { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]0) }
            }
        }
        Add-CA49Mutation -Name ("Directory-{0:D2}-{1}-AddressZeroSizeNonzero" -f $index,$entryName) -Classification 'DIRECTORY_ZERO_PAIR' -Rationale 'A directory with zero address and nonzero size is not a valid absent/present pair.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            if ($directory.Address -eq 0) { Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1) }
            else { Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]0) }
        }
    }

    # The current Stage0 profile emits only Import, Exception, Base Relocation and IAT.
    # Probe each other non-security directory using a valid, file-backed RVA but no implementation.
    foreach ($directory in $layout.Directories) {
        if ($directory.Name -in @('Import','Exception','BaseRelocation','IAT','Security')) { continue }
        if ($directory.Address -ne 0 -or $directory.Size -ne 0) { continue }
        $addressField = [int]$directory.Offset
        $sizeField = [int]($directory.Offset + 4)
        $index = [int]$directory.Index
        $entryName = [string]$directory.Name
        Add-CA49Mutation -Name ("UnsupportedDirectory-{0:D2}-{1}-Nonzero" -f $index,$entryName) -Classification 'UNSUPPORTED_NONZERO_DIRECTORY' -Rationale 'The compiler Stage0 image profile does not emit this optional directory; its candidate address is a real raw-backed .text RVA so the probe is not merely an out-of-range pointer.' -BaselineBytes $baselineBytes -Mutator {
            param($bytes)
            Write-CA49U32 -Bytes $bytes -Offset $addressField -Value ([UInt32]$sections['.text'].Rva)
            Write-CA49U32 -Bytes $bytes -Offset $sizeField -Value ([UInt32]1)
        }
    }

    $exportOffset = [int]$layout.Directories[0].Offset
    $importEntry = $layout.Directories[1]
    $idata = $sections['.idata']
    $text = $sections['.text']
    $gapRva = [UInt64]$text.Rva + [UInt64]$text.RawSize
    $nextSection = @($layout.Sections | Where-Object { [UInt64]$_.Rva -gt [UInt64]$text.Rva } | Sort-Object Rva | Select-Object -First 1)
    Assert-CA49 ($nextSection.Count -eq 1) 'A section exists after .text for a deterministic unmapped-RVA gap probe.'
    Assert-CA49 ($gapRva -lt [UInt64]$nextSection[0].Rva) 'The .text raw extent leaves a gap before the next section RVA.'

    Add-CA49Mutation -Name 'ExportDirectory-Overlaps-ImportDirectory' -Classification 'DIRECTORY_OVERLAP' -Rationale 'The Export directory is redirected into the already occupied Import directory range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$importEntry.Address)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]$importEntry.Size)
    }
    Add-CA49Mutation -Name 'ExportDirectory-Crosses-SizeOfImage' -Classification 'DIRECTORY_IMAGE_BOUNDS' -Rationale 'The candidate Export directory starts within SizeOfImage but its extent crosses the declared image end.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]($layout.SizeOfImage - 8))
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-Size32Overflow' -Classification 'DIRECTORY_ARITHMETIC' -Rationale 'The Export directory RVA plus size exceeds the 32-bit RVA address space.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]4294967280)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]0x40)
    }
    Add-CA49Mutation -Name 'ExportDirectory-RVA-NotBackedByAnySection' -Classification 'DIRECTORY_RAW_BACKING' -Rationale 'The Export directory points to the first byte after .text raw data, in a gap before the next section RVA.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $exportOffset -Value ([UInt32]$gapRva)
        Write-CA49U32 -Bytes $bytes -Offset ($exportOffset + 4) -Value ([UInt32]1)
    }

    # Security directory uses a file offset, not an RVA.
    $securityOffset = [int]$layout.Directories[4].Offset
    $outOfFileOffset = [UInt32]([UInt64]$baselineBytes.Length + 0x1000)
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-OutsideFile' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset plus certificate size exceeds the actual file length.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value $outOfFileOffset
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]16)
    }
    Add-CA49Mutation -Name 'SecurityDirectory-FileOffset-Overflow' -Classification 'SECURITY_FILE_BOUNDS' -Rationale 'The Security directory file offset and size overflow the 32-bit file-offset range.' -BaselineBytes $baselineBytes -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset $securityOffset -Value ([UInt32]4294967288)
        Write-CA49U32 -Bytes $bytes -Offset ($securityOffset + 4) -Value ([UInt32]0x20)
    }
    Add-CA49SecurityOverlayControl -BaselineBytes $baselineBytes -Layout $layout

    # Existing supported-directory checks are retained as explicit guard controls.
    Add-CA49Mutation -Name 'ImportDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Import directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Import directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$importEntry.Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'ExceptionDirectory-RVA-DoesNotMatch-Pdata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Exception directory no longer starts at .pdata.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'x64 exception directory must cover the complete .pdata runtime-function table.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[3].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'BaseRelocationDirectory-RVA-Outside-Reloc' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported Base Relocation directory is moved beyond the .reloc virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'Relocation directory is outside .reloc.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[5].Offset) -Value ([UInt32]4294967280)
    }
    Add-CA49Mutation -Name 'IATDirectory-RVA-Outside-Idata' -Classification 'EXISTING_GUARD_CONTROL' -Rationale 'The supported IAT directory is moved beyond the .idata virtual extent.' -BaselineBytes $baselineBytes -Expectation 'MUST_REJECT' -ExpectedDiagnostic 'IAT directory is outside .idata.' -Mutator {
        param($bytes)
        Write-CA49U32 -Bytes $bytes -Offset ([int]$layout.Directories[12].Offset) -Value ([UInt32]4294967280)
    }

    $compilerHashAfter = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashAfter = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $testHashAfter = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Assert-CA49 ($compilerHashBefore -ceq $compilerHashAfter) 'Stage0 compiler source remained byte-identical.'
    Assert-CA49 ($verifierHashBefore -ceq $verifierHashAfter) 'PE verifier source remained byte-identical during the audit.'
    Assert-CA49 ($fixtureHashBefore -ceq $fixtureHashAfter) 'Fixture source remained byte-identical.'
    Assert-CA49 ($testHashBefore -ceq $testHashAfter) 'Audit test source remained byte-identical during execution.'

    $guardFailures = @($script:cases | Where-Object { $_.expectation_mismatch }).Count
    $acceptedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and $_.verifier_accepted }).Count
    $rejectedInvalid = @($script:cases | Where-Object { $_.classification -notin @('EXISTING_GUARD_CONTROL','POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveFailures = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') -and -not $_.verifier_accepted }).Count
    $positiveControlCount = @($script:cases | Where-Object { $_.classification -in @('POSITIVE_CONTROL','SPECIAL_VALID_DIRECTORY_SHAPE') }).Count
    $disposition = if ($acceptedInvalid -gt 0) { 'OPTIONAL_HEADER_OR_DIRECTORY_GAPS_CONFIRMED' } else { 'NO_OPTIONAL_HEADER_OR_DIRECTORY_GAP_REPRODUCED' }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.9-PE32-OPTIONAL-HEADER-AND-DATA-DIRECTORY-INTEGRITY'
        mode='PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
        disposition=$disposition
        repository='Sharnou/Sharnou-Compiler'
        branch=[string]$env:GITHUB_REF_NAME
        commit=[string]$env:GITHUB_SHA
        workflow_run_id=[string]$env:GITHUB_RUN_ID
        workflow_attempt=[string]$env:GITHUB_RUN_ATTEMPT
        runner_name=[string]$env:RUNNER_NAME
        windows=[ordered]@{ caption=(Get-CimInstance Win32_OperatingSystem).Caption; version=[Environment]::OSVersion.Version.ToString(); process_bits=([IntPtr]::Size * 8) }
        powershell=$PSVersionTable.PSVersion.ToString()
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        audit_test_sha256=$testHashBefore
        audit_test_sha256_after=$testHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA49Hash -Path $baselinePath)
            pe_offset=('0x{0:X8}' -f $layout.PeOffset)
            optional_header_offset=('0x{0:X8}' -f $layout.OptionalHeaderOffset)
            optional_header_size=$layout.OptionalHeaderSize
            optional_header_end=('0x{0:X8}' -f $layout.OptionalHeaderEnd)
            optional_header_sha256=(Get-CA49BytesHash -Bytes ([byte[]]$baselineBytes[$layout.OptionalHeaderOffset..($layout.OptionalHeaderEnd - 1)]))
            number_of_rva_and_sizes=$layout.DirectoryCount
            data_directory_table_end=('0x{0:X8}' -f ($layout.DirectoryOffset + 128))
            section_table_offset=('0x{0:X8}' -f $layout.SectionTableOffset)
            size_of_image=('0x{0:X8}' -f $layout.SizeOfImage)
            directories=@($layout.Directories | ForEach-Object {
                [pscustomobject]@{ index=$_.Index; name=$_.Name; address=('0x{0:X8}' -f $_.Address); size=('0x{0:X8}' -f $_.Size); entry_file_offset=('0x{0:X8}' -f $_.Offset) }
            })
            nonzero_directories=$nonzeroDirectories
            unsupported_nonzero_directories=$unexpectedNonzero
        }
        mutation_count=$script:cases.Count
        invalid_mutations_accepted=$acceptedInvalid
        invalid_mutations_rejected=$rejectedInvalid
        known_guard_expectation_mismatches=$guardFailures
        positive_control_count=$positiveControlCount
        positive_control_failures=$positiveFailures
        assertions=([int]($script:checks + 3))
        mutations=$script:cases.ToArray()
        frozen_e3_2_reference_modified=$false
        historical_m1_m6_reference_modified=$false
    }
    $reportPath = Join-Path $buildRoot 'ca4-9-optional-header-data-directory-audit.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 20),$encoding)
    $parsed = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([string]$parsed.disposition -cne [string]$report.disposition -or
        [int]$parsed.mutation_count -ne $script:cases.Count -or
        [int]$parsed.invalid_mutations_accepted -ne $acceptedInvalid -or
        [int]$parsed.invalid_mutations_rejected -ne $rejectedInvalid -or
        [int]$parsed.known_guard_expectation_mismatches -ne $guardFailures -or
        [int]$parsed.positive_control_count -ne $positiveControlCount -or
        [int]$parsed.positive_control_failures -ne $positiveFailures -or
        [int]$parsed.assertions -ne ([int]$script:checks + 3)) {
        throw 'CA-4.9 serialized audit report does not match observed cases and assertion totals.'
    }
    $script:checks++
    Assert-CA49 ($guardFailures -eq 0) 'Every established pre-existing verifier guard rejected its malformed control with the expected diagnostic.'
    Assert-CA49 ($positiveFailures -eq 0) 'The structurally bounded Security file-offset positive control was accepted.'
    Write-Host ('CA-4.9 disposition: {0}; invalid accepted={1}; invalid rejected={2}; guard mismatches={3}; assertions={4}.' -f $disposition,$acceptedInvalid,$rejectedInvalid,$guardFailures,$script:checks)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host ('PASS: CA-4.9 pre-fix optional-header/data-directory audit completed; {0} candidate malformed variants were accepted by the unchanged verifier.' -f $acceptedInvalid)
}
catch {
    Write-Host ('CA-4.9.1 verifier repair mutation matrix failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
