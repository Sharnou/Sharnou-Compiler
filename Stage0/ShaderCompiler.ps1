Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:SharnouShaderNativeApi = $null

function Get-SharnouShaderNativeApi {
    if ($null -ne $script:SharnouShaderNativeApi) { return $script:SharnouShaderNativeApi }
    $assemblyName = [System.Reflection.AssemblyName]::new('Sharnou.ShaderNative.' + [Guid]::NewGuid().ToString('N'))
    $assembly = [System.Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($assemblyName,[System.Reflection.Emit.AssemblyBuilderAccess]::Run)
    $module = $assembly.DefineDynamicModule('ShaderNativeMethods')
    $typeBuilder = $module.DefineType('SharnouShaderNative',[System.Reflection.TypeAttributes]::Public -bor [System.Reflection.TypeAttributes]::Abstract -bor [System.Reflection.TypeAttributes]::Sealed)
    $attrs = [System.Reflection.MethodAttributes]::Public -bor [System.Reflection.MethodAttributes]::Static -bor [System.Reflection.MethodAttributes]::PinvokeImpl
    $ip = [IntPtr]; $up = [UIntPtr]; $u32 = [UInt32]; $i32 = [Int32]; $str = [String]
    $compileParameters = [type[]]@($ip,$up,$str,$ip,$ip,$str,$str,$u32,$u32,$ip,$ip)
    $compileBuilder = $typeBuilder.DefinePInvokeMethod('D3DCompile','d3dcompiler_47.dll','D3DCompile',$attrs,[System.Reflection.CallingConventions]::Standard,$i32,$compileParameters,[System.Runtime.InteropServices.CallingConvention]::Winapi,[System.Runtime.InteropServices.CharSet]::Ansi)
    $compileBuilder.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    $d3d11Parameters = [type[]]@($ip,$u32,$ip,$u32,$ip,$u32,$u32,$ip,$ip,$ip)
    $d3d11Builder = $typeBuilder.DefinePInvokeMethod('D3D11CreateDevice','d3d11.dll','D3D11CreateDevice',$attrs,[System.Reflection.CallingConventions]::Standard,$i32,$d3d11Parameters,[System.Runtime.InteropServices.CallingConvention]::Winapi,[System.Runtime.InteropServices.CharSet]::Ansi)
    $d3d11Builder.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    $nativeType = $typeBuilder.CreateType()

    $blobBuilder = $module.DefineType('SharnouID3DBlob',[System.Reflection.TypeAttributes]::Public -bor [System.Reflection.TypeAttributes]::Interface -bor [System.Reflection.TypeAttributes]::Abstract)
    $guidCtor = [System.Runtime.InteropServices.GuidAttribute].GetConstructor([type[]]@([String]))
    $blobBuilder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($guidCtor,@('8BA5FB08-5195-40E2-AC58-0D989C3A0102')))
    $comImportCtor = [System.Runtime.InteropServices.ComImportAttribute].GetConstructor([type[]]@())
    $blobBuilder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($comImportCtor,@()))
    $interfaceCtor = [System.Runtime.InteropServices.InterfaceTypeAttribute].GetConstructor([type[]]@([System.Runtime.InteropServices.ComInterfaceType]))
    $blobBuilder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($interfaceCtor,@([System.Runtime.InteropServices.ComInterfaceType]::InterfaceIsIUnknown)))
    $methodAttrs = [System.Reflection.MethodAttributes]::Public -bor [System.Reflection.MethodAttributes]::Abstract -bor [System.Reflection.MethodAttributes]::Virtual -bor [System.Reflection.MethodAttributes]::NewSlot -bor [System.Reflection.MethodAttributes]::HideBySig
    $getPointer = $blobBuilder.DefineMethod('GetBufferPointer',$methodAttrs,[IntPtr],[type[]]@())
    $getPointer.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    $getSize = $blobBuilder.DefineMethod('GetBufferSize',$methodAttrs,[UIntPtr],[type[]]@())
    $getSize.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    $blobType = $blobBuilder.CreateType()
    $script:SharnouShaderNativeApi = [pscustomobject]@{ Module=$module;NativeType=$nativeType;Compile=$nativeType.GetMethod('D3DCompile');CreateDevice=$nativeType.GetMethod('D3D11CreateDevice');BlobType=$blobType;DeviceInterface=$null }
    return $script:SharnouShaderNativeApi
}

