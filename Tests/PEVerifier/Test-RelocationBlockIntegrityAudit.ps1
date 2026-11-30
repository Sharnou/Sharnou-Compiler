[CmdletBinding()]
param([switch]$RequirePageAlignment)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA4RelocationAudit'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
$script:checks = 0
$script:observations = New-Object 'System.Collections.Generic.List[object]'
$compilerHashBefore = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHashBefore = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
$fixtureHashBefore = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()

foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing CA-4.5 relocation audit input: $required" }
}
if (Test-Path -LiteralPath $buildRoot -PathType Container) { Remove-Item -LiteralPath $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

function Get-AuditHash { param([string]$Path) (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Read-AuditU16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.5 U16 read outside file.' }
    [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.5 U32 read outside file.' }
    [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Write-AuditU16 {
    param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.5 U16 write outside file.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2)
}
function Write-AuditU32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.5 U32 write outside file.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
}
function Convert-AuditRvaToRaw {
    param([UInt32]$Rva,[UInt32]$Size,[object[]]$Sections,[int]$FileSize)
    foreach ($section in $Sections) {
        $span = [UInt64][Math]::Max([UInt64]$section.VirtualSize,[UInt64]$section.RawSize)
        $start = [UInt64]$section.Rva
        $end = $start + $span
        $requestedEnd = [UInt64]$Rva + [UInt64]$Size
        if ([UInt64]$Rva -ge $start -and $requestedEnd -le ($start + [UInt64]$section.RawSize)) {
            $delta = [UInt64]$Rva - $start
            $raw = [UInt64]$section.RawPointer + $delta
            if (($raw + [UInt64]$Size) -gt [UInt64]$FileSize) { throw 'CA-4.5 RVA mapping exceeds the file.' }
            return [int]$raw
        }
    }
    throw ('CA-4.5 RVA 0x{0:X8} size 0x{1:X} is not wholly raw-backed by one section.' -f $Rva,$Size)
}
function Get-AuditLayout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x200 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4.5 baseline has no complete DOS header.' }
    $pe = [int](Read-AuditU32 $Bytes 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'CA-4.5 baseline has no bounded PE signature.' }
    if ((Read-AuditU16 $Bytes ($pe + 4)) -ne 0x8664) { throw 'CA-4.5 baseline is not AMD64.' }
    $count = [int](Read-AuditU16 $Bytes ($pe + 6))
    $optionalSize = [int](Read-AuditU16 $Bytes ($pe + 20))
    $opt = $pe + 24
    if ($count -ne 6 -or $optionalSize -lt 240 -or ($opt + $optionalSize) -gt $Bytes.Length) { throw 'CA-4.5 baseline section/optional-header shape is unexpected.' }
    if ((Read-AuditU16 $Bytes $opt) -ne 0x20B) { throw 'CA-4.5 baseline is not PE32+.' }
    if ((Read-AuditU32 $Bytes ($opt + 108)) -lt 16) { throw 'CA-4.5 baseline has fewer than 16 data directories.' }
    $sectionTable = $opt + $optionalSize
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i = 0; $i -lt $count; $i++) {
        $h = $sectionTable + ($i * 40)
        if (($h + 40) -gt $Bytes.Length) { throw 'CA-4.5 section header outside the file.' }
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            Rva=[UInt32](Read-AuditU32 $Bytes ($h + 12))
            VirtualSize=[UInt32](Read-AuditU32 $Bytes ($h + 8))
            RawSize=[UInt32](Read-AuditU32 $Bytes ($h + 16))
            RawPointer=[UInt32](Read-AuditU32 $Bytes ($h + 20))
        })
    }
    $relocRva = [UInt32](Read-AuditU32 $Bytes ($opt + 152))
    $relocSize = [UInt32](Read-AuditU32 $Bytes ($opt + 156))
    $rdata = @($sections | Where-Object { $_.Name -eq '.rdata' })
    $relocSection = @($sections | Where-Object { $_.Name -eq '.reloc' })
    if ($rdata.Count -ne 1 -or $relocSection.Count -ne 1) { throw 'CA-4.5 expected exactly one .rdata and one .reloc section.' }
    if ($relocRva -eq 0 -or $relocSize -ne 12 -or $relocRva -ne $relocSection[0].Rva) { throw 'CA-4.5 baseline does not have the expected single-block relocation directory contract.' }
    $relocOffset = Convert-AuditRvaToRaw -Rva $relocRva -Size $relocSize -Sections $sections.ToArray() -FileSize $Bytes.Length
    $pageRva = [UInt32](Read-AuditU32 $Bytes $relocOffset)
    $blockSize = [UInt32](Read-AuditU32 $Bytes ($relocOffset + 4))
    $entry = [UInt16](Read-AuditU16 $Bytes ($relocOffset + 8))
    $padding = [UInt16](Read-AuditU16 $Bytes ($relocOffset + 10))
    $targetRva = [UInt64]$pageRva + [UInt64]($entry -band 0x0FFF)
    if ($blockSize -ne 12 -or ($entry -shr 12) -ne 10 -or $targetRva -ne [UInt64]$rdata[0].Rva -or $padding -ne 0) {
        throw 'CA-4.5 clean baseline relocation block does not match the current Stage0 DIR64 anchor contract.'
    }
    return [pscustomobject]@{
        PeOffset=$pe
        OptionalHeaderOffset=$opt
        SectionTableOffset=$sectionTable
        Sections=@($sections.ToArray())
        RelocRva=$relocRva
        RelocSize=$relocSize
        RelocOffset=$relocOffset
        RelocPageRva=$pageRva
        RelocBlockSize=$blockSize
        RelocEntry=$entry
        RelocPadding=$padding
        RelocTargetRva=[UInt32]$targetRva
        RdataRva=[UInt32]$rdata[0].Rva
        RdataName='.rdata'
    }
}
function Invoke-AuditVerifier {
    param([string]$Path)
    try {
        $output = @(& $verifierPath -Path $Path 2>&1)
        [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    }
    catch {
        [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Add-AuditMutation {
    param([string]$Name,[byte[]]$BaselineBytes,[scriptblock]$Mutator,[string]$Rationale,[bool]$ExpectedAccepted,[string]$ExpectedDiagnostic)
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    & $Mutator $copy
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $verify = Invoke-AuditVerifier -Path $path
    $record = [pscustomobject]@{
        name=$Name
        rationale=$Rationale
        expected_verifier_acceptance=$ExpectedAccepted
        expected_rejection_diagnostic=$ExpectedDiagnostic
        verifier_accepted=[bool]$verify.Accepted
        verifier_diagnostic=$verify.Diagnostic
        bytes=[long]$copy.Length
        sha256=(Get-AuditHash $path)
    }
    $script:observations.Add($record)
    Write-Host ('{0}: verifier {1}; expected {2}.' -f $Name,$(if ($verify.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$(if ($ExpectedAccepted) { 'ACCEPTED' } else { 'REJECTED' }))
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not produce the CA-4.5 baseline PE.' }
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-AuditLayout $baselineBytes
    $baselineVerify = Invoke-AuditVerifier $baselinePath
    $script:checks++
    if (-not $baselineVerify.Accepted) { throw ('Clean CA-4.5 baseline was rejected: '+$baselineVerify.Diagnostic) }
    if (($layout.RelocPageRva % 0x1000) -ne 0) { throw 'The clean relocation block PageRVA is not page-aligned.' }
    if (($layout.RdataRva -lt 8) -or (($layout.RdataRva % 0x1000) -ne 0)) { throw 'The clean .rdata RVA cannot construct a page-misalignment-preserving target mutation.' }
    $misalignedPageRva = [UInt32]($layout.RdataRva - 8)
    $misalignedEntry = [UInt16]0xA008
    $preservedTarget = [UInt64]$misalignedPageRva + [UInt64]($misalignedEntry -band 0x0FFF)
    $script:checks++
    if ($preservedTarget -ne [UInt64]$layout.RelocTargetRva -or ($misalignedPageRva % 0x1000) -eq 0) {
        throw 'CA-4.5 crafted PageRVA mutation does not preserve the DIR64 target while violating 4-KiB alignment.'
    }
    Write-Host ('Clean relocation block: PageRVA=0x{0:X8}, SizeOfBlock=0x{1:X}, target=0x{2:X8}.' -f $layout.RelocPageRva,$layout.RelocBlockSize,$layout.RelocTargetRva)
    Add-AuditMutation -Name 'Reloc-PageRva-Unaligned-TargetPreserved' -BaselineBytes $baselineBytes -Rationale 'Change PageRVA to .rdata RVA minus eight and change the DIR64 low-12-bit offset to eight. The effective target remains exactly .rdata, but IMAGE_BASE_RELOCATION.VirtualAddress is no longer 4-KiB page-aligned.' -ExpectedAccepted ([bool](-not $RequirePageAlignment)) -ExpectedDiagnostic 'Base relocation block PageRVA is not 4-KiB aligned.' -Mutator {
        param($bytes)
        Write-AuditU32 -Bytes $bytes -Offset $layout.RelocOffset -Value $misalignedPageRva
        Write-AuditU16 -Bytes $bytes -Offset ($layout.RelocOffset + 8) -Value $misalignedEntry
    }
    Add-AuditMutation -Name 'Reloc-BlockSize-TooSmall' -BaselineBytes $baselineBytes -Rationale 'Set SizeOfBlock to eight bytes, below the minimum eight-byte header plus the required DIR64 relocation entry and padding.' -ExpectedAccepted $false -ExpectedDiagnostic 'Expected one 12-byte base-relocation block.' -Mutator {
        param($bytes)
        Write-AuditU32 -Bytes $bytes -Offset ($layout.RelocOffset + 4) -Value ([UInt32]8)
    }
    Add-AuditMutation -Name 'Reloc-BlockSize-Odd' -BaselineBytes $baselineBytes -Rationale 'Set SizeOfBlock to eleven, an odd byte count, while leaving the directory range and relocation entries unchanged.' -ExpectedAccepted $false -ExpectedDiagnostic 'Expected one 12-byte base-relocation block.' -Mutator {
        param($bytes)
        Write-AuditU32 -Bytes $bytes -Offset ($layout.RelocOffset + 4) -Value ([UInt32]11)
    }
    Add-AuditMutation -Name 'Reloc-Type-Unsupported' -BaselineBytes $baselineBytes -Rationale 'Change the entry type from DIR64 (10) to HIGHLOW (3) while preserving the offset and target bytes.' -ExpectedAccepted $false -ExpectedDiagnostic 'Base relocation does not contain one DIR64 relocation for the .rdata anchor.' -Mutator {
        param($bytes)
        Write-AuditU16 -Bytes $bytes -Offset ($layout.RelocOffset + 8) -Value ([UInt16]0x3000)
    }
    $compilerHashAfter = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $verifierHashAfter = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashAfter = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $compilerUnchanged = $compilerHashBefore -ceq $compilerHashAfter
    $verifierUnchanged = $verifierHashBefore -ceq $verifierHashAfter
    $fixtureUnchanged = $fixtureHashBefore -ceq $fixtureHashAfter
    $script:checks += 3
    if (-not $compilerUnchanged -or -not $verifierUnchanged -or -not $fixtureUnchanged) { throw 'CA-4.5 audit modified or unexpectedly changed a pinned source input.' }
    $accepted = @($script:observations | Where-Object { $_.verifier_accepted }).Count
    $rejected = @($script:observations | Where-Object { -not $_.verifier_accepted }).Count
    $expectationMismatch = @($script:observations | Where-Object { [bool]$_.verifier_accepted -ne [bool]$_.expected_verifier_acceptance }).Count
    $diagnosticMismatch = @($script:observations | Where-Object { -not $_.verifier_accepted -and -not ([string]$_.verifier_diagnostic).Contains([string]$_.expected_rejection_diagnostic) }).Count
    $expectedAccepted = if ($RequirePageAlignment) { 0 } else { 1 }
    $expectedRejected = 4 - $expectedAccepted
    $mode = if ($RequirePageAlignment) { 'POST_FIX_WINDOWS_REJECTION_VERIFICATION' } else { 'PRE_FIX_WINDOWS_MUTATION_OBSERVATION' }
    $disposition = if ($RequirePageAlignment) { if ($accepted -eq 0 -and $rejected -eq 4 -and $expectationMismatch -eq 0 -and $diagnosticMismatch -eq 0) { 'ALL_RELOCATION_MUTATIONS_REJECTED' } else { 'RELOCATION_PAGE_RVA_REPAIR_FAILED' } } elseif ($expectationMismatch -eq 0 -and $diagnosticMismatch -eq 0 -and $accepted -eq 1) { 'UNALIGNED_PAGERVA_ACCEPTED; OTHER_BLOCK_GUARDS_REJECTED' } else { 'RELOCATION_OBSERVATION_DIVERGED_FROM_EXPECTATION' }
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.5-BASE-RELOCATION-BLOCK-INTEGRITY'
        mode=$mode
        disposition=$disposition
        repository='Sharnou/Sharnou-Compiler'
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-AuditHash $baselinePath)
            reloc_directory_rva=('0x{0:X8}' -f $layout.RelocRva)
            reloc_directory_size=$layout.RelocSize
            reloc_raw_offset=('0x{0:X8}' -f $layout.RelocOffset)
            page_rva=('0x{0:X8}' -f $layout.RelocPageRva)
            size_of_block=$layout.RelocBlockSize
            relocation_entry=('0x{0:X4}' -f $layout.RelocEntry)
            relocation_type=($layout.RelocEntry -shr 12)
            relocation_target_rva=('0x{0:X8}' -f $layout.RelocTargetRva)
            rdata_rva=('0x{0:X8}' -f $layout.RdataRva)
            verifier_accepted=$baselineVerify.Accepted
        }
        mutation_count=$script:observations.Count
        accepted_mutations=$accepted
        rejected_mutations=$rejected
        expected_accepted_mutations=$expectedAccepted
        expected_rejected_mutations=$expectedRejected
        expectation_mismatches=$expectationMismatch
        diagnostic_mismatches=$diagnosticMismatch
        assertions=$script:checks
        mutations=$script:observations.ToArray()
        compiler_modified=([bool](-not $compilerUnchanged))
        verifier_modified=([bool](-not $verifierUnchanged))
        fixture_modified=([bool](-not $fixtureUnchanged))
        frozen_e3_2_reference_modified=$false
    }
    $reportName = if ($RequirePageAlignment) { 'ca4-6-relocation-block-fix.v1.json' } else { 'ca4-5-relocation-block-audit.v1.json' }
    $reportPath = Join-Path $buildRoot $reportName
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 12),$encoding)
    $null = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    Write-Host ('{0} result: {1}; accepted={2}, rejected={3}, expectation mismatches={4}, diagnostic mismatches={5}.' -f $mode,$disposition,$accepted,$rejected,$expectationMismatch,$diagnosticMismatch)
    Write-Host ('Evidence: {0}' -f $reportPath)
    $script:checks++
    if ($expectationMismatch -ne 0 -or $diagnosticMismatch -ne 0 -or $accepted -ne $expectedAccepted -or $rejected -ne $expectedRejected) {
        throw ([string]$(if ($RequirePageAlignment) { 'CA-4.6 requires clean PE accepted and all four malformed relocation mutants rejected with specific diagnostics.' } else { 'CA-4.5 pre-fix audit expected one unaligned PageRVA acceptance and three existing guard rejections.' }))
    }
    Write-Host ([string]$(if ($RequirePageAlignment) { 'PASS: CA-4.6 rejects the unaligned PageRVA mutation and retains all relocation guards.' } else { 'PASS: CA-4.5 pre-fix relocation PageRVA alignment gap reproduced; block-size/type guards remain active.' }))
}
catch {
    Write-Host ('CA-4.5 relocation audit failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
