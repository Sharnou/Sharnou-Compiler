[CmdletBinding()]
param(
    [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputPath = 'Build/NC3B/SEHArchitecture/nc3b4a-seh-architecture-contract-evidence.json'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$script:results = [Collections.Generic.List[object]]::new()
$script:failed = 0
$script:passed = 0
$script:skipped = 0
$script:negative = 0

function Record-Check {
    param([string]$Id,[bool]$Success,[string]$Detail='')
    $result = if ($Success) { 'PASS' } else { 'FAIL' }
    $script:results.Add([pscustomobject]@{id=$Id;result=$result;detail=$Detail})
    if ($Success) { $script:passed++ } else { $script:failed++ }
}
function Require-Equal {
    param([string]$Id,[object]$Actual,[object]$Expected)
    Record-Check -Id $Id -Success ($Actual -ceq $Expected) -Detail "actual=$Actual expected=$Expected"
}
function Require-True {
    param([string]$Id,[bool]$Condition,[string]$Detail='')
    Record-Check -Id $Id -Success $Condition -Detail $Detail
}
function Get-HandlerRvaOffset {
    param([ValidateRange(0,255)][int]$CountOfCodes)
    $padded = if (($CountOfCodes -band 1) -eq 0) { $CountOfCodes } else { $CountOfCodes + 1 }
    return 4 + ($padded * 2)
}
function Test-HandlerFlags {
    param([ValidateRange(0,255)][int]$Flags)
    if (($Flags -band 0xF8) -ne 0) { return $false }
    if (($Flags -band 0x04) -ne 0) { return ($Flags -eq 0x04) }
    return $true
}

function Test-SiblingOrderUniqueness {
    param([object[]]$Scopes)
    for ($i=0; $i -lt $Scopes.Count; $i++) {
        for ($j=$i+1; $j -lt $Scopes.Count; $j++) {
            if ([UInt64]$Scopes[$i].parent_scope_index -eq [UInt64]$Scopes[$j].parent_scope_index -and
                [int]$Scopes[$i].order -eq [int]$Scopes[$j].order) { return $false }
        }
    }
    return $true
}
function Test-HandlerDataSize {
    param([long]$ScopeCount,[long]$TotalSize)
    if ($ScopeCount -lt 0 -or $ScopeCount -gt 4096) { return $false }
    if ($ScopeCount -gt ([long]::MaxValue - 32) / 32) { return $false }
    $expected = 32 + ($ScopeCount * 32)
    return ($TotalSize -eq $expected -and $expected -le 1048576)
}

function Test-ScopeRecord {
    param(
      [object]$Scope,[int]$Index,[object[]]$Scopes,
      [UInt64]$FunctionBegin,[UInt64]$FunctionEnd,[UInt64]$ImageSize
    )
    if ([UInt64]$Scope.protected_begin_rva -ge [UInt64]$Scope.protected_end_rva) { return $false }
    if ([UInt64]$Scope.protected_begin_rva -lt $FunctionBegin -or [UInt64]$Scope.protected_end_rva -gt $FunctionEnd) { return $false }
    if ([UInt64]$Scope.handler_begin_rva -ge [UInt64]$Scope.handler_end_rva -or [UInt64]$Scope.handler_end_rva -gt $ImageSize) { return $false }
    if ([UInt64]$Scope.handler_begin_rva -eq 0) { return $false }
    if ([UInt64]$Scope.filter_rva -ge $ImageSize -and [UInt64]$Scope.filter_rva -ne 0) { return $false }
    if ([int]$Scope.kind -notin @(1,2)) { return $false }
    if ([int]$Scope.flags -ne 0) { return $false }
    if ([int]$Scope.kind -eq 2 -and [UInt64]$Scope.filter_rva -ne 0) { return $false }
    if ([UInt64]$Scope.parent_scope_index -eq [UInt64]4294967295) {
        return ([int]$Scope.lexical_depth -eq 0)
    }
    $parentIndex = [int]$Scope.parent_scope_index
    if ($parentIndex -lt 0 -or $parentIndex -ge $Index) { return $false }
    $parent = $Scopes[$parentIndex]
    if ([UInt64]$parent.protected_begin_rva -gt [UInt64]$Scope.protected_begin_rva) { return $false }
    if ([UInt64]$parent.protected_end_rva -lt [UInt64]$Scope.protected_end_rva) { return $false }
    if ([UInt64]$parent.protected_begin_rva -eq [UInt64]$Scope.protected_begin_rva -and [UInt64]$parent.protected_end_rva -eq [UInt64]$Scope.protected_end_rva) { return $false }
    return ([int]$Scope.lexical_depth -eq ([int]$parent.lexical_depth + 1))
}

$repoRoot = [IO.Path]::GetFullPath($RepoRoot)
$abiPath = Join-Path $repoRoot 'Schemas/NC3B/Sharnou-SEH-ABI-v1.json'
$reportSchemaPath = Join-Path $repoRoot 'Schemas/NC3B/Sharnou-SEH-Architecture-Report-v1.schema.json'
$docPath = Join-Path $repoRoot 'Docs/NC.3B.4A-Windows-SEH-Architecture-and-Normative-Specification.md'
if (-not (Test-Path -LiteralPath $abiPath -PathType Leaf)) { throw "ABI manifest missing: $abiPath" }
if (-not (Test-Path -LiteralPath $reportSchemaPath -PathType Leaf)) { throw "Report schema missing: $reportSchemaPath" }
if (-not (Test-Path -LiteralPath $docPath -PathType Leaf)) { throw "Normative specification missing: $docPath" }

$abi = Get-Content -LiteralPath $abiPath -Raw | ConvertFrom-Json -AsHashtable
$reportSchema = Get-Content -LiteralPath $reportSchemaPath -Raw | ConvertFrom-Json -AsHashtable
$doc = Get-Content -LiteralPath $docPath -Raw

Require-Equal 'target.architecture' $abi.target.architecture 'AMD64'
Require-Equal 'target.pointer_width' $abi.target.pointer_width_bits 64
Require-Equal 'target.image_format' $abi.target.image_format 'PE32+'
Require-Equal 'target.endianness' $abi.target.endianness 'little'
Require-Equal 'target.user_mode' $abi.target.user_mode_only $true
Require-Equal 'runtime_function.size' $abi.existing_unwind_profile.runtime_function_entry_size_bytes 12
Require-Equal 'runtime_function.alignment' $abi.existing_unwind_profile.runtime_function_alignment_bytes 4
Require-Equal 'unwind_info.version' $abi.existing_unwind_profile.unwind_info_version 1
Require-Equal 'unwind_info.header_size' $abi.unwind_info.header_size_bytes 4
Require-Equal 'unwind_info.slot_size' $abi.unwind_info.unwind_code_slot_size_bytes 2
Require-Equal 'unwind_info.padded_even' $abi.unwind_info.unwind_code_slots_padded_to_even $true
Require-Equal 'flags.EHANDLER' $abi.unwind_info.flags.eh_handler 1
Require-Equal 'flags.UHANDLER' $abi.unwind_info.flags.uh_handler 2
Require-Equal 'flags.CHAININFO' $abi.unwind_info.flags.chain_info 4
Require-Equal 'handler.prototype' $abi.language_handler_abi.prototype 'EXCEPTION_DISPOSITION Handler(PEXCEPTION_RECORD, ULONG64 EstablisherFrame, PCONTEXT, PDISPATCHER_CONTEXT)'
Require-Equal 'handler.arguments' ($abi.language_handler_abi.argument_registers -join ',') 'RCX,RDX,R8,R9'
Require-Equal 'handler.dispatcher.borrowed' $abi.language_handler_abi.dispatcher_context_lifetime 'borrowed-for-callback-only'
Require-Equal 'handler.layout.policy' $abi.language_handler_abi.dispatcher_context_layout_policy 'consume-the-Windows-SDK-declared-type; never-invent-or-persist-a-private-layout'
Require-Equal 'handler.data.opaque' $abi.language_handler_abi.handler_data_policy 'opaque-to-Windows-owned-by-the-Sharnou-personality'
Require-Equal 'ehdata.magic' $abi.handler_data_v1.magic_ascii 'SHEH'
Require-Equal 'ehdata.magic-u32' $abi.handler_data_v1.magic_u32_le 1212500051
Require-Equal 'ehdata.version' $abi.handler_data_v1.version 1
Require-Equal 'ehdata.header.size' $abi.handler_data_v1.header_size_bytes 32
Require-Equal 'ehdata.scope.size' $abi.handler_data_v1.scope_entry_size_bytes 32
Require-Equal 'ehdata.max.size' $abi.handler_data_v1.maximum_total_size_bytes 1048576
Require-Equal 'ehdata.max.scopes' $abi.handler_data_v1.maximum_scope_count 4096
Require-Equal 'ehdata.count.formula' $abi.handler_data_v1.total_size_formula '32 + ScopeCount * 32'
Require-Equal 'ehdata.scope.kind.catch' $abi.handler_data_v1.scope_fields[6].values.CATCH 1
Require-Equal 'ehdata.scope.kind.cleanup' $abi.handler_data_v1.scope_fields[6].values.CLEANUP 2
Require-Equal 'ehdata.parent-sentinel' $abi.handler_data_v1.parent_none_u32 ([UInt64]4294967295)
Require-Equal 'filter.rva.offset' $abi.handler_data_v1.scope_fields[4].offset 16
Require-Equal 'parent.index.offset' $abi.handler_data_v1.scope_fields[5].offset 20
Require-Equal 'exception.transport' $abi.exception_transport_v1.mechanism 'RaiseException'
Require-Equal 'exception.transport.module' $abi.exception_transport_v1.api_module 'Kernel32.dll'
Require-Equal 'exception.transport.code' $abi.exception_transport_v1.exception_code '0xE0530001'
Require-Equal 'exception.transport.raise-flags' $abi.exception_transport_v1.raise_flags 'EXCEPTION_NONCONTINUABLE'
Require-Equal 'exception.transport.argument-count' $abi.exception_transport_v1.exception_information.Count 3
Require-Equal 'handler.filter-reject' $abi.language_handler_abi.filter_callback.results[0].value 0
Require-Equal 'handler.filter-match' $abi.language_handler_abi.filter_callback.results[1].value 1
Require-Equal 'no.encoder.authorization' $abi.acceptance_gates.binary_encoder_authorized $false
Require-Equal 'no.dispatch.authorization' $abi.acceptance_gates.native_handler_dispatch_authorized $false
Require-Equal 'no.cpu-instruction.authorization' $abi.acceptance_gates.cpuid_xgetbv_authorized $false

# Validate exact fixed-width field offsets, total sizes, and non-overlap.
$header = @($abi.handler_data_v1.header_fields)
$expectedHeader = @(
  [pscustomobject]@{name='Magic';offset=0;size=4},
  [pscustomobject]@{name='Version';offset=4;size=2},
  [pscustomobject]@{name='HeaderSize';offset=6;size=2},
  [pscustomobject]@{name='TotalSize';offset=8;size=4},
  [pscustomobject]@{name='ScopeCount';offset=12;size=4},
  [pscustomobject]@{name='ScopeEntrySize';offset=16;size=2},
  [pscustomobject]@{name='Flags';offset=18;size=2},
  [pscustomobject]@{name='FunctionBeginRva';offset=20;size=4},
  [pscustomobject]@{name='FunctionEndRva';offset=24;size=4},
  [pscustomobject]@{name='Reserved';offset=28;size=4}
)
$headerOk = $header.Count -eq 10
for ($i=0;$i -lt $expectedHeader.Count;$i++) {
  if ($i -ge $header.Count) { $headerOk=$false; break }
  $f=$header[$i];$e=$expectedHeader[$i]
  if ($f.name -cne $e.name -or [int]$f.offset -ne $e.offset -or [int]$f.size -ne $e.size) { $headerOk=$false }
}
Require-True 'ehdata.header.offsets' $headerOk '10 fields exactly cover bytes 0..31'

$scopeFields=@($abi.handler_data_v1.scope_fields)
$expectedScope=@(
  [pscustomobject]@{name='ProtectedBeginRva';offset=0;size=4},
  [pscustomobject]@{name='ProtectedEndRva';offset=4;size=4},
  [pscustomobject]@{name='HandlerBeginRva';offset=8;size=4},
  [pscustomobject]@{name='HandlerEndRva';offset=12;size=4},
  [pscustomobject]@{name='FilterRva';offset=16;size=4},
  [pscustomobject]@{name='ParentScopeIndex';offset=20;size=4},
  [pscustomobject]@{name='Kind';offset=24;size=2},
  [pscustomobject]@{name='Flags';offset=26;size=2},
  [pscustomobject]@{name='LexicalDepth';offset=28;size=2},
  [pscustomobject]@{name='Order';offset=30;size=2}
)
$scopeOk=$scopeFields.Count -eq 10
for ($i=0;$i -lt $expectedScope.Count;$i++) {
  if ($i -ge $scopeFields.Count) { $scopeOk=$false; break }
  $f=$scopeFields[$i];$e=$expectedScope[$i]
  if ($f.name -cne $e.name -or [int]$f.offset -ne $e.offset -or [int]$f.size -ne $e.size) { $scopeOk=$false }
}
Require-True 'ehdata.scope.offsets' $scopeOk '10 fields exactly cover bytes 0..31'

# Formula tests ensure the handler RVA starts after even-slot padding.
$offsetTests=@(@(0,4),@(1,8),@(2,8),@(3,12),@(4,12),@(5,16),@(255,516))
foreach ($case in $offsetTests) {
  $actual=Get-HandlerRvaOffset -CountOfCodes $case[0]
  Require-Equal "handler-rva-offset.count-$($case[0])" $actual $case[1]
}

# Legal and illegal unwind flag masks.
foreach ($flags in @($abi.unwind_info.flags.allowed_masks)) {
  $ok=Test-HandlerFlags -Flags ([int]$flags)
  Record-Check -Id "handler-flags.allowed-$flags" -Success $ok -Detail "mask=$flags"
}
foreach ($flags in @(5,6,7,8,16,255)) {
  $ok= -not (Test-HandlerFlags -Flags $flags)
  $script:negative++
  Record-Check -Id "handler-flags.reject-$flags" -Success $ok -Detail "mask=$flags must fail closed"
}

# Negative scope cases: invalid interval, wrong function owner, bad callback, bad kind,
# cleanup carrying a filter, out-of-order parent, parent escaping child, and depth mismatch.
$baseScope=[ordered]@{
  protected_begin_rva=0x1100;protected_end_rva=0x1120
  handler_begin_rva=0x1800;handler_end_rva=0x1820;filter_rva=0
  parent_scope_index=4294967295;kind=1;flags=0;lexical_depth=0;order=0
}
$scope0=[pscustomobject]$baseScope
$valid0=Test-ScopeRecord -Scope $scope0 -Index 0 -Scopes @($scope0) -FunctionBegin 0x1000 -FunctionEnd 0x1200 -ImageSize 0x3000
Record-Check -Id 'scope.valid-root-catch' -Success $valid0 -Detail 'root catch-all scope accepted'
$invalidInterval=[pscustomobject]($baseScope.Clone())
$invalidInterval.protected_end_rva=0x1100
$script:negative++;Record-Check -Id 'scope.reject-empty-interval' -Success (-not (Test-ScopeRecord $invalidInterval 0 @($invalidInterval) 0x1000 0x1200 0x3000))
$outsideFunction=[pscustomobject]($baseScope.Clone())
$outsideFunction.protected_end_rva=0x1300
$script:negative++;Record-Check -Id 'scope.reject-outside-function' -Success (-not (Test-ScopeRecord $outsideFunction 0 @($outsideFunction) 0x1000 0x1200 0x3000))
$badHandler=[pscustomobject]($baseScope.Clone())
$badHandler.handler_end_rva=0x1800
$script:negative++;Record-Check -Id 'scope.reject-empty-handler-range' -Success (-not (Test-ScopeRecord $badHandler 0 @($badHandler) 0x1000 0x1200 0x3000))
$badFilter=[pscustomobject]($baseScope.Clone())
$badFilter.filter_rva=0x3000
$script:negative++;Record-Check -Id 'scope.reject-filter-at-image-end' -Success (-not (Test-ScopeRecord $badFilter 0 @($badFilter) 0x1000 0x1200 0x3000))
$badKind=[pscustomobject]($baseScope.Clone())
$badKind.kind=9
$script:negative++;Record-Check -Id 'scope.reject-unknown-kind' -Success (-not (Test-ScopeRecord $badKind 0 @($badKind) 0x1000 0x1200 0x3000))
$cleanupWithFilter=[pscustomobject]($baseScope.Clone())
$cleanupWithFilter.kind=2;$cleanupWithFilter.filter_rva=0x1850
$script:negative++;Record-Check -Id 'scope.reject-cleanup-filter' -Success (-not (Test-ScopeRecord $cleanupWithFilter 0 @($cleanupWithFilter) 0x1000 0x1200 0x3000))
$forwardParent=[pscustomobject]($baseScope.Clone())
$forwardParent.parent_scope_index=1;$forwardParent.lexical_depth=1
$script:negative++;Record-Check -Id 'scope.reject-forward-parent' -Success (-not (Test-ScopeRecord $forwardParent 0 @($scope0,$forwardParent) 0x1000 0x1200 0x3000))
$parent=[pscustomobject]($baseScope.Clone())
$parent.protected_begin_rva=0x1100;$parent.protected_end_rva=0x1180
$child=[pscustomobject]($baseScope.Clone())
$child.protected_begin_rva=0x1140;$child.protected_end_rva=0x1160
$child.parent_scope_index=0;$child.lexical_depth=2
$scopePair=@($parent,$child)
$script:negative++;Record-Check -Id 'scope.reject-depth-mismatch' -Success (-not (Test-ScopeRecord $child 1 $scopePair 0x1000 0x1200 0x3000))
$validChild=[pscustomobject]($baseScope.Clone())
$validChild.protected_begin_rva=0x1140;$validChild.protected_end_rva=0x1160
$validChild.parent_scope_index=0;$validChild.lexical_depth=1;$validChild.order=0
$validNested=@($parent,$validChild)
Record-Check -Id 'scope.accept-contained-child' -Success (Test-ScopeRecord $validChild 1 $validNested 0x1000 0x1200 0x3000)
$equalChild=[pscustomobject]($baseScope.Clone())
$equalChild.protected_begin_rva=$parent.protected_begin_rva
$equalChild.protected_end_rva=$parent.protected_end_rva
$equalChild.parent_scope_index=0;$equalChild.lexical_depth=1
$equalNested=@($parent,$equalChild)
$script:negative++;Record-Check -Id 'scope.reject-equal-parent-range' -Success (-not (Test-ScopeRecord $equalChild 1 $equalNested 0x1000 0x1200 0x3000))
$duplicateOrder=[pscustomobject]($baseScope.Clone())
$duplicateOrder.protected_begin_rva=0x1140;$duplicateOrder.protected_end_rva=0x1160
$duplicateOrder.parent_scope_index=0;$duplicateOrder.lexical_depth=1
$duplicateOrder.order=$validChild.order
$script:negative++;Record-Check -Id 'scope.reject-duplicate-sibling-order' -Success (-not (Test-SiblingOrderUniqueness @($parent,$validChild,$duplicateOrder)))
Require-True 'scope.sibling-orders-unique' (Test-SiblingOrderUniqueness @($parent,$validChild))
$sizePass=Test-HandlerDataSize -ScopeCount 4096 -TotalSize 131104
Record-Check -Id 'ehdata.accept-max-scope-count' -Success $sizePass
$script:negative++;Record-Check -Id 'ehdata.reject-scope-count-overflow' -Success (-not (Test-HandlerDataSize -ScopeCount 4097 -TotalSize 131136))
$escapingParent=[pscustomobject]($baseScope.Clone())
$escapingParent.protected_begin_rva=0x1108;$escapingParent.protected_end_rva=0x1118
$escapingChild=[pscustomobject]($baseScope.Clone())
$escapingChild.protected_begin_rva=0x1100;$escapingChild.protected_end_rva=0x1120
$escapingChild.parent_scope_index=0;$escapingChild.lexical_depth=1
$escapePair=@($escapingParent,$escapingChild)
$script:negative++;Record-Check -Id 'scope.reject-parent-not-containing-child' -Success (-not (Test-ScopeRecord $escapingChild 1 $escapePair 0x1000 0x1200 0x3000))

# Catch/cleanup ordering is normative and machine-checked via explicit contract flags.
Require-Equal 'scope.search-order' $abi.handler_data_v1.catch_order 'deepest-lexical-scope-first-then-ascending-Order'
Require-Equal 'scope.table-total-size-formula' $abi.handler_data_v1.total_size_formula '32 + ScopeCount * 32'
Require-Equal 'scope.max-count' $abi.handler_data_v1.maximum_scope_count 4096
Require-Equal 'scope.max-bytes' $abi.handler_data_v1.maximum_total_size_bytes 1048576
Require-Equal 'scope.cleanup-order' $abi.handler_data_v1.cleanup_order 'deepest-lexical-scope-first-then-descending-Order'
Require-Equal 'scope.region-semantics' $abi.handler_data_v1.scope_region_semantics 'half-open-rva-interval-within-owning-function'

# Check documentation coverage of high-risk normative decisions.
$requiredDocTerms=@(
 'UNW_FLAG_EHANDLER','UNW_FLAG_UHANDLER','UNW_FLAG_CHAININFO','DISPATCHER_CONTEXT',
 'ExceptionContinueSearch','ExceptionCollidedUnwind','SHAR_EH_DATA_V1','ProtectedBeginRva',
 'catch-all','half-open','RaiseException','noncontinuable','exact-head','NC.3B.4C',
 'not a substitute for causing a real exception','CPUID or XGETBV'
)
foreach($term in $requiredDocTerms) {
  $contains=$doc.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -ge 0
  Record-Check -Id "docs.contains-$($term.Replace(' ','-'))" -Success $contains -Detail "normative term present"
}
Require-True 'report-schema.closed-root' ($reportSchema.type -ceq 'object' -and $reportSchema.additionalProperties -eq $false)
Require-True 'report-schema.exact-head-fields' (@($reportSchema.required) -contains 'source_commit' -and @($reportSchema.required) -contains 'workflow_commit')
Require-True 'assertion-floor' ($script:passed -ge 35)
Require-True 'negative-case-floor' ($script:negative -ge 12)
Require-True 'unsupported-cpuid' ($abi.acceptance_gates.cpuid_xgetbv_authorized -eq $false)

$gitHead = (& git -C $repoRoot rev-parse HEAD 2>$null).Trim()
if ($LASTEXITCODE -ne 0 -or $gitHead -notmatch '^[a-f0-9]{40}$') { throw 'Cannot resolve exact source commit from git checkout.' }
$expectedHead = [string]$env:SHARNOU_EXACT_HEAD_SHA
if ($expectedHead -and $gitHead -cne $expectedHead) { throw "Test checkout SHA $gitHead differs from expected $expectedHead." }

$report = [ordered]@{
  schema_version=1
  milestone='NC.3B.4A'
  source_commit=$gitHead
  workflow_commit=$gitHead
  runner=[ordered]@{
    os_name=[string](Get-CimInstance Win32_OperatingSystem).Caption
    os_build=[string](Get-CimInstance Win32_OperatingSystem).BuildNumber
    architecture='AMD64'
    powershell_version=$PSVersionTable.PSVersion.ToString()
  }
  profile_id=$abi.profile_id
  assertion_counts=[ordered]@{passed=$script:passed;failed=$script:failed;skipped=$script:skipped;negative_cases=$script:negative}
  assertions=$script:results.ToArray()
  contract_summary=[ordered]@{
    runtime_function_entry_bytes=$abi.existing_unwind_profile.runtime_function_entry_size_bytes
    unwind_info_header_bytes=$abi.unwind_info.header_size_bytes
    handler_rva_offset_formula=$abi.unwind_info.handler_rva_offset_formula
    handler_flag_masks=@($abi.unwind_info.flags.allowed_masks)
    handler_prototype=$abi.language_handler_abi.prototype
    handler_data_header_bytes=$abi.handler_data_v1.header_size_bytes
    handler_scope_entry_bytes=$abi.handler_data_v1.scope_entry_size_bytes
    binary_encoder_authorized=$abi.acceptance_gates.binary_encoder_authorized
    native_dispatch_authorized=$abi.acceptance_gates.native_handler_dispatch_authorized
  }
  decision=if($script:failed -eq 0 -and $script:passed -ge 35 -and $script:negative -ge 12){'PASS_ARCHITECTURE_CONTRACT'}else{'FAIL'}
}
$outputFull=Join-Path $repoRoot $OutputPath
$outputDir=Split-Path -Parent $outputFull
[IO.Directory]::CreateDirectory($outputDir)|Out-Null
$report | ConvertTo-Json -Depth 16 | Set-Content -LiteralPath $outputFull -Encoding utf8
Write-Host "NC.3B.4A contract: $($report.decision); assertions=$($script:passed) passed, $($script:failed) failed; negative=$($script:negative)"
if($script:failed -ne 0 -or $script:passed -lt 35 -or $script:negative -lt 12){exit 1}
