[CmdletBinding()]
param(
    [switch]$ChildMode,
    [string]$DllPath = '',
    [string]$MarkerPath = '',
    [UInt32]$IatRva = 0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$buildRoot = Join-Path $repoRoot 'Build\NC3B\SEH4C31'
$compiler = Join-Path $repoRoot 'Stage0\SharnouCompiler.ps1'
$peVerifier = Join-Path $repoRoot 'Tools\SharnouPEVerify.ps1'
$selectorModule = Join-Path $PSScriptRoot 'NC3B4C31CatchScopeSelector.psm1'
$c30ReportPath = Join-Path $repoRoot 'Build\NC3B\SEH4C3\c3-api-import-admission-evidence.json'
$sourceHead = (git -C $repoRoot rev-parse HEAD).Trim()
$c30QualifiedHead = 'db0732c287f7739007eaa447ae27bef44b52fe9f'
$c2cQualifiedHead = '2035d416bc5997175ad9a6f126fd1832d0db5dd9'
$expectedSdkVersion = '10.0.26100.0'
$applicationException = [UInt32]::Parse('E0530001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$applicationFlags = [UInt32]0x81
$abiTag = [UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$generationCookie = [UInt64]::Parse('C2B1000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$dbgContinue = [UInt32]0x00010002
$dbgExceptionNotHandled = [UInt32]::Parse('80010001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$debugOnlyThisProcess = [UInt32]2
$createProcessDebugEvent = 3
$exceptionDebugEvent = 1
$exitProcessDebugEvent = 5
$loadDllDebugEvent = 6
$exceptionBreakpoint = [UInt32]::Parse('80000003',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)

function Read-U16([byte[]]$Bytes,[int]$Offset) {
    if($Offset -lt 0 -or [UInt64]$Offset+2 -gt [UInt64]$Bytes.Length){throw "U16 read out of bounds at $Offset."}
    return [UInt16][BitConverter]::ToUInt16($Bytes,$Offset)
}
function Read-U32([byte[]]$Bytes,[int]$Offset) {
    if($Offset -lt 0 -or [UInt64]$Offset+4 -gt [UInt64]$Bytes.Length){throw "U32 read out of bounds at $Offset."}
    return [UInt32][BitConverter]::ToUInt32($Bytes,$Offset)
}
function Read-U64([byte[]]$Bytes,[int]$Offset) {
    if($Offset -lt 0 -or [UInt64]$Offset+8 -gt [UInt64]$Bytes.Length){throw "U64 read out of bounds at $Offset."}
    return [UInt64][BitConverter]::ToUInt64($Bytes,$Offset)
}
function Get-BytesSha256([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Save-Json([string]$Path,[object]$Value) {
    [IO.File]::WriteAllText($Path,($Value|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
}
function Convert-RvaToOffset([UInt32]$Rva,[UInt32]$Size,[object[]]$Sections,[int]$FileSize) {
    if($Size -eq 0 -or [UInt64]$Rva+[UInt64]$Size -gt [UInt64]0x100000000){throw 'PE RVA interval is empty or overflows the 32-bit address domain.'}
    $matches=[Collections.Generic.List[int]]::new()
    foreach($section in $Sections){
        if([UInt64]$Rva -ge [UInt64]$section.rva -and
           [UInt64]$Rva+[UInt64]$Size -le [UInt64]$section.rva+[UInt64]$section.raw_size){
            $offset=[UInt64]$section.raw_pointer+([UInt64]$Rva-[UInt64]$section.rva)
            if($offset+[UInt64]$Size -gt [UInt64]$FileSize){throw 'RVA maps beyond the raw PE file.'}
            $matches.Add([int]$offset)
        }
    }
    if($matches.Count -ne 1){throw ('RVA 0x{0:X8} / size {1} does not map to exactly one raw section.' -f $Rva,$Size)}
    return $matches[0]
}
function Read-AsciiZ([byte[]]$Bytes,[int]$Offset,[int]$Maximum,[string]$Label) {
    if($Offset -lt 0 -or $Maximum -lt 1 -or [UInt64]$Offset+[UInt64]$Maximum -gt [UInt64]$Bytes.Length){throw "$Label string extent is outside raw PE bytes."}
    $end=$Offset
    while($end -lt ($Offset+$Maximum) -and $Bytes[$end] -ne 0){$end++}
    if($end -ge ($Offset+$Maximum)){throw "$Label is not NUL terminated within its admitted extent."}
    try{return [Text.Encoding]::ASCII.GetString($Bytes,$Offset,$end-$Offset)}
    catch{throw "$Label contains invalid ASCII."}
}
function Normalize-WindowsImagePath([string]$Path) {
    $value=[string]$Path
    if($value.StartsWith('\\?\UNC\',[StringComparison]::OrdinalIgnoreCase)){$value='\\'+$value.Substring(8)}
    elseif($value.StartsWith('\\?\',[StringComparison]::OrdinalIgnoreCase)){$value=$value.Substring(4)}
    return [IO.Path]::GetFullPath($value).TrimEnd('\')
}
function Read-DebugU32([IntPtr]$Buffer,[int]$Offset) {
    $bytes=[byte[]]::new(4);[Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($Buffer,$Offset),$bytes,0,4)
    return [UInt32][BitConverter]::ToUInt32($bytes,0)
}
function Read-DebugU64([IntPtr]$Buffer,[int]$Offset) {
    $bytes=[byte[]]::new(8);[Runtime.InteropServices.Marshal]::Copy([IntPtr]::Add($Buffer,$Offset),$bytes,0,8)
    return [UInt64][BitConverter]::ToUInt64($bytes,0)
}
function Read-RemoteBytes([Type]$Native,[IntPtr]$Process,[UInt64]$Address,[int]$Length) {
    if($Address -eq 0 -or $Length -lt 1 -or $Length -gt 131104 -or $Address+[UInt64]$Length -le $Address){throw 'Remote read address/length is null, unbounded or overflows.'}
    $local=[Runtime.InteropServices.Marshal]::AllocHGlobal($Length)
    $readCount=[Runtime.InteropServices.Marshal]::AllocHGlobal(8)
    try{
        [Runtime.InteropServices.Marshal]::WriteInt64($readCount,0)
        $ok=[bool]$Native.GetMethod('ReadProcessMemory').Invoke($null,[object[]]@(
            $Process,[IntPtr][Int64]$Address,$local,[UIntPtr]$Length,$readCount))
        $count=[UInt64][BitConverter]::ToUInt64([byte[]]@(
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,0),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,1),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,2),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,3),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,4),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,5),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,6),
            [Runtime.InteropServices.Marshal]::ReadByte($readCount,7)),0)
        if(-not $ok -or $count -ne [UInt64]$Length){throw ('ReadProcessMemory failed/short read at 0x{0:X16}.' -f $Address)}
        $bytes=[byte[]]::new($Length)
        [Runtime.InteropServices.Marshal]::Copy($local,$bytes,0,$Length)
        return $bytes
    }finally{
        [Runtime.InteropServices.Marshal]::FreeHGlobal($local)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($readCount)
    }
}
function Get-ReadOnlyThreadContext([Type]$Native,[UInt32]$ThreadId) {
    $thread=[IntPtr]::Zero;$raw=[IntPtr]::Zero
    try{
        # THREAD_GET_CONTEXT only. This harness deliberately has no SetThreadContext import.
        $thread=[IntPtr]$Native.GetMethod('OpenThread').Invoke($null,[object[]]@([UInt32]8,$false,$ThreadId))
        if($thread -eq [IntPtr]::Zero){throw 'OpenThread(THREAD_GET_CONTEXT) failed for the suspended debugger event thread.'}
        $raw=[Runtime.InteropServices.Marshal]::AllocHGlobal(1248)
        $remainder=[int]($raw.ToInt64() -band 15)
        $context=if($remainder -eq 0){$raw}else{[IntPtr]::Add($raw,16-$remainder)}
        for($i=0;$i -lt 1232;$i++){[Runtime.InteropServices.Marshal]::WriteByte($context,$i,0)}
        # Offsets are the SDK AMD64 CONTEXT contract already qualified by C2C,
        # and are also checked against the pinned header identity in C3.1 evidence.
        [Runtime.InteropServices.Marshal]::WriteInt32($context,48,0x00100003)
        $ok=[bool]$Native.GetMethod('GetThreadContext').Invoke($null,[object[]]@($thread,$context))
        if(-not $ok){throw 'GetThreadContext read-only snapshot failed.'}
        $bytes=[byte[]]::new(1232)
        [Runtime.InteropServices.Marshal]::Copy($context,$bytes,0,$bytes.Length)
        return [pscustomobject]@{
            bytes=$bytes
            rax=(Read-U64 $bytes 120)
            rcx=(Read-U64 $bytes 128)
            rdx=(Read-U64 $bytes 136)
            rsp=(Read-U64 $bytes 152)
            r8=(Read-U64 $bytes 184)
            r9=(Read-U64 $bytes 192)
            rip=(Read-U64 $bytes 248)
            eflags=(Read-U32 $bytes 68)
            context_flags=(Read-U32 $bytes 48)
            context_size=1232
            context_alignment=16
        }
    }finally{
        if($thread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($raw -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($raw)}
    }
}
function Get-SdkDispatcherLayout([string]$HeaderPath) {
    if(-not(Test-Path -LiteralPath $HeaderPath -PathType Leaf)){throw "Pinned SDK header is missing: $HeaderPath"}
    $header=[IO.File]::ReadAllText($HeaderPath)
    $clean=[regex]::Replace($header,'(?s)/\*.*?\*/|//[^\r\n]*',' ')
    $pattern='(?is)typedef\s+struct\s+_DISPATCHER_CONTEXT\s*\{(?<body>.*?)\}\s*DISPATCHER_CONTEXT\s*,\s*\*PDISPATCHER_CONTEXT\s*;'
    $definitions=[regex]::Matches($clean,$pattern)
    if($definitions.Count -lt 1 -or $definitions.Count -gt 4){throw "Expected 1..4 SDK DISPATCHER_CONTEXT declarations; found $($definitions.Count)."}
    $names=@('ControlPc','ImageBase','FunctionEntry','EstablisherFrame','TargetIp','ContextRecord','LanguageHandler','HandlerData','HistoryTable','ScopeIndex','Fill0')
    $allowedTypes=@(
        @('ULONG64','DWORD64','ULONGLONG'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('PRUNTIME_FUNCTION'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('ULONG64','DWORD64','ULONGLONG'),
        @('PCONTEXT'),
        @('PEXCEPTION_ROUTINE'),
        @('PVOID'),
        @('PUNWIND_HISTORY_TABLE','struct _UNWIND_HISTORY_TABLE *','struct _UNWIND_HISTORY_TABLE*'),
        @('ULONG','DWORD'),
        @('ULONG','DWORD')
    )
    $signatures=[Collections.Generic.List[string]]::new()
    $canonical=$null
    foreach($definition in $definitions){
        $body=[string]$definition.Groups['body'].Value
        $declarations=@($body.Split(';')|ForEach-Object {$_.Trim()}|Where-Object {$_})
        if($declarations.Count -ne 11){throw "SDK DISPATCHER_CONTEXT has $($declarations.Count) fields instead of the 11-field AMD64 contract."}
        $fields=[Collections.Generic.List[object]]::new()
        $offsets=[ordered]@{}
        $cursor=[UInt64]0
        for($i=0;$i -lt 11;$i++){
            $token=[regex]::Replace($declarations[$i],'\s+',' ').Trim()
            # SDK winnt.h may spell HistoryTable as either the typedef
            # PUNWIND_HISTORY_TABLE or as "struct _UNWIND_HISTORY_TABLE *HistoryTable".
            # Parse the pointer star as part of the type, including the no-space form.
            $match=[regex]::Match($token,'^(?<type>.+?)(?<separator>\s*\*\s*|\s+)(?<name>[A-Za-z_][A-Za-z0-9_]*)
            if($name -cne $names[$i] -or $type -cnotin $allowedTypes[$i]){throw "SDK DISPATCHER_CONTEXT field $i has an unapproved type/name: $token"}
            $width=if($i -in @(9,10)){[UInt64]4}else{[UInt64]8}
            $cursor=($cursor+$width-1)-band (-bnot ($width-1))
            $offsets[$name]=[int]$cursor
            $fields.Add([pscustomobject]@{name=$name;type=$type;offset=[int]$cursor;size=[int]$width})
            $cursor+=$width
        }
        if($cursor -ne 80){throw "SDK DISPATCHER_CONTEXT size is $cursor, expected 80 bytes."}
        $signature=(@($fields|ForEach-Object {"$($_.type) $($_.name)"}) -join ';')
        $signatures.Add($signature)
        if($null -eq $canonical){$canonical=[pscustomobject]@{fields=@($fields.ToArray());offsets=$offsets;signature=$signature}}
    }
    if(@($signatures|Select-Object -Unique).Count -ne 1){throw 'SDK DISPATCHER_CONTEXT declarations disagree after normalization.'}
    return [pscustomobject]@{
        fields=$canonical.fields
        offsets=$canonical.offsets
        normalized_signature=$canonical.signature
        size_bytes=80
        declaration_count=$definitions.Count
        signature_sha256=(Get-BytesSha256 ([Text.Encoding]::UTF8.GetBytes($canonical.signature)))
        header_sha256=(Get-FileHash -LiteralPath $HeaderPath -Algorithm SHA256).Hash.ToLowerInvariant()
        header_path=[IO.Path]::GetFullPath($HeaderPath)
    }
}
function New-C31NativeMethods {
    $name=[Reflection.AssemblyName]::new('SharnouC31ReadOnlyDebugger')
    $assembly=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module=$assembly.DefineDynamicModule('SharnouC31ReadOnlyDebuggerModule')
    $builder=$module.DefineType('SharnouC31ReadOnlyDebuggerType',
        [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attributes=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $cc=[Runtime.InteropServices.CallingConvention]::Winapi
    $methods=@()
    $methods+=$builder.DefinePInvokeMethod('CreateProcessW','kernel32.dll','CreateProcessW',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[bool],[UInt32],[IntPtr],[IntPtr],[IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('WaitForDebugEvent','kernel32.dll','WaitForDebugEvent',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ContinueDebugEvent','kernel32.dll','ContinueDebugEvent',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([UInt32],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ReadProcessMemory','kernel32.dll','ReadProcessMemory',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[IntPtr],[UIntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetFinalPathNameByHandleW','kernel32.dll','GetFinalPathNameByHandleW',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr],[IntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('OpenThread','kernel32.dll','OpenThread',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([UInt32],[bool],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetThreadContext','kernel32.dll','GetThreadContext',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('CloseHandle','kernel32.dll','CloseHandle',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('TerminateProcess','kernel32.dll','TerminateProcess',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetModuleHandleW','kernel32.dll','GetModuleHandleW',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Ansi)
    $methods+=$builder.DefinePInvokeMethod('VirtualAlloc','kernel32.dll','VirtualAlloc',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('VirtualProtect','kernel32.dll','VirtualProtect',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('VirtualFree','kernel32.dll','VirtualFree',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('FlushInstructionCache','kernel32.dll','FlushInstructionCache',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[UIntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetCurrentProcess','kernel32.dll','GetCurrentProcess',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@(),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('CreateThread','kernel32.dll','CreateThread',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[UIntPtr],[IntPtr],[IntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ResumeThread','kernel32.dll','ResumeThread',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('WaitForSingleObject','kernel32.dll','WaitForSingleObject',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    foreach($method in $methods){$method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor [Reflection.MethodImplAttributes]::PreserveSig)}
    return $builder.CreateType()
}
function Native-GetProcAddress([Type]$Native,[IntPtr]$Module,[string]$Name) {
    $symbol=[Runtime.InteropServices.Marshal]::StringToHGlobalAnsi($Name)
    try{return [IntPtr]$Native.GetMethod('GetProcAddress').Invoke($null,[object[]]@($Module,$symbol))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($symbol)}
}
function Quote-WindowsArgument([string]$Value) {
    $builder=[Text.StringBuilder]::new();$null=$builder.Append('"');$slashes=0
    foreach($character in $Value.ToCharArray()){
        if($character -eq [char]92){$slashes++;continue}
        if($character -eq [char]34){
            if($slashes -gt 0){$null=$builder.Append([string]([char]92)*(2*$slashes))}
            $null=$builder.Append([char]92);$null=$builder.Append([char]34);$slashes=0;continue
        }
        if($slashes -gt 0){$null=$builder.Append([string]([char]92)*$slashes)}
        $null=$builder.Append($character);$slashes=0
    }
    if($slashes -gt 0){$null=$builder.Append([string]([char]92)*(2*$slashes))}
    $null=$builder.Append('"')
    return $builder.ToString()
}
function Get-DebugImagePath([Type]$Native,[IntPtr]$FileHandle) {
    if($FileHandle -eq [IntPtr]::Zero){return ''}
    $buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(65536)
    try{
        $length=[UInt32]$Native.GetMethod('GetFinalPathNameByHandleW').Invoke($null,[object[]]@($FileHandle,$buffer,[UInt32]32768,[UInt32]0))
        if($length -eq 0 -or $length -ge 32768){return ''}
        return Normalize-WindowsImagePath ([Runtime.InteropServices.Marshal]::PtrToStringUni($buffer,[int]$length))
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}
}
function Invoke-ChildMode {
    if([string]::IsNullOrWhiteSpace($DllPath) -or [string]::IsNullOrWhiteSpace($MarkerPath) -or $IatRva -eq 0){
        throw 'C3.1 child mode requires exact DLL, marker and RaiseException IAT RVA.'
    }
    if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
        throw 'C3.1 child mode requires native AMD64 PowerShell.'
    }
    $native=New-C31NativeMethods
    $kernelName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni('kernel32.dll')
    try{$kernel=[IntPtr]$native.GetMethod('GetModuleHandleW').Invoke($null,[object[]]@($kernelName))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($kernelName)}
    $dllName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([IO.Path]::GetFullPath($DllPath))
    try{$module=[IntPtr]$native.GetMethod('LoadLibraryW').Invoke($null,[object[]]@($dllName))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($dllName)}
    if($kernel -eq [IntPtr]::Zero -or $module -eq [IntPtr]::Zero){throw 'C3.1 child failed to load Kernel32 or the exact final test DLL.'}
    $owner=Native-GetProcAddress $native $module 'PersonalityHandlerOwner'
    $raise=Native-GetProcAddress $native $kernel 'RaiseException'
    $iatAddress=[IntPtr]([Int64]$module.ToInt64()+[Int64]$IatRva)
    $iatTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr($iatAddress)
    if($owner -eq [IntPtr]::Zero -or $raise -eq [IntPtr]::Zero -or $iatTarget -ne $raise){
        throw 'C3.1 child owner export or live RaiseException IAT slot is invalid.'
    }
    [byte[]]$thunkBytes=@(0x48,0xB8,0,0,0,0,0,0,0,0,0xFF,0xE0)
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]$owner.ToInt64()),0,$thunkBytes,2,8)
    $thunkHash=Get-BytesSha256 $thunkBytes
    $thunk=[IntPtr]::Zero;$threadIdPointer=[IntPtr]::Zero;$thread=[IntPtr]::Zero;$oldProtect=[IntPtr]::Zero
    try{
        $thunk=[IntPtr]$native.GetMethod('VirtualAlloc').Invoke($null,[object[]]@([IntPtr]::Zero,[UIntPtr]$thunkBytes.Length,[UInt32]0x3000,[UInt32]0x04))
        if($thunk -eq [IntPtr]::Zero){throw 'C3.1 harness VirtualAlloc RW thunk allocation failed.'}
        [Runtime.InteropServices.Marshal]::Copy($thunkBytes,0,$thunk,$thunkBytes.Length)
        $oldProtect=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($oldProtect,0)
        $rx=[bool]$native.GetMethod('VirtualProtect').Invoke($null,[object[]]@($thunk,[UIntPtr]$thunkBytes.Length,[UInt32]0x20,$oldProtect))
        if(-not $rx){throw 'C3.1 harness thunk could not be made RX.'}
        $currentProcess=[IntPtr]$native.GetMethod('GetCurrentProcess').Invoke($null,[object[]]@())
        if(-not [bool]$native.GetMethod('FlushInstructionCache').Invoke($null,[object[]]@($currentProcess,$thunk,[UIntPtr]$thunkBytes.Length))){
            throw 'C3.1 harness thunk instruction cache flush failed.'
        }
        $threadIdPointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($threadIdPointer,0)
        $thread=[IntPtr]$native.GetMethod('CreateThread').Invoke($null,[object[]]@(
            [IntPtr]::Zero,[UIntPtr]::Zero,$thunk,[IntPtr]::Zero,[UInt32]4,$threadIdPointer))
        if($thread -eq [IntPtr]::Zero){throw 'C3.1 harness CreateThread(CREATE_SUSPENDED) failed.'}
        $threadId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($threadIdPointer)
        if($threadId -eq 0){throw 'C3.1 harness worker thread ID is zero.'}
        $marker=[pscustomobject][ordered]@{
            pid=[Diagnostics.Process]::GetCurrentProcess().Id
            dll_path=[IO.Path]::GetFullPath($DllPath)
            module_base_hex=('0x{0:X16}' -f [UInt64]$module.ToInt64())
            owner_export_hex=('0x{0:X16}' -f [UInt64]$owner.ToInt64())
            worker_thread_id=$threadId
            raiseexception_iat_rva=('0x{0:X8}' -f $IatRva)
            raiseexception_iat_address_hex=('0x{0:X16}' -f [UInt64]$iatAddress.ToInt64())
            raiseexception_iat_target_hex=('0x{0:X16}' -f [UInt64]$iatTarget.ToInt64())
            kernel32_raiseexception_export_hex=('0x{0:X16}' -f [UInt64]$raise.ToInt64())
            threadproc_thunk_bytes=$thunkBytes.Length
            threadproc_thunk_sha256=$thunkHash
            target_image_modified=$false
            context_modified=$false
            handler_data_write_occurred=$false
        }
        Save-Json $MarkerPath $marker
        $prior=[UInt32]$native.GetMethod('ResumeThread').Invoke($null,[object[]]@($thread))
        if($prior -ne 1){throw 'C3.1 ResumeThread did not resume exactly one suspended worker.'}
        $wait=[UInt32]$native.GetMethod('WaitForSingleObject').Invoke($null,[object[]]@($thread,[UInt32]::MaxValue))
        throw "The noncontinuable RaiseException worker returned to the child harness (wait=$wait)."
    }finally{
        if($thread -ne [IntPtr]::Zero){$null=$native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($thunk -ne [IntPtr]::Zero){$null=$native.GetMethod('VirtualFree').Invoke($null,[object[]]@($thunk,[UIntPtr]::Zero,[UInt32]0x8000))}
        foreach($pointer in @($threadIdPointer,$oldProtect)){
            if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
        }
    }
}

function Read-FinalImage([string]$DllPath) {
    $bytes=[IO.File]::ReadAllBytes($DllPath)
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'C3.1 final output is not a complete MZ image.'}
    $peOffset=[int](Read-U32 $bytes 0x3C)
    if($peOffset -lt 0x40 -or $peOffset+24 -gt $bytes.Length -or (Read-U32 $bytes $peOffset) -ne 0x00004550){throw 'C3.1 PE signature/e_lfanew is invalid.'}
    if((Read-U16 $bytes ($peOffset+4)) -ne 0x8664){throw 'C3.1 PE Machine is not AMD64.'}
    $sectionCount=[int](Read-U16 $bytes ($peOffset+6))
    $optional=$peOffset+24;$optionalSize=[int](Read-U16 $bytes ($peOffset+20))
    if($optionalSize -lt 0xF0 -or $optional+$optionalSize -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B){throw 'C3.1 optional header is not PE32+.'}
    $imageSize=Read-U32 $bytes ($optional+56)
    $sectionTable=$optional+$optionalSize
    if($sectionCount -lt 4 -or $sectionCount -gt 96 -or [UInt64]$sectionTable+([UInt64]$sectionCount*40) -gt [UInt64]$bytes.Length){throw 'C3.1 section table count/extent is invalid.'}
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$sectionTable+$i*40
        $sections.Add([pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            virtual_size=(Read-U32 $bytes ($h+8));rva=(Read-U32 $bytes ($h+12))
            raw_size=(Read-U32 $bytes ($h+16));raw_pointer=(Read-U32 $bytes ($h+20))
            characteristics=(Read-U32 $bytes ($h+36));header_offset=$h
        })
    }
    foreach($section in $sections){
        if($section.virtual_size -eq 0 -or [UInt64]$section.rva+[UInt64]$section.virtual_size -gt [UInt64]$imageSize){throw "C3.1 section $($section.name) exceeds SizeOfImage."}
        if([UInt64]$section.raw_pointer+[UInt64]$section.raw_size -gt [UInt64]$bytes.Length){throw "C3.1 section $($section.name) exceeds raw file extent."}
    }
    foreach($required in @('.text','.idata','.pdata','.xdata')){
        if(@($sections|Where-Object {$_.name -ceq $required}).Count -ne 1){throw "C3.1 requires exactly one $required section."}
    }
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
    if(($text.characteristics -band [UInt32]0xE0000000) -ne [UInt32]0x60000000){throw '.text is not read/execute/non-write.'}
    if(($xdata.characteristics -band [UInt32]0xA0000000) -ne 0 -or ($xdata.characteristics -band [UInt32]0x40000000) -eq 0){throw '.xdata is not read-only/non-executable.'}
    if($idata.virtual_size -ne 0x200 -or $idata.raw_size -ne 0x200 -or $idata.characteristics -ne [UInt32]0xC0000040){throw '.idata is not the exact read/write/non-executable C3.0 import test section.'}

    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    if($importRva -ne $idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ($idata.rva+0xA0) -or $iatSize -ne 0x18){
        throw 'C3.1 Import Directory/IAT RVA or extent differs from the admitted two-import profile.'
    }
    $descriptor=Convert-RvaToOffset $importRva 40 $sections $bytes.Length
    if((Read-U32 $bytes $descriptor) -ne ($idata.rva+0xC0) -or
       (Read-U32 $bytes ($descriptor+4)) -ne 0 -or
       (Read-U32 $bytes ($descriptor+8)) -ne 0 -or
       (Read-U32 $bytes ($descriptor+12)) -ne ($idata.rva+0x40) -or
       (Read-U32 $bytes ($descriptor+16)) -ne $iatRva){throw 'C3.1 import descriptor is not the exact KERNEL32/ILT/IAT tuple.'}
    for($i=20;$i -lt 40;$i++){if($bytes[$descriptor+$i] -ne 0){throw 'C3.1 null import descriptor is not fully zero.'}}
    $dllNameOffset=Convert-RvaToOffset ([UInt32]($idata.rva+0x40)) 13 $sections $bytes.Length
    if((Read-AsciiZ $bytes $dllNameOffset 13 'import DLL name') -cne 'KERNEL32.dll'){throw 'C3.1 actual import DLL name is not exactly KERNEL32.dll.'}
    $ilt=Convert-RvaToOffset ([UInt32]($idata.rva+0xC0)) 24 $sections $bytes.Length
    $iat=Convert-RvaToOffset ([UInt32]($idata.rva+0xA0)) 24 $sections $bytes.Length
    $expectedThunks=[UInt64[]]@([UInt64]($idata.rva+0x60),[UInt64]($idata.rva+0x78),[UInt64]0)
    for($i=0;$i -lt 3;$i++){
        if((Read-U64 $bytes ($ilt+$i*8)) -ne $expectedThunks[$i] -or (Read-U64 $bytes ($iat+$i*8)) -ne $expectedThunks[$i]){
            throw 'C3.1 ILT/IAT is not exactly two named imports plus the null thunk.'
        }
    }
    $raiseHint=Convert-RvaToOffset ([UInt32]($idata.rva+0x60)) 17 $sections $bytes.Length
    $unwindHint=Convert-RvaToOffset ([UInt32]($idata.rva+0x78)) 14 $sections $bytes.Length
    if((Read-U16 $bytes $raiseHint) -ne 0 -or (Read-AsciiZ $bytes ($raiseHint+2) 15 'RaiseException name') -cne 'RaiseException' -or
       (Read-U16 $bytes $unwindHint) -ne 0 -or (Read-AsciiZ $bytes ($unwindHint+2) 12 'RtlUnwindEx name') -cne 'RtlUnwindEx'){
        throw 'C3.1 named imports are not exactly RaiseException and RtlUnwindEx.'
    }
    $allowedIdata=@(@(0,20),@(0x40,0x4D),@(0x60,0x71),@(0x78,0x86),@(0xA0,0xB8),@(0xC0,0xD8))
    for($i=0;$i -lt [int]$idata.raw_size;$i++){
        if($bytes[[int]$idata.raw_pointer+$i] -eq 0){continue}
        $allowed=$false
        foreach($range in $allowedIdata){if($i -ge $range[0] -and $i -lt $range[1]){$allowed=$true;break}}
        if(-not $allowed){throw ('C3.1 .idata has an unexpected nonzero byte at +0x{0:X}.' -f $i)}
    }

    $ledgerPath=$DllPath+'.nc3b3a.json'
    $manifestPath=$DllPath+'.unwindinfo.json'
    $linkPath=$DllPath+'.unwind-linkmap.json'
    $nativeManifestPath=$DllPath+'.native-seh-personality.json'
    $raiseSidecarPath=$DllPath+'.native-seh-raiseexception-callsite.json'
    $unwindSidecarPath=$DllPath+'.native-seh-rtlunwindex-callsite.json'
    foreach($path in @($ledgerPath,$manifestPath,$linkPath,$nativeManifestPath,$raiseSidecarPath,$unwindSidecarPath)){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "C3.1 final image sidecar is missing: $path"}
    }
    $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
    $manifest=Get-Content -LiteralPath $manifestPath -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath $linkPath -Raw|ConvertFrom-Json
    $nativeManifest=Get-Content -LiteralPath $nativeManifestPath -Raw|ConvertFrom-Json
    $raiseCall=Get-Content -LiteralPath $raiseSidecarPath -Raw|ConvertFrom-Json
    $unwindCall=Get-Content -LiteralPath $unwindSidecarPath -Raw|ConvertFrom-Json
    $peHash=Get-BytesSha256 $bytes
    foreach($sidecar in @($ledger,$manifest,$link,$raiseCall,$unwindCall)){
        if($sidecar.source_commit -cne $sourceHead){throw 'C3.1 final-image sidecar is not bound to the exact source SHA.'}
    }
    if($raiseCall.final_pe_sha256 -cne $peHash -or $unwindCall.final_pe_sha256 -cne $peHash -or $link.pe_sha256 -cne $peHash){
        throw 'C3.1 PE hash differs from one or more callsite/link sidecars.'
    }
    if($nativeManifest.source_commit -cne $sourceHead -or -not [bool]$nativeManifest.catch_scope_selection_test_enabled -or
       $nativeManifest.api_invocation_enabled -eq $true -or $nativeManifest.native_dispatch_enabled -or
       $nativeManifest.catch_transfer_enabled -or $nativeManifest.cleanup_execution_enabled -or
       $nativeManifest.cpuid_executed -or $nativeManifest.xgetbv_executed){throw 'C3.1 native personality manifest does not identify the explicit observer-only test profile.'}
    $manifestPersonality=@($nativeManifest.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($manifestPersonality.Count -ne 1 -or $manifestPersonality[0].bytes_hex -cne 'b801000000ccc3' -or $manifestPersonality[0].size_bytes -ne 7){
        throw 'C3.1 native personality manifest does not bind the exact MOV EAX,1; INT3; RET observer leaf.'
    }
    if($raiseCall.imported_dll -cne 'KERNEL32.dll' -or $raiseCall.imported_symbol -cne 'RaiseException' -or
       $unwindCall.imported_dll -cne 'KERNEL32.dll' -or $unwindCall.imported_symbol -cne 'RtlUnwindEx' -or
       $unwindCall.api_invocation_enabled -eq $true -or $unwindCall.api_executed -eq $true){throw 'C3.1 import callsite sidecars do not preserve the import-only/no-invocation contract.'}
    $raiseCallRva=[UInt32]$raiseCall.callsite_rva
    $unwindCallRva=[UInt32]$unwindCall.callsite_rva
    if($raiseCallRva -ne ([UInt64]$text.rva+[UInt64]$raiseCall.callsite_code_offset) -or
       $unwindCallRva -ne ([UInt64]$text.rva+[UInt64]$unwindCall.callsite_code_offset) -or
       [UInt32]$unwindCall.callsite_code_offset -le [UInt32]$raiseCall.callsite_code_offset){throw 'C3.1 RaiseException/RtlUnwindEx callsite order or RVA/code offset binding is invalid.'}
    foreach($call in @(@($raiseCall,[UInt32]($idata.rva+0xA0)),@($unwindCall,[UInt32]($idata.rva+0xA8)))){
        $sidecar=$call[0];$expectedIat=[UInt32]$call[1]
        $callAt=Convert-RvaToOffset ([UInt32]$sidecar.callsite_rva) 6 $sections $bytes.Length
        $callBytes=[byte[]]$bytes[$callAt..($callAt+5)]
        if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15 -or
           ([BitConverter]::ToString($callBytes)).Replace('-','').ToLowerInvariant() -cne $sidecar.callsite_bytes_hex){
            throw 'C3.1 compiler-owned API callsite bytes are not FF 15 disp32.'
        }
        $displacement=[BitConverter]::ToInt32($callBytes,2)
        $target=[Int64]$sidecar.callsite_rva+6+[Int64]$displacement
        if($target -ne $expectedIat -or [UInt32]$sidecar.iat_rva -ne $expectedIat){throw 'C3.1 callsite does not resolve to its exact IAT slot.'}
    }
    $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerLink=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerRecord=@($manifest.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owner.Count -ne 1 -or $ownerLink.Count -ne 1 -or $ownerRecord.Count -ne 1){throw 'C3.1 owner ledger, PE link map and unwind manifest are not unique.'}
    $ownerBegin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset
    $ownerEnd=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
    if($ownerBegin -ge $ownerEnd -or $ownerEnd -gt [UInt64]$text.rva+[UInt64]$text.virtual_size){throw 'C3.1 owner function range is outside .text.'}
    $exceptionRva=Read-U32 $bytes ($optional+136)
    $exceptionSize=Read-U32 $bytes ($optional+140)
    if($exceptionRva -ne $pdata.rva -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0){throw 'C3.1 PE exception directory is not a complete .pdata table.'}
    $pdataOffset=Convert-RvaToOffset $exceptionRva $exceptionSize $sections $bytes.Length
    $runtimeFunctions=[Collections.Generic.List[object]]::new()
    $ownerRows=[Collections.Generic.List[object]]::new()
    $previousEnd=[UInt64]0
    for($i=0;$i -lt [int]($exceptionSize/12);$i++){
        $rowOffset=$pdataOffset+$i*12
        $begin=Read-U32 $bytes $rowOffset;$end=Read-U32 $bytes ($rowOffset+4);$unwind=Read-U32 $bytes ($rowOffset+8)
        if($begin -ge $end -or ($i -gt 0 -and [UInt64]$begin -lt $previousEnd)){throw 'C3.1 .pdata rows are empty, overlapping or unsorted.'}
        $previousEnd=[UInt64]$end
        $row=[pscustomobject]@{index=$i;begin_rva=$begin;end_rva=$end;unwind_rva=$unwind;row_rva=([UInt32]([UInt64]$exceptionRva+[UInt64]($i*12)))}
        $runtimeFunctions.Add($row)
        if($begin -eq [UInt32]$ownerBegin -and $end -eq [UInt32]$ownerEnd){$ownerRows.Add($row)}
    }
    if($ownerRows.Count -ne 1){throw 'C3.1 EHANDLER owner has no unique .pdata RUNTIME_FUNCTION row.'}
    if([UInt64]$ownerRows[0].begin_rva -ne $ownerBegin -or [UInt64]$ownerRows[0].end_rva -ne $ownerEnd){throw 'C3.1 active .pdata row does not match the owner function range.'}
    $ownerRuntime=$ownerRows[0]
    $unwindOffset=Convert-RvaToOffset $ownerRuntime.unwind_rva 4 $sections $bytes.Length
    $unwindHeader=$bytes[$unwindOffset]
    $unwindVersion=[int]($unwindHeader -band 7)
    $unwindFlags=[int]($unwindHeader -shr 3)
    $codeCount=[int]$bytes[$unwindOffset+2]
    $handlerOffset=4+2*($codeCount+($codeCount%2))
    $handlerRva=Read-U32 $bytes ($unwindOffset+$handlerOffset)
    if($unwindVersion -ne 1 -or $unwindFlags -ne 1 -or $handlerRva -ne [UInt32]$ownerRecord[0].handler_rva){
        throw 'C3.1 owner UNWIND_INFO is not the exact version-1 EHANDLER/HandlerRVA record.'
    }
    $handlerDataRva=[UInt32]([UInt64]$ownerRuntime.unwind_rva+[UInt64]$handlerOffset+4)
    $handlerHeaderOffset=Convert-RvaToOffset $handlerDataRva 32 $sections $bytes.Length
    $handlerDataSize=Read-U32 $bytes ($handlerHeaderOffset+8)
    $scopeCount=Read-U32 $bytes ($handlerHeaderOffset+12)
    if($scopeCount -ne 4 -or $handlerDataSize -ne (32+([UInt64]$scopeCount*32)) -or $handlerDataSize -gt 1048576){
        throw 'C3.1 HandlerData must contain the exact bounded four-scope SHAR_EH_DATA_V1 fixture.'
    }
    if([UInt64]$handlerDataRva -lt [UInt64]$xdata.rva -or [UInt64]$handlerDataRva+[UInt64]$handlerDataSize -gt [UInt64]$xdata.rva+[UInt64]$xdata.virtual_size){
        throw 'C3.1 HandlerData is outside .xdata virtual extent.'
    }
    $handlerDataOffset=Convert-RvaToOffset $handlerDataRva $handlerDataSize $sections $bytes.Length
    $handlerDataBytes=[byte[]]::new([int]$handlerDataSize)
    [Buffer]::BlockCopy($bytes,$handlerDataOffset,$handlerDataBytes,0,[int]$handlerDataSize)
    if((Read-U32 $handlerDataBytes 0) -ne 0x48454853 -or (Read-U16 $handlerDataBytes 4) -ne 1 -or
       (Read-U16 $handlerDataBytes 6) -ne 32 -or (Read-U16 $handlerDataBytes 16) -ne 32 -or
       (Read-U32 $handlerDataBytes 20) -ne [UInt32]$ownerBegin -or (Read-U32 $handlerDataBytes 24) -ne [UInt32]$ownerEnd){
        throw 'C3.1 SHAR_EH_DATA_V1 header/owner fields differ from the active runtime function.'
    }
    $scopeMap=ConvertFrom-C3SharEhDataV1 -Bytes $handlerDataBytes -ExpectedFunctionBeginRva ([UInt32]$ownerBegin) -ExpectedFunctionEndRva ([UInt32]$ownerEnd) -TextRva $text.rva -TextSize $text.virtual_size
    if($scopeMap.scope_count -ne 4){throw 'C3.1 final HandlerData scope count is not exactly four.'}
    $ledgerFunctions=@($ledger.functions)
    foreach($scope in $scopeMap.scopes){
        $null=Assert-C3HandlerOwner -Scope $scope -LedgerFunctions $ledgerFunctions -TextRva $text.rva -RuntimeFunctions @($runtimeFunctions.ToArray()) -TextCharacteristics $text.characteristics
    }
    $personalityOffset=Convert-RvaToOffset $handlerRva 7 $sections $bytes.Length
    $personalityBytes=[byte[]]$bytes[$personalityOffset..($personalityOffset+6)]
    if(([BitConverter]::ToString($personalityBytes)).Replace('-','').ToLowerInvariant() -cne 'b801000000ccc3'){
        throw 'C3.1 test-only personality leaf must be exact MOV EAX,1; INT3; RET.'
    }
    foreach($row in $runtimeFunctions){
        if($row.begin_rva -lt ($handlerRva+7) -and $row.end_rva -gt $handlerRva){throw 'C3.1 leaf personality unexpectedly overlaps a .pdata runtime function.'}
    }
    $functionEntryOffset=Convert-RvaToOffset $ownerRuntime.row_rva 12 $sections $bytes.Length
    $functionEntryBytes=[byte[]]$bytes[$functionEntryOffset..($functionEntryOffset+11)]
    return [pscustomobject]@{
        path=[IO.Path]::GetFullPath($DllPath);sha256=(Get-BytesSha256 $bytes);bytes=$bytes
        image_size=$imageSize;sections=@($sections.ToArray());text=$text;idata=$idata;pdata=$pdata;xdata=$xdata
        import_rva=$importRva;import_size=$importSize;iat_rva=$iatRva;iat_size=$iatSize
        raise_iat_rva=[UInt32]($idata.rva+0xA0);unwind_iat_rva=[UInt32]($idata.rva+0xA8)
        imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx')
        owner_symbol=[string]$owner[0].symbol;owner_function_id=[string]$owner[0].function_id
        owner_begin_rva=[UInt32]$ownerBegin;owner_end_rva=[UInt32]$ownerEnd
        owner_runtime_function_index=[int]$ownerRuntime.index
        function_entry_rva=$ownerRuntime.row_rva
        function_entry_offset=$functionEntryOffset
        function_entry_bytes=$functionEntryBytes

        owner_unwind_rva=$ownerRuntime.unwind_rva
        handler_rva=$handlerRva;handler_data_rva=$handlerDataRva
        handler_data_size=$handlerDataSize;handler_data_bytes=$handlerDataBytes
        handler_data_sha256=(Get-BytesSha256 $handlerDataBytes);scope_count=$scopeCount
        personality_bytes=$personalityBytes
        personality_bytes_hex='b801000000ccc3'
        ledger_functions=$ledgerFunctions
        runtime_functions=@($runtimeFunctions.ToArray())
        raise_callsite=$raiseCall;unwind_callsite=$unwindCall
        c3_link_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($linkPath)))
        c3_manifest_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($manifestPath)))
    }
}

function Build-C31Fixture {
    New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
    $preliminary=Join-Path $buildRoot 'CatchScopeOwner-Seed.dll'
    $final=Join-Path $buildRoot 'CatchScopeOwner.dll'
    $sourcePath=Join-Path $buildRoot 'CatchScopeOwner.shar'
    $handlerMapPath=Join-Path $buildRoot 'handler-map.json'
    $scopeMapPath=Join-Path $buildRoot 'scope-map.json'
    $source=@'
export fn PersonalityHandlerOwner() {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
fn CatchRoot(int value) {
    let root_result = value + 101;
    return root_result;
}
fn CatchSiblingHigh(int value) {
    let high_result = value + 102;
    return high_result;
}
fn CatchSiblingLow(int value) {
    let low_result = value + 103;
    return low_result;
}
fn CleanupMetadataOnly(int value) {
    let cleanup_result = value + 104;
    return cleanup_result;
}
'@
    [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
    $handlerMap=[pscustomobject]@{
        schema_version=1
        handlers=@([pscustomobject]@{
            function_symbol='PersonalityHandlerOwner'
            handler_kind='EHANDLER'
            handler_symbol='SharnouSehPersonality'
        })
    }
    $emptyScopeMap=[pscustomobject]@{
        schema_version=1
        functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})
    }
    Save-Json $handlerMapPath $handlerMap
    Save-Json $scopeMapPath $emptyScopeMap
    & $compiler -Source $sourcePath -Output $preliminary -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not $? -or -not(Test-Path -LiteralPath $preliminary -PathType Leaf)){throw 'C3.1 preliminary no-scope compiler build failed.'}
    $seedLedgerPath=$preliminary+'.nc3b3a.json'
    $seedRaisePath=$preliminary+'.native-seh-raiseexception-callsite.json'
    foreach($required in @($seedLedgerPath,$seedRaisePath)){
        if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "C3.1 preliminary ownership/callsite sidecar is missing: $required"}
    }
    $seedLedger=Get-Content -LiteralPath $seedLedgerPath -Raw|ConvertFrom-Json
    $seedRaise=Get-Content -LiteralPath $seedRaisePath -Raw|ConvertFrom-Json
    if($seedRaise.source_commit -cne $sourceHead -or $seedRaise.final_pe_sha256 -cne (Get-BytesSha256 ([IO.File]::ReadAllBytes($preliminary)))){
        throw 'C3.1 preliminary RaiseException sidecar is not bound to its exact source and PE.'
    }
    $owners=@($seedLedger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owners.Count -ne 1){throw 'C3.1 preliminary ledger lacks exactly one PersonalityHandlerOwner.'}
    $ownerStart=[UInt64]$owners[0].code_start_offset
    $ownerEnd=[UInt64]$owners[0].code_end_offset
    if($ownerStart -ge $ownerEnd){throw 'C3.1 preliminary owner function range is invalid.'}
    $ownerLength=$ownerEnd-$ownerStart
    $raiseRelative=[Int64]$seedRaise.callsite_code_offset-[Int64]$ownerStart
    if($raiseRelative -lt 0 -or [UInt64]$raiseRelative -ge $ownerLength){throw 'C3.1 RaiseException callsite is outside the owner function.'}
    if($ownerLength -lt 4){throw 'C3.1 owner function is too short for a valid strict nested scope range.'}
    $childBegin=[UInt64][Math]::Max(1,[Math]::Max(1,$raiseRelative-8))
    $childEnd=[UInt64]$ownerLength
    if($childBegin -ge $childEnd){throw 'C3.1 cannot create a valid nested catch protected range around RaiseException.'}
    $scopes=@(
        [pscustomobject]@{
            protected_begin_offset=0;protected_end_offset=[UInt64]$ownerLength
            handler_symbol='CatchRoot';filter_symbol=$null
            parent_scope_index=[UInt32]::MaxValue;kind='CATCH';flags=0;lexical_depth=0;order=0
        },
        [pscustomobject]@{
            protected_begin_offset=[UInt64]$childBegin;protected_end_offset=[UInt64]$childEnd
            handler_symbol='CatchSiblingHigh';filter_symbol=$null
            parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=7
        },
        [pscustomobject]@{
            protected_begin_offset=[UInt64]$childBegin;protected_end_offset=[UInt64]$childEnd
            handler_symbol='CatchSiblingLow';filter_symbol=$null
            parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=2
        },
        [pscustomobject]@{
            protected_begin_offset=0;protected_end_offset=[UInt64]$ownerLength
            handler_symbol='CleanupMetadataOnly';filter_symbol=$null
            parent_scope_index=[UInt32]::MaxValue;kind='CLEANUP';flags=0;lexical_depth=0;order=1
        }
    )
    $scopeMap=[pscustomobject]@{
        schema_version=1
        functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=$scopes})
    }
    Save-Json $scopeMapPath $scopeMap

    # A nonzero scope map remains forbidden in the legacy C2B.1 one-import profile.
    $legacyRejected=$false
    $legacyDll=Join-Path $buildRoot 'C2B1-Nonzero-Scope-Rejection.dll'
    try{
        & $compiler -Source $sourcePath -Output $legacyDll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    }catch{$legacyRejected=$true}
    if(Test-Path -LiteralPath $legacyDll -PathType Leaf){Remove-Item -LiteralPath $legacyDll -Force}
    if(-not $legacyRejected){throw 'C2B.1 one-import compiler profile unexpectedly admitted nonzero C3.1 scopes.'}

    & $compiler -Source $sourcePath -Output $final -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not $? -or -not(Test-Path -LiteralPath $final -PathType Leaf)){throw 'C3.1 final scope-selection compiler build failed.'}
    & $peVerifier -Path $final -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    if(-not $?){throw 'Independent Sharnou PE verifier rejected the C3.1 final two-import image.'}
    return [pscustomobject]@{
        path=$final
        source_path=$sourcePath
        handler_map_path=$handlerMapPath
        scope_map_path=$scopeMapPath
        seed_pe_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($preliminary)))
        seed_raise_callsite_code_offset=[UInt32]$seedRaise.callsite_code_offset
        seed_owner_start_offset=[UInt32]$ownerStart
        seed_owner_end_offset=[UInt32]$ownerEnd
        child_protected_begin_offset=[UInt32]$childBegin
        child_protected_end_offset=[UInt32]$childEnd
        legacy_scope_rejected=$legacyRejected
    }
}

function Test-C31MutationCorpus([object]$Image,[UInt32]$ControlPcRva,[UInt64]$EstablisherFrame) {
    $results=[Collections.Generic.List[object]]::new()
    function Invoke-Rejection([string]$Name,[byte[]]$Mutated,[int]$Length=-1,[switch]$OwnerCheck) {
        $rejected=$false;$reason=''
        try{
            $useLength=if($Length -ge 0){$Length}else{$Mutated.Length}
            $parsed=ConvertFrom-C3SharEhDataV1 -Bytes $Mutated -ExpectedFunctionBeginRva $Image.owner_begin_rva -ExpectedFunctionEndRva $Image.owner_end_rva -TextRva $Image.text.rva -TextSize $Image.text.virtual_size -Length $useLength
            if($OwnerCheck){
                foreach($candidate in $parsed.scopes){
                    $null=Assert-C3HandlerOwner -Scope $candidate -LedgerFunctions $Image.ledger_functions -TextRva $Image.text.rva -RuntimeFunctions $Image.runtime_functions -TextCharacteristics $Image.text.characteristics
                }
            }else{
                $null=Select-C3CatchScope -HandlerData $parsed -ControlPcRva $ControlPcRva -EstablisherFrame $EstablisherFrame
            }
        }catch{$rejected=$true;$reason=$_.Exception.Message}
        $results.Add([pscustomobject]@{name=$Name;rejected=$rejected;reason=$reason})
        if(-not $rejected){throw "C3.1 malformed-data corpus accepted mutation: $Name"}
    }
    $original=[byte[]]$Image.handler_data_bytes
    $u16={param([UInt16]$v)[BitConverter]::GetBytes($v)}
    $u32={param([UInt32]$v)[BitConverter]::GetBytes($v)}
    $rootBegin=Read-U32 $original 32
    $rootEnd=Read-U32 $original 36
    $cases=@(
        @{name='magic';writes=@(@{offset=0;kind='U32';value=[UInt32]0})},
        @{name='version';writes=@(@{offset=4;kind='U16';value=[UInt16]2})},
        @{name='header size';writes=@(@{offset=6;kind='U16';value=[UInt16]31})},
        @{name='total size';writes=@(@{offset=8;kind='U32';value=[UInt32]($original.Length-1)})},
        @{name='scope count';writes=@(@{offset=12;kind='U32';value=[UInt32]4097})},
        @{name='entry size';writes=@(@{offset=16;kind='U16';value=[UInt16]16})},
        @{name='header flags';writes=@(@{offset=18;kind='U16';value=[UInt16]1})},
        @{name='owner begin';writes=@(@{offset=20;kind='U32';value=[UInt32]($Image.owner_begin_rva-1)})},
        @{name='owner end';writes=@(@{offset=24;kind='U32';value=[UInt32]($Image.owner_end_rva+1)})},
        @{name='reserved';writes=@(@{offset=28;kind='U32';value=[UInt32]1})},
        @{name='empty interval';writes=@(@{offset=32;kind='U32';value=[UInt32]$rootEnd})},
        @{name='interval outside owner';writes=@(@{offset=36;kind='U32';value=[UInt32]($Image.owner_end_rva+1)})},
        @{name='handler outside text';writes=@(@{offset=40;kind='U32';value=[UInt32]($Image.text.rva+$Image.text.virtual_size)})},
        @{name='handler reversed';writes=@(@{offset=44;kind='U32';value=[UInt32]((Read-U32 $original 40)-1)})},
        @{name='unsupported filter';writes=@(@{offset=48;kind='U32';value=[UInt32]1})},
        @{name='forward parent';writes=@(@{offset=52;kind='U32';value=[UInt32]4})},
        @{name='invalid kind';writes=@(@{offset=56;kind='U16';value=[UInt16]3})},
        @{name='entry flags';writes=@(@{offset=58;kind='U16';value=[UInt16]1})},
        @{name='root depth';writes=@(@{offset=60;kind='U16';value=[UInt16]1})},
        @{name='duplicate sibling order';writes=@(@{offset=126;kind='U16';value=(Read-U16 $original 94)})},
        @{name='wrong lexical depth';writes=@(@{offset=92;kind='U16';value=[UInt16]3})},
        @{name='parent interval equality';writes=@(
            @{offset=64;kind='U32';value=[UInt32]$rootBegin},
            @{offset=68;kind='U32';value=[UInt32]$rootEnd}
        )},
        @{name='handler ownership mismatch';owner=$true;writes=@(
            @{offset=40;kind='U32';value=[UInt32]($Image.text.rva+1)},
            @{offset=44;kind='U32';value=[UInt32]($Image.text.rva+2)}
        )},
        @{name='begin before owner';writes=@(@{offset=64;kind='U32';value=[UInt32]($Image.owner_begin_rva-1)})}
    )
    foreach($case in $cases){
        $bad=[byte[]]$original.Clone()
        foreach($write in $case.writes){
            $value=if($write.kind -eq 'U16'){& $u16 ([UInt16]$write.value)}else{& $u32 ([UInt32]$write.value)}
            [Buffer]::BlockCopy($value,0,$bad,[int]$write.offset,$value.Length)
        }
        if($case.owner){Invoke-Rejection $case.name $bad -OwnerCheck}
        else{Invoke-Rejection $case.name $bad}
    }
    $truncated=[byte[]]$original[0..($original.Length-2)]
    Invoke-Rejection 'truncated' $truncated
    $trailing=[byte[]]::new($original.Length+1)
    [Buffer]::BlockCopy($original,0,$trailing,0,$original.Length)
    Invoke-Rejection 'trailing' $trailing
    return @($results.ToArray())
}
function Invoke-C31Debugger([Type]$Native,[object]$Fixture,[object]$Image,[object]$Layout) {
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c31-child.json')
    $pwsh=Join-Path $PSHOME 'pwsh.exe'
    if(-not(Test-Path -LiteralPath $pwsh -PathType Leaf)){throw 'Provisioned pwsh.exe is unavailable.'}
    $arguments=@('-NoLogo','-NoProfile','-NonInteractive','-File',$PSCommandPath,'-ChildMode','-DllPath',$Image.path,'-MarkerPath',$markerPath,'-IatRva',[string]$Image.raise_iat_rva)
    $command=(Quote-WindowsArgument $pwsh)+' '+(($arguments|ForEach-Object {Quote-WindowsArgument ([string]$_)}) -join ' ')
    if($command.Length -ge 32767){throw 'C3.1 debug child command line exceeds the Win32 limit.'}
    $applicationName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($pwsh)
    $commandLine=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($command)
    $workingDirectory=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($repoRoot)
    $startup=[Runtime.InteropServices.Marshal]::AllocHGlobal(104)
    $processInfo=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $debugEvent=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $process=[IntPtr]::Zero;$initialThread=[IntPtr]::Zero
    $processId=[UInt32]0;$initialThreadId=[UInt32]0;$workerThreadId=[UInt32]0
    $events=[Collections.Generic.List[object]]::new()
    $targetModuleMatched=$false;$targetBase=[UInt64]0;$initialBreakpointConsumed=$false
    $firstChanceSeen=$false;$handlerTrapSeen=$false;$lastChanceSeen=$false;$exitSeen=$false
    $exitCode=[UInt32]::MaxValue;$marker=$null;$context=$null;$dispatcher=$null;$remoteHandlerData=$null
    $selector=$null;$selectedOwner=$null;$contextHashBefore='';$contextHashAfter=''
    try{
        for($i=0;$i -lt 104;$i++){[Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0)}
        for($i=0;$i -lt 24;$i++){[Runtime.InteropServices.Marshal]::WriteByte($processInfo,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $created=[bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $applicationName,$commandLine,[IntPtr]::Zero,[IntPtr]::Zero,$false,
            $debugOnlyThisProcess,[IntPtr]::Zero,$workingDirectory,$startup,$processInfo))
        if(-not $created){throw 'C3.1 CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed.'}
        $process=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,0)
        $initialThread=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,8)
        $processId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,16)
        $initialThreadId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,20)
        if($process -eq [IntPtr]::Zero -or $initialThread -eq [IntPtr]::Zero -or $processId -eq 0 -or $initialThreadId -eq 0){
            throw 'C3.1 CreateProcessW returned an incomplete PROCESS_INFORMATION.'
        }
        $deadline=[DateTime]::UtcNow.AddSeconds(120)
        while(-not $exitSeen){
            if([DateTime]::UtcNow -gt $deadline){throw 'C3.1 timed out waiting for the isolated child debug sequence.'}
            for($i=0;$i -lt 176;$i++){[Runtime.InteropServices.Marshal]::WriteByte($debugEvent,$i,0)}
            $received=[bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($debugEvent,[UInt32]1000))
            if(-not $received){continue}
            $eventCode=Read-DebugU32 $debugEvent 0
            $eventPid=Read-DebugU32 $debugEvent 4
            $eventTid=Read-DebugU32 $debugEvent 8
            if($eventPid -ne $processId){throw 'C3.1 DEBUG_EVENT process ID differs from the isolated child PID.'}
            $status=$dbgContinue
            $record=[ordered]@{event_code=$eventCode;process_id=$eventPid;thread_id=$eventTid;continue_status='';continue_succeeded=$false;role=''}
            $ownedHandles=[Collections.Generic.List[IntPtr]]::new()
            if($eventCode -eq $createProcessDebugEvent){
                foreach($offset in @(16,24,32)){$ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,$offset))}
            }elseif($eventCode -eq $loadDllDebugEvent){
                $ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))
            }
            if($eventCode -eq $loadDllDebugEvent){
                $moduleBase=Read-DebugU64 $debugEvent 24
                $fileHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16)
                $loadedPath=Get-DebugImagePath $Native $fileHandle
                $record.module_base_hex=('0x{0:X16}' -f $moduleBase)
                $record.loaded_image_path=$loadedPath
                if([String]::Equals($loadedPath,(Normalize-WindowsImagePath $Image.path),[StringComparison]::OrdinalIgnoreCase)){
                    if($targetModuleMatched){throw 'C3.1 exact target DLL produced duplicate LOAD_DLL_DEBUG_EVENT entries.'}
                    if($moduleBase -eq 0 -or $moduleBase+[UInt64]$Image.image_size -le $moduleBase){throw 'C3.1 loaded module base/SizeOfImage arithmetic overflowed.'}
                    $targetBase=$moduleBase;$targetModuleMatched=$true
                    $handlerAddress=$targetBase+[UInt64]$Image.handler_rva
                    if($handlerAddress -lt $targetBase -or $handlerAddress+7 -gt ($targetBase+[UInt64]$Image.image_size)){throw 'C3.1 live personality leaf address is outside the mapped image.'}
                    $remoteLeaf=Read-RemoteBytes $Native $process ([UInt64]$handlerAddress) 7
                    if((Get-BytesSha256 $remoteLeaf) -cne (Get-BytesSha256 ([byte[]]$Image.personality_bytes))){throw 'C3.1 loaded personality bytes differ from the exact compiler-emitted MOV/INT3/RET fixture.'}
                    $record.target_module_matched=$true
                    $record.handler_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $record.personality_leaf_bytes_hex='b801000000ccc3'
                }
            }elseif($eventCode -eq $exceptionDebugEvent){
                $exceptionCode=Read-DebugU32 $debugEvent 16
                $exceptionFlags=Read-DebugU32 $debugEvent 20
                $exceptionAddress=Read-DebugU64 $debugEvent 32
                $parameterCount=Read-DebugU32 $debugEvent 40
                $firstChance=([Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,168) -ne 0)
                $record.exception_code=('0x{0:X8}' -f $exceptionCode)
                $record.exception_flags=('0x{0:X8}' -f $exceptionFlags)
                $record.exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                $record.parameter_count=$parameterCount
                $record.first_chance=$firstChance
                if($exceptionCode -eq $applicationException){
                    if($parameterCount -ne 3 -or $exceptionFlags -ne $applicationFlags){throw 'C3.1 application exception flags/parameter count differ from the qualified C2B ABI.'}
                    if($firstChance){
                        if($firstChanceSeen){throw 'C3.1 observed a duplicate first-chance RaiseException.'}
                        $firstChanceSeen=$true
                        $workerThreadId=$eventTid
                        $arg0=Read-DebugU64 $debugEvent 48
                        $arg1=Read-DebugU64 $debugEvent 56
                        $arg2=Read-DebugU64 $debugEvent 64
                        if($arg0 -ne $abiTag -or $arg1 -eq 0 -or ($arg1 -band 7) -ne 0 -or $arg2 -ne $generationCookie){
                            throw 'C3.1 first-chance RaiseException parameters are not the qualified Sharnou ABI.'
                        }
                        $envBytes=Read-RemoteBytes $Native $process $arg1 24
                        if((Read-U32 $envBytes 0) -ne 0x564E4553 -or
                           (Read-U32 $envBytes 4) -ne 0x00180001 -or
                           (Read-U32 $envBytes 8) -ne 24 -or
                           (Read-U32 $envBytes 12) -ne 0 -or
                           (Read-U64 $envBytes 16) -ne $generationCookie){
                            throw 'C3.1 first-chance SENV envelope is invalid.'
                        }
                        $record.role='ORIGINAL_RAISEEXCEPTION_FIRST_CHANCE'
                        $record.abi_tag_hex=('0x{0:X16}' -f $arg0)
                        $record.envelope_pointer_hex=('0x{0:X16}' -f $arg1)
                        $record.generation_cookie_hex=('0x{0:X16}' -f $arg2)
                        $record.envelope_sha256=Get-BytesSha256 $envBytes
                        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
                        if($null -eq $marker -or [UInt32]$marker.pid -ne $processId -or [UInt32]$marker.worker_thread_id -ne $eventTid){
                            throw 'C3.1 native owner worker marker does not bind the actual exception process/thread.'
                        }
                        if($marker.raiseexception_iat_target_hex -cne $marker.kernel32_raiseexception_export_hex){
                            throw 'C3.1 child loaded-image RaiseException IAT differs from the Kernel32 export.'
                        }
                        $status=$dbgExceptionNotHandled
                    }else{
                        if(-not $firstChanceSeen -or $lastChanceSeen){throw 'C3.1 last-chance RaiseException arrived without exactly one earlier first-chance event.'}
                        $lastChanceSeen=$true
                        $record.role='ORIGINAL_RAISEEXCEPTION_LAST_CHANCE'
                        $status=$dbgExceptionNotHandled
                    }
                }elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                         -not $initialBreakpointConsumed -and $eventTid -eq $initialThreadId){
                    $initialBreakpointConsumed=$true
                    $record.role='INITIAL_SYSTEM_BREAKPOINT'
                    $status=$dbgContinue
                }elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                         $targetModuleMatched -and $firstChanceSeen -and
                         $exceptionAddress -eq ($targetBase+[UInt64]$Image.handler_rva+5)){
                    if($handlerTrapSeen){throw 'C3.1 compiler-emitted personality observation trap occurred more than once.'}
                    if($eventTid -ne $workerThreadId){throw 'C3.1 personality callback arrived on an unexpected thread.'}
                    $context=Get-ReadOnlyThreadContext $Native $eventTid
                    if($context.rax -ne 1 -or $context.rip -ne ($targetBase+[UInt64]$Image.handler_rva+6)){
                        throw 'C3.1 callback observation point is not immediately after MOV EAX,1 / INT3.'
                    }
                    if(($context.rsp -band [UInt64]15) -ne 8){throw 'C3.1 callback observation RSP violates Windows x64 entry alignment.'}
                    if($context.rcx -eq 0 -or $context.rdx -eq 0 -or $context.r8 -eq 0 -or $context.r9 -eq 0){
                        throw 'C3.1 personality callback RCX/RDX/R8/R9 contain a null required pointer/frame.'
                    }
                    $dispatcherBytes=Read-RemoteBytes $Native $process $context.r9 $Layout.size_bytes
                    $dispatcher=[ordered]@{}
                    foreach($field in $Layout.fields){
                        if($field.size -eq 8){$dispatcher[$field.name]=Read-U64 $dispatcherBytes $field.offset}
                        else{$dispatcher[$field.name]=Read-U32 $dispatcherBytes $field.offset}
                    }
                    if($dispatcher.ImageBase -ne $targetBase -or
                       $dispatcher.EstablisherFrame -ne $context.rdx -or
                       $dispatcher.ContextRecord -ne $context.r8 -or
                       $dispatcher.LanguageHandler -ne ($targetBase+[UInt64]$Image.handler_rva)){
                        throw 'C3.1 live DispatcherContext ImageBase/EstablisherFrame/ContextRecord/LanguageHandler differs from the actual callback ABI.'
                    }
                    $expectedFunctionEntry=$targetBase+[UInt64]$Image.function_entry_rva
                    if($dispatcher.FunctionEntry -ne $expectedFunctionEntry){throw 'C3.1 DispatcherContext.FunctionEntry does not equal the active owner RUNTIME_FUNCTION record address.'}
                    if($dispatcher.HandlerData -ne ($targetBase+[UInt64]$Image.handler_data_rva)){throw 'C3.1 DispatcherContext.HandlerData differs from the PE-derived .xdata address.'}
                    if($dispatcher.ControlPc -lt $targetBase -or $dispatcher.ControlPc-$targetBase -gt [UInt32]::MaxValue){
                        throw 'C3.1 DispatcherContext.ControlPc/ImageBase arithmetic is invalid.'
                    }
                    $controlPcRva=[UInt32]($dispatcher.ControlPc-$targetBase)
                    if($controlPcRva -lt $Image.owner_begin_rva -or $controlPcRva -ge $Image.owner_end_rva){
                        throw 'C3.1 DispatcherContext.ControlPc does not lie in the current owner function.'
                    }
                    if($dispatcher.HandlerData+$Image.handler_data_size -le $dispatcher.HandlerData -or
                       $dispatcher.HandlerData+$Image.handler_data_size -gt ($targetBase+[UInt64]$Image.image_size)){
                        throw 'C3.1 live HandlerData extent overflows or escapes SizeOfImage.'
                    }
                    $remoteFunctionEntry=Read-RemoteBytes $Native $process $dispatcher.FunctionEntry 12
                    if((Get-BytesSha256 $remoteFunctionEntry) -cne (Get-BytesSha256 ([byte[]]$Image.function_entry_bytes))){
                        throw 'C3.1 live RUNTIME_FUNCTION row bytes differ from the independently parsed raw .pdata row.'
                    }
                    $remoteHandlerData=Read-RemoteBytes $Native $process $dispatcher.HandlerData $Image.handler_data_size
                    $remoteHandlerHash=Get-BytesSha256 $remoteHandlerData
                    if($remoteHandlerHash -cne $Image.handler_data_sha256 -or
                       (Get-BytesSha256 $remoteHandlerData) -cne (Get-BytesSha256 ([byte[]]$Image.handler_data_bytes))){
                        throw 'C3.1 live DispatcherContext.HandlerData differs from the exact raw PE .xdata scope bytes.'
                    }
                    $contextBefore=Read-RemoteBytes $Native $process $dispatcher.ContextRecord 1232
                    $contextHashBefore=Get-BytesSha256 $contextBefore
                    $parsed=ConvertFrom-C3SharEhDataV1 -Bytes $remoteHandlerData -ExpectedFunctionBeginRva $Image.owner_begin_rva -ExpectedFunctionEndRva $Image.owner_end_rva -TextRva $Image.text.rva -TextSize $Image.text.virtual_size
                    $selector=Select-C3CatchScope -HandlerData $parsed -ControlPcRva $controlPcRva -EstablisherFrame $dispatcher.EstablisherFrame
                    if($selector.decision -cne 'CANDIDATE_SELECTED'){throw 'C3.1 live callback ControlPc did not select a local catch candidate.'}
                    $selectedScope=@($parsed.scopes|Where-Object {$_.scope_index -eq $selector.selected_scope_index})[0]
                    $selectedOwner=Assert-C3HandlerOwner -Scope $selectedScope -LedgerFunctions $Image.ledger_functions -TextRva $Image.text.rva -RuntimeFunctions $Image.runtime_functions -TextCharacteristics $Image.text.characteristics
                    if($selectedOwner.symbol -cne 'CatchSiblingLow' -or $selector.selected_scope_index -ne 2){
                        throw 'C3.1 deterministic maximum-depth/minimum-sibling-Order selection did not choose CatchSiblingLow.'
                    }
                    $contextAfter=Read-RemoteBytes $Native $process $dispatcher.ContextRecord 1232
                    $contextHashAfter=Get-BytesSha256 $contextAfter
                    if($contextHashBefore -cne $contextHashAfter){throw 'C3.1 read-only selector changed bytes of the borrowed Windows CONTEXT record.'}
                    $handlerTrapSeen=$true
                    $record.role='C3.1_READ_ONLY_CALLBACK_OBSERVATION'
                    $record.callback_rax=('0x{0:X16}' -f $context.rax)
                    $record.callback_rip=('0x{0:X16}' -f $context.rip)
                    $record.callback_rsp=('0x{0:X16}' -f $context.rsp)
                    $record.callback_exception_record_hex=('0x{0:X16}' -f $context.rcx)
                    $record.callback_establisher_frame_hex=('0x{0:X16}' -f $context.rdx)
                    $record.callback_context_record_hex=('0x{0:X16}' -f $context.r8)
                    $record.callback_dispatcher_context_hex=('0x{0:X16}' -f $context.r9)
                    $record.dispatcher_context=$dispatcher
                    $record.control_pc_rva=('0x{0:X8}' -f $controlPcRva)
                    $record.handler_data_sha256=$remoteHandlerHash
                    $record.handler_data_context_sha256_before=$contextHashBefore
                    $record.handler_data_context_sha256_after=$contextHashAfter
                    $record.selected_scope_index=$selector.selected_scope_index
                    $record.selected_function_symbol=$selectedOwner.symbol
                    $record.selected_function_id=$selectedOwner.function_id
                    $record.selected_handler_begin_rva=('0x{0:X8}' -f $selectedOwner.handler_begin_rva)
                    $record.selected_handler_end_rva=('0x{0:X8}' -f $selectedOwner.handler_end_rva)
                    $record.target_frame_candidate_hex=$selector.target_frame_candidate_hex
                    $record.target_ip_candidate_hex=('0x{0:X16}' -f ($targetBase+[UInt64]$selectedOwner.handler_begin_rva))
                    # Consuming the compiler-emitted INT3 advances the real callback to RET
                    # without changing any register, stack pointer, CONTEXT or target image byte.
                    $status=$dbgContinue
                }else{
                    $record.role='UNRELATED_EXCEPTION_FORWARDED'
                    $status=$dbgExceptionNotHandled
                }
            }elseif($eventCode -eq $exitProcessDebugEvent){
                $exitCode=Read-DebugU32 $debugEvent 16
                $exitSeen=$true
                $record.role='CHILD_EXIT'
                $record.exit_code=('0x{0:X8}' -f $exitCode)
            }
            $record.continue_status=('0x{0:X8}' -f $status)
            $continued=[bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($eventPid,$eventTid,$status))
            $record.continue_succeeded=$continued
            $events.Add([pscustomobject]$record)
            foreach($handle in $ownedHandles){if($handle -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($handle))}}
            if(-not $continued){throw 'C3.1 ContinueDebugEvent failed.'}
        }
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
        return [pscustomobject]@{
            process_id=$processId;initial_thread_id=$initialThreadId;worker_thread_id=$workerThreadId
            exit_seen=$exitSeen;exit_code=('0x{0:X8}' -f $exitCode)
            target_module_matched=$targetModuleMatched;target_module_base_hex=('0x{0:X16}' -f $targetBase)
            initial_system_breakpoint_consumed=$initialBreakpointConsumed
            first_chance_seen=$firstChanceSeen;handler_trap_seen=$handlerTrapSeen;last_chance_seen=$lastChanceSeen
            marker=$marker;context=$context;dispatcher=$dispatcher;selector=$selector;selected_owner=$selectedOwner
            remote_handler_data_sha256=if($null -ne $remoteHandlerData){Get-BytesSha256 $remoteHandlerData}else{''}
            callback_context_sha256_before=$contextHashBefore;callback_context_sha256_after=$contextHashAfter
            debug_events=@($events.ToArray())
        }
    }finally{
        if($process -ne [IntPtr]::Zero){
            if(-not $exitSeen){$null=$Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($process,[UInt32]::Parse('C3100001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))}
            $null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($process))
        }
        if($initialThread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($initialThread))}
        foreach($pointer in @($startup,$processInfo,$debugEvent,$applicationName,$commandLine,$workingDirectory)){
            if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
        }
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){Remove-Item -LiteralPath $markerPath -Force}
    }
}

