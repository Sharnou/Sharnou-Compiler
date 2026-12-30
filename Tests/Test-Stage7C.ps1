[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$compilerPath = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifierPath = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$exampleRoot = Join-Path $repoRoot 'Examples\Stage7C'
$buildRoot = Join-Path $repoRoot 'Build\Stage7CEvidence'
$encoding = [System.Text.UTF8Encoding]::new($false)
$nl = [string][char]10
if (Test-Path -LiteralPath $buildRoot) { Remove-Item -LiteralPath $buildRoot -Recurse -Force }
$null = New-Item -ItemType Directory -Path $buildRoot -Force
$script:Passed = 0
$script:Failed = 0
$script:Evidence = [System.Collections.Generic.List[object]]::new()

function Record-Stage7C {
    param([string] $Name, [bool] $Pass, [string] $Detail = '')
    if ($Pass) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red }
}
function Invoke-Compile {
    param([string] $Source, [string] $Output)
    & $compilerPath -Source $Source -Output $Output
    if (-not (Test-Path -LiteralPath $Output -PathType Leaf)) { throw 'Compiler did not produce a PE executable.' }
    & $verifierPath -Path $Output
}
function Invoke-Positive {
    param([object] $Case, [int] $Index)
    $source = Join-Path $exampleRoot $Case.File
    $exe = Join-Path $buildRoot ("positive-{0:D2}.exe" -f $Index)
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Missing standalone example $source" }
    Invoke-Compile -Source $source -Output $exe
    $lines = @(& $exe 2>&1); $code = $LASTEXITCODE
    $actual = (($lines | ForEach-Object { [string]$_ }) -join $nl).TrimEnd([char[]]@([char]13,[char]10))
    if ($code -ne 0) { throw "Runtime exit=$code output=[$actual]." }
    if (-not [string]::Equals($actual,[string]$Case.Expected,[StringComparison]::Ordinal)) { throw "Expected [$($Case.Expected)], received [$actual]." }
    $script:Evidence.Add([pscustomobject]@{ name=$Case.File; path=$exe; sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash })
}
function Invoke-Negative {
    param([object] $Case, [int] $Index)
    $source = Join-Path $buildRoot ("negative-{0:D2}.sharnou" -f $Index)
    $exe = Join-Path $buildRoot ("negative-{0:D2}.exe" -f $Index)
    [IO.File]::WriteAllText($source,[string]$Case.Source + [Environment]::NewLine,$encoding)
    $compiled=$false; $diagnostic=''
    try { & $compilerPath -Source $source -Output $exe; $compiled=$true } catch { $diagnostic=[string]$_.Exception.Message }
    if ($compiled) { throw 'Invalid source was accepted.' }
    if (Test-Path -LiteralPath $exe) { throw 'Rejected source left an executable.' }
    $location="(line $($Case.Line), column $($Case.Column))"
    if ($diagnostic.IndexOf($location,[StringComparison]::Ordinal) -lt 0) { throw "Expected $location, received [$diagnostic]." }
    if ($diagnostic.IndexOf([string]$Case.Fragment,[StringComparison]::OrdinalIgnoreCase) -lt 0) { throw "Expected diagnostic fragment [$($Case.Fragment)], received [$diagnostic]." }
}
function Invoke-RuntimeFailure {
    param([object] $Case, [int] $Index)
    $source=Join-Path $exampleRoot $Case.File
    $exe=Join-Path $buildRoot ("runtime-fail-{0:D2}.exe" -f $Index)
    & $compilerPath -Source $source -Output $exe
    & $verifierPath -Path $exe
    $null=@(& $exe 2>&1); $code=$LASTEXITCODE
    if ($code -ne 1) { throw "Expected controlled runtime failure exit 1; got $code." }
    # GitHub's Windows PowerShell runner propagates the last native process
    # status after a script completes. This non-zero status is the assertion
    # under test, not a failure of the test process itself.
    $global:LASTEXITCODE = 0
}
$positiveCases=@(
    [pscustomobject]@{ Name='Int8/Int16/Int32 signed extrema'; File='01-SignedWidths.sharnou'; Expected=('-128'+$nl+'127'+$nl+'-32768'+$nl+'32767'+$nl+'-2147483648'+$nl+'2147483647') },
    [pscustomobject]@{ Name='UInt8/Byte/UInt16/UInt32 unsigned maxima'; File='02-UnsignedWidths.sharnou'; Expected=('255'+$nl+'255'+$nl+'65535'+$nl+'4294967295') },
    [pscustomobject]@{ Name='Int64 signed boundaries'; File='03-Int64Boundaries.sharnou'; Expected=('9223372036854775807'+$nl+'-9223372036854775808'+$nl+'-1'+$nl+'0') },
    [pscustomobject]@{ Name='UInt64 maximum'; File='04-UInt64Maximum.sharnou'; Expected='18446744073709551615' },
    [pscustomobject]@{ Name='checked and truncating casts plus sign extension'; File='05-CheckedAndTruncatingCasts.sharnou'; Expected=('255'+$nl+'-1'+$nl+'-1') },
    [pscustomobject]@{ Name='Int64 arithmetic'; File='06-Int64Arithmetic.sharnou'; Expected=('7000000000'+$nl+'6000000000') },
    [pscustomobject]@{ Name='64-bit register argument and return'; File='07-Int64FunctionRegisterArgs.sharnou'; Expected='12000000000' },
    [pscustomobject]@{ Name='64-bit fifth stack argument'; File='08-Int64FunctionStackArgs.sharnou'; Expected='9000000001' },
    [pscustomobject]@{ Name='signed and unsigned comparisons'; File='09-SignedUnsignedComparisons.sharnou'; Expected=('1'+$nl+'1') },
    [pscustomobject]@{ Name='Byte array allocate, write, read, and len'; File='11-ByteArrayReadWrite.sharnou'; Expected=('4'+$nl+'65'+$nl+'90'+$nl+'0') },
    [pscustomobject]@{ Name='Int64 array allocate, write, read, and len'; File='12-Int64ArrayReadWrite.sharnou'; Expected=('2'+$nl+'5000000000'+$nl+'-7000000000') },
    [pscustomobject]@{ Name='String concatenation, indexing, char_at, substring'; File='13-StringOperations.sharnou'; Expected=('Sharnou Compiler'+$nl+'16'+$nl+'83'+$nl+'104'+$nl+'Sharnou') },
    [pscustomobject]@{ Name='Win32 file write/read round-trip'; File='14-FileReadWriteRoundTrip.sharnou'; Expected=('13'+$nl+'hello stage7c'+$nl+'13') },
    [pscustomobject]@{ Name='Win32 GetCommandLineA helper'; File='15-CommandLine.sharnou'; Expected='1' },
    [pscustomobject]@{ Name='struct natural alignment, padding and sizeof/offsetof'; File='16-StructLayout.sharnou'; Expected=('24'+$nl+'0'+$nl+'8'+$nl+'16'+$nl+'20'+$nl+'-7'+$nl+'9000000001'+$nl+'1234'+$nl+'1'+$nl+'0'+$nl+'0'+$nl+'0'+$nl+'0'+$nl+'9000000001'+$nl+'77') },
    [pscustomobject]@{ Name='nested struct layout and field reads'; File='17-NestedStructs.sharnou'; Expected=('8'+$nl+'24'+$nl+'4'+$nl+'16'+$nl+'41'+$nl+'9001'+$nl+'7000000000') },
    [pscustomobject]@{ Name='primitive and nested struct field mutation'; File='18-StructFieldMutation.sharnou'; Expected=('99'+$nl+'17'+$nl+'12345'+$nl+'1') },
    [pscustomobject]@{ Name='internal by-reference struct argument'; File='19-StructArgumentByReference.sharnou'; Expected=('40'+$nl+'13'+$nl+'27') },
    [pscustomobject]@{ Name='internal struct return through hidden sret pointer'; File='20-StructReturnByHiddenSret.sharnou'; Expected=('7'+$nl+'8'+$nl+'9'+$nl+'2') },
    [pscustomobject]@{ Name='typed Ptr<Int32> read/write and address-of local'; File='21-TypedPointerPrimitive.sharnou'; Expected=('10'+$nl+'42'+$nl+'42') },
    [pscustomobject]@{ Name='typed Ptr<Struct> field read/write through arrow and dereference'; File='22-TypedPointerStruct.sharnou'; Expected=('35'+$nl+'47'+$nl+'35') },
    [pscustomobject]@{ Name='Slice<T> creation, sub-slicing, length, indexing and mutation'; File='23-BoundsCheckedSlices.sharnou'; Expected=('5'+$nl+'3'+$nl+'20'+$nl+'40'+$nl+'333') },
    [pscustomobject]@{ Name='valid pointer borrow contained within inner lexical scope'; File='24-LexicalPointerBorrow.sharnou'; Expected=('12'+$nl+'12') },
    [pscustomobject]@{ Name='owned heap buffer moved into another binding and callee'; File='25-OwnershipMoveTransfer.sharnou'; Expected='13' },
    [pscustomobject]@{ Name='owned heap buffer and slice transferred through hidden sret return'; File='26-SliceReturnTransfer.sharnou'; Expected=('2'+$nl+'20'+$nl+'30') },
    [pscustomobject]@{ Name='slice(array,start,end) factory overload'; File='30-SliceFactoryFunction.sharnou'; Expected=('2'+$nl+'20'+$nl+'30') },
    [pscustomobject]@{ Name='Ptr<Boolean> and Ptr<Integer> read/write'; File='31-TypedPointerBoolean.sharnou'; Expected=('1'+$nl+'0'+$nl+'9') },
    [pscustomobject]@{ Name='address-of struct field and typed scalar dereference'; File='32-StructFieldPointer.sharnou'; Expected=('12'+$nl+'33') },
    [pscustomobject]@{ Name='heap-array element pointer borrow ends at lexical scope'; File='33-HeapArrayPointerBorrow.sharnou'; Expected=('65'+$nl+'66'+$nl+'67') }
)
$negativeCases=@(
    [pscustomobject]@{ Name='cast to Boolean rejected'; Source='let invalid = 1 as Boolean;'; Line=1; Column=17; Fragment='numeric primitive' },
    [pscustomobject]@{ Name='mixed-width arithmetic rejected'; Source='let invalid = 1 as Int8 + 1 as Int16;'; Line=1; Column=25; Fragment='matching numeric primitive' },
    [pscustomobject]@{ Name='mixed signed and unsigned comparison rejected'; Source='let invalid = 1 as Int8 < 1 as UInt8;'; Line=1; Column=25; Fragment='matching Integer or Boolean' },
    [pscustomobject]@{ Name='checked constant cast overflow rejected'; Source='let invalid = 128 as Int8;'; Line=1; Column=19; Fragment='out of range' },
    [pscustomobject]@{ Name='negative to unsigned checked cast rejected'; Source='let invalid = (-1) as UInt8;'; Line=1; Column=20; Fragment='out of range' },
    [pscustomobject]@{ Name='unknown primitive name rejected'; Source='let invalid: Float64 = 1;'; Line=1; Column=14; Fragment='Unknown primitive type' },
    [pscustomobject]@{ Name='invalid arithmetic on Boolean rejected'; Source='let invalid = true + false;'; Line=1; Column=20; Fragment='matching numeric primitive' },
    [pscustomobject]@{ Name='recursive struct layout rejected'; Source=('struct Node {'+$nl+'    next: Node;'+$nl+'}'+$nl+'let done = 0;'); Line=2; Column=11; Fragment='Recursive struct' },
    [pscustomobject]@{ Name='duplicate struct field rejected'; Source=('struct Duplicate {'+$nl+'    value: Int32;'+$nl+'    value: Int64;'+$nl+'}'+$nl+'let done = 0;'); Line=3; Column=5; Fragment='Duplicate field' },
    [pscustomobject]@{ Name='unknown struct field rejected'; Source=('struct Point {'+$nl+'    x: Int32;'+$nl+'}'+$nl+'let point: Point = Point {};'+$nl+'print(point.missing);'); Line=5; Column=13; Fragment='Unknown field' },
    [pscustomobject]@{ Name='struct field type mismatch rejected'; Source=('struct Point { x: Int32; }'+$nl+'let point: Point = Point {};'+$nl+'point.x = true;'); Line=3; Column=11; Fragment='Struct field assignment requires Int32' },
    [pscustomobject]@{ Name='struct rejected at external Win64 ABI boundary'; Source=('struct Payload { value: Int32; }'+$nl+'let payload: Payload = Payload {};'+$nl+'let result = sh_string_length(payload);'); Line=3; Column=31; Fragment='external/native Win64 ABI boundary' },
    [pscustomobject]@{ Name='address-of rvalue rejected'; Source='let pointer: Ptr<Int32> = &(42 as Int32);'; Line=1; Column=27; Fragment='Address-of requires an addressable' },
    [pscustomobject]@{ Name='mismatched typed pointer assignment rejected'; Source=('let value: Int32 = 4 as Int32;'+$nl+'let pointer: Ptr<Int32> = &value;'+$nl+'let wrong: Ptr<UInt8> = pointer;'); Line=3; Column=25; Fragment='Pointer type mismatch' },
    [pscustomobject]@{ Name='stack-local pointer return escape rejected'; Source=('fn escape(): Ptr<Int32> {'+$nl+'    let local: Int32 = 7 as Int32;'+$nl+'    let pointer: Ptr<Int32> = &local;'+$nl+'    return pointer;'+$nl+'}'); Line=4; Column=12; Fragment='escapes stack-local' },
    [pscustomobject]@{ Name='borrowed slice parameter return escape rejected'; Source=('fn escapeSlice(source: Slice<UInt8>): Slice<UInt8> {'+$nl+'    return source;'+$nl+'}'); Line=2; Column=12; Fragment='escapes stack-local' },
    [pscustomobject]@{ Name='inner lexical block pointer escape rejected'; Source=('let outer: Ptr<Int32> = null;'+$nl+'if (true) {'+$nl+'    let inner: Int32 = 8 as Int32;'+$nl+'    outer = &inner;'+$nl+'}'); Line=4; Column=13; Fragment='escapes stack-local' },
    [pscustomobject]@{ Name='owned buffer use-after-move rejected'; Source=('let source: Byte[] = new Byte[2];'+$nl+'let moved: Byte[] = source;'+$nl+'print(len(source));'); Line=3; Column=11; Fragment='was moved' },
    [pscustomobject]@{ Name='owned array mutation while slice borrow is live rejected'; Source=('let data: Byte[] = new Byte[3];'+$nl+'let view: Slice<UInt8> = data[0..2];'+$nl+'data[0] = 9 as UInt8;'); Line=3; Column=1; Fragment='cannot be mutated or moved while' },
    [pscustomobject]@{ Name='owned array move while slice borrow is live rejected'; Source=('let data: Byte[] = new Byte[3];'+$nl+'let view: Slice<UInt8> = data[0..2];'+$nl+'let moved: Byte[] = data;'); Line=3; Column=21; Fragment='cannot be mutated or moved while' },
    [pscustomobject]@{ Name='dereference of a non-pointer rejected'; Source=('let value: Int32 = 4 as Int32;'+$nl+'let bad = *value;'); Line=2; Column=11; Fragment='Pointer dereference requires Ptr<T>' },
    [pscustomobject]@{ Name='raw pointer arithmetic rejected'; Source=('let scalar: Int32 = 4 as Int32;'+$nl+'let pointer: Ptr<Int32> = &scalar;'+$nl+'let offset = pointer + (1 as Int32);'); Line=3; Column=22; Fragment='requires matching numeric primitive' },
    [pscustomobject]@{ Name='typed pointer dereference result mismatch rejected'; Source=('let byte: UInt8 = 5 as UInt8;'+$nl+'let pointer: Ptr<UInt8> = &byte;'+$nl+'let value: Int32 = *pointer;'); Line=3; Column=20; Fragment='does not match explicitly declared Int32' },
    [pscustomobject]@{ Name='owned array mutation while Ptr<T> borrow is live rejected'; Source=('let data: Byte[] = new Byte[3];'+$nl+'let pointer: Ptr<UInt8> = &data[0];'+$nl+'data[0] = 9 as UInt8;'); Line=3; Column=1; Fragment='cannot be mutated or moved while' },
    [pscustomobject]@{ Name='owned array move while Ptr<T> borrow is live rejected'; Source=('let data: Byte[] = new Byte[3];'+$nl+'let pointer: Ptr<UInt8> = &data[0];'+$nl+'let moved: Byte[] = data;'); Line=3; Column=21; Fragment='cannot be mutated or moved while' },
    [pscustomobject]@{ Name='owned buffer use-after-move after callee transfer rejected'; Source=('fn consume(items: Byte[]): Int32 {'+$nl+'    return len(items) as Int32;'+$nl+'}'+$nl+'let source: Byte[] = new Byte[2];'+$nl+'let count: Int32 = consume(source);'+$nl+'print(len(source));'); Line=6; Column=11; Fragment='was moved' }
)
$runtimeCases=@(
    [pscustomobject]@{File='10-CheckedCastRuntimeFailure.sharnou';Name='dynamic checked narrowing fails closed'},
    [pscustomobject]@{File='16-ArrayBoundsRuntimeFailure.sharnou';Name='array index bounds check fails closed'},
    [pscustomobject]@{File='27-NullPointerRuntimeFailure.sharnou';Name='null pointer dereference fails closed'},
    [pscustomobject]@{File='28-SliceCreationBoundsRuntimeFailure.sharnou';Name='slice creation rejects end greater than source length'},
    [pscustomobject]@{File='29-SliceIndexBoundsRuntimeFailure.sharnou';Name='slice indexing rejects index equal to length'},
    [pscustomobject]@{File='34-SliceNegativeStartRuntimeFailure.sharnou';Name='slice creation rejects negative start'},
    [pscustomobject]@{File='35-SliceNegativeEndRuntimeFailure.sharnou';Name='slice creation rejects negative end'},
    [pscustomobject]@{File='36-SliceStartAfterEndRuntimeFailure.sharnou';Name='slice creation rejects start greater than end'},
    [pscustomobject]@{File='37-SliceNegativeIndexRuntimeFailure.sharnou';Name='slice indexing rejects negative index'},
    [pscustomobject]@{File='38-NullPointerWriteRuntimeFailure.sharnou';Name='null pointer dereference write fails closed'}
)
Write-Host '=== Stage 7C primitives, structs, typed pointers, slices and ownership ==='
for($i=0;$i -lt $positiveCases.Count;$i++){try{Invoke-Positive -Case $positiveCases[$i] -Index ($i+1);Record-Stage7C -Name $positiveCases[$i].Name -Pass $true}catch{Record-Stage7C -Name $positiveCases[$i].Name -Pass $false -Detail ($_.Exception.Message+' [trace: '+$_.ScriptStackTrace+']')}}
Write-Host '=== Stage 7C source-located negative tests ==='
for($i=0;$i -lt $negativeCases.Count;$i++){try{Invoke-Negative -Case $negativeCases[$i] -Index ($i+1);Record-Stage7C -Name $negativeCases[$i].Name -Pass $true}catch{Record-Stage7C -Name $negativeCases[$i].Name -Pass $false -Detail $_.Exception.Message}}
Write-Host '=== Stage 7C runtime-fail-closed tests ==='
for($i=0;$i -lt $runtimeCases.Count;$i++){try{Invoke-RuntimeFailure -Case $runtimeCases[$i] -Index ($i+1);Record-Stage7C -Name $runtimeCases[$i].Name -Pass $true}catch{Record-Stage7C -Name $runtimeCases[$i].Name -Pass $false -Detail $_.Exception.Message}}
try{
    $probe=Join-Path $exampleRoot '04-UInt64Maximum.sharnou'
    $probeExe=Join-Path $buildRoot 'pe-machine-code-probe.exe'
    & $compilerPath -Source $probe -Output $probeExe
    $bytes=[IO.File]::ReadAllBytes($probeExe)
    $pe=[BitConverter]::ToInt32($bytes,0x3C); $machine=[BitConverter]::ToUInt16($bytes,$pe+4); $sections=[BitConverter]::ToUInt16($bytes,$pe+6); $magic=[BitConverter]::ToUInt16($bytes,$pe+24)
    if($machine -ne 0x8664){throw ('Expected AMD64 machine 0x8664, got 0x{0:X4}.' -f $machine)}
    if($magic -ne 0x20B){throw ('Expected PE32+ optional header 0x20B, got 0x{0:X4}.' -f $magic)}
    if($sections -ne 6){throw "Expected six PE sections, got $sections."}
    $names=for($i=0;$i -lt $sections;$i++){[Text.Encoding]::ASCII.GetString($bytes,$pe+24+[BitConverter]::ToUInt16($bytes,$pe+20)+($i*40),8).Trim([char]0)}
    if(($names -join ',') -cne '.text,.rdata,.idata,.reloc,.pdata,.xdata'){throw "Unexpected section list: $($names -join ',')."}
    Record-Stage7C -Name 'AMD64 PE32+ retains exact six-section image layout' -Pass $true
}catch{Record-Stage7C -Name 'AMD64 PE32+ retains exact six-section image layout' -Pass $false -Detail $_.Exception.Message}
try{
    $probeExe=Join-Path $buildRoot 'pe-machine-code-probe.exe'
    $bytes=[IO.File]::ReadAllBytes($probeExe)
    $pe=[BitConverter]::ToInt32($bytes,0x3C);$opt=$pe+24
    $exceptionRva=[BitConverter]::ToUInt32($bytes,$opt+136);$exceptionSize=[BitConverter]::ToUInt32($bytes,$opt+140)
    if($exceptionRva -eq 0 -or $exceptionSize -lt 12 -or ($exceptionSize%12)-ne 0){throw 'Missing x64 RUNTIME_FUNCTION/unwind table.'}
    $textOffset=$null
    $table=$opt+[BitConverter]::ToUInt16($bytes,$pe+20)
    for($i=0;$i -lt 6;$i++){ $h=$table+$i*40;$name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char]0);if($name -eq '.text'){$textOffset=[BitConverter]::ToUInt32($bytes,$h+20);break}}
    if($null -eq $textOffset){throw 'Missing .text raw section.'}
    $slice=$bytes[$textOffset..([Math]::Min($bytes.Length-1,$textOffset+2047))]
    $movRaxImm64=$false;for($i=0;$i -lt ($slice.Length-9);$i++){if($slice[$i]-eq 0x48 -and $slice[$i+1]-eq 0xB8){$movRaxImm64=$true;break}}
    if(-not $movRaxImm64){throw 'No 64-bit immediate load was emitted for the UInt64 boundary fixture.'}
    Record-Stage7C -Name 'UInt64 machine code contains a qword immediate load' -Pass $true
}catch{Record-Stage7C -Name 'UInt64 machine code contains a qword immediate load' -Pass $false -Detail $_.Exception.Message}
try{
    $probeExe=Join-Path $buildRoot 'pe-machine-code-probe.exe'
    $bytes=[IO.File]::ReadAllBytes($probeExe)
    if($bytes.Length -lt 0x400){throw 'PE image is truncated.'}
    & $verifierPath -Path $probeExe
    Record-Stage7C -Name 'Independent PE verifier accepts unwind and stack-probe metadata' -Pass $true
}catch{Record-Stage7C -Name 'Independent PE verifier accepts unwind and stack-probe metadata' -Pass $false -Detail $_.Exception.Message}
try{
    $pointerSource=Join-Path $exampleRoot '21-TypedPointerPrimitive.sharnou'
    $pointerExe=Join-Path $buildRoot 'pointer-null-guard-probe.exe'
    & $compilerPath -Source $pointerSource -Output $pointerExe
    & $verifierPath -Path $pointerExe
    $bytes=[IO.File]::ReadAllBytes($pointerExe);$pe=[BitConverter]::ToInt32($bytes,0x3C);$opt=$pe+24
    $sectionTable=$opt+[BitConverter]::ToUInt16($bytes,$pe+20);$textOffset=$null;$textSize=0
    for($i=0;$i -lt 6;$i++){
        $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char]0)
        if($name -eq '.text'){$textSize=[BitConverter]::ToUInt32($bytes,$h+16);$textOffset=[BitConverter]::ToUInt32($bytes,$h+20);break}
    }
    if($null -eq $textOffset){throw 'Pointer probe PE does not contain .text.'}
    $textEnd=[Math]::Min($bytes.Length-1,[int]($textOffset+$textSize-1));$code=$bytes[[int]$textOffset..$textEnd]
    $guardCount=0
    for($i=0;$i -le ($code.Length-5);$i++){
        if($code[$i]-eq 0x48 -and $code[$i+1]-eq 0x85 -and $code[$i+2]-eq 0xC0 -and $code[$i+3]-eq 0x0F -and $code[$i+4]-eq 0x84){$guardCount++}
    }
    if($guardCount -lt 3){throw "Expected separate null guards for pointer read/write/read; found $guardCount."}
    Record-Stage7C -Name 'Ptr<T> dereference emits a mandatory machine-code null guard' -Pass $true
}catch{Record-Stage7C -Name 'Ptr<T> dereference emits a mandatory machine-code null guard' -Pass $false -Detail $_.Exception.Message}
try{
    $sliceSource=Join-Path $exampleRoot '23-BoundsCheckedSlices.sharnou'
    $sliceExe=Join-Path $buildRoot 'slice-range-guard-probe.exe'
    & $compilerPath -Source $sliceSource -Output $sliceExe
    & $verifierPath -Path $sliceExe
    $bytes=[IO.File]::ReadAllBytes($sliceExe);$pe=[BitConverter]::ToInt32($bytes,0x3C);$opt=$pe+24
    $sectionTable=$opt+[BitConverter]::ToUInt16($bytes,$pe+20);$textOffset=$null;$textSize=0
    for($i=0;$i -lt 6;$i++){
        $h=$sectionTable+($i*40);$name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char]0)
        if($name -eq '.text'){$textSize=[BitConverter]::ToUInt32($bytes,$h+16);$textOffset=[BitConverter]::ToUInt32($bytes,$h+20);break}
    }
    if($null -eq $textOffset){throw 'Slice probe PE does not contain .text.'}
    $textEnd=[Math]::Min($bytes.Length-1,[int]($textOffset+$textSize-1));$code=$bytes[[int]$textOffset..$textEnd]
    $jaCount=0;$jaeCount=0;$jsCount=0
    for($i=0;$i -lt ($code.Length-1);$i++){
        if($code[$i]-eq 0x0F -and $code[$i+1]-eq 0x87){$jaCount++}
        if($code[$i]-eq 0x0F -and $code[$i+1]-eq 0x83){$jaeCount++}
        if($code[$i]-eq 0x0F -and $code[$i+1]-eq 0x88){$jsCount++}
    }
    if($jaCount -lt 2 -or $jaeCount -lt 1 -or $jsCount -lt 4){throw "Expected JA start/end ordering, JAE indexing, and signed-negative guards; observed JA=$jaCount JAE=$jaeCount JS=$jsCount."}
    Record-Stage7C -Name 'Slice creation and indexing emit unsigned machine-code range guards' -Pass $true
}catch{Record-Stage7C -Name 'Slice creation and indexing emit unsigned machine-code range guards' -Pass $false -Detail $_.Exception.Message}

$manifest=[pscustomobject]@{schema='sharnou.stage7c.pointer-slice-ownership.v1';passed=$script:Passed;failed=$script:Failed;total=($script:Passed+$script:Failed);executables=$script:Evidence.ToArray()}
$manifestPath=Join-Path $buildRoot 'stage7c-primitive-evidence.json'
[IO.File]::WriteAllText($manifestPath,($manifest|ConvertTo-Json -Depth 6),$encoding)
Write-Host ("Stage 7C tests: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
if($script:Failed -ne 0){throw 'One or more Stage 7C tests failed.'}
Write-Host 'Stage 7C pointer, slice and ownership test result: PASS' -ForegroundColor Green
# Leave the enclosing Windows PowerShell workflow with a successful native
# process status after the expected non-zero runtime-failure probes.
$global:LASTEXITCODE = 0
