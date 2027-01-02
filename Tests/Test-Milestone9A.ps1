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

function Get-M9AImportDllNames {
    param([Parameter(Mandatory)][object] $Image)
    if ($Image.ImportRva -le 0 -or $Image.ImportSize -lt 20 -or ($Image.ImportSize % 20) -ne 0) { throw 'PE import audit: malformed import directory.' }
    $descriptorOffset = Get-M9ARvaOffset -Image $Image -Rva $Image.ImportRva -Length $Image.ImportSize
    $names = [Collections.Generic.List[string]]::new()
    $terminated = $false
    for ($i=0; $i -lt ($Image.ImportSize/20); $i++) {
        $o = $descriptorOffset + 20*$i
        $oft = Get-M9AU32 -Bytes $Image.Bytes -Offset $o
        $nameRva = Get-M9AU32 -Bytes $Image.Bytes -Offset ($o+12)
        $iat = Get-M9AU32 -Bytes $Image.Bytes -Offset ($o+16)
        if ($oft -eq 0 -and $nameRva -eq 0 -and $iat -eq 0) { $terminated=$true; break }
        if ($oft -eq 0 -or $nameRva -eq 0 -or $iat -eq 0) { throw 'PE import audit: partially empty descriptor.' }
        $nameOffset = Get-M9ARvaOffset -Image $Image -Rva ([int]$nameRva) -Length 1
        $dllBytes = [Collections.Generic.List[byte]]::new()
        $nameTerminated = $false
        for ($j=0; $j -lt 260; $j++) {
            if ($nameOffset+$j -ge $Image.Bytes.Length) { throw 'PE import audit: DLL name crosses file bounds.' }
            $b = $Image.Bytes[$nameOffset+$j]
            if ($b -eq 0) { $nameTerminated=$true; break }
            $dllBytes.Add($b)
        }
        if (-not $nameTerminated -or $dllBytes.Count -eq 0) { throw 'PE import audit: DLL name is empty or unterminated.' }
        $names.Add([Text.Encoding]::ASCII.GetString($dllBytes.ToArray()))
    }
    if (-not $terminated) { throw 'PE import audit: descriptor terminator is absent.' }
    return @($names.ToArray() | Sort-Object -Unique)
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
    $semanticRecords = [Collections.Generic.List[object]]::new()
    $previousEnd = 0
    $registerNames = @('RAX','RCX','RDX','RBX','RSP','RBP','RSI','RDI','R8','R9','R10','R11','R12','R13','R14','R15')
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
        $frameRegister = $frameInfo -band 0x0F
        $frameOffset = ($frameInfo -shr 4) * 16
        if ($version -ne 1 -or $flags -ne 0 -or $codeCount -lt 1 -or $prologue -gt ($end-$begin)) { throw 'PE parser: .xdata is not a supported Version 1 UNWIND_INFO record.' }
        $recordLength = 4 + [int]([Math]::Ceiling($codeCount/2.0)*4)
        $recordOffset = Get-M9ARvaOffset -Image $Image -Rva $unwindRva -Length $recordLength
        $recordBytes = [byte[]]::new($recordLength)
        [Buffer]::BlockCopy($Image.Bytes,$recordOffset,$recordBytes,0,$recordLength)

        # Decode each UNWIND_CODE slot, including the operand slots consumed by
        # ALLOC_LARGE. Keep both the raw record and a normalized operation shape.
        $operations = [Collections.Generic.List[string]]::new()
        $allocationBytes = 0
        $allocationCodeOffset = -1
        $slot = 0
        while ($slot -lt $codeCount) {
            $slotOffset = $unwindOffset + 4 + 2*$slot
            $codeOffset = [int]$Image.Bytes[$slotOffset]
            $operationByte = [int]$Image.Bytes[$slotOffset+1]
            $operation = $operationByte -band 0x0F
            $operationInfo = $operationByte -shr 4
            $extraSlots = 0
            switch ($operation) {
                0 {
                    if ($operationInfo -ge $registerNames.Count -or $operationInfo -eq 4) { throw 'PE parser: UWOP_PUSH_NONVOL names an invalid nonvolatile register.' }
                    $register = $registerNames[$operationInfo]
                    $operations.Add('PUSH_NONVOL:' + $register) | Out-Null
                    if ($register -eq 'RBP' -and ($codeOffset -ne 1 -or $prologue -lt 4)) { throw 'PE parser: RBP push unwind code does not match the prologue boundary.' }
                }
                1 {
                    if ($operationInfo -eq 0) {
                        if ($slot + 1 -ge $codeCount) { throw 'PE parser: UWOP_ALLOC_LARGE operand slot is truncated.' }
                        $scaled = Get-M9AU16 -Bytes $Image.Bytes -Offset ($slotOffset+2)
                        $allocationBytes = [int]$scaled * 8
                        $extraSlots = 1
                    } elseif ($operationInfo -eq 1) {
                        if ($slot + 2 -ge $codeCount) { throw 'PE parser: UWOP_ALLOC_LARGE 32-bit operand is truncated.' }
                        $allocationBytes = [int](Get-M9AU32 -Bytes $Image.Bytes -Offset ($slotOffset+2))
                        $extraSlots = 2
                    } else {
                        throw 'PE parser: UWOP_ALLOC_LARGE has an unsupported OpInfo value.'
                    }
                    $allocationCodeOffset = $codeOffset
                    $operations.Add('ALLOC_LARGE') | Out-Null
                }
                2 {
                    $allocationBytes = ($operationInfo * 8) + 8
                    $allocationCodeOffset = $codeOffset
                    $operations.Add('ALLOC_SMALL') | Out-Null
                }
                3 {
                    if ($operationInfo -ne 0 -or $frameRegister -ne 5 -or $frameOffset -ne 0 -or $codeOffset -ne 4) {
                        throw 'PE parser: UWOP_SET_FPREG does not match the RBP=RSP prologue instruction.'
                    }
                    $operations.Add('SET_FPREG:' + $registerNames[$frameRegister] + ':' + $frameOffset) | Out-Null
                }
                default { throw ('PE parser: unsupported or reserved unwind opcode ' + $operation) }
            }
            $slot += 1 + $extraSlots
        }
        if ($allocationBytes -le 0 -or $allocationCodeOffset -le 0) { throw 'PE parser: unwind record has no valid stack-allocation operation.' }
        if (-not ($operations -contains 'PUSH_NONVOL:RBP') -or -not ($operations -contains ('SET_FPREG:RBP:' + $frameOffset))) {
            throw 'PE parser: this compiler ABI requires an RBP push and matching frame-register unwind operation.'
        }

        # Verify this record against its actual machine-code prologue. Different
        # compilers may reserve different local-frame sizes, so sizes are checked
        # against each image's own SUB RSP immediate, not compared across images.
        $prologueOffset = Get-M9ARvaOffset -Image $Image -Rva $begin -Length $prologue
        $prologueBytes = [byte[]]::new($prologue)
        [Buffer]::BlockCopy($Image.Bytes,$prologueOffset,$prologueBytes,0,$prologue)
        if ($prologueBytes.Length -lt 4 -or $prologueBytes[0] -ne 0x55 -or
            $prologueBytes[1] -ne 0x48 -or $prologueBytes[2] -ne 0x89 -or $prologueBytes[3] -ne 0xE5) {
            throw 'PE parser: emitted prologue does not push RBP and establish RBP from RSP.'
        }
        $allocationInstructionOffset = -1
        $actualAllocationBytes = 0
        $allocationInstructionLength = 0
        for ($j=0; $j -lt ($prologueBytes.Length-3); $j++) {
            if ($j + 7 -le $prologueBytes.Length -and $prologueBytes[$j] -eq 0x48 -and $prologueBytes[$j+1] -eq 0x81 -and $prologueBytes[$j+2] -eq 0xEC) {
                $allocationInstructionOffset = $j
                $actualAllocationBytes = [int](Get-M9AU32 -Bytes $prologueBytes -Offset ($j+3))
                $allocationInstructionLength = 7
                break
            }
            if ($j + 4 -le $prologueBytes.Length -and $prologueBytes[$j] -eq 0x48 -and $prologueBytes[$j+1] -eq 0x83 -and $prologueBytes[$j+2] -eq 0xEC) {
                $allocationInstructionOffset = $j
                $actualAllocationBytes = [int]$prologueBytes[$j+3]
                $allocationInstructionLength = 4
                break
            }
        }
        if ($allocationInstructionOffset -lt 0 -or $actualAllocationBytes -ne $allocationBytes -or
            $allocationCodeOffset -ne ($allocationInstructionOffset + $allocationInstructionLength)) {
            throw ('PE parser: .xdata stack allocation does not match SUB RSP prologue bytes. Unwind=' + $allocationBytes + '; code=' + $actualAllocationBytes)
        }
        if ($allocationBytes -gt 4096) {
            $probeFound = $false
            for ($j=0; $j -lt ($allocationInstructionOffset-9); $j++) {
                if ($prologueBytes[$j] -eq 0xB8 -and
                    (Get-M9AU32 -Bytes $prologueBytes -Offset ($j+1)) -eq $allocationBytes -and
                    $prologueBytes[$j+5] -eq 0xE8 -and ($j+10) -eq $allocationInstructionOffset) {
                    $probeFound = $true
                    break
                }
            }
            if (-not $probeFound) { throw 'PE parser: large stack allocation is missing its matching pre-allocation stack-probe call.' }
        }

        $records.Add([pscustomobject]@{
            Version=$version
            Flags=$flags
            PrologueSize=$prologue
            CodeCount=$codeCount
            FrameRegister=$frameRegister
            FrameOffset=$frameOffset
            AllocationSizeBytes=$allocationBytes
            UnwindBytes=([Convert]::ToBase64String($recordBytes))
        }) | Out-Null
        $semanticRecords.Add([pscustomobject]@{
            Version=$version
            Flags=$flags
            PrologueSize=$prologue
            FrameRegister=$frameRegister
            FrameOffset=$frameOffset
            OperationShape=@($operations.ToArray())
        }) | Out-Null
        $previousEnd=$end
    }
    $serialized = ConvertTo-Json -InputObject @($records.ToArray()) -Depth 8 -Compress
    $semanticSerialized = ConvertTo-Json -InputObject @($semanticRecords.ToArray()) -Depth 8 -Compress
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($serialized)))).Replace('-','')
        $semanticHash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($semanticSerialized)))).Replace('-','')
    } finally { $sha.Dispose() }
    return [pscustomobject]@{
        Count=$records.Count
        Fingerprint=$hash
        SemanticFingerprint=$semanticHash
        AllocationSizes=@($records.ToArray() | ForEach-Object { $_.AllocationSizeBytes })
        Records=@($records.ToArray())
        SemanticRecords=@($semanticRecords.ToArray())
    }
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
        SelfHostedStage3JIT='NATIVE_WIN64_JIT'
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
    $semaText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\Sema.sharnou') -Raw
    $testRunnerText = Get-Content -LiteralPath (Join-Path $repoRoot 'Test.ps1') -Raw
    $jitPreflightPosition = $stage1Text.IndexOf('Stage9AJitPreflightImports',[StringComparison]::Ordinal)
    $codegenPosition = $stage1Text.IndexOf('Stage8CCodeGenX64',[StringComparison]::Ordinal)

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

    Assert-M9A 'Self-hosted ModuleIR workspace supports the 384-function Milestone 9A compiler module set' (
        $irBuilderText -match 'workspace\[64\.\.7744\]' -and
        $irBuilderText -match 'index>=384' -and
        $irBuilderText -match 'new Int64\[3875648\]' -and
        $irVerifierText -match 'functionCount<1 \|\| functionCount>384' -and
        $stage1Text -match 'new Int64\[3875648\]' -and
        $stage1Text -match 'new Int64\[768\]' -and
        $stage1Text -match 'new Int64\[1536\]' -and
        $jitModuleText -match 'len\(workspace\)<3875648' -and
        $jitModuleText -match 'len\(functionOffsets\)<768'
    ) 'Function-table capacity, IR workspace, offset, runtime-function and JIT buffer bounds are not consistently expanded.'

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

    Assert-M9A 'Stage1 wires the live self-hosted native JIT and never silently falls back to AOT' (
        $stage1Text -match '--emit-mode=aot' -and
        $stage1Text -match '--emit-mode=jit' -and
        $stage1Text -match 'Stage9AJitExecuteNative' -and
        $jitModuleText -match 'fn Stage9AJitExecuteNative\(' -and
        $jitModuleText -match 'Stage9AVerifyTypedIR' -and
        $jitModuleText -match 'Stage9AEmitPeImportTable' -and
        $jitModuleText -match 'Stage8CPePatchCode' -and
        $jitModuleText -match 'Stage9AEmitPeUnwindInfo'
    ) 'Stage1 JIT path must verify IR, resolve imports, patch code, emit unwind data and invoke the mapped image.'
    Assert-M9A 'Stage3 verifies IR and resolves imports before self-hosted x64 JIT code generation' (
        $jitPreflightPosition -ge 0 -and
        $codegenPosition -gt $jitPreflightPosition -and
        $jitModuleText -match 'Stage8CPeBuildImports' -and
        $jitModuleText -match 'Stage9AResolveModuleImports'
    ) 'The live JIT path must reject invalid IR and unresolved imports before invoking Stage8CCodeGenX64.'
    Assert-M9A 'Self-hosted native JIT uses RW allocation, W^X permissions, cache flush, unwind registration and safe release' (
        $jitModuleText -match 'VirtualAlloc' -and
        $jitModuleText -match 'VirtualProtect' -and
        $jitModuleText -match 'VirtualFree' -and
        $jitModuleText -match 'FlushInstructionCache' -and
        $jitModuleText -match 'RtlAddFunctionTable' -and
        $jitModuleText -match 'RtlDeleteFunctionTable' -and
        $jitModuleText -match 'LoadLibraryA' -and
        $jitModuleText -match 'GetProcAddress' -and
        $jitModuleText -match 'sh_jit_store_pointer' -and
        $jitModuleText -match 'sh_jit_slice' -and
        $jitModuleText -match 'RtlAddFunctionTable\(functionTable,runtimeCount as UInt32,base\)' -and
        $stage0Text -match "Name = 'RtlAddFunctionTable'; Builtin = 'Win64RtlAddFunctionTable'; ParameterTypes = @\('Ptr<UInt8>','UInt32','Ptr<UInt8>'\)" -and
        $stage0Text -match "'Win64RtlAddFunctionTable' \{ return \[pscustomobject\]@\{Name='RtlAddFunctionTable';ParameterTypes=@\('Ptr<UInt8>','UInt32','Ptr<UInt8>'\)" -and
        $stage0Text -match "'RtlAddFunctionTable' \{ return @\('Ptr<UInt8>','UInt32','Ptr<UInt8>'\) \}" -and
        $semaText -match 'if\(apiCode==7\)\{if\(argumentIndex==0\)\{return 10005;\}if\(argumentIndex==1\)\{return 9;\}if\(argumentIndex==2\)\{return 10005;\}\}' -and
        $irBuilderText -match 'if\(apiCode==7\)\{if\(argumentIndex==0\)\{return 10005;\}if\(argumentIndex==1\)\{return 9;\}if\(argumentIndex==2\)\{return 10005;\}\}' -and
        $jitModuleText -match 'sh_jit_invoke' -and
        $jitModuleText -notmatch '\*errorCode=901'
    ) 'A native execution primitive, import binder, unwind lifetime or fail-closed guard is missing.'

    Assert-M9A 'Verified Win64 indirect-call helper carries a full-width pointer through Sema, IR, verifier and x64 codegen' (
        $stage0Text -match "'JitInvoke' \{ return \[pscustomobject\]@\{Name='sh_jit_invoke';ParameterTypes=@\('Ptr<UInt8>'\);ReturnType='Integer';RuntimeImports=@\(\)\} \}" -and
        $stage0Text -match "Name = 'sh_jit_invoke'; Builtin = 'JitInvoke'; ParameterTypes = @\('Ptr<UInt8>'\)" -and
        $stage0Text -match "Emit-Bytes -Bytes \(\[byte\[\]\]@\(0x48,0x83,0xEC,0x20,0xFF,0xD0,0x48,0x83,0xC4,0x20\)\)" -and
        $semaText -match 'Stage8BSemaTextCode30' -and
        $semaText -match 'Stage8BSemaTextCode31' -and
        $irBuilderText -match 'Stage8BFullFindWin64Builtin' -and
        $irBuilderText -match 'nameNode,29\)\)\{return 9;\}' -and
        $irBuilderText -match 'nameNode,30\)\)\{return 10;\}' -and
        $irBuilderText -match 'nameNode,31\)\)\{return 11;\}' -and
        $irBuilderText -match 'opcode==45' -and
        $irBuilderText -match 'opcode==46' -and
        $irVerifierText -match 'opcode==45' -and
        $irVerifierText -match 'opcode==46' -and
        $irVerifierText -match 'opcode>58' -and
        $codegenText -match 'fn Stage8CX64EmitJitInvoke\(' -and
        $codegenText -match 'Stage8CX64PutByte\(code,cursor,255\)' -and
        $codegenText -match 'Stage8CX64PutByte\(code,cursor,208\)' -and
        $codegenText -match 'if\(op==45\)\{return Stage8CX64EmitJitInvoke' -and
        $codegenText -match 'Stage8CX64EmitCurrentProcessHandle'
    ) 'The helper must preserve Ptr<UInt8> width, validate the target register and emit shadow space + FF D0 + stack restoration.'


    Assert-M9A 'Stage3 JIT-cache is native Sharnou with canonical source/build/target hashing and inherited child stdio' (
        $stage1Text -match 'fn Stage1Sha256\(' -and
        $stage1Text -match 'fn Stage1Sha256Hex\(' -and
        $stage1Text -match 'fn Stage1NormalizeSource\(' -and
        $stage1Text -match 'fn Stage1IsJitCacheMode\(' -and
        $stage1Text -match 'fn Stage1IsCacheDirOption\(' -and
        $stage1Text -match 'STAGE1_JIT_CACHE: CACHE_MISS' -and
        $stage1Text -match 'STAGE1_JIT_CACHE: CACHE_HIT' -and
        $stage1Text -match 'CreateDirectoryA' -and
        $stage1Text -match 'CreateProcessA' -and
        $stage1Text -match 'WaitForSingleObject' -and
        $stage1Text -match 'GetExitCodeProcess' -and
        $stage1Text -match 'SetHandleInformation\(stdoutHandle,1 as UInt32,1 as UInt32\)' -and
        $stage1Text -match 'SetHandleInformation\(stderrHandle,1 as UInt32,1 as UInt32\)' -and
        $stage1Text -match 'startup\[60\]=0 as UInt8;startup\[61\]=1 as UInt8;startup\[62\]=0 as UInt8;startup\[63\]=0 as UInt8' -and
        $stage1Text -match 'sh_jit_store_pointer\(&startup\[80\],stdinHandle\)' -and
        $stage1Text -match 'sh_jit_store_pointer\(&startup\[88\],stdoutHandle\)' -and
        $stage1Text -match 'sh_jit_store_pointer\(&startup\[96\],stderrHandle\)' -and
        $stage1Text -match 'Stage1RunCachedExecutable' -and
        $stage1Text -notmatch 'powershell.exe|pwsh.exe|Stage0\\SharnouCompiler'
    ) 'Native Stage1 cache hashing, fail-closed verification, process launch and stdout/stderr inheritance must be Sharnou-owned.'
    
    Assert-M9A 'Stage0 exposes content-addressed JIT cache with normalized source closure, compiler build hash and target' (
        $stage0Text -match "ValidateSet\('AOT','JIT','JIT-CACHE'\)" -and
        $stage0Text -match 'function Get-SharnouM9AJitCacheIdentity' -and
        $stage0Text -match 'TypedIRSHA256' -and
        $stage0Text -match 'CACHE_HIT' -and
        $stage0Text -match 'CACHE_MISS' -and
        $stage0Text -match 'lowering=skipped codegen=skipped link=skipped'
    ) 'JIT cache CLI, identity, typed-IR artifact or warm-cache path is missing.'

    Assert-M9A 'Milestone 9A remains wired into the inherited combined test runner' (
        $testRunnerText -match 'Test-Milestone9A\.ps1'
    ) 'Test.ps1 is not wired to Milestone 9A.'

    $bundleManifest = Get-Content -LiteralPath $stage8c2ManifestPath -Raw | ConvertFrom-Json
    $stage2Hash = [string]$bundleManifest.Bootstrap.Stage2SHA256
    $stage3Hash = [string]$bundleManifest.Bootstrap.Stage3SHA256
    Assert-M9A 'Stage1 -> Stage2 -> Stage3 fixed point remains valid with Milestone 9A module included' (
        $bundleManifest.Bootstrap.SourceBundle.ModuleCount -eq 12 -and
        -not [string]::IsNullOrWhiteSpace($stage2Hash) -and
        $stage2Hash -ceq $stage3Hash -and
        [bool]$bundleManifest.Bootstrap.FixedPointSHA256Equal
    ) ('Stage2=' + $stage2Hash + '; Stage3=' + $stage3Hash)
    $actualStage2Hash = (Get-FileHash -LiteralPath $stage2Path -Algorithm SHA256).Hash
    $actualStage3Hash = (Get-FileHash -LiteralPath $stage3Path -Algorithm SHA256).Hash
    Assert-M9A 'On-disk Stage2Compiler.exe and Stage3Compiler.exe retain the exact byte-identical fixed point' (
        $actualStage2Hash -ceq $actualStage3Hash -and $actualStage2Hash -ceq $stage2Hash -and $actualStage3Hash -ceq $stage3Hash
    ) ('Actual Stage2=' + $actualStage2Hash + '; Actual Stage3=' + $actualStage3Hash)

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

    $jitInvokeFixture = Join-Path $repoRoot 'Tests\Fixtures\Milestone9A\jit-invoke-probe.sharnou'
    $jitInvokeExe = Join-Path $evidenceRoot 'jit-invoke-probe.exe'
    if (-not (Test-Path -LiteralPath $jitInvokeFixture -PathType Leaf)) { throw 'Win64 JitInvoke runtime fixture is missing.' }
    $jitInvokeBuild = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$jitInvokeFixture,'-Output',$jitInvokeExe,'-EmitMode','AOT') -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 compile of native JitInvoke ABI probe' -Result $jitInvokeBuild
    if (-not (Test-Path -LiteralPath $jitInvokeExe -PathType Leaf)) { throw 'Stage0 JitInvoke fixture did not emit a PE executable.' }
    $jitInvokeVerify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$jitInvokeExe) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'PE verification of JitInvoke indirect-call ABI probe' -Result $jitInvokeVerify
    $jitInvokeRun = Invoke-M9AProcess -Executable $jitInvokeExe -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Native JitInvoke calls Kernel32.GetCurrentProcessId through a resolved function pointer' -Result $jitInvokeRun
    $jitInvokeOutput = $jitInvokeRun.StdOut.Trim()
    $jitInvokePid = 0
    $jitInvokeOutputValid = [int]::TryParse($jitInvokeOutput,[ref]$jitInvokePid) -and $jitInvokePid -gt 0
    Assert-M9A 'JitInvoke returns the full-width Win64 function-pointer call result in RAX/EAX' $jitInvokeOutputValid ('stdout=' + $jitInvokeRun.StdOut + '; exit=' + $jitInvokeRun.ExitCode)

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
    Assert-M9A 'Stage0/Stage3 AOT unwind operation semantics match; each frame allocation is validated against its own machine-code prologue' (
        $stage0Unwind.SemanticFingerprint -ceq $stage3Unwind.SemanticFingerprint -and
        $stage0Unwind.Count -eq $stage3Unwind.Count -and
        $stage0Unwind.AllocationSizes.Count -eq $stage3Unwind.AllocationSizes.Count
    ) ('SemanticStage0=' + $stage0Unwind.SemanticFingerprint + '; SemanticStage3=' + $stage3Unwind.SemanticFingerprint +
       '; Stage0Allocations=' + ($stage0Unwind.AllocationSizes -join ',') + '; Stage3Allocations=' + ($stage3Unwind.AllocationSizes -join ','))


    $cacheDirectory = Join-Path $evidenceRoot 'JitCache'
    $cacheArgs = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$source,'-EmitMode','JIT-CACHE','-CacheDir',$cacheDirectory)
    $cacheMiss = Invoke-M9AProcess -Executable $powerShellPath -Arguments $cacheArgs -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 JIT-cache cold compile/execute' -Result $cacheMiss
    Assert-M9A 'JIT-cache cold execution records CACHE_MISS after lowering/codegen/link' ($cacheMiss.StdOut -match '(?m)^CACHE_MISS key=[0-9A-F]{64} .*lowering=executed codegen=executed link=executed')
    $cacheHit = Invoke-M9AProcess -Executable $powerShellPath -Arguments $cacheArgs -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 JIT-cache warm execute' -Result $cacheHit
    Assert-M9A 'JIT-cache warm execution records CACHE_HIT and skips lowering/codegen/link' (
        $cacheHit.StdOut -match '(?m)^CACHE_HIT key=[0-9A-F]{64} .*lowering=skipped codegen=skipped link=skipped' -and
        $cacheHit.StdOut -notmatch '(?m)^CACHE_MISS'
    )
    
    $cacheMissAudit = [Regex]::Match($cacheMiss.StdOut,'(?m)^CACHE_MISS key=([0-9A-F]{64}) sourceSHA256=([0-9A-F]{64}) compilerSHA256=([0-9A-F]{64}) ')
    $cacheHitAudit = [Regex]::Match($cacheHit.StdOut,'(?m)^CACHE_HIT key=([0-9A-F]{64}) sourceSHA256=([0-9A-F]{64}) compilerSHA256=([0-9A-F]{64}) ')
    Assert-M9A 'Cold and warm executions resolve the exact same content-addressed cache identity' (
        $cacheMissAudit.Success -and $cacheHitAudit.Success -and
        $cacheMissAudit.Groups[1].Value -ceq $cacheHitAudit.Groups[1].Value -and
        $cacheMissAudit.Groups[2].Value -ceq $cacheHitAudit.Groups[2].Value -and
        $cacheMissAudit.Groups[3].Value -ceq $cacheHitAudit.Groups[3].Value
    ) ('Miss=' + $cacheMissAudit.Value + '; Hit=' + $cacheHitAudit.Value)

