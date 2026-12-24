[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$middleEndSource = Join-Path $repoRoot 'Compiler\Stage8BMiddleEnd.sharnou'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage8BEvidence'
$encoding = [Text.UTF8Encoding]::new($false)
$script:Passed = 0
$script:Failed = 0
$script:PositiveEvidence = [Collections.Generic.List[object]]::new()
$script:NegativeEvidence = [Collections.Generic.List[object]]::new()

function Record-Stage8B {
    param([string] $Name,[bool] $Pass,[string] $Detail = '')
    if ($Pass) { $script:Passed++; Write-Host ("PASS: " + $Name) -ForegroundColor Green }
    else { $script:Failed++; Write-Host ("FAIL: " + $Name + " - " + $Detail) -ForegroundColor Red }
}
function Invoke-Stage8BProcess {
    param([string] $Executable)
    Push-Location $repoRoot
    try {
        $raw = @(& $Executable 2>&1)
        $code = [int]$LASTEXITCODE
        $lines = @($raw | ForEach-Object { [string]$_ })
        return [pscustomobject]@{ ExitCode=$code; Lines=$lines; Text=($lines -join [Environment]::NewLine) }
    } finally { Pop-Location }
}
function Invoke-Stage8BCompileIR {
    param([string] $IRPath,[string] $ExePath)
    $stdout = Join-Path $evidenceRoot 'compile-ir.stdout.txt'
    $stderr = Join-Path $evidenceRoot 'compile-ir.stderr.txt'
    $argv = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-CompileIRJsonPath',$IRPath,'-OutputExe',$ExePath)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
    $psi.Arguments = (($argv | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' ')
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    if (-not $process.Start()) { throw 'Unable to start Stage0 IR compiler child process.' }
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $outText = $outTask.GetAwaiter().GetResult()
    $errText = $errTask.GetAwaiter().GetResult()
    [IO.File]::WriteAllText($stdout,$outText,$encoding)
    [IO.File]::WriteAllText($stderr,$errText,$encoding)
    return [pscustomobject]@{ExitCode=[int]$process.ExitCode;StdOut=$outText;StdErr=$errText}
}
if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force
$inputPath = Join-Path $repoRoot 'Input.sharnou'
$hadInput = Test-Path -LiteralPath $inputPath
$priorInput = if ($hadInput) { [IO.File]::ReadAllBytes($inputPath) } else { [byte[]]@() }
try {
    # Build the Sharnou-authored middle end as a standalone native executable.
    $stage1Exe = Join-Path $evidenceRoot 'Stage1MiddleEnd.exe'
    & $compilerPath -Source $middleEndSource -Output $stage1Exe
    if (-not (Test-Path -LiteralPath $stage1Exe -PathType Leaf)) { throw 'Stage0 returned without producing Stage1MiddleEnd.exe.' }
    Record-Stage8B -Name 'Compile Sharnou Sema/IrBuilder/IrVerifier/driver into Stage1MiddleEnd.exe' -Pass $true
    & $peVerifierPath -Path $stage1Exe
    Record-Stage8B -Name 'Verify Stage1MiddleEnd.exe as AMD64 PE32+' -Pass $true

    # A small positive program exercises the current end-to-end source -> IR -> PE path.
    $positiveSource = Join-Path $evidenceRoot 'positive-01.sharnou'
    [IO.File]::WriteAllText($positiveSource,'print(7);',$encoding)
    $referenceExe = Join-Path $evidenceRoot 'Stage0-reference-01.exe'
    & $compilerPath -Source $positiveSource -Output $referenceExe
    $referenceRun = Invoke-Stage8BProcess -Executable $referenceExe
    if ($referenceRun.ExitCode -ne 0 -or ($referenceRun.Lines -join '|') -notmatch '7') { throw ("Stage0 reference failed: " + $referenceRun.Text) }
    [IO.File]::WriteAllText($inputPath,'print(7);',$encoding)
    $stage1Run = Invoke-Stage8BProcess -Executable $stage1Exe
    if ($stage1Run.ExitCode -ne 0) { throw ("Stage1MiddleEnd process failed: " + $stage1Run.Text) }
    $irText = $stage1Run.Text
    try { $irModule = $irText | ConvertFrom-Json } catch { throw ("Stage1MiddleEnd did not emit a valid SharnouIR.v2 JSON document. Output=[" + $irText + "]") }
    if ([string]$irModule.IRKind -cne 'ModuleIR' -or [string]$irModule.Schema -cne 'SharnouIR.v2') { throw 'Stage1 emitted the wrong IR module kind/schema.' }
    $irPath = Join-Path $evidenceRoot 'positive-01.ir.json'
    [IO.File]::WriteAllText($irPath,$irText,$encoding)
    Record-Stage8B -Name 'Stage1 self-hosted parser and Sema accept positive fixture and emit SharnouIR.v2 JSON' -Pass $true

    $verifySentinel = Join-Path $evidenceRoot 'verify-only-must-not-exist.exe'
    & $compilerPath -VerifyIRJsonPath $irPath -Output $verifySentinel
    if (Test-Path -LiteralPath $verifySentinel) { throw 'VerifyIRJsonPath emitted an executable unexpectedly.' }
    Record-Stage8B -Name 'Stage0 VerifyIRJsonPath accepts Stage1-emitted SharnouIR.v2 without code generation' -Pass $true

    $irExe = Join-Path $evidenceRoot 'Stage0-IR-compiled-01.exe'
    $compile = Invoke-Stage8BCompileIR -IRPath $irPath -ExePath $irExe
    if ($compile.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $irExe -PathType Leaf)) {
        throw ("Stage0 CompileIRJsonPath failed. stdout=[" + $compile.StdOut + "] stderr=[" + $compile.StdErr + "]")
    }
    $irRun = Invoke-Stage8BProcess -Executable $irExe
    if ($irRun.ExitCode -ne 0) { throw ("IR-compiled executable failed: " + $irRun.Text) }
    if (($irRun.Lines -join '|') -ne ($referenceRun.Lines -join '|')) { throw ("Stage0 source/IR runtime mismatch. Source=[" + $referenceRun.Text + "] IR=[" + $irRun.Text + "]") }
    Record-Stage8B -Name 'CompileIRJsonPath emits runnable PE with Stage0-reference-equivalent output' -Pass $true
    $script:PositiveEvidence.Add([pscustomobject]@{Fixture='positive-01.sharnou';IR='positive-01.ir.json';Stage1FrontendSHA256=(Get-FileHash -LiteralPath $stage1Exe -Algorithm SHA256).Hash;IRExeSHA256=(Get-FileHash -LiteralPath $irExe -Algorithm SHA256).Hash;ExpectedOutput=($referenceRun.Lines -join '|')})

    # Invalid programs must be rejected by the self-hosted semantic pass before any IR is printed.
    $negativeCases = @(
        [pscustomobject]@{Name='unresolved identifier';Source='print(missing);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='non-Boolean branch condition';Source='if (1) { print(2); }';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='incompatible declared type';Source='let value: Boolean = 2; print(value);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='wrong function arity';Source='fn one(value: Integer): Integer { return value; } print(one());';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='mutation while pointer borrow is live';Source='let value: Integer = 1; let borrow: Ptr<Integer> = &value; value = 2; print(*borrow);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='borrowed local escapes function';Source='fn leak(): Ptr<Integer> { let value: Integer = 1; return &value; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='use after moving owned array';Source='let owner: Integer[] = new Integer[2]; let moved: Integer[] = owner; print(len(owner));';ExpectedCode='REJECT_SEMA'}
    )
    $negativeIndex = 0
    foreach ($case in $negativeCases) {
        $negativeIndex++
        [IO.File]::WriteAllText($inputPath,[string]$case.Source,$encoding)
        $run = Invoke-Stage8BProcess -Executable $stage1Exe
        if ($run.ExitCode -ne 0) { throw ("Stage1 process did not fail closed for " + $case.Name + ": " + $run.Text) }
        if ($run.Lines.Count -lt 4 -or [string]$run.Lines[0] -cne $case.ExpectedCode) {
            throw ("Expected " + $case.ExpectedCode + " for " + $case.Name + ", got [" + $run.Text + "]")
        }
        $line = 0L; $column = 0L
        if (-not [long]::TryParse([string]$run.Lines[1],[ref]$line) -or -not [long]::TryParse([string]$run.Lines[2],[ref]$column) -or $line -lt 1 -or $column -lt 1) {
            throw ("Semantic rejection is missing a valid source line/column for " + $case.Name + ".")
        }
        if ($run.Text -match '\{\s*"IRKind"' -or $run.Text -match '"Schema"\s*:\s*"SharnouIR.v2"') {
            throw ("Semantic rejection emitted IR for " + $case.Name + ".")
        }
        $script:NegativeEvidence.Add([pscustomobject]@{Name=$case.Name;Source=$case.Source;Header=$run.Lines[0];Line=$line;Column=$column;DiagnosticCode=$run.Lines[3]})
        Record-Stage8B -Name ("Fail-closed semantic rejection with source location: " + $case.Name) -Pass $true
    }
} catch {
    Record-Stage8B -Name 'Stage 8B end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
} finally {
    if ($hadInput) { [IO.File]::WriteAllBytes($inputPath,$priorInput) }
    elseif (Test-Path -LiteralPath $inputPath) { Remove-Item -LiteralPath $inputPath -Force }
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8B.MiddleEnd.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    MiddleEnd=[pscustomobject]@{Source='Compiler/Stage8BMiddleEnd.sharnou';Executable='Stage1MiddleEnd.exe';SHA256=(Get-FileHash -LiteralPath (Join-Path $evidenceRoot 'Stage1MiddleEnd.exe') -Algorithm SHA256).Hash}
    IRSchema='SharnouIR.v2'
    Positive=@($script:PositiveEvidence)
    Negative=@($script:NegativeEvidence)
}
$manifestPath = Join-Path $evidenceRoot 'stage8b-middle-end-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 20),$encoding)
Write-Host ("Stage 8B self-hosting middle-end tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8B self-hosting middle-end qualification failed.' }
Write-Host 'Stage 8B self-hosting semantic checker, SharnouIR builder, CFG verifier and PE pipeline: PASS' -ForegroundColor Green
