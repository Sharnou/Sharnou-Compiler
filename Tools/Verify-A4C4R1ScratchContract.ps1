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

# The contract pins the historical R1.1 audit input, not the complete
# descendant compiler file. Later accepted R1.2 frame-planner work changes
# Stage0 outside the audited intrinsic emitter closure.
$actualBlob=(& git -C $root hash-object -- $sourceRelative).Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'git hash-object failed while recomputing the candidate Stage0 compiler blob.'}
$candidateTreeBlob=(& git -C $root rev-parse "HEAD:$sourceRelative").Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'git rev-parse failed while resolving the candidate Stage0 source blob.'}
Assert-Equal -Actual $actualBlob -Expected $candidateTreeBlob -Message 'The working Stage0 source does not match the exact candidate tree blob.'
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

function Normalize-SourceText {
    param([string]$Text)
    return $Text.Replace(([string][char]13+[string][char]10),[string][char]10).Replace([string][char]13,[string][char]10)
}

# Compare PowerShell lexical tokens rather than source lines. Newline tokens are
# ignored, while operators, identifiers, literals, comments and punctuation remain
# exact. Optional AST exclusions let the audit remove one specifically qualified
# statement without depending on indentation or line wrapping.
function Get-AstTokenSignature {
    param(
        [System.Management.Automation.Language.Ast]$InputAst,
        [object[]]$Tokens,
        [System.Management.Automation.Language.Ast[]]$ExcludedNodes=@()
    )
    $parts=[Collections.Generic.List[string]]::new()
    $inputStart=[int]$InputAst.Extent.StartOffset
    $inputEnd=[int]$InputAst.Extent.EndOffset
    foreach($token in $Tokens){
        $tokenStart=[int]$token.Extent.StartOffset
        $tokenEnd=[int]$token.Extent.EndOffset
        if($tokenStart -lt $inputStart -or $tokenEnd -gt $inputEnd){continue}
        $kind=[string]$token.Kind
        if($kind -ceq 'NewLine' -or $kind -ceq 'EndOfInput'){continue}
        $excluded=$false
        foreach($excludedNode in $ExcludedNodes){
            $excludedStart=[int]$excludedNode.Extent.StartOffset
            $excludedEnd=[int]$excludedNode.Extent.EndOffset
            if($tokenStart -ge $excludedStart -and $tokenEnd -le $excludedEnd){$excluded=$true;break}
        }
        if(-not $excluded){$parts.Add($kind+[string][char]31+[string]$token.Text)}
    }
    return ($parts -join [char]30)
}

# Rehydrate the original R1.1 source from its accepted commit and verify the
# contract's immutable historical blob pin. The candidate must descend from
# both the C4.4 audit base and the accepted R1.2 AST-planner head.
$auditCommit=[string]$contract.audit.source_commit
& git -C $root cat-file -e $auditCommit
if($LASTEXITCODE -ne 0){throw "Accepted R1.1 audit commit is unavailable: $auditCommit"}
& git -C $root merge-base --is-ancestor $auditCommit $actualHead
if($LASTEXITCODE -ne 0){throw 'Candidate is not a descendant of the accepted R1.1 audit base.'}
$auditTreeBlob=(& git -C $root rev-parse "$($auditCommit):$sourceRelative").Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'Could not resolve historical R1.1 Stage0 source blob.'}
Assert-Equal -Actual $auditTreeBlob -Expected ([string]$contract.audit.source_git_blob_sha1) -Message 'Historical R1.1 source blob differs from the accepted contract pin.'

$r12Commit='2ca73ae9eca76057f8aecae050057c61954a30c3'
$r12ExpectedBlob='a49673174fb8f4e8552f5e5bac9698dcdabe3d8e'
& git -C $root cat-file -e $r12Commit
if($LASTEXITCODE -ne 0){throw "Accepted R1.2 planner commit is unavailable: $r12Commit"}
& git -C $root merge-base --is-ancestor $r12Commit $actualHead
if($LASTEXITCODE -ne 0){throw 'Candidate is not a descendant of the accepted R1.2 AST scratch planner head.'}
$r12TreeBlob=(& git -C $root rev-parse "$($r12Commit):$sourceRelative").Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'Could not resolve accepted R1.2 Stage0 source blob.'}
Assert-Equal -Actual $r12TreeBlob -Expected $r12ExpectedBlob -Message 'Accepted R1.2 Stage0 source identity changed.'

