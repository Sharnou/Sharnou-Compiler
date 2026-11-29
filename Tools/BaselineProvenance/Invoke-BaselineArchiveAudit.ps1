[CmdletBinding(DefaultParameterSetName='Inventory')]
param(
    [Parameter(Mandatory=$true,ParameterSetName='Inventory')][string]$ArchivePath,
    [Parameter(Mandatory=$true,ParameterSetName='Inventory')][ValidatePattern('^[A-Fa-f0-9]{64}$')][string]$ExpectedSha256,
    [Parameter(Mandatory=$true,ParameterSetName='Inventory')][long]$ExpectedSizeBytes,
    [Parameter(ParameterSetName='Inventory')][int]$ExpectedEntryCount=-1,
    [Parameter(ParameterSetName='Inventory')][string]$PathRootPrefix,
    [Parameter(ParameterSetName='Inventory')][string]$SidecarPath,
    [Parameter(ParameterSetName='Inventory')][string]$SidecarEntryPath,
    [Parameter(ParameterSetName='Inventory')][string]$SidecarRootPrefix,
    [Parameter(ParameterSetName='Inventory')][string]$ExpectedSidecarSha256,
    [Parameter(Mandatory=$true,ParameterSetName='Inventory')][string]$OutputInventoryPath,
    [Parameter(Mandatory=$true,ParameterSetName='Compare')][string]$LeftInventoryPath,
    [Parameter(Mandatory=$true,ParameterSetName='Compare')][string]$RightInventoryPath,
    [Parameter(Mandatory=$true,ParameterSetName='Compare')][string]$OutputReportPath
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'SharnouBaselineArchiveAudit.psm1') -Force -ErrorAction Stop

try {
    if ($PSCmdlet.ParameterSetName -eq 'Inventory') {
        $inventoryParameters = @{
            ArchivePath = $ArchivePath
            ExpectedSha256 = $ExpectedSha256
            ExpectedSizeBytes = $ExpectedSizeBytes
            ExpectedEntryCount = $ExpectedEntryCount
            OutputPath = $OutputInventoryPath
            PathRootPrefix = $PathRootPrefix
        }
        if ($SidecarPath -and $SidecarEntryPath) { throw 'Specify only one sidecar source.' }
        if ($SidecarPath) {
            if (-not $ExpectedSidecarSha256) { throw 'ExpectedSidecarSha256 is required when SidecarPath is provided.' }
            $inventoryParameters.SidecarPath = $SidecarPath
            $inventoryParameters.ExpectedSidecarSha256 = $ExpectedSidecarSha256
        }
        if ($SidecarEntryPath) {
            if (-not $ExpectedSidecarSha256) { throw 'ExpectedSidecarSha256 is required when SidecarEntryPath is provided.' }
            $inventoryParameters.SidecarEntryPath = $SidecarEntryPath
            $inventoryParameters.ExpectedSidecarSha256 = $ExpectedSidecarSha256
            if ($SidecarRootPrefix) { $inventoryParameters.SidecarRootPrefix = $SidecarRootPrefix }
        }
        $inventory = New-BaselineArchiveInventory @inventoryParameters
        Write-Host 'BASELINE_INVENTORY=VERIFIED'
        Write-Host ('ARCHIVE_SHA256='+$inventory.sourceArchive.sha256)
        Write-Host ('ENTRY_COUNT='+$inventory.sourceArchive.entryCount)
        Write-Host ('FILE_COUNT='+$inventory.sourceArchive.fileCount)
        Write-Host ('EXPANDED_BYTES='+$inventory.sourceArchive.totalUncompressedBytes)
        if ($inventory.sidecar) { Write-Host ('SIDECAR_SHA256='+$inventory.sidecar.sha256) }
    }
    else {
        $report = Compare-BaselineArchiveInventories -LeftInventoryPath $LeftInventoryPath -RightInventoryPath $RightInventoryPath -OutputPath $OutputReportPath
        Write-Host ('BASELINE_COMPARISON='+$report.classification)
        Write-Host ('IDENTICAL_FILES='+$report.counts.identicalFiles)
        Write-Host ('CHANGED_COMMON_PATHS='+$report.counts.changedCommonPaths)
        Write-Host ('LEFT_ONLY_PATHS='+$report.counts.leftOnlyPaths)
        Write-Host ('RIGHT_ONLY_PATHS='+$report.counts.rightOnlyPaths)
    }
}
catch {
    Write-Error ('H.4.0-E baseline audit failed closed: '+$_.Exception.Message)
    exit 1
}
