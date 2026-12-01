[CmdletBinding()]
param(
    [int[]]$Depths = @(64, 256, 768, 1024, 2048, 4096),
    [int]$TimeoutSeconds = 60,
    [int]$VerifierTimeoutSeconds = 30,
    [int]$CycleRingCount = 64
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

if ($Depths.Count -lt 2) { throw 'At least two module-chain depths are required.' }
$invalidDepths = @($Depths | Where-Object { $_ -lt 2 -or $_ -gt 4096 })
if ($invalidDepths.Count -gt 0) { throw 'Every depth must be between 2 and 4096 modules.' }
$uniqueDepths = @($Depths | Select-Object -Unique)
if ($uniqueDepths.Count -ne $Depths.Count) { throw 'Depth values must be unique.' }
if ((@($Depths | Sort-Object) -join ',') -ne (@($Depths) -join ',')) { throw 'Depth values must be in ascending order.' }
if ($TimeoutSeconds -lt 5 -or $TimeoutSeconds -gt 180) { throw 'TimeoutSeconds must be between 5 and 180.' }
if ($VerifierTimeoutSeconds -lt 5 -or $VerifierTimeoutSeconds -gt 90) { throw 'VerifierTimeoutSeconds must be between 5 and 90.' }
if ($CycleRingCount -lt 2 -or $CycleRingCount -gt 256) { throw 'CycleRingCount must be between 2 and 256.' }
$repositoryHead = if (-not [string]::IsNullOrWhiteSpace($env:CA211_REPOSITORY_HEAD)) { $env:CA211_REPOSITORY_HEAD } else { $env:GITHUB_SHA }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$buildRoot = Join-Path $root 'Build\CA211ModuleLoaderBoundary'
$powershell = Join-Path $PSHOME 'powershell.exe'
$encoding = New-Object System.Text.UTF8Encoding($false, $true)
$script:Results = New-Object 'System.Collections.Generic.List[object]'
$script:InputInventory = New-Object 'System.Collections.Generic.List[object]'
$script:HarnessErrors = New-Object 'System.Collections.Generic.List[string]'
$script:Assertions = New-Object 'System.Collections.Generic.List[object]'

if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw "Compiler is missing: $compiler" }
if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw "Independent PE verifier is missing: $verifier" }
if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) { throw "Windows PowerShell host is missing: $powershell" }

