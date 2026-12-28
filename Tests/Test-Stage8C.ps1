[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$stage1Source = Join-Path $repoRoot 'Compiler\SharnouStage1.sharnou'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage8CEvidence'
$encoding = [Text.UTF8Encoding]::new($false)
$script:Passed = 0
$script:Failed = 0
$script:Positive = [Collections.Generic.List[object]]::new()
$script:Negative = [Collections.Generic.List[object]]::new()
$script:RuntimeGuards = [Collections.Generic.List[object]]::new()

function Record-Stage8C {
    param([string] $Name,[bool] $Pass,[string] $Detail = '')
    if ($Pass) { $script:Passed++; Write-Host ("PASS: " + $Name) -ForegroundColor Green }
    else { $script:Failed++; Write-Host ("FAIL: " + $Name + " - " + $Detail) -ForegroundColor Red }
}
function Quote-Stage8CArgument {
    param([string] $Value)
    return '"' + $Value.Replace('`','``').Replace('"','\"') + '"'
}
function Invoke-Stage8CProcess {
    param([string] $Executable,[string[]] $Arguments = @())
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Executable
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-Stage8CArgument -Value ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    if (-not $process.Start()) { throw ("Unable to start process: " + $Executable) }
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $timedOut = -not $process.WaitForExit(60000)
    if ($timedOut) {
        try { $process.Kill($true) } catch { try { $process.Kill() } catch {} }
        $process.WaitForExit()
    }
    return [pscustomobject]@{
        ExitCode=$(if ($timedOut) { -2 } else { [int]$process.ExitCode })
        TimedOut=[bool]$timedOut
        StdOut=$outTask.GetAwaiter().GetResult()
        StdErr=$errTask.GetAwaiter().GetResult()
    }
}
function Invoke-Stage8CStage0Compile {
    param([string] $Source,[string] $Output)
    & $compilerPath -Source $Source -Output $Output
    if (-not (Test-Path -LiteralPath $Output -PathType Leaf)) {
        throw ("Stage0 did not emit expected PE: " + $Output)
    }
}
if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force

try {
    if (-not (Test-Path -LiteralPath $stage1Source -PathType Leaf)) { throw 'Compiler/SharnouStage1.sharnou is missing.' }
    $lexerSourceText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\Lexer.sharnou') -Raw
    $parserSourceText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\Parser.sharnou') -Raw
    $semaSourceText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\Sema.sharnou') -Raw
    $irBuilderSource = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\IrBuilderFull.sharnou') -Raw
    $irVerifierSource = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\IrVerifierFull.sharnou') -Raw
    $codegenSource = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\CodeGenX64.sharnou') -Raw
    $peLinkerSource = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\PeLinker.sharnou') -Raw
    $stage1SourceText = Get-Content -LiteralPath $stage1Source -Raw
    $stage0SourceText = Get-Content -LiteralPath (Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1') -Raw
    if ($codegenSource -notmatch 'fn Stage8CX64EmitInstruction\(source: Slice<Byte>, nodes: Slice<Int64>, workspace: Slice<Int64>, code: Slice<Byte>, cursor: Ptr<Integer>, data: Slice<Byte>, dataLength: Ptr<Integer>, fixups: Slice<Int64>, fixupCount: Ptr<Integer>, labels: Slice<Int64>, registerContext: Slice<Int64>, instructionIndex: Integer, frameSize: Integer, program: Integer\)' -or
        $codegenSource -notmatch 'Stage8CX64EmitInstruction\(source,nodes,workspace,code,codeLength,data,dataLength,fixups,fixupCount,labels,registerContext,insStart\+ii,frameSize,root\)' -or
        $codegenSource -notmatch 'let registerContextStorage: Int64\[\]=new Int64\[3072\]' -or
        $codegenSource -notmatch 'let regSlots: Slice<Int64> =registerContext\[0\.\.1024\]' -or
        $codegenSource -notmatch 'let regOps: Slice<Int64> =registerContext\[1024\.\.2048\]' -or
        $codegenSource -notmatch 'let regTypes: Slice<Int64> =registerContext\[2048\.\.3072\]' -or
        $codegenSource -notmatch 'if\(op==18\)\{\s*// A NullCheck operand can be either a loaded pointer value or a\s*// virtual register that directly denotes a stack-local address\s*// \(for example, the base of a local struct field\)\. LoadValue rejects\s*// the latter; LoadValueOrAddress emits LEA for it before TEST\.\s*if\(!Stage8CX64EmitLoadValueOrAddress\(code,cursor,a,registerContext,frameSize\)' -or
        $codegenSource -notmatch 'if\(op==23\)\{[\s\S]*?let elementType: Integer=Stage8BFullElementType\(typeCode\);[\s\S]*?Stage8BSemaTypeWidth\(source,nodes,program,elementType,0,&widthErrorNode,&widthErrorCode\)' -or
        $codegenSource -match 'fn [^\r\n]*(regSlots|regOps|regTypes): Slice<Int64>' -or
        $codegenSource -notmatch 'fn Stage8CX64EmitCopyDescriptorArgument\(code: Slice<Byte>, cursor: Ptr<Integer>, slot: Integer, frameSize: Integer\)' -or
        $codegenSource -notmatch 'Stage8CX64EmitCopyDescriptorArgument\(code,cursor,slot,frameSize\)' -or
        $codegenSource -notmatch 'Stage8CX64EmitStoreRax\(code,cursor,96,frameSize\)' -or
        $codegenSource -match 'Stage8CX64EmitStoreEax\(code,cursor,96,frameSize\)' -or
        $codegenSource -notmatch 'Stage8CX64PutByte\(code,cursor,72\)\s*\|\|\s*!Stage8CX64PutByte\(code,cursor,61\)\s*\|\|\s*!Stage8CX64PutI32\(code,cursor,1048576\)' -or
        $codegenSource -notmatch 'fn Stage8CX64IsDescriptorType\(typeCode: Integer\): Boolean' -or
        $irBuilderSource -notmatch 'fn Stage8BFullPointeeType\(pointerType: Integer\): Integer' -or
        $stage1SourceText -notmatch 'Stage8BFullLowerProgramToWorkspace' -or
        $semaSourceText -notmatch 'fn Stage8BSemaPointeeType\(pointerType: Integer\): Integer' -or
        $semaSourceText -notmatch 'fn Stage8BSemaPointerTo\(typeCode: Integer\): Integer' -or
        $irBuilderSource -notmatch 'Stage8BFullPointeeType\(addressType\)' -or
        $irBuilderSource -match 'Stage8BFullEmitUnary\(workspace,fnIndex,4,pt-10000,node,pointer\)' -or
        $irBuilderSource -match 'Stage8BFullRetypeNullConstant\(workspace,fnIndex,valueReg,addressType-10000,valueNode\)' -or
        $semaSourceText -notmatch 'if \(a == 0\) \{ return Stage8BSemaIsPointerType\(b\); \}' -or
        $semaSourceText -notmatch 't >= 100000 && t < 1000000' -or
        $codegenSource -notmatch 'if\(Stage8CX64IsDescriptorType\(typeCode\)\)\{[\s\S]*?Stage8CX64EmitLoadRdx\(code,cursor,localSlot\+8,frameSize\)[\s\S]*?Stage8CX64EmitStorePair\(code,cursor,resultSlot,frameSize\)' -or
        $codegenSource -notmatch 'if\(Stage8CX64IsDescriptorType\(valueType\)\)\{[\s\S]*?Stage8CX64EmitLoadPair\(code,cursor,b,registerContext,frameSize\)' -or
        $stage0SourceText -notmatch 'function Emit-IRFatValueAddressRax' -or
        $stage0SourceText -notmatch 'Emit-IRFatValueAddressRax -Value \$arg' -or
        $irBuilderSource -notmatch 'fn Stage8BFullRetypeNullConstant\(' -or
        $irBuilderSource -notmatch 'Stage8BFullRetypeNullConstant\(workspace,fnIndex,valueReg,localType,valueNode\)' -or
        $irBuilderSource -notmatch 'Stage8BFullRetypeNullConstant\(workspace,fnIndex,valueReg,pointeeType,valueNode\)' -or
        $irBuilderSource -notmatch 'Stage8BFullRetypeNullConstant\(workspace,fnIndex,argReg,expected,argNode\)' -or
        $irBuilderSource -match 'valueReg=Stage8BFullEmitConst\(workspace,fnIndex,localType,valueNode,0 as Int64\)' -or
        $irBuilderSource -match 'argReg=Stage8BFullEmitConst\(workspace,fnIndex,expected,argNode,0 as Int64\)' -or
        $irBuilderSource -match 'valueReg=Stage8BFullEmitConst\(workspace,fnIndex,addressType-10000,valueNode,0 as Int64\)' -or
        $lexerSourceText -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $parserSourceText -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $semaSourceText -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $irBuilderSource -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $irVerifierSource -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $codegenSource -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $peLinkerSource -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $stage1SourceText -match 'DBG_|TRACE_|\bprint\s*\(' -or
        $codegenSource -match '100000\+insStart\+ii' -or $irVerifierSource -notmatch 'let isNullPointerConstant: Boolean=Stage8BFullVerifyTypePointer\(typeCode\) && instructions\[ins\+8\]==0 as Int64;' -or $codegenSource -notmatch 'let metaA: Integer=0;\s*if\(op!=1 \|\| typeCode==2\)\{metaA=ins\[x\+8\] as Integer;\}') {
        throw 'Stage 8C-1 Win64 fat-argument forwarding/trace-hygiene invariant failed.'
    }
    Record-Stage8C -Name 'Verified bounded register-context forwarding for Win64 fat arguments and clean trace hygiene' -Pass $true
    Record-Stage8C -Name 'NullCheck emits both loaded pointer values and stack-local address registers' -Pass $true
    Record-Stage8C -Name 'SliceMake derives element width from its result slice type' -Pass $true
    Record-Stage8C -Name 'IR verifier accepts only zero-valued typed null pointer constants' -Pass $true
    Record-Stage8C -Name 'No print-based debug or diagnostic traces remain in Stage1 compiler sources' -Pass $true
    $stage1Exe = Join-Path $evidenceRoot 'Stage1Compiler.exe'
    Invoke-Stage8CStage0Compile -Source $stage1Source -Output $stage1Exe
    Record-Stage8C -Name 'Compile native Stage1Compiler.exe from Sharnou source using Stage0' -Pass $true
    & $peVerifierPath -Path $stage1Exe
    Record-Stage8C -Name 'Verify Stage1Compiler.exe AMD64 PE32+ imports, sections and unwind metadata' -Pass $true
    $stage1Hash = (Get-FileHash -LiteralPath $stage1Exe -Algorithm SHA256).Hash

    $positiveCases = @(
        [pscustomobject]@{
            Name='full-01-control-flow-calls'
            Source=@'
fn twice(value: Integer): Integer { return value * 2; }
fn sumFive(a: Integer, b: Integer, c: Integer, d: Integer, e: Integer): Integer { return a + b + c + d + e; }
fn narrowRoundTrip(value: Int8): Int8 { return value + (1 as Int8); }
let narrowArgument: Int8 = 127 as Int8;
let narrowResult: Int8 = narrowRoundTrip(narrowArgument);
let total: Integer = 0;
let i: Integer = 0;
while (i < 6) {
    i = i + 1;
    if (i == 2) { continue; }
    if (i == 5) { break; }
    let shouldAdd: Boolean = (i < 4 && true) || false;
    if (shouldAdd) { total = total + twice(i); } else { total = total - 1; }
}
let source: Int32 = 255 as Int32;
let wrapped: Int8 = source as trunc Int8;
let extended: Int16 = wrapped as Int16;
let signed: Int8 = -(1 as Int8);
let unsigned: UInt8 = 255 as UInt8;
let signedLess: Boolean = signed < (0 as Int8);
let unsignedGreater: Boolean = unsigned > (1 as UInt8);
let signedDividend: Int32 = -(9 as Int32);
let signedQuotient: Int32 = signedDividend / (2 as Int32);
let unsignedQuotient: UInt32 = (9 as UInt32) / (2 as UInt32);
let max8: UInt8 = 255 as UInt8;
let max16: UInt16 = 65535 as UInt16;
let max32: UInt32 = 4294967295 as UInt32;
let unsignedHigh: UInt64 = (4294967295 as UInt64) * (4294967295 as UInt64);
let unsignedHighGreater: Boolean = unsignedHigh > (1 as UInt64);
let unsignedHighQuotient: UInt64 = unsignedHigh / (3 as UInt64);
let narrowSigned: Int8 = (127 as Int8) + (1 as Int8);
let narrowUnsigned: UInt8 = (255 as UInt8) + (1 as UInt8);
let narrowNegative: Int8 = -(1 as Int8);
print(total);
print(sumFive(1, 2, 3, 4, 5));
print(extended);
print(narrowSigned);
print(narrowUnsigned);
print(narrowNegative);
print(narrowResult);
print(signedLess);
print(unsignedGreater);
print(signedQuotient);
print(unsignedQuotient);
print(max8);
print(max16);
print(max32);
print(unsignedHighGreater);
print(unsignedHighQuotient);
'@
        },
        [pscustomobject]@{
            Name='full-02-struct-pointer'
            Source=@'
struct Counter { value: Int64; extra: Int64; }
fn makeCounter(value: Int64): Counter {
    let result: Counter = Counter { value: value, extra: value + (1 as Int64) };
    return result;
}
fn increment(value: Int64): Int64 { return value + (1 as Int64); }
let counter: Counter = makeCounter(3 as Int64);
let pointer: Ptr<Counter> = &counter;
pointer->value = increment(pointer->value);
print(counter.value);
print(counter.extra);
let small: Int32 = 41 as Int32;
let smallPointer: Ptr<Int32> = &small;
*smallPointer = 42 as Int32;
print(*smallPointer);
'@
        },
        [pscustomobject]@{
            Name='full-03-arrays-slices-strings'
            Source=@'
fn sliceLength(value: Slice<Int64>): Integer {
    return len(value);
}
fn sumSixSlices(a: Slice<Int64>, b: Slice<Int64>, c: Slice<Int64>, d: Slice<Int64>, e: Slice<Int64>, f: Slice<Int64>): Integer {
    // Forward every parameter through another call. This checks both the
    // fifth/sixth stack-passed descriptors and Param-result pair preservation.
    return sliceLength(a) + sliceLength(b) + sliceLength(c) + sliceLength(d) + sliceLength(e) + sliceLength(f);
}
fn makeWindow(): Slice<Int64> {
    let values: Int64[] = new Int64[4];
    values[0] = 11 as Int64;
    values[1] = 22 as Int64;
    values[2] = 33 as Int64;
    values[3] = 44 as Int64;
    return values[1..3];
}
let window: Slice<Int64> = makeWindow();
print(sumSixSlices(window, window, window, window, window, window));
print(len(window));
print(window[0]);
let bytes: Byte[] = new Byte[3];
bytes[0] = 65 as Byte;
bytes[1] = 66 as Byte;
bytes[2] = 67 as Byte;
print(bytes[1]);
let text: String = "slice-ok";
print(text[0]);
print("slice-ok");
'@
        }
    )
    foreach ($case in $positiveCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $referenceExe = Join-Path $evidenceRoot ($case.Name + '.stage0.exe')
        $stage1ExePath = Join-Path $evidenceRoot ($case.Name + '.stage1.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        Invoke-Stage8CStage0Compile -Source $sourcePath -Output $referenceExe
        & $peVerifierPath -Path $referenceExe
        $referenceRun = Invoke-Stage8CProcess -Executable $referenceExe
        if ($referenceRun.TimedOut -or $referenceRun.ExitCode -ne 0 -or $referenceRun.StdErr.Length -ne 0) { throw ("Stage0 reference did not exit cleanly for " + $case.Name + ": stderr=[" + $referenceRun.StdErr + "]") }

        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$stage1ExePath)
        [IO.File]::WriteAllText((Join-Path $evidenceRoot ($case.Name + '.stage1-compile.stdout.txt')),[string]$compileRun.StdOut,$encoding)
        [IO.File]::WriteAllText((Join-Path $evidenceRoot ($case.Name + '.stage1-compile.stderr.txt')),[string]$compileRun.StdErr,$encoding)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $stage1ExePath -PathType Leaf)) {
            throw ("Stage1 compiler failed for " + $case.Name + "; TimedOut=" + $compileRun.TimedOut + "; Exit=" + $compileRun.ExitCode + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        $stage1CompileMessage = ([string]$compileRun.StdOut).TrimEnd([char[]]@([char]13,[char]10))
        if ($compileRun.StdErr.Length -ne 0 -or $stage1CompileMessage -cne 'Stage1: PE32+ executable written.' -or
            $compileRun.StdOut -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut -or $stage1Run.StdErr.Length -ne 0) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist) -or
            $run.StdErr.Length -ne 0 -or $run.StdOut -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        $guardCompileMessage = ([string]$compileRun.StdOut).TrimEnd([char[]]@([char]13,[char]10))
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf) -or
            $compileRun.StdErr.Length -ne 0 -or $guardCompileMessage -cne 'Stage1: PE32+ executable written.' -or
            $compileRun.StdOut -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21 -or $guardRun.StdOut.Length -ne 0 -or $guardRun.StdErr.Length -ne 0) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
 -or
            $compileRun.StdErr -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 did not produce its sole success message on stdout with empty stderr for " + $case.Name +
                "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 compiler did not reject cleanly without stderr/debug output for " + $case.Name + "; Exit=" + $run.ExitCode +
                "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
 -or
            $compileRun.StdErr -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 did not produce its sole success message on stdout with empty stderr for " + $case.Name +
                "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 failed to emit a clean guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
 -or
            $compileRun.StdErr -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 did not produce its sole success message on stdout with empty stderr for " + $case.Name +
                "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 compiler did not reject cleanly without stderr/debug output for " + $case.Name + "; Exit=" + $run.ExitCode +
                "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
 -or
            $compileRun.StdErr -match 'DBG_|TRACE_|(?m)^\s*(?:900|910)\d{3}\s*
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
) {
            throw ("Stage1 did not produce its sole success message on stdout with empty stderr for " + $case.Name +
                "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $stage1ExePath
        $stage1Run = Invoke-Stage8CProcess -Executable $stage1ExePath
        if ($stage1Run.TimedOut -or $stage1Run.ExitCode -ne $referenceRun.ExitCode -or $stage1Run.StdOut -cne $referenceRun.StdOut) {
            throw ("Stage1/native runtime mismatch for " + $case.Name + ". Stage0Exit=" + $referenceRun.ExitCode + " Stage0=[" + $referenceRun.StdOut + "] Stage1Exit=" + $stage1Run.ExitCode + " Stage1=[" + $stage1Run.StdOut + "]")
        }
        Record-Stage8C -Name ("Self-hosted codegen/PE runtime matches Stage0: " + $case.Name) -Pass $true
        $script:Positive.Add([pscustomobject]@{
            Fixture=$case.Name
            Stage0ExeSHA256=(Get-FileHash -LiteralPath $referenceExe -Algorithm SHA256).Hash
            Stage1ExeSHA256=(Get-FileHash -LiteralPath $stage1ExePath -Algorithm SHA256).Hash
            ExpectedStdOut=$referenceRun.StdOut
            ExitCode=$stage1Run.ExitCode
        })
    }

    $negativeCases = @(
        [pscustomobject]@{Name='lexical-invalid-byte';Source='let value: Integer = 1; @';Expected='lexical'},
        [pscustomobject]@{Name='syntax-missing-expression';Source='let value: Integer = ;';Expected='syntax'},
        [pscustomobject]@{Name='semantic-type-mismatch';Source='let value: Integer = "not-an-integer";';Expected='semantic'},
        [pscustomobject]@{Name='borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';Expected='borrow'}
    )
    foreach ($case in $negativeCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $mustNotExist = Join-Path $evidenceRoot ($case.Name + '.must-not-exist.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        if (Test-Path -LiteralPath $mustNotExist) { Remove-Item -LiteralPath $mustNotExist -Force }
        $run = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$mustNotExist)
        if ($run.TimedOut -or $run.ExitCode -eq 0 -or (Test-Path -LiteralPath $mustNotExist)) {
            throw ("Stage1 compiler returned success or created an output while rejecting " + $case.Name + "; Exit=" + $run.ExitCode + "; outputExists=" + (Test-Path -LiteralPath $mustNotExist) + "; stdout=[" + $run.StdOut + "]; stderr=[" + $run.StdErr + "]")
        }
        Record-Stage8C -Name ("Fail-closed Stage1 " + $case.Expected + " rejection: " + $case.Name) -Pass $true
        $script:Negative.Add([pscustomobject]@{Name=$case.Name;Category=$case.Expected;ExitCode=$run.ExitCode;OutputCreated=$false})
    }

    $guardCases = @(
        [pscustomobject]@{Name='runtime-null-check';Source='let pointer: Ptr<Integer> = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-null-assignment-check';Source='let value: Integer = 1; let pointer: Ptr<Integer> = &value; pointer = null; print(*pointer);'},
        [pscustomobject]@{Name='runtime-nested-pointer-dereference-check';Source='let outer: Ptr<Ptr<Integer>> = null; print(**outer);'},
        [pscustomobject]@{Name='runtime-null-call-argument-check';Source='fn dereference(value: Ptr<Integer>): Integer { return *value; } print(dereference(null));'},
        [pscustomobject]@{Name='runtime-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[3]);'},
        [pscustomobject]@{Name='runtime-negative-bounds-check';Source='let values: Int64[] = new Int64[2]; print(values[-1]);'},
        [pscustomobject]@{Name='runtime-array-size-overflow';Source='let values: Int64[] = new Int64[4294967297 as Int64]; print(len(values));'}
    )
    foreach ($case in $guardCases) {
        $sourcePath = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $exePath = Join-Path $evidenceRoot ($case.Name + '.exe')
        [IO.File]::WriteAllText($sourcePath,[string]$case.Source,$encoding)
        $compileRun = Invoke-Stage8CProcess -Executable $stage1Exe -Arguments @($sourcePath,$exePath)
        if ($compileRun.TimedOut -or $compileRun.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
            throw ("Stage1 failed to emit a guarded runtime fixture for " + $case.Name + "; stdout=[" + $compileRun.StdOut + "]; stderr=[" + $compileRun.StdErr + "]")
        }
        & $peVerifierPath -Path $exePath
        $guardRun = Invoke-Stage8CProcess -Executable $exePath
        if ($guardRun.TimedOut -or $guardRun.ExitCode -ne 21) {
            throw ("Runtime guard did not terminate safely with classified exit code 21 for " + $case.Name + "; Exit=" + $guardRun.ExitCode + "; stdout=[" + $guardRun.StdOut + "]")
        }
        Record-Stage8C -Name ("Native runtime guard terminates safely: " + $case.Name) -Pass $true
        $script:RuntimeGuards.Add([pscustomobject]@{Name=$case.Name;ExitCode=$guardRun.ExitCode;PEVerified=$true;ExeSHA256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash})
    }
} catch {
    Record-Stage8C -Name 'Stage 8C-1 end-to-end qualification' -Pass $false -Detail $_.Exception.Message
    throw
}

$manifest = [pscustomobject]@{
    Schema='Sharnou.Stage8C1.SelfHostingCodeGenPE.Evidence.v1'
    Result=$(if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' })
    Passed=$script:Passed
    Failed=$script:Failed
    Total=($script:Passed+$script:Failed)
    Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
    Stage1Compiler=[pscustomobject]@{Source='Compiler/SharnouStage1.sharnou';Executable='Stage1Compiler.exe';SHA256=$stage1Hash}
    Positive=@($script:Positive)
    Negative=@($script:Negative)
    RuntimeGuards=@($script:RuntimeGuards)
}
$manifestPath = Join-Path $evidenceRoot 'stage8c1-selfhost-codegen-pe-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 24),$encoding)
Write-Host ("Stage 8C-1 self-hosting x64 codegen/PE tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if ($script:Failed -ne 0) { throw 'Stage 8C-1 self-hosting codegen/PE qualification failed.' }
Write-Host 'Stage 8C-1 self-hosted x64 backend and PE32+ linker: PASS' -ForegroundColor Green
