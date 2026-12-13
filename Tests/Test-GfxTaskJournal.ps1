[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1') -Force
$script:Passed=0;$script:Failed=0
$script:TestRoot=Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-GfxJournal-Test-'+[Guid]::NewGuid().ToString('N'))
$script:JournalRootPath=Join-Path $script:TestRoot 'state'
function Assert-GfxJournal{param([bool]$Condition,[string]$Name);if($Condition){$script:Passed++;Write-Host "PASS: $Name"}else{$script:Failed++;Write-Host "FAIL: $Name"}}
function Assert-GfxThrows{param([scriptblock]$Action,[string]$Name);$threw=$false;try{&$Action}catch{$threw=$true};Assert-GfxJournal $threw $Name}
function Copy-GfxJournal{param($Value);return (ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Value -Depth 20))}
function New-GfxTestTaskFor {
 param([string]$StateDirectory,[string]$MilestoneId,[string]$TaskKind,[string]$ScopeSha256,[string]$IdempotencyKey,[string]$FixtureText=$IdempotencyKey)
 $bytes=[System.Text.Encoding]::UTF8.GetBytes('fixture-input:'+ $FixtureText)
 $sha=Get-GfxTestSha256 $bytes
 return (New-GfxPlannedTask -StateDirectory $StateDirectory -MilestoneId $MilestoneId -TaskKind $TaskKind -InputSha256 $sha -InputBytes $bytes -InputArtifactRef ('sharnou-artifact://sha256/'+$sha) -InputByteLength $bytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 $ScopeSha256 -IdempotencyKey $IdempotencyKey)
}
function New-GfxTestTask{return (New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -ScopeSha256 ('2'*64) -IdempotencyKey 'test/dga03/main-task')}
function Get-GfxTestSha256 {
 param([byte[]]$Bytes)
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}finally{$sha.Dispose()}
}
function Write-GfxTestBytes {
 param([string]$Path,[byte[]]$Bytes)
 # Open existing files with FileMode.Open: CREATE_ALWAYS with FILE_ATTRIBUTE_NORMAL
 # can fail for an existing Hidden/System file. Preserve those attributes while
 # clearing only ReadOnly so hostile fixtures can rewrite the same file object.
 $stream=$null
 try{
  if(Test-Path -LiteralPath $Path -PathType Leaf){
   $attributes=[IO.File]::GetAttributes($Path)
   if(($attributes -band [IO.FileAttributes]::ReadOnly) -ne 0){
    $attributes=[IO.FileAttributes](([int]$attributes) -band (-bnot [int][IO.FileAttributes]::ReadOnly))
    [IO.File]::SetAttributes($Path,$attributes)
   }
   $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None)
  }else{
   $stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  }
  $stream.SetLength(0)
  $stream.Write($Bytes,0,$Bytes.Length)
  $stream.Flush($true)
 }finally{
  if($null -ne $stream){$stream.Dispose()}
 }
}
function Get-GfxFirstRecordPath {
 param([string]$Root)
 return (Get-ChildItem -LiteralPath (Join-Path $Root 'journal') -Filter '*.json' -File | Sort-Object Name | Select-Object -First 1).FullName
}
try{
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory 'relative-gfx-journal'} 'rejects relative journal roots'
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory 'C:relative-gfx-journal'} 'rejects drive-relative rather than fully qualified Windows journal roots'
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory ([string][char]92+[char]92+'server'+[IO.Path]::DirectorySeparatorChar+'share')} 'rejects UNC journal roots'
 $null=Initialize-GfxTaskJournal -StateDirectory $script:JournalRootPath
  $hiddenJournalRoot=Join-Path $script:TestRoot 'hidden-journal-file-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $hiddenJournalRoot
  $hiddenGenesisPath=Get-GfxFirstRecordPath $hiddenJournalRoot
  [IO.File]::SetAttributes($hiddenGenesisPath,([IO.File]::GetAttributes($hiddenGenesisPath) -bor [IO.FileAttributes]::Hidden))
  $hiddenJournalStatus=Get-GfxTaskJournalStatus -StateDirectory $hiddenJournalRoot
  Assert-GfxJournal ($hiddenJournalStatus.initialized -and $hiddenJournalStatus.recordCount -eq 1 -and $hiddenJournalStatus.integrity -ceq 'PASS') 'journal replay includes hidden immutable records instead of silently omitting them'
 $initial=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($initial.initialized -and $initial.recordCount -eq 1 -and $initial.taskCount -eq 0) 'initializes journal with one genesis record'
 Assert-GfxJournal ($initial.integrity -eq 'PASS') 'initial hash chain verifies'
 Assert-GfxJournal ($initial.persistenceBoundary.fileDataFlushOperation -ceq 'FILESTREAM_FLUSH_TRUE_BEFORE_CLOSE' -and $initial.persistenceBoundary.namespacePublicationOperation -ceq 'SAME_DIRECTORY_FILE_MOVE_NO_OVERWRITE') 'status identifies the distinct file-data flush and namespace publication operations'
 Assert-GfxJournal ($initial.persistenceBoundary.processTerminationRecovery -ceq 'RECOVERY_PATH_IMPLEMENTED_AND_CRASH_MATRIX_TESTED' -and $initial.persistenceBoundary.abruptPowerLossDurability -ceq 'NOT_QUALIFIED' -and $initial.persistenceBoundary.productGuarantee -ceq 'PROCESS_TERMINATION_RECOVERY_ONLY') 'status explicitly bounds the product guarantee to process-termination recovery and disclaims power-loss qualification'
 
 $inputBefore=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 $invalidInputBytes=[System.Text.Encoding]::UTF8.GetBytes('valid-bytes-invalid-reference')
 $invalidInputSha=Get-GfxTestSha256 $invalidInputBytes
 Assert-GfxThrows {New-GfxPlannedTask -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $invalidInputSha -InputBytes $invalidInputBytes -InputArtifactRef ('sharnou-artifact://sha256/'+('2'*64)) -InputByteLength $invalidInputBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('2'*64) -IdempotencyKey 'test/dga03/invalid-input-artifact'} 'input artifact reference must bind to exact input digest'
 $inputAfter=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($inputAfter.recordCount -eq $inputBefore.recordCount -and $inputAfter.taskCount -eq 0 -and $inputAfter.artifactCount -eq 0) 'rejected input artifact binding creates no task, journal record or artifact side effect'
 $task=New-GfxTestTask;$taskId=$task.taskId
 Assert-GfxJournal ($task.status -eq 'APPENDED' -and $taskId -match '^t[0-9a-f]{32}$') 'plans deterministic task identity'
 $inputArtifact=Get-GfxTaskArtifact -StateDirectory $script:JournalRootPath -TaskId $taskId -Boundary Input
 Assert-GfxJournal ($inputArtifact.reference -ceq ('sharnou-artifact://sha256/'+$inputArtifact.sha256) -and $inputArtifact.byteLength -eq $inputArtifact.bytes.Length -and (Get-GfxTestSha256 $inputArtifact.bytes) -ceq $inputArtifact.sha256) 'input resolver returns actual bytes and independently verified digest/length'
 $inputBlob=Join-Path (Join-Path $script:JournalRootPath 'artifacts') ($inputArtifact.sha256+'.blob')
 $inputDescriptor=Join-Path (Join-Path $script:JournalRootPath 'artifacts') ($inputArtifact.sha256+'.json')
 Assert-GfxJournal ((Test-Path -LiteralPath $inputBlob -PathType Leaf) -and (Test-Path -LiteralPath $inputDescriptor -PathType Leaf)) 'input artifact bytes and descriptor are persisted under content-addressed identity'
 $same=New-GfxTestTask
 Assert-GfxJournal ($same.status -eq 'DUPLICATE_NOOP' -and $same.taskId -eq $taskId) 'replayed task planning is idempotent'
 Assert-GfxJournal ((Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath).taskCount -eq 1) 'duplicate planning creates no duplicate task'
 Assert-GfxThrows {New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -ScopeSha256 ('2'*64) -IdempotencyKey 'test/dga03/main-task' -FixtureText 'different-input'} 'conflicting idempotency reuse rejected'
 $start=Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -SessionId 'worker-session-01'
 Assert-GfxJournal ($start.status -eq 'APPENDED') 'starts planned task'
 $startAgain=Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -SessionId 'worker-session-01'
 Assert-GfxJournal ($startAgain.status -eq 'DUPLICATE_NOOP') 'replayed start is idempotent'
 $checkpointPayload=[pscustomobject][ordered]@{phase='analysis';completedUnits=7;sourceRevision='9db82798bd3e4f97f16cbfa74baee85687932ce1';findings=@('dependency graph reviewed','resume boundary verified')}
 $cp=Save-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId -CheckpointState $checkpointPayload
 Assert-GfxJournal ($cp.status -eq 'APPENDED' -and $cp.checkpointSequence -eq 1 -and (Test-Path -LiteralPath (Join-Path (Join-Path $script:JournalRootPath 'checkpoints') $cp.checkpointFileName))) 'persists immutable hash-bound checkpoint'
 $cpAgain=Save-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId -CheckpointState $checkpointPayload
 Assert-GfxJournal ($cpAgain.status -eq 'DUPLICATE_NOOP' -and $cpAgain.checkpointSha256 -eq $cp.checkpointSha256) 'checkpoint retry is idempotent'
 $loaded=Get-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId
 Assert-GfxJournal ($loaded.stateSha256 -eq $cp.checkpointStateSha256 -and $loaded.state.phase -eq 'analysis') 'restores state after digest verification'
 Assert-GfxThrows {Save-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId -CheckpointState ([pscustomobject]@{apiToken='do-not-persist'})} 'rejects credential-shaped checkpoint keys'
 $recovery=Recover-GfxTaskJournal -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($recovery.recoveredCount -eq 1 -and $recovery.status.tasks[0].state -eq 'INTERRUPTED') 'restart recovery marks task interrupted'
 $recordCount=$recovery.status.recordCount
 $again=Recover-GfxTaskJournal -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($again.recoveredCount -eq 0 -and $again.status.recordCount -eq $recordCount) 'repeated recovery adds no duplicate event'
 $resume=Resume-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -SessionId 'worker-session-02'
 Assert-GfxJournal ($resume.status -eq 'APPENDED' -and $resume.checkpointSha256 -eq $cp.checkpointSha256) 'resumes from latest verified checkpoint'
 $checkpointPayload2=[pscustomobject][ordered]@{phase='resumed';completedUnits=9;resumeCount=1}
 $cp2=Save-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId -CheckpointState $checkpointPayload2
 Assert-GfxJournal ($cp2.status -eq 'APPENDED' -and $cp2.checkpointSequence -eq 2) 'extends the checkpoint predecessor chain with sequence two'
 $loaded2=Get-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $taskId
 Assert-GfxJournal ($loaded2.state.phase -eq 'resumed' -and $loaded2.previousCheckpointSha256 -eq $cp.checkpointSha256) 'verifies checkpoint predecessor and restores latest checkpoint'
   $outputBytes=[System.Text.Encoding]::UTF8.GetBytes('dga03-actual-task-output')
 $outputSha=Get-GfxTestSha256 $outputBytes
 $outputRef='sharnou-artifact://sha256/'+$outputSha
 $outputLength=$outputBytes.Length
 $completeBefore=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxThrows {Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 $outputSha -OutputBytes $outputBytes -OutputArtifactRef ('sharnou-artifact://sha256/'+('5'*64)) -OutputByteLength $outputLength -OutputSchemaVersion 'sharnou.devagent.task-output/1'} 'output artifact reference must bind to its actual content digest'
  $completeAfterInvalid=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
  Assert-GfxJournal ($completeAfterInvalid.recordCount -eq $completeBefore.recordCount -and $completeAfterInvalid.artifactCount -eq $completeBefore.artifactCount) 'rejected output binding creates no event or stored artifact side effect'
 $complete=Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 $outputSha -OutputBytes $outputBytes -OutputArtifactRef $outputRef -OutputByteLength $outputLength -OutputSchemaVersion 'sharnou.devagent.task-output/1'
 Assert-GfxJournal ($complete.status -eq 'APPENDED') 'completes task with output digest'
 
 $completedRecordCount=(Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath).recordCount
 $completeAgain=Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 $outputSha -OutputBytes $outputBytes -OutputArtifactRef $outputRef -OutputByteLength $outputLength -OutputSchemaVersion 'sharnou.devagent.task-output/1'
 $completedAfterRetry=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($completeAgain.status -eq 'DUPLICATE_NOOP' -and $completedAfterRetry.recordCount -eq $completedRecordCount) 'repeating a committed completion returns idempotent no-op without a duplicate event'
 $status=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($status.tasks[0].state -eq 'COMPLETED' -and $status.integrity -eq 'PASS') 'replay reconstructs completed state'
 Assert-GfxJournal ($status.artifactCount -eq ($status.taskCount+1) -and $status.orphanArtifactHashes.Count -eq 0 -and $status.artifactByteTotal -gt 0) 'recovery inventory accounts for every committed input/output artifact with no orphan blobs'
 Assert-GfxJournal ($status.storageRecoveryState -ceq 'CLEAN' -and $status.incompleteArtifactHashes.Count -eq 0 -and $status.abandonedTemporaryFiles -eq 0) 'completed journal has a clean artifact/checkpoint recovery inventory'
 Assert-GfxJournal ($status.tasks[0].outputArtifactRef -ceq $outputRef -and $status.tasks[0].outputSha256 -ceq $outputSha -and $status.tasks[0].outputByteLength -eq $outputLength -and $status.tasks[0].outputSchemaVersion -ceq 'sharnou.devagent.task-output/1') 'replayed completion retains immutable output reference, digest, length and schema version'
 $outputArtifact=Get-GfxTaskArtifact -StateDirectory $script:JournalRootPath -TaskId $taskId -Boundary Output
 Assert-GfxJournal ($outputArtifact.sha256 -ceq $outputSha -and $outputArtifact.byteLength -eq $outputLength -and (Get-GfxTestSha256 $outputArtifact.bytes) -ceq $outputSha) 'output resolver returns actual bytes and independently verified digest/length'
 Assert-GfxThrows {Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -SessionId 'worker-session-03'} 'terminal task cannot restart'
 $second=New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-A.1' -TaskKind 'validation' -ScopeSha256 ('6'*64) -IdempotencyKey 'test/dga03/second-task'
 $null=Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $second.taskId -SessionId 'worker-session-04'
 $null=Fail-GfxTask -StateDirectory $script:JournalRootPath -TaskId $second.taskId -FailureCode 'VALIDATION_FAILED' -Retryable $true
 $failedStatus=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 $failedTask=@($failedStatus.tasks|Where-Object{$_.taskId -eq $second.taskId})[0]
 Assert-GfxJournal ($failedTask.state -eq 'FAILED') 'records bounded task failure'
 $noCheckpoint=New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-0.5' -TaskKind 'implementation' -ScopeSha256 ('e'*64) -IdempotencyKey 'test/dga03/no-checkpoint'
 $null=Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $noCheckpoint.taskId -SessionId 'no-checkpoint-session'
 $null=Recover-GfxTaskJournal -StateDirectory $script:JournalRootPath
 Assert-GfxThrows {Resume-GfxTask -StateDirectory $script:JournalRootPath -TaskId $noCheckpoint.taskId -SessionId 'must-not-resume'} 'requires a committed durable checkpoint before resume'
 $third=New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-A.2' -TaskKind 'research' -ScopeSha256 ('8'*64) -IdempotencyKey 'test/dga03/third-task'
 $null=Cancel-GfxTask -StateDirectory $script:JournalRootPath -TaskId $third.taskId -ReasonCode 'OWNER_REQUEST'
 $cancelStatus=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 $cancelled=@($cancelStatus.tasks|Where-Object{$_.taskId -eq $third.taskId})[0]
 Assert-GfxJournal ($cancelled.state -eq 'CANCELLED') 'records explicit cancellation'
 $fourth=New-GfxTestTaskFor -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-A.3' -TaskKind 'design' -ScopeSha256 ('a'*64) -IdempotencyKey 'test/dga03/fourth-task'
 $null=Start-GfxTask -StateDirectory $script:JournalRootPath -TaskId $fourth.taskId -SessionId 'worker-session-05'
 $null=Save-GfxTaskCheckpoint -StateDirectory $script:JournalRootPath -TaskId $fourth.taskId -CheckpointState ([pscustomobject]@{step='tamper-test'})
 $cpPath=Join-Path (Join-Path $script:JournalRootPath 'checkpoints') ($fourth.taskId+'.000001.checkpoint.json')
 $outer=Copy-GfxJournal (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($cpPath)))
 $outer.body=$outer.body+' '
 [IO.File]::WriteAllText($cpPath,(ConvertTo-Json -InputObject $outer -Compress),(New-Object System.Text.UTF8Encoding($false)))
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath} 'tampered checkpoint fails closed'

  $consumerRoot=Join-Path $script:TestRoot 'consumer-invalid-checkpoint-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $consumerRoot
  $consumerTask=New-GfxTestTaskFor -StateDirectory $consumerRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -ScopeSha256 ('e'*64) -IdempotencyKey 'test/dga03/consumer-invalid-checkpoint'
  $null=Start-GfxTask -StateDirectory $consumerRoot -TaskId $consumerTask.taskId -SessionId 'consumer-state-session'
  $consumerCheckpoint=Save-GfxTaskCheckpoint -StateDirectory $consumerRoot -TaskId $consumerTask.taskId -CheckpointState ([pscustomobject]@{phase='safe'})
  $consumerCheckpointPath=Join-Path (Join-Path $consumerRoot 'checkpoints') $consumerCheckpoint.checkpointFileName
  $consumerOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($consumerCheckpointPath))
  $consumerBody=ConvertFrom-Json -InputObject ([string]$consumerOuter.body)
  $badStateEnvelope=[ordered]@{schemaVersion='sharnou.devagent.gfx-checkpoint-state/1';state=[pscustomobject]@{apiToken='must-be-rejected-by-consumer'}}
  $badStateText=ConvertTo-Json -InputObject $badStateEnvelope -Depth 12 -Compress
  $badStateBytes=[System.Text.Encoding]::UTF8.GetBytes($badStateText)
  $consumerBody.stateBase64=[Convert]::ToBase64String($badStateBytes)
  $consumerBody.stateSha256=Get-GfxTestSha256 $badStateBytes
  $consumerBodyText=ConvertTo-Json -InputObject $consumerBody -Compress
  $newCheckpointSha=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($consumerBodyText))
  $newCheckpointEnvelope=ConvertTo-Json -InputObject ([ordered]@{body=$consumerBodyText;checkpointSha256=$newCheckpointSha}) -Compress
  Write-GfxTestBytes $consumerCheckpointPath ([System.Text.Encoding]::UTF8.GetBytes($newCheckpointEnvelope))
  $consumerJournalFiles=@(Get-ChildItem -LiteralPath (Join-Path $consumerRoot 'journal') -Filter '*.json' -File | Sort-Object Name)
  $consumerJournalPath=$consumerJournalFiles[-1].FullName
  $consumerRecordOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($consumerJournalPath))
  $consumerRecordBody=ConvertFrom-Json -InputObject ([string]$consumerRecordOuter.body)
  $consumerPayloadText=[System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$consumerRecordBody.payloadBase64))
  $consumerPayload=ConvertFrom-Json -InputObject $consumerPayloadText
  $consumerPayload.checkpointSha256=$newCheckpointSha
  $consumerPayload.checkpointStateSha256=$consumerBody.stateSha256
  $consumerRecordBody.payloadBase64=[Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $consumerPayload -Compress)))
  $consumerRecordBodyText=ConvertTo-Json -InputObject $consumerRecordBody -Compress
  $newRecordSha=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($consumerRecordBodyText))
  $newRecordEnvelope=ConvertTo-Json -InputObject ([ordered]@{body=$consumerRecordBodyText;recordSha256=$newRecordSha}) -Compress
  Write-GfxTestBytes $consumerJournalPath ([System.Text.Encoding]::UTF8.GetBytes($newRecordEnvelope))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $consumerRoot} 'consumer rejects malicious checkpoint state after all enclosing digests are recomputed'

 $gapRoot=Join-Path $script:TestRoot 'gap-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $gapRoot
 $gapTask=New-GfxTestTaskFor -StateDirectory $gapRoot -MilestoneId 'GFX-0.4' -TaskKind 'design' -ScopeSha256 ('c'*64) -IdempotencyKey 'test/dga03/gap-task'
 $null=Start-GfxTask -StateDirectory $gapRoot -TaskId $gapTask.taskId -SessionId 'gap-session'
 $gapRecords=@(Get-ChildItem -LiteralPath (Join-Path $gapRoot 'journal') -Filter '*.json' -File | Sort-Object Name)
 Remove-Item -LiteralPath $gapRecords[1].FullName -Force
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $gapRoot} 'missing interior record causes sequence-gap rejection'

 $tamperRoot=Join-Path $script:TestRoot 'tamper-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $tamperRoot
 $tamperRecords=@(Get-ChildItem -LiteralPath (Join-Path $tamperRoot 'journal') -Filter '*.json' -File)
 $recordOuter=Copy-GfxJournal (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($tamperRecords[0].FullName)))
 $recordOuter.body=$recordOuter.body+' '
 [IO.File]::WriteAllText($tamperRecords[0].FullName,(ConvertTo-Json -InputObject $recordOuter -Compress),(New-Object System.Text.UTF8Encoding($false)))
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $tamperRoot} 'modified journal body fails hash-chain verification'

  $duplicateOuterRoot=Join-Path $script:TestRoot 'duplicate-outer-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $duplicateOuterRoot
  $duplicateOuterPath=Get-GfxFirstRecordPath $duplicateOuterRoot
  $duplicateOuter='{"body":"{}","recordSha256":"' + ('a'*64) + '","recordSha256":"' + ('b'*64) + '"}'
  Write-GfxTestBytes $duplicateOuterPath ([System.Text.Encoding]::UTF8.GetBytes($duplicateOuter))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $duplicateOuterRoot} 'duplicate outer envelope property is rejected'

  $duplicateInnerRoot=Join-Path $script:TestRoot 'duplicate-inner-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $duplicateInnerRoot
  $duplicateInnerPath=Get-GfxFirstRecordPath $duplicateInnerRoot
  $validOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($duplicateInnerPath))
  $duplicateBody=([string]$validOuter.body).Replace('"sequence":1','"sequence":1,"sequence":1')
  $duplicateBodyHash=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($duplicateBody))
  $duplicateInnerOuter=[ordered]@{body=$duplicateBody;recordSha256=$duplicateBodyHash}
  $duplicateInnerText=ConvertTo-Json -InputObject $duplicateInnerOuter -Compress
  Write-GfxTestBytes $duplicateInnerPath ([System.Text.Encoding]::UTF8.GetBytes($duplicateInnerText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $duplicateInnerRoot} 'duplicate inner record property is rejected after outer digest recomputation'

  $nonCanonicalBase64Root=Join-Path $script:TestRoot 'noncanonical-base64-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $nonCanonicalBase64Root
  $nonCanonicalPath=Get-GfxFirstRecordPath $nonCanonicalBase64Root
  $nonCanonicalOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($nonCanonicalPath))
  $nonCanonicalBody=ConvertFrom-Json -InputObject ([string]$nonCanonicalOuter.body)
  $canonicalPayloadBase64=[string]$nonCanonicalBody.payloadBase64
  $nonCanonicalBody.payloadBase64=$canonicalPayloadBase64.Substring(0,4)+' '+$canonicalPayloadBase64.Substring(4)
  $nonCanonicalBodyText=ConvertTo-Json -InputObject $nonCanonicalBody -Compress
  $nonCanonicalDigest=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($nonCanonicalBodyText))
  $nonCanonicalOuterText=ConvertTo-Json -InputObject ([ordered]@{body=$nonCanonicalBodyText;recordSha256=$nonCanonicalDigest}) -Compress
  Write-GfxTestBytes $nonCanonicalPath ([System.Text.Encoding]::UTF8.GetBytes($nonCanonicalOuterText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $nonCanonicalBase64Root} 'journal consumer rejects Base64 whitespace even when decoded bytes and record digest are valid'

  $wrongSequenceTypeRoot=Join-Path $script:TestRoot 'wrong-sequence-type-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $wrongSequenceTypeRoot
  $wrongSequencePath=Get-GfxFirstRecordPath $wrongSequenceTypeRoot
  $wrongSequenceOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($wrongSequencePath))
  $wrongSequenceBody=ConvertFrom-Json -InputObject ([string]$wrongSequenceOuter.body)
  $wrongSequenceBody.sequence='1'
  $wrongSequenceBodyText=ConvertTo-Json -InputObject $wrongSequenceBody -Compress
  $wrongSequenceDigest=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($wrongSequenceBodyText))
  $wrongSequenceOuterText=ConvertTo-Json -InputObject ([ordered]@{body=$wrongSequenceBodyText;recordSha256=$wrongSequenceDigest}) -Compress
  Write-GfxTestBytes $wrongSequencePath ([System.Text.Encoding]::UTF8.GetBytes($wrongSequenceOuterText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $wrongSequenceTypeRoot} 'journal consumer rejects stringified integer sequence rather than coercing it'

  $wrongCaseRoot=Join-Path $script:TestRoot 'wrong-case-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $wrongCaseRoot
  $wrongCasePath=Get-GfxFirstRecordPath $wrongCaseRoot
  $validCaseOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($wrongCasePath))
  $wrongCaseText=ConvertTo-Json -InputObject ([ordered]@{body=$validCaseOuter.body;RecordSha256=$validCaseOuter.recordSha256}) -Compress
  Write-GfxTestBytes $wrongCasePath ([System.Text.Encoding]::UTF8.GetBytes($wrongCaseText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $wrongCaseRoot} 'case-mismatched envelope property is rejected'

  $caseCollisionRoot=Join-Path $script:TestRoot 'case-collision-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $caseCollisionRoot
  $caseCollisionPath=Get-GfxFirstRecordPath $caseCollisionRoot
  $caseCollisionText='{"body":"{}","Body":"{}","recordSha256":"' + ('a'*64) + '"}'
  Write-GfxTestBytes $caseCollisionPath ([System.Text.Encoding]::UTF8.GetBytes($caseCollisionText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $caseCollisionRoot} 'case-colliding envelope property names are rejected'

  $nestedDuplicateRoot=Join-Path $script:TestRoot 'nested-duplicate-payload-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $nestedDuplicateRoot
  $nestedDuplicatePath=Get-GfxFirstRecordPath $nestedDuplicateRoot
  $nestedOuter=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($nestedDuplicatePath))
  $nestedBody=ConvertFrom-Json -InputObject ([string]$nestedOuter.body)
  $nestedPayload='{"campaignId":"sharnou.graphics-compiler","campaignId":"attacker-controlled","purpose":"durable_gfx_campaign_execution"}'
  $nestedBody.payloadBase64=[Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($nestedPayload))
  $nestedBodyText=ConvertTo-Json -InputObject $nestedBody -Compress
  $nestedDigest=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($nestedBodyText))
  $nestedOuterText=ConvertTo-Json -InputObject ([ordered]@{body=$nestedBodyText;recordSha256=$nestedDigest}) -Compress
  Write-GfxTestBytes $nestedDuplicatePath ([System.Text.Encoding]::UTF8.GetBytes($nestedOuterText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $nestedDuplicateRoot} 'nested duplicate keys inside decoded event payloads are rejected after envelope digest recomputation'

  $bomRoot=Join-Path $script:TestRoot 'bom-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $bomRoot
  $bomPath=Get-GfxFirstRecordPath $bomRoot
  $bomOriginal=[IO.File]::ReadAllBytes($bomPath)
  $bomBytes=[byte[]](@([byte]0xEF,[byte]0xBB,[byte]0xBF)+$bomOriginal)
  Write-GfxTestBytes $bomPath $bomBytes
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $bomRoot} 'UTF-8 BOM is rejected at the journal consumer boundary'

  $nulRoot=Join-Path $script:TestRoot 'nul-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $nulRoot
  $nulPath=Get-GfxFirstRecordPath $nulRoot
  $nulOriginal=[IO.File]::ReadAllBytes($nulPath)
  $nulBytes=[byte[]](@($nulOriginal)+@([byte]0))
  Write-GfxTestBytes $nulPath $nulBytes
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $nulRoot} 'NUL is rejected at the journal consumer boundary'

  $invalidUtf8Root=Join-Path $script:TestRoot 'invalid-utf8-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $invalidUtf8Root
  $invalidUtf8Path=Get-GfxFirstRecordPath $invalidUtf8Root
  $invalidUtf8Original=[IO.File]::ReadAllBytes($invalidUtf8Path)
  $invalidUtf8Bytes=[byte[]](@($invalidUtf8Original)+@([byte]0xE2,[byte]0x82))
  Write-GfxTestBytes $invalidUtf8Path $invalidUtf8Bytes
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $invalidUtf8Root} 'truncated UTF-8 is rejected at the journal consumer boundary'

  $commentRoot=Join-Path $script:TestRoot 'comment-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $commentRoot
  $commentPath=Get-GfxFirstRecordPath $commentRoot
  $commentOriginal=[IO.File]::ReadAllText($commentPath)
  Write-GfxTestBytes $commentPath ([System.Text.Encoding]::UTF8.GetBytes('/* hostile */'+$commentOriginal))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $commentRoot} 'JSON comments are rejected at the journal consumer boundary'

  $trailingCommaRoot=Join-Path $script:TestRoot 'trailing-comma-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $trailingCommaRoot
  $trailingCommaPath=Get-GfxFirstRecordPath $trailingCommaRoot
  $trailingCommaOriginal=[IO.File]::ReadAllText($trailingCommaPath)
  $trailingCommaText=$trailingCommaOriginal.TrimEnd()
  if($trailingCommaText.EndsWith('}')){$trailingCommaText=$trailingCommaText.Substring(0,$trailingCommaText.Length-1)+',}'}
  Write-GfxTestBytes $trailingCommaPath ([System.Text.Encoding]::UTF8.GetBytes($trailingCommaText))
  Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $trailingCommaRoot} 'trailing JSON comma is rejected at the journal consumer boundary'

  $deepRoot=Join-Path $script:TestRoot 'deep-checkpoint-state'
  $null=Initialize-GfxTaskJournal -StateDirectory $deepRoot
  $deepTask=New-GfxTestTaskFor -StateDirectory $deepRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -ScopeSha256 ('d'*64) -IdempotencyKey 'test/dga03/deep-state'
  $null=Start-GfxTask -StateDirectory $deepRoot -TaskId $deepTask.taskId -SessionId 'deep-state-session'
  $deepValue=[pscustomobject]@{apiToken='must-not-be-hidden'}
  for($depth=0;$depth -lt 15;$depth++){$deepValue=[pscustomobject]@{child=$deepValue}}
  $deepBefore=Get-GfxTaskJournalStatus -StateDirectory $deepRoot
  Assert-GfxThrows {Save-GfxTaskCheckpoint -StateDirectory $deepRoot -TaskId $deepTask.taskId -CheckpointState $deepValue} 'over-depth checkpoint state is rejected rather than bypassing sensitive-name inspection'
  $deepAfter=Get-GfxTaskJournalStatus -StateDirectory $deepRoot
  $deepCheckpointFiles=@(Get-ChildItem -LiteralPath (Join-Path $deepRoot 'checkpoints') -Filter '*.checkpoint.json' -File)
  Assert-GfxJournal ($deepAfter.recordCount -eq $deepBefore.recordCount -and $deepCheckpointFiles.Count -eq 0) 'rejected over-depth checkpoint creates no journal record or partial checkpoint output'
 
 $partialArtifactRoot=Join-Path $script:TestRoot 'partial-artifact-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $partialArtifactRoot
 $partialBytes=[System.Text.Encoding]::UTF8.GetBytes('crash-between-blob-and-descriptor')
 $partialHash=Get-GfxTestSha256 $partialBytes
 $partialBlobPath=Join-Path (Join-Path $partialArtifactRoot 'artifacts') ($partialHash+'.blob')
 Write-GfxTestBytes $partialBlobPath $partialBytes
 $partialStatus=Get-GfxTaskJournalStatus -StateDirectory $partialArtifactRoot
 Assert-GfxJournal ($partialStatus.storageRecoveryState -ceq 'INCOMPLETE_ARTIFACT_PAIR' -and $partialStatus.incompleteArtifactHashes -contains $partialHash) 'recovery identifies a blob persisted without its descriptor'
 Assert-GfxJournal ($partialStatus.orphanArtifactHashes -contains $partialHash -and $partialStatus.integrity -ceq 'PASS') 'orphan artifact is reported separately from the verified journal hash-chain integrity'

 $descriptorOnlyRoot=Join-Path $script:TestRoot 'descriptor-only-artifact-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $descriptorOnlyRoot
 $descriptorOnlyBytes=[System.Text.Encoding]::UTF8.GetBytes('crash-before-blob-commit')
 $descriptorOnlyHash=Get-GfxTestSha256 $descriptorOnlyBytes
 $descriptorOnly=[pscustomobject][ordered]@{schemaVersion='sharnou.devagent.artifact-descriptor/1';sha256=$descriptorOnlyHash;byteLength=$descriptorOnlyBytes.Length;artifactSchemaVersion='sharnou.devagent.task-input/1';createdAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
 $descriptorOnlyPath=Join-Path (Join-Path $descriptorOnlyRoot 'artifacts') ($descriptorOnlyHash+'.json')
 [IO.File]::WriteAllText($descriptorOnlyPath,(ConvertTo-Json -InputObject $descriptorOnly -Compress),(New-Object System.Text.UTF8Encoding($false)))
 $descriptorOnlyStatus=Get-GfxTaskJournalStatus -StateDirectory $descriptorOnlyRoot
 Assert-GfxJournal ($descriptorOnlyStatus.storageRecoveryState -ceq 'INCOMPLETE_ARTIFACT_PAIR' -and $descriptorOnlyStatus.orphanArtifactDescriptorHashes -contains $descriptorOnlyHash) 'recovery identifies a descriptor persisted without its blob'

 $pendingArtifactRoot=Join-Path $script:TestRoot 'pending-artifact-temp-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $pendingArtifactRoot
 $pendingPath=Join-Path (Join-Path $pendingArtifactRoot 'artifacts') '.pending-crash-cut.tmp'
 [IO.File]::WriteAllBytes($pendingPath,[byte[]]@([byte]1,[byte]2,[byte]3))
  [IO.File]::SetAttributes($pendingPath,([IO.File]::GetAttributes($pendingPath) -bor [IO.FileAttributes]::Hidden))
 $pendingStatus=Get-GfxTaskJournalStatus -StateDirectory $pendingArtifactRoot
 Assert-GfxJournal ($pendingStatus.storageRecoveryState -ceq 'ABANDONED_TEMPORARIES' -and $pendingStatus.abandonedTemporaryFiles -eq 1) 'recovery reports abandoned temporary artifact output without deleting evidence'

 $orphanCheckpointRoot=Join-Path $script:TestRoot 'orphan-checkpoint-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $orphanCheckpointRoot
 $hiddenOrphanCheckpoint=Join-Path (Join-Path $orphanCheckpointRoot 'checkpoints') 't00000000000000000000000000000000.000001.checkpoint.json'
  [IO.File]::WriteAllText($hiddenOrphanCheckpoint,'orphan')
  [IO.File]::SetAttributes($hiddenOrphanCheckpoint,([IO.File]::GetAttributes($hiddenOrphanCheckpoint) -bor [IO.FileAttributes]::Hidden))
 $orphanCheckpointStatus=Get-GfxTaskJournalStatus -StateDirectory $orphanCheckpointRoot
 Assert-GfxJournal ($orphanCheckpointStatus.storageRecoveryState -ceq 'ORPHANED_DATA' -and $orphanCheckpointStatus.orphanCheckpointFiles.Count -eq 1) 'recovery reports checkpoint file not referenced by committed journal event'
$artifactTamperRoot=Join-Path $script:TestRoot 'artifact-tamper-state'
try {
 $null=Initialize-GfxTaskJournal -StateDirectory $artifactTamperRoot
 $artifactTamperTask=New-GfxTestTaskFor -StateDirectory $artifactTamperRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -ScopeSha256 ('c'*64) -IdempotencyKey 'test/dga03/artifact-tamper'
 $artifactTamperStatus=Get-GfxTaskJournalStatus -StateDirectory $artifactTamperRoot
 $artifactTamperHash=$artifactTamperStatus.tasks[0].inputSha256
  $hiddenArtifactPath=Join-Path (Join-Path $artifactTamperRoot 'artifacts') ($artifactTamperHash+'.blob')
  [IO.File]::SetAttributes($hiddenArtifactPath,([IO.File]::GetAttributes($hiddenArtifactPath) -bor [IO.FileAttributes]::Hidden))
  $hiddenArtifactStatus=Get-GfxTaskJournalStatus -StateDirectory $artifactTamperRoot
  Assert-GfxJournal ($hiddenArtifactStatus.artifactCount -eq 1 -and $hiddenArtifactStatus.storageRecoveryState -ceq 'CLEAN') 'artifact inventory includes hidden committed content-addressed blobs'
 $artifactTamperPath=Join-Path (Join-Path $artifactTamperRoot 'artifacts') ($artifactTamperHash+'.blob')
 $artifactTamperBytes=[IO.File]::ReadAllBytes($artifactTamperPath)
 $artifactTamperBytes[0]=[byte]($artifactTamperBytes[0] -bxor 0x01)
 Write-GfxTestBytes $artifactTamperPath $artifactTamperBytes
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $artifactTamperRoot} 'consumer re-hashes stored input artifact and rejects modified bytes'
} finally {
 if(Test-Path -LiteralPath $artifactTamperRoot){Remove-Item -LiteralPath $artifactTamperRoot -Recurse -Force}
}
 
 $descriptorFailureRoot=Join-Path $script:TestRoot 'descriptor-commit-failure-state'
