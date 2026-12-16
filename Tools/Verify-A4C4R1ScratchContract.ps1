[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$RepositoryRoot,
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter(Mandatory=$true)][string]$OutputPath,
    [string]$ManifestPath=''
)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Assert-Equal {
    param([string]$Actual,[string]$Expected,[string]$Message)
    if($Actual -cne $Expected){throw "$Message Expected='$Expected' Actual='$Actual'."}
}
function Get-SortedUnique {
    param([string[]]$Values)
    return @($Values | Sort-Object -Unique -CaseSensitive)
}
function Assert-ExactSet {
    param([string[]]$Actual,[string[]]$Expected,[string]$Message)
    $a=Get-SortedUnique -Values $Actual
    $e=Get-SortedUnique -Values $Expected
    if(($a -join [char]31) -cne ($e -join [char]31)){
        $missing=@($e | Where-Object {$_ -notin $a})
        $extra=@($a | Where-Object {$_ -notin $e})
        throw "$Message Missing=[$($missing -join ',')] Extra=[$($extra -join ',')]."
    }
}
function Assert-PropertySet {
    param([object]$Object,[string[]]$Expected,[string]$Context)
    if($null -eq $Object){throw "$Context is missing."}
    $actual=@($Object.PSObject.Properties | ForEach-Object {[string]$_.Name} | Sort-Object -CaseSensitive)
    $expectedSorted=@($Expected | Sort-Object -CaseSensitive)
    if(($actual -join [char]31) -cne ($expectedSorted -join [char]31)){
        throw "$Context has missing or additional fields. Expected=[$($expectedSorted -join ',')] Actual=[$($actual -join ',')]."
    }
}

function Assert-ContractCaseProperties {
    param([object]$Case,[string]$Context)
    $required=@('builtin','dispatch','source_line','scratch_byte_extent','aligned_extent_bytes','regions','reason')
    $optional=@('availability','address_taken','callee','callee_source_lines','callee_behavior')
    $actual=@($Case.PSObject.Properties | ForEach-Object {[string]$_.Name})
    foreach($name in $required){if($name -notin $actual){throw "$Context is missing required property '$name'."}}
    foreach($name in $actual){if($name -notin ($required+$optional)){throw "$Context contains unsupported property '$name'."}}
    Assert-PropertySet -Object $Case -Expected $actual -Context $Context
}

$root=[IO.Path]::GetFullPath($RepositoryRoot)
$requestedManifestPath=$ManifestPath
$sourceRelative='Stage0/SharnouCompiler.ps1'
$manifestRelative='Manifests/NativeScratchContract.v1.json'
$schemaRelative='Schemas/Native/NativeScratchContract.v1.schema.json'
$sourcePath=Join-Path $root $sourceRelative
$manifestPath=Join-Path $root $manifestRelative
if(-not [string]::IsNullOrWhiteSpace($requestedManifestPath)){$manifestPath=[IO.Path]::GetFullPath($requestedManifestPath)}
$schemaPath=Join-Path $root $schemaRelative
foreach($path in @($sourcePath,$manifestPath,$schemaPath)){
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw "Required scratch-contract input is missing: $path"}
}
if($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$'){throw 'ExpectedHeadSha must be a full 40-character Git commit id.'}
$actualHead=(& git -C $root rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0){throw 'git rev-parse failed.'}
Assert-Equal -Actual $actualHead -Expected $ExpectedHeadSha.ToLowerInvariant() -Message 'Checked-out source head differs from the requested exact head.'

$contract=Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$schema=Get-Content -LiteralPath $schemaPath -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-PropertySet -Object $contract -Expected @('schema','contract_version','purpose','audit','stack_probe_contract','emitter_cases','special_dispatch','emitter_case_ids','builtin_registry_identities','maximum_intrinsic_scratch_bytes','maximum_aligned_intrinsic_reservation_bytes','global_notes') -Context 'Scratch contract root'
Assert-PropertySet -Object $contract.audit -Expected @('source_repository','source_commit','source_path','source_git_blob_sha1','audit_scope','scratch_base_formula','scratch_base_alignment_bytes','frame_limit_bytes','source_line_ranges') -Context 'Scratch contract audit'
Assert-PropertySet -Object $schema -Expected @('$schema','$id','title','type','additionalProperties','required','properties','$defs') -Context 'Scratch contract JSON schema'
Assert-Equal -Actual ([string]$contract.schema) -Expected 'sharnou.compiler.native-scratch-contract.v1' -Message 'Unsupported scratch contract schema.'
if([int]$contract.contract_version -ne 1){throw 'Only NativeScratchContract v1 is admitted.'}
Assert-Equal -Actual ([string]$contract.audit.source_repository) -Expected 'Sharnou/Sharnou-Compiler' -Message 'Unexpected audited repository.'
Assert-Equal -Actual ([string]$contract.audit.source_path) -Expected $sourceRelative -Message 'Unexpected pinned compiler source path.'
Assert-Equal -Actual ([string]$contract.audit.source_commit) -Expected '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781' -Message 'Audit base is not the accepted C4.4 source head.'
Assert-Equal -Actual ([string]$contract.audit.source_git_blob_sha1) -Expected 'f481752b79b37406369a868fa2be23422661d2b8' -Message 'Audit source blob pin changed.'
if($schema.additionalProperties -ne $false -or $schema.properties.schema.const -cne $contract.schema -or $schema.properties.contract_version.const -ne 1){throw 'The JSON schema is not the closed v1 contract schema.'}

$actualBlob=(& git -C $root hash-object -- $sourceRelative).Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'git hash-object failed while recomputing the Stage0 compiler blob.'}
Assert-Equal -Actual $actualBlob -Expected ([string]$contract.audit.source_git_blob_sha1) -Message 'The Stage0 compiler source blob differs from the audited base.'
$sourceText=[IO.File]::ReadAllText($sourcePath)
$sourceLines=[IO.File]::ReadAllLines($sourcePath)
foreach($range in @($contract.audit.source_line_ranges)){
    if([int]$range.start -lt 1 -or [int]$range.end -lt [int]$range.start -or [int]$range.end -gt $sourceLines.Length){throw "Invalid pinned source line range '$($range.id)'."}
}