# C5.3 is the accepted source boundary for the one NativeMemoryBorrowCall
# dispatch added to Emit-BuiltinCall. Pin its commit ancestry and exact Stage0
# Git blob before permitting that one narrowly scoped source delta.
$c53Commit='a31dac9b469e292c8e55bf911495f9b7cc49b9de'
$c53ExpectedBlob='cca19caad57bd04a2d822331e350949bde9643d2'
& git -C $root cat-file -e $c53Commit
if($LASTEXITCODE -ne 0){throw "Accepted C5.3 commit is unavailable: $c53Commit"}
& git -C $root merge-base --is-ancestor $c53Commit $actualHead
if($LASTEXITCODE -ne 0){throw 'Candidate is not a descendant of the accepted C5.3 native-memory-borrow emitter head.'}
$c53TreeBlob=(& git -C $root rev-parse "$($c53Commit):$sourceRelative").Trim().ToLowerInvariant()
if($LASTEXITCODE -ne 0){throw 'Could not resolve accepted C5.3 Stage0 source blob.'}
Assert-Equal -Actual $c53TreeBlob -Expected $c53ExpectedBlob -Message 'Accepted C5.3 Stage0 source identity changed.'

$auditSourceLines=@(& git -C $root show "$($auditCommit):$sourceRelative")
if($LASTEXITCODE -ne 0){throw 'Unable to retrieve the historical R1.1 Stage0 source for AST comparison.'}
$r12SourceLines=@(& git -C $root show "$($r12Commit):$sourceRelative")
if($LASTEXITCODE -ne 0){throw 'Unable to retrieve the accepted R1.2 Stage0 source for AST comparison.'}
$c53SourceLines=@(& git -C $root show "$($c53Commit):$sourceRelative")
if($LASTEXITCODE -ne 0){throw 'Unable to retrieve the accepted C5.3 Stage0 source for AST comparison.'}
$auditSourceText=($auditSourceLines -join ([string][char]10))
$r12SourceText=($r12SourceLines -join ([string][char]10))
$c53SourceText=($c53SourceLines -join ([string][char]10))
$normalizedAuditText=Normalize-SourceText $auditSourceText
$normalizedR12Text=Normalize-SourceText $r12SourceText
$normalizedC53Text=Normalize-SourceText $c53SourceText
$normalizedCandidateText=Normalize-SourceText $sourceText

$auditTokens=$null;$auditParseErrors=$null
$auditAst=[System.Management.Automation.Language.Parser]::ParseInput($auditSourceText,[ref]$auditTokens,[ref]$auditParseErrors)
if($auditParseErrors.Count -gt 0){throw 'Historical R1.1 Stage0 source no longer parses as PowerShell.'}
$r12Tokens=$null;$r12ParseErrors=$null
$r12Ast=[System.Management.Automation.Language.Parser]::ParseInput($r12SourceText,[ref]$r12Tokens,[ref]$r12ParseErrors)
if($r12ParseErrors.Count -gt 0){throw 'Accepted R1.2 Stage0 source no longer parses as PowerShell.'}
$c53Tokens=$null;$c53ParseErrors=$null
$c53Ast=[System.Management.Automation.Language.Parser]::ParseInput($c53SourceText,[ref]$c53Tokens,[ref]$c53ParseErrors)
if($c53ParseErrors.Count -gt 0){throw 'Accepted C5.3 Stage0 source no longer parses as PowerShell.'}

$baseFunctionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$candidateFunctionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$r12FunctionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$c53FunctionMap=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach($fn in @($auditAst.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true))){
    if($baseFunctionMap.ContainsKey([string]$fn.Name)){throw "Duplicate historical function definition: $($fn.Name)"}
    $baseFunctionMap.Add([string]$fn.Name,$fn)
}
foreach($fn in @($ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true))){
    if($candidateFunctionMap.ContainsKey([string]$fn.Name)){throw "Duplicate candidate function definition: $($fn.Name)"}
    $candidateFunctionMap.Add([string]$fn.Name,$fn)
}
foreach($fn in @($r12Ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true))){
    if($r12FunctionMap.ContainsKey([string]$fn.Name)){throw "Duplicate R1.2 function definition: $($fn.Name)"}
    $r12FunctionMap.Add([string]$fn.Name,$fn)
}
foreach($fn in @($c53Ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true))){
    if($c53FunctionMap.ContainsKey([string]$fn.Name)){throw "Duplicate C5.3 function definition: $($fn.Name)"}
    $c53FunctionMap.Add([string]$fn.Name,$fn)
}

