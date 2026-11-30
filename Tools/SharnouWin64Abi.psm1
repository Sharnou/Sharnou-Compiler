Set-StrictMode -Version Latest

function Get-SharnouWin64TypeDescriptor {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string] $TypeName,
        [Parameter()][object] $TypeDefinition = $null
    )

    $name = $TypeName.ToUpperInvariant()
    if ($null -ne $TypeDefinition) {
        $kind = [string]$TypeDefinition.kind
        switch ($kind) {
            'void' {
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Void'; AbiClass='Void'; WidthBits=0; Signed=$false; Extension='None'; Supported=$true }
            }
            'scalar' {
                $size = [int]$TypeDefinition.size
                if ($size -notin @(1,2,4,8)) {
                    throw "Unsupported scalar width for Win64 ABI type '$TypeName': $size bytes."
                }
                $signed = [bool]$TypeDefinition.signed
                $width = $size * 8
                $extension = if ($size -eq 8) { 'None' } elseif ($signed) { 'SignExtend' } else { 'ZeroExtend' }
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Scalar'; AbiClass='Integer'; WidthBits=$width; Signed=$signed; Extension=$extension; Supported=$true }
            }
            { $_ -in @('pointer','handle') } {
                if ([int]$TypeDefinition.size -ne 8 -or [int]$TypeDefinition.alignment -ne 8) {
                    throw "Win64 pointer/handle type '$TypeName' must be eight bytes with eight-byte alignment."
                }
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind=([string]$kind); AbiClass='Pointer'; WidthBits=64; Signed=$false; Extension='None'; Supported=$true }
            }
            'callback' {
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Callback'; AbiClass='Unsupported'; WidthBits=64; Signed=$false; Extension='Rejected'; Supported=$false }
            }
            'fixed_array' {
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Aggregate'; AbiClass='Unsupported'; WidthBits=([int]$TypeDefinition.size * 8); Signed=$false; Extension='Rejected'; Supported=$false }
            }
            default {
                return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Unsupported'; AbiClass='Unsupported'; WidthBits=0; Signed=$false; Extension='Rejected'; Supported=$false }
            }
        }
    }

    switch ($name) {
        'I8'  { $size=1; $signed=$true }
        'U8'  { $size=1; $signed=$false }
        'I16' { $size=2; $signed=$true }
        'U16' { $size=2; $signed=$false }
        'I32' { $size=4; $signed=$true }
        'U32' { $size=4; $signed=$false }
        'I64' { $size=8; $signed=$true }
        'U64' { $size=8; $signed=$false }
        'INT8' { $size=1; $signed=$true }
        'CHAR' { $size=1; $signed=$true }
        'BYTE' { $size=1; $signed=$false }
        'UINT8' { $size=1; $signed=$false }
        'INT16' { $size=2; $signed=$true }
        'SHORT' { $size=2; $signed=$true }
        'WORD' { $size=2; $signed=$false }
        'USHORT' { $size=2; $signed=$false }
        'WCHAR' { $size=2; $signed=$false }
        'WVERSION' { $size=2; $signed=$false }
        'UINT16' { $size=2; $signed=$false }
        'INT32' { $size=4; $signed=$true }
        'LONG' { $size=4; $signed=$true }
        'SECURITY_STATUS' { $size=4; $signed=$true }
        'BOOL' { $size=4; $signed=$true }
        'DWORD' { $size=4; $signed=$false }
        'ULONG' { $size=4; $signed=$false }
        'UINT' { $size=4; $signed=$false }
        'ALG_ID' { $size=4; $signed=$false }
        'UINT32' { $size=4; $signed=$false }
        'INT64' { $size=8; $signed=$true }
        'LONGLONG' { $size=8; $signed=$true }
        'UINT64' { $size=8; $signed=$false }
        'DWORD64' { $size=8; $signed=$false }
        'SIZE_T' { $size=8; $signed=$false }
        'ULONG_PTR' { $size=8; $signed=$false }
        'SOCKET' { return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Handle'; AbiClass='Pointer'; WidthBits=64; Signed=$false; Extension='None'; Supported=$true } }
        { $_ -in @('HANDLE','HCERTSTORE') } { return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Handle'; AbiClass='Pointer'; WidthBits=64; Signed=$false; Extension='None'; Supported=$true } }
        { $_ -in @('PVOID','PCWSTR','PWSTR','PADDRINFOW','PADDRINFOW_PTR','PSOCKADDR','PINT32','PULONG','PBYTE','PSEC_HANDLE','PSEC_BUFFER_DESC','PTIMESTAMP','PCERT_CONTEXT','PCERT_CHAIN_PARA','PCERT_CHAIN_CONTEXT','PCCERT_CHAIN_CONTEXT_PTR','PVOID_PTR','PCRED_HANDLE','LPWSADATA','SEC_WCHAR_PTR','PCHAIN_POLICY_PARA','PCHAIN_POLICY_STATUS','PCSTR','PUNICODE_STRING','PTLS_PARAMETERS','PSCH_CREDENTIALS','PSEC_BUFFER','PSTREAM_SIZES','LPCSTR','LPSTR','LPCWSTR','LPVOID','LPCVOID','LPBYTE','LPDWORD','LPMSG','LPSECURITY_ATTRIBUTES','LPOVERLAPPED','HWND','HMODULE','HINSTANCE','HMENU','REFIID','LARGE_INTEGER_PTR','LPTHREAD_START_ROUTINE','PLARGE_INTEGER','PD3D_FEATURE_LEVEL','PDXGI_SWAP_CHAIN_DESC','PPDXGI_SWAP_CHAIN','PPD3D11_DEVICE','PPD3D11_DEVICE_CONTEXT','PCONTEXT','PDWORD64','PUNWIND_HISTORY_TABLE','PRUNTIME_FUNCTION','PKNONVOLATILE_CONTEXT_POINTERS','PEXCEPTION_ROUTINE') } {
            return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Pointer'; AbiClass='Pointer'; WidthBits=64; Signed=$false; Extension='None'; Supported=$true }
        }
        'VOID' { return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Void'; AbiClass='Void'; WidthBits=0; Signed=$false; Extension='None'; Supported=$true } }
        'CALLBACK_PTR' { return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Callback'; AbiClass='Unsupported'; WidthBits=64; Signed=$false; Extension='Rejected'; Supported=$false } }
        default { throw "Unknown Win64 ABI type '$TypeName'." }
    }

    $width = $size * 8
    $extension = if ($size -eq 8) { 'None' } elseif ($signed) { 'SignExtend' } else { 'ZeroExtend' }
    return [pscustomobject]@{ Name=$TypeName; CanonicalType=$name; Kind='Scalar'; AbiClass='Integer'; WidthBits=$width; Signed=$signed; Extension=$extension; Supported=$true }
}

function Get-SharnouWin64CallPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object] $Signature,
        [Parameter(Mandatory = $true)][int] $ArgumentCount
    )

    if ($Signature.Version -ne 1 -or $Signature.Architecture -cne 'AMD64' -or
        $Signature.CallingConvention -cne 'MicrosoftX64' -or $Signature.IsVariadic -ne $false) {
        throw 'Unsupported or malformed Win64 signature; only version-1 non-variadic AMD64 MicrosoftX64 signatures are accepted.'
    }
    if ($ArgumentCount -lt 0 -or $ArgumentCount -gt 16 -or
        $ArgumentCount -ne [int]$Signature.ParameterCount -or
        @($Signature.Parameters).Count -ne $ArgumentCount) {
        throw "Win64 argument count mismatch or limit exceeded (received $ArgumentCount)."
    }

    $returnDescriptor = $null
    if ($null -ne $Signature.PSObject.Properties['ReturnDescriptor']) {
        $returnDescriptor = $Signature.ReturnDescriptor
    }
    if ($null -eq $returnDescriptor) {
        $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Signature.ReturnCanonicalType)
    }
    if (-not $returnDescriptor.Supported -or
        $returnDescriptor.AbiClass -notin @('Void','Integer','Pointer')) {
        throw "Unsupported Win64 return class '$($returnDescriptor.Kind)' for type '$($returnDescriptor.Name)'."
    }

    $registers = @('RCX','RDX','R8','R9')
    $placements = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $ArgumentCount; $i++) {
        $parameter = $Signature.Parameters[$i]
        $descriptor = $null
        if ($null -ne $parameter.PSObject.Properties['TypeDescriptor']) {
            $descriptor = $parameter.TypeDescriptor
        }
        if ($null -eq $descriptor) {
            $descriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$parameter.CanonicalType)
        }
        if (-not $descriptor.Supported -or $descriptor.AbiClass -notin @('Integer','Pointer')) {
            throw "Unsupported Win64 parameter type '$($descriptor.Name)' at ordinal $i; callbacks, aggregates, vectors and floating-point classes are not enabled."
        }
        if ($parameter.Ordinal -ne $i) { throw "Win64 parameter ordinal mismatch at index $i." }
        if ($null -ne $parameter.AbiClass -and $parameter.AbiClass -cne $descriptor.AbiClass) { throw "Win64 ABI class mismatch at parameter $i." }
        if ($null -ne $parameter.WidthBits -and [int]$parameter.WidthBits -ne [int]$descriptor.WidthBits) { throw "Win64 width mismatch at parameter $i." }
        if ($null -ne $parameter.Signed -and [bool]$parameter.Signed -ne [bool]$descriptor.Signed) { throw "Win64 signedness mismatch at parameter $i." }

        if ($i -lt 4) {
            $placements.Add([pscustomobject]@{
                Ordinal=$i; Name=[string]$parameter.Name; CanonicalType=$descriptor.CanonicalType
                AbiClass=$descriptor.AbiClass; WidthBits=$descriptor.WidthBits; Signed=$descriptor.Signed
                Extension=$descriptor.Extension; Location='Register'; Register=$registers[$i]; StackOffset=-1
            })
        } else {
            $placements.Add([pscustomobject]@{
                Ordinal=$i; Name=[string]$parameter.Name; CanonicalType=$descriptor.CanonicalType
                AbiClass=$descriptor.AbiClass; WidthBits=$descriptor.WidthBits; Signed=$descriptor.Signed
                Extension=$descriptor.Extension; Location='Stack'; Register=''
                StackOffset=(0x20 + (($i - 4) * 8))
            })
        }
    }

    $stackCount = [Math]::Max(0,$ArgumentCount - 4)
    $frameBytes = [long]0x20 + ([long]$stackCount * 8)
    if ($frameBytes -gt [int]::MaxValue) { throw 'Win64 outgoing frame arithmetic overflow.' }
    $frameSize = [int]([Math]::Ceiling([double]$frameBytes / 16.0) * 16)
    if ($frameSize -lt 0x20 -or ($frameSize % 16) -ne 0) { throw 'Win64 outgoing frame alignment invariant failed.' }

    return [pscustomobject]@{
        Version=1; CallingConvention='MicrosoftX64'; ArgumentCount=$ArgumentCount
        Arguments=$placements.ToArray(); ShadowSpaceBytes=0x20
        StackArgumentCount=$stackCount; StackArgumentBytes=($stackCount * 8)
        FrameSize=$frameSize; CallSiteAlignment=16
        ReturnType=$returnDescriptor.CanonicalType; ReturnClass=$returnDescriptor.AbiClass
        ReturnWidthBits=$returnDescriptor.WidthBits; ReturnSigned=$returnDescriptor.Signed
        ReturnExtension=$returnDescriptor.Extension; ReturnRegister='RAX'
    }
}

