[CmdletBinding()]
param([switch]$RequireRejection)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA4EntryPointAudit'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
$script:Checks = 0
$script:Observations = New-Object 'System.Collections.Generic.List[object]'

foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required CA-4 audit input is missing: $required" }
}
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

function Get-AuditSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Read-AuditU16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4 PE read exceeded file bounds (U16).' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4 PE read exceeded file bounds (U32).' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-AuditI32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4 PE read exceeded file bounds (I32).' }
    return [BitConverter]::ToInt32($Bytes,$Offset)
}
function Read-AuditU64 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'CA-4 PE read exceeded file bounds (U64).' }
    return [BitConverter]::ToUInt64($Bytes,$Offset)
}
function Write-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4 PE write exceeded file bounds (U32).' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
}
function Write-AuditU64 {
    param([byte[]]$Bytes,[int]$Offset,[UInt64]$Value)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'CA-4 PE write exceeded file bounds (U64).' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,8)
}
function Convert-AuditRvaToRawOffset {
    param([UInt64]$Rva,[UInt64]$Size,[object[]]$Sections,[int]$FileLength)
    $matches = @($Sections | Where-Object {
        $Rva -ge [UInt64]$_.Rva -and
        ($Rva + $Size) -le ([UInt64]$_.Rva + [UInt64]$_.RawSize)
    })
    if ($matches.Count -ne 1) { throw ('RVA 0x{0:X8} size {1} does not map to exactly one raw-backed section.' -f $Rva,$Size) }
    $offset = [UInt64]$matches[0].RawPointer + ($Rva - [UInt64]$matches[0].Rva)
    if (($offset + $Size) -gt [UInt64]$FileLength) { throw 'CA-4 RVA-to-raw mapping exceeds the file.' }
    return [int]$offset
}
function Get-AuditPeLayout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x400 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4 baseline is not a bounded MZ image.' }
    $pe = [int](Read-AuditU32 -Bytes $Bytes -Offset 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or (Read-AuditU32 -Bytes $Bytes -Offset $pe) -ne 0x00004550) { throw 'CA-4 PE signature/header offset is invalid.' }
    if ((Read-AuditU16 -Bytes $Bytes -Offset ($pe + 4)) -ne 0x8664) { throw 'CA-4 baseline is not AMD64.' }
    $sectionCount = [int](Read-AuditU16 -Bytes $Bytes -Offset ($pe + 6))
    $optionalSize = [int](Read-AuditU16 -Bytes $Bytes -Offset ($pe + 20))
    $optional = $pe + 24
    if ($sectionCount -ne 6 -or $optionalSize -lt 240 -or ($optional + $optionalSize) -gt $Bytes.Length) { throw 'CA-4 PE section/optional-header dimensions are unexpected.' }
    if ((Read-AuditU16 -Bytes $Bytes -Offset $optional) -ne 0x020B) { throw 'CA-4 baseline is not PE32+.' }
    $entryRva = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($optional + 16))
    $imageBase = Read-AuditU64 -Bytes $Bytes -Offset ($optional + 24)
    $sectionTable = $optional + $optionalSize
    if (($sectionTable + ($sectionCount * 40)) -gt $Bytes.Length) { throw 'CA-4 PE section table exceeds file bounds.' }
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            VirtualSize=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 8))
            Rva=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 12))
            RawSize=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 16))
            RawPointer=[UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($h + 20))
        })
    }
    $textSection = @($sections | Where-Object Name -eq '.text')
    $rdataSection = @($sections | Where-Object Name -eq '.rdata')
    $pdataSection = @($sections | Where-Object Name -eq '.pdata')
    if ($textSection.Count -ne 1 -or $rdataSection.Count -ne 1 -or $pdataSection.Count -ne 1) { throw 'CA-4 baseline requires unique .text, .rdata and .pdata sections.' }
    $exceptionRva = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($optional + 136))
    $exceptionSize = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($optional + 140))
    if ($exceptionRva -ne $pdataSection[0].Rva -or $exceptionSize -ne $pdataSection[0].VirtualSize -or $exceptionSize -lt 12 -or ($exceptionSize % 12) -ne 0) {
        throw 'CA-4 baseline exception directory does not exactly span .pdata.'
    }
    $pdataOffset = Convert-AuditRvaToRawOffset -Rva $exceptionRva -Size $exceptionSize -Sections $sections.ToArray() -FileLength $Bytes.Length
    $functionCount = [int]($exceptionSize / 12)
    $functions = New-Object 'System.Collections.Generic.List[object]'
    $lastEnd = [UInt64]0
    for ($i=0; $i -lt $functionCount; $i++) {
        $record = $pdataOffset + ($i * 12)
        $begin = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset $record)
        $end = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($record + 4))
        $unwind = [UInt64](Read-AuditU32 -Bytes $Bytes -Offset ($record + 8))
        if ($end -le $begin -or ($i -gt 0 -and $begin -lt $lastEnd)) { throw 'CA-4 baseline RUNTIME_FUNCTION table is not ordered/disjoint.' }
        $lastEnd = $end
        $functions.Add([pscustomobject]@{ Index=$i; RecordOffset=$record; BeginRva=$begin; EndRva=$end; UnwindRva=$unwind })
    }
    if ($functionCount -lt 1) { throw 'CA-4 baseline has no RUNTIME_FUNCTION records.' }
    $first = $functions[0]
    if ($entryRva -ne $first.BeginRva) { throw ('Baseline entry point 0x{0:X8} does not equal first RUNTIME_FUNCTION.BeginAddress 0x{1:X8}; test precondition not met.' -f $entryRva,$first.BeginRva) }
    $firstCodeOffset = Convert-AuditRvaToRawOffset -Rva $first.BeginRva -Size 14 -Sections $sections.ToArray() -FileLength $Bytes.Length
    if ($Bytes[$firstCodeOffset + 9] -ne 0xE8) { throw 'First generated function does not contain the expected stack-probe CALL at prologue offset 9.' }
    $probeDisplacement = Read-AuditI32 -Bytes $Bytes -Offset ($firstCodeOffset + 10)
    $probeHelperRva = [UInt64]([Int64]$first.BeginRva + 14 + [Int64]$probeDisplacement)
    # RUNTIME_FUNCTION.EndAddress is exclusive. A leaf helper whose first
    # byte equals the final managed function's EndAddress is outside .pdata.
    if ($probeHelperRva -lt $lastEnd -or
        $probeHelperRva -lt $textSection[0].Rva -or
        $probeHelperRva -ge ($textSection[0].Rva + $textSection[0].VirtualSize)) {
        throw 'Derived private stack-probe helper is not a .text leaf outside the managed runtime-function ranges.'
    }
    $rdataAnchorOffset = Convert-AuditRvaToRawOffset -Rva $rdataSection[0].Rva -Size 8 -Sections $sections.ToArray() -FileLength $Bytes.Length
    return [pscustomobject]@{
        PeOffset=$pe
        OptionalHeaderOffset=$optional
        EntryRva=$entryRva
        ImageBase=$imageBase
        Text=$textSection[0]
        Rdata=$rdataSection[0]
        Pdata=$pdataSection[0]
        PdataOffset=$pdataOffset
        Functions=$functions.ToArray()
        FirstRuntimeFunction=$first
        LastFunctionEndRva=$lastEnd
        StackProbeHelperRva=$probeHelperRva
        RdataAnchorOffset=$rdataAnchorOffset
    }
}
function Invoke-AuditVerifier {
    param([string]$Path)
    try {
        $output = @(& $verifierPath -Path $Path 2>&1)
        return [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    } catch {
        return [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Write-Mutation {
    param([string]$Name,[UInt32]$NewEntryRva,[byte[]]$BaselineBytes,[object]$Layout)
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    Write-AuditU32 -Bytes $copy -Offset ($Layout.OptionalHeaderOffset + 16) -Value $NewEntryRva
    Write-AuditU64 -Bytes $copy -Offset $Layout.RdataAnchorOffset -Value ([UInt64]([UInt64]$Layout.ImageBase + [UInt64]$NewEntryRva))
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $verify = Invoke-AuditVerifier -Path $path
    $observation = [pscustomobject]@{
        name=$Name
        mutation='AddressOfEntryPoint changed; relocation-backed .rdata ImageBase+EntryRVA anchor updated to remain self-consistent'
        original_entry_rva=('0x{0:X8}' -f $Layout.EntryRva)
        mutated_entry_rva=('0x{0:X8}' -f $NewEntryRva)
        first_runtime_function_begin=('0x{0:X8}' -f $Layout.FirstRuntimeFunction.BeginRva)
        first_runtime_function_end=('0x{0:X8}' -f $Layout.FirstRuntimeFunction.EndRva)
        last_runtime_function_end=('0x{0:X8}' -f $Layout.LastFunctionEndRva)
        stack_probe_helper_rva=('0x{0:X8}' -f $Layout.StackProbeHelperRva)
        verifier_accepted=[bool]$verify.Accepted
        verifier_diagnostic=$verify.Diagnostic
        expected_rejection_diagnostic='Entry point does not match the first RUNTIME_FUNCTION.BeginAddress.'
        bytes=[long](Get-Item -LiteralPath $path).Length
        sha256=(Get-AuditSha256 -Path $path)
    }
    $script:Observations.Add($observation)
    Write-Host ('{0}: verifier {1}; entry RVA {2}' -f $Name,$(if ($verify.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$observation.mutated_entry_rva)
}
function Add-AuditCheck {
    param([bool]$Condition,[string]$Message)
    $script:Checks++
    if (-not $Condition) { throw ('CA-4 audit harness invariant failed: ' + $Message) }
    Write-Host ('PASS: ' + $Message)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    if (Test-Path -LiteralPath $baselinePath -PathType Leaf) { Remove-Item -LiteralPath $baselinePath -Force }
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 compiler failed to produce the CA-4 audit baseline PE.' }
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $baselineHash = Get-AuditSha256 -Path $baselinePath
    $baselineLayout = Get-AuditPeLayout -Bytes $baselineBytes
    $baselineVerify = Invoke-AuditVerifier -Path $baselinePath
    Add-AuditCheck -Condition $baselineVerify.Accepted -Message 'Fresh compiler-generated baseline PE is accepted by the unchanged verifier.'
    Add-AuditCheck -Condition ($baselineLayout.EntryRva -eq $baselineLayout.FirstRuntimeFunction.BeginRva) -Message 'Baseline entry point begins at the first managed runtime-function record.'
    Add-AuditCheck -Condition ($baselineLayout.StackProbeHelperRva -ge $baselineLayout.LastFunctionEndRva) -Message 'Private stack-probe helper begins at or after the exclusive final RUNTIME_FUNCTION end and remains in .text.'

    # Mutation 1: skip the one-byte PUSH RBP at the declared entry point. The
    # existing unwind record still describes PUSH RBP as the first prologue op.
    $midPrologueEntry = [UInt32]([UInt64]$baselineLayout.FirstRuntimeFunction.BeginRva + 1)
    Write-Mutation -Name 'EntryPoint-Skips-PushRbp' -NewEntryRva $midPrologueEntry -BaselineBytes $baselineBytes -Layout $baselineLayout

    # Mutation 2: point the image entry at the private leaf stack-probe helper,
    # which is inside executable .text but outside the .pdata runtime-function table.
    Write-Mutation -Name 'EntryPoint-Targets-UnwindUnlisted-ProbeHelper' -NewEntryRva ([UInt32]$baselineLayout.StackProbeHelperRva) -BaselineBytes $baselineBytes -Layout $baselineLayout

    $confirmed = @($script:Observations | Where-Object { $_.verifier_accepted }).Count
    $rejected = @($script:Observations | Where-Object { -not $_.verifier_accepted }).Count
    if ($RequireRejection) {
        foreach ($observation in $script:Observations) {
            Add-AuditCheck -Condition (-not [bool]$observation.verifier_accepted) -Message ($observation.name + ' is rejected by the post-fix verifier.')
            Add-AuditCheck -Condition (([string]$observation.verifier_diagnostic).Contains([string]$observation.expected_rejection_diagnostic)) -Message ($observation.name + ' contains the specific entrypoint/unwind diagnostic in the verifier exception text.')
        }
        $finding = if ($confirmed -eq 0 -and $rejected -eq 2) { 'ENTRYPOINT_UNWIND_CONSISTENCY_ENFORCED' } else { 'ENTRYPOINT_UNWIND_CONSISTENCY_FIX_FAILED' }
        $auditMode = 'POST_FIX_WINDOWS_REJECTION_VERIFICATION'
    } else {
        $finding = if ($confirmed -gt 0) { 'ENTRYPOINT_UNWIND_CONSISTENCY_GAP_CONFIRMED' } else { 'NO_ENTRYPOINT_UNWIND_GAP_REPRODUCED' }
        $auditMode = 'PRE_FIX_WINDOWS_MUTATION_OBSERVATION'
    }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.1-ENTRYPOINT-UNWIND-CONSISTENCY'
        disposition=$finding
        mode=$auditMode
        repository='Sharnou/Sharnou-Compiler'
        compiler_source_sha256=(Get-AuditSha256 -Path $compilerPath)
        verifier_source_sha256=(Get-AuditSha256 -Path $verifierPath)
        fixture_source_sha256=(Get-AuditSha256 -Path $fixturePath)
        baseline=[ordered]@{
            path='Build/CA4EntryPointAudit/Baseline.exe'
            bytes=[long]$baselineBytes.Length
            sha256=$baselineHash
            entry_rva=('0x{0:X8}' -f $baselineLayout.EntryRva)
            first_runtime_function_begin=('0x{0:X8}' -f $baselineLayout.FirstRuntimeFunction.BeginRva)
            first_runtime_function_end=('0x{0:X8}' -f $baselineLayout.FirstRuntimeFunction.EndRva)
            runtime_function_count=$baselineLayout.Functions.Count
            last_runtime_function_end=('0x{0:X8}' -f $baselineLayout.LastFunctionEndRva)
            stack_probe_helper_rva=('0x{0:X8}' -f $baselineLayout.StackProbeHelperRva)
            verifier_accepted=$baselineVerify.Accepted
        }
        mutation_count=$script:Observations.Count
        accepted_mutations=$confirmed
        rejected_mutations=$rejected
        assertions=$script:Checks
        mutations=$script:Observations.ToArray()
        verifier_modified=$false
        compiler_modified=$false
        frozen_e3_2_reference_modified=$false
        frozen_e3_2_reference_run='46405082448'
        frozen_e3_2_reference_artifact='15371399658'
        historical_original_m1_m6='79 executed / 36 passed / 43 failed / 0 skipped'
    }
    $reportPath = Join-Path $buildRoot 'ca4-1-entrypoint-unwind-audit.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 12),$encoding)
    $null = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    Write-Host ("CA-4.1 disposition: {0}; accepted malformed entry-point mutations: {1}/{2}." -f $finding,$confirmed,$script:Observations.Count)
    Write-Host ("Evidence: {0}" -f $reportPath)
    if ($script:Observations.Count -ne 2 -or -not $baselineVerify.Accepted) { throw 'CA-4.1/CA-4.2 mutation execution did not complete against a verifier-accepted baseline.' }
    if ($RequireRejection) {
        if ($confirmed -ne 0 -or $rejected -ne 2 -or $finding -cne 'ENTRYPOINT_UNWIND_CONSISTENCY_ENFORCED') {
            throw 'CA-4.2 acceptance requires both malformed entrypoint mutations to be rejected by the specific invariant.'
        }
        Write-Host 'PASS: CA-4.2 post-fix verifier rejected both malformed entrypoint mutations with the expected diagnostic.'
    } else {
        Write-Host 'PASS: CA-4.1 pre-fix entry-point/unwind mutation observations captured.'
    }
} catch {
    Write-Host ('CA-4.1 entry-point/unwind audit failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
