[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot 'Test-NC3B4C2B2WindowsRaiseException.ps1'
if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw 'C2B.2 PowerShell harness is missing.' }
$tokens = $null
$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$tokens,[ref]$errors)
if ($errors.Count -ne 0) {
    foreach ($errorRecord in $errors) {
        Write-Host (('{0}:{1}: {2}' -f $errorRecord.Extent.StartLineNumber,$errorRecord.Extent.StartColumnNumber,$errorRecord.Message))
    }
    throw ('C2B.2 PowerShell parser reported {0} errors.' -f $errors.Count)
}
Write-Host 'PASS: C2B.2 PowerShell harness parses without syntax errors.'