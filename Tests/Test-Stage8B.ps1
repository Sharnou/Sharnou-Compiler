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
function Test-Stage8BStrictJsonText {
    param([string] $Text)
    $inString = $false
    $escaped = $false
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inString) {
            if ($escaped) { $escaped = $false; continue }
            if ($ch -eq '\') { $escaped = $true; continue }
            if ($ch -eq '"') { $inString = $false; continue }
            if ([int][char]$ch -lt 0x20) { return $false }
        } elseif ($ch -eq '"') {
            $inString = $true
        }
    }
    return (-not $inString -and -not $escaped)
}
function Invoke-Stage8BChildProcess {
    param([string] $FileName,[string] $Arguments,[string] $Operation,[int] $TimeoutMilliseconds = 300000)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FileName
    $psi.Arguments = $Arguments
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw ("Unable to start " + $Operation + " child process.") }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            try { $process.Kill() } catch {}
            if (-not $process.WaitForExit(5000)) {
                throw ($Operation + " exceeded " + $TimeoutMilliseconds + " ms and did not terminate after Kill().")
            }
            throw ($Operation + " exceeded its " + $TimeoutMilliseconds + " ms deadline.")
        }
        return [pscustomobject]@{
            ExitCode=[int]$process.ExitCode
            StdOut=$outTask.GetAwaiter().GetResult()
            StdErr=$errTask.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}
