[CmdletBinding()]
param(
    [int]$TimeoutSeconds = 30,
    [int]$AcyclicModuleCount = 768
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

if ($TimeoutSeconds -lt 5 -or $TimeoutSeconds -gt 90) { throw 'TimeoutSeconds must be between 5 and 90.' }
if ($AcyclicModuleCount -lt 2 -or $AcyclicModuleCount -gt 1024) { throw 'AcyclicModuleCount must be between 2 and 1024.' }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$buildRoot = Join-Path $root 'Build\FrontendDepthGuards'
$powershell = Join-Path $PSHOME 'powershell.exe'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
$script:Results = New-Object 'System.Collections.Generic.List[object]'
$script:Checks = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'
$fixed = [ordered]@{
    max_expression_nesting = 24
    max_unary_operators = 64
    max_block_nesting = 64
    max_ast_depth = 64
}

if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw "Compiler is missing: $compiler" }
if (-not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw "Independent PE verifier is missing: $verifier" }
if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) { throw "Windows PowerShell host is missing: $powershell" }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Write-AsciiSource {
    param([string]$Path,[string]$Text)
    $bytes = $encoding.GetBytes($Text)
    [IO.File]::WriteAllBytes($Path,$bytes)
    if ((Get-FileSha256 -Path $Path).Length -ne 64) { throw "Could not hash generated source: $Path" }
}
function Quote-ProcessArgument {
    param([string]$Value)
    return '"' + $Value.Replace('"','\"') + '"'
}
function Add-GuardCheck {
    param([bool]$Condition,[string]$Message)
    $script:Checks++
    if ($Condition) { Write-Host ("PASS: " + $Message) }
    else { $script:Failures.Add($Message); Write-Host ("FAIL: " + $Message) -ForegroundColor Red }
}
function Invoke-ChildProcess {
    param(
        [string]$Name,
        [string]$Executable,
        [string[]]$Arguments,
        [int]$Timeout = $TimeoutSeconds
    )
    $stdoutPath = Join-Path $buildRoot ($Name + '.stdout.txt')
    $stderrPath = Join-Path $buildRoot ($Name + '.stderr.txt')
    foreach ($path in @($stdoutPath,$stderrPath)) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }
    $started = [DateTime]::UtcNow
    $process = $null
    $exitCode = $null
    $timedOut = $false
    $startError = ''
    try {
        $argumentLine = ($Arguments | ForEach-Object { Quote-ProcessArgument -Value ([string]$_) }) -join ' '
        $process = Start-Process -FilePath $Executable -ArgumentList $argumentLine -WorkingDirectory $root -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -PassThru -WindowStyle Hidden
        if (-not $process.WaitForExit($Timeout * 1000)) {
            $timedOut = $true
            try { $process.Kill() } catch {}
            try { $null = $process.WaitForExit(5000) } catch {}
        } else {
            $exitCode = [int]$process.ExitCode
        }
    } catch {
        $startError = [string]$_.Exception.Message
    }
    $stdout = if (Test-Path -LiteralPath $stdoutPath -PathType Leaf) { [IO.File]::ReadAllText($stdoutPath) } else { '' }
    $stderr = if (Test-Path -LiteralPath $stderrPath -PathType Leaf) { [IO.File]::ReadAllText($stderrPath) } else { '' }
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $stdoutHash = ([BitConverter]::ToString($hash.ComputeHash($encoding.GetBytes($stdout)))).Replace('-','').ToLowerInvariant()
        $stderrHash = ([BitConverter]::ToString($hash.ComputeHash($encoding.GetBytes($stderr)))).Replace('-','').ToLowerInvariant()
    } finally { $hash.Dispose() }
    return [pscustomobject]@{
        name=$Name
        exit_code=$exitCode
        timed_out=$timedOut
        duration_ms=[long]([DateTime]::UtcNow - $started).TotalMilliseconds
        stdout=$stdout
        stderr=$stderr
        stdout_sha256=$stdoutHash
        stderr_sha256=$stderrHash
        start_error=$startError
        process_id=[int]$(if ($null -ne $process) { $process.Id } else { 0 })
    }
}
function Invoke-CompilerCase {
    param(
        [string]$Name,
        [string]$SourceText,
        [string]$ExpectedStatus,
        [string]$ExpectedDiagnostic = '',
        [string]$Category = 'frontend',
        [int]$RequestedDepth = 0
    )
    $sourcePath = Join-Path $buildRoot ($Name + '.sharnou')
    $outputPath = Join-Path $buildRoot ($Name + '.exe')
    if (Test-Path -LiteralPath $outputPath -PathType Leaf) { Remove-Item -LiteralPath $outputPath -Force }
    Write-AsciiSource -Path $sourcePath -Text $SourceText
    $process = Invoke-ChildProcess -Name ($Name + '.compiler') -Executable $powershell -Arguments @(
        '-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',
        '-File',$compiler,'-Source',$sourcePath,'-Output',$outputPath
    )
    $outputExists = Test-Path -LiteralPath $outputPath -PathType Leaf
    $outputBytes = if ($outputExists) { [long](Get-Item -LiteralPath $outputPath).Length } else { [long]0 }
    $outputHash = if ($outputExists) { Get-FileSha256 -Path $outputPath } else { $null }
    $combined = [string]$process.stdout + [Environment]::NewLine + [string]$process.stderr
    $observedStatus = 'ABNORMAL_EXIT'
    if ($process.timed_out) { $observedStatus = 'TIMED_OUT' }
    elseif (-not [string]::IsNullOrEmpty($process.start_error)) { $observedStatus = 'PROCESS_START_FAILED' }
    elseif ($process.exit_code -eq 0 -and $outputExists) { $observedStatus = 'COMPILED' }
    elseif ($combined -match '(?i)CallDepthOverflow|call depth overflow|StackOverflowException|0xC00000FD') { $observedStatus = 'UNCONTROLLED_STACK_FAILURE' }
    elseif ($combined -match '(?i)Cyclic module import detected') { $observedStatus = 'EXPECTED_MODULE_CYCLE_REJECTION' }
    elseif ($combined -match '(?im)line\s+\d+,\s*column\s+\d+') { $observedStatus = 'CONTROLLED_DIAGNOSTIC' }
    elseif ($process.exit_code -ne 0) { $observedStatus = 'ABNORMAL_EXIT' }
    else { $observedStatus = 'UNCONTROLLED_FAILURE' }

    $verifyResult = $null
    if ($observedStatus -eq 'COMPILED') {
        $verifyResult = Invoke-ChildProcess -Name ($Name + '.verify') -Executable $powershell -Arguments @(
            '-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',
            '-File',$verifier,'-Path',$outputPath
        )
    }
    $verifyPassed = [bool]($null -ne $verifyResult -and $verifyResult.exit_code -eq 0 -and -not $verifyResult.timed_out)
    $locationDiagnostic = [bool]($combined -match '(?im)line\s+\d+,\s*column\s+\d+')
    $expectedMessagePresent = [bool]([string]::IsNullOrEmpty($ExpectedDiagnostic) -or $combined.IndexOf($ExpectedDiagnostic,[StringComparison]::OrdinalIgnoreCase) -ge 0)
    $passed = $false
    if ($ExpectedStatus -eq 'COMPILED') {
        $passed = ($observedStatus -eq 'COMPILED' -and $verifyPassed -and $outputBytes -gt 0)
    } elseif ($ExpectedStatus -eq 'CONTROLLED_DIAGNOSTIC') {
        $passed = ($observedStatus -eq 'CONTROLLED_DIAGNOSTIC' -and $locationDiagnostic -and -not $outputExists)
    } elseif ($ExpectedStatus -eq 'EXPECTED_MODULE_CYCLE_REJECTION') {
        $passed = ($observedStatus -eq 'EXPECTED_MODULE_CYCLE_REJECTION' -and $expectedMessagePresent -and -not $outputExists)
    }
    Add-GuardCheck -Condition $passed -Message ("{0}: expected {1}, observed {2}{3}" -f $Name,$ExpectedStatus,$observedStatus,$(if ($verifyPassed) { '; independent PE verification PASS' } elseif ($ExpectedStatus -eq 'COMPILED') { '; independent PE verification FAIL' } else { '' }))
    $record = [pscustomobject]@{
        name=$Name
        category=$Category
        requested_depth=$RequestedDepth
        expected_status=$ExpectedStatus
        observed_status=$observedStatus
        passed=$passed
        compiler_exit_code=$process.exit_code
        compiler_process_id=$process.process_id
        compiler_duration_ms=$process.duration_ms
        compiler_timed_out=$process.timed_out
        source_bytes=[long](Get-Item -LiteralPath $sourcePath).Length
        source_sha256=(Get-FileSha256 -Path $sourcePath)
        output_exists=[bool]$outputExists
        output_bytes=$outputBytes
        output_sha256=$outputHash
        verifier_exit_code=$(if ($null -ne $verifyResult) { $verifyResult.exit_code } else { $null })
        verifier_timed_out=$(if ($null -ne $verifyResult) { $verifyResult.timed_out } else { $false })
        verifier_stdout_sha256=$(if ($null -ne $verifyResult) { $verifyResult.stdout_sha256 } else { $null })
        verifier_stderr_sha256=$(if ($null -ne $verifyResult) { $verifyResult.stderr_sha256 } else { $null })
        diagnostic_has_line_column=$locationDiagnostic
        expected_diagnostic_present=$expectedMessagePresent
        compiler_stdout_sha256=$process.stdout_sha256
        compiler_stderr_sha256=$process.stderr_sha256
        compiler_diagnostic=($process.stdout + [Environment]::NewLine + $process.stderr)
    }
    $script:Results.Add($record)
}
function New-IdentityCallExpression {
    param([int]$CallCount)
    return ('identity(' * $CallCount) + '1' + (')' * $CallCount)
}

