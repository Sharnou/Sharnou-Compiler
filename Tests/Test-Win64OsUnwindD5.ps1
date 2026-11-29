[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$abiModule = Join-Path $repoRoot 'Tools\SharnouWin64Abi.psm1'
$osUnwindModule = Join-Path $repoRoot 'Tools\SharnouWin64OsUnwind.psm1'
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$buildRoot = Join-Path $repoRoot 'Build\Win64OsUnwindD5'
$sourcePath = Join-Path $buildRoot 'Win64OsUnwindD5.generated.sharnou'
$outputPath = Join-Path $buildRoot 'Win64OsUnwindD5.exe'
$encoding = [Text.UTF8Encoding]::new($false)

foreach ($required in @($abiModule,$osUnwindModule,$compilerPath,$verifierPath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "D.5 input is missing: $required" }
}
Import-Module -Name $abiModule -Force -ErrorAction Stop
Import-Module -Name $osUnwindModule -Force -ErrorAction Stop

$script:Passed = 0
$script:Failed = 0
function Assert-D5 {
    param([bool] $Condition,[string] $Name)
    if ($Condition) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function Read-U16At {
    param([byte[]] $Bytes,[int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'D.5 PE read exceeds file bounds (U16).' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32At {
    param([byte[]] $Bytes,[int] $Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'D.5 PE read exceeds file bounds (U32).' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Find-Bytes {
    param([byte[]] $Bytes,[int] $Start,[int] $Length,[byte[]] $Pattern)
    if ($Pattern.Length -eq 0 -or $Length -lt $Pattern.Length) { return -1 }
    $last = $Start + $Length - $Pattern.Length
    for ($i=$Start; $i -le $last; $i++) {
        $match = $true
        for ($j=0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$i+$j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { return $i }
    }
    return -1
}
function Assert-VerifierRejects {
    param([string] $Path,[string] $Name)
    $rejected = $false
    try { & $verifierPath -Path $Path | Out-Null } catch { $rejected = $true }
    Assert-D5 $rejected ("independent PE verifier rejects " + $Name)
}
function Convert-RvaToFileOffset {
    param([UInt32] $Rva,[object[]] $Sections,[int] $FileSize)
    foreach ($section in $Sections) {
        $start = [UInt64]$section.Rva
        $span = [UInt64]$section.RawSize
        if ([UInt64]$Rva -ge $start -and [UInt64]$Rva -lt ($start + $span)) {
            $offset = [UInt64]$section.RawPointer + ([UInt64]$Rva - $start)
            if ($offset -ge [UInt64]$FileSize) { throw 'D.5 RVA resolves beyond the file.' }
            return [int]$offset
        }
    }
    throw ("D.5 RVA 0x{0:X8} is not backed by section data." -f $Rva)
}

try {
    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

    # The large function must exceed the 512-KiB UWOP_ALLOC_LARGE boundary,
    # forcing the 32-bit size payload (OpInfo=1) and repeated page probes.
    # The scaled function exceeds one page but remains in the 16-bit scaled
    # UWOP_ALLOC_LARGE form (OpInfo=0). Both call the same real OS-unwind probe.
    $source = [Text.StringBuilder]::new()
    $null = $source.AppendLine('fn d5_large_frame() {')
    $largeLocalCount = 17000
    for ($index=0; $index -lt $largeLocalCount; $index++) {
        $null = $source.AppendLine(('    let large_value{0:D5} = {0};' -f $index))
    }
    $null = $source.AppendLine('    return sh_win64_os_unwind_d5_probe();')
    $null = $source.AppendLine('}')
    $null = $source.AppendLine('fn d5_scaled_frame() {')
    $scaledLocalCount = 400
    for ($index=0; $index -lt $scaledLocalCount; $index++) {
        $null = $source.AppendLine(('    let scaled_value{0:D4} = {0};' -f $index))
    }
    $null = $source.AppendLine('    return sh_win64_os_unwind_d5_probe();')
    $null = $source.AppendLine('}')
    $null = $source.AppendLine('print(d5_large_frame());')
    $null = $source.AppendLine('print(d5_scaled_frame());')
    [IO.File]::WriteAllText($sourcePath,$source.ToString(),$encoding)

    $compilerText = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
    Assert-D5 ($compilerText.Contains('function Emit-Win64OsUnwindD5Probe') -and $compilerText.Contains("'Win64OsUnwindD5Probe'")) 'D.5 is implemented as a compiler-owned native probe'
    Assert-D5 ($compilerText.Contains("'__sharnou_chkstk'") -and $compilerText.Contains('RtlLookupFunctionEntry') -and $compilerText.Contains('RtlVirtualUnwind')) 'D.5 uses the generated stack-probe leaf and real Windows OS unwind APIs'
    Assert-D5 ($compilerText.Contains('UWOP_ALLOC_LARGE') -and $compilerText.Contains('$frameSize -gt 0x7FFF8')) 'D.5 retains the two documented large-allocation encodings'

    if (Test-Path -LiteralPath $outputPath) { Remove-Item -LiteralPath $outputPath -Force }
    & $compilerPath -Source $sourcePath -Output $outputPath
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw 'Stage0 did not emit the D.5 leaf/large-frame executable.' }
    & $verifierPath -Path $outputPath
    Assert-D5 $true 'D.5 executable passed the independent AMD64 PE32+ verifier'

    $lines = @(& $outputPath 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = @(($lines | ForEach-Object { [string]$_ }) | Where-Object { $_ -ne '' })
    if ($exitCode -ne 0) { throw "D.5 executable exited with code $exitCode. Output=[$($actual -join ',')]." }
    $observed = [System.Collections.Generic.List[int]]::new()
    foreach ($line in $actual) {
        $number = 0
        if ([int]::TryParse([string]$line,[ref]$number)) { $observed.Add($number) }
    }
    $expected = @(601,602,603,604,701,702,703,704,1,1)
    Assert-D5 (($observed.ToArray() -join ',') -ceq ($expected -join ',')) 'large-frame and scaled-frame OS unwind plus leaf unwind pass with all phase markers in order'
    Write-Host ("D.5 runtime values: [{0}]" -f ($observed.ToArray() -join ','))

    $image = [IO.File]::ReadAllBytes($outputPath)
    $pe = [int](Read-U32At -Bytes $image -Offset 0x3C)
    if ($image[$pe] -ne 0x50 -or $image[$pe+1] -ne 0x45) { throw 'D.5 PE signature is invalid.' }
    if ((Read-U16At -Bytes $image -Offset ($pe+4)) -ne 0x8664) { throw 'D.5 PE machine is not AMD64.' }
    $sectionCount = [int](Read-U16At -Bytes $image -Offset ($pe+6))
    $optional = $pe + 24
    $optionalSize = [int](Read-U16At -Bytes $image -Offset ($pe+20))
    $exceptionRva = [UInt32](Read-U32At -Bytes $image -Offset ($optional+136))
    $exceptionSize = [UInt32](Read-U32At -Bytes $image -Offset ($optional+140))
    if ($exceptionRva -eq 0 -or $exceptionSize -eq 0 -or ($exceptionSize % 12) -ne 0) {
        throw 'D.5 PE has no well-formed 12-byte RUNTIME_FUNCTION table.'
    }
    $sectionTable = $optional + $optionalSize
    $sections = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $sectionCount; $i++) {
        $header = $sectionTable + ($i*40)
        $name = [Text.Encoding]::ASCII.GetString($image,$header,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            VirtualSize=[UInt32](Read-U32At -Bytes $image -Offset ($header+8))
            Rva=[UInt32](Read-U32At -Bytes $image -Offset ($header+12))
            RawSize=[UInt32](Read-U32At -Bytes $image -Offset ($header+16))
            RawPointer=[UInt32](Read-U32At -Bytes $image -Offset ($header+20))
        })
    }
    $textSection = @($sections | Where-Object Name -ceq '.text' | Select-Object -First 1)
    $pdataSection = @($sections | Where-Object Name -ceq '.pdata' | Select-Object -First 1)
    $xdataSection = @($sections | Where-Object Name -ceq '.xdata' | Select-Object -First 1)
    if ($textSection.Count -ne 1 -or $pdataSection.Count -ne 1 -or $xdataSection.Count -ne 1) {
        throw 'D.5 requires exactly one .text, .pdata and .xdata section.'
    }
    $text = $textSection[0]; $pdata = $pdataSection[0]; $xdata = $xdataSection[0]
    if ($exceptionRva -ne $pdata.Rva -or $exceptionSize -ne $pdata.VirtualSize) {
        throw 'D.5 exception directory does not exactly cover .pdata.'
    }
    $recordCount = [int]($exceptionSize/12)
    if ($recordCount -ne 3) { throw "D.5 expected __entry plus two generated functions in .pdata; found $recordCount." }
    $pdataOffset = Convert-RvaToFileOffset -Rva $exceptionRva -Sections $sections.ToArray() -FileSize $image.Length
    $allocations = [System.Collections.Generic.List[object]]::new()
    $runtimeRows = [System.Collections.Generic.List[object]]::new()
    $previousBegin = [UInt32]0
    for ($row=0; $row -lt $recordCount; $row++) {
        $record = $pdataOffset + ($row*12)
        $begin = [UInt32](Read-U32At -Bytes $image -Offset $record)
        $end = [UInt32](Read-U32At -Bytes $image -Offset ($record+4))
        $unwindRva = [UInt32](Read-U32At -Bytes $image -Offset ($record+8))
        if ($begin -lt $text.Rva -or $end -le $begin -or $end -gt ($text.Rva+$text.VirtualSize) -or
            ($row -gt 0 -and $begin -lt $previousBegin)) {
            throw "D.5 RUNTIME_FUNCTION $row has invalid, overlapping-order or out-of-.text bounds."
        }
        if ($unwindRva -lt $xdata.Rva -or $unwindRva -ge ($xdata.Rva+$xdata.VirtualSize)) {
            throw "D.5 RUNTIME_FUNCTION $row points outside .xdata."
        }
        $unwindOffset = Convert-RvaToFileOffset -Rva $unwindRva -Sections $sections.ToArray() -FileSize $image.Length
        $versionFlags = [int]$image[$unwindOffset]
        $prologueSize = [int]$image[$unwindOffset+1]
        $codeCount = [int]$image[$unwindOffset+2]
        $frameRegister = [int]($image[$unwindOffset+3] -band 0x0F)
        if (($versionFlags -band 7) -ne 1 -or ($versionFlags -shr 3) -ne 0 -or
            $prologueSize -ne 21 -or $codeCount -lt 4 -or $frameRegister -ne 5) {
            throw "D.5 RUNTIME_FUNCTION $row has unexpected UNWIND_INFO version/flags/prologue/frame register."
        }
        $firstOperation = [int]($image[$unwindOffset+5] -band 0x0F)
        $firstOpInfo = [int]($image[$unwindOffset+5] -shr 4)
        if ($firstOperation -ne 1) { throw "D.5 RUNTIME_FUNCTION $row does not begin with UWOP_ALLOC_LARGE." }
        if ($firstOpInfo -eq 0) {
            $frameSize = [int](Read-U16At -Bytes $image -Offset ($unwindOffset+6))*8
        } elseif ($firstOpInfo -eq 1) {
            $frameSize = [int](Read-U32At -Bytes $image -Offset ($unwindOffset+6))
        } else {
            throw "D.5 RUNTIME_FUNCTION $row uses unsupported UWOP_ALLOC_LARGE OpInfo $firstOpInfo."
        }
        if ($frameSize -lt 0x1000 -or ($frameSize % 16) -ne 0) {
            throw "D.5 RUNTIME_FUNCTION $row has an invalid decoded fixed-frame size $frameSize."
        }
        $allocations.Add([pscustomobject]@{ Begin=$begin; End=$end; UnwindRva=$unwindRva; FrameSize=$frameSize; OpInfo=$firstOpInfo })
        $runtimeRows.Add([pscustomobject]@{ Begin=$begin; End=$end; UnwindRva=$unwindRva })
        $previousBegin=$begin
    }
    $far = @($allocations | Where-Object { $_.OpInfo -eq 1 -and $_.FrameSize -gt 0x7FFF8 })
    $scaled = @($allocations | Where-Object { $_.OpInfo -eq 0 -and $_.FrameSize -ge 0x1000 -and $_.FrameSize -le 0x7FFF8 })
    Assert-D5 ($far.Count -eq 1) 'PE contains exactly one >512-KiB UWOP_ALLOC_LARGE 32-bit size form'
    Assert-D5 ($scaled.Count -eq 2) 'PE contains page-sized UWOP_ALLOC_LARGE scaled forms for entry and the medium frame'
    Write-Host ("D.5 frame sizes from .xdata: [{0}]" -f (($allocations | ForEach-Object { $_.FrameSize }) -join ','))

    # The compiler-owned __sharnou_chkstk helper is a leaf routine placed after
    # all function ranges. Confirm that no static .pdata row covers its entry.
    $helperPattern = [byte[]]@(0x49,0x89,0xE2,0x49,0x89,0xC3)
    $helperOffset = Find-Bytes -Bytes $image -Start ([int]$text.RawPointer) -Length ([int]$text.RawSize) -Pattern $helperPattern
    if ($helperOffset -lt 0) { throw 'D.5 could not locate the generated stack-probe leaf helper.' }
    $helperRva = [UInt32]($text.Rva + ($helperOffset-$text.RawPointer))
    $coveringRows = @($runtimeRows | Where-Object { $helperRva -ge $_.Begin -and $helperRva -lt $_.End })
    Assert-D5 ($coveringRows.Count -eq 0) 'generated stack-probe helper has no .pdata entry and is treated as a leaf candidate'

    $badDirectoryPath = Join-Path $buildRoot 'D5.CorruptDirectory.exe'
    $badUnwindPath = Join-Path $buildRoot 'D5.CorruptUnwindVersion.exe'
    $badRangePath = Join-Path $buildRoot 'D5.CorruptRuntimeRange.exe'
    try {
        $badDirectory = [byte[]]$image.Clone()
        [BitConverter]::GetBytes([UInt32]11).CopyTo($badDirectory,$optional+140)
        [IO.File]::WriteAllBytes($badDirectoryPath,$badDirectory)
        Assert-VerifierRejects -Path $badDirectoryPath -Name 'truncated exception directory'

        $badUnwind = [byte[]]$image.Clone()
        $firstUnwindOffset = Convert-RvaToFileOffset -Rva $allocations[0].UnwindRva -Sections $sections.ToArray() -FileSize $image.Length
        $badUnwind[$firstUnwindOffset] = 0x02
        [IO.File]::WriteAllBytes($badUnwindPath,$badUnwind)
        Assert-VerifierRejects -Path $badUnwindPath -Name 'unsupported UNWIND_INFO version'

        $badRange = [byte[]]$image.Clone()
        [BitConverter]::GetBytes([UInt32]0xFFFFFFFF).CopyTo($badRange,$pdataOffset)
        [IO.File]::WriteAllBytes($badRangePath,$badRange)
        Assert-VerifierRejects -Path $badRangePath -Name 'out-of-section RUNTIME_FUNCTION begin RVA'
    } finally {
        foreach ($temporary in @($badDirectoryPath,$badUnwindPath,$badRangePath)) {
            if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
        }
    }

    Write-Host ''
    Write-Host ("H.4.0-D.5 leaf/large-frame/stack-probe OS unwind: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if ($script:Failed -ne 0) { exit 1 }
}
catch {
    Write-Host "H.4.0-D.5: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