# Parse Stage0 as PowerShell syntax and extract the actual switch clause identities
# from the AST. The contract is not allowed to silently omit a new emitter case.
$tokens=$null
$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($sourcePath,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count -gt 0){
    $details=($parseErrors | ForEach-Object {"$($_.Extent.StartLineNumber):$($_.Message)"}) -join '; '
    throw "Pinned Stage0 source failed PowerShell AST parsing: $details"
}
$builtinFunctions=@($ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Emit-BuiltinCall'
},$true))
if($builtinFunctions.Count -ne 1){throw "Expected exactly one Emit-BuiltinCall function; found $($builtinFunctions.Count)."}
$switches=@($builtinFunctions[0].Body.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.SwitchStatementAst] -and
    $node.Condition.Extent.Text.Trim() -ceq '$Node.Builtin'
},$true))
if($switches.Count -ne 2){throw "Expected the two ordered Emit-BuiltinCall dispatch switches; found $($switches.Count)."}
$builtinSwitchClauses=@()
foreach($dispatchSwitch in $switches){$builtinSwitchClauses+=@($dispatchSwitch.Clauses)}

function Get-AstCommandNames {
    param([System.Management.Automation.Language.Ast]$InputAst)
    $nodes=@($InputAst.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CommandAst]
    },$true))
    return @($nodes | ForEach-Object {$_.GetCommandName()} | Where-Object {-not [string]::IsNullOrWhiteSpace($_)})
}
function Get-EmitterCaseClause {
    param([string]$Name,[object[]]$Clauses)
    foreach($clause in $Clauses){
        $caseText=[string]$clause.Item1.Extent.Text
        $caseName=$caseText.Trim().Trim("'").Trim('"')
        if($caseName -ceq $Name){return $clause}
    }
    return $null
}

# Resolve transitive emitter paths from the parsed PowerShell AST. WindowProbe
# does not reference ScratchPosition directly in its case body; it calls the
# shared helper which does. This call edge is part of the scratch contract.
$windowProbeClause=Get-EmitterCaseClause -Name 'WindowProbe' -Clauses $builtinSwitchClauses
$windowPumpClause=Get-EmitterCaseClause -Name 'WindowPump' -Clauses $builtinSwitchClauses
if($null -eq $windowProbeClause -or $null -eq $windowPumpClause){throw 'WindowProbe/WindowPump AST clauses are missing.'}
$windowProbeCommands=Get-AstCommandNames -InputAst $windowProbeClause.Item2
$windowPumpCommands=Get-AstCommandNames -InputAst $windowPumpClause.Item2
if('Emit-WindowPumpCore' -notin $windowProbeCommands){throw 'WindowProbe no longer reaches Emit-WindowPumpCore; its scratch contract must be re-audited.'}
if('Emit-WindowPumpCore' -notin $windowPumpCommands){throw 'WindowPump no longer reaches Emit-WindowPumpCore; its scratch contract must be re-audited.'}

