[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Source,
    [Parameter(Mandatory = $true, Position = 1)]
    [string] $Output,
    [ValidateSet('Executable', 'DynamicLibrary')]
    [string] $OutputKind = 'Executable',
    [switch] $EnableInternalAbiTestIntrinsics,
    [switch] $EnableNativeSehPersonality,
    [switch] $EnableNativeSehRaiseExceptionTest,
    [switch] $EnableNativeSehCatchTransferImportTest,
    [switch] $EnableNativeSehCatchScopeSelectionTest,
    [switch] $EnableNativeSehTransferPreconditionsTest,
    [switch] $EnableNativeSehLandingContractTest,
    [switch] $EnableNativeSehNonleafCallbackTest,
    [switch] $EnableNativeSehCallbackHelperAbiTest,
    [switch] $EnableNativeSehRtlUnwindExStagingTest,
    [switch] $EnableNativeSehC322CActualTransferTest,
    [string] $UnwindHandlerMapPath = '',
    [string] $UnwindScopeMapPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:NativeSehPersonalityEnabled = [bool]$EnableNativeSehPersonality
$script:NativeSehRaiseExceptionTestEnabled = [bool]$EnableNativeSehRaiseExceptionTest
$script:NativeSehCatchTransferImportTestEnabled = [bool]$EnableNativeSehCatchTransferImportTest
$script:NativeSehCatchScopeSelectionTestEnabled = [bool]$EnableNativeSehCatchScopeSelectionTest
$script:NativeSehTransferPreconditionsTestEnabled = [bool]$EnableNativeSehTransferPreconditionsTest
$script:NativeSehLandingContractTestEnabled = [bool]$EnableNativeSehLandingContractTest
$script:NativeSehNonleafCallbackTestEnabled = [bool]$EnableNativeSehNonleafCallbackTest
$script:NativeSehCallbackHelperAbiTestEnabled = [bool]$EnableNativeSehCallbackHelperAbiTest
$script:NativeSehRtlUnwindExStagingTestEnabled = [bool]$EnableNativeSehRtlUnwindExStagingTest
$script:NativeSehC322CActualTransferTestEnabled = [bool]$EnableNativeSehC322CActualTransferTest
$script:NativeSehCallbackHelperSymbol = 'SharnouSehCallbackHelper'
$script:NativeSehHandlerSymbol = if ($script:NativeSehNonleafCallbackTestEnabled) { 'SharnouSehPersonalityNonleaf' } else { 'SharnouSehPersonality' }
$script:NativeSehRaiseScopeMap = $null
$script:NativeSehLandingContracts = [System.Collections.Generic.List[object]]::new()
$script:NativeSehRaiseExceptionOwnerSymbol = ''
$script:NativeSehRaiseExceptionCode = [UInt32]::Parse('E0530001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
$script:NativeSehRaiseCallSites = [System.Collections.Generic.List[object]]::new()
$script:NativeSehUnwindCallSites = [System.Collections.Generic.List[object]]::new()
$script:NativeSehB4UnwindCallSites = [System.Collections.Generic.List[object]]::new()
if ($script:NativeSehRaiseExceptionTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableNativeSehRaiseExceptionTest is restricted to -OutputKind DynamicLibrary.' }
    if (-not $script:NativeSehPersonalityEnabled) { throw '-EnableNativeSehRaiseExceptionTest requires -EnableNativeSehPersonality.' }
    if ([string]::IsNullOrWhiteSpace($UnwindHandlerMapPath) -or -not (Test-Path -LiteralPath $UnwindHandlerMapPath -PathType Leaf)) { throw 'C2B.1 requires an existing -UnwindHandlerMapPath.' }
    if ([string]::IsNullOrWhiteSpace($UnwindScopeMapPath) -or -not (Test-Path -LiteralPath $UnwindScopeMapPath -PathType Leaf)) { throw 'C2B.1 requires an existing -UnwindScopeMapPath.' }
    $handlerMapBytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($UnwindHandlerMapPath))
    $scopeMapBytes = [IO.File]::ReadAllBytes([IO.Path]::GetFullPath($UnwindScopeMapPath))
    if ($handlerMapBytes.Length -lt 1 -or $handlerMapBytes.Length -gt 65536 -or $scopeMapBytes.Length -lt 1 -or $scopeMapBytes.Length -gt 65536) { throw 'C2B.1 handler/scope map size is outside the 1..65536-byte bound.' }
    try {
        $raiseHandlerMap = [Text.Encoding]::UTF8.GetString($handlerMapBytes) | ConvertFrom-Json -ErrorAction Stop
        $raiseScopeMap = [Text.Encoding]::UTF8.GetString($scopeMapBytes) | ConvertFrom-Json -ErrorAction Stop
        $script:NativeSehRaiseScopeMap = $raiseScopeMap
    } catch { throw ("C2B.1 handler/scope map JSON is invalid: {0}" -f $_.Exception.Message) }
    $raiseHandlers = @($raiseHandlerMap.handlers)
    $raiseScopeFunctions = @($raiseScopeMap.functions)
    if ([int]$raiseHandlerMap.schema_version -ne 1 -or $raiseHandlers.Count -ne 1) { throw 'C2B.1 requires exactly one schema-v1 EHANDLER owner record.' }
    if ([int]$raiseScopeMap.schema_version -ne 1 -or $raiseScopeFunctions.Count -ne 1) { throw 'C2B.1 requires exactly one schema-v1 scope-map function record.' }
    if ([string]$raiseHandlers[0].handler_kind -cne 'EHANDLER') { throw 'C2B.1 EHANDLER must target the approved SharnouSehPersonality leaf.' }
    if ([string]$raiseHandlers[0].handler_symbol -cne $script:NativeSehHandlerSymbol) {
        if ($script:NativeSehNonleafCallbackTestEnabled) { throw 'B.2 EHANDLER map must target SharnouSehPersonalityNonleaf.' }
        throw 'C2B.1 EHANDLER must target the approved SharnouSehPersonality leaf.'
    }
    $script:NativeSehRaiseExceptionOwnerSymbol = [string]$raiseHandlers[0].function_symbol
    $raiseScopeCount = @($raiseScopeFunctions[0].scopes).Count
    if ([string]::IsNullOrWhiteSpace($script:NativeSehRaiseExceptionOwnerSymbol) -or
        [string]$raiseScopeFunctions[0].function_symbol -cne $script:NativeSehRaiseExceptionOwnerSymbol) {
        throw 'The RaiseException scope-map function must match the exact mapped EHANDLER owner.'
    }
    if ($script:NativeSehCatchScopeSelectionTestEnabled) {
        if (-not $script:NativeSehCatchTransferImportTestEnabled) { throw 'C3.1 requires the C3.0 two-import test profile.' }
        if ($raiseScopeCount -lt 1 -or $raiseScopeCount -gt 4096) { throw 'C3.1 requires 1..4096 scope entries.' }
        foreach ($scope in @($raiseScopeFunctions[0].scopes)) {
            if ([string]$scope.kind -cnotin @('CATCH','CLEANUP') -or $null -ne $scope.filter_symbol -or [UInt64]$scope.flags -ne 0) {
                throw 'C3.1 admits only filter-free CATCH/CLEANUP metadata with zero reserved flags; cleanup execution remains disabled.'
            }
        }
    } elseif ($script:NativeSehCatchTransferImportTestEnabled) {
        if ($raiseScopeCount -gt 4096) { throw 'C3.0 test profile exceeds the SHAR_EH_DATA_V1 4096-scope limit.' }
        if ($raiseScopeCount -ne 0) { throw 'C3.0 API-import admission baseline requires a zero-scope EHANDLER owner; nonzero scopes require the C3.1 opt-in.' }
    } elseif ($raiseScopeCount -ne 0) {
        throw 'C2B.1 RaiseException-only profile requires one matching zero-scope EHANDLER owner; nonzero scopes require the separately gated C3 import-test profile.'
    }
}
if ($script:NativeSehCatchScopeSelectionTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableNativeSehCatchScopeSelectionTest is restricted to -OutputKind DynamicLibrary.' }
    if (-not $script:NativeSehPersonalityEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled -or -not $script:NativeSehCatchTransferImportTestEnabled) {
        throw '-EnableNativeSehCatchScopeSelectionTest requires the native personality, RaiseException test import, and C3.0 two-import profile.'
    }
}
if ($script:NativeSehNonleafCallbackTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary' -or -not $script:NativeSehPersonalityEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled -or -not $script:NativeSehCatchTransferImportTestEnabled -or -not $script:NativeSehCatchScopeSelectionTestEnabled -or -not $script:NativeSehLandingContractTestEnabled) {
        throw '-EnableNativeSehNonleafCallbackTest requires the DynamicLibrary C3.2.2-A landing-contract profile and all qualified C3.0/C3.1 prerequisites.'
    }
    if ($script:NativeSehTransferPreconditionsTestEnabled) { throw 'The B.2 nonleaf callback profile cannot be combined with the C3.2.1 static probe profile.' }
}
if ($script:NativeSehCallbackHelperAbiTestEnabled) {
    if (-not $script:NativeSehNonleafCallbackTestEnabled -or $OutputKind -ne 'DynamicLibrary' -or -not $EnableInternalAbiTestIntrinsics) {
        throw '-EnableNativeSehCallbackHelperAbiTest requires the B.2 DynamicLibrary callback profile and -EnableInternalAbiTestIntrinsics.'
    }
    if ($script:NativeSehTransferPreconditionsTestEnabled) { throw 'B.3 callback/helper ABI qualification cannot be combined with the C3.2.1 static probe profile.' }
}
if ($script:NativeSehRtlUnwindExStagingTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary' -or -not $script:NativeSehNonleafCallbackTestEnabled -or
        -not $script:NativeSehCallbackHelperAbiTestEnabled -or -not $script:NativeSehCatchTransferImportTestEnabled -or
        -not $script:NativeSehLandingContractTestEnabled -or -not $EnableInternalAbiTestIntrinsics) {
        throw '-EnableNativeSehRtlUnwindExStagingTest requires the B.3 DynamicLibrary callback/helper profile, C3.0 two-import profile, C3.2.2-A landing-contract profile, and -EnableInternalAbiTestIntrinsics.'
    }
    if ($script:NativeSehTransferPreconditionsTestEnabled) { throw 'B.4 RtlUnwindEx staging cannot be combined with the C3.2.1 static ABI-probe profile.' }
}
if ($script:NativeSehC322CActualTransferTestEnabled) {
    if (-not $script:NativeSehRtlUnwindExStagingTestEnabled -or $OutputKind -ne 'DynamicLibrary' -or
        -not $script:NativeSehNonleafCallbackTestEnabled -or -not $script:NativeSehCallbackHelperAbiTestEnabled -or
        -not $script:NativeSehCatchTransferImportTestEnabled -or -not $script:NativeSehLandingContractTestEnabled -or
        -not $script:NativeSehCatchScopeSelectionTestEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled -or
        -not $script:NativeSehPersonalityEnabled -or -not $EnableInternalAbiTestIntrinsics) {
        throw '-EnableNativeSehC322CActualTransferTest requires the complete B.1-B.7/C3.0/C3.1/C3.2.2-A callback/helper profile and the explicit B.4 staging switch.'
    }
    if ($script:NativeSehTransferPreconditionsTestEnabled) { throw 'C3.2.2-C actual transfer cannot be combined with the C3.2.1 static precondition profile.' }
}
if ($script:NativeSehLandingContractTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary' -or -not $script:NativeSehPersonalityEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled -or -not $script:NativeSehCatchTransferImportTestEnabled -or -not $script:NativeSehCatchScopeSelectionTestEnabled) {
        throw '-EnableNativeSehLandingContractTest requires the C3.1 DynamicLibrary personality, RaiseException, two-import and catch-scope-selection test profiles.'
    }
    if ($script:NativeSehTransferPreconditionsTestEnabled) { throw 'C3.2.2-A must not combine with the C3.2.1 static ABI-probe profile.' }
}
if ($script:NativeSehTransferPreconditionsTestEnabled) {
    if (-not $script:NativeSehCatchTransferImportTestEnabled -or -not $script:NativeSehPersonalityEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled) { throw '-EnableNativeSehTransferPreconditionsTest requires the native personality and C3.0 two-import test profile.' }
    if ($script:NativeSehCatchScopeSelectionTestEnabled) { throw 'C3.2.1 static ABI probe must be separate from the C3.1 live catch-scope fixture.' }
}
if ($script:NativeSehCatchTransferImportTestEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableNativeSehCatchTransferImportTest is restricted to -OutputKind DynamicLibrary.' }
    if (-not $script:NativeSehPersonalityEnabled -or -not $script:NativeSehRaiseExceptionTestEnabled) {
        throw '-EnableNativeSehCatchTransferImportTest requires both -EnableNativeSehPersonality and -EnableNativeSehRaiseExceptionTest.'
    }
    if ([string]::IsNullOrWhiteSpace($script:NativeSehRaiseExceptionOwnerSymbol)) {
        throw 'C3.0 requires the existing exact mapped EHANDLER owner.'
    }
}
$script:NativeSehLeafDefinitions = @()
if ($script:NativeSehPersonalityEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableNativeSehPersonality is supported only with -OutputKind DynamicLibrary.' }
    $nativeSehModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B4C1NativePersonality.ps1'))
    if (-not (Test-Path -LiteralPath $nativeSehModule -PathType Leaf)) { throw "NC.3B.4C.1 native personality module is missing: $nativeSehModule" }
    . $nativeSehModule
    $script:NativeSehLeafDefinitions = @(Get-NC3B4C1NativeLeafExports)
    if ($script:NativeSehCatchScopeSelectionTestEnabled) {
        # C3.1-only, read-only observation trap: MOV EAX,1; INT3; RET.
        # The debugger consumes the intentional breakpoint and resumes at RET.
        # The callback never calls RtlUnwindEx, writes HandlerData, or changes CONTEXT.
        $personalityLeaves = @($script:NativeSehLeafDefinitions | Where-Object { [string]$_.symbol -ceq 'SharnouSehPersonality' })
        if ($personalityLeaves.Count -ne 1) { throw 'C3.1 requires exactly one native personality leaf.' }
        $personalityLeaves[0].bytes = [byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xCC,0xC3)
        $personalityLeaves[0].expected_size_bytes = 7
    }
}

