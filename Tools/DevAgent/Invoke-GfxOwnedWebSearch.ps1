[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$Query,
 [Parameter(Mandatory=$true)][string]$IndexPath,
 [string[]]$SeedUrls=@(),
 [switch]$EnableNetwork,
 [ValidateRange(1,25)][int]$MaxPages=10,
 [ValidateRange(0,3)][int]$MaxDepth=2,
 [ValidateRange(1,10)][int]$MaxResults=5,
 [ValidateRange(512,64000)][int]$MaxContextCharacters=12000,
 [string]$OutputPath,
 [switch]$ForceOutput
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$repoRoot=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $repoRoot 'Tools\DevAgent\GfxOwnedWebSearch.psm1') -Force
$result=Search-GfxOwnedWeb -Query $Query -IndexPath $IndexPath -SeedUrls $SeedUrls -EnableNetwork:$EnableNetwork -MaxPages $MaxPages -MaxDepth $MaxDepth -MaxResults $MaxResults -MaxContextCharacters $MaxContextCharacters
$json=ConvertTo-Json -InputObject $result -Depth 16
if(-not [string]::IsNullOrWhiteSpace($OutputPath)){
 $full=[IO.Path]::GetFullPath($OutputPath)
 $parent=Split-Path -Parent $full
 if(-not(Test-Path -LiteralPath $parent -PathType Container)){throw 'Output directory must already exist.'}
 if((Test-Path -LiteralPath $full) -and -not $ForceOutput){throw 'Output already exists; use ForceOutput to replace it.'}
 $temp=$full+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
 try{
  [IO.File]::WriteAllText($temp,$json,(New-Object Text.UTF8Encoding($false)))
  if(Test-Path -LiteralPath $full){[IO.File]::Replace($temp,$full,$null)}else{[IO.File]::Move($temp,$full)}
 }finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force}}
}
Write-Output $json
