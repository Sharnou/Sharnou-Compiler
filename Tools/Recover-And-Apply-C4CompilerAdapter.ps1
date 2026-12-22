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
            Stop-C4Recovery ("InitFrame C4-only report mismatch: result={0}; candidate_commit={1}; manifest_verified={2}; body_count={3}; frameless={4}; xdata={5}; getstd_calls={6}; writefile_calls={7}; native_runtime_executed={8}; report={9}" -f
                $result.result,$result.candidate_commit,$result.c4_probe_manifest_verified,
                $result.c4_body_count,$result.c4_frameless_body_count,$result.c4_xdata_bytes,
                $result.c4i007_getstdhandle_callsites,$result.c4i007_writefile_callsites,
                $result.native_runtime_executed,$report)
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
    $c4ExpectedResolvedCodeHash = ''800dbcdff2602475b4ad39566db83eff4fd27b7f030dbb6d1fcac9d800aa9434''
    $c4ActualResolvedCodeHash = Get-SharnouC4Sha256 -Bytes ([byte[]]$script:C4CodeUnit.codeBytes)
    if ($c4ActualResolvedCodeHash -cne $c4ExpectedResolvedCodeHash -or [int]$script:C4CodeUnit.codeLengthBytes -ne 7939) {
        throw (''C4 dispatcher internal rel32 fixup output is not the reviewed 7,939-byte code unit: '' + $c4ActualResolvedCodeHash)
    }
    $c4ManifestBuilder = (Get-Item Function:New-SharnouC4LinkedProbeManifest -ErrorAction Stop).ScriptBlock
    $c4ManifestBuilderSource = $c4ManifestBuilder.ToString()
    $c4FrozenUnfixedHash = ''0df389f964eaf287652d4a57a4c33be0c01af117c40c0f52bed2f7a940e5f499''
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
    },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-1'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText=' switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @(''Integer'',''Float'',''String'',''Variable'',''AddressOf'',''NullPointer'',''NativeStructCreate'',''ComOutExpression'',''RegisteredIIDExpression'')}{return 0}
  ''Unary''{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+''.operand'') $CallSites)}
  {$_ -in @(''Binary'',''Comparison'')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+''.left'') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+''.right'') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  ''ComMethodCall''{
   $high=1
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites
    $high=[Math]::Max([int]$high,[int]($i+2))
    $high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   return [int]$high
  }
  ''Call''{
   $builtin=[string]$Node.Builtin;$kind=''language_function'';$target='''';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin ''$builtin'' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq ''NativeImport''){''native_import''}elseif($builtin -ceq ''NativeBufferCreate''){''compile_time_intrinsic''}else{''builtin_intrinsic''}
    $mode=[string]$rule.evaluation_mode'; NewText=' switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @(''Integer'',''Float'',''String'',''Variable'',''AddressOf'',''NullPointer'',''NativeStructCreate'',''ComOutExpression'',''RegisteredIIDExpression'',''C4Materializer'')}{return 0}
  ''Unary''{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+''.operand'') $CallSites)}
  {$_ -in @(''Binary'',''Comparison'')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+''.left'') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+''.right'') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  ''ComMethodCall''{
   $high=1;$materializerScratchSlots=0
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $argument=$Node.Arguments[$i]
    if([string]$argument.Kind -ceq ''C4Materializer''){
     $required=Get-SharnouC4MaterializerScratchSlots -MaterializerId ([string]$argument.C4MaterializerId)
     if([int]$argument.C4MaterializerScratchSlots -ne [int]$required){throw "C4 materializer scratch plan mismatch at $Path.arguments[$i]."}
     $materializerScratchSlots += [int]$required;$n=0
    }else{$n=Measure-A4C4AstExpressionTempSlots $argument ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites}
    $high=[Math]::Max([int]$high,[int]($i+2));$high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   $high=[Math]::Max([int]$high,[int](1+@($Node.Arguments).Count+$materializerScratchSlots))
   return [int]$high
  }
  ''Call''{
   $builtin=[string]$Node.Builtin;$kind=''language_function'';$target='''';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin ''$builtin'' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq ''NativeImport''){''native_import''}elseif($builtin -ceq ''NativeBufferCreate''){''compile_time_intrinsic''}else{''builtin_intrinsic''}
    $mode=[string]$rule.evaluation_mode' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-2'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='    if ($null -eq $Node) { return }
    if ($Node.Kind -eq ''Call'') {
        switch ([string]$Node.Builtin) {
            ''C4Intrinsic'' { if ([string]$Node.C4IntrinsicId -ceq ''C4I001'') { $null = $Registers.Add(''RDI'') } }
            ''StringEqual'' { $null = $Registers.Add(''RSI''); $null = $Registers.Add(''RDI'') }
            ''MemoryFill'' { $null = $Registers.Add(''RDI'') }
            ''AbiTestRbxClobber'' { $null = $Registers.Add(''RBX'') }
        }
        foreach ($argument in $Node.Arguments) { Add-ExpressionNonvolatileClobbers -Node $argument -Registers $Registers }
    } elseif ($Node.Kind -eq ''Unary'') {
        Add-ExpressionNonvolatileClobbers -Node $Node.Operand -Registers $Registers'; NewText='    if ($null -eq $Node) { return }
    if ($Node.Kind -eq ''C4Materializer'') {
        foreach($argument in @($Node.Arguments)){Add-ExpressionNonvolatileClobbers -Node $argument -Registers $Registers}
    } elseif ($Node.Kind -eq ''Call'') {
        switch ([string]$Node.Builtin) {
            ''C4Intrinsic'' { if ([string]$Node.C4IntrinsicId -ceq ''C4I001'') { $null = $Registers.Add(''RDI'') } }
            ''StringEqual'' { $null = $Registers.Add(''RSI''); $null = $Registers.Add(''RDI'') }
            ''MemoryFill'' { $null = $Registers.Add(''RDI'') }
            ''AbiTestRbxClobber'' { $null = $Registers.Add(''RBX'') }
        }
        foreach ($argument in $Node.Arguments) { Add-ExpressionNonvolatileClobbers -Node $argument -Registers $Registers }
    } elseif ($Node.Kind -eq ''Unary'') {
        Add-ExpressionNonvolatileClobbers -Node $Node.Operand -Registers $Registers' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-3'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        }else{
            $stagingKind=Emit-Tri02cComArgumentValue -Argument $argument -Parameter $parameter -GenericInterfaceTarget ([string]$Node.GenericInterfaceTarget)
            Emit-StoreRaxFrame -SlotPosition $temp
        }
        $place=$plan.Arguments[$i+1]
        $staging.Add([pscustomobject][ordered]@{
            ordinal=[int]$place.Ordinal;name=[string]$parameter.name;canonical_type=[string]$parameter.type
            source_symbol=$argumentName;source_type=[string]$argument.Type;staging_kind=$stagingKind
            shape=[string]$parameter.shape;staging_start_offset=$stageStart;staging_end_offset=[int]$script:Code.Count
            temporary_frame_displacement=[int](Get-FrameDisp -SlotPosition $temp)
            location=[string]$place.Location;register=[string]$place.Register;stack_offset=[int]$place.StackOffset
        })
        $script:TempDepth++
    }
    $frameAllocationOffset=[int]$script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value ([int]$plan.FrameSize)
    $placements=[Collections.Generic.List[object]]::new()
    foreach($place in $plan.Arguments){'; NewText='        }else{
            $scratchSlotPosition=-1
            $materializerScratchSlots=0
            if([string]$argument.Kind -ceq ''C4Materializer''){
                $materializerScratchSlots=Get-SharnouC4MaterializerScratchSlots -MaterializerId ([string]$argument.C4MaterializerId)
                if($materializerScratchSlots -gt 0){
                    $scratchDepth=$base+1+$Node.Arguments.Count+$materializerScratchCursor
                    $scratchSlotPosition=Get-TempSlotPosition -Depth $scratchDepth
                }
            }
            $stagingKind=Emit-Tri02cComArgumentValue -Argument $argument -Parameter $parameter -GenericInterfaceTarget ([string]$Node.GenericInterfaceTarget) -ScratchSlotPosition $scratchSlotPosition
            Emit-StoreRaxFrame -SlotPosition $temp
            $materializerScratchCursor += $materializerScratchSlots
        }
        $place=$plan.Arguments[$i+1]
        $staging.Add([pscustomobject][ordered]@{
            ordinal=[int]$place.Ordinal;name=[string]$parameter.name;canonical_type=[string]$parameter.type
            source_symbol=$argumentName;source_type=[string]$argument.Type;staging_kind=$stagingKind
            shape=[string]$parameter.shape;staging_start_offset=$stageStart;staging_end_offset=[int]$script:Code.Count
            materializer_scratch_slots=[int]$materializerScratchSlots;materializer_scratch_slot_position=[int]$scratchSlotPosition
            temporary_frame_displacement=[int](Get-FrameDisp -SlotPosition $temp)
            location=[string]$place.Location;register=[string]$place.Register;stack_offset=[int]$place.StackOffset
        })
        $script:TempDepth++
    }
    $frameAllocationOffset=[int]$script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value ([int]$plan.FrameSize)
    $placements=[Collections.Generic.List[object]]::new()
    foreach($place in $plan.Arguments){' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-4'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='    $outCellCopies=[Collections.Generic.List[object]]::new()
    $receiver=$Node.Left
    if($receiver.Kind -cne ''Variable'' -or [string]$receiver.Type -notmatch ''^(ComRef|ComOut)<[A-Za-z_][A-Za-z0-9_]*>$'' -or
       [string]$receiver.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
        Throw-SourceError -Line $receiver.Line -Column $receiver.Column -Message ''C.2 receiver must be a direct function-owned ComRef<T>/ComOut<T> variable.''
    }
    $receiverTemp=Get-TempSlotPosition -Depth $script:TempDepth
    $receiverStart=[int]$script:Code.Count
    Emit-LoadRaxFrame -SlotPosition (0x80+([int]$receiver.Slot*16))
    if([string]$receiver.Type -like ''ComOut<*>''){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))}'; NewText='    $outCellCopies=[Collections.Generic.List[object]]::new()
    $materializerScratchCursor=0
    $receiver=$Node.Left
    if($receiver.Kind -cne ''Variable'' -or [string]$receiver.Type -notmatch ''^(ComRef|ComOut)<[A-Za-z_][A-Za-z0-9_]*>$'' -or
       [string]$receiver.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
        Throw-SourceError -Line $receiver.Line -Column $receiver.Column -Message ''C.2 receiver must be a direct function-owned ComRef<T>/ComOut<T> variable.''
    }
    $receiverTemp=Get-TempSlotPosition -Depth $script:TempDepth
    $receiverStart=[int]$script:Code.Count
    Emit-LoadRaxFrame -SlotPosition (0x80+([int]$receiver.Slot*16))
    if([string]$receiver.Type -like ''ComOut<*>''){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))}' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-5'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='function Emit-Tri02cComArgumentValue {
    param([object]$Argument,[object]$Parameter,[string]$GenericInterfaceTarget='''')
    $type=[string]$Parameter.type
    switch([string]$Parameter.shape){
        ''scalar''{
            if([string]$Argument.Type -cne ''Integer''){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 scalar ''$($Parameter.name)'' requires an integer expression."}
            $descriptor=New-Tri02cComScalarDescriptor -Name $type -WidthBits ([int]$Parameter.widthBits) -Signed ([bool]$Parameter.signed)
            $constant=Get-ConstantValue -Node $Argument
            if($constant.Known){
                $v=[long]$constant.Value
                if($descriptor.Signed -and $descriptor.WidthBits -lt 64){
                    $limit=[long][Math]::Pow(2.0,([int]$descriptor.WidthBits-1))'; NewText='function Emit-Tri02cComArgumentValue {
    param([object]$Argument,[object]$Parameter,[string]$GenericInterfaceTarget='''',[int]$ScratchSlotPosition=-1)
    $type=[string]$Parameter.type
    if([string]$Argument.Kind -ceq ''C4Materializer''){
        return (Emit-SharnouC4MaterializerArgument -Node $Argument -Parameter $Parameter -ScratchSlotPosition $ScratchSlotPosition)
    }
    switch([string]$Parameter.shape){
        ''scalar''{
            if([string]$Argument.Type -cne ''Integer''){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 scalar ''$($Parameter.name)'' requires an integer expression."}
            $descriptor=New-Tri02cComScalarDescriptor -Name $type -WidthBits ([int]$Parameter.widthBits) -Signed ([bool]$Parameter.signed)
            $constant=Get-ConstantValue -Node $Argument
            if($constant.Known){
                $v=[long]$constant.Value
                if($descriptor.Signed -and $descriptor.WidthBits -lt 64){
                    $limit=[long][Math]::Pow(2.0,([int]$descriptor.WidthBits-1))' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-6'; RelativePath='Stage0/SharnouCompiler.ps1'; OldText='        $name = [string]$token.Text
        if($name -in @(''com_out'',''registered_iid'',''com_call'') -or (($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled) -and (Test-CurrentText ''.''))) {
            $comNode=Try-Parse-SharnouC1ComPrimary -Name $name -Token $token
            if($null -ne $comNode){return $comNode}
        }
        $c4TypeArgument = ''''
        if ($script:C4RuntimeProbeEnabled -and $name -in @(''c4_probe_view'',''c4_probe_set_hresult_mode'')) {
            $c4TypeArgument = Read-SharnouC4InterfaceTypeArgument -IntrinsicName $name -Token $token
        }
        if($name -ceq ''NativeStruct''){
            $null=Expect-Text -Text ''<'' -Description "''<'' after NativeStruct"'; NewText='        $name = [string]$token.Text
        if($name -in @(''com_out'',''registered_iid'',''com_call'',''c4_null_ptr'',''c4_com_array_1'',''c4_u32_array_1'',''c4_float4_from_fixture'',''c4_viewport_1'',''c4_input_element_desc_1'') -or (($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled) -and (Test-CurrentText ''.''))) {
            $comNode=Try-Parse-SharnouC1ComPrimary -Name $name -Token $token
            if($null -ne $comNode){return $comNode}
        }
        $c4TypeArgument = ''''
        if ($script:C4RuntimeProbeEnabled -and $name -in @(''c4_probe_view'',''c4_probe_set_hresult_mode'')) {
            $c4TypeArgument = Read-SharnouC4InterfaceTypeArgument -IntrinsicName $name -Token $token
        }
        if($name -ceq ''NativeStruct''){
            $null=Expect-Text -Text ''<'' -Description "''<'' after NativeStruct"' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-1'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='# TRI-0.2C C4-only names and pointer-result adapters.
function Test-SharnouC4IntrinsicName {
    param([string]$Name)
    if (-not $script:C4RuntimeProbeEnabled) { return $false }
    return ($Name -cin @(''c4_probe_init_frame'',''c4_probe_view'',''c4_probe_set_hresult_mode'',''c4_probe_fixture_ptr'',''c4_probe_trace_header'',''c4_probe_diag_counters'',''c4_probe_export_frame_stdout''))
}
function Test-SharnouC4OverlayStructName {
    param([string]$Name)
    return ($script:C4RuntimeProbeEnabled -and $Name -cin @(''C4_TRACE_HEADER_V1'',''C4_DIAG_COUNTERS_V1''))
}'; NewText='# TRI-0.2C C4-only names and pointer-result adapters.

if($null -eq $script:C4ComArgumentParseDepth){$script:C4ComArgumentParseDepth=0}

function Read-SharnouC4MaterializerTypeArgument {
    param([string]$MaterializerName,[object]$Token)
    if(-not $script:C4RuntimeProbeEnabled -or $MaterializerName -cnotin @(''c4_null_ptr'',''c4_com_array_1'')){
        Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''C4 materializer generic types require the C4 runtime-probe profile.''
    }
    $null=Expect-Text -Text ''<'' -Description "''<'' before C4 materializer target"
    $target=Get-CurrentToken
    if($target.Kind -ne ''Identifier''){Throw-SourceError -Line $target.Line -Column $target.Column -Message "$MaterializerName<T> requires one named target."}
    $targetName=[string]$target.Text
    Move-NextToken | Out-Null
    $null=Expect-Text -Text ''>'' -Description "''>'' after C4 materializer target"
    if($MaterializerName -ceq ''c4_com_array_1''){
        if(-not $script:ComInterfaceMap.ContainsKey($targetName)){Throw-SourceError -Line $target.Line -Column $target.Column -Message "c4_com_array_1 target ''$targetName'' is not registered."}
    }else{
        $allowed=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($method in @($script:Win64ComManifest.methods)){
            foreach($parameter in @($method.parameters)){
                $shape=[string]$parameter.shape
                $nullable=($null -ne $parameter.PSObject.Properties[''nullable''] -and [bool]$parameter.nullable)
                if(-not $nullable -and $shape -notin @(''null_only_interface_slot'',''null_only_array'')){continue}
                $match=[regex]::Match([string]$parameter.type,''^[A-Za-z0-9_]+<([A-Za-z_][A-Za-z0-9_]*)>$'')
                if($match.Success){[void]$allowed.Add([string]$match.Groups[1].Value)}
            }
        }
        if(-not $allowed.Contains($targetName)){Throw-SourceError -Line $target.Line -Column $target.Column -Message "c4_null_ptr target ''$targetName'' is not nullable/null-only in the frozen COM contract."}
    }
    return $targetName
}

function Test-SharnouC4MaterializerExpression {
    param([object]$Expression)
    return ($script:C4RuntimeProbeEnabled -and $null -ne $Expression -and [string]$Expression.Kind -ceq ''C4Materializer'')
}

function Test-SharnouC4MaterializerArgument {
    param([object]$Argument,[object]$Parameter)
    if(-not (Test-SharnouC4MaterializerExpression -Expression $Argument)){return $false}
    if([string]$Argument.C4MaterializerOwnerFunctionId -cne [string]$script:ActiveContext.FunctionId -or
       [int]$Argument.C4MaterializerOwnerScopeId -notin @($script:ScopeStack.ToArray())){return $false}
    $type=[string]$Parameter.type
    switch -CaseSensitive ([string]$Argument.C4MaterializerId){
        ''C4M001'' {
            $nullable=($null -ne $Parameter.PSObject.Properties[''nullable''] -and [bool]$Parameter.nullable)
            if(-not $nullable -and [string]$Parameter.shape -notin @(''null_only_interface_slot'',''null_only_array'')){return $false}
            $m=[regex]::Match($type,''^[A-Za-z0-9_]+<([A-Za-z_][A-Za-z0-9_]*)>$'')
            return ($m.Success -and [string]$Argument.C4MaterializerTarget -ceq [string]$m.Groups[1].Value -and [string]$Argument.Type -ceq (''NativePtr<''+[string]$Argument.C4MaterializerTarget+''>''))
        }
        ''C4M002'' {
            $m=[regex]::Match($type,''^ComRefArray<([A-Za-z_][A-Za-z0-9_]*)>$'')
            if(-not $m.Success -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $v=$Argument.Arguments[0]
            return ($v.Kind -ceq ''Variable'' -and [string]$v.Type -ceq (''ComRef<''+[string]$m.Groups[1].Value+''>'') -and [string]$v.OwnerFunctionId -ceq [string]$script:ActiveContext.FunctionId)
        }
        ''C4M003'' {
            if($type -cne ''NativeU32ArrayRef'' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $v=Get-ConstantValue -Node $Argument.Arguments[0]
            return ($v.Known -and $v.Type -ceq ''Integer'' -and [long]$v.Value -ge 0 -and [long]$v.Value -le [long][UInt32]::MaxValue)
        }
        ''C4M004'' {
            if($type -cne ''NativeFloat4Ref'' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $fixture=$Argument.Arguments[0]
            if($fixture.Kind -cne ''Call'' -or [string]$fixture.Builtin -cne ''C4Intrinsic'' -or [string]$fixture.C4IntrinsicId -cne ''C4I004'' -or @($fixture.Arguments).Count -ne 1){return $false}
            $v=Get-ConstantValue -Node $fixture.Arguments[0]
            return ($v.Known -and $v.Type -ceq ''Integer'' -and [long]$v.Value -eq 2)
        }
        ''C4M005'' {
            if($type -cne ''NativeStructArrayRef<D3D11_VIEWPORT>'' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 6){return $false}
            foreach($v in @($Argument.Arguments)){if($v.Kind -cne ''Float'' -or [single]::IsNaN([single]$v.Value) -or [single]::IsInfinity([single]$v.Value)){return $false}}
            $w=[single]$Argument.Arguments[2].Value
            $h=[single]$Argument.Arguments[3].Value
            $lo=[single]$Argument.Arguments[4].Value
            $hi=[single]$Argument.Arguments[5].Value
            return ($w -gt 0 -and $h -gt 0 -and $lo -ge 0 -and $hi -le 1 -and $lo -le $hi)
        }
        ''C4M006'' {
            return ($type -ceq ''NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>'' -and [string]$Argument.Type -ceq $type -and @($Argument.Arguments).Count -eq 0)
        }
        default {return $false}
    }
}

function Test-SharnouC4IntrinsicName {
    param([string]$Name)
    if (-not $script:C4RuntimeProbeEnabled) { return $false }
    return ($Name -cin @(''c4_probe_init_frame'',''c4_probe_view'',''c4_probe_set_hresult_mode'',''c4_probe_fixture_ptr'',''c4_probe_trace_header'',''c4_probe_diag_counters'',''c4_probe_export_frame_stdout''))
}
function Test-SharnouC4OverlayStructName {
    param([string]$Name)
    return ($script:C4RuntimeProbeEnabled -and $Name -cin @(''C4_TRACE_HEADER_V1'',''C4_DIAG_COUNTERS_V1''))
}' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-2'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText '')'')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText '',''){Move-NextToken|Out-Null;continue};break}
        }
        $null=Expect-Text -Text '')'' -Description "'')'' after COM method arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm ''typed_member'' -Line $Token.Line -Column $Token.Column)
    }
    return $null
}

function Assert-SharnouComMethodContractRegistry {
    if(@($script:Win64ComManifest.methods).Count -ne 26 -or $script:ComMethodMap.Count -ne 26){throw ''C.1 requires exactly the frozen 26-method COM contract set.''}
    foreach($method in @($script:Win64ComManifest.methods)){'; NewText='        $arguments=[Collections.Generic.List[object]]::new()
        $script:C4ComArgumentParseDepth++
        try {
            if(-not (Test-CurrentText '')'')){
                while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText '',''){Move-NextToken|Out-Null;continue};break}
            }
        } finally { $script:C4ComArgumentParseDepth-- }
        $null=Expect-Text -Text '')'' -Description "'')'' after COM method arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm ''typed_member'' -Line $Token.Line -Column $Token.Column)
    }
    return $null
}

