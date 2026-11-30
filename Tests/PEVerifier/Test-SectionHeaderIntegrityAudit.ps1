[CmdletBinding()]
param([switch]$RequireRejection)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$fixturePath = Join-Path $root 'Examples\ControlFlow\ComparisonPrecedence.sharnou'
$buildRoot = Join-Path $root 'Build\CA4SectionHeaderAudit'
$encoding = [System.Text.UTF8Encoding]::new($false,$true)
$script:checks = 0
$script:observations = New-Object 'System.Collections.Generic.List[object]'
foreach ($required in @($compilerPath,$verifierPath,$fixturePath)) { if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Missing CA-4 section-header audit input: $required" } }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

function Get-AuditHash { param([string]$Path) (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Read-AuditU16 { param([byte[]]$Bytes,[int]$Offset) if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'CA-4 audit U16 read outside file.' }; [BitConverter]::ToUInt16($Bytes,$Offset) }
function Read-AuditU32 { param([byte[]]$Bytes,[int]$Offset) if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4 audit U32 read outside file.' }; [BitConverter]::ToUInt32($Bytes,$Offset) }
function Write-AuditU32 { param([byte[]]$Bytes,[int]$Offset,[UInt32]$Value) if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'CA-4 audit U32 write outside file.' }; [Buffer]::BlockCopy([BitConverter]::GetBytes($Value),0,$Bytes,$Offset,4) }
function Get-AuditLayout {
    param([byte[]]$Bytes)
    if ($Bytes.Length -lt 0x200 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'CA-4 audit baseline has no complete DOS header.' }
    $pe = [int](Read-AuditU32 $Bytes 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'CA-4 audit baseline has no bounded PE signature.' }
    if ((Read-AuditU16 $Bytes ($pe + 4)) -ne 0x8664) { throw 'CA-4 audit baseline is not AMD64.' }
    $count = [int](Read-AuditU16 $Bytes ($pe + 6))
    $optionalSize = [int](Read-AuditU16 $Bytes ($pe + 20))
    $opt = $pe + 24
    if ($count -ne 6 -or $optionalSize -lt 240 -or ($opt + $optionalSize) -gt $Bytes.Length) { throw 'CA-4 audit baseline section or optional-header shape is unexpected.' }
    if ((Read-AuditU16 $Bytes $opt) -ne 0x20B) { throw 'CA-4 audit baseline is not PE32+.' }
    $fileAlign = [UInt32](Read-AuditU32 $Bytes ($opt + 36))
    $sizeHeaders = [UInt32](Read-AuditU32 $Bytes ($opt + 60))
    $sizeImage = [UInt32](Read-AuditU32 $Bytes ($opt + 56))
    $sectionTable = $opt + $optionalSize
    $tableEnd = $sectionTable + ($count * 40)
    if ($tableEnd -gt $Bytes.Length -or $fileAlign -eq 0) { throw 'CA-4 audit section-table extent or FileAlignment is invalid.' }
    $sections = New-Object 'System.Collections.Generic.List[object]'
    for ($i = 0; $i -lt $count; $i++) {
        $h = $sectionTable + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        $flags = [UInt32](Read-AuditU32 $Bytes ($h + 36))
        $sections.Add([pscustomobject]@{ Name=$name; HeaderOffset=$h; Flags=$flags })
    }
    return [pscustomobject]@{ PeOffset=$pe; OptionalHeaderOffset=$opt; SectionCount=$count; OptionalHeaderSize=$optionalSize; SectionTableOffset=$sectionTable; SectionTableEnd=$tableEnd; FileAlignment=$fileAlign; SizeOfHeaders=$sizeHeaders; SizeOfImage=$sizeImage; Sections=@($sections.ToArray()) }
}
function Invoke-AuditVerifier {
    param([string]$Path)
    try { $output = @(& $verifierPath -Path $Path 2>&1); [pscustomobject]@{ Accepted=$true; Diagnostic=''; Output=($output -join [Environment]::NewLine) } }
    catch { [pscustomobject]@{ Accepted=$false; Diagnostic=[string]$_.Exception.Message; Output='' } }
}
function Add-AuditMutation {
    param([string]$Name,[byte[]]$BaselineBytes,[int]$Offset,[UInt32]$NewValue,[string]$Field,[string]$Rationale,[string]$ExpectedDiagnostic)
    $copy = [byte[]]::new($BaselineBytes.Length)
    [Buffer]::BlockCopy($BaselineBytes,0,$copy,0,$BaselineBytes.Length)
    $oldValue = [UInt32](Read-AuditU32 $copy $Offset)
    Write-AuditU32 -Bytes $copy -Offset $Offset -Value $NewValue
    $path = Join-Path $buildRoot ($Name + '.exe')
    [IO.File]::WriteAllBytes($path,$copy)
    $verify = Invoke-AuditVerifier -Path $path
    $record = [pscustomobject]@{ name=$Name; field=$Field; rationale=$Rationale; old_value=('0x{0:X8}' -f $oldValue); new_value=('0x{0:X8}' -f $NewValue); verifier_accepted=[bool]$verify.Accepted; verifier_diagnostic=$verify.Diagnostic; expected_rejection_diagnostic=$ExpectedDiagnostic; bytes=[long]$copy.Length; sha256=(Get-AuditHash $path) }
    $script:observations.Add($record)
    Write-Host ('{0}: verifier {1}; {2} {3} -> {4}' -f $Name,$(if ($verify.Accepted) { 'ACCEPTED' } else { 'REJECTED' }),$Field,$record.old_value,$record.new_value)
}

try {
    $baselinePath = Join-Path $buildRoot 'Baseline.exe'
    if (Test-Path -LiteralPath $baselinePath -PathType Leaf) { Remove-Item -LiteralPath $baselinePath -Force }
    & $compilerPath -Source $fixturePath -Output $baselinePath
    if (-not (Test-Path -LiteralPath $baselinePath -PathType Leaf)) { throw 'Stage0 did not produce the CA-4 section-header audit baseline.' }
    $baselineBytes = [IO.File]::ReadAllBytes($baselinePath)
    $layout = Get-AuditLayout $baselineBytes
    $baselineVerify = Invoke-AuditVerifier $baselinePath
    $script:checks++
    if (-not $baselineVerify.Accepted) { throw ('Clean compiler-generated baseline was rejected: ' + $baselineVerify.Diagnostic) }
    Write-Host 'PASS: clean compiler-generated baseline is accepted by the current verifier.'
    if ($layout.SectionTableEnd -le $layout.FileAlignment -or $layout.SizeOfHeaders -lt $layout.SectionTableEnd) { throw 'Baseline header geometry cannot create a bounded under-reported SizeOfHeaders mutation.' }
    $underReportedHeaders = [UInt32]([Math]::Floor($layout.SectionTableEnd / [double]$layout.FileAlignment) * $layout.FileAlignment)
    if ($underReportedHeaders -ge $layout.SectionTableEnd -or $underReportedHeaders -ge $layout.SizeOfHeaders) { throw 'Calculated SizeOfHeaders mutation is not below the section-table end and original value.' }
    foreach ($section in $layout.Sections) {
        $rawPointer = [UInt32](Read-AuditU32 $baselineBytes ($section.HeaderOffset + 20))
        if ($rawPointer -lt $underReportedHeaders) { throw 'SizeOfHeaders mutation would cause a section raw pointer to precede the mutated header extent.' }
    }
    Add-AuditMutation -Name 'SizeOfHeaders-UnderReportsSectionTable' -BaselineBytes $baselineBytes -Offset ($layout.OptionalHeaderOffset + 60) -NewValue $underReportedHeaders -Field 'OptionalHeader.SizeOfHeaders' -Rationale 'The declared header extent ends before the complete section-header table while all raw section pointers remain at or after the declared value.' -ExpectedDiagnostic 'SizeOfHeaders does not match the complete aligned PE header and section table.'
    $idata = @($layout.Sections | Where-Object { $_.Name -eq '.idata' })
    $reloc = @($layout.Sections | Where-Object { $_.Name -eq '.reloc' })
    if ($idata.Count -ne 1 -or $reloc.Count -ne 1) { throw 'Expected one .idata and one .reloc section.' }
    Add-AuditMutation -Name 'Idata-ExecutablePermission' -BaselineBytes $baselineBytes -Offset ($idata[0].HeaderOffset + 36) -NewValue ([UInt32]($idata[0].Flags -bor 0x20000000)) -Field '.idata.Characteristics' -Rationale 'Import data remains readable/writable but is additionally marked executable.' -ExpectedDiagnostic '.idata must be readable and writable but not executable.'
    Add-AuditMutation -Name 'Reloc-WritablePermission' -BaselineBytes $baselineBytes -Offset ($reloc[0].HeaderOffset + 36) -NewValue ([UInt32]($reloc[0].Flags -bor 0x80000000)) -Field '.reloc.Characteristics' -Rationale 'Relocation data retains its original flags but is additionally marked writable.' -ExpectedDiagnostic '.reloc must be read-only initialized data and discardable.'
    $accepted = @($script:observations | Where-Object { $_.verifier_accepted }).Count
    $rejected = @($script:observations | Where-Object { -not $_.verifier_accepted }).Count
    if ($RequireRejection) {
        foreach ($observation in $script:observations) {
            $script:checks++
            if ([bool]$observation.verifier_accepted) { throw ('CA-4.4 verifier accepted malformed mutation: ' + $observation.name) }
            $script:checks++
            if (-not ([string]$observation.verifier_diagnostic).Contains([string]$observation.expected_rejection_diagnostic)) { throw ('CA-4.4 mutation did not return its specific diagnostic: ' + $observation.name + '; observed=' + [string]$observation.verifier_diagnostic) }
            Write-Host ('PASS: {0} rejected with its specific diagnostic.' -f $observation.name)
        }
    }
    $mode = if ($RequireRejection) { 'POST_FIX_WINDOWS_REJECTION_VERIFICATION' } else { 'PRE_FIX_WINDOWS_MUTATION_OBSERVATION' }
    $disposition = if ($RequireRejection) { if ($rejected -eq 3) { 'ALL_THREE_SECTION_HEADER_MUTATIONS_REJECTED' } else { 'SECTION_HEADER_REPAIR_FAILED' } } elseif ($accepted -eq 3) { 'THREE_SECTION_HEADER_GAPS_CONFIRMED' } else { 'PARTIAL_OR_NO_GAP_REPRODUCTION' }
    $report = [ordered]@{ schema_version=1; audit='CA-4.3-SECTION-HEADER-INTEGRITY'; mode=$mode; disposition=$disposition; repository='Sharnou/Sharnou-Compiler'; compiler_source_sha256=(Get-AuditHash $compilerPath); verifier_source_sha256=(Get-AuditHash $verifierPath); fixture_source_sha256=(Get-AuditHash $fixturePath); baseline=[ordered]@{ bytes=[long]$baselineBytes.Length; sha256=(Get-AuditHash $baselinePath); pe_offset=$layout.PeOffset; optional_header_offset=$layout.OptionalHeaderOffset; optional_header_size=$layout.OptionalHeaderSize; section_table_offset=$layout.SectionTableOffset; section_table_end=$layout.SectionTableEnd; file_alignment=$layout.FileAlignment; size_of_headers=$layout.SizeOfHeaders; size_of_image=$layout.SizeOfImage; verifier_accepted=$baselineVerify.Accepted }; mutation_count=$script:observations.Count; accepted_mutations=$accepted; rejected_mutations=$rejected; assertions=$script:checks; mutations=$script:observations.ToArray(); compiler_modified=$false; verifier_modified=$false; frozen_e3_2_reference_modified=$false }
    $reportName = if ($RequireRejection) { 'ca4-4-section-header-fix.v1.json' } else { 'ca4-3-section-header-audit.v1.json' }
    $reportPath = Join-Path $buildRoot $reportName
    [IO.File]::WriteAllText($reportPath,(ConvertTo-Json -InputObject $report -Depth 12),$encoding)
    $null = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json -ErrorAction Stop
    Write-Host ('{0} result: {1}; accepted={2}, rejected={3}.' -f $report.mode,$report.disposition,$accepted,$rejected)
    Write-Host ('Evidence: {0}' -f $reportPath)
    if ($script:observations.Count -ne 3) { throw 'CA-4 section-header audit requires exactly three independently mutated images.' }
    if ($RequireRejection -and $rejected -ne 3) { throw 'CA-4.4 acceptance requires all three malformed section-header/permission images to be rejected.' }
    if (-not $RequireRejection -and $accepted -ne 3) { throw 'CA-4.3 pre-fix audit expected all three malformed section-header/permission mutations to be accepted.' }
    Write-Host ([string]$(if ($RequireRejection) { 'PASS: CA-4.4 rejected all three previously accepted section-header/permission mutations.' } else { 'PASS: CA-4.3 pre-fix section-header/permission mutation gaps reproduced.' }))
} catch { Write-Host ('CA-4.3 section-header audit failed: ' + $_.Exception.Message) -ForegroundColor Red; throw }
