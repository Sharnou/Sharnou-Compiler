[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$ExpectedHeadSha,
    [Parameter(Mandatory)][string]$OutputDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:CheckCount = 0
$script:CheckNames = [Collections.Generic.List[string]]::new()

function Stop-C4Static {
    param([Parameter(Mandatory)][string]$Message)
    throw "C4_STAGE2_STATIC_REJECT: $Message"
}

function Add-C4StaticCheck {
    param([Parameter(Mandatory)][string]$Name)
    $script:CheckCount++
    [void]$script:CheckNames.Add($Name)
}

function Assert-C4Static {
    param(
        [Parameter(Mandatory)][bool]$Condition,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Failure
    )
    if (-not $Condition) { Stop-C4Static $Failure }
    Add-C4StaticCheck $Name
}

function Assert-C4Contains {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Pattern,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Failure
    )
    Assert-C4Static -Condition ([regex]::IsMatch($Source,$Pattern,[Text.RegularExpressions.RegexOptions]::Singleline)) -Name $Name -Failure $Failure
}

function Get-C4Sha256 {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-C4FunctionExtent {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Origin
    )
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text,[ref]$tokens,[ref]$parseErrors)
    if (@($parseErrors).Count -ne 0) { Stop-C4Static "$Origin does not parse while extracting $Name." }
    $functions = @($ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $Name
    },$true))
    if ($functions.Count -ne 1) { Stop-C4Static "$Origin must contain exactly one function named $Name." }
    return [string]$functions[0].Extent.Text
}

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$actualHead = (& git -C $root rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0) { Stop-C4Static 'git rev-parse HEAD failed.' }
Assert-C4Static -Condition ($actualHead -ceq $ExpectedHeadSha.ToLowerInvariant()) -Name 'exact-head' -Failure "checkout HEAD $actualHead differs from expected $ExpectedHeadSha."

$relativePaths = @(
    'Stage0/SharnouC4ComProbe.ps1',
    'Stage0/SharnouC4ComDispatcher.ps1',
    'Stage0/SharnouC4Intrinsics.ps1',
    'Manifests/Tri02cComRuntimeProbePolicy.v1.json',
    'Stage0/SharnouCompiler.ps1',
    'Tools/NC3B3AOwnershipVerify.ps1',
    'Stage0/NC3B3BUnwindEncoder.ps1',
    'Stage0/NC3B3CPeExceptionIntegrate.ps1',
    'Tools/SharnouPEVerify.ps1',
    'Tools/Verify-Tri02cComVtablePe.py',
    'Tests/Test-Tri02cComRuntimeProbeProducer.ps1',
    'Tests/Test-SharnouC4Intrinsics.ps1',
    'Docs/AI-SESSION-STATE.md',
    '.github/workflows/tri-02c-c4-stage2-consumers.yml',
    'Tests/Test-Tri02cC4Stage2Static.ps1'
)
$sources = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
$sourceHashes = [ordered]@{}
foreach ($relative in $relativePaths) {
    $path = Join-Path $root $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-C4Static "required Stage 1/Stage 2 source is missing: $relative" }
    $bytes = [IO.File]::ReadAllBytes($path)
    $sourceHashes[$relative] = Get-C4Sha256 -Bytes $bytes
    $text = [Text.Encoding]::UTF8.GetString($bytes)
    $sources.Add($relative,$text)
    if ($relative.EndsWith('.ps1',[StringComparison]::OrdinalIgnoreCase)) {
        $tokens = $null
        $parseErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$parseErrors)
        Assert-C4Static -Condition (@($parseErrors).Count -eq 0) -Name "powershell-parse:$relative" -Failure "PowerShell parser reported syntax errors in $relative."
    }
}

