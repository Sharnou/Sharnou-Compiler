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
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C2C'
$parentReportPath = Join-Path $buildRoot 'c2c-windows-handler-entry-evidence.json'
$sourceHead = (git -C $repoRoot rev-parse HEAD).Trim()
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
        [UInt64]$NewRip,[ValidateSet('EnableTrap','DisableTrap','NoChange')][string]$TrapMode
    )
    $thread=[IntPtr]::Zero;$raw=[IntPtr]::Zero
    try{
        $thread=[IntPtr]$Native.GetMethod('OpenThread').Invoke($null,[object[]]@(
            [UInt32]0x18,$false,$ThreadId))
        if($thread -eq [IntPtr]::Zero){throw 'OpenThread(THREAD_GET_CONTEXT|THREAD_SET_CONTEXT) failed for the debug-event thread.'}
        $raw=[Runtime.InteropServices.Marshal]::AllocHGlobal(1248)
        $misalignment=[int]($raw.ToInt64() -band 15)
        $context=if($misalignment -eq 0){$raw}else{[IntPtr]::Add($raw,16-$misalignment)}
        for($i=0;$i -lt 1232;$i++){[Runtime.InteropServices.Marshal]::WriteByte($context,$i,0)}
        # Windows SDK x64 CONTEXT offsets: ContextFlags 48, EFlags 68, RAX 120, RIP 248; size 1232; alignment 16.
        [Runtime.InteropServices.Marshal]::WriteInt32($context,48,0x00100003)
        $ok=[bool]$Native.GetMethod('GetThreadContext').Invoke($null,[object[]]@($thread,$context))
        if(-not $ok){throw 'GetThreadContext failed for the debugger-suspended child thread.'}
        # RIP/RAX are unsigned 64-bit architectural register bit patterns. Read
        # their bytes as UInt64 so a valid sign-extended -1 register value is preserved.
        $rip=Read-U64FromBuffer $context 248
        $rax=Read-U64FromBuffer $context 120
        $rsp=Read-U64FromBuffer $context 152
        $eflags=Read-U32FromBuffer $context 68
        if($ExpectedRip -ne 0 -and $rip -ne $ExpectedRip){
            throw ('x64 CONTEXT RIP mismatch: received 0x{0:X16}; expected 0x{1:X16}.' -f $rip,$ExpectedRip)
        }
        $updatedEflags=[UInt32]$eflags
        # Zero is a safe no-write sentinel: user-mode RIP can never be null.
        if($NewRip -ne [UInt64]0){[Runtime.InteropServices.Marshal]::WriteInt64($context,248,[Int64]$NewRip)}
        if($TrapMode -eq 'EnableTrap'){
            $updatedEflags=[UInt32]($eflags -bor [UInt32]0x100)
            [Runtime.InteropServices.Marshal]::WriteInt32($context,68,[int]$updatedEflags)
        }
        elseif($TrapMode -eq 'DisableTrap'){
            $tfClearMask=[UInt32]::Parse('FFFFFEFF',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
            $updatedEflags=[UInt32]($eflags -band $tfClearMask)
            [Runtime.InteropServices.Marshal]::WriteInt32($context,68,[int]$updatedEflags)
        }
        $setSucceeded=$false
        if($TrapMode -ne 'NoChange' -or $NewRip -ne [UInt64]0){
            $setSucceeded=[bool]$Native.GetMethod('SetThreadContext').Invoke($null,[object[]]@($thread,$context))
            if(-not $setSucceeded){throw 'SetThreadContext failed while resuming the verified C2C personality entry.'}
        }
        return [pscustomobject]@{
            rip=$rip;rax=$rax;rsp=$rsp;eflags=$eflags;updated_eflags=$updatedEflags
            trap_flag_requested=($TrapMode -eq 'EnableTrap')
            set_context_succeeded=$setSucceeded
            context_flags='0x00100003';context_size=1232;context_alignment=16
        }
    }
    finally{
        if($thread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($raw)}
    }
}

