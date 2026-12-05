[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$paths=@(
    'Stage0\SharnouCompiler.ps1',
    'Stage0\NC3B3BUnwindEncoder.ps1',
    'Stage0\NC3B3CPeExceptionIntegrate.ps1',
    'Tools\NC3B3AOwnershipVerify.ps1',
    'Tests\NC3B4C31CatchScopeSelector.psm1',
    'Tests\Test-NC3B4C31CatchScopeSelection.ps1'
)
$parsed=0
foreach($relative in $paths){
    $path=Join-Path $root $relative
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "C3.1 syntax gate missing file: $relative"}
    $tokens=$null;$errors=$null
    [System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)|Out-Null
    if($errors.Count -gt 0){
        $details=@($errors|ForEach-Object {"$($_.Extent.StartLineNumber):$($_.Extent.StartColumnNumber) $($_.Message)"}) -join '; '
        throw "C3.1 PowerShell parse failed for $relative : $details"
    }
    $parsed++
    Write-Host "PASS: PowerShell AST parse $relative"
}
if($parsed -ne $paths.Count){throw 'C3.1 syntax parse count mismatch.'}
Write-Host "C3.1 PowerShell syntax: $parsed/$($paths.Count) files parsed; zero errors."
