Set-StrictMode -Version Latest
function Get-SharnouWin64TypeDescriptor {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string] $TypeName)
    $name = $TypeName.ToUpperInvariant()
    switch ($name) {
        'I8' { $size=1; $signed=$true; break }
        'U8' { $size=1; $signed=$false; break }
        'I16' { $size=2; $signed=$true; break }
        'U16' { $size=2; $signed=$false; break }
        'I32' { $size=4; $signed=$true; break }
        'INT32' { $size=4; $signed=$true; break }
        'U32' { $size=4; $signed=$false; break }
        'I64' { $size=8; $signed=$true; break }
        'U64' { $size=8; $signed=$false; break }
        'VOID' { return [pscustomobject]@{Name=$TypeName;CanonicalType=$name;Kind='Void';AbiClass='Void';WidthBits=0;Signed=$false;Extension='None';Supported=$true} }
        { $_ -in @('PVOID','HANDLE','LPTHREAD_START_ROUTINE') } { return [pscustomobject]@{Name=$TypeName;CanonicalType=$name;Kind='Pointer';AbiClass='Pointer';WidthBits=64;Signed=$false;Extension='None';Supported=$true} }
        default { $size=0; $signed=$false }
    }
    if ($size -eq 0) { throw "Unknown Win64 ABI type '$TypeName'." }
    $width=$size*8
    $extension=if($size -eq 8){'None'}elseif($signed){'SignExtend'}else{'ZeroExtend'}
    return [pscustomobject]@{Name=$TypeName;CanonicalType=$name;Kind='Scalar';AbiClass='Integer';WidthBits=$width;Signed=$signed;Extension=$extension;Supported=$true}
}
function Get-SharnouWin64CallPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Signature,[Parameter(Mandatory=$true)][int]$ArgumentCount)
    if($Signature.Version -ne 1 -or $Signature.Architecture -cne 'AMD64' -or $Signature.CallingConvention -cne 'MicrosoftX64' -or $Signature.IsVariadic -ne $false){throw 'Unsupported or malformed Win64 signature; only version-1 non-variadic AMD64 MicrosoftX64 signatures are accepted.'}
    if($ArgumentCount -lt 0 -or $ArgumentCount -gt 16 -or $ArgumentCount -ne [int]$Signature.ParameterCount -or @($Signature.Parameters).Count -ne $ArgumentCount){throw "Win64 argument count mismatch or limit exceeded (received $ArgumentCount)."}
    $ret=$Signature.ReturnDescriptor
    if($null -eq $ret){$ret=Get-SharnouWin64TypeDescriptor -TypeName ([string]$Signature.ReturnCanonicalType)}
    if(-not $ret.Supported -or $ret.AbiClass -notin @('Void','Integer','Pointer')){throw "Unsupported Win64 return class '$($ret.Kind)'."}
    $registers=@('RCX','RDX','R8','R9');$placements=[System.Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $ArgumentCount;$i++){
        $parameter=$Signature.Parameters[$i];$d=$parameter.TypeDescriptor
        if($null -eq $d){$d=Get-SharnouWin64TypeDescriptor -TypeName ([string]$parameter.CanonicalType)}
        if(-not $d.Supported -or $d.AbiClass -notin @('Integer','Pointer')){throw "Unsupported Win64 parameter type '$($d.Name)'."}
        if($parameter.Ordinal -ne $i){throw "Win64 parameter ordinal mismatch at index $i."}
        if($null -ne $parameter.PSObject.Properties['AbiClass'] -and $parameter.AbiClass -cne $d.AbiClass){throw "Win64 ABI class mismatch at parameter $i."}
        if($null -ne $parameter.PSObject.Properties['WidthBits'] -and [int]$parameter.WidthBits -ne [int]$d.WidthBits){throw "Win64 width mismatch at parameter $i."}
        if($null -ne $parameter.PSObject.Properties['Signed'] -and [bool]$parameter.Signed -ne [bool]$d.Signed){throw "Win64 signedness mismatch at parameter $i."}
        if($i -lt 4){$placements.Add([pscustomobject]@{Ordinal=$i;Name=[string]$parameter.Name;CanonicalType=$d.CanonicalType;AbiClass=$d.AbiClass;WidthBits=$d.WidthBits;Signed=$d.Signed;Extension=$d.Extension;Location='Register';Register=$registers[$i];StackOffset=-1})}
        else{$placements.Add([pscustomobject]@{Ordinal=$i;Name=[string]$parameter.Name;CanonicalType=$d.CanonicalType;AbiClass=$d.AbiClass;WidthBits=$d.WidthBits;Signed=$d.Signed;Extension=$d.Extension;Location='Stack';Register='';StackOffset=(0x20+(($i-4)*8))})}
    }
    $stackCount=[Math]::Max(0,$ArgumentCount-4);$frameBytes=[long]0x20+([long]$stackCount*8)
    if($frameBytes -gt [int]::MaxValue){throw 'Win64 outgoing frame arithmetic overflow.'}
    $frameSize=[int]([Math]::Ceiling([double]$frameBytes/16.0)*16)
    if($frameSize -lt 0x20 -or ($frameSize%16) -ne 0){throw 'Win64 outgoing frame alignment invariant failed.'}
    return [pscustomobject]@{Version=1;CallingConvention='MicrosoftX64';ArgumentCount=$ArgumentCount;Arguments=$placements.ToArray();ShadowSpaceBytes=0x20;StackArgumentCount=$stackCount;StackArgumentBytes=($stackCount*8);FrameSize=$frameSize;TotalStackDeltaBytes=$frameSize;CallSiteAlignment=16;ReturnType=$ret.CanonicalType;ReturnClass=$ret.AbiClass;ReturnWidthBits=$ret.WidthBits;ReturnSigned=$ret.Signed;ReturnExtension=$ret.Extension;ReturnRegister='RAX'}
}
function Assert-SharnouWin64ArgumentDescriptor {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object]$Parameter,[Parameter(Mandatory=$true)][object]$Descriptor)
    $d=$Parameter.TypeDescriptor
    if($null -eq $d){$d=Get-SharnouWin64TypeDescriptor -TypeName ([string]$Parameter.CanonicalType)}
    if(-not $d.Supported -or $d.AbiClass -notin @('Integer','Pointer')){throw "Unsupported ABI class '$($d.AbiClass)'."}
    $kind=[string]$Descriptor.Kind
    switch($kind){
        'Immediate' {
            if($d.AbiClass -ne 'Integer'){throw 'Immediate constants cannot represent pointer/handle parameters.'}
            $value=[Int64]$Descriptor.Value;$width=[int]$d.WidthBits
            if($d.Signed -and $width -lt 64){$min=-([Int64][Math]::Pow(2,($width-1)));$max=([Int64][Math]::Pow(2,($width-1)))-1;if($value -lt $min -or $value -gt $max){throw 'Signed immediate is out of range.'}}
            elseif(-not $d.Signed){if($value -lt 0){throw 'Negative immediate is not valid for an unsigned parameter.'};if($width -lt 64){$max=([UInt64]([Math]::Pow(2,$width)))-1;if([UInt64]$value -gt $max){throw 'Unsigned immediate is out of range.'}}}
        }
        'Null' {if($d.AbiClass -ne 'Pointer'){throw 'NULL is valid only for pointer/handle parameters.'}}
        'FrameAddress' {if($d.AbiClass -ne 'Pointer'){throw 'FrameAddress is valid only for pointer/handle parameters.'}}
        'DataAddress' {if($d.AbiClass -ne 'Pointer'){throw 'DataAddress is valid only for pointer/handle parameters.'}}
        'FrameQword' {if($d.AbiClass -eq 'Integer' -and $d.WidthBits -ne 64){throw 'FrameQword requires a 64-bit integer or pointer parameter.'}}
        'FrameDword' {if($d.AbiClass -ne 'Integer' -or $d.WidthBits -gt 32){throw 'FrameDword requires an integer scalar of at most 32 bits.'}}
        'CodeAddress' {if($d.AbiClass -ne 'Pointer' -or $d.CanonicalType -cne 'LPTHREAD_START_ROUTINE'){throw 'CodeAddress is restricted to LPTHREAD_START_ROUTINE.'};if([string]$Descriptor.Label -cne '__sharnou_worker'){throw 'CodeAddress is restricted to __sharnou_worker.'}}
        default {throw "Unsupported native argument descriptor kind '$kind'."}
    }
    return $true
}
Export-ModuleMember -Function Get-SharnouWin64TypeDescriptor, Get-SharnouWin64CallPlan, Assert-SharnouWin64ArgumentDescriptor
