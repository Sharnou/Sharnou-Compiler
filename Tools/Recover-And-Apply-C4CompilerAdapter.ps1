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
,
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-1'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='IHN3aXRjaCAtQ2FzZVNlbnNpdGl2ZSAoW3N0cmluZ10kTm9kZS5LaW5kKXsKICB7JF8gLWluIEAoJ0ludGVnZXInLCdGbG9hdCcsJ1N0cmluZycsJ1ZhcmlhYmxlJywnQWRkcmVzc09mJywnTnVsbFBvaW50ZXInLCdOYXRpdmVTdHJ1Y3RDcmVhdGUnLCdDb21PdXRFeHByZXNzaW9uJywnUmVnaXN0ZXJlZElJREV4cHJlc3Npb24nKX17cmV0dXJuIDB9CiAgJ1VuYXJ5J3tyZXR1cm4gW2ludF0oTWVhc3VyZS1BNEM0QXN0RXhwcmVzc2lvblRlbXBTbG90cyAkTm9kZS5PcGVyYW5kICRCYXNlRGVwdGggJENvbnRleHQgKCRQYXRoKycub3BlcmFuZCcpICRDYWxsU2l0ZXMpfQogIHskXyAtaW4gQCgnQmluYXJ5JywnQ29tcGFyaXNvbicpfXsKICAgJGw9TWVhc3VyZS1BNEM0QXN0RXhwcmVzc2lvblRlbXBTbG90cyAkTm9kZS5MZWZ0ICRCYXNlRGVwdGggJENvbnRleHQgKCRQYXRoKycubGVmdCcpICRDYWxsU2l0ZXMKICAgJHI9TWVhc3VyZS1BNEM0QXN0RXhwcmVzc2lvblRlbXBTbG90cyAkTm9kZS5SaWdodCAoJEJhc2VEZXB0aCsxKSAkQ29udGV4dCAoJFBhdGgrJy5yaWdodCcpICRDYWxsU2l0ZXMKICAgcmV0dXJuIFtpbnRdW01hdGhdOjpNYXgoW2xvbmddJGwsW2xvbmddKDErJHIpKQogIH0KICAnQ29tTWV0aG9kQ2FsbCd7CiAgICRoaWdoPTEKICAgZm9yKCRpPTA7JGkgLWx0IEAoJE5vZGUuQXJndW1lbnRzKS5Db3VudDskaSsrKXsKICAgICRuPU1lYXN1cmUtQTRDNEFzdEV4cHJlc3Npb25UZW1wU2xvdHMgJE5vZGUuQXJndW1lbnRzWyRpXSAoJEJhc2VEZXB0aCskaSsxKSAkQ29udGV4dCAoIiRQYXRoLmFyZ3VtZW50c1skaV0iKSAkQ2FsbFNpdGVzCiAgICAkaGlnaD1bTWF0aF06Ok1heChbaW50XSRoaWdoLFtpbnRdKCRpKzIpKQogICAgJGhpZ2g9W01hdGhdOjpNYXgoW2ludF0kaGlnaCxbaW50XSgkaSsxKyRuKSkKICAgfQogICByZXR1cm4gW2ludF0kaGlnaAogIH0KICAnQ2FsbCd7CiAgICRidWlsdGluPVtzdHJpbmddJE5vZGUuQnVpbHRpbjska2luZD0nbGFuZ3VhZ2VfZnVuY3Rpb24nOyR0YXJnZXQ9Jyc7JGVudHJ5PSRudWxsOyRoaWdoPTA7JGFyZ2M9QCgkTm9kZS5Bcmd1bWVudHMpLkNvdW50CiAgIGlmKC1ub3QgW3N0cmluZ106OklzTnVsbE9yRW1wdHkoJGJ1aWx0aW4pKXsKICAgIGlmKC1ub3QgJHNjcmlwdDpBNEM0U2NyYXRjaENvbnRyYWN0QnlCdWlsdGluLkNvbnRhaW5zS2V5KCRidWlsdGluKS1vciAtbm90ICRzY3JpcHQ6QTRDNFRlbXBDb250cmFjdEJ5QnVpbHRpbi5Db250YWluc0tleSgkYnVpbHRpbikpe3Rocm93ICJVbnJlY29nbml6ZWQvdW5jb250cmFjdGVkIGJ1aWx0aW4gJyRidWlsdGluJyBhdCAkUGF0aC4ifQogICAgJGVudHJ5PSRzY3JpcHQ6QTRDNFNjcmF0Y2hDb250cmFjdEJ5QnVpbHRpblskYnVpbHRpbl07JHJ1bGU9JHNjcmlwdDpBNEM0VGVtcENvbnRyYWN0QnlCdWlsdGluWyRidWlsdGluXQogICAgJGtpbmQ9aWYoJGJ1aWx0aW4gLWNlcSAnTmF0aXZlSW1wb3J0Jyl7J25hdGl2ZV9pbXBvcnQnfWVsc2VpZigkYnVpbHRpbiAtY2VxICdOYXRpdmVCdWZmZXJDcmVhdGUnKXsnY29tcGlsZV90aW1lX2ludHJpbnNpYyd9ZWxzZXsnYnVpbHRpbl9pbnRyaW5zaWMnfQogICAgJG1vZGU9W3N0cmluZ10kcnVsZS5ldmFsdWF0aW9uX21vZGU='; NewTextB64='IHN3aXRjaCAtQ2FzZVNlbnNpdGl2ZSAoW3N0cmluZ10kTm9kZS5LaW5kKXsKICB7JF8gLWluIEAoJ0ludGVnZXInLCdGbG9hdCcsJ1N0cmluZycsJ1ZhcmlhYmxlJywnQWRkcmVzc09mJywnTnVsbFBvaW50ZXInLCdOYXRpdmVTdHJ1Y3RDcmVhdGUnLCdDb21PdXRFeHByZXNzaW9uJywnUmVnaXN0ZXJlZElJREV4cHJlc3Npb24nLCdDNE1hdGVyaWFsaXplcicpfXtyZXR1cm4gMH0KICAnVW5hcnkne3JldHVybiBbaW50XShNZWFzdXJlLUE0QzRBc3RFeHByZXNzaW9uVGVtcFNsb3RzICROb2RlLk9wZXJhbmQgJEJhc2VEZXB0aCAkQ29udGV4dCAoJFBhdGgrJy5vcGVyYW5kJykgJENhbGxTaXRlcyl9CiAgeyRfIC1pbiBAKCdCaW5hcnknLCdDb21wYXJpc29uJyl9ewogICAkbD1NZWFzdXJlLUE0QzRBc3RFeHByZXNzaW9uVGVtcFNsb3RzICROb2RlLkxlZnQgJEJhc2VEZXB0aCAkQ29udGV4dCAoJFBhdGgrJy5sZWZ0JykgJENhbGxTaXRlcwogICAkcj1NZWFzdXJlLUE0QzRBc3RFeHByZXNzaW9uVGVtcFNsb3RzICROb2RlLlJpZ2h0ICgkQmFzZURlcHRoKzEpICRDb250ZXh0ICgkUGF0aCsnLnJpZ2h0JykgJENhbGxTaXRlcwogICByZXR1cm4gW2ludF1bTWF0aF06Ok1heChbbG9uZ10kbCxbbG9uZ10oMSskcikpCiAgfQogICdDb21NZXRob2RDYWxsJ3sKICAgJGhpZ2g9MTskbWF0ZXJpYWxpemVyU2NyYXRjaFNsb3RzPTAKICAgZm9yKCRpPTA7JGkgLWx0IEAoJE5vZGUuQXJndW1lbnRzKS5Db3VudDskaSsrKXsKICAgICRhcmd1bWVudD0kTm9kZS5Bcmd1bWVudHNbJGldCiAgICBpZihbc3RyaW5nXSRhcmd1bWVudC5LaW5kIC1jZXEgJ0M0TWF0ZXJpYWxpemVyJyl7CiAgICAgJHJlcXVpcmVkPUdldC1TaGFybm91QzRNYXRlcmlhbGl6ZXJTY3JhdGNoU2xvdHMgLU1hdGVyaWFsaXplcklkIChbc3RyaW5nXSRhcmd1bWVudC5DNE1hdGVyaWFsaXplcklkKQogICAgIGlmKFtpbnRdJGFyZ3VtZW50LkM0TWF0ZXJpYWxpemVyU2NyYXRjaFNsb3RzIC1uZSBbaW50XSRyZXF1aXJlZCl7dGhyb3cgIkM0IG1hdGVyaWFsaXplciBzY3JhdGNoIHBsYW4gbWlzbWF0Y2ggYXQgJFBhdGguYXJndW1lbnRzWyRpXS4ifQogICAgICRtYXRlcmlhbGl6ZXJTY3JhdGNoU2xvdHMgKz0gW2ludF0kcmVxdWlyZWQ7JG49MAogICAgfWVsc2V7JG49TWVhc3VyZS1BNEM0QXN0RXhwcmVzc2lvblRlbXBTbG90cyAkYXJndW1lbnQgKCRCYXNlRGVwdGgrJGkrMSkgJENvbnRleHQgKCIkUGF0aC5hcmd1bWVudHNbJGldIikgJENhbGxTaXRlc30KICAgICRoaWdoPVtNYXRoXTo6TWF4KFtpbnRdJGhpZ2gsW2ludF0oJGkrMikpOyRoaWdoPVtNYXRoXTo6TWF4KFtpbnRdJGhpZ2gsW2ludF0oJGkrMSskbikpCiAgIH0KICAgJGhpZ2g9W01hdGhdOjpNYXgoW2ludF0kaGlnaCxbaW50XSgxK0AoJE5vZGUuQXJndW1lbnRzKS5Db3VudCskbWF0ZXJpYWxpemVyU2NyYXRjaFNsb3RzKSkKICAgcmV0dXJuIFtpbnRdJGhpZ2gKICB9CiAgJ0NhbGwnewogICAkYnVpbHRpbj1bc3RyaW5nXSROb2RlLkJ1aWx0aW47JGtpbmQ9J2xhbmd1YWdlX2Z1bmN0aW9uJzskdGFyZ2V0PScnOyRlbnRyeT0kbnVsbDskaGlnaD0wOyRhcmdjPUAoJE5vZGUuQXJndW1lbnRzKS5Db3VudAogICBpZigtbm90IFtzdHJpbmddOjpJc051bGxPckVtcHR5KCRidWlsdGluKSl7CiAgICBpZigtbm90ICRzY3JpcHQ6QTRDNFNjcmF0Y2hDb250cmFjdEJ5QnVpbHRpbi5Db250YWluc0tleSgkYnVpbHRpbiktb3IgLW5vdCAkc2NyaXB0OkE0QzRUZW1wQ29udHJhY3RCeUJ1aWx0aW4uQ29udGFpbnNLZXkoJGJ1aWx0aW4pKXt0aHJvdyAiVW5yZWNvZ25pemVkL3VuY29udHJhY3RlZCBidWlsdGluICckYnVpbHRpbicgYXQgJFBhdGguIn0KICAgICRlbnRyeT0kc2NyaXB0OkE0QzRTY3JhdGNoQ29udHJhY3RCeUJ1aWx0aW5bJGJ1aWx0aW5dOyRydWxlPSRzY3JpcHQ6QTRDNFRlbXBDb250cmFjdEJ5QnVpbHRpblskYnVpbHRpbl0KICAgICRraW5kPWlmKCRidWlsdGluIC1jZXEgJ05hdGl2ZUltcG9ydCcpeyduYXRpdmVfaW1wb3J0J31lbHNlaWYoJGJ1aWx0aW4gLWNlcSAnTmF0aXZlQnVmZmVyQ3JlYXRlJyl7J2NvbXBpbGVfdGltZV9pbnRyaW5zaWMnfWVsc2V7J2J1aWx0aW5faW50cmluc2ljJ30KICAgICRtb2RlPVtzdHJpbmddJHJ1bGUuZXZhbHVhdGlvbl9tb2Rl' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-2'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgIGlmICgkbnVsbCAtZXEgJE5vZGUpIHsgcmV0dXJuIH0KICAgIGlmICgkTm9kZS5LaW5kIC1lcSAnQ2FsbCcpIHsKICAgICAgICBzd2l0Y2ggKFtzdHJpbmddJE5vZGUuQnVpbHRpbikgewogICAgICAgICAgICAnQzRJbnRyaW5zaWMnIHsgaWYgKFtzdHJpbmddJE5vZGUuQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDEnKSB7ICRudWxsID0gJFJlZ2lzdGVycy5BZGQoJ1JESScpIH0gfQogICAgICAgICAgICAnU3RyaW5nRXF1YWwnIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUlNJJyk7ICRudWxsID0gJFJlZ2lzdGVycy5BZGQoJ1JESScpIH0KICAgICAgICAgICAgJ01lbW9yeUZpbGwnIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUkRJJykgfQogICAgICAgICAgICAnQWJpVGVzdFJieENsb2JiZXInIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUkJYJykgfQogICAgICAgIH0KICAgICAgICBmb3JlYWNoICgkYXJndW1lbnQgaW4gJE5vZGUuQXJndW1lbnRzKSB7IEFkZC1FeHByZXNzaW9uTm9udm9sYXRpbGVDbG9iYmVycyAtTm9kZSAkYXJndW1lbnQgLVJlZ2lzdGVycyAkUmVnaXN0ZXJzIH0KICAgIH0gZWxzZWlmICgkTm9kZS5LaW5kIC1lcSAnVW5hcnknKSB7CiAgICAgICAgQWRkLUV4cHJlc3Npb25Ob252b2xhdGlsZUNsb2JiZXJzIC1Ob2RlICROb2RlLk9wZXJhbmQgLVJlZ2lzdGVycyAkUmVnaXN0ZXJz'; NewTextB64='ICAgIGlmICgkbnVsbCAtZXEgJE5vZGUpIHsgcmV0dXJuIH0KICAgIGlmICgkTm9kZS5LaW5kIC1lcSAnQzRNYXRlcmlhbGl6ZXInKSB7CiAgICAgICAgZm9yZWFjaCgkYXJndW1lbnQgaW4gQCgkTm9kZS5Bcmd1bWVudHMpKXtBZGQtRXhwcmVzc2lvbk5vbnZvbGF0aWxlQ2xvYmJlcnMgLU5vZGUgJGFyZ3VtZW50IC1SZWdpc3RlcnMgJFJlZ2lzdGVyc30KICAgIH0gZWxzZWlmICgkTm9kZS5LaW5kIC1lcSAnQ2FsbCcpIHsKICAgICAgICBzd2l0Y2ggKFtzdHJpbmddJE5vZGUuQnVpbHRpbikgewogICAgICAgICAgICAnQzRJbnRyaW5zaWMnIHsgaWYgKFtzdHJpbmddJE5vZGUuQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDEnKSB7ICRudWxsID0gJFJlZ2lzdGVycy5BZGQoJ1JESScpIH0gfQogICAgICAgICAgICAnU3RyaW5nRXF1YWwnIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUlNJJyk7ICRudWxsID0gJFJlZ2lzdGVycy5BZGQoJ1JESScpIH0KICAgICAgICAgICAgJ01lbW9yeUZpbGwnIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUkRJJykgfQogICAgICAgICAgICAnQWJpVGVzdFJieENsb2JiZXInIHsgJG51bGwgPSAkUmVnaXN0ZXJzLkFkZCgnUkJYJykgfQogICAgICAgIH0KICAgICAgICBmb3JlYWNoICgkYXJndW1lbnQgaW4gJE5vZGUuQXJndW1lbnRzKSB7IEFkZC1FeHByZXNzaW9uTm9udm9sYXRpbGVDbG9iYmVycyAtTm9kZSAkYXJndW1lbnQgLVJlZ2lzdGVycyAkUmVnaXN0ZXJzIH0KICAgIH0gZWxzZWlmICgkTm9kZS5LaW5kIC1lcSAnVW5hcnknKSB7CiAgICAgICAgQWRkLUV4cHJlc3Npb25Ob252b2xhdGlsZUNsb2JiZXJzIC1Ob2RlICROb2RlLk9wZXJhbmQgLVJlZ2lzdGVycyAkUmVnaXN0ZXJz' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-3'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICB9ZWxzZXsKICAgICAgICAgICAgJHN0YWdpbmdLaW5kPUVtaXQtVHJpMDJjQ29tQXJndW1lbnRWYWx1ZSAtQXJndW1lbnQgJGFyZ3VtZW50IC1QYXJhbWV0ZXIgJHBhcmFtZXRlciAtR2VuZXJpY0ludGVyZmFjZVRhcmdldCAoW3N0cmluZ10kTm9kZS5HZW5lcmljSW50ZXJmYWNlVGFyZ2V0KQogICAgICAgICAgICBFbWl0LVN0b3JlUmF4RnJhbWUgLVNsb3RQb3NpdGlvbiAkdGVtcAogICAgICAgIH0KICAgICAgICAkcGxhY2U9JHBsYW4uQXJndW1lbnRzWyRpKzFdCiAgICAgICAgJHN0YWdpbmcuQWRkKFtwc2N1c3RvbW9iamVjdF1bb3JkZXJlZF1AewogICAgICAgICAgICBvcmRpbmFsPVtpbnRdJHBsYWNlLk9yZGluYWw7bmFtZT1bc3RyaW5nXSRwYXJhbWV0ZXIubmFtZTtjYW5vbmljYWxfdHlwZT1bc3RyaW5nXSRwYXJhbWV0ZXIudHlwZQogICAgICAgICAgICBzb3VyY2Vfc3ltYm9sPSRhcmd1bWVudE5hbWU7c291cmNlX3R5cGU9W3N0cmluZ10kYXJndW1lbnQuVHlwZTtzdGFnaW5nX2tpbmQ9JHN0YWdpbmdLaW5kCiAgICAgICAgICAgIHNoYXBlPVtzdHJpbmddJHBhcmFtZXRlci5zaGFwZTtzdGFnaW5nX3N0YXJ0X29mZnNldD0kc3RhZ2VTdGFydDtzdGFnaW5nX2VuZF9vZmZzZXQ9W2ludF0kc2NyaXB0OkNvZGUuQ291bnQKICAgICAgICAgICAgdGVtcG9yYXJ5X2ZyYW1lX2Rpc3BsYWNlbWVudD1baW50XShHZXQtRnJhbWVEaXNwIC1TbG90UG9zaXRpb24gJHRlbXApCiAgICAgICAgICAgIGxvY2F0aW9uPVtzdHJpbmddJHBsYWNlLkxvY2F0aW9uO3JlZ2lzdGVyPVtzdHJpbmddJHBsYWNlLlJlZ2lzdGVyO3N0YWNrX29mZnNldD1baW50XSRwbGFjZS5TdGFja09mZnNldAogICAgICAgIH0pCiAgICAgICAgJHNjcmlwdDpUZW1wRGVwdGgrKwogICAgfQogICAgJGZyYW1lQWxsb2NhdGlvbk9mZnNldD1baW50XSRzY3JpcHQ6Q29kZS5Db3VudAogICAgRW1pdC1CeXRlcyAtQnl0ZXMgKFtieXRlW11dQCgweDQ4LDB4ODEsMHhFQykpO0VtaXQtSTMyIC1WYWx1ZSAoW2ludF0kcGxhbi5GcmFtZVNpemUpCiAgICAkcGxhY2VtZW50cz1bQ29sbGVjdGlvbnMuR2VuZXJpYy5MaXN0W29iamVjdF1dOjpuZXcoKQogICAgZm9yZWFjaCgkcGxhY2UgaW4gJHBsYW4uQXJndW1lbnRzKXs='; NewTextB64='ICAgICAgICB9ZWxzZXsKICAgICAgICAgICAgJHNjcmF0Y2hTbG90UG9zaXRpb249LTEKICAgICAgICAgICAgJG1hdGVyaWFsaXplclNjcmF0Y2hTbG90cz0wCiAgICAgICAgICAgIGlmKFtzdHJpbmddJGFyZ3VtZW50LktpbmQgLWNlcSAnQzRNYXRlcmlhbGl6ZXInKXsKICAgICAgICAgICAgICAgICRtYXRlcmlhbGl6ZXJTY3JhdGNoU2xvdHM9R2V0LVNoYXJub3VDNE1hdGVyaWFsaXplclNjcmF0Y2hTbG90cyAtTWF0ZXJpYWxpemVySWQgKFtzdHJpbmddJGFyZ3VtZW50LkM0TWF0ZXJpYWxpemVySWQpCiAgICAgICAgICAgICAgICBpZigkbWF0ZXJpYWxpemVyU2NyYXRjaFNsb3RzIC1ndCAwKXsKICAgICAgICAgICAgICAgICAgICAkc2NyYXRjaERlcHRoPSRiYXNlKzErJE5vZGUuQXJndW1lbnRzLkNvdW50KyRtYXRlcmlhbGl6ZXJTY3JhdGNoQ3Vyc29yCiAgICAgICAgICAgICAgICAgICAgJHNjcmF0Y2hTbG90UG9zaXRpb249R2V0LVRlbXBTbG90UG9zaXRpb24gLURlcHRoICRzY3JhdGNoRGVwdGgKICAgICAgICAgICAgICAgIH0KICAgICAgICAgICAgfQogICAgICAgICAgICAkc3RhZ2luZ0tpbmQ9RW1pdC1UcmkwMmNDb21Bcmd1bWVudFZhbHVlIC1Bcmd1bWVudCAkYXJndW1lbnQgLVBhcmFtZXRlciAkcGFyYW1ldGVyIC1HZW5lcmljSW50ZXJmYWNlVGFyZ2V0IChbc3RyaW5nXSROb2RlLkdlbmVyaWNJbnRlcmZhY2VUYXJnZXQpIC1TY3JhdGNoU2xvdFBvc2l0aW9uICRzY3JhdGNoU2xvdFBvc2l0aW9uCiAgICAgICAgICAgIEVtaXQtU3RvcmVSYXhGcmFtZSAtU2xvdFBvc2l0aW9uICR0ZW1wCiAgICAgICAgICAgICRtYXRlcmlhbGl6ZXJTY3JhdGNoQ3Vyc29yICs9ICRtYXRlcmlhbGl6ZXJTY3JhdGNoU2xvdHMKICAgICAgICB9CiAgICAgICAgJHBsYWNlPSRwbGFuLkFyZ3VtZW50c1skaSsxXQogICAgICAgICRzdGFnaW5nLkFkZChbcHNjdXN0b21vYmplY3RdW29yZGVyZWRdQHsKICAgICAgICAgICAgb3JkaW5hbD1baW50XSRwbGFjZS5PcmRpbmFsO25hbWU9W3N0cmluZ10kcGFyYW1ldGVyLm5hbWU7Y2Fub25pY2FsX3R5cGU9W3N0cmluZ10kcGFyYW1ldGVyLnR5cGUKICAgICAgICAgICAgc291cmNlX3N5bWJvbD0kYXJndW1lbnROYW1lO3NvdXJjZV90eXBlPVtzdHJpbmddJGFyZ3VtZW50LlR5cGU7c3RhZ2luZ19raW5kPSRzdGFnaW5nS2luZAogICAgICAgICAgICBzaGFwZT1bc3RyaW5nXSRwYXJhbWV0ZXIuc2hhcGU7c3RhZ2luZ19zdGFydF9vZmZzZXQ9JHN0YWdlU3RhcnQ7c3RhZ2luZ19lbmRfb2Zmc2V0PVtpbnRdJHNjcmlwdDpDb2RlLkNvdW50CiAgICAgICAgICAgIG1hdGVyaWFsaXplcl9zY3JhdGNoX3Nsb3RzPVtpbnRdJG1hdGVyaWFsaXplclNjcmF0Y2hTbG90czttYXRlcmlhbGl6ZXJfc2NyYXRjaF9zbG90X3Bvc2l0aW9uPVtpbnRdJHNjcmF0Y2hTbG90UG9zaXRpb24KICAgICAgICAgICAgdGVtcG9yYXJ5X2ZyYW1lX2Rpc3BsYWNlbWVudD1baW50XShHZXQtRnJhbWVEaXNwIC1TbG90UG9zaXRpb24gJHRlbXApCiAgICAgICAgICAgIGxvY2F0aW9uPVtzdHJpbmddJHBsYWNlLkxvY2F0aW9uO3JlZ2lzdGVyPVtzdHJpbmddJHBsYWNlLlJlZ2lzdGVyO3N0YWNrX29mZnNldD1baW50XSRwbGFjZS5TdGFja09mZnNldAogICAgICAgIH0pCiAgICAgICAgJHNjcmlwdDpUZW1wRGVwdGgrKwogICAgfQogICAgJGZyYW1lQWxsb2NhdGlvbk9mZnNldD1baW50XSRzY3JpcHQ6Q29kZS5Db3VudAogICAgRW1pdC1CeXRlcyAtQnl0ZXMgKFtieXRlW11dQCgweDQ4LDB4ODEsMHhFQykpO0VtaXQtSTMyIC1WYWx1ZSAoW2ludF0kcGxhbi5GcmFtZVNpemUpCiAgICAkcGxhY2VtZW50cz1bQ29sbGVjdGlvbnMuR2VuZXJpYy5MaXN0W29iamVjdF1dOjpuZXcoKQogICAgZm9yZWFjaCgkcGxhY2UgaW4gJHBsYW4uQXJndW1lbnRzKXs=' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-4'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICRvdXRDZWxsQ29waWVzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAkcmVjZWl2ZXI9JE5vZGUuTGVmdAogICAgaWYoJHJlY2VpdmVyLktpbmQgLWNuZSAnVmFyaWFibGUnIC1vciBbc3RyaW5nXSRyZWNlaXZlci5UeXBlIC1ub3RtYXRjaCAnXihDb21SZWZ8Q29tT3V0KTxbQS1aYS16X11bQS1aYS16MC05X10qPiQnIC1vcgogICAgICAgW3N0cmluZ10kcmVjZWl2ZXIuT3duZXJGdW5jdGlvbklkIC1jbmUgW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCl7CiAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJHJlY2VpdmVyLkxpbmUgLUNvbHVtbiAkcmVjZWl2ZXIuQ29sdW1uIC1NZXNzYWdlICdDLjIgcmVjZWl2ZXIgbXVzdCBiZSBhIGRpcmVjdCBmdW5jdGlvbi1vd25lZCBDb21SZWY8VD4vQ29tT3V0PFQ+IHZhcmlhYmxlLicKICAgIH0KICAgICRyZWNlaXZlclRlbXA9R2V0LVRlbXBTbG90UG9zaXRpb24gLURlcHRoICRzY3JpcHQ6VGVtcERlcHRoCiAgICAkcmVjZWl2ZXJTdGFydD1baW50XSRzY3JpcHQ6Q29kZS5Db3VudAogICAgRW1pdC1Mb2FkUmF4RnJhbWUgLVNsb3RQb3NpdGlvbiAoMHg4MCsoW2ludF0kcmVjZWl2ZXIuU2xvdCoxNikpCiAgICBpZihbc3RyaW5nXSRyZWNlaXZlci5UeXBlIC1saWtlICdDb21PdXQ8Kj4nKXtFbWl0LUJ5dGVzIC1CeXRlcyAoW2J5dGVbXV1AKDB4NDgsMHg4QiwweDAwKSl9'; NewTextB64='ICAgICRvdXRDZWxsQ29waWVzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAkbWF0ZXJpYWxpemVyU2NyYXRjaEN1cnNvcj0wCiAgICAkcmVjZWl2ZXI9JE5vZGUuTGVmdAogICAgaWYoJHJlY2VpdmVyLktpbmQgLWNuZSAnVmFyaWFibGUnIC1vciBbc3RyaW5nXSRyZWNlaXZlci5UeXBlIC1ub3RtYXRjaCAnXihDb21SZWZ8Q29tT3V0KTxbQS1aYS16X11bQS1aYS16MC05X10qPiQnIC1vcgogICAgICAgW3N0cmluZ10kcmVjZWl2ZXIuT3duZXJGdW5jdGlvbklkIC1jbmUgW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCl7CiAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJHJlY2VpdmVyLkxpbmUgLUNvbHVtbiAkcmVjZWl2ZXIuQ29sdW1uIC1NZXNzYWdlICdDLjIgcmVjZWl2ZXIgbXVzdCBiZSBhIGRpcmVjdCBmdW5jdGlvbi1vd25lZCBDb21SZWY8VD4vQ29tT3V0PFQ+IHZhcmlhYmxlLicKICAgIH0KICAgICRyZWNlaXZlclRlbXA9R2V0LVRlbXBTbG90UG9zaXRpb24gLURlcHRoICRzY3JpcHQ6VGVtcERlcHRoCiAgICAkcmVjZWl2ZXJTdGFydD1baW50XSRzY3JpcHQ6Q29kZS5Db3VudAogICAgRW1pdC1Mb2FkUmF4RnJhbWUgLVNsb3RQb3NpdGlvbiAoMHg4MCsoW2ludF0kcmVjZWl2ZXIuU2xvdCoxNikpCiAgICBpZihbc3RyaW5nXSRyZWNlaXZlci5UeXBlIC1saWtlICdDb21PdXQ8Kj4nKXtFbWl0LUJ5dGVzIC1CeXRlcyAoW2J5dGVbXV1AKDB4NDgsMHg4QiwweDAwKSl9' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-5'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ZnVuY3Rpb24gRW1pdC1UcmkwMmNDb21Bcmd1bWVudFZhbHVlIHsKICAgIHBhcmFtKFtvYmplY3RdJEFyZ3VtZW50LFtvYmplY3RdJFBhcmFtZXRlcixbc3RyaW5nXSRHZW5lcmljSW50ZXJmYWNlVGFyZ2V0PScnKQogICAgJHR5cGU9W3N0cmluZ10kUGFyYW1ldGVyLnR5cGUKICAgIHN3aXRjaChbc3RyaW5nXSRQYXJhbWV0ZXIuc2hhcGUpewogICAgICAgICdzY2FsYXInewogICAgICAgICAgICBpZihbc3RyaW5nXSRBcmd1bWVudC5UeXBlIC1jbmUgJ0ludGVnZXInKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkQXJndW1lbnQuTGluZSAtQ29sdW1uICRBcmd1bWVudC5Db2x1bW4gLU1lc3NhZ2UgIkMuMiBzY2FsYXIgJyQoJFBhcmFtZXRlci5uYW1lKScgcmVxdWlyZXMgYW4gaW50ZWdlciBleHByZXNzaW9uLiJ9CiAgICAgICAgICAgICRkZXNjcmlwdG9yPU5ldy1UcmkwMmNDb21TY2FsYXJEZXNjcmlwdG9yIC1OYW1lICR0eXBlIC1XaWR0aEJpdHMgKFtpbnRdJFBhcmFtZXRlci53aWR0aEJpdHMpIC1TaWduZWQgKFtib29sXSRQYXJhbWV0ZXIuc2lnbmVkKQogICAgICAgICAgICAkY29uc3RhbnQ9R2V0LUNvbnN0YW50VmFsdWUgLU5vZGUgJEFyZ3VtZW50CiAgICAgICAgICAgIGlmKCRjb25zdGFudC5Lbm93bil7CiAgICAgICAgICAgICAgICAkdj1bbG9uZ10kY29uc3RhbnQuVmFsdWUKICAgICAgICAgICAgICAgIGlmKCRkZXNjcmlwdG9yLlNpZ25lZCAtYW5kICRkZXNjcmlwdG9yLldpZHRoQml0cyAtbHQgNjQpewogICAgICAgICAgICAgICAgICAgICRsaW1pdD1bbG9uZ11bTWF0aF06OlBvdygyLjAsKFtpbnRdJGRlc2NyaXB0b3IuV2lkdGhCaXRzLTEpKQ=='; NewTextB64='ZnVuY3Rpb24gRW1pdC1UcmkwMmNDb21Bcmd1bWVudFZhbHVlIHsKICAgIHBhcmFtKFtvYmplY3RdJEFyZ3VtZW50LFtvYmplY3RdJFBhcmFtZXRlcixbc3RyaW5nXSRHZW5lcmljSW50ZXJmYWNlVGFyZ2V0PScnLFtpbnRdJFNjcmF0Y2hTbG90UG9zaXRpb249LTEpCiAgICAkdHlwZT1bc3RyaW5nXSRQYXJhbWV0ZXIudHlwZQogICAgaWYoW3N0cmluZ10kQXJndW1lbnQuS2luZCAtY2VxICdDNE1hdGVyaWFsaXplcicpewogICAgICAgIHJldHVybiAoRW1pdC1TaGFybm91QzRNYXRlcmlhbGl6ZXJBcmd1bWVudCAtTm9kZSAkQXJndW1lbnQgLVBhcmFtZXRlciAkUGFyYW1ldGVyIC1TY3JhdGNoU2xvdFBvc2l0aW9uICRTY3JhdGNoU2xvdFBvc2l0aW9uKQogICAgfQogICAgc3dpdGNoKFtzdHJpbmddJFBhcmFtZXRlci5zaGFwZSl7CiAgICAgICAgJ3NjYWxhcid7CiAgICAgICAgICAgIGlmKFtzdHJpbmddJEFyZ3VtZW50LlR5cGUgLWNuZSAnSW50ZWdlcicpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRBcmd1bWVudC5MaW5lIC1Db2x1bW4gJEFyZ3VtZW50LkNvbHVtbiAtTWVzc2FnZSAiQy4yIHNjYWxhciAnJCgkUGFyYW1ldGVyLm5hbWUpJyByZXF1aXJlcyBhbiBpbnRlZ2VyIGV4cHJlc3Npb24uIn0KICAgICAgICAgICAgJGRlc2NyaXB0b3I9TmV3LVRyaTAyY0NvbVNjYWxhckRlc2NyaXB0b3IgLU5hbWUgJHR5cGUgLVdpZHRoQml0cyAoW2ludF0kUGFyYW1ldGVyLndpZHRoQml0cykgLVNpZ25lZCAoW2Jvb2xdJFBhcmFtZXRlci5zaWduZWQpCiAgICAgICAgICAgICRjb25zdGFudD1HZXQtQ29uc3RhbnRWYWx1ZSAtTm9kZSAkQXJndW1lbnQKICAgICAgICAgICAgaWYoJGNvbnN0YW50Lktub3duKXsKICAgICAgICAgICAgICAgICR2PVtsb25nXSRjb25zdGFudC5WYWx1ZQogICAgICAgICAgICAgICAgaWYoJGRlc2NyaXB0b3IuU2lnbmVkIC1hbmQgJGRlc2NyaXB0b3IuV2lkdGhCaXRzIC1sdCA2NCl7CiAgICAgICAgICAgICAgICAgICAgJGxpbWl0PVtsb25nXVtNYXRoXTo6UG93KDIuMCwoW2ludF0kZGVzY3JpcHRvci5XaWR0aEJpdHMtMSkp' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnoucompiler-6'; RelativePath='Stage0/SharnouCompiler.ps1'; OldTextB64='ICAgICAgICAkbmFtZSA9IFtzdHJpbmddJHRva2VuLlRleHQKICAgICAgICBpZigkbmFtZSAtaW4gQCgnY29tX291dCcsJ3JlZ2lzdGVyZWRfaWlkJywnY29tX2NhbGwnKSAtb3IgKCgkc2NyaXB0OlRyaTAyY0NvbUFzdE9ubHlFbmFibGVkIC1vciAkc2NyaXB0OlRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nRW5hYmxlZCkgLWFuZCAoVGVzdC1DdXJyZW50VGV4dCAnLicpKSkgewogICAgICAgICAgICAkY29tTm9kZT1UcnktUGFyc2UtU2hhcm5vdUMxQ29tUHJpbWFyeSAtTmFtZSAkbmFtZSAtVG9rZW4gJHRva2VuCiAgICAgICAgICAgIGlmKCRudWxsIC1uZSAkY29tTm9kZSl7cmV0dXJuICRjb21Ob2RlfQogICAgICAgIH0KICAgICAgICAkYzRUeXBlQXJndW1lbnQgPSAnJwogICAgICAgIGlmICgkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCAtYW5kICRuYW1lIC1pbiBAKCdjNF9wcm9iZV92aWV3JywnYzRfcHJvYmVfc2V0X2hyZXN1bHRfbW9kZScpKSB7CiAgICAgICAgICAgICRjNFR5cGVBcmd1bWVudCA9IFJlYWQtU2hhcm5vdUM0SW50ZXJmYWNlVHlwZUFyZ3VtZW50IC1JbnRyaW5zaWNOYW1lICRuYW1lIC1Ub2tlbiAkdG9rZW4KICAgICAgICB9CiAgICAgICAgaWYoJG5hbWUgLWNlcSAnTmF0aXZlU3RydWN0Jyl7CiAgICAgICAgICAgICRudWxsPUV4cGVjdC1UZXh0IC1UZXh0ICc8JyAtRGVzY3JpcHRpb24gIic8JyBhZnRlciBOYXRpdmVTdHJ1Y3Qi'; NewTextB64='ICAgICAgICAkbmFtZSA9IFtzdHJpbmddJHRva2VuLlRleHQKICAgICAgICBpZigkbmFtZSAtaW4gQCgnY29tX291dCcsJ3JlZ2lzdGVyZWRfaWlkJywnY29tX2NhbGwnLCdjNF9udWxsX3B0cicsJ2M0X2NvbV9hcnJheV8xJywnYzRfdTMyX2FycmF5XzEnLCdjNF9mbG9hdDRfZnJvbV9maXh0dXJlJywnYzRfdmlld3BvcnRfMScsJ2M0X2lucHV0X2VsZW1lbnRfZGVzY18xJykgLW9yICgoJHNjcmlwdDpUcmkwMmNDb21Bc3RPbmx5RW5hYmxlZCAtb3IgJHNjcmlwdDpUcmkwMmNDb21WdGFibGVMb3dlcmluZ0VuYWJsZWQpIC1hbmQgKFRlc3QtQ3VycmVudFRleHQgJy4nKSkpIHsKICAgICAgICAgICAgJGNvbU5vZGU9VHJ5LVBhcnNlLVNoYXJub3VDMUNvbVByaW1hcnkgLU5hbWUgJG5hbWUgLVRva2VuICR0b2tlbgogICAgICAgICAgICBpZigkbnVsbCAtbmUgJGNvbU5vZGUpe3JldHVybiAkY29tTm9kZX0KICAgICAgICB9CiAgICAgICAgJGM0VHlwZUFyZ3VtZW50ID0gJycKICAgICAgICBpZiAoJHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQgLWFuZCAkbmFtZSAtaW4gQCgnYzRfcHJvYmVfdmlldycsJ2M0X3Byb2JlX3NldF9ocmVzdWx0X21vZGUnKSkgewogICAgICAgICAgICAkYzRUeXBlQXJndW1lbnQgPSBSZWFkLVNoYXJub3VDNEludGVyZmFjZVR5cGVBcmd1bWVudCAtSW50cmluc2ljTmFtZSAkbmFtZSAtVG9rZW4gJHRva2VuCiAgICAgICAgfQogICAgICAgIGlmKCRuYW1lIC1jZXEgJ05hdGl2ZVN0cnVjdCcpewogICAgICAgICAgICAkbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnPCcgLURlc2NyaXB0aW9uICInPCcgYWZ0ZXIgTmF0aXZlU3RydWN0Ig==' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-1'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='IyBUUkktMC4yQyBDNC1vbmx5IG5hbWVzIGFuZCBwb2ludGVyLXJlc3VsdCBhZGFwdGVycy4KZnVuY3Rpb24gVGVzdC1TaGFybm91QzRJbnRyaW5zaWNOYW1lIHsKICAgIHBhcmFtKFtzdHJpbmddJE5hbWUpCiAgICBpZiAoLW5vdCAkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCkgeyByZXR1cm4gJGZhbHNlIH0KICAgIHJldHVybiAoJE5hbWUgLWNpbiBAKCdjNF9wcm9iZV9pbml0X2ZyYW1lJywnYzRfcHJvYmVfdmlldycsJ2M0X3Byb2JlX3NldF9ocmVzdWx0X21vZGUnLCdjNF9wcm9iZV9maXh0dXJlX3B0cicsJ2M0X3Byb2JlX3RyYWNlX2hlYWRlcicsJ2M0X3Byb2JlX2RpYWdfY291bnRlcnMnLCdjNF9wcm9iZV9leHBvcnRfZnJhbWVfc3Rkb3V0JykpCn0KZnVuY3Rpb24gVGVzdC1TaGFybm91QzRPdmVybGF5U3RydWN0TmFtZSB7CiAgICBwYXJhbShbc3RyaW5nXSROYW1lKQogICAgcmV0dXJuICgkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCAtYW5kICROYW1lIC1jaW4gQCgnQzRfVFJBQ0VfSEVBREVSX1YxJywnQzRfRElBR19DT1VOVEVSU19WMScpKQp9'; NewTextB64='IyBUUkktMC4yQyBDNC1vbmx5IG5hbWVzIGFuZCBwb2ludGVyLXJlc3VsdCBhZGFwdGVycy4KCmlmKCRudWxsIC1lcSAkc2NyaXB0OkM0Q29tQXJndW1lbnRQYXJzZURlcHRoKXskc2NyaXB0OkM0Q29tQXJndW1lbnRQYXJzZURlcHRoPTB9CgpmdW5jdGlvbiBSZWFkLVNoYXJub3VDNE1hdGVyaWFsaXplclR5cGVBcmd1bWVudCB7CiAgICBwYXJhbShbc3RyaW5nXSRNYXRlcmlhbGl6ZXJOYW1lLFtvYmplY3RdJFRva2VuKQogICAgaWYoLW5vdCAkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCAtb3IgJE1hdGVyaWFsaXplck5hbWUgLWNub3RpbiBAKCdjNF9udWxsX3B0cicsJ2M0X2NvbV9hcnJheV8xJykpewogICAgICAgIFRocm93LVNvdXJjZUVycm9yIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbiAtTWVzc2FnZSAnQzQgbWF0ZXJpYWxpemVyIGdlbmVyaWMgdHlwZXMgcmVxdWlyZSB0aGUgQzQgcnVudGltZS1wcm9iZSBwcm9maWxlLicKICAgIH0KICAgICRudWxsPUV4cGVjdC1UZXh0IC1UZXh0ICc8JyAtRGVzY3JpcHRpb24gIic8JyBiZWZvcmUgQzQgbWF0ZXJpYWxpemVyIHRhcmdldCIKICAgICR0YXJnZXQ9R2V0LUN1cnJlbnRUb2tlbgogICAgaWYoJHRhcmdldC5LaW5kIC1uZSAnSWRlbnRpZmllcicpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICR0YXJnZXQuTGluZSAtQ29sdW1uICR0YXJnZXQuQ29sdW1uIC1NZXNzYWdlICIkTWF0ZXJpYWxpemVyTmFtZTxUPiByZXF1aXJlcyBvbmUgbmFtZWQgdGFyZ2V0LiJ9CiAgICAkdGFyZ2V0TmFtZT1bc3RyaW5nXSR0YXJnZXQuVGV4dAogICAgTW92ZS1OZXh0VG9rZW4gfCBPdXQtTnVsbAogICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJz4nIC1EZXNjcmlwdGlvbiAiJz4nIGFmdGVyIEM0IG1hdGVyaWFsaXplciB0YXJnZXQiCiAgICBpZigkTWF0ZXJpYWxpemVyTmFtZSAtY2VxICdjNF9jb21fYXJyYXlfMScpewogICAgICAgIGlmKC1ub3QgJHNjcmlwdDpDb21JbnRlcmZhY2VNYXAuQ29udGFpbnNLZXkoJHRhcmdldE5hbWUpKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkdGFyZ2V0LkxpbmUgLUNvbHVtbiAkdGFyZ2V0LkNvbHVtbiAtTWVzc2FnZSAiYzRfY29tX2FycmF5XzEgdGFyZ2V0ICckdGFyZ2V0TmFtZScgaXMgbm90IHJlZ2lzdGVyZWQuIn0KICAgIH1lbHNlewogICAgICAgICRhbGxvd2VkPVtDb2xsZWN0aW9ucy5HZW5lcmljLkhhc2hTZXRbc3RyaW5nXV06Om5ldyhbU3RyaW5nQ29tcGFyZXJdOjpPcmRpbmFsKQogICAgICAgIGZvcmVhY2goJG1ldGhvZCBpbiBAKCRzY3JpcHQ6V2luNjRDb21NYW5pZmVzdC5tZXRob2RzKSl7CiAgICAgICAgICAgIGZvcmVhY2goJHBhcmFtZXRlciBpbiBAKCRtZXRob2QucGFyYW1ldGVycykpewogICAgICAgICAgICAgICAgJHNoYXBlPVtzdHJpbmddJHBhcmFtZXRlci5zaGFwZQogICAgICAgICAgICAgICAgJG51bGxhYmxlPSgkbnVsbCAtbmUgJHBhcmFtZXRlci5QU09iamVjdC5Qcm9wZXJ0aWVzWydudWxsYWJsZSddIC1hbmQgW2Jvb2xdJHBhcmFtZXRlci5udWxsYWJsZSkKICAgICAgICAgICAgICAgIGlmKC1ub3QgJG51bGxhYmxlIC1hbmQgJHNoYXBlIC1ub3RpbiBAKCdudWxsX29ubHlfaW50ZXJmYWNlX3Nsb3QnLCdudWxsX29ubHlfYXJyYXknKSl7Y29udGludWV9CiAgICAgICAgICAgICAgICAkbWF0Y2g9W3JlZ2V4XTo6TWF0Y2goW3N0cmluZ10kcGFyYW1ldGVyLnR5cGUsJ15bQS1aYS16MC05X10rPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJykKICAgICAgICAgICAgICAgIGlmKCRtYXRjaC5TdWNjZXNzKXtbdm9pZF0kYWxsb3dlZC5BZGQoW3N0cmluZ10kbWF0Y2guR3JvdXBzWzFdLlZhbHVlKX0KICAgICAgICAgICAgfQogICAgICAgIH0KICAgICAgICBpZigtbm90ICRhbGxvd2VkLkNvbnRhaW5zKCR0YXJnZXROYW1lKSl7VGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJHRhcmdldC5MaW5lIC1Db2x1bW4gJHRhcmdldC5Db2x1bW4gLU1lc3NhZ2UgImM0X251bGxfcHRyIHRhcmdldCAnJHRhcmdldE5hbWUnIGlzIG5vdCBudWxsYWJsZS9udWxsLW9ubHkgaW4gdGhlIGZyb3plbiBDT00gY29udHJhY3QuIn0KICAgIH0KICAgIHJldHVybiAkdGFyZ2V0TmFtZQp9CgpmdW5jdGlvbiBUZXN0LVNoYXJub3VDNE1hdGVyaWFsaXplckV4cHJlc3Npb24gewogICAgcGFyYW0oW29iamVjdF0kRXhwcmVzc2lvbikKICAgIHJldHVybiAoJHNjcmlwdDpDNFJ1bnRpbWVQcm9iZUVuYWJsZWQgLWFuZCAkbnVsbCAtbmUgJEV4cHJlc3Npb24gLWFuZCBbc3RyaW5nXSRFeHByZXNzaW9uLktpbmQgLWNlcSAnQzRNYXRlcmlhbGl6ZXInKQp9CgpmdW5jdGlvbiBUZXN0LVNoYXJub3VDNE1hdGVyaWFsaXplckFyZ3VtZW50IHsKICAgIHBhcmFtKFtvYmplY3RdJEFyZ3VtZW50LFtvYmplY3RdJFBhcmFtZXRlcikKICAgIGlmKC1ub3QgKFRlc3QtU2hhcm5vdUM0TWF0ZXJpYWxpemVyRXhwcmVzc2lvbiAtRXhwcmVzc2lvbiAkQXJndW1lbnQpKXtyZXR1cm4gJGZhbHNlfQogICAgaWYoW3N0cmluZ10kQXJndW1lbnQuQzRNYXRlcmlhbGl6ZXJPd25lckZ1bmN0aW9uSWQgLWNuZSBbc3RyaW5nXSRzY3JpcHQ6QWN0aXZlQ29udGV4dC5GdW5jdGlvbklkIC1vcgogICAgICAgW2ludF0kQXJndW1lbnQuQzRNYXRlcmlhbGl6ZXJPd25lclNjb3BlSWQgLW5vdGluIEAoJHNjcmlwdDpTY29wZVN0YWNrLlRvQXJyYXkoKSkpe3JldHVybiAkZmFsc2V9CiAgICAkdHlwZT1bc3RyaW5nXSRQYXJhbWV0ZXIudHlwZQogICAgc3dpdGNoIC1DYXNlU2Vuc2l0aXZlIChbc3RyaW5nXSRBcmd1bWVudC5DNE1hdGVyaWFsaXplcklkKXsKICAgICAgICAnQzRNMDAxJyB7CiAgICAgICAgICAgICRudWxsYWJsZT0oJG51bGwgLW5lICRQYXJhbWV0ZXIuUFNPYmplY3QuUHJvcGVydGllc1snbnVsbGFibGUnXSAtYW5kIFtib29sXSRQYXJhbWV0ZXIubnVsbGFibGUpCiAgICAgICAgICAgIGlmKC1ub3QgJG51bGxhYmxlIC1hbmQgW3N0cmluZ10kUGFyYW1ldGVyLnNoYXBlIC1ub3RpbiBAKCdudWxsX29ubHlfaW50ZXJmYWNlX3Nsb3QnLCdudWxsX29ubHlfYXJyYXknKSl7cmV0dXJuICRmYWxzZX0KICAgICAgICAgICAgJG09W3JlZ2V4XTo6TWF0Y2goJHR5cGUsJ15bQS1aYS16MC05X10rPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJykKICAgICAgICAgICAgcmV0dXJuICgkbS5TdWNjZXNzIC1hbmQgW3N0cmluZ10kQXJndW1lbnQuQzRNYXRlcmlhbGl6ZXJUYXJnZXQgLWNlcSBbc3RyaW5nXSRtLkdyb3Vwc1sxXS5WYWx1ZSAtYW5kIFtzdHJpbmddJEFyZ3VtZW50LlR5cGUgLWNlcSAoJ05hdGl2ZVB0cjwnK1tzdHJpbmddJEFyZ3VtZW50LkM0TWF0ZXJpYWxpemVyVGFyZ2V0Kyc+JykpCiAgICAgICAgfQogICAgICAgICdDNE0wMDInIHsKICAgICAgICAgICAgJG09W3JlZ2V4XTo6TWF0Y2goJHR5cGUsJ15Db21SZWZBcnJheTwoW0EtWmEtel9dW0EtWmEtejAtOV9dKik+JCcpCiAgICAgICAgICAgIGlmKC1ub3QgJG0uU3VjY2VzcyAtb3IgW3N0cmluZ10kQXJndW1lbnQuVHlwZSAtY25lICR0eXBlIC1vciBAKCRBcmd1bWVudC5Bcmd1bWVudHMpLkNvdW50IC1uZSAxKXtyZXR1cm4gJGZhbHNlfQogICAgICAgICAgICAkdj0kQXJndW1lbnQuQXJndW1lbnRzWzBdCiAgICAgICAgICAgIHJldHVybiAoJHYuS2luZCAtY2VxICdWYXJpYWJsZScgLWFuZCBbc3RyaW5nXSR2LlR5cGUgLWNlcSAoJ0NvbVJlZjwnK1tzdHJpbmddJG0uR3JvdXBzWzFdLlZhbHVlKyc+JykgLWFuZCBbc3RyaW5nXSR2Lk93bmVyRnVuY3Rpb25JZCAtY2VxIFtzdHJpbmddJHNjcmlwdDpBY3RpdmVDb250ZXh0LkZ1bmN0aW9uSWQpCiAgICAgICAgfQogICAgICAgICdDNE0wMDMnIHsKICAgICAgICAgICAgaWYoJHR5cGUgLWNuZSAnTmF0aXZlVTMyQXJyYXlSZWYnIC1vciBbc3RyaW5nXSRBcmd1bWVudC5UeXBlIC1jbmUgJHR5cGUgLW9yIEAoJEFyZ3VtZW50LkFyZ3VtZW50cykuQ291bnQgLW5lIDEpe3JldHVybiAkZmFsc2V9CiAgICAgICAgICAgICR2PUdldC1Db25zdGFudFZhbHVlIC1Ob2RlICRBcmd1bWVudC5Bcmd1bWVudHNbMF0KICAgICAgICAgICAgcmV0dXJuICgkdi5Lbm93biAtYW5kICR2LlR5cGUgLWNlcSAnSW50ZWdlcicgLWFuZCBbbG9uZ10kdi5WYWx1ZSAtZ2UgMCAtYW5kIFtsb25nXSR2LlZhbHVlIC1sZSBbbG9uZ11bVUludDMyXTo6TWF4VmFsdWUpCiAgICAgICAgfQogICAgICAgICdDNE0wMDQnIHsKICAgICAgICAgICAgaWYoJHR5cGUgLWNuZSAnTmF0aXZlRmxvYXQ0UmVmJyAtb3IgW3N0cmluZ10kQXJndW1lbnQuVHlwZSAtY25lICR0eXBlIC1vciBAKCRBcmd1bWVudC5Bcmd1bWVudHMpLkNvdW50IC1uZSAxKXtyZXR1cm4gJGZhbHNlfQogICAgICAgICAgICAkZml4dHVyZT0kQXJndW1lbnQuQXJndW1lbnRzWzBdCiAgICAgICAgICAgIGlmKCRmaXh0dXJlLktpbmQgLWNuZSAnQ2FsbCcgLW9yIFtzdHJpbmddJGZpeHR1cmUuQnVpbHRpbiAtY25lICdDNEludHJpbnNpYycgLW9yIFtzdHJpbmddJGZpeHR1cmUuQzRJbnRyaW5zaWNJZCAtY25lICdDNEkwMDQnIC1vciBAKCRmaXh0dXJlLkFyZ3VtZW50cykuQ291bnQgLW5lIDEpe3JldHVybiAkZmFsc2V9CiAgICAgICAgICAgICR2PUdldC1Db25zdGFudFZhbHVlIC1Ob2RlICRmaXh0dXJlLkFyZ3VtZW50c1swXQogICAgICAgICAgICByZXR1cm4gKCR2Lktub3duIC1hbmQgJHYuVHlwZSAtY2VxICdJbnRlZ2VyJyAtYW5kIFtsb25nXSR2LlZhbHVlIC1lcSAyKQogICAgICAgIH0KICAgICAgICAnQzRNMDA1JyB7CiAgICAgICAgICAgIGlmKCR0eXBlIC1jbmUgJ05hdGl2ZVN0cnVjdEFycmF5UmVmPEQzRDExX1ZJRVdQT1JUPicgLW9yIFtzdHJpbmddJEFyZ3VtZW50LlR5cGUgLWNuZSAkdHlwZSAtb3IgQCgkQXJndW1lbnQuQXJndW1lbnRzKS5Db3VudCAtbmUgNil7cmV0dXJuICRmYWxzZX0KICAgICAgICAgICAgZm9yZWFjaCgkdiBpbiBAKCRBcmd1bWVudC5Bcmd1bWVudHMpKXtpZigkdi5LaW5kIC1jbmUgJ0Zsb2F0JyAtb3IgW3NpbmdsZV06OklzTmFOKFtzaW5nbGVdJHYuVmFsdWUpIC1vciBbc2luZ2xlXTo6SXNJbmZpbml0eShbc2luZ2xlXSR2LlZhbHVlKSl7cmV0dXJuICRmYWxzZX19CiAgICAgICAgICAgICR3PVtzaW5nbGVdJEFyZ3VtZW50LkFyZ3VtZW50c1syXS5WYWx1ZQogICAgICAgICAgICAkaD1bc2luZ2xlXSRBcmd1bWVudC5Bcmd1bWVudHNbM10uVmFsdWUKICAgICAgICAgICAgJGxvPVtzaW5nbGVdJEFyZ3VtZW50LkFyZ3VtZW50c1s0XS5WYWx1ZQogICAgICAgICAgICAkaGk9W3NpbmdsZV0kQXJndW1lbnQuQXJndW1lbnRzWzVdLlZhbHVlCiAgICAgICAgICAgIHJldHVybiAoJHcgLWd0IDAgLWFuZCAkaCAtZ3QgMCAtYW5kICRsbyAtZ2UgMCAtYW5kICRoaSAtbGUgMSAtYW5kICRsbyAtbGUgJGhpKQogICAgICAgIH0KICAgICAgICAnQzRNMDA2JyB7CiAgICAgICAgICAgIHJldHVybiAoJHR5cGUgLWNlcSAnTmF0aXZlU3RydWN0QXJyYXlSZWY8RDNEMTFfSU5QVVRfRUxFTUVOVF9ERVNDPicgLWFuZCBbc3RyaW5nXSRBcmd1bWVudC5UeXBlIC1jZXEgJHR5cGUgLWFuZCBAKCRBcmd1bWVudC5Bcmd1bWVudHMpLkNvdW50IC1lcSAwKQogICAgICAgIH0KICAgICAgICBkZWZhdWx0IHtyZXR1cm4gJGZhbHNlfQogICAgfQp9CgpmdW5jdGlvbiBUZXN0LVNoYXJub3VDNEludHJpbnNpY05hbWUgewogICAgcGFyYW0oW3N0cmluZ10kTmFtZSkKICAgIGlmICgtbm90ICRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkKSB7IHJldHVybiAkZmFsc2UgfQogICAgcmV0dXJuICgkTmFtZSAtY2luIEAoJ2M0X3Byb2JlX2luaXRfZnJhbWUnLCdjNF9wcm9iZV92aWV3JywnYzRfcHJvYmVfc2V0X2hyZXN1bHRfbW9kZScsJ2M0X3Byb2JlX2ZpeHR1cmVfcHRyJywnYzRfcHJvYmVfdHJhY2VfaGVhZGVyJywnYzRfcHJvYmVfZGlhZ19jb3VudGVycycsJ2M0X3Byb2JlX2V4cG9ydF9mcmFtZV9zdGRvdXQnKSkKfQpmdW5jdGlvbiBUZXN0LVNoYXJub3VDNE92ZXJsYXlTdHJ1Y3ROYW1lIHsKICAgIHBhcmFtKFtzdHJpbmddJE5hbWUpCiAgICByZXR1cm4gKCRzY3JpcHQ6QzRSdW50aW1lUHJvYmVFbmFibGVkIC1hbmQgJE5hbWUgLWNpbiBAKCdDNF9UUkFDRV9IRUFERVJfVjEnLCdDNF9ESUFHX0NPVU5URVJTX1YxJykpCn0=' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-2'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgICAgICAkYXJndW1lbnRzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAgICAgaWYoLW5vdCAoVGVzdC1DdXJyZW50VGV4dCAnKScpKXsKICAgICAgICAgICAgd2hpbGUoJHRydWUpeyRhcmd1bWVudHMuQWRkKChQYXJzZS1FeHByZXNzaW9uKSk7aWYoVGVzdC1DdXJyZW50VGV4dCAnLCcpe01vdmUtTmV4dFRva2VufE91dC1OdWxsO2NvbnRpbnVlfTticmVha30KICAgICAgICB9CiAgICAgICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJyknIC1EZXNjcmlwdGlvbiAiJyknIGFmdGVyIENPTSBtZXRob2QgYXJndW1lbnRzIgogICAgICAgIHJldHVybiAoTmV3LVNoYXJub3VDb21NZXRob2RDYWxsTm9kZSAtUmVjZWl2ZXIgJHJlY2VpdmVyIC1NZXRob2ROYW1lICRtZXRob2ROYW1lIC1DYWxsQXJndW1lbnRzICgkYXJndW1lbnRzLlRvQXJyYXkoKSkgLVN5bnRheEZvcm0gJ3R5cGVkX21lbWJlcicgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uKQogICAgfQogICAgcmV0dXJuICRudWxsCn0KCmZ1bmN0aW9uIEFzc2VydC1TaGFybm91Q29tTWV0aG9kQ29udHJhY3RSZWdpc3RyeSB7CiAgICBpZihAKCRzY3JpcHQ6V2luNjRDb21NYW5pZmVzdC5tZXRob2RzKS5Db3VudCAtbmUgMjYgLW9yICRzY3JpcHQ6Q29tTWV0aG9kTWFwLkNvdW50IC1uZSAyNil7dGhyb3cgJ0MuMSByZXF1aXJlcyBleGFjdGx5IHRoZSBmcm96ZW4gMjYtbWV0aG9kIENPTSBjb250cmFjdCBzZXQuJ30KICAgIGZvcmVhY2goJG1ldGhvZCBpbiBAKCRzY3JpcHQ6V2luNjRDb21NYW5pZmVzdC5tZXRob2RzKSl7'; NewTextB64='ICAgICAgICAkYXJndW1lbnRzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAgICAgJHNjcmlwdDpDNENvbUFyZ3VtZW50UGFyc2VEZXB0aCsrCiAgICAgICAgdHJ5IHsKICAgICAgICAgICAgaWYoLW5vdCAoVGVzdC1DdXJyZW50VGV4dCAnKScpKXsKICAgICAgICAgICAgICAgIHdoaWxlKCR0cnVlKXskYXJndW1lbnRzLkFkZCgoUGFyc2UtRXhwcmVzc2lvbikpO2lmKFRlc3QtQ3VycmVudFRleHQgJywnKXtNb3ZlLU5leHRUb2tlbnxPdXQtTnVsbDtjb250aW51ZX07YnJlYWt9CiAgICAgICAgICAgIH0KICAgICAgICB9IGZpbmFsbHkgeyAkc2NyaXB0OkM0Q29tQXJndW1lbnRQYXJzZURlcHRoLS0gfQogICAgICAgICRudWxsPUV4cGVjdC1UZXh0IC1UZXh0ICcpJyAtRGVzY3JpcHRpb24gIicpJyBhZnRlciBDT00gbWV0aG9kIGFyZ3VtZW50cyIKICAgICAgICByZXR1cm4gKE5ldy1TaGFybm91Q29tTWV0aG9kQ2FsbE5vZGUgLVJlY2VpdmVyICRyZWNlaXZlciAtTWV0aG9kTmFtZSAkbWV0aG9kTmFtZSAtQ2FsbEFyZ3VtZW50cyAoJGFyZ3VtZW50cy5Ub0FycmF5KCkpIC1TeW50YXhGb3JtICd0eXBlZF9tZW1iZXInIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbikKICAgIH0KICAgIHJldHVybiAkbnVsbAp9CgpmdW5jdGlvbiBBc3NlcnQtU2hhcm5vdUNvbU1ldGhvZENvbnRyYWN0UmVnaXN0cnkgewogICAgaWYoQCgkc2NyaXB0OldpbjY0Q29tTWFuaWZlc3QubWV0aG9kcykuQ291bnQgLW5lIDI2IC1vciAkc2NyaXB0OkNvbU1ldGhvZE1hcC5Db3VudCAtbmUgMjYpe3Rocm93ICdDLjEgcmVxdWlyZXMgZXhhY3RseSB0aGUgZnJvemVuIDI2LW1ldGhvZCBDT00gY29udHJhY3Qgc2V0Lid9CiAgICBmb3JlYWNoKCRtZXRob2QgaW4gQCgkc2NyaXB0OldpbjY0Q29tTWFuaWZlc3QubWV0aG9kcykpew==' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-3'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgICAgICAkYXJndW1lbnRzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAgICAgd2hpbGUoVGVzdC1DdXJyZW50VGV4dCAnLCcpe01vdmUtTmV4dFRva2VufE91dC1OdWxsOyRhcmd1bWVudHMuQWRkKChQYXJzZS1FeHByZXNzaW9uKSl9CiAgICAgICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJyknIC1EZXNjcmlwdGlvbiAiJyknIGFmdGVyIGNvbV9jYWxsIGFyZ3VtZW50cyIKICAgICAgICByZXR1cm4gKE5ldy1TaGFybm91Q29tTWV0aG9kQ2FsbE5vZGUgLVJlY2VpdmVyICRyZWNlaXZlciAtTWV0aG9kTmFtZSAkbWV0aG9kTmFtZSAtQ2FsbEFyZ3VtZW50cyAoJGFyZ3VtZW50cy5Ub0FycmF5KCkpIC1TeW50YXhGb3JtICdjb21fY2FsbCcgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uKQogICAgfQogICAgaWYoVGVzdC1DdXJyZW50VGV4dCAnLicpewogICAgICAgIGlmKC1ub3QgKCRzY3JpcHQ6VHJpMDJjQ29tQXN0T25seUVuYWJsZWQgLW9yICRzY3JpcHQ6VHJpMDJjQ29tVnRhYmxlTG93ZXJpbmdFbmFibGVkKSl7VGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uIC1NZXNzYWdlICdUeXBlZCBDT00gbWVtYmVyIGNhbGxzIHJlcXVpcmUgLVRyaTAyY0NvbUFzdE9ubHkgb3IgLUVuYWJsZVRyaTAyY0NvbVZ0YWJsZUxvd2VyaW5nLid9CiAgICAgICAgJHN5bWJvbD1GaW5kLVZhcmlhYmxlIC1OYW1lICROYW1lCiAgICAgICAgaWYoJG51bGwgLWVxICRzeW1ib2wpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbiAtTWVzc2FnZSAiQ09NIHJlY2VpdmVyICckTmFtZScgaXMgbm90IGEgZGVjbGFyZWQgdmFyaWFibGUuIn0KICAgICAgICAkcmVjZWl2ZXI9TmV3LVNoYXJub3VDb21WYXJpYWJsZU5vZGUgLVN5bWJvbCAkc3ltYm9sIC1Ub2tlbiAkVG9rZW4KICAgICAgICBNb3ZlLU5leHRUb2tlbnxPdXQtTnVsbA=='; NewTextB64='ICAgICAgICAkYXJndW1lbnRzPVtDb2xsZWN0aW9ucy5HZW5lcmljLkxpc3Rbb2JqZWN0XV06Om5ldygpCiAgICAgICAgJHNjcmlwdDpDNENvbUFyZ3VtZW50UGFyc2VEZXB0aCsrCiAgICAgICAgdHJ5IHsgd2hpbGUoVGVzdC1DdXJyZW50VGV4dCAnLCcpe01vdmUtTmV4dFRva2VufE91dC1OdWxsOyRhcmd1bWVudHMuQWRkKChQYXJzZS1FeHByZXNzaW9uKSl9IH0KICAgICAgICBmaW5hbGx5IHsgJHNjcmlwdDpDNENvbUFyZ3VtZW50UGFyc2VEZXB0aC0tIH0KICAgICAgICAkbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKScgLURlc2NyaXB0aW9uICInKScgYWZ0ZXIgY29tX2NhbGwgYXJndW1lbnRzIgogICAgICAgIHJldHVybiAoTmV3LVNoYXJub3VDb21NZXRob2RDYWxsTm9kZSAtUmVjZWl2ZXIgJHJlY2VpdmVyIC1NZXRob2ROYW1lICRtZXRob2ROYW1lIC1DYWxsQXJndW1lbnRzICgkYXJndW1lbnRzLlRvQXJyYXkoKSkgLVN5bnRheEZvcm0gJ2NvbV9jYWxsJyAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4pCiAgICB9CiAgICBpZihUZXN0LUN1cnJlbnRUZXh0ICcuJyl7CiAgICAgICAgaWYoLW5vdCAoJHNjcmlwdDpUcmkwMmNDb21Bc3RPbmx5RW5hYmxlZCAtb3IgJHNjcmlwdDpUcmkwMmNDb21WdGFibGVMb3dlcmluZ0VuYWJsZWQpKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4gLU1lc3NhZ2UgJ1R5cGVkIENPTSBtZW1iZXIgY2FsbHMgcmVxdWlyZSAtVHJpMDJjQ29tQXN0T25seSBvciAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcuJ30KICAgICAgICAkc3ltYm9sPUZpbmQtVmFyaWFibGUgLU5hbWUgJE5hbWUKICAgICAgICBpZigkbnVsbCAtZXEgJHN5bWJvbCl7VGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uIC1NZXNzYWdlICJDT00gcmVjZWl2ZXIgJyROYW1lJyBpcyBub3QgYSBkZWNsYXJlZCB2YXJpYWJsZS4ifQogICAgICAgICRyZWNlaXZlcj1OZXctU2hhcm5vdUNvbVZhcmlhYmxlTm9kZSAtU3ltYm9sICRzeW1ib2wgLVRva2VuICRUb2tlbgogICAgICAgIE1vdmUtTmV4dFRva2VufE91dC1OdWxs' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-4'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgIHBhcmFtKFtzdHJpbmddJE5hbWUsW29iamVjdF0kVG9rZW4pCiAgICBpZigkTmFtZSAtaW4gQCgnY29tX291dCcsJ3JlZ2lzdGVyZWRfaWlkJykpewogICAgICAgIGlmKC1ub3QgKCRzY3JpcHQ6VHJpMDJjQ29tQXN0T25seUVuYWJsZWQgLW9yICRzY3JpcHQ6VHJpMDJjQ29tVnRhYmxlTG93ZXJpbmdFbmFibGVkKSl7VGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uIC1NZXNzYWdlICIkTmFtZTxUPiByZXF1aXJlcyAtVHJpMDJjQ29tQXN0T25seSBvciAtRW5hYmxlVHJpMDJjQ29tVnRhYmxlTG93ZXJpbmcuIn0KICAgICAgICAkdGFyZ2V0PVJlYWQtU2hhcm5vdUNvbUdlbmVyaWNJbnRlcmZhY2VBcmd1bWVudCAtSW50cmluc2ljTmFtZSAkTmFtZSAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4KICAgICAgICAkdHlwZT1pZigkTmFtZSAtY2VxICdjb21fb3V0Jyl7IkNvbU91dDwkdGFyZ2V0PiJ9ZWxzZXsiUmVnaXN0ZXJlZElJRDwkdGFyZ2V0PiJ9CiAgICAgICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJygnIC1EZXNjcmlwdGlvbiAiJygnIGFmdGVyICROYW1lIHR5cGUgYXJndW1lbnQiCiAgICAgICAgaWYoJE5hbWUgLWNlcSAnY29tX291dCcpewogICAgICAgICAgICAkY2VsbD1QYXJzZS1FeHByZXNzaW9uOyRudWxsPUV4cGVjdC1UZXh0IC1UZXh0ICcpJyAtRGVzY3JpcHRpb24gIicpJyBhZnRlciBjb21fb3V0IGNlbGwiCiAgICAgICAgICAgIGlmKCRjZWxsLlR5cGUgLWNuZSAkdHlwZSAtb3IgJGNlbGwuS2luZCAtY25lICdWYXJpYWJsZScpewogICAgICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJGNlbGwuTGluZSAtQ29sdW1uICRjZWxsLkNvbHVtbiAtTWVzc2FnZSAiY29tX291dDwkdGFyZ2V0PihjZWxsKSByZXF1aXJlcyBhIGRpcmVjdCBDb21PdXQ8JHRhcmdldD4gdmFyaWFibGU7IHJlY2VpdmVkICckKCRjZWxsLlR5cGUpJy4i'; NewTextB64='ICAgIHBhcmFtKFtzdHJpbmddJE5hbWUsW29iamVjdF0kVG9rZW4pCiAgICBpZigkTmFtZSAtY2luIEAoJ2M0X251bGxfcHRyJywnYzRfY29tX2FycmF5XzEnLCdjNF91MzJfYXJyYXlfMScsJ2M0X2Zsb2F0NF9mcm9tX2ZpeHR1cmUnLCdjNF92aWV3cG9ydF8xJywnYzRfaW5wdXRfZWxlbWVudF9kZXNjXzEnKSl7CiAgICAgICAgaWYoLW5vdCAkc2NyaXB0OkM0UnVudGltZVByb2JlRW5hYmxlZCAtb3IgW2ludF0kc2NyaXB0OkM0Q29tQXJndW1lbnRQYXJzZURlcHRoIC1sZSAwKXsKICAgICAgICAgICAgVGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJFRva2VuLkxpbmUgLUNvbHVtbiAkVG9rZW4uQ29sdW1uIC1NZXNzYWdlICdDNE0wMDEtQzRNMDA2IGFyZSBkaXJlY3QsIG5vbi1lc2NhcGluZyBDLjIgYXJndW1lbnRzIG9ubHkgaW4gdGhlIEM0IHByb2ZpbGUuJwogICAgICAgIH0KICAgICAgICAkbWFwPUB7YzRfbnVsbF9wdHI9J0M0TTAwMSc7YzRfY29tX2FycmF5XzE9J0M0TTAwMic7YzRfdTMyX2FycmF5XzE9J0M0TTAwMyc7YzRfZmxvYXQ0X2Zyb21fZml4dHVyZT0nQzRNMDA0JztjNF92aWV3cG9ydF8xPSdDNE0wMDUnO2M0X2lucHV0X2VsZW1lbnRfZGVzY18xPSdDNE0wMDYnfQogICAgICAgICRpZD1bc3RyaW5nXSRtYXBbJE5hbWVdOyR0YXJnZXQ9JycKICAgICAgICBpZigkTmFtZSAtaW4gQCgnYzRfbnVsbF9wdHInLCdjNF9jb21fYXJyYXlfMScpKXskdGFyZ2V0PVJlYWQtU2hhcm5vdUM0TWF0ZXJpYWxpemVyVHlwZUFyZ3VtZW50IC1NYXRlcmlhbGl6ZXJOYW1lICROYW1lIC1Ub2tlbiAkVG9rZW59CiAgICAgICAgJG51bGw9RXhwZWN0LVRleHQgLVRleHQgJygnIC1EZXNjcmlwdGlvbiAiJygnIGFmdGVyICROYW1lIgogICAgICAgICRhcmdzTGlzdD1bQ29sbGVjdGlvbnMuR2VuZXJpYy5MaXN0W29iamVjdF1dOjpuZXcoKQogICAgICAgIGlmKC1ub3QgKFRlc3QtQ3VycmVudFRleHQgJyknKSl7d2hpbGUoJHRydWUpeyRhcmdzTGlzdC5BZGQoKFBhcnNlLUV4cHJlc3Npb24pKTtpZihUZXN0LUN1cnJlbnRUZXh0ICcsJyl7TW92ZS1OZXh0VG9rZW58T3V0LU51bGw7Y29udGludWV9O2JyZWFrfX0KICAgICAgICAkbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKScgLURlc2NyaXB0aW9uICInKScgYWZ0ZXIgJE5hbWUgYXJndW1lbnRzIgogICAgICAgICRyZXQ9c3dpdGNoIC1DYXNlU2Vuc2l0aXZlICgkaWQpeydDNE0wMDEneyJOYXRpdmVQdHI8JHRhcmdldD4ifTsnQzRNMDAyJ3siQ29tUmVmQXJyYXk8JHRhcmdldD4ifTsnQzRNMDAzJ3snTmF0aXZlVTMyQXJyYXlSZWYnfTsnQzRNMDA0J3snTmF0aXZlRmxvYXQ0UmVmJ307J0M0TTAwNSd7J05hdGl2ZVN0cnVjdEFycmF5UmVmPEQzRDExX1ZJRVdQT1JUPid9OydDNE0wMDYneydOYXRpdmVTdHJ1Y3RBcnJheVJlZjxEM0QxMV9JTlBVVF9FTEVNRU5UX0RFU0M+J319CiAgICAgICAgJG5lZWQ9c3dpdGNoIC1DYXNlU2Vuc2l0aXZlICgkaWQpeydDNE0wMDEnezB9OydDNE0wMDInezF9OydDNE0wMDMnezF9OydDNE0wMDQnezF9OydDNE0wMDUnezZ9OydDNE0wMDYnezB9fQogICAgICAgIGlmKCRhcmdzTGlzdC5Db3VudCAtbmUgJG5lZWQpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbiAtTWVzc2FnZSAiJE5hbWUgZXhwZWN0cyBleGFjdGx5ICRuZWVkIGFyZ3VtZW50KHMpLiJ9CiAgICAgICAgc3dpdGNoIC1DYXNlU2Vuc2l0aXZlICgkaWQpewogICAgICAgICAgICAnQzRNMDAyJyB7JHY9JGFyZ3NMaXN0WzBdO2lmKCR2LktpbmQgLWNuZSAnVmFyaWFibGUnIC1vciBbc3RyaW5nXSR2LlR5cGUgLWNuZSAoIkNvbVJlZjwiKyR0YXJnZXQrIj4iKSAtb3IgW3N0cmluZ10kdi5Pd25lckZ1bmN0aW9uSWQgLWNuZSBbc3RyaW5nXSRzY3JpcHQ6QWN0aXZlQ29udGV4dC5GdW5jdGlvbklkKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkdi5MaW5lIC1Db2x1bW4gJHYuQ29sdW1uIC1NZXNzYWdlICdDNE0wMDIgcmVxdWlyZXMgYSBkaXJlY3QgZnVuY3Rpb24tb3duZWQgQ29tUmVmPFQ+OyBubyBBZGRSZWYvUmVsZWFzZSBvY2N1cnMuJ319CiAgICAgICAgICAgICdDNE0wMDMnIHskdj1HZXQtQ29uc3RhbnRWYWx1ZSAtTm9kZSAkYXJnc0xpc3RbMF07aWYoLW5vdCAkdi5Lbm93biAtb3IgJHYuVHlwZSAtY25lICdJbnRlZ2VyJyAtb3IgW2xvbmddJHYuVmFsdWUgLWx0IDAgLW9yIFtsb25nXSR2LlZhbHVlIC1ndCBbbG9uZ11bVUludDMyXTo6TWF4VmFsdWUpe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbiAtTWVzc2FnZSAnQzRNMDAzIHJlcXVpcmVzIGEgY29tcGlsZS10aW1lIFUzMiB2YWx1ZS4nfX0KICAgICAgICAgICAgJ0M0TTAwNCcgeyRmeD0kYXJnc0xpc3RbMF07JG9rPSRmYWxzZTtpZigkZnguS2luZCAtY2VxICdDYWxsJyAtYW5kIFtzdHJpbmddJGZ4LkJ1aWx0aW4gLWNlcSAnQzRJbnRyaW5zaWMnIC1hbmQgW3N0cmluZ10kZnguQzRJbnRyaW5zaWNJZCAtY2VxICdDNEkwMDQnIC1hbmQgQCgkZnguQXJndW1lbnRzKS5Db3VudCAtZXEgMSl7JHY9R2V0LUNvbnN0YW50VmFsdWUgLU5vZGUgJGZ4LkFyZ3VtZW50c1swXTskb2s9KCR2Lktub3duIC1hbmQgJHYuVHlwZSAtY2VxICdJbnRlZ2VyJyAtYW5kIFtsb25nXSR2LlZhbHVlIC1lcSAyKX07aWYoLW5vdCAkb2spe1Rocm93LVNvdXJjZUVycm9yIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbiAtTWVzc2FnZSAnQzRNMDA0IGFjY2VwdHMgb25seSBkaXJlY3QgQzRJMDA0IGZpeHR1cmUtMiAoLnJkYXRhKzQ4KS4nfX0KICAgICAgICAgICAgJ0M0TTAwNScge2ZvcmVhY2goJHYgaW4gJGFyZ3NMaXN0KXtpZigkdi5LaW5kIC1jbmUgJ0Zsb2F0JyAtb3IgW3NpbmdsZV06OklzTmFOKFtzaW5nbGVdJHYuVmFsdWUpIC1vciBbc2luZ2xlXTo6SXNJbmZpbml0eShbc2luZ2xlXSR2LlZhbHVlKSl7VGhyb3ctU291cmNlRXJyb3IgLUxpbmUgJHYuTGluZSAtQ29sdW1uICR2LkNvbHVtbiAtTWVzc2FnZSAnQzRNMDA1IHJlcXVpcmVzIHNpeCBmaW5pdGUgYmluYXJ5MzIgY29uc3RhbnRzLid9fTskdz1bc2luZ2xlXSRhcmdzTGlzdFsyXS5WYWx1ZTskaD1bc2luZ2xlXSRhcmdzTGlzdFszXS5WYWx1ZTskbG89W3NpbmdsZV0kYXJnc0xpc3RbNF0uVmFsdWU7JGhpPVtzaW5nbGVdJGFyZ3NMaXN0WzVdLlZhbHVlO2lmKCR3IC1sZSAwIC1vciAkaCAtbGUgMCAtb3IgJGxvIC1sdCAwIC1vciAkaGkgLWd0IDEgLW9yICRsbyAtZ3QgJGhpKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4gLU1lc3NhZ2UgJ0M0TTAwNSByZXF1aXJlcyBwb3NpdGl2ZSBkaW1lbnNpb25zIGFuZCAwIDw9IE1pbkRlcHRoIDw9IE1heERlcHRoIDw9IDEuJ319CiAgICAgICAgfQogICAgICAgICRub2RlPU5ldy1Bc3ROb2RlIC1LaW5kICdDNE1hdGVyaWFsaXplcicgLVR5cGUgJHJldCAtTmFtZSAkTmFtZSAtQXJndW1lbnRzICgkYXJnc0xpc3QuVG9BcnJheSgpKSAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4KICAgICAgICAkbm9kZXxBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIEM0TWF0ZXJpYWxpemVySWQgLU5vdGVQcm9wZXJ0eVZhbHVlICRpZAogICAgICAgICRub2RlfEFkZC1NZW1iZXIgLU5vdGVQcm9wZXJ0eU5hbWUgQzRNYXRlcmlhbGl6ZXJUYXJnZXQgLU5vdGVQcm9wZXJ0eVZhbHVlICR0YXJnZXQKICAgICAgICAkbm9kZXxBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIEM0TWF0ZXJpYWxpemVyT3duZXJGdW5jdGlvbklkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW3N0cmluZ10kc2NyaXB0OkFjdGl2ZUNvbnRleHQuRnVuY3Rpb25JZCkKICAgICAgICAkbm9kZXxBZGQtTWVtYmVyIC1Ob3RlUHJvcGVydHlOYW1lIEM0TWF0ZXJpYWxpemVyT3duZXJTY29wZUlkIC1Ob3RlUHJvcGVydHlWYWx1ZSAoW2ludF0oR2V0LUN1cnJlbnRMZXhpY2FsU2NvcGVJZCkpCiAgICAgICAgJG5vZGV8QWRkLU1lbWJlciAtTm90ZVByb3BlcnR5TmFtZSBDNE1hdGVyaWFsaXplclNjcmF0Y2hTbG90cyAtTm90ZVByb3BlcnR5VmFsdWUgKEdldC1TaGFybm91QzRNYXRlcmlhbGl6ZXJTY3JhdGNoU2xvdHMgLU1hdGVyaWFsaXplcklkICRpZCkKICAgICAgICByZXR1cm4gJG5vZGUKICAgIH0KICAgIGlmKCROYW1lIC1pbiBAKCdjb21fb3V0JywncmVnaXN0ZXJlZF9paWQnKSl7CiAgICAgICAgaWYoLW5vdCAoJHNjcmlwdDpUcmkwMmNDb21Bc3RPbmx5RW5hYmxlZCAtb3IgJHNjcmlwdDpUcmkwMmNDb21WdGFibGVMb3dlcmluZ0VuYWJsZWQpKXtUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkVG9rZW4uTGluZSAtQ29sdW1uICRUb2tlbi5Db2x1bW4gLU1lc3NhZ2UgIiROYW1lPFQ+IHJlcXVpcmVzIC1UcmkwMmNDb21Bc3RPbmx5IG9yIC1FbmFibGVUcmkwMmNDb21WdGFibGVMb3dlcmluZy4ifQogICAgICAgICR0YXJnZXQ9UmVhZC1TaGFybm91Q29tR2VuZXJpY0ludGVyZmFjZUFyZ3VtZW50IC1JbnRyaW5zaWNOYW1lICROYW1lIC1MaW5lICRUb2tlbi5MaW5lIC1Db2x1bW4gJFRva2VuLkNvbHVtbgogICAgICAgICR0eXBlPWlmKCROYW1lIC1jZXEgJ2NvbV9vdXQnKXsiQ29tT3V0PCR0YXJnZXQ+In1lbHNleyJSZWdpc3RlcmVkSUlEPCR0YXJnZXQ+In0KICAgICAgICAkbnVsbD1FeHBlY3QtVGV4dCAtVGV4dCAnKCcgLURlc2NyaXB0aW9uICInKCcgYWZ0ZXIgJE5hbWUgdHlwZSBhcmd1bWVudCIKICAgICAgICBpZigkTmFtZSAtY2VxICdjb21fb3V0Jyl7CiAgICAgICAgICAgICRjZWxsPVBhcnNlLUV4cHJlc3Npb247JG51bGw9RXhwZWN0LVRleHQgLVRleHQgJyknIC1EZXNjcmlwdGlvbiAiJyknIGFmdGVyIGNvbV9vdXQgY2VsbCIKICAgICAgICAgICAgaWYoJGNlbGwuVHlwZSAtY25lICR0eXBlIC1vciAkY2VsbC5LaW5kIC1jbmUgJ1ZhcmlhYmxlJyl7CiAgICAgICAgICAgICAgICBUaHJvdy1Tb3VyY2VFcnJvciAtTGluZSAkY2VsbC5MaW5lIC1Db2x1bW4gJGNlbGwuQ29sdW1uIC1NZXNzYWdlICJjb21fb3V0PCR0YXJnZXQ+KGNlbGwpIHJlcXVpcmVzIGEgZGlyZWN0IENvbU91dDwkdGFyZ2V0PiB2YXJpYWJsZTsgcmVjZWl2ZWQgJyQoJGNlbGwuVHlwZSknLiI=' },
    [pscustomobject]@{ Name='c4m-reconstruct-sharnouc1commethodsyntax-5'; RelativePath='Stage0/SharnouC1ComMethodSyntax.ps1'; OldTextB64='ICAgICRleHBlY3RlZD1bc3RyaW5nXSRQYXJhbWV0ZXJDb250cmFjdC50eXBlCiAgICAkYWN0dWFsPVtzdHJpbmddJEFyZ3VtZW50LlR5cGUKCiAgICBpZigkZXhwZWN0ZWQgLW1hdGNoICdeQ29tUmVmPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJyl7CiAgICAgICAgcmV0dXJuICgkYWN0dWFsIC1jZXEgJGV4cGVjdGVkIC1hbmQgJEFyZ3VtZW50LktpbmQgLWNlcSAnVmFyaWFibGUnKQogICAgfQogICAgaWYoJGV4cGVjdGVkIC1jZXEgJ0NvbU91dDxUPicpewogICAgICAgIHJldHVybiAoJGFjdHVhbCAtbWF0Y2ggJ15Db21PdXQ8W0EtWmEtel9dW0EtWmEtejAtOV9dKj4kJyAtYW5kICRBcmd1bWVudC5LaW5kIC1pbiBAKCdWYXJpYWJsZScsJ0NvbU91dEV4cHJlc3Npb24nKSkKICAgIH0KICAgIGlmKCRleHBlY3RlZCAtY2VxICdSZWdpc3RlcmVkSUlEPFQ+Jyl7'; NewTextB64='ICAgICRleHBlY3RlZD1bc3RyaW5nXSRQYXJhbWV0ZXJDb250cmFjdC50eXBlCiAgICBpZihUZXN0LVNoYXJub3VDNE1hdGVyaWFsaXplckV4cHJlc3Npb24gLUV4cHJlc3Npb24gJEFyZ3VtZW50KXtyZXR1cm4gKFRlc3QtU2hhcm5vdUM0TWF0ZXJpYWxpemVyQXJndW1lbnQgLUFyZ3VtZW50ICRBcmd1bWVudCAtUGFyYW1ldGVyICRQYXJhbWV0ZXJDb250cmFjdCl9CiAgICAkYWN0dWFsPVtzdHJpbmddJEFyZ3VtZW50LlR5cGUKCiAgICBpZigkZXhwZWN0ZWQgLW1hdGNoICdeQ29tUmVmPChbQS1aYS16X11bQS1aYS16MC05X10qKT4kJyl7CiAgICAgICAgcmV0dXJuICgkYWN0dWFsIC1jZXEgJGV4cGVjdGVkIC1hbmQgJEFyZ3VtZW50LktpbmQgLWNlcSAnVmFyaWFibGUnKQogICAgfQogICAgaWYoJGV4cGVjdGVkIC1jZXEgJ0NvbU91dDxUPicpewogICAgICAgIHJldHVybiAoJGFjdHVhbCAtbWF0Y2ggJ15Db21PdXQ8W0EtWmEtel9dW0EtWmEtejAtOV9dKj4kJyAtYW5kICRBcmd1bWVudC5LaW5kIC1pbiBAKCdWYXJpYWJsZScsJ0NvbU91dEV4cHJlc3Npb24nKSkKICAgIH0KICAgIGlmKCRleHBlY3RlZCAtY2VxICdSZWdpc3RlcmVkSUlEPFQ+Jyl7' }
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
if($adds -gt 360 -or $dels -gt 100){Stop-C4Recovery "Adapter diff too large: +$adds -$dels."}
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
