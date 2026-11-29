[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ManifestPath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Get-H4Sha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($stream)
        return ([BitConverter]::ToString($hash)).Replace('-','').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
        $stream.Dispose()
    }
}

function Get-H4ByteSha256 {
    param([Parameter(Mandatory=$true)][byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

function Assert-H4SafePackagePath {
    param([Parameter(Mandatory=$true)][string]$Name)
    if ([string]::IsNullOrEmpty($Name) -or $Name.Length -gt 240) {
        throw 'Evidence package member has an empty or oversized path.'
    }
    if ($Name -match '[^\x20-\x7E]' -or $Name.Contains('\') -or $Name.StartsWith('/') -or $Name.Contains(':')) {
        throw ('Evidence package member has a non-canonical or rooted path: '+$Name)
    }
    if ($Name.EndsWith('/')) { throw 'Directory entries are not permitted in the evidence package.' }
    $segments = $Name.Split('/')
    foreach ($segment in $segments) {
        if ([string]::IsNullOrEmpty($segment) -or $segment -eq '.' -or $segment -eq '..' -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) {
            throw ('Evidence package member contains an unsafe path segment: '+$Name)
        }
        if ($segment -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?$') {
            throw ('Evidence package member contains a reserved Windows device name: '+$Name)
        }
    }
}

function Copy-H4ZipEntry {
    param(
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)][string]$DestinationRoot,
        [Parameter(Mandatory=$true)][long]$MaximumBytes
    )
    $name = [string]$Entry.FullName
    Assert-H4SafePackagePath -Name $name
    if ([long]$Entry.Length -lt 0 -or [long]$Entry.Length -gt $MaximumBytes) {
        throw ('Evidence package member exceeds its expanded-size limit: '+$name)
    }
    $external = [int]$Entry.ExternalAttributes
    $unixType = ($external -shr 16) -band 0xF000
    if ($unixType -eq 0xA000 -or (($external -band 0xFFFF) -band [int][IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw ('Evidence package links and reparse points are rejected: '+$name)
    }
    if ($Entry.CompressedLength -gt 0 -and ($Entry.Length -gt ($Entry.CompressedLength * 1000L))) {
        throw ('Evidence package member exceeds the permitted compression ratio: '+$name)
    }
    $root = [IO.Path]::GetFullPath($DestinationRoot).TrimEnd('\') + '\'
    $relative = $name.Replace('/','\')
    $target = [IO.Path]::GetFullPath((Join-Path $root $relative))
    if (-not $target.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)) {
        throw ('Evidence package member resolves outside its extraction root: '+$name)
    }
    if (Test-Path -LiteralPath $target) { throw ('Evidence package extraction would overwrite a path: '+$name) }
    $parent = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $input = $Entry.Open()
    $output = [IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $buffer = New-Object byte[] 65536
        [long]$written = 0
        while (($read = $input.Read($buffer,0,$buffer.Length)) -gt 0) {
            $written += $read
            if ($written -gt $MaximumBytes -or $written -gt [long]$Entry.Length) {
                throw ('Evidence package member expanded beyond its declared bound: '+$name)
            }
            $output.Write($buffer,0,$read)
        }
        if ($written -ne [long]$Entry.Length) {
            throw ('Evidence package member expanded length differs from its ZIP directory record: '+$name)
        }
    }
    finally {
        $output.Dispose()
        $input.Dispose()
    }
    return $target
}

function Assert-H4InventoryMatchesReference {
    param(
        [Parameter(Mandatory=$true)]$Actual,
        [Parameter(Mandatory=$true)]$Reference,
        [Parameter(Mandatory=$true)][string]$Label,
        [Parameter(Mandatory=$true)][int]$ExpectedFiles,
        [string]$ExpectedRootPrefix
    )
    if ([int]$Actual.schemaVersion -ne 1) { throw ($Label+' generated inventory schema version is not 1.') }
    if ([int]$Actual.files.Count -ne $ExpectedFiles) { throw ($Label+' generated inventory file count mismatch.') }
    if ([int]$Reference.files.Count -ne $ExpectedFiles) { throw ($Label+' supplementary inventory file count mismatch.') }
    if ([int]$Reference.entries.Count -ne $ExpectedFiles) { throw ($Label+' supplementary inventory entry count mismatch.') }
    if ($Actual.audit.status -cne 'INVENTORY_VERIFIED') { throw ($Label+' generated inventory is not marked INVENTORY_VERIFIED.') }
    if ([string]$Actual.audit.pathRootPrefix -cne [string]$ExpectedRootPrefix) { throw ($Label+' inventory path-root prefix metadata mismatch.') }
    $actualMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($entry in @($Actual.files)) {
        $path = [string]$entry.path
        if ($actualMap.ContainsKey($path)) { throw ($Label+' generated inventory contains a duplicate path: '+$path) }
        $actualMap.Add($path,$entry)
    }
    $referenceMap = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
    foreach ($entry in @($Reference.files)) {
        if ([bool]$entry.is_directory) { throw ($Label+' supplementary file list contains a directory record.') }
        $path = [string]$entry.path
        if ($referenceMap.ContainsKey($path)) { throw ($Label+' supplementary inventory contains a duplicate path: '+$path) }
        $referenceMap.Add($path,$entry)
    }
    if ($actualMap.Count -ne $referenceMap.Count) { throw ($Label+' complete path inventory cardinality differs.') }
    foreach ($path in $referenceMap.Keys) {
        if (-not $actualMap.ContainsKey($path)) { throw ($Label+' Windows inventory is missing path: '+$path) }
        $a = $actualMap[$path]
        $r = $referenceMap[$path]
        if ([string]$a.originalName -cne [string]$r.original_path) { throw ($Label+' original path spelling differs: '+$path) }
        if ([long]$a.byteLength -ne [long]$r.byte_length) { throw ($Label+' byte length differs: '+$path) }
        if ([string]$a.sha256 -cne ([string]$r.sha256).ToLowerInvariant()) { throw ($Label+' SHA-256 differs: '+$path) }
        if ([string]$a.crc32 -cne ([string]$r.crc32).ToLowerInvariant()) { throw ($Label+' CRC-32 differs: '+$path) }
        if ([string]$a.role -cne [string]$r.role) { throw ($Label+' role classification differs: '+$path) }
        if ([int]$a.compressionMethod -ne [int]$r.compression_method) { throw ($Label+' compression method differs: '+$path) }
        if ([long]$a.compressedByteLength -ne [long]$r.compressed_byte_length) { throw ($Label+' compressed member length differs: '+$path) }
    }
    return $actualMap.Count
}

function Assert-H4ComparisonMatchesReference {
    param([Parameter(Mandatory=$true)]$Actual,[Parameter(Mandatory=$true)]$Reference)
    if ($Actual.classification -cne 'DIFFERENT' -or $Reference.classification -cne 'DIFFERENT') {
        throw 'The archive comparison must remain DIFFERENT.'
    }
    $expected = @{
        leftFiles=126; rightFiles=611; identicalFiles=111
        changedCommonPaths=15; leftOnlyPaths=0; rightOnlyPaths=485
    }
    foreach ($name in $expected.Keys) {
        if ([long]$Actual.counts.$name -ne [long]$expected[$name]) {
            throw ('Windows comparison count mismatch: '+$name)
        }
    }
    $counts = @{
        m1_m6_files=126; r25_r4_files=611; common_paths=126
        identical_common_files=111; changed_common_files=15
        m1_m6_only_files=0; r25_r4_only_files=485
    }
    foreach ($name in $counts.Keys) {
        if ([long]$Reference.counts.$name -ne [long]$counts[$name]) {
            throw ('Supplementary comparison oracle mismatch: '+$name)
        }
    }
    $left = @($Actual.identicalPaths)
    $right = @($Reference.identical_paths)
    if ($left.Count -ne $right.Count) { throw 'Identical path inventory cardinality differs from the independent report.' }
    for ($i=0; $i -lt $left.Count; $i++) {
        if ([string]$left[$i] -cne [string]$right[$i]) { throw ('Identical path inventory differs at ordinal '+$i+'.') }
    }
    $left = @($Actual.leftOnlyPaths)
    $right = @($Reference.m1_m6_only_paths)
    if ($left.Count -ne $right.Count) { throw 'M1-M6-only path inventory cardinality differs.' }
    for ($i=0; $i -lt $left.Count; $i++) {
        if ([string]$left[$i] -cne [string]$right[$i]) { throw ('M1-M6-only path inventory differs at ordinal '+$i+'.') }
    }
    $left = @($Actual.rightOnlyPaths)
    $right = @($Reference.r25_r4_only_paths)
    if ($left.Count -ne $right.Count) { throw 'R25-R4-only path inventory cardinality differs.' }
    for ($i=0; $i -lt $left.Count; $i++) {
        if ([string]$left[$i] -cne [string]$right[$i]) { throw ('R25-R4-only path inventory differs at ordinal '+$i+'.') }
    }
    $changedActual = @($Actual.changedCommonPaths)
    $changedReference = @($Reference.changed_common_paths)
    if ($changedActual.Count -ne $changedReference.Count) { throw 'Changed common path inventory cardinality differs.' }
    for ($i=0; $i -lt $changedActual.Count; $i++) {
        $a = $changedActual[$i]
        $r = $changedReference[$i]
        if ([string]$a.path -cne [string]$r.path -or
            [string]$a.leftSha256 -cne [string]$r.m1_m6.sha256 -or
            [string]$a.rightSha256 -cne [string]$r.r25_r4.sha256) {
            throw ('Changed common path evidence differs at ordinal '+$i+'.')
        }
    }
}

function Quote-H4ProcessArgument {
    param([Parameter(Mandatory=$true)][string]$Value)
    return '"' + $Value.Replace('"','\"') + '"'
}

$outputFull = $null
$observedMediaType = '(not-observed)'
$downloadComplete = $false
$packageHashVerified = $false
$outerPackageOpened = $false
$archiveAuditStarted = $false
$failurePhase = 'MANIFEST_VALIDATION'

try {
    if ($PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1) {
        throw 'E.2 requires Windows PowerShell 5.1.'
    }
    if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) {
        throw 'E.2 requires a 64-bit Windows PowerShell process and operating system.'
    }

    $manifestFull = [IO.Path]::GetFullPath($ManifestPath)
    $repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
    $manifest = Get-Content -LiteralPath $manifestFull -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ([string]$manifest.milestone -cne 'H.4.0-E.2') { throw 'Evidence manifest milestone identity mismatch.' }
    if ([string]$manifest.evidence_state.e1_2_windows_qualification -cne 'PASS') {
        throw 'E.1.2 exact-head Windows qualification is not recorded as PASS.'
    }
    if ([string]$manifest.evidence_state.e1_2_exact_head -cne 'bfe73f4cedb59231e9814fc1bf21daff6ba3a17a') {
        throw 'E.1.2 exact-head source identity mismatch.'
    }

    $package = $manifest.evidence_package
    $packageUrlText = [string]$package.package_download_url
    $allowedHosts = @($package.allowed_download_hosts)
    if ($packageUrlText -eq 'NOT_PROVIDED' -or [string]::IsNullOrWhiteSpace($packageUrlText) -or
        $allowedHosts.Count -eq 0 -or $allowedHosts -contains 'NOT_PROVIDED') {
        Write-Host 'E.2 BLOCKED: immutable evidence-package URL and exact host allow-list are not published.'
        Write-Host 'No download, extraction, archive audit or E.2 pass is claimed.'
        exit 2
    }

    $packageUri = $null
    if (-not [Uri]::TryCreate($packageUrlText,[UriKind]::Absolute,[ref]$packageUri)) { throw 'Evidence package URL is not an absolute URI.' }
    if ($packageUri.Scheme -cne 'https' -or $packageUri.Port -ne 443 -or
        -not [string]::IsNullOrEmpty($packageUri.UserInfo) -or
        -not [string]::IsNullOrEmpty($packageUri.Fragment)) {
        throw 'Evidence package URL must be HTTPS on port 443 without credentials or fragment.'
    }
    if ($allowedHosts -notcontains $packageUri.DnsSafeHost.ToLowerInvariant()) {
        throw 'Evidence package URL host is not present in the exact manifest host allow-list.'
    }
    if ([string]$package.sha256 -cne '6e9e7e496e2ac718234c6688108a1534f8828098e6517d546817ad0d638f6be6' -or
        [long]$package.size_bytes -ne 1639853) {
        throw 'Outer evidence package digest or size pins differ from the approved identity.'
    }

    $outputFull = [IO.Path]::GetFullPath($OutputDirectory)
    if (Test-Path -LiteralPath $outputFull) { throw 'E.2 output directory already exists; refusing to overwrite prior evidence.' }
    New-Item -ItemType Directory -Path $outputFull -Force | Out-Null

    $tempBase = $env:RUNNER_TEMP
    if ([string]::IsNullOrWhiteSpace($tempBase)) { $tempBase = [IO.Path]::GetTempPath() }
    $workRoot = Join-Path $tempBase ('H4-E2-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $workRoot -Force | Out-Null
    $packagePath = Join-Path $workRoot 'evidence-package.zip'
    $extractRoot = Join-Path $workRoot 'package'
    New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null

    $oldProtocol = [Net.ServicePointManager]::SecurityProtocol
    $oldRevocation = [Net.ServicePointManager]::CheckCertificateRevocationList
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::CheckCertificateRevocationList = $true
    $maximumRedirects = 1
    $redirectCount = 0
    $requestUri = $packageUri
    $failurePhase = 'PACKAGE_HTTP_INTAKE'
    try {
        while ($true) {
            $request = [Net.HttpWebRequest]::Create($requestUri)
            $request.Method = 'GET'
            $request.AllowAutoRedirect = $false
            $request.Proxy = $null
            $request.UseDefaultCredentials = $false
            $request.PreAuthenticate = $false
            $request.CookieContainer = $null
            $request.KeepAlive = $false
            $request.UserAgent = 'Sharnou-H4-E2-Archive-Auditor/1.0'
            $request.Timeout = 30000
            $request.ReadWriteTimeout = 30000
            $response = $null
            try {
                $response = [Net.HttpWebResponse]$request.GetResponse()
                $statusCode = [int]$response.StatusCode
                if ($statusCode -in @(301,302,303,307,308)) {
                    if ($redirectCount -ge $maximumRedirects) {
                        throw 'Evidence package exceeded the single permitted attachment redirect.'
                    }
                    $location = [string]$response.Headers['Location']
                    if ([string]::IsNullOrWhiteSpace($location)) {
                        throw 'Evidence package redirect did not include a Location header.'
                    }
                    $nextUri = $null
                    try { $nextUri = [Uri]::new($requestUri,$location) }
                    catch { throw 'Evidence package redirect Location is not a valid URI.' }
                    if ($nextUri.Scheme -cne 'https' -or $nextUri.Port -ne 443 -or
                        -not [string]::IsNullOrEmpty($nextUri.UserInfo) -or
                        -not [string]::IsNullOrEmpty($nextUri.Fragment)) {
                        throw 'Evidence package redirect must remain HTTPS on port 443 without credentials or fragment.'
                    }
                    if ($requestUri.DnsSafeHost -cne 'github.com' -or
                        $nextUri.DnsSafeHost -cne 'objects.githubusercontent.com' -or
                        $allowedHosts -cnotcontains $nextUri.DnsSafeHost.ToLowerInvariant()) {
                        throw 'Evidence package redirect target is not the approved objects.githubusercontent.com host.'
                    }
                    $response.Dispose()
                    $response = $null
                    $requestUri = $nextUri
                    $redirectCount++
                    continue
                }
                if ($statusCode -ne 200) {
                    throw ('Evidence package server returned HTTP '+$statusCode+'; only HTTP 200 is accepted after the bounded redirect.')
                }
                if ($response.ResponseUri.AbsoluteUri -cne $requestUri.AbsoluteUri) {
                    throw 'Evidence package response URI changed outside the explicit redirect policy.'
                }
                if ($response.ContentLength -lt 0 -or $response.ContentLength -ne [long]$package.size_bytes) {
                    throw 'Evidence package HTTP Content-Length differs from the pinned byte length.'
                }
                # Content-Type is transport metadata, not package identity. Record a normalized media type;
                # the pinned byte length and SHA-256 remain authoritative before ZIP parsing.
                $observedMediaType = [string]$response.ContentType
                $mediaTypeSeparator = $observedMediaType.IndexOf(';')
                if ($mediaTypeSeparator -ge 0) {
                    $observedMediaType = $observedMediaType.Substring(0,$mediaTypeSeparator)
                }
                $observedMediaType = $observedMediaType.Trim().ToLowerInvariant()
                if ([string]::IsNullOrWhiteSpace($observedMediaType)) {
                    $observedMediaType = '(unspecified)'
                }
                elseif ($observedMediaType -notmatch '^[a-z0-9!#                if ($response.ContentType -notmatch '^(?i:application/zip|application/octet-stream|binary/octet-stream)(?:\s*;.*)?$') {
                    throw 'Evidence package server returned an unsupported content type.'
                }
^_.+-]+/[a-z0-9!#                if ($response.ContentType -notmatch '^(?i:application/zip|application/octet-stream|binary/octet-stream)(?:\s*;.*)?$') {
                    throw 'Evidence package server returned an unsupported content type.'
                }
^_.+-]+                $network = $response.GetResponseStream()
                $file = [IO.File]::Open($packagePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try {
                    $buffer = New-Object byte[] 65536
                    [long]$received = 0
                    while (($read = $network.Read($buffer,0,$buffer.Length)) -gt 0) {
                        $received += $read
                        if ($received -gt [long]$package.size_bytes) {
                            throw 'Evidence package exceeded its pinned byte limit while downloading.'
                        }
                        $file.Write($buffer,0,$read)
                    }
                    if ($received -ne [long]$package.size_bytes) {
                        throw 'Evidence package download ended before its pinned byte length.'
                    }
                }
                finally {
                    $file.Dispose()
                    $network.Dispose()
                }
                break
            }
            finally {
                if ($null -ne $response) { $response.Dispose() }
            }
        }
    }
    finally {
        [Net.ServicePointManager]::SecurityProtocol = $oldProtocol
        [Net.ServicePointManager]::CheckCertificateRevocationList = $oldRevocation
    }

    $downloadComplete = $true
    $failurePhase = 'PACKAGE_SHA256_VERIFICATION'
    $observedPackageHash = Get-H4Sha256 -Path $packagePath
    if ($observedPackageHash -cne [string]$package.sha256) { throw 'Evidence package SHA-256 mismatch; package was not opened.' }
    $packageHashVerified = $true

    $failurePhase = 'OUTER_PACKAGE_ZIP_VALIDATION'
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($packagePath)
    $outerPackageOpened = $true
    $expectedNames = @(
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
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [long]$expandedTotal = 0
    try {
        if ($zip.Entries.Count -ne $expectedNames.Count) { throw 'Evidence package file count differs from the exact ten-file package contract.' }
        foreach ($entry in $zip.Entries) {
            $name = [string]$entry.FullName
            Assert-H4SafePackagePath -Name $name
            if (-not $seen.Add($name)) { throw ('Evidence package has a duplicate or case-folded member: '+$name) }
            if ($expectedNames -cnotcontains $name) { throw ('Evidence package has an unexpected member: '+$name) }
            if ([long]$entry.Length -gt 600000) { throw ('Evidence package member exceeds 600,000 expanded bytes: '+$name) }
            $expandedTotal += [long]$entry.Length
            if ($expandedTotal -gt 3000000) { throw 'Evidence package aggregate expanded size exceeds 3,000,000 bytes.' }
            if ($entry.CompressedLength -gt 0 -and $entry.Length -gt ($entry.CompressedLength * 1000L)) {
                throw ('Evidence package member compression ratio exceeds its bound: '+$name)
            }
        }
        foreach ($name in $expectedNames) {
            if (-not $seen.Contains($name)) { throw ('Evidence package is missing required member: '+$name) }
        }
        foreach ($entry in $zip.Entries) {
            Copy-H4ZipEntry -Entry $entry -DestinationRoot $extractRoot -MaximumBytes 600000 | Out-Null
        }
    }
    finally { $zip.Dispose() }

    $innerManifestPath = Join-Path $extractRoot 'evidence-manifest.json'
    $innerManifest = Get-Content -LiteralPath $innerManifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $innerM1 = @($innerManifest.inputs | Where-Object { $_.path -eq 'Archives/Sharnou-Compiler-Milestone6-D3D11-Release.zip' })
    $innerR25 = @($innerManifest.inputs | Where-Object { $_.path -eq 'Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip' })
    if ($innerM1.Count -ne 1 -or $innerR25.Count -ne 1) { throw 'Evidence package inner manifest input set is incomplete or ambiguous.' }
    if ([long]$innerM1[0].bytes -ne 95939 -or [string]$innerM1[0].sha256 -cne [string]$manifest.inputs.m1_m6.sha256) {
        throw 'Evidence package inner M1-M6 identity differs from the approved outer manifest.'
    }
    if ([string]$innerManifest.m1_m6_internal_sidecar.archive_entry -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.path -or
        [string]$innerManifest.m1_m6_internal_sidecar.package_path -cne 'Archives/M1-M6-original-SHA256SUMS.txt' -or
        [long]$innerManifest.m1_m6_internal_sidecar.bytes -ne [long]$manifest.inputs.m1_m6.embedded_sidecar.size_bytes -or
        [string]$innerManifest.m1_m6_internal_sidecar.sha256 -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) {
        throw 'Evidence package inner original-sidecar identity differs from the pinned manifest.'
    }
    if ([long]$innerR25[0].bytes -ne 1526590 -or [string]$innerR25[0].sha256 -cne ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()) {
        throw 'Evidence package inner R25-R4 identity differs from the approved outer manifest.'
    }

    $m1Path = Join-Path $extractRoot 'Archives\Sharnou-Compiler-Milestone6-D3D11-Release.zip'
    $r25Path = Join-Path $extractRoot 'Archives\Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip'
    $sidecarPath = Join-Path $extractRoot 'Archives\M1-M6-original-SHA256SUMS.txt'
    if ((Get-H4Sha256 -Path $m1Path) -cne [string]$manifest.inputs.m1_m6.sha256) { throw 'Extracted M1-M6 archive does not match its pinned digest.' }
    if ((Get-H4Sha256 -Path $r25Path) -cne ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()) { throw 'Extracted R25-R4 archive does not match its pinned digest.' }
    if ((Get-H4Sha256 -Path $sidecarPath) -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) { throw 'Extracted original sidecar does not match its pinned digest.' }

    $m1Zip = [IO.Compression.ZipFile]::OpenRead($m1Path)
    try {
        $embedded = $m1Zip.GetEntry([string]$manifest.inputs.m1_m6.embedded_sidecar.path)
        if ($null -eq $embedded) { throw 'Original M1-M6 embedded sidecar path is missing.' }
        $embeddedStream = $embedded.Open()
        $embeddedMemory = New-Object IO.MemoryStream
        try {
            $embeddedStream.CopyTo($embeddedMemory)
            $embeddedBytes = $embeddedMemory.ToArray()
        }
        finally { $embeddedMemory.Dispose(); $embeddedStream.Dispose() }
        $looseBytes = [IO.File]::ReadAllBytes($sidecarPath)
        if ($embeddedBytes.Length -ne $looseBytes.Length -or
            (Get-H4ByteSha256 -Bytes $embeddedBytes) -cne (Get-H4ByteSha256 -Bytes $looseBytes)) {
            throw 'Loose original sidecar bytes are not identical to the embedded archive sidecar.'
        }
    }
    finally { $m1Zip.Dispose() }

    $auditOutput = Join-Path $outputFull 'Windows-Archive-Audit'
    $runner = Join-Path $repoRoot 'Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1'
    $module = Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'
    if (-not (Test-Path -LiteralPath $runner -PathType Leaf) -or -not (Test-Path -LiteralPath $module -PathType Leaf)) {
        throw 'Repository archive auditor or real-archive runner is missing.'
    }
    $stdoutPath = Join-Path $outputFull 'archive-auditor.stdout.txt'
    $stderrPath = Join-Path $outputFull 'archive-auditor.stderr.txt'
    $powershellExe = Join-Path $PSHOME 'powershell.exe'
    $argumentLine = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ' +
        (Quote-H4ProcessArgument -Value $runner) +
        ' -M1M6ArchivePath ' + (Quote-H4ProcessArgument -Value $m1Path) +
        ' -R25R4ArchivePath ' + (Quote-H4ProcessArgument -Value $r25Path) +
        ' -OutputDirectory ' + (Quote-H4ProcessArgument -Value $auditOutput)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $process.StartInfo.FileName = $powershellExe
    $process.StartInfo.Arguments = $argumentLine
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    $failurePhase = 'WINDOWS_ARCHIVE_AUDIT'
    $archiveAuditStarted = $true
    if (-not $process.Start()) { throw 'Could not start the separate Windows PowerShell archive-auditor process.' }
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    $runnerExitCode = [int]$process.ExitCode
    $process.Dispose()
    [IO.File]::WriteAllText($stdoutPath,$stdout,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($stderrPath,$stderr,([Text.UTF8Encoding]::new($false)))
    if ($runnerExitCode -ne 0) { throw ('Windows archive auditor returned exit code '+$runnerExitCode+'.') }

    $auditM1Path = Join-Path $auditOutput 'M1-M6-inventory.v1.json'
    $auditR25Path = Join-Path $auditOutput 'R25-R4-inventory.v1.json'
    $auditComparisonPath = Join-Path $auditOutput 'M1-M6-vs-R25-R4-comparison.v1.json'
    $refM1Path = Join-Path $extractRoot 'Reports\M1-M6-inventory.v1.json'
    $refR25Path = Join-Path $extractRoot 'Reports\R25-R4-inventory.v1.json'
    $refSidecarPath = Join-Path $extractRoot 'Reports\M1-M6-sidecar-verification.v1.json'
    $refComparisonPath = Join-Path $extractRoot 'Reports\M1-M6-vs-R25-R4-comparison.v1.json'
    $actualM1 = Get-Content -LiteralPath $auditM1Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $actualR25 = Get-Content -LiteralPath $auditR25Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $actualComparison = Get-Content -LiteralPath $auditComparisonPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceM1 = Get-Content -LiteralPath $refM1Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceR25 = Get-Content -LiteralPath $refR25Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceSidecar = Get-Content -LiteralPath $refSidecarPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceComparison = Get-Content -LiteralPath $refComparisonPath -Raw | ConvertFrom-Json -ErrorAction Stop

    $m1Count = Assert-H4InventoryMatchesReference -Actual $actualM1 -Reference $referenceM1 -Label 'M1-M6' -ExpectedFiles 126 -ExpectedRootPrefix 'Sharnou-Compiler-Milestone6/'
    $r25Count = Assert-H4InventoryMatchesReference -Actual $actualR25 -Reference $referenceR25 -Label 'R25-R4' -ExpectedFiles 611 -ExpectedRootPrefix ''
    if ($actualM1.sidecar.verified -ne $true -or [int]$actualM1.sidecar.entries -ne 125) {
        throw 'Windows PowerShell original M1-M6 sidecar verification is not exactly 125/125.'
    }
    if ([string]$actualM1.sidecar.sha256 -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) {
        throw 'Windows PowerShell original M1-M6 sidecar digest differs from the pin.'
    }
    if ([string]$referenceSidecar.result -cne 'PASS' -or
        [int]$referenceSidecar.listed_members -ne 125 -or
        [int]$referenceSidecar.archive_regular_members_excluding_sidecar -ne 125 -or
        [int]$referenceSidecar.malformed_rows -ne 0 -or
        [int]$referenceSidecar.duplicate_rows -ne 0 -or
        [int]$referenceSidecar.missing_members -ne 0 -or
        [int]$referenceSidecar.unlisted_members -ne 0 -or
        [int]$referenceSidecar.hash_mismatches -ne 0) {
        throw 'Supplementary original sidecar evidence does not satisfy the pinned 125/125 zero-defect record.'
    }
    Assert-H4ComparisonMatchesReference -Actual $actualComparison -Reference $referenceComparison

    $sidecarRun = [ordered]@{
        schemaVersion = 1
        archive_sha256 = [string]$actualM1.sourceArchive.sha256
        archive_bytes = [long]$actualM1.sourceArchive.byteLength
        sidecar_path = [string]$actualM1.sidecar.entryPath
        sidecar_sha256 = [string]$actualM1.sidecar.sha256
        sidecar_bytes = [long]$manifest.inputs.m1_m6.embedded_sidecar.size_bytes
        listed_members = [int]$actualM1.sidecar.entries
        archive_regular_members_excluding_sidecar = 125
        malformed_rows = 0
        duplicate_rows = 0
        missing_members = 0
        unlisted_members = 0
        hash_mismatches = 0
        result = 'PASS'
        verification_method = 'Sharnou Windows PowerShell 5.1 archive auditor; fail-closed sidecar parser'
    }
    $sidecarRunPath = Join-Path $outputFull 'Windows-M1-M6-sidecar-verification.v1.json'
    [IO.File]::WriteAllText($sidecarRunPath,(ConvertTo-Json -InputObject $sidecarRun -Depth 8),([Text.UTF8Encoding]::new($false)))

    $toolHashes = [ordered]@{
        archive_audit_module = Get-H4Sha256 -Path $module
        real_archive_runner = Get-H4Sha256 -Path $runner
        evidence_intake_runner = Get-H4Sha256 -Path $PSCommandPath
    }
    $outputs = [ordered]@{}
    foreach ($path in @($auditM1Path,$auditR25Path,$auditComparisonPath,$sidecarRunPath,$stdoutPath,$stderrPath)) {
        $outputs[[IO.Path]::GetFileName($path)] = Get-H4Sha256 -Path $path
    }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $runManifest = [ordered]@{
        schema_version = 1
        milestone = 'H.4.0-E.2'
        disposition = 'WINDOWS_REAL_ARCHIVE_AUDIT_PASS'
        repository = 'Sharnou/Sharnou-Compiler'
        branch = $env:GITHUB_REF_NAME
        commit = $env:GITHUB_SHA
        workflow_run_id = $env:GITHUB_RUN_ID
        workflow_attempt = $env:GITHUB_RUN_ATTEMPT
        runner_name = $env:RUNNER_NAME
        windows = [ordered]@{ caption=$os.Caption; version=$os.Version; build=$os.BuildNumber; process_bits=64 }
        powershell = $PSVersionTable.PSVersion.ToString()
        evidence_package = [ordered]@{
            filename = [IO.Path]::GetFileName($packagePath)
            source_url = $packageUri.AbsoluteUri
            source_host = $packageUri.DnsSafeHost.ToLowerInvariant()
            final_download_host = $requestUri.DnsSafeHost.ToLowerInvariant()
            download_redirects = [int]$redirectCount
            source_media_type = $observedMediaType
            bytes = [long]$package.size_bytes
            sha256 = $observedPackageHash
        }
        inputs = [ordered]@{
            m1_m6_sha256 = [string]$manifest.inputs.m1_m6.sha256
            r25_r4_sha256 = ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()
            m1_m6_sidecar_sha256 = [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256
        }
        results = [ordered]@{
            m1_m6_files = $m1Count
            r25_r4_files = $r25Count
            sidecar_verified = 125
            classification = [string]$actualComparison.classification
            identical_common_files = [int]$actualComparison.counts.identicalFiles
            changed_common_paths = [int]$actualComparison.counts.changedCommonPaths
            m1_m6_only_paths = [int]$actualComparison.counts.leftOnlyPaths
            r25_r4_only_paths = [int]$actualComparison.counts.rightOnlyPaths
        }
        exit_codes = [ordered]@{ archive_auditor = $runnerExitCode; evidence_intake = 0 }
        tool_sha256 = $toolHashes
        outputs_sha256 = $outputs
        archive_members_executed = $false
    }
    $runManifestPath = Join-Path $outputFull 'windows-real-archive-run-manifest.v1.json'
    [IO.File]::WriteAllText($runManifestPath,(ConvertTo-Json -InputObject $runManifest -Depth 12),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4.0-E.2 WINDOWS REAL-ARCHIVE AUDIT: PASS'
    Write-Host 'M1-M6 inventory: 126/126; original sidecar: 125/125.'
    Write-Host 'R25-R4 inventory: 611/611.'
    Write-Host 'Complete path/content comparison: 126 common; 111 identical; 15 changed; 0 M1-M6-only; 485 R25-R4-only.'
    Write-Host ('Evidence reports: '+$outputFull)
}
catch {
    $failureMessage = $_.Exception.Message
    if ($null -ne $outputFull -and (Test-Path -LiteralPath $outputFull -PathType Container)) {
        try {
            $failureReport = [ordered]@{
                schema_version = 1
                milestone = 'H.4.0-E.2'
                disposition = 'WINDOWS_REAL_ARCHIVE_AUDIT_FAILED'
                repository = 'Sharnou/Sharnou-Compiler'
                branch = $env:GITHUB_REF_NAME
                commit = $env:GITHUB_SHA
                workflow_run_id = $env:GITHUB_RUN_ID
                failure_phase = $failurePhase
                error_message = $failureMessage
                observed_media_type = $observedMediaType
                package_body_download_completed = [bool]$downloadComplete
                package_sha256_verified = [bool]$packageHashVerified
                outer_package_zip_opened = [bool]$outerPackageOpened
                windows_archive_audit_started = [bool]$archiveAuditStarted
                archive_members_executed = $false
                signed_redirect_url_persisted = $false
            }
            $failurePath = Join-Path $outputFull 'H4-E2-failure-report.v1.json'
            [IO.File]::WriteAllText($failurePath,(ConvertTo-Json -InputObject $failureReport -Depth 8),([Text.UTF8Encoding]::new($false)))
        }
        catch {
            Write-Warning ('Could not persist E.2 failure report: '+$_.Exception.Message)
        }
    }
    Write-Error ('H.4.0-E.2 failed closed: '+$failureMessage)
    throw
}
) {
                    $observedMediaType = '(invalid-media-type-token)'
                }
                $network = $response.GetResponseStream()
                $file = [IO.File]::Open($packagePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try {
                    $buffer = New-Object byte[] 65536
                    [long]$received = 0
                    while (($read = $network.Read($buffer,0,$buffer.Length)) -gt 0) {
                        $received += $read
                        if ($received -gt [long]$package.size_bytes) {
                            throw 'Evidence package exceeded its pinned byte limit while downloading.'
                        }
                        $file.Write($buffer,0,$read)
                    }
                    if ($received -ne [long]$package.size_bytes) {
                        throw 'Evidence package download ended before its pinned byte length.'
                    }
                }
                finally {
                    $file.Dispose()
                    $network.Dispose()
                }
                break
            }
            finally {
                if ($null -ne $response) { $response.Dispose() }
            }
        }
    }
    finally {
        [Net.ServicePointManager]::SecurityProtocol = $oldProtocol
        [Net.ServicePointManager]::CheckCertificateRevocationList = $oldRevocation
    }

    $observedPackageHash = Get-H4Sha256 -Path $packagePath
    if ($observedPackageHash -cne [string]$package.sha256) { throw 'Evidence package SHA-256 mismatch; package was not opened.' }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($packagePath)
    $expectedNames = @(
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
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [long]$expandedTotal = 0
    try {
        if ($zip.Entries.Count -ne $expectedNames.Count) { throw 'Evidence package file count differs from the exact ten-file package contract.' }
        foreach ($entry in $zip.Entries) {
            $name = [string]$entry.FullName
            Assert-H4SafePackagePath -Name $name
            if (-not $seen.Add($name)) { throw ('Evidence package has a duplicate or case-folded member: '+$name) }
            if ($expectedNames -cnotcontains $name) { throw ('Evidence package has an unexpected member: '+$name) }
            if ([long]$entry.Length -gt 600000) { throw ('Evidence package member exceeds 600,000 expanded bytes: '+$name) }
            $expandedTotal += [long]$entry.Length
            if ($expandedTotal -gt 3000000) { throw 'Evidence package aggregate expanded size exceeds 3,000,000 bytes.' }
            if ($entry.CompressedLength -gt 0 -and $entry.Length -gt ($entry.CompressedLength * 1000L)) {
                throw ('Evidence package member compression ratio exceeds its bound: '+$name)
            }
        }
        foreach ($name in $expectedNames) {
            if (-not $seen.Contains($name)) { throw ('Evidence package is missing required member: '+$name) }
        }
        foreach ($entry in $zip.Entries) {
            Copy-H4ZipEntry -Entry $entry -DestinationRoot $extractRoot -MaximumBytes 600000 | Out-Null
        }
    }
    finally { $zip.Dispose() }

    $innerManifestPath = Join-Path $extractRoot 'evidence-manifest.json'
    $innerManifest = Get-Content -LiteralPath $innerManifestPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $innerM1 = @($innerManifest.inputs | Where-Object { $_.path -eq 'Archives/Sharnou-Compiler-Milestone6-D3D11-Release.zip' })
    $innerR25 = @($innerManifest.inputs | Where-Object { $_.path -eq 'Archives/Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip' })
    if ($innerM1.Count -ne 1 -or $innerR25.Count -ne 1) { throw 'Evidence package inner manifest input set is incomplete or ambiguous.' }
    if ([long]$innerM1[0].bytes -ne 95939 -or [string]$innerM1[0].sha256 -cne [string]$manifest.inputs.m1_m6.sha256) {
        throw 'Evidence package inner M1-M6 identity differs from the approved outer manifest.'
    }
    if ([string]$innerManifest.m1_m6_internal_sidecar.archive_entry -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.path -or
        [string]$innerManifest.m1_m6_internal_sidecar.package_path -cne 'Archives/M1-M6-original-SHA256SUMS.txt' -or
        [long]$innerManifest.m1_m6_internal_sidecar.bytes -ne [long]$manifest.inputs.m1_m6.embedded_sidecar.size_bytes -or
        [string]$innerManifest.m1_m6_internal_sidecar.sha256 -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) {
        throw 'Evidence package inner original-sidecar identity differs from the pinned manifest.'
    }
    if ([long]$innerR25[0].bytes -ne 1526590 -or [string]$innerR25[0].sha256 -cne ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()) {
        throw 'Evidence package inner R25-R4 identity differs from the approved outer manifest.'
    }

    $m1Path = Join-Path $extractRoot 'Archives\Sharnou-Compiler-Milestone6-D3D11-Release.zip'
    $r25Path = Join-Path $extractRoot 'Archives\Sharnou-Milestone7D2-R25-R4-ManifestCount-Fix-Reissued.zip'
    $sidecarPath = Join-Path $extractRoot 'Archives\M1-M6-original-SHA256SUMS.txt'
    if ((Get-H4Sha256 -Path $m1Path) -cne [string]$manifest.inputs.m1_m6.sha256) { throw 'Extracted M1-M6 archive does not match its pinned digest.' }
    if ((Get-H4Sha256 -Path $r25Path) -cne ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()) { throw 'Extracted R25-R4 archive does not match its pinned digest.' }
    if ((Get-H4Sha256 -Path $sidecarPath) -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) { throw 'Extracted original sidecar does not match its pinned digest.' }

    $m1Zip = [IO.Compression.ZipFile]::OpenRead($m1Path)
    try {
        $embedded = $m1Zip.GetEntry([string]$manifest.inputs.m1_m6.embedded_sidecar.path)
        if ($null -eq $embedded) { throw 'Original M1-M6 embedded sidecar path is missing.' }
        $embeddedStream = $embedded.Open()
        $embeddedMemory = New-Object IO.MemoryStream
        try {
            $embeddedStream.CopyTo($embeddedMemory)
            $embeddedBytes = $embeddedMemory.ToArray()
        }
        finally { $embeddedMemory.Dispose(); $embeddedStream.Dispose() }
        $looseBytes = [IO.File]::ReadAllBytes($sidecarPath)
        if ($embeddedBytes.Length -ne $looseBytes.Length -or
            (Get-H4ByteSha256 -Bytes $embeddedBytes) -cne (Get-H4ByteSha256 -Bytes $looseBytes)) {
            throw 'Loose original sidecar bytes are not identical to the embedded archive sidecar.'
        }
    }
    finally { $m1Zip.Dispose() }

    $auditOutput = Join-Path $outputFull 'Windows-Archive-Audit'
    $runner = Join-Path $repoRoot 'Tools\BaselineProvenance\Run-H4BaselineProvenance.ps1'
    $module = Join-Path $repoRoot 'Tools\BaselineProvenance\SharnouBaselineArchiveAudit.psm1'
    if (-not (Test-Path -LiteralPath $runner -PathType Leaf) -or -not (Test-Path -LiteralPath $module -PathType Leaf)) {
        throw 'Repository archive auditor or real-archive runner is missing.'
    }
    $stdoutPath = Join-Path $outputFull 'archive-auditor.stdout.txt'
    $stderrPath = Join-Path $outputFull 'archive-auditor.stderr.txt'
    $powershellExe = Join-Path $PSHOME 'powershell.exe'
    $argumentLine = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ' +
        (Quote-H4ProcessArgument -Value $runner) +
        ' -M1M6ArchivePath ' + (Quote-H4ProcessArgument -Value $m1Path) +
        ' -R25R4ArchivePath ' + (Quote-H4ProcessArgument -Value $r25Path) +
        ' -OutputDirectory ' + (Quote-H4ProcessArgument -Value $auditOutput)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $process.StartInfo.FileName = $powershellExe
    $process.StartInfo.Arguments = $argumentLine
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    if (-not $process.Start()) { throw 'Could not start the separate Windows PowerShell archive-auditor process.' }
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()
    $runnerExitCode = [int]$process.ExitCode
    $process.Dispose()
    [IO.File]::WriteAllText($stdoutPath,$stdout,([Text.UTF8Encoding]::new($false)))
    [IO.File]::WriteAllText($stderrPath,$stderr,([Text.UTF8Encoding]::new($false)))
    if ($runnerExitCode -ne 0) { throw ('Windows archive auditor returned exit code '+$runnerExitCode+'.') }

    $auditM1Path = Join-Path $auditOutput 'M1-M6-inventory.v1.json'
    $auditR25Path = Join-Path $auditOutput 'R25-R4-inventory.v1.json'
    $auditComparisonPath = Join-Path $auditOutput 'M1-M6-vs-R25-R4-comparison.v1.json'
    $refM1Path = Join-Path $extractRoot 'Reports\M1-M6-inventory.v1.json'
    $refR25Path = Join-Path $extractRoot 'Reports\R25-R4-inventory.v1.json'
    $refSidecarPath = Join-Path $extractRoot 'Reports\M1-M6-sidecar-verification.v1.json'
    $refComparisonPath = Join-Path $extractRoot 'Reports\M1-M6-vs-R25-R4-comparison.v1.json'
    $actualM1 = Get-Content -LiteralPath $auditM1Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $actualR25 = Get-Content -LiteralPath $auditR25Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $actualComparison = Get-Content -LiteralPath $auditComparisonPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceM1 = Get-Content -LiteralPath $refM1Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceR25 = Get-Content -LiteralPath $refR25Path -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceSidecar = Get-Content -LiteralPath $refSidecarPath -Raw | ConvertFrom-Json -ErrorAction Stop
    $referenceComparison = Get-Content -LiteralPath $refComparisonPath -Raw | ConvertFrom-Json -ErrorAction Stop

    $m1Count = Assert-H4InventoryMatchesReference -Actual $actualM1 -Reference $referenceM1 -Label 'M1-M6' -ExpectedFiles 126 -ExpectedRootPrefix 'Sharnou-Compiler-Milestone6/'
    $r25Count = Assert-H4InventoryMatchesReference -Actual $actualR25 -Reference $referenceR25 -Label 'R25-R4' -ExpectedFiles 611 -ExpectedRootPrefix ''
    if ($actualM1.sidecar.verified -ne $true -or [int]$actualM1.sidecar.entries -ne 125) {
        throw 'Windows PowerShell original M1-M6 sidecar verification is not exactly 125/125.'
    }
    if ([string]$actualM1.sidecar.sha256 -cne [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256) {
        throw 'Windows PowerShell original M1-M6 sidecar digest differs from the pin.'
    }
    if ([string]$referenceSidecar.result -cne 'PASS' -or
        [int]$referenceSidecar.listed_members -ne 125 -or
        [int]$referenceSidecar.archive_regular_members_excluding_sidecar -ne 125 -or
        [int]$referenceSidecar.malformed_rows -ne 0 -or
        [int]$referenceSidecar.duplicate_rows -ne 0 -or
        [int]$referenceSidecar.missing_members -ne 0 -or
        [int]$referenceSidecar.unlisted_members -ne 0 -or
        [int]$referenceSidecar.hash_mismatches -ne 0) {
        throw 'Supplementary original sidecar evidence does not satisfy the pinned 125/125 zero-defect record.'
    }
    Assert-H4ComparisonMatchesReference -Actual $actualComparison -Reference $referenceComparison

    $sidecarRun = [ordered]@{
        schemaVersion = 1
        archive_sha256 = [string]$actualM1.sourceArchive.sha256
        archive_bytes = [long]$actualM1.sourceArchive.byteLength
        sidecar_path = [string]$actualM1.sidecar.entryPath
        sidecar_sha256 = [string]$actualM1.sidecar.sha256
        sidecar_bytes = [long]$manifest.inputs.m1_m6.embedded_sidecar.size_bytes
        listed_members = [int]$actualM1.sidecar.entries
        archive_regular_members_excluding_sidecar = 125
        malformed_rows = 0
        duplicate_rows = 0
        missing_members = 0
        unlisted_members = 0
        hash_mismatches = 0
        result = 'PASS'
        verification_method = 'Sharnou Windows PowerShell 5.1 archive auditor; fail-closed sidecar parser'
    }
    $sidecarRunPath = Join-Path $outputFull 'Windows-M1-M6-sidecar-verification.v1.json'
    [IO.File]::WriteAllText($sidecarRunPath,(ConvertTo-Json -InputObject $sidecarRun -Depth 8),([Text.UTF8Encoding]::new($false)))

    $toolHashes = [ordered]@{
        archive_audit_module = Get-H4Sha256 -Path $module
        real_archive_runner = Get-H4Sha256 -Path $runner
        evidence_intake_runner = Get-H4Sha256 -Path $PSCommandPath
    }
    $outputs = [ordered]@{}
    foreach ($path in @($auditM1Path,$auditR25Path,$auditComparisonPath,$sidecarRunPath,$stdoutPath,$stderrPath)) {
        $outputs[[IO.Path]::GetFileName($path)] = Get-H4Sha256 -Path $path
    }
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $runManifest = [ordered]@{
        schema_version = 1
        milestone = 'H.4.0-E.2'
        disposition = 'WINDOWS_REAL_ARCHIVE_AUDIT_PASS'
        repository = 'Sharnou/Sharnou-Compiler'
        branch = $env:GITHUB_REF_NAME
        commit = $env:GITHUB_SHA
        workflow_run_id = $env:GITHUB_RUN_ID
        workflow_attempt = $env:GITHUB_RUN_ATTEMPT
        runner_name = $env:RUNNER_NAME
        windows = [ordered]@{ caption=$os.Caption; version=$os.Version; build=$os.BuildNumber; process_bits=64 }
        powershell = $PSVersionTable.PSVersion.ToString()
        evidence_package = [ordered]@{
            filename = [IO.Path]::GetFileName($packagePath)
            source_url = $packageUri.AbsoluteUri
            source_host = $packageUri.DnsSafeHost.ToLowerInvariant()
            bytes = [long]$package.size_bytes
            sha256 = $observedPackageHash
        }
        inputs = [ordered]@{
            m1_m6_sha256 = [string]$manifest.inputs.m1_m6.sha256
            r25_r4_sha256 = ([string]$manifest.inputs.r25_r4.sha256).ToLowerInvariant()
            m1_m6_sidecar_sha256 = [string]$manifest.inputs.m1_m6.embedded_sidecar.sha256
        }
        results = [ordered]@{
            m1_m6_files = $m1Count
            r25_r4_files = $r25Count
            sidecar_verified = 125
            classification = [string]$actualComparison.classification
            identical_common_files = [int]$actualComparison.counts.identicalFiles
            changed_common_paths = [int]$actualComparison.counts.changedCommonPaths
            m1_m6_only_paths = [int]$actualComparison.counts.leftOnlyPaths
            r25_r4_only_paths = [int]$actualComparison.counts.rightOnlyPaths
        }
        exit_codes = [ordered]@{ archive_auditor = $runnerExitCode; evidence_intake = 0 }
        tool_sha256 = $toolHashes
        outputs_sha256 = $outputs
        archive_members_executed = $false
    }
    $runManifestPath = Join-Path $outputFull 'windows-real-archive-run-manifest.v1.json'
    [IO.File]::WriteAllText($runManifestPath,(ConvertTo-Json -InputObject $runManifest -Depth 12),([Text.UTF8Encoding]::new($false)))
    Write-Host 'H.4.0-E.2 WINDOWS REAL-ARCHIVE AUDIT: PASS'
    Write-Host 'M1-M6 inventory: 126/126; original sidecar: 125/125.'
    Write-Host 'R25-R4 inventory: 611/611.'
    Write-Host 'Complete path/content comparison: 126 common; 111 identical; 15 changed; 0 M1-M6-only; 485 R25-R4-only.'
    Write-Host ('Evidence reports: '+$outputFull)
}
catch {
    Write-Error ('H.4.0-E.2 failed closed: '+$_.Exception.Message)
    throw
}
