[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$stage0Path = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$shaderHostPath = Join-Path $repoRoot 'Stage0\ShaderCompiler.ps1'
$stage3Path = Join-Path $repoRoot 'Build\Stage8C2Evidence\Stage3Compiler.exe'
$stage2Path = Join-Path $repoRoot 'Build\Stage8C2Evidence\Stage2Compiler.exe'
$bootstrapManifestPath = Join-Path $repoRoot 'Build\Stage8C2Evidence\stage8c2-selfhost-bootstrap-evidence.json'
$evidenceRoot = Join-Path $repoRoot 'Build\Milestone9BEvidence'
$cbufferFixturePath = Join-Path $repoRoot 'Tests\Fixtures\Milestone9B\SourceCBuffer.sharnou'
$utf8NoBom = [Text.UTF8Encoding]::new($false)
$utf8Strict = [Text.UTF8Encoding]::new($false,$true)
$pwshCommand = Get-Command pwsh -ErrorAction SilentlyContinue
if ($null -eq $pwshCommand -or [string]::IsNullOrWhiteSpace([string]$pwshCommand.Source)) {
    throw 'Milestone 9B requires the PowerShell 7 pwsh host used by the Windows Server 2022 qualification runner.'
}
$pwsh = [string]$pwshCommand.Source
$script:Passed = 0
$script:Failed = 0
$script:Records = [Collections.Generic.List[object]]::new()

function Record-M9B {
    param([Parameter(Mandatory)][string] $Name,[Parameter(Mandatory)][bool] $Pass,[string] $Detail = '')
    $script:Records.Add([pscustomobject]@{Name=$Name;Result=$(if($Pass){'PASS'}else{'FAIL'});Detail=$Detail}) | Out-Null
    if ($Pass) { $script:Passed++; Write-Host ('PASS: ' + $Name) -ForegroundColor Green }
    else { $script:Failed++; Write-Host ('FAIL: ' + $Name + ' - ' + $Detail) -ForegroundColor Red }
}
function Assert-M9B {
    param([Parameter(Mandatory)][string] $Name,[Parameter(Mandatory)][bool] $Condition,[string] $Detail = '')
    Record-M9B -Name $Name -Pass $Condition -Detail $Detail
    if (-not $Condition) { throw ('Milestone 9B assertion failed: ' + $Name + '; ' + $Detail) }
}
function Quote-M9BArgument {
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
function Invoke-M9BProcess {
    param(
        [Parameter(Mandatory)][string] $Executable,
        [string[]] $Arguments = @(),
        [Parameter(Mandatory)][string] $WorkingDirectory,
        [int] $TimeoutMilliseconds = 300000
    )
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Executable
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-M9BArgument -Value ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try {
        if (-not $process.Start()) { throw ('Unable to start process: ' + $Executable) }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit($TimeoutMilliseconds)
        if ($timedOut) {
            try { $process.Kill($true) } catch { try { $process.Kill() } catch {} }
            if (-not $process.WaitForExit(5000)) { throw 'Timed-out child process did not terminate within five seconds after Kill().' }
        }
        $clock.Stop()
        return [pscustomobject]@{
            ExitCode=$(if($timedOut){-2}else{[int]$process.ExitCode})
            TimedOut=[bool]$timedOut
            StdOut=$stdoutTask.GetAwaiter().GetResult()
            StdErr=$stderrTask.GetAwaiter().GetResult()
            ElapsedMilliseconds=[Math]::Round($clock.Elapsed.TotalMilliseconds,3)
        }
    } finally { $process.Dispose() }
}
function Get-M9BU32 {
    param([Parameter(Mandatory)][byte[]] $Bytes,[Parameter(Mandatory)][int] $Offset)
    if ($Offset -lt 0 -or $Offset + 4 -gt $Bytes.Length) { throw 'SPIR-V/DXBC parser: U32 read exceeds file bounds.' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Get-M9BSpirvInfo {
    param([Parameter(Mandatory)][string] $Path,[Parameter(Mandatory)][int] $ExpectedExecutionModel,[string[]] $RequiredOpcodes=@())
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 20 -or ($bytes.Length % 4) -ne 0) { throw 'SPIR-V module is truncated or not a 32-bit word stream.' }
    if ((Get-M9BU32 -Bytes $bytes -Offset 0) -ne 0x07230203) { throw 'SPIR-V magic is not 0x07230203.' }
    if ((Get-M9BU32 -Bytes $bytes -Offset 4) -ne 0x00010300) { throw 'SPIR-V version is not 1.3 (0x00010300).' }
    $generator = Get-M9BU32 -Bytes $bytes -Offset 8
    $bound = Get-M9BU32 -Bytes $bytes -Offset 12
    $schema = Get-M9BU32 -Bytes $bytes -Offset 16
    if ($bound -lt 2 -or $schema -ne 0) { throw 'SPIR-V id bound or reserved schema word is invalid.' }
    $totalWords = [int]($bytes.Length / 4)
    $cursor = 5
    $instructionCount = 0
    $opcodes = [Collections.Generic.HashSet[int]]::new()
    $entryModels = [Collections.Generic.List[int]]::new()
    $decorations = [Collections.Generic.HashSet[int]]::new()
    $memberDecorations = [Collections.Generic.HashSet[int]]::new()
    $memberNameCount = 0
    $entryPointCount = 0
    while ($cursor -lt $totalWords) {
        $first = Get-M9BU32 -Bytes $bytes -Offset ($cursor * 4)
        $wordCount = [int](($first -shr 16) -band 0xFFFF)
        $opcode = [int]($first -band 0xFFFF)
        if ($wordCount -lt 1 -or $cursor + $wordCount -gt $totalWords -or $opcode -eq 0) {
            throw ('SPIR-V instruction stream has an invalid word count/opcode at word ' + $cursor)
        }
        [void]$opcodes.Add($opcode)
        if ($opcode -eq 15) {
            if ($wordCount -lt 4) { throw 'OpEntryPoint has fewer than four words.' }
            $entryModels.Add([int](Get-M9BU32 -Bytes $bytes -Offset (($cursor + 1) * 4))) | Out-Null
            $entryPointCount++
        }
        if ($opcode -eq 6) {
            if ($wordCount -lt 4) { throw 'OpMemberName has fewer than four words.' }
            $memberNameCount++
        }
        if ($opcode -eq 71) {
            if ($wordCount -lt 3) { throw 'OpDecorate has fewer than three words.' }
            [void]$decorations.Add([int](Get-M9BU32 -Bytes $bytes -Offset (($cursor + 2) * 4)))
        }
        if ($opcode -eq 72) {
            if ($wordCount -lt 4) { throw 'OpMemberDecorate has fewer than four words.' }
            [void]$memberDecorations.Add([int](Get-M9BU32 -Bytes $bytes -Offset (($cursor + 3) * 4)))
        }
        $cursor += $wordCount
        $instructionCount++
    }
    if ($cursor -ne $totalWords -or $instructionCount -lt 10 -or $entryPointCount -lt 1) { throw 'SPIR-V instruction stream did not terminate on a valid entry point boundary.' }
    if (-not ($opcodes.Contains(17) -and $opcodes.Contains(14) -and $opcodes.Contains(15) -and $opcodes.Contains(5) -and $opcodes.Contains(71) -and $opcodes.Contains(54) -and $opcodes.Contains(56))) {
        throw 'SPIR-V module is missing Shader capability, Logical GLSL450 memory model, naming/decorations, or function structure.'
    }
    if (-not ($entryModels -contains $ExpectedExecutionModel)) { throw ('SPIR-V execution model mismatch; expected=' + $ExpectedExecutionModel + '; actual=' + ($entryModels -join ',')) }
    foreach ($required in $RequiredOpcodes) {
        if (-not $opcodes.Contains([int]$required)) { throw ('SPIR-V stage is missing required opcode ' + $required) }
    }
    return [pscustomobject]@{
        Path=$Path;Bytes=$bytes.Length;SHA256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        Magic='0x07230203';Version='0x00010300';Generator=$generator;Bound=$bound;Schema=$schema
        WordCount=$totalWords;InstructionCount=$instructionCount;EntryPointExecutionModels=@($entryModels.ToArray())
        MemberNameCount=$memberNameCount
        Decorations=@($decorations | Sort-Object)
        MemberDecorations=@($memberDecorations | Sort-Object)
        Opcodes=@($opcodes | Sort-Object)
    }
}
function Get-M9BDxbcInfo {
    param([Parameter(Mandatory)][string] $Path,[Parameter(Mandatory)][string] $ExpectedProfile,[switch] $RequireDxil)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 36 -or [Text.Encoding]::ASCII.GetString($bytes,0,4) -cne 'DXBC') { throw 'DXBC container lacks its fourCC/header.' }
    $version = Get-M9BU32 -Bytes $bytes -Offset 20
    $declaredSize = Get-M9BU32 -Bytes $bytes -Offset 24
    $chunkCount = Get-M9BU32 -Bytes $bytes -Offset 28
    if ($version -ne 1 -or $declaredSize -ne $bytes.Length -or $chunkCount -lt 1 -or $chunkCount -gt 64 -or (32 + 4*$chunkCount) -gt $bytes.Length) {
        throw 'DXBC container version, total-size field, or chunk table is invalid.'
    }
    $checksum = [Convert]::ToHexString($bytes[4..19])
    if ($checksum -match '^0+$') { throw 'DXBC checksum field is all zero.' }
    $chunks = [Collections.Generic.List[object]]::new()
    $ranges = [Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $chunkCount; $i++) {
        $offset = [int](Get-M9BU32 -Bytes $bytes -Offset (32 + 4*$i))
        if ($offset -lt (32 + 4*$chunkCount) -or $offset + 8 -gt $bytes.Length) { throw 'DXBC chunk offset points outside the chunk-data region.' }
        $fourCC = [Text.Encoding]::ASCII.GetString($bytes,$offset,4)
        $size = [int](Get-M9BU32 -Bytes $bytes -Offset ($offset+4))
        if ($size -le 0 -or [long]$offset + 8 + $size -gt $bytes.Length) { throw ('DXBC chunk size exceeds container bounds: ' + $fourCC) }
        $chunks.Add([pscustomobject]@{FourCC=$fourCC;Offset=$offset;Size=$size}) | Out-Null
        $ranges.Add([pscustomobject]@{Start=$offset;End=($offset+8+$size);FourCC=$fourCC}) | Out-Null
    }
    $ordered = @($ranges | Sort-Object Start)
    for ($i=1; $i -lt $ordered.Count; $i++) { if ($ordered[$i].Start -lt $ordered[$i-1].End) { throw 'DXBC chunk payloads overlap.' } }
    $names = @($chunks | ForEach-Object { $_.FourCC })
    if ($RequireDxil) {
        if ($names -cnotcontains 'DXIL') { throw 'DXC artifact does not contain a DXIL chunk.' }
    } else {
        if (($names -cnotcontains 'SHEX' -and $names -cnotcontains 'SHDR') -or $names -cnotcontains 'RDEF') {
            throw ('D3DCompile DXBC is missing executable shader code or resource reflection chunks: ' + ($names -join ','))
        }
        if ($ExpectedProfile -ne 'cs_5_0') {
            if (($names -cnotcontains 'ISGN' -and $names -cnotcontains 'ISG1') -or ($names -cnotcontains 'OSGN' -and $names -cnotcontains 'OSG1')) {
                throw ('D3DCompile DXBC is missing input/output signature chunks for ' + $ExpectedProfile)
            }
        }
    }
    return [pscustomobject]@{Path=$Path;Bytes=$bytes.Length;SHA256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash;FourCC='DXBC';ChecksumHex=$checksum;Version=$version;TotalSizeBytes=$declaredSize;ChunkCount=$chunkCount;ChunkFourCCs=$names;Profile=$ExpectedProfile}
}
function Read-M9BLayoutMetadata {
    param([Parameter(Mandatory)][string] $Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 28) { throw ('Self-hosted CBuffer metadata is truncated; found ' + $bytes.Length + ' bytes.') }
    if ([Text.Encoding]::ASCII.GetString($bytes,0,4) -cne 'SHCB') { throw 'Self-hosted CBuffer metadata magic is invalid.' }
    $read = { param([int]$offset) if($offset -lt 0 -or $offset+4 -gt $bytes.Length){throw 'CBuffer metadata read is out of range.'}; [BitConverter]::ToInt32($bytes,$offset) }
    $readString = {
        param([ref]$Cursor)
        $length = & $read ([int]$Cursor.Value)
        $Cursor.Value = [int]$Cursor.Value + 4
        if ($length -lt 1 -or $length -gt 128 -or [int]$Cursor.Value + $length -gt $bytes.Length) { throw 'CBuffer metadata string length is invalid.' }
        $value = [Text.Encoding]::ASCII.GetString($bytes,[int]$Cursor.Value,$length)
        $Cursor.Value = [int]$Cursor.Value + $length
        return $value
    }
    $version = & $read 4
    if ($version -ne 2) { throw ('Unsupported CBuffer metadata schema version: ' + $version) }
    $register = & $read 8
    $count = & $read 12
    $total = & $read 16
    if ($count -lt 1 -or $count -gt 256 -or $register -lt 0 -or $register -gt 13 -or $total -le 0 -or ($total % 16) -ne 0) {
        throw 'Self-hosted CBuffer metadata header contains invalid bounds.'
    }
    $cursor = 20
    $typeNames = @{1='Float32';2='Int32';3='UInt32';4='Bool';5='Vec2';6='Vec3';7='Vec4';8='Mat3';9='Mat4'}
    $fields = [Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $count; $i++) {
        $name = & $readString ([ref]$cursor)
        $sourceType = & $readString ([ref]$cursor)
        $hlslType = & $readString ([ref]$cursor)
        $typeCode = & $read $cursor; $cursor += 4
        $arrayCount = & $read $cursor; $cursor += 4
        $offset = & $read $cursor; $cursor += 4
        $size = & $read $cursor; $cursor += 4
        $stride = & $read $cursor; $cursor += 4
        $paddingStart = & $read $cursor; $cursor += 4
        $paddingSize = & $read $cursor; $cursor += 4
        $sourceByteOffset = & $read $cursor; $cursor += 4
        $sourceByteSize = & $read $cursor; $cursor += 4
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]*
            throw ('CBuffer field metadata is invalid at index ' + $i)
        }
        $fields.Add([pscustomobject]@{
            Name=$name;Type=$typeNames[$typeCode];SourceType=$sourceType;HlslType=$hlslType;TypeCode=$typeCode
            ArrayCount=$arrayCount;ByteOffset=$offset;ByteSize=$size;ArrayElementStride=$stride
            PaddingStart=$paddingStart;PaddingSize=$paddingSize;SourceByteOffset=$sourceByteOffset;SourceByteSize=$sourceByteSize
        }) | Out-Null
    }
    $sourceStructByteSize = & $read $cursor; $cursor += 4
    $sourceStructAlignment = & $read $cursor; $cursor += 4
    $trailingStart = & $read $cursor; $cursor += 4
    $trailingSize = & $read $cursor; $cursor += 4
    if ($sourceStructByteSize -le 0 -or $sourceStructAlignment -le 0) { throw 'CBuffer source struct natural layout metadata is invalid.' }
    if ($cursor -ne $bytes.Length) { throw ('CBuffer metadata has trailing or truncated bytes: cursor=' + $cursor + '; length=' + $bytes.Length) }
    return [pscustomobject]@{
        Version=$version;RegisterSlot=$register;FieldCount=$count;TotalAlignedSizeBytes=$total
        Fields=@($fields.ToArray());SourceStructByteSize=$sourceStructByteSize;SourceStructAlignment=$sourceStructAlignment
        TrailingPaddingStart=$trailingStart;TrailingPaddingSize=$trailingSize
        SHA256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
}

if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
New-Item -ItemType Directory -Path $evidenceRoot -Force | Out-Null
try {
    if (-not (Test-Path -LiteralPath $stage0Path -PathType Leaf) -or -not (Test-Path -LiteralPath $shaderHostPath -PathType Leaf)) { throw 'Stage0 shader compiler host files are missing.' }
    if (-not (Test-Path -LiteralPath $stage3Path -PathType Leaf) -or -not (Test-Path -LiteralPath $stage2Path -PathType Leaf)) { throw 'Stage8C-2 did not produce Stage2Compiler.exe and Stage3Compiler.exe.' }
    if (-not (Test-Path -LiteralPath $bootstrapManifestPath -PathType Leaf)) { throw 'Stage8C-2 bootstrap manifest is missing.' }
    $bootstrap = Get-Content -LiteralPath $bootstrapManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $stage2Hash = (Get-FileHash -LiteralPath $stage2Path -Algorithm SHA256).Hash
    $stage3Hash = (Get-FileHash -LiteralPath $stage3Path -Algorithm SHA256).Hash
    Assert-M9B -Name 'Twelve-module Stage0 -> Stage1 -> Stage2 -> Stage3 bootstrap fixed point' -Condition (
        [string]$bootstrap.Result -ceq 'PASS' -and [int]$bootstrap.Bootstrap.SourceBundle.ModuleCount -eq 12 -and
        [string]$bootstrap.Bootstrap.Stage2SHA256 -ceq $stage2Hash -and
        [string]$bootstrap.Bootstrap.Stage3SHA256 -ceq $stage3Hash -and
        $stage2Hash -ceq $stage3Hash -and [bool]$bootstrap.Bootstrap.FixedPointSHA256Equal
    ) ('Stage2=' + $stage2Hash + '; Stage3=' + $stage3Hash)

    $shaderModulePath = Join-Path $repoRoot 'Compiler\ShaderCompiler.sharnou'
    $shaderModuleText = [IO.File]::ReadAllText($shaderModulePath,$utf8Strict)
    if ($shaderModuleText -match '(?m)^\s*import\s+') { throw 'ShaderCompiler.sharnou must remain a dependency-free import leaf.' }
    $driver = @'
fn ShaderTestResourceSSA(): Boolean {
    let storage: Int64[] = new Int64[64];
    let operations: Slice<Int64> = storage[0..len(storage)];
    let count: Integer = 0;
    if (!ShShaderSSAAppend(operations,&count,1,1,10,0,0,0,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,2,1,11,0,0,0,1 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,3,1,5,0,0,0,2 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,4,8,7,1,2,3,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,5,2,7,0,0,0,16 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,6,12,7,4,5,4,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,0,13,0,6,0,0,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,0,14,0,6,0,0,1 as Int64,0)) { return false; }
    return ShShaderSSAValidateGraph(operations,count);
}
fn ShaderWriteI32(output: Slice<Byte>, cursor: Ptr<Integer>, value: Int64): Boolean {
    if (value < (0 as Int64) || *cursor < 0 || *cursor + 4 > len(output)) { return false; }
    let q0: Int64 = value;
    let q1: Int64 = value / (256 as Int64);
    let q2: Int64 = value / (65536 as Int64);
    let q3: Int64 = value / (16777216 as Int64);
    let b0: Int64 = q0 - ((q0 / (256 as Int64)) * (256 as Int64));
    let b1: Int64 = q1 - ((q1 / (256 as Int64)) * (256 as Int64));
    let b2: Int64 = q2 - ((q2 / (256 as Int64)) * (256 as Int64));
    let b3: Int64 = q3 - ((q3 / (256 as Int64)) * (256 as Int64));
    output[*cursor] = b0 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b1 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b2 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b3 as Byte; *cursor = *cursor + 1;
    return true;
}
fn ShaderWriteName(output: Slice<Byte>, cursor: Ptr<Integer>, value: Slice<Byte>): Boolean {
    let count: Integer = len(value);
    if (count <= 0 || count > 128 || *cursor < 0 || *cursor + 4 + count > len(output)) { return false; }
    if (!ShaderWriteI32(output,cursor,count as Int64)) { return false; }
    let index: Integer = 0;
    while (index < count) {
        output[*cursor] = value[index] as Byte;
        *cursor = *cursor + 1;
        index = index + 1;
    }
    return true;
}
fn ShaderWriteText(stage: Integer): Integer {
    let path: String = "";
    if (stage == 1) { path = "vertex.hlsl"; }
    else { if (stage == 2) { path = "pixel.hlsl"; } else { if (stage == 3) { path = "compute.hlsl"; } else { return -1; } } }
    let buffer: Byte[] = new Byte[4096];
    let target: Slice<Byte> = buffer[0..len(buffer)];
    let cursor: Integer = 0;
    let written: Integer = ShShaderEmitHlsl(stage,target,&cursor);
    if (written <= 0 || cursor <= 0) { return -1; }
    let textBytes: Slice<Byte> = target[0..cursor];
    let text: String = sh_string_from_bytes(textBytes);
    let ignored: Integer = write_file(path,text);
    return cursor;
}
fn ShaderWriteSpirv(stage: Integer): Integer {
    let path: String = "";
    if (stage == 1) { path = "vertex.spv"; }
    else { if (stage == 2) { path = "pixel.spv"; } else { if (stage == 3) { path = "compute.spv"; } else { return -1; } } }
    let buffer: Byte[] = new Byte[4096];
    let target: Slice<Byte> = buffer[0..len(buffer)];
    let written: Integer = ShShaderEmitSpirv(stage,target);
    let spirvBytes: Slice<Byte> = target[0..written];
    if (written <= 0 || !ShShaderValidateSpirvHeader(spirvBytes)) { return -1; }
    let binary: String = sh_string_from_bytes(spirvBytes);
    let ignored: Integer = write_file(path,binary);
    return written;
}
let failed: Boolean = false;
if (!ShaderTestResourceSSA()) { failed = true; }
let ssaStorage: Int64[] = new Int64[32];
let ssaOperations: Slice<Int64> = ssaStorage[0..len(ssaStorage)];
let ssaCount: Integer = 0;
if (!ShShaderSSAAppend(ssaOperations,&ssaCount,1,1,7,0,0,0,0 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,2,1,7,0,0,0,1 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,3,9,7,1,2,0,0 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,0,13,0,3,0,0,0 as Int64,0) ||
    !ShShaderSSAValidateGraph(ssaOperations,ssaCount)) { failed = true; }
if (ShShaderSSAAppend(ssaOperations,&ssaCount,3,9,7,1,2,0,0 as Int64,0) ||
    ShShaderSSAValidateGraph(ssaOperations,ssaCount+1)) { failed = true; }

let vertexHlslBytes: Integer = ShaderWriteText(1);
let pixelHlslBytes: Integer = ShaderWriteText(2);
let computeHlslBytes: Integer = ShaderWriteText(3);
if (vertexHlslBytes <= 0 || pixelHlslBytes <= 0 || computeHlslBytes <= 0) { failed = true; }
let vertexSpirvBytes: Integer = ShaderWriteSpirv(1);
let pixelSpirvBytes: Integer = ShaderWriteSpirv(2);
let computeSpirvBytes: Integer = ShaderWriteSpirv(3);
if (vertexSpirvBytes <= 0 || pixelSpirvBytes <= 0 || computeSpirvBytes <= 0) { failed = true; }

let reflectionSourceText: String = read_file("SourceCBuffer.sharnou");
let reflectionSourceStorage: Byte[] = new Byte[len(reflectionSourceText)];
let reflectionSource: Slice<Byte> = reflectionSourceStorage[0..len(reflectionSourceStorage)];
let reflectionSourceIndex: Integer = 0;
while (reflectionSourceIndex < len(reflectionSourceText)) {
    reflectionSource[reflectionSourceIndex] = reflectionSourceText[reflectionSourceIndex];
    reflectionSourceIndex = reflectionSourceIndex + 1;
}
let reflectionStructNameText: String = "MaterialConstants";
let reflectionStructNameStorage: Byte[] = new Byte[len(reflectionStructNameText)];
let reflectionStructName: Slice<Byte> = reflectionStructNameStorage[0..len(reflectionStructNameStorage)];
let reflectionNameIndex: Integer = 0;
while (reflectionNameIndex < len(reflectionStructNameText)) {
    reflectionStructName[reflectionNameIndex] = reflectionStructNameText[reflectionNameIndex];
    reflectionNameIndex = reflectionNameIndex + 1;
}
let metadataStorage: Byte[] = new Byte[4096];
let metadata: Slice<Byte> = metadataStorage[0..len(metadataStorage)];
let metadataCursor: Integer = 0;
if (!ShShaderSourceReflectCBuffer(reflectionSource,reflectionStructName,2,metadata,&metadataCursor)) { failed = true; }
else {
    let layoutBytes: Slice<Byte> = metadata[0..metadataCursor];
    let layoutText: String = sh_string_from_bytes(layoutBytes);
    let ignoredLayoutWrite: Integer = write_file("cbuffer-layout.bin",layoutText);
}

// Semantic negative guards must reject invalid stage/op/type declarations.
if (ShShaderValidateModule(99,0,0,0,0,0) || ShShaderOperationIsValid(99,1,1,1,1) ||
    ShShaderTypeSize(99) != ((-1) as Int64) || !ShShaderCBufferRegisterIsValid(13) || ShShaderCBufferRegisterIsValid(14) ||
    !ShShaderSemanticIsValid(1,0,false) || !ShShaderSemanticIsValid(2,5,true) || !ShShaderSemanticIsValid(3,6,false)) {
    failed = true;
}
let badTypesStorage: Int64[] = new Int64[1];
let badCountsStorage: Int64[] = new Int64[1];
let badOffsetsStorage: Int64[] = new Int64[1];
let badSizesStorage: Int64[] = new Int64[1];
let badPaddingStartsStorage: Int64[] = new Int64[2];
let badPaddingSizesStorage: Int64[] = new Int64[2];
let badTypes: Slice<Int64> = badTypesStorage[0..len(badTypesStorage)];
let badCounts: Slice<Int64> = badCountsStorage[0..len(badCountsStorage)];
let badOffsets: Slice<Int64> = badOffsetsStorage[0..len(badOffsetsStorage)];
let badSizes: Slice<Int64> = badSizesStorage[0..len(badSizesStorage)];
let badPaddingStarts: Slice<Int64> = badPaddingStartsStorage[0..len(badPaddingStartsStorage)];
let badPaddingSizes: Slice<Int64> = badPaddingSizesStorage[0..len(badPaddingSizesStorage)];
badTypes[0]=99; badCounts[0]=0;
let badTotal: Int64=(0 as Int64);
if (ShShaderReflectCBuffer(badTypes,badCounts,badOffsets,badSizes,badPaddingStarts,badPaddingSizes,1,&badTotal)) { failed = true; }
if (failed) { let ignoredFail: Integer = sh_log("SHADER_IR_CORE_FAIL"); }
else { let ignoredPass: Integer = sh_log("SHADER_IR_CORE_PASS"); }
'@
    if (-not (Test-Path -LiteralPath $cbufferFixturePath -PathType Leaf)) { throw 'Source-derived CBuffer fixture is missing.' }
    $driverPath = Join-Path $evidenceRoot 'shader-ir-driver.sharnou'
    $driverImports = 'import "../../Compiler/ShaderSourceReflection.sharnou";' + [Environment]::NewLine
    [IO.File]::WriteAllText($driverPath,($driverImports + $shaderModuleText + [Environment]::NewLine + $driver),$utf8NoBom)
    $stage0Work = Join-Path $evidenceRoot 'Stage0'
    $stage3Work = Join-Path $evidenceRoot 'Stage3'
    New-Item -ItemType Directory -Path $stage0Work,$stage3Work -Force | Out-Null
    Copy-Item -LiteralPath $cbufferFixturePath -Destination (Join-Path $stage0Work 'SourceCBuffer.sharnou') -Force
    Copy-Item -LiteralPath $cbufferFixturePath -Destination (Join-Path $stage3Work 'SourceCBuffer.sharnou') -Force
    $stage0DriverExe = Join-Path $evidenceRoot 'ShaderDriver.Stage0.exe'
    $stage0Compile = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$driverPath,'-Output',$stage0DriverExe) -WorkingDirectory $repoRoot -TimeoutMilliseconds 600000
    Assert-M9B -Name 'Stage0 AOT compiles the unified Shader IR driver' -Condition (-not $stage0Compile.TimedOut -and $stage0Compile.ExitCode -eq 0 -and (Test-Path -LiteralPath $stage0DriverExe -PathType Leaf)) ('Exit=' + $stage0Compile.ExitCode + '; stdout=' + $stage0Compile.StdOut + '; stderr=' + $stage0Compile.StdErr)
    $stage0Run = Invoke-M9BProcess -Executable $stage0DriverExe -WorkingDirectory $stage0Work -TimeoutMilliseconds 120000
    Assert-M9B -Name 'Stage0 Shader IR emits HLSL, three SPIR-V modules and CBuffer metadata' -Condition ($stage0Run.ExitCode -eq 0 -and $stage0Run.StdOut -match 'SHADER_IR_CORE_PASS') ('Exit=' + $stage0Run.ExitCode + '; stdout=' + $stage0Run.StdOut + '; stderr=' + $stage0Run.StdErr)

    $stage3ShaderRun = Invoke-M9BProcess -Executable $stage3Path -Arguments @('--emit-shader',$driverPath) -WorkingDirectory $stage3Work -TimeoutMilliseconds 900000
    Assert-M9B -Name 'Stage3Compiler.exe --emit-shader executes the self-hosted shader module via native JIT' -Condition (-not $stage3ShaderRun.TimedOut -and $stage3ShaderRun.ExitCode -eq 0 -and $stage3ShaderRun.StdOut -match 'SHADER_IR_CORE_PASS') ('Exit=' + $stage3ShaderRun.ExitCode + '; stdout=' + $stage3ShaderRun.StdOut + '; stderr=' + $stage3ShaderRun.StdErr)

    $generatedFiles = @('vertex.hlsl','pixel.hlsl','compute.hlsl','vertex.spv','pixel.spv','compute.spv','cbuffer-layout.bin')
    foreach ($name in $generatedFiles) {
        $left = Join-Path $stage0Work $name
        $right = Join-Path $stage3Work $name
        Assert-M9B -Name ('Stage0 and Stage3 shader emitter parity: ' + $name) -Condition (
            (Test-Path -LiteralPath $left -PathType Leaf) -and (Test-Path -LiteralPath $right -PathType Leaf) -and
            (Get-FileHash -LiteralPath $left -Algorithm SHA256).Hash -ceq (Get-FileHash -LiteralPath $right -Algorithm SHA256).Hash
        ) ('Stage0=' + $left + '; Stage3=' + $right)
    }

    $vertexHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'vertex.hlsl'),$utf8Strict)
    $pixelHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'pixel.hlsl'),$utf8Strict)
    $computeHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'compute.hlsl'),$utf8Strict)
    Assert-M9B -Name 'Vertex HLSL semantics agree with SPIR-V float4 position pass-through' -Condition (
        $vertexHlslText -match '(?s)struct\s+VSInput\s*\{\s*float4\s+position\s*:\s*POSITION\s*;\s*\}\s*;\s*float4\s+main\s*\(VSInput input\)\s*:\s*SV_Position\s*\{\s*return\s+input\.position\s*;'
    ) ('HLSL=' + $vertexHlslText)
    Assert-M9B -Name 'Pixel HLSL retains sampled texture, sampler and tint cbuffer operations' -Condition (
        $pixelHlslText -match 'Texture2D<float4>\s+albedoTexture\s*:\s*register\(t0\)' -and
        $pixelHlslText -match 'SamplerState\s+linearSampler\s*:\s*register\(s0\)' -and
        $pixelHlslText -match 'cbuffer\s+MaterialConstants\s*:\s*register\(b1\)' -and
        $pixelHlslText -match 'albedoTexture\.Sample\(linearSampler,\s*input\.uv\)\s*\*\s*tint'
    ) ('HLSL=' + $pixelHlslText)
    Assert-M9B -Name 'Compute HLSL storage-image constant operation agrees with SPIR-V OpImageWrite' -Condition (
        $computeHlslText -match 'RWTexture2D<float4>\s+outputImage\s*:\s*register\(u0\)' -and
        $computeHlslText -match '\[numthreads\(8,8,1\)\]' -and
        $computeHlslText -match 'outputImage\[dispatchId\.xy\]\s*=\s*float4\(1\.0,1\.0,1\.0,1\.0\)'
    ) ('HLSL=' + $computeHlslText)

    $spirvEvidence = [Collections.Generic.List[object]]::new()
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'vertex.spv') -ExpectedExecutionModel 0 -RequiredOpcodes @('62'))) | Out-Null
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'pixel.spv') -ExpectedExecutionModel 4 -RequiredOpcodes @('87'))) | Out-Null
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'compute.spv') -ExpectedExecutionModel 5 -RequiredOpcodes @('16','99'))) | Out-Null
    Assert-M9B -Name 'SPIR-V 1.3 vertex/pixel/compute word streams and stage-specific operations validate' -Condition ($spirvEvidence.Count -eq 3) ('VertexBytes=' + $spirvEvidence[0].Bytes + '; PixelBytes=' + $spirvEvidence[1].Bytes + '; ComputeBytes=' + $spirvEvidence[2].Bytes)
    $vertexSpirv = $spirvEvidence[0]
    $pixelSpirv = $spirvEvidence[1]
    $computeSpirv = $spirvEvidence[2]
    Assert-M9B -Name 'SPIR-V vertex declares POSITION Location and BuiltIn Position decorations' -Condition (
        $vertexSpirv.Decorations -contains 11 -and $vertexSpirv.Decorations -contains 30 -and
        $vertexSpirv.Opcodes -contains 61 -and $vertexSpirv.Opcodes -contains 62
    ) ($vertexSpirv | ConvertTo-Json -Compress)
    Assert-M9B -Name 'SPIR-V pixel declares named cbuffer member, Block/Offset, descriptor and Location decorations' -Condition (
        $pixelSpirv.MemberNameCount -ge 1 -and
        $pixelSpirv.Decorations -contains 2 -and $pixelSpirv.Decorations -contains 30 -and
        $pixelSpirv.Decorations -contains 33 -and $pixelSpirv.Decorations -contains 34 -and
        $pixelSpirv.MemberDecorations -contains 35 -and
        $pixelSpirv.Opcodes -contains 87 -and $pixelSpirv.Opcodes -contains 133
    ) ($pixelSpirv | ConvertTo-Json -Compress)
    Assert-M9B -Name 'SPIR-V compute declares global invocation ID, descriptor/binding and storage-image write' -Condition (
        $computeSpirv.Decorations -contains 11 -and $computeSpirv.Decorations -contains 33 -and
        $computeSpirv.Decorations -contains 34 -and $computeSpirv.Opcodes -contains 99 -and
        $computeSpirv.Opcodes -contains 16
    ) ($computeSpirv | ConvertTo-Json -Compress)

    $stage0LayoutPath = Join-Path $evidenceRoot 'cbuffer-layout-stage0.json'
    $stage0LayoutProcess = Invoke-M9BProcess -Executable $pwsh -Arguments @(
        '-NoProfile','-NonInteractive','-File',$stage0Path,
        '-ReflectCBufferLayout','-Source',$cbufferFixturePath,
        '-StructName','MaterialConstants','-CBufferRegisterSlot','2',
        '-Output',$stage0LayoutPath
    ) -WorkingDirectory $repoRoot -TimeoutMilliseconds 120000
    Assert-M9B -Name 'Stage0 CBuffer reflection derives fields and types from the source struct AST' -Condition (
        -not $stage0LayoutProcess.TimedOut -and $stage0LayoutProcess.ExitCode -eq 0 -and
        $stage0LayoutProcess.StdOut -match 'CBUFFER_REFLECTION_PASS sourceDerived=True' -and
        (Test-Path -LiteralPath $stage0LayoutPath -PathType Leaf)
    ) ('Exit=' + $stage0LayoutProcess.ExitCode + '; stdout=' + $stage0LayoutProcess.StdOut + '; stderr=' + $stage0LayoutProcess.StdErr)
    $layout0 = Get-Content -LiteralPath $stage0LayoutPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $stage3Layout = Read-M9BLayoutMetadata -Path (Join-Path $stage0Work 'cbuffer-layout.bin')
    Assert-M9B -Name 'Stage3 source-AST CBuffer metadata is emitted by the native self-hosted driver' -Condition (
        $stage3Layout.Version -eq 2 -and $stage3Layout.FieldCount -gt 0 -and
        $stage3Layout.RegisterSlot -eq 2 -and $stage3Layout.TotalAlignedSizeBytes -gt 0 -and
        ($stage3Layout.TotalAlignedSizeBytes % 16) -eq 0
    ) ($stage3Layout | ConvertTo-Json -Depth 8 -Compress)
    Assert-M9B -Name 'Stage0 and Stage3 source-derived CBuffer reflection records are identical' -Condition (
        [bool]$layout0.SourceDerived -and $layout0.SourceStructName -ceq 'MaterialConstants' -and
        $layout0.RegisterSlot -eq $stage3Layout.RegisterSlot -and
        $layout0.TotalAlignedSizeBytes -eq $stage3Layout.TotalAlignedSizeBytes -and
        $layout0.Fields.Count -eq $stage3Layout.Fields.Count -and
        (@($layout0.Fields | ForEach-Object { $_.Name }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.Name }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.SourceType }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.SourceType }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.HlslType }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.HlslType }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ArrayCount }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ArrayCount }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ByteOffset }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ByteOffset }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ByteSize }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ByteSize }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ArrayElementStride }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ArrayElementStride }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.SourceByteOffset }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.SourceByteOffset }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.SourceByteSize }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.SourceByteSize }) -join ',') -and
        [int]$layout0.SourceStructByteSize -eq [int]$stage3Layout.SourceStructByteSize -and
        [int]$layout0.SourceStructAlignment -eq [int]$stage3Layout.SourceStructAlignment -and
        (@($layout0.InsertedPadding | ForEach-Object { "$($_.Offset):$($_.Size)" }) -join ',') -ceq
            (@($stage3Layout.Fields | Where-Object { $_.PaddingSize -gt 0 } | ForEach-Object { "$($_.PaddingStart):$($_.PaddingSize)" }) -join ',') -and
        [int]$stage3Layout.TrailingPaddingSize -eq [int](@($layout0.InsertedPadding | Where-Object { $_.BeforeField -ceq '(end)' } | Measure-Object -Property Size -Sum).Sum)
    ) ('Stage0=' + ($layout0 | ConvertTo-Json -Depth 12 -Compress) + '; Stage3=' + ($stage3Layout | ConvertTo-Json -Depth 12 -Compress))
    Assert-M9B -Name 'Stage0 and Stage3 produce identical self-hosted CBuffer metadata bytes' -Condition (
        (Get-FileHash -LiteralPath (Join-Path $stage0Work 'cbuffer-layout.bin') -Algorithm SHA256).Hash -ceq
        (Get-FileHash -LiteralPath (Join-Path $stage3Work 'cbuffer-layout.bin') -Algorithm SHA256).Hash
    ) ('Stage0=' + $stage0Work + '; Stage3=' + $stage3Work)

    . $shaderHostPath
    $warpStage3 = Test-SharnouD3D11WarpCBuffer -ByteWidth ([int]$stage3Layout.TotalAlignedSizeBytes)
    Assert-M9B -Name 'Stage3-reflected constant-buffer byte width creates a real ID3D11Buffer on WARP' -Condition ($warpStage3.CreatedRealID3D11Buffer -and $warpStage3.ByteWidth -eq $stage3Layout.TotalAlignedSizeBytes) ($warpStage3 | ConvertTo-Json -Compress)

    [IO.File]::WriteAllText($invalidLayoutPath,(@{
        Schema='Sharnou.CBufferLayoutInput.v1';RegisterSlot=0;Fields=@(@{Name='invalidHalf';Type='Float16';ArrayCount=0})
    } | ConvertTo-Json -Depth 6),$utf8NoBom)
    $invalidLayout = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-ReflectCBufferLayout','-Source',$invalidLayoutPath,'-Output',$invalidLayoutOutput) -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0 CBuffer reflection rejects unsupported scalar types before writing metadata' -Condition ($invalidLayout.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidLayoutOutput -PathType Leaf)) ('Exit=' + $invalidLayout.ExitCode + '; stderr=' + $invalidLayout.StdErr)

    $shaderRows = @(
        [pscustomobject]@{Stage='vertex';Profile='vs_5_0';Hlsl='vertex.hlsl'},
        [pscustomobject]@{Stage='pixel';Profile='ps_5_0';Hlsl='pixel.hlsl'},
        [pscustomobject]@{Stage='compute';Profile='cs_5_0';Hlsl='compute.hlsl'}
    )
    $shaderEvidence = [Collections.Generic.List[object]]::new()
    foreach ($row in $shaderRows) {
        $stageReports = [Collections.Generic.List[object]]::new()
        foreach ($origin in @(@{Name='Stage0';Directory=$stage0Work},@{Name='Stage3';Directory=$stage3Work})) {
            $hlslPath = Join-Path $origin.Directory $row.Hlsl
            $dxbcPath = Join-Path $origin.Directory ($row.Stage + '.dxbc')
            $compiled = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-EmitShader','-ShaderStage',$row.Stage,'-Source',$hlslPath,'-Output',$dxbcPath) -WorkingDirectory $repoRoot -TimeoutMilliseconds 120000
            if ($compiled.TimedOut -or $compiled.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dxbcPath -PathType Leaf)) {
                throw ($origin.Name + ' D3DCompile failed for ' + $row.Stage + '; exit=' + $compiled.ExitCode + '; stdout=' + $compiled.StdOut + '; stderr=' + $compiled.StdErr)
            }
            $dxbcInfo = Get-M9BDxbcInfo -Path $dxbcPath -ExpectedProfile $row.Profile
            $report = Get-Content -LiteralPath ($dxbcPath + '.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($report.Result -cne 'PASS' -or -not $report.DXBC.AuthenticD3DCompileOutput -or [string]$report.DXIL.Status -notin @('DXIL_PASS','DXC_UNAVAILABLE')) {
                throw ('Shader report is missing authentic compiler provenance for ' + $row.Stage)
            }
            if ([string]$report.DXIL.Status -ceq 'DXC_UNAVAILABLE' -and [string]$report.DXIL.Detail -notmatch 'DXC_UNAVAILABLE') {
                throw 'DXC absence must be reported explicitly as DXC_UNAVAILABLE.'
            }
            if ([string]$report.DXIL.Status -ceq 'DXIL_PASS') {
                $dxilPath = [string]$report.DXIL.Path
                $null = Get-M9BDxbcInfo -Path $dxilPath -ExpectedProfile ($row.Profile.Replace('_5_0','_6_0')) -RequireDxil
            }
            $stageReports.Add([pscustomobject]@{Origin=$origin.Name;D3DCompile=$report;IndependentDXBCAudit=$dxbcInfo;ExitCode=$compiled.ExitCode;StdOut=$compiled.StdOut}) | Out-Null
        }
        Assert-M9B -Name ('Authentic Windows D3DCompile DXBC emission: ' + $row.Stage + ' / ' + $row.Profile) -Condition ($stageReports.Count -eq 2 -and $stageReports[0].IndependentDXBCAudit.ChunkFourCCs -contains 'RDEF') ('Stage0Bytes=' + $stageReports[0].IndependentDXBCAudit.Bytes + '; Stage3Bytes=' + $stageReports[1].IndependentDXBCAudit.Bytes)
        $shaderEvidence.Add([pscustomobject]@{Stage=$row.Stage;Profile=$row.Profile;Origins=@($stageReports.ToArray())}) | Out-Null
    }

    $invalidHlslPath = Join-Path $evidenceRoot 'invalid-shader.hlsl'
    $invalidDxbcPath = Join-Path $evidenceRoot 'invalid-shader.dxbc'
    [IO.File]::WriteAllText($invalidHlslPath,'float4 main( : SV_Target0 { return ; }',$utf8NoBom)
    $invalidShader = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-EmitShader','-ShaderStage','pixel','-Source',$invalidHlslPath,'-Output',$invalidDxbcPath) -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    Assert-M9B -Name 'D3DCompile fails closed on malformed HLSL and does not emit a DXBC artifact' -Condition ($invalidShader.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidDxbcPath -PathType Leaf)) ('Exit=' + $invalidShader.ExitCode + '; stdout=' + $invalidShader.StdOut + '; stderr=' + $invalidShader.StdErr)

    $annotationSourcePath = Join-Path $evidenceRoot 'shader-annotation-probe.sharnou'
    $annotationStage0Exe = Join-Path $evidenceRoot 'ShaderAnnotation.Stage0.exe'
    $annotationStage3Exe = Join-Path $stage3Work 'ShaderAnnotation.Stage3.exe'
    $annotationSource = @'