function Read-C2CImageMetadata {
    param([string]$DllPath,[string]$ExpectedRole)
    $sidecarSuffixes=[string[]]@(
        '.native-seh-personality.json',
        '.native-seh-raiseexception-callsite.json',
        '.nc3b3a.json',
        '.unwindinfo.json',
        '.unwind-linkmap.json',
        '.unwindinfo.bin'
    )
    foreach($suffix in $sidecarSuffixes){
        $sidecar=[string]($DllPath+$suffix)
        if(-not [IO.File]::Exists($sidecar)){
            throw "C2C $ExpectedRole image is missing required sidecar '$sidecar'."
        }
    }
    $native=Get-Content -LiteralPath ($DllPath+'.native-seh-personality.json') -Raw|ConvertFrom-Json
    $callsite=Get-Content -LiteralPath ($DllPath+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $ledger=Get-Content -LiteralPath ($DllPath+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $unwind=Get-Content -LiteralPath ($DllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($DllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    foreach($item in @($native,$callsite,$ledger,$unwind,$link)){
        if($item.source_commit -cne $sourceHead){throw "C2C $ExpectedRole sidecar is not bound to exact candidate source head."}
    }
    $bytes=[IO.File]::ReadAllBytes($DllPath)
    $sha=(Get-FileHash -LiteralPath $DllPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if($callsite.final_pe_sha256 -cne $sha){throw "C2C $ExpectedRole callsite manifest PE hash mismatch."}
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw "C2C $ExpectedRole output is not an MZ image."}
    $pe=[int](Read-U32 $bytes 0x3C)
    if($pe -lt 0x40 -or ($pe+24) -gt $bytes.Length -or $bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45){throw "C2C $ExpectedRole PE header is invalid."}
    if((Read-U16 $bytes ($pe+4)) -ne 0x8664){throw "C2C $ExpectedRole PE machine is not AMD64."}
    $optional=$pe+24
    $optionalSize=[int](Read-U16 $bytes ($pe+20))
    if($optionalSize -lt 0xF0 -or ([UInt64]$optional+[UInt64]$optionalSize) -gt [UInt64]$bytes.Length -or
       (Read-U16 $bytes $optional) -ne 0x20B){throw "C2C $ExpectedRole image is not a complete PE32+ optional header."}
    $imageSize=Read-U32 $bytes ($optional+56)
    if($imageSize -eq 0){throw "C2C $ExpectedRole SizeOfImage is zero."}
    $sectionCount=[int](Read-U16 $bytes ($pe+6))
    if($sectionCount -lt 1 -or $sectionCount -gt 96){throw "C2C $ExpectedRole section count is outside the bounded PE range."}
    $sectionTable=$optional+$optionalSize
    if([UInt64]$sectionTable+([UInt64]$sectionCount*40) -gt [UInt64]$bytes.Length){throw "C2C $ExpectedRole PE section table exceeds file."}
    $sections=@()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$sectionTable+($i*40)
        $sections+=,[pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            virtual_size=(Read-U32 $bytes ($h+8));rva=(Read-U32 $bytes ($h+12))
            raw_size=(Read-U32 $bytes ($h+16));raw_pointer=(Read-U32 $bytes ($h+20))
            characteristics=(Read-U32 $bytes ($h+36))
        }
    }
    foreach($section in $sections){
        if($section.virtual_size -eq 0 -or ([UInt64]$section.rva+[UInt64]$section.virtual_size) -gt [UInt64]$imageSize){
            throw "C2C $ExpectedRole section $($section.name) exceeds SizeOfImage or has zero virtual size."
        }
        if(([UInt64]$section.raw_pointer+[UInt64]$section.raw_size) -gt [UInt64]$bytes.Length){
            throw "C2C $ExpectedRole section $($section.name) raw range exceeds the file."
        }
    }
    foreach($name in @('.text','.idata','.pdata','.xdata')){
        if(@($sections|Where-Object {$_.name -ceq $name}).Count -ne 1){throw "C2C $ExpectedRole image must have exactly one $name section."}
    }
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
    if(($text.characteristics -band 0x20000000) -eq 0 -or ($text.characteristics -band 0x40000000) -eq 0 -or
       ($text.characteristics -band 0x80000000) -ne 0){throw "C2C $ExpectedRole .text must be readable/executable and non-writable."}
    if(($pdata.characteristics -band 0x40000000) -eq 0 -or ($pdata.characteristics -band 0xA0000000) -ne 0){throw "C2C $ExpectedRole .pdata must be read-only and non-executable."}
    if(($xdata.characteristics -band 0x40000000) -eq 0 -or ($xdata.characteristics -band 0xA0000000) -ne 0){throw "C2C $ExpectedRole .xdata must be read-only and non-executable."}
    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    $expectedIdataFlags=[UInt32]::Parse('C0000040',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
    if($importRva -ne $idata.rva -or $importSize -ne 40 -or $iatRva -ne ([UInt64]$idata.rva+0x80) -or $iatSize -ne 16 -or
        $idata.virtual_size -ne 0x200 -or $idata.raw_size -ne 0x200 -or $idata.characteristics -ne $expectedIdataFlags){
        throw "C2C $ExpectedRole PE does not have the exact single-import C2B profile."
    }
    $importOffset=Convert-RvaToOffset $importRva 40 $sections $bytes.Length
    $lookupRva=Read-U32 $bytes $importOffset;$nameRva=Read-U32 $bytes ($importOffset+12);$firstThunk=Read-U32 $bytes ($importOffset+16)
    if($lookupRva -ne ([UInt64]$idata.rva+0xA0) -or $nameRva -ne ([UInt64]$idata.rva+0x40) -or $firstThunk -ne $iatRva -or
        (Read-U32 $bytes ($importOffset+4)) -ne 0 -or (Read-U32 $bytes ($importOffset+8)) -ne 0){throw "C2C $ExpectedRole import descriptor is not exact."}
    for($i=20;$i -lt 40;$i++){if($bytes[$importOffset+$i] -ne 0){throw "C2C $ExpectedRole import descriptor terminator is not null."}}
    $nameOffset=Convert-RvaToOffset $nameRva 13 $sections $bytes.Length
    if([Text.Encoding]::ASCII.GetString($bytes,$nameOffset,12) -cne 'KERNEL32.dll' -or $bytes[$nameOffset+12] -ne 0){throw "C2C $ExpectedRole import is not exactly KERNEL32.dll."}
    $iltOffset=Convert-RvaToOffset $lookupRva 16 $sections $bytes.Length
    $iatOffset=Convert-RvaToOffset $firstThunk 16 $sections $bytes.Length
    $hintNameRva=[UInt32](Read-U32 $bytes $iltOffset)
    if((Read-U32 $bytes ($iltOffset+4)) -ne 0 -or (Read-U32 $bytes ($iltOffset+8)) -ne 0 -or (Read-U32 $bytes ($iltOffset+12)) -ne 0 -or
        (Read-U32 $bytes $iatOffset) -ne $hintNameRva -or (Read-U32 $bytes ($iatOffset+4)) -ne 0 -or
        (Read-U32 $bytes ($iatOffset+8)) -ne 0 -or (Read-U32 $bytes ($iatOffset+12)) -ne 0){throw "C2C $ExpectedRole ILT/IAT is not exactly one named import plus null thunk."}
    $hintOffset=Convert-RvaToOffset $hintNameRva 17 $sections $bytes.Length
    if($hintNameRva -ne ([UInt64]$idata.rva+0x60) -or (Read-U16 $bytes $hintOffset) -ne 0 -or
        [Text.Encoding]::ASCII.GetString($bytes,$hintOffset+2,14) -cne 'RaiseException' -or $bytes[$hintOffset+16] -ne 0){throw "C2C $ExpectedRole does not import exactly KERNEL32!RaiseException."}
    $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $personality=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    $unwindOwner=@($unwind.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $linkOwner=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owner.Count -ne 1 -or $personality.Count -ne 1 -or $unwindOwner.Count -ne 1 -or $linkOwner.Count -ne 1){
        throw "C2C $ExpectedRole owner/personality/unwind/link records are not uniquely source-bound."
    }
    if($native.text_sha256 -cne $ledger.text_sha256 -or $native.text_size_bytes -ne $ledger.text_size_bytes -or
       $native.profile_id -cne 'SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1' -or $native.image_kind -cne 'DynamicLibrary' -or
       $native.machine -cne 'AMD64' -or $native.pointer_width_bits -ne 64 -or $native.calling_convention -cne 'Windows-x64' -or
       $link.pe_sha256 -cne $sha -or $link.source_commit -cne $sourceHead){
        throw "C2C $ExpectedRole native manifest, ledger and PE link map do not bind the same image and ABI."
    }
    $handlerRva=[UInt32]$personality[0].rva
    if([UInt32]$callsite.handler_rva -ne $handlerRva -or $callsite.handler_symbol -cne 'SharnouSehPersonality'){throw "C2C $ExpectedRole HandlerRVA disagrees with native personality manifest."}
    if($personality[0].bytes_hex -cne 'b801000000c3' -or [int]$personality[0].size_bytes -ne 6 -or
       $personality[0].sha256 -cne (Get-Sha256Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)))){
        throw "C2C $ExpectedRole C1 personality leaf manifest changed."
    }
    $leafFileOffset=Convert-RvaToOffset $handlerRva 6 $sections $bytes.Length
    $leafBytes=[byte[]]$bytes[$leafFileOffset..($leafFileOffset+5)]
    if(([BitConverter]::ToString($leafBytes)).Replace('-','').ToLowerInvariant() -cne 'b801000000c3'){throw "C2C $ExpectedRole raw leaf bytes are not MOV EAX,1; RET."}
    $leafHash=Get-Sha256Bytes $leafBytes
    if($handlerRva -lt $text.rva -or ([UInt64]$handlerRva+6) -gt ([UInt64]$text.rva+[UInt64]$text.virtual_size)){throw "C2C $ExpectedRole HandlerRVA is not inside .text."}
    $ownerCodeStart=[UInt64]$owner[0].code_start_offset
    $ownerCodeEnd=[UInt64]$owner[0].code_end_offset
    if($ownerCodeEnd -le $ownerCodeStart -or $ownerCodeEnd -gt [UInt64]$text.virtual_size){
        throw "C2C $ExpectedRole owner code offsets are outside the .text virtual range."
    }
    $ownerRva=[UInt32]([UInt64]$text.rva+$ownerCodeStart)
    $ownerEndRva=[UInt32]([UInt64]$text.rva+$ownerCodeEnd)
    $exceptionRva=Read-U32 $bytes ($optional+136);$exceptionSize=Read-U32 $bytes ($optional+140)
    if($exceptionRva -ne $pdata.rva -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0){throw "C2C $ExpectedRole Exception Directory is not backed by .pdata."}
    $pdataOffset=Convert-RvaToOffset $exceptionRva $exceptionSize $sections $bytes.Length
    $ownerRecordCount=0;$leafCovered=$false;$ownerUnwindRva=[UInt32]0;$previousRuntimeEnd=[UInt32]0
    for($i=0;$i -lt [int]($exceptionSize/12);$i++){
        $row=$pdataOffset+($i*12);$begin=Read-U32 $bytes $row;$end=Read-U32 $bytes ($row+4);$unwindRva=Read-U32 $bytes ($row+8)
        if($begin -ge $end -or ($i -gt 0 -and $begin -lt $previousRuntimeEnd)){
            throw "C2C $ExpectedRole .pdata RUNTIME_FUNCTION entries are empty, unsorted or overlapping."
        }
        if(($unwindRva -band 3) -ne 0 -or $unwindRva -lt $xdata.rva -or
           ([UInt64]$unwindRva+4) -gt ([UInt64]$xdata.rva+[UInt64]$xdata.virtual_size)){
            throw "C2C $ExpectedRole .pdata UnwindInfoAddress is unaligned or outside .xdata."
        }
        $previousRuntimeEnd=$end
        if($begin -eq $ownerRva -and $end -eq $ownerEndRva){$ownerRecordCount++;$ownerUnwindRva=$unwindRva}
        if($handlerRva -lt $end -and $begin -lt ($handlerRva+6)){$leafCovered=$true}
    }
    if($ownerRecordCount -ne 1 -or $leafCovered){throw "C2C $ExpectedRole .pdata owner record is missing/duplicated or the personality leaf was incorrectly registered as a RUNTIME_FUNCTION."}
    if($ownerUnwindRva -lt $xdata.rva -or [UInt64]$ownerUnwindRva -ge ([UInt64]$xdata.rva+[UInt64]$xdata.virtual_size)){throw "C2C $ExpectedRole UNWIND_INFO RVA is not inside .xdata."}
    $unwindOffset=Convert-RvaToOffset $ownerUnwindRva 4 $sections $bytes.Length
    $codeCount=[int]$bytes[$unwindOffset+2];$handlerOffset=4+2*($codeCount+($codeCount%2))
    $unwindVersion=[int]($bytes[$unwindOffset] -band 0x07)
    $handlerFlags=[int]($bytes[$unwindOffset] -shr 3)
    $peHandlerRva=Read-U32 $bytes ($unwindOffset+$handlerOffset)
    $handlerDataRva=[UInt32]([UInt64]$ownerUnwindRva+[UInt64]$handlerOffset+4)
    $handlerDataOffset=Convert-RvaToOffset $handlerDataRva 32 $sections $bytes.Length
    $handlerData=[byte[]]$bytes[$handlerDataOffset..($handlerDataOffset+31)]
    $handlerDataHash=Get-Sha256Bytes $handlerData
    $handlerDataSize=Read-U32 $bytes ($handlerDataOffset+8)
    $scopeCount=Read-U32 $bytes ($handlerDataOffset+12)
    if($unwindVersion -ne 1 -or $handlerFlags -ne 1 -or $peHandlerRva -ne $handlerRva -or
       $handlerDataSize -ne 32 -or $scopeCount -ne 0 -or
       (Read-U32 $bytes $handlerDataOffset) -ne 0x48454853 -or
       (Read-U16 $bytes ($handlerDataOffset+4)) -ne 1 -or
       (Read-U16 $bytes ($handlerDataOffset+6)) -ne 32 -or
       (Read-U16 $bytes ($handlerDataOffset+16)) -ne 32 -or
       $unwindOwner[0].handler_flags -ne 1 -or
       $unwindOwner[0].handler_rva -ne $handlerRva -or
       $unwindOwner[0].handler_data_size_bytes -ne 32 -or
       $unwindOwner[0].handler_scope_count -ne 0 -or
       $unwindOwner[0].handler_data_sha256 -cne $handlerDataHash -or
       $linkOwner[0].handler_symbol -cne 'SharnouSehPersonality' -or
       $linkOwner[0].handler_rva -ne $handlerRva){
        throw "C2C $ExpectedRole raw EHANDLER HandlerRVA/SHAR_EH_DATA is invalid or differs from sidecars."
    }
    $callsiteRva=[UInt32]([UInt64]$text.rva+[UInt64]$callsite.callsite_code_offset)
    $callsiteOffset=Convert-RvaToOffset $callsiteRva 6 $sections $bytes.Length
    if($bytes[$callsiteOffset] -ne 0xFF -or $bytes[$callsiteOffset+1] -ne 0x15){throw "C2C $ExpectedRole compiled RaiseException callsite is not FF 15 disp32."}
    $disp=[BitConverter]::ToInt32($bytes,$callsiteOffset+2)
    $callTarget=[Int64]$callsiteRva+6+[Int64]$disp
    if($callTarget -ne $iatRva -or $callsiteRva -lt $ownerRva -or ([UInt64]$callsiteRva+6) -gt $ownerEndRva){throw "C2C $ExpectedRole RaiseException callsite is outside owner or misses imported IAT."}
    $ownerId=[string]$owner[0].function_id
    $selfCallEdges=@($ledger.branch_edges|Where-Object {
        $_.edge_kind -ceq 'call' -and $_.source_function_id -ceq $ownerId -and $_.target_function_id -ceq $ownerId
    })
    $selfCallCount=$selfCallEdges.Count
    if($ExpectedRole -eq 'recursive' -and $selfCallCount -ne 1){throw "C2C recursive fixture must contain exactly one source/ledger-owned self-call edge; observed $selfCallCount."}
    if($ExpectedRole -eq 'single-frame' -and $selfCallCount -ne 0){throw "C2C single-frame baseline unexpectedly contains a recursive self-call edge."}
    return [pscustomobject]@{
        Path=[IO.Path]::GetFullPath($DllPath);Sha256=$sha;IatRva=[UInt32]$iatRva;HandlerRva=$handlerRva
        ImageSize=[UInt32]$imageSize;HandlerLeafBytesHex='b801000000c3';HandlerLeafSha256=$leafHash
        HandlerDataSha256=$handlerDataHash;HandlerDataSize=[UInt32]$handlerDataSize;HandlerScopeCount=[UInt32]$scopeCount
        OwnerRva=$ownerRva;OwnerEndRva=$ownerEndRva;OwnerFunctionId=$ownerId;ExceptionRva=$exceptionRva;ExceptionSize=$exceptionSize
        ImportDll='KERNEL32.dll';ImportSymbol='RaiseException';CallsiteRva=$callsiteRva
        CallsiteTargetRva=[UInt32]$callTarget;OwnerSelfCallCount=$selfCallCount
    }
}

function Invoke-C2CDebuggedChild {
    param([Type]$Native,[string]$ScriptPath,[object]$Image,[int]$ExpectedHandlerEntries,[switch]$NoRaiseChild)
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c2c-child.json')
    $powershell=Join-Path $PSHOME 'pwsh.exe'
    if(-not(Test-Path -LiteralPath $powershell -PathType Leaf)){throw 'Provisioned pwsh.exe is unavailable.'}
    $childArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',$ScriptPath,'-ChildMode','-DllPath',$Image.Path,'-MarkerPath',$markerPath,'-IatRva',[string]$Image.IatRva)
    if($NoRaiseChild){$childArgs += '-NoRaise'}
    $command=(Quote-WindowsArgument $powershell)+' '+(($childArgs|ForEach-Object{Quote-WindowsArgument ([string]$_)}) -join ' ')
    if($command.Length -ge 32767){throw 'C2C child command line exceeds the Windows 32,767-character limit.'}
    $applicationNamePointer=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$powershell)
    $commandLinePointer=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$command)
    $workingDirectoryPointer=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$repoRoot)
    $startup=[Runtime.InteropServices.Marshal]::AllocHGlobal(104)
    $processInfo=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $debugEvent=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $processHandle=[IntPtr]::Zero;$threadHandle=[IntPtr]::Zero
    $memory=[IntPtr]::Zero;$bytesReadPointer=[IntPtr]::Zero
    $events=[Collections.Generic.List[object]]::new()
    $moduleLoadBases=[Collections.Generic.List[string]]::new()
    $moduleLoadPaths=[Collections.Generic.List[string]]::new()
    $firstChanceEvent=$null;$lastChanceEvent=$null
    $applicationExceptionCount=0;$handlerEntryCount=0;$instructionStepCount=0;$singleStepCount=0;$handlerReturnCount=0
    $handlerPatchInstalled=$false;$handlerPatchArmed=$false;$handlerStepPending=$false;$handlerReturnPending=$false
    $handlerEntryRsp=[UInt64]0;$handlerReturnAddress=[UInt64]0
    $targetModuleMatched=$false;$targetModuleBase=[UInt64]0;$handlerAddress=[UInt64]0;$nativeWorkerThreadId=[UInt32]0
    $initialBreakpointConsumed=$false;$exitSeen=$false;$exitCode=[UInt32]::MaxValue
    $processId=[UInt32]0;$initialThreadId=[UInt32]0;$exceptionThreadId=[UInt32]0
    try{
        for($i=0;$i -lt 104;$i++){[Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0)}
        for($i=0;$i -lt 24;$i++){[Runtime.InteropServices.Marshal]::WriteByte($processInfo,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $created=[bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $applicationNamePointer,$commandLinePointer,[IntPtr]::Zero,[IntPtr]::Zero,$false,
            $debugOnlyThisProcess,[IntPtr]::Zero,$workingDirectoryPointer,$startup,$processInfo))
        if(-not $created){throw 'CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed for C2C child.'}
        $processHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,0)
        $threadHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,8)
        $processId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,16)
        $initialThreadId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,20)
        if($processHandle -eq [IntPtr]::Zero -or $threadHandle -eq [IntPtr]::Zero -or $processId -eq 0 -or $initialThreadId -eq 0){
            throw 'CreateProcessW returned incomplete C2C PROCESS_INFORMATION.'
        }
        $deadline=[DateTime]::UtcNow.AddSeconds(90)
        while(-not $exitSeen){
            if([DateTime]::UtcNow -gt $deadline){throw 'Timed out waiting for C2C isolated child event/exit sequence.'}
            for($i=0;$i -lt 176;$i++){[Runtime.InteropServices.Marshal]::WriteByte($debugEvent,$i,0)}
            $received=[bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($debugEvent,[UInt32]1000))
            if(-not $received){continue}
            $eventCode=Read-U32FromBuffer $debugEvent 0
            $eventPid=Read-U32FromBuffer $debugEvent 4
            $eventTid=Read-U32FromBuffer $debugEvent 8
            if($eventPid -ne $processId){throw 'C2C DEBUG_EVENT process ID differs from isolated child PID.'}
            $continueStatus=$dbgContinue
            $eventRecord=[ordered]@{
                event_code=$eventCode;process_id=$eventPid;thread_id=$eventTid
                continue_status=('0x{0:X8}' -f $continueStatus);continue_succeeded=$false
                application_exception_forwarded=$false
                unrelated_exception_forwarded=$false
                initial_system_breakpoint_consumed=$false
                handler_entry_observed=$false
                handler_instruction_step_verified=$false
                handler_continue_search_verified=$false
                on_disk_image_modified=$false
            }
            $ownedHandles=[Collections.Generic.List[IntPtr]]::new()
            if($eventCode -eq 3){
                foreach($offset in @(16,24,32)){$ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,$offset))}
            }
            elseif($eventCode -eq 2){$ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))}
            elseif($eventCode -eq $loadDllDebugEvent){$ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))}

            if($eventCode -eq $loadDllDebugEvent){
                $moduleBase=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,24)
                $fileHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16)
                $loadedPath=Get-ImagePathFromDebugHandle -Native $Native -FileHandle $fileHandle
                $moduleLoadBases.Add(('0x{0:X16}' -f $moduleBase))
                $moduleLoadPaths.Add($loadedPath)
                $eventRecord.module_base_hex=('0x{0:X16}' -f $moduleBase)
                $eventRecord.loaded_image_path=$loadedPath
                if([String]::Equals($loadedPath,(Normalize-WindowsImagePath $Image.Path),[StringComparison]::OrdinalIgnoreCase)){
                    if($targetModuleMatched){throw 'C2C target DLL produced duplicate LOAD_DLL_DEBUG_EVENT notifications.'}
                    $targetModuleMatched=$true;$targetModuleBase=$moduleBase
                    if($moduleBase -eq 0 -or ([UInt64]$moduleBase+[UInt64]$Image.ImageSize) -le $moduleBase){
                        throw 'C2C loaded image base/SizeOfImage is zero or overflows 64-bit address arithmetic.'
                    }
                    $handlerAddress=[UInt64]$moduleBase+[UInt64]$Image.HandlerRva
                    if($handlerAddress -lt $moduleBase -or $handlerAddress -ge ($moduleBase+[UInt64]$Image.ImageSize)){
                        throw 'LoadedImageBase + independently parsed HandlerRVA is outside the target image.'
                    }
                    $remoteLeaf=Read-RemoteBytes -Native $Native -ProcessHandle $processHandle -Address ([IntPtr][Int64]$handlerAddress) -Length 6
                    $remoteLeafHex=([BitConverter]::ToString($remoteLeaf)).Replace('-','').ToLowerInvariant()
                    if($remoteLeafHex -cne $Image.HandlerLeafBytesHex -or $remoteLeaf[0] -ne 0xB8){
                        throw 'Loaded memory at HandlerRVA differs from the exact raw PE MOV EAX,1; RET leaf.'
                    }
                    Set-RemoteCodeByte -Native $Native -ProcessHandle $processHandle -Address ([IntPtr][Int64]$handlerAddress) -Value ([byte]0xCC)
                    $handlerPatchInstalled=$true;$handlerPatchArmed=$true
                    $eventRecord.handler_breakpoint_installed=true
                    $eventRecord.handler_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $eventRecord.original_leaf_bytes_hex=$remoteLeafHex
                    $eventRecord.runtime_patch_byte_hex='CC'
                    $eventRecord.on_disk_image_modified=$false
                }
            }
            elseif($eventCode -eq $exceptionDebugEvent){
                $exceptionCode=Read-U32FromBuffer $debugEvent 16
                $exceptionFlags=Read-U32FromBuffer $debugEvent 20
                $exceptionAddress=Read-U64FromBuffer $debugEvent 32
                $parameterCount=Read-U32FromBuffer $debugEvent 40
                $firstChance=[Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,168) -ne 0
                $eventRecord.exception_code=('0x{0:X8}' -f $exceptionCode)
                $eventRecord.exception_flags=('0x{0:X8}' -f $exceptionFlags)
                $eventRecord.exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                $eventRecord.first_chance=$firstChance
                $eventRecord.parameter_count=$parameterCount

                if($exceptionCode -eq $applicationException){
                    $applicationExceptionCount++;$exceptionThreadId=$eventTid
                    if($firstChance -and $null -eq $firstChanceEvent){
                        $arg0=Read-U64FromBuffer $debugEvent 48
                        $arg1=Read-U64FromBuffer $debugEvent 56
                        $arg2=Read-U64FromBuffer $debugEvent 64
                        $memory=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
                        $bytesReadPointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
                        [Runtime.InteropServices.Marshal]::WriteInt64($bytesReadPointer,0)
                        $readOk=[bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@(
                            $processHandle,[IntPtr][Int64]$arg1,$memory,[UIntPtr]24,$bytesReadPointer))
                        $readCount=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($bytesReadPointer)
                        if(-not $readOk -or $readCount -ne 24){throw 'C2C ReadProcessMemory failed to inspect the original SENV envelope.'}
                        $magic=Read-U32FromBuffer $memory 0
                        $versionHeader=Read-U32FromBuffer $memory 4
                        $totalSize=Read-U32FromBuffer $memory 8
                        $envelopeFlags=Read-U32FromBuffer $memory 12
                        $envelopeCookie=Read-U64FromBuffer $memory 16
                        $marker=$null
                        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
                        if($null -eq $marker){throw 'C2C native child worker marker was absent at first-chance exception.'}
                        $nativeWorkerThreadId=[UInt32]$marker.worker_thread_id
                        if($exceptionFlags -ne $expectedWindowsExceptionFlags -or $parameterCount -ne 3 -or
                            $arg0 -ne $abiTag -or $arg1 -eq 0 -or ($arg1%8) -ne 0 -or $arg2 -ne $generationCookie -or
                            $magic -ne 0x564E4553 -or $versionHeader -ne 0x00180001 -or $totalSize -ne 24 -or
                            $envelopeFlags -ne 0 -or $envelopeCookie -ne $generationCookie){
                            throw 'C2C first-chance EXCEPTION_RECORD/SENV fields differ from the qualified C2B contract.'
                        }
                        if($eventTid -ne $nativeWorkerThreadId){throw 'Original RaiseException did not originate on the recorded native worker thread.'}
                        if(-not $targetModuleMatched -or -not $handlerPatchInstalled){throw 'C2C HandlerRVA INT3 was not installed before owner RaiseException.'}
                        $firstChanceEvent=[pscustomobject]@{
                            process_id=$eventPid;thread_id=$eventTid;exception_code=('0x{0:X8}' -f $exceptionCode)
                            exception_flags=('0x{0:X8}' -f $exceptionFlags);parameter_count=$parameterCount
                            exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                            abi_tag_hex=('0x{0:X16}' -f $arg0);envelope_pointer_hex=('0x{0:X16}' -f $arg1)
                            generation_cookie_hex=('0x{0:X16}' -f $arg2);envelope_magic_hex=('0x{0:X8}' -f $magic)
                            envelope_version_header_hex=('0x{0:X8}' -f $versionHeader)
                            envelope_size=$totalSize;envelope_flags=$envelopeFlags
                            envelope_cookie_hex=('0x{0:X16}' -f $envelopeCookie)
                            envelope_read_from_child_process=$true
                        }
                        $continueStatus=$dbgExceptionNotHandled
                        $eventRecord['application_exception_forwarded'] = $true
                        $eventRecord.continue_status='0x80010001'
                    }
                    elseif(-not $firstChance -and $null -eq $lastChanceEvent){
                        $lastChanceEvent=[pscustomobject]@{
                            process_id=$eventPid;thread_id=$eventTid;exception_code=('0x{0:X8}' -f $exceptionCode)
                            exception_flags=('0x{0:X8}' -f $exceptionFlags);parameter_count=$parameterCount
                            exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                            forwarded_to_windows_as='DBG_EXCEPTION_NOT_HANDLED'
                        }
                        $continueStatus=$dbgExceptionNotHandled
                        $eventRecord['application_exception_forwarded'] = $true
                        $eventRecord.continue_status='0x80010001'
                    }
                    else{throw 'C2C application exception was duplicated or delivered out of first-/last-chance order.'}
                }
                elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                    -not $initialBreakpointConsumed -and $eventTid -eq $initialThreadId){
                    $initialBreakpointConsumed=$true
                    $continueStatus=$dbgContinue
                    $eventRecord.initial_system_breakpoint_consumed=$true
                    $eventRecord.continue_status='0x00010002'
                }
                elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                    $targetModuleMatched -and $handlerPatchArmed -and $eventTid -eq $nativeWorkerThreadId -and
                    $exceptionAddress -eq $handlerAddress){
                    if($handlerEntryCount -ge $ExpectedHandlerEntries){throw 'C2C observed more HandlerRVA INT3 entries than the exact expected frame count.'}
                    Write-Host ('C2C_HANDLER_BREAKPOINT: TID={0}; ExceptionAddress=0x{1:X16}; HandlerAddress=0x{2:X16}' -f $eventTid,$exceptionAddress,$handlerAddress)
                    try {
                        $context=Invoke-ThreadContextUpdate -Native $Native -ThreadId $eventTid -ExpectedRip ($handlerAddress+1) -NewRip $handlerAddress -TrapMode EnableTrap
                    }
                    catch {
                        Write-Host ('C2C_HANDLER_CONTEXT_ERROR: '+$_.Exception.ToString())
                        Write-Host ('C2C_HANDLER_CONTEXT_STACK: '+$_.ScriptStackTrace)
                        Write-Host ('C2C_HANDLER_CONTEXT_POSITION: '+$_.InvocationInfo.PositionMessage)
                        throw
                    }
                    if(($context.eflags -band [UInt32]0x100) -ne 0){throw 'Handler breakpoint arrived with Trap Flag already set.'}
                    if(-not $context.trap_flag_requested -or -not $context.set_context_succeeded -or
                       ($context.updated_eflags -band [UInt32]0x100) -eq 0){
                        throw 'C2C failed to set the requested x64 Trap Flag in the suspended native worker context.'
                    }
                    $handlerEntryRsp=[UInt64]$context.rsp
                    if(($handlerEntryRsp -band [UInt64]0xF) -ne 8){throw 'Windows x64 personality entry RSP is not 8 mod 16.'}
                    $returnBytes=Read-RemoteBytes -Native $Native -ProcessHandle $processHandle -Address ([IntPtr][Int64]$handlerEntryRsp) -Length 8
                    $handlerReturnAddress=[UInt64][BitConverter]::ToUInt64($returnBytes,0)
                    if($handlerReturnAddress -eq 0 -or
                       ($handlerReturnAddress -ge $targetModuleBase -and $handlerReturnAddress -lt ($targetModuleBase+[UInt64]$Image.ImageSize))){
                        throw 'C2C personality return address is null or unexpectedly points back into the target image.'
                    }
                    Set-RemoteCodeByte -Native $Native -ProcessHandle $processHandle -Address ([IntPtr][Int64]$handlerAddress) -Value ([byte]0xB8)
                    $handlerPatchArmed=$false;$handlerEntryCount++;$handlerStepPending=$true;$handlerReturnPending=$false
                    $continueStatus=$dbgContinue
                    $eventRecord.handler_entry_observed=$true
                    $eventRecord.handler_entry_index=$handlerEntryCount
                    $eventRecord.handler_entry_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $eventRecord.handler_entry_rsp_hex=('0x{0:X16}' -f $handlerEntryRsp)
                    $eventRecord.handler_return_address_hex=('0x{0:X16}' -f $handlerReturnAddress)
                    $eventRecord.context_snapshot=$context
                    $eventRecord.continue_status='0x00010002'
                }
                elseif($exceptionCode -eq $singleStepException -and $firstChance -and
                    $handlerStepPending -and $eventTid -eq $nativeWorkerThreadId){
                    # Step 1: prove MOV EAX,1 retired, then re-arm TF so the following RET
                    # is also observed. The processor clears TF before each #DB callback.
                    Write-Host ('C2C_HANDLER_INSTRUCTION_STEP: TID={0}; ExceptionAddress=0x{1:X16}; HandlerAddress=0x{2:X16}' -f $eventTid,$exceptionAddress,$handlerAddress)
                    try {
                        $context=Invoke-ThreadContextUpdate -Native $Native -ThreadId $eventTid -ExpectedRip ($handlerAddress+5) -NewRip ([UInt64]0) -TrapMode EnableTrap
                    }
                    catch {
                        Write-Host ('C2C_INSTRUCTION_STEP_CONTEXT_ERROR: '+$_.Exception.ToString())
                        Write-Host ('C2C_INSTRUCTION_STEP_CONTEXT_STACK: '+$_.ScriptStackTrace)
                        Write-Host ('C2C_INSTRUCTION_STEP_CONTEXT_POSITION: '+$_.InvocationInfo.PositionMessage)
                        throw
                    }
                    if(($context.eflags -band [UInt32]0x100) -ne 0){throw 'MOV single-step context unexpectedly retained EFLAGS.TF after processor #DB delivery.'}
                    if(-not $context.trap_flag_requested -or -not $context.set_context_succeeded -or
                       ($context.updated_eflags -band [UInt32]0x100) -eq 0){throw 'C2C failed to re-arm TF to observe the personality RET instruction.'}
                    if(($context.rax -band [UInt64]::Parse('FFFFFFFF',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)) -ne 1){
                        throw 'Personality MOV EAX,1 instruction did not retire with EAX=1.'
                    }
                    if($context.rsp -ne $handlerEntryRsp){throw 'MOV EAX,1 unexpectedly changed the personality entry RSP.'}
                    $handlerStepPending=$false;$handlerReturnPending=$true;$instructionStepCount++;$singleStepCount++
                    $continueStatus=$dbgContinue
                    $eventRecord.handler_instruction_step_verified=$true
                    $eventRecord.instruction_step_index=$instructionStepCount
                    $eventRecord.handler_entry_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $eventRecord.handler_entry_rsp_hex=('0x{0:X16}' -f $handlerEntryRsp)
                    $eventRecord.handler_return_address_hex=('0x{0:X16}' -f $handlerReturnAddress)
                    $eventRecord.context_snapshot=$context
                    $eventRecord.continue_status='0x00010002'
                }
                elseif($exceptionCode -eq $singleStepException -and $firstChance -and
                    $handlerReturnPending -and $eventTid -eq $nativeWorkerThreadId){
                    # Step 2: this #DB can occur only after RET has executed. Its RIP and
                    # RSP must equal the saved return address and entry RSP + sizeof(ULONG_PTR).
                    Write-Host ('C2C_HANDLER_RETURN_STEP: TID={0}; ExceptionAddress=0x{1:X16}; ReturnAddress=0x{2:X16}' -f $eventTid,$exceptionAddress,$handlerReturnAddress)
                    try {
                        $context=Invoke-ThreadContextUpdate -Native $Native -ThreadId $eventTid -ExpectedRip $handlerReturnAddress -NewRip ([UInt64]0) -TrapMode DisableTrap
                    }
                    catch {
                        Write-Host ('C2C_RETURN_STEP_CONTEXT_ERROR: '+$_.Exception.ToString())
                        Write-Host ('C2C_RETURN_STEP_CONTEXT_STACK: '+$_.ScriptStackTrace)
                        Write-Host ('C2C_RETURN_STEP_CONTEXT_POSITION: '+$_.InvocationInfo.PositionMessage)
                        throw
                    }
                    if(($context.eflags -band [UInt32]0x100) -ne 0){throw 'RET single-step context unexpectedly retained EFLAGS.TF after processor #DB delivery.'}
                    if($context.trap_flag_requested -or -not $context.set_context_succeeded -or
                       ($context.updated_eflags -band [UInt32]0x100) -ne 0){throw 'C2C failed to leave TF clear after personality RET.'}
                    if(($context.rax -band [UInt64]::Parse('FFFFFFFF',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)) -ne 1){
                        throw 'Personality did not preserve EAX=ExceptionContinueSearch through RET.'
                    }
                    if($context.rip -ne $handlerReturnAddress -or $context.rsp -ne ($handlerEntryRsp+[UInt64]8)){
                        throw 'Personality RET did not return to the saved Windows dispatcher continuation address / RSP+8.'
                    }
                    $handlerReturnPending=$false;$singleStepCount++;$handlerReturnCount++
                    $rearmed=$false
                    if($handlerEntryCount -lt $ExpectedHandlerEntries){
                        Set-RemoteCodeByte -Native $Native -ProcessHandle $processHandle -Address ([IntPtr][Int64]$handlerAddress) -Value ([byte]0xCC)
                        $handlerPatchArmed=$true;$rearmed=$true
                    }
                    $continueStatus=$dbgContinue
                    $eventRecord.handler_continue_search_verified=$true
                    $eventRecord.single_step_index=$singleStepCount
                    $eventRecord.handler_return_index=$handlerReturnCount
                    $eventRecord.handler_entry_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $eventRecord.handler_entry_rsp_hex=('0x{0:X16}' -f $handlerEntryRsp)
                    $eventRecord.handler_return_address_hex=('0x{0:X16}' -f $handlerReturnAddress)
                    $eventRecord.context_snapshot=$context
                    $eventRecord.breakpoint_rearmed=$rearmed
                    $eventRecord.continue_status='0x00010002'
                }
                else{
                    $continueStatus=$dbgExceptionNotHandled
                    $eventRecord.unrelated_exception_forwarded=$true
                    $eventRecord.continue_status='0x80010001'
                }
            }
            elseif($eventCode -eq $exitProcessDebugEvent){
                $exitCode=Read-U32FromBuffer $debugEvent 16
                $eventRecord.exit_code=('0x{0:X8}' -f $exitCode);$exitSeen=$true
            }
            $continued=[bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($eventPid,$eventTid,$continueStatus))
            $eventRecord.continue_succeeded=$continued
            $events.Add([pscustomobject]$eventRecord)
            foreach($handle in $ownedHandles){if($handle -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($handle))}}
            if(-not $continued){throw 'ContinueDebugEvent failed for a captured C2C event.'}
        }
        $marker=$null
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
        return [pscustomobject]@{
            process_id=$processId;initial_thread_id=$initialThreadId;exception_thread_id=$exceptionThreadId
            exit_code=('0x{0:X8}' -f $exitCode);exit_seen=$exitSeen
            marker=$marker;module_load_bases=@($moduleLoadBases.ToArray());module_load_paths=@($moduleLoadPaths.ToArray())
            target_module_matched=$targetModuleMatched;target_module_base_hex=('0x{0:X16}' -f $targetModuleBase);handler_address_hex=('0x{0:X16}' -f $handlerAddress)
            handler_patch_installed=$handlerPatchInstalled;handler_patch_armed=$handlerPatchArmed
            native_worker_thread_id=$nativeWorkerThreadId
            handler_entry_count=$handlerEntryCount;instruction_step_count=$instructionStepCount
            single_step_count=$singleStepCount;handler_return_count=$handlerReturnCount
            application_exception_count=$applicationExceptionCount
            first_chance=$firstChanceEvent;last_chance=$lastChanceEvent
            initial_system_breakpoint_consumed=$initialBreakpointConsumed
            debug_events=@($events.ToArray())
        }
    }
    finally{
        if($null -ne $memory -and $memory -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($memory)}
        if($null -ne $bytesReadPointer -and $bytesReadPointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($bytesReadPointer)}
        if($processHandle -ne [IntPtr]::Zero){
            if(-not $exitSeen){$null=$Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@(
                $processHandle,[UInt32]::Parse('C2C20001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))}
            $null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($processHandle))
        }
        if($threadHandle -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($threadHandle))}
        foreach($ptr in @($startup,$processInfo,$debugEvent,$applicationNamePointer,$commandLinePointer,$workingDirectoryPointer)){
            if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)}
        }
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){Remove-Item -LiteralPath $markerPath -Force}
    }
}