# Walk the transitive PowerShell-command closure of the original scratch-emitter
# roots. Every function remains source-identical to R1.1 except the three explicit,
# immutable lineage reconciliations below:
# - Get-TempSlotPosition equals the accepted R1.2 planner source.
# - Emit-BuiltinCall equals accepted C5.3, with only its exact borrow dispatch
#   removed by AST-node bounds and token-level comparison to historical R1.1.
# - Emit-Win64PlaceNativeCall equals accepted C5.3, including the pinned call-plan
#   and callsite-offset annotations needed by the C5.3 independent caller verifier.
$auditedEmitterRoots=@('Emit-BuiltinCall','Emit-WindowPumpCore','Emit-D3D11RenderDemo','Emit-ThreadSyncCore','Emit-CreateFileForPath','Emit-D3D11MessagePump')
$pending=[Collections.Generic.List[string]]::new()
$visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach($name in $auditedEmitterRoots){$pending.Add($name)}
$auditedFunctionRows=[Collections.Generic.List[object]]::new()
$c53EmitBuiltinCallReconciliation=$null
$c53EmitWin64PlaceNativeCallReconciliation=$null
$tri02bB5NativeStructSourceReconciliation=$null
$tri02bB5ScratchTempSlotHelperCount=[int]0
$tri02bB5NativeStructPredicateChecked=$false
$tri02bB5LocalObjectLookupChecked=$false
$sha=[Security.Cryptography.SHA256]::Create()
try{
    while($pending.Count -gt 0){
        $name=[string]$pending[0];$pending.RemoveAt(0)
        if(-not $visited.Add($name)){continue}
        if(-not $baseFunctionMap.ContainsKey($name)){throw "Historical scratch-emitter function is missing: $name"}
        if(-not $candidateFunctionMap.ContainsKey($name)){throw "Candidate scratch-emitter function is missing: $name"}
        $baseNode=$baseFunctionMap[$name]
        $candidateNode=$candidateFunctionMap[$name]
        $baseBody=Normalize-SourceText ([string]$baseNode.Extent.Text)
        $candidateBody=Normalize-SourceText ([string]$candidateNode.Extent.Text)
        if($name -ceq 'Get-TempSlotPosition'){
            if(-not $r12FunctionMap.ContainsKey($name)){throw 'Accepted R1.2 source omits Get-TempSlotPosition.'}
            $r12Body=Normalize-SourceText ([string]$r12FunctionMap[$name].Extent.Text)
            if($candidateBody -cne $r12Body){throw 'Get-TempSlotPosition differs from the accepted R1.2 planner implementation.'}
            $baselinePhase='R1.2_ACCEPTED_PLANNER'
            $expectedBody=$r12Body
        }elseif($name -ceq 'Emit-BuiltinCall'){
            if(-not $c53FunctionMap.ContainsKey($name)){throw 'Accepted C5.3 source omits Emit-BuiltinCall.'}
            $c53BuiltinNode=$c53FunctionMap[$name]
            $c53Body=Normalize-SourceText ([string]$c53BuiltinNode.Extent.Text)
            if($candidateBody -cne $c53Body){throw 'Candidate Emit-BuiltinCall differs from the accepted C5.3 implementation.'}

            # Reconstruct the expected dispatch as PowerShell AST, then locate one
            # exact condition + two-statement body (borrow call, return). This accepts
            # equivalent indentation and line wrapping without weakening semantics.
            $expectedBorrowDispatchSource=@'
if ($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall') {
    Emit-Win64NativeMemoryBorrowCall -Node $Node
    return
}
'@
            $expectedBorrowTokens=$null;$expectedBorrowParseErrors=$null
            $expectedBorrowAst=[System.Management.Automation.Language.Parser]::ParseInput($expectedBorrowDispatchSource,[ref]$expectedBorrowTokens,[ref]$expectedBorrowParseErrors)
            if($expectedBorrowParseErrors.Count -gt 0){throw 'Internal expected C5.3 NativeMemoryBorrowCall dispatch does not parse.'}
            $expectedBorrowIfNodes=@($expectedBorrowAst.FindAll({param($node) $node -is [System.Management.Automation.Language.IfStatementAst]},$true))
            if($expectedBorrowIfNodes.Count -ne 1){throw 'Internal expected C5.3 NativeMemoryBorrowCall dispatch is not one IfStatementAst.'}
            $expectedBorrowClauses=@($expectedBorrowIfNodes[0].Clauses)
            if($expectedBorrowClauses.Count -ne 1 -or $null -ne $expectedBorrowIfNodes[0].ElseClause){throw 'Internal expected C5.3 NativeMemoryBorrowCall dispatch has an unexpected clause shape.'}
            $expectedBorrowClause=$expectedBorrowClauses[0]
            $expectedBorrowConditionSignature=Get-AstTokenSignature -InputAst $expectedBorrowClause.Item1 -Tokens $expectedBorrowTokens
            $expectedBorrowStatements=@($expectedBorrowClause.Item2.Statements)
            if($expectedBorrowStatements.Count -ne 2){throw 'Internal expected C5.3 NativeMemoryBorrowCall dispatch must contain exactly two statements.'}
            $expectedBorrowStatementSignatures=@($expectedBorrowStatements | ForEach-Object {Get-AstTokenSignature -InputAst $_ -Tokens $expectedBorrowTokens})

            $matchingBorrowDispatches=[Collections.Generic.List[System.Management.Automation.Language.IfStatementAst]]::new()
            $candidateBorrowIfNodes=@($c53BuiltinNode.FindAll({param($node) $node -is [System.Management.Automation.Language.IfStatementAst]},$true))
            foreach($dispatchNode in $candidateBorrowIfNodes){
                $dispatchClauses=@($dispatchNode.Clauses)
                if($dispatchClauses.Count -ne 1 -or $null -ne $dispatchNode.ElseClause){continue}
                $dispatchClause=$dispatchClauses[0]
                $dispatchConditionSignature=Get-AstTokenSignature -InputAst $dispatchClause.Item1 -Tokens $c53Tokens
                if($dispatchConditionSignature -cne $expectedBorrowConditionSignature){continue}
                $dispatchStatements=@($dispatchClause.Item2.Statements)
                if($dispatchStatements.Count -ne $expectedBorrowStatementSignatures.Count){continue}
                $statementsMatch=$true
                for($statementIndex=0;$statementIndex -lt $dispatchStatements.Count;$statementIndex++){
                    $actualStatementSignature=Get-AstTokenSignature -InputAst $dispatchStatements[$statementIndex] -Tokens $c53Tokens
                    if($actualStatementSignature -cne [string]$expectedBorrowStatementSignatures[$statementIndex]){$statementsMatch=$false;break}
                }
                if($statementsMatch){$matchingBorrowDispatches.Add($dispatchNode)}
            }
            if($matchingBorrowDispatches.Count -ne 1){throw "Accepted C5.3 Emit-BuiltinCall must contain exactly one AST-exact NativeMemoryBorrowCall dispatch; observed=$($matchingBorrowDispatches.Count)."}
            $withoutC53Dispatch=Get-AstTokenSignature -InputAst $c53BuiltinNode -Tokens $c53Tokens -ExcludedNodes @($matchingBorrowDispatches[0])
            $historicalBuiltin=Get-AstTokenSignature -InputAst $baseNode -Tokens $auditTokens
            if($withoutC53Dispatch -cne $historicalBuiltin){throw 'Accepted C5.3 Emit-BuiltinCall is not exactly the R1.1 function plus its one AST-qualified NativeMemoryBorrowCall dispatch.'}
            $c53EmitBuiltinCallReconciliation='PASS_EXACT_C5_3_SINGLE_BORROW_DISPATCH'
            $baselinePhase='C5.3_ACCEPTED_SINGLE_BORROW_DISPATCH'
            $expectedBody=$c53Body
        }elseif($name -ceq 'Emit-Win64PlaceNativeCall'){
            if(-not $c53FunctionMap.ContainsKey($name)){throw 'Accepted C5.3 source omits Emit-Win64PlaceNativeCall.'}
            $c53NativeCallNode=$c53FunctionMap[$name]
            $c53Body=Normalize-SourceText ([string]$c53NativeCallNode.Extent.Text)
            if($candidateBody -cne $c53Body){throw 'Candidate Emit-Win64PlaceNativeCall differs from the accepted C5.3 implementation.'}

            # The accepted C5.3 revision adds an optional precomputed call plan and
            # six explicit callsite-offset fields. Pin the exact parameter order and
            # complete field set so this is not a broad helper-source exemption.
            $expectedNativeCallParameters=@('Signature','BaseDepth','ArgumentCount','CallPlan','CallsiteRecord')
            $actualNativeCallParameters=@($c53NativeCallNode.Body.ParamBlock.Parameters | ForEach-Object {[string]$_.Name.VariablePath.UserPath})
            if(($actualNativeCallParameters -join [char]31) -cne ($expectedNativeCallParameters -join [char]31)){
                throw 'Accepted C5.3 Emit-Win64PlaceNativeCall parameter sequence differs from the pinned call-plan contract.'
            }
            $expectedCallsiteFields=@('frameAllocationOffset','callFrameSize','callInstructionOffset','callInstructionEndOffset','frameReleaseOffset','returnNormalizationEndOffset')
            $actualCallsiteAssignments=@($c53NativeCallNode.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                ([string]$node.Left.Extent.Text).Trim().StartsWith('$CallsiteRecord[',[StringComparison]::Ordinal)
            },$true))
            $actualCallsiteLeftSides=@($actualCallsiteAssignments | ForEach-Object {[string]$_.Left.Extent.Text.Trim()})
            $expectedCallsiteLeftSides=@($expectedCallsiteFields | ForEach-Object {'$CallsiteRecord[' + "'" + $_ + "']"})
            Assert-ExactSet -Actual $actualCallsiteLeftSides -Expected $expectedCallsiteLeftSides -Message 'Accepted C5.3 Emit-Win64PlaceNativeCall callsite annotation set changed.'
            if($actualCallsiteAssignments.Count -ne $expectedCallsiteFields.Count){throw 'Accepted C5.3 Emit-Win64PlaceNativeCall contains duplicate or missing callsite annotations.'}
            $c53EmitWin64PlaceNativeCallReconciliation='PASS_EXACT_C5_3_CALLSITE_INSTRUMENTATION'
            $baselinePhase='C5.3_ACCEPTED_CALLSITE_INSTRUMENTATION'
            $expectedBody=$c53Body
        }elseif($name -ceq 'Emit-IntegerExpression'){
            # TRI-0.2B B.5 has one explicit NativeStruct address-lowering extension.
            # Pin the complete emitter function, then separately prove the new
            # branch emits an address only and does not allocate or consume a
            # scratch temporary. All other helpers stay byte/token-identical.
            $expectedB5HelperSha256='d909c4fe07dcf94b8fd617a1fe25f527df0ae22a7db627b2b172aab62d41851f'
            $candidateHelperSha256=[BitConverter]::ToString(
                $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($candidateBody))
            ).Replace('-','').ToLowerInvariant()
            if($candidateHelperSha256 -cne $expectedB5HelperSha256){
                throw "Emit-IntegerExpression differs from the pinned TRI-0.2B B.5 source; observed=$candidateHelperSha256"
            }
            $historicalTempCalls=@(Get-AstCommandNames -InputAst $baseNode.Body | Where-Object {$_ -ceq 'Get-TempSlotPosition'}).Count
            $candidateTempCalls=@(Get-AstCommandNames -InputAst $candidateNode.Body | Where-Object {$_ -ceq 'Get-TempSlotPosition'}).Count
            if($candidateTempCalls -ne $historicalTempCalls){
                throw "TRI-0.2B B.5 changed the audited Get-TempSlotPosition call count; historical=$historicalTempCalls candidate=$candidateTempCalls"
            }
            $nativeStructBranches=@($candidateNode.FindAll({
                param($node)
                if($node -isnot [System.Management.Automation.Language.IfStatementAst]){return $false}
                $matching=@($node.Clauses | Where-Object {
                    $_.Item1.Extent.Text -match 'Test-SharnouNativeStructSourceType'
                })
                return ($matching.Count -eq 1)
            },$true))
            if($nativeStructBranches.Count -ne 1){
                throw "Pinned B.5 emitter must contain exactly one NativeStruct-local address branch; observed=$($nativeStructBranches.Count)"
            }
            $nativeStructClause=@($nativeStructBranches[0].Clauses | Where-Object {
                $_.Item1.Extent.Text -match 'Test-SharnouNativeStructSourceType'
            })[0]
            $nativeStructBranchCommands=@(Get-AstCommandNames -InputAst $nativeStructClause.Item2)
            Assert-ExactSet -Actual $nativeStructBranchCommands -Expected @(
                'Get-NativeStructLocalObjectBySymbol','Get-FrameDisp','Emit-LeaRaxFrame'
            ) -Message 'TRI-0.2B B.5 NativeStruct address branch contains an unexpected command or missing frame-address operation.'
            foreach($forbidden in @('Get-TempSlotPosition','Emit-StoreRaxFrame','Emit-StoreEaxFrame','Emit-LoadRaxFrame','Emit-LoadEaxFrame')){
                if($forbidden -in $nativeStructBranchCommands){
                    throw "TRI-0.2B B.5 NativeStruct local-address branch unexpectedly consumes scratch helper '$forbidden'."
                }
            }
            if($candidateBody -notmatch 'Test-SharnouNativeStructRefSourceType' -or
               $candidateBody -notmatch 'NativeStructAddressEvents'){
                throw 'Pinned B.5 emitter omits NativeStructRef argument marshalling or exact LEA evidence.'
            }
            if(-not $candidateFunctionMap.ContainsKey('Test-SharnouNativeStructSourceType') -or
               -not $candidateFunctionMap.ContainsKey('Get-NativeStructLocalObjectBySymbol')){
                throw 'Pinned B.5 emitter dependencies are incomplete.'
            }
            $expectedNativeStructPredicate=@'
