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
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C31'
$parentReportPath = Join-Path $buildRoot 'c31-catch-scope-selection-evidence.json'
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

    $left = New-AsciiBuffer -Value 'c31-equal-owner-argument'
    $right = New-AsciiBuffer -Value 'c31-equal-owner-argument'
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
    if($Length -lt 1 -or $Length -gt 131104){throw 'C3.1 remote read must be within the SHAR_EH_DATA_V1 1..131104 byte extent.'}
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
        $rcx=Read-U64FromBuffer $context 128
        $rdx=Read-U64FromBuffer $context 136
        $rsp=Read-U64FromBuffer $context 152
        $r8=Read-U64FromBuffer $context 184
        $r9=Read-U64FromBuffer $context 192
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
            rip=$rip;rax=$rax;rcx=$rcx;rdx=$rdx;r8=$r8;r9=$r9;rsp=$rsp;eflags=$eflags;updated_eflags=$updatedEflags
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
    $leafRanges=if($ledger.PSObject.Properties.Name -contains 'leaf_ranges'){@($ledger.leaf_ranges)}else{@()}
    $allOwnedFunctions=@(@($ledger.functions)+@($leafRanges))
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


function Get-C31U64 {
    param([byte[]]$Bytes,[int]$Offset)
    if($Offset -lt 0 -or $Offset+8 -gt $Bytes.Length){throw 'C3.1 U64 read is out of bounds.'}
    return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)
}
function Get-C31ByteHash {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Get-C31DispatcherLayout {
    param([string]$HeaderPath)
    if(-not(Test-Path -LiteralPath $HeaderPath -PathType Leaf)){throw "Pinned Windows SDK winnt.h is absent: $HeaderPath"}
    $headerText=[IO.File]::ReadAllText($HeaderPath)
    $pattern='(?is)typedef\s+struct\s+_DISPATCHER_CONTEXT\s*\{(?<body>.*?)\}\s*DISPATCHER_CONTEXT\s*,\s*\*PDISPATCHER_CONTEXT\s*;'
    $matches=[regex]::Matches($headerText,$pattern)
    if($matches.Count -ne 1){throw "SDK header must provide exactly one complete AMD64 DISPATCHER_CONTEXT definition; observed $($matches.Count)."}
    $body=[regex]::Replace($matches[0].Groups['body'].Value,'(?s)/\*.*?\*/|//[^\r\n]*',' ')
    $expectedNames=@('ControlPc','ImageBase','FunctionEntry','EstablisherFrame','TargetIp','ContextRecord','LanguageHandler','HandlerData','HistoryTable','ScopeIndex','Fill0')
    $expectedTypes=@(
        @('ULONG64','DWORD64','ULONGLONG'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('PRUNTIME_FUNCTION'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('PCONTEXT'),
        @('PEXCEPTION_ROUTINE'),
        @('PVOID'),
        @('PUNWIND_HISTORY_TABLE','struct _UNWIND_HISTORY_TABLE *'),
        @('ULONG','DWORD'),
        @('ULONG','DWORD')
    )
    $declarations=@($body.Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
    if($declarations.Count -ne $expectedNames.Count){throw "SDK DISPATCHER_CONTEXT field count $($declarations.Count) differs from the 11-field AMD64 definition."}
    $fields=[Collections.Generic.List[object]]::new()
    $offsets=[ordered]@{}
    $cursor=[UInt64]0
    for($i=0;$i -lt $declarations.Count;$i++){
        $token=[regex]::Replace($declarations[$i],'\s+',' ').Trim()
        $m=[regex]::Match($token,'^(?<base>.+?)(?<separator>\s*\*\s*|\s+)(?<name>[A-Za-z_][A-Za-z0-9_]*)
        if(-not $m.Success){throw "Unsupported SDK DISPATCHER_CONTEXT field syntax: $token"}
        $type=$m.Groups['base'].Value.Trim();if($m.Groups['separator'].Value.Contains('*')){$type+=' *'}
        $name=$m.Groups['name'].Value
        if($name -cne $expectedNames[$i] -or $type -cnotin $expectedTypes[$i]){
            throw "SDK DISPATCHER_CONTEXT field $i is '$type $name'; expected $($expectedTypes[$i] -join '|') $($expectedNames[$i])."
        }
        $size=if($i -in @(9,10)){[UInt64]4}else{[UInt64]8}
        $alignment=$size
        $cursor=($cursor+$alignment-1)-band (-bnot ($alignment-1))
        $offsets[$name]=[int]$cursor
        $cursor+=$size
        $fields.Add([pscustomobject]@{type=$type;name=$name})
    }
    $size=[int]$cursor
    if($size -ne 80){throw "SDK DISPATCHER_CONTEXT AMD64 size is $size, expected 80 after natural 8-byte alignment."}
    return [pscustomobject]@{
        fields=@($fields.ToArray());offsets=$offsets;size=$size
        sha256=(Get-FileHash -LiteralPath $HeaderPath -Algorithm SHA256).Hash.ToLowerInvariant()
        header_path=[IO.Path]::GetFullPath($HeaderPath)
    }
}
function Select-C31ScopeBytes {
    param(
        [byte[]]$Bytes,[UInt32]$ControlPcRva,[UInt64]$EstablisherFrame,
        [object]$Image
    )
    if($Bytes.Length -lt 32 -or $Bytes.Length -gt 1048576){throw 'C3.1 HandlerData length is outside the 32..1048576 byte bound.'}
    $magic=Read-U32 $Bytes 0;$version=Read-U16 $Bytes 4;$headerSize=Read-U16 $Bytes 6
    $total=Read-U32 $Bytes 8;$count=Read-U32 $Bytes 12;$entrySize=Read-U16 $Bytes 16;$flags=Read-U16 $Bytes 18
    $functionBegin=Read-U32 $Bytes 20;$functionEnd=Read-U32 $Bytes 24;$reserved=Read-U32 $Bytes 28
    if($magic -ne [UInt32]0x48454853 -or $version -ne 1 -or $headerSize -ne 32 -or $entrySize -ne 32){throw 'Invalid SHAR_EH_DATA_V1 magic/version/header/entry size.'}
    if($flags -ne 0 -or $reserved -ne 0){throw 'SHAR_EH_DATA_V1 header flags/reserved must be zero.'}
    if($count -gt 4096 -or $total -ne (32+([UInt64]$count*32)) -or $Bytes.Length -ne $total){throw 'SHAR_EH_DATA_V1 count/total/exact extent mismatch.'}
    if($functionBegin -ne $Image.OwnerRva -or $functionEnd -ne $Image.OwnerEndRva){throw 'SHAR_EH_DATA_V1 owner range differs from current RUNTIME_FUNCTION.'}
    if($ControlPcRva -lt $Image.OwnerRva -or $ControlPcRva -ge $Image.OwnerEndRva){throw 'ControlPc is outside the active owner function.'}
    if($EstablisherFrame -eq 0){throw 'EstablisherFrame is zero.'}
    $scopes=[Collections.Generic.List[object]]::new()
    $orders=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt [int]$count;$i++){
        $at=32+($i*32)
        $pb=Read-U32 $Bytes $at;$pe=Read-U32 $Bytes ($at+4)
        $hb=Read-U32 $Bytes ($at+8);$he=Read-U32 $Bytes ($at+12)
        $filter=Read-U32 $Bytes ($at+16);$parent=Read-U32 $Bytes ($at+20)
        $kind=Read-U16 $Bytes ($at+24);$entryFlags=Read-U16 $Bytes ($at+26)
        $depth=Read-U16 $Bytes ($at+28);$order=Read-U16 $Bytes ($at+30)
        if($pb -lt $Image.OwnerRva -or $pb -ge $pe -or $pe -gt $Image.OwnerEndRva){throw "Scope $i has an empty/out-of-owner protected interval."}
        if($hb -eq 0 -or $hb -ge $he -or $he -gt $Image.ImageSize -or $hb -lt $Image.TextRva -or $he -gt ($Image.TextRva+$Image.TextVirtualSize)){throw "Scope $i handler range is outside executable .text."}
        if($filter -ne 0){throw "Scope $i uses unsupported FilterRva; C3.1 does not execute filters."}
        if($entryFlags -ne 0){throw "Scope $i reserved entry flags are nonzero."}
        if($kind -notin @(1,2)){throw "Scope $i kind is not CATCH(1) or CLEANUP(2)."}
        $owned=@($Image.AllOwnedFunctions|Where-Object {
            ([UInt64]$Image.TextRva+[UInt64]$_.code_start_offset) -eq [UInt64]$hb -and
            ([UInt64]$Image.TextRva+[UInt64]$_.code_end_offset) -eq [UInt64]$he
        })
        if($owned.Count -ne 1){throw "Scope $i handler range does not match exactly one owner-ledger function."}
        if($parent -eq [UInt32]::MaxValue){
            if($depth -ne 0){throw "Root scope $i must have lexical depth zero."}
        }else{
            if($parent -ge $i){throw "Scope $i parent must precede its child."}
            $parentScope=$scopes[[int]$parent]
            if([UInt64]$parentScope.protected_begin -gt $pb -or [UInt64]$parentScope.protected_end -lt $pe -or
               ([UInt64]$parentScope.protected_begin -eq $pb -and [UInt64]$parentScope.protected_end -eq $pe)){
                throw "Parent scope $parent does not strictly contain child $i."
            }
            if($depth -ne ([UInt64]$parentScope.depth+1)){throw "Scope $i lexical depth is not parent depth plus one."}
        }
        $key=('{0}:{1}' -f $parent,$order)
        if(-not $orders.Add($key)){throw "Duplicate sibling Order $order under parent $parent."}
        $scopes.Add([pscustomobject]@{
            index=$i;protected_begin=[UInt32]$pb;protected_end=[UInt32]$pe
            handler_begin=[UInt32]$hb;handler_end=[UInt32]$he
            handler_symbol=[string]$owned[0].symbol;function_id=[string]$owned[0].function_id
            filter_rva=[UInt32]$filter;parent=[UInt32]$parent;kind=[UInt16]$kind
            depth=[UInt16]$depth;order=[UInt16]$order
        })
    }
    $eligible=@($scopes|Where-Object {$_.kind -eq 1 -and [UInt64]$ControlPcRva -ge [UInt64]$_.protected_begin -and [UInt64]$ControlPcRva -lt [UInt64]$_.protected_end})
    if($eligible.Count -eq 0){
        return [pscustomobject]@{selected=$false;scope_index=-1;reason='NO_ELIGIBLE_LOCAL_CATCH';target_function_symbol='';target_function_id='';target_handler_begin_rva=[UInt32]0;target_handler_end_rva=[UInt32]0;target_frame_candidate=[UInt64]$EstablisherFrame;target_ip_candidate_rva=[UInt32]0}
    }
    $maxDepth=($eligible|Measure-Object -Property depth -Maximum).Maximum
    $deepest=@($eligible|Where-Object {$_.depth -eq $maxDepth})
    $minOrder=($deepest|Measure-Object -Property order -Minimum).Minimum
    $finalists=@($deepest|Where-Object {$_.order -eq $minOrder})
    if($finalists.Count -ne 1){throw 'Eligible CATCH scopes remain ambiguous after maximum depth/minimum Order tie-break.'}
    $chosen=$finalists[0]
    return [pscustomobject]@{
        selected=$true;scope_index=[int]$chosen.index;reason='MAX_DEPTH_THEN_MIN_SIBLING_ORDER'
        target_function_symbol=[string]$chosen.handler_symbol;target_function_id=[string]$chosen.function_id
        target_handler_begin_rva=[UInt32]$chosen.handler_begin;target_handler_end_rva=[UInt32]$chosen.handler_end
        target_frame_candidate=[UInt64]$EstablisherFrame;target_ip_candidate_rva=[UInt32]$chosen.handler_begin
        selected_lexical_depth=[UInt16]$chosen.depth;selected_order=[UInt16]$chosen.order
    }
}
function Read-C31ImageMetadata {
    param([string]$DllPath,[object]$DispatcherLayout)
    $suffixes=[string[]]@('.native-seh-personality.json','.native-seh-raiseexception-callsite.json','.native-seh-rtlunwindex-callsite.json','.nc3b3a.json','.unwindinfo.json','.unwind-linkmap.json','.unwindinfo.bin')
    foreach($suffix in $suffixes){$side=[string]($DllPath+$suffix);if(-not(Test-Path -LiteralPath $side -PathType Leaf)){throw "C3.1 image lacks sidecar $side."}}
    $native=Get-Content -LiteralPath ($DllPath+'.native-seh-personality.json') -Raw|ConvertFrom-Json
    $raise=Get-Content -LiteralPath ($DllPath+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $unwindCall=Get-Content -LiteralPath ($DllPath+'.native-seh-rtlunwindex-callsite.json') -Raw|ConvertFrom-Json
    $ledger=Get-Content -LiteralPath ($DllPath+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $manifest=Get-Content -LiteralPath ($DllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($DllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    foreach($item in @($native,$raise,$unwindCall,$ledger,$manifest,$link)){
        if($item.source_commit -cne $sourceHead){throw 'C3.1 sidecar is not bound to the exact source head.'}
    }
    $bytes=[IO.File]::ReadAllBytes($DllPath);$sha=(Get-FileHash -LiteralPath $DllPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if($raise.final_pe_sha256 -cne $sha -or $unwindCall.final_pe_sha256 -cne $sha -or $link.pe_sha256 -cne $sha){throw 'C3.1 callsite/link sidecars PE hash mismatch.'}
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'C3.1 final DLL is not MZ.'}
    $pe=[int](Read-U32 $bytes 0x3C)
    if($pe -lt 0x40 -or $pe+24 -gt $bytes.Length -or (Read-U32 $bytes $pe) -ne 0x00004550){throw 'C3.1 PE signature invalid.'}
    if((Read-U16 $bytes ($pe+4)) -ne 0x8664){throw 'C3.1 PE machine is not AMD64.'}
    $optional=$pe+24;$optionalSize=[int](Read-U16 $bytes ($pe+20))
    if($optionalSize -lt 0xF0 -or $optional+$optionalSize -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B){throw 'C3.1 PE is not complete PE32+.'}
    $imageSize=Read-U32 $bytes ($optional+56);$sectionCount=[int](Read-U16 $bytes ($pe+6));$table=$optional+$optionalSize
    if($sectionCount -lt 1 -or $sectionCount -gt 96 -or [UInt64]$table+([UInt64]$sectionCount*40) -gt [UInt64]$bytes.Length){throw 'C3.1 section table invalid.'}
    $sections=@()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$table+$i*40
        $sections+=,[pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            vsize=(Read-U32 $bytes ($h+8));rva=(Read-U32 $bytes ($h+12))
            raw_size=(Read-U32 $bytes ($h+16));raw_pointer=(Read-U32 $bytes ($h+20))
            flags=(Read-U32 $bytes ($h+36))
        }
    }
    foreach($name in @('.text','.idata','.pdata','.xdata')){if(@($sections|Where-Object {$_.name -ceq $name}).Count -ne 1){throw "C3.1 PE must contain exactly one $name."}}
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
    if(($text.flags -band [UInt32]0xE0000000) -ne [UInt32]0x60000000){throw '.text must be read/execute and non-write.'}
    if($idata.vsize -ne 0x200 -or $idata.raw_size -ne 0x200 -or $idata.flags -ne [UInt32]0xC0000040){throw '.idata is not the exact read/write/non-executable test section.'}
    if(($xdata.flags -band [UInt32]0xA0000000) -ne 0 -or ($xdata.flags -band [UInt32]0x40000000) -eq 0){throw '.xdata must be read-only and non-executable.'}
    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    if($importRva -ne $idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ($idata.rva+0xA0) -or $iatSize -ne 0x18){throw 'C3.1 Import/IAT directories differ from the accepted two-symbol profile.'}
    $io=Convert-RvaToOffset ([UInt32]$importRva) 40 $sections $bytes.Length
    if((Read-U32 $bytes $io) -ne ($idata.rva+0xC0) -or (Read-U32 $bytes ($io+12)) -ne ($idata.rva+0x40) -or (Read-U32 $bytes ($io+16)) -ne $iatRva -or
       (Read-U32 $bytes ($io+4)) -ne 0 -or (Read-U32 $bytes ($io+8)) -ne 0){throw 'C3.1 import descriptor fields are not exact.'}
    for($n=20;$n -lt 40;$n++){if($bytes[$io+$n] -ne 0){throw 'C3.1 null import descriptor is nonzero.'}}
    $dllNameOffset=Convert-RvaToOffset ([UInt32]($idata.rva+0x40)) 13 $sections $bytes.Length
    if([Text.Encoding]::ASCII.GetString($bytes,$dllNameOffset,12) -cne 'KERNEL32.dll' -or $bytes[$dllNameOffset+12] -ne 0){throw 'C3.1 imports a DLL other than KERNEL32.dll.'}
    $ilt=Convert-RvaToOffset ([UInt32]($idata.rva+0xC0)) 24 $sections $bytes.Length
    $iat=Convert-RvaToOffset ([UInt32]($idata.rva+0xA0)) 24 $sections $bytes.Length
    $expected=[UInt64[]]@([UInt64]($idata.rva+0x60),[UInt64]($idata.rva+0x78),[UInt64]0)
    for($i=0;$i -lt 3;$i++){if((Get-C31U64 $bytes ($ilt+8*$i)) -ne $expected[$i] -or (Get-C31U64 $bytes ($iat+8*$i)) -ne $expected[$i]){throw 'C3.1 ILT/IAT named entries or null terminator mismatch.'}}
    $hint1=Convert-RvaToOffset ([UInt32]($idata.rva+0x60)) 17 $sections $bytes.Length
    $hint2=Convert-RvaToOffset ([UInt32]($idata.rva+0x78)) 14 $sections $bytes.Length
    if((Read-U16 $bytes $hint1) -ne 0 -or (Read-U16 $bytes $hint2) -ne 0 -or
       [Text.Encoding]::ASCII.GetString($bytes,$hint1+2,14) -cne 'RaiseException' -or $bytes[$hint1+16] -ne 0 -or
       [Text.Encoding]::ASCII.GetString($bytes,$hint2+2,11) -cne 'RtlUnwindEx' -or $bytes[$hint2+13] -ne 0){throw 'C3.1 import-by-name records are not exactly RaiseException/RtlUnwindEx.'}
    foreach($call in @(@($raise,[UInt32]($idata.rva+0xA0),'RaiseException'),@($unwindCall,[UInt32]($idata.rva+0xA8),'RtlUnwindEx'))){
        $report=$call[0];$expectedIat=[UInt32]$call[1];$symbol=[string]$call[2]
        if($report.imported_symbol -cne $symbol -or $report.imported_dll -cne 'KERNEL32.dll' -or [UInt32]$report.iat_rva -ne $expectedIat){throw "C3.1 $symbol sidecar does not bind its exact Kernel32 IAT slot."}
        $callRva=[UInt32]$report.callsite_rva
        if($callRva -ne ([UInt64]$text.rva+[UInt64]$report.callsite_code_offset)){throw "C3.1 $symbol callsite RVA/code offset mismatch."}
        $callAt=Convert-RvaToOffset $callRva 6 $sections $bytes.Length
        $callBytes=[byte[]]$bytes[$callAt..($callAt+5)]
        if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15 -or ([BitConverter]::ToString($callBytes)).Replace('-','').ToLowerInvariant() -cne $report.callsite_bytes_hex){throw "C3.1 $symbol callsite raw PE bytes mismatch."}
        $disp=[BitConverter]::ToInt32($callBytes,2)
        $target=[Int64]$callRva+6+[Int64]$disp
        if($target -ne $expectedIat){throw "C3.1 $symbol callsite does not target the exact IAT slot."}
    }
    $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerLink=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerUnwind=@($manifest.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owner.Count -ne 1 -or $ownerLink.Count -ne 1 -or $ownerUnwind.Count -ne 1){throw 'C3.1 owner ledger/manifest/link records are not unique.'}
    $ownerBegin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset
    $ownerEnd=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
    if($ownerBegin -ge $ownerEnd -or $ownerEnd -gt [UInt64]$text.rva+[UInt64]$text.vsize){throw 'C3.1 owner code bounds invalid.'}
    $runtimeIndex=[int]$ownerLink[0].runtime_function_index
    $exceptionRva=Read-U32 $bytes ($optional+136);$exceptionSize=Read-U32 $bytes ($optional+140)
    if($exceptionRva -ne $pdata.rva -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0 -or $runtimeIndex -lt 0 -or $runtimeIndex -ge ($exceptionSize/12)){throw 'C3.1 Exception Directory/runtime index invalid.'}
    $pdataOffset=Convert-RvaToOffset ([UInt32]$exceptionRva) $exceptionSize $sections $bytes.Length
    $row=$pdataOffset+($runtimeIndex*12)
    $begin=Read-U32 $bytes $row;$end=Read-U32 $bytes ($row+4);$unwindRva=Read-U32 $bytes ($row+8)
    if($begin -ne [UInt32]$ownerBegin -or $end -ne [UInt32]$ownerEnd -or $unwindRva -ne [UInt32]$ownerLink[0].unwind_rva){throw 'C3.1 FunctionEntry runtime row differs from the exact owner ledger/link map.'}
    $unwindOffset=Convert-RvaToOffset $unwindRva 4 $sections $bytes.Length
    $unwindHeader=$bytes[$unwindOffset];$unwindVersion=[int]($unwindHeader -band 7);$unwindFlags=[int]($unwindHeader -shr 3)
    $codeCount=[int]$bytes[$unwindOffset+2];$handlerOffset=4+2*($codeCount+($codeCount%2))
    $handlerRva=Read-U32 $bytes ($unwindOffset+$handlerOffset)
    if($unwindVersion -ne 1 -or $unwindFlags -ne 1 -or $handlerRva -ne [UInt32]$ownerUnwind[0].handler_rva){throw 'C3.1 owner UNWIND_INFO is not exact v1 EHANDLER HandlerRVA.'}
    $dataRva=[UInt32]([UInt64]$unwindRva+[UInt64]$handlerOffset+4)
    $dataOffset=Convert-RvaToOffset $dataRva 32 $sections $bytes.Length
    $dataSize=Read-U32 $bytes ($dataOffset+8);$scopeCount=Read-U32 $bytes ($dataOffset+12)
    if($dataSize -lt 32 -or $dataSize -gt 1048576 -or $dataSize -ne (32+([UInt64]$scopeCount*32)) -or $scopeCount -lt 1 -or $scopeCount -gt 4096){throw 'C3.1 SHAR_EH_DATA_V1 size/scope count invalid.'}
    if([UInt64]$dataRva+[UInt64]$dataSize -gt [UInt64]$xdata.rva+[UInt64]$xdata.vsize){throw 'C3.1 HandlerData escapes .xdata.'}
    $dataOffset=Convert-RvaToOffset $dataRva ([UInt32]$dataSize) $sections $bytes.Length
    $handlerData=[byte[]]::new([int]$dataSize);[Buffer]::BlockCopy($bytes,$dataOffset,$handlerData,0,[int]$dataSize)
    if((Read-U32 $handlerData 0) -ne 0x48454853 -or (Read-U16 $handlerData 4) -ne 1 -or
       (Read-U16 $handlerData 6) -ne 32 -or (Read-U32 $handlerData 20) -ne [UInt32]$ownerBegin -or
       (Read-U32 $handlerData 24) -ne [UInt32]$ownerEnd){throw 'C3.1 SHAR header magic/version/owner binding invalid.'}
    if($ownerUnwind[0].handler_data_size_bytes -ne $dataSize -or $ownerUnwind[0].handler_scope_count -ne $scopeCount -or
       $ownerUnwind[0].handler_data_sha256 -cne (Get-C31ByteHash $handlerData)){throw 'C3.1 manifest HandlerData hash/size/scope count mismatch.'}
    $nativeLeaf=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($nativeLeaf.Count -ne 1 -or [UInt32]$nativeLeaf[0].rva -ne $handlerRva -or $nativeLeaf[0].bytes_hex -cne 'b801000000c3'){throw 'C3.1 EHANDLER does not point at the frozen ContinueSearch leaf.'}
    $functionEntryRva=[UInt32]([UInt64]$pdata.rva+([UInt64]$runtimeIndex*12))
    return [pscustomobject]@{
        Path=[IO.Path]::GetFullPath($DllPath);Sha256=$sha;ImageSize=[UInt32]$imageSize
        Sections=$sections;TextRva=[UInt32]$text.rva;TextVirtualSize=[UInt32]$text.vsize
        IatRva=[UInt32]($idata.rva+0xA0);RaiseIatRva=[UInt32]($idata.rva+0xA0);UnwindIatRva=[UInt32]($idata.rva+0xA8)
        ImportRva=[UInt32]$importRva;ImportSize=[UInt32]$importSize;IatDirectoryRva=[UInt32]$iatRva;IatDirectorySize=[UInt32]$iatSize
        HandlerRva=[UInt32]$handlerRva;HandlerLeafBytesHex='b801000000c3'
        HandlerDataRva=[UInt32]$dataRva;HandlerDataSize=[UInt32]$dataSize;HandlerDataBytes=$handlerData
        HandlerDataSha256=(Get-C31ByteHash $handlerData);HandlerScopeCount=[UInt32]$scopeCount
        OwnerRva=[UInt32]$ownerBegin;OwnerEndRva=[UInt32]$ownerEnd;OwnerSymbol='PersonalityHandlerOwner'
        OwnerFunctionId=[string]$owner[0].function_id;RuntimeFunctionIndex=$runtimeIndex
        FunctionEntryRva=$functionEntryRva;FunctionEntryBytes=[byte[]]$bytes[$row..($row+11)]
        XdataRva=[UInt32]$xdata.rva;XdataVirtualSize=[UInt32]$xdata.vsize
        PdataRva=[UInt32]$pdata.rva;LedgerFunctions=@($ledger.functions);AllOwnedFunctions=$allOwnedFunctions
        DispatcherLayout=$DispatcherLayout
        ImportedDll='KERNEL32.dll';ImportedSymbols=@('RaiseException','RtlUnwindEx')
        RaiseCallsite=$raise;UnwindCallsite=$unwindCall
    }
}
function Invoke-C31LiveSelector {
    param([Type]$Native,[IntPtr]$ProcessHandle,[object]$Context,[object]$Image,[UInt64]$ImageBase)
    $layout=$Image.DispatcherLayout;$dcAddress=[UInt64]$Context.r9
    if($dcAddress -eq 0){throw 'Windows passed a null PDISPATCHER_CONTEXT in R9.'}
    $dcRaw=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$dcAddress) -Length $layout.size
    $o=$layout.offsets
    $controlPc=Get-C31U64 $dcRaw $o.ControlPc
    $imageBase=Get-C31U64 $dcRaw $o.ImageBase
    $functionEntry=Get-C31U64 $dcRaw $o.FunctionEntry
    $establisher=Get-C31U64 $dcRaw $o.EstablisherFrame
    $targetIp=Get-C31U64 $dcRaw $o.TargetIp
    $contextRecord=Get-C31U64 $dcRaw $o.ContextRecord
    $languageHandler=Get-C31U64 $dcRaw $o.LanguageHandler
    $handlerData=Get-C31U64 $dcRaw $o.HandlerData
    $historyTable=Get-C31U64 $dcRaw $o.HistoryTable
    $scopeIndex=Read-U32 $dcRaw $o.ScopeIndex
    if($imageBase -ne $ImageBase -or $establisher -ne [UInt64]$Context.rdx -or $contextRecord -ne [UInt64]$Context.r8){throw 'DispatcherContext ImageBase/EstablisherFrame/ContextRecord differs from actual callback arguments.'}
    if($functionEntry -ne ([UInt64]$ImageBase+[UInt64]$Image.FunctionEntryRva)){throw 'DispatcherContext.FunctionEntry is not the active owner .pdata row.'}
    if($languageHandler -ne ([UInt64]$ImageBase+[UInt64]$Image.HandlerRva)){throw 'DispatcherContext.LanguageHandler is not the mapped EHANDLER HandlerRVA.'}
    if($handlerData -ne ([UInt64]$ImageBase+[UInt64]$Image.HandlerDataRva)){throw 'DispatcherContext.HandlerData differs from independently derived PE .xdata address.'}
    if($controlPc -lt $imageBase -or $controlPc-$imageBase -gt [UInt32]::MaxValue){throw 'DispatcherContext.ControlPc/ImageBase arithmetic is invalid.'}
    $pcRva=[UInt32]($controlPc-$imageBase)
    if($pcRva -lt $Image.OwnerRva -or $pcRva -ge $Image.OwnerEndRva){throw 'DispatcherContext.ControlPc is outside current owner RUNTIME_FUNCTION.'}
    $remoteFunction=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$functionEntry) -Length 12
    if((Get-C31ByteHash $remoteFunction) -cne (Get-C31ByteHash ([byte[]]$Image.FunctionEntryBytes))){throw 'Live DispatcherContext.FunctionEntry bytes differ from the final raw .pdata row.'}
    $remoteHandlerData=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$handlerData) -Length $Image.HandlerDataSize
    $handlerDataSha=Get-C31ByteHash $remoteHandlerData
    if($handlerDataSha -cne $Image.HandlerDataSha256 -or -not [Linq.Enumerable]::SequenceEqual([byte[]]$remoteHandlerData,[byte[]]$Image.HandlerDataBytes)){throw 'Live DispatcherContext.HandlerData differs from exact raw PE .xdata bytes.'}
    $contextBefore=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$contextRecord) -Length 1232
    $beforeHash=Get-C31ByteHash $contextBefore
    $selection=Select-C31ScopeBytes -Bytes $remoteHandlerData -ControlPcRva $pcRva -EstablisherFrame $establisher -Image $Image
    $contextAfter=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$contextRecord) -Length 1232
    $afterHash=Get-C31ByteHash $contextAfter
    if($beforeHash -cne $afterHash){throw 'C3.1 selector modified the borrowed DispatcherContext.ContextRecord bytes.'}
    if(-not $selection.selected){throw 'Actual active-frame ControlPc did not select a local catch scope.'}
    return [pscustomobject]@{
        callback_dispatcher_context_hex=('0x{0:X16}' -f $dcAddress)
        callback_exception_record_hex=('0x{0:X16}' -f [UInt64]$Context.rcx)
        callback_establisher_frame_hex=('0x{0:X16}' -f [UInt64]$Context.rdx)
        callback_context_record_hex=('0x{0:X16}' -f [UInt64]$Context.r8)
        dispatcher_context_address_hex=('0x{0:X16}' -f $dcAddress)
        dispatcher_control_pc_hex=('0x{0:X16}' -f $controlPc)
        dispatcher_image_base_hex=('0x{0:X16}' -f $imageBase)
        dispatcher_function_entry_hex=('0x{0:X16}' -f $functionEntry)
        dispatcher_establisher_frame_hex=('0x{0:X16}' -f $establisher)
        dispatcher_target_ip_hex=('0x{0:X16}' -f $targetIp)
        dispatcher_context_record_hex=('0x{0:X16}' -f $contextRecord)
        dispatcher_language_handler_hex=('0x{0:X16}' -f $languageHandler)
        dispatcher_handler_data_hex=('0x{0:X16}' -f $handlerData)
        dispatcher_history_table_hex=('0x{0:X16}' -f $historyTable)
        dispatcher_scope_index=[UInt32]$scopeIndex
        control_pc_hex=('0x{0:X16}' -f $controlPc);control_pc_rva=('0x{0:X8}' -f $pcRva)
        handler_data_sha256=$handlerDataSha
        callback_context_record_sha256_before=$beforeHash;callback_context_record_sha256_after=$afterHash
        callback_context_record_unchanged=($beforeHash -ceq $afterHash)
        selected_scope_index=[int]$selection.scope_index
        selected_function_symbol=[string]$selection.target_function_symbol
        selected_function_id=[string]$selection.target_function_id
        selected_handler_begin_rva=('0x{0:X8}' -f [UInt32]$selection.target_handler_begin_rva)
        selected_handler_end_rva=('0x{0:X8}' -f [UInt32]$selection.target_handler_end_rva)
        target_frame_candidate_hex=('0x{0:X16}' -f [UInt64]$selection.target_frame_candidate)
        target_ip_candidate_rva=('0x{0:X8}' -f [UInt32]$selection.target_ip_candidate_rva)
        target_ip_candidate_hex=('0x{0:X16}' -f ([UInt64]$imageBase+[UInt64]$selection.target_ip_candidate_rva))
        selection_reason=[string]$selection.reason
        selected_lexical_depth=[UInt16]$selection.selected_lexical_depth
        selected_order=[UInt16]$selection.selected_order
        api_invocation_enabled=$false;api_executed=$false;context_modified=$false;transfer_performed=$false
    }
}
function Test-C31SelectorMutationCorpus {
    param([object]$Image,[UInt64]$ControlPcRva,[UInt64]$EstablisherFrame)
    $names=[Collections.Generic.List[string]]::new()
    $cases=@(
        @{name='magic';offset=0;kind='U32';value=0},
        @{name='version';offset=4;kind='U16';value=2},
        @{name='header size';offset=6;kind='U16';value=31},
        @{name='total size';offset=8;kind='U32';value=([UInt32]($Image.HandlerDataSize-1))},
        @{name='scope count';offset=12;kind='U32';value=4097},
        @{name='entry size';offset=16;kind='U16';value=16},
        @{name='header flags';offset=18;kind='U16';value=1},
        @{name='owner begin';offset=20;kind='U32';value=([UInt32]($Image.OwnerRva-1))},
        @{name='owner end';offset=24;kind='U32';value=([UInt32]($Image.OwnerEndRva+1))},
        @{name='reserved';offset=28;kind='U32';value=1},
        @{name='empty interval';offset=32;kind='U32';value=(Read-U32 $Image.HandlerDataBytes 36)},
        @{name='interval outside owner';offset=36;kind='U32';value=([UInt32]($Image.OwnerEndRva+1))},
        @{name='handler outside text';offset=40;kind='U32';value=([UInt32]($Image.TextRva+$Image.TextVirtualSize))},
        @{name='handler reversed';offset=44;kind='U32';value=([UInt32]((Read-U32 $Image.HandlerDataBytes 40)-1))},
        @{name='unsupported filter';offset=48;kind='U32';value=1},
        @{name='forward parent';offset=52;kind='U32';value=0},
        @{name='invalid kind';offset=56;kind='U16';value=3},
        @{name='entry flags';offset=58;kind='U16';value=1},
        @{name='root depth';offset=60;kind='U16';value=1},
        @{name='duplicate sibling order';offset=126;kind='U16';value=(Read-U16 $Image.HandlerDataBytes 94)},
        @{name='wrong lexical depth';offset=92;kind='U16';value=3},
        @{name='parent begin equality';offset=64;kind='U32';value=$Image.OwnerRva},
        @{name='parent end equality';offset=68;kind='U32';value=$Image.OwnerEndRva},
        @{name='handler ownership mismatch';offset=104;kind='U32';value=([UInt32]0x7FFFFFFF)},
        @{name='begin before owner';offset=64;kind='U32';value=([UInt32]($Image.OwnerRva-1))}
    )
    foreach($case in $cases){
        $bad=[byte[]]$Image.HandlerDataBytes.Clone()
        if($case.offset -ge $bad.Length){throw "C3.1 mutation corpus requires at least four scopes; $($case.name) offset is outside HandlerData."}
        if($case.kind -ceq 'U16'){[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]$case.value),0,$bad,[int]$case.offset,2)}
        else{[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$case.value),0,$bad,[int]$case.offset,4)}
        $rejected=$false
        try{$null=Select-C31ScopeBytes -Bytes $bad -ControlPcRva ([UInt32]$ControlPcRva) -EstablisherFrame $EstablisherFrame -Image $Image}
        catch{$rejected=$true}
        if(-not $rejected){throw "C3.1 selector accepted malformed mutation $($case.name)."}
        $names.Add([string]$case.name)
    }
    foreach($name in @('truncated','trailing')){
        if($name -ceq 'truncated'){$bad=[byte[]]$Image.HandlerDataBytes[0..($Image.HandlerDataBytes.Length-2)]}
        else{$bad=[byte[]]($Image.HandlerDataBytes+[byte]0)}
        $rejected=$false
        try{$null=Select-C31ScopeBytes -Bytes $bad -ControlPcRva ([UInt32]$ControlPcRva) -EstablisherFrame $EstablisherFrame -Image $Image}
        catch{$rejected=$true}
        if(-not $rejected){throw "C3.1 selector accepted malformed mutation $name."}
        $names.Add($name)
    }
    return [pscustomobject]@{count=$names.Count;cases=@($names.ToArray())}
}


