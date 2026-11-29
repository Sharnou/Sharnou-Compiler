[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArchivePath,
    [Parameter(Mandatory=$true)][string]$OutputDirectory
)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
$compressedPath = Join-Path $PSScriptRoot 'Invoke-H4M1M6ImportForensics.ps1.gz'
if (-not (Test-Path -LiteralPath $compressedPath -PathType Leaf)) { throw 'E.3.1 forensic implementation payload is missing.' }
$expandedPath = Join-Path $PSScriptRoot ('.H4M1M6ImportForensics-'+[guid]::NewGuid().ToString('N')+'.ps1')
$inputStream = $null
$gzipStream = $null
$outputStream = $null
try {
    $inputStream = [IO.File]::Open($compressedPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $gzipStream = New-Object IO.Compression.GZipStream($inputStream,[IO.Compression.CompressionMode]::Decompress)
    $outputStream = [IO.File]::Open($expandedPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    $gzipStream.CopyTo($outputStream)
    $outputStream.Flush()
    $outputStream.Dispose()
    $outputStream = $null
    $gzipStream.Dispose()
    $gzipStream = $null
    $inputStream.Dispose()
    $inputStream = $null
    $expandedLength = (Get-Item -LiteralPath $expandedPath).Length
    if ($expandedLength -lt 10000 -or $expandedLength -gt 100000) { throw 'Decompressed E.3.1 implementation length is outside permitted bounds.' }
    $expandedSha256 = (Get-FileHash -LiteralPath $expandedPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($expandedSha256 -cne '8b350335a2d2dc18b6cf3b803d13b0300e18e59e89b06db1393f405999ac65e3') { throw 'Decompressed E.3.1 source SHA-256 does not match the reviewed implementation pin.' }
    & $expandedPath -ArchivePath $ArchivePath -OutputDirectory $OutputDirectory
}
finally {
    if ($null -ne $outputStream) { $outputStream.Dispose() }
    if ($null -ne $gzipStream) { $gzipStream.Dispose() }
    if ($null -ne $inputStream) { $inputStream.Dispose() }
    if (Test-Path -LiteralPath $expandedPath -PathType Leaf) { Remove-Item -LiteralPath $expandedPath -Force }
}