$probe = $sources['Stage0/SharnouC4ComProbe.ps1']
$dispatcher = $sources['Stage0/SharnouC4ComDispatcher.ps1']
$intrinsics = $sources['Stage0/SharnouC4Intrinsics.ps1']
$compiler = $sources['Stage0/SharnouCompiler.ps1']
$ownership = $sources['Tools/NC3B3AOwnershipVerify.ps1']
$unwind = $sources['Stage0/NC3B3BUnwindEncoder.ps1']
$integrator = $sources['Stage0/NC3B3CPeExceptionIntegrate.ps1']
$peVerifier = $sources['Tools/SharnouPEVerify.ps1']
$pythonVerifier = $sources['Tools/Verify-Tri02cComVtablePe.py']
$intrinsicTests = $sources['Tests/Test-SharnouC4Intrinsics.ps1']
$policy = $sources['Manifests/Tri02cComRuntimeProbePolicy.v1.json'] | ConvertFrom-Json
$framePath = Join-Path $root 'Manifests/Tri02cComRuntimeProbeFrame.v4_1.json'
$contractsPath = Join-Path $root 'Manifests/Win64D3D11ComContracts.v1.json'
$frameSha256 = Get-C4Sha256 -Bytes ([IO.File]::ReadAllBytes($framePath))
$contractsSha256 = Get-C4Sha256 -Bytes ([IO.File]::ReadAllBytes($contractsPath))
$frozenInputsAndDispositionValid =
    $frameSha256 -ceq '7904c1ce512d3f1d9e26b85ba7e28d0eea4dab596018f030370ff4184ae57d8b' -and
    $contractsSha256 -ceq 'c25b38b5933bb0597edee2b7a7743b6370ffef709c1dde762773be1a8b61ca92' -and
    [string]$policy.qualificationDisposition -ceq 'DEFER_NOT_ACCEPTED' -and
    $intrinsics -match 'StageDisposition\s*=\s*''PASS_C4_INTRINSIC_REGISTRY_CONTRACT_ONLY''' -and
    $intrinsics -match 'OverallQualificationDisposition\s*=\s*\[string\]\$Policy\.qualificationDisposition' -and
    $dispatcher -match 'stageDisposition=''PASS_C4_PART2_CODE_UNIT_GENERATION_ONLY''' -and
    $dispatcher -match 'overallQualificationDisposition=\[string\]\$policy\.qualificationDisposition'
Assert-C4Static -Condition $frozenInputsAndDispositionValid -Name 'overall-vs-stage-disposition-and-frozen-manifests' -Failure 'C4 overall qualification state is not distinct from producer-stage dispositions, or a frozen input manifest changed.'
$close01Gate = $policy.qualificationEvidence.close01Gate
Assert-C4Static -Condition ([string]$policy.candidateReadiness -ceq 'READY_FOR_ACCEPTANCE_AUDIT' -and [string]$policy.qualificationDisposition -ceq 'DEFER_NOT_ACCEPTED') -Name 'close02-two-axis-state' -Failure 'CLOSE-02 readiness and qualification disposition are not in the required independent states.'
Assert-C4Static -Condition ($close01Gate.candidateEvidenceExecutionAuthorized -eq $true -and $close01Gate.qualificationPromotionAuthorized -eq $false -and [string]$close01Gate.auditedHead -ceq '4f1c0e1363604d08e7cf92567af4b1c7bc7caac9' -and [string]$close01Gate.rawArtifactAudit.consolidatedAuditSha256 -ceq 'b8336bd566430a89808633c8440aaec376262ed9324a12c3399c48e3b5b6ec74') -Name 'close02-authorization-and-close01-lineage' -Failure 'CLOSE-02 execution/promotion authorization or CLOSE-01 exact-head audit lineage is invalid.'
$syntax = [IO.File]::ReadAllText((Join-Path $root 'Stage0/SharnouC1ComMethodSyntax.ps1'),[Text.Encoding]::UTF8)
$syntaxTokens=$null;$syntaxParseErrors=$null
[void][System.Management.Automation.Language.Parser]::ParseInput($syntax,[ref]$syntaxTokens,[ref]$syntaxParseErrors)