function Test-SharnouNativeStructSourceType {
    param([string]$TypeName)
    return ($TypeName -cmatch '^NativeStruct<[A-Za-z_][A-Za-z0-9_]*>            $tri02bB5NativeStructSourceReconciliation='PASS_EXACT_NATIVE_STRUCT_POINTER_LOWERING_NO_SCRATCH_DELTA'
            $tri02bB5ScratchTempSlotHelperCount=$candidateTempCalls
            $baselinePhase='TRI_0_2B_B5_NATIVE_STRUCT_REF_LOWERING'
            $expectedBody=$candidateBody
        }else{
            if($candidateBody -cne $baseBody){throw "Audited scratch emitter/helper source changed without a new source audit: $name"}
            $baselinePhase='R1.1_AUDITED_SOURCE'
            $expectedBody=$baseBody
        }
        $expectedHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($expectedBody))).Replace('-','').ToLowerInvariant()
        $candidateHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($candidateBody))).Replace('-','').ToLowerInvariant()
        $auditedFunctionRows.Add([pscustomobject][ordered]@{
            function=$name
            baseline_phase=$baselinePhase
            expected_sha256=$expectedHash
            candidate_sha256=$candidateHash
            source_equal=$true
        })
        foreach($commandName in (Get-AstCommandNames -InputAst $baseNode.Body)){
            if($baseFunctionMap.ContainsKey($commandName) -and -not $visited.Contains($commandName)){
                $pending.Add($commandName)
            }
        }
    }
}finally{$sha.Dispose()}
if(-not $visited.Contains('Get-TempSlotPosition')){throw 'R1.2 Get-TempSlotPosition planner exception was not reached from the audited emitter/helper graph.'}
if(-not $visited.Contains('Emit-BuiltinCall') -or $c53EmitBuiltinCallReconciliation -cne 'PASS_EXACT_C5_3_SINGLE_BORROW_DISPATCH'){
    throw 'Accepted C5.3 Emit-BuiltinCall single-dispatch provenance reconciliation was not completed.'
}
if(-not $visited.Contains('Emit-Win64PlaceNativeCall') -or $c53EmitWin64PlaceNativeCallReconciliation -cne 'PASS_EXACT_C5_3_CALLSITE_INSTRUMENTATION'){
    throw 'Accepted C5.3 Emit-Win64PlaceNativeCall callsite-instrumentation provenance reconciliation was not completed.'
}