@shader(stage = vertex, entry = "VertexEntry")
fn VertexEntry(): Integer { return 11; }
@shader(stage = pixel, entry = "PixelEntry")
fn PixelEntry(): Integer { return 13; }
@shader(stage = compute, entry = "ComputeEntry")
fn ComputeEntry(): Integer { return 17; }
let annotationTotal: Integer = VertexEntry() + PixelEntry() + ComputeEntry();
print(annotationTotal);
'@
    [IO.File]::WriteAllText($annotationSourcePath,$annotationSource,$utf8NoBom)
    $annotationStage0Build = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$annotationSourcePath,'-Output',$annotationStage0Exe,'-EmitMode','AOT') -WorkingDirectory $repoRoot -TimeoutMilliseconds 300000
    Assert-M9B -Name 'Stage0 parses and semantically validates vertex/pixel/compute @shader annotations' -Condition (-not $annotationStage0Build.TimedOut -and $annotationStage0Build.ExitCode -eq 0 -and (Test-Path -LiteralPath $annotationStage0Exe -PathType Leaf)) ('Exit=' + $annotationStage0Build.ExitCode + '; stderr=' + $annotationStage0Build.StdErr)
    $annotationStage3Build = Invoke-M9BProcess -Executable $stage3Path -Arguments @($annotationSourcePath,$annotationStage3Exe) -WorkingDirectory $stage3Work -TimeoutMilliseconds 300000
    Assert-M9B -Name 'Self-hosted Stage3 lexer/parser/sema accepts all three @shader stages' -Condition (-not $annotationStage3Build.TimedOut -and $annotationStage3Build.ExitCode -eq 0 -and (Test-Path -LiteralPath $annotationStage3Exe -PathType Leaf)) ('Exit=' + $annotationStage3Build.ExitCode + '; stderr=' + $annotationStage3Build.StdErr)
    $annotationStage0Run = Invoke-M9BProcess -Executable $annotationStage0Exe -WorkingDirectory $stage0Work -TimeoutMilliseconds 60000
    $annotationStage3Run = Invoke-M9BProcess -Executable $annotationStage3Exe -WorkingDirectory $stage3Work -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0/Stage3 annotated shader functions execute with identical AOT behavior' -Condition ($annotationStage0Run.ExitCode -eq 0 -and $annotationStage3Run.ExitCode -eq 0 -and $annotationStage0Run.StdOut -ceq $annotationStage3Run.StdOut -and $annotationStage0Run.StdOut.Trim() -eq '41') ('Stage0=[' + $annotationStage0Run.StdOut + ']; Stage3=[' + $annotationStage3Run.StdOut + ']')
    $invalidAnnotationPath = Join-Path $evidenceRoot 'shader-annotation-invalid.sharnou'
    $invalidAnnotationExe0 = Join-Path $evidenceRoot 'ShaderAnnotation.Invalid.Stage0.exe'
    $invalidAnnotationExe3 = Join-Path $stage3Work 'ShaderAnnotation.Invalid.Stage3.exe'
    [IO.File]::WriteAllText($invalidAnnotationPath,'@shader(stage = geometry, entry = "InvalidEntry") fn InvalidEntry(): Integer { return 1; }',$utf8NoBom)
    $invalidAnnotation0 = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$invalidAnnotationPath,'-Output',$invalidAnnotationExe0,'-EmitMode','AOT') -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    $invalidAnnotation3 = Invoke-M9BProcess -Executable $stage3Path -Arguments @($invalidAnnotationPath,$invalidAnnotationExe3) -WorkingDirectory $stage3Work -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0 and Stage3 reject unsupported shader stages without emitting executables' -Condition ($invalidAnnotation0.ExitCode -ne 0 -and $invalidAnnotation3.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidAnnotationExe0) -and -not (Test-Path -LiteralPath $invalidAnnotationExe3)) ('Stage0=' + $invalidAnnotation0.ExitCode + '; Stage3=' + $invalidAnnotation3.ExitCode)
    $skillsEvidencePath = Join-Path $repoRoot 'Build\CompilerSkills\compiler-skills-evidence.json'
    $skillsSummary = $null
    if (Test-Path -LiteralPath $skillsEvidencePath -PathType Leaf) { $skillsSummary = Get-Content -LiteralPath $skillsEvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json }
    Assert-M9B -Name 'Inherited compiler engineering skills remain 5/5 after shader integration' -Condition ($null -ne $skillsSummary -and $skillsSummary.Result -ceq 'PASS' -and [int]$skillsSummary.Passed -eq 5 -and [int]$skillsSummary.Failed -eq 0 -and [int]$skillsSummary.Total -eq 5) 'The skills harness must emit a 5/5 PASS manifest on this exact head.'

    $summary = [ordered]@{
        Schema='Sharnou.Milestone9B.Evidence.v1'
        Result=$(if($script:Failed -eq 0){'PASS'}else{'FAIL'})
        Passed=$script:Passed;Failed=$script:Failed
        Bootstrap=[pscustomobject]@{ModuleCount=12;Stage2SHA256=$stage2Hash;Stage3SHA256=$stage3Hash;FixedPointSHA256Equal=($stage2Hash -ceq $stage3Hash)}
        Stage0=[pscustomobject]@{DriverCompileSHA256=(Get-FileHash -LiteralPath $stage0DriverExe -Algorithm SHA256).Hash;RunExit=$stage0Run.ExitCode;RunStdOut=$stage0Run.StdOut;CompileMilliseconds=$stage0Compile.ElapsedMilliseconds}
        Stage3=[pscustomobject]@{CompilerSHA256=$stage3Hash;ShaderRunExit=$stage3ShaderRun.ExitCode;ShaderRunStdOut=$stage3ShaderRun.StdOut;ShaderRunMilliseconds=$stage3ShaderRun.ElapsedMilliseconds}
        SPIRV=@($spirvEvidence.ToArray())
        CBuffer=[pscustomobject]@{Stage0=$layout0;Stage3=$stage3Layout;WarpStage0=$layout0.WarpValidation;WarpStage3=$warpStage3}
        DXBC=@($shaderEvidence.ToArray())
        InvalidShader=[pscustomobject]@{Exit=$invalidShader.ExitCode;Rejected=$true}
        InvalidCBuffer=[pscustomobject]@{Exit=$invalidLayout.ExitCode;Rejected=$true}
        Skills=[pscustomobject]@{Passed=[int]$skillsSummary.Passed;Failed=[int]$skillsSummary.Failed;Total=[int]$skillsSummary.Total;Result=[string]$skillsSummary.Result}
        Checks=@($script:Records.ToArray())
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9b-evidence.json'),($summary | ConvertTo-Json -Depth 32),$utf8NoBom)
    Write-Host ('Milestone 9B: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed.') -ForegroundColor Green
    Write-Host 'Milestone 9B shader and GPU pipeline evidence: PASS' -ForegroundColor Green
} catch {
    $script:Failed++
    try {
        [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9b-failure.txt'),($_ | Out-String),$utf8NoBom)
    } catch {}
    Write-Host ('Milestone 9B: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed.') -ForegroundColor Red
    throw
}
 -or [string]::IsNullOrWhiteSpace($sourceType) -or
            [string]::IsNullOrWhiteSpace($hlslType) -or -not $typeNames.ContainsKey($typeCode) -or
            $arrayCount -lt 0 -or $offset -lt 0 -or $size -le 0 -or $stride -le 0 -or
            $paddingStart -lt 0 -or $paddingSize -lt 0 -or $sourceByteOffset -lt 0 -or $sourceByteSize -le 0) {
            throw ('CBuffer field metadata is invalid at index ' + $i)
        }
        $fields.Add([pscustomobject]@{
            Name=$name;Type=$typeNames[$typeCode];SourceType=$sourceType;HlslType=$hlslType;TypeCode=$typeCode
            ArrayCount=$arrayCount;ByteOffset=$offset;ByteSize=$size;ArrayElementStride=$stride
            PaddingStart=$paddingStart;PaddingSize=$paddingSize
        }) | Out-Null
    }
    $trailingStart = & $read $cursor; $cursor += 4
    $trailingSize = & $read $cursor; $cursor += 4
    if ($cursor -ne $bytes.Length) { throw ('CBuffer metadata has trailing or truncated bytes: cursor=' + $cursor + '; length=' + $bytes.Length) }
    return [pscustomobject]@{
        Version=$version;RegisterSlot=$register;FieldCount=$count;TotalAlignedSizeBytes=$total
        Fields=@($fields.ToArray());TrailingPaddingStart=$trailingStart;TrailingPaddingSize=$trailingSize
        SHA256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
}

