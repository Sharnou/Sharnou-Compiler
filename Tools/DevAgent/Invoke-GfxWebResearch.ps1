[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$Query,
 [ValidateRange(1,10)][int]$Count=8,
 [ValidatePattern('^[A-Za-z]{2}$')][string]$Country='EG',
 [ValidatePattern('^[A-Za-z]{2,3}$')][string]$SearchLanguage='en',
 [switch]$EnableNetwork,
 [string]$OutputPath,
 [switch]$ForceOutput
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$repoRoot=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $repoRoot 'Tools\DevAgent\GfxWebResearch.psm1') -Force
$result=Search-GfxWeb -Query $Query -Count $Count -Country $Country -SearchLanguage $SearchLanguage -EnableNetwork:$EnableNetwork
if(-not [string]::IsNullOrWhiteSpace($OutputPath)){
 $full=[IO.Path]::GetFullPath($OutputPath)
 $parent=Split-Path -Parent $full
 if(-not(Test-Path -LiteralPath $parent -PathType Container)){throw 'Output directory must already exist.'}
 if((Test-Path -LiteralPath $full) -and -not $ForceOutput){throw 'Output already exists; use ForceOutput to replace it.'}
 $json=ConvertTo-Json -InputObject $result -Depth 12
 [IO.File]::WriteAllText($full,$json,(New-Object Text.UTF8Encoding($false)))
}
$result | ConvertTo-Json -Depth 12
