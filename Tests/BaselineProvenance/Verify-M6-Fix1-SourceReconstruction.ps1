[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$OriginalM1M6ArchivePath,
    [Parameter(Mandatory=$true)][string]$PinsPath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) { throw 'Fix1 source reconstruction requires Windows PowerShell 5.1.' }
if (-not [Environment]::Is64BitProcess -or $env:OS -ne 'Windows_NT') { throw 'Fix1 source reconstruction requires 64-bit Windows.' }

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Import-Module (Join-Path $root 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1') -Force -ErrorAction Stop
Import-Module (Join-Path $root 'Tools\BaselineProvenance\H4M1M6ImportFix1.psm1') -Force -ErrorAction Stop
$pins = Get-Content -LiteralPath $PinsPath -Raw | ConvertFrom-Json -ErrorAction Stop
if ([string]$pins.schema -cne 'sharnou-h4-e2-source-package-pins/1') { throw 'Fix1 source reconstruction pin schema mismatch.' }
$m1 = $pins.inputs.m1_m6
$fix1 = $pins.inputs.m6_fix1
$originalCompilerHash = 'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9'
$originalVerifierHash = '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80'
$expectedFix1CompilerHash = [string]$fix1.compilerSha256
$expectedFix1VerifierHash = [string]$fix1.verifierSha256

function Get-Fix1FileHash {
    param([Parameter(Mandatory=$true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}
function Copy-VerifiedMember {
    param([string]$ArchivePath,[string]$EntryName,[string]$Destination)
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead([IO.Path]::GetFullPath($ArchivePath))
    try {
        $entry = $zip.GetEntry($EntryName)
        if ($null -eq $entry) { throw ('Required historical source member is missing: '+$EntryName) }
        $directory = Split-Path -Parent $Destination
        if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
        $source = $entry.Open()
        $target = [IO.File]::Open($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try { $source.CopyTo($target) } finally { $target.Dispose(); $source.Dispose() }
    }
    finally { $zip.Dispose() }
}

$output = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $output) { throw 'Fix1 evidence output already exists; refusing overwrite.' }
$null = New-Item -ItemType Directory -Path $output -Force
$inventoryPath = Join-Path $output 'Original-M1-M6-inventory.v1.json'
$inventory = New-BaselineArchiveInventory -ArchivePath $OriginalM1M6ArchivePath -ExpectedSha256 ([string]$m1.sha256) -ExpectedSizeBytes ([long]$m1.bytes) -ExpectedEntryCount ([int]$m1.entries) -PathRootPrefix 'Sharnou-Compiler-Milestone6/' -SidecarEntryPath ([string]$m1.sidecarArchiveEntry) -ExpectedSidecarSha256 ([string]$m1.sidecarSha256) -OutputPath $inventoryPath
if (-not $inventory.sidecar.verified -or [int]$inventory.sidecar.entries -ne [int]$m1.sidecarRecords) { throw 'Original M1-M6 sidecar failed before Fix1 reconstruction.' }

$sourceRoot = Join-Path $output 'Preserved-Original-M6'
$fix1Root = Join-Path $output 'Independent-Fix1-Candidate'
$null = New-Item -ItemType Directory -Path $sourceRoot -Force
$null = New-Item -ItemType Directory -Path $fix1Root -Force
$originalCompiler = Join-Path $sourceRoot 'Stage0\SharnouCompiler.ps1'
$originalVerifier = Join-Path $sourceRoot 'Tools\SharnouPEVerify.ps1'
$fix1Compiler = Join-Path $fix1Root 'Stage0\SharnouCompiler.ps1'
Copy-VerifiedMember -ArchivePath $OriginalM1M6ArchivePath -EntryName 'Sharnou-Compiler-Milestone6/Stage0/SharnouCompiler.ps1' -Destination $originalCompiler
Copy-VerifiedMember -ArchivePath $OriginalM1M6ArchivePath -EntryName 'Sharnou-Compiler-Milestone6/Tools/SharnouPEVerify.ps1' -Destination $originalVerifier
$observedOriginalCompiler = Get-Fix1FileHash $originalCompiler
$observedOriginalVerifier = Get-Fix1FileHash $originalVerifier
if ($observedOriginalCompiler -cne $originalCompilerHash -or $observedOriginalVerifier -cne $originalVerifierHash) { throw 'Preserved M6 compiler/verifier source hashes do not match the historical failure snapshot.' }
$null = New-Item -ItemType Directory -Path (Split-Path -Parent $fix1Compiler) -Force
Copy-Item -LiteralPath $originalCompiler -Destination $fix1Compiler -Force
$transformResult = Invoke-H4M1M6ImportFix1Patch -CompilerPath $fix1Compiler -ExpectedOriginalSha256 $originalCompilerHash
$transformMatchesOfficialFix1 = ([string]$transformResult.patched_sha256 -ceq $expectedFix1CompilerHash)
if (-not $transformMatchesOfficialFix1) {
    Write-Warning ('The helper transformation is NOT byte-equivalent to the separately pinned official Fix1 source. Expected '+$expectedFix1CompilerHash+'; observed '+$transformResult.patched_sha256+'. This result is DEFERRED and is not substituted for the official Fix1 artifact.')
}
if ((Get-Fix1FileHash $originalCompiler) -cne $originalCompilerHash -or (Get-Fix1FileHash $originalVerifier) -cne $originalVerifierHash) { throw 'Fix1 reconstruction modified the preserved original M6 snapshot.' }

$os = Get-CimInstance -ClassName Win32_OperatingSystem
$record = [pscustomobject]@{
    schema='sharnou-h4-m6-fix1-source-reconstruction/1'
    status=$(if ($transformMatchesOfficialFix1) { 'TRANSFORM_HASH_MATCH_REPLAY_DEFERRED' } else { 'TRANSFORM_DIVERGES_FROM_OFFICIAL_FIX1_DEFERRED' })
    repositoryCommit=$env:GITHUB_SHA
    branch=$env:GITHUB_REF_NAME
    workflowRunId=$env:GITHUB_RUN_ID
    operatingSystem=[pscustomobject]@{ caption=$os.Caption; version=$os.Version; buildNumber=$os.BuildNumber; architecture=$os.OSArchitecture }
    powershell=[pscustomobject]@{ version=$PSVersionTable.PSVersion.ToString(); edition=$PSVersionTable.PSEdition; is64Bit=[Environment]::Is64BitProcess }
    originalM1M6=[pscustomobject]@{ archiveSha256=$inventory.sourceArchive.sha256; sidecarSha256=$inventory.sidecar.sha256; verifiedMembers=$inventory.sidecar.entries; compilerSha256=$observedOriginalCompiler; verifierSha256=$observedOriginalVerifier; historicalImportTableDisposition='FAILED'; executed=$false }
    independentFix1=[pscustomobject]@{ patchArchiveSha256=[string]$fix1.sha256; patchSidecarSha256=[string]$fix1.sidecarSha256; diagnosticTransformCompilerSha256=(Get-Fix1FileHash $fix1Compiler); expectedOfficialCompilerSha256=$expectedFix1CompilerHash; expectedOfficialCompilerBytes=121982; expectedOfficialVerifierSha256=$expectedFix1VerifierHash; officialFix1ArchiveBytes=([long]$fix1.bytes); officialFix1ArchiveSha256=[string]$fix1.sha256; officialFix1ArchiveMaterialized=$false; officialCompilerBytesMaterialized=$false; officialVerifierBytesMaterialized=$false; byteEquivalentToOfficialCandidate=$transformMatchesOfficialFix1; officialFix1VerifierByteReconstruction='DEFERRED'; officialFix1RuntimeReplay='NOT_RUN'; status=$(if ($transformMatchesOfficialFix1) { 'SOURCE_HASH_MATCH_ONLY_RUNTIME_DEFERRED' } else { 'SOURCE_TRANSFORM_MISMATCH_RUNTIME_DEFERRED' }) }
    transform=[pscustomobject]@{ moduleSha256=(Get-Fix1FileHash (Join-Path $root 'Tools\BaselineProvenance\H4M1M6ImportFix1.psm1')); originalCompilerSha256=$transformResult.original_sha256; patchedCompilerSha256=$transformResult.patched_sha256; descriptorBytes=$transformResult.descriptor_directory_bytes; iatDirectoryOffset=$transformResult.iat_directory_offset; iatDirectoryBytes=$transformResult.iat_directory_bytes; iatDirectoryEnd=$transformResult.iat_directory_end }
    preservedOriginalSnapshot=[pscustomobject]@{ compilerUnchanged=((Get-Fix1FileHash $originalCompiler) -ceq $originalCompilerHash); verifierUnchanged=((Get-Fix1FileHash $originalVerifier) -ceq $originalVerifierHash); originalM6FailureOverwritten=$false }
}
[IO.File]::WriteAllText((Join-Path $output 'M6-Fix1-Source-Reconstruction.v1.json'),(ConvertTo-Json -InputObject $record -Depth 12),([Text.UTF8Encoding]::new($false)))
if ($transformMatchesOfficialFix1) { Write-Host 'Fix1 diagnostic transform hash matches the official candidate pin; runtime replay remains DEFERRED.' -ForegroundColor Green } else { Write-Warning 'Fix1 diagnostic transform is not byte-equivalent to the official candidate; official source/runtime qualification remains DEFERRED.' }
Write-Host 'Original M6 compiler and verifier remain unchanged; original import-table failure remains FAILED.' -ForegroundColor Yellow
Write-Host 'The official Fix1 archive, compiler/verifier source bytes and 83-case runtime replay are not qualified by this diagnostic.'
