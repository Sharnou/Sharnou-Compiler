[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$encoder = Join-Path $repoRoot 'Stage0\NC3B3BUnwindEncoder.ps1'
$peVerifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$independentVerifier = Join-Path $repoRoot 'Tools\NC3B3BUnwindInfoVerify.ps1'
$build = Join-Path $repoRoot 'Build\NC3B\UnwindEncoder'
$utf8 = [Text.UTF8Encoding]::new($false)
$script:passed = 0
$script:failed = 0
$script:assertions = [Collections.Generic.List[object]]::new()

function Record-Result {
    param([string]$Name,[bool]$Success,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success) { $script:passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:failed++; Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red }
}
function Get-TestHex {
    param([byte[]]$Bytes)
    ([BitConverter]::ToString($Bytes)).Replace('-','').ToLowerInvariant()
}
function Assert-TestBytes {
    param([byte[]]$Actual,[string]$ExpectedHex,[string]$Name)
    $actualHex=Get-TestHex -Bytes $Actual
    Record-Result -Name $Name -Success ($actualHex -ceq $ExpectedHex.ToLowerInvariant()) -Detail "expected=$ExpectedHex actual=$actualHex"
}
function New-TestOperation {
    param(
        [string]$Id,[string]$Opcode,[int]$CodeOffset,
        [object]$Register=$null,[object]$StackOffset=$null,[object]$AllocationBytes=$null
    )
    [pscustomobject]@{
        operation_id=$Id
        opcode=$Opcode
        code_offset=$CodeOffset
        instruction_start=($CodeOffset-1)
        instruction_end=$CodeOffset
        register=$Register
        stack_offset=$StackOffset
        allocation_bytes=$AllocationBytes
    }
}
function Invoke-ExpectedReject {
    param([string]$Name,[scriptblock]$Action)
    $rejected=$false
    $detail=''
    try { & $Action | Out-Null } catch { $rejected=$true; $detail=$_.Exception.Message }
    Record-Result -Name $Name -Success $rejected -Detail $detail
}
function Read-PeExceptionDirectory {
    param([string]$Path)
    $bytes=[IO.File]::ReadAllBytes($Path)
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    $optional=$pe+24
    $sectionCount=[int][BitConverter]::ToUInt16($bytes,$pe+6)
    $sectionTable=$optional+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=@{}
    for($i=0;$i -lt $sectionCount;$i++) {
        $h=$sectionTable+($i*40)
        $name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
        $sections[$name]=[pscustomobject]@{
            rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12)
            virtual_size=[UInt32][BitConverter]::ToUInt32($bytes,$h+8)
            raw_pointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20)
            raw_size=[UInt32][BitConverter]::ToUInt32($bytes,$h+16)
            characteristics=[UInt32][BitConverter]::ToUInt32($bytes,$h+36)
        }
    }
    $exceptionRva=[UInt32][BitConverter]::ToUInt32($bytes,$optional+112+(3*8))
    $exceptionSize=[UInt32][BitConverter]::ToUInt32($bytes,$optional+116+(3*8))
    return [pscustomobject]@{
        rva=$exceptionRva;size=$exceptionSize;section_count=$sectionCount
        pdata=$sections['.pdata'];xdata=$sections['.xdata'];bytes=$bytes
    }
}

function Test-SchemaShape {
    param([object]$Value,[object]$SchemaNode)
    if($null -eq $Value -or $null -eq $SchemaNode -or $null -eq $SchemaNode.properties) { return $false }
    $allowed=@($SchemaNode.properties.PSObject.Properties.Name)
    $required=@($SchemaNode.required)
    $actual=@($Value.PSObject.Properties.Name)
    foreach($key in $required) { if($actual -notcontains [string]$key) { return $false } }
    foreach($key in $actual) { if($allowed -notcontains [string]$key) { return $false } }
    return $true
}