function New-C2CRecursiveImage {
    $compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
    $verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
    $root=Join-Path $buildRoot 'RecursiveFixture'
    New-Item -ItemType Directory -Path $root -Force|Out-Null
    $sourcePath=Join-Path $root 'C2CRecursivePersonalityOwner.shar'
    $dllPath=Join-Path $root 'C2CRecursivePersonalityOwner.dll'
    $handlerMapPath=Join-Path $root 'handler-map.json'
    $scopeMapPath=Join-Path $root 'scope-map.json'
    $source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    if (sh_string_equal(left, right)) {
        let equal_path = sh_string_length(left);
    } else {
        let recursive_path = PersonalityHandlerOwner(right, right);
    }
    return sh_seh_raise_test();
}
'@
    [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
    $handlerMap=[pscustomobject]@{schema_version=1;handlers=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'})}
    $scopeMap=[pscustomobject]@{schema_version=1;functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})}
    [IO.File]::WriteAllText($handlerMapPath,($handlerMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText($scopeMapPath,($scopeMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    & $compiler -Source $sourcePath -Output $dllPath -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not $? -or -not(Test-Path -LiteralPath $dllPath -PathType Leaf)){throw 'C2C recursive multi-frame compiler fixture failed.'}
    & $verifier -Path $dllPath -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport
    if(-not $?){throw 'Independent Sharnou PE verifier rejected C2C recursive fixture.'}
    return Read-C2CImageMetadata -DllPath $dllPath -ExpectedRole 'recursive'
}

if($ChildMode){$childExit=Invoke-ChildMode;exit [int]$childExit}

if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'C2C requires native Windows Server 2025 AMD64 PowerShell.'
}
if($sourceHead -notmatch '^[a-f0-9]{40}$'){throw 'Invalid C2C exact source SHA.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $sourceHead -cne $env:SHARNOU_EXACT_HEAD_SHA){throw 'C2C test is not bound to the exact workflow candidate.'}
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null

$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
function Get-EventIndex {
    param([object[]]$Events,[scriptblock]$Predicate)
    for($i=0;$i -lt $Events.Count;$i++){if(& $Predicate $Events[$i]){return $i}}
    return -1
}
function Test-C2CExceptionPair {
    param([object]$Run,[int]$ExpectedEntries)
    if($null -eq $Run.first_chance -or $null -eq $Run.last_chance){return $false}
    if($Run.first_chance.exception_code -cne '0xE0530001' -or $Run.last_chance.exception_code -cne '0xE0530001'){return $false}
    if($Run.first_chance.exception_flags -cne '0x00000081' -or $Run.last_chance.exception_flags -cne '0x00000081'){return $false}
    if($Run.first_chance.parameter_count -ne 3 -or $Run.last_chance.parameter_count -ne 3){return $false}
    if($Run.first_chance.abi_tag_hex -cne '0x534841524E4F5531' -or $Run.first_chance.generation_cookie_hex -cne '0xC2B1000000000001'){return $false}
    if($Run.first_chance.envelope_magic_hex -cne '0x564E4553' -or $Run.first_chance.envelope_version_header_hex -cne '0x00180001' -or
       $Run.first_chance.envelope_size -ne 24 -or $Run.first_chance.envelope_flags -ne 0 -or
       $Run.first_chance.envelope_cookie_hex -cne '0xC2B1000000000001' -or -not $Run.first_chance.envelope_read_from_child_process){return $false}
    if($Run.last_chance.forwarded_to_windows_as -cne 'DBG_EXCEPTION_NOT_HANDLED'){return $false}
    if($Run.first_chance.thread_id -ne $Run.last_chance.thread_id -or $Run.first_chance.thread_id -ne $Run.native_worker_thread_id){return $false}
    if($Run.application_exception_count -ne 2 -or $Run.handler_entry_count -ne $ExpectedEntries -or
       $Run.instruction_step_count -ne $ExpectedEntries -or $Run.single_step_count -ne (2*$ExpectedEntries) -or
       $Run.handler_return_count -ne $ExpectedEntries){return $false}
    if($Run.exit_code -cne '0xE0530001' -or -not $Run.exit_seen){return $false}
    if(-not $Run.initial_system_breakpoint_consumed -or -not $Run.handler_patch_installed -or $Run.handler_patch_armed -or -not $Run.target_module_matched){return $false}
    $events=@($Run.debug_events)
    $appFirst=Get-EventIndex $events {param($e) ($e.PSObject.Properties.Name -contains 'exception_code') -and $e.exception_code -ceq '0xE0530001' -and $e.first_chance}
    $appLast=Get-EventIndex $events {param($e) ($e.PSObject.Properties.Name -contains 'exception_code') -and $e.exception_code -ceq '0xE0530001' -and -not $e.first_chance}
    if($appFirst -lt 0 -or $appLast -le $appFirst){return $false}
    if($events[$appFirst].continue_status -cne '0x80010001' -or $events[$appLast].continue_status -cne '0x80010001' -or
       -not $events[$appFirst].continue_succeeded -or -not $events[$appLast].continue_succeeded){return $false}
    $handlerIndices=@()
    for($i=0;$i -lt $events.Count;$i++){
        if(($events[$i].PSObject.Properties.Name -contains 'handler_entry_observed') -and $events[$i].handler_entry_observed -eq $true){$handlerIndices+=,$i}
    }
    $stepIndices=@()
    for($i=0;$i -lt $events.Count;$i++){
        if(($events[$i].PSObject.Properties.Name -contains 'handler_continue_search_verified') -and $events[$i].handler_continue_search_verified -eq $true){$stepIndices+=,$i}
    }
    if($handlerIndices.Count -ne $ExpectedEntries -or $stepIndices.Count -ne $ExpectedEntries){return $false}
    $previous=$appFirst
    for($i=0;$i -lt $ExpectedEntries;$i++){
        if($handlerIndices[$i] -le $previous -or $stepIndices[$i] -le $handlerIndices[$i]){return $false}
        $previous=$stepIndices[$i]
    }
    return ($appLast -gt $previous)
}

$parentProcessId=[Diagnostics.Process]::GetCurrentProcess().Id
$native=New-NativeMethods
$baseImage=Read-C2B1Image
$baseImageMetadata=Read-C2CImageMetadata -DllPath $baseImage.Path -ExpectedRole 'single-frame'
if($baseImageMetadata.Sha256 -cne $baseImage.Sha256 -or
   $baseImageMetadata.HandlerRva -ne $baseImage.HandlerRva -or
   $baseImageMetadata.IatRva -ne $baseImage.IatRva){
    throw 'Raw C2C reparse of the C2B1-qualified image disagrees with its exact-head C2B1 evidence.'
}
$c2b2EvidencePath=Join-Path $repoRoot 'Build\NC3B\SEH4C2B2\c2b2-windows-raiseexception-evidence.json'
if(-not(Test-Path -LiteralPath $c2b2EvidencePath -PathType Leaf)){throw 'C2B.2 exact-head Windows evidence is missing.'}
$c2b2=Get-Content -LiteralPath $c2b2EvidencePath -Raw|ConvertFrom-Json
if($c2b2.source_commit -cne $sourceHead -or $c2b2.workflow_commit -cne $sourceHead -or
   $c2b2.result -cne 'PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED' -or
   $c2b2.failed -ne 0 -or $c2b2.passed -ne $c2b2.total -or
   $c2b2.handler_entry_observed -or $c2b2.catch_transfer_enabled -or $c2b2.cleanup_execution_enabled){
    throw 'C2B.2 exact-head parent evidence is not a clean qualified predecessor report.'
}
$recursiveImage=New-C2CRecursiveImage

$control=Invoke-C2CDebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $baseImageMetadata -ExpectedHandlerEntries 0 -NoRaiseChild
$controlDiskHash=(Get-FileHash -LiteralPath $baseImageMetadata.Path -Algorithm SHA256).Hash.ToLowerInvariant()
$controlModuleBase=[UInt64]::Parse($control.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$controlOwnerAddress=if($null -ne $control.marker){[UInt64]::Parse($control.marker.owner_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)}else{[UInt64]0}
$controlMarkerValid=$null -ne $control.marker -and
    $control.marker.dll_path -ceq [IO.Path]::GetFullPath($baseImageMetadata.Path) -and
    [UInt32]$control.marker.pid -eq $control.process_id -and
    [UInt64]::Parse($control.marker.module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -eq $controlModuleBase -and
    $controlOwnerAddress -ge $controlModuleBase -and $controlOwnerAddress -lt ($controlModuleBase+[UInt64]$baseImageMetadata.ImageSize) -and
    $control.marker.iat_target_hex -ceq $control.marker.kernel32_raiseexception_hex
Record-Result 'No-raise control loads the exact DLL, installs the child-memory HandlerRVA INT3, exits zero and observes zero handler entries' (
    $control.exit_seen -and $control.exit_code -eq '0x00000000' -and
    $control.target_module_matched -and $control.handler_patch_installed -and
    $control.handler_entry_count -eq 0 -and $control.single_step_count -eq 0 -and
    $control.application_exception_count -eq 0 -and $null -eq $control.first_chance -and
    $null -eq $control.last_chance -and $controlMarkerValid
)
Record-Result 'No-raise control verifies loaded owner export, path, IAT target and child process identity' $controlMarkerValid
Record-Result 'No-raise control does not mutate the on-disk DLL and leaves the parent debugger alive' (
    $controlDiskHash -ceq $baseImageMetadata.Sha256 -and
    [Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId
)

try {
    Write-Host 'C2C_SINGLE_FRAME_START'
    $single=Invoke-C2CDebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $baseImageMetadata -ExpectedHandlerEntries 1
}
catch {
    Write-Host ('C2C_SINGLE_FRAME_ERROR: '+$_.Exception.ToString())
    Write-Host ('C2C_SINGLE_FRAME_STACK: '+$_.ScriptStackTrace)
    Write-Host ('C2C_SINGLE_FRAME_POSITION: '+$_.InvocationInfo.PositionMessage)
    throw
}
$singleBase=[UInt64]::Parse($single.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$singleExpectedAddress=$singleBase+[UInt64]$baseImageMetadata.HandlerRva
$singleAddressValid=$singleExpectedAddress -eq [UInt64]::Parse($single.handler_address_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$singleModuleBase=[UInt64]::Parse($single.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$singleOwnerAddress=if($null -ne $single.marker){[UInt64]::Parse($single.marker.owner_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)}else{[UInt64]0}
$singleMarkerValid=$null -ne $single.marker -and [UInt32]$single.marker.pid -eq $single.process_id -and
    $single.marker.dll_path -ceq [IO.Path]::GetFullPath($baseImageMetadata.Path) -and
    [UInt32]$single.marker.worker_thread_id -eq $single.native_worker_thread_id -and
    $singleOwnerAddress -ge $singleModuleBase -and $singleOwnerAddress -lt ($singleModuleBase+[UInt64]$baseImageMetadata.ImageSize) -and
    $single.marker.iat_target_hex -ceq $single.marker.kernel32_raiseexception_hex
$singleExceptionValid=Test-C2CExceptionPair -Run $single -ExpectedEntries 1
Record-Result 'One actual generated EHANDLER owner frame produces one exact HandlerRVA entry, retires MOV EAX,1, and executes RET back to Windows' (
    $singleExceptionValid -and $singleAddressValid -and $single.handler_entry_count -eq 1 -and
    $single.single_step_count -eq 2 -and $single.instruction_step_count -eq 1 -and $single.handler_return_count -eq 1 -and $singleMarkerValid -and $single.native_worker_thread_id -eq $single.exception_thread_id
)
Record-Result 'Single-frame child verifies loaded owner export, path, PID, native worker and RaiseException IAT identity' $singleMarkerValid
Record-Result 'Single-frame dispatch consumes one exact HandlerRVA INT3, observes MOV and RET, and forwards the original exception both times' (
    @($single.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_entry_observed') -and $_.handler_entry_observed -eq $true -and $_.exception_address_hex -ceq $single.handler_address_hex -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded}).Count -eq 1 -and
    @($single.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'exception_code') -and $_.exception_code -ceq '0xE0530001' -and $_.continue_status -ceq '0x80010001' -and $_.continue_succeeded}).Count -eq 2 -and
    @($single.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_instruction_step_verified') -and $_.handler_instruction_step_verified -eq $true -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded}).Count -eq 1 -and
     @($single.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_continue_search_verified') -and $_.handler_continue_search_verified -eq $true -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded -and $_.context_snapshot.rsp -gt 0}).Count -eq 1
)

try {
    Write-Host 'C2C_MULTI_FRAME_START'
    $multi=Invoke-C2CDebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $recursiveImage -ExpectedHandlerEntries 2
}
catch {
    Write-Host ('C2C_MULTI_FRAME_ERROR: '+$_.Exception.ToString())
    Write-Host ('C2C_MULTI_FRAME_STACK: '+$_.ScriptStackTrace)
    Write-Host ('C2C_MULTI_FRAME_POSITION: '+$_.InvocationInfo.PositionMessage)
    throw
}
$multiBase=[UInt64]::Parse($multi.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$multiExpectedAddress=$multiBase+[UInt64]$recursiveImage.HandlerRva
$multiAddressValid=$multiExpectedAddress -eq [UInt64]::Parse($multi.handler_address_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$multiModuleBase=[UInt64]::Parse($multi.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
$multiOwnerAddress=if($null -ne $multi.marker){[UInt64]::Parse($multi.marker.owner_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)}else{[UInt64]0}
$multiMarkerValid=$null -ne $multi.marker -and [UInt32]$multi.marker.pid -eq $multi.process_id -and
    $multi.marker.dll_path -ceq [IO.Path]::GetFullPath($recursiveImage.Path) -and
    [UInt32]$multi.marker.worker_thread_id -eq $multi.native_worker_thread_id -and
    $multiOwnerAddress -ge $multiModuleBase -and $multiOwnerAddress -lt ($multiModuleBase+[UInt64]$recursiveImage.ImageSize) -and
    $multi.marker.iat_target_hex -ceq $multi.marker.kernel32_raiseexception_hex
$multiExceptionValid=Test-C2CExceptionPair -Run $multi -ExpectedEntries 2
Record-Result 'Two simultaneously active recursive EHANDLER frames each execute the exact personality leaf and return to Windows dispatcher search' (
    $multiExceptionValid -and $multiAddressValid -and $multi.handler_entry_count -eq 2 -and
    $multi.single_step_count -eq 4 -and $multi.instruction_step_count -eq 2 -and $multi.handler_return_count -eq 2 -and $multiMarkerValid -and $multi.native_worker_thread_id -eq $multi.exception_thread_id
)
Record-Result 'Recursive child verifies its distinct loaded owner export, path, PID, native worker and RaiseException IAT identity' $multiMarkerValid
Record-Result 'Recursive search order is original first chance, inner entry/MOV/RET, outer entry/MOV/RET, then last chance' (
    (Test-C2CExceptionPair -Run $multi -ExpectedEntries 2) -and
    @($multi.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_entry_observed') -and $_.handler_entry_observed -eq $true -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded}).Count -eq 2 -and
    @($multi.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_instruction_step_verified') -and $_.handler_instruction_step_verified -eq $true -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded -and $_.context_snapshot.rax -eq 1}).Count -eq 2 -and
     @($multi.debug_events|Where-Object {($_.PSObject.Properties.Name -contains 'handler_continue_search_verified') -and $_.handler_continue_search_verified -eq $true -and $_.continue_status -ceq '0x00010002' -and $_.continue_succeeded -and $_.context_snapshot.rax -eq 1}).Count -eq 2
)
Record-Result 'Recursive fixture carries exactly one compiler-ledger EHANDLER-owner self-call edge' ($recursiveImage.OwnerSelfCallCount -eq 1)
Record-Result 'Raw recursive PE independently validates EHANDLER, zero-scope SHAR_EH_DATA, HandlerRVA and exact C1 leaf' (
    $recursiveImage.HandlerDataSize -eq 32 -and $recursiveImage.HandlerScopeCount -eq 0 -and
    $recursiveImage.HandlerLeafBytesHex -ceq 'b801000000c3' -and
    $recursiveImage.HandlerLeafSha256 -ceq $baseImageMetadata.HandlerLeafSha256 -and
    $recursiveImage.HandlerRva -gt 0 -and $recursiveImage.ExceptionSize -gt 0
)
Record-Result 'C2C runtime breakpoint is a child-memory-only INT3 and original DLL files remain hash-identical' (
    $single.handler_patch_installed -and $multi.handler_patch_installed -and
    (Get-FileHash -LiteralPath $baseImageMetadata.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $baseImageMetadata.Sha256 -and
    (Get-FileHash -LiteralPath $recursiveImage.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $recursiveImage.Sha256
)
Record-Result 'The personality is called only by the Windows frame-based dispatcher, never by a direct function-pointer invocation' (
    $control.marker.owner_call_requested -eq $false -and
    $single.marker.owner_call_mechanism -ceq 'CREATE_THREAD_NATIVE_X64_ABI_TRAMPOLINE' -and
    $multi.marker.owner_call_mechanism -ceq 'CREATE_THREAD_NATIVE_X64_ABI_TRAMPOLINE' -and
    -not ((Get-Content -LiteralPath $PSCommandPath -Raw).Contains(('GetDelegateFor'+'FunctionPointer')))
)
Record-Result 'Initial system breakpoint was consumed once in no-raise, single-frame and recursive-frame children' (
    $control.initial_system_breakpoint_consumed -and $single.initial_system_breakpoint_consumed -and $multi.initial_system_breakpoint_consumed
)
Record-Result 'Parent debugger survives all three isolated child runs and every debug event has a successful continuation decision' (
    [Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId -and
    @($control.debug_events|Where-Object {-not $_.continue_succeeded}).Count -eq 0 -and
    @($single.debug_events|Where-Object {-not $_.continue_succeeded}).Count -eq 0 -and
    @($multi.debug_events|Where-Object {-not $_.continue_succeeded}).Count -eq 0
)

$report=[pscustomobject][ordered]@{
    schema_version=1;milestone='NC.3B.4C.2C';source_commit=$sourceHead;workflow_commit=$sourceHead
    platform='Windows';architecture='AMD64'
    passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed);assertions=@($script:assertions.ToArray())
    implementation_parent_commit='e124473d9d7402dd977ce30bf5192c56f3125cbd'
    c2b2_report_result=$c2b2.result;c2b2_report_head=$c2b2.source_commit
    c2b2_final_pe_sha256=$c2b2.c2b1_final_pe_sha256
    c2b1_base_pe_sha256=$baseImageMetadata.Sha256;c2c_recursive_pe_sha256=$recursiveImage.Sha256
    base_handler_data_size_bytes=$baseImageMetadata.HandlerDataSize;base_handler_scope_count=$baseImageMetadata.HandlerScopeCount
    recursive_handler_data_size_bytes=$recursiveImage.HandlerDataSize;recursive_handler_scope_count=$recursiveImage.HandlerScopeCount
    recursive_owner_self_call_count=$recursiveImage.OwnerSelfCallCount
    parent_process_id=$parentProcessId
    control_child_process_id=$control.process_id;single_child_process_id=$single.process_id;multi_child_process_id=$multi.process_id
    single_exception_thread_id=$single.exception_thread_id;multi_exception_thread_id=$multi.exception_thread_id
    single_native_worker_thread_id=$single.native_worker_thread_id;multi_native_worker_thread_id=$multi.native_worker_thread_id
    imported_dll='KERNEL32.dll';imported_symbol='RaiseException'
    base_iat_rva=('0x{0:X8}' -f $baseImageMetadata.IatRva);recursive_iat_rva=('0x{0:X8}' -f $recursiveImage.IatRva)
    base_handler_rva=('0x{0:X8}' -f $baseImageMetadata.HandlerRva);recursive_handler_rva=('0x{0:X8}' -f $recursiveImage.HandlerRva)
    personality_leaf_bytes_hex=$baseImageMetadata.HandlerLeafBytesHex
    personality_leaf_sha256=$baseImageMetadata.HandlerLeafSha256
    handler_data_sha256=$baseImageMetadata.HandlerDataSha256
    handler_breakpoint_byte='0xCC';handler_original_entry_byte='0xB8'
    debugger_context_architecture='AMD64';debugger_context_size=1232;debugger_context_alignment=16
    handler_return_value_eax=1;handler_return_semantics='ExceptionContinueSearch'
    no_raise_handler_entries=$control.handler_entry_count
    single_frame_handler_entries=$single.handler_entry_count
    single_frame_instruction_steps=$single.instruction_step_count
    single_frame_single_steps=$single.single_step_count
    single_frame_continue_search_returns=$single.handler_return_count
    multi_frame_handler_entries=$multi.handler_entry_count
    multi_frame_instruction_steps=$multi.instruction_step_count
    multi_frame_single_steps=$multi.single_step_count
    multi_frame_continue_search_returns=$multi.handler_return_count
    no_raise_child_exit_code=$control.exit_code;single_child_exit_code=$single.exit_code;multi_child_exit_code=$multi.exit_code
    no_raise_target_module_base_hex=$control.target_module_base_hex
    single_target_module_base_hex=$single.target_module_base_hex
    multi_target_module_base_hex=$multi.target_module_base_hex
    no_raise_module_identity_verified=$controlMarkerValid
    single_module_identity_verified=$singleMarkerValid
    multi_module_identity_verified=$multiMarkerValid
    single_handler_address_hex=$single.handler_address_hex;multi_handler_address_hex=$multi.handler_address_hex
    single_first_chance=$single.first_chance;single_last_chance=$single.last_chance
    multi_first_chance=$multi.first_chance;multi_last_chance=$multi.last_chance
    control_debug_events=@($control.debug_events);single_debug_events=@($single.debug_events);multi_debug_events=@($multi.debug_events)
    on_disk_pe_modified=$false;runtime_child_memory_patch_only=$true;direct_personality_call_used=$false
    handler_entry_observed=$true;dispatcher_invocation_enabled=$true;native_dispatch_enabled=$true
    test_fixture_only_dispatch_enabled=$true;production_dispatch_enabled=$false
    catch_transfer_enabled=$false;cleanup_execution_enabled=$false;cpuid_executed=$false;xgetbv_executed=$false
    result=if($script:failed -eq 0){'PASS_C2C_WINDOWS_HANDLER_ENTRY'}else{'FAIL_C2C_WINDOWS_HANDLER_ENTRY'}
}
[IO.File]::WriteAllText($parentReportPath,($report|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
Write-Host ("C2C Windows EHANDLER entry: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
Write-Host "Evidence: $parentReportPath"
if($script:failed -ne 0){throw 'C2C Windows HandlerRVA entry qualification failed.'}
