[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$stage0Path = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$jitRuntimePath = Join-Path $repoRoot 'Stage0\NativeJitRuntime.ps1'
$peVerifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$stage3Path = Join-Path $repoRoot 'Build\Stage8C2Evidence\Stage3Compiler.exe'
$stage2Path = Join-Path $repoRoot 'Build\Stage8C2Evidence\Stage2Compiler.exe'
$stage8c2ManifestPath = Join-Path $repoRoot 'Build\Stage8C2Evidence\stage8c2-selfhost-bootstrap-evidence.json'
$evidenceRoot = Join-Path $repoRoot 'Build\Milestone9AEvidence'
$utf8NoBom = [Text.UTF8Encoding]::new($false)
$powerShellPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script:Passed = 0
$script:Failed = 0
$script:Deferred = 0
$script:Records = [Collections.Generic.List[object]]::new()

function Record-M9A {
    param([string] $Name,[bool] $Pass,[string] $Detail = '')
    if ($Pass) {
        $script:Passed++
        Write-Host ('PASS: ' + $Name) -ForegroundColor Green
    } else {
        $script:Failed++
        Write-Host ('FAIL: ' + $Name + ' - ' + $Detail) -ForegroundColor Red
    }
    $script:Records.Add([pscustomobject]@{
        Name=$Name
        Result=$(if($Pass){'PASS'}else{'FAIL'})
        Detail=$Detail
    }) | Out-Null
}
function Record-M9ADeferred {
    param([string] $Name,[string] $Detail)
    $script:Deferred++
    Write-Warning ('DEFER: ' + $Name + ' - ' + $Detail)
    $script:Records.Add([pscustomobject]@{Name=$Name;Result='DEFER';Detail=$Detail}) | Out-Null
}
function Quote-M9AArgument {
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
function Invoke-M9AProcess {
    param(
        [Parameter(Mandatory)][string] $Executable,
        [string[]] $Arguments = @(),
        [int] $TimeoutMilliseconds = 300000
    )
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Executable
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-M9AArgument -Value ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $repoRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw ('Unable to start child process: ' + $Executable) }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit($TimeoutMilliseconds)
        if ($timedOut) {
            try { $process.Kill() } catch {}
            if (-not $process.WaitForExit(5000)) {
                throw 'Timed-out child process did not terminate within five seconds after Kill().'
            }
        }
        return [pscustomobject]@{
            ExitCode=$(if($timedOut){-2}else{[int]$process.ExitCode})
            TimedOut=[bool]$timedOut
            StdOut=$stdoutTask.GetAwaiter().GetResult()
            StdErr=$stderrTask.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}
function Get-M9AU32 {
    param([byte[]] $Bytes,[int] $Offset)
    if ($Offset -lt 0 -or $Offset + 4 -gt $Bytes.Length) { throw 'PE parser: U32 read exceeds file bounds.' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Get-M9AU16 {
    param([byte[]] $Bytes,[int] $Offset)
    if ($Offset -lt 0 -or $Offset + 2 -gt $Bytes.Length) { throw 'PE parser: U16 read exceeds file bounds.' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Get-M9APeInfo {
    param([Parameter(Mandatory)][string] $Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x400 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'PE parser: file has no valid DOS header.' }
    $pe = [int](Get-M9AU32 -Bytes $bytes -Offset 0x3C)
    if ($pe -lt 0x40 -or $pe + 24 -gt $bytes.Length -or (Get-M9AU32 -Bytes $bytes -Offset $pe) -ne 0x00004550) { throw 'PE parser: invalid PE signature.' }
    $coff = $pe + 4
    $machine = Get-M9AU16 -Bytes $bytes -Offset $coff
    $sectionCount = Get-M9AU16 -Bytes $bytes -Offset ($coff + 2)
    $timestamp = Get-M9AU32 -Bytes $bytes -Offset ($coff + 4)
    $optionalSize = Get-M9AU16 -Bytes $bytes -Offset ($coff + 16)
    $optional = $coff + 20
    if ($machine -ne 0x8664 -or $sectionCount -ne 6 -or $timestamp -ne 0 -or $optionalSize -lt 240 -or $optional + $optionalSize -gt $bytes.Length) {
        throw 'PE parser: AMD64/PE32+ COFF identity or header size is invalid.'
    }
    if ((Get-M9AU16 -Bytes $bytes -Offset $optional) -ne 0x020B -or
        (Get-M9AU16 -Bytes $bytes -Offset ($optional + 70)) -ne 0x8140 -or
        (Get-M9AU32 -Bytes $bytes -Offset ($optional + 32)) -ne 0x1000 -or
        (Get-M9AU32 -Bytes $bytes -Offset ($optional + 36)) -ne 0x200) {
        throw 'PE parser: PE32+ header flags or alignment is invalid.'
    }
    $sectionTable = $optional + $optionalSize
    $expected = @('.text','.rdata','.idata','.reloc','.pdata','.xdata')
    $sections = [Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $sectionCount; $i++) {
        $o = $sectionTable + 40*$i
        if ($o + 40 -gt $bytes.Length) { throw 'PE parser: section header is truncated.' }
        $name = [Text.Encoding]::ASCII.GetString($bytes,$o,8).Trim([char]0)
        $vs = Get-M9AU32 -Bytes $bytes -Offset ($o+8)
        $va = Get-M9AU32 -Bytes $bytes -Offset ($o+12)
        $rawSize = Get-M9AU32 -Bytes $bytes -Offset ($o+16)
        $rawPointer = Get-M9AU32 -Bytes $bytes -Offset ($o+20)
        if ($name -cne $expected[$i] -or $va -eq 0 -or ($va % 0x1000) -ne 0 -or [UInt64]$rawPointer + [UInt64]$rawSize -gt $bytes.Length) {
            throw ('PE parser: invalid section layout for ' + $name)
        }
        $sections.Add([pscustomobject]@{Name=$name;VirtualSize=[int]$vs;VirtualAddress=[int]$va;RawSize=[int]$rawSize;RawPointer=[int]$rawPointer})
    }
    return [pscustomobject]@{
        Path=$Path
        Bytes=$bytes
        Machine=$machine
        SectionNames=@($sections | ForEach-Object {$_.Name})
        OptionalOffset=$optional
        SizeOfImage=[int](Get-M9AU32 -Bytes $bytes -Offset ($optional+56))
        Sections=$sections
        ExceptionRva=[int](Get-M9AU32 -Bytes $bytes -Offset ($optional+136))
        ExceptionSize=[int](Get-M9AU32 -Bytes $bytes -Offset ($optional+140))
        ImportRva=[int](Get-M9AU32 -Bytes $bytes -Offset ($optional+120))
        ImportSize=[int](Get-M9AU32 -Bytes $bytes -Offset ($optional+124))
    }
}
function Get-M9ARvaOffset {
    param([object] $Image,[int] $Rva,[int] $Length=1)
    foreach ($section in $Image.Sections) {
        $extent = [Math]::Max($section.VirtualSize,$section.RawSize)
        if ($Rva -ge $section.VirtualAddress -and [UInt64]$Rva + [UInt64]$Length -le [UInt64]$section.VirtualAddress + [UInt64]$extent) {
            $delta = $Rva - $section.VirtualAddress
            if ($delta -lt 0 -or $delta + $Length -gt $section.RawSize) { throw 'PE parser: RVA is not backed by raw section data.' }
            return $section.RawPointer + $delta
        }
    }
    throw ('PE parser: RVA is not mapped by a section: ' + $Rva)
}
function Get-M9AUnwindFingerprint {
    param([Parameter(Mandatory)][object] $Image)
    if ($Image.ExceptionRva -le 0 -or $Image.ExceptionSize -lt 12 -or ($Image.ExceptionSize % 12) -ne 0) {
        throw 'PE parser: .pdata directory is missing or malformed.'
    }
    $pdataOffset = Get-M9ARvaOffset -Image $Image -Rva $Image.ExceptionRva -Length $Image.ExceptionSize
    $records = [Collections.Generic.List[object]]::new()
    $previousEnd = 0
    for ($i=0; $i -lt ($Image.ExceptionSize / 12); $i++) {
        $o = $pdataOffset + 12*$i
        $begin = [int](Get-M9AU32 -Bytes $Image.Bytes -Offset $o)
        $end = [int](Get-M9AU32 -Bytes $Image.Bytes -Offset ($o+4))
        $unwindRva = [int](Get-M9AU32 -Bytes $Image.Bytes -Offset ($o+8))
        if ($begin -lt $previousEnd -or $end -le $begin -or $end -gt $Image.SizeOfImage) { throw 'PE parser: .pdata records are not sorted and non-overlapping.' }
        $unwindOffset = Get-M9ARvaOffset -Image $Image -Rva $unwindRva -Length 4
        $header = $Image.Bytes[$unwindOffset]
        $version = $header -band 7
        $flags = $header -shr 3
        $prologue = [int]$Image.Bytes[$unwindOffset+1]
        $codeCount = [int]$Image.Bytes[$unwindOffset+2]
        $frameInfo = [int]$Image.Bytes[$unwindOffset+3]
        if ($version -ne 1 -or $flags -ne 0 -or $codeCount -lt 1 -or $prologue -gt ($end-$begin)) { throw 'PE parser: .xdata is not a supported Version 1 UNWIND_INFO record.' }
        $recordLength = 4 + [int]([Math]::Ceiling($codeCount/2.0)*4)
        $recordOffset = Get-M9ARvaOffset -Image $Image -Rva $unwindRva -Length $recordLength
        $recordBytes = [byte[]]::new($recordLength)
        [Buffer]::BlockCopy($Image.Bytes,$recordOffset,$recordBytes,0,$recordLength)
        $records.Add([pscustomobject]@{
            Version=$version
            Flags=$flags
            PrologueSize=$prologue
            CodeCount=$codeCount
            FrameRegister=$frameInfo -band 0x0F
            FrameOffset=($frameInfo -shr 4)
            UnwindBytes=([Convert]::ToBase64String($recordBytes))
        })
        $previousEnd=$end
    }
    $serialized = ConvertTo-Json -InputObject @($records.ToArray()) -Depth 8 -Compress
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($serialized)))).Replace('-','')
    } finally { $sha.Dispose() }
    return [pscustomobject]@{Count=$records.Count;Fingerprint=$hash;Records=@($records.ToArray())}
}
function Assert-M9A {
    param([string] $Name,[bool] $Condition,[string] $Detail='')
    Record-M9A -Name $Name -Pass $Condition -Detail $Detail
    if (-not $Condition) { throw ('Milestone 9A assertion failed: ' + $Name + ' ' + $Detail) }
}
function Assert-M9AProcessSuccess {
    param([string] $Name,[object] $Result)
    if ($Result.TimedOut -or $Result.ExitCode -ne 0) {
        throw ($Name + ' failed or timed out. Exit=' + $Result.ExitCode + '; StdOut=' + $Result.StdOut + '; StdErr=' + $Result.StdErr)
    }
}
function Write-M9AManifest {
    param([string] $Result)
    $manifest = [ordered]@{
        Schema='Sharnou.Milestone9A.Evidence.v1'
        Result=$Result
        Passed=$script:Passed
        Failed=$script:Failed
        Deferred=$script:Deferred
        Stage0JIT='PASS'
        SelfHostedStage3JIT='DEFERRED_FAIL_CLOSED'
        Checks=@($script:Records)
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9a-evidence.json'),($manifest | ConvertTo-Json -Depth 20),$utf8NoBom)
}

if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $evidenceRoot -Force
try {
    foreach ($required in @($stage0Path,$jitRuntimePath,$peVerifierPath,$stage3Path,$stage2Path,$stage8c2ManifestPath)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw ('Missing Milestone 9A prerequisite: ' + $required) }
    }

    $stage0Text = Get-Content -LiteralPath $stage0Path -Raw
    $jitText = Get-Content -LiteralPath $jitRuntimePath -Raw
    $irVerifierText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\IrVerifierFull.sharnou') -Raw
    $irBuilderText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\IrBuilderFull.sharnou') -Raw
    $peLinkerText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\PeLinker.sharnou') -Raw
    $codegenText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\CodeGenX64.sharnou') -Raw
    $stage1Text = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\SharnouStage1.sharnou') -Raw
    $jitModuleText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\JitRuntime.sharnou') -Raw
    $testRunnerText = Get-Content -LiteralPath (Join-Path $repoRoot 'Test.ps1') -Raw

    Assert-M9A 'Stage0 exposes Verify-TypedIR and uses it on verification/compile paths' (
        $stage0Text -match 'function Verify-TypedIR' -and
        $stage0Text -match 'Verify-TypedIR -Module' -and
        $stage0Text -match 'function Resolve-ModuleImports' -and
        $stage0Text -match 'Resolve-ModuleImports -ImportSets' -and
        $stage0Text -match 'function Emit-PeImportTable' -and
        $stage0Text -match 'Emit-PeImportTable -Idata' -and
        $stage0Text -match 'function Emit-PeUnwindInfo' -and
        $stage0Text -match 'Emit-PeUnwindInfo -Context'
    ) 'A named function or its active call site is missing.'

    Assert-M9A 'Self-hosted IR verifier exposes and wires Stage9AVerifyTypedIR' (
        $irVerifierText -match 'fn Stage9AVerifyTypedIR\(' -and
        $stage1Text -match 'Stage9AVerifyTypedIR\(workspace'
    ) 'Typed IR verifier is not wired before code generation.'

    Assert-M9A 'Self-hosted ModuleIR workspace supports the 320-function Milestone 9A compiler module set' (
        $irBuilderText -match 'workspace\[64\.\.6464\]' -and
        $irBuilderText -match 'index>=320' -and
        $irVerifierText -match 'functionCount<1 \|\| functionCount>320' -and
        $stage1Text -match 'new Int64\[3251776\]' -and
        $stage1Text -match 'new Int64\[1280\]'
    ) 'Function-table capacity and all dependent workspace/buffer bounds are not consistently expanded.'

    Assert-M9A 'Self-hosted import resolver checks exact Win64 symbols, descriptor flags and canonical name-table offsets' (
        $peLinkerText -match 'fn Stage9APeImportNameEquals\(' -and
        $peLinkerText -match 'Stage9APeImportNameEquals\(idata,hintOffset\+2,i,t\)' -and
        $peLinkerText -match 'timestamp!=0 \|\| forwarderChain!=0' -and
        $peLinkerText -match 'nameRva!=expectedNameOffset'
    ) 'The self-hosted import resolver does not enforce the exact per-DLL named-import allowlist and descriptor layout.'

    Assert-M9A 'Self-hosted PE linker resolves imports and calls the named import-table serializer' (
        $peLinkerText -match 'fn Stage9AResolveModuleImports\(' -and
        $peLinkerText -match 'fn Stage9AEmitPeImportTable\(' -and
        $peLinkerText -match 'Stage9AEmitPeImportTable\(idata,idataRva,errorCode\)'
    ) 'Import resolver/serializer active path is incomplete.'

    Assert-M9A 'Self-hosted x64 backend exposes the Version 1 unwind serializer used by PE linking' (
        $codegenText -match 'fn Stage9AEmitPeUnwindInfo\(' -and
        $peLinkerText -match 'Stage9AEmitPeUnwindInfo\(runtimeFunctions,functionCount,codeLength,textRva,xdataRva,pdata,xdata,errorCode\)'
    ) 'Unwind serializer is not connected to PE emission.'

    Assert-M9A 'Stage0 JIT loader includes W^X, relocation, Win64 import resolution and dynamic unwind registration' (
        $jitText -match 'VirtualAlloc' -and
        $jitText -match 'VirtualProtect' -and
        $jitText -match 'FlushInstructionCache' -and
        $jitText -match 'RtlAddFunctionTable' -and
        $jitText -match 'RtlDeleteFunctionTable' -and
        $jitText -match 'VirtualFree' -and
        $jitText -match 'GetProcAddressByOrdinal'
    ) 'A required native loader primitive is missing.'

    Assert-M9A 'Stage1 accepts explicit AOT/JIT mode flags and refuses silent AOT fallback' (
        $stage1Text -match '--emit-mode=aot' -and
        $stage1Text -match '--emit-mode=jit' -and
        $stage1Text -match 'Stage9AJitExecuteNative' -and
        $jitModuleText -match 'fn Stage9AJitExecuteNative\('
    ) 'Stage1 CLI mode handling or explicit JIT gate is missing.'

    Assert-M9A 'Milestone 9A remains wired into the inherited combined test runner' (
        $testRunnerText -match 'Test-Milestone9A\.ps1'
    ) 'Test.ps1 is not wired to Milestone 9A.'

    $bundleManifest = Get-Content -LiteralPath $stage8c2ManifestPath -Raw | ConvertFrom-Json
    $stage2Hash = [string]$bundleManifest.Bootstrap.Stage2SHA256
    $stage3Hash = [string]$bundleManifest.Bootstrap.Stage3SHA256
    Assert-M9A 'Stage1 -> Stage2 -> Stage3 fixed point remains valid with Milestone 9A module included' (
        $bundleManifest.Bootstrap.SourceBundle.ModuleCount -eq 11 -and
        -not [string]::IsNullOrWhiteSpace($stage2Hash) -and
        $stage2Hash -ceq $stage3Hash -and
        [bool]$bundleManifest.Bootstrap.FixedPointSHA256Equal
    ) ('Stage2=' + $stage2Hash + '; Stage3=' + $stage3Hash)

    $source = Join-Path $evidenceRoot 'm9a-positive-control-flow.sharnou'
    $stage0Aot = Join-Path $evidenceRoot 'Stage0-AOT.exe'
    $stage0JitImage = Join-Path $evidenceRoot 'Stage0-JIT-inmemory-image.exe'
    $stage3Aot = Join-Path $evidenceRoot 'Stage3-AOT.exe'
    $positiveSource = @'
fn plusOne(value: Integer): Integer { return value + 1; }
let answer: Integer = plusOne(41);
print(answer);
'@
    [IO.File]::WriteAllText($source,$positiveSource,$utf8NoBom)

    $stage0Build = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$source,'-Output',$stage0Aot,'-EmitMode','AOT') -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 AOT compilation' -Result $stage0Build
    if (-not (Test-Path -LiteralPath $stage0Aot -PathType Leaf)) { throw 'Stage0 AOT compiler did not emit the fixture PE.' }
    $stage0Pe = Get-M9APeInfo -Path $stage0Aot
    $stage0Unwind = Get-M9AUnwindFingerprint -Image $stage0Pe
    Assert-M9A 'Stage0 AOT emits the six-section AMD64 PE32+ image and validated sorted unwind metadata' (
        (($stage0Pe.SectionNames -join ',') -ceq '.text,.rdata,.idata,.reloc,.pdata,.xdata') -and
        $stage0Pe.Machine -eq 0x8664 -and
        $stage0Unwind.Count -gt 0
    ) ('UnwindRecords=' + $stage0Unwind.Count)
    $peVerify0 = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$stage0Aot) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage0 AOT PE verification' -Result $peVerify0

    $stage0Run = Invoke-M9AProcess -Executable $stage0Aot -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage0 AOT fixture execution' -Result $stage0Run

    $stage0Jit = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$source,'-EmitMode','JIT','-JitEvidencePath',$stage0JitImage) -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 in-memory native JIT execution' -Result $stage0Jit
    if (-not (Test-Path -LiteralPath $stage0JitImage -PathType Leaf)) { throw 'Stage0 JIT did not preserve its in-memory image evidence copy.' }
    Assert-M9A 'Stage0 AOT and JIT stdout and exit code are identical' (
        $stage0Run.ExitCode -eq $stage0Jit.ExitCode -and
        $stage0Run.StdOut -ceq $stage0Jit.StdOut -and
        $stage0Run.StdErr -ceq $stage0Jit.StdErr
    ) ('AOT=[' + $stage0Run.StdOut + '] JIT=[' + $stage0Jit.StdOut + ']')
    $jitPe = Get-M9APeInfo -Path $stage0JitImage
    $jitUnwind = Get-M9AUnwindFingerprint -Image $jitPe
    $stage0Pdata = [IO.File]::ReadAllBytes($stage0Aot)
    $jitPdataHash = $jitUnwind.Fingerprint
    Assert-M9A 'Stage0 JIT image preserves identical .pdata/.xdata unwind records to Stage0 AOT' (
        $stage0Unwind.Fingerprint -ceq $jitUnwind.Fingerprint -and
        $stage0Unwind.Count -eq $jitUnwind.Count
    ) ('AOT=' + $stage0Unwind.Fingerprint + '; JIT=' + $jitPdataHash)
    $jitVerify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$stage0JitImage) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage0 JIT evidence PE verification' -Result $jitVerify

    $stage3Build = Invoke-M9AProcess -Executable $stage3Path -Arguments @($source,$stage3Aot) -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage3 AOT compilation' -Result $stage3Build
    if (-not (Test-Path -LiteralPath $stage3Aot -PathType Leaf)) { throw 'Stage3 AOT compiler did not emit the fixture PE.' }
    $stage3Pe = Get-M9APeInfo -Path $stage3Aot
    $stage3Unwind = Get-M9AUnwindFingerprint -Image $stage3Pe
    $stage3Verify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$stage3Aot) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage3 AOT PE verification' -Result $stage3Verify
    $stage3Run = Invoke-M9AProcess -Executable $stage3Aot -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage3 AOT fixture execution' -Result $stage3Run
    Assert-M9A 'Stage0/Stage3 AOT stdout and exit code match' (
        $stage0Run.ExitCode -eq $stage3Run.ExitCode -and
        $stage0Run.StdOut -ceq $stage3Run.StdOut -and
        $stage0Run.StdErr -ceq $stage3Run.StdErr
    ) ('Stage0=[' + $stage0Run.StdOut + '] Stage3=[' + $stage3Run.StdOut + ']')
    Assert-M9A 'Stage0/Stage3 AOT .pdata/.xdata unwind semantics match' (
        $stage0Unwind.Fingerprint -ceq $stage3Unwind.Fingerprint -and
        $stage0Unwind.Count -eq $stage3Unwind.Count
    ) ('Stage0=' + $stage0Unwind.Fingerprint + '; Stage3=' + $stage3Unwind.Fingerprint)

    . $jitRuntimePath
    $badImport = [byte[]]$stage0Pe.Bytes.Clone()
    $badImportDescriptor = Get-M9ARvaOffset -Image $stage0Pe -Rva $stage0Pe.ImportRva -Length 20
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]($stage0Pe.SizeOfImage+16)),0,$badImport,$badImportDescriptor+12,4)
    $importRejected = $false
    try { $null = Invoke-SharnouJitImage -Image $badImport } catch { $importRejected = ($_.Exception.Message -match 'import string') }
    Assert-M9A 'JIT loader fails closed on malformed/unresolved DLL import metadata' $importRejected

    $badSymbol = [byte[]]$stage0Pe.Bytes.Clone()
    $lookupRva = Get-M9AU32 -Bytes $stage0Pe.Bytes -Offset ($badImportDescriptor + 0)
    $lookupOffset = Get-M9ARvaOffset -Image $stage0Pe -Rva ([int]$lookupRva) -Length 8
    $hintNameRva = Get-M9AU32 -Bytes $stage0Pe.Bytes -Offset $lookupOffset
    $hintNameOffset = Get-M9ARvaOffset -Image $stage0Pe -Rva ([int]$hintNameRva) -Length 3
    $badSymbol[$hintNameOffset + 2] = [byte][char]'X'
    $symbolRejected = $false
    try { $null = Invoke-SharnouJitImage -Image $badSymbol } catch { $symbolRejected = ($_.Exception.Message -match 'could not resolve') }
    Assert-M9A 'JIT loader fails closed on an unresolved named Win64 import' $symbolRejected

    $badUnwind = [byte[]]$stage0Pe.Bytes.Clone()
    $firstPdata = Get-M9ARvaOffset -Image $stage0Pe -Rva $stage0Pe.ExceptionRva -Length 12
    $firstUnwindRva = [int](Get-M9AU32 -Bytes $stage0Pe.Bytes -Offset ($firstPdata+8))
    $firstUnwindOffset = Get-M9ARvaOffset -Image $stage0Pe -Rva $firstUnwindRva -Length 4
    $badUnwind[$firstUnwindOffset] = 2
    $unwindRejected = $false
    try { $null = Invoke-SharnouJitImage -Image $badUnwind } catch { $unwindRejected = ($_.Exception.Message -match 'UNWIND_INFO') }
    Assert-M9A 'JIT loader fails closed on malformed Version 1 .xdata metadata' $unwindRejected

    $invalidIr = Join-Path $evidenceRoot 'invalid-typed-ir.json'
    $invalidIrSentinel = Join-Path $evidenceRoot 'invalid-typed-ir.must-not-exist.exe'
    [IO.File]::WriteAllText($invalidIr,'{}',$utf8NoBom)
    $invalidIrResult = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$source,'-Output',$invalidIrSentinel,'-VerifyIRJsonPath',$invalidIr) -TimeoutMilliseconds 120000
    Assert-M9A 'Verify-TypedIR fails closed on malformed injected ModuleIR before code generation' (-not $invalidIrResult.TimedOut -and $invalidIrResult.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidIrSentinel))

    $invalidSource = Join-Path $evidenceRoot 'm9a-negative-invalid-source.sharnou'
    [IO.File]::WriteAllText($invalidSource,'let invalid: Integer = ;',$utf8NoBom)
    $invalidStage0Aot = Join-Path $evidenceRoot 'invalid-stage0-aot.must-not-exist.exe'
    $invalidStage0AotResult = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$invalidSource,'-Output',$invalidStage0Aot,'-EmitMode','AOT') -TimeoutMilliseconds 120000
    Assert-M9A 'Invalid source fails closed in Stage0 AOT mode' (-not $invalidStage0AotResult.TimedOut -and $invalidStage0AotResult.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidStage0Aot))

    $invalidStage0JitResult = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$invalidSource,'-EmitMode','JIT') -TimeoutMilliseconds 120000
    Assert-M9A 'Invalid source fails closed in Stage0 JIT mode' (-not $invalidStage0JitResult.TimedOut -and $invalidStage0JitResult.ExitCode -ne 0)

    $invalidStage3Aot = Join-Path $evidenceRoot 'invalid-stage3-aot.must-not-exist.exe'
    $invalidStage3AotResult = Invoke-M9AProcess -Executable $stage3Path -Arguments @($invalidSource,$invalidStage3Aot) -TimeoutMilliseconds 120000
    Assert-M9A 'Invalid source fails closed in self-hosted Stage3 AOT mode' (-not $invalidStage3AotResult.TimedOut -and $invalidStage3AotResult.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidStage3Aot))

    $invalidStage3JitResult = Invoke-M9AProcess -Executable $stage3Path -Arguments @('--emit-mode=jit',$invalidSource) -TimeoutMilliseconds 120000
    Assert-M9A 'Invalid source is rejected before the deferred Stage3 JIT backend' (-not $invalidStage3JitResult.TimedOut -and $invalidStage3JitResult.ExitCode -ne 0 -and $invalidStage3JitResult.ExitCode -ne 22)

    $validStage3JitResult = Invoke-M9AProcess -Executable $stage3Path -Arguments @('--emit-mode=jit',$source) -TimeoutMilliseconds 120000
    Assert-M9A 'Stage3 JIT request fails closed without AOT fallback' (
        -not $validStage3JitResult.TimedOut -and
        $validStage3JitResult.ExitCode -eq 22 -and
        $validStage3JitResult.StdOut -match 'native JIT execution is unavailable' -and
        -not (Test-Path -LiteralPath (Join-Path $evidenceRoot 'stage3-jit-fallback.exe'))
    )
    Record-M9ADeferred -Name 'Self-hosted Stage3 native JIT execution' -Detail 'The Stage1 frontend and PE/AOT linker are self-hosted, but a native position-independent in-memory entry ABI, import binder and dynamic unwind-registration backend are not yet implemented in Compiler/JitRuntime.sharnou. The CLI therefore rejects JIT with exit 22 and never falls back to AOT.'

    $manifest = Get-Content -LiteralPath $stage8c2ManifestPath -Raw | ConvertFrom-Json
    $summary = [ordered]@{
        Schema='Sharnou.Milestone9A.Evidence.v1'
        Result='DEFER'
        Passed=$script:Passed
        Failed=$script:Failed
        Deferred=$script:Deferred
        Stage0AOT=[pscustomobject]@{SHA256=(Get-FileHash -LiteralPath $stage0Aot -Algorithm SHA256).Hash;RuntimeExit=$stage0Run.ExitCode;StdOut=$stage0Run.StdOut}
        Stage0JIT=[pscustomobject]@{EvidenceImageSHA256=(Get-FileHash -LiteralPath $stage0JitImage -Algorithm SHA256).Hash;RuntimeExit=$stage0Jit.ExitCode;StdOut=$stage0Jit.StdOut}
        Stage3AOT=[pscustomobject]@{SHA256=(Get-FileHash -LiteralPath $stage3Aot -Algorithm SHA256).Hash;RuntimeExit=$stage3Run.ExitCode;StdOut=$stage3Run.StdOut}
        Stage2SHA256=[string]$manifest.Bootstrap.Stage2SHA256
        Stage3SHA256=[string]$manifest.Bootstrap.Stage3SHA256
        FixedPointSHA256Equal=[bool]$manifest.Bootstrap.FixedPointSHA256Equal
        Unwind=[pscustomobject]@{Stage0Count=$stage0Unwind.Count;Stage0Fingerprint=$stage0Unwind.Fingerprint;Stage3Count=$stage3Unwind.Count;Stage3Fingerprint=$stage3Unwind.Fingerprint}
        Checks=@($script:Records)
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9a-evidence.json'),($summary | ConvertTo-Json -Depth 24),$utf8NoBom)
    Write-Host ('Milestone 9A: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed, ' + $script:Deferred + ' deferred.') -ForegroundColor Green
    Write-Warning 'Milestone 9A disposition: DEFER / NOT ACCEPTED. Stage0 AOT/JIT and Stage3 AOT are qualified by this suite; self-hosted Stage3 native JIT remains an explicit implementation gate.'
} catch {
    $script:Failed++
    try {
        [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9a-failure.txt'),($_ | Out-String),$utf8NoBom)
    } catch {}
    Write-Host ('Milestone 9A: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed, ' + $script:Deferred + ' deferred.') -ForegroundColor Red
    throw
}
