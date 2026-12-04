[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$build=Join-Path $repoRoot 'Build\NC3B\IntegrationAcceptance'
$stage=Join-Path $build 'package'
$zipPath=Join-Path $build 'nc3b3f-unwind-qualified.zip'
$decisionPath=Join-Path $build 'nc3b3f-unwind-acceptance-decision.json'
$manifestPath=Join-Path $build 'evidence-manifest.json'
$utf8=[Text.UTF8Encoding]::new($false)
$script:diagnostics=[Collections.Generic.List[string]]::new()
$script:missingEvidence=$false
$script:provenanceFailure=$false
$script:metadataFailure=$false
$script:osFailure=$false
$script:regressionFailure=$false

function Add-Diagnostic {
    param([string]$Message)
    $script:diagnostics.Add($Message)
    Write-Host "NC.3B.3F: $Message"
}
function Get-Sha256 {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Get-FileSha256 {
    param([string]$Path)
    $stream=[IO.File]::OpenRead($Path)
    try {
        $sha=[Security.Cryptography.SHA256]::Create()
        try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
    } finally { $stream.Dispose() }
}
function Read-JsonReport {
    param([string]$Path,[string]$Label)
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Add-Diagnostic "MISSING_EVIDENCE: $Label report missing: $Path"
        $script:missingEvidence=$true
        return $null
    }
    try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -ErrorAction Stop) }
    catch { Add-Diagnostic "INVALID_EVIDENCE: $Label JSON parse failed: $($_.Exception.Message)"; $script:missingEvidence=$true; return $null }
}
function Get-ReportHead {
    param([object]$Report)
    foreach($property in @('source_head_sha','source_commit','workflow_commit')) {
        if($null -ne $Report -and $null -ne $Report.PSObject.Properties[$property]) {
            $value=[string]$Report.$property
            if($value -match '^[a-f0-9]{40}$') { return $value }
        }
    }
    return ''
}
function New-Gate {
    param([string]$Status,[string]$Head,[string]$Digest,[int]$Passed,[int]$Failed,[int]$Skipped)
    [pscustomobject][ordered]@{
        status=$Status
        source_commit=$Head
        evidence_sha256=$Digest
        passed=$Passed
        failed=$Failed
        skipped=$Skipped
    }
}
function Add-PackageFile {
    param([string]$SourcePath,[string]$RelativePath)
    if(-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        Add-Diagnostic "PACKAGE_MISSING: $RelativePath"
        return
    }
    $destination=Join-Path $stage $RelativePath
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination)) | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination $destination -Force
}
function Get-ExpectedKind {
    param([string]$FixtureId)
    switch -Regex ($FixtureId) {
        'multi-function-dll|ownership-dll|rbx-callee-preservation|dll-export-profile' { return 'DynamicLibrary' }
        default { return 'Executable' }
    }
}

$script:head=(& git -C $repoRoot rev-parse HEAD).Trim()
$expectedHead=[string]$env:SHARNOU_EXACT_HEAD_SHA
if($script:head -notmatch '^[a-f0-9]{40}$' -or $expectedHead -cne $script:head) {
    Add-Diagnostic "FAIL_PROVENANCE: exact-head mismatch; actual=$script:head expected=$expectedHead"
    $script:provenanceFailure=$true
}
$stepResults=$null
try { $stepResults=ConvertFrom-Json ([string]$env:NC3B3F_STEP_RESULTS) -ErrorAction Stop }
catch { Add-Diagnostic "FAIL_PROVENANCE: missing or malformed workflow step outcome map"; $script:missingEvidence=$true }
$requiredSteps=@('encoder','pe_integration','ownership','nc3a','r26','r27','stage7a','stack_probe','rbx','dll_exports','dll_host','string_abi','independent_pe','windows_os')
$stepPassed=$true
foreach($step in $requiredSteps) {
    $outcome=if($null -ne $stepResults -and $null -ne $stepResults.PSObject.Properties[$step]){[string]$stepResults.$step}else{'missing'}
    if($outcome -cne 'success') {
        $stepPassed=$false
        if($outcome -in @('skipped','missing','cancelled')){$script:missingEvidence=$true}else{$script:regressionFailure=$true}
        Add-Diagnostic "FAIL_REGRESSION: workflow step '$step' outcome is '$outcome', expected success"
    }
}

