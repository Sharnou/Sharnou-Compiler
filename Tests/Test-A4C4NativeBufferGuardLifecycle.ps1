[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$baseVerifier=Join-Path $root 'Tools\Verify-A4C4NativeBufferFrameIntegration.ps1'
$guardVerifier=Join-Path $root 'Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'
$build=Join-Path $root 'Build\A4C4-NativeBufferGuardLifecycle'
$sourceSha=[string]$env:EXPECTED_SOURCE_SHA
$utf8=[Text.UTF8Encoding]::new($false)
if($sourceSha -notmatch '^[a-fA-F0-9]{40}$'){throw 'EXPECTED_SOURCE_SHA must be the exact 40-character candidate commit.'}
foreach($path in @($compiler,$baseVerifier,$guardVerifier)){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Missing C4.4 input: $path"}}
New-Item -ItemType Directory -Path $build -Force|Out-Null
$script:Positive=[Collections.Generic.List[string]]::new()
$script:Negative=[Collections.Generic.List[string]]::new()
$script:Raw=[Collections.Generic.List[string]]::new()
function Assert-C44([bool]$Condition,[string]$Name){
    if(-not $Condition){throw "A4-C.4.4 assertion failed: $Name"}
    $script:Positive.Add($Name);Write-Host "PASS: $Name"
}
function Write-Source([string]$Name,[string]$Text){
    $path=Join-Path $build ($Name+'.sharnou')
    [IO.File]::WriteAllText($path,$Text,$utf8)
    return $path
}
function Remove-OutputSet([string]$Exe){
    $paths=[string[]]@(
        $Exe
        "${Exe}.nc3b3a.json"
        "${Exe}.unwindinfo.bin"
        "${Exe}.unwindinfo.json"
        "${Exe}.unwind-linkmap.json"
        "${Exe}.native-buffers.json"
        "${Exe}.native-buffer-guards.json"
        "${Exe}.native-types.json"
    )
    foreach($path in $paths){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}}
}
function Invoke-Compile([string]$Name,[string]$Source,[bool]$EnableHook=$false){
    $exe=Join-Path $build ($Name+'.exe');Remove-OutputSet $exe
    if($EnableHook){
        $out=@(& $compiler -Source $Source -Output $exe -EnableNativeBufferGuardTestIntrinsics 2>&1)
    } else {
        $out=@(& $compiler -Source $Source -Output $exe 2>&1)
    }
    $script:Raw.Add("COMPILER $Name (hook=$EnableHook):")
    foreach($line in $out){$script:Raw.Add([string]$line)}
    return [pscustomobject]@{Exe=$exe;Output=$out;Exists=(Test-Path -LiteralPath $exe -PathType Leaf)}
}
function Invoke-IndependentVerifiers([string]$Exe,[bool]$HookEnabled,[int]$ExpectedObjects){
    $requiredPaths=[string[]]@(
        "${Exe}.native-buffers.json"
        "${Exe}.native-buffer-guards.json"
        "${Exe}.nc3b3a.json"
        "${Exe}.unwindinfo.bin"
        "${Exe}.unwindinfo.json"
        "${Exe}.unwind-linkmap.json"
    )
    foreach($path in $requiredPaths){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "C4.4 compiler output missing: $path"}
    }
    & $baseVerifier -ImagePath $Exe -SidecarPath ($Exe+'.native-buffers.json') -LedgerPath ($Exe+'.nc3b3a.json') -UnwindManifestPath ($Exe+'.unwindinfo.json') -UnwindBinaryPath ($Exe+'.unwindinfo.bin') -LinkMapPath ($Exe+'.unwind-linkmap.json') -ExpectedHeadSha $sourceSha -RepositoryRoot $root
    & $guardVerifier -ImagePath $Exe -GuardSidecarPath ($Exe+'.native-buffer-guards.json') -BufferSidecarPath ($Exe+'.native-buffers.json') -LedgerPath ($Exe+'.nc3b3a.json') -ExpectedHeadSha $sourceSha -RepositoryRoot $root
    $imageLabel=[IO.Path]::GetFileNameWithoutExtension($Exe)
    $base=Get-Content -LiteralPath ($Exe+'.native-buffers.json') -Raw -Encoding UTF8|ConvertFrom-Json
    $guards=Get-Content -LiteralPath ($Exe+'.native-buffer-guards.json') -Raw -Encoding UTF8|ConvertFrom-Json
    $objectCount=(@($guards.functions|ForEach-Object{@($_.local_objects).Count}|Measure-Object -Sum).Sum)
    Assert-C44 ($objectCount -eq $ExpectedObjects) "$imageLabel has $ExpectedObjects object/guard links"
    Assert-C44 ([bool]$guards.test_hook_enabled -eq $HookEnabled) "$imageLabel hook mode is recorded exactly"
    Assert-C44 ($base.guard_lifecycle_sidecar_sha256 -eq (Get-FileHash -LiteralPath ($Exe+'.native-buffer-guards.json') -Algorithm SHA256).Hash.ToLowerInvariant()) "$imageLabel NativeBuffer sidecar binds guard lifecycle digest"
    return [pscustomobject]@{Base=$base;Guards=$guards;ObjectCount=$objectCount}
}
function Reject-Source([string]$Name,[string]$Text,[string]$Expected,[bool]$EnableHook=$false){
    $source=Write-Source $Name $Text;$exe=Join-Path $build ($Name+'.exe');Remove-OutputSet $exe
    $caught=$null
    try{
        if($EnableHook){$out=@(& $compiler -Source $source -Output $exe -EnableNativeBufferGuardTestIntrinsics 2>&1)}
        else{$out=@(& $compiler -Source $source -Output $exe 2>&1)}
        foreach($line in $out){$script:Raw.Add("$Name : $line")}
    }
    catch{$caught=[string]$_.Exception.Message;$script:Raw.Add("$Name : $caught")}
    if($null -eq $caught){throw "Expected C4.4 rejection but compiler accepted $Name"}
    if($caught.IndexOf($Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0){throw "Wrong diagnostic for $Name. Expected '$Expected'; actual '$caught'"}
    if(Test-Path -LiteralPath $exe){throw "Rejected C4.4 source left an executable behind: $Name"}
    $script:Negative.Add($Name);Write-Host "PASS (source rejected): $Name"
}

$positiveFixture=Join-Path $PSScriptRoot 'A4C4\PositiveNativeBufferGuardLifecycle.sharnou'
if(-not(Test-Path -LiteralPath $positiveFixture -PathType Leaf)){throw "Missing positive C4.4 source fixture: $positiveFixture"}
$positiveBuild=Invoke-Compile -Name 'GuardLifecyclePositive' -Source $positiveFixture
if(-not $positiveBuild.Exists){throw "Positive guard-lifecycle compile did not produce PE: $($positiveBuild.Output -join [Environment]::NewLine)"}
$positiveEvidence=Invoke-IndependentVerifiers -Exe $positiveBuild.Exe -HookEnabled $false -ExpectedObjects 9
$runtime=@(& $positiveBuild.Exe 2>&1);$runtimeExit=$LASTEXITCODE
$script:Raw.Add('POSITIVE RUNTIME OUTPUT:');foreach($line in $runtime){$script:Raw.Add([string]$line)}
Assert-C44 ($runtimeExit -eq 0) 'intact leading/trailing guard executable exits successfully'
Assert-C44 (($runtime -join [Environment]::NewLine) -match '(?s)42.*1') 'both then/else branch executions and the two-iteration loop preserve expected scalar results 42 and 1'
Assert-C44 (@($positiveEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'guard_initialize'}).Count}|Measure-Object -Sum).Sum -eq 18) 'all nine NativeBuffer objects initialize both guards'
Assert-C44 (@($positiveEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'guard_verify'}).Count}|Measure-Object -Sum).Sum -ge 14) 'both guard sides are verified on lexical and fallback paths'
Assert-C44 ([bool]$positiveEvidence.Guards.profile.payload_zero_initialized -and -not [bool]$positiveEvidence.Guards.profile.payload_user_access_enabled) 'compiler zero-initializes payload but exposes no user read/write access'
$payloadEvents=@($positiveEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'payload_zero_initialize'})})
Assert-C44 ($payloadEvents.Count -eq 9 -and @($payloadEvents|Where-Object{$_.byte_count -lt 1}).Count -eq 0) 'all nine payloads have exact-capacity zero-initialization events'
$allObjects=@($positiveEvidence.Guards.functions|ForEach-Object{$_.local_objects})
$boundaryValid=$true
foreach($obj in $allObjects){
    $matches=@($payloadEvents|Where-Object{$_.source_symbol_id -eq $obj.source_symbol_id -and $_.function_id -ceq $obj.owner_function_id})
    if($matches.Count -ne 1 -or [int]$matches[0].frame_offset -ne [int]$obj.payload_offset -or [int]$matches[0].byte_count -ne [int]$obj.capacity_bytes -or ([int]$obj.payload_offset+[int]$obj.capacity_bytes-1) -ge [int]$obj.trailing_guard_offset){$boundaryValid=$false}
}
Assert-C44 $boundaryValid 'last in-range payload byte is zero-initialized before the suffix guard without crossing it'
$checkpointEvents=@($positiveEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'call_checkpoint'})})
Assert-C44 ($checkpointEvents.Count -eq 8) 'all two function-call expressions and two print statements checkpoint both main-frame buffers'