function Set-Bytes {
    param([byte[]] $Buffer, [int] $Offset, [byte[]] $Bytes)
    if ($Offset -lt 0 -or ($Offset + $Bytes.Length) -gt $Buffer.Length) {
        throw "Write outside output image: offset=$Offset length=$($Bytes.Length)."
    }
    if ($Bytes.Length -gt 0) { [System.Buffer]::BlockCopy($Bytes, 0, $Buffer, $Offset, $Bytes.Length) }
}
function Set-U16 { param([byte[]] $Buffer, [int] $Offset, [UInt16] $Value) Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value)) }
function Set-U32 { param([byte[]] $Buffer, [int] $Offset, [UInt32] $Value) Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value)) }
function Set-U64 { param([byte[]] $Buffer, [int] $Offset, [UInt64] $Value) Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([BitConverter]::GetBytes($Value)) }
function Set-Ascii { param([byte[]] $Buffer, [int] $Offset, [string] $Value) Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes ([System.Text.Encoding]::ASCII.GetBytes($Value)) }
function Set-AsciiZ {
    param([byte[]] $Buffer, [int] $Offset, [string] $Value)
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Value)
    if ($Offset -lt 0 -or ($Offset + $bytes.Length) -ge $Buffer.Length) { throw 'Null-terminated ASCII string would exceed the output image.' }
    Set-Bytes -Buffer $Buffer -Offset $Offset -Bytes $bytes
    $Buffer[$Offset + $bytes.Length] = 0
}
function Throw-SourceError {
    param([int] $Line, [int] $Column, [string] $Message)
    throw ("{0}({1},{2}): error: {3} (line {1}, column {2})" -f $script:SourceDisplay, $Line, $Column, $Message)
}
function Add-Token {
    param([string] $Kind, [string] $Text, [object] $Value, [int] $Line, [int] $Column)
    $script:Tokens.Add([pscustomobject]@{ Kind = $Kind; Text = $Text; Value = $Value; Line = $Line; Column = $Column; File = $script:SourceDisplay })
}
function Initialize-Tokens {
    param([string] $Text)
    $script:Tokens = [System.Collections.Generic.List[object]]::new()
    $i = 0
    $line = 1
    $column = 1
    while ($i -lt $Text.Length) {
        $ch = $Text[$i]
        $code = [int]$ch
        if ($code -gt 127) { Throw-SourceError -Line $line -Column $column -Message 'Source files must contain ASCII characters only.' }
        if ([char]::IsWhiteSpace($ch)) {
            if ($ch -eq "`r") {
                $i++
                if ($i -lt $Text.Length -and $Text[$i] -eq "`n") { $i++ }
                $line++; $column = 1
            } elseif ($ch -eq "`n") { $i++; $line++; $column = 1 }
            else { $i++; $column++ }
            continue
        }
        if ($ch -eq '/' -and ($i + 1) -lt $Text.Length -and $Text[$i + 1] -eq '/') {
            $i += 2; $column += 2
            while ($i -lt $Text.Length -and $Text[$i] -ne "`r" -and $Text[$i] -ne "`n") { $i++; $column++ }
            continue
        }
        if ($ch -eq '/' -and ($i + 1) -lt $Text.Length -and $Text[$i + 1] -eq '*') {
            $commentLine = $line; $commentColumn = $column; $i += 2; $column += 2; $closed = $false
            while ($i -lt $Text.Length) {
                if ($Text[$i] -eq '*' -and ($i + 1) -lt $Text.Length -and $Text[$i + 1] -eq '/') { $i += 2; $column += 2; $closed = $true; break }
                if ($Text[$i] -eq "`r") { $i++; if ($i -lt $Text.Length -and $Text[$i] -eq "`n") { $i++ }; $line++; $column = 1; continue }
                if ($Text[$i] -eq "`n") { $i++; $line++; $column = 1; continue }
                $i++; $column++
            }
            if (-not $closed) { Throw-SourceError -Line $commentLine -Column $commentColumn -Message 'Unterminated block comment; expected */.' }
            continue
        }
        if ($ch -eq '"') {
            $stringLine = $line; $stringColumn = $column; $i++; $column++; $builder = [System.Text.StringBuilder]::new(); $closed = $false
            while ($i -lt $Text.Length) {
                $current = $Text[$i]; $currentCode = [int]$current
                if ($currentCode -gt 127) { Throw-SourceError -Line $line -Column $column -Message 'String literals must use ASCII characters only.' }
                if ($current -eq '"') { $i++; $column++; $closed = $true; break }
                if ($current -eq "`r" -or $current -eq "`n") { Throw-SourceError -Line $line -Column $column -Message 'Unescaped newline in string literal.' }
                if ($current -eq '\') {
                    $escapeLine = $line; $escapeColumn = $column; $i++; $column++
                    if ($i -ge $Text.Length) { Throw-SourceError -Line $escapeLine -Column $escapeColumn -Message 'Incomplete string escape.' }
                    $escaped = $Text[$i]
                    switch ([string]$escaped) {
                        '\' { $null = $builder.Append('\') }
                        '"' { $null = $builder.Append('"') }
                        'n' { $null = $builder.Append("`n") }
                        'r' { $null = $builder.Append("`r") }
                        't' { $null = $builder.Append("`t") }
                        default { Throw-SourceError -Line $escapeLine -Column $escapeColumn -Message ("Unsupported string escape '{0}'. Supported escapes: backslash, quote, n, r, and t." -f $escaped) }
                    }
                    $i++; $column++; continue
                }
                if ($currentCode -lt 0x20 -or $currentCode -gt 0x7E) { Throw-SourceError -Line $line -Column $column -Message 'String literals may contain printable ASCII only; use escapes for tab and control characters.' }
                $null = $builder.Append($current); $i++; $column++
            }
            if (-not $closed) { Throw-SourceError -Line $stringLine -Column $stringColumn -Message 'Unterminated string literal; expected a closing quote.' }
            Add-Token -Kind 'String' -Text '<string>' -Value $builder.ToString() -Line $stringLine -Column $stringColumn
            continue
        }
        if ([char]::IsDigit($ch)) {
            $start = $i; $startColumn = $column
            while ($i -lt $Text.Length -and [char]::IsDigit($Text[$i])) { if ([int]$Text[$i] -gt 127) { Throw-SourceError -Line $line -Column $column -Message 'Integer literals must use ASCII decimal digits.' }; $i++; $column++ }
            $numberText = $Text.Substring($start, $i - $start)
            Add-Token -Kind 'Integer' -Text $numberText -Value $numberText -Line $line -Column $startColumn
            continue
        }
        if ([char]::IsLetter($ch) -or $ch -eq '_') {
            $start = $i; $startColumn = $column
            while ($i -lt $Text.Length) {
                $current = $Text[$i]; $currentCode = [int]$current
                if ($currentCode -gt 127) { Throw-SourceError -Line $line -Column $column -Message 'Identifiers must use ASCII letters, digits, and underscores.' }
                if (-not ([char]::IsLetterOrDigit($current) -or $current -eq '_')) { break }
                $i++; $column++
            }
            $identifier = $Text.Substring($start, $i - $start)
            Add-Token -Kind 'Identifier' -Text $identifier -Value $identifier -Line $line -Column $startColumn
            continue
        }
        if (($i + 1) -lt $Text.Length) {
            $pair = $Text.Substring($i, 2)
            if (@('<=', '>=', '==', '!=') -contains $pair) {
                Add-Token -Kind 'Symbol' -Text $pair -Value $pair -Line $line -Column $column
                $i += 2; $column += 2; continue
            }
        }
        if ('+-*/=();{},<>'.Contains([string]$ch)) {
            Add-Token -Kind 'Symbol' -Text ([string]$ch) -Value ([string]$ch) -Line $line -Column $column
            $i++; $column++; continue
        }
        Throw-SourceError -Line $line -Column $column -Message ("Unexpected character '{0}'." -f $ch)
    }
    Add-Token -Kind 'EOF' -Text '<end of file>' -Value $null -Line $line -Column $column
}
function Get-CurrentToken { return $script:Tokens[$script:TokenIndex] }
function Move-NextToken { $token = $script:Tokens[$script:TokenIndex]; if ($token.Kind -ne 'EOF') { $script:TokenIndex++ }; return $token }
function Test-CurrentText { param([string] $Text) return ((Get-CurrentToken).Text -ceq $Text) }
function Expect-Text {
    param([string] $Text, [string] $Description)
    $token = Get-CurrentToken
    if ($token.Text -cne $Text) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected {0}; found '{1}'." -f $Description, $token.Text) }
    return (Move-NextToken)
}
function New-AstNode {
    param([string] $Kind, [string] $Type, [object] $Value = $null, [string] $Name = '', [int] $Slot = -1, [string] $Operator = '', [object] $Left = $null, [object] $Right = $null, [object] $Operand = $null, [object[]] $Arguments = @(), [object[]] $Statements = @(), [string] $Builtin = '', [int] $Line = 1, [int] $Column = 1)
    return [pscustomobject]@{ Kind = $Kind; Type = $Type; Value = $Value; Name = $Name; Slot = $Slot; Operator = $Operator; Left = $Left; Right = $Right; Operand = $Operand; Arguments = $Arguments; Statements = $Statements; Builtin = $Builtin; Line = $Line; Column = $Column }
}
function New-Statement {
    param([string] $Kind, [string] $Name = '', [string] $Type = '', [int] $Slot = -1, [object] $Expression = $null, [object[]] $Statements = @(), [object[]] $ElseStatements = @(), [int] $Line = 1, [int] $Column = 1)
    return [pscustomobject]@{ Kind = $Kind; Name = $Name; Type = $Type; Slot = $Slot; Expression = $Expression; Statements = $Statements; ElseStatements = $ElseStatements; Line = $Line; Column = $Column }
}
function New-IntegerNode { param([long] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'Integer' -Type 'Integer' -Value $Value -Line $Line -Column $Column) }
function New-StringNode { param([string] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'String' -Type 'String' -Value $Value -Line $Line -Column $Column) }
function Push-Scope { $script:Scopes.Add([System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)) }
function Pop-Scope { if ($script:Scopes.Count -le 0) { throw 'Internal scope underflow.' }; $script:Scopes.RemoveAt($script:Scopes.Count - 1) }
function Find-Variable {
    param([string] $Name)
    for ($i = $script:Scopes.Count - 1; $i -ge 0; $i--) { if ($script:Scopes[$i].ContainsKey($Name)) { return $script:Scopes[$i][$Name] } }
    return $null
}
function Declare-Variable {
    param([string] $Name, [string] $Type, [int] $Line, [int] $Column)
    if ($script:Scopes.Count -eq 0) { throw 'Internal parser error: no active lexical scope.' }
    $scope = $script:Scopes[$script:Scopes.Count - 1]
    if ($scope.ContainsKey($Name)) { Throw-SourceError -Line $Line -Column $Column -Message ("Variable '{0}' is already declared in this scope." -f $Name) }
    $slot = [int]$script:ActiveContext.SlotCount
    $symbol = [pscustomobject]@{ Name = $Name; Type = $Type; Slot = $slot }
    $scope.Add($Name, $symbol)
    $script:ActiveContext.SlotCount = [int]($script:ActiveContext.SlotCount + 1)
    return $symbol
}
function Parse-Primary {
    $token = Get-CurrentToken
    if ($token.Kind -eq 'Integer') {
        Move-NextToken | Out-Null
        $number = [long]0
        $parsed = [long]::TryParse([string]$token.Text, [System.Globalization.NumberStyles]::None, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$number)
        if (-not $parsed -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Integer literal is outside the supported signed 32-bit range.' }
        return (New-IntegerNode -Value $number -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'String') { Move-NextToken | Out-Null; return (New-StringNode -Value ([string]$token.Value) -Line $token.Line -Column $token.Column) }
    if ($token.Kind -eq 'Identifier') {
        Move-NextToken | Out-Null
        $name = [string]$token.Text
        if (Test-CurrentText '(') {
            $null = Move-NextToken
            $callArguments = [System.Collections.Generic.List[object]]::new()
            if (-not (Test-CurrentText ')')) {
                while ($true) {
                    $callArguments.Add((Parse-Expression))
                    if (Test-CurrentText ',') { Move-NextToken | Out-Null; continue }
                    break
                }
            }
            $null = Expect-Text -Text ')' -Description "')' after function arguments"
            $target = $null
            $isBuiltin = $false
            if ($script:Functions.ContainsKey($name)) { $target = $script:Functions[$name] }
            elseif ($script:Builtins.ContainsKey($name)) { $target = $script:Builtins[$name]; $isBuiltin = $true }
            else { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined function or standard-library intrinsic '{0}'." -f $name) }
            if ($isBuiltin) { $expectedParameters = @($target.ParameterTypes) }
            else { $expectedParameters = @($target.Parameters | ForEach-Object { [string]$_.Type }) }
            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function '{0}' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {
                if ($callArguments[$argIndex].Type -ne $expectedParameters[$argIndex]) { Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("Argument {0} of '{1}' must be {2}, not {3}." -f ($argIndex + 1), $name, $expectedParameters[$argIndex], $callArguments[$argIndex].Type) }
            }
            $builtinName = ''
            $returnType = 'Integer'
            if ($isBuiltin) { $builtinName = [string]$target.Builtin; $returnType = [string]$target.ReturnType }
            return (New-AstNode -Kind 'Call' -Type $returnType -Name $name -Builtin $builtinName -Arguments ($callArguments.ToArray()) -Line $token.Line -Column $token.Column)
        }
        $symbol = Find-Variable -Name $name
        if ($null -eq $symbol) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined variable '{0}'." -f $name) }
        return (New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq '(') { Move-NextToken | Out-Null; $value = Parse-Expression; $null = Expect-Text -Text ')' -Description "')'"; return $value }
    Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected an integer, string, variable, function call, or parenthesized expression; found '{0}'." -f $token.Text)
}
function Parse-Unary {
    $token = Get-CurrentToken
    if ($token.Text -ceq '+' -or $token.Text -ceq '-') {
        $operator = Move-NextToken; $next = Get-CurrentToken
        if ($operator.Text -ceq '-' -and $next.Kind -eq 'Integer' -and $next.Text -ceq '2147483648') { Move-NextToken | Out-Null; return (New-IntegerNode -Value ([long]([int]::MinValue)) -Line $operator.Line -Column $operator.Column) }
        $operand = Parse-Unary
        if ($operand.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Unary operator '{0}' requires an integer operand." -f $operator.Text) }
        return (New-AstNode -Kind 'Unary' -Type 'Integer' -Operator ([string]$operator.Text) -Operand $operand -Line $operator.Line -Column $operator.Column)
    }
    return (Parse-Primary)
}
function Parse-Term {
    $value = Parse-Unary
    while ((Test-CurrentText '*') -or (Test-CurrentText '/')) {
        $operator = Move-NextToken; $right = Parse-Unary
        if ($value.Type -ne 'Integer' -or $right.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires integer operands." -f $operator.Text) }
        $value = New-AstNode -Kind 'Binary' -Type 'Integer' -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-AdditiveExpression {
    $value = Parse-Term
    while ((Test-CurrentText '+') -or (Test-CurrentText '-')) {
        $operator = Move-NextToken; $right = Parse-Term
        if ($value.Type -ne 'Integer' -or $right.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires integer operands." -f $operator.Text) }
        $value = New-AstNode -Kind 'Binary' -Type 'Integer' -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-Expression {
    $left = Parse-AdditiveExpression
    $operatorToken = Get-CurrentToken
    $comparisonOperators = @('<', '>', '<=', '>=', '==', '!=')
    if ($comparisonOperators -contains $operatorToken.Text) {
        $operator = Move-NextToken
        $right = Parse-AdditiveExpression
        if ($left.Type -ne 'Integer' -or $right.Type -ne 'Integer') {
            Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Comparison '{0}' requires integer operands." -f $operator.Text)
        }
        $next = Get-CurrentToken
        if ($comparisonOperators -contains $next.Text) {
            Throw-SourceError -Line $next.Line -Column $next.Column -Message 'Chained comparisons are not supported; use a nested if or while statement.'
        }
        return (New-AstNode -Kind 'Comparison' -Type 'Integer' -Operator ([string]$operator.Text) -Left $left -Right $right -Line $operator.Line -Column $operator.Column)
    }
    return $left
}
function Get-ConstantValue {
    param([object] $Node)
    if ($Node.Kind -eq 'Integer') { return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = [long]$Node.Value } }
    if ($Node.Kind -eq 'String') { return [pscustomobject]@{ Known = $true; Type = 'String'; Value = [string]$Node.Value } }
    if ($Node.Kind -eq 'Variable' -or $Node.Kind -eq 'Call') { return [pscustomobject]@{ Known = $false; Type = $Node.Type; Value = $null } }
    if ($Node.Kind -eq 'Unary') {
        $child = Get-ConstantValue -Node $Node.Operand
        if (-not $child.Known) { return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null } }
        $number = [long]$child.Value; if ($Node.Operator -eq '-') { $number = -$number }
        if ($number -lt [int]::MinValue -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer result is outside the supported signed 32-bit range.' }
        return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = $number }
    }
    if ($Node.Kind -eq 'Comparison') {
        $left = Get-ConstantValue -Node $Node.Left
        $right = Get-ConstantValue -Node $Node.Right
        if (-not $left.Known -or -not $right.Known) {
            return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null }
        }
        $a = [long]$left.Value
        $b = [long]$right.Value
        switch ($Node.Operator) {
            '<'  { $result = ($a -lt $b) }
            '>'  { $result = ($a -gt $b) }
            '<=' { $result = ($a -le $b) }
            '>=' { $result = ($a -ge $b) }
            '==' { $result = ($a -eq $b) }
            '!=' { $result = ($a -ne $b) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
        }
        return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = [long]([int]$result) }
    }
    if ($Node.Kind -eq 'Binary') {
        $left = Get-ConstantValue -Node $Node.Left; $right = Get-ConstantValue -Node $Node.Right
        if (-not $left.Known -or -not $right.Known) { return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null } }
        $a = [long]$left.Value; $b = [long]$right.Value
        switch ($Node.Operator) {
            '+' { $number = $a + $b }
            '-' { $number = $a - $b }
            '*' { $number = $a * $b }
            '/' { if ($b -eq 0) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Division by zero is not allowed.' }; $number = [long][Math]::Truncate(([double]$a / [double]$b)) }
            default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported operator '{0}'." -f $Node.Operator) }
        }
        if ($number -lt [int]::MinValue -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer result is outside the supported signed 32-bit range.' }
        return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = $number }
    }
    return [pscustomobject]@{ Known = $false; Type = $Node.Type; Value = $null }
}
function Validate-ConstantArithmetic { param([object] $Node) $null = Get-ConstantValue -Node $Node }
function Load-Module {
    param([string] $Path, [bool] $IsRoot = $false)
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($script:ModuleMap.ContainsKey($full)) {
        $existing = $script:ModuleMap[$full]
        if ($existing.State -eq 'Loading') { throw "Cyclic module import detected at: $full" }
        if ($IsRoot) { $existing.IsRoot = $true }
        return $existing
    }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Imported module was not found: $full" }
    $module = [pscustomobject]@{ Path = $full; Tokens = $null; Imports = [System.Collections.Generic.List[string]]::new(); BodyStartIndex = 0; IsRoot = $IsRoot; State = 'Loading' }
    $script:ModuleMap.Add($full, $module); $script:Modules.Add($module)
    $script:SourceDisplay = $full
    $sourceText = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
    Initialize-Tokens -Text $sourceText
    $module.Tokens = $script:Tokens.ToArray()
    $index = 0
    while ($index -lt $module.Tokens.Length -and $module.Tokens[$index].Kind -ne 'EOF') {
        $script:SourceDisplay = $full
        $token = $module.Tokens[$index]
        if ($token.Kind -ne 'Identifier' -or $token.Text -cne 'import') { break }
        if (($index + 2) -ge $module.Tokens.Length) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "Expected import 'relative-module.sharnou'; at the start of a module."
        }
        if ($module.Tokens[$index + 1].Kind -ne 'String' -or $module.Tokens[$index + 2].Text -cne ';') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "Expected import 'relative-module.sharnou'; at the start of a module."
        }
        $importName = [string]$module.Tokens[$index + 1].Value
        if ([System.IO.Path]::IsPathRooted($importName)) { Throw-SourceError -Line $module.Tokens[$index + 1].Line -Column $module.Tokens[$index + 1].Column -Message 'Module imports must be relative paths.' }
        $target = [System.IO.Path]::GetFullPath((Join-Path ([System.IO.Path]::GetDirectoryName($full)) $importName))
        $module.Imports.Add($target)
        $null = Load-Module -Path $target -IsRoot $false
        $index += 3
    }
    $module.BodyStartIndex = $index
    $module.State = 'Loaded'
    return $module
}
function Collect-FunctionHeaders {
    param([object] $Module)
    $tokens = $Module.Tokens; $i = [int]$Module.BodyStartIndex; $depth = 0
    while ($i -lt $tokens.Length -and $tokens[$i].Kind -ne 'EOF') {
        $token = $tokens[$i]
        $fnToken = $null; $exported = $false; $functionStart = $i
        if ($depth -eq 0 -and $token.Kind -eq 'Identifier' -and $token.Text -ceq 'export') {
            if (($i + 1) -ge $tokens.Length -or $tokens[$i + 1].Text -cne 'fn') {
                $script:SourceDisplay = $Module.Path
                Throw-SourceError -Line $token.Line -Column $token.Column -Message "Expected 'fn' after export."
            }
            $exported = $true; $fnToken = $tokens[$i + 1]; $i += 2
        } elseif ($depth -eq 0 -and $token.Kind -eq 'Identifier' -and $token.Text -ceq 'fn') {
            $fnToken = $token; $i++
        }
        if ($null -ne $fnToken) {
            if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $fnToken.Line -Column $fnToken.Column -Message 'Expected a function name after fn.' }
            $nameToken = $tokens[$i]; $name = [string]$nameToken.Text; $i++
            if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'pointer') -contains $name) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Reserved keyword cannot be used as a function name.' }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne '(') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected '(' after function name." }; $i++
            $params = [System.Collections.Generic.List[object]]::new(); $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($i -lt $tokens.Length -and $tokens[$i].Text -cne ')') {
                while ($true) {
                    $parameterType = 'Integer'
                    if ($i -lt $tokens.Length -and $tokens[$i].Kind -eq 'Identifier' -and $tokens[$i].Text -ceq 'int') {
                        $parameterType = 'Integer'; $i++
                    } elseif ($i -lt $tokens.Length -and $tokens[$i].Kind -eq 'Identifier' -and $tokens[$i].Text -ceq 'string') {
                        $parameterType = 'String'; $i++
                    } elseif ($i -lt $tokens.Length -and $tokens[$i].Kind -eq 'Identifier' -and $tokens[$i].Text -ceq 'pointer') {
                        $parameterType = 'Pointer'; $i++
                    }
                    if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; $cur = $tokens[[Math]::Min($i, $tokens.Length - 1)]; Throw-SourceError -Line $cur.Line -Column $cur.Column -Message 'Expected a parameter name after the optional int/string/pointer type.' }
                    $paramToken = $tokens[$i]
                    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'int', 'string', 'pointer') -contains $paramToken.Text) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Reserved keyword/type cannot be used as a parameter name.' }
                    if (-not $seen.Add([string]$paramToken.Text)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message ("Duplicate parameter '{0}'." -f $paramToken.Text) }
                    $params.Add([pscustomobject]@{ Text=[string]$paramToken.Text; Type=$parameterType; Line=[int]$paramToken.Line; Column=[int]$paramToken.Column }); $i++
                    if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ',') { $i++; continue }; break
                }
            }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne ')') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected ')' after function parameters." }; $i++
            $abiRegisterCount = 0
            foreach ($parameter in $params) { if ($parameter.Type -eq 'String') { $abiRegisterCount += 2 } else { $abiRegisterCount++ } }
            if ($abiRegisterCount -gt 4) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Sharnou functions support at most four Windows x64 integer argument-register slots; string parameters consume two slots (pointer and byte length), while integer and pointer parameters each consume one slot.' }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne '{') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected '{' to start the function body." }
            $bodyOpen = $i; $i++; $braceDepth = 1
            while ($i -lt $tokens.Length -and $braceDepth -gt 0) {
                if ($tokens[$i].Text -ceq '{') { $braceDepth++ }
                elseif ($tokens[$i].Text -ceq '}') { $braceDepth-- }
                $i++
            }
            if ($braceDepth -ne 0) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Unterminated function body; expected }.' }
            $bodyClose = $i - 1
            if ($script:Builtins.ContainsKey($name)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function name '{0}' is reserved for a Sharnou standard-library intrinsic." -f $name) }; if ($script:Functions.ContainsKey($name)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' is already defined in another module or scope." -f $name) }
            $index = $script:FunctionIndex; $script:FunctionIndex++
            $functionObject = [pscustomobject]@{ Name = $name; ModulePath = $Module.Path; Module = $Module; HeaderIndex = [int]$functionStart; BodyOpenIndex = $bodyOpen; BodyCloseIndex = $bodyClose; Parameters = $params.ToArray(); Label = ("__sharnou_fn_{0}_{1}" -f $index, $name); Context = $null; BodyStatements = @(); ReturnExpression = $null; Exported = [bool]$exported; Index = $index }
            $script:Functions.Add($name, $functionObject)
            continue
        }
        if ($token.Text -ceq '{') { $depth++ }
        elseif ($token.Text -ceq '}') { $depth-- }
        $i++
    }
}
function Parse-BlockStatement {
    $open = Expect-Text -Text '{' -Description "'{' to start a lexical block"
    Push-Scope; $script:BlockDepth++
    $statements = [System.Collections.Generic.List[object]]::new()
    while (-not (Test-CurrentText '}')) {
        $token = Get-CurrentToken
        if ($token.Kind -eq 'EOF') { Throw-SourceError -Line $open.Line -Column $open.Column -Message 'Unterminated block; expected }.' }
        $statements.Add((Parse-Statement))
    }
    $null = Expect-Text -Text '}' -Description "'}' to close a lexical block"
    $script:BlockDepth--; Pop-Scope
    return (New-Statement -Kind 'Block' -Statements ($statements.ToArray()) -Line $open.Line -Column $open.Column)
}
function Parse-Statement {
    $token = Get-CurrentToken
    if ($token.Text -ceq '{') { return (Parse-BlockStatement) }
    if ($token.Kind -ne 'Identifier') { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected a statement; found '{0}'." -f $token.Text) }
    if ($token.Text -ceq 'import' -or $token.Text -ceq 'fn') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imports and function definitions are only valid at module scope.' }
    if ($token.Text -ceq 'if') {
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '(' -Description "'(' after if"
        $condition = Parse-Expression
        if ($condition.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'if condition must be an integer expression or comparison.' }
        Validate-ConstantArithmetic -Node $condition
        $null = Expect-Text -Text ')' -Description "')' after if condition"
        $thenBlock = Parse-BlockStatement
        $elseStatements = @()
        if (Test-CurrentText 'else') {
            Move-NextToken | Out-Null
            $elseBlock = Parse-BlockStatement
            $elseStatements = @($elseBlock.Statements)
        }
        return (New-Statement -Kind 'If' -Expression $condition -Statements @($thenBlock.Statements) -ElseStatements $elseStatements -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'while') {
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '(' -Description "'(' after while"
        $condition = Parse-Expression
        if ($condition.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'while condition must be an integer expression or comparison.' }
        Validate-ConstantArithmetic -Node $condition
        $null = Expect-Text -Text ')' -Description "')' after while condition"
        $body = Parse-BlockStatement
        return (New-Statement -Kind 'While' -Expression $condition -Statements @($body.Statements) -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'print') {
        Move-NextToken | Out-Null; $null = Expect-Text -Text '(' -Description "'(' after print"; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression
        if ($expression.Type -notin @('Integer','String')) { Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'print accepts only Integer or String expressions; pointer values require an explicit pointer operation.' }
        $null = Expect-Text -Text ')' -Description "')' after print expression"; $null = Expect-Text -Text ';' -Description "';' after print statement"
        return (New-Statement -Kind 'Print' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'let') {
        Move-NextToken | Out-Null; $nameToken = Get-CurrentToken
        if ($nameToken.Kind -ne 'Identifier' -or @('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'pointer') -contains $nameToken.Text) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected a variable name after 'let'." }
        Move-NextToken | Out-Null; $name = [string]$nameToken.Text
        $null = Expect-Text -Text '=' -Description "'=' in variable declaration"
        $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after variable declaration"
        $symbol = Declare-Variable -Name $name -Type $expression.Type -Line $nameToken.Line -Column $nameToken.Column
        return (New-Statement -Kind 'Let' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
    }
    if ($token.Text -ceq 'return') {
        if ($null -eq $script:CurrentFunction) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return is only valid inside a function.' }
        if ($script:BlockDepth -ne 0) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return must appear at the top level of a function body in the current language subset.' }
        Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression
        if ($expression.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Function return values must be integers in the current language subset.' }
        $null = Expect-Text -Text ';' -Description "';' after return statement"
        return (New-Statement -Kind 'Return' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'pointer') -contains $token.Text) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Reserved keyword cannot be used as a variable name.' }
    $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    if (-not (Test-CurrentText '=')) { $next = Get-CurrentToken; Throw-SourceError -Line $next.Line -Column $next.Column -Message ("Expected '=' after variable name '{0}'; only assignment, declarations, and print statements are supported." -f $name) }
    $symbol = Find-Variable -Name $name
    if ($null -eq $symbol) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Cannot assign to undefined variable '{0}'. Use let to declare it first." -f $name) }
    Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after assignment"
    if ($symbol.Type -ne $expression.Type) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Assignment changes variable '{0}' from {1} to {2}; variable types are fixed after declaration." -f $name, $symbol.Type, $expression.Type) }
    return (New-Statement -Kind 'Assign' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
}
function Parse-FunctionDeclaration {
    $oldScopes = $script:Scopes; $oldContext = $script:ActiveContext; $oldFunction = $script:CurrentFunction; $oldBlockDepth = $script:BlockDepth
    if (Test-CurrentText 'export') { Move-NextToken | Out-Null }
    $fnToken = Move-NextToken
    if ($fnToken.Text -cne 'fn') { Throw-SourceError -Line $fnToken.Line -Column $fnToken.Column -Message "Expected 'fn' in function declaration." }
    $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    if (-not $script:Functions.ContainsKey($name)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' was not registered during declaration scan." -f $name) }
    $func = $script:Functions[$name]
    if (-not [string]::Equals($func.ModulePath, $script:CurrentModule.Path, [System.StringComparison]::OrdinalIgnoreCase)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Internal module/function ownership mismatch.' }
    $null = Expect-Text -Text '(' -Description "'(' after function name"
    $paramSpecs = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-CurrentText ')')) {
        while ($true) {
            $parameterType = 'Integer'
            $typeToken = Get-CurrentToken
            if ($typeToken.Kind -eq 'Identifier' -and $typeToken.Text -ceq 'int') {
                $parameterType = 'Integer'; Move-NextToken | Out-Null
            } elseif ($typeToken.Kind -eq 'Identifier' -and $typeToken.Text -ceq 'string') {
                $parameterType = 'String'; Move-NextToken | Out-Null
            } elseif ($typeToken.Kind -eq 'Identifier' -and $typeToken.Text -ceq 'pointer') {
                $parameterType = 'Pointer'; Move-NextToken | Out-Null
            }
            $paramToken = Get-CurrentToken
            if ($paramToken.Kind -ne 'Identifier' -or @('int','string','pointer','print','let','fn','return','import','if','else','while') -contains $paramToken.Text) {
                Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Expected a non-reserved parameter name after the optional int/string/pointer type.'
            }
            $paramSpecs.Add([pscustomobject]@{Text=[string]$paramToken.Text;Type=$parameterType;Line=[int]$paramToken.Line;Column=[int]$paramToken.Column})
            Move-NextToken | Out-Null
            if (Test-CurrentText ',') { Move-NextToken | Out-Null; continue }; break
        }
    }
    $null = Expect-Text -Text ')' -Description "')' after parameters"
    if ($paramSpecs.Count -ne $func.Parameters.Count) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function header changed between declaration scan and parse.' }
    for ($i = 0; $i -lt $paramSpecs.Count; $i++) {
        if ($paramSpecs[$i].Text -cne $func.Parameters[$i].Text -or $paramSpecs[$i].Type -cne $func.Parameters[$i].Type) {
            Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function parameter name or type changed between declaration scan and parse.'
        }
    }
    $open = Expect-Text -Text '{' -Description "'{' before function body"
    $script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope; $script:BlockDepth = 0; $script:CurrentFunction = $func
    $context = [pscustomobject]@{ Name = $name; FunctionId = ('function:' + [string]$func.Index + ':' + $name); RuntimeFailureLabel = ('__runtime_fail_fn_' + [string]$func.Index); SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = [System.Collections.Generic.List[object]]::new() }
    $script:ActiveContext = $context
    for ($i = 0; $i -lt $paramSpecs.Count; $i++) {
        $pt = $func.Parameters[$i]
        $symbol = Declare-Variable -Name $paramSpecs[$i].Text -Type $pt.Type -Line $pt.Line -Column $pt.Column
        if ($symbol.Slot -ne $i) { throw 'Internal parameter slot assignment error.' }
    }
    $returnExpression = $null
    while (-not (Test-CurrentText '}')) {
        $current = Get-CurrentToken
        if ($current.Kind -eq 'EOF') { Throw-SourceError -Line $open.Line -Column $open.Column -Message 'Unterminated function body; expected }.' }
        $statement = Parse-Statement
        if ($statement.Kind -eq 'Return') {
            $returnExpression = $statement.Expression
            if (-not (Test-CurrentText '}')) { $next = Get-CurrentToken; Throw-SourceError -Line $next.Line -Column $next.Column -Message 'return must be the final statement in a function in the current language subset.' }
            break
        }
        $context.Statements.Add($statement)
    }
    $null = Expect-Text -Text '}' -Description "'}' after function body"
    if ($null -eq $returnExpression) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' must end with 'return integerExpression;'." -f $name) }
    if ($returnExpression.Type -ne 'Integer') { Throw-SourceError -Line $returnExpression.Line -Column $returnExpression.Column -Message 'Function return values are Integer-only in the current language ABI; pointer returns are not implicitly converted.' }
    $func.Context = $context; $func.BodyStatements = $context.Statements.ToArray(); $func.ReturnExpression = $returnExpression
    $script:Scopes = $oldScopes; $script:ActiveContext = $oldContext; $script:CurrentFunction = $oldFunction; $script:BlockDepth = $oldBlockDepth
}
function Parse-Module {
    param([object] $Module)
    $script:CurrentModule = $Module; $script:SourceDisplay = $Module.Path; $script:Tokens = $Module.Tokens; $script:TokenIndex = [int]$Module.BodyStartIndex
    while ((Get-CurrentToken).Kind -ne 'EOF') {
        $token = Get-CurrentToken
        if ($token.Kind -eq 'Identifier' -and ($token.Text -ceq 'fn' -or $token.Text -ceq 'export')) { Parse-FunctionDeclaration; continue }
        if ($script:OutputKind -eq 'DynamicLibrary') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Dynamic-library source may contain function declarations only; executable top-level statements are not supported.'
        }
        if (-not $Module.IsRoot) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imported modules may contain function definitions and imports only; executable statements belong in the root source.' }
        $statement = Parse-Statement
        $script:MainStatements.Add($statement)
    }
}
function Get-ExpressionNodeCount {
    param([object] $Node)
    if ($null -eq $Node) { return 0 }
    $count = 1
    if ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') { $count += (Get-ExpressionNodeCount -Node $Node.Left); $count += (Get-ExpressionNodeCount -Node $Node.Right) }
    elseif ($Node.Kind -eq 'Unary') { $count += (Get-ExpressionNodeCount -Node $Node.Operand) }
    elseif ($Node.Kind -eq 'Call') { foreach ($arg in $Node.Arguments) { $count += (Get-ExpressionNodeCount -Node $arg) } }
    return [int]$count
}
function Get-StatementsNodeCount {
    param([object[]] $Statements, [object] $ReturnExpression = $null)
    $count = 0
    foreach ($statement in $Statements) {
        if ($null -ne $statement.Expression) { $count += (Get-ExpressionNodeCount -Node $statement.Expression) }
        if ($null -ne $statement.Statements -and $statement.Statements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.Statements) }
        if ($null -ne $statement.ElseStatements -and $statement.ElseStatements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.ElseStatements) }
    }
    if ($null -ne $ReturnExpression) { $count += (Get-ExpressionNodeCount -Node $ReturnExpression) }
    return [int]$count
}
function Add-BuiltinOccurrenceFromExpression {
    param([object] $Node, [string] $BuiltinName, [System.Collections.Generic.List[object]] $Matches)
    if ($null -eq $Node) { return }
    if ($Node.Kind -eq 'Call') {
        $builtinProperty = $Node.PSObject.Properties['Builtin']
        if ($null -ne $builtinProperty -and [string]$builtinProperty.Value -ceq $BuiltinName) { $Matches.Add($Node) }
        $argumentProperty = $Node.PSObject.Properties['Arguments']
        if ($null -ne $argumentProperty) {
            foreach ($argument in @($argumentProperty.Value)) { Add-BuiltinOccurrenceFromExpression -Node $argument -BuiltinName $BuiltinName -Matches $Matches }
        }
    } elseif ($Node.Kind -eq 'Unary') {
        $operandProperty = $Node.PSObject.Properties['Operand']
        if ($null -ne $operandProperty) { Add-BuiltinOccurrenceFromExpression -Node $operandProperty.Value -BuiltinName $BuiltinName -Matches $Matches }
    } elseif ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') {
        $leftProperty = $Node.PSObject.Properties['Left']
        $rightProperty = $Node.PSObject.Properties['Right']
        if ($null -ne $leftProperty) { Add-BuiltinOccurrenceFromExpression -Node $leftProperty.Value -BuiltinName $BuiltinName -Matches $Matches }
        if ($null -ne $rightProperty) { Add-BuiltinOccurrenceFromExpression -Node $rightProperty.Value -BuiltinName $BuiltinName -Matches $Matches }
    }
}
function Get-ExpressionCallCount {
    param([object] $Node)
    if ($null -eq $Node) { return 0 }
    $count = if ($Node.Kind -eq 'Call') { 1 } else { 0 }
    if ($Node.Kind -eq 'Call') {
        foreach ($argument in @($Node.Arguments)) { $count += Get-ExpressionCallCount -Node $argument }
    } elseif ($Node.Kind -eq 'Unary') {
        $count += Get-ExpressionCallCount -Node $Node.Operand
    } elseif ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') {
        $count += Get-ExpressionCallCount -Node $Node.Left
        $count += Get-ExpressionCallCount -Node $Node.Right
    }
    return [int]$count
}
function Add-BuiltinOccurrenceFromStatements {
    param([object[]] $Statements, [string] $BuiltinName, [System.Collections.Generic.List[object]] $Matches)
    foreach ($statement in $Statements) {
        $expressionProperty = $statement.PSObject.Properties['Expression']
        $nestedProperty = $statement.PSObject.Properties['Statements']
        $elseProperty = $statement.PSObject.Properties['ElseStatements']
        if ($null -ne $expressionProperty -and $null -ne $expressionProperty.Value) {
            Add-BuiltinOccurrenceFromExpression -Node $expressionProperty.Value -BuiltinName $BuiltinName -Matches $Matches
        }
        if ($null -ne $nestedProperty -and $null -ne $nestedProperty.Value -and @($nestedProperty.Value).Count -gt 0) {
            Add-BuiltinOccurrenceFromStatements -Statements @($nestedProperty.Value) -BuiltinName $BuiltinName -Matches $Matches
        }
        if ($null -ne $elseProperty -and $null -ne $elseProperty.Value -and @($elseProperty.Value).Count -gt 0) {
            Add-BuiltinOccurrenceFromStatements -Statements @($elseProperty.Value) -BuiltinName $BuiltinName -Matches $Matches
        }
    }
}
function Align-Up {
    param([int] $Value, [int] $Alignment)
    if ($Value -lt 0 -or $Alignment -le 0) { throw 'Invalid alignment request.' }
    return [int]([Math]::Ceiling([double]$Value / [double]$Alignment) * $Alignment)
}
function Emit-Bytes { param([byte[]] $Bytes) $script:Code.AddRange($Bytes) }
function Emit-I32 { param([long] $Value) if ($Value -lt [int]::MinValue -or $Value -gt [int]::MaxValue) { throw "Internal signed 32-bit immediate or displacement is out of range: $Value" }; $script:Code.AddRange([BitConverter]::GetBytes([int32]$Value)) }
function Emit-CallIat {
    param([UInt32] $TargetRva)
    # Call sites pass the stable Milestone 4 import RVA (base 0x3000).
    # Defer the displacement until the linker has selected the final .idata RVA.
    if ($TargetRva -lt 0x3000 -or $TargetRva -ge 0x4000) { throw ("Invalid canonical IAT target RVA: 0x{0:X8}." -f $TargetRva) }
    Emit-Bytes -Bytes ([byte[]]@(0xFF, 0x15))
    $dispOffset = $script:Code.Count
    Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Iat'; DispOffset = $dispOffset; TargetOffset = [int]([long]$TargetRva - 0x3000) })
}
function Emit-DataAddress {
    param([object] $DataItem)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x05)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Data'; DispOffset = $dispOffset; Target = $DataItem })
}
function Get-ActiveFailureLabel {
    if ($null -eq $script:ActiveContext -or [string]::IsNullOrEmpty([string]$script:ActiveContext.RuntimeFailureLabel)) { throw 'Runtime-failure edge emitted without an owning function/entry context.' }
    return [string]$script:ActiveContext.RuntimeFailureLabel
}
function Emit-JumpConditional {
    param([byte] $ConditionCode, [string] $Label)
    if ($null -eq $script:ActiveContext) { throw 'Conditional branch emitted without an owning function/entry context.' }
    $sourceOffset = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x0F, $ConditionCode)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; EdgeKind = 'conditional'; SourceOffset = $sourceOffset; OwnerFunctionId = [string]$script:ActiveContext.FunctionId; DispOffset = $dispOffset; Target = $Label })
}
function Emit-Jump {
    param([string] $Label)
    if ($null -eq $script:ActiveContext) { throw 'Unconditional branch emitted without an owning function/entry context.' }
    $sourceOffset = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0xE9)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; EdgeKind = 'unconditional'; SourceOffset = $sourceOffset; OwnerFunctionId = [string]$script:ActiveContext.FunctionId; DispOffset = $dispOffset; Target = $Label })
}
function New-UniqueLabel {
    param([string] $Prefix)
    $label = '__' + $Prefix + '_' + [string]$script:UniqueLabel
    $script:UniqueLabel++
    return $label
}
function Emit-StackArgumentImmediate {
    param([int] $Offset, [long] $Value)
    if ($Offset -lt 0x20 -or $Offset -gt 0x78 -or ($Offset % 8) -ne 0) { throw "Invalid Windows x64 stack argument offset: $Offset" }
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC7, 0x44, 0x24, [byte]$Offset)); Emit-I32 -Value $Value
}
function Emit-StackArgumentRax {
    param([int] $Offset)
    if ($Offset -lt 0x20 -or $Offset -gt 0x78 -or ($Offset % 8) -ne 0) { throw "Invalid Windows x64 stack argument offset: $Offset" }
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x44, 0x24, [byte]$Offset))
}
function Emit-LoadRdiFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRdiFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadRsiFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRsiFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadRbxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x9D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRbxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x9D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaRaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaR8CodeLabel {
    param([string] $Label)
    if ($null -eq $script:ActiveContext) { throw 'Code-address reference emitted without an owning function/entry context.' }
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8D, 0x05)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'CodeAddress'; OwnerFunctionId = [string]$script:ActiveContext.FunctionId; DispOffset = $dispOffset; Target = $Label })
}
function Emit-LeaRdxCodeLabel {
    param([string] $Label)
    if ($null -eq $script:ActiveContext) { throw 'Code-address reference emitted without an owning function/entry context.' }
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x15)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'CodeAddress'; OwnerFunctionId = [string]$script:ActiveContext.FunctionId; DispOffset = $dispOffset; Target = $Label })
}
function Emit-LoadR8Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-CallFunction {
    param([string] $Name)
    if ($null -eq $script:ActiveContext) { throw 'Function call emitted without an owning function/entry context.' }
    if (-not $script:Functions.ContainsKey($Name)) { throw "Internal linker error: unresolved function symbol '$Name'." }
    $sourceOffset = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0xE8)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $targetFunction = $script:Functions[$Name]
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Call'; EdgeKind = 'call'; SourceOffset = $sourceOffset; OwnerFunctionId = [string]$script:ActiveContext.FunctionId; TargetFunctionId = [string]$targetFunction.Context.FunctionId; DispOffset = $dispOffset; Target = $targetFunction.Label })
}
function Mark-CodeLabel { param([string] $Label) if ($script:CodeLabels.ContainsKey($Label)) { throw "Duplicate internal code label: $Label" }; $script:CodeLabels.Add($Label, $script:Code.Count); $owner = $null; if ($null -ne $script:ActiveContext) { $owner = [string]$script:ActiveContext.FunctionId }; $script:CodeLabelOwners.Add($Label, $owner) }
function Get-FrameDisp {
    param([int] $SlotPosition)
    if ($null -eq $script:ActiveContext -or $SlotPosition -lt 0 -or $SlotPosition -ge [int]$script:ActiveContext.SubAllocationBytes) { throw "Invalid stack-frame slot position: $SlotPosition" }
    $disp = [long]$SlotPosition - 0xF0
    if ($disp -lt [int]::MinValue -or $disp -gt [int]::MaxValue) { throw "Frame displacement is outside signed disp32: $disp" }
    return [int32]$disp
}
function Emit-LoadEaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadEdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEcxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRcx64Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRdx64Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreR8Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreR9Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-MoveEaxToWin64ArgumentRegister {
    param([int] $RegisterIndex)
    switch ($RegisterIndex) {
        0 { Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) } # ECX
        1 { Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC2)) } # EDX
        2 { Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0)) } # R8D
        3 { Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC1)) } # R9D
        default { throw "Invalid Windows x64 integer argument register index: $RegisterIndex" }
    }
}
function Emit-MoveRaxToWin64ArgumentRegister {
    param([int] $RegisterIndex)
    switch ($RegisterIndex) {
        0 { Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)) } # RCX
        1 { Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)) } # RDX
        2 { Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0)) } # R8
        3 { Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1)) } # R9
        default { throw "Invalid Windows x64 pointer argument register index: $RegisterIndex" }
    }
}
function Emit-StoreR8dFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x44, 0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreR9dFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x44, 0x89, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadRaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreRaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadRcxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaRcxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaRdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaR9Frame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8D, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreBits32Frame {
    param([int] $SlotPosition, [UInt32] $Value)
    Emit-Bytes -Bytes ([byte[]]@(0xC7, 0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition)
    $script:Code.AddRange([BitConverter]::GetBytes([UInt32]$Value))
}
function Emit-StoreZero64Frame {
    param([int] $SlotPosition)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC7, 0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition)
    Emit-I32 -Value 0
}
function Emit-StoreImm64Frame {
    param([int] $SlotPosition, [UInt64] $Value)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0xB8))
    $script:Code.AddRange([BitConverter]::GetBytes([UInt64]$Value))
    Emit-StoreRaxFrame -SlotPosition $SlotPosition
}
function Register-DataConstant {
    param([string] $Value)
    if ($script:DataMap.ContainsKey($Value)) { return $script:DataMap[$Value] }
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Value); $itemBytes = [byte[]]::new($bytes.Length + 1)
    if ($bytes.Length -gt 0) { [System.Buffer]::BlockCopy($bytes, 0, $itemBytes, 0, $bytes.Length) }
    $item = [pscustomobject]@{ Value = $Value; Offset = $script:DataLength; Bytes = $itemBytes }
    $script:DataItems.Add($item); $script:DataMap.Add($Value, $item); $script:DataLength += $itemBytes.Length
    return $item
}
function Get-TempSlotPosition {
    param([int] $Depth)
    return [int](0x80 + ([int]$script:ActiveContext.SlotCount * 16) + ($Depth * 16))
}
function Emit-CreateFileForPath {
    param([int] $PathSlot)
    Emit-LoadRaxFrame -SlotPosition $PathSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)) # RCX = path
    Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x00, 0x00, 0x00, 0x80)) # GENERIC_READ
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x01, 0x00, 0x00, 0x00)) # FILE_SHARE_READ
    Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9)) # lpSecurityAttributes = NULL
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x40))
    Emit-StackArgumentImmediate -Offset 0x20 -Value 3 # OPEN_EXISTING
    Emit-StackArgumentImmediate -Offset 0x28 -Value 0x80 # FILE_ATTRIBUTE_NORMAL
    Emit-StackArgumentImmediate -Offset 0x30 -Value 0
    Emit-CallIat -TargetRva ([UInt32]0x30A0) # CreateFileA
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x40))
}
function Emit-BuiltinArguments {
    param([object] $Node, [int] $BaseDepth)
    for ($i = 0; $i -lt $Node.Arguments.Count; $i++) {
        $argument = $Node.Arguments[$i]
        if ($argument.Type -eq 'String') {
            Emit-StringExpression -Node $argument
            $slot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-StoreRaxFrame -SlotPosition $slot
            Emit-StoreEdxFrame -SlotPosition ($slot + 8)
        } elseif ($argument.Type -eq 'Pointer') {
            Emit-PointerExpression -Node $argument
            Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        } else {
            Emit-IntegerExpression -Node $argument
            Emit-StoreEaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        }
        $script:TempDepth++
    }
}
function Emit-BuiltinCall {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'StringData' {
            Emit-StringExpression -Node $Node.Arguments[0]
            return
        }
        'SehRaiseExceptionTest' {
            if (-not $script:NativeSehRaiseExceptionTestEnabled) { throw 'sh_seh_raise_test requires -EnableNativeSehRaiseExceptionTest.' }
            if ($Node.Arguments.Count -ne 0) { throw 'sh_seh_raise_test accepts no source arguments.' }
            if ($null -eq $script:ActiveContext -or [string]$script:ActiveContext.Name -cne $script:NativeSehRaiseExceptionOwnerSymbol) { throw 'C2B.1 RaiseException callsite escaped its mapped EHANDLER owner frame.' }
            if ($script:NativeSehRaiseCallSites.Count -ne 0) { throw 'C2B.1 permits exactly one emitted RaiseException callsite.' }
            $envelopePosition = [int]$script:ActiveContext.ScratchPosition
            $argumentsPosition = $envelopePosition + 0x40
            if (($argumentsPosition + 24) -gt [int]$script:ActiveContext.RequiredLocalBytes -or ($argumentsPosition + 24) -gt [int]$script:ActiveContext.SubAllocationBytes) { throw 'C2B.1 stack envelope/argument array exceeds the owner frame extent.' }
            $abiTag = [UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
            $generationCookie = [UInt64]::Parse('C2B1000000000001',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
            # A 24-byte, versioned envelope and the 3 x ULONG_PTR argument vector live in
            # the owner's compiler-reserved frame scratch region, never in parent memory.
            Emit-StoreBits32Frame -SlotPosition $envelopePosition -Value ([UInt32]0x564E4553) # SENV
            Emit-StoreBits32Frame -SlotPosition ($envelopePosition + 4) -Value ([UInt32]0x00180001) # version 1, header size 24
            Emit-StoreBits32Frame -SlotPosition ($envelopePosition + 8) -Value ([UInt32]24)
            Emit-StoreBits32Frame -SlotPosition ($envelopePosition + 12) -Value ([UInt32]0)
            Emit-StoreImm64Frame -SlotPosition ($envelopePosition + 16) -Value $generationCookie
            Emit-StoreImm64Frame -SlotPosition $argumentsPosition -Value $abiTag
            Emit-LeaRaxFrame -SlotPosition $envelopePosition
            Emit-StoreRaxFrame -SlotPosition ($argumentsPosition + 8)
            Emit-StoreImm64Frame -SlotPosition ($argumentsPosition + 16) -Value $generationCookie
            Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x53,0xE0)) # ECX = 0xE0530001
            Emit-Bytes -Bytes ([byte[]]@(0xBA,0x01,0x00,0x00,0x00)) # EDX = EXCEPTION_NONCONTINUABLE
            Emit-Bytes -Bytes ([byte[]]@(0x41,0xB8,0x03,0x00,0x00,0x00)) # R8D = 3 parameters
            Emit-LeaR9Frame -SlotPosition $argumentsPosition
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20)) # preserve 16-byte call alignment; reserve Win64 32-byte shadow space
            $raiseCallOffset = [int]$script:Code.Count
            $raiseIatOffset = if ($script:NativeSehCatchTransferImportTestEnabled) { 0xA0 } else { 0x80 }
            Emit-CallIat -TargetRva ([UInt32](0x3000 + $raiseIatOffset))
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
            Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # only reachable if a debugger resumes the call; normal contract is nonreturning
            $script:NativeSehRaiseCallSites.Add([pscustomobject][ordered]@{
                code_offset = $raiseCallOffset
                owner_function_id = [string]$script:ActiveContext.FunctionId
                owner_symbol = [string]$script:ActiveContext.Name
                envelope_frame_offset = $envelopePosition
                arguments_frame_offset = $argumentsPosition
                envelope_size_bytes = 24
                argument_count = 3
                exception_code = [UInt32]$script:NativeSehRaiseExceptionCode
                exception_flags = [UInt32]1
                abi_tag_hex = '534841524E4F5531'
                generation_cookie_hex = 'C2B1000000000001'
                iat_offset = [int]$raiseIatOffset
            })
            return
        }
        'SehUnwindImportTest' {
            if (-not $script:NativeSehCatchTransferImportTestEnabled) { throw 'sh_seh_unwind_import_test requires -EnableNativeSehCatchTransferImportTest.' }
            if ($Node.Arguments.Count -ne 0) { throw 'sh_seh_unwind_import_test accepts no source arguments.' }
            if ($null -eq $script:ActiveContext -or [string]$script:ActiveContext.Name -cne $script:NativeSehRaiseExceptionOwnerSymbol) {
                throw 'C3.0 RtlUnwindEx import callsite escaped its mapped EHANDLER owner frame.'
            }
            if ($script:NativeSehUnwindCallSites.Count -ne 0) { throw 'C3.0 permits exactly one emitted RtlUnwindEx import callsite.' }
            # C3.0's original all-zero import probe stays unchanged by default.
            # C3.2.1 emits distinct markers only in a static DLL that is load-tested
            # but whose exported owner function is never invoked.
            if ($script:NativeSehTransferPreconditionsTestEnabled) {
                # Model the callback's real inbound Win64 register arguments, then perform
                # the required argument shuffle before the *non-executed* indirect call:
                # inbound RCX=ExceptionRecord, RDX=EstablisherFrame, R8=ContextRecord.
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9,0x66,0x66,0x66,0x66,0x55,0x55,0x55,0x55)) # inbound RCX ExceptionRecord marker
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA,0x22,0x22,0x22,0x22,0x11,0x11,0x11,0x11)) # inbound RDX EstablisherFrame marker
                Emit-Bytes -Bytes ([byte[]]@(0x49,0xB8,0x88,0x88,0x88,0x88,0x77,0x77,0x77,0x77)) # inbound R8 ContextRecord marker
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x30)) # 32-byte shadow + 16-byte stack argument area
                Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x44,0x24,0x20)) # preserve inbound R8 as API argument 5 at [RSP+20h]
                Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC8)) # API argument 3: R8 = inbound RCX ExceptionRecord
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xD1)) # API argument 1: RCX = inbound RDX EstablisherFrame
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xBA,0x44,0x44,0x44,0x44,0x33,0x33,0x33,0x33)) # API argument 2: RDX TargetIp marker
                Emit-Bytes -Bytes ([byte[]]@(0x49,0xB9,0x31,0x55,0x4F,0x4E,0x52,0x41,0x48,0x53)) # API argument 4: R9 ReturnValue sentinel
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x44,0x24,0x28)) # [RSP+28h] argument 6 NULL HistoryTable
            } else {
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9))
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xD2))
                Emit-Bytes -Bytes ([byte[]]@(0x45,0x31,0xC0))
                Emit-Bytes -Bytes ([byte[]]@(0x45,0x31,0xC9))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x30))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x44,0x24,0x20))
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x44,0x24,0x28))
            }
            $unwindCallOffset = [int]$script:Code.Count
            Emit-CallIat -TargetRva ([UInt32]0x30A8) # C3.0 two-import profile: second KERNEL32 thunk
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x30))
            Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
            $script:NativeSehUnwindCallSites.Add([pscustomobject][ordered]@{
                code_offset = $unwindCallOffset
                owner_function_id = [string]$script:ActiveContext.FunctionId
                owner_symbol = [string]$script:ActiveContext.Name
                imported_dll = 'KERNEL32.dll'
                imported_symbol = 'RtlUnwindEx'
                iat_offset = 0xA8
                argument_count = 6
                shadow_space_bytes = 32
                stack_argument_bytes = 16
                stack_allocation_bytes = 48
                call_instruction = 'FF 15 disp32'
                api_invocation_enabled = $false
                api_executed = $false
                abi_probe_only = [bool]$script:NativeSehTransferPreconditionsTestEnabled
                context_record_argument_source = 'CALLBACK_ARGUMENT_R8'
                return_value_sentinel_hex = if ($script:NativeSehTransferPreconditionsTestEnabled) { '0x534841524E4F5531' } else { '' }
                abi_probe_incoming_register_markers = if ($script:NativeSehTransferPreconditionsTestEnabled) { @('RCX=0x5555555566666666','RDX=0x1111111122222222','R8=0x7777777788888888') } else { @() }
                abi_probe_register_markers = if ($script:NativeSehTransferPreconditionsTestEnabled) { @('RCX=0x1111111122222222','RDX=0x3333333344444444','R8=0x5555555566666666','R9=0x534841524E4F5531') } else { @() }
                abi_probe_stack_markers = if ($script:NativeSehTransferPreconditionsTestEnabled) { @('[RSP+0x20]=0x7777777788888888','[RSP+0x28]=0x0000000000000000') } else { @() }
            })
            return
        }
        'StringLength' {
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0)) # EAX = EDX (UTF-8/ASCII byte length)
            return
        }
        'Log' {
            Emit-PrintString -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00))
            return
        }
        'StringEqual' {
            Emit-BuiltinArguments -Node $Node -BaseDepth $baseDepth
            $leftSlot = Get-TempSlotPosition -Depth $baseDepth
            $rightSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
            $notEqual = New-UniqueLabel -Prefix 'string_equal_false'
            $emptyEqual = New-UniqueLabel -Prefix 'string_equal_empty'
            $done = New-UniqueLabel -Prefix 'string_equal_done'
            Emit-LoadEaxFrame -SlotPosition ($leftSlot + 8)
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($rightSlot + 8))
            Emit-Bytes -Bytes ([byte[]]@(0x39, 0xC8)); Emit-JumpConditional -ConditionCode 0x85 -Label $notEqual
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $emptyEqual
            Emit-LoadRsiFrame -SlotPosition $leftSlot; Emit-LoadRdiFrame -SlotPosition $rightSlot
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($leftSlot + 8))
            Emit-Bytes -Bytes ([byte[]]@(0xF3, 0xA6, 0x0F, 0x94, 0xC0, 0x0F, 0xB6, 0xC0)) # REPE CMPSB; SETE AL; MOVZX EAX,AL
            Emit-Jump -Label $done
            Mark-CodeLabel -Label $emptyEqual; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)); Emit-Jump -Label $done
            Mark-CodeLabel -Label $notEqual; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
            Mark-CodeLabel -Label $done
            $script:TempDepth = $baseDepth
            return
        }
    }
    Emit-BuiltinArguments -Node $Node -BaseDepth $baseDepth
    for ($i = 0; $i -lt $Node.Arguments.Count; $i++) { $argSlots.Add((Get-TempSlotPosition -Depth ($baseDepth + $i))) }
    switch ($Node.Builtin) {
        'PointerEqual' {
            $leftSlot = $argSlots[0]
            $rightSlot = $argSlots[1]
            Emit-LoadRaxFrame -SlotPosition $leftSlot
            Emit-LoadRcxFrame -SlotPosition $rightSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8,0x0F,0x94,0xC0,0x0F,0xB6,0xC0)) # CMP RAX,RCX; SETE AL; MOVZX EAX,AL
            $script:TempDepth = $baseDepth
            return
        }
        'AbiPointerHigh32' {
            if (-not $script:EnableInternalAbiTestIntrinsics) { throw 'Internal pointer-width ABI test intrinsic used without its explicit compiler test switch.' }
            $pointerSlot = $argSlots[0]
            Emit-LoadRaxFrame -SlotPosition $pointerSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0xC1,0xE8,0x20,0x85,0xC0,0x0F,0x95,0xC0,0x0F,0xB6,0xC0)) # SHR RAX,32; TEST EAX,EAX; SETNE AL; MOVZX EAX,AL
            $script:TempDepth = $baseDepth
            return
        }
        'AbiTestRbxClobber' {
            if (-not $script:EnableInternalAbiTestIntrinsics) { throw 'Internal ABI qualification intrinsic used without its explicit compiler test switch.' }
            # Function-wide clobber analysis has pushed RBX in the formal prologue.
            # Deliberately overwrite it; the common epilogue restores the caller value.
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0xBB, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11)) # mov rbx,0x1122334455667788
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)) # success status
            return
        }
        'AbiTestNonvolatileClobber' {
            if (-not $script:EnableInternalAbiTestIntrinsics) { throw 'Internal ABI qualification intrinsic used without its explicit compiler test switch.' }
            # Exercise every caller-preserved GPR except RBP, which remains the active frame register.
            # The function-wide clobber pass forces saves in the prologue and restores in the epilogue.
            Emit-Bytes -Bytes ([byte[]]@(0x48,0xBB,0x11,0x11,0x22,0x22,0x33,0x33,0x44,0x44)) # RBX
            Emit-Bytes -Bytes ([byte[]]@(0x48,0xBE,0x22,0x22,0x33,0x33,0x44,0x44,0x55,0x55)) # RSI
            Emit-Bytes -Bytes ([byte[]]@(0x48,0xBF,0x33,0x33,0x44,0x44,0x55,0x55,0x66,0x66)) # RDI
            Emit-Bytes -Bytes ([byte[]]@(0x49,0xBC,0x44,0x44,0x55,0x55,0x66,0x66,0x77,0x77)) # R12
            Emit-Bytes -Bytes ([byte[]]@(0x49,0xBD,0x55,0x55,0x66,0x66,0x77,0x77,0x88,0x88)) # R13
            Emit-Bytes -Bytes ([byte[]]@(0x49,0xBE,0x66,0x66,0x77,0x77,0x88,0x88,0x99,0x99)) # R14
            Emit-Bytes -Bytes ([byte[]]@(0x49,0xBF,0x77,0x77,0x88,0x88,0x99,0x99,0xAA,0xAA)) # R15
            Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00)) # success status
            return
        }
        'SpanReadByte' {
            # Caller input reads are bounded by the supplied length and the architectural 15-byte window.
            # Validate the entire span and pointer arithmetic before dereferencing.
            $spanSlot = $argSlots[0]; $indexSlot = $argSlots[1]
            $invalidLabel = New-UniqueLabel -Prefix 'span_read_invalid'
            $doneLabel = New-UniqueLabel -Prefix 'span_read_done'

            Emit-LoadRaxFrame -SlotPosition $spanSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0)) # r8 = pointer

            # Restrict pointer and one-past span endpoint to lower canonical Windows user VA space.
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel
            Emit-LoadEdxFrame -SlotPosition ($spanSlot + 8)
            Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD1)) # r9d = length
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x4C, 0x01, 0xC8)) # rax = r8 + r9
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel # carry
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel

            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x88 -Label $invalidLabel # negative index
            Emit-Bytes -Bytes ([byte[]]@(0x44, 0x39, 0xC8)) # cmp eax,r9d
            Emit-JumpConditional -ConditionCode 0x83 -Label $invalidLabel # index >= length
            Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x0F)) # cmp eax,15
            Emit-JumpConditional -ConditionCode 0x83 -Label $invalidLabel # architectural maximum is 15 bytes

            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x01, 0xC0)) # rax = r8 + index
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0x00)) # movzx eax,byte ptr [rax]
            Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)) # -1
            Mark-CodeLabel -Label $doneLabel
        }
        'SpanWriteByte' {
            # Caller output writes are capacity-bounded. Every pointer/length/index/value
            # check is complete before the single byte store instruction.
            $spanSlot = $argSlots[0]; $indexSlot = $argSlots[1]; $valueSlot = $argSlots[2]
            $invalidLabel = New-UniqueLabel -Prefix 'span_write_invalid'
            $doneLabel = New-UniqueLabel -Prefix 'span_write_done'

            Emit-LoadRaxFrame -SlotPosition $spanSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0)) # r8 = pointer

            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel
            Emit-LoadEdxFrame -SlotPosition ($spanSlot + 8)
            Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD1)) # r9d = capacity
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x4C, 0x01, 0xC8)) # rax = r8 + capacity
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel

            Emit-LoadEaxFrame -SlotPosition $valueSlot
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x88 -Label $invalidLabel # value < 0
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0xFF, 0x00, 0x00, 0x00))
            Emit-JumpConditional -ConditionCode 0x87 -Label $invalidLabel # value > 255
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) # ecx = byte value

            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x88 -Label $invalidLabel # negative index
            Emit-Bytes -Bytes ([byte[]]@(0x44, 0x39, 0xC8)) # cmp eax,r9d
            Emit-JumpConditional -ConditionCode 0x83 -Label $invalidLabel # index >= capacity
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x01, 0xC0)) # rax = r8 + index
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x88, 0x08)) # mov byte ptr [rax],cl
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)) # success = 1
            Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)) # invalid = -1
            Mark-CodeLabel -Label $doneLabel
        }
        'MemoryByteAt' {
            $indexSlot = $argSlots[0]
            $invalidLabel = New-UniqueLabel -Prefix 'memory_byte_invalid'
            $doneLabel = New-UniqueLabel -Prefix 'memory_byte_done'
            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x00)); Emit-JumpConditional -ConditionCode 0x8C -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0x00, 0x10, 0x00, 0x00)); Emit-JumpConditional -ConditionCode 0x8D -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0x84, 0x05)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $script:ActiveContext.ScratchPosition) # movzx eax, byte ptr [rbp + rax + scratch_disp]
            Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalidLabel; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF))
            Mark-CodeLabel -Label $doneLabel
        }
        'MemoryFill' {
            $lengthSlot = $argSlots[0]; $valueSlot = $argSlots[1]
            $invalidLabel = New-UniqueLabel -Prefix 'memory_fill_invalid'
            $doneLabel = New-UniqueLabel -Prefix 'memory_fill_done'
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x00)); Emit-JumpConditional -ConditionCode 0x8C -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0x00, 0x10, 0x00, 0x00)); Emit-JumpConditional -ConditionCode 0x8F -Label $invalidLabel
            Emit-LoadEaxFrame -SlotPosition $valueSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x00)); Emit-JumpConditional -ConditionCode 0x8C -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0xFF, 0x00, 0x00, 0x00)); Emit-JumpConditional -ConditionCode 0x8F -Label $invalidLabel
            Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC7)) # RDI = scratch buffer
            Emit-LoadEaxFrame -SlotPosition $lengthSlot; Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) # ECX = length
            Emit-LoadEaxFrame -SlotPosition $valueSlot
            Emit-Bytes -Bytes ([byte[]]@(0xF3, 0xAA)) # REP STOSB; runtime memory fill
            Emit-LoadEaxFrame -SlotPosition $lengthSlot
            Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)) # -1 invalid request
            Mark-CodeLabel -Label $doneLabel
        }
        'FileExists' {
            $pathSlot = $argSlots[0]; $handleSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
            $failLabel = New-UniqueLabel -Prefix 'file_exists_fail'; $doneLabel = New-UniqueLabel -Prefix 'file_exists_done'
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)); Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failLabel; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
            Mark-CodeLabel -Label $doneLabel
        }
        'FileSize' {
            $pathSlot = $argSlots[0]; $handleSlot = Get-TempSlotPosition -Depth ($baseDepth + 1); $sizeSlot = Get-TempSlotPosition -Depth ($baseDepth + 2)
            $failOpen = New-UniqueLabel -Prefix 'file_size_open_fail'; $failHandle = New-UniqueLabel -Prefix 'file_size_read_fail'; $doneLabel = New-UniqueLabel -Prefix 'file_size_done'
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-LeaRdxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-CallIat -TargetRva ([UInt32]0x30A8) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($script:ActiveContext.ScratchPosition + 4)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC9)); Emit-JumpConditional -ConditionCode 0x85 -Label $failHandle
            Emit-LoadEaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failHandle
            Emit-StoreEaxFrame -SlotPosition $sizeSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8)
            Emit-LoadEaxFrame -SlotPosition $sizeSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failHandle; Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8)
            Mark-CodeLabel -Label $failOpen; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF))
            Mark-CodeLabel -Label $doneLabel
        }
        'AssetReadCount' {
            $pathSlot = $argSlots[0]; $capacitySlot = $argSlots[1]; $handleSlot = Get-TempSlotPosition -Depth ($baseDepth + 2); $countSlot = Get-TempSlotPosition -Depth ($baseDepth + 3)
            $invalid = New-UniqueLabel -Prefix 'asset_read_invalid'; $failOpen = New-UniqueLabel -Prefix 'asset_read_open_fail'; $failRead = New-UniqueLabel -Prefix 'asset_read_fail'; $doneLabel = New-UniqueLabel -Prefix 'asset_read_done'
            Emit-LoadEaxFrame -SlotPosition $capacitySlot; Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x00)); Emit-JumpConditional -ConditionCode 0x8C -Label $invalid
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0x00, 0x10, 0x00, 0x00)); Emit-JumpConditional -ConditionCode 0x8F -Label $invalid
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-LeaRdxFrame -SlotPosition $script:ActiveContext.ScratchPosition
            Emit-LoadEaxFrame -SlotPosition $capacitySlot; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0))
            Emit-LeaRaxFrame -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000); Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1))
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 0
            Emit-CallIat -TargetRva ([UInt32]0x30B0) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000)); Emit-StoreEaxFrame -SlotPosition $countSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-LoadEaxFrame -SlotPosition $countSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failRead; Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-Jump -Label $failOpen
            Mark-CodeLabel -Label $failOpen; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)); Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalid; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF))
            Mark-CodeLabel -Label $doneLabel
        }
        'AssetReadByte' {
            $pathSlot = $argSlots[0]; $indexSlot = $argSlots[1]
            $handleSlot = Get-TempSlotPosition -Depth ($baseDepth + 2)
            $byteSlot = Get-TempSlotPosition -Depth ($baseDepth + 3)
            $invalid = New-UniqueLabel -Prefix 'asset_byte_invalid'
            $failOpen = New-UniqueLabel -Prefix 'asset_byte_open_fail'
            $failRead = New-UniqueLabel -Prefix 'asset_byte_read_fail'
            $doneLabel = New-UniqueLabel -Prefix 'asset_byte_done'
            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x00)); Emit-JumpConditional -ConditionCode 0x8C -Label $invalid
            Emit-Bytes -Bytes ([byte[]]@(0x3D, 0xFF, 0x0F, 0x00, 0x00)); Emit-JumpConditional -ConditionCode 0x8F -Label $invalid # index must be <= 4095
            Emit-CreateFileForPath -PathSlot $pathSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failOpen
            Emit-StoreRaxFrame -SlotPosition $handleSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-LeaRdxFrame -SlotPosition $script:ActiveContext.ScratchPosition
            Emit-LoadEaxFrame -SlotPosition $indexSlot; Emit-Bytes -Bytes ([byte[]]@(0x83, 0xC0, 0x01, 0x41, 0x89, 0xC0)) # read index + 1 bytes
            Emit-LeaRaxFrame -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000); Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1))
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 0
            Emit-CallIat -TargetRva ([UInt32]0x30B0) # ReadFile
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
            Emit-LoadEaxFrame -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000)
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $indexSlot); Emit-Bytes -Bytes ([byte[]]@(0x83, 0xC1, 0x01, 0x39, 0xC8)); Emit-JumpConditional -ConditionCode 0x82 -Label $failRead # fail if read count < index + 1
            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0x84, 0x05)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $script:ActiveContext.ScratchPosition)
            Emit-StoreEaxFrame -SlotPosition $byteSlot
            Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8)
            Emit-LoadEaxFrame -SlotPosition $byteSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failRead; Emit-LoadRcxFrame -SlotPosition $handleSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-Jump -Label $failOpen
            Mark-CodeLabel -Label $failOpen; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)); Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalid; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF))
            Mark-CodeLabel -Label $doneLabel
        }
        'D3D11RenderDemo' { Emit-D3D11RenderDemo -BaseDepth $baseDepth -ArgumentSlots $argSlots }
        'WindowProbe' {
            $titleSlot = $argSlots[0]; $instanceSlot = Get-TempSlotPosition -Depth ($baseDepth + 1); $windowSlot = Get-TempSlotPosition -Depth ($baseDepth + 2)
            $failLabel = New-UniqueLabel -Prefix 'window_create_fail'; $doneLabel = New-UniqueLabel -Prefix 'window_create_done'
            Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9)); Emit-CallIat -TargetRva ([UInt32]0x30C0) # GetModuleHandleA(NULL)
            Emit-StoreRaxFrame -SlotPosition $instanceSlot
            Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9)); Emit-DataAddress -DataItem (Register-DataConstant -Value 'STATIC'); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)) # class name -> RDX
            Emit-LoadRaxFrame -SlotPosition $titleSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0)) # title -> R8
            Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB9, 0x00, 0x00, 0xCF, 0x00)) # hidden WS_OVERLAPPEDWINDOW
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x60))
            Emit-StackArgumentImmediate -Offset 0x20 -Value -2147483648; Emit-StackArgumentImmediate -Offset 0x28 -Value -2147483648
            Emit-StackArgumentImmediate -Offset 0x30 -Value 320; Emit-StackArgumentImmediate -Offset 0x38 -Value 240
            Emit-StackArgumentImmediate -Offset 0x40 -Value 0; Emit-StackArgumentImmediate -Offset 0x48 -Value 0
            Emit-LoadRaxFrame -SlotPosition $instanceSlot; Emit-StackArgumentRax -Offset 0x50; Emit-StackArgumentImmediate -Offset 0x58 -Value 0
            Emit-CallIat -TargetRva ([UInt32]0x30F0) # CreateWindowExA
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x60)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
            Emit-StoreRaxFrame -SlotPosition $windowSlot
            # Keep the test window hidden, update it, and non-blockingly dispatch one queued message.
            Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-Bytes -Bytes ([byte[]]@(0x33, 0xD2)); Emit-CallIat -TargetRva ([UInt32]0x30F8) # ShowWindow(SW_HIDE)
            Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-CallIat -TargetRva ([UInt32]0x3100) # UpdateWindow
            Emit-WindowPumpCore
            Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-CallIat -TargetRva ([UInt32]0x3120) # DestroyWindow
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)); Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failLabel; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
            Mark-CodeLabel -Label $doneLabel
        }
        'WindowPump' { Emit-WindowPumpCore }
        'ThreadSyncProbe' { Emit-ThreadSyncCore -BaseDepth $baseDepth }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported standard-library intrinsic '{0}'." -f $Node.Builtin) }
    }
    $script:TempDepth = $baseDepth
}
function Emit-WindowPumpCore {
    $noneLabel = New-UniqueLabel -Prefix 'window_pump_none'; $doneLabel = New-UniqueLabel -Prefix 'window_pump_done'
    Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xD2, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 1
    Emit-CallIat -TargetRva ([UInt32]0x3108) # PeekMessageA
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $noneLabel
    Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)); Emit-CallIat -TargetRva ([UInt32]0x3110) # TranslateMessage
    Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)); Emit-CallIat -TargetRva ([UInt32]0x3118) # DispatchMessageA
    Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)); Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $noneLabel; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
    Mark-CodeLabel -Label $doneLabel
}
function Emit-D3D11MessagePump {
    param([int] $MessageSlot, [int] $WindowSlot, [string] $LoopDoneLabel)
    $checkWindow = New-UniqueLabel -Prefix 'd3d11_message_check_window'
    $dispatch = New-UniqueLabel -Prefix 'd3d11_message_dispatch'
    # PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)
    Emit-LeaRaxFrame -SlotPosition $MessageSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xD2, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 1
    Emit-CallIat -TargetRva ([UInt32]0x3108)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $checkWindow
    # MSG.message is the DWORD at offset 8 on x64. WM_QUIT terminates the demo loop.
    Emit-Bytes -Bytes ([byte[]]@(0x81, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($MessageSlot + 8)); Emit-I32 -Value 0x12
    Emit-JumpConditional -ConditionCode 0x85 -Label $dispatch
    Emit-Jump -Label $LoopDoneLabel
    Mark-CodeLabel -Label $dispatch
    Emit-LeaRaxFrame -SlotPosition $MessageSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3110); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-LeaRaxFrame -SlotPosition $MessageSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3118); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Mark-CodeLabel -Label $checkWindow
    Emit-LoadRcxFrame -SlotPosition $WindowSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3168); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $LoopDoneLabel
}
function Emit-D3D11RenderDemo {
    param([int] $BaseDepth, [object] $ArgumentSlots)
    $titleSlot = [int]$ArgumentSlots[0]
    $framesSlot = [int]$ArgumentSlots[1]
    $scratch = [int]$script:ActiveContext.ScratchPosition
    $windowSlot = $scratch + 0x80
    $swapSlot = $scratch + 0x88
    $deviceSlot = $scratch + 0x90
    $contextSlot = $scratch + 0x98
    $backBufferSlot = $scratch + 0xA0
    $rtvSlot = $scratch + 0xA8
    $factorySlot = $scratch + 0xB0
    $featureSlot = $scratch + 0xB8
    $colorSlot = $scratch + 0xC0
    $factoryGuidSlot = $scratch + 0xE0
    $textureGuidSlot = $scratch + 0xF0
    $messageSlot = $scratch + 0x110
    $qpcStartSlot = $scratch + 0x150
    $qpcEndSlot = $scratch + 0x158
    $qpcFreqSlot = $scratch + 0x160
    $elapsedSlot = $scratch + 0x168
    $frameCountSlot = $scratch + 0x16C
    $bytesWrittenSlot = $scratch + 0x170
    $stdoutSlot = $scratch + 0x178
    $formatBufferSlot = $scratch + 0x200
    $formatLengthSlot = $scratch + 0x280
    $failLabel = Get-ActiveFailureLabel
    $deviceCreated = New-UniqueLabel -Prefix 'd3d11_device_created'
    $hardwareFailed = New-UniqueLabel -Prefix 'd3d11_hardware_failed'
    $loopStart = New-UniqueLabel -Prefix 'd3d11_render_loop'
    $loopDone = New-UniqueLabel -Prefix 'd3d11_render_done'
    $statsWritten = New-UniqueLabel -Prefix 'd3d11_stats_written'

    # The frame count is runtime input to this intrinsic; constrain the test loop to 1..240 frames.
    Emit-LoadEaxFrame -SlotPosition $framesSlot
    Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF8, 0x01)); Emit-JumpConditional -ConditionCode 0x8C -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x3D)); Emit-I32 -Value 240; Emit-JumpConditional -ConditionCode 0x8F -Label $failLabel

    # Initialize all output pointers and the 72-byte DXGI_SWAP_CHAIN_DESC.
    foreach ($slot in @($windowSlot, $swapSlot, $deviceSlot, $contextSlot, $backBufferSlot, $rtvSlot, $factorySlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-StoreBits32Frame -SlotPosition $featureSlot -Value ([UInt32]0)
    for ($i = 0; $i -lt 18; $i++) { Emit-StoreBits32Frame -SlotPosition ($scratch + ($i * 4)) -Value ([UInt32]0) }
    # DXGI_SWAP_CHAIN_DESC: 960x540, 60/1 Hz, R8G8B8A8_UNORM, sample count 1,
    # render-target output usage, 2 buffers, HWND set after window creation, windowed, discard.
    Emit-StoreBits32Frame -SlotPosition ($scratch + 0) -Value ([UInt32]960)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 4) -Value ([UInt32]540)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 8) -Value ([UInt32]60)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 12) -Value ([UInt32]1)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 16) -Value ([UInt32]28)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 28) -Value ([UInt32]1)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 36) -Value ([UInt32]0x20)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 40) -Value ([UInt32]2)
    Emit-StoreBits32Frame -SlotPosition ($scratch + 56) -Value ([UInt32]1)
    # IID_IDXGIFactory = {7B7166EC-21C7-44AE-B21A-C9AE321AE369}.
    Emit-StoreBits32Frame -SlotPosition $factoryGuidSlot -Value ([UInt32]0x7B7166EC)
    Emit-StoreBits32Frame -SlotPosition ($factoryGuidSlot + 4) -Value ([UInt32]0x44AE21C7)
    Emit-StoreImm64Frame -SlotPosition ($factoryGuidSlot + 8) -Value ([UInt64]0x69E31A32AEC91AB2)
    # IID_ID3D11Texture2D = {6F15AAF2-D208-4E89-9AB4-489535D34F9C}.
    Emit-StoreBits32Frame -SlotPosition $textureGuidSlot -Value ([UInt32]0x6F15AAF2)
    Emit-StoreBits32Frame -SlotPosition ($textureGuidSlot + 4) -Value ([UInt32]0x4E89D208)
    Emit-StoreImm64Frame -SlotPosition ($textureGuidSlot + 8) -Value ([UInt64]::Parse('9C4FD3359548B49A', [System.Globalization.NumberStyles]::HexNumber))
    # Clear color: dark blue, stored as native IEEE-754 FLOAT bits.
    Emit-StoreBits32Frame -SlotPosition $colorSlot -Value ([UInt32]0x3D75C28F)
    Emit-StoreBits32Frame -SlotPosition ($colorSlot + 4) -Value ([UInt32]0x3DF5C28F)
    Emit-StoreBits32Frame -SlotPosition ($colorSlot + 8) -Value ([UInt32]0x3E75C28F)
    Emit-StoreBits32Frame -SlotPosition ($colorSlot + 12) -Value ([UInt32]0x3F800000)

    # Make a visible, top-level window using the built-in STATIC window class.
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x30C0); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # GetModuleHandleA(NULL)
    Emit-StoreRaxFrame -SlotPosition ($scratch + 0xD0) # hInstance
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9)); Emit-DataAddress -DataItem (Register-DataConstant -Value 'STATIC'); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-LoadRaxFrame -SlotPosition $titleSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0))
    Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB9, 0x00, 0x00, 0xCF, 0x10)) # WS_OVERLAPPEDWINDOW | WS_VISIBLE
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x60))
    Emit-StackArgumentImmediate -Offset 0x20 -Value -2147483648
    Emit-StackArgumentImmediate -Offset 0x28 -Value -2147483648
    Emit-StackArgumentImmediate -Offset 0x30 -Value 960
    Emit-StackArgumentImmediate -Offset 0x38 -Value 540
    Emit-StackArgumentImmediate -Offset 0x40 -Value 0
    Emit-StackArgumentImmediate -Offset 0x48 -Value 0
    Emit-LoadRaxFrame -SlotPosition ($scratch + 0xD0); Emit-StackArgumentRax -Offset 0x50
    Emit-StackArgumentImmediate -Offset 0x58 -Value 0
    Emit-CallIat -TargetRva ([UInt32]0x30F0)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x60)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $windowSlot
    Emit-LoadRaxFrame -SlotPosition $windowSlot; Emit-StoreRaxFrame -SlotPosition ($scratch + 48) # desc.OutputWindow
    Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x05, 0x00, 0x00, 0x00, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x30F8); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # ShowWindow(SW_SHOW)
    Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3100); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # UpdateWindow

    # Explicit DXGI factory probe: import CreateDXGIFactory from DXGI.dll, then release it.
    Emit-LeaRaxFrame -SlotPosition $factoryGuidSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1))
    Emit-LeaRaxFrame -SlotPosition $factorySlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3140); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $factorySlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $factorySlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x10)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # IUnknown::Release
    Emit-StoreZero64Frame -SlotPosition $factorySlot

    # Fill output slots with NULL before the device-and-swap-chain call.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0xBA, 0x01, 0x00, 0x00, 0x00, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x60))
    Emit-StackArgumentImmediate -Offset 0x20 -Value 0
    Emit-StackArgumentImmediate -Offset 0x28 -Value 0
    Emit-StackArgumentImmediate -Offset 0x30 -Value 7
    Emit-LeaRaxFrame -SlotPosition $scratch; Emit-StackArgumentRax -Offset 0x38
    Emit-LeaRaxFrame -SlotPosition $swapSlot; Emit-StackArgumentRax -Offset 0x40
    Emit-LeaRaxFrame -SlotPosition $deviceSlot; Emit-StackArgumentRax -Offset 0x48
    Emit-LeaRaxFrame -SlotPosition $featureSlot; Emit-StackArgumentRax -Offset 0x50
    Emit-LeaRaxFrame -SlotPosition $contextSlot; Emit-StackArgumentRax -Offset 0x58
    Emit-CallIat -TargetRva ([UInt32]0x3130)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x60)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x89 -Label $deviceCreated
    Mark-CodeLabel -Label $hardwareFailed
    # Retry using the built-in WARP software rasterizer when hardware initialization fails.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0xBA, 0x05, 0x00, 0x00, 0x00, 0x45, 0x33, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x60))
    Emit-StackArgumentImmediate -Offset 0x20 -Value 0
    Emit-StackArgumentImmediate -Offset 0x28 -Value 0
    Emit-StackArgumentImmediate -Offset 0x30 -Value 7
    Emit-LeaRaxFrame -SlotPosition $scratch; Emit-StackArgumentRax -Offset 0x38
    Emit-LeaRaxFrame -SlotPosition $swapSlot; Emit-StackArgumentRax -Offset 0x40
    Emit-LeaRaxFrame -SlotPosition $deviceSlot; Emit-StackArgumentRax -Offset 0x48
    Emit-LeaRaxFrame -SlotPosition $featureSlot; Emit-StackArgumentRax -Offset 0x50
    Emit-LeaRaxFrame -SlotPosition $contextSlot; Emit-StackArgumentRax -Offset 0x58
    Emit-CallIat -TargetRva ([UInt32]0x3130)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x60)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
    Mark-CodeLabel -Label $deviceCreated
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-LoadRaxFrame -SlotPosition $slot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel }

    # IDXGISwapChain::GetBuffer(0, IID_ID3D11Texture2D, &backBuffer).
    Emit-LoadRcxFrame -SlotPosition $swapSlot; Emit-Bytes -Bytes ([byte[]]@(0x33, 0xD2))
    Emit-LeaRaxFrame -SlotPosition $textureGuidSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0))
    Emit-LeaRaxFrame -SlotPosition $backBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x48)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # IDXGISwapChain::GetBuffer, vtable slot 9
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $backBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    # ID3D11Device::CreateRenderTargetView(backBuffer, NULL, &rtv).
    # ID3D11Device inherits IUnknown directly: CreateRenderTargetView is slot 9, byte offset 0x48.
    Emit-LoadRcxFrame -SlotPosition $deviceSlot; Emit-LoadRaxFrame -SlotPosition $backBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC0))
    Emit-LeaRaxFrame -SlotPosition $rtvSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x48)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $rtvSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    # Release the back-buffer reference; the render-target view owns its resource reference.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $backBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x10)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)); Emit-StoreZero64Frame -SlotPosition $backBufferSlot

    # ID3D11DeviceContext::OMSetRenderTargets(1, &rtv, NULL).
    Emit-LoadRcxFrame -SlotPosition $contextSlot; Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x01, 0x00, 0x00, 0x00))
    Emit-LeaRaxFrame -SlotPosition $rtvSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0, 0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x90)); Emit-I32 -Value 0x108; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    # Frame timing uses QueryPerformanceFrequency/Counter around the actual clear-and-present loop.
    Emit-LeaRaxFrame -SlotPosition $qpcFreqSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3158); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LeaRaxFrame -SlotPosition $qpcStartSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3150); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreBits32Frame -SlotPosition $frameCountSlot -Value ([UInt32]0)
    Mark-CodeLabel -Label $loopStart
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot; Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $framesSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x39, 0xC8)); Emit-JumpConditional -ConditionCode 0x8D -Label $loopDone
    Emit-D3D11MessagePump -MessageSlot $messageSlot -WindowSlot $windowSlot -LoopDoneLabel $loopDone
    # ID3D11DeviceContext::ClearRenderTargetView(rtv, RGBA).
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $contextSlot; Emit-LoadRaxFrame -SlotPosition $rtvSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)) # RDX receives the full 64-bit render-target-view pointer
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8D, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $colorSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x90)); Emit-I32 -Value 0x190; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # ClearRenderTargetView is vtable slot 50
    # IDXGISwapChain::Present(1, 0). Require exact S_OK, not DXGI_STATUS_OCCLUDED.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $swapSlot; Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x01, 0x00, 0x00, 0x00, 0x45, 0x33, 0xC0, 0x48, 0x8B, 0x01, 0xFF, 0x50, 0x40)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0xFF, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $frameCountSlot)
    Emit-Jump -Label $loopStart
    Mark-CodeLabel -Label $loopDone
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot; Emit-Bytes -Bytes ([byte[]]@(0x3B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $framesSlot); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    Emit-LeaRaxFrame -SlotPosition $qpcEndSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3150); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    # elapsed_ms = (1000 * (QPC_end - QPC_start)) / QPC_frequency.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $qpcEndSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x2B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $qpcStartSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x69, 0xC0, 0xE8, 0x03, 0x00, 0x00, 0x48, 0x99, 0x48, 0x8B, 0x8D))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $qpcFreqSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC9)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0xF7, 0xF9, 0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $elapsedSlot)

    # Release COM objects and destroy the window only after the rendering loop has completed.
    foreach ($comSlot in @($rtvSlot, $contextSlot, $swapSlot, $deviceSlot)) { Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $comSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x10)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) }
    Emit-LoadRcxFrame -SlotPosition $windowSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3120); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))

    # Emit a machine-generated runtime report only after all checkpoints succeeded.
    $format = Register-DataConstant -Value ("D3D11: window=PASS device=PASS swapchain=PASS rtv=PASS frames=%u elapsed_ms=%u`r`n")
    Emit-LeaRaxFrame -SlotPosition $formatBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1))
    Emit-DataAddress -DataItem $format; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0))
    Emit-LoadEaxFrame -SlotPosition $elapsedSlot; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3090); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x8E -Label $failLabel; Emit-StoreEaxFrame -SlotPosition $formatLengthSlot
    Emit-Bytes -Bytes ([byte[]]@(0xB9, 0xF5, 0xFF, 0xFF, 0xFF, 0x48, 0x83, 0xEC, 0x20)); Emit-CallIat -TargetRva ([UInt32]0x3070); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $stdoutSlot
    Emit-LoadRaxFrame -SlotPosition $stdoutSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC1))
    Emit-LeaRaxFrame -SlotPosition $formatBufferSlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2))
    Emit-LoadEaxFrame -SlotPosition $formatLengthSlot; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0))
    Emit-LeaRaxFrame -SlotPosition $bytesWrittenSlot; Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC1))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 0
    Emit-CallIat -TargetRva ([UInt32]0x3078); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $bytesWrittenSlot; Emit-Bytes -Bytes ([byte[]]@(0x3B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $formatLengthSlot); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot
}
function Emit-ThreadSyncCore {
    param([int] $BaseDepth)
    $threadSlot = Get-TempSlotPosition -Depth $BaseDepth; $mutexSlot = Get-TempSlotPosition -Depth ($BaseDepth + 1)
    $threadFail = New-UniqueLabel -Prefix 'thread_sync_thread_fail'; $mutexFail = New-UniqueLabel -Prefix 'thread_sync_mutex_fail'; $mutexWaitFail = New-UniqueLabel -Prefix 'thread_sync_mutex_wait_fail'; $releaseFail = New-UniqueLabel -Prefix 'thread_sync_release_fail'; $done = New-UniqueLabel -Prefix 'thread_sync_done'
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x33, 0xD2)); Emit-LeaR8CodeLabel -Label '__sharnou_worker'; Emit-Bytes -Bytes ([byte[]]@(0x45, 0x33, 0xC9))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x30)); Emit-StackArgumentImmediate -Offset 0x20 -Value 0
    Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-StackArgumentRax -Offset 0x28
    Emit-CallIat -TargetRva ([UInt32]0x30C8) # CreateThread
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x30)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $threadFail
    Emit-StoreRaxFrame -SlotPosition $threadSlot; Emit-LoadRcxFrame -SlotPosition $threadSlot; Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x88, 0x13, 0x00, 0x00)); Emit-CallIat -TargetRva ([UInt32]0x30D0) # WaitForSingleObject
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x85 -Label $threadFail
    Emit-LoadRcxFrame -SlotPosition $threadSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8) # CloseHandle
    Emit-Bytes -Bytes ([byte[]]@(0x33, 0xC9, 0x33, 0xD2, 0x45, 0x33, 0xC0)); Emit-CallIat -TargetRva ([UInt32]0x30D8) # CreateMutexA
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $mutexFail
    Emit-StoreRaxFrame -SlotPosition $mutexSlot; Emit-LoadRcxFrame -SlotPosition $mutexSlot; Emit-Bytes -Bytes ([byte[]]@(0xBA, 0x88, 0x13, 0x00, 0x00)); Emit-CallIat -TargetRva ([UInt32]0x30D0)
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x85 -Label $mutexWaitFail
    Emit-LoadRcxFrame -SlotPosition $mutexSlot; Emit-CallIat -TargetRva ([UInt32]0x30E0); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $releaseFail
    Emit-LoadRcxFrame -SlotPosition $mutexSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)); Emit-Jump -Label $done
    Mark-CodeLabel -Label $threadFail; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); $cleanupThread = New-UniqueLabel -Prefix 'thread_sync_close_thread'; Emit-JumpConditional -ConditionCode 0x84 -Label $cleanupThread; Emit-LoadRcxFrame -SlotPosition $threadSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Mark-CodeLabel -Label $cleanupThread; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0)); Emit-Jump -Label $done
    Mark-CodeLabel -Label $mutexWaitFail; Emit-LoadRcxFrame -SlotPosition $mutexSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0)); Emit-Jump -Label $done
    Mark-CodeLabel -Label $releaseFail; Emit-LoadRcxFrame -SlotPosition $mutexSlot; Emit-CallIat -TargetRva ([UInt32]0x30B8); Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0)); Emit-Jump -Label $done
    Mark-CodeLabel -Label $mutexFail; Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
    Mark-CodeLabel -Label $done
}
function Emit-IntegerExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'Integer' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([long]$Node.Value); return }
        'Variable' {
            if ($Node.Type -ne 'Integer') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: integer expression expected.' }
            Emit-LoadEaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16)); return
        }
        'Unary' { Emit-IntegerExpression -Node $Node.Operand; if ($Node.Operator -eq '-') { Emit-Bytes -Bytes ([byte[]]@(0xF7, 0xD8)); Emit-JumpConditional -ConditionCode 0x80 -Label (Get-ActiveFailureLabel) }; return }
        'Comparison' {
            Emit-IntegerExpression -Node $Node.Left
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-StoreEaxFrame -SlotPosition $tempSlot
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right
            $script:TempDepth--
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) # mov ecx,eax
            Emit-LoadEaxFrame -SlotPosition $tempSlot
            Emit-Bytes -Bytes ([byte[]]@(0x39, 0xC8)) # cmp eax,ecx
            switch ($Node.Operator) {
                '<'  { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x9C, 0xC0)) } # setl al
                '>'  { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x9F, 0xC0)) } # setg al
                '<=' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x9E, 0xC0)) } # setle al
                '>=' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x9D, 0xC0)) } # setge al
                '==' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x94, 0xC0)) } # sete al
                '!=' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0x95, 0xC0)) } # setne al
                default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported comparison operator '{0}'." -f $Node.Operator) }
            }
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0xC0)) # movzx eax,al (normalize to 0 or 1)
            return
        }
        'Binary' {
            Emit-IntegerExpression -Node $Node.Left
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth; Emit-StoreEaxFrame -SlotPosition $tempSlot; $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right; $script:TempDepth--
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)); Emit-LoadEaxFrame -SlotPosition $tempSlot
            switch ($Node.Operator) {
                '+' { Emit-Bytes -Bytes ([byte[]]@(0x01, 0xC8)); Emit-JumpConditional -ConditionCode 0x80 -Label (Get-ActiveFailureLabel) }
                '-' { Emit-Bytes -Bytes ([byte[]]@(0x29, 0xC8)); Emit-JumpConditional -ConditionCode 0x80 -Label (Get-ActiveFailureLabel) }
                '*' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xAF, 0xC1)); Emit-JumpConditional -ConditionCode 0x80 -Label (Get-ActiveFailureLabel) }
                '/' {
                    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC9)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
                    Emit-Bytes -Bytes ([byte[]]@(0x3D, 0x00, 0x00, 0x00, 0x80))
                    $continueLabel = '__divide_continue_' + [string]$script:UniqueLabel; $script:UniqueLabel++
                    Emit-JumpConditional -ConditionCode 0x85 -Label $continueLabel
                    Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF9, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
                    Mark-CodeLabel -Label $continueLabel; Emit-Bytes -Bytes ([byte[]]@(0x99, 0xF7, 0xF9))
                }
                default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
            }
            return
        }
        'Call' {
            if (-not [string]::IsNullOrEmpty([string]$Node.Builtin)) { Emit-BuiltinCall -Node $Node; return }
            $baseDepth = [int]$script:TempDepth
            if (-not $script:Functions.ContainsKey([string]$Node.Name)) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unknown function '{0}'." -f $Node.Name) }
            $callee = $script:Functions[[string]$Node.Name]
            # Evaluate each source argument once and save its complete value in one 16-byte temporary slot.
            for ($i = 0; $i -lt $Node.Arguments.Count; $i++) {
                $argument = $Node.Arguments[$i]
                $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
                if ($argument.Type -eq 'String') {
                    Emit-StringExpression -Node $argument
                    Emit-StoreRaxFrame -SlotPosition $tempSlot
                    Emit-StoreEdxFrame -SlotPosition ($tempSlot + 8)
                } elseif ($argument.Type -eq 'Pointer') {
                    Emit-PointerExpression -Node $argument
                    Emit-StoreRaxFrame -SlotPosition $tempSlot
                } else {
                    Emit-IntegerExpression -Node $argument
                    Emit-StoreEaxFrame -SlotPosition $tempSlot
                }
                $script:TempDepth++
            }
            # Marshal in declaration order. A String occupies two consecutive Windows x64 argument slots.
            $registerIndex = 0
            for ($i = 0; $i -lt $Node.Arguments.Count; $i++) {
                $tempSlot = Get-TempSlotPosition -Depth ($baseDepth + $i)
                $parameterType = [string]$callee.Parameters[$i].Type
                if ($parameterType -eq 'String') {
                    if ($registerIndex -gt 2) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'String pointer/length arguments do not fit the four Windows x64 integer argument registers.' }
                    Emit-LoadRaxFrame -SlotPosition $tempSlot
                    Emit-MoveRaxToWin64ArgumentRegister -RegisterIndex $registerIndex
                    Emit-LoadEaxFrame -SlotPosition ($tempSlot + 8)
                    Emit-MoveEaxToWin64ArgumentRegister -RegisterIndex ($registerIndex + 1)
                    $registerIndex += 2
                } elseif ($parameterType -eq 'Pointer') {
                    if ($registerIndex -gt 3) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Pointer argument does not fit the four Windows x64 integer argument registers.' }
                    Emit-LoadRaxFrame -SlotPosition $tempSlot
                    Emit-MoveRaxToWin64ArgumentRegister -RegisterIndex $registerIndex
                    $registerIndex++
                } else {
                    if ($registerIndex -gt 3) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer argument does not fit the four Windows x64 integer argument registers.' }
                    Emit-LoadEaxFrame -SlotPosition $tempSlot
                    Emit-MoveEaxToWin64ArgumentRegister -RegisterIndex $registerIndex
                    $registerIndex++
                }
            }
            # Win64 requires a 32-byte caller-provided home/shadow area for every call.
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20))
            Emit-CallFunction -Name $Node.Name
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
            $script:TempDepth -= $Node.Arguments.Count
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal code-generation error: unsupported integer expression node.' }
    }
}
function Emit-StringExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'String' { $item = Register-DataConstant -Value ([string]$Node.Value); Emit-DataAddress -DataItem $item; Emit-Bytes -Bytes ([byte[]]@(0xBA)); Emit-I32 -Value ([System.Text.Encoding]::ASCII.GetByteCount([string]$Node.Value)); return }
        'Variable' { if ($Node.Type -ne 'String') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: string expression expected.' }; $slotPosition = 0x80 + ([int]$Node.Slot * 16); Emit-LoadRaxFrame -SlotPosition $slotPosition; Emit-LoadEdxFrame -SlotPosition ($slotPosition + 8); return }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal code-generation error: unsupported string expression node.' }
    }
}
function Emit-PointerExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'Variable' {
            if ($Node.Type -ne 'Pointer') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal type error: pointer expression expected.' }
            Emit-LoadRaxFrame -SlotPosition (0x80 + ([int]$Node.Slot * 16))
            return
        }
        'Call' {
            if ($Node.Type -ne 'Pointer' -or $Node.Builtin -cne 'StringData') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Only approved pointer-producing intrinsics may create pointer expressions in this language subset.' }
            Emit-BuiltinCall -Node $Node
            return
        }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Internal code-generation error: unsupported pointer expression node.' }
    }
}
function Emit-WriteCall {
    Emit-LoadRcxFrame -SlotPosition 0x78; Emit-LeaR9Frame -SlotPosition 0x70
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC7, 0x44, 0x24, 0x20, 0, 0, 0, 0)); Emit-CallIat -TargetRva ([UInt32]0x3078)
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
}
function Emit-PrintString {
    param([object] $Node)
    Emit-StringExpression -Node $Node; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD0)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-WriteCall
    $newlineItem = Register-DataConstant -Value "`r`n"; Emit-DataAddress -DataItem $newlineItem; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-Bytes -Bytes ([byte[]]@(0x41, 0xB8, 0x02, 0x00, 0x00, 0x00)); Emit-WriteCall
}
function Emit-PrintInteger {
    param([object] $Node)
    Emit-IntegerExpression -Node $Node; $formatItem = Register-DataConstant -Value '%d'; Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0)); Emit-LeaRcxFrame -SlotPosition 0x30; Emit-DataAddress -DataItem $formatItem; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC2)); Emit-CallIat -TargetRva ([UInt32]0x3090)
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x8E -Label (Get-ActiveFailureLabel); Emit-StoreEaxFrame -SlotPosition 0x74
    Emit-LoadEaxFrame -SlotPosition 0x74; Emit-LeaRdxFrame -SlotPosition 0x30; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x01, 0xC2)); Emit-Bytes -Bytes ([byte[]]@(0xC6, 0x02, 0x0D)); Emit-Bytes -Bytes ([byte[]]@(0xC6, 0x42, 0x01, 0x0A))
    Emit-LoadRcxFrame -SlotPosition 0x78; Emit-LeaRdxFrame -SlotPosition 0x30; Emit-LoadEaxFrame -SlotPosition 0x74; Emit-Bytes -Bytes ([byte[]]@(0x83, 0xC0, 0x02)); Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0)); Emit-LeaR9Frame -SlotPosition 0x70; Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC7, 0x44, 0x24, 0x20, 0, 0, 0, 0)); Emit-CallIat -TargetRva ([UInt32]0x3078); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
}
function Emit-Statement {
    param([object] $Statement)
    switch ($Statement.Kind) {
        'Let' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'Pointer') { Emit-PointerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            else { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'Pointer') { Emit-PointerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            else { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            return
        }
        'Print' { if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression } else { Emit-PrintString -Node $Statement.Expression }; return }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }; return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child }
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Mark-CodeLabel -Label $doneLabel
            }
            return
        }
        'While' {
            $loopStart = New-UniqueLabel -Prefix 'while_start'
            $loopDone = New-UniqueLabel -Prefix 'while_done'
            Mark-CodeLabel -Label $loopStart
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            Emit-JumpConditional -ConditionCode 0x84 -Label $loopDone # jz done
            foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
            Emit-Jump -Label $loopStart
            Mark-CodeLabel -Label $loopDone
            return
        }
        default { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message ("Unsupported statement kind '{0}'." -f $Statement.Kind) }
    }
}
function Add-ExpressionNonvolatileClobbers {
    param([object] $Node, [System.Collections.Generic.HashSet[string]] $Registers)
    if ($null -eq $Node) { return }
    if ($Node.Kind -eq 'Call') {
        switch ([string]$Node.Builtin) {
            'StringEqual' { $null = $Registers.Add('RSI'); $null = $Registers.Add('RDI') }
            'MemoryFill' { $null = $Registers.Add('RDI') }
            'AbiTestRbxClobber' { $null = $Registers.Add('RBX') }
            'AbiTestNonvolatileClobber' { foreach ($register in @('RBX','RSI','RDI','R12','R13','R14','R15')) { $null = $Registers.Add($register) } }
        }
        foreach ($argument in $Node.Arguments) { Add-ExpressionNonvolatileClobbers -Node $argument -Registers $Registers }
    } elseif ($Node.Kind -eq 'Unary') {
        Add-ExpressionNonvolatileClobbers -Node $Node.Operand -Registers $Registers
    } elseif ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') {
        Add-ExpressionNonvolatileClobbers -Node $Node.Left -Registers $Registers
        Add-ExpressionNonvolatileClobbers -Node $Node.Right -Registers $Registers
    }
}
function Add-StatementsNonvolatileClobbers {
    param([object[]] $Statements, [System.Collections.Generic.HashSet[string]] $Registers)
    foreach ($statement in $Statements) {
        if ($null -ne $statement.Expression) { Add-ExpressionNonvolatileClobbers -Node $statement.Expression -Registers $Registers }
        if ($null -ne $statement.Statements -and $statement.Statements.Count -gt 0) {
            Add-StatementsNonvolatileClobbers -Statements $statement.Statements -Registers $Registers
        }
        if ($null -ne $statement.ElseStatements -and $statement.ElseStatements.Count -gt 0) {
            Add-StatementsNonvolatileClobbers -Statements $statement.ElseStatements -Registers $Registers
        }
    }
}
function Initialize-ContextNonvolatileClobbers {
    param([object] $Context, [object[]] $Statements, [object] $ReturnExpression = $null)
    $registers = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    Add-StatementsNonvolatileClobbers -Statements $Statements -Registers $registers
    if ($null -ne $ReturnExpression) { Add-ExpressionNonvolatileClobbers -Node $ReturnExpression -Registers $registers }
    $order = @('RBX','RSI','RDI','R12','R13','R14','R15')
    $saved = [System.Collections.Generic.List[string]]::new()
    foreach ($register in $order) { if ($registers.Contains($register)) { $saved.Add($register) } }
    $Context.SavedNonvolatileRegisters = [string[]]$saved.ToArray()
}
function Record-PrologueOperation {
    param([object] $Context, [string] $Kind, [int] $Start, [int] $End, [string] $Register = '', [object] $Immediate = $null)
    if ($End -le $Start -or $Start -lt $Context.CodeStartOffset -or $End -gt $script:Code.Count) {
        throw "Invalid prologue operation boundary: $Kind $Start..$End."
    }
    $bytes = $script:Code.GetRange($Start, $End - $Start).ToArray()
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
    $operationIndex = $Context.PrologueOperations.Count
    $Context.PrologueOperations.Add([pscustomobject][ordered]@{
        operation_id = ([string]$Context.FunctionId + ':prologue:' + [string]$operationIndex)
        kind = $Kind
        register = if ([string]::IsNullOrEmpty($Register)) { $null } else { $Register }
        instruction_start = [int]($Start - $Context.CodeStartOffset)
        instruction_end = [int]($End - $Context.CodeStartOffset)
        code_offset = [int]($End - $Context.CodeStartOffset)
        immediate = $Immediate
        instruction_sha256 = $digest
    })
}
function Get-NonvolatilePushBytes {
    param([string] $Register)
    switch ($Register) {
        'RBX' { return [byte[]]@(0x53) }
        'RSI' { return [byte[]]@(0x56) }
        'RDI' { return [byte[]]@(0x57) }
        'R12' { return [byte[]]@(0x41,0x54) }
        'R13' { return [byte[]]@(0x41,0x55) }
        'R14' { return [byte[]]@(0x41,0x56) }
        'R15' { return [byte[]]@(0x41,0x57) }
        default { throw "Unsupported nonvolatile GPR push: $Register" }
    }
}
function Get-NonvolatilePopBytes {
    param([string] $Register)
    switch ($Register) {
        'RBX' { return [byte[]]@(0x5B) }
        'RSI' { return [byte[]]@(0x5E) }
        'RDI' { return [byte[]]@(0x5F) }
        'R12' { return [byte[]]@(0x41,0x5C) }
        'R13' { return [byte[]]@(0x41,0x5D) }
        'R14' { return [byte[]]@(0x41,0x5E) }
        'R15' { return [byte[]]@(0x41,0x5F) }
        default { throw "Unsupported nonvolatile GPR pop: $Register" }
    }
}
function Set-FrameSize {
    param([object] $Context, [int] $NodeCount)
    $Context.TempSlots = [Math]::Max(8, ($NodeCount + 8))
    $Context.ScratchPosition = [int](0x80 + ([int]$Context.SlotCount * 16) + ([int]$Context.TempSlots * 16))
    $required = [int]($Context.ScratchPosition + 0x1010)
    $extraPushCount = [int]$Context.SavedNonvolatileRegisters.Count
    $subAllocation = (Align-Up -Value ($required + (8 * $extraPushCount)) -Alignment 0x10) - (8 * $extraPushCount)
    if ($subAllocation -lt $required -or $subAllocation -le 0xF0 -or ($subAllocation % 8) -ne 0) {
        throw "Invalid unwindable stack allocation: required=$required extra_pushes=$extraPushCount allocation=$subAllocation."
    }
    if ($subAllocation -gt 0x100000) { throw "Function or main frame is too large: $subAllocation bytes." }
    $Context.RequiredLocalBytes = $required
    $Context.SubAllocationBytes = [int]$subAllocation
    $Context.FrameSize = [int]$subAllocation
    $Context.TotalStackDeltaBytes = [int](8 * (1 + $extraPushCount) + $subAllocation)
    if (($Context.TotalStackDeltaBytes % 16) -ne 8) { throw 'Windows x64 stack-alignment invariant failed after nonvolatile pushes and local allocation.' }
}
function Emit-StackProbe {
    param([int] $FrameSize)
    if ($FrameSize -le 0 -or ($FrameSize % 8) -ne 0) { throw "Invalid Windows x64 stack allocation: $FrameSize bytes." }
    if ($FrameSize -lt 0x1000) {
        $allocationStart = $script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC)); Emit-I32 -Value $FrameSize
        Record-PrologueOperation -Context $script:ActiveContext -Kind 'alloc_stack' -Start $allocationStart -End $script:Code.Count -Immediate $FrameSize
        return
    }

    $probeStart = $script:Code.Count
    $loopLabel = New-UniqueLabel -Prefix 'stack_probe_loop'
    $finalLabel = New-UniqueLabel -Prefix 'stack_probe_final'
    Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xE2)) # mov r10,rsp
    Emit-Bytes -Bytes ([byte[]]@(0x49, 0x81, 0xEA)); Emit-I32 -Value $FrameSize
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xE0)) # mov rax,rsp
    Mark-CodeLabel -Label $loopLabel
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x2D, 0x00, 0x10, 0x00, 0x00))
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x39, 0xD0))
    Emit-JumpConditional -ConditionCode 0x86 -Label $finalLabel
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0x00))
    Emit-Jump -Label $loopLabel
    Mark-CodeLabel -Label $finalLabel
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xD0))
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0x00))
    $allocationStart = $script:Code.Count
    Record-PrologueOperation -Context $script:ActiveContext -Kind 'stack_probe' -Start $probeStart -End $allocationStart
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC)); Emit-I32 -Value $FrameSize
    Record-PrologueOperation -Context $script:ActiveContext -Kind 'alloc_stack' -Start $allocationStart -End $script:Code.Count -Immediate $FrameSize
}
function Emit-Prologue {
    param([object] $Context, [object] $Function = $null)
    if ($null -eq $Context -or [string]::IsNullOrEmpty([string]$Context.FunctionId)) { throw 'Function prologue has no stable owner identity.' }
    $script:ActiveContext = $Context; $script:TempDepth = 0
    if ($Context.CodeStartOffset -lt 0) { $Context.CodeStartOffset = $script:Code.Count }
    $pushStart = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x55)) # mandatory push rbp
    Record-PrologueOperation -Context $Context -Kind 'push_nonvol' -Start $pushStart -End $script:Code.Count -Register 'RBP'
    foreach ($register in $Context.SavedNonvolatileRegisters) {
        $pushStart = $script:Code.Count
        Emit-Bytes -Bytes (Get-NonvolatilePushBytes -Register $register)
        Record-PrologueOperation -Context $Context -Kind 'push_nonvol' -Start $pushStart -End $script:Code.Count -Register $register
    }
    Emit-StackProbe -FrameSize $Context.SubAllocationBytes
    $frameStart = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0xAC,0x24,0xF0,0x00,0x00,0x00)) # lea rbp,[rsp+0xF0]
    Record-PrologueOperation -Context $Context -Kind 'set_frame_pointer' -Start $frameStart -End $script:Code.Count -Register 'RBP' -Immediate 0xF0
    if ($null -ne $Function) {
        $homeStart = $script:Code.Count
        $registerIndex = 0
        for ($i = 0; $i -lt $Function.Parameters.Count; $i++) {
            $slotPosition = 0x80 + ($i * 16)
            if ([string]$Function.Parameters[$i].Type -eq 'String') {
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'String pointer exceeds Windows x64 argument registers.' }
                }
                switch ($registerIndex + 1) {
                    1 { Emit-StoreEdxFrame -SlotPosition ($slotPosition + 8) }
                    2 { Emit-StoreR8dFrame -SlotPosition ($slotPosition + 8) }
                    3 { Emit-StoreR9dFrame -SlotPosition ($slotPosition + 8) }
                    default { throw 'String byte length exceeds Windows x64 argument registers.' }
                }
                $registerIndex += 2
            } elseif ([string]$Function.Parameters[$i].Type -eq 'Pointer') {
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'Pointer parameter exceeds Windows x64 argument registers.' }
                }
                $registerIndex++
            } else {
                switch ($registerIndex) {
                    0 { Emit-StoreEcxFrame -SlotPosition $slotPosition }
                    1 { Emit-StoreEdxFrame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8dFrame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9dFrame -SlotPosition $slotPosition }
                    default { throw 'Integer parameter exceeds Windows x64 argument registers.' }
                }
                $registerIndex++
            }
        }
        if ($script:Code.Count -gt $homeStart) {
            Record-PrologueOperation -Context $Context -Kind 'parameter_home' -Start $homeStart -End $script:Code.Count
        }
    }
    $Context.PrologueEndOffset = $script:Code.Count
    if (($Context.PrologueEndOffset - $Context.CodeStartOffset) -gt 255) {
        throw "Windows x64 v1 prologue exceeds the 255-byte UNWIND_INFO limit: $($Context.Name)."
    }
}
function Emit-ExecutableStartup {
    if ($null -eq $script:ActiveContext -or $script:OutputKind -ne 'Executable') { throw 'Executable startup initialization emitted outside the entry body.' }
    $script:ActiveContext.EntryInitializationStartOffset = $script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0xF5,0xFF,0xFF,0xFF,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3070); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xF8,0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
    Emit-StoreRaxFrame -SlotPosition 0x78
    $script:ActiveContext.EntryInitializationEndOffset = $script:Code.Count
}
function Emit-Epilogue {
    if ($null -eq $script:ActiveContext) { throw 'Epilogue emitted without an active function context.' }
    $context = $script:ActiveContext
    $start = $script:Code.Count
    $trim = [int]$context.SubAllocationBytes - 0xF0
    if ($trim -lt 0) { throw "Invalid epilogue stack trim for $($context.Name): $trim." }
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0xA5)); Emit-I32 -Value $trim # lea rsp,[rbp+SubAllocationBytes-0xF0]
    for ($index = $context.SavedNonvolatileRegisters.Count - 1; $index -ge 0; $index--) {
        Emit-Bytes -Bytes (Get-NonvolatilePopBytes -Register $context.SavedNonvolatileRegisters[$index])
    }
    Emit-Bytes -Bytes ([byte[]]@(0x5D,0xC3)) # pop rbp; ret
    return [pscustomobject]@{ StartOffset = $start; EndOffset = $script:Code.Count }
}
function Test-ImageBasic {
    param([byte[]] $Image)
    if ($Image.Length -lt 0x400 -or $Image[0] -ne 0x4D -or $Image[1] -ne 0x5A) { throw 'Internal linker validation: invalid DOS header.' }
    $pe = [BitConverter]::ToInt32($Image, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Image.Length -or $Image[$pe] -ne 0x50 -or $Image[$pe + 1] -ne 0x45) { throw 'Internal linker validation: invalid PE header/signature.' }
    if ([BitConverter]::ToUInt16($Image, $pe + 4) -ne 0x8664) { throw 'Internal linker validation: target machine is not AMD64.' }
    if ([BitConverter]::ToUInt16($Image, $pe + 24) -ne 0x020B) { throw 'Internal linker validation: optional header is not PE32+.' }
    $count = [BitConverter]::ToUInt16($Image, $pe + 6)
    $expectedCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } else { 4 }
    if ($count -ne $expectedCount) { throw "Internal linker validation: expected $expectedCount sections, found $count." }
    $fileCharacteristics = [BitConverter]::ToUInt16($Image, $pe + 22)
    if ($script:OutputKind -eq 'DynamicLibrary') {
        if (($fileCharacteristics -band 0x2000) -eq 0) { throw 'Internal linker validation: IMAGE_FILE_DLL is missing.' }
        if ([BitConverter]::ToUInt32($Image, $pe + 24 + 112) -eq 0 -or [BitConverter]::ToUInt32($Image, $pe + 24 + 116) -lt 40) { throw 'Internal linker validation: DLL export directory is missing.' }
    } elseif (($fileCharacteristics -band 0x2000) -ne 0) { throw 'Internal linker validation: EXE output must not set IMAGE_FILE_DLL.' }
    $table = $pe + 24 + [BitConverter]::ToUInt16($Image, $pe + 20)
    if (($table + ($count * 40)) -gt [BitConverter]::ToUInt32($Image, $pe + 24 + 60)) { throw 'Internal linker validation: section headers exceed SizeOfHeaders.' }
    $optional = $pe + 24
    $optionalSize = [BitConverter]::ToUInt16($Image, $pe + 20)
    $sectionTable = $optional + $optionalSize
    $relocSectionRva = [UInt32]0
    for ($sectionIndex = 0; $sectionIndex -lt $count; $sectionIndex++) {
        $header = $sectionTable + ($sectionIndex * 40)
        $sectionName = [System.Text.Encoding]::ASCII.GetString($Image, $header, 8).Trim([char[]]@(0))
        if ($sectionName -eq '.reloc') { $relocSectionRva = [BitConverter]::ToUInt32($Image, $header + 12); break }
    }
    $relocRva = [BitConverter]::ToUInt32($Image, $optional + 152); $relocSize = [BitConverter]::ToUInt32($Image, $optional + 156)
    if ($relocSectionRva -eq 0 -or $relocRva -ne $relocSectionRva -or $relocSize -ne 12) { throw 'Internal linker validation: base relocation directory is missing or malformed.' }
    if ($script:OutputKind -eq 'DynamicLibrary') {
        $entryRva = [BitConverter]::ToUInt32($Image, $optional + 16)
        $entryOffset = $null
        for ($sectionIndex = 0; $sectionIndex -lt $count; $sectionIndex++) {
            $header = $sectionTable + ($sectionIndex * 40)
            $sectionName = [System.Text.Encoding]::ASCII.GetString($Image, $header, 8).Trim([char[]]@(0))
            if ($sectionName -eq '.text') {
                $sectionRva = [BitConverter]::ToUInt32($Image, $header + 12)
                $rawPointer = [BitConverter]::ToUInt32($Image, $header + 20)
                $entryOffset = [int]($rawPointer + ($entryRva - $sectionRva)); break
            }
        }
        $expectedDllMain = [byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3)
        if ($null -eq $entryOffset -or ($entryOffset + $expectedDllMain.Length) -gt $Image.Length) { throw 'Internal linker validation: DLL entrypoint is not backed by .text.' }
        for ($j = 0; $j -lt $expectedDllMain.Length; $j++) { if ($Image[$entryOffset + $j] -ne $expectedDllMain[$j]) { throw 'Internal linker validation: DLL entrypoint is not the side-effect-free TRUE stub.' } }
    }
}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'The Sharnou compiler emits x64 PE32+ executables and requires 64-bit Windows.' }
$sourceItem = Get-Item -LiteralPath $Source -ErrorAction Stop
if ($sourceItem.PSIsContainer) { throw "Source path is not a file: $Source" }
$sourceFullPath = $sourceItem.FullName; $outputFullPath = [System.IO.Path]::GetFullPath($Output)
if ([string]::Equals($sourceFullPath, $outputFullPath, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'The output path must not overwrite the source file.' }
foreach ($stalePath in @($outputFullPath, ($outputFullPath + '.nc3b3a.json'), ($outputFullPath + '.unwindinfo.bin'), ($outputFullPath + '.unwindinfo.json'), ($outputFullPath + '.unwind-linkmap.json'), ($outputFullPath + '.native-seh-raiseexception-callsite.json'), ($outputFullPath + '.native-seh-landing-contract.json'))) {
    if (Test-Path -LiteralPath $stalePath) { Remove-Item -LiteralPath $stalePath -Force }
}

$script:OutputKind = $OutputKind
$script:EnableInternalAbiTestIntrinsics = [bool]$EnableInternalAbiTestIntrinsics
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_string_data'; Builtin = 'StringData'; ParameterTypes = @('String'); ReturnType = 'Pointer' },
    [pscustomobject]@{ Name = 'sh_pointer_equal'; Builtin = 'PointerEqual'; ParameterTypes = @('Pointer', 'Pointer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8'; Builtin = 'SpanReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_write_u8'; Builtin = 'SpanWriteByte'; ParameterTypes = @('String', 'Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' }
)
if ($EnableInternalAbiTestIntrinsics) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_pointer_high32_nonzero'
        Builtin = 'AbiPointerHigh32'
        ParameterTypes = @('Pointer')
        ReturnType = 'Integer'
    }
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_rbx_clobber'
        Builtin = 'AbiTestRbxClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_nonvolatile_clobber'
        Builtin = 'AbiTestNonvolatileClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($script:NativeSehRaiseExceptionTestEnabled) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_seh_raise_test'
        Builtin = 'SehRaiseExceptionTest'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($script:NativeSehCatchTransferImportTestEnabled) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_seh_unwind_import_test'
        Builtin = 'SehUnwindImportTest'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }
