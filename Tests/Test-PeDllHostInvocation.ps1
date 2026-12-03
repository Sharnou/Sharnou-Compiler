[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$dllPath = Join-Path $repoRoot 'Build\PeDllExports\Sharnou.dll'
$build = Join-Path $repoRoot 'Build\PeDllExports'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:failed = 0
$script:dllModule = [IntPtr]::Zero
$freeMethod = $null
$script:allocations = New-Object 'System.Collections.Generic.List[System.IntPtr]'

function Record-Result {
    param([string] $Name, [bool] $Passed, [string] $Detail = '')
    if ($Passed) { $script:passed++; Write-Host ('PASS: ' + $Name) }
    else { $script:failed++; Write-Host ('FAIL: ' + $Name + ' — ' + $Detail); throw $Detail }
}
function Get-FileSha256 {
    param([string] $Path)
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function New-NativeInteropType {
    $assemblyName = New-Object Reflection.AssemblyName('SharnouNativeInterop')
    $assembly = [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName, [Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module = $assembly.DefineDynamicModule('SharnouNativeInteropModule')
    $typeBuilder = $module.DefineType('SharnouNativeInteropMethods', [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve = [Reflection.MethodImplAttributes]::PreserveSig

    $load = $typeBuilder.DefinePInvokeMethod(
        'LoadLibraryW', 'kernel32.dll', 'LoadLibraryW', $attrs,
        [Reflection.CallingConventions]::Standard, [IntPtr], [Type[]]@([string]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Unicode
    )
    $load.SetImplementationFlags($load.GetMethodImplementationFlags() -bor $preserve)

    $get = $typeBuilder.DefinePInvokeMethod(
        'GetProcAddress', 'kernel32.dll', 'GetProcAddress', $attrs,
        [Reflection.CallingConventions]::Standard, [IntPtr], [Type[]]@([IntPtr], [string]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::Ansi
    )
    $get.SetImplementationFlags($get.GetMethodImplementationFlags() -bor $preserve)

    $free = $typeBuilder.DefinePInvokeMethod(
        'FreeLibrary', 'kernel32.dll', 'FreeLibrary', $attrs,
        [Reflection.CallingConventions]::Standard, [bool], [Type[]]@([IntPtr]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $free.SetImplementationFlags($free.GetMethodImplementationFlags() -bor $preserve)
    return $typeBuilder.CreateType()
}
function New-DecoderDelegateType {
    param([Reflection.Emit.ModuleBuilder] $Module)
    $attrs = [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Class -bor [Reflection.TypeAttributes]::Sealed
    $builder = $Module.DefineType('SharnouStringPairExportDelegate', $attrs, [MulticastDelegate])
    $ctorAttrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::RTSpecialName
    $ctor = $builder.DefineConstructor($ctorAttrs, [Reflection.CallingConventions]::Standard, [Type[]]@([object], [IntPtr]))
    $ctor.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $invokeAttrs = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::HideBySig -bor [Reflection.MethodAttributes]::Virtual
    $invoke = $builder.DefineMethod('Invoke', $invokeAttrs, [int], [Type[]]@([IntPtr], [UInt32], [IntPtr], [UInt32]))
    $invoke.SetImplementationFlags([Reflection.MethodImplAttributes]::Runtime -bor [Reflection.MethodImplAttributes]::Managed)
    $unmanagedCtor = [Runtime.InteropServices.UnmanagedFunctionPointerAttribute].GetConstructor([Type[]]@([Runtime.InteropServices.CallingConvention]))
    $unmanagedAttribute = [Reflection.Emit.CustomAttributeBuilder]::new($unmanagedCtor, [object[]]@([Runtime.InteropServices.CallingConvention]::Winapi))
    $builder.SetCustomAttribute($unmanagedAttribute)
    return $builder.CreateType()
}
function New-AsciiBuffer {
    param([string] $Value)
    $bytes = [Text.Encoding]::ASCII.GetBytes($Value)
    $ptr = [Runtime.InteropServices.Marshal]::AllocHGlobal([Math]::Max(1, $bytes.Length))
    if ($ptr -eq [IntPtr]::Zero) { throw 'Marshal.AllocHGlobal returned a null pointer.' }
    $script:allocations.Add($ptr)
    if ($bytes.Length -gt 0) { [Runtime.InteropServices.Marshal]::Copy($bytes, 0, $ptr, $bytes.Length) }
    return [pscustomobject]@{ Pointer = $ptr; Length = [UInt32]$bytes.Length; Bytes = $bytes }
}
function New-ParallelNativeCall {
    param([Type] $DelegateType)
    $dynamic = [System.Reflection.Emit.DynamicMethod]::new(
        'SharnouNativeExportWorker',
        [void],
        [Type[]]@([object]),
        [System.Threading.WaitCallback].Module,
        $true
    )
    $il = $dynamic.GetILGenerator()
    $state = $il.DeclareLocal([object[]])
    $result = $il.DeclareLocal([int])
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldarg_0)
    $il.Emit([System.Reflection.Emit.OpCodes]::Castclass, [object[]])
    $il.Emit([System.Reflection.Emit.OpCodes]::Stloc, $state)

    # state[0] is the strongly typed native export delegate.
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $state)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldc_I4_0)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldelem_Ref)
    $il.Emit([System.Reflection.Emit.OpCodes]::Castclass, $DelegateType)
    # state[1..4] are the exact Win64 pointer/length argument tuple.
    for ($i = 1; $i -le 4; $i++) {
        $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $state)
        switch ($i) {
            1 { $slot = [System.Reflection.Emit.OpCodes]::Ldc_I4_1 }
            2 { $slot = [System.Reflection.Emit.OpCodes]::Ldc_I4_2 }
            3 { $slot = [System.Reflection.Emit.OpCodes]::Ldc_I4_3 }
            4 { $slot = [System.Reflection.Emit.OpCodes]::Ldc_I4_4 }
        }
        $il.Emit($slot)
        $il.Emit([System.Reflection.Emit.OpCodes]::Ldelem_Ref)
        if ($i -eq 1 -or $i -eq 3) { $il.Emit([System.Reflection.Emit.OpCodes]::Unbox_Any, [IntPtr]) }
        else { $il.Emit([System.Reflection.Emit.OpCodes]::Unbox_Any, [UInt32]) }
    }
    $il.Emit([System.Reflection.Emit.OpCodes]::Callvirt, $DelegateType.GetMethod('Invoke'))
    $il.Emit([System.Reflection.Emit.OpCodes]::Stloc, $result)

    # Store result in state[5][state[6]], then signal state[7].
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $state)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldc_I4_5)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldelem_Ref)
    $il.Emit([System.Reflection.Emit.OpCodes]::Castclass, [int[]])
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $state)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldc_I4_6)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldelem_Ref)
    $il.Emit([System.Reflection.Emit.OpCodes]::Unbox_Any, [int])
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $result)
    $il.Emit([System.Reflection.Emit.OpCodes]::Stelem_I4)

    $il.Emit([System.Reflection.Emit.OpCodes]::Ldloc, $state)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldc_I4_7)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ldelem_Ref)
    $il.Emit([System.Reflection.Emit.OpCodes]::Castclass, [System.Threading.ManualResetEvent])
    $il.Emit([System.Reflection.Emit.OpCodes]::Callvirt, [System.Threading.ManualResetEvent].GetMethod('Set'))
    $il.Emit([System.Reflection.Emit.OpCodes]::Pop)
    $il.Emit([System.Reflection.Emit.OpCodes]::Ret)
    return $dynamic.CreateDelegate([System.Threading.WaitCallback])
}
try {
    if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) { throw 'The DLL ABI host qualification requires a 64-bit Windows process and OS.' }
    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) { throw "Sharnou-generated DLL is missing: $dllPath" }

    $nativeType = New-NativeInteropType
    $loadMethod = $nativeType.GetMethod('LoadLibraryW')
    $getMethod = $nativeType.GetMethod('GetProcAddress')
    $freeMethod = $nativeType.GetMethod('FreeLibrary')
    $loadArgs = [object[]]::new(1)
    $loadArgs[0] = [string]$dllPath
    $script:dllModule = [IntPtr]$loadMethod.Invoke([object]$null, $loadArgs)
    Record-Result -Name 'LoadLibraryW loads the actual Sharnou-generated PE32+ DLL' -Passed ($script:dllModule -ne [IntPtr]::Zero)
    if ($script:dllModule -eq [IntPtr]::Zero) { throw 'LoadLibraryW returned NULL.' }

    $assemblyName = New-Object Reflection.AssemblyName('SharnouExportDelegate')
    $delegateAssembly = [AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName, [Reflection.Emit.AssemblyBuilderAccess]::Run)
    $delegateModule = $delegateAssembly.DefineDynamicModule('SharnouExportDelegateModule')
    $delegateType = New-DecoderDelegateType -Module $delegateModule

    $getArgsA = [object[]]::new(2)
    $getArgsA[0] = [IntPtr]$script:dllModule
    $getArgsA[1] = [string]'Sharnou_RE_AProbe'
    $getArgsZ = [object[]]::new(2)
    $getArgsZ[0] = [IntPtr]$script:dllModule
    $getArgsZ[1] = [string]'Sharnou_RE_ZProbe'
    $aPointer = [IntPtr]$getMethod.Invoke([object]$null, $getArgsA)
    $zPointer = [IntPtr]$getMethod.Invoke([object]$null, $getArgsZ)
    Record-Result -Name 'GetProcAddress resolves each exact case-sensitive export name' -Passed ($aPointer -ne [IntPtr]::Zero -and $zPointer -ne [IntPtr]::Zero)
    if ($aPointer -eq [IntPtr]::Zero -or $zPointer -eq [IntPtr]::Zero) { throw 'GetProcAddress failed for one or more expected exports.' }

    $aCall = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($aPointer, $delegateType)
    $zCall = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($zPointer, $delegateType)
    Record-Result -Name 'GetDelegateForFunctionPointer creates the declared four-slot Win64 delegate' -Passed ($null -ne $aCall -and $null -ne $zCall)

    $inputLeft = New-AsciiBuffer -Value 'left'
    $outputRight = New-AsciiBuffer -Value 'right'
    $inputExpected = New-AsciiBuffer -Value 'input'
    $outputExpected = New-AsciiBuffer -Value 'output'
    $inputHigh = [UInt64]($inputLeft.Pointer.ToInt64())
    $outputHigh = [UInt64]($outputRight.Pointer.ToInt64())
    Record-Result -Name 'Both host buffers occupy addresses above the 32-bit address range' -Passed ($inputHigh -gt [UInt32]::MaxValue -and $outputHigh -gt [UInt32]::MaxValue)

    $aResult = [int]$aCall.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Export A receives pointer/length pairs in RCX/RDX and R8/R9 and returns the synthetic match count' -Passed ($aResult -eq 2)

    $zResult = [int]$zCall.DynamicInvoke([object[]]@($inputExpected.Pointer, [UInt32]$inputExpected.Length, $outputExpected.Pointer, [UInt32]$outputExpected.Length))
    Record-Result -Name 'Export Z receives both 64-bit pointer/length pairs without truncation' -Passed ($zResult -eq 2)

    $mismatchResult = [int]$aCall.DynamicInvoke([object[]]@($inputExpected.Pointer, [UInt32]$inputExpected.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Synthetic content mismatch is reported by the actual native export' -Passed ($mismatchResult -eq 1)

    $shortResult = [int]$aCall.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]3, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Caller-provided byte lengths are passed exactly and are not replaced by NUL termination' -Passed ($shortResult -eq 1)

    $emptyResult = [int]$aCall.DynamicInvoke([object[]]@([IntPtr]::Zero, [UInt32]0, [IntPtr]::Zero, [UInt32]0))
    Record-Result -Name 'Null pointers paired with zero lengths are accepted without dereference' -Passed ($emptyResult -eq 0)

    $repeatedPassed = $true
    for ($i = 0; $i -lt 256; $i++) {
        $value = [int]$aCall.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
        if ($value -ne 2) { $repeatedPassed = $false; break }
    }
    Record-Result -Name 'Repeated real native export calls remain deterministic across 256 invocations' -Passed $repeatedPassed

    $workerCount = 8
    $concurrentResults = [int[]]::new($workerCount)
    $events = New-Object 'System.Collections.Generic.List[System.Threading.ManualResetEvent]'
    $parallelCallback = New-ParallelNativeCall -DelegateType $delegateType
    try {
        for ($i = 0; $i -lt $workerCount; $i++) {
            $events.Add([System.Threading.ManualResetEvent]::new($false))
            $state = [object[]]@(
                $aCall, $inputLeft.Pointer, [UInt32]$inputLeft.Length,
                $outputRight.Pointer, [UInt32]$outputRight.Length,
                $concurrentResults, [int]$i, $events[$i]
            )
            $queued = [System.Threading.ThreadPool]::QueueUserWorkItem($parallelCallback, $state)
            if (-not $queued) { throw "ThreadPool rejected native export worker $i." }
        }
        for ($i = 0; $i -lt $workerCount; $i++) {
            if (-not $events[$i].WaitOne(15000)) { throw "Native export worker $i timed out." }
        }
        $concurrentPassed = $true
        foreach ($value in $concurrentResults) { if ($value -ne 2) { $concurrentPassed = $false; break } }
        Record-Result -Name 'Eight concurrent native calls are re-entrant and return independent deterministic results' -Passed $concurrentPassed
    } finally {
        foreach ($event in $events) { $event.Dispose() }
    }

    $expectedTotal = 11
    $total = $script:passed + $script:failed
    Write-Host ("Native DLL host invocation tests: {0} passed, {1} failed, {2} total." -f $script:passed, $script:failed, $total)
    if ($total -ne $expectedTotal -or $script:failed -ne 0) { throw "Host invocation accounting/qualification failed: expected $expectedTotal records, observed $total, failures $($script:failed)." }

    $sha = Get-FileSha256 -Path $dllPath
    $evidence = [pscustomobject][ordered]@{
        schema_id = 'SHARNOU.PE_DLL_HOST_INVOCATION_EVIDENCE'
        schema_version = '1.0.0'
        repository = 'Sharnou/Sharnou-Compiler'
        branch = 'audit/h4-e36-2-decoder-contract'
        source_head_sha = [string]$env:GITHUB_SHA
        workflow_run_id = [string]$env:GITHUB_RUN_ID
        workflow_run_attempt = [string]$env:GITHUB_RUN_ATTEMPT
        runner_os = [string]$env:RUNNER_OS
        runner_arch = [string]$env:PROCESSOR_ARCHITECTURE
        host_process_64bit = [Environment]::Is64BitProcess
        test_count = $total
        passed = $script:passed
        failed = $script:failed
        dll_sha256 = $sha
        dll_bytes = (Get-Item -LiteralPath $dllPath).Length
        compiler_sha256 = Get-FileSha256 -Path (Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1')
        verifier_sha256 = Get-FileSha256 -Path (Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1')
        test_sha256 = Get-FileSha256 -Path $MyInvocation.MyCommand.Path
        export_names = @('Sharnou_RE_AProbe', 'Sharnou_RE_ZProbe')
        pointer_values_hex = @(('0x{0:X16}' -f $inputHigh), ('0x{0:X16}' -f $outputHigh))
        qualification_scope = @('LoadLibraryW', 'GetProcAddress exact export names', 'Win64 four integer-slot pointer/length ABI', 'actual 64-bit pointer dereference', 'exact byte lengths', 'null/zero-length pair', 'deterministic repeated native calls', 'eight concurrent calls through the same read-only synthetic export')
        explicit_nonclaims = @('no output-buffer writes or capacity enforcement', 'no general-purpose synchronization primitive qualification', 'no generic span primitives', 'no instruction semantics', 'no Decoder A/B', 'no normative vector corpus', 'no DPRB physical-read proof')
    }
    $evidencePath = Join-Path $build 'pe-dll-host-invocation-evidence.json'
    [IO.File]::WriteAllText($evidencePath, ($evidence | ConvertTo-Json -Depth 8), $utf8)
    Write-Host ('Loaded DLL SHA-256: ' + $sha)
    Write-Host ('Host invocation evidence: ' + $evidencePath)
} catch {
    Write-Error $_
    exit 1
} finally {
    foreach ($ptr in $script:allocations) {
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
    }
    if ($script:dllModule -ne [IntPtr]::Zero -and $null -ne $freeMethod) {
        try {
            $freeArgs = [object[]]::new(1)
            $freeArgs[0] = [IntPtr]$script:dllModule
            $null = $freeMethod.Invoke([object]$null, $freeArgs)
        } catch { }
    }
}
