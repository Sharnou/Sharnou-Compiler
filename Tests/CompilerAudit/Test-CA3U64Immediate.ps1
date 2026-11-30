[CmdletBinding()]
param(
    [string]$OutputDirectory = 'Build\CompilerAudit\CA3-1-U64-Immediate'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$modulePath = Join-Path $root 'Tools\SharnouWin64Abi.psm1'
$compilerPath = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$fullOutput = [IO.Path]::GetFullPath((Join-Path $root $OutputDirectory))
if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) { throw 'CA-3.1 Win64 ABI module is missing.' }
if (-not (Test-Path -LiteralPath $compilerPath -PathType Leaf)) { throw 'CA-3.1 Stage0 compiler source is missing.' }
Import-Module -Name $modulePath -Force -ErrorAction Stop

function Get-Sha256File {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Invoke-ObservedCase {
    param(
        [string]$Name,
        [string]$CanonicalType,
        [object]$Value,
        [string]$ExpectedDisposition
    )
    $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $CanonicalType
    $parameter = [pscustomobject]@{
        Name='value'
        CanonicalType=$descriptor.CanonicalType
        TypeDescriptor=$descriptor
        AbiClass=$descriptor.AbiClass
        WidthBits=$descriptor.WidthBits
        Signed=$descriptor.Signed
    }
    $accepted = $false
    $validationError = ''
    try {
        $null = Assert-SharnouWin64ArgumentDescriptor -Parameter $parameter -Descriptor ([pscustomobject]@{Kind='Immediate';Value=$Value})
        $accepted = $true
    } catch {
        $validationError = [string]$_.Exception.Message
    }

    $emitterCastSucceeded = $false
    $emitterError = ''
    $emittedBytes = ''
    try {
        $raw = [BitConverter]::GetBytes([Int64]$Value)
        $emitterCastSucceeded = $true
        $emittedBytes = [BitConverter]::ToString($raw).Replace('-','').ToLowerInvariant()
    } catch {
        $emitterError = [string]$_.Exception.Message
    }
    return [pscustomobject]@{
        name=$Name
        canonical_type=$CanonicalType
        width_bits=[int]$descriptor.WidthBits
        signed=[bool]$descriptor.Signed
        supported=[bool]$descriptor.Supported
        input_runtime_type=$Value.GetType().FullName
        input_decimal=[string]$Value
        expected=$ExpectedDisposition
        validator_accepted=$accepted
        validator_error=$validationError
        emitter_signed_int64_cast_succeeded=$emitterCastSucceeded
        emitter_error=$emitterError
        emitted_little_endian_hex=$emittedBytes
    }
}

$highBit = [UInt64]::Parse('9223372036854775808',[Globalization.CultureInfo]::InvariantCulture)
$u64Max = [UInt64]::MaxValue
$cases = @(
    (Invoke-ObservedCase -Name 'u64-zero' -CanonicalType 'U64' -Value ([UInt64]0) -ExpectedDisposition 'ACCEPT'),
    (Invoke-ObservedCase -Name 'u64-int64-max' -CanonicalType 'U64' -Value ([UInt64][Int64]::MaxValue) -ExpectedDisposition 'ACCEPT'),
    (Invoke-ObservedCase -Name 'u64-high-bit-only' -CanonicalType 'U64' -Value $highBit -ExpectedDisposition 'ACCEPT'),
    (Invoke-ObservedCase -Name 'u64-maximum' -CanonicalType 'U64' -Value $u64Max -ExpectedDisposition 'ACCEPT'),
    (Invoke-ObservedCase -Name 'i64-minimum' -CanonicalType 'I64' -Value ([Int64]::MinValue) -ExpectedDisposition 'ACCEPT'),
    (Invoke-ObservedCase -Name 'i64-maximum' -CanonicalType 'I64' -Value ([Int64]::MaxValue) -ExpectedDisposition 'ACCEPT')
)

$compilerText = [IO.File]::ReadAllText($compilerPath,[Text.Encoding]::UTF8)
$abiText = [IO.File]::ReadAllText($modulePath,[Text.Encoding]::UTF8)
$validatorSignedCast = $abiText.Contains('$value = [Int64]$Descriptor.Value')
$emitterSignedCast = $compilerText.Contains('[BitConverter]::GetBytes([Int64]$descriptor.Value)')
$descriptorSupportsUnsigned64 = $false
$u64Descriptor = Get-SharnouWin64TypeDescriptor -TypeName 'U64'
$descriptorSupportsUnsigned64 = $u64Descriptor.Supported -and $u64Descriptor.WidthBits -eq 64 -and -not $u64Descriptor.Signed
$highCases = @($cases | Where-Object { $_.name -in @('u64-high-bit-only','u64-maximum') })
$controlCases = @($cases | Where-Object { $_.name -in @('u64-zero','u64-int64-max','i64-minimum','i64-maximum') })
$reproduced = $descriptorSupportsUnsigned64 -and $validatorSignedCast -and $emitterSignedCast -and
    @($highCases | Where-Object { -not $_.validator_accepted -and -not $_.emitter_signed_int64_cast_succeeded }).Count -eq 2 -and
    @($controlCases | Where-Object { -not $_.validator_accepted -or -not $_.emitter_signed_int64_cast_succeeded }).Count -eq 0

$record = [ordered]@{
    schema_version=1
    audit_id='CA-3.1-WIN64-U64-IMMEDIATE'
    disposition=[string]$(if ($reproduced) { 'PRE_FIX_DEFECT_REPRODUCED' } else { 'EXPECTED_FAILURE_PATTERN_NOT_REPRODUCED' })
    tested_at_utc=[DateTime]::UtcNow.ToString('o')
    platform=[ordered]@{
        os=[Environment]::OSVersion.VersionString
        process_architecture=[Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE')
        powershell_version=$PSVersionTable.PSVersion.ToString()
        clr_version=[Environment]::Version.ToString()
    }
    source=[ordered]@{
        stage0_compiler_sha256=(Get-Sha256File -Path $compilerPath)
        win64_abi_module_sha256=(Get-Sha256File -Path $modulePath)
        validator_contains_signed_int64_cast=$validatorSignedCast
        emitter_contains_signed_int64_cast=$emitterSignedCast
        u64_type_advertised_supported=$descriptorSupportsUnsigned64
        compiler_source_modified=$false
        abi_module_modified=$false
    }
    case_count=$cases.Count
    cases=@($cases)
    result=[ordered]@{
        high_unsigned_bit_patterns_rejected=@($highCases | Where-Object { -not $_.validator_accepted }).Count
        high_unsigned_emitter_casts_failed=@($highCases | Where-Object { -not $_.emitter_signed_int64_cast_succeeded }).Count
        control_cases_accepted=@($controlCases | Where-Object { $_.validator_accepted -and $_.emitter_signed_int64_cast_succeeded }).Count
        total_control_cases=$controlCases.Count
        defect_reproduced=$reproduced
    }
    interpretation='The ABI descriptor advertises U64 as a supported unsigned 64-bit scalar. Native Immediate validation and code emission both narrow through System.Int64. If Windows reproduces rejection of 0x8000000000000000 and 0xFFFFFFFFFFFFFFFF while signed/low-range controls pass, the implementation contradicts its declared U64 contract. This is an audit observation only; no repair is applied here.'
    frozen_reference=[ordered]@{
        e3_2_reference_required=$true
        expected_cases=83
        candidate_reference_status='MUST_REMAIN_UNCHANGED'
        audit_cases_are_additive=$true
    }
}
New-Item -ItemType Directory -Path $fullOutput -Force | Out-Null
$reportPath = Join-Path $fullOutput 'ca3-1-u64-immediate-observation.v1.json'
$json = ConvertTo-Json -InputObject $record -Depth 12
[IO.File]::WriteAllText($reportPath,$json,(New-Object System.Text.UTF8Encoding($false)))
if (-not $reproduced) { throw 'CA-3.1 expected pre-fix U64 immediate defect pattern was not reproduced. Inspect the observation JSON before assigning disposition.' }
Write-Host 'CA-3.1 PRE-FIX DEFECT REPRODUCED: U64 high-bit immediates are rejected by the signed Int64 validation/emission path.' -ForegroundColor Yellow
Write-Host ('Observation: '+$reportPath)
Write-Host ('Stage0 SHA-256: '+$record.source.stage0_compiler_sha256)
Write-Host ('ABI module SHA-256: '+$record.source.win64_abi_module_sha256)
Write-Host 'No compiler or ABI module source was modified.'
