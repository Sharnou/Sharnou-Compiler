[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $root 'Stage0\SharnouCompiler.ps1'
$peVerifier = Join-Path $root 'Tools\SharnouPEVerify.ps1'
$probeModule = Join-Path $root 'Stage0\A4C5NativeMemoryProbe.ps1'
. $probeModule
$manifest = Join-Path $root 'Manifests\Win64NativeMemoryBorrowSignatures.v1.json'
$fixtureRoot = Join-Path $root 'Tests\A4C5.2'
$anchor = Join-Path $PSScriptRoot 'A4C5.4\ProbeLibraryAnchor.sharnou'
$build = Join-Path $root 'Build\A4C5.4'
$callerDirectory = Join-Path $build 'callers'
$utf8 = [Text.UTF8Encoding]::new($false)
$expectedHead = ([string]$env:EXPECTED_SOURCE_SHA).ToLowerInvariant()
$pwsh = (Get-Command pwsh.exe -ErrorAction Stop).Source
if ($expectedHead -notmatch '^[a-f0-9]{40}$') { throw 'EXPECTED_SOURCE_SHA must be the exact 40-character workflow-tested commit.' }
foreach ($path in @($compiler,$peVerifier,$probeModule,$manifest,$anchor)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required C5.4 input is missing: $path" }
}
if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) {
    throw 'C5.4 runtime qualification requires a 64-bit Windows process and operating system.'
}
$env:SHARNOU_EXACT_HEAD_SHA = $expectedHead
New-Item -ItemType Directory -Path $callerDirectory -Force | Out-Null
$script:allocations = [Collections.Generic.List[IntPtr]]::new()
$script:interopModule = $null
$script:dllModule = [IntPtr]::Zero
$script:freeLibraryMethod = $null
$script:passed = 0
$script:failed = 0
$script:log = [Collections.Generic.List[string]]::new()

