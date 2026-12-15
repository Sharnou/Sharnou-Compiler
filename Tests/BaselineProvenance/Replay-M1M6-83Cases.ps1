[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArchivePath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) { throw 'H.4 M1-M6 replay requires Windows PowerShell 5.1.' }
if (-not [Environment]::Is64BitProcess) { throw 'H.4 M1-M6 replay requires 64-bit Windows PowerShell.' }
if (-not $env:OS -or $env:OS -ne 'Windows_NT') { throw 'H.4 M1-M6 replay requires Windows.' }

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$modulePath = Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'
Import-Module -Name $modulePath -Force -ErrorAction Stop
$expectedArchiveHash = '0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164'
$expectedArchiveBytes = 95939
$expectedEntryCount = 126
$expectedSidecarHash = '61539cb577b3c116d25739cdb8286e3de38410af1d1a39fa1418893799f3c9c9'
$sourcePrefix = 'Sharnou-Compiler-Milestone6/'
$sidecarEntry = 'Sharnou-Compiler-Milestone6/SHA256SUMS.txt'

function Get-H4Sha256 {
    param([Parameter(Mandatory=$true)][string]$LiteralPath)
    return (Get-FileHash -LiteralPath $LiteralPath -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}
function Get-H4ByteHash {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Copy-H4VerifiedArchiveMembers {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][object[]]$Files,
        [Parameter(Mandatory=$true)][string]$Prefix,
        [Parameter(Mandatory=$true)][string]$DestinationRoot,
        [Parameter(Mandatory=$true)][string[]]$AllowedExtensions
    )
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $root = [IO.Path]::GetFullPath($DestinationRoot)
    $rootPrefix = $root.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $zip = [IO.Compression.ZipFile]::OpenRead([IO.Path]::GetFullPath($Path))
    try {
        foreach ($file in $Files) {
            $relative = [string]$file.path
            if ([string]::IsNullOrEmpty($relative)) { continue }
            $extension = [IO.Path]::GetExtension($relative).ToLowerInvariant()
            if ($AllowedExtensions -notcontains $extension) { throw ("Archive member extension is outside the source-only extraction allow-list: {0}" -f $relative) }
            $originalName = [string]$file.originalName
            if (-not $originalName.StartsWith($Prefix,[StringComparison]::Ordinal)) { throw ("Archive member escaped the expected prefix: {0}" -f $originalName) }
            $entry = $zip.GetEntry($originalName)
            if ($null -eq $entry) { throw ("Verified archive member disappeared during extraction: {0}" -f $originalName) }
            $destination = [IO.Path]::GetFullPath((Join-Path $root ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar))))
            if (-not $destination.StartsWith($rootPrefix,[StringComparison]::OrdinalIgnoreCase)) { throw ("Archive destination escaped the fresh extraction root: {0}" -f $relative) }
            $directory = Split-Path -Parent $destination
            if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
            $sourceStream = $entry.Open()
            $targetStream = [IO.File]::Open($destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try { $sourceStream.CopyTo($targetStream) }
            finally { $targetStream.Dispose(); $sourceStream.Dispose() }
            if ((Get-H4Sha256 -LiteralPath $destination) -cne [string]$file.sha256) { throw ("Extracted member differs from its independently audited inventory: {0}" -f $relative) }
        }
    }
    finally { $zip.Dispose() }
}
function Invoke-H4SuiteProcess {
    param(
        [Parameter(Mandatory=$true)][string]$ScriptPath,
        [Parameter(Mandatory=$true)][string]$WorkingDirectory,
        [Parameter(Mandatory=$true)][string]$StdoutPath,
        [Parameter(Mandatory=$true)][string]$StderrPath
    )
    $powershellExe = Join-Path $PSHOME 'powershell.exe'
    $arguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'
    $process = Start-Process -FilePath $powershellExe -ArgumentList $arguments -WorkingDirectory $WorkingDirectory -RedirectStandardOutput $StdoutPath -RedirectStandardError $StderrPath -PassThru -Wait
    return [int]$process.ExitCode
}