$exportedFunctions = @($script:Functions.Values | Where-Object { $_.Exported })
if ($script:NativeSehNonleafCallbackTestEnabled) {
    $callbackSymbol = 'SharnouSehPersonalityNonleaf'
    if (-not $script:Functions.ContainsKey($callbackSymbol)) { throw 'B.2 requires a declared SharnouSehPersonalityNonleaf callback function.' }
    $callbackFunction = $script:Functions[$callbackSymbol]
    if (-not [bool]$callbackFunction.Exported) { throw 'B.2 nonleaf callback must be an explicit DLL export.' }
    $expectedCallbackParameters=@('ExceptionRecord','EstablisherFrame','ContextRecord','DispatcherContext')
    if (@($callbackFunction.Parameters).Count -ne 4) {
        throw 'B.2 nonleaf callback must declare exactly four Pointer parameters in the Windows x64 callback slot order.'
    }
    for($parameterIndex=0;$parameterIndex -lt 4;$parameterIndex++){
        if([string]$callbackFunction.Parameters[$parameterIndex].Type -cne 'Pointer' -or
           [string]$callbackFunction.Parameters[$parameterIndex].Text -cne $expectedCallbackParameters[$parameterIndex]){
            throw 'B.2 callback parameters must be Pointer ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext in that exact order.'
        }
    }
}
if ($script:OutputKind -eq 'Executable' -and ($exportedFunctions.Count -gt 0 -or $script:NativeSehPersonalityEnabled)) {
    Throw-SourceError -Line 1 -Column 1 -Message 'Dynamic-library exports and the native SEH personality profile require -OutputKind DynamicLibrary.'
}
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($exportedFunctions.Count -eq 0) { throw 'DynamicLibrary output requires at least one explicit export fn declaration; the SEH leaf profile does not replace the owned language-function baseline.' }
    if ($script:NativeSehPersonalityEnabled) {
        $reservedNativeNames=@('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
        foreach ($reservedName in $reservedNativeNames) {
            if ($script:Functions.ContainsKey($reservedName)) { throw "Function symbol '$reservedName' is reserved for the NC.3B.4C.1 native SEH leaf profile." }
        }
    }
    foreach ($exported in $exportedFunctions) {
        $script:SourceDisplay = $exported.ModulePath
        if ($exported.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Throw-SourceError -Line 1 -Column 1 -Message ("Export name '{0}' is not a valid ASCII identifier." -f $exported.Name) }
        if ($script:NativeSehNonleafCallbackTestEnabled -and $exported.Name -ceq 'SharnouSehPersonalityNonleaf') {
            $expectedNames=@('ExceptionRecord','EstablisherFrame','ContextRecord','DispatcherContext')
            if($exported.Parameters.Count -ne 4){Throw-SourceError -Line 1 -Column 1 -Message 'B.2 nonleaf callback export requires four Pointer parameters.'}
            for($i=0;$i -lt 4;$i++){
                if([string]$exported.Parameters[$i].Type -cne 'Pointer' -or [string]$exported.Parameters[$i].Text -cne $expectedNames[$i]){
                    Throw-SourceError -Line 1 -Column 1 -Message 'B.2 callback export signature must be four ordered Pointer parameters: ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext.'
                }
            }
        } elseif ($exported.Parameters.Count -ne 2 -or $exported.Parameters[0].Type -ne 'String' -or $exported.Parameters[1].Type -ne 'String') {
            Throw-SourceError -Line 1 -Column 1 -Message ("Export '{0}' must use exactly two String parameters for the four-slot Win64 pointer/length ABI." -f $exported.Name)
        }
    }
}
if ($script:NativeSehRaiseExceptionTestEnabled) {
    if (-not $script:Functions.ContainsKey($script:NativeSehRaiseExceptionOwnerSymbol)) { throw "C2B.1 EHANDLER owner '$($script:NativeSehRaiseExceptionOwnerSymbol)' is not a declared language function." }
    $raiseOwner = $script:Functions[$script:NativeSehRaiseExceptionOwnerSymbol]
    if (-not [bool]$raiseOwner.Exported -or $raiseOwner.Parameters.Count -ne 2 -or $raiseOwner.Parameters[0].Type -cne 'String' -or $raiseOwner.Parameters[1].Type -cne 'String') { throw 'C2B.1 EHANDLER owner must be an exported function with the established two-String Win64 ABI.' }
}

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; FunctionId = 'entry:__entry'; RuntimeFailureLabel = '__entry_runtime_fail'; SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
foreach ($module in $script:Modules) { Parse-Module -Module $module }
if ($script:NativeSehNonleafCallbackTestEnabled) {
    $callbackFunction = $script:Functions['SharnouSehPersonalityNonleaf']
    if ($script:NativeSehCallbackHelperAbiTestEnabled) {
        $helperSymbol = [string]$script:NativeSehCallbackHelperSymbol
        if (-not $script:Functions.ContainsKey($helperSymbol)) { throw 'B.3 requires one declared SharnouSehCallbackHelper function.' }
        $helperFunction = $script:Functions[$helperSymbol]
        if (@($callbackFunction.BodyStatements).Count -ne 0) { throw 'B.3 callback must contain only the direct helper-forwarding return; callback-side statement execution is forbidden.' }
        if (@($helperFunction.BodyStatements).Count -ne 0) { throw 'B.3 helper must be a read-only observer expression with no statement-side memory access or mutation.' }
        if ([bool]$helperFunction.Exported) { throw 'B.3 callback helper must remain an internal non-exported function.' }
        if (@($helperFunction.Parameters).Count -ne 4 -or @($helperFunction.Parameters | Where-Object { [string]$_.Type -cne 'Pointer' }).Count -ne 0) {
            throw 'B.3 callback helper must declare exactly four Pointer parameters.'
        }
        if ($null -eq $callbackFunction.ReturnExpression -or $callbackFunction.ReturnExpression.Kind -cne 'Call' -or
            -not [string]::IsNullOrEmpty([string]$callbackFunction.ReturnExpression.Builtin) -or
            [string]$callbackFunction.ReturnExpression.Name -cne $helperSymbol -or
            @($callbackFunction.ReturnExpression.Arguments).Count -ne 4) {
            throw 'B.3 callback must directly return exactly one call to SharnouSehCallbackHelper with the four original parameters.'
        }
        $callbackArgumentNames = @('ExceptionRecord','EstablisherFrame','ContextRecord','DispatcherContext')
        for ($argumentIndex=0; $argumentIndex -lt 4; $argumentIndex++) {
            $argument = $callbackFunction.ReturnExpression.Arguments[$argumentIndex]
            if ($argument.Kind -cne 'Variable' -or [string]$argument.Name -cne $callbackArgumentNames[$argumentIndex] -or [string]$argument.Type -cne 'Pointer') {
                throw 'B.3 callback helper arguments must be the original ExceptionRecord, EstablisherFrame, ContextRecord, DispatcherContext Pointer values in exact order.'
            }
        }
        if ($null -eq $helperFunction.ReturnExpression -or [string]$helperFunction.ReturnExpression.Type -cne 'Integer') {
            throw 'B.3 callback helper must return an Integer observer disposition.'
        }
        $pointerComparisons = [System.Collections.Generic.List[object]]::new()
        Add-BuiltinOccurrenceFromExpression -Node $helperFunction.ReturnExpression -BuiltinName 'PointerEqual' -Matches $pointerComparisons
        if ($pointerComparisons.Count -ne 4) { throw 'B.3 helper must compare all four opaque pointers exactly once.' }
        $stringDataOccurrences = [System.Collections.Generic.List[object]]::new()
        Add-BuiltinOccurrenceFromExpression -Node $helperFunction.ReturnExpression -BuiltinName 'StringData' -Matches $stringDataOccurrences
        if ($stringDataOccurrences.Count -ne 4 -or (Get-ExpressionCallCount -Node $helperFunction.ReturnExpression) -ne 9) {
            throw 'B.3 helper observer is restricted to exactly four read-only pointer comparisons, four constant-address loads, and one nonvolatile-register probe.'
        }
        $helperParameterNames = @('HelperExceptionRecord','HelperEstablisherFrame','HelperContextRecord','HelperDispatcherContext')
        $sentinelNames = @('B3_SENTINEL_EXCEPTION','B3_SENTINEL_ESTABLISHER','B3_SENTINEL_CONTEXT','B3_SENTINEL_DISPATCHER')
        for ($pointerIndex=0; $pointerIndex -lt 4; $pointerIndex++) {
            $comparison = $pointerComparisons[$pointerIndex]
            if (@($comparison.Arguments).Count -ne 2 -or $comparison.Arguments[0].Kind -cne 'Variable' -or
                [string]$comparison.Arguments[0].Name -cne $helperParameterNames[$pointerIndex] -or
                $comparison.Arguments[1].Kind -cne 'Call' -or [string]$comparison.Arguments[1].Builtin -cne 'StringData' -or
                @($comparison.Arguments[1].Arguments).Count -ne 1 -or $comparison.Arguments[1].Arguments[0].Kind -cne 'String' -or
                [string]$comparison.Arguments[1].Arguments[0].Value -cne $sentinelNames[$pointerIndex]) {
                throw 'B.3 helper pointer observer comparisons must bind each original argument position to its distinct designated sentinel.'
            }
        }
        $clobberOccurrences = [System.Collections.Generic.List[object]]::new()
        Add-BuiltinOccurrenceFromExpression -Node $helperFunction.ReturnExpression -BuiltinName 'AbiTestNonvolatileClobber' -Matches $clobberOccurrences
        if ($clobberOccurrences.Count -ne 1 -or $helperFunction.ReturnExpression.Kind -cne 'Comparison' -or
            [string]$helperFunction.ReturnExpression.Operator -cne '==' -or
            $helperFunction.ReturnExpression.Right.Kind -cne 'Integer' -or [Int64]$helperFunction.ReturnExpression.Right.Value -ne 5) {
            throw 'B.3 helper observer must combine four ordered pointer comparisons and one nonvolatile-clobber probe into the exact success value 5.'
        }
    } elseif ($null -eq $callbackFunction.ReturnExpression -or [string]$callbackFunction.ReturnExpression.Type -cne 'Integer' -or
        $callbackFunction.ReturnExpression.Kind -cne 'Integer' -or [Int64]$callbackFunction.ReturnExpression.Value -ne 1) {
        throw 'B.2 callback must return the 32-bit EXCEPTION_CONTINUE_SEARCH value 1.'
    }
}
if ($script:NativeSehRaiseExceptionTestEnabled) {
    $raiseOccurrenceCount = 0
    foreach ($functionObject in $script:Functions.Values) {
        $matches = [System.Collections.Generic.List[object]]::new()
        Add-BuiltinOccurrenceFromStatements -Statements $functionObject.BodyStatements -BuiltinName 'SehRaiseExceptionTest' -Matches $matches
        Add-BuiltinOccurrenceFromExpression -Node $functionObject.ReturnExpression -BuiltinName 'SehRaiseExceptionTest' -Matches $matches
        if ($matches.Count -gt 0 -and [string]$functionObject.Name -cne $script:NativeSehRaiseExceptionOwnerSymbol) { throw 'C2B.1 RaiseException intrinsic is permitted only inside the mapped EHANDLER owner function.' }
        $raiseOccurrenceCount += $matches.Count
    }
    if ($raiseOccurrenceCount -ne 1) { throw 'C2B.1 requires exactly one sh_seh_raise_test() call in its EHANDLER owner function.' }
    if ($script:NativeSehCatchTransferImportTestEnabled) {
        $unwindOccurrenceCount = 0
        foreach ($functionObject in $script:Functions.Values) {
            $matches = [System.Collections.Generic.List[object]]::new()
            Add-BuiltinOccurrenceFromStatements -Statements $functionObject.BodyStatements -BuiltinName 'SehUnwindImportTest' -Matches $matches
            Add-BuiltinOccurrenceFromExpression -Node $functionObject.ReturnExpression -BuiltinName 'SehUnwindImportTest' -Matches $matches
            if ($matches.Count -gt 0 -and [string]$functionObject.Name -cne $script:NativeSehRaiseExceptionOwnerSymbol) {
                throw 'C3.0 RtlUnwindEx import intrinsic is permitted only inside the mapped EHANDLER owner function.'
            }
            $unwindOccurrenceCount += $matches.Count
        }
        if ($unwindOccurrenceCount -ne 1) { throw 'C3.0 requires exactly one sh_seh_unwind_import_test() call in the EHANDLER owner function.' }
    }
}