$null=Initialize-GfxTaskJournal -StateDirectory $descriptorFailureRoot
$descriptorFailureKey='test/dga03/descriptor-commit-failure'
$descriptorFailureBytes=[System.Text.Encoding]::UTF8.GetBytes('descriptor-commit-failure-input')
$descriptorFailureSha=Get-GfxTestSha256 $descriptorFailureBytes
$descriptorFailurePath=Join-Path (Join-Path $descriptorFailureRoot 'artifacts') ($descriptorFailureSha+'.json')
[void][IO.Directory]::CreateDirectory($descriptorFailurePath)
Assert-GfxThrows {New-GfxPlannedTask -StateDirectory $descriptorFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $descriptorFailureSha -InputBytes $descriptorFailureBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$descriptorFailureSha) -InputByteLength $descriptorFailureBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('b'*64) -IdempotencyKey $descriptorFailureKey} 'descriptor destination collision fails task planning after blob write'
$descriptorFailureStatus=Get-GfxTaskJournalStatus -StateDirectory $descriptorFailureRoot
Assert-GfxJournal ($descriptorFailureStatus.recordCount -eq 1 -and $descriptorFailureStatus.taskCount -eq 0 -and $descriptorFailureStatus.storageRecoveryState -ceq 'INCOMPLETE_ARTIFACT_PAIR' -and $descriptorFailureStatus.abandonedTemporaryFiles -eq 0) 'failed descriptor commit leaves no task event and is reported as incomplete artifact pair'
Remove-Item -LiteralPath $descriptorFailurePath -Recurse -Force
$descriptorRetry=New-GfxPlannedTask -StateDirectory $descriptorFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $descriptorFailureSha -InputBytes $descriptorFailureBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$descriptorFailureSha) -InputByteLength $descriptorFailureBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('b'*64) -IdempotencyKey $descriptorFailureKey
$descriptorRetryStatus=Get-GfxTaskJournalStatus -StateDirectory $descriptorFailureRoot
Assert-GfxJournal ($descriptorRetry.status -eq 'APPENDED' -and $descriptorRetryStatus.recordCount -eq 2 -and $descriptorRetryStatus.taskCount -eq 1 -and $descriptorRetryStatus.storageRecoveryState -ceq 'CLEAN') 'retry repairs the incomplete descriptor pair and commits exactly one task event'

