# A4-C.4.1: corrected boundary fixture; 0xFFFD0 + 0x30 bytes ends at 0x100000.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$modulePath = Join-Path $root 'Tools\SharnouNativeBufferLayout.psm1'
$build = Join-Path $root 'Build\A4C4-BufferLayout'
if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) { throw "Missing module: $modulePath" }
New-Item -ItemType Directory -Path $build -Force | Out-Null
Import-Module -Name $modulePath -Force
$script:Passed = 0
$script:Negative = 0
function Assert-C4([bool]$Condition,[string]$Name) {
    if (-not $Condition) { throw "A4-C.4.1 assertion failed: $Name" }
    $script:Passed++; Write-Host "PASS: $Name"
}
function Reject-C4([scriptblock]$Action,[string]$Expected,[string]$Name) {
    $caught = $null
    try { & $Action } catch { $caught = [string]$_.Exception.Message }
    if ($null -eq $caught) { throw "A4-C.4.1 negative fixture was accepted: $Name" }
    if ($caught.IndexOf($Expected,[StringComparison]::OrdinalIgnoreCase) -lt 0) { throw "Unexpected diagnostic for '$Name': $caught" }
    $script:Negative++; $script:Passed++; Write-Host "PASS (rejected): $Name"
}
function Copy-Layout([object]$Value) { return ($Value | ConvertTo-Json -Depth 24 | ConvertFrom-Json) }

$function = 'function:7:layout_probe'; $base = 0x1200
$buffers = @(
    [pscustomobject][ordered]@{ symbol_id=21; name='bytes'; element_type='U8'; capacity_bytes=1; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_only' },
    [pscustomobject][ordered]@{ symbol_id=22; name='words'; element_type='I32'; capacity_bytes=16; descriptor_offset=0x90; owner_scope_id=2; owner_function_id=$function; access='read_write' },
    [pscustomobject][ordered]@{ symbol_id=23; name='large'; element_type='U8'; capacity_bytes=4096; descriptor_offset=0xA0; owner_scope_id=2; owner_function_id=$function; access='write_only' }
)
$layout = New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers $buffers
Assert-C4 ($layout.schema -ceq 'sharnou.native-buffer-frame-layout.v1') 'versioned frame-layout schema'
Assert-C4 ($layout.allocations.Count -eq 3) 'three requests produce three allocation records'
Assert-C4 ($layout.allocations[0].leading_guard_offset -eq 0x1200 -and $layout.allocations[0].payload_offset -eq 0x1210) 'U8 payload follows 16-byte leading guard'
Assert-C4 ($layout.allocations[0].trailing_guard_offset -eq 0x1211 -and $layout.allocations[0].storage_end_offset -eq 0x1221) 'U8 trailing guard follows exact byte capacity'
Assert-C4 ($layout.allocations[0].next_allocation_offset -eq 0x1230) 'next allocation begins at deterministic 16-byte boundary'
Assert-C4 ($layout.allocations[1].payload_offset -eq 0x1240 -and $layout.allocations[1].trailing_guard_offset -eq 0x1250) 'I32 payload and byte capacity are exact'
Assert-C4 ($layout.allocations[1].element_count -eq 4 -and $layout.allocations[1].element_width_bytes -eq 4) 'I32 element count is derived from divisible byte capacity'
Assert-C4 ($layout.allocations[2].capacity_bytes -eq 4096 -and $layout.frame_end_offset -eq 0x2280) '4096-byte maximum buffer accepted within frame limit'
Assert-C4 ($layout.allocations[0].descriptor_pointer_offset -eq 0x80 -and $layout.allocations[0].descriptor_capacity_offset -eq 0x88) 'descriptor separates pointer and byte-capacity fields'
Assert-C4 ($layout.allocations[2].leading_guard_offset -ge $layout.allocations[1].next_allocation_offset) 'allocation regions do not overlap'
Assert-C4 (Test-SharnouNativeBufferFrameLayout -Layout $layout) 'independent verifier accepts generated layout'
$repeat = New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers $buffers
Assert-C4 (($layout | ConvertTo-Json -Depth 24 -Compress) -ceq ($repeat | ConvertTo-Json -Depth 24 -Compress)) 'identical input produces deterministic JSON'
$empty = New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @()
Assert-C4 ($empty.frame_end_offset -eq $base -and $empty.buffer_storage_bytes -eq 0 -and $empty.allocations.Count -eq 0) 'empty request produces zero buffer storage'
Assert-C4 (Test-SharnouNativeBufferFrameLayout -Layout $empty) 'independent verifier accepts empty buffer set'
$boundary = New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset 0xFFFD0 -Buffers @(
    [pscustomobject][ordered]@{ symbol_id=30; name='edge'; element_type='I32'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=0; owner_function_id=$function; access='read_write' }
)
Assert-C4 ($boundary.frame_end_offset -eq 0x100000) 'allocation ending exactly at 1 MiB frame ceiling is accepted'

Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='zero'; element_type='U8'; capacity_bytes=0; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } '1..4096' 'zero capacity'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='negative'; element_type='U8'; capacity_bytes=-1; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } '1..4096' 'negative capacity'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='too_big'; element_type='U8'; capacity_bytes=4097; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } '1..4096' 'capacity over 4096'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='bad_i32'; element_type='I32'; capacity_bytes=6; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } 'divisible' 'I32 byte capacity not divisible by width'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='bad_type'; element_type='U16'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } 'only U8 and I32' 'unsupported element type'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='bad_access'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='execute' }) } 'access mode' 'unsupported access'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='misaligned'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x88; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } '16-byte aligned' 'misaligned descriptor slot'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='outside'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x1200; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } 'descriptor slot overlaps' 'descriptor slot overlaps buffer area'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @(
    [pscustomobject][ordered]@{ symbol_id=1; name='a'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' },
    [pscustomobject][ordered]@{ symbol_id=2; name='b'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=2; owner_function_id=$function; access='read_write' }
) } 'duplicate descriptor' 'duplicate descriptor slot'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @(
    [pscustomobject][ordered]@{ symbol_id=1; name='same'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' },
    [pscustomobject][ordered]@{ symbol_id=2; name='same'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x90; owner_scope_id=2; owner_function_id=$function; access='read_write' }
) } 'duplicate source name' 'duplicate local name'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @(
    [pscustomobject][ordered]@{ symbol_id=1; name='a'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' },
    [pscustomobject][ordered]@{ symbol_id=1; name='b'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x90; owner_scope_id=2; owner_function_id=$function; access='read_write' }
) } 'duplicate source symbol identity' 'duplicate symbol identity'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='foreign'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id='function:8:other'; access='read_write' }) } 'different function frame' 'foreign function owner'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset $base -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='unknown_key'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write'; surprise=$true }) } 'missing or unknown properties' 'unknown request property'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset 0x100000 -Buffers @([pscustomobject][ordered]@{ symbol_id=1; name='overflow_frame'; element_type='U8'; capacity_bytes=16; descriptor_offset=0x80; owner_scope_id=1; owner_function_id=$function; access='read_write' }) } 'exceeds the 1 MiB' 'frame extent over 1 MiB'
Reject-C4 { New-SharnouNativeBufferFrameLayout -FunctionId $function -FrameBaseOffset 0x7FFFFFF0 -Buffers @() } 'within the 1 MiB' 'base outside frame ceiling'

