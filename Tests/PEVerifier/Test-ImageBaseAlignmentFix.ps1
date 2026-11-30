[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA48ImageBaseFix'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing CA-4.8 input: $required" }
}
if (Test-Path -LiteralPath $buildRoot -PathType Container) { Remove-Item -LiteralPath $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$compilerHashBefore = (Get-FileHash -LiteralPath $compilerPath -Algorithm SHA256).Hash.ToLowerInvariant()
$verifierHashBefore = (Get-FileHash -LiteralPath $verifierPath -Algorithm SHA256).Hash.ToLowerInvariant()
$fixtureHashBefore = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testHashBefore = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
$script:assertions = 0
$script:cases = New-Object 'System.Collections.Generic.List[object]'

function Assert-CA48 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:assertions++
}
function Get-CA48Hash {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Read-CA48U16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4.8 U16 read outside file bounds.' }
    [BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-CA48U32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4.8 U32 read outside file bounds.' }
    [BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-CA48U64 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'CA-4.8 U64 read outside file bounds.' }
    [BitConverter]::ToUInt64($Bytes,$Offset)
}
function Write-CA48U64 {
    param([byte[]]$Bytes,[int]$Offset,[UInt64]$Value)
    if ($Offset -lt 0 -or ($Offset + 8) -gt $Bytes.Length) { throw 'CA-4.8 U64 write outside file bounds.' }
    [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,8)
}
function Convert-CA48RvaToRaw {
    param([UInt32]$Rva,[UInt32]$Size,[object[]]$Sections,[int]$FileSize)
    $start = [UInt64]$Rva
    $length = [UInt64]$Size
    $end = $start + $length
    foreach ($section in $Sections) {
        $sectionStart = [UInt64]$section.Rva
        $rawEndRva = $sectionStart + [UInt64]$section.RawSize
        if ($start -ge $sectionStart -and $end -le $rawEndRva) {
            $raw = [UInt64]$section.RawPointer + ($start - $sectionStart)
            if (($raw + $length) -gt [UInt64]$FileSize) { throw 'CA-4.8 RVA mapping exceeds file bounds.' }
            return [int]$raw
        }
    }
    throw ('CA-4.8 RVA 0x{0:X8} size 0x{1:X} is not wholly raw-backed.' -f $Rva,$Size)
}
function Get-CA48Layout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x200 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4.8 baseline has no bounded DOS header.' }
    $pe = [int](Read-CA48U32 $Bytes 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45 -or $Bytes[$pe + 2] -ne 0 -or $Bytes[$pe + 3] -ne 0) { throw 'CA-4.8 baseline has no bounded PE signature.' }
    if ((Read-CA48U16 $Bytes ($pe + 4)) -ne 0x8664) { throw 'CA-4.8 baseline is not AMD64.' }
    $sectionCount = [int](Read-CA48U16 $Bytes ($pe + 6))
    $optionalSize = [int](Read-CA48U16 $Bytes ($pe + 20))
    $optional = $pe + 24
    if ($sectionCount -ne 6 -or $optionalSize -lt 240 -or ($optional + $optionalSize) -gt $Bytes.Length) { throw 'CA-4.8 baseline has an unexpected section/optional-header shape.' }
    if ((Read-CA48U16 $Bytes $optional) -ne 0x20B) { throw 'CA-4.8 baseline is not PE32+.' }
    $sectionTable = $optional + $optionalSize
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        if (($h + 40) -gt $Bytes.Length) { throw 'CA-4.8 section header outside file.' }
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $sections.Add([pscustomobject]@{
            Name=$name
            VirtualSize=[UInt32](Read-CA48U32 $Bytes ($h + 8))
            Rva=[UInt32](Read-CA48U32 $Bytes ($h + 12))
            RawSize=[UInt32](Read-CA48U32 $Bytes ($h + 16))
            RawPointer=[UInt32](Read-CA48U32 $Bytes ($h + 20))
        })
    }
    $rdata = @($sections | Where-Object { $_.Name -eq '.rdata' })
    $reloc = @($sections | Where-Object { $_.Name -eq '.reloc' })
    if ($rdata.Count -ne 1 -or $reloc.Count -ne 1) { throw 'CA-4.8 requires one .rdata and one .reloc section.' }
    $imageBase = [UInt64](Read-CA48U64 $Bytes ($optional + 24))
    $entryRva = [UInt32](Read-CA48U32 $Bytes ($optional + 16))
    $relocRva = [UInt32](Read-CA48U32 $Bytes ($optional + 152))
    $relocSize = [UInt32](Read-CA48U32 $Bytes ($optional + 156))
    if ($relocSize -ne 12 -or $relocRva -ne $reloc[0].Rva) { throw 'CA-4.8 baseline does not match the Stage0 single-block relocation contract.' }
    $relocOffset = Convert-CA48RvaToRaw -Rva $relocRva -Size $relocSize -Sections $sections.ToArray() -FileSize $Bytes.Length
    $pageRva = [UInt32](Read-CA48U32 $Bytes $relocOffset)
    $blockSize = [UInt32](Read-CA48U32 $Bytes ($relocOffset + 4))
    $entry = [UInt16](Read-CA48U16 $Bytes ($relocOffset + 8))
    $padding = [UInt16](Read-CA48U16 $Bytes ($relocOffset + 10))
    $anchorRva64 = [UInt64]$pageRva + [UInt64]($entry -band 0x0FFF)
    if ($blockSize -ne 12 -or ($entry -shr 12) -ne 10 -or $padding -ne 0 -or $anchorRva64 -ne [UInt64]$rdata[0].Rva) { throw 'CA-4.8 baseline relocation must be one DIR64 for the .rdata image-base anchor.' }
    $anchorRva = [UInt32]$anchorRva64
    $anchorOffset = Convert-CA48RvaToRaw -Rva $anchorRva -Size 8 -Sections $sections.ToArray() -FileSize $Bytes.Length
    $anchorValue = [UInt64](Read-CA48U64 $Bytes $anchorOffset)
    if ($anchorValue -ne ($imageBase + [UInt64]$entryRva)) { throw 'CA-4.8 clean baseline relocation anchor does not equal ImageBase + entry RVA.' }
    [pscustomobject]@{
        ImageBaseOffset=($optional + 24)
        ImageBase=$imageBase
        EntryRva=$entryRva
        RelocRva=$relocRva
        RelocSize=$relocSize
        AnchorRva=$anchorRva
        AnchorOffset=$anchorOffset
        AnchorValue=$anchorValue
    }
}
function Invoke-CA48Verifier {
    param([string]$Path)
    try {
        $output = @(& $verifierPath -Path $Path 2>&1)
        [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) }
    }
    catch {
        [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' }
    }
}
function Add-CA48Mutation {
    param([string]$Name,[byte[]]$BaselineBytes,[UInt64]$NewImageBase,[bool]$UpdateAnchor,[bool]$ExpectedAccepted,[string]$ExpectedDiagnostic)
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    Write-CA48U64 -Bytes $copy -Offset $layout.ImageBaseOffset -Value $NewImageBase
    if ($UpdateAnchor) { Write-CA48U64 -Bytes $copy -Offset $layout.AnchorOffset -Value ([UInt64]($NewImageBase + [UInt64]$layout.EntryRva)) }
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $actual = Invoke-CA48Verifier -Path $path
    Assert-CA48 ([bool]($actual.Accepted -eq $ExpectedAccepted)) ("CA-4.8 $Name acceptance mismatch. Accepted=$($actual.Accepted); expected=$ExpectedAccepted; diagnostic=$($actual.Diagnostic)")
    if (-not $ExpectedAccepted -and -not [string]::IsNullOrWhiteSpace($ExpectedDiagnostic)) {
        Assert-CA48 ([string]$actual.Diagnostic -like "*$ExpectedDiagnostic*") ("CA-4.8 $Name was rejected for an unexpected reason: "+$actual.Diagnostic)
    }
    $actualBytes = [IO.File]::ReadAllBytes($path)
    $changedOffsets = New-Object 'System.Collections.Generic.List[int]'
    for ($i=0; $i -lt $BaselineBytes.Length; $i++) { if ($BaselineBytes[$i] -ne $actualBytes[$i]) { $changedOffsets.Add($i) } }
    $allowed = New-Object 'System.Collections.Generic.HashSet[int]'
    for ($i=0; $i -lt 8; $i++) {
        $null = $allowed.Add([int]$layout.ImageBaseOffset + $i)
        if ($UpdateAnchor) { $null = $allowed.Add([int]$layout.AnchorOffset + $i) }
    }
    foreach ($offset in $changedOffsets) { Assert-CA48 ($allowed.Contains($offset)) ("CA-4.8 mutation $Name changed unexpected file offset 0x{0:X}." -f $offset) }
    Assert-CA48 ($changedOffsets.Count -gt 0) "CA-4.8 mutation $Name did not change any PE bytes."
    $record = [pscustomobject]@{
        name=$Name
        expected_verifier_acceptance=$ExpectedAccepted
        verifier_accepted=[bool]$actual.Accepted
        verifier_diagnostic=$actual.Diagnostic
        image_base=('0x{0:X16}' -f $NewImageBase)
        image_base_alignment_remainder=('0x{0:X}' -f ($NewImageBase % 0x10000))
        anchor_updated=$UpdateAnchor
        resulting_anchor=('0x{0:X16}' -f [UInt64](Read-CA48U64 $actualBytes $layout.AnchorOffset))
        expected_anchor=('0x{0:X16}' -f [UInt64]($NewImageBase + [UInt64]$layout.EntryRva))
        changed_file_offsets=@($changedOffsets.ToArray() | ForEach-Object { '0x{0:X}' -f $_ })
        bytes=[long]$copy.Length
        sha256=(Get-CA48Hash $path)
    }
    $script:cases.Add($record)
    Write-Host ('CA-4.8 {0}: verifier {1}; ImageBase alignment remainder 0x{2:X}.' -f $Name,$(if ($actual.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),($NewImageBase % 0x10000))
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not produce the CA-4.8 baseline PE.' }
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-CA48Layout -Bytes $baselineBytes
    $baselineVerify = Invoke-CA48Verifier -Path $baselinePath
    Assert-CA48 ([bool]$baselineVerify.Accepted) ("Clean compiler-generated PE was rejected: "+$baselineVerify.Diagnostic)
    Assert-CA48 (($layout.ImageBase % 0x10000) -eq 0) 'The clean Stage0 ImageBase must be 64-KiB aligned.'
    Assert-CA48 ($layout.AnchorValue -eq ($layout.ImageBase + [UInt64]$layout.EntryRva)) 'The clean ImageBase anchor must be self-consistent.'
    Write-Host ('Clean baseline ImageBase=0x{0:X16}, EntryRVA=0x{1:X8}, anchor RVA=0x{2:X8}.' -f $layout.ImageBase,$layout.EntryRva,$layout.AnchorRva)
    if ($layout.ImageBase -gt ([UInt64]::MaxValue - 0x10000)) { throw 'CA-4.8 baseline ImageBase cannot be increased safely for controls.' }
    $unalignedBase = [UInt64]($layout.ImageBase + 0x1000)
    $alignedBase = [UInt64]($layout.ImageBase + 0x10000)
    Assert-CA48 (($unalignedBase % 0x10000) -ne 0) 'The unaligned ImageBase mutation did not violate 64-KiB alignment.'
    Assert-CA48 (($alignedBase % 0x10000) -eq 0) 'The aligned ImageBase control is not 64-KiB aligned.'
    Add-CA48Mutation -Name 'ImageBase-Unaligned-Anchor-Preserved' -BaselineBytes $baselineBytes -NewImageBase $unalignedBase -UpdateAnchor $true -ExpectedAccepted $false -ExpectedDiagnostic 'ImageBase is not 64-KiB aligned.'
    Add-CA48Mutation -Name 'ImageBase-Aligned-Relocation-Control' -BaselineBytes $baselineBytes -NewImageBase $alignedBase -UpdateAnchor $true -ExpectedAccepted $true -ExpectedDiagnostic ''
    Add-CA48Mutation -Name 'ImageBase-Aligned-Anchor-Stale-Control' -BaselineBytes $baselineBytes -NewImageBase $alignedBase -UpdateAnchor $false -ExpectedAccepted $false -ExpectedDiagnostic 'Relocation anchor does not equal ImageBase + entry-point RVA.'

    $compilerHashAfter = Get-CA48Hash $compilerPath
    $verifierHashAfter = Get-CA48Hash $verifierPath
    $fixtureHashAfter = Get-CA48Hash $fixturePath
    $testHashAfter = Get-CA48Hash $PSCommandPath
    Assert-CA48 ($compilerHashBefore -ceq $compilerHashAfter) 'CA-4.8 changed the Stage0 compiler source.'
    Assert-CA48 ($verifierHashBefore -ceq $verifierHashAfter) 'CA-4.8 changed the PE verifier during audit.'
    Assert-CA48 ($fixtureHashBefore -ceq $fixtureHashAfter) 'CA-4.8 changed the source fixture.'
    Assert-CA48 ($testHashBefore -ceq $testHashAfter) 'CA-4.8 test source changed during execution.'
    Assert-CA48 ($script:cases.Count -eq 3) 'CA-4.8 expected exactly three independent ImageBase mutations.'
    $accepted = @($script:cases | Where-Object { $_.verifier_accepted }).Count
    $rejected = @($script:cases | Where-Object { -not $_.verifier_accepted }).Count
    $mismatches = @($script:cases | Where-Object { [bool]$_.verifier_accepted -ne [bool]$_.expected_verifier_acceptance }).Count
    Assert-CA48 ($accepted -eq 1 -and $rejected -eq 2 -and $mismatches -eq 0) ("CA-4.8 post-fix observation mismatch: accepted=$accepted rejected=$rejected mismatches=$mismatches.")
    $report = [ordered]@{
        schema_version=1
        audit='CA-4.8-IMAGEBASE-64K-ALIGNMENT-FIX'
        mode='POST_FIX_WINDOWS_MUTATION_VERIFICATION'
        disposition=[string]$(if ($mismatches -eq 0 -and $accepted -eq 1 -and $rejected -eq 2) { 'UNALIGNED_IMAGEBASE_REJECTED_ALIGNED_CONTROL_ACCEPTED' } else { 'IMAGEBASE_OBSERVATION_DIVERGED_FROM_EXPECTATION' })
        repository='Sharnou/Sharnou-Compiler'
        compiler_source_sha256=$compilerHashBefore
        compiler_source_sha256_after=$compilerHashAfter
        verifier_source_sha256=$verifierHashBefore
        verifier_source_sha256_after=$verifierHashAfter
        fixture_source_sha256=$fixtureHashBefore
        fixture_source_sha256_after=$fixtureHashAfter
        test_source_sha256=$testHashBefore
        test_source_sha256_after=$testHashAfter
        baseline=[ordered]@{
            bytes=[long]$baselineBytes.Length
            sha256=(Get-CA48Hash $baselinePath)
            image_base=('0x{0:X16}' -f $layout.ImageBase)
            image_base_alignment_remainder=('0x{0:X}' -f ($layout.ImageBase % 0x10000))
            entry_rva=('0x{0:X8}' -f $layout.EntryRva)
            relocation_target_rva=('0x{0:X8}' -f $layout.AnchorRva)
            anchor_value=('0x{0:X16}' -f $layout.AnchorValue)
            verifier_accepted=[bool]$baselineVerify.Accepted
        }
        mutation_count=$script:cases.Count
        accepted_mutations=$accepted
        rejected_mutations=$rejected
        expectation_mismatches=$mismatches
        assertions=([int]($script:assertions + 1))
        mutations=$script:cases.ToArray()
        compiler_modified=$false
        verifier_modified=$false
        fixture_modified=$false
        frozen_e3_2_reference_modified=$false
    }
    $reportPath = Join-Path $buildRoot 'ca4-8-imagebase-fix.v1.json'
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 12),$encoding)
    $parsedReport = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    if ([string]$parsedReport.audit -cne [string]$report.audit -or
        [string]$parsedReport.disposition -cne [string]$report.disposition -or
        [int]$parsedReport.assertions -ne ([int]$script:assertions + 1) -or
        [int]$parsedReport.mutation_count -ne $script:cases.Count -or
        [int]$parsedReport.accepted_mutations -ne $accepted -or
        [int]$parsedReport.rejected_mutations -ne $rejected -or
        [int]$parsedReport.expectation_mismatches -ne $mismatches) {
        throw 'CA-4.8 serialized evidence report does not match the observed mutation results or assertion total.'
    }
    $script:assertions++
    Write-Host ('CA-4.8 finding: {0}; accepted={1}, rejected={2}, mismatches={3}; assertions={4}.' -f $report.disposition,$accepted,$rejected,$mismatches,$script:assertions)
    Write-Host ('Evidence: {0}' -f $reportPath)
    Write-Host 'PASS: clean/aligned ImageBase controls accepted; unaligned ImageBase and stale-anchor controls rejected.'
}
catch {
    Write-Host ('CA-4.8 ImageBase repair verification failed: ' + $_.Exception.Message) -ForegroundColor Red
    throw
}