$notEnabled=@'
let buffer = sh_native_buffer_u8_read_only(16);
let injected = sh_test_native_buffer_corrupt_leading(buffer);
'@
Reject-Source -Name 'test_hook_absent_without_switch' -Text $notEnabled -Expected "Undefined function or standard-library intrinsic" -EnableHook $false
Reject-Source -Name 'test_hook_requires_direct_buffer_identifier' -Text @'
let buffer = sh_native_buffer_u8_read_only(16);
let injected = sh_test_native_buffer_corrupt_leading(16);
'@ -Expected 'direct compiler-owned NativeBuffer local variable' -EnableHook $true
Reject-Source -Name 'test_hook_rejects_other_local_type' -Text @'
let number = 16;
let injected = sh_test_native_buffer_corrupt_leading(number);
'@ -Expected 'direct compiler-owned NativeBuffer local variable' -EnableHook $true
Reject-Source -Name 'test_hook_rejects_constructor_expression' -Text @'
let injected = sh_test_native_buffer_corrupt_trailing(sh_native_buffer_u8_read_only(16));
'@ -Expected 'direct compiler-owned NativeBuffer local variable' -EnableHook $true
Reject-Source -Name 'i32_capacity_not_divisible_by_four' -Text @'
let buffer = sh_native_buffer_i32_read_write(6);
'@ -Expected 'divisible by its element width' -EnableHook $false