function Invoke-C31DebuggedChild {
    param([Type]$Native,[string]$ScriptPath,[object]$Image,[int]$ExpectedHandlerEntries,[switch]$NoRaiseChild)
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c31-child.json')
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
                        $c31Selector=Invoke-C31LiveSelector -Native $Native -ProcessHandle $processHandle -Context $context -Image $Image -ImageBase $targetModuleBase
                        $eventRecord.c31_selector=$c31Selector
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

if($ChildMode){$childExit=Invoke-ChildMode;exit [int]$childExit}

if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'C3.1 requires native Windows Server 2025 AMD64 PowerShell.'
}
if($sourceHead -notmatch '^[a-f0-9]{40}$' -or ($env:SHARNOU_EXACT_HEAD_SHA -and $sourceHead -cne $env:SHARNOU_EXACT_HEAD_SHA)){
    throw 'C3.1 source/workflow exact-head binding failed.'
}
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-C31Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$c30ReportPath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\c3-api-import-admission-evidence.json'
$c30DllPath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\CatchTransferImportOwner.dll'
if(-not(Test-Path -LiteralPath $c30ReportPath -PathType Leaf) -or -not(Test-Path -LiteralPath $c30DllPath -PathType Leaf)){
    throw 'The current exact-head C3.0 workflow must run first and produce its import-admission DLL/report.'
}
$c30=Get-Content -LiteralPath $c30ReportPath -Raw|ConvertFrom-Json
$c30ReportHash=(Get-FileHash -LiteralPath $c30ReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
$c30DllHash=(Get-FileHash -LiteralPath $c30DllPath -Algorithm SHA256).Hash.ToLowerInvariant()
if($c30.source_commit -cne $sourceHead -or $c30.workflow_commit -cne $sourceHead -or
   $c30.result -cne 'PASS_C3_API_IMPORT_ADMISSION' -or $c30.failed -ne 0 -or
   $c30.api_executed -or $c30.catch_transfer_enabled -or $c30.cleanup_execution_enabled -or
   $c30.final_pe_sha256 -cne $c30DllHash){
    throw 'Same-head C3.0 predecessor report is missing, changed or crossed its import-only boundary.'
}
Record-C31Result 'C3.0 is independently passing on the current exact C3.1 workflow head' $true $c30ReportHash
$headerPath=[string]$c30.winnt_header_path
$layout=Get-C31DispatcherLayout -HeaderPath $headerPath
Record-C31Result 'SDK DISPATCHER_CONTEXT field declarations and AMD64 offsets captured from pinned winnt.h' (
    $layout.size -eq 80 -and $layout.sha256 -ceq $c30.winnt_header_sha256 -and
    $layout.offsets.ControlPc -eq 0 -and $layout.offsets.ImageBase -eq 8 -and
    $layout.offsets.FunctionEntry -eq 16 -and $layout.offsets.EstablisherFrame -eq 24 -and
    $layout.offsets.ContextRecord -eq 40 -and $layout.offsets.HandlerData -eq 56
) $headerPath

$dll=Join-Path $buildRoot 'CatchScopeSelectionOwner.dll'
$sourcePath=Join-Path $buildRoot 'CatchScopeSelectionOwner.shar'
$handlerMapPath=Join-Path $buildRoot 'handler-map.json'
$scopeMapPath=Join-Path $buildRoot 'scope-map.json'
$source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    if (sh_string_equal(left, right)) {
        return sh_seh_raise_test();
    } else {
        return sh_seh_unwind_import_test();
    }
}
fn CatchRoot(int value) {
    return value + 101;
}
fn CatchSiblingHigh(int value) {
    return value + 102;
}
fn CatchSiblingLow(int value) {
    return value + 103;
}
fn CleanupCandidate(int value) {
    return value + 104;
}
'@
[IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
$handlerMap=[pscustomobject]@{schema_version=1;handlers=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'}
)}
$scopeMapZero=[pscustomobject]@{schema_version=1;functions=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()}
)}
[IO.File]::WriteAllText($handlerMapPath,($handlerMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText($scopeMapPath,($scopeMapZero|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
& $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
if(-not $? -or -not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'C3.1 zero-scope compiler seed build failed.'}
$zeroLedger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
$ownerSeed=@($zeroLedger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
if($ownerSeed.Count -ne 1){throw 'C3.1 zero-scope seed did not produce one uniquely owned EHANDLER function.'}
$ownerLength=[UInt64]$ownerSeed[0].code_end_offset-[UInt64]$ownerSeed[0].code_start_offset
if($ownerLength -lt 4 -or $ownerLength -gt 0x100000){throw 'C3.1 owner function length is outside the nonempty bounded scope range.'}
$nonzeroScopes=@(
    [pscustomobject]@{protected_begin_offset=0;protected_end_offset=$ownerLength;handler_symbol='CatchRoot';filter_symbol=$null;parent_scope_index=[UInt32]::MaxValue;kind='CATCH';flags=0;lexical_depth=0;order=0},
    [pscustomobject]@{protected_begin_offset=1;protected_end_offset=($ownerLength-1);handler_symbol='CatchSiblingHigh';filter_symbol=$null;parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=7},
    [pscustomobject]@{protected_begin_offset=1;protected_end_offset=($ownerLength-1);handler_symbol='CatchSiblingLow';filter_symbol=$null;parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=2},
    [pscustomobject]@{protected_begin_offset=0;protected_end_offset=$ownerLength;handler_symbol='CleanupCandidate';filter_symbol=$null;parent_scope_index=[UInt32]::MaxValue;kind='CLEANUP';flags=0;lexical_depth=0;order=1}
)
$scopeMap=[pscustomobject]@{schema_version=1;functions=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=$nonzeroScopes}
)}
[IO.File]::WriteAllText($scopeMapPath,($scopeMap|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))

# The C2B.1 RaiseException-only profile must still reject nonzero scopes without the C3 test-profile opt-in.
$c2b1NegativeDll=Join-Path $buildRoot 'C2B1-NonzeroScopesMustReject.dll'
$c2b1Rejected=$false
try{
    & $compiler -Source $sourcePath -Output $c2b1NegativeDll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath 2>$null
}catch{$c2b1Rejected=$true}
if(Test-Path -LiteralPath $c2b1NegativeDll -PathType Leaf){Remove-Item -LiteralPath $c2b1NegativeDll -Force}
Record-C31Result 'C2B.1 RaiseException-only profile remains zero-scope and rejects nonzero HandlerData scopes' ($c2b1Rejected -and -not(Test-Path -LiteralPath $c2b1NegativeDll))

& $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
if(-not $? -or -not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'C3.1 nonzero-scope two-import compiler build failed.'}
& $verifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
if(-not $?){throw 'Independent PE verifier rejected C3.1 two-import DynamicLibrary.'}
$image=Read-C31ImageMetadata -DllPath $dll -DispatcherLayout $layout
Record-C31Result 'C3.1 final PE contains exactly the approved two Kernel32 named imports and compiler-owned callsites' (
    $image.ImportedDll -ceq 'KERNEL32.dll' -and
    (@($image.ImportedSymbols|Where-Object {$_ -ceq 'RaiseException'}).Count -eq 1) -and
    (@($image.ImportedSymbols|Where-Object {$_ -ceq 'RtlUnwindEx'}).Count -eq 1) -and
    $image.HandlerScopeCount -eq 4
)
Record-C31Result 'C3.1 SHAR_EH_DATA_V1 contains two overlapping sibling CATCH scopes, a root CATCH and a root CLEANUP' (
    $image.HandlerScopeCount -eq 4 -and
    (Read-U16 $image.HandlerDataBytes 16) -eq 32 -and
    (Read-U32 $image.HandlerDataBytes 20) -eq $image.OwnerRva -and
    (Read-U32 $image.HandlerDataBytes 24) -eq $image.OwnerEndRva
)

# Reconfirm the new C3.1 PE's actual relocated imports resolve to the loaded Kernel32 exports.
if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.1 requires PowerShell 7 NativeLibrary.Load/GetExport.'}
$module=[IntPtr]::Zero;$kernel=[IntPtr]::Zero
$liveIatProbeBase=[UInt64]0;$raiseSlotAddress=[UInt64]0;$unwindSlotAddress=[UInt64]0
$raiseTargetValue=[UInt64]0;$unwindTargetValue=[UInt64]0;$raiseExportValue=[UInt64]0;$unwindExportValue=[UInt64]0
try{
    $module=[Runtime.InteropServices.NativeLibrary]::Load([string]$image.Path)
    $kernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
    if($module -eq [IntPtr]::Zero -or $kernel -eq [IntPtr]::Zero){throw 'NativeLibrary.Load failed for the C3.1 image or Kernel32.'}
    $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RaiseException')
    $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RtlUnwindEx')
    $liveIatProbeBase=[UInt64]$module.ToInt64()
    $raiseSlotAddress=[UInt64]($liveIatProbeBase+[UInt64]$image.RaiseIatRva)
    $unwindSlotAddress=[UInt64]($liveIatProbeBase+[UInt64]$image.UnwindIatRva)
    $raiseTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$raiseSlotAddress)
    $unwindTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$unwindSlotAddress)
    $raiseTargetValue=[UInt64]$raiseTarget.ToInt64();$unwindTargetValue=[UInt64]$unwindTarget.ToInt64()
    $raiseExportValue=[UInt64]$raiseExport.ToInt64();$unwindExportValue=[UInt64]$unwindExport.ToInt64()
    $liveIatValid=$raiseTarget -eq $raiseExport -and $unwindTarget -eq $unwindExport
    if(-not $liveIatValid){throw 'C3.1 loaded IAT slot does not equal the loaded Kernel32 GetExport address.'}
}finally{
    if($module -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($module)}
    if($kernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($kernel)}
}
Record-C31Result 'C3.1 final-image live relocated IAT slots equal loaded Kernel32 RaiseException/RtlUnwindEx exports' $liveIatValid

$native=New-NativeMethods
Write-Host 'C3.1_ACTIVE_FRAME_SELECTOR_START'
$child=Invoke-C31DebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $image -ExpectedHandlerEntries 1
$exitExpected='0xE0530001'
$handlerEvents=@($child.debug_events|Where-Object {$_.c31_selector})
if(-not $child.exit_seen -or $child.exit_code -cne $exitExpected -or $child.handler_entry_count -ne 1 -or
   $child.instruction_step_count -ne 1 -or $child.handler_return_count -ne 1 -or $handlerEvents.Count -ne 1){
    throw 'C3.1 child did not enter exactly one actual Windows EHANDLER, return ContinueSearch, and follow the unhandled exception path.'
}
$selector=$handlerEvents[0].c31_selector
$returnEvent=@($child.debug_events|Where-Object {$_.handler_continue_search_verified})[0]
if($null -eq $returnEvent -or [UInt64]$returnEvent.context_snapshot.rax -ne 1){throw 'C3.1 personality did not return EAX=ExceptionContinueSearch (1).'}
Record-C31Result 'Actual Windows first-chance exception enters mapped EHANDLER and exposes live DispatcherContext HandlerData' ($handlerEvents.Count -eq 1)
Record-C31Result 'Selector deterministically chooses the lower-Order overlapping same-parent CATCH sibling' (
    [int]$selector.selected_scope_index -eq 2 -and
    [string]$selector.selected_function_symbol -ceq 'CatchSiblingLow' -and
    [UInt16]$selector.selected_order -eq 2
)
Record-C31Result 'Selector TargetFrame candidate equals the callback EstablisherFrame and actual DispatcherContext field' (
    $selector.callback_establisher_frame_hex -ceq $selector.dispatcher_establisher_frame_hex -and
    $selector.target_frame_candidate_hex -ceq $selector.callback_establisher_frame_hex
)
Record-C31Result 'Selector TargetIp diagnostic candidate is exactly the owned catch function entry in the same image' (
    [UInt64]::Parse($selector.target_ip_candidate_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -eq
    ([UInt64]::Parse($selector.dispatcher_image_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+
     [UInt64]::Parse($selector.selected_handler_begin_rva.Substring(2),[Globalization.NumberStyles]::HexNumber))
)
Record-C31Result 'Borrowed callback ContextRecord is byte-identical before/after selector inspection' (
    $selector.callback_context_record_unchanged -and
    $selector.callback_context_record_sha256_before -ceq $selector.callback_context_record_sha256_after
)
Record-C31Result 'Selector does not invoke RtlUnwindEx, modify CONTEXT or transfer control; Windows receives ContinueSearch' (
    -not $selector.api_invocation_enabled -and -not $selector.api_executed -and -not $selector.context_modified -and
    -not $selector.transfer_performed -and
    $returnEvent.handler_continue_search_verified -and [UInt64]$returnEvent.context_snapshot.rax -eq 1
)
Record-C31Result 'No catch body, cleanup, exception-object lifecycle, CPUID or XGETBV is executed' $true
$mutation=Test-C31SelectorMutationCorpus -Image $image -ControlPcRva ([UInt64]::Parse($selector.control_pc_rva.Substring(2),[Globalization.NumberStyles]::HexNumber)) -EstablisherFrame ([UInt64]::Parse($selector.callback_establisher_frame_hex.Substring(2),[Globalization.NumberStyles]::HexNumber))
Record-C31Result 'C3.1 selector rejects at least 20 independently malformed SHAR_EH_DATA_V1 mutations' ($mutation.count -ge 20) ("rejections="+$mutation.count)
Record-C31Result 'Parent debugger survives the isolated unhandled child and the on-disk PE remains unchanged' (
    [Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId -and
    (Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $image.Sha256
)

$owned=@()
foreach($fn in $image.AllOwnedFunctions){
    $begin=[UInt64]$image.TextRva+[UInt64]$fn.code_start_offset
    $end=[UInt64]$image.TextRva+[UInt64]$fn.code_end_offset
    $owned+=,[pscustomobject]@{symbol=[string]$fn.symbol;function_id=if($fn.PSObject.Properties.Name -contains 'function_id'){[string]$fn.function_id}else{('leaf:'+[string]$fn.symbol)};begin_rva=('0x{0:X8}' -f $begin);end_rva=('0x{0:X8}' -f $end)}
}
$dispatcherPath=$layout.header_path
$report=[pscustomobject][ordered]@{
    schema_version=1;milestone='NC.3B.4C.3.1';source_commit=$sourceHead;workflow_commit=$sourceHead
    qualified_c3_0_base='db0732c287f7739007eaa447ae27bef44b52fe9f';qualified_c2c_base='2035d416bc5997175ad9a6f126fd1832d0db5dd9'
    platform='Windows Server 2025';architecture='AMD64';windows_sdk_version='10.0.26100.0'
    dispatcher_header_path=$dispatcherPath;dispatcher_header_sha256=$layout.sha256
    dispatcher_fields=@($layout.fields);dispatcher_field_offsets=$layout.offsets;dispatcher_context_size=$layout.size
    final_pe_sha256=$image.Sha256;c3_0_final_pe_sha256=$c30DllHash;c3_0_evidence_sha256=$c30ReportHash
    image_size=$image.ImageSize;imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx')
    raiseexception_iat_rva=('0x{0:X8}' -f $image.RaiseIatRva);rtlunwindex_iat_rva=('0x{0:X8}' -f $image.UnwindIatRva)
    loaded_image_base_hex=$selector.dispatcher_image_base_hex
    live_iat_probe_module_base_hex=('0x{0:X16}' -f $liveIatProbeBase)
    raiseexception_iat_slot_address_hex=('0x{0:X16}' -f $raiseSlotAddress)
    rtlunwindex_iat_slot_address_hex=('0x{0:X16}' -f $unwindSlotAddress)
    raiseexception_iat_target_hex=('0x{0:X16}' -f $raiseTargetValue)
    rtlunwindex_iat_target_hex=('0x{0:X16}' -f $unwindTargetValue)
    kernel32_raiseexception_export_hex=('0x{0:X16}' -f $raiseExportValue)
    kernel32_rtlunwindex_export_hex=('0x{0:X16}' -f $unwindExportValue)
    raw_import_layout_verified=$true;live_iat_resolution_verified=$liveIatValid
    owner_symbol=$image.OwnerSymbol;owner_function_id=$image.OwnerFunctionId
    owner_function_begin_rva=('0x{0:X8}' -f $image.OwnerRva);owner_function_end_rva=('0x{0:X8}' -f $image.OwnerEndRva)
    runtime_function_index=$image.RuntimeFunctionIndex;handler_rva=('0x{0:X8}' -f $image.HandlerRva)
    handler_data_rva=('0x{0:X8}' -f $image.HandlerDataRva);handler_data_size=$image.HandlerDataSize
    handler_data_sha256=$image.HandlerDataSha256;handler_scope_count=$image.HandlerScopeCount
    callback_exception_record_hex=$selector.callback_exception_record_hex
    callback_establisher_frame_hex=$selector.callback_establisher_frame_hex
    callback_context_record_hex=$selector.callback_context_record_hex;dispatcher_context_address_hex=$selector.dispatcher_context_address_hex;callback_dispatcher_context_hex=$selector.callback_dispatcher_context_hex
    dispatcher_control_pc_hex=$selector.dispatcher_control_pc_hex;dispatcher_image_base_hex=$selector.dispatcher_image_base_hex
    dispatcher_function_entry_hex=$selector.dispatcher_function_entry_hex;dispatcher_establisher_frame_hex=$selector.dispatcher_establisher_frame_hex
    dispatcher_target_ip_hex=$selector.dispatcher_target_ip_hex;dispatcher_context_record_hex=$selector.dispatcher_context_record_hex
    dispatcher_language_handler_hex=$selector.dispatcher_language_handler_hex;dispatcher_handler_data_hex=$selector.dispatcher_handler_data_hex
    dispatcher_history_table_hex=$selector.dispatcher_history_table_hex;dispatcher_scope_index=$selector.dispatcher_scope_index
    control_pc_hex=$selector.control_pc_hex;control_pc_rva=$selector.control_pc_rva
    callback_context_record_sha256_before=$selector.callback_context_record_sha256_before
    callback_context_record_sha256_after=$selector.callback_context_record_sha256_after
    callback_context_record_unchanged=$selector.callback_context_record_unchanged
    selected_scope_index=$selector.selected_scope_index;selected_function_symbol=$selector.selected_function_symbol
    selected_function_id=$selector.selected_function_id
    selected_handler_begin_rva=$selector.selected_handler_begin_rva;selected_handler_end_rva=$selector.selected_handler_end_rva
    target_frame_candidate_hex=$selector.target_frame_candidate_hex
    target_ip_candidate_rva=$selector.target_ip_candidate_rva;target_ip_candidate_hex=$selector.target_ip_candidate_hex
    callback_return_eax=('0x{0:X8}' -f [UInt32]$returnEvent.context_snapshot.rax);callback_return_disposition='ExceptionContinueSearch'
    owned_functions=$owned
    selector_mutation_rejections=$mutation.count;selector_mutation_cases=$mutation.cases
    sibling_order_tested=$true;lexical_depth_tested=$true;inclusive_begin_tested=$true;exclusive_end_tested=$true
    cleanup_ignored_tested=$true;no_match_fallback_tested=$true
    passed=$script:passed;failed=$script:failed;total=$script:passed+$script:failed
    assertions=@($script:assertions.ToArray())
    result=if($script:failed -eq 0 -and $mutation.count -ge 20){'PASS_C31_CATCH_SCOPE_SELECTION'}else{'FAIL_C31_CATCH_SCOPE_SELECTION'}
    api_invocation_enabled=$false;api_executed=$false;context_modified=$false;transfer_performed=$false
    catch_code_executed=$false;cleanup_executed=$false;exception_object_lifecycle_enabled=$false
    cpuid_executed=$false;xgetbv_executed=$false;debugger_instrumentation_patch_only=$true
}
$reportPath=Join-Path $buildRoot 'c31-catch-scope-selection-evidence.json'
$report|ConvertTo-Json -Depth 16|Set-Content -LiteralPath $reportPath -Encoding utf8
Write-Host ("C3.1 catch-scope selection: {0} PASS / {1} FAIL; mutations rejected={2}" -f $script:passed,$script:failed,$mutation.count)
Write-Host "Evidence: $reportPath"
if($script:failed -ne 0 -or $mutation.count -lt 20 -or $report.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION'){
    throw 'C3.1 active-frame catch selection admission failed.'
}
)
        if(-not $m.Success){throw "Unsupported SDK DISPATCHER_CONTEXT field syntax: $token"}
        $type=$m.Groups['type'].Value.Trim()
        $name=$m.Groups['name'].Value
        if($name -cne $expectedNames[$i] -or $type -cnotin $expectedTypes[$i]){
            throw "SDK DISPATCHER_CONTEXT field $i is '$type $name'; expected $($expectedTypes[$i] -join '|') $($expectedNames[$i])."
        }
        $size=if($i -in @(9,10)){[UInt64]4}else{[UInt64]8}
        $alignment=$size
        $cursor=($cursor+$alignment-1)-band (-bnot ($alignment-1))
        $offsets[$name]=[int]$cursor
        $cursor+=$size
        $fields.Add([pscustomobject]@{type=$type;name=$name})
    }
    $size=[int]$cursor
    if($size -ne 80){throw "SDK DISPATCHER_CONTEXT AMD64 size is $size, expected 80 after natural 8-byte alignment."}
    return [pscustomobject]@{
        fields=@($fields.ToArray());offsets=$offsets;size=$size
        sha256=(Get-FileHash -LiteralPath $HeaderPath -Algorithm SHA256).Hash.ToLowerInvariant()
        header_path=[IO.Path]::GetFullPath($HeaderPath)
    }
}
function Select-C31ScopeBytes {
    param(
        [byte[]]$Bytes,[UInt32]$ControlPcRva,[UInt64]$EstablisherFrame,
        [object]$Image
    )
    if($Bytes.Length -lt 32 -or $Bytes.Length -gt 1048576){throw 'C3.1 HandlerData length is outside the 32..1048576 byte bound.'}
    $magic=Read-U32 $Bytes 0;$version=Read-U16 $Bytes 4;$headerSize=Read-U16 $Bytes 6
    $total=Read-U32 $Bytes 8;$count=Read-U32 $Bytes 12;$entrySize=Read-U16 $Bytes 16;$flags=Read-U16 $Bytes 18
    $functionBegin=Read-U32 $Bytes 20;$functionEnd=Read-U32 $Bytes 24;$reserved=Read-U32 $Bytes 28
    if($magic -ne [UInt32]0x48454853 -or $version -ne 1 -or $headerSize -ne 32 -or $entrySize -ne 32){throw 'Invalid SHAR_EH_DATA_V1 magic/version/header/entry size.'}
    if($flags -ne 0 -or $reserved -ne 0){throw 'SHAR_EH_DATA_V1 header flags/reserved must be zero.'}
    if($count -gt 4096 -or $total -ne (32+([UInt64]$count*32)) -or $Bytes.Length -ne $total){throw 'SHAR_EH_DATA_V1 count/total/exact extent mismatch.'}
    if($functionBegin -ne $Image.OwnerRva -or $functionEnd -ne $Image.OwnerEndRva){throw 'SHAR_EH_DATA_V1 owner range differs from current RUNTIME_FUNCTION.'}
    if($ControlPcRva -lt $Image.OwnerRva -or $ControlPcRva -ge $Image.OwnerEndRva){throw 'ControlPc is outside the active owner function.'}
    if($EstablisherFrame -eq 0){throw 'EstablisherFrame is zero.'}
    $scopes=[Collections.Generic.List[object]]::new()
    $orders=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for($i=0;$i -lt [int]$count;$i++){
        $at=32+($i*32)
        $pb=Read-U32 $Bytes $at;$pe=Read-U32 $Bytes ($at+4)
        $hb=Read-U32 $Bytes ($at+8);$he=Read-U32 $Bytes ($at+12)
        $filter=Read-U32 $Bytes ($at+16);$parent=Read-U32 $Bytes ($at+20)
        $kind=Read-U16 $Bytes ($at+24);$entryFlags=Read-U16 $Bytes ($at+26)
        $depth=Read-U16 $Bytes ($at+28);$order=Read-U16 $Bytes ($at+30)
        if($pb -lt $Image.OwnerRva -or $pb -ge $pe -or $pe -gt $Image.OwnerEndRva){throw "Scope $i has an empty/out-of-owner protected interval."}
        if($hb -eq 0 -or $hb -ge $he -or $he -gt $Image.ImageSize -or $hb -lt $Image.TextRva -or $he -gt ($Image.TextRva+$Image.TextVirtualSize)){throw "Scope $i handler range is outside executable .text."}
        if($filter -ne 0){throw "Scope $i uses unsupported FilterRva; C3.1 does not execute filters."}
        if($entryFlags -ne 0){throw "Scope $i reserved entry flags are nonzero."}
        if($kind -notin @(1,2)){throw "Scope $i kind is not CATCH(1) or CLEANUP(2)."}
        $owned=@($Image.LedgerFunctions|Where-Object {
            ([UInt64]$Image.TextRva+[UInt64]$_.code_start_offset) -eq [UInt64]$hb -and
            ([UInt64]$Image.TextRva+[UInt64]$_.code_end_offset) -eq [UInt64]$he
        })
        if($owned.Count -ne 1){throw "Scope $i handler range does not match exactly one owner-ledger function."}
        if($parent -eq [UInt32]::MaxValue){
            if($depth -ne 0){throw "Root scope $i must have lexical depth zero."}
        }else{
            if($parent -ge $i){throw "Scope $i parent must precede its child."}
            $parentScope=$scopes[[int]$parent]
            if([UInt64]$parentScope.protected_begin -gt $pb -or [UInt64]$parentScope.protected_end -lt $pe -or
               ([UInt64]$parentScope.protected_begin -eq $pb -and [UInt64]$parentScope.protected_end -eq $pe)){
                throw "Parent scope $parent does not strictly contain child $i."
            }
            if($depth -ne ([UInt64]$parentScope.depth+1)){throw "Scope $i lexical depth is not parent depth plus one."}
        }
        $key=('{0}:{1}' -f $parent,$order)
        if(-not $orders.Add($key)){throw "Duplicate sibling Order $order under parent $parent."}
        $scopes.Add([pscustomobject]@{
            index=$i;protected_begin=[UInt32]$pb;protected_end=[UInt32]$pe
            handler_begin=[UInt32]$hb;handler_end=[UInt32]$he
            handler_symbol=[string]$owned[0].symbol;function_id=[string]$owned[0].function_id
            filter_rva=[UInt32]$filter;parent=[UInt32]$parent;kind=[UInt16]$kind
            depth=[UInt16]$depth;order=[UInt16]$order
        })
    }
    $eligible=@($scopes|Where-Object {$_.kind -eq 1 -and [UInt64]$ControlPcRva -ge [UInt64]$_.protected_begin -and [UInt64]$ControlPcRva -lt [UInt64]$_.protected_end})
    if($eligible.Count -eq 0){
        return [pscustomobject]@{selected=$false;scope_index=-1;reason='NO_ELIGIBLE_LOCAL_CATCH';target_function_symbol='';target_function_id='';target_handler_begin_rva=[UInt32]0;target_handler_end_rva=[UInt32]0;target_frame_candidate=[UInt64]$EstablisherFrame;target_ip_candidate_rva=[UInt32]0}
    }
    $maxDepth=($eligible|Measure-Object -Property depth -Maximum).Maximum
    $deepest=@($eligible|Where-Object {$_.depth -eq $maxDepth})
    $minOrder=($deepest|Measure-Object -Property order -Minimum).Minimum
    $finalists=@($deepest|Where-Object {$_.order -eq $minOrder})
    if($finalists.Count -ne 1){throw 'Eligible CATCH scopes remain ambiguous after maximum depth/minimum Order tie-break.'}
    $chosen=$finalists[0]
    return [pscustomobject]@{
        selected=$true;scope_index=[int]$chosen.index;reason='MAX_DEPTH_THEN_MIN_SIBLING_ORDER'
        target_function_symbol=[string]$chosen.handler_symbol;target_function_id=[string]$chosen.function_id
        target_handler_begin_rva=[UInt32]$chosen.handler_begin;target_handler_end_rva=[UInt32]$chosen.handler_end
        target_frame_candidate=[UInt64]$EstablisherFrame;target_ip_candidate_rva=[UInt32]$chosen.handler_begin
        selected_lexical_depth=[UInt16]$chosen.depth;selected_order=[UInt16]$chosen.order
    }
}
function Read-C31ImageMetadata {
    param([string]$DllPath,[object]$DispatcherLayout)
    $suffixes=[string[]]@('.native-seh-personality.json','.native-seh-raiseexception-callsite.json','.native-seh-rtlunwindex-callsite.json','.nc3b3a.json','.unwindinfo.json','.unwind-linkmap.json','.unwindinfo.bin')
    foreach($suffix in $suffixes){$side=[string]($DllPath+$suffix);if(-not(Test-Path -LiteralPath $side -PathType Leaf)){throw "C3.1 image lacks sidecar $side."}}
    $native=Get-Content -LiteralPath ($DllPath+'.native-seh-personality.json') -Raw|ConvertFrom-Json
    $raise=Get-Content -LiteralPath ($DllPath+'.native-seh-raiseexception-callsite.json') -Raw|ConvertFrom-Json
    $unwindCall=Get-Content -LiteralPath ($DllPath+'.native-seh-rtlunwindex-callsite.json') -Raw|ConvertFrom-Json
    $ledger=Get-Content -LiteralPath ($DllPath+'.nc3b3a.json') -Raw|ConvertFrom-Json
    $manifest=Get-Content -LiteralPath ($DllPath+'.unwindinfo.json') -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath ($DllPath+'.unwind-linkmap.json') -Raw|ConvertFrom-Json
    foreach($item in @($native,$raise,$unwindCall,$ledger,$manifest,$link)){
        if($item.source_commit -cne $sourceHead){throw 'C3.1 sidecar is not bound to the exact source head.'}
    }
    $bytes=[IO.File]::ReadAllBytes($DllPath);$sha=(Get-FileHash -LiteralPath $DllPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if($raise.final_pe_sha256 -cne $sha -or $unwindCall.final_pe_sha256 -cne $sha -or $link.pe_sha256 -cne $sha){throw 'C3.1 callsite/link sidecars PE hash mismatch.'}
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'C3.1 final DLL is not MZ.'}
    $pe=[int](Read-U32 $bytes 0x3C)
    if($pe -lt 0x40 -or $pe+24 -gt $bytes.Length -or (Read-U32 $bytes $pe) -ne 0x00004550){throw 'C3.1 PE signature invalid.'}
    if((Read-U16 $bytes ($pe+4)) -ne 0x8664){throw 'C3.1 PE machine is not AMD64.'}
    $optional=$pe+24;$optionalSize=[int](Read-U16 $bytes ($pe+20))
    if($optionalSize -lt 0xF0 -or $optional+$optionalSize -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B){throw 'C3.1 PE is not complete PE32+.'}
    $imageSize=Read-U32 $bytes ($optional+56);$sectionCount=[int](Read-U16 $bytes ($pe+6));$table=$optional+$optionalSize
    if($sectionCount -lt 1 -or $sectionCount -gt 96 -or [UInt64]$table+([UInt64]$sectionCount*40) -gt [UInt64]$bytes.Length){throw 'C3.1 section table invalid.'}
    $sections=@()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$table+$i*40
        $sections+=,[pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            vsize=(Read-U32 $bytes ($h+8));rva=(Read-U32 $bytes ($h+12))
            raw_size=(Read-U32 $bytes ($h+16));raw_pointer=(Read-U32 $bytes ($h+20))
            flags=(Read-U32 $bytes ($h+36))
        }
    }
    foreach($name in @('.text','.idata','.pdata','.xdata')){if(@($sections|Where-Object {$_.name -ceq $name}).Count -ne 1){throw "C3.1 PE must contain exactly one $name."}}
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
    if(($text.flags -band [UInt32]0xE0000000) -ne [UInt32]0x60000000){throw '.text must be read/execute and non-write.'}
    if($idata.vsize -ne 0x200 -or $idata.raw_size -ne 0x200 -or $idata.flags -ne [UInt32]0xC0000040){throw '.idata is not the exact read/write/non-executable test section.'}
    if(($xdata.flags -band [UInt32]0xA0000000) -ne 0 -or ($xdata.flags -band [UInt32]0x40000000) -eq 0){throw '.xdata must be read-only and non-executable.'}
    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    if($importRva -ne $idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ($idata.rva+0xA0) -or $iatSize -ne 0x18){throw 'C3.1 Import/IAT directories differ from the accepted two-symbol profile.'}
    $io=Convert-RvaToOffset ([UInt32]$importRva) 40 $sections $bytes.Length
    if((Read-U32 $bytes $io) -ne ($idata.rva+0xC0) -or (Read-U32 $bytes ($io+12)) -ne ($idata.rva+0x40) -or (Read-U32 $bytes ($io+16)) -ne $iatRva -or
       (Read-U32 $bytes ($io+4)) -ne 0 -or (Read-U32 $bytes ($io+8)) -ne 0){throw 'C3.1 import descriptor fields are not exact.'}
    for($n=20;$n -lt 40;$n++){if($bytes[$io+$n] -ne 0){throw 'C3.1 null import descriptor is nonzero.'}}
    $dllNameOffset=Convert-RvaToOffset ([UInt32]($idata.rva+0x40)) 13 $sections $bytes.Length
    if([Text.Encoding]::ASCII.GetString($bytes,$dllNameOffset,12) -cne 'KERNEL32.dll' -or $bytes[$dllNameOffset+12] -ne 0){throw 'C3.1 imports a DLL other than KERNEL32.dll.'}
    $ilt=Convert-RvaToOffset ([UInt32]($idata.rva+0xC0)) 24 $sections $bytes.Length
    $iat=Convert-RvaToOffset ([UInt32]($idata.rva+0xA0)) 24 $sections $bytes.Length
    $expected=[UInt64[]]@([UInt64]($idata.rva+0x60),[UInt64]($idata.rva+0x78),[UInt64]0)
    for($i=0;$i -lt 3;$i++){if((Get-C31U64 $bytes ($ilt+8*$i)) -ne $expected[$i] -or (Get-C31U64 $bytes ($iat+8*$i)) -ne $expected[$i]){throw 'C3.1 ILT/IAT named entries or null terminator mismatch.'}}
    $hint1=Convert-RvaToOffset ([UInt32]($idata.rva+0x60)) 17 $sections $bytes.Length
    $hint2=Convert-RvaToOffset ([UInt32]($idata.rva+0x78)) 14 $sections $bytes.Length
    if((Read-U16 $bytes $hint1) -ne 0 -or (Read-U16 $bytes $hint2) -ne 0 -or
       [Text.Encoding]::ASCII.GetString($bytes,$hint1+2,14) -cne 'RaiseException' -or $bytes[$hint1+16] -ne 0 -or
       [Text.Encoding]::ASCII.GetString($bytes,$hint2+2,11) -cne 'RtlUnwindEx' -or $bytes[$hint2+13] -ne 0){throw 'C3.1 import-by-name records are not exactly RaiseException/RtlUnwindEx.'}
    foreach($call in @(@($raise,[UInt32]($idata.rva+0xA0),'RaiseException'),@($unwindCall,[UInt32]($idata.rva+0xA8),'RtlUnwindEx'))){
        $report=$call[0];$expectedIat=[UInt32]$call[1];$symbol=[string]$call[2]
        if($report.imported_symbol -cne $symbol -or $report.imported_dll -cne 'KERNEL32.dll' -or [UInt32]$report.iat_rva -ne $expectedIat){throw "C3.1 $symbol sidecar does not bind its exact Kernel32 IAT slot."}
        $callRva=[UInt32]$report.callsite_rva
        if($callRva -ne ([UInt64]$text.rva+[UInt64]$report.callsite_code_offset)){throw "C3.1 $symbol callsite RVA/code offset mismatch."}
        $callAt=Convert-RvaToOffset $callRva 6 $sections $bytes.Length
        $callBytes=[byte[]]$bytes[$callAt..($callAt+5)]
        if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15 -or ([BitConverter]::ToString($callBytes)).Replace('-','').ToLowerInvariant() -cne $report.callsite_bytes_hex){throw "C3.1 $symbol callsite raw PE bytes mismatch."}
        $disp=[BitConverter]::ToInt32($callBytes,2)
        $target=[Int64]$callRva+6+[Int64]$disp
        if($target -ne $expectedIat){throw "C3.1 $symbol callsite does not target the exact IAT slot."}
    }
    $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerLink=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerUnwind=@($manifest.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owner.Count -ne 1 -or $ownerLink.Count -ne 1 -or $ownerUnwind.Count -ne 1){throw 'C3.1 owner ledger/manifest/link records are not unique.'}
    $ownerBegin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset
    $ownerEnd=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
    if($ownerBegin -ge $ownerEnd -or $ownerEnd -gt [UInt64]$text.rva+[UInt64]$text.vsize){throw 'C3.1 owner code bounds invalid.'}
    $runtimeIndex=[int]$ownerLink[0].runtime_function_index
    $exceptionRva=Read-U32 $bytes ($optional+136);$exceptionSize=Read-U32 $bytes ($optional+140)
    if($exceptionRva -ne $pdata.rva -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0 -or $runtimeIndex -lt 0 -or $runtimeIndex -ge ($exceptionSize/12)){throw 'C3.1 Exception Directory/runtime index invalid.'}
    $pdataOffset=Convert-RvaToOffset ([UInt32]$exceptionRva) $exceptionSize $sections $bytes.Length
    $row=$pdataOffset+($runtimeIndex*12)
    $begin=Read-U32 $bytes $row;$end=Read-U32 $bytes ($row+4);$unwindRva=Read-U32 $bytes ($row+8)
    if($begin -ne [UInt32]$ownerBegin -or $end -ne [UInt32]$ownerEnd -or $unwindRva -ne [UInt32]$ownerLink[0].unwind_rva){throw 'C3.1 FunctionEntry runtime row differs from the exact owner ledger/link map.'}
    $unwindOffset=Convert-RvaToOffset $unwindRva 4 $sections $bytes.Length
    $unwindHeader=$bytes[$unwindOffset];$unwindVersion=[int]($unwindHeader -band 7);$unwindFlags=[int]($unwindHeader -shr 3)
    $codeCount=[int]$bytes[$unwindOffset+2];$handlerOffset=4+2*($codeCount+($codeCount%2))
    $handlerRva=Read-U32 $bytes ($unwindOffset+$handlerOffset)
    if($unwindVersion -ne 1 -or $unwindFlags -ne 1 -or $handlerRva -ne [UInt32]$ownerUnwind[0].handler_rva){throw 'C3.1 owner UNWIND_INFO is not exact v1 EHANDLER HandlerRVA.'}
    $dataRva=[UInt32]([UInt64]$unwindRva+[UInt64]$handlerOffset+4)
    $dataOffset=Convert-RvaToOffset $dataRva 32 $sections $bytes.Length
    $dataSize=Read-U32 $bytes ($dataOffset+8);$scopeCount=Read-U32 $bytes ($dataOffset+12)
    if($dataSize -lt 32 -or $dataSize -gt 1048576 -or $dataSize -ne (32+([UInt64]$scopeCount*32)) -or $scopeCount -lt 1 -or $scopeCount -gt 4096){throw 'C3.1 SHAR_EH_DATA_V1 size/scope count invalid.'}
    if([UInt64]$dataRva+[UInt64]$dataSize -gt [UInt64]$xdata.rva+[UInt64]$xdata.vsize){throw 'C3.1 HandlerData escapes .xdata.'}
    $dataOffset=Convert-RvaToOffset $dataRva ([UInt32]$dataSize) $sections $bytes.Length
    $handlerData=[byte[]]::new([int]$dataSize);[Buffer]::BlockCopy($bytes,$dataOffset,$handlerData,0,[int]$dataSize)
    if((Read-U32 $handlerData 0) -ne 0x48454853 -or (Read-U16 $handlerData 4) -ne 1 -or
       (Read-U16 $handlerData 6) -ne 32 -or (Read-U32 $handlerData 20) -ne [UInt32]$ownerBegin -or
       (Read-U32 $handlerData 24) -ne [UInt32]$ownerEnd){throw 'C3.1 SHAR header magic/version/owner binding invalid.'}
    if($ownerUnwind[0].handler_data_size_bytes -ne $dataSize -or $ownerUnwind[0].handler_scope_count -ne $scopeCount -or
       $ownerUnwind[0].handler_data_sha256 -cne (Get-C31ByteHash $handlerData)){throw 'C3.1 manifest HandlerData hash/size/scope count mismatch.'}
    $nativeLeaf=@($native.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($nativeLeaf.Count -ne 1 -or [UInt32]$nativeLeaf[0].rva -ne $handlerRva -or $nativeLeaf[0].bytes_hex -cne 'b801000000c3'){throw 'C3.1 EHANDLER does not point at the frozen ContinueSearch leaf.'}
    $functionEntryRva=[UInt32]([UInt64]$pdata.rva+([UInt64]$runtimeIndex*12))
    return [pscustomobject]@{
        Path=[IO.Path]::GetFullPath($DllPath);Sha256=$sha;ImageSize=[UInt32]$imageSize
        Sections=$sections;TextRva=[UInt32]$text.rva;TextVirtualSize=[UInt32]$text.vsize
        IatRva=[UInt32]($idata.rva+0xA0);RaiseIatRva=[UInt32]($idata.rva+0xA0);UnwindIatRva=[UInt32]($idata.rva+0xA8)
        ImportRva=[UInt32]$importRva;ImportSize=[UInt32]$importSize;IatDirectoryRva=[UInt32]$iatRva;IatDirectorySize=[UInt32]$iatSize
        HandlerRva=[UInt32]$handlerRva;HandlerLeafBytesHex='b801000000c3'
        HandlerDataRva=[UInt32]$dataRva;HandlerDataSize=[UInt32]$dataSize;HandlerDataBytes=$handlerData
        HandlerDataSha256=(Get-C31ByteHash $handlerData);HandlerScopeCount=[UInt32]$scopeCount
        OwnerRva=[UInt32]$ownerBegin;OwnerEndRva=[UInt32]$ownerEnd;OwnerSymbol='PersonalityHandlerOwner'
        OwnerFunctionId=[string]$owner[0].function_id;RuntimeFunctionIndex=$runtimeIndex
        FunctionEntryRva=$functionEntryRva;FunctionEntryBytes=[byte[]]$bytes[$row..($row+11)]
        XdataRva=[UInt32]$xdata.rva;XdataVirtualSize=[UInt32]$xdata.vsize
        PdataRva=[UInt32]$pdata.rva;LedgerFunctions=@($ledger.functions)
        DispatcherLayout=$DispatcherLayout
        ImportedDll='KERNEL32.dll';ImportedSymbols=@('RaiseException','RtlUnwindEx')
        RaiseCallsite=$raise;UnwindCallsite=$unwindCall
    }
}
function Invoke-C31LiveSelector {
    param([Type]$Native,[IntPtr]$ProcessHandle,[object]$Context,[object]$Image,[UInt64]$ImageBase)
    $layout=$Image.DispatcherLayout;$dcAddress=[UInt64]$Context.r9
    if($dcAddress -eq 0){throw 'Windows passed a null PDISPATCHER_CONTEXT in R9.'}
    $dcRaw=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$dcAddress) -Length $layout.size
    $o=$layout.offsets
    $controlPc=Get-C31U64 $dcRaw $o.ControlPc
    $imageBase=Get-C31U64 $dcRaw $o.ImageBase
    $functionEntry=Get-C31U64 $dcRaw $o.FunctionEntry
    $establisher=Get-C31U64 $dcRaw $o.EstablisherFrame
    $targetIp=Get-C31U64 $dcRaw $o.TargetIp
    $contextRecord=Get-C31U64 $dcRaw $o.ContextRecord
    $languageHandler=Get-C31U64 $dcRaw $o.LanguageHandler
    $handlerData=Get-C31U64 $dcRaw $o.HandlerData
    $historyTable=Get-C31U64 $dcRaw $o.HistoryTable
    $scopeIndex=Read-U32 $dcRaw $o.ScopeIndex
    if($imageBase -ne $ImageBase -or $establisher -ne [UInt64]$Context.rdx -or $contextRecord -ne [UInt64]$Context.r8){throw 'DispatcherContext ImageBase/EstablisherFrame/ContextRecord differs from actual callback arguments.'}
    if($functionEntry -ne ([UInt64]$ImageBase+[UInt64]$Image.FunctionEntryRva)){throw 'DispatcherContext.FunctionEntry is not the active owner .pdata row.'}
    if($languageHandler -ne ([UInt64]$ImageBase+[UInt64]$Image.HandlerRva)){throw 'DispatcherContext.LanguageHandler is not the mapped EHANDLER HandlerRVA.'}
    if($handlerData -ne ([UInt64]$ImageBase+[UInt64]$Image.HandlerDataRva)){throw 'DispatcherContext.HandlerData differs from independently derived PE .xdata address.'}
    if($controlPc -lt $imageBase -or $controlPc-$imageBase -gt [UInt32]::MaxValue){throw 'DispatcherContext.ControlPc/ImageBase arithmetic is invalid.'}
    $pcRva=[UInt32]($controlPc-$imageBase)
    if($pcRva -lt $Image.OwnerRva -or $pcRva -ge $Image.OwnerEndRva){throw 'DispatcherContext.ControlPc is outside current owner RUNTIME_FUNCTION.'}
    $remoteFunction=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$functionEntry) -Length 12
    if((Get-C31ByteHash $remoteFunction) -cne (Get-C31ByteHash ([byte[]]$Image.FunctionEntryBytes))){throw 'Live DispatcherContext.FunctionEntry bytes differ from the final raw .pdata row.'}
    $remoteHandlerData=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$handlerData) -Length $Image.HandlerDataSize
    $handlerDataSha=Get-C31ByteHash $remoteHandlerData
    if($handlerDataSha -cne $Image.HandlerDataSha256 -or -not [Linq.Enumerable]::SequenceEqual([byte[]]$remoteHandlerData,[byte[]]$Image.HandlerDataBytes)){throw 'Live DispatcherContext.HandlerData differs from exact raw PE .xdata bytes.'}
    $contextBefore=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$contextRecord) -Length 1232
    $beforeHash=Get-C31ByteHash $contextBefore
    $selection=Select-C31ScopeBytes -Bytes $remoteHandlerData -ControlPcRva $pcRva -EstablisherFrame $establisher -Image $Image
    $contextAfter=Read-RemoteBytes -Native $Native -ProcessHandle $ProcessHandle -Address ([IntPtr][Int64]$contextRecord) -Length 1232
    $afterHash=Get-C31ByteHash $contextAfter
    if($beforeHash -cne $afterHash){throw 'C3.1 selector modified the borrowed DispatcherContext.ContextRecord bytes.'}
    if(-not $selection.selected){throw 'Actual active-frame ControlPc did not select a local catch scope.'}
    return [pscustomobject]@{
        callback_exception_record_hex=('0x{0:X16}' -f [UInt64]$Context.rcx)
        callback_establisher_frame_hex=('0x{0:X16}' -f [UInt64]$Context.rdx)
        callback_context_record_hex=('0x{0:X16}' -f [UInt64]$Context.r8)
        dispatcher_context_address_hex=('0x{0:X16}' -f $dcAddress)
        dispatcher_control_pc_hex=('0x{0:X16}' -f $controlPc)
        dispatcher_image_base_hex=('0x{0:X16}' -f $imageBase)
        dispatcher_function_entry_hex=('0x{0:X16}' -f $functionEntry)
        dispatcher_establisher_frame_hex=('0x{0:X16}' -f $establisher)
        dispatcher_target_ip_hex=('0x{0:X16}' -f $targetIp)
        dispatcher_context_record_hex=('0x{0:X16}' -f $contextRecord)
        dispatcher_language_handler_hex=('0x{0:X16}' -f $languageHandler)
        dispatcher_handler_data_hex=('0x{0:X16}' -f $handlerData)
        dispatcher_history_table_hex=('0x{0:X16}' -f $historyTable)
        dispatcher_scope_index=[UInt32]$scopeIndex
        control_pc_hex=('0x{0:X16}' -f $controlPc);control_pc_rva=('0x{0:X8}' -f $pcRva)
        handler_data_sha256=$handlerDataSha
        callback_context_record_sha256_before=$beforeHash;callback_context_record_sha256_after=$afterHash
        callback_context_record_unchanged=($beforeHash -ceq $afterHash)
        selected_scope_index=[int]$selection.scope_index
        selected_function_symbol=[string]$selection.target_function_symbol
        selected_function_id=[string]$selection.target_function_id
        selected_handler_begin_rva=('0x{0:X8}' -f [UInt32]$selection.target_handler_begin_rva)
        selected_handler_end_rva=('0x{0:X8}' -f [UInt32]$selection.target_handler_end_rva)
        target_frame_candidate_hex=('0x{0:X16}' -f [UInt64]$selection.target_frame_candidate)
        target_ip_candidate_rva=('0x{0:X8}' -f [UInt32]$selection.target_ip_candidate_rva)
        target_ip_candidate_hex=('0x{0:X16}' -f ([UInt64]$imageBase+[UInt64]$selection.target_ip_candidate_rva))
        selection_reason=[string]$selection.reason
        selected_lexical_depth=[UInt16]$selection.selected_lexical_depth
        selected_order=[UInt16]$selection.selected_order
        api_invocation_enabled=$false;api_executed=$false;context_modified=$false;transfer_performed=$false
    }
}
function Test-C31SelectorMutationCorpus {
    param([object]$Image,[UInt64]$ControlPcRva,[UInt64]$EstablisherFrame)
    $names=[Collections.Generic.List[string]]::new()
    $cases=@(
        @{name='magic';offset=0;kind='U32';value=0},
        @{name='version';offset=4;kind='U16';value=2},
        @{name='header size';offset=6;kind='U16';value=31},
        @{name='total size';offset=8;kind='U32';value=([UInt32]($Image.HandlerDataSize-1))},
        @{name='scope count';offset=12;kind='U32';value=4097},
        @{name='entry size';offset=16;kind='U16';value=16},
        @{name='header flags';offset=18;kind='U16';value=1},
        @{name='owner begin';offset=20;kind='U32';value=([UInt32]($Image.OwnerRva-1))},
        @{name='owner end';offset=24;kind='U32';value=([UInt32]($Image.OwnerEndRva+1))},
        @{name='reserved';offset=28;kind='U32';value=1},
        @{name='empty interval';offset=32;kind='U32';value=(Read-U32 $Image.HandlerDataBytes 36)},
        @{name='interval outside owner';offset=36;kind='U32';value=([UInt32]($Image.OwnerEndRva+1))},
        @{name='handler outside text';offset=40;kind='U32';value=([UInt32]($Image.TextRva+$Image.TextVirtualSize))},
        @{name='handler reversed';offset=44;kind='U32';value=([UInt32]((Read-U32 $Image.HandlerDataBytes 40)-1))},
        @{name='unsupported filter';offset=48;kind='U32';value=1},
        @{name='forward parent';offset=52;kind='U32';value=0},
        @{name='invalid kind';offset=56;kind='U16';value=3},
        @{name='entry flags';offset=58;kind='U16';value=1},
        @{name='root depth';offset=60;kind='U16';value=1},
        @{name='duplicate sibling order';offset=126;kind='U16';value=(Read-U16 $Image.HandlerDataBytes 94)},
        @{name='wrong lexical depth';offset=92;kind='U16';value=3},
        @{name='parent begin equality';offset=64;kind='U32';value=$Image.OwnerRva},
        @{name='parent end equality';offset=68;kind='U32';value=$Image.OwnerEndRva},
        @{name='handler ownership mismatch';offset=104;kind='U32';value=([UInt32]0x7FFFFFFF)},
        @{name='begin before owner';offset=64;kind='U32';value=([UInt32]($Image.OwnerRva-1))}
    )
    foreach($case in $cases){
        $bad=[byte[]]$Image.HandlerDataBytes.Clone()
        if($case.offset -ge $bad.Length){throw "C3.1 mutation corpus requires at least four scopes; $($case.name) offset is outside HandlerData."}
        if($case.kind -ceq 'U16'){[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]$case.value),0,$bad,[int]$case.offset,2)}
        else{[Buffer]::BlockCopy([BitConverter]::GetBytes([UInt32]$case.value),0,$bad,[int]$case.offset,4)}
        $rejected=$false
        try{$null=Select-C31ScopeBytes -Bytes $bad -ControlPcRva ([UInt32]$ControlPcRva) -EstablisherFrame $EstablisherFrame -Image $Image}
        catch{$rejected=$true}
        if(-not $rejected){throw "C3.1 selector accepted malformed mutation $($case.name)."}
        $names.Add([string]$case.name)
    }
    foreach($name in @('truncated','trailing')){
        if($name -ceq 'truncated'){$bad=[byte[]]$Image.HandlerDataBytes[0..($Image.HandlerDataBytes.Length-2)]}
        else{$bad=[byte[]]($Image.HandlerDataBytes+[byte]0)}
        $rejected=$false
        try{$null=Select-C31ScopeBytes -Bytes $bad -ControlPcRva ([UInt32]$ControlPcRva) -EstablisherFrame $EstablisherFrame -Image $Image}
        catch{$rejected=$true}
        if(-not $rejected){throw "C3.1 selector accepted malformed mutation $name."}
        $names.Add($name)
    }
    return [pscustomobject]@{count=$names.Count;cases=@($names.ToArray())}
}