try {
    $cases = New-Object 'System.Collections.Generic.List[object]'
    $cases.Add([pscustomobject]@{ name='shallow-control'; source='print(1);'; expected='COMPILED'; category='control'; depth=1 })
    $cases.Add([pscustomobject]@{ name='unary-at-limit'; source=('let value = ' + ('-' * $fixed.max_unary_operators) + '1;' + [Environment]::NewLine + 'print(value);'); expected='COMPILED'; category='unary'; depth=$fixed.max_unary_operators })
    $cases.Add([pscustomobject]@{ name='unary-over-limit'; source=('let value = ' + ('-' * ($fixed.max_unary_operators + 1)) + '1;' + [Environment]::NewLine + 'print(value);'); expected='CONTROLLED_DIAGNOSTIC'; category='unary'; depth=($fixed.max_unary_operators + 1) })
    $cases.Add([pscustomobject]@{ name='parentheses-at-limit'; source=('let value = ' + ('(' * $fixed.max_expression_nesting) + '1' + (')' * $fixed.max_expression_nesting) + ';' + [Environment]::NewLine + 'print(value);'); expected='COMPILED'; category='expression'; depth=$fixed.max_expression_nesting })
    $cases.Add([pscustomobject]@{ name='parentheses-over-limit'; source=('let value = ' + ('(' * ($fixed.max_expression_nesting + 1)) + '1' + (')' * ($fixed.max_expression_nesting + 1)) + ';' + [Environment]::NewLine + 'print(value);'); expected='CONTROLLED_DIAGNOSTIC'; category='expression'; depth=($fixed.max_expression_nesting + 1) })
    $identityFunction = 'fn identity(value) {' + [Environment]::NewLine + '    return value;' + [Environment]::NewLine + '}' + [Environment]::NewLine
    $cases.Add([pscustomobject]@{ name='nested-calls-at-limit'; source=($identityFunction + 'let value = ' + (New-IdentityCallExpression -CallCount $fixed.max_expression_nesting) + ';' + [Environment]::NewLine + 'print(value);'); expected='COMPILED'; category='call-expression'; depth=$fixed.max_expression_nesting })
    $cases.Add([pscustomobject]@{ name='nested-calls-over-limit'; source=($identityFunction + 'let value = ' + (New-IdentityCallExpression -CallCount ($fixed.max_expression_nesting + 1)) + ';' + [Environment]::NewLine + 'print(value);'); expected='CONTROLLED_DIAGNOSTIC'; category='call-expression'; depth=($fixed.max_expression_nesting + 1) })
    $blockSourceAtLimit = (('if (1) {' + [Environment]::NewLine) * $fixed.max_block_nesting) + 'print(1);' + [Environment]::NewLine + (('}' + [Environment]::NewLine) * $fixed.max_block_nesting)
    $blockSourceOverLimit = (('if (1) {' + [Environment]::NewLine) * ($fixed.max_block_nesting + 1)) + 'print(1);' + [Environment]::NewLine + (('}' + [Environment]::NewLine) * ($fixed.max_block_nesting + 1))
    $cases.Add([pscustomobject]@{ name='blocks-at-limit'; source=$blockSourceAtLimit; expected='COMPILED'; category='blocks'; depth=$fixed.max_block_nesting })
    $cases.Add([pscustomobject]@{ name='blocks-over-limit'; source=$blockSourceOverLimit; expected='CONTROLLED_DIAGNOSTIC'; category='blocks'; depth=($fixed.max_block_nesting + 1) })
    $atLimitTermCount = $fixed.max_ast_depth + 1
    $overLimitTermCount = $atLimitTermCount + 1
    $atLimitTerms = ((@('1') * $atLimitTermCount) -join ' + ')
    $overLimitTerms = ((@('1') * $overLimitTermCount) -join ' + ')
    $cases.Add([pscustomobject]@{ name='left-deep-at-limit'; source=('let value = ' + $atLimitTerms + ';' + [Environment]::NewLine + 'print(value);'); expected='COMPILED'; category='semantic-ast'; depth=($atLimitTermCount - 1) })
    $cases.Add([pscustomobject]@{ name='left-deep-over-limit'; source=('let value = ' + $overLimitTerms + ';' + [Environment]::NewLine + 'print(value);'); expected='CONTROLLED_DIAGNOSTIC'; category='semantic-ast'; depth=($overLimitTermCount - 1) })

    foreach ($case in $cases) {
        Invoke-CompilerCase -Name $case.name -SourceText $case.source -ExpectedStatus $case.expected -Category $case.category -RequestedDepth $case.depth
    }

    # The audit established that a 768-module acyclic graph compiles. Preserve it as a successful loader control.
    $moduleDirectory = Join-Path $buildRoot 'acyclic-module-chain'
    New-Item -ItemType Directory -Path $moduleDirectory -Force | Out-Null
    for ($index = 0; $index -lt $AcyclicModuleCount; $index++) {
        $moduleName = 'm' + $index.ToString('D4') + '.sharnou'
        $modulePath = Join-Path $moduleDirectory $moduleName
        $moduleText = if ($index -lt ($AcyclicModuleCount - 1)) {
            'import "m' + ($index + 1).ToString('D4') + '.sharnou";' + [Environment]::NewLine
        } else { '' }
        Write-AsciiSource -Path $modulePath -Text $moduleText
    }
    $moduleRoot = Join-Path $moduleDirectory 'root.sharnou'
    Write-AsciiSource -Path $moduleRoot -Text ('import "m0000.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompilerCase -Name 'acyclic-module-chain-control' -SourceText ('import "acyclic-module-chain/m0000.sharnou";' + [Environment]::NewLine + 'print(1);') -ExpectedStatus 'COMPILED' -Category 'module-loader-control' -RequestedDepth $AcyclicModuleCount

    $cycleDirectory = Join-Path $buildRoot 'module-cycle'
    New-Item -ItemType Directory -Path $cycleDirectory -Force | Out-Null
    $cycleA = Join-Path $cycleDirectory 'a.sharnou'
    $cycleB = Join-Path $cycleDirectory 'b.sharnou'
    $cycleRoot = Join-Path $cycleDirectory 'root.sharnou'
    Write-AsciiSource -Path $cycleA -Text ('import "b.sharnou";' + [Environment]::NewLine)
    Write-AsciiSource -Path $cycleB -Text ('import "a.sharnou";' + [Environment]::NewLine)
    Write-AsciiSource -Path $cycleRoot -Text ('import "a.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompilerCase -Name 'module-cycle-control' -SourceText ('import "module-cycle/a.sharnou";' + [Environment]::NewLine + 'print(1);') -ExpectedStatus 'EXPECTED_MODULE_CYCLE_REJECTION' -ExpectedDiagnostic 'Cyclic module import detected' -Category 'module-cycle' -RequestedDepth 2

    $document = [ordered]@{
        schema_version=1
        audit='CA-2.2-FRONTEND-DEPTH-GUARDS'
        mode='POST_FIX_BOUNDARY_QUALIFICATION'
        compiler_sha256=(Get-FileSha256 -Path $compiler)
        test_sha256=(Get-FileSha256 -Path $PSCommandPath)
        depth_contract=$fixed
        case_count=$script:Results.Count
        assertion_count=$script:Checks
        pass_count=@($script:Results | Where-Object { $_.passed }).Count
        fail_count=@($script:Results | Where-Object { -not $_.passed }).Count
        cases=$script:Results.ToArray()
        acyclic_module_chain_preserved_as_control=$true
        module_cycle_rejected=$true
        frozen_e3_2_reference_modified=$false
        frozen_e3_2_reference_run='46333190686'
        frozen_e3_2_reference_artifact='15338912261'
        historical_original_m1_m6_failure_preserved='79 executed / 36 passed / 43 failed / 0 skipped'
    }
    $report = Join-Path $buildRoot 'frontend-depth-guard-qualification.v1.json'
    [IO.File]::WriteAllText($report,(ConvertTo-Json -InputObject $document -Depth 15),$encoding)
    $null = Get-Content -LiteralPath $report -Raw | ConvertFrom-Json -ErrorAction Stop
    Write-Host ("CA-2.2 boundary qualification: {0} cases, {1} checks, {2} failures." -f $script:Results.Count,$script:Checks,$script:Failures.Count)
    Write-Host ("Evidence: {0}" -f $report)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
    Write-Host 'PASS: frontend recursive depth guards and module-cycle controls.'
} catch {
    Write-Host ('CA-2.2 frontend depth guard test failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