# Phase 1: exact producer contract and the single linked-manifest bridge.
Assert-C4Contains $probe 'function\s+Complete-SharnouC4ProbeLink' 'stage1-probe-linker' 'Stage 1 probe linker is missing.'
Assert-C4Contains $probe 'C4Helper_BoundedAddRef[\s\S]{0,8000}C4Helper_BoundedRelease' 'stage1-bounded-refcount' 'Bounded AddRef/Release helpers are incomplete.'
Assert-C4Contains $probe 'lock\s+cmpxchg|F0[\s\S]{0,40}0F[\s\S]{0,20}B1' 'stage1-atomic-refcount' 'C4 bounded refcount path has no locked compare/exchange evidence.'
Assert-C4Contains $probe 'C4Helper_ReplacePipelineSlot[\s\S]{0,6000}C4Helper_ClearPipeline' 'stage1-atomic-pipeline' 'Atomic pipeline replacement/clear helper pair is incomplete.'
Assert-C4Contains $probe 'fallbackThunks\.count\s+-ne\s+108|fallbackBodies\.Count\s+-ne\s+108' 'stage1-fallback-inventory' 'Stage 1 does not pin 108 fallback thunks.'
Assert-C4Contains $probe 'vtableRegion[\s\S]{0,600}count\s+-ne\s+280' 'stage1-vtable-map' 'Stage 1 does not pin the derived 280-cell vtable map.'
Assert-C4Contains $dispatcher '01 0B 03 05 0B F2 04 03 01 50 00 00' 'stage1-dispatcher-unwind' 'Dispatcher UNWIND_INFO bytes differ from the frozen 12-byte record.'
Assert-C4Contains $dispatcher 'SFENCE|0F[\s\S]{0,20}AE[\s\S]{0,20}F8' 'stage1-trace-fence' 'Dispatcher trace publication does not contain SFENCE.'
Assert-C4Contains $dispatcher 'SHC4REC1' 'stage1-trace-magic' 'Dispatcher trace write-last magic is missing.'
Assert-C4Contains $intrinsics 'function\s+New-SharnouC4LinkedProbeManifest' 'stage1-stage2-bridge' 'Linked-probe manifest bridge function is missing.'
Assert-C4Contains $intrinsics 'total_xdata_bytes\s*=\s*552' 'stage1-xdata-total' 'Linked manifest does not emit the exact 552-byte C4 xdata contribution.'
Assert-C4Contains $intrinsics 'qualificationDisposition\s*=\s*''DEFER_NOT_ACCEPTED''' 'stage1-code-unit-deferred-disposition' 'The linked code-unit artifact must remain locally unqualified before PE/runtime integration.'
Assert-C4Contains $intrinsics 'helperLabels\s*=\s*@\(\$helperLabelRows\.ToArray\(\)\)' 'stage1-helper-label-export' 'Linked manifest does not export rebased dispatcher helper labels.'
Assert-C4Contains $intrinsics 'pdataEntryCount\s*=\s*0' 'stage1-no-gap-pdata' 'Alignment-gap manifest must explicitly prohibit a fabricated .pdata entry.'