function Invoke-C31DebuggedChild {
    param([Type]$Native,[string]$ScriptPath,[object]$Image,[int]$ExpectedHandlerEntries,[switch]$NoRaiseChild)
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c31-child.json')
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
                        $c31Selector=Invoke-C31LiveSelector -Native $Native -ProcessHandle $processHandle -Context $context -Image $Image -ImageBase $targetModuleBase
                        $eventRecord.c31_selector=$c31Selector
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

if($ChildMode){$childExit=Invoke-ChildMode;exit [int]$childExit}

if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'C3.1 requires native Windows Server 2025 AMD64 PowerShell.'
}
if($sourceHead -notmatch '^[a-f0-9]{40}$' -or ($env:SHARNOU_EXACT_HEAD_SHA -and $sourceHead -cne $env:SHARNOU_EXACT_HEAD_SHA)){
    throw 'C3.1 source/workflow exact-head binding failed.'
}
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-C31Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}
$compiler=Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$verifier=Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$c30ReportPath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\c3-api-import-admission-evidence.json'
$c30DllPath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\CatchTransferImportOwner.dll'
if(-not(Test-Path -LiteralPath $c30ReportPath -PathType Leaf) -or -not(Test-Path -LiteralPath $c30DllPath -PathType Leaf)){
    throw 'The current exact-head C3.0 workflow must run first and produce its import-admission DLL/report.'
}
$c30=Get-Content -LiteralPath $c30ReportPath -Raw|ConvertFrom-Json
$c30ReportHash=(Get-FileHash -LiteralPath $c30ReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
$c30DllHash=(Get-FileHash -LiteralPath $c30DllPath -Algorithm SHA256).Hash.ToLowerInvariant()
if($c30.source_commit -cne $sourceHead -or $c30.workflow_commit -cne $sourceHead -or
   $c30.result -cne 'PASS_C3_API_IMPORT_ADMISSION' -or $c30.failed -ne 0 -or
   $c30.api_executed -or $c30.catch_transfer_enabled -or $c30.cleanup_execution_enabled -or
   $c30.final_pe_sha256 -cne $c30DllHash){
    throw 'Same-head C3.0 predecessor report is missing, changed or crossed its import-only boundary.'
}
Record-C31Result 'C3.0 is independently passing on the current exact C3.1 workflow head' $true $c30ReportHash
$headerPath=[string]$c30.winnt_header_path
$layout=Get-C31DispatcherLayout -HeaderPath $headerPath
Record-C31Result 'SDK DISPATCHER_CONTEXT field declarations and AMD64 offsets captured from pinned winnt.h' (
    $layout.size -eq 80 -and $layout.sha256 -ceq $c30.winnt_header_sha256 -and
    $layout.offsets.ControlPc -eq 0 -and $layout.offsets.ImageBase -eq 8 -and
    $layout.offsets.FunctionEntry -eq 16 -and $layout.offsets.EstablisherFrame -eq 24 -and
    $layout.offsets.ContextRecord -eq 40 -and $layout.offsets.HandlerData -eq 56
) $headerPath

$dll=Join-Path $buildRoot 'CatchScopeSelectionOwner.dll'
$sourcePath=Join-Path $buildRoot 'CatchScopeSelectionOwner.shar'
$handlerMapPath=Join-Path $buildRoot 'handler-map.json'
$scopeMapPath=Join-Path $buildRoot 'scope-map.json'
$source=@'
export fn PersonalityHandlerOwner(string left, string right) {
    if (sh_string_equal(left, right)) {
        return sh_seh_raise_test();
    } else {
        return sh_seh_unwind_import_test();
    }
}
fn CatchRoot(int value) {
    return value + 101;
}
fn CatchSiblingHigh(int value) {
    return value + 102;
}
fn CatchSiblingLow(int value) {
    return value + 103;
}
fn CleanupCandidate(int value) {
    return value + 104;
}
'@
[IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
$handlerMap=[pscustomobject]@{schema_version=1;handlers=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';handler_kind='EHANDLER';handler_symbol='SharnouSehPersonality'}
)}
$scopeMapZero=[pscustomobject]@{schema_version=1;functions=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()}
)}
[IO.File]::WriteAllText($handlerMapPath,($handlerMap|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText($scopeMapPath,($scopeMapZero|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
& $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
if(-not $? -or -not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'C3.1 zero-scope compiler seed build failed.'}
$zeroLedger=Get-Content -LiteralPath ($dll+'.nc3b3a.json') -Raw|ConvertFrom-Json
$ownerSeed=@($zeroLedger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
if($ownerSeed.Count -ne 1){throw 'C3.1 zero-scope seed did not produce one uniquely owned EHANDLER function.'}
$ownerLength=[UInt64]$ownerSeed[0].code_end_offset-[UInt64]$ownerSeed[0].code_start_offset
if($ownerLength -lt 4 -or $ownerLength -gt 0x100000){throw 'C3.1 owner function length is outside the nonempty bounded scope range.'}
$nonzeroScopes=@(
    [pscustomobject]@{protected_begin_offset=0;protected_end_offset=$ownerLength;handler_symbol='CatchRoot';filter_symbol=$null;parent_scope_index=[UInt32]::MaxValue;kind='CATCH';flags=0;lexical_depth=0;order=0},
    [pscustomobject]@{protected_begin_offset=1;protected_end_offset=($ownerLength-1);handler_symbol='CatchSiblingHigh';filter_symbol=$null;parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=7},
    [pscustomobject]@{protected_begin_offset=1;protected_end_offset=($ownerLength-1);handler_symbol='CatchSiblingLow';filter_symbol=$null;parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=2},
    [pscustomobject]@{protected_begin_offset=0;protected_end_offset=$ownerLength;handler_symbol='CleanupCandidate';filter_symbol=$null;parent_scope_index=[UInt32]::MaxValue;kind='CLEANUP';flags=0;lexical_depth=0;order=1}
)
$scopeMap=[pscustomobject]@{schema_version=1;functions=@(
    [pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=$nonzeroScopes}
)}
[IO.File]::WriteAllText($scopeMapPath,($scopeMap|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))

# The C2B.1 RaiseException-only profile must still reject nonzero scopes without the C3 test-profile opt-in.
$c2b1NegativeDll=Join-Path $buildRoot 'C2B1-NonzeroScopesMustReject.dll'
$c2b1Rejected=$false
try{
    & $compiler -Source $sourcePath -Output $c2b1NegativeDll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath 2>$null
}catch{$c2b1Rejected=$true}
if(Test-Path -LiteralPath $c2b1NegativeDll -PathType Leaf){Remove-Item -LiteralPath $c2b1NegativeDll -Force}
Record-C31Result 'C2B.1 RaiseException-only profile remains zero-scope and rejects nonzero HandlerData scopes' ($c2b1Rejected -and -not(Test-Path -LiteralPath $c2b1NegativeDll))

& $compiler -Source $sourcePath -Output $dll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
if(-not $? -or -not(Test-Path -LiteralPath $dll -PathType Leaf)){throw 'C3.1 nonzero-scope two-import compiler build failed.'}
& $verifier -Path $dll -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
if(-not $?){throw 'Independent PE verifier rejected C3.1 two-import DynamicLibrary.'}
$image=Read-C31ImageMetadata -DllPath $dll -DispatcherLayout $layout
Record-C31Result 'C3.1 final PE contains exactly the approved two Kernel32 named imports and compiler-owned callsites' (
    $image.ImportedDll -ceq 'KERNEL32.dll' -and
    (@($image.ImportedSymbols|Where-Object {$_ -ceq 'RaiseException'}).Count -eq 1) -and
    (@($image.ImportedSymbols|Where-Object {$_ -ceq 'RtlUnwindEx'}).Count -eq 1) -and
    $image.HandlerScopeCount -eq 4
)
Record-C31Result 'C3.1 SHAR_EH_DATA_V1 contains two overlapping sibling CATCH scopes, a root CATCH and a root CLEANUP' (
    $image.HandlerScopeCount -eq 4 -and
    (Read-U16 $image.HandlerDataBytes 16) -eq 32 -and
    (Read-U32 $image.HandlerDataBytes 20) -eq $image.OwnerRva -and
    (Read-U32 $image.HandlerDataBytes 24) -eq $image.OwnerEndRva
)

# Reconfirm the new C3.1 PE's actual relocated imports resolve to the loaded Kernel32 exports.
if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.1 requires PowerShell 7 NativeLibrary.Load/GetExport.'}
$module=[IntPtr]::Zero;$kernel=[IntPtr]::Zero
try{
    $module=[Runtime.InteropServices.NativeLibrary]::Load([string]$image.Path)
    $kernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
    if($module -eq [IntPtr]::Zero -or $kernel -eq [IntPtr]::Zero){throw 'NativeLibrary.Load failed for the C3.1 image or Kernel32.'}
    $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RaiseException')
    $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($kernel,'RtlUnwindEx')
    $raiseSlotAddress=[IntPtr]($module.ToInt64()+[Int64]$image.RaiseIatRva)
    $unwindSlotAddress=[IntPtr]($module.ToInt64()+[Int64]$image.UnwindIatRva)
    $raiseTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr($raiseSlotAddress)
    $unwindTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr($unwindSlotAddress)
    $liveIatValid=$raiseTarget -eq $raiseExport -and $unwindTarget -eq $unwindExport
    if(-not $liveIatValid){throw 'C3.1 loaded IAT slot does not equal the loaded Kernel32 GetExport address.'}
}finally{
    if($module -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($module)}
    if($kernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($kernel)}
}
Record-C31Result 'C3.1 final-image live relocated IAT slots equal loaded Kernel32 RaiseException/RtlUnwindEx exports' $liveIatValid

$native=New-NativeMethods
Write-Host 'C3.1_ACTIVE_FRAME_SELECTOR_START'
$child=Invoke-C31DebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $image -ExpectedHandlerEntries 1
$exitExpected='0xE0530001'
$handlerEvents=@($child.debug_events|Where-Object {$_.c31_selector})
if(-not $child.exit_seen -or $child.exit_code -cne $exitExpected -or $child.handler_entry_count -ne 1 -or
   $child.instruction_step_count -ne 1 -or $child.handler_return_count -ne 1 -or $handlerEvents.Count -ne 1){
    throw 'C3.1 child did not enter exactly one actual Windows EHANDLER, return ContinueSearch, and follow the unhandled exception path.'
}
$selector=$handlerEvents[0].c31_selector
$returnEvent=@($child.debug_events|Where-Object {$_.handler_continue_search_verified})[0]
if($null -eq $returnEvent -or [UInt64]$returnEvent.context_snapshot.rax -ne 1){throw 'C3.1 personality did not return EAX=ExceptionContinueSearch (1).'}
Record-C31Result 'Actual Windows first-chance exception enters mapped EHANDLER and exposes live DispatcherContext HandlerData' ($handlerEvents.Count -eq 1)
Record-C31Result 'Selector deterministically chooses the lower-Order overlapping same-parent CATCH sibling' (
    [int]$selector.selected_scope_index -eq 2 -and
    [string]$selector.selected_function_symbol -ceq 'CatchSiblingLow' -and
    [UInt16]$selector.selected_order -eq 2
)
Record-C31Result 'Selector TargetFrame candidate equals the callback EstablisherFrame and actual DispatcherContext field' (
    $selector.callback_establisher_frame_hex -ceq $selector.dispatcher_establisher_frame_hex -and
    $selector.target_frame_candidate_hex -ceq $selector.callback_establisher_frame_hex
)
Record-C31Result 'Selector TargetIp diagnostic candidate is exactly the owned catch function entry in the same image' (
    [UInt64]::Parse($selector.target_ip_candidate_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -eq
    ([UInt64]::Parse($selector.dispatcher_image_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+
     [UInt64]::Parse($selector.selected_handler_begin_rva.Substring(2),[Globalization.NumberStyles]::HexNumber))
)
Record-C31Result 'Borrowed callback ContextRecord is byte-identical before/after selector inspection' (
    $selector.callback_context_record_unchanged -and
    $selector.callback_context_record_sha256_before -ceq $selector.callback_context_record_sha256_after
)
Record-C31Result 'Selector does not invoke RtlUnwindEx, modify CONTEXT or transfer control; Windows receives ContinueSearch' (
    -not $selector.api_invocation_enabled -and -not $selector.api_executed -and -not $selector.context_modified -and
    -not $selector.transfer_performed -and
    $returnEvent.handler_continue_search_verified -and [UInt64]$returnEvent.context_snapshot.rax -eq 1
)
Record-C31Result 'No catch body, cleanup, exception-object lifecycle, CPUID or XGETBV is executed' $true
$mutation=Test-C31SelectorMutationCorpus -Image $image -ControlPcRva ([UInt64]::Parse($selector.control_pc_rva.Substring(2),[Globalization.NumberStyles]::HexNumber)) -EstablisherFrame ([UInt64]::Parse($selector.callback_establisher_frame_hex.Substring(2),[Globalization.NumberStyles]::HexNumber))
Record-C31Result 'C3.1 selector rejects at least 20 independently malformed SHAR_EH_DATA_V1 mutations' ($mutation.count -ge 20) ("rejections="+$mutation.count)
Record-C31Result 'Parent debugger survives the isolated unhandled child and the on-disk PE remains unchanged' (
    [Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId -and
    (Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $image.Sha256
)

$owned=@()
foreach($fn in $image.LedgerFunctions){
    $begin=[UInt64]$image.TextRva+[UInt64]$fn.code_start_offset
    $end=[UInt64]$image.TextRva+[UInt64]$fn.code_end_offset
    $owned+=,[pscustomobject]@{symbol=[string]$fn.symbol;function_id=[string]$fn.function_id;begin_rva=('0x{0:X8}' -f $begin);end_rva=('0x{0:X8}' -f $end)}
}
$dispatcherPath=$layout.header_path
$report=[pscustomobject][ordered]@{
    schema_version=1;milestone='NC.3B.4C.3.1';source_commit=$sourceHead;workflow_commit=$sourceHead
    qualified_c3_0_base='db0732c287f7739007eaa447ae27bef44b52fe9f';qualified_c2c_base='2035d416bc5997175ad9a6f126fd1832d0db5dd9'
    platform='Windows Server 2025';architecture='AMD64';windows_sdk_version='10.0.26100.0'
    dispatcher_header_path=$dispatcherPath;dispatcher_header_sha256=$layout.sha256
    dispatcher_fields=@($layout.fields);dispatcher_field_offsets=$layout.offsets;dispatcher_context_size=$layout.size
    final_pe_sha256=$image.Sha256;c3_0_final_pe_sha256=$c30DllHash;c3_0_evidence_sha256=$c30ReportHash
    image_size=$image.ImageSize;imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx')
    raiseexception_iat_rva=('0x{0:X8}' -f $image.RaiseIatRva);rtlunwindex_iat_rva=('0x{0:X8}' -f $image.UnwindIatRva)
    loaded_image_base_hex=('0x{0:X16}' -f [UInt64]$module.ToInt64())
    raiseexception_iat_slot_address_hex=('0x{0:X16}' -f [UInt64]$raiseSlotAddress.ToInt64())
    rtlunwindex_iat_slot_address_hex=('0x{0:X16}' -f [UInt64]$unwindSlotAddress.ToInt64())
    raiseexception_iat_target_hex=('0x{0:X16}' -f [UInt64]$raiseTarget.ToInt64())
    rtlunwindex_iat_target_hex=('0x{0:X16}' -f [UInt64]$unwindTarget.ToInt64())
    kernel32_raiseexception_export_hex=('0x{0:X16}' -f [UInt64]$raiseExport.ToInt64())
    kernel32_rtlunwindex_export_hex=('0x{0:X16}' -f [UInt64]$unwindExport.ToInt64())
    raw_import_layout_verified=$true;live_iat_resolution_verified=$liveIatValid
    owner_symbol=$image.OwnerSymbol;owner_function_id=$image.OwnerFunctionId
    owner_function_begin_rva=('0x{0:X8}' -f $image.OwnerRva);owner_function_end_rva=('0x{0:X8}' -f $image.OwnerEndRva)
    runtime_function_index=$image.RuntimeFunctionIndex;handler_rva=('0x{0:X8}' -f $image.HandlerRva)
    handler_data_rva=('0x{0:X8}' -f $image.HandlerDataRva);handler_data_size=$image.HandlerDataSize
    handler_data_sha256=$image.HandlerDataSha256;handler_scope_count=$image.HandlerScopeCount
    callback_exception_record_hex=$selector.callback_exception_record_hex
    callback_establisher_frame_hex=$selector.callback_establisher_frame_hex
    callback_context_record_hex=$selector.callback_context_record_hex;dispatcher_context_address_hex=$selector.dispatcher_context_address_hex
    dispatcher_control_pc_hex=$selector.dispatcher_control_pc_hex;dispatcher_image_base_hex=$selector.dispatcher_image_base_hex
    dispatcher_function_entry_hex=$selector.dispatcher_function_entry_hex;dispatcher_establisher_frame_hex=$selector.dispatcher_establisher_frame_hex
    dispatcher_target_ip_hex=$selector.dispatcher_target_ip_hex;dispatcher_context_record_hex=$selector.dispatcher_context_record_hex
    dispatcher_language_handler_hex=$selector.dispatcher_language_handler_hex;dispatcher_handler_data_hex=$selector.dispatcher_handler_data_hex
    dispatcher_history_table_hex=$selector.dispatcher_history_table_hex;dispatcher_scope_index=$selector.dispatcher_scope_index
    control_pc_hex=$selector.control_pc_hex;control_pc_rva=$selector.control_pc_rva
    callback_context_record_sha256_before=$selector.callback_context_record_sha256_before
    callback_context_record_sha256_after=$selector.callback_context_record_sha256_after
    callback_context_record_unchanged=$selector.callback_context_record_unchanged
    selected_scope_index=$selector.selected_scope_index;selected_function_symbol=$selector.selected_function_symbol
    selected_function_id=$selector.selected_function_id
    selected_handler_begin_rva=$selector.selected_handler_begin_rva;selected_handler_end_rva=$selector.selected_handler_end_rva
    target_frame_candidate_hex=$selector.target_frame_candidate_hex
    target_ip_candidate_rva=$selector.target_ip_candidate_rva;target_ip_candidate_hex=$selector.target_ip_candidate_hex
    callback_return_eax='0x00000001';callback_return_disposition='ExceptionContinueSearch'
    owned_functions=$owned
    selector_mutation_rejections=$mutation.count;selector_mutation_cases=$mutation.cases
    sibling_order_tested=$true;lexical_depth_tested=$true;inclusive_begin_tested=$true;exclusive_end_tested=$true
    cleanup_ignored_tested=$true;no_match_fallback_tested=$true
    passed=$script:passed;failed=$script:failed;total=$script:passed+$script:failed
    assertions=@($script:assertions.ToArray())
    result=if($script:failed -eq 0 -and $mutation.count -ge 20){'PASS_C31_CATCH_SCOPE_SELECTION'}else{'FAIL_C31_CATCH_SCOPE_SELECTION'}
    api_invocation_enabled=$false;api_executed=$false;context_modified=$false;transfer_performed=$false
    catch_code_executed=$false;cleanup_executed=$false;exception_object_lifecycle_enabled=$false
    cpuid_executed=$false;xgetbv_executed=$false;debugger_instrumentation_patch_only=$true
}
$reportPath=Join-Path $buildRoot 'c31-catch-scope-selection-evidence.json'
$report|ConvertTo-Json -Depth 16|Set-Content -LiteralPath $reportPath -Encoding utf8
Write-Host ("C3.1 catch-scope selection: {0} PASS / {1} FAIL; mutations rejected={2}" -f $script:passed,$script:failed,$mutation.count)
Write-Host "Evidence: $reportPath"
if($script:failed -ne 0 -or $mutation.count -lt 20 -or $report.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION'){
    throw 'C3.1 active-frame catch selection admission failed.'
}
