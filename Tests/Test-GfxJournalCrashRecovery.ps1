[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
$script:Passed=0
$script:TestRoot=Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-GfxJournal-Crash-'+[Guid]::NewGuid().ToString('N'))
$script:WorkerPath=Join-Path $PSScriptRoot 'Helpers\Invoke-GfxJournalCrashWorker.ps1'
$script:ModulePath=Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1'
[void][IO.Directory]::CreateDirectory($script:TestRoot)
function Assert-GfxCrash {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3B assertion failed: $Name"}
 $script:Passed++
 Write-Host "DGA-0.3B PASS: $Name"
}
function Get-GfxCrashSha256 {
 param([byte[]]$Bytes)
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}finally{$sha.Dispose()}
}
function New-GfxCrashTask {
 param([string]$StateDirectory,[string]$Key)
 $bytes=[Text.Encoding]::UTF8.GetBytes('DGA-0.3B setup artifact '+$Key)
 $sha=Get-GfxCrashSha256 $bytes
 return (New-GfxPlannedTask -StateDirectory $StateDirectory -MilestoneId 'GFX-0.3' -TaskKind 'validation' -InputSha256 $sha -InputBytes $bytes -InputArtifactRef ('sharnou-artifact://sha256/'+$sha) -InputByteLength $bytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('b'*64) -IdempotencyKey $Key)
}
function Get-GfxCrashMutexName {
 param([string]$StateDirectory)
 $root=[IO.Path]::GetFullPath($StateDirectory)
 $normalized=$root.TrimEnd([IO.Path]::DirectorySeparatorChar).ToLowerInvariant()
 $digest=Get-GfxCrashSha256 ([Text.Encoding]::UTF8.GetBytes($normalized))
 return 'Global\Sharnou.GfxTaskJournal.'+$digest.Substring(0,40)
}
function Invoke-GfxCrashChild {
 param(
  [string]$StateDirectory,[string]$Operation,[string]$HookStage,[string]$SignalDirectory,
  [string]$InputFile,[string]$TaskId,[string]$IdempotencyKey
 )
 $arguments=@('-NoLogo','-NoProfile','-File',$script:WorkerPath,'-ModulePath',$script:ModulePath,'-StateDirectory',$StateDirectory,'-Operation',$Operation,'-HookStage',$HookStage,'-SignalDirectory',$SignalDirectory)
 if(-not [string]::IsNullOrWhiteSpace($InputFile)){$arguments+=@('-InputFile',$InputFile)}
 if(-not [string]::IsNullOrWhiteSpace($TaskId)){$arguments+=@('-TaskId',$TaskId)}
 if(-not [string]::IsNullOrWhiteSpace($IdempotencyKey)){$arguments+=@('-IdempotencyKey',$IdempotencyKey)}
 $startInfo=[Diagnostics.ProcessStartInfo]::new()
 $startInfo.FileName=Join-Path $PSHOME 'pwsh.exe'
 $startInfo.WorkingDirectory=$root
 $startInfo.UseShellExecute=$false
 $startInfo.CreateNoWindow=$true
 $startInfo.RedirectStandardOutput=$true
 $startInfo.RedirectStandardError=$true
 $startInfo.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
 $startInfo.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
 foreach($argument in $arguments){$startInfo.ArgumentList.Add([string]$argument)}
 $child=[Diagnostics.Process]::new();$started=$false
 try{
  $child.StartInfo=$startInfo
  if(-not $child.Start()){throw "Could not start crash worker for $HookStage."}
  $stdoutTask=$child.StandardOutput.ReadToEndAsync()
  $stderrTask=$child.StandardError.ReadToEndAsync()
  $markerPath=Join-Path $SignalDirectory 'reached.json'
  $started=$true
  $deadline=[DateTime]::UtcNow.AddSeconds(45)
  while(-not [IO.File]::Exists($markerPath) -and -not $child.HasExited -and [DateTime]::UtcNow -lt $deadline){[Threading.Thread]::Sleep(20)}
  if(-not [IO.File]::Exists($markerPath)){
   if(-not $child.HasExited){$child.Kill($true);$null=$child.WaitForExit(10000)}
   $exitText='still running'
   if($child.HasExited){$exitText=[string]$child.ExitCode}
   $failedStdout=$stdoutTask.GetAwaiter().GetResult();$failedStderr=$stderrTask.GetAwaiter().GetResult()
   throw "Crash worker did not reach '$HookStage'; child exit=$exitText. stdout=<$failedStdout> stderr=<$failedStderr>"
  }
  $marker=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($markerPath)) -ErrorAction Stop
  if($marker.stage -cne $HookStage -or [int]$marker.processId -ne $child.Id){throw "Crash worker marker did not bind to the expected stage and child process for $HookStage."}
  if($child.HasExited){throw "Crash worker exited before the parent terminated it at $HookStage."}
  $child.Kill($true)
  if(-not $child.WaitForExit(10000)){throw "Crash worker did not terminate after Kill at $HookStage."}
  $exitCode=[int]$child.ExitCode
  $stdout=$stdoutTask.GetAwaiter().GetResult()
  $stderr=$stderrTask.GetAwaiter().GetResult()
  if($exitCode -eq 0){throw "Crash worker returned success instead of being terminated at $HookStage."}
  return [pscustomobject][ordered]@{marker=$marker;exitCode=$exitCode;stdout=$stdout;stderr=$stderr;wasAliveAtGate=$true;wasKilledByParent=$true}
 }finally{
  if($null -ne $child){if($started -and -not $child.HasExited){try{$child.Kill($true);$null=$child.WaitForExit(5000)}catch{}};$child.Dispose()}
 }
}
function Invoke-GfxCrashCase {
 param($Case)
 $caseRoot=Join-Path $script:TestRoot ([Guid]::NewGuid().ToString('N'))
 $signal=Join-Path $script:TestRoot ('signal-'+[Guid]::NewGuid().ToString('N'))
 [void][IO.Directory]::CreateDirectory($signal)
 $inputFile=$null;$taskId=$null;$inputBytes=$null;$inputSha=$null;$mutexAnchor=$null;$idempotencyKey='test/dga03b/crash/'+[Guid]::NewGuid().ToString('N')
 try{
  $null=Initialize-GfxTaskJournal -StateDirectory $caseRoot
  if($Case.operation -eq 'Plan'){
   $inputBytes=[byte[]]::new(2*1024*1024)
   for($i=0;$i -lt $inputBytes.Length;$i++){$inputBytes[$i]=[byte]($i%251)}
   $inputSha=Get-GfxCrashSha256 $inputBytes
   $inputFile=Join-Path $script:TestRoot ('input-'+[Guid]::NewGuid().ToString('N')+'.bin')
   [IO.File]::WriteAllBytes($inputFile,$inputBytes)
  }else{
   $task=New-GfxCrashTask -StateDirectory $caseRoot -Key ('test/dga03b/setup/'+[Guid]::NewGuid().ToString('N'))
   $taskId=[string]$task.taskId
   if($Case.operation -eq 'Checkpoint'){$null=Start-GfxTask -StateDirectory $caseRoot -TaskId $taskId -SessionId 'crash-cut-setup'}
  }
  # Keep an independent process handle to the named kernel mutex alive across the child death.
  # Without this anchor, the final child handle could close and destroy the named object before
  # the recovery process opens it, making an abandoned-owner notification unobservable.
  $mutexAnchor=[Threading.Mutex]::new($false,(Get-GfxCrashMutexName $caseRoot))
  $process=Invoke-GfxCrashChild -StateDirectory $caseRoot -Operation $Case.operation -HookStage $Case.stage -SignalDirectory $signal -InputFile $inputFile -TaskId $taskId -IdempotencyKey $idempotencyKey
  Assert-GfxCrash ($process.wasAliveAtGate -and $process.wasKilledByParent -and $process.exitCode -ne 0) ("real child-process termination at "+$Case.stage)
  $abandonedMarkerPath=Join-Path $signal 'abandoned-mutex.json'
  $observer={
   param([string]$Stage,[string]$Path,[long]$BytesWritten)
   if($Stage -ceq 'mutex:abandoned'){
    $observed=[pscustomobject][ordered]@{stage=$Stage;stateRoot=$Path;processId=$PID}
    [IO.File]::WriteAllText($abandonedMarkerPath,(ConvertTo-Json -InputObject $observed -Compress),(New-Object System.Text.UTF8Encoding($false)))
   }
  }.GetNewClosure()
  $journalModule=Get-Module -Name 'GfxTaskJournal' | Select-Object -First 1
  if($null -eq $journalModule){throw 'Crash recovery parent lost the GfxTaskJournal module instance.'}
  & $journalModule { param($Callback) $script:GfxPersistenceTestHook=$Callback } $observer
  try{$status=Get-GfxTaskJournalStatus -StateDirectory $caseRoot}
  finally{& $journalModule { $script:GfxPersistenceTestHook=$null }}
  Assert-GfxCrash ([IO.File]::Exists($abandonedMarkerPath)) ("actual System.Threading.AbandonedMutexException observed after child termination at "+$Case.stage)
  $abandonedMarker=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($abandonedMarkerPath)) -ErrorAction Stop
  Assert-GfxCrash ($abandonedMarker.stage -ceq 'mutex:abandoned' -and [int]$abandonedMarker.processId -eq $PID -and [string]::Equals([string]$abandonedMarker.stateRoot,[IO.Path]::GetFullPath($caseRoot),[StringComparison]::OrdinalIgnoreCase)) ("abandoned-mutex observation is bound to the recovery process and exact state root after "+$Case.stage)
  Assert-GfxCrash ($status.integrity -ceq 'PASS' -and $status.storageRecoveryState -ceq $Case.expectedStorage) ("fresh-process journal validation after "+$Case.stage)
  Assert-GfxCrash ($status.recordCount -eq $Case.expectedRecords -and $status.taskCount -eq $Case.expectedTasks) ("authoritative record/task counts after "+$Case.stage)
  Assert-GfxCrash ($status.abandonedTemporaryFiles -eq $Case.expectedTemps) ("temporary-file inventory after "+$Case.stage)
  if($Case.expectedTaskState){
   Assert-GfxCrash ($status.tasks.Count -eq 1 -and $status.tasks[0].state -ceq $Case.expectedTaskState) ("task state after "+$Case.stage)
  }
  if($Case.expectedCheckpointSequence -ge 0 -and $status.tasks.Count -eq 1){
   Assert-GfxCrash ([int]$status.tasks[0].checkpointSequence -eq $Case.expectedCheckpointSequence) ("checkpoint sequence after "+$Case.stage)
  }
  if($Case.ContainsKey('checkpointOrphan') -and $Case.checkpointOrphan){
   Assert-GfxCrash ($status.orphanCheckpointFiles.Count -eq 1 -and $status.orphanCheckpointFiles[0] -like '*.checkpoint.json') 'renamed checkpoint without a committed event is classified as an orphan'
  }
  if($Case.ContainsKey('artifactKind') -and $Case.artifactKind -eq 'blob-pending'){
   $path=[string]$process.marker.path
   Assert-GfxCrash ([IO.File]::Exists($path)) ("abandoned artifact temporary exists after "+$Case.stage)
   $item=Get-Item -LiteralPath $path -Force
   Assert-GfxCrash ([long]$item.Length -eq [long]$process.marker.bytesWritten) ("actual artifact prefix length matches cut marker after "+$Case.stage)
   if($Case.stage -eq 'artifact-blob:partial-write'){
    Assert-GfxCrash ($item.Length -gt 0 -and $item.Length -lt $inputBytes.Length) 'partial-write cut contains a genuine non-empty strict prefix of the intended artifact'
   }
   if($Case.stage -in @('artifact-blob:flushed','artifact-blob:closed')){
    $tempBytes=[IO.File]::ReadAllBytes($path)
    Assert-GfxCrash ((Get-GfxCrashSha256 $tempBytes) -ceq $inputSha -and $tempBytes.Length -eq $inputBytes.Length) ("flushed/closed temporary bytes verify exactly after "+$Case.stage)
   }
  }
  if($Case.ContainsKey('artifactKind') -and $Case.artifactKind -eq 'blob-renamed'){
   $blob=[string]$process.marker.path
   $descriptor=[IO.Path]::ChangeExtension($blob,'.json')
   Assert-GfxCrash ([IO.File]::Exists($blob) -and -not [IO.File]::Exists($descriptor)) 'renamed blob without descriptor is retained as an incomplete artifact pair'
   Assert-GfxCrash ($status.incompleteArtifactHashes -contains $inputSha) 'recovery identifies the exact incomplete content-addressed artifact'
  }
  if($Case.ContainsKey('artifactKind') -and $Case.artifactKind -eq 'descriptor-committed'){
   $descriptor=[string]$process.marker.path
   $record=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($descriptor)) -ErrorAction Stop
   Assert-GfxCrash ([IO.File]::Exists($descriptor) -and $record.sha256 -ceq $inputSha -and [long]$record.byteLength -eq $inputBytes.Length) 'descriptor is committed with the exact artifact digest and byte length'
   Assert-GfxCrash ($status.orphanArtifactHashes -contains $inputSha) 'committed but unreferenced artifact is reported as orphan data'
  }
  if($Case.stage -eq 'journal-event:renamed' -or $Case.stage -eq 'journal-event:commit-before-ack'){
   Assert-GfxCrash ($status.storageRecoveryState -ceq 'CLEAN') ("journal event is readable after "+$Case.stage)
  }
  $eventAlreadyCommitted=($Case.stage -eq 'journal-event:renamed' -or $Case.stage -eq 'journal-event:commit-before-ack')
  switch($Case.operation){
   'Plan' {
    $retry=New-GfxPlannedTask -StateDirectory $caseRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -InputSha256 $inputSha -InputBytes $inputBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$inputSha) -InputByteLength $inputBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('a'*64) -IdempotencyKey $idempotencyKey
    $afterRetry=Get-GfxTaskJournalStatus -StateDirectory $caseRoot
    Assert-GfxCrash ($retry.status -eq 'APPENDED' -and $afterRetry.recordCount -eq 2 -and $afterRetry.taskCount -eq 1 -and $afterRetry.tasks[0].state -ceq 'PLANNED') ('same-input plan retry recovers exactly one task after '+$Case.stage)
   }
   'Start' {
    $retry=Start-GfxTask -StateDirectory $caseRoot -TaskId $taskId -SessionId 'crash-cut-worker'
    $afterRetry=Get-GfxTaskJournalStatus -StateDirectory $caseRoot
    $expectedRetryStatus=if($eventAlreadyCommitted){'DUPLICATE_NOOP'}else{'APPENDED'}
    Assert-GfxCrash ($retry.status -eq $expectedRetryStatus -and $afterRetry.recordCount -eq 3 -and $afterRetry.tasks[0].state -ceq 'RUNNING') ('start retry after abandoned mutex is idempotent and leaves one committed transition after '+$Case.stage)
   }
   'Checkpoint' {
    $retryState=[pscustomobject][ordered]@{phase='crash-cut';completedUnits=17;marker='process-termination-fixture'}
    $retry=Save-GfxTaskCheckpoint -StateDirectory $caseRoot -TaskId $taskId -CheckpointState $retryState
    $afterRetry=Get-GfxTaskJournalStatus -StateDirectory $caseRoot
    $expectedRetryStatus=if($eventAlreadyCommitted){'DUPLICATE_NOOP'}else{'APPENDED'}
    Assert-GfxCrash ($retry.status -eq $expectedRetryStatus -and $afterRetry.recordCount -eq 4 -and [int]$afterRetry.tasks[0].checkpointSequence -eq 1 -and $afterRetry.orphanCheckpointFiles.Count -eq 0) ('checkpoint retry verifies or reuses the exact checkpoint and commits once after '+$Case.stage)
   }
  }
  Write-Host "DGA-0.3B CRASH CUT COMPLETE: $($Case.name)"
 }finally{
  if($null -ne $mutexAnchor){[GC]::KeepAlive($mutexAnchor);$mutexAnchor.Dispose()}
  if(Test-Path -LiteralPath $caseRoot){Remove-Item -LiteralPath $caseRoot -Recurse -Force -ErrorAction SilentlyContinue}
  if($inputFile -and (Test-Path -LiteralPath $inputFile)){Remove-Item -LiteralPath $inputFile -Force -ErrorAction SilentlyContinue}
  if(Test-Path -LiteralPath $signal){Remove-Item -LiteralPath $signal -Recurse -Force -ErrorAction SilentlyContinue}
 }
}
try{
 $cases=@(
  @{name='artifact temp create';operation='Plan';stage='artifact-blob:temp-created';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=1;expectedTasks=0;expectedTemps=1;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='blob-pending'},
  @{name='artifact partial write';operation='Plan';stage='artifact-blob:partial-write';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=1;expectedTasks=0;expectedTemps=1;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='blob-pending'},
  @{name='artifact flush';operation='Plan';stage='artifact-blob:flushed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=1;expectedTasks=0;expectedTemps=1;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='blob-pending'},
  @{name='artifact close';operation='Plan';stage='artifact-blob:closed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=1;expectedTasks=0;expectedTemps=1;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='blob-pending'},
  @{name='artifact blob rename';operation='Plan';stage='artifact-blob:renamed';expectedStorage='INCOMPLETE_ARTIFACT_PAIR';expectedRecords=1;expectedTasks=0;expectedTemps=0;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='blob-renamed'},
  @{name='artifact descriptor commit';operation='Plan';stage='artifact-descriptor:committed';expectedStorage='ORPHANED_DATA';expectedRecords=1;expectedTasks=0;expectedTemps=0;expectedTaskState=$null;expectedCheckpointSequence=-1;artifactKind='descriptor-committed'},
  @{name='journal event temp create';operation='Start';stage='journal-event:temp-created';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=2;expectedTasks=1;expectedTemps=1;expectedTaskState='PLANNED';expectedCheckpointSequence=0},
  @{name='journal event partial write';operation='Start';stage='journal-event:partial-write';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=2;expectedTasks=1;expectedTemps=1;expectedTaskState='PLANNED';expectedCheckpointSequence=0},
  @{name='journal event flush';operation='Start';stage='journal-event:flushed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=2;expectedTasks=1;expectedTemps=1;expectedTaskState='PLANNED';expectedCheckpointSequence=0},
  @{name='journal event close';operation='Start';stage='journal-event:closed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=2;expectedTasks=1;expectedTemps=1;expectedTaskState='PLANNED';expectedCheckpointSequence=0},
  @{name='journal event rename';operation='Start';stage='journal-event:renamed';expectedStorage='CLEAN';expectedRecords=3;expectedTasks=1;expectedTemps=0;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='journal event commit before ack';operation='Start';stage='journal-event:commit-before-ack';expectedStorage='CLEAN';expectedRecords=3;expectedTasks=1;expectedTemps=0;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='checkpoint temp create';operation='Checkpoint';stage='checkpoint:temp-created';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=3;expectedTasks=1;expectedTemps=1;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='checkpoint partial write';operation='Checkpoint';stage='checkpoint:partial-write';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=3;expectedTasks=1;expectedTemps=1;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='checkpoint flush';operation='Checkpoint';stage='checkpoint:flushed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=3;expectedTasks=1;expectedTemps=1;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='checkpoint close';operation='Checkpoint';stage='checkpoint:closed';expectedStorage='ABANDONED_TEMPORARIES';expectedRecords=3;expectedTasks=1;expectedTemps=1;expectedTaskState='RUNNING';expectedCheckpointSequence=0},
  @{name='checkpoint rename';operation='Checkpoint';stage='checkpoint:renamed';expectedStorage='ORPHANED_DATA';expectedRecords=3;expectedTasks=1;expectedTemps=0;expectedTaskState='RUNNING';expectedCheckpointSequence=0;checkpointOrphan=$true},
  @{name='checkpoint journal event rename';operation='Checkpoint';stage='journal-event:renamed';expectedStorage='CLEAN';expectedRecords=4;expectedTasks=1;expectedTemps=0;expectedTaskState='RUNNING';expectedCheckpointSequence=1},
  @{name='checkpoint journal event commit before ack';operation='Checkpoint';stage='journal-event:commit-before-ack';expectedStorage='CLEAN';expectedRecords=4;expectedTasks=1;expectedTemps=0;expectedTaskState='RUNNING';expectedCheckpointSequence=1}
 )
 foreach($case in $cases){Invoke-GfxCrashCase $case}
 Write-Host "DGA-0.3B process-termination matrix: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
