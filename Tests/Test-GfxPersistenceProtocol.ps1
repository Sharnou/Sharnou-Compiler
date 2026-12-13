[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
$script:Passed=0
$script:TestRoot=Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-GfxPersistenceProtocol-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($script:TestRoot)

function Assert-GfxC2 {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3C.2 assertion failed: $Name"}
 $script:Passed++
 Write-Host "DGA-0.3C.2 PASS: $Name"
}

function Invoke-GfxNativeOutput {
 param([string]$Executable,[string[]]$Arguments,[string]$Purpose,[int]$TimeoutMilliseconds=30000)
 $startInfo=[Diagnostics.ProcessStartInfo]::new()
 $startInfo.FileName=$Executable
 $startInfo.UseShellExecute=$false
 $startInfo.CreateNoWindow=$true
 $startInfo.RedirectStandardOutput=$true
 $startInfo.RedirectStandardError=$true
 foreach($argument in $Arguments){$startInfo.ArgumentList.Add([string]$argument)}
 $process=[Diagnostics.Process]::new()
 try{
  $process.StartInfo=$startInfo
  if(-not $process.Start()){throw "Unable to start $Purpose diagnostic."}
  $stdoutTask=$process.StandardOutput.ReadToEndAsync()
  $stderrTask=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit($TimeoutMilliseconds)){
   $process.Kill($true)
   $null=$process.WaitForExit(5000)
   throw "$Purpose diagnostic exceeded $TimeoutMilliseconds ms."
  }
  $stdout=$stdoutTask.GetAwaiter().GetResult()
  $stderr=$stderrTask.GetAwaiter().GetResult()
  if($process.ExitCode -ne 0){throw "$Purpose diagnostic exited $($process.ExitCode). stdout=<$stdout> stderr=<$stderr>"}
  return [pscustomobject][ordered]@{exitCode=[int]$process.ExitCode;stdout=$stdout;stderr=$stderr}
 }finally{$process.Dispose()}
}

function Get-GfxNativeFileIdentity {
 param([string]$Path)
 $exe=Join-Path $env:SystemRoot 'System32\fsutil.exe'
 $result=Invoke-GfxNativeOutput -Executable $exe -Arguments @('file','queryFileID',$Path) -Purpose 'fsutil file queryFileID'
 $match=[regex]::Match($result.stdout,'(?im)^\s*File ID is\s+(?<id>0x[0-9a-f]+)\s*$')
 if(-not $match.Success){throw "Could not parse file identity for '$Path'. Output=<$($result.stdout)> stderr=<$($result.stderr)>"}
 return [string]$match.Groups['id'].Value.ToLowerInvariant()
}

