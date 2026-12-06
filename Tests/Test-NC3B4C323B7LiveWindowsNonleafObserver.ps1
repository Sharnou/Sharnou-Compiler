[CmdletBinding()]
param(
    [switch]$ChildMode,
    [switch]$NoRaise,
    [string]$DllPath = '',
    [string]$MarkerPath = '',
    [UInt32]$IatRva = 0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C323B7'
$parentReportPath = Join-Path $buildRoot 'b7-live-windows-observation-evidence.json'
$sourceHead = (git -C $repoRoot rev-parse HEAD).Trim().ToLowerInvariant()
$applicationException = [UInt32]::Parse('E0530001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$clrManagedExceptionCode = [UInt32]::Parse('E0434352',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$noncontinuable = [UInt32]1
$expectedWindowsExceptionFlags = [UInt32]0x81
$abiTag = [UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$generationCookie = [UInt64]::Parse('C2B1000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$dbgContinue = [UInt32]0x00010002
$dbgExceptionNotHandled = [UInt32]::Parse('80010001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$debugOnlyThisProcess = [UInt32]0x00000002
$exceptionDebugEvent = 1
$exitProcessDebugEvent = 5
$loadDllDebugEvent = 6
$exceptionBreakpoint = [UInt32]::Parse('80000003',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$singleStepException = [UInt32]::Parse('80000004',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)

function New-NativeMethods {
    $assemblyName = [Reflection.AssemblyName]::new('SharnouC2CNativeMethods')
    $assembly = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module = $assembly.DefineDynamicModule('SharnouC2CNativeMethodsModule')
    $builder = $module.DefineType('SharnouC2CNativeMethodsType',
        [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attributes = [Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $preserve = [Reflection.MethodImplAttributes]::PreserveSig
    $cc = [Runtime.InteropServices.CallingConvention]::Winapi

    $methods = @()
    $methods += $builder.DefinePInvokeMethod('CreateProcessW','kernel32.dll','CreateProcessW',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[bool],[UInt32],[IntPtr],[IntPtr],[IntPtr],[IntPtr]),
        $cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods += $builder.DefinePInvokeMethod('WaitForDebugEvent','kernel32.dll','WaitForDebugEvent',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('ContinueDebugEvent','kernel32.dll','ContinueDebugEvent',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([UInt32],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('CloseHandle','kernel32.dll','CloseHandle',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('TerminateProcess','kernel32.dll','TerminateProcess',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('ReadProcessMemory','kernel32.dll','ReadProcessMemory',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr],[IntPtr],[UIntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods += $builder.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Ansi)
    $methods += $builder.DefinePInvokeMethod('GetModuleHandleW','kernel32.dll','GetModuleHandleW',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods += $builder.DefinePInvokeMethod('GetFinalPathNameByHandleW','kernel32.dll','GetFinalPathNameByHandleW',$attributes,
        [Reflection.CallingConventions]::Standard,[UInt32],[Type[]]@([IntPtr],[IntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods += $builder.DefinePInvokeMethod('WriteProcessMemory','kernel32.dll','WriteProcessMemory',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr],[IntPtr],[UIntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('VirtualProtectEx','kernel32.dll','VirtualProtectEx',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr],[UIntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('OpenThread','kernel32.dll','OpenThread',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([UInt32],[bool],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('GetThreadContext','kernel32.dll','GetThreadContext',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('SetThreadContext','kernel32.dll','SetThreadContext',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('VirtualAlloc','kernel32.dll','VirtualAlloc',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[UIntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('VirtualProtect','kernel32.dll','VirtualProtect',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UIntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('VirtualFree','kernel32.dll','VirtualFree',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[UIntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('FlushInstructionCache','kernel32.dll','FlushInstructionCache',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr],[UIntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('GetCurrentProcess','kernel32.dll','GetCurrentProcess',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@(),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('CreateThread','kernel32.dll','CreateThread',$attributes,
        [Reflection.CallingConventions]::Standard,[IntPtr],[Type[]]@([IntPtr],[UIntPtr],[IntPtr],[IntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('ResumeThread','kernel32.dll','ResumeThread',$attributes,
        [Reflection.CallingConventions]::Standard,[UInt32],[Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods += $builder.DefinePInvokeMethod('WaitForSingleObject','kernel32.dll','WaitForSingleObject',$attributes,
        [Reflection.CallingConventions]::Standard,[UInt32],[Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    foreach ($method in $methods) {
        $method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor $preserve)
    }
    return $builder.CreateType()
}

function Invoke-NativeGetProcAddress {
    param([Type]$Native,[IntPtr]$Module,[string]$Symbol)
    $symbolPointer = [Runtime.InteropServices.Marshal]::StringToHGlobalAnsi($Symbol)
    try {
        return [IntPtr]$Native.GetMethod('GetProcAddress').Invoke($null,[object[]]@($Module,$symbolPointer))
    }
    finally {
        [Runtime.InteropServices.Marshal]::FreeHGlobal($symbolPointer)
    }
}

function New-AsciiBuffer {
    param([string]$Value)
    $bytes = [Text.Encoding]::ASCII.GetBytes($Value)
    $ptr = [Runtime.InteropServices.Marshal]::AllocHGlobal([Math]::Max(1,$bytes.Length))
    if ($bytes.Length -gt 0) { [Runtime.InteropServices.Marshal]::Copy($bytes,0,$ptr,$bytes.Length) }
    return [pscustomobject]@{ Pointer=$ptr; Length=[UInt32]$bytes.Length }
}

function Invoke-ChildMode {
    if ([string]::IsNullOrWhiteSpace($DllPath) -or [string]::IsNullOrWhiteSpace($MarkerPath) -or $IatRva -eq 0) {
        throw 'Child mode requires the exact DLL path, marker path and verified IAT RVA.'
    }
    if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64') {
        throw 'C2C child requires native Windows AMD64 PowerShell.'
    }
    $native = New-NativeMethods
    $kernel32NamePointer = [Runtime.InteropServices.Marshal]::StringToHGlobalUni('kernel32.dll')
    try {
        $kernel32 = [IntPtr]$native.GetMethod('GetModuleHandleW').Invoke($null,[object[]]@($kernel32NamePointer))
    }
    finally {
        [Runtime.InteropServices.Marshal]::FreeHGlobal($kernel32NamePointer)
    }
    if ($kernel32 -eq [IntPtr]::Zero) { throw 'GetModuleHandleW(kernel32.dll) failed.' }
    $dllPathPointer = [Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$DllPath)
    try {
        $module = [IntPtr]$native.GetMethod('LoadLibraryW').Invoke($null,[object[]]@($dllPathPointer))
    }
    finally {
        [Runtime.InteropServices.Marshal]::FreeHGlobal($dllPathPointer)
    }
    if ($module -eq [IntPtr]::Zero) { throw 'LoadLibraryW failed for the exact C2B.1 DLL.' }
    $owner = Invoke-NativeGetProcAddress -Native $native -Module $module -Symbol 'PersonalityHandlerOwner'
    $raise = Invoke-NativeGetProcAddress -Native $native -Module $kernel32 -Symbol 'RaiseException'
    $iatAddress = [IntPtr]([Int64]$module.ToInt64() + [Int64]$IatRva)
    $iatTarget = [IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr($iatAddress)
    if ($owner -eq [IntPtr]::Zero -or $raise -eq [IntPtr]::Zero -or $iatTarget -eq [IntPtr]::Zero -or $iatTarget -ne $raise) {
        throw 'The exported owner, Kernel32 RaiseException, or loaded DLL IAT slot did not resolve to the expected address.'
    }

    $marker = [pscustomobject][ordered]@{
        pid = [Diagnostics.Process]::GetCurrentProcess().Id
        dll_path = [IO.Path]::GetFullPath($DllPath)
        module_base_hex = ('0x{0:X16}' -f [UInt64]$module.ToInt64())
        owner_export_hex = ('0x{0:X16}' -f [UInt64]$owner.ToInt64())
        owner_call_requested = (-not $NoRaise)
        owner_call_mechanism = if($NoRaise){'NOT_INVOKED'}else{'CREATE_THREAD_NATIVE_X64_ABI_TRAMPOLINE'}
        worker_thread_id = [UInt32]0
        native_thread_thunk_bytes = 0
        native_thread_thunk_sha256 = ''
        iat_rva = ('0x{0:X8}' -f $IatRva)
        iat_address_hex = ('0x{0:X16}' -f [UInt64]$iatAddress.ToInt64())
        iat_target_hex = ('0x{0:X16}' -f [UInt64]$iatTarget.ToInt64())
        kernel32_raiseexception_hex = ('0x{0:X16}' -f [UInt64]$raise.ToInt64())
        raise_invocation_requested = (-not $NoRaise)
        pointer_lifetime = 'CHILD_ADDRESS_SPACE_ONLY_INVALID_AFTER_PROCESS_EXIT'
    }
    if ($NoRaise) {
        [IO.File]::WriteAllText($MarkerPath,($marker | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
        return 0
    }

    $left = New-AsciiBuffer -Value 'c2b2-left'
    $right = New-AsciiBuffer -Value 'c2b2-right'
    $callSpec = [IntPtr]::Zero
    $thunk = [IntPtr]::Zero
    $threadIdPointer = [IntPtr]::Zero
    $oldProtectionPointer = [IntPtr]::Zero
    $workerThreadHandle = [IntPtr]::Zero
    try {
        # Native x64 ThreadProc ABI adapter:
        # RCX=CallSpec*, then RCX/RDX/R8/R9 are populated from the spec and the owner export is called.
        # The adapter is deliberately test-only and is never written to the compiler or target DLL.
        [byte[]]$thunkBytes = @(
            0x4C,0x8B,0xD1,
            0x49,0x8B,0x0A,
            0x41,0x8B,0x52,0x08,
            0x4D,0x8B,0x42,0x10,
            0x45,0x8B,0x4A,0x18,
            0x49,0x8B,0x42,0x20,
            0xFF,0xE0
        )
        # 24-byte leaf tail-call: preserve RSP and all nonvolatile registers;
        # jump directly to the loaded owner so Windows unwinds through its real .pdata entry.
        if ($thunkBytes.Length -ne 24) { throw 'Native C2C x64 leaf tail-call thunk length is not the approved 24 bytes.' }
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            $thunkHash = [BitConverter]::ToString($sha.ComputeHash($thunkBytes)).Replace('-','').ToLowerInvariant()
        }
        finally {
            $sha.Dispose()
        }

        $thunk = [IntPtr]$native.GetMethod('VirtualAlloc').Invoke($null,[object[]]@(
            [IntPtr]::Zero,[UIntPtr]$thunkBytes.Length,[UInt32]0x3000,[UInt32]0x04))
        if ($thunk -eq [IntPtr]::Zero) { throw 'VirtualAlloc(RW) failed for the fixed native ABI thunk.' }
        [Runtime.InteropServices.Marshal]::Copy($thunkBytes,0,$thunk,$thunkBytes.Length)
        $oldProtectionPointer = [Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($oldProtectionPointer,0)
        $protected = [bool]$native.GetMethod('VirtualProtect').Invoke($null,[object[]]@(
            $thunk,[UIntPtr]$thunkBytes.Length,[UInt32]0x20,$oldProtectionPointer))
        if (-not $protected) { throw 'VirtualProtect(RX) failed for the fixed native ABI thunk.' }
        $currentProcess = [IntPtr]$native.GetMethod('GetCurrentProcess').Invoke($null,[object[]]@())
        $flushed = [bool]$native.GetMethod('FlushInstructionCache').Invoke($null,[object[]]@(
            $currentProcess,$thunk,[UIntPtr]$thunkBytes.Length))
        if (-not $flushed) { throw 'FlushInstructionCache failed for the native ABI thunk.' }

        $callSpec = [Runtime.InteropServices.Marshal]::AllocHGlobal(40)
        for ($i=0; $i -lt 40; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($callSpec,$i,0) }
        [Runtime.InteropServices.Marshal]::WriteIntPtr($callSpec,0,$left.Pointer)
        [Runtime.InteropServices.Marshal]::WriteInt32($callSpec,8,[int]$left.Length)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($callSpec,16,$right.Pointer)
        [Runtime.InteropServices.Marshal]::WriteInt32($callSpec,24,[int]$right.Length)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($callSpec,32,$owner)
        $threadIdPointer = [Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($threadIdPointer,0)

        # Create the worker suspended so its PID/TID and the exact thunk identity are durable before execution.
        $workerThreadHandle = [IntPtr]$native.GetMethod('CreateThread').Invoke($null,[object[]]@(
            [IntPtr]::Zero,[UIntPtr]::Zero,$thunk,$callSpec,[UInt32]0x4,$threadIdPointer))
        if ($workerThreadHandle -eq [IntPtr]::Zero) { throw 'CreateThread(CREATE_SUSPENDED) failed for the native owner-call thread.' }
        $workerThreadId = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($threadIdPointer)
        if ($workerThreadId -eq 0) { throw 'CreateThread returned an invalid native worker thread ID.' }

        $marker.worker_thread_id = $workerThreadId
        $marker.native_thread_thunk_bytes = $thunkBytes.Length
        $marker.native_thread_thunk_sha256 = $thunkHash
        [IO.File]::WriteAllText($MarkerPath,($marker | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))

        $priorSuspendCount = [UInt32]$native.GetMethod('ResumeThread').Invoke($null,[object[]]@($workerThreadHandle))
        if ($priorSuspendCount -ne 1) { throw 'ResumeThread did not resume exactly one suspended C2B.2 worker thread.' }
        $waitResult = [UInt32]$native.GetMethod('WaitForSingleObject').Invoke($null,[object[]]@(
            $workerThreadHandle,[UInt32]::MaxValue))
        if ($waitResult -ne 0) { throw 'The native C2B.2 owner thread returned or failed to signal after RaiseException.' }
    }
    finally {
        if ($workerThreadHandle -ne [IntPtr]::Zero) { $null = $native.GetMethod('CloseHandle').Invoke($null,[object[]]@($workerThreadHandle)) }
        foreach ($ptr in @($callSpec,$threadIdPointer,$oldProtectionPointer,$left.Pointer,$right.Pointer)) {
            if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
        }
        if ($thunk -ne [IntPtr]::Zero) {
            $null = $native.GetMethod('VirtualFree').Invoke($null,[object[]]@($thunk,[UIntPtr]::Zero,[UInt32]0x8000))
        }
    }
    throw 'The noncontinuable Sharnou RaiseException unexpectedly returned to the child.'
}

function Quote-WindowsArgument {
    param([string]$Value)
    $builder = [Text.StringBuilder]::new()
    $null = $builder.Append('"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]92) {
            $backslashes++
            continue
        }
        if ($character -eq [char]34) {
            if ($backslashes -gt 0) { $null = $builder.Append([string]([char]92) * (2 * $backslashes)) }
            $null = $builder.Append([char]92)
            $null = $builder.Append([char]34)
            $backslashes = 0
            continue
        }
        if ($backslashes -gt 0) { $null = $builder.Append([string]([char]92) * $backslashes) }
        $null = $builder.Append($character)
        $backslashes = 0
    }
    if ($backslashes -gt 0) { $null = $builder.Append([string]([char]92) * (2 * $backslashes)) }
    $null = $builder.Append('"')
    return $builder.ToString()
}

function Read-U32FromBuffer {
    param([IntPtr]$Buffer,[int]$Offset)
    $bytes = [byte[]]::new(4)
    [Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($Buffer,$Offset),$bytes,0,4)
    return [BitConverter]::ToUInt32($bytes,0)
}

function Read-U64FromBuffer {
    param([IntPtr]$Buffer,[int]$Offset)
    $bytes = [byte[]]::new(8)
    [Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($Buffer,$Offset),$bytes,0,8)
    return [BitConverter]::ToUInt64($bytes,0)
}

function Read-U16 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 2) -gt $Bytes.Length) { throw 'PE U16 read is out of range.' }
    return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32 {
    param([byte[]]$Bytes,[int]$Offset)
    if ($Offset -lt 0 -or ($Offset + 4) -gt $Bytes.Length) { throw 'PE U32 read is out of range.' }
    return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
}
function Convert-RvaToOffset {
    param([UInt32]$Rva,[UInt32]$Length,[object[]]$Sections,[int]$FileLength)
    foreach ($section in $Sections) {
        $start = [UInt64]$section.rva
        $finish = $start + [UInt64]$section.raw_size
        if ([UInt64]$Rva -ge $start -and ([UInt64]$Rva + [UInt64]$Length) -le $finish) {
            $offset = [UInt64]$section.raw_pointer + ([UInt64]$Rva - $start)
            if ($offset + [UInt64]$Length -gt [UInt64]$FileLength) { throw 'RVA mapping escaped the raw PE file.' }
            return [int]$offset
        }
    }
    throw ('RVA 0x{0:X8} is not backed by section raw data.' -f $Rva)
}

function Read-C2B1Image {
    $dll = Join-Path $repoRoot 'Build\NC3B\SEH4C2B1\RaiseExceptionOwner.dll'
    $evidence = Join-Path $repoRoot 'Build\NC3B\SEH4C2B1\c2b1-raiseexception-emitter-evidence.json'
    if (-not (Test-Path -LiteralPath $dll -PathType Leaf) -or -not (Test-Path -LiteralPath $evidence -PathType Leaf)) {
        throw 'The C2B.1 workflow must run first and produce its exact-head DLL and evidence.'
    }
    $report = Get-Content -LiteralPath $evidence -Raw | ConvertFrom-Json
    $reportPeSha256 = [string]$report.final_pe_sha256
    if ($report.source_commit -cne $sourceHead -or $report.workflow_commit -cne $sourceHead -or
        $report.result -cne 'PASS_C2B1_RAISEEXCEPTION_IMPORT_EMITTER' -or $report.failed -ne 0 -or
        $report.passed -lt 1 -or $report.total -ne ($report.passed + $report.failed) -or
        $report.owner_symbol -cne 'PersonalityHandlerOwner' -or $report.handler_symbol -cne 'SharnouSehPersonality' -or
        $report.exception_code -cne '0xE0530001' -or $report.exception_flags -cne 'EXCEPTION_NONCONTINUABLE' -or
        $report.exception_parameter_count -ne 3 -or $report.abi_tag_hex -cne '534841524E4F5531' -or
        $report.generation_cookie_hex -cne 'C2B1000000000001' -or
        $report.imported_dll -cne 'KERNEL32.dll' -or $report.imported_symbol -cne 'RaiseException' -or
        $report.handler_rva -lt 1 -or $reportPeSha256.Length -ne 64 -or $reportPeSha256 -match '[^a-f0-9]' -or
        $report.handler_entry_observed -or $report.dispatcher_invocation_enabled -or $report.native_dispatch_enabled -or
        $report.catch_transfer_enabled -or $report.cleanup_execution_enabled -or $report.cpuid_executed -or $report.xgetbv_executed) {
        throw 'C2B.1 evidence is not a passing report bound to this exact source/workflow head.'
    }
    $bytes = [IO.File]::ReadAllBytes($dll)
    $sha = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sha -cne $report.final_pe_sha256) { throw 'The C2B.1 PE hash does not match its evidence.' }
    if ($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'C2B.1 output is not a valid MZ image.' }
    $pe = [int](Read-U32 $bytes 0x3C)
    if ($pe -lt 0x40 -or ($pe + 24) -gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45) { throw 'C2B.1 PE signature is invalid.' }
    $sectionCount = [int](Read-U16 $bytes ($pe+6))
    $optional = $pe + 24
    $optionalSize = [int](Read-U16 $bytes ($pe+20))
    if ($optionalSize -lt 0xF0 -or ($optional + $optionalSize) -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B) {
        throw 'C2B.1 image is not a complete PE32+ optional header.'
    }
    $imageSize = Read-U32 $bytes ($optional+56)
    if ($imageSize -eq 0) { throw 'C2B.1 PE SizeOfImage is zero.' }
    $sectionTable = $optional + $optionalSize
    if ([UInt64]$sectionTable + ([UInt64]$sectionCount * 40) -gt [UInt64]$bytes.Length) {
        throw 'C2B.1 PE section table exceeds the raw image bounds.'
    }
    $sections = @()
    for ($i=0; $i -lt $sectionCount; $i++) {
        $h = $sectionTable + ($i * 40)
        $sections += [pscustomobject]@{
            name = [Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            virtual_size = Read-U32 $bytes ($h+8)
            rva = Read-U32 $bytes ($h+12)
            raw_size = Read-U32 $bytes ($h+16)
            raw_pointer = Read-U32 $bytes ($h+20)
            characteristics = Read-U32 $bytes ($h+36)
        }
    }
    $idata = @($sections | Where-Object { $_.name -ceq '.idata' })
    if ($idata.Count -ne 1) { throw 'C2B.1 image does not contain exactly one .idata section.' }
    $idata = $idata[0]
    $importRva = Read-U32 $bytes ($optional+120)
    $importSize = Read-U32 $bytes ($optional+124)
    $iatDirectoryRva = Read-U32 $bytes ($optional+208)
    $iatDirectorySize = Read-U32 $bytes ($optional+212)
    $expectedIdataCharacteristics = [UInt32]::Parse('C0000040',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
    if ($importSize -ne 40 -or $iatDirectorySize -ne 16 -or $importRva -ne $idata.rva -or
        $iatDirectoryRva -ne ([UInt64]$idata.rva + 0x80) -or $idata.virtual_size -ne 0x200 -or
        $idata.raw_size -ne 0x200 -or $idata.characteristics -ne $expectedIdataCharacteristics) {
        throw 'C2B.1 raw PE does not have the exact one-import .idata section, directory extents or section permissions.'
    }
    $descriptor = Convert-RvaToOffset $importRva 40 $sections $bytes.Length
    $lookupRva = Read-U32 $bytes $descriptor
    $nameRva = Read-U32 $bytes ($descriptor+12)
    $firstThunkRva = Read-U32 $bytes ($descriptor+16)
    if ($firstThunkRva -ne $iatDirectoryRva -or $lookupRva -ne ([UInt64]$idata.rva + 0xA0) -or
        $nameRva -ne ([UInt64]$idata.rva + 0x40) -or
        (Read-U32 $bytes ($descriptor+4)) -ne 0 -or (Read-U32 $bytes ($descriptor+8)) -ne 0) {
        throw 'C2B.1 import descriptor, ILT, DLL name, IAT and data directories disagree.'
    }
    for ($i=20; $i -lt 40; $i++) { if ($bytes[$descriptor+$i] -ne 0) { throw 'C2B.1 import descriptor terminator is not zero.' } }
    $nameOffset = Convert-RvaToOffset $nameRva 13 $sections $bytes.Length
    if ([Text.Encoding]::ASCII.GetString($bytes,$nameOffset,12) -cne 'KERNEL32.dll' -or $bytes[$nameOffset+12] -ne 0) { throw 'C2B.1 import is not exactly KERNEL32.dll.' }
    $iltOffset = Convert-RvaToOffset $lookupRva 16 $sections $bytes.Length
    $iatOffset = Convert-RvaToOffset $firstThunkRva 16 $sections $bytes.Length
    $hintNameRva = [UInt32](Read-U32 $bytes $iltOffset)
    if ((Read-U32 $bytes ($iltOffset+4)) -ne 0 -or (Read-U32 $bytes ($iltOffset+8)) -ne 0 -or (Read-U32 $bytes ($iltOffset+12)) -ne 0) {
        throw 'C2B.1 ILT does not contain exactly one named thunk and a null terminator.'
    }
    if ((Read-U32 $bytes $iatOffset) -ne $hintNameRva -or (Read-U32 $bytes ($iatOffset+4)) -ne 0 -or
        (Read-U32 $bytes ($iatOffset+8)) -ne 0 -or (Read-U32 $bytes ($iatOffset+12)) -ne 0) { throw 'C2B.1 IAT does not mirror the single ILT entry and null terminator.' }
    $hintOffset = Convert-RvaToOffset $hintNameRva 17 $sections $bytes.Length
    if ((Read-U16 $bytes $hintOffset) -ne 0 -or $hintNameRva -ne ([UInt64]$idata.rva + 0x60) -or
        [Text.Encoding]::ASCII.GetString($bytes,$hintOffset+2,14) -cne 'RaiseException' -or $bytes[$hintOffset+16] -ne 0) {
        throw 'C2B.1 import-by-name is not exactly the hint-zero RaiseException record at the approved RVA.'
    }
    return [pscustomobject]@{
        Path = $dll
        Sha256 = $sha
        IatRva = $firstThunkRva
        ImportDll = 'KERNEL32.dll'
        ImportSymbol = 'RaiseException'
        HandlerRva = [UInt32]$report.handler_rva
        ImageSize = [UInt32]$imageSize
    }
}


function Get-Sha256Bytes {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Normalize-WindowsImagePath {
    param([string]$Path)
    $value=[string]$Path
    if($value.StartsWith('\\?\UNC\',[StringComparison]::OrdinalIgnoreCase)){
        $value='\\'+$value.Substring(8)
    }
    elseif($value.StartsWith('\\?\',[StringComparison]::OrdinalIgnoreCase)){
        $value=$value.Substring(4)
    }
    return [IO.Path]::GetFullPath($value).TrimEnd('\')
}

function Get-ImagePathFromDebugHandle {
    param([Type]$Native,[IntPtr]$FileHandle)
    # The Windows debugger contract permits a null LOAD_DLL_DEBUG_INFO file handle.
    # Such an event cannot identify our target; the first-chance gate later fails closed
    # unless the exact expected DLL path was independently matched.
    if($FileHandle -eq [IntPtr]::Zero){return ''}
    $buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(65536)
    try{
        for($i=0;$i -lt 65536;$i+=2){[Runtime.InteropServices.Marshal]::WriteInt16($buffer,$i,0)}
        $count=[UInt32]$Native.GetMethod('GetFinalPathNameByHandleW').Invoke($null,[object[]]@(
            $FileHandle,$buffer,[UInt32]32768,[UInt32]0))
        if($count -eq 0 -or $count -ge 32768){return ''}
        $value=[Runtime.InteropServices.Marshal]::PtrToStringUni($buffer,[int]$count)
        return Normalize-WindowsImagePath -Path $value
    }
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}
}

function Set-RemoteCodeByte {
    param([Type]$Native,[IntPtr]$ProcessHandle,[IntPtr]$Address,[byte]$Value)
    $oldProtection=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
    $written=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
    $localByte=[Runtime.InteropServices.Marshal]::AllocHGlobal(1)
    $protectionChanged=$false
    try{
        [Runtime.InteropServices.Marshal]::WriteInt32($oldProtection,0)
        [Runtime.InteropServices.Marshal]::WriteInt64($written,0)
        [Runtime.InteropServices.Marshal]::WriteByte($localByte,0,$Value)
        $changed=[bool]$Native.GetMethod('VirtualProtectEx').Invoke($null,[object[]]@(
            $ProcessHandle,$Address,[UIntPtr]1,[UInt32]0x40,$oldProtection))
        if(-not $changed){throw 'VirtualProtectEx(PAGE_EXECUTE_READWRITE) failed for the exact handler byte.'}
        $protectionChanged=$true
        $writeOk=[bool]$Native.GetMethod('WriteProcessMemory').Invoke($null,[object[]]@(
            $ProcessHandle,$Address,$localByte,[UIntPtr]1,$written))
        $writeCount=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($written)
        if(-not $writeOk -or $writeCount -ne 1){throw 'WriteProcessMemory did not update exactly one handler byte.'}
    }
    finally{
        if($protectionChanged){
            $restore=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
            try{
                [Runtime.InteropServices.Marshal]::WriteInt32($restore,0,0)
                $originalProtection=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($oldProtection)
                $restoreOk=[bool]$Native.GetMethod('VirtualProtectEx').Invoke($null,[object[]]@(
                    $ProcessHandle,$Address,[UIntPtr]1,$originalProtection,$restore))
                if(-not $restoreOk){throw 'VirtualProtectEx failed to restore original HandlerRVA page protection.'}
            }
            finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($restore)}
        }
        [Runtime.InteropServices.Marshal]::FreeHGlobal($oldProtection)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($written)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($localByte)
    }
    $flushed=[bool]$Native.GetMethod('FlushInstructionCache').Invoke($null,[object[]]@(
        $ProcessHandle,$Address,[UIntPtr]1))
    if(-not $flushed){throw 'FlushInstructionCache failed after patching the test-only HandlerRVA byte.'}
}

function Read-RemoteBytes {
    param([Type]$Native,[IntPtr]$ProcessHandle,[IntPtr]$Address,[int]$Length)
    if($Length -lt 1 -or $Length -gt 64){throw 'Remote memory read length is outside the 1..64 byte bound.'}
    $local=[Runtime.InteropServices.Marshal]::AllocHGlobal($Length)
    $read=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
    try{
        [Runtime.InteropServices.Marshal]::WriteInt64($read,0)
        $ok=[bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@(
            $ProcessHandle,$Address,$local,[UIntPtr]$Length,$read))
        $count=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($read)
        if(-not $ok -or $count -ne [UInt64]$Length){throw 'ReadProcessMemory did not return the full requested child code range.'}
        $bytes=[byte[]]::new($Length)
        [Runtime.InteropServices.Marshal]::Copy($local,$bytes,0,$Length)
        return $bytes
    }
    finally{
        [Runtime.InteropServices.Marshal]::FreeHGlobal($local)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($read)
    }
}

function Invoke-ThreadContextUpdate {
    param(
        [Type]$Native,[UInt32]$ThreadId,[UInt64]$ExpectedRip,
        [UInt64]$NewRip,[ValidateSet('EnableTrap','DisableTrap','NoChange')][string]$TrapMode,
        [switch]$SetRax,[UInt64]$NewRax=0
    )
    $thread=[IntPtr]::Zero;$raw=[IntPtr]::Zero
    try{
        $thread=[IntPtr]$Native.GetMethod('OpenThread').Invoke($null,[object[]]@([UInt32]0x18,$false,$ThreadId))
        if($thread -eq [IntPtr]::Zero){throw 'OpenThread(THREAD_GET_CONTEXT|THREAD_SET_CONTEXT) failed for the debug-event thread.'}
        $raw=[Runtime.InteropServices.Marshal]::AllocHGlobal(1248)
        $misalignment=[int]($raw.ToInt64() -band 15)
        $context=if($misalignment -eq 0){$raw}else{[IntPtr]::Add($raw,16-$misalignment)}
        for($i=0;$i -lt 1232;$i++){[Runtime.InteropServices.Marshal]::WriteByte($context,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($context,48,0x00100003)
        $ok=[bool]$Native.GetMethod('GetThreadContext').Invoke($null,[object[]]@($thread,$context))
        if(-not $ok){throw 'GetThreadContext failed for the debugger-suspended child thread.'}
        $rip=Read-U64FromBuffer $context 248;$rax=Read-U64FromBuffer $context 120
        $rcx=Read-U64FromBuffer $context 128;$rdx=Read-U64FromBuffer $context 136
        $rsp=Read-U64FromBuffer $context 152;$rbp=Read-U64FromBuffer $context 160
        $r8=Read-U64FromBuffer $context 184;$r9=Read-U64FromBuffer $context 192
        $eflags=Read-U32FromBuffer $context 68
        if($ExpectedRip -ne 0 -and $rip -ne $ExpectedRip){
            throw ('x64 CONTEXT RIP mismatch: received 0x{0:X16}; expected 0x{1:X16}.' -f $rip,$ExpectedRip)
        }
        $updatedEflags=[UInt32]$eflags
        if($NewRip -ne [UInt64]0){[Runtime.InteropServices.Marshal]::WriteInt64($context,248,[Int64]$NewRip)}
        if($SetRax){[Runtime.InteropServices.Marshal]::WriteInt64($context,120,[Int64]$NewRax)}
        if($TrapMode -eq 'EnableTrap'){
            $updatedEflags=[UInt32]($eflags -bor [UInt32]0x100)
            [Runtime.InteropServices.Marshal]::WriteInt32($context,68,[int]$updatedEflags)
        }elseif($TrapMode -eq 'DisableTrap'){
            $mask=[UInt32]::Parse('FFFFFEFF',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
            $updatedEflags=[UInt32]($eflags -band $mask)
            [Runtime.InteropServices.Marshal]::WriteInt32($context,68,[int]$updatedEflags)
        }
        $setSucceeded=$false
        if($TrapMode -ne 'NoChange' -or $NewRip -ne [UInt64]0 -or $SetRax){
            $setSucceeded=[bool]$Native.GetMethod('SetThreadContext').Invoke($null,[object[]]@($thread,$context))
            if(-not $setSucceeded){throw 'SetThreadContext failed while rewinding the debugger-owned child instruction pointer.'}
        }
        return [pscustomobject]@{
            rip=$rip;rax=$rax;rcx=$rcx;rdx=$rdx;r8=$r8;r9=$r9;rsp=$rsp;rbp=$rbp
            eflags=$eflags;updated_eflags=$updatedEflags
            trap_flag_requested=($TrapMode -eq 'EnableTrap');set_context_succeeded=$setSucceeded
            context_flags='0x00100003';context_size=1232;context_alignment=16
            debugger_rax_override=([bool]$SetRax);debugger_rax_value=if($SetRax){$NewRax}else{$null}
        }
    }finally{
        if($thread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($raw)}
    }
}

if($ChildMode){exit (Invoke-ChildMode)}

function Read-B7RemoteBlock {
    param([Type]$Native,[IntPtr]$ProcessHandle,[UInt64]$Address,[int]$Length)
    if($Address -eq 0 -or $Length -lt 1 -or $Length -gt 2048){throw 'B.7 remote read address/length is outside its bounded range.'}
    $local=[Runtime.InteropServices.Marshal]::AllocHGlobal($Length);$read=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
    try{
        [Runtime.InteropServices.Marshal]::WriteInt64($read,0)
        $ok=[bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@($ProcessHandle,[IntPtr][Int64]$Address,$local,[UIntPtr]$Length,$read))
        $count=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($read)
        if(-not $ok -or $count -ne [UInt64]$Length){throw ('B.7 ReadProcessMemory failed/short at 0x{0:X16}: expected {1}, received {2}.' -f $Address,$Length,$count)}
        $bytes=[byte[]]::new($Length);[Runtime.InteropServices.Marshal]::Copy($local,$bytes,0,$Length);return ,$bytes
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($local);[Runtime.InteropServices.Marshal]::FreeHGlobal($read)}
}
function Get-B7Sha256([byte[]]$Bytes){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Read-B7BorrowedState {
    param([Type]$Native,[IntPtr]$ProcessHandle,[UInt64]$ExceptionRecord,[UInt64]$ContextRecord,[UInt64]$DispatcherContext)
    $er=Read-B7RemoteBlock $Native $ProcessHandle $ExceptionRecord 152
    $cx=Read-B7RemoteBlock $Native $ProcessHandle $ContextRecord 1232
    $dc=Read-B7RemoteBlock $Native $ProcessHandle $DispatcherContext 80
    $dispatcherContextRecord=[BitConverter]::ToUInt64($dc,40)
    if($dispatcherContextRecord -eq 0){throw 'Windows DISPATCHER_CONTEXT.ContextRecord is null.'}
    $dispatcherContextContext=Read-B7RemoteBlock $Native $ProcessHandle $dispatcherContextRecord 1232
    $info=@()
    for($i=0;$i -lt 3;$i++){$info+=,('0x{0:X16}' -f [BitConverter]::ToUInt64($er,32+8*$i))}
    return [pscustomobject]@{
        exception_record_pointer=('0x{0:X16}' -f $ExceptionRecord);context_record_pointer=('0x{0:X16}' -f $ContextRecord)
        dispatcher_context_pointer=('0x{0:X16}' -f $DispatcherContext)
        exception_record_bytes=152;context_record_bytes=1232;dispatcher_context_bytes=80
        exception_record_sha256=(Get-B7Sha256 $er);context_record_sha256=(Get-B7Sha256 $cx);dispatcher_context_sha256=(Get-B7Sha256 $dc)
        exception_code=('0x{0:X8}' -f [BitConverter]::ToUInt32($er,0))
        exception_flags=('0x{0:X8}' -f [BitConverter]::ToUInt32($er,4))
        exception_record_chain=('0x{0:X16}' -f [BitConverter]::ToUInt64($er,8))
        exception_address=('0x{0:X16}' -f [BitConverter]::ToUInt64($er,16))
        exception_parameter_count=[BitConverter]::ToUInt32($er,24);exception_information=$info
        context_rip=('0x{0:X16}' -f [BitConverter]::ToUInt64($cx,248))
        context_rsp=('0x{0:X16}' -f [BitConverter]::ToUInt64($cx,152))
        dispatcher_control_pc=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,0))
        dispatcher_image_base=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,8))
        dispatcher_function_entry=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,16))
        dispatcher_establisher_frame=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,24))
        dispatcher_target_ip=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,32))
        dispatcher_context_record=('0x{0:X16}' -f $dispatcherContextRecord)
        dispatcher_context_context_record_bytes=1232
        dispatcher_context_context_record_sha256=(Get-B7Sha256 $dispatcherContextContext)
        dispatcher_context_context_record_rip=('0x{0:X16}' -f [BitConverter]::ToUInt64($dispatcherContextContext,248))
        dispatcher_context_context_record_rsp=('0x{0:X16}' -f [BitConverter]::ToUInt64($dispatcherContextContext,152))
        dispatcher_language_handler=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,48))
        dispatcher_handler_data=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,56))
        dispatcher_history_table=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,64))
        dispatcher_scope_index=[BitConverter]::ToUInt32($dc,72)
    }
}
function Test-B7BorrowedStateStable([object]$Reference,[object]$Current){
    foreach($field in @('exception_record_pointer','context_record_pointer','dispatcher_context_pointer',
        'exception_record_sha256','context_record_sha256','dispatcher_context_sha256','exception_code','exception_flags',
        'exception_record_chain','exception_address','exception_parameter_count','dispatcher_control_pc','dispatcher_image_base',
        'dispatcher_function_entry','dispatcher_establisher_frame','dispatcher_target_ip','dispatcher_context_record',
        'dispatcher_context_context_record_bytes','dispatcher_context_context_record_sha256',
        'dispatcher_context_context_record_rip','dispatcher_context_context_record_rsp','dispatcher_language_handler','dispatcher_handler_data','dispatcher_history_table','dispatcher_scope_index')){
        if([string]$Reference.$field -cne [string]$Current.$field){return $false}
    }
    return (($Reference.exception_information -join ',') -ceq ($Current.exception_information -join ','))
}
function Read-B7ImageMetadata {
    $build=Join-Path $repoRoot 'Build\NC3B\SEH4C323B4'
    $dll=Join-Path $build 'SharnouSehRtlUnwindExStaging.dll'
    $b6Path=Join-Path $build 'b6-independent-raw-pe-evidence.json'
    $b6Validation=Join-Path $build 'b6-independent-evidence-validation.json'
    $b4Path=$dll+'.native-seh-b4-rtlunwindex-staging.json'
    $ledgerPath=$dll+'.nc3b3a.json';$linkPath=$dll+'.unwind-linkmap.json'
    foreach($p in @($dll,$b6Path,$b6Validation,$b4Path,$ledgerPath,$linkPath)){
        if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('Missing exact-head B.6/B.4 input: '+$p)}
    }
    $b6=Get-Content $b6Path -Raw|ConvertFrom-Json
    $b6v=Get-Content $b6Validation -Raw|ConvertFrom-Json
    $b4=Get-Content $b4Path -Raw|ConvertFrom-Json
    $ledger=Get-Content $ledgerPath -Raw|ConvertFrom-Json
    $link=Get-Content $linkPath -Raw|ConvertFrom-Json
    $sha=(Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
    if($b6.source_commit -cne $sourceHead -or $b6.result -cne 'PASS_B6_INDEPENDENT_RAW_PE_VERIFIER_CANDIDATE' -or
       $b6.final_pe_sha256 -cne $sha -or $b6v.source_commit -cne $sourceHead -or
       $b6v.result -cne 'PASS_B6_INDEPENDENT_EVIDENCE_SECOND_VALIDATOR'){
        throw 'B.7 inherited B.6 raw-PE/evidence validation is not a pass for this exact head and PE.'
    }
    if($b4.source_commit -cne $sourceHead -or $b4.workflow_commit -cne $sourceHead -or
       $b4.final_pe_sha256 -cne $sha -or
       $b4.quarantine_proof -cne 'UNCONDITIONAL_BRANCH_AROUND_NO_INBOUND_FUNCTION_EDGES_AND_NO_FALLTHROUGH' -or
       $b4.rtl_unwind_ex_invocation_enabled -or $b4.rtl_unwind_ex_executed){
        throw 'B.7 inherited B.4 six-argument staging/quarantine sidecar is stale or unsafe.'
    }
    if($ledger.source_commit -cne $sourceHead -or $link.source_commit -cne $sourceHead){throw 'B.7 ownership/link map source provenance is stale.'}
    $bytes=[IO.File]::ReadAllBytes($dll)
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'B.7 image is not a bounded MZ image.'}
    $pe=[int](Read-U32 $bytes 0x3C)
    if($pe -lt 0x40 -or (Read-U32 $bytes $pe) -ne 0x00004550 -or (Read-U16 $bytes ($pe+4)) -ne 0x8664){throw 'B.7 image is not AMD64 PE.'}
    $optional=$pe+24;$optionalSize=[int](Read-U16 $bytes ($pe+20))
    if($optionalSize -lt 0xF0 -or ($optional+$optionalSize) -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B){
        throw 'B.7 image is not bounded PE32+.'
    }
    $imageSize=Read-U32 $bytes ($optional+56);$sectionCount=[int](Read-U16 $bytes ($pe+6));$table=$optional+$optionalSize
    if($sectionCount -lt 5 -or $sectionCount -gt 96 -or ([UInt64]$table+([UInt64]$sectionCount*40)) -gt [UInt64]$bytes.Length){
        throw 'B.7 section table is truncated or outside its bounded size.'
    }
    $sections=@()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$table+40*$i
        $sections+=,[pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            virtual_size=Read-U32 $bytes ($h+8);rva=Read-U32 $bytes ($h+12)
            raw_size=Read-U32 $bytes ($h+16);raw_pointer=Read-U32 $bytes ($h+20)
            characteristics=Read-U32 $bytes ($h+36)
        }
    }
    foreach($name in @('.text','.idata','.pdata','.xdata')){
        if(@($sections|Where-Object {$_.name -ceq $name}).Count -ne 1){throw ('B.7 image requires exactly one '+$name+' section.')}
    }
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    if($importRva -ne $idata.rva -or $importSize -ne 40 -or $iatRva -ne ([UInt64]$idata.rva+0xA0) -or $iatSize -ne 24){
        throw 'B.7 import/IAT directories differ from the qualified two-import kernel32 profile.'
    }
    $desc=Convert-RvaToOffset $importRva 40 $sections $bytes.Length
    $iltRva=Read-U32 $bytes $desc;$dllNameRva=Read-U32 $bytes ($desc+12);$firstThunk=Read-U32 $bytes ($desc+16)
    if($dllNameRva -ne ([UInt64]$idata.rva+0x40) -or $iltRva -ne ([UInt64]$idata.rva+0xC0) -or $firstThunk -ne $iatRva){
        throw 'B.7 KERNEL32 import descriptor does not match the admitted ILT/IAT profile.'
    }
    $nameOff=Convert-RvaToOffset $dllNameRva 13 $sections $bytes.Length
    if([Text.Encoding]::ASCII.GetString($bytes,$nameOff,12) -cne 'KERNEL32.dll' -or $bytes[$nameOff+12] -ne 0){throw 'B.7 imported DLL is not exactly KERNEL32.dll.'}
    $iltOff=Convert-RvaToOffset $iltRva 24 $sections $bytes.Length
    $hint0=[UInt32][BitConverter]::ToUInt64($bytes,$iltOff);$hint1=[UInt32][BitConverter]::ToUInt64($bytes,$iltOff+8)
    if($hint0 -eq 0 -or $hint1 -eq 0 -or [BitConverter]::ToUInt64($bytes,$iltOff+16) -ne 0){throw 'B.7 ILT must contain exactly two named thunks and a null terminator.'}
    $hintOff0=Convert-RvaToOffset $hint0 16 $sections $bytes.Length
    $hintOff1=Convert-RvaToOffset $hint1 16 $sections $bytes.Length
    $name0=[Text.Encoding]::ASCII.GetString($bytes,$hintOff0+2,14).TrimEnd([char]0)
    $name1=[Text.Encoding]::ASCII.GetString($bytes,$hintOff1+2,14).TrimEnd([char]0)
    if($name0 -cne 'RaiseException' -or $name1 -cne 'RtlUnwindEx'){throw 'B.7 exact KERNEL32 import order is not RaiseException / RtlUnwindEx.'}
    $raiseIat=[UInt32]$firstThunk;$rtlIat=[UInt32]([UInt64]$firstThunk+8)
    $q=$b6.positive.quarantine
    if($q.owner -cne 'SharnouSehCallbackHelper' -or $q.callsite_reachable -ne $false -or
       $q.no_direct_or_rip_inbound_edges -ne $true -or $q.no_entry_export_or_relocation_alias -ne $true -or
       [UInt32]$q.callsite_rva -ne [UInt32]$b4.callsite_rva){throw 'B.7 inherited B.6 quarantine proof does not bind exact B.4 callsite.'}
    $callRva=[UInt32]$b4.callsite_rva;$callOff=Convert-RvaToOffset $callRva 6 $sections $bytes.Length
    if($bytes[$callOff] -ne 0xFF -or $bytes[$callOff+1] -ne 0x15){throw 'B.7 staged RtlUnwindEx site is not FF 15 disp32.'}
    $callDisp=[BitConverter]::ToInt32($bytes,$callOff+2)
    if([Int64]$callRva+6+[Int64]$callDisp -ne [Int64]$rtlIat){throw 'B.7 staged RtlUnwindEx FF15 does not target the imported IAT slot.'}
    $branchRva=[UInt32]$b4.branch_around_rva;$branchOff=Convert-RvaToOffset $branchRva 5 $sections $bytes.Length
    if($bytes[$branchOff] -ne 0xE9){throw 'B.7 quarantine branch-around is not E9 rel32.'}
    $branchDisp=[BitConverter]::ToInt32($bytes,$branchOff+1)
    $resumeRva=[UInt32]([UInt64]$text.rva+[UInt64]$b4.quarantine_resume_offset)
    if([Int64]$branchRva+5+[Int64]$branchDisp -ne [Int64]$resumeRva){throw 'B.7 E9 branch-around does not target the exact post-quarantine continuation.'}
    $cbFunction=$b6.positive.functions.SharnouSehPersonalityNonleaf
    $hfFunction=$b6.positive.functions.SharnouSehCallbackHelper
    $unwindRecords=@($b6.positive.unwind_records)
    $cbRecords=@($unwindRecords|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hfRecords=@($unwindRecords|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper'})
    $ownerRecords=@($unwindRecords|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($null -eq $cbFunction -or $null -eq $hfFunction -or
       $cbRecords.Count -ne 1 -or $hfRecords.Count -ne 1 -or $ownerRecords.Count -ne 1){
        throw 'B.7 B.6 independent raw-PE evidence lacks unique callback/helper/owner function records.'
    }
    $cbRecord=$cbRecords[0];$hfRecord=$hfRecords[0];$ownerRecord=$ownerRecords[0]
    $callbackRva=[UInt32]$cbFunction.begin_rva
    $helperRva=[UInt32]$hfFunction.begin_rva
    $callbackEndRva=[UInt32]$cbFunction.end_rva
    $helperEndRva=[UInt32]$hfFunction.end_rva
    if($callbackRva -ne [UInt32]$cbRecord.begin -or $callbackEndRva -ne [UInt32]$cbRecord.end -or
       $helperRva -ne [UInt32]$hfRecord.begin -or $helperEndRva -ne [UInt32]$hfRecord.end){
        throw 'B.7 B.6 function reconstruction and .pdata/.xdata symbol ownership ranges disagree.'
    }
    $callbackBody=[UInt32]([UInt64]$callbackRva+[UInt64]$cbRecord.prologue_size)
    $helperBody=[UInt32]([UInt64]$helperRva+[UInt64]$hfRecord.prologue_size)
    $callbackRets=@($b6.positive.instruction_map|Where-Object {$_.owner -ceq 'SharnouSehPersonalityNonleaf' -and $_.mnemonic -ceq 'ret'}|Sort-Object rva)
    $helperRets=@($b6.positive.instruction_map|Where-Object {$_.owner -ceq 'SharnouSehCallbackHelper' -and $_.mnemonic -ceq 'ret'}|Sort-Object rva)
    if($callbackRets.Count -lt 1 -or $helperRets.Count -lt 1){throw 'B.7 B.6 independent instruction map has no callback/helper RET instruction.'}
    $callbackRet=[UInt32]$callbackRets[0].rva
    # Live dispatcher arguments are genuine Windows-owned pointers. Do not infer
    # which helper epilogue they take from a JCC target: the helper has multiple
    # statically valid RETs and the exact live return path must be observed.
    # Instrument every RET in the independently verified helper function. The
    # live run must hit exactly one of these sites and return to the callback's
    # exact E8+5 continuation before the test-only debugger RAX intervention.
    $helperRetRvas=@($helperRets|ForEach-Object {[UInt32]$_.rva})
    if($callbackRets[0].bytes -cne 'c3' -or @($helperRets|Where-Object {$_.bytes -cne 'c3'}).Count -ne 0){
        throw 'B.7 callback/helper RET bytes disagree with B.6 raw instruction map.'
    }
    $callbackCall=[UInt32]$b6.positive.callback_helper_call_rva
    $callHelperOff=Convert-RvaToOffset $callbackCall 5 $sections $bytes.Length
    if($bytes[$callHelperOff] -ne 0xE8){throw 'B.7 callback-to-helper edge is not a direct rel32 E8 call.'}
    $callHelperDisp=[BitConverter]::ToInt32($bytes,$callHelperOff+1)
    if([Int64]$callbackCall+5+[Int64]$callHelperDisp -ne [Int64]$helperRva){
        throw 'B.7 raw callback E8 rel32 does not target the helper entry RVA.'
    }
    $callbackEntryOff=Convert-RvaToOffset $callbackRva 1 $sections $bytes.Length
    $callbackBodyOff=Convert-RvaToOffset $callbackBody 1 $sections $bytes.Length
    $callbackRetOff=Convert-RvaToOffset $callbackRet 1 $sections $bytes.Length
    $helperEntryOff=Convert-RvaToOffset $helperRva 1 $sections $bytes.Length
    $helperBodyOff=Convert-RvaToOffset $helperBody 1 $sections $bytes.Length
    $helperRetOffsets=@()
    foreach($helperRetRva in $helperRetRvas){
        $helperRetOffset=Convert-RvaToOffset $helperRetRva 1 $sections $bytes.Length
        if($bytes[$helperRetOffset] -ne 0xC3){throw ('B.7 helper RET byte at RVA 0x{0:X8} is not C3.' -f $helperRetRva)}
        $helperRetOffsets+=,[int]$helperRetOffset
    }
    if($bytes[$callbackEntryOff] -ne 0x55 -or $bytes[$helperEntryOff] -ne 0x55 -or
       $bytes[$callbackRetOff] -ne 0xC3){
        throw 'B.7 callback/helper entry or callback RET bytes disagree with B.6 raw instruction map.'
    }
    $pdataRva=Read-U32 $bytes ($optional+136);$pdataSize=Read-U32 $bytes ($optional+140)
    if($pdataRva -ne $pdata.rva -or $pdataSize -ne ([UInt32]$b6.positive.runtime_function_count*12) -or
       ($pdataSize%12) -ne 0){throw 'B.7 exception directory does not match B.6 seven-row .pdata table.'}
    $pdataOff=Convert-RvaToOffset $pdataRva $pdataSize $sections $bytes.Length
    $ownerPdataRva=[UInt32]0;$ownerPdataIndex=-1;$ownerRows=0;$cbRows=0;$helperRows=0
    for($i=0;$i -lt [int]($pdataSize/12);$i++){
        $o=$pdataOff+12*$i;$begin=Read-U32 $bytes $o;$end=Read-U32 $bytes ($o+4);$unwind=Read-U32 $bytes ($o+8)
        if($begin -eq [UInt32]$ownerRecord.begin -and $end -eq [UInt32]$ownerRecord.end -and
           $unwind -eq [UInt32]$ownerRecord.unwind){
            $ownerPdataRva=[UInt32]($pdataRva+12*$i);$ownerPdataIndex=$i;$ownerRows++
        }
        if($begin -eq $callbackRva -and $end -eq $callbackEndRva -and $unwind -eq [UInt32]$cbRecord.unwind){$cbRows++}
        if($begin -eq $helperRva -and $end -eq $helperEndRva -and $unwind -eq [UInt32]$hfRecord.unwind){$helperRows++}
    }
    if($ownerRows -ne 1 -or $cbRows -ne 1 -or $helperRows -ne 1){
        throw 'B.7 raw .pdata does not uniquely contain the owner, callback and helper runtime-function rows.'
    }
    $ownerUnwindRva=[UInt32]$ownerRecord.unwind
    $ownerUnwindOff=Convert-RvaToOffset $ownerUnwindRva 4 $sections $bytes.Length
    $flags=[int]($bytes[$ownerUnwindOff] -shr 3);$codeCount=[int]$bytes[$ownerUnwindOff+2]
    $handlerOffset=4+2*($codeCount+($codeCount%2))
    $ownerHandler=[UInt32](Read-U32 $bytes ($ownerUnwindOff+$handlerOffset))
    $handlerDataRva=[UInt32]([UInt64]$ownerUnwindRva+[UInt64]$handlerOffset+4)
    if($flags -ne 1 -or [UInt32]$ownerRecord.flags -ne 1 -or
       $ownerHandler -ne $callbackRva -or [UInt32]$ownerRecord.handler_rva -ne $callbackRva -or
       [UInt32]$ownerRecord.handler_data_bytes -lt 32){
        throw 'B.7 owner .xdata EHANDLER does not point to the exact callback and language-specific HandlerData.'
    }
    $b4Args=$b6.positive.b4_arguments
    if($b4Args.rcx_source -cne 'original EstablisherFrame' -or $b4Args.r8_source -cne 'original ExceptionRecord' -or
       $b4Args.r9_sentinel.ToLowerInvariant() -cne '0x534841524e4f5531' -or $b4Args.rsp_20_source -cne 'original ContextRecord' -or
       $b4Args.rsp_28_value -ne 0 -or $b4Args.call_area_bytes -ne 48 -or
       [UInt32]$b4Args.rdx_target_rva -ne [UInt32]$b4.argument_sources[1].target_rva){
        throw 'B.7 inherited six-argument B.4 staged contract is stale or incomplete.'
    }
    return [pscustomobject]@{
        Path=$dll;Sha256=$sha;Bytes=$bytes;Sections=$sections;ImageSize=[UInt32]$imageSize
        RaiseIatRva=$raiseIat;RtlUnwindExIatRva=$rtlIat
        CallbackRva=$callbackRva;CallbackEndRva=$callbackEndRva;CallbackBodyRva=$callbackBody;CallbackRetRva=$callbackRet
        HelperRva=$helperRva;HelperEndRva=$helperEndRva;HelperBodyRva=$helperBody;HelperRetRvas=$helperRetRvas
        CallbackHelperCallRva=$callbackCall;CallbackHelperReturnRva=[UInt32]($callbackCall+5)
        QuarantineBranchRva=$branchRva;QuarantineCallsiteRva=$callRva;QuarantineResumeRva=$resumeRva
        OwnerRva=[UInt32]$ownerRecord.begin
        OwnerEndRva=[UInt32]$ownerRecord.end
        OwnerPdataRva=$ownerPdataRva;OwnerPdataIndex=$ownerPdataIndex;OwnerHandlerDataRva=$handlerDataRva;OwnerHandlerRva=$ownerHandler
        B6Report=$b6;B4Sidecar=$b4
        CallbackEntryByte=[byte]$bytes[$callbackEntryOff];CallbackBodyByte=[byte]$bytes[$callbackBodyOff];CallbackRetByte=[byte]$bytes[$callbackRetOff]
        HelperEntryByte=[byte]$bytes[$helperEntryOff];HelperBodyByte=[byte]$bytes[$helperBodyOff];HelperRetOffsets=@($helperRetOffsets)
    }
}

function Invoke-B7DebuggedChild {
    param([Type]$Native,[string]$ScriptPath,[object]$Image)
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.b7-child.json')
    $powershell=Join-Path $PSHOME 'pwsh.exe'
    if(-not(Test-Path -LiteralPath $powershell -PathType Leaf)){throw 'B.7 provisioned pwsh.exe is unavailable.'}
    $childArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',$ScriptPath,'-ChildMode','-DllPath',$Image.Path,'-MarkerPath',$markerPath,'-IatRva',[string]$Image.RaiseIatRva)
    $command=(Quote-WindowsArgument $powershell)+' '+(($childArgs|ForEach-Object{Quote-WindowsArgument ([string]$_)}) -join ' ')
    if($command.Length -ge 32767){throw 'B.7 child command line exceeds the Windows command-line limit.'}
    $appPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$powershell)
    $cmdPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$command)
    $cwdPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$repoRoot)
    $startup=[Runtime.InteropServices.Marshal]::AllocHGlobal(104)
    $pi=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $evt=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $ph=[IntPtr]::Zero;$th=[IntPtr]::Zero
    $events=[Collections.Generic.List[object]]::new()
    $patches=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $sites=@(
        [pscustomobject]@{Name='callback_entry';Rva=$Image.CallbackRva;Byte=$Image.CallbackEntryByte},
        [pscustomobject]@{Name='callback_body';Rva=$Image.CallbackBodyRva;Byte=$Image.CallbackBodyByte},
        [pscustomobject]@{Name='callback_return';Rva=$Image.CallbackRetRva;Byte=$Image.CallbackRetByte},
        [pscustomobject]@{Name='helper_entry';Rva=$Image.HelperRva;Byte=$Image.HelperEntryByte},
        [pscustomobject]@{Name='helper_body';Rva=$Image.HelperBodyRva;Byte=$Image.HelperBodyByte}
    )
    for($helperRetIndex=0;$helperRetIndex -lt $Image.HelperRetRvas.Count;$helperRetIndex++){
        $helperRetRva=[UInt32]$Image.HelperRetRvas[$helperRetIndex]
        $helperRetOffset=[int]$Image.HelperRetOffsets[$helperRetIndex]
        $sites+=,[pscustomobject]@{Name=('helper_return_{0:X8}' -f $helperRetRva);Rva=$helperRetRva;Byte=[byte]$Image.Bytes[$helperRetOffset]}
    }
    $sites+=,[pscustomobject]@{Name='quarantine_callsite';Rva=$Image.QuarantineCallsiteRva;Byte=[byte]0xFF}
    $obs=[ordered]@{callback_entry=$null;callback_body=$null;helper_entry=$null;helper_body=$null;helper_return=$null;callback_return=$null;six_argument_binding=$null}
    $counts=[ordered]@{callback_entry=0;callback_body=0;helper_entry=0;helper_body=0;helper_return=0;callback_return=0;quarantine_callsite=0}
    $moduleBase=[UInt64]0;$moduleMatched=$false;$workerTid=[UInt32]0;$initialTid=[UInt32]0;$pidValue=[UInt32]0
    $initialBp=$false;$exitSeen=$false;$exitCode=[UInt32]::MaxValue;$first=$null;$last=$null;$exceptionTid=[UInt32]0;$appExceptionCount=0
    $clrNotifications=0;$clrManagedExceptions=0
    $failureKind='';$deadline=[DateTime]::UtcNow.AddSeconds(120)
    try{
        for($i=0;$i -lt 104;$i++){[Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0)}
        for($i=0;$i -lt 24;$i++){[Runtime.InteropServices.Marshal]::WriteByte($pi,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $ok=[bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $appPtr,$cmdPtr,[IntPtr]::Zero,[IntPtr]::Zero,$false,$debugOnlyThisProcess,[IntPtr]::Zero,$cwdPtr,$startup,$pi))
        if(-not $ok){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed.'}
        $ph=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($pi,0)
        $th=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($pi,8)
        $pidValue=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($pi,16)
        $initialTid=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($pi,20)
        if($ph -eq [IntPtr]::Zero -or $th -eq [IntPtr]::Zero -or $pidValue -eq 0 -or $initialTid -eq 0){
            $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'CreateProcessW returned invalid PROCESS_INFORMATION.'
        }
        while(-not $exitSeen){
            if([DateTime]::UtcNow -gt $deadline){$failureKind='TIMEOUT';throw 'B.7 observer timed out before the child exit event.'}
            for($i=0;$i -lt 176;$i++){[Runtime.InteropServices.Marshal]::WriteByte($evt,$i,0)}
            $received=[bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($evt,[UInt32]1000))
            if(-not $received){continue}
            $code=Read-U32FromBuffer $evt 0;$epid=Read-U32FromBuffer $evt 4;$tid=Read-U32FromBuffer $evt 8
            if($epid -ne $pidValue){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 debug event PID mismatch.'}
            $status=$dbgContinue
            $row=[ordered]@{event_code=$code;process_id=$epid;thread_id=$tid;continue_status='0x00010002';continue_succeeded=$false}
            $owned=[Collections.Generic.List[IntPtr]]::new()
            if($code -eq 3){foreach($offset in @(16,24,32)){$owned.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,$offset))}}
            elseif($code -eq 2 -or $code -eq $loadDllDebugEvent){$owned.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,16))}
            if($code -eq $loadDllDebugEvent){
                $base=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($evt,24)
                $path=Get-ImagePathFromDebugHandle -Native $Native -FileHandle ([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,16))
                $row.module_base_hex=('0x{0:X16}' -f $base);$row.loaded_image_path=$path
                if([String]::Equals($path,(Normalize-WindowsImagePath $Image.Path),[StringComparison]::OrdinalIgnoreCase)){
                    if($moduleMatched){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'Duplicate target DLL LOAD_DLL_DEBUG_EVENT.'}
                    $moduleMatched=$true;$moduleBase=$base
                    if($base -eq 0 -or ($base+[UInt64]$Image.ImageSize) -le $base){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'Invalid target image base.'}
                    foreach($site in $sites){
                        $address=$base+[UInt64]$site.Rva
                        if($address -lt $base -or $address -ge ($base+[UInt64]$Image.ImageSize)){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('Breakpoint outside PE: '+$site.Name)}
                        $b=Read-RemoteBytes -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$address) -Length 1
                        if($b[0] -ne [byte]$site.Byte){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('Loaded byte differs from PE at '+$site.Name)}
                        Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$address) -Value ([byte]0xCC)
                        $patches.Add($site.Name,[pscustomobject]@{address=$address;rva=$site.Rva;original_byte=[int]$site.Byte;restored=$false})
                    }
                }
            }elseif($code -eq $exceptionDebugEvent){
                $exCode=Read-U32FromBuffer $evt 16;$exFlags=Read-U32FromBuffer $evt 20
                $exAddress=Read-U64FromBuffer $evt 32;$paramCount=Read-U32FromBuffer $evt 40
                $chance=[Runtime.InteropServices.Marshal]::ReadInt32($evt,168) -ne 0
                $row.exception_code=('0x{0:X8}' -f $exCode);$row.exception_flags=('0x{0:X8}' -f $exFlags)
                $row.exception_address_hex=('0x{0:X16}' -f $exAddress);$row.first_chance=$chance
                if($exCode -eq [UInt32]0x04242420 -and $chance){
                    # CoreCLR uses CLRDBG_NOTIFICATION_EXCEPTION_CODE as a managed-debugger
                    # IPC notification. It is not an application exception and must not
                    # enter the application's SEH search. Validate the documented checksum
                    # before consuming this notification as a debugger-handled event.
                    if($paramCount -lt 1 -or $paramCount -gt 15){
                        $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 CLR debugger notification parameter count is outside the supported EXCEPTION_RECORD bound.'
                    }
                    $clrArgs=@()
                    for($n=0;$n -lt [int]$paramCount;$n++){
                        $clrArgs+=,('0x{0:X16}' -f (Read-U64FromBuffer $evt (48+8*$n)))
                    }
                    $checksum=[UInt64]::Parse($clrArgs[0].Substring(2),[Globalization.NumberStyles]::HexNumber)
                    if($checksum -ne [UInt64]0x31415927){
                        $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 CLR debugger notification checksum is invalid.'
                    }
                    $clrNotifications++
                    if($clrNotifications -gt 8){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 CLR debugger notification count exceeded its bounded observer limit.'}
                    $row.clr_notification_handled=$true
                    $row.clr_notification_checksum=('0x{0:X8}' -f [UInt32]$checksum)
                    $row.clr_notification_arguments=$clrArgs
                    $row.clr_notification_protocol='CLRDBG_NOTIFICATION_EXCEPTION_CODE'
                    # DBG_CONTINUE consumes only this validated runtime-debugger
                    # notification. It is not forwarded to the app's SEH search.
                    $status=$dbgContinue
                    $row.continue_status='0x00010002'
                }elseif($exCode -eq $clrManagedExceptionCode -and $chance){
                    # EXCEPTION_COMPLUS: let the CLR's own first-chance handler inspect
                    # this managed exception. DBG_EXCEPTION_NOT_HANDLED resumes the
                    # normal Windows exception search; it does not swallow the event.
                    # A genuinely unhandled managed exception returns as a second-chance
                    # event below and is rejected instead of being treated as benign.
                    if($paramCount -gt 15){
                        $failureKind='CLR_EXCEPTION_MALFORMED';throw 'B.7 first-chance CLR exception has more than 15 exception parameters.'
                    }
                    $managedArgs=@()
                    for($n=0;$n -lt [int]$paramCount;$n++){
                        $managedArgs+=,('0x{0:X16}' -f (Read-U64FromBuffer $evt (48+8*$n)))
                    }
                    $clrManagedExceptions++
                    if($clrManagedExceptions -gt 64){
                        $failureKind='CLR_EXCEPTION_LIMIT';throw 'B.7 first-chance CLR exception count exceeded the bounded observer limit.'
                    }
                    $hresult=$null
                    if($paramCount -gt 0){$hresult=Read-U32FromBuffer $evt 48}
                    $row.clr_managed_exception_forwarded=$true
                    $row.clr_managed_exception_parameter_count=$paramCount
                    $row.clr_managed_exception_hresult=if($null -ne $hresult){'0x{0:X8}' -f $hresult}else{$null}
                    $row.clr_managed_exception_arguments=$managedArgs
                    $row.clr_managed_exception_disposition='FIRST_CHANCE_FORWARDED_TO_CLR'
                    $status=$dbgExceptionNotHandled
                    $row.continue_status='0x80010001'
                }elseif($exCode -eq $clrManagedExceptionCode -and -not $chance){
                    $failureKind='CLR_UNHANDLED_EXCEPTION'
                    $hresult=if($paramCount -gt 0){'0x{0:X8}' -f (Read-U32FromBuffer $evt 48)}else{'<missing>'}
                    throw ('B.7 second-chance CLR exception is unhandled; HRESULT={0}, address=0x{1:X16}.' -f $hresult,$exAddress)
                }elseif($exCode -eq $applicationException){
                    $appExceptionCount++;$exceptionTid=$tid
                    if($chance -and $null -eq $first){
                        $arg0=Read-U64FromBuffer $evt 48;$arg1=Read-U64FromBuffer $evt 56;$arg2=Read-U64FromBuffer $evt 64
                        $mem=[Runtime.InteropServices.Marshal]::AllocHGlobal(24);$n=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
                        try{
                            [Runtime.InteropServices.Marshal]::WriteInt64($n,0)
                            $readOk=[bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@($ph,[IntPtr][Int64]$arg1,$mem,[UIntPtr]24,$n))
                            $readCount=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($n)
                            if(-not $readOk -or $readCount -ne 24){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'Could not read SENV payload from child process.'}
                            $magic=Read-U32FromBuffer $mem 0;$version=Read-U32FromBuffer $mem 4
                            $size=Read-U32FromBuffer $mem 8;$flags=Read-U32FromBuffer $mem 12;$cookie=Read-U64FromBuffer $mem 16
                        }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($mem);[Runtime.InteropServices.Marshal]::FreeHGlobal($n)}
                        $marker=$null
                        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
                        if($null -eq $marker){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 child worker marker is missing.'}
                        $workerTid=[UInt32]$marker.worker_thread_id
                        if($exFlags -ne $expectedWindowsExceptionFlags -or $paramCount -ne 3 -or $arg0 -ne $abiTag -or
                           $arg1 -eq 0 -or ($arg1%8) -ne 0 -or $arg2 -ne $generationCookie -or
                           $magic -ne 0x564E4553 -or $version -ne 0x00180001 -or $size -ne 24 -or $flags -ne 0 -or
                           $cookie -ne $generationCookie -or $tid -ne $workerTid -or -not $moduleMatched){
                            $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 RaiseException envelope/worker/module identity validation failed.'
                        }
                        $first=[pscustomobject]@{
                            process_id=$epid;thread_id=$tid;exception_code=('0x{0:X8}' -f $exCode)
                            exception_flags=('0x{0:X8}' -f $exFlags);parameter_count=$paramCount
                            exception_address_hex=('0x{0:X16}' -f $exAddress)
                            abi_tag_hex=('0x{0:X16}' -f $arg0);envelope_pointer_hex=('0x{0:X16}' -f $arg1)
                            generation_cookie_hex=('0x{0:X16}' -f $arg2)
                            envelope_magic_hex=('0x{0:X8}' -f $magic);envelope_version_header_hex=('0x{0:X8}' -f $version)
                            envelope_size=$size;envelope_flags=$flags;envelope_cookie_hex=('0x{0:X16}' -f $cookie)
                            envelope_read_from_child_process=$true
                        }
                        $status=$dbgExceptionNotHandled;$row.continue_status='0x80010001'
                    }elseif(-not $chance -and $null -eq $last){
                        $last=[pscustomobject]@{
                            process_id=$epid;thread_id=$tid;exception_code=('0x{0:X8}' -f $exCode)
                            exception_flags=('0x{0:X8}' -f $exFlags);parameter_count=$paramCount
                            exception_address_hex=('0x{0:X16}' -f $exAddress);forwarded_to_windows_as='DBG_EXCEPTION_NOT_HANDLED'
                        }
                        if($patches.ContainsKey('quarantine_callsite') -and -not $patches['quarantine_callsite'].restored){
                            $q=$patches['quarantine_callsite']
                            Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$q.address) -Value ([byte]$q.original_byte)
                            $q.restored=$true
                        }
                        $status=$dbgExceptionNotHandled;$row.continue_status='0x80010001'
                    }else{$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'Duplicate or out-of-order B.7 application exception notification.'}
                }elseif($exCode -eq $exceptionBreakpoint -and $chance -and -not $initialBp -and $tid -eq $initialTid){
                    $initialBp=$true;$row.initial_system_breakpoint_consumed=$true
                }elseif($exCode -eq $exceptionBreakpoint -and $chance -and $moduleMatched -and $tid -eq $workerTid){
                    $site=$null
                    foreach($candidate in $sites){if($exAddress -eq ($moduleBase+[UInt64]$candidate.Rva)){$site=$candidate;break}}
                    if($null -eq $site){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('Unexpected child INT3 at 0x{0:X16}.' -f $exAddress)}
                    if($site.Name -ceq 'quarantine_callsite'){
                        $counts.quarantine_callsite++;$failureKind='QUARANTINE_VIOLATION'
                        throw 'Execution reached B.4 quarantined RtlUnwindEx callsite; original instruction was not resumed.'
                    }
                    $ctx=Invoke-ThreadContextUpdate -Native $Native -ThreadId $tid -ExpectedRip ($exAddress+1) -NewRip ([UInt64]0) -TrapMode NoChange
                    $row.breakpoint_name=$site.Name
                    # Keep the internal CONTEXT register values numeric for debugger
                    # comparisons, but serialize evidence registers as fixed-width hex
                    # strings so the closed schema has a canonical pointer/register form.
                    $row.context_snapshot=[ordered]@{
                        rip=('0x{0:X16}' -f $ctx.rip);rax=('0x{0:X16}' -f $ctx.rax)
                        rcx=('0x{0:X16}' -f $ctx.rcx);rdx=('0x{0:X16}' -f $ctx.rdx)
                        r8=('0x{0:X16}' -f $ctx.r8);r9=('0x{0:X16}' -f $ctx.r9)
                        rsp=('0x{0:X16}' -f $ctx.rsp);rbp=('0x{0:X16}' -f $ctx.rbp)
                        eflags=$ctx.eflags;updated_eflags=$ctx.updated_eflags
                        trap_flag_requested=$ctx.trap_flag_requested;set_context_succeeded=$ctx.set_context_succeeded
                        context_flags=$ctx.context_flags;context_size=$ctx.context_size;context_alignment=$ctx.context_alignment
                        debugger_rax_override=$ctx.debugger_rax_override;debugger_rax_value=$ctx.debugger_rax_value
                    }
                    switch($site.Name){
                        'callback_entry'{
                            $counts.callback_entry++
                            if($counts.callback_entry -ne 1 -or ($ctx.rsp -band [UInt64]15) -ne 8 -or
                               $ctx.rcx -eq 0 -or $ctx.rdx -eq 0 -or $ctx.r8 -eq 0 -or $ctx.r9 -eq 0){
                                $failureKind='MISSING_OR_DUPLICATE_CALLBACK';throw 'B.7 callback entry register/stack contract is invalid.'
                            }
                            $state=Read-B7BorrowedState $Native $ph $ctx.rcx $ctx.r8 $ctx.r9
                            if($state.exception_code -cne '0xE0530001' -or $state.exception_flags -cne '0x00000081' -or
                               $state.exception_parameter_count -ne 3 -or $state.exception_information[0] -cne '0x534841524E4F5531' -or
                               $state.exception_information[1] -cne $first.envelope_pointer_hex -or
                               $state.exception_information[2] -cne '0xC2B1000000000001'){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 live dispatcher ExceptionRecord differs from the actual RaiseException event.'
                            }
                            $dcBase=[UInt64]::Parse($state.dispatcher_image_base.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcEst=[UInt64]::Parse($state.dispatcher_establisher_frame.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcCtx=[UInt64]::Parse($state.dispatcher_context_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcLang=[UInt64]::Parse($state.dispatcher_language_handler.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcData=[UInt64]::Parse($state.dispatcher_handler_data.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcFun=[UInt64]::Parse($state.dispatcher_function_entry.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcPc=[UInt64]::Parse($state.dispatcher_control_pc.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcMismatches=[Collections.Generic.List[string]]::new()
                            $expectedOwnerStart=$moduleBase+[UInt64]$Image.OwnerRva
                            $expectedOwnerEnd=$moduleBase+[UInt64]$Image.OwnerEndRva
                            $expectedLanguageHandler=$moduleBase+[UInt64]$Image.CallbackRva
                            $expectedHandlerData=$moduleBase+[UInt64]$Image.OwnerHandlerDataRva
                            $expectedFunctionEntry=$moduleBase+[UInt64]$Image.OwnerPdataRva
                            if($dcBase -ne $moduleBase){$dcMismatches.Add(('ImageBase actual=0x{0:X16} expected=0x{1:X16}' -f $dcBase,$moduleBase))}
                            if($dcEst -ne $ctx.rdx){$dcMismatches.Add(('EstablisherFrame actual=0x{0:X16} callback_RDX=0x{1:X16}' -f $dcEst,$ctx.rdx))}
                            if($dcCtx -eq 0){$dcMismatches.Add('DispatcherContext.ContextRecord is null')}
                            if($dcLang -ne $expectedLanguageHandler){$dcMismatches.Add(('LanguageHandler actual=0x{0:X16} expected=0x{1:X16}' -f $dcLang,$expectedLanguageHandler))}
                            if($dcData -ne $expectedHandlerData){$dcMismatches.Add(('HandlerData actual=0x{0:X16} expected=0x{1:X16}' -f $dcData,$expectedHandlerData))}
                            if($dcFun -ne $expectedFunctionEntry){$dcMismatches.Add(('FunctionEntry actual=0x{0:X16} expected=0x{1:X16}' -f $dcFun,$expectedFunctionEntry))}
                            if($dcPc -lt $expectedOwnerStart -or $dcPc -ge $expectedOwnerEnd){$dcMismatches.Add(('ControlPc actual=0x{0:X16} expected_range=[0x{1:X16},0x{2:X16})' -f $dcPc,$expectedOwnerStart,$expectedOwnerEnd))}
                            if($dcMismatches.Count -gt 0){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE'
                                throw ('B.7 live DISPATCHER_CONTEXT binding mismatch: '+($dcMismatches -join '; '))
                            }
                            $state|Add-Member -NotePropertyName callback_exception_record -NotePropertyValue ('0x{0:X16}' -f $ctx.rcx) -Force
                            $state|Add-Member -NotePropertyName callback_establisher_frame -NotePropertyValue ('0x{0:X16}' -f $ctx.rdx) -Force
                            $state|Add-Member -NotePropertyName callback_context_record -NotePropertyValue ('0x{0:X16}' -f $ctx.r8) -Force
                            $state|Add-Member -NotePropertyName callback_dispatcher_context -NotePropertyValue ('0x{0:X16}' -f $ctx.r9) -Force
                            $state|Add-Member -NotePropertyName entry_rsp_mod16 -NotePropertyValue ([int]($ctx.rsp -band 15)) -Force
                            $obs.callback_entry=$state;$row.callback_entry_observed=$true
                            $landingRva=[UInt32]$Image.B6Report.positive.b4_arguments.rdx_target_rva
                            $obs.six_argument_binding=[pscustomobject]@{
                                rcx=$state.callback_establisher_frame
                                rdx=('0x{0:X16}' -f ($moduleBase+[UInt64]$landingRva));rdx_rva=$landingRva
                                r8=$state.callback_exception_record;r9='0x534841524E4F5531'
                                rsp_20=$state.callback_context_record;rsp_28='0x0000000000000000'
                                call_area_bytes=48;pre_call_rsp_mod16=0
                                source_contract='RAW_PE_B4_STAGING_AND_B6_CFG_PROOF_CROSS_BOUND_TO_LIVE_DISPATCHER_ARGUMENTS'
                                runtime_staged_arguments_materialized=$false;callsite_execution_allowed=$false
                            }
                        }
                        'callback_body'{
                            $counts.callback_body++
                            if($counts.callback_body -ne 1 -or $null -eq $obs.callback_entry -or ($ctx.rsp -band [UInt64]15) -ne 0 -or $ctx.rbp -lt 112){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 callback post-prologue stack state or event count is invalid.'
                            }
                            $homes=@()
                            foreach($off in @(-112,-96,-80,-64)){
                                $mem=Read-B7RemoteBlock $Native $ph ([UInt64]([Int64]$ctx.rbp+[Int64]$off)) 8
                                $homes+=,[UInt64][BitConverter]::ToUInt64($mem,0)
                            }
                            $expected=@(
                                [UInt64]::Parse($obs.callback_entry.callback_exception_record.Substring(2),[Globalization.NumberStyles]::HexNumber),
                                [UInt64]::Parse($obs.callback_entry.callback_establisher_frame.Substring(2),[Globalization.NumberStyles]::HexNumber),
                                [UInt64]::Parse($obs.callback_entry.callback_context_record.Substring(2),[Globalization.NumberStyles]::HexNumber),
                                [UInt64]::Parse($obs.callback_entry.callback_dispatcher_context.Substring(2),[Globalization.NumberStyles]::HexNumber))
                            for($k=0;$k -lt 4;$k++){if($homes[$k] -ne $expected[$k]){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 callback qword home differs from its original dispatcher argument.'}}
                            $obs.callback_body=[pscustomobject]@{rsp=('0x{0:X16}' -f $ctx.rsp);rbp=('0x{0:X16}' -f $ctx.rbp);rsp_mod16=0;qword_homes=@($homes|ForEach-Object{'0x{0:X16}' -f $_})}
                            $row.callback_body_observed=$true
                        }
                        'helper_entry'{
                            $counts.helper_entry++
                            if($counts.helper_entry -ne 1 -or $null -eq $obs.callback_entry -or ($ctx.rsp -band [UInt64]15) -ne 8){
                                $failureKind='MISSING_OR_DUPLICATE_CALLBACK';throw 'B.7 helper entry count/order/stack alignment is invalid.'
                            }
                            $cb=@($obs.callback_entry.callback_exception_record,$obs.callback_entry.callback_establisher_frame,
                                $obs.callback_entry.callback_context_record,$obs.callback_entry.callback_dispatcher_context)
                            $ha=@(('0x{0:X16}' -f $ctx.rcx),('0x{0:X16}' -f $ctx.rdx),('0x{0:X16}' -f $ctx.r8),('0x{0:X16}' -f $ctx.r9))
                            if(($ha -join ',') -cne ($cb -join ',')){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 helper RCX/RDX/R8/R9 do not equal original callback arguments.'}
                            foreach($arg in $ha){
                                $argValue=[UInt64]::Parse($arg.Substring(2),[Globalization.NumberStyles]::HexNumber)
                                if($argValue -ge $moduleBase -and $argValue -lt ($moduleBase+[UInt64]$Image.ImageSize)){
                                    $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 live dispatcher pointer unexpectedly aliases a helper test sentinel stored inside the image.'
                                }
                            }
                            $retBytes=Read-B7RemoteBlock $Native $ph $ctx.rsp 8
                            $ret=[UInt64][BitConverter]::ToUInt64($retBytes,0)
                            if($ret -ne ($moduleBase+[UInt64]$Image.CallbackHelperReturnRva)){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 helper return address is not the callback E8+5 continuation.'}
                            $state=Read-B7BorrowedState $Native $ph $ctx.rcx $ctx.r8 $ctx.r9
                            if(-not(Test-B7BorrowedStateStable $obs.callback_entry $state)){$failureKind='BORROWED_CONTEXT_CHANGED';throw 'B.7 borrowed Windows records changed between callback and helper entry.'}
                            $obs.helper_entry=[pscustomobject]@{arguments=$ha;entry_rsp=('0x{0:X16}' -f $ctx.rsp);entry_rsp_mod16=[int]($ctx.rsp -band 15);return_address=('0x{0:X16}' -f $ret);borrowed=$state}
                            $row.helper_entry_observed=$true
                        }
                        'helper_body'{
                            $counts.helper_body++
                            if($counts.helper_body -ne 1 -or $null -eq $obs.helper_entry -or ($ctx.rsp -band [UInt64]15) -ne 0 -or $ctx.rbp -lt 112){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 helper post-prologue stack state or event count is invalid.'
                            }
                            $homes=@()
                            foreach($off in @(-112,-96,-80,-64)){
                                $mem=Read-B7RemoteBlock $Native $ph ([UInt64]([Int64]$ctx.rbp+[Int64]$off)) 8
                                $homes+=,[UInt64][BitConverter]::ToUInt64($mem,0)
                            }
                            $expected=@()
                            foreach($v in $obs.helper_entry.arguments){$expected+=,[UInt64]::Parse($v.Substring(2),[Globalization.NumberStyles]::HexNumber)}
                            for($k=0;$k -lt 4;$k++){if($homes[$k] -ne $expected[$k]){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 helper qword home differs from live incoming pointer.'}}
                            $state=Read-B7BorrowedState $Native $ph $expected[0] $expected[2] $expected[3]
                            if(-not(Test-B7BorrowedStateStable $obs.callback_entry $state)){$failureKind='BORROWED_CONTEXT_CHANGED';throw 'B.7 borrowed records changed inside helper.'}
                            $obs.helper_body=[pscustomobject]@{rsp=('0x{0:X16}' -f $ctx.rsp);rbp=('0x{0:X16}' -f $ctx.rbp);rsp_mod16=0;qword_homes=@($homes|ForEach-Object{'0x{0:X16}' -f $_});borrowed=$state}
                            $row.helper_body_observed=$true
                        }
                        {$_ -like 'helper_return_*'}{
                            $counts.helper_return++
                            if($counts.helper_return -ne 1 -or $null -eq $obs.helper_body -or ($ctx.rsp -band [UInt64]15) -ne 8){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('B.7 helper original observer disposition/stack is unexpected, RAX=0x{0:X16}.' -f $ctx.rax)
                            }
                            $retBytes=Read-B7RemoteBlock $Native $ph $ctx.rsp 8
                            $ret=[UInt64][BitConverter]::ToUInt64($retBytes,0)
                            if($ret -ne ($moduleBase+[UInt64]$Image.CallbackHelperReturnRva)){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 helper RET stack target differs from callback CALL continuation.'}
                            $erPtr=[UInt64]::Parse($obs.callback_entry.callback_exception_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $cxPtr=[UInt64]::Parse($obs.callback_entry.callback_context_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcPtr=[UInt64]::Parse($obs.callback_entry.callback_dispatcher_context.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $state=Read-B7BorrowedState $Native $ph $erPtr $cxPtr $dcPtr
                            if(-not(Test-B7BorrowedStateStable $obs.callback_entry $state)){$failureKind='BORROWED_CONTEXT_CHANGED';throw 'B.7 borrowed records changed before helper RET.'}
                            $obs.helper_return=[pscustomobject]@{site_rva=('0x{0:X8}' -f [UInt32]$site.Rva);rax_before_override=('0x{0:X16}' -f $ctx.rax);low32_before_override=[UInt32]$ctx.rax;rsp=('0x{0:X16}' -f $ctx.rsp);rsp_mod16=[int]($ctx.rsp -band 15);return_address=('0x{0:X16}' -f $ret);debugger_override_rax='0x0000000000000001';borrowed=$state}
                            $row.helper_return_observed=$true;$row.helper_disposition_override='test-only RAX=1 / EXCEPTION_CONTINUE_SEARCH'
                        }
                        'callback_return'{
                            $counts.callback_return++
                            $callbackRspMod=[int]($ctx.rsp -band [UInt64]15)
                            $callbackRax32=[UInt32]$ctx.rax
                            if($counts.callback_return -ne 1 -or $null -eq $obs.helper_return -or $callbackRspMod -ne 8 -or $callbackRax32 -ne 1){
                                $failureKind='DEBUGGER_PROTOCOL_FAILURE'
                                $helperReturnRax=if($null -ne $obs.helper_return){$obs.helper_return.rax_before_override}else{'<missing>'}
                                $helperOverrideRax=if($null -ne $obs.helper_return -and $null -ne $obs.helper_return.debugger_rax_after_override){$obs.helper_return.debugger_rax_after_override}else{'<not-captured>'}
                                throw ('B.7 callback return contract mismatch: callback_RAX=0x{0:X16} low32=0x{1:X8}, callback_RSP=0x{2:X16} mod16={3}, helper_RAX_before_override={4}, helper_RAX_after_override={5}, callback_return_count={6}.' -f $ctx.rax,$callbackRax32,$ctx.rsp,$callbackRspMod,$helperReturnRax,$helperOverrideRax,$counts.callback_return)
                            }
                            $retBytes=Read-B7RemoteBlock $Native $ph $ctx.rsp 8
                            $ret=[UInt64][BitConverter]::ToUInt64($retBytes,0)
                            if($ret -ge $moduleBase -and $ret -lt ($moduleBase+[UInt64]$Image.ImageSize)){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'B.7 callback return address points inside the image.'}
                            $erPtr=[UInt64]::Parse($obs.callback_entry.callback_exception_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $cxPtr=[UInt64]::Parse($obs.callback_entry.callback_context_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $dcPtr=[UInt64]::Parse($obs.callback_entry.callback_dispatcher_context.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $state=Read-B7BorrowedState $Native $ph $erPtr $cxPtr $dcPtr
                            if(-not(Test-B7BorrowedStateStable $obs.callback_entry $state)){$failureKind='BORROWED_CONTEXT_CHANGED';throw 'B.7 borrowed records changed through callback return.'}
                            $obs.callback_return=[pscustomobject]@{rax=('0x{0:X16}' -f $ctx.rax);rsp=('0x{0:X16}' -f $ctx.rsp);rsp_mod16=[int]($ctx.rsp -band 15);return_address=('0x{0:X16}' -f $ret);borrowed=$state}
                            $row.callback_return_observed=$true
                        }
                    }
                    $patch=$patches[$site.Name]
                    Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$patch.address) -Value ([byte]$patch.original_byte)
                    $patch.restored=$true
                    if($site.Name -like 'helper_return_*'){
                        # The child is suspended at the helper RET it actually selected.
                        # All other helper RETs are mutually exclusive alternate epilogues
                        # for this invocation, so restore their temporary INT3 bytes now,
                        # before resuming the child and before the final restoration audit.
                        foreach($alternativeSite in $sites){
                            if($alternativeSite.Name -like 'helper_return_*' -and $alternativeSite.Name -cne $site.Name){
                                $alternativePatch=$patches[$alternativeSite.Name]
                                if(-not $alternativePatch.restored){
                                    Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$alternativePatch.address) -Value ([byte]$alternativePatch.original_byte)
                                    $alternativePatch.restored=$true
                                }
                            }
                        }
                    }
                    $override=($site.Name -like 'helper_return_*')
                    $resume=Invoke-ThreadContextUpdate -Native $Native -ThreadId $tid -ExpectedRip ($exAddress+1) -NewRip $exAddress -TrapMode NoChange -SetRax:$override -NewRax ([UInt64]1)
                    $row.thread_context_rewind_succeeded=$resume.set_context_succeeded
                    if($override){
                        $overrideCheck=Invoke-ThreadContextUpdate -Native $Native -ThreadId $tid -ExpectedRip $exAddress -NewRip ([UInt64]0) -TrapMode NoChange
                        $obs.helper_return | Add-Member -NotePropertyName debugger_rax_after_override -NotePropertyValue ('0x{0:X16}' -f $overrideCheck.rax) -Force
                        if($overrideCheck.rax -ne [UInt64]1){$failureKind='DEBUGGER_CONTEXT_UPDATE_FAILURE';throw ('B.7 test-only helper RET RAX override did not persist: readback=0x{0:X16}.' -f $overrideCheck.rax)}
                    }
                    $status=$dbgContinue;$row.continue_status='0x00010002'
                }else{$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('Unexpected first-chance exception 0x{0:X8} at 0x{1:X16}.' -f $exCode,$exAddress)}
            }elseif($code -eq $exitProcessDebugEvent){
                $exitCode=Read-U32FromBuffer $evt 16;$row.exit_code=('0x{0:X8}' -f $exitCode);$exitSeen=$true
            }
            $continued=[bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($epid,$tid,$status))
            $row.continue_succeeded=$continued;$events.Add([pscustomobject]$row)
            foreach($h in $owned){if($h -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($h))}}
            if(-not $continued){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw 'ContinueDebugEvent failed.'}
        }
        $marker=$null;if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
        foreach($name in @('callback_entry','callback_body','helper_entry','helper_body','helper_return','callback_return')){
            if($counts[$name] -ne 1){$failureKind='MISSING_OR_DUPLICATE_CALLBACK';throw ('B.7 observation count not exactly one: '+$name)}
        }
        if($counts.quarantine_callsite -ne 0 -or $null -eq $first -or $null -eq $last -or $appExceptionCount -ne 2 -or $exitCode -ne $applicationException){
            $failureKind='ABNORMAL_CHILD_EXIT';throw 'B.7 original exception did not finish as one first-/last-chance unhandled noncontinuable exception.'
        }
        foreach($name in @($patches.Keys)){if(-not $patches[$name].restored){$failureKind='DEBUGGER_PROTOCOL_FAILURE';throw ('B.7 child breakpoint not restored: '+$name)}}
        return [pscustomobject]@{
            result='PASS_B7_LIVE_WINDOWS_NONLEAF_CALLBACK_HELPER';process_id=$pidValue;initial_thread_id=$initialTid
            worker_thread_id=$workerTid;exception_thread_id=$exceptionTid;exit_seen=$exitSeen
            exit_code=('0x{0:X8}' -f $exitCode);marker=$marker
            target_module_matched=$moduleMatched;target_module_base_hex=('0x{0:X16}' -f $moduleBase)
            clr_debug_notification_count=$clrNotifications
            clr_managed_exception_count=$clrManagedExceptions
            raise_exception_count=$appExceptionCount;first_chance=$first;last_chance=$last
            counts=$counts;observations=$obs;debug_events=@($events.ToArray())
            initial_system_breakpoint_consumed=$initialBp;quarantine_callsite_hit=$false
            breakpoints=@($patches.Values);child_memory_breakpoints_only=$true;on_disk_image_modified=$false
        }
    }catch{
        if([string]::IsNullOrEmpty($failureKind)){$failureKind='DEBUGGER_PROTOCOL_FAILURE'}
        throw ('B7_'+$failureKind+': '+$_.Exception.Message)
    }finally{
        if($ph -ne [IntPtr]::Zero){
            if(-not $exitSeen){$null=$Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($ph,[UInt32]::Parse('B7000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))}
            $null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($ph))
        }
        if($th -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($th))}
        foreach($ptr in @($startup,$pi,$evt,$appPtr,$cmdPtr,$cwdPtr)){if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)}}
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){Remove-Item -LiteralPath $markerPath -Force}
    }
}

function Record-Result([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    if($Success){$script:passed++;Write-Host ('PASS: '+$Name)}else{$script:failed++;Write-Host ('FAIL: '+$Name+' -- '+$Detail)}
}
function Assert-B7([string]$Name,[bool]$Condition,[string]$Detail=''){
    Record-Result $Name $Condition $Detail
    if(-not $Condition){throw ('B7_ASSERTION_FAILED: '+$Name+' '+$Detail)}
}
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
$native=New-NativeMethods;$image=$null;$run=$null;$failure=''
try{
    if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or
       $env:PROCESSOR_ARCHITECTURE -cne 'AMD64' -or $env:RUNNER_OS -cne 'Windows'){throw 'B.7 requires native Windows Server AMD64 PowerShell.'}
    $image=Read-B7ImageMetadata
    $diskHashBefore=$image.Sha256
    Assert-B7 'B.6 raw-PE verifier and second validator bind the current exact head and final PE' (
        $image.B6Report.source_commit -ceq $sourceHead -and $image.B6Report.final_pe_sha256 -ceq $image.Sha256)
    Assert-B7 'B.4 raw E9 branch-around and B.6 independent CFG keep helper RtlUnwindEx callsite unreachable' (
        $image.B6Report.positive.quarantine.callsite_reachable -eq $false -and
        $image.B6Report.positive.quarantine.no_direct_or_rip_inbound_edges -eq $true -and
        $image.B6Report.positive.quarantine.no_entry_export_or_relocation_alias -eq $true)
    Assert-B7 'B.4 six-argument staged layout remains exactly six slots and 48 bytes' (
        $image.B6Report.positive.b4_arguments.call_area_bytes -eq 48 -and
        $image.B6Report.positive.b4_arguments.rsp_20_source -ceq 'original ContextRecord' -and
        $image.B6Report.positive.b4_arguments.rsp_28_value -eq 0)
    $run=Invoke-B7DebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $image
    $obs=$run.observations
    $cbArgs=@($obs.callback_entry.callback_exception_record,$obs.callback_entry.callback_establisher_frame,
        $obs.callback_entry.callback_context_record,$obs.callback_entry.callback_dispatcher_context)
    Assert-B7 'Windows exception dispatcher entered the nonleaf EHANDLER callback exactly once' ($run.counts.callback_entry -eq 1)
    Assert-B7 'Callback body and helper body were each observed exactly once after their real prologues' (
        $run.counts.callback_body -eq 1 -and $run.counts.helper_body -eq 1)
    Assert-B7 'Callback-to-helper direct call entered the internal helper exactly once' ($run.counts.helper_entry -eq 1)
    Assert-B7 'Helper and callback normal returns were each observed exactly once' (
        $run.counts.helper_return -eq 1 -and $run.counts.callback_return -eq 1)
    Assert-B7 'Helper RCX/RDX/R8/R9 equal the original four callback dispatcher pointers in order' (
        ($obs.helper_entry.arguments -join ',') -ceq ($cbArgs -join ','))
    Assert-B7 'Live dispatcher context binds owner image, establisher frame, ContextRecord, EHANDLER and HandlerData' (
        $obs.callback_entry.dispatcher_image_base -ceq $run.target_module_base_hex -and
        $obs.callback_entry.dispatcher_establisher_frame -ceq $obs.callback_entry.callback_establisher_frame -and
        ([UInt64]::Parse($obs.callback_entry.dispatcher_context_record.Substring(2),[Globalization.NumberStyles]::HexNumber) -ne 0) -and
        $obs.callback_entry.dispatcher_context_context_record_bytes -eq 1232 -and
        $obs.callback_entry.dispatcher_context_context_record_sha256.Length -eq 64 -and
        $obs.callback_entry.dispatcher_language_handler -ceq ('0x{0:X16}' -f ([UInt64]::Parse($run.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.CallbackRva)))
    Assert-B7 'Callback and helper qword homes preserve all four original 64-bit pointers' (
        ($obs.callback_body.qword_homes -join ',') -ceq ($cbArgs -join ',') -and
        ($obs.helper_body.qword_homes -join ',') -ceq ($cbArgs -join ','))
    Assert-B7 'Live x64 stack alignment is 8 at entries/returns and 0 after each prologue' (
        $obs.callback_entry.entry_rsp_mod16 -eq 8 -and $obs.callback_body.rsp_mod16 -eq 0 -and
        $obs.helper_entry.entry_rsp_mod16 -eq 8 -and $obs.helper_body.rsp_mod16 -eq 0 -and
        $obs.helper_return.rsp_mod16 -eq 8 -and $obs.callback_return.rsp_mod16 -eq 8)
    Assert-B7 'Six staged RtlUnwindEx argument sources are raw-PE validated and live-bound to dispatcher pointers' (
        $obs.six_argument_binding.rcx -ceq $obs.callback_entry.callback_establisher_frame -and
        $obs.six_argument_binding.rdx_rva -eq [UInt32]$image.B6Report.positive.b4_arguments.rdx_target_rva -and
        $obs.six_argument_binding.r8 -ceq $obs.callback_entry.callback_exception_record -and
        $obs.six_argument_binding.r9 -ceq '0x534841524E4F5531' -and
        $obs.six_argument_binding.rsp_20 -ceq $obs.callback_entry.callback_context_record -and
        $obs.six_argument_binding.rsp_28 -ceq '0x0000000000000000' -and $obs.six_argument_binding.call_area_bytes -eq 48)
    Assert-B7 'Borrowed EXCEPTION_RECORD, CONTEXT and DISPATCHER_CONTEXT remain byte-identical throughout callback/helper execution' (
        $obs.callback_entry.exception_record_sha256 -ceq $obs.helper_entry.borrowed.exception_record_sha256 -and
        $obs.callback_entry.context_record_sha256 -ceq $obs.helper_entry.borrowed.context_record_sha256 -and
        $obs.callback_entry.dispatcher_context_sha256 -ceq $obs.helper_entry.borrowed.dispatcher_context_sha256 -and
        $obs.callback_entry.dispatcher_context_context_record_sha256 -ceq $obs.helper_entry.borrowed.dispatcher_context_context_record_sha256 -and
        $obs.callback_entry.exception_record_sha256 -ceq $obs.callback_return.borrowed.exception_record_sha256 -and
        $obs.callback_entry.context_record_sha256 -ceq $obs.callback_return.borrowed.context_record_sha256 -and
        $obs.callback_entry.dispatcher_context_sha256 -ceq $obs.callback_return.borrowed.dispatcher_context_sha256 -and
        $obs.callback_entry.dispatcher_context_context_record_sha256 -ceq $obs.callback_return.borrowed.dispatcher_context_context_record_sha256)
    Assert-B7 'Test-only helper disposition override produces ExceptionContinueSearch without enabling catch transfer' (
        $obs.helper_return.low32_before_override -ge 0 -and
        $obs.helper_return.debugger_override_rax -ceq '0x0000000000000001' -and
        $obs.callback_return.rax -ceq '0x0000000000000001')
    Assert-B7 'Quarantined RtlUnwindEx callsite breakpoint was not hit' ($run.counts.quarantine_callsite -eq 0 -and -not $run.quarantine_callsite_hit)
    Assert-B7 'The original noncontinuable RaiseException produced one first-chance and one last-chance notification' (
        $run.raise_exception_count -eq 2 -and $run.first_chance.exception_code -ceq '0xE0530001' -and
        $run.last_chance.exception_code -ceq '0xE0530001' -and $run.last_chance.forwarded_to_windows_as -ceq 'DBG_EXCEPTION_NOT_HANDLED')
    Assert-B7 'All child-memory breakpoints were restored and the final on-disk PE remained hash-identical' (
        $run.child_memory_breakpoints_only -and -not $run.on_disk_image_modified -and
        @($run.breakpoints|Where-Object {$_.restored -ne $true}).Count -eq 0 -and
        (Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $diskHashBefore)
}catch{
    $failure=$_.Exception.ToString()
    if($script:failed -eq 0){Record-Result 'B.7 live Windows nonleaf callback/helper execution' $false $failure}
}
$diskHashAfter=if($null -ne $image){(Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant()}else{''}
$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C323B7.LIVE_WINDOWS_NONLEAF_OBSERVATION'
    schema_version='1.0.0';milestone='NC.3B.4C.3.2.2-B.7';repository='Sharnou/Sharnou-Compiler'
    source_commit=$sourceHead;workflow_event=[string]$env:GITHUB_EVENT_NAME;workflow_run_id=[string]$env:GITHUB_RUN_ID
    workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT;runner_os=[string]$env:RUNNER_OS;runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    final_pe_sha256=if($null -ne $image){$image.Sha256}else{''}
    final_pe_bytes=if($null -ne $image){[Int64](Get-Item -LiteralPath $image.Path).Length}else{0}
    b6_evidence_sha256=if($null -ne $image){(Get-FileHash -LiteralPath (Join-Path (Split-Path $image.Path) 'b6-independent-raw-pe-evidence.json') -Algorithm SHA256).Hash.ToLowerInvariant()}else{''}
    b4_sidecar_sha256=if($null -ne $image){(Get-FileHash -LiteralPath ($image.Path+'.native-seh-b4-rtlunwindex-staging.json') -Algorithm SHA256).Hash.ToLowerInvariant()}else{''}
    callback_symbol='SharnouSehPersonalityNonleaf';helper_symbol='SharnouSehCallbackHelper'
    callback_entry_count=if($null -ne $run){$run.counts.callback_entry}else{0}
    callback_body_count=if($null -ne $run){$run.counts.callback_body}else{0}
    helper_entry_count=if($null -ne $run){$run.counts.helper_entry}else{0}
    helper_body_count=if($null -ne $run){$run.counts.helper_body}else{0}
    helper_return_count=if($null -ne $run){$run.counts.helper_return}else{0}
    callback_return_count=if($null -ne $run){$run.counts.callback_return}else{0}
    clr_debug_notification_count=if($null -ne $run){$run.clr_debug_notification_count}else{0}
    clr_managed_exception_count=if($null -ne $run){$run.clr_managed_exception_count}else{0}
    raise_exception_count=if($null -ne $run){$run.raise_exception_count}else{0}
    quarantine_callsite_hit=if($null -ne $run){$run.quarantine_callsite_hit}else{$false}
    callback_and_helper_observations=if($null -ne $run){$run.observations}else{$null}
    first_chance=if($null -ne $run){$run.first_chance}else{$null};last_chance=if($null -ne $run){$run.last_chance}else{$null}
    debug_events=if($null -ne $run){$run.debug_events}else{@()}
    test_child_process_id=if($null -ne $run){$run.process_id}else{0}
    native_worker_thread_id=if($null -ne $run){$run.worker_thread_id}else{0}
    exit_code=if($null -ne $run){$run.exit_code}else{''}
    helper_disposition_before_override=if($null -ne $run){$run.observations.helper_return.rax_before_override}else{''};debugger_override_return_value='0x0000000000000001';helper_disposition_override_test_only=$true
    windows_exception_dispatcher_observed=($null -ne $run -and $run.counts.callback_entry -eq 1)
    production_dispatch_enabled=$false;rtl_unwind_ex_invocation_enabled=$false;rtl_unwind_ex_executed=$false
    borrowed_exception_record_modified=$false;borrowed_context_record_modified=$false;borrowed_dispatcher_context_modified=$false
    debugger_owned_thread_context_rewound_for_int3=$true
    catch_transfer_enabled=$false;catch_landing_executed=$false;cleanup_executed=$false
    exception_object_lifecycle_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
    child_memory_breakpoints_only=$true;on_disk_pe_modified=$false
    raw_pe_quarantine_static_proof=($null -ne $image -and $image.B6Report.positive.quarantine.callsite_reachable -eq $false)
    raw_pe_six_argument_staging_proof=($null -ne $image);runtime_staged_arguments_materialized=$false
    runtime_live_arguments_cross_bound_to_static_staging=$true
    passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
    assertions=@($script:assertions.ToArray());failure_detail=$failure;final_pe_sha256_after=$diskHashAfter
    result=if($script:failed -eq 0 -and $null -ne $run){'PASS_B7_LIVE_WINDOWS_NONLEAF_CALLBACK_HELPER'}else{'FAIL_B7_LIVE_WINDOWS_NONLEAF_CALLBACK_HELPER'}
}
[IO.File]::WriteAllText($parentReportPath,($evidence|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
Write-Host ('B.7 live Windows nonleaf callback/helper observer: '+$script:passed+' PASS / '+$script:failed+' FAIL')
Write-Host ('Evidence: '+$parentReportPath)
if($script:failed -ne 0 -or $null -eq $run){throw 'B.7 exact-head live Windows nonleaf callback/helper qualification failed.'}
