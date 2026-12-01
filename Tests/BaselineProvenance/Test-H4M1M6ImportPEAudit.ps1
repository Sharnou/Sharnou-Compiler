[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$modulePath = Join-Path $root 'Tools\BaselineProvenance\H4M1M6ImportPEAudit.psm1'
$runnerPath = Join-Path $root 'Tools\BaselineProvenance\Invoke-H4M1M6ImportLayoutRootCauseAudit.ps1'
$script:passed = 0
function Assert-E33Audit {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
}
foreach ($path in @($modulePath,$runnerPath,$PSCommandPath)) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors) | Out-Null
    Assert-E33Audit ($errors.Count -eq 0) ('Windows PowerShell 5.1 parser error in '+(Split-Path -Leaf $path)+': '+(@($errors | ForEach-Object Message) -join '; '))
}
Import-Module -Name $modulePath -Force -ErrorAction Stop
$map = Get-H4M1M6Fix1CallsiteMap
Assert-E33Audit ($map.count -eq 25) 'Independent E3.3 mapping must contain exactly 25 import-slot entries.'
Assert-E33Audit ($map.slots_by_new_offset.Count -eq 25) 'New-slot map must be unique.'
Assert-E33Audit ($map.slots_by_legacy_offset.Count -eq 25) 'Legacy-slot map must be unique.'
foreach ($helper in @('Read-E33U16','Read-E33U32','Get-E33PeHeader')) {
    Assert-E33Audit ($null -ne (Get-Command -Name $helper -ErrorAction SilentlyContinue)) ('Required PE parser helper is not exported: '+$helper)
}
$expectedNew = @(0xB8,0xC0,0xC8,0xD8,0xE8,0xF0,0xF8,0x100,0x108,0x110,0x118,0x120,0x128,0x138,0x140,0x148,0x150,0x158,0x160,0x168,0x178,0x188,0x198,0x1A0,0x1B0)
$actualNew = @($map.slots_by_new_offset.Values | ForEach-Object { [int]$_.new_iat_offset } | Sort-Object)
Assert-E33Audit (($actualNew -join ',') -eq (@($expectedNew | Sort-Object) -join ',')) 'New IAT slot mapping offsets differ from the independently enumerated 25-slot contract.'
$expectedLegacy = @(0x70,0x78,0x80,0x90,0xA0,0xA8,0xB0,0xB8,0xC0,0xC8,0xD0,0xD8,0xE0,0xF0,0xF8,0x100,0x108,0x110,0x118,0x120,0x130,0x140,0x150,0x158,0x168)
$actualLegacy = @($map.slots_by_legacy_offset.Values | ForEach-Object { [int]$_.legacy_iat_offset } | Sort-Object)
Assert-E33Audit (($actualLegacy -join ',') -eq (@($expectedLegacy | Sort-Object) -join ',')) 'Legacy IAT slot mapping offsets differ from the original archived compiler layout.'
$names = @($map.slots_by_new_offset.Values | ForEach-Object { $_.dll+'!'+$_.api })
Assert-E33Audit ($names -contains 'KERNEL32.dll!GetStdHandle') 'KERNEL32.GetStdHandle mapping is missing.'
Assert-E33Audit ($names -contains 'USER32.dll!wsprintfA') 'USER32.wsprintfA mapping is missing.'
Assert-E33Audit ($names -contains 'D3D11.dll!D3D11CreateDeviceAndSwapChain') 'D3D11 import mapping is missing.'
Assert-E33Audit ($names -contains 'DXGI.dll!CreateDXGIFactory') 'DXGI import mapping is missing.'
Assert-E33Audit ($names -contains 'USER32.dll!IsWindow') 'Final USER32 import mapping is missing.'
$moduleText = Get-Content -LiteralPath $modulePath -Raw
Assert-E33Audit ($moduleText.Contains('Get-E33OriginalRootCauseAudit')) 'Independent original-layout parser is missing.'
Assert-E33Audit ($moduleText.Contains('Get-E33CandidateImportAudit')) 'Independent candidate import parser is missing.'
Assert-E33Audit ($moduleText.Contains('Get-E33DirectIatCallsiteAudit')) 'Independent call-site audit is missing.'
Assert-E33Audit ($moduleText.Contains('storage ranges overlap')) 'Independent parser must fail closed on import-storage overlap.'
Assert-E33Audit ($moduleText.Contains('complete 20-byte all-zero descriptor terminator')) 'Parser must verify the entire descriptor terminator.'
Assert-E33Audit ($moduleText.Contains('Missing null thunk terminator')) 'Parser must verify each lookup and IAT thunk terminator.'
Assert-E33Audit ($moduleText.Contains('lookupValue -ne $iatValue')) 'Parser must verify lookup/IAT identity before loader binding.'
Assert-E33Audit ($moduleText.Contains('resolved_target_rva')) 'Call-site report must record resolved IAT target RVAs.'
$runnerText = Get-Content -LiteralPath $runnerPath -Raw
Assert-E33Audit ($runnerText.Contains('3fc07abc876686820569a30b078a57dc34638a505a9df8f2232114ad07cd9d13')) 'Runner must pin the exact Fix1 candidate compiler hash.'
Assert-E33Audit ($runnerText.Contains('0b6bf15445a5dfd8cbf93450af7fd2f5fd6239d4ed082ab18b09878a94b8b164')) 'Runner must pin the immutable original archive hash.'
Assert-E33Audit ($runnerText.Contains('promotion_authorized=$false')) 'Runner must never automatically authorize promotion.'
Assert-E33Audit ($runnerText.Contains('devagent_readiness=''BLOCKED''')) 'Runner must preserve the DevAgent readiness block.'
Write-Host ('H.4.0-E.3.3 independent PE audit preflight: {0} assertions passed.' -f $script:passed)
