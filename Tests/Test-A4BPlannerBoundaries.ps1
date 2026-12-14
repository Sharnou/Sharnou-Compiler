[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\Tools\SharnouWin64Abi.psm1') -Force

$script:Passed = 0
$script:Failed = 0

function Assert-Plan {
    param([bool] $Condition, [string] $Name)
    if ($Condition) {
        $script:Passed++
        Write-Host "PASS: $Name" -ForegroundColor Green
    } else {
        $script:Failed++
        Write-Host "FAIL: $Name" -ForegroundColor Red
    }
}

function New-BoundarySignature {
    param([int] $ArgumentCount)
    $types = @('I32', 'U32', 'HANDLE', 'I64')
    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $ArgumentCount; $i++) {
        $typeName = $types[$i % $types.Count]
        $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $typeName
        $parameters.Add([pscustomobject]@{
            Ordinal = $i
            Name = "arg$i"
            CanonicalType = $descriptor.CanonicalType
            TypeDescriptor = $descriptor
            AbiClass = $descriptor.AbiClass
            WidthBits = $descriptor.WidthBits
            Signed = $descriptor.Signed
        })
    }
    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName 'U32'
    return [pscustomobject]@{
        Version = 1
        Architecture = 'AMD64'
        CallingConvention = 'MicrosoftX64'
        IsVariadic = $false
        Parameters = $parameters.ToArray()
        ParameterCount = $ArgumentCount
        ReturnCanonicalType = $returnDescriptor.CanonicalType
        ReturnDescriptor = $returnDescriptor
    }
}

function Assert-Rejected {
    param([scriptblock] $Action, [string] $Name)
    $rejected = $false
    try {
        $null = & $Action
    } catch {
        $rejected = $true
    }
    Assert-Plan $rejected $Name
}

