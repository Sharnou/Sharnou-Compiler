[CmdletBinding()]
param(
    [string]$Action = 'Inspect',
    [string]$StateDirectory = (Join-Path $env:LOCALAPPDATA 'Sharnou\DevAgent\GfxCampaignState')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'GfxTaskJournal.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue

$schemaVersion = 'sharnou.devagent.task-journal-cli-result/1'
$allowedActions = @('Initialize', 'Inspect', 'Recover')
$exitCode = 0
$reportedOperation = [string]$Action
if ([string]::IsNullOrWhiteSpace($reportedOperation)) { $reportedOperation = '<empty>' }
if ($reportedOperation.Length -gt 80) { $reportedOperation = $reportedOperation.Substring(0, 80) }

if ($allowedActions -cnotcontains $Action) {
    $exitCode = 2
    $response = [pscustomobject][ordered]@{
        schemaVersion = $schemaVersion
        operation = $reportedOperation
        status = 'FAIL'
        exitCode = 2
        result = $null
        error = [pscustomobject][ordered]@{
            code = 'CLI_INVALID_INPUT'
            message = 'Unsupported CLI action. Allowed actions: Initialize, Inspect, Recover.'
        }
    }
}
else {
    try {
        switch ($Action) {
            'Initialize' { $result = Initialize-GfxTaskJournal -StateDirectory $StateDirectory }
            'Inspect'    { $result = Get-GfxTaskJournalStatus -StateDirectory $StateDirectory }
            'Recover'    { $result = Recover-GfxTaskJournal -StateDirectory $StateDirectory }
        }

        $response = [pscustomobject][ordered]@{
            schemaVersion = $schemaVersion
            operation = $reportedOperation
            status = 'PASS'
            exitCode = 0
            result = $result
            error = $null
        }
    }
    catch {
        $exitCode = 10
        $message = [string]$_.Exception.Message
        if ($message.Length -gt 4096) { $message = $message.Substring(0, 4096) }
        $response = [pscustomobject][ordered]@{
            schemaVersion = $schemaVersion
            operation = $reportedOperation
            status = 'FAIL'
            exitCode = 10
            result = $null
            error = [pscustomobject][ordered]@{
                code = 'JOURNAL_OPERATION_FAILED'
                message = $message
            }
        }
    }
}

$json = ConvertTo-Json -InputObject $response -Depth 24 -Compress
[Console]::Out.WriteLine($json)
exit $exitCode