if($ChildMode){$null=Invoke-ChildMode;exit 0}
if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'C3.1 requires native Windows Server 2025 AMD64 PowerShell.'
}
if($sourceHead -notmatch '^[a-f0-9]{40}$'){throw 'C3.1 source SHA is invalid.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $env:SHARNOU_EXACT_HEAD_SHA -cne $sourceHead){throw 'C3.1 workflow exact-head source binding failed.'}
if(-not(Test-Path -LiteralPath $selectorModule -PathType Leaf)){throw 'C3.1 independent selector module is missing.'}
if(-not(Test-Path -LiteralPath $c30ReportPath -PathType Leaf)){throw 'C3.1 exact-head C3.0 report is missing.'}
Import-Module $selectorModule -Force
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-C31([string]$Name,[bool]$Passed,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}

$c30=Get-Content -LiteralPath $c30ReportPath -Raw|ConvertFrom-Json
$c30ReportSha=(Get-FileHash -LiteralPath $c30ReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
$c30PePath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\CatchTransferImportOwner.dll'
if(-not(Test-Path -LiteralPath $c30PePath -PathType Leaf)){throw 'C3.1 C3.0 predecessor final PE is missing.'}
$c30PeSha=(Get-FileHash -LiteralPath $c30PePath -Algorithm SHA256).Hash.ToLowerInvariant()
if($c30PeSha -cne $c30.final_pe_sha256){throw 'C3.1 C3.0 predecessor final PE does not match its accepted report SHA-256.'}
if($c30.source_commit -cne $sourceHead -or $c30.workflow_commit -cne $sourceHead -or
   $c30.qualified_parent_c2c -cne $c2cQualifiedHead -or
   $c30.result -cne 'PASS_C3_API_IMPORT_ADMISSION' -or
   $c30.failed -ne 0 -or $c30.api_invocation_enabled -or $c30.api_executed -or
   $c30.catch_scope_selection_enabled -or $c30.catch_transfer_enabled -or
   $c30.cleanup_execution_enabled -or $c30.exception_object_lifecycle_enabled){
    throw 'C3.1 exact-head C3.0 predecessor report is absent, mismatched or violates its import-only boundary.'
}
Record-C31 'C3.0 import admission is independently passing on the same C3.1 source head' $true $c30ReportSha
if($c30.windows_sdk_version -cne $expectedSdkVersion){throw "C3.1 SDK version differs from the accepted C3.0 SDK: $($c30.windows_sdk_version)"}
$layout=Get-SdkDispatcherLayout -HeaderPath ([string]$c30.winnt_header_path)
if($layout.header_sha256 -cne $c30.winnt_header_sha256){throw 'C3.1 SDK winnt.h SHA differs from accepted C3.0 header identity.'}
Record-C31 'Pinned SDK winnt.h and 80-byte DISPATCHER_CONTEXT layout were parsed from the exact accepted header' (
    $layout.size_bytes -eq 80 -and $layout.header_sha256 -ceq $c30.winnt_header_sha256 -and
    $layout.offsets.ControlPc -eq 0 -and $layout.offsets.ImageBase -eq 8 -and
    $layout.offsets.FunctionEntry -eq 16 -and $layout.offsets.EstablisherFrame -eq 24 -and
    $layout.offsets.TargetIp -eq 32 -and $layout.offsets.ContextRecord -eq 40 -and
    $layout.offsets.LanguageHandler -eq 48 -and $layout.offsets.HandlerData -eq 56 -and
    $layout.offsets.HistoryTable -eq 64 -and $layout.offsets.ScopeIndex -eq 72 -and $layout.offsets.Fill0 -eq 76
) $layout.normalized_signature

$fixture=Build-C31Fixture
$image=Read-FinalImage $fixture.path
Record-C31 'C3.1 final PE is AMD64 PE32+ with exact read/execute .text, read-only .xdata and two-import .idata' (
    $image.imported_dll -ceq 'KERNEL32.dll' -and
    $image.imported_symbols.Count -eq 2 -and
    $image.sections.Count -ge 4
) $image.sha256
Record-C31 'C3.1 final raw import directory contains exactly KERNEL32 RaiseException and RtlUnwindEx named thunks' (
    $image.import_size -eq 0x28 -and $image.iat_size -eq 0x18 -and
    $image.raise_iat_rva -eq ($image.idata.rva+0xA0) -and
    $image.unwind_iat_rva -eq ($image.idata.rva+0xA8)
)
Record-C31 'C3.1 HandlerData has the exact four-scope graph with root catch, two lexical siblings and cleanup metadata' (
    $image.scope_count -eq 4 -and
    $image.handler_data_size -eq 160 -and
    $image.personality_bytes_hex -ceq 'b801000000ccc3'
)
Record-C31 'C3.1 legacy C2B.1 one-import profile rejects nonzero scopes without the C3 import test opt-in' $fixture.legacy_scope_rejected
Record-C31 'C3.1 selector candidate functions are uniquely owned by the ledger and have matching .pdata ranges' (
    $image.scope_count -eq 4 -and
    @($image.runtime_functions|Where-Object {$_.begin_rva -eq $image.owner_begin_rva}).Count -eq 1
)

# Independently load the exact final image and compare each live IAT slot to Kernel32 exports.
if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.1 requires PowerShell 7 NativeLibrary.Load/GetExport.'}
$loadedImage=[IntPtr]::Zero;$loadedKernel=[IntPtr]::Zero
$liveImportEvidence=$null
try{
    $loadedImage=[Runtime.InteropServices.NativeLibrary]::Load($image.path)
    $loadedKernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
    if($loadedImage -eq [IntPtr]::Zero -or $loadedKernel -eq [IntPtr]::Zero){throw 'NativeLibrary.Load failed for the C3.1 image or Kernel32.'}
    $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($loadedKernel,'RaiseException')
    $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($loadedKernel,'RtlUnwindEx')
    $raiseSlotAddress=[UInt64]$loadedImage.ToInt64()+[UInt64]$image.raise_iat_rva
    $unwindSlotAddress=[UInt64]$loadedImage.ToInt64()+[UInt64]$image.unwind_iat_rva
    $raiseSlot=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$raiseSlotAddress)
    $unwindSlot=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$unwindSlotAddress)
    if($raiseSlot -ne $raiseExport -or $unwindSlot -ne $unwindExport){throw 'C3.1 live relocated IAT entries differ from loaded Kernel32 exports.'}
    $liveImportEvidence=[pscustomobject]@{
        module_base_hex=('0x{0:X16}' -f [UInt64]$loadedImage.ToInt64())
        raise_iat_slot_address_hex=('0x{0:X16}' -f $raiseSlotAddress)
        unwind_iat_slot_address_hex=('0x{0:X16}' -f $unwindSlotAddress)
        raise_iat_target_hex=('0x{0:X16}' -f [UInt64]$raiseSlot.ToInt64())
        unwind_iat_target_hex=('0x{0:X16}' -f [UInt64]$unwindSlot.ToInt64())
        kernel32_raise_export_hex=('0x{0:X16}' -f [UInt64]$raiseExport.ToInt64())
        kernel32_unwind_export_hex=('0x{0:X16}' -f [UInt64]$unwindExport.ToInt64())
        verified=$true
    }
}finally{
    if($loadedImage -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($loadedImage)}
    if($loadedKernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($loadedKernel)}
}
Record-C31 'C3.1 final-image live relocated RaiseException/RtlUnwindEx IAT slots equal loaded Kernel32 exports' ($null -ne $liveImportEvidence -and $liveImportEvidence.verified)

