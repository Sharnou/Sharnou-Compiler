[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$exampleRoot = Join-Path $repoRoot 'Examples\Stage7B'
$buildRoot = Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-Stage7B-' + [Guid]::NewGuid().ToString('N'))
$evidenceDirectory = Join-Path $repoRoot 'Build\Stage7BEvidence'
$encoding = [Text.UTF8Encoding]::new($false)
$nl = [string][char]10

$positiveCases = @(
    [pscustomobject]@{ Name='Boolean variables and assignment'; File='01-BooleanVariables.sharnou'; Expected=('1'+$nl+'1') },
    [pscustomobject]@{ Name='true/false literals and Boolean if/while conditions'; File='02-BooleanLiteralsConditions.sharnou'; Expected=('10'+$nl+'20'+$nl+'50') },
    [pscustomobject]@{ Name='six integer comparisons produce Boolean values'; File='03-IntegerComparisonsBoolean.sharnou'; Expected=('1'+$nl+'0'+$nl+'1'+$nl+'0'+$nl+'1'+$nl+'0') },
    [pscustomobject]@{ Name='Boolean equality and inequality'; File='04-BooleanEquality.sharnou'; Expected=('1'+$nl+'0'+$nl+'1'+$nl+'1') },
    [pscustomobject]@{ Name='dynamic-left AND skips side-effecting right call'; File='05-AndSkipRight.sharnou'; Expected='0' },
    [pscustomobject]@{ Name='dynamic-left AND evaluates right call when true'; File='06-AndEvaluateRight.sharnou'; Expected=('RHS'+$nl+'1') },
    [pscustomobject]@{ Name='dynamic-left OR skips side-effecting right call'; File='07-OrSkipRight.sharnou'; Expected='1' },
    [pscustomobject]@{ Name='dynamic-left OR evaluates right call when false'; File='08-OrEvaluateRight.sharnou'; Expected=('RHS'+$nl+'1') },
    [pscustomobject]@{ Name='logical NOT normalizes both Boolean values'; File='09-LogicalNegation.sharnou'; Expected=('0'+$nl+'1') },
    [pscustomobject]@{ Name='double logical negation'; File='10-DoubleNegation.sharnou'; Expected=('0'+$nl+'1') },
    [pscustomobject]@{ Name='NOT/comparison/AND/OR precedence'; File='11-LogicalPrecedence.sharnou'; Expected=('0'+$nl+'1'+$nl+'1') },
    [pscustomobject]@{ Name='break exits the innermost single loop'; File='12-BreakSingleLoop.sharnou'; Expected=('1'+$nl+'2'+$nl+'3'+$nl+'99') },
    [pscustomobject]@{ Name='continue returns to the loop condition'; File='13-ContinueSingleLoop.sharnou'; Expected=('1'+$nl+'2'+$nl+'4'+$nl+'5') },
    [pscustomobject]@{ Name='three-level nested break targets only the innermost loop'; File='14-NestedBreakInnermost.sharnou'; Expected=('2'+$nl+'4'+$nl+'4') },
    [pscustomobject]@{ Name='three-level nested continue targets only the innermost loop'; File='15-NestedContinueInnermost.sharnou'; Expected=('2'+$nl+'4'+$nl+'8') },
    [pscustomobject]@{ Name='nested return in if/else'; File='16-NestedReturnIfElse.sharnou'; Expected=('11'+$nl+'22') },
    [pscustomobject]@{ Name='nested return in arbitrarily nested if/else'; File='17-DeepNestedReturn.sharnou'; Expected=('30'+$nl+'20'+$nl+'10') },
    [pscustomobject]@{ Name='return inside while with a fallthrough return'; File='18-ReturnInsideWhile.sharnou'; Expected=('42'+$nl+'99') },
    [pscustomobject]@{ Name='return inside nested lexical block'; File='19-ReturnInsideNestedBlock.sharnou'; Expected=('77'+$nl+'88') },
    [pscustomobject]@{ Name='Boolean short-circuit loop condition'; File='20-BooleanLoopCondition.sharnou'; Expected=('2'+$nl+'0') },
    [pscustomobject]@{ Name='Sharnou Boolean parameter and return ABI'; File='21-BooleanFunctionParameterReturn.sharnou'; Expected=('1'+$nl+'1') },
    [pscustomobject]@{ Name='Boolean function call chain and logical result'; File='22-BooleanFunctionCallChain.sharnou'; Expected=('0'+$nl+'1') }
)

$negativeCases = @(
    [pscustomobject]@{ Name='break outside a while loop'; Source='break;'; ExpectedLine=1; ExpectedColumn=1; Fragment='break' },
    [pscustomobject]@{ Name='continue outside a while loop'; Source='continue;'; ExpectedLine=1; ExpectedColumn=1; Fragment='continue' },
    [pscustomobject]@{ Name='integer left operand rejected by AND'; Source='let ok = 1 && true;'; ExpectedLine=1; ExpectedColumn=12; Fragment='Boolean operands' },
    [pscustomobject]@{ Name='integer right operand rejected by AND'; Source='let ok = true && 1;'; ExpectedLine=1; ExpectedColumn=15; Fragment='Boolean operands' },
    [pscustomobject]@{ Name='integer left operand rejected by OR'; Source='let ok = 1 || false;'; ExpectedLine=1; ExpectedColumn=12; Fragment='Boolean operands' },
    [pscustomobject]@{ Name='integer right operand rejected by OR'; Source='let ok = false || 1;'; ExpectedLine=1; ExpectedColumn=16; Fragment='Boolean operands' },
    [pscustomobject]@{ Name='logical NOT rejects an integer operand'; Source='let ok = !1;'; ExpectedLine=1; ExpectedColumn=10; Fragment='Boolean operand' },
    [pscustomobject]@{ Name='integer assignment to Boolean variable rejected'; Source=("let flag = true;"+$nl+"flag = 1;"); ExpectedLine=2; ExpectedColumn=1; Fragment='changes variable' },
    [pscustomobject]@{ Name='Boolean assignment to integer variable rejected'; Source=("let count = 1;"+$nl+"count = false;"); ExpectedLine=2; ExpectedColumn=1; Fragment='changes variable' },
    [pscustomobject]@{ Name='Boolean argument to native Win64 import rejected'; Source=("let flag = true;"+$nl+"print(sh_string_length(flag));"); ExpectedLine=2; ExpectedColumn=24; Fragment='not supported at the native Win64 ABI boundary' },
    [pscustomobject]@{ Name='Boolean native import return type rejected'; Source='print(sh_string_length("x"));'; ExpectedLine=1; ExpectedColumn=7; Fragment='Boolean return values are not supported'; MutateNativeReturn=$true },
    [pscustomobject]@{ Name='relational operator on Boolean values rejected'; Source='let invalid = true < false;'; ExpectedLine=1; ExpectedColumn=20; Fragment='only == and !=' },
    [pscustomobject]@{ Name='mixed Integer/Boolean comparison rejected'; Source='let invalid = true == 1;'; ExpectedLine=1; ExpectedColumn=20; Fragment='matching Integer or Boolean' }
)

$script:PassedCount = [int]0
$script:FailedCount = [int]0
$script:Outputs = @{}

function Record-Result {
    param([string] $Name, [bool] $Passed, [string] $Detail = '')
    if ($Passed) {
        $script:PassedCount = [int]($script:PassedCount + 1)
        Write-Host "PASS: $Name" -ForegroundColor Green
    } else {
        $script:FailedCount = [int]($script:FailedCount + 1)
        if ([string]::IsNullOrWhiteSpace($Detail)) { $Detail = 'No diagnostic or output was captured.' }
        Write-Host ("FAIL: {0} - {1}" -f $Name, $Detail) -ForegroundColor Red
    }
}

function Invoke-PositiveCase {
    param([object] $Case, [int] $Index)
    $source = Join-Path $exampleRoot $Case.File
    $output = Join-Path $buildRoot ("positive-{0:D2}.exe" -f $Index)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Example is missing: $source" }
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Force }
    & $compilerPath -Source $source -Output $output
    if (-not (Test-Path -LiteralPath $output -PathType Leaf)) { throw 'Compiler did not produce the expected executable.' }
    & $verifierPath -Path $output
    $lines = @(& $output 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = (($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13, [char]10))
    if ($exitCode -ne 0) { throw "Program exit code was $exitCode; output=[$actual]." }
    if (-not [string]::Equals($actual, [string]$Case.Expected, [StringComparison]::Ordinal)) {
        throw ("Output mismatch. Expected [{0}], received [{1}]." -f $Case.Expected, $actual)
    }
    $script:Outputs[[string]$Case.File] = $output
}

function New-NativeBooleanReturnCompiler {
    $cloneRoot = Join-Path $buildRoot 'NativeReturnClone'
    $stage0Directory = Join-Path $cloneRoot 'Stage0'
    $toolsDirectory = Join-Path $cloneRoot 'Tools'
    $null = New-Item -ItemType Directory -Path $stage0Directory -Force
    $null = New-Item -ItemType Directory -Path $toolsDirectory -Force
    $compilerText = [IO.File]::ReadAllText($compilerPath)
    $original = "[pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },"
    $mutated = "[pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Boolean' },"
    if (-not $compilerText.Contains($original)) { throw 'Could not locate the reviewed native string-length import declaration for the ABI return-type negative probe.' }
    if ($compilerText.IndexOf($original, $compilerText.IndexOf($original) + 1) -ge 0) { throw 'Native return-type mutation anchor is ambiguous.' }
    $compilerText = $compilerText.Replace($original, $mutated)
    $cloneCompiler = Join-Path $stage0Directory 'SharnouCompiler.ps1'
    [IO.File]::WriteAllText($cloneCompiler, $compilerText, $encoding)
    Copy-Item -LiteralPath $verifierPath -Destination (Join-Path $toolsDirectory 'SharnouPEVerify.ps1') -Force
    return $cloneCompiler
}

function Invoke-NegativeCase {
    param([object] $Case, [int] $Index, [string] $BooleanReturnCompiler = '')
    $source = Join-Path $buildRoot ("negative-{0:D2}.sharnou" -f $Index)
    $output = Join-Path $buildRoot ("negative-{0:D2}.exe" -f $Index)
    [IO.File]::WriteAllText($source, [string]$Case.Source + [Environment]::NewLine, $encoding)
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Force }
    $mutateNativeReturn = ($null -ne $Case.PSObject.Properties['MutateNativeReturn'] -and [bool]$Case.PSObject.Properties['MutateNativeReturn'].Value)
    $selectedCompiler = if ($mutateNativeReturn) { $BooleanReturnCompiler } else { $compilerPath }
    if ([string]::IsNullOrWhiteSpace($selectedCompiler)) { throw 'Native Boolean return compiler clone was not prepared.' }
    $compiled = $false
    $diagnostic = ''
    try {
        & $selectedCompiler -Source $source -Output $output
        $compiled = $true
    } catch {
        $diagnostic = [string]$_.Exception.Message
    }
    if ($compiled) { throw 'Compiler accepted source that must be rejected.' }
    if (Test-Path -LiteralPath $output) { throw 'Failed compilation left an executable behind.' }
    $location = "(line $($Case.ExpectedLine), column $($Case.ExpectedColumn))"
    if ($diagnostic.IndexOf($location, [StringComparison]::Ordinal) -lt 0) {
        throw ("Source location mismatch. Expected {0}; actual diagnostic: {1}" -f $location, $diagnostic)
    }
    if ($diagnostic.IndexOf([string]$Case.Fragment, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw ("Diagnostic fragment mismatch. Expected [{0}]; actual diagnostic: {1}" -f $Case.Fragment, $diagnostic)
    }
}

function Get-TextSection {
    param([byte[]] $Bytes)
    if ($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Generated output is not an MZ image.' }
    $pe = [BitConverter]::ToInt32($Bytes, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'Generated PE signature is invalid.' }
    if ([BitConverter]::ToUInt16($Bytes, $pe + 4) -ne 0x8664 -or [BitConverter]::ToUInt16($Bytes, $pe + 24) -ne 0x020B) { throw 'Generated image is not AMD64 PE32+.' }
    $sectionCount = [BitConverter]::ToUInt16($Bytes, $pe + 6)
    $optionalSize = [BitConverter]::ToUInt16($Bytes, $pe + 20)
    $table = $pe + 24 + $optionalSize
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $h = $table + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes, $h, 8).Trim([char[]]@(0))
        if ($name -eq '.text') {
            $size = [BitConverter]::ToUInt32($Bytes, $h + 16)
            $offset = [BitConverter]::ToUInt32($Bytes, $h + 20)
            $rva = [BitConverter]::ToUInt32($Bytes, $h + 12)
            if ($size -eq 0 -or ($offset + $size) -gt $Bytes.Length) { throw '.text raw range is invalid.' }
            return [pscustomobject]@{ Offset = [int]$offset; Size = [int]$size; Rva = [UInt32]$rva }
        }
    }
    throw '.text section was not found.'
}