# Compiler wiring: isolated mode, typed intrinsic contracts, emit path, data/code layout and all fixup consumers.
Assert-C4Contains $compiler 'EnableTri02cC4RuntimeProbe[\s\S]{0,700}EnableTri02cComVtableLowering[\s\S]{0,300}Tri02cComAstOnly' 'compiler-profile-gates' 'C4 compiler profile does not require C.2 lowering and reject AST-only mode.'
Assert-C4Contains $compiler '\. \$c4DispatcherModule[\s\S]{0,300}\. \$c4IntrinsicsModule[\s\S]{0,700}New-SharnouC4RuntimeProbeCodeUnit[\s\S]{0,500}New-SharnouC4IntrinsicRegistry[\s\S]{0,300}-CodeUnit \$script:C4CodeUnit' 'compiler-producer-registry' 'Compiler does not dot-source both C4 modules and bind the registry to its linked code unit.'
foreach ($id in @('C4I001','C4I002','C4I003','C4I004','C4I005','C4I006')) {
    Assert-C4Contains $compiler ([regex]::Escape($id)) "compiler-builtin:$id" "Compiler builtin/AST routing is missing $id."
}
Assert-C4Contains $compiler 'ComRef<\$c4TypeArgument>' 'compiler-generic-comref' 'C4I002/C4I003 generic ComRef<T> type arguments are not parameterized by the declared interface.'
Assert-C4Contains $compiler '\$expectedParameters\s*=\s*@\("ComRef<\$c4TypeArgument>",''Integer''\)' 'compiler-c4i003-parameter-types' 'C4I003 parser does not require ComRef<T> and int32.'
Assert-C4Contains $intrinsics 'C4I003 requires \(ComRef<T>, int32\)|C4I003 argument types must be ComRef<T> and int32' 'compiler-c4i003-contract' 'C4I003 is not enforcing its two-argument typed contract.'
Assert-C4Contains $intrinsics 'C4I003[\s\S]{0,1800}Get-ActiveFailureLabel' 'compiler-c4i003-active-failure-guard' 'C4I003 failure branch is not routed through the active owning-function failure label.'
Assert-C4Contains $intrinsics 'C4I004 fixture ID must be the compile-time constant 0, 1, or 2' 'compiler-c4i004-constant' 'C4I004 does not enforce its compile-time 0..2 range.'
Assert-C4Contains $compiler 'Resolve-SharnouC4StructRefLayout' 'compiler-struct-ref-layout' 'C4I005/C4I006 native struct references are not resolved through the C4 layout overlay.'
Assert-C4Contains $compiler 'Emit-SharnouC4IntrinsicCall[\s\S]{0,400}return' 'compiler-intrinsic-expression-lowering' 'C4 intrinsic expressions do not route through the shared emitter.'
Assert-C4Contains $compiler 'C4IntrinsicStatement[\s\S]{0,300}Emit-SharnouC4IntrinsicCall' 'compiler-intrinsic-statement-lowering' 'Standalone C4 intrinsic statements do not route through the shared emitter.'
Assert-C4Contains $compiler 'C4I001[\s\S]{0,200}Registers\.Add\(''RDI''\)' 'compiler-rdi-preservation' 'C4I001 does not add RDI to the owning function nonvolatile-save set.'
Assert-C4Contains $compiler '\$script:DataLength\s*=\s*8[\s\S]{0,160}Register-SharnouC4RdataFixtureBundle' 'compiler-rdata-registration-order' 'The C4 rdata fixture bundle is not registered immediately after the reserved data anchor.'
Assert-C4Contains $compiler 'C4AlignmentGapLength[\s\S]{0,500}AddRange\(\[byte\[\]\]\$script:C4CodeUnit\.codeBytes\)' 'compiler-codeunit-alignment' 'Compiler does not align and append the 7,939-byte C4 code unit.'
Assert-C4Contains $compiler '__sharnou_worker[\s\S]{0,200}0x31,0xC0,0xC3' 'compiler-worker-tail' 'Compiler worker tail is not the preserved 31 C0 C3 stub.'
Assert-C4Contains $compiler 'New-SharnouC4WritableDataImage[\s\S]{0,300}27044' 'compiler-writable-data-size' 'Compiler does not build the exact 27,044-byte writable data image.'
Assert-C4Contains $compiler 'sectionWritableData[\s\S]{0,500}0xC0000040' 'compiler-writable-data-characteristics' 'Compiler does not emit the initialized read/write .data section characteristics.'
Assert-C4Contains $compiler 'WritableData[\s\S]{0,8000}ReadOnlyData' 'compiler-writabledata-readonlydata-fixups' 'C4 WritableData and ReadOnlyData fixup producers are not both wired.'
Assert-C4Contains $compiler 'CodeAddress[\s\S]{0,3000}C4Call' 'compiler-codeaddress-c4call-fixups' 'C4 CodeAddress and C4Call fixup consumers are not both wired.'
Assert-C4Contains $compiler 'New-SharnouC4LinkedProbeManifest[\s\S]{0,400}C4CallEdges' 'compiler-linked-manifest' 'Compiler does not produce the final linked manifest from rebased call edges.'
Assert-C4Contains $compiler '-C4ProbeManifestPath \$script:C4ProbeManifestPath' 'compiler-forward-manifest' 'Compiler does not forward the same linked manifest path to downstream consumers.'

# NC.3B.3A ownership audit: raw bytes, 136 bodies, dispatcher-owned labels and source CALL ownership.
Assert-C4Contains $ownership 'Set-StrictMode\s+-Version\s+Latest' 'ownership-strictmode' 'NC3B3A is not safe under StrictMode Latest.'
Assert-C4Contains $ownership '\[string\]\$C4ProbeManifestPath\s*=\s*''' 'ownership-manifest-parameter' 'NC3B3A lacks its optional C4 manifest input.'
Assert-C4Contains $ownership 'bodyInventory\.runtimeFunctions\s+-eq\s+136[\s\S]{0,300}Count\s+-eq\s+136' 'ownership-136-body-inventory' 'NC3B3A does not audit all 136 C4 bodies.'
Assert-C4Contains $ownership 'dispatcher\.helperLabels[\s\S]{0,1200}textOffset' 'ownership-dispatcher-labels' 'NC3B3A does not ensure helpers/handlers remain within dispatcher body.'
Assert-C4Contains $ownership 'alignmentGap[\s\S]{0,700}0x90|gapByte\s+-ne\s+0x90' 'ownership-alignment-gap' 'NC3B3A does not validate the optional NOP alignment gap.'
Assert-C4Contains $ownership 'c4CallEdges[\s\S]{0,1000}C4 E8 rel32|rel32' 'ownership-call-edges' 'NC3B3A does not bind every compiler-to-C4 CALL to its owned target.'

