[CmdletBinding()]
param()
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$modulePath = Join-Path $root 'Tools\BaselineProvenance\H4M1M6ImportFix1.psm1'
Import-Module -Name $modulePath -Force -ErrorAction Stop

$script:passed = 0
function Assert-Fix1 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) { throw $Message }
    $script:passed++
}
function Assert-Fix1Throws {
    param([scriptblock]$Action,[string]$Message)
    $didThrow = $false
    try { & $Action } catch { $didThrow = $true }
    Assert-Fix1 $didThrow $Message
}
function Get-TestSha256 {
    param([string]$Text)
    $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

$legacy = @(0x70,0x90,0xA0,0xF0,0x130,0x140,0x150,0x168)
$counts = @(3,1,9,7,1,1,2,1)
$layout = Get-H4M1M6ImportFix1Layout -LegacyIatOffsets $legacy -ApiCounts $counts
Assert-Fix1 ($layout.descriptor_count -eq 8) 'Fix1 descriptor count must remain eight.'
Assert-Fix1 ($layout.descriptor_bytes -eq 0xB4) 'Fix1 descriptor directory must reserve eight descriptors plus its 20-byte terminator.'
Assert-Fix1 ($layout.descriptor_terminator_offset -eq 0xA0) 'Fix1 descriptor terminator must begin immediately after descriptor eight.'
Assert-Fix1 ($layout.iat_directory_offset -eq 0xB8) 'Fix1 IAT directory must start at the next eight-byte boundary after the descriptor terminator.'
Assert-Fix1 ($layout.iat_directory_size -eq 0x108) 'Fix1 IAT directory size must cover all eight thunk arrays including null entries.'
Assert-Fix1 ($layout.iat_directory_end -eq 0x1C0) 'Fix1 IAT allocation end must be deterministic.'
$expectedStarts = @(0xB8,0xD8,0xE8,0x138,0x178,0x188,0x198,0x1B0)
Assert-Fix1 ($layout.sets.Count -eq 8) 'Fix1 must allocate eight independent IAT arrays.'
for ($i = 0; $i -lt 8; $i++) {
    Assert-Fix1 ($layout.sets[$i].iat_offset -eq $expectedStarts[$i]) ('Unexpected generated IAT base for set '+$i+'.')
    Assert-Fix1 ($layout.sets[$i].allocation_bytes -eq (($counts[$i] + 1) * 8)) ('IAT allocation must include its explicit null thunk for set '+$i+'.')
}
Assert-Fix1 ($layout.legacy_to_new_offset_map.Count -eq 25) 'Every imported API must have exactly one legacy-to-new IAT fixup mapping.'
foreach ($set in $layout.sets) {
    for ($i = 0; $i -lt $set.api_count; $i++) {
        $old = $set.legacy_iat_offset + ($i * 8)
        $new = $set.iat_offset + ($i * 8)
        Assert-Fix1 ($layout.legacy_to_new_offset_map[$old] -eq $new) ('Legacy IAT slot mapping mismatch at '+$old+'.')
    }
}
Assert-Fix1 ($layout.iat_directory_offset -ge $layout.descriptor_bytes) 'IAT directory must not overlap the import descriptors or terminator.'
Assert-Fix1 (($layout.iat_directory_offset + $layout.iat_directory_size) -le 0x250) 'IAT directory must not overlap the DLL-name region.'

Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x70,0x70) -ApiCounts @(1,1) -DescriptorCount 2 } 'Duplicate legacy IAT bases must fail closed.'
Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x71) -ApiCounts @(1) -DescriptorCount 1 } 'Unaligned legacy IAT bases must fail closed.'
Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x38) -ApiCounts @(2) -DescriptorCount 1 -IdataCapacity 0x40 } 'Legacy IAT source slot ranges must remain inside .idata.'
Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x70) -ApiCounts @(0) -DescriptorCount 1 } 'Empty IAT groups must fail closed.'
Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x70) -ApiCounts @(2) -DescriptorCount 1 -IdataCapacity 0x38 } 'An IAT allocation outside .idata must fail closed.'
Assert-Fix1Throws { Get-H4M1M6ImportFix1Layout -LegacyIatOffsets @(0x70) -ApiCounts @(1) -DescriptorCount 2 } 'Descriptor/import-set cardinality mismatch must fail closed.'

