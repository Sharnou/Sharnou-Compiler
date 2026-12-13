[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$root=Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'Tools\DevAgent\GfxTaskJournal.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
$script:Passed=0
$script:C1Passed=0
$script:C2Passed=0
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
function Assert-GfxC2Boundary {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3C.2 persistence-protocol assertion failed: $Name"}
 $script:C2Passed++
 Write-Host "DGA-0.3C.2 PASS: $Name"
}
function Invoke-GfxNativeOutput {
 param([string]$Executable,[string[]]$Arguments,[string]$Purpose)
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
  if(-not $process.WaitForExit(20000)){$process.Kill($true);$null=$process.WaitForExit(5000);throw "$Purpose diagnostic timed out."}
  $stdout=$stdoutTask.GetAwaiter().GetResult()
  $stderr=$stderrTask.GetAwaiter().GetResult()
  if($process.ExitCode -ne 0){throw "$Purpose diagnostic exited $($process.ExitCode). stdout=<$stdout> stderr=<$stderr>"}
  return [pscustomobject][ordered]@{exitCode=[int]$process.ExitCode;stdout=$stdout;stderr=$stderr}
 }finally{$process.Dispose()}
}
function Get-GfxNativeFileIdentity {
 param([string]$Path)
 $fsutil=Join-Path $env:SystemRoot 'System32\fsutil.exe'
 $result=Invoke-GfxNativeOutput -Executable $fsutil -Arguments @('file','queryFileID',$Path) -Purpose 'fsutil file queryFileID'
 $match=[regex]::Match($result.stdout,'(?im)^\s*File ID is\s+(?<id>0x[0-9a-f]+)\s*function Assert-GfxC1Boundary {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3C.1 support-boundary assertion failed: $Name"}
 $script:C1Passed++
 Write-Host "DGA-0.3C.1 PASS: $Name"
}
function Write-GfxC1PlatformSupportEvidence {
 $versionKey=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
 $buildProperty=$versionKey.PSObject.Properties['CurrentBuildNumber']
 if($null -eq $buildProperty){$buildProperty=$versionKey.PSObject.Properties['CurrentBuild']}
 $build=if($null -eq $buildProperty){''}else{[string]$buildProperty.Value}
 $ubrProperty=$versionKey.PSObject.Properties['UBR']
 if($null -eq $ubrProperty){throw 'DGA-0.3C.1 BLOCKED: Windows registry does not expose the Update Build Revision (UBR); exact OS patch evidence is unavailable.'}
 $displayProperty=$versionKey.PSObject.Properties['DisplayVersion']
 if($null -eq $displayProperty -or [string]::IsNullOrWhiteSpace([string]$displayProperty.Value)){$displayProperty=$versionKey.PSObject.Properties['ReleaseId']}
 $displayVersion=if($null -eq $displayProperty){'not-reported'}else{[string]$displayProperty.Value}
 $framework=[Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
 $osDescription=[Runtime.InteropServices.RuntimeInformation]::OSDescription
 $driveRoot=[IO.Path]::GetPathRoot($script:TestRoot)
 $drive=[IO.DriveInfo]::new($driveRoot)
 Write-Host "DGA-0.3C.1 PLATFORM: ProductName=$($versionKey.ProductName); EditionID=$($versionKey.EditionID); DisplayVersion=$displayVersion; Build=$build; UBR=$($ubrProperty.Value); OSDescription=$osDescription"
 Write-Host "DGA-0.3C.1 RUNTIME: PowerShell=$($PSVersionTable.PSVersion); PSEdition=$($PSVersionTable.PSEdition); Framework=$framework; OSArchitecture=$([Runtime.InteropServices.RuntimeInformation]::OSArchitecture); ProcessArchitecture=$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture)"
 Write-Host "DGA-0.3C.1 TEST VOLUME: root=$driveRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); IsReady=$($drive.IsReady); TotalBytes=$($drive.TotalSize); AvailableBytes=$($drive.AvailableFreeSpace)"
 Assert-GfxC1Boundary (-not [string]::IsNullOrWhiteSpace([string]$versionKey.ProductName) -and -not [string]::IsNullOrWhiteSpace([string]$versionKey.EditionID) -and -not [string]::IsNullOrWhiteSpace($build) -and $null -ne $ubrProperty -and -not [string]::IsNullOrWhiteSpace($framework)) 'Windows edition, build, UBR patch level, PowerShell/.NET runtime and architecture are captured'
 Assert-GfxC1Boundary ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) 'journal host is Windows NT'
 Assert-GfxC1Boundary ($PSVersionTable.PSEdition -ceq 'Core' -and $PSVersionTable.PSVersion.ToString() -ceq '7.7.1') 'native qualification is running the pinned PowerShell Core 7.7.1 runtime'
 Assert-GfxC1Boundary ($drive.IsReady -and $drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'NTFS') 'CI test-state volume is a ready local fixed NTFS volume'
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
function Get-GfxAvailableDriveLetter {
 param([string]$Purpose)
 $used=@([IO.DriveInfo]::GetDrives()|ForEach-Object{$_.Name.TrimEnd('\').TrimEnd(':').ToUpperInvariant()})
 foreach($candidate in @('Z','Y','X','W','V','U','T')){if($used -notcontains $candidate){return $candidate}}
 throw "DGA-0.3C.1 BLOCKED: no free drive letter is available for $Purpose."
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
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the bounded DGA-0.3B disk-full VHDX fixture'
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
function Test-GfxRejectExFatState {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'DGA-0.3C.1 BLOCKED: the Windows runner is not elevated; an isolated exFAT VHDX rejection test cannot be safely provisioned.'}
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the DGA-0.3C.1 exFAT support-boundary fixture'
 $vhdPath=Join-Path $script:TestRoot 'dga03c-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $create=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03CEXFAT',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $create -Purpose 'create/attach/format 128 MiB exFAT support-boundary volume'
  $drive=[IO.DriveInfo]::new($volumeRoot)
  if(-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ine 'exFAT'){throw "DGA-0.3C.1 BLOCKED: expected a ready fixed exFAT VHDX; observed IsReady=$($drive.IsReady), DriveType=$($drive.DriveType), DriveFormat=$($drive.DriveFormat)."}
  Write-Host "DGA-0.3C.1 UNSUPPORTED VOLUME FIXTURE: root=$volumeRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); TotalBytes=$($drive.TotalSize)"
  Assert-GfxC1Boundary ($drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'exFAT') 'the rejection fixture is a mounted local fixed exFAT volume'
  $stateRoot=Join-Path $volumeRoot 'RejectedJournalState'
  $caught=$false;$failure=''
  try{$null=Initialize-GfxTaskJournal -StateDirectory $stateRoot}
  catch{$caught=$true;$failure=$_.Exception.Message}
  Write-Host "DGA-0.3C.1 EXFAT REJECTION: caught=$caught; reason=<$failure>; stateRootExists=$(Test-Path -LiteralPath $stateRoot)"
  Assert-GfxC1Boundary ($caught -and $failure -match '(?i)NTFS.*unsupported filesystem.*exFAT') 'exFAT is rejected with an explicit NTFS-only support-boundary error'
  Assert-GfxC1Boundary (-not (Test-Path -LiteralPath $stateRoot)) 'unsupported exFAT volume rejection occurs before creating the journal root or any authoritative state'
  $crossSourceDirectory=Join-Path $script:TestRoot 'c2-cross-volume-source'
  $crossDestinationDirectory=Join-Path $volumeRoot 'c2-cross-volume-destination'
  [void][IO.Directory]::CreateDirectory($crossSourceDirectory)
  [void][IO.Directory]::CreateDirectory($crossDestinationDirectory)
  $crossSourcePath=Join-Path $crossSourceDirectory 'pending.tmp'
  $crossDestinationPath=Join-Path $crossDestinationDirectory 'committed.bin'
  $sourceVolumeIdentity=Get-GfxNativeVolumeIdentity -Path $crossSourcePath
  $destinationVolumeIdentity=Get-GfxNativeVolumeIdentity -Path $crossDestinationPath
  Write-Host "DGA-0.3C.2 CROSS-VOLUME: sourceVolume=$($sourceVolumeIdentity.volumeGuid); sourceFs=$($sourceVolumeIdentity.fileSystem); destinationVolume=$($destinationVolumeIdentity.volumeGuid); destinationFs=$($destinationVolumeIdentity.fileSystem)"
  $crossRejected=$false;$crossFailure=''
  $module=Get-Module -Name 'GfxTaskJournal'|Select-Object -First 1
  try{& $module {param([string]$Source,[string]$Destination) Assert-GfxSameDirectoryRename -SourcePath $Source -DestinationPath $Destination} $crossSourcePath $crossDestinationPath}
  catch{$crossRejected=$true;$crossFailure=$_.Exception.Message}
  Write-Host "DGA-0.3C.2 CROSS-VOLUME REJECTION: rejected=$crossRejected; reason=<$crossFailure>; destinationExists=$(Test-Path -LiteralPath $crossDestinationPath)"
  Assert-GfxC2Boundary ($sourceVolumeIdentity.volumeGuid -cne $destinationVolumeIdentity.volumeGuid -and $sourceVolumeIdentity.fileSystem -ieq 'NTFS' -and $destinationVolumeIdentity.fileSystem -ieq 'exFAT') 'cross-volume fixture is bound to distinct native volume GUIDs (NTFS source and exFAT destination)'
  Assert-GfxC2Boundary ($crossRejected -and $crossFailure -match '(?i)same-directory rename.*cross-directory and cross-volume moves are prohibited' -and -not (Test-Path -LiteralPath $crossDestinationPath)) 'cross-volume commit path is rejected before invoking file rename or creating a destination'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{$null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach exFAT support-boundary VHDX'}catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.1 cleanup failed: temporary exFAT VHDX still exists after detach and deletion.'}
  }
 }
}
try{
 Write-GfxC1PlatformSupportEvidence
 Test-GfxPersistenceProtocol
 Test-GfxAclDenial
 Test-GfxRealDiskFull
 Test-GfxRejectExFatState
 Write-Host "DGA-0.3B native fault tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
 Write-Host "DGA-0.3C.1 support-boundary tests: $($script:C1Passed) passed; 0 failed; $($script:C1Passed) total."
 Write-Host "DGA-0.3C.2 persistence-protocol tests: $($script:C2Passed) passed; 0 failed; $($script:C2Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
)
 if(-not $match.Success){throw "Unable to parse the native file ID for '$Path'. Output=<$($result.stdout)> stderr=<$($result.stderr)>"}
 return [string]$match.Groups['id'].Value.ToLowerInvariant()
}
function Get-GfxNativeVolumeIdentity {
 param([string]$Path)
 $root=[IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
 $drive=[IO.DriveInfo]::new($root)
 if(-not $drive.IsReady){throw "Volume is not ready: $root"}
 $mountvol=Join-Path $env:SystemRoot 'System32\mountvol.exe'
 $result=Invoke-GfxNativeOutput -Executable $mountvol -Arguments @($root,'/L') -Purpose 'mountvol volume identity'
 $match=[regex]::Match($result.stdout,'(?im)^\s*(?<id>\\\\\?\\Volume\{[0-9a-f-]+\}\\)\s*function Assert-GfxC1Boundary {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3C.1 support-boundary assertion failed: $Name"}
 $script:C1Passed++
 Write-Host "DGA-0.3C.1 PASS: $Name"
}
function Write-GfxC1PlatformSupportEvidence {
 $versionKey=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
 $buildProperty=$versionKey.PSObject.Properties['CurrentBuildNumber']
 if($null -eq $buildProperty){$buildProperty=$versionKey.PSObject.Properties['CurrentBuild']}
 $build=if($null -eq $buildProperty){''}else{[string]$buildProperty.Value}
 $ubrProperty=$versionKey.PSObject.Properties['UBR']
 if($null -eq $ubrProperty){throw 'DGA-0.3C.1 BLOCKED: Windows registry does not expose the Update Build Revision (UBR); exact OS patch evidence is unavailable.'}
 $displayProperty=$versionKey.PSObject.Properties['DisplayVersion']
 if($null -eq $displayProperty -or [string]::IsNullOrWhiteSpace([string]$displayProperty.Value)){$displayProperty=$versionKey.PSObject.Properties['ReleaseId']}
 $displayVersion=if($null -eq $displayProperty){'not-reported'}else{[string]$displayProperty.Value}
 $framework=[Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
 $osDescription=[Runtime.InteropServices.RuntimeInformation]::OSDescription
 $driveRoot=[IO.Path]::GetPathRoot($script:TestRoot)
 $drive=[IO.DriveInfo]::new($driveRoot)
 Write-Host "DGA-0.3C.1 PLATFORM: ProductName=$($versionKey.ProductName); EditionID=$($versionKey.EditionID); DisplayVersion=$displayVersion; Build=$build; UBR=$($ubrProperty.Value); OSDescription=$osDescription"
 Write-Host "DGA-0.3C.1 RUNTIME: PowerShell=$($PSVersionTable.PSVersion); PSEdition=$($PSVersionTable.PSEdition); Framework=$framework; OSArchitecture=$([Runtime.InteropServices.RuntimeInformation]::OSArchitecture); ProcessArchitecture=$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture)"
 Write-Host "DGA-0.3C.1 TEST VOLUME: root=$driveRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); IsReady=$($drive.IsReady); TotalBytes=$($drive.TotalSize); AvailableBytes=$($drive.AvailableFreeSpace)"
 Assert-GfxC1Boundary (-not [string]::IsNullOrWhiteSpace([string]$versionKey.ProductName) -and -not [string]::IsNullOrWhiteSpace([string]$versionKey.EditionID) -and -not [string]::IsNullOrWhiteSpace($build) -and $null -ne $ubrProperty -and -not [string]::IsNullOrWhiteSpace($framework)) 'Windows edition, build, UBR patch level, PowerShell/.NET runtime and architecture are captured'
 Assert-GfxC1Boundary ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) 'journal host is Windows NT'
 Assert-GfxC1Boundary ($PSVersionTable.PSEdition -ceq 'Core' -and $PSVersionTable.PSVersion.ToString() -ceq '7.7.1') 'native qualification is running the pinned PowerShell Core 7.7.1 runtime'
 Assert-GfxC1Boundary ($drive.IsReady -and $drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'NTFS') 'CI test-state volume is a ready local fixed NTFS volume'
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
function Get-GfxAvailableDriveLetter {
 param([string]$Purpose)
 $used=@([IO.DriveInfo]::GetDrives()|ForEach-Object{$_.Name.TrimEnd('\').TrimEnd(':').ToUpperInvariant()})
 foreach($candidate in @('Z','Y','X','W','V','U','T')){if($used -notcontains $candidate){return $candidate}}
 throw "DGA-0.3C.1 BLOCKED: no free drive letter is available for $Purpose."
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
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the bounded DGA-0.3B disk-full VHDX fixture'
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
function Test-GfxRejectExFatState {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'DGA-0.3C.1 BLOCKED: the Windows runner is not elevated; an isolated exFAT VHDX rejection test cannot be safely provisioned.'}
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the DGA-0.3C.1 exFAT support-boundary fixture'
 $vhdPath=Join-Path $script:TestRoot 'dga03c-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $create=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03CEXFAT',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $create -Purpose 'create/attach/format 128 MiB exFAT support-boundary volume'
  $drive=[IO.DriveInfo]::new($volumeRoot)
  if(-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ine 'exFAT'){throw "DGA-0.3C.1 BLOCKED: expected a ready fixed exFAT VHDX; observed IsReady=$($drive.IsReady), DriveType=$($drive.DriveType), DriveFormat=$($drive.DriveFormat)."}
  Write-Host "DGA-0.3C.1 UNSUPPORTED VOLUME FIXTURE: root=$volumeRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); TotalBytes=$($drive.TotalSize)"
  Assert-GfxC1Boundary ($drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'exFAT') 'the rejection fixture is a mounted local fixed exFAT volume'
  $stateRoot=Join-Path $volumeRoot 'RejectedJournalState'
  $caught=$false;$failure=''
  try{$null=Initialize-GfxTaskJournal -StateDirectory $stateRoot}
  catch{$caught=$true;$failure=$_.Exception.Message}
  Write-Host "DGA-0.3C.1 EXFAT REJECTION: caught=$caught; reason=<$failure>; stateRootExists=$(Test-Path -LiteralPath $stateRoot)"
  Assert-GfxC1Boundary ($caught -and $failure -match '(?i)NTFS.*unsupported filesystem.*exFAT') 'exFAT is rejected with an explicit NTFS-only support-boundary error'
  Assert-GfxC1Boundary (-not (Test-Path -LiteralPath $stateRoot)) 'unsupported exFAT volume rejection occurs before creating the journal root or any authoritative state'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{$null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach exFAT support-boundary VHDX'}catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.1 cleanup failed: temporary exFAT VHDX still exists after detach and deletion.'}
  }
 }
}
try{
 Write-GfxC1PlatformSupportEvidence
 Test-GfxAclDenial
 Test-GfxRealDiskFull
 Test-GfxRejectExFatState
 Write-Host "DGA-0.3B native fault tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
 Write-Host "DGA-0.3C.1 support-boundary tests: $($script:C1Passed) passed; 0 failed; $($script:C1Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
)
 if(-not $match.Success){throw "Unable to parse the volume GUID for '$root'. Output=<$($result.stdout)> stderr=<$($result.stderr)>"}
 return [pscustomobject][ordered]@{root=$root;volumeGuid=[string]$match.Groups['id'].Value.ToLowerInvariant();driveType=[string]$drive.DriveType;fileSystem=[string]$drive.DriveFormat;totalBytes=[long]$drive.TotalSize;availableBytes=[long]$drive.AvailableFreeSpace}
}
function Test-GfxPersistenceProtocol {
 $protocolRoot=Join-Path $script:TestRoot 'c2-protocol'
 [void][IO.Directory]::CreateDirectory($protocolRoot)
 $target=Join-Path $protocolRoot 'immutable-protocol.bin'
 $bytes=[byte[]]::new(131073)
 for($i=0;$i -lt $bytes.Length;$i++){$bytes[$i]=[byte](($i*29)%251)}
 $events=New-Object System.Collections.ArrayList
 $observation=[hashtable]::Synchronized(@{})
 $fileProbe={param([string]$ProbePath) Get-GfxNativeFileIdentity -Path $ProbePath}.GetNewClosure()
 $volumeProbe={param([string]$ProbePath) Get-GfxNativeVolumeIdentity -Path $ProbePath}.GetNewClosure()
 $eventsRef=$events;$observationRef=$observation;$fileProbeRef=$fileProbe;$volumeProbeRef=$volumeProbe
 $hook={
  param([string]$Stage,[string]$Path,[long]$BytesWritten)
  [void]$eventsRef.Add([pscustomobject][ordered]@{stage=$Stage;path=$Path;bytesWritten=$BytesWritten})
  if($Stage -ceq 'artifact-blob:closed'){
   $observationRef.sourcePath=$Path
   $observationRef.sourceFileId=& $fileProbeRef $Path
   $observationRef.sourceVolume=& $volumeProbeRef $Path
  }elseif($Stage -ceq 'artifact-blob:renamed'){
   $observationRef.destinationPath=$Path
   $observationRef.destinationFileId=& $fileProbeRef $Path
   $observationRef.destinationVolume=& $volumeProbeRef $Path
  }
 }.GetNewClosure()
 $module=Get-Module -Name 'GfxTaskJournal'|Select-Object -First 1
 if($null -eq $module){throw 'DGA-0.3C.2 BLOCKED: GfxTaskJournal module context is unavailable for protocol observation.'}
 $returned=$false
 & $module {param($Callback)$script:GfxPersistenceTestHook=$Callback} $hook
 try{
  & $module {param([string]$Destination,[byte[]]$Payload) Write-GfxImmutableFile -Path $Destination -Bytes $Payload -Boundary 'artifact-blob'} $target $bytes
  $returned=$true
 }finally{
  & $module {$script:GfxPersistenceTestHook=$null}
 }
 $expectedStages=@('artifact-blob:temp-created','artifact-blob:partial-write','artifact-blob:flushed','artifact-blob:closed','artifact-blob:renamed')
 $actualStages=@($events|ForEach-Object{$_.stage})
 Write-Host "DGA-0.3C.2 OPERATION: result=$(if($returned){'NORMAL_RETURN'}else{'EXCEPTION'}); source=$($observation.sourcePath); destination=$($observation.destinationPath); events=$($actualStages -join ',')"
 if($events.Count -gt 0){foreach($event in $events){Write-Host "DGA-0.3C.2 EVENT: stage=$($event.stage); path=$($event.path); bytesWritten=$($event.bytesWritten)"}}
 Write-Host "DGA-0.3C.2 SOURCE: volume=$($observation.sourceVolume.volumeGuid); root=$($observation.sourceVolume.root); fs=$($observation.sourceVolume.fileSystem); fileId=$($observation.sourceFileId)"
 Write-Host "DGA-0.3C.2 DESTINATION: volume=$($observation.destinationVolume.volumeGuid); root=$($observation.destinationVolume.root); fs=$($observation.destinationVolume.fileSystem); fileId=$($observation.destinationFileId)"
 $fileInfo=Get-Item -LiteralPath $target -Force
 $actualBytes=[IO.File]::ReadAllBytes($target)
 Assert-GfxC2Boundary ($returned -and (Test-Path -LiteralPath $target -PathType Leaf)) 'immutable file writer returned normally after successful commit'
 Assert-GfxC2Boundary ($actualStages.Count -eq $expectedStages.Count -and [string]::Join('|',$actualStages) -ceq [string]::Join('|',$expectedStages)) 'observed operation order is temp-create, partial/full write, Flush(true), close, then rename'
 Assert-GfxC2Boundary ($events[2].bytesWritten -eq $bytes.Length -and $events[3].bytesWritten -eq $bytes.Length -and $events[4].bytesWritten -eq $bytes.Length) 'flush, close and rename boundaries report the complete intended byte length'
 Assert-GfxC2Boundary ([string]::Equals([string]$observation.sourceVolume.volumeGuid,[string]$observation.destinationVolume.volumeGuid,[StringComparison]::OrdinalIgnoreCase) -and [string]::Equals([string]$observation.sourceVolume.root,[string]$observation.destinationVolume.root,[StringComparison]::OrdinalIgnoreCase)) 'temporary and destination paths resolve to the identical native volume GUID and volume root'
 Assert-GfxC2Boundary ([string]::Equals([string]$observation.sourceFileId,[string]$observation.destinationFileId,[StringComparison]::OrdinalIgnoreCase)) 'native NTFS file ID is preserved across same-directory rename'
 Assert-GfxC2Boundary ($actualBytes.Length -eq $bytes.Length -and (Get-GfxNativeSha256 $actualBytes) -ceq (Get-GfxNativeSha256 $bytes) -and $fileInfo.Length -eq $bytes.Length) 'renamed destination contains byte-identical full payload and exact length'
 $collisionTarget=Join-Path $protocolRoot 'collision-target.bin'
 $original=[Text.Encoding]::UTF8.GetBytes('preserve-existing-destination')
 $replacement=[Text.Encoding]::UTF8.GetBytes('must-not-overwrite-existing-destination')
 [IO.File]::WriteAllBytes($collisionTarget,$original)
 $collisionFileId=Get-GfxNativeFileIdentity -Path $collisionTarget
 $collisionCaught=$false;$collisionCode=-1;$collisionHResult=0;$collisionText=''
 try{& $module {param([string]$Destination,[byte[]]$Payload) Write-GfxImmutableFile -Path $Destination -Bytes $Payload -Boundary 'journal-event'} $collisionTarget $replacement}
 catch{$collisionCaught=$true;$collisionCode=Get-GfxNativeErrorCode $_.Exception @(80,183);$collisionHResult=[int]$_.Exception.HResult;$collisionText=$_.Exception.ToString()}
 $afterCollision=[IO.File]::ReadAllBytes($collisionTarget)
 $afterCollisionId=Get-GfxNativeFileIdentity -Path $collisionTarget
 $pending=@(Get-ChildItem -LiteralPath $protocolRoot -Filter '.pending-*.tmp' -File -Force)
 $hresultText='0x'+([BitConverter]::ToString([BitConverter]::GetBytes([uint32]$collisionHResult)).Replace('-',''))
 Write-Host "DGA-0.3C.2 COLLISION: caught=$collisionCaught; hresult=$hresultText; win32=$collisionCode; error=<$collisionText>; targetFileId=$afterCollisionId; pendingTemps=$($pending.Count)"
 Assert-GfxC2Boundary ($collisionCaught -and $collisionCode -in @(80,183)) 'existing destination collision returns a native file-exists/already-exists error'
 Assert-GfxC2Boundary ((Get-GfxNativeSha256 $afterCollision) -ceq (Get-GfxNativeSha256 $original) -and $afterCollisionId -ceq $collisionFileId) 'destination collision preserves the pre-existing target bytes and file identity'
 Assert-GfxC2Boundary ($pending.Count -eq 0) 'destination collision removes the unpublished temporary file and leaves no pending residue'
}
function Assert-GfxC1Boundary {
 param([bool]$Condition,[string]$Name)
 if(-not $Condition){throw "DGA-0.3C.1 support-boundary assertion failed: $Name"}
 $script:C1Passed++
 Write-Host "DGA-0.3C.1 PASS: $Name"
}
function Write-GfxC1PlatformSupportEvidence {
 $versionKey=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
 $buildProperty=$versionKey.PSObject.Properties['CurrentBuildNumber']
 if($null -eq $buildProperty){$buildProperty=$versionKey.PSObject.Properties['CurrentBuild']}
 $build=if($null -eq $buildProperty){''}else{[string]$buildProperty.Value}
 $ubrProperty=$versionKey.PSObject.Properties['UBR']
 if($null -eq $ubrProperty){throw 'DGA-0.3C.1 BLOCKED: Windows registry does not expose the Update Build Revision (UBR); exact OS patch evidence is unavailable.'}
 $displayProperty=$versionKey.PSObject.Properties['DisplayVersion']
 if($null -eq $displayProperty -or [string]::IsNullOrWhiteSpace([string]$displayProperty.Value)){$displayProperty=$versionKey.PSObject.Properties['ReleaseId']}
 $displayVersion=if($null -eq $displayProperty){'not-reported'}else{[string]$displayProperty.Value}
 $framework=[Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
 $osDescription=[Runtime.InteropServices.RuntimeInformation]::OSDescription
 $driveRoot=[IO.Path]::GetPathRoot($script:TestRoot)
 $drive=[IO.DriveInfo]::new($driveRoot)
 Write-Host "DGA-0.3C.1 PLATFORM: ProductName=$($versionKey.ProductName); EditionID=$($versionKey.EditionID); DisplayVersion=$displayVersion; Build=$build; UBR=$($ubrProperty.Value); OSDescription=$osDescription"
 Write-Host "DGA-0.3C.1 RUNTIME: PowerShell=$($PSVersionTable.PSVersion); PSEdition=$($PSVersionTable.PSEdition); Framework=$framework; OSArchitecture=$([Runtime.InteropServices.RuntimeInformation]::OSArchitecture); ProcessArchitecture=$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture)"
 Write-Host "DGA-0.3C.1 TEST VOLUME: root=$driveRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); IsReady=$($drive.IsReady); TotalBytes=$($drive.TotalSize); AvailableBytes=$($drive.AvailableFreeSpace)"
 Assert-GfxC1Boundary (-not [string]::IsNullOrWhiteSpace([string]$versionKey.ProductName) -and -not [string]::IsNullOrWhiteSpace([string]$versionKey.EditionID) -and -not [string]::IsNullOrWhiteSpace($build) -and $null -ne $ubrProperty -and -not [string]::IsNullOrWhiteSpace($framework)) 'Windows edition, build, UBR patch level, PowerShell/.NET runtime and architecture are captured'
 Assert-GfxC1Boundary ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) 'journal host is Windows NT'
 Assert-GfxC1Boundary ($PSVersionTable.PSEdition -ceq 'Core' -and $PSVersionTable.PSVersion.ToString() -ceq '7.7.1') 'native qualification is running the pinned PowerShell Core 7.7.1 runtime'
 Assert-GfxC1Boundary ($drive.IsReady -and $drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'NTFS') 'CI test-state volume is a ready local fixed NTFS volume'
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
function Get-GfxAvailableDriveLetter {
 param([string]$Purpose)
 $used=@([IO.DriveInfo]::GetDrives()|ForEach-Object{$_.Name.TrimEnd('\').TrimEnd(':').ToUpperInvariant()})
 foreach($candidate in @('Z','Y','X','W','V','U','T')){if($used -notcontains $candidate){return $candidate}}
 throw "DGA-0.3C.1 BLOCKED: no free drive letter is available for $Purpose."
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
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the bounded DGA-0.3B disk-full VHDX fixture'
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
function Test-GfxRejectExFatState {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'DGA-0.3C.1 BLOCKED: the Windows runner is not elevated; an isolated exFAT VHDX rejection test cannot be safely provisioned.'}
 $letter=Get-GfxAvailableDriveLetter -Purpose 'the DGA-0.3C.1 exFAT support-boundary fixture'
 $vhdPath=Join-Path $script:TestRoot 'dga03c-exfat.vhdx'
 $volumeRoot=$letter+':\'
 try{
  $create=@(
   ('create vdisk file="'+$vhdPath+'" maximum=128 type=expandable'),
   ('select vdisk file="'+$vhdPath+'"'),
   'attach vdisk',
   'create partition primary',
   'format fs=exfat quick label=DGA03CEXFAT',
   ('assign letter='+$letter),
   'exit'
  )
  $null=Invoke-GfxDiskPart -Commands $create -Purpose 'create/attach/format 128 MiB exFAT support-boundary volume'
  $drive=[IO.DriveInfo]::new($volumeRoot)
  if(-not $drive.IsReady -or $drive.DriveType -ne [IO.DriveType]::Fixed -or $drive.DriveFormat -ine 'exFAT'){throw "DGA-0.3C.1 BLOCKED: expected a ready fixed exFAT VHDX; observed IsReady=$($drive.IsReady), DriveType=$($drive.DriveType), DriveFormat=$($drive.DriveFormat)."}
  Write-Host "DGA-0.3C.1 UNSUPPORTED VOLUME FIXTURE: root=$volumeRoot; DriveType=$($drive.DriveType); DriveFormat=$($drive.DriveFormat); TotalBytes=$($drive.TotalSize)"
  Assert-GfxC1Boundary ($drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.DriveFormat -ieq 'exFAT') 'the rejection fixture is a mounted local fixed exFAT volume'
  $stateRoot=Join-Path $volumeRoot 'RejectedJournalState'
  $caught=$false;$failure=''
  try{$null=Initialize-GfxTaskJournal -StateDirectory $stateRoot}
  catch{$caught=$true;$failure=$_.Exception.Message}
  Write-Host "DGA-0.3C.1 EXFAT REJECTION: caught=$caught; reason=<$failure>; stateRootExists=$(Test-Path -LiteralPath $stateRoot)"
  Assert-GfxC1Boundary ($caught -and $failure -match '(?i)NTFS.*unsupported filesystem.*exFAT') 'exFAT is rejected with an explicit NTFS-only support-boundary error'
  Assert-GfxC1Boundary (-not (Test-Path -LiteralPath $stateRoot)) 'unsupported exFAT volume rejection occurs before creating the journal root or any authoritative state'
 }finally{
  if(Test-Path -LiteralPath $vhdPath){
   try{$null=Invoke-GfxDiskPart -Commands @(('select vdisk file="'+$vhdPath+'"'),'detach vdisk','exit') -Purpose 'detach exFAT support-boundary VHDX'}catch{Write-Warning $_.Exception.Message}
   Remove-Item -LiteralPath $vhdPath -Force -ErrorAction Stop
   if(Test-Path -LiteralPath $vhdPath){throw 'DGA-0.3C.1 cleanup failed: temporary exFAT VHDX still exists after detach and deletion.'}
  }
 }
}
try{
 Write-GfxC1PlatformSupportEvidence
 Test-GfxAclDenial
 Test-GfxRealDiskFull
 Test-GfxRejectExFatState
 Write-Host "DGA-0.3B native fault tests: $($script:Passed) passed; 0 failed; $($script:Passed) total."
 Write-Host "DGA-0.3C.1 support-boundary tests: $($script:C1Passed) passed; 0 failed; $($script:C1Passed) total."
}finally{
 if(Test-Path -LiteralPath $script:TestRoot){Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue}
}