$mutations = @(
    @{ Name='payload offset mutation'; Field='payload_offset'; Delta=4 },
    @{ Name='leading guard mutation'; Field='leading_guard_offset'; Delta=4 },
    @{ Name='trailing guard mutation'; Field='trailing_guard_offset'; Delta=4 },
    @{ Name='descriptor capacity offset mutation'; Field='descriptor_capacity_offset'; Delta=8 },
    @{ Name='element count mutation'; Field='element_count'; Delta=1 },
    @{ Name='storage end mutation'; Field='storage_end_offset'; Delta=4 },
    @{ Name='next cursor mutation'; Field='next_allocation_offset'; Delta=16 }
)
foreach ($mutation in $mutations) {
    $copy = Copy-Layout $layout
    $copy.allocations[0].PSObject.Properties[$mutation.Field].Value = [int]$copy.allocations[0].PSObject.Properties[$mutation.Field].Value + [int]$mutation.Delta
    Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'independently recomputed' $mutation.Name
}
$copy = Copy-Layout $layout; $copy.frame_end_offset = [int]$copy.frame_end_offset + 16
Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'independently recomputed' 'frame end mutation'
$copy = Copy-Layout $layout; $copy.buffer_storage_bytes = [int]$copy.buffer_storage_bytes + 16
Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'independently recomputed' 'storage byte-count mutation'
$copy = Copy-Layout $layout; $copy.allocations[0].capacity_bytes = 2
Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'does not match' 'request/allocation capacity disagreement'
$copy = Copy-Layout $layout; $copy.allocations[0] | Add-Member -NotePropertyName forged -NotePropertyValue $true
Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'missing or unknown properties' 'unknown allocation property'
$copy = Copy-Layout $layout; $copy.guard_bytes = 32
Reject-C4 { Test-SharnouNativeBufferFrameLayout -Layout $copy } 'policy constants' 'guard width mutation'

$sourceSha = [string]$env:EXPECTED_SOURCE_SHA
if ($sourceSha -notmatch '^[a-fA-F0-9]{40}$') { $sourceSha = '0' * 40 }
$moduleSha = (Get-FileHash -LiteralPath $modulePath -Algorithm SHA256).Hash.ToLowerInvariant()
$testSha = (Get-FileHash -LiteralPath $MyInvocation.MyCommand.Path -Algorithm SHA256).Hash.ToLowerInvariant()
$layoutPath = Join-Path $build 'native-buffer-frame-layout.json'
[IO.File]::WriteAllText($layoutPath,($layout | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
$layoutRecordSha = (Get-FileHash -LiteralPath $layoutPath -Algorithm SHA256).Hash.ToLowerInvariant()
$evidence = [pscustomobject][ordered]@{
    schema='sharnou.a4c4-layout-planner-evidence.v1'
    source_commit=$sourceSha.ToLowerInvariant()
    module_sha256=$moduleSha
    test_sha256=$testSha
    layout_record_sha256=$layoutRecordSha
    result='PASS_LAYOUT_PLANNER_ONLY'
    positive_and_contract_assertions=$script:Passed - $script:Negative
    negative_rejections=$script:Negative
    total_assertions=$script:Passed
    failures=0
    function_id=$function
    frame_base_offset=$base
    frame_end_offset=$layout.frame_end_offset
    buffer_storage_bytes=$layout.buffer_storage_bytes
    allocation_count=$layout.allocations.Count
    policy=[pscustomobject]@{ maximum_buffer_bytes=4096; guard_bytes=16; maximum_frame_bytes=0x100000; element_types=@('U8','I32') }
}
$evidencePath = Join-Path $build 'a4c4-layout-planner-evidence.json'
[IO.File]::WriteAllText($evidencePath,($evidence | ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
Write-Host ("A4-C.4.1 result: {0} positive/contract checks, {1} negative rejections, {2} total, 0 failures." -f ($script:Passed-$script:Negative),$script:Negative,$script:Passed)
Write-Host "Evidence: $evidencePath"
Write-Host "Evidence SHA-256: $((Get-FileHash -LiteralPath $evidencePath -Algorithm SHA256).Hash.ToLowerInvariant())"
