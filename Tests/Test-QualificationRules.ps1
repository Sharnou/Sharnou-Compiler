[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$standardPath = Join-Path $repoRoot 'Docs/SHARNOU-QUALIFICATION-AUTOMATION-STANDARD-1.1.md'
$matrixPath = Join-Path $repoRoot 'Docs/SHARNOU-QUALIFICATION-RULE-MATRIX-1.1.json'
$utf8 = New-Object System.Text.UTF8Encoding($false, $true)
$script:Passed = 0
$script:Failed = 0

function Assert-Rulebook {
    param(
        [bool] $Condition,
        [string] $Name
    )

    if ($Condition) {
        $script:Passed++
        Write-Host ("PASS: {0}" -f $Name)
    }
    else {
        $script:Failed++
        Write-Host ("FAIL: {0}" -f $Name)
    }
}

function Assert-ExactProperties {
    param(
        [object] $Value,
        [string[]] $Expected,
        [string] $Name
    )

    if ($null -eq $Value -or $Value -is [string] -or $Value -is [System.Array]) {
        Assert-Rulebook $false ("{0} is an object" -f $Name)
        return
    }

    $actual = @($Value.PSObject.Properties | ForEach-Object { [string]$_.Name })
    $missing = @($Expected | Where-Object { $actual -cnotcontains $_ })
    $extra = @($actual | Where-Object { $Expected -cnotcontains $_ })
    Assert-Rulebook ($missing.Count -eq 0 -and $extra.Count -eq 0) ("{0} has the exact property set" -f $Name)
}

foreach ($path in @($standardPath, $matrixPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw ("Required qualification artifact is missing: {0}" -f $path)
    }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        throw ("UTF-8 BOM is forbidden: {0}" -f $path)
    }
    foreach ($byte in $bytes) {
        if ($byte -eq 0) {
            throw ("NUL byte is forbidden: {0}" -f $path)
        }
    }
    $null = $utf8.GetString($bytes)
}

$standardText = [IO.File]::ReadAllText($standardPath, $utf8)
$matrixText = [IO.File]::ReadAllText($matrixPath, $utf8)
$matrix = ConvertFrom-Json -InputObject $matrixText -ErrorAction Stop

Assert-Rulebook ($matrix.schema -ceq 'sharnou.qualification-rule-matrix/1') 'matrix schema identity'
Assert-Rulebook ($matrix.standard -ceq 'SQS-1.1') 'standard version identity'
Assert-Rulebook ($matrix.status -ceq 'PROPOSED_NOT_ADOPTED') 'proposal is not silently promoted to adoption'

$rootNames = @('schema', 'standard', 'status', 'coordination_issue', 'supersedes', 'dispositions', 'matrix', 'automation_pipeline', 'repair_policy', 'authority_boundary', 'adoption', 'risk_tiers', 'aggregate_decision_table')
Assert-ExactProperties $matrix $rootNames 'matrix root'

$rules = @($matrix.matrix)
Assert-Rulebook ($rules.Count -eq 18) 'exactly 18 universal qualification rules are registered'

$expectedIds = @(1..18 | ForEach-Object { 'SQS-{0:D2}' -f $_ })
$actualIds = @($rules | ForEach-Object { [string]$_.id })
$orderedIds = $true
for ($i = 0; $i -lt $expectedIds.Count; $i++) {
    if ($actualIds[$i] -cne $expectedIds[$i]) { $orderedIds = $false }
}
Assert-Rulebook $orderedIds 'rule IDs are unique, contiguous and ordinally ordered SQS-01 through SQS-18'