function Get-SharnouWin64ImmediateValue {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object] $Parameter,
        [Parameter(Mandatory = $true)][object] $Descriptor
    )

    $typeDescriptor = $null
    if ($null -ne $Parameter.PSObject.Properties['TypeDescriptor']) {
        $typeDescriptor = $Parameter.TypeDescriptor
    }
    if ($null -eq $typeDescriptor) {
        $typeDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Parameter.CanonicalType)
    }
    if (-not $typeDescriptor.Supported -or $typeDescriptor.AbiClass -ne 'Integer') {
        throw "Immediate constants require a supported integer ABI type, not '$($typeDescriptor.AbiClass)'."
    }
    if ($null -eq $Descriptor.Value) {
        throw "Immediate value for '$($Parameter.CanonicalType)' cannot be null."
    }

    $runtimeType = $Descriptor.Value.GetType().FullName
    $integralTypes = @(
        'System.SByte','System.Byte','System.Int16','System.UInt16',
        'System.Int32','System.UInt32','System.Int64','System.UInt64'
    )
    if ($integralTypes -notcontains $runtimeType) {
        throw "Immediate value for '$($Parameter.CanonicalType)' must be an integral scalar; received '$runtimeType'."
    }
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $style = [Globalization.NumberStyles]::Integer
    $text = $Descriptor.Value.ToString($culture)
    $width = [int]$typeDescriptor.WidthBits

    if ($typeDescriptor.Signed) {
        [Int64]$signedValue = 0
        if (-not [Int64]::TryParse($text,$style,$culture,[ref]$signedValue)) {
            throw "Immediate '$text' is outside the signed 64-bit range for '$($Parameter.CanonicalType)'."
        }
        if ($width -lt 64) {
            switch ($width) {
                8  { $minimum=[Int64]-128; $maximum=[Int64]127 }
                16 { $minimum=[Int64]-32768; $maximum=[Int64]32767 }
                32 { $minimum=[Int64]-2147483648; $maximum=[Int64]2147483647 }
                default { throw "Unsupported signed immediate width $width for '$($Parameter.CanonicalType)'." }
            }
            if ($signedValue -lt $minimum -or $signedValue -gt $maximum) {
                throw "Immediate $text is outside signed $width-bit range for '$($Parameter.CanonicalType)'."
            }
        }
        return $signedValue
    }

    [UInt64]$unsignedValue = 0
    if (-not [UInt64]::TryParse($text,$style,$culture,[ref]$unsignedValue)) {
        throw "Immediate '$text' is outside the unsigned 64-bit range for '$($Parameter.CanonicalType)'."
    }
    if ($width -lt 64) {
        switch ($width) {
            8  { [UInt64]$maximum = 255 }
            16 { [UInt64]$maximum = 65535 }
            32 { [UInt64]$maximum = 4294967295 }
            default { throw "Unsupported unsigned immediate width $width for '$($Parameter.CanonicalType)'." }
        }
        if ($unsignedValue -gt $maximum) {
            throw "Immediate $text is outside unsigned $width-bit range for '$($Parameter.CanonicalType)'."
        }
    }
    return $unsignedValue
}

