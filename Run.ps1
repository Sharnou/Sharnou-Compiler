[CmdletBinding()]
param(
    [switch] $RequireWindowsRuntime
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$buildRoot = Join-Path $root 'Build\Stage7A'
$nl = [string][char]10
$cases = @(
    [pscustomobject]@{ Name = 'IfElse'; Expected = ('greater' + $nl + 'equal' + $nl + 'not equal branch') },
    [pscustomobject]@{ Name = 'WhileLoop'; Expected = ('10' + $nl + '5') },
    [pscustomobject]@{ Name = 'Comparisons'; Expected = ('1' + $nl + '0' + $nl + '1' + $nl + '1' + $nl + '1' + $nl + '1') },
    [pscustomobject]@{ Name = 'NestedControlFlow'; Expected = ('15' + $nl + 'bounded') },
    [pscustomobject]@{ Name = 'FunctionControlFlow'; Expected = ('10' + $nl + '7') },
    [pscustomobject]@{ Name = 'SignedComparisonEdges'; Expected = ('signed less' + $nl + 'minimum inclusive' + $nl + 'signed greater' + $nl + 'maximum inclusive' + $nl + 'not equal') },
    [pscustomobject]@{ Name = 'WhileFalse'; Expected = 'zero iterations' },
    [pscustomobject]@{ Name = 'ComparisonPrecedence'; Expected = 'arithmetic before comparison' },
    [pscustomobject]@{ Name = 'LargeStackFrame'; Expected = '300' }
)
try {
    $nativeWindowsAmd64 = (
        [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and
        [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq [System.Runtime.InteropServices.Architecture]::X64
    )
    if (-not $nativeWindowsAmd64) {
        if ($RequireWindowsRuntime) {
            throw 'Native runtime execution was required, but this host is not native Windows AMD64. Run this test on a Windows AMD64 machine or Windows Server 2025 AMD64 runner.'
        }
        Write-Warning 'The generated files are AMD64 Windows PE executables and require a native Windows AMD64 host.'
        Write-Host 'SKIP: Stage 7A native runtime cases require Windows AMD64.'
        Write-Host 'Run result: INCOMPLETE - no native runtime cases were executed.'
        return
    }

    foreach ($case in $cases) {
        $exe = Join-Path $buildRoot ($case.Name + '.exe')
        if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Executable is missing: $exe. Run .\Build.ps1 first." }
        $lines = @(& $exe 2>&1)
        $exitCode = $LASTEXITCODE
        $actual = (($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13, [char]10))
        if ($exitCode -ne 0) { throw "$($case.Name) exited with code $exitCode. Output=[$actual]." }
        if (-not [string]::Equals($actual, $case.Expected, [StringComparison]::Ordinal)) {
            throw "$($case.Name) output mismatch. Expected=[$($case.Expected)] Actual=[$actual]."
        }
        Write-Host "PASS: $($case.Name) (exit 0)" -ForegroundColor Green
    }
    Write-Host 'Run result: PASS' -ForegroundColor Green
} catch {
    Write-Host "Run result: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
