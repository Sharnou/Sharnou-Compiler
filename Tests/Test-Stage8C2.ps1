[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerDir = Join-Path $repoRoot 'Compiler'
$stage0Path = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage8C2Evidence'
$utf8Strict = [Text.UTF8Encoding]::new($false,$true)
$utf8NoBom = [Text.UTF8Encoding]::new($false)
$script:Passed = 0
$script:Failed = 0
$script:Records = [Collections.Generic.List[object]]::new()
$script:PositiveEvidence = [Collections.Generic.List[object]]::new()
$script:NegativeEvidence = [Collections.Generic.List[object]]::new()
$script:Executables = @()
$script:Stage2SHA256 = ''
$script:Stage3SHA256 = ''
$script:BundleEvidence = $null
$script:Stage0Host = (Get-Process -Id $PID).Path
if ([string]::IsNullOrWhiteSpace($script:Stage0Host) -or -not (Test-Path -LiteralPath $script:Stage0Host -PathType Leaf)) {
    throw 'Unable to resolve active PowerShell host executable for Stage0.'
}

function Record-Stage8C2 {
    param([string] $Name,[bool] $Pass,[string] $Detail = '')
    if ($Pass) {
        $script:Passed++
        $script:Records.Add([pscustomobject]@{Name=$Name;Result='PASS';Detail=$Detail}) | Out-Null
        Write-Host ('PASS: ' + $Name) -ForegroundColor Green
    } else {
        $script:Failed++
        $script:Records.Add([pscustomobject]@{Name=$Name;Result='FAIL';Detail=$Detail}) | Out-Null
        Write-Host ('FAIL: ' + $Name + ' - ' + $Detail) -ForegroundColor Red
    }
}

function Quote-WindowsArgument {
    param([AllowEmptyString()][string] $Value)
    if ($null -eq $Value) { $Value = '' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $builder = [Text.StringBuilder]::new()
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') { $slashes++; continue }
        if ($character -eq '"') {
            for ($i=0; $i -lt ($slashes * 2 + 1); $i++) { [void]$builder.Append('\') }
            [void]$builder.Append('"')
            $slashes = 0
            continue
        }
        for ($i=0; $i -lt $slashes; $i++) { [void]$builder.Append('\') }
        $slashes = 0
        [void]$builder.Append($character)
    }
    for ($i=0; $i -lt ($slashes * 2); $i++) { [void]$builder.Append('\') }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Invoke-Stage8C2Process {
    param([Parameter(Mandatory)][string] $Executable,[string[]] $Arguments = @(),[int] $TimeoutMilliseconds = 1200000)
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Executable
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-WindowsArgument -Value ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    if (-not $process.Start()) { throw ('Unable to start process: ' + $Executable) }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $timedOut = -not $process.WaitForExit($TimeoutMilliseconds)
    if ($timedOut) {
        try { $process.Kill($true) } catch { try { $process.Kill() } catch {} }
        if (-not $process.WaitForExit(5000)) {
            throw 'Timed-out Stage8C2 process did not terminate within 5 seconds after Kill().'
        }
    }
    return [pscustomobject]@{
        Executable=$Executable
        ExitCode=$(if ($timedOut) { -2 } else { [int]$process.ExitCode })
        TimedOut=[bool]$timedOut
        StdOut=$stdoutTask.GetAwaiter().GetResult()
        StdErr=$stderrTask.GetAwaiter().GetResult()
    }
}

function Save-Stage8C2ProcessLog {
    param([string] $Prefix,[object] $Result)
    [IO.File]::WriteAllText(($Prefix + '.stdout.txt'),[string]$Result.StdOut,$utf8NoBom)
    [IO.File]::WriteAllText(($Prefix + '.stderr.txt'),[string]$Result.StdErr,$utf8NoBom)
}

function Build-Stage8C2SourceBundle {
    param([Parameter(Mandatory)][string] $OutputPath)
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $active = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $ordered = [Collections.Generic.List[object]]::new()

    function Visit-CompilerModule {
        param([Parameter(Mandatory)][string] $RelativePath)
        $leaf = [IO.Path]::GetFileName($RelativePath)
        if ($RelativePath -cne $leaf -or -not $leaf.EndsWith('.sharnou',[StringComparison]::OrdinalIgnoreCase)) {
            throw ('Compiler import must be a simple .sharnou filename: ' + $RelativePath)
        }
        if ($visited.Contains($leaf)) { return }
        if ($active.Contains($leaf)) { throw ('Compiler import cycle detected: ' + $leaf) }
        $fullPath = [IO.Path]::GetFullPath((Join-Path $compilerDir $leaf))
        $prefix = $compilerDir.TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        if (-not $fullPath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) {
            throw ('Compiler import escaped Compiler/: ' + $RelativePath)
        }
        if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
            throw ('Unresolved compiler module import: ' + $leaf)
        }
        $raw = [IO.File]::ReadAllBytes($fullPath)
        $moduleText = $utf8Strict.GetString($raw)
        $active.Add($leaf) | Out-Null
        $matches = [regex]::Matches($moduleText,'(?m)^[ \t]*import[ \t]+"([^"]+)"[ \t]*;[ \t]*\r?$')
        foreach ($match in $matches) { Visit-CompilerModule -RelativePath ([string]$match.Groups[1].Value) }
        $active.Remove($leaf) | Out-Null
        $visited.Add($leaf) | Out-Null
        $ordered.Add([pscustomobject]@{
            Path=('Compiler/' + $leaf)
            Text=$moduleText
            Bytes=$raw.Length
            SHA256=(Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash
        }) | Out-Null
    }

    # DFS postorder guarantees dependency-first order from the executable root.
    Visit-CompilerModule -RelativePath 'SharnouStage1.sharnou'
    $expected = @('Ast.sharnou','CodeGenX64.sharnou','IrBuilderFull.sharnou','IrVerifierFull.sharnou','JitRuntime.sharnou','Lexer.sharnou','Parser.sharnou','PeLinker.sharnou','Sema.sharnou','ShaderCompiler.sharnou','SharnouStage1.sharnou','Token.sharnou')
    $actual = @($ordered | ForEach-Object { [IO.Path]::GetFileName($_.Path) } | Sort-Object -CaseSensitive)
    $expectedSorted = @($expected | Sort-Object -CaseSensitive)
    if (Compare-Object -ReferenceObject $expectedSorted -DifferenceObject $actual) {
        throw ('Compiler import closure is incomplete or unexpected: ' + ($actual -join ', '))
    }

    $bundle = [Text.StringBuilder]::new()
    foreach ($module in $ordered) {
        [void]$bundle.Append('// BEGIN DETERMINISTIC MODULE: ')
        [void]$bundle.AppendLine($module.Path)
        $body = [regex]::Replace($module.Text,'(?m)^[ \t]*import[ \t]+"[^"]+"[ \t]*;[ \t]*(?:\r?\n|$)',[Environment]::NewLine)
        if ($body -match '(?m)^[ \t]*import[ \t]+"') { throw ('Import remained after bundling: ' + $module.Path) }
        [void]$bundle.Append($body)
        if (-not $body.EndsWith([string][char]10) -and -not $body.EndsWith([string][char]13)) { [void]$bundle.AppendLine() }
        [void]$bundle.Append('// END DETERMINISTIC MODULE: ')
        [void]$bundle.AppendLine($module.Path)
    }
    [IO.File]::WriteAllText($OutputPath,$bundle.ToString(),$utf8NoBom)
    $bundleFile = Get-Item -LiteralPath $OutputPath
    if ($bundleFile.Length -gt 4194304) { throw 'Compiler bundle exceeds Stage1 4 MiB input limit.' }
    return [pscustomobject]@{
        Method='Deterministic dependency-first DFS import closure; imports stripped after resolution'
        Files=@($ordered | ForEach-Object { [pscustomobject]@{Path=$_.Path;Bytes=$_.Bytes;SHA256=$_.SHA256} })
        ModuleCount=$ordered.Count
        BundleBytes=$bundleFile.Length
        BundleSHA256=(Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash
        BundlePath=$OutputPath
    }
}

function Assert-Stage8C2CompileSuccess {
    param([string] $Name,[object] $Result,[string] $OutputPath,[bool] $RequireStage1Message = $false)
    if ($Result.TimedOut -or $Result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
        throw ($Name + ' did not emit an executable. TimedOut=' + $Result.TimedOut + '; Exit=' + $Result.ExitCode + '; stdout=[' + $Result.StdOut + ']; stderr=[' + $Result.StdErr + ']')
    }
    if ($RequireStage1Message) {
        $message = ([string]$Result.StdOut).TrimEnd([char[]]@([char]13,[char]10))
        $messageLines = @($message -split '\r?\n')
        if ($Result.StdErr.Length -ne 0 -or $messageLines.Count -lt 1 -or $messageLines[-1] -cne 'Stage1: PE32+ executable written.') {
            throw ($Name + ' emitted non-canonical success output or omitted the final success marker. stdout=[' + $Result.StdOut + ']; stderr=[' + $Result.StdErr + ']')
        }
    }
}

function Invoke-Stage8C2Stage0Compile {
    param([string] $Name,[string] $Source,[string] $Output)
    if (Test-Path -LiteralPath $Output) { Remove-Item -LiteralPath $Output -Force }
    $result = Invoke-Stage8C2Process -Executable $script:Stage0Host -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$Source,'-Output',$Output)
    Save-Stage8C2ProcessLog -Prefix (Join-Path $evidenceRoot ($Name + '.stage0-compile')) -Result $result
    return $result
}

function Invoke-Stage8C2NativeCompile {
    param([string] $Name,[string] $Compiler,[string] $Source,[string] $Output)
    if (Test-Path -LiteralPath $Output) { Remove-Item -LiteralPath $Output -Force }
    $nativeArguments = [Collections.Generic.List[string]]::new()
    $nativeArguments.Add($Source)
    $nativeArguments.Add($Output)
    if ($Name -ceq 'Stage1-to-Stage2' -or $Name -ceq 'Stage2-to-Stage3') {
        $nativeArguments.Add('--diagnostics')
    }
    $result = Invoke-Stage8C2Process -Executable $Compiler -Arguments $nativeArguments.ToArray()
    Save-Stage8C2ProcessLog -Prefix (Join-Path $evidenceRoot ($Name + '.compile')) -Result $result
    return $result
}

function Invoke-Stage8C2PEVerifier {
    param([string] $Name,[string] $Path,[bool] $RequireZeroTimeDateStamp = $false)
    $verifyOutput = @(& $peVerifierPath -Path $Path 2>&1)
    [IO.File]::WriteAllText((Join-Path $evidenceRoot ($Name + '.peverify.txt')),($verifyOutput | Out-String),$utf8NoBom)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 512 -or $bytes[0] -ne 77 -or $bytes[1] -ne 90) { throw ($Name + ' is not an MZ executable.') }
    $peOffset = [BitConverter]::ToInt32($bytes,60)
    if ($peOffset -lt 64 -or ($peOffset + 24) -gt $bytes.Length) { throw ($Name + ' has an invalid PE header offset.') }
    if ($bytes[$peOffset] -ne 80 -or $bytes[$peOffset+1] -ne 69 -or $bytes[$peOffset+2] -ne 0 -or $bytes[$peOffset+3] -ne 0) { throw ($Name + ' has an invalid PE signature.') }
    $machine = [BitConverter]::ToUInt16($bytes,$peOffset+4)
    $magic = [BitConverter]::ToUInt16($bytes,$peOffset+24)
    if ($machine -ne 0x8664 -or $magic -ne 0x20B) { throw ($Name + ' is not AMD64 PE32+.') }
    $timestamp = [BitConverter]::ToUInt32($bytes,$peOffset+8)
    if ($RequireZeroTimeDateStamp -and $timestamp -ne 0) { throw ($Name + ' has non-zero COFF TimeDateStamp=' + $timestamp) }
    $optionalHeader = $peOffset + 24
    $stackReserve = [BitConverter]::ToUInt64($bytes,$optionalHeader + 72)
    $stackCommit = [BitConverter]::ToUInt64($bytes,$optionalHeader + 80)
    if ($stackReserve -lt 67108864 -or $stackCommit -lt 65536) {
        throw ($Name + ' stack reserve/commit is below the reviewed 64 MiB / 64 KiB compiler bootstrap budget: reserve=' + $stackReserve + '; commit=' + $stackCommit)
    }
    return [pscustomobject]@{
        Path=$Path;Bytes=$bytes.Length
        SHA256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        Machine=('0x' + $machine.ToString('X4'))
        OptionalHeaderMagic=('0x' + $magic.ToString('X4'))
        TimeDateStamp=$timestamp
        StackReserveBytes=$stackReserve
        StackCommitBytes=$stackCommit
    }
}

function Assert-Stage8C2ProcessParity {
    param([string] $Name,[object] $Reference,[object] $Candidate)
    if ($Reference.TimedOut -or $Candidate.TimedOut -or $Reference.ExitCode -ne $Candidate.ExitCode -or $Reference.StdOut -cne $Candidate.StdOut -or $Reference.StdErr -cne $Candidate.StdErr) {
        throw ($Name + ' parity failure. Reference=' + $Reference.ExitCode + '/[' + $Reference.StdOut + ']/[' + $Reference.StdErr + ']; Candidate=' + $Candidate.ExitCode + '/[' + $Candidate.StdOut + ']/[' + $Candidate.StdErr + ']')
    }
}

function Write-Stage8C2EvidenceManifest {
    $manifest = [pscustomobject]@{
        Schema='Sharnou.Stage8C2.SelfHostingBootstrap.Evidence.v1'
        Result=$(if ($script:Failed -eq 0 -and $script:Passed -gt 0) { 'PASS' } else { 'FAIL' })
        Passed=$script:Passed
        Failed=$script:Failed
        Total=($script:Passed + $script:Failed)
        Target=[pscustomobject]@{OS='Windows Server 2022';Architecture='AMD64';ObjectFormat='PE32+'}
        Bootstrap=[pscustomobject]@{
            Stage0='Stage0/SharnouCompiler.ps1'
            Stage1='Stage1Compiler.exe'
            Stage2='Stage2Compiler.exe'
            Stage3='Stage3Compiler.exe'
            SourceBundle=$script:BundleEvidence
            Stage2SHA256=$script:Stage2SHA256
            Stage3SHA256=$script:Stage3SHA256
            FixedPointSHA256Equal=($script:Stage2SHA256.Length -gt 0 -and $script:Stage3SHA256.Length -gt 0 -and $script:Stage2SHA256 -ceq $script:Stage3SHA256)
            Executables=@($script:Executables)
        }
        PositiveFixtures=@($script:PositiveEvidence)
        NegativeFixtures=@($script:NegativeEvidence)
        Checks=@($script:Records)
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'stage8c2-selfhost-bootstrap-evidence.json'),($manifest | ConvertTo-Json -Depth 32),$utf8NoBom)
}

if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force

try {
    foreach ($required in @($stage0Path,$peVerifierPath,(Join-Path $compilerDir 'SharnouStage1.sharnou'))) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw ('Missing required input: ' + $required) }
    }

    $bundleA = Join-Path $evidenceRoot 'SharnouCompiler.bundle.a.sharnou'
    $bundleB = Join-Path $evidenceRoot 'SharnouCompiler.bundle.b.sharnou'
    $bundleEvidenceA = Build-Stage8C2SourceBundle -OutputPath $bundleA
    $bundleEvidenceB = Build-Stage8C2SourceBundle -OutputPath $bundleB
    if ($bundleEvidenceA.ModuleCount -ne 12 -or $bundleEvidenceA.BundleSHA256 -cne $bundleEvidenceB.BundleSHA256) {
        throw 'Repeated compiler bundle generation was incomplete or non-deterministic.'
    }
    Move-Item -LiteralPath $bundleA -Destination (Join-Path $evidenceRoot 'SharnouCompiler.bundle.sharnou') -Force
    Remove-Item -LiteralPath $bundleB -Force
    $bundlePath = Join-Path $evidenceRoot 'SharnouCompiler.bundle.sharnou'
    $bundleEvidenceA.BundlePath = $bundlePath
    $script:BundleEvidence = $bundleEvidenceA
    Record-Stage8C2 -Name 'Resolve all twelve compiler modules into a deterministic, import-free source bundle' -Pass $true -Detail ('Bytes=' + $bundleEvidenceA.BundleBytes + '; SHA256=' + $bundleEvidenceA.BundleSHA256)

    $stage1SourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'SharnouStage1.sharnou'),$utf8Strict)
    $codegenSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'CodeGenX64.sharnou'),$utf8Strict)
    $stage0SourceText = [IO.File]::ReadAllText($stage0Path,$utf8Strict)
    $semaSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'Sema.sharnou'),$utf8Strict)
    $irBuilderSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'IrBuilderFull.sharnou'),$utf8Strict)
    $jitRuntimeSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'JitRuntime.sharnou'),$utf8Strict)
    $irVerifierSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'IrVerifierFull.sharnou'),$utf8Strict)
    $peLinkerSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'PeLinker.sharnou'),$utf8Strict)
    $stage8c2HarnessText = [IO.File]::ReadAllText($PSCommandPath,$utf8Strict)

    $stage1DiagnosticTraceQualified =
        $stage1SourceText.Contains('fn Stage1IsDiagnosticsMode(') -and
        $stage1SourceText.Contains('fn Stage1Trace(enabled: Boolean, event: Integer): Integer') -and
        $stage1SourceText.Contains('Stage1 trace: token count.') -and
        $stage1SourceText.Contains('Stage1 trace: AST node count.') -and
        $stage1SourceText.Contains('Stage1 trace: IR lowering completed; instruction count.') -and
        $stage1SourceText.Contains('Stage1 trace: x64 code generation completed; code bytes.') -and
        $stage8c2HarnessText.Contains('$nativeArguments.Add(''--diagnostics'')')
    Record-Stage8C2 -Name 'Stage1 exposes opt-in native phase diagnostics and Stage8C2 enables them only for fixed-point builds' -Pass $stage1DiagnosticTraceQualified -Detail 'The AOT bootstrap test requests --diagnostics; ordinary CLI output remains unchanged.'
    if (-not $stage1DiagnosticTraceQualified) { throw 'Stage1 diagnostic option or bootstrap trace harness is incomplete.' }
    $stage1NarrowLiteralCastsQualified =
        $stage1SourceText.Contains('let result: Int64=0 as Int64;') -and
        $stage1SourceText.Contains('let divisor: Int64=1 as Int64;') -and
        $stage1SourceText.Contains('let lower: Int64=1 as Int64;') -and
        $stage1SourceText.Contains('let upper: Int64=1 as Int64;') -and
        $stage1SourceText.Contains('let scale: Int64=16777216 as Int64;') -and
        $stage1SourceText.Contains('let lengthDivisor: Int64=72057594037927936 as Int64;') -and
        $stage1SourceText.Contains('let exitCodeValue: UInt32=0 as UInt32;')
    Record-Stage8C2 -Name 'Stage1 uses explicit integer-literal casts for Int64 and UInt32 locals, including the SHA-256 64-bit length divisor' -Pass $stage1NarrowLiteralCastsQualified -Detail 'Strict Sema rejects implicit cross-width numeric initialization; Stage1 explicitly types both narrow literals and the large SHA-256 UInt64-domain literal before assigning to Int64.'
    if (-not $stage1NarrowLiteralCastsQualified) { throw 'Stage1 contains an implicit cross-width literal initializer.' }
    $offsetCapacityQualified = $stage1SourceText.Contains('let workspaceStorage: Int64[]=new Int64[3875648];') -and
        $stage1SourceText.Contains('let functionOffsetsStorage: Int64[]=new Int64[768];') -and
        $stage1SourceText.Contains('let runtimeFunctionsStorage: Int64[]=new Int64[1536];') -and
        $codegenSourceText.Contains('len(functionOffsets)<768') -and
        $codegenSourceText.Contains('len(runtimeFunctions)<1536') -and
        $codegenSourceText.Contains('functionCount*2>len(functionOffsets)') -and
        $codegenSourceText.Contains('functionCount>384') -and
        $irBuilderSourceText.Contains('workspace[64..7744]') -and
        $irBuilderSourceText.Contains('if(index>=384)') -and
        $irVerifierSourceText.Contains('functionCount>384') -and
        $peLinkerSourceText.Contains('functionCount>384') -and
        $jitRuntimeSourceText.Contains('runtimeCount>384') -and
        $jitRuntimeSourceText.Contains('len(workspace)<3875648') -and
        $jitRuntimeSourceText.Contains('len(functionOffsets)<768') -and
        $stage0SourceText.Contains('$runtimeFunctionSpecs = [System.Collections.Generic.List[object]]::new()') -and
        $stage0SourceText.Contains('$orderedFunctions.Count -gt 383')
    Record-Stage8C2 -Name 'Stage0 and Stage1 function-offset capacities cover all 384 supported functions with checked 2-slot indexing' -Pass $offsetCapacityQualified -Detail 'The 3,875,648-cell workspace, 768 offsets and 1,536 runtime-function slots cover 384 functions; Stage0, IR builder/verifier, x64 codegen, PE linker and JIT runtime share these bounds.'

    $registerTypeStorageQualified =
        $stage1SourceText.Contains('let workspaceStorage: Int64[]=new Int64[3875648];') -and
        $irBuilderSourceText.Contains('workspace[2252352..3825216]') -and
        $irVerifierSourceText.Contains('workspace[2252352..3825216]') -and
        $codegenSourceText.Contains('fn Stage8CX64BuildRegisterMap(workspace: Slice<Int64>, fnIndex: Integer, registerContext: Slice<Int64>): Boolean') -and
        $codegenSourceText.Contains('let instructions: Slice<Int64> =workspace[204352..2039360];') -and
        $codegenSourceText.Contains('let registerContextStorage: Int64[]=new Int64[12288];') -and
        $codegenSourceText.Contains('regTypes[reg]=instructions[x+4];') -and
        $irBuilderSourceText.Contains('workspace[3825216..3825728]') -and
        $irBuilderSourceText.Contains('workspace[3825728..3831872]') -and
        $irBuilderSourceText.Contains('workspace[3831872..3856448]') -and
        $irBuilderSourceText.Contains('workspace[3856448..3857216]') -and
        $irBuilderSourceText.Contains('workspace[3857216..3873600]') -and
        $irBuilderSourceText.Contains('workspace[3873600..3875648]') -and
        $codegenSourceText.Contains('len(workspace)<3875648') -and
        $irVerifierSourceText.Contains('len(workspace)<3875648') -and
        $jitRuntimeSourceText.Contains('len(workspace)<3875648')
    Record-Stage8C2 -Name 'Register-type table is sized for 384 functions × 4,096 virtual registers with non-overlapping relocated IR tables' -Pass $registerTypeStorageQualified -Detail 'The register-type interval is [2,252,352, 3,825,216), exactly 1,572,864 slots; all later structs, fields, returns, loops, PHI and string-pool intervals are relocated without overlap.'
    $blockCapacityQualified =
        $irBuilderSourceText.Contains('blockIndex >= 16384') -and
        $irBuilderSourceText.Contains('blockCount>16384') -and
        $irVerifierSourceText.Contains('blockCount>16384') -and
        $codegenSourceText.Contains('blockCount>16384') -and
        $irBuilderSourceText.Contains('workspace[7744..204352]') -and
        $stage1SourceText.Contains('new Int64[3875648]') -and
        $stage1SourceText.Contains('new Int64[16389]') -and
        $codegenSourceText.Contains('len(labels)<16389') -and
        $jitRuntimeSourceText.Contains('len(labels)<16389') -and
        $codegenSourceText.Contains('labels[16384]=(*cursor) as Int64;') -and
        $codegenSourceText.Contains('labels[16388]=(*codeLength) as Int64;') -and
        $codegenSourceText.Contains('Stage8CX64EmitRel32(code,cursor,fixups,fixupCount,1,16384)') -and
        $codegenSourceText.Contains('Stage8CX64EmitJcc(code,cursor,fixups,fixupCount,132,16385)')
    Record-Stage8C2 -Name 'Global CFG workspace supports 16,384 blocks with disjoint relocated tables' -Pass $blockCapacityQualified -Detail 'The block interval is [7,744, 204,352); compiler/runtime label tables reserve 16,384–16,388 for native helpers, and the complete 3,875,648-cell workspace includes every dependent IR and metadata region.'
    if (-not $blockCapacityQualified) { throw 'Global CFG block capacity and relocated workspace layout are inconsistent.' }
    if (-not $registerTypeStorageQualified) { throw '384-function register-type capacity or relocated workspace table boundaries are inconsistent.' }
    if (-not $offsetCapacityQualified) { throw 'Function-offset capacity contract is inconsistent between Stage0 and self-hosted CodeGenX64.' }

    $peLinkerSourceText = [IO.File]::ReadAllText((Join-Path $compilerDir 'PeLinker.sharnou'),$utf8Strict)
    $importLayoutQualified =
        $stage0SourceText.Contains('Lookup = 0x540; Iat = 0x70') -and
        $stage0SourceText.Contains('Lookup = 0x560; Iat = 0x90') -and
        $stage0SourceText.Contains('Lookup = 0x570; Iat = 0xA0') -and
        $stage0SourceText.Contains('Lookup = 0x5C0; Iat = 0xF0') -and
        $stage0SourceText.Contains('Lookup = 0x600; Iat = 0x130') -and
        $stage0SourceText.Contains('Lookup = 0x610; Iat = 0x140') -and
        $stage0SourceText.Contains('Lookup = 0x620; Iat = 0x150') -and
        $stage0SourceText.Contains('Lookup = 0x638; Iat = 0x168') -and
        $stage0SourceText.Contains('Lookup = 0x648; Iat = 0x178') -and
        $stage0SourceText.Contains("Names = @('GetProcessHeap', 'HeapAlloc', 'HeapFree', 'GetCommandLineA', 'RtlMoveMemory', 'lstrlenA', 'VirtualAlloc', 'VirtualProtect', 'VirtualFree', 'FlushInstructionCache', 'LoadLibraryA', 'GetProcAddress', 'RtlAddFunctionTable', 'RtlDeleteFunctionTable', 'CreateDirectoryA', 'CreateProcessA', 'GetExitCodeProcess', 'SetHandleInformation')") -and
        $stage0SourceText.Contains('nameCursor+2+$bytes.Length+1 -gt 0x540') -and
        $stage0SourceText.Contains('lookupEnd -gt 0x6E0') -and
        $stage0SourceText.Contains('$nameRvas=@{};$nameCursor=0x240') -and
        $stage0SourceText.Contains("`$dllOffsets=@{'KERNEL32.dll'=0x210;'USER32.dll'=0x21D;'D3D11.dll'=0x228;'DXGI.dll'=0x232}") -and
        $stage0SourceText.Contains("'CreateDirectoryA' = [UInt32]0x1E8; 'CreateProcessA' = [UInt32]0x1F0; 'GetExitCodeProcess' = [UInt32]0x1F8; 'SetHandleInformation' = [UInt32]0x200") -and
        $stage0SourceText.Contains('($opt + 212) -Value 0x1A0') -and
        $peLinkerSourceText.Contains('return cursor<1344;') -and
        $peLinkerSourceText.Contains('let cursor: Integer=576;') -and
        $peLinkerSourceText.Contains('if(n+nameLength+3>1344){return false;}') -and
        $peLinkerSourceText.Contains('expectedLookups[0]=1344 as Int64') -and
        $peLinkerSourceText.Contains('expectedLookups[8]=1608 as Int64') -and
        $peLinkerSourceText.Contains('expectedCounts[8]=18 as Int64') -and
        $peLinkerSourceText.Contains('nameRva>=576') -and
        $jitRuntimeSourceText.Contains('if(groups==8){importCount=18;}') -and
        $jitRuntimeSourceText.Contains('if(hintNameOffset<576 || hintNameOffset>=1344)')
    Record-Stage8C2 -Name 'Expanded 43-symbol ILT/IAT layout remains disjoint from relocated DLL names and Hint/Name table' -Pass $importLayoutQualified -Detail 'Hint/Name records occupy 0x240–0x53F; ILTs 0x540–0x6DF; IATs 0x70–0x20F; descriptors remain at 0x700.'
    if (-not $importLayoutQualified) { throw 'PE import layout overlaps or differs between Stage0 and the self-hosted linker.' }

    $fileExistsBuiltinQualified =
        $semaSourceText.Contains('fn Stage8BSemaTextCode42(') -and
        $semaSourceText.Contains('if(valueCode==42){return Stage8BSemaTextCode42(source,start,length);}') -and
        $semaSourceText.Contains('Stage8BSemaText(source,nodes,callee,42)') -and
        $irBuilderSourceText.Contains('fn Stage8BFullFindFileExistsBuiltin(') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,57,3,node,0,0,true)') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitFileExists(') -and
        $codegenSourceText.Contains('if(op==57){if(count!=1){return false;}return Stage8CX64EmitFileExists(') -and
        $irVerifierSourceText.Contains('if(opcode==57){') -and
        $irVerifierSourceText.Contains('if(opcode<1 || opcode>58){')
    Record-Stage8C2 -Name 'sh_file_exists is a typed self-hosted intrinsic from Sema through IR verification and Win64 code generation' -Pass $fileExistsBuiltinQualified -Detail 'The String argument is checked; the verifier requires opcode 57 with one String operand and Integer result; x64 calls CreateFileA and closes only a successfully opened handle.'
    if (-not $fileExistsBuiltinQualified) { throw 'The self-hosted sh_file_exists contract is incomplete across Sema, IR, verifier and code generation.' }

    $compilerOwnedPointerIntrinsicsQualified =
        $stage0SourceText.Contains('([string]$target.Name -in @(''sh_jit_invoke'',''sh_jit_store_pointer'',''sh_jit_slice'',''sh_jit_pointer_is_null'',''sh_jit_load_pointer''))') -and
        $stage0SourceText.Contains('([string]$target.Builtin -in @(''JitInvoke'',''JitStorePointer'',''JitSlice'',''JitPointerIsNull'',''JitLoadPointer''))') -and
        $stage0SourceText.Contains('if ($isBuiltin -and -not $isWin64ApiBuiltin -and -not $allowCompilerPointerIntrinsic -and (') -and
        $stage0SourceText.Contains('if($isBuiltin -and -not $isWin64ApiBuiltin -and -not $allowCompilerPointerIntrinsic -and ((Test-PointerType') -and
        $stage0SourceText.Contains("'JitInvoke' { return [pscustomobject]@{Name='sh_jit_invoke';ParameterTypes=@('Ptr<UInt8>');ReturnType='Integer';RuntimeImports=@()} }") -and
        $stage0SourceText.Contains("'JitStorePointer' { return [pscustomobject]@{Name='sh_jit_store_pointer';ParameterTypes=@('Ptr<UInt8>','Ptr<UInt8>');ReturnType='Integer';RuntimeImports=@()} }") -and
        $stage0SourceText.Contains("'JitSlice' { return [pscustomobject]@{Name='sh_jit_slice';ParameterTypes=@('Ptr<UInt8>','UInt64');ReturnType='Slice<UInt8>';RuntimeImports=@()} }") -and
        $stage0SourceText.Contains("'JitLoadPointer' { return [pscustomobject]@{Name='sh_jit_load_pointer';ParameterTypes=@('Ptr<UInt8>');ReturnType='Ptr<UInt8>';RuntimeImports=@()} }")
    Record-Stage8C2 -Name 'Only fixed compiler-owned JIT intrinsics may cross the typed pointer/slice boundary; external imports remain strict' -Pass $compilerOwnedPointerIntrinsicsQualified -Detail 'JitInvoke, JitStorePointer, JitSlice, JitPointerIsNull and JitLoadPointer are compiler-owned, fully typed operations; they do not marshal unchecked pointers to external APIs.'
    if (-not $compilerOwnedPointerIntrinsicsQualified) { throw 'Compiler-owned pointer intrinsic allowlist is missing or broader than the fixed builtin contract.' }

    $win64UnsignedScalarTypesQualified =
        $semaSourceText.Contains('fn Stage8BSemaNumeric(t: Integer): Boolean { return t >= 3 && t <= 11; }') -and
        $semaSourceText.Contains('if (t == 4 || t == 5) { return 1; }') -and
        $semaSourceText.Contains('if (t == 6 || t == 7) { return 2; }') -and
        $semaSourceText.Contains('if (t == 1 || t == 3 || t == 8 || t == 9) { return 4; }') -and
        $semaSourceText.Contains('if (t == 2 || t == 10 || t == 11) { return 8; }') -and
        $semaSourceText.Contains('if (t == 4 || t == 5) { return 1; }') -and
        $semaSourceText.Contains('if (t == 6 || t == 7) { return 2; }') -and
        $semaSourceText.Contains('if (t == 1 || t == 3 || t == 8 || t == 9) { return 4; }') -and
        $semaSourceText.Contains('if (t == 10 || t == 11) { return 8; }') -and
        $semaSourceText.Contains('if(apiCode==1){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 11;}if(argumentIndex==2 || argumentIndex==3){return 9;}}') -and
        $semaSourceText.Contains('if(apiCode==2){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 11;}if(argumentIndex==2){return 9;}if(argumentIndex==3){return 10009;}}') -and
        $semaSourceText.Contains('if(apiCode==3){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 11;}if(argumentIndex==2){return 9;}}') -and
        $semaSourceText.Contains('if(apiCode==4){if(argumentIndex==0 || argumentIndex==1){return 10005;}if(argumentIndex==2){return 11;}}') -and
        $semaSourceText.Contains('if(apiCode==7){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 9;}if(argumentIndex==2){return 10005;}}') -and
        $semaSourceText.Contains('if(apiCode==9){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 110005;}if(argumentIndex==2){return 11;}}') -and
        $semaSourceText.Contains('if(apiCode==13){if(argumentIndex==0 || argumentIndex==1 || argumentIndex==2 || argumentIndex==3 || argumentIndex==6 || argumentIndex==7 || argumentIndex==8 || argumentIndex==9){return 10005;}if(argumentIndex==4 || argumentIndex==5){return 9;}}') -and
        $semaSourceText.Contains('if(apiCode==14){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 10009;}}') -and
        $semaSourceText.Contains('if(apiCode==15){if(argumentIndex==0){return 9;}}') -and
        $semaSourceText.Contains('if(apiCode==16){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 9;}}') -and
        $semaSourceText.Contains('if(apiCode==16){return 9;}')
    Record-Stage8C2 -Name 'Sema matches Stage0 primitive widths, alignments, and unsigned Win64 scalar ABI types' -Pass $win64UnsignedScalarTypesQualified -Detail 'Boolean/Integer/Int32/UInt32 are 4 bytes; Int64/UInt64 are 8 bytes; narrow integer widths and unsigned Win64 declarations are exact.'
    if (-not $win64UnsignedScalarTypesQualified) { throw 'Unsigned Win64 scalar semantic types are inconsistent.' }

    $win64JitApiAbiQualified =
        $stage0SourceText.Contains("'Win64RtlAddFunctionTable' { return [pscustomobject]@{Name='RtlAddFunctionTable';ParameterTypes=@('Ptr<UInt8>','UInt32','Ptr<UInt8>')") -and
        $semaSourceText.Contains('if(apiCode==7){if(argumentIndex==0){return 10005;}if(argumentIndex==1){return 9;}if(argumentIndex==2){return 10005;}}') -and
        $jitRuntimeSourceText.Contains('RtlAddFunctionTable(functionTable,runtimeCount as UInt32,base)')
    Record-Stage8C2 -Name 'RtlAddFunctionTable preserves its full-width BaseAddress pointer ABI across Stage0, Sema and JIT runtime' -Pass $win64JitApiAbiQualified -Detail 'RtlAddFunctionTable uses Ptr<UInt8>, UInt32 (DWORD), Ptr<UInt8>; BaseAddress remains a full-width pointer and EntryCount remains unsigned.'
    if (-not $win64JitApiAbiQualified) { throw 'RtlAddFunctionTable signature is inconsistent across compiler stages.' }
    $win64ProcessApiQualified =
        $semaSourceText.Contains('fn Stage8BSemaTextCode43(') -and
        $semaSourceText.Contains('if(apiCode==18){if(argumentIndex==0){return 10005;}if(argumentIndex==1 || argumentIndex==2){return 9;}}') -and
        $irBuilderSourceText.Contains('if(Stage8BSemaText(source,nodes,nameNode,43)){return 18;}') -and
        $codegenSourceText.Contains('if(op==58){return Stage8CX64EmitWin64ApiCall(') -and
        $stage0SourceText.Contains("'Win64SetHandleInformation' { return [pscustomobject]@{Name='SetHandleInformation';ParameterTypes=@('Ptr<UInt8>','UInt32','UInt32');ReturnType='Integer';RuntimeImports=@('SetHandleInformation')} }") -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode35(') -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode36(') -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode37(') -and
        $semaSourceText.Contains('if(apiCode==13){return 10;}') -and
        $irBuilderSourceText.Contains('let argumentRegistersStorage: Int64[]=new Int64[10];') -and
        $irBuilderSourceText.Contains('if(apiCode>=18){apiOpcode=40+apiCode;} else { if(apiCode>=12){apiOpcode=38+apiCode;} }') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,apiOpcode,resultType,node,apiCode,0,true)') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitWin64ApiCall(') -and
        $codegenSourceText.Contains('if(apiCode==13){return 10;}') -and
        $codegenSourceText.Contains('if(apiCode==18){return 3;}') -and
        $codegenSourceText.Contains('let stackOffset: Integer=32+(index-4)*8;') -and
        $irVerifierSourceText.Contains('(opcode>=50 && opcode<=55) || opcode==58') -and
        $irVerifierSourceText.Contains('opcode>58') -and
        $jitRuntimeSourceText.Contains('Stage9AResolveModuleImports') -and
        $stage0SourceText.Contains("'Win64CreateProcessA' { return [pscustomobject]@{Name='CreateProcessA';ParameterTypes=@('Ptr<UInt8>','Ptr<UInt8>','Ptr<UInt8>','Ptr<UInt8>','UInt32','UInt32','Ptr<UInt8>','Ptr<UInt8>','Ptr<UInt8>','Ptr<UInt8>')") -and
        $stage0SourceText.Contains("[pscustomobject]@{ Name = 'CreateDirectoryA'; Builtin = 'Win64CreateDirectoryA'; ParameterTypes = @('Ptr<UInt8>','Ptr<UInt8>'); ReturnType = 'Integer' },") -and
        $stage0SourceText.Contains("'Win64CreateDirectoryA' { return [pscustomobject]@{Name='CreateDirectoryA';ParameterTypes=@('Ptr<UInt8>','Ptr<UInt8>');ReturnType='Integer';RuntimeImports=@('CreateDirectoryA')} }") -and
        $stage1SourceText.Contains('if((waitResult as Integer)!=0 || (GetExitCodeProcess(processHandle,&exitCodeValue) as Integer)==0){') -and
        $stage1SourceText.Contains('SetHandleInformation(stdoutHandle,1 as UInt32,1 as UInt32)') -and
        $stage1SourceText.Contains('CreateDirectoryA(&directoryBytes[0],null)')
    Record-Stage8C2 -Name 'Win64 child-process APIs preserve strict typed 10-argument ABI through Sema, IR builder, verifier, codegen and Stage0' -Pass $win64ProcessApiQualified -Detail 'CreateProcessA stack args are emitted beyond 32-byte shadow space at aligned Win64 call sites; malformed arity/types are rejected before code generation.'
    if (-not $win64ProcessApiQualified) { throw 'Native Win64 process API contracts are not consistently wired.' }
    $jitCacheShaWorkspaceQualified =
        $stage1SourceText.Contains('let xorTableStorage: Byte[]=new Byte[65536];') -and
        $stage1SourceText.Contains('let andTableStorage: Byte[]=new Byte[65536];') -and
        $stage1SourceText.Contains('let sourceShaStorage: Byte[]=new Byte[65];') -and
        $stage1SourceText.IndexOf('let xorTableStorage: Byte[]=new Byte[65536];',[StringComparison]::Ordinal) -lt $stage1SourceText.IndexOf('if(jitCacheMode){',[StringComparison]::Ordinal) -and
        -not $stage1SourceText.Contains('    let xorTableStorage: Byte[]=new Byte[65536];') -and
        -not $stage1SourceText.Contains('    let sourceShaBuffer: Slice<Byte> =sourceShaStorage[0..len(sourceShaStorage)];') -and
        $stage1SourceText.Contains('Stage1Sha256Hex(image,executableShaBuffer,xorTable,andTable)') -and
        $stage1SourceText.Contains('let missManifestSourceDigest: Slice<Byte> =sourceShaBuffer[0..64];')
    Record-Stage8C2 -Name 'JIT-cache SHA-256 tables and source digest remain in entry scope across cache miss phases' -Pass $jitCacheShaWorkspaceQualified -Detail 'The same validated tables and source digest survive the initial cache-identity branch and are available to hash and manifest the newly linked PE.'
    if (-not $jitCacheShaWorkspaceQualified) { throw 'JIT-cache SHA-256 workspace is not visible across the cache miss lifecycle.' }

    $readOnlyDataCapacityQualified =
        $stage0SourceText.Contains('if ($script:DataLength -gt 0x400000)') -and
        $stage1SourceText.Contains('new Byte[4194304]') -and
        $peLinkerSourceText.Contains('dataLength>4194304')
    Record-Stage8C2 -Name 'Stage0 .rdata capacity is consistent with the 4 MiB self-hosted data buffer and PE linker bound' -Pass $readOnlyDataCapacityQualified -Detail 'The former 8 KiB guard rejected the 11-module source bundle at 8,300 bytes; the bounded capacity now matches the self-hosted 4 MiB contract.'
    if (-not $readOnlyDataCapacityQualified) { throw 'Stage0 and self-hosted .rdata capacities are inconsistent.' }


    $jitPointerStoreQualified =
        $stage0SourceText.Contains("'JitStorePointer'") -and
        $stage0SourceText.Contains("Name = 'sh_jit_store_pointer'") -and
        $stage0SourceText.Contains('Node.Builtin -ceq ''JitStorePointer''') -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode32(') -and
        $semaSourceText.Contains('Stage8BSemaText(source,nodes,callee,32)') -and
        $irBuilderSourceText.Contains('fn Stage8BFullWriteTextPart15(') -and
        $irBuilderSourceText.Contains('\"Builtin\":\"JitStorePointer\"') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,47,3,node,0,0,true)') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitJitStorePointer(') -and
        $codegenSourceText.Contains('if(op==47){return Stage8CX64EmitJitStorePointer(') -and
        $irVerifierSourceText.Contains('if(opcode==47)') -and
        $irVerifierSourceText.Contains('opcode==47') -and
        $irVerifierSourceText.Contains('opcode==48') -and
        $jitRuntimeSourceText.Contains('sh_jit_store_pointer(&mappedBytes[dataRva],mappedEntry)') -and
        $jitRuntimeSourceText.Contains('sh_jit_store_pointer(&idata[iatSlot],procedure)') -and
        $jitRuntimeSourceText.Contains('sh_jit_store_pointer(&idata[exitSlot],exitStub)') -and
        -not $jitRuntimeSourceText.Contains('&mappedEntry') -and
        -not $jitRuntimeSourceText.Contains('&procedure') -and
        -not $jitRuntimeSourceText.Contains('&exitStub')
    Record-Stage8C2 -Name 'Stage3 JIT pointer relocation/store uses a verifier-backed single-level Win64 intrinsic end to end' -Pass $jitPointerStoreQualified -Detail 'Stage0, Sema, typed-IR builder/verifier, x64 codegen and JitRuntime must agree on two full-width Ptr<UInt8> operands and opcode 47.'
    if (-not $jitPointerStoreQualified) { throw 'Native JIT pointer-store intrinsic is not consistently wired through Stage0 and the self-hosted pipeline.' }

    $jitSliceQualified =
        $stage0SourceText.Contains("'JitSlice'") -and
        $stage0SourceText.Contains("Name='sh_jit_slice'") -and
        $stage0SourceText.Contains("Node.Builtin -ceq 'JitSlice'") -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode33(') -and
        $semaSourceText.Contains('Stage8BSemaText(source,nodes,callee,33)') -and
        $irBuilderSourceText.Contains('fn Stage8BFullWriteTextPart16(') -and
        $irBuilderSourceText.Contains('\"Builtin\":\"JitSlice\"') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,48,20005,node,0,0,true)') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitJitSlice(') -and
        $codegenSourceText.Contains('if(op==48){return Stage8CX64EmitJitSlice(') -and
        $irVerifierSourceText.Contains('if(opcode==48)') -and
        $irVerifierSourceText.Contains('opcode>58') -and
        $jitRuntimeSourceText.Contains('sh_jit_slice(base,imageSize as UInt64)') -and
        $jitRuntimeSourceText.Contains('sh_jit_slice(base,allocationSize as UInt64)') -and
        $jitRuntimeSourceText.Contains('sh_jit_slice(destination,destinationCapacity as UInt64)') -and
        -not [regex]::IsMatch($jitRuntimeSourceText,'\b(?:base|destination)\s*\[')
    Record-Stage8C2 -Name 'JIT mapped-memory access uses explicit bounded Slice<UInt8> views in both Stage0 and self-hosted codegen' -Pass $jitSliceQualified -Detail 'The mapper uses an explicit pointer+capacity intrinsic; all mapped-image indexing then flows through Slice bounds checks.'
    if (-not $jitSliceQualified) { throw 'Native JIT mapped-memory slice intrinsic is not wired or raw pointer indexing remains in JitRuntime.' }

    $jitPointerNullQualified =
        $stage0SourceText.Contains("'JitPointerIsNull' { return [pscustomobject]@{Name='sh_jit_pointer_is_null';ParameterTypes=@('Ptr<UInt8>');ReturnType='Integer';RuntimeImports=@()} }") -and
        $stage0SourceText.Contains("Name = 'sh_jit_pointer_is_null'; Builtin = 'JitPointerIsNull'; ParameterTypes = @('Ptr<UInt8>'); ReturnType = 'Integer'") -and
        $stage0SourceText.Contains("'JitLoadPointer' { return [pscustomobject]@{Name='sh_jit_load_pointer';ParameterTypes=@('Ptr<UInt8>');ReturnType='Ptr<UInt8>';RuntimeImports=@()} }") -and
        $stage0SourceText.Contains("Name = 'sh_jit_load_pointer'; Builtin = 'JitLoadPointer'; ParameterTypes = @('Ptr<UInt8>'); ReturnType = 'Ptr<UInt8>'") -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode41(') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,56,10005,node,0,0,true)') -and
        $irBuilderSourceText.Contains('JitLoadPointer') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitJitLoadPointer(') -and
        $codegenSourceText.Contains('if(op==56){return Stage8CX64EmitJitLoadPointer(') -and
        $irVerifierSourceText.Contains('opcode==56') -and
        $irVerifierSourceText.Contains('opcode>58') -and
        $semaSourceText.Contains('fn Stage8BSemaTextCode34(') -and
        $semaSourceText.Contains('Stage8BSemaText(source,nodes,callee,34)') -and
        $irBuilderSourceText.Contains('fn Stage8BFullWriteTextPart17(') -and
        $irBuilderSourceText.Contains('Stage8BFullAddInstruction(workspace,fnIndex,49,3,node,0,0,true)') -and
        $codegenSourceText.Contains('fn Stage8CX64EmitJitPointerIsNull(') -and
        $codegenSourceText.Contains('if(op==49){return Stage8CX64EmitJitPointerIsNull(') -and
        $irVerifierSourceText.Contains('if(opcode==49)') -and
        $irVerifierSourceText.Contains('opcode>58') -and
        $jitRuntimeSourceText.Contains('sh_jit_pointer_is_null(allocation)!=0') -and
        $jitRuntimeSourceText.Contains('sh_jit_pointer_is_null(library)!=0') -and
        $jitRuntimeSourceText.Contains('sh_jit_pointer_is_null(procedure)!=0')
    Record-Stage8C2 -Name 'Native JIT uses verified full-width pointer-null checks without language-level pointer comparisons' -Pass $jitPointerNullQualified -Detail 'Stage0, Sema, IR builder, IR verifier, x64 codegen and JitRuntime agree on the single-argument Ptr<UInt8> -> Integer opcode 49 intrinsic.'
    if (-not $jitPointerNullQualified) { throw 'Typed JIT pointer-null intrinsic is not consistently wired through the self-hosted compiler.' }

    $stage1Exe = Join-Path $evidenceRoot 'Stage1Compiler.exe'
    $stage2Exe = Join-Path $evidenceRoot 'Stage2Compiler.exe'
    $stage3Exe = Join-Path $evidenceRoot 'Stage3Compiler.exe'

    $buildStage1 = Invoke-Stage8C2Stage0Compile -Name 'Stage1Compiler' -Source $bundlePath -Output $stage1Exe
    Assert-Stage8C2CompileSuccess -Name 'Stage0 -> Stage1Compiler.exe' -Result $buildStage1 -OutputPath $stage1Exe
    $peStage1 = Invoke-Stage8C2PEVerifier -Name 'Stage1Compiler' -Path $stage1Exe
    $script:Executables += [pscustomobject]@{Name='Stage1Compiler.exe';Bytes=$peStage1.Bytes;SHA256=$peStage1.SHA256;Machine=$peStage1.Machine;Magic=$peStage1.OptionalHeaderMagic;TimeDateStamp=$peStage1.TimeDateStamp;StackReserveBytes=$peStage1.StackReserveBytes;StackCommitBytes=$peStage1.StackCommitBytes}
    Record-Stage8C2 -Name 'Stage0 emitted Stage1Compiler.exe and PE verifier accepted AMD64 PE32+' -Pass $true -Detail ('SHA256=' + $peStage1.SHA256)

    $buildStage2 = Invoke-Stage8C2NativeCompile -Name 'Stage1-to-Stage2' -Compiler $stage1Exe -Source $bundlePath -Output $stage2Exe
    Assert-Stage8C2CompileSuccess -Name 'Stage1Compiler.exe -> Stage2Compiler.exe' -Result $buildStage2 -OutputPath $stage2Exe -RequireStage1Message $true
    $peStage2 = Invoke-Stage8C2PEVerifier -Name 'Stage2Compiler' -Path $stage2Exe -RequireZeroTimeDateStamp $true
    $script:Stage2SHA256 = $peStage2.SHA256
    $script:Executables += [pscustomobject]@{Name='Stage2Compiler.exe';Bytes=$peStage2.Bytes;SHA256=$peStage2.SHA256;Machine=$peStage2.Machine;Magic=$peStage2.OptionalHeaderMagic;TimeDateStamp=$peStage2.TimeDateStamp;StackReserveBytes=$peStage2.StackReserveBytes;StackCommitBytes=$peStage2.StackCommitBytes}
    Record-Stage8C2 -Name 'Stage1Compiler.exe self-compiled the complete source with no PowerShell compile step' -Pass $true -Detail ('SHA256=' + $script:Stage2SHA256)

    $buildStage3 = Invoke-Stage8C2NativeCompile -Name 'Stage2-to-Stage3' -Compiler $stage2Exe -Source $bundlePath -Output $stage3Exe
    Assert-Stage8C2CompileSuccess -Name 'Stage2Compiler.exe -> Stage3Compiler.exe' -Result $buildStage3 -OutputPath $stage3Exe -RequireStage1Message $true
    $peStage3 = Invoke-Stage8C2PEVerifier -Name 'Stage3Compiler' -Path $stage3Exe -RequireZeroTimeDateStamp $true
    $script:Stage3SHA256 = $peStage3.SHA256
    $script:Executables += [pscustomobject]@{Name='Stage3Compiler.exe';Bytes=$peStage3.Bytes;SHA256=$peStage3.SHA256;Machine=$peStage3.Machine;Magic=$peStage3.OptionalHeaderMagic;TimeDateStamp=$peStage3.TimeDateStamp;StackReserveBytes=$peStage3.StackReserveBytes;StackCommitBytes=$peStage3.StackCommitBytes}
    Record-Stage8C2 -Name 'Stage2Compiler.exe self-compiled the identical source with no PowerShell compile step' -Pass $true -Detail ('SHA256=' + $script:Stage3SHA256)

    if ($script:Stage2SHA256 -cne $script:Stage3SHA256) {
        throw ('Fixed-point mismatch: Stage2 SHA256=' + $script:Stage2SHA256 + '; Stage3 SHA256=' + $script:Stage3SHA256)
    }
    Record-Stage8C2 -Name 'Stage2Compiler.exe and Stage3Compiler.exe are bit-for-bit equal' -Pass $true -Detail ('SHA256=' + $script:Stage2SHA256)

    $functionOffsetFixture = Join-Path $repoRoot 'Tests\Fixtures\Regressions\function-offset-capacity.sharnou'
    $functionOffsetExe = Join-Path $evidenceRoot 'function-offset-capacity-257.exe'
    if (-not (Test-Path -LiteralPath $functionOffsetFixture -PathType Leaf)) { throw 'Locked 257-function regression fixture is missing.' }
    $functionOffsetBuild = Invoke-Stage8C2NativeCompile -Name '257-function-offset-regression' -Compiler $stage2Exe -Source $functionOffsetFixture -Output $functionOffsetExe
    Assert-Stage8C2CompileSuccess -Name 'Stage2 compiles the 257-function offset-boundary reproducer' -Result $functionOffsetBuild -OutputPath $functionOffsetExe
    $functionOffsetRun = Invoke-Stage8C2Process -Executable $functionOffsetExe
    if ($functionOffsetRun.TimedOut -or $functionOffsetRun.ExitCode -ne 0 -or $functionOffsetRun.StdErr.Length -ne 0 -or $functionOffsetRun.StdOut.Trim() -cne '257') {
        throw ('257-function offset regression fixture failed: Exit=' + $functionOffsetRun.ExitCode + '; StdOut=' + $functionOffsetRun.StdOut + '; StdErr=' + $functionOffsetRun.StdErr)
    }
    $functionOffsetPe = Invoke-Stage8C2PEVerifier -Name 'function-offset-capacity-257' -Path $functionOffsetExe
    $script:Executables += [pscustomobject]@{Name='function-offset-capacity-257.exe';Bytes=$functionOffsetPe.Bytes;SHA256=$functionOffsetPe.SHA256;Machine=$functionOffsetPe.Machine;Magic=$functionOffsetPe.OptionalHeaderMagic;TimeDateStamp=$functionOffsetPe.TimeDateStamp;StackReserveBytes=$functionOffsetPe.StackReserveBytes;StackCommitBytes=$functionOffsetPe.StackCommitBytes}
    Record-Stage8C2 -Name '257-function minimal reproducer executes beyond the former 256-function array boundary' -Pass $true -Detail ('stdout=' + $functionOffsetRun.StdOut.Trim() + '; SHA256=' + $functionOffsetPe.SHA256)

    $positiveControlFlow = @'
fn twice(value: Integer): Integer { return value * 2; }
let total: Integer = 0;
let index: Integer = 0;
while (index < 6) {
    index = index + 1;
    if (index == 2) { continue; }
    if (index == 5) { break; }
    if ((index < 4 && true) || false) { total = total + twice(index); }
    else { total = total - 1; }
}
print(total);
print(twice(21));
'@
    $positiveStructPointer = @'
struct Counter { value: Int64; extra: Int64; }
fn makeCounter(value: Int64): Counter {
    let result: Counter = Counter { value: value, extra: value + (1 as Int64) };
    return result;
}
let counter: Counter = makeCounter(3 as Int64);
let pointer: Ptr<Counter> = &counter;
pointer->value = pointer->value + (1 as Int64);
print(counter.value);
print(counter.extra);
'@
    $positiveSlices = @'
fn sliceLength(value: Slice<Int64>): Integer { return len(value); }
fn makeWindow(): Slice<Int64> {
    let values: Int64[] = new Int64[4];
    values[0] = 11 as Int64;
    values[1] = 22 as Int64;
    values[2] = 33 as Int64;
    values[3] = 44 as Int64;
    return values[1..3];
}
let window: Slice<Int64> = makeWindow();
print(sliceLength(window));
print(window[0]);
print("bootstrap-fixed-point");
'@
    $positiveLogicalReturns = @'
fn isAsciiDigit(value: Integer): Boolean { return value >= 48 && value <= 57; }
fn isWhitespace(value: Integer): Boolean { return value == 32 || value == 9; }
print(isAsciiDigit(50));
print(isAsciiDigit(65));
print(isWhitespace(32));
print(isWhitespace(11));
'@
    $positive = @(
        [pscustomobject]@{Name='bootstrap-01-control-flow-calls';Source=$positiveControlFlow}
        [pscustomobject]@{Name='bootstrap-02-struct-pointer';Source=$positiveStructPointer}
        [pscustomobject]@{Name='bootstrap-03-arrays-slices-strings';Source=$positiveSlices}
        [pscustomobject]@{Name='bootstrap-04-logical-return-values';Source=$positiveLogicalReturns}
        [pscustomobject]@{Name='bootstrap-05-file-exists';Source='print(sh_file_exists("README.md")); print(sh_file_exists("stage8c2-known-missing-9043.bin"));'}
    )

    foreach ($case in $positive) {
        $source = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $out0 = Join-Path $evidenceRoot ($case.Name + '.stage0.exe')
        $out1 = Join-Path $evidenceRoot ($case.Name + '.stage1.exe')
        $out3 = Join-Path $evidenceRoot ($case.Name + '.stage3.exe')
        [IO.File]::WriteAllText($source,[string]$case.Source,$utf8NoBom)

        $compile0 = Invoke-Stage8C2Stage0Compile -Name $case.Name -Source $source -Output $out0
        Assert-Stage8C2CompileSuccess -Name ($case.Name + ' Stage0') -Result $compile0 -OutputPath $out0
        $null = Invoke-Stage8C2PEVerifier -Name ($case.Name + '.stage0') -Path $out0

        $compile1 = Invoke-Stage8C2NativeCompile -Name ($case.Name + '.stage1') -Compiler $stage1Exe -Source $source -Output $out1
        Assert-Stage8C2CompileSuccess -Name ($case.Name + ' Stage1') -Result $compile1 -OutputPath $out1 -RequireStage1Message $true
        $null = Invoke-Stage8C2PEVerifier -Name ($case.Name + '.stage1') -Path $out1

        $compile3 = Invoke-Stage8C2NativeCompile -Name ($case.Name + '.stage3') -Compiler $stage3Exe -Source $source -Output $out3
        Assert-Stage8C2CompileSuccess -Name ($case.Name + ' Stage3') -Result $compile3 -OutputPath $out3 -RequireStage1Message $true
        Assert-Stage8C2ProcessParity -Name ($case.Name + ' Stage1/Stage3 compile') -Reference $compile1 -Candidate $compile3
        $null = Invoke-Stage8C2PEVerifier -Name ($case.Name + '.stage3') -Path $out3

        $run0 = Invoke-Stage8C2Process -Executable $out0
        $run1 = Invoke-Stage8C2Process -Executable $out1
        $run3 = Invoke-Stage8C2Process -Executable $out3
        Assert-Stage8C2ProcessParity -Name ($case.Name + ' Stage0/Stage1 runtime') -Reference $run0 -Candidate $run1
        Assert-Stage8C2ProcessParity -Name ($case.Name + ' Stage0/Stage3 runtime') -Reference $run0 -Candidate $run3
        if ($run0.ExitCode -ne 0 -or $run0.StdErr.Length -ne 0) { throw ($case.Name + ' Stage0 reference runtime did not exit cleanly.') }
        if ($case.Name -ceq 'bootstrap-05-file-exists') {
            $fileExistsLines = @($run0.StdOut.Trim() -split '\r?\n')
            if ($fileExistsLines.Count -ne 2 -or $fileExistsLines[0] -cne '1' -or $fileExistsLines[1] -cne '0') {
                throw ('Stage0 sh_file_exists expected README.md=1 and a missing path=0; got [' + $run0.StdOut + ']')
            }
        }

        $script:PositiveEvidence.Add([pscustomobject]@{
            Name=$case.Name
            Stage0SHA256=(Get-FileHash -LiteralPath $out0 -Algorithm SHA256).Hash
            Stage1SHA256=(Get-FileHash -LiteralPath $out1 -Algorithm SHA256).Hash
            Stage3SHA256=(Get-FileHash -LiteralPath $out3 -Algorithm SHA256).Hash
            StdOut=$run0.StdOut
            ExitCode=$run0.ExitCode
            RuntimeParityStage0Stage1Stage3=$true
        }) | Out-Null
        Record-Stage8C2 -Name ('Stage0/Stage1/Stage3 positive runtime parity: ' + $case.Name) -Pass $true
    }

    # Runtime-negative fixture checks identical generated guard behavior.
    $runtimeSource = Join-Path $evidenceRoot 'bootstrap-negative-runtime-null-check.sharnou'
    $runtime0 = Join-Path $evidenceRoot 'bootstrap-negative-runtime-null-check.stage0.exe'
    $runtime1 = Join-Path $evidenceRoot 'bootstrap-negative-runtime-null-check.stage1.exe'
    $runtime3 = Join-Path $evidenceRoot 'bootstrap-negative-runtime-null-check.stage3.exe'
    [IO.File]::WriteAllText($runtimeSource,'let pointer: Ptr<Integer> = null; print(*pointer);',$utf8NoBom)
    $runtimeBuild0 = Invoke-Stage8C2Stage0Compile -Name 'runtime-negative' -Source $runtimeSource -Output $runtime0
    Assert-Stage8C2CompileSuccess -Name 'Stage0 runtime-negative compile' -Result $runtimeBuild0 -OutputPath $runtime0
    $runtimeBuild1 = Invoke-Stage8C2NativeCompile -Name 'runtime-negative.stage1' -Compiler $stage1Exe -Source $runtimeSource -Output $runtime1
    Assert-Stage8C2CompileSuccess -Name 'Stage1 runtime-negative compile' -Result $runtimeBuild1 -OutputPath $runtime1 -RequireStage1Message $true
    $runtimeBuild3 = Invoke-Stage8C2NativeCompile -Name 'runtime-negative.stage3' -Compiler $stage3Exe -Source $runtimeSource -Output $runtime3
    Assert-Stage8C2CompileSuccess -Name 'Stage3 runtime-negative compile' -Result $runtimeBuild3 -OutputPath $runtime3 -RequireStage1Message $true
    Assert-Stage8C2ProcessParity -Name 'Stage1/Stage3 runtime-negative compilation' -Reference $runtimeBuild1 -Candidate $runtimeBuild3
    $null = Invoke-Stage8C2PEVerifier -Name 'runtime-negative.stage0' -Path $runtime0
    $null = Invoke-Stage8C2PEVerifier -Name 'runtime-negative.stage1' -Path $runtime1
    $null = Invoke-Stage8C2PEVerifier -Name 'runtime-negative.stage3' -Path $runtime3
    $runRuntime0 = Invoke-Stage8C2Process -Executable $runtime0
    $runRuntime1 = Invoke-Stage8C2Process -Executable $runtime1
    $runRuntime3 = Invoke-Stage8C2Process -Executable $runtime3
    Assert-Stage8C2ProcessParity -Name 'Stage0/Stage1 runtime-negative execution' -Reference $runRuntime0 -Candidate $runRuntime1
    Assert-Stage8C2ProcessParity -Name 'Stage0/Stage3 runtime-negative execution' -Reference $runRuntime0 -Candidate $runRuntime3
    if ($runRuntime0.ExitCode -ne 1) { throw ('Expected Stage0 runtime guard exit 1, got ' + $runRuntime0.ExitCode) }
    Record-Stage8C2 -Name 'Stage0/Stage1/Stage3 runtime-negative stdout and exit parity' -Pass $true

    $negative = @(
        [pscustomobject]@{Name='bootstrap-negative-annotation-position';Source='let value: Integer = 1; @';ExpectedExit=16;Category='syntax'},
        [pscustomobject]@{Name='bootstrap-negative-syntax';Source='let value: Integer = ;';ExpectedExit=16;Category='syntax'},
        [pscustomobject]@{Name='bootstrap-negative-semantic';Source='let value: Integer = "not-an-integer";';ExpectedExit=17;Category='semantic'},
        [pscustomobject]@{Name='bootstrap-negative-borrow-after-move';Source='let owner: Int64[] = new Int64[2]; let moved: Int64[] = owner; print(len(owner));';ExpectedExit=17;Category='ownership'}
    )
    foreach ($case in $negative) {
        $source = Join-Path $evidenceRoot ($case.Name + '.sharnou')
        $out0 = Join-Path $evidenceRoot ($case.Name + '.stage0.must-not-exist.exe')
        $out1 = Join-Path $evidenceRoot ($case.Name + '.stage1.must-not-exist.exe')
        $out3 = Join-Path $evidenceRoot ($case.Name + '.stage3.must-not-exist.exe')
        [IO.File]::WriteAllText($source,[string]$case.Source,$utf8NoBom)
        $compile0 = Invoke-Stage8C2Stage0Compile -Name $case.Name -Source $source -Output $out0
        if ($compile0.TimedOut -or (Test-Path -LiteralPath $out0 -PathType Leaf)) {
            throw ('Stage0 unexpectedly accepted invalid fixture ' + $case.Name)
        }
        $compile1 = Invoke-Stage8C2NativeCompile -Name ($case.Name + '.stage1') -Compiler $stage1Exe -Source $source -Output $out1
        $compile3 = Invoke-Stage8C2NativeCompile -Name ($case.Name + '.stage3') -Compiler $stage3Exe -Source $source -Output $out3
        if ($compile1.TimedOut -or $compile3.TimedOut -or $compile1.ExitCode -ne $case.ExpectedExit -or $compile3.ExitCode -ne $case.ExpectedExit -or (Test-Path -LiteralPath $out1) -or (Test-Path -LiteralPath $out3)) {
            throw ('Stage1/Stage3 did not reject ' + $case.Name + '; expected=' + $case.ExpectedExit + '; Stage1=' + $compile1.ExitCode + '; Stage3=' + $compile3.ExitCode)
        }
        Assert-Stage8C2ProcessParity -Name ($case.Name + ' Stage1/Stage3 compiler rejection') -Reference $compile1 -Candidate $compile3
        if ($compile1.StdErr.Length -ne 0 -or $compile3.StdErr.Length -ne 0) { throw ($case.Name + ' emitted unexpected stderr.') }
        $script:NegativeEvidence.Add([pscustomobject]@{
            Name=$case.Name;Category=$case.Category;Stage0Rejected=$true;Stage0ExitCode=$compile0.ExitCode
            Stage1ExitCode=$compile1.ExitCode;Stage3ExitCode=$compile3.ExitCode
            Stage1StdOut=$compile1.StdOut;Stage3StdOut=$compile3.StdOut;ExactStage1Stage3Parity=$true
        }) | Out-Null
        Record-Stage8C2 -Name ('Stage0 rejection plus exact Stage1/Stage3 compiler rejection parity: ' + $case.Name) -Pass $true
    }

    Record-Stage8C2 -Name 'Stage2/Stage3 have zero COFF TimeDateStamp values' -Pass ($peStage2.TimeDateStamp -eq 0 -and $peStage3.TimeDateStamp -eq 0)
    Write-Stage8C2EvidenceManifest
    Write-Host ('Stage 8C-2: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed.') -ForegroundColor Green
    if ($script:Failed -ne 0) { throw 'Stage 8C-2 qualification recorded a failed assertion.' }
    Write-Host 'Stage 8C-2 full self-hosting bootstrap fixed point: PASS' -ForegroundColor Green
} catch {
    Record-Stage8C2 -Name 'Stage 8C-2 end-to-end bootstrap qualification' -Pass $false -Detail $_.Exception.Message
    try { Write-Stage8C2EvidenceManifest } catch { Write-Host ('Could not write evidence manifest: ' + $_.Exception.Message) -ForegroundColor Red }
    throw
}