$leadingSource=Write-Source 'GuardLeadingCorruption' @'
let untouched = sh_native_buffer_u8_read_only(16);
let victim = sh_native_buffer_i32_read_write(16);
let injected = sh_test_native_buffer_corrupt_leading(victim);
print(injected);
'@
$leading=Invoke-Compile -Name 'GuardLeadingCorruption' -Source $leadingSource -EnableHook $true
if(-not $leading.Exists){throw "Leading-corruption fixture did not compile: $($leading.Output -join [Environment]::NewLine)"}
$leadingEvidence=Invoke-IndependentVerifiers -Exe $leading.Exe -HookEnabled $true -ExpectedObjects 2
$leadingHooks=@($leadingEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'test_only_corruption' -and $_.side -ceq 'leading'})})
Assert-C44 ($leadingHooks.Count -eq 1 -and [string]$leadingHooks[0].source_name -ceq 'victim') 'leading corruption hook is bound only to the selected victim symbol'
$null=@(& $leading.Exe 2>&1);$leadingExit=$LASTEXITCODE
$script:Raw.Add("LEADING CORRUPTION EXIT: $leadingExit")
Assert-C44 ($leadingExit -eq 196) 'leading guard corruption routes to deterministic exit code 196'
Assert-C44 (@($leadingEvidence.Guards.functions[0].events|Where-Object{$_.kind -ceq 'guard_verify' -and $_.source_name -ceq 'untouched'}).Count -ge 2) 'unrelated first buffer guard is verified before selected victim failure'

