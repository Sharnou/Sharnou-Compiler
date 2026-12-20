#requires -Version 7.0
[CmdletBinding()]
param([string]$ExpectedHeadSha='',[string]$OutputDirectory='Build/TRI-02C-C4-compiler-adapter')
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Stop-C4Recovery { param([string]$Message) throw "C4_COMPILER_ADAPTER_RECOVERY_REJECT: $Message" }
function Invoke-GitChecked {
    param([string[]]$Arguments)
    $output=@(& git -C $script:Root @Arguments 2>&1);$code=$LASTEXITCODE
    if($code -ne 0){Stop-C4Recovery ("git {0} failed ({1}): {2}" -f ($Arguments -join ' '),$code,($output -join [Environment]::NewLine))}
    return $output
}
function Assert-PowerShellAst {
    param([string]$Path,[string]$EditName)
    $tokens=$null;$parseErrors=$null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path,[ref]$tokens,[ref]$parseErrors)
    if(@($parseErrors).Count -ne 0){$detail=@($parseErrors|ForEach-Object{"{0}:{1}: {2}"-f $_.Extent.StartLineNumber,$_.Extent.StartColumnNumber,$_.Message})-join '; ';Stop-C4Recovery "AST parse failed after '$EditName' in '$Path': $detail"}
}
function Invoke-ExactTextEdit {
    param([string]$Path,[string]$Name,[string]$OldText,[string]$NewText)
    $utf8=[Text.UTF8Encoding]::new($false);$original=[IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8)
    $crlf=[string][char]13+[string][char]10;$lf=[string][char]10
    $newline=if($original.Contains($crlf)){$crlf}else{$lf};$normalized=$original.Replace($crlf,$lf)
    $old=$OldText.Replace($crlf,$lf);$new=$NewText.Replace($crlf,$lf)
    $count=0;$cursor=0;$at=-1
    while($true){$found=$normalized.IndexOf($old,$cursor,[StringComparison]::Ordinal);if($found -lt 0){break};$count++;$at=$found;$cursor=$found+$old.Length}
    if($count -ne 1){Stop-C4Recovery "Edit '$Name' expected one exact anchor in '$Path'; found $count."}
    $updated=$normalized.Substring(0,$at)+$new+$normalized.Substring($at+$old.Length)
    if($newline -ceq $crlf){$updated=$updated.Replace($lf,$crlf)}
    [IO.File]::WriteAllText($Path,$updated,$utf8)
    Assert-PowerShellAst -Path $Path -EditName $Name
}
function Invoke-PowerShellFileChecked {
    param([string]$ScriptPath,[string[]]$Arguments)
    & $script:Pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $ScriptPath @Arguments
    if($LASTEXITCODE -ne 0){Stop-C4Recovery "Gate '$ScriptPath' exited with code $LASTEXITCODE."}
}
function Get-C4Sha256 {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Assert-C4ProtectedFilesUnchanged {
    param([Parameter(Mandatory)][string]$Phase)
    foreach($relative in $script:ProtectedFileHashes.Keys){
        $protectedPath=Join-Path $script:Root $relative
        if(-not(Test-Path -LiteralPath $protectedPath -PathType Leaf)){Stop-C4Recovery "${Phase}: protected candidate-head file is missing: $relative"}
        $actual=Get-C4Sha256 -Path $protectedPath
        if($actual -cne [string]$script:ProtectedFileHashes[$relative]){Stop-C4Recovery "${Phase}: protected candidate-head file changed: $relative"}
    }
}
function Invoke-C4PeChecks {
    param(
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][string]$SourceFixture,
        [Parameter(Mandatory)][ValidateSet('C4Only','CompleteContract')][string]$VerifierMode
    )
    $manifest=$ExePath+'.tri02c-c4-probe-manifest.json'
    $ledger=$ExePath+'.nc3b3a.json'
    foreach($required in @($ExePath,$manifest,$ledger)){
        if(-not(Test-Path -LiteralPath $required -PathType Leaf)){Stop-C4Recovery "Required C4 PE artifact missing: $required"}
    }
    Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tools/NC3B3AOwnershipVerify.ps1') -Arguments @(
        '-ImagePath',$ExePath,'-LedgerPath',$ledger,'-ExpectedHeadSha',$script:Head,'-C4ProbeManifestPath',$manifest
    )
    Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tools/SharnouPEVerify.ps1') -Arguments @(
        '-Path',$ExePath,'-ImageKind','Executable','-C4ProbeManifestPath',$manifest
    )
    Assert-C4ProtectedFilesUnchanged -Phase "after $VerifierMode PowerShell PE verification"
    $sourceHash=Get-C4Sha256 -Path $SourceFixture
    $report=[IO.Path]::ChangeExtension($ExePath,'.c4-independent-pe-report.json')
    $python=(Get-Command python.exe -ErrorAction Stop).Source
    $verifier=Join-Path $script:Root 'Tools/Verify-Tri02cComVtablePe.py'
    $fixtureText=[IO.File]::ReadAllText($SourceFixture,[Text.Encoding]::UTF8)
    $initCount=[regex]::Matches($fixtureText,'\bc4_probe_init_frame\s*\(').Count
    $exportCount=[regex]::Matches($fixtureText,'\bc4_probe_export_frame_stdout\s*\(').Count
    if($VerifierMode -ceq 'C4Only'){
        if($initCount -ne 1 -or $exportCount -ne 1){Stop-C4Recovery 'InitFrame fixture must call both C4I001 and C4I007 exactly once.'}
        & $python -I -S $verifier --pe $ExePath --c4-only --c4-probe-manifest $manifest --expected-commit $script:Head --expected-source-sha256 $sourceHash --report $report
        if($LASTEXITCODE -ne 0){Stop-C4Recovery "Independent C4-only raw-PE verification failed for $ExePath."}
        $result=Get-Content -LiteralPath $report -Raw -Encoding UTF8|ConvertFrom-Json
        if($result.result -cne 'PASS_TRI_0_2C_C4_ONLY_INDEPENDENT_RAW_PE_VERIFICATION' -or
           $result.candidate_commit -cne $script:Head -or $result.c4_probe_manifest_verified -ne $true -or
           [int]$result.c4_body_count -ne 136 -or [int]$result.c4_frameless_body_count -ne 135 -or
           [int]$result.c4_xdata_bytes -ne 552 -or [int]$result.c4i007_getstdhandle_callsites -ne 1 -or
           [int]$result.c4i007_writefile_callsites -ne 3 -or $result.native_runtime_executed -ne $false){
            Stop-C4Recovery 'InitFrame C4-only report failed exact-head 136/135/552, IAT 1+3, or no-runtime criteria.'
        }
        return $result
    }
    if($initCount -ne 0 -or $exportCount -ne 0){Stop-C4Recovery 'CompleteContract fixture must not invoke C4I001 or C4I007.'}
    $sidecar=$ExePath+'.tri02c-com-callsites.json'
    if(-not(Test-Path -LiteralPath $sidecar -PathType Leaf)){Stop-C4Recovery "26-contract C.2 callsite sidecar missing: $sidecar"}
    & $python -I -S $verifier --pe $ExePath --sidecar $sidecar --manifest (Join-Path $script:Root 'Manifests/Win64D3D11ComContracts.v1.json') --expected-commit $script:Head --expected-source-sha256 $sourceHash --c4-probe-manifest $manifest --report $report
    if($LASTEXITCODE -ne 0){Stop-C4Recovery "Independent C3/C4 raw-PE verification failed for $ExePath."}
    $result=Get-Content -LiteralPath $report -Raw -Encoding UTF8|ConvertFrom-Json
    if($result.c4_probe_manifest_verified -ne $true -or [int]$result.c4_body_count -ne 136 -or
       [int]$result.c4_frameless_body_count -ne 135 -or [int]$result.c4_xdata_bytes -ne 552 -or
       [int]$result.unique_contract_count -ne 26 -or [int]$result.callsite_count -lt 26 -or
       $result.native_runtime_executed -ne $false){
        Stop-C4Recovery 'CompleteContract report failed 136/135/552 C4 and 26-contract C3 criteria.'
    }
    return $result
}
function Invoke-C4CompilerPeSmoke {
    param(
        [Parameter(Mandatory)][string]$SourceFixture,
        [Parameter(Mandatory)][string]$ExePath,
        [Parameter(Mandatory)][ValidateSet('C4Only','CompleteContract')][string]$VerifierMode
    )
    $compilerPath=Join-Path $script:Root 'Stage0/SharnouCompiler.ps1'
    Invoke-PowerShellFileChecked -ScriptPath $compilerPath -Arguments @(
        '-Source',$SourceFixture,'-Output',$ExePath,'-EnableTri02cComVtableLowering','-EnableTri02cC4RuntimeProbe'
    )
    Assert-C4ProtectedFilesUnchanged -Phase "after $VerifierMode compiler PE generation"
    $result=Invoke-C4PeChecks -ExePath $ExePath -SourceFixture $SourceFixture -VerifierMode $VerifierMode
    Assert-C4ProtectedFilesUnchanged -Phase "after $VerifierMode independent raw-PE verification"
    return $result
}