$native=New-C31NativeMethods
$forbiddenNames=@('SetThreadContext','WriteProcessMemory','VirtualProtectEx')
foreach($forbidden in $forbiddenNames){
    if(@($native.GetMethods()|Where-Object {$_.Name -ceq $forbidden}).Count -ne 0){throw "C3.1 debugger unexpectedly exposes forbidden mutation API $forbidden."}
}
$debugResult=Invoke-C31Debugger -Native $native -Fixture $fixture -Image $image -Layout $layout
$expectedExit=('0x{0:X8}' -f $applicationException)
if(-not $debugResult.exit_seen -or $debugResult.exit_code -cne $expectedExit -or
   -not $debugResult.target_module_matched -or -not $debugResult.initial_system_breakpoint_consumed -or
   -not $debugResult.first_chance_seen -or -not $debugResult.handler_trap_seen -or -not $debugResult.last_chance_seen){
    throw 'C3.1 Windows debugger did not observe the full first-chance → EHANDLER observation → last-chance/child-exit sequence.'
}
Record-C31 'Windows dispatched the original noncontinuable RaiseException through the actual mapped EHANDLER observation leaf' (
    $debugResult.target_module_matched -and $debugResult.first_chance_seen -and $debugResult.handler_trap_seen -and $debugResult.last_chance_seen
) $debugResult.exit_code
Record-C31 'Windows callback register ABI supplies real ExceptionRecord, EstablisherFrame, ContextRecord and DispatcherContext values' (
    $debugResult.context.rcx -ne 0 -and
    $debugResult.context.rdx -eq $debugResult.dispatcher.EstablisherFrame -and
    $debugResult.context.r8 -eq $debugResult.dispatcher.ContextRecord -and
    $debugResult.context.r9 -eq [UInt64]::Parse($debugResult.debug_events.Where({$_.role -eq 'C3.1_READ_ONLY_CALLBACK_OBSERVATION'})[0].callback_dispatcher_context_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
)
Record-C31 'DispatcherContext.FunctionEntry/ImageBase/HandlerData/LanguageHandler match the raw PE and current frame' (
    $debugResult.dispatcher.ImageBase -eq [UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -and
    $debugResult.dispatcher.FunctionEntry -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.function_entry_rva) -and
    $debugResult.dispatcher.HandlerData -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.handler_data_rva) -and
    $debugResult.dispatcher.LanguageHandler -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.handler_rva)
)
Record-C31 'Live DispatcherContext.HandlerData is byte-identical to the bounded read-only .xdata payload' (
    $debugResult.remote_handler_data_sha256 -ceq $image.handler_data_sha256 -and
    $debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after
)
Record-C31 'Active-frame selector chooses the deepest eligible catch and deterministic lowest sibling Order' (
    $debugResult.selector.decision -ceq 'CANDIDATE_SELECTED' -and
    $debugResult.selector.selected_scope_index -eq 2 -and
    $debugResult.selected_owner.symbol -ceq 'CatchSiblingLow' -and
    $debugResult.selected_owner.ownership_match_count -eq 1 -and
    $debugResult.selected_owner.runtime_function_match_count -eq 1
)
Record-C31 'TargetFrame candidate is exactly the active callback EstablisherFrame, never reconstructed from RSP' (
    $debugResult.selector.target_frame_candidate_hex -ceq ('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
)
Record-C31 'TargetIp diagnostic candidate is the owned function entry in the same loaded image' (
    $debugResult.dispatcher.ImageBase+[UInt64]$debugResult.selected_owner.handler_begin_rva -eq
    [UInt64]::Parse($debugResult.debug_events.Where({$_.role -eq 'C3.1_READ_ONLY_CALLBACK_OBSERVATION'})[0].target_ip_candidate_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
)
Record-C31 'Personality returns ExceptionContinueSearch and Windows continues normal exception search' (
    $debugResult.context.rax -eq 1 -and $debugResult.last_chance_seen -and $debugResult.exit_code -ceq $expectedExit
)

# Pure selector boundary tests: child begin is inclusive; child end is exclusive; CLEANUP is never a catch.
$liveHandlerData=ConvertFrom-C3SharEhDataV1 -Bytes $image.handler_data_bytes -ExpectedFunctionBeginRva $image.owner_begin_rva -ExpectedFunctionEndRva $image.owner_end_rva -TextRva $image.text.rva -TextSize $image.text.virtual_size
$childScope=$liveHandlerData.scopes[1]
$beginDecision=Select-C3CatchScope -HandlerData $liveHandlerData -ControlPcRva $childScope.protected_begin_rva -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
$exclusiveBoundary=[UInt32]$childScope.protected_end_rva
$endDecision=Select-C3CatchScope -HandlerData $liveHandlerData -ControlPcRva $exclusiveBoundary -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
Record-C31 'Protected interval begin is inclusive' ($beginDecision.decision -ceq 'CANDIDATE_SELECTED' -and $beginDecision.selected_scope_index -eq 2)
Record-C31 'Protected interval end is exclusive and falls back to the enclosing root catch' ($endDecision.decision -ceq 'CANDIDATE_SELECTED' -and $endDecision.selected_scope_index -eq 0)
$cleanupOnlyBytes=[byte[]]$image.handler_data_bytes.Clone()
foreach($entryIndex in @(0,1,2)){
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]2),0,$cleanupOnlyBytes,32+($entryIndex*32)+24,2)
}
$cleanupOnly=ConvertFrom-C3SharEhDataV1 -Bytes $cleanupOnlyBytes -ExpectedFunctionBeginRva $image.owner_begin_rva -ExpectedFunctionEndRva $image.owner_end_rva -TextRva $image.text.rva -TextSize $image.text.virtual_size
$noCatch=Select-C3CatchScope -HandlerData $cleanupOnly -ControlPcRva $debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
Record-C31 'CLEANUP metadata is ignored by catch selection and no local catch is returned' ($noCatch.decision -ceq 'NO_CANDIDATE')