$trailingSource=Write-Source 'GuardTrailingCorruption' @'
let untouched = sh_native_buffer_u8_read_only(16);
let victim = sh_native_buffer_i32_read_write(16);
let injected = sh_test_native_buffer_corrupt_trailing(victim);
print(injected);
'@
$trailing=Invoke-Compile -Name 'GuardTrailingCorruption' -Source $trailingSource -EnableHook $true
if(-not $trailing.Exists){throw "Trailing-corruption fixture did not compile: $($trailing.Output -join [Environment]::NewLine)"}
$trailingEvidence=Invoke-IndependentVerifiers -Exe $trailing.Exe -HookEnabled $true -ExpectedObjects 2
$trailingHooks=@($trailingEvidence.Guards.functions|ForEach-Object{@($_.events|Where-Object{$_.kind -ceq 'test_only_corruption' -and $_.side -ceq 'trailing'})})
Assert-C44 ($trailingHooks.Count -eq 1 -and [string]$trailingHooks[0].source_name -ceq 'victim') 'trailing corruption hook is bound only to the selected victim symbol'
$null=@(& $trailing.Exe 2>&1);$trailingExit=$LASTEXITCODE
$script:Raw.Add("TRAILING CORRUPTION EXIT: $trailingExit")
Assert-C44 ($trailingExit -eq 197) 'trailing guard corruption routes to deterministic exit code 197'