function Invoke-Stage8BProcess {
    param([string] $Executable,[int] $TimeoutMilliseconds = 300000)
    $child = Invoke-Stage8BChildProcess -FileName $Executable -Arguments '' -Operation ("Stage8B executable " + $Executable) -TimeoutMilliseconds $TimeoutMilliseconds
    $text = [string]$child.StdOut
    if ($child.StdErr.Length -gt 0) {
        if ($text.Length -gt 0 -and -not $text.EndsWith([Environment]::NewLine,[StringComparison]::Ordinal)) {
            $text += [Environment]::NewLine
        }
        $text += [string]$child.StdErr
    }
    $text = $text.TrimEnd([char[]]@([char]13,[char]10))
    $lines = @()
    if ($text.Length -gt 0) { $lines = @($text -split '\r?\n') }
    return [pscustomobject]@{ExitCode=$child.ExitCode;Lines=$lines;Text=$text;StdOut=$child.StdOut;StdErr=$child.StdErr}
}
function Invoke-Stage8BVerifyIR {
    param([string] $IRPath,[string] $SentinelPath,[int] $TimeoutMilliseconds = 300000)
    $stdout = Join-Path $evidenceRoot 'verify-ir.stdout.txt'
    $stderr = Join-Path $evidenceRoot 'verify-ir.stderr.txt'
    $argv = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-VerifyIRJsonPath',$IRPath,'-Output',$SentinelPath)
    $arguments = (($argv | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' ')
    $powershellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $child = Invoke-Stage8BChildProcess -FileName $powershellPath -Arguments $arguments -Operation 'Stage0 IR verifier' -TimeoutMilliseconds $TimeoutMilliseconds
    [IO.File]::WriteAllText($stdout,[string]$child.StdOut,$encoding)
    [IO.File]::WriteAllText($stderr,[string]$child.StdErr,$encoding)
    return $child
}
function Invoke-Stage8BCompileIR {
    param([string] $IRPath,[string] $ExePath,[int] $TimeoutMilliseconds = 300000)
    $stdout = Join-Path $evidenceRoot 'compile-ir.stdout.txt'
    $stderr = Join-Path $evidenceRoot 'compile-ir.stderr.txt'
    $argv = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$compilerPath,'-CompileIRJsonPath',$IRPath,'-OutputExe',$ExePath)
    $arguments = (($argv | ForEach-Object { '"' + ([string]$_).Replace('"','\"') + '"' }) -join ' ')
    $powershellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $child = Invoke-Stage8BChildProcess -FileName $powershellPath -Arguments $arguments -Operation 'Stage0 IR compiler' -TimeoutMilliseconds $TimeoutMilliseconds
    [IO.File]::WriteAllText($stdout,[string]$child.StdOut,$encoding)
    [IO.File]::WriteAllText($stderr,[string]$child.StdErr,$encoding)
    return $child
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

    # Exercise the current supported entry-sequence lowering with distinct and
    # multi-statement fixtures. Each JSON is verified, recompiled, and executed
    # against an independently compiled Stage0 source reference.
    $positiveCases = @(
        [pscustomobject]@{Name='positive-01.sharnou';Source='print(7);'},
        [pscustomobject]@{Name='positive-02.sharnou';Source='print(42);'},
        [pscustomobject]@{Name='positive-03.sharnou';Source='print(7); print(8);'}
    )
    $positiveIndex = 0
    foreach ($case in $positiveCases) {
        $positiveIndex++
        $fixturePath = Join-Path $evidenceRoot ([string]$case.Name)
        [IO.File]::WriteAllText($fixturePath,[string]$case.Source,$encoding)
        $referenceExe = Join-Path $evidenceRoot ("Stage0-reference-{0:D2}.exe" -f $positiveIndex)
        & $compilerPath -Source $fixturePath -Output $referenceExe
        $referenceRun = Invoke-Stage8BProcess -Executable $referenceExe
        if ($referenceRun.ExitCode -ne 0) { throw ("Stage0 reference failed for " + $case.Name + ": " + $referenceRun.Text) }

        [IO.File]::WriteAllText($inputPath,[string]$case.Source,$encoding)
        $stage1Run = Invoke-Stage8BProcess -Executable $stage1Exe
        if ($stage1Run.ExitCode -ne 0) { throw ("Stage1MiddleEnd process failed for " + $case.Name + "; ExitCode=" + $stage1Run.ExitCode + "; Output=[" + $stage1Run.Text + "]") }
        $irText = $stage1Run.Text
        $stem = [IO.Path]::GetFileNameWithoutExtension([string]$case.Name)
        $rawOutputPath = Join-Path $evidenceRoot ($stem + '.stage1-stdout.txt')
        [IO.File]::WriteAllText($rawOutputPath,$irText,$encoding)
        if (-not (Test-Stage8BStrictJsonText -Text $irText)) { throw ("Stage1 emitted invalid JSON string escaping/control characters for " + $case.Name + "; RawOutput=" + $rawOutputPath) }
        try { $irModule = $irText | ConvertFrom-Json } catch { throw ("Stage1MiddleEnd did not emit valid SharnouIR.v2 JSON for " + $case.Name + ". ParserError=[" + $_.Exception.Message + "] RawOutput=" + $rawOutputPath + " Output=[" + $irText + "]") }
        if ([string]$irModule.IRKind -cne 'ModuleIR' -or [string]$irModule.Schema -cne 'SharnouIR.v2') { throw ("Stage1 emitted the wrong IR module kind/schema for " + $case.Name) }
        $entryFunction = @($irModule.Functions | Where-Object { [string]$_.Name -ceq '__entry' })
        if ($entryFunction.Count -ne 1) { throw ("Stage1 IR must contain exactly one __entry function for " + $case.Name) }
        $blocks = @($entryFunction[0].BasicBlocks)
        if ($blocks.Count -ne 2 -or [string]$blocks[0].Label -cne 'entry' -or [string]$blocks[1].Label -cne 'epilogue') { throw ("Stage1 IR has an unexpected CFG shape for " + $case.Name) }
        if ([string]$blocks[0].Terminator.Op -cne 'Br' -or [string]$blocks[0].Terminator.Target -cne 'epilogue' -or [string]$blocks[1].Terminator.Op -cne 'Ret') { throw ("Stage1 IR terminators are invalid for " + $case.Name) }
        $instructions = @($blocks[0].Instructions)
        $consts = @($instructions | Where-Object { [string]$_.Op -ceq 'Const' })
        $prints = @($instructions | Where-Object { [string]$_.Op -ceq 'Print' })
        if ($consts.Count -ne $prints.Count -or $prints.Count -ne $entryFunction[0].RegisterSlots.Count) { throw ("Stage1 IR register definition/use inventory is inconsistent for " + $case.Name) }
        $defined = @($consts | ForEach-Object { [string]$_.Result })
        if (@($defined | Select-Object -Unique).Count -ne $defined.Count) { throw ("Stage1 IR has duplicate virtual-register definitions for " + $case.Name) }
        $irPath = Join-Path $evidenceRoot ($stem + '.ir.json')
        [IO.File]::WriteAllText($irPath,$irText,$encoding)
        Record-Stage8B -Name ("Stage1 Sema accepts " + $case.Name + " and emits SharnouIR.v2 JSON") -Pass $true

        $verifySentinel = Join-Path $evidenceRoot ($stem + '.verify-only-must-not-exist.exe')
        & $compilerPath -VerifyIRJsonPath $irPath -Output $verifySentinel
        if (Test-Path -LiteralPath $verifySentinel) { throw ("VerifyIRJsonPath emitted an executable for " + $case.Name) }
        Record-Stage8B -Name ("Stage0 VerifyIRJsonPath validates " + $case.Name) -Pass $true

        $irExe = Join-Path $evidenceRoot ($stem + '.ir.exe')
        $compile = Invoke-Stage8BCompileIR -IRPath $irPath -ExePath $irExe
        if ($compile.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $irExe -PathType Leaf)) {
            throw ("Stage0 CompileIRJsonPath failed for " + $case.Name + ". stdout=[" + $compile.StdOut + "] stderr=[" + $compile.StdErr + "]")
        }
        $irRun = Invoke-Stage8BProcess -Executable $irExe
        if ($irRun.ExitCode -ne 0) { throw ("IR-compiled executable failed for " + $case.Name + ": " + $irRun.Text) }
        if (($irRun.Lines -join '|') -ne ($referenceRun.Lines -join '|')) { throw ("Stage0 source/IR runtime mismatch for " + $case.Name + ". Source=[" + $referenceRun.Text + "] IR=[" + $irRun.Text + "]") }
        Record-Stage8B -Name ("CompileIRJsonPath runtime matches Stage0 source for " + $case.Name) -Pass $true
        $script:PositiveEvidence.Add([pscustomobject]@{Fixture=$case.Name;IR=($stem+'.ir.json');Stage1MiddleEndSHA256=(Get-FileHash -LiteralPath $stage1Exe -Algorithm SHA256).Hash;IRExeSHA256=(Get-FileHash -LiteralPath $irExe -Algorithm SHA256).Hash;ExpectedOutput=($referenceRun.Lines -join '|');ExitCode=$irRun.ExitCode})
    }

    # Full Stage 8B-2 source-to-IR execution fixtures.
    $fullCoverageCases = @(
        [pscustomobject]@{
            Name='full-01-control-flow-calls.sharnou'
            Source=@'
fn twice(value: Integer): Integer { return value * 2; }
let total: Integer = 0;
let i: Integer = 0;
while (i < 6) {
    i = i + 1;
    if (i == 2) { continue; }
    if (i == 5) { break; }
    let shouldAdd: Boolean = (i < 4 && true) || false;
    if (shouldAdd) { total = total + twice(i); } else { total = total - 1; }
}
print(total);
'@
            RequiredFunctions=@('__entry','twice')
            RequiredOps=@('Alloca','Param','Load','Store','Add','Subtract','Multiply','Compare','Phi','CallDirect','Print')
            RequiredTerminators=@('CondBr','Br','Ret')
        },
        [pscustomobject]@{
            Name='full-02-struct-pointer.sharnou'
            Source=@'
struct Counter { value: Integer; }
fn increment(value: Integer): Integer { return value + 1; }
let counter: Counter = Counter { value: 3 };
let pointer: Ptr<Counter> = &counter;
pointer->value = increment(pointer->value);
print(counter.value);
'@
            RequiredFunctions=@('__entry','increment')
            RequiredOps=@('Alloca','Param','Store','Load','FieldAddr','NullCheck','Add','CallDirect','Print')
            RequiredTerminators=@()
        },
        [pscustomobject]@{
            Name='full-03-arrays-slices-strings.sharnou'
            Source=@'
let explicitWide: Int64 = 1 as Int64;
let explicitUnsigned: UInt32 = 2 as UInt32;
print(explicitWide);
print(explicitUnsigned);
let values: Int64[] = new Int64[4];
values[0] = 11 as Int64;
values[1] = 22 as Int64;
values[2] = 33 as Int64;
values[3] = 44 as Int64;
let window: Slice<Int64> = values[1..3];
print(len(window));
print(window[0]);
print("slice-ok");
'@
            RequiredFunctions=@('__entry')
            RequiredOps=@('ArrayAlloc','BoundsCheck','IndexAddr','Load','Store','SliceMake','Len','Const','Print')
            RequiredTerminators=@()
        }
    )
    $fullIndex = 0
    foreach ($case in $fullCoverageCases) {
        $fullIndex++
        $fixturePath = Join-Path $evidenceRoot ([string]$case.Name)
        [IO.File]::WriteAllText($fixturePath,[string]$case.Source,$encoding)
        $stem = [IO.Path]::GetFileNameWithoutExtension([string]$case.Name)
        $referenceExe = Join-Path $evidenceRoot ($stem + '.stage0.exe')
        & $compilerPath -Source $fixturePath -Output $referenceExe
        if (-not (Test-Path -LiteralPath $referenceExe -PathType Leaf)) { throw ("Stage0 reference PE missing for " + $case.Name) }
        & $peVerifierPath -Path $referenceExe
        $referenceRun = Invoke-Stage8BProcess -Executable $referenceExe
        if ($referenceRun.ExitCode -ne 0) { throw ("Stage0 reference failed for " + $case.Name + ": " + $referenceRun.Text) }

        [IO.File]::WriteAllText($inputPath,[string]$case.Source,$encoding)
        $stage1Run = Invoke-Stage8BProcess -Executable $stage1Exe
        if ($stage1Run.ExitCode -ne 0) { throw ("Stage1MiddleEnd failed for " + $case.Name + ": " + $stage1Run.Text) }
        $irText = $stage1Run.Text
        $rawOutputPath = Join-Path $evidenceRoot ($stem + '.stage1-stdout.txt')
        [IO.File]::WriteAllText($rawOutputPath,$irText,$encoding)
        if (-not (Test-Stage8BStrictJsonText -Text $irText)) { throw ("Stage1 emitted invalid JSON escaping for " + $case.Name + "; RawOutput=" + $rawOutputPath) }
        try { $irModule = $irText | ConvertFrom-Json } catch { throw ("Stage1 IR is not strict JSON for " + $case.Name + "; RawOutput=" + $rawOutputPath + ": " + $_.Exception.Message) }
        if ([string]$irModule.IRKind -cne 'ModuleIR' -or [string]$irModule.Schema -cne 'SharnouIR.v2') { throw ("Wrong ModuleIR schema for " + $case.Name) }
        $functions = @($irModule.Functions)
        $functionNames = @($functions | ForEach-Object { [string]$_.Name })
        foreach ($expectedFunction in $case.RequiredFunctions) {
            if ($functionNames -cnotcontains [string]$expectedFunction) { throw ("Missing expected function " + $expectedFunction + " in " + $case.Name) }
        }
        $allBlocks = @($functions | ForEach-Object { $_.BasicBlocks })
        $allInstructions = @($allBlocks | ForEach-Object { $_.Instructions })
        $opNames = @($allInstructions | ForEach-Object { [string]$_.Op })
        foreach ($requiredOp in $case.RequiredOps) {
            if ($opNames -cnotcontains [string]$requiredOp) { throw ("Missing required IR opcode " + $requiredOp + " in " + $case.Name + ". Actual=[" + ($opNames -join ',') + "]") }
        }
        $terminatorOps = @($allBlocks | ForEach-Object { [string]$_.Terminator.Op } | Select-Object -Unique)
        foreach ($requiredTerminator in @($case.RequiredTerminators)) {
            if ($terminatorOps -cnotcontains [string]$requiredTerminator) {
                throw ("Missing required IR block terminator " + $requiredTerminator + " in " + $case.Name + ". Actual=[" + ($terminatorOps -join ',') + "]")
            }
        }
        if (@($allBlocks | Where-Object { $null -eq $_.Terminator -or [string]$_.Terminator.Op -notin @('Br','CondBr','Ret') }).Count -ne 0) {
            throw ("IR contains a block without a supported terminator in " + $case.Name)
        }
        $irPath = Join-Path $evidenceRoot ($stem + '.ir.json')
        [IO.File]::WriteAllText($irPath,$irText,$encoding)
        Record-Stage8B -Name ("Stage1 lowers complete fixture to SharnouIR.v2: " + $case.Name) -Pass $true

        $verifySentinel = Join-Path $evidenceRoot ($stem + '.verify-only.exe')
        $verify = Invoke-Stage8BVerifyIR -IRPath $irPath -SentinelPath $verifySentinel
        if ($verify.ExitCode -ne 0 -or (Test-Path -LiteralPath $verifySentinel)) {
            throw ("Stage0 VerifyIRJsonPath rejected " + $case.Name + ". stdout=[" + $verify.StdOut + "] stderr=[" + $verify.StdErr + "]")
        }
        Record-Stage8B -Name ("Stage0 validates complete ModuleIR: " + $case.Name) -Pass $true

        $irExe = Join-Path $evidenceRoot ($stem + '.ir.exe')
        $compile = Invoke-Stage8BCompileIR -IRPath $irPath -ExePath $irExe
        if ($compile.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $irExe -PathType Leaf)) {
            throw ("CompileIRJsonPath failed for " + $case.Name + ". stdout=[" + $compile.StdOut + "] stderr=[" + $compile.StdErr + "]")
        }
        & $peVerifierPath -Path $irExe
        $irRun = Invoke-Stage8BProcess -Executable $irExe
        if ($irRun.ExitCode -ne $referenceRun.ExitCode -or ($irRun.Lines -join '|') -cne ($referenceRun.Lines -join '|')) {
            throw ("Stage0 source/IR stdout or exit mismatch for " + $case.Name + ". SourceExit=" + $referenceRun.ExitCode + " Source=[" + $referenceRun.Text + "] IRExit=" + $irRun.ExitCode + " IR=[" + $irRun.Text + "]")
        }
        Record-Stage8B -Name ("CompileIRJsonPath PE stdout/exit matches Stage0: " + $case.Name) -Pass $true

        # Mutate a real module by assigning one SSA result to two instructions.
        # The Stage0 verifier must reject it and must not create an executable.
        $mutated = $irText | ConvertFrom-Json
        $resultInstructions = @($mutated.Functions | ForEach-Object { $_.BasicBlocks | ForEach-Object { $_.Instructions } } | Where-Object { $null -ne $_.Result })
        if ($resultInstructions.Count -lt 2) { throw ("Not enough SSA definitions for verifier mutation test in " + $case.Name) }
        $resultInstructions[1].Result = $resultInstructions[0].Result
        $badPath = Join-Path $evidenceRoot ($stem + '.duplicate-ssa.ir.json')
        [IO.File]::WriteAllText($badPath,($mutated | ConvertTo-Json -Depth 100),$encoding)
        $badExe = Join-Path $evidenceRoot ($stem + '.duplicate-ssa.must-not-exist.exe')
        $badVerify = Invoke-Stage8BVerifyIR -IRPath $badPath -SentinelPath $badExe
        if ($badVerify.ExitCode -eq 0 -or (Test-Path -LiteralPath $badExe)) {
            throw ("Stage0 verifier accepted duplicate SSA definition for " + $case.Name)
        }
        Record-Stage8B -Name ("Stage0 verifier rejects duplicate SSA definitions: " + $case.Name) -Pass $true

        if ($case.Name -like 'full-02-*' -or $case.Name -like 'full-03-*') {
            $guardName = if ($case.Name -like 'full-02-*') { 'NullCheck' } else { 'BoundsCheck' }
            $guardModule = $irText | ConvertFrom-Json
            $guardRemoved = $false
            foreach ($function in @($guardModule.Functions)) {
                foreach ($block in @($function.BasicBlocks)) {
                    $priorCount = @($block.Instructions).Count
                    if (-not $guardRemoved -and $priorCount -gt 0) {
                        $kept = @($block.Instructions | Where-Object { if (-not $guardRemoved -and [string]$_.Op -ceq $guardName) { $guardRemoved=$true; $false } else { $true } })
                        $block.Instructions = $kept
                    }
                }
            }
            if (-not $guardRemoved) { throw ("Required " + $guardName + " was not emitted in " + $case.Name) }
            $badGuardPath = Join-Path $evidenceRoot ($stem + '.missing-' + $guardName + '.ir.json')
            [IO.File]::WriteAllText($badGuardPath,($guardModule | ConvertTo-Json -Depth 100),$encoding)
            $badGuardExe = Join-Path $evidenceRoot ($stem + '.missing-' + $guardName + '.must-not-exist.exe')
            $badGuardVerify = Invoke-Stage8BVerifyIR -IRPath $badGuardPath -SentinelPath $badGuardExe
            if ($badGuardVerify.ExitCode -eq 0 -or (Test-Path -LiteralPath $badGuardExe)) {
                throw ("Stage0 verifier accepted a missing " + $guardName + " in " + $case.Name)
            }
            Record-Stage8B -Name ("Stage0 verifier rejects missing " + $guardName + ": " + $case.Name) -Pass $true
        }

        $script:PositiveEvidence.Add([pscustomobject]@{
            Fixture=$case.Name;IR=($stem+'.ir.json')
            FunctionNames=$functionNames;OpcodeNames=$opNames
            Stage1MiddleEndSHA256=(Get-FileHash -LiteralPath $stage1Exe -Algorithm SHA256).Hash
            IRExeSHA256=(Get-FileHash -LiteralPath $irExe -Algorithm SHA256).Hash
            ExpectedOutput=($referenceRun.Lines -join '|');ExitCode=$irRun.ExitCode
        })
    }

    # Invalid programs must be rejected by the self-hosted semantic pass before any IR is printed.
    $negativeCases = @(
        [pscustomobject]@{Name='unresolved identifier';Source='print(missing);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='non-Boolean branch condition';Source='if (1) { print(2); }';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='incompatible declared type';Source='let value: Boolean = 2; print(value);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='implicit Integer-to-Int64 initializer conversion';Source='let value: Int64 = 1; print(value);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='wrong function arity';Source='fn one(value: Integer): Integer { return value; } print(one());';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='mutation while pointer borrow is live';Source='let value: Integer = 1; let borrow: Ptr<Integer> = &value; value = 2; print(*borrow);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='borrowed local escapes function';Source='fn leak(): Ptr<Integer> { let value: Integer = 1; return &value; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='use after moving owned array';Source='let owner: Integer[] = new Integer[2]; let moved: Integer[] = owner; print(len(owner));';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='duplicate struct field';Source='struct Bad { value: Integer; value: UInt8; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='unknown struct field type';Source='struct Bad { value: Missing; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='duplicate function name';Source='fn one(): Integer { return 1; } fn one(): Integer { return 2; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='wrong function argument type';Source='fn one(value: Integer): Integer { return value; } print(one(true));';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='wrong function return type';Source='fn one(): Boolean { return 1; } print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='null cannot initialize a scalar';Source='let value: Integer = null; print(1);';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='len requires a slice array or string';Source='print(len(3));';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='move state must agree across both if branches';Source='let owner: Integer[] = new Integer[2]; if (true) { let moved: Integer[] = owner; } else { print(1); } print(len(owner));';ExpectedCode='REJECT_SEMA'},
        [pscustomobject]@{Name='loop body cannot conditionally move an outer owner';Source='let owner: Integer[] = new Integer[2]; while (false) { let moved: Integer[] = owner; } print(len(owner));';ExpectedCode='REJECT_SEMA'}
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
