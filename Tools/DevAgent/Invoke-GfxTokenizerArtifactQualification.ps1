[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ArtifactRoot,
 [Parameter(Mandatory=$true)][string]$OutputPath,
 [switch]$ForceOutput
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$repoRoot=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $repoRoot 'Tools\DevAgent\GfxTokenizerArtifactQualification.psm1') -Force
$result=Measure-GfxTokenizerArtifactBundle -ArtifactRoot $ArtifactRoot -OutputPath $OutputPath -ForceOutput:$ForceOutput
$result | ConvertTo-Json -Depth 8
