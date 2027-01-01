Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-SharnouJitNativeMethods {
    $assemblyName=[System.Reflection.AssemblyName]::new('Sharnou.JitNative.'+[Guid]::NewGuid().ToString('N'))
    $assembly=[AppDomain]::CurrentDomain.DefineDynamicAssembly($assemblyName,[System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module=$assembly.DefineDynamicModule('NativeMethods')
    $typeBuilder=$module.DefineType('SharnouJitNative',[System.Reflection.TypeAttributes]::Public -bor [System.Reflection.TypeAttributes]::Abstract -bor [System.Reflection.TypeAttributes]::Sealed)
    $attrs=[System.Reflection.MethodAttributes]::Public -bor [System.Reflection.MethodAttributes]::Static -bor [System.Reflection.MethodAttributes]::PinvokeImpl
    $cc=[System.Runtime.InteropServices.CallingConvention]::Winapi
    $ansi=[System.Runtime.InteropServices.CharSet]::Ansi
    $ip=[IntPtr];$up=[UIntPtr];$u32=[UInt32];$u64=[UInt64];$i32=[Int32];$u8=[Byte];$str=[String]
    $u32ref=$u32.MakeByRefType()
    $specs=@(
        @('LoadLibraryA','kernel32.dll','LoadLibraryA',$ip,@($str),$ansi),
        @('GetProcAddressByName','kernel32.dll','GetProcAddress',$ip,@($ip,$str),$ansi),
        @('GetProcAddressByOrdinal','kernel32.dll','GetProcAddress',$ip,@($ip,$ip),$ansi),
        @('FreeLibrary','kernel32.dll','FreeLibrary',$i32,@($ip),$ansi),
        @('VirtualAlloc','kernel32.dll','VirtualAlloc',$ip,@($ip,$up,$u32,$u32),$ansi),
        @('VirtualProtect','kernel32.dll','VirtualProtect',$i32,@($ip,$up,$u32,$u32ref),$ansi),
        @('VirtualFree','kernel32.dll','VirtualFree',$i32,@($ip,$up,$u32),$ansi),
        @('FlushInstructionCache','kernel32.dll','FlushInstructionCache',$i32,@($ip,$ip,$up),$ansi),
        @('GetCurrentProcess','kernel32.dll','GetCurrentProcess',$ip,@(),$ansi),
        @('RtlAddFunctionTable','kernel32.dll','RtlAddFunctionTable',$u8,@($ip,$u32,$u64),$ansi),
        @('RtlDeleteFunctionTable','kernel32.dll','RtlDeleteFunctionTable',$u8,@($ip),$ansi)
    )
    foreach($spec in $specs){
        # $spec[0] is the managed method name; $spec[2] is the real native export.
        # Keep aliases such as GetProcAddressByName/ByOrdinal bound to kernel32!GetProcAddress.
        $builder=$typeBuilder.DefinePInvokeMethod([string]$spec[0],[string]$spec[1],[string]$spec[2],$attrs,[System.Reflection.CallingConventions]::Standard,$spec[3],[type[]]$spec[4],$cc,$spec[5])
        $builder.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    }
    $nativeType=$typeBuilder.CreateType()
    $table=@{}
    foreach($spec in $specs){$table[[string]$spec[0]]=$nativeType.GetMethod([string]$spec[0])}
    return $table
}
function Get-SharnouJitAnsiString {
    param([IntPtr]$Base,[int]$Rva,[int]$ImageSize,[int]$MaximumLength=260)
    if($Rva -le 0 -or $Rva -ge $ImageSize){throw 'JIT import string RVA is out of range.'}
    $bytes=[System.Collections.Generic.List[byte]]::new()
    for($i=0;$i -lt $MaximumLength;$i++){
        if($Rva+$i -ge $ImageSize){throw 'JIT import string crosses mapped image bounds.'}
        $b=[Runtime.InteropServices.Marshal]::ReadByte([IntPtr]($Base.ToInt64()+$Rva),$i)
        if($b -eq 0){return [Text.Encoding]::ASCII.GetString($bytes.ToArray())}
        $bytes.Add($b)
    }
    throw 'JIT import string is not NUL terminated within its size limit.'
}
function Invoke-SharnouJitImage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Image)
    if(-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem){throw 'Native JIT requires 64-bit Windows.'}
    if($Image.Length -lt 0x400){throw 'JIT PE image is truncated.'}
    if($Image[0] -ne 0x4D -or $Image[1] -ne 0x5A){throw 'JIT PE image has no MZ signature.'}
    $peOffset=[BitConverter]::ToInt32($Image,0x3C)
    if($peOffset -lt 0x40 -or $peOffset+24 -gt $Image.Length -or [BitConverter]::ToUInt32($Image,$peOffset) -ne 0x00004550){throw 'JIT PE signature is invalid.'}
    $coff=$peOffset+4
    $machine=[BitConverter]::ToUInt16($Image,$coff)
    $sectionCount=[BitConverter]::ToUInt16($Image,$coff+2)
    $timestamp=[BitConverter]::ToUInt32($Image,$coff+4)
    $optionalSize=[BitConverter]::ToUInt16($Image,$coff+16)
    $optional=$coff+20
    if($machine -ne 0x8664 -or $sectionCount -ne 6 -or $timestamp -ne 0 -or $optionalSize -lt 240 -or $optional+$optionalSize -gt $Image.Length){throw 'JIT requires a deterministic AMD64 PE32+ image with six sections.'}
    if([BitConverter]::ToUInt16($Image,$optional) -ne 0x020B -or [BitConverter]::ToUInt16($Image,$optional+70) -ne 0x8140 -or [BitConverter]::ToUInt32($Image,$optional+32) -ne 0x1000 -or [BitConverter]::ToUInt32($Image,$optional+36) -ne 0x200){throw 'JIT PE32+ header fields do not satisfy the compiler ABI contract.'}
    $preferredBase=[BitConverter]::ToUInt64($Image,$optional+24)
    $entryRva=[BitConverter]::ToUInt32($Image,$optional+16)
    $sizeOfImage=[BitConverter]::ToUInt32($Image,$optional+56)
    $sizeOfHeaders=[BitConverter]::ToUInt32($Image,$optional+60)
    if($entryRva -eq 0 -or $entryRva -ge $sizeOfImage -or $sizeOfHeaders -gt $Image.Length -or $sizeOfImage -lt 0x6000){throw 'JIT PE image size or entry point is invalid.'}
    $sectionTable=$optional+$optionalSize
    $expectedNames=@('.text','.rdata','.idata','.reloc','.pdata','.xdata')
    $sections=[System.Collections.Generic.List[object]]::new()
    for($i=0;$i -lt 6;$i++){
        $sh=$sectionTable+$i*40
        if($sh+40 -gt $Image.Length){throw 'JIT section table is truncated.'}
        $name=[Text.Encoding]::ASCII.GetString($Image,$sh,8).Trim([char]0)
        $virtualSize=[BitConverter]::ToUInt32($Image,$sh+8)
        $virtualAddress=[BitConverter]::ToUInt32($Image,$sh+12)
        $rawSize=[BitConverter]::ToUInt32($Image,$sh+16)
        $rawPointer=[BitConverter]::ToUInt32($Image,$sh+20)
        $characteristics=[BitConverter]::ToUInt32($Image,$sh+36)
        if($name -cne $expectedNames[$i] -or $virtualAddress -eq 0 -or ($virtualAddress%0x1000) -ne 0 -or [UInt64]$virtualAddress+[UInt64][Math]::Max($virtualSize,$rawSize) -gt $sizeOfImage){throw "JIT section $name is not correctly ordered/aligned/bounded."}
        if($rawSize -gt 0 -and [UInt64]$rawPointer+[UInt64]$rawSize -gt $Image.Length){throw "JIT section $name raw data exceeds the file."}
        $sections.Add([pscustomobject]@{Name=$name;VirtualSize=[int]$virtualSize;VirtualAddress=[int]$virtualAddress;RawSize=[int]$rawSize;RawPointer=[int]$rawPointer;Characteristics=[UInt32]$characteristics})
    }
    $importRva=[BitConverter]::ToUInt32($Image,$optional+120)
    $importSize=[BitConverter]::ToUInt32($Image,$optional+124)
    $exceptionRva=[BitConverter]::ToUInt32($Image,$optional+136)
    $exceptionSize=[BitConverter]::ToUInt32($Image,$optional+140)
    $relocRva=[BitConverter]::ToUInt32($Image,$optional+152)
    $relocSize=[BitConverter]::ToUInt32($Image,$optional+156)
    if($importRva -eq 0 -or $importSize -lt 20 -or $exceptionRva -eq 0 -or $exceptionSize -lt 12 -or ($exceptionSize%12) -ne 0 -or $relocRva -eq 0 -or $relocSize -lt 12){throw 'JIT image lacks a bounded import/exception/relocation directory.'}
    if(([UInt64]$importRva+[UInt64]$importSize) -gt $sizeOfImage -or ([UInt64]$exceptionRva+[UInt64]$exceptionSize) -gt $sizeOfImage -or ([UInt64]$relocRva+[UInt64]$relocSize) -gt $sizeOfImage){throw 'JIT data directory exceeds SizeOfImage.'}
    $native=Get-SharnouJitNativeMethods
    $stubRva=[int]([Math]::Ceiling($sizeOfImage/4096.0)*4096)
    $allocationSize=[UInt64]($stubRva+0x2000)
    $base=[IntPtr]::Zero
    $functionTable=[IntPtr]::Zero
    $functionTableRegistered=$false
    $loadedModules=[System.Collections.Generic.List[IntPtr]]::new()
    try{
        $base=$native.VirtualAlloc.Invoke($null,@([IntPtr]::Zero,[UIntPtr]$allocationSize,[UInt32]0x3000,[UInt32]0x04))
        if($base -eq [IntPtr]::Zero){throw 'VirtualAlloc(PAGE_READWRITE) failed for JIT image.'}
        [Runtime.InteropServices.Marshal]::Copy($Image,0,$base,[int]$sizeOfHeaders)
        foreach($section in $sections){
            if($section.RawSize -gt 0){[Runtime.InteropServices.Marshal]::Copy($Image,$section.RawPointer,[IntPtr]($base.ToInt64()+$section.VirtualAddress),$section.RawSize)}
        }
        $stub=[IntPtr]($base.ToInt64()+$stubRva)
        $status=[IntPtr]($stub.ToInt64()+0x1000+0x100)
        $epilogue=[IntPtr]($stub.ToInt64()+0x80)
        [Runtime.InteropServices.Marshal]::WriteInt32($status,[int]::MinValue)
        $thunk=[byte[]]@(0x89,0x0D,0,0,0,0,0x48,0xB8,0,0,0,0,0,0,0,0,0x48,0x89,0x04,0x24,0xC3)
        $statusDisplacement=$status.ToInt64()-($stub.ToInt64()+6)
        if($statusDisplacement -lt [int]::MinValue -or $statusDisplacement -gt [int]::MaxValue){throw 'JIT exit-status thunk is outside RIP-relative range.'}
        [Buffer]::BlockCopy([BitConverter]::GetBytes([int]$statusDisplacement),0,$thunk,2,4)
        [Buffer]::BlockCopy([BitConverter]::GetBytes([long]$epilogue.ToInt64()),0,$thunk,8,8)
        [Runtime.InteropServices.Marshal]::Copy($thunk,0,$stub,$thunk.Length)
        [Runtime.InteropServices.Marshal]::Copy([byte[]]@(0xC9,0xC3),0,$epilogue,2)
        $allowedDlls=@('KERNEL32.dll','USER32.dll','D3D11.dll','DXGI.dll')
        $descriptorCount=0;$resolvedImportCount=0;$foundDescriptorTerminator=$false;$foundExitProcess=$false
        for($d=0;$d+20 -le $importSize;$d+=20){
            $descriptorRva=[int]$importRva+$d
            $descriptor=[IntPtr]($base.ToInt64()+$descriptorRva)
            $lookup=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($descriptor,0)
            $nameRva=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($descriptor,12)
            $iat=[UInt32][Runtime.InteropServices.Marshal]::ReadInt32($descriptor,16)
            if($lookup -eq 0 -and $nameRva -eq 0 -and $iat -eq 0){$foundDescriptorTerminator=$true;break}
            if($lookup -eq 0 -or $nameRva -eq 0 -or $iat -eq 0 -or ($lookup%8) -ne 0 -or ($iat%8) -ne 0){throw 'JIT import descriptor is malformed or its thunk alignment is invalid.'}
            $dll=Get-SharnouJitAnsiString -Base $base -Rva ([int]$nameRva) -ImageSize ([int]$sizeOfImage)
            if($dll -notin $allowedDlls){throw "JIT refused non-canonical import DLL '$dll'."}
            $module=$native.LoadLibraryA.Invoke($null,@($dll))
            if($module -eq [IntPtr]::Zero){throw "LoadLibraryA failed for $dll."}
            $loadedModules.Add([IntPtr]$module)
            $thunkIndex=0;$foundThunkTerminator=$false
            while($thunkIndex -lt 512){
                $lookupSlot=[int]$lookup+$thunkIndex*8
                $iatSlot=[int]$iat+$thunkIndex*8
                if($lookupSlot+8 -gt $sizeOfImage -or $iatSlot+8 -gt $sizeOfImage){throw 'JIT import thunk extends outside SizeOfImage.'}
                $signedValue=[Runtime.InteropServices.Marshal]::ReadInt64([IntPtr]($base.ToInt64()+$lookupSlot))
                $value=[BitConverter]::ToUInt64([BitConverter]::GetBytes($signedValue),0)
                if($value -eq 0){$foundThunkTerminator=$true;break}
                $proc=[IntPtr]::Zero;$symbol=''
                if($value -ge [UInt64]::Parse('9223372036854775808')){
                    $ordinal=[int]($value -band [UInt64]0xFFFF)
                    if($ordinal -lt 1 -or $ordinal -gt 65535){throw 'JIT ordinal import is outside the WORD range.'}
                    $proc=$native.GetProcAddressByOrdinal.Invoke($null,@($module,[IntPtr]$ordinal))
                    $symbol='#'+$ordinal
                }else{
                    if($value -gt [UInt32]::MaxValue -or $value+3 -gt $sizeOfImage){throw 'JIT IMAGE_IMPORT_BY_NAME RVA is invalid.'}
                    $hint=[BitConverter]::ToUInt16([BitConverter]::GetBytes([Runtime.InteropServices.Marshal]::ReadInt16([IntPtr]($base.ToInt64()+[long]$value))),0)
                    $symbol=Get-SharnouJitAnsiString -Base $base -Rva ([int]$value+2) -ImageSize ([int]$sizeOfImage) -MaximumLength 256
                    if([string]::IsNullOrWhiteSpace($symbol)){throw 'JIT named import is empty.'}
                    $proc=$native.GetProcAddressByName.Invoke($null,@($module,$symbol))
                }
                if($proc -eq [IntPtr]::Zero){throw "JIT import could not resolve $dll!$symbol."}
                if($symbol -ceq 'ExitProcess'){$proc=$stub;$foundExitProcess=$true}
                [Runtime.InteropServices.Marshal]::WriteInt64([IntPtr]($base.ToInt64()+$iatSlot),$proc.ToInt64())
                $resolvedImportCount++;$thunkIndex++
            }
            if(-not $foundThunkTerminator){throw "JIT import thunk list in $dll has no null terminator."}
            $descriptorCount++
        }
        if(-not $foundDescriptorTerminator -or -not $foundExitProcess -or $descriptorCount -lt 1 -or $resolvedImportCount -lt 1){throw 'JIT import directory is incomplete or lacks the ExitProcess return bridge.'}
        $relocEnd=[UInt64]$relocRva+[UInt64]$relocSize
        $cursor=[int]$relocRva
        $delta=$base.ToInt64()-[Int64]$preferredBase
        while([UInt64]$cursor -lt $relocEnd){
            if([UInt64]$cursor+8 -gt $relocEnd){throw 'JIT relocation block header is truncated.'}
            $pageRva=[Runtime.InteropServices.Marshal]::ReadInt32([IntPtr]($base.ToInt64()+$cursor))
            $blockSize=[Runtime.InteropServices.Marshal]::ReadInt32([IntPtr]($base.ToInt64()+$cursor),4)
            if($blockSize -lt 8 -or ($blockSize%2) -ne 0 -or [UInt64]$cursor+[UInt64]$blockSize -gt $relocEnd){throw 'JIT relocation block length is invalid.'}
            $entryCount=($blockSize-8)/2
            for($i=0;$i -lt $entryCount;$i++){
                $raw=[Runtime.InteropServices.Marshal]::ReadInt16([IntPtr]($base.ToInt64()+$cursor),8+$i*2)
                $entry=[BitConverter]::ToUInt16([BitConverter]::GetBytes($raw),0)
                $type=$entry -shr 12;$offset=$entry -band 0x0FFF
                if($type -eq 0){continue}
                if($type -ne 10){throw "JIT only accepts DIR64 relocations; encountered type $type."}
                $target=[long]$pageRva+[long]$offset
                if($target -lt 0 -or $target+8 -gt $sizeOfImage){throw 'JIT DIR64 relocation target exceeds mapped image.'}
                $old=[Runtime.InteropServices.Marshal]::ReadInt64($base,[int]$target)
                [Runtime.InteropServices.Marshal]::WriteInt64($base,[int]$target,[Int64]($old+$delta))
            }
            $cursor+=$blockSize
        }
        if([UInt64]$cursor -ne $relocEnd){throw 'JIT relocation blocks do not fill the declared directory.'}
        $pdata=[IntPtr]($base.ToInt64()+$exceptionRva)
        $previousEnd=0;$runtimeCount=[int]($exceptionSize/12)
        for($i=0;$i -lt $runtimeCount;$i++){
            $begin=[Runtime.InteropServices.Marshal]::ReadInt32($pdata,$i*12)
            $end=[Runtime.InteropServices.Marshal]::ReadInt32($pdata,$i*12+4)
            $unwind=[Runtime.InteropServices.Marshal]::ReadInt32($pdata,$i*12+8)
            if($begin -lt $previousEnd -or $end -le $begin -or $end -gt $sizeOfImage -or $unwind -lt 1 -or $unwind+4 -gt $sizeOfImage -or ($unwind%4) -ne 0){throw 'JIT .pdata record is unsorted or has an invalid .xdata reference.'}
            $unwindPtr=[IntPtr]($base.ToInt64()+$unwind)
            $version=[Runtime.InteropServices.Marshal]::ReadByte($unwindPtr,0) -band 7
            $flags=[Runtime.InteropServices.Marshal]::ReadByte($unwindPtr,0) -shr 3
            $prologue=[Runtime.InteropServices.Marshal]::ReadByte($unwindPtr,1)
            $codeCount=[Runtime.InteropServices.Marshal]::ReadByte($unwindPtr,2)
            if($version -ne 1 -or $flags -ne 0 -or $codeCount -lt 1 -or $prologue -gt ($end-$begin)){throw 'JIT .xdata record is not a valid Version 1 UNWIND_INFO.'}
            $recordBytes=4+([Math]::Ceiling($codeCount/2.0)*4)
            if($unwind+$recordBytes -gt $sizeOfImage){throw 'JIT UNWIND_INFO code array exceeds the mapped image.'}
            $previousEnd=$end
        }
        $add=$native.RtlAddFunctionTable.Invoke($null,@($pdata,[UInt32]$runtimeCount,[UInt64]$base.ToInt64()))
        if([byte]$add -eq 0){throw 'RtlAddFunctionTable rejected the generated x64 unwind table.'}
        $functionTable=$pdata;$functionTableRegistered=$true
        foreach($section in $sections){
            $span=[Math]::Max($section.VirtualSize,$section.RawSize)
            if($span -le 0){continue}
            $protect=if($section.Name -ceq '.text'){0x20}else{0x02}
            $old=[UInt32]0;$args=@([IntPtr]($base.ToInt64()+$section.VirtualAddress),[UIntPtr]([UInt64]([Math]::Ceiling($span/4096.0)*4096)),[UInt32]$protect,[UInt32]$old)
            if([int]$native.VirtualProtect.Invoke($null,$args) -eq 0){throw "VirtualProtect failed for $($section.Name)."}
        }
        $oldHeader=[UInt32]0;$headerArgs=@($base,[UIntPtr]([UInt64]([Math]::Ceiling($sizeOfHeaders/4096.0)*4096)),[UInt32]0x02,[UInt32]$oldHeader)
        if([int]$native.VirtualProtect.Invoke($null,$headerArgs) -eq 0){throw 'VirtualProtect failed to protect PE headers.'}
        $oldStub=[UInt32]0;$stubArgs=@($stub,[UIntPtr]([UInt64]0x1000),[UInt32]0x20,[UInt32]$oldStub)
        if([int]$native.VirtualProtect.Invoke($null,$stubArgs) -eq 0){throw 'VirtualProtect failed to protect JIT exit thunks.'}
        $process=$native.GetCurrentProcess.Invoke($null,@())
        if([int]$native.FlushInstructionCache.Invoke($null,@($process,$base,[UIntPtr]([UInt64]$stubRva+0x1000))) -eq 0){throw 'FlushInstructionCache failed.'}
        $entry=[IntPtr]($base.ToInt64()+$entryRva)
        $delegate=[Runtime.InteropServices.Marshal]::GetDelegateForFunctionPointer($entry,[type][System.Action])
        $delegate.Invoke()
        $exitCode=[Runtime.InteropServices.Marshal]::ReadInt32($status)
        if($exitCode -eq [int]::MinValue){throw 'JIT entry returned without the controlled exit bridge.'}
        $sha=[Security.Cryptography.SHA256]::Create()
        try{$digest=([BitConverter]::ToString($sha.ComputeHash($Image))).Replace('-','')}finally{$sha.Dispose()}
        return [pscustomobject]@{ExitCode=$exitCode;EntryRva=$entryRva;SizeOfImage=$sizeOfImage;ImportDescriptors=$descriptorCount;ResolvedImports=$resolvedImportCount;RuntimeFunctions=$runtimeCount;UnwindVersion=1;FixedPointImageSHA256=$digest}
    }finally{
        if($functionTableRegistered -and $functionTable -ne [IntPtr]::Zero){try{$null=$native.RtlDeleteFunctionTable.Invoke($null,@($functionTable))}catch{}}
        if($base -ne [IntPtr]::Zero){try{$null=$native.VirtualFree.Invoke($null,@($base,[UIntPtr]::Zero,[UInt32]0x8000))}catch{}}
        foreach($module in $loadedModules){try{$null=$native.FreeLibrary.Invoke($null,@($module))}catch{}}
    }
}
