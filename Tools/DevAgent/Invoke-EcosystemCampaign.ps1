[CmdletBinding()]
param(
    [string]$ManifestPath = (Join-Path $PSScriptRoot '..\..\Projects\DevAgent\EcosystemCampaign.v1.json'),
    [string]$SchemaPath = (Join-Path $PSScriptRoot '..\..\Schemas\DevAgent\EcosystemCampaign.v1.schema.json'),
    [string]$EvidencePath = '',
    [string]$OutputPath = ''
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'EcosystemCampaign.psm1') -Force

try {
    $campaign = Read-EcosystemJsonFile -Path $ManifestPath -MaximumBytes 1048576
    $schema = Read-EcosystemJsonFile -Path $SchemaPath -MaximumBytes 524288
    $schemaCheck = Test-EcosystemJsonSchema -Instance $campaign -Schema $schema
    $campaignCheck = Test-EcosystemCampaignObject -Campaign $campaign -Schema $schema

    $evidence = @()
    if (-not [string]::IsNullOrWhiteSpace($EvidencePath)) {
        $loadedEvidence = Read-EcosystemJsonFile -Path $EvidencePath -MaximumBytes 1048576
        if ($loadedEvidence -is [System.Array]) { $evidence = @($loadedEvidence) }
        else { $evidence = @($loadedEvidence) }
    }

    $plan = $null
    if ($campaignCheck.valid) {
        $plan = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $campaignCheck -EvidenceRecords $evidence
    }

    $result = [pscustomobject][ordered]@{
        schemaVersion = 'sharnou.devagent.ecosystem-validation/1'
        valid = ($schemaCheck.valid -and $campaignCheck.valid)
        schemaValidation = $schemaCheck
        campaignValidation = $campaignCheck
        plan = $plan
        evidenceRecordCount = $evidence.Count
        executionState = 'DISABLED'
        sideEffects = $(if ([string]::IsNullOrWhiteSpace($OutputPath)) { 'NONE' } else { 'REPORT_FILE_WRITTEN' })
    }
    $json = ConvertTo-EcosystemCanonicalJson $result
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $fullOutput = [System.IO.Path]::GetFullPath($OutputPath)
        $parent = [System.IO.Path]::GetDirectoryName($fullOutput)
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
            [void][System.IO.Directory]::CreateDirectory($parent)
        }
        $encoding = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($fullOutput, $json, $encoding)
    }
    [Console]::Out.Write($json)
    if (-not $result.valid) { $global:LASTEXITCODE = 2; return }
    $global:LASTEXITCODE = 0
    return
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $global:LASTEXITCODE = 10
    return
}
