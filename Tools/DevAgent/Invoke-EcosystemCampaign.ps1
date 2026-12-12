[CmdletBinding()]
param(
    [string]$ManifestPath = (Join-Path $PSScriptRoot '..\..\Projects\DevAgent\EcosystemCampaign.v1.json'),
    [string]$SchemaPath = (Join-Path $PSScriptRoot '..\..\Schemas\DevAgent\EcosystemCampaign.v1.schema.json'),
    [string]$EvidencePath = '',
    [string]$EvidenceSchemaPath = (Join-Path $PSScriptRoot '..\..\Schemas\DevAgent\EcosystemEvidenceBundle.v1.schema.json'),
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
    $referenceSnapshots = @()
    $workflowSnapshots = @()
    if (-not [string]::IsNullOrWhiteSpace($EvidencePath)) {
        $loadedBundle = Read-EcosystemJsonFile -Path $EvidencePath -MaximumBytes 4194304
        $bundleSchema = Read-EcosystemJsonFile -Path $EvidenceSchemaPath -MaximumBytes 1048576
        $bundleSchemaCheck = Test-EcosystemJsonSchema -Instance $loadedBundle -Schema $bundleSchema
        if (-not $bundleSchemaCheck.valid) { throw ('Evidence bundle schema validation failed: ' + ($bundleSchemaCheck.errors -join '; ')) }
        if ($loadedBundle -is [System.Array]) { throw 'Legacy evidence arrays are not accepted; provide a versioned evidence bundle.' }
        $bundleKeys = @($loadedBundle.PSObject.Properties | ForEach-Object { $_.Name })
        $allowedBundleKeys = @('schemaVersion','evidenceRecords','referenceSnapshots','workflowSnapshots')
        foreach ($key in $bundleKeys) {
            if ($allowedBundleKeys -cnotcontains $key) { throw "Evidence bundle contains unknown property '$key'." }
        }
        if ($loadedBundle.schemaVersion -cne 'sharnou.devagent.evidence-bundle/1') { throw 'Unsupported evidence bundle schemaVersion.' }
        foreach ($field in @('evidenceRecords','referenceSnapshots','workflowSnapshots')) {
            if ($null -eq $loadedBundle.PSObject.Properties[$field]) { throw "Evidence bundle missing required array '$field'." }
            if ($loadedBundle.PSObject.Properties[$field].Value -isnot [System.Array]) { throw "Evidence bundle '$field' must be a JSON array." }
        }
        $evidence = @($loadedBundle.evidenceRecords)
        $referenceSnapshots = @($loadedBundle.referenceSnapshots)
        $workflowSnapshots = @($loadedBundle.workflowSnapshots)
    }

    $plan = $null
    if ($campaignCheck.valid) {
        $plan = Get-EcosystemCampaignPlan -Campaign $campaign -Validation $campaignCheck -EvidenceRecords $evidence -ReferenceSnapshots $referenceSnapshots -WorkflowSnapshots $workflowSnapshots
    }

    $result = [pscustomobject][ordered]@{
        schemaVersion = 'sharnou.devagent.ecosystem-validation/1'
        valid = ($schemaCheck.valid -and $campaignCheck.valid)
        schemaValidation = $schemaCheck
        campaignValidation = $campaignCheck
        plan = $plan
        evidenceRecordCount = $evidence.Count
        referenceSnapshotCount = $referenceSnapshots.Count
        workflowSnapshotCount = $workflowSnapshots.Count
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