$journalCommitFailureRoot=Join-Path $script:TestRoot 'journal-commit-failure-state'
$null=Initialize-GfxTaskJournal -StateDirectory $journalCommitFailureRoot
$journalCommitFailureKey='test/dga03/journal-commit-failure'
$journalCommitBytes=[System.Text.Encoding]::UTF8.GetBytes('journal-commit-failure-input')
$journalCommitSha=Get-GfxTestSha256 $journalCommitBytes
$journalEventHash=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes('event:'+$journalCommitFailureKey))
$journalEventId='e'+$journalEventHash.Substring(0,32)
$blockedJournalPath=Join-Path (Join-Path $journalCommitFailureRoot 'journal') ('000000000002_'+$journalEventId+'.json')
[void][IO.Directory]::CreateDirectory($blockedJournalPath)
Assert-GfxThrows {New-GfxPlannedTask -StateDirectory $journalCommitFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $journalCommitSha -InputBytes $journalCommitBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$journalCommitSha) -InputByteLength $journalCommitBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('c'*64) -IdempotencyKey $journalCommitFailureKey} 'journal destination collision fails record commit after artifact commit'
$journalFailureStatus=Get-GfxTaskJournalStatus -StateDirectory $journalCommitFailureRoot
Assert-GfxJournal ($journalFailureStatus.recordCount -eq 1 -and $journalFailureStatus.taskCount -eq 0 -and $journalFailureStatus.storageRecoveryState -ceq 'ORPHANED_DATA' -and $journalFailureStatus.orphanArtifactHashes -contains $journalCommitSha) 'failed journal commit leaves an orphan artifact but no authoritative task event'
Remove-Item -LiteralPath $blockedJournalPath -Recurse -Force
$journalRetry=New-GfxPlannedTask -StateDirectory $journalCommitFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $journalCommitSha -InputBytes $journalCommitBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$journalCommitSha) -InputByteLength $journalCommitBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('c'*64) -IdempotencyKey $journalCommitFailureKey
$journalRetryStatus=Get-GfxTaskJournalStatus -StateDirectory $journalCommitFailureRoot
Assert-GfxJournal ($journalRetry.status -eq 'APPENDED' -and $journalRetryStatus.recordCount -eq 2 -and $journalRetryStatus.taskCount -eq 1 -and $journalRetryStatus.storageRecoveryState -ceq 'CLEAN') 'retry reuses verified orphan bytes and commits one authoritative task event'

