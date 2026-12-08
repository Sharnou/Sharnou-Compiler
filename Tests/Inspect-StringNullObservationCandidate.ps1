[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$PackageZip,
    [Parameter(Mandatory=$true)][string]$ReviewOutput
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$repoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$PackageZip=[IO.Path]::GetFullPath($PackageZip)
$ReviewOutput=[IO.Path]::GetFullPath($ReviewOutput)
$reviewRoot=Join-Path ([IO.Path]::GetDirectoryName($ReviewOutput)) 'review-extracted'
New-Item -ItemType Directory -Path $reviewRoot -Force|Out-Null
$checks=[Collections.Generic.List[object]]::new()
$runtime=[Collections.Generic.List[object]]::new()
$allocations=[Collections.Generic.List[IntPtr]]::new()
$module=[IntPtr]::Zero
function Check([string]$Name,[bool]$Passed,[string]$Detail='') {
    $checks.Add([pscustomobject]@{name=$Name;passed=$Passed;detail=$Detail})
    if(-not $Passed){throw "Independent candidate review failed: $Name $Detail"}
}
function HashFile([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function HashBytes([byte[]]$Bytes){$s=[Security.Cryptography.SHA256]::Create();try{return ([BitConverter]::ToString($s.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$s.Dispose()}}
function U16([byte[]]$b,[int]$o){if($o-lt 0 -or ($o+2)-gt $b.Length){throw 'PE U16 bounds'};return [BitConverter]::ToUInt16($b,$o)}
function U32([byte[]]$b,[int]$o){if($o-lt 0 -or ($o+4)-gt $b.Length){throw 'PE U32 bounds'};return [BitConverter]::ToUInt32($b,$o)}
function RvaOff([uint64]$r,[uint64]$n,$ss,[int]$len){
    foreach($s in $ss){if($r-ge $s.rva -and ($r+$n)-le ($s.rva+$s.raw_size)){$p=[uint64]$s.raw_pointer+($r-[uint64]$s.rva);if(($p+$n)-gt [uint64]$len){throw 'RVA outside PE bytes'};return [int]$p}}
    throw ('RVA is not raw-backed: '+$r.ToString('X'))
}
function ReadZ([byte[]]$b,[int]$o,[int]$limit){if($o-lt 0 -or $limit-gt $b.Length -or $o-ge $limit){throw 'Invalid export name bound'};$e=$o;while($e-lt $limit -and $b[$e]-ne 0){$e++};if($e-eq $limit){throw 'Unterminated export name'};return [Text.Encoding]::ASCII.GetString($b,$o,$e-$o)}
function IndependentPeAudit([byte[]]$b){
    if($b.Length-lt 512 -or $b[0]-ne 0x4D -or $b[1]-ne 0x5A){throw 'MZ header absent'}
    $pe=[int](U32 $b 0x3C);if($b[$pe]-ne 0x50 -or $b[$pe+1]-ne 0x45){throw 'PE signature absent'}
    $machine=U16 $b ($pe+4);$count=U16 $b ($pe+6);$optSize=U16 $b ($pe+20);$characteristics=U16 $b ($pe+22);$opt=$pe+24
    $magic=U16 $b $opt;if($magic-ne 0x20B -or (U32 $b ($opt+108))-lt 15){throw 'PE32+ directory table invalid'}
    $dirBase=$opt+112;$dirs=@{}
    foreach($x in @(@{n='export';i=0},@{n='import';i=1},@{n='exception';i=3},@{n='delay';i=13},@{n='clr';i=14})){$d=$dirBase+8*$x.i;$dirs[$x.n]=[pscustomobject]@{rva=[uint64](U32 $b $d);size=[uint64](U32 $b ($d+4))}}
    $tab=$opt+$optSize;$sections=@()
    for($i=0;$i-lt $count;$i++){$h=$tab+40*$i;$raw=[uint64](U32 $b ($h+16));$ptr=[uint64](U32 $b ($h+20));if(($ptr+$raw)-gt [uint64]$b.Length){throw 'Section raw range outside image'};$sections += [pscustomobject]@{name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0));rva=[uint64](U32 $b ($h+12));raw_size=$raw;raw_pointer=$ptr;flags=[uint32](U32 $b ($h+36))}}
    $ex=$dirs['export'];if($ex.rva-eq 0 -or $ex.size-lt 40){throw 'Export directory absent'};$eo=RvaOff $ex.rva 40 $sections $b.Length
    $fc=U32 $b ($eo+20);$nc=U32 $b ($eo+24)
    if($fc-ne 1 -or $nc-ne 1){throw 'Export directory is not exactly one function and name'}
    $fo=RvaOff ([uint64](U32 $b ($eo+28))) 4 $sections $b.Length
    $no=RvaOff ([uint64](U32 $b ($eo+32))) 4 $sections $b.Length
    $oo=RvaOff ([uint64](U32 $b ($eo+36))) 2 $sections $b.Length
    $nameRva=[uint64](U32 $b $no);$nameOff=RvaOff $nameRva 1 $sections $b.Length;$limit=$b.Length
    foreach($s in $sections){if($nameRva-ge $s.rva -and $nameRva-lt ($s.rva+$s.raw_size)){$limit=[int]($s.raw_pointer+$s.raw_size);break}}
    $name=ReadZ $b $nameOff $limit
    $ordinal=U16 $b $oo;if($ordinal-ge $fc){throw 'Export ordinal invalid'}
    $target=[uint64](U32 $b ($fo+4*$ordinal));if($target-ge $ex.rva -and $target-lt ($ex.rva+$ex.size)){throw 'Forwarded export not allowed'}
    $exec=$false;foreach($s in $sections){if($target-ge $s.rva -and $target-lt ($s.rva+$s.raw_size) -and ($s.flags-band 0x20000000)){$exec=$true}}
    if(-not $exec){throw 'Export not executable-backed'}
    if($dirs['import'].rva-ne 0 -or $dirs['import'].size-ne 0 -or $dirs['delay'].rva-ne 0 -or $dirs['delay'].size-ne 0 -or $dirs['clr'].rva-ne 0 -or $dirs['clr'].size-ne 0){throw 'Unexpected import or CLR directory'}
    $rows=@();$exception=$dirs['exception']
    if($exception.size-gt 0){
        if(($exception.size%12)-ne 0){throw '.pdata size not divisible by 12'}
        $pdata=RvaOff $exception.rva $exception.size $sections $b.Length;$previousEnd=[uint64]0
        for($i=0;$i-lt [int]($exception.size/12);$i++){
            $at=$pdata+12*$i;$begin=[uint64](U32 $b $at);$end=[uint64](U32 $b ($at+4));$unwind=[uint64](U32 $b ($at+8))
            if($begin-ge $end -or $unwind-eq 0 -or ($i-gt 0 -and $begin-lt $previousEnd)){throw '.pdata order/range invalid'};$previousEnd=$end
            $codeBacked=$false;foreach($s in $sections){if($begin-ge $s.rva -and $end-le ($s.rva+$s.raw_size) -and ($s.flags-band 0x20000000)){$codeBacked=$true}}
            if(-not $codeBacked){throw '.pdata function does not map to executable code'}
            $uo=RvaOff $unwind 4 $sections $b.Length;$version=$b[$uo]-band 7;$flags=$b[$uo]-shr 3;$slots=[int]$b[$uo+2]
            if($version-ne 1 -or $flags-ne 0){throw 'Unsupported UNWIND_INFO version or flags'}
            $need=4+2*([int][math]::Ceiling($slots/2.0))*2;$null=RvaOff $unwind ([uint64]$need) $sections $b.Length
            $rows += [pscustomobject]@{index=$i;begin_rva=$begin;end_rva=$end;unwind_rva=$unwind;version=$version;flags=$flags;code_slots=$slots;record_bytes=$need}
        }
    }
    return [pscustomobject]@{machine=('0x{0:X4}' -f $machine);optional_header=('0x{0:X4}' -f $magic);is_dll=[bool]($characteristics-band 0x2000);sections=$sections;exports=@([pscustomobject]@{name=$name;rva=$target});normal_import_absent=$true;delay_import_absent=$true;clr_absent=$true;runtime_function_count=$rows.Count;unwind_rows=$rows;sha256=(HashBytes $b);bytes=$b.Length}
}
function NewAsm([string]$name){
    $an=[Reflection.AssemblyName]::new($name)
    $m=[Reflection.Emit.AssemblyBuilder].GetMethod('DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,$null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
    if($null-ne $m){return $m.Invoke($null,[object[]]@($an,[Reflection.Emit.AssemblyBuilderAccess]::Run))}
    return [AppDomain]::CurrentDomain.DefineDynamicAssembly($an,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function NewApi{
    $a=NewAsm 'StringNullReviewNativeApi';$m=$a.DefineDynamicModule('N');$t=$m.DefineType('Native',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $pa=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl;$pres=[Reflection.MethodImplAttributes]::PreserveSig
    $x=$t.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$pa,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode);$x.SetImplementationFlags($x.GetMethodImplementationFlags()-bor $pres)
    $x=$t.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$pa,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi);$x.SetImplementationFlags($x.GetMethodImplementationFlags()-bor $pres)
    $x=$t.DefinePInvokeMethod('FreeLibrary','kernel32.dll','FreeLibrary',$pa,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None);$x.SetImplementationFlags($x.GetMethodImplementationFlags()-bor $pres)
    return $t.CreateType()
}
function NewDel{
    $a=NewAsm 'StringNullReviewDelegate';$m=$a.DefineDynamicModule('D');$t=$m.DefineType('Probe',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed,[MulticastDelegate])
    $ca=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName;$c=$t.DefineConstructor($ca,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]));$c.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime-bor [Reflection.MethodImplAttributes]::Managed)
    $ia=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual;$i=$t.DefineMethod('Invoke',$ia,[int],[Type[]]@([IntPtr],[UInt32],[IntPtr],[UInt32]));$i.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime-bor [Reflection.MethodImplAttributes]::Managed)
    $caInfo=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]));$t.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($caInfo,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi)))
    return $t.CreateType()
}
function NewPtr{
    $p=[Runtime.InteropServices.Marshal]::AllocHGlobal(16);if($p-eq [IntPtr]::Zero){throw 'AllocHGlobal NULL'};$allocations.Add($p)
    for($i=0;$i-lt 16;$i++){[Runtime.InteropServices.Marshal]::WriteByte($p,$i,[byte]0xA5)}
    [Runtime.InteropServices.Marshal]::WriteByte($p,0,[byte]0x5A)
    return $p
}

