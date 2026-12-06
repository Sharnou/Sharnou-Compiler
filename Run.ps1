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
    $nativeWindowsHost = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
    if (-not $nativeWindowsHost) {
        if ($RequireWindowsRuntime) {
            throw 'Native runtime execution was required, but this host is not Windows. Run this test on a Windows x64 machine or Windows GitHub Actions runner.'
        }
        Write-Warning 'The generated files are Windows PE executables and cannot be executed natively in this non-Windows environment.'
        Write-Host 'SKIP: Stage 7A native runtime cases require Windows x64.'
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