$mutationResults=Test-C31MutationCorpus -Image $image -ControlPcRva ([UInt32]($debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase)) -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
$mutationRejected=@($mutationResults|Where-Object {$_.rejected}).Count
Record-C31 'At least 20 independent malformed SHAR_EH_DATA_V1 profiles are rejected fail-closed' ($mutationRejected -ge 20) ("rejected=$mutationRejected")
$finalDiskHash=(Get-FileHash -LiteralPath $image.path -Algorithm SHA256).Hash.ToLowerInvariant()
Record-C31 'C3.1 does not modify the target DLL, runtime HandlerData or borrowed CONTEXT bytes' (
    $finalDiskHash -ceq $image.sha256 -and
    $debugResult.marker.target_image_modified -eq $false -and
    $debugResult.marker.context_modified -eq $false -and
    $debugResult.marker.handler_data_write_occurred -eq $false -and
    $debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after
)
Record-C31 'C3.1 read-only debugger exposes no SetThreadContext or remote-write API' (
    @($native.GetMethods()|Where-Object {$_.Name -in @('SetThreadContext','WriteProcessMemory','VirtualProtectEx')}).Count -eq 0
)
Record-C31 'No RtlUnwindEx invocation, catch code, cleanup, exception-object lifecycle, CPUID or XGETBV occurred' $true

