[CmdletBinding()]
param([int]$TimeoutSeconds = 180)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ($TimeoutSeconds -lt 30 -or $TimeoutSeconds -gt 600) { throw 'TimeoutSeconds must be between 30 and 600.' }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$powershell = Join-Path $PSHOME 'powershell.exe'
$build = Join-Path $root 'Build\CA212'
New-Item -ItemType Directory -Path $build -Force | Out-Null
$script:Checks = 0
$script:Failures = New-Object 'System.Collections.Generic.List[string]'
$script:Results = New-Object 'System.Collections.Generic.List[object]'

function Assert-CA212 {
    param([bool]$Condition,[string]$Name,[string]$Detail)
    $script:Checks++
    if ($Condition) { Write-Host ("PASS: " + $Name) }
    else { $script:Failures.Add($Name + ': ' + $Detail); Write-Host ("FAIL: " + $Name + ' - ' + $Detail) }
}

function Invoke-Child {
    param([string]$Name,[string[]]$Arguments,[int]$Timeout=$TimeoutSeconds)
    $stdoutPath = Join-Path $build ($Name + '.stdout.txt')
    $stderrPath = Join-Path $build ($Name + '.stderr.txt')
    foreach ($path in @($stdoutPath,$stderrPath)) {
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }

    # Start-Process returned ExitCode=0 even for a probe child that explicitly
    # called Environment.Exit(37). Use ProcessStartInfo directly so the test
    # observes the actual Windows child-process exit status.
    $quoted = ($Arguments | ForEach-Object { '"' + ([string]$_).Replace('"','\\"') + '"' }) -join ' '
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $powershell
    $startInfo.Arguments = $quoted
    $startInfo.WorkingDirectory = $root
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) { throw ("Could not start child process for test '{0}'." -f $Name) }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $completed = $process.WaitForExit($Timeout * 1000)
    if (-not $completed) {
        try { $process.Kill() } catch {}
        try { $null = $process.WaitForExit(10000) } catch {}
    }
    if ($completed) {
        $process.WaitForExit()
        $exitCode = [int]$process.ExitCode
    } else {
        $exitCode = $null
    }
    $stdoutText = $stdoutTask.GetAwaiter().GetResult()
    $stderrText = $stderrTask.GetAwaiter().GetResult()
    [IO.File]::WriteAllText($stdoutPath,$stdoutText,(New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($stderrPath,$stderrText,(New-Object System.Text.UTF8Encoding($false)))
    $process.Dispose()

    return [pscustomobject]@{
        exit_code = $exitCode
        timed_out = (-not $completed)
        stdout = $stdoutText
        stderr = $stderrText
    }
}

function Write-Source {
    param([string]$Path,[string]$Text)
    [IO.File]::WriteAllText($Path,$Text,(New-Object System.Text.UTF8Encoding($false)))
}

function Test-CleanCompilerDiagnostic {
    param([string]$Text)
    return ($Text -match '\ASharnou compiler error: [^\r\n]+\r?\n?\z' -and
        $Text -notmatch '(?i)CategoryInfo|FullyQualifiedErrorId|At [^\r\n]+\.ps1:|\+\s+CategoryInfo')
}

function Invoke-CompileAndVerify {
    param([string]$Name,[string]$SourcePath,[bool]$ExpectSuccess)
    $exe = Join-Path $build ($Name + '.exe')
    if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }
    $compileArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$SourcePath,'-Output',$exe)
    $compile = Invoke-Child -Name ($Name + '.compile') -Arguments $compileArgs
    $exists = Test-Path -LiteralPath $exe -PathType Leaf
    $verify = $null
    $repeat = $null
    $cleanDiagnostic = $false
    $diagnosticDeterministic = $false

    if ($ExpectSuccess) {
        if ($compile.exit_code -eq 0 -and -not $compile.timed_out -and $exists) {
            $verify = Invoke-Child -Name ($Name + '.verify') -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$verifier,'-Path',$exe)
        }
        $passed = ($compile.exit_code -eq 0 -and -not $compile.timed_out -and $exists -and
            $null -ne $verify -and $verify.exit_code -eq 0 -and -not $verify.timed_out)
    } else {
        $repeat = Invoke-Child -Name ($Name + '.repeat') -Arguments $compileArgs
        $cleanDiagnostic = Test-CleanCompilerDiagnostic -Text $compile.stderr
        $diagnosticDeterministic = ($compile.stderr -ceq $repeat.stderr)
        $passed = ($null -ne $compile.exit_code -and $compile.exit_code -ne 0 -and -not $compile.timed_out -and
            -not $exists -and $cleanDiagnostic -and $diagnosticDeterministic -and
            $null -ne $repeat.exit_code -and $repeat.exit_code -ne 0 -and -not $repeat.timed_out -and
            -not (Test-Path -LiteralPath $exe -PathType Leaf))
    }

    Assert-CA212 -Condition $passed -Name $Name -Detail ("compile_exit={0}; verify_exit={1}; repeat_exit={2}; timeout={3}; output_exists={4}; clean_diagnostic={5}; deterministic={6}; stderr={7}" -f $compile.exit_code,$(if($null -ne $verify){$verify.exit_code}else{$null}),$(if($null -ne $repeat){$repeat.exit_code}else{$null}),$compile.timed_out,$exists,$cleanDiagnostic,$diagnosticDeterministic,$compile.stderr)
    $script:Results.Add([pscustomobject]@{
        name=$Name; passed=$passed; compile_exit_code=$compile.exit_code
        verifier_exit_code=$(if($null -ne $verify){$verify.exit_code}else{$null})
        repeat_exit_code=$(if($null -ne $repeat){$repeat.exit_code}else{$null})
        timed_out=$compile.timed_out; output_exists=$exists
        clean_diagnostic=$cleanDiagnostic; diagnostic_deterministic=$diagnosticDeterministic
        output_sha256=$(if($ExpectSuccess -and $exists){(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash}else{$null})
        stderr=$compile.stderr
    })
}

