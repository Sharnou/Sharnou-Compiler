[CmdletBinding()]
param(
    [switch]$ChildMode,
    [switch]$NoRaise,
    [switch]$TransferChildMode,
    [string]$DllPath = '',
    [string]$MarkerPath = '',
    [UInt32]$IatRva = 0,
    [UInt32]$RtlIatRva = 0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C322C'
$parentReportPath = Join-Path $buildRoot 'c322c-live-windows-transfer-evidence.json'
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
    $methods += $builder.DefinePInvokeMethod('GetExitCodeThread','kernel32.dll','GetExitCodeThread',$attributes,
        [Reflection.CallingConventions]::Standard,[bool],[Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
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
    if ([string]::IsNullOrWhiteSpace($DllPath) -or [string]::IsNullOrWhiteSpace($MarkerPath) -or $IatRva -eq 0 -or ($TransferChildMode -and $RtlIatRva -eq 0)) {
        throw 'Child mode requires the exact DLL, marker, RaiseException IAT and (for transfer mode) RtlUnwindEx IAT.'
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
    $rtlUnwindEx = Invoke-NativeGetProcAddress -Native $native -Module $kernel32 -Symbol 'RtlUnwindEx'
    $rtlIatAddress = [IntPtr]([Int64]$module.ToInt64() + [Int64]$RtlIatRva)
    $rtlIatTarget = if($TransferChildMode){[IntPtr][Runtime.InteropServices.Marshal]::ReadIntPtr($rtlIatAddress)}else{[IntPtr]::Zero}
    if($TransferChildMode -and ($rtlUnwindEx -eq [IntPtr]::Zero -or $rtlIatTarget -ne $rtlUnwindEx)){
        throw 'The exact loaded DLL RtlUnwindEx IAT slot does not resolve to Kernel32 GetProcAddress.'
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
        rtlunwindex_iat_rva = ('0x{0:X8}' -f $RtlIatRva)
        rtlunwindex_iat_address_hex = if($TransferChildMode){'0x{0:X16}' -f [UInt64]$rtlIatAddress.ToInt64()}else{''}
        rtlunwindex_iat_target_hex = if($TransferChildMode){'0x{0:X16}' -f [UInt64]$rtlIatTarget.ToInt64()}else{''}
        rtlunwindex_export_hex = if($TransferChildMode){'0x{0:X16}' -f [UInt64]$rtlUnwindEx.ToInt64()}else{''}
        transfer_child_mode = [bool]$TransferChildMode
        worker_thread_completed = $false
        worker_thread_exit_code_hex = ''
        worker_wait_result = ''
        child_host_completed = $false
        child_host_exit_code = ''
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
        if($TransferChildMode){
            $exitCodePointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
            try{
                [Runtime.InteropServices.Marshal]::WriteInt32($exitCodePointer,0)
                $exitOk=[bool]$native.GetMethod('GetExitCodeThread').Invoke($null,[object[]]@($workerThreadHandle,$exitCodePointer))
                $workerExitCode=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($exitCodePointer)
                if(-not $exitOk -or $workerExitCode -eq [UInt32]259){throw 'The transferred owner thread did not reach a completed thread-exit state.'}
                $marker.worker_thread_completed=$true
                $marker.worker_thread_exit_code_hex=('0x{0:X8}' -f $workerExitCode)
                $marker.worker_wait_result=('0x{0:X8}' -f $waitResult)
                [IO.File]::WriteAllText($MarkerPath,($marker|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
                return 0
            }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($exitCodePointer)}
        }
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

function Read-C322CThreadContext {
    param([Type]$Native,[UInt32]$ThreadId)
    $thread=[IntPtr]::Zero;$raw=[IntPtr]::Zero
    try{
        $thread=[IntPtr]$Native.GetMethod('OpenThread').Invoke($null,[object[]]@([UInt32]0x8,$false,$ThreadId))
        if($thread -eq [IntPtr]::Zero){throw 'OpenThread(THREAD_GET_CONTEXT) failed for the debug-event thread.'}
        $raw=[Runtime.InteropServices.Marshal]::AllocHGlobal(1248)
        $misalignment=[int]($raw.ToInt64() -band 15)
        $context=if($misalignment -eq 0){$raw}else{[IntPtr]::Add($raw,16-$misalignment)}
        for($k=0;$k -lt 1232;$k++){[Runtime.InteropServices.Marshal]::WriteByte($context,$k,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($context,48,0x00100003)
        $ok=[bool]$Native.GetMethod('GetThreadContext').Invoke($null,[object[]]@($thread,$context))
        if(-not $ok){throw 'GetThreadContext failed for the debugger-suspended child thread.'}
        return [pscustomobject]@{
            rip=(Read-U64FromBuffer $context 248);rax=(Read-U64FromBuffer $context 120)
            rcx=(Read-U64FromBuffer $context 128);rdx=(Read-U64FromBuffer $context 136)
            rsp=(Read-U64FromBuffer $context 152);rbp=(Read-U64FromBuffer $context 160)
            r8=(Read-U64FromBuffer $context 184);r9=(Read-U64FromBuffer $context 192)
            context_flags='0x00100003';context_size=1232;context_alignment=16;access_mask='THREAD_GET_CONTEXT_ONLY'
        }
    }finally{
        if($thread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($raw)}
    }
}

if($ChildMode){
    try{
        $childExitCode=[int](Invoke-ChildMode)
        if($TransferChildMode -and -not [string]::IsNullOrWhiteSpace($MarkerPath) -and (Test-Path -LiteralPath $MarkerPath -PathType Leaf)){
            $childMarker=Get-Content -LiteralPath $MarkerPath -Raw|ConvertFrom-Json
            $childMarker.child_host_completed=$true
            $childMarker.child_host_exit_code=('0x{0:X8}' -f [UInt32]$childExitCode)
            [IO.File]::WriteAllText($MarkerPath,($childMarker|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
        }
        exit $childExitCode
    }catch{
        $childFailure=[ordered]@{
            failure_kind='CHILD_MODE_SCRIPT_FAILURE'
            exception_type=$_.Exception.GetType().FullName
            message=$_.Exception.Message
            script_stack=[string]$_.ScriptStackTrace
            last_win32_error=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
            transfer_child_mode=[bool]$TransferChildMode
            marker_path=$MarkerPath
        }
        if(-not [string]::IsNullOrWhiteSpace($MarkerPath)){
            try{
                if(Test-Path -LiteralPath $MarkerPath -PathType Leaf){
                    $childMarker=Get-Content -LiteralPath $MarkerPath -Raw|ConvertFrom-Json
                }else{
                    $childMarker=[pscustomobject]@{pid=[Diagnostics.Process]::GetCurrentProcess().Id;transfer_child_mode=[bool]$TransferChildMode}
                }
                $childMarker|Add-Member -NotePropertyName child_mode_failure -NotePropertyValue $childFailure -Force
                [IO.File]::WriteAllText($MarkerPath,($childMarker|ConvertTo-Json -Depth 12),[Text.UTF8Encoding]::new($false))
            }catch{
                $childFailure.marker_update_failure=$_.Exception.Message
            }
        }
        [Console]::Error.WriteLine(('C3.2.2-C_CHILD_MODE_FAILURE: '+($childFailure|ConvertTo-Json -Depth 8 -Compress)))
        exit 1
    }
}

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

function Convert-C322CRvaToOffset([UInt32]$Rva,[UInt32]$Length,[object[]]$Sections,[int]$FileLength){
    $matches=@($Sections|Where-Object {$Rva -ge $_.Rva -and ([UInt64]$Rva+[UInt64]$Length) -le ([UInt64]$_.Rva+[UInt64]$_.RawSize)})
    if($matches.Count -ne 1){throw ('C3.2.2-C RVA is not uniquely raw-backed: 0x{0:X8}' -f $Rva)}
    $offset=[UInt64]$matches[0].RawPointer+([UInt64]$Rva-[UInt64]$matches[0].Rva)
    if($offset+[UInt64]$Length -gt [UInt64]$FileLength){throw 'C3.2.2-C RVA conversion escaped PE bounds.'}
    return [int]$offset
}
function Read-C322CAsciiZ {
    param([byte[]]$Bytes,[int]$Offset,[int]$MaximumBytes=260)
    if($Offset -lt 0 -or $Offset -ge $Bytes.Length){throw 'PE import string offset is outside the file.'}
    $limit=[Math]::Min($Bytes.Length,$Offset+$MaximumBytes)
    $end=$Offset
    while($end -lt $limit -and $Bytes[$end] -ne 0){$end++}
    if($end -ge $limit){throw 'PE import string is not NUL-terminated within its bound.'}
    return [Text.Encoding]::ASCII.GetString($Bytes,$Offset,$end-$Offset)
}
function Read-C322CImportSlots {
    param([byte[]]$Bytes,[object[]]$Sections,[UInt32]$DirectoryRva,[UInt32]$DirectorySize)
    if($DirectoryRva -eq 0 -or $DirectorySize -lt 20 -or ($DirectorySize % 20) -ne 0){
        throw 'C3.2.2-C PE import directory RVA/size is missing or malformed.'
    }
    $descriptors=@();$maximumDescriptors=[Math]::Min(64,[int]($DirectorySize/20));$terminated=$false
    for($d=0;$d -lt $maximumDescriptors;$d++){
        $descRva=[UInt32]([UInt64]$DirectoryRva+[UInt64]($d*20))
        $descOffset=Convert-C322CRvaToOffset $descRva 20 $Sections $Bytes.Length
        $oft=[UInt32][BitConverter]::ToUInt32($Bytes,$descOffset)
        $time=[UInt32][BitConverter]::ToUInt32($Bytes,$descOffset+4)
        $chain=[UInt32][BitConverter]::ToUInt32($Bytes,$descOffset+8)
        $nameRva=[UInt32][BitConverter]::ToUInt32($Bytes,$descOffset+12)
        $firstThunk=[UInt32][BitConverter]::ToUInt32($Bytes,$descOffset+16)
        if($oft -eq 0 -and $time -eq 0 -and $chain -eq 0 -and $nameRva -eq 0 -and $firstThunk -eq 0){$terminated=$true;break}
        if($nameRva -eq 0 -or $firstThunk -eq 0){throw 'PE import descriptor has a missing DLL name or FirstThunk.'}
        $nameOffset=Convert-C322CRvaToOffset $nameRva 1 $Sections $Bytes.Length
        $dllName=Read-C322CAsciiZ -Bytes $Bytes -Offset $nameOffset
        $lookupRva=if($oft -ne 0){$oft}else{$firstThunk}
        $symbols=@();$thunkTerminated=$false
        for($index=0;$index -lt 256;$index++){
            $thunkRva=[UInt32]([UInt64]$lookupRva+[UInt64]($index*8))
            $thunkOffset=Convert-C322CRvaToOffset $thunkRva 8 $Sections $Bytes.Length
            $thunk=[UInt64][BitConverter]::ToUInt64($Bytes,$thunkOffset)
            if($thunk -eq 0){$thunkTerminated=$true;break}
            if(($thunk -shr 63) -ne 0){throw 'Ordinal imports are outside the bounded C3.2.2-C Kernel32 API profile.'}
            $importByNameRva=[UInt32]($thunk -band [UInt64]0x7FFFFFFF)
            $importByNameOffset=Convert-C322CRvaToOffset $importByNameRva 3 $Sections $Bytes.Length
            $symbol=Read-C322CAsciiZ -Bytes $Bytes -Offset ($importByNameOffset+2)
            $slotRva=[UInt32]([UInt64]$firstThunk+[UInt64]($index*8))
            $symbols+=,[pscustomobject]@{Name=$symbol;IatRva=$slotRva;Hint=[UInt16][BitConverter]::ToUInt16($Bytes,$importByNameOffset)}
        }
        if(-not $thunkTerminated){throw 'PE import lookup thunk table exceeded its 256-entry bound.'}
        $descriptors+=,[pscustomobject]@{Dll=$dllName;OriginalFirstThunk=$oft;FirstThunk=$firstThunk;Symbols=$symbols}
    }
    if(-not $terminated){throw 'PE import descriptor table has no bounded null terminator.'}
    $matches=@($descriptors|Where-Object {$_.Dll -ieq 'KERNEL32.dll'})
    if($matches.Count -ne 1){throw 'C3.2.2-C expects exactly one KERNEL32.dll import descriptor.'}
    $kernelSymbols=@($matches[0].Symbols)
    $raise=@($kernelSymbols|Where-Object {$_.Name -ceq 'RaiseException'})
    $rtl=@($kernelSymbols|Where-Object {$_.Name -ceq 'RtlUnwindEx'})
    if($raise.Count -ne 1 -or $rtl.Count -ne 1 -or $kernelSymbols.Count -ne 2){
        throw 'C3.2.2-C expects exactly one RaiseException and one RtlUnwindEx named import from KERNEL32.dll.'
    }
    return [pscustomobject]@{
        Descriptors=$descriptors;Kernel32Dll=$matches[0].Dll
        RaiseExceptionIatRva=[UInt32]$raise[0].IatRva;RtlUnwindExIatRva=[UInt32]$rtl[0].IatRva
        RaiseExceptionHint=[UInt16]$raise[0].Hint;RtlUnwindExHint=[UInt16]$rtl[0].Hint
        Kernel32SymbolCount=$kernelSymbols.Count
    }
}
function Read-C322CImageMetadata{
    $dll=Join-Path $buildRoot 'SharnouSehRtlUnwindExTransfer.dll'
    $sidePath=$dll+'.native-seh-c322c-actual-transfer.json'
    $buildEvidence=Join-Path $buildRoot 'c322c-actual-transfer-build-evidence.json'
    foreach($p in @($dll,$sidePath,$buildEvidence)){if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw ('C3.2.2-C required final image/profile evidence is missing: '+$p)}}
    $side=Get-Content -LiteralPath $sidePath -Raw|ConvertFrom-Json
    $build=Get-Content -LiteralPath $buildEvidence -Raw|ConvertFrom-Json
    $sha=(Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash.ToLowerInvariant()
    if($side.source_commit -cne $sourceHead -or $side.final_pe_sha256 -cne $sha -or
       $build.source_head_sha -cne $sourceHead -or $build.result -cne 'PASS_C322C_STATIC_PROFILE' -or
       [int]$build.failed -ne 0 -or $side.api_invocation_enabled -ne $true -or
       $side.api_executed -ne $false -or $side.runtime_transfer_observed -ne $false){
        throw 'C3.2.2-C static profile/evidence is not a passing, exact-head, exact-PE input to the live observer.'
    }
    $bytes=[IO.File]::ReadAllBytes($dll)
    if($bytes.Length -lt 0x200 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'C3.2.2-C final image is not MZ.'}
    $pe=[int][BitConverter]::ToUInt32($bytes,0x3C)
    if($bytes[$pe] -ne 0x50 -or $bytes[$pe+1] -ne 0x45 -or
       [BitConverter]::ToUInt16($bytes,$pe+4) -ne 0x8664 -or [BitConverter]::ToUInt16($bytes,$pe+24) -ne 0x20B){
        throw 'C3.2.2-C final image is not AMD64 PE32+.'
    }
    $opt=$pe+24;$count=[int][BitConverter]::ToUInt16($bytes,$pe+6)
    $table=$opt+[int][BitConverter]::ToUInt16($bytes,$pe+20)
    $sections=@()
    for($i=0;$i -lt $count;$i++){
        $h=$table+40*$i
        $sections+=,[pscustomobject]@{Name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0));
            Rva=[UInt32][BitConverter]::ToUInt32($bytes,$h+12);RawSize=[UInt32][BitConverter]::ToUInt32($bytes,$h+16);
            RawPointer=[UInt32][BitConverter]::ToUInt32($bytes,$h+20)}
    }
    $idata=@($sections|Where-Object Name -ceq '.idata')
    if($idata.Count -ne 1){throw 'C3.2.2-C requires exactly one .idata section.'}
    $idata=$idata[0]
    $importDirectoryRva=[UInt32][BitConverter]::ToUInt32($bytes,$opt+112+8)
    $importDirectorySize=[UInt32][BitConverter]::ToUInt32($bytes,$opt+112+12)
    $importSlots=Read-C322CImportSlots -Bytes $bytes -Sections $sections -DirectoryRva $importDirectoryRva -DirectorySize $importDirectorySize
    if($importSlots.RtlUnwindExIatRva -ne [UInt32]$side.iat_rva -or
       $side.imported_dll -cne $importSlots.Kernel32Dll -or $side.imported_symbol -cne 'RtlUnwindEx'){
        throw 'C3.2.2-C RtlUnwindEx sidecar IAT RVA does not match the independently decoded PE import directory.'
    }
    $callRva=[UInt32]$side.callsite_rva;$callMarkerRva=[UInt32]$side.callsite_marker_rva
    $landingRva=[UInt32]$side.target_ip_rva;$postRva=[UInt32]$side.post_call_trap_rva
    $callbackRva=[UInt32]$side.callback_begin_rva;$helperRva=[UInt32]$side.owner_begin_rva
    $callbackMarkerRva=[UInt32]$side.callback_entry_marker_rva;$helperMarkerRva=[UInt32]$side.helper_entry_marker_rva
    $callOff=Convert-C322CRvaToOffset $callRva 7 $sections $bytes.Length
    $callMarkerOff=Convert-C322CRvaToOffset $callMarkerRva 1 $sections $bytes.Length
    $landingOff=Convert-C322CRvaToOffset $landingRva 1 $sections $bytes.Length
    $postOff=Convert-C322CRvaToOffset $postRva 1 $sections $bytes.Length
    $callbackOff=Convert-C322CRvaToOffset $callbackRva 1 $sections $bytes.Length
    $helperOff=Convert-C322CRvaToOffset $helperRva 1 $sections $bytes.Length
    $callbackMarkerOff=Convert-C322CRvaToOffset $callbackMarkerRva 1 $sections $bytes.Length
    $helperMarkerOff=Convert-C322CRvaToOffset $helperMarkerRva 1 $sections $bytes.Length
    if($bytes[$callOff] -ne 0xFF -or $bytes[$callOff+1] -ne 0x15 -or $bytes[$callOff+6] -ne 0xCC -or $bytes[$postOff] -ne 0xCC -or $bytes[$landingOff] -ne 0xCC){
        throw 'C3.2.2-C call/post-return/landing opcodes differ from the statically accepted raw-PE contract.'
    }
    if($callMarkerRva + 1 -ne $callRva -or $bytes[$callMarkerOff] -ne 0x90 -or
       $callbackRva -eq 0 -or $helperRva -eq 0 -or $callbackMarkerRva -le $callbackRva -or $helperMarkerRva -le $helperRva -or
       $bytes[$callbackOff] -ne 0x55 -or $bytes[$helperOff] -ne 0x55 -or
       $bytes[$callbackMarkerOff] -ne 0x90 -or $bytes[$helperMarkerOff] -ne 0x90 -or
       [UInt32]$side.callback_prologue_stack_delta_bytes -eq 0 -or [UInt32]$side.helper_prologue_stack_delta_bytes -eq 0){
        throw 'C3.2.2-C callback/helper prologue and first-body NOP observation marker contract is invalid.'
    }
    if([int]$side.argument_count -ne 6 -or [int]$side.call_area_allocation_bytes -ne 48 -or
       [int]$side.pre_call_rsp_mod16 -ne 0 -or [int]$side.stack_argument_offsets[0] -ne 0x20 -or
       [int]$side.stack_argument_offsets[1] -ne 0x28 -or $side.imported_symbol -cne 'RtlUnwindEx' -or $side.imported_dll -cne 'KERNEL32.dll'){
        throw 'C3.2.2-C sidecar ABI/import contract does not match the isolated transfer scope.'
    }
    return [pscustomobject]@{
        Path=$dll;Bytes=$bytes;Sha256=$sha;ImageSize=[UInt32][BitConverter]::ToUInt32($bytes,$opt+56)
        Sections=$sections;Idata=$idata;ImportSlots=$importSlots;RaiseIatRva=[UInt32]$importSlots.RaiseExceptionIatRva;RtlIatRva=[UInt32]$importSlots.RtlUnwindExIatRva
        CallbackRva=$callbackRva;CallbackByte=[byte]$bytes[$callbackOff]
        CallbackMarkerRva=$callbackMarkerRva;CallbackMarkerByte=[byte]$bytes[$callbackMarkerOff]
        CallbackStackDeltaBytes=[UInt32]$side.callback_prologue_stack_delta_bytes
        HelperRva=$helperRva;HelperByte=[byte]$bytes[$helperOff]
        HelperMarkerRva=$helperMarkerRva;HelperMarkerByte=[byte]$bytes[$helperMarkerOff]
        HelperStackDeltaBytes=[UInt32]$side.helper_prologue_stack_delta_bytes
        CallsiteRva=$callRva;CallsiteByte=[byte]$bytes[$callOff]
        CallsiteMarkerRva=$callMarkerRva;CallsiteMarkerByte=[byte]$bytes[$callMarkerOff]
        TargetIpRva=$landingRva;TargetIpByte=[byte]$bytes[$landingOff]
        PostCallRva=$postRva;PostCallByte=[byte]$bytes[$postOff]
        Sidecar=$side;BuildEvidence=$build
    }
}
function Test-C322CPreflightCandidate {
    param([object]$Candidate,[object]$Image,[string]$ExpectedHead)
    try{
        if($null -eq $Candidate -or $null -eq $Image){return $false}
        $required=@(
            'schema_id','schema_version','milestone','repository','source_commit','workflow_commit','final_pe_sha256','final_pe_bytes',
            'machine','image_kind','callback_symbol','callback_begin_rva','callback_end_rva',
            'owner_symbol','owner_function_id','owner_begin_rva','owner_end_rva',
            'target_frame_owner_symbol','target_frame_owner_function_id','target_frame_owner_begin_rva','target_frame_owner_end_rva',
            'target_frame_owner_unwind_rva','target_frame_owner_language_handler','target_frame_owner_handler_flags',
            'target_ip_rva','target_ip_source','target_frame_source','landing_rsp_from_establisher_frame_bytes','landing_shadow_space_begin_delta_from_establisher_frame','landing_shadow_space_end_delta_from_establisher_frame','selected_scope_index','selected_catch_symbol',
            'selected_catch_function_id','selected_catch_begin_rva','selected_catch_end_rva',
            'callback_entry_marker_rva','callback_entry_marker_byte','callback_prologue_stack_delta_bytes',
            'helper_entry_marker_rva','helper_entry_marker_byte','helper_prologue_stack_delta_bytes',
            'callsite_marker_rva','callsite_marker_byte','callsite_rva','iat_rva','iat_slot_offset','imported_dll','imported_symbol',
            'exception_record_source','context_record_source','return_value_hex','history_table_hex',
            'argument_count','call_area_allocation_bytes','shadow_space_bytes','stack_argument_bytes','stack_argument_offsets','pre_call_rsp_mod16',
            'unwind_reentry_guard_mask_hex','unwind_reentry_returns_exception_continue_search','unwind_reentry_api_call_suppressed',
            'normal_api_return_is_failure','api_invocation_enabled','api_executed','runtime_transfer_observed',
            'cleanup_executed','exception_object_lifecycle_enabled','production_dispatch_enabled','cpuid_executed','xgetbv_executed'
        )
        foreach($name in $required){if($null -eq $Candidate.PSObject.Properties[$name]){return $false}}
        if($Candidate.schema_id -cne 'SHARNOU.NC3B.NC3B4C322C.ACTUAL_TRANSFER_PROFILE' -or
           $Candidate.schema_version -cne '1.0.0' -or $Candidate.milestone -cne 'NC.3B.4C.3.2.2-C' -or
           $Candidate.repository -cne 'Sharnou/Sharnou-Compiler' -or
           $Candidate.source_commit -cne $ExpectedHead -or $Candidate.workflow_commit -cne $ExpectedHead -or
           $Candidate.final_pe_sha256 -cne $Image.Sha256 -or [Int64]$Candidate.final_pe_bytes -ne [Int64]$Image.Bytes.Length -or
           $Candidate.machine -cne 'AMD64' -or $Candidate.image_kind -cne 'DynamicLibrary'){return $false}
        if($Candidate.callback_symbol -cne 'SharnouSehPersonalityNonleaf' -or
           [UInt32]$Candidate.callback_begin_rva -eq 0 -or
           [UInt32]$Candidate.callback_end_rva -le [UInt32]$Candidate.callback_begin_rva -or
           [UInt32]$Candidate.callback_entry_marker_rva -le [UInt32]$Candidate.callback_begin_rva -or
           [UInt32]$Candidate.callback_entry_marker_rva -ge [UInt32]$Candidate.callback_end_rva -or
           [UInt32]$Candidate.callback_prologue_stack_delta_bytes -eq 0 -or
           $Candidate.callback_entry_marker_byte -cne '90'){return $false}
        if($Candidate.owner_symbol -cne 'SharnouSehCallbackHelper' -or
           [string]::IsNullOrWhiteSpace([string]$Candidate.owner_function_id) -or
           [UInt32]$Candidate.owner_begin_rva -eq 0 -or
           [UInt32]$Candidate.owner_end_rva -le [UInt32]$Candidate.owner_begin_rva -or
           [UInt32]$Candidate.helper_entry_marker_rva -le [UInt32]$Candidate.owner_begin_rva -or
           [UInt32]$Candidate.helper_entry_marker_rva -ge [UInt32]$Candidate.owner_end_rva -or
           [UInt32]$Candidate.helper_prologue_stack_delta_bytes -eq 0 -or
           $Candidate.helper_entry_marker_byte -cne '90'){return $false}
        if($Candidate.target_frame_owner_symbol -cne 'PersonalityHandlerOwner' -or
           [string]::IsNullOrWhiteSpace([string]$Candidate.target_frame_owner_function_id) -or
           [UInt32]$Candidate.target_frame_owner_begin_rva -eq 0 -or
           [UInt32]$Candidate.target_frame_owner_end_rva -le [UInt32]$Candidate.target_frame_owner_begin_rva -or
           [UInt32]$Candidate.target_frame_owner_unwind_rva -eq 0 -or
           [string]::IsNullOrWhiteSpace([string]$Candidate.target_frame_owner_language_handler) -or
           [int]$Candidate.target_frame_owner_handler_flags -ne 1){return $false}
        if($Candidate.target_frame_source -cne 'ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME' -or
           $Candidate.target_ip_source -cne 'C3.2.2-A_OWNER_LOCAL_LANDING_LABEL' -or
           [UInt32]$Candidate.target_ip_rva -le [UInt32]$Candidate.target_frame_owner_begin_rva -or
           [UInt32]$Candidate.target_ip_rva -ge [UInt32]$Candidate.target_frame_owner_end_rva -or
           [UInt32]$Candidate.target_ip_rva -eq [UInt32]$Candidate.selected_catch_begin_rva){return $false}
        if([int]$Candidate.selected_scope_index -ne 2 -or
           $Candidate.selected_catch_symbol -cne 'CatchSiblingLow' -or
           [string]::IsNullOrWhiteSpace([string]$Candidate.selected_catch_function_id) -or
           [UInt32]$Candidate.selected_catch_begin_rva -eq 0 -or
           [UInt32]$Candidate.selected_catch_end_rva -le [UInt32]$Candidate.selected_catch_begin_rva){return $false}
        if($Candidate.exception_record_source -cne 'ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD' -or
           $Candidate.context_record_source -cne 'ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD' -or
           $Candidate.return_value_hex -cne '0x534841524E4F5531' -or
           $Candidate.history_table_hex -cne '0x0000000000000000'){return $false}
        if([int]$Candidate.argument_count -ne 6 -or [int]$Candidate.call_area_allocation_bytes -ne 48 -or
           [int]$Candidate.shadow_space_bytes -ne 32 -or [int]$Candidate.stack_argument_bytes -ne 16 -or
           @($Candidate.stack_argument_offsets).Count -ne 2 -or
           [int]$Candidate.stack_argument_offsets[0] -ne 0x20 -or [int]$Candidate.stack_argument_offsets[1] -ne 0x28 -or
           [int]$Candidate.pre_call_rsp_mod16 -ne 0){return $false}
        if([int]$Candidate.landing_rsp_from_establisher_frame_bytes -ne -32 -or
           [int]$Candidate.landing_shadow_space_begin_delta_from_establisher_frame -ne -64 -or
           [int]$Candidate.landing_shadow_space_end_delta_from_establisher_frame -ne -32){return $false}
        if($Candidate.imported_dll -cne 'KERNEL32.dll' -or $Candidate.imported_symbol -cne 'RtlUnwindEx' -or
           [UInt32]$Candidate.iat_rva -ne [UInt32]$Image.RtlIatRva -or [int]$Candidate.iat_slot_offset -ne 0xA8 -or
           [UInt32]$Candidate.callsite_marker_rva + 1 -ne [UInt32]$Candidate.callsite_rva -or
           $Candidate.callsite_marker_byte -cne '90' -or
           $Candidate.unwind_reentry_guard_mask_hex -cne '0x00000066' -or
           -not $Candidate.unwind_reentry_returns_exception_continue_search -or
           -not $Candidate.unwind_reentry_api_call_suppressed -or
           -not $Candidate.normal_api_return_is_failure){return $false}
        if(-not $Candidate.api_invocation_enabled -or $Candidate.api_executed -or $Candidate.runtime_transfer_observed -or
           $Candidate.cleanup_executed -or $Candidate.exception_object_lifecycle_enabled -or
           $Candidate.production_dispatch_enabled -or $Candidate.cpuid_executed -or $Candidate.xgetbv_executed){return $false}
        $callOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.callsite_rva) 7 $Image.Sections $Image.Bytes.Length
        $markerOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.callsite_marker_rva) 1 $Image.Sections $Image.Bytes.Length
        $callbackOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.callback_begin_rva) 1 $Image.Sections $Image.Bytes.Length
        $callbackMarkerOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.callback_entry_marker_rva) 1 $Image.Sections $Image.Bytes.Length
        $helperOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.owner_begin_rva) 1 $Image.Sections $Image.Bytes.Length
        $helperMarkerOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.helper_entry_marker_rva) 1 $Image.Sections $Image.Bytes.Length
        $targetOffset=Convert-C322CRvaToOffset ([UInt32]$Candidate.target_ip_rva) 1 $Image.Sections $Image.Bytes.Length
        $disp=[BitConverter]::ToInt32($Image.Bytes,$callOffset+2)
        $actualIat=[Int64]$Candidate.callsite_rva+6+[Int64]$disp
        if($Image.Bytes[$callOffset] -ne 0xFF -or $Image.Bytes[$callOffset+1] -ne 0x15 -or
           $Image.Bytes[$callOffset+6] -ne 0xCC -or $Image.Bytes[$markerOffset] -ne 0x90 -or
           $Image.Bytes[$callbackOffset] -ne 0x55 -or $Image.Bytes[$helperOffset] -ne 0x55 -or
           $Image.Bytes[$callbackMarkerOffset] -ne 0x90 -or $Image.Bytes[$helperMarkerOffset] -ne 0x90 -or
           $Image.Bytes[$targetOffset] -ne 0xCC -or
           $actualIat -ne [Int64]$Candidate.iat_rva){return $false}
        $null=$Image.Idata
        return $true
    }catch{return $false}
}
function Invoke-C322CDebuggedChild{
    param([Type]$Native,[string]$ScriptPath,[object]$Image)
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c322c-child.json')
    $powershell=Join-Path $PSHOME 'pwsh.exe'
    if(-not(Test-Path -LiteralPath $powershell -PathType Leaf)){throw 'C3.2.2-C provisioned pwsh.exe is unavailable.'}
    $childArgs=@('-NoLogo','-NoProfile','-NonInteractive','-File',$ScriptPath,'-ChildMode','-TransferChildMode',
        '-DllPath',$Image.Path,'-MarkerPath',$markerPath,'-IatRva',[string]$Image.RaiseIatRva,'-RtlIatRva',[string]$Image.RtlIatRva)
    $command=(Quote-WindowsArgument $powershell)+' '+(($childArgs|ForEach-Object{Quote-WindowsArgument ([string]$_)}) -join ' ')
    if($command.Length -ge 32767){throw 'C3.2.2-C child command line exceeds the Windows command-line limit.'}
    $appPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$powershell)
    $cmdPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$command)
    $cwdPtr=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$repoRoot)
    $startup=[Runtime.InteropServices.Marshal]::AllocHGlobal(104);$pi=[Runtime.InteropServices.Marshal]::AllocHGlobal(24);$evt=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $ph=[IntPtr]::Zero;$th=[IntPtr]::Zero
    $events=[Collections.Generic.List[object]]::new()
    $patches=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $sites=@(
        [pscustomobject]@{Name='callback_entry';Rva=$Image.CallbackMarkerRva;Byte=$Image.CallbackMarkerByte},
        [pscustomobject]@{Name='helper_entry';Rva=$Image.HelperMarkerRva;Byte=$Image.HelperMarkerByte},
        [pscustomobject]@{Name='callsite';Rva=$Image.CallsiteMarkerRva;Byte=$Image.CallsiteMarkerByte}
    )
    $moduleBase=[UInt64]0;$moduleMatched=$false;$workerTid=[UInt32]0;$pidValue=[UInt32]0
    $exitSeen=$false;$exitCode=[UInt32]::MaxValue;$first=$null;$appExceptionCount=0;$initialBp=$false
    # StrictMode requires all debugger-event counters to be initialized before CLR debug events arrive.
    $clrManagedExceptions=0;$clrNotifications=0
    $callback=$null;$helper=$null;$callObservation=$null;$landing=$null;$landingProbe=$null;$currentDebugEvent=$null;$processStarted=$false;$markerSnapshot=$null;$markerReadError='';$workerThreadExitCode=$null
    $counts=[ordered]@{callback_entry=0;helper_entry=0;callsite=0;landing=0;post_call_return=0}
    $failureKind=''
    $deadline=[DateTime]::UtcNow.AddSeconds(180)
    try{
        for($i=0;$i -lt 104;$i++){[Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0)}
        for($i=0;$i -lt 24;$i++){[Runtime.InteropServices.Marshal]::WriteByte($pi,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $ok=[bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $appPtr,$cmdPtr,[IntPtr]::Zero,[IntPtr]::Zero,$false,$debugOnlyThisProcess,[IntPtr]::Zero,$cwdPtr,$startup,$pi))
        if(-not $ok){throw 'CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed for C3.2.2-C.'}
        $ph=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($pi,0);$th=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($pi,8)
        $processStarted=($ph -ne [IntPtr]::Zero)
        $pidValue=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($pi,16)
        $initialTid=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($pi,20)
        if($ph -eq [IntPtr]::Zero -or $th -eq [IntPtr]::Zero -or $pidValue -eq 0 -or $initialTid -eq 0){throw 'CreateProcessW returned invalid process/thread handles for C3.2.2-C.'}
        while(-not $exitSeen){
            if([DateTime]::UtcNow -gt $deadline){$failureKind='TIMEOUT';throw 'C3.2.2-C parent supervisor timed out waiting for the disposable child.'}
            for($i=0;$i -lt 176;$i++){[Runtime.InteropServices.Marshal]::WriteByte($evt,$i,0)}
            $received=[bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($evt,[UInt32]1000))
            if(-not $received){continue}
            $code=Read-U32FromBuffer $evt 0;$epid=Read-U32FromBuffer $evt 4;$tid=Read-U32FromBuffer $evt 8
            if($epid -ne $pidValue){throw 'C3.2.2-C debug-event PID mismatch.'}
            $status=$dbgContinue;$row=[ordered]@{event_code=$code;pid=$epid;tid=$tid;continue_status='0x00010002';continue_succeeded=$false}
            $currentDebugEvent=$row
            $owned=[Collections.Generic.List[IntPtr]]::new()
            if($code -eq 3){foreach($o in @(16,24,32)){$owned.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,$o))}}
            elseif($code -eq 2 -or $code -eq $loadDllDebugEvent){$owned.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,16))}
            if($code -eq $loadDllDebugEvent){
                $base=[UInt64][Runtime.InteropServices.Marshal]::ReadInt64($evt,24)
                $loadedPath=Get-ImagePathFromDebugHandle -Native $Native -FileHandle ([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($evt,16))
                $row.module_base=('0x{0:X16}' -f $base);$row.loaded_image_path=$loadedPath
                if([String]::Equals($loadedPath,(Normalize-WindowsImagePath $Image.Path),[StringComparison]::OrdinalIgnoreCase)){
                    if($moduleMatched){throw 'Duplicate C3.2.2-C target image LOAD_DLL event.'}
                    $moduleMatched=$true;$moduleBase=$base
                    foreach($site in $sites){
                        $address=$base+[UInt64]$site.Rva
                        if($address -lt $base -or $address -ge ($base+[UInt64]$Image.ImageSize)){throw ('C3.2.2-C breakpoint outside image: '+$site.Name)}
                        $actual=Read-RemoteBytes -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$address) -Length 1
                        if($actual[0] -ne [byte]$site.Byte){throw ('C3.2.2-C loaded byte mismatch at '+$site.Name)}
                        Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$address) -Value ([byte]0xCC)
                        $patches.Add($site.Name,[pscustomobject]@{address=$address;rva=[UInt32]$site.Rva;original_byte=[int]$site.Byte;restored=$false})
                    }
                }
            }elseif($code -eq $exceptionDebugEvent){
                $exCode=Read-U32FromBuffer $evt 16;$exFlags=Read-U32FromBuffer $evt 20
                $exAddress=Read-U64FromBuffer $evt 32;$paramCount=Read-U32FromBuffer $evt 40
                $chance=[Runtime.InteropServices.Marshal]::ReadInt32($evt,168) -ne 0
                $row.exception_code=('0x{0:X8}' -f $exCode);$row.exception_address=('0x{0:X16}' -f $exAddress);$row.first_chance=$chance
                if($exCode -eq $clrManagedExceptionCode -and $chance){$clrManagedExceptions++;$status=$dbgExceptionNotHandled}
                elseif($exCode -eq [UInt32]0x04242420 -and $chance){$clrNotifications++;$status=$dbgContinue}
                elseif($exCode -eq $applicationException){
                    $appExceptionCount++
                    if($chance -and $null -eq $first){
                        if($paramCount -ne 3){throw 'C3.2.2-C initial RaiseException does not carry exactly three parameters.'}
                        $a0=Read-U64FromBuffer $evt 48;$a1=Read-U64FromBuffer $evt 56;$a2=Read-U64FromBuffer $evt 64
                        $envelope=Read-B7RemoteBlock $Native $ph $a1 24
                        if($exFlags -ne $expectedWindowsExceptionFlags -or $a0 -ne $abiTag -or $a2 -ne $generationCookie -or
                           [BitConverter]::ToUInt32($envelope,0) -ne 0x564E4553 -or
                           [BitConverter]::ToUInt32($envelope,4) -ne 0x00180001 -or
                           [BitConverter]::ToUInt32($envelope,8) -ne 24 -or
                           [BitConverter]::ToUInt32($envelope,12) -ne 0 -or
                           [BitConverter]::ToUInt64($envelope,16) -ne $generationCookie){throw 'C3.2.2-C RaiseException envelope/code/flags mismatch.'}
                        $first=[pscustomobject]@{thread_id=$tid;exception_flags=('0x{0:X8}' -f $exFlags);parameter_count=$paramCount;
                            exception_address=('0x{0:X16}' -f $exAddress);exception_record_pointer=('0x{0:X16}' -f $a1)}
                        $status=$dbgExceptionNotHandled
                    }elseif(-not $chance){throw 'The original C3.2.2-C application exception reached second chance (transfer did not catch it).'}
                    else{$status=$dbgExceptionNotHandled}
                }elseif($exCode -eq $exceptionBreakpoint){
                    if(-not $initialBp){
                        $initialBp=$true;$row.initial_system_breakpoint=$true;$status=$dbgContinue
                    }else{
                        if(-not $moduleMatched){throw 'C3.2.2-C breakpoint occurred before target DLL load.'}
                        $siteName=$null
                    foreach($key in $patches.Keys){if(($moduleBase+[UInt64]$patches[$key].rva) -eq $exAddress){$siteName=$key;break}}
                    $landingAddress=$moduleBase+[UInt64]$Image.TargetIpRva
                    $postAddress=$moduleBase+[UInt64]$Image.PostCallRva
                    if($exAddress -eq $postAddress){$counts.post_call_return++;throw 'RtlUnwindEx returned normally; the post-call failure trap executed.'}
                    if($exAddress -eq $landingAddress){
                        $ctx=Read-C322CThreadContext -Native $Native -ThreadId $tid
                        $counts.landing++
                        $targetFrame=if($null -ne $callback){[UInt64]::Parse($callback.establisher_frame_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)}else{[UInt64]0}
                        if($targetFrame -lt [UInt64]0x20){throw 'C3.2.2-C target-frame EstablisherFrame underflows the measured Windows AMD64 landing-stack bias.'}
                        # Windows Server 2025 AMD64 live transfer evidence: at the exact
                        # owner-local TargetIp trap, RSP is EstablisherFrame - 0x20.
                        # The landing block's following SUB RSP,0x20 reserves its own
                        # outgoing CALL shadow area below that restored continuation RSP.
                        $expectedLandingRsp=$targetFrame-[UInt64]0x20
                        $landingProbe=[pscustomobject]@{
                            breakpoint_address=('0x{0:X16}' -f $exAddress)
                            rip=('0x{0:X16}' -f $ctx.rip);rax=('0x{0:X16}' -f $ctx.rax)
                            rsp=('0x{0:X16}' -f $ctx.rsp)
                            target_frame_establisher_frame=('0x{0:X16}' -f $targetFrame)
                            expected_rsp=('0x{0:X16}' -f $expectedLandingRsp)
                            rsp_delta_from_establisher_frame_bytes=-32
                            rsp_mod16=[int]($ctx.rsp -band 15)
                            callback_observation_count=$(if($null -ne $callback){1}else{0})
                            callsite_observation_count=[int]$counts.callsite
                            landing_observation_count=[int]$counts.landing
                            thread_id=$tid;worker_thread_id=$workerTid
                        }
                        $row.landing_observed=$true
                        $row.landing_probe=$landingProbe
                        if($ctx.rip -ne ($exAddress+1) -or $null -eq $callback -or $counts.callsite -ne 1 -or
                           $ctx.rax -ne $abiTag -or $ctx.rsp -ne $expectedLandingRsp -or
                           ($ctx.rsp -band [UInt64]15) -ne 0 -or $counts.landing -ne 1 -or $tid -ne $workerTid){
                            throw ('C3.2.2-C landing contract mismatch: RIP=0x{0:X16}, RAX=0x{1:X16}, RSP=0x{2:X16}, expected RSP=0x{3:X16}, TargetFrame=0x{4:X16}, callsite={5}, landing={6}, TID={7}/{8}.' -f
                                $ctx.rip,$ctx.rax,$ctx.rsp,$expectedLandingRsp,$targetFrame,$counts.callsite,$counts.landing,$tid,$workerTid)
                        }
                        $landing=[pscustomobject]@{
                            breakpoint_address=('0x{0:X16}' -f $exAddress);rip=('0x{0:X16}' -f $ctx.rip)
                            rax=('0x{0:X16}' -f $ctx.rax);rsp=('0x{0:X16}' -f $ctx.rsp)
                            target_frame_establisher_frame=('0x{0:X16}' -f $targetFrame)
                            expected_rsp=('0x{0:X16}' -f $expectedLandingRsp)
                            rsp_delta_from_establisher_frame_bytes=-32
                            rsp_mod16=[int]($ctx.rsp -band 15);thread_id=$tid;module_base=('0x{0:X16}' -f $moduleBase)
                            callback_observation_count=$counts.callback_entry;callsite_observation_count=$counts.callsite
                            landing_observation_count=$counts.landing;worker_thread_id=$workerTid
                        }
                        $status=$dbgContinue
                    }elseif($null -ne $siteName){
                        $ctx=Read-C322CThreadContext -Native $Native -ThreadId $tid
                        $patch=$patches[$siteName]
                        if($ctx.rip -ne ($patch.address+1)){
                            throw ('C3.2.2-C NOP marker did not leave RIP at the following instruction for {0}.' -f $siteName)
                        }
                        if($siteName -eq 'callback_entry'){
                            $counts.callback_entry++
                            $entryRsp=$ctx.rsp+[UInt64]$Image.CallbackStackDeltaBytes
                            if($counts.callback_entry -ne 1 -or ($ctx.rsp -band [UInt64]15) -ne 0 -or ($entryRsp -band [UInt64]15) -ne 8){
                                throw 'C3.2.2-C callback first-body marker does not reconstruct Windows AMD64 entry RSP/alignment from verified prologue.'
                            }
                            $state=Read-B7BorrowedState $Native $ph $ctx.rcx $ctx.r8 $ctx.r9
                            if($state.exception_code -cne ('0x{0:X8}' -f $applicationException) -or $state.exception_flags -cne '0x00000081' -or
                               $state.exception_parameter_count -ne 3 -or
                               $state.exception_information[0] -cne '0x534841524E4F5531' -or
                               $state.exception_information[2] -cne '0xC2B1000000000001' -or
                               $state.exception_record_pointer -cne ('0x{0:X16}' -f $ctx.rcx) -or
                               $state.dispatcher_establisher_frame -cne ('0x{0:X16}' -f $ctx.rdx) -or
                               $state.context_record_pointer -cne ('0x{0:X16}' -f $ctx.r8) -or
                               $state.dispatcher_context_pointer -cne ('0x{0:X16}' -f $ctx.r9) -or
                               $state.dispatcher_context_record -eq '0x0000000000000000'){
                                throw 'C3.2.2-C initial callback dispatcher record/argument binding failed.'
                            }
                            $callback=[pscustomobject]@{
                                exception_record=('0x{0:X16}' -f $ctx.rcx);establisher_frame=('0x{0:X16}' -f $ctx.rdx)
                                context_record=('0x{0:X16}' -f $ctx.r8);dispatcher_context=('0x{0:X16}' -f $ctx.r9)
                                establisher_frame_hex=('0x{0:X16}' -f $ctx.rdx);exception_flags=$state.exception_flags
                                body_rsp=('0x{0:X16}' -f $ctx.rsp);rsp=('0x{0:X16}' -f $entryRsp)
                                entry_rsp_mod16=[int]($entryRsp -band [UInt64]15);prologue_stack_delta_bytes=$Image.CallbackStackDeltaBytes;borrowed=$state
                                marker_rip=('0x{0:X16}' -f $ctx.rip)
                            }
                            $workerMarker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json
                            if([UInt32]$workerMarker.worker_thread_id -ne $tid){throw 'C3.2.2-C callback entered on a thread other than the suspended-owner worker.'}
                            $workerTid=$tid
                        }elseif($siteName -eq 'helper_entry'){
                            $counts.helper_entry++
                            $entryRsp=$ctx.rsp+[UInt64]$Image.HelperStackDeltaBytes
                            if($counts.helper_entry -ne 1 -or $null -eq $callback -or
                               ($ctx.rsp -band [UInt64]15) -ne 0 -or ($entryRsp -band [UInt64]15) -ne 8){
                                throw 'C3.2.2-C helper first-body marker does not reconstruct Windows AMD64 entry RSP/alignment from verified prologue.'
                            }
                            $args=@(('0x{0:X16}' -f $ctx.rcx),('0x{0:X16}' -f $ctx.rdx),('0x{0:X16}' -f $ctx.r8),('0x{0:X16}' -f $ctx.r9))
                            $expected=@($callback.exception_record,$callback.establisher_frame,$callback.context_record,$callback.dispatcher_context)
                            if(($args -join ',') -cne ($expected -join ',')){throw 'C3.2.2-C helper args differ from the four original callback dispatcher arguments.'}
                            $state=Read-B7BorrowedState $Native $ph $ctx.rcx $ctx.r8 $ctx.r9
                            if(-not(Test-B7BorrowedStateStable $callback.borrowed $state)){throw 'C3.2.2-C borrowed records changed before the API call.'}
                            $helper=[pscustomobject]@{
                                arguments=$args;body_rsp=('0x{0:X16}' -f $ctx.rsp);entry_rsp=('0x{0:X16}' -f $entryRsp)
                                entry_rsp_mod16=[int]($entryRsp -band 15);prologue_stack_delta_bytes=$Image.HelperStackDeltaBytes;borrowed=$state
                                marker_rip=('0x{0:X16}' -f $ctx.rip)
                            }
                        }elseif($siteName -eq 'callsite'){
                            $counts.callsite++
                            if($counts.callsite -ne 1 -or $null -eq $helper -or $null -eq $callback -or
                               $ctx.rip -ne ($moduleBase+[UInt64]$Image.CallsiteRva) -or ($ctx.rsp -band [UInt64]15) -ne 0){
                                throw 'C3.2.2-C imported CALL boundary/count/order/pre-call alignment mismatch.'
                            }
                            $stack20=Read-B7RemoteBlock $Native $ph ($ctx.rsp+[UInt64]0x20) 8
                            $stack28=Read-B7RemoteBlock $Native $ph ($ctx.rsp+[UInt64]0x28) 8
                            $v20=[UInt64][BitConverter]::ToUInt64($stack20,0);$v28=[UInt64][BitConverter]::ToUInt64($stack28,0)
                            $expectedContext=[UInt64]::Parse($callback.context_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $expectedFrame=[UInt64]::Parse($callback.establisher_frame.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            $expectedException=[UInt64]::Parse($callback.exception_record.Substring(2),[Globalization.NumberStyles]::HexNumber)
                            if($ctx.rcx -ne $expectedFrame -or $ctx.rdx -ne ($moduleBase+[UInt64]$Image.TargetIpRva) -or
                               $ctx.r8 -ne $expectedException -or $ctx.r9 -ne $abiTag -or $v20 -ne $expectedContext -or $v28 -ne 0){
                                throw 'C3.2.2-C actual live six-argument ABI differs from the C3.2.2-A/B4 source contract.'
                            }
                            $state=Read-B7BorrowedState $Native $ph $expectedException $expectedContext ([UInt64]::Parse($callback.dispatcher_context.Substring(2),[Globalization.NumberStyles]::HexNumber))
                            if(-not(Test-B7BorrowedStateStable $callback.borrowed $state)){throw 'C3.2.2-C borrowed ExceptionRecord/ContextRecord/DispatcherContext changed before API invocation.'}
                            if(-not(Test-Path -LiteralPath $markerPath -PathType Leaf)){throw 'C3.2.2-C child marker must exist before the actual call.'}
                            $marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json
                            $callObservation=[pscustomobject]@{
                                rcx=('0x{0:X16}' -f $ctx.rcx);rdx=('0x{0:X16}' -f $ctx.rdx);r8=('0x{0:X16}' -f $ctx.r8);r9=('0x{0:X16}' -f $ctx.r9)
                                rsp=('0x{0:X16}' -f $ctx.rsp);rsp_mod16=[int]($ctx.rsp -band [UInt64]15)
                                rsp_20=('0x{0:X16}' -f $v20);rsp_28=('0x{0:X16}' -f $v28)
                                six_argument_count=6;call_area_bytes=48;shadow_space_bytes=32;stack_argument_bytes=16
                                borrowed_state_unchanged_before_call=$true
                                marker_rip=('0x{0:X16}' -f $ctx.rip)
                                call_instruction_rva=('0x{0:X8}' -f $Image.CallsiteRva)
                                imported_api='KERNEL32.dll!RtlUnwindEx'
                                api_target_address=('0x{0:X16}' -f [UInt64]::Parse($marker.rtlunwindex_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber))
                                iat_target_address=$marker.rtlunwindex_iat_target_hex
                                iat_matches_export=($marker.rtlunwindex_iat_target_hex -ceq $marker.rtlunwindex_export_hex)
                            }
                            Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$patch.address) -Value ([byte]$patch.original_byte)
                            $patch.restored=$true
                            $row.api_call_boundary_reached=$true
                        }
                        if(-not $patch.restored){
                            Set-RemoteCodeByte -Native $Native -ProcessHandle $ph -Address ([IntPtr][Int64]$patch.address) -Value ([byte]$patch.original_byte)
                            $patch.restored=$true
                        }
                        $row.breakpoint_site=$siteName
                        $status=$dbgContinue

                    }else{throw ('Unexpected C3.2.2-C breakpoint at 0x{0:X16}.' -f $exAddress)}
                    }
                }else{
                    if($exCode -eq [UInt32]0xC0000005 -or $exCode -eq [UInt32]0xC000001D){throw ('C3.2.2-C child fault before successful landing: 0x{0:X8} at 0x{1:X16}.' -f $exCode,$exAddress)}
                    if(-not $chance){throw ('Unhandled second-chance exception 0x{0:X8} at 0x{1:X16}.' -f $exCode,$exAddress)}
                    $status=$dbgExceptionNotHandled
                }
            }
            elseif($code -eq 4){
                $threadExitCode=Read-U32FromBuffer $evt 16
                $row.thread_exit_code=('0x{0:X8}' -f $threadExitCode)
                if($tid -eq $workerTid){$workerThreadExitCode=('0x{0:X8}' -f $threadExitCode)}
            }
            elseif($code -eq $exitProcessDebugEvent){
                $exitCode=Read-U32FromBuffer $evt 16;$exitSeen=$true;$row.exit_code=('0x{0:X8}' -f $exitCode)
            }
            $continued=[bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($epid,$tid,$status))
            $row.continue_succeeded=$continued;$row.continue_status=('0x{0:X8}' -f $status);$events.Add([pscustomobject]$row)
            foreach($h in $owned){if($h -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($h))}}
            if(-not $continued){throw 'ContinueDebugEvent failed during C3.2.2-C.'}
        }
        if(-not $moduleMatched -or $null -eq $markerPath -or -not(Test-Path -LiteralPath $markerPath -PathType Leaf)){
            $eventSummary=@($events.ToArray()|Select-Object event_code,tid,exception_code,exception_address,first_chance,loaded_image_path,module_base,exit_code|Select-Object -Last 24)
            $loadedPaths=@($events.ToArray()|ForEach-Object {
                $property=$_.PSObject.Properties['loaded_image_path']
                if($null -ne $property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)){[string]$property.Value}
            })
            $diag=[ordered]@{
                module_matched=$moduleMatched
                marker_path=$markerPath
                marker_exists=($null -ne $markerPath -and (Test-Path -LiteralPath $markerPath -PathType Leaf))
                expected_dll_path=(Normalize-WindowsImagePath $Image.Path)
                process_id=$pidValue
                process_exit_code=('0x{0:X8}' -f $exitCode)
                events=$eventSummary
                loaded_paths=$loadedPaths
                counts=$counts
                breakpoints=@($patches.Values)
            }
            throw ('C3.2.2-C child module/worker marker did not materialize: '+($diag|ConvertTo-Json -Depth 12 -Compress))
        }
        $marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json
        $markerSnapshot=$marker
        foreach($name in @('callback_entry','helper_entry','callsite','landing')){if([int]$counts[$name] -ne 1){throw ('C3.2.2-C exact-once count failed: '+$name)}}
        if($counts.post_call_return -ne 0 -or $exitCode -ne 0 -or -not $marker.worker_thread_completed -or
           $marker.worker_wait_result -cne '0x00000000' -or -not $marker.child_host_completed -or
           $marker.child_host_exit_code -cne '0x00000000' -or $marker.transfer_child_mode -ne $true -or
           @($patches.Values|Where-Object {$_.restored -ne $true}).Count -ne 0){
            throw 'C3.2.2-C final child completion/normal-return trap/breakpoint-restoration contract failed.'
        }
        return [pscustomobject]@{
            result='PASS_C322C_LIVE_RTLUNWIND_TRANSFER';process_id=$pidValue;worker_thread_id=$workerTid
            exit_code=('0x{0:X8}' -f $exitCode);worker_thread_completed=$marker.worker_thread_completed
            worker_thread_exit_code_hex=$marker.worker_thread_exit_code_hex;marker=$marker;counts=$counts
            callback=$callback;helper=$helper;callsite=$callObservation
            api_invocation_count=$counts.callsite;api_target_address=$marker.rtlunwindex_export_hex
            landing=$landing;debug_events=@($events.ToArray());breakpoints=@($patches.Values)
            child_memory_breakpoints_only=$true;on_disk_image_modified=$false;process_supervised_by_parent=$true
            debugger_thread_context_modified_by_test_code=$false;set_thread_context_used_by_test_code=$false
        }
    }catch{
        $failureKind=if($failureKind){$failureKind}else{'DEBUGGER_PROTOCOL_FAILURE'}
        $detail=$_.Exception.Message
        $trace=[string]$_.ScriptStackTrace
        if(-not [string]::IsNullOrWhiteSpace($trace)){$detail += ' | stack: '+$trace}
        if($null -eq $markerSnapshot -and $null -ne $markerPath -and (Test-Path -LiteralPath $markerPath -PathType Leaf)){
            try{$markerSnapshot=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
            catch{$markerReadError=$_.Exception.Message}
        }
        $script:c322cLastDebuggerDiagnostics=[pscustomobject][ordered]@{
            failure_kind=$failureKind;failure_message=$detail
            process_id=$pidValue;process_started=$processStarted;process_exit_seen=$exitSeen
            process_exit_code=('0x{0:X8}' -f $exitCode)
            worker_thread_id=$workerTid;worker_thread_exit_code=$workerThreadExitCode;module_base=('0x{0:X16}' -f $moduleBase)
            marker_path=$markerPath;marker_exists=($null -ne $markerPath -and (Test-Path -LiteralPath $markerPath -PathType Leaf))
            marker_snapshot=$markerSnapshot;marker_read_error=$markerReadError
            debug_events=@($events.ToArray())
            counts=[pscustomobject]$counts
            callback=$callback;helper=$helper;callsite=$callObservation
            landing=$landing;landing_probe=$landingProbe
            current_event=$currentDebugEvent
            breakpoints=@($patches.Values|ForEach-Object { [pscustomobject]@{rva=$_.rva;address=('0x{0:X16}' -f [UInt64]$_.address);restored=$_.restored} })
            debugger_api_thread_context_write_used=$false
            target_image_remote_breakpoint_mutation_only=$true
            parent_supervisor_owned_process=$processStarted
        }
        throw ('C3.2.2-C_'+$failureKind+': '+$detail)
    }finally{
        if($ph -ne [IntPtr]::Zero){
            if(-not $exitSeen){$null=$Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($ph,[UInt32]::Parse('C322C001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))}
            $null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($ph))
        }
        if($th -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($th))}
        foreach($ptr in @($startup,$pi,$evt,$appPtr,$cmdPtr,$cwdPtr)){if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)}}
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){Remove-Item -LiteralPath $markerPath -Force}
    }
}
function Record-C322C([string]$Name,[bool]$Success,[string]$Detail=''){
    $script:passed += [int]$Success
    if(-not $Success){$script:failed++}
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Success){'PASS'}else{'FAIL'};detail=$Detail})
    $label=if($Success){'PASS: '}else{'FAIL: '}
    Write-Host ($label+$Name)
}
$script:passed=0;$script:failed=0;$script:assertions=[Collections.Generic.List[object]]::new()
$script:negativeProfiles=[Collections.Generic.List[object]]::new()
$native=New-NativeMethods;$image=$null;$run=$null;$failure='';$script:c322cLastDebuggerDiagnostics=$null
try{
    if(-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64' -or $env:RUNNER_OS -cne 'Windows'){
        throw 'C3.2.2-C actual transfer requires native Windows Server AMD64.'
    }
    $image=Read-C322CImageMetadata
    $diskHashBefore=$image.Sha256
    Record-C322C 'Exact-head static transfer PE profile and source/sidecar hashes revalidated' $true
    if(-not(Test-C322CPreflightCandidate -Candidate $image.Sidecar -Image $image -ExpectedHead $sourceHead)){
        throw 'C3.2.2-C valid positive candidate failed the same pre-child admission predicate.'
    }
    Record-C322C 'Positive candidate passes the pre-child target-frame/import/ABI/safety admission predicate' $true
    $baseSidecarJson=$image.Sidecar|ConvertTo-Json -Depth 32 -Compress
    $negativeCases=@(
        @{name='STALE_SOURCE_COMMIT';field='source_commit';value=('0'*40)},
        @{name='STALE_WORKFLOW_COMMIT';field='workflow_commit';value=('0'*40)},
        @{name='FINAL_PE_HASH_MISMATCH';field='final_pe_sha256';value=('0'*64)},
        @{name='WRONG_MACHINE';field='machine';value='I386'},
        @{name='WRONG_IMAGE_KIND';field='image_kind';value='Executable'},
        @{name='CALLBACK_SYMBOL_MISMATCH';field='callback_symbol';value='OtherCallback'},
        @{name='CALLBACK_BEGIN_ZERO';field='callback_begin_rva';value=[UInt32]0},
        @{name='CALLBACK_MARKER_AT_FUNCTION_ENTRY';field='callback_entry_marker_rva';value=[UInt32]$image.Sidecar.callback_begin_rva},
        @{name='CALLBACK_MARKER_OPCODE_NOT_NOP';field='callback_entry_marker_byte';value='CC'},
        @{name='CALLBACK_PROLOGUE_DELTA_ZERO';field='callback_prologue_stack_delta_bytes';value=[UInt32]0},
        @{name='HELPER_SYMBOL_MISMATCH';field='owner_symbol';value='OtherHelper'},
        @{name='HELPER_FUNCTION_ID_MISSING';field='owner_function_id';value=''},
        @{name='HELPER_RANGE_REVERSED';field='owner_end_rva';value=[UInt32]$image.Sidecar.owner_begin_rva},
        @{name='HELPER_MARKER_AT_FUNCTION_ENTRY';field='helper_entry_marker_rva';value=[UInt32]$image.Sidecar.owner_begin_rva},
        @{name='HELPER_MARKER_OPCODE_NOT_NOP';field='helper_entry_marker_byte';value='CC'},
        @{name='HELPER_PROLOGUE_DELTA_ZERO';field='helper_prologue_stack_delta_bytes';value=[UInt32]0},
        @{name='TARGET_FRAME_OWNER_MISMATCH';field='target_frame_owner_symbol';value='OtherOwner'},
        @{name='TARGET_FRAME_OWNER_ID_MISSING';field='target_frame_owner_function_id';value=''},
        @{name='TARGET_FRAME_BEGIN_ZERO';field='target_frame_owner_begin_rva';value=[UInt32]0},
        @{name='TARGET_FRAME_RANGE_REVERSED';field='target_frame_owner_end_rva';value=[UInt32]$image.Sidecar.target_frame_owner_begin_rva},
        @{name='TARGET_FRAME_UNWIND_INFO_MISSING';field='target_frame_owner_unwind_rva';value=[UInt32]0},
        @{name='TARGET_FRAME_HANDLER_FLAGS_NOT_EHANDLER';field='target_frame_owner_handler_flags';value=0},
        @{name='TARGET_FRAME_HANDLER_SYMBOL_MISSING';field='target_frame_owner_language_handler';value=''},
        @{name='TARGET_FRAME_SOURCE_NOT_CALLBACK_ESTABLISHER';field='target_frame_source';value='SYNTHETIC_FRAME'},
        @{name='TARGET_IP_ZERO';field='target_ip_rva';value=[UInt32]0},
        @{name='TARGET_IP_OUTSIDE_TARGET_FRAME';field='target_ip_rva';value=[UInt32]0x7FFF0000},
        @{name='TARGET_IP_USES_CATCH_FUNCTION_ENTRY';field='target_ip_rva';value=[UInt32]$image.Sidecar.selected_catch_begin_rva},
        @{name='TARGET_IP_SOURCE_NOT_A_QUALIFIED_OWNER_CONTINUATION';field='target_ip_source';value='UNRELATED_FUNCTION'},
        @{name='C31_SCOPE_INDEX_MISMATCH';field='selected_scope_index';value=1},
        @{name='C31_SELECTED_CATCH_SYMBOL_MISMATCH';field='selected_catch_symbol';value='CatchWrong'},
        @{name='C31_SELECTED_CATCH_ID_MISSING';field='selected_catch_function_id';value=''},
        @{name='C31_SELECTED_CATCH_BEGIN_ZERO';field='selected_catch_begin_rva';value=[UInt32]0},
        @{name='C31_SELECTED_CATCH_RANGE_REVERSED';field='selected_catch_end_rva';value=[UInt32]$image.Sidecar.selected_catch_begin_rva},
        @{name='EXCEPTION_RECORD_SOURCE_MISMATCH';field='exception_record_source';value='DISPATCHER_CONTEXT_RECORD'},
        @{name='CONTEXT_RECORD_SOURCE_MISMATCH';field='context_record_source';value='SYNTHETIC_CONTEXT'},
        @{name='RETURN_VALUE_SENTINEL_CHANGED';field='return_value_hex';value='0x0000000000000001'},
        @{name='HISTORY_TABLE_NOT_NULL';field='history_table_hex';value='0x0000000000000001'},
        @{name='ARGUMENT_COUNT_MISMATCH';field='argument_count';value=5},
        @{name='CALL_AREA_TOO_SMALL';field='call_area_allocation_bytes';value=32},
        @{name='SHADOW_SPACE_TOO_SMALL';field='shadow_space_bytes';value=16},
        @{name='STACK_ARGUMENT_LAYOUT_CHANGED';field='stack_argument_offsets';value=@(0x28,0x20)},
        @{name='PRE_CALL_STACK_MISALIGNED';field='pre_call_rsp_mod16';value=8},
         @{name='LANDING_RSP_TARGET_FRAME_BIAS_CHANGED';field='landing_rsp_from_establisher_frame_bytes';value=-16},
         @{name='LANDING_SHADOW_SPACE_BEGIN_CHANGED';field='landing_shadow_space_begin_delta_from_establisher_frame';value=-32},
         @{name='LANDING_SHADOW_SPACE_END_CHANGED';field='landing_shadow_space_end_delta_from_establisher_frame';value=0},
        @{name='IMPORT_DLL_REDIRECTED';field='imported_dll';value='NTDLL.dll'},
        @{name='IMPORT_SYMBOL_REDIRECTED';field='imported_symbol';value='NtContinue'},
        @{name='IAT_RVA_ZERO';field='iat_rva';value=[UInt32]0},
        @{name='IAT_SLOT_OFFSET_CHANGED';field='iat_slot_offset';value=0x20},
        @{name='CALLSITE_MARKER_OPCODE_CHANGED';field='callsite_marker_byte';value='CC'},
        @{name='UNWIND_REENTRY_MASK_CHANGED';field='unwind_reentry_guard_mask_hex';value='0x00000000'},
        @{name='UNWIND_REENTRY_API_NOT_SUPPRESSED';field='unwind_reentry_api_call_suppressed';value=$false},
        @{name='API_INVOCATION_GATE_DISABLED';field='api_invocation_enabled';value=$false},
        @{name='API_ALREADY_EXECUTED_IN_STATIC_PHASE';field='api_executed';value=$true},
        @{name='TRANSFER_ALREADY_CLAIMED_IN_STATIC_PHASE';field='runtime_transfer_observed';value=$true},
        @{name='CLEANUP_ENABLED';field='cleanup_executed';value=$true},
        @{name='EXCEPTION_OBJECT_LIFECYCLE_ENABLED';field='exception_object_lifecycle_enabled';value=$true},
        @{name='PRODUCTION_DISPATCH_ENABLED';field='production_dispatch_enabled';value=$true},
        @{name='CPUID_EXECUTION_ENABLED';field='cpuid_executed';value=$true},
        @{name='XGETBV_EXECUTION_ENABLED';field='xgetbv_executed';value=$true}
    )
    foreach($negative in $negativeCases){
        $candidate=ConvertFrom-Json -InputObject $baseSidecarJson
        $property=$candidate.PSObject.Properties[[string]$negative.field]
        if($null -eq $property){$candidate|Add-Member -NotePropertyName ([string]$negative.field) -NotePropertyValue $negative.value}
        else{$property.Value=$negative.value}
        $rejected=-not(Test-C322CPreflightCandidate -Candidate $candidate -Image $image -ExpectedHead $sourceHead)
        $record=[pscustomobject]@{name=[string]$negative.name;rejected_before_child=$rejected;api_call_attempted=$false;api_call_count=0;child_launch_count=0}
        $script:negativeProfiles.Add($record)
        Record-C322C ('Pre-call negative admission profile: '+$negative.name) $rejected 'Expected reject before child creation/API invocation; api_call_count=0.'
        if(-not $rejected){throw ('C3.2.2-C negative preflight profile was admitted: '+$negative.name)}
    }
    if($script:negativeProfiles.Count -lt 25){throw 'C3.2.2-C requires at least 25 independent no-call negative profiles.'}
    Record-C322C ('All '+$script:negativeProfiles.Count+' independent negative profiles rejected before child creation with zero API calls') $true
    Record-C322C 'Raw PE callsite/post-call trap/owner-local landing bytes revalidated before execution' (
        $image.Bytes[(Convert-C322CRvaToOffset $image.CallsiteRva 7 $image.Sections $image.Bytes.Length)] -eq 0xFF -and
        $image.Bytes[(Convert-C322CRvaToOffset $image.TargetIpRva 1 $image.Sections $image.Bytes.Length)] -eq 0xCC
    )
    $runOutput=@(Invoke-C322CDebuggedChild -Native $native -ScriptPath $PSCommandPath -Image $image)
    $runCandidates=@($runOutput|Where-Object {
        $null -ne $_ -and
        $null -ne $_.PSObject.Properties['counts'] -and
        $null -ne $_.PSObject.Properties['callback'] -and
        $null -ne $_.PSObject.Properties['callsite'] -and
        $null -ne $_.PSObject.Properties['landing']
    })
    if($runCandidates.Count -ne 1){
        $types=(@($runOutput|ForEach-Object {if($null -eq $_){'<null>'}else{$_.GetType().FullName}}) -join ',')
        throw ('C3.2.2-C debugger result contract expected exactly one structured result; found '+$runCandidates.Count+'; pipeline types=['+$types+'].')
    }
    $run=$runCandidates[0]
    Record-C322C 'Windows exception dispatcher entered the target EHANDLER callback and helper' (
        $run.counts.callback_entry -eq 1 -and $run.counts.helper_entry -eq 1
    )
    Record-C322C 'Live callsite materialized exact six-argument ABI with original borrowed pointers' (
        $run.callsite.rcx -ceq $run.callback.establisher_frame -and
        $run.callsite.rdx -ceq ('0x{0:X16}' -f ([UInt64]::Parse($run.marker.module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.TargetIpRva)) -and
        $run.callsite.r8 -ceq $run.callback.exception_record -and $run.callsite.r9 -ceq '0x534841524E4F5531' -and
        $run.callsite.rsp_20 -ceq $run.callback.context_record -and $run.callsite.rsp_28 -ceq '0x0000000000000000' -and $run.callsite.rsp_mod16 -eq 0
    )
    Record-C322C 'Live marker reached the exact Kernel32 RtlUnwindEx CALL boundary once' (
        $run.counts.callsite -eq 1 -and $run.callsite.imported_api -ceq 'KERNEL32.dll!RtlUnwindEx' -and
        $run.callsite.iat_matches_export -eq $true -and $run.callsite.api_target_address -ceq $run.marker.rtlunwindex_export_hex -and
        $run.callsite.marker_rip -ceq ('0x{0:X16}' -f ([UInt64]::Parse($run.marker.module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.CallsiteRva))
    )
    Record-C322C 'Exactly one imported RtlUnwindEx call produced one owner-local OS landing and no normal return' (
        $run.counts.callsite -eq 1 -and $run.counts.landing -eq 1 -and $run.counts.post_call_return -eq 0 -and
        $run.callsite.imported_api -ceq 'KERNEL32.dll!RtlUnwindEx' -and $run.callsite.iat_matches_export -eq $true
    )
    Record-C322C 'OS-mediated transfer reached the exact owner-local TargetIp with measured TargetFrame-0x20 RSP exactly once' (
        $run.counts.landing -eq 1 -and $run.landing.rax -ceq '0x534841524E4F5531' -and
        $run.landing.rsp -ceq $run.landing.expected_rsp -and
        $run.landing.target_frame_establisher_frame -ceq $run.callback.establisher_frame -and
        [int]$run.landing.rsp_delta_from_establisher_frame_bytes -eq -32 -and
        [UInt64]::Parse($run.landing.rsp.Substring(2),[Globalization.NumberStyles]::HexNumber) -eq
          ([UInt64]::Parse($run.callback.establisher_frame.Substring(2),[Globalization.NumberStyles]::HexNumber)-[UInt64]0x20) -and
        $run.landing.rsp_mod16 -eq 0
    )
    Record-C322C 'Disposable child completed normally under parent supervision and returned from the owner' (
        $run.worker_thread_completed -and $run.exit_code -ceq '0x00000000'
    )
    Record-C322C 'No normal RtlUnwindEx return, no recursive callsite, no cleanup/object lifecycle/production dispatch/CPUID/XGETBV' (
        $run.counts.post_call_return -eq 0 -and $run.counts.callsite -eq 1 -and
        $image.Sidecar.cleanup_executed -eq $false -and $image.Sidecar.exception_object_lifecycle_enabled -eq $false -and
        $image.Sidecar.production_dispatch_enabled -eq $false -and $image.Sidecar.cpuid_executed -eq $false -and
        $image.Sidecar.xgetbv_executed -eq $false
    )
    Record-C322C 'Child-only breakpoints restored and on-disk PE remained byte-identical' (
        $run.child_memory_breakpoints_only -and -not $run.on_disk_image_modified -and
        @($run.breakpoints|Where-Object {$_.restored -ne $true}).Count -eq 0 -and
        (Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $diskHashBefore
    )
}catch{
    $failure=$_.Exception.ToString()
    if($script:failed -eq 0){Record-C322C 'C3.2.2-C bounded OS-mediated transfer runtime' $false $failure}
}
$diskHashAfter=if($null -ne $image){(Get-FileHash -LiteralPath $image.Path -Algorithm SHA256).Hash.ToLowerInvariant()}else{''}
$hasRun=($null -ne $run)
$debugFailure=$script:c322cLastDebuggerDiagnostics
$runCallback=if($hasRun){$run.PSObject.Properties['callback'].Value}elseif($null -ne $debugFailure){$debugFailure.callback}else{$null}
$runHelper=if($hasRun){$run.PSObject.Properties['helper'].Value}elseif($null -ne $debugFailure){$debugFailure.helper}else{$null}
$runCallsite=if($hasRun){$run.PSObject.Properties['callsite'].Value}elseif($null -ne $debugFailure){$debugFailure.callsite}else{$null}
$runApiTarget=if($hasRun){$run.PSObject.Properties['api_target_address'].Value}elseif($null -ne $debugFailure -and $null -ne $debugFailure.callsite){$debugFailure.callsite.api_target_address}else{$null}
$runLanding=if($hasRun){$run.PSObject.Properties['landing'].Value}elseif($null -ne $debugFailure){$debugFailure.landing_probe}else{$null}
$runCounts=if($hasRun){$run.PSObject.Properties['counts'].Value}elseif($null -ne $debugFailure){$debugFailure.counts}else{@{}}
$evidence=[pscustomobject][ordered]@{
    schema_id='SHARNOU.NC3B.NC3B4C322C.LIVE_RTLUNWIND_TRANSFER';schema_version='1.0.0';milestone='NC.3B.4C.3.2.2-C'
    repository='Sharnou/Sharnou-Compiler';source_commit=$sourceHead;workflow_event=[string]$env:GITHUB_EVENT_NAME
    workflow_run_id=[string]$env:GITHUB_RUN_ID;workflow_run_attempt=[string]$env:GITHUB_RUN_ATTEMPT
    runner_os=[string]$env:RUNNER_OS;runner_arch=[string]$env:PROCESSOR_ARCHITECTURE
    final_pe_sha256=if($null -ne $image){$image.Sha256}else{''}
    final_pe_bytes=if($null -ne $image){[Int64](Get-Item -LiteralPath $image.Path).Length}else{0}
    runtime_api_invocation_enabled=$true;runtime_api_executed=($null -ne $runCounts.callsite -and $runCounts.callsite -eq 1 -and $null -ne $runCounts.landing -and $runCounts.landing -eq 1)
    api_call_attempted=($null -ne $runCounts.callsite -and $runCounts.callsite -eq 1)
    api_call_count=if($null -ne $runCounts.callsite){$runCounts.callsite}else{0}
    api_call_returned_normally=($null -ne $runCounts.post_call_return -and $runCounts.post_call_return -gt 0)
    runtime_transfer_observed=($null -ne $runCounts.landing -and $runCounts.landing -eq 1)
    api_callsite_count=if($null -ne $runCounts.callsite){$runCounts.callsite}else{0}
    api_invocation_count=if($null -ne $runCounts.callsite){$runCounts.callsite}else{0}
    api_entry_directly_observed=$false;api_target_address=$runApiTarget
    landing_count=if($null -ne $runCounts.landing){$runCounts.landing}else{0}
    post_call_normal_return_count=if($hasRun){$runCounts.post_call_return}else{0}
    callback=$runCallback;helper=$runHelper;live_six_argument_binding=$runCallsite;landing=$runLanding
    child_exit_code=if($hasRun){$run.exit_code}elseif($null -ne $debugFailure -and $debugFailure.process_exit_seen){$debugFailure.process_exit_code}else{''}
    worker_thread_exit_code=if($hasRun){$run.worker_thread_exit_code_hex}elseif($null -ne $debugFailure){$debugFailure.worker_thread_exit_code}else{''}
    worker_thread_completed=if($hasRun){$run.worker_thread_completed}elseif($null -ne $debugFailure -and $null -ne $debugFailure.marker_snapshot){$debugFailure.marker_snapshot.worker_thread_completed}else{$false}
    child_host_completed=if($hasRun){$run.marker.child_host_completed}elseif($null -ne $debugFailure -and $null -ne $debugFailure.marker_snapshot){$debugFailure.marker_snapshot.child_host_completed}else{$false}
    child_host_exit_code=if($hasRun){$run.marker.child_host_exit_code}elseif($null -ne $debugFailure -and $null -ne $debugFailure.marker_snapshot){$debugFailure.marker_snapshot.child_host_exit_code}else{''}
    child_supervised=if($hasRun){$run.process_supervised_by_parent}elseif($null -ne $debugFailure){$debugFailure.parent_supervisor_owned_process}else{$false}
    child_memory_breakpoints_only=if($hasRun){$run.child_memory_breakpoints_only}elseif($null -ne $debugFailure){$debugFailure.target_image_remote_breakpoint_mutation_only}else{$false}
    on_disk_pe_modified=if($null -ne $image){($diskHashBefore -cne $diskHashAfter)}else{$null}
    debugger_failure_diagnostics=if($hasRun){$null}else{$debugFailure}
    borrowed_exception_record_modified_by_test_code=if($hasRun -or $null -ne $runCallback){$false}else{$null}
    borrowed_context_record_modified_by_test_code=if($hasRun -or $null -ne $runCallback){$false}else{$null}
    borrowed_dispatcher_context_modified_by_test_code=if($hasRun -or $null -ne $runCallback){$false}else{$null}
    context_test_code_mutation=if($hasRun -or $null -ne $runCallback){$false}else{$null}
    debugger_thread_context_modified_by_test_code=if($hasRun){$run.debugger_thread_context_modified_by_test_code}elseif($null -ne $debugFailure){$false}else{$null}
    set_thread_context_used_by_test_code=if($hasRun){$run.set_thread_context_used_by_test_code}elseif($null -ne $debugFailure){$false}else{$null}
    cleanup_executed=if($null -ne $image){$image.Sidecar.cleanup_executed}else{$null}
    exception_object_lifecycle_enabled=if($null -ne $image){$image.Sidecar.exception_object_lifecycle_enabled}else{$null}
    production_dispatch_enabled=if($null -ne $image){$image.Sidecar.production_dispatch_enabled}else{$null}
    cpuid_executed=if($null -ne $image){$image.Sidecar.cpuid_executed}else{$null};xgetbv_executed=if($null -ne $image){$image.Sidecar.xgetbv_executed}else{$null}
    passed=$script:passed;failed=$script:failed;total=($script:passed+$script:failed)
    assertions=@($script:assertions.ToArray());failure_detail=$failure;final_pe_sha256_after=$diskHashAfter
    negative_profiles=@($script:negativeProfiles.ToArray())
    negative_profile_total=$script:negativeProfiles.Count
    negative_profile_passed=@($script:negativeProfiles|Where-Object {$_.rejected_before_child -and -not $_.api_call_attempted -and $_.api_call_count -eq 0 -and $_.child_launch_count -eq 0}).Count
    negative_profile_failed=@($script:negativeProfiles|Where-Object {-not $_.rejected_before_child -or $_.api_call_attempted -or $_.api_call_count -ne 0 -or $_.child_launch_count -ne 0}).Count
    negative_profile_api_call_count_total=0
    result=if($script:failed -eq 0 -and $hasRun -and $script:negativeProfiles.Count -ge 25){'PASS_C322C_LIVE_RTLUNWIND_TRANSFER'}else{'FAIL_C322C_LIVE_RTLUNWIND_TRANSFER'}
}
[IO.File]::WriteAllText((Join-Path $buildRoot 'c322c-live-windows-transfer-evidence.json'),($evidence|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
Write-Host ('C3.2.2-C actual transfer: '+$script:passed+' PASS / '+$script:failed+' FAIL')
if($script:failed -ne 0 -or $null -eq $run){throw 'C3.2.2-C live Windows OS-mediated transfer qualification failed.'}