$fixture = @'
# minimal source-shaped fixture for exact Fix1 transformation tests
$importSets = @(
    [pscustomobject]@{ Descriptor = 0x00; Lookup = 0x500; Iat = 0x70; Dll = 'KERNEL32.dll'; Names = @('GetStdHandle', 'WriteFile', 'ExitProcess') },
    [pscustomobject]@{ Descriptor = 0x14; Lookup = 0x520; Iat = 0x90; Dll = 'USER32.dll'; Names = @('wsprintfA') },
    [pscustomobject]@{ Descriptor = 0x28; Lookup = 0x530; Iat = 0xA0; Dll = 'KERNEL32.dll'; Names = @('CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex') },
    [pscustomobject]@{ Descriptor = 0x3C; Lookup = 0x580; Iat = 0xF0; Dll = 'USER32.dll'; Names = @('CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow') },
    [pscustomobject]@{ Descriptor = 0x50; Lookup = 0x5C0; Iat = 0x130; Dll = 'D3D11.dll'; Names = @('D3D11CreateDeviceAndSwapChain') },
    [pscustomobject]@{ Descriptor = 0x64; Lookup = 0x5D0; Iat = 0x140; Dll = 'DXGI.dll'; Names = @('CreateDXGIFactory') },
    [pscustomobject]@{ Descriptor = 0x78; Lookup = 0x5E0; Iat = 0x150; Dll = 'KERNEL32.dll'; Names = @('QueryPerformanceCounter', 'QueryPerformanceFrequency') },
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') }
)
# Patch RIP-relative data references, IAT calls, conditional branches, and internal rel32 calls.
foreach ($fixup in $script:CodeFixups) {
    if ($fixup.Kind -eq 'Data') { $targetRva = [long]$dataRva + [long]$fixup.Target.Offset }
    elseif ($fixup.Kind -eq 'Iat') { $targetRva = [long]$idataRva + [long]$fixup.TargetOffset }
}
Set-U32 -Buffer $image -Offset ($opt + 120) -Value $idataRva; Set-U32 -Buffer $image -Offset ($opt + 124) -Value 0xB4
Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x108
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80
}
'@

$fixtureHash = Get-TestSha256 -Text $fixture
$transformed = Convert-H4M1M6ImportFix1Source -SourceText $fixture -ExpectedOriginalSha256 $fixtureHash
Assert-Fix1 ($transformed.original_sha256 -eq $fixtureHash) 'Fix1 transformation must bind the original source hash.'
Assert-Fix1 ($transformed.patched_sha256 -ne $fixtureHash) 'Fix1 transformation must emit a distinct candidate source hash.'
Assert-Fix1 ($transformed.descriptor_directory_bytes -eq 0xB4) 'Transformed source report must state the complete descriptor directory size.'
Assert-Fix1 ($transformed.iat_directory_offset -eq 0xB8) 'Transformed source report must state the computed IAT directory start.'
Assert-Fix1 ($transformed.iat_directory_bytes -eq 0x108) 'Transformed source report must state the complete IAT directory extent.'
Assert-Fix1 ($transformed.source.Contains('LegacyIat = 0x70; Iat = 0;')) 'Legacy import slots must be preserved only as explicit call-site remap keys.'
Assert-Fix1 ($transformed.source.Contains('$script:IatOffsetRemap[$legacySlot] = $newSlot')) 'A single generated import map must rebase IAT call fixups.'
Assert-Fix1 ($transformed.source.Contains('$targetRva = [long]$idataRva + [long]$script:IatOffsetRemap[$legacyOffset]')) 'Every IAT code fixup must lower through the generated import map.'
Assert-Fix1 ($transformed.source.Contains('($opt + 124) -Value ([UInt32]$descriptorDirectorySize)')) 'Import data-directory size must derive from descriptor count and terminator.'
Assert-Fix1 ($transformed.source.Contains('($opt + 208) -Value ([UInt32]([long]$idataRva + [long]$iatDirectoryOffset))')) 'IAT data-directory RVA must derive from the allocator.'
Assert-Fix1 ($transformed.source.Contains('$script:StdLibIatOffsets[$apiName] = [UInt32]([int]$set.Iat + ($apiIndex * 8))')) 'Standard-library imports must consume the same generated IAT map.'
Assert-Fix1 ($transformed.source.Contains('Import descriptor array is missing its complete all-zero null terminator.')) 'Transformed compiler must check all twenty zero terminator bytes.'
Assert-Fix1 ($transformed.source.Contains('Import storage ranges overlap:')) 'Transformed compiler must reject pairwise import-storage overlap.'
Assert-Fix1 ($transformed.source.Contains('Import address table is missing its zero terminator.')) 'Transformed compiler must check each IAT null thunk.'
Assert-Fix1 (-not $transformed.source.Contains('Iat = 0x70; Dll =')) 'The old fixed IAT allocation must not survive in the transformed import declarations.'
Assert-Fix1 ($transformed.source.IndexOf('$importSets = @(') -lt $transformed.source.IndexOf('# Patch RIP-relative')) 'The canonical import map must be allocated before IAT fixups execute.'

Assert-Fix1Throws { Convert-H4M1M6ImportFix1Source -SourceText $fixture -ExpectedOriginalSha256 ('0'*64) } 'Fix1 must reject an unpinned source hash.'
$drifted = $fixture.Replace('Descriptor = 0x28; Lookup = 0x530; Iat = 0xA0','Descriptor = 0x28; Lookup = 0x530; Iat = 0xA8')
$driftedHash = Get-TestSha256 -Text $drifted
Assert-Fix1Throws { Convert-H4M1M6ImportFix1Source -SourceText $drifted -ExpectedOriginalSha256 $driftedHash } 'Unexpected archive source layout must be rejected, not heuristically patched.'

foreach ($path in @($modulePath,$PSCommandPath)) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors) | Out-Null
    Assert-Fix1 ($errors.Count -eq 0) ('Windows PowerShell 5.1 parser rejected '+(Split-Path -Leaf $path)+': '+(@($errors | ForEach-Object Message) -join '; '))
}
Write-Host ('H.4.0-E.3.2 Fix1 layout and transformation tests: {0} assertions passed.' -f $script:passed)