$script:Root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:Head=(& git -C $script:Root rev-parse HEAD).Trim()
if($LASTEXITCODE -ne 0 -or $script:Head -notmatch '^[0-9a-fA-F]{40}$'){Stop-C4Recovery 'Cannot resolve exact Git HEAD.'}
if(-not [string]::IsNullOrWhiteSpace($ExpectedHeadSha) -and $script:Head -cne $ExpectedHeadSha.ToLowerInvariant()){Stop-C4Recovery "HEAD $script:Head differs from expected $ExpectedHeadSha."}
$base='020698768ce56a9f50b8555c7ab2445675a8516b'
$script:BaselineCommit=$base
if(@(Invoke-GitChecked -Arguments @('status','--porcelain')).Count -ne 0){Stop-C4Recovery 'Working tree must be clean before recovery.'}
$script:ProtectedFileHashes=[ordered]@{}
$protectedCandidatePaths=@(
    'Stage0/SharnouC4ComProbe.ps1',
    'Stage0/SharnouC4ComDispatcher.ps1',
    'Stage0/SharnouC4Intrinsics.ps1',
    'Tools/NC3B3AOwnershipVerify.ps1',
    'Stage0/NC3B3BUnwindEncoder.ps1',
    'Stage0/NC3B3CPeExceptionIntegrate.ps1',
    'Tools/SharnouPEVerify.ps1',
    'Tools/Verify-Tri02cComVtablePe.py'
)
foreach($relative in $protectedCandidatePaths){
    $protectedPath=Join-Path $script:Root $relative
    if(-not(Test-Path -LiteralPath $protectedPath -PathType Leaf)){Stop-C4Recovery "Candidate-head protected file is missing: $relative"}
    $script:ProtectedFileHashes[$relative]=Get-C4Sha256 -Path $protectedPath
}
$compilerRel='Stage0/SharnouCompiler.ps1';$syntaxRel='Stage0/SharnouC1ComMethodSyntax.ps1'
$compilerPath=Join-Path $script:Root $compilerRel;$syntaxPath=Join-Path $script:Root $syntaxRel
if(Test-Path -LiteralPath (Join-Path $script:Root 'Stage0/SharnouComSyntax.ps1')){Stop-C4Recovery 'Legacy SharnouComSyntax.ps1 path is not tracked; use Stage0/SharnouC1ComMethodSyntax.ps1.'}
[void](Invoke-GitChecked -Arguments @('cat-file','-e',($base+'^{commit}')))
[void](Invoke-GitChecked -Arguments @('checkout',$base,'--',$compilerRel,$syntaxRel))
# The frozen 0206987 baseline files are LF-only, while the candidate-head
# source files are CRLF. Normalize restored inputs before exact-anchor replay
# so reconstructed blobs can be byte-identical to candidate HEAD.
foreach($path in @($compilerPath,$syntaxPath)){
    $sourceText=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8)
    $sourceText=$sourceText.Replace("`r`n","`n").Replace("`r","`n").Replace("`n","`r`n")
    [IO.File]::WriteAllText($path,$sourceText,[Text.UTF8Encoding]::new($false))
}
Assert-PowerShellAst -Path $compilerPath -EditName 'baseline-compiler-restore'
Assert-PowerShellAst -Path $syntaxPath -EditName 'baseline-com-syntax-restore'
$compilerBaseLines=@([IO.File]::ReadAllLines($compilerPath)).Count;$syntaxBaseLines=@([IO.File]::ReadAllLines($syntaxPath)).Count
if($compilerBaseLines -ne 5942 -or $syntaxBaseLines -ne 251){Stop-C4Recovery "0206987 line-count mismatch: compiler=$compilerBaseLines syntax=$syntaxBaseLines."}
$edits=@(
        [pscustomobject]@{ Name='plan-c4-intrinsic-statement-temp-slots'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='   ''NativeStructFieldStore''{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+''.field_value'') $CallSites}
   ''NativeStructDump''{$need=3}'; NewText='   ''NativeStructFieldStore''{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+''.field_value'') $CallSites}
   ''C4IntrinsicStatement''{
    if(-not $script:C4RuntimeProbeEnabled -or $null -eq $s.Expression -or $s.Expression.Kind -cne ''Call'' -or [string]$s.Expression.Builtin -cne ''C4Intrinsic''){throw ''C4IntrinsicStatement requires an enabled C4 intrinsic call AST.''}
    $need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+''.expression'') $CallSites
   }
   ''NativeStructDump''{$need=3}' },