if (Test-Path -LiteralPath $buildRoot -PathType Container) {
    Remove-Item -LiteralPath $buildRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $buildRoot 'outputs') -Force | Out-Null

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-TextSha256 {
    param([string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $encoding.GetBytes($Text)
        return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Write-AsciiSource {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $bytes = $encoding.GetBytes($Text)
    [IO.File]::WriteAllBytes($Path, $bytes)
    $hash = Get-FileSha256 -Path $Path
    $script:InputInventory.Add([pscustomobject]@{
        relative_path = [IO.Path]::GetFullPath($Path).Substring($buildRoot.Length).TrimStart('\')
        byte_count = [long]$bytes.Length
        sha256 = $hash
    })
}

function Quote-ProcessArgument {
    param([string]$Value)
    # Generated Actions workspace paths contain no embedded quote characters.
    return '"' + $Value.Replace('"', '\"') + '"'
}

function Invoke-IsolatedPowerShell {
    param(
        [string]$Name,
        [string[]]$Arguments,
        [int]$Timeout
    )

    $stdoutPath = Join-Path $buildRoot ($Name + '.stdout.txt')
    $stderrPath = Join-Path $buildRoot ($Name + '.stderr.txt')
    foreach ($path in @($stdoutPath, $stderrPath)) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Remove-Item -LiteralPath $path -Force
        }
    }

    $argumentLine = ($Arguments | ForEach-Object {
        Quote-ProcessArgument -Value ([string]$_)
    }) -join ' '

$startedUtc = [DateTime]::UtcNow
    $process = $null
    $exitCode = $null
    $timedOut = $false
    $terminated = $true
    $startError = ''
    $peakWorkingSet = $null
    $processorTimeMs = $null
    $processId = 0

    try {
        $process = Start-Process -FilePath $powershell -ArgumentList $argumentLine -WorkingDirectory $root -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -PassThru -WindowStyle Hidden
        $processId = [int]$process.Id
        if (-not $process.WaitForExit($Timeout * 1000)) {
            $timedOut = $true
            try { $process.Kill() } catch {}
            try { $null = $process.WaitForExit(10000) } catch {}
            try {
                $process.Refresh()
                $terminated = [bool]$process.HasExited
            } catch {
                $terminated = $false
            }
            if (-not $terminated) {
                try { $process.Kill() } catch {}
                try { $null = $process.WaitForExit(10000) } catch {}
                try {
                    $process.Refresh()
                    $terminated = [bool]$process.HasExited
                } catch {
                    $terminated = $false
                }
            }
        } else {
            $exitCode = [int]$process.ExitCode
        }

        try {
            $process.Refresh()
            $peakWorkingSet = [long]$process.PeakWorkingSet64
            $processorTimeMs = [long]$process.TotalProcessorTime.TotalMilliseconds
        } catch {}
    } catch {
        $startError = [string]$_.Exception.Message
    }

    $stdout = if (Test-Path -LiteralPath $stdoutPath -PathType Leaf) {
        [IO.File]::ReadAllText($stdoutPath)
    } else { '' }
    $stderr = if (Test-Path -LiteralPath $stderrPath -PathType Leaf) {
        [IO.File]::ReadAllText($stderrPath)
    } else { '' }

    $stdoutHash = if (Test-Path -LiteralPath $stdoutPath -PathType Leaf) {
        Get-FileSha256 -Path $stdoutPath
    } else { Get-TextSha256 -Text '' }
    $stderrHash = if (Test-Path -LiteralPath $stderrPath -PathType Leaf) {
        Get-FileSha256 -Path $stderrPath
    } else { Get-TextSha256 -Text '' }

    return [pscustomobject]@{
        name = $Name
        process_id = $processId
        exit_code = $exitCode
        timed_out = $timedOut
        process_termination_confirmed = $terminated
        timeout_seconds = $Timeout
        duration_ms = [long]([DateTime]::UtcNow - $startedUtc).TotalMilliseconds
        peak_working_set_bytes = $peakWorkingSet
        processor_time_ms = $processorTimeMs
        stdout_path = $stdoutPath
        stderr_path = $stderrPath
        stdout_sha256 = $stdoutHash
        stderr_sha256 = $stderrHash
        stdout = $stdout
        stderr = $stderr
        process_start_error = $startError
    }
}

function Get-CompileOutcome {
    param([object]$Process, [bool]$OutputExists)

    $combined = [string]$Process.stdout + [Environment]::NewLine + [string]$Process.stderr
    if (-not [string]::IsNullOrEmpty($Process.process_start_error)) { return 'PROCESS_START_FAILED' }
    if ($Process.timed_out) { return 'TIMED_OUT' }
    if (-not $Process.process_termination_confirmed) { return 'PROCESS_TERMINATION_UNCONFIRMED' }
    if ($combined -match '(?i)CallDepthOverflow|call depth overflow') { return 'CALL_DEPTH_OVERFLOW' }
    if ($Process.exit_code -eq -1073741571 -or $combined -match '(?i)StackOverflowException|0xC00000FD|fatal execution engine error|stack overflow') { return 'FATAL_STACK_FAILURE' }
    if ($combined -match '(?i)Cyclic module import detected') { return 'EXPECTED_CYCLE_REJECTION' }
    if ($Process.exit_code -eq 0 -and $OutputExists) { return 'COMPILED' }
    if ($combined -match '(?im)line\s+\d+,\s*column\s+\d+') { return 'CONTROLLED_DIAGNOSTIC' }
    if ($Process.exit_code -ne 0) { return 'ABNORMAL_EXIT' }
    return 'EXIT_ZERO_WITHOUT_EXECUTABLE'
}

function Invoke-CompilerCase {
    param(
        [string]$Name,
        [string]$SourcePath,
        [string]$OutputPath,
        [int]$RequestedDepth,
        [string]$Category,
        [bool]$ExpectedCycle = $false
    )

    if (Test-Path -LiteralPath $OutputPath -PathType Leaf) {
        Remove-Item -LiteralPath $OutputPath -Force
    }

    $compile = Invoke-IsolatedPowerShell -Name ($Name + '.compiler') -Timeout $TimeoutSeconds -Arguments @(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', $compiler, '-Source', $SourcePath, '-Output', $OutputPath
    )

    $outputExists = Test-Path -LiteralPath $OutputPath -PathType Leaf
    $outputBytes = if ($outputExists) { [long](Get-Item -LiteralPath $OutputPath).Length } else { [long]0 }
    $outputHash = if ($outputExists) { Get-FileSha256 -Path $OutputPath } else { $null }
    $compileOutcome = Get-CompileOutcome -Process $compile -OutputExists $outputExists

    if ($compileOutcome -eq 'EXPECTED_CYCLE_REJECTION') {
        $verify = $null
        if ($ExpectedCycle -and -not $outputExists) {
            $finalOutcome = 'EXPECTED_CYCLE_REJECTION'
        } elseif ($ExpectedCycle -and $outputExists) {
            $finalOutcome = 'UNEXPECTED_CYCLE_WITH_EXECUTABLE'
        } else {
            $finalOutcome = 'UNEXPECTED_CYCLE_DETECTED'
        }
    } elseif ($compileOutcome -eq 'COMPILED') {
        $verify = Invoke-IsolatedPowerShell -Name ($Name + '.peverify') -Timeout $VerifierTimeoutSeconds -Arguments @(
            '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
            '-File', $verifier, '-Path', $OutputPath
        )
        if (-not $verify.timed_out -and $verify.process_termination_confirmed -and
            [string]::IsNullOrEmpty($verify.process_start_error) -and $verify.exit_code -eq 0) {
            $finalOutcome = 'COMPILED_AND_VERIFIED'
        } else {
            $finalOutcome = 'PE_VERIFICATION_FAILED'
        }
    } else {
        $verify = $null
        $finalOutcome = $compileOutcome
    }

    $combined = [string]$compile.stdout + [Environment]::NewLine + [string]$compile.stderr
    $record = [pscustomobject]@{
        name = $Name
        category = $Category
        requested_module_depth = $RequestedDepth
        outcome = $finalOutcome
        compiler_process = [pscustomobject]@{
            process_id = $compile.process_id
            exit_code = $compile.exit_code
            timed_out = $compile.timed_out
            process_termination_confirmed = $compile.process_termination_confirmed
            duration_ms = $compile.duration_ms
            peak_working_set_bytes = $compile.peak_working_set_bytes
            processor_time_ms = $compile.processor_time_ms
            stdout_sha256 = $compile.stdout_sha256
            stderr_sha256 = $compile.stderr_sha256
            stdout_path = $compile.stdout_path
            stderr_path = $compile.stderr_path
            process_start_error = $compile.process_start_error
        }
        verifier_process = $(if ($null -ne $verify) {
            [pscustomobject]@{
                process_id = $verify.process_id
                exit_code = $verify.exit_code
                timed_out = $verify.timed_out
                process_termination_confirmed = $verify.process_termination_confirmed
                duration_ms = $verify.duration_ms
                stdout_sha256 = $verify.stdout_sha256
                stderr_sha256 = $verify.stderr_sha256
                stdout_path = $verify.stdout_path
                stderr_path = $verify.stderr_path
                process_start_error = $verify.process_start_error
            }
        } else { $null })
        source_path = $SourcePath
        source_bytes = [long](Get-Item -LiteralPath $SourcePath).Length
        source_sha256 = Get-FileSha256 -Path $SourcePath
        output_exists = [bool]$outputExists
        output_bytes = $outputBytes
        output_sha256 = $outputHash
        output_present_after_failure = [bool]($compileOutcome -ne 'COMPILED' -and $outputExists)
        pe_output_unverified = [bool]($finalOutcome -eq 'PE_VERIFICATION_FAILED' -and $outputExists)
        diagnostic_has_source_location = [bool]($combined -match '(?im)line\s+\d+,\s*column\s+\d+')
        fatal_stack_signature = [bool]($compile.exit_code -eq -1073741571 -or $combined -match '(?i)StackOverflowException|0xC00000FD|fatal execution engine error|stack overflow')
        call_depth_overflow_signature = [bool]($combined -match '(?i)CallDepthOverflow|call depth overflow')
        compiler_stdout_path = $compile.stdout_path
        compiler_stderr_path = $compile.stderr_path
        compiler_diagnostic = $combined
    }

    $script:Results.Add($record)
    Write-Host ('{0}: {1}; modules={2}; exit={3}; timeout={4}; {5} ms' -f
        $Name, $finalOutcome, $RequestedDepth, $compile.exit_code, $compile.timed_out, $compile.duration_ms)
    return $record
}

function New-ModuleChain {
    param([int]$Count)

    $directory = Join-Path $buildRoot ('chains\depth-' + $Count.ToString('D4'))
    New-Item -ItemType Directory -Path $directory -Force | Out-Null

    for ($index = 0; $index -lt $Count; $index++) {
        $moduleName = 'm' + $index.ToString('D4') + '.sharnou'
        $modulePath = Join-Path $directory $moduleName
        if ($index -lt ($Count - 1)) {
            $nextName = 'm' + ($index + 1).ToString('D4') + '.sharnou'
            $moduleText = 'import "' + $nextName + '";' + [Environment]::NewLine
        } else {
            $moduleText = ''
        }
        Write-AsciiSource -Path $modulePath -Text $moduleText
    }

    $rootSource = Join-Path $directory 'root.sharnou'
    Write-AsciiSource -Path $rootSource -Text ('import "m0000.sharnou";' + [Environment]::NewLine + 'print(1);')
    return $rootSource
}

function New-CycleGraph {
    param([int]$Count, [string]$Name)

    $directory = Join-Path $buildRoot ('cycles\' + $Name)
    New-Item -ItemType Directory -Path $directory -Force | Out-Null

    for ($index = 0; $index -lt $Count; $index++) {
        $next = ($index + 1) % $Count
        $moduleName = 'c' + $index.ToString('D4') + '.sharnou'
        $nextName = 'c' + $next.ToString('D4') + '.sharnou'
        $modulePath = Join-Path $directory $moduleName
        Write-AsciiSource -Path $modulePath -Text ('import "' + $nextName + '";' + [Environment]::NewLine)
    }

    $rootSource = Join-Path $directory 'root.sharnou'
    Write-AsciiSource -Path $rootSource -Text ('import "c0000.sharnou";' + [Environment]::NewLine + 'print(1);')
    return $rootSource
}

function Add-Assertion {
    param([bool]$Passed, [string]$Name, [string]$Detail)
    $script:Assertions.Add([pscustomobject]@{
        name = $Name
        passed = $Passed
        detail = $Detail
    })
    if ($Passed) { Write-Host ('PASS: ' + $Name) }
    else { Write-Host ('FAIL: ' + $Name + ' -- ' + $Detail) -ForegroundColor Red }
}

$startedUtc = [DateTime]::UtcNow
$compilerHashBefore = Get-FileSha256 -Path $compiler
$verifierHashBefore = Get-FileSha256 -Path $verifier
$compilerCases = New-Object 'System.Collections.Generic.List[object]'
$boundaryRefinementCases = New-Object 'System.Collections.Generic.List[object]'
$cycleCases = New-Object 'System.Collections.Generic.List[object]'
$boundaryRefinementSummary = [ordered]@{
    attempted = $false
    lower_success_module_depth = $null
    upper_call_depth_overflow_module_depth = $null
    exact_adjacent_boundary = $false
    refinement_probe_count = 0
    stop_reason = 'NO_CALL_DEPTH_OVERFLOW_BRACKET'
}
$harnessError = ''

try {
    Write-Host 'CA-2.1.1: isolated acyclic module-loader recursion boundary measurement.'
    Write-Host ('Depth matrix: {0}; one Windows PowerShell process per compiler invocation.' -f ($Depths -join ', '))

    foreach ($depth in $Depths) {
        $sourcePath = New-ModuleChain -Count $depth
        $outputPath = Join-Path $buildRoot ('outputs\chain-' + $depth.ToString('D4') + '.exe')
        $case = Invoke-CompilerCase -Name ('acyclic-chain-' + $depth.ToString('D4')) -SourcePath $sourcePath -OutputPath $outputPath -RequestedDepth $depth -Category 'acyclic_module_chain'
        $compilerCases.Add($case)
    }

    $coarseSuccesses = @($compilerCases | Where-Object { $_.outcome -eq 'COMPILED_AND_VERIFIED' })
    if ($coarseSuccesses.Count -gt 0) {
        $lowerCandidate = $coarseSuccesses | Sort-Object { [int]$_.requested_module_depth } -Descending | Select-Object -First 1
        $lowerDepth = [int]$lowerCandidate.requested_module_depth
        $overflowCandidates = @($compilerCases | Where-Object {
            $_.outcome -eq 'CALL_DEPTH_OVERFLOW' -and [int]$_.requested_module_depth -gt $lowerDepth
        } | Sort-Object { [int]$_.requested_module_depth })
        if ($overflowCandidates.Count -gt 0) {
            $upperDepth = [int]$overflowCandidates[0].requested_module_depth
            $stopReason = 'REFINING_CALL_DEPTH_OVERFLOW_INTERVAL'
            while (($upperDepth - $lowerDepth) -gt 1 -and $boundaryRefinementCases.Count -lt 12) {
                $midDepth = [int][Math]::Floor(($lowerDepth + $upperDepth) / 2)
                $midSource = New-ModuleChain -Count $midDepth
                $midOutput = Join-Path $buildRoot ('outputs\refinement-chain-' + $midDepth.ToString('D4') + '.exe')
                $midCase = Invoke-CompilerCase -Name ('boundary-refinement-' + $midDepth.ToString('D4')) -SourcePath $midSource -OutputPath $midOutput -RequestedDepth $midDepth -Category 'acyclic_module_chain_boundary_refinement'
                $boundaryRefinementCases.Add($midCase)

                if ($midCase.outcome -eq 'COMPILED_AND_VERIFIED') {
                    $lowerDepth = $midDepth
                    $stopReason = 'REFINING_CALL_DEPTH_OVERFLOW_INTERVAL'
                } elseif ($midCase.outcome -eq 'CALL_DEPTH_OVERFLOW' -and -not $midCase.output_exists -and $midCase.compiler_process.process_termination_confirmed) {
                    $upperDepth = $midDepth
                    $stopReason = 'REFINING_CALL_DEPTH_OVERFLOW_INTERVAL'
                } else {
                    $stopReason = 'REFINEMENT_STOPPED_ON_NON_BOUNDARY_OUTCOME:' + [string]$midCase.outcome
                    break
                }
            }

            if (($upperDepth - $lowerDepth) -eq 1) {
                $stopReason = 'ADJACENT_MODULE_COUNTS_BRACKETED'
            } elseif ($boundaryRefinementCases.Count -ge 12) {
                $stopReason = 'REFINEMENT_PROBE_BUDGET_EXHAUSTED'
            }

            $boundaryRefinementSummary = [ordered]@{
                attempted = $true
                lower_success_module_depth = $lowerDepth
                upper_call_depth_overflow_module_depth = $upperDepth
                exact_adjacent_boundary = (($upperDepth - $lowerDepth) -eq 1)
                refinement_probe_count = $boundaryRefinementCases.Count
                stop_reason = $stopReason
            }
        }
    }

    $twoNodeRoot = New-CycleGraph -Count 2 -Name 'two-node-ring'
    $twoNodeCase = Invoke-CompilerCase -Name 'cycle-two-node' -SourcePath $twoNodeRoot -OutputPath (Join-Path $buildRoot 'outputs\cycle-two-node.exe') -RequestedDepth 2 -Category 'module_cycle_control' -ExpectedCycle $true
    $cycleCases.Add($twoNodeCase)

    $ringRoot = New-CycleGraph -Count $CycleRingCount -Name ($CycleRingCount.ToString() + '-node-ring')
    $ringCase = Invoke-CompilerCase -Name ('cycle-ring-' + $CycleRingCount) -SourcePath $ringRoot -OutputPath (Join-Path $buildRoot 'outputs\cycle-ring.exe') -RequestedDepth $CycleRingCount -Category 'module_cycle_control' -ExpectedCycle $true
    $cycleCases.Add($ringCase)
} catch {
    $harnessError = [string]$_.Exception.Message
    $script:HarnessErrors.Add($harnessError)
    Write-Host ('CA-2.1.1 harness exception: ' + $harnessError) -ForegroundColor Red
}

$compilerHashAfter = Get-FileSha256 -Path $compiler
$verifierHashAfter = Get-FileSha256 -Path $verifier
Add-Assertion -Passed ($compilerHashBefore -eq $compilerHashAfter) -Name 'compiler_source_unchanged' -Detail 'Stage0/SharnouCompiler.ps1 SHA-256 before/after'
Add-Assertion -Passed ($verifierHashBefore -eq $verifierHashAfter) -Name 'verifier_source_unchanged' -Detail 'Tools/SharnouPEVerify.ps1 SHA-256 before/after'

$allObservedAcyclicCases = @($compilerCases.ToArray() + $boundaryRefinementCases.ToArray())
$orderedCases = @($allObservedAcyclicCases | Sort-Object { [int]$_.requested_module_depth })
$greatestSuccessfulProbeDepth = 0
foreach ($case in $orderedCases) {
    if ($case.outcome -eq 'COMPILED_AND_VERIFIED') {
        $greatestSuccessfulProbeDepth = [int]$case.requested_module_depth
    } else {
        break
    }
}

$firstNonVerified = $orderedCases | Where-Object { $_.outcome -ne 'COMPILED_AND_VERIFIED' } | Select-Object -First 1
$allDepthsVerified = ($compilerCases.Count -eq $Depths.Count -and @($compilerCases | Where-Object { $_.outcome -ne 'COMPILED_AND_VERIFIED' }).Count -eq 0)
$uncontrolledOutcomes = @($orderedCases | Where-Object {
    $_.outcome -in @('FATAL_STACK_FAILURE', 'TIMED_OUT',
        'ABNORMAL_EXIT', 'PROCESS_START_FAILED', 'PROCESS_TERMINATION_UNCONFIRMED',
        'EXIT_ZERO_WITHOUT_EXECUTABLE', 'PE_VERIFICATION_FAILED', 'UNEXPECTED_CYCLE_DETECTED', 'UNEXPECTED_CYCLE_WITH_EXECUTABLE')
}).Count
$callDepthOverflowCount = @($orderedCases | Where-Object { $_.outcome -eq 'CALL_DEPTH_OVERFLOW' }).Count
$invalidCallDepthOverflowCases = @($orderedCases | Where-Object {
    $_.outcome -eq 'CALL_DEPTH_OVERFLOW' -and ($_.output_exists -or -not $_.compiler_process.process_termination_confirmed)
}).Count
$fatalStackFailureCount = @($orderedCases | Where-Object { $_.outcome -eq 'FATAL_STACK_FAILURE' }).Count
$outputAfterFailureCount = @($script:Results | Where-Object { $_.output_present_after_failure }).Count
$cyclesPassed = ($cycleCases.Count -eq 2 -and @($cycleCases | Where-Object {
    $_.outcome -ne 'EXPECTED_CYCLE_REJECTION' -or $_.output_exists
}).Count -eq 0)
$shallowPassed = ($orderedCases.Count -gt 0 -and $orderedCases[0].requested_module_depth -eq 64 -and
    $orderedCases[0].outcome -eq 'COMPILED_AND_VERIFIED')

Add-Assertion -Passed ($compilerCases.Count -eq $Depths.Count) -Name 'all_requested_depths_recorded' -Detail 'Every configured module depth must have a retained result.'
Add-Assertion -Passed ($callDepthOverflowCount -eq 0 -or $boundaryRefinementSummary.exact_adjacent_boundary) -Name 'call_depth_overflow_boundary_refined_to_adjacent_counts' -Detail 'A reproduced PowerShell call-depth overflow must be bracketed to adjacent imported-module counts.'
Add-Assertion -Passed ($invalidCallDepthOverflowCases -eq 0) -Name 'call_depth_overflow_probes_terminated_without_output' -Detail 'Every PowerShell call-depth boundary probe must terminate and leave no executable.'
Add-Assertion -Passed $shallowPassed -Name 'shallow_module_chain_compiles_and_verifies' -Detail 'The 64-module baseline is the harness sanity control.'
Add-Assertion -Passed $cyclesPassed -Name 'module_cycles_rejected_without_output' -Detail 'Two-node and ring cycles must be rejected without an executable.'
Add-Assertion -Passed ($outputAfterFailureCount -eq 0) -Name 'no_executable_after_failed_compile' -Detail 'Every non-success outcome must leave no output executable.'
Add-Assertion -Passed ($uncontrolledOutcomes -eq 0) -Name 'no_uncontrolled_module_loader_failure' -Detail 'Timeout, stack failure, abnormal exit, missing output, and verifier failure are separately classified.'
Add-Assertion -Passed ($harnessError.Length -eq 0) -Name 'harness_completed' -Detail $harnessError

$inputManifestPath = Join-Path $buildRoot 'module-input-inventory.v1.json'
$inputManifestDocument = [ordered]@{
    schema_version = 1
    repository_head = $repositoryHead
    file_count = $script:InputInventory.Count
    files = $script:InputInventory.ToArray()
}
$inputManifestJson = ConvertTo-Json -InputObject $inputManifestDocument -Depth 8
[IO.File]::WriteAllText($inputManifestPath, $inputManifestJson, $encoding)
$null = Get-Content -LiteralPath $inputManifestPath -Raw | ConvertFrom-Json -ErrorAction Stop

$inventoryLines = @($script:InputInventory | Sort-Object relative_path | ForEach-Object {
    '{0}|{1}|{2}' -f $_.relative_path, $_.byte_count, $_.sha256
})
$inventoryDigest = Get-TextSha256 -Text (($inventoryLines -join [Environment]::NewLine) + [Environment]::NewLine)
$finishedUtc = [DateTime]::UtcNow
$summaryOutcome = if ($callDepthOverflowCount -gt 0 -and $boundaryRefinementSummary.exact_adjacent_boundary) {
    'CALL_DEPTH_OVERFLOW_BOUNDARY_BRACKETED_TO_ONE_MODULE'
} elseif ($callDepthOverflowCount -gt 0) {
    'CALL_DEPTH_OVERFLOW_OBSERVED'
} elseif ($uncontrolledOutcomes -gt 0) {
    'UNCONTROLLED_FAILURE_OBSERVED'
} elseif ($firstNonVerified) {
    'CONTROLLED_REJECTION_OBSERVED'
} else {
    'NO_FAILURE_THROUGH_MAXIMUM_TESTED_DEPTH'
}

$document = [ordered]@{
    schema_version = 1
    audit = 'CA-2.1.1-MODULE-LOADER-RECURSION-BOUNDARY-AND-FRONTEND-DEPTH-REQUALIFICATION'
    mode = 'EVIDENCE_ONLY_NO_COMPILER_SOURCE_MODIFICATION'
    repository_head = $repositoryHead
    started_utc = $startedUtc.ToString('o')
    finished_utc = $finishedUtc.ToString('o')
    platform = [ordered]@{
        os = [Environment]::OSVersion.VersionString
        powershell_version = $PSVersionTable.PSVersion.ToString()
        powershell_edition = $PSVersionTable.PSEdition
        process_architecture = [IntPtr]::Size * 8
        powershell_path = $powershell
    }
    inputs = [ordered]@{
        compiler_path = $compiler
        compiler_sha256_before = $compilerHashBefore
        compiler_sha256_after = $compilerHashAfter
        verifier_path = $verifier
        verifier_sha256_before = $verifierHashBefore
        verifier_sha256_after = $verifierHashAfter
        process_isolation = 'ONE_WINDOWS_POWERSHELL_CHILD_PROCESS_PER_COMPILE_AND_PER_PE_VERIFICATION'
    }
    test_parameters = [ordered]@{
        acyclic_module_depths = $Depths
        adaptive_call_depth_boundary_refinement = $true
        maximum_refinement_probes = 12
        compile_timeout_seconds = $TimeoutSeconds
        verifier_timeout_seconds = $VerifierTimeoutSeconds
        cycle_ring_count = $CycleRingCount
    }
    prior_768_module_observation = [ordered]@{
        result = 'COMPILED_AND_PE_VERIFIER_PASSED'
        module_count = 769
        duration_ms = 4976
        executable_bytes = 7168
        source = 'CA-2.1 exact-head observation artifact 15470673963'
        preserved_as_historical_evidence = $true
    }
    acyclic_results = $compilerCases.ToArray()
    boundary_refinement_results = $boundaryRefinementCases.ToArray()
    cycle_results = $cycleCases.ToArray()
    summary = [ordered]@{
        outcome = $summaryOutcome
        greatest_successful_probe_depth = $greatestSuccessfulProbeDepth
        max_tested_module_depth = [int](($allObservedAcyclicCases | Measure-Object -Property requested_module_depth -Maximum).Maximum)
        boundary_refinement = $boundaryRefinementSummary
        call_depth_overflow_count = $callDepthOverflowCount
        call_depth_overflow_integrity_failures = $invalidCallDepthOverflowCases
        fatal_stack_failure_count = $fatalStackFailureCount
        first_non_verified_depth = $(if ($firstNonVerified) { [int]$firstNonVerified.requested_module_depth } else { $null })
        first_non_verified_outcome = $(if ($firstNonVerified) { [string]$firstNonVerified.outcome } else { $null })
        all_depths_compiled_and_verified = $allDepthsVerified
        uncontrolled_outcome_count = $uncontrolledOutcomes
        output_present_after_failure_count = $outputAfterFailureCount
        cycle_controls_passed = $cyclesPassed
        assertions = $script:Assertions.ToArray()
        assertion_count = $script:Assertions.Count
        assertion_failures = @($script:Assertions | Where-Object { -not $_.passed }).Count
    }
    source_inventory = [ordered]@{
        path = 'module-input-inventory.v1.json'
        file_count = $script:InputInventory.Count
        canonical_inventory_sha256 = $inventoryDigest
    }
    harness_errors = $script:HarnessErrors.ToArray()
    frozen_83_case_reference_modified_by_this_harness = $false
    frozen_83_case_reference_integrity = 'NOT_INSPECTED_OUT_OF_SCOPE'
    production_compiler_modified = $false
    production_depth_limit_introduced = $false
}

$reportPath = Join-Path $buildRoot 'ca-2-1-1-module-loader-boundary.v1.json'
$reportJson = ConvertTo-Json -InputObject $document -Depth 18
[IO.File]::WriteAllText($reportPath, $reportJson, $encoding)
$null = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop

Write-Host ('CA-2.1.1 summary: {0}; contiguous verified depth={1}; call-depth overflows={2}; refined interval={3}..{4}; first non-verified={5}; uncontrolled={6}; output-after-failure={7}.' -f
    $summaryOutcome, $greatestSuccessfulProbeDepth, $callDepthOverflowCount,
    $(if ($boundaryRefinementSummary.lower_success_module_depth) { $boundaryRefinementSummary.lower_success_module_depth } else { 'n/a' }),
    $(if ($boundaryRefinementSummary.upper_call_depth_overflow_module_depth) { $boundaryRefinementSummary.upper_call_depth_overflow_module_depth } else { 'n/a' }),
    $(if ($firstNonVerified) { $firstNonVerified.requested_module_depth } else { 'none' }),
    $uncontrolledOutcomes, $outputAfterFailureCount)
Write-Host ('Evidence report: {0}' -f $reportPath)
Write-Host ('Input inventory: {0}; {1} files; SHA-256 {2}' -f $inputManifestPath, $script:InputInventory.Count, $inventoryDigest)

if ($script:HarnessErrors.Count -gt 0 -or @($script:Assertions | Where-Object { -not $_.passed }).Count -gt 0) {
    throw 'CA-2.1.1 did not satisfy the evidence-integrity and isolation assertions; inspect the retained report.'
}
if ($uncontrolledOutcomes -gt 0 -or $outputAfterFailureCount -gt 0 -or $invalidCallDepthOverflowCases -gt 0 -or ($callDepthOverflowCount -gt 0 -and -not $boundaryRefinementSummary.exact_adjacent_boundary)) {
    throw 'CA-2.1.1 recorded an uncontrolled or artifact-integrity failure; the report and child logs were retained for forensic review.'
}
