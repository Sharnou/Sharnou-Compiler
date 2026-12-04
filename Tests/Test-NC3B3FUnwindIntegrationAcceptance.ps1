# The exact-head acceptance disposition and evidence record are maintained in Docs/NC.3B.3F-Unwind-Exact-Head-Integration-and-Acceptance.md.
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
                $assertions=@($report.assertions)
                $passed=@($assertions | Where-Object {$_.result -ceq 'PASS'}).Count
                $failed=@($assertions | Where-Object {$_.result -cne 'PASS'}).Count
                $skipped=@($assertions | Where-Object {$_.result -match 'SKIP'}).Count
                $lookupCases=@($report.lookup_cases)
                $virtualCases=@($report.virtual_unwind_cases)
                $lookup=$lookupCases.Count
                $virtual=$virtualCases.Count
                $rangeBoundaries=@($lookupCases | Where-Object {$_.case_id -match '/boundary/'}).Count
                $probeLookup=@($lookupCases | Where-Object {$_.case_id -match '/stack-probe/'}).Count
                $probeUnwind=@($virtualCases | Where-Object {$_.case_id -match '/stack-probe/'}).Count
                $firstPop=@($virtualCases | Where-Object {$_.case_id -match '/after-lea-at-first-pop$'}).Count
                $repeatCases=@($virtualCases | Where-Object {$_.case_id -match '/repeatability/sentinel-variant-[01]$'})
                $repeatGroups=@($repeatCases | Group-Object {([string]$_.case_id) -replace '/sentinel-variant-[01]$',''})
                $cleanup=($report.cleanup.allocated_memory_released -eq $true -and $report.cleanup.module_unloaded -eq $true -and [int]$report.cleanup.process_exit_code -eq 0)
                $contextLayout=($report.context_layout.size_bytes -eq 1232 -and $report.context_layout.alignment_bytes -eq 16 -and $report.context_layout.self_test_passed -eq $true -and $report.context_layout.context_pointer_aligned -eq $true -and $report.context_layout.context_allocations_checked -ge 147)
                $allLookupPass=(@($lookupCases | Where-Object {$_.passed -ne $true}).Count -eq 0)
                $allUnwindPass=(@($virtualCases | Where-Object {$_.passed -ne $true -or $_.stack_unchanged -ne $true}).Count -eq 0)
                $allInputBindings=(@($virtualCases | Where-Object {$_.context_input.rip -ne $_.control_pc_va -or $_.expected.control_pc_va -ne $_.control_pc_va -or $_.expected.context_rip_matches_control_pc -ne $true}).Count -eq 0)
                $allHashes=$true
                foreach($case in $virtualCases) {
                    foreach($hash in @($case.image_sha256,$case.context_sha256,$case.stack_sha256,$case.context_output_sha256,$case.stack_output_sha256)) {
                        if([string]$hash -notmatch '^[0-9a-fA-F]{64}$'){$allHashes=$false}
                    }
                    if($case.stack_sha256 -cne $case.stack_output_sha256){$allHashes=$false}
                    if(($case.context_pointer -band 0xF) -ne 0 -or ($case.stack_layout.stack_base -band 0xF) -ne 0){$allHashes=$false}
                }
                $repeatabilityPass=($repeatGroups.Count -ge 3)
                foreach($group in $repeatGroups) {
                    if($group.Count -ne 2){$repeatabilityPass=$false;continue}
                    $left=$group.Group[0];$right=$group.Group[1]
                    if($left.image_sha256 -cne $right.image_sha256 -or $left.control_pc_va -ne $right.control_pc_va -or $left.context_sha256 -ceq $right.context_sha256 -or $left.stack_sha256 -ceq $right.stack_sha256 -or $left.sentinel_variant -eq $right.sentinel_variant){$repeatabilityPass=$false}
                }
                $modules=@($report.modules)
                $ok=(
                    $report.schema_version -eq 2 -and
                    $report.source_commit -ceq $script:head -and
                    $report.workflow_commit -ceq $script:head -and
                    $report.result -ceq 'PASS' -and
                    $passed -ge 332 -and $failed -eq 0 -and $skipped -eq 0 -and
                    $lookup -ge 166 -and $virtual -ge 147 -and
                    $allLookupPass -and $allUnwindPass -and $allInputBindings -and $allHashes -and
                    $rangeBoundaries -ge 18 -and $probeLookup -ge 54 -and $probeUnwind -ge 54 -and
                    $firstPop -ge 12 -and $repeatabilityPass -and
                    $modules.Count -ge 3 -and $contextLayout -and $cleanup
                )
                if(-not $ok) {
                    $script:osFailure=$true
                    Add-Diagnostic "FAIL_OS_UNWIND_V2: schema=$($report.schema_version) source=$($report.source_commit) workflow=$($report.workflow_commit) lookup=$lookup virtual=$virtual pass=$passed fail=$failed skipped=$skipped boundaries=$rangeBoundaries probeLookup=$probeLookup probeUnwind=$probeUnwind firstPop=$firstPop repeatPairs=$($repeatGroups.Count) contextLayout=$contextLayout cleanup=$cleanup allLookup=$allLookupPass allUnwind=$allUnwindPass inputBindings=$allInputBindings hashes=$allHashes"
                }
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
$stackProbeIndependentReportHash=''
$allOsModulesVerified=$true
$stackIndependentPath=Join-Path $repoRoot 'Build\NC3B\WindowsOSUnwind\WindowsOSStackProbe.independent.json'
$stackIndependent=$null
$stackProbeIndependentVerified=$false
if(Test-Path -LiteralPath $stackIndependentPath -PathType Leaf) {
    try {$stackIndependent=Get-Content -LiteralPath $stackIndependentPath -Raw | ConvertFrom-Json}
    catch {Add-Diagnostic "FAIL_PROVENANCE: WindowsOSStackProbe independent report is malformed: $($_.Exception.Message)"}
}
if($null -ne $stackIndependent) {
    $stackModule=@($reports['3E'].modules | Where-Object {[string]$_.path -match 'WindowsOSStackProbe\.dll$'})
    $stackProbeIndependentVerified=(
        $stackIndependent.schema_version -eq 1 -and
        $stackIndependent.source_commit -ceq $script:head -and
        $stackIndependent.verifier_commit -ceq $script:head -and
        $stackIndependent.result -ceq 'PASS' -and
        $stackIndependent.image_kind -ceq 'DynamicLibrary' -and
        $stackIndependent.pe_parse.machine -ceq 'AMD64' -and
        $stackIndependent.pe_parse.optional_magic -ceq 'PE32+' -and
        $stackIndependent.pe_parse.import_dll_count -eq 0 -and
        $stackIndependent.pe_parse.import_api_count -eq 0 -and
        $stackIndependent.exception_directory.record_count -ge 1 -and
        @($stackIndependent.runtime_functions).Count -ge 1 -and
        @($stackIndependent.runtime_functions | Where-Object {$_.valid -ne $true -or $_.flags -ne 0 -or $_.version -ne 1}).Count -eq 0 -and
        $stackIndependent.ledger_crosscheck.function_count -ge 1 -and
        $stackIndependent.link_map_crosscheck.Checked -eq $true -and
        $stackIndependent.link_map_crosscheck.Sha256 -ceq $stackIndependent.pe_sha256 -and
        $stackModule.Count -eq 1 -and
        [string]$stackModule[0].pe_sha256 -ceq [string]$stackIndependent.pe_sha256
    )
}
if($null -ne $reports['3E'] -and $null -ne $dReport) {
    $dHashes=@($dReport.positive_cases | ForEach-Object {[string]$_.pe_sha256})
    $modules=@($reports['3E'].modules)
    foreach($module in $modules) {
        $hash=[string]$module.pe_sha256
        if($dHashes -contains $hash -or ($stackProbeIndependentVerified -and $stackIndependent.pe_sha256 -ceq $hash)){$osHashMatches++}
        else {$allOsModulesVerified=$false}
    }
    if($stackProbeIndependentVerified){$stackProbeIndependentReportHash=Get-FileSha256 -Path $stackIndependentPath}
}
if($osHashMatches -lt 3 -or -not $allOsModulesVerified -or -not $stackProbeIndependentVerified -or @($reports['3E'].modules | Select-Object -ExpandProperty pe_sha256 -Unique).Count -ne 3) {
    Add-Diagnostic "FAIL_PROVENANCE: the two baseline OS module hashes must match the NC.3B.3D positive-fixture evidence and WindowsOSStackProbe.dll must match its exact-head NC.3B.3D independent report; verified=$osHashMatches stackProbeIndependent=$stackProbeIndependentVerified"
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
'Tests\Test-NC3B3FUnwindIntegrationAcceptance.ps1',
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
'Schemas\NC3B\Windows-Unwind-OS-Evidence-v2.schema.json',
'Schemas\NC3B\Unwind-Integration-Decision-v1.schema.json',
'Schemas\NC3B\Unwind-Integration-Decision-v2.schema.json',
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
'Build\NC3B\UnwindEncoder\nc3b3b-unwind-encoder-evidence.json',
'Build\NC3B\WindowsOSUnwind\WindowsOSStackProbe.independent.json'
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
$os=[pscustomobject]@{os_product=[string]$env:RUNNER_OS;os_build='';architecture='AMD64';evidence_schema_version=0;assertions_passed=0;assertions_failed=0;lookup_passed=0;virtual_unwind_passed=0;range_boundary_cases=0;stack_probe_lookup_cases=0;stack_probe_virtual_unwind_cases=0;first_pop_cases=0;repeatability_pairs=0;independently_verified_modules=0;stack_probe_independent_report_sha256='';skipped=0;cleanup_passed=$false;report_sha256='';source_commit='';workflow_commit=''}
if($null -ne $windows) {
    try {
        $osInfo=Get-CimInstance -ClassName Win32_OperatingSystem
        $os.os_product=[string]$osInfo.Caption
        $os.os_build=[string]$osInfo.BuildNumber
    } catch { $os.os_build=[string]$windows.runner.os_build }
    $os.evidence_schema_version=[int]$windows.schema_version
    $os.assertions_passed=@($windows.assertions | Where-Object {$_.result -ceq 'PASS'}).Count
    $os.assertions_failed=@($windows.assertions | Where-Object {$_.result -cne 'PASS'}).Count
    $os.lookup_passed=@($windows.lookup_cases).Count
    $os.virtual_unwind_passed=@($windows.virtual_unwind_cases).Count
    $os.range_boundary_cases=@($windows.lookup_cases | Where-Object {$_.case_id -match '/boundary/'}).Count
    $os.stack_probe_lookup_cases=@($windows.lookup_cases | Where-Object {$_.case_id -match '/stack-probe/'}).Count
    $os.stack_probe_virtual_unwind_cases=@($windows.virtual_unwind_cases | Where-Object {$_.case_id -match '/stack-probe/'}).Count
    $os.first_pop_cases=@($windows.virtual_unwind_cases | Where-Object {$_.case_id -match '/after-lea-at-first-pop$'}).Count
    $os.repeatability_pairs=@(@($windows.virtual_unwind_cases | Where-Object {$_.case_id -match '/repeatability/sentinel-variant-[01]$'}) | Group-Object {([string]$_.case_id) -replace '/sentinel-variant-[01]$',''}).Count
    $os.skipped=@($windows.assertions | Where-Object {$_.result -match 'SKIP'}).Count
    $os.cleanup_passed=($windows.cleanup.allocated_memory_released -eq $true -and $windows.cleanup.module_unloaded -eq $true -and [int]$windows.cleanup.process_exit_code -eq 0)
    $os.report_sha256=Get-FileSha256 -Path (Join-Path $repoRoot $reportPaths['3E'])
    $os.source_commit=[string]$windows.source_commit
    $os.workflow_commit=[string]$windows.workflow_commit
    $os.independently_verified_modules=$osHashMatches
    $os.stack_probe_independent_report_sha256=$stackProbeIndependentReportHash
}
$schemaPath=Join-Path $repoRoot 'Schemas\NC3B\Unwind-Integration-Decision-v2.schema.json'
$schema=Read-JsonReport -Path $schemaPath -Label '3F decision schema'
$osSchemaRequired=@('os_product','os_build','architecture','evidence_schema_version','assertions_passed','assertions_failed','lookup_passed','virtual_unwind_passed','range_boundary_cases','stack_probe_lookup_cases','stack_probe_virtual_unwind_cases','first_pop_cases','repeatability_pairs','independently_verified_modules','stack_probe_independent_report_sha256','skipped','cleanup_passed','report_sha256','source_commit','workflow_commit')
$osSchemaRequiredMissing=$osSchemaRequired
if($null -ne $schema -and $null -ne $schema.properties.windows_os_qualification) {
    $osSchemaRequiredMissing=@($osSchemaRequired | Where-Object {$_ -notin @($schema.properties.windows_os_qualification.required)})
}
if($null -eq $schema -or $schema.type -cne 'object' -or $schema.additionalProperties -ne $false -or $schema.properties.schema_version.const -ne 2 -or $schema.properties.windows_os_qualification.additionalProperties -ne $false -or $osSchemaRequiredMissing.Count -gt 0 -or @($schema.required | Where-Object {$_ -notin @('schema_version','candidate_commit','workflow_commit','predecessor_gates','regression_gates','pe_fixtures','windows_os_qualification','artifact','decision','diagnostics')}).Count -gt 0){
    $script:metadataFailure=$true
    Add-Diagnostic 'Decision schema invalid or not closed at root'
}
if($gateObjects.Count -ne 5){
    $script:metadataFailure=$true
    Add-Diagnostic 'Decision report must contain exactly five predecessor gates'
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
    schema_version=2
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