# The literal builtin registry and the no-op worker leaf are outside ordinary
# function AST extents. Pin both to the accepted R1.1 source as well.
$registryStartToken='$builtinDefinitions = @('
$registryEndToken='foreach ($definition in $builtinDefinitions)'
$auditRegistryStart=$normalizedAuditText.IndexOf($registryStartToken,[StringComparison]::Ordinal)
$candidateRegistryStart=$normalizedCandidateText.IndexOf($registryStartToken,[StringComparison]::Ordinal)
if($auditRegistryStart -lt 0 -or $candidateRegistryStart -lt 0){throw 'Literal builtin registry start is missing.'}
$auditRegistryEnd=$normalizedAuditText.IndexOf($registryEndToken,$auditRegistryStart,[StringComparison]::Ordinal)
$candidateRegistryEnd=$normalizedCandidateText.IndexOf($registryEndToken,$candidateRegistryStart,[StringComparison]::Ordinal)
if($auditRegistryEnd -lt 0 -or $candidateRegistryEnd -lt 0){throw 'Literal builtin registry end is missing.'}
$auditRegistry=$normalizedAuditText.Substring($auditRegistryStart,$auditRegistryEnd-$auditRegistryStart)
$candidateRegistry=$normalizedCandidateText.Substring($candidateRegistryStart,$candidateRegistryEnd-$candidateRegistryStart)
if($auditRegistry -cne $candidateRegistry){throw 'Literal builtin registry changed since the accepted R1.1 audit.'}