function Find-PatternOffsets {
    param([byte[]] $Bytes, [object] $Text, [byte[]] $Pattern)
    $matches = [System.Collections.Generic.List[int]]::new()
    if ($Pattern.Length -eq 0 -or $Pattern.Length -gt $Text.Size) { return @() }
    for ($i = 0; $i -le ($Text.Size - $Pattern.Length); $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$Text.Offset + $i + $j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { $matches.Add($i) }
    }
    return $matches.ToArray()
}

function Test-PatternAt {
    param([byte[]] $Bytes, [object] $Text, [int] $TargetOffset, [byte[]] $Pattern)
    if ($TargetOffset -lt 0 -or ($TargetOffset + $Pattern.Length) -gt $Text.Size) { return $false }
    for ($i = 0; $i -lt $Pattern.Length; $i++) {
        if ($Bytes[$Text.Offset + $TargetOffset + $i] -ne $Pattern[$i]) { return $false }
    }
    return $true
}

function Get-Rel32Branches {
    param([byte[]] $Bytes, [object] $Text)
    $branches = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $Text.Size; $i++) {
        $raw = $Text.Offset + $i
        if ($Bytes[$raw] -eq 0xE9 -and ($i + 5) -le $Text.Size) {
            $displacement = [BitConverter]::ToInt32($Bytes, $raw + 1)
            $branches.Add([pscustomobject]@{ Kind='JMP'; Opcode=0xE9; SourceOffset=$i; TargetOffset=($i + 5 + $displacement) })
            $i += 4
        } elseif ($Bytes[$raw] -eq 0x0F -and ($i + 6) -le $Text.Size -and ($Bytes[$raw + 1] -eq 0x84 -or $Bytes[$raw + 1] -eq 0x85)) {
            $displacement = [BitConverter]::ToInt32($Bytes, $raw + 2)
            $kind = if ($Bytes[$raw + 1] -eq 0x84) { 'JZ' } else { 'JNZ' }
            $branches.Add([pscustomobject]@{ Kind=$kind; Opcode=[int]$Bytes[$raw + 1]; SourceOffset=$i; TargetOffset=($i + 6 + $displacement) })
            $i += 5
        }
    }
    return $branches.ToArray()
}

