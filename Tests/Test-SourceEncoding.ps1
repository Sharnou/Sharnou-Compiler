[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$rootPrefix = $repoRoot.TrimEnd([char[]]@('\', '/')) + [System.IO.Path]::DirectorySeparatorChar
$strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)

function Assert-TextBytes {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [byte[]] $Bytes,

        [Parameter(Mandatory = $true)]
        [string] $Path,

        [switch] $RequireAscii
    )

    if ($Bytes.Length -ge 3 -and
        $Bytes[0] -eq 0xEF -and
        $Bytes[1] -eq 0xBB -and
        $Bytes[2] -eq 0xBF) {
        throw "UTF-8 BOM is forbidden: $Path"
    }

    for ($index = 0; $index -lt $Bytes.Length; $index++) {
        if ($Bytes[$index] -eq 0x00) {
            throw "NUL byte is forbidden: $Path (byte offset $index)"
        }
        if ($RequireAscii -and $Bytes[$index] -gt 0x7F) {
            throw "Non-ASCII byte is forbidden by the ASCII file policy: $Path (byte offset $index)"
        }
    }

    try {
        [void]$strictUtf8.GetString($Bytes)
    }
    catch [System.Text.DecoderFallbackException] {
        throw "Invalid UTF-8 byte sequence: $Path. $($_.Exception.Message)"
    }
}

function Invoke-EncodingSelfTest {
    param(
        [Parameter(Mandatory = $true)]
        [object] $Case
    )

    $accepted = $true
    $diagnostic = ''
    try {
        Assert-TextBytes -Bytes ([byte[]]$Case.Bytes) -Path ("self-test:" + $Case.Name) -RequireAscii:([bool]$Case.RequireAscii)
    }
    catch {
        $accepted = $false
        $diagnostic = [string]$_.Exception.Message
    }

    if ($accepted -ne [bool]$Case.ExpectedAccepted) {
        throw ("Encoding self-test failed: {0}; expected accepted={1}, actual accepted={2}; diagnostic={3}" -f
            $Case.Name, $Case.ExpectedAccepted, $accepted, $diagnostic)
    }

    Write-Host ("PASS: encoding self-test - {0}" -f $Case.Name)
}

function Test-IsTextSourcePath {
    param([Parameter(Mandatory = $true)][string] $RelativePath)

    $path = $RelativePath.Replace('\', '/')
    $leaf = [System.IO.Path]::GetFileName($path)
    $extension = [System.IO.Path]::GetExtension($leaf).ToLowerInvariant()

    $textExtensions = @(
        '.ps1', '.psm1', '.psd1', '.ps1xml',
        '.sharnou',
        '.md', '.markdown', '.rst', '.adoc',
        '.yml', '.yaml',
        '.json', '.xml', '.txt', '.csv', '.tsv',
        '.ini', '.cfg', '.toml', '.properties',
        '.py',
        '.html', '.htm', '.css', '.js', '.ts',
        '.c', '.h', '.cc', '.cpp', '.hpp', '.cs',
        '.bat', '.cmd', '.sh',
        '.sln', '.props', '.targets',
        '.rc', '.def', '.manifest', '.asm', '.inc',
        '.sql', '.svg',
        '.b64', '.sha256'
    )

    $specialTextNames = @(
        '.gitignore', '.gitattributes', '.gitmodules',
        '.editorconfig', '.npmrc', '.prettierrc',
        'Dockerfile', 'Makefile', 'CMakeLists.txt',
        'LICENSE', 'NOTICE', 'COPYING'
    )

    return (($textExtensions -contains $extension) -or ($specialTextNames -contains $leaf))
}

function Test-RequiresAscii {
    param([Parameter(Mandatory = $true)][string] $RelativePath)

    $path = $RelativePath.Replace('\', '/')
    $leaf = [System.IO.Path]::GetFileName($path)
    $extension = [System.IO.Path]::GetExtension($leaf).ToLowerInvariant()

    if ($path -match '(?i)(^|/)(manifests?|schemas?)/') {
        return $true
    }
    if ($leaf -match '(?i)(^|[._-])(manifest|schema)([._-]|$)') {
        return $true
    }
    if ($leaf -match '(?i)^sha256sums\.txt$') {
        return $true
    }
    if ($extension -in @('.b64', '.sha256')) {
        return $true
    }
    return $false
}

Write-Host '=== UTF-8 source-encoding self-tests ==='

$selfTests = @(
    [pscustomobject]@{
        Name = 'valid ASCII is accepted (including strict-ASCII policy)'
        Bytes = [byte[]]@(0x53, 0x68, 0x61, 0x72, 0x6E, 0x6F, 0x75)
        RequireAscii = $true
        ExpectedAccepted = $true
    },
    [pscustomobject]@{
        Name = 'valid multi-byte UTF-8 is accepted without BOM'
        Bytes = [byte[]]@(0x43, 0x61, 0x66, 0xC3, 0xA9, 0x20, 0xE2, 0x80, 0x94)
        RequireAscii = $false
        ExpectedAccepted = $true
    },
    [pscustomobject]@{
        Name = 'UTF-8 BOM is rejected'
        Bytes = [byte[]]@(0xEF, 0xBB, 0xBF, 0x41)
        RequireAscii = $false
        ExpectedAccepted = $false
    },
    [pscustomobject]@{
        Name = 'invalid UTF-8 byte sequence is rejected'
        Bytes = [byte[]]@(0xC3, 0x28)
        RequireAscii = $false
        ExpectedAccepted = $false
    },
    [pscustomobject]@{
        Name = 'embedded NUL byte is rejected'
        Bytes = [byte[]]@(0x41, 0x00, 0x42)
        RequireAscii = $false
        ExpectedAccepted = $false
    },
    [pscustomobject]@{
        Name = 'non-ASCII UTF-8 is rejected when the file requires ASCII'
        Bytes = [byte[]]@(0x43, 0x61, 0x66, 0xC3, 0xA9)
        RequireAscii = $true
        ExpectedAccepted = $false
    }
)

$selfTestFailures = 0
foreach ($case in $selfTests) {
    try {
        Invoke-EncodingSelfTest -Case $case
    }
    catch {
        $selfTestFailures++
        Write-Host ("FAIL: {0} - {1}" -f $case.Name, $_.Exception.Message) -ForegroundColor Red
    }
}
$selfTestTotal = $selfTests.Count
$selfTestPassed = $selfTestTotal - $selfTestFailures
Write-Host ("Source encoding self-tests: {0} passed, {1} failed, {2} total." -f
    $selfTestPassed, $selfTestFailures, $selfTestTotal)
if ($selfTestFailures -ne 0) {
    throw 'Source encoding self-tests failed.'
}

Write-Host ''
Write-Host '=== Repository text/source encoding scan ==='

$trackedPaths = @(& git -C $repoRoot ls-files)
$gitExitCode = $LASTEXITCODE
if ($gitExitCode -ne 0) {
    throw "git ls-files failed with exit code $gitExitCode."
}
if ($trackedPaths.Count -eq 0) {
    throw 'Git returned no tracked files; repository encoding scan cannot proceed.'
}

$textPaths = @($trackedPaths | Where-Object { Test-IsTextSourcePath -RelativePath ([string]$_) })
if ($textPaths.Count -eq 0) {
    throw 'No repository text/source files matched the encoding scan policy.'
}

$checkedCount = 0
$asciiCount = 0
foreach ($relativePath in $textPaths) {
    $relativePath = [string]$relativePath
    $fullPath = [System.IO.Path]::GetFullPath((Join-Path $repoRoot $relativePath))
    if (-not $fullPath.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Tracked path resolves outside the repository root: $relativePath"
    }
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Tracked text/source file is missing from the checkout: $relativePath"
    }

    $requireAscii = Test-RequiresAscii -RelativePath $relativePath
    $bytes = [System.IO.File]::ReadAllBytes($fullPath)
    try {
        Assert-TextBytes -Bytes $bytes -Path $relativePath -RequireAscii:$requireAscii
    }
    catch {
        throw ("Repository encoding validation failed: {0}" -f $_.Exception.Message)
    }

    $checkedCount++
    if ($requireAscii) {
        $asciiCount++
    }
}

Write-Host ("PASS: {0} tracked repository text/source files are valid UTF-8 without BOM and contain no NUL bytes." -f $checkedCount) -ForegroundColor Green
Write-Host ("PASS: {0} manifest/schema/hash/base64 files also satisfy strict ASCII." -f $asciiCount) -ForegroundColor Green
Write-Host ("Encoding policy self-tests: {0}/{0} PASS." -f $selfTestTotal)
Write-Host 'Source encoding result: PASS' -ForegroundColor Green