$invalidDescriptorRoot=Join-Path $script:TestRoot 'invalid-artifact-descriptor-state'
$null=Initialize-GfxTaskJournal -StateDirectory $invalidDescriptorRoot
$invalidDescriptorTask=New-GfxTestTaskFor -StateDirectory $invalidDescriptorRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -ScopeSha256 ('d'*64) -IdempotencyKey 'test/dga03/invalid-artifact-descriptor'
$invalidDescriptorHash=(Get-GfxTaskJournalStatus -StateDirectory $invalidDescriptorRoot).tasks[0].inputSha256
$invalidDescriptorPath=Join-Path (Join-Path $invalidDescriptorRoot 'artifacts') ($invalidDescriptorHash+'.json')
$invalidDescriptor=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($invalidDescriptorPath)) -ErrorAction Stop
$invalidDescriptor.createdAtUtc='not-a-roundtrip-timestamp'
[IO.File]::WriteAllText($invalidDescriptorPath,(ConvertTo-Json -InputObject $invalidDescriptor -Compress),(New-Object System.Text.UTF8Encoding($false)))
Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $invalidDescriptorRoot} 'consumer rejects malformed artifact descriptor timestamps even when artifact bytes remain valid'

$checkpointCommitFailureRoot=Join-Path $script:TestRoot 'checkpoint-journal-commit-failure-state'
$null=Initialize-GfxTaskJournal -StateDirectory $checkpointCommitFailureRoot
$checkpointFailureTask=New-GfxTestTaskFor -StateDirectory $checkpointCommitFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -ScopeSha256 ('d'*64) -IdempotencyKey 'test/dga03/checkpoint-commit-failure'
$null=Start-GfxTask -StateDirectory $checkpointCommitFailureRoot -TaskId $checkpointFailureTask.taskId -SessionId 'checkpoint-failure-worker'
$checkpointFailureState=[pscustomobject][ordered]@{phase='checkpoint-commit-failure';completedUnits=3}
$checkpointFailureEnvelope=[pscustomobject][ordered]@{schemaVersion='sharnou.devagent.gfx-checkpoint-state/1';state=$checkpointFailureState}
$checkpointFailureStateText=ConvertTo-Json -InputObject $checkpointFailureEnvelope -Depth 12 -Compress
$checkpointFailureStateHash=Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes($checkpointFailureStateText))
$checkpointFailureKey='checkpoint/'+$checkpointFailureTask.taskId+'/'+$checkpointFailureStateHash
$checkpointFailureEventId='e'+(Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes('event:'+$checkpointFailureKey))).Substring(0,32)
$blockedCheckpointEventPath=Join-Path (Join-Path $checkpointCommitFailureRoot 'journal') ('000000000004_'+$checkpointFailureEventId+'.json')
[void][IO.Directory]::CreateDirectory($blockedCheckpointEventPath)
Assert-GfxThrows {Save-GfxTaskCheckpoint -StateDirectory $checkpointCommitFailureRoot -TaskId $checkpointFailureTask.taskId -CheckpointState $checkpointFailureState} 'checkpoint journal-event collision fails after immutable checkpoint bytes are written'
$checkpointFailureStatus=Get-GfxTaskJournalStatus -StateDirectory $checkpointCommitFailureRoot
Assert-GfxJournal ($checkpointFailureStatus.recordCount -eq 3 -and $checkpointFailureStatus.tasks[0].state -eq 'RUNNING' -and $checkpointFailureStatus.storageRecoveryState -ceq 'ORPHANED_DATA' -and $checkpointFailureStatus.orphanCheckpointFiles.Count -eq 1) 'failed checkpoint event commit preserves non-authoritative checkpoint file as reported orphan'
Remove-Item -LiteralPath $blockedCheckpointEventPath -Recurse -Force
$checkpointRetry=Save-GfxTaskCheckpoint -StateDirectory $checkpointCommitFailureRoot -TaskId $checkpointFailureTask.taskId -CheckpointState $checkpointFailureState
$checkpointRetryStatus=Get-GfxTaskJournalStatus -StateDirectory $checkpointCommitFailureRoot
Assert-GfxJournal ($checkpointRetry.status -eq 'APPENDED' -and $checkpointRetry.checkpointSequence -eq 1 -and $checkpointRetryStatus.recordCount -eq 4 -and $checkpointRetryStatus.tasks[0].checkpointSequence -eq 1 -and $checkpointRetryStatus.storageRecoveryState -ceq 'CLEAN') 'checkpoint retry verifies and commits the preserved immutable orphan exactly once'