$functionNodes=@($ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
},$true))
$windowPumpFunctions=@($functionNodes | Where-Object {$_.Name -ceq 'Emit-WindowPumpCore'})
$d3dFunctions=@($functionNodes | Where-Object {$_.Name -ceq 'Emit-D3D11RenderDemo'})
$threadFunctions=@($functionNodes | Where-Object {$_.Name -ceq 'Emit-ThreadSyncCore'})
if($windowPumpFunctions.Count -ne 1){throw "Expected exactly one Emit-WindowPumpCore implementation; found $($windowPumpFunctions.Count)."}
if($d3dFunctions.Count -ne 1){throw "Expected exactly one Emit-D3D11RenderDemo implementation; found $($d3dFunctions.Count)."}
if($threadFunctions.Count -ne 1){throw "Expected exactly one Emit-ThreadSyncCore implementation; found $($threadFunctions.Count)."}
$windowPumpScratchRefs=@($windowPumpFunctions[0].Body.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.MemberExpressionAst] -and
    $node.Member.Extent.Text.Trim() -ceq 'ScratchPosition'
},$true))
if($windowPumpScratchRefs.Count -lt 1){throw 'Emit-WindowPumpCore no longer derives its MSG address from ScratchPosition.'}
$d3dBody=$d3dFunctions[0].Body.Extent.Text
$d3dCommands=Get-AstCommandNames -InputAst $d3dFunctions[0].Body
if($d3dBody -notmatch '\$messageSlot\s*=\s*\$scratch\s*\+\s*0x110'){throw 'D3D11 message slot no longer begins at scratch offset 0x110; re-audit its region map.'}
if('Emit-D3D11MessagePump' -notin $d3dCommands){throw 'D3D11RenderDemo no longer reaches Emit-D3D11MessagePump; re-audit the D3D11 scratch map.'}
$threadBody=$threadFunctions[0].Body.Extent.Text
if($threadBody -notmatch 'Emit-LeaRaxFrame\s+-SlotPosition\s+\$script:ActiveContext\.ScratchPosition'){throw 'ThreadSyncCore scratch address-taking changed; its zero-data-access classification must be re-audited.'}
if($threadBody -notmatch 'Emit-CallIat\s+-TargetRva\s+\(\[UInt32\]0x30D0\)'){throw 'ThreadSyncCore no longer emits the pinned WaitForSingleObject call target before its frame exits.'}
$actualEmitterCases=@()
foreach($clause in $builtinSwitchClauses){
    $caseText=[string]$clause.Item1.Extent.Text
    $caseName=$caseText.Trim().Trim("'").Trim('"')
    if([string]::IsNullOrWhiteSpace($caseName)){throw 'An empty or non-literal Emit-BuiltinCall case was found.'}
    $actualEmitterCases+= $caseName
}
if($actualEmitterCases.Count -ne (@($actualEmitterCases | Sort-Object -Unique -CaseSensitive)).Count){throw 'Duplicate Emit-BuiltinCall case identity detected.'}
Assert-ExactSet -Actual $actualEmitterCases -Expected @($contract.emitter_case_ids) -Message 'The audited Emit-BuiltinCall case inventory does not match the source AST.'

$windowProbeRecord=@($contract.emitter_cases | Where-Object {$_.builtin -ceq 'WindowProbe'})
$windowPumpRecord=@($contract.emitter_cases | Where-Object {$_.builtin -ceq 'WindowPump'})
if($windowProbeRecord.Count -ne 1 -or $windowPumpRecord.Count -ne 1){throw 'WindowProbe and WindowPump must each have exactly one scratch contract record.'}
foreach($record in @($windowProbeRecord[0],$windowPumpRecord[0])){
    if([long]$record.scratch_byte_extent -ne 48 -or [long]$record.aligned_extent_bytes -ne 48){throw "$($record.builtin) must reserve the shared 48-byte x64 MSG scratch object."}
    if(@($record.regions).Count -ne 1){throw "$($record.builtin) must have exactly one MSG scratch region."}
    $msgRegion=@($record.regions)[0]
    if([string]$msgRegion.name -cne 'win32_msg' -or [long]$msgRegion.start_offset_bytes -ne 0 -or [long]$msgRegion.end_offset_exclusive_bytes -ne 48 -or [long]$msgRegion.alignment_bytes -ne 8){throw "$($record.builtin) MSG scratch interval must be [0,48), aligned to 8 bytes."}
}
if([string]$windowProbeRecord[0].dispatch -cne 'Emit-BuiltinCall -> Emit-WindowPumpCore'){throw 'WindowProbe transitive dispatch is not bound to Emit-WindowPumpCore.'}
if(@($contract.emitter_cases).Count -ne $actualEmitterCases.Count){throw 'Every emitter case must have exactly one scratch contract record.'}

