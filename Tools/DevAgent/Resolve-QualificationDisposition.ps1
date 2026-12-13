[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string] $InputPath,
    [string] $OutputPath = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'QualificationDisposition.psm1') -Force
try {
    $record = Read-SharnouQualificationJson -Path $InputPath -MaximumBytes 4194304
    $result = Resolve-SharnouQualificationDisposition -QualificationRecord $record
    $json = ConvertTo-SharnouCanonicalJson $result
    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        [Console]::Out.Write($json)
    } else {
        $fullOutputPath = [System.IO.Path]::GetFullPath($OutputPath)
        $parentPath = [System.IO.Path]::GetDirectoryName($fullOutputPath)
        if (-not (Test-Path -LiteralPath $parentPath -PathType Container)) {
            throw 'Output directory does not exist; the CLI does not create directories.'
        }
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
    [Console]::Error.WriteLine(("Qualification disposition input rejected: {0}" -f $_.Exception.Message))
    exit 2
}