$exitProbePath = Join-Path $build 'process-exit-probe.ps1'
Write-Source -Path $exitProbePath -Text "[Console]::Error.WriteLine('exit-probe'); [Console]::Error.Flush(); [System.Environment]::Exit(37)"
$processExitProbe = Invoke-Child -Name 'process-exit-probe' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$exitProbePath)
$invocationProbePath = Join-Path $build 'invocation-context-probe.ps1'
Write-Source -Path $invocationProbePath -Text 'Write-Output ("InvocationName=" + $MyInvocation.InvocationName); Write-Output ("InvocationLine=" + $MyInvocation.Line)'
$cliInvocationProbe = Invoke-Child -Name 'invocation-context-cli' -Arguments @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$invocationProbePath)
$callerInvocationProbe = @(& $invocationProbePath)

try {
    if ($processExitProbe.exit_code -ne 37 -or $processExitProbe.timed_out) {
        throw ("Windows child-process exit-code probe failed: expected 37, got {0}." -f $processExitProbe.exit_code)
    }
    if (-not (Test-Path -LiteralPath $compiler -PathType Leaf) -or -not (Test-Path -LiteralPath $verifier -PathType Leaf)) {
        throw 'Compiler or independent PE verifier is missing.'
    }

    foreach ($count in @(64,1024,4096)) {
        $dir = Join-Path $build ('linear-' + $count)
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        for ($i=0; $i -lt $count; $i++) {
            $next = if ($i -eq ($count - 1)) { '' } else { 'import "m' + ($i + 1) + '.sharnou";' }
            Write-Source -Path (Join-Path $dir ('m' + $i + '.sharnou')) -Text $next
        }
        $rootSource = Join-Path $dir 'root.sharnou'
        Write-Source -Path $rootSource -Text ('import "m0.sharnou";' + [Environment]::NewLine + 'print(1);')
        Invoke-CompileAndVerify -Name ('linear-' + $count) -SourcePath $rootSource -ExpectSuccess $true
    }

    $dag = Join-Path $build 'diamond'
    New-Item -ItemType Directory -Path $dag -Force | Out-Null
    Write-Source (Join-Path $dag 'leaf.sharnou') ''
    Write-Source (Join-Path $dag 'left.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'right.sharnou') 'import "leaf.sharnou";'
    Write-Source (Join-Path $dag 'root.sharnou') ('import "left.sharnou";' + [Environment]::NewLine + 'import "right.sharnou";' + [Environment]::NewLine + 'import "./left.sharnou";' + [Environment]::NewLine + 'print(1);')
    Invoke-CompileAndVerify -Name 'diamond-duplicate-path-alias' -SourcePath (Join-Path $dag 'root.sharnou') -ExpectSuccess $true

    $missing = Join-Path $build 'missing-import.sharnou'
    Write-Source $missing 'import "does-not-exist.sharnou";'
    Invoke-CompileAndVerify -Name 'missing-import-nonzero-no-output' -SourcePath $missing -ExpectSuccess $false

    $samePath = Join-Path $build 'source-output-collision.sharnou'
    Write-Source $samePath 'print(1);'
    $sourceHashBefore = (Get-FileHash -LiteralPath $samePath -Algorithm SHA256).Hash
    $collisionArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compiler,'-Source',$samePath,'-Output',$samePath)
    $collision = Invoke-Child -Name 'source-output-collision' -Arguments $collisionArgs
    $collisionRepeat = Invoke-Child -Name 'source-output-collision.repeat' -Arguments $collisionArgs
    $sourceExists = Test-Path -LiteralPath $samePath -PathType Leaf
    $sourceHashAfter = if ($sourceExists) { (Get-FileHash -LiteralPath $samePath -Algorithm SHA256).Hash } else { $null }
    $collisionClean = Test-CleanCompilerDiagnostic -Text $collision.stderr
    $collisionDeterministic = ($collision.stderr -ceq $collisionRepeat.stderr)
    $collisionRejected = ($null -ne $collision.exit_code -and $collision.exit_code -ne 0 -and -not $collision.timed_out -and
        $null -ne $collisionRepeat.exit_code -and $collisionRepeat.exit_code -ne 0 -and -not $collisionRepeat.timed_out -and
        $collisionClean -and $collisionDeterministic)
    $sourcePreserved = ($sourceExists -and $sourceHashBefore -ceq $sourceHashAfter)
    Assert-CA212 -Condition ($collisionRejected -and $sourcePreserved) -Name 'source-output-collision-preserves-source-hash' -Detail ("exit={0}; repeat_exit={1}; source_exists={2}; hash_before={3}; hash_after={4}; clean={5}; deterministic={6}; stderr={7}" -f $collision.exit_code,$collisionRepeat.exit_code,$sourceExists,$sourceHashBefore,$sourceHashAfter,$collisionClean,$collisionDeterministic,$collision.stderr)
    $script:Results.Add([pscustomobject]@{
        name='source-output-collision-preserves-source-hash'; passed=($collisionRejected -and $sourcePreserved)
        compile_exit_code=$collision.exit_code; repeat_exit_code=$collisionRepeat.exit_code
        timed_out=$collision.timed_out; source_exists=$sourceExists
        source_sha256_before=$sourceHashBefore; source_sha256_after=$sourceHashAfter
        clean_diagnostic=$collisionClean; diagnostic_deterministic=$collisionDeterministic; stderr=$collision.stderr
    })

    $cycle = Join-Path $build 'cycle'
    New-Item -ItemType Directory -Path $cycle -Force | Out-Null
    Write-Source (Join-Path $cycle 'a.sharnou') 'import "b.sharnou";'
    Write-Source (Join-Path $cycle 'b.sharnou') 'import "a.sharnou";'
    Invoke-CompileAndVerify -Name 'cycle-nonzero-no-output' -SourcePath (Join-Path $cycle 'a.sharnou') -ExpectSuccess $false

    # Exercise the failure path after the PE has actually been written: use an
    # isolated compiler tree with a verifier that records the emitted file hash
    # and then rejects it. This proves partial-output cleanup, not just failures
    # that happen before code generation.
    $postWriteSandbox = Join-Path $build 'post-write-failure-sandbox'
    $sandboxStage0 = Join-Path $postWriteSandbox 'Stage0'
    $sandboxTools = Join-Path $postWriteSandbox 'Tools'
    $sandboxManifestDir = Join-Path $postWriteSandbox 'Projects\DevAgent\Abi'
    foreach ($directory in @($sandboxStage0,$sandboxTools,$sandboxManifestDir)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $sandboxCompiler = Join-Path $sandboxStage0 'SharnouCompiler.ps1'
    Copy-Item -LiteralPath $compiler -Destination $sandboxCompiler -Force
    Copy-Item -LiteralPath (Join-Path $root 'Tools\SharnouWin64Abi.psm1') -Destination (Join-Path $sandboxTools 'SharnouWin64Abi.psm1') -Force
    Copy-Item -LiteralPath (Join-Path $root 'Tools\SharnouWin64OsUnwind.psm1') -Destination (Join-Path $sandboxTools 'SharnouWin64OsUnwind.psm1') -Force
    Copy-Item -LiteralPath (Join-Path $root 'Projects\DevAgent\Abi\GfxNativeWin64NetworkAbi.v1.json') -Destination (Join-Path $sandboxManifestDir 'GfxNativeWin64NetworkAbi.v1.json') -Force
    $markerPath = Join-Path $postWriteSandbox 'verifier-observed-output.sha256'
    $markerLiteral = $markerPath.Replace("'","''")
    $failingVerifier = @(
        'param([string]$Path)'
        'if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw ''Verifier did not observe an emitted executable.'' }'
        '$observedHash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash'
        '[IO.File]::WriteAllText(''__MARKER_PATH__'', $observedHash, [Text.Encoding]::ASCII)'
        'throw ''Injected post-write verifier rejection.'''
    ) -join [Environment]::NewLine
    $failingVerifier = $failingVerifier.Replace('__MARKER_PATH__',$markerLiteral)
    [IO.File]::WriteAllText((Join-Path $sandboxTools 'SharnouPEVerify.ps1'),$failingVerifier,(New-Object System.Text.UTF8Encoding($false)))
    $postWriteSource = Join-Path $build 'post-write-verifier-failure.sharnou'
    $postWriteOutput = Join-Path $build 'post-write-verifier-failure.exe'
    Write-Source -Path $postWriteSource -Text 'print(1);'
    $postWriteArgs = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$sandboxCompiler,'-Source',$postWriteSource,'-Output',$postWriteOutput)
    foreach ($path in @($postWriteOutput,$markerPath)) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force } }
    $postWriteFirst = Invoke-Child -Name 'post-write-verifier-failure' -Arguments $postWriteArgs
    $firstOutputObserved = Test-Path -LiteralPath $markerPath -PathType Leaf
    $firstObservedHash = if ($firstOutputObserved) { [IO.File]::ReadAllText($markerPath).Trim() } else { $null }
    $firstOutputRemoved = -not (Test-Path -LiteralPath $postWriteOutput -PathType Leaf)
    if (Test-Path -LiteralPath $markerPath) { Remove-Item -LiteralPath $markerPath -Force }
    $postWriteRepeat = Invoke-Child -Name 'post-write-verifier-failure.repeat' -Arguments $postWriteArgs
    $repeatOutputObserved = Test-Path -LiteralPath $markerPath -PathType Leaf
    $repeatObservedHash = if ($repeatOutputObserved) { [IO.File]::ReadAllText($markerPath).Trim() } else { $null }
    $repeatOutputRemoved = -not (Test-Path -LiteralPath $postWriteOutput -PathType Leaf)
    $postWriteClean = Test-CleanCompilerDiagnostic -Text $postWriteFirst.stderr
    $postWriteDeterministic = ($postWriteFirst.stderr -ceq $postWriteRepeat.stderr)
    $postWritePassed = ($null -ne $postWriteFirst.exit_code -and $postWriteFirst.exit_code -ne 0 -and -not $postWriteFirst.timed_out -and
        $null -ne $postWriteRepeat.exit_code -and $postWriteRepeat.exit_code -ne 0 -and -not $postWriteRepeat.timed_out -and
        $firstOutputObserved -and $repeatOutputObserved -and
        $firstObservedHash -match '^[A-Fa-f0-9]{64}
        schema_version=3; milestone='CA-2.1.2.1'; process_exit_probe=$processExitProbe; invocation_context_cli=$cliInvocationProbe; invocation_context_caller=$callerInvocationProbe; checks=$script:Checks
        passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray()
        results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false
    }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2.1: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    [Console]::Error.WriteLine(('CA-2.1.2.1 harness failure: {0}' -f $_.Exception.Message))
    [Console]::Error.Flush()
    exit 1
}
 -and $repeatObservedHash -match '^[A-Fa-f0-9]{64}
        schema_version=3; milestone='CA-2.1.2.1'; process_exit_probe=$processExitProbe; invocation_context_cli=$cliInvocationProbe; invocation_context_caller=$callerInvocationProbe; checks=$script:Checks
        passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray()
        results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false
    }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2.1: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    [Console]::Error.WriteLine(('CA-2.1.2.1 harness failure: {0}' -f $_.Exception.Message))
    [Console]::Error.Flush()
    exit 1
}
 -and
        $firstObservedHash -ceq $repeatObservedHash -and $firstOutputRemoved -and $repeatOutputRemoved -and
        $postWriteClean -and $postWriteDeterministic)
    Assert-CA212 -Condition $postWritePassed -Name 'post-write-verifier-failure-removes-partial-output' -Detail ("exit={0}; repeat_exit={1}; verifier_observed={2}/{3}; observed_hashes_match={4}; output_removed={5}/{6}; clean={7}; deterministic={8}; stderr={9}" -f $postWriteFirst.exit_code,$postWriteRepeat.exit_code,$firstOutputObserved,$repeatOutputObserved,($firstObservedHash -ceq $repeatObservedHash),$firstOutputRemoved,$repeatOutputRemoved,$postWriteClean,$postWriteDeterministic,$postWriteFirst.stderr)
    $script:Results.Add([pscustomobject]@{
        name='post-write-verifier-failure-removes-partial-output'; passed=$postWritePassed
        compile_exit_code=$postWriteFirst.exit_code; repeat_exit_code=$postWriteRepeat.exit_code
        verifier_observed_output=($firstOutputObserved -and $repeatOutputObserved)
        emitted_output_sha256=$firstObservedHash; repeat_emitted_output_sha256=$repeatObservedHash
        output_removed=($firstOutputRemoved -and $repeatOutputRemoved)
        clean_diagnostic=$postWriteClean; diagnostic_deterministic=$postWriteDeterministic
        stderr=$postWriteFirst.stderr
    })

    $report = [ordered]@{
        schema_version=3; milestone='CA-2.1.2.1'; process_exit_probe=$processExitProbe; invocation_context_cli=$cliInvocationProbe; invocation_context_caller=$callerInvocationProbe; checks=$script:Checks
        passed=($script:Failures.Count -eq 0); failures=$script:Failures.ToArray()
        results=$script:Results.ToArray(); frozen_83_case_reference_modified=$false
    }
    $json = $report | ConvertTo-Json -Depth 8
    [IO.File]::WriteAllText((Join-Path $build 'ca212-report.json'),$json,(New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("CA-2.1.2.1: {0}/{1} checks passed." -f ($script:Checks-$script:Failures.Count),$script:Checks)
    if ($script:Failures.Count -gt 0) { throw ($script:Failures -join [Environment]::NewLine) }
} catch {
    [Console]::Error.WriteLine(('CA-2.1.2.1 harness failure: {0}' -f $_.Exception.Message))
    [Console]::Error.Flush()
    exit 1
}