# Parse the literal registry construction block, including optional compiler-test
# entries. NativeImport aliases are registered through a separate typed route.
$registryStart=$sourceText.IndexOf('$builtinDefinitions = @(',[StringComparison]::Ordinal)
if($registryStart -lt 0){throw 'Builtin definition registry start was not found.'}
$registryEnd=$sourceText.IndexOf('foreach ($definition in $builtinDefinitions)', $registryStart,[StringComparison]::Ordinal)
if($registryEnd -lt 0){throw 'Builtin definition registry end was not found.'}
$registryBlock=$sourceText.Substring($registryStart,$registryEnd-$registryStart)
$registryMatches=[regex]::Matches($registryBlock,"Builtin\s*=\s*'([^']+)'")
$registryIdentities=@($registryMatches | ForEach-Object {[string]$_.Groups[1].Value})
if(-not [regex]::IsMatch($sourceText,"Builtin\s*=\s*'NativeImport'")){throw 'Typed NativeImport dispatch registration is absent.'}
$registryIdentities+= 'NativeImport'
$actualRegistryIdentities=Get-SortedUnique -Values $registryIdentities
Assert-ExactSet -Actual $actualRegistryIdentities -Expected @($contract.builtin_registry_identities) -Message 'The builtin registry identities differ from the closed inventory.'
foreach($case in @($contract.emitter_cases)){
    Assert-ContractCaseProperties -Case $case -Context "Emitter case $($case.builtin)"
    if($case.builtin -notin $actualRegistryIdentities){throw "Emitter case '$($case.builtin)' is not present in the builtin registry."}
}
foreach($special in @($contract.special_dispatch)){
    Assert-ContractCaseProperties -Case $special -Context "Special dispatch $($special.builtin)"
    if($special.builtin -notin $actualRegistryIdentities){throw "Special dispatch '$($special.builtin)' is not present in the builtin registry."}
}
Assert-ExactSet -Actual @($contract.special_dispatch | ForEach-Object {[string]$_.builtin}) -Expected @('NativeBufferCreate','NativeImport') -Message 'Special non-switch dispatch inventory is incomplete.'

$computedMaximum=0
$computedAlignedMaximum=0
foreach($entry in @($contract.emitter_cases)+@($contract.special_dispatch)){
    $extent=[long]$entry.scratch_byte_extent
    if($extent -lt 0 -or $extent -gt 1048576){throw "Invalid scratch extent for '$($entry.builtin)'."}
    $maxEnd=[long]0
    $priorEnd=[long]-1
    $regionNames=@()
    foreach($region in @($entry.regions)){
        Assert-PropertySet -Object $region -Expected @('name','start_offset_bytes','end_offset_exclusive_bytes','operation','alignment_bytes') -Context "Scratch region $($entry.builtin)"
        $start=[long]$region.start_offset_bytes
        $end=[long]$region.end_offset_exclusive_bytes
        $align=[long]$region.alignment_bytes
        if($start -lt 0 -or $end -le $start -or $align -le 0 -or ($start % $align) -ne 0){throw "Invalid interval/alignment in '$($entry.builtin)' region '$($region.name)'."}
        if($start -lt $priorEnd){throw "Overlapping or unsorted scratch intervals in '$($entry.builtin)'."}
        if($end -gt $extent){throw "Scratch interval in '$($entry.builtin)' exceeds its declared extent."}
        if([string]$region.name -in $regionNames){throw "Duplicate region name in '$($entry.builtin)'."}
        $regionNames+= [string]$region.name
        $priorEnd=$end
        if($end -gt $maxEnd){$maxEnd=$end}
    }
    if($extent -eq 0 -and @($entry.regions).Count -ne 0){throw "Zero-byte entry '$($entry.builtin)' cannot contain scratch intervals."}
    if($extent -gt 0 -and $maxEnd -ne $extent){throw "Declared scratch extent for '$($entry.builtin)' differs from the interval high-water mark."}
    $aligned=[long]([Math]::Ceiling($extent/16.0)*16)
    if([long]$entry.aligned_extent_bytes -ne $aligned){throw "Incorrect 16-byte aligned extent for '$($entry.builtin)'."}
    if($extent -gt $computedMaximum){$computedMaximum=$extent}
    if($aligned -gt $computedAlignedMaximum){$computedAlignedMaximum=$aligned}
}
if($computedMaximum -ne [long]$contract.maximum_intrinsic_scratch_bytes){throw 'Global maximum scratch extent does not equal the independently recomputed high-water mark.'}
if($computedAlignedMaximum -ne [long]$contract.maximum_aligned_intrinsic_reservation_bytes){throw 'Global aligned maximum does not equal the independently recomputed high-water mark.'}
if($computedMaximum -ne 4100 -or $computedAlignedMaximum -ne 4112){throw 'The reviewed AssetRead high-water mark / alignment policy changed unexpectedly.'}

