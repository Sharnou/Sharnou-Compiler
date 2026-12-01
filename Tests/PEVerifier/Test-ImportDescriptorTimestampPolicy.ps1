[CmdletBinding()]
param()

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$out = Join-Path $root 'Build\CA494ImportDescriptorTimestampPolicy'
$script:cases = New-Object 'System.Collections.Generic.List[object]'

foreach ($path in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "CA-4.9.4 required input missing: $path" }
}
if (Test-Path -LiteralPath $out -PathType Container) { Remove-Item -LiteralPath $out -Recurse -Force }
New-Item -ItemType Directory -Path $out -Force | Out-Null

function Read-U16([byte[]]$b,[int]$o) {
    if ($o -lt 0 -or ($o + 2) -gt $b.Length) { throw 'CA-4.9.4 U16 read outside file.' }
    return [BitConverter]::ToUInt16($b,$o)
}
function Read-U32([byte[]]$b,[int]$o) {
    if ($o -lt 0 -or ($o + 4) -gt $b.Length) { throw 'CA-4.9.4 U32 read outside file.' }
    return [BitConverter]::ToUInt32($b,$o)
}
function Write-U32([byte[]]$b,[int]$o,[UInt32]$v) {
    if ($o -lt 0 -or ($o + 4) -gt $b.Length) { throw 'CA-4.9.4 U32 write outside file.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($v),0,$b,$o,4)
}
function Get-Hash([string]$p) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function Invoke-Verifier([string]$p) {
    try {
        $output = @(& $verifierPath -Path $p 2>&1)
        return [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    } catch {
        return [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Add-Case {
    param(
        [string]$Name,[string]$Class,[string]$Rationale,[byte[]]$Bytes,
        [string]$Expectation='OBSERVE',[string]$ExpectedDiagnostic='',
        [int]$ExpectedChangedByteCount=-1,
        [int]$ExpectedMutationOffset=-1,
        [UInt32]$ExpectedMutationValue=0
    )
    $path = Join-Path $out ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$Bytes)
    $actual = Invoke-Verifier $path
    $changedOffsets = New-Object 'System.Collections.Generic.List[int]'
    for ($i=0; $i -lt $script:baseline.Length; $i++) {
        if ($script:baseline[$i] -ne $Bytes[$i]) { $changedOffsets.Add($i) }
    }
    if ($ExpectedMutationOffset -ge 0) {
        $fieldEnd = $ExpectedMutationOffset + 4
        if (($fieldEnd -gt $Bytes.Length) -or ($changedOffsets.Count -lt 1)) {
            throw "CA-4.9.4 $Name did not change its expected in-bounds DWORD field."
        }
        foreach ($changedOffset in $changedOffsets) {
            if ($changedOffset -lt $ExpectedMutationOffset -or $changedOffset -ge $fieldEnd) {
                throw "CA-4.9.4 $Name changed byte 0x$('{0:X}' -f $changedOffset) outside its target DWORD field."
            }
        }
        $beforeValue = [UInt32](Read-U32 $script:baseline $ExpectedMutationOffset)
        $afterValue = [UInt32](Read-U32 $Bytes $ExpectedMutationOffset)
        if ($beforeValue -eq $afterValue -or $afterValue -ne $ExpectedMutationValue) {
            throw "CA-4.9.4 $Name DWORD before/after values do not match the requested mutation."
        }
    } elseif ($ExpectedChangedByteCount -ge 0 -and $changedOffsets.Count -ne $ExpectedChangedByteCount) {
        throw "CA-4.9.4 $Name changed $($changedOffsets.Count) bytes; expected $ExpectedChangedByteCount."
    }
    $changed = @($changedOffsets.ToArray() | ForEach-Object { '0x{0:X}' -f $_ })
    $diagnosticMatches = $true
    if (-not $actual.Accepted -and -not [string]::IsNullOrEmpty($ExpectedDiagnostic)) {
        $diagnosticMatches = $actual.Diagnostic.Contains($ExpectedDiagnostic)
    }
    $mismatch = $false
    if ($Expectation -eq 'MUST_REJECT') {
        $mismatch = [bool]$actual.Accepted -or (-not $diagnosticMatches)
    } elseif ($Expectation -eq 'MUST_ACCEPT') {
        $mismatch = [bool](-not $actual.Accepted)
    }
    $record = [pscustomobject]@{
        name=$Name
        retained_file=($Name + '.exe')
        mutated=([bool]($ExpectedMutationOffset -ge 0))
        changed_byte_count=$changedOffsets.Count
        classification=$Class
        rationale=$Rationale
        expectation=$Expectation
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        expected_diagnostic=$ExpectedDiagnostic
        diagnostic_matches=[bool]$diagnosticMatches
        expectation_mismatch=[bool]$mismatch
        bytes=[long]$Bytes.Length
        sha256=(Get-Hash $path)
        mutated_dword_offset=$(if ($ExpectedMutationOffset -ge 0) { '0x{0:X}' -f $ExpectedMutationOffset } else { $null })
        mutated_dword_before=$(if ($ExpectedMutationOffset -ge 0) { [UInt64](Read-U32 $script:baseline $ExpectedMutationOffset) } else { $null })
        mutated_dword_after=$(if ($ExpectedMutationOffset -ge 0) { [UInt64](Read-U32 $Bytes $ExpectedMutationOffset) } else { $null })
        changed_file_offsets=$changed
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.9.4 {0}: verifier {1}; class={2}; expectation={3}.' -f $Name,$(if($actual.Accepted){'ACCEPTED'}else{'REJECTED'}),$Class,$Expectation)
}
$inputHashesBefore = [ordered]@{
    compiler=(Get-Hash $compilerPath)
    verifier=(Get-Hash $verifierPath)
    fixture=(Get-Hash $fixturePath)
    test_driver=(Get-Hash $PSCommandPath)
}

try {
    $baselinePath = Join-Path $out 'baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not emit the baseline PE.' }
    $script:baseline = [IO.File]::ReadAllBytes($baselinePath)
    if ($script:baseline.Length -lt 0x200 -or $script:baseline[0] -ne 0x4D -or $script:baseline[1] -ne 0x5A) { throw 'Baseline DOS header is invalid.' }
    $pe = [int](Read-U32 $script:baseline 0x3C)
    if (($pe + 24) -gt $script:baseline.Length -or (Read-U16 $script:baseline ($pe + 4)) -ne 0x8664) { throw 'Baseline is not a bounded AMD64 PE.' }
    $opt = $pe + 24
    $optSize = [int](Read-U16 $script:baseline ($pe + 20))
    if ((Read-U16 $script:baseline $opt) -ne 0x20B -or $optSize -lt 240 -or ($opt + $optSize) -gt $script:baseline.Length) { throw 'Baseline optional header is not complete PE32+.' }
    $importRva = [UInt64](Read-U32 $script:baseline ($opt + 120))
    $importSize = [UInt64](Read-U32 $script:baseline ($opt + 124))
    if ($importRva -eq 0 -or $importSize -lt 40 -or ($importSize % 20) -ne 0) { throw 'Baseline import directory does not contain a bounded descriptor table.' }
    $sectionCount = [int](Read-U16 $script:baseline ($pe + 6))
    $sectionTable = $opt + $optSize
    if (($sectionTable + ($sectionCount * 40)) -gt $script:baseline.Length) { throw 'Baseline section table is outside file bounds.' }
    $idata = $null
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($script:baseline,$h,8).Trim([char[]]@(0))
        if ($name -eq '.idata') {
            $idata = [pscustomobject]@{
                Rva=[UInt64](Read-U32 $script:baseline ($h + 12))
                VirtualSize=[UInt64](Read-U32 $script:baseline ($h + 8))
                RawSize=[UInt64](Read-U32 $script:baseline ($h + 16))
                RawPointer=[UInt64](Read-U32 $script:baseline ($h + 20))
            }
        }
    }
    if ($null -eq $idata -or $importRva -lt $idata.Rva -or ($importRva + $importSize) -gt ($idata.Rva + $idata.VirtualSize) -or ($importRva + $importSize) -gt ($idata.Rva + $idata.RawSize)) {
        throw 'Import descriptor directory is not wholly contained in the .idata virtual/raw extent.'
    }
    $importOffset64 = $idata.RawPointer + ($importRva - $idata.Rva)
    if (($importOffset64 + $importSize) -gt [UInt64]$script:baseline.Length) { throw 'Import descriptor directory exceeds file bounds.' }
    $importOffset = [int]$importOffset64
    $descriptorLimit = [int]($importSize / 20)
    $descriptors = New-Object 'System.Collections.Generic.List[object]'
    $terminatorIndex = -1
    for ($index=0; $index -lt $descriptorLimit; $index++) {
        $d = $importOffset + ($index * 20)
        $oft = Read-U32 $script:baseline $d
        $timestamp = Read-U32 $script:baseline ($d + 4)
        $forwarder = Read-U32 $script:baseline ($d + 8)
        $nameRva = Read-U32 $script:baseline ($d + 12)
        $firstThunk = Read-U32 $script:baseline ($d + 16)
        if (($oft -bor $timestamp -bor $forwarder -bor $nameRva -bor $firstThunk) -eq 0) {
            $terminatorIndex = $index
            break
        }
        if ($nameRva -eq 0 -or $firstThunk -eq 0) { throw "Baseline descriptor $index has missing Name or FirstThunk fields." }
        $descriptors.Add([pscustomobject]@{ Index=$index; Offset=$d; TimeDateStampOffset=($d+4); ForwarderChainOffset=($d+8); TimeDateStamp=$timestamp; ForwarderChain=$forwarder })
    }
    if ($terminatorIndex -lt 1) { throw 'Baseline has no non-null import descriptors or no bounded null terminator.' }
    if ($terminatorIndex -ge $descriptorLimit) { throw 'Import descriptor terminator is not inside the declared directory.' }
    $nullDescriptorOffset = $importOffset + ($terminatorIndex * 20)
    if ((Read-U32 $script:baseline ($nullDescriptorOffset + 4)) -ne 0 -or (Read-U32 $script:baseline ($nullDescriptorOffset + 8)) -ne 0) {
        throw 'Baseline null import descriptor is not fully zeroed.'
    }

    $baselineResult = Invoke-Verifier $baselinePath
    if (-not $baselineResult.Accepted) { throw "Clean Stage0 baseline rejected: $($baselineResult.Diagnostic)" }
    Add-Case -Name 'Clean-Stage0-Baseline' -Class 'POSITIVE_CONTROL' -Rationale 'Fresh unmodified Stage0 AMD64 PE must pass the unchanged verifier.' -Bytes $script:baseline -Expectation MUST_ACCEPT -ExpectedChangedByteCount 0

    foreach ($descriptor in $descriptors) {
        foreach ($field in @('TimeDateStamp','ForwarderChain')) {
            $offset = [int]$descriptor.("$($field)Offset")
            $values = if ($field -eq 'TimeDateStamp') {
                @([UInt32]1,[UInt32]4294967295)
            } else {
                @([UInt32]1,[UInt32]4294967295)
            }
            foreach ($value in $values) {
                $copy = [byte[]]::new($script:baseline.Length)
                [Buffer]::BlockCopy($script:baseline,0,$copy,0,$script:baseline.Length)
                Write-U32 $copy $offset $value
                $name = ('Descriptor-{0:D2}-{1}-{2:X8}' -f $descriptor.Index,$field,$value)
                $rationale = if ($field -eq 'TimeDateStamp') {
                    'Probe a nonzero descriptor binding timestamp. PE permits binding metadata in applicable images; this is observed against the narrower Stage0 profile and is not asserted as a universal PE prohibition.'
                } else {
                    'Probe a nonzero ForwarderChain value, including the PE no-forwarders sentinel. Record verifier behavior without assuming that every nonzero value is invalid in general PE files.'
                }
                if ($field -eq 'TimeDateStamp') {
                    Add-Case -Name $name -Class 'STAGE0_PROFILE_ENFORCEMENT' -Rationale 'Stage0 import descriptors are unbound; nonzero TimeDateStamp values must be rejected without changing ForwarderChain semantics.' -Bytes $copy -Expectation MUST_REJECT -ExpectedDiagnostic ("Import descriptor index {0} has nonzero TimeDateStamp; Stage0 imports must remain unbound." -f $descriptor.Index) -ExpectedMutationOffset $offset -ExpectedMutationValue $value
                } else {
                    Add-Case -Name $name -Class 'FORWARDERCHAIN_COMPATIBILITY_PROBE' -Rationale $rationale -Bytes $copy -Expectation OBSERVE -ExpectedMutationOffset $offset -ExpectedMutationValue $value
                }
            }
        }
    }

    foreach ($field in @('TimeDateStamp','ForwarderChain')) {
        $copy = [byte[]]::new($script:baseline.Length)
        [Buffer]::BlockCopy($script:baseline,0,$copy,0,$script:baseline.Length)
        $offset = if ($field -eq 'TimeDateStamp') { $nullDescriptorOffset + 4 } else { $nullDescriptorOffset + 8 }
        Write-U32 $copy $offset ([UInt32]1)
        Add-Case -Name ("Null-Terminator-{0}-Nonzero" -f $field) -Class 'EXISTING_GUARD_CONTROL' -Rationale 'The all-zero IMAGE_IMPORT_DESCRIPTOR terminator must remain fully zeroed.' -Bytes $copy -Expectation MUST_REJECT -ExpectedDiagnostic 'Null import descriptor is not fully zeroed.' -ExpectedMutationOffset ([int]$offset) -ExpectedMutationValue ([UInt32]1)
    }

    $expectationFailures = @($script:cases | Where-Object { $_.expectation_mismatch })
    if ($expectationFailures.Count -ne 0) { throw "CA-4.9.4 $($expectationFailures.Count) required control(s) failed." }

    # The descriptor matrix contributes four mutations per non-null descriptor:
    # two TimeDateStamp values and two ForwarderChain observations. The two
    # null-terminator controls are mutations; the clean image is only a control.
    $caseCount = $script:cases.Count
    $mutationCount = @($script:cases | Where-Object { $_.mutated }).Count
    $positiveControlCount = @($script:cases | Where-Object { $_.classification -eq 'POSITIVE_CONTROL' }).Count
    $expectedMutationCount = ($descriptors.Count * 4) + 2
    $expectedCaseCount = $expectedMutationCount + 1
    if ($mutationCount -ne $expectedMutationCount -or $caseCount -ne $expectedCaseCount -or $positiveControlCount -ne 1) {
        throw ("CA-4.9.4 evidence inventory mismatch: cases={0}/{1}, mutations={2}/{3}, positiveControls={4}/1." -f $caseCount,$expectedCaseCount,$mutationCount,$expectedMutationCount,$positiveControlCount)
    }

    # Independently re-open every retained case file and compare size/hash with
    # the inventory record before serializing the report.
    $retainedFileHashFailures = New-Object 'System.Collections.Generic.List[string]'
    foreach ($case in $script:cases) {
        $retainedPath = Join-Path $out ([string]$case.retained_file)
        if (-not (Test-Path -LiteralPath $retainedPath -PathType Leaf)) {
            $retainedFileHashFailures.Add([string]$case.retained_file)
            continue
        }
        $retainedInfo = Get-Item -LiteralPath $retainedPath
        $retainedHash = Get-Hash $retainedPath
        if ([long]$retainedInfo.Length -ne [long]$case.bytes -or $retainedHash -ne [string]$case.sha256) {
            $retainedFileHashFailures.Add([string]$case.retained_file)
        }
    }
    if ($retainedFileHashFailures.Count -ne 0) {
        throw ("CA-4.9.4 retained case-file integrity failure(s): {0}" -f ($retainedFileHashFailures -join ', '))
    }

    # Verify that all four audit inputs remained byte-identical throughout the run.
    $inputHashesAfter = [ordered]@{
        compiler=(Get-Hash $compilerPath)
        verifier=(Get-Hash $verifierPath)
        fixture=(Get-Hash $fixturePath)
        test_driver=(Get-Hash $PSCommandPath)
    }
    $inputIntegrity = @(
        [pscustomobject]@{ role='stage0_compiler'; path=$compilerPath; before_sha256=$inputHashesBefore.compiler; after_sha256=$inputHashesAfter.compiler; unchanged=($inputHashesBefore.compiler -eq $inputHashesAfter.compiler) }
        [pscustomobject]@{ role='pe_verifier'; path=$verifierPath; before_sha256=$inputHashesBefore.verifier; after_sha256=$inputHashesAfter.verifier; unchanged=($inputHashesBefore.verifier -eq $inputHashesAfter.verifier) }
        [pscustomobject]@{ role='source_fixture'; path=$fixturePath; before_sha256=$inputHashesBefore.fixture; after_sha256=$inputHashesAfter.fixture; unchanged=($inputHashesBefore.fixture -eq $inputHashesAfter.fixture) }
        [pscustomobject]@{ role='test_driver'; path=$PSCommandPath; before_sha256=$inputHashesBefore.test_driver; after_sha256=$inputHashesAfter.test_driver; unchanged=($inputHashesBefore.test_driver -eq $inputHashesAfter.test_driver) }
    )
    $changedInputs = @($inputIntegrity | Where-Object { -not $_.unchanged })
    if ($changedInputs.Count -ne 0) { throw ("CA-4.9.4 audit input changed during execution: {0}" -f (($changedInputs | ForEach-Object { $_.role }) -join ', ')) }

    $report = [pscustomobject]@{
        schema='ca4-9-4-import-descriptor-timestamp-policy.v2'
        repository='Sharnou/Sharnou-Compiler'
        milestone='CA-4.9.4'
        report_correction='CA-4.9.4.1'
        disposition='STAGE0_IMPORT_TIMESTAMP_POLICY_QUALIFICATION'
        tested_commit=$env:GITHUB_SHA
        workflow_run_id=$env:GITHUB_RUN_ID
        workflow_run_attempt=$env:GITHUB_RUN_ATTEMPT
        runner_os=$env:RUNNER_OS
        powershell_version=$PSVersionTable.PSVersion.ToString()
        compiler_sha256=$inputHashesBefore.compiler
        verifier_sha256=$inputHashesBefore.verifier
        fixture_sha256=$inputHashesBefore.fixture
        test_driver_sha256=$inputHashesBefore.test_driver
        input_integrity=[pscustomobject]@{
            status='VERIFIED_UNCHANGED'
            inputs=$inputIntegrity
        }
        baseline=[pscustomobject]@{
            bytes=[long]$script:baseline.Length
            sha256=(Get-Hash $baselinePath)
            import_rva=('0x{0:X8}' -f $importRva)
            import_size=('0x{0:X8}' -f $importSize)
            descriptor_count=$descriptors.Count
            null_terminator_index=$terminatorIndex
            descriptors=@($descriptors.ToArray() | ForEach-Object {
                [pscustomobject]@{
                    index=$_.Index
                    file_offset=('0x{0:X}' -f $_.Offset)
                    time_date_stamp=('0x{0:X8}' -f $_.TimeDateStamp)
                    forwarder_chain=('0x{0:X8}' -f $_.ForwarderChain)
                }
            })
        }
        case_count=$caseCount
        mutation_count=$mutationCount
        positive_control_count=$positiveControlCount
        retained_case_file_count=$caseCount
        retained_case_files_hash_verified=$true
        retained_case_file_hash_failures=$retainedFileHashFailures.Count
        verifier_accepted_count=@($script:cases | Where-Object { $_.verifier_accepted }).Count
        verifier_rejected_count=@($script:cases | Where-Object { -not $_.verifier_accepted }).Count
        required_control_failures=$expectationFailures.Count
        reference_integrity_scope=[pscustomobject]@{
            status='NOT_INSPECTED_OUT_OF_SCOPE'
            claim='No integrity or unchanged-state conclusion is made for these historical references by this CA-4.9.4 run.'
            references=@(
                [pscustomobject]@{
                    name='H.4.0-E.3.2 frozen reference'
                    status='NOT_INSPECTED_OUT_OF_SCOPE'
                    hash_comparison_performed=$false
                    scope_note='The CA-4.9.4 test driver does not locate, read, hash, or write the E.3.2 frozen reference.'
                }
                [pscustomobject]@{
                    name='Historical M1-M6 reference'
                    status='NOT_INSPECTED_OUT_OF_SCOPE'
                    hash_comparison_performed=$false
                    scope_note='The CA-4.9.4 test driver does not locate, read, hash, or write the historical M1-M6 reference.'
                }
            )
        }
        cases=@($script:cases.ToArray())
    }
    $reportPath = Join-Path $out 'ca4-9-4-import-descriptor-timestamp-policy.v2.json'
    $report.evidence_directory_file_count = $caseCount + 2
    $report | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $reportPath -Encoding UTF8

    # Validate the serialized report and the complete contents of the dedicated
    # evidence directory, not just the in-memory objects used to create them.
    $writtenReport = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    if ($writtenReport.schema -ne 'ca4-9-4-import-descriptor-timestamp-policy.v2' -or
        [int]$writtenReport.case_count -ne $caseCount -or
        [int]$writtenReport.mutation_count -ne $mutationCount -or
        [int]$writtenReport.positive_control_count -ne $positiveControlCount -or
        $writtenReport.reference_integrity_scope.status -ne 'NOT_INSPECTED_OUT_OF_SCOPE') {
        throw 'CA-4.9.4 serialized v2 report failed its round-trip semantics check.'
    }
    if ($writtenReport.PSObject.Properties.Name -contains 'frozen_e3_2_reference_modified' -or
        $writtenReport.PSObject.Properties.Name -contains 'historical_m1_m6_reference_modified') {
        throw 'CA-4.9.4 v2 report contains a legacy hard-coded historical-reference claim.'
    }
    $evidenceFiles = @(Get-ChildItem -LiteralPath $out -File)
    if ($evidenceFiles.Count -ne ($caseCount + 2)) {
        throw ("CA-4.9.4 evidence directory contains {0} files; expected {1} (case files + baseline + report)." -f $evidenceFiles.Count,($caseCount + 2))
    }
    Write-Host ("CA-4.9.4 PASS: {0} cases; {1} mutated PE files; {2} positive control; {3} accepted; {4} rejected; {5} required-control failures." -f $caseCount,$mutationCount,$positiveControlCount,$report.verifier_accepted_count,$report.verifier_rejected_count,$expectationFailures.Count)
    Write-Host ("CA-4.9.4 report: {0}" -f $reportPath)
} catch {
    throw
}