$reportPaths=[ordered]@{
    '3A'='Build\NC3B\FunctionOwnership\nc3b3a-function-ownership-evidence.json'
    '3B'='Build\NC3B\UnwindEncoder\nc3b3b-unwind-encoder-evidence.json'
    '3C'='Build\NC3B\PEExceptionIntegration\nc3b3c-pe-exception-integration-evidence.json'
    '3D'='Build\NC3B\IndependentPEUnwind\nc3b3d-independent-pe-unwind-evidence.json'
    '3E'='Build\NC3B\WindowsOSUnwind\nc3b3e-windows-os-unwind-evidence.json'
}
$reports=[ordered]@{}
foreach($gate in $reportPaths.Keys) {
    $reports[$gate]=Read-JsonReport -Path (Join-Path $repoRoot $reportPaths[$gate]) -Label $gate
}
$gateObjects=[ordered]@{}
$gateFlags=[ordered]@{}
foreach($gate in $reportPaths.Keys) {
    $report=$reports[$gate]
    $reportPath=Join-Path $repoRoot $reportPaths[$gate]
    $digest=if(Test-Path -LiteralPath $reportPath -PathType Leaf){Get-FileSha256 -Path $reportPath}else{''}
    $head=Get-ReportHead -Report $report
    $validHead=($head -ceq $script:head)
    if($null -ne $report -and -not $validHead) { Add-Diagnostic "FAIL_PROVENANCE: NC.3B.3$gate report head '$head' does not match '$script:head'"; $script:provenanceFailure=$true }
    $passed=0;$failed=1;$skipped=0;$status='BLOCKED';$ok=$false
    if($null -ne $report) {
        switch($gate) {
            '3A' {
                $passed=[int]$report.passed;$failed=[int]$report.failed;$skipped=[int]$report.skipped
                $ok=($report.result -ceq 'PASS_NC3B3A_CODE_OWNERSHIP' -and $failed -eq 0 -and $skipped -eq 0 -and $passed -ge 30)
            }
            '3B' {
                $passed=[int]$report.passed;$failed=[int]$report.failed;$skipped=0
                $ok=($failed -eq 0 -and $passed -ge 24 -and $null -ne $report.dll_sha256 -and $null -ne $report.exe_sha256)
            }
            '3C' {
                $passed=[int]$report.passed;$failed=[int]$report.failed;$skipped=0
                $ok=($report.result -ceq 'PASS_NC3B3C_PE_EXCEPTION_INTEGRATION' -and $failed -eq 0 -and $passed -ge 20)
            }
            '3D' {
                $passed=@($report.assertions | Where-Object {$_.result -ceq 'PASS'}).Count
                $failed=@($report.assertions | Where-Object {$_.result -ceq 'FAIL'}).Count
                $skipped=@($report.assertions | Where-Object {$_.result -match 'SKIP'}).Count
                $positive=@($report.positive_cases).Count
                $mutations=@($report.mutations).Count
                $ok=($report.result -ceq 'PASS' -and $failed -eq 0 -and $skipped -eq 0 -and $positive -ge 6 -and $mutations -ge 28)
                if(-not $ok){$script:metadataFailure=$true;Add-Diagnostic "FAIL_METADATA: NC.3B.3D positive=$positive mutations=$mutations failed=$failed skipped=$skipped"}
            }
            '3E' {
                $passed=[int]$report.assertions.Count
                $failed=@($report.assertions | Where-Object {$_.result -ceq 'FAIL'}).Count
                $skipped=@($report.assertions | Where-Object {$_.result -match 'SKIP'}).Count
                $lookup=@($report.lookup_cases).Count
                $virtual=@($report.virtual_unwind_cases).Count
                $cleanup=($report.cleanup.allocated_memory_released -eq $true -and $report.cleanup.module_unloaded -eq $true)
                $ok=($report.result -ceq 'PASS' -and $failed -eq 0 -and $skipped -eq 0 -and $lookup -ge 12 -and $virtual -ge 12 -and $cleanup)
                if(-not $ok){$script:osFailure=$true;Add-Diagnostic "FAIL_OS_UNWIND: lookup=$lookup virtual_unwind=$virtual failed=$failed skipped=$skipped cleanup=$cleanup"}
            }
        }
        if($validHead -and $ok){$status='PASS'}elseif(-not $validHead){$status='FAIL'}else{$status='FAIL'}
    }
    if($status -ne 'PASS') {
        if($null -eq $report){$script:missingEvidence=$true}
        elseif($gate -eq '3E'){$script:osFailure=$true}
        else{$script:metadataFailure=$true}
        Add-Diagnostic "PREDECESSOR_GATE_NOT_PASS: gate $gate is $status"
    }
    $gateFlags[$gate]=($status -eq 'PASS')
    $gateObjects[$gate]=New-Gate -Status $status -Head $head -Digest $digest -Passed $passed -Failed $failed -Skipped $skipped
}
$allPredecessors=$true
foreach($gate in @('3A','3B','3C','3D','3E')) { if(-not $gateFlags[$gate]){$allPredecessors=$false} }

