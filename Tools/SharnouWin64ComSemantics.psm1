Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function New-SharnouComOwnershipLedger {
    [CmdletBinding()] param()
    [pscustomobject]@{
        References=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        Pipeline=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        MapLeases=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        Events=[Collections.Generic.List[object]]::new()
    }
}
function Update-SharnouComReferenceState {
    param([object]$Reference)
    if ([int]$Reference.Tokens -gt 0) { $Reference.State='owned' }
    elseif ([bool]$Reference.BorrowedAnchor) { $Reference.State='borrowed' }
    else { $Reference.State='consumed_or_released' }
}
function Register-SharnouComReference {
    [CmdletBinding()] param(
        [Parameter(Mandatory=$true)][object]$Ledger,
        [Parameter(Mandatory=$true)][string]$Symbol,
        [Parameter(Mandatory=$true)][string]$Interface,
        [Parameter(Mandatory=$true)][ValidateSet('uninitialized','null','borrowed','owned')][string]$State,
        [int]$Tokens=0,[int]$ScopeId=-1
    )
    if ($Ledger.References.ContainsKey($Symbol)) { throw "COM symbol '$Symbol' already registered." }
    if (($State -eq 'owned' -and $Tokens -lt 1) -or ($State -ne 'owned' -and $Tokens -ne 0)) { throw 'COM token/state invariant violated.' }
    $Ledger.References.Add($Symbol,[pscustomobject]@{
        Symbol=$Symbol;Interface=$Interface;State=$State;Tokens=$Tokens
        BorrowedAnchor=($State -eq 'borrowed');PipelineRetains=0;ScopeId=$ScopeId
    })
}
function Get-SharnouComLiveReference {
    param([object]$Ledger,[string]$Symbol)
    if (-not $Ledger.References.ContainsKey($Symbol)) { throw "Unknown COM reference '$Symbol'." }
    $r=$Ledger.References[$Symbol]
    if ($r.State -notin @('borrowed','owned')) { throw "COM reference '$Symbol' is not live ($($r.State))." }
    return $r
}
function Add-SharnouComReferenceToken {
    [CmdletBinding()] param([Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$Symbol)
    $r=Get-SharnouComLiveReference -Ledger $Ledger -Symbol $Symbol
    $r.Tokens=[int]$r.Tokens+1;Update-SharnouComReferenceState -Reference $r
    $Ledger.Events.Add([pscustomobject]@{operation='AddRef';symbol=$Symbol;tokens=$r.Tokens})
    return [int]$r.Tokens
}
function Release-SharnouComReferenceToken {
    [CmdletBinding()] param([Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$Symbol)
    if (-not $Ledger.References.ContainsKey($Symbol)) { throw "Unknown COM reference '$Symbol'." }
    $r=$Ledger.References[$Symbol]
    if ($r.Tokens -le 0) { throw "Release requires a live owned token; '$Symbol' is $($r.State)." }
    $r.Tokens=[int]$r.Tokens-1;Update-SharnouComReferenceState -Reference $r
    $Ledger.Events.Add([pscustomobject]@{operation='Release';symbol=$Symbol;tokens=$r.Tokens;state=$r.State})
    return [int]$r.Tokens
}
function Complete-SharnouComOut {
    [CmdletBinding()] param(
        [Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$Symbol,
        [Parameter(Mandatory=$true)][bool]$HResultSucceeded,[Parameter(Mandatory=$true)][bool]$OutputWasInitiallyNull,
        [Parameter(Mandatory=$true)][bool]$OutputIsNull,[Parameter(Mandatory=$true)][string]$ExpectedInterface
    )
    if (-not $Ledger.References.ContainsKey($Symbol)) { throw "Unknown ComOut cell '$Symbol'." }
    $r=$Ledger.References[$Symbol]
    if ($r.Interface -cne $ExpectedInterface) { throw 'ComOut interface mismatch.' }
    if (-not $OutputWasInitiallyNull) { throw 'ComOut cell was not null-initialized.' }
    if ($HResultSucceeded) {
        if ($OutputIsNull) { throw 'Successful HRESULT returned null output.' }
        if ($r.State -notin @('uninitialized','null')) { throw 'ComOut cell is not available.' }
        $r.BorrowedAnchor=$false;$r.Tokens=1;$r.State='owned'
    } else {
        if (-not $OutputIsNull) { throw 'Failed HRESULT returned non-null output without cleanup proof.' }
        $r.BorrowedAnchor=$false;$r.Tokens=0;$r.State='null'
    }
    $Ledger.Events.Add([pscustomobject]@{operation='ComOut';symbol=$Symbol;success=$HResultSucceeded;state=$r.State})
    return $r
}
function Set-SharnouComPipelineBinding {
    [CmdletBinding()] param(
        [Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$Slot,
        [AllowEmptyString()][string]$Symbol=''
    )
    if ($Ledger.Pipeline.ContainsKey($Slot)) {
        $old=[string]$Ledger.Pipeline[$Slot]
        if ($old) {
            $r=$Ledger.References[$old]
            if ($r.PipelineRetains -le 0 -or $r.Tokens -le 0) { throw 'Pipeline reference accounting underflow.' }
            $r.PipelineRetains=[int]$r.PipelineRetains-1;$r.Tokens=[int]$r.Tokens-1
            Update-SharnouComReferenceState -Reference $r
        }
        $Ledger.Pipeline.Remove($Slot)
    }
    if ($Symbol) {
        $r=Get-SharnouComLiveReference -Ledger $Ledger -Symbol $Symbol
        $r.Tokens=[int]$r.Tokens+1;$r.PipelineRetains=[int]$r.PipelineRetains+1
        Update-SharnouComReferenceState -Reference $r
        $Ledger.Pipeline.Add($Slot,$Symbol)
    }
    $Ledger.Events.Add([pscustomobject]@{operation='PipelineBind';slot=$Slot;symbol=$Symbol})
}
function Clear-SharnouComPipelineBindings {
    [CmdletBinding()] param([Parameter(Mandatory=$true)][object]$Ledger)
    foreach ($slot in @($Ledger.Pipeline.Keys)) {
        $symbol=[string]$Ledger.Pipeline[$slot]
        if ($symbol) {
            $r=$Ledger.References[$symbol]
            if ($r.PipelineRetains -le 0 -or $r.Tokens -le 0) { throw 'Pipeline reference accounting underflow.' }
            $r.PipelineRetains=[int]$r.PipelineRetains-1;$r.Tokens=[int]$r.Tokens-1
            Update-SharnouComReferenceState -Reference $r
        }
        $Ledger.Pipeline.Remove($slot)
    }
    $Ledger.Events.Add([pscustomobject]@{operation='ClearState'})
}
function Start-SharnouComMapLease {
    [CmdletBinding()] param(
        [Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$ResourceSymbol,
        [Parameter(Mandatory=$true)][UInt32]$Subresource,[Parameter(Mandatory=$true)][bool]$HResultSucceeded,
        [Parameter(Mandatory=$true)][int]$ScopeId
    )
    $null=Get-SharnouComLiveReference -Ledger $Ledger -Symbol $ResourceSymbol
    if (-not $HResultSucceeded) { return $false }
    $key="$ResourceSymbol|$Subresource"
    if ($Ledger.MapLeases.ContainsKey($key)) { throw "Duplicate Map lease '$key'." }
    $Ledger.MapLeases.Add($key,[pscustomobject]@{scope_id=$ScopeId;active=$true})
    $Ledger.Events.Add([pscustomobject]@{operation='Map';key=$key;scope=$ScopeId})
    return $true
}
function End-SharnouComMapLease {
    [CmdletBinding()] param(
        [Parameter(Mandatory=$true)][object]$Ledger,[Parameter(Mandatory=$true)][string]$ResourceSymbol,
        [Parameter(Mandatory=$true)][UInt32]$Subresource,[Parameter(Mandatory=$true)][int]$ScopeId
    )
    $key="$ResourceSymbol|$Subresource"
    if (-not $Ledger.MapLeases.ContainsKey($key)) { throw "Unmatched or duplicate Unmap '$key'." }
    $lease=$Ledger.MapLeases[$key]
    if (-not $lease.active) { throw 'Map lease already consumed.' }
    if ([int]$lease.scope_id -ne $ScopeId) { throw 'Unmap escaped the Map lexical scope.' }
    $Ledger.MapLeases.Remove($key)
    $Ledger.Events.Add([pscustomobject]@{operation='Unmap';key=$key;scope=$ScopeId})
}
function Assert-SharnouComOwnershipBalanced {
    [CmdletBinding()] param([Parameter(Mandatory=$true)][object]$Ledger)
    $leaks=[Collections.Generic.List[string]]::new()
    foreach ($r in $Ledger.References.Values) {
        if ($r.Tokens -ne 0) { $leaks.Add("owned:$($r.Symbol):$($r.Tokens)") }
        if ($r.PipelineRetains -ne 0) { $leaks.Add("pipeline:$($r.Symbol):$($r.PipelineRetains)") }
    }
    foreach ($key in $Ledger.MapLeases.Keys) { $leaks.Add("map:$key") }
    if ($leaks.Count -gt 0) { throw ('COM ownership leaks: '+($leaks -join ', ')) }
    return $true
}
function Assert-SharnouComOwnershipJoin {
    [CmdletBinding()] param([Parameter(Mandatory=$true)][object]$LeftLedger,[Parameter(Mandatory=$true)][object]$RightLedger)
    $lk=@($LeftLedger.References.Keys|Sort-Object -CaseSensitive);$rk=@($RightLedger.References.Keys|Sort-Object -CaseSensitive)
    if (($lk -join '|') -cne ($rk -join '|')) { throw 'COM control-flow join symbol sets differ.' }
    foreach ($key in $lk) {
        $a=$LeftLedger.References[$key];$b=$RightLedger.References[$key]
        if ($a.Interface -cne $b.Interface -or $a.State -cne $b.State -or $a.Tokens -ne $b.Tokens -or $a.BorrowedAnchor -ne $b.BorrowedAnchor -or $a.PipelineRetains -ne $b.PipelineRetains) { throw "COM control-flow ownership state differs for '$key'." }
    }
    if ($LeftLedger.Pipeline.Count -ne $RightLedger.Pipeline.Count) { throw 'COM control-flow pipeline slot sets differ.' }
    foreach ($slot in $LeftLedger.Pipeline.Keys) { if (-not $RightLedger.Pipeline.ContainsKey($slot) -or $LeftLedger.Pipeline[$slot] -cne $RightLedger.Pipeline[$slot]) { throw "COM control-flow pipeline binding differs at '$slot'." } }
    if ($LeftLedger.MapLeases.Count -ne $RightLedger.MapLeases.Count) { throw 'COM control-flow Map lease sets differ.' }
    foreach ($key in $LeftLedger.MapLeases.Keys) { if (-not $RightLedger.MapLeases.ContainsKey($key) -or $LeftLedger.MapLeases[$key].scope_id -ne $RightLedger.MapLeases[$key].scope_id) { throw "COM control-flow Map lease differs at '$key'." } }
    return $true
}
Export-ModuleMember -Function New-SharnouComOwnershipLedger,Register-SharnouComReference,Add-SharnouComReferenceToken,Release-SharnouComReferenceToken,Complete-SharnouComOut,Set-SharnouComPipelineBinding,Clear-SharnouComPipelineBindings,Start-SharnouComMapLease,End-SharnouComMapLease,Assert-SharnouComOwnershipBalanced,Assert-SharnouComOwnershipJoin
