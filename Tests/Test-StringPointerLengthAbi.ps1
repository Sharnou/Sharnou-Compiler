[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$sourceHeadSha = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $sourceHeadSha -notmatch '^[0-9a-f]{40}$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\StringPointerLengthAbi'
$sourcePath=Join-Path $build 'StringPointerLengthAbi.sharnou'
$outputPath=Join-Path $build 'StringPointerLengthAbi.exe'
$utf8=New-Object System.Text.UTF8Encoding($false)
$nl=[string][char]10
$script:passed=0
$script:failed=0

function Record-Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Find-BytePattern {
    param([byte[]]$Bytes,[int]$Start,[int]$Length,[byte[]]$Pattern)
    if($Pattern.Length -eq 0 -or $Length -lt $Pattern.Length){return $false}
    $last=$Start+$Length-$Pattern.Length
    for($i=$Start;$i -le $last;$i++){
        $same=$true
        for($j=0;$j -lt $Pattern.Length;$j++){
            if($Bytes[$i+$j] -ne $Pattern[$j]){$same=$false;break}
        }
        if($same){return $true}
    }
    return $false
}
function Get-TextSection {
    param([byte[]]$Bytes)
    if($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){throw 'Output is not an MZ image.'}
    $pe=[BitConverter]::ToInt32($Bytes,0x3C)
    if($pe -lt 0 -or ($pe+24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45){throw 'PE header is invalid.'}
    $count=[BitConverter]::ToUInt16($Bytes,$pe+6)
    $optional=[BitConverter]::ToUInt16($Bytes,$pe+20)
    $table=$pe+24+$optional
    for($i=0;$i -lt $count;$i++){
        $h=$table+($i*40)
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
function Invoke-NegativeSource {
    param([string]$Name,[string]$Source)
    $sourceFile=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.sharnou')
    $exeFile=[IO.Path]::ChangeExtension($sourceFile,'.exe')
    $diagnostic=''
    $compiled=$false
    try{
        [IO.File]::WriteAllText($sourceFile,$Source+$nl,$utf8)
        try{& $compiler -Source $sourceFile -Output $exeFile;$compiled=$true}
        catch{$diagnostic=[string]$_.Exception.Message}
        if($compiled){throw 'Compiler accepted invalid typed-parameter source.'}
        if($diagnostic -notmatch '(?i)line\s+\d+,\s*column\s+\d+'){throw ('Missing line/column diagnostic: '+$diagnostic)}
        if(Test-Path -LiteralPath $exeFile){throw 'Failed compilation left an executable behind.'}
        Record-Result -Name $Name -Passed $true
    }catch{Record-Result -Name $Name -Passed $false -Detail $_.Exception.Message}
    finally{
        if(Test-Path -LiteralPath $sourceFile){Remove-Item -LiteralPath $sourceFile -Force}
        if(Test-Path -LiteralPath $exeFile){Remove-Item -LiteralPath $exeFile -Force}
    }
}

try{
    if(-not(Test-Path -LiteralPath $compiler -PathType Leaf)){throw "Compiler script missing: $compiler"}
    if(-not(Test-Path -LiteralPath $verifier -PathType Leaf)){throw "PE verifier missing: $verifier"}
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    if(Test-Path -LiteralPath $outputPath){Remove-Item -LiteralPath $outputPath -Force}

    $source=@'
fn byte_len(string text) {
    return sh_string_length(text);
}
fn equal_abi(string text) {
    return sh_string_equal(text, "abi");
}
fn string_first(string text, int a, int b) {
    return sh_string_length(text) + a + b;
}
fn string_middle(int a, string text, int b) {
    return a + sh_string_length(text) + b;
}
fn string_last(int a, int b, string text) {
    return a + b + sh_string_length(text);
}
print(byte_len("abc"));
print(equal_abi("abi"));
print(equal_abi("no"));
print(string_first("abc", 2, 3));
print(string_middle(4, "xyz", 5));
print(string_last(6, 7, "ab"));
'@
    [IO.File]::WriteAllText($sourcePath,$source+$nl,$utf8)
    & $compiler -Source $sourcePath -Output $outputPath
    if(-not(Test-Path -LiteralPath $outputPath -PathType Leaf)){throw 'Compiler did not produce the ABI test executable.'}
    Record-Result -Name 'Typed string/integer function signatures compile' -Passed $true

    & $verifier -Path $outputPath
    Record-Result -Name 'Generated PE passes SharnouPEVerify' -Passed $true

    $lines=@(& $outputPath 2>&1)
    $exit=$LASTEXITCODE
    $actual=(($lines|ForEach-Object{[string]$_})-join $nl).TrimEnd([char[]]@([char]13,[char]10))
    $expected=@('3','1','0','8','12','15') -join $nl
    if($exit -ne 0){throw ('ABI test executable returned '+$exit+'; output=['+$actual+']')}
    if (-not [string]::Equals($actual,$expected,[StringComparison]::Ordinal)) {throw ('Runtime ABI output mismatch. Expected ['+$expected+'], received ['+$actual+'].')}
    Record-Result -Name 'Runtime verifies 64-bit string pointer and byte-length marshalling in RCX/RDX, RDX/R8, and R8/R9 placements' -Passed $true

    $image=[IO.File]::ReadAllBytes($outputPath)
    $text=Get-TextSection -Bytes $image
    $shadowFound=$false
    $start=$text.Offset;$end=$text.Offset+$text.Size
    for($i=$start;$i -le ($end-13);$i++){
        if($image[$i] -eq 0x48 -and $image[$i+1] -eq 0x83 -and $image[$i+2] -eq 0xEC -and $image[$i+3] -eq 0x20 -and
           $image[$i+4] -eq 0xE8 -and
           $image[$i+9] -eq 0x48 -and $image[$i+10] -eq 0x83 -and $image[$i+11] -eq 0xC4 -and $image[$i+12] -eq 0x20){
            $shadowFound=$true;break
        }
    }
    if(-not $shadowFound){throw 'Internal Win64 calls did not reserve and restore the 32-byte home/shadow space.'}
    Record-Result -Name 'Internal Win64 call reserves and restores the 32-byte home area' -Passed $true
}catch{
    Record-Result -Name 'Positive pointer/length ABI qualification' -Passed $false -Detail $_.Exception.Message
}

$negativeCases=@(
 [pscustomobject]@{Name='typed Integer parameter rejects a String argument';Source='fn echo(int value) { return value; } print(echo("text"));'},
 [pscustomobject]@{Name='typed String parameter rejects an Integer argument';Source='fn length(string value) { return sh_string_length(value); } print(length(7));'},
 [pscustomobject]@{Name='legacy untyped parameter remains Integer';Source='fn echo(value) { return value; } print(echo("text"));'},
 [pscustomobject]@{Name='String pointer and length count as two register slots';Source='fn too_many(string text, int a, int b, int c) { return 0; } print(too_many("x",1,2,3));'},
 [pscustomobject]@{Name='duplicate typed parameter names are rejected';Source='fn duplicate(string value, int value) { return 0; } print(duplicate("x",1));'},
 [pscustomobject]@{Name='String type token requires a following identifier';Source='fn malformed(string) { return 0; } print(malformed("x"));'},
 [pscustomobject]@{Name='explicit Integer type token requires a following identifier';Source='fn malformed(int) { return 0; } print(malformed(1));'}
)
foreach($case in $negativeCases){Invoke-NegativeSource -Name $case.Name -Source $case.Source}

$expectedTotal=11
$actualTotal=$script:passed+$script:failed
Write-Host ('String pointer/length ABI tests: '+$script:passed+' passed, '+$script:failed+' failed, '+$actualTotal+' total.')
if($actualTotal -ne $expectedTotal){throw ('ABI test accounting mismatch: expected '+$expectedTotal+' test records; got '+$actualTotal+'.')}

function Get-FileSha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    $stream=[IO.File]::OpenRead($Path)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose();$stream.Dispose()}
}
if($script:failed -ne 0){throw 'One or more typed string pointer/length ABI tests failed.'}
$evidencePath=Join-Path $build 'abi-qualification-evidence.json'
$headAtEvidence = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $headAtEvidence -cne $sourceHeadSha) { throw 'The source checkout changed during evidence generation.' }
$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.E3.6.4.INTERNAL_WIN64_STRING_POINTER_LENGTH_ABI_EVIDENCE'
    schema_version='1.0.0'
    repository='Sharnou/Sharnou-Compiler'
    branch=$sourceBranch
    source_head_sha=$sourceHeadSha
    workflow_event_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    disposition='PASS_INTERNAL_WIN64_ABI_SCOPE_ONLY'
    test_count=$actualTotal
    passed=$script:passed
    failed=$script:failed
    compiler_script_path='Stage0/SharnouCompiler.ps1'
    compiler_script_sha256=(Get-FileSha256 -Path $compiler)
    verifier_path='Tools/SharnouPEVerify.ps1'
    verifier_sha256=(Get-FileSha256 -Path $verifier)
    abi_test_path='Tests/Test-StringPointerLengthAbi.ps1'
    abi_test_sha256=(Get-FileSha256 -Path $PSCommandPath)
    input_fixture_sha256=(Get-FileSha256 -Path $sourcePath)
    generated_pe_sha256=(Get-FileSha256 -Path $outputPath)
    generated_pe_byte_length=[int64](Get-Item -LiteralPath $outputPath).Length
    runtime_output=@('3','1','0','8','12','15')
    validated_cases=@(
        'Typed integer/string parameter compatibility and rejection',
        'String pointer and byte-length GP register placement RCX/RDX, RDX/R8, R8/R9',
        '64-bit pointer dereference through sh_string_equal',
        'Windows x64 32-byte home/shadow area reservation and restoration',
        'Four-GP-register-slot limit and malformed signature diagnostics'
    )
    excluded_from_this_qualification=@(
        'Externally exported C ABI entrypoints',
        'Fifth and later stack-passed arguments',
        'Variadic functions',
        'Floating-point/vector argument ABI',
        'Exception and unwind interoperability',
        'Decoder A/B semantics and physical-read boundaries'
    )
    raw_vendor_sources_used=$false
    decoder_implementation_started=$false
    corpus_vectors_created=$false
    note='Metadata-only exact-head evidence. The generated PE is hashed but is not uploaded by the workflow. Qualification applies only to the internal four-GP-slot string pointer/length calling convention exercised by this fixture.'
}
$json=$evidence|ConvertTo-Json -Depth 12
[IO.File]::WriteAllText($evidencePath,($json+[Environment]::NewLine),(New-Object System.Text.UTF8Encoding($false)))
Write-Host ('ABI evidence manifest: PASS; generated PE bytes=' + $evidence.generated_pe_byte_length + '; SHA-256=' + $evidence.generated_pe_sha256)

) { throw 'Could not resolve the exact checked-out source commit.' }
foreach ($expectedHead in @($env:SHARNOU_EXACT_HEAD_SHA, $env:EXPECTED_SOURCE_SHA)) {
    if (-not [string]::IsNullOrWhiteSpace($expectedHead) -and $sourceHeadSha -cne $expectedHead.Trim().ToLowerInvariant()) {
        throw 'The evidence test checkout does not match the required exact source SHA.'
    }
}
$sourceBranch = if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)) { $env:GITHUB_HEAD_REF } elseif (-not [string]::IsNullOrWhiteSpace($env:GITHUB_REF_NAME)) { $env:GITHUB_REF_NAME } else { (git -C $repoRoot branch --show-current).Trim() }
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$build=Join-Path $repoRoot 'Build\StringPointerLengthAbi'
$sourcePath=Join-Path $build 'StringPointerLengthAbi.sharnou'
$outputPath=Join-Path $build 'StringPointerLengthAbi.exe'
$utf8=New-Object System.Text.UTF8Encoding($false)
$nl=[string][char]10
$script:passed=0
$script:failed=0