# NC.3B.3B: additive 552-byte C4 xdata records, without mutating ordinary unwind encoding.
Assert-C4Contains $unwind '\[string\]\s*\$C4ProbeManifestPath\s*=\s*''' 'unwind-manifest-parameter' 'NC3B3B lacks its C4 manifest input.'
Assert-C4Contains $unwind '\$c4Records\s*=\s*\[Collections\.Generic\.List\[object\]\]::new\(\)' 'unwind-separate-c4-records' 'NC3B3B does not keep C4 records in a separate inventory.'
Assert-C4Contains $unwind 'c4Records\.Count\s+-ne\s+136[\s\S]{0,200}c4Bytes\s+-ne\s+552' 'unwind-136-552-contract' 'NC3B3B does not enforce the exact 136-record/552-byte C4 extension.'
Assert-C4Contains $unwind 'c4_runtime_function_count\s*=\s*\[int\]\$c4Records\.Count[\s\S]{0,250}c4_records\s*=\s*@\(\$c4Records\.ToArray\(\)\)' 'unwind-manifest-separate-c4' 'NC3B3B does not serialize C4 runtime records outside the ordinary ledger function array.'
$baseCommit = 'cdeb33ab58a6cc39f3c8d3bc605354ea9816a4da'
$baselineText = (& git -C $root show ('{0}:Stage0/NC3B3BUnwindEncoder.ps1' -f $baseCommit)) -join [Environment]::NewLine
if ($LASTEXITCODE -ne 0) { Stop-C4Static 'Cannot retrieve the pre-C4 ordinary unwind encoder baseline.' }
$currentEncoderFunction = Get-C4FunctionExtent -Text $unwind -Name 'Encode-UnwindInfoRecord' -Origin 'current NC3B3B source'
$baselineEncoderFunction = Get-C4FunctionExtent -Text $baselineText -Name 'Encode-UnwindInfoRecord' -Origin 'baseline NC3B3B source'
$currentEncoderFunction = $currentEncoderFunction.Replace("`r`n","`n").Replace("`r","`n")
$baselineEncoderFunction = $baselineEncoderFunction.Replace("`r`n","`n").Replace("`r","`n")
Assert-C4Static -Condition ($currentEncoderFunction -ceq $baselineEncoderFunction) -Name 'ordinary-unwind-encoder-unchanged' -Failure 'Encode-UnwindInfoRecord changed; ordinary RBP+0xF0 unwind encoding must remain byte-for-byte unchanged.'

# NC.3B.3C: validate the five-section input and append a separate C4 runtime-function inventory.
Assert-C4Contains $integrator '\$legacyCount\s*=\s*if\(\$c4Enabled\)\{5\}' 'integrator-five-section-input' 'NC3B3C does not admit the five-section C4 pre-exception PE.'
Assert-C4Contains $integrator '\@\(''\.text'',''\.rdata'',''\.data'',''\.idata'',''\.reloc''\)' 'integrator-section-order' 'NC3B3C does not enforce the C4 legacy section order.'
Assert-C4Contains $integrator '\$c4RuntimeRecords\s*=\s*\[Collections\.Generic\.List\[object\]\]::new\(\)' 'integrator-separate-c4-records' 'NC3B3C does not keep the 136 C4 runtime records separate from source-function ledger rows.'
Assert-C4Contains $integrator 'is_c4\s*=\s*\$true[\s\S]{0,1200}ordinaryRuntimeRecords[\s\S]{0,600}c4RuntimeRecords' 'integrator-c4-record-merge' 'NC3B3C does not explicitly merge separately-owned C4 records into sorted .pdata.'
Assert-C4Contains $integrator 'functionLedger\s*=\s*@\(\$ledger\.functions\)' 'integrator-no-synthetic-ledger-functions' 'NC3B3C must retain the original source-function ledger and not insert C4 pseudo-functions.'
Assert-C4Contains $integrator '-C4ProbeManifestPath \$c4ManifestPathFull' 'integrator-forward-manifest' 'NC3B3C does not pass the linked manifest to final PE verification.'

