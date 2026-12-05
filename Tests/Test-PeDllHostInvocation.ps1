[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$sourceHeadSha = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $sourceHeadSha -notmatch '^[0-9a-f]{40}$dllPath = Join-Path $repoRoot 'Build\PeDllExports\Sharnou.dll'
$build = Join-Path $repoRoot 'Build\PeDllExports'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:failed = 0
$script:dllModule = [IntPtr]::Zero
$script:guardRegion = [IntPtr]::Zero
$freeMethod = $null
$virtualFreeMethod = $null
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
function New-DynamicAssembly {
    param([Reflection.AssemblyName] $Name)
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
    $assemblyName = New-Object Reflection.AssemblyName('SharnouNativeInterop')
    $assembly = New-DynamicAssembly -Name $assemblyName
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

    $virtualAlloc = $typeBuilder.DefinePInvokeMethod(
        'VirtualAlloc', 'kernel32.dll', 'VirtualAlloc', $attrs,
        [Reflection.CallingConventions]::Standard, [IntPtr],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32], [UInt32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $virtualAlloc.SetImplementationFlags($virtualAlloc.GetMethodImplementationFlags() -bor $preserve)

    $oldProtectType = [UInt32].MakeByRefType()
    $virtualProtect = $typeBuilder.DefinePInvokeMethod(
        'VirtualProtect', 'kernel32.dll', 'VirtualProtect', $attrs,
        [Reflection.CallingConventions]::Standard, [bool],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32], $oldProtectType),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $null = $virtualProtect.DefineParameter(4, [Reflection.ParameterAttributes]::Out, 'oldProtect')
    $virtualProtect.SetImplementationFlags($virtualProtect.GetMethodImplementationFlags() -bor $preserve)

    $virtualFree = $typeBuilder.DefinePInvokeMethod(
        'VirtualFree', 'kernel32.dll', 'VirtualFree', $attrs,
        [Reflection.CallingConventions]::Standard, [bool],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $virtualFree.SetImplementationFlags($virtualFree.GetMethodImplementationFlags() -bor $preserve)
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
    $delegateAssembly = New-DynamicAssembly -Name $assemblyName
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

    $spanExportNames = @(
        'Sharnou_RE_ReadProbe',
        'Sharnou_RE_ReadFifteenProbe',
        'Sharnou_RE_ReadLengthProbe',
        'Sharnou_RE_ReadFourteenProbe',
        'Sharnou_RE_ReadNegativeProbe',
        'Sharnou_RE_WriteProbe',
        'Sharnou_RE_WriteEndProbe',
        'Sharnou_RE_WriteBadValueProbe',
        'Sharnou_RE_WriteNegativeIndexProbe',
        'Sharnou_RE_WriteNullProbe',
        'Sharnou_RE_WriteFourteenProbe'
    )
    $spanCalls = @{}
    foreach ($name in $spanExportNames) {
        $args = [object[]]::new(2)
        $args[0] = [IntPtr]$script:dllModule
        $args[1] = [string]$name
        $pointer = [IntPtr]$getMethod.Invoke([object]$null, $args)
        if ($pointer -eq [IntPtr]::Zero) { throw "GetProcAddress could not resolve span export '$name'." }
        $spanCalls[$name] = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($pointer, $delegateType)
    }
    Record-Result -Name 'GetProcAddress and Win64 delegates resolve all eleven bounded-span test exports' -Passed ($spanCalls.Count -eq 11)

    $inputLeft = New-AsciiBuffer -Value 'left'
    $outputRight = New-AsciiBuffer -Value 'right' # kept immutable for the existing A/Z and concurrency controls
    $inputExpected = New-AsciiBuffer -Value 'input'
    $outputExpected = New-AsciiBuffer -Value 'output'
    $inputLong = New-AsciiBuffer -Value '0123456789ABCDEF'
    $inputEmpty = New-AsciiBuffer -Value ''
    $writeOutput = New-AsciiBuffer -Value 'right'
    $endOutput = New-AsciiBuffer -Value 'right'
    $badValueOutput = New-AsciiBuffer -Value 'right'
    $negativeOutput = New-AsciiBuffer -Value 'right'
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

    $read = $spanCalls['Sharnou_RE_ReadProbe']
    $readFifteen = $spanCalls['Sharnou_RE_ReadFifteenProbe']
    $readLength = $spanCalls['Sharnou_RE_ReadLengthProbe']
    $readFourteen = $spanCalls['Sharnou_RE_ReadFourteenProbe']
    $readNegative = $spanCalls['Sharnou_RE_ReadNegativeProbe']
    $write = $spanCalls['Sharnou_RE_WriteProbe']
    $writeEnd = $spanCalls['Sharnou_RE_WriteEndProbe']
    $writeBadValue = $spanCalls['Sharnou_RE_WriteBadValueProbe']
    $writeNegative = $spanCalls['Sharnou_RE_WriteNegativeIndexProbe']
    $writeNull = $spanCalls['Sharnou_RE_WriteNullProbe']
    $writeFourteen = $spanCalls['Sharnou_RE_WriteFourteenProbe']

    $readByte = [int]$read.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read returns the exact input byte at a valid in-range index' -Passed ($readByte -eq 108)

    $readAt14 = [int]$readFourteen.DynamicInvoke([object[]]@($inputLong.Pointer, [UInt32]15, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read accepts architectural offset 14 when caller length is 15' -Passed ($readAt14 -eq 69)

    $readAt15 = [int]$readFifteen.DynamicInvoke([object[]]@($inputLong.Pointer, [UInt32]$inputLong.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects offset 15 even when the caller span contains more bytes' -Passed ($readAt15 -eq -1)

    $readAtLength = [int]$readLength.DynamicInvoke([object[]]@($inputEmpty.Pointer, [UInt32]0, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects index equal to the caller-provided zero length' -Passed ($readAtLength -eq -1)

    $readNegativeIndex = [int]$readNegative.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a negative index' -Passed ($readNegativeIndex -eq -1)

    $readNull = [int]$read.DynamicInvoke([object[]]@([IntPtr]::Zero, [UInt32]0, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a null input pointer paired with zero length' -Passed ($readNull -eq -1)

    $readNullNonzero = [int]$read.DynamicInvoke([object[]]@([IntPtr]::Zero, [UInt32]1, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a null input pointer paired with nonzero length' -Passed ($readNullNonzero -eq -1)

    $nearUserAddress = [IntPtr]::new([Int64]140737488355312) # 0x00007FFFFFFFFFF0; span end exceeds lower canonical user range.
    $readOverflow = [int]$read.DynamicInvoke([object[]]@($nearUserAddress, [UInt32]32, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a non-representable one-past input span before dereference' -Passed ($readOverflow -eq -1)

    $writeResult = [int]$write.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $writeOutput.Pointer, [UInt32]$writeOutput.Length))
    $writeByte = [Runtime.InteropServices.Marshal]::ReadByte($writeOutput.Pointer)
    Record-Result -Name 'Checked span write stores exactly one valid byte and returns success' -Passed ($writeResult -eq 1 -and $writeByte -eq 90)

    $writeAtCapacity = [int]$writeEnd.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $endOutput.Pointer, [UInt32]$endOutput.Length))
    $endByte = [Runtime.InteropServices.Marshal]::ReadByte($endOutput.Pointer)
    Record-Result -Name 'Checked span write rejects index equal to capacity without modifying output' -Passed ($writeAtCapacity -eq -1 -and $endByte -eq 114)

    $writeOutOfRange = [int]$writeBadValue.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $badValueOutput.Pointer, [UInt32]$badValueOutput.Length))
    $badValueByte = [Runtime.InteropServices.Marshal]::ReadByte($badValueOutput.Pointer)
    Record-Result -Name 'Checked span write rejects values above 255 without modifying output' -Passed ($writeOutOfRange -eq -1 -and $badValueByte -eq 114)

    $writeAtNegativeIndex = [int]$writeNegative.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $negativeOutput.Pointer, [UInt32]$negativeOutput.Length))
    $negativeByte = [Runtime.InteropServices.Marshal]::ReadByte($negativeOutput.Pointer)
    Record-Result -Name 'Checked span write rejects negative indices without modifying output' -Passed ($writeAtNegativeIndex -eq -1 -and $negativeByte -eq 114)

    $writeWithNull = [int]$writeNull.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, [IntPtr]::Zero, [UInt32]0))
    Record-Result -Name 'Checked span write rejects a null output pointer with zero capacity' -Passed ($writeWithNull -eq -1)

    $writeOverflow = [int]$write.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $nearUserAddress, [UInt32]32))
    Record-Result -Name 'Checked span write rejects a non-representable one-past output span before store' -Passed ($writeOverflow -eq -1)

    # Reserve two contiguous pages and protect the second with PAGE_NOACCESS. The span
    # probes below use ranges ending exactly at the protection boundary.
    $virtualAllocMethod = $nativeType.GetMethod('VirtualAlloc')
    $virtualProtectMethod = $nativeType.GetMethod('VirtualProtect')
    $virtualFreeMethod = $nativeType.GetMethod('VirtualFree')
    $pageSize = [int][Environment]::SystemPageSize
    $allocArgs = [object[]]::new(4)
    $allocArgs[0] = [IntPtr]::Zero
    $allocArgs[1] = [UIntPtr]::new([UInt64]($pageSize * 2))
    $allocArgs[2] = [UInt32]0x3000 # MEM_RESERVE | MEM_COMMIT
    $allocArgs[3] = [UInt32]0x04 # PAGE_READWRITE
    $script:guardRegion = [IntPtr]$virtualAllocMethod.Invoke([object]$null, $allocArgs)
    Record-Result -Name 'VirtualAlloc reserves and commits the two-page boundary fixture' -Passed ($script:guardRegion -ne [IntPtr]::Zero)
    if ($script:guardRegion -eq [IntPtr]::Zero) { throw 'VirtualAlloc failed for the guard fixture.' }

    $guardPageStart = [IntPtr]::Add($script:guardRegion, $pageSize)
    $protectArgs = [object[]]::new(4)
    $protectArgs[0] = $guardPageStart
    $protectArgs[1] = [UIntPtr]::new([UInt64]$pageSize)
    $protectArgs[2] = [UInt32]0x01 # PAGE_NOACCESS
    $protectArgs[3] = [UInt32]0
    $protected = [bool]$virtualProtectMethod.Invoke([object]$null, $protectArgs)
    Record-Result -Name 'VirtualProtect applies PAGE_NOACCESS to the second page' -Passed $protected
    if (-not $protected) { throw 'VirtualProtect could not apply PAGE_NOACCESS.' }

    $lastFifteen = [IntPtr]::Add($guardPageStart, -15)
    for ($i = 0; $i -lt 15; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($lastFifteen, $i, [byte](0x40 + $i)) }
    $guardValidRead = [int]$readFourteen.DynamicInvoke([object[]]@($lastFifteen, [UInt32]15, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control reads byte 14 from the final accessible input byte' -Passed ($guardValidRead -eq 0x4E)

    $guardArchReject = [int]$readFifteen.DynamicInvoke([object[]]@($lastFifteen, [UInt32]16, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control rejects architectural byte 15 before touching PAGE_NOACCESS' -Passed ($guardArchReject -eq -1)

    $callerEnd = [IntPtr]::Add($guardPageStart, -14)
    for ($i = 0; $i -lt 14; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($callerEnd, $i, [byte](0x30 + $i)) }
    $guardCallerRead = [int]$readFourteen.DynamicInvoke([object[]]@($callerEnd, [UInt32]14, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control rejects reads exactly at caller request end before faulting' -Passed ($guardCallerRead -eq -1)

    $guardWriteValid = [int]$writeFourteen.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $lastFifteen, [UInt32]15))
    $guardWriteByte = [Runtime.InteropServices.Marshal]::ReadByte($lastFifteen, 14)
    Record-Result -Name 'Guard-page control writes the final accessible output byte' -Passed ($guardWriteValid -eq 1 -and $guardWriteByte -eq 90)

    $guardWriteReject = [int]$writeFourteen.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $callerEnd, [UInt32]14))
    Record-Result -Name 'Guard-page control rejects writes exactly at caller capacity before faulting' -Passed ($guardWriteReject -eq -1)

    $workerCount = 8
    $concurrentResults = [int[]]::new($workerCount)
    $events = New-Object 'System.Collections.Generic.List[System.Threading.ManualResetEvent]'
    $parallelCallback = New-ParallelNativeCall -DelegateType $delegateType
    try {
        for ($i = 0; $i -lt $workerCount; $i++) {
            $events.Add([System.Threading.ManualResetEvent]::new($false))
            $state = [object[]]@(
                $read, $inputLeft.Pointer, [UInt32]$inputLeft.Length,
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
        foreach ($value in $concurrentResults) { if ($value -ne 108) { $concurrentPassed = $false; break } }
        Record-Result -Name 'Eight concurrent bounded-span reads are re-entrant and return independent byte values' -Passed $concurrentPassed
    } finally {
        foreach ($event in $events) { $event.Dispose() }
    }

    $expectedTotal = 33
    $total = $script:passed + $script:failed
    Write-Host ("Native DLL host invocation tests: {0} passed, {1} failed, {2} total." -f $script:passed, $script:failed, $total)
    if ($total -ne $expectedTotal -or $script:failed -ne 0) { throw "Host invocation accounting/qualification failed: expected $expectedTotal records, observed $total, failures $($script:failed)." }

    $sha = Get-FileSha256 -Path $dllPath
$headAtEvidence = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
if ($LASTEXITCODE -ne 0 -or $headAtEvidence -cne $sourceHeadSha) { throw 'The source checkout changed during evidence generation.' }
    $evidence = [pscustomobject][ordered]@{
        schema_id = 'SHARNOU.PE_DLL_HOST_INVOCATION_EVIDENCE'
        schema_version = '1.0.0'
        repository = 'Sharnou/Sharnou-Compiler'
        branch =$sourceBranch
        source_head_sha =$sourceHeadSha
        workflow_event_sha = [string]$env:GITHUB_SHA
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
        export_names = @('Sharnou_RE_AProbe', 'Sharnou_RE_ReadFifteenProbe', 'Sharnou_RE_ReadFourteenProbe', 'Sharnou_RE_ReadLengthProbe', 'Sharnou_RE_ReadNegativeProbe', 'Sharnou_RE_ReadProbe', 'Sharnou_RE_WriteBadValueProbe', 'Sharnou_RE_WriteEndProbe', 'Sharnou_RE_WriteFourteenProbe', 'Sharnou_RE_WriteNegativeIndexProbe', 'Sharnou_RE_WriteNullProbe', 'Sharnou_RE_WriteProbe', 'Sharnou_RE_ZProbe')
        pointer_values_hex = @(('0x{0:X16}' -f $inputHigh), ('0x{0:X16}' -f $outputHigh))
        qualification_scope = @('LoadLibraryW', 'GetProcAddress exact export names', 'Win64 four integer-slot pointer/length ABI', 'actual 64-bit pointer dereference', 'exact byte lengths', 'null/zero-length pair', 'deterministic repeated native calls', 'eight concurrent bounded-span reads through the same synthetic export', 'bounded span read enforcing caller length and 15-byte ceiling', 'bounded span write enforcing capacity and byte value', 'null, negative-index, offset-15, and pointer-endpoint rejection', 'two-page PAGE_NOACCESS boundary tests for architectural-window and caller-span endpoints')
        explicit_nonclaims = @('no general-purpose arbitrary memory access API', 'no hardware-watchpoint/DPRB qualification against real decoders', 'no decoder implementation or instruction semantics', 'no instruction semantics', 'no Decoder A/B', 'no normative vector corpus', 'no DPRB physical-read proof')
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
    if ($script:guardRegion -ne [IntPtr]::Zero -and $null -ne $virtualFreeMethod) {
        try {
            $freeRegionArgs = [object[]]::new(3)
            $freeRegionArgs[0] = [IntPtr]$script:guardRegion
            $freeRegionArgs[1] = [UIntPtr]::new([UInt64]0)
            $freeRegionArgs[2] = [UInt32]0x8000 # MEM_RELEASE
            $null = $virtualFreeMethod.Invoke([object]$null, $freeRegionArgs)
        } catch { }
    }
    if ($script:dllModule -ne [IntPtr]::Zero -and $null -ne $freeMethod) {
        try {
            $freeArgs = [object[]]::new(1)
            $freeArgs[0] = [IntPtr]$script:dllModule
            $null = $freeMethod.Invoke([object]$null, $freeArgs)
        } catch { }
    }
}
) { throw 'Could not resolve the exact checked-out source commit.' }
foreach ($expectedHead in @($env:SHARNOU_EXACT_HEAD_SHA, $env:EXPECTED_SOURCE_SHA)) {
    if (-not [string]::IsNullOrWhiteSpace($expectedHead) -and $sourceHeadSha -cne $expectedHead.Trim().ToLowerInvariant()) {
        throw 'The evidence test checkout does not match the required exact source SHA.'
    }
}
$sourceBranch = if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_HEAD_REF)) { $env:GITHUB_HEAD_REF } elseif (-not [string]::IsNullOrWhiteSpace($env:GITHUB_REF_NAME)) { $env:GITHUB_REF_NAME } else { (git -C $repoRoot branch --show-current).Trim() }
$dllPath = Join-Path $repoRoot 'Build\PeDllExports\Sharnou.dll'
$build = Join-Path $repoRoot 'Build\PeDllExports'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:passed = 0
$script:failed = 0
$script:dllModule = [IntPtr]::Zero
$script:guardRegion = [IntPtr]::Zero
$freeMethod = $null
$virtualFreeMethod = $null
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
function New-DynamicAssembly {
    param([Reflection.AssemblyName] $Name)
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
    $assemblyName = New-Object Reflection.AssemblyName('SharnouNativeInterop')
    $assembly = New-DynamicAssembly -Name $assemblyName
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

    $virtualAlloc = $typeBuilder.DefinePInvokeMethod(
        'VirtualAlloc', 'kernel32.dll', 'VirtualAlloc', $attrs,
        [Reflection.CallingConventions]::Standard, [IntPtr],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32], [UInt32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $virtualAlloc.SetImplementationFlags($virtualAlloc.GetMethodImplementationFlags() -bor $preserve)

    $oldProtectType = [UInt32].MakeByRefType()
    $virtualProtect = $typeBuilder.DefinePInvokeMethod(
        'VirtualProtect', 'kernel32.dll', 'VirtualProtect', $attrs,
        [Reflection.CallingConventions]::Standard, [bool],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32], $oldProtectType),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $null = $virtualProtect.DefineParameter(4, [Reflection.ParameterAttributes]::Out, 'oldProtect')
    $virtualProtect.SetImplementationFlags($virtualProtect.GetMethodImplementationFlags() -bor $preserve)

    $virtualFree = $typeBuilder.DefinePInvokeMethod(
        'VirtualFree', 'kernel32.dll', 'VirtualFree', $attrs,
        [Reflection.CallingConventions]::Standard, [bool],
        [Type[]]@([IntPtr], [UIntPtr], [UInt32]),
        [Runtime.InteropServices.CallingConvention]::Winapi, [Runtime.InteropServices.CharSet]::None
    )
    $virtualFree.SetImplementationFlags($virtualFree.GetMethodImplementationFlags() -bor $preserve)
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
    $delegateAssembly = New-DynamicAssembly -Name $assemblyName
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

    $spanExportNames = @(
        'Sharnou_RE_ReadProbe',
        'Sharnou_RE_ReadFifteenProbe',
        'Sharnou_RE_ReadLengthProbe',
        'Sharnou_RE_ReadFourteenProbe',
        'Sharnou_RE_ReadNegativeProbe',
        'Sharnou_RE_WriteProbe',
        'Sharnou_RE_WriteEndProbe',
        'Sharnou_RE_WriteBadValueProbe',
        'Sharnou_RE_WriteNegativeIndexProbe',
        'Sharnou_RE_WriteNullProbe',
        'Sharnou_RE_WriteFourteenProbe'
    )
    $spanCalls = @{}
    foreach ($name in $spanExportNames) {
        $args = [object[]]::new(2)
        $args[0] = [IntPtr]$script:dllModule
        $args[1] = [string]$name
        $pointer = [IntPtr]$getMethod.Invoke([object]$null, $args)
        if ($pointer -eq [IntPtr]::Zero) { throw "GetProcAddress could not resolve span export '$name'." }
        $spanCalls[$name] = [Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($pointer, $delegateType)
    }
    Record-Result -Name 'GetProcAddress and Win64 delegates resolve all eleven bounded-span test exports' -Passed ($spanCalls.Count -eq 11)

    $inputLeft = New-AsciiBuffer -Value 'left'
    $outputRight = New-AsciiBuffer -Value 'right' # kept immutable for the existing A/Z and concurrency controls
    $inputExpected = New-AsciiBuffer -Value 'input'
    $outputExpected = New-AsciiBuffer -Value 'output'
    $inputLong = New-AsciiBuffer -Value '0123456789ABCDEF'
    $inputEmpty = New-AsciiBuffer -Value ''
    $writeOutput = New-AsciiBuffer -Value 'right'
    $endOutput = New-AsciiBuffer -Value 'right'
    $badValueOutput = New-AsciiBuffer -Value 'right'
    $negativeOutput = New-AsciiBuffer -Value 'right'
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

    $read = $spanCalls['Sharnou_RE_ReadProbe']
    $readFifteen = $spanCalls['Sharnou_RE_ReadFifteenProbe']
    $readLength = $spanCalls['Sharnou_RE_ReadLengthProbe']
    $readFourteen = $spanCalls['Sharnou_RE_ReadFourteenProbe']
    $readNegative = $spanCalls['Sharnou_RE_ReadNegativeProbe']
    $write = $spanCalls['Sharnou_RE_WriteProbe']
    $writeEnd = $spanCalls['Sharnou_RE_WriteEndProbe']
    $writeBadValue = $spanCalls['Sharnou_RE_WriteBadValueProbe']
    $writeNegative = $spanCalls['Sharnou_RE_WriteNegativeIndexProbe']
    $writeNull = $spanCalls['Sharnou_RE_WriteNullProbe']
    $writeFourteen = $spanCalls['Sharnou_RE_WriteFourteenProbe']

    $readByte = [int]$read.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read returns the exact input byte at a valid in-range index' -Passed ($readByte -eq 108)

    $readAt14 = [int]$readFourteen.DynamicInvoke([object[]]@($inputLong.Pointer, [UInt32]15, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read accepts architectural offset 14 when caller length is 15' -Passed ($readAt14 -eq 69)

    $readAt15 = [int]$readFifteen.DynamicInvoke([object[]]@($inputLong.Pointer, [UInt32]$inputLong.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects offset 15 even when the caller span contains more bytes' -Passed ($readAt15 -eq -1)

    $readAtLength = [int]$readLength.DynamicInvoke([object[]]@($inputEmpty.Pointer, [UInt32]0, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects index equal to the caller-provided zero length' -Passed ($readAtLength -eq -1)

    $readNegativeIndex = [int]$readNegative.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a negative index' -Passed ($readNegativeIndex -eq -1)

    $readNull = [int]$read.DynamicInvoke([object[]]@([IntPtr]::Zero, [UInt32]0, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a null input pointer paired with zero length' -Passed ($readNull -eq -1)

    $readNullNonzero = [int]$read.DynamicInvoke([object[]]@([IntPtr]::Zero, [UInt32]1, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a null input pointer paired with nonzero length' -Passed ($readNullNonzero -eq -1)

    $nearUserAddress = [IntPtr]::new([Int64]140737488355312) # 0x00007FFFFFFFFFF0; span end exceeds lower canonical user range.
    $readOverflow = [int]$read.DynamicInvoke([object[]]@($nearUserAddress, [UInt32]32, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Checked span read rejects a non-representable one-past input span before dereference' -Passed ($readOverflow -eq -1)

    $writeResult = [int]$write.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $writeOutput.Pointer, [UInt32]$writeOutput.Length))
    $writeByte = [Runtime.InteropServices.Marshal]::ReadByte($writeOutput.Pointer)
    Record-Result -Name 'Checked span write stores exactly one valid byte and returns success' -Passed ($writeResult -eq 1 -and $writeByte -eq 90)

    $writeAtCapacity = [int]$writeEnd.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $endOutput.Pointer, [UInt32]$endOutput.Length))
    $endByte = [Runtime.InteropServices.Marshal]::ReadByte($endOutput.Pointer)
    Record-Result -Name 'Checked span write rejects index equal to capacity without modifying output' -Passed ($writeAtCapacity -eq -1 -and $endByte -eq 114)

    $writeOutOfRange = [int]$writeBadValue.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $badValueOutput.Pointer, [UInt32]$badValueOutput.Length))
    $badValueByte = [Runtime.InteropServices.Marshal]::ReadByte($badValueOutput.Pointer)
    Record-Result -Name 'Checked span write rejects values above 255 without modifying output' -Passed ($writeOutOfRange -eq -1 -and $badValueByte -eq 114)

    $writeAtNegativeIndex = [int]$writeNegative.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $negativeOutput.Pointer, [UInt32]$negativeOutput.Length))
    $negativeByte = [Runtime.InteropServices.Marshal]::ReadByte($negativeOutput.Pointer)
    Record-Result -Name 'Checked span write rejects negative indices without modifying output' -Passed ($writeAtNegativeIndex -eq -1 -and $negativeByte -eq 114)

    $writeWithNull = [int]$writeNull.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, [IntPtr]::Zero, [UInt32]0))
    Record-Result -Name 'Checked span write rejects a null output pointer with zero capacity' -Passed ($writeWithNull -eq -1)

    $writeOverflow = [int]$write.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $nearUserAddress, [UInt32]32))
    Record-Result -Name 'Checked span write rejects a non-representable one-past output span before store' -Passed ($writeOverflow -eq -1)

    # Reserve two contiguous pages and protect the second with PAGE_NOACCESS. The span
    # probes below use ranges ending exactly at the protection boundary.
    $virtualAllocMethod = $nativeType.GetMethod('VirtualAlloc')
    $virtualProtectMethod = $nativeType.GetMethod('VirtualProtect')
    $virtualFreeMethod = $nativeType.GetMethod('VirtualFree')
    $pageSize = [int][Environment]::SystemPageSize
    $allocArgs = [object[]]::new(4)
    $allocArgs[0] = [IntPtr]::Zero
    $allocArgs[1] = [UIntPtr]::new([UInt64]($pageSize * 2))
    $allocArgs[2] = [UInt32]0x3000 # MEM_RESERVE | MEM_COMMIT
    $allocArgs[3] = [UInt32]0x04 # PAGE_READWRITE
    $script:guardRegion = [IntPtr]$virtualAllocMethod.Invoke([object]$null, $allocArgs)
    Record-Result -Name 'VirtualAlloc reserves and commits the two-page boundary fixture' -Passed ($script:guardRegion -ne [IntPtr]::Zero)
    if ($script:guardRegion -eq [IntPtr]::Zero) { throw 'VirtualAlloc failed for the guard fixture.' }

    $guardPageStart = [IntPtr]::Add($script:guardRegion, $pageSize)
    $protectArgs = [object[]]::new(4)
    $protectArgs[0] = $guardPageStart
    $protectArgs[1] = [UIntPtr]::new([UInt64]$pageSize)
    $protectArgs[2] = [UInt32]0x01 # PAGE_NOACCESS
    $protectArgs[3] = [UInt32]0
    $protected = [bool]$virtualProtectMethod.Invoke([object]$null, $protectArgs)
    Record-Result -Name 'VirtualProtect applies PAGE_NOACCESS to the second page' -Passed $protected
    if (-not $protected) { throw 'VirtualProtect could not apply PAGE_NOACCESS.' }

    $lastFifteen = [IntPtr]::Add($guardPageStart, -15)
    for ($i = 0; $i -lt 15; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($lastFifteen, $i, [byte](0x40 + $i)) }
    $guardValidRead = [int]$readFourteen.DynamicInvoke([object[]]@($lastFifteen, [UInt32]15, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control reads byte 14 from the final accessible input byte' -Passed ($guardValidRead -eq 0x4E)

    $guardArchReject = [int]$readFifteen.DynamicInvoke([object[]]@($lastFifteen, [UInt32]16, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control rejects architectural byte 15 before touching PAGE_NOACCESS' -Passed ($guardArchReject -eq -1)

    $callerEnd = [IntPtr]::Add($guardPageStart, -14)
    for ($i = 0; $i -lt 14; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($callerEnd, $i, [byte](0x30 + $i)) }
    $guardCallerRead = [int]$readFourteen.DynamicInvoke([object[]]@($callerEnd, [UInt32]14, $outputRight.Pointer, [UInt32]$outputRight.Length))
    Record-Result -Name 'Guard-page control rejects reads exactly at caller request end before faulting' -Passed ($guardCallerRead -eq -1)

    $guardWriteValid = [int]$writeFourteen.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $lastFifteen, [UInt32]15))
    $guardWriteByte = [Runtime.InteropServices.Marshal]::ReadByte($lastFifteen, 14)
    Record-Result -Name 'Guard-page control writes the final accessible output byte' -Passed ($guardWriteValid -eq 1 -and $guardWriteByte -eq 90)

    $guardWriteReject = [int]$writeFourteen.DynamicInvoke([object[]]@($inputLeft.Pointer, [UInt32]$inputLeft.Length, $callerEnd, [UInt32]14))
    Record-Result -Name 'Guard-page control rejects writes exactly at caller capacity before faulting' -Passed ($guardWriteReject -eq -1)

    $workerCount = 8
    $concurrentResults = [int[]]::new($workerCount)
    $events = New-Object 'System.Collections.Generic.List[System.Threading.ManualResetEvent]'
    $parallelCallback = New-ParallelNativeCall -DelegateType $delegateType
    try {
        for ($i = 0; $i -lt $workerCount; $i++) {
            $events.Add([System.Threading.ManualResetEvent]::new($false))
            $state = [object[]]@(
                $read, $inputLeft.Pointer, [UInt32]$inputLeft.Length,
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
        foreach ($value in $concurrentResults) { if ($value -ne 108) { $concurrentPassed = $false; break } }
        Record-Result -Name 'Eight concurrent bounded-span reads are re-entrant and return independent byte values' -Passed $concurrentPassed
    } finally {
        foreach ($event in $events) { $event.Dispose() }
    }

    $expectedTotal = 33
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
        export_names = @('Sharnou_RE_AProbe', 'Sharnou_RE_ReadFifteenProbe', 'Sharnou_RE_ReadFourteenProbe', 'Sharnou_RE_ReadLengthProbe', 'Sharnou_RE_ReadNegativeProbe', 'Sharnou_RE_ReadProbe', 'Sharnou_RE_WriteBadValueProbe', 'Sharnou_RE_WriteEndProbe', 'Sharnou_RE_WriteFourteenProbe', 'Sharnou_RE_WriteNegativeIndexProbe', 'Sharnou_RE_WriteNullProbe', 'Sharnou_RE_WriteProbe', 'Sharnou_RE_ZProbe')
        pointer_values_hex = @(('0x{0:X16}' -f $inputHigh), ('0x{0:X16}' -f $outputHigh))
        qualification_scope = @('LoadLibraryW', 'GetProcAddress exact export names', 'Win64 four integer-slot pointer/length ABI', 'actual 64-bit pointer dereference', 'exact byte lengths', 'null/zero-length pair', 'deterministic repeated native calls', 'eight concurrent bounded-span reads through the same synthetic export', 'bounded span read enforcing caller length and 15-byte ceiling', 'bounded span write enforcing capacity and byte value', 'null, negative-index, offset-15, and pointer-endpoint rejection', 'two-page PAGE_NOACCESS boundary tests for architectural-window and caller-span endpoints')
        explicit_nonclaims = @('no general-purpose arbitrary memory access API', 'no hardware-watchpoint/DPRB qualification against real decoders', 'no decoder implementation or instruction semantics', 'no instruction semantics', 'no Decoder A/B', 'no normative vector corpus', 'no DPRB physical-read proof')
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
    if ($script:guardRegion -ne [IntPtr]::Zero -and $null -ne $virtualFreeMethod) {
        try {
            $freeRegionArgs = [object[]]::new(3)
            $freeRegionArgs[0] = [IntPtr]$script:guardRegion
            $freeRegionArgs[1] = [UIntPtr]::new([UInt64]0)
            $freeRegionArgs[2] = [UInt32]0x8000 # MEM_RELEASE
            $null = $virtualFreeMethod.Invoke([object]$null, $freeRegionArgs)
        } catch { }
    }
    if ($script:dllModule -ne [IntPtr]::Zero -and $null -ne $freeMethod) {
        try {
            $freeArgs = [object[]]::new(1)
            $freeArgs[0] = [IntPtr]$script:dllModule
            $null = $freeMethod.Invoke([object]$null, $freeArgs)
        } catch { }
    }
}