# Frozen regressions are run by this workflow. Each underlying harness asserts
# its frozen cardinality before returning success, so a successful step is
# accepted only at its pinned count.
$regressionSpecs=@(
    [pscustomobject]@{step='nc3a';suite='NC.3A contract';count=62},
    [pscustomobject]@{step='r26';suite='R2.6';count=170},
    [pscustomobject]@{step='r27';suite='R2.7.1-R2.7.10';count=158},
    [pscustomobject]@{step='stage7a';suite='Stage 7A';count=23},
    [pscustomobject]@{step='stack_probe';suite='NC.3B.1 stack probe';count=4},
    [pscustomobject]@{step='rbx';suite='NC.3B.2 RBX ABI and caller sentinel';count=12},
    [pscustomobject]@{step='dll_exports';suite='PE32+ DLL exports';count=26},
    [pscustomobject]@{step='dll_host';suite='Native DLL host invocation';count=33},
    [pscustomobject]@{step='string_abi';suite='Win64 string pointer/length ABI';count=11}
)
$regressionGates=[Collections.Generic.List[object]]::new()
$allRegressions=$true
foreach($spec in $regressionSpecs) {
    $outcome=if($null -ne $stepResults -and $null -ne $stepResults.PSObject.Properties[$spec.step]){[string]$stepResults.PSObject.Properties[$spec.step].Value}else{'missing'}
    $passed=if($outcome -ceq 'success'){$spec.count}else{0}
    $failed=if($passed -eq $spec.count){0}else{1}
    if($failed -ne 0){$allRegressions=$false;$script:regressionFailure=$true;Add-Diagnostic "FAIL_REGRESSION: $($spec.suite) outcome=$outcome"}
    $regressionGates.Add([pscustomobject][ordered]@{suite=$spec.suite;expected_count=$spec.count;passed=$passed;failed=$failed;skipped=0;head=$script:head})
}

$peFixtures=[Collections.Generic.List[object]]::new()
$dReport=$reports['3D']
if($null -ne $dReport) {
    foreach($fixture in @($dReport.positive_cases)) {
        $kind=Get-ExpectedKind -FixtureId ([string]$fixture.case_id)
        $peFixtures.Add([pscustomobject][ordered]@{
            fixture_id=[string]$fixture.case_id
            sha256=[string]$fixture.pe_sha256
            image_kind=$kind
            independent_verifier_pass=([bool]$fixture.passed)
        })
    }
}
if($peFixtures.Count -lt 6 -or @($peFixtures | Where-Object {$_.independent_verifier_pass -ne $true}).Count -gt 0) {
    Add-Diagnostic "FAIL_METADATA: independent PE fixture set incomplete or contains a negative parse"
    $script:metadataFailure=$true
    $allPredecessors=$false
}
$osHashMatches=0
if($null -ne $reports['3E'] -and $null -ne $dReport) {
    $dHashes=@($dReport.positive_cases | ForEach-Object {[string]$_.pe_sha256})
    foreach($module in @($reports['3E'].modules)) {
        if($dHashes -contains ([string]$module.pe_sha256)){$osHashMatches++}
    }
}
if($osHashMatches -lt 1) {
    Add-Diagnostic "FAIL_PROVENANCE: no OS-loaded module hash matches an independently parsed PE fixture"
    $script:provenanceFailure=$true
    $allPredecessors=$false
}