$workerPattern="Mark-CodeLabel\s+-Label\s+'__sharnou_worker'\s*Emit-Bytes\s+-Bytes\s+\(\[byte\[\]\]@\(\s*0x31\s*,\s*0xC0\s*,\s*0xC3\s*\)\)"
$auditWorker=[regex]::Match($normalizedAuditText,$workerPattern)
$candidateWorker=[regex]::Match($normalizedCandidateText,$workerPattern)
if(-not $auditWorker.Success -or -not $candidateWorker.Success -or $auditWorker.Value -cne $candidateWorker.Value){throw 'The no-op __sharnou_worker leaf differs from the accepted R1.1 source.'}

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
    recomputed_source_git_blob_sha1=$auditTreeBlob
    expected_source_git_blob_sha1=[string]$contract.audit.source_git_blob_sha1
    recomputed_candidate_source_git_blob_sha1=$actualBlob
    accepted_r1_2_source_commit=$r12Commit
    accepted_r1_2_source_git_blob_sha1=$r12TreeBlob
    accepted_c5_3_source_commit=$c53Commit
    accepted_c5_3_source_git_blob_sha1=$c53TreeBlob
    c5_3_emit_builtin_call_reconciliation=$c53EmitBuiltinCallReconciliation
    c5_3_emit_win64_place_native_call_reconciliation=$c53EmitWin64PlaceNativeCallReconciliation
    tri_02b_b5_native_struct_source_reconciliation=$tri02bB5NativeStructSourceReconciliation
    tri_02b_b5_scratch_temp_slot_helper_count=$tri02bB5ScratchTempSlotHelperCount
    tri_02b_b5_native_struct_predicate_checked=$tri02bB5NativeStructPredicateChecked
    tri_02b_b5_local_object_lookup_checked=$tri02bB5LocalObjectLookupChecked
    tri_02b_b5_scratch_delta_bytes=0
    audited_emitter_helper_count=$auditedFunctionRows.Count
    audited_emitter_helpers=@($auditedFunctionRows.ToArray())
    source_audit_relation='R1.1_EMITTER_CLOSURE_RECONCILED_WITH_ACCEPTED_R1.2_C5_3_AND_TRI02B_B5'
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
)
}
'@
            $actualNativeStructPredicate=(Normalize-SourceText ([string]$candidateFunctionMap['Test-SharnouNativeStructSourceType'].Extent.Text)).TrimEnd([char]10)
            $expectedNativeStructPredicateText=(Normalize-SourceText $expectedNativeStructPredicate).TrimEnd([char]10)
            if($actualNativeStructPredicate -cne $expectedNativeStructPredicateText){
                throw 'TRI-0.2B B.5 NativeStruct type predicate differs from its exact closed grammar.'
            }
            $expectedNativeStructLookup=@'
