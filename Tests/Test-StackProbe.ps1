[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$source = Join-Path $repoRoot 'Examples\ControlFlow\LargeStackFrame.sharnou'
$buildRoot = Join-Path $repoRoot 'Build\NC3B'
$output = Join-Path $buildRoot 'LargeStackFrame.exe'
$nl = [string][char]10
$passed = 0
$failed = 0

function Record-Result {
    param([string] $Name, [bool] $Success, [string] $Detail = '')
    if ($Success) {
        $script:passed++
        Write-Host "PASS: $Name" -ForegroundColor Green
    } else {
        $script:failed++
        Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red
    }
}
function Get-TextSection {
    param([byte[]] $Bytes)
    if ($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Invalid DOS image.' }
    $pe = [BitConverter]::ToInt32($Bytes, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length) { throw 'Invalid PE header offset.' }
    if ($Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'Invalid PE signature.' }
    $count = [BitConverter]::ToUInt16($Bytes, $pe + 6)
    $optionalSize = [BitConverter]::ToUInt16($Bytes, $pe + 20)
    $table = $pe + 24 + $optionalSize
    for ($i = 0; $i -lt $count; $i++) {
        $h = $table + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes, $h, 8).Trim([char[]]@(0))
        if ($name -eq '.text') {
            return [pscustomobject]@{
                Offset = [int][BitConverter]::ToUInt32($Bytes, $h + 20)
                Size = [int][BitConverter]::ToUInt32($Bytes, $h + 16)
            }
        }
    }
    throw 'PE .text section is missing.'
}
function Find-Pattern {
    param([byte[]] $Bytes, [int] $Start, [int] $Length, [byte[]] $Pattern)
    $end = $Start + $Length - $Pattern.Length
    for ($i = $Start; $i -le $end; $i++) {
        $match = $true
        for ($j = 0; $j -lt $Pattern.Length; $j++) {
            if ($Bytes[$i + $j] -ne $Pattern[$j]) { $match = $false; break }
        }
        if ($match) { return $i }
    }
    return -1
}

try {
    foreach ($path in @($compiler, $verifier, $source)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required stack-probe input is missing: $path" }
    }
    New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output -Force }
    & $compiler -Source $source -Output $output
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $output -PathType Leaf)) { throw 'Sharnou compiler did not produce the stack-probe fixture executable.' }
    Record-Result -Name 'Sharnou compiles the 300-local multi-page fixture' -Success $true
    & $verifier -Path $output
    if ($LASTEXITCODE -ne 0) { throw 'PE verification failed for the large-frame fixture.' }
    Record-Result -Name 'PE verifier accepts the multi-page frame executable' -Success $true

    $lines = @(& $output 2>&1)
    $exitCode = $LASTEXITCODE
    $actual = (($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13, [char]10))
    if ($exitCode -ne 0 -or $actual -ne '300') { throw "Large-frame runtime failed: exit=$exitCode output=[$actual]." }
    Record-Result -Name 'Native executable runs after multi-page stack growth' -Success $true

    $image = [IO.File]::ReadAllBytes($output)
    $text = Get-TextSection -Bytes $image
    $prefix = [byte[]]@(0x55, 0x48, 0x89, 0xE5, 0x49, 0x89, 0xE2, 0x49, 0x81, 0xEA)
    $start = Find-Pattern -Bytes $image -Start $text.Offset -Length $text.Size -Pattern $prefix
    if ($start -lt 0) { throw 'Expected stack-probe prologue prefix was not found.' }
    $frameSize = [BitConverter]::ToUInt32($image, $start + $prefix.Length)
    if ($frameSize -le 0x1000 -or ($frameSize % 16) -ne 0) { throw "Fixture frame size is not multi-page and 16-byte aligned: 0x$('{0:X}' -f $frameSize)." }

    $cursor = $start + $prefix.Length + 4
    $patterns = @(
        [pscustomobject]@{ Name='load original RSP'; Bytes=[byte[]]@(0x48,0x89,0xE0) },
        [pscustomobject]@{ Name='subtract one page'; Bytes=[byte[]]@(0x48,0x2D,0x00,0x10,0x00,0x00) },
        [pscustomobject]@{ Name='compare with exact target'; Bytes=[byte[]]@(0x4C,0x39,0xD0) },
        [pscustomobject]@{ Name='branch at target page'; Bytes=[byte[]]@(0x0F,0x86) },
        [pscustomobject]@{ Name='touch each intermediate page'; Bytes=[byte[]]@(0x85,0x00) },
        [pscustomobject]@{ Name='restore exact target in RAX'; Bytes=[byte[]]@(0x4C,0x89,0xD0) },
        [pscustomobject]@{ Name='subtract RSP only after probing'; Bytes=[byte[]]@(0x48,0x81,0xEC) }
    )
    foreach ($item in $patterns) {
        $found = Find-Pattern -Bytes $image -Start $cursor -Length ($text.Offset + $text.Size - $cursor) -Pattern $item.Bytes
        if ($found -lt 0) { throw "Stack-probe sequence is missing: $($item.Name)." }
        $cursor = $found + $item.Bytes.Length
    }
    $frameImmediateOffset = $cursor + 4
    $subRsp = Find-Pattern -Bytes $image -Start ($cursor - 3) -Length 7 -Pattern ([byte[]]@(0x48,0x81,0xEC))
    if ($subRsp -lt 0) { throw 'Final SUB RSP instruction not found in stack-probe sequence.' }
    $allocatedSize = [BitConverter]::ToUInt32($image, $subRSP + 3)
    if ($allocatedSize -ne $frameSize) { throw "Probed target and allocated frame sizes differ: probed=$frameSize allocated=$allocatedSize." }
    Record-Result -Name ("Emitted stack probe is page-stepped and allocates exact frame 0x{0:X}" -f $frameSize) -Success $true

    $sha = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash
    Write-Host "Stack-probe executable SHA-256: $sha"
    Write-Host ("NC.3B.1 stack-probe tests: {0} passed, {1} failed, {2} total." -f $passed, $failed, ($passed + $failed))
    if ($failed -ne 0 -or $passed -ne 4) { throw 'NC.3B.1 stack-probe qualification failed.' }
} catch {
    Record-Result -Name 'Stack-probe test harness' -Success $false -Detail ([string]$_.Exception.Message)
    Write-Host ("NC.3B.1 stack-probe tests: {0} passed, {1} failed, {2} total." -f $passed, $failed, ($passed + $failed))
    throw
}