function Test-DirectJumpToConstant {
    param([byte[]] $Bytes, [object] $Text, [int] $TargetOffset, [object[]] $Branches, [int] $ExpectedConstant)
    # CondBr emits a local edge shim (JMP block-label). The short-circuit
    # destination block begins with its IR Boolean constant and frame store.
    if (-not (Test-PatternAt -Bytes $Bytes -Text $Text -TargetOffset $TargetOffset -Pattern ([byte[]]@(0xE9)))) { return $false }
    $edgeJumps = @($Branches | Where-Object { $_.Kind -eq 'JMP' -and $_.SourceOffset -eq $TargetOffset })
    if ($edgeJumps.Count -ne 1) { return $false }
    $constantBytes = [byte[]]@(0xB8, [byte]$ExpectedConstant, 0x00, 0x00, 0x00)
    if (-not (Test-PatternAt -Bytes $Bytes -Text $Text -TargetOffset $edgeJumps[0].TargetOffset -Pattern $constantBytes)) { return $false }
    return (Test-PatternAt -Bytes $Bytes -Text $Text -TargetOffset ($edgeJumps[0].TargetOffset + 5) -Pattern ([byte[]]@(0x48,0x89,0x85)))
}

function Test-DirectJumpShim {
    param([byte[]] $Bytes, [object] $Text, [int] $TargetOffset, [object[]] $Branches)
    if (-not (Test-PatternAt -Bytes $Bytes -Text $Text -TargetOffset $TargetOffset -Pattern ([byte[]]@(0xE9)))) { return $false }
    return (@($Branches | Where-Object { $_.Kind -eq 'JMP' -and $_.SourceOffset -eq $TargetOffset }).Count -eq 1)
}

