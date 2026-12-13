[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
$script:Passed=0
$script:TestRoot=Join-Path ([IO.Path]::GetTempPath()) ('Sharnou-GfxJournal-NativeFaults-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($script:TestRoot)
function Assert-GfxNativeFault {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3B native fault assertion failed: $Name"}
 $script:Passed++
 Write-Host "DGA-0.3B PASS: $Name"
}
function Get-GfxNativeErrorCode {
 param([Exception]$Exception,[int[]]$ExpectedCodes)
 $current=$Exception
 while($null -ne $current){
  $code=([int]$current.HResult -band 0xFFFF)
  if($ExpectedCodes -contains $code){return $code}
  $current=$current.InnerException
 }
 return -1
}
function Get-GfxNativeSha256 {
 param([byte[]]$Bytes)
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant())}finally{$sha.Dispose()}
}
function New-GfxNativeFaultTask {
 param([string]$StateDirectory,[string]$Key)
 $bytes=[Text.Encoding]::UTF8.GetBytes('DGA-0.3B native-fault setup '+$Key)
 $sha=Get-GfxNativeSha256 $bytes
 return (New-GfxPlannedTask -StateDirectory $StateDirectory -MilestoneId 'GFX-0.3' -TaskKind 'validation' -InputSha256 $sha -InputBytes $bytes -InputArtifactRef ('sharnou-artifact://sha256/'+$sha) -InputByteLength $bytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('c'*64) -IdempotencyKey $Key)
}
function Invoke-GfxDiskPart {
 param([string[]]$Commands,[string]$Purpose)
 $scriptPath=Join-Path $script:TestRoot ('diskpart-'+[Guid]::NewGuid().ToString('N')+'.txt')
 foreach($command in $Commands){if($command -match '[^\x00-\x7F]'){throw 'DiskPart fixture commands must be ASCII because the script contains only fixed English commands and an ASCII-only temporary path.'};if([string]::IsNullOrWhiteSpace($command)){throw 'DiskPart script cannot contain an empty command line.'}}
 # DiskPart /s expects a plain command text file; use ASCII with no BOM rather than UTF-16LE.
 [IO.File]::WriteAllLines($scriptPath,$Commands,[Text.Encoding]::ASCII)
 $scriptBytes=[IO.File]::ReadAllBytes($scriptPath)
 if($scriptBytes.Length -eq 0 -or $scriptBytes[0] -eq 0xEF -or $scriptBytes[0] -eq 0xFF -or ($scriptBytes -contains [byte]0)){throw 'DiskPart script encoding check failed: expected non-empty ASCII without BOM or NUL.'}
 Write-Host ('DISKPART SCRIPT: '+($Commands -join ' | '))
 $startInfo=[Diagnostics.ProcessStartInfo]::new()
 $startInfo.FileName=Join-Path $env:SystemRoot 'System32\diskpart.exe'
 $startInfo.UseShellExecute=$false
 $startInfo.CreateNoWindow=$true
 $startInfo.RedirectStandardOutput=$true
 $startInfo.RedirectStandardError=$true
 foreach($argument in @('/s',$scriptPath)){$startInfo.ArgumentList.Add([string]$argument)}
 $process=[Diagnostics.Process]::new();$started=$false
 try{
  $process.StartInfo=$startInfo
  if(-not $process.Start()){throw "Unable to start DiskPart for $Purpose."}
  $started=$true
  $stdoutTask=$process.StandardOutput.ReadToEndAsync()
  $stderrTask=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit(120000)){$process.Kill($true);$null=$process.WaitForExit(10000);throw "DiskPart timed out during $Purpose."}
  $stdout=$stdoutTask.GetAwaiter().GetResult()
  $stderr=$stderrTask.GetAwaiter().GetResult()
  if($process.ExitCode -ne 0 -or -not [string]::IsNullOrWhiteSpace($stderr)){
   throw "DiskPart failed during $Purpose (exit $($process.ExitCode)). stdout=<$stdout> stderr=<$stderr>"
  }
  Write-Host "DISKPART $Purpose (exit $($process.ExitCode)); stdout=<$stdout>"
  return $stdout
 }finally{
  if($null -ne $process){if($started -and -not $process.HasExited){try{$process.Kill($true);$null=$process.WaitForExit(5000)}catch{}};$process.Dispose()}
  if(Test-Path -LiteralPath $scriptPath){Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue}
 }
}
function Test-GfxAclDenial {
 $aclRoot=Join-Path $script:TestRoot 'acl-state'
 $null=Initialize-GfxTaskJournal -StateDirectory $aclRoot
 $task=New-GfxNativeFaultTask -StateDirectory $aclRoot -Key ('test/dga03b/acl/'+[Guid]::NewGuid().ToString('N'))
 $journalDirectory=Join-Path $aclRoot 'journal'
 $originalAcl=Get-Acl -LiteralPath $journalDirectory
 $identity=[Security.Principal.WindowsIdentity]::GetCurrent().User
 $deny=[Security.AccessControl.FileSystemAccessRule]::new($identity,[Security.AccessControl.FileSystemRights]::CreateFiles,[Security.AccessControl.AccessControlType]::Deny)
 $caught=$false;$nativeCode=-1;$failureText=''
 try{
  $deniedAcl=Get-Acl -LiteralPath $journalDirectory
  $null=$deniedAcl.AddAccessRule($deny)
  Set-Acl -LiteralPath $journalDirectory -AclObject $deniedAcl
  Write-Host "NTFS ACL fault fixture: directory=$journalDirectory; identity=$($identity.Value); denied=CreateFiles"
  try{$null=Start-GfxTask -StateDirectory $aclRoot -TaskId $task.taskId -SessionId 'acl-denial-worker'}
  catch{$caught=$true;$nativeCode=Get-GfxNativeErrorCode $_.Exception @(5);$failureText=$_.Exception.ToString()}
  Write-Host "NTFS ACL fault result: caught=$caught; Win32=$nativeCode; failure=<$failureText>"
  Assert-GfxNativeFault ($caught -and $nativeCode -eq 5) "journal file creation is denied by a real NTFS DACL (Win32 ERROR_ACCESS_DENIED=5); $failureText"
  $blocked=Get-GfxTaskJournalStatus -StateDirectory $aclRoot
  Assert-GfxNativeFault ($blocked.integrity -ceq 'PASS' -and $blocked.recordCount -eq 2 -and $blocked.taskCount -eq 1 -and $blocked.tasks[0].state -ceq 'PLANNED' -and $blocked.abandonedTemporaryFiles -eq 0) 'ACL-denied append exposes no authoritative start event, state transition or abandoned temp'
 }finally{
  Set-Acl -LiteralPath $journalDirectory -AclObject $originalAcl
 }
 $retry=Start-GfxTask -StateDirectory $aclRoot -TaskId $task.taskId -SessionId 'acl-denial-worker'
 $recovered=Get-GfxTaskJournalStatus -StateDirectory $aclRoot
 Assert-GfxNativeFault ($retry.status -eq 'APPENDED' -and $recovered.recordCount -eq 3 -and $recovered.tasks[0].state -ceq 'RUNNING') 'permission restoration permits one exact retry with no duplicated event'
}
function Test-GfxRealDiskFull {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'DGA-0.3B BLOCKED: the Windows runner is not elevated; native VHDX disk-full test cannot be safely provisioned.'}
 $used=@([IO.DriveInfo]::GetDrives()|ForEach-Object{$_.Name.TrimEnd('\').TrimEnd(':').ToUpperInvariant()})
 $letter=$null
 foreach($candidate in @('Z','Y','X','W','V','U','T')){
  if($used -notcontains $candidate){$letter=$candidate;break}
 }
 if($null -eq $letter){throw 'DGA-0.3B BLOCKED: no free drive letter is available for the bounded VHDX fault fixture.'}
 $vhdPath=Join-Path $script:TestRoot 'dga03b-disk-full.vhdx'
 $volumeRoot=$letter+':\'
 $mounted=$false
 try{
  $create=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=ntfs quick label=DGA03BFULL',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $create -Purpose 'create/attach/format 128 MiB NTFS virtual volume'
  $mounted=$true
  $drive=[IO.DriveInfo]::new($volumeRoot)
  if(-not $drive.IsReady -or $drive.DriveFormat -cne 'NTFS'){throw 'DGA-0.3B BLOCKED: the capped VHDX did not mount as a ready NTFS volume.'}
  $stateRoot=Join-Path $volumeRoot 'JournalState'
  $null=Initialize-GfxTaskJournal -StateDirectory $stateRoot
  $fillerPath=Join-Path $volumeRoot 'reserved-space.bin'
  $buffer=[byte[]]::new(65536)
  for($i=0;$i -lt $buffer.Length;$i++){$buffer[$i]=[byte]($i%251)}
  $filler=[IO.File]::Open($fillerPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try{
   $reserve=[long](512*1024)
   $iterations=0
   while($iterations -lt 10000){
    $availableNow=[long]([IO.DriveInfo]::new($volumeRoot).AvailableFreeSpace)
    if($availableNow -le $reserve){break}
    $remaining=[long]($availableNow-$reserve)
    $writeCount=[int][Math]::Min([long]$buffer.Length,$remaining)
    if($writeCount -le 0){break}
    $filler.Write($buffer,0,$writeCount)
    $iterations++
   }
   $filler.Flush($true)
  }finally{$filler.Dispose()}
  $freeAfterFill=[long]([IO.DriveInfo]::new($volumeRoot).AvailableFreeSpace)
  if($freeAfterFill -gt (768*1024) -or $freeAfterFill -le 0){throw "VHDX fill did not establish the 0..768 KiB reserve window; free=$freeAfterFill."}
  Write-Host "VHDX fault fixture: volume=$volumeRoot format=$($drive.DriveFormat) capacity=$($drive.TotalSize) freeBeforeWrite=$freeAfterFill"
  $inputBytes=[byte[]]::new(8*1024*1024)
  for($i=0;$i -lt $inputBytes.Length;$i++){$inputBytes[$i]=[byte](($i*17)%253)}
  $inputSha=Get-GfxNativeSha256 $inputBytes
  $caught=$false;$diskCode=-1;$failureText=''
  try{
   $null=New-GfxPlannedTask -StateDirectory $stateRoot -MilestoneId 'GFX-0.3' -TaskKind 'validation' -InputSha256 $inputSha -InputBytes $inputBytes -InputArtifactRef ('sharnou-artifact://sha256/'+$inputSha) -InputByteLength $inputBytes.Length -InputSchemaVersion 'sharnou.devagent.task-input/1' -ScopeSha256 ('d'*64) -IdempotencyKey 'test/dga03b/native-disk-full'
  }catch{$caught=$true;$diskCode=Get-GfxNativeErrorCode $_.Exception @(39,112);$failureText=$_.Exception.ToString()}
  Assert-GfxNativeFault ($caught -and $diskCode -in @(39,112)) "artifact write receives a genuine NTFS/VHDX disk-full Win32 error (39 or 112); $failureText"
  $blocked=Get-GfxTaskJournalStatus -StateDirectory $stateRoot
  Assert-GfxNativeFault ($blocked.integrity -ceq 'PASS' -and $blocked.recordCount -eq 1 -and $blocked.taskCount -eq 0 -and $blocked.artifactCount -eq 0 -and $blocked.orphanArtifactHashes.Count -eq 0 -and $blocked.incompleteArtifactHashes.Count -eq 0 -and $blocked.storageRecoveryState -in @('CLEAN','ABANDONED_TEMPORARIES')) 'disk-full failure leaves no authoritative artifact or task event and any residue is classified as a temporary'
  Write-Host "DGA-0.3B disk-full evidence: Win32=$diskCode; free-before-write=$freeAfterFill; input-bytes=$($inputBytes.Length); state=$($blocked.storageRecoveryState); abandoned-temporaries=$($blocked.abandonedTemporaryFiles)"
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{$null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach fault VHDX'}catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3B cleanup failed: temporary VHDX still exists after detach and deletion.'}
  }
 }
}
try{
 Test-GfxAclDenial
 Test-GfxRealDiskFull
 Write-Host "DGA-0.3B native fault tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
