[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$RepositoryRoot,
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter(Mandatory=$true)][string]$VerifierPath,
    [Parameter(Mandatory=$true)][string]$ManifestPath,
    [Parameter(Mandatory=$true)][string]$OutputPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($RepositoryRoot)
$VerifierPath = [IO.Path]::GetFullPath($VerifierPath)
$ManifestPath = [IO.Path]::GetFullPath($ManifestPath)
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
if (-not (Test-Path -LiteralPath $VerifierPath -PathType Leaf)) { throw "Verifier missing: $VerifierPath" }
if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) { throw "Manifest missing: $ManifestPath" }

# Positive exact-head replay in the current PowerShell host.
$positiveReport = $OutputPath + '.positive.json'
& $VerifierPath -RepositoryRoot $root -ExpectedHeadSha $ExpectedHeadSha -OutputPath $positiveReport -ManifestPath $ManifestPath
$positive = Get-Content -LiteralPath $positiveReport -Raw -Encoding UTF8 | ConvertFrom-Json
if ($positive.disposition -cne 'PASS_STATIC_SOURCE_BOUND_INVENTORY_ONLY') { throw 'Positive source inventory did not pass.' }
if ($positive.window_probe_transitive_scratch_verified -ne $true) { throw 'Positive report did not prove WindowProbe transitive scratch use.' }
if ($positive.ast_per_function_liveness_qualified -ne $false -or $positive.stack_probe_threshold_qualified -ne $false) { throw 'Static inventory improperly claims downstream frame/probe qualification.' }

$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('A4C4R11-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
$base = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$negativeResults = [System.Collections.Generic.List[object]]::new()

function New-ContractCopy {
    param([object]$InputContract)
    return ((ConvertTo-Json -InputObject $InputContract -Depth 100) | ConvertFrom-Json)
}
function Invoke-ExpectedRejection {
    param([string]$Name,[object]$Contract,[string]$ExpectedMessage)
    $fixturePath = Join-Path $tempRoot ($Name + '.json')
    $fixtureOutput = Join-Path $tempRoot ($Name + '.out.json')
    $json = ConvertTo-Json -InputObject $Contract -Depth 100
    [IO.File]::WriteAllText($fixturePath, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    $rejected = $false
    $failureMessage = ''
    try {
        & $VerifierPath -RepositoryRoot $root -ExpectedHeadSha $ExpectedHeadSha -OutputPath $fixtureOutput -ManifestPath $fixturePath | Out-Null
    } catch {
        $rejected = $true
        $failureMessage = [string]$_.Exception.Message
    }
    if (-not $rejected) { throw "Negative fixture '$Name' was unexpectedly accepted." }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedMessage) -and $failureMessage -notlike "*$ExpectedMessage*") {
        throw "Negative fixture '$Name' failed for an unexpected reason: $failureMessage"
    }
    $negativeResults.Add([pscustomobject]@{
        name = $Name
        rejected = $true
        expected_diagnostic = $ExpectedMessage
        observed_diagnostic = $failureMessage
    })
}

# Regression for the discovered defect: WindowProbe calls the scratch-backed MSG helper.
$bad = New-ContractCopy -InputContract $base
$entry = @($bad.emitter_cases | Where-Object {$_.builtin -ceq 'WindowProbe'})[0]
$entry.scratch_byte_extent = 0
$entry.aligned_extent_bytes = 0
$entry.regions = @()
Invoke-ExpectedRejection -Name 'windowprobe-zero-scratch' -Contract $bad -ExpectedMessage 'WindowProbe must reserve the shared 48-byte'

# A one-byte-short MSG interval must fail closed.
$bad = New-ContractCopy -InputContract $base
$entry = @($bad.emitter_cases | Where-Object {$_.builtin -ceq 'WindowProbe'})[0]
$entry.scratch_byte_extent = 47
$entry.aligned_extent_bytes = 48
$entry.regions[0].end_offset_exclusive_bytes = 47
Invoke-ExpectedRejection -Name 'windowprobe-truncated-msg' -Contract $bad -ExpectedMessage 'WindowProbe must reserve the shared 48-byte'

# Missing per-emitter record cannot be hidden by retaining the AST identity list.
$bad = New-ContractCopy -InputContract $base
$bad.emitter_cases = @($bad.emitter_cases | Where-Object {$_.builtin -cne 'WindowProbe'})
Invoke-ExpectedRejection -Name 'windowprobe-record-omitted' -Contract $bad -ExpectedMessage 'WindowProbe and WindowPump must each have exactly one'

# The global high-water mark is independently recomputed from the intervals.
$bad = New-ContractCopy -InputContract $base
$bad.maximum_intrinsic_scratch_bytes = 4099
Invoke-ExpectedRejection -Name 'wrong-global-scratch-extent' -Contract $bad -ExpectedMessage 'Global maximum scratch extent'


# NativeImport is an explicitly enumerated fast-path dispatch, not a switch case.
$bad = New-ContractCopy -InputContract $base
$bad.special_dispatch = @($bad.special_dispatch | Where-Object {$_.builtin -cne 'NativeImport'})
Invoke-ExpectedRejection -Name 'nativeimport-special-dispatch-omitted' -Contract $bad -ExpectedMessage 'Special non-switch dispatch inventory is incomplete.'

# The actual source switch identity set is closed.
$bad = New-ContractCopy -InputContract $base
$bad.emitter_case_ids = @($bad.emitter_case_ids | Where-Object {$_ -cne 'WindowProbe'})
Invoke-ExpectedRejection -Name 'windowprobe-identity-omitted' -Contract $bad -ExpectedMessage 'audited Emit-BuiltinCall case inventory does not match'

$report = [ordered]@{
    schema = 'sharnou.a4c4-r1.1-scratch-contract-tests.v1'
    candidate_commit = $ExpectedHeadSha.ToLowerInvariant()
    power_shell_version = [string]$PSVersionTable.PSVersion
    positive_static_inventory = 'PASS'
    negative_fixture_count = $negativeResults.Count
    negative_fixtures = @($negativeResults.ToArray())
    all_expected_rejections_observed = $true
    frame_allocator_modified = $false
    ast_per_function_planner_qualified = $false
    stack_probe_boundary_qualified = $false
    parent_c4_accepted = $false
}
$outputDirectory = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}
[IO.File]::WriteAllText($OutputPath, (ConvertTo-Json -InputObject $report -Depth 30), [Text.UTF8Encoding]::new($false))
Remove-Item -LiteralPath $tempRoot -Recurse -Force
Write-Host "PASS_A4_C4_R1_1_CONTRACT_TESTS negative=$($negativeResults.Count) PowerShell=$($PSVersionTable.PSVersion)"