$script:FunctionContexts = [System.Collections.Generic.List[object]]::new()
if ($script:OutputKind -eq 'Executable') {
    Initialize-ContextNonvolatileClobbers -Context $script:MainContext -Statements $script:MainStatements.ToArray()
    Set-FrameSize -Context $script:MainContext -NodeCount (Get-StatementsNodeCount -Statements $script:MainStatements.ToArray())
    $script:FunctionContexts.Add($script:MainContext)
}
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Initialize-ContextNonvolatileClobbers -Context $functionObject.Context -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    Set-FrameSize -Context $functionObject.Context -NodeCount (Get-StatementsNodeCount -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression)
    $script:FunctionContexts.Add($functionObject.Context)
}

$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:CodeLabelOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$script:OwnershipBranchEdges = [System.Collections.Generic.List[object]]::new()
$script:LeafCodeRanges = [System.Collections.Generic.List[object]]::new()
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
$script:UniqueLabel = 0

if ($script:OutputKind -eq 'Executable') {
    $context = $script:MainContext
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label '__entry'
    Emit-Prologue -Context $context
    Emit-ExecutableStartup
    foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0x31,0xC0))
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEntryEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEntryEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0xB8,0x01,0x00,0x00,0x00))
    $context.FailureEpilogueStartOffset = $script:Code.Count
    $failureEntryEpilogue = Emit-Epilogue
    $context.FailureEpilogueEndOffset = $failureEntryEpilogue.EndOffset
    $context.CodeEndOffset = $script:Code.Count
}