# PowerShell PE verifier: pre-exception 5-section and final 7-section paths, raw C4 unwind decode.
Assert-C4Contains $peVerifier '\[string\]\s*\$C4ProbeManifestPath\s*=\s*''' 'peverifier-manifest-parameter' 'SharnouPEVerify lacks its optional C4 manifest argument.'
Assert-C4Contains $peVerifier '\$legacySectionCount\s*=\s*if\s*\(\$ImageKind\s*-eq\s*''DynamicLibrary''\s*-or\s*\$hasC4Profile\)\s*\{\s*5\s*\}' 'peverifier-c4-five-section-layout' 'SharnouPEVerify does not admit the C4 five-section pre-exception executable.'
Assert-C4Contains $peVerifier '\$requiredSectionNames\s*=\s*if\s*\(\$hasC4Profile\)\s*\{\s*@\(''\.text'',\s*''\.rdata'',\s*''\.data'',\s*''\.idata'',\s*''\.reloc''\)' 'peverifier-c4-section-order' 'SharnouPEVerify does not require .data between .rdata and .idata.'
Assert-C4Static -Condition (-not $peVerifier.Contains("C4 runtime-probe executable requires appended .pdata/.xdata sections.")) -Name 'peverifier-pre-exception-accepted' -Failure 'SharnouPEVerify still rejects the five-section pre-exception image before NC3B3C runs.'
Assert-C4Contains $peVerifier 'C4 \.data must be at least 27,044 bytes[\s\S]{0,450}9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf' 'peverifier-data-and-fixture' 'SharnouPEVerify does not validate .data sizing/flags and the frozen .rdata fixture.'
Assert-C4Contains $peVerifier '\$c4RuntimeFunctionCount\s*-ne\s*136[\s\S]{0,200}C4 \.pdata must contain exactly 136' 'peverifier-pdata-136' 'SharnouPEVerify does not count 136 actual C4 .pdata records.'
Assert-C4Contains $peVerifier 'C4 dispatcher UNWIND_INFO[\s\S]{0,500}0xF20B[\s\S]{0,900}frameless leaf UNWIND_INFO' 'peverifier-c4-unwind-decoder' 'SharnouPEVerify does not decode dispatcher ALLOC_SMALL and frameless-leaf UNWIND_INFO records.'

# Independent Python decoder: final PE, .data, fixture hash, exact C4 bodies, unwind opcodes and relocation exclusion.
Assert-C4Contains $pythonVerifier 'def _check_c4_manifest\(pe: PEImage, manifest: dict\[str, Any\]\)' 'python-c4-independent-decoder' 'Python verifier has no independent linked C4 manifest decoder.'
Assert-C4Contains $pythonVerifier '--c4-probe-manifest' 'python-c4-cli-argument' 'Python verifier does not accept --c4-probe-manifest.'
Assert-C4Contains $pythonVerifier 'c4_probe_manifest_bytes: bytes \\| None = None' 'python-c4-manifest-parameter' 'Python verifier does not thread the manifest bytes into verify_artifacts.'
Assert-C4Contains $pythonVerifier '\.data: virtual/raw size must cover the 27,044-byte writable layout' 'python-c4-data-size' 'Python verifier does not validate the full writable .data layout.'
Assert-C4Contains $pythonVerifier '9538022e7df7160e0b8a685237e944afa8ca0283ed32d04415e312b3024cc6bf' 'python-c4-rdata-fixture' 'Python verifier does not hash the 48-byte .rdata fixture.'
Assert-C4Contains $pythonVerifier 'dir64_reloc_targets[\s\S]{0,300}C4 \.text body contains a DIR64 relocation' 'python-c4-relocation-exclusion' 'Python verifier does not reject DIR64 relocations overlapping C4 code bodies.'
Assert-C4Contains $pythonVerifier 'decoded == \[\(11, 2, 15\), \(4, 3, 0\), \(1, 0, 5\)\]' 'python-c4-unwind-operation-decode' 'Python verifier does not independently decode the dispatcher unwind operations.'
Assert-C4Contains $pythonVerifier 'frame_offset == 0xF0' 'python-ordinary-frame-unwind' 'Python verifier has lost ordinary RBP+0xF0 function validation.'
Assert-C4Contains $pythonVerifier 'C4 contract thunk: tail-jump target is not dispatcher' 'python-contract-thunk-rel32' 'Python verifier does not decode all 26 raw contract-thunk rel32 targets.'
Assert-C4Contains $pythonVerifier 'C4 fallback thunk: exact E_NOTIMPL/RET bytes mismatch' 'python-fallback-thunk-bytes' 'Python verifier does not enforce the exact 108 fallback-thunk bytes.'
Assert-C4Contains $pythonVerifier 'text_bytes\[-3:\] == bytes\(\(0x31, 0xC0, 0xC3\)\)' 'python-worker-tail' 'Python verifier does not preserve the final 31 C0 C3 worker tail.'


