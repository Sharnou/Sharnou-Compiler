[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Tools\SharnouWin64Abi.psm1') -Force

$script:Passed = 0
$script:Failed = 0
function Assert-Plan {
    param([bool] $Condition, [string] $Name)
    if ($Condition) { $script:Passed++; Write-Host "PASS: $Name" -ForegroundColor Green }
    else { $script:Failed++; Write-Host "FAIL: $Name" -ForegroundColor Red }
}
function New-TestSignature {
    param([string[]] $ParameterTypes, [string] $ReturnType = 'INT32', [bool] $Variadic = $false)
    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i=0; $i -lt $ParameterTypes.Count; $i++) {
        $d = Get-SharnouWin64TypeDescriptor -TypeName $ParameterTypes[$i]
        $parameters.Add([pscustomobject]@{
            Ordinal=$i; Name=("arg{0}" -f $i); CanonicalType=$d.CanonicalType
            TypeDescriptor=$d; AbiClass=$d.AbiClass; WidthBits=$d.WidthBits; Signed=$d.Signed
        })
    }
    $ret = Get-SharnouWin64TypeDescriptor -TypeName $ReturnType
    return [pscustomobject]@{
        Version=1; Architecture='AMD64'; CallingConvention='MicrosoftX64'
        IsVariadic=$Variadic; Parameters=$parameters.ToArray()
        ParameterCount=$parameters.Count; ReturnCanonicalType=$ret.CanonicalType
        ReturnDescriptor=$ret
    }
}
function Assert-Rejected {
    param([scriptblock] $Action, [string] $Name)
    $rejected=$false
    try { & $Action } catch { $rejected=$true }
    Assert-Plan $rejected $Name
}