function Record-Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Find-BytePattern {
    param([byte[]]$Bytes,[int]$Start,[int]$Length,[byte[]]$Pattern)
    if($Pattern.Length -eq 0 -or $Length -lt $Pattern.Length){return $false}
    $last=$Start+$Length-$Pattern.Length
    for($i=$Start;$i -le $last;$i++){
        $same=$true
        for($j=0;$j -lt $Pattern.Length;$j++){
            if($Bytes[$i+$j] -ne $Pattern[$j]){$same=$false;break}
        }
        if($same){return $true}
    }
    return $false
}
function Get-TextSection {
    param([byte[]]$Bytes)
    if($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A){throw 'Output is not an MZ image.'}
    $pe=[BitConverter]::ToInt32($Bytes,0x3C)
    if($pe -lt 0 -or ($pe+24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45){throw 'PE header is invalid.'}
    $count=[BitConverter]::ToUInt16($Bytes,$pe+6)
    $optional=[BitConverter]::ToUInt16($Bytes,$pe+20)
    $table=$pe+24+$optional
    for($i=0;$i -lt $count;$i++){
        $h=$table+($i*40)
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
function Invoke-NegativeSource {
    param([string]$Name,[string]$Source)
    $sourceFile=Join-Path $build ('negative-'+[Guid]::NewGuid().ToString('N')+'.sharnou')
    $exeFile=[IO.Path]::ChangeExtension($sourceFile,'.exe')
    $diagnostic=''
    $compiled=$false
    try{
        [IO.File]::WriteAllText($sourceFile,$Source+$nl,$utf8)
        try{& $compiler -Source $sourceFile -Output $exeFile;$compiled=$true}
        catch{$diagnostic=[string]$_.Exception.Message}
        if($compiled){throw 'Compiler accepted invalid typed-parameter source.'}
        if($diagnostic -notmatch '(?i)line\s+\d+,\s*column\s+\d+'){throw ('Missing line/column diagnostic: '+$diagnostic)}
        if(Test-Path -LiteralPath $exeFile){throw 'Failed compilation left an executable behind.'}
        Record-Result -Name $Name -Passed $true
    }catch{Record-Result -Name $Name -Passed $false -Detail $_.Exception.Message}
    finally{
        if(Test-Path -LiteralPath $sourceFile){Remove-Item -LiteralPath $sourceFile -Force}
        if(Test-Path -LiteralPath $exeFile){Remove-Item -LiteralPath $exeFile -Force}
    }
}

try{
    if(-not(Test-Path -LiteralPath $compiler -PathType Leaf)){throw "Compiler script missing: $compiler"}
    if(-not(Test-Path -LiteralPath $verifier -PathType Leaf)){throw "PE verifier missing: $verifier"}
    New-Item -ItemType Directory -Path $build -Force|Out-Null
    if(Test-Path -LiteralPath $outputPath){Remove-Item -LiteralPath $outputPath -Force}

    $source=@'
fn byte_len(string text) {
    return sh_string_length(text);
}
fn equal_abi(string text) {
    return sh_string_equal(text, "abi");
}
fn string_first(string text, int a, int b) {
    return sh_string_length(text) + a + b;
}
fn string_middle(int a, string text, int b) {
    return a + sh_string_length(text) + b;
}
fn string_last(int a, int b, string text) {
    return a + b + sh_string_length(text);
}
print(byte_len("abc"));
print(equal_abi("abi"));
print(equal_abi("no"));
print(string_first("abc", 2, 3));
print(string_middle(4, "xyz", 5));
print(string_last(6, 7, "ab"));
'@
    [IO.File]::WriteAllText($sourcePath,$source+$nl,$utf8)
    & $compiler -Source $sourcePath -Output $outputPath
    if(-not(Test-Path -LiteralPath $outputPath -PathType Leaf)){throw 'Compiler did not produce the ABI test executable.'}
    Record-Result -Name 'Typed string/integer function signatures compile' -Passed $true

    & $verifier -Path $outputPath
    Record-Result -Name 'Generated PE passes SharnouPEVerify' -Passed $true

    $lines=@(& $outputPath 2>&1)
    $exit=$LASTEXITCODE
    $actual=(($lines|ForEach-Object{[string]$_})-join $nl).TrimEnd([char[]]@([char]13,[char]10))
    $expected=@('3','1','0','8','12','15') -join $nl
    if($exit -ne 0){throw ('ABI test executable returned '+$exit+'; output=['+$actual+']')}
    if (-not [string]::Equals($actual,$expected,[StringComparison]::Ordinal)) {throw ('Runtime ABI output mismatch. Expected ['+$expected+'], received ['+$actual+'].')}
    Record-Result -Name 'Runtime verifies 64-bit string pointer and byte-length marshalling in RCX/RDX, RDX/R8, and R8/R9 placements' -Passed $true

    $image=[IO.File]::ReadAllBytes($outputPath)
    $text=Get-TextSection -Bytes $image
    $shadowFound=$false
    $start=$text.Offset;$end=$text.Offset+$text.Size
    for($i=$start;$i -le ($end-13);$i++){
        if($image[$i] -eq 0x48 -and $image[$i+1] -eq 0x83 -and $image[$i+2] -eq 0xEC -and $image[$i+3] -eq 0x20 -and
           $image[$i+4] -eq 0xE8 -and
           $image[$i+9] -eq 0x48 -and $image[$i+10] -eq 0x83 -and $image[$i+11] -eq 0xC4 -and $image[$i+12] -eq 0x20){
            $shadowFound=$true;break
        }
    }
    if(-not $shadowFound){throw 'Internal Win64 calls did not reserve and restore the 32-byte home/shadow space.'}
    Record-Result -Name 'Internal Win64 call reserves and restores the 32-byte home area' -Passed $true
}catch{
    Record-Result -Name 'Positive pointer/length ABI qualification' -Passed $false -Detail $_.Exception.Message
}

$negativeCases=@(
 [pscustomobject]@{Name='typed Integer parameter rejects a String argument';Source='fn echo(int value) { return value; } print(echo("text"));'},
 [pscustomobject]@{Name='typed String parameter rejects an Integer argument';Source='fn length(string value) { return sh_string_length(value); } print(length(7));'},
 [pscustomobject]@{Name='legacy untyped parameter remains Integer';Source='fn echo(value) { return value; } print(echo("text"));'},
 [pscustomobject]@{Name='String pointer and length count as two register slots';Source='fn too_many(string text, int a, int b, int c) { return 0; } print(too_many("x",1,2,3));'},
 [pscustomobject]@{Name='duplicate typed parameter names are rejected';Source='fn duplicate(string value, int value) { return 0; } print(duplicate("x",1));'},
 [pscustomobject]@{Name='String type token requires a following identifier';Source='fn malformed(string) { return 0; } print(malformed("x"));'},
 [pscustomobject]@{Name='explicit Integer type token requires a following identifier';Source='fn malformed(int) { return 0; } print(malformed(1));'}
)
foreach($case in $negativeCases){Invoke-NegativeSource -Name $case.Name -Source $case.Source}

$expectedTotal=11
$actualTotal=$script:passed+$script:failed
Write-Host ('String pointer/length ABI tests: '+$script:passed+' passed, '+$script:failed+' failed, '+$actualTotal+' total.')
if($actualTotal -ne $expectedTotal){throw ('ABI test accounting mismatch: expected '+$expectedTotal+' test records; got '+$actualTotal+'.')}

function Get-FileSha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    $stream=[IO.File]::OpenRead($Path)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose();$stream.Dispose()}
}
if($script:failed -ne 0){throw 'One or more typed string pointer/length ABI tests failed.'}
$evidencePath=Join-Path $build 'abi-qualification-evidence.json'
$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.E3.6.4.INTERNAL_WIN64_STRING_POINTER_LENGTH_ABI_EVIDENCE'
    schema_version='1.0.0'
    repository='Sharnou/Sharnou-Compiler'
    branch='audit/h4-e36-2-decoder-contract'
    source_head_sha=[string]$env:GITHUB_SHA
    workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    disposition='PASS_INTERNAL_WIN64_ABI_SCOPE_ONLY'
    test_count=$actualTotal
    passed=$script:passed
    failed=$script:failed
    compiler_script_path='Stage0/SharnouCompiler.ps1'
    compiler_script_sha256=(Get-FileSha256 -Path $compiler)
    verifier_path='Tools/SharnouPEVerify.ps1'
    verifier_sha256=(Get-FileSha256 -Path $verifier)
    abi_test_path='Tests/Test-StringPointerLengthAbi.ps1'
    abi_test_sha256=(Get-FileSha256 -Path $PSCommandPath)
    input_fixture_sha256=(Get-FileSha256 -Path $sourcePath)
    generated_pe_sha256=(Get-FileSha256 -Path $outputPath)
    generated_pe_byte_length=[int64](Get-Item -LiteralPath $outputPath).Length
    runtime_output=@('3','1','0','8','12','15')
    validated_cases=@(
        'Typed integer/string parameter compatibility and rejection',
        'String pointer and byte-length GP register placement RCX/RDX, RDX/R8, R8/R9',
        '64-bit pointer dereference through sh_string_equal',
        'Windows x64 32-byte home/shadow area reservation and restoration',
        'Four-GP-register-slot limit and malformed signature diagnostics'
    )
    excluded_from_this_qualification=@(
        'Externally exported C ABI entrypoints',
        'Fifth and later stack-passed arguments',
        'Variadic functions',
        'Floating-point/vector argument ABI',
        'Exception and unwind interoperability',
        'Decoder A/B semantics and physical-read boundaries'
    )
    raw_vendor_sources_used=$false
    decoder_implementation_started=$false
    corpus_vectors_created=$false
    note='Metadata-only exact-head evidence. The generated PE is hashed but is not uploaded by the workflow. Qualification applies only to the internal four-GP-slot string pointer/length calling convention exercised by this fixture.'
}
$json=$evidence|ConvertTo-Json -Depth 12
[IO.File]::WriteAllText($evidencePath,($json+[Environment]::NewLine),(New-Object System.Text.UTF8Encoding($false)))
Write-Host ('ABI evidence manifest: PASS; generated PE bytes=' + $evidence.generated_pe_byte_length + '; SHA-256=' + $evidence.generated_pe_sha256)

