[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ArtifactRoot,
 [Parameter(Mandatory=$true)][string]$OutputPath,
 [switch]$EnableNetwork,
 [switch]$ForceOutput
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$repoRoot=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $repoRoot 'Tools\DevAgent\GfxHubArtifactProvenance.psm1') -Force
$result=Measure-GfxTokenizerArtifactProvenance -ArtifactRoot $ArtifactRoot -OutputPath $OutputPath -EnableNetwork:$EnableNetwork -ForceOutput:$ForceOutput
$result | ConvertTo-Json -Depth 8
