[CmdletBinding()]
param(
    [switch]$RecordExistingGaps,
    [int]$TimeoutSeconds = 20,
    [int]$Depth = 768
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

if ($Depth -lt 64 -or $Depth -gt 4096) { throw 'Depth must be between 64 and 4096.' }
if ($TimeoutSeconds -lt 3 -or $TimeoutSeconds -gt 60) { throw 'TimeoutSeconds must be between 3 and 60.' }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$buildRoot = Join-Path $root 'Build\FrontendDepthAudit'
$powershell = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw "Compiler is missing: $compiler" }
if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) { throw "Windows PowerShell host is missing: $powershell" }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$encoding = New-Object System.Text.UTF8Encoding($false,$true)
$script:Results = New-Object 'System.Collections.Generic.List[object]'
$script:AssertionCount = 0

function Write-AsciiSource {
    param([string]$Path,[string]$Text)
    $bytes = $encoding.GetBytes($Text)
    [IO.File]::WriteAllBytes($Path,$bytes)
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.Length -ne 64) { throw 'Generated source hash could not be computed.' }
}
function Quote-ProcessArgument {
    param([string]$Value)
    return '"' + $Value.Replace('"','\"') + '"'
}
function Invoke-CompilerChild {
    param(
        [string]$Name,
        [string]$SourcePath,
        [string]$OutputPath,
        [int]$Timeout = $TimeoutSeconds
    )
    foreach ($path in @($SourcePath,$OutputPath)) {
        $parent = Split-Path -Parent $path
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }
    if (Test-Path -LiteralPath $OutputPath -PathType Leaf) { Remove-Item -LiteralPath $OutputPath -Force }
    $stdoutPath = Join-Path $buildRoot ($Name + '.stdout.txt')
    $stderrPath = Join-Path $buildRoot ($Name + '.stderr.txt')
    foreach ($path in @($stdoutPath,$stderrPath)) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    }

    $arguments = @(
        '-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',
        '-File',(Quote-ProcessArgument $compiler),
        '-Source',(Quote-ProcessArgument $SourcePath),
        '-Output',(Quote-ProcessArgument $OutputPath)
    ) -join ' '
    $started = [DateTime]::UtcNow
    $status = 'PROCESS_START_FAILED'
    $exitCode = $null
    $timedOut = $false
    $failure = ''
    try {
        $process = Start-Process -FilePath $powershell -ArgumentList $arguments -WorkingDirectory $root -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -PassThru -WindowStyle Hidden
        $completed = $process.WaitForExit($Timeout * 1000)
        if (-not $completed) {
            $timedOut = $true
            $status = 'TIMED_OUT'
            try { $process.Kill() } catch {}
            try { $null = $process.WaitForExit(5000) } catch {}
        } else {
            $exitCode = [int]$process.ExitCode
            if ($exitCode -eq 0 -and (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
                $status = 'COMPILED'
            } else {
                $output = ''
                if (Test-Path -LiteralPath $stdoutPath -PathType Leaf) { $output += [IO.File]::ReadAllText($stdoutPath) }
                if (Test-Path -LiteralPath $stderrPath -PathType Leaf) { $output += [IO.File]::ReadAllText($stderrPath) }
                if ($output -match '(?i)CallDepthOverflow|call depth overflow') {
                    $status = 'CALL_DEPTH_OVERFLOW'
                } elseif ($output -match '(?im)line\s+\d+,\s*column\s+\d+') {
                    $status = 'CONTROLLED_DIAGNOSTIC'
                } elseif ($exitCode -ne 0) {
                    $status = 'ABNORMAL_EXIT'
                } else {
                    $status = 'UNCONTROLLED_FAILURE'
                }
            }
        }
    } catch {
        $failure = [string]$_.Exception.Message
        $status = 'PROCESS_START_FAILED'
    }
    $stdout = if (Test-Path -LiteralPath $stdoutPath -PathType Leaf) { [IO.File]::ReadAllText($stdoutPath) } else { '' }
    $stderr = if (Test-Path -LiteralPath $stderrPath -PathType Leaf) { [IO.File]::ReadAllText($stderrPath) } else { '' }
    $joined = $stdout + [Environment]::NewLine + $stderr
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $outHash = ([BitConverter]::ToString($sha.ComputeHash($encoding.GetBytes($stdout)))).Replace('-','').ToLowerInvariant()
        $errHash = ([BitConverter]::ToString($sha.ComputeHash($encoding.GetBytes($stderr)))).Replace('-','').ToLowerInvariant()
    } finally { $sha.Dispose() }
    $generatedBytes = 0
    $generatedHash = $null
    if (Test-Path -LiteralPath $OutputPath -PathType Leaf) {
        $item = Get-Item -LiteralPath $OutputPath
        $generatedBytes = [long]$item.Length
        $generatedHash = (Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    return [pscustomobject]@{
        name=$Name
        status=$status
        exit_code=$exitCode
        timed_out=$timedOut
        timeout_seconds=$Timeout
        duration_ms=[long]([DateTime]::UtcNow - $started).TotalMilliseconds
        source_path=$SourcePath
        source_bytes=[long](Get-Item -LiteralPath $SourcePath).Length
        source_sha256=(Get-FileHash -LiteralPath $SourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_exists=($generatedBytes -gt 0)
        output_bytes=$generatedBytes
        output_sha256=$generatedHash
        stdout_sha256=$outHash
        stderr_sha256=$errHash
        diagnostic_has_line_column=([bool]($joined -match '(?im)line\s+\d+,\s*column\s+\d+'))
        fatal_stack_signature=([bool]($joined -match '(?i)StackOverflowException|0xC00000FD|stack overflow|CallDepthOverflow|call depth overflow|fatal execution engine error'))
        process_start_error=$failure
        stdout_path=$stdoutPath
        stderr_path=$stderrPath
    }
}
function Add-AuditResult {
    param([object]$Result)
    $script:Results.Add($Result)
    $script:AssertionCount++
    Write-Host ('{0}: {1} (exit={2}, timeout={3}, {4} ms)' -f $Result.name,$Result.status,$Result.exit_code,$Result.timed_out,$Result.duration_ms)
}
function New-FrontendCases {
    param([int]$N)
    $cases = New-Object 'System.Collections.Generic.List[object]'
    $cases.Add([pscustomobject]@{ name='shallow-control'; relative='shallow-control.sharnou'; output='shallow-control.exe'; source='print(1);'; category='control'; depth=1 })
    $cases.Add([pscustomobject]@{ name='unary-recursion'; relative='unary-recursion.sharnou'; output='unary-recursion.exe'; source=('let value = ' + ('-' * $N) + '1;' + [Environment]::NewLine + 'print(value);'); category='unary_expression'; depth=$N })
    $cases.Add([pscustomobject]@{ name='parenthesized-expression'; relative='parenthesized-expression.sharnou'; output='parenthesized-expression.exe'; source=('let value = ' + ('(' * $N) + '1' + (')' * $N) + ';' + [Environment]::NewLine + 'print(value);'); category='nested_expression'; depth=$N })
    $cases.Add([pscustomobject]@{ name='nested-blocks'; relative='nested-blocks.sharnou'; output='nested-blocks.exe'; source=(('if (1) {' + [Environment]::NewLine) * $N + 'print(1);' + [Environment]::NewLine + ('}' + [Environment]::NewLine) * $N); category='nested_statement'; depth=$N })
    $terms = New-Object 'System.Collections.Generic.List[string]'
    for ($i = 0; $i -lt $N; $i++) { $terms.Add('1') }
    $cases.Add([pscustomobject]@{ name='left-deep-constant-expression'; relative='left-deep-constant-expression.sharnou'; output='left-deep-constant-expression.exe'; source=('let value = ' + ($terms.ToArray() -join ' + ') + ';' + [Environment]::NewLine + 'print(value);'); category='semantic_ast_recursion'; depth=$N })
    return $cases.ToArray()
}

try {
    if ($RecordExistingGaps) { Write-Host 'CA-2.1 PRE-FIX OBSERVATION: isolated Windows PowerShell child processes.' }
    else { Write-Host 'CA-2.1 POST-FIX QUALIFICATION: bounded depth diagnostics are required.' }

    $cases = @(New-FrontendCases -N $Depth)
    $moduleDirectory = Join-Path $buildRoot 'module-chain'
    New-Item -ItemType Directory -Path $moduleDirectory -Force | Out-Null
    for ($moduleIndex = 0; $moduleIndex -lt $Depth; $moduleIndex++) {
        $moduleName = 'm' + $moduleIndex.ToString('D4') + '.sharnou'
        $modulePath = Join-Path $moduleDirectory $moduleName
        if ($moduleIndex -lt ($Depth - 1)) {
            $nextName = 'm' + ($moduleIndex + 1).ToString('D4') + '.sharnou'
            $moduleSource = 'import "' + $nextName + '";'
        } else { $moduleSource = '' }
        Write-AsciiSource -Path $modulePath -Text $moduleSource
    }
    $moduleRoot = Join-Path $moduleDirectory 'root.sharnou'
    Write-AsciiSource -Path $moduleRoot -Text ('import "m0000.sharnou";' + [Environment]::NewLine + 'print(1);')
    $cases += [pscustomobject]@{
        name='acyclic-module-import-chain'
        relative='module-chain\root.sharnou'
        output='module-chain.exe'
        source=(Get-Content -LiteralPath $moduleRoot -Raw)
        category='module_loader_recursion'
        depth=$Depth
    }
    foreach ($case in $cases) {
        $sourcePath = Join-Path $buildRoot $case.relative
        $outputPath = Join-Path $buildRoot $case.output
        Write-AsciiSource -Path $sourcePath -Text $case.source
        $result = Invoke-CompilerChild -Name $case.name -SourcePath $sourcePath -OutputPath $outputPath
        $result | Add-Member -NotePropertyName category -NotePropertyValue $case.category
        $result | Add-Member -NotePropertyName requested_depth -NotePropertyValue $case.depth
        Add-AuditResult -Result $result
    }

    $failures = New-Object 'System.Collections.Generic.List[string]'
    $deep = @($script:Results | Where-Object { $_.category -ne 'control' })
    $gapCount = @($deep | Where-Object { $_.status -in @('TIMED_OUT','ABNORMAL_EXIT','UNCONTROLLED_FAILURE','CALL_DEPTH_OVERFLOW','PROCESS_START_FAILED') -or $_.fatal_stack_signature }).Count
    $compiledDeep = @($deep | Where-Object { $_.status -eq 'COMPILED' }).Count
    $controlledDeep = @($deep | Where-Object { $_.status -eq 'CONTROLLED_DIAGNOSTIC' }).Count

    if ($RecordExistingGaps) {
        if ($script:Results[0].status -ne 'COMPILED') { $failures.Add('Shallow control did not compile; child-process harness invalid.') }
        if ($gapCount -eq 0) { $failures.Add('No uncontrolled deep-input failure was reproduced; do not claim a confirmed CA-2.1 defect.') }
        $document = [ordered]@{
            schema_version=1; audit='CA-2.1-FRONTEND-DEPTH-AND-STACK-SAFETY'; mode='PRE_FIX'
            compiler_sha256=(Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
            depth=$Depth; timeout_seconds=$TimeoutSeconds; observation_count=$script:Results.Count
            shallow_control=[ordered]@{ status=$script:Results[0].status; exit_code=$script:Results[0].exit_code; output_sha256=$script:Results[0].output_sha256 }
            deep_cases=$deep; abnormal_or_unbounded_cases=$gapCount; deep_cases_compiled=$compiledDeep
            deep_cases_controlled_diagnostic=$controlledDeep; process_isolation='ONE_POWERSHELL_CHILD_PER_CASE'
            frozen_83_case_reference_modified=$false
        }
        $manifest = Join-Path $buildRoot 'frontend-depth-pre-fix-observations.v1.json'
        [IO.File]::WriteAllText($manifest,(ConvertTo-Json -InputObject $document -Depth 12),$encoding)
        $null = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -ErrorAction Stop
        if ($failures.Count -gt 0) { throw ($failures -join '; ') }
        Write-Host ('PRE-FIX OBSERVATION: {0} deep cases; {1} abnormal/unbounded; {2} compiled; {3} controlled diagnostic.' -f $deep.Count,$gapCount,$compiledDeep,$controlledDeep)
        Write-Host ('Evidence: {0}' -f $manifest)
    } else {
        if ($script:Results[0].status -ne 'COMPILED') { $failures.Add('Shallow control failed after depth-guard repair.') }
        foreach ($result in $deep) {
            if ($result.status -ne 'CONTROLLED_DIAGNOSTIC' -or -not $result.diagnostic_has_line_column -or $result.output_exists) {
                $failures.Add(('{0} did not fail closed with source diagnostics and no PE (status={1}).' -f $result.name,$result.status))
            }
        }
        $document = [ordered]@{
            schema_version=1; audit='CA-2.1-FRONTEND-DEPTH-AND-STACK-SAFETY'; mode='POST_FIX'
            compiler_sha256=(Get-FileHash -LiteralPath $compiler -Algorithm SHA256).Hash.ToLowerInvariant()
            depth=$Depth; timeout_seconds=$TimeoutSeconds; observation_count=$script:Results.Count
            results=$script:Results.ToArray(); abnormal_or_unbounded_cases=$gapCount
            controlled_depth_diagnostics=$controlledDeep; frozen_83_case_reference_modified=$false
        }
        $manifest = Join-Path $buildRoot 'frontend-depth-post-fix-qualification.v1.json'
        [IO.File]::WriteAllText($manifest,(ConvertTo-Json -InputObject $document -Depth 12),$encoding)
        $null = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json -ErrorAction Stop
        if ($failures.Count -gt 0) { throw ($failures -join [Environment]::NewLine) }
        Write-Host ('POST-FIX QUALIFICATION PASS: {0} deep cases returned bounded source diagnostics.' -f $deep.Count)
        Write-Host ('Evidence: {0}' -f $manifest)
    }
} catch {
    Write-Host ('CA-2.1 frontend depth audit failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
