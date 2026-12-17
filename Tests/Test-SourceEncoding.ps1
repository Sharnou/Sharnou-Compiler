[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$strictUtf8 = [Text.UTF8Encoding]::new($false, $true)

function Test-Utf8WithoutBom {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]] $Bytes)

    if ($Bytes.Length -ge 3 -and
        $Bytes[0] -eq 0xEF -and
        $Bytes[1] -eq 0xBB -and
        $Bytes[2] -eq 0xBF) {
        return $false
    }

    try {
        $decoded = $strictUtf8.GetString($Bytes)
        if ($decoded.IndexOf([char]0) -ge 0) {
            return $false
        }
        return $true
    } catch [Text.DecoderFallbackException] {
        return $false
    }
}

Write-Host '=== UTF-8 validator regression cases ==='

if (-not (Test-Utf8WithoutBom -Bytes ([Text.Encoding]::ASCII.GetBytes('ASCII text')))) {
    throw 'ASCII input was rejected.'
}
Write-Host 'PASS: ASCII text without BOM'

if (-not (Test-Utf8WithoutBom -Bytes ([byte[]]@()))) {
    throw 'Empty UTF-8 input was rejected.'
}
Write-Host 'PASS: empty UTF-8 input'

$unicodeText = 'caf' + [char]0x00E9 + ' ' + [char]0x2014
$validUtf8 = $strictUtf8.GetBytes($unicodeText)
if (-not (Test-Utf8WithoutBom -Bytes $validUtf8)) {
    throw 'Valid UTF-8 input containing non-ASCII characters was rejected.'
}
Write-Host 'PASS: valid UTF-8 non-ASCII text'

if (Test-Utf8WithoutBom -Bytes ([byte[]]@(0xC3, 0x28))) {
    throw 'Malformed UTF-8 input was accepted.'
}
Write-Host 'PASS: malformed UTF-8 rejected'

if (Test-Utf8WithoutBom -Bytes ([byte[]]@(0xEF, 0xBB, 0xBF, 0x41))) {
    throw 'UTF-8 BOM input was accepted.'
}
Write-Host 'PASS: UTF-8 BOM rejected'

$extensions = @('.ps1', '.py', '.sharnou', '.md', '.yml')
$files = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -File -ErrorAction Stop |
    Where-Object { $_.Extension -in $extensions })

if ($files.Count -eq 0) {
    throw 'No repository source/documentation files were discovered.'
}

foreach ($file in $files) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    if (-not (Test-Utf8WithoutBom -Bytes $bytes)) {
        throw "File is not valid UTF-8 without BOM: $($file.FullName)"
    }
}

Write-Host ("PASS: {0} repository files are valid UTF-8 without BOM." -f $files.Count) -ForegroundColor Green
Write-Host 'Source encoding result: PASS' -ForegroundColor Green
