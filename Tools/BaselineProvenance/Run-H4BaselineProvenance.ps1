[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$M1M6ArchivePath,
    [Parameter(Mandatory=$true)][string]$R25R4ArchivePath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Import-Module (Join-Path $root 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1') -Force -ErrorAction Stop

try {
    foreach ($source in @($M1M6ArchivePath,$R25R4ArchivePath)) {
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw ('Source archive is missing: '+$source) }
        $item = Get-Item -LiteralPath $source -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('Source archive cannot be a reparse point: '+$source) }
    }
    $m1 = [IO.FileInfo]::new([IO.Path]::GetFullPath($M1M6ArchivePath))
    $r25 = [IO.FileInfo]::new([IO.Path]::GetFullPath($R25R4ArchivePath))
    if ($m1.Length -ne 95939) { throw 'M1-M6 archive size differs from the pinned 95,939 bytes.' }
    if ($r25.Length -ne 1526590) { throw 'R25-R4 archive size differs from the pinned 1,526,590 bytes.' }

    $out = [IO.Path]::GetFullPath($OutputDirectory)
    if (Test-Path -LiteralPath $out) { throw 'OutputDirectory already exists; use a new empty directory.' }
    $null = New-Item -ItemType Directory -Path $out -Force
    $m1InventoryPath = Join-Path $out 'M1-M6-inventory.v1.json'
    $r25InventoryPath = Join-Path $out 'R25-R4-inventory.v1.json'
    $comparisonPath = Join-Path $out 'M1-M6-vs-R25-R4-comparison.v1.json'

    $m1Parameters = @{
        ArchivePath = $M1M6ArchivePath
        ExpectedSha256 = '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'
        ExpectedSizeBytes = 95939
        ExpectedEntryCount = 126
        SidecarEntryPath = 'Sharnou-Compiler-Milestone6/SHA256SUMS.txt'
        SidecarRootPrefix = 'Sharnou-Compiler-Milestone6/'
        ExpectedSidecarSha256 = '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9'
        OutputPath = $m1InventoryPath
    }
    $r25Parameters = @{
        ArchivePath = $R25R4ArchivePath
        ExpectedSha256 = 'CA01AEACB2E35C6E8039E58F15202A01399DAEA3E0A24E7B4D357772C8EF1274'
        ExpectedSizeBytes = 1526590
        ExpectedEntryCount = 611
        OutputPath = $r25InventoryPath
    }
    $m1Inventory = New-BaselineArchiveInventory @m1Parameters
    $r25Inventory = New-BaselineArchiveInventory @r25Parameters

    if (-not $m1Inventory.sidecar.verified -or $m1Inventory.sidecar.entries -ne 125) {
        throw 'M1-M6 original sidecar did not verify exactly 125 member records.'
    }
    $comparison = Compare-BaselineArchiveInventories -LeftInventoryPath $m1InventoryPath -RightInventoryPath $r25InventoryPath -OutputPath $comparisonPath

    $expected = @{
        classification='DIFFERENT'
        leftFiles=126
        rightFiles=611
        identicalFiles=111
        changedCommonPaths=15
        leftOnlyPaths=0
        rightOnlyPaths=485
    }
    if ($comparison.classification -cne $expected.classification -or
        $comparison.counts.leftFiles -ne $expected.leftFiles -or
        $comparison.counts.rightFiles -ne $expected.rightFiles -or
        $comparison.counts.identicalFiles -ne $expected.identicalFiles -or
        $comparison.counts.changedCommonPaths -ne $expected.changedCommonPaths -or
        $comparison.counts.leftOnlyPaths -ne $expected.leftOnlyPaths -or
        $comparison.counts.rightOnlyPaths -ne $expected.rightOnlyPaths) {
        throw 'Windows inventory comparison differs from the independently reviewed expected classification and path counts.'
    }

    Write-Host 'H.4.0-E real archive provenance: PASS'
    Write-Host ('M1-M6 archive SHA-256: '+$m1Inventory.sourceArchive.sha256)
    Write-Host ('M1-M6 original sidecar SHA-256: '+$m1Inventory.sidecar.sha256)
    Write-Host ('M1-M6 sidecar members verified: '+$m1Inventory.sidecar.entries)
    Write-Host ('R25-R4 archive SHA-256: '+$r25Inventory.sourceArchive.sha256)
    Write-Host ('Archive comparison classification: '+$comparison.classification)
    Write-Host ('Identical files: '+$comparison.counts.identicalFiles)
    Write-Host ('Changed common paths: '+$comparison.counts.changedCommonPaths)
    Write-Host ('M1-M6-only paths: '+$comparison.counts.leftOnlyPaths)
    Write-Host ('R25-R4-only paths: '+$comparison.counts.rightOnlyPaths)
    Write-Host ('Evidence directory: '+$out)
    exit 0
}
catch {
    Write-Error ('H.4.0-E real archive qualification failed closed: '+$_.Exception.Message)
    exit 1
}