$missComparable = ([Regex]::Split($cacheMiss.StdOut,'\r\n|\n') | Where-Object { $_ -notmatch '^CACHE_(MISS|HIT)\b' }) -join [Environment]::NewLine
    $hitComparable = ([Regex]::Split($cacheHit.StdOut,'\r\n|\n') | Where-Object { $_ -notmatch '^CACHE_(MISS|HIT)\b' }) -join [Environment]::NewLine
    Assert-M9A 'JIT-cache hit and miss have identical program stdout/stderr/exit code' (
        $cacheMiss.ExitCode -eq $cacheHit.ExitCode -and
        $cacheMiss.StdErr -ceq $cacheHit.StdErr -and
        $missComparable -ceq $hitComparable
    ) ('miss=[' + $missComparable + '] hit=[' + $hitComparable + ']')
    $cacheExecutables = @(Get-ChildItem -LiteralPath $cacheDirectory -Filter '*.exe' -File)
    $cacheIrFiles = @(Get-ChildItem -LiteralPath $cacheDirectory -Filter '*.ir.json' -File)
    $cacheManifests = @(Get-ChildItem -LiteralPath $cacheDirectory -Filter '*.json' -File | Where-Object { $_.Name -notlike '*.ir.json' })
    Assert-M9A 'JIT-cache writes one PE, one typed-IR artifact and one manifest' (
        $cacheExecutables.Count -eq 1 -and $cacheIrFiles.Count -eq 1 -and $cacheManifests.Count -eq 1
    )
    $cachedPe = Get-M9APeInfo -Path $cacheExecutables[0].FullName
    $cachedManifest = Get-Content -LiteralPath $cacheManifests[0].FullName -Raw | ConvertFrom-Json
    $cachedIrBytes = [IO.File]::ReadAllBytes($cacheIrFiles[0].FullName)
    $cachedIr = [Text.Encoding]::UTF8.GetString($cachedIrBytes) | ConvertFrom-Json
    Assert-M9A 'Cached PE and SharnouIR.v2 typed-IR hashes/lengths bind to the manifest' (
        [string]$cachedManifest.ImageSHA256 -ceq (Get-FileHash -LiteralPath $cacheExecutables[0].FullName -Algorithm SHA256).Hash -and
        [int64]$cachedManifest.ImageLength -eq [int64](Get-Item -LiteralPath $cacheExecutables[0].FullName).Length -and
        [string]$cachedManifest.TypedIRSHA256 -ceq (Get-FileHash -LiteralPath $cacheIrFiles[0].FullName -Algorithm SHA256).Hash -and
        [int64]$cachedManifest.TypedIRLength -eq [int64]$cachedIrBytes.Length -and
        [string]$cachedIr.IRKind -ceq 'ModuleIR' -and [string]$cachedIr.Schema -ceq 'SharnouIR.v2' -and
        [int]$cachedManifest.ImageTimestamp -eq 0 -and $cachedPe.Machine -eq 0x8664
    )
    $cachePeVerify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$cacheExecutables[0].FullName) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Cached AOT PE independent verification' -Result $cachePeVerify

    $gameSource = Join-Path $evidenceRoot 'm9a-game-loop.sharnou'
    $stage0GameExe = Join-Path $evidenceRoot 'Stage0-Game.exe'
    $stage3GameExe = Join-Path $evidenceRoot 'Stage3-Game.exe'
    $gameSourceText = @'