try {
    $types = @('I8','U8','I16','U16','I32','U32','I64','U64','PVOID','HANDLE')
    $expectedWidths = @(8,8,16,16,32,32,64,64,64,64)
    for($i=0;$i -lt $types.Count;$i++){
        $d=Get-SharnouWin64TypeDescriptor -TypeName $types[$i]
        Assert-Plan ($d.WidthBits -eq $expectedWidths[$i]) ("type width pinned for "+$types[$i])
    }
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'I8').Extension -eq 'SignExtend') 'signed 8-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'I16').Extension -eq 'SignExtend') 'signed 16-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'I32').Extension -eq 'SignExtend') 'signed 32-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'U8').Extension -eq 'ZeroExtend') 'unsigned 8-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'U16').Extension -eq 'ZeroExtend') 'unsigned 16-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'U32').Extension -eq 'ZeroExtend') 'unsigned 32-bit extension classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'I64').Extension -eq 'None') 'signed 64-bit full-width classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'U64').Extension -eq 'None') 'unsigned 64-bit full-width classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'PVOID').AbiClass -eq 'Pointer') 'pointer-sized argument classification'
    Assert-Plan ((Get-SharnouWin64TypeDescriptor -TypeName 'HANDLE').WidthBits -eq 64) 'handle is pointer-sized on AMD64'

    $sig=New-TestSignature -ParameterTypes @('I8','U8','I16','U16','I32','U32','I64','U64','PVOID','HANDLE') -ReturnType 'U32'
    $plan=Get-SharnouWin64CallPlan -Signature $sig -ArgumentCount 10
    Assert-Plan ($plan.Arguments[0].Register -eq 'RCX' -and $plan.Arguments[1].Register -eq 'RDX' -and $plan.Arguments[2].Register -eq 'R8' -and $plan.Arguments[3].Register -eq 'R9') 'first four scalar/pointer parameters use positional Win64 GPRs'
    Assert-Plan ($plan.Arguments[4].StackOffset -eq 0x20 -and $plan.Arguments[9].StackOffset -eq 0x48) 'fifth through tenth parameters use exact caller stack offsets'
    Assert-Plan ($plan.ShadowSpaceBytes -eq 32 -and $plan.FrameSize -eq 0x50 -and $plan.CallSiteAlignment -eq 16) 'home area, stack arguments and call-site alignment are planned'
    Assert-Plan ($plan.ReturnRegister -eq 'RAX' -and $plan.ReturnWidthBits -eq 32 -and -not $plan.ReturnSigned -and $plan.ReturnExtension -eq 'ZeroExtend') 'unsigned return metadata is explicit and targets RAX'

    $signedReturn=Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @() -ReturnType 'I64') -ArgumentCount 0
    Assert-Plan ($signedReturn.ReturnWidthBits -eq 64 -and $signedReturn.ReturnSigned -and $signedReturn.ReturnRegister -eq 'RAX') '64-bit signed return classification'

    $returnCases = @(
        [pscustomobject]@{ Type='I8'; Width=8; Signed=$true; Extension='SignExtend' },
        [pscustomobject]@{ Type='U8'; Width=8; Signed=$false; Extension='ZeroExtend' },
        [pscustomobject]@{ Type='I16'; Width=16; Signed=$true; Extension='SignExtend' },
        [pscustomobject]@{ Type='U16'; Width=16; Signed=$false; Extension='ZeroExtend' },
        [pscustomobject]@{ Type='I32'; Width=32; Signed=$true; Extension='SignExtend' },
        [pscustomobject]@{ Type='U32'; Width=32; Signed=$false; Extension='ZeroExtend' },
        [pscustomobject]@{ Type='I64'; Width=64; Signed=$true; Extension='None' },
        [pscustomobject]@{ Type='U64'; Width=64; Signed=$false; Extension='None' }
    )
    foreach ($returnCase in $returnCases) {
        $returnPlan = Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @() -ReturnType $returnCase.Type) -ArgumentCount 0
        $valid = $returnPlan.ReturnWidthBits -eq $returnCase.Width -and
                 $returnPlan.ReturnSigned -eq $returnCase.Signed -and
                 $returnPlan.ReturnExtension -eq $returnCase.Extension -and
                 $returnPlan.ReturnRegister -eq 'RAX'
        Assert-Plan $valid ("return width, signedness and RAX extension pinned for "+$returnCase.Type)
    }
    $voidReturn=Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @() -ReturnType 'VOID') -ArgumentCount 0
    Assert-Plan ($voidReturn.ReturnClass -eq 'Void' -and $voidReturn.ReturnWidthBits -eq 0) 'void return classification'

    Assert-Rejected { Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @('CALLBACK_PTR')) -ArgumentCount 1 } 'callback/function-pointer parameter rejected'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @('BYTE[16]')) -ArgumentCount 1 } 'aggregate/fixed-array parameter rejected'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @('FLOAT32')) -ArgumentCount 1 } 'floating-point parameter rejected'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @('I32') -Variadic $true) -ArgumentCount 1 } 'variadic signature rejected'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature (New-TestSignature -ParameterTypes @('I32')) -ArgumentCount 2 } 'wrong argument count rejected'
    Assert-Rejected { Get-SharnouWin64TypeDescriptor -TypeName 'UNKNOWN_NATIVE_TYPE' } 'unknown type rejected'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature ([pscustomobject]@{Version=1;Architecture='ARM64';CallingConvention='MicrosoftX64';IsVariadic=$false;Parameters=@();ParameterCount=0;ReturnCanonicalType='I32'}) -ArgumentCount 0 } 'wrong architecture rejected'

    $i32Parameter = (New-TestSignature -ParameterTypes @('I32')).Parameters[0]
    $u32Parameter = (New-TestSignature -ParameterTypes @('U32')).Parameters[0]
    $pointerParameter = (New-TestSignature -ParameterTypes @('PVOID')).Parameters[0]
    $callbackParameter = (New-TestSignature -ParameterTypes @('LPTHREAD_START_ROUTINE')).Parameters[0]
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $i32Parameter -Descriptor @{Kind='Immediate';Value=-123})) 'signed scalar immediate descriptor accepted'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $u32Parameter -Descriptor @{Kind='Immediate';Value=4294967285})) 'unsigned DWORD pseudo-handle bit pattern accepted'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='Null'})) 'NULL accepted for pointer parameter'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='FrameAddress';SlotPosition=128})) 'frame address accepted for pointer parameter'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='FrameQword';SlotPosition=128})) 'full-width pointer loaded from a frame slot'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $u32Parameter -Descriptor @{Kind='FrameDword';SlotPosition=128})) 'DWORD loaded from a frame slot'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='DataAddress';DataItem=[pscustomobject]@{Offset=0}})) 'data address accepted for pointer parameter'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $callbackParameter -Descriptor @{Kind='CodeAddress';Label='__sharnou_worker'})) 'reviewed callback entry accepted as code address'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i32Parameter -Descriptor @{Kind='Null'} } 'NULL rejected for scalar parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='Immediate';Value=1} } 'integer immediate rejected for pointer parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i32Parameter -Descriptor @{Kind='FrameAddress';SlotPosition=128} } 'address descriptor rejected for scalar parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i32Parameter -Descriptor @{Kind='DataAddress';DataItem=[pscustomobject]@{Offset=0}} } 'data address rejected for scalar parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='CodeAddress';Label='__sharnou_worker'} } 'arbitrary code address rejected for generic pointer parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $pointerParameter -Descriptor @{Kind='FrameDword';SlotPosition=128} } 'DWORD frame load rejected for pointer parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i32Parameter -Descriptor @{Kind='FrameQword';SlotPosition=128} } 'QWORD frame load rejected for 32-bit scalar parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $callbackParameter -Descriptor @{Kind='CodeAddress';Label='unreviewed_callback'} } 'unreviewed code callback rejected'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $u32Parameter -Descriptor @{Kind='Immediate';Value=-11} } 'negative value rejected for unsigned DWORD parameter'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $u32Parameter -Descriptor @{Kind='Immediate';Value=4294967296} } 'overflow rejected for unsigned DWORD parameter'

    # Full-width unsigned and signed immediate boundaries must survive validation
    # and serialize as exact little-endian bit patterns.
    $u64Parameter = (New-TestSignature -ParameterTypes @('U64')).Parameters[0]
    $i64Parameter = (New-TestSignature -ParameterTypes @('I64')).Parameters[0]
    $u64HighBit = [UInt64]::Parse('9223372036854775808',[Globalization.CultureInfo]::InvariantCulture)
    $u64Maximum = [UInt64]::MaxValue
    $u64ImmediateCases = @(
        [pscustomobject]@{ Name='U64 zero'; Value=[UInt64]0; Hex='0000000000000000' },
        [pscustomobject]@{ Name='U64 Int64 maximum'; Value=[UInt64][Int64]::MaxValue; Hex='ffffffffffffff7f' },
        [pscustomobject]@{ Name='U64 high bit only'; Value=$u64HighBit; Hex='0000000000000080' },
        [pscustomobject]@{ Name='U64 maximum'; Value=$u64Maximum; Hex='ffffffffffffffff' }
    )
    foreach ($case in $u64ImmediateCases) {
        $descriptor = @{Kind='Immediate';Value=$case.Value}
        Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $u64Parameter -Descriptor $descriptor)) ($case.Name+' accepted')
        $bytes = [byte[]](Convert-SharnouWin64ImmediateToBytes -Parameter $u64Parameter -Descriptor $descriptor)
        $hex = ([BitConverter]::ToString($bytes)).Replace('-','').ToLowerInvariant()
        Assert-Plan ($hex -ceq $case.Hex) ($case.Name+' exact eight-byte little-endian encoding')
    }
    $signedImmediateCases = @(
        [pscustomobject]@{ Name='I64 minimum'; Value=[Int64]::MinValue; Hex='0000000000000080' },
        [pscustomobject]@{ Name='I64 maximum'; Value=[Int64]::MaxValue; Hex='ffffffffffffff7f' }
    )
    foreach ($case in $signedImmediateCases) {
        $descriptor = @{Kind='Immediate';Value=$case.Value}
        Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $i64Parameter -Descriptor $descriptor)) ($case.Name+' accepted')
        $bytes = [byte[]](Convert-SharnouWin64ImmediateToBytes -Parameter $i64Parameter -Descriptor $descriptor)
        $hex = ([BitConverter]::ToString($bytes)).Replace('-','').ToLowerInvariant()
        Assert-Plan ($hex -ceq $case.Hex) ($case.Name+' exact eight-byte two-complement encoding')
    }
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $u64Parameter -Descriptor @{Kind='Immediate';Value=([Int64]-1)} } 'negative signed input rejected for U64'
    Assert-Rejected { Convert-SharnouWin64ImmediateToBytes -Parameter $u64Parameter -Descriptor @{Kind='Immediate';Value=([Decimal]1)} } 'non-integral runtime type rejected for U64 immediate'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i64Parameter -Descriptor @{Kind='Immediate';Value=$u64Maximum} } 'UInt64 above signed range rejected for I64'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $u32Parameter -Descriptor @{Kind='Immediate';Value=([Int64]-1)} } 'negative input rejected for U32'

    $u8Parameter = (New-TestSignature -ParameterTypes @('U8')).Parameters[0]
    $i8Parameter = (New-TestSignature -ParameterTypes @('I8')).Parameters[0]
    $u8Descriptor = @{Kind='Immediate';Value=([UInt64]255)}
    $u8Bytes = [byte[]](Convert-SharnouWin64ImmediateToBytes -Parameter $u8Parameter -Descriptor $u8Descriptor)
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $u8Parameter -Descriptor $u8Descriptor)) 'U8 maximum accepted'
    Assert-Plan (([BitConverter]::ToString($u8Bytes)).Replace('-','').ToLowerInvariant() -ceq 'ff00000000000000') 'U8 maximum zero-extended to the 64-bit argument bit pattern'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $u8Parameter -Descriptor @{Kind='Immediate';Value=([UInt64]256)} } 'U8 value above maximum rejected'
    Assert-Plan ([bool](Assert-SharnouWin64ArgumentDescriptor -Parameter $i8Parameter -Descriptor @{Kind='Immediate';Value=([Int64]-128)})) 'I8 minimum accepted'
    Assert-Rejected { Assert-SharnouWin64ArgumentDescriptor -Parameter $i8Parameter -Descriptor @{Kind='Immediate';Value=([Int64]128)} } 'I8 value above signed maximum rejected'
    $u32MaxDescriptor = @{Kind='Immediate';Value=([UInt64]4294967295)}
    $u32MaxBytes = [byte[]](Convert-SharnouWin64ImmediateToBytes -Parameter $u32Parameter -Descriptor $u32MaxDescriptor)
    Assert-Plan (([BitConverter]::ToString($u32MaxBytes)).Replace('-','').ToLowerInvariant() -ceq 'ffffffff00000000') 'U32 maximum zero-extended to the 64-bit argument bit pattern'

    Write-Host ''
    Write-Host ("Win64 typed ABI planner: {0} passed, {1} failed, {2} total." -f $script:Passed,$script:Failed,($script:Passed+$script:Failed))
    if($script:Failed -ne 0){ exit 1 }
}
catch {
    Write-Host "Win64 typed ABI planner: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
