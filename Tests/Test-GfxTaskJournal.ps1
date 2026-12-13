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
 [IO.File]::WriteAllBytes($Path,$Bytes)
}
function Get-GfxFirstRecordPath {
 param([string]$Root)
 return (Get-ChildItem -LiteralPath (Join-Path $Root 'journal') -Filter '*.json' -File | Sort-Object Name | Select-Object -First 1).FullName
}
try{
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory 'relative-gfx-journal'} 'rejects relative journal roots'
 Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory ([string][char]92+[char]92+'server'+[IO.Path]::DirectorySeparatorChar+'share')} 'rejects UNC journal roots'
 $null=Initialize-GfxTaskJournal -StateDirectory $script:JournalRootPath
 $initial=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($initial.initialized -and $initial.recordCount -eq 1 -and $initial.taskCount -eq 0) 'initializes journal with one genesis record'
 Assert-GfxJournal ($initial.integrity -eq 'PASS') 'initial hash chain verifies'
 
 $inputBefore=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 $invalidInputBytes=[System.Text.Encoding]::UTF8.GetBytes('valid-bytes-invalid-reference')
 $invalidInputSha=Get-GfxTestSha256 $invalidInputBytes
 Assert-GfxThrows {New-GfxPlannedTask -StateDirectory $script:JournalRootPath -MilestoneId 'GFX-0.3' -TaskKind 'implementation' -InputSha256 $invalidInputSha -InputBytes $invalidInputBytes -InputArtifactRef ('sharnou-artifact://sha256/'+('2'*64)) -InputByteLength $invalidInputBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('2'*64) -IdempotencyKey 'test/dga03/invalid-input-artifact'} 'input artifact reference must bind to exact input digest'
 $inputAfter=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($inputAfter.recordCount -eq $inputBefore.recordCount -and $inputAfter.taskCount -eq 0) 'rejected input artifact binding creates no task or journal record'
 $task=New-GfxTestTask;$taskId=$task.taskId
 Assert-GfxJournal ($task.status -eq 'APPENDED' -and $taskId -match '^t[0-9a-f]{32}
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
  Assert-GfxThrows {Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 ('4'*64) -OutputArtifactRef ('sharnou-artifact://sha256/'+('5'*64)) -OutputByteLength 42 -OutputSchemaVersion 'sharnou.devagent.task-output/1'} 'output artifact reference must bind to its content digest'
  $completeAfterInvalid=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
  Assert-GfxJournal ($completeAfterInvalid.recordCount -eq $completeBefore.recordCount) 'rejected output binding creates no completion event'
 $complete=Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 $outputSha -OutputBytes $outputBytes -OutputArtifactRef $outputRef -OutputByteLength $outputLength -OutputSchemaVersion 'sharnou.devagent.task-output/1'
 Assert-GfxJournal ($complete.status -eq 'APPENDED') 'completes task with output digest'
 $status=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($status.tasks[0].state -eq 'COMPLETED' -and $status.integrity -eq 'PASS') 'replay reconstructs completed state'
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
}finally{if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force}}
$module=[IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1'))
Assert-GfxJournal (-not($module -match '(?i)Start-Process|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|cmd\.exe|powershell\.exe|ProcessStartInfo')) 'module has no process/shell/network execution path'
$artifactTamperRoot=Join-Path $script:TestRoot 'artifact-tamper-state'
$null=Initialize-GfxTaskJournal -StateDirectory $artifactTamperRoot
$artifactTamperTask=New-GfxTestTaskFor -StateDirectory $artifactTamperRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -ScopeSha256 ('c'*64) -IdempotencyKey 'test/dga03/artifact-tamper'
$artifactTamperStatus=Get-GfxTaskJournalStatus -StateDirectory $artifactTamperRoot
$artifactTamperHash=$artifactTamperStatus.tasks[0].inputSha256
$artifactTamperPath=Join-Path (Join-Path $artifactTamperRoot 'artifacts') ($artifactTamperHash+'.blob')
$artifactTamperBytes=[IO.File]::ReadAllBytes($artifactTamperPath)
$artifactTamperBytes[0]=[byte]($artifactTamperBytes[0] -bxor 0x01)
Write-GfxTestBytes $artifactTamperPath $artifactTamperBytes
Assert-GfxThrows {Get-GfxTaskJournalStatus -StateDirectory $artifactTamperRoot} 'consumer re-hashes stored input artifact and rejects modified bytes'
Assert-GfxJournal ($module -match 'Flush\(\$true\)' -and $module -match '\[IO\.File\]::Move') 'persistence flushes temporary files before immutable rename'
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
if($script:Failed -ne 0){exit 1};exit 0) 'plans deterministic task identity'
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
  $completeBefore=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
  Assert-GfxThrows {Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 ('4'*64) -OutputArtifactRef ('sharnou-artifact://sha256/'+('5'*64)) -OutputByteLength 42 -OutputSchemaVersion 'sharnou.devagent.task-output/1'} 'output artifact reference must bind to its content digest'
  $completeAfterInvalid=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
  Assert-GfxJournal ($completeAfterInvalid.recordCount -eq $completeBefore.recordCount) 'rejected output binding creates no completion event'
  $complete=Complete-GfxTask -StateDirectory $script:JournalRootPath -TaskId $taskId -OutputSha256 ('4'*64) -OutputArtifactRef ('sharnou-artifact://sha256/'+('4'*64)) -OutputByteLength 42 -OutputSchemaVersion 'sharnou.devagent.task-output/1'
 Assert-GfxJournal ($complete.status -eq 'APPENDED') 'completes task with output digest'
 $status=Get-GfxTaskJournalStatus -StateDirectory $script:JournalRootPath
 Assert-GfxJournal ($status.tasks[0].state -eq 'COMPLETED' -and $status.integrity -eq 'PASS') 'replay reconstructs completed state'
  Assert-GfxJournal ($status.tasks[0].outputArtifactRef -ceq ('sharnou-artifact://sha256/'+('4'*64)) -and $status.tasks[0].outputByteLength -eq 42 -and $status.tasks[0].outputSchemaVersion -ceq 'sharnou.devagent.task-output/1') 'replayed completion retains immutable output reference, length and schema version'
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
}finally{if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force}}
$module=[IO.File]::ReadAllText((Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1'))
Assert-GfxJournal (-not($module -match '(?i)Start-Process|Invoke-Expression|Invoke-WebRequest|Invoke-RestMethod|cmd\.exe|powershell\.exe|ProcessStartInfo')) 'module has no process/shell/network execution path'
Assert-GfxJournal ($module -match 'Flush\(\$true\)' -and $module -match '\[IO\.File\]::Move') 'persistence flushes temporary files before immutable rename'
$schemaRoot=Join-Path $root 'Schemas\DevAgent'
$journalBodySchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskJournalRecordBody.v1.schema.json'))) -ErrorAction Stop
$checkpointBodySchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskCheckpointBody.v1.schema.json'))) -ErrorAction Stop
$eventPayloadSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskEventPayload.v1.schema.json'))) -ErrorAction Stop
$checkpointStateSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskCheckpointState.v1.schema.json'))) -ErrorAction Stop
$cliResultSchema=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $schemaRoot 'GfxTaskJournalCliResult.v1.schema.json'))) -ErrorAction Stop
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
$journalRequired=@($journalBodySchema.required)
Assert-GfxJournal ($journalRequired.Count -eq 10 -and $journalRequired -contains 'payloadBase64' -and $journalRequired -contains 'previousRecordSha256') 'journal inner-body schema binds payload and predecessor identity'
$checkpointRequired=@($checkpointBodySchema.required)
Assert-GfxJournal ($checkpointRequired.Count -eq 9 -and $checkpointRequired -contains 'stateSchemaVersion' -and $checkpointRequired -contains 'stateBase64' -and $checkpointRequired -contains 'stateSha256') 'checkpoint inner-body schema binds state version, bytes and digest'
$cliRequired=@($cliResultSchema.required)
Assert-GfxJournal ($cliRequired.Count -eq 6 -and $cliRequired -contains 'operation' -and $cliRequired -contains 'result' -and $cliRequired -contains 'error') 'CLI result schema requires operation, result and error slots'
Write-Host ''
Write-Host ("DGA-0.3 journal tests: {0} passed; {1} failed; {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){exit 1};exit 0