function Get-GfxNativeVolumeIdentity {
 param([string]$Path)
 $volumeRoot=[IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
 $drive=[IO.DriveInfo]::new($volumeRoot)
 if(-not $drive.IsReady){throw "Volume is not ready: $volumeRoot"}
 $exe=Join-Path $env:SystemRoot 'System32\mountvol.exe'
 $result=Invoke-GfxNativeOutput -Executable $exe -Arguments @($volumeRoot,'/L') -Purpose 'mountvol /L volume identity'
 $match=[regex]::Match($result.stdout,'(?im)^\s*(?<id>\\\\\?\\Volume\{[0-9a-f-]+\}\\)\s*$')
 if(-not $match.Success){throw "Could not parse volume GUID for '$volumeRoot'. Output=<$($result.stdout)> stderr=<$($result.stderr)>"}
 return [pscustomobject][ordered]@{
  root=$volumeRoot
  volumeGuid=[string]$match.Groups['id'].Value.ToLowerInvariant()
  driveType=[string]$drive.DriveType
  fileSystem=[string]$drive.DriveFormat
  totalBytes=[long]$drive.TotalSize
  availableBytes=[long]$drive.AvailableFreeSpace
 }
}

function Get-GfxFreeDriveLetter {
 $used=@([IO.DriveInfo]::GetDrives()|ForEach-Object{$_.Name.TrimEnd('\').TrimEnd(':').ToUpperInvariant()})
 foreach($candidate in @('Z','Y','X','W','V','U','T')){
  if($used -notcontains $candidate){return $candidate}
 }
 throw 'DGA-0.3C.2 BLOCKED: no free drive letter is available for the isolated exFAT VHDX.'
}

function Invoke-GfxDiskPart {
 param([string[]]$Commands,[string]$Purpose)
 $scriptPath=Join-Path $script:TestRoot ('diskpart-'+[Guid]::NewGuid().ToString('N')+'.txt')
 foreach($command in $Commands){
  if($command -match '[^\x00-\x7F]'){throw 'DiskPart fixture commands and path must be ASCII.'}
  if([string]::IsNullOrWhiteSpace($command)){throw 'DiskPart script cannot contain an empty command.'}
 }
 [IO.File]::WriteAllLines($scriptPath,$Commands,[Text.Encoding]::ASCII)
 $scriptBytes=[IO.File]::ReadAllBytes($scriptPath)
 if($scriptBytes.Length -eq 0 -or ($scriptBytes -contains [byte]0) -or $scriptBytes[0] -eq 0xEF -or $scriptBytes[0] -eq 0xFF){
  throw 'DiskPart script must be non-empty ASCII without BOM or NUL.'
 }
 $result=Invoke-GfxNativeOutput -Executable (Join-Path $env:SystemRoot 'System32\diskpart.exe') -Arguments @('/s',$scriptPath) -Purpose "DiskPart $Purpose" -TimeoutMilliseconds 120000
 Write-Host "DGA-0.3C.2 DISKPART: operation=$Purpose; exit=$($result.exitCode); commands=$($Commands -join ' | '); output=<$($result.stdout)>"
 Remove-Item -LiteralPath $scriptPath -Force -ErrorAction Stop
 return $result.stdout
}

function Get-GfxC2Sha256 {
 param([byte[]]$Bytes)
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}finally{$sha.Dispose()}
}

$module=Get-Module -Name 'GfxTaskJournal'|Select-Object -First 1
if($null -eq $module){throw 'DGA-0.3C.2 BLOCKED: GfxTaskJournal module instance is unavailable.'}

try{
 # Observe the actual native file identity while the writer's temp file is closed,
 # then again after the same file object is committed at its destination name.
 $protocolDirectory=Join-Path $script:TestRoot 'same-volume'
 [void][IO.Directory]::CreateDirectory($protocolDirectory)
 $destination=Join-Path $protocolDirectory 'immutable-payload.bin'
 $payload=[byte[]]::new(131073)
 for($i=0;$i -lt $payload.Length;$i++){$payload[$i]=[byte](($i*29)%251)}

 $events=New-Object System.Collections.ArrayList
 $observation=[hashtable]::Synchronized(@{})
 $fileProbe={
  param([string]$ProbePath)
  $probeStart=[Diagnostics.ProcessStartInfo]::new()
  $probeStart.FileName=Join-Path $env:SystemRoot 'System32\fsutil.exe'
  $probeStart.UseShellExecute=$false
  $probeStart.CreateNoWindow=$true
  $probeStart.RedirectStandardOutput=$true
  $probeStart.RedirectStandardError=$true
  foreach($argument in @('file','queryFileID',$ProbePath)){$probeStart.ArgumentList.Add([string]$argument)}
  $probeProcess=[Diagnostics.Process]::new()
  try{
   $probeProcess.StartInfo=$probeStart
   if(-not $probeProcess.Start()){throw 'Could not start fsutil file identity probe.'}
   $probeOut=$probeProcess.StandardOutput.ReadToEndAsync()
   $probeErr=$probeProcess.StandardError.ReadToEndAsync()
   if(-not $probeProcess.WaitForExit(30000)){
    $probeProcess.Kill($true)
    $null=$probeProcess.WaitForExit(5000)
    throw 'fsutil file identity probe timed out.'
   }
   $probeStdout=$probeOut.GetAwaiter().GetResult()
   $probeStderr=$probeErr.GetAwaiter().GetResult()
   if($probeProcess.ExitCode -ne 0){throw "fsutil file identity failed: exit=$($probeProcess.ExitCode); stdout=<$probeStdout>; stderr=<$probeStderr>"}
   $probeMatch=[regex]::Match($probeStdout,'(?im)^\s*File ID is\s+(?<id>0x[0-9a-f]+)\s*$')
   if(-not $probeMatch.Success){throw "Unrecognized fsutil file ID output: <$probeStdout>"}
   return [string]$probeMatch.Groups['id'].Value.ToLowerInvariant()
  }finally{$probeProcess.Dispose()}
 }.GetNewClosure()

 $volumeProbe={
  param([string]$ProbePath)
  $probeRoot=[IO.Path]::GetPathRoot([IO.Path]::GetFullPath($ProbePath))
  $probeStart=[Diagnostics.ProcessStartInfo]::new()
  $probeStart.FileName=Join-Path $env:SystemRoot 'System32\mountvol.exe'
  $probeStart.UseShellExecute=$false
  $probeStart.CreateNoWindow=$true
  $probeStart.RedirectStandardOutput=$true
  $probeStart.RedirectStandardError=$true
  foreach($argument in @($probeRoot,'/L')){$probeStart.ArgumentList.Add([string]$argument)}
  $probeProcess=[Diagnostics.Process]::new()
  try{
   $probeProcess.StartInfo=$probeStart
   if(-not $probeProcess.Start()){throw 'Could not start mountvol volume identity probe.'}
   $probeOut=$probeProcess.StandardOutput.ReadToEndAsync()
   $probeErr=$probeProcess.StandardError.ReadToEndAsync()
   if(-not $probeProcess.WaitForExit(30000)){
    $probeProcess.Kill($true)
    $null=$probeProcess.WaitForExit(5000)
    throw 'mountvol volume identity probe timed out.'
   }
   $probeStdout=$probeOut.GetAwaiter().GetResult()
   $probeStderr=$probeErr.GetAwaiter().GetResult()
   if($probeProcess.ExitCode -ne 0){throw "mountvol volume identity failed: exit=$($probeProcess.ExitCode); stdout=<$probeStdout>; stderr=<$probeStderr>"}
   $probeMatch=[regex]::Match($probeStdout,'(?im)^\s*(?<id>\\\\\?\\Volume\{[0-9a-f-]+\}\\)\s*$')
   if(-not $probeMatch.Success){throw "Unrecognized mountvol volume GUID output: <$probeStdout>"}
   return [string]$probeMatch.Groups['id'].Value.ToLowerInvariant()
  }finally{$probeProcess.Dispose()}
 }.GetNewClosure()

 $eventStore=$events
 $evidenceStore=$observation
 $fileProbeClosure=$fileProbe
 $volumeProbeClosure=$volumeProbe
 $observer={
  param([string]$Stage,[string]$Path,[long]$BytesWritten)
  [void]$eventStore.Add([pscustomobject][ordered]@{stage=$Stage;path=$Path;bytesWritten=$BytesWritten})
  if($Stage -ceq 'artifact-blob:closed'){
   $evidenceStore.sourcePath=$Path
   $evidenceStore.sourceFileId=& $fileProbeClosure $Path
   $evidenceStore.sourceVolumeGuid=& $volumeProbeClosure $Path
  }elseif($Stage -ceq 'artifact-blob:renamed'){
   $evidenceStore.destinationPath=$Path
   $evidenceStore.destinationFileId=& $fileProbeClosure $Path
   $evidenceStore.destinationVolumeGuid=& $volumeProbeClosure $Path
  }
 }.GetNewClosure()

 & $module {param($Callback)$script:GfxPersistenceTestHook=$Callback} $observer
 $operationReturned=$false
 try{
  & $module {param([string]$Path,[byte[]]$Bytes) Write-GfxImmutableFile -Path $Path -Bytes $Bytes -Boundary 'artifact-blob'} $destination $payload
  $operationReturned=$true
 }finally{
  & $module {$script:GfxPersistenceTestHook=$null}
 }

 $expectedStages=@('artifact-blob:temp-created','artifact-blob:partial-write','artifact-blob:flushed','artifact-blob:closed','artifact-blob:renamed')
 $actualStages=@($events|ForEach-Object{$_.stage})
 Write-Host "DGA-0.3C.2 OPERATION: result=$(if($operationReturned){'NORMAL_RETURN'}else{'EXCEPTION'}); source=$($observation.sourcePath); destination=$($observation.destinationPath)"
 foreach($event in $events){Write-Host "DGA-0.3C.2 EVENT: stage=$($event.stage); path=$($event.path); bytesWritten=$($event.bytesWritten)"}
 Write-Host "DGA-0.3C.2 IDENTITY: sourceVolumeGuid=$($observation.sourceVolumeGuid); destinationVolumeGuid=$($observation.destinationVolumeGuid); sourceFileId=$($observation.sourceFileId); destinationFileId=$($observation.destinationFileId)"

 $destinationBytes=[IO.File]::ReadAllBytes($destination)
 Assert-GfxC2 ($operationReturned -and (Test-Path -LiteralPath $destination -PathType Leaf)) 'immutable writer returned normally and published the destination after commit'
 Assert-GfxC2 ($actualStages.Count -eq $expectedStages.Count -and [string]::Join('|',$actualStages) -ceq [string]::Join('|',$expectedStages)) 'writer order is temp-create, write, Flush(true), close, then rename'
 Assert-GfxC2 ($events[2].bytesWritten -eq $payload.Length -and $events[3].bytesWritten -eq $payload.Length -and $events[4].bytesWritten -eq $payload.Length) 'flush, close and rename gates report the complete payload length'
 Assert-GfxC2 ($observation.sourceVolumeGuid -ceq $observation.destinationVolumeGuid) 'temporary and destination paths resolve to the same native volume GUID'
 Assert-GfxC2 ($observation.sourceFileId -ceq $observation.destinationFileId) 'NTFS file ID is preserved across same-directory rename'
 Assert-GfxC2 ($destinationBytes.Length -eq $payload.Length -and (Get-GfxC2Sha256 $destinationBytes) -ceq (Get-GfxC2Sha256 $payload)) 'committed destination bytes match exact length and SHA-256'

 # No-overwrite collision: preserve existing file contents and native file identity.
 $collisionPath=Join-Path $protocolDirectory 'pre-existing-target.bin'
 $originalBytes=[Text.Encoding]::UTF8.GetBytes('preserve the existing immutable destination')
 $replacementBytes=[Text.Encoding]::UTF8.GetBytes('this payload must never overwrite the existing destination')
 [IO.File]::WriteAllBytes($collisionPath,$originalBytes)
 $originalFileId=Get-GfxNativeFileIdentity -Path $collisionPath
 $collisionCaught=$false
 $collisionHResult=0
 $collisionWin32=-1
 $collisionMessage=''
 try{
  & $module {param([string]$Path,[byte[]]$Bytes) Write-GfxImmutableFile -Path $Path -Bytes $Bytes -Boundary 'journal-event'} $collisionPath $replacementBytes
 }catch{
  $collisionCaught=$true
  $currentException=$_.Exception
  while($null -ne $currentException){
   $candidateHResult=[int]$currentException.HResult
   $candidateWin32=$candidateHResult -band 0xFFFF
   if($candidateWin32 -in @(80,183)){
    $collisionHResult=$candidateHResult
    $collisionWin32=$candidateWin32
    $collisionMessage=$currentException.Message
    break
   }
   $currentException=$currentException.InnerException
  }
  if($collisionWin32 -lt 0){$collisionMessage=$_.Exception.ToString()}
 }
 $collisionBytes=[IO.File]::ReadAllBytes($collisionPath)
 $collisionFileId=Get-GfxNativeFileIdentity -Path $collisionPath
 $pendingTemps=@(Get-ChildItem -LiteralPath $protocolDirectory -Filter '.pending-*.tmp' -File -Force)
 $hrText='0x'+([int]$collisionHResult).ToString('X8')
 Write-Host "DGA-0.3C.2 COLLISION: caught=$collisionCaught; hresult=$hrText; win32=$collisionWin32; message=<$collisionMessage>; preservedFileId=$collisionFileId; pendingTemps=$($pendingTemps.Count)"
 Assert-GfxC2 ($collisionCaught -and $collisionWin32 -in @(80,183) -and $hrText -match '^0x800700(50|B7) Assert-GfxC2 ((Get-GfxC2Sha256 $collisionBytes) -ceq (Get-GfxC2Sha256 $originalBytes) -and $collisionFileId -ceq $originalFileId) 'collision preserves existing destination bytes and file identity'
 Assert-GfxC2 ($pendingTemps.Count -eq 0) 'collision cleans the unpublished pending temporary file'

 # A different fixed exFAT volume demonstrates that cross-volume paths cannot reach File.Move.
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  throw 'DGA-0.3C.2 BLOCKED: elevated Windows context is required to provision the isolated cross-volume VHDX.'
 }
 $letter=Get-GfxFreeDriveLetter
 $vhdPath=Join-Path $script:TestRoot 'c2-cross-volume-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $commands=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03C2XFER',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $commands -Purpose 'create isolated exFAT cross-volume fixture'
  $sourceDirectory=Join-Path $script:TestRoot 'cross-source'
  $destinationDirectory=Join-Path $volumeRoot 'cross-destination'
  [void][IO.Directory]::CreateDirectory($sourceDirectory)
  [void][IO.Directory]::CreateDirectory($destinationDirectory)
  $sourcePath=Join-Path $sourceDirectory 'pending.tmp'
  $crossDestination=Join-Path $destinationDirectory 'committed.bin'
  $sourceVolume=Get-GfxNativeVolumeIdentity -Path $sourcePath
  $destinationVolume=Get-GfxNativeVolumeIdentity -Path $crossDestination
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_IDENTITY: sourceGuid=$($sourceVolume.volumeGuid); sourceFs=$($sourceVolume.fileSystem); destinationGuid=$($destinationVolume.volumeGuid); destinationFs=$($destinationVolume.fileSystem)"
  Assert-GfxC2 ($sourceVolume.volumeGuid -cne $destinationVolume.volumeGuid -and $sourceVolume.fileSystem -ieq 'NTFS' -and $destinationVolume.fileSystem -ieq 'exFAT') 'cross-volume fixture has distinct volume GUIDs and NTFS/exFAT filesystems'
  $crossRejected=$false
  $crossError=''
  try{
   & $module {param([string]$Source,[string]$Destination) Assert-GfxSameDirectoryRename -SourcePath $Source -DestinationPath $Destination} $sourcePath $crossDestination
  }catch{
   $crossRejected=$true
   $crossError=$_.Exception.Message
  }
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_REJECTION: rejected=$crossRejected; error=<$crossError>; destinationExists=$(Test-Path -LiteralPath $crossDestination)"
  Assert-GfxC2 ($crossRejected -and $crossError -match '(?i)same-directory rename.*cross-directory and cross-volume moves are prohibited' -and -not (Test-Path -LiteralPath $crossDestination)) 'cross-volume commit is rejected before File.Move and destination creation'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{
    $null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach isolated exFAT cross-volume fixture'
   }catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.2 cleanup failed: cross-volume VHDX remains after detach.'}
  }
 }

 Write-Host "DGA-0.3C.2 persistence-protocol tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
) 'existing destination collision reports matching HRESULT and native file-exists/already-exists Win32 error'
 Assert-GfxC2 ((Get-GfxC2Sha256 $collisionBytes) -ceq (Get-GfxC2Sha256 $originalBytes) -and $collisionFileId -ceq $originalFileId) 'collision preserves existing destination bytes and file identity'
 Assert-GfxC2 ($pendingTemps.Count -eq 0) 'collision cleans the unpublished pending temporary file'

 # A different fixed exFAT volume demonstrates that cross-volume paths cannot reach File.Move.
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  throw 'DGA-0.3C.2 BLOCKED: elevated Windows context is required to provision the isolated cross-volume VHDX.'
 }
 $letter=Get-GfxFreeDriveLetter
 $vhdPath=Join-Path $script:TestRoot 'c2-cross-volume-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $commands=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03C2XFER',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $commands -Purpose 'create isolated exFAT cross-volume fixture'
  $sourceDirectory=Join-Path $script:TestRoot 'cross-source'
  $destinationDirectory=Join-Path $volumeRoot 'cross-destination'
  [void][IO.Directory]::CreateDirectory($sourceDirectory)
  [void][IO.Directory]::CreateDirectory($destinationDirectory)
  $sourcePath=Join-Path $sourceDirectory 'pending.tmp'
  $crossDestination=Join-Path $destinationDirectory 'committed.bin'
  $sourceVolume=Get-GfxNativeVolumeIdentity -Path $sourcePath
  $destinationVolume=Get-GfxNativeVolumeIdentity -Path $crossDestination
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_IDENTITY: sourceGuid=$($sourceVolume.volumeGuid); sourceFs=$($sourceVolume.fileSystem); destinationGuid=$($destinationVolume.volumeGuid); destinationFs=$($destinationVolume.fileSystem)"
  Assert-GfxC2 ($sourceVolume.volumeGuid -cne $destinationVolume.volumeGuid -and $sourceVolume.fileSystem -ieq 'NTFS' -and $destinationVolume.fileSystem -ieq 'exFAT') 'cross-volume fixture has distinct volume GUIDs and NTFS/exFAT filesystems'
  $crossRejected=$false
  $crossError=''
  try{
   & $module {param([string]$Source,[string]$Destination) Assert-GfxSameDirectoryRename -SourcePath $Source -DestinationPath $Destination} $sourcePath $crossDestination
  }catch{
   $crossRejected=$true
   $crossError=$_.Exception.Message
  }
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_REJECTION: rejected=$crossRejected; error=<$crossError>; destinationExists=$(Test-Path -LiteralPath $crossDestination)"
  Assert-GfxC2 ($crossRejected -and $crossError -match '(?i)same-directory rename.*cross-directory and cross-volume moves are prohibited' -and -not (Test-Path -LiteralPath $crossDestination)) 'cross-volume commit is rejected before File.Move and destination creation'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{
    $null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach isolated exFAT cross-volume fixture'
   }catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.2 cleanup failed: cross-volume VHDX remains after detach.'}
  }
 }

 Write-Host "DGA-0.3C.2 persistence-protocol tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
) 'existing destination collision reports matching HRESULT and native file-exists/already-exists Win32 error'
 Assert-GfxC2 ((Get-GfxC2Sha256 $collisionBytes) -ceq (Get-GfxC2Sha256 $originalBytes) -and $collisionFileId -ceq $originalFileId) 'collision preserves existing destination bytes and file identity'
 Assert-GfxC2 ($pendingTemps.Count -eq 0) 'collision cleans the unpublished pending temporary file'

 # A different fixed exFAT volume demonstrates that cross-volume paths cannot reach File.Move.
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  throw 'DGA-0.3C.2 BLOCKED: elevated Windows context is required to provision the isolated cross-volume VHDX.'
 }
 $letter=Get-GfxFreeDriveLetter
 $vhdPath=Join-Path $script:TestRoot 'c2-cross-volume-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $commands=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03C2XFER',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $commands -Purpose 'create isolated exFAT cross-volume fixture'
  $sourceDirectory=Join-Path $script:TestRoot 'cross-source'
  $destinationDirectory=Join-Path $volumeRoot 'cross-destination'
  [void][IO.Directory]::CreateDirectory($sourceDirectory)
  [void][IO.Directory]::CreateDirectory($destinationDirectory)
  $sourcePath=Join-Path $sourceDirectory 'pending.tmp'
  $crossDestination=Join-Path $destinationDirectory 'committed.bin'
  $sourceVolume=Get-GfxNativeVolumeIdentity -Path $sourcePath
  $destinationVolume=Get-GfxNativeVolumeIdentity -Path $crossDestination
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_IDENTITY: sourceGuid=$($sourceVolume.volumeGuid); sourceFs=$($sourceVolume.fileSystem); destinationGuid=$($destinationVolume.volumeGuid); destinationFs=$($destinationVolume.fileSystem)"
  Assert-GfxC2 ($sourceVolume.volumeGuid -cne $destinationVolume.volumeGuid -and $sourceVolume.fileSystem -ieq 'NTFS' -and $destinationVolume.fileSystem -ieq 'exFAT') 'cross-volume fixture has distinct volume GUIDs and NTFS/exFAT filesystems'
  $crossRejected=$false
  $crossError=''
  try{
   & $module {param([string]$Source,[string]$Destination) Assert-GfxSameDirectoryRename -SourcePath $Source -DestinationPath $Destination} $sourcePath $crossDestination
  }catch{
   $crossRejected=$true
   $crossError=$_.Exception.Message
  }
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_REJECTION: rejected=$crossRejected; error=<$crossError>; destinationExists=$(Test-Path -LiteralPath $crossDestination)"
  Assert-GfxC2 ($crossRejected -and $crossError -match '(?i)same-directory rename.*cross-directory and cross-volume moves are prohibited' -and -not (Test-Path -LiteralPath $crossDestination)) 'cross-volume commit is rejected before File.Move and destination creation'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{
    $null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach isolated exFAT cross-volume fixture'
   }catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.2 cleanup failed: cross-volume VHDX remains after detach.'}
  }
 }

 Write-Host "DGA-0.3C.2 persistence-protocol tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
) 'existing destination collision reports matching HRESULT and native file-exists/already-exists Win32 error'
 Assert-GfxC2 ((Get-GfxC2Sha256 $collisionBytes) -ceq (Get-GfxC2Sha256 $originalBytes) -and $collisionFileId -ceq $originalFileId) 'collision preserves existing destination bytes and file identity'
 Assert-GfxC2 ($pendingTemps.Count -eq 0) 'collision cleans the unpublished pending temporary file'

 # A different fixed exFAT volume demonstrates that cross-volume paths cannot reach File.Move.
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
  throw 'DGA-0.3C.2 BLOCKED: elevated Windows context is required to provision the isolated cross-volume VHDX.'
 }
 $letter=Get-GfxFreeDriveLetter
 $vhdPath=Join-Path $script:TestRoot 'c2-cross-volume-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $commands=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03C2XFER',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $commands -Purpose 'create isolated exFAT cross-volume fixture'
  $sourceDirectory=Join-Path $script:TestRoot 'cross-source'
  $destinationDirectory=Join-Path $volumeRoot 'cross-destination'
  [void][IO.Directory]::CreateDirectory($sourceDirectory)
  [void][IO.Directory]::CreateDirectory($destinationDirectory)
  $sourcePath=Join-Path $sourceDirectory 'pending.tmp'
  $crossDestination=Join-Path $destinationDirectory 'committed.bin'
  $sourceVolume=Get-GfxNativeVolumeIdentity -Path $sourcePath
  $destinationVolume=Get-GfxNativeVolumeIdentity -Path $crossDestination
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_IDENTITY: sourceGuid=$($sourceVolume.volumeGuid); sourceFs=$($sourceVolume.fileSystem); destinationGuid=$($destinationVolume.volumeGuid); destinationFs=$($destinationVolume.fileSystem)"
  Assert-GfxC2 ($sourceVolume.volumeGuid -cne $destinationVolume.volumeGuid -and $sourceVolume.fileSystem -ieq 'NTFS' -and $destinationVolume.fileSystem -ieq 'exFAT') 'cross-volume fixture has distinct volume GUIDs and NTFS/exFAT filesystems'
  $crossRejected=$false
  $crossError=''
  try{
   & $module {param([string]$Source,[string]$Destination) Assert-GfxSameDirectoryRename -SourcePath $Source -DestinationPath $Destination} $sourcePath $crossDestination
  }catch{
   $crossRejected=$true
   $crossError=$_.Exception.Message
  }
  Write-Host "DGA-0.3C.2 CROSS_VOLUME_REJECTION: rejected=$crossRejected; error=<$crossError>; destinationExists=$(Test-Path -LiteralPath $crossDestination)"
  Assert-GfxC2 ($crossRejected -and $crossError -match '(?i)same-directory rename.*cross-directory and cross-volume moves are prohibited' -and -not (Test-Path -LiteralPath $crossDestination)) 'cross-volume commit is rejected before File.Move and destination creation'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{
    $null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach isolated exFAT cross-volume fixture'
   }catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.2 cleanup failed: cross-volume VHDX remains after detach.'}
  }
 }

 Write-Host "DGA-0.3C.2 persistence-protocol tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