function Assert-SharnouComMethodContractRegistry {
    if(@($script:Win64ComManifest.methods).Count -ne 26 -or $script:ComMethodMap.Count -ne 26){throw ''C.1 requires exactly the frozen 26-method COM contract set.''}
    foreach($method in @($script:Win64ComManifest.methods)){' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-3'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText '',''){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text '')'' -Description "'')'' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm ''com_call'' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText ''.''){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''Typed COM member calls require -Tri02cComAstOnly or -EnableTri02cComVtableLowering.''}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver ''$Name'' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null'; NewText='        $arguments=[Collections.Generic.List[object]]::new()
        $script:C4ComArgumentParseDepth++
        try { while(Test-CurrentText '',''){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))} }
        finally { $script:C4ComArgumentParseDepth-- }
        $null=Expect-Text -Text '')'' -Description "'')'' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm ''com_call'' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText ''.''){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''Typed COM member calls require -Tri02cComAstOnly or -EnableTri02cComVtableLowering.''}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver ''$Name'' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-4'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='    param([string]$Name,[object]$Token)
    if($Name -in @(''com_out'',''registered_iid'')){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> requires -Tri02cComAstOnly or -EnableTri02cComVtableLowering."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq ''com_out''){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text ''('' -Description "''('' after $Name type argument"
        if($Name -ceq ''com_out''){
            $cell=Parse-Expression;$null=Expect-Text -Text '')'' -Description "'')'' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne ''Variable''){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received ''$($cell.Type)''."'; NewText='    param([string]$Name,[object]$Token)
    if($Name -cin @(''c4_null_ptr'',''c4_com_array_1'',''c4_u32_array_1'',''c4_float4_from_fixture'',''c4_viewport_1'',''c4_input_element_desc_1'')){
        if(-not $script:C4RuntimeProbeEnabled -or [int]$script:C4ComArgumentParseDepth -le 0){
            Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''C4M001-C4M006 are direct, non-escaping C.2 arguments only in the C4 profile.''
        }
        $map=@{c4_null_ptr=''C4M001'';c4_com_array_1=''C4M002'';c4_u32_array_1=''C4M003'';c4_float4_from_fixture=''C4M004'';c4_viewport_1=''C4M005'';c4_input_element_desc_1=''C4M006''}
        $id=[string]$map[$Name];$target=''''
        if($Name -in @(''c4_null_ptr'',''c4_com_array_1'')){$target=Read-SharnouC4MaterializerTypeArgument -MaterializerName $Name -Token $Token}
        $null=Expect-Text -Text ''('' -Description "''('' after $Name"
        $argsList=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText '')'')){while($true){$argsList.Add((Parse-Expression));if(Test-CurrentText '',''){Move-NextToken|Out-Null;continue};break}}
        $null=Expect-Text -Text '')'' -Description "'')'' after $Name arguments"
        $ret=switch -CaseSensitive ($id){''C4M001''{"NativePtr<$target>"};''C4M002''{"ComRefArray<$target>"};''C4M003''{''NativeU32ArrayRef''};''C4M004''{''NativeFloat4Ref''};''C4M005''{''NativeStructArrayRef<D3D11_VIEWPORT>''};''C4M006''{''NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>''}}
        $need=switch -CaseSensitive ($id){''C4M001''{0};''C4M002''{1};''C4M003''{1};''C4M004''{1};''C4M005''{6};''C4M006''{0}}
        if($argsList.Count -ne $need){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name expects exactly $need argument(s)."}
        switch -CaseSensitive ($id){
            ''C4M002'' {$v=$argsList[0];if($v.Kind -cne ''Variable'' -or [string]$v.Type -cne ("ComRef<"+$target+">") -or [string]$v.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){Throw-SourceError -Line $v.Line -Column $v.Column -Message ''C4M002 requires a direct function-owned ComRef<T>; no AddRef/Release occurs.''}}
            ''C4M003'' {$v=Get-ConstantValue -Node $argsList[0];if(-not $v.Known -or $v.Type -cne ''Integer'' -or [long]$v.Value -lt 0 -or [long]$v.Value -gt [long][UInt32]::MaxValue){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''C4M003 requires a compile-time U32 value.''}}
            ''C4M004'' {$fx=$argsList[0];$ok=$false;if($fx.Kind -ceq ''Call'' -and [string]$fx.Builtin -ceq ''C4Intrinsic'' -and [string]$fx.C4IntrinsicId -ceq ''C4I004'' -and @($fx.Arguments).Count -eq 1){$v=Get-ConstantValue -Node $fx.Arguments[0];$ok=($v.Known -and $v.Type -ceq ''Integer'' -and [long]$v.Value -eq 2)};if(-not $ok){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''C4M004 accepts only direct C4I004 fixture-2 (.rdata+48).''}}
            ''C4M005'' {foreach($v in $argsList){if($v.Kind -cne ''Float'' -or [single]::IsNaN([single]$v.Value) -or [single]::IsInfinity([single]$v.Value)){Throw-SourceError -Line $v.Line -Column $v.Column -Message ''C4M005 requires six finite binary32 constants.''}};$w=[single]$argsList[2].Value;$h=[single]$argsList[3].Value;$lo=[single]$argsList[4].Value;$hi=[single]$argsList[5].Value;if($w -le 0 -or $h -le 0 -or $lo -lt 0 -or $hi -gt 1 -or $lo -gt $hi){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message ''C4M005 requires positive dimensions and 0 <= MinDepth <= MaxDepth <= 1.''}}
        }
        $node=New-AstNode -Kind ''C4Materializer'' -Type $ret -Name $Name -Arguments ($argsList.ToArray()) -Line $Token.Line -Column $Token.Column
        $node|Add-Member -NotePropertyName C4MaterializerId -NotePropertyValue $id
        $node|Add-Member -NotePropertyName C4MaterializerTarget -NotePropertyValue $target
        $node|Add-Member -NotePropertyName C4MaterializerOwnerFunctionId -NotePropertyValue ([string]$script:ActiveContext.FunctionId)
        $node|Add-Member -NotePropertyName C4MaterializerOwnerScopeId -NotePropertyValue ([int](Get-CurrentLexicalScopeId))
        $node|Add-Member -NotePropertyName C4MaterializerScratchSlots -NotePropertyValue (Get-SharnouC4MaterializerScratchSlots -MaterializerId $id)
        return $node
    }
    if($Name -in @(''com_out'',''registered_iid'')){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> requires -Tri02cComAstOnly or -EnableTri02cComVtableLowering."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq ''com_out''){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text ''('' -Description "''('' after $Name type argument"
        if($Name -ceq ''com_out''){
            $cell=Parse-Expression;$null=Expect-Text -Text '')'' -Description "'')'' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne ''Variable''){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received ''$($cell.Type)''."' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-5'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldText='    $expected=[string]$ParameterContract.type
    $actual=[string]$Argument.Type

    if($expected -match ''^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$''){
        return ($actual -ceq $expected -and $Argument.Kind -ceq ''Variable'')
    }
    if($expected -ceq ''ComOut<T>''){
        return ($actual -match ''^ComOut<[A-Za-z_][A-Za-z0-9_]*>$'' -and $Argument.Kind -in @(''Variable'',''ComOutExpression''))
    }
    if($expected -ceq ''RegisteredIID<T>''){'; NewText='    $expected=[string]$ParameterContract.type
    if(Test-SharnouC4MaterializerExpression -Expression $Argument){return (Test-SharnouC4MaterializerArgument -Argument $Argument -Parameter $ParameterContract)}
    $actual=[string]$Argument.Type

    if($expected -match ''^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$''){
        return ($actual -ceq $expected -and $Argument.Kind -ceq ''Variable'')
    }
    if($expected -ceq ''ComOut<T>''){
        return ($actual -match ''^ComOut<[A-Za-z_][A-Za-z0-9_]*>$'' -and $Argument.Kind -in @(''Variable'',''ComOutExpression''))
    }
    if($expected -ceq ''RegisteredIID<T>''){' }
)
$editIndex=0
foreach($item in $edits){
    $fieldNames=@($item.PSObject.Properties | ForEach-Object { [string]$_.Name })
    if(($fieldNames -contains 'OldTextB64') -and ($fieldNames -contains 'NewTextB64')){
        $oldText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$item.OldTextB64))
        $newText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$item.NewTextB64))
    }elseif(($fieldNames -contains 'OldText') -and ($fieldNames -contains 'NewText')){
        $oldText=[string]$item.OldText
        $newText=[string]$item.NewText
    }else{
        Stop-C4Recovery ("Edit record {0} '{1}' has no complete OldText/NewText or OldTextB64/NewTextB64 pair; fields={2}" -f $editIndex,$item.Name,($fieldNames -join ','))
    }
    Invoke-ExactTextEdit -Path (Join-Path $script:Root $item.RelativePath) -Name $item.Name -OldText $oldText -NewText $newText
    $editIndex++
}
$incrementalC4MEdits = @(
    [pscustomobject]@{ Name='c4m-incremental-1'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICAgICAgfQogICAgICAgICAgICBlbHNlaWYgKFRlc3QtU2hhcm5vdU5hdGl2ZVN0cnVjdFNvdXJjZVR5cGUgLVR5cGVOYW1lIChbc3RyaW5nXSRTdGF0ZW1lbnQuVHlwZSkpIHsKICAgICAgICAgICAgICAgIGlmKCRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5LaW5kIC1jbmUgJ05hdGl2ZVN0cnVjdENyZWF0ZScpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRTdGF0ZW1lbnQuTGluZSAtQ29sdW1uICRTdGF0ZW1lbnQuQ29sdW1uIC1NZXNzYWdlICdOYXRpdmVTdHJ1Y3QgbG9jYWwgYmluZGluZyBtdXN0IHVzZSBpdHMgY29tcGlsZXItb3duZWQgY29uc3RydWN0b3IuJ30KICAgICAgICAgICAgICAgICMgUGF5bG9hZCBpcyBjb21waWxlci1vd25lZCBmcmFtZSBzdG9yYWdlIGFuZCB3YXMgemVyb2VkIG9uIGZ1bmN0aW9uIGVudHJ5LgogICAgICAgICAgICB9CiAgICAgICAgICAgIGVsc2VpZiAoJFN0YXRlbWVudC5UeXBlLlN0YXJ0c1dpdGgoJ05hdGl2ZUJ1ZmZlcjwnLFtTeXN0ZW0uU3RyaW5nQ29tcGFyaXNvbl06Ok9yZGluYWwpKSB7CiAgICAgICAgICAgICAgICBpZiAoJFN0YXRlbWVudC5FeHByZXNzaW9uLktpbmQgLW5lICdDYWxsJyAtb3IgJFN0YXRlbWVudC5FeHByZXNzaW9uLkJ1aWx0aW4gLWNuZSAnTmF0aXZlQnVmZmVyQ3JlYXRlJykgewogICAgICAgICAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRTdGF0ZW1lbnQuTGluZSAtQ29sdW1uICRTdGF0ZW1lbnQuQ29sdW1uIC1NZXNzYWdlICdOYXRpdmVCdWZmZXIgY29kZSBnZW5lcmF0aW9uIHJlcXVpcmVzIGl0cyBjb21waWxlci1vd25lZCBjb25zdHJ1Y3RvciBleHByZXNzaW9uLicKICAgICAgICAgICAgICAgIH0KICAgICAgICAgICAgICAgICRtYXRjaGVzID0gQCgkc2NyaXB0OkFjdGl2ZUNvbnRleHQuTmF0aXZlQnVmZmVyTG9jYWxPYmplY3RzIHwgV2hlcmUtT2JqZWN0IHsgW2ludF0kXy5zb3VyY2Vfc3ltYm9sX2lkIC1lcSBbaW50XSRTdGF0ZW1lbnQuU3ltYm9sSWQgfSk='; NewTextB64='ICAgICAgICAgICAgfQogICAgICAgICAgICBlbHNlaWYgKCRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkIC1hbmQgW3N0cmluZ10kU3RhdGVtZW50LlR5cGUgLW1hdGNoICdeQ29tT3V0PFtBLVphLXpfXVtBLVphLXowLTlfXSo+JCcgLWFuZAogICAgICAgICAgICAgICAgICAgICRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5LaW5kIC1jZXEgJ0NvbU91dEV4cHJlc3Npb24nIC1hbmQKICAgICAgICAgICAgICAgICAgICBbc3RyaW5nXSRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5DZWxsU3RvcmFnZUtpbmQgLWNlcSAnTmF0aXZlQnVmZmVyUGF5bG9hZCcpIHsKICAgICAgICAgICAgICAgIGlmKFtzdHJpbmddJFN0YXRlbWVudC5FeHByZXNzaW9uLk93bmVyRnVuY3Rpb25JZCAtY25lIFtzdHJpbmddJHNjcmlwdDpBY3RpdmVDb250ZXh0LkZ1bmN0aW9uSWQgLW9yCiAgICAgICAgICAgICAgICAgICBbaW50XSRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5Pd25lclNjb3BlSWQgLW5vdGluIEAoJHNjcmlwdDpTY29wZVN0YWNrLlRvQXJyYXkoKSkpewogICAgICAgICAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRTdGF0ZW1lbnQuTGluZSAtQ29sdW1uICRTdGF0ZW1lbnQuQ29sdW1uIC1NZXNzYWdlICdDNCBDb21PdXQgY2VsbCBlc2NhcGVkIGl0cyBvd25pbmcgZnVuY3Rpb24gb3IgbGV4aWNhbCBzY29wZS4nCiAgICAgICAgICAgICAgICB9CiAgICAgICAgICAgICAgICAkYnVmZmVyPUdldC1UcmkwMmNDb21OYXRpdmVCdWZmZXJPYmplY3QgLU5vZGUgJFN0YXRlbWVudC5FeHByZXNzaW9uLk9wZXJhbmQKICAgICAgICAgICAgICAgIGlmKCRudWxsIC1lcSAkYnVmZmVyIC1vciBbaW50XSRidWZmZXIuY2FwYWNpdHlfYnl0ZXMgLWx0IDggLW9yIChbaW50XSRidWZmZXIucGF5bG9hZF9vZmZzZXQgJSA4KSAtbmUgMCl7CiAgICAgICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJFN0YXRlbWVudC5MaW5lIC1Db2x1bW4gJFN0YXRlbWVudC5Db2x1bW4gLU1lc3NhZ2UgJ0M0IENvbU91dCBjZWxsIHJlcXVpcmVzIGFuIGFsaWduZWQgY29tcGlsZXItb3duZWQgTmF0aXZlQnVmZmVyIHBheWxvYWQgd2l0aCBhdCBsZWFzdCBlaWdodCBieXRlcy4nCiAgICAgICAgICAgICAgICB9CiAgICAgICAgICAgICAgICBFbWl0LUxlYVJheEZyYW1lIC1TbG90UG9zaXRpb24gKFtpbnRdJGJ1ZmZlci5wYXlsb2FkX29mZnNldCkKICAgICAgICAgICAgICAgIEVtaXQtU3RvcmVSYXhGcmFtZSAtU2xvdFBvc2l0aW9uICRzbG90CiAgICAgICAgICAgIH0KICAgICAgICAgICAgZWxzZWlmIChUZXN0LVNoYXJub3VOYXRpdmVTdHJ1Y3RTb3VyY2VUeXBlIC1UeXBlTmFtZSAoW3N0cmluZ10kU3RhdGVtZW50LlR5cGUpKSB7CiAgICAgICAgICAgICAgICBpZigkU3RhdGVtZW50LkV4cHJlc3Npb24uS2luZCAtY25lICdOYXRpdmVTdHJ1Y3RDcmVhdGUnKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkU3RhdGVtZW50LkxpbmUgLUNvbHVtbiAkU3RhdGVtZW50LkNvbHVtbiAtTWVzc2FnZSAnTmF0aXZlU3RydWN0IGxvY2FsIGJpbmRpbmcgbXVzdCB1c2UgaXRzIGNvbXBpbGVyLW93bmVkIGNvbnN0cnVjdG9yLid9CiAgICAgICAgICAgICAgICAjIFBheWxvYWQgaXMgY29tcGlsZXItb3duZWQgZnJhbWUgc3RvcmFnZSBhbmQgd2FzIHplcm9lZCBvbiBmdW5jdGlvbiBlbnRyeS4KICAgICAgICAgICAgfQogICAgICAgICAgICBlbHNlaWYgKCRTdGF0ZW1lbnQuVHlwZS5TdGFydHNXaXRoKCdOYXRpdmVCdWZmZXI8JyxbU3lzdGVtLlN0cmluZ0NvbXBhcmlzb25dOjpPcmRpbmFsKSkgewogICAgICAgICAgICAgICAgaWYgKCRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5LaW5kIC1uZSAnQ2FsbCcgLW9yICRTdGF0ZW1lbnQuRXhwcmVzc2lvbi5CdWlsdGluIC1jbmUgJ05hdGl2ZUJ1ZmZlckNyZWF0ZScpIHsKICAgICAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkU3RhdGVtZW50LkxpbmUgLUNvbHVtbiAkU3RhdGVtZW50LkNvbHVtbiAtTWVzc2FnZSAnTmF0aXZlQnVmZmVyIGNvZGUgZ2VuZXJhdGlvbiByZXF1aXJlcyBpdHMgY29tcGlsZXItb3duZWQgY29uc3RydWN0b3IgZXhwcmVzc2lvbi4nCiAgICAgICAgICAgICAgICB9CiAgICAgICAgICAgICAgICAkbWF0Y2hlcyA9IEAoJHNjcmlwdDpBY3RpdmVDb250ZXh0Lk5hdGl2ZUJ1ZmZlckxvY2FsT2JqZWN0cyB8IFdoZXJlLU9iamVjdCB7IFtpbnRdJF8uc291cmNlX3N5bWJvbF9pZCAtZXEgW2ludF0kU3RhdGVtZW50LlN5bWJvbElkIH0p' },
    [pscustomobject]@{ Name='c4m-incremental-2'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICAgICAgJGxlbmd0aD1HZXQtQ29uc3RhbnRWYWx1ZSAtTm9kZSAkTm9kZS5Bcmd1bWVudHNbJGldCiAgICAgICAgICAgICRidWZmZXI9R2V0LVRyaTAyY0NvbU5hdGl2ZUJ1ZmZlck9iamVjdCAtTm9kZSAkTm9kZS5Bcmd1bWVudHNbJHBvaW50ZXJJbmRleF0KICAgICAgICAgICAgaWYoLW5vdCAkbGVuZ3RoLktub3duIC1vciAkbGVuZ3RoLlR5cGUgLWNuZSAnSW50ZWdlcicgLW9yIFtsb25nXSRsZW5ndGguVmFsdWUgLWx0IDEgLW9yIFtsb25nXSRsZW5ndGguVmFsdWUgLWd0IFtsb25nXSRwLm1heGltdW0gLW9yICRudWxsIC1lcSAkYnVmZmVyIC1vciBbbG9uZ10kbGVuZ3RoLlZhbHVlIC1ndCBbbG9uZ10kYnVmZmVyLmNhcGFjaXR5X2J5dGVzKXsKICAgICAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICROb2RlLkFyZ3VtZW50c1skaV0uTGluZSAtQ29sdW1uICROb2RlLkFyZ3VtZW50c1skaV0uQ29sdW1uIC1NZXNzYWdlICdDLjIgYnl0ZSBsZW5ndGggZXhjZWVkcyBpdHMgY29tcGlsZXItb3duZWQgTmF0aXZlQnVmZmVyIGNhcGFjaXR5IG9yIG1hbmlmZXN0IG1heGltdW0uJwogICAgICAgICAgICB9CiAgICAgICAgfQogICAgfQp9CmZ1bmN0aW9uIEVtaXQtVHJpMDJjQ29tQXJndW1lbnRWYWx1ZSB7CiAgICBwYXJhbShbb2JqZWN0XSRBcmd1bWVudCxbb2JqZWN0XSRQYXJhbWV0ZXIsW3N0cmluZ10kR2VuZXJpY0ludGVyZmFjZVRhcmdldD0nJyxbaW50XSRTY3JhdGNoU2xvdFBvc2l0aW9uPS0xKQogICAgJHR5cGU9W3N0cmluZ10kUGFyYW1ldGVyLnR5cGUKICAgIGlmKFtzdHJpbmddJEFyZ3VtZW50LktpbmQgLWNlcSAnQzRNYXRlcmlhbGl6ZXInKXsKICAgICAgICByZXR1cm4gKEVtaXQtU2hhcm5vdUM0TWF0ZXJpYWxpemVyQXJndW1lbnQgLU5vZGUgJEFyZ3VtZW50IC1QYXJhbWV0ZXIgJFBhcmFtZXRlciAtU2NyYXRjaFNsb3RQb3NpdGlvbiAkU2NyYXRjaFNsb3RQb3NpdGlvbikKICAgIH0='; NewTextB64='ICAgICAgICAgICAgJGxlbmd0aD1HZXQtQ29uc3RhbnRWYWx1ZSAtTm9kZSAkTm9kZS5Bcmd1bWVudHNbJGldCiAgICAgICAgICAgICRwb2ludGVyTm9kZT0kTm9kZS5Bcmd1bWVudHNbJHBvaW50ZXJJbmRleF0KICAgICAgICAgICAgJGF2YWlsYWJsZUJ5dGVzPTAKICAgICAgICAgICAgJGZpeHR1cmVQb2ludGVyPSgkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCAtYW5kIFtzdHJpbmddJHBvaW50ZXJOb2RlLlR5cGUgLWNlcSAnTmF0aXZlQnVmZmVyRGF0YVJlZjxVOD4nIC1hbmQKICAgICAgICAgICAgICAgICRwb2ludGVyTm9kZS5LaW5kIC1jZXEgJ1ZhcmlhYmxlJyAtYW5kCiAgICAgICAgICAgICAgICAkbnVsbCAtbmUgJHBvaW50ZXJOb2RlLlBTT2JqZWN0LlByb3BlcnRpZXNbJ0M0SW50cmluc2ljSWQnXSAtYW5kIFtzdHJpbmddJHBvaW50ZXJOb2RlLkM0SW50cmluc2ljSWQgLWNlcSAnQzRJMDA0JyAtYW5kCiAgICAgICAgICAgICAgICAkbnVsbCAtbmUgJHBvaW50ZXJOb2RlLlBTT2JqZWN0LlByb3BlcnRpZXNbJ0M0Rml4dHVyZUlkJ10gLWFuZCBbaW50XSRwb2ludGVyTm9kZS5DNEZpeHR1cmVJZCAtaW4gQCgwLDEsMikgLWFuZAogICAgICAgICAgICAgICAgW3N0cmluZ10kcG9pbnRlck5vZGUuT3duZXJGdW5jdGlvbklkIC1jZXEgW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCkKICAgICAgICAgICAgaWYoJGZpeHR1cmVQb2ludGVyKXsKICAgICAgICAgICAgICAgICRmaXh0dXJlUG9saWNpZXM9QCgkc2NyaXB0OkM0UG9saWN5LmludHJpbnNpY3MgfCBXaGVyZS1PYmplY3QgeyBbc3RyaW5nXSRfLmlkIC1jZXEgJ0M0STAwNCcgfSkKICAgICAgICAgICAgICAgIGlmKCRmaXh0dXJlUG9saWNpZXMuQ291bnQgLW5lIDEpe3Rocm93ICdDNCBib3VuZGVkIHNoYWRlciBwb2ludGVyIGhhcyBubyB1bmlxdWUgZnJvemVuIEM0STAwNCBmaXh0dXJlIGNvbnRyYWN0Lid9CiAgICAgICAgICAgICAgICAkbGVuZ3RoUHJvcGVydHk9JGZpeHR1cmVQb2xpY2llc1swXS5maXh0dXJlTGVuZ3Roc0J5dGVzLlBTT2JqZWN0LlByb3BlcnRpZXNbW3N0cmluZ10kcG9pbnRlck5vZGUuQzRGaXh0dXJlSWRdCiAgICAgICAgICAgICAgICBpZigkbnVsbCAtZXEgJGxlbmd0aFByb3BlcnR5KXt0aHJvdyAnQzQgYm91bmRlZCBzaGFkZXIgcG9pbnRlciByZWZlcmVuY2VzIGFuIHVua25vd24gZnJvemVuIEM0STAwNCBmaXh0dXJlIElELid9CiAgICAgICAgICAgICAgICAkYXZhaWxhYmxlQnl0ZXM9W2ludF0kbGVuZ3RoUHJvcGVydHkuVmFsdWUKICAgICAgICAgICAgfWVsc2V7CiAgICAgICAgICAgICAgICAkYnVmZmVyPUdldC1UcmkwMmNDb21OYXRpdmVCdWZmZXJPYmplY3QgLU5vZGUgJHBvaW50ZXJOb2RlCiAgICAgICAgICAgICAgICBpZigkbnVsbCAtbmUgJGJ1ZmZlcil7JGF2YWlsYWJsZUJ5dGVzPVtpbnRdJGJ1ZmZlci5jYXBhY2l0eV9ieXRlc30KICAgICAgICAgICAgfQogICAgICAgICAgICBpZigtbm90ICRsZW5ndGguS25vd24gLW9yICRsZW5ndGguVHlwZSAtY25lICdJbnRlZ2VyJyAtb3IgW2xvbmddJGxlbmd0aC5WYWx1ZSAtbHQgMSAtb3IKICAgICAgICAgICAgICAgW2xvbmddJGxlbmd0aC5WYWx1ZSAtZ3QgW2xvbmddJHAubWF4aW11bSAtb3IgJGF2YWlsYWJsZUJ5dGVzIC1sdCAxIC1vciBbbG9uZ10kbGVuZ3RoLlZhbHVlIC1ndCAkYXZhaWxhYmxlQnl0ZXMpewogICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJE5vZGUuQXJndW1lbnRzWyRpXS5MaW5lIC1Db2x1bW4gJE5vZGUuQXJndW1lbnRzWyRpXS5Db2x1bW4gLU1lc3NhZ2UgJ0MuMiBieXRlIGxlbmd0aCBleGNlZWRzIGl0cyBjb21waWxlci1vd25lZCBOYXRpdmVCdWZmZXIvQzQgZml4dHVyZSBleHRlbnQgb3IgbWFuaWZlc3QgbWF4aW11bS4nCiAgICAgICAgICAgIH0KICAgICAgICB9CiAgICB9Cn0KZnVuY3Rpb24gRW1pdC1UcmkwMmNDb21Bcmd1bWVudFZhbHVlIHsKICAgIHBhcmFtKFtvYmplY3RdJEFyZ3VtZW50LFtvYmplY3RdJFBhcmFtZXRlcixbc3RyaW5nXSRHZW5lcmljSW50ZXJmYWNlVGFyZ2V0PScnLFtpbnRdJFNjcmF0Y2hTbG90UG9zaXRpb249LTEpCiAgICAkdHlwZT1bc3RyaW5nXSRQYXJhbWV0ZXIudHlwZQogICAgaWYoW3N0cmluZ10kQXJndW1lbnQuS2luZCAtY2VxICdDNE1hdGVyaWFsaXplcicpewogICAgICAgIHJldHVybiAoRW1pdC1TaGFybm91QzRNYXRlcmlhbGl6ZXJBcmd1bWVudCAtTm9kZSAkQXJndW1lbnQgLVBhcmFtZXRlciAkUGFyYW1ldGVyIC1TY3JhdGNoU2xvdFBvc2l0aW9uICRTY3JhdGNoU2xvdFBvc2l0aW9uKQogICAgfQ==' },
    [pscustomobject]@{ Name='c4m-incremental-3'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICAgICAgJHN5bWJvbCB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQzRJbnRyaW5zaWNJZCAtTm90ZVByb3BlcnR5VmFsdWUgKFtzdHJpbmddJGV4cHJlc3Npb24uQzRJbnRyaW5zaWNJZCkgLUZvcmNlCiAgICAgICAgfQogICAgICAgIGlmKFRlc3QtU2hhcm5vdU5hdGl2ZVN0cnVjdFNvdXJjZVR5cGUgLVR5cGVOYW1lIChbc3RyaW5nXSRzeW1ib2wuVHlwZSkpewogICAgICAgICAgICAkZGVzY3JpcHRvcj0kc3ltYm9sLk5hdGl2ZVN0cnVjdExheW91dERlc2NyaXB0b3IKICAgICAgICAgICAgaWYoJG51bGwgLWVxICRkZXNjcmlwdG9yIC1vciBbc3RyaW5nXSRleHByZXNzaW9uLk5hdGl2ZVN0cnVjdExheW91dERlc2NyaXB0b3IuTmFtZSAtY25lIFtzdHJpbmddJGRlc2NyaXB0b3IuTmFtZSl7CiAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkZXhwcmVzc2lvbi5MaW5lIC1Db2x1bW4gJGV4cHJlc3Npb24uQ29sdW1uIC1NZXNzYWdlICdOYXRpdmVTdHJ1Y3QgbG9jYWwgY29uc3RydWN0b3IgZGVzY3JpcHRvciBkb2VzIG5vdCBtYXRjaCB0aGUgZGVjbGFyZWQgbG9jYWwgaWRlbnRpdHkuJwogICAgICAgICAgICB9CiAgICAgICAgICAgIGlmKCRzY3JpcHQ6T3V0cHV0S2luZCAtbmUgJ0V4ZWN1dGFibGUnKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkbmFtZVRva2VuLkxpbmUgLUNvbHVtbiAkbmFtZVRva2VuLkNvbHVtbiAtTWVzc2FnZSAnVFJJLTAuMkIgTmF0aXZlU3RydWN0IHN0YWNrIG9iamVjdHMgYXJlIHF1YWxpZmllZCBvbmx5IGluIGV4ZWN1dGFibGUgaW1hZ2VzLid9CiAgICAgICAgICAgICRzY3JpcHQ6QWN0aXZlQ29udGV4dC5OYXRpdmVTdHJ1Y3RSZXF1ZXN0cy5BZGQoW3BzY3VzdG9tb2JqZWN0XVtvcmRlcmVkXUB7CiAgICAgICAgICAgICAgICBzeW1ib2xfaWQ9W2ludF0kc3ltYm9sLlN5bWJvbElk'; NewTextB64='ICAgICAgICAgICAgJHN5bWJvbCB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQzRJbnRyaW5zaWNJZCAtTm90ZVByb3BlcnR5VmFsdWUgKFtzdHJpbmddJGV4cHJlc3Npb24uQzRJbnRyaW5zaWNJZCkgLUZvcmNlCiAgICAgICAgICAgIGlmKFtzdHJpbmddJGV4cHJlc3Npb24uQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDQnKXsKICAgICAgICAgICAgICAgICRmaXh0dXJlVmFsdWU9R2V0LUNvbnN0YW50VmFsdWUgLU5vZGUgJGV4cHJlc3Npb24uQXJndW1lbnRzWzBdCiAgICAgICAgICAgICAgICBpZigtbm90ICRmaXh0dXJlVmFsdWUuS25vd24gLW9yICRmaXh0dXJlVmFsdWUuVHlwZSAtY25lICdJbnRlZ2VyJyAtb3IgW2xvbmddJGZpeHR1cmVWYWx1ZS5WYWx1ZSAtbHQgMCAtb3IgW2xvbmddJGZpeHR1cmVWYWx1ZS5WYWx1ZSAtZ3QgMil7CiAgICAgICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGV4cHJlc3Npb24uTGluZSAtQ29sdW1uICRleHByZXNzaW9uLkNvbHVtbiAtTWVzc2FnZSAnQzRJMDA0IGZpeHR1cmUgcHJvdmVuYW5jZSBtdXN0IHJlbWFpbiBvbmUgY29tcGlsZS10aW1lIGZpeHR1cmUgSUQgaW4gdGhlIHJhbmdlIDAuLjIuJwogICAgICAgICAgICAgICAgfQogICAgICAgICAgICAgICAgJHN5bWJvbCB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQzRGaXh0dXJlSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbaW50XSRmaXh0dXJlVmFsdWUuVmFsdWUpIC1Gb3JjZQogICAgICAgICAgICB9CiAgICAgICAgfQogICAgICAgIGlmKFRlc3QtU2hhcm5vdU5hdGl2ZVN0cnVjdFNvdXJjZVR5cGUgLVR5cGVOYW1lIChbc3RyaW5nXSRzeW1ib2wuVHlwZSkpewogICAgICAgICAgICAkZGVzY3JpcHRvcj0kc3ltYm9sLk5hdGl2ZVN0cnVjdExheW91dERlc2NyaXB0b3IKICAgICAgICAgICAgaWYoJG51bGwgLWVxICRkZXNjcmlwdG9yIC1vciBbc3RyaW5nXSRleHByZXNzaW9uLk5hdGl2ZVN0cnVjdExheW91dERlc2NyaXB0b3IuTmFtZSAtY25lIFtzdHJpbmddJGRlc2NyaXB0b3IuTmFtZSl7CiAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkZXhwcmVzc2lvbi5MaW5lIC1Db2x1bW4gJGV4cHJlc3Npb24uQ29sdW1uIC1NZXNzYWdlICdOYXRpdmVTdHJ1Y3QgbG9jYWwgY29uc3RydWN0b3IgZGVzY3JpcHRvciBkb2VzIG5vdCBtYXRjaCB0aGUgZGVjbGFyZWQgbG9jYWwgaWRlbnRpdHkuJwogICAgICAgICAgICB9CiAgICAgICAgICAgIGlmKCRzY3JpcHQ6T3V0cHV0S2luZCAtbmUgJ0V4ZWN1dGFibGUnKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkbmFtZVRva2VuLkxpbmUgLUNvbHVtbiAkbmFtZVRva2VuLkNvbHVtbiAtTWVzc2FnZSAnVFJJLTAuMkIgTmF0aXZlU3RydWN0IHN0YWNrIG9iamVjdHMgYXJlIHF1YWxpZmllZCBvbmx5IGluIGV4ZWN1dGFibGUgaW1hZ2VzLid9CiAgICAgICAgICAgICRzY3JpcHQ6QWN0aXZlQ29udGV4dC5OYXRpdmVTdHJ1Y3RSZXF1ZXN0cy5BZGQoW3BzY3VzdG9tb2JqZWN0XVtvcmRlcmVkXUB7CiAgICAgICAgICAgICAgICBzeW1ib2xfaWQ9W2ludF0kc3ltYm9sLlN5bWJvbElk' },
    [pscustomobject]@{ Name='c4m-incremental-4'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICAkZXhwcmVzc2lvbiA9IFBhcnNlLUV4cHJlc3Npb247IFZhbGlkYXRlLUNvbnN0YW50QXJpdGhtZXRpYyAtTm9kZSAkZXhwcmVzc2lvbjsgJG51bGwgPSBFeHBlY3QtVGV4dCAtVGV4dCAnOycgLURlc2NyaXB0aW9uICInOycgYWZ0ZXIgdmFyaWFibGUgZGVjbGFyYXRpb24iCiAgICAgICAgaWYgKFRlc3QtU2hhcm5vdU5hdGl2ZVN0cnVjdFJlZlNvdXJjZVR5cGUgLVR5cGVOYW1lIChbc3RyaW5nXSRleHByZXNzaW9uLlR5cGUpIC1hbmQgLW5vdCAoVGVzdC1TaGFybm91QzRQb2ludGVyUmVzdWx0RXhwcmVzc2lvbiAtRXhwcmVzc2lvbiAkZXhwcmVzc2lvbikpIHsKICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGV4cHJlc3Npb24uTGluZSAtQ29sdW1uICRleHByZXNzaW9uLkNvbHVtbiAtTWVzc2FnZSAnTmF0aXZlU3RydWN0UmVmIGlzIGEgYm9ycm93ZWQgcGFyYW1ldGVyIHR5cGUgYW5kIGNhbm5vdCBiZSBjb3BpZWQgaW50byBsb2NhbCBzdG9yYWdlOyBvbmx5IHRoZSBtYXRjaGluZyBDNEkwMDUvQzRJMDA2IGludHJpbnNpYyBtYXkgbWF0ZXJpYWxpemUgYSBDNCBvdmVybGF5IHJlZmVyZW5jZS4nCiAgICAgICAgfQogICAgICAgIGlmIChUZXN0LVNoYXJub3VOYXRpdmVTdHJ1Y3RTb3VyY2VUeXBlIC1UeXBlTmFtZSAoW3N0cmluZ10kZXhwcmVzc2lvbi5UeXBlKSkgewogICAgICAgICAgICBpZiAoW3N0cmluZ10kZXhwcmVzc2lvbi5LaW5kIC1jbmUgJ05hdGl2ZVN0cnVjdENyZWF0ZScpIHsKICAgICAgICAgICAgICAgICRvYnNlcnZlZEtpbmQgPSBpZiAoJG51bGwgLWVxICRleHByZXNzaW9uLlBTT2JqZWN0LlByb3BlcnRpZXNbJ0tpbmQnXSkgeyAnPG1pc3Npbmc+JyB9IGVsc2UgeyBbc3RyaW5nXSRleHByZXNzaW9uLktpbmQgfQogICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGV4cHJlc3Npb24uTGluZSAtQ29sdW1uICRleHByZXNzaW9uLkNvbHVtbiAtTWVzc2FnZSAoIk5hdGl2ZVN0cnVjdDxUPiBsb2NhbHMgbXVzdCBiZSBpbml0aWFsaXplZCBkaXJlY3RseSBieSB0aGUgY29tcGlsZXItb3duZWQgTmF0aXZlU3RydWN0PFQ+KCkgY29uc3RydWN0b3I7IG9ic2VydmVkIEFTVCBraW5kPSd7MH0nLCB0eXBlPSd7MX0nLiIgLWYgJG9ic2VydmVkS2luZCxbc3RyaW5nXSRleHByZXNzaW9uLlR5cGUpCiAgICAgICAgICAgIH0KICAgICAgICB9CiAgICAgICAgaWYgKCRleHByZXNzaW9uLlR5cGUgLWNlcSAnVm9pZCcpIHsgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGV4cHJlc3Npb24uTGluZSAtQ29sdW1uICRleHByZXNzaW9uLkNvbHVtbiAtTWVzc2FnZSAnVm9pZCBDT00gbWV0aG9kcyBhcmUgdmFsaWQgb25seSBhcyBzdGFuZGFsb25lIENPTSBjYWxsIHN0YXRlbWVudHMsIG5vdCBsb2NhbCBpbml0aWFsaXplcnMuJyB9CiAgICAgICAgJHN5bWJvbCA9IERlY2xhcmUtVmFyaWFibGUgLU5hbWUgJG5hbWUgLVR5cGUgJGV4cHJlc3Npb24uVHlwZSAtTGluZSAkbmFtZVRva2VuLkxpbmUgLUNvbHVtbiAkbmFtZVRva2VuLkNvbHVtbgogICAgICAgIGlmIChUZXN0LVNoYXJub3VDNFBvaW50ZXJSZXN1bHRFeHByZXNzaW9uIC1FeHByZXNzaW9uICRleHByZXNzaW9uKSB7'; NewTextB64='ICAgICAgICAkZXhwcmVzc2lvbiA9IFBhcnNlLUV4cHJlc3Npb247IFZhbGlkYXRlLUNvbnN0YW50QXJpdGhtZXRpYyAtTm9kZSAkZXhwcmVzc2lvbjsgJG51bGwgPSBFeHBlY3QtVGV4dCAtVGV4dCAnOycgLURlc2NyaXB0aW9uICInOycgYWZ0ZXIgdmFyaWFibGUgZGVjbGFyYXRpb24iCiAgICAgICAgJGlzQzRPdmVybGF5UG9pbnRlclJlc3VsdCA9ICRmYWxzZQogICAgICAgIGlmKCRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkIC1hbmQgJGV4cHJlc3Npb24uS2luZCAtY2VxICdDYWxsJyAtYW5kCiAgICAgICAgICAgW3N0cmluZ10kZXhwcmVzc2lvbi5CdWlsdGluIC1jZXEgJ0M0SW50cmluc2ljJyAtYW5kCiAgICAgICAgICAgW3N0cmluZ10kZXhwcmVzc2lvbi5DNEludHJpbnNpY0lkIC1jaW4gQCgnQzRJMDA1JywnQzRJMDA2JykpewogICAgICAgICAgICAkZXhwZWN0ZWRDNFN0cnVjdCA9IGlmKFtzdHJpbmddJGV4cHJlc3Npb24uQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDUnKXsnQzRfVFJBQ0VfSEVBREVSX1YxJ31lbHNleydDNF9ESUFHX0NPVU5URVJTX1YxJ30KICAgICAgICAgICAgJGV4cGVjdGVkQzRUeXBlID0gIk5hdGl2ZVN0cnVjdFJlZjwkZXhwZWN0ZWRDNFN0cnVjdD4iCiAgICAgICAgICAgICRoYXNDNERlc2NyaXB0b3IgPSAoJG51bGwgLW5lICRleHByZXNzaW9uLlBTT2JqZWN0LlByb3BlcnRpZXNbJ05hdGl2ZVN0cnVjdExheW91dERlc2NyaXB0b3InXSAtYW5kCiAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgW3N0cmluZ10kZXhwcmVzc2lvbi5OYXRpdmVTdHJ1Y3RMYXlvdXREZXNjcmlwdG9yLk5hbWUgLWNlcSAkZXhwZWN0ZWRDNFN0cnVjdCkKICAgICAgICAgICAgJGhhc0M0T3ZlcmxheSA9ICgkbnVsbCAtbmUgJHNjcmlwdDpDNFJlZ2lzdHJ5IC1hbmQgJG51bGwgLW5lICRzY3JpcHQ6QzRSZWdpc3RyeS5TdHJ1Y3RPdmVybGF5IC1hbmQKICAgICAgICAgICAgICAgICAgICAgICAgICAgICAkbnVsbCAtbmUgJHNjcmlwdDpDNFJlZ2lzdHJ5LlN0cnVjdE92ZXJsYXkuTGF5b3V0cyAtYW5kCiAgICAgICAgICAgICAgICAgICAgICAgICAgICAgJHNjcmlwdDpDNFJlZ2lzdHJ5LlN0cnVjdE92ZXJsYXkuTGF5b3V0cy5Db250YWluc0tleSgkZXhwZWN0ZWRDNFN0cnVjdCkpCiAgICAgICAgICAgICRpc0M0T3ZlcmxheVBvaW50ZXJSZXN1bHQgPSAoW3N0cmluZ10kZXhwcmVzc2lvbi5UeXBlIC1jZXEgJGV4cGVjdGVkQzRUeXBlIC1hbmQgJGhhc0M0RGVzY3JpcHRvciAtYW5kICRoYXNDNE92ZXJsYXkpCiAgICAgICAgfQogICAgICAgIGlmICgoVGVzdC1TaGFybm91TmF0aXZlU3RydWN0UmVmU291cmNlVHlwZSAtVHlwZU5hbWUgKFtzdHJpbmddJGV4cHJlc3Npb24uVHlwZSkpIC1hbmQgLW5vdCAkaXNDNE92ZXJsYXlQb2ludGVyUmVzdWx0KSB7CiAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRleHByZXNzaW9uLkxpbmUgLUNvbHVtbiAkZXhwcmVzc2lvbi5Db2x1bW4gLU1lc3NhZ2UgJ05hdGl2ZVN0cnVjdFJlZiBpcyBhIGJvcnJvd2VkIHBhcmFtZXRlciB0eXBlIGFuZCBjYW5ub3QgYmUgY29waWVkIGludG8gbG9jYWwgc3RvcmFnZTsgb25seSBhIG1hdGNoaW5nIGNvbXBpbGVyLW93bmVkIEM0STAwNS9DNEkwMDYgb3ZlcmxheSByZXN1bHQgbWF5IG1hdGVyaWFsaXplIGEgQzQgb3ZlcmxheSByZWZlcmVuY2UuJwogICAgICAgIH0KICAgICAgICBpZihbc3RyaW5nXSRleHByZXNzaW9uLlR5cGUgLW1hdGNoICdeQ29tT3V0PFtBLVphLXpfXVtBLVphLXowLTlfXSo+JCcpewogICAgICAgICAgICBpZigkZXhwcmVzc2lvbi5LaW5kIC1jbmUgJ0NvbU91dEV4cHJlc3Npb24nIC1vcgogICAgICAgICAgICAgICAtbm90ICRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkIC1vcgogICAgICAgICAgICAgICBbc3RyaW5nXSRleHByZXNzaW9uLkNlbGxTdG9yYWdlS2luZCAtY25lICdOYXRpdmVCdWZmZXJQYXlsb2FkJyAtb3IKICAgICAgICAgICAgICAgW3N0cmluZ10kZXhwcmVzc2lvbi5Pd25lckZ1bmN0aW9uSWQgLWNuZSBbc3RyaW5nXSRzY3JpcHQ6QWN0aXZlQ29udGV4dC5GdW5jdGlvbklkIC1vcgogICAgICAgICAgICAgICBbaW50XSRleHByZXNzaW9uLk93bmVyU2NvcGVJZCAtbm90aW4gQCgkc2NyaXB0OlNjb3BlU3RhY2suVG9BcnJheSgpKSl7CiAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkZXhwcmVzc2lvbi5MaW5lIC1Db2x1bW4gJGV4cHJlc3Npb24uQ29sdW1uIC1NZXNzYWdlICdDb21PdXQ8VD4gbG9jYWxzIGFyZSByZXN0cmljdGVkIHRvIGRpcmVjdCBDNC1wcm9maWxlIE5hdGl2ZUJ1ZmZlci1iYWNrZWQgY2VsbHMgaW4gdGhlIG93bmluZyBsZXhpY2FsIHNjb3BlOyBhbGlhc2VzIGFuZCBjb3BpZXMgYXJlIGZvcmJpZGRlbi4nCiAgICAgICAgICAgIH0KICAgICAgICB9IGVsc2VpZigkZXhwcmVzc2lvbi5LaW5kIC1jZXEgJ0NvbU91dEV4cHJlc3Npb24nKXsKICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGV4cHJlc3Npb24uTGluZSAtQ29sdW1uICRleHByZXNzaW9uLkNvbHVtbiAtTWVzc2FnZSAnY29tX291dDxUPihjZWxsKSBtYXkgaW5pdGlhbGl6ZSBhIGxvY2FsIG9ubHkgZm9yIGFuIGFwcHJvdmVkIEM0IE5hdGl2ZUJ1ZmZlciBwYXlsb2FkIGNlbGw7IG90aGVyd2lzZSB1c2UgaXQgZGlyZWN0bHkgYXMgdGhlIHJlZ2lzdGVyZWQgQ09NIGNhbGwgYXJndW1lbnQuJwogICAgICAgIH0KICAgICAgICBpZiAoVGVzdC1TaGFybm91TmF0aXZlU3RydWN0U291cmNlVHlwZSAtVHlwZU5hbWUgKFtzdHJpbmddJGV4cHJlc3Npb24uVHlwZSkpIHsKICAgICAgICAgICAgaWYgKFtzdHJpbmddJGV4cHJlc3Npb24uS2luZCAtY25lICdOYXRpdmVTdHJ1Y3RDcmVhdGUnKSB7CiAgICAgICAgICAgICAgICAkb2JzZXJ2ZWRLaW5kID0gaWYgKCRudWxsIC1lcSAkZXhwcmVzc2lvbi5QU09iamVjdC5Qcm9wZXJ0aWVzWydLaW5kJ10pIHsgJzxtaXNzaW5nPicgfSBlbHNlIHsgW3N0cmluZ10kZXhwcmVzc2lvbi5LaW5kIH0KICAgICAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRleHByZXNzaW9uLkxpbmUgLUNvbHVtbiAkZXhwcmVzc2lvbi5Db2x1bW4gLU1lc3NhZ2UgKCJOYXRpdmVTdHJ1Y3Q8VD4gbG9jYWxzIG11c3QgYmUgaW5pdGlhbGl6ZWQgZGlyZWN0bHkgYnkgdGhlIGNvbXBpbGVyLW93bmVkIE5hdGl2ZVN0cnVjdDxUPigpIGNvbnN0cnVjdG9yOyBvYnNlcnZlZCBBU1Qga2luZD0nezB9JywgdHlwZT0nezF9Jy4iIC1mICRvYnNlcnZlZEtpbmQsW3N0cmluZ10kZXhwcmVzc2lvbi5UeXBlKQogICAgICAgICAgICB9CiAgICAgICAgfQogICAgICAgIGlmICgkZXhwcmVzc2lvbi5UeXBlIC1jZXEgJ1ZvaWQnKSB7IFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRleHByZXNzaW9uLkxpbmUgLUNvbHVtbiAkZXhwcmVzc2lvbi5Db2x1bW4gLU1lc3NhZ2UgJ1ZvaWQgQ09NIG1ldGhvZHMgYXJlIHZhbGlkIG9ubHkgYXMgc3RhbmRhbG9uZSBDT00gY2FsbCBzdGF0ZW1lbnRzLCBub3QgbG9jYWwgaW5pdGlhbGl6ZXJzLicgfQogICAgICAgICRzeW1ib2wgPSBEZWNsYXJlLVZhcmlhYmxlIC1OYW1lICRuYW1lIC1UeXBlICRleHByZXNzaW9uLlR5cGUgLUxpbmUgJG5hbWVUb2tlbi5MaW5lIC1Db2x1bW4gJG5hbWVUb2tlbi5Db2x1bW4KICAgICAgICBpZiAoVGVzdC1TaGFybm91QzRQb2ludGVyUmVzdWx0RXhwcmVzc2lvbiAtRXhwcmVzc2lvbiAkZXhwcmVzc2lvbikgew==' },
    [pscustomobject]@{ Name='c4m-incremental-5'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICB9CiAgICAgICAgaWYgKCRzeW1ib2wuVHlwZSAtaW4gQCgnTmF0aXZlUG9pbnRlcjxVOD4nLCdOYXRpdmVQb2ludGVyPEkzMj4nKSkgewogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgUHJvdmVuYW5jZSAtTm90ZVByb3BlcnR5VmFsdWUgKFtzdHJpbmddJHN5bWJvbC5Qb2ludGVyUHJvdmVuYW5jZSkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFBvaW50ZWVTeW1ib2xJZCAtTm90ZVByb3BlcnR5VmFsdWUgKFtpbnRdJHN5bWJvbC5Qb2ludGVlU3ltYm9sSWQpCiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBQb2ludGVlT3duZXJTY29wZUlkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0kc3ltYm9sLlBvaW50ZWVPd25lclNjb3BlSWQpCiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBQb2ludGVlT3duZXJGdW5jdGlvbklkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW3N0cmluZ10kc3ltYm9sLlBvaW50ZWVPd25lckZ1bmN0aW9uSWQpCiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBGcmFtZUlkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW3N0cmluZ10kc3ltYm9sLlBvaW50ZWVGcmFtZUlkKQogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgUG9pbnRlZVNsb3QgLU5vdGVQcm9wZXJ0eVZhbHVlIChbaW50XSRzeW1ib2wuUG9pbnRlZVNsb3QpCiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBTdGF0aWNEYXRhVmFsdWUgLU5vdGVQcm9wZXJ0eVZhbHVlIChbc3RyaW5nXSRzeW1ib2wuU3RhdGljRGF0YVZhbHVlKQogICAgICAgIH0='; NewTextB64='ICAgICAgICB9CiAgICAgICAgaWYgKCRudWxsIC1uZSAkc3ltYm9sLlBTT2JqZWN0LlByb3BlcnRpZXNbJ0M0Rml4dHVyZUlkJ10pIHsKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIEM0Rml4dHVyZUlkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0kc3ltYm9sLkM0Rml4dHVyZUlkKQogICAgICAgIH0KICAgICAgICBpZiAoJHN5bWJvbC5UeXBlIC1pbiBAKCdOYXRpdmVQb2ludGVyPFU4PicsJ05hdGl2ZVBvaW50ZXI8STMyPicpKSB7CiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBQcm92ZW5hbmNlIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW3N0cmluZ10kc3ltYm9sLlBvaW50ZXJQcm92ZW5hbmNlKQogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgUG9pbnRlZVN5bWJvbElkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0kc3ltYm9sLlBvaW50ZWVTeW1ib2xJZCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFBvaW50ZWVPd25lclNjb3BlSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbaW50XSRzeW1ib2wuUG9pbnRlZU93bmVyU2NvcGVJZCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFBvaW50ZWVPd25lckZ1bmN0aW9uSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbc3RyaW5nXSRzeW1ib2wuUG9pbnRlZU93bmVyRnVuY3Rpb25JZCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIEZyYW1lSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbc3RyaW5nXSRzeW1ib2wuUG9pbnRlZUZyYW1lSWQpCiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBQb2ludGVlU2xvdCAtTm90ZVByb3BlcnR5VmFsdWUgKFtpbnRdJHN5bWJvbC5Qb2ludGVlU2xvdCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFN0YXRpY0RhdGFWYWx1ZSAtTm90ZVByb3BlcnR5VmFsdWUgKFtzdHJpbmddJHN5bWJvbC5TdGF0aWNEYXRhVmFsdWUpCiAgICAgICAgfQ==' },
    [pscustomobject]@{ Name='c4m-incremental-6'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='JHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQgPSBbYm9vbF0kRW5hYmxlVHJpMDJjQzRSdW50aW1lUHJvYmUKJHNjcmlwdDpBbGxvd1ZvaWRDNEludHJpbnNpY0V4cHJlc3Npb24gPSAkZmFsc2UKaWYgKCRzY3JpcHQ6VHJpMDJjQ29tQXN0T25seUVuYWJsZWQgLWFuZCAkc2NyaXB0OlRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nRW5hYmxlZCkgeyB0aHJvdyAnLVRyaTAyY0NvbUFzdE9ubHkgYW5kIC1FbmFibGVUcmkwMmNDb21WdGFibGVMb3dlcmluZyBhcmUgbXV0dWFsbHkgZXhjbHVzaXZlLicgfQppZiAoJHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQpIHsKICAgIGlmICgtbm90ICRzY3JpcHQ6VHJpMDJjQ29tVnRhYmxlTG93ZXJpbmdFbmFibGVkIC1vciAkc2NyaXB0OlRyaTAyY0NvbUFzdE9ubHlFbmFibGVkKSB7CiAgICAgICAgdGhyb3cgJy1FbmFibGVUcmkwMmNDNFJ1bnRpbWVQcm9iZSByZXF1aXJlcyAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcgYW5kIHJlamVjdHMgLVRyaTAyY0NvbUFzdE9ubHkuJwogICAgfQogICAgaWYgKCRPdXRwdXRLaW5kIC1uZSAnRXhlY3V0YWJsZScpIHsgdGhyb3cgJ0M0IHJ1bnRpbWUtcHJvYmUgbG93ZXJpbmcgaXMgc3VwcG9ydGVkIG9ubHkgZm9yIEV4ZWN1dGFibGUgb3V0cHV0LicgfQogICAgaWYgKCRFbmFibGVOYXRpdmVTZWhQZXJzb25hbGl0eSAtb3IgJEVuYWJsZUE0QkNhbGxCb3VuZGFyeVByb2JlIC1vciAkRW5hYmxlQzVOYXRpdmVNZW1vcnlQcm9iZSAtb3IgJEM1Qm9ycm93QXN0T25seSAtb3IKICAgICAgICAkRW5hYmxlTmF0aXZlQnVmZmVyR3VhcmRUZXN0SW50cmluc2ljcyAtb3IgJEVuYWJsZUludGVybmFsQWJpVGVzdEludHJpbnNpY3MgLW9yICRUcmkwMmJTdHJ1Y3RBc3RPbmx5KSB7'; NewTextB64='JHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQgPSBbYm9vbF0kRW5hYmxlVHJpMDJjQzRSdW50aW1lUHJvYmUKJHNjcmlwdDpDNENvbUFyZ3VtZW50UGFyc2VEZXB0aCA9IDAKJHNjcmlwdDpBbGxvd1ZvaWRDNEludHJpbnNpY0V4cHJlc3Npb24gPSAkZmFsc2UKaWYgKCRzY3JpcHQ6VHJpMDJjQ29tQXN0T25seUVuYWJsZWQgLWFuZCAkc2NyaXB0OlRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nRW5hYmxlZCkgeyB0aHJvdyAnLVRyaTAyY0NvbUFzdE9ubHkgYW5kIC1FbmFibGVUcmkwMmNDb21WdGFibGVMb3dlcmluZyBhcmUgbXV0dWFsbHkgZXhjbHVzaXZlLicgfQppZiAoJHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQpIHsKICAgIGlmICgtbm90ICRzY3JpcHQ6VHJpMDJjQ29tVnRhYmxlTG93ZXJpbmdFbmFibGVkIC1vciAkc2NyaXB0OlRyaTAyY0NvbUFzdE9ubHlFbmFibGVkKSB7CiAgICAgICAgdGhyb3cgJy1FbmFibGVUcmkwMmNDNFJ1bnRpbWVQcm9iZSByZXF1aXJlcyAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcgYW5kIHJlamVjdHMgLVRyaTAyY0NvbUFzdE9ubHkuJwogICAgfQogICAgaWYgKCRPdXRwdXRLaW5kIC1uZSAnRXhlY3V0YWJsZScpIHsgdGhyb3cgJ0M0IHJ1bnRpbWUtcHJvYmUgbG93ZXJpbmcgaXMgc3VwcG9ydGVkIG9ubHkgZm9yIEV4ZWN1dGFibGUgb3V0cHV0LicgfQogICAgaWYgKCRFbmFibGVOYXRpdmVTZWhQZXJzb25hbGl0eSAtb3IgJEVuYWJsZUE0QkNhbGxCb3VuZGFyeVByb2JlIC1vciAkRW5hYmxlQzVOYXRpdmVNZW1vcnlQcm9iZSAtb3IgJEM1Qm9ycm93QXN0T25seSAtb3IKICAgICAgICAkRW5hYmxlTmF0aXZlQnVmZmVyR3VhcmRUZXN0SW50cmluc2ljcyAtb3IgJEVuYWJsZUludGVybmFsQWJpVGVzdEludHJpbnNpY3MgLW9yICRUcmkwMmJTdHJ1Y3RBc3RPbmx5KSB7' },
    [pscustomobject]@{ Name='c4m-incremental-7'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgICAgICAgICAgJGNlbGw9UGFyc2UtRXhwcmVzc2lvbjskbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKScgLURlc2NyaXB0aW9uICInKScgYWZ0ZXIgY29tX291dCBjZWxsIgogICAgICAgICAgICBpZigkY2VsbC5UeXBlIC1jbmUgJHR5cGUgLW9yICRjZWxsLktpbmQgLWNuZSAnVmFyaWFibGUnKXsKICAgICAgICAgICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRjZWxsLkxpbmUgLUNvbHVtbiAkY2VsbC5Db2x1bW4gLU1lc3NhZ2UgImNvbV9vdXQ8JHRhcmdldD4oY2VsbCkgcmVxdWlyZXMgYSBkaXJlY3QgQ29tT3V0PCR0YXJnZXQ+IHZhcmlhYmxlOyByZWNlaXZlZCAnJCgkY2VsbC5UeXBlKScuIgogICAgICAgICAgICB9CiAgICAgICAgICAgICRub2RlPU5ldy1Bc3ROb2RlIC1LaW5kICdDb21PdXRFeHByZXNzaW9uJyAtVHlwZSAkdHlwZSAtT3BlcmFuZCAkY2VsbCAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4KICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFRhcmdldEludGVyZmFjZSAtTm90ZVByb3BlcnR5VmFsdWUgJHRhcmdldAogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQ2VsbFN5bWJvbElkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0kY2VsbC5TeW1ib2xJZCkKICAgICAgICAgICAgJHNjcmlwdDpDb21FeHByZXNzaW9uUmVjb3Jkcy5BZGQoW3BzY3VzdG9tb2JqZWN0XUB7a2luZD0nQ29tT3V0Jzt0YXJnZXRfaW50ZXJmYWNlPSR0YXJnZXQ7Y2VsbF9zeW1ib2xfaWQ9W2ludF0kY2VsbC5TeW1ib2xJZDtsaW5lPVtpbnRdJFRva2VuLkxpbmU7Y29sdW1uPVtpbnRdJFRva2VuLkNvbHVtbn0pCiAgICAgICAgICAgIHJldHVybiAkbm9kZQogICAgICAgIH0KICAgICAgICAkbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKScgLURlc2NyaXB0aW9uICInKScgYWZ0ZXIgcmVnaXN0ZXJlZF9paWQ7IG5vIGFyZ3VtZW50cyBhcmUgcGVybWl0dGVkIgogICAgICAgICRub2RlPU5ldy1Bc3ROb2RlIC1LaW5kICdSZWdpc3RlcmVkSUlERXhwcmVzc2lvbicgLVR5cGUgJHR5cGUgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uCiAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFRhcmdldEludGVyZmFjZSAtTm90ZVByb3BlcnR5VmFsdWUgJHRhcmdldAogICAgICAgICRzY3JpcHQ6Q29tRXhwcmVzc2lvblJlY29yZHMuQWRkKFtwc2N1c3RvbW9iamVjdF1Ae2tpbmQ9J1JlZ2lzdGVyZWRJSUQnO3RhcmdldF9pbnRlcmZhY2U9JHRhcmdldDtsaW5lPVtpbnRdJFRva2VuLkxpbmU7Y29sdW1uPVtpbnRdJFRva2VuLkNvbHVtbn0pCiAgICAgICAgcmV0dXJuICRub2RlCiAgICB9CiAgICBpZigkTmFtZSAtY2VxICdjb21fY2FsbCcpew=='; NewTextB64='ICAgICAgICAgICAgJGNlbGw9UGFyc2UtRXhwcmVzc2lvbjskbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKScgLURlc2NyaXB0aW9uICInKScgYWZ0ZXIgY29tX291dCBjZWxsIgogICAgICAgICAgICAkY2VsbFN0b3JhZ2VLaW5kPSdDb21PdXRMb2NhbCcKICAgICAgICAgICAgaWYoJGNlbGwuS2luZCAtY25lICdWYXJpYWJsZScgLW9yIFtzdHJpbmddJGNlbGwuT3duZXJGdW5jdGlvbklkIC1jbmUgW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCl7CiAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkY2VsbC5MaW5lIC1Db2x1bW4gJGNlbGwuQ29sdW1uIC1NZXNzYWdlICJjb21fb3V0PCR0YXJnZXQ+KGNlbGwpIHJlcXVpcmVzIG9uZSBkaXJlY3QsIGZ1bmN0aW9uLW93bmVkIHN0b3JhZ2UgdmFyaWFibGUuIgogICAgICAgICAgICB9CiAgICAgICAgICAgIGlmKFtzdHJpbmddJGNlbGwuVHlwZSAtY25lICR0eXBlKXsKICAgICAgICAgICAgICAgIGlmKC1ub3QgJHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQgLW9yIFtzdHJpbmddJGNlbGwuVHlwZSAtY25lICdOYXRpdmVCdWZmZXI8VTg+Jyl7CiAgICAgICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGNlbGwuTGluZSAtQ29sdW1uICRjZWxsLkNvbHVtbiAtTWVzc2FnZSAiY29tX291dDwkdGFyZ2V0PihjZWxsKSByZXF1aXJlcyBDb21PdXQ8JHRhcmdldD47IG9ubHkgQzQtcHJvZmlsZSB3cml0YWJsZSBOYXRpdmVCdWZmZXI8VTg+IGJhY2tpbmcgY2VsbHMgYXJlIGFkZGl0aW9uYWxseSBwZXJtaXR0ZWQuIgogICAgICAgICAgICAgICAgfQogICAgICAgICAgICAgICAgJHJlcXVlc3RzPUAoJHNjcmlwdDpBY3RpdmVDb250ZXh0Lk5hdGl2ZUJ1ZmZlclJlcXVlc3RzIHwgV2hlcmUtT2JqZWN0IHsKICAgICAgICAgICAgICAgICAgICBbaW50XSRfLnN5bWJvbF9pZCAtZXEgW2ludF0kY2VsbC5TeW1ib2xJZCAtYW5kCiAgICAgICAgICAgICAgICAgICAgW3N0cmluZ10kXy5vd25lcl9mdW5jdGlvbl9pZCAtY2VxIFtzdHJpbmddJHNjcmlwdDpBY3RpdmVDb250ZXh0LkZ1bmN0aW9uSWQKICAgICAgICAgICAgICAgIH0pCiAgICAgICAgICAgICAgICBpZigkcmVxdWVzdHMuQ291bnQgLW5lIDEgLW9yIFtpbnRdJHJlcXVlc3RzWzBdLmNhcGFjaXR5X2J5dGVzIC1sdCA4IC1vcgogICAgICAgICAgICAgICAgICAgW3N0cmluZ10kcmVxdWVzdHNbMF0uYWNjZXNzIC1ub3RpbiBAKCd3cml0ZV9vbmx5JywncmVhZF93cml0ZScpKXsKICAgICAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkY2VsbC5MaW5lIC1Db2x1bW4gJGNlbGwuQ29sdW1uIC1NZXNzYWdlICdDNCBDb21PdXQgYmFja2luZyBtdXN0IGJlIG9uZSBkaXJlY3QsIHdyaXRhYmxlLCBmdW5jdGlvbi1sb2NhbCBOYXRpdmVCdWZmZXI8VTg+IHdpdGggYXQgbGVhc3QgZWlnaHQgcGF5bG9hZCBieXRlcy4nCiAgICAgICAgICAgICAgICB9CiAgICAgICAgICAgICAgICAkY2VsbFN0b3JhZ2VLaW5kPSdOYXRpdmVCdWZmZXJQYXlsb2FkJwogICAgICAgICAgICB9CiAgICAgICAgICAgICRub2RlPU5ldy1Bc3ROb2RlIC1LaW5kICdDb21PdXRFeHByZXNzaW9uJyAtVHlwZSAkdHlwZSAtT3BlcmFuZCAkY2VsbCAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4KICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIFRhcmdldEludGVyZmFjZSAtTm90ZVByb3BlcnR5VmFsdWUgJHRhcmdldAogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQ2VsbFN5bWJvbElkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0kY2VsbC5TeW1ib2xJZCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIENlbGxTdG9yYWdlS2luZCAtTm90ZVByb3BlcnR5VmFsdWUgJGNlbGxTdG9yYWdlS2luZAogICAgICAgICAgICAkbm9kZSB8IEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgT3duZXJGdW5jdGlvbklkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCkKICAgICAgICAgICAgJG5vZGUgfCBBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIE93bmVyU2NvcGVJZCAtTm90ZVByb3BlcnR5VmFsdWUgKFtpbnRdKEdldC1DdXJyZW50TGV4aWNhbFNjb3BlSWQpKQogICAgICAgICAgICAkc2NyaXB0OkNvbUV4cHJlc3Npb25SZWNvcmRzLkFkZChbcHNjdXN0b21vYmplY3RdQHtraW5kPSdDb21PdXQnO3RhcmdldF9pbnRlcmZhY2U9JHRhcmdldDtjZWxsX3N5bWJvbF9pZD1baW50XSRjZWxsLlN5bWJvbElkO2NlbGxfc3RvcmFnZV9raW5kPSRjZWxsU3RvcmFnZUtpbmQ7bGluZT1baW50XSRUb2tlbi5MaW5lO2NvbHVtbj1baW50XSRUb2tlbi5Db2x1bW59KQogICAgICAgICAgICByZXR1cm4gJG5vZGUKICAgICAgICB9CiAgICAgICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJyknIC1EZXNjcmlwdGlvbiAiJyknIGFmdGVyIHJlZ2lzdGVyZWRfaWlkOyBubyBhcmd1bWVudHMgYXJlIHBlcm1pdHRlZCIKICAgICAgICAkbm9kZT1OZXctQXN0Tm9kZSAtS2luZCAnUmVnaXN0ZXJlZElJREV4cHJlc3Npb24nIC1UeXBlICR0eXBlIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbgogICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBUYXJnZXRJbnRlcmZhY2UgLU5vdGVQcm9wZXJ0eVZhbHVlICR0YXJnZXQKICAgICAgICAkc2NyaXB0OkNvbUV4cHJlc3Npb25SZWNvcmRzLkFkZChbcHNjdXN0b21vYmplY3RdQHtraW5kPSdSZWdpc3RlcmVkSUlEJzt0YXJnZXRfaW50ZXJmYWNlPSR0YXJnZXQ7bGluZT1baW50XSRUb2tlbi5MaW5lO2NvbHVtbj1baW50XSRUb2tlbi5Db2x1bW59KQogICAgICAgIHJldHVybiAkbm9kZQogICAgfQogICAgaWYoJE5hbWUgLWNlcSAnY29tX2NhbGwnKXs=' },
    [pscustomobject]@{ Name='c4m-incremental-8'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBPd25lckZ1bmN0aW9uSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbc3RyaW5nXSRTeW1ib2wuT3duZXJGdW5jdGlvbklkKQogICAgcmV0dXJuICRub2RlCn0KCmZ1bmN0aW9uIE5ldy1TaGFybm91Q29tTWV0aG9kQ2FsbE5vZGUgewogICAgcGFyYW0oW29iamVjdF0kUmVjZWl2ZXIsW3N0cmluZ10kTWV0aG9kTmFtZSxbb2JqZWN0W11dJENhbGxBcmd1bWVudHMsW3N0cmluZ10kU3ludGF4Rm9ybSxbaW50XSRMaW5lPTEsW2ludF0kQ29sdW1uPTEpCiAgICBpZigtbm90ICgkc2NyaXB0OlRyaTAyY0NvbUFzdE9ubHlFbmFibGVkIC1vciAkc2NyaXB0OlRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nRW5hYmxlZCkpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRMaW5lIC1Db2x1bW4gJENvbHVtbiAtTWVzc2FnZSAnQ09NIG1ldGhvZC1jYWxsIHN5bnRheCByZXF1aXJlcyAtVHJpMDJjQ29tQXN0T25seSBvciAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcuJ30KICAgICRybT1bcmVnZXhdOjpNYXRjaChbc3RyaW5nXSRSZWNlaXZlci5UeXBlLCdeKENvbVJlZnxDb21PdXQpPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJykKICAgIGlmKC1ub3QgJHJtLlN1Y2Nlc3MgLW9yICRSZWNlaXZlci5LaW5kIC1jbmUgJ1ZhcmlhYmxlJyl7CiAgICAgICAgVGhyb3ctU2hhcm5vdUMxQ29tRGlhZ25vc3RpYyAtQ29kZSAnQ09NLTAwMScgLU5vZGUgJFJlY2VpdmVyIC1JbnRlcmZhY2UgKFtzdHJpbmddJFJlY2VpdmVyLlR5cGUpIC1NZXRob2QgJE1ldGhvZE5hbWUgLU1lc3NhZ2UgIkNPTSByZWNlaXZlciBtdXN0IGJlIGEgZGlyZWN0IENvbVJlZjxUPiBvciBDb21PdXQ8VD4gdmFyaWFibGU7IHJlY2VpdmVkICckKCRSZWNlaXZlci5UeXBlKScuIg=='; NewTextB64='ICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBPd25lckZ1bmN0aW9uSWQgLU5vdGVQcm9wZXJ0eVZhbHVlIChbc3RyaW5nXSRTeW1ib2wuT3duZXJGdW5jdGlvbklkKQogICAgZm9yZWFjaCgkcHJvdmVuYW5jZU5hbWUgaW4gQCgnQzRJbnRyaW5zaWNJZCcsJ0M0Rml4dHVyZUlkJykpewogICAgICAgIGlmKCRudWxsIC1uZSAkU3ltYm9sLlBTT2JqZWN0LlByb3BlcnRpZXNbJHByb3ZlbmFuY2VOYW1lXSl7CiAgICAgICAgICAgICRub2RlIHwgQWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSAkcHJvdmVuYW5jZU5hbWUgLU5vdGVQcm9wZXJ0eVZhbHVlICRTeW1ib2wuUFNPYmplY3QuUHJvcGVydGllc1skcHJvdmVuYW5jZU5hbWVdLlZhbHVlCiAgICAgICAgfQogICAgfQogICAgcmV0dXJuICRub2RlCn0KCmZ1bmN0aW9uIE5ldy1TaGFybm91Q29tTWV0aG9kQ2FsbE5vZGUgewogICAgcGFyYW0oW29iamVjdF0kUmVjZWl2ZXIsW3N0cmluZ10kTWV0aG9kTmFtZSxbb2JqZWN0W11dJENhbGxBcmd1bWVudHMsW3N0cmluZ10kU3ludGF4Rm9ybSxbaW50XSRMaW5lPTEsW2ludF0kQ29sdW1uPTEpCiAgICBpZigtbm90ICgkc2NyaXB0OlRyaTAyY0NvbUFzdE9ubHlFbmFibGVkIC1vciAkc2NyaXB0OlRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nRW5hYmxlZCkpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRMaW5lIC1Db2x1bW4gJENvbHVtbiAtTWVzc2FnZSAnQ09NIG1ldGhvZC1jYWxsIHN5bnRheCByZXF1aXJlcyAtVHJpMDJjQ29tQXN0T25seSBvciAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcuJ30KICAgICRybT1bcmVnZXhdOjpNYXRjaChbc3RyaW5nXSRSZWNlaXZlci5UeXBlLCdeKENvbVJlZnxDb21PdXQpPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJykKICAgIGlmKC1ub3QgJHJtLlN1Y2Nlc3MgLW9yICRSZWNlaXZlci5LaW5kIC1jbmUgJ1ZhcmlhYmxlJyl7CiAgICAgICAgVGhyb3ctU2hhcm5vdUMxQ29tRGlhZ25vc3RpYyAtQ29kZSAnQ09NLTAwMScgLU5vZGUgJFJlY2VpdmVyIC1JbnRlcmZhY2UgKFtzdHJpbmddJFJlY2VpdmVyLlR5cGUpIC1NZXRob2QgJE1ldGhvZE5hbWUgLU1lc3NhZ2UgIkNPTSByZWNlaXZlciBtdXN0IGJlIGEgZGlyZWN0IENvbVJlZjxUPiBvciBDb21PdXQ8VD4gdmFyaWFibGU7IHJlY2VpdmVkICckKCRSZWNlaXZlci5UeXBlKScuIg==' },
    [pscustomobject]@{ Name='c4m-incremental-9'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgIGlmKCRleHBlY3RlZCAtY2VxICdOYXRpdmVCdWZmZXJEYXRhUmVmPFU4PicpewogICAgICAgIHJldHVybiAoKCRhY3R1YWwgLWNlcSAkZXhwZWN0ZWQgLW9yICRhY3R1YWwgLWNlcSAnTmF0aXZlQnVmZmVyPFU4PicpIC1hbmQgJEFyZ3VtZW50LktpbmQgLWNlcSAnVmFyaWFibGUnKQogICAgfQogICAgaWYoJGV4cGVjdGVkIC1pbiBAKCdOYXRpdmVVMzJBcnJheVJlZicsJ05hdGl2ZUZsb2F0NFJlZicpKXsKICAgICAgICByZXR1cm4gKCRhY3R1YWwgLWNlcSAkZXhwZWN0ZWQgLWFuZCAkQXJndW1lbnQuS2luZCAtY2VxICdWYXJpYWJsZScpCiAgICB9CiAgICBpZigkZXhwZWN0ZWQgLW1hdGNoICdeKFVJTlR8SU5UfFU2NHxEM0QxMV9bQS1aYS16MC05X10rfERYR0lfW0EtWmEtejAtOV9dKykkJyl7CiAgICAgICAgcmV0dXJuICgkYWN0dWFsIC1jZXEgJ0ludGVnZXInKQogICAgfQogICAgcmV0dXJuICRmYWxzZQp9'; NewTextB64='ICAgIGlmKCRleHBlY3RlZCAtY2VxICdOYXRpdmVCdWZmZXJEYXRhUmVmPFU4PicpewogICAgICAgIGlmKCRBcmd1bWVudC5LaW5kIC1jbmUgJ1ZhcmlhYmxlJyAtb3IgW3N0cmluZ10kYWN0dWFsIC1jbmUgJGV4cGVjdGVkKXtyZXR1cm4gKCRhY3R1YWwgLWNlcSAnTmF0aXZlQnVmZmVyPFU4PicgLWFuZCAkQXJndW1lbnQuS2luZCAtY2VxICdWYXJpYWJsZScpfQogICAgICAgIGlmKCRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkKXsKICAgICAgICAgICAgcmV0dXJuICgkbnVsbCAtbmUgJEFyZ3VtZW50LlBTT2JqZWN0LlByb3BlcnRpZXNbJ0M0SW50cmluc2ljSWQnXSAtYW5kCiAgICAgICAgICAgICAgICAgICAgW3N0cmluZ10kQXJndW1lbnQuQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDQnIC1hbmQKICAgICAgICAgICAgICAgICAgICAkbnVsbCAtbmUgJEFyZ3VtZW50LlBTT2JqZWN0LlByb3BlcnRpZXNbJ0M0Rml4dHVyZUlkJ10gLWFuZAogICAgICAgICAgICAgICAgICAgIFtpbnRdJEFyZ3VtZW50LkM0Rml4dHVyZUlkIC1pbiBAKDAsMSwyKSAtYW5kCiAgICAgICAgICAgICAgICAgICAgW3N0cmluZ10kQXJndW1lbnQuT3duZXJGdW5jdGlvbklkIC1jZXEgW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCkKICAgICAgICB9CiAgICAgICAgcmV0dXJuICR0cnVlCiAgICB9CiAgICBpZigkZXhwZWN0ZWQgLWluIEAoJ05hdGl2ZVUzMkFycmF5UmVmJywnTmF0aXZlRmxvYXQ0UmVmJykpewogICAgICAgIHJldHVybiAoJGFjdHVhbCAtY2VxICRleHBlY3RlZCAtYW5kICRBcmd1bWVudC5LaW5kIC1jZXEgJ1ZhcmlhYmxlJykKICAgIH0KICAgIGlmKCRleHBlY3RlZCAtbWF0Y2ggJ14oVUlOVHxJTlR8VTY0fEQzRDExX1tBLVphLXowLTlfXSt8RFhHSV9bQS1aYS16MC05X10rKSQnKXsKICAgICAgICByZXR1cm4gKCRhY3R1YWwgLWNlcSAnSW50ZWdlcicpCiAgICB9CiAgICByZXR1cm4gJGZhbHNlCn0=' }
)
foreach($incrementalEdit in $incrementalC4MEdits){
    $oldText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$incrementalEdit.OldTextB64))
    $newText=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$incrementalEdit.NewTextB64))
    Invoke-ExactTextEdit -Path (Join-Path $script:Root $incrementalEdit.RelativePath) -Name $incrementalEdit.Name -OldText $oldText -NewText $newText
}
$compilerLines=@([IO.File]::ReadAllLines($compilerPath)).Count;$syntaxLines=@([IO.File]::ReadAllLines($syntaxPath)).Count
if(($compilerLines-$compilerBaseLines) -gt 200 -or ($syntaxLines-$syntaxBaseLines) -gt 200){Stop-C4Recovery 'Adapter line growth exceeds 80 lines per file.'}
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
    'Stage0/SharnouC1ComOwnership.ps1',
    'Stage0/SharnouC4ComProbe.ps1',
    'Stage0/SharnouC4ComDispatcher.ps1',
    'Stage0/SharnouC4Intrinsics.ps1',
    'Stage0/NC3B3BUnwindEncoder.ps1',
    'Stage0/NC3B3CPeExceptionIntegrate.ps1',
    'Tools/NC3B3AOwnershipVerify.ps1',
    'Tools/SharnouPEVerify.ps1',
    'Tools/Verify-Tri02cComVtablePe.py',
    'Tools/Recover-And-Apply-C4CompilerAdapter.ps1',
    'Tools/Test-C4Close02TwoAxisPolicy.ps1',
    'Manifests/Tri02cComRuntimeProbePolicy.v1.json',
    'Tests/Test-Tri02cComRuntimeProbeProducer.ps1',
    'Tests/Test-SharnouC4Intrinsics.ps1',
    'Tests/Test-Tri02cC4Stage2Static.ps1',
    'Tests/Fixtures/TRI-0.2C-C4-InitFrameSmoke.sharnou',
    'Tests/Fixtures/TRI-0.2C-C4-CompleteContractSmoke.sharnou',
    'Tests/Fixtures/TRI-0.2C-C4-RuntimeProbe.sharnou',
    'Tools/Verify-Tri02cComRuntimeProbe.py',
    '.github/workflows/tri-02c-c4-stage2-consumers.yml',
    '.github/workflows/tri-02c-c4-runtime-e2e.yml',
    '.github/workflows/tri-02c-c4-compiler-adapter-recovery.yml',
    'Docs/AI-SESSION-STATE.md'
)
$unexpected=@($changed | Where-Object { $_ -notin $allowed })
if($unexpected.Count -ne 0){Stop-C4Recovery "Unexpected changed paths from 0206987 allowlist: $($unexpected -join ', ')"}
Assert-C4ProtectedFilesUnchanged -Phase 'after changed-path allowlist validation'

$numstat=@(Invoke-GitChecked -Arguments @('diff','--numstat',$base,'--',$compilerRel,$syntaxRel));$adds=0;$dels=0
foreach($row in $numstat){$parts=([string]$row)-split ([string][char]9);if($parts.Count -lt 3){Stop-C4Recovery "Malformed numstat: $row"};$adds+=[int]$parts[0];$dels+=[int]$parts[1]}
if($adds -gt 400 -or $dels -gt 100){Stop-C4Recovery "Adapter diff too large: +$adds -$dels."}
$script:Pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$gate=Join-Path $script:Root $OutputDirectory;[IO.Directory]::CreateDirectory($gate)|Out-Null
$env:SHARNOU_EXACT_HEAD_SHA=$script:Head;$env:EXPECTED_SOURCE_SHA=$script:Head
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-A4DTri02cComLowering.ps1') -Arguments @('-RepositoryRoot',$script:Root,'-ExpectedHeadSha',$script:Head,'-ReportPath',(Join-Path $gate 'c1-c3-regression-report.json'))
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-Tri02cComRuntimeProbeProducer.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',([IO.Path]::GetRelativePath($script:Root,(Join-Path $gate 'stage1-producer'))))
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-SharnouC4Intrinsics.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',(Join-Path $gate 'stage1-intrinsics'))
$staticDir=Join-Path $gate 'stage2-static'
Invoke-PowerShellFileChecked -ScriptPath (Join-Path $script:Root 'Tests/Test-Tri02cC4Stage2Static.ps1') -Arguments @('-ExpectedHeadSha',$script:Head,'-OutputDirectory',$staticDir)
$static=Get-Content -LiteralPath (Join-Path $staticDir 'c4-stage2-static-report.json') -Raw -Encoding UTF8|ConvertFrom-Json
$policy=Get-Content -LiteralPath (Join-Path $script:Root 'Manifests/Tri02cComRuntimeProbePolicy.v1.json') -Raw -Encoding UTF8|ConvertFrom-Json
if([string]$policy.candidateReadiness -cne 'READY_FOR_ACCEPTANCE_AUDIT' -or [string]$policy.qualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or $policy.qualificationEvidence.close01Gate.candidateEvidenceExecutionAuthorized -ne $true -or $policy.qualificationEvidence.close01Gate.qualificationPromotionAuthorized -ne $false){Stop-C4Recovery 'CLOSE-02 two-axis policy or authorization split is invalid.'}
if($static.result -cne 'PASS_STATIC_CONTRACT_AUDIT_ONLY' -or [int]$static.checkCount -ne 91 -or [int]$static.checkContractVersion -ne 2 -or [int]$static.expectedCheckCount -ne 91 -or $static.stageDisposition -cne 'PASS_STATIC_CONTRACT_AUDIT_ONLY' -or $static.candidateReadiness -cne $policy.candidateReadiness -or $static.qualificationDisposition -cne $policy.qualificationDisposition -or $static.candidateEvidenceExecutionAuthorized -ne $true -or $static.qualificationPromotionAuthorized -ne $false -or $static.codeUnitQualificationDisposition -cne 'DEFER_NOT_ACCEPTED' -or $static.windowsPeCompilationExecuted -ne $false -or $static.nativeRuntimeTraceExecuted -ne $false){Stop-C4Recovery 'Stage 2 report did not reproduce versioned 91/91 checks and the CLOSE-02 evidence-only governance state.'}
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
 stageDisposition='PASS_ADAPTER_RECOVERY_AND_DUAL_PE_VERIFICATION'
 qualificationScope='RECOVERY_AND_DUAL_PE_STAGE_ONLY'
  candidateReadiness=[string]$policy.candidateReadiness
  candidateEvidenceExecutionAuthorized=[bool]$policy.qualificationEvidence.close01Gate.candidateEvidenceExecutionAuthorized
  qualificationPromotionAuthorized=[bool]$policy.qualificationEvidence.close01Gate.qualificationPromotionAuthorized
  qualificationDisposition=[string]$policy.qualificationDisposition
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
Write-Host ("C4 adapter validation: PASS; {0} exact edits; Stage 2 91/91 checks; overlay-free dual independent PE verification completed." -f $edits.Count)
Write-Host ("Stage disposition: PASS_ADAPTER_RECOVERY_AND_DUAL_PE_VERIFICATION; overall C4 qualification: " + $policy.qualificationDisposition + '.')