$forgedPath=Join-Path $build 'forged-guard-profile.json'
$forgedBufferPath=Join-Path $build 'forged-guard-buffer-sidecar.json'
$forged=Get-Content -LiteralPath ($positiveBuild.Exe+'.native-buffer-guards.json') -Raw -Encoding UTF8|ConvertFrom-Json
$forged.profile.leading_words[0]='0000000000000000'
[IO.File]::WriteAllText($forgedPath,($forged|ConvertTo-Json -Depth 40),$utf8)
$forgedBuffer=Get-Content -LiteralPath ($positiveBuild.Exe+'.native-buffers.json') -Raw -Encoding UTF8|ConvertFrom-Json
$forgedBuffer.guard_lifecycle_sidecar_sha256=(Get-FileHash -LiteralPath $forgedPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($forgedBufferPath,($forgedBuffer|ConvertTo-Json -Depth 40),$utf8)
$guardRejected=$false;$guardRejectMessage=''
try{
    & $guardVerifier -ImagePath $positiveBuild.Exe -GuardSidecarPath $forgedPath -BufferSidecarPath $forgedBufferPath -LedgerPath ($positiveBuild.Exe+'.nc3b3a.json') -ExpectedHeadSha $sourceSha -RepositoryRoot $root
}catch{$guardRejected=$true;$guardRejectMessage=[string]$_.Exception.Message}
Assert-C44 ($guardRejected -and $guardRejectMessage.Contains('Guard constants differ from immutable v1 pattern')) 'independent verifier rejects forged guard-profile constants after digest linkage is reconciled'


$forgedOffsetPath=Join-Path $build 'forged-guard-offset-sidecar.json'
$forgedOffsetBufferPath=Join-Path $build 'forged-guard-offset-buffer-sidecar.json'
$forgedOffset=Get-Content -LiteralPath ($positiveBuild.Exe+'.native-buffer-guards.json') -Raw -Encoding UTF8|ConvertFrom-Json
if(@($forgedOffset.functions).Count -lt 1 -or @($forgedOffset.functions[0].local_objects).Count -lt 1){throw 'Positive fixture has no guard object for offset mutation.'}
$originalPayloadOffset=[int]$forgedOffset.functions[0].local_objects[0].payload_offset
$forgedOffset.functions[0].local_objects[0].payload_offset=$originalPayloadOffset+8
[IO.File]::WriteAllText($forgedOffsetPath,($forgedOffset|ConvertTo-Json -Depth 40),$utf8)
$forgedOffsetBuffer=Get-Content -LiteralPath ($positiveBuild.Exe+'.native-buffers.json') -Raw -Encoding UTF8|ConvertFrom-Json
$forgedOffsetBuffer.guard_lifecycle_sidecar_sha256=(Get-FileHash -LiteralPath $forgedOffsetPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($forgedOffsetBufferPath,($forgedOffsetBuffer|ConvertTo-Json -Depth 40),$utf8)
$offsetRejected=$false;$offsetRejectMessage=''
try{
    & $guardVerifier -ImagePath $positiveBuild.Exe -GuardSidecarPath $forgedOffsetPath -BufferSidecarPath $forgedOffsetBufferPath -LedgerPath ($positiveBuild.Exe+'.nc3b3a.json') -ExpectedHeadSha $sourceSha -RepositoryRoot $root
}catch{$offsetRejected=$true;$offsetRejectMessage=[string]$_.Exception.Message}
$script:Raw.Add("FORGED OFFSET REJECTION: $offsetRejectMessage")
Assert-C44 ($offsetRejected -and $offsetRejectMessage.Contains('Guard sidecar frame offset mismatch')) 'independent verifier rejects a forged payload frame offset after sidecar digest linkage is reconciled'


$rawLogPath=Join-Path $build 'native-buffer-guard-lifecycle-raw.log'
[IO.File]::WriteAllLines($rawLogPath,$script:Raw.ToArray(),$utf8)
$evidence=[pscustomobject][ordered]@{
    schema='sharnou.a4c4-native-buffer-guard-lifecycle-evidence.v1'
    source_commit=$sourceSha.ToLowerInvariant()
    result='PASS_NATIVE_BUFFER_GUARD_LIFECYCLE_AND_FAULT_INJECTION'
    positive_count=$script:Positive.Count
    negative_count=$script:Negative.Count
    total_count=$script:Positive.Count+$script:Negative.Count
    failures=0
    positives=@($script:Positive.ToArray())
    negatives=@($script:Negative.ToArray())
    positive_exe_sha256=(Get-FileHash -LiteralPath $positiveBuild.Exe -Algorithm SHA256).Hash.ToLowerInvariant()
    positive_guard_sidecar_sha256=(Get-FileHash -LiteralPath ($positiveBuild.Exe+'.native-buffer-guards.json') -Algorithm SHA256).Hash.ToLowerInvariant()
    leading_fault_exe_sha256=(Get-FileHash -LiteralPath $leading.Exe -Algorithm SHA256).Hash.ToLowerInvariant()
    trailing_fault_exe_sha256=(Get-FileHash -LiteralPath $trailing.Exe -Algorithm SHA256).Hash.ToLowerInvariant()
    leading_exit_code=$leadingExit
    trailing_exit_code=$trailingExit
    raw_log_sha256=(Get-FileHash -LiteralPath $rawLogPath -Algorithm SHA256).Hash.ToLowerInvariant()
    positive_fixture_sha256=(Get-FileHash -LiteralPath $positiveFixture -Algorithm SHA256).Hash.ToLowerInvariant()
}
$evidencePath=Join-Path $build 'a4c4-native-buffer-guard-lifecycle-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.4.4 result: {0} positive assertions + {1} negative rejections = {2}, 0 failures." -f $script:Positive.Count,$script:Negative.Count,$evidence.total_count)
Write-Host "Evidence SHA-256: $((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
# Expected child-process exit codes 196 and 197 were asserted above. Normalize the harness
# process result so the Windows workflow reports test success rather than the last
# intentionally failing guard-canary child process.
$global:LASTEXITCODE = 0
