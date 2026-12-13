Set-StrictMode -Version 2.0
$script:GfxJournalSchema='sharnou.devagent.task-journal/1'
$script:GfxRecordSchema='sharnou.devagent.task-journal-record/1'
$script:GfxCheckpointSchema='sharnou.devagent.task-checkpoint/1'
$script:GfxCheckpointStateSchema='sharnou.devagent.gfx-checkpoint-state/1'
$script:GfxZeroSha256='0000000000000000000000000000000000000000000000000000000000000000'
$script:GfxMaxRecordBytes=262144
$script:GfxMaxCheckpointBytes=1048576
$script:GfxMaxJournalRecords=200000
$script:GfxMaxArtifactBytes=16777216
$script:GfxMaxArtifactCount=4096
$script:GfxMaxArtifactStoreBytes=1073741824
$script:GfxArtifactDescriptorSchema='sharnou.devagent.artifact-descriptor/1'
$script:GfxUtf8=New-Object System.Text.UTF8Encoding($false,$true)

function Get-GfxNames { param($Object) if($null -eq $Object){return @()};return @($Object.PSObject.Properties|ForEach-Object{[string]$_.Name}) }
function Assert-GfxObject {
 param($Object,[string[]]$Expected,[string]$Path)
 if($null -eq $Object -or $Object -is [string] -or $Object -is [System.Array]){throw "$Path must be a JSON object."}
 $actual=Get-GfxNames $Object
 foreach($n in $Expected){if($actual -cnotcontains $n){throw "$Path is missing '$n'."}}
 foreach($n in $actual){if($Expected -cnotcontains $n){throw "$Path contains unsupported '$n'."}}
}
function ConvertTo-GfxHex { param([byte[]]$Bytes) return ([BitConverter]::ToString($Bytes).Replace('-','').ToLowerInvariant()) }
function Get-GfxSha256 { param([byte[]]$Bytes) $sha=[Security.Cryptography.SHA256]::Create();try{return (ConvertTo-GfxHex ($sha.ComputeHash($Bytes)))}finally{$sha.Dispose()} }
function ConvertTo-GfxBytes { param([string]$Text) return $script:GfxUtf8.GetBytes($Text) }
function ConvertFrom-GfxBytes { param([byte[]]$Bytes) return $script:GfxUtf8.GetString($Bytes) }
function Assert-GfxUniqueJsonElement {
 param([System.Text.Json.JsonElement]$Element,[int]$Depth=0,[string]$Path='$')
 if($Depth -gt 12){throw "JSON nesting exceeds the supported depth at $Path."}
 if($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object){
  $seen=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
  $seenIgnoreCase=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
  foreach($property in $Element.EnumerateObject()){
   if(-not $seen.Add($property.Name)){throw "Duplicate JSON property '$($property.Name)' at $Path."}
   if(-not $seenIgnoreCase.Add($property.Name)){throw "Case-colliding JSON property '$($property.Name)' at $Path."}
   Assert-GfxUniqueJsonElement $property.Value ($Depth+1) ($Path+'.'+$property.Name)
  }
 }
 elseif($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array){
  $index=0
  foreach($item in $Element.EnumerateArray()){
   Assert-GfxUniqueJsonElement $item ($Depth+1) ($Path+'['+$index+']')
   $index++
  }
 }
}
function ConvertFrom-GfxStrictJsonText {
 param([Parameter(Mandatory=$true)][string]$Text,[int]$MaximumBytes=1048576)
 if($Text.Length -gt 0 -and $Text[0] -eq [char]0xFEFF){throw 'UTF-8 BOM is forbidden in JSON input.'}
 if($Text.IndexOf([char]0) -ge 0){throw 'NUL is forbidden in JSON input.'}
 $bytes=ConvertTo-GfxBytes $Text
 if($bytes.Length -gt $MaximumBytes){throw "JSON input exceeds $MaximumBytes bytes."}
 $options=[System.Text.Json.JsonDocumentOptions]::new()
 $options.AllowTrailingCommas=$false
 $options.CommentHandling=[System.Text.Json.JsonCommentHandling]::Disallow
 $options.MaxDepth=12
 $document=$null
 try{
  $document=[System.Text.Json.JsonDocument]::Parse($Text,$options)
  Assert-GfxUniqueJsonElement $document.RootElement 0 '$'
 }finally{
  if($null -ne $document){$document.Dispose()}
 }
 return ,(ConvertFrom-Json -InputObject $Text -ErrorAction Stop)
}
function Test-GfxSha256 { param([string]$Value) return ($Value -cmatch '^[0-9a-f]{64}$') }
function Assert-GfxArtifactBinding {
 param([string]$Reference,[string]$Sha256,[long]$ByteLength,[string]$SchemaVersion,[string]$Boundary)
 $match=[regex]::Match($Reference,'^sharnou-artifact://sha256/([0-9a-f]{64})$')
 if(-not $match.Success -or $match.Groups[1].Value -cne $Sha256){throw "$Boundary artifact reference is not bound to its SHA-256."}
 if($ByteLength -lt 0 -or $ByteLength -gt $script:GfxMaxArtifactBytes){throw "$Boundary artifact byte length is outside the 0..16 MiB contract."}
 if($SchemaVersion -cnotmatch '^sharnou[.][A-Za-z0-9._-]{1,96}/[1-9][0-9]{0,3}$'){throw ('Invalid '+$Boundary+' artifact schema version.')}
}
function Get-GfxArtifactFilePaths {
 param($Paths,[string]$Sha256)
 if(-not(Test-GfxSha256 $Sha256)){throw 'Artifact SHA-256 is malformed.'}
 return [pscustomobject][ordered]@{
  blob=[IO.Path]::Combine($Paths.artifacts,($Sha256+'.blob'))
  descriptor=[IO.Path]::Combine($Paths.artifacts,($Sha256+'.json'))
 }
}
function Resolve-GfxArtifactUnlocked {
 param($Paths,[string]$Reference,[string]$Sha256,[long]$ByteLength,[string]$SchemaVersion,[string]$Boundary)
 Assert-GfxArtifactBinding $Reference $Sha256 $ByteLength $SchemaVersion $Boundary
 $artifactPaths=Get-GfxArtifactFilePaths $Paths $Sha256
 if(-not(Test-Path -LiteralPath $artifactPaths.blob -PathType Leaf)){throw "$Boundary artifact bytes are missing: $Sha256"}
 if(-not(Test-Path -LiteralPath $artifactPaths.descriptor -PathType Leaf)){throw "$Boundary artifact descriptor is missing: $Sha256"}
 $descriptorItem=Get-Item -LiteralPath $artifactPaths.descriptor -Force
 if(($descriptorItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "$Boundary artifact descriptor is a reparse point."}
 $descriptor=Read-GfxJsonFile $artifactPaths.descriptor 16384
 Assert-GfxObject $descriptor @('schemaVersion','sha256','byteLength','artifactSchemaVersion','createdAtUtc') 'artifact descriptor'
 if($descriptor.schemaVersion -cne $script:GfxArtifactDescriptorSchema -or $descriptor.sha256 -cne $Sha256 -or [long]$descriptor.byteLength -ne $ByteLength -or $descriptor.artifactSchemaVersion -cne $SchemaVersion){throw "$Boundary artifact descriptor does not match the journal contract."}
 $blobItem=Get-Item -LiteralPath $artifactPaths.blob -Force
 if(($blobItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "$Boundary artifact bytes are a reparse point."}
 if($blobItem.Length -ne $ByteLength -or $blobItem.Length -gt $script:GfxMaxArtifactBytes){throw "$Boundary artifact byte length mismatch or limit exceeded."}
 $bytes=[IO.File]::ReadAllBytes($artifactPaths.blob)
 if($bytes.Length -ne $ByteLength -or (Get-GfxSha256 $bytes) -cne $Sha256){throw "$Boundary artifact content SHA-256/length mismatch."}
 return [pscustomobject][ordered]@{reference=$Reference;sha256=$Sha256;byteLength=$ByteLength;schemaVersion=$SchemaVersion;bytes=[byte[]]$bytes}
}
function Write-GfxArtifactUnlocked {
 param($Paths,[byte[]]$Bytes,[string]$ExpectedSha256,[long]$ExpectedByteLength,[string]$SchemaVersion,[string]$Boundary)
 if($null -eq $Bytes){throw "$Boundary artifact bytes are required."}
 if($Bytes.Length -gt $script:GfxMaxArtifactBytes){throw "$Boundary artifact exceeds the 16 MiB limit."}
 if($Bytes.Length -ne $ExpectedByteLength){throw "$Boundary artifact byte length does not match the supplied bytes."}
 if((Get-GfxSha256 $Bytes) -cne $ExpectedSha256){throw "$Boundary artifact bytes do not match the supplied SHA-256."}
 $reference='sharnou-artifact://sha256/'+$ExpectedSha256
 Assert-GfxArtifactBinding $reference $ExpectedSha256 $ExpectedByteLength $SchemaVersion $Boundary
 $artifactPaths=Get-GfxArtifactFilePaths $Paths $ExpectedSha256
 if(Test-Path -LiteralPath $artifactPaths.blob -PathType Leaf){
  $existingItem=Get-Item -LiteralPath $artifactPaths.blob -Force
  if(($existingItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "$Boundary artifact destination is a reparse point."}
  $existingBytes=[IO.File]::ReadAllBytes($artifactPaths.blob)
  if($existingBytes.Length -ne $Bytes.Length -or (Get-GfxSha256 $existingBytes) -cne $ExpectedSha256){throw "$Boundary content-addressed artifact collision/corruption."}
 } else {
  Write-GfxImmutableFile $artifactPaths.blob $Bytes
 }
 if(Test-Path -LiteralPath $artifactPaths.descriptor -PathType Leaf){
  $existingDescriptor=Read-GfxJsonFile $artifactPaths.descriptor 16384
  Assert-GfxObject $existingDescriptor @('schemaVersion','sha256','byteLength','artifactSchemaVersion','createdAtUtc') 'artifact descriptor'
  if($existingDescriptor.schemaVersion -cne $script:GfxArtifactDescriptorSchema -or $existingDescriptor.sha256 -cne $ExpectedSha256 -or [long]$existingDescriptor.byteLength -ne $ExpectedByteLength -or $existingDescriptor.artifactSchemaVersion -cne $SchemaVersion){throw "$Boundary artifact descriptor conflicts with the requested content."}
 } else {
  $descriptor=[pscustomobject][ordered]@{schemaVersion=$script:GfxArtifactDescriptorSchema;sha256=$ExpectedSha256;byteLength=$ExpectedByteLength;artifactSchemaVersion=$SchemaVersion;createdAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
  Write-GfxImmutableFile $artifactPaths.descriptor (ConvertTo-GfxBytes (ConvertTo-GfxJson $descriptor 4))
 }
 return (Resolve-GfxArtifactUnlocked $Paths $reference $ExpectedSha256 $ExpectedByteLength $SchemaVersion $Boundary)
}
function Get-GfxStableId { param([string]$Prefix,[string]$Value) $h=Get-GfxSha256 (ConvertTo-GfxBytes $Value);return ($Prefix+$h.Substring(0,32)) }
function ConvertTo-GfxJson {
 param($Value,[int]$Depth=12)
 $warnings=@()
 $json=ConvertTo-Json -InputObject $Value -Depth $Depth -Compress -WarningVariable warnings -WarningAction SilentlyContinue
 if(@($warnings).Count -gt 0){throw "JSON serialization emitted a warning; refusing possible depth truncation: $($warnings[0].Message)"}
 $null=ConvertFrom-GfxStrictJsonText -Text $json -MaximumBytes 1048576
 return [string]$json
}
function Assert-GfxIdempotencyKey { param([string]$Key) if([string]::IsNullOrWhiteSpace($Key) -or $Key.Length -gt 240 -or $Key -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:/+|=-]{0,239}$'){throw 'Idempotency key must be 1-240 safe ASCII characters.'} }
function Test-GfxSensitiveNames {
 param($Value,[int]$Depth=0)
 if($Depth -gt 12){throw 'Checkpoint object nesting exceeds the supported depth.'}
 if($null -eq $Value){return $false}
 if($Value -is [System.Array]){foreach($item in $Value){if(Test-GfxSensitiveNames $item ($Depth+1)){return $true}};return $false}
 if($Value -is [string] -or $Value.GetType().IsValueType){return $false}
 if($Value -is [System.Collections.IDictionary]){foreach($key in $Value.Keys){if([string]$key -match '(?i)(password|secret|token|credential|private.?key|api.?key|authorization)'){return $true};if(Test-GfxSensitiveNames $Value[$key] ($Depth+1)){return $true}};return $false}
 foreach($property in $Value.PSObject.Properties){if($property.Name -match '(?i)(password|secret|token|credential|private.?key|api.?key|authorization)'){return $true};if(Test-GfxSensitiveNames $property.Value ($Depth+1)){return $true}}
 return $false
}
function Get-GfxStatePaths {
 param([string]$StateDirectory)
 if ([string]::IsNullOrWhiteSpace($StateDirectory)) { throw 'StateDirectory is required.' }
 if (-not [IO.Path]::IsPathRooted($StateDirectory)) { throw 'StateDirectory must be absolute.' }
 if ($StateDirectory.Length -ge 2 -and $StateDirectory[0] -eq [char]92 -and $StateDirectory[1] -eq [char]92) {
  throw 'StateDirectory must use a local filesystem path.'
 }
 $root = [IO.Path]::GetFullPath($StateDirectory)
 return [pscustomobject][ordered]@{
  root = $root
  journal = [IO.Path]::Combine($root, 'journal')
  checkpoints = [IO.Path]::Combine($root, 'checkpoints')
  artifacts = [IO.Path]::Combine($root, 'artifacts')
 }
}
function Assert-GfxDirectory {
 param([string]$Path)
 $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
 if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Reparse-point state directory is not permitted: $Path"}
 if(-not $item.PSIsContainer){throw "State path is not a directory: $Path"}
}
function Ensure-GfxDirectories {
 param($Paths)
 foreach($p in @($Paths.root,$Paths.journal,$Paths.checkpoints,$Paths.artifacts)){if(-not(Test-Path -LiteralPath $p)){$null=[IO.Directory]::CreateDirectory($p)};Assert-GfxDirectory $p}
}
function Enter-GfxLock {
 param([string]$Root)
 $norm=$Root.TrimEnd([IO.Path]::DirectorySeparatorChar).ToLowerInvariant()
 $name='Local\Sharnou.GfxTaskJournal.'+(Get-GfxSha256 (ConvertTo-GfxBytes $norm)).Substring(0,40)
 $mutex=New-Object System.Threading.Mutex($false,$name);$acquired=$false
 try{try{$acquired=$mutex.WaitOne(15000)}catch [System.Threading.AbandonedMutexException]{$acquired=$true};if(-not $acquired){throw 'Timed out waiting for the task journal lock.'};return $mutex}catch{$mutex.Dispose();throw}
}
function Exit-GfxLock { param([System.Threading.Mutex]$Mutex) if($null -ne $Mutex){try{$Mutex.ReleaseMutex()}finally{$Mutex.Dispose()}} }
function Write-GfxImmutableFile {
 param([string]$Path,[byte[]]$Bytes)
 $dir=[IO.Path]::GetDirectoryName($Path);$temp=[IO.Path]::Combine($dir,('.pending-'+[Guid]::NewGuid().ToString('N')+'.tmp'));$stream=$null
 try{$stream=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$stream.Write($Bytes,0,$Bytes.Length);$stream.Flush($true);$stream.Dispose();$stream=$null;[IO.File]::Move($temp,$Path)}
 catch{if($null -ne $stream){$stream.Dispose()};if(Test-Path -LiteralPath $temp){try{[IO.File]::Delete($temp)}catch{}};throw}
}
function Read-GfxJsonFile {
 param([string]$Path,[int]$MaximumBytes)
 if(-not(Test-Path -LiteralPath $Path -PathType Leaf)){throw "Required immutable file is missing: $Path"}
 $item=Get-Item -LiteralPath $Path;if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Reparse-point journal files are not permitted: $Path"};if($item.Length -gt $MaximumBytes){throw "Immutable file exceeds $MaximumBytes bytes: $Path"}
 $bytes=[IO.File]::ReadAllBytes($Path)
 if($bytes.Length -gt $MaximumBytes){throw "Immutable file exceeds $MaximumBytes bytes: $Path"}
 if($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF){throw "UTF-8 BOM is forbidden: $Path"}
 if($bytes -contains [byte]0){throw "NUL byte is forbidden: $Path"}
 $text=ConvertFrom-GfxBytes $bytes
 return (ConvertFrom-GfxStrictJsonText -Text $text -MaximumBytes $MaximumBytes)
}

function Get-GfxCheckpointFile {
 param($Paths,[string]$FileName,[string]$TaskId,[int]$Sequence,[string]$JournalId,[string]$ExpectedPreviousHash)
 $expected='{0}.{1:D6}.checkpoint.json' -f $TaskId,$Sequence
 if($FileName -cne $expected){throw 'Checkpoint filename does not match its task/sequence.'}
 $path=[IO.Path]::Combine($Paths.checkpoints,$expected)
 $outer=Read-GfxJsonFile $path $script:GfxMaxCheckpointBytes
 Assert-GfxObject $outer @('body','checkpointSha256') 'checkpoint envelope'
 if($outer.body -isnot [string] -or -not(Test-GfxSha256 ([string]$outer.checkpointSha256))){throw 'Checkpoint envelope is malformed.'}
 if((Get-GfxSha256 (ConvertTo-GfxBytes ([string]$outer.body))) -cne [string]$outer.checkpointSha256){throw 'Checkpoint body SHA-256 mismatch.'}
 $body=ConvertFrom-GfxStrictJsonText -Text ([string]$outer.body) -MaximumBytes $script:GfxMaxCheckpointBytes
 Assert-GfxObject $body @('schemaVersion','journalId','taskId','checkpointSequence','createdAtUtc','stateSchemaVersion','previousCheckpointSha256','stateBase64','stateSha256') 'checkpoint body'
 if($body.schemaVersion -cne $script:GfxCheckpointSchema -or $body.stateSchemaVersion -cne $script:GfxCheckpointStateSchema -or $body.journalId -cne $JournalId -or $body.taskId -cne $TaskId){throw 'Checkpoint identity/schema mismatch.'}
 if([long]$body.checkpointSequence -ne $Sequence -or $body.previousCheckpointSha256 -cne $ExpectedPreviousHash){throw 'Checkpoint sequence/predecessor mismatch.'}
 if(-not(Test-GfxSha256 ([string]$body.stateSha256))){throw 'Checkpoint state hash is malformed.'}
 try{$stateBytes=[Convert]::FromBase64String([string]$body.stateBase64)}catch{throw 'Checkpoint state Base64 is invalid.'}
 if($stateBytes.Length -gt 262144){throw 'Decoded checkpoint state exceeds 256 KiB.'}
 if((Get-GfxSha256 $stateBytes) -cne [string]$body.stateSha256){throw 'Checkpoint state SHA-256 mismatch.'}
 $stateText=ConvertFrom-GfxBytes $stateBytes
 $state=ConvertFrom-GfxStrictJsonText -Text $stateText -MaximumBytes 262144
 Assert-GfxObject $state @('schemaVersion','state') 'checkpoint state envelope'
 if($state.schemaVersion -cne $body.stateSchemaVersion -or $null -eq $state.state -or $state.state -is [string] -or $state.state -is [System.Array] -or $state.state.GetType().IsValueType){throw 'Checkpoint state envelope/schema is invalid.'}
 if(Test-GfxSensitiveNames $state.state){throw 'Checkpoint state contains a prohibited credential/secret property name.'}
 return [pscustomobject][ordered]@{fileName=$expected;checkpointSha256=[string]$outer.checkpointSha256;stateSha256=[string]$body.stateSha256;stateSchemaVersion=[string]$state.schemaVersion;previousCheckpointSha256=[string]$body.previousCheckpointSha256;checkpointSequence=$Sequence;state=$state.state}
}

function Assert-GfxTransition {
 param($Store,[string]$EventType,$TaskId,$Payload)
 if($EventType -eq 'JournalCreated'){
  if($Store.records.Count -ne 0 -or $null -ne $TaskId){throw 'JournalCreated is valid only as the first event.'}
  Assert-GfxObject $Payload @('campaignId','purpose') 'JournalCreated payload'
  if($Payload.campaignId -cne 'sharnou.graphics-compiler' -or $Payload.purpose -cne 'durable_gfx_campaign_execution'){throw 'Journal genesis identity/purpose is invalid.'}
  return
 }
 if(-not $Store.initialized){throw 'Journal is not initialized.'}
 if($EventType -eq 'TaskPlanned'){
  if($null -eq $TaskId -or $Store.tasks.ContainsKey([string]$TaskId)){throw 'Task ID is null or already exists.'}
  if($TaskId -cnotmatch '^t[0-9a-f]{32}$'){throw 'Task ID is malformed.'}
  Assert-GfxObject $Payload @('milestoneId','taskKind','inputSha256','inputArtifactRef','inputByteLength','inputSchemaVersion','scopeSha256','attempt') 'TaskPlanned payload'
  if([string]$Payload.milestoneId -cnotmatch '^GFX-(0\.[1-8]|A\.[1-3]|EVOL-[A-Za-z0-9.-]{1,32})$'){throw 'Milestone ID is invalid.'}
  if(@('research','design','implementation','validation','qualification','review','documentation') -cnotcontains [string]$Payload.taskKind){throw 'Task kind is invalid.'}
  if(-not(Test-GfxSha256 ([string]$Payload.inputSha256)) -or -not(Test-GfxSha256 ([string]$Payload.scopeSha256))){throw 'Task input/scope digest is invalid.'}
  if($Payload.inputByteLength -isnot [int] -and $Payload.inputByteLength -isnot [long]){throw 'Task input byte length must be an integer.'}
  Assert-GfxArtifactBinding ([string]$Payload.inputArtifactRef) ([string]$Payload.inputSha256) ([long]$Payload.inputByteLength) ([string]$Payload.inputSchemaVersion) 'Input'
  $null=Resolve-GfxArtifactUnlocked $Store.paths ([string]$Payload.inputArtifactRef) ([string]$Payload.inputSha256) ([long]$Payload.inputByteLength) ([string]$Payload.inputSchemaVersion) 'Input'
  if(($Payload.attempt -isnot [int] -and $Payload.attempt -isnot [long]) -or $Payload.attempt -lt 1 -or $Payload.attempt -gt 3){throw 'Task attempt must be an integer from 1 through 3.'}
  return
 }
 if([string]::IsNullOrWhiteSpace([string]$TaskId) -or -not $Store.tasks.ContainsKey([string]$TaskId)){throw "Event '$EventType' references unknown task."}
 $task=$Store.tasks[[string]$TaskId]
 switch($EventType){
  'TaskStarted' {Assert-GfxObject $Payload @('sessionId') 'TaskStarted payload';if($task.state -ne 'PLANNED'){throw "Cannot start task in state $($task.state)."};if([string]$Payload.sessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}}
  'TaskCheckpointed' {
   Assert-GfxObject $Payload @('checkpointFileName','checkpointSequence','checkpointSha256','checkpointStateSha256','previousCheckpointSha256') 'TaskCheckpointed payload'
   if($task.state -ne 'RUNNING'){throw "Cannot checkpoint task in state $($task.state)."}
   if([long]$Payload.checkpointSequence -ne ($task.checkpointSequence+1)){throw 'Checkpoint sequence is not contiguous.'}
   if(-not(Test-GfxSha256 ([string]$Payload.checkpointSha256)) -or -not(Test-GfxSha256 ([string]$Payload.checkpointStateSha256))){throw 'Checkpoint digest invalid.'}
   if($Payload.previousCheckpointSha256 -cne $task.checkpointSha256){throw 'Checkpoint predecessor mismatch.'}
   $cp=Get-GfxCheckpointFile $Store.paths ([string]$Payload.checkpointFileName) ([string]$TaskId) ([int]$Payload.checkpointSequence) $Store.journalId ([string]$Payload.previousCheckpointSha256)
   if($cp.checkpointSha256 -cne [string]$Payload.checkpointSha256 -or $cp.stateSha256 -cne [string]$Payload.checkpointStateSha256){throw 'Checkpoint file/event digest mismatch.'}
  }
  'TaskInterrupted' {Assert-GfxObject $Payload @('reasonCode','lastCheckpointSha256') 'TaskInterrupted payload';if($task.state -ne 'RUNNING' -or $Payload.reasonCode -cne 'HOST_RESTART'){throw 'Only RUNNING tasks can be interrupted for host restart.'};if($Payload.lastCheckpointSha256 -cne $task.checkpointSha256){throw 'Interruption checkpoint mismatch.'}}
  'TaskResumed' {Assert-GfxObject $Payload @('sessionId','checkpointSha256') 'TaskResumed payload';if($task.state -ne 'INTERRUPTED'){throw "Cannot resume task in state $($task.state)."};if([string]$Payload.sessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'Resume session ID invalid.'};if($Payload.checkpointSha256 -cne $task.checkpointSha256){throw 'Resume checkpoint is not latest.'}}
  'TaskCompleted' {
   Assert-GfxObject $Payload @('outputSha256','outputArtifactRef','outputByteLength','outputSchemaVersion') 'TaskCompleted payload'
   if($task.state -ne 'RUNNING' -or -not(Test-GfxSha256 ([string]$Payload.outputSha256))){throw 'Task completion state/output digest invalid.'}
   if($Payload.outputByteLength -isnot [int] -and $Payload.outputByteLength -isnot [long]){throw 'Task output byte length must be an integer.'}
   Assert-GfxArtifactBinding ([string]$Payload.outputArtifactRef) ([string]$Payload.outputSha256) ([long]$Payload.outputByteLength) ([string]$Payload.outputSchemaVersion) 'Output'
   $null=Resolve-GfxArtifactUnlocked $Store.paths ([string]$Payload.outputArtifactRef) ([string]$Payload.outputSha256) ([long]$Payload.outputByteLength) ([string]$Payload.outputSchemaVersion) 'Output'
  }
  'TaskFailed' {Assert-GfxObject $Payload @('failureCode','retryable') 'TaskFailed payload';if(@('RUNNING','INTERRUPTED') -cnotcontains [string]$task.state){throw "Cannot fail task in state $($task.state)."};if(@('EVIDENCE_MISSING','VALIDATION_FAILED','RESOURCE_LIMIT','DEPENDENCY_BLOCKED','REPAIR_LIMIT_REACHED','INTERNAL_ERROR') -cnotcontains [string]$Payload.failureCode){throw 'Failure code invalid.'};if($Payload.retryable -isnot [bool]){throw 'retryable must be Boolean.'}}
  'TaskCancelled' {Assert-GfxObject $Payload @('reasonCode') 'TaskCancelled payload';if(@('PLANNED','RUNNING','INTERRUPTED') -cnotcontains [string]$task.state){throw "Cannot cancel task in state $($task.state)."};if(@('OWNER_REQUEST','CAMPAIGN_PAUSED','PREDEQUISITE_REVOKED') -cnotcontains [string]$Payload.reasonCode){throw 'Cancellation reason invalid.'}}
  default {throw "Unsupported journal event type: $EventType"}
 }
}

function Apply-GfxEvent {
 param($Store,$Body,$Payload)
 $type=[string]$Body.eventType;$taskId=$Body.taskId
 if($type -eq 'JournalCreated'){Assert-GfxTransition $Store $type $null $Payload;$Store.initialized=$true;$Store.journalId=[string]$Body.journalId;return}
 Assert-GfxTransition $Store $type $taskId $Payload
 if($type -eq 'TaskPlanned'){
  $Store.tasks[[string]$taskId]=@{taskId=[string]$taskId;milestoneId=[string]$Payload.milestoneId;taskKind=[string]$Payload.taskKind;inputSha256=[string]$Payload.inputSha256;inputArtifactRef=[string]$Payload.inputArtifactRef;inputByteLength=[long]$Payload.inputByteLength;inputSchemaVersion=[string]$Payload.inputSchemaVersion;outputSha256=$null;outputArtifactRef=$null;outputByteLength=$null;outputSchemaVersion=$null;scopeSha256=[string]$Payload.scopeSha256;attempt=[int]$Payload.attempt;state='PLANNED';checkpointSequence=0;checkpointSha256=$script:GfxZeroSha256;previousCheckpointSha256=$script:GfxZeroSha256;checkpointFileName=$null;lastEventSequence=[long]$Body.sequence;lastEventType=$type}
  return
 }
 $task=$Store.tasks[[string]$taskId]
 switch($type){
  'TaskStarted' {$task.state='RUNNING';$task.sessionId=[string]$Payload.sessionId}
  'TaskCheckpointed' {$task.checkpointSequence=[int]$Payload.checkpointSequence;$task.previousCheckpointSha256=[string]$Payload.previousCheckpointSha256;$task.checkpointSha256=[string]$Payload.checkpointSha256;$task.checkpointFileName=[string]$Payload.checkpointFileName}
  'TaskInterrupted' {$task.state='INTERRUPTED'}
  'TaskResumed' {$task.state='RUNNING';$task.sessionId=[string]$Payload.sessionId}
  'TaskCompleted' {$task.state='COMPLETED';$task.outputSha256=[string]$Payload.outputSha256;$task.outputArtifactRef=[string]$Payload.outputArtifactRef;$task.outputByteLength=[long]$Payload.outputByteLength;$task.outputSchemaVersion=[string]$Payload.outputSchemaVersion}
  'TaskFailed' {$task.state='FAILED';$task.failureCode=[string]$Payload.failureCode;$task.retryable=[bool]$Payload.retryable}
  'TaskCancelled' {$task.state='CANCELLED';$task.cancelReason=[string]$Payload.reasonCode}
 }
 $task.lastEventSequence=[long]$Body.sequence;$task.lastEventType=$type
}

function Read-GfxJournalUnlocked {
 param($Paths)
 Ensure-GfxDirectories $Paths
 $files=@(Get-ChildItem -LiteralPath $Paths.journal -Filter '*.json' -File|Sort-Object Name)
 if($files.Count -gt $script:GfxMaxJournalRecords){throw 'Journal exceeds maximum record count.'}
 $store=@{paths=$Paths;initialized=$false;journalId=$null;records=(New-Object System.Collections.ArrayList);tasks=@{};idempotency=@{};referencedCheckpoints=@{};referencedArtifacts=@{};lastRecordSha256=$script:GfxZeroSha256}
 $expected=[long]1;$previous=$script:GfxZeroSha256;$journalId=$null
 foreach($file in $files){
  if($file.Name -cnotmatch '^([0-9]{12})_(e[0-9a-f]{32})\.json$'){throw "Unexpected journal record filename: $($file.Name)"}
  $outer=Read-GfxJsonFile $file.FullName $script:GfxMaxRecordBytes
  Assert-GfxObject $outer @('body','recordSha256') 'journal envelope'
  if($outer.body -isnot [string] -or -not(Test-GfxSha256 ([string]$outer.recordSha256))){throw "Malformed journal envelope: $($file.Name)"}
  $bodyText=[string]$outer.body;$recordHash=Get-GfxSha256 (ConvertTo-GfxBytes $bodyText)
  if($recordHash -cne [string]$outer.recordSha256){throw "Journal record hash mismatch: $($file.Name)"}
  $body=ConvertFrom-GfxStrictJsonText -Text $bodyText -MaximumBytes $script:GfxMaxRecordBytes
  Assert-GfxObject $body @('schemaVersion','journalId','sequence','eventId','idempotencyKey','taskId','eventType','occurredAtUtc','previousRecordSha256','payloadBase64') 'journal body'
  if($body.schemaVersion -cne $script:GfxRecordSchema){throw 'Unsupported record schema.'}
  if([long]$body.sequence -ne $expected){throw "Journal sequence gap at $($file.Name)."}
  if($file.Name -cne ('{0:D12}_{1}.json' -f [long]$body.sequence,[string]$body.eventId)){throw 'Journal filename/body mismatch.'}
  if($body.previousRecordSha256 -cne $previous){throw "Journal hash-chain mismatch at record $expected."}
  if ([string]$body.journalId -cnotmatch '^[0-9a-f]{32}$') { throw 'Journal ID format is invalid.' }
  if([string]$body.eventId -cnotmatch '^e[0-9a-f]{32}$'){throw 'Event ID malformed.'}
  Assert-GfxIdempotencyKey ([string]$body.idempotencyKey)
  if($body.eventId -cne (Get-GfxStableId 'e' ('event:'+[string]$body.idempotencyKey))){throw 'Event ID is inconsistent with idempotency key.'}
  $parsedTime=[DateTimeOffset]::MinValue
  if($body.occurredAtUtc -is [DateTime]){$parsedTime=[DateTimeOffset]::new(([DateTime]$body.occurredAtUtc).ToUniversalTime())}
  elseif(-not [DateTimeOffset]::TryParse([string]$body.occurredAtUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$parsedTime)){throw 'Journal timestamp invalid.'}
  try{$payloadBytes=[Convert]::FromBase64String([string]$body.payloadBase64)}catch{throw 'Journal payload Base64 invalid.'}
  if($payloadBytes.Length -gt 32768){throw 'Decoded journal payload exceeds 32 KiB.'}
  $payloadText=ConvertFrom-GfxBytes $payloadBytes
  $payload=ConvertFrom-GfxStrictJsonText -Text $payloadText -MaximumBytes 32768
  if($store.idempotency.ContainsKey([string]$body.idempotencyKey)){throw 'Duplicate journal idempotency key.'}
  if($body.eventType -eq 'JournalCreated'){if($expected -ne 1 -or $body.idempotencyKey -cne 'journal-created/v1'){throw 'JournalCreated must be first.'}}elseif(-not $store.initialized){throw 'Journal event precedes genesis.'}
  if($body.eventType -eq 'TaskPlanned' -and $body.taskId -cne (Get-GfxStableId 't' ([string]$body.idempotencyKey))){throw 'Task ID is not derived from plan idempotency key.'}
  Apply-GfxEvent $store $body $payload
  if($body.eventType -eq 'TaskCheckpointed'){$store.referencedCheckpoints[[string]$payload.checkpointFileName]=$true}
  if($body.eventType -eq 'TaskPlanned'){$store.referencedArtifacts[[string]$payload.inputSha256]=$true}
  if($body.eventType -eq 'TaskCompleted'){$store.referencedArtifacts[[string]$payload.outputSha256]=$true}
  $store.idempotency[[string]$body.idempotencyKey]=@{eventType=[string]$body.eventType;taskId=[string]$body.taskId;payloadBase64=[string]$body.payloadBase64;sequence=[long]$body.sequence;recordSha256=$recordHash;eventId=[string]$body.eventId}
  $null=$store.records.Add([pscustomobject][ordered]@{sequence=[long]$body.sequence;eventId=[string]$body.eventId;eventType=[string]$body.eventType;taskId=[string]$body.taskId;idempotencyKey=[string]$body.idempotencyKey;recordSha256=$recordHash})
  $previous=$recordHash;$expected++
 }
 if($files.Count -gt 0){if(-not $store.initialized){throw 'Journal exists but genesis record is missing.'};$store.lastRecordSha256=$previous}
 return $store
}
function Add-GfxJournalRecordUnlocked {
 param($Store,[string]$EventType,$TaskId,$Payload,[string]$IdempotencyKey)
 Assert-GfxIdempotencyKey $IdempotencyKey
 if($Store.idempotency.ContainsKey($IdempotencyKey)){throw 'Internal duplicate idempotency key; resolve before append.'}
 Assert-GfxTransition $Store $EventType $TaskId $Payload
 $eventId=Get-GfxStableId 'e' ('event:'+$IdempotencyKey)
 $payloadBytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $Payload 12)
 if($payloadBytes.Length -gt 32768){throw 'Event payload exceeds 32 KiB.'}
 $body=[pscustomobject][ordered]@{schemaVersion=$script:GfxRecordSchema;journalId=[string]$Store.journalId;sequence=([long]$Store.records.Count+1);eventId=$eventId;idempotencyKey=$IdempotencyKey;taskId=$TaskId;eventType=$EventType;occurredAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);previousRecordSha256=[string]$Store.lastRecordSha256;payloadBase64=[Convert]::ToBase64String($payloadBytes)}
 $bodyText=ConvertTo-GfxJson $body 8;$hash=Get-GfxSha256 (ConvertTo-GfxBytes $bodyText)
 $outer=[pscustomobject][ordered]@{body=$bodyText;recordSha256=$hash};$bytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $outer 4)
 if($bytes.Length -gt $script:GfxMaxRecordBytes){throw 'Serialized journal record exceeds size limit.'}
 $name='{0:D12}_{1}.json' -f [long]$body.sequence,$eventId
 Write-GfxImmutableFile ([IO.Path]::Combine($Store.paths.journal,$name)) $bytes
 $fresh=Read-GfxJournalUnlocked $Store.paths
 return [pscustomobject][ordered]@{status='APPENDED';sequence=[long]$body.sequence;eventId=$eventId;taskId=$TaskId;eventType=$EventType;recordSha256=$hash;store=$fresh}
}
function Resolve-GfxIdempotency {
 param($Store,[string]$EventType,$TaskId,$Payload,[string]$Key)
 Assert-GfxIdempotencyKey $Key
 if(-not $Store.idempotency.ContainsKey($Key)){return $null}
 $old=$Store.idempotency[$Key];$new=[Convert]::ToBase64String((ConvertTo-GfxBytes (ConvertTo-GfxJson $Payload 12)))
 if($old.eventType -cne $EventType -or [string]$old.taskId -cne [string]$TaskId -or $old.payloadBase64 -cne $new){throw 'Idempotency conflict: key was committed with different content.'}
 return [pscustomobject][ordered]@{status='DUPLICATE_NOOP';sequence=$old.sequence;eventId=$old.eventId;taskId=$TaskId;eventType=$EventType;recordSha256=$old.recordSha256}
}
function Get-GfxStoreStatus {
 param($Store)
 $tasks=@()
 foreach($id in @($Store.tasks.Keys|Sort-Object)){
  $t=$Store.tasks[$id]
  $tasks += [pscustomobject][ordered]@{taskId=$t.taskId;milestoneId=$t.milestoneId;taskKind=$t.taskKind;attempt=$t.attempt;state=$t.state;inputSha256=$t.inputSha256;inputArtifactRef=$t.inputArtifactRef;inputByteLength=$t.inputByteLength;inputSchemaVersion=$t.inputSchemaVersion;outputSha256=$t.outputSha256;outputArtifactRef=$t.outputArtifactRef;outputByteLength=$t.outputByteLength;outputSchemaVersion=$t.outputSchemaVersion;checkpointSequence=$t.checkpointSequence;checkpointSha256=$t.checkpointSha256;lastEventSequence=$t.lastEventSequence;lastEventType=$t.lastEventType}
 }
 $orphanCheckpoints=@()
 foreach($file in @(Get-ChildItem -LiteralPath $Store.paths.checkpoints -Filter '*.checkpoint.json' -File)){
  if(-not $Store.referencedCheckpoints.ContainsKey($file.Name)){$orphanCheckpoints += $file.Name}
 }
 $artifactFiles=@(Get-ChildItem -LiteralPath $Store.paths.artifacts -Filter '*.blob' -File)
 $descriptorFiles=@(Get-ChildItem -LiteralPath $Store.paths.artifacts -Filter '*.json' -File)
 if($artifactFiles.Count -gt $script:GfxMaxArtifactCount -or $descriptorFiles.Count -gt $script:GfxMaxArtifactCount){throw 'Artifact store exceeds the maximum artifact-count quota.'}
 $orphanArtifacts=@()
 $orphanArtifactDescriptors=@()
 $incompleteArtifactHashes=@()
 [long]$artifactByteTotal=0
 $blobHashes=@{}
 foreach($artifactFile in $artifactFiles){
  if($artifactFile.Name -cnotmatch '^([0-9a-f]{64})[.]blob$'){throw "Unexpected artifact file name: $($artifactFile.Name)"}
  $artifactHash=$Matches[1]
  if($blobHashes.ContainsKey($artifactHash)){throw "Duplicate content-addressed artifact file: $artifactHash"}
  $blobHashes[$artifactHash]=$true
  if(($artifactFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Artifact blob is a reparse point: $artifactHash"}
  [long]$artifactByteTotal += [long]$artifactFile.Length
  if($artifactFile.Length -gt $script:GfxMaxArtifactBytes){throw "Artifact blob exceeds the 16 MiB per-artifact limit: $artifactHash"}
  if(-not $Store.referencedArtifacts.ContainsKey($artifactHash)){$orphanArtifacts += $artifactHash}
  $descriptorPath=[IO.Path]::Combine($Store.paths.artifacts,($artifactHash+'.json'))
  if(-not (Test-Path -LiteralPath $descriptorPath -PathType Leaf)){
   $incompleteArtifactHashes += $artifactHash
  } else {
   $descriptorItem=Get-Item -LiteralPath $descriptorPath -Force
   if(($descriptorItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Artifact descriptor is a reparse point: $artifactHash"}
   $descriptor=Read-GfxJsonFile $descriptorPath 16384
   Assert-GfxObject $descriptor @('schemaVersion','sha256','byteLength','artifactSchemaVersion','createdAtUtc') 'artifact descriptor'
   if($descriptor.schemaVersion -cne $script:GfxArtifactDescriptorSchema -or $descriptor.sha256 -cne $artifactHash -or [long]$descriptor.byteLength -ne [long]$artifactFile.Length){throw "Artifact descriptor/blob identity or length mismatch: $artifactHash"}
   if([string]$descriptor.artifactSchemaVersion -cnotmatch '^sharnou[.][A-Za-z0-9._-]{1,96}/[1-9][0-9]{0,3}$'){throw "Artifact descriptor has an invalid artifact schema version: $artifactHash"}
  }
 }
 if($artifactByteTotal -gt $script:GfxMaxArtifactStoreBytes){throw 'Artifact store exceeds the 1 GiB aggregate byte quota.'}
 foreach($descriptorFile in $descriptorFiles){
  if($descriptorFile.Name -cnotmatch '^([0-9a-f]{64})[.]json
 $pendingTemps=@(Get-ChildItem -LiteralPath $Store.paths.journal -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.checkpoints -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.artifacts -Filter '.pending-*.tmp' -File).Count
 $storageRecoveryState='CLEAN'
 if($pendingTemps -gt 0){$storageRecoveryState='ABANDONED_TEMPORARIES'}
 elseif($incompleteArtifactHashes.Count -gt 0){$storageRecoveryState='INCOMPLETE_ARTIFACT_PAIR'}
 elseif($orphanArtifacts.Count -gt 0 -or $orphanArtifactDescriptors.Count -gt 0 -or $orphanCheckpoints.Count -gt 0){$storageRecoveryState='ORPHANED_DATA'}
 return [pscustomobject][ordered]@{
  schemaVersion=$script:GfxJournalSchema
  initialized=$Store.initialized
  journalId=$Store.journalId
  recordCount=$Store.records.Count
  lastSequence=$Store.records.Count
  lastRecordSha256=$Store.lastRecordSha256
  pendingRecoveryCount=@($tasks|Where-Object{$_.state -eq 'RUNNING'}).Count
  taskCount=$tasks.Count
  tasks=$tasks
  artifactCount=$artifactFiles.Count
  artifactByteTotal=$artifactByteTotal
  orphanArtifactHashes=@($orphanArtifacts|Sort-Object -Unique)
  orphanArtifactDescriptorHashes=@($orphanArtifactDescriptors|Sort-Object -Unique)
  incompleteArtifactHashes=@($incompleteArtifactHashes|Sort-Object -Unique)
  orphanCheckpointFiles=$orphanCheckpoints
  abandonedTemporaryFiles=$pendingTemps
  storageRecoveryState=$storageRecoveryState
  integrity='PASS'
 }
}
function Initialize-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){$store.journalId=[Guid]::NewGuid().ToString('N');$p=[pscustomobject][ordered]@{campaignId='sharnou.graphics-compiler';purpose='durable_gfx_campaign_execution'};$null=Add-GfxJournalRecordUnlocked $store 'JournalCreated' $null $p 'journal-created/v1';$store=Read-GfxJournalUnlocked $paths};return (Get-GfxStoreStatus $store)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskJournalStatus {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;return (Get-GfxStoreStatus (Read-GfxJournalUnlocked $paths))}finally{Exit-GfxLock $mutex}
}
function New-GfxPlannedTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$MilestoneId,[Parameter(Mandatory=$true)][ValidateSet('research','design','implementation','validation','qualification','review','documentation')][string]$TaskKind,[Parameter(Mandatory=$true)][string]$InputSha256,[Parameter(Mandatory=$true)][byte[]]$InputBytes,[Parameter(Mandatory=$true)][string]$InputArtifactRef,[Parameter(Mandatory=$true)][long]$InputByteLength,[Parameter(Mandatory=$true)][string]$InputSchemaVersion,[Parameter(Mandatory=$true)][string]$ScopeSha256,[Parameter(Mandatory=$true)][string]$IdempotencyKey,[int]$Attempt=1)
 if(-not(Test-GfxSha256 $InputSha256) -or -not(Test-GfxSha256 $ScopeSha256)){throw 'Input/scope must be lowercase SHA-256.'}
 if($null -eq $InputBytes -or $InputBytes.Length -gt $script:GfxMaxArtifactBytes -or $InputBytes.Length -ne $InputByteLength -or (Get-GfxSha256 $InputBytes) -cne $InputSha256){throw 'Input artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input'
 if($MilestoneId -cnotmatch '^GFX-(0\.[1-8]|A\.[1-3]|EVOL-[A-Za-z0-9.-]{1,32})$'){throw 'Milestone ID invalid.'}
 if($Attempt -lt 1 -or $Attempt -gt 3){throw 'Attempt must be 1-3.'}
 Assert-GfxIdempotencyKey $IdempotencyKey;$taskId=Get-GfxStableId 't' $IdempotencyKey
 $payload=[pscustomobject][ordered]@{milestoneId=$MilestoneId;taskKind=$TaskKind;inputSha256=$InputSha256;inputArtifactRef=$InputArtifactRef;inputByteLength=$InputByteLength;inputSchemaVersion=$InputSchemaVersion;scopeSha256=$ScopeSha256;attempt=$Attempt}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Initialize journal before planning.'};$dup=Resolve-GfxIdempotency $store 'TaskPlanned' $taskId $payload $IdempotencyKey;if($null -ne $dup){$null=Resolve-GfxArtifactUnlocked $paths $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input';return $dup};$null=Write-GfxArtifactUnlocked $paths $InputBytes $InputSha256 $InputByteLength $InputSchemaVersion 'Input';$r=Add-GfxJournalRecordUnlocked $store 'TaskPlanned' $taskId $payload $IdempotencyKey;return [pscustomobject][ordered]@{status=$r.status;taskId=$taskId;sequence=$r.sequence;eventId=$r.eventId;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Start-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $key='start/'+$TaskId+'/'+$SessionId;$payload=[pscustomobject][ordered]@{sessionId=$SessionId}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store 'TaskStarted' $TaskId $payload $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskStarted' $TaskId $payload $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Save-GfxCheckpointUnlocked {
 param($Paths,$Store,[string]$TaskId,$Task,$State)
 if($null -eq $State -or $State -is [string] -or $State -is [System.Array] -or $State.GetType().IsValueType){throw 'Checkpoint state must be a JSON object.'}
 if(Test-GfxSensitiveNames $State){throw 'Checkpoint state contains a prohibited credential/secret property name.'}
 $stateEnvelope=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointStateSchema;state=$State}
 $stateBytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $stateEnvelope 12);if($stateBytes.Length -gt 262144){throw 'Checkpoint state exceeds 256 KiB.'}
 $stateHash=Get-GfxSha256 $stateBytes;$previous=[string]$Task.checkpointSha256;$key='checkpoint/'+$TaskId+'/'+$stateHash
 if($Store.idempotency.ContainsKey($key)){
  $old=$Store.idempotency[$key];$oldPayloadBytes=[Convert]::FromBase64String($old.payloadBase64)
  if($oldPayloadBytes.Length -gt 32768){throw 'Decoded idempotency payload exceeds 32 KiB.'}
  $oldPayloadText=ConvertFrom-GfxBytes $oldPayloadBytes
  $oldPayload=ConvertFrom-GfxStrictJsonText -Text $oldPayloadText -MaximumBytes 32768
  if($oldPayload.checkpointStateSha256 -cne $stateHash){throw 'Checkpoint idempotency conflict.'}
  $null=Get-GfxCheckpointFile $Paths ([string]$oldPayload.checkpointFileName) $TaskId ([int]$oldPayload.checkpointSequence) $Store.journalId ([string]$oldPayload.previousCheckpointSha256)
  return [pscustomobject][ordered]@{status='DUPLICATE_NOOP';taskId=$TaskId;sequence=$old.sequence;checkpointSequence=[int]$oldPayload.checkpointSequence;checkpointFileName=[string]$oldPayload.checkpointFileName;checkpointSha256=[string]$oldPayload.checkpointSha256}
 }
 $n=[int]$Task.checkpointSequence+1;$fileName='{0}.{1:D6}.checkpoint.json' -f $TaskId,$n;$path=[IO.Path]::Combine($Paths.checkpoints,$fileName)
 if(Test-Path -LiteralPath $path -PathType Leaf){$existing=Get-GfxCheckpointFile $Paths $fileName $TaskId $n $Store.journalId $previous;if($existing.stateSha256 -cne $stateHash){throw 'Orphan checkpoint conflicts with requested state.'};$checkpointHash=$existing.checkpointSha256}
 else{
  $body=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointSchema;journalId=$Store.journalId;taskId=$TaskId;checkpointSequence=$n;createdAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);stateSchemaVersion=$script:GfxCheckpointStateSchema;previousCheckpointSha256=$previous;stateBase64=[Convert]::ToBase64String($stateBytes);stateSha256=$stateHash}
  $bodyText=ConvertTo-GfxJson $body 8;$checkpointHash=Get-GfxSha256 (ConvertTo-GfxBytes $bodyText);$outer=[pscustomobject][ordered]@{body=$bodyText;checkpointSha256=$checkpointHash};$bytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $outer 4)
  if($bytes.Length -gt $script:GfxMaxCheckpointBytes){throw 'Checkpoint file exceeds size limit.'}
  Write-GfxImmutableFile $path $bytes
 }
 $payload=[pscustomobject][ordered]@{checkpointFileName=$fileName;checkpointSequence=$n;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash;previousCheckpointSha256=$previous}
 $r=Add-GfxJournalRecordUnlocked $Store 'TaskCheckpointed' $TaskId $payload $key
 return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSequence=$n;checkpointFileName=$fileName;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash}
}
function Save-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)]$CheckpointState)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$task=$store.tasks[$TaskId];if($task.state -ne 'RUNNING'){throw 'Checkpoint requires RUNNING state.'};return (Save-GfxCheckpointUnlocked $paths $store $TaskId $task $CheckpointState)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1){return $null};return (Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256)}finally{Exit-GfxLock $mutex}
}
function Invoke-GfxTaskEvent {
 param([string]$StateDirectory,[string]$TaskId,[string]$EventType,$Payload,[string]$Key)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store $EventType $TaskId $Payload $Key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store $EventType $TaskId $Payload $Key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;eventType=$EventType;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Complete-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$OutputSha256,[Parameter(Mandatory=$true)][byte[]]$OutputBytes,[Parameter(Mandatory=$true)][string]$OutputArtifactRef,[Parameter(Mandatory=$true)][long]$OutputByteLength,[Parameter(Mandatory=$true)][string]$OutputSchemaVersion)
 if(-not(Test-GfxSha256 $OutputSha256)){throw 'Output digest invalid.'}
 if($null -eq $OutputBytes -or $OutputBytes.Length -gt $script:GfxMaxArtifactBytes -or $OutputBytes.Length -ne $OutputByteLength -or (Get-GfxSha256 $OutputBytes) -cne $OutputSha256){throw 'Output artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $OutputArtifactRef $OutputSha256 $OutputByteLength $OutputSchemaVersion 'Output'
 $p=[pscustomobject][ordered]@{outputSha256=$OutputSha256;outputArtifactRef=$OutputArtifactRef;outputByteLength=$OutputByteLength;outputSchemaVersion=$OutputSchemaVersion}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};if($store.tasks[$TaskId].state -cne 'RUNNING'){throw 'Task completion requires RUNNING state.'};$dup=Resolve-GfxIdempotency $store 'TaskCompleted'
}
function Get-GfxTaskArtifact {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('Input','Output')][string]$Boundary)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths
  if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'}
  $task=$store.tasks[$TaskId]
  if($Boundary -ceq 'Input'){
   return (Resolve-GfxArtifactUnlocked $paths ([string]$task.inputArtifactRef) ([string]$task.inputSha256) ([long]$task.inputByteLength) ([string]$task.inputSchemaVersion) 'Input')
  }
  if([string]::IsNullOrWhiteSpace([string]$task.outputSha256)){throw 'Task has no committed output artifact.'}
  return (Resolve-GfxArtifactUnlocked $paths ([string]$task.outputArtifactRef) ([string]$task.outputSha256) ([long]$task.outputByteLength) ([string]$task.outputSchemaVersion) 'Output')
 }finally{Exit-GfxLock $mutex}
}
function Fail-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('EVIDENCE_MISSING','VALIDATION_FAILED','RESOURCE_LIMIT','DEPENDENCY_BLOCKED','REPAIR_LIMIT_REACHED','INTERNAL_ERROR')][string]$FailureCode,[Parameter(Mandatory=$true)][bool]$Retryable)
 $p=[pscustomobject][ordered]@{failureCode=$FailureCode;retryable=$Retryable}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskFailed' $p ('fail/'+$TaskId+'/'+$FailureCode+'/'+([string]$Retryable).ToLowerInvariant()))
}
function Cancel-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('OWNER_REQUEST','CAMPAIGN_PAUSED','PREDEQUISITE_REVOKED')][string]$ReasonCode)
 $p=[pscustomobject][ordered]@{reasonCode=$ReasonCode}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskCancelled' $p ('cancel/'+$TaskId+'/'+$ReasonCode))
}
function Resume-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1 -or [string]::IsNullOrWhiteSpace([string]$t.checkpointFileName)){throw 'Cannot resume without a committed durable checkpoint.'};$null=Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256;$p=[pscustomobject][ordered]@{sessionId=$SessionId;checkpointSha256=[string]$t.checkpointSha256};$key='resume/'+$TaskId+'/'+$SessionId+'/'+[string]$t.checkpointSha256;$dup=Resolve-GfxIdempotency $store 'TaskResumed' $TaskId $p $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskResumed' $TaskId $p $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256}}finally{Exit-GfxLock $mutex}
}
function Recover-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Cannot recover an uninitialized journal.'}
  $recovered=New-Object System.Collections.ArrayList
  foreach($taskId in @($store.tasks.Keys)){
   $store=Read-GfxJournalUnlocked $paths;$t=$store.tasks[$taskId]
   if($t.state -eq 'RUNNING'){$p=[pscustomobject][ordered]@{reasonCode='HOST_RESTART';lastCheckpointSha256=[string]$t.checkpointSha256};$key='recover/'+$taskId+'/'+[string]$t.lastEventSequence;$r=Add-GfxJournalRecordUnlocked $store 'TaskInterrupted' $taskId $p $key;$null=$recovered.Add([pscustomobject][ordered]@{taskId=$taskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256})}
  }
  $final=Read-GfxJournalUnlocked $paths
  return [pscustomobject][ordered]@{recoveredCount=$recovered.Count;recoveredTasks=@($recovered.ToArray());status=(Get-GfxStoreStatus $final)}
 }finally{Exit-GfxLock $mutex}
}
Export-ModuleMember -Function Initialize-GfxTaskJournal,Get-GfxTaskJournalStatus,New-GfxPlannedTask,Start-GfxTask,Save-GfxTaskCheckpoint,Get-GfxTaskCheckpoint,Get-GfxTaskArtifact,Resume-GfxTask,Complete-GfxTask,Fail-GfxTask,Cancel-GfxTask,Recover-GfxTaskJournal
){throw "Unexpected artifact descriptor filename: $($descriptorFile.Name)"}
  $descriptorHash=$Matches[1]
  if(($descriptorFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw "Artifact descriptor is a reparse point: $descriptorHash"}
  $descriptor=Read-GfxJsonFile $descriptorFile.FullName 16384
  Assert-GfxObject $descriptor @('schemaVersion','sha256','byteLength','artifactSchemaVersion','createdAtUtc') 'artifact descriptor'
  if($descriptor.schemaVersion -cne $script:GfxArtifactDescriptorSchema -or $descriptor.sha256 -cne $descriptorHash){throw "Artifact descriptor schema/digest mismatch: $descriptorHash"}
  if($descriptor.byteLength -isnot [int] -and $descriptor.byteLength -isnot [long]){throw "Artifact descriptor byteLength is not an integer: $descriptorHash"}
  if([long]$descriptor.byteLength -lt 0 -or [long]$descriptor.byteLength -gt $script:GfxMaxArtifactBytes){throw "Artifact descriptor byteLength is outside its limit: $descriptorHash"}
  if([string]$descriptor.artifactSchemaVersion -cnotmatch '^sharnou[.][A-Za-z0-9._-]{1,96}/[1-9][0-9]{0,3}
 $pendingTemps=@(Get-ChildItem -LiteralPath $Store.paths.journal -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.checkpoints -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.artifacts -Filter '.pending-*.tmp' -File).Count
 $storageRecoveryState='CLEAN'
 if($pendingTemps -gt 0){$storageRecoveryState='ABANDONED_TEMPORARIES'}
 elseif($incompleteArtifactHashes.Count -gt 0){$storageRecoveryState='INCOMPLETE_ARTIFACT_PAIR'}
 elseif($orphanArtifacts.Count -gt 0 -or $orphanArtifactDescriptors.Count -gt 0 -or $orphanCheckpoints.Count -gt 0){$storageRecoveryState='ORPHANED_DATA'}
 return [pscustomobject][ordered]@{
  schemaVersion=$script:GfxJournalSchema
  initialized=$Store.initialized
  journalId=$Store.journalId
  recordCount=$Store.records.Count
  lastSequence=$Store.records.Count
  lastRecordSha256=$Store.lastRecordSha256
  pendingRecoveryCount=@($tasks|Where-Object{$_.state -eq 'RUNNING'}).Count
  taskCount=$tasks.Count
  tasks=$tasks
  artifactCount=$artifactFiles.Count
  artifactByteTotal=$artifactByteTotal
  orphanArtifactHashes=@($orphanArtifacts|Sort-Object -Unique)
  orphanArtifactDescriptorHashes=@($orphanArtifactDescriptors|Sort-Object -Unique)
  incompleteArtifactHashes=@($incompleteArtifactHashes|Sort-Object -Unique)
  orphanCheckpointFiles=$orphanCheckpoints
  abandonedTemporaryFiles=$pendingTemps
  storageRecoveryState=$storageRecoveryState
  integrity='PASS'
 }
}
function Initialize-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){$store.journalId=[Guid]::NewGuid().ToString('N');$p=[pscustomobject][ordered]@{campaignId='sharnou.graphics-compiler';purpose='durable_gfx_campaign_execution'};$null=Add-GfxJournalRecordUnlocked $store 'JournalCreated' $null $p 'journal-created/v1';$store=Read-GfxJournalUnlocked $paths};return (Get-GfxStoreStatus $store)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskJournalStatus {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;return (Get-GfxStoreStatus (Read-GfxJournalUnlocked $paths))}finally{Exit-GfxLock $mutex}
}
function New-GfxPlannedTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$MilestoneId,[Parameter(Mandatory=$true)][ValidateSet('research','design','implementation','validation','qualification','review','documentation')][string]$TaskKind,[Parameter(Mandatory=$true)][string]$InputSha256,[Parameter(Mandatory=$true)][byte[]]$InputBytes,[Parameter(Mandatory=$true)][string]$InputArtifactRef,[Parameter(Mandatory=$true)][long]$InputByteLength,[Parameter(Mandatory=$true)][string]$InputSchemaVersion,[Parameter(Mandatory=$true)][string]$ScopeSha256,[Parameter(Mandatory=$true)][string]$IdempotencyKey,[int]$Attempt=1)
 if(-not(Test-GfxSha256 $InputSha256) -or -not(Test-GfxSha256 $ScopeSha256)){throw 'Input/scope must be lowercase SHA-256.'}
 if($null -eq $InputBytes -or $InputBytes.Length -gt $script:GfxMaxArtifactBytes -or $InputBytes.Length -ne $InputByteLength -or (Get-GfxSha256 $InputBytes) -cne $InputSha256){throw 'Input artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input'
 if($MilestoneId -cnotmatch '^GFX-(0\.[1-8]|A\.[1-3]|EVOL-[A-Za-z0-9.-]{1,32})$'){throw 'Milestone ID invalid.'}
 if($Attempt -lt 1 -or $Attempt -gt 3){throw 'Attempt must be 1-3.'}
 Assert-GfxIdempotencyKey $IdempotencyKey;$taskId=Get-GfxStableId 't' $IdempotencyKey
 $payload=[pscustomobject][ordered]@{milestoneId=$MilestoneId;taskKind=$TaskKind;inputSha256=$InputSha256;inputArtifactRef=$InputArtifactRef;inputByteLength=$InputByteLength;inputSchemaVersion=$InputSchemaVersion;scopeSha256=$ScopeSha256;attempt=$Attempt}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Initialize journal before planning.'};$dup=Resolve-GfxIdempotency $store 'TaskPlanned' $taskId $payload $IdempotencyKey;if($null -ne $dup){$null=Resolve-GfxArtifactUnlocked $paths $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input';return $dup};$null=Write-GfxArtifactUnlocked $paths $InputBytes $InputSha256 $InputByteLength $InputSchemaVersion 'Input';$r=Add-GfxJournalRecordUnlocked $store 'TaskPlanned' $taskId $payload $IdempotencyKey;return [pscustomobject][ordered]@{status=$r.status;taskId=$taskId;sequence=$r.sequence;eventId=$r.eventId;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Start-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $key='start/'+$TaskId+'/'+$SessionId;$payload=[pscustomobject][ordered]@{sessionId=$SessionId}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store 'TaskStarted' $TaskId $payload $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskStarted' $TaskId $payload $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Save-GfxCheckpointUnlocked {
 param($Paths,$Store,[string]$TaskId,$Task,$State)
 if($null -eq $State -or $State -is [string] -or $State -is [System.Array] -or $State.GetType().IsValueType){throw 'Checkpoint state must be a JSON object.'}
 if(Test-GfxSensitiveNames $State){throw 'Checkpoint state contains a prohibited credential/secret property name.'}
 $stateEnvelope=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointStateSchema;state=$State}
 $stateBytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $stateEnvelope 12);if($stateBytes.Length -gt 262144){throw 'Checkpoint state exceeds 256 KiB.'}
 $stateHash=Get-GfxSha256 $stateBytes;$previous=[string]$Task.checkpointSha256;$key='checkpoint/'+$TaskId+'/'+$stateHash
 if($Store.idempotency.ContainsKey($key)){
  $old=$Store.idempotency[$key];$oldPayloadBytes=[Convert]::FromBase64String($old.payloadBase64)
  if($oldPayloadBytes.Length -gt 32768){throw 'Decoded idempotency payload exceeds 32 KiB.'}
  $oldPayloadText=ConvertFrom-GfxBytes $oldPayloadBytes
  $oldPayload=ConvertFrom-GfxStrictJsonText -Text $oldPayloadText -MaximumBytes 32768
  if($oldPayload.checkpointStateSha256 -cne $stateHash){throw 'Checkpoint idempotency conflict.'}
  $null=Get-GfxCheckpointFile $Paths ([string]$oldPayload.checkpointFileName) $TaskId ([int]$oldPayload.checkpointSequence) $Store.journalId ([string]$oldPayload.previousCheckpointSha256)
  return [pscustomobject][ordered]@{status='DUPLICATE_NOOP';taskId=$TaskId;sequence=$old.sequence;checkpointSequence=[int]$oldPayload.checkpointSequence;checkpointFileName=[string]$oldPayload.checkpointFileName;checkpointSha256=[string]$oldPayload.checkpointSha256}
 }
 $n=[int]$Task.checkpointSequence+1;$fileName='{0}.{1:D6}.checkpoint.json' -f $TaskId,$n;$path=[IO.Path]::Combine($Paths.checkpoints,$fileName)
 if(Test-Path -LiteralPath $path -PathType Leaf){$existing=Get-GfxCheckpointFile $Paths $fileName $TaskId $n $Store.journalId $previous;if($existing.stateSha256 -cne $stateHash){throw 'Orphan checkpoint conflicts with requested state.'};$checkpointHash=$existing.checkpointSha256}
 else{
  $body=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointSchema;journalId=$Store.journalId;taskId=$TaskId;checkpointSequence=$n;createdAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);stateSchemaVersion=$script:GfxCheckpointStateSchema;previousCheckpointSha256=$previous;stateBase64=[Convert]::ToBase64String($stateBytes);stateSha256=$stateHash}
  $bodyText=ConvertTo-GfxJson $body 8;$checkpointHash=Get-GfxSha256 (ConvertTo-GfxBytes $bodyText);$outer=[pscustomobject][ordered]@{body=$bodyText;checkpointSha256=$checkpointHash};$bytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $outer 4)
  if($bytes.Length -gt $script:GfxMaxCheckpointBytes){throw 'Checkpoint file exceeds size limit.'}
  Write-GfxImmutableFile $path $bytes
 }
 $payload=[pscustomobject][ordered]@{checkpointFileName=$fileName;checkpointSequence=$n;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash;previousCheckpointSha256=$previous}
 $r=Add-GfxJournalRecordUnlocked $Store 'TaskCheckpointed' $TaskId $payload $key
 return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSequence=$n;checkpointFileName=$fileName;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash}
}
function Save-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)]$CheckpointState)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$task=$store.tasks[$TaskId];if($task.state -ne 'RUNNING'){throw 'Checkpoint requires RUNNING state.'};return (Save-GfxCheckpointUnlocked $paths $store $TaskId $task $CheckpointState)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1){return $null};return (Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256)}finally{Exit-GfxLock $mutex}
}
function Invoke-GfxTaskEvent {
 param([string]$StateDirectory,[string]$TaskId,[string]$EventType,$Payload,[string]$Key)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store $EventType $TaskId $Payload $Key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store $EventType $TaskId $Payload $Key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;eventType=$EventType;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Complete-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$OutputSha256,[Parameter(Mandatory=$true)][byte[]]$OutputBytes,[Parameter(Mandatory=$true)][string]$OutputArtifactRef,[Parameter(Mandatory=$true)][long]$OutputByteLength,[Parameter(Mandatory=$true)][string]$OutputSchemaVersion)
 if(-not(Test-GfxSha256 $OutputSha256)){throw 'Output digest invalid.'}
 if($null -eq $OutputBytes -or $OutputBytes.Length -gt $script:GfxMaxArtifactBytes -or $OutputBytes.Length -ne $OutputByteLength -or (Get-GfxSha256 $OutputBytes) -cne $OutputSha256){throw 'Output artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $OutputArtifactRef $OutputSha256 $OutputByteLength $OutputSchemaVersion 'Output'
 $p=[pscustomobject][ordered]@{outputSha256=$OutputSha256;outputArtifactRef=$OutputArtifactRef;outputByteLength=$OutputByteLength;outputSchemaVersion=$OutputSchemaVersion}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};if($store.tasks[$TaskId].state -cne 'RUNNING'){throw 'Task completion requires RUNNING state.'};$dup=Resolve-GfxIdempotency $store 'TaskCompleted'
}
function Get-GfxTaskArtifact {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('Input','Output')][string]$Boundary)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths
  if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'}
  $task=$store.tasks[$TaskId]
  if($Boundary -ceq 'Input'){
   return (Resolve-GfxArtifactUnlocked $paths ([string]$task.inputArtifactRef) ([string]$task.inputSha256) ([long]$task.inputByteLength) ([string]$task.inputSchemaVersion) 'Input')
  }
  if([string]::IsNullOrWhiteSpace([string]$task.outputSha256)){throw 'Task has no committed output artifact.'}
  return (Resolve-GfxArtifactUnlocked $paths ([string]$task.outputArtifactRef) ([string]$task.outputSha256) ([long]$task.outputByteLength) ([string]$task.outputSchemaVersion) 'Output')
 }finally{Exit-GfxLock $mutex}
}
function Fail-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('EVIDENCE_MISSING','VALIDATION_FAILED','RESOURCE_LIMIT','DEPENDENCY_BLOCKED','REPAIR_LIMIT_REACHED','INTERNAL_ERROR')][string]$FailureCode,[Parameter(Mandatory=$true)][bool]$Retryable)
 $p=[pscustomobject][ordered]@{failureCode=$FailureCode;retryable=$Retryable}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskFailed' $p ('fail/'+$TaskId+'/'+$FailureCode+'/'+([string]$Retryable).ToLowerInvariant()))
}
function Cancel-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('OWNER_REQUEST','CAMPAIGN_PAUSED','PREDEQUISITE_REVOKED')][string]$ReasonCode)
 $p=[pscustomobject][ordered]@{reasonCode=$ReasonCode}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskCancelled' $p ('cancel/'+$TaskId+'/'+$ReasonCode))
}
function Resume-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1 -or [string]::IsNullOrWhiteSpace([string]$t.checkpointFileName)){throw 'Cannot resume without a committed durable checkpoint.'};$null=Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256;$p=[pscustomobject][ordered]@{sessionId=$SessionId;checkpointSha256=[string]$t.checkpointSha256};$key='resume/'+$TaskId+'/'+$SessionId+'/'+[string]$t.checkpointSha256;$dup=Resolve-GfxIdempotency $store 'TaskResumed' $TaskId $p $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskResumed' $TaskId $p $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256}}finally{Exit-GfxLock $mutex}
}
function Recover-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Cannot recover an uninitialized journal.'}
  $recovered=New-Object System.Collections.ArrayList
  foreach($taskId in @($store.tasks.Keys)){
   $store=Read-GfxJournalUnlocked $paths;$t=$store.tasks[$taskId]
   if($t.state -eq 'RUNNING'){$p=[pscustomobject][ordered]@{reasonCode='HOST_RESTART';lastCheckpointSha256=[string]$t.checkpointSha256};$key='recover/'+$taskId+'/'+[string]$t.lastEventSequence;$r=Add-GfxJournalRecordUnlocked $store 'TaskInterrupted' $taskId $p $key;$null=$recovered.Add([pscustomobject][ordered]@{taskId=$taskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256})}
  }
  $final=Read-GfxJournalUnlocked $paths
  return [pscustomobject][ordered]@{recoveredCount=$recovered.Count;recoveredTasks=@($recovered.ToArray());status=(Get-GfxStoreStatus $final)}
 }finally{Exit-GfxLock $mutex}
}
Export-ModuleMember -Function Initialize-GfxTaskJournal,Get-GfxTaskJournalStatus,New-GfxPlannedTask,Start-GfxTask,Save-GfxTaskCheckpoint,Get-GfxTaskCheckpoint,Get-GfxTaskArtifact,Resume-GfxTask,Complete-GfxTask,Fail-GfxTask,Cancel-GfxTask,Recover-GfxTaskJournal
){throw "Artifact descriptor schema version is invalid: $descriptorHash"}
  $parsedArtifactTime=[DateTimeOffset]::MinValue
  if(-not [DateTimeOffset]::TryParse([string]$descriptor.createdAtUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$parsedArtifactTime)){throw "Artifact descriptor timestamp is invalid: $descriptorHash"}
  if(-not $blobHashes.ContainsKey($descriptorHash)){$orphanArtifactDescriptors += $descriptorHash;$incompleteArtifactHashes += $descriptorHash}
 }
 $pendingTemps=@(Get-ChildItem -LiteralPath $Store.paths.journal -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.checkpoints -Filter '.pending-*.tmp' -File).Count+@(Get-ChildItem -LiteralPath $Store.paths.artifacts -Filter '.pending-*.tmp' -File).Count
 $storageRecoveryState='CLEAN'
 if($pendingTemps -gt 0){$storageRecoveryState='ABANDONED_TEMPORARIES'}
 elseif($incompleteArtifactHashes.Count -gt 0){$storageRecoveryState='INCOMPLETE_ARTIFACT_PAIR'}
 elseif($orphanArtifacts.Count -gt 0 -or $orphanArtifactDescriptors.Count -gt 0 -or $orphanCheckpoints.Count -gt 0){$storageRecoveryState='ORPHANED_DATA'}
 return [pscustomobject][ordered]@{
  schemaVersion=$script:GfxJournalSchema
  initialized=$Store.initialized
  journalId=$Store.journalId
  recordCount=$Store.records.Count
  lastSequence=$Store.records.Count
  lastRecordSha256=$Store.lastRecordSha256
  pendingRecoveryCount=@($tasks|Where-Object{$_.state -eq 'RUNNING'}).Count
  taskCount=$tasks.Count
  tasks=$tasks
  artifactCount=$artifactFiles.Count
  artifactByteTotal=$artifactByteTotal
  orphanArtifactHashes=@($orphanArtifacts|Sort-Object -Unique)
  orphanArtifactDescriptorHashes=@($orphanArtifactDescriptors|Sort-Object -Unique)
  incompleteArtifactHashes=@($incompleteArtifactHashes|Sort-Object -Unique)
  orphanCheckpointFiles=$orphanCheckpoints
  abandonedTemporaryFiles=$pendingTemps
  storageRecoveryState=$storageRecoveryState
  integrity='PASS'
 }
}
function Initialize-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){$store.journalId=[Guid]::NewGuid().ToString('N');$p=[pscustomobject][ordered]@{campaignId='sharnou.graphics-compiler';purpose='durable_gfx_campaign_execution'};$null=Add-GfxJournalRecordUnlocked $store 'JournalCreated' $null $p 'journal-created/v1';$store=Read-GfxJournalUnlocked $paths};return (Get-GfxStoreStatus $store)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskJournalStatus {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;return (Get-GfxStoreStatus (Read-GfxJournalUnlocked $paths))}finally{Exit-GfxLock $mutex}
}
function New-GfxPlannedTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$MilestoneId,[Parameter(Mandatory=$true)][ValidateSet('research','design','implementation','validation','qualification','review','documentation')][string]$TaskKind,[Parameter(Mandatory=$true)][string]$InputSha256,[Parameter(Mandatory=$true)][byte[]]$InputBytes,[Parameter(Mandatory=$true)][string]$InputArtifactRef,[Parameter(Mandatory=$true)][long]$InputByteLength,[Parameter(Mandatory=$true)][string]$InputSchemaVersion,[Parameter(Mandatory=$true)][string]$ScopeSha256,[Parameter(Mandatory=$true)][string]$IdempotencyKey,[int]$Attempt=1)
 if(-not(Test-GfxSha256 $InputSha256) -or -not(Test-GfxSha256 $ScopeSha256)){throw 'Input/scope must be lowercase SHA-256.'}
 if($null -eq $InputBytes -or $InputBytes.Length -gt $script:GfxMaxArtifactBytes -or $InputBytes.Length -ne $InputByteLength -or (Get-GfxSha256 $InputBytes) -cne $InputSha256){throw 'Input artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input'
 if($MilestoneId -cnotmatch '^GFX-(0\.[1-8]|A\.[1-3]|EVOL-[A-Za-z0-9.-]{1,32})$'){throw 'Milestone ID invalid.'}
 if($Attempt -lt 1 -or $Attempt -gt 3){throw 'Attempt must be 1-3.'}
 Assert-GfxIdempotencyKey $IdempotencyKey;$taskId=Get-GfxStableId 't' $IdempotencyKey
 $payload=[pscustomobject][ordered]@{milestoneId=$MilestoneId;taskKind=$TaskKind;inputSha256=$InputSha256;inputArtifactRef=$InputArtifactRef;inputByteLength=$InputByteLength;inputSchemaVersion=$InputSchemaVersion;scopeSha256=$ScopeSha256;attempt=$Attempt}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{Ensure-GfxDirectories $paths;$store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Initialize journal before planning.'};$dup=Resolve-GfxIdempotency $store 'TaskPlanned' $taskId $payload $IdempotencyKey;if($null -ne $dup){$null=Resolve-GfxArtifactUnlocked $paths $InputArtifactRef $InputSha256 $InputByteLength $InputSchemaVersion 'Input';return $dup};$null=Write-GfxArtifactUnlocked $paths $InputBytes $InputSha256 $InputByteLength $InputSchemaVersion 'Input';$r=Add-GfxJournalRecordUnlocked $store 'TaskPlanned' $taskId $payload $IdempotencyKey;return [pscustomobject][ordered]@{status=$r.status;taskId=$taskId;sequence=$r.sequence;eventId=$r.eventId;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Start-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $key='start/'+$TaskId+'/'+$SessionId;$payload=[pscustomobject][ordered]@{sessionId=$SessionId}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store 'TaskStarted' $TaskId $payload $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskStarted' $TaskId $payload $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Save-GfxCheckpointUnlocked {
 param($Paths,$Store,[string]$TaskId,$Task,$State)
 if($null -eq $State -or $State -is [string] -or $State -is [System.Array] -or $State.GetType().IsValueType){throw 'Checkpoint state must be a JSON object.'}
 if(Test-GfxSensitiveNames $State){throw 'Checkpoint state contains a prohibited credential/secret property name.'}
 $stateEnvelope=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointStateSchema;state=$State}
 $stateBytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $stateEnvelope 12);if($stateBytes.Length -gt 262144){throw 'Checkpoint state exceeds 256 KiB.'}
 $stateHash=Get-GfxSha256 $stateBytes;$previous=[string]$Task.checkpointSha256;$key='checkpoint/'+$TaskId+'/'+$stateHash
 if($Store.idempotency.ContainsKey($key)){
  $old=$Store.idempotency[$key];$oldPayloadBytes=[Convert]::FromBase64String($old.payloadBase64)
  if($oldPayloadBytes.Length -gt 32768){throw 'Decoded idempotency payload exceeds 32 KiB.'}
  $oldPayloadText=ConvertFrom-GfxBytes $oldPayloadBytes
  $oldPayload=ConvertFrom-GfxStrictJsonText -Text $oldPayloadText -MaximumBytes 32768
  if($oldPayload.checkpointStateSha256 -cne $stateHash){throw 'Checkpoint idempotency conflict.'}
  $null=Get-GfxCheckpointFile $Paths ([string]$oldPayload.checkpointFileName) $TaskId ([int]$oldPayload.checkpointSequence) $Store.journalId ([string]$oldPayload.previousCheckpointSha256)
  return [pscustomobject][ordered]@{status='DUPLICATE_NOOP';taskId=$TaskId;sequence=$old.sequence;checkpointSequence=[int]$oldPayload.checkpointSequence;checkpointFileName=[string]$oldPayload.checkpointFileName;checkpointSha256=[string]$oldPayload.checkpointSha256}
 }
 $n=[int]$Task.checkpointSequence+1;$fileName='{0}.{1:D6}.checkpoint.json' -f $TaskId,$n;$path=[IO.Path]::Combine($Paths.checkpoints,$fileName)
 if(Test-Path -LiteralPath $path -PathType Leaf){$existing=Get-GfxCheckpointFile $Paths $fileName $TaskId $n $Store.journalId $previous;if($existing.stateSha256 -cne $stateHash){throw 'Orphan checkpoint conflicts with requested state.'};$checkpointHash=$existing.checkpointSha256}
 else{
  $body=[pscustomobject][ordered]@{schemaVersion=$script:GfxCheckpointSchema;journalId=$Store.journalId;taskId=$TaskId;checkpointSequence=$n;createdAtUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture);stateSchemaVersion=$script:GfxCheckpointStateSchema;previousCheckpointSha256=$previous;stateBase64=[Convert]::ToBase64String($stateBytes);stateSha256=$stateHash}
  $bodyText=ConvertTo-GfxJson $body 8;$checkpointHash=Get-GfxSha256 (ConvertTo-GfxBytes $bodyText);$outer=[pscustomobject][ordered]@{body=$bodyText;checkpointSha256=$checkpointHash};$bytes=ConvertTo-GfxBytes (ConvertTo-GfxJson $outer 4)
  if($bytes.Length -gt $script:GfxMaxCheckpointBytes){throw 'Checkpoint file exceeds size limit.'}
  Write-GfxImmutableFile $path $bytes
 }
 $payload=[pscustomobject][ordered]@{checkpointFileName=$fileName;checkpointSequence=$n;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash;previousCheckpointSha256=$previous}
 $r=Add-GfxJournalRecordUnlocked $Store 'TaskCheckpointed' $TaskId $payload $key
 return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSequence=$n;checkpointFileName=$fileName;checkpointSha256=$checkpointHash;checkpointStateSha256=$stateHash}
}
function Save-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)]$CheckpointState)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$task=$store.tasks[$TaskId];if($task.state -ne 'RUNNING'){throw 'Checkpoint requires RUNNING state.'};return (Save-GfxCheckpointUnlocked $paths $store $TaskId $task $CheckpointState)}finally{Exit-GfxLock $mutex}
}
function Get-GfxTaskCheckpoint {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1){return $null};return (Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256)}finally{Exit-GfxLock $mutex}
}
function Invoke-GfxTaskEvent {
 param([string]$StateDirectory,[string]$TaskId,[string]$EventType,$Payload,[string]$Key)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;$dup=Resolve-GfxIdempotency $store $EventType $TaskId $Payload $Key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store $EventType $TaskId $Payload $Key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;eventType=$EventType;sequence=$r.sequence;recordSha256=$r.recordSha256}}finally{Exit-GfxLock $mutex}
}
function Complete-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$OutputSha256,[Parameter(Mandatory=$true)][byte[]]$OutputBytes,[Parameter(Mandatory=$true)][string]$OutputArtifactRef,[Parameter(Mandatory=$true)][long]$OutputByteLength,[Parameter(Mandatory=$true)][string]$OutputSchemaVersion)
 if(-not(Test-GfxSha256 $OutputSha256)){throw 'Output digest invalid.'}
 if($null -eq $OutputBytes -or $OutputBytes.Length -gt $script:GfxMaxArtifactBytes -or $OutputBytes.Length -ne $OutputByteLength -or (Get-GfxSha256 $OutputBytes) -cne $OutputSha256){throw 'Output artifact bytes, size and digest do not agree.'}
 Assert-GfxArtifactBinding $OutputArtifactRef $OutputSha256 $OutputByteLength $OutputSchemaVersion 'Output'
 $p=[pscustomobject][ordered]@{outputSha256=$OutputSha256;outputArtifactRef=$OutputArtifactRef;outputByteLength=$OutputByteLength;outputSchemaVersion=$OutputSchemaVersion}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};if($store.tasks[$TaskId].state -cne 'RUNNING'){throw 'Task completion requires RUNNING state.'};$dup=Resolve-GfxIdempotency $store 'TaskCompleted'
}
function Get-GfxTaskArtifact {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('Input','Output')][string]$Boundary)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths
  if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'}
  $task=$store.tasks[$TaskId]
  if($Boundary -ceq 'Input'){
   return (Resolve-GfxArtifactUnlocked $paths ([string]$task.inputArtifactRef) ([string]$task.inputSha256) ([long]$task.inputByteLength) ([string]$task.inputSchemaVersion) 'Input')
  }
  if([string]::IsNullOrWhiteSpace([string]$task.outputSha256)){throw 'Task has no committed output artifact.'}
  return (Resolve-GfxArtifactUnlocked $paths ([string]$task.outputArtifactRef) ([string]$task.outputSha256) ([long]$task.outputByteLength) ([string]$task.outputSchemaVersion) 'Output')
 }finally{Exit-GfxLock $mutex}
}
function Fail-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('EVIDENCE_MISSING','VALIDATION_FAILED','RESOURCE_LIMIT','DEPENDENCY_BLOCKED','REPAIR_LIMIT_REACHED','INTERNAL_ERROR')][string]$FailureCode,[Parameter(Mandatory=$true)][bool]$Retryable)
 $p=[pscustomobject][ordered]@{failureCode=$FailureCode;retryable=$Retryable}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskFailed' $p ('fail/'+$TaskId+'/'+$FailureCode+'/'+([string]$Retryable).ToLowerInvariant()))
}
function Cancel-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][ValidateSet('OWNER_REQUEST','CAMPAIGN_PAUSED','PREDEQUISITE_REVOKED')][string]$ReasonCode)
 $p=[pscustomobject][ordered]@{reasonCode=$ReasonCode}
 return (Invoke-GfxTaskEvent $StateDirectory $TaskId 'TaskCancelled' $p ('cancel/'+$TaskId+'/'+$ReasonCode))
}
function Resume-GfxTask {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory,[Parameter(Mandatory=$true)][string]$TaskId,[Parameter(Mandatory=$true)][string]$SessionId)
 if($SessionId -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$'){throw 'SessionId invalid.'}
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{$store=Read-GfxJournalUnlocked $paths;if(-not $store.tasks.ContainsKey($TaskId)){throw 'Unknown task.'};$t=$store.tasks[$TaskId];if($t.checkpointSequence -lt 1 -or [string]::IsNullOrWhiteSpace([string]$t.checkpointFileName)){throw 'Cannot resume without a committed durable checkpoint.'};$null=Get-GfxCheckpointFile $paths $t.checkpointFileName $TaskId $t.checkpointSequence $store.journalId $t.previousCheckpointSha256;$p=[pscustomobject][ordered]@{sessionId=$SessionId;checkpointSha256=[string]$t.checkpointSha256};$key='resume/'+$TaskId+'/'+$SessionId+'/'+[string]$t.checkpointSha256;$dup=Resolve-GfxIdempotency $store 'TaskResumed' $TaskId $p $key;if($null -ne $dup){return $dup};$r=Add-GfxJournalRecordUnlocked $store 'TaskResumed' $TaskId $p $key;return [pscustomobject][ordered]@{status=$r.status;taskId=$TaskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256}}finally{Exit-GfxLock $mutex}
}
function Recover-GfxTaskJournal {
 [CmdletBinding()]param([Parameter(Mandatory=$true)][string]$StateDirectory)
 $paths=Get-GfxStatePaths -StateDirectory $StateDirectory;$mutex=Enter-GfxLock $paths.root
 try{
  $store=Read-GfxJournalUnlocked $paths;if(-not $store.initialized){throw 'Cannot recover an uninitialized journal.'}
  $recovered=New-Object System.Collections.ArrayList
  foreach($taskId in @($store.tasks.Keys)){
   $store=Read-GfxJournalUnlocked $paths;$t=$store.tasks[$taskId]
   if($t.state -eq 'RUNNING'){$p=[pscustomobject][ordered]@{reasonCode='HOST_RESTART';lastCheckpointSha256=[string]$t.checkpointSha256};$key='recover/'+$taskId+'/'+[string]$t.lastEventSequence;$r=Add-GfxJournalRecordUnlocked $store 'TaskInterrupted' $taskId $p $key;$null=$recovered.Add([pscustomobject][ordered]@{taskId=$taskId;sequence=$r.sequence;checkpointSha256=[string]$t.checkpointSha256})}
  }
  $final=Read-GfxJournalUnlocked $paths
  return [pscustomobject][ordered]@{recoveredCount=$recovered.Count;recoveredTasks=@($recovered.ToArray());status=(Get-GfxStoreStatus $final)}
 }finally{Exit-GfxLock $mutex}
}
Export-ModuleMember -Function Initialize-GfxTaskJournal,Get-GfxTaskJournalStatus,New-GfxPlannedTask,Start-GfxTask,Save-GfxTaskCheckpoint,Get-GfxTaskCheckpoint,Get-GfxTaskArtifact,Resume-GfxTask,Complete-GfxTask,Fail-GfxTask,Cancel-GfxTask,Recover-GfxTaskJournal
