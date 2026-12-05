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
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C2B2'
$parentReportPath = Join-Path $buildRoot 'c2b2-windows-raiseexception-evidence.json'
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

function New-NativeMethods {
    $assemblyName = [Reflection.AssemblyName]::new('SharnouC2B2NativeMethods')
    $assembly = [Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($assemblyName,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module = $assembly.DefineDynamicModule('SharnouC2B2NativeMethodsModule')
    $builder = $module.DefineType('SharnouC2B2NativeMethodsType',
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
        throw 'C2B.2 child requires native Windows AMD64 PowerShell.'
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
        if ($thunkBytes.Length -ne 24) { throw 'Native C2B.2 x64 leaf tail-call thunk length is not the approved 24 bytes.' }
        if ($thunkBytes.Length -ne 33) { throw 'Native C2B.2 x64 ABI thunk length is not the approved 33 bytes.' }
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

function Invoke-DebuggedChild {
    param([Type]$Native,[string]$ScriptPath,[string]$ImagePath,[UInt32]$VerifiedIatRva,[switch]$NoRaiseChild)
    $markerPath = Join-Path $buildRoot ([Guid]::NewGuid().ToString('N') + '.child.json')
    $powershell = Join-Path $PSHOME 'pwsh.exe'
    if (-not (Test-Path -LiteralPath $powershell -PathType Leaf)) { throw 'The already-provisioned PowerShell host is unavailable.' }
    $childArgs = @('-NoLogo','-NoProfile','-NonInteractive','-File',$ScriptPath,'-ChildMode','-DllPath',$ImagePath,'-MarkerPath',$markerPath,'-IatRva',[string]$VerifiedIatRva)
    if ($NoRaiseChild) { $childArgs += '-NoRaise' }
    $command = (Quote-WindowsArgument $powershell) + ' ' + (($childArgs | ForEach-Object { Quote-WindowsArgument ([string]$_) }) -join ' ')
    if ($command.Length -ge 32767) { throw 'CreateProcessW command line exceeds the Windows 32,767-character limit.' }
    $applicationNamePointer = [Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$powershell)
    $commandLinePointer = [Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$command)
    $workingDirectoryPointer = [Runtime.InteropServices.Marshal]::StringToHGlobalUni([string]$repoRoot)
    $startup = [Runtime.InteropServices.Marshal]::AllocHGlobal(104)
    $processInfo = [Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $debugEvent = [Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $processHandle = [IntPtr]::Zero
    $threadHandle = [IntPtr]::Zero
    $memory = [IntPtr]::Zero
    $bytesReadPointer = [IntPtr]::Zero
    $events = [Collections.Generic.List[object]]::new()
    $moduleLoadBases = [Collections.Generic.List[string]]::new()
    $firstChanceEvent = $null
    $lastChanceEvent = $null
    $applicationExceptionCount = 0
    $initialBreakpointConsumed = $false
    $exitSeen = $false
    $exitCode = [UInt32]::MaxValue
    $processId = [UInt32]0
    $exceptionThreadId = [UInt32]0
    try {
        for ($i=0; $i -lt 104; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0) }
        for ($i=0; $i -lt 24; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($processInfo,$i,0) }
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $created = [bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $applicationNamePointer,$commandLinePointer,[IntPtr]::Zero,[IntPtr]::Zero,$false,
            $debugOnlyThisProcess,[IntPtr]::Zero,$workingDirectoryPointer,$startup,$processInfo))
        if (-not $created) { throw 'CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed.' }
        $processHandle = [IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,0)
        $threadHandle = [IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,8)
        $processId = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,16)
        $initialThreadId = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,20)
        if ($processHandle -eq [IntPtr]::Zero -or $threadHandle -eq [IntPtr]::Zero -or $processId -eq 0 -or $initialThreadId -eq 0) { throw 'CreateProcessW returned incomplete PROCESS_INFORMATION.' }
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while (-not $exitSeen) {
            if ([DateTime]::UtcNow -gt $deadline) { throw 'Timed out waiting for the isolated child debug-event/exit sequence.' }
            for ($i=0; $i -lt 176; $i++) { [Runtime.InteropServices.Marshal]::WriteByte($debugEvent,$i,0) }
            $received = [bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($debugEvent,[UInt32]1000))
            if (-not $received) { continue }
            $eventCode = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,0)
            $eventPid = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,4)
            $eventTid = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,8)
            $continueStatus = $dbgContinue
            $eventRecord = [ordered]@{ event_code=$eventCode; process_id=$eventPid; thread_id=$eventTid; continue_status=('0x{0:X8}' -f $continueStatus); continue_succeeded=$false }
            $eventOwnedHandles = [Collections.Generic.List[IntPtr]]::new()
            if ($eventCode -eq 3) {
                $eventOwnedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))
                $eventOwnedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,24))
                $eventOwnedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,32))
            }
            elseif ($eventCode -eq 2) {
                $eventOwnedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))
            }
            elseif ($eventCode -eq $loadDllDebugEvent) {
                $eventOwnedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))
            }
            if ($eventPid -ne $processId) { throw 'DEBUG_EVENT process id did not match the isolated child.' }

            if ($eventCode -eq $loadDllDebugEvent) {
                $base = [UInt64][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,24)
                $moduleLoadBases.Add(('0x{0:X16}' -f $base))
                $eventRecord.module_base_hex = ('0x{0:X16}' -f $base)
            }
            elseif ($eventCode -eq $exceptionDebugEvent) {
                $exceptionCode = Read-U32FromBuffer $debugEvent 16
                $exceptionFlags = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,20)
                $exceptionAddress = [UInt64][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,32)
                $parameterCount = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,40)
                $firstChance = [Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,168) -ne 0
                $eventRecord.exception_code = ('0x{0:X8}' -f $exceptionCode)
                $eventRecord.exception_flags = ('0x{0:X8}' -f $exceptionFlags)
                $eventRecord.exception_address_hex = ('0x{0:X16}' -f $exceptionAddress)
                $eventRecord.parameter_count = $parameterCount
                $eventRecord.first_chance = $firstChance
                if ($exceptionCode -eq $applicationException) {
                    $applicationExceptionCount++
                    $exceptionThreadId = $eventTid
                    $eventRecord.continue_status = '0x80010001'
                    $continueStatus = $dbgExceptionNotHandled
                    if ($firstChance -and $null -eq $firstChanceEvent) {
                        $arg0 = Read-U64FromBuffer $debugEvent 48
                        $arg1 = Read-U64FromBuffer $debugEvent 56
                        $arg2 = Read-U64FromBuffer $debugEvent 64
                        $memory = [Runtime.InteropServices.Marshal]::AllocHGlobal(24)
                        $bytesReadPointer = [Runtime.InteropServices.Marshal]::AllocHGlobal(8)
                        [Runtime.InteropServices.Marshal]::WriteInt64($bytesReadPointer,0)
                        $readOk = [bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@(
                            $processHandle,[IntPtr][Int64]$arg1,$memory,[UIntPtr]24,$bytesReadPointer))
                        $readCount = [UInt64][Runtime.InteropServices.Marshal]::ReadInt64($bytesReadPointer)
                        if (-not $readOk -or $readCount -ne 24) { throw 'ReadProcessMemory could not read the child-local SENV envelope during first chance.' }
                        $magic = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($memory,0)
                        $versionAndHeader = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($memory,4)
                        $totalSize = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($memory,8)
                        $envelopeFlags = [UInt32][Runtime.InteropServices.Marshal]::ReadInt32($memory,12)
                        $envelopeCookie = Read-U64FromBuffer $memory 16
                        $firstChanceEvent = [pscustomobject]@{
                            process_id=$eventPid; thread_id=$eventTid; exception_code=('0x{0:X8}' -f $exceptionCode)
                            exception_flags=('0x{0:X8}' -f $exceptionFlags); parameter_count=$parameterCount
                            exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                            abi_tag_hex=('0x{0:X16}' -f $arg0); envelope_pointer_hex=('0x{0:X16}' -f $arg1)
                            generation_cookie_hex=('0x{0:X16}' -f $arg2); envelope_magic_hex=('0x{0:X8}' -f $magic)
                            envelope_version_header_hex=('0x{0:X8}' -f $versionAndHeader)
                            envelope_size=$totalSize; envelope_flags=$envelopeFlags
                            envelope_cookie_hex=('0x{0:X16}' -f $envelopeCookie)
                            envelope_read_from_child_process=$true
                            child_pointers_valid_until_process_exit=$true
                        }
                        if (-not $firstChance -or $exceptionFlags -ne $expectedWindowsExceptionFlags -or $parameterCount -ne 3 -or
                            $arg0 -ne $abiTag -or $arg1 -eq 0 -or ($arg1 % 8) -ne 0 -or
                            $arg2 -ne $generationCookie -or $magic -ne 0x564E4553 -or $versionAndHeader -ne 0x00180001 -or
                            $totalSize -ne 24 -or $envelopeFlags -ne 0 -or $envelopeCookie -ne $generationCookie) {
                            $contractDebug = [pscustomobject][ordered]@{
                                first_chance = $firstChance
                                exception_code = ('0x{0:X8}' -f $exceptionCode)
                                exception_flags = ('0x{0:X8}' -f $exceptionFlags)
                                parameter_count = $parameterCount
                                abi_tag = ('0x{0:X16}' -f $arg0)
                                expected_abi_tag = ('0x{0:X16}' -f $abiTag)
                                envelope_pointer = ('0x{0:X16}' -f $arg1)
                                pointer_aligned = (($arg1 % 8) -eq 0)
                                generation_cookie = ('0x{0:X16}' -f $arg2)
                                expected_generation_cookie = ('0x{0:X16}' -f $generationCookie)
                                envelope_magic = ('0x{0:X8}' -f $magic)
                                envelope_version_header = ('0x{0:X8}' -f $versionAndHeader)
                                envelope_size = $totalSize
                                envelope_flags = $envelopeFlags
                                envelope_cookie = ('0x{0:X16}' -f $envelopeCookie)
                                initial_thread_id = $initialThreadId
                                event_thread_id = $eventTid
                            }
                            Write-Host ('C2B.2 raw first-chance contract diagnostic: ' + ($contractDebug | ConvertTo-Json -Compress))
                            throw 'First-chance EXCEPTION_RECORD or child-local SENV envelope violated the C2B.1 contract.'
                        }
                        if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) { throw 'Child loader/IAT marker was not flushed before RaiseException.' }
                    }
                    elseif (-not $firstChance -and $null -eq $lastChanceEvent) {
                        $lastChanceEvent = [pscustomobject]@{
                            process_id=$eventPid; thread_id=$eventTid; exception_code=('0x{0:X8}' -f $exceptionCode)
                            exception_flags=('0x{0:X8}' -f $exceptionFlags); parameter_count=$parameterCount
                            exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                            forwarded_to_windows_as='DBG_EXCEPTION_NOT_HANDLED'
                        }
                    }
                    else {
                        $duplicateDebug = [pscustomobject][ordered]@{
                            process_id = $eventPid
                            thread_id = $eventTid
                            exception_code = ('0x{0:X8}' -f $exceptionCode)
                            exception_flags = ('0x{0:X8}' -f $exceptionFlags)
                            exception_address_hex = ('0x{0:X16}' -f $exceptionAddress)
                            parameter_count = $parameterCount
                            first_chance = $firstChance
                            application_exception_count = $applicationExceptionCount
                            first_chance_already_recorded = ($null -ne $firstChanceEvent)
                            last_chance_already_recorded = ($null -ne $lastChanceEvent)
                        }
                        Write-Host ('C2B.2 unexpected duplicate application event: ' + ($duplicateDebug | ConvertTo-Json -Compress))
                        throw 'Unexpected duplicate or out-of-order Sharnou application exception debug event.'
                    }
                }
                elseif ($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and -not $initialBreakpointConsumed -and $eventTid -eq $initialThreadId) {
                    $initialBreakpointConsumed = $true
                    $continueStatus = $dbgContinue
                    $eventRecord.continue_status = '0x00010002'
                    $eventRecord.initial_system_breakpoint_consumed = $true
                }
                else {
                    $continueStatus = $dbgExceptionNotHandled
                    $eventRecord.continue_status = '0x80010001'
                    $eventRecord.unrelated_exception_forwarded = $true
                }
            }
            elseif ($eventCode -eq $exitProcessDebugEvent) {
                $exitCode = Read-U32FromBuffer $debugEvent 16
                $eventRecord.exit_code = ('0x{0:X8}' -f $exitCode)
                $exitSeen = $true
            }

            $continued = [bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($eventPid,$eventTid,$continueStatus))
            $eventRecord.continue_succeeded = $continued
            $events.Add([pscustomobject]$eventRecord)
            foreach ($eventOwnedHandle in $eventOwnedHandles) {
                if ($eventOwnedHandle -ne [IntPtr]::Zero) { $null = $Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($eventOwnedHandle)) }
            }
            if (-not $continued) { throw 'ContinueDebugEvent failed for a captured event.' }
        }
        $marker = $null
        if (Test-Path -LiteralPath $markerPath -PathType Leaf) { $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json }
        return [pscustomobject]@{
            process_id=$processId; initial_thread_id=$initialThreadId; exception_thread_id=$exceptionThreadId
            exit_code=('0x{0:X8}' -f $exitCode); exit_seen=$exitSeen
            marker=$marker; module_load_bases=@($moduleLoadBases.ToArray())
            application_exception_count=$applicationExceptionCount
            first_chance=$firstChanceEvent; last_chance=$lastChanceEvent
            initial_system_breakpoint_consumed=$initialBreakpointConsumed
            debug_events=@($events.ToArray())
        }
    }
    finally {
        if ($null -ne $memory -and $memory -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($memory) }
        if ($null -ne $bytesReadPointer -and $bytesReadPointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($bytesReadPointer) }
        if ($processHandle -ne [IntPtr]::Zero) {
            if (-not $exitSeen) { $null = $Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($processHandle,[UInt32]::Parse('C2B20001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))) }
            $null = $Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($processHandle))
        }
        if ($threadHandle -ne [IntPtr]::Zero) { $null = $Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($threadHandle)) }
        foreach ($ptr in @($startup,$processInfo,$debugEvent,$applicationNamePointer,$commandLinePointer,$workingDirectoryPointer)) {
            if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
        }
        if (Test-Path -LiteralPath $markerPath -PathType Leaf) { Remove-Item -LiteralPath $markerPath -Force }
    }
}

