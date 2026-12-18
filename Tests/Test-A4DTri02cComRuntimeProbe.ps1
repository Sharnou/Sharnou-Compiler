[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ExpectedHeadSha,
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$ArtifactRoot = '',
    [switch]$ReplayArtifacts
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-File([string]$Path,[string]$Label) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing $Label : $Path" }
}
function Hash-File([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Read-Json([string]$Path) {
    Assert-File $Path 'JSON evidence'
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 100)
}
function Run-Python([string]$Python,[string]$Script,[string[]]$Args,[string]$Label) {
    & $Python -3 $Script @Args
    if ($LASTEXITCODE -ne 0) { throw "$Label failed with exit code $LASTEXITCODE." }
}
function Check-C2([object]$Report) {
    if ($Report.result -cne 'PASS_TRI_0_2C_C2_BOUNDED_WIN64_COM_VTABLE_LOWERING' -or
        [int]$Report.emitted_call_count -ne 43 -or [int]$Report.unique_contract_count -ne 26 -or
        $Report.native_runtime_executed -ne $false) { throw 'C.2 43/26 regression failed.' }
}
function Check-C3([object]$Report) {
    if ([int]$Report.callsite_count -ne 43 -or [int]$Report.unique_contract_count -ne 26 -or
        [int]$Report.adversarial_mutation_count -ne 23 -or
        [int]$Report.adversarial_mutations_rejected -ne 23 -or
        [int]$Report.pe_only_mutations_rejected -ne 16 -or
        [int]$Report.sidecar_only_mutations_rejected -ne 7 -or
        $Report.mutation_test_result -cne 'PASS') { throw 'C.3 raw-PE 23/23 adversarial replay failed.' }
}
function Check-C4([object]$Report) {
    if ($Report.result -cne 'PASS_TRI_0_2C_C4_C5_INDEPENDENT_RUNTIME_AUDIT' -or
        $Report.c4_pe_verified -ne $true -or $Report.c5_runtime_trace_verified -ne $true -or
        $Report.runtime_probe_executed -ne $true -or
        [int]$Report.c4_build_audit.runtime_target_leaf_count -ne 50 -or
        [int]$Report.c5_runtime_trace_audit.captured_call_count -lt 43 -or
        [int]$Report.c5_runtime_trace_audit.map_unmap_pairs -ne 1) {
        throw 'C.4/C.5 PE or runtime trace audit failed.'
    }
}
function Execute-Probe([string]$Exe,[string]$Cwd,[string]$TraceName) {
    $tracePath = Join-Path $Cwd $TraceName
    if (Test-Path -LiteralPath $tracePath) { Remove-Item -LiteralPath $tracePath -Force }
    $p = Start-Process -FilePath $Exe -WorkingDirectory $Cwd -PassThru -Wait -NoNewWindow
    if ($p.ExitCode -ne 0) { throw "Generated COM probe returned $($p.ExitCode)." }
    Assert-File $tracePath 'runtime trace'
    if ((Get-Item -LiteralPath $tracePath).Length -ne 0x8000) { throw 'Trace size must be exactly 0x8000 bytes.' }
    return $tracePath
}

$root = [IO.Path]::GetFullPath($RepositoryRoot)
if ($ExpectedHeadSha -notmatch '^[a-fA-F0-9]{40}$') { throw 'ExpectedHeadSha must be a full SHA.' }
$ExpectedHeadSha = $ExpectedHeadSha.ToLowerInvariant()
if (-not $ReplayArtifacts) {
    $head = (git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
    if ($LASTEXITCODE -ne 0 -or $head -cne $ExpectedHeadSha) { throw "Exact-head mismatch: $head" }
}
if ([string]::IsNullOrWhiteSpace($ArtifactRoot)) { $ArtifactRoot = Join-Path $root 'Build/TRI-0.2C-C4/artifacts' }
$ArtifactRoot = [IO.Path]::GetFullPath($ArtifactRoot)
New-Item -ItemType Directory -Path $ArtifactRoot -Force | Out-Null
$buildName = if ($ReplayArtifacts) { 'TRI-0.2C-C4-CleanReplay' } else { 'TRI-0.2C-C4' }
$buildRoot = Join-Path $root ('Build/' + $buildName)
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$python = (Get-Command py.exe -ErrorAction Stop).Source
$pwsh = (Get-Command pwsh.exe -ErrorAction Stop).Source
$manifest = Join-Path $root 'Manifests/Win64D3D11ComContracts.v1.json'
$schema = Join-Path $root 'Schemas/Native/Win64D3D11ComContracts.v1.schema.json'
$abi = Join-Path $root 'Tools/SharnouWin64Abi.psm1'
$c2Test = Join-Path $root 'Tests/Test-A4DTri02cComLowering.ps1'
$c3Test = Join-Path $root 'Tests/Test-Tri02cComVtablePe.py'
$c4Verify = Join-Path $root 'Tools/Verify-Tri02cComRuntimeProbe.py'
$c4Module = Join-Path $root 'Stage0/SharnouC4ComProbe.ps1'
$compiler = Join-Path $root 'Stage0/SharnouCompiler.ps1'
foreach ($p in @($manifest,$schema,$abi,$c2Test,$c3Test,$c4Verify,$c4Module,$compiler)) { Assert-File $p 'source dependency' }

# Re-run all C.2 positive and negative cases on each Windows Server 2022 job.
$c2ReportPath = Join-Path $buildRoot 'c2-lowering-report.json'
$c2Args = @('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$c2Test,
            '-RepositoryRoot',$root,'-ExpectedHeadSha',$ExpectedHeadSha,'-ReportPath',$c2ReportPath)
& $pwsh @c2Args
if ($LASTEXITCODE -ne 0) { throw 'C.2 candidate regression suite failed.' }
$c2Report = Read-Json $c2ReportPath
Check-C2 $c2Report

$exe = Join-Path $ArtifactRoot 'c4-com-runtime-probe.exe'
$c2Sidecar = $exe + '.tri02c-com-callsites.json'
$c4Sidecar = $exe + '.tri02c-com-runtime-probe.json'
$traceName = 'c4-runtime-trace.bin'

if (-not $ReplayArtifacts) {
    # Extract byte-exact source fixture using the same delimiter-boundary rule
    # used by the C.3 independent verifier.
    $fixtureLines = [IO.File]::ReadAllLines($c2Test,[Text.Encoding]::UTF8)
    $fixtureStart = -1
    $fixtureEnd = -1
    for ($i = 0; $i -lt $fixtureLines.Length; $i++) {
        $trimmed = $fixtureLines[$i].Trim()
        if ($fixtureStart -lt 0 -and $trimmed.StartsWith('$positiveSource=@',[StringComparison]::Ordinal)) {
            $fixtureStart = $i + 1
            continue
        }
        if ($fixtureStart -ge 0 -and $trimmed -ceq "'@") {
            $fixtureEnd = $i
            break
        }
    }
    if ($fixtureStart -lt 1 -or $fixtureEnd -le $fixtureStart) { throw 'Unable to extract frozen C.2 positive source.' }
    $fixtureText = [string]::Join([Environment]::NewLine,$fixtureLines[$fixtureStart..($fixtureEnd - 1)])
    $source = Join-Path $buildRoot 'positive-all-contracts.sharnou'
    [IO.File]::WriteAllText($source,$fixtureText,[Text.UTF8Encoding]::new($false))
    . $c4Module
    $null = Generate-SharnouC4ComProbePe -RepositoryRoot $root -SourcePath $source -OutputPath $exe -TracePath $traceName -ExpectedHeadSha $ExpectedHeadSha
    Assert-File $exe 'C.4 generated PE'
    Assert-File $c2Sidecar 'C.2 callsite sidecar'
    Assert-File $c4Sidecar 'C.4 build sidecar'
    $exactTrace = Execute-Probe $exe $ArtifactRoot $traceName
    Copy-Item -LiteralPath $c2ReportPath -Destination (Join-Path $ArtifactRoot 'c2-lowering-report.json') -Force
} else {
    $package = Read-Json (Join-Path $ArtifactRoot 'package-info.json')
    if ($package.schema -cne 'sharnou.tri-0-2c-c4-evidence-package.v1' -or $package.candidate_commit -cne $ExpectedHeadSha) {
        throw 'Downloaded package identity does not match the requested exact head.'
    }
    $sumPath = Join-Path $ArtifactRoot 'SHA256SUMS.txt'
    Assert-File $sumPath 'SHA256SUMS'
    foreach ($line in Get-Content -LiteralPath $sumPath -Encoding ASCII) {
        if ($line -notmatch '^([0-9a-f]{64})  ([A-Za-z0-9._-]+)$') { throw 'Malformed SHA256SUMS row.' }
        $file = Join-Path $ArtifactRoot $Matches[2]
        Assert-File $file 'package member'
        if ((Hash-File $file) -cne $Matches[1]) { throw "Package digest mismatch: $($Matches[2])" }
    }
    $exactTrace = Join-Path $ArtifactRoot $traceName
    foreach ($p in @($exe,$c2Sidecar,$c4Sidecar,$exactTrace)) { Assert-File $p 'downloaded C.4 evidence' }
    $packageBindings = @(
        @('pe_sha256',$exe),
        @('c2_sidecar_sha256',$c2Sidecar),
        @('c4_sidecar_sha256',$c4Sidecar),
        @('exact_trace_sha256',$exactTrace)
    )
    foreach ($binding in $packageBindings) {
        $expected = [string]$package.artifacts.PSObject.Properties[$binding[0]].Value
        if ((Hash-File $binding[1]) -cne $expected) { throw "package-info does not bind $($binding[1])" }
    }
}

# Replay all C.3 mutations on the emitted/downloaded C.4 PE with the exact C.4
# sidecar attached, so C.3 validates the target-leaf tail rather than rejecting it.
$c3ReportPath = Join-Path $ArtifactRoot $(if ($ReplayArtifacts) { 'clean-replay-c3-report.json' } else { 'c3-independent-pe-report.json' })
$c3Args = @('--pe',$exe,'--sidecar',$c2Sidecar,'--c4-sidecar',$c4Sidecar,'--manifest',$manifest,
            '--schema',$schema,'--abi-module',$abi,'--source-test',$c2Test,
            '--expected-commit',$ExpectedHeadSha,'--report',$c3ReportPath)
Run-Python $python $c3Test $c3Args 'C.3 C4-extended adversarial replay'
$c3Report = Read-Json $c3ReportPath
Check-C3 $c3Report

$c4ReportPath = Join-Path $ArtifactRoot $(if ($ReplayArtifacts) { 'exact-head-c4-runtime-audit-replay.json' } else { 'c4-runtime-audit-report.json' })
$c4Args = @('--pe',$exe,'--c2-sidecar',$c2Sidecar,'--c4-sidecar',$c4Sidecar,'--trace',$exactTrace,
            '--manifest',$manifest,'--schema',$schema,'--abi-module',$abi,'--source-test',$c2Test,
            '--expected-commit',$ExpectedHeadSha,'--report',$c4ReportPath)
Run-Python $python $c4Verify $c4Args 'C.4/C.5 exact-head runtime audit'
$c4Report = Read-Json $c4ReportPath
Check-C4 $c4Report

if (-not $ReplayArtifacts) {
    $archive = Join-Path $ArtifactRoot 'exact-source.zip'
    & git -C $root archive --format=zip HEAD ('--output=' + $archive)
    if ($LASTEXITCODE -ne 0) { throw 'Could not package exact source commit.' }
    $info = [ordered]@{
        schema='sharnou.tri-0-2c-c4-evidence-package.v1'
        candidate_commit=$ExpectedHeadSha
        c2_accepted_commit='0f46c9be677c8f3c6d4e5326d685e0f818b92871'
        c3_accepted_commit='7c57951b827b780a86eb07691c33cd97acd4eb36'
        result='PASS_C4_C5_EXACT_HEAD_CLEAN_REPLAY_PENDING'
        artifacts=[ordered]@{
            pe_sha256=(Hash-File $exe)
            c2_sidecar_sha256=(Hash-File $c2Sidecar)
            c4_sidecar_sha256=(Hash-File $c4Sidecar)
            exact_trace_sha256=(Hash-File $exactTrace)
            source_archive_sha256=(Hash-File $archive)
        }
        c2_report_sha256=(Hash-File (Join-Path $ArtifactRoot 'c2-lowering-report.json'))
        c3_report_sha256=(Hash-File $c3ReportPath)
        c4_report_sha256=(Hash-File $c4ReportPath)
        runtime_trace_file=$traceName
    }
    [IO.File]::WriteAllText((Join-Path $ArtifactRoot 'package-info.json'),($info|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
    $rows = [Collections.Generic.List[string]]::new()
    foreach ($f in Get-ChildItem -LiteralPath $ArtifactRoot -File | Where-Object { $_.Name -cne 'SHA256SUMS.txt' } | Sort-Object Name) {
        $rows.Add(((Hash-File $f.FullName) + '  ' + $f.Name))
    }
    [IO.File]::WriteAllLines((Join-Path $ArtifactRoot 'SHA256SUMS.txt'),$rows.ToArray(),[Text.ASCIIEncoding]::new())
    [pscustomobject]@{
        result='PASS_C4_C5_EXACT_HEAD_CLEAN_REPLAY_PENDING'
        candidate_commit=$ExpectedHeadSha
        c2_emitted_calls=43;c2_contracts=26;c3_mutations_rejected=23
        c4_generated_targets=$c4Report.c4_build_audit.runtime_target_leaf_count
        c5_captured_calls=$c4Report.c5_runtime_trace_audit.captured_call_count
    } | ConvertTo-Json -Depth 12
    return
}

# Re-execute the downloaded binary under a different cwd, preserving the original
# exact-head trace and proving the relative trace destination is replayable.
$replayCwd = Join-Path $ArtifactRoot 'clean-replay-run'
New-Item -ItemType Directory -Path $replayCwd -Force | Out-Null
$replayTrace = Execute-Probe $exe $replayCwd $traceName
$replayReportPath = Join-Path $ArtifactRoot 'clean-download-c4-runtime-audit-report.json'
$replayArgs = @('--pe',$exe,'--c2-sidecar',$c2Sidecar,'--c4-sidecar',$c4Sidecar,'--trace',$replayTrace,
                '--manifest',$manifest,'--schema',$schema,'--abi-module',$abi,'--source-test',$c2Test,
                '--expected-commit',$ExpectedHeadSha,'--report',$replayReportPath)
Run-Python $python $c4Verify $replayArgs 'C.4/C.5 clean-download runtime replay'
$replayReport = Read-Json $replayReportPath
Check-C4 $replayReport

$closureTool = Join-Path $root 'Tools/Verify-Tri02cComRuntimeClosure.py'
Assert-File $closureTool 'C.6 independent closure verifier'
$closurePath = Join-Path $ArtifactRoot 'tri-0-2c-c6-closure-report.json'
$closureArgs = @('--package-info',(Join-Path $ArtifactRoot 'package-info.json'),
                 '--sha256sums',(Join-Path $ArtifactRoot 'SHA256SUMS.txt'),
                 '--c2-report',(Join-Path $ArtifactRoot 'c2-lowering-report.json'),
                 '--c3-report',(Join-Path $ArtifactRoot 'c3-independent-pe-report.json'),
                 '--c3-replay-report',$c3ReportPath,
                 '--c4-exact-report',(Join-Path $ArtifactRoot 'c4-runtime-audit-report.json'),
                 '--c4-replay-report',$replayReportPath,
                 '--expected-commit',$ExpectedHeadSha,'--report',$closurePath)
Run-Python $python $closureTool $closureArgs 'C.6 aggregate evidence closure'
$closure = Read-Json $closurePath
if ($closure.result -cne 'PASS_TRI_0_2C_C6_FULL_COM_RUNTIME_CLOSURE') { throw 'C.6 closure verifier did not return PASS.' }
Write-Output ($closure | ConvertTo-Json -Depth 20)
