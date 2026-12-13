[CmdletBinding()]
param(
    [string]$Action = 'Inspect',
    [string]$StateDirectory = (Join-Path $env:LOCALAPPDATA 'Sharnou\DevAgent\GfxCampaignState')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
Import-Module (Join-Path $PSScriptRoot 'GfxTaskJournal.psm1') -Force

$schemaVersion = 'sharnou.devagent.task-journal-cli-result/1'
$allowedActions = @('Initialize', 'Inspect', 'Recover')
$response = $null
$exitCode = 0

try {
    if ($allowedActions -cnotcontains $Action) {
        $exitCode = 2
        throw 'Unsupported CLI action. Allowed actions: Initialize, Inspect, Recover.'
    }

    switch ($Action) {
        'Initialize' { $result = Initialize-GfxTaskJournal -StateDirectory $StateDirectory }
        'Inspect'    { $result = Get-GfxTaskJournalStatus -StateDirectory $StateDirectory }
        'Recover'    { $result = Recover-GfxTaskJournal -StateDirectory $StateDirectory }
    }

    $response = [pscustomobject][ordered]@{
        schemaVersion = $schemaVersion
        operation = $Action
        status = 'PASS'
        exitCode = 0
        result = $result
        error = $null
    }
}
catch {
    if ($exitCode -eq 0) { $exitCode = 10 }
    $response = [pscustomobject][ordered]@{
        schemaVersion = $schemaVersion
        operation = $Action
        status = 'FAIL'
        exitCode = $exitCode
        result = $null
        error = [pscustomobject][ordered]@{
            code = if ($exitCode -eq 2) { 'CLI_INVALID_INPUT' } else { 'JOURNAL_OPERATION_FAILED' }
            message = [string]$_.Exception.Message
        }
    }
}

$json = ConvertTo-Json -InputObject $response -Depth 24 -Compress
[Console]::Out.WriteLine($json)
exit $exitCode
