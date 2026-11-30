[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$runner = Join-Path $root 'Tools\BaselineProvenance\Invoke-H4M1M6ImportForensics.ps1'
if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw 'E.3.1 plain-source forensic runner is missing.' }

$passed = 0
function Assert-E31 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
}
$bytes = [IO.File]::ReadAllBytes($runner)
Assert-E31 ($bytes.Length -ge 12000 -and $bytes.Length -le 60000) 'E.3.1 runner length is outside the reviewed plain-source bound.'
Assert-E31 (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) 'E.3.1 runner must not contain a UTF-8 BOM.'
foreach ($value in $bytes) { if ($value -gt 127) { throw 'E.3.1 runner must be ASCII-only.' } }
$source = [Text.Encoding]::ASCII.GetString($bytes)
$tokens = $null
$errors = $null
[System.Management.Automation.Language.Parser]::ParseFile($runner,[ref]$tokens,[ref]$errors) | Out-Null
$summary = @($errors | ForEach-Object { 'line '+[string]$_.Extent.StartLineNumber+': '+[string]$_.Message }) -join '; '
Assert-E31 ($errors.Count -eq 0) ('E.3.1 forensic runner must parse in Windows PowerShell 5.1: '+$summary)

$required = @(
    'function Get-FxRvaMapping',
    'function Get-FxPeForensics',
    'function Read-FxU16',
    'function Read-FxU32',
    'NumberOfRvaAndSizes',
    'IMAGE_IMPORT_DESCRIPTOR',
    'OriginalFirstThunk',
    'TimeDateStamp',
    'ForwarderChain',
    'FirstThunk',
    'import_iat_intersection',
    'raw_hex=',
    'field_hex=',
    'all_zero_terminator_found',
    'Get-FxRvaMapping',
    'RVA_RANGE_INVALID_OR_OVERFLOW',
    'RVA_RANGE_NOT_BACKED_BY_RAW_BYTES',
    'NO_NUL_WITHIN_STRING_BOUND',
    'Read-FxThunkTable',
    'exact_cleanup_catch_match_count',
    'Rejected-Hello.exe',
    'pe-import-forensics.v1.json',
    'e3-1-forensic-manifest.v1.json',
    'archiveHashBefore',
    'archiveHashAfter',
    'UNIDENTIFIED_PENDING_INDEPENDENT_REVIEW',
    'original_archive_modified=$false',
    'original_compiler_modified=$false',
    'original_verifier_modified=$false',
    'RUNNER_TEMP',
    'workflow_run_id',
    'WINDOWS_REAL_ARCHIVE_AUDIT_PASS',
    'Sharnou-Compiler-Milestone6/Stage0/SharnouCompiler.ps1',
    'Sharnou-Compiler-Milestone6/Tools/SharnouPEVerify.ps1',
    'Sharnou-Compiler-Milestone6/Examples/Hello.sharnou'
)
foreach ($token in $required) { Assert-E31 ($source.Contains($token)) ('Missing E.3.1 forensic contract token: '+$token) }

$forbidden = @(
    'Invoke-H4M1M6ImportForensics.ps1.gz',
    'GZipStream',
    'directoryOverlapBytes',
    'overlappedTerminatorSlot',
    'FORENSIC_CAPTURE_PASS_ROOT_CAUSE_IDENTIFIED',
    'R25-R4',
    'Fix1',
    'H4Compatibility',
    'current_h4_compiler_used=$true',
    'current_h4_verifier_used=$true',
    'Invoke-Expression'
)
foreach ($token in $forbidden) { Assert-E31 (-not $source.Contains($token)) ('Forbidden payload dependency, fixed hypothesis or toolchain substitution: '+$token) }

Assert-E31 ($source.Contains('if($patchCount -ne 1)')) 'Diagnostic patch must be guarded by an exact-one-match precondition.'
Assert-E31 ($source.Contains('if($zero)')) 'Descriptor terminator must be discovered from all five zero-valued fields.'
Assert-E31 ($source.Contains('if($f[3] -ne 0)')) 'DLL name parsing must use the observed Name RVA.'
Assert-E31 ($source.Contains("FirstThunk -ne 0")) 'IAT thunk parsing must use the observed FirstThunk RVA.'
Assert-E31 ($source.Contains('if($en -gt $st)')) 'Directory overlap must be calculated from observed ranges.'
Assert-E31 (-not $source.Contains("-eq 68")) 'No fixed 68-byte overlap assertion may be present.'
Assert-E31 (-not $source.Contains("-ne 68")) 'No fixed 68-byte overlap assertion may be present.'
Assert-E31 ($source.Contains('if($archiveHashAfter -cne $archiveHashBefore')) 'Original source archive must be rehashed after forensic capture.'
Assert-E31 ($source.Contains('if(-not $failureObserved)')) 'Capture must verify the original rejection signature rather than infer it from parser shape.'

$powershellExe = Join-Path $PSHOME 'powershell.exe'
$previousErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$parserOutput = @(& $powershellExe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $runner -ParserSelfTest 2>&1)
$parserExitCode = $LASTEXITCODE
$ErrorActionPreference = $previousErrorActionPreference
if ($parserExitCode -ne 0) {
    $detail = @($parserOutput | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) {
            [string]$_.ToString() + [Environment]::NewLine + [string]$_.Exception.ToString()
        }
        else { [string]$_ }
    }) -join [Environment]::NewLine
    throw ('Synthetic PE parser qualification failed with exit code '+$parserExitCode+': '+$detail)
}
Write-Host (@($parserOutput | ForEach-Object { [string]$_ }) -join [Environment]::NewLine)
Write-Host ('H.4.0-E.3.1 plain-source forensic preflight: {0} assertions passed.' -f $passed)
