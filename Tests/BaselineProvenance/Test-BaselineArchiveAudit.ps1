[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Import-Module (Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1') -Force -ErrorAction Stop
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:Passed = 0
$script:Failed = 0
function Assert-Baseline {
    param([bool]$Condition,[string]$Name)
    if ($Condition) { $script:Passed++; Write-Host ('PASS: '+$Name) -ForegroundColor Green }
    else { $script:Failed++; Write-Host ('FAIL: '+$Name) -ForegroundColor Red }
}
function Reject-Baseline {
    param([scriptblock]$Action,[string]$Name)
    $rejected = $false
    try { & $Action | Out-Null } catch { $rejected = $true }
    Assert-Baseline $rejected $Name
}
Assert-Baseline ((ConvertTo-BaselineCanonicalCrc32 -Value '80D298B0') -ceq '80D298B0') 'CRC-32 canonicalizer accepts uppercase eight-digit hexadecimal values'
Assert-Baseline ((ConvertTo-BaselineCanonicalCrc32 -Value '80d298b0') -ceq '80D298B0') 'CRC-32 canonicalizer normalizes lowercase and uppercase hexadecimal representations'
Reject-Baseline { ConvertTo-BaselineCanonicalCrc32 -Value '80D298B' } 'CRC-32 canonicalizer rejects values that are not exactly eight hexadecimal characters'
Reject-Baseline { ConvertTo-BaselineCanonicalCrc32 -Value '80D298G0' } 'CRC-32 canonicalizer rejects non-hexadecimal characters'
function Get-TestHash {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Write-TestZip {
    param([string]$Path,[object[]]$Entries)
    $file = [IO.FileStream]::new($Path,[IO.FileMode]::Create,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $archive = [IO.Compression.ZipArchive]::new($file,[IO.Compression.ZipArchiveMode]::Create,$false)
    try {
        foreach ($spec in $Entries) {
            $entry = $archive.CreateEntry([string]$spec.Name,[IO.Compression.CompressionLevel]::Optimal)
            if ($spec.Symlink) { $entry.ExternalAttributes = -1579159552 }
            $stream = $entry.Open()
            try {
                $data = [Text.Encoding]::UTF8.GetBytes([string]$spec.Text)
                if ($data.Length -gt 0) { $stream.Write($data,0,$data.Length) }
            }
            finally { $stream.Dispose() }
        }
    }
    finally {
        $archive.Dispose()
        $file.Dispose()
    }
}
function Get-TestInventory {
    param([string]$Path,[string]$Sidecar,[string]$ExpectedSidecarHash,[int]$ExpectedCount=-1,[long]$MaxTotal=268435456)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $parameters = @{
        ArchivePath = $Path
        ExpectedSha256 = (Get-TestHash -Bytes $bytes)
        ExpectedSizeBytes = $bytes.LongLength
        ExpectedEntryCount = $ExpectedCount
        MaximumTotalUncompressedBytes = $MaxTotal
    }
    if ($Sidecar) {
        $parameters.SidecarPath = $Sidecar
        $parameters.ExpectedSidecarSha256 = $ExpectedSidecarHash
    }
    return New-BaselineArchiveInventory @parameters
}
function Write-TestBytes {
    param([string]$Path,[byte[]]$Bytes)
    [IO.File]::WriteAllBytes($Path,$Bytes)
}
function Find-TestSignature {
    param([byte[]]$Bytes,[byte[]]$Signature)
    for ($i=0; $i -le ($Bytes.Length-$Signature.Length); $i++) {
        $equal = $true
        for ($j=0; $j -lt $Signature.Length; $j++) {
            if ($Bytes[$i+$j] -ne $Signature[$j]) { $equal=$false; break }
        }
        if ($equal) { return $i }
    }
    return -1
}
function New-TestSidecar {
    param([string]$Path,[hashtable]$Files)
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($name in ($Files.Keys | Sort-Object -CaseSensitive)) {
        $hash = Get-TestHash -Bytes ([Text.Encoding]::UTF8.GetBytes([string]$Files[$name]))
        $lines.Add($hash+'  '+$name)
    }
    $text = $lines -join [Environment]::NewLine
    [IO.File]::WriteAllText($Path,$text,([Text.UTF8Encoding]::new($false)))
    return (Get-TestHash -Bytes ([IO.File]::ReadAllBytes($Path)))
}

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('sharnou-baseline-audit-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($tempRoot) | Out-Null
try {
    $validZip = Join-Path $tempRoot 'valid.zip'
    $validSidecar = Join-Path $tempRoot 'SHA256SUMS.txt'
    $validEntries = @(
        [pscustomobject]@{Name='Tests/Test-Core.ps1';Text='Write-Output "core"';Symlink=$false},
        [pscustomobject]@{Name='Tests/Fixtures/input.txt';Text='frozen-input';Symlink=$false},
        [pscustomobject]@{Name='Docs/notes.md';Text='baseline notes';Symlink=$false}
    )
    Write-TestZip -Path $validZip -Entries $validEntries
    $validFiles = @{
        'Tests/Test-Core.ps1'='Write-Output "core"'
        'Tests/Fixtures/input.txt'='frozen-input'
        'Docs/notes.md'='baseline notes'
    }
    $sidecarHash = New-TestSidecar -Path $validSidecar -Files $validFiles
    $inventory = Get-TestInventory -Path $validZip -Sidecar $validSidecar -ExpectedSidecarHash $sidecarHash -ExpectedCount 3
    Assert-Baseline ($inventory.audit.status -eq 'INVENTORY_VERIFIED' -and $inventory.sourceArchive.fileCount -eq 3 -and $inventory.sidecar.verified) 'valid archive and original sidecar produce a verified inventory'
    Assert-Baseline ($inventory.files.Count -eq 3 -and ($inventory.files | Where-Object {$_.path -eq 'Tests/Test-Core.ps1'}).role -eq 'test-script') 'inventory records all file paths and deterministic role classification'
    Assert-Baseline (($inventory.files | Where-Object {$_.path -eq 'Tests/Test-Core.ps1'}).crc32 -cmatch '^[0-9a-f]{8}$') 'archive inventory serializes CRC-32 using lowercase canonical hexadecimal'
    $roleZip = Join-Path $tempRoot 'documentation-role-classification.zip'
    Write-TestZip -Path $roleZip -Entries @(
        [pscustomobject]@{Name='ARCHITECTURE.md';Text='architecture documentation';Symlink=$false},
        [pscustomobject]@{Name='ARCHITECTURE-7C4-R3.md';Text='versioned architecture documentation';Symlink=$false},
        [pscustomobject]@{Name='TEST_PLAN.md';Text='test plan documentation';Symlink=$false},
        [pscustomobject]@{Name='TEST-PLAN-7C4-R3.md';Text='versioned test plan documentation';Symlink=$false},
        [pscustomobject]@{Name='README.md';Text='readme documentation';Symlink=$false},
        [pscustomobject]@{Name='README-7C4-R3.md';Text='versioned readme documentation';Symlink=$false}
    )
    $roleZipBytes = [IO.File]::ReadAllBytes($roleZip)
    $roleInventory = New-BaselineArchiveInventory -ArchivePath $roleZip -ExpectedSha256 (Get-TestHash -Bytes $roleZipBytes) -ExpectedSizeBytes $roleZipBytes.LongLength
    $documentationNames = @('ARCHITECTURE.md','ARCHITECTURE-7C4-R3.md','TEST_PLAN.md','README.md','README-7C4-R3.md')
    $allDocumentation = $true
    foreach ($documentationName in $documentationNames) {
        $classified = @($roleInventory.files | Where-Object {$_.path -ceq $documentationName})
        if ($classified.Count -ne 1 -or [string]$classified[0].role -cne 'documentation') { $allDocumentation = $false }
    }
    Assert-Baseline $allDocumentation 'base and version-suffixed architecture, test-plan and README Markdown files share the reference documentation role'
    $nonDocumentZip = Join-Path $tempRoot 'documentation-role-negative.zip'
    Write-TestZip -Path $nonDocumentZip -Entries @(
        [pscustomobject]@{Name='ARCHITECTURE-7C4-R3.ps1';Text='Write-Output 1';Symlink=$false},
        [pscustomobject]@{Name='TEST-PLAN-7C4-R3.md';Text='hyphenated test-plan filename outside the frozen documentation role set';Symlink=$false},
        [pscustomobject]@{Name='NOTES-7C4-R3.md';Text='unclassified notes';Symlink=$false}
    )
    $nonDocumentBytes = [IO.File]::ReadAllBytes($nonDocumentZip)
    $nonDocumentInventory = New-BaselineArchiveInventory -ArchivePath $nonDocumentZip -ExpectedSha256 (Get-TestHash -Bytes $nonDocumentBytes) -ExpectedSizeBytes $nonDocumentBytes.LongLength
    Assert-Baseline (@($nonDocumentInventory.files | Where-Object {$_.path -eq 'ARCHITECTURE-7C4-R3.ps1'})[0].role -ceq 'other' -and @($nonDocumentInventory.files | Where-Object {$_.path -eq 'TEST-PLAN-7C4-R3.md'})[0].role -ceq 'other' -and @($nonDocumentInventory.files | Where-Object {$_.path -eq 'NOTES-7C4-R3.md'})[0].role -ceq 'other') 'non-Markdown architecture files, hyphenated test-plan names and arbitrary Markdown notes remain other under the frozen role taxonomy'

    $embeddedSidecarRoot = Join-Path $tempRoot 'embedded-sidecar-root'
    $null = New-Item -ItemType Directory -Path $embeddedSidecarRoot -Force
    $embeddedSidecarDisk = Join-Path $embeddedSidecarRoot 'SHA256SUMS.txt'
    $embeddedFiles = @{
        'Test-Core.ps1'='Write-Output "embedded"'
        'Fixtures/input.txt'='embedded-input'
    }
    $embeddedSidecarHash = New-TestSidecar -Path $embeddedSidecarDisk -Files $embeddedFiles
    $embeddedSidecarText = [IO.File]::ReadAllText($embeddedSidecarDisk)
    $embeddedZip = Join-Path $tempRoot 'embedded-sidecar.zip'
    Write-TestZip -Path $embeddedZip -Entries @(
        [pscustomobject]@{Name='Root/Test-Core.ps1';Text='Write-Output "embedded"';Symlink=$false},
        [pscustomobject]@{Name='Root/Fixtures/input.txt';Text='embedded-input';Symlink=$false},
        [pscustomobject]@{Name='Root/SHA256SUMS.txt';Text=$embeddedSidecarText;Symlink=$false}
    )
    $embeddedBytes = [IO.File]::ReadAllBytes($embeddedZip)
    $embeddedInventory = New-BaselineArchiveInventory -ArchivePath $embeddedZip -ExpectedSha256 (Get-TestHash -Bytes $embeddedBytes) -ExpectedSizeBytes $embeddedBytes.LongLength -SidecarEntryPath 'Root/SHA256SUMS.txt' -PathRootPrefix 'Root/' -ExpectedSidecarSha256 $embeddedSidecarHash
    Assert-Baseline ($embeddedInventory.sidecar.verified -and $embeddedInventory.sidecar.entries -eq 2 -and $embeddedInventory.sidecar.entryPath -eq 'Root/SHA256SUMS.txt') 'original SHA256SUMS embedded in source archive is independently verified'
    Assert-Baseline (@($embeddedInventory.files | Where-Object {$_.path -eq 'Test-Core.ps1'}).Count -eq 1 -and $embeddedInventory.audit.pathRootPrefix -eq 'Root/') 'archive root prefix is stripped only from canonical comparison paths'
    $unprefixedZip = Join-Path $tempRoot 'unprefixed-sidecar.zip'
    Write-TestZip -Path $unprefixedZip -Entries @(
        [pscustomobject]@{Name='Test-Core.ps1';Text='Write-Output "embedded"';Symlink=$false},
        [pscustomobject]@{Name='Fixtures/input.txt';Text='embedded-input';Symlink=$false},
        [pscustomobject]@{Name='SHA256SUMS.txt';Text=$embeddedSidecarText;Symlink=$false}
    )
    $unprefixedBytes = [IO.File]::ReadAllBytes($unprefixedZip)
    $unprefixedInventory = New-BaselineArchiveInventory -ArchivePath $unprefixedZip -ExpectedSha256 (Get-TestHash -Bytes $unprefixedBytes) -ExpectedSizeBytes $unprefixedBytes.LongLength -SidecarEntryPath 'SHA256SUMS.txt' -ExpectedSidecarSha256 $embeddedSidecarHash
    $embeddedInventoryOne = Join-Path $tempRoot 'embedded-root-inventory.json'
    $unprefixedInventoryOne = Join-Path $tempRoot 'unprefixed-inventory.json'
    [IO.File]::WriteAllText($embeddedInventoryOne,(ConvertTo-Json -InputObject $embeddedInventory -Depth 12),([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($unprefixedInventoryOne,(ConvertTo-Json -InputObject $unprefixedInventory -Depth 12),([Text.UTF8Encoding]::new($false)))
    $rootStripComparison = Compare-BaselineArchiveInventories -LeftInventoryPath $embeddedInventoryOne -RightInventoryPath $unprefixedInventoryOne
    Assert-Baseline ($rootStripComparison.classification -eq 'IDENTICAL' -and $rootStripComparison.counts.identicalFiles -eq 3) 'root-prefixed M1-M6 inventory compares against its normalized unprefixed view'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $embeddedZip -ExpectedSha256 (Get-TestHash -Bytes $embeddedBytes) -ExpectedSizeBytes $embeddedBytes.LongLength -SidecarEntryPath 'Root/SHA256SUMS.txt' -PathRootPrefix 'Root/' -ExpectedSidecarSha256 ('f'*64) } 'embedded original sidecar digest mismatch is rejected'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $embeddedZip -ExpectedSha256 (Get-TestHash -Bytes $embeddedBytes) -ExpectedSizeBytes $embeddedBytes.LongLength -SidecarEntryPath 'Root/SHA256SUMS.txt' -PathRootPrefix 'WrongRoot/' -ExpectedSidecarSha256 $embeddedSidecarHash } 'embedded sidecar rejects a member outside the configured source root'
    Assert-Baseline ($inventory.sourceArchive.sha256 -eq (Get-TestHash -Bytes ([IO.File]::ReadAllBytes($validZip)))) 'archive SHA-256 is computed from the exact source bytes'
    $inventoryPaths = [string[]]@($inventory.entries | ForEach-Object { $_.path })
    $ordinalPaths = [string[]]@($inventoryPaths)
    [Array]::Sort($ordinalPaths,[StringComparer]::Ordinal)
    Assert-Baseline (($inventoryPaths -join '|') -ceq ($ordinalPaths -join '|')) 'inventory entries are serialized in ordinal path order'
    Assert-Baseline (($inventory.files | Where-Object {$_.path -eq 'Tests/Fixtures/input.txt'}).sha256 -eq (Get-TestHash -Bytes ([Text.Encoding]::UTF8.GetBytes('frozen-input')))) 'uncompressed member SHA-256 is computed from member bytes'

    $wrongHashParams = @{
        ArchivePath=$validZip; ExpectedSha256=('a'*64); ExpectedSizeBytes=([IO.FileInfo]$validZip).Length
    }
    Reject-Baseline { New-BaselineArchiveInventory @wrongHashParams } 'archive SHA-256 mismatch is fail-closed'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes 1 } 'archive byte-length mismatch is fail-closed'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -ExpectedEntryCount 4 } 'entry-count mismatch is fail-closed'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -MaximumTotalUncompressedBytes 4 } 'aggregate expansion limit is enforced'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -MaximumArchiveBytes 32 } 'compressed archive size limit is enforced'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -MaximumEntryBytes 4 } 'individual expanded member limit is enforced'
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $validSidecar -ExpectedSidecarSha256 ('b'*64) } 'original sidecar digest mismatch is fail-closed'

    $badMemberSidecar = Join-Path $tempRoot 'bad-member-SHA256SUMS.txt'
    [IO.File]::WriteAllText($badMemberSidecar,(('0'*64)+'  Tests/Test-Core.ps1'+[Environment]::NewLine), ([Text.UTF8Encoding]::new($false)))
    $badMemberSidecarHash = Get-TestHash -Bytes ([IO.File]::ReadAllBytes($badMemberSidecar))
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $badMemberSidecar -ExpectedSidecarSha256 $badMemberSidecarHash } 'sidecar member hash mismatch is rejected'
    $missingSidecar = Join-Path $tempRoot 'missing-SHA256SUMS.txt'
    [IO.File]::WriteAllText($missingSidecar,((Get-TestHash -Bytes ([Text.Encoding]::UTF8.GetBytes('Write-Output "core"')))+'  Tests/Test-Core.ps1'),([Text.UTF8Encoding]::new($false)))
    $missingSidecarHash = Get-TestHash -Bytes ([IO.File]::ReadAllBytes($missingSidecar))
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $missingSidecar -ExpectedSidecarSha256 $missingSidecarHash } 'sidecar omission of archive members is rejected'
    $malformedSidecar = Join-Path $tempRoot 'malformed-SHA256SUMS.txt'
    [IO.File]::WriteAllText($malformedSidecar,'not-a-valid-sha256-line',([Text.UTF8Encoding]::new($false)))
    $malformedSidecarHash = Get-TestHash -Bytes ([IO.File]::ReadAllBytes($malformedSidecar))
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $malformedSidecar -ExpectedSidecarSha256 $malformedSidecarHash } 'malformed SHA256 sidecar syntax is rejected'
    $extraSidecar = Join-Path $tempRoot 'extra-SHA256SUMS.txt'
    $allValidLines = @()
    foreach ($name in $validFiles.Keys) {
        $allValidLines += (Get-TestHash -Bytes ([Text.Encoding]::UTF8.GetBytes([string]$validFiles[$name])))+'  '+$name
    }
    $allValidLines += (('c'*64)+'  Tests/not-in-archive.txt')
    [IO.File]::WriteAllText($extraSidecar,($allValidLines -join [Environment]::NewLine),([Text.UTF8Encoding]::new($false)))
    $extraSidecarHash = Get-TestHash -Bytes ([IO.File]::ReadAllBytes($extraSidecar))
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $extraSidecar -ExpectedSidecarSha256 $extraSidecarHash } 'sidecar entries absent from the ZIP are rejected'

    $duplicateSidecar = Join-Path $tempRoot 'duplicate-SHA256SUMS.txt'
    $line = (Get-TestHash -Bytes ([Text.Encoding]::UTF8.GetBytes('Write-Output "core"')))+'  Tests/Test-Core.ps1'
    [IO.File]::WriteAllText($duplicateSidecar,$line+[Environment]::NewLine+$line,([Text.UTF8Encoding]::new($false)))
    $duplicateSidecarHash = Get-TestHash -Bytes ([IO.File]::ReadAllBytes($duplicateSidecar))
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $validZip -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -SidecarPath $duplicateSidecar -ExpectedSidecarSha256 $duplicateSidecarHash } 'duplicate sidecar paths are rejected'

    $badNames = @(
        '../escape.txt','/rooted.txt','C:/drive.txt','folder/file:stream','Tests/CON.txt',
        'Tests/space. ','Tests/dot.','Tests//empty.txt','Tests/./dot.txt','Tests/../up.txt',
        'Tests\windows-separator.txt','Tests/LPT1.log'
    )
    foreach ($badName in $badNames) {
        $badZip = Join-Path $tempRoot ('bad-'+[guid]::NewGuid().ToString('N')+'.zip')
        Write-TestZip -Path $badZip -Entries @([pscustomobject]@{Name=$badName;Text='x';Symlink=$false})
        $badBytes = [IO.File]::ReadAllBytes($badZip)
        $badSha = Get-TestHash -Bytes $badBytes
        Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $badZip -ExpectedSha256 $badSha -ExpectedSizeBytes $badBytes.LongLength } ('unsafe ZIP path rejected: '+$badName)
    }

    $directoryZip = Join-Path $tempRoot 'directory-entry.zip'
    Write-TestZip -Path $directoryZip -Entries @(
        [pscustomobject]@{Name='Empty/';Text='';Symlink=$false},
        [pscustomobject]@{Name='Files/a.txt';Text='a';Symlink=$false}
    )
    $directoryBytes = [IO.File]::ReadAllBytes($directoryZip)
    $directoryInventory = New-BaselineArchiveInventory -ArchivePath $directoryZip -ExpectedSha256 (Get-TestHash -Bytes $directoryBytes) -ExpectedSizeBytes $directoryBytes.LongLength
    Assert-Baseline ($directoryInventory.sourceArchive.entryCount -eq 2 -and $directoryInventory.sourceArchive.fileCount -eq 1 -and @($directoryInventory.entries | Where-Object {$_.isDirectory}).Count -eq 1) 'directory records are retained separately from regular file members'

    $duplicateZip = Join-Path $tempRoot 'duplicate.zip'
    Write-TestZip -Path $duplicateZip -Entries @(
        [pscustomobject]@{Name='Tests/same.txt';Text='one';Symlink=$false},
        [pscustomobject]@{Name='Tests/same.txt';Text='two';Symlink=$false}
    )
    $duplicateBytes = [IO.File]::ReadAllBytes($duplicateZip)
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $duplicateZip -ExpectedSha256 (Get-TestHash -Bytes $duplicateBytes) -ExpectedSizeBytes $duplicateBytes.LongLength } 'duplicate central-directory member names are rejected'

    $caseZip = Join-Path $tempRoot 'case-collision.zip'
    Write-TestZip -Path $caseZip -Entries @(
        [pscustomobject]@{Name='Tests/Case.txt';Text='one';Symlink=$false},
        [pscustomobject]@{Name='tests/case.TXT';Text='two';Symlink=$false}
    )
    $caseBytes = [IO.File]::ReadAllBytes($caseZip)
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $caseZip -ExpectedSha256 (Get-TestHash -Bytes $caseBytes) -ExpectedSizeBytes $caseBytes.LongLength } 'Windows case-insensitive path collisions are rejected'

    $crcZip = Join-Path $tempRoot 'crc-corrupt.zip'
    Copy-Item -LiteralPath $validZip -Destination $crcZip
    $crcBytes = [IO.File]::ReadAllBytes($crcZip)
    $localSignature = Find-TestSignature -Bytes $crcBytes -Signature ([byte[]](0x50,0x4B,0x03,0x04))
    $dataOffset = $localSignature+30+[BitConverter]::ToUInt16($crcBytes,$localSignature+26)+[BitConverter]::ToUInt16($crcBytes,$localSignature+28)
    $crcBytes[$dataOffset] = [byte]0xFF
    Write-TestBytes -Path $crcZip -Bytes $crcBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $crcZip -ExpectedSha256 (Get-TestHash -Bytes $crcBytes) -ExpectedSizeBytes $crcBytes.LongLength } 'corrupted member data fails CRC/decompression validation'

    $crcFieldZip = Join-Path $tempRoot 'crc-field-corrupt.zip'
    Copy-Item -LiteralPath $validZip -Destination $crcFieldZip
    $crcFieldBytes = [IO.File]::ReadAllBytes($crcFieldZip)
    $crcLocalAt = Find-TestSignature -Bytes $crcFieldBytes -Signature ([byte[]](0x50,0x4B,0x03,0x04))
    $crcCentralAt = Find-TestSignature -Bytes $crcFieldBytes -Signature ([byte[]](0x50,0x4B,0x01,0x02))
    $crcFieldBytes[$crcLocalAt+14] = [byte]([int]$crcFieldBytes[$crcLocalAt+14] -bxor 1)
    $crcFieldBytes[$crcCentralAt+16] = [byte]([int]$crcFieldBytes[$crcCentralAt+16] -bxor 1)
    Write-TestBytes -Path $crcFieldZip -Bytes $crcFieldBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $crcFieldZip -ExpectedSha256 (Get-TestHash -Bytes $crcFieldBytes) -ExpectedSizeBytes $crcFieldBytes.LongLength } 'CRC-32 mismatch is detected independently of DEFLATE corruption'

    $truncatedZip = Join-Path $tempRoot 'truncated.zip'
    $truncatedBytes = [byte[]]::new($crcBytes.Length-8)
    [Array]::Copy($crcBytes,$truncatedBytes,$truncatedBytes.Length)
    Write-TestBytes -Path $truncatedZip -Bytes $truncatedBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $truncatedZip -ExpectedSha256 (Get-TestHash -Bytes $truncatedBytes) -ExpectedSizeBytes $truncatedBytes.LongLength } 'truncated EOCD and ZIP structures are rejected'

    $badMethodZip = Join-Path $tempRoot 'bad-method.zip'
    Copy-Item -LiteralPath $validZip -Destination $badMethodZip
    $badMethodBytes = [IO.File]::ReadAllBytes($badMethodZip)
    $localAt = Find-TestSignature -Bytes $badMethodBytes -Signature ([byte[]](0x50,0x4B,0x03,0x04))
    $centralAt = Find-TestSignature -Bytes $badMethodBytes -Signature ([byte[]](0x50,0x4B,0x01,0x02))
    [BitConverter]::GetBytes([UInt16]12).CopyTo($badMethodBytes,$localAt+8)
    [BitConverter]::GetBytes([UInt16]12).CopyTo($badMethodBytes,$centralAt+10)
    Write-TestBytes -Path $badMethodZip -Bytes $badMethodBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $badMethodZip -ExpectedSha256 (Get-TestHash -Bytes $badMethodBytes) -ExpectedSizeBytes $badMethodBytes.LongLength } 'unsupported compression methods are rejected'

    $symlinkZip = Join-Path $tempRoot 'symlink.zip'
    Write-TestZip -Path $symlinkZip -Entries @([pscustomobject]@{Name='Tests/link';Text='target';Symlink=$false})
    $symlinkBytes = [IO.File]::ReadAllBytes($symlinkZip)
    $symlinkCentral = Find-TestSignature -Bytes $symlinkBytes -Signature ([byte[]](0x50,0x4B,0x01,0x02))
    [BitConverter]::GetBytes([UInt16]0x0314).CopyTo($symlinkBytes,$symlinkCentral+4)
    [BitConverter]::GetBytes([int]-1577123840).CopyTo($symlinkBytes,$symlinkCentral+38)
    Write-TestBytes -Path $symlinkZip -Bytes $symlinkBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $symlinkZip -ExpectedSha256 (Get-TestHash -Bytes $symlinkBytes) -ExpectedSizeBytes $symlinkBytes.LongLength } 'Unix symlink entries are rejected'

    $mismatchLocalZip = Join-Path $tempRoot 'local-name-mismatch.zip'
    Copy-Item -LiteralPath $validZip -Destination $mismatchLocalZip
    $mismatchBytes = [IO.File]::ReadAllBytes($mismatchLocalZip)
    $mismatchLocal = Find-TestSignature -Bytes $mismatchBytes -Signature ([byte[]](0x50,0x4B,0x03,0x04))
    $mismatchBytes[$mismatchLocal+30] = [byte]([int]$mismatchBytes[$mismatchLocal+30] -bxor 1)
    Write-TestBytes -Path $mismatchLocalZip -Bytes $mismatchBytes
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $mismatchLocalZip -ExpectedSha256 (Get-TestHash -Bytes $mismatchBytes) -ExpectedSizeBytes $mismatchBytes.LongLength } 'local-header and central-directory filename mismatch is rejected'

    $inventoryOne = Join-Path $tempRoot 'inventory-one.json'
    $inventoryCopy = Join-Path $tempRoot 'inventory-copy.json'
    $inventoryDoc = ConvertTo-Json -InputObject $inventory -Depth 12
    [IO.File]::WriteAllText($inventoryOne,$inventoryDoc,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($inventoryCopy,$inventoryDoc,([Text.UTF8Encoding]::new($false)))
    $sameReport = Compare-BaselineArchiveInventories -LeftInventoryPath $inventoryOne -RightInventoryPath $inventoryCopy
    Assert-Baseline ($sameReport.classification -eq 'IDENTICAL' -and $sameReport.counts.identicalFiles -eq 3) 'identical inventories classify as IDENTICAL'

    $docsLeft = [pscustomobject]@{schemaVersion=1;sourceArchive=[pscustomobject]@{sha256=('1'*64)};files=@([pscustomobject]@{path='Docs/a.md';sha256=('a'*64);byteLength=1;role='documentation'})}
    $docsRight = [pscustomobject]@{schemaVersion=1;sourceArchive=[pscustomobject]@{sha256=('2'*64)};files=@([pscustomobject]@{path='Docs/a.md';sha256=('b'*64);byteLength=1;role='documentation'})}
    $docsLeftPath = Join-Path $tempRoot 'docs-left.json'
    $docsRightPath = Join-Path $tempRoot 'docs-right.json'
    [IO.File]::WriteAllText($docsLeftPath,(ConvertTo-Json -InputObject $docsLeft -Depth 8),([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($docsRightPath,(ConvertTo-Json -InputObject $docsRight -Depth 8),([Text.UTF8Encoding]::new($false)))
    $docsReport = Compare-BaselineArchiveInventories -LeftInventoryPath $docsLeftPath -RightInventoryPath $docsRightPath
    Assert-Baseline ($docsReport.classification -eq 'EQUIVALENT-CANDIDATE' -and $docsReport.ownerReviewRequired) 'documentation-only differences require owner review and remain provisional'

    $testLeft = [pscustomobject]@{schemaVersion=1;sourceArchive=[pscustomobject]@{sha256=('1'*64)};files=@([pscustomobject]@{path='Tests/Test.ps1';sha256=('a'*64);byteLength=1;role='test-script'})}
    $testRight = [pscustomobject]@{schemaVersion=1;sourceArchive=[pscustomobject]@{sha256=('2'*64)};files=@([pscustomobject]@{path='Tests/Test.ps1';sha256=('b'*64);byteLength=1;role='test-script'})}
    [IO.File]::WriteAllText($docsLeftPath,(ConvertTo-Json -InputObject $testLeft -Depth 8),([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($docsRightPath,(ConvertTo-Json -InputObject $testRight -Depth 8),([Text.UTF8Encoding]::new($false)))
    $testReport = Compare-BaselineArchiveInventories -LeftInventoryPath $docsLeftPath -RightInventoryPath $docsRightPath
    Assert-Baseline ($testReport.classification -eq 'DIFFERENT') 'changed frozen test scripts classify as DIFFERENT'

    $emptyZip = Join-Path $tempRoot 'empty-archive.zip'
    Write-TestZip -Path $emptyZip -Entries @()
    $emptyBytes = [IO.File]::ReadAllBytes($emptyZip)
    $emptyInventory = New-BaselineArchiveInventory -ArchivePath $emptyZip -ExpectedSha256 (Get-TestHash -Bytes $emptyBytes) -ExpectedSizeBytes $emptyBytes.LongLength
    $emptyInventoryOne = Join-Path $tempRoot 'empty-inventory-one.json'
    $emptyInventoryTwo = Join-Path $tempRoot 'empty-inventory-two.json'
    [IO.File]::WriteAllText($emptyInventoryOne,(ConvertTo-Json -InputObject $emptyInventory -Depth 12),([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($emptyInventoryTwo,(ConvertTo-Json -InputObject $emptyInventory -Depth 12),([Text.UTF8Encoding]::new($false)))
    $emptyReport = Compare-BaselineArchiveInventories -LeftInventoryPath $emptyInventoryOne -RightInventoryPath $emptyInventoryTwo
    Assert-Baseline ($emptyReport.classification -eq 'IDENTICAL' -and $emptyReport.counts.leftFiles -eq 0 -and $emptyReport.counts.rightFiles -eq 0) 'empty deterministic inventories compare without binding errors'

    $unsafeOutput = Join-Path $tempRoot 'overwrite-source.zip'
    Copy-Item -LiteralPath $validZip -Destination $unsafeOutput
    Reject-Baseline { New-BaselineArchiveInventory -ArchivePath $unsafeOutput -ExpectedSha256 $inventory.sourceArchive.sha256 -ExpectedSizeBytes $inventory.sourceArchive.byteLength -OutputPath $unsafeOutput } 'inventory writer cannot overwrite the archive source'

    Write-Host ''
    Write-Host ('H.4.0-E.1 archive provenance tests: {0} passed, {1} failed, {2} total.' -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
    exit 0
}
finally {
    if (Test-Path -LiteralPath $tempRoot -PathType Container) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
