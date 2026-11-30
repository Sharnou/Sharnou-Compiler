[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArchivePath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory,
    [switch]$Fix1ImportLayout
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'H4M1M6Replay.psm1') -Force -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'SharnouBaselineArchiveAudit.psm1') -Force -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'H4M1M6ImportFix1.psm1') -Force -ErrorAction Stop

function Get-E3Sha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function Quote-E3Argument {
    param([Parameter(Mandatory=$true)][string]$Value)
    return '"' + $Value.Replace('"','\"') + '"'
}
function Write-E3Json {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)]$Value)
    [IO.File]::WriteAllText($Path,(ConvertTo-Json -InputObject $Value -Depth 20),([Text.UTF8Encoding]::new($false)))
}
function Copy-E3Tree {
    param([string]$SourceRoot,[string]$DestinationRoot)
    $sourceFull = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\') + '\'
    $destFull = [IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\') + '\'
    if (Test-Path -LiteralPath $DestinationRoot) { throw 'E.3 tree destination already exists.' }
    New-Item -ItemType Directory -Path $DestinationRoot -Force | Out-Null
    foreach ($source in @(Get-ChildItem -LiteralPath $SourceRoot -File -Recurse -Force)) {
        if (($source.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'E.3 source tree unexpectedly contains a reparse point.' }
        $relative = $source.FullName.Substring($sourceFull.Length)
        $target = [IO.Path]::GetFullPath((Join-Path $destFull $relative))
        if (-not $target.StartsWith($destFull,[StringComparison]::OrdinalIgnoreCase)) { throw 'E.3 tree copy escaped its destination root.' }
        $parent = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        [IO.File]::Copy($source.FullName,$target,$false)
    }
}
function Invoke-E3PowerShell {
    param(
        [Parameter(Mandatory=$true)][string]$ScriptPath,
        [Parameter(Mandatory=$true)][string]$WorkingDirectory,
        [string[]]$ScriptArguments=@(),
        [int]$TimeoutSeconds=900
    )
    $powershellExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $powershellExe -PathType Leaf)) { throw 'The current 64-bit Windows PowerShell executable cannot be resolved.' }
    $parts = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Quote-E3Argument -Value $ScriptPath))
    foreach ($argument in $ScriptArguments) { $parts += (Quote-E3Argument -Value $argument) }
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $process.StartInfo.FileName = $powershellExe
    $process.StartInfo.Arguments = ($parts -join ' ')
    $process.StartInfo.WorkingDirectory = $WorkingDirectory
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    if (-not $process.Start()) { throw 'Could not start the isolated Windows PowerShell test process.' }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $completed = $process.WaitForExit($TimeoutSeconds * 1000)
    if (-not $completed) {
        $taskkill = Join-Path $env:SystemRoot 'System32\taskkill.exe'
        if (Test-Path -LiteralPath $taskkill -PathType Leaf) {
            try { & $taskkill /PID $process.Id /T /F 2>&1 | Out-Null } catch {}
        }
        try { if (-not $process.HasExited) { $process.Kill() } } catch {}
        $process.WaitForExit()
    }
    $stdout = $stdoutTask.Result
    $stderr = $stderrTask.Result
    $exitCode = if ($completed) { [int]$process.ExitCode } else { -1 }
    $process.Dispose()
    return [pscustomobject]@{ completed=[bool]$completed; timed_out=(-not $completed); exit_code=$exitCode; stdout=$stdout; stderr=$stderr; process_image=$powershellExe }
}
function Get-E3SuiteResults {
    param($Suite,[string]$Stdout,[string]$Stderr,[int]$ExitCode,[bool]$TimedOut)
    $combined = $Stdout + [Environment]::NewLine + $Stderr
    $caseResults = New-Object 'System.Collections.Generic.List[object]'
    foreach ($line in ($combined -split '\r?\n')) {
        if ($line -match '^(PASS|FAIL|SKIP):\s*(.+?)\s*$') {
            $caseResults.Add([pscustomobject]@{ suite=$Suite.Id; outcome=$Matches[1].ToUpperInvariant(); name=$Matches[2].Trim() })
        }
    }
    $summaryMatches = [regex]::Matches($combined,$Suite.SummaryPattern)
    $summary = $null
    if ($summaryMatches.Count -eq 1) {
        $summary = [pscustomobject]@{ passed=[int]$summaryMatches[0].Groups[1].Value; failed=[int]$summaryMatches[0].Groups[2].Value; total=[int]$summaryMatches[0].Groups[3].Value }
    }
    $parsedPassed = @($caseResults | Where-Object outcome -eq 'PASS').Count
    $parsedFailed = @($caseResults | Where-Object outcome -eq 'FAIL').Count
    $parsedSkipped = @($caseResults | Where-Object outcome -eq 'SKIP').Count
    $uniqueNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $duplicateCaseNames = 0
    foreach ($caseResult in $caseResults) { if (-not $uniqueNames.Add([string]$caseResult.name)) { $duplicateCaseNames++ } }
    $successMarkerMatches = [regex]::Matches($combined,[regex]::Escape([string]$Suite.SuccessMarker))
    $accountingOkay = ($caseResults.Count -eq $Suite.ExpectedCases -and $parsedPassed + $parsedFailed -eq $Suite.ExpectedCases -and $parsedSkipped -eq 0 -and $duplicateCaseNames -eq 0 -and $null -ne $summary -and $summary.passed -eq $parsedPassed -and $summary.failed -eq $parsedFailed -and $summary.total -eq $Suite.ExpectedCases -and $successMarkerMatches.Count -eq 1)
    $passed = ($accountingOkay -and $parsedPassed -eq $Suite.ExpectedCases -and $parsedFailed -eq 0 -and $ExitCode -eq 0 -and -not $TimedOut)
    $result = 'FAIL'
    if ($passed) { $result = 'PASS' } elseif ($TimedOut) { $result = 'TIMED_OUT' }
    return [pscustomobject]@{
        result=$result; expected_cases=[int]$Suite.ExpectedCases; executed_cases=[int]$caseResults.Count
        passed=[int]$parsedPassed; failed=[int]$parsedFailed; skipped=[int]$parsedSkipped
        process_exit_code=[int]$ExitCode; timed_out=[bool]$TimedOut; summary_record=$summary
        summary_matches=[int]$summaryMatches.Count; success_marker_matches=[int]$successMarkerMatches.Count
        duplicate_case_names=[int]$duplicateCaseNames; accounting_valid=[bool]$accountingOkay
        case_results=@($caseResults.ToArray())
    }
}

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$outputFull = $null
$outputCreated = $false
$workRoot = $null
$stage = 'ENVIRONMENT_PREFLIGHT'
$suiteResults = New-Object 'System.Collections.Generic.List[object]'
$caseResultsAll = New-Object 'System.Collections.Generic.List[object]'
$processEvidence = New-Object 'System.Collections.Generic.List[object]'
$pristineRecords = @()
$generatedPe = @()
$e2Manifest = $null
$fix1PatchRecord = $null
try {
    if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) { throw 'E.3 requires Windows PowerShell 5.1.' }
    if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) { throw 'E.3 requires 64-bit Windows PowerShell on 64-bit Windows.' }
    if ([string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or -not (Test-Path -LiteralPath $env:RUNNER_TEMP -PathType Container)) { throw 'RUNNER_TEMP must identify the current Actions temporary root.' }
    $branch = [string]$env:GITHUB_REF_NAME
    $commit = [string]$env:GITHUB_SHA
    if ([string]::IsNullOrWhiteSpace($commit) -or $commit -notmatch '^[0-9a-f]{40}$') { throw 'GITHUB_SHA is missing or malformed.' }
    $gitHead = (& git -C $repoRoot rev-parse HEAD 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or $gitHead -cne $commit) { throw 'Checked-out source commit does not equal the workflow GITHUB_SHA.' }

    $e2ManifestPath = Join-Path $repoRoot 'Build\H4.0-E2-Evidence\windows-real-archive-run-manifest.v1.json'
    if (-not (Test-Path -LiteralPath $e2ManifestPath -PathType Leaf)) { throw 'Same-run E.2 Windows real-archive evidence manifest is missing; E.3 cannot start.' }
    $e2Manifest = Get-Content -LiteralPath $e2ManifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ($e2Manifest.milestone -cne 'H.4.0-E.2' -or $e2Manifest.disposition -cne 'WINDOWS_REAL_ARCHIVE_AUDIT_PASS') { throw 'Same-run E.2 real-archive disposition is not PASS.' }
    if ([string]$e2Manifest.commit -cne $commit -or [string]$e2Manifest.branch -cne $branch -or [string]$e2Manifest.workflow_run_id -cne [string]$env:GITHUB_RUN_ID) { throw 'E.2 evidence does not bind to the current branch, checkout SHA and workflow run.' }
    if ([string]$e2Manifest.inputs.m1_m6_sha256 -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164') { throw 'E.2 original M1-M6 archive identity does not match the E.3 source pin.' }
    if ($Fix1ImportLayout) {
        $reviewPath = Join-Path $repoRoot 'Tests\BaselineProvenance\independent-import-review.v1.json'
        if (-not (Test-Path -LiteralPath $reviewPath -PathType Leaf)) { throw 'E.3.2 requires the independently reviewed E.3.1 PE evidence record.' }
        $review = Get-Content -LiteralPath $reviewPath -Raw | ConvertFrom-Json -ErrorAction Stop
        if ([string]$review.disposition -cne 'INDEPENDENT_REVIEW_CONFIRMS_IMPORT_DESCRIPTOR_IAT_LAYOUT_COLLISION' -or
            [string]$review.independent_review.result -cne 'ROOT_CAUSE_IDENTIFIED' -or
            [string]$review.rejected_image.sha256 -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e' -or
            [bool]$review.reproduction.original_archive_unchanged -ne $true -or
            [bool]$review.independent_review.compiler_repair_started -ne $false) {
            throw 'E.3.2 source gate does not match the independently inspected rejected PE and immutable historical archive.'
        }
        $forensicManifestPath = Join-Path $repoRoot 'Build\H4.0-E3.1-Forensics\e3-1-forensic-manifest.v1.json'
        if (-not (Test-Path -LiteralPath $forensicManifestPath -PathType Leaf)) { throw 'E.3.2 requires a successful same-run E.3.1 forensic capture manifest.' }
        $forensicManifest = Get-Content -LiteralPath $forensicManifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
        if ([string]$forensicManifest.disposition -cne 'REJECTED_PE_RETAINED_AND_PARSED_ROOT_CAUSE_UNIDENTIFIED' -or
            [string]$forensicManifest.commit -cne $commit -or
            [string]$forensicManifest.workflow_run_id -cne [string]$env:GITHUB_RUN_ID -or
            [string]$forensicManifest.inputs.archive_sha256_before -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164' -or
            [long]$forensicManifest.rejected_pe.bytes -ne 4608 -or
            [string]$forensicManifest.rejected_pe.sha256 -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e' -or
            [bool]$forensicManifest.compiler_process.original_failure_signature_observed -ne $true -or
            [bool]$forensicManifest.immutability.archive_unchanged -ne $true -or
            [bool]$forensicManifest.immutability.compiler_unchanged -ne $true -or
            [bool]$forensicManifest.immutability.verifier_unchanged -ne $true) {
            throw 'Fresh same-run E.3.1 retained-PE evidence does not match the independently reviewed rejected image or immutability contract.'
        }
        $forensicOutputDirectory = Split-Path -Parent $forensicManifestPath
        $rejectedPePath = Join-Path $forensicOutputDirectory ([string]$forensicManifest.rejected_pe.file)
        if (-not (Test-Path -LiteralPath $rejectedPePath -PathType Leaf) -or
            (Get-Item -LiteralPath $rejectedPePath).Length -ne 4608 -or
            (Get-E3Sha256 -Path $rejectedPePath) -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e') {
            throw 'Fix1 cannot start: the actual same-run rejected PE bytes are missing or do not match the independently reviewed image.'
        }
        $forensicReportPath = Join-Path $forensicOutputDirectory ([string]$forensicManifest.rejected_pe.parser_report)
        if (-not (Test-Path -LiteralPath $forensicReportPath -PathType Leaf)) { throw 'Fix1 cannot start without the same-run bounded PE byte-parser report.' }
        $forensicReport = Get-Content -LiteralPath $forensicReportPath -Raw | ConvertFrom-Json -ErrorAction Stop
        $importDirectory = @($forensicReport.data_directories | Where-Object { $_.index -eq 1 })
        $iatDirectory = @($forensicReport.data_directories | Where-Object { $_.index -eq 12 })
        $lastDescriptor = $forensicReport.import_descriptors.records[8]
        if ([string]$forensicReport.image_sha256 -cne 'a8fe26a8468412033141a52f5030bd228788a9fc4ee96aeb940ff8edcaebdc1e' -or
            [int]$forensicReport.import_descriptors.scanned_slots -ne 9 -or
            [bool]$forensicReport.import_descriptors.all_zero_terminator_found -ne $false -or
            [int]$importDirectory.Count -ne 1 -or [string]$importDirectory[0].rva -cne '0x00003000' -or [int]$importDirectory[0].size -ne 180 -or
            [int]$iatDirectory.Count -ne 1 -or [string]$iatDirectory[0].rva -cne '0x00003070' -or [int]$iatDirectory[0].size -ne 264 -or
            [string]$lastDescriptor.raw_hex -cne 'b632000000000000c432000000000000d4320000' -or
            [long]$lastDescriptor.Name -ne 0 -or [long]$lastDescriptor.FirstThunk -ne 13012 -or
            [bool]$forensicReport.import_iat_intersection.overlaps -ne $true -or
            [int]$forensicReport.import_iat_intersection.byte_count -ne 68) {
            throw 'Same-run parser report does not reproduce the exact independently reviewed import/IAT collision bytes and ranges.'
        }
        $historicalReplayPath = Join-Path $repoRoot 'Build\H4.0-E3-Evidence\e3-run-manifest.v1.json'
        if (-not (Test-Path -LiteralPath $historicalReplayPath -PathType Leaf)) { throw 'E.3.2 requires the same-run original E.3 historical failure manifest.' }
        $historicalReplay = Get-Content -LiteralPath $historicalReplayPath -Raw | ConvertFrom-Json -ErrorAction Stop
        if ([string]$historicalReplay.disposition -cne 'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_FAILED' -or
            [string]$historicalReplay.commit -cne $commit -or
            [string]$historicalReplay.workflow_run_id -cne [string]$env:GITHUB_RUN_ID -or
            [int]$historicalReplay.results.executed -ne 79 -or
            [int]$historicalReplay.results.passed -ne 36 -or
            [int]$historicalReplay.results.failed -ne 43 -or
            [int]$historicalReplay.results.skipped -ne 0) {
            throw 'E.3.2 historical replay evidence did not reproduce the pinned 79/83, 36-pass, 43-fail observation.'
        }
    }
    if ([long]$e2Manifest.evidence_package.bytes -ne 1639853 -or [string]$e2Manifest.evidence_package.sha256 -cne '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6') { throw 'Same-run E.2 outer evidence package byte identity does not match its immutable pin.' }
    $e2ToolPins = [ordered]@{
        archive_audit_module = Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'
        real_archive_runner = Join-Path $repoRoot 'Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1'
        evidence_intake_runner = Join-Path $repoRoot 'Tools\BaselineProvenance\Invoke-H4EvidencePackage.ps1'
    }
    foreach ($toolName in $e2ToolPins.Keys) {
        $toolPath = [string]$e2ToolPins[$toolName]
        if (-not (Test-Path -LiteralPath $toolPath -PathType Leaf)) { throw ('E.2 tool source is missing: '+$toolName) }
        if ((Get-E3Sha256 -Path $toolPath) -cne [string]$e2Manifest.tool_sha256.$toolName) { throw ('Same-run E.2 tool SHA-256 does not match the current checked-out source: '+$toolName) }
    }
    if ([int]$e2Manifest.exit_codes.archive_auditor -ne 0 -or [int]$e2Manifest.exit_codes.evidence_intake -ne 0) { throw 'Same-run E.2 auditor or intake exit code is non-zero.' }
    if ([int]$e2Manifest.results.m1_m6_files -ne 126 -or [int]$e2Manifest.results.sidecar_verified -ne 125 -or [int]$e2Manifest.results.r25_r4_files -ne 611 -or [string]$e2Manifest.results.classification -cne 'DIFFERENT') { throw 'Same-run E.2 inventory, sidecar or comparison result counters differ from the frozen E.2 acceptance contract.' }
    $e2AuditRoot = Join-Path $repoRoot 'Build\H4.0-E2-Evidence\Windows-Archive-Audit'
    foreach ($outputProperty in $e2Manifest.outputs_sha256.PSObject.Properties) {
        $outputName = [string]$outputProperty.Name
        $candidatePath = Join-Path $e2AuditRoot $outputName
        if (-not (Test-Path -LiteralPath $candidatePath -PathType Leaf)) { $candidatePath = Join-Path (Split-Path -Parent $e2ManifestPath) $outputName }
        if (-not (Test-Path -LiteralPath $candidatePath -PathType Leaf)) { throw ('E.2 output listed in its manifest is missing: '+$outputName) }
        if ((Get-E3Sha256 -Path $candidatePath) -cne ([string]$outputProperty.Value).ToLowerInvariant()) { throw ('E.2 output SHA-256 differs from its same-run manifest: '+$outputName) }
    }

    $archiveFull = [IO.Path]::GetFullPath($ArchivePath)
    $runnerTempFull = [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\') + '\'
    if (-not $archiveFull.StartsWith($runnerTempFull,[StringComparison]::OrdinalIgnoreCase)) { throw 'E.3 archive path must be inside the same Actions RUNNER_TEMP workspace.' }
    if (-not (Test-Path -LiteralPath $archiveFull -PathType Leaf)) { throw 'E.3 source archive supplied by E.2 is missing.' }
    $archiveInfo = Get-Item -LiteralPath $archiveFull -Force
    if (($archiveInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'E.3 source archive cannot be a reparse point.' }
    if ($archiveInfo.Length -ne 95939) { throw 'E.3 original M1-M6 archive must be exactly 95,939 bytes.' }
    if ((Get-E3Sha256 -Path $archiveFull) -cne '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164') { throw 'E.3 original M1-M6 archive SHA-256 mismatch.' }

    $outputFull = [IO.Path]::GetFullPath($OutputDirectory)
    if (Test-Path -LiteralPath $outputFull) { throw 'E.3 evidence output directory already exists; refusing to overwrite.' }
    New-Item -ItemType Directory -Path $outputFull -Force | Out-Null
    $outputCreated = $true
    $workRoot = Join-Path $env:RUNNER_TEMP ('H4-E3-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $workRoot -Force | Out-Null
    $pristineRoot = Join-Path $workRoot 'PristineSource'
    $executionRoot = Join-Path $workRoot 'ExecutionWorkspace'

    $stage = 'ORIGINAL_ARCHIVE_SIDECAR_AND_MEMBER_VERIFICATION'
    $inventoryPath = Join-Path $outputFull 'M1-M6-original-inventory.v1.json'
    $archiveAudit = New-BaselineArchiveInventory -ArchivePath $archiveFull -ExpectedSha256 '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164' -ExpectedSizeBytes 95939 -ExpectedEntryCount 126 -SidecarEntryPath 'Sharnou-Compiler-Milestone6/SHA256SUMS.txt' -PathRootPrefix 'Sharnou-Compiler-Milestone6/' -ExpectedSidecarSha256 '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9' -OutputPath $inventoryPath
    if ($archiveAudit.files.Count -ne 126 -or -not $archiveAudit.sidecar.verified -or $archiveAudit.sidecar.entries -ne 125) { throw 'E.3 archive auditor did not verify 126 files and the original sidecar 125/125.' }

    $stage = 'PRISTINE_ARCHIVE_EXTRACTION'
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Path $pristineRoot -Force | Out-Null
    $archiveZip = [IO.Compression.ZipFile]::OpenRead($archiveFull)
    $recordMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($record in @($archiveAudit.files)) { $recordMap.Add([string]$record.originalName,$record) }
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    try {
        if ($archiveZip.Entries.Count -ne 126) { throw 'Original M1-M6 archive ZIP entry cardinality changed after validation.' }
        foreach ($entry in $archiveZip.Entries) {
            $name = [string]$entry.FullName
            if (-not $recordMap.ContainsKey($name)) { throw ('Archive entry is not present in the independently verified file inventory: '+$name) }
            if (-not $seenPaths.Add($name)) { throw ('Archive entry duplicate or Windows case collision during extraction: '+$name) }
            if ($name.EndsWith('/')) { throw 'The frozen M1-M6 package unexpectedly contains a directory entry.' }
            $prefix = 'Sharnou-Compiler-Milestone6/'
            if (-not $name.StartsWith($prefix,[StringComparison]::Ordinal)) { throw ('Unexpected original archive root prefix: '+$name) }
            $relative = $name.Substring($prefix.Length)
            if ([string]::IsNullOrWhiteSpace($relative)) { throw 'Archive member relative path is empty.' }
            $rootPrefix = [IO.Path]::GetFullPath($pristineRoot).TrimEnd('\') + '\'
            $target = [IO.Path]::GetFullPath((Join-Path $rootPrefix ($relative.Replace('/','\'))))
            if (-not $target.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase)) { throw 'Archive extraction target escaped pristine workspace.' }
            if ([long]$entry.Length -ne [long]$recordMap[$name].byteLength) { throw ('Archive member declared length differs from verified inventory: '+$name) }
            $parent = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            if (Test-Path -LiteralPath $target) { throw ('Archive extraction would overwrite a source path: '+$relative) }
            $input = $entry.Open()
            $output = [IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try {
                $buffer = New-Object byte[] 65536
                [long]$written = 0
                while (($read = $input.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $written += $read
                    if ($written -gt [long]$entry.Length) { throw ('Archive member expanded beyond its declared length: '+$name) }
                    $output.Write($buffer,0,$read)
                }
                if ($written -ne [long]$entry.Length) { throw ('Archive member extraction length mismatch: '+$name) }
            }
            finally { $output.Dispose(); $input.Dispose() }
            $observedHash = Get-E3Sha256 -Path $target
            if ($observedHash -cne [string]$recordMap[$name].sha256) { throw ('Extracted member SHA-256 differs from verified inventory: '+$name) }
            $pristineRecords += [pscustomobject]@{ archive_path=$name; relative_path=$relative; bytes=[long]$entry.Length; sha256=$observedHash }
        }
    }
    finally { $archiveZip.Dispose() }
    if ($seenPaths.Count -ne 126 -or $pristineRecords.Count -ne 126) { throw 'Pristine source extraction was not exactly 126/126.' }
    Write-E3Json -Path (Join-Path $outputFull 'M1-M6-pristine-extraction.v1.json') -Value ([pscustomobject]@{ result='PASS'; archive_sha256='0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'; extracted_files=126; sha256_checked_files=126; files=@($pristineRecords) })

    $stage = 'ORIGINAL_ARCHIVE_TOOLCHAIN_BINDING'
    Copy-E3Tree -SourceRoot $pristineRoot -DestinationRoot $executionRoot
    $executionBaselineRecords = New-Object 'System.Collections.Generic.List[object]'
    foreach ($record in $pristineRecords) {
        $copiedPath = Join-Path $executionRoot ($record.relative_path.Replace('/','\'))
        if (-not (Test-Path -LiteralPath $copiedPath -PathType Leaf)) { throw ('Execution-tree baseline copy is missing: '+$record.relative_path) }
        $copiedHash = Get-E3Sha256 -Path $copiedPath
        if ($copiedHash -cne $record.sha256) { throw ('Execution-tree baseline copy differs from the immutable archive: '+$record.relative_path) }
        $executionBaselineRecords.Add([pscustomobject]@{ path=$record.relative_path; bytes=$record.bytes; sha256=$copiedHash })
    }
    if ($executionBaselineRecords.Count -ne 126) { throw 'Execution-tree byte-identical baseline copy was not exactly 126/126.' }
    Write-E3Json -Path (Join-Path $outputFull 'M1-M6-execution-tree-copy.v1.json') -Value ([pscustomobject]@{ result='PASS'; copied_files=$executionBaselineRecords.Count; sha256_verified_files=$executionBaselineRecords.Count; files=@($executionBaselineRecords.ToArray()) })
    $originalCompilerHash = Get-E3Sha256 -Path (Join-Path $pristineRoot 'Stage0\SharnouCompiler.ps1')
    $originalVerifierHash = Get-E3Sha256 -Path (Join-Path $pristineRoot 'Tools\SharnouPEVerify.ps1')
    if ($originalCompilerHash -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9') { throw 'Archived original compiler identity differs from the archive-derived pin.' }
    if ($originalVerifierHash -cne '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80') { throw 'Archived original PE verifier identity differs from the archive-derived pin.' }

    $executionCompilerPath = Join-Path $executionRoot 'Stage0\SharnouCompiler.ps1'
    $executionVerifierPath = Join-Path $executionRoot 'Tools\SharnouPEVerify.ps1'
    $executionCompilerHash = Get-E3Sha256 -Path $executionCompilerPath
    $executionVerifierHash = Get-E3Sha256 -Path $executionVerifierPath
    if ($executionCompilerHash -cne $originalCompilerHash) { throw 'Execution-tree compiler is not the exact original M1-M6 compiler.' }
    if ($executionVerifierHash -cne $originalVerifierHash) { throw 'Execution-tree PE verifier is not the exact original M1-M6 verifier.' }
    if ($Fix1ImportLayout) {
        $fix1PatchRecord = Invoke-H4M1M6ImportFix1Patch -CompilerPath $executionCompilerPath -ExpectedOriginalSha256 $originalCompilerHash
        $executionCompilerHash = Get-E3Sha256 -Path $executionCompilerPath
        if ($executionCompilerHash -cne [string]$fix1PatchRecord.patched_sha256 -or $executionCompilerHash -ceq $originalCompilerHash) {
            throw 'Fix1 execution compiler hash does not match the independently recorded transformed source.'
        }
        if ((Get-E3Sha256 -Path $executionVerifierPath) -cne $originalVerifierHash) {
            throw 'Fix1 unexpectedly changed the original archived PE verifier.'
        }
        Write-E3Json -Path (Join-Path $outputFull 'fix1-compiler-transformation.v1.json') -Value ([ordered]@{
            schema_version=1; transform='H4M1M6_IMPORT_LAYOUT_FIX1'
            source_path='Stage0/SharnouCompiler.ps1'
            source_bytes=[long]$fix1PatchRecord.bytes
            original_archive_compiler_sha256=$originalCompilerHash
            fix1_execution_compiler_sha256=$executionCompilerHash
            layout=$fix1PatchRecord.layout
            verifier_source_changed=$false
            five_original_test_drivers_changed=$false
            original_archive_changed=$false
            pristine_source_tree_changed=$false
        })
    }

    $expectedHarnessHashes = [ordered]@{
        'Tests\Test-Stage2.ps1'='8735426e7ce1f27137827a726b245ea78f9aac0262fa1410db73a5fa43a0f891'
        'Tests\Test-Stage4.ps1'='f9ab791ed8fedb298f3cbff5ebd55f7904c1fa3cabb72fe1da368e91821b1eb5'
        'Tests\Test-PEVerifier.ps1'='9d198cffc664205a8755af0f9b487cf9678a3984b27b25db07febd9650bc2848'
        'Tests\Test-Stage5.ps1'='19ab99ec45d5f71527d5b8fc65b26430c89c1585cbe40487e8f92df7b4c71d6b'
        'Tests\Test-Stage6.ps1'='5f7a0ab63f6947ae98d872682fb60302c60103770576a18f39de604000dd25f0'
    }
    foreach ($relativeHarness in $expectedHarnessHashes.Keys) {
        $harnessPath = Join-Path $pristineRoot $relativeHarness
        if ((Get-E3Sha256 -Path $harnessPath) -cne [string]$expectedHarnessHashes[$relativeHarness]) { throw ('Frozen original suite harness SHA-256 mismatch: '+$relativeHarness) }
        $executionHarnessPath = Join-Path $executionRoot $relativeHarness
        if ((Get-E3Sha256 -Path $executionHarnessPath) -cne [string]$expectedHarnessHashes[$relativeHarness]) { throw ('Execution-tree suite harness is not byte-identical to the original archive: '+$relativeHarness) }
    }
    $stage = 'HELLO_PE_TEST_PREREQUISITE'
    $buildRoot = Join-Path $executionRoot 'Build'
    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    $helloSource = Join-Path $executionRoot 'Examples\Hello.sharnou'
    $helloOutput = Join-Path $buildRoot 'Hello.exe'
    $compilerPath = Join-Path $executionRoot 'Stage0\SharnouCompiler.ps1'
    $helloBuild = Invoke-E3PowerShell -ScriptPath $compilerPath -WorkingDirectory $executionRoot -ScriptArguments @('-Source',$helloSource,'-Output',$helloOutput) -TimeoutSeconds 600
    $helloStdoutPath = Join-Path $outputFull 'prebuild-Hello.stdout.txt'
    $helloStderrPath = Join-Path $outputFull 'prebuild-Hello.stderr.txt'
    [IO.File]::WriteAllText($helloStdoutPath,$helloBuild.stdout,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($helloStderrPath,$helloBuild.stderr,([Text.UTF8Encoding]::new($false)))
    $helloBuildOkay = ($helloBuild.exit_code -eq 0 -and -not $helloBuild.timed_out -and (Test-Path -LiteralPath $helloOutput -PathType Leaf))

    $stage = 'FIVE_INDEPENDENT_FROZEN_SUITE_REPLAYS'
    $suiteContract = @(Get-H4M1M6ReplaySuiteContract)
    foreach ($suite in $suiteContract) {
        if ($suite.Id -eq 'pe-verifier' -and -not $helloBuildOkay) {
            $suiteResults.Add([pscustomobject]@{ suite=$suite.Id; name=$suite.Name; runner=$suite.Runner; result='BLOCKED_PREREQUISITE'; expected_cases=$suite.ExpectedCases; executed_cases=0; passed=0; failed=0; skipped=0; process_exit_code=$helloBuild.exit_code; timed_out=$helloBuild.timed_out; accounting_valid=$false; stdout_file=$null; stderr_file=$null })
            continue
        }
        $scriptPath = Join-Path $executionRoot ($suite.Runner.Replace('\',[IO.Path]::DirectorySeparatorChar))
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
            $suiteResults.Add([pscustomobject]@{ suite=$suite.Id; name=$suite.Name; runner=$suite.Runner; result='BLOCKED_RUNNER_MISSING'; expected_cases=$suite.ExpectedCases; executed_cases=0; passed=0; failed=0; skipped=0; process_exit_code=-1; timed_out=$false; accounting_valid=$false; stdout_file=$null; stderr_file=$null })
            continue
        }
        $timeout = 900
        if ($suite.Id -eq 'stage6') { $timeout = 1200 }
        $runResult = Invoke-E3PowerShell -ScriptPath $scriptPath -WorkingDirectory $executionRoot -TimeoutSeconds $timeout
        $parsed = Get-E3SuiteResults -Suite $suite -Stdout $runResult.stdout -Stderr $runResult.stderr -ExitCode $runResult.exit_code -TimedOut $runResult.timed_out
        $stdoutName = $suite.Id+'.stdout.txt'
        $stderrName = $suite.Id+'.stderr.txt'
        $stdoutPath = Join-Path $outputFull $stdoutName
        $stderrPath = Join-Path $outputFull $stderrName
        [IO.File]::WriteAllText($stdoutPath,$runResult.stdout,([Text.UTF8Encoding]::new($false)))
        [IO.File]::WriteAllText($stderrPath,$runResult.stderr,([Text.UTF8Encoding]::new($false)))
        $suiteResults.Add([pscustomobject]@{
            suite=$suite.Id; name=$suite.Name; runner=$suite.Runner; original_runner=$suite.OriginalRunner
            runner_sha256=(Get-E3Sha256 -Path $scriptPath)
            expected_cases=$parsed.expected_cases; executed_cases=$parsed.executed_cases
            passed=$parsed.passed; failed=$parsed.failed; skipped=$parsed.skipped
            process_exit_code=$parsed.process_exit_code; timed_out=$parsed.timed_out; result=$parsed.result
            summary_record=$parsed.summary_record; summary_matches=$parsed.summary_matches
            success_marker_matches=$parsed.success_marker_matches; duplicate_case_names=$parsed.duplicate_case_names
            accounting_valid=$parsed.accounting_valid
            stdout_file=$stdoutName; stdout_sha256=(Get-E3Sha256 -Path $stdoutPath)
            stderr_file=$stderrName; stderr_sha256=(Get-E3Sha256 -Path $stderrPath)
        })
        foreach ($caseResult in $parsed.case_results) { $caseResultsAll.Add($caseResult) }
    }

    $stage = 'PRISTINE_SOURCE_IMMUTABILITY_RECHECK'
    $afterPristine = New-Object 'System.Collections.Generic.List[object]'
    foreach ($record in $pristineRecords) {
        $path = Join-Path $pristineRoot ($record.relative_path.Replace('/','\'))
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw ('Pristine source file disappeared: '+$record.relative_path) }
        $hash = Get-E3Sha256 -Path $path
        if ($hash -cne $record.sha256) { throw ('Pristine source tree was modified during replay: '+$record.relative_path) }
        $afterPristine.Add([pscustomobject]@{ path=$record.relative_path; sha256=$hash })
    }
    Write-E3Json -Path (Join-Path $outputFull 'M1-M6-pristine-immutability.v1.json') -Value ([pscustomobject]@{ result='PASS'; checked_files=$afterPristine.Count; files=@($afterPristine.ToArray()) })

    $stage = 'GENERATED_EXECUTABLE_HASH_INVENTORY'
    $generatedRoot = Join-Path $outputFull 'GeneratedPE'
    New-Item -ItemType Directory -Path $generatedRoot -Force | Out-Null
    $executionBuild = Join-Path $executionRoot 'Build'
    if (Test-Path -LiteralPath $executionBuild -PathType Container) {
        foreach ($exe in @(Get-ChildItem -LiteralPath $executionBuild -Filter '*.exe' -File -Recurse -Force)) {
            if (($exe.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Generated PE inventory encountered a reparse point.' }
            $relative = $exe.FullName.Substring(([IO.Path]::GetFullPath($executionBuild).TrimEnd('\')+'\').Length)
            $target = Join-Path $generatedRoot $relative
            $targetParent = Split-Path -Parent $target
            if (-not (Test-Path -LiteralPath $targetParent -PathType Container)) { New-Item -ItemType Directory -Path $targetParent -Force | Out-Null }
            [IO.File]::Copy($exe.FullName,$target,$false)
            $hash = Get-E3Sha256 -Path $exe.FullName
            if ((Get-E3Sha256 -Path $target) -cne $hash) { throw ('Generated PE evidence copy hash mismatch: '+$relative) }
            $generatedPe += [pscustomobject]@{ execution_relative_path=('Build/'+$relative.Replace('\','/')); evidence_relative_path=('GeneratedPE/'+$relative.Replace('\','/')); bytes=[long]$exe.Length; sha256=$hash; producer=[string]$(if ($Fix1ImportLayout) { 'Fix1-transformed compiler with original M1-M6 test harness' } else { 'original M1-M6 compiler and original test harness' }) }
        }
    }
    Write-E3Json -Path (Join-Path $outputFull 'generated-pe-inventory.v1.json') -Value ([pscustomobject]@{ generated_pe_files=$generatedPe.Count; files=@($generatedPe) })

    $executedTotal = [int](($suiteResults | Measure-Object -Property executed_cases -Sum).Sum)
    $passedTotal = [int](($suiteResults | Measure-Object -Property passed -Sum).Sum)
    $failedTotal = [int](($suiteResults | Measure-Object -Property failed -Sum).Sum)
    $skippedTotal = [int](($suiteResults | Measure-Object -Property skipped -Sum).Sum)
    $allSuitesPass = (@($suiteResults | Where-Object result -ne 'PASS').Count -eq 0)
    $allPass = ($allSuitesPass -and $helloBuildOkay -and $executedTotal -eq 83 -and $passedTotal -eq 83 -and $failedTotal -eq 0 -and $skippedTotal -eq 0 -and $caseResultsAll.Count -eq 83)

    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $e3Run = [ordered]@{
        schema_version=1
        milestone=[string]$(if ($Fix1ImportLayout) { 'H.4.0-E.3.2' } else { 'H.4.0-E.3' })
        disposition=[string]$(if ($Fix1ImportLayout) { if ($allPass) { 'WINDOWS_M1_M6_FIX1_83_CASE_REPLAY_PASS' } else { 'WINDOWS_M1_M6_FIX1_83_CASE_REPLAY_FAILED' } } elseif ($allPass) { 'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_PASS' } else { 'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_FAILED' })
        repository='Sharnou/Sharnou-Compiler'; branch=$branch; commit=$commit
        workflow_run_id=$env:GITHUB_RUN_ID; workflow_attempt=$env:GITHUB_RUN_ATTEMPT; runner_name=$env:RUNNER_NAME
        windows=[ordered]@{ caption=$os.Caption; version=$os.Version; build=$os.BuildNumber; process_bits=64 }
        powershell=$PSVersionTable.PSVersion.ToString()
        source_archive=[ordered]@{ filename='Sharnou-Compiler-Milestone6-D3D11-Release.zip'; bytes=95939; sha256='0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'; archive_entries=126; extracted_files=126; extraction_sha256_verified=126 }
        original_sidecar=[ordered]@{ archive_path='Sharnou-Compiler-Milestone6/SHA256SUMS.txt'; bytes=12820; sha256='61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9'; rows=125; verified=125; failed=0 }
        same_run_e2=[ordered]@{ disposition=$e2Manifest.disposition; commit=$e2Manifest.commit; workflow_run_id=$e2Manifest.workflow_run_id; evidence_package_sha256=$e2Manifest.evidence_package.sha256 }
        compiler=[ordered]@{ archived_original_sha256=$originalCompilerHash; archived_original_executed=([bool](-not $Fix1ImportLayout)); execution_tree_sha256=$executionCompilerHash; execution_tree_is_fix1_candidate=([bool]$Fix1ImportLayout); fix1_transform_sha256=(Get-E3Sha256 -Path (Join-Path $PSScriptRoot 'H4M1M6ImportFix1.psm1')); current_h4_compiler_used=$false }
        pe_verifier=[ordered]@{ archived_original_sha256=$originalVerifierHash; archived_original_executed=$true; execution_tree_sha256=$executionVerifierHash; current_h4_pe_verifier_used=$false }
        original_archive_toolchain_used=([bool](-not $Fix1ImportLayout))
        original_archive_compiler_source_used_as_fix1_base=([bool]$Fix1ImportLayout)
        test_harnesses=[ordered]@{
            original_source_sha256=[ordered]@{
                stage2='8735426e7ce1f27137827a726b245ea78f9aac0262fa1410db73a5fa43a0f891'
                stage4='f9ab791ed8fedb298f3cbff5ebd55f7904c1fa3cabb72fe1da368e91821b1eb5'
                pe_verifier='9d198cffc664205a8755af0f9b487cf9678a3984b27b25db07febd9650bc2848'
                stage5='19ab99ec45d5f71527d5b8fc65b26430c89c1585cbe40487e8f92df7b4c71d6b'
                stage6='5f7a0ab63f6947ae98d872682fb60302c60103770576a18f39de604000dd25f0'
            }
            execution_tree_original_sources_byte_identical=([bool](-not $Fix1ImportLayout))
            five_original_suite_drivers_byte_identical=$true
            execution_compiler_is_separately_hashed_fix1_candidate=([bool]$Fix1ImportLayout)
            executed_suite_sources=@($suiteResults | ForEach-Object { $_.runner })
        }
        compatibility_adapter_used=$false
        results=[ordered]@{ expected=83; executed=$executedTotal; passed=$passedTotal; failed=$failedTotal; skipped=$skippedTotal; suite_results=@($suiteResults.ToArray()); case_results=@($caseResultsAll.ToArray()) }
        setup=[ordered]@{ hello_prebuild_exit_code=$helloBuild.exit_code; hello_prebuild_succeeded=$helloBuildOkay; current_h4_compiler_used=$false; current_h4_pe_verifier_used=$false; archive_compiler_used=([bool](-not $Fix1ImportLayout)); archive_compiler_source_used_as_fix1_base=([bool]$Fix1ImportLayout); archive_verifier_used=$true; fix1_compiler_executed=([bool]$Fix1ImportLayout); archive_contained_executables_executed=$false; original_archive_script_members_executed=([bool](-not $Fix1ImportLayout)); original_five_suite_drivers_executed=$true; archived_build_run_dev_test_wrappers_executed=$false }
        execution_policy=[ordered]@{ original_archive_bytes_modified=$false; pristine_source_tree_modified=$false; execution_tree_original_files_verified_before_execution=$true; compatibility_adapter_used=$false; network_access_requested=$false; historical_m6_import_table_gate='FAILED_PRESERVED'; fix1_evidence_substituted=([bool]$Fix1ImportLayout); baseline_authorization_granted=$false }
        generated_pe_inventory=[ordered]@{ files=$generatedPe.Count; entries=@($generatedPe) }
        tool_sha256=[ordered]@{
            replay_runner=Get-E3Sha256 -Path $PSCommandPath
            fix1_transform_module=Get-E3Sha256 -Path (Join-Path $PSScriptRoot 'H4M1M6ImportFix1.psm1')
            replay_module=Get-E3Sha256 -Path (Join-Path $PSScriptRoot 'H4M1M6Replay.psm1')
            archive_audit_module=Get-E3Sha256 -Path (Join-Path $PSScriptRoot 'SharnouBaselineArchiveAudit.psm1')
            e2_intake_runner=Get-E3Sha256 -Path (Join-Path $repoRoot 'Tools\BaselineProvenance\Invoke-H4EvidencePackage.ps1')
        }
        evidence_files=@()
    }
    $e3ManifestPath = Join-Path $outputFull 'e3-run-manifest.v1.json'
    Write-E3Json -Path $e3ManifestPath -Value $e3Run
    Write-E3Json -Path (Join-Path $outputFull 'case-results.v1.json') -Value ([pscustomobject]@{ expected=83; executed=$executedTotal; passed=$passedTotal; failed=$failedTotal; skipped=$skippedTotal; cases=@($caseResultsAll.ToArray()) })
    $evidenceList = New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in @(Get-ChildItem -LiteralPath $outputFull -File -Recurse -Force | Where-Object { $_.Name -ne 'evidence-file-inventory.v1.json' -and $_.Name -ne 'e3-run-manifest.v1.json' })) {
        $relative = $file.FullName.Substring(([IO.Path]::GetFullPath($outputFull).TrimEnd('\')+'\').Length)
        $evidenceList.Add([pscustomobject]@{ path=$relative.Replace('\','/'); bytes=[long]$file.Length; sha256=(Get-E3Sha256 -Path $file.FullName) })
    }
    $e3Run.evidence_files = @($evidenceList.ToArray())
    Write-E3Json -Path $e3ManifestPath -Value $e3Run
    $manifestInfo = Get-Item -LiteralPath $e3ManifestPath
    $evidenceList.Add([pscustomobject]@{ path='e3-run-manifest.v1.json'; bytes=[long]$manifestInfo.Length; sha256=(Get-E3Sha256 -Path $e3ManifestPath) })
    Write-E3Json -Path (Join-Path $outputFull 'evidence-file-inventory.v1.json') -Value ([pscustomobject]@{ files=@($evidenceList.ToArray()) })
    Write-Host ([string]$(if ($Fix1ImportLayout) { 'H.4.0-E.3.2 Fix1 replay result: '+$e3Run.disposition } else { 'H.4.0-E.3 replay result: '+$e3Run.disposition }))
    Write-Host ('Original M1-M6 cases: executed '+$executedTotal+'; passed '+$passedTotal+'; failed '+$failedTotal+'; skipped '+$skippedTotal+'.')
    foreach ($suiteResult in $suiteResults) { Write-Host ($suiteResult.suite+': '+$suiteResult.result+' ('+$suiteResult.passed+'/'+$suiteResult.expected_cases+')') }
    Write-Host ([string]$(if ($Fix1ImportLayout) { 'Original M6 import-table historical gate: FAILED (preserved); Fix1 candidate is reported separately.' } else { 'Original M6 import-table historical gate: FAILED (preserved).' }))
    if (-not $allPass) { throw [string]$(if ($Fix1ImportLayout) { 'E.3.2 Fix1 acceptance requires exactly 83 executed, 83 passed, 0 failed and 0 skipped across the five original independent suites.' } else { 'E.3 acceptance requires exactly 83 executed, 83 passed, 0 failed and 0 skipped across the five independent suites.' }) }
}
catch {
    $failure = $_.Exception.Message
    if ($outputCreated -and $null -ne $outputFull -and (Test-Path -LiteralPath $outputFull -PathType Container)) {
        try {
            Write-E3Json -Path (Join-Path $outputFull 'e3-failure-report.v1.json') -Value ([ordered]@{
                schema_version=1; milestone=[string]$(if ($Fix1ImportLayout) { 'H.4.0-E.3.2' } else { 'H.4.0-E.3' }); disposition=[string]$(if ($Fix1ImportLayout) { 'WINDOWS_M1_M6_FIX1_83_CASE_REPLAY_FAILED' } else { 'WINDOWS_ORIGINAL_M1_M6_83_CASE_REPLAY_FAILED' })
                repository='Sharnou/Sharnou-Compiler'; branch=$env:GITHUB_REF_NAME; commit=$env:GITHUB_SHA
                workflow_run_id=$env:GITHUB_RUN_ID; failure_stage=$stage; failure_message=$failure
                suite_results=@($suiteResults.ToArray()); archive_bytes_modified=$false
                historical_m6_import_table_gate='FAILED_PRESERVED'
            })
        } catch { Write-Warning ('Could not persist E.3 failure report: '+$_.Exception.Message) }
    }
    Write-Error ([string]$(if ($Fix1ImportLayout) { 'H.4.0-E.3.2 Fix1 failed closed at '+$stage+': '+$failure } else { 'H.4.0-E.3 failed closed at '+$stage+': '+$failure }))
    throw
}
finally {
    if ($null -ne $workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) {
        try { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction Stop }
        catch { Write-Warning ('E.3 temporary workspace cleanup did not complete: '+$_.Exception.Message) }
    }
}