function Get-NativeStructLocalObjectBySymbol {
    param([int]$SymbolId)
    if($null -eq $script:ActiveContext){throw 'NativeStruct object lookup has no active frame.'}
    $rows=@($script:ActiveContext.NativeStructLocalObjects|Where-Object{[int]$_.source_symbol_id -eq $SymbolId})
    if($rows.Count -ne 1){throw "NativeStruct object lookup for symbol $SymbolId returned $($rows.Count) objects."}
    return $rows[0]
}
'@
            $actualNativeStructLookup=(Normalize-SourceText ([string]$candidateFunctionMap['Get-NativeStructLocalObjectBySymbol'].Extent.Text)).TrimEnd([char]10)
            $expectedNativeStructLookupText=(Normalize-SourceText $expectedNativeStructLookup).TrimEnd([char]10)
            if($actualNativeStructLookup -cne $expectedNativeStructLookupText){
                throw 'TRI-0.2B B.5 NativeStruct local-object lookup differs from the exact frame-owned symbol lookup.'
            }
            $tri02bB5NativeStructPredicateChecked=$true
            $tri02bB5LocalObjectLookupChecked=$true
            $tri02bB5NativeStructSourceReconciliation='PASS_EXACT_NATIVE_STRUCT_POINTER_LOWERING_NO_SCRATCH_DELTA'
            $tri02bB5ScratchTempSlotHelperCount=$candidateTempCalls
            $baselinePhase='TRI_0_2B_B5_NATIVE_STRUCT_REF_LOWERING'
            $expectedBody=$candidateBody
        }else{
            if($candidateBody -cne $baseBody){throw "Audited scratch emitter/helper source changed without a new source audit: $name"}
            $baselinePhase='R1.1_AUDITED_SOURCE'
            $expectedBody=$baseBody
        }
        $expectedHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($expectedBody))).Replace('-','').ToLowerInvariant()
        $candidateHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($candidateBody))).Replace('-','').ToLowerInvariant()
        $auditedFunctionRows.Add([pscustomobject][ordered]@{
            function=$name
            baseline_phase=$baselinePhase
            expected_sha256=$expectedHash
            candidate_sha256=$candidateHash
            source_equal=$true
        })
        foreach($commandName in (Get-AstCommandNames -InputAst $baseNode.Body)){
            if($baseFunctionMap.ContainsKey($commandName) -and -not $visited.Contains($commandName)){
                $pending.Add($commandName)
            }
        }
    }
}finally{$sha.Dispose()}
if(-not $visited.Contains('Get-TempSlotPosition')){throw 'R1.2 Get-TempSlotPosition planner exception was not reached from the audited emitter/helper graph.'}
if(-not $visited.Contains('Emit-BuiltinCall') -or $c53EmitBuiltinCallReconciliation -cne 'PASS_EXACT_C5_3_SINGLE_BORROW_DISPATCH'){
    throw 'Accepted C5.3 Emit-BuiltinCall single-dispatch provenance reconciliation was not completed.'
}
if(-not $visited.Contains('Emit-Win64PlaceNativeCall') -or $c53EmitWin64PlaceNativeCallReconciliation -cne 'PASS_EXACT_C5_3_CALLSITE_INSTRUMENTATION'){
    throw 'Accepted C5.3 Emit-Win64PlaceNativeCall callsite-instrumentation provenance reconciliation was not completed.'
}