Assert-C4Static -Condition (
    # 1) Frozen policy contract: the export is bounded, C4-profile-only, and import-neutral.
    @($syntaxParseErrors).Count -eq 0 -and [int]$policy.intrinsicCount -eq 7 -and
    @($policy.intrinsics | Where-Object {
        $_.id -ceq 'C4I007' -and $_.name -ceq 'c4_probe_export_frame_stdout' -and @($_.args).Count -eq 0 -and
        $_.returnType -ceq 'void' -and $_.c4ProfileOnly -eq $true -and $_.totalBytes -eq 27040 -and
        $_.chunkBytes -eq 64 -and $_.finalChunkBytes -eq 32 -and $_.fullChunkCount -eq 422 -and
        $_.headerText -ceq ('SHC4FRAMEDUMP_BEGIN_27040' + [char]10) -and
        $_.footerText -ceq ('SHC4FRAMEDUMP_END_27040' + [char]10) -and
        $_.stackAllocationBytes -eq 224 -and $_.stackBufferOffsetBytes -eq 48 -and $_.stackBufferCapacityBytes -eq 129 -and
        $_.savedStdoutHandleOffsetBytes -eq 184 -and $_.savedFrameOffsetBytes -eq 192 -and
        $_.chunkBytesLocalOffsetBytes -eq 200 -and $_.lineLengthLocalOffsetBytes -eq 204 -and
        $_.ioScratchOffsetBytes -eq 26592 -and $_.getStdHandleIatOffsetBytes -eq 112 -and
        $_.writeFileIatOffsetBytes -eq 120 -and @($_.additionalImports).Count -eq 0
    }).Count -eq 1 -and
    # 2) Syntax and builtin identity: visible only under the C4 runtime profile.
    $syntax -match 'function\s+Test-SharnouC4IntrinsicName[\s\S]{0,800}c4_probe_export_frame_stdout' -and
    $compiler -match "Name='c4_probe_export_frame_stdout'.{0,160}C4I007" -and
    $compiler -match 'if\s*\(\$script:C4RuntimeProbeEnabled\)[\s\S]{0,2500}c4_probe_export_frame_stdout' -and
    $compiler -match 'C4IntrinsicStatement[\s\S]{0,500}Emit-SharnouC4IntrinsicCall' -and
    # 3) Actual emitter bytes: 0xE0 frame and disp32 encodings, checked by the emitter test.
    $intrinsics -match '0x48,0x81,0xEC,0xE0' -and $intrinsics -match '0x48,0x81,0xC4,0xE0' -and
    $intrinsics -match '0x48,0x89,0x84,0x24,0xB8,0,0,0' -and
    $intrinsics -match '0xC7,0x84,0x24,0xC0,0,0,0' -and
    $intrinsics -match '0x44,0x8B,0x94,0x24,0xC0,0,0,0' -and
    $intrinsics -match '0x8B,0x8C,0x24,0xC8,0,0,0' -and
    $intrinsicTests -match '\$disp32ModRm' -and $intrinsicTests -match '\$disp8ModRm' -and
    $intrinsicTests -match 'signed disp8' -and $intrinsicTests -match 'restore RSP by 0xE0' -and
    # 4) Exactly one GetStdHandle and three WriteFile IAT fixups; no new import.
    $intrinsics -match 'Emit-CallIat -TargetRva \(\[UInt32\]0x3070\)' -and
    $intrinsics -match 'Emit-CallIat -TargetRva \(\[UInt32\]0x3078\)' -and
    $intrinsicTests -match 'getStdCalls.Count -ne 1 -or \$writeFileCalls.Count -ne 3' -and
    $intrinsics -match 'additionalImports' -and
    # 5) The standalone verifier has a separate raw-PE route, not a C3-sidecar bypass.
    $pythonVerifier -match 'def\s+verify_c4_only_pe\(' -and $pythonVerifier -match '"--c4-only"' -and
    $pythonVerifier -match 'PASS_TRI_0_2C_C4_ONLY_INDEPENDENT_RAW_PE_VERIFICATION' -and
    $pythonVerifier -match 'import_rva,\s*import_size\s*=\s*pe\.directory\(1\)' -and
    $pythonVerifier -match 'get_std_handle_iat_rva\s*-\s*idata\.virtual_address\s*==\s*0x70' -and
    $pythonVerifier -match 'write_file_iat_rva\s*-\s*idata\.virtual_address\s*==\s*0x78' -and
    $pythonVerifier -match 'allocation_positions' -and $pythonVerifier -match 'restoration_positions' -and
    $pythonVerifier -match 'get_std_handle_calls\s*==\s*1\s+and\s+write_file_calls\s*==\s*3' -and
    $pythonVerifier -match 'disp8_positions' -and
    $peVerifier -match 'requiredC4DataCharacteristics' -and
    $syntax -match 'C4ComArgumentParseDepth -le 0' -and $syntax -match 'Test-SharnouC4MaterializerArgument' -and
    $syntax -match 'C4M001' -and $syntax -match 'C4M002' -and $syntax -match 'C4M003' -and $syntax -match 'C4M004' -and $syntax -match 'C4M005' -and $syntax -match 'C4M006' -and
    $compiler -match 'Emit-SharnouC4MaterializerArgument' -and $compiler -match 'materializerScratchCursor' -and $compiler -match 'materializerScratchSlots' -and
    $intrinsics -match 'C4M001-C4M006 materializer registry must contain exactly six entries' -and
    $intrinsics -match 'ScratchSlots=2;AlignmentBytes=16;ExtentBytes=24' -and $intrinsics -match 'ScratchSlots=2;AlignmentBytes=16;ExtentBytes=32' -and
    $intrinsics -match 'C4M004_ImmutableAlignedRgbaFixturePointer' -and $intrinsicTests -match 'C4M006 POSITION descriptor mismatch'
) -Name 'c4i007-bounded-export-and-c4-only-raw-pe' -Failure 'C4I007 policy, syntax, builtin, stack, IAT, or C4-only verifier contract is incomplete.'