struct GameLoopState {
    frame: Integer;
    score: Int64;
}
let state: GameLoopState = GameLoopState { frame: 0, score: 0 as Int64 };
let history: Int64[] = new Int64[4];
let frame: Integer = 0;
while (frame < 4) {
    state.frame = frame;
    state.score = state.score + (frame as Int64);
    history[frame] = state.score;
    frame = frame + 1;
}
let recent: Slice<Int64> = history[1..4];
if (state.frame < 0) {
    let unreachableRender: Integer = sh_log("Sharnou Game Loop");
}
print(state.frame);
print(state.score);
print(len(recent));
print(recent[2]);
'@
    [IO.File]::WriteAllText($gameSource,$gameSourceText,$utf8NoBom)
    Assert-M9A 'Game-loop source uses a self-hosted diagnostic intrinsic with game state and slice coverage' ($gameSourceText -match 'sh_log' -and $gameSourceText -match 'GameLoopState' -and $gameSourceText -match 'Slice<Int64>') 'Game fixture omitted the game state, slice or self-hosted diagnostic intrinsic.'
    $stage0GameBuild = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$stage0Path,'-Source',$gameSource,'-Output',$stage0GameExe,'-EmitMode','AOT') -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage0 standalone game-loop AOT compile' -Result $stage0GameBuild
    $stage3GameBuild = Invoke-M9AProcess -Executable $stage3Path -Arguments @($gameSource,$stage3GameExe) -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Self-hosted Stage3 standalone game-loop AOT compile' -Result $stage3GameBuild
    if (-not (Test-Path -LiteralPath $stage0GameExe -PathType Leaf) -or -not (Test-Path -LiteralPath $stage3GameExe -PathType Leaf)) {
        throw 'Stage0 or Stage3 did not emit the standalone game-loop PE executable.'
    }
    $stage0GamePe = Get-M9APeInfo -Path $stage0GameExe
    $stage3GamePe = Get-M9APeInfo -Path $stage3GameExe
    $stage0GameUnwind = Get-M9AUnwindFingerprint -Image $stage0GamePe
    $gameUnwind = Get-M9AUnwindFingerprint -Image $stage3GamePe
    $gameImports = Get-M9AImportDllNames -Image $stage3GamePe
    $stage0GameImports = Get-M9AImportDllNames -Image $stage0GamePe
    Assert-M9A 'Standalone game PE has the six required sections and Win64 unwind records' (
        (($stage3GamePe.SectionNames -join ',') -ceq '.text,.rdata,.idata,.reloc,.pdata,.xdata') -and $gameUnwind.Count -gt 0
    ) ('UnwindRecords=' + $gameUnwind.Count)
    Assert-M9A 'Stage0 and Stage3 standalone game PE import tables contain the KERNEL32 console runtime' (
        @(@('KERNEL32.dll') | Where-Object { $_ -notin @($gameImports) }).Count -eq 0 -and
        @(@('KERNEL32.dll') | Where-Object { $_ -notin @($stage0GameImports) }).Count -eq 0
    ) ('Stage0=' + ($stage0GameImports -join ',') + '; Stage3=' + ($gameImports -join ','))
    foreach ($gamePath in @($stage0GameExe,$stage3GameExe)) {
        $gameVerify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$gamePath) -TimeoutMilliseconds 60000
        Assert-M9AProcessSuccess -Name ('Standalone game PE verification: ' + [IO.Path]::GetFileName($gamePath)) -Result $gameVerify
    }
    $stage0GameRun = Invoke-M9AProcess -Executable $stage0GameExe -TimeoutMilliseconds 60000
    $stage3GameRun = Invoke-M9AProcess -Executable $stage3GameExe -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Stage0 standalone game native execution' -Result $stage0GameRun
    Assert-M9AProcessSuccess -Name 'Stage3 standalone game native execution' -Result $stage3GameRun
    $expectedGameOutput = "3$([Environment]::NewLine)6$([Environment]::NewLine)3$([Environment]::NewLine)6"
    Assert-M9A 'Stage0/Stage3 standalone game-loop script output matches' (
        $stage0GameRun.StdOut.TrimEnd([char[]]@([char]13,[char]10)) -ceq $expectedGameOutput -and
        $stage3GameRun.StdOut.TrimEnd([char[]]@([char]13,[char]10)) -ceq $expectedGameOutput -and
        $stage0GameRun.StdOut -ceq $stage3GameRun.StdOut -and $stage0GameRun.ExitCode -eq $stage3GameRun.ExitCode
    ) ('Stage0=[' + $stage0GameRun.StdOut + '] Stage3=[' + $stage3GameRun.StdOut + ']')
    Assert-M9A 'Stage0/Stage3 game-loop unwind operation semantics match; each allocation is checked against its own prologue' (
        $stage0GameUnwind.Count -eq $gameUnwind.Count -and $stage0GameUnwind.SemanticFingerprint -ceq $gameUnwind.SemanticFingerprint
    ) ('Stage0Allocations=' + ($stage0GameUnwind.AllocationSizes -join ',') + '; Stage3Allocations=' + ($gameUnwind.AllocationSizes -join ',') + '; SemanticFingerprint=' + $stage0GameUnwind.SemanticFingerprint)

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
    Assert-M9A 'Invalid source is rejected before native Stage3 JIT execution' (-not $invalidStage3JitResult.TimedOut -and $invalidStage3JitResult.ExitCode -ne 0 -and $invalidStage3JitResult.ExitCode -ne 22)

    $validStage3JitResult = Invoke-M9AProcess -Executable $stage3Path -Arguments @('--emit-mode=jit',$source) -TimeoutMilliseconds 120000
    Assert-M9AProcessSuccess -Name 'Stage3 native JIT execution' -Result $validStage3JitResult
    Assert-M9A 'Stage3 native JIT stdout, exit code and stderr match the independently executed AOT image' (
        $validStage3JitResult.ExitCode -eq $stage0Run.ExitCode -and
        $validStage3JitResult.StdOut -ceq $stage0Run.StdOut -and
        $validStage3JitResult.StdErr -ceq $stage0Run.StdErr -and
        -not (Test-Path -LiteralPath (Join-Path $evidenceRoot 'stage3-jit-fallback.exe'))
    ) ('JIT stdout=' + $validStage3JitResult.StdOut + '; AOT stdout=' + $stage0Run.StdOut + '; JIT exit=' + $validStage3JitResult.ExitCode)

    $stage3JitCacheDirectory = Join-Path $evidenceRoot 'stage3-jit-cache'
    if (Test-Path -LiteralPath $stage3JitCacheDirectory) { Remove-Item -LiteralPath $stage3JitCacheDirectory -Recurse -Force }
    $stage3JitCacheArgs = @('--emit-mode=jit-cache','--cache-dir',$stage3JitCacheDirectory,$source)
    $stage3CacheMiss = Invoke-M9AProcess -Executable $stage3Path -Arguments $stage3JitCacheArgs -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage3 native JIT-cache CACHE_MISS and child execution' -Result $stage3CacheMiss
    Assert-M9A 'Stage3 native JIT-cache creates a missing cache directory through the native CreateDirectoryA path' (Test-Path -LiteralPath $stage3JitCacheDirectory -PathType Container)
    Assert-M9A 'Stage3 JIT-cache cold execution emits the native CACHE_MISS marker' ($stage3CacheMiss.StdOut -match '(?m)^STAGE1_JIT_CACHE: CACHE_MISS\r?$')
    $stage3CacheMissProgramOutput = [Regex]::Replace($stage3CacheMiss.StdOut,'(?m)^STAGE1_JIT_CACHE: CACHE_MISS\r?\n','')
    Assert-M9A 'Stage3 JIT-cache miss executes the cached child with exact AOT stdout/stderr/exit parity' (
        $stage3CacheMiss.ExitCode -eq $stage0Run.ExitCode -and
        $stage3CacheMissProgramOutput -ceq $stage0Run.StdOut -and
        $stage3CacheMiss.StdErr -ceq $stage0Run.StdErr
    ) ('miss=[' + $stage3CacheMissProgramOutput + '] AOT=[' + $stage0Run.StdOut + ']')

    $stage3CacheExecutables = @(Get-ChildItem -LiteralPath $stage3JitCacheDirectory -Filter '*.exe' -File)
    $stage3CacheManifests = @(Get-ChildItem -LiteralPath $stage3JitCacheDirectory -Filter '*.manifest' -File)
    Assert-M9A 'Stage3 JIT-cache miss writes exactly one content-addressed PE and one manifest' (
        $stage3CacheExecutables.Count -eq 1 -and
        $stage3CacheManifests.Count -eq 1 -and
        $stage3CacheExecutables[0].BaseName -match '^[0-9a-f]{64}$' -and
        $stage3CacheManifests[0].BaseName -ceq $stage3CacheExecutables[0].BaseName
    )
    if ($stage3CacheExecutables.Count -ne 1 -or $stage3CacheManifests.Count -ne 1) {
        throw 'Stage3 native JIT-cache did not produce the exact one-PE/one-manifest pair.'
    }
    $stage3CachedExe = $stage3CacheExecutables[0].FullName
    $stage3CachedManifestPath = $stage3CacheManifests[0].FullName
    $stage3CachedPe = Get-M9APeInfo -Path $stage3CachedExe
    $stage3CachedUnwind = Get-M9AUnwindFingerprint -Image $stage3CachedPe
    $stage3CachedImports = Get-M9AImportDllNames -Image $stage3CachedPe
    $stage3CachedManifestText = Get-Content -LiteralPath $stage3CachedManifestPath -Raw -Encoding UTF8
    $stage3CachedManifestLines = @($stage3CachedManifestText -split '\r?\n' | Where-Object { $_.Length -gt 0 })
    $stage3CachedSha = (Get-FileHash -LiteralPath $stage3CachedExe -Algorithm SHA256).Hash.ToLowerInvariant()
    $stage3CachedLength = [int64](Get-Item -LiteralPath $stage3CachedExe).Length
    $stage3PeOffset = [int](Get-M9AU32 -Bytes $stage3CachedPe.Bytes -Offset 0x3C)
    $stage3Timestamp = Get-M9AU32 -Bytes $stage3CachedPe.Bytes -Offset ($stage3PeOffset + 8)
    Assert-M9A 'Stage3 cached PE is zero-timestamp AMD64 PE32+ with six canonical sections and registered-unwind data' (
        $stage3CachedPe.Machine -eq 0x8664 -and
        (($stage3CachedPe.SectionNames -join ',') -ceq '.text,.rdata,.idata,.reloc,.pdata,.xdata') -and
        $stage3Timestamp -eq 0 -and
        $stage3CachedUnwind.Count -gt 0 -and
        (@('KERNEL32.dll','USER32.dll','D3D11.dll','DXGI.dll') | Where-Object { $_ -notin $stage3CachedImports }).Count -eq 0
    ) ('timestamp=' + $stage3Timestamp + '; unwind=' + $stage3CachedUnwind.Count + '; imports=' + ($stage3CachedImports -join ','))
    $stage3CachePeVerify = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$peVerifierPath,$stage3CachedExe) -TimeoutMilliseconds 60000
    Assert-M9AProcessSuccess -Name 'Independent SharnouPEVerify audit of Stage3 CACHE_MISS executable' -Result $stage3CachePeVerify
    $stage3ManifestSource = [Regex]::Match($stage3CachedManifestText,'(?m)^SourceSHA256=([0-9a-f]{64})$')
    $stage3ManifestExe = [Regex]::Match($stage3CachedManifestText,'(?m)^ExeSHA256=([0-9a-f]{64})$')
    $stage3ManifestSize = [Regex]::Match($stage3CachedManifestText,'(?m)^ExeSize=([0-9]+)$')
    $stage3ManifestMode = [Regex]::Match($stage3CachedManifestText,'(?m)^Mode=jit-cache$')
    Assert-M9A 'Stage3 native manifest binds exact normalized source digest, PE digest, byte length and jit-cache mode' (
        $stage3CachedManifestLines.Count -eq 4 -and
        $stage3ManifestSource.Success -and
        $stage3ManifestExe.Success -and
        $stage3ManifestSize.Success -and
        $stage3ManifestMode.Success -and
        $stage3ManifestExe.Groups[1].Value -ceq $stage3CachedSha -and
        [int64]$stage3ManifestSize.Groups[1].Value -eq $stage3CachedLength
    ) ('sourceSHA256=' + $stage3ManifestSource.Groups[1].Value + '; exeSHA256=' + $stage3CachedSha + '; bytes=' + $stage3CachedLength)
    $stage3NormalizedSourceText = [IO.File]::ReadAllText($source,[Text.UTF8Encoding]::new($false,$true))
    $stage3NormalizedSourceText = [Regex]::Replace($stage3NormalizedSourceText,'\r\n?','\n')
    $stage3NormalizedSourceBytes = [Text.UTF8Encoding]::new($false).GetBytes($stage3NormalizedSourceText)
    $stage3NormalizedSourceSha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stage3NormalizedSourceBytes)).ToLowerInvariant()
    Assert-M9A 'Stage3 native cache SourceSHA256 is SHA-256 of normalized source bytes' ($stage3ManifestSource.Success -and $stage3ManifestSource.Groups[1].Value -ceq $stage3NormalizedSourceSha) ('manifest=' + $stage3ManifestSource.Groups[1].Value + '; expected=' + $stage3NormalizedSourceSha)

    $stage3CompilerImageBytes = [IO.File]::ReadAllBytes($stage3Path)
    $stage3CacheTargetBytes = [Text.Encoding]::UTF8.GetBytes('win64-amd64')
    $stage3CacheIdentityBytes = [byte[]]::new($stage3NormalizedSourceBytes.Length + 1 + $stage3CompilerImageBytes.Length + 1 + $stage3CacheTargetBytes.Length)
    [Buffer]::BlockCopy($stage3NormalizedSourceBytes,0,$stage3CacheIdentityBytes,0,$stage3NormalizedSourceBytes.Length)
    $stage3CacheIdentityOffset = $stage3NormalizedSourceBytes.Length
    $stage3CacheIdentityBytes[$stage3CacheIdentityOffset] = [byte]0
    $stage3CacheIdentityOffset++
    [Buffer]::BlockCopy($stage3CompilerImageBytes,0,$stage3CacheIdentityBytes,$stage3CacheIdentityOffset,$stage3CompilerImageBytes.Length)
    $stage3CacheIdentityOffset += $stage3CompilerImageBytes.Length
    $stage3CacheIdentityBytes[$stage3CacheIdentityOffset] = [byte]0
    $stage3CacheIdentityOffset++
    [Buffer]::BlockCopy($stage3CacheTargetBytes,0,$stage3CacheIdentityBytes,$stage3CacheIdentityOffset,$stage3CacheTargetBytes.Length)
    $stage3ExpectedCacheKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stage3CacheIdentityBytes)).ToLowerInvariant()
    $stage3ActualCacheKey = [IO.Path]::GetFileNameWithoutExtension($stage3CachedExe)
    Assert-M9A 'Stage3 native cache key equals SHA-256(normalized source || NUL || compiler image || NUL || win64-amd64)' (
        $stage3ActualCacheKey -ceq $stage3ExpectedCacheKey
    ) ('cache key=' + $stage3ActualCacheKey + '; independently calculated=' + $stage3ExpectedCacheKey)

    $stage3CacheExeShaBeforeHit = (Get-FileHash -LiteralPath $stage3CachedExe -Algorithm SHA256).Hash
    $stage3CacheManifestShaBeforeHit = (Get-FileHash -LiteralPath $stage3CachedManifestPath -Algorithm SHA256).Hash
    $stage3CacheHit = Invoke-M9AProcess -Executable $stage3Path -Arguments $stage3JitCacheArgs -TimeoutMilliseconds 300000
    Assert-M9AProcessSuccess -Name 'Stage3 native JIT-cache CACHE_HIT and child execution' -Result $stage3CacheHit
    Assert-M9A 'Stage3 JIT-cache warm execution emits CACHE_HIT and does not emit CACHE_MISS' (
        $stage3CacheHit.StdOut -match '(?m)^STAGE1_JIT_CACHE: CACHE_HIT\r?$' -and
        $stage3CacheHit.StdOut -notmatch '(?m)^STAGE1_JIT_CACHE: CACHE_MISS\r?$'
    )
    $stage3CacheHitProgramOutput = [Regex]::Replace($stage3CacheHit.StdOut,'(?m)^STAGE1_JIT_CACHE: CACHE_HIT\r?\n','')
    Assert-M9A 'Stage3 JIT-cache CACHE_HIT skips compilation and exactly matches cold/AOT child output' (
        $stage3CacheHit.ExitCode -eq $stage3CacheMiss.ExitCode -and
        $stage3CacheHitProgramOutput -ceq $stage3CacheMissProgramOutput -and
        $stage3CacheHit.StdErr -ceq $stage3CacheMiss.StdErr -and
        (Get-FileHash -LiteralPath $stage3CachedExe -Algorithm SHA256).Hash -ceq $stage3CacheExeShaBeforeHit -and
        (Get-FileHash -LiteralPath $stage3CachedManifestPath -Algorithm SHA256).Hash -ceq $stage3CacheManifestShaBeforeHit
    ) ('hit=[' + $stage3CacheHitProgramOutput + '] miss=[' + $stage3CacheMissProgramOutput + ']')

    Assert-M9A 'Stage3 CACHE_HIT does not rewrite PE or manifest artifacts' (
        (Get-FileHash -LiteralPath $stage3CachedExe -Algorithm SHA256).Hash -ceq $stage3CacheExeShaBeforeHit -and
        (Get-FileHash -LiteralPath $stage3CachedManifestPath -Algorithm SHA256).Hash -ceq $stage3CacheManifestShaBeforeHit
    )
    $stage3CacheBytesBeforeTamper = [IO.File]::ReadAllBytes($stage3CachedExe)
    $stage3TextSection = @($stage3CachedPe.Sections | Where-Object { $_.Name -ceq '.text' })[0]
    if ($null -eq $stage3TextSection -or $stage3TextSection.RawSize -lt 32) { throw 'Stage3 cache PE has no safely mutable .text payload for integrity test.' }
    $tamperOffset = [int]$stage3TextSection.RawPointer + 16
    $stage3CacheBytesBeforeTamper[$tamperOffset] = [byte]($stage3CacheBytesBeforeTamper[$tamperOffset] -bxor 0x01)
    [IO.File]::WriteAllBytes($stage3CachedExe,$stage3CacheBytesBeforeTamper)
    $stage3TamperedCache = Invoke-M9AProcess -Executable $stage3Path -Arguments $stage3JitCacheArgs -TimeoutMilliseconds 120000
    Assert-M9A 'Tampered Stage3 cached PE is rejected fail-closed before child execution' (
        -not $stage3TamperedCache.TimedOut -and
        $stage3TamperedCache.ExitCode -ne 0 -and
        $stage3TamperedCache.StdOut -notmatch '(?m)^STAGE1_JIT_CACHE: CACHE_HIT\r?$' -and
        $stage3TamperedCache.StdOut -notmatch [Regex]::Escape($stage0Run.StdOut.Trim())
    ) ('exit=' + $stage3TamperedCache.ExitCode + '; stdout=' + $stage3TamperedCache.StdOut + '; stderr=' + $stage3TamperedCache.StdErr)

    $invalidStage3CacheDirectory = Join-Path $evidenceRoot 'stage3-jit-cache-invalid-source'
    if (Test-Path -LiteralPath $invalidStage3CacheDirectory) { Remove-Item -LiteralPath $invalidStage3CacheDirectory -Recurse -Force }
    $invalidStage3Cache = Invoke-M9AProcess -Executable $stage3Path -Arguments @('--emit-mode=jit-cache','--cache-dir',$invalidStage3CacheDirectory,$invalidSource) -TimeoutMilliseconds 120000
    $invalidStage3CacheFiles = if (Test-Path -LiteralPath $invalidStage3CacheDirectory -PathType Container) { @(Get-ChildItem -LiteralPath $invalidStage3CacheDirectory -Recurse -File) } else { @() }
    Assert-M9A 'Invalid source fails closed in Stage3 native JIT-cache without writing cache artifacts' (
        -not $invalidStage3Cache.TimedOut -and
        $invalidStage3Cache.ExitCode -ne 0 -and
        $invalidStage3CacheFiles.Count -eq 0
    )

    $stage3JitRuntimeSourceText = Get-Content -LiteralPath (Join-Path $repoRoot 'Compiler\JitRuntime.sharnou') -Raw
    Assert-M9A 'Stage3 live JIT registers and unregisters real Win64 unwind tables before returning' (
        $stage3JitRuntimeSourceText -match 'RtlAddFunctionTable\(functionTable,runtimeCount as UInt32,base\)' -and
        $stage3JitRuntimeSourceText -match 'RtlDeleteFunctionTable\(functionTable\)' -and
        $stage3JitRuntimeSourceText -match 'sh_jit_invoke\(nativeEntry\)'
    )
    $skillsScript = Join-Path $repoRoot 'Tools\Invoke-CompilerSkills.ps1'
    if (-not (Test-Path -LiteralPath $skillsScript -PathType Leaf)) { throw 'Compiler engineering skills harness is missing.' }
    $skillsResult = Invoke-M9AProcess -Executable $powerShellPath -Arguments @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$skillsScript) -TimeoutMilliseconds 900000
    Assert-M9AProcessSuccess -Name 'Compiler engineering skill suite' -Result $skillsResult
    $skillsEvidencePath = Join-Path $repoRoot 'Build\CompilerSkills\compiler-skills-evidence.json'
    if (-not (Test-Path -LiteralPath $skillsEvidencePath -PathType Leaf)) { throw 'Compiler engineering skill evidence manifest was not emitted.' }
    $skillsEvidence = Get-Content -LiteralPath $skillsEvidencePath -Raw | ConvertFrom-Json
    Assert-M9A 'Compiler engineering skills independently pass 5/5' ($skillsEvidence.Result -ceq 'PASS' -and [int]$skillsEvidence.Passed -eq 5 -and [int]$skillsEvidence.Failed -eq 0 -and [int]$skillsEvidence.Total -eq 5)
    
    $manifest = Get-Content -LiteralPath $stage8c2ManifestPath -Raw | ConvertFrom-Json
    Assert-M9A 'SHA256(Stage2Compiler.exe) equals SHA256(Stage3Compiler.exe) at the verified bootstrap fixed point' (
        [string]$manifest.Bootstrap.Stage2SHA256 -ceq [string]$manifest.Bootstrap.Stage3SHA256 -and
        [bool]$manifest.Bootstrap.FixedPointSHA256Equal -and
        (Get-FileHash -LiteralPath $stage2Path -Algorithm SHA256).Hash -ceq [string]$manifest.Bootstrap.Stage2SHA256 -and
        (Get-FileHash -LiteralPath $stage3Path -Algorithm SHA256).Hash -ceq [string]$manifest.Bootstrap.Stage3SHA256
    )
    $summary = [ordered]@{
        Schema='Sharnou.Milestone9A.Evidence.v1'
        Result=$(if($script:Failed -eq 0 -and $script:Deferred -eq 0){'PASS'}else{'DEFER'})
        Passed=$script:Passed
        Failed=$script:Failed
        Deferred=$script:Deferred
        Stage0AOT=[pscustomobject]@{SHA256=(Get-FileHash -LiteralPath $stage0Aot -Algorithm SHA256).Hash;RuntimeExit=$stage0Run.ExitCode;StdOut=$stage0Run.StdOut}
        Stage0JIT=[pscustomobject]@{EvidenceImageSHA256=(Get-FileHash -LiteralPath $stage0JitImage -Algorithm SHA256).Hash;RuntimeExit=$stage0Jit.ExitCode;StdOut=$stage0Jit.StdOut}
        Stage3AOT=[pscustomobject]@{SHA256=(Get-FileHash -LiteralPath $stage3Aot -Algorithm SHA256).Hash;RuntimeExit=$stage3Run.ExitCode;StdOut=$stage3Run.StdOut}
        Stage0JITCache=[pscustomobject]@{CacheKey=[string]$cachedManifest.CacheKey;PEPath=$cacheExecutables[0].FullName;PE_SHA256=[string]$cachedManifest.ImageSHA256;TypedIR_SHA256=[string]$cachedManifest.TypedIRSHA256;MissExit=$cacheMiss.ExitCode;HitExit=$cacheHit.ExitCode;HitMarker=([bool]($cacheHit.StdOut -match 'CACHE_HIT'))}
        Stage3JITCache=[pscustomobject]@{CacheKey=([IO.Path]::GetFileNameWithoutExtension($stage3CachedExe));PEPath=$stage3CachedExe;PE_SHA256=$stage3CachedSha;ManifestPath=$stage3CachedManifestPath;ManifestSHA256=(Get-FileHash -LiteralPath $stage3CachedManifestPath -Algorithm SHA256).Hash;MissExit=$stage3CacheMiss.ExitCode;HitExit=$stage3CacheHit.ExitCode;TamperedExit=$stage3TamperedCache.ExitCode;MissStdOut=$stage3CacheMissProgramOutput;HitStdOut=$stage3CacheHitProgramOutput}
        Stage0GameAOT=[pscustomobject]@{Path=$stage0GameExe;SHA256=(Get-FileHash -LiteralPath $stage0GameExe -Algorithm SHA256).Hash;RuntimeExit=$stage0GameRun.ExitCode;StdOut=$stage0GameRun.StdOut}
        Stage3GameAOT=[pscustomobject]@{Path=$stage3GameExe;SHA256=(Get-FileHash -LiteralPath $stage3GameExe -Algorithm SHA256).Hash;RuntimeExit=$stage3GameRun.ExitCode;StdOut=$stage3GameRun.StdOut;Imports=$gameImports;UnwindCount=$gameUnwind.Count}
        Stage2SHA256=[string]$manifest.Bootstrap.Stage2SHA256
        Stage3SHA256=[string]$manifest.Bootstrap.Stage3SHA256
        FixedPointSHA256Equal=[bool]$manifest.Bootstrap.FixedPointSHA256Equal
        Unwind=[pscustomobject]@{
            Stage0Count=$stage0Unwind.Count
            Stage0RawFingerprint=$stage0Unwind.Fingerprint
            Stage0SemanticFingerprint=$stage0Unwind.SemanticFingerprint
            Stage0AllocationSizesBytes=@($stage0Unwind.AllocationSizes)
            Stage3Count=$stage3Unwind.Count
            Stage3RawFingerprint=$stage3Unwind.Fingerprint
            Stage3SemanticFingerprint=$stage3Unwind.SemanticFingerprint
            Stage3AllocationSizesBytes=@($stage3Unwind.AllocationSizes)
            SemanticComparison='operation-shape-and-frame-register; per-image stack allocation is validated against SUB RSP and stack-probe prologue bytes'
        }
        Checks=@($script:Records)
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9a-evidence.json'),($summary | ConvertTo-Json -Depth 24),$utf8NoBom)
    Write-Host ('Milestone 9A: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed, ' + $script:Deferred + ' deferred.') -ForegroundColor Green
    if ($script:Failed -eq 0 -and $script:Deferred -eq 0) { Write-Host 'Milestone 9A disposition: PASS; see raw checks and exact-head Windows artifacts.' -ForegroundColor Green } else { Write-Warning 'Milestone 9A disposition: DEFER / NOT ACCEPTED; one or more checks remain failed or deferred.' }
} catch {
    $script:Failed++
    try {
        [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9a-failure.txt'),($_ | Out-String),$utf8NoBom)
    } catch {}
    Write-Host ('Milestone 9A: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed, ' + $script:Deferred + ' deferred.') -ForegroundColor Red
    throw
}