foreach ($functionObject in ($script:Functions.Values | Sort-Object Index)) {
    $context = $functionObject.Context
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label $functionObject.Label
    Emit-Prologue -Context $context -Function $functionObject
    if ($script:NativeSehC322CActualTransferTestEnabled -and
        ([string]$functionObject.Name -ceq 'SharnouSehPersonalityNonleaf' -or
         [string]$functionObject.Name -ceq [string]$script:NativeSehCallbackHelperSymbol)) {
        # Put the observer marker at the first body instruction, never before PUSH RBP.
        # This preserves the Windows x64 function-entry/unwind contract while allowing
        # a child-memory INT3 on a one-byte NOP with no CONTEXT writes.
        Emit-Bytes -Bytes ([byte[]]@(0x90))
    }
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $context; $script:TempDepth = 0
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    if ($script:NativeSehRtlUnwindExStagingTestEnabled -and [string]$functionObject.Name -ceq $script:NativeSehCallbackHelperSymbol) {
        if ($script:NativeSehB4UnwindCallSites.Count -ne 0 -or $script:NativeSehLandingContracts.Count -ne 1) {
            throw 'B.4 requires exactly one helper callsite and one previously emitted C3.2.2-A owner-local landing contract.'
        }
        $b4Landing = $script:NativeSehLandingContracts[0]
        $b4LandingLabel = [string]$b4Landing.landing_label
        if (-not $script:CodeLabels.ContainsKey($b4LandingLabel) -or
            [string]$b4Landing.owner_symbol -cne $script:NativeSehRaiseExceptionOwnerSymbol -or
            [string]$b4Landing.owner_function_id -cne [string]$script:CodeLabelOwners[$b4LandingLabel]) {
            throw 'B.4 TargetIp must resolve to the exact compiler-owned C3.2.2-A landing label in the mapped EHANDLER owner.'
        }
        $exceptionSlot = 0x80
        $establisherSlot = 0x90
        $contextSlot = 0xA0
        $branchAroundLabel = New-UniqueLabel -Prefix 'b4_rtlunwindex_quarantine_resume'
        $branchAroundOffset = -1
        $unwindGuard = [ordered]@{
            load_exception_record_offset = -1
            load_exception_flags_offset = -1
            test_unwind_flags_offset = -1
            conditional_to_call_offset = -1
            set_continue_search_offset = -1
            skip_unwind_call_offset = -1
            call_path_offset = -1
            mask = 0x66
        }
        if ($script:NativeSehC322CActualTransferTestEnabled) {
            # RtlUnwindEx re-enters language handlers while walking the stack.
            # The target frame's EHANDLER must return ExceptionContinueSearch and
            # MUST NOT recursively invoke RtlUnwindEx during UNWINDING/TARGET_UNWIND.
            # ExceptionFlags bits: EXCEPTION_UNWINDING=0x2, EXIT_UNWIND=0x4,
            # TARGET_UNWIND=0x20, COLLIDED_UNWIND=0x40.
            $unwindGuard.load_exception_record_offset = [int]$script:Code.Count
            Emit-LoadRaxFrame -SlotPosition $exceptionSlot
            $unwindGuard.load_exception_flags_offset = [int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0x8B,0x40,0x04)) # mov eax,dword ptr [rax+4]
            $unwindGuard.test_unwind_flags_offset = [int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0xF7,0xC0,0x66,0x00,0x00,0x00)) # test eax,66h
            $callPathLabel = New-UniqueLabel -Prefix 'c322c_initial_dispatch_call'
            $unwindGuard.conditional_to_call_offset = [int]$script:Code.Count
            Emit-JumpConditional -ConditionCode ([byte]0x84) -Label $callPathLabel # JZ: first dispatch only
            $unwindGuard.set_continue_search_offset = [int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00)) # mov eax, ExceptionContinueSearch
            $unwindGuard.skip_unwind_call_offset = [int]$script:Code.Count
            Emit-Jump -Label $branchAroundLabel
            $unwindGuard.call_path_offset = [int]$script:Code.Count
            Mark-CodeLabel -Label $callPathLabel
        } else {
            $branchAroundOffset = [int]$script:Code.Count
            Emit-Jump -Label $branchAroundLabel
        }
        $quarantineStartOffset = [int]$script:Code.Count

        $contextLoadOffset = [int]$script:Code.Count
        Emit-LoadRaxFrame -SlotPosition $contextSlot
        $stackAllocationOffset = [int]$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x30)) # 32-byte shadow space + two 8-byte stack arguments
        $contextStoreOffset = [int]$script:Code.Count
        Emit-StackArgumentRax -Offset 0x20
        $historyStoreOffset = [int]$script:Code.Count
        Emit-StackArgumentImmediate -Offset 0x28 -Value 0
        $targetFrameLoadOffset = [int]$script:Code.Count
        Emit-LoadRcxFrame -SlotPosition $establisherSlot
        $targetIpLeaOffset = [int]$script:Code.Count
        Emit-LeaRdxCodeLabel -Label $b4LandingLabel
        $exceptionRecordLoadOffset = [int]$script:Code.Count
        Emit-LoadR8Frame -SlotPosition $exceptionSlot
        $returnValueLoadOffset = [int]$script:Code.Count
        $returnValueSentinel = [UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)
        Emit-Bytes -Bytes ([byte[]]@(0x49,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$returnValueSentinel))
        $b4CallsiteMarkerOffset = -1
        if ($script:NativeSehC322CActualTransferTestEnabled) {
            # Break on a one-byte NOP immediately before the FF 15 call. After INT3,
            # Windows has already advanced RIP to the real call instruction; no thread-context write is needed.
            $b4CallsiteMarkerOffset = [int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0x90))
        }
        $b4CallsiteOffset = [int]$script:Code.Count
        Emit-CallIat -TargetRva ([UInt32]0x30A8) # existing C3.0 KERNEL32.dll!RtlUnwindEx IAT slot
        $postCallTrapOffset = -1
        if ($script:NativeSehC322CActualTransferTestEnabled) {
            $postCallTrapOffset = [int]$script:Code.Count
            Emit-Bytes -Bytes ([byte[]]@(0xCC)) # A normal API return is a hard failure; only OS transfer to the owner landing is success.
        }
        $stackRestoreOffset = [int]$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x30))
        Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
        $quarantineEndOffset = [int]$script:Code.Count
        Mark-CodeLabel -Label $branchAroundLabel
        $script:NativeSehB4UnwindCallSites.Add([pscustomobject][ordered]@{
            owner_function_id=[string]$context.FunctionId
            owner_symbol=[string]$context.Name
            branch_around_offset=$branchAroundOffset
            actual_transfer_profile=[bool]$script:NativeSehC322CActualTransferTestEnabled
            post_call_trap_offset=$postCallTrapOffset
            unwind_reentry_guard=$unwindGuard
            quarantine_start_offset=$quarantineStartOffset
            quarantine_end_offset=$quarantineEndOffset
            quarantine_resume_offset=[int]$script:CodeLabels[$branchAroundLabel]
            landing_owner_function_id=[string]$b4Landing.owner_function_id
            landing_owner_symbol=[string]$b4Landing.owner_symbol
            landing_label=$b4LandingLabel
            landing_offset=[int]$b4Landing.landing_offset
            context_load_offset=$contextLoadOffset
            stack_allocation_offset=$stackAllocationOffset
            context_store_offset=$contextStoreOffset
            history_store_offset=$historyStoreOffset
            target_frame_load_offset=$targetFrameLoadOffset
            target_ip_lea_offset=$targetIpLeaOffset
            exception_record_load_offset=$exceptionRecordLoadOffset
            return_value_load_offset=$returnValueLoadOffset
            callsite_code_offset=$b4CallsiteOffset
            callsite_marker_offset=$b4CallsiteMarkerOffset
            stack_restore_offset=$stackRestoreOffset
            exception_record_frame_slot=$exceptionSlot
            establisher_frame_frame_slot=$establisherSlot
            context_record_frame_slot=$contextSlot
            exception_record_frame_disp=(Get-FrameDisp -SlotPosition $exceptionSlot)
            establisher_frame_frame_disp=(Get-FrameDisp -SlotPosition $establisherSlot)
            context_record_frame_disp=(Get-FrameDisp -SlotPosition $contextSlot)
            return_value_sentinel_hex='0x534841524E4F5531'
            stack_allocation_bytes=48
            shadow_space_bytes=32
            stack_argument_bytes=16
            api_invocation_enabled=$false
            api_executed=$false
        })
    }
    if ($script:NativeSehLandingContractTestEnabled -and [string]$functionObject.Name -ceq $script:NativeSehRaiseExceptionOwnerSymbol) {
        if ($script:NativeSehLandingContracts.Count -ne 0 -or $script:NativeSehRaiseCallSites.Count -ne 1 -or $script:NativeSehUnwindCallSites.Count -ne 1) { throw 'C3.2.2-A requires exactly one owner and one RaiseException/RtlUnwindEx source marker.' }
        if (($context.TotalStackDeltaBytes % 16) -ne 8 -or $context.FrameSize -le 0) { throw 'C3.2.2-A owner prologue does not establish the required Windows x64 body alignment.' }
        $scopeOwnerRows = @($script:NativeSehRaiseScopeMap.functions | Where-Object { [string]$_.function_symbol -ceq [string]$script:NativeSehRaiseExceptionOwnerSymbol })
        if ($scopeOwnerRows.Count -ne 1) { throw 'C3.2.2-A scope map does not contain exactly one target-frame owner.' }
        $raiseRelativeOffset = [Int64]$script:NativeSehRaiseCallSites[0].code_offset - [Int64]$context.CodeStartOffset
        if ($raiseRelativeOffset -lt 0) { throw 'C3.2.2-A RaiseException callsite is outside the owner function.' }
        $eligibleLandingScopes = @($scopeOwnerRows[0].scopes | Where-Object {
            [string]$_.kind -ceq 'CATCH' -and $null -eq $_.filter_symbol -and [UInt64]$_.flags -eq 0 -and
            [UInt64]$_.protected_begin_offset -le [UInt64]$raiseRelativeOffset -and [UInt64]$raiseRelativeOffset -lt [UInt64]$_.protected_end_offset
        })
        if ($eligibleLandingScopes.Count -eq 0) { throw 'C3.2.2-A has no filter-free CATCH scope protecting the real RaiseException callsite.' }
        $maxLandingDepth = [UInt64](($eligibleLandingScopes | Measure-Object -Property lexical_depth -Maximum).Maximum)
        $deepestLandingScopes = @($eligibleLandingScopes | Where-Object { [UInt64]$_.lexical_depth -eq $maxLandingDepth })
        if ($deepestLandingScopes.Count -gt 1) {
            $landingParents = @($deepestLandingScopes | ForEach-Object { [UInt64]$_.parent_scope_index } | Sort-Object -Unique)
            if ($landingParents.Count -ne 1) { throw 'C3.2.2-A deepest catch candidates have ambiguous lexical parents.' }
            $deepestLandingScopes = @($deepestLandingScopes | Sort-Object -Property order,scope_index)
        }
        $selectedLandingScope = $deepestLandingScopes[0]
        $ownerScopeArray = @($scopeOwnerRows[0].scopes)
        $selectedScopeIndices = [System.Collections.Generic.List[int]]::new()
        for ($scopeOrdinal = 0; $scopeOrdinal -lt $ownerScopeArray.Count; $scopeOrdinal++) {
            $candidateScope = $ownerScopeArray[$scopeOrdinal]
            if ([string]$candidateScope.kind -ceq [string]$selectedLandingScope.kind -and
                [string]$candidateScope.handler_symbol -ceq [string]$selectedLandingScope.handler_symbol -and
                [UInt64]$candidateScope.protected_begin_offset -eq [UInt64]$selectedLandingScope.protected_begin_offset -and
                [UInt64]$candidateScope.protected_end_offset -eq [UInt64]$selectedLandingScope.protected_end_offset -and
                [UInt64]$candidateScope.parent_scope_index -eq [UInt64]$selectedLandingScope.parent_scope_index -and
                [UInt64]$candidateScope.lexical_depth -eq [UInt64]$selectedLandingScope.lexical_depth -and
                [UInt64]$candidateScope.order -eq [UInt64]$selectedLandingScope.order) {
                $selectedScopeIndices.Add($scopeOrdinal)
            }
        }
        if ($selectedScopeIndices.Count -ne 1) { throw 'C3.2.2-A selected scope does not map to exactly one serialized scope-table index.' }
        $selectedLandingScopeIndex = $selectedScopeIndices[0]
        $landingCatchSymbol = [string]$selectedLandingScope.handler_symbol
        if ([string]::IsNullOrWhiteSpace($landingCatchSymbol) -or -not $script:Functions.ContainsKey($landingCatchSymbol)) { throw 'C3.2.2-A selected catch scope does not resolve to a declared Sharnou function.' }
        $landingCatchFunction = $script:Functions[$landingCatchSymbol]
        if ($landingCatchFunction.Parameters.Count -ne 1 -or [string]$landingCatchFunction.Parameters[0].Type -cne 'Integer') { throw 'C3.2.2-A selected catch function must have exactly one integer parameter in this controlled fixture.' }

        $landingLabel = New-UniqueLabel -Prefix 'c322a_owner_local_landing'
        $normalEpilogueLabel = New-UniqueLabel -Prefix 'c322a_normal_epilogue'
        $branchAroundOffset = [int]$script:Code.Count
        Emit-Jump -Label $normalEpilogueLabel
        Mark-CodeLabel -Label $landingLabel
        $landingOffset = [int]$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0xCC)) # transfer sentinel; not reached by ordinary control flow
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20)) # fixed-frame body RSP is aligned; reserve Win64 shadow space
        Emit-Bytes -Bytes ([byte[]]@(0xB9)); Emit-I32 -Value ([Int32]0x322A0001)
        $landingCallOffset = [int]$script:Code.Count
        Emit-CallFunction -Name $landingCatchSymbol
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
        Emit-Jump -Label $normalEpilogueLabel
        Mark-CodeLabel -Label $normalEpilogueLabel
        $normalEpilogueOffset = [int]$script:Code.Count
        $landingEndOffset = $normalEpilogueOffset
        if (($landingEndOffset - $landingOffset) -ne 24 -or $landingCallOffset -ne ($landingOffset + 10)) { throw 'C3.2.2-A emitted landing block differs from its fixed 24-byte instruction template.' }

        $landingRelativeBegin = [UInt64]$landingOffset - [UInt64]$context.CodeStartOffset
        $landingRelativeEnd = [UInt64]$landingEndOffset - [UInt64]$context.CodeStartOffset
        foreach ($protectedScope in @($scopeOwnerRows[0].scopes)) {
            $protectedBegin = [UInt64]$protectedScope.protected_begin_offset
            $protectedEnd = [UInt64]$protectedScope.protected_end_offset
            if ($landingRelativeBegin -lt $protectedEnd -and $landingRelativeEnd -gt $protectedBegin) {
                throw ("C3.2.2-A landing overlaps protected {0} metadata; dispatch/cleanup re-entry is forbidden." -f [string]$protectedScope.kind)
            }
        }
        $script:NativeSehLandingContracts.Add([pscustomobject][ordered]@{
            owner_symbol=[string]$context.Name
            owner_function_id=[string]$context.FunctionId
            branch_around_offset=$branchAroundOffset
            landing_offset=$landingOffset
            landing_label=$landingLabel
            landing_end_offset=$landingEndOffset
            normal_epilogue_offset=$normalEpilogueOffset
            landing_call_offset=$landingCallOffset
            selected_scope_index=[int]$selectedLandingScopeIndex
            selected_catch_symbol=$landingCatchSymbol
            selected_catch_function_id=[string]$landingCatchFunction.Context.FunctionId
            catch_argument_value=[UInt32]0x322A0001
            call_stack_allocation_bytes=32
        })
        $context.NormalEpilogueStartOffset = $normalEpilogueOffset
    } else {
        $context.NormalEpilogueStartOffset = $script:Code.Count
    }
    $normalEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # runtime failure returns zero to the host
    $context.FailureEpilogueStartOffset = $script:Code.Count
    $failureEpilogue = Emit-Epilogue
    $context.FailureEpilogueEndOffset = $failureEpilogue.EndOffset
    $context.CodeEndOffset = $script:Code.Count
}