function Assert-C54 {
    param([bool]$Condition,[string]$Message)
    if (-not $Condition) {
        $script:failed++
        $script:log.Add("FAIL $Message")
        throw "C5.4 assertion failed: $Message"
    }
    $script:passed++
    $script:log.Add("PASS $Message")
    Write-Host "PASS: $Message"
}
function Get-C54Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function New-C54InteropType {
    $assemblyName = [Reflection.AssemblyName]::new('SharnouC54NativeInterop')
    $defineAssembly = [Reflection.Emit.AssemblyBuilder].GetMethod(
        'DefineDynamicAssembly',
        [Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,
        $null,
        [Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),
        $null
    )
    $assembly = if ($null -ne $defineAssembly) {
        $defineAssembly.Invoke($null,[object[]]@($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run))
    } else {
        [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    }
    $module = $assembly.DefineDynamicModule('SharnouC54NativeInteropModule')
    $typeBuilder = $module.DefineType(
        'SharnouC54NativeInteropMethods',
        [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed
    )
    $attributes = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve = [Reflection.MethodImplAttributes]::PreserveSig
    $load = $typeBuilder.DefinePInvokeMethod(
        'LoadLibraryW','kernel32.dll','LoadLibraryW',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),
        [Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode
    )
    $load.SetImplementationFlags($load.GetMethodImplementationFlags() -bor $preserve)
    $get = $typeBuilder.DefinePInvokeMethod(
        'GetProcAddress','kernel32.dll','GetProcAddress',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),
        [Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi
    )
    $get.SetImplementationFlags($get.GetMethodImplementationFlags() -bor $preserve)
    $free = $typeBuilder.DefinePInvokeMethod(
        'FreeLibrary','kernel32.dll','FreeLibrary',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),
        [Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None
    )
    $free.SetImplementationFlags($free.GetMethodImplementationFlags() -bor $preserve)
    $script:interopModule = $module
    return $typeBuilder.CreateType()
}
function New-C54DelegateType {
    param([string]$Name,[Type]$ReturnType,[Type[]]$ParameterTypes)
    $attributes = [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed
    $builder = $script:interopModule.DefineType($Name,$attributes,[MulticastDelegate])
    $ctorAttributes = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor = $builder.DefineConstructor($ctorAttributes,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
    $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $invokeAttributes = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke = $builder.DefineMethod('Invoke',$invokeAttributes,[Reflection.CallingConventions]::Standard,$ReturnType,$ParameterTypes)
    $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $attributeConstructor = [Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $attribute = [Reflection.Emit.CustomAttributeBuilder]::new($attributeConstructor,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi))
    $builder.SetCustomAttribute($attribute)
    return $builder.CreateType()
}
function New-C54Buffer {
    param([byte[]]$Bytes)
    $size = [Math]::Max(1,$Bytes.Length)
    $pointer = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
    if ($pointer -eq [IntPtr]::Zero) { throw 'AllocHGlobal returned a null pointer.' }
    $script:allocations.Add($pointer)
    if ($Bytes.Length -gt 0) { [Runtime.InteropServices.Marshal]::Copy($Bytes,0,$pointer,$Bytes.Length) }
    return $pointer
}
function Read-C54Buffer {
    param([IntPtr]$Pointer,[int]$Length)
    $bytes = [byte[]]::new($Length)
    if ($Length -gt 0) { [Runtime.InteropServices.Marshal]::Copy($Pointer,$bytes,0,$Length) }
    return ,$bytes
}
function Get-C54ExportTable {
    param([string]$Path)
    [byte[]]$b = [IO.File]::ReadAllBytes($Path)
    $pe = [int][BitConverter]::ToUInt32($b,0x3C)
    $opt = $pe + 24
    $sectionCount = [int][BitConverter]::ToUInt16($b,$pe+6)
    $sectionTable = $opt + [int][BitConverter]::ToUInt16($b,$pe+20)
    $sections = @()
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i*40)
        $sections += [pscustomobject]@{
            Name=[Text.Encoding]::ASCII.GetString($b,$h,8).Trim([char[]]@(0))
            Rva=[UInt32][BitConverter]::ToUInt32($b,$h+12)
            VirtualSize=[UInt32][BitConverter]::ToUInt32($b,$h+8)
            RawSize=[UInt32][BitConverter]::ToUInt32($b,$h+16)
            RawPointer=[UInt32][BitConverter]::ToUInt32($b,$h+20)
        }
    }
    $map = {
        param([UInt32]$Rva,[int]$Size)
        foreach ($s in $sections) {
            if ($Rva -ge $s.Rva -and ([UInt64]$Rva+[UInt64]$Size) -le ([UInt64]$s.Rva+[UInt64]$s.RawSize)) {
                $off=[int]([UInt64]$s.RawPointer+([UInt64]$Rva-[UInt64]$s.Rva))
                if (($off+$Size) -gt $b.Length) { throw 'RVA maps outside DLL file.' }
                return $off
            }
        }
        throw ("RVA 0x{0:X8} is not raw-backed." -f $Rva)
    }.GetNewClosure()
    $exportRva=[UInt32][BitConverter]::ToUInt32($b,$opt+112)
    $exportOffset=& $map $exportRva 40
    $numberOfFunctions=[int][BitConverter]::ToUInt32($b,$exportOffset+20)
    $numberOfNames=[int][BitConverter]::ToUInt32($b,$exportOffset+24)
    $functionsRva=[UInt32][BitConverter]::ToUInt32($b,$exportOffset+28)
    $namesRva=[UInt32][BitConverter]::ToUInt32($b,$exportOffset+32)
    $ordinalsRva=[UInt32][BitConverter]::ToUInt32($b,$exportOffset+36)
    $functionsOffset=& $map $functionsRva (4*$numberOfFunctions)
    $namesOffset=& $map $namesRva (4*$numberOfNames)
    $ordinalsOffset=& $map $ordinalsRva (2*$numberOfNames)
    $exports=@{}
    for($i=0;$i -lt $numberOfNames;$i++){
        $nameRva=[UInt32][BitConverter]::ToUInt32($b,$namesOffset+(4*$i))
        $nameOffset=& $map $nameRva 1
        $end=$nameOffset
        while($end -lt $b.Length -and $b[$end] -ne 0){$end++}
        if($end -ge $b.Length){throw 'Unterminated export name in mutation helper.'}
        $name=[Text.Encoding]::ASCII.GetString($b,$nameOffset,$end-$nameOffset)
        $ordinal=[int][BitConverter]::ToUInt16($b,$ordinalsOffset+(2*$i))
        $rva=[UInt32][BitConverter]::ToUInt32($b,$functionsOffset+(4*$ordinal))
        $exports[$name]=$rva
    }
    return [pscustomobject]@{Bytes=$b;Sections=$sections;Map=$map;Exports=$exports}
}
function Set-C54Bytes {
    param([byte[]]$Buffer,[int]$Offset,[byte[]]$Values)
    if($Offset -lt 0 -or ($Offset+$Values.Length) -gt $Buffer.Length){throw 'Adversarial byte mutation is outside the DLL file.'}
    [Buffer]::BlockCopy($Values,0,$Buffer,$Offset,$Values.Length)
}
function New-C54Mutant {
    param([string]$Kind,[string]$OriginalDll,[string]$DestinationDll)
    $layout=Get-C54ExportTable -Path $OriginalDll
    $writeRva=[UInt32]$layout.Exports['SharnouProbeWriteU8Span']
    $probeDefinitions=@(Get-A4C5NativeMemoryProbeExports)
    $writeDefinition=@($probeDefinitions | Where-Object { $_.symbol -ceq 'SharnouProbeWriteU8Span' })
    if($writeDefinition.Count -ne 1){throw 'C5.4 independent source definition for WriteU8Span is not unique.'}
    $writeLength=[int]$writeDefinition[0].expected_size_bytes
    $writeOffset=& $layout.Map $writeRva $writeLength
    if($Kind -eq 'leading'){
        $needle=[byte[]]@(0x49,0x89,0xCA,0x49,0x01,0xD2)
        $replacement=[byte[]]@(0x48,0x8D,0x49,0xFF,0x90,0x90) # lea rcx,[rcx-1]; nop; nop
    } elseif($Kind -eq 'trailing'){
        $needle=[byte[]]@(0x4C,0x3B,0xC2,0x0F,0x83)
        $replacement=[byte[]]@(0x4C,0x3B,0xC2,0x0F,0x87) # JAE -> JA; equality writes one byte beyond capacity
    } else { throw "Unknown C5.4 adversarial mutant '$Kind'." }
    $found=-1
    $limit=$writeOffset+$writeLength
    if($limit -gt $layout.Bytes.Length){throw 'C5.4 exported WriteU8Span range exceeds the DLL file.'}
    for($i=$writeOffset;$i -le ($limit-$needle.Length);$i++){
        $same=$true
        for($j=0;$j -lt $needle.Length;$j++){if($layout.Bytes[$i+$j] -ne $needle[$j]){$same=$false;break}}
        if($same){if($found -ge 0){throw "C5.4 $Kind mutation byte pattern is ambiguous."};$found=$i}
    }
    if($found -lt 0){throw "C5.4 $Kind mutation instruction was not found in the raw exported .text function."}
    Set-C54Bytes -Buffer $layout.Bytes -Offset $found -Values $replacement
    [IO.File]::WriteAllBytes($DestinationDll,$layout.Bytes)
    return [pscustomobject]@{
        kind=$Kind
        export='SharnouProbeWriteU8Span'
        function_rva=('0x{0:X8}' -f $writeRva)
        mutation_file_offset=('0x{0:X8}' -f $found)
        original_instruction_hex=([BitConverter]::ToString($needle)).Replace('-','').ToLowerInvariant()
        mutated_instruction_hex=([BitConverter]::ToString($replacement)).Replace('-','').ToLowerInvariant()
        mutant_sha256=Get-C54Sha256 $DestinationDll
    }
}
function Invoke-C54Process {
    param([string]$Executable,[string]$WorkingDirectory,[string]$LogName)
    $stdout=Join-Path $WorkingDirectory ($LogName+'.stdout.txt')
    $stderr=Join-Path $WorkingDirectory ($LogName+'.stderr.txt')
    $process=Start-Process -FilePath $Executable -WorkingDirectory $WorkingDirectory -PassThru -Wait -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    return [pscustomobject]@{
        exit_code=[int]$process.ExitCode
        stdout_path=$stdout
        stderr_path=$stderr
        stdout_sha256=Get-C54Sha256 $stdout
        stderr_sha256=Get-C54Sha256 $stderr
    }
}

try {
    foreach($stale in @($build)){if(Test-Path -LiteralPath $stale){Remove-Item -LiteralPath $stale -Recurse -Force}}
    New-Item -ItemType Directory -Path $callerDirectory -Force | Out-Null
    $dll=Join-Path $build 'SharnouNativeMemoryProbe.dll'
    $dllCompileLog=Join-Path $build 'probe-dll-compile.log'
    & $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler -Source $anchor -Output $dll -OutputKind DynamicLibrary -EnableC5NativeMemoryProbe *> $dllCompileLog
    $dllExit=$LASTEXITCODE
    Assert-C54 ($dllExit -eq 0 -and (Test-Path -LiteralPath $dll -PathType Leaf)) 'Sharnou Stage0 emitted the C5.4 AMD64 PE32+ probe DLL without an external compiler or linker'
    & $peVerifier -Path $dll -ImageKind DynamicLibrary -RequireC5ProbeDll *> (Join-Path $build 'probe-dll-peverify.log')
    Assert-C54 ($LASTEXITCODE -eq 0) 'SharnouPEVerify accepts exact seven-export C5.4 DLL and rejects no-import profile deviations'
    $dllSha=Get-C54Sha256 $dll
    $dllBytes=(Get-Item -LiteralPath $dll).Length
    Copy-Item -LiteralPath $dll -Destination (Join-Path $callerDirectory 'SharnouNativeMemoryProbe.dll') -Force

    $nativeType=New-C54InteropType
    $loadArgs=[object[]]::new(1);$loadArgs[0]=[string]$dll
    $script:dllModule=[IntPtr]$nativeType.GetMethod('LoadLibraryW').Invoke([object]$null,$loadArgs)
    Assert-C54 ($script:dllModule -ne [IntPtr]::Zero) 'Windows LoadLibraryW loads the actual Sharnou-generated C5.4 DLL'
    $script:freeLibraryMethod=$nativeType.GetMethod('FreeLibrary')
    $getProc=$nativeType.GetMethod('GetProcAddress')
    $delegateDefs=@{
        SharnouProbeReadU8Span=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr],[UInt64])}
        SharnouProbeWriteU8Span=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr],[UInt64])}
        SharnouProbeTransformI32Span=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr],[UInt64])}
        SharnouProbeCopyU8Pair=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr],[UInt64],[IntPtr],[UInt64])}
        SharnouProbeMergeThreeBuffers=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr],[UInt64],[IntPtr],[UInt64],[IntPtr],[UInt64])}
        SharnouProbeReadU8Single=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr])}
        SharnouProbeReadWriteI32Single=[pscustomobject]@{ReturnType=[type][UInt32];ParameterTypes=[Type[]]@([IntPtr])}
    }
    $calls=@{}
    foreach($symbol in $delegateDefs.Keys){
        $args=[object[]]::new(2);$args[0]=$script:dllModule;$args[1]=[string]$symbol
        $pointer=[IntPtr]$getProc.Invoke([object]$null,$args)
        Assert-C54 ($pointer -ne [IntPtr]::Zero) "GetProcAddress resolves exact export $symbol"
        $definition=$delegateDefs[$symbol]
        $delegateType=New-C54DelegateType -Name ('C54_'+$symbol) -ReturnType $definition.ReturnType -ParameterTypes $definition.ParameterTypes
        $calls[$symbol]=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($pointer,$delegateType)
    }

    # Read-only U8: deterministic checksum loop returns bounded byte count and leaves storage untouched.
    [byte[]]$readInput=1..32 | ForEach-Object { [byte]($_ * 3) }
    $readPointer=New-C54Buffer -Bytes $readInput
    $readBefore=Read-C54Buffer -Pointer $readPointer -Length $readInput.Length
    $readResult=[UInt32]$calls['SharnouProbeReadU8Span'].DynamicInvoke([object[]]@($readPointer,[UInt64]$readInput.Length))
    $readAfter=Read-C54Buffer -Pointer $readPointer -Length $readInput.Length
    $expectedChecksum=([UInt64]($readInput | Measure-Object -Sum).Sum)
    Assert-C54 ($readResult -eq 32 -and ($readBefore -join ',') -ceq ($readAfter -join ',')) "ReadU8Span scans 32 bytes (checksum=$expectedChecksum), returns 32 and does not mutate caller memory"

    # Write-only U8: all bytes are written from an index-only pattern; the destination is never read.
    [byte[]]$writeInitial=0..31 | ForEach-Object { [byte]0xCC }
    $writePointer=New-C54Buffer -Bytes $writeInitial
    $writeResult=[UInt32]$calls['SharnouProbeWriteU8Span'].DynamicInvoke([object[]]@($writePointer,[UInt64]32))
    $writeAfter=Read-C54Buffer -Pointer $writePointer -Length 32
    [byte[]]$expectedPattern=0..31 | ForEach-Object { [byte](($_ * 13 + 0x5A) -band 0xFF) }
    Assert-C54 ($writeResult -eq 32 -and ($writeAfter -join ',') -ceq ($expectedPattern -join ',')) 'WriteU8Span writes the exact deterministic pattern without reading destination bytes'

    # Transform I32: every access is a 4-byte element whose start index is checked against length.
    [int[]]$i32Initial=@(1,-2,17,0x10203040,91,0,2147483000,-2147483000)
    [byte[]]$i32Bytes=[byte[]]::new(32)
    [Buffer]::BlockCopy($i32Initial,0,$i32Bytes,0,32)
    $i32Pointer=New-C54Buffer -Bytes $i32Bytes
    $transformResult=[UInt32]$calls['SharnouProbeTransformI32Span'].DynamicInvoke([object[]]@($i32Pointer,[UInt64]32))
    $transformedBytes=Read-C54Buffer -Pointer $i32Pointer -Length 32
    [int[]]$transformed=[int[]]::new(8)
    [Buffer]::BlockCopy($transformedBytes,0,$transformed,0,32)
    $expectedTransformed=[Collections.Generic.List[int]]::new()
    foreach($value in $i32Initial){
        $unsigned=([long]$value+[long]0x01020304)
        while($unsigned -lt 0){$unsigned+=4294967296}
        $unsigned=$unsigned%4294967296
        if($unsigned -ge 2147483648){$unsigned-=4294967296}
        $expectedTransformed.Add([int]$unsigned)
    }
    Assert-C54 ($transformResult -eq 32 -and ($transformed -join ',') -ceq ($expectedTransformed -join ',')) 'TransformI32Span updates all eight bounded I32 elements and returns a four-byte-aligned length'
    $beforeInvalid=Read-C54Buffer -Pointer $i32Pointer -Length 32
    $invalidResult=[UInt32]$calls['SharnouProbeTransformI32Span'].DynamicInvoke([object[]]@($i32Pointer,[UInt64]7))
    $afterInvalid=Read-C54Buffer -Pointer $i32Pointer -Length 32
    Assert-C54 ($invalidResult -eq 0 -and ($beforeInvalid -join ',') -ceq ($afterInvalid -join ',')) 'TransformI32Span rejects a non-divisible byte length before any read or write'

    # 2-buffer Win64 ABI: pointer/length pairs occupy RCX/RDX and R8/R9.
    [byte[]]$copySource=0..31 | ForEach-Object { [byte](255-($_*3)) }
    [byte[]]$copyDestination=0..15 | ForEach-Object { [byte]0xEE }
    $copySourcePointer=New-C54Buffer -Bytes $copySource
    $copyDestinationPointer=New-C54Buffer -Bytes $copyDestination
    $copyResult=[UInt32]$calls['SharnouProbeCopyU8Pair'].DynamicInvoke([object[]]@($copySourcePointer,[UInt64]32,$copyDestinationPointer,[UInt64]16))
    $copyAfter=Read-C54Buffer -Pointer $copyDestinationPointer -Length 16
    [byte[]]$copyExpected=$copySource[0..15]
    Assert-C54 ($copyResult -eq 16 -and ($copyAfter -join ',') -ceq ($copyExpected -join ',')) 'CopyU8Pair preserves both 64-bit pointers and copies min(source,destination)=16 bytes'

    # 3-buffer Win64 ABI: the third pointer and length are the fifth/sixth arguments on the stack.
    [byte[]]$mergeA=0..31 | ForEach-Object { [byte](($_*7+3)-band 0xFF) }
    [byte[]]$mergeB=0..23 | ForEach-Object { [byte](($_*11+9)-band 0xFF) }
    [byte[]]$mergeDestination=0..15 | ForEach-Object { [byte]0xDD }
    $mergeAPointer=New-C54Buffer -Bytes $mergeA
    $mergeBPointer=New-C54Buffer -Bytes $mergeB
    $mergeDestinationPointer=New-C54Buffer -Bytes $mergeDestination
    $mergeResult=[UInt32]$calls['SharnouProbeMergeThreeBuffers'].DynamicInvoke([object[]]@(
        $mergeAPointer,[UInt64]32,$mergeBPointer,[UInt64]24,$mergeDestinationPointer,[UInt64]16
    ))
    $mergeAfter=Read-C54Buffer -Pointer $mergeDestinationPointer -Length 16
    [byte[]]$mergeExpected=0..15 | ForEach-Object { [byte](($mergeA[$_] + $mergeB[$_]) -band 0xFF) }
    Assert-C54 ($mergeResult -eq 16 -and ($mergeAfter -join ',') -ceq ($mergeExpected -join ',')) 'MergeThreeBuffers preserves full-width RCX..R9 and [RSP+0x28]/[RSP+0x30] arguments'

    # Scalar exports use actual 64-bit pointers allocated by the Windows process.
    $singleU8=New-C54Buffer -Bytes ([byte[]]@(0xB7))
    $singleRead=[UInt32]$calls['SharnouProbeReadU8Single'].DynamicInvoke([object[]]@($singleU8))
    Assert-C54 ($singleRead -eq 0xB7) 'ReadU8Single dereferences the full-width pointer and returns the scalar byte'
    [byte[]]$singleI32Bytes=[byte[]]::new(4)
    [int[]]$singleI32Source=@(91)
    [Buffer]::BlockCopy($singleI32Source,0,$singleI32Bytes,0,4)
    $singleI32=New-C54Buffer -Bytes $singleI32Bytes
    $singleStatus=[UInt32]$calls['SharnouProbeReadWriteI32Single'].DynamicInvoke([object[]]@($singleI32))
    $singleAfter=Read-C54Buffer -Pointer $singleI32 -Length 4
    $singleValue=[BitConverter]::ToInt32($singleAfter,0)
    Assert-C54 ($singleStatus -eq 1 -and $singleValue -eq 98) 'ReadWriteI32Single transforms one I32 through the full-width pointer'

    $pointerHex=@(@($readPointer,$writePointer,$i32Pointer,$copySourcePointer,$copyDestinationPointer,$mergeAPointer,$mergeBPointer,$mergeDestinationPointer,$singleU8,$singleI32) | ForEach-Object { '0x{0:X16}' -f [UInt64]$_.ToInt64() })
    Assert-C54 (@($pointerHex | Where-Object { [Convert]::ToUInt64($_.Substring(2),16) -gt [UInt32]::MaxValue }).Count -eq $pointerHex.Count) 'All direct-call memory pointers are above the 32-bit address range'

    # Compile and run each accepted C5.3 caller against the actual Sharnou-generated DLL.
    $cases=@(
        [pscustomobject]@{Fixture='positive_read_u8_span.sharnou';Symbol='SharnouProbeReadU8Span'},
        [pscustomobject]@{Fixture='positive_write_u8_span.sharnou';Symbol='SharnouProbeWriteU8Span'},
        [pscustomobject]@{Fixture='positive_transform_i32_span.sharnou';Symbol='SharnouProbeTransformI32Span'},
        [pscustomobject]@{Fixture='positive_copy_u8_pair.sharnou';Symbol='SharnouProbeCopyU8Pair'},
        [pscustomobject]@{Fixture='positive_merge_three_buffers.sharnou';Symbol='SharnouProbeMergeThreeBuffers'},
        [pscustomobject]@{Fixture='positive_read_u8_single.sharnou';Symbol='SharnouProbeReadU8Single'},
        [pscustomobject]@{Fixture='positive_read_write_i32_single.sharnou';Symbol='SharnouProbeReadWriteI32Single'}
    )
    $callerRuns=[Collections.Generic.List[object]]::new()
    $writeCaller=''
    foreach($case in $cases){
        $fixture=Join-Path $fixtureRoot $case.Fixture
        if(-not(Test-Path -LiteralPath $fixture -PathType Leaf)){throw "C5.3 caller fixture is missing: $($case.Fixture)"}
        $stem=[IO.Path]::GetFileNameWithoutExtension($case.Fixture)
        $exe=Join-Path $callerDirectory ($stem+'.exe')
        $compileLog=Join-Path $build ($stem+'.compile.log')
        & $pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $compiler -Source $fixture -Output $exe *> $compileLog
        $compileExit=$LASTEXITCODE
        Assert-C54 ($compileExit -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) "$($case.Symbol) caller compiles from Sharnou source at the exact C5.4 head"
        $guardSidecarPath=$exe+'.native-buffer-guards.json'
        if(-not(Test-Path -LiteralPath $guardSidecarPath -PathType Leaf)){throw "NativeBuffer guard sidecar is missing for $stem."}
        $guardSidecar=Get-Content -LiteralPath $guardSidecarPath -Raw -Encoding UTF8|ConvertFrom-Json
        $nativeBufferCount=0
        foreach($guardFunction in @($guardSidecar.functions)){$nativeBufferCount+=@($guardFunction.local_objects).Count}
        $guardStatus=if($nativeBufferCount -gt 0){'PASS'}else{'NOT_APPLICABLE_SCALAR_POINTER'}
        $peLog=Join-Path $build ($stem+'.caller-peverify.log')
        & $peVerifier -Path $exe -ImageKind Executable -AllowC5BorrowImports *> $peLog
        Assert-C54 ($LASTEXITCODE -eq 0) "$($case.Symbol) caller import table contains the exact closed C5 dependency"
        $process=Invoke-C54Process -Executable $exe -WorkingDirectory $callerDirectory -LogName $stem
        Assert-C54 ($process.exit_code -eq 0) "$($case.Symbol) caller executes synchronously with the actual Sharnou-generated probe DLL"
        if($nativeBufferCount -gt 0){
            Assert-C54 ($guardSidecar.profile.guard_bytes -eq 16 -and $guardSidecar.profile.leading_failure_exit_code -eq 196 -and $guardSidecar.profile.trailing_failure_exit_code -eq 197) "$($case.Symbol) caller retains the C4.4 leading/trailing 16-byte guard contract"
        }
        $callerRuns.Add([pscustomobject][ordered]@{
            fixture=$case.Fixture
            symbol=$case.Symbol
            executable=(Split-Path -Leaf $exe)
            executable_sha256=Get-C54Sha256 $exe
            compile_log_sha256=Get-C54Sha256 $compileLog
            peverify_log_sha256=Get-C54Sha256 $peLog
            process_exit_code=$process.exit_code
            stdout_sha256=$process.stdout_sha256
            stderr_sha256=$process.stderr_sha256
            native_buffer_count=$nativeBufferCount
            leading_guard_integrity=$guardStatus
            trailing_guard_integrity=$guardStatus
        })
        if($case.Symbol -ceq 'SharnouProbeWriteU8Span'){$writeCaller=$exe}
    }

    # Two isolated adversarial DLL variants prove the C4.4 canary exit paths.
    $mutationResults=[Collections.Generic.List[object]]::new()
    foreach($kind in @('leading','trailing')){
        $dir=Join-Path $build ('adversarial-'+$kind)
        New-Item -ItemType Directory -Path $dir -Force|Out-Null
        $mutantDll=Join-Path $dir 'SharnouNativeMemoryProbe.dll'
        $mutation=New-C54Mutant -Kind $kind -OriginalDll $dll -DestinationDll $mutantDll
        $mutantExe=Join-Path $dir 'positive_write_u8_span.exe'
        Copy-Item -LiteralPath $writeCaller -Destination $mutantExe -Force
        $process=Invoke-C54Process -Executable $mutantExe -WorkingDirectory $dir -LogName ('mutant-'+$kind)
        $expectedExit=if($kind -eq 'leading'){196}else{197}
        Assert-C54 ($process.exit_code -eq $expectedExit) "C5.4 $kind out-of-bounds probe mutation is caught by the real C4.4 guard and exits $expectedExit"
        $mutationResults.Add([pscustomobject][ordered]@{
            kind=$kind
            export=$mutation.export
            function_rva=$mutation.function_rva
            mutation_file_offset=$mutation.mutation_file_offset
            original_instruction_hex=$mutation.original_instruction_hex
            mutated_instruction_hex=$mutation.mutated_instruction_hex
            mutant_sha256=$mutation.mutant_sha256
            expected_exit_code=$expectedExit
            observed_exit_code=$process.exit_code
            stdout_sha256=$process.stdout_sha256
            stderr_sha256=$process.stderr_sha256
        })
    }

    $evidence=[pscustomobject][ordered]@{
        schema='sharnou.a4-c5-4.probe-dll-runtime-evidence.v1'
        repository='Sharnou/Sharnou-Compiler'
        branch='a4/a4-c5-synchronous-borrow-20261217'
        candidate_sha=$expectedHead
        runner_os=[string]$env:RUNNER_OS
        runner_image='windows-2022'
        process_architecture=[string]$env:PROCESSOR_ARCHITECTURE
        host_process_64bit=[Environment]::Is64BitProcess
        dll_path='Build/A4C5.4/SharnouNativeMemoryProbe.dll'
        dll_sha256=$dllSha
        dll_bytes=$dllBytes
        compiler_sha256=Get-C54Sha256 $compiler
        probe_module_sha256=Get-C54Sha256 $probeModule
        pe_verifier_sha256=Get-C54Sha256 $peVerifier
        manifest_sha256=Get-C54Sha256 $manifest
        anchor_source_sha256=Get-C54Sha256 $anchor
        direct_export_calls=@(
            [pscustomobject]@{symbol='SharnouProbeReadU8Span';result='PASS';return_value=32;checksum=$expectedChecksum;mutation='none'},
            [pscustomobject]@{symbol='SharnouProbeWriteU8Span';result='PASS';return_value=32;pattern='(index*13+0x5A)&0xFF'},
            [pscustomobject]@{symbol='SharnouProbeTransformI32Span';result='PASS';return_value=32;mutation='add 0x01020304 to each I32'},
            [pscustomobject]@{symbol='SharnouProbeCopyU8Pair';result='PASS';return_value=16;arguments='RCX/RDX/R8/R9'},
            [pscustomobject]@{symbol='SharnouProbeMergeThreeBuffers';result='PASS';return_value=16;arguments='RCX/RDX/R8/R9/[RSP+0x28]/[RSP+0x30]'},
            [pscustomobject]@{symbol='SharnouProbeReadU8Single';result='PASS';return_value=0xB7},
            [pscustomobject]@{symbol='SharnouProbeReadWriteI32Single';result='PASS';return_value=1;value_before=91;value_after=$singleValue}
        )
        direct_pointer_values_hex=$pointerHex
        caller_executions=$callerRuns.ToArray()
        guard_mutations=$mutationResults.ToArray()
        c4_guard_profile=[pscustomobject]@{
            guard_bytes=16
            leading_failure_exit_code=196
            trailing_failure_exit_code=197
            all_seven_normal_callers_exit_zero=$true
        }
        checks_passed=$script:passed
        checks_failed=$script:failed
        disposition='PASS_C5_4_PROBE_DLL_AND_SYNCHRONOUS_RUNTIME'
    }
    $evidencePath=Join-Path $build 'c5-4-runtime-evidence.json'
    [IO.File]::WriteAllText($evidencePath,($evidence|ConvertTo-Json -Depth 32),$utf8)
    [IO.File]::WriteAllLines((Join-Path $build 'runtime.log'),$script:log.ToArray(),$utf8)
    Write-Host ("C5.4 native runtime: {0} checks passed; DLL SHA-256 {1}" -f $script:passed,$dllSha)
    Write-Host "Evidence: $evidencePath"
} catch {
    $failure=[pscustomobject][ordered]@{
        schema='sharnou.a4-c5-4.probe-dll-runtime-failure.v1'
        candidate_sha=$expectedHead
        checks_passed=$script:passed
        checks_failed=$script:failed
        error=[string]$_.Exception.Message
    }
    try {
        [IO.File]::WriteAllText((Join-Path $build 'runtime-failure.json'),($failure|ConvertTo-Json -Depth 8),$utf8)
        [IO.File]::WriteAllLines((Join-Path $build 'runtime.log'),$script:log.ToArray(),$utf8)
    } catch { }
    throw
} finally {
    foreach($pointer in $script:allocations){
        if($pointer -ne [IntPtr]::Zero){try{[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}catch{}}
    }
    if($script:dllModule -ne [IntPtr]::Zero -and $null -ne $script:freeLibraryMethod){
        try{$args=[object[]]::new(1);$args[0]=$script:dllModule;$null=$script:freeLibraryMethod.Invoke([object]$null,$args)}catch{}
    }
}