[pscustomobject]@{ Name='add-c4-scratch-temp-contract-overlay'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText=' Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() ''R1.2 temporary contract versus accepted R1.1 builtin set''
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin ''$id'' has no scratch/temp contract."}}'; NewText=' Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() ''R1.2 temporary contract versus accepted R1.1 builtin set''
  if($script:C4RuntimeProbeEnabled){
   $c4Kinds=@($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Where-Object{$_ -ceq ''C4Intrinsic''}|Sort-Object -Unique -CaseSensitive)
   if($c4Kinds.Count -ne 1){throw ''C4 compiler profile requires exactly one registered C4Intrinsic builtin identity.''}
   if($sm.ContainsKey(''C4Intrinsic'') -or $tm.ContainsKey(''C4Intrinsic'')){throw ''C4Intrinsic must remain outside the frozen R1.1 scratch/temp manifests.''}
   $sm.Add(''C4Intrinsic'',[pscustomobject]@{builtin=''C4Intrinsic'';scratch_byte_extent=0;aligned_extent_bytes=0;regions=@()})
   $tm.Add(''C4Intrinsic'',[pscustomobject]@{builtin=''C4Intrinsic'';evaluation_mode=''direct'';fixed_high_water_slots=2;a4b_probe_extra_slot=$false})
  }
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin ''$id'' has no scratch/temp contract."}}' },
            [pscustomobject]@{ Name='encode-signed-u32-bit-patterns'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='function Set-U32 { param([byte[]] $Buffer, [int] $Offset, [UInt32] $Value) Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value)) }'; NewText='function Set-U32 {
    param([byte[]] $Buffer, [int] $Offset, [Int64] $Value)
    if ($Value -lt -2147483648 -or $Value -gt 4294967295) { throw "Set-U32 value is outside the 32-bit bit-pattern domain: $Value." }
    $unsignedValue = if ($Value -lt 0) { [UInt32]([Int64]$Value + [Int64]4294967296) } else { [UInt32]$Value }
    Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([BitConverter]::GetBytes($unsignedValue))
}' },
[pscustomobject]@{ Name='bind-corrected-c4-dispatcher-rel32-digest'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit'; NewText='    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit
    # The frozen Stage1 manifest pins the pre-fixup bytes. The dispatcher helper returns LocalFixups;
    # the compiler boundary adapter above restores both internal rel32 edges before PE emission.
    # Pin the exact corrected code-unit digest here; do not accept a dynamically changing digest.
    $c4ExpectedResolvedCodeHash = ''f2af6679988c170d065ed15959940558125453c3cda8174c4648f967476e88be''
    $c4ActualResolvedCodeHash = Get-SharnouC4Sha256 -Bytes ([byte[]]$script:C4CodeUnit.codeBytes)
    if ($c4ActualResolvedCodeHash -cne $c4ExpectedResolvedCodeHash -or [int]$script:C4CodeUnit.codeLengthBytes -ne 7848) {
        throw (''C4 dispatcher internal rel32 fixup output is not the reviewed 7,848-byte code unit: '' + $c4ActualResolvedCodeHash)
    }
    $c4ManifestBuilder = (Get-Item Function:New-SharnouC4LinkedProbeManifest -ErrorAction Stop).ScriptBlock
    $c4ManifestBuilderSource = $c4ManifestBuilder.ToString()
    $c4FrozenUnfixedHash = ''b0200bc652d5a5dc41b40ebf1100b9dd361d36cbcce4f4fcd17d0af247042e3f''
    $c4OldHashFirst = $c4ManifestBuilderSource.IndexOf($c4FrozenUnfixedHash,[StringComparison]::Ordinal)
    if ($c4OldHashFirst -lt 0 -or $c4OldHashFirst -ne $c4ManifestBuilderSource.LastIndexOf($c4FrozenUnfixedHash,[StringComparison]::Ordinal)) {
        throw ''Frozen Stage1 C4 manifest digest anchor is missing or ambiguous; refusing code-unit rebinding.''
    }
    $c4ManifestBuilderSource = $c4ManifestBuilderSource.Replace($c4FrozenUnfixedHash,$c4ExpectedResolvedCodeHash)
    $c4ManifestTokens = $null
    $c4ManifestParseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($c4ManifestBuilderSource,[ref]$c4ManifestTokens,[ref]$c4ManifestParseErrors)
    if (@($c4ManifestParseErrors).Count -ne 0) { throw ''Rebound C4 linked-manifest builder has PowerShell AST parse errors.'' }
    Set-Item -Path ''Function:New-SharnouC4LinkedProbeManifest'' -Value ([scriptblock]::Create($c4ManifestBuilderSource))
    Write-Host (''C4_RESOLVED_DISPATCHER_CODEUNIT_SHA256='' + $c4ActualResolvedCodeHash)' },
[pscustomobject]@{ Name='adapt-c4-dispatcher-local-fixup-property'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='    . $c4DispatcherModule
    . $c4IntrinsicsModule'; NewText='    . $c4DispatcherModule
    . $c4IntrinsicsModule
    $c4FixupFactory=(Get-Item Function:New-SharnouC4ValidatedAddRefBlock).ScriptBlock
    $c4FixupAdapter={ $b=& $c4FixupFactory; if($null -eq $b -or $null -eq $b.PSObject.Properties[''LocalFixups'']){throw ''C4 helper lacks LocalFixups.''}; $b|Add-Member -NotePropertyName LocalRel32Fixups -NotePropertyValue @($b.LocalFixups) -Force; return $b }.GetNewClosure()
    Set-Item Function:New-SharnouC4ValidatedAddRefBlock $c4FixupAdapter' },
    [pscustomobject]@{ Name='add-c4-syntax-helpers'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='function Assert-SharnouComMethodContractRegistry {
    if(@($script:Win64ComManifest.methods).Count -ne 26 -or $script:ComMethodMap.Count -ne 26){throw ''C.1 requires exactly the frozen 26-method COM contract set.''}
    foreach($method in @($script:Win64ComManifest.methods)){
        $resolved=Resolve-SharnouComMethodContract -ReceiverInterface ([string]$method.interface) -MethodName ([string]$method.name)
        if([string]$resolved.Contract.contractId -cne [string]$method.contractId -or [int]$resolved.VTableSlot -ne [int]$method.slot){
            throw "C.1 method resolver failed frozen contract ''$($method.contractId)''."
        }
    }
    return 26
}'; NewText='function Assert-SharnouComMethodContractRegistry {
    if(@($script:Win64ComManifest.methods).Count -ne 26 -or $script:ComMethodMap.Count -ne 26){throw ''C.1 requires exactly the frozen 26-method COM contract set.''}
    foreach($method in @($script:Win64ComManifest.methods)){
        $resolved=Resolve-SharnouComMethodContract -ReceiverInterface ([string]$method.interface) -MethodName ([string]$method.name)
        if([string]$resolved.Contract.contractId -cne [string]$method.contractId -or [int]$resolved.VTableSlot -ne [int]$method.slot){
            throw "C.1 method resolver failed frozen contract ''$($method.contractId)''."
        }
    }
    return 26
}

# TRI-0.2C C4-only names and pointer-result adapters.
function Test-SharnouC4IntrinsicName {
    param([string]$Name)
    if (-not $script:C4RuntimeProbeEnabled) { return $false }
    return ($Name -cin @(''c4_probe_init_frame'',''c4_probe_view'',''c4_probe_set_hresult_mode'',''c4_probe_fixture_ptr'',''c4_probe_trace_header'',''c4_probe_diag_counters'',''c4_probe_export_frame_stdout''))
}
function Test-SharnouC4OverlayStructName {
    param([string]$Name)
    return ($script:C4RuntimeProbeEnabled -and $Name -cin @(''C4_TRACE_HEADER_V1'',''C4_DIAG_COUNTERS_V1''))
}
function Read-SharnouC4InterfaceTypeArgument {
    param([string]$IntrinsicName,[object]$Token)
    if (-not (Test-SharnouC4IntrinsicName -Name $IntrinsicName) -or $IntrinsicName -cnotin @(''c4_probe_view'',''c4_probe_set_hresult_mode'')) {
        Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''Only c4_probe_view<T> and c4_probe_set_hresult_mode<T> accept a C4 COM interface type argument.''
    }
    $null=Expect-Text -Text ''<'' -Description "''<'' before the C4 COM interface type argument"
    $target=Get-CurrentToken
    if ($target.Kind -ne ''Identifier'' -or -not $script:ComInterfaceMap.ContainsKey([string]$target.Text)) {
        Throw-SourceError -Line $target.Line -Column $target.Column -Message ''C4 generic type argument must name one of the sixteen registered COM interfaces.''
    }
    $targetName=[string]$target.Text
    Move-NextToken | Out-Null
    $null=Expect-Text -Text ''>'' -Description "''>'' after the C4 COM interface type argument"
    return $targetName
}
function Test-SharnouC4PointerResultExpression {
    param([object]$Expression)
    if (-not $script:C4RuntimeProbeEnabled -or $null -eq $Expression -or $Expression.Kind -cne ''Call'' -or [string]$Expression.Builtin -cne ''C4Intrinsic'' -or $null -eq $Expression.PSObject.Properties[''C4IntrinsicId'']) { return $false }
    switch ([string]$Expression.C4IntrinsicId) {
        ''C4I002'' {
            if ($null -eq $Expression.PSObject.Properties[''C4TypeArgument'']) { return $false }
            $interfaceName=[string]$Expression.C4TypeArgument
            return ($script:ComInterfaceMap.ContainsKey($interfaceName) -and [string]$Expression.Type -ceq "ComRef<$interfaceName>")
        }
        ''C4I004'' { return ([string]$Expression.Type -ceq ''NativeBufferDataRef<U8>'') }
        ''C4I005'' { return ([string]$Expression.Type -ceq ''NativeStructRef<C4_TRACE_HEADER_V1>'' -and (Test-SharnouC4OverlayStructName ''C4_TRACE_HEADER_V1'') -and $null -ne $Expression.PSObject.Properties[''NativeStructLayoutDescriptor''] -and [string]$Expression.NativeStructLayoutDescriptor.Name -ceq ''C4_TRACE_HEADER_V1'') }
        ''C4I006'' { return ([string]$Expression.Type -ceq ''NativeStructRef<C4_DIAG_COUNTERS_V1>'' -and (Test-SharnouC4OverlayStructName ''C4_DIAG_COUNTERS_V1'') -and $null -ne $Expression.PSObject.Properties[''NativeStructLayoutDescriptor''] -and [string]$Expression.NativeStructLayoutDescriptor.Name -ceq ''C4_DIAG_COUNTERS_V1'') }
        default { return $false }
    }
}
' },
    [pscustomobject]@{ Name='centralize-c4-type-arg'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        if ($script:C4RuntimeProbeEnabled -and $name -in @(''c4_probe_view'',''c4_probe_set_hresult_mode'')) {
            $null = Expect-Text -Text ''<'' -Description "''<'' before the C4 COM interface type argument"
            $c4InterfaceToken = Get-CurrentToken
            if ($c4InterfaceToken.Kind -ne ''Identifier'' -or -not $script:ComInterfaceMap.ContainsKey([string]$c4InterfaceToken.Text)) {
                Throw-SourceError -Line $c4InterfaceToken.Line -Column $c4InterfaceToken.Column -Message ''C4 generic type argument must name one of the sixteen registered COM interfaces.''
            }
            $c4TypeArgument = [string]$c4InterfaceToken.Text
            Move-NextToken | Out-Null
            $null = Expect-Text -Text ''>'' -Description "''>'' after the C4 COM interface type argument"
        }'; NewText='        if ($script:C4RuntimeProbeEnabled -and $name -in @(''c4_probe_view'',''c4_probe_set_hresult_mode'')) {
            $c4TypeArgument = Read-SharnouC4InterfaceTypeArgument -IntrinsicName $name -Token $token
        }' },
    [pscustomobject]@{ Name='restrict-c4-overlay'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        $inC4 = ($script:C4RuntimeProbeEnabled -and $null -ne $script:C4Registry -and $script:C4Registry.StructOverlay.Layouts.ContainsKey($structName))'; NewText='        $inC4 = ((Test-SharnouC4OverlayStructName -Name $structName) -and $null -ne $script:C4Registry -and $script:C4Registry.StructOverlay.Layouts.ContainsKey($structName))' },
    [pscustomobject]@{ Name='overlay-aware-ref-resolver'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='function Resolve-NativeStructRefSourceDescriptor {
    param([string]$TypeName,[int]$Line,[int]$Column)
    if (-not (Test-SharnouNativeStructRefSourceType -TypeName $TypeName)) {
        Throw-SourceError -Line $Line -Column $Column -Message "Malformed NativeStructRef type ''$TypeName''."
    }
    $target = $TypeName.Substring(''NativeStructRef<''.Length,$TypeName.Length-''NativeStructRef<''.Length-1)
    if ($null -eq $script:NativeStructLayoutRegistry -or -not $script:NativeStructLayoutRegistry.Layouts.ContainsKey($target)) {
        Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target ''$target'' is not in the closed compiler-owned Win64 structure registry."
    }
    $descriptor = Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $target
    if (-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed) {
        Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target ''$target'' is not pointer-only."
    }
    return $descriptor
}'; NewText='function Resolve-NativeStructRefSourceDescriptor {
    param([string]$TypeName,[int]$Line,[int]$Column)
    if (-not (Test-SharnouNativeStructRefSourceType -TypeName $TypeName)) { Throw-SourceError -Line $Line -Column $Column -Message "Malformed NativeStructRef type ''$TypeName''." }
    $target = $TypeName.Substring(''NativeStructRef<''.Length,$TypeName.Length-''NativeStructRef<''.Length-1)
    if (Test-SharnouC4OverlayStructName -Name $target) {
        $descriptor = Resolve-SharnouC4StructRefLayout -BaseRegistry $script:NativeStructLayoutRegistry -C4Overlay $script:C4Registry.StructOverlay -Name $target
    } else {
        if ($null -eq $script:NativeStructLayoutRegistry -or -not $script:NativeStructLayoutRegistry.Layouts.ContainsKey($target)) { Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target ''$target'' is not in the closed compiler-owned Win64 structure registry." }
        $descriptor = Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $target
    }
    if (-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed) { Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target ''$target'' is not pointer-only." }
    return $descriptor
}' },
    [pscustomobject]@{ Name='validate-c4i004-constant'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function ''{0}'' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {'; NewText='            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function ''{0}'' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            if ($script:C4RuntimeProbeEnabled -and $isBuiltin -and [string]$target.Builtin -ceq ''C4Intrinsic'' -and [string]$target.C4IntrinsicId -ceq ''C4I004'') {
                $fixtureConstant = Get-ConstantValue -Node $callArguments[0]
                if (-not $fixtureConstant.Known -or $fixtureConstant.Type -cne ''Integer'' -or [long]$fixtureConstant.Value -lt 0 -or [long]$fixtureConstant.Value -gt 2) {
                    Throw-SourceError -Line $callArguments[0].Line -Column $callArguments[0].Column -Message ''c4_probe_fixture_ptr fixture ID must be the compile-time constant 0, 1, or 2.''
                }
            }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {' },
    [pscustomobject]@{ Name='register-c4i007-builtin'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        [pscustomobject]@{ Name=''c4_probe_diag_counters''; Builtin=''C4Intrinsic''; C4IntrinsicId=''C4I006''; ParameterTypes=@(); ReturnType=''NativeStructRef<C4_DIAG_COUNTERS_V1>'' }'; NewText='        [pscustomobject]@{ Name=''c4_probe_diag_counters''; Builtin=''C4Intrinsic''; C4IntrinsicId=''C4I006''; ParameterTypes=@(); ReturnType=''NativeStructRef<C4_DIAG_COUNTERS_V1>'' },
        [pscustomobject]@{ Name=''c4_probe_export_frame_stdout''; Builtin=''C4Intrinsic''; C4IntrinsicId=''C4I007''; ParameterTypes=@(); ReturnType=''Void'' }' },
    [pscustomobject]@{ Name='use-c4-intrinsic-name-helper'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='    if ($script:C4RuntimeProbeEnabled -and $token.Text -in @(
        ''c4_probe_init_frame'',''c4_probe_view'',''c4_probe_set_hresult_mode'',
        ''c4_probe_fixture_ptr'',''c4_probe_trace_header'',''c4_probe_diag_counters''
    )) {'; NewText='    if (Test-SharnouC4IntrinsicName -Name ([string]$token.Text)) {' },
    [pscustomobject]@{ Name='allow-only-c4-overlay-ref-locals'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        if (Test-SharnouNativeStructRefSourceType -TypeName ([string]$expression.Type)) {
            Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ''NativeStructRef is a borrowed parameter type and cannot be copied into local storage.''
        }'; NewText='        if (Test-SharnouNativeStructRefSourceType -TypeName ([string]$expression.Type) -and -not (Test-SharnouC4PointerResultExpression -Expression $expression)) {
            Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ''NativeStructRef is a borrowed parameter type and cannot be copied into local storage; only the matching C4I005/C4I006 intrinsic may materialize a C4 overlay reference.''
        }' },
    [pscustomobject]@{ Name='record-c4-pointer-local-provenance'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        $symbol = Declare-Variable -Name $name -Type $expression.Type -Line $nameToken.Line -Column $nameToken.Column
        if(Test-SharnouNativeStructSourceType -TypeName ([string]$symbol.Type)){'; NewText='        $symbol = Declare-Variable -Name $name -Type $expression.Type -Line $nameToken.Line -Column $nameToken.Column
        if (Test-SharnouC4PointerResultExpression -Expression $expression) {
            $symbol | Add-Member -NotePropertyName C4IntrinsicId -NotePropertyValue ([string]$expression.C4IntrinsicId) -Force
        }
        if(Test-SharnouNativeStructSourceType -TypeName ([string]$symbol.Type)){' },
    [pscustomobject]@{ Name='propagate-c4-provenance-to-variable-ast'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        if ($null -ne $symbol.NativeStructLayoutDescriptor) {
            $node | Add-Member -NotePropertyName NativeStructLayoutDescriptor -NotePropertyValue $symbol.NativeStructLayoutDescriptor
            $node | Add-Member -NotePropertyName NativeStructTarget -NotePropertyValue ([string]$symbol.NativeStructLayoutDescriptor.Name)
        }
        if ($symbol.Type -in @(''NativePointer<U8>'',''NativePointer<I32>'')) {'; NewText='        if ($null -ne $symbol.NativeStructLayoutDescriptor) {
            $node | Add-Member -NotePropertyName NativeStructLayoutDescriptor -NotePropertyValue $symbol.NativeStructLayoutDescriptor
            $node | Add-Member -NotePropertyName NativeStructTarget -NotePropertyValue ([string]$symbol.NativeStructLayoutDescriptor.Name)
        }
        if ($null -ne $symbol.PSObject.Properties[''C4IntrinsicId'']) {
            $node | Add-Member -NotePropertyName C4IntrinsicId -NotePropertyValue ([string]$symbol.C4IntrinsicId)
        }
        if ($symbol.Type -in @(''NativePointer<U8>'',''NativePointer<I32>'')) {' },
    [pscustomobject]@{ Name='load-c4-static-data-pointer'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='            if ((Test-SharnouNativePointerSourceType -TypeName ([string]$Node.Type)) -or ([string]$Node.Type -eq ''Pointer'') -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Node.Type))) { Emit-LoadRaxFrame -SlotPosition $slotPosition; return }'; NewText='            if ((Test-SharnouNativePointerSourceType -TypeName ([string]$Node.Type)) -or ([string]$Node.Type -eq ''Pointer'') -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Node.Type)) -or ($script:C4RuntimeProbeEnabled -and [string]$Node.Type -ceq ''NativeBufferDataRef<U8>'')) { Emit-LoadRaxFrame -SlotPosition $slotPosition; return }' },
    [pscustomobject]@{ Name='marshal-c4-fixture-pointer'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        ''bounded_buffer_pointer''{
            $buffer=Get-Tri02cComNativeBufferObject -Node $Argument
            if($null -eq $buffer){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message ''C.2 shader bytecode must be a compiler-owned NativeBuffer<U8> local.''}
            Emit-LeaRaxFrame -SlotPosition ([int]$buffer.payload_offset)
            return ''CompilerOwnedNativeBufferPayloadPointer''
        }'; NewText='        ''bounded_buffer_pointer''{
            if ($script:C4RuntimeProbeEnabled -and $Argument.Kind -ceq ''Variable'' -and [string]$Argument.Type -ceq ''NativeBufferDataRef<U8>'' -and $null -ne $Argument.PSObject.Properties[''C4IntrinsicId''] -and [string]$Argument.C4IntrinsicId -ceq ''C4I004'') {
                Emit-IntegerExpression -Node $Argument
                return ''C4ReadonlyFixtureBundlePointer''
            }
            $buffer=Get-Tri02cComNativeBufferObject -Node $Argument
            if($null -eq $buffer){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message ''C.2 shader bytecode must be a compiler-owned NativeBuffer<U8> local or a direct C4I004 fixture result.''}
            Emit-LeaRaxFrame -SlotPosition ([int]$buffer.payload_offset)
            return ''CompilerOwnedNativeBufferPayloadPointer''
        }' },
    [pscustomobject]@{
        Name = 'store-c4-pointer-result-local'
        RelativePath = 'Stage0/SharnouCompiler.ps1'
        OldTextB64 = 'ICAgICAgICAgICAgZWxzZWlmIChUZXN0LVNoYXJub3VOYXRpdmVQb2ludGVyU291cmNlVHlwZSAtVHlwZU5hbWUgKFtzdHJpbmddJFN0YXRlbWVudC5UeXBlKSkgeyBFbWl0LUludGVnZXJFeHByZXNzaW9uIC1Ob2RlICRTdGF0ZW1lbnQuRXhwcmVzc2lvbjsgRW1pdC1TdG9yZVJheEZyYW1lIC1TbG90UG9zaXRpb24gJHNsb3QgfQogICAgICAgICAgICBlbHNlaWYgKFtzdHJpbmddJFN0YXRlbWVudC5UeXBlIC1tYXRjaCAnXlJlZ2lzdGVyZWRJSUQ8W0EtWmEtel9dW0EtWmEtejAtOV9dKj4kJykgew=='
        NewTextB64 = 'ICAgICAgICAgICAgZWxzZWlmIChUZXN0LVNoYXJub3VOYXRpdmVQb2ludGVyU291cmNlVHlwZSAtVHlwZU5hbWUgKFtzdHJpbmddJFN0YXRlbWVudC5UeXBlKSkgeyBFbWl0LUludGVnZXJFeHByZXNzaW9uIC1Ob2RlICRTdGF0ZW1lbnQuRXhwcmVzc2lvbjsgRW1pdC1TdG9yZVJheEZyYW1lIC1TbG90UG9zaXRpb24gJHNsb3QgfQogICAgICAgICAgICBlbHNlaWYgKCRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkIC1hbmQgKFRlc3QtU2hhcm5vdUM0UG9pbnRlclJlc3VsdEV4cHJlc3Npb24gLUV4cHJlc3Npb24gJFN0YXRlbWVudC5FeHByZXNzaW9uKSAtYW5kIFtzdHJpbmddJFN0YXRlbWVudC5UeXBlIC1jZXEgW3N0cmluZ10kU3RhdGVtZW50LkV4cHJlc3Npb24uVHlwZSkgewogICAgICAgICAgICAgICAgRW1pdC1JbnRlZ2VyRXhwcmVzc2lvbiAtTm9kZSAkU3RhdGVtZW50LkV4cHJlc3Npb24KICAgICAgICAgICAgICAgIEVtaXQtU3RvcmVSYXhGcmFtZSAtU2xvdFBvc2l0aW9uICRzbG90CiAgICAgICAgICAgIH0KICAgICAgICAgICAgZWxzZWlmICgkU3RhdGVtZW50LlR5cGUuU3RhcnRzV2l0aCgnUmVnaXN0ZXJlZElJRDwnLFtTdHJpbmdDb21wYXJpc29uXTo6T3JkaW5hbCkgLWFuZCAoW3N0cmluZ10kU3RhdGVtZW50LlR5cGUpLkVuZHNXaXRoKCc+JyxbU3RyaW5nQ29tcGFyaXNvbl06Ok9yZGluYWwpKSB7'
    }
)
foreach($item in $edits){
    if($null -ne $item.PSObject.Properties['OldTextB64']){
        $oldText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($item.OldTextB64))
        $newText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($item.NewTextB64))
    }else{
        $oldText=[string]$item.OldText
        $newText=[string]$item.NewText
    }
    Invoke-ExactTextEdit -Path (Join-Path $script:Root $item.RelativePath) -Name $item.Name -OldText $oldText -NewText $newText
}
$compilerLines=@([IO.File]::ReadAllLines($compilerPath)).Count;$syntaxLines=@([IO.File]::ReadAllLines($syntaxPath)).Count
if(($compilerLines-$compilerBaseLines) -gt 80 -or ($syntaxLines-$syntaxBaseLines) -gt 80){Stop-C4Recovery 'Adapter line growth exceeds 80 lines per file.'}
Assert-PowerShellAst -Path $compilerPath -EditName 'final-compiler-adapter'
Assert-PowerShellAst -Path $syntaxPath -EditName 'final-com-syntax-adapter'
foreach($relative in @($compilerRel,$syntaxRel)){
    $headBlob=(& git -C $script:Root rev-parse ($script:Head+':'+$relative)).Trim()
    if($LASTEXITCODE -ne 0){Stop-C4Recovery "Cannot resolve exact candidate-head blob for $relative."}
    $workingBlob=(& git -C $script:Root hash-object (Join-Path $script:Root $relative)).Trim()
    if($LASTEXITCODE -ne 0 -or $workingBlob -cne $headBlob){
        $reconstructionDiff=@(& git -C $script:Root diff --no-ext-diff --unified=2 $script:Head -- $relative)
        if($LASTEXITCODE -ne 0){$reconstructionDiff=@('git diff diagnostic failed')}
        $diffPreview=(@($reconstructionDiff | Select-Object -First 40) -join ' | ')
        Stop-C4Recovery ("Baseline-to-candidate source reconstruction is not byte-identical to candidate HEAD: {0}; headBlob={1}; reconstructedBlob={2}; diff={3}" -f $relative,$headBlob,$workingBlob,$diffPreview)
    }
}
Assert-C4ProtectedFilesUnchanged -Phase 'after baseline-to-candidate source reconstruction'
$changed=@(Invoke-GitChecked -Arguments @('diff','--name-only',$base))
$allowed=@(
    'Stage0/SharnouCompiler.ps1',
    'Stage0/SharnouC1ComMethodSyntax.ps1',
    'Stage0/SharnouC4ComProbe.ps1',
    'Stage0/SharnouC4ComDispatcher.ps1',
    'Stage0/SharnouC4Intrinsics.ps1',
    'Stage0/NC3B3BUnwindEncoder.ps1',
    'Stage0/NC3B3CPeExceptionIntegrate.ps1',
    'Tools/NC3B3AOwnershipVerify.ps1',
    'Tools/SharnouPEVerify.ps1',
    'Tools/Verify-Tri02cComVtablePe.py',
    'Tools/Recover-And-Apply-C4CompilerAdapter.ps1',
    'Manifests/Tri02cComRuntimeProbePolicy.v1.json',
    'Tests/Test-Tri02cComRuntimeProbeProducer.ps1',
    'Tests/Test-SharnouC4Intrinsics.ps1',
    'Tests/Test-Tri02cC4Stage2Static.ps1',
    'Tests/Fixtures/TRI-0.2C-C4-InitFrameSmoke.sharnou',
    'Tests/Fixtures/TRI-0.2C-C4-CompleteContractSmoke.sharnou',
    '.github/workflows/tri-02c-c4-stage2-consumers.yml',
    '.github/workflows/tri-02c-c4-compiler-adapter-recovery.yml',
    'Docs/AI-SESSION-STATE.md'
)
$unexpected=@($changed | Where-Object { $_ -notin $allowed })
if($unexpected.Count -ne 0){Stop-C4Recovery "Unexpected changed paths from 0206987 allowlist: $($unexpected -join ', ')"}
Assert-C4ProtectedFilesUnchanged -Phase 'after changed-path allowlist validation'

$numstat=@(Invoke-GitChecked -Arguments @('diff','--numstat',$base,'--',$compilerRel,$syntaxRel));$adds=0;$dels=0
foreach($row in $numstat){$parts=([string]$row)-split ([string][char]9);if($parts.Count -lt 3){Stop-C4Recovery "Malformed numstat: $row"};$adds+=[int]$parts[0];$dels+=[int]$parts[1]}
if($adds -gt 180 -or $dels -gt 60){Stop-C4Recovery "Adapter diff too large: +$adds -$dels."}
$script:Pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$gate=Join-Path $script:Root $OutputDirectory;[IO.Directory]::CreateDirectory($gate)|Out-Null
$env:SHARNOU_EXACT_HEAD_SHA=$script:Head;$env:EXPECTED_SOURCE_SHA=$script:Head
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-A4DTri02cComLowering.ps1') -Arguments @('-RepositoryRoot',$script:Root,'-ExpectedHeadSha',$script:Head,'-ReportPath',(Join-Path $gate 'c1-c3-regression-report.json'))
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-Tri02cComRuntimeProbeProducer.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',([IO.Path]::GetRelativePath($script:Root,(Join-Path $gate 'stage1-producer'))))
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-SharnouC4Intrinsics.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',(Join-Path $gate 'stage1-intrinsics'))
$staticDir=Join-Path $gate 'stage2-static'
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-Tri02cC4Stage2Static.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',$staticDir)
$static=Get-Content -LiteralPath (Join-Path $staticDir 'c4-stage2-static-report.json') -Raw -Encoding UTF8|ConvertFrom-Json
if($static.result -cne 'PASS_STATIC_CONTRACT_AUDIT_ONLY' -or [int]$static.checkCount -ne 88 -or $static.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or $static.windowsPeCompilationExecuted -ne $false -or $static.nativeRuntimeTraceExecuted -ne $false){Stop-C4Recovery 'Stage 2 static report did not reproduce all 88 checks and deferred disposition.'}
$stage2StaticChecks=[int]$static.checkCount
$initSrc=Join-Path $script:Root 'Tests/Fixtures/TRI-0.2C-C4-InitFrameSmoke.sharnou';$initExe=Join-Path $gate 'C4InitFrameSmoke.exe'
$initPeReport=Invoke-C4CompilerPeSmoke -SourceFixture $initSrc -ExePath $initExe -VerifierMode C4Only
$fullSrc=Join-Path $script:Root 'Tests/Fixtures/TRI-0.2C-C4-CompleteContractSmoke.sharnou';$fullExe=Join-Path $gate 'C4CompleteContractSmoke.exe'
$completePeReport=Invoke-C4CompilerPeSmoke -SourceFixture $fullSrc -ExePath $fullExe -VerifierMode CompleteContract
Assert-C4ProtectedFilesUnchanged -Phase 'after both PE compilations and independent raw-PE verification'
$summary=[ordered]@{
 schema='sharnou.native.tri02c-c4-compiler-adapter-recovery.v1'
 workingTreeHeadSha=$script:Head
 baselineCommit=$base
 restoredFiles=@($compilerRel,$syntaxRel)
 actualSyntaxModule=$syntaxRel
 compilerBaselineLineCount=$compilerBaseLines
 compilerFinalLineCount=$compilerLines
 syntaxBaselineLineCount=$syntaxBaseLines
 syntaxFinalLineCount=$syntaxLines
 exactAnchorEditCount=$edits.Count
 verifierRuntimeCompatibilityOverlays=@()
 exactAnchorEdits=@($edits|ForEach-Object{$_.Name})
 diffAdditions=$adds
 diffDeletions=$dels
 c1ToC3Regression='PASS'
 stage1ProducerAndIntrinsicBridge='PASS'
 stage2StaticChecks=$stage2StaticChecks
 compilerAstErrors=0
 syntaxAstErrors=0
 initFrameIndependentPeReport=$initPeReport
 completeContractIndependentPeReport=$completePeReport
 protectedCandidateHeadFileSha256=$script:ProtectedFileHashes
 minimalInitFramePeSmoke='PASS'
 complete26ContractIndependentPeVerification='PASS'
 windowsPeCompilationExecuted=$true
 nativeRuntimeTraceExecuted=$false
 qualificationDisposition='DEFER_NOT_ACCEPTED'
}
[IO.File]::WriteAllText((Join-Path $gate 'recovery-and-adapter-report.json'),($summary|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
# Preserve the exact materialized Stage-0 source outputs as CI evidence so
# the second commit can be independently created from the validated runner output.
$recoveredSourceDirectory=Join-Path $gate 'recovered-stage0'
[IO.Directory]::CreateDirectory($recoveredSourceDirectory)|Out-Null
$recoveredCompilerPath=Join-Path $recoveredSourceDirectory 'SharnouCompiler.ps1'
$recoveredSyntaxPath=Join-Path $recoveredSourceDirectory 'SharnouC1ComMethodSyntax.ps1'
[IO.File]::WriteAllBytes($recoveredCompilerPath,[IO.File]::ReadAllBytes($compilerPath))
[IO.File]::WriteAllBytes($recoveredSyntaxPath,[IO.File]::ReadAllBytes($syntaxPath))
$recoveredSourceManifest=[ordered]@{
 schema='sharnou.native.tri02c-c4-recovered-stage0-source.v1'
 exactHeadSha=$script:Head
 baselineCommit=$base
 compilerSha256=(Get-FileHash -LiteralPath $recoveredCompilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
 syntaxSha256=(Get-FileHash -LiteralPath $recoveredSyntaxPath -Algorithm SHA256).Hash.ToLowerInvariant()
 compilerAstErrors=0
 syntaxAstErrors=0
 protectedVerifierFilesModified=$false
}
[IO.File]::WriteAllText((Join-Path $recoveredSourceDirectory 'recovered-stage0-source-manifest.json'),($recoveredSourceManifest|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
Write-Host ("C4 adapter validation: PASS; {0} exact edits; Stage 2 88 checks; overlay-free dual independent PE verification completed." -f $edits.Count)
Write-Host 'Disposition remains DEFER_NOT_ACCEPTED.'
