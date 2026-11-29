[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$launcherPath = Join-Path $root 'Tools\BaselineProvenance\Invoke-H4M1M6ImportForensics.ps1'
$payloadPath = Join-Path $root 'Tools\BaselineProvenance\Invoke-H4M1M6ImportForensics.ps1.gz'
Add-Type -AssemblyName System.IO.Compression
if (-not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) { throw 'E.3.1 launcher is missing.' }
if (-not (Test-Path -LiteralPath $payloadPath -PathType Leaf)) { throw 'E.3.1 implementation payload is missing.' }
$passed = 0
function Assert-E31 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
}
$launcherTokens = $null
$launcherErrors = $null
[System.Management.Automation.Language.Parser]::ParseFile($launcherPath,[ref]$launcherTokens,[ref]$launcherErrors) | Out-Null
$launcherSummary = @($launcherErrors | ForEach-Object { 'line '+[string]$_.Extent.StartLineNumber+': '+[string]$_.Message }) -join '; '
Assert-E31 ($launcherErrors.Count -eq 0) ('E.3.1 launcher must parse in Windows PowerShell 5.1: '+$launcherSummary)
$payloadInput = [IO.File]::Open($payloadPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
$gzip = New-Object IO.Compression.GZipStream($payloadInput,[IO.Compression.CompressionMode]::Decompress)
$memory = New-Object IO.MemoryStream
try {
    $gzip.CopyTo($memory)
    $sourceBytes = $memory.ToArray()
}
finally {
    $memory.Dispose()
    $gzip.Dispose()
    $payloadInput.Dispose()
}
        $payloadSha = [Security.Cryptography.SHA256]::Create()
        try { $sourceHash = [BitConverter]::ToString($payloadSha.ComputeHash($sourceBytes)).Replace('-','').ToLowerInvariant() }
        finally { $payloadSha.Dispose() }
        Assert-E31 ($sourceHash -ceq '8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3') 'Expanded E.3.1 source SHA-256 differs from the reviewed implementation pin.'
$source = [Text.Encoding]::UTF8.GetString($sourceBytes)
Assert-E31 ($source.Length -ge 10000 -and $source.Length -le 100000) 'Expanded E.3.1 source length is outside permitted bounds.'
$sourceTokens = $null
$sourceErrors = $null
[System.Management.Automation.Language.Parser]::ParseInput($source,[ref]$sourceTokens,[ref]$sourceErrors) | Out-Null
$sourceSummary = @($sourceErrors | ForEach-Object { 'line '+[string]$_.Extent.StartLineNumber+': '+[string]$_.Message }) -join '; '
Assert-E31 ($sourceErrors.Count -eq 0) ('Expanded E.3.1 implementation must parse in Windows PowerShell 5.1: '+$sourceSummary)
$required = @(
    '95939','0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164',
    'Add-Type -AssemblyName System.IO.Compression.FileSystem',
    'ddd8ba8a0d791c0562c0f0425342451457bbb2fe9cb2cc097436065becd258e9',
    '613593ce105c3cb7ab892d6d9182f83e7070e85cdcd04478a10b525a7680eb80',
    '17c18d666842a2650cee78305d106bdcc8c37b736ccf0d2589b7a44f6c6220e7',
    'Get-FxPeForensics','Convert-FxRvaToOffset','Read-FxAsciiZAtRva',
    'NumberOfRvaAndSizes','OriginalFirstThunk','TimeDateStamp','ForwarderChain','FirstThunk',
    'import_iat_directory_overlap','specification_all_fields_zero','original_verifier_null_test',
    'original_verifier_failure_reproduced=$true','Rejected-Hello.exe','pe-import-forensics.v1.json',
    'e3-1-forensic-manifest.v1.json','compiler_copy_patch_count=$occurrences','RUNNER_TEMP',
    'archiveHashAfter','FORENSIC_CAPTURE_PASS_ROOT_CAUSE_IDENTIFIED'
)
foreach ($token in $required) { Assert-E31 ($source.Contains($token)) ('Missing forensic contract token: '+$token) }
$forbidden = @('R25-R4','Fix1','H4Compatibility','current_h4_compiler_used=$true','current_h4_verifier_used=$true','baseline_authorization_granted=$true','Invoke-Expression')
foreach ($token in $forbidden) { Assert-E31 (-not $source.Contains($token)) ('Forbidden substitute or authorization token: '+$token) }
Assert-E31 ($source.Contains('if ($occurrences -ne 1)')) 'Diagnostic patch must match exactly one compiler cleanup catch.'
Assert-E31 ($source.Contains('original_archive_compiler_modified=$false')) 'Original archived compiler must remain immutable.'
Assert-E31 ($source.Contains('original_archive_verifier_modified=$false')) 'Original archived verifier must remain immutable.'
Assert-E31 ($source.Contains('if ($directoryOverlapBytes -ne 68)')) 'Parser must require the 68-byte import/IAT directory overlap.'
Assert-E31 ($source.Contains('if ($missingDescriptors.Count -eq 0)')) 'Parser must fail closed when no malformed import descriptor is observed.'
Assert-E31 ($source.Contains('$overlappedTerminatorSlot.name_rva -ne 0')) 'Parser must inspect the overlapped descriptor Name RVA.'
Assert-E31 ($source.Contains('$overlappedTerminatorSlot.first_thunk -eq 0')) 'Parser must inspect the overlapped descriptor FirstThunk.'
Write-Host ('H.4.0-E.3.1 import forensics preflight: {0} assertions passed.' -f $passed)
