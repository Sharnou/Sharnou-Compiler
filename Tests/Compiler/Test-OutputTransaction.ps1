[CmdletBinding()]
param(
    [switch]$RecordExistingGaps
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$buildRoot = Join-Path $repoRoot 'Build\CompilerOutputTransactionAudit'
$powerShellExe = Join-Path $PSHOME 'powershell.exe'
foreach ($required in @($compilerPath,$powerShellExe)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required output-transaction audit input is missing: $required" }
}
if (Test-Path -LiteralPath $buildRoot -PathType Container) {
    Remove-Item -LiteralPath $buildRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$script:Checks = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'
$script:Observations = New-Object 'System.Collections.Generic.List[object]'
function Assert-OutputAudit {
    param([bool]$Condition,[string]$Message)
    $script:Checks++
    if ($Condition) {
        Write-Host "PASS: $Message"
    } else {
        $script:Failures.Add($Message)
        Write-Host "FAIL: $Message"
    }
}
function Get-OutputAuditHash {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return ([string](Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash).ToLowerInvariant()
}
function Invoke-CompilerOutputAuditCase {
    param(
        [string]$Name,
        [string]$SourcePath,
        [string]$OutputPath,
        [string]$LogPath,
        [string]$SentinelText = '',
        [string]$InputFilePath = '',
        [switch]$UseExistingOutput
    )
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) { throw "Audit source file is missing for case '$Name'." }
    $outputDirectory = [IO.Path]::GetDirectoryName($OutputPath)
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    if ($UseExistingOutput) {
        if (-not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) { throw "Pre-existing output is missing for case '$Name'." }
    } else {
        if (Test-Path -LiteralPath $OutputPath -PathType Leaf) { Remove-Item -LiteralPath $OutputPath -Force }
        [IO.File]::WriteAllText($OutputPath,$SentinelText,[Text.Encoding]::ASCII)
    }
    $beforeHash = Get-OutputAuditHash -Path $OutputPath
    $beforeBytes = [long](Get-Item -LiteralPath $OutputPath).Length
    $inputBeforeHash = if (-not [string]::IsNullOrWhiteSpace($InputFilePath)) { Get-OutputAuditHash -Path $InputFilePath } else { $null }
    $stderrPath = [IO.Path]::ChangeExtension($LogPath,'.stderr.log')
    foreach ($logFile in @($LogPath,$stderrPath)) {
        if (Test-Path -LiteralPath $logFile -PathType Leaf) { Remove-Item -LiteralPath $logFile -Force }
    }
    $argumentLine = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Source "{1}" -Output "{2}"' -f $compilerPath,$SourcePath,$OutputPath
    $process = Start-Process -FilePath $powerShellExe -ArgumentList $argumentLine -Wait -PassThru -NoNewWindow -RedirectStandardOutput $LogPath -RedirectStandardError $stderrPath
    $exitCode = [int]$process.ExitCode
    $afterHash = Get-OutputAuditHash -Path $OutputPath
    $afterBytes = if (Test-Path -LiteralPath $OutputPath -PathType Leaf) { [long](Get-Item -LiteralPath $OutputPath).Length } else { [long]-1 }
    $inputAfterHash = if (-not [string]::IsNullOrWhiteSpace($InputFilePath)) { Get-OutputAuditHash -Path $InputFilePath } else { $null }
    $logHash = Get-OutputAuditHash -Path $LogPath
    $failedAsExpected = ($exitCode -ne 0)
    $outputPreserved = ($null -ne $afterHash -and $afterHash -ceq $beforeHash -and $afterBytes -eq $beforeBytes)
    $inputPreserved = ([string]::IsNullOrWhiteSpace($InputFilePath) -or ($null -ne $inputAfterHash -and $inputAfterHash -ceq $inputBeforeHash))
    $destructiveGap = ($failedAsExpected -and (-not $outputPreserved -or -not $inputPreserved))
    $diagnosticParts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($logFile in @($LogPath,$stderrPath)) {
        if (Test-Path -LiteralPath $logFile -PathType Leaf) {
            $diagnosticParts.Add([string](Get-Content -LiteralPath $logFile -Raw))
        }
    }
    $diagnostic = [string]::Join([Environment]::NewLine,$diagnosticParts.ToArray())
    $observation = [pscustomobject]@{
        case = $Name
        compiler_exit_code = $exitCode
        compiler_failed_as_expected = [bool]$failedAsExpected
        output_path = $OutputPath
        output_existed_before = $true
        output_sha256_before = $beforeHash
        output_bytes_before = $beforeBytes
        output_existed_after = [bool]($null -ne $afterHash)
        output_sha256_after = $afterHash
        output_bytes_after = $afterBytes
        output_preserved_byte_for_byte = [bool]$outputPreserved
        input_path = $InputFilePath
        input_sha256_before = $inputBeforeHash
        input_sha256_after = $inputAfterHash
        input_preserved_byte_for_byte = [bool]$inputPreserved
        destructive_publication_gap_reproduced = [bool]$destructiveGap
        compiler_log_sha256 = $logHash
        compiler_stderr_sha256 = (Get-OutputAuditHash -Path $stderrPath)
        process_id = [int]$process.Id
        diagnostic = $diagnostic
    }
    $script:Observations.Add($observation)
    Assert-OutputAudit $failedAsExpected ("Compiler failed for the intended negative case: $Name")
    if ($RecordExistingGaps) {
        Assert-OutputAudit $destructiveGap ("Pre-fix destructive output-publication gap reproduced: $Name")
    } else {
        Assert-OutputAudit $outputPreserved ("Existing output preserved byte-for-byte after failed build: $Name")
        Assert-OutputAudit $inputPreserved ("All source inputs preserved byte-for-byte after failed build: $Name")
    }
}

# Case 1: parser failure must not delete an existing last-known-good executable.
$caseOne = Join-Path $buildRoot 'ExistingOutput'
$caseOneSource = Join-Path $caseOne 'invalid.sharnou'
$caseOneOutput = Join-Path $caseOne 'LastKnownGood.exe'
$caseOneLog = Join-Path $caseOne 'compiler.log'
[IO.Directory]::CreateDirectory($caseOne) | Out-Null
$seedSource = Join-Path $repoRoot 'Examples\ControlFlow\IfElse.sharnou'
if (-not (Test-Path -LiteralPath $seedSource -PathType Leaf)) { throw "Known-good output seed source is missing: $seedSource" }
$seedLog = Join-Path $caseOne 'seed-compiler.log'
$seedArguments = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-Source',$seedSource,'-Output',$caseOneOutput)
& $powerShellExe @seedArguments *> $seedLog
$seedExitCode = [int]$LASTEXITCODE
if ($seedExitCode -ne 0 -or -not (Test-Path -LiteralPath $caseOneOutput -PathType Leaf)) {
    throw "Unable to create a valid pre-existing executable for the output-preservation test; compiler exit code: $seedExitCode."
}
$seedOutputHash = Get-OutputAuditHash -Path $caseOneOutput
[IO.File]::WriteAllText($caseOneSource,'let preserved = ;' + [Environment]::NewLine,[Text.Encoding]::ASCII)
Invoke-CompilerOutputAuditCase -Name 'syntax-failure-preserves-existing-output' -SourcePath $caseOneSource -OutputPath $caseOneOutput -LogPath $caseOneLog -UseExistingOutput

# Case 2: output must not alias or delete a transitive imported module source.
$caseTwo = Join-Path $buildRoot 'ImportedModuleAlias'
$caseTwoRoot = Join-Path $caseTwo 'root.sharnou'
$caseTwoModule = Join-Path $caseTwo 'module.sharnou'
$caseTwoLog = Join-Path $caseTwo 'compiler.log'
[IO.Directory]::CreateDirectory($caseTwo) | Out-Null
[IO.File]::WriteAllText($caseTwoRoot,('import "module.sharnou";' + [Environment]::NewLine),[Text.Encoding]::ASCII)
$moduleText = 'fn imported_value() {' + [Environment]::NewLine + '    return 7;' + [Environment]::NewLine + '}' + [Environment]::NewLine
[IO.File]::WriteAllText($caseTwoModule,$moduleText,[Text.Encoding]::ASCII)
Invoke-CompilerOutputAuditCase -Name 'output-path-aliases-imported-module' -SourcePath $caseTwoRoot -OutputPath $caseTwoModule -LogPath $caseTwoLog -InputFilePath $caseTwoModule -UseExistingOutput

# A failed compilation must also leave no transaction-owned temporary files.
foreach ($caseDirectory in @($caseOne,$caseTwo)) {
    $leftovers = @(Get-ChildItem -LiteralPath $caseDirectory -Filter '.sharnou-txn-*.tmp' -File -Force -ErrorAction Stop)
    $backupLeftovers = @(Get-ChildItem -LiteralPath $caseDirectory -Filter '.sharnou-backup-*.bak' -File -Force -ErrorAction Stop)
    Assert-OutputAudit ($leftovers.Count -eq 0) ("Failed build cleaned its owned temporary output: "+(Split-Path -Leaf $caseDirectory))
    Assert-OutputAudit ($backupLeftovers.Count -eq 0) ("Failed build did not leave a transaction backup: "+(Split-Path -Leaf $caseDirectory))
}

# Case 3: successfully replace a known-good PE only after the new PE verifies.
$caseThree = Join-Path $buildRoot 'SuccessfulAtomicReplacement'
$caseThreeOutput = Join-Path $caseThree 'Published.exe'
$caseThreeSeedLog = Join-Path $caseThree 'seed.stdout.log'
$caseThreeSeedErr = Join-Path $caseThree 'seed.stderr.log'
$caseThreeCompileLog = Join-Path $caseThree 'compile.stdout.log'
$caseThreeCompileErr = Join-Path $caseThree 'compile.stderr.log'
$caseThreeVerifyLog = Join-Path $caseThree 'verify.stdout.log'
$caseThreeVerifyErr = Join-Path $caseThree 'verify.stderr.log'
[IO.Directory]::CreateDirectory($caseThree) | Out-Null
$seedReplacementSource = Join-Path $repoRoot 'Examples\ControlFlow\IfElse.sharnou'
$replacementSource = Join-Path $repoRoot 'Examples\ControlFlow\WhileLoop.sharnou'
foreach ($requiredSource in @($seedReplacementSource,$replacementSource)) {
    if (-not (Test-Path -LiteralPath $requiredSource -PathType Leaf)) { throw ("Successful publication source is missing: "+$requiredSource) }
}
$seedReplacementInputHash = Get-OutputAuditHash -Path $seedReplacementSource
$replacementInputHash = Get-OutputAuditHash -Path $replacementSource
$seedArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-Source',$seedReplacementSource,'-Output',$caseThreeOutput)
$seedProcess = Start-Process -FilePath $powerShellExe -ArgumentList $seedArgs -Wait -PassThru -NoNewWindow -RedirectStandardOutput $caseThreeSeedLog -RedirectStandardError $caseThreeSeedErr
if ($seedProcess.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $caseThreeOutput -PathType Leaf)) {
    throw ("Unable to create a valid replacement seed executable; exit code: "+$seedProcess.ExitCode)
}
$oldPublishedHash = Get-OutputAuditHash -Path $caseThreeOutput
$oldPublishedBytes = [long](Get-Item -LiteralPath $caseThreeOutput).Length
$compileArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-Source',$replacementSource,'-Output',$caseThreeOutput)
$compileProcess = Start-Process -FilePath $powerShellExe -ArgumentList $compileArgs -Wait -PassThru -NoNewWindow -RedirectStandardOutput $caseThreeCompileLog -RedirectStandardError $caseThreeCompileErr
$newPublishedHash = Get-OutputAuditHash -Path $caseThreeOutput
$newPublishedBytes = if (Test-Path -LiteralPath $caseThreeOutput -PathType Leaf) { [long](Get-Item -LiteralPath $caseThreeOutput).Length } else { [long]-1 }
$verifyProcess = $null
if ($compileProcess.ExitCode -eq 0 -and $null -ne $newPublishedHash) {
    $verifyArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'),'-Path',$caseThreeOutput)
    $verifyProcess = Start-Process -FilePath $powerShellExe -ArgumentList $verifyArgs -Wait -PassThru -NoNewWindow -RedirectStandardOutput $caseThreeVerifyLog -RedirectStandardError $caseThreeVerifyErr
}
$caseThreeTempFiles = @(Get-ChildItem -LiteralPath $caseThree -Filter '.sharnou-txn-*.tmp' -File -Force -ErrorAction Stop)
$caseThreeBackupFiles = @(Get-ChildItem -LiteralPath $caseThree -Filter '.sharnou-backup-*.bak' -File -Force -ErrorAction Stop)
$replacementObservation = [pscustomobject]@{
    case='successful-verified-output-replacement'
    seed_exit_code=[int]$seedProcess.ExitCode
    compile_exit_code=[int]$compileProcess.ExitCode
    verify_exit_code=[int]$(if ($null -ne $verifyProcess) { $verifyProcess.ExitCode } else { -1 })
    old_output_sha256=$oldPublishedHash
    old_output_bytes=$oldPublishedBytes
    new_output_sha256=$newPublishedHash
    new_output_bytes=$newPublishedBytes
    output_replaced_with_distinct_candidate=[bool]($null -ne $newPublishedHash -and $newPublishedHash -cne $oldPublishedHash)
    output_verified=[bool]($null -ne $verifyProcess -and $verifyProcess.ExitCode -eq 0)
    root_source_unchanged=[bool]((Get-OutputAuditHash -Path $seedReplacementSource) -ceq $seedReplacementInputHash)
    replacement_source_unchanged=[bool]((Get-OutputAuditHash -Path $replacementSource) -ceq $replacementInputHash)
    temporary_files_remaining=[int]$caseThreeTempFiles.Count
    transaction_backup_files_remaining=[int]$caseThreeBackupFiles.Count
    destructive_publication_gap_reproduced=$false
}
$script:Observations.Add($replacementObservation)
Assert-OutputAudit ($seedProcess.ExitCode -eq 0 -and $oldPublishedHash) 'Valid last-known-good output was seeded.'
Assert-OutputAudit ($compileProcess.ExitCode -eq 0) 'Valid replacement compilation completed successfully.'
Assert-OutputAudit ($newPublishedHash -and $newPublishedHash -cne $oldPublishedHash -and $newPublishedBytes -gt 0) 'Successful build atomically replaced the prior output with distinct bytes.'
Assert-OutputAudit ($null -ne $verifyProcess -and $verifyProcess.ExitCode -eq 0) 'Published replacement PE passed the independent PE verifier.'
Assert-OutputAudit ($replacementObservation.root_source_unchanged -and $replacementObservation.replacement_source_unchanged) 'Successful output publication preserved both source inputs.'
Assert-OutputAudit ($caseThreeTempFiles.Count -eq 0) 'Successful publication left no transaction-owned temporary files.'
Assert-OutputAudit ($caseThreeBackupFiles.Count -eq 0) 'Successful atomic replacement removed its transaction-owned backup file.'

$observations = [object[]]$script:Observations.ToArray()
$gapCount = @($observations | Where-Object { $_.destructive_publication_gap_reproduced }).Count
$recordMode = if ($RecordExistingGaps) { 'PRE_FIX' } else { 'POST_FIX' }
$observationDocument = [pscustomobject]@{
    schema_version = 1
    audit = 'CA-5-COMPILER-OUTPUT-TRANSACTION'
    record_mode = [string]$recordMode
    known_good_seed_executable_sha256 = [string]$seedOutputHash
    compiler_source_sha256 = (Get-OutputAuditHash -Path $compilerPath)
    test_source_sha256 = (Get-OutputAuditHash -Path $PSCommandPath)
    cases = $observations
    destructive_cases_reproduced = [int]$gapCount
    cases_tested = [int]$observations.Count
}
$observationPath = Join-Path $buildRoot 'compiler-output-transaction-observations.v1.json'
$json = ConvertTo-Json -InputObject $observationDocument -Depth 12
[IO.File]::WriteAllText($observationPath,[string]$json,[Text.UTF8Encoding]::new($false))
$null = Get-Content -LiteralPath $observationPath -Raw | ConvertFrom-Json -ErrorAction Stop
Write-Host ("Output transaction audit: {0}/{1} destructive cases reproduced." -f $gapCount,$observations.Count)
Write-Host "Observation report: $observationPath"

if ($RecordExistingGaps) {
    Assert-OutputAudit ($gapCount -eq $observations.Count) 'Both pre-fix output-destruction gaps are reproducible.'
} else {
    Assert-OutputAudit ($gapCount -eq 0) 'No failed build destroys an existing output or source input.'
}
if ($script:Failures.Count -gt 0) {
    Write-Host ('Compiler output transaction audit: {0} checks, {1} failures.' -f $script:Checks,$script:Failures.Count)
    foreach ($failure in $script:Failures) { Write-Host (' - ' + $failure) }
    throw 'Compiler output transaction audit failed.'
}
Write-Host ('Compiler output transaction audit: {0} checks passed.' -f $script:Checks)
