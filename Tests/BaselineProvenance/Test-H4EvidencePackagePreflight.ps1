Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Assert-H4Preflight {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    Write-Host ('PASS: '+$Message)
}

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$manifestPath = Join-Path $PSScriptRoot 'windows-real-archive-evidence.v1.json'
$runnerPath = Join-Path $repoRoot 'Tools\BaselineProvenance\Invoke-H4EvidencePackage.ps1'
$modulePath = Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'E.2 evidence manifest is missing.' }
if (-not (Test-Path -LiteralPath $runnerPath -PathType Leaf)) { throw 'E.2 evidence intake runner is missing.' }
if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) { throw 'E.2 archive audit module is missing.' }

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
Assert-H4Preflight ([string]$manifest.milestone -ceq 'H.4.0-E.2') 'manifest identifies H.4.0-E.2'
Assert-H4Preflight ([string]$manifest.evidence_state.e1_2_windows_qualification -ceq 'PASS') 'E.1.2 exact-head Windows qualification is passed'
Assert-H4Preflight ([string]$manifest.evidence_state.e1_2_exact_head -ceq 'bfe73f4cedb59231e9814fc1bf21daff6ba3a17a') 'E.1.2 source SHA is pinned'
Assert-H4Preflight ([string]$manifest.evidence_state.e1_2_push_run -ceq '46287574946') 'E.1.2 push workflow is recorded'
Assert-H4Preflight ([string]$manifest.evidence_state.e1_2_pr_run -ceq '46287579663') 'E.1.2 PR workflow is recorded'
Assert-H4Preflight ([string]$manifest.evidence_package.filename -ceq 'H4.0-E-Archive-Evidence-Package-20261129.zip') 'evidence package filename is pinned'
Assert-H4Preflight ([long]$manifest.evidence_package.size_bytes -eq 1639853) 'evidence package byte length is pinned'
Assert-H4Preflight ([string]$manifest.evidence_package.sha256 -ceq '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6') 'evidence package SHA-256 is pinned'
Assert-H4Preflight ([long]$manifest.inputs.m1_m6.size_bytes -eq 95939) 'M1-M6 nested archive byte length is pinned'
Assert-H4Preflight ([long]$manifest.inputs.m1_m6.embedded_sidecar.size_bytes -eq 12820) 'original M1-M6 sidecar byte length is pinned'
Assert-H4Preflight ([long]$manifest.inputs.r25_r4.size_bytes -eq 1526590) 'R25-R4 nested archive byte length is pinned'
$expectedPackageUrl = 'https://github.com/user-attachments/files/35580025/H4.0-E-Archive-Evidence-Package-20261129.zip'
Assert-H4Preflight ([string]$manifest.evidence_package.package_download_url -ceq $expectedPackageUrl) 'exact GitHub attachment URL is pinned'
$allowedHosts = @($manifest.evidence_package.allowed_download_hosts | ForEach-Object { ([string]$_).ToLowerInvariant() } | Sort-Object -Unique)
Assert-H4Preflight (($allowedHosts -join ',') -ceq 'github.com,objects.githubusercontent.com') 'attachment and object-storage hosts are exact and allow-listed'
Assert-H4Preflight ([int]$manifest.evidence_package.download_redirect_policy.max_redirects -eq 1) 'attachment download permits at most one redirect'
Assert-H4Preflight ([string]$manifest.evidence_package.download_redirect_policy.initial_path -ceq '/user-attachments/files/35580025/H4.0-E-Archive-Evidence-Package-20261129.zip') 'attachment URL path and immutable file ID are pinned'
Assert-H4Preflight ([string]$manifest.evidence_state.h4_0_f -ceq 'CLOSED_NOT_STARTED') 'H.4.0-F remains closed'
$e2State = [string]$manifest.evidence_state.e2_windows_audit
Assert-H4Preflight (($e2State -ceq 'READY_FOR_EXACT_HEAD_WINDOWS_EXECUTION') -or ($e2State -ceq 'PASS_EXACT_HEAD_8F3C281EEE24CCC9564216A31A70EDB024020B99')) 'E.2 package publication is pinned and the real-archive gate is either ready or has a separately recorded exact-head Windows acceptance'

$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($runnerPath,[ref]$tokens,[ref]$errors) | Out-Null
$parseErrorSummary = @($errors | ForEach-Object { 'line '+[string]$_.Extent.StartLineNumber+': '+[string]$_.Message }) -join '; '
Assert-H4Preflight ($errors.Count -eq 0) ('E.2 evidence intake runner parses under Windows PowerShell 5.1; parser errors: '+$parseErrorSummary)

