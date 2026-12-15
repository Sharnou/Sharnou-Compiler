[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$PinsPath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-H4ByteHash {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-H4PackageSha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}

function Assert-H4PackageMemberName {
    param([Parameter(Mandatory=$true)][string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.Length -gt 240 -or $Name -match '[^\x20-\x7E]') {
        throw 'Evidence package contains an empty, non-ASCII or oversized member name.'
    }
    if ($Name.Contains([char]92) -or $Name.StartsWith('/') -or $Name.Contains(':') -or $Name.EndsWith('/')) {
        throw ('Evidence package member uses a rooted or non-canonical path: '+$Name)
    }
    foreach ($segment in $Name.Split('/')) {
        if ([string]::IsNullOrEmpty($segment) -or $segment -eq '.' -or $segment -eq '..' -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) {
            throw ('Evidence package member contains an unsafe path component: '+$Name)
        }
        if ($segment -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$') {
            throw ('Evidence package member contains a reserved Windows device name: '+$Name)
        }
    }
}

function Copy-H4PackageEntry {
    param(
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)][string]$DestinationRoot,
        [Parameter(Mandatory=$true)][long]$MaximumBytes
    )
    $name = [string]$Entry.FullName
    Assert-H4PackageMemberName -Name $name
    if ([long]$Entry.Length -lt 0 -or [long]$Entry.Length -gt $MaximumBytes) {
        throw ('Evidence package member exceeds its bounded expansion size: '+$name)
    }
    $external = [long]$Entry.ExternalAttributes
    $unixType = ($external -shr 16) -band 0xF000
    if ($unixType -eq 0xA000 -or (($external -band 0xFFFF) -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw ('Evidence package link/reparse member is prohibited: '+$name)
    }
    if ($Entry.CompressedLength -gt 0 -and [long]$Entry.Length -gt ([long]$Entry.CompressedLength * 1000L)) {
        throw ('Evidence package member exceeds the compression-ratio limit: '+$name)
    }
    $root = [IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\') + '\'
    $target = [IO.Path]::GetFullPath((Join-Path $root ($name.Replace('/','\'))))
    if (-not $target.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)) {
        throw ('Evidence package member resolves outside its extraction root: '+$name)
    }
    if (Test-Path -LiteralPath $target) { throw ('Evidence package extraction would overwrite a path: '+$name) }
    $parent = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    $source = $Entry.Open()
    $destination = [IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $buffer = New-Object byte[] 65536
        [long]$written = 0
        while (($read = $source.Read($buffer,0,$buffer.Length)) -gt 0) {
            $written += $read
            if ($written -gt $MaximumBytes -or $written -gt [long]$Entry.Length) {
                throw ('Evidence package member expanded beyond its declared length: '+$name)
            }
            $destination.Write($buffer,0,$read)
        }
        if ($written -ne [long]$Entry.Length) { throw ('Evidence package member length mismatch: '+$name) }
    }
    finally { $destination.Dispose(); $source.Dispose() }
    return $target
}

$pinsFull = [IO.Path]::GetFullPath($PinsPath)
$outputFull = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $outputFull) { throw 'Evidence package output directory already exists; refusing overwrite.' }
$pins = Get-Content -LiteralPath $pinsFull -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
if ([string]$pins.schema -cne 'sharnou-h4-e2-source-package-pins/1' -or [string]$pins.milestone -cne 'H.4.0-E.2') {
    throw 'H.4 E.2 source-package pin manifest identity is invalid.'
}
if ([long]$pins.package.bytes -ne 1639853 -or [string]$pins.package.sha256 -cne '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6') {
    throw 'H.4 E.2 outer evidence-package identity differs from the frozen pin.'
}
$packageUri = $null
if (-not [Uri]::TryCreate([string]$pins.package.url,[UriKind]::Absolute,[ref]$packageUri)) { throw 'Evidence-package URL is not an absolute URI.' }
if ($packageUri.Scheme -cne 'https' -or $packageUri.Port -ne 443 -or $packageUri.DnsSafeHost -cne 'github.com' -or
    -not [string]::IsNullOrEmpty($packageUri.UserInfo) -or -not [string]::IsNullOrEmpty($packageUri.Fragment)) {
    throw 'Evidence-package URL must be the pinned HTTPS GitHub attachment without credentials or fragment.'
}

$null = New-Item -ItemType Directory -Path $outputFull -Force
$packagePath = Join-Path $outputFull 'H4.0-E-Archive-Evidence-Package-20261129.zip'
$oldProtocol = [Net.ServicePointManager]::SecurityProtocol
$oldRevocation = [Net.ServicePointManager]::CheckCertificateRevocationList
$redirectCount = 0
$observedMediaType = '(not-observed)'
$requestUri = $packageUri
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::CheckCertificateRevocationList = $true
    while ($true) {
        $request = [Net.HttpWebRequest]::Create($requestUri)
        $request.Method = 'GET'
        $request.AllowAutoRedirect = $false
        $request.Proxy = $null
        $request.UseDefaultCredentials = $false
        $request.PreAuthenticate = $false
        $request.CookieContainer = $null
        $request.KeepAlive = $false
        $request.UserAgent = 'Sharnou-H4-E2-Evidence-Intake/1.0'
        $request.Timeout = 30000
        $request.ReadWriteTimeout = 30000
        $response = $null
        try {
            $response = [Net.HttpWebResponse]$request.GetResponse()
            $status = [int]$response.StatusCode
            if ($status -in @(301,302,303,307,308)) {
                if ($redirectCount -ge 1) { throw 'Evidence-package attachment exceeded its single permitted redirect.' }
                $location = [string]$response.Headers['Location']
                if ([string]::IsNullOrWhiteSpace($location)) { throw 'Evidence-package redirect has no Location header.' }
                $nextUri = [Uri]::new($requestUri,$location)
                if ($requestUri.DnsSafeHost -cne 'github.com' -or $nextUri.DnsSafeHost -cne 'objects.githubusercontent.com' -or
                    $nextUri.Scheme -cne 'https' -or $nextUri.Port -ne 443 -or
                    -not [string]::IsNullOrEmpty($nextUri.UserInfo) -or -not [string]::IsNullOrEmpty($nextUri.Fragment)) {
                    throw 'Evidence-package redirect target violates the pinned HTTPS host transition.'
                }
                $response.Dispose(); $response=$null
                $requestUri=$nextUri
                $redirectCount++
                continue
            }
            if ($status -ne 200) { throw ('Evidence-package request returned HTTP '+$status+'; expected 200.') }
            if ($response.ResponseUri.AbsoluteUri -cne $requestUri.AbsoluteUri) { throw 'Evidence-package response URI changed outside the explicit redirect policy.' }
            if ([long]$response.ContentLength -ne [long]$pins.package.bytes) { throw 'Evidence-package Content-Length differs from its pinned byte length.' }
            $observedMediaType = [string]$response.ContentType
            $mediaSeparator = $observedMediaType.IndexOf(';')
            if ($mediaSeparator -ge 0) { $observedMediaType=$observedMediaType.Substring(0,$mediaSeparator) }
            $observedMediaType=$observedMediaType.Trim().ToLowerInvariant()
            if ([string]::IsNullOrWhiteSpace($observedMediaType)) { $observedMediaType='(unspecified)' }
            $network=$response.GetResponseStream()
            $file=[IO.File]::Open($packagePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try {
                $buffer=New-Object byte[] 65536
                [long]$received=0
                while (($read=$network.Read($buffer,0,$buffer.Length)) -gt 0) {
                    $received+=$read
                    if ($received -gt [long]$pins.package.bytes) { throw 'Evidence-package body exceeded its pinned size.' }
                    $file.Write($buffer,0,$read)
                }
                if ($received -ne [long]$pins.package.bytes) { throw 'Evidence-package body ended before its pinned size.' }
            }
            finally { $file.Dispose(); $network.Dispose() }
            break
        }
        finally { if ($null -ne $response) { $response.Dispose() } }
    }
}
finally {
    [Net.ServicePointManager]::SecurityProtocol=$oldProtocol
    [Net.ServicePointManager]::CheckCertificateRevocationList=$oldRevocation
}

$outerHash=Get-H4PackageSha256 -Path $packagePath
if ($outerHash -cne [string]$pins.package.sha256) { throw 'Evidence-package SHA-256 mismatch; its ZIP structure was not opened.' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$extractRoot=Join-Path $outputFull 'EvidencePackage'
$null=New-Item -ItemType Directory -Path $extractRoot -Force
$expectedNames=@(
    'Archives/M1-M6-original-SHA256SUMS.txt',
    'Archives/Sharnou-Compiler-Milestone6-D3D11-Release.zip',
    'Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip',
    'README.md',
    'Reports/H4.0-E-independent-archive-comparison.md',
    'Reports/M1-M6-inventory.v1.json',
    'Reports/M1-M6-sidecar-verification.v1.json',
    'Reports/M1-M6-vs-R25-R4-comparison.v1.json',
    'Reports/R25-R4-inventory.v1.json',
    'evidence-manifest.json'
)
$expectedSet=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
foreach ($name in $expectedNames) { $null=$expectedSet.Add($name) }
$seen=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$pinnedLengths=@{
    'Archives/M1-M6-original-SHA256SUMS.txt'=[long]$pins.inputs.m1_m6.sidecarBytes
    'Archives/Sharnou-Compiler-Milestone6-D3D11-Release.zip'=[long]$pins.inputs.m1_m6.bytes
    'Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip'=[long]$pins.inputs.r25_r4.bytes
}
$zip=[IO.Compression.ZipFile]::OpenRead($packagePath)
try {
    if ($zip.Entries.Count -ne $expectedNames.Count) { throw 'Evidence package must contain exactly ten expected members.' }
    [long]$expandedTotal=0
    foreach ($entry in $zip.Entries) {
        $name=[string]$entry.FullName
        Assert-H4PackageMemberName -Name $name
        if (-not $seen.Add($name)) { throw ('Evidence package duplicate/case-colliding path: '+$name) }
        if (-not $expectedSet.Contains($name)) { throw ('Unexpected evidence-package member: '+$name) }
        [long]$max=600000
        if ($pinnedLengths.ContainsKey($name)) {
            $max=[long]$pinnedLengths[$name]
            if ([long]$entry.Length -ne $max) { throw ('Pinned evidence-package member length mismatch: '+$name) }
        }
        if ([long]$entry.Length -gt $max) { throw ('Evidence-package member exceeds its path-specific size cap: '+$name) }
        if ($entry.CompressedLength -gt 0 -and [long]$entry.Length -gt ([long]$entry.CompressedLength*1000L)) { throw ('Evidence-package compression ratio limit exceeded: '+$name) }
        $expandedTotal += [long]$entry.Length
        if ($expandedTotal -gt 3000000) { throw 'Evidence-package aggregate expansion exceeds 3,000,000 bytes.' }
    }
    foreach ($name in $expectedNames) { if (-not $seen.Contains($name)) { throw ('Missing evidence-package member: '+$name) } }
    foreach ($entry in $zip.Entries) { $null=Copy-H4PackageEntry -Entry $entry -DestinationRoot $extractRoot -MaximumBytes $(if ($pinnedLengths.ContainsKey([string]$entry.FullName)) { [long]$pinnedLengths[[string]$entry.FullName] } else { 600000 }) }
}
finally { $zip.Dispose() }

$m1=Join-Path $extractRoot 'Archives\Sharnou-Compiler-Milestone6-D3D11-Release.zip'
$r25=Join-Path $extractRoot 'Archives\Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip'
$looseSidecar=Join-Path $extractRoot 'Archives\M1-M6-original-SHA256SUMS.txt'
if ((Get-H4PackageSha256 $m1) -cne [string]$pins.inputs.m1_m6.sha256 -or (Get-Item -LiteralPath $m1).Length -ne [long]$pins.inputs.m1_m6.bytes) { throw 'Nested original M1-M6 archive identity mismatch.' }
if ((Get-H4PackageSha256 $r25) -cne ([string]$pins.inputs.r25_r4.sha256).ToLowerInvariant() -or (Get-Item -LiteralPath $r25).Length -ne [long]$pins.inputs.r25_r4.bytes) { throw 'Nested R25-R4 archive identity mismatch.' }
if ((Get-H4PackageSha256 $looseSidecar) -cne [string]$pins.inputs.m1_m6.sidecarSha256 -or (Get-Item -LiteralPath $looseSidecar).Length -ne [long]$pins.inputs.m1_m6.sidecarBytes) { throw 'Original loose sidecar identity mismatch.' }

$innerManifest=Get-Content -LiteralPath (Join-Path $extractRoot 'evidence-manifest.json') -Raw | ConvertFrom-Json -ErrorAction Stop
$innerM1=@($innerManifest.inputs | Where-Object { $_.path -ceq 'Archives/Sharnou-Compiler-Milestone6-D3D11-Release.zip' })
$innerR25=@($innerManifest.inputs | Where-Object { $_.path -ceq 'Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip' })
if ($innerM1.Count -ne 1 -or $innerR25.Count -ne 1 -or [long]$innerM1[0].bytes -ne [long]$pins.inputs.m1_m6.bytes -or [string]$innerM1[0].sha256 -cne [string]$pins.inputs.m1_m6.sha256 -or [long]$innerR25[0].bytes -ne [long]$pins.inputs.r25_r4.bytes -or [string]$innerR25[0].sha256 -cne ([string]$pins.inputs.r25_r4.sha256).ToLowerInvariant()) {
    throw 'Inner evidence manifest archive identities do not match the frozen external pins.'
}
if ([string]$innerManifest.m1_m6_internal_sidecar.archive_entry -cne [string]$pins.inputs.m1_m6.sidecarArchiveEntry -or [string]$innerManifest.m1_m6_internal_sidecar.package_path -cne 'Archives/M1-M6-original-SHA256SUMS.txt' -or [long]$innerManifest.m1_m6_internal_sidecar.bytes -ne [long]$pins.inputs.m1_m6.sidecarBytes -or [string]$innerManifest.m1_m6_internal_sidecar.sha256 -cne [string]$pins.inputs.m1_m6.sidecarSha256) {
    throw 'Inner evidence manifest original-sidecar identity does not match the frozen external pins.'
}

$m1Zip=[IO.Compression.ZipFile]::OpenRead($m1)
try {
    $embedded=$m1Zip.GetEntry([string]$pins.inputs.m1_m6.sidecarArchiveEntry)
    if ($null -eq $embedded) { throw 'Embedded M1-M6 sidecar is absent from the original archive.' }
    $stream=$embedded.Open(); $memory=New-Object IO.MemoryStream
    try { $stream.CopyTo($memory); $embeddedBytes=$memory.ToArray() }
    finally { $memory.Dispose(); $stream.Dispose() }
    $looseBytes=[IO.File]::ReadAllBytes($looseSidecar)
    if ($embeddedBytes.Length -ne $looseBytes.Length -or (Get-H4ByteHash -Bytes $embeddedBytes) -cne (Get-H4ByteHash -Bytes $looseBytes)) { throw 'Loose sidecar bytes differ from the original sidecar embedded in M1-M6.' }
}
finally { $m1Zip.Dispose() }

$record=[ordered]@{
    schema='sharnou-h4-e2-package-intake/1'
    disposition='PACKAGE_AND_NESTED_INPUTS_VERIFIED'
    sourceUrl=[string]$pins.package.url
    retrievedUtc=[DateTime]::UtcNow.ToString('o')
    httpStatus=200
    redirectCount=$redirectCount
    finalHost=$requestUri.DnsSafeHost.ToLowerInvariant()
    mediaType=$observedMediaType
    package=[ordered]@{ bytes=(Get-Item -LiteralPath $packagePath).Length; sha256=$outerHash; filename=[IO.Path]::GetFileName($packagePath) }
    inputs=[ordered]@{
        m1M6=[ordered]@{ bytes=(Get-Item -LiteralPath $m1).Length; sha256=(Get-H4PackageSha256 $m1); sidecarBytes=(Get-Item -LiteralPath $looseSidecar).Length; sidecarSha256=(Get-H4PackageSha256 $looseSidecar); embeddedSidecarByteIdentical=$true }
        r25R4=[ordered]@{ bytes=(Get-Item -LiteralPath $r25).Length; sha256=(Get-H4PackageSha256 $r25) }
    }
    outerPackageMembersExecuted=$false
    nestedArchiveBinariesExecuted=$false
    signedRedirectUrlPersisted=$false
}
[IO.File]::WriteAllText((Join-Path $outputFull 'package-intake.v1.json'),(ConvertTo-Json -InputObject $record -Depth 12),([Text.UTF8Encoding]::new($false)))
$inputRoot=Join-Path $outputFull 'EvidencePackage\Archives'
Write-Host 'H.4 E.2 evidence package intake: PASS' -ForegroundColor Green
Write-Host ('Outer package SHA-256: '+$outerHash)
Write-Host ('M1-M6 SHA-256: '+(Get-H4PackageSha256 $m1)+'; sidecar byte-identical: true')
Write-Host ('R25-R4 SHA-256: '+(Get-H4PackageSha256 $r25))
Write-Host ('Evidence input root: '+$inputRoot)