$script:ActiveContext = $null
if ($script:OutputKind -eq 'DynamicLibrary') {
    # DllMain returns TRUE without I/O, allocation, locking, OS imports, or mutable global state.
    $leafStart = $script:Code.Count
    Mark-CodeLabel -Label '__dllmain'
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00,0xC3))
    $script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__dllmain'; kind='dll_entry_leaf'; code_start_offset=$leafStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
}
# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerStart = $script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0,0xC3)) # return DWORD 0
$script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__sharnou_worker'; kind='leaf_callback'; code_start_offset=$workerStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
if ($script:NativeSehPersonalityEnabled) {
    foreach ($leafDefinition in $script:NativeSehLeafDefinitions) {
        $leafStart = $script:Code.Count
        Mark-CodeLabel -Label ([string]$leafDefinition.label)
        Emit-Bytes -Bytes ([byte[]]$leafDefinition.bytes)
        $leafEnd = $script:Code.Count
        if (($leafEnd - $leafStart) -ne [int]$leafDefinition.expected_size_bytes) {
            throw "NC.3B.4C.1 leaf '$($leafDefinition.symbol)' emitted an unexpected byte count."
        }
        $script:LeafCodeRanges.Add([pscustomobject]@{
            symbol=[string]$leafDefinition.symbol
            kind=[string]$leafDefinition.kind
            code_start_offset=$leafStart
            code_end_offset=$leafEnd
            required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber','win64_native_leaf')
        })
        $leafDefinition | Add-Member -NotePropertyName code_start_offset -NotePropertyValue ([int]$leafStart)
        $leafDefinition | Add-Member -NotePropertyName code_end_offset -NotePropertyValue ([int]$leafEnd)
    }
}
$codeBytes = $script:Code.ToArray()
if ($codeBytes.Length -le 0) { throw 'Generated .text section is empty.' }
$dynamicIatFixups = @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' })
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($script:NativeSehCatchTransferImportTestEnabled) {
        $fixupOffsets = @($dynamicIatFixups | ForEach-Object { [int]$_.TargetOffset } | Sort-Object)
        if ($script:NativeSehRtlUnwindExStagingTestEnabled) {
            if ($dynamicIatFixups.Count -ne 3 -or $fixupOffsets.Count -ne 3 -or $fixupOffsets[0] -ne 0xA0 -or $fixupOffsets[1] -ne 0xA8 -or $fixupOffsets[2] -ne 0xA8 -or
                $script:NativeSehRaiseCallSites.Count -ne 1 -or $script:NativeSehUnwindCallSites.Count -ne 1 -or $script:NativeSehB4UnwindCallSites.Count -ne 1) {
                throw 'B.4 requires one RaiseException fixup, the inherited C3.0 RtlUnwindEx probe, and exactly one quarantined helper RtlUnwindEx fixup at KERNEL32 IAT offsets 0xA0/0xA8.'
            }
        } elseif ($dynamicIatFixups.Count -ne 2 -or $fixupOffsets.Count -ne 2 -or $fixupOffsets[0] -ne 0xA0 -or $fixupOffsets[1] -ne 0xA8 -or
            $script:NativeSehRaiseCallSites.Count -ne 1 -or $script:NativeSehUnwindCallSites.Count -ne 1) {
            throw 'C3.0 DynamicLibrary must contain exactly the RaiseException and RtlUnwindEx IAT fixups at 0xA0/0xA8.'
        }
    } elseif ($script:NativeSehRaiseExceptionTestEnabled) {
        if ($dynamicIatFixups.Count -ne 1 -or [int]$dynamicIatFixups[0].TargetOffset -ne 0x80 -or $script:NativeSehRaiseCallSites.Count -ne 1) { throw 'C2B.1 DynamicLibrary must contain exactly one KERNEL32 RaiseException IAT fixup at the dedicated 0x80 slot.' }
    } elseif ($dynamicIatFixups.Count -gt 0) {
        throw 'DynamicLibrary output cannot contain OS-import call fixups in EXPORTED-1; console, file, window, thread, and graphics runtime calls are not allowed.'
    }
}
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataLength = if ($script:OutputKind -eq 'DynamicLibrary') { 0x200 } else { 0x800 }
$idataVirtualSpan = Align-Up -Value $idataLength -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$idataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$edataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$edataBytes = [byte[]]@(); $edataVirtualSpan = [UInt32]0; $exportDirectorySize = [UInt32]0
if ($script:OutputKind -eq 'DynamicLibrary') {
    $exportTargets=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($exported in $exportedFunctions) { $exportTargets.Add([string]$exported.Name,[string]$exported.Label) }
    foreach ($leafDefinition in $script:NativeSehLeafDefinitions) {
        if ($exportTargets.ContainsKey([string]$leafDefinition.symbol)) { throw "Duplicate DLL export symbol '$($leafDefinition.symbol)'." }
        $exportTargets.Add([string]$leafDefinition.symbol,[string]$leafDefinition.label)
    }
    $exportNames = [string[]]@($exportTargets.Keys)
    [Array]::Sort($exportNames, [StringComparer]::Ordinal)
    $exportCount = $exportNames.Length
    if ($exportCount -le 0 -or $exportCount -gt 4096) { throw "Unsupported DLL export count: $exportCount." }
    $functionsOffset = 40; $namesOffset = $functionsOffset + (4 * $exportCount)
    $ordinalsOffset = $namesOffset + (4 * $exportCount)
    $cursor = $ordinalsOffset + (2 * $exportCount)
    $moduleName = 'Sharnou.dll'; $moduleNameOffset = $cursor
    $cursor += [Text.Encoding]::ASCII.GetByteCount($moduleName) + 1
    $nameOffsets = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
    foreach ($exportName in $exportNames) { $nameOffsets.Add($exportName, $cursor); $cursor += [Text.Encoding]::ASCII.GetByteCount($exportName) + 1 }
    $edataBytes = [byte[]]::new($cursor)
    Set-U32 -Buffer $edataBytes -Offset 12 -Value ([UInt32]([long]$edataRva + [long]$moduleNameOffset))
    Set-U32 -Buffer $edataBytes -Offset 16 -Value 1
    Set-U32 -Buffer $edataBytes -Offset 20 -Value ([UInt32]$exportCount)
    Set-U32 -Buffer $edataBytes -Offset 24 -Value ([UInt32]$exportCount)
    Set-U32 -Buffer $edataBytes -Offset 28 -Value ([UInt32]([long]$edataRva + [long]$functionsOffset))
    Set-U32 -Buffer $edataBytes -Offset 32 -Value ([UInt32]([long]$edataRva + [long]$namesOffset))
    Set-U32 -Buffer $edataBytes -Offset 36 -Value ([UInt32]([long]$edataRva + [long]$ordinalsOffset))
    Set-AsciiZ -Buffer $edataBytes -Offset $moduleNameOffset -Value $moduleName
    for ($exportIndex = 0; $exportIndex -lt $exportCount; $exportIndex++) {
        $exportName = $exportNames[$exportIndex]
        $targetLabel=[string]$exportTargets[$exportName]
        if (-not $script:CodeLabels.ContainsKey($targetLabel)) { throw "Missing export target label '$exportName' -> '$targetLabel'." }
        $functionRva = [UInt32]([long]$textRva + [long]$script:CodeLabels[$targetLabel])
        Set-U32 -Buffer $edataBytes -Offset ($functionsOffset + (4 * $exportIndex)) -Value $functionRva
        Set-U32 -Buffer $edataBytes -Offset ($namesOffset + (4 * $exportIndex)) -Value ([UInt32]([long]$edataRva + [long]$nameOffsets[$exportName]))
        Set-U16 -Buffer $edataBytes -Offset ($ordinalsOffset + (2 * $exportIndex)) -Value ([UInt16]$exportIndex)
        Set-AsciiZ -Buffer $edataBytes -Offset $nameOffsets[$exportName] -Value $exportName
    }
    $edataVirtualSpan = [UInt32](Align-Up -Value $edataBytes.Length -Alignment 0x1000)
    $exportDirectorySize = [UInt32]$edataBytes.Length
}
$sizeOfImage = if ($script:OutputKind -eq 'DynamicLibrary') { [UInt32]([long]$edataRva + [long]$edataVirtualSpan) } else { [UInt32]([long]$relocRva + [long]$relocVirtualSpan) }
if ([UInt64]$sizeOfImage -gt [UInt32]::MaxValue) { throw 'Linked image exceeds the PE32+ 32-bit RVA address space.' }

# Patch RIP-relative data references, IAT calls, conditional branches, and internal rel32 calls.
$contextById = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
foreach ($context in $script:FunctionContexts) { $contextById.Add([string]$context.FunctionId, $context) }
$orderedContexts = @($script:FunctionContexts | Sort-Object CodeStartOffset)
for ($rangeIndex = 0; $rangeIndex -lt $orderedContexts.Count; $rangeIndex++) {
    $context = $orderedContexts[$rangeIndex]
    if ($context.CodeStartOffset -lt 0 -or $context.CodeEndOffset -le $context.CodeStartOffset -or $context.CodeEndOffset -gt $script:Code.Count) {
        throw "Invalid or empty emitted function range for $($context.FunctionId)."
    }
    if ($rangeIndex -gt 0 -and $orderedContexts[$rangeIndex - 1].CodeEndOffset -gt $context.CodeStartOffset) {
        throw "Overlapping emitted function ranges: $($orderedContexts[$rangeIndex - 1].FunctionId) and $($context.FunctionId)."
    }
    if ($context.PrologueEndOffset -le $context.CodeStartOffset -or ($context.PrologueEndOffset - $context.CodeStartOffset) -gt 255) {
        throw "Invalid or oversized prologue boundary for $($context.FunctionId)."
    }
    if ($context.FailureLabelOffset -lt $context.PrologueEndOffset -or $context.FailureEpilogueEndOffset -ne $context.CodeEndOffset) {
        throw "Missing or misplaced function-owned failure block for $($context.FunctionId)."
    }
}
foreach ($fixup in $script:CodeFixups) {
    if ($fixup.Kind -eq 'Data') { $targetRva = [long]$dataRva + [long]$fixup.Target.Offset }
    elseif ($fixup.Kind -eq 'Iat') { $targetRva = [long]$idataRva + [long]$fixup.TargetOffset }
    elseif ($fixup.Kind -eq 'Code' -or $fixup.Kind -eq 'Call' -or $fixup.Kind -eq 'CodeAddress') {
        if (-not $script:CodeLabels.ContainsKey([string]$fixup.Target)) { throw "Unresolved internal linker symbol: $($fixup.Target)" }
        $targetOffset = [int]$script:CodeLabels[[string]$fixup.Target]
        $targetRva = [long]$textRva + [long]$targetOffset
        if ($fixup.Kind -eq 'Code' -or $fixup.Kind -eq 'Call') {
            if (-not $contextById.ContainsKey([string]$fixup.OwnerFunctionId)) { throw "Unowned branch/call fixup at .text+$($fixup.SourceOffset)." }
            $owner = $contextById[[string]$fixup.OwnerFunctionId]
            if ($fixup.SourceOffset -lt $owner.CodeStartOffset -or $fixup.SourceOffset -ge $owner.CodeEndOffset) {
                throw "Branch/call source is outside its owning function range: $($fixup.OwnerFunctionId)."
            }
            if ($fixup.Kind -eq 'Code') {
                if (-not $script:CodeLabelOwners.ContainsKey([string]$fixup.Target) -or $script:CodeLabelOwners[[string]$fixup.Target] -cne [string]$owner.FunctionId) {
                    throw "Cross-function or unowned branch target '$($fixup.Target)' from $($owner.FunctionId)."
                }
                if ($targetOffset -lt $owner.CodeStartOffset -or $targetOffset -ge $owner.CodeEndOffset) {
                    throw "Branch target '$($fixup.Target)' is outside owner range $($owner.FunctionId)."
                }
            } else {
                if (-not $contextById.ContainsKey([string]$fixup.TargetFunctionId)) { throw "Call target '$($fixup.Target)' is not a registered function." }
                $targetContext = $contextById[[string]$fixup.TargetFunctionId]
                if ($targetOffset -ne $targetContext.CodeStartOffset -or $script:CodeLabelOwners[[string]$fixup.Target] -cne [string]$targetContext.FunctionId) {
                    throw "Call target '$($fixup.Target)' does not identify its function entry."
                }
            }
            $script:OwnershipBranchEdges.Add([pscustomobject]@{
                source_offset = [int]$fixup.SourceOffset
                target_offset = [int]$targetOffset
                source_function_id = [string]$fixup.OwnerFunctionId
                target_function_id = if ($fixup.Kind -eq 'Call') { [string]$fixup.TargetFunctionId } else { [string]$fixup.OwnerFunctionId }
                target_label = [string]$fixup.Target
                edge_kind = [string]$fixup.EdgeKind
            })
        }
    } else { throw "Unknown code fixup kind: $($fixup.Kind)" }
    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4; $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
$imageEntryRva = [UInt32]0x1000
if ($script:OutputKind -eq 'DynamicLibrary') { $imageEntryRva = [UInt32]([long]0x1000 + [long]$script:CodeLabels['__dllmain']) }
# Relocated pointer used by the linker's relocation/verification self-check: ImageBase + the actual image entrypoint.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([long]0x140000000 + [long]$imageEntryRva))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new($idataLength)
# DLL images have no OS imports in EXPORTED-1. The historical EXE import map is unchanged.
$descriptorBase = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0x700 }
$importDirectorySize = if ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehCatchTransferImportTestEnabled) { 0x28 } elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehRaiseExceptionTestEnabled) { 0x28 } elseif ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0xB4 }
if ($importDirectorySize -gt 0 -and ($descriptorBase + $importDirectorySize) -gt $idata.Length) { throw 'Import descriptor table exceeds .idata storage.' }
$importSets = @()
if ($script:OutputKind -eq 'Executable') {
$importSets = @(
    [pscustomobject]@{ Descriptor = 0x00; Lookup = 0x500; Iat = 0x70; Dll = 'KERNEL32.dll'; Names = @('GetStdHandle', 'WriteFile', 'ExitProcess') },
    [pscustomobject]@{ Descriptor = 0x14; Lookup = 0x520; Iat = 0x90; Dll = 'USER32.dll'; Names = @('wsprintfA') },
    [pscustomobject]@{ Descriptor = 0x28; Lookup = 0x530; Iat = 0xA0; Dll = 'KERNEL32.dll'; Names = @('CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex') },
    [pscustomobject]@{ Descriptor = 0x3C; Lookup = 0x580; Iat = 0xF0; Dll = 'USER32.dll'; Names = @('CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow') },
    [pscustomobject]@{ Descriptor = 0x50; Lookup = 0x5C0; Iat = 0x130; Dll = 'D3D11.dll'; Names = @('D3D11CreateDeviceAndSwapChain') },
    [pscustomobject]@{ Descriptor = 0x64; Lookup = 0x5D0; Iat = 0x140; Dll = 'DXGI.dll'; Names = @('CreateDXGIFactory') },
    [pscustomobject]@{ Descriptor = 0x78; Lookup = 0x5E0; Iat = 0x150; Dll = 'KERNEL32.dll'; Names = @('QueryPerformanceCounter', 'QueryPerformanceFrequency') },
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') }
 )
$apiNameRvas = @{}
$nameCursor = 0x280
foreach ($set in $importSets) {
    foreach ($apiName in $set.Names) {
        if (-not $apiNameRvas.ContainsKey($apiName)) {
            $apiNameRvas[$apiName] = [UInt32]([long]$idataRva + [long]$nameCursor)
            Set-U16 -Buffer $idata -Offset $nameCursor -Value 0
            Set-AsciiZ -Buffer $idata -Offset ($nameCursor + 2) -Value $apiName
            $nameCursor += 2 + [System.Text.Encoding]::ASCII.GetByteCount($apiName) + 1
            if (($nameCursor % 2) -ne 0) { $nameCursor++ }
        }
    }
}
Set-AsciiZ -Buffer $idata -Offset 0x250 -Value 'KERNEL32.dll'
Set-AsciiZ -Buffer $idata -Offset 0x25D -Value 'USER32.dll'
Set-AsciiZ -Buffer $idata -Offset 0x268 -Value 'D3D11.dll'
Set-AsciiZ -Buffer $idata -Offset 0x272 -Value 'DXGI.dll'
foreach ($set in $importSets) {
    switch ($set.Dll) {
        'KERNEL32.dll' { $nameOffset = 0x250 }
        'USER32.dll' { $nameOffset = 0x25D }
        'D3D11.dll' { $nameOffset = 0x268 }
        'DXGI.dll' { $nameOffset = 0x272 }
        default { throw "Internal linker error: unsupported import DLL '$($set.Dll)'" }
    }
        $descriptorOffset = [int]($descriptorBase + $set.Descriptor)
    Set-U32 -Buffer $idata -Offset $descriptorOffset -Value ([UInt32]([long]$idataRva + [long]$set.Lookup))
    Set-U32 -Buffer $idata -Offset ($descriptorOffset + 4) -Value 0
    Set-U32 -Buffer $idata -Offset ($descriptorOffset + 8) -Value 0
    Set-U32 -Buffer $idata -Offset ($descriptorOffset + 12) -Value ([UInt32]([long]$idataRva + [long]$nameOffset))
    Set-U32 -Buffer $idata -Offset ($descriptorOffset + 16) -Value ([UInt32]([long]$idataRva + [long]$set.Iat))
    for ($apiIndex = 0; $apiIndex -lt $set.Names.Count; $apiIndex++) {
        $hintRva = [UInt64]$apiNameRvas[$set.Names[$apiIndex]]
        Set-U64 -Buffer $idata -Offset ($set.Lookup + ($apiIndex * 8)) -Value ([UInt64]$hintRva)
        Set-U64 -Buffer $idata -Offset ($set.Iat + ($apiIndex * 8)) -Value ([UInt64]$hintRva)
    }
}
}
if ($script:NativeSehCatchTransferImportTestEnabled) {
    # C3.0 opt-in DLL profile: one KERNEL32 descriptor, two named thunks,
    # two IAT slots, one null descriptor and no other nonzero .idata bytes.
    $dllNameOffset = 0x40
    $raiseHintNameOffset = 0x60
    $unwindHintNameOffset = 0x78
    $iatOffset = 0xA0
    $lookupOffset = 0xC0
    Set-AsciiZ -Buffer $idata -Offset $dllNameOffset -Value 'KERNEL32.dll'
    Set-U16 -Buffer $idata -Offset $raiseHintNameOffset -Value ([UInt16]0)
    Set-AsciiZ -Buffer $idata -Offset ($raiseHintNameOffset + 2) -Value 'RaiseException'
    Set-U16 -Buffer $idata -Offset $unwindHintNameOffset -Value ([UInt16]0)
    Set-AsciiZ -Buffer $idata -Offset ($unwindHintNameOffset + 2) -Value 'RtlUnwindEx'
    $raiseHintNameRva = [UInt32]([long]$idataRva + [long]$raiseHintNameOffset)
    $unwindHintNameRva = [UInt32]([long]$idataRva + [long]$unwindHintNameOffset)
    Set-U64 -Buffer $idata -Offset $lookupOffset -Value ([UInt64]$raiseHintNameRva)
    Set-U64 -Buffer $idata -Offset ($lookupOffset + 8) -Value ([UInt64]$unwindHintNameRva)
    Set-U64 -Buffer $idata -Offset $iatOffset -Value ([UInt64]$raiseHintNameRva)
    Set-U64 -Buffer $idata -Offset ($iatOffset + 8) -Value ([UInt64]$unwindHintNameRva)
    Set-U32 -Buffer $idata -Offset 0 -Value ([UInt32]([long]$idataRva + [long]$lookupOffset))
    Set-U32 -Buffer $idata -Offset 12 -Value ([UInt32]([long]$idataRva + [long]$dllNameOffset))
    Set-U32 -Buffer $idata -Offset 16 -Value ([UInt32]([long]$idataRva + [long]$iatOffset))
}
elseif ($script:NativeSehRaiseExceptionTestEnabled) {
    # C2B.1 baseline remains byte-for-byte unchanged: one RaiseException import.
    $dllNameOffset = 0x40; $hintNameOffset = 0x60; $iatOffset = 0x80; $lookupOffset = 0xA0
    Set-AsciiZ -Buffer $idata -Offset $dllNameOffset -Value 'KERNEL32.dll'
    Set-U16 -Buffer $idata -Offset $hintNameOffset -Value ([UInt16]0)
    Set-AsciiZ -Buffer $idata -Offset ($hintNameOffset + 2) -Value 'RaiseException'
    $hintNameRva = [UInt32]([long]$idataRva + [long]$hintNameOffset)
    Set-U64 -Buffer $idata -Offset $lookupOffset -Value ([UInt64]$hintNameRva)
    Set-U64 -Buffer $idata -Offset $iatOffset -Value ([UInt64]$hintNameRva)
    Set-U32 -Buffer $idata -Offset 0 -Value ([UInt32]([long]$idataRva + [long]$lookupOffset))
    Set-U32 -Buffer $idata -Offset 12 -Value ([UInt32]([long]$idataRva + [long]$dllNameOffset))
    Set-U32 -Buffer $idata -Offset 16 -Value ([UInt32]([long]$idataRva + [long]$iatOffset))
}
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
$headersSize = 0x400
$textRawPointer = $headersSize; $dataRawPointer = $textRawPointer + $textRawSize; $idataRawPointer = $dataRawPointer + $dataRawSize; $relocRawPointer = $idataRawPointer + $idata.Length
$relocRawSize = Align-Up -Value $reloc.Length -Alignment 0x200
$edataRawSize = if ($script:OutputKind -eq 'DynamicLibrary') { Align-Up -Value $edataBytes.Length -Alignment 0x200 } else { 0 }
$edataRawPointer = $relocRawPointer + $relocRawSize
$totalSize = $edataRawPointer + $edataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes; Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes; Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata; Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
if ($script:OutputKind -eq 'DynamicLibrary') { Set-Bytes -Buffer $image -Offset $edataRawPointer -Bytes $edataBytes }

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
$sectionCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } else { 4 }
$fileCharacteristics = if ($script:OutputKind -eq 'DynamicLibrary') { 0x2022 } else { 0x0022 }
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value ([UInt16]$sectionCount); Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value ([UInt16]$fileCharacteristics)
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
$initializedDataRaw = $dataRawSize + $idata.Length + $relocRawSize + $edataRawSize
$entryPointRva = $imageEntryRva
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value $initializedDataRaw; Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $entryPointRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x100000); Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000); Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000); Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
if ($script:OutputKind -eq 'Executable' -or $script:NativeSehRaiseExceptionTestEnabled) {
    Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
    if ($script:OutputKind -eq 'Executable') {
        Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x108
    } elseif ($script:NativeSehCatchTransferImportTestEnabled) {
        Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0xA0)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x18
    } else {
        Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x80)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x10
    }
}
Set-U32 -Buffer $image -Offset ($opt + 152) -Value $relocRva; Set-U32 -Buffer $image -Offset ($opt + 156) -Value 12
if ($script:OutputKind -eq 'DynamicLibrary') {
    Set-U32 -Buffer $image -Offset ($opt + 112) -Value $edataRva
    Set-U32 -Buffer $image -Offset ($opt + 116) -Value $exportDirectorySize
}
$sectionText = 0x188
Set-Ascii -Buffer $image -Offset $sectionText -Value '.text'; Set-U32 -Buffer $image -Offset ($sectionText + 8) -Value $codeBytes.Length; Set-U32 -Buffer $image -Offset ($sectionText + 12) -Value $textRva; Set-U32 -Buffer $image -Offset ($sectionText + 16) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($sectionText + 20) -Value $textRawPointer; Set-U32 -Buffer $image -Offset ($sectionText + 36) -Value 0x60000020
$sectionData = 0x1B0
Set-Ascii -Buffer $image -Offset $sectionData -Value '.rdata'; Set-U32 -Buffer $image -Offset ($sectionData + 8) -Value $dataBytes.Length; Set-U32 -Buffer $image -Offset ($sectionData + 12) -Value $dataRva; Set-U32 -Buffer $image -Offset ($sectionData + 16) -Value $dataRawSize; Set-U32 -Buffer $image -Offset ($sectionData + 20) -Value $dataRawPointer; Set-U32 -Buffer $image -Offset ($sectionData + 36) -Value 0x40000040
$sectionImport = 0x1D8
$idataFlags = if ($script:OutputKind -eq 'DynamicLibrary' -and -not $script:NativeSehRaiseExceptionTestEnabled) { [UInt32]0x40000040 } else { [UInt32]3221225536 }
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value $idataFlags
$sectionReloc = 0x200
Set-Ascii -Buffer $image -Offset $sectionReloc -Value '.reloc'; Set-U32 -Buffer $image -Offset ($sectionReloc + 8) -Value 12; Set-U32 -Buffer $image -Offset ($sectionReloc + 12) -Value $relocRva; Set-U32 -Buffer $image -Offset ($sectionReloc + 16) -Value $reloc.Length; Set-U32 -Buffer $image -Offset ($sectionReloc + 20) -Value $relocRawPointer; Set-U32 -Buffer $image -Offset ($sectionReloc + 36) -Value 0x42000040
if ($script:OutputKind -eq 'DynamicLibrary') {
    $sectionExport = 0x228
    Set-Ascii -Buffer $image -Offset $sectionExport -Value '.edata'; Set-U32 -Buffer $image -Offset ($sectionExport + 8) -Value $edataBytes.Length; Set-U32 -Buffer $image -Offset ($sectionExport + 12) -Value $edataRva; Set-U32 -Buffer $image -Offset ($sectionExport + 16) -Value $edataRawSize; Set-U32 -Buffer $image -Offset ($sectionExport + 20) -Value $edataRawPointer; Set-U32 -Buffer $image -Offset ($sectionExport + 36) -Value 0x40000040
}
Test-ImageBasic -Image $image

$outputDirectory = [System.IO.Path]::GetDirectoryName($outputFullPath)
[System.IO.Directory]::CreateDirectory($outputDirectory) | Out-Null
$verifierPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouPEVerify.ps1'))
try {
    [System.IO.File]::WriteAllBytes($outputFullPath, $image)
    if (-not (Test-Path -LiteralPath $verifierPath -PathType Leaf)) { throw "PE verifier is missing: $verifierPath" }
    if ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehCatchTransferImportTestEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -AllowNativeSehCatchTransferImportTest }
    elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehRaiseExceptionTestEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -AllowNativeSehRaiseExceptionTestImport }
    elseif ($script:OutputKind -eq 'DynamicLibrary') { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary }
    else { & $verifierPath -Path $outputFullPath -ImageKind Executable }
} catch {
    if (Test-Path -LiteralPath $outputFullPath) { Remove-Item -LiteralPath $outputFullPath -Force -ErrorAction SilentlyContinue }
    throw ("Linked image failed post-write validation: {0}" -f $_.Exception.Message)
}
$ownershipLedgerPath = $outputFullPath + '.nc3b3a.json'
$textSha = [Security.Cryptography.SHA256]::Create()
try { $textDigest = ([BitConverter]::ToString($textSha.ComputeHash($codeBytes))).Replace('-', '').ToLowerInvariant() }
finally { $textSha.Dispose() }
$ownershipRecords = [System.Collections.Generic.List[object]]::new()
foreach ($context in ($script:FunctionContexts | Sort-Object CodeStartOffset)) {
    # Branch/call fixups are resolved before this ledger is written. Recompute every
    # instruction-operation digest from the final patched .text bytes, not the
    # provisional zero-displacement bytes captured while emitting a stack probe.
    foreach ($operation in $context.PrologueOperations) {
        $operationStart = [int]$context.CodeStartOffset + [int]$operation.instruction_start
        $operationLength = [int]$operation.instruction_end - [int]$operation.instruction_start
        if ($operationLength -le 0 -or ($operationStart + $operationLength) -gt $script:Code.Count) {
            throw "Prologue operation escapes final code image: $($operation.operation_id)."
        }
        $operationBytes = $script:Code.GetRange($operationStart, $operationLength).ToArray()
        $operationSha = [Security.Cryptography.SHA256]::Create()
        try { $operation.instruction_sha256 = ([BitConverter]::ToString($operationSha.ComputeHash($operationBytes))).Replace('-', '').ToLowerInvariant() }
        finally { $operationSha.Dispose() }
    }
    $prologueBytes = $script:Code.GetRange($context.CodeStartOffset, $context.PrologueEndOffset - $context.CodeStartOffset).ToArray()
    $rangeBytes = $script:Code.GetRange($context.CodeStartOffset, $context.CodeEndOffset - $context.CodeStartOffset).ToArray()
    $prologueHash = [Security.Cryptography.SHA256]::Create()
    $rangeHash = [Security.Cryptography.SHA256]::Create()
    try {
        $prologueDigest = ([BitConverter]::ToString($prologueHash.ComputeHash($prologueBytes))).Replace('-', '').ToLowerInvariant()
        $rangeDigest = ([BitConverter]::ToString($rangeHash.ComputeHash($rangeBytes))).Replace('-', '').ToLowerInvariant()
    } finally { $prologueHash.Dispose(); $rangeHash.Dispose() }
    $kind = if ($context.FunctionId -eq 'entry:__entry') { 'executable_entry' } elseif ($null -ne ($script:Functions.Values | Where-Object { $_.Context -eq $context -and $_.Exported } | Select-Object -First 1)) { 'exported_function' } else { 'internal_function' }
    $ownedEdges = @($script:OwnershipBranchEdges | Where-Object { $_.source_function_id -ceq [string]$context.FunctionId })
    $ownershipRecords.Add([pscustomobject][ordered]@{
        function_id = [string]$context.FunctionId
        symbol = [string]$context.Name
        kind = $kind
        code_start_offset = [int]$context.CodeStartOffset
        prologue_end_offset = [int]$context.PrologueEndOffset
        normal_epilogue_start_offset = [int]$context.NormalEpilogueStartOffset
        normal_epilogue_end_offset = [int]$context.NormalEpilogueEndOffset
        failure_label = [string]$context.RuntimeFailureLabel
        failure_label_offset = [int]$context.FailureLabelOffset
        failure_epilogue_start_offset = [int]$context.FailureEpilogueStartOffset
        failure_epilogue_end_offset = [int]$context.FailureEpilogueEndOffset
        code_end_offset = [int]$context.CodeEndOffset
        frame_register = 5
        frame_offset = 15
        frame_pointer_offset_bytes = 240
        extra_nonvolatile_push_order = @($context.SavedNonvolatileRegisters)
        pushed_nonvolatile_bytes = [int](8 * (1 + $context.SavedNonvolatileRegisters.Count))
        required_local_bytes = [int]$context.RequiredLocalBytes
        sub_allocation_bytes = [int]$context.SubAllocationBytes
        total_stack_delta_bytes = [int]$context.TotalStackDeltaBytes
        prologue_sha256 = $prologueDigest
        prologue_operations = @($context.PrologueOperations.ToArray())
        branch_edges = $ownedEdges
        entry_initialization_start_offset = if ($context.FunctionId -ceq 'entry:__entry') { [int]$context.EntryInitializationStartOffset } else { $null }
        entry_initialization_end_offset = if ($context.FunctionId -ceq 'entry:__entry') { [int]$context.EntryInitializationEndOffset } else { $null }
        range_sha256 = $rangeDigest
    })
}
$sourceCommit = [string]$env:SHARNOU_EXACT_HEAD_SHA
if ($sourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommit = [string]$env:GITHUB_SHA }
if ($sourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommit = ('0' * 40) }
$ledger = [pscustomobject][ordered]@{
    schema_version = 1
    image_kind = [string]$script:OutputKind
    source_commit = $sourceCommit.ToLowerInvariant()
    text_sha256 = $textDigest
    text_size_bytes = [int]$codeBytes.Length
    functions = @($ownershipRecords.ToArray())
    leaf_ranges = @($script:LeafCodeRanges.ToArray())
    branch_edges = @($script:OwnershipBranchEdges.ToArray())
    ranges_sorted_nonoverlapping = $true
    all_error_edges_function_local = $true
    all_prologues_legal = $true
    all_epilogues_legal = $true
}
$ledgerJson = $ledger | ConvertTo-Json -Depth 16
[System.IO.File]::WriteAllText($ownershipLedgerPath, $ledgerJson, [System.Text.UTF8Encoding]::new($false))