function Get-SharnouD3DBlobBytes {
    param([Parameter(Mandatory)][IntPtr] $Blob,[Parameter(Mandatory)][type] $BlobInterface)
    if ($Blob -eq [IntPtr]::Zero) { return ,([byte[]]@()) }
    $typed = $null
    try {
        $typed = [System.Runtime.InteropServices.Marshal]::GetTypedObjectForIUnknown($Blob,$BlobInterface)
        $pointer = [IntPtr]$BlobInterface.GetMethod('GetBufferPointer').Invoke($typed,[object[]]@())
        $sizeValue = [UIntPtr]$BlobInterface.GetMethod('GetBufferSize').Invoke($typed,[object[]]@())
        $length64 = $sizeValue.ToUInt64()
        if ($pointer -eq [IntPtr]::Zero -or $length64 -le 0 -or $length64 -gt 67108864) {
            throw 'D3DCompile returned a null, empty, or oversized ID3DBlob.'
        }
        $length = [int]$length64
        $bytes = New-Object byte[] $length
        [System.Runtime.InteropServices.Marshal]::Copy($pointer,$bytes,0,$length)
        return ,$bytes
    } finally {
        if ($null -ne $typed -and [System.Runtime.InteropServices.Marshal]::IsComObject($typed)) {
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($typed)
        }
    }
}

function Get-SharnouShaderContainerInfo {
    param([Parameter(Mandatory)][byte[]] $Bytes,[Parameter(Mandatory)][string] $Profile,[switch] $RequireDxil)
    if ($Bytes.Length -lt 36) { throw 'Shader container is shorter than the 36-byte DXBC container header.' }
    if ([Text.Encoding]::ASCII.GetString($Bytes,0,4) -cne 'DXBC') { throw 'Shader container does not begin with the DXBC fourCC.' }
    $version = [BitConverter]::ToUInt32($Bytes,20)
    $totalSize = [BitConverter]::ToUInt32($Bytes,24)
    $chunkCount = [BitConverter]::ToUInt32($Bytes,28)
    if ($version -ne 1 -or $totalSize -ne $Bytes.Length -or $chunkCount -lt 1 -or $chunkCount -gt 64) {
        throw ('Malformed shader container header: version=' + $version + '; declaredSize=' + $totalSize + '; actualSize=' + $Bytes.Length + '; chunks=' + $chunkCount)
    }
    $tableEnd = 32 + ([int]$chunkCount * 4)
    if ($tableEnd -gt $Bytes.Length) { throw 'Shader chunk-offset table exceeds the container.' }
    $chunks = [Collections.Generic.List[object]]::new()
    $ranges = [Collections.Generic.List[object]]::new()
    $seenOffsets = [Collections.Generic.HashSet[int]]::new()
    for ($i=0; $i -lt [int]$chunkCount; $i++) {
        $chunkOffset = [int][BitConverter]::ToUInt32($Bytes,32 + ($i * 4))
        if ($chunkOffset -lt $tableEnd -or $chunkOffset + 8 -gt $Bytes.Length -or -not $seenOffsets.Add($chunkOffset)) {
            throw ('Shader chunk offset is invalid or duplicated at table index ' + $i)
        }
        $fourCC = [Text.Encoding]::ASCII.GetString($Bytes,$chunkOffset,4)
        $chunkSize = [int][BitConverter]::ToUInt32($Bytes,$chunkOffset+4)
        $chunkEnd = [long]$chunkOffset + 8 + $chunkSize
        if ($chunkSize -le 0 -or $chunkEnd -gt $Bytes.Length) { throw ('Shader chunk ' + $fourCC + ' exceeds container bounds.') }
        $chunks.Add([pscustomobject]@{FourCC=$fourCC;Offset=$chunkOffset;Size=$chunkSize;End=[int]$chunkEnd}) | Out-Null
        $ranges.Add([pscustomobject]@{Start=$chunkOffset;End=[int]$chunkEnd;FourCC=$fourCC}) | Out-Null
    }
    $ordered = @($ranges | Sort-Object Start)
    for ($i=1; $i -lt $ordered.Count; $i++) {
        if ($ordered[$i].Start -lt $ordered[$i-1].End) { throw ('Shader chunks overlap: ' + $ordered[$i-1].FourCC + ' and ' + $ordered[$i].FourCC) }
    }
    $names = @($chunks | ForEach-Object { [string]$_.FourCC })
    $hasShaderCode = ($names -ccontains 'SHEX') -or ($names -ccontains 'SHDR')
    if ($RequireDxil) {
        if (-not ($names -ccontains 'DXIL')) { throw 'DXC output container is missing the authentic DXIL chunk.' }
    } else {
        if (-not $hasShaderCode -or -not ($names -ccontains 'RDEF')) {
            throw ('D3DCompile output must contain SHEX/SHDR and RDEF chunks; observed=' + ($names -join ','))
        }
        if ($Profile -ne 'cs_5_0') {
            $hasInput = ($names -ccontains 'ISGN') -or ($names -ccontains 'ISG1')
            $hasOutput = ($names -ccontains 'OSGN') -or ($names -ccontains 'OSG1')
            if (-not $hasInput -or -not $hasOutput) { throw ('D3DCompile output is missing input/output signature chunks for ' + $Profile + '; observed=' + ($names -join ',')) }
        }
    }
    $checksumNonZero = $false
    for ($i=4; $i -lt 20; $i++) { if ($Bytes[$i] -ne 0) { $checksumNonZero=$true; break } }
    if (-not $checksumNonZero) { throw 'Shader container checksum field is unexpectedly all zero.' }
    return [pscustomobject]@{
        FourCC='DXBC';Version=$version;TotalSizeBytes=$totalSize;ChunkCount=$chunkCount
        Chunks=@($chunks.ToArray());ChunkFourCCs=$names
        ChecksumHex=([BitConverter]::ToString($Bytes,4,16)).Replace('-','')
        ShaderCodeChunk=$(if ($names -ccontains 'SHEX') { 'SHEX' } else { 'SHDR' })
    }
}