$workRoot = $null
$archiveInventoryPath = $null
$originalLocation = Get-Location
$outputRoot = [IO.Path]::GetFullPath($OutputDirectory)
try {
    if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) { throw 'Pinned original M1-M6 archive is missing.' }
    if (Test-Path -LiteralPath $outputRoot) { throw 'Evidence output directory already exists; refusing overwrite.' }
    $null = New-Item -ItemType Directory -Path $outputRoot -Force
    $workRoot = Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-H4-M1M6-Replay-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $workRoot -Force
    $sourceRoot = Join-Path $workRoot 'FrozenM1M6'
    $candidateRoot = Join-Path $workRoot 'H4Candidate'
    $null = New-Item -ItemType Directory -Path $sourceRoot -Force
    $null = New-Item -ItemType Directory -Path $candidateRoot -Force
    $archiveInventoryPath = Join-Path $outputRoot 'M1-M6-replay-inventory.v1.json'
    $inventory = New-BaselineArchiveInventory -ArchivePath $ArchivePath -ExpectedSha256 $expectedArchiveHash -ExpectedSizeBytes $expectedArchiveBytes -ExpectedEntryCount $expectedEntryCount -PathRootPrefix $sourcePrefix -SidecarEntryPath $sidecarEntry -ExpectedSidecarSha256 $expectedSidecarHash -OutputPath $archiveInventoryPath
    if (-not $inventory.sidecar.verified -or [int]$inventory.sidecar.entries -ne 125) { throw 'Original M1-M6 sidecar must verify exactly 125 source members before replay.' }

    # Source-only extraction: archive executables, libraries, drivers and command files are rejected.
    $allowed = @('.md','.ps1','.sharnou','.expected','.txt','.json','.sha256')
    $sourceFiles = @($inventory.files)
    Copy-H4VerifiedArchiveMembers -Path $ArchivePath -Files $sourceFiles -Prefix $sourcePrefix -DestinationRoot $sourceRoot -AllowedExtensions $allowed
    Get-ChildItem -LiteralPath $sourceRoot -Force | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $candidateRoot -Recurse -Force }

    $archivedCompiler = Join-Path $sourceRoot 'Stage0\SharnouCompiler.ps1'
    $archivedVerifier = Join-Path $sourceRoot 'Tools\SharnouPEVerify.ps1'
    if (-not (Test-Path -LiteralPath $archivedCompiler -PathType Leaf) -or -not (Test-Path -LiteralPath $archivedVerifier -PathType Leaf)) { throw 'Historical M1-M6 compiler/verifier source members are missing from the verified extraction.' }
    $archivedCompilerHash = Get-H4Sha256 $archivedCompiler
    $archivedVerifierHash = Get-H4Sha256 $archivedVerifier
    if ($archivedCompilerHash -cne 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9') { throw 'Original M6 compiler member hash does not match the preserved historical failure artifact.' }
    if ($archivedVerifierHash -cne '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80') { throw 'Original M6 verifier member hash does not match the preserved historical failure artifact.' }

    $candidateFiles = @(
        'Stage0/SharnouCompiler.ps1',
        'Tools/SharnouPEVerify.ps1',
        'Tools/SharnouWin64Abi.psm1',
        'Tools/SharnouWin64OsUnwind.psm1',
        'Projects/DevAgent/Abi/GfxNativeWin64NetworkAbi.v1.json'
    )
    foreach ($relative in $candidateFiles) {
        $source = Join-Path $repoRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar))
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw ("H.4 candidate source is missing: {0}" -f $relative) }
        $destination = Join-Path $candidateRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar))
        $directory = Split-Path -Parent $destination
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
        Copy-Item -LiteralPath $source -Destination $destination -Force
    }

    $stage2Original = Join-Path $candidateRoot 'Tests\Test-Stage2.ps1'
    $stage2Fixture = Join-Path $candidateRoot 'Tests\Negative\UnsupportedSyntax.sharnou'
    $positiveRoot = Join-Path $candidateRoot 'Tests\Positive'
    $stage2Adapter = Join-Path $candidateRoot 'Tests\Test-Stage2-H4-Compatibility.ps1'
    foreach ($required in @($stage2Original,$stage2Fixture)) { if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw ("Required frozen Stage 2 input is missing: {0}" -f $required) } }
    $stage2OriginalHash = Get-H4Sha256 $stage2Original
    $stage2FixtureHash = Get-H4Sha256 $stage2Fixture
    $stage2Text = [IO.File]::ReadAllText($stage2Original)
    $obsoleteNegativeEntry = "    [pscustomobject]@{ Name = 'Unsupported statement syntax'; File = 'UnsupportedSyntax.sharnou' },"
    $positiveMarker = '$positiveCases = @('
    $currentPositiveEntry = "    [pscustomobject]@{ Name = 'If statement supported by Stage 7A'; File = 'IfStatementNowSupported.sharnou'; Expected = 'unsupported' } ,"
    if (-not $stage2Text.Contains($obsoleteNegativeEntry) -or -not $stage2Text.Contains($positiveMarker)) { throw 'Frozen Stage 2 case layout differs from the reviewed compatibility transformation; refusing an implicit rewrite.' }
    $stage2Text = $stage2Text.Replace($obsoleteNegativeEntry,'')
    $stage2Text = $stage2Text.Replace($positiveMarker,$positiveMarker + [Environment]::NewLine + $currentPositiveEntry)
    [IO.File]::WriteAllText($stage2Adapter,$stage2Text,([Text.UTF8Encoding]::new($false)))
    $adaptedFixture = Join-Path $positiveRoot 'IfStatementNowSupported.sharnou'
    if (-not (Test-Path -LiteralPath $positiveRoot -PathType Container)) { $null = New-Item -ItemType Directory -Path $positiveRoot -Force }
    Copy-Item -LiteralPath $stage2Fixture -Destination $adaptedFixture -Force
    $null = Copy-Item -LiteralPath $stage2Adapter -Destination (Join-Path $outputRoot 'Test-Stage2-H4-Compatibility.ps1') -PassThru

    # The frozen PE-verifier suite consumes Build\Hello.exe. The archived runner's
    # Build.ps1 produces thirteen unrelated outputs; create only the suite's exact
    # prerequisite using the H.4 candidate compiler and verifier on this isolated tree.
    $buildRoot = Join-Path $candidateRoot 'Build'
    if (-not (Test-Path -LiteralPath $buildRoot -PathType Container)) { $null = New-Item -ItemType Directory -Path $buildRoot -Force }
    $helloSource = Join-Path $candidateRoot 'Examples\Hello.sharnou'
    $helloOutput = Join-Path $buildRoot 'Hello.exe'
    $h4Compiler = Join-Path $candidateRoot 'Stage0\SharnouCompiler.ps1'
    $h4Verifier = Join-Path $candidateRoot 'Tools\SharnouPEVerify.ps1'
    if (-not (Test-Path -LiteralPath $helloSource -PathType Leaf)) { throw 'Frozen PE-verifier Hello source fixture is missing.' }
    if (Test-Path -LiteralPath $helloOutput) { Remove-Item -LiteralPath $helloOutput -Force }
    & $h4Compiler -Source $helloSource -Output $helloOutput
    if (-not (Test-Path -LiteralPath $helloOutput -PathType Leaf) -or (Get-Item -LiteralPath $helloOutput).Length -le 0) {
        throw 'H.4 candidate compiler did not produce the PE-verifier suite prerequisite.'
    }
    & $h4Verifier -Path $helloOutput
    $peVerifierPrerequisite = [pscustomobject]@{
        source = 'Examples/Hello.sharnou'
        sourceSha256 = (Get-H4Sha256 $helloSource)
        compilerSha256 = (Get-H4Sha256 $h4Compiler)
        verifierSha256 = (Get-H4Sha256 $h4Verifier)
        output = 'Build/Hello.exe'
        outputBytes = (Get-Item -LiteralPath $helloOutput).Length
        outputSha256 = (Get-H4Sha256 $helloOutput)
        producedByH4Candidate = $true
        independentlyVerified = $true
    }
    $prerequisitePath = Join-Path $outputRoot 'PEVerifier-prerequisite.v1.json'
    [IO.File]::WriteAllText($prerequisitePath,(ConvertTo-Json -InputObject $peVerifierPrerequisite -Depth 8),([Text.UTF8Encoding]::new($false)))
    Write-Host ('H.4 PE verifier fixture prerequisite: PASS; SHA-256=' + $peVerifierPrerequisite.outputSha256) -ForegroundColor Green

    $suiteDefinitions = @(
        [pscustomobject]@{ Name='Stage2'; Path=$stage2Adapter; Expected=25; Pattern='(?m)^Stage 2 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage4'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage4.ps1'); Expected=20; Pattern='(?m)^Stage 4 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='PEVerifier'; Path=(Join-Path $candidateRoot 'Tests\Test-PEVerifier.ps1'); Expected=4; Pattern='(?m)^PE verifier tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage5'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage5.ps1'); Expected=25; Pattern='(?m)^Stage 5 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage6'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage6.ps1'); Expected=9; Pattern='(?m)^Stage 6 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' }
    )

    $candidateHashes = @{}
    foreach ($relative in $candidateFiles) {
        $candidateHashes[$relative] = Get-H4Sha256 (Join-Path $repoRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar)))
    }
    $suiteResults = New-Object 'System.Collections.Generic.List[object]'
    $totalPassed = 0
    $totalFailed = 0
    $totalExecuted = 0
    $previousBaselineMode = [Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6')
    [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6','1','Process')
    try {
        foreach ($suite in $suiteDefinitions) {
            if (-not (Test-Path -LiteralPath $suite.Path -PathType Leaf)) { throw ("Baseline suite file is missing: {0}" -f $suite.Path) }
            $stdoutPath = Join-Path $outputRoot ($suite.Name + '.stdout.log')
            $stderrPath = Join-Path $outputRoot ($suite.Name + '.stderr.log')
            $exitCode = Invoke-H4SuiteProcess -ScriptPath $suite.Path -WorkingDirectory $candidateRoot -StdoutPath $stdoutPath -StderrPath $stderrPath
            $stdout = [IO.File]::ReadAllText($stdoutPath)
            $stderr = [IO.File]::ReadAllText($stderrPath)
            $match = [regex]::Match($stdout,$suite.Pattern)
            if (-not $match.Success) { throw ("{0} did not emit its exact expected summary. Exit={1}; stderr={2}" -f $suite.Name,$exitCode,$stderr) }
            $passed = [int]$match.Groups[1].Value
            $failed = [int]$match.Groups[2].Value
            $executed = [int]$match.Groups[3].Value
            $skipped = [regex]::Matches($stdout,'(?m)^SKIP:').Count
            if ($exitCode -ne 0 -or $passed -ne $suite.Expected -or $failed -ne 0 -or $executed -ne $suite.Expected -or $skipped -ne 0) {
                throw ("{0} qualification failed: exit={1} passed={2} failed={3} executed={4} skipped={5}; expected {6}/0/{6}/0." -f $suite.Name,$exitCode,$passed,$failed,$executed,$skipped,$suite.Expected)
            }
            $totalPassed += $passed; $totalFailed += $failed; $totalExecuted += $executed
            $suiteResults.Add([pscustomobject]@{ name=$suite.Name; exitCode=$exitCode; passed=$passed; failed=$failed; executed=$executed; skipped=$skipped; stdout=[IO.Path]::GetFileName($stdoutPath); stderr=[IO.Path]::GetFileName($stderrPath); scriptSha256=(Get-H4Sha256 $suite.Path) })
            Write-Host ("H.4 M1-M6 suite {0}: {1}/{2} PASS" -f $suite.Name,$passed,$executed) -ForegroundColor Green
        }
    }
    finally { [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6',$previousBaselineMode,'Process') }

    if ($totalExecuted -ne 83 -or $totalPassed -ne 83 -or $totalFailed -ne 0) { throw ("M1-M6 aggregate is not 83/83: executed={0}, passed={1}, failed={2}." -f $totalExecuted,$totalPassed,$totalFailed) }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $record = [pscustomobject]@{
        schema='sharnou-h4-m1m6-83-replay/1'
        status='PASS'
        repositoryCommit=$env:GITHUB_SHA
        branch=$env:GITHUB_REF_NAME
        workflowRunId=$env:GITHUB_RUN_ID
        workflowAttempt=$env:GITHUB_RUN_ATTEMPT
        operatingSystem=[pscustomobject]@{ caption=$os.Caption; version=$os.Version; buildNumber=$os.BuildNumber; architecture=$os.OSArchitecture }
        powershell=[pscustomobject]@{ version=$PSVersionTable.PSVersion.ToString(); edition=$PSVersionTable.PSEdition; is64Bit=[Environment]::Is64BitProcess }
        sourceArchive=[pscustomobject]@{ sha256=$inventory.sourceArchive.sha256; bytes=$inventory.sourceArchive.byteLength; fileCount=$inventory.sourceArchive.fileCount; entryCount=$inventory.sourceArchive.entryCount }
        originalSidecar=[pscustomobject]@{ sha256=$inventory.sidecar.sha256; entries=$inventory.sidecar.entries; verified=$inventory.sidecar.verified }
        preservedHistoricalM6=[pscustomobject]@{ compilerSha256=$archivedCompilerHash; verifierSha256=$archivedVerifierHash; historicalImportTableDisposition='FAILED'; executed=$false }
        h4Candidate=[pscustomobject]@{ sourceCommit=$env:GITHUB_SHA; files=$candidateHashes }
        compatibilityAdapter=[pscustomobject]@{ transformation='Remove only the frozen Stage 2 negative-case entry for the now-supported if statement; add the identical frozen fixture as a positive Stage 7A case.'; originalStage2ScriptSha256=$stage2OriginalHash; originalFixtureSha256=$stage2FixtureHash; adapterSha256=(Get-H4Sha256 (Join-Path $outputRoot 'Test-Stage2-H4-Compatibility.ps1')); adaptedFixtureSha256=(Get-H4Sha256 $adaptedFixture); sourceArchiveUnmodified=$true }
        peVerifierPrerequisite=$peVerifierPrerequisite
        suites=$suiteResults.ToArray()
        totals=[pscustomobject]@{ executed=$totalExecuted; passed=$totalPassed; failed=$totalFailed; skipped=0 }
        sourceExecutionPolicy='Only source/test inputs were extracted; no archive-contained executable, DLL, driver or command file was executed. Fresh PEs were produced by the H.4 compiler.'
    }
    $recordPath = Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'
    [IO.File]::WriteAllText($recordPath,(ConvertTo-Json -InputObject $record -Depth 16),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4 M1-M6 original-source replay: PASS (83/83)' -ForegroundColor Green
    Write-Host ('Compiler SHA-256: ' + $candidateHashes['Stage0/SharnouCompiler.ps1'])
    Write-Host ('PE verifier SHA-256: ' + $candidateHashes['Tools/SharnouPEVerify.ps1'])
    Write-Host ('Evidence: ' + $outputRoot)
}
catch {
    $failure = [pscustomobject]@{ schema='sharnou-h4-m1m6-83-replay/1'; status='FAIL'; error=[string]$_.Exception.Message; repositoryCommit=$env:GITHUB_SHA; branch=$env:GITHUB_REF_NAME; workflowRunId=$env:GITHUB_RUN_ID; sourceArchiveSha256=$expectedArchiveHash; historicalM6ImportTableDisposition='FAILED_PRESERVED' }
    if (Test-Path -LiteralPath $outputRoot -PathType Container) { [IO.File]::WriteAllText((Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'),(ConvertTo-Json -InputObject $failure -Depth 8),([Text.UTF8Encoding]::new($false))) }
    Write-Error ('H.4 M1-M6 original-source replay failed closed: ' + $_.Exception.Message)
    throw
}
finally {
    Set-Location -LiteralPath $originalLocation
    if ($workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
 },
        [pscustomobject]@{ Name='Stage4'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage4.ps1'); Expected=20; Pattern='(?m)^Stage 4 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='PEVerifier'; Path=(Join-Path $candidateRoot 'Tests\Test-PEVerifier.ps1'); Expected=4; Pattern='(?m)^PE verifier tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage5'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage5.ps1'); Expected=25; Pattern='(?m)^Stage 5 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage6'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage6.ps1'); Expected=9; Pattern='(?m)^Stage 6 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' }
    )

    $candidateHashes = @{}
    foreach ($relative in $candidateFiles) {
        $candidateHashes[$relative] = Get-H4Sha256 (Join-Path $repoRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar)))
    }
    $suiteResults = New-Object 'System.Collections.Generic.List[object]'
    $totalPassed = 0
    $totalFailed = 0
    $totalExecuted = 0
    $previousBaselineMode = [Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6')
    [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6','1','Process')
    try {
        foreach ($suite in $suiteDefinitions) {
            if (-not (Test-Path -LiteralPath $suite.Path -PathType Leaf)) { throw ("Baseline suite file is missing: {0}" -f $suite.Path) }
            $stdoutPath = Join-Path $outputRoot ($suite.Name + '.stdout.log')
            $stderrPath = Join-Path $outputRoot ($suite.Name + '.stderr.log')
            $exitCode = Invoke-H4SuiteProcess -ScriptPath $suite.Path -WorkingDirectory $candidateRoot -StdoutPath $stdoutPath -StderrPath $stderrPath
            $stdout = [IO.File]::ReadAllText($stdoutPath)
            $stderr = [IO.File]::ReadAllText($stderrPath)
            $match = [regex]::Match($stdout,$suite.Pattern)
            if (-not $match.Success) { throw ("{0} did not emit its exact expected summary. Exit={1}; stderr={2}" -f $suite.Name,$exitCode,$stderr) }
            $passed = [int]$match.Groups[1].Value
            $failed = [int]$match.Groups[2].Value
            $executed = [int]$match.Groups[3].Value
            $skipped = [regex]::Matches($stdout,'(?m)^SKIP:').Count
            if ($exitCode -ne 0 -or $passed -ne $suite.Expected -or $failed -ne 0 -or $executed -ne $suite.Expected -or $skipped -ne 0) {
                throw ("{0} qualification failed: exit={1} passed={2} failed={3} executed={4} skipped={5}; expected {6}/0/{6}/0." -f $suite.Name,$exitCode,$passed,$failed,$executed,$skipped,$suite.Expected)
            }
            $totalPassed += $passed; $totalFailed += $failed; $totalExecuted += $executed
            $suiteResults.Add([pscustomobject]@{ name=$suite.Name; exitCode=$exitCode; passed=$passed; failed=$failed; executed=$executed; skipped=$skipped; stdout=[IO.Path]::GetFileName($stdoutPath); stderr=[IO.Path]::GetFileName($stderrPath); scriptSha256=(Get-H4Sha256 $suite.Path) })
            Write-Host ("H.4 M1-M6 suite {0}: {1}/{2} PASS" -f $suite.Name,$passed,$executed) -ForegroundColor Green
        }
    }
    finally { [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6',$previousBaselineMode,'Process') }

    if ($totalExecuted -ne 83 -or $totalPassed -ne 83 -or $totalFailed -ne 0) { throw ("M1-M6 aggregate is not 83/83: executed={0}, passed={1}, failed={2}." -f $totalExecuted,$totalPassed,$totalFailed) }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $record = [pscustomobject]@{
        schema='sharnou-h4-m1m6-83-replay/1'
        status='PASS'
        repositoryCommit=$env:GITHUB_SHA
        branch=$env:GITHUB_REF_NAME
        workflowRunId=$env:GITHUB_RUN_ID
        workflowAttempt=$env:GITHUB_RUN_ATTEMPT
        operatingSystem=[pscustomobject]@{ caption=$os.Caption; version=$os.Version; buildNumber=$os.BuildNumber; architecture=$os.OSArchitecture }
        powershell=[pscustomobject]@{ version=$PSVersionTable.PSVersion.ToString(); edition=$PSVersionTable.PSEdition; is64Bit=[Environment]::Is64BitProcess }
        sourceArchive=[pscustomobject]@{ sha256=$inventory.sourceArchive.sha256; bytes=$inventory.sourceArchive.byteLength; fileCount=$inventory.sourceArchive.fileCount; entryCount=$inventory.sourceArchive.entryCount }
        originalSidecar=[pscustomobject]@{ sha256=$inventory.sidecar.sha256; entries=$inventory.sidecar.entries; verified=$inventory.sidecar.verified }
        preservedHistoricalM6=[pscustomobject]@{ compilerSha256=$archivedCompilerHash; verifierSha256=$archivedVerifierHash; historicalImportTableDisposition='FAILED'; executed=$false }
        h4Candidate=[pscustomobject]@{ sourceCommit=$env:GITHUB_SHA; files=$candidateHashes }
        compatibilityAdapter=[pscustomobject]@{ transformation='Remove only the frozen Stage 2 negative-case entry for the now-supported if statement; add the identical frozen fixture as a positive Stage 7A case.'; originalStage2ScriptSha256=$stage2OriginalHash; originalFixtureSha256=$stage2FixtureHash; adapterSha256=(Get-H4Sha256 (Join-Path $outputRoot 'Test-Stage2-H4-Compatibility.ps1')); adaptedFixtureSha256=(Get-H4Sha256 $adaptedFixture); sourceArchiveUnmodified=$true }
        suites=$suiteResults.ToArray()
        totals=[pscustomobject]@{ executed=$totalExecuted; passed=$totalPassed; failed=$totalFailed; skipped=0 }
        sourceExecutionPolicy='Only source/test inputs were extracted; no archive-contained executable, DLL, driver or command file was executed. Fresh PEs were produced by the H.4 compiler.'
    }
    $recordPath = Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'
    [IO.File]::WriteAllText($recordPath,(ConvertTo-Json -InputObject $record -Depth 16),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4 M1-M6 original-source replay: PASS (83/83)' -ForegroundColor Green
    Write-Host ('Compiler SHA-256: ' + $candidateHashes['Stage0/SharnouCompiler.ps1'])
    Write-Host ('PE verifier SHA-256: ' + $candidateHashes['Tools/SharnouPEVerify.ps1'])
    Write-Host ('Evidence: ' + $outputRoot)
}
catch {
    $failure = [pscustomobject]@{ schema='sharnou-h4-m1m6-83-replay/1'; status='FAIL'; error=[string]$_.Exception.Message; repositoryCommit=$env:GITHUB_SHA; branch=$env:GITHUB_REF_NAME; workflowRunId=$env:GITHUB_RUN_ID; sourceArchiveSha256=$expectedArchiveHash; historicalM6ImportTableDisposition='FAILED_PRESERVED' }
    if (Test-Path -LiteralPath $outputRoot -PathType Container) { [IO.File]::WriteAllText((Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'),(ConvertTo-Json -InputObject $failure -Depth 8),([Text.UTF8Encoding]::new($false))) }
    Write-Error ('H.4 M1-M6 original-source replay failed closed: ' + $_.Exception.Message)
    throw
}
finally {
    Set-Location -LiteralPath $originalLocation
    if ($workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
 },
        [pscustomobject]@{ Name='Stage4'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage4.ps1'); Expected=20; Pattern='(?m)^Stage 4 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='PEVerifier'; Path=(Join-Path $candidateRoot 'Tests\Test-PEVerifier.ps1'); Expected=4; Pattern='(?m)^PE verifier tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage5'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage5.ps1'); Expected=25; Pattern='(?m)^Stage 5 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage6'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage6.ps1'); Expected=9; Pattern='(?m)^Stage 6 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' }
    )

    $candidateHashes = @{}
    foreach ($relative in $candidateFiles) {
        $candidateHashes[$relative] = Get-H4Sha256 (Join-Path $repoRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar)))
    }
    $suiteResults = New-Object 'System.Collections.Generic.List[object]'
    $totalPassed = 0
    $totalFailed = 0
    $totalExecuted = 0
    $previousBaselineMode = [Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6')
    [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6','1','Process')
    try {
        foreach ($suite in $suiteDefinitions) {
            if (-not (Test-Path -LiteralPath $suite.Path -PathType Leaf)) { throw ("Baseline suite file is missing: {0}" -f $suite.Path) }
            $stdoutPath = Join-Path $outputRoot ($suite.Name + '.stdout.log')
            $stderrPath = Join-Path $outputRoot ($suite.Name + '.stderr.log')
            $exitCode = Invoke-H4SuiteProcess -ScriptPath $suite.Path -WorkingDirectory $candidateRoot -StdoutPath $stdoutPath -StderrPath $stderrPath
            $stdout = [IO.File]::ReadAllText($stdoutPath)
            $stderr = [IO.File]::ReadAllText($stderrPath)
            $match = [regex]::Match($stdout,$suite.Pattern)
            if (-not $match.Success) { throw ("{0} did not emit its exact expected summary. Exit={1}; stderr={2}" -f $suite.Name,$exitCode,$stderr) }
            $passed = [int]$match.Groups[1].Value
            $failed = [int]$match.Groups[2].Value
            $executed = [int]$match.Groups[3].Value
            $skipped = [regex]::Matches($stdout,'(?m)^SKIP:').Count
            if ($exitCode -ne 0 -or $passed -ne $suite.Expected -or $failed -ne 0 -or $executed -ne $suite.Expected -or $skipped -ne 0) {
                throw ("{0} qualification failed: exit={1} passed={2} failed={3} executed={4} skipped={5}; expected {6}/0/{6}/0." -f $suite.Name,$exitCode,$passed,$failed,$executed,$skipped,$suite.Expected)
            }
            $totalPassed += $passed; $totalFailed += $failed; $totalExecuted += $executed
            $suiteResults.Add([pscustomobject]@{ name=$suite.Name; exitCode=$exitCode; passed=$passed; failed=$failed; executed=$executed; skipped=$skipped; stdout=[IO.Path]::GetFileName($stdoutPath); stderr=[IO.Path]::GetFileName($stderrPath); scriptSha256=(Get-H4Sha256 $suite.Path) })
            Write-Host ("H.4 M1-M6 suite {0}: {1}/{2} PASS" -f $suite.Name,$passed,$executed) -ForegroundColor Green
        }
    }
    finally { [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6',$previousBaselineMode,'Process') }

    if ($totalExecuted -ne 83 -or $totalPassed -ne 83 -or $totalFailed -ne 0) { throw ("M1-M6 aggregate is not 83/83: executed={0}, passed={1}, failed={2}." -f $totalExecuted,$totalPassed,$totalFailed) }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $record = [pscustomobject]@{
        schema='sharnou-h4-m1m6-83-replay/1'
        status='PASS'
        repositoryCommit=$env:GITHUB_SHA
        branch=$env:GITHUB_REF_NAME
        workflowRunId=$env:GITHUB_RUN_ID
        workflowAttempt=$env:GITHUB_RUN_ATTEMPT
        operatingSystem=[pscustomobject]@{ caption=$os.Caption; version=$os.Version; buildNumber=$os.BuildNumber; architecture=$os.OSArchitecture }
        powershell=[pscustomobject]@{ version=$PSVersionTable.PSVersion.ToString(); edition=$PSVersionTable.PSEdition; is64Bit=[Environment]::Is64BitProcess }
        sourceArchive=[pscustomobject]@{ sha256=$inventory.sourceArchive.sha256; bytes=$inventory.sourceArchive.byteLength; fileCount=$inventory.sourceArchive.fileCount; entryCount=$inventory.sourceArchive.entryCount }
        originalSidecar=[pscustomobject]@{ sha256=$inventory.sidecar.sha256; entries=$inventory.sidecar.entries; verified=$inventory.sidecar.verified }
        preservedHistoricalM6=[pscustomobject]@{ compilerSha256=$archivedCompilerHash; verifierSha256=$archivedVerifierHash; historicalImportTableDisposition='FAILED'; executed=$false }
        h4Candidate=[pscustomobject]@{ sourceCommit=$env:GITHUB_SHA; files=$candidateHashes }
        compatibilityAdapter=[pscustomobject]@{ transformation='Remove only the frozen Stage 2 negative-case entry for the now-supported if statement; add the identical frozen fixture as a positive Stage 7A case.'; originalStage2ScriptSha256=$stage2OriginalHash; originalFixtureSha256=$stage2FixtureHash; adapterSha256=(Get-H4Sha256 (Join-Path $outputRoot 'Test-Stage2-H4-Compatibility.ps1')); adaptedFixtureSha256=(Get-H4Sha256 $adaptedFixture); sourceArchiveUnmodified=$true }
        peVerifierPrerequisite=$peVerifierPrerequisite
        suites=$suiteResults.ToArray()
        totals=[pscustomobject]@{ executed=$totalExecuted; passed=$totalPassed; failed=$totalFailed; skipped=0 }
        sourceExecutionPolicy='Only source/test inputs were extracted; no archive-contained executable, DLL, driver or command file was executed. Fresh PEs were produced by the H.4 compiler.'
    }
    $recordPath = Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'
    [IO.File]::WriteAllText($recordPath,(ConvertTo-Json -InputObject $record -Depth 16),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4 M1-M6 original-source replay: PASS (83/83)' -ForegroundColor Green
    Write-Host ('Compiler SHA-256: ' + $candidateHashes['Stage0/SharnouCompiler.ps1'])
    Write-Host ('PE verifier SHA-256: ' + $candidateHashes['Tools/SharnouPEVerify.ps1'])
    Write-Host ('Evidence: ' + $outputRoot)
}
catch {
    $failure = [pscustomobject]@{ schema='sharnou-h4-m1m6-83-replay/1'; status='FAIL'; error=[string]$_.Exception.Message; repositoryCommit=$env:GITHUB_SHA; branch=$env:GITHUB_REF_NAME; workflowRunId=$env:GITHUB_RUN_ID; sourceArchiveSha256=$expectedArchiveHash; historicalM6ImportTableDisposition='FAILED_PRESERVED' }
    if (Test-Path -LiteralPath $outputRoot -PathType Container) { [IO.File]::WriteAllText((Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'),(ConvertTo-Json -InputObject $failure -Depth 8),([Text.UTF8Encoding]::new($false))) }
    Write-Error ('H.4 M1-M6 original-source replay failed closed: ' + $_.Exception.Message)
    throw
}
finally {
    Set-Location -LiteralPath $originalLocation
    if ($workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
 },
        [pscustomobject]@{ Name='Stage4'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage4.ps1'); Expected=20; Pattern='(?m)^Stage 4 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='PEVerifier'; Path=(Join-Path $candidateRoot 'Tests\Test-PEVerifier.ps1'); Expected=4; Pattern='(?m)^PE verifier tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage5'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage5.ps1'); Expected=25; Pattern='(?m)^Stage 5 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' },
        [pscustomobject]@{ Name='Stage6'; Path=(Join-Path $candidateRoot 'Tests\Test-Stage6.ps1'); Expected=9; Pattern='(?m)^Stage 6 tests: (\d+) passed, (\d+) failed, (\d+) total\.$' }
    )

    $candidateHashes = @{}
    foreach ($relative in $candidateFiles) {
        $candidateHashes[$relative] = Get-H4Sha256 (Join-Path $repoRoot ($relative.Replace('/',[IO.Path]::DirectorySeparatorChar)))
    }
    $suiteResults = New-Object 'System.Collections.Generic.List[object]'
    $totalPassed = 0
    $totalFailed = 0
    $totalExecuted = 0
    $previousBaselineMode = [Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6')
    [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6','1','Process')
    try {
        foreach ($suite in $suiteDefinitions) {
            if (-not (Test-Path -LiteralPath $suite.Path -PathType Leaf)) { throw ("Baseline suite file is missing: {0}" -f $suite.Path) }
            $stdoutPath = Join-Path $outputRoot ($suite.Name + '.stdout.log')
            $stderrPath = Join-Path $outputRoot ($suite.Name + '.stderr.log')
            $exitCode = Invoke-H4SuiteProcess -ScriptPath $suite.Path -WorkingDirectory $candidateRoot -StdoutPath $stdoutPath -StderrPath $stderrPath
            $stdout = [IO.File]::ReadAllText($stdoutPath)
            $stderr = [IO.File]::ReadAllText($stderrPath)
            $match = [regex]::Match($stdout,$suite.Pattern)
            if (-not $match.Success) { throw ("{0} did not emit its exact expected summary. Exit={1}; stderr={2}" -f $suite.Name,$exitCode,$stderr) }
            $passed = [int]$match.Groups[1].Value
            $failed = [int]$match.Groups[2].Value
            $executed = [int]$match.Groups[3].Value
            $skipped = [regex]::Matches($stdout,'(?m)^SKIP:').Count
            if ($exitCode -ne 0 -or $passed -ne $suite.Expected -or $failed -ne 0 -or $executed -ne $suite.Expected -or $skipped -ne 0) {
                throw ("{0} qualification failed: exit={1} passed={2} failed={3} executed={4} skipped={5}; expected {6}/0/{6}/0." -f $suite.Name,$exitCode,$passed,$failed,$executed,$skipped,$suite.Expected)
            }
            $totalPassed += $passed; $totalFailed += $failed; $totalExecuted += $executed
            $suiteResults.Add([pscustomobject]@{ name=$suite.Name; exitCode=$exitCode; passed=$passed; failed=$failed; executed=$executed; skipped=$skipped; stdout=[IO.Path]::GetFileName($stdoutPath); stderr=[IO.Path]::GetFileName($stderrPath); scriptSha256=(Get-H4Sha256 $suite.Path) })
            Write-Host ("H.4 M1-M6 suite {0}: {1}/{2} PASS" -f $suite.Name,$passed,$executed) -ForegroundColor Green
        }
    }
    finally { [Environment]::SetEnvironmentVariable('SHARNOU_BASELINE_M1_M6',$previousBaselineMode,'Process') }

    if ($totalExecuted -ne 83 -or $totalPassed -ne 83 -or $totalFailed -ne 0) { throw ("M1-M6 aggregate is not 83/83: executed={0}, passed={1}, failed={2}." -f $totalExecuted,$totalPassed,$totalFailed) }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $record = [pscustomobject]@{
        schema='sharnou-h4-m1m6-83-replay/1'
        status='PASS'
        repositoryCommit=$env:GITHUB_SHA
        branch=$env:GITHUB_REF_NAME
        workflowRunId=$env:GITHUB_RUN_ID
        workflowAttempt=$env:GITHUB_RUN_ATTEMPT
        operatingSystem=[pscustomobject]@{ caption=$os.Caption; version=$os.Version; buildNumber=$os.BuildNumber; architecture=$os.OSArchitecture }
        powershell=[pscustomobject]@{ version=$PSVersionTable.PSVersion.ToString(); edition=$PSVersionTable.PSEdition; is64Bit=[Environment]::Is64BitProcess }
        sourceArchive=[pscustomobject]@{ sha256=$inventory.sourceArchive.sha256; bytes=$inventory.sourceArchive.byteLength; fileCount=$inventory.sourceArchive.fileCount; entryCount=$inventory.sourceArchive.entryCount }
        originalSidecar=[pscustomobject]@{ sha256=$inventory.sidecar.sha256; entries=$inventory.sidecar.entries; verified=$inventory.sidecar.verified }
        preservedHistoricalM6=[pscustomobject]@{ compilerSha256=$archivedCompilerHash; verifierSha256=$archivedVerifierHash; historicalImportTableDisposition='FAILED'; executed=$false }
        h4Candidate=[pscustomobject]@{ sourceCommit=$env:GITHUB_SHA; files=$candidateHashes }
        compatibilityAdapter=[pscustomobject]@{ transformation='Remove only the frozen Stage 2 negative-case entry for the now-supported if statement; add the identical frozen fixture as a positive Stage 7A case.'; originalStage2ScriptSha256=$stage2OriginalHash; originalFixtureSha256=$stage2FixtureHash; adapterSha256=(Get-H4Sha256 (Join-Path $outputRoot 'Test-Stage2-H4-Compatibility.ps1')); adaptedFixtureSha256=(Get-H4Sha256 $adaptedFixture); sourceArchiveUnmodified=$true }
        suites=$suiteResults.ToArray()
        totals=[pscustomobject]@{ executed=$totalExecuted; passed=$totalPassed; failed=$totalFailed; skipped=0 }
        sourceExecutionPolicy='Only source/test inputs were extracted; no archive-contained executable, DLL, driver or command file was executed. Fresh PEs were produced by the H.4 compiler.'
    }
    $recordPath = Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'
    [IO.File]::WriteAllText($recordPath,(ConvertTo-Json -InputObject $record -Depth 16),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4 M1-M6 original-source replay: PASS (83/83)' -ForegroundColor Green
    Write-Host ('Compiler SHA-256: ' + $candidateHashes['Stage0/SharnouCompiler.ps1'])
    Write-Host ('PE verifier SHA-256: ' + $candidateHashes['Tools/SharnouPEVerify.ps1'])
    Write-Host ('Evidence: ' + $outputRoot)
}
catch {
    $failure = [pscustomobject]@{ schema='sharnou-h4-m1m6-83-replay/1'; status='FAIL'; error=[string]$_.Exception.Message; repositoryCommit=$env:GITHUB_SHA; branch=$env:GITHUB_REF_NAME; workflowRunId=$env:GITHUB_RUN_ID; sourceArchiveSha256=$expectedArchiveHash; historicalM6ImportTableDisposition='FAILED_PRESERVED' }
    if (Test-Path -LiteralPath $outputRoot -PathType Container) { [IO.File]::WriteAllText((Join-Path $outputRoot 'M1-M6-83-Replay-Execution.v1.json'),(ConvertTo-Json -InputObject $failure -Depth 8),([Text.UTF8Encoding]::new($false))) }
    Write-Error ('H.4 M1-M6 original-source replay failed closed: ' + $_.Exception.Message)
    throw
}
finally {
    Set-Location -LiteralPath $originalLocation
    if ($workRoot -and (Test-Path -LiteralPath $workRoot -PathType Container)) { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
