[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$paths=@(
 (Join-Path $PSScriptRoot 'Test-NC3B4C31CatchScopeSelection.ps1'),
 (Join-Path $PSScriptRoot 'Test-NC3B4C321TransferPreconditions.ps1')
)
foreach($path in $paths){
 if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Missing PowerShell source: $path"}
 $tokens=$null;$errors=$null
 $null=[System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
 if($errors.Count -ne 0){
  foreach($e in $errors){Write-Host ('{0}:{1}: {2}' -f $e.Extent.StartLineNumber,$e.Extent.StartColumnNumber,$e.Message)}
  throw ("Parser found {0} syntax errors in {1}" -f $errors.Count,$path)
 }
 Write-Host ("PASS PowerShell syntax: {0}" -f [IO.Path]::GetFileName($path))
}
