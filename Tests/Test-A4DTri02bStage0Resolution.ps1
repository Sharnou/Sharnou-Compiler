[CmdletBinding()]
param(
    [Parameter()][string]$RepositoryRoot=(Split-Path -Parent $PSScriptRoot),
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [Parameter()][string]$ReportPath=(Join-Path $RepositoryRoot 'Build/TRI-0.2B/b4-stage0-resolution-report.json'),
    [switch]$SkipGitHeadCheck
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$RepositoryRoot=[IO.Path]::GetFullPath($RepositoryRoot)
$compilerPath=Join-Path $RepositoryRoot 'Stage0/SharnouCompiler.ps1'
$modulePath=Join-Path $RepositoryRoot 'Tools/SharnouWin64StructLayouts.psm1'
$manifestPath=Join-Path $RepositoryRoot 'Manifests/Win64D3D11StructLayouts.v1.json'
$schemaPath=Join-Path $RepositoryRoot 'Schemas/Native/Win64D3D11StructLayouts.v1.schema.json'
foreach($required in @($compilerPath,$modulePath,$manifestPath,$schemaPath)){
    if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "B.4 required source is missing: $required"}
}
if(-not $SkipGitHeadCheck){
    $head=(& git -C $RepositoryRoot rev-parse HEAD).Trim()
    if($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha){throw "B.4 exact-head mismatch: expected=$ExpectedHeadSha actual=$head"}
}
if(-not [Environment]::Is64BitOperatingSystem){throw 'B.4 Stage0 resolution tests require a Win64 runner.'}
$pwsh=(Get-Command pwsh.exe -ErrorAction Stop).Source
$script:B4PositiveCount=[int]0
$script:B4NegativeCount=[int]0
$script:CaseRecords=[Collections.Generic.List[object]]::new()
$script:PositiveFixtureRecords=[Collections.Generic.List[object]]::new()
$tempRoot=Join-Path ([IO.Path]::GetTempPath()) ('sharnou-tri02b-b4-'+[Guid]::NewGuid().ToString('N'))
$canonicalAuditPath=Join-Path (Split-Path -Parent $ReportPath) 'b4-struct-ast.json'
if(Test-Path -LiteralPath $canonicalAuditPath){Remove-Item -LiteralPath $canonicalAuditPath -Force}
New-Item -ItemType Directory -Path $tempRoot -Force|Out-Null
function Invoke-Stage0Fixture {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][string]$SourceText
    )
    $sourcePath=Join-Path $tempRoot ($Name+'.sharnou')
    $outputPath=Join-Path $tempRoot ($Name+'.exe')
    $stdoutPath=Join-Path $tempRoot ($Name+'.stdout.txt')
    $stderrPath=Join-Path $tempRoot ($Name+'.stderr.txt')
    $auditPath=$outputPath+'.tri02b-struct-ast.json'
    [IO.File]::WriteAllText($sourcePath,$SourceText,[Text.UTF8Encoding]::new($false))
    foreach($stale in @($outputPath,$auditPath,$stdoutPath,$stderrPath)){
        if(Test-Path -LiteralPath $stale){Remove-Item -LiteralPath $stale -Force}
    }
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$pwsh
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true
    $psi.RedirectStandardError=$true
    foreach($arg in @('-NoLogo','-NoProfile','-File',$compilerPath,'-Source',$sourcePath,'-Output',$outputPath,'-Tri02bStructAstOnly')){
        [void]$psi.ArgumentList.Add([string]$arg)
    }
    $psi.Environment['SHARNOU_EXACT_HEAD_SHA']=$ExpectedHeadSha
    $process=[Diagnostics.Process]::new()
    $process.StartInfo=$psi
    if(-not $process.Start()){throw "Unable to start child Stage0 process for fixture '$Name'."}
    $stdoutTask=$process.StandardOutput.ReadToEndAsync()
    $stderrTask=$process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $exitCode=[int]$process.ExitCode
    $stdout=$stdoutTask.GetAwaiter().GetResult()
    $stderr=$stderrTask.GetAwaiter().GetResult()
    $process.Dispose()
    [IO.File]::WriteAllText($stdoutPath,$stdout,[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($stderrPath,$stderr,[Text.UTF8Encoding]::new($false))
    return [pscustomobject]@{
        name=$Name;exit_code=$exitCode;source_path=$sourcePath;output_path=$outputPath
        audit_path=$auditPath;stdout=$stdout;stderr=$stderr
        output_exists=(Test-Path -LiteralPath $outputPath -PathType Leaf)
        audit_exists=(Test-Path -LiteralPath $auditPath -PathType Leaf)
    }
}
function Add-PositiveCase {
    param([string]$Name,[string]$SourceText,[int]$ExpectedSymbols)
    $run=Invoke-Stage0Fixture -Name $Name -SourceText $SourceText
    if($run.exit_code -ne 0){throw "B.4 positive fixture '$Name' failed (exit $($run.exit_code)): $($run.stderr) $($run.stdout)"}
    if($run.output_exists){throw "B.4 AST-only fixture '$Name' generated a PE image."}
    if(-not $run.audit_exists){throw "B.4 AST-only fixture '$Name' did not emit its required audit JSON."}
    $fixtureFile='b4-fixture-'+$Name+'.sharnou'
    $fixturePath=Join-Path (Split-Path -Parent $ReportPath) $fixtureFile
    Copy-Item -LiteralPath $run.source_path -Destination $fixturePath -Force
    $fixtureHash=(Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureSize=[long](Get-Item -LiteralPath $fixturePath).Length
    $script:PositiveFixtureRecords.Add([pscustomobject][ordered]@{file=$fixtureFile;size_bytes=$fixtureSize;sha256=$fixtureHash})
    $audit=Get-Content -LiteralPath $run.audit_path -Raw -Encoding UTF8|ConvertFrom-Json -Depth 80
    if($Name -ceq 'all_16_registered_layouts' -and $audit.sourceSha256 -cne $fixtureHash){
        throw 'B.4 AST audit source SHA-256 does not match its preserved positive fixture.'
    }
    if($audit.schema -cne 'sharnou.compiler.tri-0-2b-native-struct-ast.v1' -or
       $audit.contractVersion -ne 1 -or
       $audit.sourceCommit -cne $ExpectedHeadSha.ToLowerInvariant() -or
       $audit.semanticGate -cne 'PRE_EMISSION_B4' -or
       $audit.layoutRegistrySchema -cne 'sharnou.compiler.native-struct-layout-registry.v1' -or
       $audit.layoutRegistryLayoutCount -ne 16 -or
       $audit.rootTypeCount -ne 7 -or
       $audit.nestedTypeCount -ne 9 -or
       $audit.resolvedSymbolCount -ne $ExpectedSymbols -or
       $audit.pointerOnlyAbi -ne $true -or
       $audit.byValueAllowed -ne $false -or
       $audit.fieldProjectionEnabled -ne $false -or
       $audit.fieldLoadStoreLowering -ne $false -or
       $audit.executableImportActivation -ne $false -or
       $audit.machineCodeLowering -ne $false -or
       $audit.generatedPeImage -ne $false -or
       $audit.nativeRuntimeExecuted -ne $false){
        throw "B.4 AST audit for '$Name' violates its pre-emission or closed-layout invariants."
    }
    if(@($audit.symbols).Count -ne $ExpectedSymbols){throw "B.4 audit '$Name' symbol array count mismatch."}
    foreach($symbol in $audit.symbols){
        if($symbol.source_type -cne ("NativeStructRef<{0}>" -f $symbol.target_struct) -or
           $symbol.size_bytes -le 0 -or
           $symbol.alignment_bytes -notin @(1,2,4,8) -or
           $symbol.pointer_only_abi -ne $true -or
           $symbol.by_value_allowed -ne $false -or
           $symbol.binding_kind -cne 'parameter'){
            throw "B.4 audit symbol '$($symbol.symbol)' has invalid identity, extent, alignment or ABI policy."
        }
    }
    $script:B4PositiveCount=[int]$script:B4PositiveCount+1
    $script:CaseRecords.Add([pscustomobject][ordered]@{
        case=$Name;expected='PASS';actual='PASS';symbols=$ExpectedSymbols
        pe_generated=$false;field_access_lowered=$false
    })
    return $audit
}
function Add-NegativeCase {
    param([string]$Name,[string]$SourceText)
    $run=Invoke-Stage0Fixture -Name $Name -SourceText $SourceText
    if($run.exit_code -eq 0){throw "B.4 adversarial fixture '$Name' unexpectedly compiled."}
    if($run.output_exists){throw "B.4 adversarial fixture '$Name' unexpectedly produced a PE image."}
    if($run.audit_exists){throw "B.4 adversarial fixture '$Name' unexpectedly emitted a successful AST audit."}
    $detail=($run.stderr+[Environment]::NewLine+$run.stdout).Trim()
    $script:B4NegativeCount=[int]$script:B4NegativeCount+1
    $script:CaseRecords.Add([pscustomobject][ordered]@{
        case=$Name;expected='REJECT';actual='REJECT';exit_code=$run.exit_code
        diagnostic=if($detail.Length -gt 1200){$detail.Substring([Math]::Max(0,$detail.Length-1200))}else{$detail}
        pe_generated=$false;ast_audit_emitted=$false
    })
}
try{
    $layoutNames=@(
        'D3D11_BUFFER_DESC','D3D11_SUBRESOURCE_DATA','D3D11_TEXTURE2D_DESC',
        'D3D11_RENDER_TARGET_VIEW_DESC','D3D11_INPUT_ELEMENT_DESC','D3D11_VIEWPORT',
        'D3D11_MAPPED_SUBRESOURCE','DXGI_SAMPLE_DESC','D3D11_BUFFER_RTV','D3D11_TEX1D_RTV',
        'D3D11_TEX1D_ARRAY_RTV','D3D11_TEX2D_RTV','D3D11_TEX2D_ARRAY_RTV',
        'D3D11_TEX2DMS_RTV','D3D11_TEX2DMS_ARRAY_RTV','D3D11_TEX3D_RTV'
    )
    $positiveLines=[Collections.Generic.List[string]]::new()
    for($layoutIndex=[int]0;$layoutIndex -lt $layoutNames.Count;$layoutIndex=([int]$layoutIndex+1)){
        $positiveLines.Add(("fn resolve_{0:D2}(NativeStructRef<{1}> value) {{ return 0; }}" -f $layoutIndex,$layoutNames[$layoutIndex]))
    }
    $positiveSource=$positiveLines -join [Environment]::NewLine
    $positiveAudit=Add-PositiveCase -Name 'all_16_registered_layouts' -SourceText $positiveSource -ExpectedSymbols 16
    Copy-Item -LiteralPath (Join-Path $tempRoot 'all_16_registered_layouts.exe.tri02b-struct-ast.json') -Destination $canonicalAuditPath
    $expectedSizes=@{
        D3D11_BUFFER_DESC=@(24,4);D3D11_SUBRESOURCE_DATA=@(16,8);D3D11_TEXTURE2D_DESC=@(44,4);
        D3D11_RENDER_TARGET_VIEW_DESC=@(20,4);D3D11_INPUT_ELEMENT_DESC=@(32,8);D3D11_VIEWPORT=@(24,4);
        D3D11_MAPPED_SUBRESOURCE=@(16,8);DXGI_SAMPLE_DESC=@(8,4);D3D11_BUFFER_RTV=@(8,4);
        D3D11_TEX1D_RTV=@(4,4);D3D11_TEX1D_ARRAY_RTV=@(12,4);D3D11_TEX2D_RTV=@(4,4);
        D3D11_TEX2D_ARRAY_RTV=@(12,4);D3D11_TEX2DMS_RTV=@(4,4);D3D11_TEX2DMS_ARRAY_RTV=@(8,4);
        D3D11_TEX3D_RTV=@(12,4)
    }
    foreach($symbol in $positiveAudit.symbols){
        $expected=$expectedSizes[[string]$symbol.target_struct]
        if($null -eq $expected -or $symbol.size_bytes -ne $expected[0] -or $symbol.alignment_bytes -ne $expected[1]){
            throw "B.4 descriptor mismatch for '$($symbol.target_struct)': observed size/alignment $($symbol.size_bytes)/$($symbol.alignment_bytes)."
        }
    }
    $callBindingSource=@'
fn take_buffer(NativeStructRef<D3D11_BUFFER_DESC> value) { return 0; }
fn forward_buffer(NativeStructRef<D3D11_BUFFER_DESC> value) {
    let result = take_buffer(value);
    return result;
}
'@
    $null=Add-PositiveCase -Name 'typed_parameter_call_binding' -SourceText $callBindingSource -ExpectedSymbols 2

    $negativeCases=@(
        @{name='unknown_struct_identity';source='fn bad(NativeStructRef<D3D11_UNKNOWN_DESC> value) { return 0; }'},
        @{name='scalar_identity_not_struct';source='fn bad(NativeStructRef<I32> value) { return 0; }'},
        @{name='com_interface_not_struct';source='fn bad(NativeStructRef<ID3D11Device> value) { return 0; }'},
        @{name='root_struct_by_value_parameter';source='fn bad(D3D11_BUFFER_DESC value) { return 0; }'},
        @{name='nested_struct_by_value_parameter';source='fn bad(DXGI_SAMPLE_DESC value) { return 0; }'},
        @{name='structref_by_value_return';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { return value; }'},
        @{name='pointer_arithmetic_add';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { let result = value + 1; return result; }'},
        @{name='pointer_arithmetic_subtract';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { let result = value - 1; return result; }'},
        @{name='raw_void_pointer_parameter';source='fn bad(void* raw) { return 0; }'},
        @{name='raw_integer_cast';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { let result = (int)value; return result; }'},
        @{name='local_reference_copy';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { let copied = value; return 0; }'},
        @{name='field_store_not_enabled';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { value.ByteWidth = 1; return 0; }'},
        @{name='field_projection_not_enabled';source='fn bad(NativeStructRef<D3D11_BUFFER_DESC> value) { let result = value.ByteWidth; return result; }'},
        @{name='typed_call_mismatch';source='fn take_buffer(NativeStructRef<D3D11_BUFFER_DESC> value) { return 0; } fn bad(NativeStructRef<D3D11_TEXTURE2D_DESC> value) { let result = take_buffer(value); return result; }'},
        @{name='handle_identity_not_struct';source='fn bad(NativeStructRef<Handle> value) { return 0; }'},
        @{name='native_pointer_u8_not_struct';source='fn bad(NativeStructRef<NativePointer<U8>> value) { return 0; }'},
        @{name='native_pointer_i32_not_struct';source='fn bad(NativeStructRef<NativePointer<I32>> value) { return 0; }'},
        @{name='native_buffer_u8_not_struct';source='fn bad(NativeStructRef<NativeBuffer<U8>> value) { return 0; }'},
        @{name='com_ref_not_struct';source='fn bad(NativeStructRef<ComRef<ID3D11Device>> value) { return 0; }'},
        @{name='com_out_not_struct';source='fn bad(NativeStructRef<ComOut<ID3D11Device>> value) { return 0; }'}
    )
    foreach($case in $negativeCases){Add-NegativeCase -Name $case.name -SourceText $case.source}
    if($script:B4PositiveCount -ne 2 -or $script:B4NegativeCount -ne 20){throw "B.4 case-count mismatch: positive=$script:B4PositiveCount negative=$script:B4NegativeCount"}
    $report=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2b-stage0-resolution-tests.v1'
        candidate_commit=$ExpectedHeadSha.ToLowerInvariant()
        result='PASS_TRI_0_2B_B4_PRE_EMISSION_TYPE_RESOLUTION'
        positive_cases=$script:B4PositiveCount
        negative_cases=$script:B4NegativeCount
        total_cases=$script:B4PositiveCount+$script:B4NegativeCount
        resolved_layout_count=16
        resolved_symbol_count=18
        ast_audit_file='b4-struct-ast.json'
        ast_audit_sha256=(Get-FileHash -LiteralPath $canonicalAuditPath -Algorithm SHA256).Hash.ToLowerInvariant()
        positive_fixture_count=$script:PositiveFixtureRecords.Count
        positive_fixtures=@($script:PositiveFixtureRecords.ToArray())
        root_type_count=7
        nested_type_count=9
        all_registered_layouts_qualified=$true
        pointer_only_abi=$true
        by_value_allowed=$false
        field_projection_enabled=$false
        field_load_store_lowering=$false
        machine_code_lowering=$false
        generated_pe_image=$false
        native_runtime_executed=$false
        cases=@($script:CaseRecords.ToArray())
    }
    $parent=Split-Path -Parent $ReportPath
    New-Item -ItemType Directory -Path $parent -Force|Out-Null
    [IO.File]::WriteAllText($ReportPath,($report | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    $report|ConvertTo-Json -Depth 5
}
catch{
    Write-Host ("B.4 test harness fatal: {0}" -f $_.Exception.Message)
    Write-Host $_.InvocationInfo.PositionMessage
    if($_.ScriptStackTrace){Write-Host $_.ScriptStackTrace}
    throw
}
finally{
    if(Test-Path -LiteralPath $tempRoot){Remove-Item -LiteralPath $tempRoot -Recurse -Force}
}