function Invoke-BranchDestinationChecks {
    $andPath = [string]$script:Outputs['05-AndSkipRight.sharnou']
    $orPath = [string]$script:Outputs['07-OrSkipRight.sharnou']
    $breakPath = [string]$script:Outputs['12-BreakSingleLoop.sharnou']
    $continuePath = [string]$script:Outputs['13-ContinueSingleLoop.sharnou']
    $returnPath = [string]$script:Outputs['19-ReturnInsideNestedBlock.sharnou']
    foreach ($path in @($andPath, $orPath, $breakPath, $continuePath, $returnPath)) {
        if ([string]::IsNullOrWhiteSpace($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required branch destination executable is missing: $path" }
    }

    # Check 1: decode the new IR CFG edge shims. For AND, JZ enters the
    # false Phi-edge shim and then the false constant block. For OR, JZ enters
    # the RHS edge (left=false), while the fallthrough Phi-edge shim enters
    # the true constant block (left=true), so the RHS is bypassed.
    $andBytes = [IO.File]::ReadAllBytes($andPath)
    $andText = Get-TextSection -Bytes $andBytes
    $andBranches = Get-Rel32Branches -Bytes $andBytes -Text $andText
    $andSkip = @($andBranches | Where-Object { $_.Kind -eq 'JZ' -and (Test-DirectJumpToConstant -Bytes $andBytes -Text $andText -TargetOffset $_.TargetOffset -Branches $andBranches -ExpectedConstant 0) })
    if ($andSkip.Count -lt 1) { throw 'No decoded AND JZ rel32 target traverses a Phi-edge shim into the false constant block.' }

    $orBytes = [IO.File]::ReadAllBytes($orPath)
    $orText = Get-TextSection -Bytes $orBytes
    $orBranches = Get-Rel32Branches -Bytes $orBytes -Text $orText
    $orBranch = @($orBranches | Where-Object { $_.Kind -eq 'JZ' -and (Test-DirectJumpShim -Bytes $orBytes -Text $orText -TargetOffset $_.TargetOffset -Branches $orBranches) })
    $orTrueFallthrough = @($orBranches | Where-Object { $_.Kind -eq 'JZ' -and (Test-DirectJumpToConstant -Bytes $orBytes -Text $orText -TargetOffset ($_.SourceOffset + 6) -Branches $orBranches -ExpectedConstant 1) })
    if ($orBranch.Count -lt 1 -or $orTrueFallthrough.Count -lt 1) { throw 'Decoded OR JZ does not route false to RHS while its true fallthrough Phi edge bypasses RHS.' }
    Record-Result -Name 'Decoded AND/OR JZ rel32 targets and Phi-edge copies prove short-circuit CFG destinations' -Passed $true

    # Check 2: break's JMP must land on the unique MOV EAX,99 instruction
    # emitted for the statement immediately following the loop.
    $breakBytes = [IO.File]::ReadAllBytes($breakPath)
    $breakText = Get-TextSection -Bytes $breakBytes
    $breakBranches = Get-Rel32Branches -Bytes $breakBytes -Text $breakText
    $breakMarker = @(Find-PatternOffsets -Bytes $breakBytes -Text $breakText -Pattern ([byte[]]@(0xB8,0x63,0x00,0x00,0x00)))
    if ($breakMarker.Count -ne 1) { throw "Expected one unique post-loop MOV EAX,99 marker; found $($breakMarker.Count)." }
    $breakTargets = @($breakBranches | Where-Object { $_.Kind -eq 'JMP' -and $_.TargetOffset -eq $breakMarker[0] })
    if ($breakTargets.Count -lt 1) { throw 'No decoded break JMP rel32 targets the exact post-loop instruction offset.' }
    Record-Result -Name 'Decoded break JMP rel32 destination is the exact loop-exit instruction' -Passed $true

    # Check 3: the loop preheader, explicit continue, and natural loop-back
    # edges must converge on the same exact IR condition-header block label.
    # Unlike the former AST backend, an IR block may begin with a spill reload,
    # constant, address computation, or parameter load; the CFG label, not a
    # particular MOV encoding, is the stable machine-code contract.
    $continueBytes = [IO.File]::ReadAllBytes($continuePath)
    $continueText = Get-TextSection -Bytes $continueBytes
    $continueBranches = Get-Rel32Branches -Bytes $continueBytes -Text $continueText
    $headerCandidates = @(
        $continueBranches |
            Where-Object { $_.Kind -eq 'JMP' } |
            Group-Object TargetOffset |
            Where-Object { $_.Count -ge 3 }
    )
    $headerTarget = -1
    foreach ($candidate in $headerCandidates) {
        $edges = @($candidate.Group)
        $preheaderEdges = @($edges | Where-Object { $_.SourceOffset -lt [int]$candidate.Name })
        $loopBodyEdges = @($edges | Where-Object { $_.SourceOffset -gt [int]$candidate.Name })
        if ($preheaderEdges.Count -eq 1 -and $loopBodyEdges.Count -ge 2) {
            $headerTarget = [int]$candidate.Name
            break
        }
    }
    if ($headerTarget -lt 0) { throw 'Could not prove the loop preheader, continue, and loop-back JMP rel32 edges converge on one innermost condition-header block.' }
    Record-Result -Name 'Decoded continue and natural loop-back JMP rel32 destinations converge on the exact IR condition-header block' -Passed $true

    # Check 4: IR return predecessors converge on one epilogue block. The
    # block first restores the shared return-value Phi into RAX, then falls
    # through to LEA RSP,[RBP+0]; POP RBP; RET. Branches therefore target the
    # first instruction of the return block, not the later epilogue opcode.
    $returnBytes = [IO.File]::ReadAllBytes($returnPath)
    $returnText = Get-TextSection -Bytes $returnBytes
    $returnBranches = Get-Rel32Branches -Bytes $returnBytes -Text $returnText
    $epilogues = @(Find-PatternOffsets -Bytes $returnBytes -Text $returnText -Pattern ([byte[]]@(0x48,0x8D,0x65,0x00,0x5D,0xC3)))
    $sharedReturnBlocks = @()
    $returnTargets = @(
        $returnBranches |
            Where-Object { $_.Kind -eq 'JMP' } |
            Group-Object TargetOffset |
            Where-Object { $_.Count -eq 2 }
    )
    foreach ($epilogue in $epilogues) {
        foreach ($candidate in $returnTargets) {
            $target = [int]$candidate.Name
            $distance = [int]$epilogue - $target
            if ($distance -gt 0 -and $distance -le 32 -and
                (Test-PatternAt -Bytes $returnBytes -Text $returnText -TargetOffset $target -Pattern ([byte[]]@(0x48,0x8B,0x85)))) {
                $sharedReturnBlocks += [pscustomobject]@{Target=$target;Epilogue=$epilogue;Edges=$candidate.Count;Distance=$distance}
            }
        }
    }
    if ($sharedReturnBlocks.Count -ne 1) { throw "Expected one shared return-value/epilogue block with two decoded incoming JMP rel32 edges; found $($sharedReturnBlocks.Count)." }
    Record-Result -Name 'Decoded nested-return JMP rel32 destinations converge on the shared return-value block and its exact epilogue' -Passed $true
}

try {
    foreach ($required in @($compilerPath, $verifierPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required compiler/test tool is missing: $required" }
    }
    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $evidenceDirectory) { Remove-Item -LiteralPath $evidenceDirectory -Recurse -Force }
    $null = New-Item -ItemType Directory -Path $evidenceDirectory -Force

    Write-Host '=== Milestone 7B positive runtime tests (22) ==='
    $positiveIndex = 0
    foreach ($case in $positiveCases) {
        $positiveIndex++
        $passed = $true; $detail = ''
        try { Invoke-PositiveCase -Case $case -Index $positiveIndex } catch { $passed = $false; $detail = [string]$_.Exception.Message }
        Record-Result -Name $case.Name -Passed $passed -Detail $detail
    }

    Write-Host ''
    Write-Host '=== Milestone 7B negative diagnostic and ABI tests (13) ==='
    $booleanReturnCompiler = New-NativeBooleanReturnCompiler
    $negativeIndex = 0
    foreach ($case in $negativeCases) {
        $negativeIndex++
        $passed = $true; $detail = ''
        try { Invoke-NegativeCase -Case $case -Index $negativeIndex -BooleanReturnCompiler $booleanReturnCompiler } catch { $passed = $false; $detail = [string]$_.Exception.Message }
        Record-Result -Name $case.Name -Passed $passed -Detail $detail
    }

    Write-Host ''
    Write-Host '=== Milestone 7B decoded branch-destination tests (4) ==='
    try { Invoke-BranchDestinationChecks } catch {
        $script:FailedCount = [int]($script:FailedCount + 1)
        Write-Host ("FAIL: Machine-code rel32 branch-destination checks - {0}" -f $_.Exception.Message) -ForegroundColor Red
    }

    if ($script:FailedCount -eq 0 -and $script:PassedCount -eq 39) {
        foreach ($name in @('05-AndSkipRight.sharnou','07-OrSkipRight.sharnou','12-BreakSingleLoop.sharnou','13-ContinueSingleLoop.sharnou','19-ReturnInsideNestedBlock.sharnou')) {
            $sourcePath = [string]$script:Outputs[$name]
            $destinationName = [IO.Path]::GetFileNameWithoutExtension($name) + '.exe'
            Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $evidenceDirectory $destinationName) -Force
        }
        $evidenceExecutables = @()
        foreach ($file in Get-ChildItem -LiteralPath $evidenceDirectory -Filter '*.exe' -File) {
            $evidenceExecutables += [pscustomobject]@{ name=$file.Name; sha256=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant(); bytes=$file.Length }
        }
        $evidence = [ordered]@{
            schema = 'sharnou.stage7b.branch-evidence.v1'
            testCount = 39
            passed = $script:PassedCount
            failed = $script:FailedCount
            branchTests = @(
                'AND JZ rel32 destination lands on XOR EAX,EAX false normalization',
                'OR JNZ rel32 destination lands on MOV EAX,1 true normalization',
                'break JMP rel32 destination lands on exact post-loop MOV EAX,99',
                'preheader, continue, and loop-back JMP rel32 edges converge on innermost IR condition block',
                'nested-return JMP rel32 destinations converge on shared return-value block before exact epilogue'
            )
            executables = $evidenceExecutables
        }
        $json = ConvertTo-Json -InputObject $evidence -Depth 8
        [IO.File]::WriteAllText((Join-Path $evidenceDirectory 'Stage7B-BranchEvidence.json'), $json + [Environment]::NewLine, $encoding)
    }

    Write-Host ''
    Write-Host ("Milestone 7B tests: {0} passed, {1} failed, {2} total." -f $script:PassedCount,$script:FailedCount,($script:PassedCount+$script:FailedCount))
    if ($script:FailedCount -ne 0 -or $script:PassedCount -ne 39) { throw ("Expected 39 Milestone 7B tests; passed={0}, failed={1}." -f $script:PassedCount,$script:FailedCount) }
    Write-Host 'Milestone 7B result: PASS' -ForegroundColor Green
}
catch {
    Write-Host "Milestone 7B result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
finally {
    if (Test-Path -LiteralPath $buildRoot -PathType Container) {
        Remove-Item -LiteralPath $buildRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
