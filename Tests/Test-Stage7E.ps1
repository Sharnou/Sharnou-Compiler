[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$exampleRoot = Join-Path $repoRoot 'Examples\Stage7E'
$evidenceRoot = Join-Path $repoRoot 'Build\Stage7EEvidence'
$encoding = [Text.UTF8Encoding]::new($false)
$nl = [string][char]10
$script:Passed = 0
$script:Failed = 0
$script:Executables = [System.Collections.Generic.List[object]]::new()
$script:IRFiles = [System.Collections.Generic.List[object]]::new()
$script:NegativeImages = [System.Collections.Generic.List[object]]::new()
$script:NegativeIR = [System.Collections.Generic.List[object]]::new()
$script:LocationPushed = $false

function Record-Stage7E {
    param([string] $Name, [bool] $Pass, [string] $Detail = '')
    if ($Pass) {
        $script:Passed++
        Write-Host ("PASS: " + $Name) -ForegroundColor Green
    } else {
        $script:Failed++
        Write-Host ("FAIL: " + $Name + " - " + $Detail) -ForegroundColor Red
    }
}
function Read-U16At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw '16-bit PE field is outside file bounds.' }
    return [BitConverter]::ToUInt16($Bytes, $Offset)
}
function Read-U32At {
    param([byte[]] $Bytes, [int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw '32-bit PE field is outside file bounds.' }
    return [BitConverter]::ToUInt32($Bytes, $Offset)
}
function Find-Bytes {
    param([byte[]] $Bytes, [int] $Start, [int] $Length, [byte[]] $Pattern)
    if ($Pattern.Length -eq 0 -or $Length -lt $Pattern.Length) { return -1 }
    $last = $Start + $Length - $Pattern.Length
    for ($i = $Start; $i -le $last; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$i + $j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { return $i }
    }
    return -1
}
function Convert-RvaToFileOffset {
    param([UInt32] $Rva, [UInt32] $Size, [hashtable] $Sections, [int] $FileSize)
    foreach ($section in $Sections.Values) {
        if ($Rva -ge $section.Rva -and ([UInt64]$Rva + [UInt64]$Size) -le ([UInt64]$section.Rva + [UInt64]$section.RawSize)) {
            $offset = [UInt64]$section.RawPointer + ([UInt64]$Rva - [UInt64]$section.Rva)
            if (($offset + $Size) -gt $FileSize) { throw 'RVA resolves beyond the PE file.' }
            return [int]$offset
        }
    }
    throw ('RVA 0x{0:X8} is not backed by section data.' -f $Rva)
}
function Get-PELayout {
    param([string] $Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x400 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'PE image has no complete DOS header.' }
    $pe = [int](Read-U32At -Bytes $bytes -Offset 0x3C)
    if (($pe + 24) -gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or $bytes[$pe+2] -ne 0 -or $bytes[$pe+3] -ne 0) { throw 'PE signature or offset is invalid.' }
    if ((Read-U16At -Bytes $bytes -Offset ($pe+4)) -ne 0x8664) { throw 'PE machine is not AMD64.' }
    $count = [int](Read-U16At -Bytes $bytes -Offset ($pe+6))
    $optionalSize = [int](Read-U16At -Bytes $bytes -Offset ($pe+20))
    if ($count -ne 6 -or $optionalSize -ne 240) { throw 'PE must have six sections and a 240-byte PE32+ optional header.' }
    $opt = $pe + 24
    if ((Read-U16At -Bytes $bytes -Offset $opt) -ne 0x20B) { throw 'PE optional header is not PE32+.' }
    $sectionAlignment = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+32))
    $fileAlignment = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+36))
    $sizeImage = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+56))
    $sizeHeaders = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+60))
    $characteristics = [UInt16](Read-U16At -Bytes $bytes -Offset ($opt+70))
    if ($sectionAlignment -ne 0x1000 -or $fileAlignment -ne 0x200) { throw 'PE section/file alignment differs from 0x1000/0x200.' }
    if (($characteristics -band 0x8140) -ne 0x8140) { throw 'PE lacks DYNAMIC_BASE, NX_COMPAT or TERMINAL_SERVER_AWARE.' }
    if ((Read-U32At -Bytes $bytes -Offset ($opt+108)) -ne 16) { throw 'PE data-directory count must equal 16.' }
    $table = $opt + $optionalSize
    $expectedHeaders = [UInt32]([Math]::Ceiling([double]($table + 6*40) / 0x200) * 0x200)
    if ($sizeHeaders -ne $expectedHeaders) { throw 'SizeOfHeaders is inaccurate.' }
    $sections = @{}
    $names = @('.text','.rdata','.idata','.reloc','.pdata','.xdata')
    $expectedRaw = [UInt32]$sizeHeaders
    for ($i=0; $i -lt 6; $i++) {
        $h = $table + ($i*40)
        $name = [Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
        if ($name -cne $names[$i]) { throw ('PE section order mismatch at index {0}: {1}' -f $i,$name) }
        $virtualSize = [UInt32](Read-U32At -Bytes $bytes -Offset ($h+8))
        $rva = [UInt32](Read-U32At -Bytes $bytes -Offset ($h+12))
        $rawSize = [UInt32](Read-U32At -Bytes $bytes -Offset ($h+16))
        $rawPointer = [UInt32](Read-U32At -Bytes $bytes -Offset ($h+20))
        if (($rva % 0x1000) -ne 0 -or ($rawSize % 0x200) -ne 0 -or ($rawPointer % 0x200) -ne 0 -or $virtualSize -eq 0 -or $virtualSize -gt $rawSize) { throw ('Invalid section layout for ' + $name) }
        if ($rawPointer -ne $expectedRaw) { throw ('Non-contiguous raw section layout for ' + $name) }
        if (($rawPointer + $rawSize) -gt $bytes.Length -or ([UInt64]$rva + $virtualSize) -gt $sizeImage) { throw ('Section exceeds file/image bounds: ' + $name) }
        $sections[$name] = [pscustomobject]@{Name=$name;VirtualSize=$virtualSize;Rva=$rva;RawSize=$rawSize;RawPointer=$rawPointer}
        $expectedRaw = $rawPointer + $rawSize
    }
    if ($expectedRaw -ne $bytes.Length) { throw 'PE has trailing or unaccounted raw bytes.' }
    $expectedRva = [UInt64]$sections['.xdata'].Rva + [Math]::Ceiling([double]$sections['.xdata'].VirtualSize / 0x1000) * 0x1000
    if ($sizeImage -ne $expectedRva) { throw 'SizeOfImage is inaccurate.' }
    $exceptionRva = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+136))
    $exceptionSize = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+140))
    $pdata = $sections['.pdata']
    $xdata = $sections['.xdata']
    $text = $sections['.text']
    if ($exceptionRva -ne $pdata.Rva -or $exceptionSize -ne $pdata.VirtualSize -or ($exceptionSize % 12) -ne 0 -or $exceptionSize -lt 12) { throw 'Exception directory does not describe a complete .pdata RUNTIME_FUNCTION table.' }
    $pdataOffset = Convert-RvaToFileOffset -Rva $exceptionRva -Size $exceptionSize -Sections $sections -FileSize $bytes.Length
    $rows = [System.Collections.Generic.List[object]]::new()
    $priorBegin = [UInt32]0
    $priorEnd = [UInt32]0
    for ($i=0; $i -lt ($exceptionSize/12); $i++) {
        $e = $pdataOffset + ($i*12)
        $begin = [UInt32](Read-U32At -Bytes $bytes -Offset $e)
        $end = [UInt32](Read-U32At -Bytes $bytes -Offset ($e+4))
        $unwind = [UInt32](Read-U32At -Bytes $bytes -Offset ($e+8))
        if ($begin -lt $text.Rva -or $end -le $begin -or $end -gt ($text.Rva+$text.VirtualSize)) { throw ('RUNTIME_FUNCTION range {0} escapes .text.' -f $i) }
        if ($i -gt 0 -and ($begin -le $priorBegin -or $begin -lt $priorEnd)) { throw '.pdata BeginAddress is not strictly ascending and non-overlapping.' }
        if ($unwind -lt $xdata.Rva -or ($unwind % 4) -ne 0 -or $unwind -ge ($xdata.Rva+$xdata.VirtualSize)) { throw '.pdata UnwindData is outside or unaligned in .xdata.' }
        $uo = Convert-RvaToFileOffset -Rva $unwind -Size 4 -Sections $sections -FileSize $bytes.Length
        if (($bytes[$uo] -band 0x07) -ne 1 -or ($bytes[$uo] -shr 3) -ne 0) { throw 'UNWIND_INFO is not version 1 with no flags.' }
        $codeCount = [int]$bytes[$uo+2]
        $physicalCount = [int]([Math]::Ceiling([double]$codeCount/2)*2)
        if ($codeCount -lt 4 -or ($unwind+4+($physicalCount*2)) -gt ($xdata.Rva+$xdata.VirtualSize)) { throw 'UNWIND_INFO codes escape .xdata.' }
        $rows.Add([pscustomobject]@{Begin=$begin;End=$end;Unwind=$unwind;Version=1;CodeCount=$codeCount})
        $priorBegin=$begin;$priorEnd=$end
    }
    $iatRva = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+208))
    $iatSize = [UInt32](Read-U32At -Bytes $bytes -Offset ($opt+212))
    if (($iatRva % 8) -ne 0 -or ($iatSize % 8) -ne 0 -or $iatRva -lt $sections['.idata'].Rva -or ($iatRva+$iatSize) -gt ($sections['.idata'].Rva+$sections['.idata'].VirtualSize)) { throw 'IAT directory is misaligned or outside .idata.' }
    $reloc = $sections['.reloc']
    $relocOffset = [int]$reloc.RawPointer
    if ((Read-U32At -Bytes $bytes -Offset ($relocOffset+4)) -ne 12) { throw 'Base relocation block size is not 12 bytes.' }
    return [pscustomobject]@{Bytes=$bytes;PE=$pe;Optional=$opt;Sections=$sections;RuntimeFunctions=$rows.ToArray();IatRva=$iatRva;IatSize=$iatSize;ImageSize=$sizeImage;HeadersSize=$sizeHeaders}
}
function Assert-PELayout {
    param([string] $Path)
    & $verifierPath -Path $Path | Out-Null
    $layout = Get-PELayout -Path $Path
    return $layout
}
function ConvertTo-WindowsQuotedArgument {
    param([string] $Value)
    if ($Value -notmatch '[\s"]') { return $Value }
    $builder = [Text.StringBuilder]::new()
    [void]$builder.Append([char]34)
    $slashes = 0
    foreach ($ch in $Value.ToCharArray()) {
        if ($ch -eq [char]92) { $slashes++; continue }
        if ($ch -eq [char]34) {
            if ($slashes -gt 0) { [void]$builder.Append(([string][char]92) * ($slashes*2)) }
            [void]$builder.Append([char]92); [void]$builder.Append([char]34); $slashes=0; continue
        }
        if ($slashes -gt 0) { [void]$builder.Append(([string][char]92) * $slashes); $slashes=0 }
        [void]$builder.Append($ch)
    }
    if ($slashes -gt 0) { [void]$builder.Append(([string][char]92) * ($slashes*2)) }
    [void]$builder.Append([char]34)
    return $builder.ToString()
}
function Invoke-IRJsonCompileChild {
    param([string] $Compiler, [string] $IRPath, [string] $ExePath)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    # Resolve the host executable from the active PowerShell edition. The
    # PE MainModule.FileName path can identify the compatibility launcher
    # ("powershell.exe") even when pwsh.exe is the executing runtime; that
    # sibling does not exist on every Windows Server 2022 image.
    $hostExecutable = if ([int]$PSVersionTable.PSVersion.Major -ge 6) {
        Join-Path $PSHOME 'pwsh.exe'
    } else {
        Join-Path $PSHOME 'powershell.exe'
    }
    if ([string]::IsNullOrWhiteSpace($hostExecutable) -or -not (Test-Path -LiteralPath $hostExecutable -PathType Leaf)) {
        throw ('Unable to resolve the active PowerShell executable for the IR-only child compiler. Expected: ' + $hostExecutable)
    }
    $psi.FileName = $hostExecutable
    $argv = @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$Compiler,'-CompileIRJsonPath',$IRPath,'-OutputExe',$ExePath)
    $psi.Arguments = (($argv | ForEach-Object { ConvertTo-WindowsQuotedArgument -Value $_ }) -join ' ')
    $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    $process = [System.Diagnostics.Process]::new();$process.StartInfo=$psi
    try {
        if (-not $process.Start()) { throw 'Unable to launch IR-only compiler process.' }
        $outTask=$process.StandardOutput.ReadToEndAsync();$errTask=$process.StandardError.ReadToEndAsync()
        $timeoutMs = 300000
        if (-not $process.WaitForExit($timeoutMs)) {
            try { $process.Kill() } catch {}
            if (-not $process.WaitForExit(5000)) { throw 'IR-only compiler child did not terminate after timeout.' }
            throw ("IR-only compiler child exceeded the " + $timeoutMs + " ms deadline.")
        }
        return [pscustomobject]@{ExitCode=[int]$process.ExitCode;StdOut=$outTask.GetAwaiter().GetResult();StdErr=$errTask.GetAwaiter().GetResult()}
    } finally { $process.Dispose() }
}
function Invoke-Executable {
    param([string] $Path,[string] $Expected,[string] $Name)
    $lines=@(& $Path 2>&1);$exit=$LASTEXITCODE
    $actual=(($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
    if ($exit -ne 0 -or -not [string]::Equals($actual,$Expected,[StringComparison]::Ordinal)) {
        throw ("{0} runtime mismatch: exit={1}, expected=[{2}], actual=[{3}]." -f $Name,$exit,$Expected,$actual)
    }
}
function Invoke-PositiveCase {
    param([object] $Case,[int] $Index)
    $source=Join-Path $exampleRoot $Case.File
    $exe=Join-Path $evidenceRoot ('positive-{0:D2}.exe' -f $Index)
    $ir=Join-Path $evidenceRoot ('positive-{0:D2}.ir.json' -f $Index)
    $irExe=Join-Path $evidenceRoot ('positive-{0:D2}-ir.exe' -f $Index)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw ('Missing Stage 7E example: '+$source) }
    & $compilerPath -Source $source -Output $exe -EmitIRPath $ir
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf) -or -not (Test-Path -LiteralPath $ir -PathType Leaf)) { throw 'Compiler did not emit both source-mode PE and SharnouIR JSON.' }
    $sourceLayout=Assert-PELayout -Path $exe
    Invoke-Executable -Path $exe -Expected $Case.Expected -Name ($Case.File+' source-mode')
    $child=Invoke-IRJsonCompileChild -Compiler $compilerPath -IRPath $ir -ExePath $irExe
    if ($child.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $irExe -PathType Leaf)) { throw ("IR-only compile failed for {0}; exit={1}; stdout=[{2}] stderr=[{3}]" -f $Case.File,$child.ExitCode,$child.StdOut,$child.StdErr) }
    $irLayout=Assert-PELayout -Path $irExe
    Invoke-Executable -Path $irExe -Expected $Case.Expected -Name ($Case.File+' IR-only')
    if ($sourceLayout.RuntimeFunctions.Count -ne $irLayout.RuntimeFunctions.Count) { throw 'Source-mode and IR-mode function/unwind record counts differ.' }
    foreach ($path in @($exe,$irExe,$ir)) {
        $item=Get-Item -LiteralPath $path
        $script:Executables.Add([pscustomobject]@{name=[IO.Path]::GetFileName($path);sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant();bytes=$item.Length})
    }
    return [pscustomobject]@{Case=$Case.File;SourceLayout=$sourceLayout;IRLayout=$irLayout;IRPath=$ir}
}
function Get-VerifierDiagnostic {
    param([string] $Path)
    try {
        & $verifierPath -Path $Path | Out-Null
        return ''
    } catch {
        return [string]$_.Exception.Message
    }
}
function Assert-DeterministicVerifierReject {
    param([string] $Path,[string] $Name)
    $first=Get-VerifierDiagnostic -Path $Path
    $second=Get-VerifierDiagnostic -Path $Path
    if ([string]::IsNullOrWhiteSpace($first) -or [string]::IsNullOrWhiteSpace($second)) { throw ('Verifier accepted corrupt PE: '+$Name) }
    if (-not [string]::Equals($first,$second,[StringComparison]::Ordinal)) { throw ('Verifier diagnostic changed across identical runs for '+$Name+': ['+$first+'] vs ['+$second+']') }
    $script:NegativeImages.Add([pscustomobject]@{name=$Name;diagnostic=$first;sha256=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()})
}
function Invoke-IRRejection {
    param([object] $Baseline,[string] $Name,[scriptblock] $Mutation,[int] $Index)
    $module=(($Baseline | ConvertTo-Json -Depth 80) | ConvertFrom-Json)
    & $Mutation $module
    $ir=Join-Path $evidenceRoot ('negative-ir-{0:D2}.json' -f $Index)
    $exe=Join-Path $evidenceRoot ('negative-ir-{0:D2}.exe' -f $Index)
    [IO.File]::WriteAllText($ir,($module | ConvertTo-Json -Depth 80),$encoding)
    if (Test-Path -LiteralPath $exe) { throw ('Refusing non-fresh negative output path: '+$exe) }
    $child=Invoke-IRJsonCompileChild -Compiler $compilerPath -IRPath $ir -ExePath $exe
    if ($child.ExitCode -eq 0 -or (Test-Path -LiteralPath $exe)) { throw ("Malformed IR accepted or emitted an EXE for {0}; exit={1}." -f $Name,$child.ExitCode) }
    $diagnostic=([string]$child.StdOut+[Environment]::NewLine+[string]$child.StdErr).Trim()
    if ([string]::IsNullOrWhiteSpace($diagnostic)) { throw ('Malformed IR rejection produced no diagnostic: '+$Name) }
    $script:NegativeIR.Add([pscustomobject]@{name=$Name;diagnostic=$diagnostic;ir_sha256=(Get-FileHash -LiteralPath $ir -Algorithm SHA256).Hash.ToLowerInvariant()})
}