$outputCommitFailureRoot=Join-Path $script:TestRoot 'output-journal-commit-failure-state'
$null=Initialize-GfxTaskJournal -StateDirectory $outputCommitFailureRoot
$outputFailureTask=New-GfxTestTaskFor -StateDirectory $outputCommitFailureRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -ScopeSha256 ('f'*64) -IdempotencyKey 'test/dga03/output-commit-failure'
$null=Start-GfxTask -StateDirectory $outputCommitFailureRoot -TaskId $outputFailureTask.taskId -SessionId 'output-failure-worker'
$outputFailureBytes=[System.Text.Encoding]::UTF8.GetBytes('output-event-commit-failure')
$outputFailureSha=Get-GfxTestSha256 $outputFailureBytes
$outputFailureRef='sharnou-artifact://sha256/'+$outputFailureSha
$outputFailureLength=$outputFailureBytes.Length
$outputFailureSchema='sharnou.devagent.task-output/1'
$outputFailureKey='complete/'+$outputFailureTask.taskId+'/'+$outputFailureSha+'/'+$outputFailureRef+'/'+[string]$outputFailureLength+'/'+$outputFailureSchema
$outputFailureEventId='e'+(Get-GfxTestSha256 ([System.Text.Encoding]::UTF8.GetBytes('event:'+$outputFailureKey))).Substring(0,32)
$blockedOutputEventPath=Join-Path (Join-Path $outputCommitFailureRoot 'journal') ('000000000004_'+$outputFailureEventId+'.json')
[void][IO.Directory]::CreateDirectory($blockedOutputEventPath)
Assert-GfxThrows {Complete-GfxTask -StateDirectory $outputCommitFailureRoot -TaskId $outputFailureTask.taskId -OutputSha256 $outputFailureSha -OutputBytes $outputFailureBytes -OutputArtifactRef $outputFailureRef -OutputByteLength $outputFailureLength -OutputSchemaVersion $outputFailureSchema} 'output journal-event collision fails after actual output bytes are durably staged'
$outputFailureStatus=Get-GfxTaskJournalStatus -StateDirectory $outputCommitFailureRoot
Assert-GfxJournal ($outputFailureStatus.recordCount -eq 3 -and $outputFailureStatus.tasks[0].state -eq 'RUNNING' -and $outputFailureStatus.tasks[0].outputSha256 -eq $null -and $outputFailureStatus.storageRecoveryState -ceq 'ORPHANED_DATA' -and $outputFailureStatus.orphanArtifactHashes -contains $outputFailureSha) 'failed output event commit keeps task RUNNING and reports uncommitted output artifact as orphan'
Remove-Item -LiteralPath $blockedOutputEventPath -Recurse -Force
$outputFailureRetry=Complete-GfxTask -StateDirectory $outputCommitFailureRoot -TaskId $outputFailureTask.taskId -OutputSha256 $outputFailureSha -OutputBytes $outputFailureBytes -OutputArtifactRef $outputFailureRef -OutputByteLength $outputFailureLength -OutputSchemaVersion $outputFailureSchema
$outputFailureRecovered=Get-GfxTaskJournalStatus -StateDirectory $outputCommitFailureRoot
Assert-GfxJournal ($outputFailureRetry.status -eq 'APPENDED' -and $outputFailureRecovered.recordCount -eq 4 -and $outputFailureRecovered.tasks[0].state -eq 'COMPLETED' -and $outputFailureRecovered.orphanArtifactHashes.Count -eq 0 -and $outputFailureRecovered.storageRecoveryState -ceq 'CLEAN') 'retry commits the same verified output bytes exactly once and clears orphan status'