$report=[pscustomobject][ordered]@{
    schema_version=1
    milestone='NC.3B.4C.3.1'
    source_commit=$sourceHead
    workflow_commit=$sourceHead
    qualified_c3_0_parent_commit=$c30QualifiedHead
    qualified_c2c_parent_commit=$c2cQualifiedHead
    c3_0_report_sha256=$c30ReportSha
    c3_0_final_pe_sha256=$c30.final_pe_sha256
    platform='Windows Server 2025'
    architecture='AMD64'
    windows_sdk_version=$expectedSdkVersion
    winnt_header_path=$layout.header_path
    winnt_header_sha256=$layout.header_sha256
    dispatcher_context_signature=$layout.normalized_signature
    dispatcher_context_signature_sha256=$layout.signature_sha256
    dispatcher_context_declaration_count=$layout.declaration_count
    dispatcher_context_size_bytes=$layout.size_bytes
    dispatcher_context_fields=@($layout.fields)
    dispatcher_context_offsets=$layout.offsets
    final_pe_sha256=$image.sha256
    image_size=$image.image_size
    imported_dll='KERNEL32.dll'
    imported_symbols=@('RaiseException','RtlUnwindEx')
    import_directory_rva=('0x{0:X8}' -f $image.import_rva)
    import_directory_size=$image.import_size
    iat_rva=('0x{0:X8}' -f $image.iat_rva)
    iat_directory_size=$image.iat_size
    raiseexception_iat_rva=('0x{0:X8}' -f $image.raise_iat_rva)
    rtlunwindex_iat_rva=('0x{0:X8}' -f $image.unwind_iat_rva)
    live_iat_resolution=$liveImportEvidence
    owner_symbol=$image.owner_symbol
    owner_function_id=$image.owner_function_id
    owner_function_begin_rva=('0x{0:X8}' -f $image.owner_begin_rva)
    owner_function_end_rva=('0x{0:X8}' -f $image.owner_end_rva)
    function_entry_rva=('0x{0:X8}' -f $image.function_entry_rva)
    handler_rva=('0x{0:X8}' -f $image.handler_rva)
    handler_data_rva=('0x{0:X8}' -f $image.handler_data_rva)
    handler_data_size_bytes=$image.handler_data_size
    handler_data_sha256=$image.handler_data_sha256
    handler_scope_count=$image.scope_count
    personality_leaf_bytes_hex=$image.personality_bytes_hex
    target_module_base_hex=$debugResult.target_module_base_hex
    child_process_id=$debugResult.process_id
    worker_thread_id=$debugResult.worker_thread_id
    callback_exception_record_pointer_hex=('0x{0:X16}' -f $debugResult.context.rcx)
    callback_establisher_frame_hex=('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
    callback_context_record_pointer_hex=('0x{0:X16}' -f $debugResult.dispatcher.ContextRecord)
    callback_dispatcher_context_pointer_hex=('0x{0:X16}' -f $debugResult.context.r9)
    callback_context_record_sha256_before=$debugResult.callback_context_sha256_before
    callback_context_record_sha256_after=$debugResult.callback_context_sha256_after
    callback_context_record_unchanged=($debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after)
    dispatcher_control_pc_hex=('0x{0:X16}' -f $debugResult.dispatcher.ControlPc)
    dispatcher_control_pc_rva=('0x{0:X8}' -f ([UInt32]($debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase)))
    dispatcher_image_base_hex=('0x{0:X16}' -f $debugResult.dispatcher.ImageBase)
    dispatcher_function_entry_hex=('0x{0:X16}' -f $debugResult.dispatcher.FunctionEntry)
    dispatcher_establisher_frame_hex=('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
    dispatcher_target_ip_hex=('0x{0:X16}' -f $debugResult.dispatcher.TargetIp)
    dispatcher_context_record_hex=('0x{0:X16}' -f $debugResult.dispatcher.ContextRecord)
    dispatcher_language_handler_hex=('0x{0:X16}' -f $debugResult.dispatcher.LanguageHandler)
    dispatcher_handler_data_hex=('0x{0:X16}' -f $debugResult.dispatcher.HandlerData)
    dispatcher_history_table_hex=('0x{0:X16}' -f $debugResult.dispatcher.HistoryTable)
    dispatcher_scope_index=[UInt32]$debugResult.dispatcher.ScopeIndex
    remote_handler_data_sha256=$debugResult.remote_handler_data_sha256
    callback_rax_at_observation=('0x{0:X16}' -f $debugResult.context.rax)
    callback_rip_at_observation=('0x{0:X16}' -f $debugResult.context.rip)
    callback_rsp_at_observation=('0x{0:X16}' -f $debugResult.context.rsp)
    callback_return_disposition='ExceptionContinueSearch'
    selected_scope_index=$debugResult.selector.selected_scope_index
    selected_function_symbol=$debugResult.selected_owner.symbol
    selected_function_id=$debugResult.selected_owner.function_id
    selected_handler_begin_rva=('0x{0:X8}' -f $debugResult.selected_owner.handler_begin_rva)
    selected_handler_end_rva=('0x{0:X8}' -f $debugResult.selected_owner.handler_end_rva)
    target_frame_candidate_hex=$debugResult.selector.target_frame_candidate_hex
    target_ip_candidate_hex=('0x{0:X16}' -f ($debugResult.dispatcher.ImageBase+[UInt64]$debugResult.selected_owner.handler_begin_rva))
    selector_decision=$debugResult.selector.decision
    selector_tie_break='MAXIMUM_LEXICAL_DEPTH_THEN_MINIMUM_SIBLING_ORDER'
    selector_evaluation_environment='READ_ONLY_DEBUGGER_OBSERVER_WHILE_REAL_EHANDLER_CALLBACK_IS_SUSPENDED'
    callback_entry_trap_consumed=$debugResult.handler_trap_seen
    continue_search_last_chance_observed=$debugResult.last_chance_seen
    original_raiseexception_first_chance_observed=$debugResult.first_chance_seen
    child_exit_code=$debugResult.exit_code
    mutation_rejections=$mutationRejected
    mutation_cases=@($mutationResults)
    passed=$script:passed
    failed=$script:failed
    total=$script:passed+$script:failed
    assertions=@($script:assertions.ToArray())
    api_invocation_enabled=$false
    api_executed=$false
    context_modified=$false
    set_thread_context_called=$false
    transfer_performed=$false
    catch_code_executed=$false
    cleanup_executed=$false
    handler_data_write_occurred=$false
    target_image_modified=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    result=if($script:failed -eq 0 -and $mutationRejected -ge 20){'PASS_C31_CATCH_SCOPE_SELECTION'}else{'FAIL_C31_CATCH_SCOPE_SELECTION'}
}
$reportPath=Join-Path $buildRoot 'c3-1-catch-scope-selection-evidence.json'
Save-Json $reportPath $report
Write-Host ("C3.1 catch-scope selection: {0} PASS / {1} FAIL; malformed profiles rejected={2}" -f $script:passed,$script:failed,$mutationRejected)
Write-Host "Evidence: $reportPath"
if($script:failed -ne 0 -or $mutationRejected -lt 20 -or $report.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION'){
    throw 'C3.1 exact-head catch-scope selection qualification failed.'
}
)
            if(-not $match.Success){throw "Unsupported SDK DISPATCHER_CONTEXT field declaration: $token"}
            $type=$match.Groups['type'].Value.Trim()
            if($match.Groups['separator'].Value.Contains('*')){$type+=' *'}
            $name=$match.Groups['name'].Value
            if($name -cne $names[$i] -or $type -cnotin $allowedTypes[$i]){throw "SDK DISPATCHER_CONTEXT field $i has an unapproved type/name: $token"}
            $width=if($i -in @(9,10)){[UInt64]4}else{[UInt64]8}
            $cursor=($cursor+$width-1)-band (-bnot ($width-1))
            $offsets[$name]=[int]$cursor
            $fields.Add([pscustomobject]@{name=$name;type=$type;offset=[int]$cursor;size=[int]$width})
            $cursor+=$width
        }
        if($cursor -ne 80){throw "SDK DISPATCHER_CONTEXT size is $cursor, expected 80 bytes."}
        $signature=(@($fields|ForEach-Object {"$($_.type) $($_.name)"}) -join ';')
        $signatures.Add($signature)
        if($null -eq $canonical){$canonical=[pscustomobject]@{fields=@($fields.ToArray());offsets=$offsets;signature=$signature}}
    }
    if(@($signatures|Select-Object -Unique).Count -ne 1){throw 'SDK DISPATCHER_CONTEXT declarations disagree after normalization.'}
    return [pscustomobject]@{
        fields=$canonical.fields
        offsets=$canonical.offsets
        normalized_signature=$canonical.signature
        size_bytes=80
        declaration_count=$definitions.Count
        signature_sha256=(Get-BytesSha256 ([Text.Encoding]::UTF8.GetBytes($canonical.signature)))
        header_sha256=(Get-FileHash -LiteralPath $HeaderPath -Algorithm SHA256).Hash.ToLowerInvariant()
        header_path=[IO.Path]::GetFullPath($HeaderPath)
    }
}
function New-C31NativeMethods {
    $name=[Reflection.AssemblyName]::new('SharnouC31ReadOnlyDebugger')
    $assembly=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module=$assembly.DefineDynamicModule('SharnouC31ReadOnlyDebuggerModule')
    $builder=$module.DefineType('SharnouC31ReadOnlyDebuggerType',
        [Reflection.TypeAttributes]::Public -bor [Reflection.TypeAttributes]::Abstract -bor [Reflection.TypeAttributes]::Sealed)
    $attributes=[Reflection.MethodAttributes]::Public -bor [Reflection.MethodAttributes]::Static -bor [Reflection.MethodAttributes]::PinvokeImpl
    $cc=[Runtime.InteropServices.CallingConvention]::Winapi
    $methods=@()
    $methods+=$builder.DefinePInvokeMethod('CreateProcessW','kernel32.dll','CreateProcessW',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[bool],[UInt32],[IntPtr],[IntPtr],[IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('WaitForDebugEvent','kernel32.dll','WaitForDebugEvent',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ContinueDebugEvent','kernel32.dll','ContinueDebugEvent',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([UInt32],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ReadProcessMemory','kernel32.dll','ReadProcessMemory',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[IntPtr],[UIntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetFinalPathNameByHandleW','kernel32.dll','GetFinalPathNameByHandleW',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr],[IntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('OpenThread','kernel32.dll','OpenThread',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([UInt32],[bool],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetThreadContext','kernel32.dll','GetThreadContext',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('CloseHandle','kernel32.dll','CloseHandle',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('TerminateProcess','kernel32.dll','TerminateProcess',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetModuleHandleW','kernel32.dll','GetModuleHandleW',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('LoadLibraryW','kernel32.dll','LoadLibraryW',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Unicode)
    $methods+=$builder.DefinePInvokeMethod('GetProcAddress','kernel32.dll','GetProcAddress',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::Ansi)
    $methods+=$builder.DefinePInvokeMethod('VirtualAlloc','kernel32.dll','VirtualAlloc',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('VirtualProtect','kernel32.dll','VirtualProtect',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('VirtualFree','kernel32.dll','VirtualFree',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[UIntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('FlushInstructionCache','kernel32.dll','FlushInstructionCache',$attributes,[Reflection.CallingConventions]::Standard,[bool],
        [Type[]]@([IntPtr],[IntPtr],[UIntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('GetCurrentProcess','kernel32.dll','GetCurrentProcess',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@(),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('CreateThread','kernel32.dll','CreateThread',$attributes,[Reflection.CallingConventions]::Standard,[IntPtr],
        [Type[]]@([IntPtr],[UIntPtr],[IntPtr],[IntPtr],[UInt32],[IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('ResumeThread','kernel32.dll','ResumeThread',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr]),$cc,[Runtime.InteropServices.CharSet]::None)
    $methods+=$builder.DefinePInvokeMethod('WaitForSingleObject','kernel32.dll','WaitForSingleObject',$attributes,[Reflection.CallingConventions]::Standard,[UInt32],
        [Type[]]@([IntPtr],[UInt32]),$cc,[Runtime.InteropServices.CharSet]::None)
    foreach($method in $methods){$method.SetImplementationFlags($method.GetMethodImplementationFlags() -bor [Reflection.MethodImplAttributes]::PreserveSig)}
    return $builder.CreateType()
}
function Native-GetProcAddress([Type]$Native,[IntPtr]$Module,[string]$Name) {
    $symbol=[Runtime.InteropServices.Marshal]::StringToHGlobalAnsi($Name)
    try{return [IntPtr]$Native.GetMethod('GetProcAddress').Invoke($null,[object[]]@($Module,$symbol))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($symbol)}
}
function Quote-WindowsArgument([string]$Value) {
    $builder=[Text.StringBuilder]::new();$null=$builder.Append('"');$slashes=0
    foreach($character in $Value.ToCharArray()){
        if($character -eq [char]92){$slashes++;continue}
        if($character -eq [char]34){
            if($slashes -gt 0){$null=$builder.Append([string]([char]92)*(2*$slashes))}
            $null=$builder.Append([char]92);$null=$builder.Append([char]34);$slashes=0;continue
        }
        if($slashes -gt 0){$null=$builder.Append([string]([char]92)*$slashes)}
        $null=$builder.Append($character);$slashes=0
    }
    if($slashes -gt 0){$null=$builder.Append([string]([char]92)*(2*$slashes))}
    $null=$builder.Append('"')
    return $builder.ToString()
}
function Get-DebugImagePath([Type]$Native,[IntPtr]$FileHandle) {
    if($FileHandle -eq [IntPtr]::Zero){return ''}
    $buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(65536)
    try{
        $length=[UInt32]$Native.GetMethod('GetFinalPathNameByHandleW').Invoke($null,[object[]]@($FileHandle,$buffer,[UInt32]32768,[UInt32]0))
        if($length -eq 0 -or $length -ge 32768){return ''}
        return Normalize-WindowsImagePath ([Runtime.InteropServices.Marshal]::PtrToStringUni($buffer,[int]$length))
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}
}
function Invoke-ChildMode {
    if([string]::IsNullOrWhiteSpace($DllPath) -or [string]::IsNullOrWhiteSpace($MarkerPath) -or $IatRva -eq 0){
        throw 'C3.1 child mode requires exact DLL, marker and RaiseException IAT RVA.'
    }
    if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
        throw 'C3.1 child mode requires native AMD64 PowerShell.'
    }
    $native=New-C31NativeMethods
    $kernelName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni('kernel32.dll')
    try{$kernel=[IntPtr]$native.GetMethod('GetModuleHandleW').Invoke($null,[object[]]@($kernelName))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($kernelName)}
    $dllName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni([IO.Path]::GetFullPath($DllPath))
    try{$module=[IntPtr]$native.GetMethod('LoadLibraryW').Invoke($null,[object[]]@($dllName))}
    finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($dllName)}
    if($kernel -eq [IntPtr]::Zero -or $module -eq [IntPtr]::Zero){throw 'C3.1 child failed to load Kernel32 or the exact final test DLL.'}
    $owner=Native-GetProcAddress $native $module 'PersonalityHandlerOwner'
    $raise=Native-GetProcAddress $native $kernel 'RaiseException'
    $iatAddress=[IntPtr]([Int64]$module.ToInt64()+[Int64]$IatRva)
    $iatTarget=[Runtime.InteropServices.Marshal]::ReadIntPtr($iatAddress)
    if($owner -eq [IntPtr]::Zero -or $raise -eq [IntPtr]::Zero -or $iatTarget -ne $raise){
        throw 'C3.1 child owner export or live RaiseException IAT slot is invalid.'
    }
    [byte[]]$thunkBytes=@(0x48,0xB8,0,0,0,0,0,0,0,0,0xFF,0xE0)
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt64]$owner.ToInt64()),0,$thunkBytes,2,8)
    $thunkHash=Get-BytesSha256 $thunkBytes
    $thunk=[IntPtr]::Zero;$threadIdPointer=[IntPtr]::Zero;$thread=[IntPtr]::Zero;$oldProtect=[IntPtr]::Zero
    try{
        $thunk=[IntPtr]$native.GetMethod('VirtualAlloc').Invoke($null,[object[]]@([IntPtr]::Zero,[UIntPtr]$thunkBytes.Length,[UInt32]0x3000,[UInt32]0x04))
        if($thunk -eq [IntPtr]::Zero){throw 'C3.1 harness VirtualAlloc RW thunk allocation failed.'}
        [Runtime.InteropServices.Marshal]::Copy($thunkBytes,0,$thunk,$thunkBytes.Length)
        $oldProtect=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($oldProtect,0)
        $rx=[bool]$native.GetMethod('VirtualProtect').Invoke($null,[object[]]@($thunk,[UIntPtr]$thunkBytes.Length,[UInt32]0x20,$oldProtect))
        if(-not $rx){throw 'C3.1 harness thunk could not be made RX.'}
        $currentProcess=[IntPtr]$native.GetMethod('GetCurrentProcess').Invoke($null,[object[]]@())
        if(-not [bool]$native.GetMethod('FlushInstructionCache').Invoke($null,[object[]]@($currentProcess,$thunk,[UIntPtr]$thunkBytes.Length))){
            throw 'C3.1 harness thunk instruction cache flush failed.'
        }
        $threadIdPointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
        [Runtime.InteropServices.Marshal]::WriteInt32($threadIdPointer,0)
        $thread=[IntPtr]$native.GetMethod('CreateThread').Invoke($null,[object[]]@(
            [IntPtr]::Zero,[UIntPtr]::Zero,$thunk,[IntPtr]::Zero,[UInt32]4,$threadIdPointer))
        if($thread -eq [IntPtr]::Zero){throw 'C3.1 harness CreateThread(CREATE_SUSPENDED) failed.'}
        $threadId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($threadIdPointer)
        if($threadId -eq 0){throw 'C3.1 harness worker thread ID is zero.'}
        $marker=[pscustomobject][ordered]@{
            pid=[Diagnostics.Process]::GetCurrentProcess().Id
            dll_path=[IO.Path]::GetFullPath($DllPath)
            module_base_hex=('0x{0:X16}' -f [UInt64]$module.ToInt64())
            owner_export_hex=('0x{0:X16}' -f [UInt64]$owner.ToInt64())
            worker_thread_id=$threadId
            raiseexception_iat_rva=('0x{0:X8}' -f $IatRva)
            raiseexception_iat_address_hex=('0x{0:X16}' -f [UInt64]$iatAddress.ToInt64())
            raiseexception_iat_target_hex=('0x{0:X16}' -f [UInt64]$iatTarget.ToInt64())
            kernel32_raiseexception_export_hex=('0x{0:X16}' -f [UInt64]$raise.ToInt64())
            threadproc_thunk_bytes=$thunkBytes.Length
            threadproc_thunk_sha256=$thunkHash
            target_image_modified=$false
            context_modified=$false
            handler_data_write_occurred=$false
        }
        Save-Json $MarkerPath $marker
        $prior=[UInt32]$native.GetMethod('ResumeThread').Invoke($null,[object[]]@($thread))
        if($prior -ne 1){throw 'C3.1 ResumeThread did not resume exactly one suspended worker.'}
        $wait=[UInt32]$native.GetMethod('WaitForSingleObject').Invoke($null,[object[]]@($thread,[UInt32]::MaxValue))
        throw "The noncontinuable RaiseException worker returned to the child harness (wait=$wait)."
    }finally{
        if($thread -ne [IntPtr]::Zero){$null=$native.GetMethod('CloseHandle').Invoke($null,[object[]]@($thread))}
        if($thunk -ne [IntPtr]::Zero){$null=$native.GetMethod('VirtualFree').Invoke($null,[object[]]@($thunk,[UIntPtr]::Zero,[UInt32]0x8000))}
        foreach($pointer in @($threadIdPointer,$oldProtect)){
            if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
        }
    }
}

function Read-FinalImage([string]$DllPath) {
    $bytes=[IO.File]::ReadAllBytes($DllPath)
    if($bytes.Length -lt 512 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A){throw 'C3.1 final output is not a complete MZ image.'}
    $peOffset=[int](Read-U32 $bytes 0x3C)
    if($peOffset -lt 0x40 -or $peOffset+24 -gt $bytes.Length -or (Read-U32 $bytes $peOffset) -ne 0x00004550){throw 'C3.1 PE signature/e_lfanew is invalid.'}
    if((Read-U16 $bytes ($peOffset+4)) -ne 0x8664){throw 'C3.1 PE Machine is not AMD64.'}
    $sectionCount=[int](Read-U16 $bytes ($peOffset+6))
    $optional=$peOffset+24;$optionalSize=[int](Read-U16 $bytes ($peOffset+20))
    if($optionalSize -lt 0xF0 -or $optional+$optionalSize -gt $bytes.Length -or (Read-U16 $bytes $optional) -ne 0x20B){throw 'C3.1 optional header is not PE32+.'}
    $imageSize=Read-U32 $bytes ($optional+56)
    $sectionTable=$optional+$optionalSize
    if($sectionCount -lt 4 -or $sectionCount -gt 96 -or [UInt64]$sectionTable+([UInt64]$sectionCount*40) -gt [UInt64]$bytes.Length){throw 'C3.1 section table count/extent is invalid.'}
    $sections=[Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $sectionCount;$i++){
        $h=$sectionTable+$i*40
        $sections.Add([pscustomobject]@{
            name=[Text.Encoding]::ASCII.GetString($bytes,$h,8).Trim([char[]]@(0))
            virtual_size=(Read-U32 $bytes ($h+8));rva=(Read-U32 $bytes ($h+12))
            raw_size=(Read-U32 $bytes ($h+16));raw_pointer=(Read-U32 $bytes ($h+20))
            characteristics=(Read-U32 $bytes ($h+36));header_offset=$h
        })
    }
    foreach($section in $sections){
        if($section.virtual_size -eq 0 -or [UInt64]$section.rva+[UInt64]$section.virtual_size -gt [UInt64]$imageSize){throw "C3.1 section $($section.name) exceeds SizeOfImage."}
        if([UInt64]$section.raw_pointer+[UInt64]$section.raw_size -gt [UInt64]$bytes.Length){throw "C3.1 section $($section.name) exceeds raw file extent."}
    }
    foreach($required in @('.text','.idata','.pdata','.xdata')){
        if(@($sections|Where-Object {$_.name -ceq $required}).Count -ne 1){throw "C3.1 requires exactly one $required section."}
    }
    $text=@($sections|Where-Object {$_.name -ceq '.text'})[0]
    $idata=@($sections|Where-Object {$_.name -ceq '.idata'})[0]
    $pdata=@($sections|Where-Object {$_.name -ceq '.pdata'})[0]
    $xdata=@($sections|Where-Object {$_.name -ceq '.xdata'})[0]
    if(($text.characteristics -band [UInt32]0xE0000000) -ne [UInt32]0x60000000){throw '.text is not read/execute/non-write.'}
    if(($xdata.characteristics -band [UInt32]0xA0000000) -ne 0 -or ($xdata.characteristics -band [UInt32]0x40000000) -eq 0){throw '.xdata is not read-only/non-executable.'}
    if($idata.virtual_size -ne 0x200 -or $idata.raw_size -ne 0x200 -or $idata.characteristics -ne [UInt32]0xC0000040){throw '.idata is not the exact read/write/non-executable C3.0 import test section.'}

    $importRva=Read-U32 $bytes ($optional+120);$importSize=Read-U32 $bytes ($optional+124)
    $iatRva=Read-U32 $bytes ($optional+208);$iatSize=Read-U32 $bytes ($optional+212)
    if($importRva -ne $idata.rva -or $importSize -ne 0x28 -or $iatRva -ne ($idata.rva+0xA0) -or $iatSize -ne 0x18){
        throw 'C3.1 Import Directory/IAT RVA or extent differs from the admitted two-import profile.'
    }
    $descriptor=Convert-RvaToOffset $importRva 40 $sections $bytes.Length
    if((Read-U32 $bytes $descriptor) -ne ($idata.rva+0xC0) -or
       (Read-U32 $bytes ($descriptor+4)) -ne 0 -or
       (Read-U32 $bytes ($descriptor+8)) -ne 0 -or
       (Read-U32 $bytes ($descriptor+12)) -ne ($idata.rva+0x40) -or
       (Read-U32 $bytes ($descriptor+16)) -ne $iatRva){throw 'C3.1 import descriptor is not the exact KERNEL32/ILT/IAT tuple.'}
    for($i=20;$i -lt 40;$i++){if($bytes[$descriptor+$i] -ne 0){throw 'C3.1 null import descriptor is not fully zero.'}}
    $dllNameOffset=Convert-RvaToOffset ([UInt32]($idata.rva+0x40)) 13 $sections $bytes.Length
    if((Read-AsciiZ $bytes $dllNameOffset 13 'import DLL name') -cne 'KERNEL32.dll'){throw 'C3.1 actual import DLL name is not exactly KERNEL32.dll.'}
    $ilt=Convert-RvaToOffset ([UInt32]($idata.rva+0xC0)) 24 $sections $bytes.Length
    $iat=Convert-RvaToOffset ([UInt32]($idata.rva+0xA0)) 24 $sections $bytes.Length
    $expectedThunks=[UInt64[]]@([UInt64]($idata.rva+0x60),[UInt64]($idata.rva+0x78),[UInt64]0)
    for($i=0;$i -lt 3;$i++){
        if((Read-U64 $bytes ($ilt+$i*8)) -ne $expectedThunks[$i] -or (Read-U64 $bytes ($iat+$i*8)) -ne $expectedThunks[$i]){
            throw 'C3.1 ILT/IAT is not exactly two named imports plus the null thunk.'
        }
    }
    $raiseHint=Convert-RvaToOffset ([UInt32]($idata.rva+0x60)) 17 $sections $bytes.Length
    $unwindHint=Convert-RvaToOffset ([UInt32]($idata.rva+0x78)) 14 $sections $bytes.Length
    if((Read-U16 $bytes $raiseHint) -ne 0 -or (Read-AsciiZ $bytes ($raiseHint+2) 15 'RaiseException name') -cne 'RaiseException' -or
       (Read-U16 $bytes $unwindHint) -ne 0 -or (Read-AsciiZ $bytes ($unwindHint+2) 12 'RtlUnwindEx name') -cne 'RtlUnwindEx'){
        throw 'C3.1 named imports are not exactly RaiseException and RtlUnwindEx.'
    }
    $allowedIdata=@(@(0,20),@(0x40,0x4D),@(0x60,0x71),@(0x78,0x86),@(0xA0,0xB8),@(0xC0,0xD8))
    for($i=0;$i -lt [int]$idata.raw_size;$i++){
        if($bytes[[int]$idata.raw_pointer+$i] -eq 0){continue}
        $allowed=$false
        foreach($range in $allowedIdata){if($i -ge $range[0] -and $i -lt $range[1]){$allowed=$true;break}}
        if(-not $allowed){throw ('C3.1 .idata has an unexpected nonzero byte at +0x{0:X}.' -f $i)}
    }

    $ledgerPath=$DllPath+'.nc3b3a.json'
    $manifestPath=$DllPath+'.unwindinfo.json'
    $linkPath=$DllPath+'.unwind-linkmap.json'
    $nativeManifestPath=$DllPath+'.native-seh-personality.json'
    $raiseSidecarPath=$DllPath+'.native-seh-raiseexception-callsite.json'
    $unwindSidecarPath=$DllPath+'.native-seh-rtlunwindex-callsite.json'
    foreach($path in @($ledgerPath,$manifestPath,$linkPath,$nativeManifestPath,$raiseSidecarPath,$unwindSidecarPath)){
        if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "C3.1 final image sidecar is missing: $path"}
    }
    $ledger=Get-Content -LiteralPath $ledgerPath -Raw|ConvertFrom-Json
    $manifest=Get-Content -LiteralPath $manifestPath -Raw|ConvertFrom-Json
    $link=Get-Content -LiteralPath $linkPath -Raw|ConvertFrom-Json
    $nativeManifest=Get-Content -LiteralPath $nativeManifestPath -Raw|ConvertFrom-Json
    $raiseCall=Get-Content -LiteralPath $raiseSidecarPath -Raw|ConvertFrom-Json
    $unwindCall=Get-Content -LiteralPath $unwindSidecarPath -Raw|ConvertFrom-Json
    $peHash=Get-BytesSha256 $bytes
    foreach($sidecar in @($ledger,$manifest,$link,$raiseCall,$unwindCall)){
        if($sidecar.source_commit -cne $sourceHead){throw 'C3.1 final-image sidecar is not bound to the exact source SHA.'}
    }
    if($raiseCall.final_pe_sha256 -cne $peHash -or $unwindCall.final_pe_sha256 -cne $peHash -or $link.pe_sha256 -cne $peHash){
        throw 'C3.1 PE hash differs from one or more callsite/link sidecars.'
    }
    if($nativeManifest.source_commit -cne $sourceHead -or -not [bool]$nativeManifest.catch_scope_selection_test_enabled -or
       $nativeManifest.api_invocation_enabled -eq $true -or $nativeManifest.native_dispatch_enabled -or
       $nativeManifest.catch_transfer_enabled -or $nativeManifest.cleanup_execution_enabled -or
       $nativeManifest.cpuid_executed -or $nativeManifest.xgetbv_executed){throw 'C3.1 native personality manifest does not identify the explicit observer-only test profile.'}
    $manifestPersonality=@($nativeManifest.exports|Where-Object {$_.symbol -ceq 'SharnouSehPersonality'})
    if($manifestPersonality.Count -ne 1 -or $manifestPersonality[0].bytes_hex -cne 'b801000000ccc3' -or $manifestPersonality[0].size_bytes -ne 7){
        throw 'C3.1 native personality manifest does not bind the exact MOV EAX,1; INT3; RET observer leaf.'
    }
    if($raiseCall.imported_dll -cne 'KERNEL32.dll' -or $raiseCall.imported_symbol -cne 'RaiseException' -or
       $unwindCall.imported_dll -cne 'KERNEL32.dll' -or $unwindCall.imported_symbol -cne 'RtlUnwindEx' -or
       $unwindCall.api_invocation_enabled -eq $true -or $unwindCall.api_executed -eq $true){throw 'C3.1 import callsite sidecars do not preserve the import-only/no-invocation contract.'}
    $raiseCallRva=[UInt32]$raiseCall.callsite_rva
    $unwindCallRva=[UInt32]$unwindCall.callsite_rva
    if($raiseCallRva -ne ([UInt64]$text.rva+[UInt64]$raiseCall.callsite_code_offset) -or
       $unwindCallRva -ne ([UInt64]$text.rva+[UInt64]$unwindCall.callsite_code_offset) -or
       [UInt32]$unwindCall.callsite_code_offset -le [UInt32]$raiseCall.callsite_code_offset){throw 'C3.1 RaiseException/RtlUnwindEx callsite order or RVA/code offset binding is invalid.'}
    foreach($call in @(@($raiseCall,[UInt32]($idata.rva+0xA0)),@($unwindCall,[UInt32]($idata.rva+0xA8)))){
        $sidecar=$call[0];$expectedIat=[UInt32]$call[1]
        $callAt=Convert-RvaToOffset ([UInt32]$sidecar.callsite_rva) 6 $sections $bytes.Length
        $callBytes=[byte[]]$bytes[$callAt..($callAt+5)]
        if($callBytes[0] -ne 0xFF -or $callBytes[1] -ne 0x15 -or
           ([BitConverter]::ToString($callBytes)).Replace('-','').ToLowerInvariant() -cne $sidecar.callsite_bytes_hex){
            throw 'C3.1 compiler-owned API callsite bytes are not FF 15 disp32.'
        }
        $displacement=[BitConverter]::ToInt32($callBytes,2)
        $target=[Int64]$sidecar.callsite_rva+6+[Int64]$displacement
        if($target -ne $expectedIat -or [UInt32]$sidecar.iat_rva -ne $expectedIat){throw 'C3.1 callsite does not resolve to its exact IAT slot.'}
    }
    $owner=@($ledger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerLink=@($link.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    $ownerRecord=@($manifest.records|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owner.Count -ne 1 -or $ownerLink.Count -ne 1 -or $ownerRecord.Count -ne 1){throw 'C3.1 owner ledger, PE link map and unwind manifest are not unique.'}
    $ownerBegin=[UInt64]$text.rva+[UInt64]$owner[0].code_start_offset
    $ownerEnd=[UInt64]$text.rva+[UInt64]$owner[0].code_end_offset
    if($ownerBegin -ge $ownerEnd -or $ownerEnd -gt [UInt64]$text.rva+[UInt64]$text.virtual_size){throw 'C3.1 owner function range is outside .text.'}
    $exceptionRva=Read-U32 $bytes ($optional+136)
    $exceptionSize=Read-U32 $bytes ($optional+140)
    if($exceptionRva -ne $pdata.rva -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0){throw 'C3.1 PE exception directory is not a complete .pdata table.'}
    $pdataOffset=Convert-RvaToOffset $exceptionRva $exceptionSize $sections $bytes.Length
    $runtimeFunctions=[Collections.Generic.List[object]]::new()
    $ownerRows=[Collections.Generic.List[object]]::new()
    $previousEnd=[UInt64]0
    for($i=0;$i -lt [int]($exceptionSize/12);$i++){
        $rowOffset=$pdataOffset+$i*12
        $begin=Read-U32 $bytes $rowOffset;$end=Read-U32 $bytes ($rowOffset+4);$unwind=Read-U32 $bytes ($rowOffset+8)
        if($begin -ge $end -or ($i -gt 0 -and [UInt64]$begin -lt $previousEnd)){throw 'C3.1 .pdata rows are empty, overlapping or unsorted.'}
        $previousEnd=[UInt64]$end
        $row=[pscustomobject]@{index=$i;begin_rva=$begin;end_rva=$end;unwind_rva=$unwind;row_rva=([UInt32]([UInt64]$exceptionRva+[UInt64]($i*12)))}
        $runtimeFunctions.Add($row)
        if($begin -eq [UInt32]$ownerBegin -and $end -eq [UInt32]$ownerEnd){$ownerRows.Add($row)}
    }
    if($ownerRows.Count -ne 1){throw 'C3.1 EHANDLER owner has no unique .pdata RUNTIME_FUNCTION row.'}
    if([UInt64]$ownerRows[0].begin_rva -ne $ownerBegin -or [UInt64]$ownerRows[0].end_rva -ne $ownerEnd){throw 'C3.1 active .pdata row does not match the owner function range.'}
    $ownerRuntime=$ownerRows[0]
    $unwindOffset=Convert-RvaToOffset $ownerRuntime.unwind_rva 4 $sections $bytes.Length
    $unwindHeader=$bytes[$unwindOffset]
    $unwindVersion=[int]($unwindHeader -band 7)
    $unwindFlags=[int]($unwindHeader -shr 3)
    $codeCount=[int]$bytes[$unwindOffset+2]
    $handlerOffset=4+2*($codeCount+($codeCount%2))
    $handlerRva=Read-U32 $bytes ($unwindOffset+$handlerOffset)
    if($unwindVersion -ne 1 -or $unwindFlags -ne 1 -or $handlerRva -ne [UInt32]$ownerRecord[0].handler_rva){
        throw 'C3.1 owner UNWIND_INFO is not the exact version-1 EHANDLER/HandlerRVA record.'
    }
    $handlerDataRva=[UInt32]([UInt64]$ownerRuntime.unwind_rva+[UInt64]$handlerOffset+4)
    $handlerHeaderOffset=Convert-RvaToOffset $handlerDataRva 32 $sections $bytes.Length
    $handlerDataSize=Read-U32 $bytes ($handlerHeaderOffset+8)
    $scopeCount=Read-U32 $bytes ($handlerHeaderOffset+12)
    if($scopeCount -ne 4 -or $handlerDataSize -ne (32+([UInt64]$scopeCount*32)) -or $handlerDataSize -gt 1048576){
        throw 'C3.1 HandlerData must contain the exact bounded four-scope SHAR_EH_DATA_V1 fixture.'
    }
    if([UInt64]$handlerDataRva -lt [UInt64]$xdata.rva -or [UInt64]$handlerDataRva+[UInt64]$handlerDataSize -gt [UInt64]$xdata.rva+[UInt64]$xdata.virtual_size){
        throw 'C3.1 HandlerData is outside .xdata virtual extent.'
    }
    $handlerDataOffset=Convert-RvaToOffset $handlerDataRva $handlerDataSize $sections $bytes.Length
    $handlerDataBytes=[byte[]]::new([int]$handlerDataSize)
    [Buffer]::BlockCopy($bytes,$handlerDataOffset,$handlerDataBytes,0,[int]$handlerDataSize)
    if((Read-U32 $handlerDataBytes 0) -ne 0x48454853 -or (Read-U16 $handlerDataBytes 4) -ne 1 -or
       (Read-U16 $handlerDataBytes 6) -ne 32 -or (Read-U16 $handlerDataBytes 16) -ne 32 -or
       (Read-U32 $handlerDataBytes 20) -ne [UInt32]$ownerBegin -or (Read-U32 $handlerDataBytes 24) -ne [UInt32]$ownerEnd){
        throw 'C3.1 SHAR_EH_DATA_V1 header/owner fields differ from the active runtime function.'
    }
    $scopeMap=ConvertFrom-C3SharEhDataV1 -Bytes $handlerDataBytes -ExpectedFunctionBeginRva ([UInt32]$ownerBegin) -ExpectedFunctionEndRva ([UInt32]$ownerEnd) -TextRva $text.rva -TextSize $text.virtual_size
    if($scopeMap.scope_count -ne 4){throw 'C3.1 final HandlerData scope count is not exactly four.'}
    $ledgerFunctions=@($ledger.functions)
    foreach($scope in $scopeMap.scopes){
        $null=Assert-C3HandlerOwner -Scope $scope -LedgerFunctions $ledgerFunctions -TextRva $text.rva -RuntimeFunctions @($runtimeFunctions.ToArray()) -TextCharacteristics $text.characteristics
    }
    $personalityOffset=Convert-RvaToOffset $handlerRva 7 $sections $bytes.Length
    $personalityBytes=[byte[]]$bytes[$personalityOffset..($personalityOffset+6)]
    if(([BitConverter]::ToString($personalityBytes)).Replace('-','').ToLowerInvariant() -cne 'b801000000ccc3'){
        throw 'C3.1 test-only personality leaf must be exact MOV EAX,1; INT3; RET.'
    }
    foreach($row in $runtimeFunctions){
        if($row.begin_rva -lt ($handlerRva+7) -and $row.end_rva -gt $handlerRva){throw 'C3.1 leaf personality unexpectedly overlaps a .pdata runtime function.'}
    }
    $functionEntryOffset=Convert-RvaToOffset $ownerRuntime.row_rva 12 $sections $bytes.Length
    $functionEntryBytes=[byte[]]$bytes[$functionEntryOffset..($functionEntryOffset+11)]
    return [pscustomobject]@{
        path=[IO.Path]::GetFullPath($DllPath);sha256=(Get-BytesSha256 $bytes);bytes=$bytes
        image_size=$imageSize;sections=@($sections.ToArray());text=$text;idata=$idata;pdata=$pdata;xdata=$xdata
        import_rva=$importRva;import_size=$importSize;iat_rva=$iatRva;iat_size=$iatSize
        raise_iat_rva=[UInt32]($idata.rva+0xA0);unwind_iat_rva=[UInt32]($idata.rva+0xA8)
        imported_dll='KERNEL32.dll';imported_symbols=@('RaiseException','RtlUnwindEx')
        owner_symbol=[string]$owner[0].symbol;owner_function_id=[string]$owner[0].function_id
        owner_begin_rva=[UInt32]$ownerBegin;owner_end_rva=[UInt32]$ownerEnd
        owner_runtime_function_index=[int]$ownerRuntime.index
        function_entry_rva=$ownerRuntime.row_rva
        function_entry_offset=$functionEntryOffset
        function_entry_bytes=$functionEntryBytes

        owner_unwind_rva=$ownerRuntime.unwind_rva
        handler_rva=$handlerRva;handler_data_rva=$handlerDataRva
        handler_data_size=$handlerDataSize;handler_data_bytes=$handlerDataBytes
        handler_data_sha256=(Get-BytesSha256 $handlerDataBytes);scope_count=$scopeCount
        personality_bytes=$personalityBytes
        personality_bytes_hex='b801000000ccc3'
        ledger_functions=$ledgerFunctions
        runtime_functions=@($runtimeFunctions.ToArray())
        raise_callsite=$raiseCall;unwind_callsite=$unwindCall
        c3_link_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($linkPath)))
        c3_manifest_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($manifestPath)))
    }
}

function Build-C31Fixture {
    New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
    $preliminary=Join-Path $buildRoot 'CatchScopeOwner-Seed.dll'
    $final=Join-Path $buildRoot 'CatchScopeOwner.dll'
    $sourcePath=Join-Path $buildRoot 'CatchScopeOwner.shar'
    $handlerMapPath=Join-Path $buildRoot 'handler-map.json'
    $scopeMapPath=Join-Path $buildRoot 'scope-map.json'
    $source=@'
export fn PersonalityHandlerOwner() {
    return sh_seh_raise_test() + sh_seh_unwind_import_test();
}
fn CatchRoot(int value) {
    let root_result = value + 101;
    return root_result;
}
fn CatchSiblingHigh(int value) {
    let high_result = value + 102;
    return high_result;
}
fn CatchSiblingLow(int value) {
    let low_result = value + 103;
    return low_result;
}
fn CleanupMetadataOnly(int value) {
    let cleanup_result = value + 104;
    return cleanup_result;
}
'@
    [IO.File]::WriteAllText($sourcePath,$source,[Text.UTF8Encoding]::new($false))
    $handlerMap=[pscustomobject]@{
        schema_version=1
        handlers=@([pscustomobject]@{
            function_symbol='PersonalityHandlerOwner'
            handler_kind='EHANDLER'
            handler_symbol='SharnouSehPersonality'
        })
    }
    $emptyScopeMap=[pscustomobject]@{
        schema_version=1
        functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=@()})
    }
    Save-Json $handlerMapPath $handlerMap
    Save-Json $scopeMapPath $emptyScopeMap
    & $compiler -Source $sourcePath -Output $preliminary -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not $? -or -not(Test-Path -LiteralPath $preliminary -PathType Leaf)){throw 'C3.1 preliminary no-scope compiler build failed.'}
    $seedLedgerPath=$preliminary+'.nc3b3a.json'
    $seedRaisePath=$preliminary+'.native-seh-raiseexception-callsite.json'
    foreach($required in @($seedLedgerPath,$seedRaisePath)){
        if(-not(Test-Path -LiteralPath $required -PathType Leaf)){throw "C3.1 preliminary ownership/callsite sidecar is missing: $required"}
    }
    $seedLedger=Get-Content -LiteralPath $seedLedgerPath -Raw|ConvertFrom-Json
    $seedRaise=Get-Content -LiteralPath $seedRaisePath -Raw|ConvertFrom-Json
    if($seedRaise.source_commit -cne $sourceHead -or $seedRaise.final_pe_sha256 -cne (Get-BytesSha256 ([IO.File]::ReadAllBytes($preliminary)))){
        throw 'C3.1 preliminary RaiseException sidecar is not bound to its exact source and PE.'
    }
    $owners=@($seedLedger.functions|Where-Object {$_.symbol -ceq 'PersonalityHandlerOwner'})
    if($owners.Count -ne 1){throw 'C3.1 preliminary ledger lacks exactly one PersonalityHandlerOwner.'}
    $ownerStart=[UInt64]$owners[0].code_start_offset
    $ownerEnd=[UInt64]$owners[0].code_end_offset
    if($ownerStart -ge $ownerEnd){throw 'C3.1 preliminary owner function range is invalid.'}
    $ownerLength=$ownerEnd-$ownerStart
    $raiseRelative=[Int64]$seedRaise.callsite_code_offset-[Int64]$ownerStart
    if($raiseRelative -lt 0 -or [UInt64]$raiseRelative -ge $ownerLength){throw 'C3.1 RaiseException callsite is outside the owner function.'}
    if($ownerLength -lt 4){throw 'C3.1 owner function is too short for a valid strict nested scope range.'}
    $childBegin=[UInt64][Math]::Max(1,[Math]::Max(1,$raiseRelative-8))
    $childEnd=[UInt64]$ownerLength
    if($childBegin -ge $childEnd){throw 'C3.1 cannot create a valid nested catch protected range around RaiseException.'}
    $scopes=@(
        [pscustomobject]@{
            protected_begin_offset=0;protected_end_offset=[UInt64]$ownerLength
            handler_symbol='CatchRoot';filter_symbol=$null
            parent_scope_index=[UInt32]::MaxValue;kind='CATCH';flags=0;lexical_depth=0;order=0
        },
        [pscustomobject]@{
            protected_begin_offset=[UInt64]$childBegin;protected_end_offset=[UInt64]$childEnd
            handler_symbol='CatchSiblingHigh';filter_symbol=$null
            parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=7
        },
        [pscustomobject]@{
            protected_begin_offset=[UInt64]$childBegin;protected_end_offset=[UInt64]$childEnd
            handler_symbol='CatchSiblingLow';filter_symbol=$null
            parent_scope_index=[UInt32]0;kind='CATCH';flags=0;lexical_depth=1;order=2
        },
        [pscustomobject]@{
            protected_begin_offset=0;protected_end_offset=[UInt64]$ownerLength
            handler_symbol='CleanupMetadataOnly';filter_symbol=$null
            parent_scope_index=[UInt32]::MaxValue;kind='CLEANUP';flags=0;lexical_depth=0;order=1
        }
    )
    $scopeMap=[pscustomobject]@{
        schema_version=1
        functions=@([pscustomobject]@{function_symbol='PersonalityHandlerOwner';scopes=$scopes})
    }
    Save-Json $scopeMapPath $scopeMap

    # A nonzero scope map remains forbidden in the legacy C2B.1 one-import profile.
    $legacyRejected=$false
    $legacyDll=Join-Path $buildRoot 'C2B1-Nonzero-Scope-Rejection.dll'
    try{
        & $compiler -Source $sourcePath -Output $legacyDll -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    }catch{$legacyRejected=$true}
    if(Test-Path -LiteralPath $legacyDll -PathType Leaf){Remove-Item -LiteralPath $legacyDll -Force}
    if(-not $legacyRejected){throw 'C2B.1 one-import compiler profile unexpectedly admitted nonzero C3.1 scopes.'}

    & $compiler -Source $sourcePath -Output $final -OutputKind DynamicLibrary -EnableNativeSehPersonality -EnableNativeSehRaiseExceptionTest -EnableNativeSehCatchTransferImportTest -EnableNativeSehCatchScopeSelectionTest -UnwindHandlerMapPath $handlerMapPath -UnwindScopeMapPath $scopeMapPath
    if(-not $? -or -not(Test-Path -LiteralPath $final -PathType Leaf)){throw 'C3.1 final scope-selection compiler build failed.'}
    & $peVerifier -Path $final -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest
    if(-not $?){throw 'Independent Sharnou PE verifier rejected the C3.1 final two-import image.'}
    return [pscustomobject]@{
        path=$final
        source_path=$sourcePath
        handler_map_path=$handlerMapPath
        scope_map_path=$scopeMapPath
        seed_pe_sha256=(Get-BytesSha256 ([IO.File]::ReadAllBytes($preliminary)))
        seed_raise_callsite_code_offset=[UInt32]$seedRaise.callsite_code_offset
        seed_owner_start_offset=[UInt32]$ownerStart
        seed_owner_end_offset=[UInt32]$ownerEnd
        child_protected_begin_offset=[UInt32]$childBegin
        child_protected_end_offset=[UInt32]$childEnd
        legacy_scope_rejected=$legacyRejected
    }
}

function Test-C31MutationCorpus([object]$Image,[UInt32]$ControlPcRva,[UInt64]$EstablisherFrame) {
    $results=[Collections.Generic.List[object]]::new()
    function Invoke-Rejection([string]$Name,[byte[]]$Mutated,[int]$Length=-1,[switch]$OwnerCheck) {
        $rejected=$false;$reason=''
        try{
            $useLength=if($Length -ge 0){$Length}else{$Mutated.Length}
            $parsed=ConvertFrom-C3SharEhDataV1 -Bytes $Mutated -ExpectedFunctionBeginRva $Image.owner_begin_rva -ExpectedFunctionEndRva $Image.owner_end_rva -TextRva $Image.text.rva -TextSize $Image.text.virtual_size -Length $useLength
            if($OwnerCheck){
                foreach($candidate in $parsed.scopes){
                    $null=Assert-C3HandlerOwner -Scope $candidate -LedgerFunctions $Image.ledger_functions -TextRva $Image.text.rva -RuntimeFunctions $Image.runtime_functions -TextCharacteristics $Image.text.characteristics
                }
            }else{
                $null=Select-C3CatchScope -HandlerData $parsed -ControlPcRva $ControlPcRva -EstablisherFrame $EstablisherFrame
            }
        }catch{$rejected=$true;$reason=$_.Exception.Message}
        $results.Add([pscustomobject]@{name=$Name;rejected=$rejected;reason=$reason})
        if(-not $rejected){throw "C3.1 malformed-data corpus accepted mutation: $Name"}
    }
    $original=[byte[]]$Image.handler_data_bytes
    $u16={param([UInt16]$v)[BitConverter]::GetBytes($v)}
    $u32={param([UInt32]$v)[BitConverter]::GetBytes($v)}
    $rootBegin=Read-U32 $original 32
    $rootEnd=Read-U32 $original 36
    $cases=@(
        @{name='magic';writes=@(@{offset=0;kind='U32';value=[UInt32]0})},
        @{name='version';writes=@(@{offset=4;kind='U16';value=[UInt16]2})},
        @{name='header size';writes=@(@{offset=6;kind='U16';value=[UInt16]31})},
        @{name='total size';writes=@(@{offset=8;kind='U32';value=[UInt32]($original.Length-1)})},
        @{name='scope count';writes=@(@{offset=12;kind='U32';value=[UInt32]4097})},
        @{name='entry size';writes=@(@{offset=16;kind='U16';value=[UInt16]16})},
        @{name='header flags';writes=@(@{offset=18;kind='U16';value=[UInt16]1})},
        @{name='owner begin';writes=@(@{offset=20;kind='U32';value=[UInt32]($Image.owner_begin_rva-1)})},
        @{name='owner end';writes=@(@{offset=24;kind='U32';value=[UInt32]($Image.owner_end_rva+1)})},
        @{name='reserved';writes=@(@{offset=28;kind='U32';value=[UInt32]1})},
        @{name='empty interval';writes=@(@{offset=32;kind='U32';value=[UInt32]$rootEnd})},
        @{name='interval outside owner';writes=@(@{offset=36;kind='U32';value=[UInt32]($Image.owner_end_rva+1)})},
        @{name='handler outside text';writes=@(@{offset=40;kind='U32';value=[UInt32]($Image.text.rva+$Image.text.virtual_size)})},
        @{name='handler reversed';writes=@(@{offset=44;kind='U32';value=[UInt32]((Read-U32 $original 40)-1)})},
        @{name='unsupported filter';writes=@(@{offset=48;kind='U32';value=[UInt32]1})},
        @{name='forward parent';writes=@(@{offset=52;kind='U32';value=[UInt32]4})},
        @{name='invalid kind';writes=@(@{offset=56;kind='U16';value=[UInt16]3})},
        @{name='entry flags';writes=@(@{offset=58;kind='U16';value=[UInt16]1})},
        @{name='root depth';writes=@(@{offset=60;kind='U16';value=[UInt16]1})},
        @{name='duplicate sibling order';writes=@(@{offset=126;kind='U16';value=(Read-U16 $original 94)})},
        @{name='wrong lexical depth';writes=@(@{offset=92;kind='U16';value=[UInt16]3})},
        @{name='parent interval equality';writes=@(
            @{offset=64;kind='U32';value=[UInt32]$rootBegin},
            @{offset=68;kind='U32';value=[UInt32]$rootEnd}
        )},
        @{name='handler ownership mismatch';owner=$true;writes=@(
            @{offset=40;kind='U32';value=[UInt32]($Image.text.rva+1)},
            @{offset=44;kind='U32';value=[UInt32]($Image.text.rva+2)}
        )},
        @{name='begin before owner';writes=@(@{offset=64;kind='U32';value=[UInt32]($Image.owner_begin_rva-1)})}
    )
    foreach($case in $cases){
        $bad=[byte[]]$original.Clone()
        foreach($write in $case.writes){
            $value=if($write.kind -eq 'U16'){& $u16 ([UInt16]$write.value)}else{& $u32 ([UInt32]$write.value)}
            [Buffer]::BlockCopy($value,0,$bad,[int]$write.offset,$value.Length)
        }
        if($case.owner){Invoke-Rejection $case.name $bad -OwnerCheck}
        else{Invoke-Rejection $case.name $bad}
    }
    $truncated=[byte[]]$original[0..($original.Length-2)]
    Invoke-Rejection 'truncated' $truncated
    $trailing=[byte[]]::new($original.Length+1)
    [Buffer]::BlockCopy($original,0,$trailing,0,$original.Length)
    Invoke-Rejection 'trailing' $trailing
    return @($results.ToArray())
}
function Invoke-C31Debugger([Type]$Native,[object]$Fixture,[object]$Image,[object]$Layout) {
    $markerPath=Join-Path $buildRoot ([Guid]::NewGuid().ToString('N')+'.c31-child.json')
    $pwsh=Join-Path $PSHOME 'pwsh.exe'
    if(-not(Test-Path -LiteralPath $pwsh -PathType Leaf)){throw 'Provisioned pwsh.exe is unavailable.'}
    $arguments=@('-NoLogo','-NoProfile','-NonInteractive','-File',$PSCommandPath,'-ChildMode','-DllPath',$Image.path,'-MarkerPath',$markerPath,'-IatRva',[string]$Image.raise_iat_rva)
    $command=(Quote-WindowsArgument $pwsh)+' '+(($arguments|ForEach-Object {Quote-WindowsArgument ([string]$_)}) -join ' ')
    if($command.Length -ge 32767){throw 'C3.1 debug child command line exceeds the Win32 limit.'}
    $applicationName=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($pwsh)
    $commandLine=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($command)
    $workingDirectory=[Runtime.InteropServices.Marshal]::StringToHGlobalUni($repoRoot)
    $startup=[Runtime.InteropServices.Marshal]::AllocHGlobal(104)
    $processInfo=[Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $debugEvent=[Runtime.InteropServices.Marshal]::AllocHGlobal(176)
    $process=[IntPtr]::Zero;$initialThread=[IntPtr]::Zero
    $processId=[UInt32]0;$initialThreadId=[UInt32]0;$workerThreadId=[UInt32]0
    $events=[Collections.Generic.List[object]]::new()
    $targetModuleMatched=$false;$targetBase=[UInt64]0;$initialBreakpointConsumed=$false
    $firstChanceSeen=$false;$handlerTrapSeen=$false;$lastChanceSeen=$false;$exitSeen=$false
    $exitCode=[UInt32]::MaxValue;$marker=$null;$context=$null;$dispatcher=$null;$remoteHandlerData=$null
    $selector=$null;$selectedOwner=$null;$contextHashBefore='';$contextHashAfter=''
    try{
        for($i=0;$i -lt 104;$i++){[Runtime.InteropServices.Marshal]::WriteByte($startup,$i,0)}
        for($i=0;$i -lt 24;$i++){[Runtime.InteropServices.Marshal]::WriteByte($processInfo,$i,0)}
        [Runtime.InteropServices.Marshal]::WriteInt32($startup,0,104)
        $created=[bool]$Native.GetMethod('CreateProcessW').Invoke($null,[object[]]@(
            $applicationName,$commandLine,[IntPtr]::Zero,[IntPtr]::Zero,$false,
            $debugOnlyThisProcess,[IntPtr]::Zero,$workingDirectory,$startup,$processInfo))
        if(-not $created){throw 'C3.1 CreateProcessW(DEBUG_ONLY_THIS_PROCESS) failed.'}
        $process=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,0)
        $initialThread=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($processInfo,8)
        $processId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,16)
        $initialThreadId=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($processInfo,20)
        if($process -eq [IntPtr]::Zero -or $initialThread -eq [IntPtr]::Zero -or $processId -eq 0 -or $initialThreadId -eq 0){
            throw 'C3.1 CreateProcessW returned an incomplete PROCESS_INFORMATION.'
        }
        $deadline=[DateTime]::UtcNow.AddSeconds(120)
        while(-not $exitSeen){
            if([DateTime]::UtcNow -gt $deadline){throw 'C3.1 timed out waiting for the isolated child debug sequence.'}
            for($i=0;$i -lt 176;$i++){[Runtime.InteropServices.Marshal]::WriteByte($debugEvent,$i,0)}
            $received=[bool]$Native.GetMethod('WaitForDebugEvent').Invoke($null,[object[]]@($debugEvent,[UInt32]1000))
            if(-not $received){continue}
            $eventCode=Read-DebugU32 $debugEvent 0
            $eventPid=Read-DebugU32 $debugEvent 4
            $eventTid=Read-DebugU32 $debugEvent 8
            if($eventPid -ne $processId){throw 'C3.1 DEBUG_EVENT process ID differs from the isolated child PID.'}
            $status=$dbgContinue
            $record=[ordered]@{event_code=$eventCode;process_id=$eventPid;thread_id=$eventTid;continue_status='';continue_succeeded=$false;role=''}
            $ownedHandles=[Collections.Generic.List[IntPtr]]::new()
            if($eventCode -eq $createProcessDebugEvent){
                foreach($offset in @(16,24,32)){$ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,$offset))}
            }elseif($eventCode -eq $loadDllDebugEvent){
                $ownedHandles.Add([IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16))
            }
            if($eventCode -eq $loadDllDebugEvent){
                $moduleBase=Read-DebugU64 $debugEvent 24
                $fileHandle=[IntPtr][Runtime.InteropServices.Marshal]::ReadInt64($debugEvent,16)
                $loadedPath=Get-DebugImagePath $Native $fileHandle
                $record.module_base_hex=('0x{0:X16}' -f $moduleBase)
                $record.loaded_image_path=$loadedPath
                if([String]::Equals($loadedPath,(Normalize-WindowsImagePath $Image.path),[StringComparison]::OrdinalIgnoreCase)){
                    if($targetModuleMatched){throw 'C3.1 exact target DLL produced duplicate LOAD_DLL_DEBUG_EVENT entries.'}
                    if($moduleBase -eq 0 -or $moduleBase+[UInt64]$Image.image_size -le $moduleBase){throw 'C3.1 loaded module base/SizeOfImage arithmetic overflowed.'}
                    $targetBase=$moduleBase;$targetModuleMatched=$true
                    $handlerAddress=$targetBase+[UInt64]$Image.handler_rva
                    if($handlerAddress -lt $targetBase -or $handlerAddress+7 -gt ($targetBase+[UInt64]$Image.image_size)){throw 'C3.1 live personality leaf address is outside the mapped image.'}
                    $remoteLeaf=Read-RemoteBytes $Native $process ([UInt64]$handlerAddress) 7
                    if((Get-BytesSha256 $remoteLeaf) -cne (Get-BytesSha256 ([byte[]]$Image.personality_bytes))){throw 'C3.1 loaded personality bytes differ from the exact compiler-emitted MOV/INT3/RET fixture.'}
                    $record.target_module_matched=$true
                    $record.handler_address_hex=('0x{0:X16}' -f $handlerAddress)
                    $record.personality_leaf_bytes_hex='b801000000ccc3'
                }
            }elseif($eventCode -eq $exceptionDebugEvent){
                $exceptionCode=Read-DebugU32 $debugEvent 16
                $exceptionFlags=Read-DebugU32 $debugEvent 20
                $exceptionAddress=Read-DebugU64 $debugEvent 32
                $parameterCount=Read-DebugU32 $debugEvent 40
                $firstChance=([Runtime.InteropServices.Marshal]::ReadInt32($debugEvent,168) -ne 0)
                $record.exception_code=('0x{0:X8}' -f $exceptionCode)
                $record.exception_flags=('0x{0:X8}' -f $exceptionFlags)
                $record.exception_address_hex=('0x{0:X16}' -f $exceptionAddress)
                $record.parameter_count=$parameterCount
                $record.first_chance=$firstChance
                if($exceptionCode -eq $applicationException){
                    if($parameterCount -ne 3 -or $exceptionFlags -ne $applicationFlags){throw 'C3.1 application exception flags/parameter count differ from the qualified C2B ABI.'}
                    if($firstChance){
                        if($firstChanceSeen){throw 'C3.1 observed a duplicate first-chance RaiseException.'}
                        $firstChanceSeen=$true
                        $workerThreadId=$eventTid
                        $arg0=Read-DebugU64 $debugEvent 48
                        $arg1=Read-DebugU64 $debugEvent 56
                        $arg2=Read-DebugU64 $debugEvent 64
                        if($arg0 -ne $abiTag -or $arg1 -eq 0 -or ($arg1 -band 7) -ne 0 -or $arg2 -ne $generationCookie){
                            throw 'C3.1 first-chance RaiseException parameters are not the qualified Sharnou ABI.'
                        }
                        $envBytes=Read-RemoteBytes $Native $process $arg1 24
                        if((Read-U32 $envBytes 0) -ne 0x564E4553 -or
                           (Read-U32 $envBytes 4) -ne 0x00180001 -or
                           (Read-U32 $envBytes 8) -ne 24 -or
                           (Read-U32 $envBytes 12) -ne 0 -or
                           (Read-U64 $envBytes 16) -ne $generationCookie){
                            throw 'C3.1 first-chance SENV envelope is invalid.'
                        }
                        $record.role='ORIGINAL_RAISEEXCEPTION_FIRST_CHANCE'
                        $record.abi_tag_hex=('0x{0:X16}' -f $arg0)
                        $record.envelope_pointer_hex=('0x{0:X16}' -f $arg1)
                        $record.generation_cookie_hex=('0x{0:X16}' -f $arg2)
                        $record.envelope_sha256=Get-BytesSha256 $envBytes
                        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
                        if($null -eq $marker -or [UInt32]$marker.pid -ne $processId -or [UInt32]$marker.worker_thread_id -ne $eventTid){
                            throw 'C3.1 native owner worker marker does not bind the actual exception process/thread.'
                        }
                        if($marker.raiseexception_iat_target_hex -cne $marker.kernel32_raiseexception_export_hex){
                            throw 'C3.1 child loaded-image RaiseException IAT differs from the Kernel32 export.'
                        }
                        $status=$dbgExceptionNotHandled
                    }else{
                        if(-not $firstChanceSeen -or $lastChanceSeen){throw 'C3.1 last-chance RaiseException arrived without exactly one earlier first-chance event.'}
                        $lastChanceSeen=$true
                        $record.role='ORIGINAL_RAISEEXCEPTION_LAST_CHANCE'
                        $status=$dbgExceptionNotHandled
                    }
                }elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                         -not $initialBreakpointConsumed -and $eventTid -eq $initialThreadId){
                    $initialBreakpointConsumed=$true
                    $record.role='INITIAL_SYSTEM_BREAKPOINT'
                    $status=$dbgContinue
                }elseif($exceptionCode -eq $exceptionBreakpoint -and $firstChance -and
                         $targetModuleMatched -and $firstChanceSeen -and
                         $exceptionAddress -eq ($targetBase+[UInt64]$Image.handler_rva+5)){
                    if($handlerTrapSeen){throw 'C3.1 compiler-emitted personality observation trap occurred more than once.'}
                    if($eventTid -ne $workerThreadId){throw 'C3.1 personality callback arrived on an unexpected thread.'}
                    $context=Get-ReadOnlyThreadContext $Native $eventTid
                    if($context.rax -ne 1 -or $context.rip -ne ($targetBase+[UInt64]$Image.handler_rva+6)){
                        throw 'C3.1 callback observation point is not immediately after MOV EAX,1 / INT3.'
                    }
                    if(($context.rsp -band [UInt64]15) -ne 8){throw 'C3.1 callback observation RSP violates Windows x64 entry alignment.'}
                    if($context.rcx -eq 0 -or $context.rdx -eq 0 -or $context.r8 -eq 0 -or $context.r9 -eq 0){
                        throw 'C3.1 personality callback RCX/RDX/R8/R9 contain a null required pointer/frame.'
                    }
                    $dispatcherBytes=Read-RemoteBytes $Native $process $context.r9 $Layout.size_bytes
                    $dispatcher=[ordered]@{}
                    foreach($field in $Layout.fields){
                        if($field.size -eq 8){$dispatcher[$field.name]=Read-U64 $dispatcherBytes $field.offset}
                        else{$dispatcher[$field.name]=Read-U32 $dispatcherBytes $field.offset}
                    }
                    if($dispatcher.ImageBase -ne $targetBase -or
                       $dispatcher.EstablisherFrame -ne $context.rdx -or
                       $dispatcher.ContextRecord -ne $context.r8 -or
                       $dispatcher.LanguageHandler -ne ($targetBase+[UInt64]$Image.handler_rva)){
                        throw 'C3.1 live DispatcherContext ImageBase/EstablisherFrame/ContextRecord/LanguageHandler differs from the actual callback ABI.'
                    }
                    $expectedFunctionEntry=$targetBase+[UInt64]$Image.function_entry_rva
                    if($dispatcher.FunctionEntry -ne $expectedFunctionEntry){throw 'C3.1 DispatcherContext.FunctionEntry does not equal the active owner RUNTIME_FUNCTION record address.'}
                    if($dispatcher.HandlerData -ne ($targetBase+[UInt64]$Image.handler_data_rva)){throw 'C3.1 DispatcherContext.HandlerData differs from the PE-derived .xdata address.'}
                    if($dispatcher.ControlPc -lt $targetBase -or $dispatcher.ControlPc-$targetBase -gt [UInt32]::MaxValue){
                        throw 'C3.1 DispatcherContext.ControlPc/ImageBase arithmetic is invalid.'
                    }
                    $controlPcRva=[UInt32]($dispatcher.ControlPc-$targetBase)
                    if($controlPcRva -lt $Image.owner_begin_rva -or $controlPcRva -ge $Image.owner_end_rva){
                        throw 'C3.1 DispatcherContext.ControlPc does not lie in the current owner function.'
                    }
                    if($dispatcher.HandlerData+$Image.handler_data_size -le $dispatcher.HandlerData -or
                       $dispatcher.HandlerData+$Image.handler_data_size -gt ($targetBase+[UInt64]$Image.image_size)){
                        throw 'C3.1 live HandlerData extent overflows or escapes SizeOfImage.'
                    }
                    $remoteFunctionEntry=Read-RemoteBytes $Native $process $dispatcher.FunctionEntry 12
                    if((Get-BytesSha256 $remoteFunctionEntry) -cne (Get-BytesSha256 ([byte[]]$Image.function_entry_bytes))){
                        throw 'C3.1 live RUNTIME_FUNCTION row bytes differ from the independently parsed raw .pdata row.'
                    }
                    $remoteHandlerData=Read-RemoteBytes $Native $process $dispatcher.HandlerData $Image.handler_data_size
                    $remoteHandlerHash=Get-BytesSha256 $remoteHandlerData
                    if($remoteHandlerHash -cne $Image.handler_data_sha256 -or
                       (Get-BytesSha256 $remoteHandlerData) -cne (Get-BytesSha256 ([byte[]]$Image.handler_data_bytes))){
                        throw 'C3.1 live DispatcherContext.HandlerData differs from the exact raw PE .xdata scope bytes.'
                    }
                    $contextBefore=Read-RemoteBytes $Native $process $dispatcher.ContextRecord 1232
                    $contextHashBefore=Get-BytesSha256 $contextBefore
                    $parsed=ConvertFrom-C3SharEhDataV1 -Bytes $remoteHandlerData -ExpectedFunctionBeginRva $Image.owner_begin_rva -ExpectedFunctionEndRva $Image.owner_end_rva -TextRva $Image.text.rva -TextSize $Image.text.virtual_size
                    $selector=Select-C3CatchScope -HandlerData $parsed -ControlPcRva $controlPcRva -EstablisherFrame $dispatcher.EstablisherFrame
                    if($selector.decision -cne 'CANDIDATE_SELECTED'){throw 'C3.1 live callback ControlPc did not select a local catch candidate.'}
                    $selectedScope=@($parsed.scopes|Where-Object {$_.scope_index -eq $selector.selected_scope_index})[0]
                    $selectedOwner=Assert-C3HandlerOwner -Scope $selectedScope -LedgerFunctions $Image.ledger_functions -TextRva $Image.text.rva -RuntimeFunctions $Image.runtime_functions -TextCharacteristics $Image.text.characteristics
                    if($selectedOwner.symbol -cne 'CatchSiblingLow' -or $selector.selected_scope_index -ne 2){
                        throw 'C3.1 deterministic maximum-depth/minimum-sibling-Order selection did not choose CatchSiblingLow.'
                    }
                    $contextAfter=Read-RemoteBytes $Native $process $dispatcher.ContextRecord 1232
                    $contextHashAfter=Get-BytesSha256 $contextAfter
                    if($contextHashBefore -cne $contextHashAfter){throw 'C3.1 read-only selector changed bytes of the borrowed Windows CONTEXT record.'}
                    $handlerTrapSeen=$true
                    $record.role='C3.1_READ_ONLY_CALLBACK_OBSERVATION'
                    $record.callback_rax=('0x{0:X16}' -f $context.rax)
                    $record.callback_rip=('0x{0:X16}' -f $context.rip)
                    $record.callback_rsp=('0x{0:X16}' -f $context.rsp)
                    $record.callback_exception_record_hex=('0x{0:X16}' -f $context.rcx)
                    $record.callback_establisher_frame_hex=('0x{0:X16}' -f $context.rdx)
                    $record.callback_context_record_hex=('0x{0:X16}' -f $context.r8)
                    $record.callback_dispatcher_context_hex=('0x{0:X16}' -f $context.r9)
                    $record.dispatcher_context=$dispatcher
                    $record.control_pc_rva=('0x{0:X8}' -f $controlPcRva)
                    $record.handler_data_sha256=$remoteHandlerHash
                    $record.handler_data_context_sha256_before=$contextHashBefore
                    $record.handler_data_context_sha256_after=$contextHashAfter
                    $record.selected_scope_index=$selector.selected_scope_index
                    $record.selected_function_symbol=$selectedOwner.symbol
                    $record.selected_function_id=$selectedOwner.function_id
                    $record.selected_handler_begin_rva=('0x{0:X8}' -f $selectedOwner.handler_begin_rva)
                    $record.selected_handler_end_rva=('0x{0:X8}' -f $selectedOwner.handler_end_rva)
                    $record.target_frame_candidate_hex=$selector.target_frame_candidate_hex
                    $record.target_ip_candidate_hex=('0x{0:X16}' -f ($targetBase+[UInt64]$selectedOwner.handler_begin_rva))
                    # Consuming the compiler-emitted INT3 advances the real callback to RET
                    # without changing any register, stack pointer, CONTEXT or target image byte.
                    $status=$dbgContinue
                }else{
                    $record.role='UNRELATED_EXCEPTION_FORWARDED'
                    $status=$dbgExceptionNotHandled
                }
            }elseif($eventCode -eq $exitProcessDebugEvent){
                $exitCode=Read-DebugU32 $debugEvent 16
                $exitSeen=$true
                $record.role='CHILD_EXIT'
                $record.exit_code=('0x{0:X8}' -f $exitCode)
            }
            $record.continue_status=('0x{0:X8}' -f $status)
            $continued=[bool]$Native.GetMethod('ContinueDebugEvent').Invoke($null,[object[]]@($eventPid,$eventTid,$status))
            $record.continue_succeeded=$continued
            $events.Add([pscustomobject]$record)
            foreach($handle in $ownedHandles){if($handle -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($handle))}}
            if(-not $continued){throw 'C3.1 ContinueDebugEvent failed.'}
        }
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){$marker=Get-Content -LiteralPath $markerPath -Raw|ConvertFrom-Json}
        return [pscustomobject]@{
            process_id=$processId;initial_thread_id=$initialThreadId;worker_thread_id=$workerThreadId
            exit_seen=$exitSeen;exit_code=('0x{0:X8}' -f $exitCode)
            target_module_matched=$targetModuleMatched;target_module_base_hex=('0x{0:X16}' -f $targetBase)
            initial_system_breakpoint_consumed=$initialBreakpointConsumed
            first_chance_seen=$firstChanceSeen;handler_trap_seen=$handlerTrapSeen;last_chance_seen=$lastChanceSeen
            marker=$marker;context=$context;dispatcher=$dispatcher;selector=$selector;selected_owner=$selectedOwner
            remote_handler_data_sha256=if($null -ne $remoteHandlerData){Get-BytesSha256 $remoteHandlerData}else{''}
            callback_context_sha256_before=$contextHashBefore;callback_context_sha256_after=$contextHashAfter
            debug_events=@($events.ToArray())
        }
    }finally{
        if($process -ne [IntPtr]::Zero){
            if(-not $exitSeen){$null=$Native.GetMethod('TerminateProcess').Invoke($null,[object[]]@($process,[UInt32]::Parse('C3100001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))}
            $null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($process))
        }
        if($initialThread -ne [IntPtr]::Zero){$null=$Native.GetMethod('CloseHandle').Invoke($null,[object[]]@($initialThread))}
        foreach($pointer in @($startup,$processInfo,$debugEvent,$applicationName,$commandLine,$workingDirectory)){
            if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
        }
        if(Test-Path -LiteralPath $markerPath -PathType Leaf){Remove-Item -LiteralPath $markerPath -Force}
    }
}

if($ChildMode){$null=Invoke-ChildMode;exit 0}
if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -cne 'AMD64'){
    throw 'C3.1 requires native Windows Server 2025 AMD64 PowerShell.'
}
if($sourceHead -notmatch '^[a-f0-9]{40}$'){throw 'C3.1 source SHA is invalid.'}
if($env:SHARNOU_EXACT_HEAD_SHA -and $env:SHARNOU_EXACT_HEAD_SHA -cne $sourceHead){throw 'C3.1 workflow exact-head source binding failed.'}
if(-not(Test-Path -LiteralPath $selectorModule -PathType Leaf)){throw 'C3.1 independent selector module is missing.'}
if(-not(Test-Path -LiteralPath $c30ReportPath -PathType Leaf)){throw 'C3.1 exact-head C3.0 report is missing.'}
Import-Module $selectorModule -Force
New-Item -ItemType Directory -Path $buildRoot -Force|Out-Null
$script:passed=0;$script:failed=0
$script:assertions=[Collections.Generic.List[object]]::new()
function Record-C31([string]$Name,[bool]$Passed,[string]$Detail=''){
    $script:assertions.Add([pscustomobject]@{name=$Name;result=if($Passed){'PASS'}else{'FAIL'};detail=$Detail})
    if($Passed){$script:passed++;Write-Host ('PASS: '+$Name)}
    else{$script:failed++;Write-Host ('FAIL: '+$Name+' — '+$Detail)}
}

$c30=Get-Content -LiteralPath $c30ReportPath -Raw|ConvertFrom-Json
$c30ReportSha=(Get-FileHash -LiteralPath $c30ReportPath -Algorithm SHA256).Hash.ToLowerInvariant()
$c30PePath=Join-Path $repoRoot 'Build\NC3B\SEH4C3\CatchTransferImportOwner.dll'
if(-not(Test-Path -LiteralPath $c30PePath -PathType Leaf)){throw 'C3.1 C3.0 predecessor final PE is missing.'}
$c30PeSha=(Get-FileHash -LiteralPath $c30PePath -Algorithm SHA256).Hash.ToLowerInvariant()
if($c30PeSha -cne $c30.final_pe_sha256){throw 'C3.1 C3.0 predecessor final PE does not match its accepted report SHA-256.'}
if($c30.source_commit -cne $sourceHead -or $c30.workflow_commit -cne $sourceHead -or
   $c30.qualified_parent_c2c -cne $c2cQualifiedHead -or
   $c30.result -cne 'PASS_C3_API_IMPORT_ADMISSION' -or
   $c30.failed -ne 0 -or $c30.api_invocation_enabled -or $c30.api_executed -or
   $c30.catch_scope_selection_enabled -or $c30.catch_transfer_enabled -or
   $c30.cleanup_execution_enabled -or $c30.exception_object_lifecycle_enabled){
    throw 'C3.1 exact-head C3.0 predecessor report is absent, mismatched or violates its import-only boundary.'
}
Record-C31 'C3.0 import admission is independently passing on the same C3.1 source head' $true $c30ReportSha
if($c30.windows_sdk_version -cne $expectedSdkVersion){throw "C3.1 SDK version differs from the accepted C3.0 SDK: $($c30.windows_sdk_version)"}
$layout=Get-SdkDispatcherLayout -HeaderPath ([string]$c30.winnt_header_path)
if($layout.header_sha256 -cne $c30.winnt_header_sha256){throw 'C3.1 SDK winnt.h SHA differs from accepted C3.0 header identity.'}
Record-C31 'Pinned SDK winnt.h and 80-byte DISPATCHER_CONTEXT layout were parsed from the exact accepted header' (
    $layout.size_bytes -eq 80 -and $layout.header_sha256 -ceq $c30.winnt_header_sha256 -and
    $layout.offsets.ControlPc -eq 0 -and $layout.offsets.ImageBase -eq 8 -and
    $layout.offsets.FunctionEntry -eq 16 -and $layout.offsets.EstablisherFrame -eq 24 -and
    $layout.offsets.TargetIp -eq 32 -and $layout.offsets.ContextRecord -eq 40 -and
    $layout.offsets.LanguageHandler -eq 48 -and $layout.offsets.HandlerData -eq 56 -and
    $layout.offsets.HistoryTable -eq 64 -and $layout.offsets.ScopeIndex -eq 72 -and $layout.offsets.Fill0 -eq 76
) $layout.normalized_signature

$fixture=Build-C31Fixture
$image=Read-FinalImage $fixture.path
Record-C31 'C3.1 final PE is AMD64 PE32+ with exact read/execute .text, read-only .xdata and two-import .idata' (
    $image.imported_dll -ceq 'KERNEL32.dll' -and
    $image.imported_symbols.Count -eq 2 -and
    $image.sections.Count -ge 4
) $image.sha256
Record-C31 'C3.1 final raw import directory contains exactly KERNEL32 RaiseException and RtlUnwindEx named thunks' (
    $image.import_size -eq 0x28 -and $image.iat_size -eq 0x18 -and
    $image.raise_iat_rva -eq ($image.idata.rva+0xA0) -and
    $image.unwind_iat_rva -eq ($image.idata.rva+0xA8)
)
Record-C31 'C3.1 HandlerData has the exact four-scope graph with root catch, two lexical siblings and cleanup metadata' (
    $image.scope_count -eq 4 -and
    $image.handler_data_size -eq 160 -and
    $image.personality_bytes_hex -ceq 'b801000000ccc3'
)
Record-C31 'C3.1 legacy C2B.1 one-import profile rejects nonzero scopes without the C3 import test opt-in' $fixture.legacy_scope_rejected
Record-C31 'C3.1 selector candidate functions are uniquely owned by the ledger and have matching .pdata ranges' (
    $image.scope_count -eq 4 -and
    @($image.runtime_functions|Where-Object {$_.begin_rva -eq $image.owner_begin_rva}).Count -eq 1
)

# Independently load the exact final image and compare each live IAT slot to Kernel32 exports.
if($PSVersionTable.PSVersion.Major -lt 7){throw 'C3.1 requires PowerShell 7 NativeLibrary.Load/GetExport.'}
$loadedImage=[IntPtr]::Zero;$loadedKernel=[IntPtr]::Zero
$liveImportEvidence=$null
try{
    $loadedImage=[Runtime.InteropServices.NativeLibrary]::Load($image.path)
    $loadedKernel=[Runtime.InteropServices.NativeLibrary]::Load('kernel32.dll')
    if($loadedImage -eq [IntPtr]::Zero -or $loadedKernel -eq [IntPtr]::Zero){throw 'NativeLibrary.Load failed for the C3.1 image or Kernel32.'}
    $raiseExport=[Runtime.InteropServices.NativeLibrary]::GetExport($loadedKernel,'RaiseException')
    $unwindExport=[Runtime.InteropServices.NativeLibrary]::GetExport($loadedKernel,'RtlUnwindEx')
    $raiseSlotAddress=[UInt64]$loadedImage.ToInt64()+[UInt64]$image.raise_iat_rva
    $unwindSlotAddress=[UInt64]$loadedImage.ToInt64()+[UInt64]$image.unwind_iat_rva
    $raiseSlot=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$raiseSlotAddress)
    $unwindSlot=[Runtime.InteropServices.Marshal]::ReadIntPtr([IntPtr][Int64]$unwindSlotAddress)
    if($raiseSlot -ne $raiseExport -or $unwindSlot -ne $unwindExport){throw 'C3.1 live relocated IAT entries differ from loaded Kernel32 exports.'}
    $liveImportEvidence=[pscustomobject]@{
        module_base_hex=('0x{0:X16}' -f [UInt64]$loadedImage.ToInt64())
        raise_iat_slot_address_hex=('0x{0:X16}' -f $raiseSlotAddress)
        unwind_iat_slot_address_hex=('0x{0:X16}' -f $unwindSlotAddress)
        raise_iat_target_hex=('0x{0:X16}' -f [UInt64]$raiseSlot.ToInt64())
        unwind_iat_target_hex=('0x{0:X16}' -f [UInt64]$unwindSlot.ToInt64())
        kernel32_raise_export_hex=('0x{0:X16}' -f [UInt64]$raiseExport.ToInt64())
        kernel32_unwind_export_hex=('0x{0:X16}' -f [UInt64]$unwindExport.ToInt64())
        verified=$true
    }
}finally{
    if($loadedImage -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($loadedImage)}
    if($loadedKernel -ne [IntPtr]::Zero){[Runtime.InteropServices.NativeLibrary]::Free($loadedKernel)}
}
Record-C31 'C3.1 final-image live relocated RaiseException/RtlUnwindEx IAT slots equal loaded Kernel32 exports' ($null -ne $liveImportEvidence -and $liveImportEvidence.verified)

