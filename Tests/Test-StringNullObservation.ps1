[CmdletBinding()]
param([string]$EvidenceRoot = '')

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$baseHead = '2ab1ff8b90d4329e3b784ea023d3b3f8179e4794'
$compilerBlob = '23d0dd2a99093f25abae5cc4bf1829f7f0e6a469'
$abiTestBlob = '2493ace307478e5bdbef105caf002d1b021253ae'
if ([string]::IsNullOrWhiteSpace($EvidenceRoot)) { $EvidenceRoot = Join-Path $repoRoot 'Build\StringNullObservation' }
$EvidenceRoot = [IO.Path]::GetFullPath($EvidenceRoot)
$candidateRoot = Join-Path $EvidenceRoot 'candidate'
$logs = Join-Path $candidateRoot 'logs'
$utf8 = [Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Path $candidateRoot,$logs -Force | Out-Null

$sourcePath = Join-Path $candidateRoot 'StringNullObservation.sharnou'
$dllPath = Join-Path $candidateRoot 'SharnouStringNullObservation.dll'
$packagePath = Join-Path $EvidenceRoot 'StringNullObservation-Candidate.zip'
$checks = [Collections.Generic.List[object]]::new()
$suites = [Collections.Generic.List[object]]::new()
$runtimeRows = [Collections.Generic.List[object]]::new()
$allocations = [Collections.Generic.List[IntPtr]]::new()
$module = [IntPtr]::Zero
$native = $null
$delegateType = $null

function Check([string]$Name,[bool]$Passed,[string]$Detail='') {
    $checks.Add([pscustomobject]@{name=$Name;passed=$Passed;detail=$Detail})
    if (-not $Passed) { throw "String-null qualification failed: $Name $Detail" }
}
function HashBytes([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function HashFile([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function GitValue([string]$Repo,[string[]]$GitArgs) {
    $value = & git -C $Repo @GitArgs
    if ($LASTEXITCODE -ne 0) { throw ('git failed: ' + ($GitArgs -join ' ')) }
    return ([string]$value).Trim()
}
function U16([byte[]]$Bytes,[int]$Offset) {
    if ($Offset -lt 0 -or ($Offset+2) -gt $Bytes.Length) { throw 'PE U16 out of bounds.' }
    return [BitConverter]::ToUInt16($Bytes,$Offset)
}
function U32([byte[]]$Bytes,[int]$Offset) {
    if ($Offset -lt 0 -or ($Offset+4) -gt $Bytes.Length) { throw 'PE U32 out of bounds.' }
    return [BitConverter]::ToUInt32($Bytes,$Offset)
}
function RvaOffset([uint64]$Rva,[uint64]$Size,$Sections,[int]$ImageLength) {
    foreach ($section in $Sections) {
        if ($Rva -ge $section.rva -and ($Rva+$Size) -le ($section.rva+$section.raw_size)) {
            $offset = [uint64]$section.raw_pointer + ($Rva-[uint64]$section.rva)
            if (($offset+$Size) -gt [uint64]$ImageLength) { throw 'PE RVA maps beyond file bytes.' }
            return [int]$offset
        }
    }
    throw ('PE RVA lacks raw-backed section: ' + $Rva.ToString('X'))
}
function ReadAsciiZ([byte[]]$Bytes,[int]$Offset,[int]$Limit) {
    if ($Offset -lt 0 -or $Limit -gt $Bytes.Length -or $Offset -ge $Limit) { throw 'Invalid PE ASCII string bounds.' }
    $end=$Offset
    while ($end -lt $Limit -and $Bytes[$end] -ne 0) { $end++ }
    if ($end -eq $Limit) { throw 'Unterminated PE ASCII string.' }
    return [Text.Encoding]::ASCII.GetString($Bytes,$Offset,$end-$Offset)
}
function PeAudit([byte[]]$Bytes) {
    if ($Bytes.Length -lt 512 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'DLL does not have an MZ header.' }
    $pe = [int](U32 $Bytes 0x3C)
    if ($pe -lt 0 -or ($pe+24) -gt $Bytes.Length -or $Bytes[$pe] -ne 0x50 -or $Bytes[$pe+1] -ne 0x45 -or $Bytes[$pe+2] -ne 0 -or $Bytes[$pe+3] -ne 0) { throw 'Invalid PE signature.' }
    $machine = U16 $Bytes ($pe+4)
    $sectionCount = U16 $Bytes ($pe+6)
    $optionalSize = U16 $Bytes ($pe+20)
    $characteristics = U16 $Bytes ($pe+22)
    $optional = $pe+24
    if ($optionalSize -lt 240 -or ($optional+$optionalSize) -gt $Bytes.Length) { throw 'PE32+ optional header is truncated.' }
    $magic = U16 $Bytes $optional
    if ($magic -ne 0x20B) { throw 'Image is not PE32+.' }
    $directoryCount = U32 $Bytes ($optional+108)
    if ($directoryCount -lt 15) { throw 'PE data-directory table is incomplete.' }
    $directoryBase = $optional+112
    $directories = @{}
    foreach ($entry in @(@{name='export';index=0},@{name='import';index=1},@{name='exception';index=3},@{name='delay_import';index=13},@{name='clr';index=14})) {
        $at = $directoryBase + 8*$entry.index
        $directories[$entry.name] = [pscustomobject]@{rva=[uint64](U32 $Bytes $at);size=[uint64](U32 $Bytes ($at+4))}
    }
    $sectionTable = $optional+$optionalSize
    if (($sectionTable+40*$sectionCount) -gt $Bytes.Length) { throw 'PE section table is truncated.' }
    $sections = @()
    for ($i=0;$i -lt $sectionCount;$i++) {
        $at=$sectionTable+40*$i
        $rawSize=[uint64](U32 $Bytes ($at+16))
        $rawPtr=[uint64](U32 $Bytes ($at+20))
        if (($rawPtr+$rawSize) -gt [uint64]$Bytes.Length) { throw 'PE section exceeds image.' }
        $sections += [pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($Bytes,$at,8).Trim([char[]]@(0))
            virtual_size=[uint64](U32 $Bytes ($at+8))
            rva=[uint64](U32 $Bytes ($at+12))
            raw_size=$rawSize
            raw_pointer=$rawPtr
            flags=[uint32](U32 $Bytes ($at+36))
        }
    }
    $export=$directories['export']
    if ($export.rva -eq 0 -or $export.size -lt 40) { throw 'PE export directory is absent.' }
    $exportOffset=RvaOffset $export.rva 40 $sections $Bytes.Length
    $functionCount=U32 $Bytes ($exportOffset+20)
    $nameCount=U32 $Bytes ($exportOffset+24)
    if ($functionCount -gt 4096 -or $nameCount -gt 4096) { throw 'PE export count exceeds audit bound.' }
    $functionsOffset=RvaOffset ([uint64](U32 $Bytes ($exportOffset+28))) ([uint64](4*$functionCount)) $sections $Bytes.Length
    $namesOffset=RvaOffset ([uint64](U32 $Bytes ($exportOffset+32))) ([uint64](4*$nameCount)) $sections $Bytes.Length
    $ordinalsOffset=RvaOffset ([uint64](U32 $Bytes ($exportOffset+36))) ([uint64](2*$nameCount)) $sections $Bytes.Length
    $exports=@()
    for($i=0;$i -lt $nameCount;$i++) {
        $nameRva=[uint64](U32 $Bytes ($namesOffset+4*$i))
        $nameOffset=RvaOffset $nameRva 1 $sections $Bytes.Length
        $nameLimit=$Bytes.Length
        foreach($section in $sections) {
            if($nameRva -ge $section.rva -and $nameRva -lt ($section.rva+$section.raw_size)) {
                $nameLimit=[int]($section.raw_pointer+$section.raw_size);break
            }
        }
        $name=ReadAsciiZ $Bytes $nameOffset $nameLimit
        $ordinal=U16 $Bytes ($ordinalsOffset+2*$i)
        if($ordinal -ge $functionCount) { throw 'PE export ordinal is outside function table.' }
        $functionRva=[uint64](U32 $Bytes ($functionsOffset+4*$ordinal))
        if($functionRva -ge $export.rva -and $functionRva -lt ($export.rva+$export.size)) { throw 'Forwarded PE export is not permitted.' }
        $codeSection=$null
        foreach($section in $sections) {
            if($functionRva -ge $section.rva -and $functionRva -lt ($section.rva+$section.raw_size) -and ($section.flags -band 0x20000000)) {$codeSection=$section.name;break}
        }
        if($null -eq $codeSection) { throw 'Export target is not backed by executable section bytes.' }
        $exports += [pscustomobject]@{name=$name;ordinal=($ordinal+1);rva=$functionRva;section=$codeSection}
    }
    if ($directories['import'].rva -ne 0 -or $directories['import'].size -ne 0 -or $directories['delay_import'].rva -ne 0 -or $directories['delay_import'].size -ne 0 -or $directories['clr'].rva -ne 0 -or $directories['clr'].size -ne 0) {
        throw 'Unexpected normal import, delay-import or CLR directory.'
    }
    $exception=$directories['exception']
    $unwindRows=@()
    if ($exception.rva -ne 0 -or $exception.size -ne 0) {
        if ($exception.rva -eq 0 -or $exception.size -eq 0 -or ($exception.size%12) -ne 0) { throw 'PE exception directory has invalid size.' }
        $pdataOffset=RvaOffset $exception.rva $exception.size $sections $Bytes.Length
        $runtimeCount=[int]($exception.size/12)
        $previousEnd=[uint64]0
        for($i=0;$i -lt $runtimeCount;$i++) {
            $at=$pdataOffset+12*$i
            $begin=[uint64](U32 $Bytes $at)
            $end=[uint64](U32 $Bytes ($at+4))
            $unwindRva=[uint64](U32 $Bytes ($at+8))
            if($begin -ge $end -or $unwindRva -eq 0 -or ($i -gt 0 -and $begin -lt $previousEnd)) { throw 'AMD64 RUNTIME_FUNCTION rows are invalid or unordered.' }
            $previousEnd=$end
            $exec=$false
            foreach($section in $sections) {
                if($begin -ge $section.rva -and $end -le ($section.rva+$section.raw_size) -and ($section.flags -band 0x20000000)) {$exec=$true;break}
            }
            if(-not $exec) { throw 'RUNTIME_FUNCTION range is not raw-backed executable code.' }
            $unwindOffset=RvaOffset $unwindRva 4 $sections $Bytes.Length
            $version=[int]($Bytes[$unwindOffset] -band 7)
            $flags=[int]($Bytes[$unwindOffset] -shr 3)
            $prologue=[int]$Bytes[$unwindOffset+1]
            $slotCount=[int]$Bytes[$unwindOffset+2]
            if($version -ne 1 -or $flags -ne 0) { throw 'Unsupported or flagged UNWIND_INFO record.' }
            $alignedSlots=([int][math]::Ceiling($slotCount/2.0))*2
            $recordSize=4+2*$alignedSlots
            $null=RvaOffset $unwindRva ([uint64]$recordSize) $sections $Bytes.Length
            $codeOffsets=@()
            $slot=0
            while($slot -lt $slotCount) {
                $codeAt=$unwindOffset+4+2*$slot
                $codeOffset=[int]$Bytes[$codeAt]
                $opByte=[int]$Bytes[$codeAt+1]
                $op=$opByte -band 15
                $info=($opByte -shr 4) -band 15
                if($op -notin @(0,1,2,3,4,5,8,9,10)) { throw "Unsupported UNWIND_CODE opcode $op." }
                $codeOffsets += $codeOffset
                $extra=0
                if($op -eq 1) { if($info -eq 0) {$extra=1} elseif($info -eq 1) {$extra=2} else {throw 'Invalid UWOP_ALLOC_LARGE info.'} }
                if($op -in @(4,8)) {$extra=1}
                if($op -in @(5,9)) {$extra=2}
                if(($slot+$extra) -ge $slotCount) { throw 'UNWIND_CODE extra operand slots exceed CodeCount.' }
                $slot += 1+$extra
            }
            for($j=1;$j -lt $codeOffsets.Count;$j++) { if($codeOffsets[$j] -gt $codeOffsets[$j-1]) {throw 'UNWIND_CODE offsets are not in descending order.'} }
            $unwindRows += [pscustomobject]@{index=$i;begin_rva=$begin;end_rva=$end;unwind_rva=$unwindRva;version=$version;flags=$flags;prologue_size=$prologue;code_slots=$slotCount;record_bytes=$recordSize;code_offsets=$codeOffsets}
        }
    }
    return [pscustomobject]@{
        bytes=$Bytes.Length
        sha256=(HashBytes $Bytes)
        machine=('0x{0:X4}' -f $machine)
        optional_header=('0x{0:X4}' -f $magic)
        is_dll=[bool]($characteristics -band 0x2000)
        section_count=$sectionCount
        sections=$sections
        directories=$directories
        export_function_count=$functionCount
        export_name_count=$nameCount
        exports=$exports
        runtime_function_count=$unwindRows.Count
        unwind_rows=$unwindRows
    }
}
function NewAssembly([string]$Name) {
    $assemblyName=[Reflection.AssemblyName]::new($Name)
    $method=[Reflection.Emit.AssemblyBuilder].GetMethod('DefineDynamicAssembly',[Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,$null,[Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),$null)
    if($null -ne $method) { return $method.Invoke($null,[object[]]@($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)) }
    return [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function NewNativeApi {
    $assembly=NewAssembly 'StringNullNativeApi'
    $moduleBuilder=$assembly.DefineDynamicModule('Native')
    $typeBuilder=$moduleBuilder.DefineType('NativeApi',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve=[Reflection.MethodImplAttributes]::PreserveSig
    $m=$typeBuilder.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$attrs,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode);$m.SetImplementationFlags($m.GetMethodImplementationFlags() -bor $preserve)
    $m=$typeBuilder.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$attrs,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi);$m.SetImplementationFlags($m.GetMethodImplementationFlags() -bor $preserve)
    $m=$typeBuilder.DefinePInvokeMethod('FreeLibrary','kernel32.dll','FreeLibrary',$attrs,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None);$m.SetImplementationFlags($m.GetMethodImplementationFlags() -bor $preserve)
    return $typeBuilder.CreateType()
}
function NewProbeDelegate {
    $assembly=NewAssembly 'StringNullProbeDelegate'
    $moduleBuilder=$assembly.DefineDynamicModule('Delegate')
    $typeBuilder=$moduleBuilder.DefineType('StringNullProbe',[Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed,[MulticastDelegate])
    $ctorAttrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor=$typeBuilder.DefineConstructor($ctorAttrs,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
    $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $invokeAttrs=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke=$typeBuilder.DefineMethod('Invoke',$invokeAttrs,[int],[Type[]]@([IntPtr],[UInt32],[IntPtr],[UInt32]))
    $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $ctorInfo=[Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $typeBuilder.SetCustomAttribute([Reflection.Emit.CustomAttributeBuilder]::new($ctorInfo,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi)))
    return $typeBuilder.CreateType()
}
function GetProbeCall([IntPtr]$Handle,[Type]$NativeType,[Type]$DelegateType) {
    $args=[object[]]::new(2);$args[0]=$Handle;$args[1]='SharnouStringNullObservationProbe'
    $address=[IntPtr]$NativeType.GetMethod('GetProcAddress').Invoke([object]$null,$args)
    if($address -eq [IntPtr]::Zero) { throw 'The named null-observation export could not be resolved.' }
    return [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($address,$DelegateType)
}
function NewGuardedSpan {
    $pointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(16)
    if($pointer -eq [IntPtr]::Zero) { throw 'AllocHGlobal returned NULL for a requested non-null span.' }
    $allocations.Add($pointer)
    for($i=0;$i -lt 16;$i++) {[Runtime.InteropServices.Marshal]::WriteByte($pointer,$i,[byte]0xA5)}
    [Runtime.InteropServices.Marshal]::WriteByte($pointer,0,[byte]0x5A)
    return $pointer
}
function Run-NativeMatrix([string]$Dll,[switch]$RecordChecks) {
    $nativeApi=NewNativeApi
    $script:native=$nativeApi
    $delegate=NewProbeDelegate
    $loadArgs=[object[]]::new(1);$loadArgs[0]=$Dll
    $script:module=[IntPtr]$nativeApi.GetMethod('LoadLibraryW').Invoke([object]$null,$loadArgs)
    if($script:module -eq [IntPtr]::Zero) { throw 'LoadLibraryW failed to load the candidate DLL.' }
    $call=GetProbeCall $script:module $nativeApi $delegate
    $cases=@(
      [pscustomobject]@{id='NN-empty';firstNull=$false;firstLength=[uint32]0;secondNull=$false;secondLength=[uint32]0;expected=0},
      [pscustomobject]@{id='NULL0-N0';firstNull=$true;firstLength=[uint32]0;secondNull=$false;secondLength=[uint32]0;expected=1},
      [pscustomobject]@{id='N0-NULL0';firstNull=$false;firstLength=[uint32]0;secondNull=$true;secondLength=[uint32]0;expected=2},
      [pscustomobject]@{id='NULL0-NULL0';firstNull=$true;firstLength=[uint32]0;secondNull=$true;secondLength=[uint32]0;expected=3},
      [pscustomobject]@{id='NULL1-N0';firstNull=$true;firstLength=[uint32]1;secondNull=$false;secondLength=[uint32]0;expected=1},
      [pscustomobject]@{id='N0-NULL1';firstNull=$false;firstLength=[uint32]0;secondNull=$true;secondLength=[uint32]1;expected=2},
      [pscustomobject]@{id='NULL1-NULL1';firstNull=$true;firstLength=[uint32]1;secondNull=$true;secondLength=[uint32]1;expected=3},
      [pscustomobject]@{id='N1-N1';firstNull=$false;firstLength=[uint32]1;secondNull=$false;secondLength=[uint32]1;expected=0},
      [pscustomobject]@{id='N0-N1';firstNull=$false;firstLength=[uint32]0;secondNull=$false;secondLength=[uint32]1;expected=0},
      [pscustomobject]@{id='N1-N0';firstNull=$false;firstLength=[uint32]1;secondNull=$false;secondLength=[uint32]0;expected=0},
      [pscustomobject]@{id='NULL-max-N0';firstNull=$true;firstLength=[uint32]::MaxValue;secondNull=$false;secondLength=[uint32]0;expected=1}
    )
    foreach($case in $cases) {
        $script:allocations.Clear()
        $first=[IntPtr]::Zero;$second=[IntPtr]::Zero
        try {
            if(-not $case.firstNull) { $first=NewGuardedSpan }
            if(-not $case.secondNull) { $second=NewGuardedSpan }
            if(-not $case.firstNull -and $first.ToInt64() -le [uint32]::MaxValue) { throw 'First valid pointer did not exceed 4 GiB.' }
            if(-not $case.secondNull -and $second.ToInt64() -le [uint32]::MaxValue) { throw 'Second valid pointer did not exceed 4 GiB.' }
            $result=[int]$call.Invoke($first,$case.firstLength,$second,$case.secondLength)
            $guardsOk=$true
            foreach($p in $script:allocations) {
                if([Runtime.InteropServices.Marshal]::ReadByte($p,0) -ne 0x5A -or [Runtime.InteropServices.Marshal]::ReadByte($p,15) -ne 0xA5) {$guardsOk=$false}
            }
            $pass=($result -eq $case.expected -and $guardsOk)
            $row=[pscustomobject]@{
                id=$case.id;first_pointer=('0x{0:X16}' -f $first.ToInt64());first_length=$case.firstLength
                second_pointer=('0x{0:X16}' -f $second.ToInt64());second_length=$case.secondLength
                expected=$case.expected;actual=$result;guards_unchanged=$guardsOk;passed=$pass
            }
            $runtimeRows.Add($row)
            if($RecordChecks) { Check ('Native null-observation vector '+$case.id) $pass ($row|ConvertTo-Json -Compress) }
            elseif(-not $pass) { throw ('Downloaded DLL replay mismatch: '+($row|ConvertTo-Json -Compress)) }
        } finally {
            foreach($p in $script:allocations) { [Runtime.InteropServices.Marshal]::FreeHGlobal($p) }
            $script:allocations.Clear()
        }
    }
    $freeArgs=[object[]]::new(1);$freeArgs[0]=$script:module
    $freed=[bool]$nativeApi.GetMethod('FreeLibrary').Invoke([object]$null,$freeArgs)
    if(-not $freed) { throw 'FreeLibrary failed after native test replay.' }
    $script:module=[IntPtr]::Zero
}
function Invoke-NegativeSource([string]$Name,[string]$Source) {
    $negativeSource=Join-Path $candidateRoot ('negative-'+[Guid]::NewGuid().ToString('N')+'.sharnou')
    $negativeDll=[IO.Path]::ChangeExtension($negativeSource,'.dll')
    $failedCompile=$false
    $diagnostic=''
    try {
        [IO.File]::WriteAllText($negativeSource,$Source+$([Environment]::NewLine),$utf8)
        try { & $compiler -Source $negativeSource -Output $negativeDll -OutputKind DynamicLibrary *> (Join-Path $logs 'negative-compile.log') }
        catch { $failedCompile=$true;$diagnostic=[string]$_.Exception.Message }
        if(-not $failedCompile) { throw 'Compiler accepted a type/arity-invalid null builtin call.' }
        if(Test-Path -LiteralPath $negativeDll) { throw 'Failed compilation left a DLL behind.' }
        if($diagnostic -notmatch '(?i)line\s+\d+,\s*column\s+\d+') { throw ('Missing source line/column diagnostic: '+$diagnostic) }
        Check $Name $true $diagnostic
    } finally {
        if(Test-Path $negativeSource){Remove-Item $negativeSource -Force}
        if(Test-Path $negativeDll){Remove-Item $negativeDll -Force}
    }
}
function Run-Suite([string]$Name,[string]$RelativePath,[int]$Expected,[string]$OutputPattern='') {
    $scriptPath=Join-Path $repoRoot ($RelativePath.Replace('/',[IO.Path]::DirectorySeparatorChar))
    $logPath=Join-Path $logs ($Name+'.log')
    $global:LASTEXITCODE=0
    $output=@(& $scriptPath *>&1)
    $exit=[int]$global:LASTEXITCODE
    $text=(($output|ForEach-Object{[string]$_}) -join [Environment]::NewLine)
    [IO.File]::WriteAllText($logPath,$text+[Environment]::NewLine,$utf8)
    if($Name -eq 'stage7a') {
        $m=[regex]::Match($text,'Stage 7A tests:\s+(\d+) passed,\s+(\d+) failed,\s+(\d+) total\.')
        if(-not $m.Success) { throw 'Stage7A summary missing.' }
        $passed=[int]$m.Groups[1].Value;$failed=[int]$m.Groups[2].Value
    } else {
        $passed=@($output|Where-Object{([string]$_) -match '^\s*PASS:'}).Count
        $failed=@($output|Where-Object{([string]$_) -match '^\s*FAIL:'}).Count
    }
    $ok=($exit -eq 0 -and $passed -eq $Expected -and $failed -eq 0)
    $suites.Add([pscustomobject]@{name=$Name;path=$RelativePath;expected=$Expected;passed=$passed;failed=$failed;exit_code=$exit;passed_all=$ok;log=('logs/'+$Name+'.log')})
    if(-not $ok) { throw "Compiler regression $Name failed: $passed/$Expected; failed=$failed; exit=$exit" }
}

try {
    if($env:RUNNER_OS -ne 'Windows' -or $env:RUNNER_ARCH -ne 'X64' -or -not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) { throw 'Windows AMD64 64-bit qualification host required.' }
    if([Environment]::OSVersion.Version.Build -ne 20348) { throw 'Windows Server 2022 build 20348 required.' }
    if(-not (Test-Path -LiteralPath $compiler -PathType Leaf) -or -not (Test-Path -LiteralPath $verifier -PathType Leaf)) { throw 'Pinned Compiler or PE verifier is missing.' }

    $head=GitValue $repoRoot @('rev-parse','HEAD')
    if($head -ne $env:GITHUB_SHA) { throw 'Compiler checkout does not equal exact workflow SHA.' }
    & git -C $repoRoot merge-base --is-ancestor $baseHead $head
    if($LASTEXITCODE -ne 0) { throw 'Qualification head does not descend from accepted E.3.6.4 ABI pin.' }
    $actualCompilerBlob=GitValue $repoRoot @('rev-parse','HEAD:Stage0/SharnouCompiler.ps1')
    $actualAbiTestBlob=GitValue $repoRoot @('rev-parse','HEAD:Tests/Test-StringPointerLengthAbi.ps1')
    Check 'Exact Compiler implementation source blob' ($actualCompilerBlob -eq $compilerBlob) $actualCompilerBlob
    Check 'Existing accepted String ABI test remains byte-identical' ($actualAbiTestBlob -eq $abiTestBlob) $actualAbiTestBlob

    Run-Suite 'pe-dll-exports' 'Tests/Test-PeDllExports.ps1' 26
    Run-Suite 'pe-dll-host-invocation' 'Tests/Test-PeDllHostInvocation.ps1' 33
    Run-Suite 'string-pointer-length-abi' 'Tests/Test-StringPointerLengthAbi.ps1' 11
    Run-Suite 'stage7a' 'Test.ps1' 23
    $suiteTotal=0;foreach($suite in $suites) {$suiteTotal += [int]$suite.passed}
    Check 'Inherited Compiler regression suites exactly 93/93' ($suiteTotal -eq 93 -and $suites.Count -eq 4) "$suiteTotal/93"

    $source=@'
export fn SharnouStringNullObservationProbe(string first_text, string second_text) {
    let first_is_null = sh_string_is_null(first_text);
    let second_is_null = sh_string_is_null(second_text);
    return first_is_null + second_is_null * 2;
}
'@
    [IO.File]::WriteAllText($sourcePath,$source+[Environment]::NewLine,$utf8)
    & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary *> (Join-Path $logs 'sharnou-compiler.log')
    if($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw 'Pinned Sharnou Compiler did not emit the null-observation DLL.' }
    Check 'Sharnou-native probe compiles as a DynamicLibrary' $true
    & $verifier -Path $dllPath -ImageKind DynamicLibrary *> (Join-Path $logs 'pe-verifier.log')
    if($LASTEXITCODE -ne 0) { throw 'SharnouPEVerify rejected the null-observation DLL.' }
    Check 'SharnouPEVerify accepts the emitted DLL' $true

    [byte[]]$dllBytes=[IO.File]::ReadAllBytes($dllPath)
    $pe=PeAudit $dllBytes
    Check 'Output is AMD64 PE32+ DLL' ($pe.machine -eq '0x8664' -and $pe.optional_header -eq '0x020B' -and $pe.is_dll)
    Check 'Exactly one executable-backed non-forwarded exported probe' ($pe.export_function_count -eq 1 -and $pe.export_name_count -eq 1 -and $pe.exports.Count -eq 1 -and $pe.exports[0].name -eq 'SharnouStringNullObservationProbe')
    Check 'Normal import, delay-import and CLR directories are absent' ($pe.directories['import'].rva -eq 0 -and $pe.directories['import'].size -eq 0 -and $pe.directories['delay_import'].rva -eq 0 -and $pe.directories['delay_import'].size -eq 0 -and $pe.directories['clr'].rva -eq 0 -and $pe.directories['clr'].size -eq 0)
    Check 'All present .pdata/.xdata UNWIND_INFO records independently decode' ($pe.runtime_function_count -gt 0) ([string]$pe.runtime_function_count)
    [IO.File]::WriteAllText((Join-Path $candidateRoot 'pe-audit.json'),($pe|ConvertTo-Json -Depth 16),$utf8)
    Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $candidateRoot 'probe-source.sharnou') -Force
    Copy-Item -LiteralPath ($dllPath+'.unwindinfo.json') -Destination (Join-Path $candidateRoot 'dll.unwindinfo.json') -ErrorAction Stop
    Copy-Item -LiteralPath ($dllPath+'.unwind-linkmap.json') -Destination (Join-Path $candidateRoot 'dll.unwind-linkmap.json') -ErrorAction Stop
    Copy-Item -LiteralPath ($dllPath+'.unwindinfo.bin') -Destination (Join-Path $candidateRoot 'dll.unwindinfo.bin') -ErrorAction Stop
    Copy-Item -LiteralPath $compiler -Destination (Join-Path $candidateRoot 'SharnouCompiler.ps1') -Force

    Run-NativeMatrix -Dll $dllPath -RecordChecks
    Invoke-NegativeSource 'Reject integer argument to sh_string_is_null' 'export fn InvalidNullProbe(int value) { return sh_string_is_null(value); }'
    Invoke-NegativeSource 'Reject missing sh_string_is_null argument' 'export fn InvalidNullProbe(string value) { return sh_string_is_null(); }'
    Invoke-NegativeSource 'Reject extra sh_string_is_null argument' 'export fn InvalidNullProbe(string value) { return sh_string_is_null(value, value); }'
    Check 'Three builtin type and arity rejection cases pass' (@($checks|Where-Object{$_.name -like 'Reject *sh_string_is_null*'}).Count -eq 3) '3/3'
    Check 'Eleven direct native pointer/length cases passed' (@($runtimeRows|Where-Object{$_.passed}).Count -eq 11) '11/11'
    $report=[ordered]@{
        schema='sharnou-string-null-observation-primary/1'
        disposition='PASS_STRING_POINTER_NULL_OBSERVABILITY_PRIMARY'
        engine_compiler_repository='Sharnou/Sharnou-Compiler'
        compiler_head=$head
        abi_base_head=$baseHead
        compiler_source_blob=$actualCompilerBlob
        compiler_source_sha256=(HashFile $compiler)
        existing_abi_test_blob=$actualAbiTestBlob
        target_os='Windows Server 2022'
        os_build=[Environment]::OSVersion.Version.Build
        architecture='AMD64'
        process_bits=64
        fixture_source_blob=(GitValue $repoRoot @('rev-parse','HEAD:Tests/Test-StringNullObservation.ps1'))
        fixture_source_sha256=(HashFile $PSCommandPath)
        native_dll='SharnouStringNullObservation.dll'
        native_dll_sha256=(HashFile $dllPath)
        native_dll_bytes=(Get-Item -LiteralPath $dllPath).Length
        export='SharnouStringNullObservationProbe'
        pe_audit=$pe
        compiler_regressions='93/93'
        runtime_case_count=$runtimeRows.Count
        runtime_passed=@($runtimeRows|Where-Object{$_.passed}).Count
        runtime_failed=@($runtimeRows|Where-Object{-not $_.passed}).Count
        runtime_cases=$runtimeRows.ToArray()
        suites=$suites.ToArray()
        checks=$checks.ToArray()
        check_count=$checks.Count
        passed=@($checks|Where-Object{$_.passed}).Count
        failed=0
        e1_contract_changed=$false
        string_pointer_length_abi_changed=$false
        os_imports_added=$false
    }
    [IO.File]::WriteAllText((Join-Path $candidateRoot 'PrimaryReport.json'),($report|ConvertTo-Json -Depth 32),$utf8)

    $manifest=Join-Path $candidateRoot 'manifest.tsv'
    $manifestRows=[Collections.Generic.List[string]]::new()
    $prefix=$candidateRoot.TrimEnd([char[]]@([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar))+[IO.Path]::DirectorySeparatorChar
    foreach($file in (Get-ChildItem -LiteralPath $candidateRoot -File -Recurse|Sort-Object FullName)) {
        if($file.FullName -eq $manifest) { continue }
        $relative=$file.FullName.Substring($prefix.Length).Replace('\','/')
        $manifestRows.Add(('{0}{1}{2}{1}{3}' -f (HashFile $file.FullName),[char]9,$file.Length,$relative))
    }
    [IO.File]::WriteAllLines($manifest,$manifestRows,$utf8)
    if(Test-Path $packagePath) { Remove-Item -LiteralPath $packagePath -Force }
    [IO.Compression.ZipFile]::CreateFromDirectory($candidateRoot,$packagePath,[IO.Compression.CompressionLevel]::Optimal,$false)
    $summary=[ordered]@{package='StringNullObservation-Candidate.zip';bytes=(Get-Item $packagePath).Length;sha256=(HashFile $packagePath);manifest_rows=$manifestRows.Count;compiler_head=$head}
    [IO.File]::WriteAllText((Join-Path $EvidenceRoot 'CandidateSummary.json'),($summary|ConvertTo-Json -Depth 8),$utf8)
    Write-Host ("STRING_NULL_OBSERVATION PRIMARY PASS: checks={0}, runtime={1}/11, compiler=93/93, dll_sha256={2}" -f $checks.Count,$runtimeRows.Count,$report.native_dll_sha256)
    Write-Host ("CANDIDATE_PACKAGE={0}" -f $packagePath)
} catch {
    $failure=[ordered]@{
        schema='sharnou-string-null-observation-primary/1'
        disposition='REVISE_STRING_POINTER_NULL_OBSERVABILITY'
        compiler_head='';error=[string]$_.Exception.Message
        exception_type=$_.Exception.GetType().FullName
        script_line=[int]$_.InvocationInfo.ScriptLineNumber
        checks=$checks.ToArray();check_count=$checks.Count
        passed=@($checks|Where-Object{$_.passed}).Count;failed=1
        e1_contract_changed=$false;string_pointer_length_abi_changed=$false;os_imports_added=$false
    }
    try {
        [IO.File]::WriteAllText((Join-Path $candidateRoot 'PrimaryFailure.json'),($failure|ConvertTo-Json -Depth 16),$utf8)
        $manifest=Join-Path $candidateRoot 'manifest.tsv'
        $rows=[Collections.Generic.List[string]]::new()
        $prefix=$candidateRoot.TrimEnd([char[]]@([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar))+[IO.Path]::DirectorySeparatorChar
        foreach($file in (Get-ChildItem -LiteralPath $candidateRoot -File -Recurse|Sort-Object FullName)) {
            if($file.FullName -eq $manifest) {continue}
            $relative=$file.FullName.Substring($prefix.Length).Replace('\','/')
            $rows.Add(('{0}{1}{2}{1}{3}' -f (HashFile $file.FullName),[char]9,$file.Length,$relative))
        }
        [IO.File]::WriteAllLines($manifest,$rows,$utf8)
        if(Test-Path $packagePath){Remove-Item $packagePath -Force}
        [IO.Compression.ZipFile]::CreateFromDirectory($candidateRoot,$packagePath,[IO.Compression.CompressionLevel]::Optimal,$false)
    } catch { Write-Warning ('Could not package failure evidence: '+$_.Exception.Message) }
    Write-Error ('String-null primary qualification failed: '+$_.Exception.Message)
    exit 1
} finally {
    if($script:module -ne [IntPtr]::Zero -and $null -ne $native) {
        try {$arg=[object[]]::new(1);$arg[0]=$script:module;$null=$native.GetMethod('FreeLibrary').Invoke([object]$null,$arg)}catch{}
    }
}