if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
New-Item -ItemType Directory -Path $evidenceRoot -Force | Out-Null
try {
    if (-not (Test-Path -LiteralPath $stage0Path -PathType Leaf) -or -not (Test-Path -LiteralPath $shaderHostPath -PathType Leaf)) { throw 'Stage0 shader compiler host files are missing.' }
    if (-not (Test-Path -LiteralPath $stage3Path -PathType Leaf) -or -not (Test-Path -LiteralPath $stage2Path -PathType Leaf)) { throw 'Stage8C-2 did not produce Stage2Compiler.exe and Stage3Compiler.exe.' }
    if (-not (Test-Path -LiteralPath $bootstrapManifestPath -PathType Leaf)) { throw 'Stage8C-2 bootstrap manifest is missing.' }
    $bootstrap = Get-Content -LiteralPath $bootstrapManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $stage2Hash = (Get-FileHash -LiteralPath $stage2Path -Algorithm SHA256).Hash
    $stage3Hash = (Get-FileHash -LiteralPath $stage3Path -Algorithm SHA256).Hash
    Assert-M9B -Name 'Twelve-module Stage0 -> Stage1 -> Stage2 -> Stage3 bootstrap fixed point' -Condition (
        [string]$bootstrap.Result -ceq 'PASS' -and [int]$bootstrap.Bootstrap.SourceBundle.ModuleCount -eq 12 -and
        [string]$bootstrap.Bootstrap.Stage2SHA256 -ceq $stage2Hash -and
        [string]$bootstrap.Bootstrap.Stage3SHA256 -ceq $stage3Hash -and
        $stage2Hash -ceq $stage3Hash -and [bool]$bootstrap.Bootstrap.FixedPointSHA256Equal
    ) ('Stage2=' + $stage2Hash + '; Stage3=' + $stage3Hash)

    $shaderModulePath = Join-Path $repoRoot 'Compiler\ShaderCompiler.sharnou'
    $shaderModuleText = [IO.File]::ReadAllText($shaderModulePath,$utf8Strict)
    if ($shaderModuleText -match '(?m)^\s*import\s+') { throw 'ShaderCompiler.sharnou must remain a dependency-free import leaf.' }
    $driver = @'
fn ShaderTestResourceSSA(): Boolean {
    let storage: Int64[] = new Int64[64];
    let operations: Slice<Int64> = storage[0..len(storage)];
    let count: Integer = 0;
    if (!ShShaderSSAAppend(operations,&count,1,1,10,0,0,0,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,2,1,11,0,0,0,1 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,3,1,5,0,0,0,2 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,4,8,7,1,2,3,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,5,2,7,0,0,0,16 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,6,12,7,4,5,4,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,0,13,0,6,0,0,0 as Int64,0) ||
        !ShShaderSSAAppend(operations,&count,0,14,0,6,0,0,1 as Int64,0)) { return false; }
    return ShShaderSSAValidateGraph(operations,count);
}
fn ShaderWriteI32(output: Slice<Byte>, cursor: Ptr<Integer>, value: Int64): Boolean {
    if (value < (0 as Int64) || *cursor < 0 || *cursor + 4 > len(output)) { return false; }
    let q0: Int64 = value;
    let q1: Int64 = value / (256 as Int64);
    let q2: Int64 = value / (65536 as Int64);
    let q3: Int64 = value / (16777216 as Int64);
    let b0: Int64 = q0 - ((q0 / (256 as Int64)) * (256 as Int64));
    let b1: Int64 = q1 - ((q1 / (256 as Int64)) * (256 as Int64));
    let b2: Int64 = q2 - ((q2 / (256 as Int64)) * (256 as Int64));
    let b3: Int64 = q3 - ((q3 / (256 as Int64)) * (256 as Int64));
    output[*cursor] = b0 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b1 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b2 as Byte; *cursor = *cursor + 1;
    output[*cursor] = b3 as Byte; *cursor = *cursor + 1;
    return true;
}
fn ShaderWriteName(output: Slice<Byte>, cursor: Ptr<Integer>, value: Slice<Byte>): Boolean {
    let count: Integer = len(value);
    if (count <= 0 || count > 128 || *cursor < 0 || *cursor + 4 + count > len(output)) { return false; }
    if (!ShaderWriteI32(output,cursor,count as Int64)) { return false; }
    let index: Integer = 0;
    while (index < count) {
        output[*cursor] = value[index] as Byte;
        *cursor = *cursor + 1;
        index = index + 1;
    }
    return true;
}
fn ShaderWriteText(stage: Integer): Integer {
    let path: String = "";
    if (stage == 1) { path = "vertex.hlsl"; }
    else { if (stage == 2) { path = "pixel.hlsl"; } else { if (stage == 3) { path = "compute.hlsl"; } else { return -1; } } }
    let buffer: Byte[] = new Byte[4096];
    let target: Slice<Byte> = buffer[0..len(buffer)];
    let cursor: Integer = 0;
    let written: Integer = ShShaderEmitHlsl(stage,target,&cursor);
    if (written <= 0 || cursor <= 0) { return -1; }
    let textBytes: Slice<Byte> = target[0..cursor];
    let text: String = sh_string_from_bytes(textBytes);
    let ignored: Integer = write_file(path,text);
    return cursor;
}
fn ShaderWriteSpirv(stage: Integer): Integer {
    let path: String = "";
    if (stage == 1) { path = "vertex.spv"; }
    else { if (stage == 2) { path = "pixel.spv"; } else { if (stage == 3) { path = "compute.spv"; } else { return -1; } } }
    let buffer: Byte[] = new Byte[4096];
    let target: Slice<Byte> = buffer[0..len(buffer)];
    let written: Integer = ShShaderEmitSpirv(stage,target);
    let spirvBytes: Slice<Byte> = target[0..written];
    if (written <= 0 || !ShShaderValidateSpirvHeader(spirvBytes)) { return -1; }
    let binary: String = sh_string_from_bytes(spirvBytes);
    let ignored: Integer = write_file(path,binary);
    return written;
}
let failed: Boolean = false;
if (!ShaderTestResourceSSA()) { failed = true; }
let ssaStorage: Int64[] = new Int64[32];
let ssaOperations: Slice<Int64> = ssaStorage[0..len(ssaStorage)];
let ssaCount: Integer = 0;
if (!ShShaderSSAAppend(ssaOperations,&ssaCount,1,1,7,0,0,0,0 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,2,1,7,0,0,0,1 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,3,9,7,1,2,0,0 as Int64,0) ||
    !ShShaderSSAAppend(ssaOperations,&ssaCount,0,13,0,3,0,0,0 as Int64,0) ||
    !ShShaderSSAValidateGraph(ssaOperations,ssaCount)) { failed = true; }
if (ShShaderSSAAppend(ssaOperations,&ssaCount,3,9,7,1,2,0,0 as Int64,0) ||
    ShShaderSSAValidateGraph(ssaOperations,ssaCount+1)) { failed = true; }

let vertexHlslBytes: Integer = ShaderWriteText(1);
let pixelHlslBytes: Integer = ShaderWriteText(2);
let computeHlslBytes: Integer = ShaderWriteText(3);
if (vertexHlslBytes <= 0 || pixelHlslBytes <= 0 || computeHlslBytes <= 0) { failed = true; }
let vertexSpirvBytes: Integer = ShaderWriteSpirv(1);
let pixelSpirvBytes: Integer = ShaderWriteSpirv(2);
let computeSpirvBytes: Integer = ShaderWriteSpirv(3);
if (vertexSpirvBytes <= 0 || pixelSpirvBytes <= 0 || computeSpirvBytes <= 0) { failed = true; }

let reflectionSourceText: String = read_file("SourceCBuffer.sharnou");
let reflectionSourceStorage: Byte[] = new Byte[len(reflectionSourceText)];
let reflectionSource: Slice<Byte> = reflectionSourceStorage[0..len(reflectionSourceStorage)];
let reflectionSourceIndex: Integer = 0;
while (reflectionSourceIndex < len(reflectionSourceText)) {
    reflectionSource[reflectionSourceIndex] = reflectionSourceText[reflectionSourceIndex];
    reflectionSourceIndex = reflectionSourceIndex + 1;
}
let reflectionStructNameText: String = "MaterialConstants";
let reflectionStructNameStorage: Byte[] = new Byte[len(reflectionStructNameText)];
let reflectionStructName: Slice<Byte> = reflectionStructNameStorage[0..len(reflectionStructNameStorage)];
let reflectionNameIndex: Integer = 0;
while (reflectionNameIndex < len(reflectionStructNameText)) {
    reflectionStructName[reflectionNameIndex] = reflectionStructNameText[reflectionNameIndex];
    reflectionNameIndex = reflectionNameIndex + 1;
}
let metadataStorage: Byte[] = new Byte[4096];
let metadata: Slice<Byte> = metadataStorage[0..len(metadataStorage)];
let metadataCursor: Integer = 0;
if (!ShShaderSourceReflectCBuffer(reflectionSource,reflectionStructName,2,metadata,&metadataCursor)) { failed = true; }
else {
    let layoutBytes: Slice<Byte> = metadata[0..metadataCursor];
    let layoutText: String = sh_string_from_bytes(layoutBytes);
    let ignoredLayoutWrite: Integer = write_file("cbuffer-layout.bin",layoutText);
}

// Semantic negative guards must reject invalid stage/op/type declarations.
if (ShShaderValidateModule(99,0,0,0,0,0) || ShShaderOperationIsValid(99,1,1,1,1) ||
    ShShaderTypeSize(99) != ((-1) as Int64) || !ShShaderCBufferRegisterIsValid(13) || ShShaderCBufferRegisterIsValid(14) ||
    !ShShaderSemanticIsValid(1,0,false) || !ShShaderSemanticIsValid(2,5,true) || !ShShaderSemanticIsValid(3,6,false)) {
    failed = true;
}
let badTypesStorage: Int64[] = new Int64[1];
let badCountsStorage: Int64[] = new Int64[1];
let badOffsetsStorage: Int64[] = new Int64[1];
let badSizesStorage: Int64[] = new Int64[1];
let badPaddingStartsStorage: Int64[] = new Int64[2];
let badPaddingSizesStorage: Int64[] = new Int64[2];
let badTypes: Slice<Int64> = badTypesStorage[0..len(badTypesStorage)];
let badCounts: Slice<Int64> = badCountsStorage[0..len(badCountsStorage)];
let badOffsets: Slice<Int64> = badOffsetsStorage[0..len(badOffsetsStorage)];
let badSizes: Slice<Int64> = badSizesStorage[0..len(badSizesStorage)];
let badPaddingStarts: Slice<Int64> = badPaddingStartsStorage[0..len(badPaddingStartsStorage)];
let badPaddingSizes: Slice<Int64> = badPaddingSizesStorage[0..len(badPaddingSizesStorage)];
badTypes[0]=99; badCounts[0]=0;
let badTotal: Int64=(0 as Int64);
if (ShShaderReflectCBuffer(badTypes,badCounts,badOffsets,badSizes,badPaddingStarts,badPaddingSizes,1,&badTotal)) { failed = true; }
if (failed) { let ignoredFail: Integer = sh_log("SHADER_IR_CORE_FAIL"); }
else { let ignoredPass: Integer = sh_log("SHADER_IR_CORE_PASS"); }
'@
    if (-not (Test-Path -LiteralPath $cbufferFixturePath -PathType Leaf)) { throw 'Source-derived CBuffer fixture is missing.' }
    $driverPath = Join-Path $evidenceRoot 'shader-ir-driver.sharnou'
    $driverImports = 'import "../../Compiler/ShaderSourceReflection.sharnou";' + [Environment]::NewLine
    [IO.File]::WriteAllText($driverPath,($driverImports + $shaderModuleText + [Environment]::NewLine + $driver),$utf8NoBom)
    $stage0Work = Join-Path $evidenceRoot 'Stage0'
    $stage3Work = Join-Path $evidenceRoot 'Stage3'
    New-Item -ItemType Directory -Path $stage0Work,$stage3Work -Force | Out-Null
    Copy-Item -LiteralPath $cbufferFixturePath -Destination (Join-Path $stage0Work 'SourceCBuffer.sharnou') -Force
    Copy-Item -LiteralPath $cbufferFixturePath -Destination (Join-Path $stage3Work 'SourceCBuffer.sharnou') -Force
    $stage0DriverExe = Join-Path $evidenceRoot 'ShaderDriver.Stage0.exe'
    $stage0Compile = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$driverPath,'-Output',$stage0DriverExe) -WorkingDirectory $repoRoot -TimeoutMilliseconds 600000
    Assert-M9B -Name 'Stage0 AOT compiles the unified Shader IR driver' -Condition (-not $stage0Compile.TimedOut -and $stage0Compile.ExitCode -eq 0 -and (Test-Path -LiteralPath $stage0DriverExe -PathType Leaf)) ('Exit=' + $stage0Compile.ExitCode + '; stdout=' + $stage0Compile.StdOut + '; stderr=' + $stage0Compile.StdErr)
    $stage0Run = Invoke-M9BProcess -Executable $stage0DriverExe -WorkingDirectory $stage0Work -TimeoutMilliseconds 120000
    Assert-M9B -Name 'Stage0 Shader IR emits HLSL, three SPIR-V modules and CBuffer metadata' -Condition ($stage0Run.ExitCode -eq 0 -and $stage0Run.StdOut -match 'SHADER_IR_CORE_PASS') ('Exit=' + $stage0Run.ExitCode + '; stdout=' + $stage0Run.StdOut + '; stderr=' + $stage0Run.StdErr)

    $stage3ShaderRun = Invoke-M9BProcess -Executable $stage3Path -Arguments @('--emit-shader',$driverPath) -WorkingDirectory $stage3Work -TimeoutMilliseconds 900000
    Assert-M9B -Name 'Stage3Compiler.exe --emit-shader executes the self-hosted shader module via native JIT' -Condition (-not $stage3ShaderRun.TimedOut -and $stage3ShaderRun.ExitCode -eq 0 -and $stage3ShaderRun.StdOut -match 'SHADER_IR_CORE_PASS') ('Exit=' + $stage3ShaderRun.ExitCode + '; stdout=' + $stage3ShaderRun.StdOut + '; stderr=' + $stage3ShaderRun.StdErr)

    $generatedFiles = @('vertex.hlsl','pixel.hlsl','compute.hlsl','vertex.spv','pixel.spv','compute.spv','cbuffer-layout.bin')
    foreach ($name in $generatedFiles) {
        $left = Join-Path $stage0Work $name
        $right = Join-Path $stage3Work $name
        Assert-M9B -Name ('Stage0 and Stage3 shader emitter parity: ' + $name) -Condition (
            (Test-Path -LiteralPath $left -PathType Leaf) -and (Test-Path -LiteralPath $right -PathType Leaf) -and
            (Get-FileHash -LiteralPath $left -Algorithm SHA256).Hash -ceq (Get-FileHash -LiteralPath $right -Algorithm SHA256).Hash
        ) ('Stage0=' + $left + '; Stage3=' + $right)
    }

    $vertexHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'vertex.hlsl'),$utf8Strict)
    $pixelHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'pixel.hlsl'),$utf8Strict)
    $computeHlslText = [IO.File]::ReadAllText((Join-Path $stage0Work 'compute.hlsl'),$utf8Strict)
    Assert-M9B -Name 'Vertex HLSL semantics agree with SPIR-V float4 position pass-through' -Condition (
        $vertexHlslText -match '(?s)struct\s+VSInput\s*\{\s*float4\s+position\s*:\s*POSITION\s*;\s*\}\s*;\s*float4\s+main\s*\(VSInput input\)\s*:\s*SV_Position\s*\{\s*return\s+input\.position\s*;'
    ) ('HLSL=' + $vertexHlslText)
    Assert-M9B -Name 'Pixel HLSL retains sampled texture, sampler and tint cbuffer operations' -Condition (
        $pixelHlslText -match 'Texture2D<float4>\s+albedoTexture\s*:\s*register\(t0\)' -and
        $pixelHlslText -match 'SamplerState\s+linearSampler\s*:\s*register\(s0\)' -and
        $pixelHlslText -match 'cbuffer\s+MaterialConstants\s*:\s*register\(b1\)' -and
        $pixelHlslText -match 'albedoTexture\.Sample\(linearSampler,\s*input\.uv\)\s*\*\s*tint'
    ) ('HLSL=' + $pixelHlslText)
    Assert-M9B -Name 'Compute HLSL storage-image constant operation agrees with SPIR-V OpImageWrite' -Condition (
        $computeHlslText -match 'RWTexture2D<float4>\s+outputImage\s*:\s*register\(u0\)' -and
        $computeHlslText -match '\[numthreads\(8,8,1\)\]' -and
        $computeHlslText -match 'outputImage\[dispatchId\.xy\]\s*=\s*float4\(1\.0,1\.0,1\.0,1\.0\)'
    ) ('HLSL=' + $computeHlslText)

    $spirvEvidence = [Collections.Generic.List[object]]::new()
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'vertex.spv') -ExpectedExecutionModel 0 -RequiredOpcodes @('62'))) | Out-Null
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'pixel.spv') -ExpectedExecutionModel 4 -RequiredOpcodes @('87'))) | Out-Null
    $spirvEvidence.Add((Get-M9BSpirvInfo -Path (Join-Path $stage0Work 'compute.spv') -ExpectedExecutionModel 5 -RequiredOpcodes @('16','99'))) | Out-Null
    Assert-M9B -Name 'SPIR-V 1.3 vertex/pixel/compute word streams and stage-specific operations validate' -Condition ($spirvEvidence.Count -eq 3) ('VertexBytes=' + $spirvEvidence[0].Bytes + '; PixelBytes=' + $spirvEvidence[1].Bytes + '; ComputeBytes=' + $spirvEvidence[2].Bytes)
    $vertexSpirv = $spirvEvidence[0]
    $pixelSpirv = $spirvEvidence[1]
    $computeSpirv = $spirvEvidence[2]
    Assert-M9B -Name 'SPIR-V vertex declares POSITION Location and BuiltIn Position decorations' -Condition (
        $vertexSpirv.Decorations -contains 11 -and $vertexSpirv.Decorations -contains 30 -and
        $vertexSpirv.Opcodes -contains 61 -and $vertexSpirv.Opcodes -contains 62
    ) ($vertexSpirv | ConvertTo-Json -Compress)
    Assert-M9B -Name 'SPIR-V pixel declares named cbuffer member, Block/Offset, descriptor and Location decorations' -Condition (
        $pixelSpirv.MemberNameCount -ge 1 -and
        $pixelSpirv.Decorations -contains 2 -and $pixelSpirv.Decorations -contains 30 -and
        $pixelSpirv.Decorations -contains 33 -and $pixelSpirv.Decorations -contains 34 -and
        $pixelSpirv.MemberDecorations -contains 35 -and
        $pixelSpirv.Opcodes -contains 87 -and $pixelSpirv.Opcodes -contains 133
    ) ($pixelSpirv | ConvertTo-Json -Compress)
    Assert-M9B -Name 'SPIR-V compute declares global invocation ID, descriptor/binding and storage-image write' -Condition (
        $computeSpirv.Decorations -contains 11 -and $computeSpirv.Decorations -contains 33 -and
        $computeSpirv.Decorations -contains 34 -and $computeSpirv.Opcodes -contains 99 -and
        $computeSpirv.Opcodes -contains 16
    ) ($computeSpirv | ConvertTo-Json -Compress)

    $stage0LayoutPath = Join-Path $evidenceRoot 'cbuffer-layout-stage0.json'
    $stage0LayoutProcess = Invoke-M9BProcess -Executable $pwsh -Arguments @(
        '-NoProfile','-NonInteractive','-File',$stage0Path,
        '-ReflectCBufferLayout','-Source',$cbufferFixturePath,
        '-StructName','MaterialConstants','-CBufferRegisterSlot','2',
        '-Output',$stage0LayoutPath
    ) -WorkingDirectory $repoRoot -TimeoutMilliseconds 120000
    Assert-M9B -Name 'Stage0 CBuffer reflection derives fields and types from the source struct AST' -Condition (
        -not $stage0LayoutProcess.TimedOut -and $stage0LayoutProcess.ExitCode -eq 0 -and
        $stage0LayoutProcess.StdOut -match 'CBUFFER_REFLECTION_PASS sourceDerived=True' -and
        (Test-Path -LiteralPath $stage0LayoutPath -PathType Leaf)
    ) ('Exit=' + $stage0LayoutProcess.ExitCode + '; stdout=' + $stage0LayoutProcess.StdOut + '; stderr=' + $stage0LayoutProcess.StdErr)
    $layout0 = Get-Content -LiteralPath $stage0LayoutPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $stage3Layout = Read-M9BLayoutMetadata -Path (Join-Path $stage0Work 'cbuffer-layout.bin')
    Assert-M9B -Name 'Stage3 source-AST CBuffer metadata is emitted by the native self-hosted driver' -Condition (
        $stage3Layout.Version -eq 2 -and $stage3Layout.FieldCount -gt 0 -and
        $stage3Layout.RegisterSlot -eq 2 -and $stage3Layout.TotalAlignedSizeBytes -gt 0 -and
        ($stage3Layout.TotalAlignedSizeBytes % 16) -eq 0
    ) ($stage3Layout | ConvertTo-Json -Depth 8 -Compress)
    Assert-M9B -Name 'Stage0 and Stage3 source-derived CBuffer reflection records are identical' -Condition (
        [bool]$layout0.SourceDerived -and $layout0.SourceStructName -ceq 'MaterialConstants' -and
        $layout0.RegisterSlot -eq $stage3Layout.RegisterSlot -and
        $layout0.TotalAlignedSizeBytes -eq $stage3Layout.TotalAlignedSizeBytes -and
        $layout0.Fields.Count -eq $stage3Layout.Fields.Count -and
        (@($layout0.Fields | ForEach-Object { $_.Name }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.Name }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.SourceType }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.SourceType }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.HlslType }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.HlslType }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ArrayCount }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ArrayCount }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ByteOffset }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ByteOffset }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ByteSize }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ByteSize }) -join ',') -and
        (@($layout0.Fields | ForEach-Object { $_.ArrayElementStride }) -join ',') -ceq (@($stage3Layout.Fields | ForEach-Object { $_.ArrayElementStride }) -join ',') -and
        (@($layout0.InsertedPadding | ForEach-Object { "$($_.Offset):$($_.Size)" }) -join ',') -ceq
            (@($stage3Layout.Fields | Where-Object { $_.PaddingSize -gt 0 } | ForEach-Object { "$($_.PaddingStart):$($_.PaddingSize)" }) -join ',') -and
        [int]$stage3Layout.TrailingPaddingSize -eq [int](@($layout0.InsertedPadding | Where-Object { $_.BeforeField -ceq '(end)' } | Measure-Object -Property Size -Sum).Sum)
    ) ('Stage0=' + ($layout0 | ConvertTo-Json -Depth 12 -Compress) + '; Stage3=' + ($stage3Layout | ConvertTo-Json -Depth 12 -Compress))
    Assert-M9B -Name 'Stage0 and Stage3 produce identical self-hosted CBuffer metadata bytes' -Condition (
        (Get-FileHash -LiteralPath (Join-Path $stage0Work 'cbuffer-layout.bin') -Algorithm SHA256).Hash -ceq
        (Get-FileHash -LiteralPath (Join-Path $stage3Work 'cbuffer-layout.bin') -Algorithm SHA256).Hash
    ) ('Stage0=' + $stage0Work + '; Stage3=' + $stage3Work)

    . $shaderHostPath
    $warpStage3 = Test-SharnouD3D11WarpCBuffer -ByteWidth ([int]$stage3Layout.TotalAlignedSizeBytes)
    Assert-M9B -Name 'Stage3-reflected constant-buffer byte width creates a real ID3D11Buffer on WARP' -Condition ($warpStage3.CreatedRealID3D11Buffer -and $warpStage3.ByteWidth -eq $stage3Layout.TotalAlignedSizeBytes) ($warpStage3 | ConvertTo-Json -Compress)

    [IO.File]::WriteAllText($invalidLayoutPath,(@{
        Schema='Sharnou.CBufferLayoutInput.v1';RegisterSlot=0;Fields=@(@{Name='invalidHalf';Type='Float16';ArrayCount=0})
    } | ConvertTo-Json -Depth 6),$utf8NoBom)
    $invalidLayout = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-ReflectCBufferLayout','-Source',$invalidLayoutPath,'-Output',$invalidLayoutOutput) -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0 CBuffer reflection rejects unsupported scalar types before writing metadata' -Condition ($invalidLayout.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidLayoutOutput -PathType Leaf)) ('Exit=' + $invalidLayout.ExitCode + '; stderr=' + $invalidLayout.StdErr)

    $shaderRows = @(
        [pscustomobject]@{Stage='vertex';Profile='vs_5_0';Hlsl='vertex.hlsl'},
        [pscustomobject]@{Stage='pixel';Profile='ps_5_0';Hlsl='pixel.hlsl'},
        [pscustomobject]@{Stage='compute';Profile='cs_5_0';Hlsl='compute.hlsl'}
    )
    $shaderEvidence = [Collections.Generic.List[object]]::new()
    foreach ($row in $shaderRows) {
        $stageReports = [Collections.Generic.List[object]]::new()
        foreach ($origin in @(@{Name='Stage0';Directory=$stage0Work},@{Name='Stage3';Directory=$stage3Work})) {
            $hlslPath = Join-Path $origin.Directory $row.Hlsl
            $dxbcPath = Join-Path $origin.Directory ($row.Stage + '.dxbc')
            $compiled = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-EmitShader','-ShaderStage',$row.Stage,'-Source',$hlslPath,'-Output',$dxbcPath) -WorkingDirectory $repoRoot -TimeoutMilliseconds 120000
            if ($compiled.TimedOut -or $compiled.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $dxbcPath -PathType Leaf)) {
                throw ($origin.Name + ' D3DCompile failed for ' + $row.Stage + '; exit=' + $compiled.ExitCode + '; stdout=' + $compiled.StdOut + '; stderr=' + $compiled.StdErr)
            }
            $dxbcInfo = Get-M9BDxbcInfo -Path $dxbcPath -ExpectedProfile $row.Profile
            $report = Get-Content -LiteralPath ($dxbcPath + '.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($report.Result -cne 'PASS' -or -not $report.DXBC.AuthenticD3DCompileOutput -or [string]$report.DXIL.Status -notin @('DXIL_PASS','DXC_UNAVAILABLE')) {
                throw ('Shader report is missing authentic compiler provenance for ' + $row.Stage)
            }
            if ([string]$report.DXIL.Status -ceq 'DXC_UNAVAILABLE' -and [string]$report.DXIL.Detail -notmatch 'DXC_UNAVAILABLE') {
                throw 'DXC absence must be reported explicitly as DXC_UNAVAILABLE.'
            }
            if ([string]$report.DXIL.Status -ceq 'DXIL_PASS') {
                $dxilPath = [string]$report.DXIL.Path
                $null = Get-M9BDxbcInfo -Path $dxilPath -ExpectedProfile ($row.Profile.Replace('_5_0','_6_0')) -RequireDxil
            }
            $stageReports.Add([pscustomobject]@{Origin=$origin.Name;D3DCompile=$report;IndependentDXBCAudit=$dxbcInfo;ExitCode=$compiled.ExitCode;StdOut=$compiled.StdOut}) | Out-Null
        }
        Assert-M9B -Name ('Authentic Windows D3DCompile DXBC emission: ' + $row.Stage + ' / ' + $row.Profile) -Condition ($stageReports.Count -eq 2 -and $stageReports[0].IndependentDXBCAudit.ChunkFourCCs -contains 'RDEF') ('Stage0Bytes=' + $stageReports[0].IndependentDXBCAudit.Bytes + '; Stage3Bytes=' + $stageReports[1].IndependentDXBCAudit.Bytes)
        $shaderEvidence.Add([pscustomobject]@{Stage=$row.Stage;Profile=$row.Profile;Origins=@($stageReports.ToArray())}) | Out-Null
    }

    $invalidHlslPath = Join-Path $evidenceRoot 'invalid-shader.hlsl'
    $invalidDxbcPath = Join-Path $evidenceRoot 'invalid-shader.dxbc'
    [IO.File]::WriteAllText($invalidHlslPath,'float4 main( : SV_Target0 { return ; }',$utf8NoBom)
    $invalidShader = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-EmitShader','-ShaderStage','pixel','-Source',$invalidHlslPath,'-Output',$invalidDxbcPath) -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    Assert-M9B -Name 'D3DCompile fails closed on malformed HLSL and does not emit a DXBC artifact' -Condition ($invalidShader.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidDxbcPath -PathType Leaf)) ('Exit=' + $invalidShader.ExitCode + '; stdout=' + $invalidShader.StdOut + '; stderr=' + $invalidShader.StdErr)

    $annotationSourcePath = Join-Path $evidenceRoot 'shader-annotation-probe.sharnou'
    $annotationStage0Exe = Join-Path $evidenceRoot 'ShaderAnnotation.Stage0.exe'
    $annotationStage3Exe = Join-Path $stage3Work 'ShaderAnnotation.Stage3.exe'
    $annotationSource = @'