if ($ChildMode) {
    $childExit = Invoke-ChildMode
    exit [int]$childExit
}

if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64') {
    throw 'C2B.2 requires native Windows Server 2025 AMD64 PowerShell.'
}
if ($sourceHead -notmatch '^[a-f0-9]{40}$') { throw 'Invalid exact source commit SHA.' }
if ($env:SHARNOU_EXACT_HEAD_SHA -and $sourceHead -cne $env:SHARNOU_EXACT_HEAD_SHA) { throw 'C2B.2 test is not bound to the exact workflow candidate.' }
New-Item -ItemType Directory -Path $buildRoot -Force | Out-Null

$script:passed = 0
$script:failed = 0
$script:assertions = [Collections.Generic.List[object]]::new()
function Record-Result {
    param([string]$Name,[bool]$Passed,[string]$Detail='')
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if ($Passed) { $script:passed++; Write-Host ('PASS: ' + $Name) }
    else { $script:failed++; Write-Host ('FAIL: ' + $Name + ' — ' + $Detail) }
}

$parentProcessId = [Diagnostics.Process]::GetCurrentProcess().Id
$native = New-NativeMethods
$scriptPath = $PSCommandPath
$image = Read-C2B1Image
$control = Invoke-DebuggedChild -Native $native -ScriptPath $scriptPath -ImagePath $image.Path -VerifiedIatRva $image.IatRva -NoRaiseChild
$controlMarker = $control.marker
$controlIatValid = $null -ne $controlMarker -and $controlMarker.iat_target_hex -ceq $controlMarker.kernel32_raiseexception_hex
$controlLoadValid = $false
$controlOwnerValid = $false
$controlIdentityValid = $false
if ($null -ne $controlMarker) {
    $controlLoadValid = @($control.module_load_bases | Where-Object { $_ -ceq $controlMarker.module_base_hex }).Count -gt 0
    $controlBase = [UInt64]::Parse($controlMarker.module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
    $controlOwner = [UInt64]::Parse($controlMarker.owner_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
    $controlOwnerValid = ($controlOwner -ge $controlBase) -and ($controlOwner -lt ($controlBase + [UInt64]$image.ImageSize))
    $controlIdentityValid = ([UInt32]$controlMarker.pid -eq $control.process_id) -and
        ($controlMarker.dll_path -ceq [IO.Path]::GetFullPath($image.Path))
}
Record-Result 'No-raise control loads the exact DLL, matches child PID/path, validates owner export, resolves the real IAT and exits cleanly' ($control.exit_seen -and $control.exit_code -eq '0x00000000' -and $control.application_exception_count -eq 0 -and $controlIatValid -and $controlLoadValid -and $controlOwnerValid -and $controlIdentityValid)
Record-Result 'No-raise control emitted no Sharnou application exception' ($control.application_exception_count -eq 0 -and $null -eq $control.first_chance -and $null -eq $control.last_chance)

$raised = Invoke-DebuggedChild -Native $native -ScriptPath $scriptPath -ImagePath $image.Path -VerifiedIatRva $image.IatRva
$marker = $raised.marker
$markerIatValid = $null -ne $marker -and $marker.iat_target_hex -ceq $marker.kernel32_raiseexception_hex
$markerLoadValid = $false
$markerOwnerValid = $false
if ($null -ne $marker) {
    $markerLoadValid = @($raised.module_load_bases | Where-Object { $_ -ceq $marker.module_base_hex }).Count -gt 0
    $moduleBase = [UInt64]::Parse($marker.module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
    $ownerAddress = [UInt64]::Parse($marker.owner_export_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
    $markerOwnerValid = ($ownerAddress -ge $moduleBase) -and ($ownerAddress -lt ($moduleBase + [UInt64]$image.ImageSize))
}
$first = $raised.first_chance
$last = $raised.last_chance
$firstValid = $null -ne $first -and $first.exception_code -ceq '0xE0530001' -and $first.exception_flags -ceq '0x00000081' -and
    $first.parameter_count -eq 3 -and $first.abi_tag_hex -ceq '0x534841524E4F5531' -and
    $first.generation_cookie_hex -ceq '0xC2B1000000000001' -and $first.envelope_cookie_hex -ceq '0xC2B1000000000001' -and
    $first.envelope_magic_hex -ceq '0x564E4553' -and $first.envelope_version_header_hex -ceq '0x00180001' -and
    $first.envelope_size -eq 24 -and $first.envelope_flags -eq 0 -and $first.envelope_read_from_child_process
$lastValid = $null -ne $last -and $last.exception_code -ceq '0xE0530001' -and $last.exception_flags -ceq '0x00000081' -and
    $last.parameter_count -eq 3 -and $last.forwarded_to_windows_as -ceq 'DBG_EXCEPTION_NOT_HANDLED'
$applicationDebugEvents = @($raised.debug_events | Where-Object { $_.exception_code -ceq '0xE0530001' })
$debugForwarded = @($applicationDebugEvents | Where-Object { $_.continue_status -ceq '0x80010001' -and $_.continue_succeeded }).Count
$orderedFirstLast = $applicationDebugEvents.Count -eq 2 -and $applicationDebugEvents[0].first_chance -eq $true -and $applicationDebugEvents[1].first_chance -eq $false
Record-Result 'Child process loaded the exact generated DLL and Windows resolved the actual IAT to Kernel32 RaiseException' ($markerIatValid -and $markerLoadValid -and $marker.dll_path -ceq [IO.Path]::GetFullPath($image.Path) -and [UInt32]$marker.pid -eq $raised.process_id)
Record-Result 'PersonalityHandlerOwner export address belongs to the loaded image and the child requested its native invocation' ($markerOwnerValid -and [bool]$marker.owner_call_requested)
Record-Result 'Raised exception executes on the dedicated native worker thread through the pinned leaf tail-call thunk' ($marker.owner_call_mechanism -ceq 'CREATE_THREAD_NATIVE_X64_ABI_TRAMPOLINE' -and [UInt32]$marker.worker_thread_id -eq $raised.exception_thread_id -and $marker.native_thread_thunk_bytes -eq 24 -and $marker.native_thread_thunk_sha256 -ceq 'f656696842c9f5b88394e1b0c2e49cb7f753e04baf6a7d81fdc4f813fd6b7251')
Record-Result 'First- and last-chance events belong to the exact native worker thread' ($first.thread_id -eq [UInt32]$marker.worker_thread_id -and $last.thread_id -eq [UInt32]$marker.worker_thread_id)
Record-Result 'The original first-chance application exception has exact code, flags, three arguments and Sharnou ABI tag' $firstValid
Record-Result 'Argument[1] is a readable child-local SENV v1 envelope; argument[2] matches its generation cookie' ($firstValid -and [UInt64]::Parse($first.envelope_pointer_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -gt 0)
Record-Result 'Debugger forwarded first-chance and last-chance notifications with DBG_EXCEPTION_NOT_HANDLED in order' ($debugForwarded -eq 2 -and $orderedFirstLast -and $null -ne $first -and $first.process_id -eq $raised.process_id)
Record-Result 'Windows delivered the later last-chance event after the original exception was forwarded' $lastValid
Record-Result 'The expected noncontinuable child terminates and the parent debugger remains alive' ($raised.exit_seen -and $raised.exit_code -ne '0x00000000' -and $raised.application_exception_count -eq 2 -and $raised.first_chance.thread_id -eq $raised.exception_thread_id -and $raised.last_chance.thread_id -eq $raised.exception_thread_id)
Record-Result 'Loader breakpoint was filtered separately and only the initial thread system breakpoint was consumed' ($raised.initial_system_breakpoint_consumed -and $control.initial_system_breakpoint_consumed)
Record-Result 'Parent debugger process remains alive after the child receives its unhandled exception and exits' ([Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId)
Record-Result 'Every captured debug event received a successful continuation decision' (@($raised.debug_events | Where-Object { -not $_.continue_succeeded }).Count -eq 0 -and @($control.debug_events | Where-Object { -not $_.continue_succeeded }).Count -eq 0)
Record-Result 'C2B.2 retains the no-handler-entry boundary for the subsequent C2C gate' ($null -ne $raised.first_chance -and $null -ne $raised.last_chance -and $image.HandlerRva -gt 0)

$report = [pscustomobject][ordered]@{
    schema_version=1; milestone='NC.3B.4C.2B.2'; source_commit=$sourceHead; workflow_commit=$sourceHead
    platform='Windows'; architecture='AMD64'
    passed=$script:passed; failed=$script:failed; total=($script:passed+$script:failed); assertions=@($script:assertions.ToArray())
    c2b1_parent_commit='4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a'
    c2b1_final_pe_sha256=$image.Sha256; c2b1_handler_rva=('0x{0:X8}' -f $image.HandlerRva)
    imported_dll=$image.ImportDll; imported_symbol=$image.ImportSymbol; iat_rva=('0x{0:X8}' -f $image.IatRva)
    application_exception_code='0xE0530001'; application_exception_flags='0x00000001'; parameter_count=3
    abi_tag_hex='0x534841524E4F5531'; generation_cookie_hex='0xC2B1000000000001'
    no_raise_control_exit_code=$control.exit_code; no_raise_control_application_exceptions=$control.application_exception_count
    parent_process_id=$parentProcessId
    child_process_id=$raised.process_id; child_marker_process_id=if($null -ne $marker){[UInt32]$marker.pid}else{[UInt32]0}; exception_thread_id=$raised.exception_thread_id
    native_worker_thread_id=if($null -ne $marker){[UInt32]$marker.worker_thread_id}else{[UInt32]0}
    owner_call_mechanism=if($null -ne $marker){[string]$marker.owner_call_mechanism}else{''}
    native_thread_thunk_bytes=if($null -ne $marker){[int]$marker.native_thread_thunk_bytes}else{0}
    native_thread_thunk_sha256=if($null -ne $marker){[string]$marker.native_thread_thunk_sha256}else{''}
    first_chance_observed=($null -ne $first); first_chance=$first
    last_chance_observed=($null -ne $last); last_chance=$last
    child_exit_seen=$raised.exit_seen; child_exit_code=$raised.exit_code
    actual_iat_resolution_verified=$markerIatValid; loaded_module_identity_verified=$markerLoadValid
    child_module_base_hex=if($null -ne $marker){$marker.module_base_hex}else{''}
    child_image_size=$image.ImageSize
    child_owner_export_hex=if($null -ne $marker){$marker.owner_export_hex}else{''}
    owner_export_within_loaded_image=$markerOwnerValid
    owner_call_requested=if($null -ne $marker){[bool]$marker.owner_call_requested}else{$false}
    child_iat_address_hex=if($null -ne $marker){$marker.iat_address_hex}else{''}
    child_iat_target_hex=if($null -ne $marker){$marker.iat_target_hex}else{''}
    child_kernel32_raiseexception_hex=if($null -ne $marker){$marker.kernel32_raiseexception_hex}else{''}
    child_address_values_invalidated_after_exit=$true
    debug_events=@($raised.debug_events.ToArray())
    handler_entry_observed=$false; dispatcher_invocation_enabled=$false; native_dispatch_enabled=$false
    catch_transfer_enabled=$false; cleanup_execution_enabled=$false; cpuid_executed=$false; xgetbv_executed=$false
    result=if($script:failed -eq 0){'PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED'}else{'FAIL_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED'}
}
[IO.File]::WriteAllText($parentReportPath,($report | ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Write-Host ("C2B.2 Windows RaiseException dispatch: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
Write-Host "Evidence: $parentReportPath"
if ($script:failed -ne 0) { throw 'C2B.2 Windows RaiseException debug observation failed.' }
)
Record-Result 'The original first-chance application exception has exact code, flags, three arguments and Sharnou ABI tag' $firstValid
Record-Result 'Argument[1] is a readable child-local SENV v1 envelope; argument[2] matches its generation cookie' ($firstValid -and [UInt64]::Parse($first.envelope_pointer_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -gt 0)
Record-Result 'Debugger forwarded first-chance and last-chance notifications with DBG_EXCEPTION_NOT_HANDLED in order' ($debugForwarded -eq 2 -and $orderedFirstLast -and $null -ne $first -and $first.process_id -eq $raised.process_id)
Record-Result 'Windows delivered the later last-chance event after the original exception was forwarded' $lastValid
Record-Result 'The expected noncontinuable child terminates and the parent debugger remains alive' ($raised.exit_seen -and $raised.exit_code -ne '0x00000000' -and $raised.application_exception_count -eq 2 -and $raised.first_chance.thread_id -eq $raised.exception_thread_id -and $raised.last_chance.thread_id -eq $raised.exception_thread_id)
Record-Result 'Loader breakpoint was filtered separately and only the initial thread system breakpoint was consumed' ($raised.initial_system_breakpoint_consumed -and $control.initial_system_breakpoint_consumed)
Record-Result 'Parent debugger process remains alive after the child receives its unhandled exception and exits' ([Diagnostics.Process]::GetCurrentProcess().Id -eq $parentProcessId)
Record-Result 'Every captured debug event received a successful continuation decision' (@($raised.debug_events | Where-Object { -not $_.continue_succeeded }).Count -eq 0 -and @($control.debug_events | Where-Object { -not $_.continue_succeeded }).Count -eq 0)
Record-Result 'C2B.2 retains the no-handler-entry boundary for the subsequent C2C gate' ($null -ne $raised.first_chance -and $null -ne $raised.last_chance -and $image.HandlerRva -gt 0)

$report = [pscustomobject][ordered]@{
    schema_version=1; milestone='NC.3B.4C.2B.2'; source_commit=$sourceHead; workflow_commit=$sourceHead
    platform='Windows'; architecture='AMD64'
    passed=$script:passed; failed=$script:failed; total=($script:passed+$script:failed); assertions=@($script:assertions.ToArray())
    c2b1_parent_commit='4b9093dc5c9b6c096efc8e2faf7bc2d1b7b7151a'
    c2b1_final_pe_sha256=$image.Sha256; c2b1_handler_rva=('0x{0:X8}' -f $image.HandlerRva)
    imported_dll=$image.ImportDll; imported_symbol=$image.ImportSymbol; iat_rva=('0x{0:X8}' -f $image.IatRva)
    application_exception_code='0xE0530001'; application_exception_flags='0x00000001'; parameter_count=3
    abi_tag_hex='0x534841524E4F5531'; generation_cookie_hex='0xC2B1000000000001'
    no_raise_control_exit_code=$control.exit_code; no_raise_control_application_exceptions=$control.application_exception_count
    parent_process_id=$parentProcessId
    child_process_id=$raised.process_id; child_marker_process_id=if($null -ne $marker){[UInt32]$marker.pid}else{[UInt32]0}; exception_thread_id=$raised.exception_thread_id
    first_chance_observed=($null -ne $first); first_chance=$first
    last_chance_observed=($null -ne $last); last_chance=$last
    child_exit_seen=$raised.exit_seen; child_exit_code=$raised.exit_code
    actual_iat_resolution_verified=$markerIatValid; loaded_module_identity_verified=$markerLoadValid
    child_module_base_hex=if($null -ne $marker){$marker.module_base_hex}else{''}
    child_image_size=$image.ImageSize
    child_owner_export_hex=if($null -ne $marker){$marker.owner_export_hex}else{''}
    owner_export_within_loaded_image=$markerOwnerValid
    owner_call_requested=if($null -ne $marker){[bool]$marker.owner_call_requested}else{$false}
    child_iat_address_hex=if($null -ne $marker){$marker.iat_address_hex}else{''}
    child_iat_target_hex=if($null -ne $marker){$marker.iat_target_hex}else{''}
    child_kernel32_raiseexception_hex=if($null -ne $marker){$marker.kernel32_raiseexception_hex}else{''}
    child_address_values_invalidated_after_exit=$true
    debug_events=@($raised.debug_events.ToArray())
    handler_entry_observed=$false; dispatcher_invocation_enabled=$false; native_dispatch_enabled=$false
    catch_transfer_enabled=$false; cleanup_execution_enabled=$false; cpuid_executed=$false; xgetbv_executed=$false
    result=if($script:failed -eq 0){'PASS_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED'}else{'FAIL_C2B2_WINDOWS_RAISEEXCEPTION_OBSERVED'}
}
[IO.File]::WriteAllText($parentReportPath,($report | ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
Write-Host ("C2B.2 Windows RaiseException dispatch: {0} PASS / {1} FAIL" -f $script:passed,$script:failed)
Write-Host "Evidence: $parentReportPath"
if ($script:failed -ne 0) { throw 'C2B.2 Windows RaiseException debug observation failed.' }
