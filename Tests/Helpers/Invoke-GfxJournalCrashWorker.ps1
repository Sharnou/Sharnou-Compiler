[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ModulePath,
 [Parameter(Mandatory=$true)][string]$StateDirectory,
 [Parameter(Mandatory=$true)][ValidateSet('Plan','Start','Checkpoint')][string]$Operation,
 [Parameter(Mandatory=$true)][string]$HookStage,
 [Parameter(Mandatory=$true)][string]$SignalDirectory,
 [string]$InputFile,
 [string]$TaskId,
 [string]$IdempotencyKey
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
Import-Module -Name $ModulePath -Force -DisableNameChecking -WarningAction SilentlyContinue
$module=Get-Module -Name 'GfxTaskJournal' | Select-Object -First 1
if($null -eq $module){throw 'Crash worker could not resolve the imported journal module.'}
if(-not(Test-Path -LiteralPath $SignalDirectory -PathType Container)){throw 'Crash worker signal directory is missing.'}
$targetStage=$HookStage
$markerPath=Join-Path $SignalDirectory 'reached.json'
$releasePath=Join-Path $SignalDirectory 'release'
$hook={
 param([string]$Stage,[string]$Path,[long]$BytesWritten)
 if($Stage -ceq $targetStage){
  $marker=[pscustomobject][ordered]@{stage=$Stage;path=$Path;bytesWritten=$BytesWritten;processId=$PID}
  [IO.File]::WriteAllText($markerPath,(ConvertTo-Json -InputObject $marker -Compress),(New-Object System.Text.UTF8Encoding($false)))
  while(-not [IO.File]::Exists($releasePath)){[System.Threading.Thread]::Sleep(10)}
 }
}.GetNewClosure()
& $module {
 param($Callback)
 $script:GfxPersistenceTestHook=$Callback
} $hook
switch($Operation){
 'Plan' {
  if([string]::IsNullOrWhiteSpace($InputFile) -or -not(Test-Path -LiteralPath $InputFile -PathType Leaf)){throw 'Plan crash worker requires an existing input file.'}
  $bytes=[IO.File]::ReadAllBytes($InputFile)
  $shaProvider=[Security.Cryptography.SHA256]::Create()
  try{$sha=([BitConverter]::ToString($shaProvider.ComputeHash($bytes)).Replace('-','').ToLowerInvariant())}finally{$shaProvider.Dispose()}
  $null=New-GfxPlannedTask -StateDirectory $StateDirectory -MilestoneId 'GFX-0.3' -TaskKind 'validation' -InputSha256 $sha -InputBytes $bytes -InputArtifactRef ('sharnou-artifact://sha256/'+$sha) -InputByteLength $bytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('a'*64) -IdempotencyKey $IdempotencyKey
 }
 'Start' {
  if([string]::IsNullOrWhiteSpace($TaskId)){throw 'Start crash worker requires a task ID.'}
  $null=Start-GfxTask -StateDirectory $StateDirectory -TaskId $TaskId -SessionId 'crash-cut-worker'
 }
 'Checkpoint' {
  if([string]::IsNullOrWhiteSpace($TaskId)){throw 'Checkpoint crash worker requires a task ID.'}
  $state=[pscustomobject][ordered]@{phase='crash-cut';completedUnits=17;marker='process-termination-fixture'}
  $null=Save-GfxTaskCheckpoint -StateDirectory $StateDirectory -TaskId $TaskId -CheckpointState $state
 }
}
throw "Crash worker unexpectedly passed the requested termination gate '$HookStage'."