$previousLocation = Get-Location
try {
    if (-not (Test-Path -LiteralPath $compilerPath -PathType Leaf) -or -not (Test-Path -LiteralPath $verifierPath -PathType Leaf)) { throw 'Compiler or strict PE verifier is missing.' }
    if (Test-Path -LiteralPath $evidenceRoot) { Remove-Item -LiteralPath $evidenceRoot -Recurse -Force }
    New-Item -ItemType Directory -Path $evidenceRoot -Force | Out-Null
    Push-Location $repoRoot
    $script:LocationPushed = $true
    New-Item -ItemType Directory -Path (Join-Path $repoRoot 'Build\Stage7EEvidence') -Force | Out-Null

    $cases=@(
        [pscustomobject]@{File='01-Win64FileApiSevenAndFiveArguments.sharnou';Expected=('16'+$nl+'win64-call-5plus'+$nl+'16');Name='7-argument CreateFileA and 5-argument ReadFile/WriteFile'},
        [pscustomobject]@{File='02-NonvolatileNestedExternalCalls.sharnou';Expected=('1'+$nl+'1');Name='RBX/RBP/RDI/RSI/R12-R15 survive nested imported API calls'},
        [pscustomobject]@{File='03-MultiFunctionPeLayout.sharnou';Expected='16';Name='multiple user functions have distinct sorted RUNTIME_FUNCTION records'},
        [pscustomobject]@{File='04-DeepFrameStackProbe.sharnou';Expected='511';Name='deep stack frame exercises __sharnou_chkstk and large-allocation unwind metadata'}
    )
    $modules=@()
    for ($i=0; $i -lt $cases.Count; $i++) {
        try {
            $module=Invoke-PositiveCase -Case $cases[$i] -Index ($i+1)
            $modules += $module
            Record-Stage7E -Name ($cases[$i].Name+' source/IR compile, strict PE validation and runtime parity') -Pass $true
        } catch {
            Record-Stage7E -Name ($cases[$i].Name+' source/IR compile, strict PE validation and runtime parity') -Pass $false -Detail $_.Exception.Message
        }
    }

    if ($modules.Count -ge 3) {
        try {
            $abiPath=Join-Path $evidenceRoot 'positive-01.exe'
            $abi=Get-PELayout -Path $abiPath
            $textSection=$abi.Sections['.text']
            $raw=$abi.Bytes
            $patterns = [System.Collections.Generic.List[byte[]]]::new()
            $patterns.Add([byte[]]@(0x48,0x81,0xEC,0x30,0x00,0x00,0x00))
            $patterns.Add([byte[]]@(0x48,0x81,0xC4,0x30,0x00,0x00,0x00))
            $patterns.Add([byte[]]@(0x48,0x81,0xEC,0x40,0x00,0x00,0x00))
            $patterns.Add([byte[]]@(0x48,0x81,0xC4,0x40,0x00,0x00,0x00))
            $patterns.Add([byte[]]@(0x48,0x89,0x44,0x24,0x20))
            foreach ($pattern in $patterns) {
                if ((Find-Bytes -Bytes $raw -Start ([int]$textSection.RawPointer) -Length ([int]$textSection.RawSize) -Pattern $pattern) -lt 0) { throw ('Expected ABI call-frame instruction sequence missing: '+[BitConverter]::ToString($pattern)) }
            }
            Record-Stage7E -Name '5/7-argument calls reserve 32-byte shadow space, stage stack argument five, keep aligned call frames and restore caller RSP' -Pass $true
        } catch { Record-Stage7E -Name '5/7-argument call-site machine-code structure' -Pass $false -Detail $_.Exception.Message }
    } else {
        Record-Stage7E -Name '5/7-argument call-site machine-code structure' -Pass $false -Detail 'The positive file-API PE did not compile.'
    }

    if ($modules.Count -ge 3) {
        try {
            $layout=Get-PELayout -Path (Join-Path $evidenceRoot 'positive-03.exe')
            if ($layout.RuntimeFunctions.Count -lt 4) { throw ('Expected entry + three user-function unwind records, got '+$layout.RuntimeFunctions.Count) }
            Record-Stage7E -Name 'multi-function PE contains at least four sorted .pdata/.xdata records' -Pass $true
        } catch { Record-Stage7E -Name 'multi-function .pdata/.xdata coverage' -Pass $false -Detail $_.Exception.Message }
    }
    if ($modules.Count -ge 4) {
        try {
            $deep=Get-Content -LiteralPath (Join-Path $evidenceRoot 'positive-04.ir.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $deepFunction=@($deep.Functions | Where-Object {$_.Name -ceq 'deep_frame'}) | Select-Object -First 1
            if ($null -eq $deepFunction -or [int]$deepFunction.FrameSize -le 0x1000 -or ([int]$deepFunction.FrameSize % 16) -ne 0) { throw 'deep_frame IR does not show a >4 KiB 16-byte-aligned frame.' }
            Record-Stage7E -Name 'deep frame IR layout is >4 KiB, 16-byte aligned and has emitted unwind records' -Pass $true
        } catch { Record-Stage7E -Name 'deep-frame layout inspection' -Pass $false -Detail $_.Exception.Message }
    }

    if ($modules.Count -ge 3) {
        try {
            $basePath=Join-Path $evidenceRoot 'positive-03.exe'
            $base=Get-PELayout -Path $basePath
            $mutations=@(
                [pscustomobject]@{Name='DYNAMIC_BASE/NX/TERMINAL_SERVER_AWARE header flags';Edit={param($b,$x)$v=[UInt16](Read-U16At -Bytes $b -Offset ($x.Optional+70));[BitConverter]::GetBytes([UInt16]($v -band 0x7FFF)).CopyTo($b,$x.Optional+70)}},
                [pscustomobject]@{Name='unsorted .pdata RUNTIME_FUNCTION rows';Edit={param($b,$x)$off=Convert-RvaToFileOffset -Rva ([UInt32]$x.Sections['.pdata'].Rva) -Size 24 -Sections $x.Sections -FileSize $b.Length;for($j=0;$j -lt 12;$j++){$tmp=$b[$off+$j];$b[$off+$j]=$b[$off+12+$j];$b[$off+12+$j]=$tmp}}},
                [pscustomobject]@{Name='out-of-range .xdata UnwindData RVA';Edit={param($b,$x)$off=Convert-RvaToFileOffset -Rva ([UInt32]$x.Sections['.pdata'].Rva) -Size 12 -Sections $x.Sections -FileSize $b.Length;$bad=[UInt32]($x.Sections['.xdata'].Rva+$x.Sections['.xdata'].VirtualSize);[BitConverter]::GetBytes($bad).CopyTo($b,$off+8)}},
                [pscustomobject]@{Name='broken base relocation block size';Edit={param($b,$x)$off=[int]$x.Sections['.reloc'].RawPointer;[BitConverter]::GetBytes([UInt32]8).CopyTo($b,$off+4)}}
            )
            $idx=1
            foreach ($mutation in $mutations) {
                $copy=$base.Bytes.Clone()
                & $mutation.Edit $copy $base
                $path=Join-Path $evidenceRoot ('negative-pe-{0:D2}.exe' -f $idx)
                [IO.File]::WriteAllBytes($path,$copy)
                Assert-DeterministicVerifierReject -Path $path -Name $mutation.Name
                Record-Stage7E -Name ('strict verifier deterministically rejects '+$mutation.Name) -Pass $true
                $idx++
            }
        } catch { Record-Stage7E -Name 'four deterministic negative PE verifier mutations' -Pass $false -Detail $_.Exception.Message }
    } else {
        Record-Stage7E -Name 'four deterministic negative PE verifier mutations' -Pass $false -Detail 'Multi-function PE fixture was unavailable.'
    }

    if ($modules.Count -ge 1) {
        $baseline=Get-Content -LiteralPath (Join-Path $evidenceRoot 'positive-01.ir.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $mutations=@(
            [pscustomobject]@{Name='misaligned external Win64 StackAlignment';Edit={param($m)$i=@($m.RuntimeImports|Where-Object{$_.Name -ceq 'WriteFile'})|Select-Object -First 1;if($null -eq $i){throw 'WriteFile import is absent.'};$i.StackAlignment=8}},
            [pscustomobject]@{Name='invalid external Win64 ShadowSpaceBytes';Edit={param($m)$i=@($m.RuntimeImports|Where-Object{$_.Name -ceq 'WriteFile'})|Select-Object -First 1;if($null -eq $i){throw 'WriteFile import is absent.'};$i.ShadowSpaceBytes=24}},
            [pscustomobject]@{Name='malformed external Win64 calling convention';Edit={param($m)$i=@($m.RuntimeImports|Where-Object{$_.Name -ceq 'WriteFile'})|Select-Object -First 1;if($null -eq $i){throw 'WriteFile import is absent.'};$i.CallingConvention='cdecl'}},
            [pscustomobject]@{Name='unaligned IR frame descriptor';Edit={param($m)$m.Functions[0].FrameSize=[int]$m.Functions[0].FrameSize+1}}
        )
        $idx=1
        foreach ($mutation in $mutations) {
            try {
                Invoke-IRRejection -Baseline $baseline -Name $mutation.Name -Mutation $mutation.Edit -Index $idx
                Record-Stage7E -Name ('pre-codegen IR verifier rejects '+$mutation.Name+' without emitting an EXE') -Pass $true
            } catch { Record-Stage7E -Name ('pre-codegen IR verifier rejects '+$mutation.Name+' without emitting an EXE') -Pass $false -Detail $_.Exception.Message }
            $idx++
        }
    } else {
        Record-Stage7E -Name 'pre-codegen malformed import/frame mutations' -Pass $false -Detail 'No valid SharnouIR baseline was produced.'
    }

    try {
        $badSource=Join-Path $evidenceRoot 'negative-aggregate-import.sharnou'
        $badExe=Join-Path $evidenceRoot 'negative-aggregate-import.exe'
        $badText=@'
let payload: Byte[] = new Byte[4];
let result = write_file("Build/Stage7EEvidence/should-not-exist.bin", payload);
print(result);
'@
        [IO.File]::WriteAllText($badSource,$badText,$encoding)
        if (Test-Path -LiteralPath $badExe) { Remove-Item -LiteralPath $badExe -Force }
        $rejected=$false
        try { & $compilerPath -Source $badSource -Output $badExe } catch { $rejected=$true }
        if (-not $rejected -or (Test-Path -LiteralPath $badExe)) { throw 'Aggregate/array-by-value import was accepted or emitted an executable.' }
        Record-Stage7E -Name 'source compiler rejects aggregate/array-by-value external import before PE emission' -Pass $true
    } catch { Record-Stage7E -Name 'source aggregate import is fail-closed with zero EXE output' -Pass $false -Detail $_.Exception.Message }

    $manifestResult = if ($script:Failed -eq 0) { 'PASS' } else { 'FAIL' }
    $manifest=[pscustomobject]@{
        schema='sharnou.stage7e.abi-pe-hardening.v1'
        result=$manifestResult
        passed=$script:Passed;failed=$script:Failed;total=($script:Passed+$script:Failed)
        baseCommit='3048071eb61636656ffd90848f8b2890431ba193'
        examples=@($cases | ForEach-Object { [pscustomobject]@{file=$_.File;expected=$_.Expected} })
        executables=$script:Executables.ToArray()
        negativePeVerifier=$script:NegativeImages.ToArray()
        negativeIr=$script:NegativeIR.ToArray()
    }
    $manifestPath=Join-Path $evidenceRoot 'stage7e-abi-pe-evidence.json'
    [IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Depth 20),$encoding)
    Write-Host ''
    Write-Host ("Stage 7E ABI & PE hardening: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { throw 'Stage 7E qualification failed.' }
    Write-Host 'Stage 7E ABI & PE hardening result: PASS' -ForegroundColor Green
} catch {
    Write-Host ("Stage 7E ABI & PE hardening result: FAIL - " + $_.Exception.Message) -ForegroundColor Red
    throw
} finally {
    if ($script:LocationPushed) { Pop-Location -ErrorAction SilentlyContinue }
}