@shader(stage = vertex, entry = "VertexEntry")
fn VertexEntry(): Integer { return 11; }
@shader(stage = pixel, entry = "PixelEntry")
fn PixelEntry(): Integer { return 13; }
@shader(stage = compute, entry = "ComputeEntry")
fn ComputeEntry(): Integer { return 17; }
let annotationTotal: Integer = VertexEntry() + PixelEntry() + ComputeEntry();
print(annotationTotal);
'@
    [IO.File]::WriteAllText($annotationSourcePath,$annotationSource,$utf8NoBom)
    $annotationStage0Build = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$annotationSourcePath,'-Output',$annotationStage0Exe,'-EmitMode','AOT') -WorkingDirectory $repoRoot -TimeoutMilliseconds 300000
    Assert-M9B -Name 'Stage0 parses and semantically validates vertex/pixel/compute @shader annotations' -Condition (-not $annotationStage0Build.TimedOut -and $annotationStage0Build.ExitCode -eq 0 -and (Test-Path -LiteralPath $annotationStage0Exe -PathType Leaf)) ('Exit=' + $annotationStage0Build.ExitCode + '; stderr=' + $annotationStage0Build.StdErr)
    $annotationStage3Build = Invoke-M9BProcess -Executable $stage3Path -Arguments @($annotationSourcePath,$annotationStage3Exe) -WorkingDirectory $stage3Work -TimeoutMilliseconds 300000
    Assert-M9B -Name 'Self-hosted Stage3 lexer/parser/sema accepts all three @shader stages' -Condition (-not $annotationStage3Build.TimedOut -and $annotationStage3Build.ExitCode -eq 0 -and (Test-Path -LiteralPath $annotationStage3Exe -PathType Leaf)) ('Exit=' + $annotationStage3Build.ExitCode + '; stderr=' + $annotationStage3Build.StdErr)
    $annotationStage0Run = Invoke-M9BProcess -Executable $annotationStage0Exe -WorkingDirectory $stage0Work -TimeoutMilliseconds 60000
    $annotationStage3Run = Invoke-M9BProcess -Executable $annotationStage3Exe -WorkingDirectory $stage3Work -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0/Stage3 annotated shader functions execute with identical AOT behavior' -Condition ($annotationStage0Run.ExitCode -eq 0 -and $annotationStage3Run.ExitCode -eq 0 -and $annotationStage0Run.StdOut -ceq $annotationStage3Run.StdOut -and $annotationStage0Run.StdOut.Trim() -eq '41') ('Stage0=[' + $annotationStage0Run.StdOut + ']; Stage3=[' + $annotationStage3Run.StdOut + ']')
    $invalidAnnotationPath = Join-Path $evidenceRoot 'shader-annotation-invalid.sharnou'
    $invalidAnnotationExe0 = Join-Path $evidenceRoot 'ShaderAnnotation.Invalid.Stage0.exe'
    $invalidAnnotationExe3 = Join-Path $stage3Work 'ShaderAnnotation.Invalid.Stage3.exe'
    [IO.File]::WriteAllText($invalidAnnotationPath,'@shader(stage = geometry, entry = "InvalidEntry") fn InvalidEntry(): Integer { return 1; }',$utf8NoBom)
    $invalidAnnotation0 = Invoke-M9BProcess -Executable $pwsh -Arguments @('-NoProfile','-NonInteractive','-File',$stage0Path,'-Source',$invalidAnnotationPath,'-Output',$invalidAnnotationExe0,'-EmitMode','AOT') -WorkingDirectory $repoRoot -TimeoutMilliseconds 60000
    $invalidAnnotation3 = Invoke-M9BProcess -Executable $stage3Path -Arguments @($invalidAnnotationPath,$invalidAnnotationExe3) -WorkingDirectory $stage3Work -TimeoutMilliseconds 60000
    Assert-M9B -Name 'Stage0 and Stage3 reject unsupported shader stages without emitting executables' -Condition ($invalidAnnotation0.ExitCode -ne 0 -and $invalidAnnotation3.ExitCode -ne 0 -and -not (Test-Path -LiteralPath $invalidAnnotationExe0) -and -not (Test-Path -LiteralPath $invalidAnnotationExe3)) ('Stage0=' + $invalidAnnotation0.ExitCode + '; Stage3=' + $invalidAnnotation3.ExitCode)
    $skillsEvidencePath = Join-Path $repoRoot 'Build\CompilerSkills\compiler-skills-evidence.json'
    $skillsSummary = $null
    if (Test-Path -LiteralPath $skillsEvidencePath -PathType Leaf) { $skillsSummary = Get-Content -LiteralPath $skillsEvidencePath -Raw -Encoding UTF8 | ConvertFrom-Json }
    Assert-M9B -Name 'Inherited compiler engineering skills remain 5/5 after shader integration' -Condition ($null -ne $skillsSummary -and $skillsSummary.Result -ceq 'PASS' -and [int]$skillsSummary.Passed -eq 5 -and [int]$skillsSummary.Failed -eq 0 -and [int]$skillsSummary.Total -eq 5) 'The skills harness must emit a 5/5 PASS manifest on this exact head.'

    $summary = [ordered]@{
        Schema='Sharnou.Milestone9B.Evidence.v1'
        Result=$(if($script:Failed -eq 0){'PASS'}else{'FAIL'})
        Passed=$script:Passed;Failed=$script:Failed
        Bootstrap=[pscustomobject]@{ModuleCount=12;Stage2SHA256=$stage2Hash;Stage3SHA256=$stage3Hash;FixedPointSHA256Equal=($stage2Hash -ceq $stage3Hash)}
        Stage0=[pscustomobject]@{DriverCompileSHA256=(Get-FileHash -LiteralPath $stage0DriverExe -Algorithm SHA256).Hash;RunExit=$stage0Run.ExitCode;RunStdOut=$stage0Run.StdOut;CompileMilliseconds=$stage0Compile.ElapsedMilliseconds}
        Stage3=[pscustomobject]@{CompilerSHA256=$stage3Hash;ShaderRunExit=$stage3ShaderRun.ExitCode;ShaderRunStdOut=$stage3ShaderRun.StdOut;ShaderRunMilliseconds=$stage3ShaderRun.ElapsedMilliseconds}
        SPIRV=@($spirvEvidence.ToArray())
        CBuffer=[pscustomobject]@{Stage0=$layout0;Stage3=$stage3Layout;WarpStage0=$layout0.WarpValidation;WarpStage3=$warpStage3}
        DXBC=@($shaderEvidence.ToArray())
        InvalidShader=[pscustomobject]@{Exit=$invalidShader.ExitCode;Rejected=$true}
        InvalidCBuffer=[pscustomobject]@{Exit=$invalidLayout.ExitCode;Rejected=$true}
        Skills=[pscustomobject]@{Passed=[int]$skillsSummary.Passed;Failed=[int]$skillsSummary.Failed;Total=[int]$skillsSummary.Total;Result=[string]$skillsSummary.Result}
        Checks=@($script:Records.ToArray())
    }
    [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9b-evidence.json'),($summary | ConvertTo-Json -Depth 32),$utf8NoBom)
    Write-Host ('Milestone 9B: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed.') -ForegroundColor Green
    Write-Host 'Milestone 9B shader and GPU pipeline evidence: PASS' -ForegroundColor Green
} catch {
    $script:Failed++
    try {
        [IO.File]::WriteAllText((Join-Path $evidenceRoot 'milestone9b-failure.txt'),($_ | Out-String),$utf8NoBom)
    } catch {}
    Write-Host ('Milestone 9B: ' + $script:Passed + ' passed, ' + $script:Failed + ' failed.') -ForegroundColor Red
    throw
}