$nativeSehManifestPath=$outputFullPath+'.native-seh-personality.json'
if ($script:NativeSehPersonalityEnabled) {
    $nativeLeafRecords=[Collections.Generic.List[object]]::new()
    foreach ($leafDefinition in $script:NativeSehLeafDefinitions) {
        $leafBytes=[byte[]]$leafDefinition.bytes
        $leafSha=[Security.Cryptography.SHA256]::Create()
        try { $leafDigest=([BitConverter]::ToString($leafSha.ComputeHash($leafBytes))).Replace('-','').ToLowerInvariant() }
        finally { $leafSha.Dispose() }
        $nativeLeafRecords.Add([pscustomobject][ordered]@{
            symbol=[string]$leafDefinition.symbol
            kind=[string]$leafDefinition.kind
            label=[string]$leafDefinition.label
            code_start_offset=[int]$leafDefinition.code_start_offset
            code_end_offset=[int]$leafDefinition.code_end_offset
            rva=[UInt32]([UInt64]0x1000+[UInt64]$leafDefinition.code_start_offset)
            size_bytes=$leafBytes.Length
            bytes_hex=([BitConverter]::ToString($leafBytes)).Replace('-','').ToLowerInvariant()
            sha256=$leafDigest
            argument_registers=@($leafDefinition.argument_registers)
            return_contract=[string]$leafDefinition.return_contract
        })
    }
    $nativeSehManifest=[pscustomobject][ordered]@{
        schema_version=1
        profile_id='SHARNOU-WIN64-SEH-PERSONALITY-LEAF-V1'
        source_commit=$sourceCommit.ToLowerInvariant()
        image_kind='DynamicLibrary'
        machine='AMD64'
        pointer_width_bits=64
        calling_convention='Windows-x64'
        exports=$nativeLeafRecords.ToArray()
        ordinary_language_export_count=$exportedFunctions.Count
        text_rva=[UInt32]0x1000
        text_size_bytes=[int]$codeBytes.Length
        text_sha256=$textDigest
        direct_callback_test_profile='ENABLED_BY_TEST_ONLY'
        catch_scope_selection_test_enabled=$script:NativeSehCatchScopeSelectionTestEnabled
        dispatcher_invocation_enabled=$false
        native_dispatch_enabled=$false
        filters_enabled=$false
        catch_transfer_enabled=$false
        cleanup_execution_enabled=$false
        cpuid_executed=$false
        xgetbv_executed=$false
    }
    [IO.File]::WriteAllText($nativeSehManifestPath,($nativeSehManifest|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
} elseif (Test-Path -LiteralPath $nativeSehManifestPath) {
    Remove-Item -LiteralPath $nativeSehManifestPath -Force
}

# NC.3B.3B creates relocation-independent UNWIND_INFO sidecars only. It does not
# modify the linked PE image or emit .pdata/.xdata/Exception Directory entries.
$ownershipVerifierPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\NC3B3AOwnershipVerify.ps1'))
$unwindEncoderPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3BUnwindEncoder.ps1'))
$unwindBinaryPath = $outputFullPath + '.unwindinfo.bin'
$unwindManifestPath = $outputFullPath + '.unwindinfo.json'
try {
    if (-not (Test-Path -LiteralPath $ownershipVerifierPath -PathType Leaf)) { throw "NC.3B.3A ownership verifier is missing: $ownershipVerifierPath" }
    if (-not (Test-Path -LiteralPath $unwindEncoderPath -PathType Leaf)) { throw "UNWIND_INFO encoder is missing: $unwindEncoderPath" }
    & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit
    & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath -NativePersonalityManifestPath $nativeSehManifestPath
    if (-not (Test-Path -LiteralPath $unwindBinaryPath -PathType Leaf) -or -not (Test-Path -LiteralPath $unwindManifestPath -PathType Leaf)) {
        throw 'UNWIND_INFO encoder did not produce both required sidecars.'
    }

    # NC.3B.3C assigns final image RVAs and integrates the validated records into
    # .pdata/.xdata only after NC.3B.3B has emitted relocation-independent sidecars.
    $peExceptionIntegratorPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3CPeExceptionIntegrate.ps1'))
    $unwindLinkMapPath = $outputFullPath + '.unwind-linkmap.json'
    if (-not (Test-Path -LiteralPath $peExceptionIntegratorPath -PathType Leaf)) { throw "NC.3B.3C PE exception integrator is missing: $peExceptionIntegratorPath" }
    if ($script:NativeSehCatchTransferImportTestEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -NativePersonalityManifestPath $nativeSehManifestPath -AllowNativeSehCatchTransferImportTest
    } elseif ($script:NativeSehRaiseExceptionTestEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -NativePersonalityManifestPath $nativeSehManifestPath -AllowNativeSehRaiseExceptionTestImport
    } else {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -NativePersonalityManifestPath $nativeSehManifestPath
    }
    if (-not (Test-Path -LiteralPath $unwindLinkMapPath -PathType Leaf)) { throw 'NC.3B.3C integration did not produce its required function link map.' }
} catch {
    foreach ($failedOutput in @($outputFullPath, $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath, ($outputFullPath + '.native-seh-landing-contract.json'))) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("Linked image rejected because NC.3B.3B metadata encoding failed: {0}" -f $_.Exception.Message)
}
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
if ($script:NativeSehRaiseExceptionTestEnabled) {
    if ($script:NativeSehRaiseCallSites.Count -ne 1) { throw 'C2B.1 finalization requires exactly one source-bound callsite record.' }
    $callRecord = $script:NativeSehRaiseCallSites[0]
    $ledgerFinal = Get-Content -LiteralPath $ownershipLedgerPath -Raw | ConvertFrom-Json
    $ownerFinal = @($ledgerFinal.functions | Where-Object { $_.function_id -ceq $callRecord.owner_function_id -and $_.symbol -ceq $callRecord.owner_symbol })
    if ($ownerFinal.Count -ne 1 -or [int]$callRecord.code_offset -lt [int]$ownerFinal[0].code_start_offset -or ([int]$callRecord.code_offset + 6) -gt [int]$ownerFinal[0].code_end_offset) { throw 'C2B.1 callsite is not wholly contained in its EHANDLER owner function range.' }
    $finalBytes = [IO.File]::ReadAllBytes($outputFullPath)
    $callFileOffset = 0x400 + [int]$callRecord.code_offset
    if ($callFileOffset -lt 0 -or ($callFileOffset + 6) -gt $finalBytes.Length -or $finalBytes[$callFileOffset] -ne 0xFF -or $finalBytes[$callFileOffset + 1] -ne 0x15) { throw 'C2B.1 final PE callsite is not the required six-byte FF 15 disp32 indirect IAT call.' }
    $disp = [BitConverter]::ToInt32($finalBytes,$callFileOffset + 2)
    $callRva = [UInt64](0x1000 + [int]$callRecord.code_offset)
    $targetRva = [UInt64]([long]$callRva + 6 + [long]$disp)
    $expectedRaiseIatOffset = if ($script:NativeSehCatchTransferImportTestEnabled) { 0xA0 } else { 0x80 }
    if ($targetRva -ne ([UInt64]([long]$idataRva + $expectedRaiseIatOffset))) { throw 'C2B.1 final PE callsite does not resolve to the exact RaiseException IAT slot for this opt-in profile.' }
    $linkFinal = Get-Content -LiteralPath ($outputFullPath + '.unwind-linkmap.json') -Raw | ConvertFrom-Json
    $linkedOwner = @($linkFinal.functions | Where-Object { $_.function_id -ceq $callRecord.owner_function_id })
    if ($linkedOwner.Count -ne 1 -or [string]$linkedOwner[0].handler_symbol -cne $script:NativeSehHandlerSymbol -or [UInt32]$linkedOwner[0].handler_rva -eq 0) { throw 'C2B.1 linked owner lost its C2A EHANDLER personality mapping.' }
    $raiseIatDirectorySize = if ($script:NativeSehCatchTransferImportTestEnabled) { [UInt32]0x18 } else { [UInt32]0x10 }
    $callsiteReport = [pscustomobject][ordered]@{
        schema_version = 1
        milestone = 'NC.3B.4C.2B.1'
        source_commit = $sourceCommit.ToLowerInvariant()
        workflow_commit = $sourceCommit.ToLowerInvariant()
        final_pe_sha256 = $sha256.ToLowerInvariant()
        machine = 'AMD64'
        image_kind = 'DynamicLibrary'
        owner_symbol = [string]$callRecord.owner_symbol
        owner_function_id = [string]$callRecord.owner_function_id
        owner_code_start_offset = [int]$ownerFinal[0].code_start_offset
        owner_code_end_offset = [int]$ownerFinal[0].code_end_offset
        callsite_code_offset = [int]$callRecord.code_offset
        callsite_rva = [UInt32]$callRva
        callsite_bytes_hex = ([BitConverter]::ToString([byte[]]$finalBytes[$callFileOffset..($callFileOffset+5)])).Replace('-','').ToLowerInvariant()
        call_instruction = 'FF 15 disp32 ; call qword ptr [rip+disp32]'
        iat_rva = [UInt32]$targetRva
        import_directory_rva = [UInt32]$idataRva
        import_directory_size = [UInt32]0x28
        iat_directory_size = $raiseIatDirectorySize
        imported_dll = 'KERNEL32.dll'
        imported_symbol = 'RaiseException'
        calling_convention = 'Windows-x64'
        callsite_stack_alignment_bytes = 16
        caller_shadow_space_bytes = 32
        exception_code = [UInt32]$callRecord.exception_code
        exception_flags = [UInt32]$callRecord.exception_flags
        exception_parameter_count = [int]$callRecord.argument_count
        abi_tag_hex = [string]$callRecord.abi_tag_hex
        child_local_envelope = $true
        envelope_frame_offset = [int]$callRecord.envelope_frame_offset
        envelope_size_bytes = [int]$callRecord.envelope_size_bytes
        envelope_magic = 'SENV'
        envelope_version = 1
        envelope_header_size_bytes = 24
        envelope_generation_cookie_hex = [string]$callRecord.generation_cookie_hex
        argument_vector_frame_offset = [int]$callRecord.arguments_frame_offset
        argument_vector_bytes = 24
        handler_symbol = [string]$linkedOwner[0].handler_symbol
        handler_rva = [UInt32]$linkedOwner[0].handler_rva
        handler_entry_observed = $false
        dispatcher_invocation_enabled = $false
        native_dispatch_enabled = $false
        catch_transfer_enabled = $false
        cleanup_execution_enabled = $false
        cpuid_executed = $false
        xgetbv_executed = $false
    }
    [IO.File]::WriteAllText($outputFullPath + '.native-seh-raiseexception-callsite.json',($callsiteReport|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
    if ($script:NativeSehCatchTransferImportTestEnabled) {
        if ($script:NativeSehUnwindCallSites.Count -ne 1) { throw 'C3.0 finalization requires exactly one source-bound RtlUnwindEx callsite record.' }
        $unwindCallRecord = $script:NativeSehUnwindCallSites[0]
        if ([string]$unwindCallRecord.owner_function_id -cne [string]$callRecord.owner_function_id -or [string]$unwindCallRecord.owner_symbol -cne [string]$callRecord.owner_symbol) {
            throw 'C3.0 RaiseException and RtlUnwindEx import callsites must share the same mapped EHANDLER owner.'
        }
        $unwindCallOffset = [int]$unwindCallRecord.code_offset
        if ($unwindCallOffset -lt [int]$ownerFinal[0].code_start_offset -or ($unwindCallOffset + 6) -gt [int]$ownerFinal[0].code_end_offset) {
            throw 'C3.0 RtlUnwindEx import callsite is not wholly contained in the mapped EHANDLER owner range.'
        }
        $unwindCallFileOffset = 0x400 + $unwindCallOffset
        if ($unwindCallFileOffset -lt 0 -or ($unwindCallFileOffset + 6) -gt $finalBytes.Length -or
            $finalBytes[$unwindCallFileOffset] -ne 0xFF -or $finalBytes[$unwindCallFileOffset + 1] -ne 0x15) {
            throw 'C3.0 final PE RtlUnwindEx callsite is not the required six-byte FF 15 disp32 indirect IAT call.'
        }
        $unwindDisp = [BitConverter]::ToInt32($finalBytes,$unwindCallFileOffset + 2)
        $unwindCallRva = [UInt64](0x1000 + $unwindCallOffset)
        $unwindTargetRva = [UInt64]([long]$unwindCallRva + 6 + [long]$unwindDisp)
        if ($unwindTargetRva -ne ([UInt64]([long]$idataRva + 0xA8))) {
            throw 'C3.0 RtlUnwindEx final PE callsite does not resolve to the second Kernel32 IAT slot.'
        }
        # At Win64 function entry RSP is 8 mod 16. The compiler-owned prologue
        # stack delta is 8 mod 16, so the function body has RSP mod 16 = 0.
        # Reserving 0x30 (32-byte home space + 16 bytes of stack args) preserves
        # that alignment; the real indirect call therefore has RSP mod 16 = 0.
        $ownerPushedNonvolatileBytes = [int]$ownerFinal[0].pushed_nonvolatile_bytes
        $ownerSubAllocationBytes = [int]$ownerFinal[0].sub_allocation_bytes
        $ownerTotalStackDeltaBytes = [int]$ownerFinal[0].total_stack_delta_bytes
        $functionEntryRspMod16 = 8
        $functionBodyRspMod16 = [int](($functionEntryRspMod16 - ($ownerTotalStackDeltaBytes % 16) + 16) % 16)
        $callsiteStackAllocationBytes = [int]$unwindCallRecord.stack_allocation_bytes
        $callsitePreCallRspMod16 = [int](($functionBodyRspMod16 - ($callsiteStackAllocationBytes % 16) + 16) % 16)
        if (($ownerPushedNonvolatileBytes + $ownerSubAllocationBytes) -ne $ownerTotalStackDeltaBytes -or
            ($ownerTotalStackDeltaBytes % 16) -ne 8 -or $functionBodyRspMod16 -ne 0 -or
            $callsiteStackAllocationBytes -ne 48 -or $callsitePreCallRspMod16 -ne 0 -or
            [int]$unwindCallRecord.shadow_space_bytes -ne 32 -or [int]$unwindCallRecord.stack_argument_bytes -ne 16) {
            throw 'C3.2.1 ABI probe owner prologue/call-site RSP alignment proof failed.'
        }
        $unwindCallsiteReport = [pscustomobject][ordered]@{
            schema_version=1
            milestone='NC.3B.4C.3.0'
            source_commit=$sourceCommit.ToLowerInvariant()
            workflow_commit=$sourceCommit.ToLowerInvariant()
            final_pe_sha256=$sha256.ToLowerInvariant()
            machine='AMD64'
            image_kind='DynamicLibrary'
            owner_symbol=[string]$unwindCallRecord.owner_symbol
            owner_function_id=[string]$unwindCallRecord.owner_function_id
            owner_code_start_offset=[int]$ownerFinal[0].code_start_offset
            owner_code_end_offset=[int]$ownerFinal[0].code_end_offset
            callsite_code_offset=$unwindCallOffset
            callsite_rva=[UInt32]$unwindCallRva
            callsite_bytes_hex=([BitConverter]::ToString([byte[]]$finalBytes[$unwindCallFileOffset..($unwindCallFileOffset+5)])).Replace('-','').ToLowerInvariant()
            call_instruction='FF 15 disp32 ; call qword ptr [rip+disp32]'
            imported_dll='KERNEL32.dll'
            imported_symbol='RtlUnwindEx'
            iat_rva=[UInt32]$unwindTargetRva
            import_directory_rva=[UInt32]$idataRva
            import_directory_size=[UInt32]0x28
            iat_directory_rva=[UInt32]([long]$idataRva+0xA0)
            iat_directory_size=[UInt32]0x18
            ilt_rva=[UInt32]([long]$idataRva+0xC0)
            ilt_entries=2
            imported_symbols=@('RaiseException','RtlUnwindEx')
            calling_convention='Windows-x64'
            argument_count=6
            first_four_argument_registers=@('RCX','RDX','R8','R9')
            fifth_argument_stack_offset=0x20
            sixth_argument_stack_offset=0x28
            caller_shadow_space_bytes=32
            stack_argument_bytes=16
            callsite_stack_allocation_bytes=$callsiteStackAllocationBytes
            stack_alignment_requirement_bytes=16
            alignment_padding_bytes=0
            owner_prologue_sha256=[string]$ownerFinal[0].prologue_sha256
            owner_pushed_nonvolatile_bytes=$ownerPushedNonvolatileBytes
            owner_sub_allocation_bytes=$ownerSubAllocationBytes
            owner_total_stack_delta_bytes=$ownerTotalStackDeltaBytes
            function_entry_rsp_mod16=$functionEntryRspMod16
            function_body_rsp_mod16=$functionBodyRspMod16
            callsite_pre_call_rsp_mod16=$callsitePreCallRspMod16
            owner_handler_symbol=[string]$linkedOwner[0].handler_symbol
            owner_handler_rva=[UInt32]$linkedOwner[0].handler_rva
            api_invocation_enabled=$false
            api_executed=$false
            abi_probe_only=[bool]$unwindCallRecord.abi_probe_only
            context_record_argument_source=[string]$unwindCallRecord.context_record_argument_source
            return_value_sentinel_hex=[string]$unwindCallRecord.return_value_sentinel_hex
            abi_probe_incoming_register_markers=@($unwindCallRecord.abi_probe_incoming_register_markers)
            abi_probe_register_markers=@($unwindCallRecord.abi_probe_register_markers)
            abi_probe_stack_markers=@($unwindCallRecord.abi_probe_stack_markers)
            catch_transfer_enabled=$false
            cleanup_execution_enabled=$false
            cpuid_executed=$false
            xgetbv_executed=$false
        }
        [IO.File]::WriteAllText($outputFullPath + '.native-seh-rtlunwindex-callsite.json',($unwindCallsiteReport|ConvertTo-Json -Depth 16),[Text.UTF8Encoding]::new($false))
    }
}
try {
if ($script:NativeSehRtlUnwindExStagingTestEnabled -and -not $script:NativeSehC322CActualTransferTestEnabled) {
    if ($script:NativeSehB4UnwindCallSites.Count -ne 1 -or $script:NativeSehLandingContracts.Count -ne 1) {
        throw 'B.4 finalization requires exactly one quarantined helper RtlUnwindEx callsite and one C3.2.2-A landing contract.'
    }
    $b4 = $script:NativeSehB4UnwindCallSites[0]
    $b4Ledger = Get-Content -LiteralPath $ownershipLedgerPath -Raw | ConvertFrom-Json
    $b4OwnerRows = @($b4Ledger.functions | Where-Object { $_.function_id -ceq $b4.owner_function_id -and $_.symbol -ceq $b4.owner_symbol })
    if ($b4OwnerRows.Count -ne 1 -or [string]$b4.owner_symbol -cne $script:NativeSehCallbackHelperSymbol) {
        throw 'B.4 RtlUnwindEx staging callsite must belong to exactly one compiler-owned SharnouSehCallbackHelper function.'
    }
    $b4Owner = $b4OwnerRows[0]
    $b4Link = Get-Content -LiteralPath ($outputFullPath + '.unwind-linkmap.json') -Raw | ConvertFrom-Json
    $b4LinkOwner = @($b4Link.functions | Where-Object { $_.function_id -ceq $b4.owner_function_id -and $_.symbol -ceq $b4.owner_symbol })
    if ($b4LinkOwner.Count -ne 1 -or [int]$b4LinkOwner[0].handler_flags -ne 0) {
        throw 'B.4 helper must remain an ordinary nonleaf function without language-handler flags.'
    }
    if ([int]$b4.callsite_code_offset -lt [int]$b4Owner[0].code_start_offset -or
        [int]$b4.callsite_code_offset -ge [int]$b4Owner[0].code_end_offset -or
        [int]$b4.quarantine_start_offset -le [int]$b4.branch_around_offset -or
        [int]$b4.quarantine_end_offset -ne [int]$b4.quarantine_resume_offset -or
        [int]$b4.quarantine_resume_offset -ne [int]$b4Owner[0].normal_epilogue_start_offset) {
        throw 'B.4 quarantined callsite/resume range is not wholly contained before the helper normal epilogue.'
    }
    $finalB4Bytes = [IO.File]::ReadAllBytes($outputFullPath)
    $branchFile = 0x400 + [int]$b4.branch_around_offset
    $callFile = 0x400 + [int]$b4.callsite_code_offset
    $targetIpFile = 0x400 + [int]$b4.target_ip_lea_offset
    if ($branchFile -lt 0 -or $branchFile + 5 -gt $finalB4Bytes.Length -or $finalB4Bytes[$branchFile] -ne 0xE9) {
        throw 'B.4 quarantine does not begin with one unconditional near JMP.'
    }
    $branchDisp = [BitConverter]::ToInt32($finalB4Bytes,$branchFile+1)
    $branchTarget = [Int64]$b4.branch_around_offset + 5 + [Int64]$branchDisp
    if ($branchTarget -ne [Int64]$b4.quarantine_resume_offset) { throw 'B.4 unconditional branch does not jump exactly over the entire staged-call island.' }
    if ($callFile -lt 0 -or $callFile + 6 -gt $finalB4Bytes.Length -or $finalB4Bytes[$callFile] -ne 0xFF -or $finalB4Bytes[$callFile+1] -ne 0x15) {
        throw 'B.4 final PE staging callsite is not the required six-byte FF 15 disp32 indirect IAT call.'
    }
    $callDisp = [BitConverter]::ToInt32($finalB4Bytes,$callFile+2)
    $callRva = [UInt64](0x1000 + [int]$b4.callsite_code_offset)
    $iatRva = [UInt64]([long]$callRva + 6 + [long]$callDisp)
    if ($iatRva -ne ([UInt64]([long]$idataRva + 0xA8))) { throw 'B.4 FF 15 callsite does not resolve to the exact KERNEL32.dll!RtlUnwindEx IAT slot.' }

    $contextLoadFile = 0x400 + [int]$b4.context_load_offset
    $stackAllocFile = 0x400 + [int]$b4.stack_allocation_offset
    $contextStoreFile = 0x400 + [int]$b4.context_store_offset
    $historyStoreFile = 0x400 + [int]$b4.history_store_offset
    $targetFrameFile = 0x400 + [int]$b4.target_frame_load_offset
    $exceptionFile = 0x400 + [int]$b4.exception_record_load_offset
    $returnValueFile = 0x400 + [int]$b4.return_value_load_offset
    $stackRestoreFile = 0x400 + [int]$b4.stack_restore_offset
    $expectedContextLoad = [byte[]]@(0x48,0x8B,0x85) + [byte[]]([BitConverter]::GetBytes([Int32]$b4.context_record_frame_disp))
    $expectedContextStore = [byte[]]@(0x48,0x89,0x44,0x24,0x20)
    $expectedHistoryStore = [byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0)
    $expectedTargetFrame = [byte[]]@(0x48,0x8B,0x8D) + [byte[]]([BitConverter]::GetBytes([Int32]$b4.establisher_frame_frame_disp))
    $expectedException = [byte[]]@(0x4C,0x8B,0x85) + [byte[]]([BitConverter]::GetBytes([Int32]$b4.exception_record_frame_disp))
    $expectedReturnValue = [byte[]]@(0x49,0xB9) + [byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture)))
    $expectedAlloc = [byte[]]@(0x48,0x83,0xEC,0x30)
    $expectedRestore = [byte[]]@(0x48,0x83,0xC4,0x30)
    foreach ($check in @(
        @{Offset=$contextLoadFile;Bytes=$expectedContextLoad;Name='original helper ContextRecord load'},
        @{Offset=$stackAllocFile;Bytes=$expectedAlloc;Name='48-byte call-area allocation'},
        @{Offset=$contextStoreFile;Bytes=$expectedContextStore;Name='fifth argument ContextRecord store at [RSP+0x20]'},
        @{Offset=$historyStoreFile;Bytes=$expectedHistoryStore;Name='sixth argument NULL HistoryTable store at [RSP+0x28]'},
        @{Offset=$targetFrameFile;Bytes=$expectedTargetFrame;Name='first argument EstablisherFrame load into RCX'},
        @{Offset=$exceptionFile;Bytes=$expectedException;Name='third argument ExceptionRecord load into R8'},
        @{Offset=$returnValueFile;Bytes=$expectedReturnValue;Name='fourth argument fixed 64-bit ReturnValue load'},
        @{Offset=$stackRestoreFile;Bytes=$expectedRestore;Name='48-byte call-area restoration'}
    )) {
        for ($i=0; $i -lt $check.Bytes.Length; $i++) {
            if ($finalB4Bytes[$check.Offset+$i] -ne $check.Bytes[$i]) { throw ('B.4 machine-code argument/stacksource mismatch: '+$check.Name) }
        }
    }
    if ($targetIpFile -lt 0 -or $targetIpFile + 7 -gt $finalB4Bytes.Length -or
        $finalB4Bytes[$targetIpFile] -ne 0x48 -or $finalB4Bytes[$targetIpFile+1] -ne 0x8D -or $finalB4Bytes[$targetIpFile+2] -ne 0x15) {
        throw 'B.4 TargetIp is not materialized by RIP-relative LEA RDX.'
    }
    $targetIpDisp = [BitConverter]::ToInt32($finalB4Bytes,$targetIpFile+3)
    $targetIpRva = [Int64](0x1000 + [int]$b4.target_ip_lea_offset + 7 + $targetIpDisp)
    if ($targetIpRva -ne [Int64](0x1000 + [int]$b4.landing_offset) -or
        [string]$b4.landing_label -cne [string]$script:NativeSehLandingContracts[0].landing_label -or
        [int]$b4.landing_offset -ne [int]$script:NativeSehLandingContracts[0].landing_offset) {
        throw 'B.4 TargetIp does not resolve to the exact C3.2.2-A owner-local landing label.'
    }
    $allEdges = @($b4Ledger.branch_edges)
    $incomingQuarantineEdges = @($allEdges | Where-Object {
        [string]$_.target_function_id -ceq [string]$b4.owner_function_id -and
        [int]$_.target_offset -ge [int]$b4.quarantine_start_offset -and [int]$_.target_offset -lt [int]$b4.quarantine_end_offset
    })
    if ($incomingQuarantineEdges.Count -ne 0) { throw 'B.4 quarantine contains an incoming compiler-owned branch/call edge.' }
    $branchEdge = @($allEdges | Where-Object {
        [string]$_.source_function_id -ceq [string]$b4.owner_function_id -and
        [int]$_.source_offset -eq [int]$b4.branch_around_offset -and
        [string]$_.edge_kind -ceq 'unconditional' -and [int]$_.target_offset -eq [int]$b4.quarantine_resume_offset
    })
    if ($branchEdge.Count -ne 1) { throw 'B.4 quarantine is not represented by exactly one compiler-owned unconditional skip edge.' }
    $b4Sha = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $b4Report = [pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B.NC3B4C322B4.RTLUNWINDEx_STAGING_EVIDENCE'
        schema_version='1.0.0'
        milestone='NC.3B.4C.3.2.2-B.4'
        source_commit=$sourceCommit.ToLowerInvariant()
        workflow_commit=$sourceCommit.ToLowerInvariant()
        final_pe_sha256=$b4Sha
        image_kind='DynamicLibrary'
        machine='AMD64'
        calling_convention='Windows-x64'
        owner_symbol=[string]$b4.owner_symbol
        owner_function_id=[string]$b4.owner_function_id
        owner_begin_rva=[UInt32](0x1000+[int]$b4Owner[0].code_start_offset)
        owner_end_rva=[UInt32](0x1000+[int]$b4Owner[0].code_end_offset)
        owner_unwind_rva=[UInt32]$b4LinkOwner[0].unwind_rva
        branch_around_offset=[int]$b4.branch_around_offset
        branch_around_rva=[UInt32](0x1000+[int]$b4.branch_around_offset)
        branch_around_bytes_hex=([BitConverter]::ToString([byte[]]$finalB4Bytes[$branchFile..($branchFile+4)])).Replace('-','').ToLowerInvariant()
        quarantine_start_offset=[int]$b4.quarantine_start_offset
        quarantine_end_offset=[int]$b4.quarantine_end_offset
        quarantine_resume_offset=[int]$b4.quarantine_resume_offset
        quarantine_proof='UNCONDITIONAL_BRANCH_AROUND_NO_INBOUND_FUNCTION_EDGES_AND_NO_FALLTHROUGH'
        callsite_code_offset=[int]$b4.callsite_code_offset
        callsite_rva=[UInt32]$callRva
        callsite_bytes_hex=([BitConverter]::ToString([byte[]]$finalB4Bytes[$callFile..($callFile+5)])).Replace('-','').ToLowerInvariant()
        call_instruction='FF 15 disp32 ; call qword ptr [rip+disp32]'
        imported_dll='KERNEL32.dll'
        imported_symbol='RtlUnwindEx'
        iat_rva=[UInt32]$iatRva
        import_directory_rva=[UInt32]$idataRva
        iat_slot_offset=0xA8
        argument_count=6
        argument_sources=@(
            [pscustomobject]@{position=1;location='RCX';source='ORIGINAL_HELPER_PARAMETER_2_ESTABLISHERFRAME';value='ORIGINAL_CALLBACK_ARGUMENT_2'},
            [pscustomobject]@{position=2;location='RDX';source='RIP_RELATIVE_OWNER_LOCAL_LANDING_LABEL';target_rva=[UInt32]$targetIpRva},
            [pscustomobject]@{position=3;location='R8';source='ORIGINAL_HELPER_PARAMETER_1_EXCEPTIONRECORD';value='ORIGINAL_CALLBACK_ARGUMENT_1'},
            [pscustomobject]@{position=4;location='R9';source='FIXED_64_BIT_TEST_RETURNVALUE';value='0x534841524E4F5531'},
            [pscustomobject]@{position=5;location='[RSP+0x20]';source='ORIGINAL_HELPER_PARAMETER_3_CONTEXTRECORD';value='ORIGINAL_CALLBACK_ARGUMENT_3'},
            [pscustomobject]@{position=6;location='[RSP+0x28]';source='NULL_HISTORYTABLE';value='0x0000000000000000'}
        )
        target_ip_lea_offset=[int]$b4.target_ip_lea_offset
        target_ip_lea_bytes_hex=([BitConverter]::ToString([byte[]]$finalB4Bytes[$targetIpFile..($targetIpFile+6)])).Replace('-','').ToLowerInvariant()
        landing_owner_function_id=[string]$b4.landing_owner_function_id
        landing_owner_symbol=[string]$b4.landing_owner_symbol
        landing_offset=[int]$b4.landing_offset
        exception_record_frame_slot=[int]$b4.exception_record_frame_slot
        exception_record_frame_disp=[int]$b4.exception_record_frame_disp
        establisher_frame_frame_slot=[int]$b4.establisher_frame_frame_slot
        establisher_frame_frame_disp=[int]$b4.establisher_frame_frame_disp
        context_record_frame_slot=[int]$b4.context_record_frame_slot
        context_record_frame_disp=[int]$b4.context_record_frame_disp
        context_load_offset=[int]$b4.context_load_offset
        stack_allocation_offset=[int]$b4.stack_allocation_offset
        context_store_offset=[int]$b4.context_store_offset
        history_store_offset=[int]$b4.history_store_offset
        target_frame_load_offset=[int]$b4.target_frame_load_offset
        exception_record_load_offset=[int]$b4.exception_record_load_offset
        return_value_load_offset=[int]$b4.return_value_load_offset
        stack_restore_offset=[int]$b4.stack_restore_offset
        callsite_stack_allocation_bytes=48
        caller_shadow_space_bytes=32
        stack_argument_bytes=16
        stack_argument_offsets=@(0x20,0x28)
        helper_stack_delta_bytes=[int]$b4Owner[0].total_stack_delta_bytes
        helper_pushed_nonvolatile_bytes=[int]$b4Owner[0].pushed_nonvolatile_bytes
        helper_sub_allocation_bytes=[int]$b4Owner[0].sub_allocation_bytes
        function_entry_rsp_mod16=8
        helper_body_rsp_mod16=[int]((8-([int]$b4Owner[0].total_stack_delta_bytes%16)+16)%16)
        pre_call_rsp_mod16=[int]((8-([int]$b4Owner[0].total_stack_delta_bytes%16)+16-[int]48%16+16)%16)
        call_area_allocation_bytes=48
        call_area_restored=$true
        api_invocation_enabled=$false
        api_executed=$false
        rtl_unwind_ex_invocation_enabled=$false
        rtl_unwind_ex_executed=$false
        dispatcher_invocation_enabled=$false
        context_modified=$false
        control_transfer_performed=$false
        catch_landing_executed=$false
        cleanup_executed=$false
        exception_object_lifecycle_enabled=$false
        cpuid_executed=$false
        xgetbv_executed=$false
    }
    if ([int]$b4Report.helper_body_rsp_mod16 -ne 0 -or [int]$b4Report.pre_call_rsp_mod16 -ne 0) {
        throw 'B.4 helper body/pre-CALL RSP alignment derivation failed.'
    }
    [IO.File]::WriteAllText($outputFullPath + '.native-seh-b4-rtlunwindex-staging.json',($b4Report|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
}
} catch {
    foreach ($failedOutput in @($outputFullPath, $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath, ($outputFullPath + '.native-seh-b4-rtlunwindex-staging.json'), ($outputFullPath + '.native-seh-c322c-actual-transfer.json'))) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("B.4 RtlUnwindEx staging finalization failed closed: {0}" -f $_.Exception.Message)
}
try {
if ($script:NativeSehC322CActualTransferTestEnabled) {
    if ($script:NativeSehB4UnwindCallSites.Count -ne 1 -or $script:NativeSehLandingContracts.Count -ne 1) {
        throw 'C3.2.2-C finalization requires exactly one live helper callsite and one accepted C3.2.2-A landing contract.'
    }
    $c322c = $script:NativeSehB4UnwindCallSites[0]
    if (-not [bool]$c322c.actual_transfer_profile -or [int]$c322c.branch_around_offset -ne -1 -or
        [int]$c322c.post_call_trap_offset -ne ([int]$c322c.callsite_code_offset + 6)) {
        throw 'C3.2.2-C source profile must omit the B.4 quarantine branch and install the post-call failure trap.'
    }
    if ([int]$c322c.unwind_reentry_guard.mask -ne 0x66 -or
        [int]$c322c.unwind_reentry_guard.skip_unwind_call_offset -lt [int]$c322c.unwind_reentry_guard.load_exception_record_offset -or
        [int]$c322c.unwind_reentry_guard.call_path_offset -le [int]$c322c.unwind_reentry_guard.skip_unwind_call_offset) {
        throw 'C3.2.2-C requires the unwind-reentry guard that prevents recursive RtlUnwindEx from an unwind-phase EHANDLER callback.'
    }
    if ([int]$c322c.callsite_marker_offset -lt 0 -or
        [int]$c322c.callsite_marker_offset + 1 -ne [int]$c322c.callsite_code_offset) {
        throw 'C3.2.2-C requires a one-byte no-op observation marker immediately before the imported callsite.'
    }
    $cLedger = Get-Content -LiteralPath $ownershipLedgerPath -Raw | ConvertFrom-Json
    $cFunctions = @($cLedger.functions)
    $cHelperRows = @($cFunctions | Where-Object { $_.function_id -ceq $c322c.owner_function_id -and $_.symbol -ceq 'SharnouSehCallbackHelper' })
    $cCallbackRows = @($cFunctions | Where-Object { $_.symbol -ceq 'SharnouSehPersonalityNonleaf' })
    $cOwnerRows = @($cFunctions | Where-Object { $_.function_id -ceq $c322c.landing_owner_function_id -and $_.symbol -ceq $c322c.landing_owner_symbol })
    $cCatchRows = @($cFunctions | Where-Object {
        $_.function_id -ceq $script:NativeSehLandingContracts[0].selected_catch_function_id -and
        $_.symbol -ceq $script:NativeSehLandingContracts[0].selected_catch_symbol
    })
    if ($cHelperRows.Count -ne 1 -or $cCallbackRows.Count -ne 1 -or $cOwnerRows.Count -ne 1 -or $cCatchRows.Count -ne 1 -or
        [string]$c322c.owner_symbol -cne 'SharnouSehCallbackHelper' -or
        [string]$c322c.landing_owner_symbol -cne $script:NativeSehRaiseExceptionOwnerSymbol) {
        throw 'C3.2.2-C requires unique callback/helper/target-owner ownership records.'
    }
    $cLink = Get-Content -LiteralPath ($outputFullPath + '.unwind-linkmap.json') -Raw | ConvertFrom-Json
    $cHelperLink = @($cLink.functions | Where-Object { $_.function_id -ceq $c322c.owner_function_id -and $_.symbol -ceq 'SharnouSehCallbackHelper' })
    $cCallbackLink = @($cLink.functions | Where-Object { $_.symbol -ceq 'SharnouSehPersonalityNonleaf' })
    $cOwnerLink = @($cLink.functions | Where-Object { $_.function_id -ceq $c322c.landing_owner_function_id -and $_.symbol -ceq $c322c.landing_owner_symbol })
    if ($cHelperLink.Count -ne 1 -or $cCallbackLink.Count -ne 1 -or $cOwnerLink.Count -ne 1 -or
        [int]$cHelperLink[0].handler_flags -ne 0 -or [int]$cCallbackLink[0].handler_flags -ne 0 -or
        [int]$cOwnerLink[0].handler_flags -ne 1 -or
        [string]$cOwnerLink[0].handler_symbol -cne $script:NativeSehHandlerSymbol) {
        throw 'C3.2.2-C frame chain must contain ordinary callback/helper unwind metadata and one EHANDLER-only target owner.'
    }
    if ([int]$c322c.callsite_code_offset -lt [int]$cHelperRows[0].code_start_offset -or
        [int]$c322c.callsite_code_offset + 6 -gt [int]$cHelperRows[0].code_end_offset -or
        [int]$c322c.post_call_trap_offset -ge [int]$cHelperRows[0].code_end_offset -or
        [int]$c322c.callsite_code_offset -ge [int]$cHelperRows[0].normal_epilogue_start_offset) {
        throw 'C3.2.2-C live API call/trap is not inside the callback helper before its ordinary epilogue.'
    }
    $cBytes = [IO.File]::ReadAllBytes($outputFullPath)
    $cCallFile = 0x400 + [int]$c322c.callsite_code_offset
    $cMarkerFile = 0x400 + [int]$c322c.callsite_marker_offset
    $cTrapFile = 0x400 + [int]$c322c.post_call_trap_offset
    $cTargetIpFile = 0x400 + [int]$c322c.target_ip_lea_offset
    if ($cMarkerFile -lt 0 -or $cMarkerFile -ge $cBytes.Length -or
        $cBytes[$cMarkerFile] -ne 0x90 -or $cMarkerFile + 1 -ne $cCallFile) {
        throw 'C3.2.2-C callsite observation marker is not a one-byte NOP immediately before FF 15.'
    }
    $cHelperEntryFile = 0x400 + [int]$cHelperRows[0].code_start_offset
    $cCallbackEntryFile = 0x400 + [int]$cCallbackRows[0].code_start_offset
    $cHelperMarkerFile = 0x400 + [int]$cHelperRows[0].prologue_end_offset
    $cCallbackMarkerFile = 0x400 + [int]$cCallbackRows[0].prologue_end_offset
    if ($cBytes[$cHelperEntryFile] -ne 0x55 -or $cBytes[$cCallbackEntryFile] -ne 0x55 -or
        $cBytes[$cHelperMarkerFile] -ne 0x90 -or $cBytes[$cCallbackMarkerFile] -ne 0x90) {
        throw 'C3.2.2-C callback/helper must preserve PUSH RBP at true function entry and place NOP markers at the first body instruction.'
    }
    if ($cCallFile -lt 0 -or $cCallFile + 7 -gt $cBytes.Length -or
        $cBytes[$cCallFile] -ne 0xFF -or $cBytes[$cCallFile+1] -ne 0x15 -or $cBytes[$cTrapFile] -ne 0xCC) {
        throw 'C3.2.2-C raw callsite must be FF 15 disp32 followed immediately by the fail-closed normal-return INT3.'
    }
    $cCallRva = [UInt64](0x1000 + [int]$c322c.callsite_code_offset)
    $cCallDisp = [BitConverter]::ToInt32($cBytes,$cCallFile+2)
    $cIatRva = [UInt64]([long]$cCallRva + 6 + [long]$cCallDisp)
    if ($cIatRva -ne ([UInt64]([long]$idataRva + 0xA8))) {
        throw 'C3.2.2-C call does not resolve to the admitted KERNEL32.dll!RtlUnwindEx IAT slot.'
    }
    $cGuard = $c322c.unwind_reentry_guard
    $cGuardLoadFile = 0x400 + [int]$cGuard.load_exception_record_offset
    $cGuardFlagsFile = 0x400 + [int]$cGuard.load_exception_flags_offset
    $cGuardTestFile = 0x400 + [int]$cGuard.test_unwind_flags_offset
    $cGuardJzFile = 0x400 + [int]$cGuard.conditional_to_call_offset
    $cGuardSetFile = 0x400 + [int]$cGuard.set_continue_search_offset
    $cGuardJmpFile = 0x400 + [int]$cGuard.skip_unwind_call_offset
    $cGuardCallFile = 0x400 + [int]$cGuard.call_path_offset
    $cGuardExpected = @(
        @{Offset=$cGuardLoadFile;Bytes=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$c322c.exception_record_frame_disp)));Name='load original ExceptionRecord pointer for unwind guard'},
        @{Offset=$cGuardFlagsFile;Bytes=[byte[]]@(0x8B,0x40,0x04);Name='load ExceptionRecord.ExceptionFlags'},
        @{Offset=$cGuardTestFile;Bytes=[byte[]]@(0xF7,0xC0,0x66,0x00,0x00,0x00);Name='test unwind-phase flag mask 0x66'},
        @{Offset=$cGuardJzFile;Bytes=[byte[]]@(0x0F,0x84);Name='conditional JZ to initial-dispatch API path'},
        @{Offset=$cGuardSetFile;Bytes=[byte[]]@(0xB8,0x01,0x00,0x00,0x00);Name='return ExceptionContinueSearch during unwind'},
        @{Offset=$cGuardJmpFile;Bytes=[byte[]]@(0xE9);Name='skip recursive RtlUnwindEx during unwind'}
    )
    foreach ($g in $cGuardExpected) { for ($i=0; $i -lt $g.Bytes.Length; $i++) { if ($cBytes[$g.Offset+$i] -ne $g.Bytes[$i]) { throw ('C3.2.2-C raw unwind-reentry guard mismatch: '+$g.Name) } } }
    $cGuardJzDisp = [BitConverter]::ToInt32($cBytes,$cGuardJzFile+2)
    $cGuardJzTarget = [Int64]$cGuard.conditional_to_call_offset + 6 + [Int64]$cGuardJzDisp
    $cGuardJmpDisp = [BitConverter]::ToInt32($cBytes,$cGuardJmpFile+1)
    $cGuardJmpTarget = [Int64]$cGuard.skip_unwind_call_offset + 5 + [Int64]$cGuardJmpDisp
    if ($cGuardJzTarget -ne [Int64]$cGuard.call_path_offset -or $cGuardJmpTarget -ne [Int64]$c322c.quarantine_resume_offset) {
        throw 'C3.2.2-C unwind guard branches do not isolate initial dispatch from unwind re-entry.'
    }
    $cTargetFrameFile = 0x400 + [int]$c322c.target_frame_load_offset
    $cExceptionFile = 0x400 + [int]$c322c.exception_record_load_offset
    $cContextFile = 0x400 + [int]$c322c.context_load_offset
    $cAllocFile = 0x400 + [int]$c322c.stack_allocation_offset
    $cContextStoreFile = 0x400 + [int]$c322c.context_store_offset
    $cHistoryFile = 0x400 + [int]$c322c.history_store_offset
    $cReturnFile = 0x400 + [int]$c322c.return_value_load_offset
    $cExpected = @(
        @{Offset=$cContextFile;Bytes=([byte[]]@(0x48,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$c322c.context_record_frame_disp)));Name='original CONTEXT pointer load'},
        @{Offset=$cAllocFile;Bytes=[byte[]]@(0x48,0x83,0xEC,0x30);Name='48-byte call frame'},
        @{Offset=$cContextStoreFile;Bytes=[byte[]]@(0x48,0x89,0x44,0x24,0x20);Name='fifth argument at RSP+20h'},
        @{Offset=$cHistoryFile;Bytes=[byte[]]@(0x48,0xC7,0x44,0x24,0x28,0,0,0,0);Name='NULL HistoryTable at RSP+28h'},
        @{Offset=$cTargetFrameFile;Bytes=([byte[]]@(0x48,0x8B,0x8D)+[byte[]]([BitConverter]::GetBytes([Int32]$c322c.establisher_frame_frame_disp)));Name='TargetFrame from original EstablisherFrame'},
        @{Offset=$cExceptionFile;Bytes=([byte[]]@(0x4C,0x8B,0x85)+[byte[]]([BitConverter]::GetBytes([Int32]$c322c.exception_record_frame_disp)));Name='ExceptionRecord from original callback arg 1'},
        @{Offset=$cReturnFile;Bytes=([byte[]]@(0x49,0xB9)+[byte[]]([BitConverter]::GetBytes([UInt64]::Parse('534841524E4F5531',[Globalization.NumberStyles]::HexNumber,[Globalization.CultureInfo]::InvariantCulture))));Name='fixed 64-bit ReturnValue'}
    )
    foreach ($cCheck in $cExpected) {
        for ($i=0; $i -lt $cCheck.Bytes.Length; $i++) {
            if ($cBytes[$cCheck.Offset+$i] -ne $cCheck.Bytes[$i]) { throw ('C3.2.2-C raw argument staging mismatch: '+$cCheck.Name) }
        }
    }
    if ($cTargetIpFile -lt 0 -or $cTargetIpFile + 7 -gt $cBytes.Length -or
        $cBytes[$cTargetIpFile] -ne 0x48 -or $cBytes[$cTargetIpFile+1] -ne 0x8D -or $cBytes[$cTargetIpFile+2] -ne 0x15) {
        throw 'C3.2.2-C TargetIp is not the compiler-generated RIP-relative LEA RDX.'
    }
    $cTargetDisp = [BitConverter]::ToInt32($cBytes,$cTargetIpFile+3)
    $cTargetRva = [Int64](0x1000 + [int]$c322c.target_ip_lea_offset + 7 + [Int64]$cTargetDisp)
    if ($cTargetRva -ne [Int64](0x1000 + [int]$c322c.landing_offset) -or
        [int]$c322c.landing_offset -lt [int]$cOwnerRows[0].prologue_end_offset -or
        [int]$c322c.landing_offset -ge [int]$cOwnerRows[0].normal_epilogue_start_offset) {
        throw 'C3.2.2-C TargetIp does not point to the A-qualified owner-local landing inside the target frame.'
    }
    if ([int]$cHelperRows[0].total_stack_delta_bytes -le 0 -or
        [int]((8 - ([int]$cHelperRows[0].total_stack_delta_bytes % 16) + 16) % 16) -ne 0) {
        throw 'C3.2.2-C helper pre-CALL RSP alignment is not 16-byte aligned.'
    }
    $cSha = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $cTransferReport = [pscustomobject][ordered]@{
        schema_id='SHARNOU.NC3B.NC3B4C322C.ACTUAL_TRANSFER_PROFILE'
        schema_version='1.0.0'
        milestone='NC.3B.4C.3.2.2-C'
        repository='Sharnou/Sharnou-Compiler'
        source_commit=$sourceCommit.ToLowerInvariant()
        workflow_commit=$sourceCommit.ToLowerInvariant()
        final_pe_sha256=$cSha
        final_pe_bytes=[Int64](Get-Item -LiteralPath $outputFullPath).Length
        machine='AMD64';image_kind='DynamicLibrary';calling_convention='Windows-x64'
        owner_symbol=[string]$c322c.owner_symbol;owner_function_id=[string]$c322c.owner_function_id
        owner_begin_rva=[UInt32](0x1000+[int]$cHelperRows[0].code_start_offset)
        owner_end_rva=[UInt32](0x1000+[int]$cHelperRows[0].code_end_offset)
        callback_symbol='SharnouSehPersonalityNonleaf'
        callback_begin_rva=[UInt32](0x1000+[int]$cCallbackRows[0].code_start_offset)
        callback_end_rva=[UInt32](0x1000+[int]$cCallbackRows[0].code_end_offset)
        selected_catch_begin_rva=[UInt32](0x1000+[int]$cCatchRows[0].code_start_offset)
        selected_catch_end_rva=[UInt32](0x1000+[int]$cCatchRows[0].code_end_offset)
        target_frame_owner_symbol=[string]$c322c.landing_owner_symbol
        target_frame_owner_function_id=[string]$c322c.landing_owner_function_id
        target_frame_owner_begin_rva=[UInt32](0x1000+[int]$cOwnerRows[0].code_start_offset)
        target_frame_owner_end_rva=[UInt32](0x1000+[int]$cOwnerRows[0].code_end_offset)
        target_frame_owner_unwind_rva=[UInt32]$cOwnerLink[0].unwind_rva
        target_frame_owner_language_handler=[string]$cOwnerLink[0].handler_symbol
        target_frame_owner_handler_flags=[int]$cOwnerLink[0].handler_flags
        target_ip_rva=[UInt32]$cTargetRva;landing_offset=[int]$c322c.landing_offset
        landing_symbol=[string]$c322c.landing_label
        selected_scope_index=[int]$script:NativeSehLandingContracts[0].selected_scope_index
        selected_catch_symbol=[string]$script:NativeSehLandingContracts[0].selected_catch_symbol
        selected_catch_function_id=[string]$script:NativeSehLandingContracts[0].selected_catch_function_id
        callback_entry_marker_rva=[UInt32](0x1000+[int]$cCallbackRows[0].prologue_end_offset);callback_entry_marker_byte='90'
        callback_prologue_stack_delta_bytes=[UInt32]$cCallbackRows[0].total_stack_delta_bytes
        helper_entry_marker_rva=[UInt32](0x1000+[int]$cHelperRows[0].prologue_end_offset);helper_entry_marker_byte='90'
        helper_prologue_stack_delta_bytes=[UInt32]$cHelperRows[0].total_stack_delta_bytes
        callsite_marker_rva=[UInt32](0x1000+[int]$c322c.callsite_marker_offset);callsite_marker_byte='90'
        callsite_rva=[UInt32]$cCallRva;callsite_code_offset=[int]$c322c.callsite_code_offset
        callsite_bytes_hex=([BitConverter]::ToString([byte[]]$cBytes[$cCallFile..($cCallFile+5)])).Replace('-','').ToLowerInvariant()
        iat_rva=[UInt32]$cIatRva;iat_slot_offset=0xA8;imported_dll='KERNEL32.dll';imported_symbol='RtlUnwindEx'
        post_call_trap_rva=[UInt32](0x1000+[int]$c322c.post_call_trap_offset)
        post_call_trap_byte='CC';normal_api_return_is_failure=$true
        unwind_reentry_guard_mask_hex='0x00000066'
        unwind_reentry_guard_exception_flags_offset=4
        unwind_reentry_returns_exception_continue_search=$true
        unwind_reentry_api_call_suppressed=$true
        unwind_reentry_guard_sha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
        target_frame_source='ORIGINAL_CALLBACK_ARGUMENT_2_ESTABLISHERFRAME'
        target_ip_source='C3.2.2-A_OWNER_LOCAL_LANDING_LABEL'
        landing_rsp_from_establisher_frame_bytes=-32
        landing_shadow_space_begin_delta_from_establisher_frame=-64
        landing_shadow_space_end_delta_from_establisher_frame=-32
        exception_record_source='ORIGINAL_CALLBACK_ARGUMENT_1_EXCEPTIONRECORD'
        return_value_hex='0x534841524E4F5531'
        context_record_source='ORIGINAL_CALLBACK_ARGUMENT_3_CONTEXTRECORD'
        history_table_hex='0x0000000000000000'
        argument_count=6
        call_area_allocation_bytes=48;shadow_space_bytes=32;stack_argument_bytes=16
        stack_argument_offsets=@(0x20,0x28)
        helper_body_rsp_mod16=[int]((8-([int]$cHelperRows[0].total_stack_delta_bytes%16)+16)%16)
        pre_call_rsp_mod16=[int]((8-([int]$cHelperRows[0].total_stack_delta_bytes%16)+16)%16)
        branch_around_emitted=$false;quarantine_proven=$false
        api_invocation_enabled=$true;api_executed=$false;runtime_transfer_observed=$false
        context_modified_by_test_code=$false
        borrowed_exception_record_modified_by_test_code=$false
        borrowed_dispatcher_context_modified_by_test_code=$false
        catch_landing_executed=$false;cleanup_executed=$false
        exception_object_lifecycle_enabled=$false;production_dispatch_enabled=$false
        cpuid_executed=$false;xgetbv_executed=$false
        compiler_sha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
        ownership_ledger_sha256=(Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
        unwind_link_map_sha256=(Get-FileHash -LiteralPath ($outputFullPath+'.unwind-linkmap.json') -Algorithm SHA256).Hash.ToLowerInvariant()
        result='PASS_C322C_STATIC_ACTUAL_TRANSFER_PROFILE'
    }
    if ([int]$cTransferReport.helper_body_rsp_mod16 -ne 0 -or [int]$cTransferReport.pre_call_rsp_mod16 -ne 0) {
        throw 'C3.2.2-C helper body/pre-CALL RSP alignment derivation failed.'
    }
    [IO.File]::WriteAllText($outputFullPath + '.native-seh-c322c-actual-transfer.json',($cTransferReport|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
}
} catch {
    foreach ($failedOutput in @($outputFullPath, $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath, ($outputFullPath + '.native-seh-c322c-actual-transfer.json'))) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("C3.2.2-C actual-transfer profile finalization failed closed: {0}" -f $_.Exception.Message)
}
try {
if ($script:NativeSehLandingContractTestEnabled) {
    if ($script:NativeSehLandingContracts.Count -ne 1) { throw 'C3.2.2-A finalization requires exactly one owner-local landing contract.' }
    $landingRecord = $script:NativeSehLandingContracts[0]
    $landingLedger = Get-Content -LiteralPath $ownershipLedgerPath -Raw | ConvertFrom-Json
    $landingOwnerRows = @($landingLedger.functions | Where-Object { $_.function_id -ceq $landingRecord.owner_function_id -and $_.symbol -ceq $landingRecord.owner_symbol })
    $landingCatchRows = @($landingLedger.functions | Where-Object { $_.function_id -ceq $landingRecord.selected_catch_function_id -and $_.symbol -ceq $landingRecord.selected_catch_symbol })
    if ($landingOwnerRows.Count -ne 1 -or $landingCatchRows.Count -ne 1) { throw 'C3.2.2-A owner/catch ledger resolution is not unique.' }
    $landingLinkMap = Get-Content -LiteralPath ($outputFullPath + '.unwind-linkmap.json') -Raw | ConvertFrom-Json
    $landingLinkedRows = @($landingLinkMap.functions | Where-Object { $_.function_id -ceq $landingRecord.owner_function_id })
    if ($landingLinkedRows.Count -ne 1 -or [int]$landingLinkedRows[0].handler_flags -ne 1 -or [string]$landingLinkedRows[0].handler_symbol -cne $script:NativeSehHandlerSymbol) { throw 'C3.2.2-A target frame must be one EHANDLER-only owner runtime function.' }
    $ownerRow = $landingOwnerRows[0]; $catchRow = $landingCatchRows[0]
    if ([int]$ownerRow.prologue_end_offset -le [int]$ownerRow.code_start_offset -or [int]$landingRecord.landing_offset -lt [int]$ownerRow.prologue_end_offset -or
        [int]$landingRecord.landing_end_offset -ne [int]$ownerRow.normal_epilogue_start_offset -or [int]$landingRecord.landing_end_offset -gt [int]$ownerRow.code_end_offset) {
        throw 'C3.2.2-A landing is not strictly between owner prologue and ordinary epilogue.'
    }
    $landingImageBytes = [IO.File]::ReadAllBytes($outputFullPath)
    $branchFileOffset = 0x400 + [int]$landingRecord.branch_around_offset
    $landingFileOffset = 0x400 + [int]$landingRecord.landing_offset
    if ($branchFileOffset -lt 0 -or ($branchFileOffset + 5) -gt $landingImageBytes.Length -or $landingFileOffset -lt 0 -or ($landingFileOffset + 24) -gt $landingImageBytes.Length) { throw 'C3.2.2-A branch/landing is outside raw PE bounds.' }
    if ($landingImageBytes[$branchFileOffset] -ne 0xE9 -or $landingImageBytes[$landingFileOffset] -ne 0xCC) { throw 'C3.2.2-A branch-around or landing sentinel byte is invalid.' }
    $branchDisplacement = [BitConverter]::ToInt32($landingImageBytes,$branchFileOffset+1)
    if ([Int64]$landingRecord.branch_around_offset + 5 + [Int64]$branchDisplacement -ne [Int64]$landingRecord.normal_epilogue_offset) { throw 'C3.2.2-A ordinary flow does not branch around the landing block.' }
    $fixedHead = [byte[]]@(0x48,0x83,0xEC,0x20,0xB9)
    for ($i=0; $i -lt $fixedHead.Length; $i++) { if ($landingImageBytes[$landingFileOffset+1+$i] -ne $fixedHead[$i]) { throw 'C3.2.2-A landing setup bytes are invalid.' } }
    if ([BitConverter]::ToUInt32($landingImageBytes,$landingFileOffset+6) -ne [UInt32]$landingRecord.catch_argument_value -or $landingImageBytes[$landingFileOffset+10] -ne 0xE8 -or
        $landingImageBytes[$landingFileOffset+15] -ne 0x48 -or $landingImageBytes[$landingFileOffset+16] -ne 0x83 -or $landingImageBytes[$landingFileOffset+17] -ne 0xC4 -or
        $landingImageBytes[$landingFileOffset+18] -ne 0x20 -or $landingImageBytes[$landingFileOffset+19] -ne 0xE9) { throw 'C3.2.2-A landing call/join bytes are invalid.' }
    $catchCallDisplacement = [BitConverter]::ToInt32($landingImageBytes,$landingFileOffset+11)
    if ([Int64]$landingRecord.landing_call_offset + 5 + [Int64]$catchCallDisplacement -ne [Int64]$catchRow.code_start_offset) { throw 'C3.2.2-A call is not to the exact selected catch function entry.' }
    $landingExitDisplacement = [BitConverter]::ToInt32($landingImageBytes,$landingFileOffset+20)
    $landingExitTarget = [Int64]$landingRecord.landing_offset + 24 + [Int64]$landingExitDisplacement
    if ($landingExitTarget -ne [Int64]$landingRecord.normal_epilogue_offset) { throw 'C3.2.2-A landing does not rejoin the normal owner epilogue.' }
    $bodyRspMod16 = [int]((8 - ([int]$ownerRow.total_stack_delta_bytes % 16) + 16) % 16)
    if ($bodyRspMod16 -ne 0 -or ([int]$landingRecord.call_stack_allocation_bytes % 16) -ne 0) { throw 'C3.2.2-A owner body/call stack alignment invariant failed.' }
    $frameSetOperations = @($ownerRow.prologue_operations | Where-Object { [string]$_.kind -ceq 'set_frame_pointer' })
    $stackAllocationOperations = @($ownerRow.prologue_operations | Where-Object { [string]$_.kind -ceq 'alloc_stack' })
    $framePushOperations = @($ownerRow.prologue_operations | Where-Object { [string]$_.kind -ceq 'push_nonvol' -and [string]$_.register -ceq 'RBP' })
    if ($frameSetOperations.Count -ne 1 -or $stackAllocationOperations.Count -ne 1 -or $framePushOperations.Count -ne 1 -or
        [UInt64]$frameSetOperations[0].immediate -ne 240 -or [UInt64]$stackAllocationOperations[0].immediate -ne 4448 -or
        [string]$frameSetOperations[0].register -cne 'RBP' -or [Int64]$framePushOperations[0].instruction_start -ne 0) {
        throw 'C3.2.2-A owner prologue ledger does not establish the frozen RBP/240 fixed-allocation frame contract.'
    }
    $frameAssignmentOffset = [int]$frameSetOperations[0].instruction_start
    $stackAllocationOffset = [int]$stackAllocationOperations[0].instruction_start
    $frameAssignmentFileOffset = 0x400 + [int]$ownerRow.code_start_offset + $frameAssignmentOffset
    $stackAllocationFileOffset = 0x400 + [int]$ownerRow.code_start_offset + $stackAllocationOffset
    if ($frameAssignmentOffset -lt 0 -or ($frameAssignmentFileOffset + 8) -gt $landingImageBytes.Length -or
        $stackAllocationOffset -lt 0 -or ($stackAllocationFileOffset + 7) -gt $landingImageBytes.Length) {
        throw 'C3.2.2-A prologue frame/stack instruction bytes escape the final raw PE.'
    }
    $frameAssignmentBytesHex = ([BitConverter]::ToString([byte[]]$landingImageBytes[$frameAssignmentFileOffset..($frameAssignmentFileOffset+7)])).Replace('-','').ToLowerInvariant()
    $stackAllocationBytesHex = ([BitConverter]::ToString([byte[]]$landingImageBytes[$stackAllocationFileOffset..($stackAllocationFileOffset+6)])).Replace('-','').ToLowerInvariant()
    if ($frameAssignmentBytesHex -cne '488dac24f0000000' -or $stackAllocationBytesHex -cne '4881ec60110000' -or
        $landingImageBytes[0x400] -ne 0x55) {
        throw 'C3.2.2-A raw owner prologue does not push RBP, allocate 4448 bytes, and establish RBP=RSP+240.'
    }
    $landingSha = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $landingReport = [pscustomobject][ordered]@{
        schema_version=1; milestone='NC.3B.4C.3.2.2-A'
        source_commit=$sourceCommit.ToLowerInvariant(); final_pe_sha256=$landingSha
        machine='AMD64'; image_kind='DynamicLibrary'; text_rva='0x00001000'; text_raw_pointer=1024
        owner_symbol=[string]$landingRecord.owner_symbol; owner_function_id=[string]$landingRecord.owner_function_id
        owner_code_start_offset=[int]$ownerRow.code_start_offset; owner_code_end_offset=[int]$ownerRow.code_end_offset
        owner_begin_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$ownerRow.code_start_offset)))
        owner_end_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$ownerRow.code_end_offset)))
        owner_prologue_end_offset=[int]$ownerRow.prologue_end_offset; owner_normal_epilogue_start_offset=[int]$ownerRow.normal_epilogue_start_offset
        owner_total_stack_delta_bytes=[int]$ownerRow.total_stack_delta_bytes
        frame_register=5; frame_register_offset_bytes=240
        owner_frame_register_assignment_offset=$frameAssignmentOffset
        owner_frame_register_assignment_bytes_hex=$frameAssignmentBytesHex
        owner_stack_allocation_offset=$stackAllocationOffset
        owner_stack_allocation_bytes_hex=$stackAllocationBytesHex
        owner_establisher_frame_relation='RBP'
        owner_fixed_allocation_base_relation='RBP_MINUS_240'
        owner_fixed_allocation_base_delta_from_establisher_frame=-240
        landing_stack_base_source='TARGET_FRAME_ESTABLISHER_FRAME_MINUS_32'
        landing_rsp_equals_establisher_frame=$false
        landing_rsp_from_establisher_frame_bytes=-32
        landing_shadow_space_bytes=32
        landing_shadow_space_begin_delta_from_establisher_frame=-64
        landing_shadow_space_end_delta_from_establisher_frame=-32
        landing_shadow_space_within_fixed_allocation=$true
        runtime_function_index=[int]$landingLinkedRows[0].runtime_function_index
        runtime_function_begin_rva=('0x{0:X8}' -f [UInt32]$landingLinkedRows[0].begin_rva)
        runtime_function_end_rva=('0x{0:X8}' -f [UInt32]$landingLinkedRows[0].end_rva)
        unwind_info_rva=('0x{0:X8}' -f [UInt32]$landingLinkedRows[0].unwind_rva)
        unwind_flags=[int]$landingLinkedRows[0].handler_flags
        language_handler_symbol=[string]$landingLinkedRows[0].handler_symbol
        language_handler_rva=('0x{0:X8}' -f [UInt32]$landingLinkedRows[0].handler_rva)
        branch_around_offset=[int]$landingRecord.branch_around_offset
        branch_around_bytes_hex=([BitConverter]::ToString([byte[]]$landingImageBytes[$branchFileOffset..($branchFileOffset+4)])).Replace('-','').ToLowerInvariant()
        landing_offset=[int]$landingRecord.landing_offset
        landing_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$landingRecord.landing_offset)))
        target_ip_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$landingRecord.landing_offset)))
        landing_block_size_bytes=24
        landing_block_bytes_hex=([BitConverter]::ToString([byte[]]$landingImageBytes[$landingFileOffset..($landingFileOffset+23)])).Replace('-','').ToLowerInvariant()
        landing_call_offset=[int]$landingRecord.landing_call_offset
        landing_call_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$landingRecord.landing_call_offset)))
        selected_scope_index=[int]$landingRecord.selected_scope_index
        selected_catch_symbol=[string]$landingRecord.selected_catch_symbol
        selected_catch_function_id=[string]$landingRecord.selected_catch_function_id
        selected_catch_begin_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$catchRow.code_start_offset)))
        selected_catch_end_rva=('0x{0:X8}' -f ([UInt32](0x1000+[int]$catchRow.code_end_offset)))
        normal_epilogue_offset=[int]$landingRecord.normal_epilogue_offset
        branch_around_target_offset=[int]$landingRecord.normal_epilogue_offset
        landing_exit_target_offset=$landingExitTarget
        expected_body_rsp_mod16=$bodyRspMod16; call_stack_allocation_bytes=[int]$landingRecord.call_stack_allocation_bytes
        callsite_pre_call_rsp_mod16=0; cleanup_overlap_rejected=$true
        api_invocation_enabled=$false; api_executed=$false; context_modified=$false; transfer_performed=$false
        catch_code_executed=$false; cleanup_executed=$false; exception_object_lifecycle_enabled=$false
        cpuid_executed=$false; xgetbv_executed=$false
        result='PASS_C322A_STATIC_LANDING_CONTRACT'
    }
    [IO.File]::WriteAllText($outputFullPath + '.native-seh-landing-contract.json',($landingReport|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
}
} catch {
    foreach ($failedOutput in @($outputFullPath, $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath, ($outputFullPath + '.native-seh-landing-contract.json'))) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("C3.2.2-A landing-contract finalization failed closed: {0}" -f $_.Exception.Message)
}

$outputLabel = if ($script:OutputKind -eq "DynamicLibrary") { "DLL" } else { "executable" }
Write-Host "Created native x64 PE32+ ${outputLabel}: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
if ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehCatchTransferImportTestEnabled) { Write-Host 'Sections: .text, .rdata, .idata (C3.0 opt-in writable IAT), .reloc, .edata, .pdata, .xdata; KERNEL32.dll!RaiseException + KERNEL32.dll!RtlUnwindEx imports; API not executed.' }
elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:NativeSehRaiseExceptionTestEnabled) { Write-Host 'Sections: .text, .rdata, .idata (opt-in writable IAT), .reloc, .edata, .pdata, .xdata; one KERNEL32.dll!RaiseException import.' }
elseif ($script:OutputKind -eq 'DynamicLibrary') { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .edata, .pdata, .xdata; explicit exports; no OS imports.' }
else { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll' }
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