try {
    if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'NC.3B.3B qualification requires 64-bit Windows and 64-bit PowerShell.' }
    $manifestSchemaPath=Join-Path $repoRoot 'Schemas\NC3B\UNWIND-INFO-Encoding-Manifest-v1.schema.json'
    $linkMapSchemaPath=Join-Path $repoRoot 'Schemas\NC3B\PE-Runtime-Function-Link-Map-v1.schema.json'
    foreach($required in @($compiler,$encoder,$peVerifier,$independentVerifier,$manifestSchemaPath,$linkMapSchemaPath)) {
        if(-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required source is missing: $required" }
    }
    $manifestSchema=Get-Content -LiteralPath $manifestSchemaPath -Raw | ConvertFrom-Json
    $linkMapSchema=Get-Content -LiteralPath $linkMapSchemaPath -Raw | ConvertFrom-Json
    Record-Result -Name 'UNWIND_INFO manifest JSON Schema parses and declares closed root object' -Success ($manifestSchema.type -ceq 'object' -and $manifestSchema.additionalProperties -eq $false)
    Record-Result -Name 'PE runtime-function link-map JSON Schema parses and declares closed root object' -Success ($linkMapSchema.type -ceq 'object' -and $linkMapSchema.additionalProperties -eq $false)
    $head=(& git -C $repoRoot rev-parse HEAD).Trim()
    if($head -notmatch '^[a-fA-F0-9]{40}$') { throw 'Could not read exact source head.' }
    if([string]$env:SHARNOU_EXACT_HEAD_SHA -notmatch '^[a-fA-F0-9]{40}$' -or $env:SHARNOU_EXACT_HEAD_SHA -cne $head) {
        throw "Workflow exact-head SHA mismatch: expected=$env:SHARNOU_EXACT_HEAD_SHA actual=$head"
    }
    . $encoder -LibraryOnly

    # Golden v1 frame: RBP push at 1, SUB RSP 0x1110 ends at 12,
    # and SET_FPREG LEA ends at 20. Descending code offsets are mandatory.
    $goldenOps=@(
        (New-TestOperation -Id 'set-fp' -Opcode 'UWOP_SET_FPREG' -CodeOffset 20 -Register 5),
        (New-TestOperation -Id 'allocate' -Opcode 'UWOP_ALLOC_LARGE' -CodeOffset 12 -AllocationBytes 0x1110),
        (New-TestOperation -Id 'push-rbp' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 1 -Register 5)
    )
    $golden=Encode-UnwindInfoRecord -SizeOfProlog 20 -FrameRegister 5 -FrameOffset 15 -Operations $goldenOps
    Assert-TestBytes -Actual $golden.bytes -ExpectedHex '011404f514030c0122020150' -Name 'Golden UNWIND_INFO header, descending slots, and ALLOC_LARGE opinfo 0 bytes'
    Record-Result -Name 'Golden record reports Version 1 and Flags 0' -Success ($golden.bytes[0] -eq 1)
    Record-Result -Name 'Golden record packs FrameRegister RBP and FrameOffset 15' -Success ($golden.bytes[3] -eq 0xF5)
    Record-Result -Name 'Golden record declares four 16-bit unwind-code slots' -Success ($golden.count_of_codes -eq 4)
    Record-Result -Name 'Golden record is DWORD aligned' -Success (($golden.bytes.Length % 4) -eq 0)
    Record-Result -Name 'Golden decoded operations are sorted by descending CodeOffset' -Success ((@($golden.operations | ForEach-Object { $_.code_offset }) -join ',') -ceq '20,12,1')

    $goldenWithRbxOps=@(
        (New-TestOperation -Id 'set-fp-rbx' -Opcode 'UWOP_SET_FPREG' -CodeOffset 20 -Register 5),
        (New-TestOperation -Id 'allocate-rbx' -Opcode 'UWOP_ALLOC_LARGE' -CodeOffset 12 -AllocationBytes 0x1110),
        (New-TestOperation -Id 'push-rbx' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 2 -Register 3),
        (New-TestOperation -Id 'push-rbp-rbx' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 1 -Register 5)
    )
    $goldenRbx=Encode-UnwindInfoRecord -SizeOfProlog 20 -FrameRegister 5 -FrameOffset 15 -Operations $goldenWithRbxOps
    Assert-TestBytes -Actual $goldenRbx.bytes -ExpectedHex '011405f514030c012202023001500000' -Name 'Golden RBX push and odd CountOfCodes padding'
    Record-Result -Name 'Odd CountOfCodes includes one zero padding slot outside CountOfCodes' -Success ($goldenRbx.count_of_codes -eq 5 -and $goldenRbx.bytes.Length -eq 16 -and $goldenRbx.bytes[14] -eq 0 -and $goldenRbx.bytes[15] -eq 0)

    $small8=Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @(
        (New-TestOperation -Id 'small8' -Opcode 'UWOP_ALLOC_SMALL' -CodeOffset 4 -AllocationBytes 8)
    )
    Assert-TestBytes -Actual $small8.bytes -ExpectedHex '010401f504020000' -Name 'UWOP_ALLOC_SMALL encodes 8-byte allocation'
    $small128=Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @(
        (New-TestOperation -Id 'small128' -Opcode 'UWOP_ALLOC_SMALL' -CodeOffset 4 -AllocationBytes 128)
    )
    Assert-TestBytes -Actual $small128.bytes -ExpectedHex '010401f504f20000' -Name 'UWOP_ALLOC_SMALL encodes 128-byte allocation'

    $large512k=Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @(
        (New-TestOperation -Id 'set-fp-large' -Opcode 'UWOP_SET_FPREG' -CodeOffset 8 -Register 5),
        (New-TestOperation -Id 'alloc-512k' -Opcode 'UWOP_ALLOC_LARGE' -CodeOffset 4 -AllocationBytes 0x80000)
    )
    Assert-TestBytes -Actual $large512k.bytes -ExpectedHex '010804f50803041100000800' -Name 'UWOP_ALLOC_LARGE switches to opinfo 1 above 65535 scaled units'

    $save=Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @(
        (New-TestOperation -Id 'save-rbx' -Opcode 'UWOP_SAVE_NONVOL' -CodeOffset 8 -Register 3 -StackOffset 0x20)
    )
    Assert-TestBytes -Actual $save.bytes -ExpectedHex '010802f508340400' -Name 'UWOP_SAVE_NONVOL encodes a scaled 16-bit stack offset'
    $saveFar=Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @(
        (New-TestOperation -Id 'save-rsi-far' -Opcode 'UWOP_SAVE_NONVOL_FAR' -CodeOffset 8 -Register 6 -StackOffset 0x12345678)
    )
    Assert-TestBytes -Actual $saveFar.bytes -ExpectedHex '010803f50865785634120000' -Name 'UWOP_SAVE_NONVOL_FAR encodes little-endian 32-bit stack offset'

    $registerCodes=@(3,5,6,7,12,13,14,15)
    foreach($code in $registerCodes) {
        $encoded=Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @(
            (New-TestOperation -Id "push-$code" -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register $code)
        )
        Record-Result -Name "UWOP_PUSH_NONVOL accepts nonvolatile register code $code" -Success ($encoded.count_of_codes -eq 1)
    }

    Invoke-ExpectedReject -Name 'Reject volatile RAX in UWOP_PUSH_NONVOL' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-rax' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register 0))
    }
    Invoke-ExpectedReject -Name 'Reject RSP in UWOP_PUSH_NONVOL' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-rsp' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register 4))
    }
    Invoke-ExpectedReject -Name 'Reject zero-byte ALLOC_SMALL' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-small-zero' -Opcode 'UWOP_ALLOC_SMALL' -CodeOffset 4 -AllocationBytes 0))
    }
    Invoke-ExpectedReject -Name 'Reject non-multiple-of-eight ALLOC_SMALL' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-small-seven' -Opcode 'UWOP_ALLOC_SMALL' -CodeOffset 4 -AllocationBytes 7))
    }
    Invoke-ExpectedReject -Name 'Reject 136-byte ALLOC_SMALL above its encoding range' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-small-136' -Opcode 'UWOP_ALLOC_SMALL' -CodeOffset 4 -AllocationBytes 136))
    }
    Invoke-ExpectedReject -Name 'Reject unaligned ALLOC_LARGE allocation' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-large-unaligned' -Opcode 'UWOP_ALLOC_LARGE' -CodeOffset 4 -AllocationBytes 0x1111))
    }
    Invoke-ExpectedReject -Name 'Reject ALLOC_LARGE above UINT32_MAX' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-large-overflow' -Opcode 'UWOP_ALLOC_LARGE' -CodeOffset 4 -AllocationBytes ([long][UInt32]::MaxValue+1)))
    }
    Invoke-ExpectedReject -Name 'Reject duplicate CodeOffset ambiguity' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @(
            (New-TestOperation -Id 'dup-a' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register 3),
            (New-TestOperation -Id 'dup-b' -Opcode 'UWOP_SET_FPREG' -CodeOffset 4 -Register 5)
        )
    }
    Invoke-ExpectedReject -Name 'Reject operation CodeOffset beyond SizeOfProlog' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'offset-too-large' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 5 -Register 3))
    }
    Invoke-ExpectedReject -Name 'Reject SizeOfProlog 256' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 256 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'prolog256' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 1 -Register 5))
    }
    Invoke-ExpectedReject -Name 'Reject SAVE_NONVOL with unscaled offset' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'save-bad-scale' -Opcode 'UWOP_SAVE_NONVOL' -CodeOffset 8 -Register 3 -StackOffset 7))
    }
    Invoke-ExpectedReject -Name 'Reject SAVE_NONVOL_FAR offset above UINT32_MAX' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 8 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'save-far-overflow' -Opcode 'UWOP_SAVE_NONVOL_FAR' -CodeOffset 8 -Register 3 -StackOffset ([long][UInt32]::MaxValue+1)))
    }
    Invoke-ExpectedReject -Name 'Reject unknown unwind opcode' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 15 -Operations @((New-TestOperation -Id 'unknown-op' -Opcode 'UWOP_SAVE_XMM128' -CodeOffset 4 -Register 6))
    }
    Invoke-ExpectedReject -Name 'Reject frame register other than RBP for compiler v1' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 4 -FrameOffset 15 -Operations @((New-TestOperation -Id 'bad-frame-reg' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register 5))
    }
    Invoke-ExpectedReject -Name 'Reject frame offset other than 15 for compiler v1' -Action {
        Encode-UnwindInfoRecord -SizeOfProlog 4 -FrameRegister 5 -FrameOffset 14 -Operations @((New-TestOperation -Id 'bad-frame-off' -Opcode 'UWOP_PUSH_NONVOL' -CodeOffset 4 -Register 5))
    }

    # Native compiler integration: both image kinds must produce byte-identical
    # no-RVA UNWIND_INFO sidecars, while the PE exception directory remains zero.
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    $dllSource=Join-Path $build 'UnwindEncoderProbe.sharnou'
    $exeSource=Join-Path $build 'UnwindEncoderEntry.sharnou'
    $dllPath=Join-Path $build 'UnwindEncoderProbe.dll'
    $exePath=Join-Path $build 'UnwindEncoderEntry.exe'
    foreach($p in @($dllPath,$exePath,$dllPath+'.nc3b3a.json',$exePath+'.nc3b3a.json',$dllPath+'.unwindinfo.bin',$dllPath+'.unwindinfo.json',$exePath+'.unwindinfo.bin',$exePath+'.unwindinfo.json')) {
        if(Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    $dllText=@'
export fn Alpha(string left, string right) {
    let equal = sh_string_equal(left, right);
    return equal + 1;
}
export fn Beta(string left, string right) {
    let length = sh_string_length(left);
    let divisor = length - 1;
    return length / divisor;
}
fn Inner(int value) {
    let adjusted = value + 3;
    return adjusted / value;
}
fn Outer(int value) {
    let adjusted = value + 2;
    return Inner(adjusted);
}
'@
    $exeText=@'
let total = 10 + 20;
print("UNWIND_INFO encoder exact-head test");
'@
    [IO.File]::WriteAllText($dllSource,$dllText,$utf8)
    [IO.File]::WriteAllText($exeSource,$exeText,$utf8)
    & $compiler -Source $dllSource -Output $dllPath -OutputKind DynamicLibrary
    Record-Result -Name 'Compiler produces native no-import DLL and UNWIND_INFO sidecars' -Success ((Test-Path -LiteralPath $dllPath) -and (Test-Path -LiteralPath ($dllPath+'.unwindinfo.bin')) -and (Test-Path -LiteralPath ($dllPath+'.unwindinfo.json')))
    & $peVerifier -Path $dllPath -ImageKind DynamicLibrary
    & $independentVerifier -BinaryPath ($dllPath+'.unwindinfo.bin') -ManifestPath ($dllPath+'.unwindinfo.json')
    Record-Result -Name 'Independent verifier accepts DLL UNWIND_INFO records and manifest' -Success $true
    $dllManifest=Get-Content -LiteralPath ($dllPath+'.unwindinfo.json') -Raw | ConvertFrom-Json
    Record-Result -Name 'DLL UNWIND_INFO manifest matches schema root shape' -Success (Test-SchemaShape -Value $dllManifest -SchemaNode $manifestSchema)
    $recordSchema=$manifestSchema.'$defs'.record
    $operationSchema=$manifestSchema.'$defs'.decodedOperation
    Record-Result -Name 'Every DLL encoded record matches schema property allowlist and required fields' -Success (@($dllManifest.records | Where-Object { -not (Test-SchemaShape -Value $_ -SchemaNode $recordSchema) }).Count -eq 0)
    Record-Result -Name 'Every decoded DLL operation matches schema property allowlist and required fields' -Success (@($dllManifest.records | ForEach-Object { $_.operation_records } | Where-Object { -not (Test-SchemaShape -Value $_ -SchemaNode $operationSchema) }).Count -eq 0)
    Record-Result -Name 'DLL metadata source SHA is exact workflow head' -Success ([string]$dllManifest.source_commit -ceq $head)
    Record-Result -Name 'DLL has four encoded function records' -Success ([int]$dllManifest.record_count -eq 4)
    $dllException=Read-PeExceptionDirectory -Path $dllPath
    Record-Result -Name 'DLL has 7 ordered legacy-plus-unwind PE sections' -Success ($dllException.section_count -eq 7)
    Record-Result -Name 'DLL Exception Directory index 3 points to all four 12-byte RUNTIME_FUNCTION entries' -Success ($dllException.rva -eq $dllException.pdata.rva -and $dllException.size -eq 48 -and $dllException.pdata.virtual_size -eq 48)
    Record-Result -Name 'DLL .pdata and .xdata are read-only initialized-data sections' -Success (($dllException.pdata.characteristics -band 0x40000040) -eq 0x40000040 -and ($dllException.pdata.characteristics -band 0xA0000000) -eq 0 -and ($dllException.xdata.characteristics -band 0x40000040) -eq 0x40000040 -and ($dllException.xdata.characteristics -band 0xA0000000) -eq 0)
    $dllLinkMapPath=$dllPath+'.unwind-linkmap.json'
    Record-Result -Name 'DLL PE function-to-runtime-function link map exists' -Success (Test-Path -LiteralPath $dllLinkMapPath)
    $dllLinkMap=Get-Content -LiteralPath $dllLinkMapPath -Raw | ConvertFrom-Json
    Record-Result -Name 'DLL PE link map matches its schema root' -Success (Test-SchemaShape -Value $dllLinkMap -SchemaNode $linkMapSchema)
    Record-Result -Name 'DLL link map binds its PE hash and exactly four runtime functions' -Success ([string]$dllLinkMap.pe_sha256 -ceq (Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant() -and [int]$dllLinkMap.exception_directory.record_count -eq 4 -and @($dllLinkMap.functions).Count -eq 4)

    & $compiler -Source $exeSource -Output $exePath -OutputKind Executable
    Record-Result -Name 'Compiler produces native executable and UNWIND_INFO sidecars' -Success ((Test-Path -LiteralPath $exePath) -and (Test-Path -LiteralPath ($exePath+'.unwindinfo.bin')) -and (Test-Path -LiteralPath ($exePath+'.unwindinfo.json')))
    & $peVerifier -Path $exePath -ImageKind Executable
    & $independentVerifier -BinaryPath ($exePath+'.unwindinfo.bin') -ManifestPath ($exePath+'.unwindinfo.json')
    Record-Result -Name 'Independent verifier accepts executable UNWIND_INFO records and manifest' -Success $true
    $exeManifest=Get-Content -LiteralPath ($exePath+'.unwindinfo.json') -Raw | ConvertFrom-Json
    Record-Result -Name 'Executable UNWIND_INFO manifest matches schema root shape' -Success (Test-SchemaShape -Value $exeManifest -SchemaNode $manifestSchema)
    Record-Result -Name 'Executable records match schema property allowlist and required fields' -Success (@($exeManifest.records | Where-Object { -not (Test-SchemaShape -Value $_ -SchemaNode $recordSchema) }).Count -eq 0)
    Record-Result -Name 'Executable decoded operations match schema property allowlist and required fields' -Success (@($exeManifest.records | ForEach-Object { $_.operation_records } | Where-Object { -not (Test-SchemaShape -Value $_ -SchemaNode $operationSchema) }).Count -eq 0)
    Record-Result -Name 'Executable metadata source SHA is exact workflow head' -Success ([string]$exeManifest.source_commit -ceq $head)
    $exeException=Read-PeExceptionDirectory -Path $exePath
    Record-Result -Name 'EXE has 6 ordered legacy-plus-unwind PE sections' -Success ($exeException.section_count -eq 6)
    Record-Result -Name 'EXE Exception Directory index 3 points to the entry RUNTIME_FUNCTION' -Success ($exeException.rva -eq $exeException.pdata.rva -and $exeException.size -eq 12 -and $exeException.pdata.virtual_size -eq 12)
    $exeLinkMapPath=$exePath+'.unwind-linkmap.json'
    Record-Result -Name 'EXE PE function-to-runtime-function link map exists' -Success (Test-Path -LiteralPath $exeLinkMapPath)
    $exeLinkMap=Get-Content -LiteralPath $exeLinkMapPath -Raw | ConvertFrom-Json
    Record-Result -Name 'EXE PE link map matches its schema root and single runtime-function entry' -Success ((Test-SchemaShape -Value $exeLinkMap -SchemaNode $linkMapSchema) -and [int]$exeLinkMap.exception_directory.record_count -eq 1 -and @($exeLinkMap.functions).Count -eq 1)
    Record-Result -Name 'EXE link map binds its exact generated PE hash' -Success ([string]$exeLinkMap.pe_sha256 -ceq (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLowerInvariant())
    Record-Result -Name 'Encoded function records are independently DWORD aligned' -Success (@($dllManifest.records | Where-Object { $_.record_size_bytes % 4 -ne 0 }).Count -eq 0)
    Record-Result -Name 'Leaf callbacks remain omitted from UNWIND_INFO records' -Success (@($dllManifest.leaf_ranges_omitted).Count -ge 2)

    $total=$script:passed+$script:failed
    $evidence=[pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B3B_UNWIND_INFO_ENCODER_EVIDENCE'
        schema_version='1.0.0'
        repository='Sharnou/Sharnou-Compiler'
        source_head_sha=$head
        runner_os=[string]$env:RUNNER_OS
        runner_architecture=[string]$env:PROCESSOR_ARCHITECTURE
        encoder_sha256=(Get-FileHash -LiteralPath $encoder -Algorithm SHA256).Hash.ToLowerInvariant()
        independent_verifier_sha256=(Get-FileHash -LiteralPath $independentVerifier -Algorithm SHA256).Hash.ToLowerInvariant()
        test_sha256=(Get-FileHash -LiteralPath $MyInvocation.MyCommand.Path -Algorithm SHA256).Hash.ToLowerInvariant()
        dll_sha256=(Get-FileHash -LiteralPath $dllPath -Algorithm SHA256).Hash.ToLowerInvariant()
        dll_unwind_binary_sha256=(Get-FileHash -LiteralPath ($dllPath+'.unwindinfo.bin') -Algorithm SHA256).Hash.ToLowerInvariant()
        exe_sha256=(Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash.ToLowerInvariant()
        exe_unwind_binary_sha256=(Get-FileHash -LiteralPath ($exePath+'.unwindinfo.bin') -Algorithm SHA256).Hash.ToLowerInvariant()
        passed=$script:passed
        failed=$script:failed
        total=$total
        assertions=$script:assertions.ToArray()
        explicit_nonclaims=@(
            'NC.3B.3C adds .pdata/.xdata and Exception Directory index 3 but does not perform OS unwind qualification',
            'no RtlLookupFunctionEntry or RtlVirtualUnwind OS qualification',
            'no separate CPUID/XGETBV execution authorization',
            'no RtlLookupFunctionEntry or RtlVirtualUnwind OS qualification',
            'no CPUID or XGETBV emission or execution'
        )
        result=if($script:failed -eq 0 -and $total -ge 30){'PASS_NC3B3C_PE_EXCEPTION_INTEGRATION'}else{'FAIL_NC3B3C_PE_EXCEPTION_INTEGRATION'}
    }
    $evidencePath=Join-Path $build 'nc3b3b-unwind-encoder-evidence.json'
    [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 24),$utf8)
    Write-Host ("NC.3B.3C PE exception integration tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,$total)
    Write-Host "Evidence: $evidencePath"
    if($script:failed -ne 0 -or $total -lt 30) { throw "NC.3B.3C exception integration qualification failed: passed=$($script:passed), failed=$($script:failed)." }
} catch {
    if($script:failed -eq 0) { $script:failed=1 }
    Write-Host ("NC.3B.3B UNWIND_INFO encoder tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,($script:passed+$script:failed))
    Write-Error $_
    exit 1
}
