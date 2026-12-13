[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)]
 [ValidateSet('Test-GfxTaskJournal.ps1','Test-GfxJournalCrashRecovery.ps1','Test-GfxJournalNativeFaults.ps1','Test-GfxPersistenceProtocol.ps1')]
 [string]$TestScript,
 [ValidateRange(1,30)]
 [int]$TimeoutMinutes=10
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 2.0
$repoRoot=Split-Path -Parent $PSScriptRoot
$evidenceRoot=Join-Path $env:RUNNER_TEMP 'DGA-GFX-Qualification-Evidence'
$rawRoot=Join-Path $evidenceRoot 'raw-test-output'
[void][IO.Directory]::CreateDirectory($rawRoot)
$scriptPath=Join-Path $PSScriptRoot $TestScript
if(-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)){throw "Evidence test script does not exist: $scriptPath"}
$name=[IO.Path]::GetFileNameWithoutExtension($TestScript)
$stdoutPath=Join-Path $rawRoot ($name+'.stdout.txt')
$stderrPath=Join-Path $rawRoot ($name+'.stderr.txt')
$resultPath=Join-Path $rawRoot ($name+'.result.json')
$pwshPath=Join-Path $PSHOME 'pwsh.exe'
if(-not (Test-Path -LiteralPath $pwshPath -PathType Leaf)){throw "Current PowerShell runtime executable not found: $pwshPath"}
$startedUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture)
$startInfo=[Diagnostics.ProcessStartInfo]::new()
$startInfo.FileName=$pwshPath
$startInfo.WorkingDirectory=$repoRoot
$startInfo.UseShellExecute=$false
$startInfo.CreateNoWindow=$true
$startInfo.RedirectStandardOutput=$true
$startInfo.RedirectStandardError=$true
$startInfo.StandardOutputEncoding=[Text.UTF8Encoding]::new($false)
$startInfo.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
foreach($argument in @('-NoLogo','-NoProfile','-File',$scriptPath)){$startInfo.ArgumentList.Add([string]$argument)}
$process=[Diagnostics.Process]::new()
$timedOut=$false
$stdout=''
$stderr=''
$exitCode=-1
try{
 $process.StartInfo=$startInfo
 if(-not $process.Start()){throw "Unable to start evidence-wrapped test: $TestScript"}
 $stdoutTask=$process.StandardOutput.ReadToEndAsync()
 $stderrTask=$process.StandardError.ReadToEndAsync()
 $timeoutMs=[int]([Math]::Min([long]::MaxValue,[long]$TimeoutMinutes*60000))
 if(-not $process.WaitForExit($timeoutMs)){
  $timedOut=$true
  $process.Kill($true)
  $null=$process.WaitForExit(10000)
 }
 $stdout=$stdoutTask.GetAwaiter().GetResult()
 $stderr=$stderrTask.GetAwaiter().GetResult()
 if(-not $timedOut){$exitCode=[int]$process.ExitCode}
}finally{
 $process.Dispose()
}
$utf8=[Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText($stdoutPath,$stdout,$utf8)
[IO.File]::WriteAllText($stderrPath,$stderr,$utf8)
function Get-EvidenceSha256([string]$FilePath){
 $provider=[Security.Cryptography.SHA256]::Create()
 try{return ([BitConverter]::ToString($provider.ComputeHash([IO.File]::ReadAllBytes($FilePath))).Replace('-','').ToLowerInvariant())}finally{$provider.Dispose()}
}
$sourceHeadSha=(& git -C $repoRoot rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or $sourceHeadSha -notmatch '^[0-9a-f]{40}
$result=[pscustomobject][ordered]@{
 schemaVersion='sharnou.devagent.gfx-qualification-test-result/1'
 testScript=$TestScript
 sourceCommit=$sourceHeadSha
 workflowRunId=[string]$env:GITHUB_RUN_ID
 workflowRunNumber=[string]$env:GITHUB_RUN_NUMBER
 workflowEvent=[string]$env:GITHUB_EVENT_NAME
 startedUtc=$startedUtc
 completedUtc=$completedUtc
 timeoutMinutes=$TimeoutMinutes
 timedOut=$timedOut
 exitCode=$exitCode
 stdoutFile=[IO.Path]::GetFileName($stdoutPath)
 stdoutByteLength=[long](Get-Item -LiteralPath $stdoutPath).Length
 stdoutSha256=Get-EvidenceSha256 $stdoutPath
 stderrFile=[IO.Path]::GetFileName($stderrPath)
 stderrByteLength=[long](Get-Item -LiteralPath $stderrPath).Length
 stderrSha256=Get-EvidenceSha256 $stderrPath
}
[IO.File]::WriteAllText($resultPath,($result|ConvertTo-Json -Depth 8),$utf8)
if(-not [string]::IsNullOrEmpty($stdout)){[Console]::Out.Write($stdout)}
if(-not [string]::IsNullOrEmpty($stderr)){[Console]::Error.Write($stderr)}
if($timedOut){throw "$TestScript exceeded $TimeoutMinutes minutes; child process tree was terminated. Raw outputs preserved under $rawRoot."}
if($exitCode -ne 0){throw "$TestScript exited $exitCode. Raw outputs preserved under $rawRoot."}
Write-Host "EVIDENCE TEST CAPTURE PASS: $TestScript; stdout SHA-256=$($result.stdoutSha256); stderr SHA-256=$($result.stderrSha256)"
){throw "Unable to resolve exact evidence test source SHA: $sourceHeadSha"}
$completedUtc=[DateTime]::UtcNow.ToString('o',[Globalization.CultureInfo]::InvariantCulture)
$result=[pscustomobject][ordered]@{
 schemaVersion='sharnou.devagent.gfx-qualification-test-result/1'
 testScript=$TestScript
 sourceCommit=$sourceHeadSha
 workflowRunId=[string]$env:GITHUB_RUN_ID
 workflowRunNumber=[string]$env:GITHUB_RUN_NUMBER
 workflowEvent=[string]$env:GITHUB_EVENT_NAME
 startedUtc=$startedUtc
 completedUtc=$completedUtc
 timeoutMinutes=$TimeoutMinutes
 timedOut=$timedOut
 exitCode=$exitCode
 stdoutFile=[IO.Path]::GetFileName($stdoutPath)
 stdoutByteLength=[long](Get-Item -LiteralPath $stdoutPath).Length
 stdoutSha256=Get-EvidenceSha256 $stdoutPath
 stderrFile=[IO.Path]::GetFileName($stderrPath)
 stderrByteLength=[long](Get-Item -LiteralPath $stderrPath).Length
 stderrSha256=Get-EvidenceSha256 $stderrPath
}
[IO.File]::WriteAllText($resultPath,($result|ConvertTo-Json -Depth 8),$utf8)
if(-not [string]::IsNullOrEmpty($stdout)){[Console]::Out.Write($stdout)}
if(-not [string]::IsNullOrEmpty($stderr)){[Console]::Error.Write($stderr)}
if($timedOut){throw "$TestScript exceeded $TimeoutMinutes minutes; child process tree was terminated. Raw outputs preserved under $rawRoot."}
if($exitCode -ne 0){throw "$TestScript exited $exitCode. Raw outputs preserved under $rawRoot."}
Write-Host "EVIDENCE TEST CAPTURE PASS: $TestScript; stdout SHA-256=$($result.stdoutSha256); stderr SHA-256=$($result.stderrSha256)"