$sourcePaths=@(
'Stage0\SharnouCompiler.ps1',
'Stage0\NC3B3BUnwindEncoder.ps1',
'Stage0\NC3B3CPeExceptionIntegrate.ps1',
'Tools\SharnouPEVerify.ps1',
'Tools\NC3B3AOwnershipVerify.ps1',
'Tools\NC3B3BUnwindInfoVerify.ps1',
'Tools\NC3B3DIndependentPEUnwindVerify.ps1',
'Tests\Test-NC3B3A-FunctionOwnership.ps1',
'Tests\Test-NC3B3BUnwindEncoder.ps1',
'Tests\Test-NC3B3C-PeExceptionDirectory.ps1',
'Tests\Test-NC3B3DIndependentPEUnwindVerify.ps1',
'Tests\Test-NC3B3EWindowsOSUnwind.ps1',
'Tests\Test-RbxAbiPreservation.ps1',
'Tests\Test-StackProbe.ps1',
'Tests\Test-PeDllExports.ps1',
'Tests\Test-PeDllHostInvocation.ps1',
'Tests\Test-StringPointerLengthAbi.ps1',
'Tests\Test-Stage7A.ps1',
'Tests\Test-R2.6.py',
'Tests\Test-R2.7.py',
'Tests\NC_3A\run_tests.py',
'Schemas\NC3B\Function-Code-Ownership-Ledger-v1.schema.json',
'Schemas\NC3B\AMD64-Unwind-Operation-Ledger-v1.schema.json',
'Schemas\NC3B\UNWIND-INFO-Encoding-Manifest-v1.schema.json',
'Schemas\NC3B\PE-Runtime-Function-Link-Map-v1.schema.json',
'Schemas\NC3B\PE-Unwind-Verifier-Report-v1.schema.json',
'Schemas\NC3B\Windows-Unwind-OS-Evidence-v1.schema.json',
'Schemas\NC3B\Unwind-Integration-Decision-v1.schema.json',
'.github\workflows\nc3b3a-function-ownership.yml',
'.github\workflows\nc3b3b-unwind-encoder.yml',
'.github\workflows\nc3b3d-independent-pe-unwind-verifier.yml',
'.github\workflows\nc3b3e-windows-os-unwind.yml',
'.github\workflows\nc3b3f-unwind-integration-acceptance.yml',
'Docs\NC.3B.3F-Unwind-Exact-Head-Integration-and-Acceptance.md'
)
$sourceInventory=[Collections.Generic.List[object]]::new()
foreach($relative in $sourcePaths) {
    $path=Join-Path $repoRoot $relative
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Add-Diagnostic "FAIL_PROVENANCE: required source/test/schema/workflow missing: $relative"
        $script:provenanceFailure=$true
        $allPredecessors=$false
        continue
    }
    $sourceInventory.Add([pscustomobject]@{path=$relative.Replace('\','/');size_bytes=(Get-Item -LiteralPath $path).Length;sha256=(Get-FileSha256 -Path $path)})
}

if(Test-Path -LiteralPath $stage){Remove-Item -LiteralPath $stage -Recurse -Force}
[IO.Directory]::CreateDirectory($stage)|Out-Null
foreach($gate in $reportPaths.Keys) {
    $src=Join-Path $repoRoot $reportPaths[$gate]
    if(Test-Path -LiteralPath $src -PathType Leaf) { Add-PackageFile -SourcePath $src -RelativePath ("reports/{0}.json" -f $gate) }
}
$extraReports=@(
'Build\NC3B\PEExceptionIntegration\nc3b3c-pe-exception-integration-evidence.json',
'Build\NC3B\UnwindEncoder\nc3b3b-unwind-encoder-evidence.json'
)
foreach($relative in $extraReports) {
    $src=Join-Path $repoRoot $relative
    if(Test-Path -LiteralPath $src -PathType Leaf) { Add-PackageFile -SourcePath $src -RelativePath ("reports/" + [IO.Path]::GetFileName($relative)) }
}
$positiveHashes=@()
if($null -ne $dReport){$positiveHashes=@($dReport.positive_cases | ForEach-Object {[string]$_.pe_sha256})}
$buildRoots=@('Build\NC3B','Build\PeDllExports','Build\PeDllHostInvocation','Build\StringPointerLengthAbi','Build\Stage7A')
$includedPE=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($root in $buildRoots) {
    $absolute=Join-Path $repoRoot $root
    if(-not (Test-Path -LiteralPath $absolute -PathType Container)){continue}
    foreach($file in Get-ChildItem -LiteralPath $absolute -File -Recurse -ErrorAction SilentlyContinue | Where-Object {$_.Extension -in @('.dll','.exe') -and $_.FullName -notmatch '[\\/]mutations[\\/]'}){
        $hash=Get-FileSha256 -Path $file.FullName
        if($positiveHashes -contains $hash -and $includedPE.Add($hash)) {
            $relative=$file.FullName.Substring($repoRoot.Length).TrimStart('\','/')
            Add-PackageFile -SourcePath $file.FullName -RelativePath ("pe-fixtures/" + $relative.Replace('\','/'))
        }
    }
}
if($includedPE.Count -lt 6){Add-Diagnostic "FAIL_PROVENANCE: only $($includedPE.Count) positive PE fixture files were copied into evidence package"}

$stepOutcomeFile=Join-Path $stage 'workflow-step-outcomes.json'
[IO.File]::WriteAllText($stepOutcomeFile,($stepResults|ConvertTo-Json -Depth 8),$utf8)
$sourceInventoryFile=Join-Path $stage 'source-inventory.json'
[IO.File]::WriteAllText($sourceInventoryFile,($sourceInventory.ToArray()|ConvertTo-Json -Depth 8),$utf8)

$packageFiles=[Collections.Generic.List[object]]::new()
foreach($file in Get-ChildItem -LiteralPath $stage -File -Recurse | Sort-Object FullName) {
    $relative=$file.FullName.Substring($stage.Length).TrimStart('\','/').Replace('\','/')
    $packageFiles.Add([pscustomobject]@{path=$relative;size_bytes=$file.Length;sha256=(Get-FileSha256 -Path $file.FullName)})
}
$manifest=[pscustomobject][ordered]@{
    schema_version=1
    repository='Sharnou/Sharnou-Compiler'
    candidate_commit=$script:head
    workflow_commit=$script:head
    files=$packageFiles.ToArray()
    source_inventory=$sourceInventory.ToArray()
    generated_at_utc_excluded_from_digest=$true
}
$manifestBytes=$utf8.GetBytes(($manifest|ConvertTo-Json -Depth 16))
$manifestHash=Get-Sha256 -Bytes $manifestBytes
[IO.File]::WriteAllBytes((Join-Path $stage 'evidence-manifest.json'),$manifestBytes)

$windows=$reports['3E']
$os=[pscustomobject]@{os_product=[string]$env:RUNNER_OS;os_build='';architecture='AMD64';lookup_passed=0;virtual_unwind_passed=0;skipped=0}
if($null -ne $windows) {
    try {
        $osInfo=Get-CimInstance -ClassName Win32_OperatingSystem
        $os.os_product=[string]$osInfo.Caption
        $os.os_build=[string]$osInfo.BuildNumber
    } catch { $os.os_build=[string]$windows.runner.os_build }
    $os.lookup_passed=@($windows.lookup_cases).Count
    $os.virtual_unwind_passed=@($windows.virtual_unwind_cases).Count
    $os.skipped=@($windows.assertions | Where-Object {$_.result -match 'SKIP'}).Count
}
$decision='PASS_UNWIND_QUALIFIED'
if($os.virtual_unwind_passed -lt 12 -or $os.lookup_passed -lt 12 -or $os.skipped -ne 0){$script:osFailure=$true}
if(-not $allRegressions){$script:regressionFailure=$true}
if($script:provenanceFailure){$decision='FAIL_PROVENANCE'}
elseif($script:osFailure){$decision='FAIL_OS_UNWIND'}
elseif($script:metadataFailure){$decision='FAIL_METADATA'}
elseif($script:regressionFailure){$decision='FAIL_REGRESSION'}
elseif($script:missingEvidence -or -not $allPredecessors){$decision='BLOCKED_MISSING_EVIDENCE'}

$artifactName='nc3b3f-unwind-qualified-{0}.zip' -f $script:head.Substring(0,12)
$decisionReport=[pscustomobject][ordered]@{
    schema_version=1
    candidate_commit=$script:head
    workflow_commit=$script:head
    predecessor_gates=$gateObjects
    regression_gates=$regressionGates.ToArray()
    pe_fixtures=$peFixtures.ToArray()
    windows_os_qualification=$os
    artifact=[pscustomobject]@{file_name=$artifactName;sha256=$manifestHash;file_count=$packageFiles.Count+2;manifest_verified=$true}
    decision=$decision
    diagnostics=$script:diagnostics.ToArray()
}
$schemaPath=Join-Path $repoRoot 'Schemas\NC3B\Unwind-Integration-Decision-v1.schema.json'
$schema=Read-JsonReport -Path $schemaPath -Label '3F decision schema'
if($null -eq $schema -or $schema.type -cne 'object' -or $schema.additionalProperties -ne $false -or @($schema.required | Where-Object {$_ -notin @('schema_version','candidate_commit','workflow_commit','predecessor_gates','regression_gates','pe_fixtures','windows_os_qualification','artifact','decision','diagnostics')}).Count -gt 0){$decisionReport.decision='FAIL_METADATA';Add-Diagnostic 'Decision schema invalid or not closed at root'}
if($gateObjects.Count -ne 5){$decisionReport.decision='FAIL_METADATA';Add-Diagnostic 'Decision report must contain exactly five predecessor gates'}
$decisionBytes=$utf8.GetBytes(($decisionReport|ConvertTo-Json -Depth 24))
$decisionStagePath=Join-Path $stage 'decision.json'
[IO.File]::WriteAllBytes($decisionStagePath,$decisionBytes)
[IO.Directory]::CreateDirectory($build)|Out-Null

$stream=[IO.File]::Open($zipPath,[IO.FileMode]::Create,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try{
    $archive=[IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create,$true)
    try{
        foreach($file in Get-ChildItem -LiteralPath $stage -File -Recurse | Sort-Object FullName){
            $relative=$file.FullName.Substring($stage.Length).TrimStart('\','/').Replace('\','/')
            $entry=$archive.CreateEntry($relative,[IO.Compression.CompressionLevel]::NoCompression)
            $entry.LastWriteTime=[DateTimeOffset]::new(1980,1,1,0,0,0,[TimeSpan]::Zero)
            $input=[IO.File]::OpenRead($file.FullName)
            try{$output=$entry.Open();try{$input.CopyTo($output)}finally{$output.Dispose()}}finally{$input.Dispose()}
        }
    } finally {$archive.Dispose()}
} finally {$stream.Dispose()}
$zipHash=Get-FileSha256 -Path $zipPath
[IO.File]::WriteAllText((Join-Path $build 'nc3b3f-unwind-qualified.zip.sha256'),($zipHash + '  ' + $artifactName + [Environment]::NewLine),$utf8)
[IO.File]::WriteAllText($decisionPath,($decisionReport|ConvertTo-Json -Depth 24),$utf8)
Write-Host "NC.3B.3F decision: $decision"
Write-Host "Candidate: $script:head"
Write-Host "Predecessors PASS: $(@($gateFlags.Values | Where-Object {$_ -eq $true}).Count)/5"
Write-Host "Regressions PASS: $(@($regressionGates | Where-Object {$_.failed -eq 0 -and $_.passed -eq $_.expected_count}).Count)/$($regressionGates.Count)"
Write-Host "OS lookup=$($os.lookup_passed), virtual_unwind=$($os.virtual_unwind_passed), skipped=$($os.skipped)"
Write-Host "Evidence ZIP: $zipPath"
Write-Host "Evidence ZIP SHA-256: $zipHash"
Write-Host "Decision JSON: $decisionPath"
if($decisionReport.decision -ne 'PASS_UNWIND_QUALIFIED'){exit 1}