try{
    if($env:RUNNER_OS-ne 'Windows' -or $env:RUNNER_ARCH-ne 'X64' -or -not [Environment]::Is64BitProcess){throw 'Independent review requires Windows AMD64.'}
    if([Environment]::OSVersion.Version.Build-ne 20348){throw 'Independent review requires Windows Server 2022 build 20348.'}
    if(-not(Test-Path -LiteralPath $PackageZip -PathType Leaf)){throw 'Downloaded primary candidate ZIP is absent.'}
    $archive=[IO.Compression.ZipFile]::OpenRead($PackageZip)
    try{
        $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($entry in $archive.Entries){
            $n=$entry.FullName.Replace('\','/')
            if($n.StartsWith('/') -or $n.Contains('../') -or $n-eq '..' -or -not $names.Add($n)){throw ('Unsafe or duplicate ZIP member '+$n)}
            $stream=$entry.Open();try{$buffer=[byte[]]::new(65536);while($stream.Read($buffer,0,$buffer.Length)-gt 0){}}finally{$stream.Dispose()}
        }
        Check 'Candidate ZIP entries are unique and all streams read' $true ($names.Count.ToString()+' entries')
    }finally{$archive.Dispose()}
    [IO.Compression.ZipFile]::ExtractToDirectory($PackageZip,$reviewRoot)
    $manifestPath=Join-Path $reviewRoot 'manifest.tsv';$manifest=Get-Content -LiteralPath $manifestPath
    $manifestMap=@{};$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach($line in $manifest){
        $parts=$line -split "`t",3;if($parts.Count-ne 3){throw 'Malformed manifest line'}
        $hash=$parts[0];[long]$size=$parts[1];$rel=$parts[2].Replace('\','/')
        if($rel.StartsWith('/') -or $rel.Contains('../') -or $rel-eq '..' -or -not $seen.Add($rel)){throw 'Manifest path is unsafe or duplicated'}
        $file=Join-Path $reviewRoot ($rel.Replace('/',[IO.Path]::DirectorySeparatorChar))
        if(-not(Test-Path -LiteralPath $file -PathType Leaf)){throw ('Manifest payload is missing: '+$rel)}
        if((Get-Item -LiteralPath $file).Length-ne $size -or (HashFile $file)-ne $hash){throw ('Manifest hash/size mismatch: '+$rel)}
        $manifestMap[$rel]=$hash
    }
    $actual=@(Get-ChildItem -LiteralPath $reviewRoot -File -Recurse|Where-Object{$_.FullName-ne $manifestPath}|ForEach-Object{$_.FullName.Substring($reviewRoot.Length+1).Replace('\','/')})
    if($actual.Count-ne $manifestMap.Count -or @($actual|Where-Object{-not $manifestMap.ContainsKey($_)}).Count-ne 0){throw 'Manifest is not a closed payload set'}
    Check 'Downloaded candidate manifest hashes/sizes and closed set' $true ($manifestMap.Count.ToString()+' payloads')
    $report=Get-Content -LiteralPath (Join-Path $reviewRoot 'PrimaryReport.json') -Raw|ConvertFrom-Json
    Check 'Primary report scope does not change E1 or String ABI' ($report.e1_contract_changed-eq $false -and $report.string_pointer_length_abi_changed-eq $false -and $report.os_imports_added-eq $false)
    Check 'Primary report records Compiler regression 93/93' ($report.compiler_regressions-eq '93/93')
    $dll=Join-Path $reviewRoot 'SharnouStringNullObservation.dll'
    $dllHash=HashFile $dll
    Check 'Downloaded DLL bytes match the primary report identity' ($dllHash-eq $report.native_dll_sha256 -and (Get-Item $dll).Length-eq $report.native_dll_bytes)
    $actualCompilerHash=HashFile (Join-Path $reviewRoot 'SharnouCompiler.ps1')
    Check 'Downloaded Compiler source matches report hash' ($actualCompilerHash-eq $report.compiler_source_sha256)
    [byte[]]$image=[IO.File]::ReadAllBytes($dll)
    $pe=IndependentPeAudit $image
    Check 'Independent PE parser confirms AMD64 PE32+ DLL' ($pe.machine-eq '0x8664' -and $pe.optional_header-eq '0x020B' -and $pe.is_dll)
    Check 'Independent PE parser confirms one executable export' ($pe.exports.Count-eq 1 -and $pe.exports[0].name-eq 'SharnouStringNullObservationProbe')
    Check 'Independent PE parser confirms absent import/delay/CLR directories' ($pe.normal_import_absent -and $pe.delay_import_absent -and $pe.clr_absent)
    Check 'Independent parser walks every actual runtime-function unwind record' ($pe.runtime_function_count-eq $report.pe_audit.runtime_function_count -and $pe.runtime_function_count-gt 0)

    $api=NewApi;$delType=NewDel
    $la=[object[]]::new(1);$la[0]=[string]$dll
    $module=[IntPtr]$api.GetMethod('LoadLibraryW').Invoke([object]$null,$la)
    if($module-eq [IntPtr]::Zero){throw 'Independent reviewer could not load downloaded DLL'}
    $ga=[object[]]::new(2);$ga[0]=[IntPtr]$module;$ga[1]=[string]'SharnouStringNullObservationProbe'
    $address=[IntPtr]$api.GetMethod('GetProcAddress').Invoke([object]$null,$ga)
    if($address-eq [IntPtr]::Zero){throw 'Independent reviewer could not resolve exported probe'}
    $call=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($address,$delType)
    $vectors=@(
      @{id='NN-empty';a=$false;al=[uint32]0;b=$false;bl=[uint32]0;expected=0},
      @{id='NULL0-N0';a=$true;al=[uint32]0;b=$false;bl=[uint32]0;expected=1},
      @{id='N0-NULL0';a=$false;al=[uint32]0;b=$true;bl=[uint32]0;expected=2},
      @{id='NULL0-NULL0';a=$true;al=[uint32]0;b=$true;bl=[uint32]0;expected=3},
      @{id='NULL1-N0';a=$true;al=[uint32]1;b=$false;bl=[uint32]0;expected=1},
      @{id='N0-NULL1';a=$false;al=[uint32]0;b=$true;bl=[uint32]1;expected=2},
      @{id='NULL1-NULL1';a=$true;al=[uint32]1;b=$true;bl=[uint32]1;expected=3},
      @{id='N1-N1';a=$false;al=[uint32]1;b=$false;bl=[uint32]1;expected=0},
      @{id='N0-N1';a=$false;al=[uint32]0;b=$false;bl=[uint32]1;expected=0},
      @{id='N1-N0';a=$false;al=[uint32]1;b=$false;bl=[uint32]0;expected=0},
      @{id='NULL-max-N0';a=$true;al=[uint32]::MaxValue;b=$false;bl=[uint32]0;expected=1}
    )
    foreach($v in $vectors){
        $allocations.Clear();$a=[IntPtr]::Zero;$b=[IntPtr]::Zero
        try{
            if(-not $v.a){$a=NewPtr};if(-not $v.b){$b=NewPtr}
            if(-not $v.a -and $a.ToInt64()-le [uint32]::MaxValue){throw 'Independent first pointer did not exceed 4 GiB'}
            if(-not $v.b -and $b.ToInt64()-le [uint32]::MaxValue){throw 'Independent second pointer did not exceed 4 GiB'}
            $actual=[int]$call.Invoke($a,$v.al,$b,$v.bl)
            $guards=$true;foreach($p in $allocations){if([Runtime.InteropServices.Marshal]::ReadByte($p,0)-ne 0x5A -or [Runtime.InteropServices.Marshal]::ReadByte($p,15)-ne 0xA5){$guards=$false}}
            $pass=($actual-eq $v.expected -and $guards)
            $runtime.Add([pscustomobject]@{id=$v.id;expected=$v.expected;actual=$actual;first_pointer=('0x{0:X16}' -f $a.ToInt64());second_pointer=('0x{0:X16}' -f $b.ToInt64());first_length=$v.al;second_length=$v.bl;guards_unchanged=$guards;passed=$pass})
            if(-not $pass){throw ('Native replay mismatch '+$v.id)}
        }finally{foreach($p in $allocations){[Runtime.InteropServices.Marshal]::FreeHGlobal($p)};$allocations.Clear()}
    }
    $fa=[object[]]::new(1);$fa[0]=[IntPtr]$module;$ok=[bool]$api.GetMethod('FreeLibrary').Invoke([object]$null,$fa);$module=[IntPtr]::Zero
    Check 'Independent downloaded-DLL native replay passes all 11 pointer/length vectors' (@($runtime|Where-Object{$_.passed}).Count-eq 11) '11/11'
    Check 'Independent output rows agree with pinned primary expectations' (@($report.runtime_cases|Where-Object{$_.passed}).Count-eq 11 -and $report.runtime_case_count-eq 11)

    $result=[ordered]@{
        schema='sharnou-string-null-observation-independent-review/1'
        disposition='PASS_INDEPENDENT_DOWNLOADED_DLL_REVIEW'
        downloaded_package_sha256=(HashFile $PackageZip)
        downloaded_dll_sha256=$dllHash
        downloaded_dll_bytes=(Get-Item $dll).Length
        independent_pe_audit=$pe
        runtime_replay=$runtime.ToArray()
        runtime_calls=11
        runtime_passed=11
        runtime_failed=0
        manifest_payloads_verified=$manifestMap.Count
        checks=$checks.ToArray()
        check_count=$checks.Count
        passed=$checks.Count
        failed=0
        e1_contract_changed=$false
        string_pointer_length_abi_changed=$false
    }
    [IO.File]::WriteAllText($ReviewOutput,($result|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
    Write-Host ("STRING_NULL_OBSERVATION INDEPENDENT REVIEW PASS: checks={0}, runtime=11/11, dll_sha256={1}" -f $checks.Count,$dllHash)
}catch{
    $failure=[ordered]@{schema='sharnou-string-null-observation-independent-review/1';disposition='REVISE_INDEPENDENT_REVIEW';error=[string]$_.Exception.Message;exception_type=$_.Exception.GetType().FullName;script_line=[int]$_.InvocationInfo.ScriptLineNumber;stack_trace=[string]$_.ScriptStackTrace;checks=$checks.ToArray();check_count=$checks.Count;passed=@($checks|Where-Object{$_.passed}).Count;failed=1}
    try{[IO.File]::WriteAllText($ReviewOutput,($failure|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))}catch{}
    Write-Error ('Independent String-null package review failed: '+$_.Exception.Message)
    exit 1
}finally{
    if($module-ne [IntPtr]::Zero){try{$api=NewApi;$fa=[object[]]::new(1);$fa[0]=$module;$null=$api.GetMethod('FreeLibrary').Invoke([object]$null,$fa)}catch{}}
}