$concurrencyRoot=Join-Path $script:TestRoot 'concurrent-writer-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $concurrencyRoot
 $modulePath=Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1'
 $parallelJobs=New-Object System.Collections.ArrayList
 for($parallelIndex=0;$parallelIndex -lt 4;$parallelIndex++){
  $job=Start-Job -ArgumentList $modulePath,$concurrencyRoot,$parallelIndex -ScriptBlock {
   param([string]$JournalModule,[string]$JournalRoot,[int]$Index)
   $ErrorActionPreference='Stop'
   Import-Module -Name $JournalModule -Force -DisableNameChecking -WarningAction SilentlyContinue
   $bytes=[System.Text.Encoding]::UTF8.GetBytes('concurrent-journal-input-'+$Index)
   $shaProvider=[Security.Cryptography.SHA256]::Create()
   try{$digest=([BitConverter]::ToString($shaProvider.ComputeHash($bytes)).Replace('-','').ToLowerInvariant())}finally{$shaProvider.Dispose()}
   $task=New-GfxPlannedTask -StateDirectory $JournalRoot -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $digest -InputBytes $bytes -InputArtifactRef ('sharnou-artifact://sha256/'+$digest) -InputByteLength $bytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('a'*64) -IdempotencyKey ('test/dga03/concurrent/'+$Index)
   [pscustomobject]@{status=$task.status;taskId=$task.taskId;index=$Index}
  }
  [void]$parallelJobs.Add($job)
 }
 $jobArray=@($parallelJobs.ToArray())
 Wait-Job -Job $jobArray -Timeout 90 | Out-Null
 $unfinished=@($jobArray|Where-Object{$_.State -ne 'Completed'})
 $parallelResults=@()
 foreach($job in $jobArray){
  if($job.State -eq 'Completed'){$parallelResults += @(Receive-Job -Job $job -ErrorAction Stop)}
  else{$null=Stop-Job -Job $job -ErrorAction SilentlyContinue}
  Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
 }
 $parallelStatus=Get-GfxTaskJournalStatus -StateDirectory $concurrencyRoot
 Assert-GfxJournal ($unfinished.Count -eq 0 -and $parallelResults.Count -eq 4 -and @($parallelResults|Where-Object{$_.status -ne 'APPENDED'}).Count -eq 0) 'separate PowerShell worker processes complete four parallel task appends'
 Assert-GfxJournal ($parallelStatus.integrity -ceq 'PASS' -and $parallelStatus.recordCount -eq 5 -and $parallelStatus.taskCount -eq 4 -and $parallelStatus.storageRecoveryState -ceq 'CLEAN' -and $parallelStatus.artifactCount -eq 4) 'global named mutex serializes concurrent same-user writers without lost records or artifact pairs'

}finally{if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force}}
$module=[IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1'))
Assert-GfxJournal (-not($module -match '(?i)Start-Process|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|cmd\.exe|powershell\.exe|ProcessStartInfo')) 'module has no process/shell/network execution path'

Assert-GfxJournal ($module -match 'Flush\(\$true\)' -and $module -match '\[IO\.File\]::Move') 'persistence flushes temporary files before immutable rename'
Assert-GfxJournal ($module.Contains('function Assert-GfxSameDirectoryRename') -and $module.Contains('Assert-GfxSameDirectoryRename -SourcePath $temp -DestinationPath $Path')) 'immutable commit enforces a same-directory rename and rejects cross-directory/cross-volume paths'
Assert-GfxJournal ($module.Contains('Global\Sharnou.GfxTaskJournal.') -and $module.Contains('WaitOne(15000)')) 'journal writer lock is machine-global by canonical state-root identity with a bounded wait'
Assert-GfxJournal ($module.Contains('function Assert-GfxNoReparseAncestors') -and $module.Contains('DriveType]::Network')) 'journal state rejects reparse-point ancestors and mapped network drives'
Assert-GfxJournal ($module.Contains('[IO.DriveType]::Fixed') -and $module.Contains('DriveFormat') -and $module.Contains("'NTFS'") -and $module.Contains('DriveInfo]::new')) 'journal state enforces the ready local fixed NTFS filesystem support boundary'
Assert-GfxJournal ($module.Contains('[Environment]::OSVersion.Platform') -and $module.Contains('[PlatformID]::Win32NT')) 'journal state rejects non-Windows hosts before path resolution'
Assert-GfxJournal ($module.Contains('Base64 is non-canonical') -and $module.Contains('Journal sequence must be an integer.') -and $module.Contains('Checkpoint sequence must be an integer.')) 'journal/checkpoint consumers reject noncanonical Base64 and string-coerced sequence numbers'
$schemaRoot=Join-Path $root 'Schemas\DevAgent'
$journalBodySchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskJournalRecordBody.v1.schema.json'))) -ErrorAction Stop
$checkpointBodySchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskCheckpointBody.v1.schema.json'))) -ErrorAction Stop
$eventPayloadSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskEventPayload.v1.schema.json'))) -ErrorAction Stop
$checkpointStateSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskCheckpointState.v1.schema.json'))) -ErrorAction Stop
$cliResultSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskJournalCliResult.v1.schema.json'))) -ErrorAction Stop
$artifactDescriptorSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskArtifactDescriptor.v1.schema.json'))) -ErrorAction Stop
Assert-GfxJournal ($journalBodySchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-journal-record-body/v1.json' -and $journalBodySchema.additionalProperties -eq $false) 'journal inner-body schema is versioned and closed'
Assert-GfxJournal ($checkpointBodySchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-checkpoint-body/v1.json' -and $checkpointBodySchema.additionalProperties -eq $false) 'checkpoint inner-body schema is versioned and closed'
Assert-GfxJournal ($checkpointStateSchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-checkpoint-state/v1.json' -and $checkpointStateSchema.additionalProperties -eq $false) 'checkpoint state uses a versioned closed envelope'
Assert-GfxJournal ($checkpointStateSchema.required.Count -eq 2 -and $checkpointStateSchema.properties.schemaVersion.const -ceq 'sharnou.devagent.gfx-checkpoint-state/1' -and $checkpointStateSchema.properties.state.type -ceq 'object') 'checkpoint state envelope validates version and object payload'
Assert-GfxJournal ($eventPayloadSchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-event-payload/v1.json' -and @($eventPayloadSchema.oneOf).Count -eq 9) 'all nine journal event payload variants have a versioned schema'
$plannedPayloadSchema=@($eventPayloadSchema.oneOf | Where-Object { $_.required -contains 'milestoneId' })[0]
$completedPayloadSchema=@($eventPayloadSchema.oneOf | Where-Object { $_.required -contains 'outputSha256' })[0]
Assert-GfxJournal ($plannedPayloadSchema.required.Count -eq 8 -and $plannedPayloadSchema.required -contains 'inputArtifactRef' -and $plannedPayloadSchema.required -contains 'inputByteLength' -and $plannedPayloadSchema.required -contains 'inputSchemaVersion') 'planned event schema binds input reference, byte length and schema version'
Assert-GfxJournal ($completedPayloadSchema.required.Count -eq 4 -and $completedPayloadSchema.required -contains 'outputArtifactRef' -and $completedPayloadSchema.required -contains 'outputByteLength' -and $completedPayloadSchema.required -contains 'outputSchemaVersion') 'completed event schema binds output reference, byte length and schema version'
Assert-GfxJournal ($cliResultSchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-journal-cli-result/v1.json' -and $cliResultSchema.additionalProperties -eq $false) 'CLI input/output result envelope has a versioned closed schema'
Assert-GfxJournal ($artifactDescriptorSchema.'$id' -ceq 'https://sharnou.dev/schemas/devagent/gfx-task-artifact-descriptor/v1.json' -and $artifactDescriptorSchema.additionalProperties -eq $false) 'stored artifact descriptor has a versioned closed schema'
$journalRequired=@($journalBodySchema.required)
Assert-GfxJournal ($journalRequired.Count -eq 10 -and $journalRequired -contains 'payloadBase64' -and $journalRequired -contains 'previousRecordSha256') 'journal inner-body schema binds payload and predecessor identity'
$checkpointRequired=@($checkpointBodySchema.required)
Assert-GfxJournal ($checkpointRequired.Count -eq 9 -and $checkpointRequired -contains 'stateSchemaVersion' -and $checkpointRequired -contains 'stateBase64' -and $checkpointRequired -contains 'stateSha256') 'checkpoint inner-body schema binds state version, bytes and digest'
$cliRequired=@($cliResultSchema.required)
Assert-GfxJournal ($cliRequired.Count -eq 6 -and $cliRequired -contains 'operation' -and $cliRequired -contains 'result' -and $cliRequired -contains 'error') 'CLI result schema requires operation, result and error slots'
Write-Host ''
Write-Host ("DGA-0.3 journal tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1};exit 0