if ($script:CheckCount -ne 91) { Stop-C4Static "Static contract version 2 requires exactly 91 checks; observed $script:CheckCount." }
$output = [ordered]@{
    schema = 'sharnou.native.tri02c-c4-stage2-static-report.v2'
    checkContractVersion = 2
    expectedCheckCount = 91
    candidateHeadSha = $actualHead
    result = 'PASS_STATIC_CONTRACT_AUDIT_ONLY'
    stageDisposition = 'PASS_STATIC_CONTRACT_AUDIT_ONLY'
    candidateReadiness = [string]$policy.candidateReadiness
    candidateEvidenceExecutionAuthorized = [bool]$close01Gate.candidateEvidenceExecutionAuthorized
    qualificationPromotionAuthorized = [bool]$close01Gate.qualificationPromotionAuthorized
    codeUnitQualificationDisposition = 'DEFER_NOT_ACCEPTED'
    qualificationDisposition = [string]$policy.qualificationDisposition
    checkCount = $script:CheckCount
    checkNames = @($script:CheckNames.ToArray())
    sourceSha256 = $sourceHashes
    ordinaryUnwindEncoderUnchanged = $true
    windowsPeCompilationExecuted = $false
    nativeRuntimeTraceExecuted = $false
}
[IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($OutputDirectory)) | Out-Null
$reportPath = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) 'c4-stage2-static-report.json'
$reportJson = (ConvertTo-Json -InputObject $output -Depth 20) + [Environment]::NewLine
[IO.File]::WriteAllText($reportPath,$reportJson,[Text.UTF8Encoding]::new($false))
Write-Host ("C4 Stage 2 static contract audit: PASS; checks={0}; head={1}; stage=PASS_STATIC_CONTRACT_AUDIT_ONLY; overall={2}" -f $script:CheckCount,$actualHead,$policy.qualificationDisposition)
Write-Host ("Report: {0}" -f $reportPath)
