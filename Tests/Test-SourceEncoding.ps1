[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
$script:Passed = 0
$script:Failed = 0
$script:Failures = New-Object System.Collections.ArrayList

function Test-StrictUtf8Bytes {
    param(
        [Parameter(Mandatory = $true)]
        [byte[]] $Bytes
    )

    if ($Bytes.Length -ge 3 -and
        $Bytes[0] -eq 0xEF -and
        $Bytes[1] -eq 0xBB -and
        $Bytes[2] -eq 0xBF) {
        return [pscustomobject]@{ valid = $false; reason = 'UTF8_BOM_FORBIDDEN' }
    }

    foreach ($byte in $Bytes) {
        if ($byte -eq 0) {
            return [pscustomobject]@{ valid = $false; reason = 'NUL_BYTE_FORBIDDEN' }
        }
    }

    try {
        $null = $strictUtf8.GetString($Bytes)
        return [pscustomobject]@{ valid = $true; reason = 'VALID_UTF8' }
    } catch [System.Text.DecoderFallbackException] {
        return [pscustomobject]@{ valid = $false; reason = 'INVALID_UTF8' }
    }
}

function Assert-EncodingCase {
    param(
        [string] $Name,
        [byte[]] $Bytes,
        [bool] $ExpectedValid,
        [string] $ExpectedReason
    )

    $actual = Test-StrictUtf8Bytes -Bytes $Bytes
    $passed = ($actual.valid -eq $ExpectedValid -and $actual.reason -ceq $ExpectedReason)
    if ($passed) {
        $script:Passed++
        Write-Host ("PASS: {0}" -f $Name)
    } else {
        $script:Failed++
        $null = $script:Failures.Add(("{0}: expected valid={1}, reason={2}; got valid={3}, reason={4}" -f
            $Name, $ExpectedValid, $ExpectedReason, $actual.valid, $actual.reason))
        Write-Host ("FAIL: {0}" -f $Name)
    }
}

# These byte-level controls prove that UTF-8 is accepted as UTF-8 rather
# than incorrectly restricted to ASCII, while malformed encodings fail closed.
$multilingualText = [string]::Concat(
    [char]0x00E9, ' ',
    [char]0x03A9, ' ',
    [char]0x65E5, [char]0x672C, ' ',
    [char]0xD83D, [char]0xDE80
)
$multilingualBytes = $strictUtf8.GetBytes($multilingualText)

$encodingCases = @(
    [pscustomobject]@{
        name = 'ASCII source is valid UTF-8'
        bytes = [byte[]]@(0x53, 0x68, 0x61, 0x72, 0x6E, 0x6F, 0x75)
        expectedValid = $true
        expectedReason = 'VALID_UTF8'
    },
    [pscustomobject]@{
        name = 'valid non-ASCII UTF-8 is accepted'
        bytes = $multilingualBytes
        expectedValid = $true
        expectedReason = 'VALID_UTF8'
    },
    [pscustomobject]@{
        name = 'truncated multibyte sequence is rejected'
        bytes = [byte[]]@(0xE2, 0x82)
        expectedValid = $false
        expectedReason = 'INVALID_UTF8'
    },
    [pscustomobject]@{
        name = 'invalid continuation byte is rejected'
        bytes = [byte[]]@(0xE2, 0x28, 0xA1)
        expectedValid = $false
        expectedReason = 'INVALID_UTF8'
    },
    [pscustomobject]@{
        name = 'overlong UTF-8 sequence is rejected'
        bytes = [byte[]]@(0xC0, 0xAF)
        expectedValid = $false
        expectedReason = 'INVALID_UTF8'
    },
    [pscustomobject]@{
        name = 'UTF-8 encoded surrogate is rejected'
        bytes = [byte[]]@(0xED, 0xA0, 0x80)
        expectedValid = $false
        expectedReason = 'INVALID_UTF8'
    },
    [pscustomobject]@{
        name = 'UTF-8 BOM is rejected by repository policy'
        bytes = [byte[]]@(0xEF, 0xBB, 0xBF, 0x41)
        expectedValid = $false
        expectedReason = 'UTF8_BOM_FORBIDDEN'
    },
    [pscustomobject]@{
        name = 'embedded NUL is rejected by repository policy'
        bytes = [byte[]]@(0x41, 0x00, 0x42)
        expectedValid = $false
        expectedReason = 'NUL_BYTE_FORBIDDEN'
    }
)

foreach ($case in $encodingCases) {
    Assert-EncodingCase -Name $case.name -Bytes $case.bytes -ExpectedValid $case.expectedValid -ExpectedReason $case.expectedReason
}

if ($script:Failed -ne 0) {
    Write-Host ("Source encoding fixture tests: {0} passed; {1} failed." -f $script:Passed, $script:Failed)
    foreach ($failure in $script:Failures) { Write-Host ("  {0}" -f $failure) }
    exit 1
}

$extensions = @('.ps1', '.sharnou', '.md', '.yml')
$files = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File | Where-Object {
    $extensions -contains $_.Extension
})
$scanned = 0
foreach ($file in $files) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $result = Test-StrictUtf8Bytes -Bytes $bytes
    if (-not $result.valid) {
        throw ("Source encoding validation failed: {0} ({1})" -f
            $file.FullName.Substring($repoRoot.Length).TrimStart([char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)), $result.reason)
    }
    $scanned++
}

Write-Host ("Source encoding fixture tests: {0} passed; {1} failed." -f $script:Passed, $script:Failed)
Write-Host ("PASS: {0} source files are valid UTF-8 without BOM or NUL." -f $scanned)
Write-Host 'Non-ASCII Unicode characters are permitted when encoded as valid UTF-8.'
exit 0