# Verify the no-op thread callback assumption separately: the caller passes a
# parameter, but the compiled leaf body has no load/store/dereference.
$workerPattern="Mark-CodeLabel\s+-Label\s+'__sharnou_worker'\s*Emit-Bytes\s+-Bytes\s+\(\[byte\[\]\]@\(\s*0x31\s*,\s*0xC0\s*,\s*0xC3\s*\)\)"
if(-not [regex]::IsMatch($sourceText,$workerPattern)){throw 'The audited no-op __sharnou_worker leaf changed; ThreadSyncProbe scratch=0 must be re-audited.'}
if($sourceText -notmatch 'WaitForSingleObject'){throw 'ThreadSyncProbe must join its worker before the caller frame can exit.'}
if($sourceText -notmatch 'Emit-LeaRaxFrame\s+-SlotPosition\s+\$script:ActiveContext\.ScratchPosition'){throw 'Expected explicit direct scratch address-taking for the source audit has changed.'}

# The source-bound inventory is not a per-function liveness planner or frame
# qualification. Preserve that distinction in the report.
$report=[ordered]@{
    schema='sharnou.a4c4-r1-scratch-contract-verification.v1'
    disposition='PASS_STATIC_SOURCE_BOUND_INVENTORY_ONLY'
    qualification='NOT_A_FRAME_PLANNER_AND_NOT_PARENT_ACCEPTANCE'
    candidate_commit=$actualHead
    audited_source_commit=[string]$contract.audit.source_commit
    source_path=$sourceRelative
    recomputed_source_git_blob_sha1=$actualBlob
    expected_source_git_blob_sha1=[string]$contract.audit.source_git_blob_sha1
    source_line_count=$sourceLines.Length
    power_shell_version=[string]$PSVersionTable.PSVersion
    emitter_case_count=$actualEmitterCases.Count
    emitter_case_ids=@($actualEmitterCases | Sort-Object -CaseSensitive)
    builtin_registry_identity_count=$actualRegistryIdentities.Count
    builtin_registry_identities=$actualRegistryIdentities
    emitter_case_scratch_records=@($contract.emitter_cases).Count
    special_dispatch_count=@($contract.special_dispatch).Count
    recomputed_maximum_intrinsic_scratch_bytes=$computedMaximum
    recomputed_maximum_aligned_reservation_bytes=$computedAlignedMaximum
    thread_sync_worker_noop_verified=$true
    window_probe_transitive_scratch_verified=$true
    window_pump_shared_helper_scratch_reference_count=$windowPumpScratchRefs.Count
    d3d11_message_helper_path_verified=$true
    all_interval_checks_passed=$true
    frame_allocator_modified=$false
    stack_probe_threshold_qualified=$false
    ast_per_function_liveness_qualified=$false
    native_buffer_borrow_qualified=$false
    engine_geometry_qualified=$false
}
$outputDirectory=Split-Path -Parent ([IO.Path]::GetFullPath($OutputPath))
if(-not (Test-Path -LiteralPath $outputDirectory -PathType Container)){New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null}
[IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputPath),($report | ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
Write-Host 'PASS_STATIC_SOURCE_BOUND_SCRATCH_INVENTORY'
Write-Host "Candidate: $actualHead"
Write-Host "Emitter cases: $($actualEmitterCases.Count); registry identities: $($actualRegistryIdentities.Count)"
Write-Host "Maximum scratch extent: 0x$('{0:X}' -f $computedMaximum); aligned: 0x$('{0:X}' -f $computedAlignedMaximum)"
Write-Host 'NOT QUALIFIED: no AST-derived per-function planning, frame integration or 0x1000 probe boundary test is performed by this audit.'