try {
    $registers = @('RCX', 'RDX', 'R8', 'R9')
    for ($count = 0; $count -le 16; $count++) {
        $signature = New-BoundarySignature -ArgumentCount $count
        $plan = Get-SharnouWin64CallPlan -Signature $signature -ArgumentCount $count
        $stackCount = [Math]::Max(0, $count - 4)
        $stackBytes = $stackCount * 8
        $minimumFrame = 0x20 + $stackBytes
        $expectedFrame = [int]([Math]::Ceiling([double]$minimumFrame / 16.0) * 16)

        Assert-Plan ($plan.ArgumentCount -eq $count -and @($plan.Arguments).Count -eq $count) "arity ${count}: exact argument count"
        Assert-Plan ($plan.ShadowSpaceBytes -eq 0x20 -and $plan.CallSiteAlignment -eq 16) "arity ${count}: 32-byte shadow space and 16-byte call alignment"
        Assert-Plan ($plan.StackArgumentCount -eq $stackCount -and $plan.StackArgumentBytes -eq $stackBytes) "arity ${count}: exact stack argument count and byte extent"
        Assert-Plan ($plan.FrameSize -eq $expectedFrame -and ($plan.FrameSize % 16) -eq 0 -and $plan.FrameSize -ge $minimumFrame) "arity ${count}: sufficient aligned outgoing frame"

        $locationsValid = $true
        for ($ordinal = 0; $ordinal -lt $count; $ordinal++) {
            $placement = $plan.Arguments[$ordinal]
            if ($placement.Ordinal -ne $ordinal) {
                $locationsValid = $false
                break
            }
            if ($ordinal -lt 4) {
                if ($placement.Location -cne 'Register' -or $placement.Register -cne $registers[$ordinal] -or $placement.StackOffset -ne -1) {
                    $locationsValid = $false
                    break
                }
            } else {
                $expectedOffset = 0x20 + (($ordinal - 4) * 8)
                if ($placement.Location -cne 'Stack' -or $placement.Register -cne '' -or $placement.StackOffset -ne $expectedOffset -or ($placement.StackOffset % 8) -ne 0) {
                    $locationsValid = $false
                    break
                }
            }
        }
        Assert-Plan $locationsValid "arity ${count}: positional registers and caller stack offsets"

        if ($count -gt 4) {
            $last = $plan.Arguments[$count - 1]
            Assert-Plan ($last.StackOffset -eq (0x20 + (($count - 5) * 8))) "arity ${count}: final stack argument ordinal is mapped exactly"
        }
    }

    $sixteen = Get-SharnouWin64CallPlan -Signature (New-BoundarySignature -ArgumentCount 16) -ArgumentCount 16
    Assert-Plan ($sixteen.Arguments[4].StackOffset -eq 0x20 -and $sixteen.Arguments[8].StackOffset -eq 0x40 -and $sixteen.Arguments[15].StackOffset -eq 0x78) '4/5, 8/9 and maximum 16-argument stack boundaries are exact'
    Assert-Plan ($sixteen.FrameSize -eq 0x80) '16-argument outgoing frame is exactly 128 bytes'

    Assert-Rejected {
        Get-SharnouWin64CallPlan -Signature (New-BoundarySignature -ArgumentCount 17) -ArgumentCount 17
    } '17 arguments rejected beyond the explicit A4-B bound'
    Assert-Rejected {
        Get-SharnouWin64CallPlan -Signature (New-BoundarySignature -ArgumentCount 5) -ArgumentCount 4
    } 'signature/call-site arity mismatch rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Version = 2
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'unsupported signature version rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Architecture = 'ARM64'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'non-AMD64 architecture rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.CallingConvention = 'SystemVAMD64'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'non-Microsoft x64 calling convention rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.IsVariadic = $true
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'variadic native signature rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.ParameterCount = 2
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'declared parameter count mismatch rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Parameters = @()
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'parameter descriptor array count mismatch rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Parameters[0].Ordinal = 1
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'non-contiguous parameter ordinal rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Parameters[0].AbiClass = 'FloatingPoint'
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'parameter ABI-class disagreement rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Parameters[0].WidthBits = 64
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'parameter width disagreement rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $bad.Parameters[0].Signed = -not [bool]$bad.Parameters[0].Signed
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'parameter signedness disagreement rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $callback = Get-SharnouWin64TypeDescriptor -TypeName 'CALLBACK_PTR'
    $bad.Parameters[0].CanonicalType = $callback.CanonicalType
    $bad.Parameters[0].TypeDescriptor = $callback
    $bad.Parameters[0].AbiClass = $callback.AbiClass
    $bad.Parameters[0].WidthBits = $callback.WidthBits
    $bad.Parameters[0].Signed = $callback.Signed
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'callback parameter class rejected'

    $bad = New-BoundarySignature -ArgumentCount 1
    $aggregate = Get-SharnouWin64TypeDescriptor -TypeName 'TEST_ARRAY' -TypeDefinition ([pscustomobject]@{ kind = 'fixed_array'; size = 16 })
    $bad.Parameters[0].CanonicalType = $aggregate.CanonicalType
    $bad.Parameters[0].TypeDescriptor = $aggregate
    $bad.Parameters[0].AbiClass = $aggregate.AbiClass
    $bad.Parameters[0].WidthBits = $aggregate.WidthBits
    $bad.Parameters[0].Signed = $aggregate.Signed
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 1 } 'aggregate parameter class rejected'

    $bad = New-BoundarySignature -ArgumentCount 0
    $bad.ReturnDescriptor = [pscustomobject]@{
        Name = 'TEST_VECTOR'
        Kind = 'Vector'
        AbiClass = 'Vector'
        WidthBits = 128
        Signed = $false
        Extension = 'Rejected'
        Supported = $false
    }
    Assert-Rejected { Get-SharnouWin64CallPlan -Signature $bad -ArgumentCount 0 } 'unsupported aggregate/vector return class rejected'

    $voidReturn = New-BoundarySignature -ArgumentCount 0
    $voidDescriptor = Get-SharnouWin64TypeDescriptor -TypeName 'VOID'
    $voidReturn.ReturnCanonicalType = 'VOID'
    $voidReturn.ReturnDescriptor = $voidDescriptor
    $voidPlan = Get-SharnouWin64CallPlan -Signature $voidReturn -ArgumentCount 0
    Assert-Plan ($voidPlan.ReturnClass -eq 'Void' -and $voidPlan.ReturnRegister -eq 'RAX') 'void return contract is explicit and does not invent a value class'

    Write-Host ''
    Write-Host ("A4-B planner boundary preflight: {0} passed, {1} failed, {2} total." -f $script:Passed, $script:Failed, ($script:Passed + $script:Failed))
    if ($script:Failed -ne 0) {
        exit 1
    }
} catch {
    Write-Host "A4-B planner boundary preflight: FAIL - $($_.Exception.Message)" -ForegroundColor Red
    throw
}