# The literal builtin registry and the no-op worker leaf are outside ordinary
# function AST extents. Pin both to the accepted R1.1 source as well.
$registryStartToken='$builtinDefinitions = @('
$registryEndToken='foreach ($definition in $builtinDefinitions)'
$auditRegistryStart=$normalizedAuditText.IndexOf($registryStartToken,[StringComparison]::Ordinal)
$candidateRegistryStart=$normalizedCandidateText.IndexOf($registryStartToken,[StringComparison]::Ordinal)
if($auditRegistryStart -lt 0 -or $candidateRegistryStart -lt 0){throw 'Literal builtin registry start is missing.'}
$auditRegistryEnd=$normalizedAuditText.IndexOf($registryEndToken,$auditRegistryStart,[StringComparison]::Ordinal)
$candidateRegistryEnd=$normalizedCandidateText.IndexOf($registryEndToken,$candidateRegistryStart,[StringComparison]::Ordinal)
if($auditRegistryEnd -lt 0 -or $candidateRegistryEnd -lt 0){throw 'Literal builtin registry end is missing.'}
$auditRegistry=$normalizedAuditText.Substring($auditRegistryStart,$auditRegistryEnd-$auditRegistryStart)
$candidateRegistry=$normalizedCandidateText.Substring($candidateRegistryStart,$candidateRegistryEnd-$candidateRegistryStart)
if($auditRegistry -cne $candidateRegistry){throw 'Literal builtin registry changed since the accepted R1.1 audit.'}

$workerPattern="Mark-CodeLabel\s+-Label\s+'__sharnou_worker'\s*Emit-Bytes\s+-Bytes\s+\(\[byte\[\]\]@\(\s*0x31\s*,\s*0xC0\s*,\s*0xC3\s*\)\)"
$auditWorker=[regex]::Match($normalizedAuditText,$workerPattern)
$candidateWorker=[regex]::Match($normalizedCandidateText,$workerPattern)
if(-not $auditWorker.Success -or -not $candidateWorker.Success -or $auditWorker.Value -cne $candidateWorker.Value){throw 'The no-op __sharnou_worker leaf differs from the accepted R1.1 source.'}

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
    recomputed_source_git_blob_sha1=$auditTreeBlob
    expected_source_git_blob_sha1=[string]$contract.audit.source_git_blob_sha1
    recomputed_candidate_source_git_blob_sha1=$actualBlob
    accepted_r1_2_source_commit=$r12Commit
    accepted_r1_2_source_git_blob_sha1=$r12TreeBlob
    accepted_c5_3_source_commit=$c53Commit
    accepted_c5_3_source_git_blob_sha1=$c53TreeBlob
    c5_3_emit_builtin_call_reconciliation=$c53EmitBuiltinCallReconciliation
    c5_3_emit_win64_place_native_call_reconciliation=$c53EmitWin64PlaceNativeCallReconciliation
    tri_02b_b5_native_struct_source_reconciliation=$tri02bB5NativeStructSourceReconciliation
    tri_02b_b5_scratch_temp_slot_helper_count=$tri02bB5ScratchTempSlotHelperCount
    tri_02b_b5_scratch_delta_bytes=0
    audited_emitter_helper_count=$auditedFunctionRows.Count
    audited_emitter_helpers=@($auditedFunctionRows.ToArray())
    source_audit_relation='R1.1_EMITTER_CLOSURE_RECONCILED_WITH_ACCEPTED_R1.2_C5_3_AND_TRI02B_B5'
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