function Resolve-SharnouDxc {
    $candidates = [Collections.Generic.List[string]]::new()
    $command = Get-Command dxc.exe -ErrorAction SilentlyContinue
    if ($null -ne $command -and -not [string]::IsNullOrWhiteSpace([string]$command.Source)) { $candidates.Add([string]$command.Source) }
    $vulkanSdk = [Environment]::GetEnvironmentVariable('VULKAN_SDK')
    if (-not [string]::IsNullOrWhiteSpace($vulkanSdk)) { $candidates.Add((Join-Path $vulkanSdk 'Bin\dxc.exe')) }
    $programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if (-not [string]::IsNullOrWhiteSpace($programFilesX86)) {
        $kitBin = Join-Path $programFilesX86 'Windows Kits\10\bin'
        if (Test-Path -LiteralPath $kitBin -PathType Container) {
            foreach ($version in @(Get-ChildItem -LiteralPath $kitBin -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
                $candidates.Add((Join-Path $version.FullName 'x64\dxc.exe'))
            }
        }
    }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in $candidates) {
        if (-not $seen.Add($candidate) -or -not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        $dll = Join-Path ([IO.Path]::GetDirectoryName($candidate)) 'dxcompiler.dll'
        if (-not (Test-Path -LiteralPath $dll -PathType Leaf)) {
            $dllCommand = Get-Command dxcompiler.dll -ErrorAction SilentlyContinue
            if ($null -ne $dllCommand -and (Test-Path -LiteralPath $dllCommand.Source -PathType Leaf)) { $dll = [string]$dllCommand.Source }
        }
        if (Test-Path -LiteralPath $dll -PathType Leaf) {
            return [pscustomobject]@{Available=$true;Executable=[IO.Path]::GetFullPath($candidate);CompilerDll=[IO.Path]::GetFullPath($dll)}
        }
    }
    return [pscustomobject]@{Available=$false;Executable='';CompilerDll='';Status='DXC_UNAVAILABLE: dxc.exe and its matching dxcompiler.dll were not found in PATH, VULKAN_SDK, or Windows Kits x64 directories.'}
}

function Quote-SharnouWindowsArgument {
    param([AllowEmptyString()][string] $Value)
    if ($null -eq $Value) { $Value = '' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $builder = [Text.StringBuilder]::new()
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') { $slashes++; continue }
        if ($character -eq '"') {
            for ($i=0; $i -lt ($slashes * 2 + 1); $i++) { [void]$builder.Append('\') }
            [void]$builder.Append('"')
            $slashes = 0
            continue
        }
        for ($i=0; $i -lt $slashes; $i++) { [void]$builder.Append('\') }
        $slashes = 0
        [void]$builder.Append($character)
    }
    for ($i=0; $i -lt ($slashes * 2); $i++) { [void]$builder.Append('\') }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Invoke-SharnouDxc {
    param([Parameter(Mandatory)][string] $DxcPath,[Parameter(Mandatory)][string] $SourcePath,[Parameter(Mandatory)][string] $OutputPath,[Parameter(Mandatory)][string] $Target)
    if (Test-Path -LiteralPath $OutputPath) { throw ('Refusing to overwrite existing DXIL output: ' + $OutputPath) }
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $DxcPath
    $argumentVector = @('-T',$Target,'-E','main','-Fo',$OutputPath,$SourcePath)
    $psi.Arguments = ($argumentVector | ForEach-Object { Quote-SharnouWindowsArgument -Value ([string]$_) }) -join ' '
    $psi.WorkingDirectory = [IO.Path]::GetDirectoryName($SourcePath)
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $psi
    if (-not $process.Start()) { throw 'Unable to start Microsoft DXC.' }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $timedOut = -not $process.WaitForExit(120000)
    if ($timedOut) {
        try { $process.Kill($true) } catch { try { $process.Kill() } catch {} }
        if (-not $process.WaitForExit(5000)) { throw 'DXC did not terminate after timeout and Kill().' }
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    if ($timedOut -or $process.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
        throw ('DXC failed closed: timedOut=' + $timedOut + '; exit=' + $process.ExitCode + '; stdout=' + $stdout + '; stderr=' + $stderr)
    }
    $bytes = [IO.File]::ReadAllBytes($OutputPath)
    $container = Get-SharnouShaderContainerInfo -Bytes $bytes -Profile $Target -RequireDxil
    return [pscustomobject]@{Status='DXIL_PASS';Target=$Target;Path=$OutputPath;Bytes=$bytes.Length;SHA256=(Get-FileHash -LiteralPath $OutputPath -Algorithm SHA256).Hash;Container=$container;StdOut=$stdout;StdErr=$stderr}
}

function Compile-ShaderModule {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $SourcePath,[Parameter(Mandatory)][string] $OutputPath,[Parameter(Mandatory)][ValidateSet('vertex','pixel','compute')][string] $Stage)
    if (-not [Environment]::Is64BitProcess -or -not [Environment]::Is64BitOperatingSystem) { throw 'D3DCompile shader emission requires a 64-bit Windows process.' }
    $sourceFull = [IO.Path]::GetFullPath($SourcePath)
    $outputFull = [IO.Path]::GetFullPath($OutputPath)
    if (-not (Test-Path -LiteralPath $sourceFull -PathType Leaf)) { throw ('HLSL source file does not exist: ' + $sourceFull) }
    if ([string]::Equals($sourceFull,$outputFull,[StringComparison]::OrdinalIgnoreCase)) { throw 'DXBC output must not overwrite its HLSL source.' }
    if (Test-Path -LiteralPath $outputFull) { throw ('Refusing to overwrite existing DXBC output: ' + $outputFull) }
    $hlslBytes = [IO.File]::ReadAllBytes($sourceFull)
    if ($hlslBytes.Length -lt 1 -or $hlslBytes.Length -gt 1048576) { throw 'HLSL source length must be 1..1 MiB.' }
    if ($hlslBytes -contains 0) { throw 'HLSL source must not contain embedded NUL bytes.' }
    $profile = switch ($Stage) { 'vertex' { 'vs_5_0' } 'pixel' { 'ps_5_0' } 'compute' { 'cs_5_0' } }
    $api = Get-SharnouShaderNativeApi
    $pinned = [Runtime.InteropServices.GCHandle]::Alloc($hlslBytes,[Runtime.InteropServices.GCHandleType]::Pinned)
    $codeOut = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
    $errorOut = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
    [Runtime.InteropServices.Marshal]::WriteIntPtr($codeOut,[IntPtr]::Zero)
    [Runtime.InteropServices.Marshal]::WriteIntPtr($errorOut,[IntPtr]::Zero)
    $codeBlob = [IntPtr]::Zero
    $errorBlob = [IntPtr]::Zero
    try {
        $flags = [UInt32](0x00000800 -bor 0x00008000 -bor 0x00040000)
        $hr = [int]$api.Compile.Invoke($null,[object[]]@($pinned.AddrOfPinnedObject(),[UIntPtr][UInt64]$hlslBytes.Length,'Sharnou.Generated.hlsl',[IntPtr]::Zero,[IntPtr]::Zero,'main',$profile,$flags,[UInt32]0,$codeOut,$errorOut))
        $codeBlob = [Runtime.InteropServices.Marshal]::ReadIntPtr($codeOut)
        $errorBlob = [Runtime.InteropServices.Marshal]::ReadIntPtr($errorOut)
        $diagnostics = ''
        if ($errorBlob -ne [IntPtr]::Zero) {
            $errorBytes = Get-SharnouD3DBlobBytes -Blob $errorBlob -BlobInterface $api.BlobType
            $diagnostics = [Text.Encoding]::UTF8.GetString($errorBytes).TrimEnd([char[]]@([char]0,[char]13,[char]10))
        }
        if ($hr -lt 0) {
            $hex = ([BitConverter]::ToUInt32([BitConverter]::GetBytes($hr),0)).ToString('X8')
            throw ('D3DCompile failed: HRESULT=0x' + $hex + '; diagnostics=' + $diagnostics)
        }
        if ($codeBlob -eq [IntPtr]::Zero) { throw 'D3DCompile reported success but returned a null code ID3DBlob.' }
        $dxbcBytes = Get-SharnouD3DBlobBytes -Blob $codeBlob -BlobInterface $api.BlobType
        $container = Get-SharnouShaderContainerInfo -Bytes $dxbcBytes -Profile $profile
        $outputDirectory = [IO.Path]::GetDirectoryName($outputFull)
        if (-not [string]::IsNullOrWhiteSpace($outputDirectory)) { [IO.Directory]::CreateDirectory($outputDirectory) | Out-Null }
        [IO.File]::WriteAllBytes($outputFull,$dxbcBytes)
        $dxc = Resolve-SharnouDxc
        if ($dxc.Available) {
            $dxilPath = [IO.Path]::ChangeExtension($outputFull,'.dxil')
            $dxilTarget = $profile.Replace('_5_0','_6_0')
            $dxil = Invoke-SharnouDxc -DxcPath $dxc.Executable -SourcePath $sourceFull -OutputPath $dxilPath -Target $dxilTarget
        } else {
            $dxil = [pscustomobject]@{Status='DXC_UNAVAILABLE';Detail=$dxc.Status;Path='';Bytes=0;SHA256=''}
        }
        $report = [pscustomobject]@{
            Schema='Sharnou.ShaderCompileReport.v1';Result='PASS'
            Stage=$Stage;EntryPoint='main';Profile=$profile
            SourcePath=$sourceFull;SourceBytes=$hlslBytes.Length;SourceSHA256=(Get-FileHash -LiteralPath $sourceFull -Algorithm SHA256).Hash
            DXBC=[pscustomobject]@{AuthenticD3DCompileOutput=$true;Path=$outputFull;Bytes=$dxbcBytes.Length;SHA256=(Get-FileHash -LiteralPath $outputFull -Algorithm SHA256).Hash;Container=$container}
            DXIL=$dxil;CompilerDiagnostics=$diagnostics
            RuntimeTarget='Windows d3dcompiler_47.dll!D3DCompile'
        }
        $reportPath = $outputFull + '.json'
        [IO.File]::WriteAllText($reportPath,($report | ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
        return $report
    } finally {
        if ($codeBlob -ne [IntPtr]::Zero) { [void][Runtime.InteropServices.Marshal]::Release($codeBlob) }
        if ($errorBlob -ne [IntPtr]::Zero) { [void][Runtime.InteropServices.Marshal]::Release($errorBlob) }
        [Runtime.InteropServices.Marshal]::FreeHGlobal($codeOut)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($errorOut)
        if ($pinned.IsAllocated) { $pinned.Free() }
    }
}

function Get-SharnouHlslCBufferType {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $SourceType)
    switch -CaseSensitive ($SourceType) {
        'Integer' { return [pscustomobject]@{HlslType='int';LayoutType='Integer';Size=4} }
        'Int32' { return [pscustomobject]@{HlslType='int';LayoutType='Int32';Size=4} }
        'UInt32' { return [pscustomobject]@{HlslType='uint';LayoutType='UInt32';Size=4} }
        'Boolean' { return [pscustomobject]@{HlslType='bool';LayoutType='Boolean';Size=4} }
        'Bool' { return [pscustomobject]@{HlslType='bool';LayoutType='Bool';Size=4} }
        'Float32' { return [pscustomobject]@{HlslType='float';LayoutType='Float32';Size=4} }
        'Float' { return [pscustomobject]@{HlslType='float';LayoutType='Float';Size=4} }
        'Vec2' { return [pscustomobject]@{HlslType='float2';LayoutType='Vec2';Size=8} }
        'Vec3' { return [pscustomobject]@{HlslType='float3';LayoutType='Vec3';Size=12} }
        'Vec4' { return [pscustomobject]@{HlslType='float4';LayoutType='Vec4';Size=16} }
        'Mat3' { return [pscustomobject]@{HlslType='float3x3';LayoutType='Mat3';Size=48} }
        'Mat4' { return [pscustomobject]@{HlslType='float4x4';LayoutType='Mat4';Size=64} }
        default { throw ("Sharnou CBuffer source type '{0}' has no verified SM 5.0 HLSL mapping." -f $SourceType) }
    }
}

function Reflect-CBufferLayout {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object[]] $Fields,[ValidateRange(0,13)][int] $RegisterSlot = 0)
    if ($Fields.Count -lt 1 -or $Fields.Count -gt 256) { throw 'CBuffer must contain 1..256 fields.' }
    $sizes = [Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    foreach ($pair in @(
        @('Float',4),@('Float32',4),@('Integer',4),@('Boolean',4),@('Int32',4),@('UInt32',4),@('Bool',4),
        @('Vec2',8),@('Vec3',12),@('Vec4',16),@('Mat3',48),@('Mat4',64)
    )) { $sizes.Add([string]$pair[0],[int]$pair[1]) }
    $placements = [Collections.Generic.List[object]]::new()
    $padding = [Collections.Generic.List[object]]::new()
    $cursor = [long]0
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($field in $Fields) {
        $name = [string]$field.Name
        $type = [string]$field.Type
        $sourceTypeProperty = $field.PSObject.Properties['SourceType']
        $sourceType = if ($null -ne $sourceTypeProperty) { [string]$sourceTypeProperty.Value } else { $type }
        $sourceOffsetProperty = $field.PSObject.Properties['SourceByteOffset']
        $sourceSizeProperty = $field.PSObject.Properties['SourceByteSize']
        $sourceByteOffset = if ($null -ne $sourceOffsetProperty) { [int]$sourceOffsetProperty.Value } else { $null }
        $sourceByteSize = if ($null -ne $sourceSizeProperty) { [int]$sourceSizeProperty.Value } else { $null }
        $hlsl = Get-SharnouHlslCBufferType -SourceType $sourceType
        if (-not $sizes.ContainsKey($type)) { throw ('CBuffer layout type is not supported: ' + $type) }
        $arrayCount = if ($null -eq $field.ArrayCount) { 0 } else { [int]$field.ArrayCount }
        if ([string]::IsNullOrWhiteSpace($name) -or -not $names.Add($name)) {
            throw ('Unsupported, empty, or duplicate CBuffer field name/type: ' + $name + ':' + $type)
        }
        if ($arrayCount -lt 0 -or $arrayCount -gt 65535) { throw ('Invalid CBuffer array length for ' + $name) }
        $baseSize = [long]$sizes[$type]
        $fieldSize = $baseSize
        $aggregate = ($type -ceq 'Mat3' -or $type -ceq 'Mat4')
        $stride = $baseSize
        if ($arrayCount -gt 0) {
            $stride = [long]([Math]::Ceiling($baseSize / 16.0) * 16)
            if ($arrayCount -gt [long]::MaxValue / $stride) { throw ('CBuffer array size overflow for ' + $name) }
            $fieldSize = $stride * $arrayCount
            $aggregate = $true
        }
        $remainder = $cursor % 16
        $placed = $cursor
        if ($aggregate -or $fieldSize -gt 16 -or ($remainder + $fieldSize) -gt 16) {
            $placed = [long]([Math]::Ceiling($cursor / 16.0) * 16)
        }
        if ($placed -gt $cursor) {
            $padding.Add([pscustomobject]@{Offset=[int]$cursor;Size=[int]($placed-$cursor);Reason='register-boundary alignment';BeforeField=$name}) | Out-Null
        }
        $placements.Add([pscustomobject]@{Name=$name;Type=$type;SourceType=$sourceType;HlslType=$hlsl.HlslType;ArrayCount=$arrayCount;ByteOffset=[int]$placed;ByteSize=[int]$fieldSize;ArrayElementStride=[int]$stride;SourceByteOffset=$sourceByteOffset;SourceByteSize=$sourceByteSize}) | Out-Null
        $cursor = $placed + $fieldSize
        if ($cursor -gt 65536) { throw 'CBuffer exceeds the D3D11 64 KiB constant-buffer limit.' }
    }
    $total = [long]([Math]::Ceiling($cursor / 16.0) * 16)
    if ($total -gt $cursor) {
        $padding.Add([pscustomobject]@{Offset=[int]$cursor;Size=[int]($total-$cursor);Reason='final 16-byte size rounding';BeforeField='(end)'}) | Out-Null
    }
    return [pscustomobject]@{
        Schema='Sharnou.CBufferLayout.v1';RegisterSlot=$RegisterSlot
        Fields=@($placements.ToArray());InsertedPadding=@($padding.ToArray())
        RawEndBytes=[int]$cursor;TotalAlignedSizeBytes=[int]$total;D3D11ByteWidth=[int]$total
        D3D11ConstantBufferCompatible=($total -gt 0 -and ($total % 16) -eq 0 -and $total -le 65536)
    }
}

function Get-SharnouD3D11DeviceInterface {
    param([Parameter(Mandatory)][System.Reflection.Emit.ModuleBuilder] $Module)
    $builder = $Module.DefineType('SharnouID3D11Device',[System.Reflection.TypeAttributes]::Public -bor [System.Reflection.TypeAttributes]::Interface -bor [System.Reflection.TypeAttributes]::Abstract)
    $guidCtor = [System.Runtime.InteropServices.GuidAttribute].GetConstructor([type[]]@([String]))
    $builder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($guidCtor,@('DB6F6DDB-AC77-4E88-8253-819DF9BBF140')))
    $comCtor = [System.Runtime.InteropServices.ComImportAttribute].GetConstructor([type[]]@())
    $builder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($comCtor,@()))
    $interfaceCtor = [System.Runtime.InteropServices.InterfaceTypeAttribute].GetConstructor([type[]]@([System.Runtime.InteropServices.ComInterfaceType]))
    $builder.SetCustomAttribute([System.Reflection.Emit.CustomAttributeBuilder]::new($interfaceCtor,@([System.Runtime.InteropServices.ComInterfaceType]::InterfaceIsIUnknown)))
    $attrs = [System.Reflection.MethodAttributes]::Public -bor [System.Reflection.MethodAttributes]::Abstract -bor [System.Reflection.MethodAttributes]::Virtual -bor [System.Reflection.MethodAttributes]::NewSlot -bor [System.Reflection.MethodAttributes]::HideBySig
    $method = $builder.DefineMethod('CreateBuffer',$attrs,[Int32],[type[]]@([IntPtr],[IntPtr],[IntPtr].MakeByRefType()))
    $method.SetImplementationFlags([System.Reflection.MethodImplAttributes]::PreserveSig)
    return $builder.CreateType()
}

function Test-SharnouD3D11WarpCBuffer {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateRange(16,65536)][int] $ByteWidth)
    if (($ByteWidth % 16) -ne 0) { throw 'D3D11 constant-buffer ByteWidth must be a multiple of 16.' }
    if (-not [Environment]::Is64BitProcess) { throw 'WARP constant-buffer validation requires a 64-bit process.' }
    $api = Get-SharnouShaderNativeApi
    $module = $api.Module
    $devicePtrOut = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
    $contextPtrOut = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
    $featurePtr = [Runtime.InteropServices.Marshal]::AllocHGlobal(4)
    $descriptionPtr = [Runtime.InteropServices.Marshal]::AllocHGlobal(24)
    $bufferPtrOut = [Runtime.InteropServices.Marshal]::AllocHGlobal([IntPtr]::Size)
    $devicePtr = [IntPtr]::Zero; $contextPtr = [IntPtr]::Zero; $bufferPtr = [IntPtr]::Zero
    try {
        [Runtime.InteropServices.Marshal]::WriteIntPtr($devicePtrOut,[IntPtr]::Zero)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($contextPtrOut,[IntPtr]::Zero)
        [Runtime.InteropServices.Marshal]::WriteIntPtr($bufferPtrOut,[IntPtr]::Zero)
        [Runtime.InteropServices.Marshal]::WriteInt32($featurePtr,0xB000)
        $hr = [int]$api.CreateDevice.Invoke($null,[object[]]@([IntPtr]::Zero,[UInt32]5,[IntPtr]::Zero,[UInt32]0,$featurePtr,[UInt32]1,[UInt32]7,$devicePtrOut,[IntPtr]::Zero,$contextPtrOut))
        $devicePtr = [Runtime.InteropServices.Marshal]::ReadIntPtr($devicePtrOut)
        $contextPtr = [Runtime.InteropServices.Marshal]::ReadIntPtr($contextPtrOut)
        if ($hr -lt 0 -or $devicePtr -eq [IntPtr]::Zero) {
            $hex = ([BitConverter]::ToUInt32([BitConverter]::GetBytes($hr),0)).ToString('X8')
            throw ('D3D11CreateDevice(D3D_DRIVER_TYPE_WARP) failed: HRESULT=0x' + $hex)
        }
        $desc = [byte[]]::new(24)
        [BitConverter]::GetBytes([UInt32]$ByteWidth).CopyTo($desc,0)
        [BitConverter]::GetBytes([UInt32]0).CopyTo($desc,4)
        [BitConverter]::GetBytes([UInt32]4).CopyTo($desc,8)
        [BitConverter]::GetBytes([UInt32]0).CopyTo($desc,12)
        [BitConverter]::GetBytes([UInt32]0).CopyTo($desc,16)
        [BitConverter]::GetBytes([UInt32]0).CopyTo($desc,20)
        [Runtime.InteropServices.Marshal]::Copy($desc,0,$descriptionPtr,$desc.Length)
        $deviceInterface = $api.DeviceInterface
        if ($null -eq $deviceInterface) {
            $deviceInterface = Get-SharnouD3D11DeviceInterface -Module $module
            $api.DeviceInterface = $deviceInterface
        }
        $device = [Runtime.InteropServices.Marshal]::GetTypedObjectForIUnknown($devicePtr,$deviceInterface)
        try {
            $args = [object[]]@($descriptionPtr,[IntPtr]::Zero,[IntPtr]::Zero)
            $bufferHr = [int]$deviceInterface.GetMethod('CreateBuffer').Invoke($device,$args)
            $bufferPtr = [IntPtr]$args[2]
            if ($bufferHr -lt 0 -or $bufferPtr -eq [IntPtr]::Zero) {
                $hex = ([BitConverter]::ToUInt32([BitConverter]::GetBytes($bufferHr),0)).ToString('X8')
                throw ('ID3D11Device::CreateBuffer(D3D11_BIND_CONSTANT_BUFFER) failed: HRESULT=0x' + $hex + '; ByteWidth=' + $ByteWidth)
            }
        } finally {
            if ([Runtime.InteropServices.Marshal]::IsComObject($device)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($device) }
        }
        return [pscustomobject]@{Result='PASS';DriverType='WARP';FeatureLevel='11_0';ByteWidth=$ByteWidth;BindFlags='D3D11_BIND_CONSTANT_BUFFER';Usage='D3D11_USAGE_DEFAULT';CreatedRealID3D11Buffer=$true}
    } finally {
        if ($bufferPtr -ne [IntPtr]::Zero) { [void][Runtime.InteropServices.Marshal]::Release($bufferPtr) }
        if ($contextPtr -ne [IntPtr]::Zero) { [void][Runtime.InteropServices.Marshal]::Release($contextPtr) }
        if ($devicePtr -ne [IntPtr]::Zero) { [void][Runtime.InteropServices.Marshal]::Release($devicePtr) }
        [Runtime.InteropServices.Marshal]::FreeHGlobal($devicePtrOut)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($contextPtrOut)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($featurePtr)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($descriptionPtr)
        [Runtime.InteropServices.Marshal]::FreeHGlobal($bufferPtrOut)
    }
}

function Invoke-SharnouStage0ShaderCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $SourcePath,
        [Parameter(Mandatory)][string] $OutputPath,
        [Parameter(Mandatory)][ValidateSet('vertex','pixel','compute')][string] $Stage
    )
    $result = Compile-ShaderModule -SourcePath $SourcePath -OutputPath $OutputPath -Stage $Stage
    Write-Host ('DXBC_EMIT_PASS stage=' + $result.Stage + ' profile=' + $result.Profile + ' bytes=' + $result.DXBC.Bytes + ' sha256=' + $result.DXBC.SHA256)
    Write-Host ('DXIL_STATUS ' + $result.DXIL.Status)
    return $result
}
