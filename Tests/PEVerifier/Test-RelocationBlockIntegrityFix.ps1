[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA46RelocationFix'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)

foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing CA-4.6 input: $required" }
}
if (Test-Path -LiteralPath $buildRoot -PathType Container) { Remove-Item -LiteralPath $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$compilerHashBefore = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHashBefore = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
$fixtureHashBefore = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testHashBefore = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$script:assertions = 0
$script:cases = New-Object 'System.Collections.Generic.List[object]'

function Assert-CA46 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:assertions++
}
function Get-CA46Hash {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Read-CA46U16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.6 U16 read outside file bounds.' }
    [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-CA46U32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.6 U32 read outside file bounds.' }
    [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Write-CA46U16 {
    param([byte[]]$Bytes,[int]$Offset,[UInt16]$Value)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.6 U16 write outside file bounds.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,2)
}
function Write-CA46U32 {
    param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.6 U32 write outside file bounds.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4)
}
function Get-CA46PeLayout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x200 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4.6 baseline has no bounded DOS header.' }
    $pe = [int](Read-CA46U32 $Bytes 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'CA-4.6 baseline has no bounded PE signature.' }
    if ((Read-CA46U16 $Bytes ($pe + 4)) -ne 0x8664) { throw 'CA-4.6 baseline is not AMD64.' }
    $sectionCount = [int](Read-CA46U16 $Bytes ($pe + 6))
    $optionalSize = [int](Read-CA46U16 $Bytes ($pe + 20))
    $optional = $pe + 24
    if ($sectionCount -ne 6 -or $optionalSize -lt 240 -or ($optional + $optionalSize) -gt $Bytes.Length) { throw 'CA-4.6 baseline has an unexpected section/optional-header shape.' }
    if ((Read-CA46U16 $Bytes $optional) -ne 0x20B) { throw 'CA-4.6 baseline is not PE32+.' }
    $sectionTable = $optional + $optionalSize
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        if (($h + 40) -gt $Bytes.Length) { throw 'CA-4.6 section header outside file.' }
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            VirtualSize=[UInt32](Read-CA46U32 $Bytes ($h + 8))
            Rva=[UInt32](Read-CA46U32 $Bytes ($h + 12))
            RawSize=[UInt32](Read-CA46U32 $Bytes ($h + 16))
            RawPointer=[UInt32](Read-CA46U32 $Bytes ($h + 20))
        })
    }
    $relocRva = [UInt32](Read-CA46U32 $Bytes ($optional + 152))
    $relocSize = [UInt32](Read-CA46U32 $Bytes ($optional + 156))
    $relocSection = @($sections | Where-Object { $_.Name -eq '.reloc' })
    $rdataSection = @($sections | Where-Object { $_.Name -eq '.rdata' })
    if ($relocSection.Count -ne 1 -or $rdataSection.Count -ne 1) { throw 'CA-4.6 requires exactly one .reloc and one .rdata section.' }
    if ($relocSize -ne 12 -or $relocRva -ne $relocSection[0].Rva) { throw 'CA-4.6 expected Stage0 single-block relocation-directory layout.' }
    $rawOffset = [UInt64]$relocSection[0].RawPointer + ([UInt64]$relocRva - [UInt64]$relocSection[0].Rva)
    if (($rawOffset + 12) -gt [UInt64]$Bytes.Length) { throw 'CA-4.6 relocation block is not completely raw-backed.' }
    $pageRva = [UInt32](Read-CA46U32 $Bytes ([int]$rawOffset))
    $blockSize = [UInt32](Read-CA46U32 $Bytes ([int]$rawOffset + 4))
    $entry = [UInt16](Read-CA46U16 $Bytes ([int]$rawOffset + 8))
    $padding = [UInt16](Read-CA46U16 $Bytes ([int]$rawOffset + 10))
    $targetRva = [UInt64]$pageRva + [UInt64]($entry -band 0x0FFF)
    if ($blockSize -ne 12 -or ($entry -shr 12) -ne 10 -or $targetRva -ne [UInt64]$rdataSection[0].Rva -or $padding -ne 0) {
        throw 'CA-4.6 clean baseline relocation bytes do not match the Stage0 DIR64 anchor.'
    }
    [pscustomobject]@{
        RelocRva=$relocRva
        RelocSize=$relocSize
        RelocRawOffset=[int]$rawOffset
        PageRva=$pageRva
        BlockSize=$blockSize
        Entry=$entry
        Padding=$padding
        TargetRva=[UInt32]$targetRva
        RdataRva=[UInt32]$rdataSection[0].Rva
    }
}
function Invoke-CA46Verifier {
    param([string]$Path)
    try {
        $output = @(& $verifierPath -Path $Path 2>&1)
        [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    }
    catch {
        [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Add-CA46Mutation {
    param(
        [string]$Name,
        [byte[]]$BaselineBytes,
        [scriptblock]$Mutator,
        [bool]$ExpectedAccepted,
        [string]$ExpectedDiagnostic
    )
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    & $Mutator $copy
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA46Verifier $path
    Assert-CA46 ([bool]($actual.Accepted -eq $ExpectedAccepted)) (
        "CA-4.6 $Name acceptance mismatch. Accepted=$($actual.Accepted); expected=$ExpectedAccepted; diagnostic=$($actual.Diagnostic)"
    )
    if (-not $ExpectedAccepted -and -not [string]::IsNullOrWhiteSpace($ExpectedDiagnostic)) {
        Assert-CA46 ([string]$actual.Diagnostic -like "*$ExpectedDiagnostic*") (
            "CA-4.6 $Name rejected for an unexpected reason: $($actual.Diagnostic)"
        )
    }
    $record = [pscustomobject]@{
        name=$Name
        expected_verifier_acceptance=$ExpectedAccepted
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        bytes=[long]$copy.Length
        sha256=(Get-CA46Hash $path)
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.6 {0}: {1}; {2}' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$(if ($ExpectedAccepted) { 'expected acceptance' } else { 'expected rejection' }))
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not produce the CA-4.6 baseline PE.' }
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA46PeLayout $baselineBytes
    $clean = Invoke-CA46Verifier $baselinePath
    Assert-CA46 ([bool]$clean.Accepted) ("Clean Stage0 baseline was rejected: "+$clean.Diagnostic)
    Assert-CA46 (($layout.PageRva % 0x1000) -eq 0) 'Clean relocation PageRVA must be 4-KiB aligned.'
    Write-Host ('Clean relocation block: PageRVA=0x{0:X8}; SizeOfBlock=0x{1:X}; DIR64 target=0x{2:X8}.' -f $layout.PageRva,$layout.BlockSize,$layout.TargetRva)

    $unalignedPage = [UInt32]($layout.RdataRva - 8)
    $targetPreservingEntry = [UInt16]0xA008
    $preservedTarget = [UInt64]$unalignedPage + [UInt64]($targetPreservingEntry -band 0x0FFF)
    Assert-CA46 (($unalignedPage % 0x1000) -ne 0 -and $preservedTarget -eq [UInt64]$layout.TargetRva) 'PageRVA mutant must violate alignment while preserving the exact DIR64 target.'

    Add-CA46Mutation -Name 'Reloc-PageRva-Unaligned-TargetPreserved' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'PageRVA is not 4-KiB aligned.' -Mutator {
        param($bytes)
        Write-CA46U32 -Bytes $bytes -Offset $layout.RelocRawOffset -Value $unalignedPage
        Write-CA46U16 -Bytes $bytes -Offset ($layout.RelocRawOffset + 8) -Value $targetPreservingEntry
    }
    Add-CA46Mutation -Name 'Reloc-BlockSize-TooSmall' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'Expected one 12-byte base-relocation block.' -Mutator {
        param($bytes)
        Write-CA46U32 -Bytes $bytes -Offset ($layout.RelocRawOffset + 4) -Value ([UInt32]8)
    }
    Add-CA46Mutation -Name 'Reloc-BlockSize-Odd' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'Expected one 12-byte base-relocation block.' -Mutator {
        param($bytes)
        Write-CA46U32 -Bytes $bytes -Offset ($layout.RelocRawOffset + 4) -Value ([UInt32]11)
    }
    Add-CA46Mutation -Name 'Reloc-Type-Unsupported' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'does not contain one DIR64 relocation' -Mutator {
        param($bytes)
        Write-CA46U16 -Bytes $bytes -Offset ($layout.RelocRawOffset + 8) -Value ([UInt16]0x3000)
    }
    Add-CA46Mutation -Name 'Reloc-DIR64-Target-Mismatch' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'does not contain one DIR64 relocation' -Mutator {
        param($bytes)
        Write-CA46U16 -Bytes $bytes -Offset ($layout.RelocRawOffset + 8) -Value ([UInt16]0xA001)
    }
    Add-CA46Mutation -Name 'Reloc-Nonzero-Padding' -BaselineBytes $baselineBytes -ExpectedAccepted $false -ExpectedDiagnostic 'does not contain one DIR64 relocation' -Mutator {
        param($bytes)
        Write-CA46U16 -Bytes $bytes -Offset ($layout.RelocRawOffset + 10) -Value ([UInt16]1)
    }

    $compilerHashAfter = Get-CA46Hash $compilerPath
    $verifierHashAfter = Get-CA46Hash $verifierPath
    $fixtureHashAfter = Get-CA46Hash $fixturePath
    $testHashAfter = Get-CA46Hash $PSCommandPath
    Assert-CA46 ($compilerHashBefore -ceq $compilerHashAfter) 'CA-4.6 modified the Stage0 compiler source.'
    Assert-CA46 ($verifierHashBefore -ceq $verifierHashAfter) 'CA-4.6 modified the PE verifier source during execution.'
    Assert-CA46 ($fixtureHashBefore -ceq $fixtureHashAfter) 'CA-4.6 modified the source fixture.'
    Assert-CA46 ($testHashBefore -ceq $testHashAfter) 'CA-4.6 test source changed during execution.'

    Assert-CA46 ($script:cases.Count -eq 6) 'CA-4.6 expected six malformed relocation cases.'
    $accepted = @($script:cases | Where-Object { $_.verifier_accepted }).Count
    Assert-CA46 ($accepted -eq 0) 'CA-4.6 must reject all six malformed relocation images.'
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.6-BASE-RELOCATION-PAGERVA-FIX'
        disposition='PAGE_RVA_ALIGNMENT_ENFORCED; ALL_MALFORMED_MUTANTS_REJECTED'
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA46Hash $baselinePath)
            relocation_directory_rva=('0x{0:X8}' -f $layout.RelocRva)
            relocation_directory_size=$layout.RelocSize
            relocation_raw_offset=('0x{0:X8}' -f $layout.RelocRawOffset)
            page_rva=('0x{0:X8}' -f $layout.PageRva)
            size_of_block=$layout.BlockSize
            dir64_target_rva=('0x{0:X8}' -f $layout.TargetRva)
            verifier_accepted=[bool]$clean.Accepted
        }
        mutation_count=$script:cases.Count
        accepted_mutations=$accepted
        rejected_mutations=($script:cases.Count - $accepted)
        assertions=$script:assertions
        cases=$script:cases.ToArray()
        compiler_sha256_before=$compilerHashBefore
        compiler_sha256_after=$compilerHashAfter
        verifier_sha256_before=$verifierHashBefore
        verifier_sha256_after=$verifierHashAfter
        fixture_sha256_before=$fixtureHashBefore
        fixture_sha256_after=$fixtureHashAfter
        test_sha256_before=$testHashBefore
        test_sha256_after=$testHashAfter
    }
    $reportPath = Join-Path $buildRoot 'ca4-6-relocation-block-fix.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 12),$encoding)
    $null = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $script:assertions++
    Write-Host ('CA-4.6 result: {0}; {1} malformed variants rejected; {2} assertions passed.' -f $report.disposition,$report.rejected_mutations,$script:assertions)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host 'PASS: clean PE accepted; unaligned PageRVA and all five relocation negative controls rejected.'
}
catch {
    Write-Host ('CA-4.6 relocation repair test failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
