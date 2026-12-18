[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\NC3B3AOwnershipVerify.ps1'
$build = Join-Path $repoRoot 'Build\NC3B\FunctionOwnership'
$dllSource = Join-Path $build 'FunctionOwnershipProbe.sharnou'
$exeSource = Join-Path $build 'EntryOwnershipProbe.sharnou'
$dllPath = Join-Path $build 'FunctionOwnershipProbe.dll'
$exePath = Join-Path $build 'EntryOwnershipProbe.exe'
$dllLedgerPath = $dllPath + '.nc3b3a.json'
$exeLedgerPath = $exePath + '.nc3b3a.json'
$evidencePath = Join-Path $build 'nc3b3a-function-ownership-evidence.json'
$utf8 = [Text.UTF8Encoding]::new($false)
$script:passed = 0
$script:failed = 0
$script:skipped = 0
$script:assertions = [Collections.Generic.List[object]]::new()

function Record-Result {
    param([string]$Name,[bool]$Success,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success) { $script:passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:failed++; Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red }
}
function Get-ObjectClone {
    param([object]$Value)
    return (ConvertFrom-Json -InputObject ($Value | ConvertTo-Json -Depth 24))
}
function Invoke-IndependentVerifier {
    param([string]$Image,[string]$Ledger)
    & $verifier -ImagePath $Image -LedgerPath $Ledger -ExpectedHeadSha $env:SHARNOU_EXACT_HEAD_SHA
}
function Invoke-ExpectedVerifierReject {
    param([string]$Name,[object]$MutatedLedger,[string]$MutationDirectory)
    $path=Join-Path $MutationDirectory ($Name.Replace(' ','_')+'.json')
    [IO.File]::WriteAllText($path,($MutatedLedger | ConvertTo-Json -Depth 24),$utf8)
    $rejected=$false
    try { Invoke-IndependentVerifier -Image $dllPath -Ledger $path | Out-Null }
    catch { $rejected=$true }
    Record-Result -Name $Name -Success $rejected -Detail 'Independent verifier accepted an adversarially mutated ownership ledger.'
}
function Test-SchemaObjectShape {
    param([object]$Record,[object]$SchemaNode)
    if($null -eq $Record -or $null -eq $SchemaNode) { return $false }
    $allowed=@($SchemaNode.properties.PSObject.Properties.Name)
    $required=@($SchemaNode.required)
    $actual=@($Record.PSObject.Properties.Name)
    foreach($key in $required) { if($actual -notcontains [string]$key) { return $false } }
    foreach($key in $actual) { if($allowed -notcontains [string]$key) { return $false } }
    return $true
}
function Get-FileSha256 {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
try {
    if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'NC.3B.3A qualification requires a 64-bit Windows runner and 64-bit PowerShell.' }
    $schemaPath = Join-Path $repoRoot 'Schemas\NC3B\Function-Code-Ownership-Ledger-v1.schema.json'
    foreach($path in @($compiler,$verifier,$schemaPath)) { if(-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required input is missing: $path" } }
    $ownershipSchema = Get-Content -LiteralPath $schemaPath -Raw | ConvertFrom-Json
    if([string]$env:SHARNOU_EXACT_HEAD_SHA -notmatch '^[a-fA-F0-9]{40}$') {
        $head = (& git -C $repoRoot rev-parse HEAD).Trim()
        if($head -notmatch '^[a-fA-F0-9]{40}$') { throw 'Could not bind qualification to a full exact source commit SHA.' }
        $env:SHARNOU_EXACT_HEAD_SHA = $head
    }
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    foreach($old in @($dllPath,$exePath,$dllLedgerPath,$exeLedgerPath,$evidencePath)) { if(Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force } }

    $dllText = @'
export fn Alpha(string left, string right) {
    let equal = sh_string_equal(left, right);
    let filled = sh_memory_fill(8, 65);
    return equal + filled;
}
export fn Beta(string left, string right) {
    let length = sh_string_length(left);
    let divisor = length - 1;
    return length / divisor;
}
fn Inner(int value) {
    let adjusted = value + 3;
    return adjusted / value;
}
fn Outer(int value) {
    let adjusted = value + 2;
    return Inner(adjusted);
}
'@
    $exeText = @'
let render = sh_d3d11_render_demo("NC3B3A", 1);
let total = render + 1;
print("NC3B3A ownership test");
'@
    [IO.File]::WriteAllText($dllSource,$dllText,$utf8)
    [IO.File]::WriteAllText($exeSource,$exeText,$utf8)
    Record-Result -Name '64-bit Windows qualification host is available' -Success $true
    Record-Result -Name 'Compiler and independent verifier source files exist' -Success $true

    & $compiler -Source $dllSource -Output $dllPath -OutputKind DynamicLibrary
    Record-Result -Name 'Compiler emits the multi-function no-import DLL fixture' -Success ((Test-Path -LiteralPath $dllPath -PathType Leaf) -and (Test-Path -LiteralPath $dllLedgerPath -PathType Leaf))
    if(-not (Test-Path -LiteralPath $dllPath -PathType Leaf) -or -not (Test-Path -LiteralPath $dllLedgerPath -PathType Leaf)) { throw 'DLL fixture or function ownership ledger was not generated.' }
    Invoke-IndependentVerifier -Image $dllPath -Ledger $dllLedgerPath
    Record-Result -Name 'Independent verifier accepts actual DLL .text bytes and ownership ledger' -Success $true

    $dllLedger = Get-Content -LiteralPath $dllLedgerPath -Raw | ConvertFrom-Json
    Record-Result -Name 'DLL ownership sidecar root conforms to v1 schema allowlist and required fields' -Success (Test-SchemaObjectShape -Record $dllLedger -SchemaNode $ownershipSchema)
    $dllFunctions = @($dllLedger.functions)
    $functionSchema = $ownershipSchema.'$defs'.function
    $prologueOperationSchema = $ownershipSchema.'$defs'.prologueOperation
    $branchEdgeSchema = $ownershipSchema.'$defs'.branchEdge
    $leafRangeSchema = $ownershipSchema.'$defs'.leafRange
    $nativeStructProperties = @(
        'native_struct_frame_layout',
        'native_struct_local_objects',
        'native_struct_init_events',
        'native_struct_store_events',
        'native_struct_address_events'
    )
    $declaredFunctionProperties = @($functionSchema.properties.PSObject.Properties.Name)
    $missingNativeStructProperties = @($nativeStructProperties | Where-Object { $declaredFunctionProperties -notcontains $_ })
    Record-Result -Name 'Function-record schema explicitly allowlists all five NativeStruct properties' -Success ($missingNativeStructProperties.Count -eq 0) -Detail "Missing: $($missingNativeStructProperties -join ', ')."
    Record-Result -Name 'Function-record schema continues to reject every unapproved property' -Success ($functionSchema.additionalProperties -eq $false)
    Record-Result -Name 'Every DLL function record conforms to v1 schema allowlist and required fields' -Success (@($dllFunctions | Where-Object { -not (Test-SchemaObjectShape -Record $_ -SchemaNode $functionSchema) }).Count -eq 0)
    $dllNativeMetadataComplete = $true
    foreach($record in $dllFunctions){foreach($propertyName in $nativeStructProperties){if($null -eq $record.PSObject.Properties[$propertyName]){$dllNativeMetadataComplete=$false}}}
    Record-Result -Name 'All five NativeStruct metadata properties are serialized on DLL function records' -Success $dllNativeMetadataComplete
    $dllUnknownProperty = Get-ObjectClone $dllFunctions[0]
    $dllUnknownProperty | Add-Member -NotePropertyName 'unapproved_native_struct_probe' -NotePropertyValue $true
    Record-Result -Name 'DLL function-record allowlist rejects an unapproved property' -Success (-not (Test-SchemaObjectShape -Record $dllUnknownProperty -SchemaNode $functionSchema))
    Record-Result -Name 'Every prologue operation record conforms to v1 schema allowlist and required fields' -Success (@($dllFunctions | ForEach-Object { $_.prologue_operations } | Where-Object { -not (Test-SchemaObjectShape -Record $_ -SchemaNode $prologueOperationSchema) }).Count -eq 0)
    Record-Result -Name 'Every DLL branch edge conforms to v1 schema allowlist and required fields' -Success (@($dllLedger.branch_edges | Where-Object { -not (Test-SchemaObjectShape -Record $_ -SchemaNode $branchEdgeSchema) }).Count -eq 0)
    Record-Result -Name 'Every DLL leaf range conforms to v1 schema allowlist and required fields' -Success (@($dllLedger.leaf_ranges | Where-Object { -not (Test-SchemaObjectShape -Record $_ -SchemaNode $leafRangeSchema) }).Count -eq 0)
    Record-Result -Name 'DLL ledger contains Alpha, Beta, Inner and Outer functions' -Success ($dllFunctions.Count -eq 4) -Detail "Observed $($dllFunctions.Count) records."
    $unexpectedDllStartupOffsets = @($dllFunctions | Where-Object { $null -ne $_.entry_initialization_start_offset -or $null -ne $_.entry_initialization_end_offset }).Count
    Record-Result -Name 'Non-entry DLL functions serialize both executable-startup offsets as null' -Success ($unexpectedDllStartupOffsets -eq 0) -Detail "Observed $unexpectedDllStartupOffsets DLL functions carrying executable-entry offsets."
    Record-Result -Name 'Every emitted function has a unique stable function identity' -Success (@($dllFunctions.function_id | Select-Object -Unique).Count -eq $dllFunctions.Count)
    Record-Result -Name 'Every emitted function owns a unique failure label' -Success (@($dllFunctions.failure_label | Select-Object -Unique).Count -eq $dllFunctions.Count)
    Record-Result -Name 'Arithmetic and runtime-check control-flow edges were recorded' -Success (@($dllLedger.branch_edges).Count -ge 4) -Detail "Observed $(@($dllLedger.branch_edges).Count) branches/calls."
    $invalidBranchOwners = @($dllLedger.branch_edges | Where-Object { $_.edge_kind -ne 'call' -and $_.source_function_id -cne $_.target_function_id })
    Record-Result -Name 'All non-call branch edges stay within their source function' -Success ($invalidBranchOwners.Count -eq 0)
    $alpha = $dllFunctions | Where-Object { $_.symbol -eq 'Alpha' } | Select-Object -First 1
    $beta = $dllFunctions | Where-Object { $_.symbol -eq 'Beta' } | Select-Object -First 1
    $inner = $dllFunctions | Where-Object { $_.symbol -eq 'Inner' } | Select-Object -First 1
    $outer = $dllFunctions | Where-Object { $_.symbol -eq 'Outer' } | Select-Object -First 1
    Record-Result -Name 'StringEqual function declares full-function RSI and RDI preservation' -Success (@($alpha.extra_nonvolatile_push_order) -join ',' -ceq 'RSI,RDI')
    Record-Result -Name 'MemoryFill shares its function-wide RDI preservation without body-only unwind phase' -Success (@($alpha.extra_nonvolatile_push_order) -contains 'RDI')
    Record-Result -Name 'Non-clobbering arithmetic function does not acquire unnecessary nonvolatile pushes' -Success (@($beta.extra_nonvolatile_push_order).Count -eq 0)
    Record-Result -Name 'Nested callee function has an independent frame and failure owner' -Success ($inner.function_id -cne $outer.function_id -and $inner.failure_label -cne $outer.failure_label)
    Record-Result -Name 'Frame allocation obeys the adjusted nonvolatile-push alignment formula' -Success (@($dllFunctions | Where-Object { $_.total_stack_delta_bytes % 16 -ne 8 }).Count -eq 0)
    Record-Result -Name 'Every formal prologue remains within the v1 255-byte SizeOfProlog limit' -Success (@($dllFunctions | Where-Object { ($_.prologue_end_offset-$_.code_start_offset) -gt 255 }).Count -eq 0)
    Record-Result -Name 'Function code ranges are nonempty and independently recorded' -Success (@($dllFunctions | Where-Object { $_.code_end_offset -le $_.code_start_offset }).Count -eq 0)
    Record-Result -Name 'DLL entry and worker callbacks remain isolated leaf ranges' -Success (@($dllLedger.leaf_ranges | Where-Object { $_.symbol -in @('__dllmain','__sharnou_worker') }).Count -eq 2)

    & $compiler -Source $exeSource -Output $exePath -OutputKind Executable
    Record-Result -Name 'Compiler emits executable-entry fixture and ownership sidecar' -Success ((Test-Path -LiteralPath $exePath -PathType Leaf) -and (Test-Path -LiteralPath $exeLedgerPath -PathType Leaf))
    if(-not (Test-Path -LiteralPath $exePath -PathType Leaf) -or -not (Test-Path -LiteralPath $exeLedgerPath -PathType Leaf)) { throw 'Executable fixture or function ownership ledger was not generated.' }
    Invoke-IndependentVerifier -Image $exePath -Ledger $exeLedgerPath
    Record-Result -Name 'Independent verifier accepts actual executable .text bytes and ownership ledger' -Success $true
    $exeLedger = Get-Content -LiteralPath $exeLedgerPath -Raw | ConvertFrom-Json
    Record-Result -Name 'Executable ownership sidecar root conforms to v1 schema allowlist and required fields' -Success (Test-SchemaObjectShape -Record $exeLedger -SchemaNode $ownershipSchema)
    $exeFunctions = @($exeLedger.functions)
    Record-Result -Name 'Every executable function record conforms to v1 schema allowlist and required fields' -Success (@($exeFunctions | Where-Object { -not (Test-SchemaObjectShape -Record $_ -SchemaNode $functionSchema) }).Count -eq 0)
    $exeNativeMetadataComplete = $true
    foreach($record in $exeFunctions){foreach($propertyName in $nativeStructProperties){if($null -eq $record.PSObject.Properties[$propertyName]){$exeNativeMetadataComplete=$false}}}
    Record-Result -Name 'All five NativeStruct metadata properties are serialized on executable function records' -Success $exeNativeMetadataComplete
    $exeUnknownProperty = Get-ObjectClone $exeFunctions[0]
    $exeUnknownProperty | Add-Member -NotePropertyName 'unapproved_native_struct_probe' -NotePropertyValue $true
    Record-Result -Name 'Executable function-record allowlist rejects an unapproved property' -Success (-not (Test-SchemaObjectShape -Record $exeUnknownProperty -SchemaNode $functionSchema))
    $entry = @($exeLedger.functions | Where-Object { $_.kind -eq 'executable_entry' }) | Select-Object -First 1
    Record-Result -Name 'Executable entry has an explicit exclusive code range and private failure label' -Success ($null -ne $entry -and $entry.failure_label -ceq '__entry_runtime_fail')
    Record-Result -Name 'GetStdHandle startup initialization begins after PrologueEndOffset' -Success ([int]$entry.entry_initialization_start_offset -ge [int]$entry.prologue_end_offset)
    Record-Result -Name 'Executable D3D11/output failure branches resolve to entry-owned failure path' -Success (@($exeLedger.branch_edges | Where-Object { $_.source_function_id -ceq $entry.function_id -and $_.target_offset -eq [int]$entry.failure_label_offset }).Count -ge 1)
    $sourceText = Get-Content -LiteralPath $compiler -Raw
    Record-Result -Name 'Compiler contains no hard-coded shared __runtime_fail branch or global failure block' -Success (($sourceText -notmatch "-Label\s+'__runtime_fail'") -and ($sourceText -notmatch "Mark-CodeLabel\s+-Label\s+'__runtime_fail'") -and ($sourceText -notmatch "\`$failLabel\s*=\s*'__runtime_fail'"))

    $mutationDirectory = Join-Path $build 'mutations'
    New-Item -ItemType Directory -Path $mutationDirectory -Force | Out-Null
    $base = $dllLedger

    $m=Get-ObjectClone $base; $m.ranges_sorted_nonoverlapping=$false
    Invoke-ExpectedVerifierReject -Name 'Reject false non-overlap status flag' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.all_error_edges_function_local=$false
    Invoke-ExpectedVerifierReject -Name 'Reject false function-local branch status flag' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.all_prologues_legal=$false
    Invoke-ExpectedVerifierReject -Name 'Reject false legal-prologue status flag' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.all_epilogues_legal=$false
    Invoke-ExpectedVerifierReject -Name 'Reject false legal-epilogue status flag' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.text_sha256=('0'*64)
    Invoke-ExpectedVerifierReject -Name 'Reject incorrect .text SHA-256 pin' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.text_size_bytes=[int]$m.text_size_bytes+1
    Invoke-ExpectedVerifierReject -Name 'Reject incorrect .text extent' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[1].function_id=$m.functions[0].function_id
    Invoke-ExpectedVerifierReject -Name 'Reject duplicate function identity' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[1].failure_label=$m.functions[0].failure_label
    Invoke-ExpectedVerifierReject -Name 'Reject shared failure label across functions' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].code_end_offset=[int]$m.text_size_bytes+10
    Invoke-ExpectedVerifierReject -Name 'Reject function range outside .text' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].prologue_end_offset=[int]$m.functions[0].code_start_offset+256
    Invoke-ExpectedVerifierReject -Name 'Reject prologue beyond 255 bytes' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].normal_epilogue_start_offset=[int]$m.functions[0].normal_epilogue_start_offset+1
    Invoke-ExpectedVerifierReject -Name 'Reject illegal normal epilogue byte boundary' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].failure_epilogue_start_offset=[int]$m.functions[0].failure_epilogue_start_offset+1
    Invoke-ExpectedVerifierReject -Name 'Reject illegal failure epilogue byte boundary' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].frame_register=4
    Invoke-ExpectedVerifierReject -Name 'Reject wrong frame-register encoding' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].frame_offset=14
    Invoke-ExpectedVerifierReject -Name 'Reject wrong frame-offset nibble' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].sub_allocation_bytes=[int]$m.functions[0].sub_allocation_bytes+8
    Invoke-ExpectedVerifierReject -Name 'Reject frame allocation inconsistent with clobber set' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].total_stack_delta_bytes=[int]$m.functions[0].total_stack_delta_bytes+8
    Invoke-ExpectedVerifierReject -Name 'Reject incorrect total stack delta' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].prologue_operations[0].instruction_sha256=('F'*64)
    Invoke-ExpectedVerifierReject -Name 'Reject mutated prologue-operation hash' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].prologue_operations=@($m.functions[0].prologue_operations | Where-Object { $_.kind -ne 'push_nonvol' })
    Invoke-ExpectedVerifierReject -Name 'Reject missing mandatory nonvolatile push operation' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].failure_label=$null
    Invoke-ExpectedVerifierReject -Name 'Reject missing private failure label' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.branch_edges[0].source_offset=[int]$m.text_size_bytes+100
    Invoke-ExpectedVerifierReject -Name 'Reject branch source outside its owner range' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base
    $edge=@($m.branch_edges | Where-Object { $_.edge_kind -ne 'call' } | Select-Object -First 1)[0]
    $other=@($m.functions | Where-Object { $_.function_id -cne $edge.source_function_id } | Select-Object -First 1)[0]
    $edge.target_function_id=$other.function_id
    Invoke-ExpectedVerifierReject -Name 'Reject cross-function branch target' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $edge=@($m.branch_edges | Where-Object { $_.edge_kind -ne 'call' } | Select-Object -First 1)[0]; $edge.target_offset=[int]$m.text_size_bytes+1
    Invoke-ExpectedVerifierReject -Name 'Reject branch destination outside .text' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[1].code_start_offset=$m.functions[0].code_start_offset
    Invoke-ExpectedVerifierReject -Name 'Reject overlapping function ranges' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.leaf_ranges[0].code_start_offset=$m.functions[0].code_start_offset; $m.leaf_ranges[0].code_end_offset=$m.functions[0].code_end_offset
    Invoke-ExpectedVerifierReject -Name 'Reject overlapping leaf and function ranges' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].extra_nonvolatile_push_order=@('RAX')
    Invoke-ExpectedVerifierReject -Name 'Reject nonvolatile clobber list containing volatile register' -MutatedLedger $m -MutationDirectory $mutationDirectory
    $m=Get-ObjectClone $base; $m.functions[0].failure_label_offset=[int]$m.functions[0].code_end_offset+1
    Invoke-ExpectedVerifierReject -Name 'Reject failure label beyond function range' -MutatedLedger $m -MutationDirectory $mutationDirectory

    $total=$script:passed+$script:failed
    $evidence=[pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B3A_FUNCTION_OWNERSHIP_EVIDENCE'
        schema_version='1.0.0'
        repository='Sharnou/Sharnou-Compiler'
        source_head_sha=$env:SHARNOU_EXACT_HEAD_SHA
        branch=$env:GITHUB_HEAD_REF
        workflow_run_id=$env:GITHUB_RUN_ID
        workflow_run_attempt=$env:GITHUB_RUN_ATTEMPT
        runner_os=$env:RUNNER_OS
        runner_architecture=$env:PROCESSOR_ARCHITECTURE
        compiler_sha256=Get-FileSha256 -Path $compiler
        verifier_sha256=Get-FileSha256 -Path $verifier
        test_sha256=Get-FileSha256 -Path $MyInvocation.MyCommand.Path
        dll_sha256=Get-FileSha256 -Path $dllPath
        dll_ledger_sha256=Get-FileSha256 -Path $dllLedgerPath
        exe_sha256=Get-FileSha256 -Path $exePath
        exe_ledger_sha256=Get-FileSha256 -Path $exeLedgerPath
        passed=$script:passed
        failed=$script:failed
        skipped=$script:skipped
        total=$total
        assertions=$script:assertions.ToArray()
        regression_scope=@(
            'NC.3B.3A native code-layout and ownership checks',
            'independent PE .text, frame, branch, prologue and epilogue verification',
            'adversarial ownership-ledger mutation matrix'
        )
        explicit_nonclaims=@(
            'no UNWIND_INFO or .pdata/.xdata PE emission in NC.3B.3A',
            'no RtlLookupFunctionEntry or RtlVirtualUnwind OS qualification',
            'no CPUID or XGETBV emission or execution',
            'no change to executable import table'
        )
        result=if($script:failed -eq 0 -and $script:skipped -eq 0 -and $total -ge 30){'PASS_NC3B3A_CODE_OWNERSHIP'}else{'FAIL_NC3B3A_CODE_OWNERSHIP'}
    }
    [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 24),$utf8)
    Write-Host ("NC.3B.3A function-ownership tests: {0} passed, {1} failed, {2} skipped, {3} total." -f $script:passed,$script:failed,$script:skipped,$total)
    Write-Host ("Evidence: $evidencePath")
    if($script:failed -ne 0 -or $script:skipped -ne 0 -or $total -lt 30) { throw "NC.3B.3A qualification failed: passed=$($script:passed), failed=$($script:failed), skipped=$($script:skipped)." }
} catch {
    if($script:failed -eq 0) { $script:failed=1 }
    Write-Host ("NC.3B.3A function-ownership tests: {0} passed, {1} failed, {2} skipped, {3} total." -f $script:passed,$script:failed,$script:skipped,($script:passed+$script:failed))
    Write-Error $_
    exit 1
}
