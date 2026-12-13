[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $InputPath,
    [string] $OutputPath = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QualificationDisposition.psm1') -Force
$fullOutputPath = $null
$outputPathSafeToClean = $false
try {
    if (-not [string]::IsNullOrWhiteSpace($OutputPath)) {
        $fullOutputPath = [System.IO.Path]::GetFullPath($OutputPath)
        $inputFullPath = [System.IO.Path]::GetFullPath($InputPath)
        if ($fullOutputPath.Equals($inputFullPath,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'InputPath and OutputPath must identify different files.' }
        $parentPath = [System.IO.Path]::GetDirectoryName($fullOutputPath)
        if (-not (Test-Path -LiteralPath $parentPath -PathType Container)) { throw 'Output directory does not exist; the CLI does not create directories.' }
        if ((Test-Path -LiteralPath $fullOutputPath) -and (-not (Test-Path -LiteralPath $fullOutputPath -PathType Leaf))) { throw 'OutputPath must identify a file, not a directory.' }
        $outputPathSafeToClean = $true
        if (Test-Path -LiteralPath $fullOutputPath) {
            Remove-Item -LiteralPath $fullOutputPath -Force -ErrorAction Stop
        }
    }
    $record = Read-SharnouQualificationJson -Path $InputPath -MaximumBytes 4194304
    $result = Resolve-SharnouQualificationDisposition -QualificationRecord $record
    $json = ConvertTo-SharnouCanonicalJson $result
    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        [Console]::Out.Write($json)
    } else {
        $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
        [System.IO.File]::WriteAllText($fullOutputPath, $json, $utf8)
        Write-Host 'Qualification disposition report written.'
    }
    if ($result.disposition -ceq 'REVISE') { exit 10 }
    if ($result.disposition -ceq 'DEFER') { exit 11 }
    if ($result.disposition -ceq 'EXCLUDE') { exit 12 }
    if ($result.disposition -ceq 'ACCEPT') { exit 0 }
    throw 'Decision engine produced an unsupported disposition.'
} catch {
    if ($outputPathSafeToClean -and $null -ne $fullOutputPath -and (Test-Path -LiteralPath $fullOutputPath -PathType Leaf)) {
        try {
            Remove-Item -LiteralPath $fullOutputPath -Force -ErrorAction Stop
        } catch {
            [Console]::Error.WriteLine(("WARNING: could not remove the prior/partial output report; discard that path. Cleanup error: {0}" -f $_.Exception.Message))
        }
    }
    [Console]::Error.WriteLine(("Qualification disposition input rejected: {0}" -f $_.Exception.Message))
    exit 2
}