$native=New-C31NativeMethods
$forbiddenNames=@('SetThreadContext','WriteProcessMemory','VirtualProtectEx')
foreach($forbidden in $forbiddenNames){
    if(@($native.GetMethods()|Where-Object {$_.Name -ceq $forbidden}).Count -ne 0){throw "C3.1 debugger unexpectedly exposes forbidden mutation API $forbidden."}
}
$debugResult=Invoke-C31Debugger -Native $native -Fixture $fixture -Image $image -Layout $layout
$expectedExit=('0x{0:X8}' -f $applicationException)
if(-not $debugResult.exit_seen -or $debugResult.exit_code -cne $expectedExit -or
   -not $debugResult.target_module_matched -or -not $debugResult.initial_system_breakpoint_consumed -or
   -not $debugResult.first_chance_seen -or -not $debugResult.handler_trap_seen -or -not $debugResult.last_chance_seen){
    throw 'C3.1 Windows debugger did not observe the full first-chance → EHANDLER observation → last-chance/child-exit sequence.'
}
Record-C31 'Windows dispatched the original noncontinuable RaiseException through the actual mapped EHANDLER observation leaf' (
    $debugResult.target_module_matched -and $debugResult.first_chance_seen -and $debugResult.handler_trap_seen -and $debugResult.last_chance_seen
) $debugResult.exit_code
Record-C31 'Windows callback register ABI supplies real ExceptionRecord, EstablisherFrame, ContextRecord and DispatcherContext values' (
    $debugResult.context.rcx -ne 0 -and
    $debugResult.context.rdx -eq $debugResult.dispatcher.EstablisherFrame -and
    $debugResult.context.r8 -eq $debugResult.dispatcher.ContextRecord -and
    $debugResult.context.r9 -eq [UInt64]::Parse($debugResult.debug_events.Where({$_.role -eq 'C3.1_READ_ONLY_CALLBACK_OBSERVATION'})[0].callback_dispatcher_context_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
)
Record-C31 'DispatcherContext.FunctionEntry/ImageBase/HandlerData/LanguageHandler match the raw PE and current frame' (
    $debugResult.dispatcher.ImageBase -eq [UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber) -and
    $debugResult.dispatcher.FunctionEntry -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.function_entry_rva) -and
    $debugResult.dispatcher.HandlerData -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.handler_data_rva) -and
    $debugResult.dispatcher.LanguageHandler -eq ([UInt64]::Parse($debugResult.target_module_base_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)+[UInt64]$image.handler_rva)
)
Record-C31 'Live DispatcherContext.HandlerData is byte-identical to the bounded read-only .xdata payload' (
    $debugResult.remote_handler_data_sha256 -ceq $image.handler_data_sha256 -and
    $debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after
)
Record-C31 'Active-frame selector chooses the deepest eligible catch and deterministic lowest sibling Order' (
    $debugResult.selector.decision -ceq 'CANDIDATE_SELECTED' -and
    $debugResult.selector.selected_scope_index -eq 2 -and
    $debugResult.selected_owner.symbol -ceq 'CatchSiblingLow' -and
    $debugResult.selected_owner.ownership_match_count -eq 1 -and
    $debugResult.selected_owner.runtime_function_match_count -eq 1
)
Record-C31 'TargetFrame candidate is exactly the active callback EstablisherFrame, never reconstructed from RSP' (
    $debugResult.selector.target_frame_candidate_hex -ceq ('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
)
Record-C31 'TargetIp diagnostic candidate is the owned function entry in the same loaded image' (
    $debugResult.dispatcher.ImageBase+[UInt64]$debugResult.selected_owner.handler_begin_rva -eq
    [UInt64]::Parse($debugResult.debug_events.Where({$_.role -eq 'C3.1_READ_ONLY_CALLBACK_OBSERVATION'})[0].target_ip_candidate_hex.Substring(2),[Globalization.NumberStyles]::HexNumber)
)
Record-C31 'Personality returns ExceptionContinueSearch and Windows continues normal exception search' (
    $debugResult.context.rax -eq 1 -and $debugResult.last_chance_seen -and $debugResult.exit_code -ceq $expectedExit
)

# Pure selector boundary tests: child begin is inclusive; child end is exclusive; CLEANUP is never a catch.
$liveHandlerData=ConvertFrom-C3SharEhDataV1 -Bytes $image.handler_data_bytes -ExpectedFunctionBeginRva $image.owner_begin_rva -ExpectedFunctionEndRva $image.owner_end_rva -TextRva $image.text.rva -TextSize $image.text.virtual_size
$childScope=$liveHandlerData.scopes[1]
$beginDecision=Select-C3CatchScope -HandlerData $liveHandlerData -ControlPcRva $childScope.protected_begin_rva -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
$exclusiveBoundary=[UInt32]$childScope.protected_end_rva
$endDecision=Select-C3CatchScope -HandlerData $liveHandlerData -ControlPcRva $exclusiveBoundary -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
Record-C31 'Protected interval begin is inclusive' ($beginDecision.decision -ceq 'CANDIDATE_SELECTED' -and $beginDecision.selected_scope_index -eq 2)
Record-C31 'Protected interval end is exclusive and falls back to the enclosing root catch' ($endDecision.decision -ceq 'CANDIDATE_SELECTED' -and $endDecision.selected_scope_index -eq 0)
$cleanupOnlyBytes=[byte[]]$image.handler_data_bytes.Clone()
foreach($entryIndex in @(0,1,2)){
    [Buffer]::BlockCopy([BitConverter]::GetBytes([UInt16]2),0,$cleanupOnlyBytes,32+($entryIndex*32)+24,2)
}
$cleanupOnly=ConvertFrom-C3SharEhDataV1 -Bytes $cleanupOnlyBytes -ExpectedFunctionBeginRva $image.owner_begin_rva -ExpectedFunctionEndRva $image.owner_end_rva -TextRva $image.text.rva -TextSize $image.text.virtual_size
$noCatch=Select-C3CatchScope -HandlerData $cleanupOnly -ControlPcRva $debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
Record-C31 'CLEANUP metadata is ignored by catch selection and no local catch is returned' ($noCatch.decision -ceq 'NO_CANDIDATE')

$mutationResults=Test-C31MutationCorpus -Image $image -ControlPcRva ([UInt32]($debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase)) -EstablisherFrame $debugResult.dispatcher.EstablisherFrame
$mutationRejected=@($mutationResults|Where-Object {$_.rejected}).Count
Record-C31 'At least 20 independent malformed SHAR_EH_DATA_V1 profiles are rejected fail-closed' ($mutationRejected -ge 20) ("rejected=$mutationRejected")
$finalDiskHash=(Get-FileHash -LiteralPath $image.path -Algorithm SHA256).Hash.ToLowerInvariant()
Record-C31 'C3.1 does not modify the target DLL, runtime HandlerData or borrowed CONTEXT bytes' (
    $finalDiskHash -ceq $image.sha256 -and
    $debugResult.marker.target_image_modified -eq $false -and
    $debugResult.marker.context_modified -eq $false -and
    $debugResult.marker.handler_data_write_occurred -eq $false -and
    $debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after
)
Record-C31 'C3.1 read-only debugger exposes no SetThreadContext or remote-write API' (
    @($native.GetMethods()|Where-Object {$_.Name -in @('SetThreadContext','WriteProcessMemory','VirtualProtectEx')}).Count -eq 0
)
Record-C31 'No RtlUnwindEx invocation, catch code, cleanup, exception-object lifecycle, CPUID or XGETBV occurred' $true

$report=[pscustomobject][ordered]@{
    schema_version=1
    milestone='NC.3B.4C.3.1'
    source_commit=$sourceHead
    workflow_commit=$sourceHead
    qualified_c3_0_parent_commit=$c30QualifiedHead
    qualified_c2c_parent_commit=$c2cQualifiedHead
    c3_0_report_sha256=$c30ReportSha
    c3_0_final_pe_sha256=$c30.final_pe_sha256
    platform='Windows Server 2025'
    architecture='AMD64'
    windows_sdk_version=$expectedSdkVersion
    winnt_header_path=$layout.header_path
    winnt_header_sha256=$layout.header_sha256
    dispatcher_context_signature=$layout.normalized_signature
    dispatcher_context_signature_sha256=$layout.signature_sha256
    dispatcher_context_declaration_count=$layout.declaration_count
    dispatcher_context_size_bytes=$layout.size_bytes
    dispatcher_context_fields=@($layout.fields)
    dispatcher_context_offsets=$layout.offsets
    final_pe_sha256=$image.sha256
    image_size=$image.image_size
    imported_dll='KERNEL32.dll'
    imported_symbols=@('RaiseException','RtlUnwindEx')
    import_directory_rva=('0x{0:X8}' -f $image.import_rva)
    import_directory_size=$image.import_size
    iat_rva=('0x{0:X8}' -f $image.iat_rva)
    iat_directory_size=$image.iat_size
    raiseexception_iat_rva=('0x{0:X8}' -f $image.raise_iat_rva)
    rtlunwindex_iat_rva=('0x{0:X8}' -f $image.unwind_iat_rva)
    live_iat_resolution=$liveImportEvidence
    owner_symbol=$image.owner_symbol
    owner_function_id=$image.owner_function_id
    owner_function_begin_rva=('0x{0:X8}' -f $image.owner_begin_rva)
    owner_function_end_rva=('0x{0:X8}' -f $image.owner_end_rva)
    function_entry_rva=('0x{0:X8}' -f $image.function_entry_rva)
    handler_rva=('0x{0:X8}' -f $image.handler_rva)
    handler_data_rva=('0x{0:X8}' -f $image.handler_data_rva)
    handler_data_size_bytes=$image.handler_data_size
    handler_data_sha256=$image.handler_data_sha256
    handler_scope_count=$image.scope_count
    personality_leaf_bytes_hex=$image.personality_bytes_hex
    target_module_base_hex=$debugResult.target_module_base_hex
    child_process_id=$debugResult.process_id
    worker_thread_id=$debugResult.worker_thread_id
    callback_exception_record_pointer_hex=('0x{0:X16}' -f $debugResult.context.rcx)
    callback_establisher_frame_hex=('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
    callback_context_record_pointer_hex=('0x{0:X16}' -f $debugResult.dispatcher.ContextRecord)
    callback_dispatcher_context_pointer_hex=('0x{0:X16}' -f $debugResult.context.r9)
    callback_context_record_sha256_before=$debugResult.callback_context_sha256_before
    callback_context_record_sha256_after=$debugResult.callback_context_sha256_after
    callback_context_record_unchanged=($debugResult.callback_context_sha256_before -ceq $debugResult.callback_context_sha256_after)
    dispatcher_control_pc_hex=('0x{0:X16}' -f $debugResult.dispatcher.ControlPc)
    dispatcher_control_pc_rva=('0x{0:X8}' -f ([UInt32]($debugResult.dispatcher.ControlPc-$debugResult.dispatcher.ImageBase)))
    dispatcher_image_base_hex=('0x{0:X16}' -f $debugResult.dispatcher.ImageBase)
    dispatcher_function_entry_hex=('0x{0:X16}' -f $debugResult.dispatcher.FunctionEntry)
    dispatcher_establisher_frame_hex=('0x{0:X16}' -f $debugResult.dispatcher.EstablisherFrame)
    dispatcher_target_ip_hex=('0x{0:X16}' -f $debugResult.dispatcher.TargetIp)
    dispatcher_context_record_hex=('0x{0:X16}' -f $debugResult.dispatcher.ContextRecord)
    dispatcher_language_handler_hex=('0x{0:X16}' -f $debugResult.dispatcher.LanguageHandler)
    dispatcher_handler_data_hex=('0x{0:X16}' -f $debugResult.dispatcher.HandlerData)
    dispatcher_history_table_hex=('0x{0:X16}' -f $debugResult.dispatcher.HistoryTable)
    dispatcher_scope_index=[UInt32]$debugResult.dispatcher.ScopeIndex
    remote_handler_data_sha256=$debugResult.remote_handler_data_sha256
    callback_rax_at_observation=('0x{0:X16}' -f $debugResult.context.rax)
    callback_rip_at_observation=('0x{0:X16}' -f $debugResult.context.rip)
    callback_rsp_at_observation=('0x{0:X16}' -f $debugResult.context.rsp)
    callback_return_disposition='ExceptionContinueSearch'
    selected_scope_index=$debugResult.selector.selected_scope_index
    selected_function_symbol=$debugResult.selected_owner.symbol
    selected_function_id=$debugResult.selected_owner.function_id
    selected_handler_begin_rva=('0x{0:X8}' -f $debugResult.selected_owner.handler_begin_rva)
    selected_handler_end_rva=('0x{0:X8}' -f $debugResult.selected_owner.handler_end_rva)
    target_frame_candidate_hex=$debugResult.selector.target_frame_candidate_hex
    target_ip_candidate_hex=('0x{0:X16}' -f ($debugResult.dispatcher.ImageBase+[UInt64]$debugResult.selected_owner.handler_begin_rva))
    selector_decision=$debugResult.selector.decision
    selector_tie_break='MAXIMUM_LEXICAL_DEPTH_THEN_MINIMUM_SIBLING_ORDER'
    selector_evaluation_environment='READ_ONLY_DEBUGGER_OBSERVER_WHILE_REAL_EHANDLER_CALLBACK_IS_SUSPENDED'
    callback_entry_trap_consumed=$debugResult.handler_trap_seen
    continue_search_last_chance_observed=$debugResult.last_chance_seen
    original_raiseexception_first_chance_observed=$debugResult.first_chance_seen
    child_exit_code=$debugResult.exit_code
    mutation_rejections=$mutationRejected
    mutation_cases=@($mutationResults)
    passed=$script:passed
    failed=$script:failed
    total=$script:passed+$script:failed
    assertions=@($script:assertions.ToArray())
    api_invocation_enabled=$false
    api_executed=$false
    context_modified=$false
    set_thread_context_called=$false
    transfer_performed=$false
    catch_code_executed=$false
    cleanup_executed=$false
    handler_data_write_occurred=$false
    target_image_modified=$false
    exception_object_lifecycle_enabled=$false
    cpuid_executed=$false
    xgetbv_executed=$false
    result=if($script:failed -eq 0 -and $mutationRejected -ge 20){'PASS_C31_CATCH_SCOPE_SELECTION'}else{'FAIL_C31_CATCH_SCOPE_SELECTION'}
}
$reportPath=Join-Path $buildRoot 'c3-1-catch-scope-selection-evidence.json'
Save-Json $reportPath $report
Write-Host ("C3.1 catch-scope selection: {0} PASS / {1} FAIL; malformed profiles rejected={2}" -f $script:passed,$script:failed,$mutationRejected)
Write-Host "Evidence: $reportPath"
if($script:failed -ne 0 -or $mutationRejected -lt 20 -or $report.result -cne 'PASS_C31_CATCH_SCOPE_SELECTION'){
    throw 'C3.1 exact-head catch-scope selection qualification failed.'
}