function Convert-SharnouWin64ImmediateToBytes {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object] $Parameter,
        [Parameter(Mandatory = $true)][object] $Descriptor
    )
    $value = Get-SharnouWin64ImmediateValue -Parameter $Parameter -Descriptor $Descriptor
    $typeDescriptor = $null
    if ($null -ne $Parameter.PSObject.Properties['TypeDescriptor']) {
        $typeDescriptor = $Parameter.TypeDescriptor
    }
    if ($null -eq $typeDescriptor) {
        $typeDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Parameter.CanonicalType)
    }
    if ($typeDescriptor.Signed) {
        return [BitConverter]::GetBytes([Int64]$value)
    }
    return [BitConverter]::GetBytes([UInt64]$value)
}

function Assert-SharnouWin64ArgumentDescriptor {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object] $Parameter,
        [Parameter(Mandatory = $true)][object] $Descriptor
    )

    $typeDescriptor = $null
    if ($null -ne $Parameter.PSObject.Properties['TypeDescriptor']) {
        $typeDescriptor = $Parameter.TypeDescriptor
    }
    if ($null -eq $typeDescriptor) {
        $typeDescriptor = Get-SharnouWin64TypeDescriptor -TypeName ([string]$Parameter.CanonicalType)
    }
    if (-not $typeDescriptor.Supported -or $typeDescriptor.AbiClass -notin @('Integer','Pointer')) {
        throw "Unsupported ABI class '$($typeDescriptor.AbiClass)' for parameter '$($Parameter.Name)'."
    }

    $kind = [string]$Descriptor.Kind
    switch ($kind) {
        'Immediate' {
            if ($typeDescriptor.AbiClass -ne 'Integer') {
                throw "Immediate constants cannot represent native pointer/handle parameter '$($Parameter.CanonicalType)'."
            }
            $null = Get-SharnouWin64ImmediateValue -Parameter $Parameter -Descriptor $Descriptor
        }
        'Null' {
            if ($typeDescriptor.AbiClass -ne 'Pointer') {
                throw "NULL is valid only for pointer/handle parameters, not '$($Parameter.CanonicalType)'."
            }
        }
        'FrameAddress' {
            if ($typeDescriptor.AbiClass -ne 'Pointer') {
                throw "FrameAddress is valid only for pointer/handle parameters, not '$($Parameter.CanonicalType)'."
            }
        }
        'DataAddress' {
            if ($typeDescriptor.AbiClass -ne 'Pointer') {
                throw "DataAddress is valid only for pointer/handle parameters, not '$($Parameter.CanonicalType)'."
            }
        }
        'FrameQword' {
            if ($typeDescriptor.AbiClass -eq 'Integer' -and $typeDescriptor.WidthBits -ne 64) {
                throw "FrameQword cannot supply $($typeDescriptor.WidthBits)-bit scalar '$($Parameter.CanonicalType)'."
            }
        }
        'FrameDword' {
            if ($typeDescriptor.AbiClass -ne 'Integer' -or $typeDescriptor.WidthBits -gt 32) {
                throw "FrameDword requires an integer scalar of at most 32 bits, not '$($Parameter.CanonicalType)'."
            }
        }
        'CodeAddress' {
            if ($typeDescriptor.AbiClass -ne 'Pointer' -or $typeDescriptor.CanonicalType -cne 'LPTHREAD_START_ROUTINE') {
                throw "CodeAddress is restricted to the compiler-owned LPTHREAD_START_ROUTINE callback, not '$($Parameter.CanonicalType)'."
            }
            if ([string]$Descriptor.Label -cne '__sharnou_worker') {
                throw 'CodeAddress is restricted to the reviewed compiler-owned __sharnou_worker entry point.'
            }
        }
        default {
            throw "Unsupported native argument descriptor kind '$kind'."
        }
    }
    return $true
}

Export-ModuleMember -Function Get-SharnouWin64TypeDescriptor, Get-SharnouWin64CallPlan, Assert-SharnouWin64ArgumentDescriptor, Convert-SharnouWin64ImmediateToBytes