$runnerText = Get-Content -LiteralPath $runnerPath -Raw
$requiredContracts = @(
    'AllowAutoRedirect = $false',
    '$observedMediaType = [string]$response.ContentType',
    'source_media_type = $observedMediaType',
    'final_download_host = $requestUri.DnsSafeHost.ToLowerInvariant()',
    'download_redirects = [int]$redirectCount',
    'H4-E2-failure-report.v1.json',
    '$outputDirectoryCreated = $true',
    'if ($outputDirectoryCreated -and $null -ne $outputFull'
    'package_sha256_verified = [bool]$packageHashVerified',
    '$maximumRedirects = 1',
    'objects.githubusercontent.com',
    'redirectCount',
    'Evidence package redirect target is not the approved objects.githubusercontent.com host.',
    'Proxy = $null',
    'UseDefaultCredentials = $false',
    '[IO.FileMode]::CreateNew',
    'Assert-H4SafePackagePath',
    'Assert-H4InventoryMatchesReference',
    'Assert-H4ComparisonMatchesReference',
    'archive_members_executed = $false'
)
foreach ($contract in $requiredContracts) {
    Assert-H4Preflight ($runnerText.Contains($contract)) ('runner contains fail-closed contract: '+$contract)
}
Assert-H4Preflight (-not $runnerText.Contains('Invoke-Expression')) 'runner does not use dynamic PowerShell expression execution'
Assert-H4Preflight (-not $runnerText.Contains('Expand-Archive')) 'runner does not use permissive Expand-Archive extraction'
Assert-H4Preflight ($runnerText.Contains('ConvertTo-BaselineCanonicalCrc32 -Value ([string]$a.crc32)')) 'runner canonicalizes generated CRC-32 before reference comparison'
Assert-H4Preflight ($runnerText.Contains('ConvertTo-BaselineCanonicalCrc32 -Value ([string]$r.crc32)')) 'runner canonicalizes reference CRC-32 before reference comparison'
Assert-H4Preflight ($runnerText.Contains('Import-Module (Join-Path $PSScriptRoot')) 'runner imports its archive-audit module for canonical CRC validation'
Assert-H4Preflight ($runnerText.Contains('$pinnedMemberLengths.Add(''Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip'',[long]$manifest.inputs.r25_r4.size_bytes)')) 'R25-R4 package member limit is bound to the pinned 1,526,590-byte manifest size'
Assert-H4Preflight ($runnerText.Contains('if ([long]$entry.Length -ne $memberLimit)')) 'pinned nested archive and sidecar lengths must match exactly'
Assert-H4Preflight ($runnerText.Contains('if ([long]$entry.Length -gt $memberLimit)')) 'non-pinned package members retain their conservative 600,000-byte ceiling'
Assert-H4Preflight ($runnerText.Contains('[long]$memberLimit = 600000')) 'supplementary members retain the 600,000-byte default bound'
Assert-H4Preflight ($runnerText.Contains('Copy-H4ZipEntry -Entry $entry -DestinationRoot $extractRoot -MaximumBytes ([long]$memberLimits[[string]$entry.FullName])')) 'extraction uses the validated path-specific member limit'
Assert-H4Preflight ($runnerText.Contains('$expandedTotal -gt 3000000')) 'aggregate expanded package size remains capped at 3,000,000 bytes'
Assert-H4Preflight (-not $runnerText.Contains('$response.ContentType -notmatch')) 'Content-Type metadata does not gate package intake'
Assert-H4Preflight (-not $runnerText.Contains('unsupported content type')) 'runner does not reject the package based on an advisory media type'
Assert-H4Preflight ($runnerText.Contains('$outputDirectoryCreated = $true')) 'failure report is enabled only after this run creates a fresh output directory'
Assert-H4Preflight ($runnerText.Contains('if ($outputDirectoryCreated -and $null -ne $outputFull')) 'failure reporting cannot modify a pre-existing evidence directory'
Assert-H4Preflight (([regex]::Matches($runnerText,'\$observedMediaType = \[string\]\$response\.ContentType')).Count -eq 1) 'response media type is captured once as advisory metadata'
$hashGateIndex = $runnerText.IndexOf('$observedPackageHash = Get-H4Sha256 -Path $packagePath',[StringComparison]::Ordinal)
$zipOpenIndex = $runnerText.IndexOf('[IO.Compression.ZipFile]::OpenRead($packagePath)',[StringComparison]::Ordinal)
Assert-H4Preflight ($hashGateIndex -ge 0 -and $zipOpenIndex -gt $hashGateIndex) 'pinned outer-package SHA-256 check occurs before opening the ZIP'

Write-Host 'E.2 preflight PASS: immutable package URL, digest and bounded redirect policy are pinned; exact-head Windows real-archive execution is ready.'