$expectedRuleProperties = @('id', 'name', 'repos', 'coverage', 'gap')
$expectedRepoProperties = @('compiler_devagent', 'engine', 'ide', 'honour_war')
foreach ($rule in $rules) {
    Assert-ExactProperties $rule $expectedRuleProperties ("{0} rule object" -f $rule.id)
    Assert-ExactProperties $rule.repos $expectedRepoProperties ("{0} repository map" -f $rule.id)
    foreach ($repoKey in $expectedRepoProperties) {
        $entries = @($rule.repos.$repoKey)
        Assert-Rulebook ($entries.Count -gt 0 -and $entries -notcontains $null) ("{0} has {1} repository traceability" -f $rule.id, $repoKey)
    }
    Assert-Rulebook (-not [string]::IsNullOrWhiteSpace([string]$rule.name) -and
        -not [string]::IsNullOrWhiteSpace([string]$rule.coverage) -and
        -not [string]::IsNullOrWhiteSpace([string]$rule.gap)) ("{0} has complete descriptive metadata" -f $rule.id)
}

$ioRule = @($rules | Where-Object { $_.id -ceq 'SQS-18' })[0]
Assert-Rulebook ($ioRule.name -ceq 'Input/output contract and boundary correctness') 'SQS-18 name is canonical'
Assert-Rulebook ($ioRule.coverage -ceq 'PARTIAL_CONTRACT') 'SQS-18 remains partial contract coverage'
Assert-Rulebook ($ioRule.gap -match 'producer/consumer' -and $ioRule.gap -match 'independently validate') 'SQS-18 records producer/consumer validation gap'

$pipeline = @($matrix.automation_pipeline)
$freezeIndex = [Array]::IndexOf($pipeline, 'FREEZE_SCOPE_RISK_APPLICABILITY_AND_REQUIREMENT_TO_EVIDENCE_MAP')
$ioIndex = [Array]::IndexOf($pipeline, 'VALIDATE_TYPED_INPUT_OUTPUT_CONTRACTS_AT_EACH_PRODUCER_CONSUMER_BOUNDARY')
$metaIndex = [Array]::IndexOf($pipeline, 'META_QUALIFY_RUNNER_ORACLE_COLLECTOR_AND_DECISION_ENGINE')
Assert-Rulebook ($freezeIndex -ge 0 -and $ioIndex -eq ($freezeIndex + 1) -and $metaIndex -gt $ioIndex) 'automation validates frozen I/O contracts before verifier qualification'

$docRuleRows = [regex]::Matches($standardText, '(?m)^\| SQS-[0-9]{2} ')
Assert-Rulebook ($docRuleRows.Count -eq 18) 'Markdown rule table contains exactly 18 rule rows'
Assert-Rulebook ($standardText -match '(?m)^### SQS-18 -- Input/output contract and boundary correctness\\r?
foreach ($requiredPhrase in @(
    'Validate inputs independently at every consumer boundary',
    'Validate outputs independently against the declared output contract',
    'A failed or interrupted operation must not expose a partial authoritative output',
    'no free-form model text is accepted as an action command'
)) {
    Assert-Rulebook ($standardText.Contains($requiredPhrase)) ("standard contains I/O requirement: {0}" -f $requiredPhrase)
}

Write-Host ''
Write-Host ("Qualification rulebook checks: {0} passed; {1} failed; {2} total." -f $script:Passed, $script:Failed, ($script:Passed + $script:Failed))
if ($script:Failed -ne 0) { exit 1 }
exit 0
) 'Markdown contains the normative SQS-18 section'
foreach ($requiredPhrase in @(
    'Validate inputs independently at every consumer boundary',
    'Validate outputs independently against the declared output contract',
    'A failed or interrupted operation must not expose a partial authoritative output',
    'no free-form model text is accepted as an action command'
)) {
    Assert-Rulebook ($standardText.Contains($requiredPhrase)) ("standard contains I/O requirement: {0}" -f $requiredPhrase)
}

Write-Host ''
Write-Host ("Qualification rulebook checks: {0} passed; {1} failed; {2} total." -f $script:Passed, $script:Failed, ($script:Passed + $script:Failed))
if ($script:Failed -ne 0) { exit 1 }
exit 0
