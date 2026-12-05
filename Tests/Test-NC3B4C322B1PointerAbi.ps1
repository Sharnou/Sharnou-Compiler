[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler=Join-Path $root 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $root 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $root 'Build\NC3B\PointerAbi'
$sourcePath=Join-Path $build 'PointerAbi.sharnou'
$outputPath=Join-Path $build 'PointerAbi.exe'
$evidencePath=Join-Path $build 'pointer-abi-evidence.json'
$utf8=New-Object System.Text.UTF8Encoding($false)
$nl=[string][char]10
$script:passed=0
$script:failed=0

function Record-Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Get-Sha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Get-TextSection {
    param([byte[]]$Bytes)
    if($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){throw 'Generated output is not an MZ image.'}
    $pe=[BitConverter]::ToInt32($Bytes,0x3C)
    if($pe -lt 0 -or ($pe+24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45){throw 'Generated PE header is invalid.'}
    $count=[BitConverter]::ToUInt16($Bytes,$pe+6)
    $optional=[BitConverter]::ToUInt16($Bytes,$pe+20)
    $table=$pe+24+$optional
    for($i=0;$i -lt $count;$i++){
        $h=$table+($i*40)
        if($h+40 -gt $Bytes.Length){throw 'Section header exceeds the image.'}
        $name=[Text.Encoding]::ASCII.GetString($Bytes,$h,8).Trim([char[]]@(0))
        if($name -eq '.text'){
            $size=[BitConverter]::ToUInt32($Bytes,$h+16)
            $offset=[BitConverter]::ToUInt32($Bytes,$h+20)
            if($size -eq 0 -or ($offset+$size) -gt $Bytes.Length){throw '.text raw range is invalid.'}
            return [pscustomobject]@{Offset=[int]$offset;Size=[int]$size}
        }
    }
    throw '.text section is missing.'
}
function Count-BytePattern {
    param([byte[]]$Bytes,[int]$Start,[int]$Length,[byte[]]$Pattern)
    if($Pattern.Length -eq 0 -or $Length -lt $Pattern.Length){return 0}
    $count=0
    $last=$Start+$Length-$Pattern.Length
    for($i=$Start;$i -le $last;$i++){
        $same=$true
        for($j=0;$j -lt $Pattern.Length;$j++){
            if($Bytes[$i+$j] -ne $Pattern[$j]){$same=$false;break}
        }
        if($same){$count++;$i+=$Pattern.Length-1}
    }
    return $count
}
function Invoke-NegativeSource {
    param([string]$Name,[string]$Source)
    $sourceFile=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.sharnou')
    $exeFile=[IO.Path]::ChangeExtension($sourceFile,'.exe')
    $diagnostic=''
    $compiled=$false
    try{
        [IO.File]::WriteAllText($sourceFile,$Source+$nl,$utf8)
        try{& $compiler -Source $sourceFile -Output $exeFile -EnableInternalAbiTestIntrinsics;$compiled=$true}
        catch{$diagnostic=[string]$_.Exception.Message}
        if($compiled){throw 'Compiler accepted an invalid pointer ABI program.'}
        if($diagnostic -notmatch '(?i)line\s+\d+,\s*column\s+\d+'){throw ('Missing source-located diagnostic: '+$diagnostic)}
        if(Test-Path -LiteralPath $exeFile){throw 'Rejected compilation left an executable behind.'}
        Record-Result -Name $Name -Passed $true
    }catch{Record-Result -Name $Name -Passed $false -Detail $_.Exception.Message}
    finally{
        if(Test-Path -LiteralPath $sourceFile){Remove-Item -LiteralPath $sourceFile -Force}
        if(Test-Path -LiteralPath $exeFile){Remove-Item -LiteralPath $exeFile -Force}
    }
}

try{
    foreach($required in @($compiler,$verifier)){
        if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "Required compiler/PE verifier file is missing: $required"}
    }
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    foreach($stale in @($outputPath,$evidencePath)){
        if(Test-Path -LiteralPath $stale){Remove-Item -LiteralPath $stale -Force}
    }
    $source=@'
fn pointer_check(pointer value, string expected) {
    return sh_pointer_equal(value, sh_string_data(expected)) + sh_abi_pointer_high32_nonzero(value);
}
fn pointer_register0(pointer value) {
    return pointer_check(value, "r0");
}
fn pointer_register1(int first, pointer value) {
    return pointer_check(value, "r1") + first;
}
fn pointer_register2(int first, int second, pointer value) {
    return pointer_check(value, "r2") + first + second;
}
fn pointer_register3(int first, int second, int third, pointer value) {
    return pointer_check(value, "r3") + first + second + third;
}
fn pointer_after_string(string prefix, pointer value) {
    return pointer_check(value, "after") + sh_string_length(prefix);
}
fn string_after_pointer(pointer value, string suffix) {
    return pointer_check(value, "before") + sh_string_length(suffix);
}
fn pointer_local(pointer value) {
    let saved = value;
    saved = value;
    return pointer_check(saved, "local");
}
fn integer_four(int a, int b, int c, int d) {
    return a + b + c + d;
}
fn legacy_string_integer(string value, int a, int b) {
    return sh_string_length(value) + a + b;
}
fn legacy_string_equal(string value) {
    return sh_string_equal(value, "keep");
}
print(pointer_register0(sh_string_data("r0")));
print(pointer_register1(5, sh_string_data("r1")));
print(pointer_register2(5, 6, sh_string_data("r2")));
print(pointer_register3(5, 6, 7, sh_string_data("r3")));
print(pointer_after_string("prefix", sh_string_data("after")));
print(string_after_pointer(sh_string_data("before"), "suffix"));
print(pointer_local(sh_string_data("local")));
print(integer_four(1, 2, 3, 4));
print(legacy_string_integer("old!", 2, 3));
print(legacy_string_equal("keep"));
'@
    [IO.File]::WriteAllText($sourcePath,$source+$nl,$utf8)
    & $compiler -Source $sourcePath -Output $outputPath -EnableInternalAbiTestIntrinsics
    if(-not(Test-Path -LiteralPath $outputPath -PathType Leaf)){throw 'Compiler did not emit the pointer ABI executable.'}
    Record-Result -Name 'Compiler emits a native executable for the pointer ABI fixture' -Passed $true
    & $verifier -Path $outputPath
    Record-Result -Name 'Generated PE passes the independent Sharnou PE verifier' -Passed $true

    $runtimeLines=@(& $outputPath 2>&1)
    $runtimeExit=$LASTEXITCODE
    $actual=(($runtimeLines|ForEach-Object{[string]$_})-join $nl).TrimEnd([char[]]@([char]13,[char]10))
    $expected=@('2','7','13','20','8','8','2','10','9','1') -join $nl
    if($runtimeExit -ne 0){throw ('Generated executable exit code '+$runtimeExit+'; output=['+$actual+']')}
    if(-not [string]::Equals($actual,$expected,[StringComparison]::Ordinal)){
        throw ('Runtime pointer/integer/string ABI mismatch. Expected ['+$expected+']; received ['+$actual+'].')
    }
    Record-Result -Name 'Runtime proves full-width pointer round-trip in RCX/RDX/R8/R9, mixed string slots, and unchanged integer/string behavior' -Passed $true

    $image=[IO.File]::ReadAllBytes($outputPath)
    $text=Get-TextSection -Bytes $image
    $checks=@(
        [pscustomobject]@{Name='64-bit RCX homing';Bytes=[byte[]]@(0x48,0x89,0x8D)},
        [pscustomobject]@{Name='64-bit RDX homing';Bytes=[byte[]]@(0x48,0x89,0x95)},
        [pscustomobject]@{Name='64-bit R8 homing';Bytes=[byte[]]@(0x4C,0x89,0x85)},
        [pscustomobject]@{Name='64-bit R9 homing';Bytes=[byte[]]@(0x4C,0x89,0x8D)},
        [pscustomobject]@{Name='64-bit RCX argument marshalling';Bytes=[byte[]]@(0x48,0x89,0xC1)},
        [pscustomobject]@{Name='64-bit RDX argument marshalling';Bytes=[byte[]]@(0x48,0x89,0xC2)},
        [pscustomobject]@{Name='64-bit R8 argument marshalling';Bytes=[byte[]]@(0x49,0x89,0xC0)},
        [pscustomobject]@{Name='64-bit R9 argument marshalling';Bytes=[byte[]]@(0x49,0x89,0xC1)}
    )
    $encodingReport=[ordered]@{}
    foreach($check in $checks){
        $count=Count-BytePattern -Bytes $image -Start $text.Offset -Length $text.Size -Pattern $check.Bytes
        $encodingReport[$check.Name]=$count
        if($count -lt 1){throw ('Missing expected x64 pointer ABI instruction encoding: '+$check.Name)}
    }
    Record-Result -Name 'Raw .text contains qword parameter homing and qword call marshalling for all four Win64 GP slots' -Passed $true

    $head=(git -C $root rev-parse HEAD).Trim().ToLowerInvariant()
    if($head -notmatch '^[a-f0-9]{40}$'){throw 'Git HEAD is not a valid 40-character source SHA.'}
    $script:pointerEvidenceHead=$head
    $script:pointerEvidenceRuntimeExit=[int]$runtimeExit
    $script:pointerEvidenceRuntimeOutput=$actual
    $script:pointerEvidenceEncoding=$encodingReport
}catch{
    Record-Result -Name 'Pointer ABI positive qualification' -Passed $false -Detail $_.Exception.Message
}

$negativeCases=@(
    [pscustomobject]@{Name='integer cannot implicitly convert to pointer';Source='fn need_pointer(pointer value) { return 1; } print(need_pointer(7));'},
    [pscustomobject]@{Name='pointer cannot implicitly convert to integer';Source='fn need_integer(int value) { return value; } print(need_integer(sh_string_data("x")));'},
    [pscustomobject]@{Name='string pair cannot substitute for pointer argument';Source='fn need_pointer(pointer value) { return 1; } print(need_pointer("x"));'},
    [pscustomobject]@{Name='pointer cannot be printed as integer or string';Source='print(sh_string_data("x"));'},
    [pscustomobject]@{Name='pointer cannot be returned through integer-only function ABI';Source='fn pointer_return(pointer value) { return value; } print(1);'},
    [pscustomobject]@{Name='pointer parameter consumes exactly one GP slot and overflow is rejected';Source='fn overflow(pointer p, string s, int a, int b) { return 0; } print(overflow(sh_string_data("p"), "s", 1, 2));'},
    [pscustomobject]@{Name='pointer keyword cannot be reused as a parameter name';Source='fn malformed(pointer pointer) { return 0; } print(malformed(sh_string_data("x")));'},
    [pscustomobject]@{Name='pointer local cannot be assigned an integer';Source='fn mismatch(pointer p) { let saved = p; saved = 1; return 0; } print(mismatch(sh_string_data("x")));'},
    [pscustomobject]@{Name='pointer equality requires two pointer operands';Source='print(sh_pointer_equal(1, sh_string_data("x")));'}
)
foreach($case in $negativeCases){Invoke-NegativeSource -Name $case.Name -Source $case.Source}
$expectedTotal=13
$actualTotal=$script:passed+$script:failed
Write-Host ('NC.3B.4C.3.2.2-B.1 pointer ABI tests: '+$script:passed+' passed, '+$script:failed+' failed, '+$actualTotal+' total.')
if($actualTotal -ne $expectedTotal){throw ('Pointer ABI test accounting mismatch: expected '+$expectedTotal+' records; observed '+$actualTotal+'.')}
if($script:failed -ne 0){throw 'One or more pointer ABI tests failed.'}
foreach($required in @('pointerEvidenceHead','pointerEvidenceRuntimeExit','pointerEvidenceRuntimeOutput','pointerEvidenceEncoding')){
    if(-not(Get-Variable -Name $required -Scope Script -ErrorAction SilentlyContinue)){throw "Pointer ABI evidence input is missing: $required"}
}
$report=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.C322B1.POINTER_ABI_EVIDENCE'
    schema_version='1.0.0'
    milestone='NC.3B.4C.3.2.2-B.1'
    repository='Sharnou/Sharnou-Compiler'
    source_head_sha=$script:pointerEvidenceHead
    workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    runner_os=[string]$env:RUNNER_OS
    runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    result='PASS_POINTER_ABI_FIXTURE'
    test_count=$actualTotal
    passed=$script:passed
    failed=$script:failed
    positive_test_count=4
    negative_test_count=9
    runtime_exit_code=$script:pointerEvidenceRuntimeExit
    runtime_output=@($script:pointerEvidenceRuntimeOutput -split ([string][char]10))
    pointer_argument_slots=@('RCX','RDX','R8','R9')
    pointer_register_width_bits=64
    string_argument_abi='unchanged: 64-bit data pointer plus 32-bit byte length in two consecutive GP slots'
    integer_argument_abi='unchanged: 32-bit integer in one GP slot'
    high_32_bits_nonzero_verified=$true
    raw_text_instruction_encoding_counts=$script:pointerEvidenceEncoding
    compiler_path='Stage0/SharnouCompiler.ps1'
    compiler_sha256=(Get-Sha256 -Path $compiler)
    verifier_path='Tools/SharnouPEVerify.ps1'
    verifier_sha256=(Get-Sha256 -Path $verifier)
    test_path='Tests/Test-NC3B4C322B1PointerAbi.ps1'
    test_sha256=(Get-Sha256 -Path $PSCommandPath)
    source_fixture_sha256=(Get-Sha256 -Path $sourcePath)
    generated_pe_path='Build/NC3B/PointerAbi/PointerAbi.exe'
    generated_pe_bytes=[int64](Get-Item -LiteralPath $outputPath).Length
    generated_pe_sha256=(Get-Sha256 -Path $outputPath)
    rtl_unwind_ex_invocation_enabled=$false
    rtl_unwind_ex_executed=$false
    context_modified=$false
    control_transfer_performed=$false
    catch_landing_executed=$false
    cleanup_executed=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
}
[IO.File]::WriteAllText($evidencePath,(($report|ConvertTo-Json -Depth 12)+[Environment]::NewLine),$utf8)
Write-Host ('Pointer ABI evidence: PASS; tests='+$report.passed+'/'+$report.test_count+'; final PE bytes='+$report.generated_pe_bytes+'; SHA-256='+$report.generated_pe_sha256)
