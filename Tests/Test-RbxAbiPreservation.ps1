[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$source = Join-Path $repoRoot 'Examples\NC3B\RbxAbiProbe.sharnou'
$build = Join-Path $repoRoot 'Build\NC3B\RbxAbi'
$dllPath = Join-Path $build 'SharnouRbxAbi.dll'
$disabledPath = Join-Path $build 'DisabledIntrinsic.dll'
$evidencePath = Join-Path $build 'rbx-abi-preservation-evidence.json'
$utf8 = [Text.UTF8Encoding]::new($false)
$script:passed = 0
$script:failed = 0
$script:module = [IntPtr]::Zero
$script:shimMemory = [IntPtr]::Zero
$script:functionTable = [IntPtr]::Zero
$script:functionTableRegistered = $false
$script:allocations = [Collections.Generic.List[IntPtr]]::new()
$script:nativeType = $null

function Record-Result {
    param([string] $Name, [bool] $Success, [string] $Detail = '')
    if ($Success) {
        $script:passed++
        Write-Host "PASS: $Name" -ForegroundColor Green
    } else {
        $script:failed++
        Write-Host "FAIL: $Name - $Detail" -ForegroundColor Red
    }
}
function Get-FileSha256 {
    param([string] $Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try { ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $sha.Dispose() }
}
function Get-TextSection {
    param([byte[]] $Bytes)
    if ($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Invalid DOS image.' }
    $pe = [BitConverter]::ToInt32($Bytes, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Bytes.Length) { throw 'Invalid PE header offset.' }
    if ($Bytes[$pe] -ne 0x50 -or $Bytes[$pe + 1] -ne 0x45) { throw 'Invalid PE signature.' }
    $count = [BitConverter]::ToUInt16($Bytes, $pe + 6)
    $optionalSize = [BitConverter]::ToUInt16($Bytes, $pe + 20)
    $table = $pe + 24 + $optionalSize
    for ($i = 0; $i -lt $count; $i++) {
        $h = $table + ($i * 40)
        $name = [Text.Encoding]::ASCII.GetString($Bytes, $h, 8).Trim([char[]]@(0))
        if ($name -eq '.text') {
            return [pscustomobject]@{
                Offset = [int][BitConverter]::ToUInt32($Bytes, $h + 20)
                Size = [int][BitConverter]::ToUInt32($Bytes, $h + 16)
            }
        }
    }
    throw 'PE .text section is missing.'
}
function Test-RbxSaveRestoreSequence {
    param([byte[]] $Image, [int] $Offset, [int] $Length)
    # NC.3B.3A requires a whole-function PUSH RBX before the body and a matching
    # reverse-order POP RBX in the legal common epilogue. Body-only frame slots
    # are no longer the accepted ABI-preservation mechanism.
    $end = $Offset + $Length
    $sentinel = [UInt64]0x1122334455667788
    for ($i = $Offset; $i -le ($end - 2); $i++) {
        if ($Image[$i] -ne 0x55 -or $Image[$i+1] -ne 0x53) { continue } # push rbp; push rbx
        $clobber = -1
        $epilogue = -1
        for ($j = $i + 2; $j -le ($end - 10); $j++) {
            if ($Image[$j] -eq 0x48 -and $Image[$j+1] -eq 0xBB) {
                $observed = [BitConverter]::ToUInt64($Image,$j+2)
                if ($observed -eq $sentinel) { $clobber = $j; break }
            }
        }
        if ($clobber -lt 0) { continue }
        for ($j = $clobber + 10; $j -le ($end - 10); $j++) {
            if ($Image[$j] -eq 0x48 -and $Image[$j+1] -eq 0x8D -and $Image[$j+2] -eq 0xA5) {
                $disp = [BitConverter]::ToInt32($Image,$j+3)
                $tail = $j + 7
                if ($Image[$tail] -eq 0x5B -and $Image[$tail+1] -eq 0x5D -and $Image[$tail+2] -eq 0xC3) {
                    $epilogue = $j
                    return [pscustomobject]@{
                        Found=$true
                        ProloguePushOffset=$i
                        ClobberOffset=$clobber
                        EpilogueOffset=$epilogue
                        StackTrimDisplacement=$disp
                        Clobber=$sentinel
                    }
                }
            }
        }
    }
    return [pscustomobject]@{ Found=$false; ProloguePushOffset=-1; ClobberOffset=-1; EpilogueOffset=-1; StackTrimDisplacement=0; Clobber=[UInt64]0 }
}
function New-DynamicAssembly {
    param([Reflection.AssemblyName] $Name)
    # .NET (Core/5+) exposes AssemblyBuilder.DefineDynamicAssembly; .NET
    # Framework exposes the equivalent on AppDomain. Keep both runtimes usable.
    $method = [Reflection.Emit.AssemblyBuilder].GetMethod(
        'DefineDynamicAssembly',
        [Reflection.BindingFlags]::Public -bor [Reflection.BindingFlags]::Static,
        $null,
        [Type[]]@([Reflection.AssemblyName],[Reflection.Emit.AssemblyBuilderAccess]),
        $null
    )
    if ($null -ne $method) {
        return $method.Invoke($null,[object[]]@($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run))
    }
    return [AppDomain]::CurrentDomain.DefineDynamicAssembly($Name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
}
function New-NativeInteropType {
    $assemblyName = [Reflection.AssemblyName]::new('SharnouRbxInterop')
    $assembly = New-DynamicAssembly -Name $assemblyName
    $module = $assembly.DefineDynamicModule('SharnouRbxInteropModule')
    $typeBuilder = $module.DefineType('SharnouRbxInteropMethods', [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve = [Reflection.MethodImplAttributes]::PreserveSig

    $load = $typeBuilder.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$attrs,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
    $load.SetImplementationFlags($load.GetMethodImplementationFlags() -bor $preserve)
    $get = $typeBuilder.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$attrs,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[string]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Ansi)
    $get.SetImplementationFlags($get.GetMethodImplementationFlags() -bor $preserve)
    $free = $typeBuilder.DefinePInvokeMethod('FreeLibrary','kernel32.dll','FreeLibrary',$attrs,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $free.SetImplementationFlags($free.GetMethodImplementationFlags() -bor $preserve)

    $alloc = $typeBuilder.DefinePInvokeMethod('VirtualAlloc','kernel32.dll','VirtualAlloc',$attrs,[Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[UIntPtr],[UInt32],[UInt32]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $alloc.SetImplementationFlags($alloc.GetMethodImplementationFlags() -bor $preserve)
    $protect = $typeBuilder.DefinePInvokeMethod('VirtualProtect','kernel32.dll','VirtualProtect',$attrs,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UIntPtr],[UInt32],[UInt32].MakeByRefType()),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $null = $protect.DefineParameter(4,[Reflection.ParameterAttributes]::Out,'oldProtect')
    $protect.SetImplementationFlags($protect.GetMethodImplementationFlags() -bor $preserve)
    $release = $typeBuilder.DefinePInvokeMethod('VirtualFree','kernel32.dll','VirtualFree',$attrs,[Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UIntPtr],[UInt32]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $release.SetImplementationFlags($release.GetMethodImplementationFlags() -bor $preserve)

    $add = $typeBuilder.DefinePInvokeMethod('RtlAddFunctionTable','kernel32.dll','RtlAddFunctionTable',$attrs,[Reflection.CallingConventions]::Standard,[byte],[Type[]]@([IntPtr],[UInt32],[UInt64]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $add.SetImplementationFlags($add.GetMethodImplementationFlags() -bor $preserve)
    $delete = $typeBuilder.DefinePInvokeMethod('RtlDeleteFunctionTable','kernel32.dll','RtlDeleteFunctionTable',$attrs,[Reflection.CallingConventions]::Standard,[byte],[Type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::None)
    $delete.SetImplementationFlags($delete.GetMethodImplementationFlags() -bor $preserve)
    return $typeBuilder.CreateType()
}
function New-UnmanagedDelegateType {
    param([Reflection.Emit.ModuleBuilder] $Module, [string] $Name, [Type] $ReturnType, [Type[]] $ParameterTypes)
    $attrs = [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed
    $builder = $Module.DefineType($Name, $attrs, [MulticastDelegate])
    $ctorAttrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor = $builder.DefineConstructor($ctorAttrs,[Reflection.CallingConventions]::Standard,[Type[]]@([object],[IntPtr]))
    $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $invokeAttrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke = $builder.DefineMethod('Invoke',$invokeAttrs,$ReturnType,$ParameterTypes)
    $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $unmanagedCtor = [Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $attribute = [Reflection.Emit.CustomAttributeBuilder]::new($unmanagedCtor,[object[]]@([Runtime.InteropServices.CallingConvention]::Winapi))
    $builder.SetCustomAttribute($attribute)
    return $builder.CreateType()
}

try {
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'NC.3B.2 requires a 64-bit Windows runner and 64-bit PowerShell host.' }
    foreach ($required in @($compiler,$verifier,$source)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required NC.3B.2 input is missing: $required" }
    }
    New-Item -ItemType Directory -Path $build -Force | Out-Null
    foreach ($old in @($dllPath,$disabledPath,$evidencePath)) {
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force }
    }

    $disabledDiagnostic = ''
    $disabledRejected = $false
    try {
        & $compiler -Source $source -Output $disabledPath -OutputKind DynamicLibrary
    } catch {
        $disabledDiagnostic = [string]$_.Exception.Message
        $disabledRejected = $true
    }
    Record-Result -Name 'Test-only RBX intrinsic is unavailable without explicit compiler qualification switch' -Success ($disabledRejected -and $disabledDiagnostic -match 'line\s+\d+,\s*column\s+\d+' -and -not (Test-Path -LiteralPath $disabledPath)) -Detail $disabledDiagnostic

    & $compiler -Source $source -Output $dllPath -OutputKind DynamicLibrary -EnableInternalAbiTestIntrinsics
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw 'Compiler did not produce the RBX ABI qualification DLL.' }
    Record-Result -Name 'Sharnou compiler emits the gated RBX ABI test DLL' -Success $true
    & $verifier -Path $dllPath -ImageKind DynamicLibrary
    Record-Result -Name 'PE verifier accepts the no-import PE32+ ABI test DLL' -Success $true

    $image = [IO.File]::ReadAllBytes($dllPath)
    $text = Get-TextSection -Bytes $image
    $sequence = Test-RbxSaveRestoreSequence -Image $image -Offset $text.Offset -Length $text.Size
    Record-Result -Name 'Emitted function prologue pushes RBX, body deliberately clobbers it, and legal common epilogue POP restores it' -Success $sequence.Found -Detail "Prologue/clobber/epilogue sequence was not found in .text; result=$($sequence | ConvertTo-Json -Compress)"

    $script:nativeType = New-NativeInteropType
    $loadArgs = [object[]]::new(1); $loadArgs[0] = [string]$dllPath
    $script:module = [IntPtr]$script:nativeType.GetMethod('LoadLibraryW').Invoke($null,$loadArgs)
    Record-Result -Name 'LoadLibraryW loads the Sharnou-generated ABI test DLL' -Success ($script:module -ne [IntPtr]::Zero)
    if ($script:module -eq [IntPtr]::Zero) { throw 'LoadLibraryW returned NULL.' }

    $getArgs = [object[]]::new(2); $getArgs[0] = $script:module; $getArgs[1] = 'Sharnou_RE_RbxAbiProbe'
    $functionPointer = [IntPtr]$script:nativeType.GetMethod('GetProcAddress').Invoke($null,$getArgs)
    Record-Result -Name 'GetProcAddress resolves the exact RBX probe export' -Success ($functionPointer -ne [IntPtr]::Zero)
    if ($functionPointer -eq [IntPtr]::Zero) { throw 'RBX probe export was not found.' }

    $assemblyName = [Reflection.AssemblyName]::new('SharnouRbxDelegates')
    $assembly = New-DynamicAssembly -Name $assemblyName
    $moduleBuilder = $assembly.DefineDynamicModule('SharnouRbxDelegatesModule')
    $params = [Type[]]@([IntPtr],[UInt32],[IntPtr],[UInt32])
    $exportType = New-UnmanagedDelegateType -Module $moduleBuilder -Name 'SharnouRbxExportDelegate' -ReturnType ([int]) -ParameterTypes $params
    $shimType = New-UnmanagedDelegateType -Module $moduleBuilder -Name 'SharnouRbxCallerShimDelegate' -ReturnType ([UInt64]) -ParameterTypes $params
    $export = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($functionPointer,$exportType)
    Record-Result -Name 'Managed host binds the native four-slot pointer/length export signature' -Success ($null -ne $export)

    $inputBuffer = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
    $outputBuffer = [Runtime.InteropServices.Marshal]::AllocHGlobal(16)
    $script:allocations.Add($inputBuffer); $script:allocations.Add($outputBuffer)
    [Runtime.InteropServices.Marshal]::WriteByte($inputBuffer,0,[byte]0x49)
    [Runtime.InteropServices.Marshal]::WriteByte($outputBuffer,0,[byte]0x4F)
    $directStatus = [int]$export.DynamicInvoke([object[]]@($inputBuffer,[UInt32]1,$outputBuffer,[UInt32]1))
    Record-Result -Name 'Direct native export call returns its documented success status' -Success ($directStatus -eq 1) -Detail "Observed status $directStatus"

    # Build a tiny test caller whose own unwind description is registered with the OS.
    # It seeds RBX with a sentinel, calls the Sharnou export, captures RBX after return,
    # and restores its own caller's RBX before returning the observed sentinel.
    $sentinel = [UInt64]::Parse('A1B2C3D4E5F60718',[Globalization.NumberStyles]::HexNumber)
    $bytes = [Collections.Generic.List[byte]]::new()
    $bytes.AddRange([byte[]]@(0x53,0x48,0x83,0xEC,0x20)) # push rbx; sub rsp,32 (valid x64 prologue)
    $bytes.AddRange([byte[]]@(0x48,0xBB)); $bytes.AddRange([BitConverter]::GetBytes($sentinel)) # mov rbx,sentinel
    $bytes.AddRange([byte[]]@(0x49,0xBB)); $bytes.AddRange([BitConverter]::GetBytes([UInt64]$functionPointer.ToInt64())) # mov r11,target
    $bytes.AddRange([byte[]]@(0x41,0xFF,0xD3,0x48,0x89,0xD8,0x48,0x83,0xC4,0x20,0x5B,0xC3)) # call r11; mov rax,rbx; add rsp,32; pop rbx; ret
    $shimCode = $bytes.ToArray()
    $script:shimMemory = [IntPtr]$script:nativeType.GetMethod('VirtualAlloc').Invoke($null,[object[]]@([IntPtr]::Zero,[UIntPtr]::new([UInt64]4096),[UInt32]0x3000,[UInt32]0x04))
    Record-Result -Name 'VirtualAlloc reserves a test thunk page' -Success ($script:shimMemory -ne [IntPtr]::Zero)
    if ($script:shimMemory -eq [IntPtr]::Zero) { throw 'VirtualAlloc failed for the RBX caller thunk.' }
    [Runtime.InteropServices.Marshal]::Copy($shimCode,0,$script:shimMemory,$shimCode.Length)
    $script:functionTable = [IntPtr]::Add($script:shimMemory,0x100)
    [Runtime.InteropServices.Marshal]::WriteInt32($script:functionTable,0,0)
    [Runtime.InteropServices.Marshal]::WriteInt32($script:functionTable,4,$shimCode.Length)
    [Runtime.InteropServices.Marshal]::WriteInt32($script:functionTable,8,0x180)
    $unwind = [byte[]]@(0x01,0x05,0x02,0x00,0x05,0x32,0x01,0x30)
    [Runtime.InteropServices.Marshal]::Copy($unwind,0,[IntPtr]::Add($script:shimMemory,0x180),$unwind.Length)
    $oldProtect = [UInt32]0
    $protectArgs = [object[]]::new(4)
    $protectArgs[0] = $script:shimMemory
    $protectArgs[1] = [UIntPtr]::new([UInt64]4096)
    $protectArgs[2] = [UInt32]0x20 # PAGE_EXECUTE_READ
    $protectArgs[3] = $oldProtect
    $isRx = [bool]$script:nativeType.GetMethod('VirtualProtect').Invoke($null,$protectArgs)
    Record-Result -Name 'Caller thunk page is changed from RW to RX before execution' -Success $isRx
    if (-not $isRx) { throw 'VirtualProtect could not set PAGE_EXECUTE_READ on caller thunk.' }

    $addArgs = [object[]]::new(3)
    $addArgs[0] = $script:functionTable
    $addArgs[1] = [UInt32]1
    $addArgs[2] = [UInt64]$script:shimMemory.ToInt64()
    $addResult = [byte]$script:nativeType.GetMethod('RtlAddFunctionTable').Invoke($null,$addArgs)
    $script:functionTableRegistered = ($addResult -ne 0)
    Record-Result -Name 'RtlAddFunctionTable registers the test caller prologue/unwind description' -Success $script:functionTableRegistered
    if (-not $script:functionTableRegistered) { throw 'RtlAddFunctionTable rejected the test thunk unwind record.' }

    $shim = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($script:shimMemory,$shimType)
    $observed = [UInt64]$shim.DynamicInvoke([object[]]@($inputBuffer,[UInt32]1,$outputBuffer,[UInt32]1))
    Record-Result -Name 'Native caller observes the original RBX sentinel unchanged after the Sharnou export returns' -Success ($observed -eq $sentinel) -Detail ("Expected 0x{0:X16}; observed 0x{1:X16}" -f $sentinel,$observed)

    $total = $script:passed + $script:failed
    $evidence = [pscustomobject][ordered]@{
        schema_id = 'SHARNOU.NC3B2_RBX_ABI_PRESERVATION_EVIDENCE'
        schema_version = '1.0.0'
        repository = 'Sharnou/Sharnou-Compiler'
        branch = if (-not [string]::IsNullOrEmpty([string]$env:QUALIFIED_SOURCE_REF)) { [string]$env:QUALIFIED_SOURCE_REF } elseif (-not [string]::IsNullOrEmpty([string]$env:GITHUB_HEAD_REF)) { [string]$env:GITHUB_HEAD_REF } else { [string]$env:GITHUB_REF_NAME }
        source_head_sha = (& git rev-parse HEAD).Trim()
        workflow_run_id = [string]$env:GITHUB_RUN_ID
        workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
        runner_os = [string]$env:RUNNER_OS
        runner_architecture = [string]$env:PROCESSOR_ARCHITECTURE
        tests = $total
        passed = $script:passed
        failed = $script:failed
        output_dll_sha256 = Get-FileSha256 -Path $dllPath
        output_dll_bytes = (Get-Item -LiteralPath $dllPath).Length
        compiler_sha256 = Get-FileSha256 -Path $compiler
        verifier_sha256 = Get-FileSha256 -Path $verifier
        fixture_sha256 = Get-FileSha256 -Path $source
        test_sha256 = Get-FileSha256 -Path $MyInvocation.MyCommand.Path
        stack_trim_displacement = $sequence.StackTrimDisplacement
        prologue_push_offset = $sequence.ProloguePushOffset
        body_clobber_offset = $sequence.ClobberOffset
        legal_epilogue_offset = $sequence.EpilogueOffset
        test_clobber_value_hex = ('0x{0:X16}' -f $sequence.Clobber)
        caller_sentinel_hex = ('0x{0:X16}' -f $sentinel)
        observed_rbx_hex = ('0x{0:X16}' -f $observed)
        result = 'PASS_RBX_PROLOGUE_PUSH_AND_EPILOGUE_POP_TEST_ONLY'
        explicit_nonclaims = @('no CPUID instruction emitted or executed','no XGETBV instruction emitted or executed','no nonvolatile register save/restore unwind metadata added to Sharnou functions','no general PE unwind qualification','no arbitrary memory access API','no processor identity or feature profile')
    }
    [IO.File]::WriteAllText($evidencePath,($evidence | ConvertTo-Json -Depth 8),$utf8)
    Write-Host ("NC.3B.2 RBX ABI tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,$total)
    Write-Host ("DLL SHA-256: " + $evidence.output_dll_sha256)
    if ($script:failed -ne 0 -or $total -ne 12) { throw "NC.3B.2 test accounting failed: expected 12, observed $total, failures $($script:failed)." }
} catch {
    if ($script:failed -eq 0) { $script:failed = 1 }
    Write-Host ("NC.3B.2 RBX ABI tests: {0} passed, {1} failed, {2} total." -f $script:passed,$script:failed,($script:passed+$script:failed))
    Write-Error $_
    exit 1
} finally {
    if ($script:functionTableRegistered -and $null -ne $script:nativeType) {
        try { $null = $script:nativeType.GetMethod('RtlDeleteFunctionTable').Invoke($null,[object[]]@($script:functionTable)) } catch { }
    }
    if ($script:shimMemory -ne [IntPtr]::Zero -and $null -ne $script:nativeType) {
        try { $null = $script:nativeType.GetMethod('VirtualFree').Invoke($null,[object[]]@($script:shimMemory,[UIntPtr]::new([UInt64]0),[UInt32]0x8000)) } catch { }
    }
    if ($script:module -ne [IntPtr]::Zero -and $null -ne $script:nativeType) {
        try { $null = $script:nativeType.GetMethod('FreeLibrary').Invoke($null,[object[]]@($script:module)) } catch { }
    }
    foreach ($ptr in $script:allocations) {
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
    }
}
