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
        dispatcher_context_record=('0x{0:X16}' -f [BitConverter]::ToUInt64($dc,40))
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
        'dispatcher_language_handler','dispatcher_handler_data','dispatcher_history_table','dispatcher_scope_index')){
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
    $functions=@($ledger.functions)
    $cb=@($functions|Where-Object {$_.symbol -ceq 'SharnouSehPersonalityNonleaf'})
    $hf=@($functions|Where-Object {$_.symbol -ceq 'SharnouSehCallbackHelper'})
    $ow=@($functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($cb.Count -ne 1 -or $hf.Count -ne 1 -or $ow.Count -ne 1){throw 'B.7 compiler ownership ledger callback/helper/owner rows are not unique.'}
    $cb=$cb[0];$hf=$hf[0];$ow=$ow[0]
    $callbackRva=[UInt32]([UInt64]$text.rva+[UInt64]$cb.code_start_offset)
    $helperRva=[UInt32]([UInt64]$text.rva+[UInt64]$hf.code_start_offset)
    $callbackEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$cb.code_end_offset)
    $helperEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$hf.code_end_offset)
    if($callbackRva -ne [UInt32]$b6.positive.functions.SharnouSehPersonalityNonleaf.begin_rva -or
       $helperRva -ne [UInt32]$b6.positive.functions.SharnouSehCallbackHelper.begin_rva -or
       $callbackEndRva -ne [UInt32]$b6.positive.functions.SharnouSehPersonalityNonleaf.end_rva -or
       $helperEndRva -ne [UInt32]$b6.positive.functions.SharnouSehCallbackHelper.end_rva){
        throw 'B.7 raw compiler-owned callback/helper ranges disagree with B.6 raw-PE reconstruction.'
    }
    $callbackBody=[UInt32]([UInt64]$text.rva+[UInt64]$cb.prologue_end_offset)
    $helperBody=[UInt32]([UInt64]$text.rva+[UInt64]$hf.prologue_end_offset)
    $callbackRet=[UInt32]([UInt64]$text.rva+[UInt64]$cb.normal_epilogue_end_offset-1)
    $helperRet=[UInt32]([UInt64]$text.rva+[UInt64]$hf.normal_epilogue_end_offset-1)
    $callbackCall=[UInt32]$b6.positive.callback_helper_call_rva;$callHelperOff=Convert-RvaToOffset $callbackCall 5 $sections $bytes.Length
    if($bytes[$callHelperOff] -ne 0xE8){throw 'B.7 callback to helper edge is not a direct rel32 E8 call.'}
    $callHelperDisp=[BitConverter]::ToInt32($bytes,$callHelperOff+1)
    if([Int64]$callbackCall+5+[Int64]$callHelperDisp -ne [Int64]$helperRva){throw 'B.7 callback E8 rel32 does not target helper RVA.'}
    $callbackEntryOff=Convert-RvaToOffset $callbackRva 1 $sections $bytes.Length
    $callbackBodyOff=Convert-RvaToOffset $callbackBody 1 $sections $bytes.Length
    $callbackRetOff=Convert-RvaToOffset $callbackRet 1 $sections $bytes.Length
    $helperEntryOff=Convert-RvaToOffset $helperRva 1 $sections $bytes.Length
    $helperBodyOff=Convert-RvaToOffset $helperBody 1 $sections $bytes.Length
    $helperRetOff=Convert-RvaToOffset $helperRet 1 $sections $bytes.Length
    if($bytes[$callbackEntryOff] -ne 0x55 -or $bytes[$helperEntryOff] -ne 0x55 -or
       $bytes[$callbackRetOff] -ne 0xC3 -or $bytes[$helperRetOff] -ne 0xC3){
        throw 'B.7 code-entry/return breakpoint bytes disagree with exact PE function bytes.'
    }
    $ownerLink=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($ownerLink.Count -ne 1){throw 'B.7 owner runtime-function link record is not unique.'}
    $ownerLink=$ownerLink[0]
    $pdataRva=Read-U32 $bytes ($optional+136);$pdataSize=Read-U32 $bytes ($optional+140)
    if($pdataRva -ne $pdata.rva -or $pdataSize -lt 12 -or ($pdataSize%12) -ne 0){throw 'B.7 exception directory is not a bounded .pdata table.'}
    $pdataOff=Convert-RvaToOffset $pdataRva $pdataSize $sections $bytes.Length
    $ownerPdataRva=[UInt32]0;$ownerRows=0;$cbRows=0;$helperRows=0
    for($i=0;$i -lt [int]($pdataSize/12);$i++){
        $o=$pdataOff+12*$i;$begin=Read-U32 $bytes $o;$end=Read-U32 $bytes ($o+4)
        if($begin -eq [UInt32]$ownerLink.begin_rva -and $end -eq [UInt32]$ownerLink.end_rva){$ownerPdataRva=[UInt32]($pdataRva+12*$i);$ownerRows++}
        if($begin -eq $callbackRva -and $end -eq $callbackEndRva){$cbRows++}
        if($begin -eq $helperRva -and $end -eq $helperEndRva){$helperRows++}
    }
    if($ownerRows -ne 1 -or $cbRows -ne 1 -or $helperRows -ne 1){throw 'B.7 .pdata lacks unique owner/callback/helper runtime-function entries.'}
    $ownerUnwindRva=[UInt32]$ownerLink.unwind_rva;$ownerUnwindOff=Convert-RvaToOffset $ownerUnwindRva 4 $sections $bytes.Length
    $flags=[int]($bytes[$ownerUnwindOff] -shr 3);$codeCount=[int]$bytes[$ownerUnwindOff+2]
    $handlerOffset=4+2*($codeCount+($codeCount%2))
    $ownerHandler=[UInt32](Read-U32 $bytes ($ownerUnwindOff+$handlerOffset))
    $handlerDataRva=[UInt32]([UInt64]$ownerUnwindRva+[UInt64]$handlerOffset+4)
    if($flags -ne 1 -or $ownerHandler -ne $callbackRva -or $ownerLink.handler_symbol -cne 'SharnouSehPersonalityNonleaf'){
        throw 'B.7 owner .xdata EHANDLER does not point to the exact callback and HandlerData.'
    }
    $b4Args=$b6.positive.b4_arguments
    if($b4Args.rcx_source -cne 'original EstablisherFrame' -or $b4Args.r8_source -cne 'original ExceptionRecord' -or
       $b4Args.r9_sentinel -cne '0x534841524E4F5531' -or $b4Args.rsp_20_source -cne 'original ContextRecord' -or
       $b4Args.rsp_28_value -ne 0 -or $b4Args.call_area_bytes -ne 48 -or
       [UInt32]$b4Args.rdx_target_rva -ne [UInt32]$b4.argument_sources[1].target_rva){
        throw 'B.7 inherited six-argument B.4 staged contract is stale or incomplete.'
    }
    return [pscustomobject]@{
        Path=$dll;Sha256=$sha;Bytes=$bytes;Sections=$sections;ImageSize=[UInt32]$imageSize
        RaiseIatRva=$raiseIat;RtlUnwindExIatRva=$rtlIat
        CallbackRva=$callbackRva;CallbackEndRva=$callbackEndRva;CallbackBodyRva=$callbackBody;CallbackRetRva=$callbackRet
        HelperRva=$helperRva;HelperEndRva=$helperEndRva;HelperBodyRva=$helperBody;HelperRetRva=$helperRet
        CallbackHelperCallRva=$callbackCall;CallbackHelperReturnRva=[UInt32]($callbackCall+5)
        QuarantineBranchRva=$branchRva;QuarantineCallsiteRva=$callRva;QuarantineResumeRva=$resumeRva
        OwnerRva=[UInt32]([UInt64]$text.rva+[UInt64]$ow.code_start_offset)
        OwnerEndRva=[UInt32]([UInt64]$text.rva+[UInt64]$ow.code_end_offset)
        OwnerPdataRva=$ownerPdataRva;OwnerHandlerDataRva=$handlerDataRva
        B6Report=$b6;B4Sidecar=$b4
        CallbackEntryByte=[byte]$bytes[$callbackEntryOff];CallbackBodyByte=[byte]$bytes[$callbackBodyOff];CallbackRetByte=[byte]$bytes[$callbackRetOff]
        HelperEntryByte=[byte]$bytes[$helperEntryOff];HelperBodyByte=[byte]$bytes[$helperBodyOff];HelperRetByte=[byte]$bytes[$helperRetOff]
    }
}
