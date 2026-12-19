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
    [switch] $EnableA4BCallBoundaryProbe,
    [switch] $EnableNativeBufferGuardTestIntrinsics,
    [switch] $C5BorrowAstOnly,
    [switch] $Tri02bStructAstOnly,
    [switch] $Tri02cComAstOnly,
    [switch] $EnableTri02cComVtableLowering,
    [switch] $EnableTri02cC4RuntimeProbe,
    [switch] $EnableC5NativeMemoryProbe,
    [string] $UnwindHandlerMapPath = '',
    [string] $UnwindScopeMapPath = '',
    [string] $NativeScratchContractPath = '',
    [string] $NativeTempContractPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:Win64AbiModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64Abi.psm1'))
if (-not (Test-Path -LiteralPath $script:Win64AbiModulePath -PathType Leaf)) { throw 'Required Sharnou Win64 ABI module is missing.' }
Import-Module -Name $script:Win64AbiModulePath -Force -ErrorAction Stop
$script:Win64StructLayoutsModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64StructLayouts.psm1'))
if (-not (Test-Path -LiteralPath $script:Win64StructLayoutsModulePath -PathType Leaf)) { throw 'Required TRI-0.2B Win64 structure-layout registry module is missing.' }
Import-Module -Name $script:Win64StructLayoutsModulePath -Force -ErrorAction Stop
$script:Win64ComContractsModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64ComContracts.psm1'))
if (-not (Test-Path -LiteralPath $script:Win64ComContractsModulePath -PathType Leaf)) { throw 'Required TRI-0.2A COM contract module is missing.' }
Import-Module -Name $script:Win64ComContractsModulePath -Force -ErrorAction Stop
$script:Win64ComSemanticsModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64ComSemantics.psm1'))
if (-not (Test-Path -LiteralPath $script:Win64ComSemanticsModulePath -PathType Leaf)) { throw 'Required TRI-0.2C COM semantics module is missing.' }
Import-Module -Name $script:Win64ComSemanticsModulePath -Force -ErrorAction Stop
$script:NativeTypeIdentityModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeTypeIdentity.psm1'))
if (-not (Test-Path -LiteralPath $script:NativeTypeIdentityModulePath -PathType Leaf)) { throw 'Required Sharnou native type-identity module is missing.' }
$script:NativeBufferLayoutModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferLayout.psm1'))
if (-not (Test-Path -LiteralPath $script:NativeBufferLayoutModulePath -PathType Leaf)) { throw 'Required Sharnou NativeBuffer frame-layout planner is missing.' }
Import-Module -Name $script:NativeBufferLayoutModulePath -Force -ErrorAction Stop
$script:NativeBufferObjectModelModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferObjectModel.psm1'))
if (-not (Test-Path -LiteralPath $script:NativeBufferObjectModelModulePath -PathType Leaf)) { throw 'Required Sharnou NativeBuffer local-object model module is missing.' }
# Load the object-model subsystem first: it imports C1/C2 identities as a
# private dependency. Re-import the same pinned identity module afterwards so
# Stage0's direct registry lookup remains visible in the compiler script scope.
Import-Module -Name $script:NativeBufferObjectModelModulePath -Force -ErrorAction Stop
$script:NativeMemoryBorrowModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeMemoryBorrow.psm1'))
if (-not (Test-Path -LiteralPath $script:NativeMemoryBorrowModulePath -PathType Leaf)) { throw 'Required C5 native-memory borrow contract module is missing.' }
Import-Module -Name $script:NativeMemoryBorrowModulePath -Force -ErrorAction Stop
Import-Module -Name $script:NativeTypeIdentityModulePath -Force -ErrorAction Stop
$script:NativeTypeRegistry = $null
$script:NativeMemoryBorrowRegistry = $null
$script:NativeMemoryBorrowAliases = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$script:NativeMemoryBorrowCalls = [System.Collections.Generic.List[object]]::new()
$script:NativeMemoryBorrowImportEntries = [System.Collections.Generic.List[object]]::new()
$script:NativeMemoryBorrowImportBySymbol = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
$script:C5BorrowImportsActive = $false
$script:C5BorrowCallsiteRecords = [System.Collections.Generic.List[object]]::new()
$script:NextLexicalScopeId = 1
$script:ScopeStack = [System.Collections.Generic.List[int]]::new()
$script:ScopeParents = [System.Collections.Generic.Dictionary[int,int]]::new()
$script:NextSourceSymbolId = 1

$script:NativeSehPersonalityEnabled = [bool]$EnableNativeSehPersonality
$script:A4BCallBoundaryProbeEnabled = [bool]$EnableA4BCallBoundaryProbe
$script:NativeBufferGuardTestIntrinsicsEnabled = [bool]$EnableNativeBufferGuardTestIntrinsics
$script:Tri02bStructAstOnlyEnabled = [bool]$Tri02bStructAstOnly
$script:Tri02cComAstOnlyEnabled = [bool]$Tri02cComAstOnly
$script:Tri02cComVtableLoweringEnabled = [bool]$EnableTri02cComVtableLowering
$script:C4RuntimeProbeEnabled = [bool]$EnableTri02cC4RuntimeProbe
$script:AllowVoidC4IntrinsicExpression = $false
if ($script:Tri02cComAstOnlyEnabled -and $script:Tri02cComVtableLoweringEnabled) { throw '-Tri02cComAstOnly and -EnableTri02cComVtableLowering are mutually exclusive.' }
if ($script:C4RuntimeProbeEnabled) {
    if (-not $script:Tri02cComVtableLoweringEnabled -or $script:Tri02cComAstOnlyEnabled) {
        throw '-EnableTri02cC4RuntimeProbe requires -EnableTri02cComVtableLowering and rejects -Tri02cComAstOnly.'
    }
    if ($OutputKind -ne 'Executable') { throw 'C4 runtime-probe lowering is supported only for Executable output.' }
    if ($EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableC5NativeMemoryProbe -or $C5BorrowAstOnly -or
        $EnableNativeBufferGuardTestIntrinsics -or $EnableInternalAbiTestIntrinsics -or $Tri02bStructAstOnly) {
        throw 'C4 runtime-probe mode is an isolated executable profile and cannot be combined with unrelated compiler qualification profiles.'
    }
}
$script:C5NativeMemoryProbeEnabled = [bool]$EnableC5NativeMemoryProbe
$script:C5NativeMemoryProbeDefinitions = @()
$script:NativeBufferGuardProfile = [pscustomobject][ordered]@{
    schema='sharnou.native-buffer-guard-profile.v1'
    contract_version=1
    guard_bytes=16
    leading_words=@('D15EA5E0BADC0FF1','4C45414447554152')
    trailing_words=@('A8F0C3D2496E1B75','545241494C475541')
    leading_failure_exit_code=196
    trailing_failure_exit_code=197
    failure_api='KERNEL32!ExitProcess'
    payload_zero_initialized=$true
    payload_user_access_enabled=$false
}
$script:NativeSehLeafDefinitions = @()
$script:A4BProbeDefinitions = @()
if ($script:NativeSehPersonalityEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableNativeSehPersonality is supported only with -OutputKind DynamicLibrary.' }
    $nativeSehModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B4C1NativePersonality.ps1'))
    if (-not (Test-Path -LiteralPath $nativeSehModule -PathType Leaf)) { throw "NC.3B.4C.1 native personality module is missing: $nativeSehModule" }
    . $nativeSehModule
    $script:NativeSehLeafDefinitions = @(Get-NC3B4C1NativeLeafExports)
}
if ($script:A4BCallBoundaryProbeEnabled -and $OutputKind -eq 'DynamicLibrary') {
    $a4bProbeModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'A4BWin64CallBoundaryProbe.ps1'))
    if (-not (Test-Path -LiteralPath $a4bProbeModule -PathType Leaf)) { throw "A4-B native probe module is missing: $a4bProbeModule" }
    . $a4bProbeModule
    $script:A4BProbeDefinitions = @(Get-A4BWin64CallBoundaryProbeExports)
}
if ($script:C5NativeMemoryProbeEnabled) {
    if ($OutputKind -ne 'DynamicLibrary') { throw '-EnableC5NativeMemoryProbe is supported only with -OutputKind DynamicLibrary.' }
    if ($script:NativeSehPersonalityEnabled -or $script:A4BCallBoundaryProbeEnabled) { throw 'C5.4 native-memory probe output is mutually exclusive with the SEH and A4-B native leaf profiles.' }
    $c5ProbeModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'A4C5NativeMemoryProbe.ps1'))
    if (-not (Test-Path -LiteralPath $c5ProbeModule -PathType Leaf)) { throw "C5.4 native-memory probe leaf module is missing: $c5ProbeModule" }
    . $c5ProbeModule
    $script:C5NativeMemoryProbeDefinitions = @(Get-A4C5NativeMemoryProbeExports)
    $expectedC5ProbeNames = @(
        'SharnouProbeReadU8Span',
        'SharnouProbeWriteU8Span',
        'SharnouProbeTransformI32Span',
        'SharnouProbeCopyU8Pair',
        'SharnouProbeMergeThreeBuffers',
        'SharnouProbeReadU8Single',
        'SharnouProbeReadWriteI32Single'
    )
    $actualC5ProbeNames = @($script:C5NativeMemoryProbeDefinitions | ForEach-Object { [string]$_.symbol } | Sort-Object -CaseSensitive)
    $expectedC5ProbeNames = @($expectedC5ProbeNames | Sort-Object -CaseSensitive)
    if ($script:C5NativeMemoryProbeDefinitions.Count -ne 7 -or ($actualC5ProbeNames -join '|') -cne ($expectedC5ProbeNames -join '|')) {
        throw 'C5.4 native leaf profile must contain exactly the seven registered probe symbols.'
    }
}
$script:NativeLeafDefinitions = @($script:NativeSehLeafDefinitions) + @($script:A4BProbeDefinitions) + @($script:C5NativeMemoryProbeDefinitions)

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
            while ($i -lt $Text.Length -and [char]::IsDigit($Text[$i])) { if ([int]$Text[$i] -gt 127) { Throw-SourceError -Line $line -Column $column -Message 'Numeric literals must use ASCII decimal digits.' }; $i++; $column++ }
            $isFloat = $false
            if($i -lt $Text.Length -and $Text[$i] -eq '.' -and ($i+1) -lt $Text.Length -and [char]::IsDigit($Text[$i+1])){
                $isFloat=$true;$i++;$column++
                while($i -lt $Text.Length -and [char]::IsDigit($Text[$i])){$i++;$column++}
            }
            $numberText = $Text.Substring($start, $i - $start)
            Add-Token -Kind $(if($isFloat){'Float'}else{'Integer'}) -Text $numberText -Value $numberText -Line $line -Column $startColumn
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
        if ('+-*/=();{},<>&.'.Contains([string]$ch)) {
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
    param([string] $Kind, [string] $Type, [object] $Value = $null, [string] $Name = '', [int] $Slot = -1, [string] $Operator = '', [object] $Left = $null, [object] $Right = $null, [object] $Operand = $null, [object[]] $Arguments = @(), [object[]] $Statements = @(), [string] $Builtin = '', [object] $Signature = $null, [int] $Line = 1, [int] $Column = 1, [object]$TypeDescriptor = $null)
    if ($null -eq $TypeDescriptor -and $null -ne $script:NativeTypeRegistry -and $script:NativeTypeRegistry.Identities.ContainsKey($Type)) {
        $TypeDescriptor = Get-SharnouNativeTypeIdentity -Registry $script:NativeTypeRegistry -TypeName $Type
    }
    if ($null -ne $TypeDescriptor -and $null -ne $script:NativeTypeUsageRecords) {
        $script:NativeTypeUsageRecords.Add([pscustomobject][ordered]@{
            node_kind = $Kind
            source_type = $Type
            canonical_type = [string]$TypeDescriptor.CanonicalType
            type_kind = [string]$TypeDescriptor.Kind
            abi_class = [string]$TypeDescriptor.AbiClass
            width_bits = [int]$TypeDescriptor.WidthBits
            is_os_handle = [bool]$TypeDescriptor.IsOsHandle
            pass_by_value = [bool]$TypeDescriptor.PassByValue
            local_only = [bool]$TypeDescriptor.LocalOnly
            line = [int]$Line
            column = [int]$Column
        })
    }
    return [pscustomobject]@{ Kind = $Kind; Type = $Type; TypeDescriptor = $TypeDescriptor; Value = $Value; Name = $Name; Slot = $Slot; Operator = $Operator; Left = $Left; Right = $Right; Operand = $Operand; Arguments = $Arguments; Statements = $Statements; Builtin = $Builtin; Signature = $Signature; File = [string]$script:SourceDisplay; Line = $Line; Column = $Column }
}
function New-Statement {
    param([string] $Kind, [string] $Name = '', [string] $Type = '', [int] $Slot = -1, [object] $Expression = $null, [object[]] $Statements = @(), [object[]] $ElseStatements = @(), [int] $Line = 1, [int] $Column = 1, [int]$SymbolId = -1)
    return [pscustomobject]@{ Kind = $Kind; Name = $Name; Type = $Type; Slot = $Slot; SymbolId=$SymbolId; Expression = $Expression; Statements = $Statements; ElseStatements = $ElseStatements; File = [string]$script:SourceDisplay; Line = $Line; Column = $Column }
}
function New-IntegerNode { param([long] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'Integer' -Type 'Integer' -Value $Value -Line $Line -Column $Column) }
function New-FloatNode { param([single]$Value,[int]$Line,[int]$Column) return (New-AstNode -Kind 'Float' -Type 'Float' -Value $Value -Line $Line -Column $Column) }
function New-StringNode { param([string] $Value, [int] $Line, [int] $Column) return (New-AstNode -Kind 'String' -Type 'String' -Value $Value -Line $Line -Column $Column) }
function Push-Scope {
    $scopeId = [int]$script:NextLexicalScopeId
    $script:NextLexicalScopeId++
    $parentId = -1
    if ($script:ScopeStack.Count -gt 0) { $parentId = [int]$script:ScopeStack[$script:ScopeStack.Count - 1] }
    $script:ScopeParents.Add($scopeId,$parentId)
    $script:ScopeStack.Add($scopeId)
    $script:Scopes.Add([System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal))
}
function Pop-Scope {
    if ($script:Scopes.Count -le 0 -or $script:ScopeStack.Count -ne $script:Scopes.Count) { throw 'Internal lexical scope underflow or identity-stack mismatch.' }
    $script:Scopes.RemoveAt($script:Scopes.Count - 1)
    $script:ScopeStack.RemoveAt($script:ScopeStack.Count - 1)
}
function Get-CurrentLexicalScopeId {
    if ($script:ScopeStack.Count -le 0) { throw 'Internal parser error: no active lexical scope identity.' }
    return [int]$script:ScopeStack[$script:ScopeStack.Count - 1]
}
function Test-LexicalScopeDescendantOrSame {
    param([int]$ScopeId,[int]$AncestorScopeId)
    $cursor = [int]$ScopeId
    while ($cursor -ge 0) {
        if ($cursor -eq $AncestorScopeId) { return $true }
        if (-not $script:ScopeParents.ContainsKey($cursor)) { return $false }
        $cursor = [int]$script:ScopeParents[$cursor]
    }
    return $false
}
function Assert-PointerExpressionUse {
    param([object]$Expression,[int]$UseScopeId,[string]$UseFunctionId)
    if ($Expression.Type -notin @('NativePointer<U8>','NativePointer<I32>')) { return }
    $origin = [string]$Expression.Provenance
    if ($origin -ceq 'compiler_static_data') { return }
    if ([string]$Expression.PointeeOwnerFunctionId -cne $UseFunctionId -or [string]$Expression.FrameId -cne $UseFunctionId) {
        Throw-SourceError -Line $Expression.Line -Column $Expression.Column -Message 'Native pointer provenance belongs to a different function frame and cannot be borrowed here.'
    }
    if ($origin -notin @('compiler_local','borrowed_parameter')) {
        Throw-SourceError -Line $Expression.Line -Column $Expression.Column -Message 'Native pointer has no compiler-verified provenance or lexical borrow lifetime.'
    }
    $pointeeScope = [int]$Expression.PointeeOwnerScopeId
    if (-not (Test-LexicalScopeDescendantOrSame -ScopeId $UseScopeId -AncestorScopeId $pointeeScope)) {
        Throw-SourceError -Line $Expression.Line -Column $Expression.Column -Message 'Native pointer use would outlive the lexical scope of its pointee.'
    }
}
function Assert-PointerExpressionFitsDestination {
    param([object]$Expression,[object]$Destination)
    if ($Expression.Type -notin @('NativePointer<U8>','NativePointer<I32>')) { return }
    Assert-PointerExpressionUse -Expression $Expression -UseScopeId ([int]$Destination.OwnerScopeId) -UseFunctionId ([string]$Destination.OwnerFunctionId)
    if ([string]$Expression.Provenance -ceq 'compiler_local' -and [int]$Destination.OwnerScopeId -ne [int]$Expression.PointeeOwnerScopeId -and
        -not (Test-LexicalScopeDescendantOrSame -ScopeId ([int]$Destination.OwnerScopeId) -AncestorScopeId ([int]$Expression.PointeeOwnerScopeId))) {
        Throw-SourceError -Line $Expression.Line -Column $Expression.Column -Message 'Pointer assignment would let the pointer outlive the lexical scope of its pointee.'
    }
}
function Set-PointerSymbolOrigin {
    param([object]$Symbol,[object]$Expression)
    if ($Expression.Type -notin @('NativePointer<U8>','NativePointer<I32>')) { return }
    Assert-PointerExpressionFitsDestination -Expression $Expression -Destination $Symbol
    $Symbol.PointerProvenance = [string]$Expression.Provenance
    $Symbol.PointeeSymbolId = [int]$Expression.PointeeSymbolId
    $Symbol.PointeeOwnerScopeId = [int]$Expression.PointeeOwnerScopeId
    $Symbol.PointeeOwnerFunctionId = [string]$Expression.PointeeOwnerFunctionId
    $Symbol.PointeeFrameId = [string]$Expression.FrameId
    $Symbol.PointeeSlot = [int]$Expression.PointeeSlot
    $Symbol.StaticDataValue = [string]$Expression.StaticDataValue
}
function Find-Variable {
    param([string] $Name)
    for ($i = $script:Scopes.Count - 1; $i -ge 0; $i--) { if ($script:Scopes[$i].ContainsKey($Name)) { return $script:Scopes[$i][$Name] } }
    return $null
}
function Declare-Variable {
    param([string] $Name, [string] $Type, [int] $Line, [int] $Column, [ValidateSet('local','borrowed_parameter')][string]$Origin = 'local')
    if ($script:Scopes.Count -eq 0) { throw 'Internal parser error: no active lexical scope.' }
    $scope = $script:Scopes[$script:Scopes.Count - 1]
    if ($scope.ContainsKey($Name)) { Throw-SourceError -Line $Line -Column $Column -Message ("Variable '{0}' is already declared in this scope." -f $Name) }
    $slot = [int]$script:ActiveContext.SlotCount
    $typeDescriptor = $null
    if ($null -ne $script:NativeTypeRegistry -and $script:NativeTypeRegistry.Identities.ContainsKey($Type)) {
        $typeDescriptor = Get-SharnouNativeTypeIdentity -Registry $script:NativeTypeRegistry -TypeName $Type
    }
    $structLayoutDescriptor = $null
    if (Test-SharnouNativeStructRefSourceType -TypeName $Type) {
        $structLayoutDescriptor = Resolve-NativeStructRefSourceDescriptor -TypeName $Type -Line $Line -Column $Column
    } elseif(Test-SharnouNativeStructSourceType -TypeName $Type){
        $structLayoutDescriptor = Resolve-NativeStructSourceDescriptor -TypeName $Type -Line $Line -Column $Column
    }
    $ownerScopeId = Get-CurrentLexicalScopeId
    $ownerFunctionId = [string]$script:ActiveContext.FunctionId
    $isPointer = $Type -in @('NativePointer<U8>','NativePointer<I32>')
    $pointerOrigin = if ($isPointer -and $Origin -ceq 'borrowed_parameter') { 'borrowed_parameter' } else { '' }
    $symbolId = [int]$script:NextSourceSymbolId
    $symbol = [pscustomobject]@{
        Name=$Name; Type=$Type; TypeDescriptor=$typeDescriptor; NativeStructLayoutDescriptor=$structLayoutDescriptor; Slot=$slot
        SymbolId=$symbolId
        OwnerScopeId=$ownerScopeId; OwnerFunctionId=$ownerFunctionId; FrameId=$ownerFunctionId
        StorageKind='StackLocal'
        PointerProvenance=$pointerOrigin; PointeeSymbolId=-1
        PointeeOwnerScopeId=$(if ($pointerOrigin -ceq 'borrowed_parameter') { $ownerScopeId } else { -1 })
        PointeeOwnerFunctionId=$(if ($pointerOrigin -ceq 'borrowed_parameter') { $ownerFunctionId } else { '' })
        PointeeFrameId=$(if ($pointerOrigin -ceq 'borrowed_parameter') { $ownerFunctionId } else { '' })
        PointeeSlot=-1; StaticDataValue=''
    }
    $script:NextSourceSymbolId++
    if ($null -ne $structLayoutDescriptor -and (Test-SharnouNativeStructRefSourceType -TypeName $Type) -and $Origin -ceq 'borrowed_parameter') {
        $script:NativeStructRefUsageRecords.Add([pscustomobject][ordered]@{
            symbol_id=$symbolId
            symbol=$Name
            function_id=$ownerFunctionId
            scope_id=$ownerScopeId
            binding_kind='parameter'
            source_type=$Type
            target_struct=[string]$structLayoutDescriptor.Name
            size_bytes=[int]$structLayoutDescriptor.SizeBytes
            alignment_bytes=[int]$structLayoutDescriptor.AlignmentBytes
            pointer_only_abi=[bool]$structLayoutDescriptor.PointerOnlyAbi
            by_value_allowed=[bool]$structLayoutDescriptor.ByValueAllowed
            line=[int]$Line
            column=[int]$Column
        })
    }
    $comTypeMatch = [regex]::Match([string]$Type, '^(ComRef|ComOut|RegisteredIID|ComRefArray)<([A-Za-z_][A-Za-z0-9_]*)>$')
    if ($comTypeMatch.Success) {
        $comKind = [string]$comTypeMatch.Groups[1].Value
        $comInterface = [string]$comTypeMatch.Groups[2].Value
        if (-not $script:ComInterfaceMap.ContainsKey($comInterface)) {
            Throw-SourceError -Line $Line -Column $Column -Message ("COM type '{0}' is not in the frozen registry." -f $Type)
        }
        $initialState = switch -CaseSensitive ($comKind) {
            'ComRef' { 'borrowed' }
            'ComRefArray' { 'borrowed' }
            'ComOut' { 'borrowed_output_cell' }
            'RegisteredIID' { 'borrowed_registered_iid' }
        }
        $script:ComTypeUsageRecords.Add([pscustomobject][ordered]@{
            symbol_id = $symbolId
            symbol = $Name
            source_type = $Type
            wrapper_kind = $comKind
            interface = $comInterface
            function_id = $ownerFunctionId
            scope_id = $ownerScopeId
            binding_kind = 'parameter'
            initial_state = $initialState
            pointer_width_bytes = 8
            pointer_only_abi = $true
            cell_size_bytes = $(if ($comKind -ceq 'ComOut') { 8 } else { 0 })
            cell_alignment_bytes = $(if ($comKind -ceq 'ComOut') { 8 } else { 0 })
            required_initial_value = $(if ($comKind -ceq 'ComOut') { 'null' } else { '' })
            releasable = $false
            line = $Line
            column = $Column
        })
    }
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
        if (-not $parsed -or $number -gt [long][UInt32]::MaxValue) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Integer literal is outside the supported 32-bit immediate range.' }
        return (New-IntegerNode -Value $number -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'Float') {
        Move-NextToken | Out-Null
        $single=[single]0
        try{$single=[single]::Parse([string]$token.Text,[System.Globalization.CultureInfo]::InvariantCulture)}catch{Throw-SourceError -Line $token.Line -Column $token.Column -Message 'FLOAT literal is outside the IEEE-754 binary32 range.'}
        if([single]::IsNaN($single)-or[single]::IsInfinity($single)){Throw-SourceError -Line $token.Line -Column $token.Column -Message 'FLOAT literal must be finite IEEE-754 binary32.'}
        return (New-FloatNode -Value $single -Line $token.Line -Column $token.Column)
    }
    if ($token.Kind -eq 'String') { Move-NextToken | Out-Null; return (New-StringNode -Value ([string]$token.Value) -Line $token.Line -Column $token.Column) }
    if ($token.Kind -eq 'Identifier') {
        Move-NextToken | Out-Null
        $name = [string]$token.Text
        if($name -in @('com_out','registered_iid','com_call') -or (($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled) -and (Test-CurrentText '.'))) {
            $comNode=Try-Parse-SharnouC1ComPrimary -Name $name -Token $token
            if($null -ne $comNode){return $comNode}
        }
        $c4TypeArgument = ''
        if ($script:C4RuntimeProbeEnabled -and $name -in @('c4_probe_view','c4_probe_set_hresult_mode')) {
            $c4TypeArgument = Read-SharnouC4InterfaceTypeArgument -IntrinsicName $name -Token $token
        }
        if($name -ceq 'NativeStruct'){
            $null=Expect-Text -Text '<' -Description "'<' after NativeStruct"
            $structToken=Get-CurrentToken
            if($structToken.Kind -ne 'Identifier'){Throw-SourceError -Line $structToken.Line -Column $structToken.Column -Message 'NativeStruct<T> requires a registered structure identity.'}
            $structName=[string]$structToken.Text;Move-NextToken|Out-Null
            $null=Expect-Text -Text '>' -Description "'>' after NativeStruct identity"
            $null=Expect-Text -Text '(' -Description "'(' after NativeStruct type"
            $null=Expect-Text -Text ')' -Description "')' after NativeStruct constructor; no arguments are permitted"
            $descriptor=Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $structName
            if(-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed){Throw-SourceError -Line $structToken.Line -Column $structToken.Column -Message 'NativeStruct storage requires the pointer-only ABI layout contract.'}
            $node=New-AstNode -Kind 'NativeStructCreate' -Type "NativeStruct<$structName>" -Line $token.Line -Column $token.Column
            $node|Add-Member -NotePropertyName NativeStructLayoutDescriptor -NotePropertyValue $descriptor
            return $node
        }
        if ($name -ceq 'null') {
            if (-not (Test-CurrentText '<')) {
                Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Typed null requires the explicit form null<NativePointer<U8>> or null<NativePointer<I32>>.'
            }
            Move-NextToken | Out-Null
            $typeIndex = [ref]$script:TokenIndex
            $nullType = Read-FunctionParameterTypeFromTokenArray -Tokens $script:Tokens -Index $typeIndex
            if ($nullType -notin @('NativePointer<U8>','NativePointer<I32>')) {
                Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Typed null supports only NativePointer<U8> or NativePointer<I32>.'
            }
            $script:TokenIndex = [int]$typeIndex.Value
            $nullClose = Get-CurrentToken
            if (-not (Test-CurrentText '>')) {
                Throw-SourceError -Line $nullClose.Line -Column $nullClose.Column -Message 'Expected > after typed null pointer identity.'
            }
            Move-NextToken | Out-Null
            return (New-AstNode -Kind 'NullPointer' -Type $nullType -Line $token.Line -Column $token.Column)
        }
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
            $isNativeMemoryBorrow = $false
            if ($script:NativeMemoryBorrowAliases.ContainsKey($name)) {
                $target = $script:NativeMemoryBorrowAliases[$name]
                $isBuiltin = $true
                $isNativeMemoryBorrow = $true
            } elseif ($script:Functions.ContainsKey($name)) { $target = $script:Functions[$name] }
            elseif ($script:Builtins.ContainsKey($name)) { $target = $script:Builtins[$name]; $isBuiltin = $true }
            elseif ($name.StartsWith('native_memory_borrow_',[System.StringComparison]::Ordinal) -or $name.StartsWith('native_memory_probe_',[System.StringComparison]::Ordinal)) {
                Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Unregistered compiler-owned native-memory borrow alias '{0}'." -f $name)
            } else { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined function or standard-library intrinsic '{0}'." -f $name) }
            if ($isNativeMemoryBorrow) {
                $expectedParameters = @($target.SourceParameters | ForEach-Object { [string]$_.type })
                if ($script:OutputKind -ne 'Executable') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'C5 borrow calls are admitted only in executable caller source; DLL export integration is excluded.' }
            } elseif ($isBuiltin) {
                $expectedParameters = @($target.ParameterTypes)
                if ($script:C4RuntimeProbeEnabled -and [string]$target.Builtin -ceq 'C4Intrinsic' -and [string]$target.C4IntrinsicId -ceq 'C4I003') {
                    if ([string]::IsNullOrWhiteSpace($c4TypeArgument)) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'c4_probe_set_hresult_mode requires an explicit <ComInterface> type argument.' }
                    $expectedParameters = @("ComRef<$c4TypeArgument>",'Integer')
                }
            }
            else { $expectedParameters = @($target.Parameters | ForEach-Object { [string]$_.Type }) }
            $isGuardTestIntrinsic = (-not $isNativeMemoryBorrow) -and $isBuiltin -and ([string]$target.Builtin -in @('NativeBufferGuardCorruptLeading','NativeBufferGuardCorruptTrailing'))
            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function '{0}' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            if ($script:C4RuntimeProbeEnabled -and $isBuiltin -and [string]$target.Builtin -ceq 'C4Intrinsic' -and [string]$target.C4IntrinsicId -ceq 'C4I004') {
                $fixtureConstant = Get-ConstantValue -Node $callArguments[0]
                if (-not $fixtureConstant.Known -or $fixtureConstant.Type -cne 'Integer' -or [long]$fixtureConstant.Value -lt 0 -or [long]$fixtureConstant.Value -gt 2) {
                    Throw-SourceError -Line $callArguments[0].Line -Column $callArguments[0].Column -Message 'c4_probe_fixture_ptr fixture ID must be the compile-time constant 0, 1, or 2.'
                }
            }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {
                if ($isGuardTestIntrinsic) {
                    $arg = $callArguments[$argIndex]
                    if (-not $script:NativeBufferGuardTestIntrinsicsEnabled -or $arg.Kind -cne 'Variable' -or -not ([string]$arg.Type).StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal) -or [int]$arg.SymbolId -le 0) {
                        Throw-SourceError -Line $arg.Line -Column $arg.Column -Message 'Guard corruption test intrinsic requires an explicitly enabled, direct compiler-owned NativeBuffer local variable.'
                    }
                } elseif ($callArguments[$argIndex].Type -ne $expectedParameters[$argIndex]) {
                    $actual=$callArguments[$argIndex]
                    $expected=[string]$expectedParameters[$argIndex]
                    $expectedMatch=[regex]::Match($expected,'^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$')
                    $actualMatch=[regex]::Match([string]$actual.Type,'^NativeStruct<([A-Za-z_][A-Za-z0-9_]*)>$')
                    $sameStruct=($expectedMatch.Success -and $actualMatch.Success -and $expectedMatch.Groups[1].Value -ceq $actualMatch.Groups[1].Value)
                    if(-not ($sameStruct -and $actual.Kind -ceq 'Variable' -and [int]$actual.SymbolId -gt 0)){
                        Throw-SourceError -Line $actual.Line -Column $actual.Column -Message ("Argument {0} of '{1}' must be {2}, not {3}; only a direct same-layout NativeStruct<T> local may bind to NativeStructRef<T>." -f ($argIndex + 1), $name, $expected, $actual.Type)
                    }
                }
                if ($isNativeMemoryBorrow -and $callArguments[$argIndex].Kind -cne 'Variable') {
                    Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("C5 borrow argument {0} of '{1}' must be one direct variable; computed expressions and separate pointer/length values are prohibited." -f ($argIndex + 1), $name)
                }
            }
            $builtinName = ''
            $returnType = 'Integer'
            $callSignature = $null
            if ($isNativeMemoryBorrow) {
                # Preserve the accepted C4 NativeImport scratch/temp accounting without activating an IAT import.
                $builtinName = 'NativeImport'
                $callParameters = [System.Collections.Generic.List[object]]::new()
                foreach ($sourceParameter in @($target.SourceParameters)) {
                    $callParameters.Add([pscustomobject]@{ Type=[string]$sourceParameter.type; CanonicalType=[string]$sourceParameter.type; Nullable=$false; Ordinal=[int]$callParameters.Count })
                }
                $callSignature = [pscustomobject]@{ Module=[string]$target.Module; Symbol=[string]$target.Symbol; Alias=[string]$target.Alias; Parameters=$callParameters.ToArray(); ReturnType='DWORD'; ExecutionStatus='C5_BORROW_CONTRACT' }
            } elseif ($isBuiltin) {
                $builtinName = [string]$target.Builtin
                $returnType = [string]$target.ReturnType
                if ($builtinName -eq 'NativeImport') { $callSignature = $target.Signature }
            }
            $nativeBufferElementType = ''
            $nativeBufferAccess = ''
            $nativeBufferCapacity = -1
            if ($isBuiltin -and $builtinName -ceq 'NativeBufferCreate') {
                if ($callArguments.Count -ne 1) {
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'NativeBuffer constructor requires exactly one capacity argument.'
                }
                $nativeBufferElementType = [string]$target.BufferElementType
                $nativeBufferAccess = [string]$target.BufferAccess
                $elementWidth = switch -CaseSensitive ($nativeBufferElementType) { 'U8' { 1 } 'I32' { 4 } default { 0 } }
                if ($elementWidth -eq 0 -or $nativeBufferAccess -cnotin @('read_only','write_only','read_write')) {
                    Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Compiler-owned NativeBuffer constructor metadata is invalid.'
                }
                $capacityConstant = Get-ConstantValue -Node $callArguments[0]
                if (-not $capacityConstant.Known -or $capacityConstant.Type -cne 'Integer') {
                    Throw-SourceError -Line $callArguments[0].Line -Column $callArguments[0].Column -Message 'NativeBuffer capacity must be a compile-time integer constant expression.'
                }
                $capacityValue = [long]$capacityConstant.Value
                if ($capacityValue -lt 1 -or $capacityValue -gt 4096) {
                    Throw-SourceError -Line $callArguments[0].Line -Column $callArguments[0].Column -Message 'NativeBuffer capacity must be within the closed v1 range 1..4096 bytes.'
                }
                if (($capacityValue % $elementWidth) -ne 0) {
                    Throw-SourceError -Line $callArguments[0].Line -Column $callArguments[0].Column -Message 'NativeBuffer capacity must be divisible by its element width.'
                }
                $nativeBufferCapacity = [int]$capacityValue
                $returnType = "NativeBuffer<$nativeBufferElementType>"
            }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {
                $argument = $callArguments[$argIndex]
                if ($argument.Kind -eq 'NullPointer') {
                    $parameter = $null
                    if ($isBuiltin -and $builtinName -eq 'NativeImport' -and $null -ne $callSignature -and $argIndex -lt @($callSignature.Parameters).Count) {
                        $parameter = $callSignature.Parameters[$argIndex]
                    }
                    if ($null -eq $parameter -or $null -eq $parameter.PSObject.Properties['Nullable'] -or -not [bool]$parameter.Nullable) {
                        Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'Typed null is permitted only for a registered native-import parameter explicitly marked nullable.'
                    }
                } elseif ($argument.Type -in @('NativePointer<U8>','NativePointer<I32>')) {
                    Assert-PointerExpressionUse -Expression $argument -UseScopeId (Get-CurrentLexicalScopeId) -UseFunctionId ([string]$script:ActiveContext.FunctionId)
                }
            }
            if ($script:C4RuntimeProbeEnabled -and $isBuiltin -and [string]$target.Builtin -ceq 'C4Intrinsic') {
                switch ([string]$target.C4IntrinsicId) {
                    'C4I002' { $returnType = "ComRef<$c4TypeArgument>" }
                    'C4I003' { $returnType = 'Void' }
                    'C4I005' { $returnType = 'NativeStructRef<C4_TRACE_HEADER_V1>' }
                    'C4I006' { $returnType = 'NativeStructRef<C4_DIAG_COUNTERS_V1>' }
                }
            }
            if ($returnType -eq 'Void' -and -not ($script:C4RuntimeProbeEnabled -and $builtinName -ceq 'C4Intrinsic' -and $script:AllowVoidC4IntrinsicExpression)) {
                Throw-SourceError -Line $token.Line -Column $token.Column -Message "Void function '$name' cannot be used as a value expression."
            }
            $callNode = New-AstNode -Kind 'Call' -Type $returnType -Name $name -Builtin $builtinName -Signature $callSignature -Arguments ($callArguments.ToArray()) -Line $token.Line -Column $token.Column
            if ($script:C4RuntimeProbeEnabled -and $isBuiltin -and [string]$target.Builtin -ceq 'C4Intrinsic') {
                $callNode | Add-Member -NotePropertyName C4IntrinsicId -NotePropertyValue ([string]$target.C4IntrinsicId)
                if ($target.C4IntrinsicId -in @('C4I002','C4I003')) {
                    $callNode | Add-Member -NotePropertyName C4TypeArgument -NotePropertyValue $c4TypeArgument
                }
                if ($target.C4IntrinsicId -in @('C4I005','C4I006')) {
                    $structName = if ($target.C4IntrinsicId -ceq 'C4I005') { 'C4_TRACE_HEADER_V1' } else { 'C4_DIAG_COUNTERS_V1' }
                    $descriptor = Resolve-SharnouC4StructRefLayout -BaseRegistry $script:NativeStructLayoutRegistry -C4Overlay $script:C4Registry.StructOverlay -Name $structName
                    $callNode | Add-Member -NotePropertyName NativeStructLayoutDescriptor -NotePropertyValue $descriptor
                }
            }
            if ($isNativeMemoryBorrow) {
                $callNode | Add-Member -NotePropertyName AstNodeKind -NotePropertyValue 'NativeMemoryBorrowCall'
                $callNode | Add-Member -NotePropertyName NativeMemoryBorrowModule -NotePropertyValue ([string]$target.Module)
                $callNode | Add-Member -NotePropertyName NativeMemoryBorrowSymbol -NotePropertyValue ([string]$target.Symbol)
                $callNode | Add-Member -NotePropertyName NativeMemoryBorrowAlias -NotePropertyValue ([string]$target.Alias)
                $callNode | Add-Member -NotePropertyName NativeMemoryBorrowSignature -NotePropertyValue $target
                $callNode | Add-Member -NotePropertyName FunctionId -NotePropertyValue ([string]$script:ActiveContext.FunctionId)
                $callNode | Add-Member -NotePropertyName ActiveLexicalScopeIds -NotePropertyValue (@($script:ScopeStack.ToArray()))
                $script:NativeMemoryBorrowCalls.Add($callNode)
            }
            if ($isBuiltin -and $builtinName -ceq 'NativeBufferCreate') {
                $callNode | Add-Member -NotePropertyName BufferElementType -NotePropertyValue $nativeBufferElementType
                $callNode | Add-Member -NotePropertyName BufferAccess -NotePropertyValue $nativeBufferAccess
                $callNode | Add-Member -NotePropertyName BufferCapacityBytes -NotePropertyValue $nativeBufferCapacity
            }
            return $callNode
        }
        $symbol = Find-Variable -Name $name
        if ($null -eq $symbol) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined variable '{0}'." -f $name) }
        $node = New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -Line $token.Line -Column $token.Column
        $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$symbol.SymbolId)
        $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$symbol.OwnerScopeId)
        $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$symbol.OwnerFunctionId)
        if ($null -ne $symbol.NativeStructLayoutDescriptor) {
            $node | Add-Member -NotePropertyName NativeStructLayoutDescriptor -NotePropertyValue $symbol.NativeStructLayoutDescriptor
            $node | Add-Member -NotePropertyName NativeStructTarget -NotePropertyValue ([string]$symbol.NativeStructLayoutDescriptor.Name)
        }
        if ($null -ne $symbol.PSObject.Properties['C4IntrinsicId']) {
            $node | Add-Member -NotePropertyName C4IntrinsicId -NotePropertyValue ([string]$symbol.C4IntrinsicId)
        }
        if ($symbol.Type -in @('NativePointer<U8>','NativePointer<I32>')) {
            $node | Add-Member -NotePropertyName Provenance -NotePropertyValue ([string]$symbol.PointerProvenance)
            $node | Add-Member -NotePropertyName PointeeSymbolId -NotePropertyValue ([int]$symbol.PointeeSymbolId)
            $node | Add-Member -NotePropertyName PointeeOwnerScopeId -NotePropertyValue ([int]$symbol.PointeeOwnerScopeId)
            $node | Add-Member -NotePropertyName PointeeOwnerFunctionId -NotePropertyValue ([string]$symbol.PointeeOwnerFunctionId)
            $node | Add-Member -NotePropertyName FrameId -NotePropertyValue ([string]$symbol.PointeeFrameId)
            $node | Add-Member -NotePropertyName PointeeSlot -NotePropertyValue ([int]$symbol.PointeeSlot)
            $node | Add-Member -NotePropertyName StaticDataValue -NotePropertyValue ([string]$symbol.StaticDataValue)
        }
        return $node
    }
    if ($token.Text -ceq '(') { Move-NextToken | Out-Null; $value = Parse-Expression; $null = Expect-Text -Text ')' -Description "')'"; return $value }
    Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected an integer, string, variable, function call, or parenthesized expression; found '{0}'." -f $token.Text)
}
function Parse-Unary {
    $token = Get-CurrentToken
    if ($token.Text -ceq '&') {
        $operator = Move-NextToken
        $operand = Get-CurrentToken
        if ($operand.Kind -eq 'String') {
            Move-NextToken | Out-Null
            $node = New-AstNode -Kind 'AddressOf' -Type 'NativePointer<U8>' -Value ([string]$operand.Value) -Line $operator.Line -Column $operator.Column
            $node | Add-Member -NotePropertyName Provenance -NotePropertyValue 'compiler_static_data'
            $node | Add-Member -NotePropertyName PointeeSymbolId -NotePropertyValue -1
            $node | Add-Member -NotePropertyName PointeeOwnerScopeId -NotePropertyValue -1
            $node | Add-Member -NotePropertyName PointeeOwnerFunctionId -NotePropertyValue ''
            $node | Add-Member -NotePropertyName FrameId -NotePropertyValue ''
            $node | Add-Member -NotePropertyName PointeeSlot -NotePropertyValue -1
            $node | Add-Member -NotePropertyName StaticDataValue -NotePropertyValue ([string]$operand.Value)
            return $node
        }
        if ($operand.Kind -ne 'Identifier') {
            Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Address-of requires a compiler-owned local variable or a string literal; computed expressions and arbitrary addresses are prohibited.'
        }
        Move-NextToken | Out-Null
        $symbol = Find-Variable -Name ([string]$operand.Text)
        if ($null -eq $symbol) {
            Throw-SourceError -Line $operand.Line -Column $operand.Column -Message ("Address-of references undefined variable '{0}'." -f $operand.Text)
        }
        if ($symbol.Type -cne 'Integer') {
            Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Address-of supports only exact I32 local storage; '$($symbol.Type)' is not an addressable I32 object.")
        }
        if ([string]$symbol.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId) {
            Throw-SourceError -Line $operator.Line -Column $operator.Column -Message 'Address-of cannot reference storage owned by another function frame.'
        }
        $node = New-AstNode -Kind 'AddressOf' -Type 'NativePointer<I32>' -Name ([string]$symbol.Name) -Slot ([int]$symbol.Slot) -Line $operator.Line -Column $operator.Column
        $node | Add-Member -NotePropertyName Provenance -NotePropertyValue 'compiler_local'
        $node | Add-Member -NotePropertyName PointeeSymbolId -NotePropertyValue ([int]$symbol.SymbolId)
        $node | Add-Member -NotePropertyName PointeeOwnerScopeId -NotePropertyValue ([int]$symbol.OwnerScopeId)
        $node | Add-Member -NotePropertyName PointeeOwnerFunctionId -NotePropertyValue ([string]$symbol.OwnerFunctionId)
        $node | Add-Member -NotePropertyName FrameId -NotePropertyValue ([string]$symbol.FrameId)
        $node | Add-Member -NotePropertyName PointeeSlot -NotePropertyValue ([int]$symbol.Slot)
        $node | Add-Member -NotePropertyName StaticDataValue -NotePropertyValue ''
        return $node
    }
    if ($token.Text -ceq '+' -or $token.Text -ceq '-') {
        $operator = Move-NextToken; $next = Get-CurrentToken
        if ($operator.Text -ceq '-' -and $next.Kind -eq 'Integer' -and $next.Text -ceq '2147483648') { Move-NextToken | Out-Null; return (New-IntegerNode -Value ([long]([int]::MinValue)) -Line $operator.Line -Column $operator.Column) }
        if($next.Kind -eq 'Float'){
            Move-NextToken|Out-Null
            $value=[single]::Parse([string]$next.Text,[System.Globalization.CultureInfo]::InvariantCulture)
            if($operator.Text -ceq '-'){$value=[single](-$value)}
            return (New-FloatNode -Value $value -Line $operator.Line -Column $operator.Column)
        }
        $operand = Parse-Unary
        if ($operand.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Unary operator '{0}' requires an integer operand or FLOAT literal." -f $operator.Text) }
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
    if ($Node.Kind -eq 'Variable' -or $Node.Kind -eq 'Call' -or $Node.Kind -eq 'AddressOf' -or $Node.Kind -eq 'NullPointer') { return [pscustomobject]@{ Known = $false; Type = $Node.Type; Value = $null } }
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
function Read-FunctionParameterTypeFromTokenArray {
    param([object[]]$Tokens,[ref]$Index)
    $cursor = [int]$Index.Value
    if ($cursor -ge $Tokens.Length) { throw 'Internal parser error: parameter type cursor exceeded token stream.' }
    $token = $Tokens[$cursor]
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'int') { $Index.Value = $cursor + 1; return 'Integer' }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'string') { $Index.Value = $cursor + 1; return 'String' }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'handle') { $Index.Value = $cursor + 1; return 'Handle' }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'NativePointer') {
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '<') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message 'NativePointer type requires an explicit <U8> or <I32> pointee.'
        }
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Kind -ne 'Identifier' -or $Tokens[$cursor].Text -cnotin @('U8','I32')) {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message 'NativePointer supports only U8 or I32 pointee identity in A4-C.2.'
        }
        $pointee = [string]$Tokens[$cursor].Text
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '>') {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message 'Expected > after NativePointer pointee type.'
        }
        $cursor++
        $canonical = "NativePointer<$pointee>"
        if ($null -eq $script:NativeTypeRegistry -or -not $script:NativeTypeRegistry.Identities.ContainsKey($canonical)) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "NativePointer identity '$canonical' is not present in the compiler-owned memory manifest."
        }
        $Index.Value = $cursor
        return $canonical
    }
    if ($token.Kind -eq 'Identifier' -and $token.Text -cin @('ComRef','ComOut','RegisteredIID')) {
        if (-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'COM reference/output/IID parameter types require -Tri02cComAstOnly or -EnableTri02cComVtableLowering.' }
        $genericName = [string]$token.Text
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '<') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "$genericName<T> requires an interface identity in angle brackets."
        }
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Kind -ne 'Identifier') {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message "$genericName<T> requires a named registered interface."
        }
        $interfaceName = [string]$Tokens[$cursor].Text
        $interfaceToken = $Tokens[$cursor]
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '>') {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message "Expected > after $genericName interface identity."
        }
        $cursor++
        if ($null -eq $script:ComInterfaceMap -or -not $script:ComInterfaceMap.ContainsKey($interfaceName)) {
            Throw-SourceError -Line $interfaceToken.Line -Column $interfaceToken.Column -Message "$genericName target '$interfaceName' is not one of the sixteen registered COM interfaces."
        }
        $Index.Value = $cursor
        return "$genericName<$interfaceName>"
    }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'NativeStructRef') {
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '<') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message 'NativeStructRef<T> requires one explicitly registered structure identity inside angle brackets.'
        }
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Kind -ne 'Identifier') {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message 'NativeStructRef<T> requires a named structure identity.'
        }
        $structName = [string]$Tokens[$cursor].Text
        $structToken = $Tokens[$cursor]
        $cursor++
        if ($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '>') {
            $bad = $Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message 'Expected > after NativeStructRef structure identity.'
        }
        $cursor++
        $inBase = ($null -ne $script:NativeStructLayoutRegistry -and $script:NativeStructLayoutRegistry.Layouts.ContainsKey($structName))
        $inC4 = ((Test-SharnouC4OverlayStructName -Name $structName) -and $null -ne $script:C4Registry -and $script:C4Registry.StructOverlay.Layouts.ContainsKey($structName))
        if (-not $inBase -and -not $inC4) {
            Throw-SourceError -Line $structToken.Line -Column $structToken.Column -Message "NativeStructRef target '$structName' is not one of the compiler-owned Win64 layouts or enabled C4 pointer-only overlays."
        }
        $descriptor = if ($inBase) {
            Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $structName
        } else {
            Resolve-SharnouC4StructRefLayout -BaseRegistry $script:NativeStructLayoutRegistry -C4Overlay $script:C4Registry.StructOverlay -Name $structName
        }
        if (-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed) {
            Throw-SourceError -Line $structToken.Line -Column $structToken.Column -Message "NativeStructRef target '$structName' does not satisfy the pointer-only ABI contract."
        }
        $Index.Value = $cursor
        return "NativeStructRef<$structName>"
    }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'NativeStruct') {
        Throw-SourceError -Line $token.Line -Column $token.Column -Message 'NativeStruct<T> is a local-only constructor and cannot be used as a parameter or by-value function argument.'
    }
    if ($token.Kind -eq 'Identifier' -and $null -ne $script:NativeStructLayoutRegistry -and $script:NativeStructLayoutRegistry.Layouts.ContainsKey([string]$token.Text)) {
        Throw-SourceError -Line $token.Line -Column $token.Column -Message "Structure '$($token.Text)' cannot be passed by value; use NativeStructRef<$($token.Text)>."
    }
    if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'NativeBuffer') {
        Throw-SourceError -Line $token.Line -Column $token.Column -Message 'NativeBuffer<T> is a compiler-local descriptor and cannot be a Win64 function parameter or by-value argument.'
    }
    $additionalType=Read-SharnouC1AdditionalParameterType -Tokens $Tokens -Index $Index
    if($null -ne $additionalType){return [string]$additionalType}
    return 'Integer'
}
function Read-CurrentFunctionParameterType {
    $tokens = $script:Tokens
    $index = [ref]$script:TokenIndex
    $type = Read-FunctionParameterTypeFromTokenArray -Tokens $tokens -Index $index
    $script:TokenIndex = [int]$index.Value
    return $type
}
function Test-SharnouNativePointerSourceType {
    param([string]$TypeName)
    return ($TypeName -ceq 'Handle' -or $TypeName -ceq 'NativePointer<U8>' -or $TypeName -ceq 'NativePointer<I32>')
}
function Test-SharnouNativeStructRefSourceType {
    param([string]$TypeName)
    return ($TypeName -cmatch '^NativeStructRef<[A-Za-z_][A-Za-z0-9_]*>$')
}
function Test-SharnouNativeStructSourceType {
    param([string]$TypeName)
    return ($TypeName -cmatch '^NativeStruct<[A-Za-z_][A-Za-z0-9_]*>$')
}
function Resolve-NativeStructSourceDescriptor {
    param([string]$TypeName,[int]$Line=1,[int]$Column=1)
    if(-not (Test-SharnouNativeStructSourceType -TypeName $TypeName)){
        Throw-SourceError -Line $Line -Column $Column -Message "Malformed NativeStruct type '$TypeName'."
    }
    $target=$TypeName.Substring('NativeStruct<'.Length,$TypeName.Length-'NativeStruct<'.Length-1)
    if($null -eq $script:NativeStructLayoutRegistry -or -not $script:NativeStructLayoutRegistry.Layouts.ContainsKey($target)){
        Throw-SourceError -Line $Line -Column $Column -Message "NativeStruct target '$target' is not in the closed compiler-owned Win64 structure registry."
    }
    return (Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $target)
}
function Resolve-NativeStructRefSourceDescriptor {
    param([string]$TypeName,[int]$Line,[int]$Column)
    if (-not (Test-SharnouNativeStructRefSourceType -TypeName $TypeName)) { Throw-SourceError -Line $Line -Column $Column -Message "Malformed NativeStructRef type '$TypeName'." }
    $target = $TypeName.Substring('NativeStructRef<'.Length,$TypeName.Length-'NativeStructRef<'.Length-1)
    if (Test-SharnouC4OverlayStructName -Name $target) {
        $descriptor = Resolve-SharnouC4StructRefLayout -BaseRegistry $script:NativeStructLayoutRegistry -C4Overlay $script:C4Registry.StructOverlay -Name $target
    } else {
        if ($null -eq $script:NativeStructLayoutRegistry -or -not $script:NativeStructLayoutRegistry.Layouts.ContainsKey($target)) { Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target '$target' is not in the closed compiler-owned Win64 structure registry." }
        $descriptor = Resolve-SharnouWin64StructLayout -Registry $script:NativeStructLayoutRegistry -Name $target
    }
    if (-not $descriptor.PointerOnlyAbi -or $descriptor.ByValueAllowed) { Throw-SourceError -Line $Line -Column $Column -Message "NativeStructRef target '$target' is not pointer-only." }
    return $descriptor
}
function Resolve-NativeStructFieldPath {
    param([string]$RootStruct,[string[]]$Path,[int]$Line,[int]$Column)
    if($Path.Count -lt 1){Throw-SourceError -Line $Line -Column $Column -Message 'NativeStruct field assignment requires a field path.'}
    $currentName=$RootStruct;[long]$baseOffset=0
    $prefix=[Collections.Generic.List[string]]::new();$selections=[Collections.Generic.List[object]]::new()
    for($index=0;$index -lt $Path.Count;$index++){
        $segment=[string]$Path[$index]
        $layout=$script:NativeStructLayoutRegistry.Layouts[$currentName].Layout
        $direct=@($layout.fields|Where-Object{[string]$_.name -ceq $segment})
        if($direct.Count -eq 1){
            $field=$direct[0];$fieldOffset=[long]$baseOffset+[long]$field.offsetBytes
            if([string]$field.kind -ceq 'nested'){
                if($index -eq $Path.Count-1){Throw-SourceError -Line $Line -Column $Column -Message "Nested field '$segment' requires a leaf field name."}
                $currentName=[string]$field.type;$baseOffset=$fieldOffset;$prefix.Add($segment);continue
            }
            if([string]$field.kind -ceq 'union'){Throw-SourceError -Line $Line -Column $Column -Message "Anonymous union '$segment' requires a named arm selector."}
            if($index -ne $Path.Count-1){Throw-SourceError -Line $Line -Column $Column -Message "Scalar field '$segment' cannot contain child fields."}
            return [pscustomobject][ordered]@{RootStruct=$RootStruct;Path=($Path -join '.');FieldName=$segment;Type=[string]$field.type;OffsetBytes=[int]$fieldOffset;SizeBytes=[int]$field.sizeBytes;AlignmentBytes=[int]$field.alignmentBytes;Kind=[string]$field.kind;UnionSelections=@($selections.ToArray())}
        }
        $armMatches=[Collections.Generic.List[object]]::new()
        foreach($unionField in @($layout.fields|Where-Object{[string]$_.kind -ceq 'union'})){
            foreach($arm in @($unionField.arms|Where-Object{[string]$_.name -ceq $segment})){
                $armMatches.Add([pscustomobject]@{UnionField=$unionField;Arm=$arm})
            }
        }
        if($armMatches.Count -ne 1){Throw-SourceError -Line $Line -Column $Column -Message "Unknown field or union arm '$segment' in '$currentName'."}
        $match=$armMatches[0];$unionBase=[long]$baseOffset+[long]$match.UnionField.offsetBytes
        $unionPath=(($prefix.ToArray()+@($currentName,[string]$match.UnionField.name)) -join '.')
        $selections.Add([pscustomobject][ordered]@{union_path=$unionPath;arm=[string]$match.Arm.name;offset_bytes=[int]$unionBase;size_bytes=[int]$match.Arm.sizeBytes;nested_type=[string]$match.Arm.type})
        $armType=[string]$match.Arm.type
        if($script:NativeStructLayoutRegistry.Layouts.ContainsKey($armType)){
            if($index -eq $Path.Count-1){Throw-SourceError -Line $Line -Column $Column -Message "Aggregate union arm '$segment' requires a leaf field."}
            $currentName=$armType;$baseOffset=$unionBase;$prefix.Add($segment);continue
        }
        if($index -ne $Path.Count-1){Throw-SourceError -Line $Line -Column $Column -Message "Scalar union arm '$segment' cannot have a child field."}
        return [pscustomobject][ordered]@{RootStruct=$RootStruct;Path=($Path -join '.');FieldName=$segment;Type=$armType;OffsetBytes=[int]$unionBase;SizeBytes=[int]$match.Arm.sizeBytes;AlignmentBytes=[int]$match.Arm.alignmentBytes;Kind='union_arm';UnionSelections=@($selections.ToArray())}
    }
    Throw-SourceError -Line $Line -Column $Column -Message 'Incomplete NativeStruct field path.'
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
            if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'null') -contains $name) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Reserved keyword cannot be used as a function name.' }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne '(') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected '(' after function name." }; $i++
            $params = [System.Collections.Generic.List[object]]::new(); $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($i -lt $tokens.Length -and $tokens[$i].Text -cne ')') {
                while ($true) {
                    $parameterIndex = [ref]$i
                    $parameterType = Read-FunctionParameterTypeFromTokenArray -Tokens $tokens -Index $parameterIndex
                    $i = [int]$parameterIndex.Value
                    if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; $cur = $tokens[[Math]::Min($i, $tokens.Length - 1)]; Throw-SourceError -Line $cur.Line -Column $cur.Column -Message 'Expected a parameter name after its declared type.' }
                    $paramToken = $tokens[$i]
                    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'null', 'int', 'string', 'handle', 'NativePointer', 'NativeBuffer', 'NativeStructRef', 'U8', 'I32') -contains $paramToken.Text) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Reserved keyword/type cannot be used as a parameter name.' }
                    if (-not $seen.Add([string]$paramToken.Text)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message ("Duplicate parameter '{0}'." -f $paramToken.Text) }
                    $params.Add([pscustomobject]@{ Text=[string]$paramToken.Text; Type=$parameterType; Line=[int]$paramToken.Line; Column=[int]$paramToken.Column }); $i++
                    if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ',') { $i++; continue }; break
                }
            }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne ')') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected ')' after function parameters." }; $i++
            $abiRegisterCount = 0
            foreach ($parameter in $params) { if ($parameter.Type -eq 'String') { $abiRegisterCount += 2 } else { $abiRegisterCount++ } }
            if ($abiRegisterCount -gt 4) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Sharnou functions support at most four Windows x64 integer argument-register slots; string parameters consume two slots (pointer and byte length).' }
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
    Push-Scope; $scopeId = Get-CurrentLexicalScopeId; $script:BlockDepth++
    $statements = [System.Collections.Generic.List[object]]::new()
    while (-not (Test-CurrentText '}')) {
        $token = Get-CurrentToken
        if ($token.Kind -eq 'EOF') { Throw-SourceError -Line $open.Line -Column $open.Column -Message 'Unterminated block; expected }.' }
        $statements.Add((Parse-Statement))
    }
    $null = Expect-Text -Text '}' -Description "'}' to close a lexical block"
    $script:BlockDepth--; Pop-Scope
    $block = New-Statement -Kind 'Block' -Statements ($statements.ToArray()) -Line $open.Line -Column $open.Column
    $block | Add-Member -NotePropertyName ScopeId -NotePropertyValue ([int]$scopeId)
    return $block
}
function Parse-Statement {
    $token = Get-CurrentToken
    if ($token.Text -ceq '{') { return (Parse-BlockStatement) }
    if ($token.Kind -ne 'Identifier') { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected a statement; found '{0}'." -f $token.Text) }
    if ($token.Text -ceq 'import' -or $token.Text -ceq 'fn') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imports and function definitions are only valid at module scope.' }
    if (Test-SharnouC4IntrinsicName -Name ([string]$token.Text)) {
        $script:AllowVoidC4IntrinsicExpression = $true
        try { $c4Expression = Parse-Expression }
        finally { $script:AllowVoidC4IntrinsicExpression = $false }
        if ($c4Expression.Kind -cne 'Call' -or [string]$c4Expression.Builtin -cne 'C4Intrinsic') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message 'C4 intrinsic must appear as a standalone compiler-owned statement call.'
        }
        if ([string]$c4Expression.C4IntrinsicId -in @('C4I002','C4I004')) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Pointer-returning C4 intrinsic cannot be discarded; use it as an argument to a typed C4 consumer.'
        }
        $null = Expect-Text -Text ';' -Description "';' after C4 intrinsic statement"
        return (New-Statement -Kind 'C4IntrinsicStatement' -Expression $c4Expression -Line $token.Line -Column $token.Column)
    }
    if($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled){
        $isComCall=($token.Text -ceq 'com_call')
        if(-not $isComCall -and ($script:TokenIndex+3) -lt $script:Tokens.Length){
            $t1=$script:Tokens[$script:TokenIndex+1];$t2=$script:Tokens[$script:TokenIndex+2];$t3=$script:Tokens[$script:TokenIndex+3]
            $isComCall=($token.Kind -ceq 'Identifier' -and $t1.Text -ceq '.' -and $t2.Kind -ceq 'Identifier' -and $t3.Text -ceq '(')
        }
        if($isComCall){
            $callExpression=Parse-Expression
            if($callExpression.Kind -cne 'ComMethodCall'){Throw-SourceError -Line $callExpression.Line -Column $callExpression.Column -Message 'COM statement did not produce a manifest-backed ComMethodCall AST node.'}
            $null=Expect-Text -Text ';' -Description "';' after COM method-call statement"
            return (New-Statement -Kind 'ComCallStatement' -Expression $callExpression -Line $token.Line -Column $token.Column)
        }
    }

    if ($token.Text -ceq 'if') {
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '(' -Description "'(' after if"
        $condition = Parse-Expression
        if ($condition.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'if condition must be an integer expression or comparison.' }
        Validate-ConstantArithmetic -Node $condition
        $null = Expect-Text -Text ')' -Description "')' after if condition"
        $thenBlock = Parse-BlockStatement
        $elseStatements = @()
        $elseBlock = $null
        if (Test-CurrentText 'else') {
            Move-NextToken | Out-Null
            $elseBlock = Parse-BlockStatement
            $elseStatements = @($elseBlock.Statements)
        }
        $ifStatement = New-Statement -Kind 'If' -Expression $condition -Statements @($thenBlock.Statements) -ElseStatements $elseStatements -Line $token.Line -Column $token.Column
        $ifStatement | Add-Member -NotePropertyName ParentScopeId -NotePropertyValue ([int](Get-CurrentLexicalScopeId))
        $ifStatement | Add-Member -NotePropertyName ThenScopeId -NotePropertyValue ([int]$thenBlock.ScopeId)
        $ifStatement | Add-Member -NotePropertyName ElseScopeId -NotePropertyValue ([int]$(if ($null -ne $elseBlock) { $elseBlock.ScopeId } else { -1 }))
        return $ifStatement
    }
    if ($token.Text -ceq 'while') {
        Move-NextToken | Out-Null
        $null = Expect-Text -Text '(' -Description "'(' after while"
        $condition = Parse-Expression
        if ($condition.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'while condition must be an integer expression or comparison.' }
        Validate-ConstantArithmetic -Node $condition
        $null = Expect-Text -Text ')' -Description "')' after while condition"
        $body = Parse-BlockStatement
        $whileStatement = New-Statement -Kind 'While' -Expression $condition -Statements @($body.Statements) -Line $token.Line -Column $token.Column
        $whileStatement | Add-Member -NotePropertyName BodyScopeId -NotePropertyValue ([int]$body.ScopeId)
        return $whileStatement
    }
    if($token.Text -ceq 'dump_struct'){
        Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after dump_struct"
        $argument=Parse-Expression
        $null=Expect-Text -Text ')' -Description "')' after dump_struct argument"
        $null=Expect-Text -Text ';' -Description "';' after dump_struct"
        if($argument.Kind -cne 'Variable' -or
           (-not (Test-SharnouNativeStructSourceType -TypeName ([string]$argument.Type)) -and -not (Test-SharnouNativeStructRefSourceType -TypeName ([string]$argument.Type))) -or
           $null -eq $argument.NativeStructLayoutDescriptor){
            Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'dump_struct requires a direct compiler-owned NativeStruct<T> local or NativeStructRef<T> parameter.'
        }
        $stmt=New-Statement -Kind 'NativeStructDump' -Expression $argument -Line $token.Line -Column $token.Column
        $stmt|Add-Member -NotePropertyName TargetStruct -NotePropertyValue ([string]$argument.NativeStructLayoutDescriptor.Name)
        $stmt|Add-Member -NotePropertyName SizeBytes -NotePropertyValue ([int]$argument.NativeStructLayoutDescriptor.SizeBytes)
        return $stmt
    }
    if ($token.Text -ceq 'print') {
        Move-NextToken | Out-Null; $null = Expect-Text -Text '(' -Description "'(' after print"; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression
        if ($expression.Type -notin @('Integer','String')) { Throw-SourceError -Line $expression.Line -Column $expression.Column -Message "print does not accept native handle or memory-pointer type '$($expression.Type)'." }
        $null = Expect-Text -Text ')' -Description "')' after print expression"; $null = Expect-Text -Text ';' -Description "';' after print statement"
        return (New-Statement -Kind 'Print' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'let') {
        Move-NextToken | Out-Null; $nameToken = Get-CurrentToken
        if ($nameToken.Kind -ne 'Identifier' -or @('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'null') -contains $nameToken.Text) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected a variable name after 'let'." }
        Move-NextToken | Out-Null; $name = [string]$nameToken.Text
        $null = Expect-Text -Text '=' -Description "'=' in variable declaration"
        $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after variable declaration"
        if (Test-SharnouNativeStructRefSourceType -TypeName ([string]$expression.Type) -and -not (Test-SharnouC4PointerResultExpression -Expression $expression)) {
            Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'NativeStructRef is a borrowed parameter type and cannot be copied into local storage; only the matching C4I005/C4I006 intrinsic may materialize a C4 overlay reference.'
        }
        if (Test-SharnouNativeStructSourceType -TypeName ([string]$expression.Type)) {
            if ([string]$expression.Kind -cne 'NativeStructCreate') {
                $observedKind = if ($null -eq $expression.PSObject.Properties['Kind']) { '<missing>' } else { [string]$expression.Kind }
                Throw-SourceError -Line $expression.Line -Column $expression.Column -Message ("NativeStruct<T> locals must be initialized directly by the compiler-owned NativeStruct<T>() constructor; observed AST kind='{0}', type='{1}'." -f $observedKind,[string]$expression.Type)
            }
        }
        if ($expression.Type -ceq 'Void') { Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Void COM methods are valid only as standalone COM call statements, not local initializers.' }
        $symbol = Declare-Variable -Name $name -Type $expression.Type -Line $nameToken.Line -Column $nameToken.Column
        if (Test-SharnouC4PointerResultExpression -Expression $expression) {
            $symbol | Add-Member -NotePropertyName C4IntrinsicId -NotePropertyValue ([string]$expression.C4IntrinsicId) -Force
        }
        if(Test-SharnouNativeStructSourceType -TypeName ([string]$symbol.Type)){
            $descriptor=$symbol.NativeStructLayoutDescriptor
            if($null -eq $descriptor -or [string]$expression.NativeStructLayoutDescriptor.Name -cne [string]$descriptor.Name){
                Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'NativeStruct local constructor descriptor does not match the declared local identity.'
            }
            if($script:OutputKind -ne 'Executable'){Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'TRI-0.2B NativeStruct stack objects are qualified only in executable images.'}
            $script:ActiveContext.NativeStructRequests.Add([pscustomobject][ordered]@{
                symbol_id=[int]$symbol.SymbolId
                name=[string]$symbol.Name
                target_struct=[string]$descriptor.Name
                size_bytes=[int]$descriptor.SizeBytes
                alignment_bytes=[int]$descriptor.AlignmentBytes
                owner_scope_id=[int]$symbol.OwnerScopeId
                owner_function_id=[string]$symbol.OwnerFunctionId
                layout_sha256=[string]$script:NativeStructLayoutRegistry.ManifestSha256
                field_layout=$descriptor.Layout
            })
        }
        if ($symbol.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
            if ($expression.Kind -ne 'Call' -or $expression.Builtin -cne 'NativeBufferCreate' -or [string]$expression.Type -cne [string]$symbol.Type) {
                Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'NativeBuffer locals must be initialized directly from one of the three compiler-owned fixed-capacity constructors; copying and aliasing are prohibited.'
            }
            if ($null -eq $script:ActiveContext.NativeBufferRequests) {
                Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Active compiler function has no NativeBuffer request ledger.'
            }
            $bufferRequest = [pscustomobject][ordered]@{
                symbol_id = [int]$symbol.SymbolId
                name = [string]$symbol.Name
                element_type = [string]$expression.BufferElementType
                capacity_bytes = [int]$expression.BufferCapacityBytes
                descriptor_offset = [int](0x80 + ([int]$symbol.Slot * 16))
                owner_scope_id = [int]$symbol.OwnerScopeId
                owner_function_id = [string]$symbol.OwnerFunctionId
                access = [string]$expression.BufferAccess
            }
            $script:ActiveContext.NativeBufferRequests.Add($bufferRequest)
        } elseif ($symbol.Type -in @('NativePointer<U8>','NativePointer<I32>')) {
            if ($expression.Kind -eq 'NullPointer') {
                Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Typed null cannot initialize local storage; it is accepted only as a direct argument to a registered nullable native-import parameter.'
            }
            Set-PointerSymbolOrigin -Symbol $symbol -Expression $expression
        }
        return (New-Statement -Kind 'Let' -Name $name -Type $symbol.Type -Slot $symbol.Slot -SymbolId ([int]$symbol.SymbolId) -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
    }
    if ($token.Text -ceq 'return') {
        if ($null -eq $script:CurrentFunction) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return is only valid inside a function.' }
        if ($script:BlockDepth -ne 0) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'return must appear at the top level of a function body in the current language subset.' }
        Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression
        if ($expression.Type -ne 'Integer') { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Function return values must be integers in the current language subset.' }
        $null = Expect-Text -Text ';' -Description "';' after return statement"
        return (New-Statement -Kind 'Return' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if (@('print', 'dump_struct', 'let', 'fn', 'return', 'import', 'if', 'else', 'while', 'null', 'int', 'string', 'handle', 'NativePointer', 'NativeBuffer', 'NativeStruct', 'NativeStructRef', 'U8', 'I32') -contains $token.Text) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Reserved keyword/type cannot be used as a variable name.' }
    $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    $symbol = Find-Variable -Name $name
    if(Test-CurrentText '.'){
        if($null -eq $symbol -or -not (Test-SharnouNativeStructSourceType -TypeName ([string]$symbol.Type))){
            Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Typed field stores require a direct compiler-owned NativeStruct<T> local as the assignment root.'
        }
        $path=[Collections.Generic.List[string]]::new()
        while(Test-CurrentText '.'){
            Move-NextToken|Out-Null
            $fieldToken=Get-CurrentToken
            if($fieldToken.Kind -ne 'Identifier'){Throw-SourceError -Line $fieldToken.Line -Column $fieldToken.Column -Message 'Expected a field or union-arm identifier after dot.'}
            $path.Add([string]$fieldToken.Text);Move-NextToken|Out-Null
        }
        $field=Resolve-NativeStructFieldPath -RootStruct ([string]$symbol.NativeStructLayoutDescriptor.Name) -Path ($path.ToArray()) -Line $nameToken.Line -Column $nameToken.Column
        if([long]$field.OffsetBytes -lt 0 -or ([long]$field.OffsetBytes+[long]$field.SizeBytes) -gt [long]$symbol.NativeStructLayoutDescriptor.SizeBytes){
            Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Field '$($field.Path)' exceeds the registered structure extent."
        }
        if([int]$field.OffsetBytes % [Math]::Max(1,[int]$field.AlignmentBytes) -ne 0){
            Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Field '$($field.Path)' violates its registered alignment."
        }
        $null=Expect-Text -Text '=' -Description "'=' after typed structure field"
        $value=Parse-Expression
        Validate-ConstantArithmetic -Node $value
        if($value.Kind -notin @('Integer','Float','NullPointer','AddressOf','Variable','Unary') -or
           ($value.Kind -ceq 'Unary' -and $value.Type -cne 'Integer')){
            Throw-SourceError -Line $value.Line -Column $value.Column -Message 'NativeStruct field values must be scalar literals, signed 32-bit integer expressions, typed pointers, or compiler-owned address expressions.'
        }
        $null=Expect-Text -Text ';' -Description "';' after NativeStruct field store"
        $scalar=$script:NativeStructLayoutRegistry.ScalarTypes[[string]$field.Type]
        if($null -eq $scalar){Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Field type '$($field.Type)' is not in the closed scalar layout registry."}
        $width=[int]$field.SizeBytes
        if([int]$scalar.WidthBytes -ne $width){Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Field '$($field.Path)' has a layout width inconsistent with scalar registry identity '$($field.Type)'."}
        if([string]$scalar.Kind -in @('scalar','enum')){
            if($field.Type -ceq 'FLOAT'){
                if($value.Type -cne 'Float' -or $width -ne 4){Throw-SourceError -Line $value.Line -Column $value.Column -Message "FLOAT field '$($field.Path)' requires a 32-bit IEEE-754 literal."}
            }else{
                if($value.Type -cne 'Integer' -or $width -ne 4){Throw-SourceError -Line $value.Line -Column $value.Column -Message "Integer/enum field '$($field.Path)' requires one 32-bit integer value."}
                if($null -ne $scalar.signed -and -not [bool]$scalar.signed){
                    $constant=Get-ConstantValue -Node $value
                    if($constant.Known -and [long]$constant.Value -lt 0){
                        Throw-SourceError -Line $value.Line -Column $value.Column -Message "Unsigned 32-bit field '$($field.Path)' cannot receive a negative value."
                    }
                }
            }
        }elseif([string]$scalar.Kind -eq 'pointer' -or [string]$scalar.Kind -eq 'alias'){
            if($value.Type -cnotin @('NativePointer<U8>','NativePointer<I32>') -or $width -ne 8){
                Throw-SourceError -Line $value.Line -Column $value.Column -Message "Pointer field '$($field.Path)' requires a typed 64-bit NativePointer value."
            }
        }else{Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Field '$($field.Path)' has unsupported scalar kind '$($scalar.Kind)'."}
        if($value.Kind -eq 'NullPointer' -and $value.Type -cne 'NativePointer<U8>'){
            Throw-SourceError -Line $value.Line -Column $value.Column -Message 'Pointer field null must use null<NativePointer<U8>>.'
        }
        foreach($selection in $field.UnionSelections){
            $unionKey=([string]$symbol.SymbolId+'|'+[string]$selection.union_path)
            if($script:ActiveContext.NativeStructActiveUnionArms.ContainsKey($unionKey)){
                if($script:ActiveContext.NativeStructActiveUnionArms[$unionKey] -cne [string]$selection.arm){
                    Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Conflicting active union arms '$($script:ActiveContext.NativeStructActiveUnionArms[$unionKey])' and '$($selection.arm)' for $($selection.union_path)."
                }
            }else{$script:ActiveContext.NativeStructActiveUnionArms.Add($unionKey,[string]$selection.arm)}
        }
        $stmt=New-Statement -Kind 'NativeStructFieldStore' -Name $name -Type ([string]$symbol.Type) -Expression $value -Line $nameToken.Line -Column $nameToken.Column -SymbolId ([int]$symbol.SymbolId)
        $stmt|Add-Member -NotePropertyName TargetStruct -NotePropertyValue ([string]$symbol.NativeStructLayoutDescriptor.Name)
        $stmt|Add-Member -NotePropertyName FieldPath -NotePropertyValue ([string]$field.Path)
        $stmt|Add-Member -NotePropertyName FieldType -NotePropertyValue ([string]$field.Type)
        $stmt|Add-Member -NotePropertyName FieldOffsetBytes -NotePropertyValue ([int]$field.OffsetBytes)
        $stmt|Add-Member -NotePropertyName FieldSizeBytes -NotePropertyValue ([int]$field.SizeBytes)
        $stmt|Add-Member -NotePropertyName FieldAlignmentBytes -NotePropertyValue ([int]$field.AlignmentBytes)
        $stmt|Add-Member -NotePropertyName FieldSigned -NotePropertyValue $(if($null -eq $scalar.signed){$null}else{[bool]$scalar.signed})
        $stmt|Add-Member -NotePropertyName UnionSelections -NotePropertyValue @($field.UnionSelections)
        return $stmt
    }
    if (-not (Test-CurrentText '=')) { $next = Get-CurrentToken; Throw-SourceError -Line $next.Line -Column $next.Column -Message ("Expected '=' after variable name '{0}'; only assignment, declarations, and print statements are supported." -f $name) }
    if ($null -eq $symbol) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Cannot assign to undefined variable '{0}'. Use let to declare it first." -f $name) }
    if (Test-SharnouNativeStructRefSourceType -TypeName ([string]$symbol.Type)) {
        Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'NativeStructRef borrowed parameters are immutable.'
    }
    if (Test-SharnouNativeStructSourceType -TypeName ([string]$symbol.Type)) {
        Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'NativeStruct<T> object identity cannot be rebound or reassigned.'
    }
    if ($symbol.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
        Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'NativeBuffer local descriptors are immutable and cannot be reassigned.'
    }
    Move-NextToken | Out-Null; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ';' -Description "';' after assignment"
    if ($symbol.Type -ne $expression.Type) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Assignment changes variable '{0}' from {1} to {2}; variable types are fixed after declaration." -f $name, $symbol.Type, $expression.Type) }
    if ($symbol.Type -in @('NativePointer<U8>','NativePointer<I32>')) {
        if ($expression.Kind -eq 'NullPointer') {
            Throw-SourceError -Line $expression.Line -Column $expression.Column -Message 'Typed null assignment is permitted only at a registered nullable native-import call site.'
        }
        Set-PointerSymbolOrigin -Symbol $symbol -Expression $expression
    }
    return (New-Statement -Kind 'Assign' -Name $name -Type $symbol.Type -Slot $symbol.Slot -Expression $expression -Line $nameToken.Line -Column $nameToken.Column)
}
function Parse-FunctionDeclaration {
    $oldScopes = $script:Scopes; $oldScopeStack = $script:ScopeStack; $oldContext = $script:ActiveContext; $oldFunction = $script:CurrentFunction; $oldBlockDepth = $script:BlockDepth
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
            $parameterType = Read-CurrentFunctionParameterType
            $paramToken = Get-CurrentToken
            if ($paramToken.Kind -ne 'Identifier' -or @('int','string','handle','NativePointer','NativeBuffer','NativeStructRef','U8','I32','print','let','fn','return','import','if','else','while','null') -contains $paramToken.Text) {
                Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Expected a non-reserved parameter name after its declared type.'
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
    $script:Scopes = [System.Collections.Generic.List[object]]::new(); $script:ScopeStack = [System.Collections.Generic.List[int]]::new(); Push-Scope; $script:BlockDepth = 0; $script:CurrentFunction = $func
    $context = [pscustomobject]@{ Name = $name; FunctionId = ('function:' + [string]$func.Index + ':' + $name); RuntimeFailureLabel = ('__runtime_fail_fn_' + [string]$func.Index); SlotCount = 0; TempSlots = 0; TempHighWaterSlots = 0; ScratchDemandBytes = 0; ScratchAlignedDemandBytes = 0; ScratchPlan = $null; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); NativeBufferRequests=[System.Collections.Generic.List[object]]::new(); NativeBufferFrameLayout=$null; NativeBufferLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeBufferGuardEvents=[System.Collections.Generic.List[object]]::new(); NativeStructRequests=[System.Collections.Generic.List[object]]::new(); NativeStructFrameLayout=$null; NativeStructLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeStructInitEvents=[System.Collections.Generic.List[object]]::new(); NativeStructStoreEvents=[System.Collections.Generic.List[object]]::new(); NativeStructAddressEvents=[System.Collections.Generic.List[object]]::new(); NativeStructActiveUnionArms=[System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal); RootScopeId=-1; NativeBufferGuardLeadingFailureLabel=''; NativeBufferGuardTrailingFailureLabel=''; NativeBufferGuardLeadingFailureOffset=-1; NativeBufferGuardTrailingFailureOffset=-1; CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = [System.Collections.Generic.List[object]]::new() }
    $context.RootScopeId = Get-CurrentLexicalScopeId
    $script:ActiveContext = $context
    for ($i = 0; $i -lt $paramSpecs.Count; $i++) {
        $pt = $func.Parameters[$i]
        $symbol = Declare-Variable -Name $paramSpecs[$i].Text -Type $pt.Type -Line $pt.Line -Column $pt.Column -Origin 'borrowed_parameter'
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
    $func.Context = $context; $func.BodyStatements = $context.Statements.ToArray(); $func.ReturnExpression = $returnExpression
    $script:Scopes = $oldScopes; $script:ScopeStack = $oldScopeStack; $script:ActiveContext = $oldContext; $script:CurrentFunction = $oldFunction; $script:BlockDepth = $oldBlockDepth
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
    elseif ($Node.Kind -eq 'ComMethodCall') { $count += (Get-ExpressionNodeCount -Node $Node.Left); foreach ($arg in $Node.Arguments) { $count += (Get-ExpressionNodeCount -Node $arg) } }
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
    if ($null -eq $script:ActiveContext) { throw 'Temporary frame slot requested without an active frame context.' }
    if ($Depth -lt 0 -or $Depth -ge [int]$script:ActiveContext.TempSlots) { throw "AST scratch planner underallocated temporary slots: depth=$Depth planned=$($script:ActiveContext.TempSlots) function=$($script:ActiveContext.FunctionId)." }
    $position = [int](0x80 + ([int]$script:ActiveContext.SlotCount * 16) + ($Depth * 16))
    if (($position + 16) -gt [int]$script:ActiveContext.ScratchPosition) { throw "Temporary slot overlaps the planned scratch region at 0x$('{0:X}' -f $position)." }
    return $position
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
        } else {
            Emit-IntegerExpression -Node $argument
            Emit-StoreEaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        }
        $script:TempDepth++
    }
}
function Emit-BuiltinCall {
    param([object] $Node)
    if ($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall') { Emit-Win64NativeMemoryBorrowCall -Node $Node; return }
    if ([string]$Node.Builtin -ceq 'C4Intrinsic') {
        if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) { throw 'C4 intrinsic emission requires the explicit C4 runtime-probe compiler profile.' }
        Emit-SharnouC4IntrinsicCall -Node $Node -Registry $script:C4Registry
        return
    }
    if ($Node.Builtin -eq 'NativeImport') { Emit-Win64NativeImportCall -Node $Node; return }
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'StringLength' {
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xD0)) # EAX = EDX (UTF-8/ASCII byte length)
            return
        }
        'StringIsNull' {
            # String expressions leave the raw 64-bit pointer in RAX and byte length in EDX.
            # Inspect only the pointer slot: a non-null empty string must remain non-null.
            # TEST/SETZ/MOVZX returns exactly 1 for pointer == 0 and 0 otherwise.
            Emit-StringExpression -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0, 0x0F, 0x94, 0xC0, 0x0F, 0xB6, 0xC0))
            return
        }
        'Log' {
            Emit-PrintString -Node $Node.Arguments[0]
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00))
            return
        }
        'NativeBufferGuardCorruptLeading' { Emit-NativeBufferTestCorruption -Node $Node; return }
        'NativeBufferGuardCorruptTrailing' { Emit-NativeBufferTestCorruption -Node $Node; return }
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
        'AbiTestRbxClobber' {
            if (-not $script:EnableInternalAbiTestIntrinsics) { throw 'Internal ABI qualification intrinsic used without its explicit compiler test switch.' }
            # Function-wide clobber analysis has pushed RBX in the formal prologue.
            # Deliberately overwrite it; the common epilogue restores the caller value.
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0xBB, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11)) # mov rbx,0x1122334455667788
            Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00)) # success status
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
        'SpanReadByteAt' {
            # General bounded read over the caller-declared readable span.
            # Preserve SpanReadByte's separate 15-byte architectural window.
            $spanSlot = $argSlots[0]; $indexSlot = $argSlots[1]
            $invalidLabel = New-UniqueLabel -Prefix 'span_read_at_invalid'
            $doneLabel = New-UniqueLabel -Prefix 'span_read_at_done'
            Emit-LoadRaxFrame -SlotPosition $spanSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC0)) # r8 = pointer
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel # base must be lower-canonical
            Emit-LoadEdxFrame -SlotPosition ($spanSlot + 8)
            Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xD1)) # r9d = byte length
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xC0, 0x4C, 0x01, 0xC8)) # rax = base + length
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel # unsigned carry
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0xC1, 0xE8, 0x2F, 0x48, 0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x85 -Label $invalidLabel # endpoint must be lower-canonical
            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0))
            Emit-JumpConditional -ConditionCode 0x88 -Label $invalidLabel # negative index
            Emit-Bytes -Bytes ([byte[]]@(0x44, 0x39, 0xC8)) # cmp eax,r9d
            Emit-JumpConditional -ConditionCode 0x83 -Label $invalidLabel # index >= length
            # index < length and checked base+length guarantee base+index cannot wrap.
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x01, 0xC0)) # rax = base + index
            Emit-JumpConditional -ConditionCode 0x82 -Label $invalidLabel
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0x00)) # movzx eax, byte ptr [rax]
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

function Assert-SharnouJsonKeys {
    param([object]$Object,[string[]]$Expected,[string]$Context)
    if($null -eq $Object){throw "$Context is missing."}
    $actual=@($Object.PSObject.Properties|ForEach-Object{[string]$_.Name}|Sort-Object -CaseSensitive)
    $expectedSorted=@($Expected|Sort-Object -CaseSensitive)
    if(($actual -join '|') -cne ($expectedSorted -join '|')){throw "$Context contains missing or unknown properties."}
}
function New-CompilerNativeSignature {
    param([string]$Module,[string]$Name,[string[]]$ParameterTypeNames,[string]$ReturnTypeName,[UInt32]$ImportRva,[object]$Manifest)
    $parameters=[System.Collections.Generic.List[object]]::new()
    for($i=0;$i -lt $ParameterTypeNames.Count;$i++){
        $typeName=[string]$ParameterTypeNames[$i];$property=$Manifest.types.PSObject.Properties[$typeName]
        if($null -eq $property){throw "Unknown native ABI type '$typeName'."}
        $descriptor=Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $property.Value
        if($descriptor.Kind -ieq 'Handle'){$sourceType='Handle'}
        elseif($descriptor.AbiClass -ceq 'Integer'){$sourceType='Integer'}
        elseif($descriptor.AbiClass -ceq 'Pointer'){$sourceType='Pointer'}
        else{$sourceType='Unsupported'}
        if($sourceType -eq 'Unsupported'){throw "Unsupported parameter type in $Module!$Name."}
        $parameters.Add([pscustomobject]@{Ordinal=$i;Name="arg$i";Type=$sourceType;CanonicalType=$descriptor.CanonicalType;TypeDescriptor=$descriptor;AbiClass=$descriptor.AbiClass;WidthBits=$descriptor.WidthBits;Signed=$descriptor.Signed})
    }
    $returnProperty=$Manifest.types.PSObject.Properties[$ReturnTypeName]
    if($null -eq $returnProperty){throw "Unknown native return type '$ReturnTypeName'."}
    $returnDescriptor=Get-SharnouWin64TypeDescriptor -TypeName $ReturnTypeName -TypeDefinition $returnProperty.Value
    if($returnDescriptor.Kind -ieq 'Handle'){$returnSourceType='Handle'}
    elseif($returnDescriptor.AbiClass -ceq 'Integer'){$returnSourceType='Integer'}
    elseif($returnDescriptor.AbiClass -ceq 'Pointer'){$returnSourceType='Pointer'}
    elseif($returnDescriptor.AbiClass -ceq 'Void'){$returnSourceType='Void'}
    else{$returnSourceType='Unsupported'}
    if($returnSourceType -eq 'Unsupported'){throw "Unsupported native return type in $Module!$Name."}
    return [pscustomobject]@{Version=1;Architecture='AMD64';CallingConvention='MicrosoftX64';IsVariadic=$false;Parameters=$parameters.ToArray();ParameterCount=$parameters.Count;ReturnType=$returnSourceType;ReturnCanonicalType=$returnDescriptor.CanonicalType;ReturnWidthBits=$returnDescriptor.WidthBits;ReturnSigned=$returnDescriptor.Signed;ReturnDescriptor=$returnDescriptor;ImportModule=$Module;ImportName=$Name;ImportRva=$ImportRva}
}
function Load-SharnouNativeAbiManifest {
    $path=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeImports.v1.json'))
    if(-not(Test-Path -LiteralPath $path -PathType Leaf)){throw "Required native ABI manifest is missing: $path"}
    $m=[IO.File]::ReadAllText($path,[Text.Encoding]::UTF8)|ConvertFrom-Json
    Assert-SharnouJsonKeys $m @('schema','contractVersion','target','callingConvention','allowedModules','types','imports') 'Native import manifest'
    if($m.schema -cne 'sharnou.native.win64-imports.v1' -or [int]$m.contractVersion -ne 1){throw 'Unsupported native import schema/version.'}
    Assert-SharnouJsonKeys $m.target @('architecture','format','pointerSize') 'Native target'
    if($m.target.architecture -cne 'AMD64' -or $m.target.format -cne 'PE32+' -or [int]$m.target.pointerSize -ne 8){throw 'Native imports require AMD64 PE32+.'}
    Assert-SharnouJsonKeys $m.callingConvention @('name') 'Native calling convention'
    if($m.callingConvention.name -cne 'MICROSOFT_X64_UNIFIED'){throw 'Only Microsoft x64 unified convention is supported.'}
    if(@($m.allowedModules).Count -ne 1 -or $m.allowedModules[0] -cne 'KERNEL32.dll'){throw 'A4 import allow-list must contain only KERNEL32.dll.'}
    $typeNames=@($m.types.PSObject.Properties|ForEach-Object{[string]$_.Name}|Sort-Object -CaseSensitive)
    if(($typeNames -join '|') -cne 'BOOL|DWORD|HANDLE'){throw 'A4 manifest must contain exactly BOOL, DWORD and HANDLE.'}
    Assert-SharnouJsonKeys $m.types.HANDLE @('kind','size','alignment') 'HANDLE type'
    Assert-SharnouJsonKeys $m.types.DWORD @('kind','size','alignment','signed') 'DWORD type'
    Assert-SharnouJsonKeys $m.types.BOOL @('kind','size','alignment','signed') 'BOOL type'
    if($m.types.HANDLE.kind -cne 'handle' -or [int]$m.types.HANDLE.size -ne 8 -or [int]$m.types.HANDLE.alignment -ne 8){throw 'HANDLE must be 64-bit and 8-byte aligned.'}
    if($m.types.DWORD.kind -cne 'scalar' -or [int]$m.types.DWORD.size -ne 4 -or [int]$m.types.DWORD.alignment -ne 4 -or [bool]$m.types.DWORD.signed){throw 'DWORD must be unsigned 32-bit.'}
    if($m.types.BOOL.kind -cne 'scalar' -or [int]$m.types.BOOL.size -ne 4 -or [int]$m.types.BOOL.alignment -ne 4 -or -not [bool]$m.types.BOOL.signed){throw 'BOOL must be signed 32-bit.'}
    $rules=@{
        GetCurrentProcess=@{Alias='native_GetCurrentProcess';Args=@();Return='HANDLE';Offset=0x178}
        GetProcessId=@{Alias='native_GetProcessId';Args=@('HANDLE');Return='DWORD';Offset=0x180}
        GetCurrentProcessId=@{Alias='native_GetCurrentProcessId';Args=@();Return='DWORD';Offset=0x188}
        IsProcessorFeaturePresent=@{Alias='native_IsProcessorFeaturePresent';Args=@('DWORD');Return='BOOL';Offset=0x190}
    }
    if(@($m.imports).Count -ne 4){throw 'A4 permits exactly four reviewed imports.'}
    $registry=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $seenAliases=[System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $seenOffsets=[System.Collections.Generic.HashSet[int]]::new()
    foreach($entry in $m.imports){
        Assert-SharnouJsonKeys $entry @('module','name','alias','argumentCount','arguments','returnType','iatOffset') 'Import entry'
        if($entry.module -cne 'KERNEL32.dll' -or -not $rules.ContainsKey([string]$entry.name)){throw "Unapproved native import: $($entry.module)!$($entry.name)."}
        $rule=$rules[[string]$entry.name]
        if($entry.alias -cne $rule.Alias -or $entry.returnType -cne $rule.Return -or [int]$entry.iatOffset -ne [int]$rule.Offset){throw "Native import '$($entry.name)' does not match its compiler-owned signature/slot."}
        $argumentTypes=@($rule.Args);$argumentEntries=@($entry.arguments)
        if([int]$entry.argumentCount -ne $argumentTypes.Count -or $argumentEntries.Count -ne $argumentTypes.Count){throw "Wrong native argument count for '$($entry.name)'."}
        for($i=0;$i -lt $argumentEntries.Count;$i++){Assert-SharnouJsonKeys $argumentEntries[$i] @('type') 'Import argument';if($argumentEntries[$i].type -cne $argumentTypes[$i]){throw "Wrong argument type for '$($entry.name)'."}}
        if(-not $seenAliases.Add([string]$entry.alias) -or -not $seenOffsets.Add([int]$entry.iatOffset)){throw 'Native aliases and IAT offsets must be unique.'}
        $key=[string]$entry.module+'!'+[string]$entry.name
        if($registry.ContainsKey($key)){throw "Duplicate native import: $key"}
        $signature=New-CompilerNativeSignature -Module $entry.module -Name $entry.name -ParameterTypeNames $argumentTypes -ReturnTypeName $rule.Return -ImportRva ([UInt32](0x3000+[int]$rule.Offset)) -Manifest $m
        $registry.Add($key,[pscustomobject]@{Module=$entry.module;Name=$entry.name;Alias=$entry.alias;Signature=$signature;ManifestEntry=$entry})
    }
    foreach($name in $rules.Keys){if(-not $registry.ContainsKey('KERNEL32.dll!'+$name)){throw "Missing native import: $name"}}
    return [pscustomobject]@{Manifest=$m;Imports=$registry}
}
function Get-Win64CallPlan {param([object]$Signature,[int]$ArgumentCount);return (Get-SharnouWin64CallPlan -Signature $Signature -ArgumentCount $ArgumentCount)}
function Emit-Win64PlaceNativeCall {
    param([object]$Signature,[int]$BaseDepth,[int]$ArgumentCount,[object]$CallPlan=$null,[System.Collections.IDictionary]$CallsiteRecord=$null)
    $plan=if($null -eq $CallPlan){Get-Win64CallPlan -Signature $Signature -ArgumentCount $ArgumentCount}else{$CallPlan}
    $verifyA4BCallBoundary = [bool]($script:A4BCallBoundaryProbeEnabled -and $script:OutputKind -eq 'Executable')
    $callFrameSize = [int]$plan.FrameSize
    $nonVolatileRegisters = @(
        [pscustomobject]@{Name='RBX';SavePrefix=0x48;LoadPrefix=0x48;SaveModRm=0x9C;LoadModRm=0x9C;ImmediatePrefix=0x48;ImmediateOpcode=0xBB;ComparePrefix=0x4C;CompareModRm=0xDB;SaveOffset=0;Sentinel='BADC0FFEE0DDF00D'},
        [pscustomobject]@{Name='RBP';SavePrefix=0x48;LoadPrefix=0x48;SaveModRm=0xAC;LoadModRm=0xAC;ImmediatePrefix=0x48;ImmediateOpcode=0xBD;ComparePrefix=0x4C;CompareModRm=0xDD;SaveOffset=0;Sentinel='BEEF0BADC0FFEE01'},
        [pscustomobject]@{Name='RSI';SavePrefix=0x48;LoadPrefix=0x48;SaveModRm=0xB4;LoadModRm=0xB4;ImmediatePrefix=0x48;ImmediateOpcode=0xBE;ComparePrefix=0x4C;CompareModRm=0xDE;SaveOffset=0;Sentinel='516A11CE12345678'},
        [pscustomobject]@{Name='RDI';SavePrefix=0x48;LoadPrefix=0x48;SaveModRm=0xBC;LoadModRm=0xBC;ImmediatePrefix=0x48;ImmediateOpcode=0xBF;ComparePrefix=0x4C;CompareModRm=0xDF;SaveOffset=0;Sentinel='D1D1D1D1A5A5A5A5'},
        [pscustomobject]@{Name='R12';SavePrefix=0x4C;LoadPrefix=0x4C;SaveModRm=0xA4;LoadModRm=0xA4;ImmediatePrefix=0x49;ImmediateOpcode=0xBC;ComparePrefix=0x4D;CompareModRm=0xDC;SaveOffset=0;Sentinel='12C0FFEE12345678'},
        [pscustomobject]@{Name='R13';SavePrefix=0x4C;LoadPrefix=0x4C;SaveModRm=0xAC;LoadModRm=0xAC;ImmediatePrefix=0x49;ImmediateOpcode=0xBD;ComparePrefix=0x4D;CompareModRm=0xDD;SaveOffset=0;Sentinel='13C0FFEE23456789'},
        [pscustomobject]@{Name='R14';SavePrefix=0x4C;LoadPrefix=0x4C;SaveModRm=0xB4;LoadModRm=0xB4;ImmediatePrefix=0x49;ImmediateOpcode=0xBE;ComparePrefix=0x4D;CompareModRm=0xDE;SaveOffset=0;Sentinel='14C0FFEE3456789A'},
        [pscustomobject]@{Name='R15';SavePrefix=0x4C;LoadPrefix=0x4C;SaveModRm=0xBC;LoadModRm=0xBC;ImmediatePrefix=0x49;ImmediateOpcode=0xBF;ComparePrefix=0x4D;CompareModRm=0xDF;SaveOffset=0;Sentinel='15C0FFEE456789AB'}
    )
    if($verifyA4BCallBoundary){
        # Reserve a private 64-byte sentinel area plus a saved original-RSP qword
        # after the complete outgoing argument region. It never overlaps home/stack args.
        $callFrameSize = [int]([Math]::Ceiling(([double]$plan.FrameSize + 72.0) / 16.0) * 16)
        for($i=0;$i -lt $nonVolatileRegisters.Count;$i++){
            $nonVolatileRegisters[$i].SaveOffset = [int]$plan.FrameSize + (8*$i)
        }
        # Reserve the next free compiler frame slot as an independent caller-local canary.
        $callerLocalCanarySlot = Get-TempSlotPosition -Depth ($BaseDepth + $ArgumentCount)
        $callerLocalCanaryValue = [Convert]::ToUInt64('C1A0BEEF5A5A0FF1',16)
        Emit-Bytes -Bytes ([byte[]]@(0x49,0xBA));$script:Code.AddRange([BitConverter]::GetBytes([UInt64]$callerLocalCanaryValue)) # mov r10,imm64
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x89,0x95));Emit-I32 -Value (Get-FrameDisp -SlotPosition $callerLocalCanarySlot) # mov [rbp+slot],r10
    }
    if($null -ne $CallsiteRecord){$CallsiteRecord['frameAllocationOffset']=[int]$script:Code.Count;$CallsiteRecord['callFrameSize']=[int]$callFrameSize}
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value $callFrameSize
    if($verifyA4BCallBoundary){
        foreach($register in $nonVolatileRegisters){
            Emit-Bytes -Bytes ([byte[]]@([byte]$register.SavePrefix,0x89,[byte]$register.SaveModRm,0x24))
            Emit-I32 -Value ([int]$register.SaveOffset)
        }
        $originalRspOffset = [int]$plan.FrameSize + 64
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x84,0x24));Emit-I32 -Value $callFrameSize # lea rax,[rsp+frame]
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0x84,0x24));Emit-I32 -Value $originalRspOffset # mov [rsp+saved-rsp],rax
    }
    foreach($placement in $plan.Arguments){
        $slot=Get-TempSlotPosition -Depth ($BaseDepth+[int]$placement.Ordinal);Emit-LoadRaxFrame -SlotPosition $slot
        switch([string]$placement.Extension){
            'SignExtend'{if($placement.WidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0))}elseif($placement.WidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0))}elseif($placement.WidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))}}
            'ZeroExtend'{if($placement.WidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))}elseif($placement.WidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0))}elseif($placement.WidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))}}
        }
        if($placement.Location -eq 'Register'){
            switch([string]$placement.Register){'RCX'{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))}'RDX'{Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2))}'R8'{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0))}'R9'{Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1))}default{throw 'Unsupported Win64 integer argument register.'}}
        }elseif($placement.Location -eq 'Stack'){Emit-StackArgumentRax -Offset ([int]$placement.StackOffset)}else{throw 'Unsupported Win64 argument placement.'}
    }
    if($verifyA4BCallBoundary){
        # Seed each Windows x64 nonvolatile GPR only after all RBP/RSP-relative
        # argument loads have finished; the callee must return every sentinel intact.
        foreach($register in $nonVolatileRegisters){
            $value=[Convert]::ToUInt64([string]$register.Sentinel,16)
            Emit-Bytes -Bytes ([byte[]]@([byte]$register.ImmediatePrefix,[byte]$register.ImmediateOpcode))
            $script:Code.AddRange([BitConverter]::GetBytes([UInt64]$value))
        }
    }
    if($null -ne $CallsiteRecord){$CallsiteRecord['callInstructionOffset']=[int]$script:Code.Count}
    Emit-CallIat -TargetRva ([UInt32]$Signature.ImportRva)
    if($null -ne $CallsiteRecord){$CallsiteRecord['callInstructionEndOffset']=[int]$script:Code.Count}
    if($verifyA4BCallBoundary){
        $restoreFailureLabel=New-UniqueLabel -Prefix 'a4b_nonvolatile_restore_failure'
        $restoreDoneLabel=New-UniqueLabel -Prefix 'a4b_nonvolatile_restore_done'
        foreach($register in $nonVolatileRegisters){
            $value=[Convert]::ToUInt64([string]$register.Sentinel,16)
            Emit-Bytes -Bytes ([byte[]]@(0x49,0xBB));$script:Code.AddRange([BitConverter]::GetBytes([UInt64]$value)) # mov r11,imm64
            Emit-Bytes -Bytes ([byte[]]@([byte]$register.ComparePrefix,0x39,[byte]$register.CompareModRm))
            Emit-JumpConditional -ConditionCode 0x85 -Label $restoreFailureLabel
        }
        foreach($register in $nonVolatileRegisters){
            Emit-Bytes -Bytes ([byte[]]@([byte]$register.LoadPrefix,0x8B,[byte]$register.LoadModRm,0x24))
            Emit-I32 -Value ([int]$register.SaveOffset)
        }
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $callFrameSize
        # The saved pre-call RSP is at [rsp-16] after the frame is released.
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x5C,0x24,0xF0)) # mov r11,[rsp-16]
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x39,0xDC)) # cmp rsp,r11
        Emit-JumpConditional -ConditionCode 0x85 -Label (Get-ActiveFailureLabel)
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x95));Emit-I32 -Value (Get-FrameDisp -SlotPosition $callerLocalCanarySlot) # mov r10,[rbp+slot]
        Emit-Bytes -Bytes ([byte[]]@(0x49,0xBB));$script:Code.AddRange([BitConverter]::GetBytes([UInt64]$callerLocalCanaryValue)) # mov r11,imm64
        Emit-Bytes -Bytes ([byte[]]@(0x4D,0x39,0xDA)) # cmp r10,r11
        Emit-JumpConditional -ConditionCode 0x85 -Label (Get-ActiveFailureLabel)
        Emit-Jump -Label $restoreDoneLabel

        Mark-CodeLabel -Label $restoreFailureLabel
        foreach($register in $nonVolatileRegisters){
            Emit-Bytes -Bytes ([byte[]]@([byte]$register.LoadPrefix,0x8B,[byte]$register.LoadModRm,0x24))
            Emit-I32 -Value ([int]$register.SaveOffset)
        }
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $callFrameSize
        Emit-Jump -Label (Get-ActiveFailureLabel)
        Mark-CodeLabel -Label $restoreDoneLabel
    }else{
        if($null -ne $CallsiteRecord){$CallsiteRecord['frameReleaseOffset']=[int]$script:Code.Count}
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value $callFrameSize
    }
    switch([string]$plan.ReturnExtension){
        'SignExtend'{if($plan.ReturnWidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0))}elseif($plan.ReturnWidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0))}elseif($plan.ReturnWidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))}}
        'ZeroExtend'{if($plan.ReturnWidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))}elseif($plan.ReturnWidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0))}elseif($plan.ReturnWidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))}}
    }
    if($null -ne $CallsiteRecord){$CallsiteRecord['returnNormalizationEndOffset']=[int]$script:Code.Count}
}
function Emit-Win64NativeImportCall {
    param([object]$Node)
    $signature=$Node.Signature
    if($null -eq $signature -or [UInt32]$signature.ImportRva -lt 0x3000 -or [UInt32]$signature.ImportRva -ge 0x4000){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Native import lacks a compiler-owned IAT identity.'}
    $count=[int]$Node.Arguments.Count;$null=Get-Win64CallPlan -Signature $signature -ArgumentCount $count
    $baseDepth=[int]$script:TempDepth
    for($i=0;$i -lt $count;$i++){
        $argument=$Node.Arguments[$i];$parameter=$signature.Parameters[$i]
        if($argument.Type -cne $parameter.Type){Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "Argument $($i+1) of '$($Node.Name)' must be $($parameter.CanonicalType)."}
        if($argument.Type -notin @('Integer','Pointer','Handle','NativePointer<U8>','NativePointer<I32>')){Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "Unsupported native argument representation '$($argument.Type)'."}
        Emit-IntegerExpression -Node $argument
        Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth);$script:TempDepth++
    }
    Emit-Win64PlaceNativeCall -Signature $signature -BaseDepth $baseDepth -ArgumentCount $count
    $script:TempDepth=$baseDepth
}

function Emit-Win64NativeMemoryBorrowCall {
    param([Parameter(Mandatory=$true)][object]$Node)
    if ([string]$Node.AstNodeKind -cne 'NativeMemoryBorrowCall' -or
        [string]$Node.NativeMemoryBorrowModule -cne 'SharnouNativeMemoryProbe.dll' -or
        -not $script:NativeMemoryBorrowImportBySymbol.ContainsKey([string]$Node.NativeMemoryBorrowSymbol)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 call is not bound to the closed native-memory probe import registry.'
    }
    if ($script:OutputKind -ne 'Executable' -or $script:A4BCallBoundaryProbeEnabled) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 calls require executable output and cannot share the A4-B probe IAT profile.'
    }

    $borrowPlan = Get-SharnouNativeMemoryBorrowCallPlan -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$Node.NativeMemoryBorrowModule) -Symbol ([string]$Node.NativeMemoryBorrowSymbol)
    $sourceArguments = @($Node.NativeMemoryBorrowArguments)
    if ([int]$borrowPlan.LogicalParameterCount -ne $sourceArguments.Count -or
        [int]$borrowPlan.AbiArgumentCount -ne @($borrowPlan.Arguments).Count -or
        [int]$borrowPlan.AbiArgumentCount -lt 1 -or [int]$borrowPlan.AbiArgumentCount -gt 6 -or
        [int]$borrowPlan.FrameSize -lt 0x20 -or ([int]$borrowPlan.FrameSize % 16) -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 ABI planner produced an invalid logical/expanded argument or outgoing-frame shape.'
    }

    $import = $script:NativeMemoryBorrowImportBySymbol[[string]$Node.NativeMemoryBorrowSymbol]
    $baseDepth = [int]$script:TempDepth
    $argumentRecords = [System.Collections.Generic.List[object]]::new()
    foreach ($placement in $borrowPlan.Arguments) {
        $sourceMatches = @($sourceArguments | Where-Object { [string]$_.sourceParameter -ceq [string]$placement.SourceParameter })
        if ($sourceMatches.Count -ne 1) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 ABI slot '$($placement.SourceParameter)' does not map to exactly one semantically bound source argument."
        }
        $source = $sourceMatches[0]
        $tempSlot = Get-TempSlotPosition -Depth ($baseDepth + [int]$placement.Ordinal)
        $tempDisp = [int](Get-FrameDisp -SlotPosition $tempSlot)
        $stageStart = [int]$script:Code.Count
        $sourceDisp = $null
        $capacity = $null
        switch ([string]$placement.Role) {
            'data_pointer' {
                if ([string]$placement.SourceKind -ceq 'native_buffer') {
                    if ($null -eq $source.dataPointer -or [string]$source.dataPointer.storageKind -cne 'NativeBufferPayload') {
                        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 buffer '$($placement.SourceParameter)' has no bound compiler-owned payload address."
                    }
                    $sourceSlotPosition = [int]$source.dataPointer.payloadOffset
                    $sourceDisp = [int](Get-FrameDisp -SlotPosition $sourceSlotPosition)
                    Emit-LeaRaxFrame -SlotPosition $sourceSlotPosition
                    $stagingKind = 'NativeBufferPayloadAddress'
                }
                elseif ([string]$placement.SourceKind -ceq 'native_pointer') {
                    if ($null -eq $source.dataPointer -or
                        [string]$source.dataPointer.provenance -notin @('compiler_local','compiler_static_data','borrowed_parameter')) {
                        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 pointer '$($placement.SourceParameter)' has no compiler-verified address provenance."
                    }
                    $pointerSlot = [int]$source.dataPointer.pointerVariableSlot
                    if ($pointerSlot -lt 0) {
                        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 pointer '$($placement.SourceParameter)' has an invalid compiler local slot."
                    }
                    $sourceSlotPosition = [int](0x80 + ($pointerSlot * 16))
                    $sourceDisp = [int](Get-FrameDisp -SlotPosition $sourceSlotPosition)
                    Emit-LoadRaxFrame -SlotPosition $sourceSlotPosition
                    $stagingKind = 'NativePointerVariableValue'
                }
                else {
                    Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 data-pointer slot has unsupported logical source kind '$($placement.SourceKind)'."
                }
                Emit-StoreRaxFrame -SlotPosition $tempSlot
            }
            'length_bytes' {
                if ([string]$placement.SourceKind -cne 'native_buffer' -or
                    $null -eq $source.capacityBytes -or [int]$source.capacityBytes -lt 1 -or [int]$source.capacityBytes -gt 4096) {
                    Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 length slot '$($placement.SourceParameter)' is not sourced from a bounded NativeBuffer capacity."
                }
                $capacity = [int]$source.capacityBytes
                Emit-Bytes -Bytes ([byte[]]@(0xB8))
                Emit-I32 -Value $capacity
                Emit-StoreRaxFrame -SlotPosition $tempSlot
                $stagingKind = 'NativeBufferCapacityImmediate'
            }
            default {
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 encountered unapproved ABI role '$($placement.Role)'."
            }
        }
        $stageEnd = [int]$script:Code.Count
        $argumentRecords.Add([pscustomobject][ordered]@{
            ordinal=[int]$placement.Ordinal
            sourceParameter=[string]$placement.SourceParameter
            sourceKind=[string]$placement.SourceKind
            role=[string]$placement.Role
            canonicalType=[string]$placement.CanonicalType
            location=[string]$placement.Location
            register=[string]$placement.Register
            stackOffset=[int]$placement.StackOffset
            stagingKind=$stagingKind
            stagingStartOffset=$stageStart
            stagingEndOffset=$stageEnd
            sourceFrameDisplacement=$sourceDisp
            temporaryFrameDisplacement=$tempDisp
            payloadOffset=if ([string]$placement.SourceKind -ceq 'native_buffer' -and [string]$placement.Role -ceq 'data_pointer') { [int]$source.dataPointer.payloadOffset } else { $null }
            pointerVariableSlot=if ([string]$placement.SourceKind -ceq 'native_pointer' -and [string]$placement.Role -ceq 'data_pointer') { [int]$source.dataPointer.pointerVariableSlot } else { $null }
            capacityBytes=$capacity
            descriptor=[string]$source.descriptor
            access=[string]$source.access
            elementType=[string]$source.elementType
            elementWidthBytes=[int]$source.elementWidthBytes
            ownerFunctionId=[string]$source.ownerFunctionId
            declaredScopeId=[string]$source.declaredScopeId
            sourceSymbolId=[string]$source.sourceSymbolId
        })
    }

    $callsite = [ordered]@{
        astNodeKind='NativeMemoryBorrowCall'
        module=[string]$import.Module
        symbol=[string]$import.Symbol
        alias=[string]$import.Alias
        functionId=[string]$Node.FunctionId
        sourceFile=[string]$Node.File
        line=[int]$Node.Line
        column=[int]$Node.Column
        iatOffset=[int]$import.ImportOffset
        iatCanonicalRva=[UInt32]$import.ImportRva
        callStartOffset=[int]$argumentRecords[0].stagingStartOffset
        argumentStaging=@($argumentRecords.ToArray())
        abiArgumentCount=[int]$borrowPlan.AbiArgumentCount
        logicalArgumentCount=[int]$borrowPlan.LogicalParameterCount
        shadowSpaceBytes=[int]$borrowPlan.ShadowSpaceBytes
        stackArgumentCount=[int]$borrowPlan.StackArgumentCount
        stackArgumentBytes=[int]$borrowPlan.StackArgumentBytes
        callSiteAlignment=[int]$borrowPlan.CallSiteAlignment
        frameSize=[int]$borrowPlan.FrameSize
        placements=@($borrowPlan.Arguments)
        returnContract=$borrowPlan.ReturnContract
        returnCheck=$null
        failureLabel=[string]$script:ActiveContext.RuntimeFailureLabel
    }
    if ([string]$callsite.functionId -cne [string]$script:ActiveContext.FunctionId) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 code generation crossed the semantic borrow owner function.'
    }
    $callSignature = [pscustomobject]@{ ImportRva=[UInt32]$import.ImportRva }
    Emit-Win64PlaceNativeCall -Signature $callSignature -CallPlan $borrowPlan.CallPlan -BaseDepth $baseDepth -ArgumentCount ([int]$borrowPlan.AbiArgumentCount) -CallsiteRecord $callsite

    $returnMaximum = [string]$borrowPlan.ReturnContract.maximum
    if ($returnMaximum -cne 'not_applicable') {
        $capacityNames = @([regex]::Matches($returnMaximum,'([A-Za-z][A-Za-z0-9]*)\.capacity_bytes') | ForEach-Object { [string]$_.Groups[1].Value })
        if ($capacityNames.Count -eq 0) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 byte-count return contract has no registered NativeBuffer capacity sources.'
        }
        $maximumBytes = [long]::MaxValue
        foreach ($capacityName in $capacityNames) {
            $matches = @($sourceArguments | Where-Object { [string]$_.sourceParameter -ceq $capacityName -and $null -ne $_.capacityBytes })
            if ($matches.Count -ne 1) {
                Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "C5.3 return bound '$capacityName.capacity_bytes' does not resolve to one bound source buffer."
            }
            $maximumBytes = [Math]::Min($maximumBytes,[long]$matches[0].capacityBytes)
        }
        $divisor = [int]$borrowPlan.ReturnContract.divisibleBy
        if ($maximumBytes -lt 1 -or $maximumBytes -gt 4096 -or $divisor -lt 1 -or
            ($divisor -band ($divisor - 1)) -ne 0) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C5.3 return-count bounds or element divisor are outside the supported power-of-two contract.'
        }
        $checkStart = [int]$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x3D))
        Emit-I32 -Value $maximumBytes
        Emit-JumpConditional -ConditionCode 0x87 -Label (Get-ActiveFailureLabel)
        if ($divisor -gt 1) {
            Emit-Bytes -Bytes ([byte[]]@(0xA9))
            Emit-I32 -Value ($divisor - 1)
            Emit-JumpConditional -ConditionCode 0x85 -Label (Get-ActiveFailureLabel)
        }
        $callsite.returnCheck=[pscustomobject][ordered]@{
            kind='bounded_byte_count'
            maximumBytes=[long]$maximumBytes
            capacityParameters=@($capacityNames)
            divisibleBy=$divisor
            mask=($divisor-1)
            startOffset=$checkStart
            endOffset=[int]$script:Code.Count
            failureLabel=[string]$script:ActiveContext.RuntimeFailureLabel
        }
    }
    else {
        $callsite.returnCheck=[pscustomobject][ordered]@{
            kind='unbounded_scalar_value'
            maximumBytes=$null
            capacityParameters=@()
            divisibleBy=$null
            mask=$null
            startOffset=[int]$script:Code.Count
            endOffset=[int]$script:Code.Count
            failureLabel=$null
        }
    }
    $callsite.codeEndOffset=[int]$script:Code.Count
    $script:C5BorrowCallsiteRecords.Add([pscustomobject]$callsite)
}

function Get-Tri02cComBytesSha256 {
    param([byte[]]$Bytes)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()) }
    finally { $sha.Dispose() }
}
function Register-Tri02cComGuidBlob {
    param([Parameter(Mandatory=$true)][string]$InterfaceName)
    if(-not $script:ComInterfaceMap.ContainsKey($InterfaceName)){throw "C.2 rejected unregistered IID '$InterfaceName'."}
    $key='TRI02C_GUID_'+$InterfaceName
    if($script:DataMap.ContainsKey($key)){return $script:DataMap[$key]}
    $guid=[Guid]::Parse([string]$script:ComInterfaceMap[$InterfaceName].iid)
    $bytes=[byte[]]$guid.ToByteArray()
    if($bytes.Length -ne 16){throw 'Registered IID is not exactly 16 bytes.'}
    $aligned=Align-Up -Value ([int]$script:DataLength) -Alignment 16
    if($aligned -gt $script:DataLength){
        $padding=[byte[]]::new($aligned-$script:DataLength)
        $script:DataItems.Add([pscustomobject]@{Value=($key+'_ALIGN');Offset=[int]$script:DataLength;Bytes=$padding})
        $script:DataLength+=$padding.Length
    }
    $item=[pscustomobject]@{Value=$key;Offset=[int]$script:DataLength;Bytes=$bytes;Alignment=16;Kind='RegisteredIID'}
    if(($item.Offset%16)-ne 0){throw 'Registered IID .rdata offset is not 16-byte aligned.'}
    $script:DataItems.Add($item);$script:DataMap.Add($key,$item);$script:DataLength+=16
    return $item
}
function New-Tri02cComScalarDescriptor {
    param([string]$Name,[int]$WidthBits,[bool]$Signed)
    if($WidthBits -notin @(8,16,32,64)){throw "Unsupported scalar width $WidthBits for '$Name'."}
    $extension='None'
    if($WidthBits -lt 64){$extension=if($Signed){'SignExtend'}else{'ZeroExtend'}}
    return [pscustomobject]@{Name=$Name;CanonicalType=$Name;Kind='Scalar';AbiClass='Integer';WidthBits=$WidthBits;Signed=$Signed;Extension=$extension;Supported=$true}
}
function New-Tri02cComPointerDescriptor {
    param([string]$Name)
    return [pscustomobject]@{Name=$Name;CanonicalType=$Name;Kind='Pointer';AbiClass='Pointer';WidthBits=64;Signed=$false;Extension='None';Supported=$true}
}
function New-Tri02cComWin64Signature {
    param([Parameter(Mandatory=$true)][object]$Method)
    $parameters=[Collections.Generic.List[object]]::new()
    $receiverType='ComRef<'+[string]$Method.interface+'>'
    $receiver=New-Tri02cComPointerDescriptor -Name $receiverType
    $parameters.Add([pscustomobject]@{Ordinal=0;Name='this';Type='Pointer';CanonicalType=$receiverType;TypeDescriptor=$receiver;AbiClass='Pointer';WidthBits=64;Signed=$false})
    for($i=0;$i -lt @($Method.parameters).Count;$i++){
        $p=$Method.parameters[$i]
        if([int]$p.abiIndex -ne ($i+1)){throw "Manifest ABI ordinal mismatch in '$($Method.contractId).$($p.name)'."}
        if([string]$p.shape -ceq 'scalar' -or [string]$p.shape -ceq 'bounded_buffer_length'){
            $descriptor=New-Tri02cComScalarDescriptor -Name ([string]$p.type) -WidthBits ([int]$p.widthBits) -Signed ([bool]$p.signed)
        }else{$descriptor=New-Tri02cComPointerDescriptor -Name ([string]$p.type)}
        $parameters.Add([pscustomobject]@{
            Ordinal=($i+1);Name=[string]$p.name;Type=$(if($descriptor.AbiClass -ceq 'Pointer'){'Pointer'}else{'Integer'})
            CanonicalType=[string]$descriptor.CanonicalType;TypeDescriptor=$descriptor
            AbiClass=[string]$descriptor.AbiClass;WidthBits=[int]$descriptor.WidthBits;Signed=[bool]$descriptor.Signed
        })
    }
    $returnDescriptor=if([string]$Method.return.type -match '^(void|VOID)$'){
        [pscustomobject]@{Name='void';CanonicalType='void';Kind='Void';AbiClass='Void';WidthBits=0;Signed=$false;Extension='None';Supported=$true}
    }else{
        New-Tri02cComScalarDescriptor -Name ([string]$Method.return.type) -WidthBits ([int]$Method.return.widthBits) -Signed ([bool]$Method.return.signed)
    }
    return [pscustomobject]@{
        Version=1;Architecture='AMD64';CallingConvention='MicrosoftX64';IsVariadic=$false
        Parameters=$parameters.ToArray();ParameterCount=$parameters.Count;ReturnType=[string]$returnDescriptor.CanonicalType
        ReturnCanonicalType=[string]$returnDescriptor.CanonicalType;ReturnWidthBits=[int]$returnDescriptor.WidthBits
        ReturnSigned=[bool]$returnDescriptor.Signed;ReturnDescriptor=$returnDescriptor
    }
}
function Get-Tri02cComNativeBufferObject {
    param([object]$Node)
    if($null -eq $script:ActiveContext -or $Node.Kind -cne 'Variable' -or [string]$Node.Type -cne 'NativeBuffer<U8>'){return $null}
    $rows=@($script:ActiveContext.NativeBufferLocalObjects|Where-Object{
        [int]$_.source_symbol_id -eq [int]$Node.SymbolId -and
        [string]$_.owner_function_id -ceq [string]$script:ActiveContext.FunctionId -and
        [string]$_.canonical_type -ceq 'NativeBuffer<U8>'
    })
    if($rows.Count -ne 1){return $null}
    return $rows[0]
}
function Assert-Tri02cComBoundedArguments {
    param([object]$Node,[object]$Method)
    $parameters=@($Method.parameters)
    for($i=0;$i -lt $parameters.Count;$i++){
        $p=$parameters[$i]
        if([string]$p.shape -in @('bounded_struct_array_pointer','bounded_com_ref_array','bounded_u32_array_pointer')){
            $countIndex=-1
            for($j=0;$j -lt $parameters.Count;$j++){if([string]$parameters[$j].name -ceq [string]$p.countParameter){$countIndex=$j;break}}
            if($countIndex -lt 0){throw "No count parameter declared for '$($Method.contractId).$($p.name)'."}
            $count=Get-ConstantValue -Node $Node.Arguments[$countIndex]
            if(-not $count.Known -or $count.Type -cne 'Integer' -or [long]$count.Value -lt 0 -or [long]$count.Value -gt [long]$p.maximumCount){
                Throw-SourceError -Line $Node.Arguments[$countIndex].Line -Column $Node.Arguments[$countIndex].Column -Message "C.2 '$($p.name)' extent must be a compile-time count in [0,$($p.maximumCount)]."
            }
        }
        if([string]$p.shape -ceq 'scalar'){
            $hasMinimum=($null -ne $p.PSObject.Properties['minimum'])
            $hasMaximum=($null -ne $p.PSObject.Properties['maximum'])
            $hasConstant=($null -ne $p.PSObject.Properties['constant'])
            if($hasMinimum -or $hasMaximum -or $hasConstant){
                $scalar=Get-ConstantValue -Node $Node.Arguments[$i]
                if(-not $scalar.Known -or $scalar.Type -cne 'Integer'){
                    Throw-SourceError -Line $Node.Arguments[$i].Line -Column $Node.Arguments[$i].Column -Message "C.2 '$($p.name)' requires a compile-time integer under its frozen method contract."
                }
                if($hasMinimum -and [long]$scalar.Value -lt [long]$p.minimum){
                    Throw-SourceError -Line $Node.Arguments[$i].Line -Column $Node.Arguments[$i].Column -Message "C.2 '$($p.name)' is below manifest minimum $($p.minimum)."
                }
                if($hasMaximum -and [long]$scalar.Value -gt [long]$p.maximum){
                    Throw-SourceError -Line $Node.Arguments[$i].Line -Column $Node.Arguments[$i].Column -Message "C.2 '$($p.name)' exceeds manifest maximum $($p.maximum)."
                }
                if($hasConstant -and [long]$scalar.Value -ne [long]$p.constant){
                    Throw-SourceError -Line $Node.Arguments[$i].Line -Column $Node.Arguments[$i].Column -Message "C.2 '$($p.name)' must equal manifest constant $($p.constant)."
                }
            }
        }
        if([string]$p.shape -ceq 'bounded_buffer_length'){
            $pointerIndex=-1
            for($j=0;$j -lt $parameters.Count;$j++){
                $candidateGroup=$parameters[$j].PSObject.Properties['abiGroup']
                $candidateRole=$parameters[$j].PSObject.Properties['abiRole']
                if($null -ne $candidateGroup -and $null -ne $candidateRole -and
                   [string]$candidateGroup.Value -ceq [string]$p.abiGroup -and
                   [string]$candidateRole.Value -ceq 'data_pointer'){
                    $pointerIndex=$j;break
                }
            }
            if($pointerIndex -lt 0){throw "No ABI-grouped buffer pointer for '$($Method.contractId).$($p.name)'."}
            $length=Get-ConstantValue -Node $Node.Arguments[$i]
            $buffer=Get-Tri02cComNativeBufferObject -Node $Node.Arguments[$pointerIndex]
            if(-not $length.Known -or $length.Type -cne 'Integer' -or [long]$length.Value -lt 1 -or [long]$length.Value -gt [long]$p.maximum -or $null -eq $buffer -or [long]$length.Value -gt [long]$buffer.capacity_bytes){
                Throw-SourceError -Line $Node.Arguments[$i].Line -Column $Node.Arguments[$i].Column -Message 'C.2 byte length exceeds its compiler-owned NativeBuffer capacity or manifest maximum.'
            }
        }
    }
}
function Emit-Tri02cComArgumentValue {
    param([object]$Argument,[object]$Parameter,[string]$GenericInterfaceTarget='')
    $type=[string]$Parameter.type
    switch([string]$Parameter.shape){
        'scalar'{
            if([string]$Argument.Type -cne 'Integer'){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 scalar '$($Parameter.name)' requires an integer expression."}
            $descriptor=New-Tri02cComScalarDescriptor -Name $type -WidthBits ([int]$Parameter.widthBits) -Signed ([bool]$Parameter.signed)
            $constant=Get-ConstantValue -Node $Argument
            if($constant.Known){
                $v=[long]$constant.Value
                if($descriptor.Signed -and $descriptor.WidthBits -lt 64){
                    $limit=[long][Math]::Pow(2.0,([int]$descriptor.WidthBits-1))
                    if($v -lt (-$limit) -or $v -gt ($limit-1)){
                        Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "Value is outside signed $($descriptor.WidthBits)-bit range for '$type'."
                    }
                }elseif(-not $descriptor.Signed){
                    if($v -lt 0){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "Negative value is outside unsigned range for '$type'."}
                    if($descriptor.WidthBits -lt 63){
                        $maximum=([long]1 -shl [int]$descriptor.WidthBits)-1
                        if($v -gt $maximum){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "Value is outside unsigned $($descriptor.WidthBits)-bit range for '$type'."}
                    }
                }
            }
            Emit-IntegerExpression -Node $Argument
            return 'ScalarValue'
        }
        'bounded_buffer_length'{
            $constant=Get-ConstantValue -Node $Argument
            if(-not $constant.Known -or $constant.Type -cne 'Integer' -or [long]$constant.Value -lt 1 -or [long]$constant.Value -gt [long]$Parameter.maximum){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' must be a bounded compile-time integer."}
            Emit-IntegerExpression -Node $Argument
            return 'BoundedNativeBufferLength'
        }
        'registered_iid_value'{
            if($Argument.Kind -ceq 'RegisteredIIDExpression'){
                $target=[string]$Argument.TargetInterface
                if($type -cne 'RegisteredIID<T>' -and $type -cne ('RegisteredIID<'+$target+'>')){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message 'RegisteredIID target differs from frozen contract.'}
                $item=Register-Tri02cComGuidBlob -InterfaceName $target
                Emit-DataAddress -DataItem $item
                return ('RegisteredIIDRdataPointer:'+ $target)
            }
            if($Argument.Kind -cne 'Variable' -or [string]$Argument.Type -notmatch '^RegisteredIID<[A-Za-z_][A-Za-z0-9_]*>$'){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' requires RegisteredIID<T>."}
            Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Argument.Slot*16))
            return 'RegisteredIIDParameterPointer'
        }
        'typed_com_ref'{
            if($Argument.Kind -cne 'Variable' -or [string]$Argument.Type -cne $type){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' requires exact $type."}
            Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Argument.Slot*16))
            return 'ComRefPointerValue'
        }
        'typed_com_out_cell'{
            $cell=$Argument
            if($cell.Kind -ceq 'ComOutExpression'){$cell=$cell.Operand}
            $expectedCellType=$type
            if($type -ceq 'ComOut<T>'){
                if([string]::IsNullOrWhiteSpace($GenericInterfaceTarget)){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message 'C.2 generic ComOut<T> has no IID-bound interface target.'}
                $expectedCellType='ComOut<'+$GenericInterfaceTarget+'>'
            }
            if($cell.Kind -cne 'Variable' -or [string]$cell.Type -cne $expectedCellType){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' requires exact caller-owned $expectedCellType cell."}
            # ComOut<T> is a caller-owned, 8-byte cell passed by address. The cell contents are not loaded.
            Emit-LoadRaxFrame -SlotPosition (0x80+([int]$cell.Slot*16))
            return 'CallerOwnedComOutCellAddress'
        }
        'native_struct_ref_pointer'{
            $nativeValue=$type -replace '^NativeStructRef<(.+)>$','NativeStruct<$1>'
            if(([string]$Argument.Type -cne $type -and [string]$Argument.Type -cne $nativeValue) -or $Argument.Kind -cne 'Variable'){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' requires compiler-owned $type storage/reference."}
            Emit-IntegerExpression -Node $Argument
            return 'CompilerValidatedNativeStructPointer'
        }
        'bounded_buffer_pointer'{
            if ($script:C4RuntimeProbeEnabled -and $Argument.Kind -ceq 'Variable' -and [string]$Argument.Type -ceq 'NativeBufferDataRef<U8>' -and $null -ne $Argument.PSObject.Properties['C4IntrinsicId'] -and [string]$Argument.C4IntrinsicId -ceq 'C4I004') {
                Emit-IntegerExpression -Node $Argument
                return 'C4ReadonlyFixtureBundlePointer'
            }
            $buffer=Get-Tri02cComNativeBufferObject -Node $Argument
            if($null -eq $buffer){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message 'C.2 shader bytecode must be a compiler-owned NativeBuffer<U8> local or a direct C4I004 fixture result.'}
            Emit-LeaRaxFrame -SlotPosition ([int]$buffer.payload_offset)
            return 'CompilerOwnedNativeBufferPayloadPointer'
        }
        {$_ -in @('bounded_struct_array_pointer','bounded_com_ref_array','bounded_u32_array_pointer','fixed_float4_pointer')}{
            if($Argument.Kind -cne 'Variable' -or [string]$Argument.Type -cne $type){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 '$($Parameter.name)' requires exact compiler-bound $type."}
            Emit-LoadRaxFrame -SlotPosition (0x80+([int]$Argument.Slot*16))
            return 'CompilerBoundArrayPointer'
        }
        {$_ -in @('null_only_interface_slot','null_only_array')}{
            if($Argument.Kind -cne 'Variable' -or [string]$Argument.Type -cne $type){Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "C.2 null-only '$($Parameter.name)' requires exact $type identity."}
            Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
            return 'ContractNullPointer'
        }
        default{Throw-SourceError -Line $Argument.Line -Column $Argument.Column -Message "No C.2 lowering rule exists for frozen shape '$($Parameter.shape)'."}
    }
}
function Emit-Tri02cComVtableCall {
    param([Parameter(Mandatory=$true)][object]$Node)
    if(-not $script:Tri02cComVtableLoweringEnabled -or $null -eq $script:ActiveContext){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C.2 lowering is unavailable outside its explicit executable profile.'}
    if([string]$Node.FunctionId -cne [string]$script:ActiveContext.FunctionId){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C.2 call crossed its compiler-owned function boundary.'}
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface ([string]$Node.ReceiverInterface) -MethodName ([string]$Node.Name) -Line $Node.Line -Column $Node.Column
    $method=$resolved.Contract
    if([string]$method.contractId -cne [string]$Node.ContractId -or [int]$method.slot -ne [int]$Node.VTableSlot -or @($Node.Arguments).Count -ne @($method.parameters).Count){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'C.2 callsite failed frozen manifest identity/arity revalidation.'}
    Assert-Tri02cComBoundedArguments -Node $Node -Method $method
    $signature=New-Tri02cComWin64Signature -Method $method
    $argumentCount=1+@($Node.Arguments).Count
    $plan=Get-Win64CallPlan -Signature $signature -ArgumentCount $argumentCount
    if([int]$plan.FrameSize -lt 0x20 -or ([int]$plan.FrameSize%16)-ne 0 -or [int]$plan.ShadowSpaceBytes -ne 0x20 -or [int]$plan.CallSiteAlignment -ne 16){throw "Invalid Win64 call frame for '$($method.contractId)'."}
    if([string]$plan.Arguments[0].Register -cne 'RCX'){throw 'C.2 planner did not place this in RCX.'}
    foreach($p in @($method.parameters)){
        $place=$plan.Arguments[[int]$p.abiIndex];$declared=$p.abiLocation
        if(($declared.kind -ceq 'register' -and ($place.Location -cne 'Register' -or [string]$place.Register -cne [string]$declared.register)) -or
           ($declared.kind -ceq 'stack' -and ($place.Location -cne 'Stack' -or [int]$place.StackOffset -ne [int]$declared.callerStackOffsetBytes))){
            throw "Planner placement differs from frozen manifest at '$($method.contractId).$($p.name)'."
        }
    }
    if(([int]$script:ActiveContext.TotalStackDeltaBytes%16)-ne 8){throw 'C.2 callsite cannot prove Win64 stack alignment.'}
    $base=[int]$script:TempDepth;$sequenceStart=[int]$script:Code.Count
    $staging=[Collections.Generic.List[object]]::new()
    $outCellCopies=[Collections.Generic.List[object]]::new()
    $receiver=$Node.Left
    if($receiver.Kind -cne 'Variable' -or [string]$receiver.Type -notmatch '^(ComRef|ComOut)<[A-Za-z_][A-Za-z0-9_]*>$' -or
       [string]$receiver.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
        Throw-SourceError -Line $receiver.Line -Column $receiver.Column -Message 'C.2 receiver must be a direct function-owned ComRef<T>/ComOut<T> variable.'
    }
    $receiverTemp=Get-TempSlotPosition -Depth $script:TempDepth
    $receiverStart=[int]$script:Code.Count
    Emit-LoadRaxFrame -SlotPosition (0x80+([int]$receiver.Slot*16))
    if([string]$receiver.Type -like 'ComOut<*>'){Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x00))}
    Emit-StoreRaxFrame -SlotPosition $receiverTemp
    $staging.Add([pscustomobject][ordered]@{
        ordinal=0;name='this';canonical_type=('ComRef<'+[string]$Node.ReceiverInterface+'>')
        source_symbol=[string]$receiver.Name;source_type=[string]$receiver.Type
        staging_kind=$(if([string]$receiver.Type -like 'ComOut<*>'){'DereferenceCallerOutputCell'}else{'LoadComRefPointer'})
        staging_start_offset=$receiverStart;staging_end_offset=[int]$script:Code.Count
        temporary_frame_displacement=[int](Get-FrameDisp -SlotPosition $receiverTemp)
        location='Register';register='RCX';stack_offset=-1
    })
    $script:TempDepth++
    for($i=0;$i -lt $Node.Arguments.Count;$i++){
        $argument=$Node.Arguments[$i];$parameter=$method.parameters[$i]
        $temp=Get-TempSlotPosition -Depth $script:TempDepth
        $stageStart=[int]$script:Code.Count
        $argumentName=''
        if($argument.PSObject.Properties['Name']){$argumentName=[string]$argument.Name}
        if([string]$parameter.shape -ceq 'typed_com_out_cell'){
            $cell=$argument
            if($cell.Kind -ceq 'ComOutExpression'){$cell=$cell.Operand}
            $expectedCellType=[string]$parameter.type
            if($expectedCellType -ceq 'ComOut<T>'){
                if([string]::IsNullOrWhiteSpace([string]$Node.GenericInterfaceTarget)){
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C.2 generic ComOut<T> output cell has no matching QueryInterface IID target.'
                }
                $expectedCellType='ComOut<'+[string]$Node.GenericInterfaceTarget+'>'
            }
            if($null -eq $cell -or $cell.Kind -cne 'Variable' -or [string]$cell.Type -cne $expectedCellType -or
               [string]$cell.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "C.2 '$($parameter.name)' requires the matching function-owned $expectedCellType cell."
            }
            # A fresh 16-byte-aligned scratch slot supplies the required 8-byte
            # zero-initialized native output cell. Pass its address, not contents.
            Emit-StoreZero64Frame -SlotPosition $temp
            $argumentName=[string]$cell.Name
            $stagingKind='ZeroInitializedLocalComOutCellAddress'
            $outCellCopies.Add([pscustomobject]@{
                ordinal=[int]($i+1);source_symbol=[string]$cell.Name;source_slot_position=(0x80+([int]$cell.Slot*16))
                local_cell_slot_position=[int]$temp;local_cell_displacement=[int](Get-FrameDisp -SlotPosition $temp)
            })
        }else{
            $stagingKind=Emit-Tri02cComArgumentValue -Argument $argument -Parameter $parameter -GenericInterfaceTarget ([string]$Node.GenericInterfaceTarget)
            Emit-StoreRaxFrame -SlotPosition $temp
        }
        $place=$plan.Arguments[$i+1]
        $staging.Add([pscustomobject][ordered]@{
            ordinal=[int]$place.Ordinal;name=[string]$parameter.name;canonical_type=[string]$parameter.type
            source_symbol=$argumentName;source_type=[string]$argument.Type;staging_kind=$stagingKind
            shape=[string]$parameter.shape;staging_start_offset=$stageStart;staging_end_offset=[int]$script:Code.Count
            temporary_frame_displacement=[int](Get-FrameDisp -SlotPosition $temp)
            location=[string]$place.Location;register=[string]$place.Register;stack_offset=[int]$place.StackOffset
        })
        $script:TempDepth++
    }
    $frameAllocationOffset=[int]$script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC));Emit-I32 -Value ([int]$plan.FrameSize)
    $placements=[Collections.Generic.List[object]]::new()
    foreach($place in $plan.Arguments){
        $temp=Get-TempSlotPosition -Depth ($base+[int]$place.Ordinal)
        $localOut=@($outCellCopies|Where-Object{[int]$_.ordinal -eq [int]$place.Ordinal})
        if($localOut.Count -eq 1){Emit-LeaRaxFrame -SlotPosition $temp}else{Emit-LoadRaxFrame -SlotPosition $temp}
        switch([string]$place.Extension){
            'SignExtend'{if($place.WidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0))}elseif($place.WidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0))}elseif($place.WidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))}}
            'ZeroExtend'{if($place.WidthBits -eq 8){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0))}elseif($place.WidthBits -eq 16){Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0))}elseif($place.WidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))}}
        }
        if($place.Location -ceq 'Register'){Emit-MoveRaxToWin64ArgumentRegister -RegisterIndex ([int]$place.Ordinal)}
        elseif($place.Location -ceq 'Stack'){Emit-StackArgumentRax -Offset ([int]$place.StackOffset)}
        else{throw "Unknown Win64 placement '$($place.Location)'."}
        $placements.Add([pscustomobject][ordered]@{
            ordinal=[int]$place.Ordinal;name=[string]$place.Name;canonical_type=[string]$place.CanonicalType
            abi_class=[string]$place.AbiClass;width_bits=[int]$place.WidthBits;signed=[bool]$place.Signed
            extension=[string]$place.Extension;location=[string]$place.Location
            register=[string]$place.Register;stack_offset=[int]$place.StackOffset
        })
    }
    $vtableOffset=[int]$script:Code.Count
    # Correct AMD64 encoding: MOV R10,[RCX] = 4C 8B 11.
    Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x11))
    $callOffset=[int]$script:Code.Count;$displacement=[int]([int]$method.slot*8)
    if($displacement -le 0x7F){Emit-Bytes -Bytes ([byte[]]@(0x41,0xFF,0x52,[byte]$displacement))}
    else{Emit-Bytes -Bytes ([byte[]]@(0x41,0xFF,0x92));Emit-I32 -Value $displacement}
    $callEnd=[int]$script:Code.Count
    $copyBackRecords=[Collections.Generic.List[object]]::new()
    foreach($outCell in $outCellCopies){
        $copyStart=[int]$script:Code.Count
        # Keep EAX (HRESULT/ULONG) intact. R10 receives the caller cell address,
        # R11 receives the fresh local cell contents, then [R10] is updated.
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x95));Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$outCell.source_slot_position))
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x9D));Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$outCell.local_cell_slot_position))
        Emit-Bytes -Bytes ([byte[]]@(0x4D,0x89,0x1A))
        $copyBackRecords.Add([pscustomobject][ordered]@{
            ordinal=[int]$outCell.ordinal;source_symbol=[string]$outCell.source_symbol
            caller_cell_pointer_displacement=[int](Get-FrameDisp -SlotPosition ([int]$outCell.source_slot_position))
            local_cell_displacement=[int]$outCell.local_cell_displacement
            copyback_start_offset=$copyStart;copyback_end_offset=[int]$script:Code.Count
            instruction_bytes_hex='';instruction_sha256=''
        })
    }
    $frameReleaseOffset=[int]$script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4));Emit-I32 -Value ([int]$plan.FrameSize)
    if([string]$plan.ReturnExtension -ceq 'SignExtend' -and [int]$plan.ReturnWidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0))}
    elseif([string]$plan.ReturnExtension -ceq 'ZeroExtend' -and [int]$plan.ReturnWidthBits -eq 32){Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0))}
    $returnEnd=[int]$script:Code.Count;$script:TempDepth=$base
    $script:Tri02cComCallsiteRecords.Add([pscustomobject][ordered]@{
        contract_id=[string]$method.contractId;receiver_interface=[string]$Node.ReceiverInterface
        declaring_interface=[string]$resolved.DeclaringInterface;inherited_dispatch=[bool]$resolved.IsInherited
        receiver_symbol=[string]$receiver.Name;receiver_type=[string]$receiver.Type
        function_id=[string]$script:ActiveContext.FunctionId;source_line=[int]$Node.Line;source_column=[int]$Node.Column
        vtable_slot=[int]$method.slot;slot_displacement_bytes=$displacement;argument_count=$argumentCount
        outgoing_frame_size=[int]$plan.FrameSize;shadow_space_bytes=[int]$plan.ShadowSpaceBytes
        stack_argument_count=[int]$plan.StackArgumentCount;stack_argument_bytes=[int]$plan.StackArgumentBytes
        call_site_alignment=[int]$plan.CallSiteAlignment
        sequence_start_offset=$sequenceStart;frame_allocation_offset=$frameAllocationOffset
        vtable_load_offset=$vtableOffset;call_instruction_offset=$callOffset
        call_instruction_end_offset=$callEnd;frame_release_offset=$frameReleaseOffset
        return_normalization_end_offset=$returnEnd;sequence_end_offset=$returnEnd
        staging=@($staging.ToArray());placements=@($placements.ToArray());out_cell_copybacks=@($copyBackRecords.ToArray())
        return_type=[string]$method.return.type;return_width_bits=[int]$method.return.widthBits
        return_signed=$method.return.signed;machine_code_lowering=$true
    })
}

function Emit-IntegerExpression {
    param([object] $Node)
    switch ($Node.Kind) {
        'Integer' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([long]$Node.Value); return }
        'NullPointer' { Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)); return } # xor eax,eax; zero-extends the full RAX pointer value.
        'AddressOf' {
            if ([string]$Node.Provenance -ceq 'compiler_local') {
                if ([string]$Node.FrameId -cne [string]$script:ActiveContext.FunctionId) { throw 'Address-of code generation crossed a function/frame ownership boundary.' }
                Emit-LeaRaxFrame -SlotPosition ([int](0x80 + ([int]$Node.Slot * 16)))
                return
            }
            if ([string]$Node.Provenance -ceq 'compiler_static_data') {
                $staticItem = Register-DataConstant -Value ([string]$Node.StaticDataValue)
                Emit-DataAddress -DataItem $staticItem
                return
            }
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Address-of expression has unsupported or missing compiler provenance.'
        }
        'Variable' {
            $slotPosition = 0x80 + ([int]$Node.Slot * 16)
            if ($Node.Type -eq 'Integer') { Emit-LoadEaxFrame -SlotPosition $slotPosition; return }
            if ([string]$Node.Type -match '^(ComRef|RegisteredIID)<[A-Za-z_][A-Za-z0-9_]*>$') { Emit-LoadRaxFrame -SlotPosition $slotPosition; return }
            if ((Test-SharnouNativePointerSourceType -TypeName ([string]$Node.Type)) -or ([string]$Node.Type -eq 'Pointer') -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Node.Type)) -or ($script:C4RuntimeProbeEnabled -and [string]$Node.Type -ceq 'NativeBufferDataRef<U8>')) { Emit-LoadRaxFrame -SlotPosition $slotPosition; return }
            if(Test-SharnouNativeStructSourceType -TypeName ([string]$Node.Type)){
                $object=Get-NativeStructLocalObjectBySymbol -SymbolId ([int]$Node.SymbolId)
                if([string]$object.target_struct -cne [string]$Node.NativeStructLayoutDescriptor.Name){throw 'NativeStruct local descriptor/object identity mismatch during address lowering.'}
                $addressInstructionOffset=[int]$script:Code.Count
                Emit-LeaRaxFrame -SlotPosition ([int]$object.frame_offset)
                $script:ActiveContext.NativeStructAddressEvents.Add([pscustomobject][ordered]@{
                    kind='local_struct_address'
                    instruction_offset=$addressInstructionOffset
                    source_symbol_id=[int]$object.source_symbol_id
                    source_local=[string]$object.name
                    target_struct=[string]$object.target_struct
                    frame_offset=[int]$object.frame_offset
                    frame_displacement=[int](Get-FrameDisp -SlotPosition ([int]$object.frame_offset))
                    address_kind='NativeStructRefArgumentOrDump'
                })
                return
            }
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Internal type error: integer, pointer, or compiler-owned NativeStruct address expression expected, found '$($Node.Type)'."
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
        'RegisteredIIDExpression' {
            if(-not $script:Tri02cComVtableLoweringEnabled){Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Registered IID materialization requires explicit C.2 lowering mode.'}
            $item=Register-Tri02cComGuidBlob -InterfaceName ([string]$Node.TargetInterface)
            Emit-DataAddress -DataItem $item
            return
        }
        'ComMethodCall' {
            if ([string]$Node.Type -ceq 'Void') { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Void COM methods must be emitted as statements.' }
            Emit-Tri02cComVtableCall -Node $Node
            return
        }
        'Call' {
            if (-not [string]::IsNullOrEmpty([string]$Node.Builtin)) {
                Emit-BuiltinCall -Node $Node
                if($script:ActiveContext.NativeBufferLocalObjects.Count -gt 0){
                    $resultSlot=Get-TempSlotPosition -Depth $script:TempDepth
                    Emit-StoreRaxFrame -SlotPosition $resultSlot
                    Emit-NativeBufferCallCheckpoint -CheckpointKind ('builtin:'+[string]$Node.Name)
                    Emit-LoadRaxFrame -SlotPosition $resultSlot
                }
                return
            }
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
                } elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$argument.Type) -or $argument.Type -eq 'Pointer' -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$argument.Type)) -or (Test-SharnouNativeStructSourceType -TypeName ([string]$argument.Type))) {
                    Emit-IntegerExpression -Node $argument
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
                } elseif (Test-SharnouNativePointerSourceType -TypeName $parameterType -or $parameterType -eq 'Pointer' -or (Test-SharnouNativeStructRefSourceType -TypeName $parameterType)) {
                    if ($registerIndex -gt 3) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Native pointer/handle argument does not fit the four Windows x64 integer argument registers.' }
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
            if($script:ActiveContext.NativeBufferLocalObjects.Count -gt 0){
                $resultSlot=Get-TempSlotPosition -Depth $script:TempDepth
                Emit-StoreRaxFrame -SlotPosition $resultSlot
                Emit-NativeBufferCallCheckpoint -CheckpointKind ('function:'+[string]$Node.Name)
                Emit-LoadRaxFrame -SlotPosition $resultSlot
            }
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

function Add-NativeBufferGuardEvent {
    param([string]$Kind,[object]$Object=$null,[string]$Side='',[int]$Start,[int]$End,[int]$ScopeId=-1,[string]$FailureLabel='',[object]$FrameOffset=$null,[int]$ByteCount=0)
    if ($null -eq $script:ActiveContext -or $null -eq $script:ActiveContext.NativeBufferGuardEvents) { throw 'NativeBuffer guard event has no owning function context.' }
    if ($End -le $Start -or $Start -lt [int]$script:ActiveContext.CodeStartOffset -or $End -gt $script:Code.Count) { throw "Invalid NativeBuffer guard event range: $Kind $Start..$End." }
    $script:ActiveContext.NativeBufferGuardEvents.Add([pscustomobject][ordered]@{
        kind=$Kind
        source_symbol_id=if ($null -eq $Object) { $null } else { [int]$Object.source_symbol_id }
        source_name=if ($null -eq $Object) { $null } else { [string]$Object.source_name }
        owner_scope_id=if ($null -eq $Object) { $null } else { [int]$Object.owner_scope_id }
        function_id=[string]$script:ActiveContext.FunctionId
        side=if ([string]::IsNullOrEmpty($Side)) { $null } else { $Side }
        frame_offset=$FrameOffset
        byte_count=[int]$ByteCount
        scope_id=if ($ScopeId -lt 0) { $null } else { $ScopeId }
        failure_label=if ([string]::IsNullOrEmpty($FailureLabel)) { $null } else { $FailureLabel }
        code_start_offset=[int]$Start
        code_end_offset=[int]$End
    })
}
function Get-NativeBufferObjectBySymbol {
    param([int]$SymbolId)
    if ($null -eq $script:ActiveContext) { throw 'NativeBuffer lookup requires an active frame context.' }
    $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq $SymbolId })
    if ($matches.Count -ne 1) { throw "NativeBuffer symbol $SymbolId has no unique compiler-owned local object in frame $($script:ActiveContext.FunctionId)." }
    return $matches[0]
}
function Emit-NativeBufferPayloadZeroInitialize {
    param([object]$Object)
    $capacity=[int]$Object.capacity_bytes
    if($capacity -lt 1 -or $capacity -gt 4096){throw "NativeBuffer payload zero-initialization capacity is invalid: $capacity."}
    $startOffset=[int]$Object.payload_offset
    $offset=$startOffset
    $remaining=$capacity
    $start=$script:Code.Count
    # Clear EAX/RAX once, then write exactly the planned payload extent.
    # No payload byte is read; no store may cross into the trailing guard.
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    while($remaining -ge 8){
        Emit-StoreRaxFrame -SlotPosition $offset
        $offset+=8;$remaining-=8
    }
    if($remaining -ge 4){
        Emit-Bytes -Bytes ([byte[]]@(0x89,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition $offset)
        $offset+=4;$remaining-=4
    }
    while($remaining -gt 0){
        Emit-Bytes -Bytes ([byte[]]@(0xC6,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition $offset)
        Emit-Bytes -Bytes ([byte[]]@(0x00))
        $offset++;$remaining--
    }
    if($offset -ne ($startOffset+$capacity)){throw 'NativeBuffer payload zero-initialization did not cover exactly the declared byte capacity.'}
    Add-NativeBufferGuardEvent -Kind 'payload_zero_initialize' -Object $Object -Start $start -End $script:Code.Count -FrameOffset $startOffset -ByteCount $capacity
}
function Emit-NativeBufferGuardInitialize {
    param([object]$Object)
    $start=$script:Code.Count
    Emit-StoreImm64Frame -SlotPosition ([int]$Object.leading_guard_offset) -Value ([Convert]::ToUInt64([string]$script:NativeBufferGuardProfile.leading_words[0],16))
    Emit-StoreImm64Frame -SlotPosition ([int]$Object.leading_guard_offset+8) -Value ([Convert]::ToUInt64([string]$script:NativeBufferGuardProfile.leading_words[1],16))
    Add-NativeBufferGuardEvent -Kind 'guard_initialize' -Object $Object -Side 'leading' -Start $start -End $script:Code.Count -FrameOffset ([int]$Object.leading_guard_offset)
    $start=$script:Code.Count
    Emit-StoreImm64Frame -SlotPosition ([int]$Object.trailing_guard_offset) -Value ([Convert]::ToUInt64([string]$script:NativeBufferGuardProfile.trailing_words[0],16))
    Emit-StoreImm64Frame -SlotPosition ([int]$Object.trailing_guard_offset+8) -Value ([Convert]::ToUInt64([string]$script:NativeBufferGuardProfile.trailing_words[1],16))
    Add-NativeBufferGuardEvent -Kind 'guard_initialize' -Object $Object -Side 'trailing' -Start $start -End $script:Code.Count -FrameOffset ([int]$Object.trailing_guard_offset)
}
function Emit-NativeBufferGuardCheck {
    param([object]$Object,[ValidateSet('leading','trailing')][string]$Side)
    if ($Side -eq 'leading') {
        $base=[int]$Object.leading_guard_offset
        $words=$script:NativeBufferGuardProfile.leading_words
        $failureLabel=[string]$script:ActiveContext.NativeBufferGuardLeadingFailureLabel
    } else {
        $base=[int]$Object.trailing_guard_offset
        $words=$script:NativeBufferGuardProfile.trailing_words
        $failureLabel=[string]$script:ActiveContext.NativeBufferGuardTrailingFailureLabel
    }
    $start=$script:Code.Count
    for($i=0;$i -lt 2;$i++){
        Emit-LoadRaxFrame -SlotPosition ($base+($i*8))
        Emit-Bytes -Bytes ([byte[]]@(0x49,0xBB))
        $script:Code.AddRange([BitConverter]::GetBytes([Convert]::ToUInt64([string]$words[$i],16)))
        Emit-Bytes -Bytes ([byte[]]@(0x4C,0x39,0xD8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failureLabel
    }
    Add-NativeBufferGuardEvent -Kind 'guard_verify' -Object $Object -Side $Side -Start $start -End $script:Code.Count -FrameOffset $base -FailureLabel $failureLabel
}
function Emit-NativeBufferDescriptorReset {
    param([object]$Context)
    foreach($object in $Context.NativeBufferLocalObjects){
        $start=$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
        Emit-StoreRaxFrame -SlotPosition ([int]$object.descriptor_pointer_offset)
        Emit-StoreRaxFrame -SlotPosition ([int]$object.descriptor_capacity_offset)
        Add-NativeBufferGuardEvent -Kind 'descriptor_reset' -Object $object -Start $start -End $script:Code.Count
    }
}
function Emit-NativeBufferDescriptorClear {
    param([object]$Object)
    $start=$script:Code.Count
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Emit-StoreRaxFrame -SlotPosition ([int]$Object.descriptor_pointer_offset)
    Emit-StoreRaxFrame -SlotPosition ([int]$Object.descriptor_capacity_offset)
    Add-NativeBufferGuardEvent -Kind 'descriptor_clear' -Object $Object -Start $start -End $script:Code.Count
}
function Emit-NativeBufferScopeCleanup {
    param([int]$ScopeId)
    if ($ScopeId -lt 0 -or $null -eq $script:ActiveContext) { return }
    $objects=@($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.owner_scope_id -eq $ScopeId })
    foreach($object in $objects){
        $scopeStart=$script:Code.Count
        Emit-NativeBufferGuardCheck -Object $object -Side 'leading'
        Emit-NativeBufferGuardCheck -Object $object -Side 'trailing'
        Emit-NativeBufferDescriptorClear -Object $object
        Add-NativeBufferGuardEvent -Kind 'scope_cleanup' -Object $object -ScopeId $ScopeId -Start $scopeStart -End $script:Code.Count
    }
}
function Emit-NativeBufferVerifyAllActive {
    if ($null -eq $script:ActiveContext -or $script:ActiveContext.NativeBufferLocalObjects.Count -eq 0) { return }
    foreach($object in $script:ActiveContext.NativeBufferLocalObjects){
        $skip=New-UniqueLabel -Prefix 'nb_guard_inactive'
        $start=$script:Code.Count
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xBD))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$object.descriptor_pointer_offset))
        Emit-Bytes -Bytes ([byte[]]@(0x00))
        Emit-JumpConditional -ConditionCode 0x84 -Label $skip
        Emit-NativeBufferGuardCheck -Object $object -Side 'leading'
        Emit-NativeBufferGuardCheck -Object $object -Side 'trailing'
        Emit-NativeBufferDescriptorClear -Object $object
        Mark-CodeLabel -Label $skip
        Add-NativeBufferGuardEvent -Kind 'fallback_active_guard_cleanup' -Object $object -Start $start -End $script:Code.Count
    }
}
function Emit-NativeBufferCallCheckpoint {
    param([string]$CheckpointKind)
    if($null -eq $script:ActiveContext -or $script:ActiveContext.NativeBufferLocalObjects.Count -eq 0){return}
    foreach($object in $script:ActiveContext.NativeBufferLocalObjects){
        $start=$script:Code.Count
        $skip=New-UniqueLabel -Prefix 'nb_guard_checkpoint_inactive'
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xBD))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$object.descriptor_pointer_offset))
        Emit-Bytes -Bytes ([byte[]]@(0x00))
        Emit-JumpConditional -ConditionCode 0x84 -Label $skip
        Emit-NativeBufferGuardCheck -Object $object -Side 'leading'
        Emit-NativeBufferGuardCheck -Object $object -Side 'trailing'
        Mark-CodeLabel -Label $skip
        Add-NativeBufferGuardEvent -Kind 'call_checkpoint' -Object $object -Side $CheckpointKind -Start $start -End $script:Code.Count
    }
}
function Emit-NativeBufferTestCorruption {
    param([object]$Node)
    if (-not $script:NativeBufferGuardTestIntrinsicsEnabled) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'NativeBuffer guard corruption is available only under the explicit test-only compiler switch.' }
    if ($Node.Arguments.Count -ne 1 -or $Node.Arguments[0].Kind -cne 'Variable' -or [int]$Node.Arguments[0].SymbolId -le 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Test corruption requires one direct NativeBuffer local identifier.'
    }
    $object=Get-NativeBufferObjectBySymbol -SymbolId ([int]$Node.Arguments[0].SymbolId)
    $leading=([string]$Node.Builtin -ceq 'NativeBufferGuardCorruptLeading')
    $side=if($leading){'leading'}else{'trailing'}
    $offset=if($leading){[int]$object.leading_guard_offset}else{[int]$object.trailing_guard_offset}
    $start=$script:Code.Count
    Emit-StoreImm64Frame -SlotPosition $offset -Value ([UInt64]0)
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Add-NativeBufferGuardEvent -Kind 'test_only_corruption' -Object $object -Side $side -Start $start -End $script:Code.Count -FrameOffset $offset
}
function Emit-NativeBufferGuardFailureStubs {
    param([object]$Context)
    if ($Context.NativeBufferLocalObjects.Count -eq 0) { return }
    foreach($item in @(
        [pscustomobject]@{Side='leading';Label=[string]$Context.NativeBufferGuardLeadingFailureLabel;Status=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code},
        [pscustomobject]@{Side='trailing';Label=[string]$Context.NativeBufferGuardTrailingFailureLabel;Status=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code}
    )){
        Mark-CodeLabel -Label $item.Label
        if($item.Side -eq 'leading'){$Context.NativeBufferGuardLeadingFailureOffset=[int]$script:Code.Count}else{$Context.NativeBufferGuardTrailingFailureOffset=[int]$script:Code.Count}
        Emit-Bytes -Bytes ([byte[]]@(0xB9));Emit-I32 -Value ([int]$item.Status)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
        Emit-CallIat -TargetRva ([UInt32]0x3080)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC))
    }
}
function Get-NativeStructLocalObjectBySymbol {
    param([int]$SymbolId)
    if($null -eq $script:ActiveContext){throw 'NativeStruct object lookup has no active frame.'}
    $rows=@($script:ActiveContext.NativeStructLocalObjects|Where-Object{[int]$_.source_symbol_id -eq $SymbolId})
    if($rows.Count -ne 1){throw "NativeStruct object lookup for symbol $SymbolId returned $($rows.Count) objects."}
    return $rows[0]
}
function Emit-NativeStructZeroInitialize {
    param([object]$Context)
    if($Context.NativeStructLocalObjects.Count -eq 0){return}
    if($script:ActiveContext -ne $Context){throw 'NativeStruct zero initialization escaped its owning function.'}
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    foreach($object in $Context.NativeStructLocalObjects){
        $size=[int]$object.size_bytes
        if($size -le 0 -or ($size % 4) -ne 0){throw "Invalid NativeStruct extent for $($object.name)."}
        for($offset=0;$offset -lt $size;$offset+=4){
            $slot=[int]$object.frame_offset+$offset
            if($slot+4 -gt [int]$object.frame_end_offset){throw "NativeStruct zeroing exceeds $($object.name)."}
            $at=[int]$script:Code.Count
            Emit-StoreEaxFrame -SlotPosition $slot
            $Context.NativeStructInitEvents.Add([pscustomobject][ordered]@{
                kind='zero_initialize';instruction_offset=$at;source_symbol_id=[int]$object.source_symbol_id
                target_struct=[string]$object.target_struct;object_offset_bytes=$offset
                frame_offset=$slot;frame_displacement=[int](Get-FrameDisp -SlotPosition $slot)
                width_bytes=4;zero_value=0
            })
        }
    }
}
function Emit-NativeStructFieldStore {
    param([object]$Statement)
    if($null -eq $script:ActiveContext){throw 'NativeStruct field store has no frame owner.'}
    $object=Get-NativeStructLocalObjectBySymbol -SymbolId ([int]$Statement.SymbolId)
    if([string]$object.target_struct -cne [string]$Statement.TargetStruct -or [string]$object.owner_function_id -cne [string]$script:ActiveContext.FunctionId){
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct field store crossed its local-object/function ownership boundary.'
    }
    $offset=[long]$Statement.FieldOffsetBytes
    $width=[int]$Statement.FieldSizeBytes
    if($offset -lt 0 -or $width -notin @(4,8) -or $offset+$width -gt [long]$object.size_bytes){
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct field store exceeds the registered object extent.'
    }
    $frame=[long]$object.frame_offset+$offset
    if($frame+$width -gt [long]$object.frame_end_offset -or $frame+$width -gt [long]$script:ActiveContext.SubAllocationBytes -or $frame -gt [int]::MaxValue){
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct field store escapes the allocated stack frame.'
    }
    if($frame % [int]$Statement.FieldAlignmentBytes -ne 0){
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct field address violates its declared alignment.'
    }
    $value=$Statement.Expression
    $bits=$null
    $sourceKind=''
    if([string]$Statement.FieldType -ceq 'FLOAT'){
        if($value.Kind -cne 'Float'){Throw-SourceError -Line $value.Line -Column $value.Column -Message 'FLOAT store requires an IEEE-754 binary32 literal.'}
        $bits=[UInt32]([BitConverter]::ToUInt32([BitConverter]::GetBytes([single]$value.Value),0))
        $sourceKind='float32_immediate'
        Emit-Bytes -Bytes ([byte[]]@(0xB8))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$bits))
    }elseif($width -eq 4){
        if($value.Type -cne 'Integer'){Throw-SourceError -Line $value.Line -Column $value.Column -Message 'DWORD store requires a 32-bit integer or enum value.'}
        $constant=Get-ConstantValue -Node $value
        if($constant.Known){
            $signedValue=[long]$constant.Value
            if([bool]$Statement.FieldSigned){
                if($signedValue -lt [int]::MinValue -or $signedValue -gt [int]::MaxValue){
                    Throw-SourceError -Line $value.Line -Column $value.Column -Message "Signed 32-bit field '$($Statement.FieldPath)' is outside the INT32 range."
                }
            }else{
                if($signedValue -lt 0 -or $signedValue -gt [long][UInt32]::MaxValue){
                    Throw-SourceError -Line $value.Line -Column $value.Column -Message "Unsigned 32-bit field '$($Statement.FieldPath)' is outside the UINT32 range."
                }
            }
            # Extract the exact little-endian two's-complement/unsigned bit pattern
            # without converting a negative Int32 through UInt64 (which throws in
            # Windows PowerShell). The same immediate encoding is independently
            # decoded from .text and compared with the runtime struct dump.
            $bits=[UInt32]($signedValue -band [long][UInt32]::MaxValue)
        }
        $sourceKind='integer32'
        if($constant.Known){
            Emit-Bytes -Bytes ([byte[]]@(0xB8))
            Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$bits))
        }else{
            Emit-IntegerExpression -Node $value
        }
    }else{
        if($value.Type -notin @('NativePointer<U8>','NativePointer<I32>')){Throw-SourceError -Line $value.Line -Column $value.Column -Message 'QWORD store requires a typed 64-bit NativePointer value.'}
        if($value.Kind -eq 'NullPointer'){$bits=[UInt64]0;$sourceKind='null_pointer64'}else{$sourceKind='typed_pointer64'}
        Emit-IntegerExpression -Node $value
    }
    $instructionOffset=[int]$script:Code.Count
    if($width -eq 4){Emit-StoreEaxFrame -SlotPosition ([int]$frame)}else{Emit-StoreRaxFrame -SlotPosition ([int]$frame)}
    $script:ActiveContext.NativeStructStoreEvents.Add([pscustomobject][ordered]@{
        kind='typed_field_store';instruction_offset=$instructionOffset
        source_symbol_id=[int]$object.source_symbol_id;source_local=[string]$object.name
        target_struct=[string]$object.target_struct;field_path=[string]$Statement.FieldPath
        field_type=[string]$Statement.FieldType;field_offset_bytes=[int]$offset
        field_width_bytes=$width;field_alignment_bytes=[int]$Statement.FieldAlignmentBytes
        frame_offset=[int]$frame;frame_displacement=[int](Get-FrameDisp -SlotPosition ([int]$frame))
        source_kind=$sourceKind;value_bits=$bits;union_selections=@($Statement.UnionSelections)
    })
}
function Emit-NativeStructDump {
    param([object]$Statement)
    $expr=$Statement.Expression
    if($null -eq $script:ActiveContext -or $expr.Kind -cne 'Variable' -or
       (-not (Test-SharnouNativeStructSourceType -TypeName ([string]$expr.Type)) -and -not (Test-SharnouNativeStructRefSourceType -TypeName ([string]$expr.Type)))){
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'dump_struct requires a direct NativeStruct<T> local or NativeStructRef<T> parameter.'
    }
    $h=Get-TempSlotPosition -Depth $script:TempDepth
    $p=Get-TempSlotPosition -Depth ($script:TempDepth+1)
    $w=Get-TempSlotPosition -Depth ($script:TempDepth+2)
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0xF5,0xFF,0xFF,0xFF,0x48,0x83,0xEC,0x20))
    Emit-CallIat -TargetRva ([UInt32]0x3070)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
    Emit-StoreRaxFrame -SlotPosition $h
    Emit-IntegerExpression -Node $expr
    Emit-StoreRaxFrame -SlotPosition $p
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Emit-StoreEaxFrame -SlotPosition $w
    Emit-LoadRaxFrame -SlotPosition $h
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1))
    Emit-LoadRaxFrame -SlotPosition $p
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2,0x41,0xB8))
    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$Statement.SizeBytes))
    Emit-LeaR9Frame -SlotPosition $w
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x30,0x48,0xC7,0x44,0x24,0x20,0,0,0,0))
    $callOffset=[int]$script:Code.Count
    Emit-CallIat -TargetRva ([UInt32]0x3078)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x30,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label (Get-ActiveFailureLabel)
    Emit-LoadEaxFrame -SlotPosition $w
    Emit-Bytes -Bytes ([byte[]]@(0x3D))
    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt32]$Statement.SizeBytes))
    Emit-JumpConditional -ConditionCode 0x85 -Label (Get-ActiveFailureLabel)
    Emit-NativeBufferCallCheckpoint -CheckpointKind 'statement:dump_struct'
    $Statement|Add-Member -NotePropertyName EmittedWriteFileCallOffset -NotePropertyValue $callOffset -Force
}

function Emit-Statement {
    param([object] $Statement)
    switch ($Statement.Kind) {
        'ComCallStatement' { Emit-Tri02cComVtableCall -Node $Statement.Expression; return }
        'C4IntrinsicStatement' {
            if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) { throw 'C4 intrinsic statement reached code generation without the C4 compiler registry.' }
            Emit-SharnouC4IntrinsicCall -Node $Statement.Expression -Registry $script:C4Registry
            return
        }
        'NativeStructFieldStore' { Emit-NativeStructFieldStore -Statement $Statement; return }
        'NativeStructDump' { Emit-NativeStructDump -Statement $Statement; return }
        'Let' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'String') { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Statement.Type)) { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            elseif ($script:C4RuntimeProbeEnabled -and (Test-SharnouC4PointerResultExpression -Expression $Statement.Expression) -and [string]$Statement.Type -ceq [string]$Statement.Expression.Type) {
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
            }
            elseif ([string]$Statement.Type -match '^RegisteredIID<[A-Za-z_][A-Za-z0-9_]*>-not $script:Tri02cComVtableLoweringEnabled){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'RegisteredIID local storage is available only in explicit C.2 lowering mode.'}
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
            }
            elseif (Test-SharnouNativeStructSourceType -TypeName ([string]$Statement.Type)) {
                if($Statement.Expression.Kind -cne 'NativeStructCreate'){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct local binding must use its compiler-owned constructor.'}
                # Payload is compiler-owned frame storage and was zeroed on function entry.
            }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
                Emit-NativeBufferPayloadZeroInitialize -Object $bufferObject
                Emit-NativeBufferGuardInitialize -Object $bufferObject
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'String') { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Statement.Type)) { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Print' {
            if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression }
            else { Emit-PrintString -Node $Statement.Expression }
            Emit-NativeBufferCallCheckpoint -CheckpointKind 'statement:print'
            return
        }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }; Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ScopeId); return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ElseScopeId)
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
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
            Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.BodyScopeId)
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
            'C4Intrinsic' { if ([string]$Node.C4IntrinsicId -ceq 'C4I001') { $null = $Registers.Add('RDI') } }
            'StringEqual' { $null = $Registers.Add('RSI'); $null = $Registers.Add('RDI') }
            'MemoryFill' { $null = $Registers.Add('RDI') }
            'AbiTestRbxClobber' { $null = $Registers.Add('RBX') }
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

function Get-A4C4ContractPath {
 param([string]$Requested,[string]$RelativePath,[string]$Label)
 if(-not [string]::IsNullOrWhiteSpace($Requested)){$p=[IO.Path]::GetFullPath($Requested)}else{$p=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot $RelativePath))}
 if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required $Label is missing: $p"};return $p
}
function Assert-A4C4SortedSet {
 param([string[]]$Actual,[string[]]$Expected,[string]$Context)
 $a=@($Actual|Sort-Object -Unique -CaseSensitive);$e=@($Expected|Sort-Object -Unique -CaseSensitive)
 if(($a -join [char]31) -cne ($e -join [char]31)){$missing=@($e|Where-Object{$_ -notin $a});$extra=@($a|Where-Object{$_ -notin $e});throw "$Context identity mismatch. Missing=[$($missing -join ',')] Extra=[$($extra -join ',')]."}
}
function Initialize-A4C4ScratchPlanningContracts {
 $sp=Get-A4C4ContractPath $NativeScratchContractPath '..\Manifests\NativeScratchContract.v1.json' 'accepted R1.1 scratch contract'
 $tp=Get-A4C4ContractPath $NativeTempContractPath '..\Manifests\NativeTempContract.v1.json' 'R1.2 temporary contract'
 try{$sc=Get-Content -LiteralPath $sp -Raw -Encoding UTF8|ConvertFrom-Json;$tc=Get-Content -LiteralPath $tp -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw "Scratch-planning contract JSON invalid: $($_.Exception.Message)"}
 if([string]$sc.schema -cne 'sharnou.compiler.native-scratch-contract.v1'-or [int]$sc.contract_version -ne 1){throw 'Unsupported accepted NativeScratchContract schema/version.'}
 if([string]$sc.audit.source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$sc.audit.source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeScratchContract does not identify the accepted R1.1 source baseline.'}
 if([int]$sc.audit.frame_limit_bytes -ne 0x100000-or [int]$sc.audit.scratch_base_alignment_bytes -ne 16){throw 'Accepted scratch contract frame/alignment policy changed.'}
 if([int]$sc.maximum_intrinsic_scratch_bytes -ne 4100-or [int]$sc.maximum_aligned_intrinsic_reservation_bytes -ne 4112){throw 'Accepted scratch contract global maximum changed.'}
 if([string]$tc.schema -cne 'sharnou.compiler.native-temp-contract.v1'-or [int]$tc.contract_version -ne 1){throw 'Unsupported NativeTempContract schema/version.'}
 if([string]$tc.source_audit.base_source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$tc.source_audit.base_source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeTempContract is not pinned to the accepted pre-planner emitter source.'}
 $sm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$si=[Collections.Generic.List[string]]::new()
 foreach($e in @($sc.emitter_cases)+@($sc.special_dispatch)){
  $id=[string]$e.builtin;if([string]::IsNullOrWhiteSpace($id)-or $sm.ContainsKey($id)){throw "Duplicate/empty scratch builtin '$id'."}
  $raw=[long]$e.scratch_byte_extent;$al=[long]$e.aligned_extent_bytes;$exp=[long]0;if($raw -gt 0){$exp=[long](Align-Up -Value ([int]$raw) -Alignment 16)}
  if($raw -lt 0-or $al -lt 0-or $al -ne $exp){throw "Invalid scratch extent for '$id'."}
  $maxEnd=[long]0;$regions=@($e.regions)
  foreach($r in $regions){$st=[long]$r.start_offset_bytes;$en=[long]$r.end_offset_exclusive_bytes;if($st -lt 0-or $en -le $st-or $en -gt $raw){throw "Invalid scratch interval for '$id'."};if($en -gt $maxEnd){$maxEnd=$en}}
  if(($raw -eq 0-and $regions.Count -ne 0)-or ($raw -gt 0-and $maxEnd -ne $raw)){throw "Scratch regions do not match declared extent for '$id'."}
  $sm.Add($id,$e);$si.Add($id)
 }
 Assert-A4C4SortedSet $si.ToArray() @($sc.builtin_registry_identities|ForEach-Object{[string]$_}) 'R1.1 builtin registry'
 $tm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$ti=[Collections.Generic.List[string]]::new()
 foreach($e in @($tc.entries)){
  $id=[string]$e.builtin;$mode=[string]$e.evaluation_mode;$fixed=[long]$e.fixed_high_water_slots
  if([string]::IsNullOrWhiteSpace($id)-or $tm.ContainsKey($id)){throw "Duplicate/empty temp builtin '$id'."}
  if($mode -cnotin @('direct','direct_no_eval','staged','native_import','compile_time')){throw "Unknown temp evaluation mode '$mode' for '$id'."}
  if($fixed -lt 0-or $fixed -gt 1024){throw "Invalid temp high-water for '$id'."}
  if(($mode -ceq 'native_import') -ne ($id -ceq 'NativeImport')){throw "NativeImport temp contract rule invalid for '$id'."}
  if(($mode -ceq 'compile_time') -ne ($id -ceq 'NativeBufferCreate')){throw "NativeBufferCreate temp contract rule invalid for '$id'."}
  if([bool]$e.a4b_probe_extra_slot-and $mode -cne 'native_import'){throw "Only NativeImport may request A4-B extra temp ('$id')."}
  $tm.Add($id,$e);$ti.Add($id)
 }
 Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() 'R1.2 temporary contract versus accepted R1.1 builtin set'
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin '$id' has no scratch/temp contract."}}
 $script:A4C4ScratchContractByBuiltin=$sm;$script:A4C4TempContractByBuiltin=$tm
 $script:A4C4ScratchContractSha256=(Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash.ToLowerInvariant()
 $script:A4C4TempContractSha256=(Get-FileHash -LiteralPath $tp -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Add-A4C4ScratchCallSite {
 param([Collections.Generic.List[object]]$Rows,[object]$Node,[string]$Path,[string]$Kind,[string]$Builtin,[string]$Target,[int]$TempNeed,[long]$Raw,[long]$Aligned,[object]$Entry,[string]$SizingMode='none',[object]$LengthConstant=$null)
 $regions=[Collections.Generic.List[object]]::new()
 if($null -ne $Entry){foreach($r in @($Entry.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}}
 $Rows.Add([pscustomobject][ordered]@{ast_path=$Path;call_kind=$Kind;source_file=[string]$Node.File;line=[int]$Node.Line;column=[int]$Node.Column;source_name=[string]$Node.Name;builtin_identity=$Builtin;function_target=$Target;temp_slots_required_from_base=$TempNeed;scratch_byte_extent=[int]$Raw;scratch_aligned_extent_bytes=[int]$Aligned;scratch_sizing_mode=$SizingMode;scratch_length_constant=$LengthConstant;frame_is_separate_for_language_function=[bool]($Kind -ceq 'language_function');regions=@($regions.ToArray())})
}
function Measure-A4C4AstExpressionTempSlots {
 param([object]$Node,[int]$BaseDepth,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 if($null -eq $Node){throw "Null AST expression at $Path."}
 switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @('Integer','Float','String','Variable','AddressOf','NullPointer','NativeStructCreate','ComOutExpression','RegisteredIIDExpression')}{return 0}
  'Unary'{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+'.operand') $CallSites)}
  {$_ -in @('Binary','Comparison')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+'.left') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+'.right') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  'ComMethodCall'{
   $high=1
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites
    $high=[Math]::Max([int]$high,[int]($i+2))
    $high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   return [int]$high
  }
  'Call'{
   $builtin=[string]$Node.Builtin;$kind='language_function';$target='';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin '$builtin' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq 'NativeImport'){'native_import'}elseif($builtin -ceq 'NativeBufferCreate'){'compile_time_intrinsic'}else{'builtin_intrinsic'}
    $mode=[string]$rule.evaluation_mode
    if($mode -ceq 'compile_time'){
     if($builtin -cne 'NativeBufferCreate'-or $argc -ne 1){throw "Invalid compile-time intrinsic AST '$builtin' at $Path."}
     $c=Get-ConstantValue -Node $Node.Arguments[0];if(-not $c.Known-or $c.Type -cne 'Integer'){throw "NativeBufferCreate capacity is not a compile-time integer at $Path."}
    }elseif($mode -ceq 'direct_no_eval'){
     if($builtin -notin @('NativeBufferGuardCorruptLeading','NativeBufferGuardCorruptTrailing')-or $argc -ne 1-or $Node.Arguments[0].Kind -cne 'Variable'){throw "Invalid direct guard intrinsic AST '$builtin' at $Path."}
    }elseif($mode -ceq 'direct'){
     for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] $BaseDepth $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]$n)}
    }elseif($mode -in @('staged','native_import')){
     for($i=0;$i -lt $argc;$i++){
      $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites
      $high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))
     }
     if($mode -ceq 'native_import'){
      if($null -eq $Node.Signature-or @($Node.Signature.Parameters).Count -ne $argc){throw "NativeImport '$($Node.Name)' has no matching typed signature at $Path."}
      if($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall'){
       $c5Plan=Get-SharnouNativeMemoryBorrowCallPlan -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$Node.NativeMemoryBorrowModule) -Symbol ([string]$Node.NativeMemoryBorrowSymbol)
       if([int]$c5Plan.LogicalParameterCount -ne $argc -or [int]$c5Plan.AbiArgumentCount -lt $argc -or [int]$c5Plan.AbiArgumentCount -gt 6){throw "C5 native borrow call '$($Node.Name)' has an invalid expanded Win64 argument count at $Path."}
       $high=[Math]::Max([int]$high,[int]$c5Plan.AbiArgumentCount)
      }
      if([bool]$rule.a4b_probe_extra_slot-and $script:A4BCallBoundaryProbeEnabled-and $script:OutputKind -eq 'Executable'){$high=[Math]::Max([int]$high,[int]($argc+1))}
     }
    }else{throw "Unsupported temp evaluation mode '$mode' for '$builtin'."}
    $high=[Math]::Max([int]$high,[int]$rule.fixed_high_water_slots)
   }else{
    if(-not $script:Functions.ContainsKey([string]$Node.Name)){throw "Call '$($Node.Name)' is not a known language function at $Path."}
    $callee=$script:Functions[[string]$Node.Name];if(@($callee.Parameters).Count -ne $argc){throw "Language call '$($Node.Name)' argument count mismatch at $Path."}
    $target=[string]$callee.Context.FunctionId;if([string]::IsNullOrEmpty($target)){$target='function:'+ [string]$callee.Index+':'+[string]$callee.Name}
    for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))}
   }
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeBufferRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeStructRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   $raw=if($null -eq $entry){[long]0}else{[long]$entry.scratch_byte_extent}
   $al=if($null -eq $entry){[long]0}else{[long]$entry.aligned_extent_bytes}
   $entryForCallSite=$entry
   $sizingMode=if($null -eq $entry){'none'}else{'contract'}
   $lengthConstant=$null
   if($builtin -ceq 'MemoryFill'){
    if($argc -ne 2){throw "MemoryFill AST at $Path must have exactly two arguments."}
    if([long]$entry.scratch_byte_extent -ne 4096 -or [long]$entry.aligned_extent_bytes -ne 4096){throw 'MemoryFill scratch contract maximum must remain 4096 bytes.'}
    $lengthValue=Get-ConstantValue -Node $Node.Arguments[0]
    if($lengthValue.Known -and $lengthValue.Type -ceq 'Integer'){
     $requestedLength=[long]$lengthValue.Value
     if($requestedLength -ge 0 -and $requestedLength -le 4096){
      $lengthConstant=[int]$requestedLength
      $raw=$requestedLength
      $al=if($raw -eq 0){[long]0}else{[long](Align-Up -Value ([int]$raw) -Alignment 0x10)}
      $sizingMode='constant_length'
      $regions=[Collections.Generic.List[object]]::new()
      if($raw -gt 0){
       foreach($region in @($entry.regions)){
        $regionStart=[long]$region.start_offset_bytes
        $regionEnd=[Math]::Min([long]$region.end_offset_exclusive_bytes,$raw)
        if($regionStart -lt $regionEnd){
         $regions.Add([pscustomobject][ordered]@{name=[string]$region.name;start_offset_bytes=[int]$regionStart;end_offset_exclusive_bytes=[int]$regionEnd;operation=[string]$region.operation;alignment_bytes=[int]$region.alignment_bytes})
        }
       }
      }
      $entryForCallSite=[pscustomobject]@{regions=@($regions.ToArray())}
     }else{$sizingMode='contract_maximum'}
    }else{$sizingMode='contract_maximum'}
   }
   Add-A4C4ScratchCallSite $CallSites $Node $Path $kind $builtin $target $high $raw $al $entryForCallSite $sizingMode $lengthConstant
   return [int]$high
  }
  default{throw "Unsupported AST expression kind '$($Node.Kind)' at $Path; planner fails closed."}
 }
}
function Measure-A4C4AstStatementsTempSlots {
 param([object[]]$Statements,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 $high=0
 for($i=0;$i -lt @($Statements).Count;$i++){
  $s=$Statements[$i];$p="$Path.statements[$i]";$need=0
  switch -CaseSensitive ([string]$s.Kind){
   'NativeStructDump'{$need=3}
   {$_ -in @('Let','Assign','Print','Return','ComCallStatement')}{
    if($null -ne $s.Expression){
     if($s.Kind -eq 'Let'-and ([string]$s.Type).StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)){
      if($s.Expression.Kind -cne 'Call'-or [string]$s.Expression.Builtin -cne 'NativeBufferCreate'){throw "NativeBuffer local at $p is not a compiler-owned constructor AST."}
      $null=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites
     }else{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites}
    }
   }
   'NativeStructFieldStore'{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.field_value') $CallSites}
   'NativeStructDump'{$need=3}
   'Block'{$need=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.block') $CallSites}
   'If'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $t=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.then') $CallSites
    $e=Measure-A4C4AstStatementsTempSlots @($s.ElseStatements) $Context ($p+'.else') $CallSites
    $need=[Math]::Max([int]$c,[int]$t);$need=[Math]::Max([int]$need,[int]$e)
   }
   'While'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $b=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.body') $CallSites
    $need=[Math]::Max([int]$c,[int]$b)
   }
   default{throw "Unsupported AST statement kind '$($s.Kind)' at $p; planner fails closed."}
  }
  $high=[Math]::Max([int]$high,[int]$need)
 }
 return [int]$high
}
function Measure-FunctionScratchDemand {
 param([Parameter(Mandatory=$true)][object]$Context,[object[]]$BodyStatements,[object]$ReturnExpression=$null)
 $calls=[Collections.Generic.List[object]]::new()
 $temps=Measure-A4C4AstStatementsTempSlots $BodyStatements $Context 'body' $calls
 if($null -ne $ReturnExpression){$r=Measure-A4C4AstExpressionTempSlots $ReturnExpression 0 $Context 'return' $calls;$temps=[Math]::Max([int]$temps,[int]$r)}
 $raw=[long]0;$aligned=[long]0
 foreach($c in $calls){if([long]$c.scratch_byte_extent -gt $raw){$raw=[long]$c.scratch_byte_extent};if([long]$c.scratch_aligned_extent_bytes -gt $aligned){$aligned=[long]$c.scratch_aligned_extent_bytes}}
 if($temps -lt 0-or $temps -gt 1024){throw "AST temp high-water outside supported range: $temps."}
 $scratchPos=[long](0x80+([long]$Context.SlotCount*16)+([long]$temps*16));$scratchEnd=$scratchPos+$aligned
 if($scratchPos -lt 0x80-or $scratchPos -gt 0x100000-or $scratchEnd -gt 0x100000){throw "AST scratch extent exceeds 1 MiB: base=0x$('{0:X}'-f $scratchPos) end=0x$('{0:X}'-f $scratchEnd)."}
 $rows=[Collections.Generic.List[object]]::new()
 foreach($c in $calls){
  $regions=[Collections.Generic.List[object]]::new()
  foreach($r in @($c.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;absolute_start_offset=[long]($scratchPos+[long]$r.start_offset_bytes);absolute_end_offset_exclusive=[long]($scratchPos+[long]$r.end_offset_exclusive_bytes);operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}
  $rows.Add([pscustomobject][ordered]@{ast_path=$c.ast_path;call_kind=$c.call_kind;source_file=$c.source_file;line=$c.line;column=$c.column;source_name=$c.source_name;builtin_identity=$c.builtin_identity;function_target=$c.function_target;temp_slots_required_from_base=$c.temp_slots_required_from_base;scratch_byte_extent=$c.scratch_byte_extent;scratch_aligned_extent_bytes=$c.scratch_aligned_extent_bytes;scratch_sizing_mode=$c.scratch_sizing_mode;scratch_length_constant=$c.scratch_length_constant;frame_is_separate_for_language_function=$c.frame_is_separate_for_language_function;regions=@($regions.ToArray())})
 }
 $plan=[pscustomobject][ordered]@{
  schema='sharnou.compiler.ast-scratch-plan.v1';contract_version=1;function_id=[string]$Context.FunctionId;slot_count=[int]$Context.SlotCount
  temp_high_water_slots=[int]$temps;temporary_storage_bytes=[int]($temps*16);scratch_position=[int]$scratchPos
  scratch_byte_demand=[int]$raw;scratch_aligned_demand_bytes=[int]$aligned;scratch_end_offset=[long]$scratchEnd;frame_limit_bytes=0x100000
  native_buffer_storage_separate=$true;outgoing_call_frames_separate=$true;scratch_contract_sha256=$script:A4C4ScratchContractSha256;temporary_contract_sha256=$script:A4C4TempContractSha256
  ast_call_site_count=[int]$rows.Count;ast_call_sites=@($rows.ToArray())
 }
 $json=ConvertTo-Json -InputObject $plan -Depth 80 -Compress;$sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $plan|Add-Member -NotePropertyName plan_sha256 -NotePropertyValue $digest
 return $plan
}

function Set-FrameSize {
    param([object] $Context, [object[]] $BodyStatements, [object] $ReturnExpression = $null)
    $plan=Measure-FunctionScratchDemand -Context $Context -BodyStatements $BodyStatements -ReturnExpression $ReturnExpression
    $Context.TempSlots=[int]$plan.temp_high_water_slots
    $Context.TempHighWaterSlots=[int]$plan.temp_high_water_slots
    $Context.ScratchPosition=[int]$plan.scratch_position
    $Context.ScratchDemandBytes=[int]$plan.scratch_byte_demand
    $Context.ScratchAlignedDemandBytes=[int]$plan.scratch_aligned_demand_bytes
    $Context.ScratchPlan=$plan
    $scratchEnd=[long]$plan.scratch_end_offset
    if($Context.NativeBufferRequests.Count -gt 0){$baseRequired=[int](Align-Up -Value ([int][Math]::Max([long]0x100,$scratchEnd)) -Alignment 0x10)}
    else{$baseRequired=[int][Math]::Max([long]0xF8,$scratchEnd)}
    $required=$baseRequired
    $Context.NativeBufferFrameLayout = $null
    $Context.NativeBufferLocalObjects.Clear()
    if ($Context.NativeBufferRequests.Count -gt 0) {
        if ($script:OutputKind -ne 'Executable') { throw 'NativeBuffer guard lifecycle v1 is supported only in executable images; DLL/leaf exports are excluded.' }
        $layout = New-SharnouNativeBufferFrameLayout -FunctionId ([string]$Context.FunctionId) -FrameBaseOffset ([long]$baseRequired) -Buffers ($Context.NativeBufferRequests.ToArray())
        $null = Test-SharnouNativeBufferFrameLayout -Layout $layout
        $Context.NativeBufferFrameLayout = $layout
        foreach ($request in $Context.NativeBufferRequests) {
            $object = New-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -SymbolId ([int]$request.symbol_id)
            $null = Test-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -Object $object
            $Context.NativeBufferLocalObjects.Add($object)
        }
        $labelOwner = ([string]$Context.FunctionId -replace '[^A-Za-z0-9_]','_')
        $Context.NativeBufferGuardLeadingFailureLabel = '__nb_guard_leading_fail_' + $labelOwner
        $Context.NativeBufferGuardTrailingFailureLabel = '__nb_guard_trailing_fail_' + $labelOwner
        $required = [int][Math]::Max([long]$baseRequired,[long]$layout.frame_end_offset)
    }
    $Context.NativeStructFrameLayout=$null
    $Context.NativeStructLocalObjects.Clear()
    if($Context.NativeStructRequests.Count -gt 0){
        if($script:OutputKind -ne 'Executable'){throw 'TRI-0.2B NativeStruct stack objects are supported only in executable images.'}
        [long]$structCursor=$required
        $structStart=$structCursor
        $structRows=[Collections.Generic.List[object]]::new()
        foreach($request in @($Context.NativeStructRequests.ToArray()|Sort-Object symbol_id)){
            $size=[long]$request.size_bytes
            $alignment=[int]$request.alignment_bytes
            if($size -le 0 -or $size -gt 0x100000 -or $alignment -notin @(4,8)){
                throw "Invalid NativeStruct size/alignment for '$($request.target_struct)'."
            }
            $structCursor=[long](Align-Up -Value ([int]$structCursor) -Alignment $alignment)
            $start=[long]$structCursor
            $end=$start+$size
            if($end -gt 0x100000 -or $end -le $start){throw "NativeStruct '$($request.name)' exceeds the one-megabyte frame limit."}
            $object=[pscustomobject][ordered]@{
                source_symbol_id=[int]$request.symbol_id
                name=[string]$request.name
                target_struct=[string]$request.target_struct
                size_bytes=[int]$size
                alignment_bytes=$alignment
                frame_offset=[int]$start
                frame_end_offset=[int]$end
                frame_displacement=[int]($start-0xF0)
                owner_scope_id=[int]$request.owner_scope_id
                owner_function_id=[string]$request.owner_function_id
                zero_initialize=$true
            }
            if($object.frame_offset % $alignment -ne 0){throw "NativeStruct '$($request.name)' received a misaligned frame offset."}
            if([string]$object.owner_function_id -cne [string]$Context.FunctionId){throw "NativeStruct '$($request.name)' crossed a function frame ownership boundary."}
            $Context.NativeStructLocalObjects.Add($object)
            $structRows.Add($object)
            $structCursor=$end
        }
        $Context.NativeStructFrameLayout=[pscustomobject][ordered]@{
            schema='sharnou.compiler.native-struct-frame-layout.v1'
            function_id=[string]$Context.FunctionId
            frame_base_offset=[long]$structStart
            frame_end_offset=[long]$structCursor
            allocated_bytes=[long]($structCursor-$structStart)
            object_count=$structRows.Count
            objects=@($structRows.ToArray())
            pointer_only_abi=$true
            by_value_allowed=$false
        }
        $required=[int](Align-Up -Value ([int]$structCursor) -Alignment 16)
    }
    $extraPushCount = [int]$Context.SavedNonvolatileRegisters.Count
    $subAllocation = (Align-Up -Value ($required + (8 * $extraPushCount)) -Alignment 0x10) - (8 * $extraPushCount)
    if ($subAllocation -lt $required -or $subAllocation -le 0xF0 -or ($subAllocation % 8) -ne 0) {
        throw "Invalid unwindable stack allocation: required=$required extra_pushes=$extraPushCount allocation=$subAllocation."
    }
    if ($subAllocation -gt 0x100000) { throw "Function or main frame is too large: $subAllocation bytes." }
    if ($required -gt 0x100000) { throw "Function or main frame required-local extent exceeds 1 MiB: $required bytes." }
    $Context.RequiredLocalBytes = $required
    $Context.SubAllocationBytes = [int]$subAllocation
    $Context.FrameSize = [int]$subAllocation
    $Context.TotalStackDeltaBytes = [int](8 * (1 + $extraPushCount) + $subAllocation)
    if (($Context.TotalStackDeltaBytes % 16) -ne 8) { throw 'Windows x64 stack-alignment invariant failed after nonvolatile pushes and local allocation.' }

    if ($Context.NativeBufferLocalObjects.Count -gt 0 -and ([string]::IsNullOrEmpty($Context.NativeBufferGuardLeadingFailureLabel) -or [string]::IsNullOrEmpty($Context.NativeBufferGuardTrailingFailureLabel))) { throw 'NativeBuffer frame has no distinct leading/trailing guard-failure routes.' }
    foreach($object in $Context.NativeStructLocalObjects){
        if([int]$object.frame_end_offset -gt $Context.RequiredLocalBytes -or [int]$object.frame_end_offset -gt $Context.SubAllocationBytes){
            throw "NativeStruct '$($object.name)' escapes the final compiler-owned frame allocation."
        }
    }
}
function Bind-SharnouNativeMemoryBorrowCalls {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Contexts)

    $contextById = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($context in $Contexts) {
        $id = [string]$context.FunctionId
        if ($contextById.ContainsKey($id)) { throw "Duplicate compiler function context '$id'." }
        $contextById.Add($id,$context)
    }

    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($call in $script:NativeMemoryBorrowCalls) {
        $functionId = [string]$call.FunctionId
        if (-not $contextById.ContainsKey($functionId)) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has no owning compiler frame.'
        }
        $context = $contextById[$functionId]
        $signature = $call.NativeMemoryBorrowSignature
        $parameters = @($signature.SourceParameters)
        $activeScopes = @($call.ActiveLexicalScopeIds | ForEach-Object { [string]$_ })
        if ($activeScopes.Count -eq 0 -or @($call.Arguments).Count -ne $parameters.Count) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has incomplete lexical-scope or logical-argument metadata.'
        }

        $validatedArguments = [System.Collections.Generic.List[object]]::new()
        $auditArguments = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            $argument = $call.Arguments[$i]
            if ($argument.Kind -cne 'Variable' -or [int]$argument.SymbolId -le 0) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow arguments must be direct, compiler-owned variable references.'
            }
            if ([string]$argument.OwnerFunctionId -cne $functionId -or [string]$argument.OwnerScopeId -cnotin $activeScopes) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow argument crosses a function or lexical-scope ownership boundary.'
            }
            if ([string]$argument.Type -cne [string]$parameter.type) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "C5 logical argument '$($parameter.name)' has the wrong canonical source type."
            }

            $kind = [string]$parameter.kind
            if ($kind -ceq 'native_buffer') {
                $matches = @($context.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$argument.SymbolId })
                if ($matches.Count -ne 1) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' does not resolve to exactly one C4 compiler-owned local object."
                }
                $object = $matches[0]
                if ([string]$object.owner_function_id -cne $functionId -or
                    [int]$object.owner_scope_id -ne [int]$argument.OwnerScopeId -or
                    [string]$object.owner_scope_id -cnotin $activeScopes -or
                    [string]$object.canonical_type -cne [string]$parameter.type -or
                    [string]$object.element_type -cne [string]$parameter.elementType -or
                    [int]$object.element_width_bytes -ne [int]$parameter.elementWidthBytes -or
                    [string]$object.access -cne [string]$parameter.access -or
                    [string]$object.memory_descriptor_variant_name -cne [string]$parameter.descriptor -or
                    [string]$object.borrow -cne 'synchronous_call' -or
                    [string]$object.lifetime -cne 'lexical_scope' -or
                    [bool]$object.nullable) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' violates the registered type, descriptor, access, owner, capacity or lifetime contract."
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativeBufferVariable'
                    type=[string]$object.canonical_type
                    descriptor=[string]$object.memory_descriptor_variant_name
                    elementType=[string]$object.element_type
                    elementWidthBytes=[int]$object.element_width_bytes
                    access=[string]$object.access
                    nullable=$false
                    borrow=[string]$object.borrow
                    lifetime=[string]$object.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=[int]$object.capacity_bytes
                    elementCount=[int]$object.element_count
                    symbolId=[string]$object.source_symbol_id
                    ownerFunctionId=[string]$object.owner_function_id
                    declaredScopeId=[string]$object.owner_scope_id
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance='compiler_local'
                    storageKind='NativeBufferPayload'
                    frameId=[string]$object.frame_id
                    ownerFunctionId=[string]$object.owner_function_id
                    ownerScopeId=[int]$object.owner_scope_id
                    sourceSymbolId=[int]$object.source_symbol_id
                    payloadOffset=[int]$object.payload_offset
                    descriptorOffset=[int]$object.descriptor_offset
                    descriptorPointerOffset=[int]$object.descriptor_pointer_offset
                    descriptorCapacityOffset=[int]$object.descriptor_capacity_offset
                    frameBaseRegister='RBP'
                    frameDisplacement=[int]([int]$object.payload_offset - 0xF0)
                    capacityBytes=[int]$object.capacity_bytes
                    capacitySource='same_native_buffer_local_object'
                }
            }
            elseif ($kind -ceq 'native_pointer') {
                $origin = [string]$argument.Provenance
                if ($origin -notin @('compiler_local','compiler_static_data','borrowed_parameter')) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer argument has no compiler-verified provenance.'
                }
                if ($origin -cne 'compiler_static_data' -and
                    ([string]$argument.PointeeOwnerFunctionId -cne $functionId -or
                     [string]$argument.FrameId -cne $functionId -or
                     [string]$argument.PointeeOwnerScopeId -cnotin $activeScopes)) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee escapes its owning function or lexical lifetime.'
                }
                if ($origin -ceq 'compiler_local') {
                    $pointeeOffset = 0x80 + (16 * [int]$argument.PointeeSlot)
                    if ([int]$argument.PointeeSlot -lt 0 -or ($pointeeOffset % [int]$parameter.minimumAlignment) -ne 0) {
                        Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee does not meet the registered alignment requirement.'
                    }
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativePointerVariable'
                    type=[string]$parameter.type
                    descriptor=[string]$parameter.descriptor
                    elementType=[string]$parameter.elementType
                    elementWidthBytes=[int]$parameter.elementWidthBytes
                    access=[string]$parameter.access
                    nullable=$false
                    borrow=[string]$parameter.borrow
                    lifetime=[string]$parameter.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=$null
                    elementCount=$null
                    symbolId=[string]$argument.SymbolId
                    ownerFunctionId=$functionId
                    declaredScopeId=[string]$argument.OwnerScopeId
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance=$origin
                    storageKind=if ($origin -ceq 'compiler_static_data') { 'StaticReadOnlyData' } else { 'NativePointerPointee' }
                    pointerVariableSymbolId=[int]$argument.SymbolId
                    pointerVariableSlot=[int]$argument.Slot
                    pointerVariableOwnerScopeId=[int]$argument.OwnerScopeId
                    pointeeSymbolId=[int]$argument.PointeeSymbolId
                    pointeeOwnerScopeId=[int]$argument.PointeeOwnerScopeId
                    pointeeOwnerFunctionId=[string]$argument.PointeeOwnerFunctionId
                    pointeeFrameId=[string]$argument.FrameId
                    pointeeSlot=[int]$argument.PointeeSlot
                    minimumAlignment=[int]$parameter.minimumAlignment
                }
            }
            else {
                Throw-SourceError -Line $call.Line -Column $call.Column -Message "C5 registry contains unsupported source parameter kind '$kind'."
            }

            $validatedArguments.Add($normalized)
            $auditArguments.Add([pscustomobject][ordered]@{
                astNodeKind='NativeMemoryBorrowArg'
                argumentOrdinal=$i
                sourceAstNodeKind=[string]$argument.Kind
                sourceParameter=[string]$parameter.name
                sourceSymbol=[string]$argument.Name
                sourceSymbolId=[int]$argument.SymbolId
                kind=$kind
                type=[string]$normalized.type
                descriptor=[string]$normalized.descriptor
                access=[string]$normalized.access
                elementType=[string]$normalized.elementType
                elementWidthBytes=[int]$normalized.elementWidthBytes
                minimumAlignment=[int]$normalized.minimumAlignment
                nullable=$false
                borrow=[string]$normalized.borrow
                lifetime=[string]$normalized.lifetime
                capacityBytes=$normalized.capacityBytes
                elementCount=$normalized.elementCount
                ownerFunctionId=[string]$normalized.ownerFunctionId
                declaredScopeId=[string]$normalized.declaredScopeId
                dataPointer=$dataPointer
            })
        }

        $null = Assert-SharnouNativeMemoryBorrowAstArguments -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$call.NativeMemoryBorrowModule) -Symbol ([string]$call.NativeMemoryBorrowSymbol) -AstArguments ($validatedArguments.ToArray()) -CallSiteContext ([pscustomobject]@{
            ownerFunctionId=$functionId
            activeLexicalScopeIds=@($activeScopes)
        })
        $call | Add-Member -NotePropertyName NativeMemoryBorrowArguments -NotePropertyValue ($auditArguments.ToArray())
        $records.Add([pscustomobject][ordered]@{
            astNodeKind='NativeMemoryBorrowCall'
            module=[string]$call.NativeMemoryBorrowModule
            symbol=[string]$call.NativeMemoryBorrowSymbol
            alias=[string]$call.NativeMemoryBorrowAlias
            functionId=$functionId
            sourceFile=[string]$call.File
            line=[int]$call.Line
            column=[int]$call.Column
            activeLexicalScopeIds=@($activeScopes)
            logicalArgumentCount=$validatedArguments.Count
            arguments=@($auditArguments.ToArray())
            returnContract=$signature.ReturnContract
            executionStatus='C5_AST_BOUND_NO_EMISSION'
        })
    }
    return $records.ToArray()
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
            } elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Function.Parameters[$i].Type) -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Function.Parameters[$i].Type))) {
                # HANDLE and NativePointer<T> are full-width Win64 pointer-class values.
                # Never home these through the 32-bit integer argument registers.
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'Native pointer/handle parameter exceeds Windows x64 argument registers.' }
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
    $expectedCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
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
foreach ($stalePath in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), ($outputFullPath + '.native-types.json'), ($outputFullPath + '.nc3b3a.json'), ($outputFullPath + '.unwindinfo.bin'), ($outputFullPath + '.unwindinfo.json'), ($outputFullPath + '.unwind-linkmap.json'), ($outputFullPath + '.native-buffers.json'), ($outputFullPath + '.native-buffer-guards.json'), ($outputFullPath + '.c5-borrow-ast.json'), ($outputFullPath + '.c5-borrow-calls.json'), ($outputFullPath + '.tri02b-struct-ast.json'))) {
    if (Test-Path -LiteralPath $stalePath) { Remove-Item -LiteralPath $stalePath -Force }
}

$script:OutputKind = $OutputKind
$script:EnableInternalAbiTestIntrinsics = [bool]$EnableInternalAbiTestIntrinsics
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:NativeTypeRegistry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
$script:NativeTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:NativeStructLayoutManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11StructLayouts.v1.json'))
$script:NativeStructLayoutSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11StructLayouts.v1.schema.json'))
$script:NativeStructLayoutRegistry = Read-SharnouWin64StructLayoutRegistry -ManifestPath $script:NativeStructLayoutManifestPath -SchemaPath $script:NativeStructLayoutSchemaPath
$script:NativeStructRefUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:Win64ComManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11ComContracts.v1.json'))
$script:Win64ComSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11ComContracts.v1.schema.json'))
$script:Win64ComContractValidation = Test-SharnouWin64ComContract -ManifestPath $script:Win64ComManifestPath -SchemaPath $script:Win64ComSchemaPath
if ($script:Win64ComContractValidation.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $script:Win64ComContractValidation.interface_count -ne 16 -or $script:Win64ComContractValidation.method_count -ne 26) { throw 'TRI-0.2C requires the frozen 16-interface / 26-method TRI-0.2A contract.' }
$script:Win64ComManifest = Get-Content -LiteralPath $script:Win64ComManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
$script:ComInterfaceMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$script:ComMethodMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach ($comInterface in @($script:Win64ComManifest.interfaces)) { $script:ComInterfaceMap.Add([string]$comInterface.name,$comInterface) }
foreach ($comMethod in @($script:Win64ComManifest.methods)) { $script:ComMethodMap.Add([string]$comMethod.contractId,$comMethod) }
$script:ComTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:ComMethodCallRecords = [System.Collections.Generic.List[object]]::new()
$script:ComExpressionRecords = [System.Collections.Generic.List[object]]::new()
. (Join-Path $PSScriptRoot 'SharnouC1ComMethodSyntax.ps1')
. (Join-Path $PSScriptRoot 'SharnouC1ComOwnership.ps1')
$script:ComDiagnosticOutputPath = $outputFullPath + '.tri02c-com-diagnostics.json'
if (Test-Path -LiteralPath $script:ComDiagnosticOutputPath) { Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force }
$script:C4CodeUnit = $null
$script:C4Registry = $null
$script:C4PolicyPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbePolicy.v1.json'))
$script:C4FramePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbeFrame.v4_1.json'))
if ($script:C4RuntimeProbeEnabled) {
    foreach ($requiredC4Path in @($script:C4PolicyPath,$script:C4FramePath,$script:Win64ComManifestPath)) {
        if (-not (Test-Path -LiteralPath $requiredC4Path -PathType Leaf)) { throw "Required C4 runtime-probe contract input is missing: $requiredC4Path" }
    }
    $c4DispatcherModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4ComDispatcher.ps1'))
    $c4IntrinsicsModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4Intrinsics.ps1'))
    if (-not (Test-Path -LiteralPath $c4DispatcherModule -PathType Leaf) -or -not (Test-Path -LiteralPath $c4IntrinsicsModule -PathType Leaf)) {
        throw 'C4 runtime-probe producer modules are incomplete.'
    }
    . $c4DispatcherModule
    . $c4IntrinsicsModule
    $script:C4Policy = Get-Content -LiteralPath $script:C4PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4Frame = Get-Content -LiteralPath $script:C4FramePath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4CodeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath $script:C4PolicyPath -FrameManifestPath $script:C4FramePath -ComContractsPath $script:Win64ComManifestPath
    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit
}
$script:NativeMemoryBorrowManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemoryBorrowSignatures.v1.json'))
$script:NativeMemoryBorrowRegistry = Read-SharnouNativeMemoryBorrowManifest -Path $script:NativeMemoryBorrowManifestPath
foreach ($borrowSignature in $script:NativeMemoryBorrowRegistry.Signatures.Values) {
    $borrowAlias = [string]$borrowSignature.Alias
    if ([string]::IsNullOrWhiteSpace($borrowAlias) -or $script:NativeMemoryBorrowAliases.ContainsKey($borrowAlias)) { throw "C5 native-memory borrow registry contains an empty or duplicate alias '$borrowAlias'." }
    $script:NativeMemoryBorrowAliases.Add($borrowAlias,$borrowSignature)
}
# The C5 validator imports its shared ABI dependency inside its own manifest-loader
# scope. Restore Stage0's direct Win64 ABI command exports for the main parser/emitter.
Import-Module -Name $script:Win64AbiModulePath -Force -ErrorAction Stop
$script:NativeMemoryBorrowImportOrder = @('SharnouProbeReadU8Span','SharnouProbeWriteU8Span','SharnouProbeTransformI32Span','SharnouProbeCopyU8Pair','SharnouProbeMergeThreeBuffers','SharnouProbeReadU8Single','SharnouProbeReadWriteI32Single')
for ($borrowImportIndex=0; $borrowImportIndex -lt $script:NativeMemoryBorrowImportOrder.Count; $borrowImportIndex++) {
    $borrowImportSymbol=[string]$script:NativeMemoryBorrowImportOrder[$borrowImportIndex]
    $borrowImportSignature=Resolve-SharnouNativeMemoryBorrowSignature -Registry $script:NativeMemoryBorrowRegistry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $borrowImportSymbol
    $borrowImportOffset=[int](0x1A0+($borrowImportIndex*8))
    $borrowImportEntry=[pscustomobject][ordered]@{Module=[string]$borrowImportSignature.Module;Symbol=$borrowImportSymbol;Alias=[string]$borrowImportSignature.Alias;ImportOffset=$borrowImportOffset;ImportRva=[UInt32](0x3000+$borrowImportOffset);Ordinal=$borrowImportIndex}
    $script:NativeMemoryBorrowImportEntries.Add($borrowImportEntry)
    $script:NativeMemoryBorrowImportBySymbol.Add($borrowImportSymbol,$borrowImportEntry)
}
$script:NativeAbiManifest = Load-SharnouNativeAbiManifest
$script:NativeImports = $script:NativeAbiManifest.Imports
foreach ($borrowAlias in $script:NativeMemoryBorrowAliases.Keys) {
    if (@($script:NativeImports.Values | Where-Object { [string]$_.Alias -ceq [string]$borrowAlias }).Count -gt 0) { throw "C5 borrow alias '$borrowAlias' collides with the NativeImport registry." }
}
$script:NativeA4BProbeApiNames = @()
if ($script:A4BCallBoundaryProbeEnabled -and $OutputKind -eq 'Executable') {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeName = "SharnouProbeArity$probeArity"
        $probeAlias = "sh_a4b_probe_arity$probeArity"
        $probeTypes = @()
        for ($probeArgument = 0; $probeArgument -lt $probeArity; $probeArgument++) { $probeTypes += 'DWORD' }
        $probeIatOffset = [UInt32](0x1A0 + ($probeArity * 8))
        $probeSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeName -ParameterTypeNames $probeTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
        $probeEntry = [pscustomobject]@{
            Module = 'Sharnou.dll'
            Name = $probeName
            Alias = $probeAlias
            Signature = $probeSignature
            ManifestEntry = $null
        }
        $script:NativeImports.Add('Sharnou.dll!' + $probeName, $probeEntry)
        $script:NativeA4BProbeApiNames += $probeName
    }

    # Explicit opt-in mixed-width test import: HANDLE values must remain 64-bit,
    # including when they occupy caller stack slots beyond the four argument registers.
    $probeMixedName = 'SharnouProbeMixed'
    $probeMixedAlias = 'sh_a4b_probe_mixed'
    $probeMixedTypes = @('HANDLE','DWORD','DWORD','DWORD','HANDLE','DWORD')
    $probeMixedIatOffset = [UInt32]0x228
    $probeMixedSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeMixedName -ParameterTypeNames $probeMixedTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeMixedIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
    $probeMixedEntry = [pscustomobject]@{
        Module = 'Sharnou.dll'
        Name = $probeMixedName
        Alias = $probeMixedAlias
        Signature = $probeMixedSignature
        ManifestEntry = $null
    }
    $script:NativeImports.Add('Sharnou.dll!' + $probeMixedName, $probeMixedEntry)
    $script:NativeA4BProbeApiNames += $probeMixedName
}
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_is_null'; Builtin = 'StringIsNull'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8'; Builtin = 'SpanReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8_at'; Builtin = 'SpanReadByteAt'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_write_u8'; Builtin = 'SpanWriteByte'; ParameterTypes = @('String', 'Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_read_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'read_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_write_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'write_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_i32_read_write'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<I32>'; BufferElementType = 'I32'; BufferAccess = 'read_write' }
)
if ($EnableInternalAbiTestIntrinsics) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_rbx_clobber'
        Builtin = 'AbiTestRbxClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($EnableNativeBufferGuardTestIntrinsics) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_leading'; Builtin='NativeBufferGuardCorruptLeading'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' },
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_trailing'; Builtin='NativeBufferGuardCorruptTrailing'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' }
    )
}
if ($script:C4RuntimeProbeEnabled) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='c4_probe_init_frame'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I001'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_view'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I002'; ParameterTypes=@(); ReturnType='ComRef<T>' },
        [pscustomobject]@{ Name='c4_probe_set_hresult_mode'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I003'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_fixture_ptr'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I004'; ParameterTypes=@('Integer'); ReturnType='NativeBufferDataRef<U8>' },
        [pscustomobject]@{ Name='c4_probe_trace_header'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I005'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_TRACE_HEADER_V1>' },
        [pscustomobject]@{ Name='c4_probe_diag_counters'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I006'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_DIAG_COUNTERS_V1>' }
    )
}
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
foreach($nativeEntry in $script:NativeImports.Values){
    $nativeSignature=$nativeEntry.Signature
    $nativeTypes=@($nativeSignature.Parameters|ForEach-Object{[string]$_.Type})
    if($script:Builtins.ContainsKey([string]$nativeEntry.Alias)){throw "Native alias conflicts with existing builtin: $($nativeEntry.Alias)"}
    $script:Builtins.Add([string]$nativeEntry.Alias,[pscustomobject]@{Name=[string]$nativeEntry.Alias;Builtin='NativeImport';ParameterTypes=$nativeTypes;ReturnType=[string]$nativeSignature.ReturnType;Signature=$nativeSignature})
}
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }
$exportedFunctions = @($script:Functions.Values | Where-Object { $_.Exported })
if ($script:OutputKind -eq 'Executable' -and ($exportedFunctions.Count -gt 0 -or $script:NativeSehPersonalityEnabled)) {
    Throw-SourceError -Line 1 -Column 1 -Message 'Dynamic-library exports and the native SEH personality profile require -OutputKind DynamicLibrary.'
}
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($script:C5NativeMemoryProbeEnabled) {
        if ($exportedFunctions.Count -ne 0 -or $script:C5NativeMemoryProbeDefinitions.Count -ne 7) {
            throw 'C5.4 requires exactly seven compiler-owned native exports and forbids additional language exports.'
        }
        $privateFunctions = @($script:Functions.Values | Where-Object { -not $_.Exported })
        if ($privateFunctions.Count -lt 1) { throw 'C5.4 DLL source must retain at least one private Sharnou function for the compiler-owned unwind pipeline.' }
    } elseif ($exportedFunctions.Count -eq 0) {
        throw 'DynamicLibrary output requires at least one explicit export fn declaration; the native leaf profile does not replace the owned language-function baseline.'
    }
    if ($script:NativeSehPersonalityEnabled) {
        $reservedNativeNames=@('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
        foreach ($reservedName in $reservedNativeNames) {
            if ($script:Functions.ContainsKey($reservedName)) { throw "Function symbol '$reservedName' is reserved for the NC.3B.4C.1 native SEH leaf profile." }
        }
    }
    foreach ($exported in $exportedFunctions) {
        $script:SourceDisplay = $exported.ModulePath
        if ($exported.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Throw-SourceError -Line 1 -Column 1 -Message ("Export name '{0}' is not a valid ASCII identifier." -f $exported.Name) }
        if ($exported.Parameters.Count -ne 2 -or $exported.Parameters[0].Type -ne 'String' -or $exported.Parameters[1].Type -ne 'String') { Throw-SourceError -Line 1 -Column 1 -Message ("Export '{0}' must use exactly two String parameters for the four-slot Win64 pointer/length ABI." -f $exported.Name) }
    }
}

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; FunctionId = 'entry:__entry'; RuntimeFailureLabel = '__entry_runtime_fail'; SlotCount = 0; TempSlots = 0; TempHighWaterSlots = 0; ScratchDemandBytes = 0; ScratchAlignedDemandBytes = 0; ScratchPlan = $null; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); NativeBufferRequests=[System.Collections.Generic.List[object]]::new(); NativeBufferFrameLayout=$null; NativeBufferLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeBufferGuardEvents=[System.Collections.Generic.List[object]]::new(); NativeStructRequests=[System.Collections.Generic.List[object]]::new(); NativeStructFrameLayout=$null; NativeStructLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeStructInitEvents=[System.Collections.Generic.List[object]]::new(); NativeStructStoreEvents=[System.Collections.Generic.List[object]]::new(); NativeStructAddressEvents=[System.Collections.Generic.List[object]]::new(); NativeStructActiveUnionArms=[System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal); RootScopeId=-1; NativeBufferGuardLeadingFailureLabel=''; NativeBufferGuardTrailingFailureLabel=''; NativeBufferGuardLeadingFailureOffset=-1; NativeBufferGuardTrailingFailureOffset=-1; CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
$script:MainContext.RootScopeId = Get-CurrentLexicalScopeId
foreach ($module in $script:Modules) { Parse-Module -Module $module }

if ($script:Tri02cComAstOnlyEnabled) {
    if ($script:Tri02bStructAstOnlyEnabled -or $OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02cComAstOnly is an isolated pre-emission mode and cannot be combined with other compiler profiles.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1) { throw '-Tri02cComAstOnly requires at least one registered COM type parameter.' }
    $hasNativeStructAllocations = $script:MainContext.NativeStructRequests.Count -gt 0
    foreach ($functionRecord in $script:Functions.Values) {
        if ($functionRecord.Context.NativeStructRequests.Count -gt 0) { $hasNativeStructAllocations = $true }
    }
    if ($hasNativeStructAllocations) { throw 'PRE_EMISSION_C1 does not allocate NativeStruct<T> locals or emit code.' }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'TRI-0.2C AST audit requires the exact 40-character source commit.' }
    $auditPath = $outputFullPath + '.tri02c-com-ast.json'
    $orderedComSymbols = @($script:ComTypeUsageRecords.ToArray() | Sort-Object symbol_id)
    $resolvedMethodContractCount = Assert-SharnouComMethodContractRegistry
    $orderedComMethodCalls = @($script:ComMethodCallRecords.ToArray())
    $orderedComExpressions = @($script:ComExpressionRecords.ToArray())
    $diagnosticPath = $script:ComDiagnosticOutputPath
    if (Test-Path -LiteralPath $diagnosticPath) { Remove-Item -LiteralPath $diagnosticPath -Force }
    try {
        $ownershipAnalysis = Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords $orderedComSymbols -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic = $null
        if ($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')) {
            $diagnostic = $_.Exception.Data['SharnouC1ComDiagnostic']
        }
        if ($null -ne $diagnostic) {
            $diagnosticEnvelope = [pscustomobject][ordered]@{
                schema = 'sharnou.compiler.tri-0-2c-c1-diagnostics.v1'
                sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
                semanticGate = 'PRE_EMISSION_C1'
                diagnostics = @($diagnostic)
            }
            [IO.File]::WriteAllText($diagnosticPath,($diagnosticEnvelope | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
        }
        throw
    }

    $audit = [pscustomobject][ordered]@{
        schema = 'sharnou.compiler.tri-0-2c-com-ast.v1'
        contractVersion = 1
        sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
        sourcePath = [IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256 = (Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate = 'PRE_EMISSION_C1'
        comManifestSha256 = [string]$script:Win64ComContractValidation.manifest_sha256
        comSchemaSha256 = (Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        comContractsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComContractsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        comSemanticsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComSemanticsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        interfaceCount = $script:ComInterfaceMap.Count
        methodContractCount = $script:ComMethodMap.Count
        resolvedComSymbolCount = $orderedComSymbols.Count
        registeredInterfaceIdentity = $true
        inheritedIUnknownResolution = $true
        typeIdentityDisjointness = $true
        comRefInitialState = 'borrowed'
        comOutCellBytes = 8
        comOutCellAlignmentBytes = 8
        comOutRequiredInitialValue = 'null'
        borrowedComRefReleasable = $false
        ownershipLedgerAvailable = $true
        methodContractResolverComplete = $true
        methodContractResolutionCount = $resolvedMethodContractCount
        resolvedComMethodCallCount = $orderedComMethodCalls.Count
        comMethodCalls = $orderedComMethodCalls
        comExpressions = $orderedComExpressions
        sourceCallOwnershipFlowIntegrated = [bool]$ownershipAnalysis.sourceCallOwnershipFlowIntegrated
        sourceMapLeaseFlowIntegrated = [bool]$ownershipAnalysis.sourceMapLeaseFlowIntegrated
        ownershipAnalysis = $ownershipAnalysis
        nativeStructRegistrySchema = [string]$script:NativeStructLayoutRegistry.Schema
        nativeStructLayoutCount = [int]$script:NativeStructLayoutRegistry.LayoutCount
        nativeStructManifestSha256 = [string]$script:NativeStructLayoutRegistry.ManifestSha256
        executableImportActivation = $false
        machineCodeLowering = $false
        generatedPeImage = $false
        nativeRuntimeExecuted = $false
        symbols = $orderedComSymbols
        registeredInterfaces = @($script:Win64ComManifest.interfaces | ForEach-Object { [pscustomobject]@{name=$_.name;iid=$_.iid;parent=$_.parent;inherited_slot_count=$_.inheritedSlotCount;total_slot_count=$_.totalSlotCount} })
        methodContracts = @($script:Win64ComManifest.methods | ForEach-Object { [pscustomobject]@{contract_id=$_.contractId;interface=$_.interface;slot=$_.slot;byte_offset=$_.byteOffset;return_type=$_.return.type;return_width_bits=$_.return.widthBits;return_signed=$_.return.signed;ownership_effects=@($_.ownershipEffects)} })
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw '-Tri02cComAstOnly unexpectedly produced a PE image.' }
    Write-Host "TRI-0.2C C.1 COM semantic binding completed without PE emission: $auditPath"
    Write-Host ("C.1 interfaces={0}; methods={1}; typed symbols={2}; machine-code lowering=0; PE generation=0" -f $script:ComInterfaceMap.Count,$script:ComMethodMap.Count,$orderedComSymbols.Count)
    return
}

if ($script:Tri02cComVtableLoweringEnabled) {
    if ($OutputKind -ne 'Executable' -or $script:Tri02bStructAstOnlyEnabled -or
        $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or
        $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or
        $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-EnableTri02cComVtableLowering is an isolated executable lowering profile and cannot be combined with other compiler qualification modes.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1 -or $script:ComMethodCallRecords.Count -lt 1) {
        throw '-EnableTri02cComVtableLowering requires typed COM parameters and at least one manifest-bound method call.'
    }
    $null=Assert-SharnouComMethodContractRegistry
    $sourceCommitForC2=[string]$env:SHARNOU_EXACT_HEAD_SHA
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){$sourceCommitForC2=[string]$env:EXPECTED_SOURCE_SHA}
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){throw 'C.2 qualification requires a 40-character exact source commit SHA.'}
    if(Test-Path -LiteralPath $script:ComDiagnosticOutputPath){Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force}
    $script:Tri02cComCallsiteRecords=[Collections.Generic.List[object]]::new()
    try {
        $script:Tri02cComOwnershipAnalysis=Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords @($script:ComTypeUsageRecords.ToArray()) -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic=$null
        if($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')){$diagnostic=$_.Exception.Data['SharnouC1ComDiagnostic']}
        if($null -ne $diagnostic){
            $envelope=[pscustomobject][ordered]@{
                schema='sharnou.compiler.tri-0-2c-c2-diagnostics.v1'
                source_commit=$sourceCommitForC2.ToLowerInvariant()
                semantic_gate='PRE_FRAME_ALLOCATION_C2'
                diagnostics=@($diagnostic)
            }
            [IO.File]::WriteAllText($script:ComDiagnosticOutputPath,($envelope|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
        }
        throw
    }
    if($null -eq $script:Tri02cComOwnershipAnalysis -or
       $script:Tri02cComOwnershipAnalysis.sourceCallOwnershipFlowIntegrated -ne $true -or
       $script:Tri02cComOwnershipAnalysis.sourceMapLeaseFlowIntegrated -ne $true) {
        throw 'C.2 pre-emission gate lacks integrated ownership and Map/Unmap lease evidence.'
    }
}

if ($script:Tri02bStructAstOnlyEnabled) {
    if ($OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02bStructAstOnly is an isolated pre-emission audit mode and cannot be combined with other compiler test/runtime profiles.'
    }
    if ($script:NativeStructRefUsageRecords.Count -lt 1) {
        throw '-Tri02bStructAstOnly requires at least one resolved NativeStructRef<T> parameter.'
    }
    if($script:MainContext.NativeStructRequests.Count -gt 0 -or @($script:Functions.Values|Where-Object{$_.Context.NativeStructRequests.Count -gt 0}).Count -gt 0){
        throw 'PRE_EMISSION_B4 remains strictly type-resolution only; NativeStruct<T> stack allocation belongs to B.5.'
    }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') {
        throw 'TRI-0.2B AST-only evidence requires the exact 40-character source commit environment value.'
    }
    $auditPath = $outputFullPath + '.tri02b-struct-ast.json'
    $orderedSymbols = @($script:NativeStructRefUsageRecords.ToArray() | Sort-Object symbol_id)
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2b-native-struct-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        layoutManifestSha256=[string]$script:NativeStructLayoutRegistry.ManifestSha256
        layoutSchemaSha256=[string]$script:NativeStructLayoutRegistry.SchemaSha256
        layoutModuleSha256=(Get-FileHash -LiteralPath $script:Win64StructLayoutsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate='PRE_EMISSION_B4'
        layoutRegistrySchema=[string]$script:NativeStructLayoutRegistry.Schema
        layoutRegistryLayoutCount=[int]$script:NativeStructLayoutRegistry.LayoutCount
        rootTypeCount=[int]$script:NativeStructLayoutRegistry.RootTypes.Count
        nestedTypeCount=[int]$script:NativeStructLayoutRegistry.NestedTypes.Count
        resolvedSymbolCount=$orderedSymbols.Count
        pointerOnlyAbi=$true
        byValueAllowed=$false
        compilerLayoutResolution=$true
        fieldProjectionEnabled=$false
        fieldLoadStoreLowering=$false
        executableImportActivation=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
        symbols=$orderedSymbols
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) {
        throw '-Tri02bStructAstOnly unexpectedly produced a PE image.'
    }
    Write-Host "TRI-0.2B B.4 NativeStructRef semantic binding completed without PE emission: $auditPath"
    Write-Host ("B.4 resolved symbols={0}; layouts={1}; field-load/store lowering=0; PE generation=0" -f $orderedSymbols.Count,$script:NativeStructLayoutRegistry.LayoutCount)
    return
}

Initialize-A4C4ScratchPlanningContracts
$script:FunctionContexts = [System.Collections.Generic.List[object]]::new()
if ($script:OutputKind -eq 'Executable') {
    Initialize-ContextNonvolatileClobbers -Context $script:MainContext -Statements $script:MainStatements.ToArray()
    Set-FrameSize -Context $script:MainContext -BodyStatements $script:MainStatements.ToArray()
    $script:FunctionContexts.Add($script:MainContext)
}
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Initialize-ContextNonvolatileClobbers -Context $functionObject.Context -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    Set-FrameSize -Context $functionObject.Context -BodyStatements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    $script:FunctionContexts.Add($functionObject.Context)
}

$script:C5NativeMemoryBorrowAuditCalls = @()
if ($script:NativeMemoryBorrowCalls.Count -gt 0) {
    $script:C5NativeMemoryBorrowAuditCalls = @(Bind-SharnouNativeMemoryBorrowCalls -Contexts ($script:FunctionContexts.ToArray()))
    if ($script:OutputKind -ne 'Executable' -or $script:A4BCallBoundaryProbeEnabled) {
        $firstCall = $script:NativeMemoryBorrowCalls[0]
        Throw-SourceError -Line $firstCall.Line -Column $firstCall.Column -Message 'C5.3 borrow emission requires executable output and excludes the independent A4-B test IAT profile.'
    }
    $script:C5BorrowImportsActive = $true
} elseif ($C5BorrowAstOnly) {
    throw '-C5BorrowAstOnly requires at least one registered C5 native-memory borrow call.'
}
if ($C5BorrowAstOnly) {
    $script:C5BorrowImportsActive = $false
    $auditPath = $outputFullPath + '.c5-borrow-ast.json'
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'C5 AST-only evidence requires the exact 40-character source commit environment value.' }
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        borrowManifestSha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        c5BaseCommit='a96d11d62ede18d326d9e504ac139ebca8e3c17c'
        semanticGate='PRE_EMISSION'
        astNodeKind='NativeMemoryBorrowCall'
        signatureCount=7
        callCount=$script:C5NativeMemoryBorrowAuditCalls.Count
        executableImportActivation=$false
        probeDllPeEmission=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        calls=@($script:C5NativeMemoryBorrowAuditCalls)
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw 'C5.2 AST-only mode unexpectedly produced a PE image.' }
    Write-Host "C5.2 AST semantic binding completed without PE emission: $auditPath"
    Write-Host ("C5.2 calls={0}; probe DLL PE emission=0; machine-code lowering=0" -f $script:C5NativeMemoryBorrowAuditCalls.Count)
    return
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:C5BorrowCallsiteRecords = [System.Collections.Generic.List[object]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:CodeLabelOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$script:OwnershipBranchEdges = [System.Collections.Generic.List[object]]::new()
$script:LeafCodeRanges = [System.Collections.Generic.List[object]]::new()
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
if ($script:C4RuntimeProbeEnabled) {
    Register-SharnouC4RdataFixtureBundle -Registry $script:C4Registry | Out-Null
}
$script:UniqueLabel = 0

if ($script:OutputKind -eq 'Executable') {
    $context = $script:MainContext
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label '__entry'
    Emit-Prologue -Context $context
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    Emit-ExecutableStartup
    foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0x31,0xC0))
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEntryEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEntryEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0xB8,0x01,0x00,0x00,0x00))
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $context; $script:TempDepth = 0
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # runtime failure returns zero to the host
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
if ($script:C4RuntimeProbeEnabled) {
    # C4 runtime functions are link-unit-owned, not compiler source functions.
    $script:C4AlignmentGapStart = [int]$script:Code.Count
    $script:C4AlignmentGapLength = (16 - ($script:C4AlignmentGapStart % 16)) % 16
    for ($padIndex = 0; $padIndex -lt $script:C4AlignmentGapLength; $padIndex++) {
        $script:Code.Add([byte]0x90)
    }
    $script:C4CodeBaseOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]$script:C4CodeUnit.codeBytes)
}
# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerStart = $script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0,0xC3)) # return DWORD 0
$script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__sharnou_worker'; kind='leaf_callback'; code_start_offset=$workerStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
if ($script:NativeLeafDefinitions.Count -gt 0) {
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
if ($script:OutputKind -eq 'DynamicLibrary' -and @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' }).Count -gt 0) {
    throw 'DynamicLibrary output cannot contain OS-import call fixups in EXPORTED-1; console, file, window, thread, and graphics runtime calls are not allowed.'
}
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataLength = if ($script:OutputKind -eq 'DynamicLibrary') { 0x200 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0x1000 } else { 0x800 }
$idataVirtualSpan = Align-Up -Value $idataLength -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$c4DataBytes = [byte[]]@()
$c4DataVirtualSpan = [UInt32]0
$c4DataRva = [UInt32]0
if ($script:C4RuntimeProbeEnabled) {
    $c4DataBytes = New-SharnouC4WritableDataImage -Layout $script:C4Registry.WritableDataLayout
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image must be exactly 27,044 zero-initialized bytes.' }
    $c4DataVirtualSpan = [UInt32](Align-Up -Value $c4DataBytes.Length -Alignment 0x1000)
    $c4DataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$idataRva = if ($script:C4RuntimeProbeEnabled) {
    [UInt32]([long]$c4DataRva + [long]$c4DataVirtualSpan)
} else {
    [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$edataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$edataBytes = [byte[]]@(); $edataVirtualSpan = [UInt32]0; $exportDirectorySize = [UInt32]0
if ($script:OutputKind -eq 'DynamicLibrary') {
    $exportTargets=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($exported in $exportedFunctions) { $exportTargets.Add([string]$exported.Name,[string]$exported.Label) }
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
    $moduleName = if ($script:C5NativeMemoryProbeEnabled) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }; $moduleNameOffset = $cursor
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
$script:C4CallEdges = [System.Collections.Generic.List[object]]::new()
foreach ($fixup in $script:CodeFixups) {
    $targetRva = [long]0
    $c4Body = $null
    if ($script:C4RuntimeProbeEnabled -and $fixup.Kind -in @('CodeAddress','C4Call')) {
        $c4Symbol = [string]$fixup.Target
        $c4Matches = @($script:C4CodeUnit.bodies | Where-Object { [string]$_.symbol -ceq $c4Symbol })
        if ($c4Matches.Count -eq 1) { $c4Body = $c4Matches[0] }
    }
    $isC4Fixup = $fixup.Kind -in @('WritableData','ReadOnlyData','C4Call') -or
        ($fixup.Kind -eq 'CodeAddress' -and $null -ne $c4Body)
    if ($isC4Fixup) {
        if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) {
            throw "C4-only fixup '$($fixup.Kind)' appeared outside the explicit C4 compiler profile."
        }
        if (-not $contextById.ContainsKey([string]$fixup.OwnerFunctionId)) {
            throw "C4 fixup source is not owned by a compiler function: $($fixup.OwnerFunctionId)."
        }
        $owner = $contextById[[string]$fixup.OwnerFunctionId]
        if ([int]$fixup.DispOffset -lt [int]$owner.CodeStartOffset -or
            ([int]$fixup.DispOffset + 4) -gt [int]$owner.CodeEndOffset) {
            throw "C4 fixup displacement is outside owning function $($owner.FunctionId)."
        }
        switch ($fixup.Kind) {
            'WritableData' {
                $symbol = [string]$fixup.Target.Symbol
                $baseOffset = switch -CaseSensitive ($symbol) {
                    '__c4_probe_frame' { 0 }
                    '__c4_probe_init_state' { 27040 }
                    default { throw "Unknown C4 writable-data symbol '$symbol'." }
                }
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or ($baseOffset + $addend) -ge $c4DataBytes.Length) {
                    throw "C4 writable-data addend escapes .data symbol '$symbol'."
                }
                $targetRva = [long]$c4DataRva + [long]$baseOffset + [long]$addend
            }
            'ReadOnlyData' {
                $symbol = [string]$fixup.Target.Symbol
                if (-not $script:C4Registry.RdataFixtureBundle.Symbols.ContainsKey($symbol)) {
                    throw "Unknown C4 read-only fixture symbol '$symbol'."
                }
                $descriptor = $script:C4Registry.RdataFixtureBundle.Symbols[$symbol]
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or $addend -ge [int]$descriptor.SizeBytes) {
                    throw "C4 read-only fixture addend escapes symbol '$symbol'."
                }
                $targetRva = [long]$dataRva + [long]$descriptor.Offset + [long]$addend
            }
            'CodeAddress' {
                if ($null -eq $c4Body) { throw "C4 CodeAddress target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $targetRva = [long]$textRva + [long]$script:C4CodeBaseOffset + [long]$c4Body.startOffset
            }
            'C4Call' {
                if ($null -eq $c4Body) { throw "C4Call target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $sourceOffset = [int]$fixup.SourceOffset
                if ($sourceOffset -lt [int]$owner.CodeStartOffset -or ($sourceOffset + 5) -gt [int]$owner.CodeEndOffset -or
                    $script:Code[$sourceOffset] -ne 0xE8) {
                    throw "C4Call source at .text+$sourceOffset is not an owned CALL rel32."
                }
                $targetOffset = [int]$script:C4CodeBaseOffset + [int]$c4Body.startOffset
                [void]$script:C4CallEdges.Add([pscustomobject][ordered]@{
                    source_offset=$sourceOffset
                    target_offset=$targetOffset
                    source_function_id=[string]$owner.FunctionId
                    target_symbol=[string]$fixup.Target
                    edge_kind='c4_intrinsic_runtime_call'
                })
                $targetRva = [long]$textRva + [long]$targetOffset
            }
        }
    }
    elseif ($fixup.Kind -eq 'Data') {
        $targetRva = [long]$dataRva + [long]$fixup.Target.Offset
    }
    elseif ($fixup.Kind -eq 'Iat') {
        $targetRva = [long]$idataRva + [long]$fixup.TargetOffset
    }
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
                target_function_id = if ($fixup.Kind -eq 'Call') { [string]$fixup.TargetFunctionId } else { [string]$owner.FunctionId }
                target_label = [string]$fixup.Target
                edge_kind = [string]$fixup.EdgeKind
            })
        }
    }
    else { throw "Unknown code fixup kind: $($fixup.Kind)" }

    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4
    $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
if ($script:C4RuntimeProbeEnabled) {
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image is not the frozen 27,044-byte layout.' }
    if (($script:C4CodeBaseOffset % 16) -ne 0 -or $script:C4CodeBaseOffset -le 0) { throw 'C4 runtime code-unit base is not 16-byte aligned.' }
    $manifestGapStart = if ($script:C4AlignmentGapLength -gt 0) { [int]$script:C4AlignmentGapStart } else { -1 }
    $c4SourceCommit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = [string]$env:GITHUB_SHA }
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = '' }
    $script:C4ProbeManifestPath = $outputFullPath + '.tri02c-c4-probe-manifest.json'
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:C4ProbeManifestPath)) | Out-Null
    $c4LinkedManifest = New-SharnouC4LinkedProbeManifest -Registry $script:C4Registry -CodeBaseOffset $script:C4CodeBaseOffset -FinalTextBytes $codeBytes -AlignmentGapStart $manifestGapStart -AlignmentGapLength $script:C4AlignmentGapLength -SourceCommit $c4SourceCommit -C4CallEdges @($script:C4CallEdges.ToArray())
    [IO.File]::WriteAllText($script:C4ProbeManifestPath,$c4LinkedManifest.Json,[Text.UTF8Encoding]::new($false))
}
$imageEntryRva = [UInt32]0x1000
if ($script:OutputKind -eq 'DynamicLibrary') { $imageEntryRva = [UInt32]([long]0x1000 + [long]$script:CodeLabels['__dllmain']) }
# Relocated pointer used by the linker's relocation/verification self-check: ImageBase + the actual image entrypoint.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([long]0x140000000 + [long]$imageEntryRva))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
$c4DataRawSize = if ($script:C4RuntimeProbeEnabled) { Align-Up -Value $c4DataBytes.Length -Alignment 0x200 } else { 0 }
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new($idataLength)
# DLL images have no OS imports in EXPORTED-1. The historical EXE import map is unchanged.
$descriptorBase = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0x700 }
$importDirectorySize = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0xDC } else { 0xC8 }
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
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') },
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x610; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetCurrentProcess','GetProcessId','GetCurrentProcessId','IsProcessorFeaturePresent') }
 )
if ($script:A4BCallBoundaryProbeEnabled -and $script:C5BorrowImportsActive) { throw 'A4-B probe imports and C5.3 borrow imports cannot share the closed compiler import table.' }
if ($script:A4BCallBoundaryProbeEnabled) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'Sharnou.dll'
        Names = @($script:NativeA4BProbeApiNames)
    }
} elseif ($script:C5BorrowImportsActive) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'SharnouNativeMemoryProbe.dll'
        Names = @($script:NativeMemoryBorrowImportEntries | ForEach-Object { [string]$_.Symbol })
    }
}
$apiNameRvas = @{}
$nameCursor = 0x280
foreach ($set in $importSets) {
    if ($set.Dll -eq 'Sharnou.dll') {
        # Lookup tables occupy 0x500-0x6C8 and descriptors occupy 0x700-0x7DC.
        if ($nameCursor -gt 0x7E0) { throw 'A4-B probe import-name base exceeds its reserved non-overlapping region.' }
        $nameCursor = 0x7E0
    } elseif ($set.Dll -eq 'SharnouNativeMemoryProbe.dll') {
        if ($nameCursor -gt 0x800) { throw 'C5.3 probe import-name base overlaps the closed lookup/descriptor regions.' }
        $nameCursor = 0x800
    }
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
$probeDllNameOffset = [int]0
$c5BorrowDllNameOffset = [int]0
if ($script:A4BCallBoundaryProbeEnabled -and $script:OutputKind -eq 'Executable') {
    $probeDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $probeDllNameOffset -Value 'Sharnou.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('Sharnou.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'A4-B probe import names exceed the expanded test-only .idata payload.' }
} elseif ($script:C5BorrowImportsActive -and $script:OutputKind -eq 'Executable') {
    $c5BorrowDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $c5BorrowDllNameOffset -Value 'SharnouNativeMemoryProbe.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('SharnouNativeMemoryProbe.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'C5.3 closed probe import names exceed .idata storage.' }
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
        'Sharnou.dll' {
            if (-not $script:A4BCallBoundaryProbeEnabled -or $probeDllNameOffset -le 0) { throw 'A4-B probe DLL import is not enabled.' }
            $nameOffset = $probeDllNameOffset
        }
        'SharnouNativeMemoryProbe.dll' {
            if (-not $script:C5BorrowImportsActive -or $c5BorrowDllNameOffset -le 0) { throw 'C5.3 native-memory probe DLL import is not enabled.' }
            if ($set.Names.Count -ne 7 -or (@($set.Names | Sort-Object -CaseSensitive) -join '|') -cne (@($script:NativeMemoryBorrowImportOrder | Sort-Object -CaseSensitive) -join '|')) { throw 'C5.3 probe import list differs from the closed seven-symbol registry.' }
            $nameOffset = $c5BorrowDllNameOffset
        }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetCurrentProcess' = [UInt32]0x178; 'GetProcessId' = [UInt32]0x180; 'GetCurrentProcessId' = [UInt32]0x188; 'IsProcessorFeaturePresent' = [UInt32]0x190
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
$headersSize = 0x400
$textRawPointer = $headersSize
$dataRawPointer = $textRawPointer + $textRawSize
$c4DataRawPointer = if ($script:C4RuntimeProbeEnabled) { $dataRawPointer + $dataRawSize } else { 0 }
$idataRawPointer = if ($script:C4RuntimeProbeEnabled) { $c4DataRawPointer + $c4DataRawSize } else { $dataRawPointer + $dataRawSize }
$relocRawPointer = $idataRawPointer + $idata.Length
$relocRawSize = Align-Up -Value $reloc.Length -Alignment 0x200
$edataRawSize = if ($script:OutputKind -eq 'DynamicLibrary') { Align-Up -Value $edataBytes.Length -Alignment 0x200 } else { 0 }
$edataRawPointer = $relocRawPointer + $relocRawSize
$totalSize = $edataRawPointer + $edataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes
Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes
if ($script:C4RuntimeProbeEnabled) { Set-Bytes -Buffer $image -Offset $c4DataRawPointer -Bytes $c4DataBytes }
Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata
Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
if ($script:OutputKind -eq 'DynamicLibrary') { Set-Bytes -Buffer $image -Offset $edataRawPointer -Bytes $edataBytes }

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
$sectionCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
$fileCharacteristics = if ($script:OutputKind -eq 'DynamicLibrary') { 0x2022 } else { 0x0022 }
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value ([UInt16]$sectionCount); Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value ([UInt16]$fileCharacteristics)
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
$initializedDataRaw = $dataRawSize + $c4DataRawSize + $idata.Length + $relocRawSize + $edataRawSize
$entryPointRva = $imageEntryRva
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value $initializedDataRaw; Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $entryPointRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
# PE32+ stack reserve/commit: reserve 4 MiB while committing only the initial 4 KiB.
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x400000) # SizeOfStackReserve
Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000)   # SizeOfStackCommit
Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000) # SizeOfHeapReserve
Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)   # SizeOfHeapCommit
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
if ($script:OutputKind -eq 'Executable') {
    Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
    Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70))
    Set-U32 -Buffer $image -Offset ($opt + 212) -Value $(if ($script:A4BCallBoundaryProbeEnabled) { 0x1C8 } elseif ($script:C5BorrowImportsActive) { 0x168 } else { 0x130 })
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
$sectionImport = if ($script:C4RuntimeProbeEnabled) { 0x200 } else { 0x1D8 }
if ($script:C4RuntimeProbeEnabled) {
    $sectionWritableData = 0x1D8
    Set-Ascii -Buffer $image -Offset $sectionWritableData -Value '.data'
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 8) -Value $c4DataBytes.Length
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 12) -Value $c4DataRva
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 16) -Value $c4DataRawSize
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 20) -Value $c4DataRawPointer
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 36) -Value 0xC0000040
}
$idataFlags = if ($script:OutputKind -eq 'DynamicLibrary') { [UInt32]0x40000040 } else { [UInt32]3221225536 }
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value $idataFlags
$sectionReloc = if ($script:C4RuntimeProbeEnabled) { 0x228 } else { 0x200 }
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
    if ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -RequireC5ProbeDll }
    elseif ($script:OutputKind -eq 'DynamicLibrary') { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary }
    elseif ($script:C4RuntimeProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -C4ProbeManifestPath $script:C4ProbeManifestPath }
    elseif ($script:A4BCallBoundaryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowA4BProbeImports }
    elseif ($script:C5BorrowImportsActive) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowC5BorrowImports }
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
        slot_count = [int]$context.SlotCount
        temp_slots = [int]$context.TempSlots
        temp_high_water_slots = [int]$context.TempHighWaterSlots
        scratch_position = [int]$context.ScratchPosition
        scratch_demand_bytes = [int]$context.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$context.ScratchAlignedDemandBytes
        scratch_plan = $context.ScratchPlan
        required_local_bytes = [int]$context.RequiredLocalBytes
        sub_allocation_bytes = [int]$context.SubAllocationBytes
        native_buffer_frame_layout = $context.NativeBufferFrameLayout
        native_buffer_local_objects = @($context.NativeBufferLocalObjects.ToArray())
        native_struct_frame_layout = $context.NativeStructFrameLayout
        native_struct_local_objects = @($context.NativeStructLocalObjects.ToArray())
        native_struct_init_events = @($context.NativeStructInitEvents.ToArray())
        native_struct_store_events = @($context.NativeStructStoreEvents.ToArray())
        native_struct_address_events = @($context.NativeStructAddressEvents.ToArray())
        native_buffer_guard_profile = if ($context.NativeBufferLocalObjects.Count -gt 0) { $script:NativeBufferGuardProfile } else { $null }
        native_buffer_guard_events = @($context.NativeBufferGuardEvents.ToArray())
        native_buffer_guard_failure_labels = if ($context.NativeBufferLocalObjects.Count -gt 0) {
            @(
                [pscustomobject]@{ side='leading'; label=[string]$context.NativeBufferGuardLeadingFailureLabel; code_offset=[int]$context.NativeBufferGuardLeadingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code },
                [pscustomobject]@{ side='trailing'; label=[string]$context.NativeBufferGuardTrailingFailureLabel; code_offset=[int]$context.NativeBufferGuardTrailingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code }
            )
        } else { @() }
        native_buffer_guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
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
$ledgerJson = $ledger | ConvertTo-Json -Depth 32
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
    if ($script:C4RuntimeProbeEnabled) {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath -C4ProbeManifestPath $script:C4ProbeManifestPath
    } else {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath
    }
    if (-not (Test-Path -LiteralPath $unwindBinaryPath -PathType Leaf) -or -not (Test-Path -LiteralPath $unwindManifestPath -PathType Leaf)) {
        throw 'UNWIND_INFO encoder did not produce both required sidecars.'
    }

    # NC.3B.3C assigns final image RVAs and integrates the validated records into
    # .pdata/.xdata only after NC.3B.3B has emitted relocation-independent sidecars.
    $peExceptionIntegratorPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3CPeExceptionIntegrate.ps1'))
    $unwindLinkMapPath = $outputFullPath + '.unwind-linkmap.json'
    if (-not (Test-Path -LiteralPath $peExceptionIntegratorPath -PathType Leaf)) { throw "NC.3B.3C PE exception integrator is missing: $peExceptionIntegratorPath" }
    if ($script:C4RuntimeProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
    } elseif ($script:OutputKind -eq 'Executable' -and $script:A4BCallBoundaryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowA4BProbeImports
    } elseif ($script:OutputKind -eq 'Executable' -and $script:C5BorrowImportsActive) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowC5BorrowImports
    } elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -RequireC5ProbeDll
    } else {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit
    }
    if (-not (Test-Path -LiteralPath $unwindLinkMapPath -PathType Leaf)) { throw 'NC.3B.3C integration did not produce its required function link map.' }
} catch {
    foreach ($failedOutput in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath)) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("Linked image rejected because NC.3B.3B metadata encoding failed: {0}" -f $_.Exception.Message)
}
$nativeBufferGuardSidecarPath = $outputFullPath + '.native-buffer-guards.json'
$nativeBufferGuardFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id=[string]$_.FunctionId
        root_scope_id=[int]$_.RootScopeId
        local_objects=@($_.NativeBufferLocalObjects.ToArray())
        events=@($_.NativeBufferGuardEvents.ToArray())
        failure_labels=@(
            [pscustomobject]@{side='leading';label=[string]$_.NativeBufferGuardLeadingFailureLabel;code_offset=[int]$_.NativeBufferGuardLeadingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code},
            [pscustomobject]@{side='trailing';label=[string]$_.NativeBufferGuardTrailingFailureLabel;code_offset=[int]$_.NativeBufferGuardTrailingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code}
        )
    }
})
$nativeBufferGuardRepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferGuardSourcePaths=@(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferGuardSourceHashes=@($nativeBufferGuardSourcePaths|ForEach-Object{
    [pscustomobject][ordered]@{
        path=[IO.Path]::GetRelativePath($nativeBufferGuardRepoRoot,[string]$_).Replace('\','/')
        sha256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferGuardSidecar=[pscustomobject][ordered]@{
    schema='sharnou.compiler.native-buffer-guard-lifecycle.v1'
    contract_version=1
    source_commit=$sourceCommit.ToLowerInvariant()
    output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256=$textDigest
    test_hook_enabled=[bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    profile=$script:NativeBufferGuardProfile
    source_hashes=$nativeBufferGuardSourceHashes
    functions=$nativeBufferGuardFunctions
}
[IO.File]::WriteAllText($nativeBufferGuardSidecarPath,($nativeBufferGuardSidecar|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$nativeBufferGuardSidecarSha=(Get-FileHash -LiteralPath $nativeBufferGuardSidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
$nativeBufferSidecarPath = $outputFullPath + '.native-buffers.json'
$nativeBufferFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id = [string]$_.FunctionId
        slot_count = [int]$_.SlotCount
        temp_slots = [int]$_.TempSlots
        temp_high_water_slots = [int]$_.TempHighWaterSlots
        scratch_position = [int]$_.ScratchPosition
        scratch_demand_bytes = [int]$_.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$_.ScratchAlignedDemandBytes
        scratch_plan = $_.ScratchPlan
        required_local_bytes = [int]$_.RequiredLocalBytes
        sub_allocation_bytes = [int]$_.SubAllocationBytes
        total_stack_delta_bytes = [int]$_.TotalStackDeltaBytes
        frame_layout = $_.NativeBufferFrameLayout
        local_objects = @($_.NativeBufferLocalObjects.ToArray())
    }
})
$nativeBufferRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferSourcePaths = @(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeTypeIdentity.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferLayout.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferObjectModel.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferLocalObject.v1.schema.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferSourceHashes = @($nativeBufferSourcePaths | ForEach-Object {
    [pscustomobject][ordered]@{
        path = [IO.Path]::GetRelativePath($nativeBufferRepoRoot,[string]$_).Replace('\','/')
        sha256 = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferSidecar = [pscustomobject][ordered]@{
    schema = 'sharnou.compiler.native-buffer-frame-integration.v1'
    contract_version = 1
    source_commit = $sourceCommit.ToLowerInvariant()
    image_kind = [string]$script:OutputKind
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256 = $textDigest
    ownership_ledger_sha256 = (Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_binary_sha256 = (Get-FileHash -LiteralPath $unwindBinaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256 = (Get-FileHash -LiteralPath $unwindManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_linkmap_sha256 = (Get-FileHash -LiteralPath $unwindLinkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()
    guard_lifecycle_sidecar_sha256 = $nativeBufferGuardSidecarSha
    guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    policy = [pscustomobject][ordered]@{
        element_types=@('U8','I32'); maximum_buffer_bytes=4096; guard_bytes=16
        frame_limit_bytes=0x100000; descriptor_size_bytes=16; descriptor_pass_by_value=$false
    }
    source_hashes = $nativeBufferSourceHashes
    functions = $nativeBufferFunctions
}
[IO.File]::WriteAllText($nativeBufferSidecarPath,($nativeBufferSidecar | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$c5BorrowCallsiteSidecarPath=$outputFullPath+'.c5-borrow-calls.json'
if($script:C5BorrowImportsActive){
    $contextByFunctionId=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach($context in $script:FunctionContexts){$contextByFunctionId.Add([string]$context.FunctionId,$context)}
    $c5Calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:C5BorrowCallsiteRecords){
        $ownerId=[string]$record.functionId
        if(-not $contextByFunctionId.ContainsKey($ownerId)){throw "C5.3 callsite has no compiler-owned function context: $ownerId"}
        $owner=$contextByFunctionId[$ownerId]
        foreach($offsetPair in @(
            [pscustomobject]@{Name='functionCodeStartOffset';Value=[int]$owner.CodeStartOffset},
            [pscustomobject]@{Name='functionCodeEndOffset';Value=[int]$owner.CodeEndOffset},
            [pscustomobject]@{Name='failureLabelOffset';Value=[int]$owner.FailureLabelOffset}
        )){
            $record | Add-Member -NotePropertyName $offsetPair.Name -NotePropertyValue $offsetPair.Value -Force
        }
        $record | Add-Member -NotePropertyName iatRva -NotePropertyValue ([UInt32]([long]$idataRva+[long]$record.iatOffset)) -Force
        if([int]$record.callInstructionOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.codeEndOffset -gt [int]$owner.CodeEndOffset -or
           [int]$record.failureLabelOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.failureLabelOffset -ge [int]$owner.CodeEndOffset){
            throw "C5.3 emitted callsite or failure edge escapes its owning function: $ownerId"
        }
        $c5Calls.Add($record)
    }
    if($c5Calls.Count -ne $script:NativeMemoryBorrowCalls.Count -or $c5Calls.Count -lt 1){
        throw 'C5.3 emitted callsite count differs from the semantically bound AST call count.'
    }
    $c5ImportRows=@($script:NativeMemoryBorrowImportEntries | ForEach-Object {
        [pscustomobject][ordered]@{
            module=[string]$_.Module
            symbol=[string]$_.Symbol
            alias=[string]$_.Alias
            ordinal=[int]$_.Ordinal
            iat_offset=[int]$_.ImportOffset
            iat_rva=[UInt32]([long]$idataRva+[long]$_.ImportOffset)
            canonical_import_rva=[UInt32]$_.ImportRva
        }
    })
    $c5CallsiteSidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-call-lowering.v1'
        contract_version=1
        source_commit=$sourceCommit.ToLowerInvariant()
        output_kind='Executable'
        machine='AMD64'
        optional_header_magic='PE32+'
        calling_convention='MICROSOFT_X64_UNIFIED'
        borrow_manifest_sha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        text_rva=[UInt32]0x1000
        text_size_bytes=[int]$codeBytes.Length
        text_sha256=$textDigest
        import_directory_rva=[UInt32]([long]$idataRva+[long]$descriptorBase)
        import_directory_size=[int]$importDirectorySize
        iat_directory_rva=[UInt32]([long]$idataRva+[long]0x70)
        iat_directory_size=0x168
        probe_module='SharnouNativeMemoryProbe.dll'
        allowed_probe_symbol_count=7
        import_count=36
        imports=$c5ImportRows
        callsite_count=$c5Calls.Count
        calls=@($c5Calls.ToArray())
        executable_import_activation=$true
        native_probe_runtime_executed=$false
        probe_dll_pe_emitted=$false
        machine_code_lowering=$true
    }
    [IO.File]::WriteAllText($c5BorrowCallsiteSidecarPath,($c5CallsiteSidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $c5BorrowCallsiteSidecarPath) {
    Remove-Item -LiteralPath $c5BorrowCallsiteSidecarPath -Force
}

$tri02cComCallsiteSidecarPath=$outputFullPath+'.tri02c-com-callsites.json'
if($script:Tri02cComVtableLoweringEnabled){
    if($script:Tri02cComCallsiteRecords.Count -ne $script:ComMethodCallRecords.Count -or $script:Tri02cComCallsiteRecords.Count -lt 1){
        throw 'C.2 emitted callsite count does not equal parsed manifest-bound COM call count.'
    }
    $contexts=[Collections.Generic.List[object]]::new()
    $contexts.Add($script:MainContext)
    foreach($fn in $script:Functions.Values){$contexts.Add($fn.Context)}
    $contextById=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($ctx in $contexts){if($null -ne $ctx -and -not $contextById.ContainsKey([string]$ctx.FunctionId)){$contextById.Add([string]$ctx.FunctionId,$ctx)}}
    $calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:Tri02cComCallsiteRecords){
        $fid=[string]$record.function_id
        if(-not $contextById.ContainsKey($fid)){throw "C.2 sidecar cannot resolve owning function '$fid'."}
        $owner=$contextById[$fid]
        $start=[int]$record.sequence_start_offset;$end=[int]$record.sequence_end_offset
        $callStart=[int]$record.call_instruction_offset;$callEnd=[int]$record.call_instruction_end_offset
        $vtableStart=[int]$record.vtable_load_offset
        if($start -lt [int]$owner.CodeStartOffset -or $end -gt [int]$owner.CodeEndOffset -or
           $end -le $start -or $callStart -lt $start -or $callEnd -le $callStart -or
           $callEnd -gt $end -or $vtableStart -lt $start -or $vtableStart -ge $callStart -or $end -gt $codeBytes.Length){
            throw "C.2 sidecar call range violates code/function containment for '$fid'."
        }
        $sequence=[byte[]]::new($end-$start);[Buffer]::BlockCopy($codeBytes,$start,$sequence,0,$sequence.Length)
        $call=[byte[]]::new($callEnd-$callStart);[Buffer]::BlockCopy($codeBytes,$callStart,$call,0,$call.Length)
        $dispatch=[byte[]]::new($callEnd-$vtableStart);[Buffer]::BlockCopy($codeBytes,$vtableStart,$dispatch,0,$dispatch.Length)
        $record|Add-Member -NotePropertyName function_code_start_offset -NotePropertyValue ([int]$owner.CodeStartOffset) -Force
        $record|Add-Member -NotePropertyName function_code_end_offset -NotePropertyValue ([int]$owner.CodeEndOffset) -Force
        $record|Add-Member -NotePropertyName call_instruction_rva -NotePropertyValue ([UInt32](0x1000+$callStart)) -Force
        $record|Add-Member -NotePropertyName vtable_load_rva -NotePropertyValue ([UInt32](0x1000+$vtableStart)) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_hex -NotePropertyValue (([BitConverter]::ToString($call)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $call) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_hex -NotePropertyValue (([BitConverter]::ToString($dispatch)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $dispatch) -Force
        $record|Add-Member -NotePropertyName sequence_bytes_hex -NotePropertyValue (([BitConverter]::ToString($sequence)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName sequence_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $sequence) -Force
        foreach($copy in @($record.out_cell_copybacks)){
            $copyStart=[int]$copy.copyback_start_offset;$copyEnd=[int]$copy.copyback_end_offset
            if($copyStart -lt $start -or $copyEnd -le $copyStart -or $copyEnd -gt $end){throw 'C.2 output-cell copyback escapes its callsite sequence.'}
            $copyBytes=[byte[]]::new($copyEnd-$copyStart);[Buffer]::BlockCopy($codeBytes,$copyStart,$copyBytes,0,$copyBytes.Length)
            $copy|Add-Member -NotePropertyName instruction_bytes_hex -NotePropertyValue (([BitConverter]::ToString($copyBytes)).Replace('-','').ToLowerInvariant()) -Force
            $copy|Add-Member -NotePropertyName instruction_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $copyBytes) -Force
        }
        $calls.Add($record)
    }
    $iids=[Collections.Generic.List[object]]::new()
    foreach($item in $script:DataItems){
        if($item.PSObject.Properties['Kind'] -and [string]$item.Kind -ceq 'RegisteredIID'){
            $iids.Add([pscustomobject][ordered]@{
                key=[string]$item.Value;data_offset=[int]$item.Offset;data_rva=[UInt32]([UInt64]$dataRva+[UInt64]$item.Offset)
                alignment_bytes=16;bytes_hex=([BitConverter]::ToString([byte[]]$item.Bytes)).Replace('-','').ToLowerInvariant()
                sha256=(Get-Tri02cComBytesSha256 -Bytes ([byte[]]$item.Bytes))
            })
        }
    }
    $sidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-com-vtable-callsites.v1'
        contract_version=1;qualification='C2_BOUNDED_WIN64_COM_VTABLE_LOWERING'
        source_commit=$sourceCommit.ToLowerInvariant()
        source_sha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        com_manifest_sha256=[string]$script:Win64ComContractValidation.manifest_sha256
        com_schema_sha256=(Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        abi_module_sha256=(Get-FileHash -LiteralPath $script:Win64AbiModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_kind='Executable';machine='AMD64';optional_header_magic='PE32+'
        text_rva=[UInt32]0x1000;text_size_bytes=[int]$codeBytes.Length;text_sha256=$textDigest
        data_rva=[UInt32]$dataRva;data_size_bytes=[int]$dataBytes.Length
        method_contract_count=[int]$script:ComMethodMap.Count
        parsed_call_count=[int]$script:ComMethodCallRecords.Count;emitted_call_count=$calls.Count
        ownership_analysis=$script:Tri02cComOwnershipAnalysis;registered_iids=$iids.ToArray()
        machine_code_lowering=$true;generated_pe_image=$true;native_runtime_executed=$false
        calls=$calls.ToArray()
    }
    [IO.File]::WriteAllText($tri02cComCallsiteSidecarPath,($sidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $tri02cComCallsiteSidecarPath) {
    Remove-Item -LiteralPath $tri02cComCallsiteSidecarPath -Force
}

$nativeTypeAuditPath = $outputFullPath + '.native-types.json'
$nativeTypeIdentitySummary = @($script:NativeTypeRegistry.Identities.Values | Sort-Object CanonicalType | ForEach-Object {
    [pscustomobject][ordered]@{
        canonical_type = [string]$_.CanonicalType
        kind = [string]$_.Kind
        abi_class = [string]$_.AbiClass
        width_bits = [int]$_.WidthBits
        signed = [bool]$_.Signed
        is_os_handle = [bool]$_.IsOsHandle
        pass_by_value = [bool]$_.PassByValue
        local_only = [bool]$_.LocalOnly
        permitted_access_modes = @($_.PermittedAccessModes)
        memory_descriptors = @($_.MemoryDescriptorVariants | ForEach-Object {
            [pscustomobject][ordered]@{
                name = [string]$_.Name
                access = [string]$_.Access
                capacity_bytes = if ($_.PSObject.Properties['CapacityBytes']) { $_.CapacityBytes } else { $null }
                element_count = if ($_.PSObject.Properties['ElementCount']) { $_.ElementCount } else { $null }
                nullable = $_.Nullable
                provenance = [string]$_.Provenance
                owner = [string]$_.Owner
                lifetime = [string]$_.Lifetime
                borrow = [string]$_.Borrow
            }
        })
    }
})
$nativeSignatureSummary = @($script:NativeTypeRegistry.Signatures.Values | Sort-Object Module,Symbol | ForEach-Object {
    [pscustomobject][ordered]@{
        module = [string]$_.Module
        symbol = [string]$_.Symbol
        alias = [string]$_.Alias
        execution_status = [string]$_.ExecutionStatus
        calling_convention = [string]$_.CallingConvention
        parameters = @($_.Parameters | ForEach-Object {
            [pscustomobject][ordered]@{
                ordinal = [int]$_.Ordinal
                type = [string]$_.Type
                canonical_type = [string]$_.CanonicalType
                abi_class = [string]$_.AbiClass
                width_bits = [int]$_.WidthBits
                signed = [bool]$_.Signed
            }
        })
    }
})
$nativeTypeAudit = [ordered]@{
    schema = 'sharnou.compiler.native-type-audit/1'
    source_commit = $sourceCommit.ToLowerInvariant()
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    memory_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    native_signature_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemorySignatures.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    identities = $nativeTypeIdentitySummary
    signatures = $nativeSignatureSummary
    ast_type_uses = @($script:NativeTypeUsageRecords.ToArray())
}
[IO.File]::WriteAllText($nativeTypeAuditPath,($nativeTypeAudit | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
$outputLabel = if ($script:OutputKind -eq "DynamicLibrary") { "DLL" } else { "executable" }
Write-Host "Created native x64 PE32+ ${outputLabel}: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
if ($script:OutputKind -eq 'DynamicLibrary') { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .edata, .pdata, .xdata; explicit exports; no OS imports.' }
else { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll' }
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
) {
                if(-not $script:Tri02cComVtableLoweringEnabled){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'RegisteredIID local storage is available only in explicit C.2 lowering mode.'}
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
            }
            elseif (Test-SharnouNativeStructSourceType -TypeName ([string]$Statement.Type)) {
                if($Statement.Expression.Kind -cne 'NativeStructCreate'){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct local binding must use its compiler-owned constructor.'}
                # Payload is compiler-owned frame storage and was zeroed on function entry.
            }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
                Emit-NativeBufferPayloadZeroInitialize -Object $bufferObject
                Emit-NativeBufferGuardInitialize -Object $bufferObject
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'String') { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Statement.Type)) { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Print' {
            if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression }
            else { Emit-PrintString -Node $Statement.Expression }
            Emit-NativeBufferCallCheckpoint -CheckpointKind 'statement:print'
            return
        }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }; Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ScopeId); return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ElseScopeId)
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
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
            Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.BodyScopeId)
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
            'C4Intrinsic' { if ([string]$Node.C4IntrinsicId -ceq 'C4I001') { $null = $Registers.Add('RDI') } }
            'StringEqual' { $null = $Registers.Add('RSI'); $null = $Registers.Add('RDI') }
            'MemoryFill' { $null = $Registers.Add('RDI') }
            'AbiTestRbxClobber' { $null = $Registers.Add('RBX') }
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

function Get-A4C4ContractPath {
 param([string]$Requested,[string]$RelativePath,[string]$Label)
 if(-not [string]::IsNullOrWhiteSpace($Requested)){$p=[IO.Path]::GetFullPath($Requested)}else{$p=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot $RelativePath))}
 if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required $Label is missing: $p"};return $p
}
function Assert-A4C4SortedSet {
 param([string[]]$Actual,[string[]]$Expected,[string]$Context)
 $a=@($Actual|Sort-Object -Unique -CaseSensitive);$e=@($Expected|Sort-Object -Unique -CaseSensitive)
 if(($a -join [char]31) -cne ($e -join [char]31)){$missing=@($e|Where-Object{$_ -notin $a});$extra=@($a|Where-Object{$_ -notin $e});throw "$Context identity mismatch. Missing=[$($missing -join ',')] Extra=[$($extra -join ',')]."}
}
function Initialize-A4C4ScratchPlanningContracts {
 $sp=Get-A4C4ContractPath $NativeScratchContractPath '..\Manifests\NativeScratchContract.v1.json' 'accepted R1.1 scratch contract'
 $tp=Get-A4C4ContractPath $NativeTempContractPath '..\Manifests\NativeTempContract.v1.json' 'R1.2 temporary contract'
 try{$sc=Get-Content -LiteralPath $sp -Raw -Encoding UTF8|ConvertFrom-Json;$tc=Get-Content -LiteralPath $tp -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw "Scratch-planning contract JSON invalid: $($_.Exception.Message)"}
 if([string]$sc.schema -cne 'sharnou.compiler.native-scratch-contract.v1'-or [int]$sc.contract_version -ne 1){throw 'Unsupported accepted NativeScratchContract schema/version.'}
 if([string]$sc.audit.source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$sc.audit.source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeScratchContract does not identify the accepted R1.1 source baseline.'}
 if([int]$sc.audit.frame_limit_bytes -ne 0x100000-or [int]$sc.audit.scratch_base_alignment_bytes -ne 16){throw 'Accepted scratch contract frame/alignment policy changed.'}
 if([int]$sc.maximum_intrinsic_scratch_bytes -ne 4100-or [int]$sc.maximum_aligned_intrinsic_reservation_bytes -ne 4112){throw 'Accepted scratch contract global maximum changed.'}
 if([string]$tc.schema -cne 'sharnou.compiler.native-temp-contract.v1'-or [int]$tc.contract_version -ne 1){throw 'Unsupported NativeTempContract schema/version.'}
 if([string]$tc.source_audit.base_source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$tc.source_audit.base_source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeTempContract is not pinned to the accepted pre-planner emitter source.'}
 $sm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$si=[Collections.Generic.List[string]]::new()
 foreach($e in @($sc.emitter_cases)+@($sc.special_dispatch)){
  $id=[string]$e.builtin;if([string]::IsNullOrWhiteSpace($id)-or $sm.ContainsKey($id)){throw "Duplicate/empty scratch builtin '$id'."}
  $raw=[long]$e.scratch_byte_extent;$al=[long]$e.aligned_extent_bytes;$exp=[long]0;if($raw -gt 0){$exp=[long](Align-Up -Value ([int]$raw) -Alignment 16)}
  if($raw -lt 0-or $al -lt 0-or $al -ne $exp){throw "Invalid scratch extent for '$id'."}
  $maxEnd=[long]0;$regions=@($e.regions)
  foreach($r in $regions){$st=[long]$r.start_offset_bytes;$en=[long]$r.end_offset_exclusive_bytes;if($st -lt 0-or $en -le $st-or $en -gt $raw){throw "Invalid scratch interval for '$id'."};if($en -gt $maxEnd){$maxEnd=$en}}
  if(($raw -eq 0-and $regions.Count -ne 0)-or ($raw -gt 0-and $maxEnd -ne $raw)){throw "Scratch regions do not match declared extent for '$id'."}
  $sm.Add($id,$e);$si.Add($id)
 }
 Assert-A4C4SortedSet $si.ToArray() @($sc.builtin_registry_identities|ForEach-Object{[string]$_}) 'R1.1 builtin registry'
 $tm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$ti=[Collections.Generic.List[string]]::new()
 foreach($e in @($tc.entries)){
  $id=[string]$e.builtin;$mode=[string]$e.evaluation_mode;$fixed=[long]$e.fixed_high_water_slots
  if([string]::IsNullOrWhiteSpace($id)-or $tm.ContainsKey($id)){throw "Duplicate/empty temp builtin '$id'."}
  if($mode -cnotin @('direct','direct_no_eval','staged','native_import','compile_time')){throw "Unknown temp evaluation mode '$mode' for '$id'."}
  if($fixed -lt 0-or $fixed -gt 1024){throw "Invalid temp high-water for '$id'."}
  if(($mode -ceq 'native_import') -ne ($id -ceq 'NativeImport')){throw "NativeImport temp contract rule invalid for '$id'."}
  if(($mode -ceq 'compile_time') -ne ($id -ceq 'NativeBufferCreate')){throw "NativeBufferCreate temp contract rule invalid for '$id'."}
  if([bool]$e.a4b_probe_extra_slot-and $mode -cne 'native_import'){throw "Only NativeImport may request A4-B extra temp ('$id')."}
  $tm.Add($id,$e);$ti.Add($id)
 }
 Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() 'R1.2 temporary contract versus accepted R1.1 builtin set'
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin '$id' has no scratch/temp contract."}}
 $script:A4C4ScratchContractByBuiltin=$sm;$script:A4C4TempContractByBuiltin=$tm
 $script:A4C4ScratchContractSha256=(Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash.ToLowerInvariant()
 $script:A4C4TempContractSha256=(Get-FileHash -LiteralPath $tp -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Add-A4C4ScratchCallSite {
 param([Collections.Generic.List[object]]$Rows,[object]$Node,[string]$Path,[string]$Kind,[string]$Builtin,[string]$Target,[int]$TempNeed,[long]$Raw,[long]$Aligned,[object]$Entry,[string]$SizingMode='none',[object]$LengthConstant=$null)
 $regions=[Collections.Generic.List[object]]::new()
 if($null -ne $Entry){foreach($r in @($Entry.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}}
 $Rows.Add([pscustomobject][ordered]@{ast_path=$Path;call_kind=$Kind;source_file=[string]$Node.File;line=[int]$Node.Line;column=[int]$Node.Column;source_name=[string]$Node.Name;builtin_identity=$Builtin;function_target=$Target;temp_slots_required_from_base=$TempNeed;scratch_byte_extent=[int]$Raw;scratch_aligned_extent_bytes=[int]$Aligned;scratch_sizing_mode=$SizingMode;scratch_length_constant=$LengthConstant;frame_is_separate_for_language_function=[bool]($Kind -ceq 'language_function');regions=@($regions.ToArray())})
}
function Measure-A4C4AstExpressionTempSlots {
 param([object]$Node,[int]$BaseDepth,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 if($null -eq $Node){throw "Null AST expression at $Path."}
 switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @('Integer','Float','String','Variable','AddressOf','NullPointer','NativeStructCreate','ComOutExpression','RegisteredIIDExpression')}{return 0}
  'Unary'{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+'.operand') $CallSites)}
  {$_ -in @('Binary','Comparison')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+'.left') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+'.right') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  'ComMethodCall'{
   $high=1
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites
    $high=[Math]::Max([int]$high,[int]($i+2))
    $high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   return [int]$high
  }
  'Call'{
   $builtin=[string]$Node.Builtin;$kind='language_function';$target='';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin '$builtin' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq 'NativeImport'){'native_import'}elseif($builtin -ceq 'NativeBufferCreate'){'compile_time_intrinsic'}else{'builtin_intrinsic'}
    $mode=[string]$rule.evaluation_mode
    if($mode -ceq 'compile_time'){
     if($builtin -cne 'NativeBufferCreate'-or $argc -ne 1){throw "Invalid compile-time intrinsic AST '$builtin' at $Path."}
     $c=Get-ConstantValue -Node $Node.Arguments[0];if(-not $c.Known-or $c.Type -cne 'Integer'){throw "NativeBufferCreate capacity is not a compile-time integer at $Path."}
    }elseif($mode -ceq 'direct_no_eval'){
     if($builtin -notin @('NativeBufferGuardCorruptLeading','NativeBufferGuardCorruptTrailing')-or $argc -ne 1-or $Node.Arguments[0].Kind -cne 'Variable'){throw "Invalid direct guard intrinsic AST '$builtin' at $Path."}
    }elseif($mode -ceq 'direct'){
     for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] $BaseDepth $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]$n)}
    }elseif($mode -in @('staged','native_import')){
     for($i=0;$i -lt $argc;$i++){
      $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites
      $high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))
     }
     if($mode -ceq 'native_import'){
      if($null -eq $Node.Signature-or @($Node.Signature.Parameters).Count -ne $argc){throw "NativeImport '$($Node.Name)' has no matching typed signature at $Path."}
      if($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall'){
       $c5Plan=Get-SharnouNativeMemoryBorrowCallPlan -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$Node.NativeMemoryBorrowModule) -Symbol ([string]$Node.NativeMemoryBorrowSymbol)
       if([int]$c5Plan.LogicalParameterCount -ne $argc -or [int]$c5Plan.AbiArgumentCount -lt $argc -or [int]$c5Plan.AbiArgumentCount -gt 6){throw "C5 native borrow call '$($Node.Name)' has an invalid expanded Win64 argument count at $Path."}
       $high=[Math]::Max([int]$high,[int]$c5Plan.AbiArgumentCount)
      }
      if([bool]$rule.a4b_probe_extra_slot-and $script:A4BCallBoundaryProbeEnabled-and $script:OutputKind -eq 'Executable'){$high=[Math]::Max([int]$high,[int]($argc+1))}
     }
    }else{throw "Unsupported temp evaluation mode '$mode' for '$builtin'."}
    $high=[Math]::Max([int]$high,[int]$rule.fixed_high_water_slots)
   }else{
    if(-not $script:Functions.ContainsKey([string]$Node.Name)){throw "Call '$($Node.Name)' is not a known language function at $Path."}
    $callee=$script:Functions[[string]$Node.Name];if(@($callee.Parameters).Count -ne $argc){throw "Language call '$($Node.Name)' argument count mismatch at $Path."}
    $target=[string]$callee.Context.FunctionId;if([string]::IsNullOrEmpty($target)){$target='function:'+ [string]$callee.Index+':'+[string]$callee.Name}
    for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))}
   }
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeBufferRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeStructRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   $raw=if($null -eq $entry){[long]0}else{[long]$entry.scratch_byte_extent}
   $al=if($null -eq $entry){[long]0}else{[long]$entry.aligned_extent_bytes}
   $entryForCallSite=$entry
   $sizingMode=if($null -eq $entry){'none'}else{'contract'}
   $lengthConstant=$null
   if($builtin -ceq 'MemoryFill'){
    if($argc -ne 2){throw "MemoryFill AST at $Path must have exactly two arguments."}
    if([long]$entry.scratch_byte_extent -ne 4096 -or [long]$entry.aligned_extent_bytes -ne 4096){throw 'MemoryFill scratch contract maximum must remain 4096 bytes.'}
    $lengthValue=Get-ConstantValue -Node $Node.Arguments[0]
    if($lengthValue.Known -and $lengthValue.Type -ceq 'Integer'){
     $requestedLength=[long]$lengthValue.Value
     if($requestedLength -ge 0 -and $requestedLength -le 4096){
      $lengthConstant=[int]$requestedLength
      $raw=$requestedLength
      $al=if($raw -eq 0){[long]0}else{[long](Align-Up -Value ([int]$raw) -Alignment 0x10)}
      $sizingMode='constant_length'
      $regions=[Collections.Generic.List[object]]::new()
      if($raw -gt 0){
       foreach($region in @($entry.regions)){
        $regionStart=[long]$region.start_offset_bytes
        $regionEnd=[Math]::Min([long]$region.end_offset_exclusive_bytes,$raw)
        if($regionStart -lt $regionEnd){
         $regions.Add([pscustomobject][ordered]@{name=[string]$region.name;start_offset_bytes=[int]$regionStart;end_offset_exclusive_bytes=[int]$regionEnd;operation=[string]$region.operation;alignment_bytes=[int]$region.alignment_bytes})
        }
       }
      }
      $entryForCallSite=[pscustomobject]@{regions=@($regions.ToArray())}
     }else{$sizingMode='contract_maximum'}
    }else{$sizingMode='contract_maximum'}
   }
   Add-A4C4ScratchCallSite $CallSites $Node $Path $kind $builtin $target $high $raw $al $entryForCallSite $sizingMode $lengthConstant
   return [int]$high
  }
  default{throw "Unsupported AST expression kind '$($Node.Kind)' at $Path; planner fails closed."}
 }
}
function Measure-A4C4AstStatementsTempSlots {
 param([object[]]$Statements,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 $high=0
 for($i=0;$i -lt @($Statements).Count;$i++){
  $s=$Statements[$i];$p="$Path.statements[$i]";$need=0
  switch -CaseSensitive ([string]$s.Kind){
   'NativeStructDump'{$need=3}
   {$_ -in @('Let','Assign','Print','Return','ComCallStatement')}{
    if($null -ne $s.Expression){
     if($s.Kind -eq 'Let'-and ([string]$s.Type).StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)){
      if($s.Expression.Kind -cne 'Call'-or [string]$s.Expression.Builtin -cne 'NativeBufferCreate'){throw "NativeBuffer local at $p is not a compiler-owned constructor AST."}
      $null=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites
     }else{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites}
    }
   }
   'NativeStructFieldStore'{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.field_value') $CallSites}
   'NativeStructDump'{$need=3}
   'Block'{$need=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.block') $CallSites}
   'If'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $t=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.then') $CallSites
    $e=Measure-A4C4AstStatementsTempSlots @($s.ElseStatements) $Context ($p+'.else') $CallSites
    $need=[Math]::Max([int]$c,[int]$t);$need=[Math]::Max([int]$need,[int]$e)
   }
   'While'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $b=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.body') $CallSites
    $need=[Math]::Max([int]$c,[int]$b)
   }
   default{throw "Unsupported AST statement kind '$($s.Kind)' at $p; planner fails closed."}
  }
  $high=[Math]::Max([int]$high,[int]$need)
 }
 return [int]$high
}
function Measure-FunctionScratchDemand {
 param([Parameter(Mandatory=$true)][object]$Context,[object[]]$BodyStatements,[object]$ReturnExpression=$null)
 $calls=[Collections.Generic.List[object]]::new()
 $temps=Measure-A4C4AstStatementsTempSlots $BodyStatements $Context 'body' $calls
 if($null -ne $ReturnExpression){$r=Measure-A4C4AstExpressionTempSlots $ReturnExpression 0 $Context 'return' $calls;$temps=[Math]::Max([int]$temps,[int]$r)}
 $raw=[long]0;$aligned=[long]0
 foreach($c in $calls){if([long]$c.scratch_byte_extent -gt $raw){$raw=[long]$c.scratch_byte_extent};if([long]$c.scratch_aligned_extent_bytes -gt $aligned){$aligned=[long]$c.scratch_aligned_extent_bytes}}
 if($temps -lt 0-or $temps -gt 1024){throw "AST temp high-water outside supported range: $temps."}
 $scratchPos=[long](0x80+([long]$Context.SlotCount*16)+([long]$temps*16));$scratchEnd=$scratchPos+$aligned
 if($scratchPos -lt 0x80-or $scratchPos -gt 0x100000-or $scratchEnd -gt 0x100000){throw "AST scratch extent exceeds 1 MiB: base=0x$('{0:X}'-f $scratchPos) end=0x$('{0:X}'-f $scratchEnd)."}
 $rows=[Collections.Generic.List[object]]::new()
 foreach($c in $calls){
  $regions=[Collections.Generic.List[object]]::new()
  foreach($r in @($c.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;absolute_start_offset=[long]($scratchPos+[long]$r.start_offset_bytes);absolute_end_offset_exclusive=[long]($scratchPos+[long]$r.end_offset_exclusive_bytes);operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}
  $rows.Add([pscustomobject][ordered]@{ast_path=$c.ast_path;call_kind=$c.call_kind;source_file=$c.source_file;line=$c.line;column=$c.column;source_name=$c.source_name;builtin_identity=$c.builtin_identity;function_target=$c.function_target;temp_slots_required_from_base=$c.temp_slots_required_from_base;scratch_byte_extent=$c.scratch_byte_extent;scratch_aligned_extent_bytes=$c.scratch_aligned_extent_bytes;scratch_sizing_mode=$c.scratch_sizing_mode;scratch_length_constant=$c.scratch_length_constant;frame_is_separate_for_language_function=$c.frame_is_separate_for_language_function;regions=@($regions.ToArray())})
 }
 $plan=[pscustomobject][ordered]@{
  schema='sharnou.compiler.ast-scratch-plan.v1';contract_version=1;function_id=[string]$Context.FunctionId;slot_count=[int]$Context.SlotCount
  temp_high_water_slots=[int]$temps;temporary_storage_bytes=[int]($temps*16);scratch_position=[int]$scratchPos
  scratch_byte_demand=[int]$raw;scratch_aligned_demand_bytes=[int]$aligned;scratch_end_offset=[long]$scratchEnd;frame_limit_bytes=0x100000
  native_buffer_storage_separate=$true;outgoing_call_frames_separate=$true;scratch_contract_sha256=$script:A4C4ScratchContractSha256;temporary_contract_sha256=$script:A4C4TempContractSha256
  ast_call_site_count=[int]$rows.Count;ast_call_sites=@($rows.ToArray())
 }
 $json=ConvertTo-Json -InputObject $plan -Depth 80 -Compress;$sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $plan|Add-Member -NotePropertyName plan_sha256 -NotePropertyValue $digest
 return $plan
}

function Set-FrameSize {
    param([object] $Context, [object[]] $BodyStatements, [object] $ReturnExpression = $null)
    $plan=Measure-FunctionScratchDemand -Context $Context -BodyStatements $BodyStatements -ReturnExpression $ReturnExpression
    $Context.TempSlots=[int]$plan.temp_high_water_slots
    $Context.TempHighWaterSlots=[int]$plan.temp_high_water_slots
    $Context.ScratchPosition=[int]$plan.scratch_position
    $Context.ScratchDemandBytes=[int]$plan.scratch_byte_demand
    $Context.ScratchAlignedDemandBytes=[int]$plan.scratch_aligned_demand_bytes
    $Context.ScratchPlan=$plan
    $scratchEnd=[long]$plan.scratch_end_offset
    if($Context.NativeBufferRequests.Count -gt 0){$baseRequired=[int](Align-Up -Value ([int][Math]::Max([long]0x100,$scratchEnd)) -Alignment 0x10)}
    else{$baseRequired=[int][Math]::Max([long]0xF8,$scratchEnd)}
    $required=$baseRequired
    $Context.NativeBufferFrameLayout = $null
    $Context.NativeBufferLocalObjects.Clear()
    if ($Context.NativeBufferRequests.Count -gt 0) {
        if ($script:OutputKind -ne 'Executable') { throw 'NativeBuffer guard lifecycle v1 is supported only in executable images; DLL/leaf exports are excluded.' }
        $layout = New-SharnouNativeBufferFrameLayout -FunctionId ([string]$Context.FunctionId) -FrameBaseOffset ([long]$baseRequired) -Buffers ($Context.NativeBufferRequests.ToArray())
        $null = Test-SharnouNativeBufferFrameLayout -Layout $layout
        $Context.NativeBufferFrameLayout = $layout
        foreach ($request in $Context.NativeBufferRequests) {
            $object = New-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -SymbolId ([int]$request.symbol_id)
            $null = Test-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -Object $object
            $Context.NativeBufferLocalObjects.Add($object)
        }
        $labelOwner = ([string]$Context.FunctionId -replace '[^A-Za-z0-9_]','_')
        $Context.NativeBufferGuardLeadingFailureLabel = '__nb_guard_leading_fail_' + $labelOwner
        $Context.NativeBufferGuardTrailingFailureLabel = '__nb_guard_trailing_fail_' + $labelOwner
        $required = [int][Math]::Max([long]$baseRequired,[long]$layout.frame_end_offset)
    }
    $Context.NativeStructFrameLayout=$null
    $Context.NativeStructLocalObjects.Clear()
    if($Context.NativeStructRequests.Count -gt 0){
        if($script:OutputKind -ne 'Executable'){throw 'TRI-0.2B NativeStruct stack objects are supported only in executable images.'}
        [long]$structCursor=$required
        $structStart=$structCursor
        $structRows=[Collections.Generic.List[object]]::new()
        foreach($request in @($Context.NativeStructRequests.ToArray()|Sort-Object symbol_id)){
            $size=[long]$request.size_bytes
            $alignment=[int]$request.alignment_bytes
            if($size -le 0 -or $size -gt 0x100000 -or $alignment -notin @(4,8)){
                throw "Invalid NativeStruct size/alignment for '$($request.target_struct)'."
            }
            $structCursor=[long](Align-Up -Value ([int]$structCursor) -Alignment $alignment)
            $start=[long]$structCursor
            $end=$start+$size
            if($end -gt 0x100000 -or $end -le $start){throw "NativeStruct '$($request.name)' exceeds the one-megabyte frame limit."}
            $object=[pscustomobject][ordered]@{
                source_symbol_id=[int]$request.symbol_id
                name=[string]$request.name
                target_struct=[string]$request.target_struct
                size_bytes=[int]$size
                alignment_bytes=$alignment
                frame_offset=[int]$start
                frame_end_offset=[int]$end
                frame_displacement=[int]($start-0xF0)
                owner_scope_id=[int]$request.owner_scope_id
                owner_function_id=[string]$request.owner_function_id
                zero_initialize=$true
            }
            if($object.frame_offset % $alignment -ne 0){throw "NativeStruct '$($request.name)' received a misaligned frame offset."}
            if([string]$object.owner_function_id -cne [string]$Context.FunctionId){throw "NativeStruct '$($request.name)' crossed a function frame ownership boundary."}
            $Context.NativeStructLocalObjects.Add($object)
            $structRows.Add($object)
            $structCursor=$end
        }
        $Context.NativeStructFrameLayout=[pscustomobject][ordered]@{
            schema='sharnou.compiler.native-struct-frame-layout.v1'
            function_id=[string]$Context.FunctionId
            frame_base_offset=[long]$structStart
            frame_end_offset=[long]$structCursor
            allocated_bytes=[long]($structCursor-$structStart)
            object_count=$structRows.Count
            objects=@($structRows.ToArray())
            pointer_only_abi=$true
            by_value_allowed=$false
        }
        $required=[int](Align-Up -Value ([int]$structCursor) -Alignment 16)
    }
    $extraPushCount = [int]$Context.SavedNonvolatileRegisters.Count
    $subAllocation = (Align-Up -Value ($required + (8 * $extraPushCount)) -Alignment 0x10) - (8 * $extraPushCount)
    if ($subAllocation -lt $required -or $subAllocation -le 0xF0 -or ($subAllocation % 8) -ne 0) {
        throw "Invalid unwindable stack allocation: required=$required extra_pushes=$extraPushCount allocation=$subAllocation."
    }
    if ($subAllocation -gt 0x100000) { throw "Function or main frame is too large: $subAllocation bytes." }
    if ($required -gt 0x100000) { throw "Function or main frame required-local extent exceeds 1 MiB: $required bytes." }
    $Context.RequiredLocalBytes = $required
    $Context.SubAllocationBytes = [int]$subAllocation
    $Context.FrameSize = [int]$subAllocation
    $Context.TotalStackDeltaBytes = [int](8 * (1 + $extraPushCount) + $subAllocation)
    if (($Context.TotalStackDeltaBytes % 16) -ne 8) { throw 'Windows x64 stack-alignment invariant failed after nonvolatile pushes and local allocation.' }

    if ($Context.NativeBufferLocalObjects.Count -gt 0 -and ([string]::IsNullOrEmpty($Context.NativeBufferGuardLeadingFailureLabel) -or [string]::IsNullOrEmpty($Context.NativeBufferGuardTrailingFailureLabel))) { throw 'NativeBuffer frame has no distinct leading/trailing guard-failure routes.' }
    foreach($object in $Context.NativeStructLocalObjects){
        if([int]$object.frame_end_offset -gt $Context.RequiredLocalBytes -or [int]$object.frame_end_offset -gt $Context.SubAllocationBytes){
            throw "NativeStruct '$($object.name)' escapes the final compiler-owned frame allocation."
        }
    }
}
function Bind-SharnouNativeMemoryBorrowCalls {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Contexts)

    $contextById = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($context in $Contexts) {
        $id = [string]$context.FunctionId
        if ($contextById.ContainsKey($id)) { throw "Duplicate compiler function context '$id'." }
        $contextById.Add($id,$context)
    }

    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($call in $script:NativeMemoryBorrowCalls) {
        $functionId = [string]$call.FunctionId
        if (-not $contextById.ContainsKey($functionId)) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has no owning compiler frame.'
        }
        $context = $contextById[$functionId]
        $signature = $call.NativeMemoryBorrowSignature
        $parameters = @($signature.SourceParameters)
        $activeScopes = @($call.ActiveLexicalScopeIds | ForEach-Object { [string]$_ })
        if ($activeScopes.Count -eq 0 -or @($call.Arguments).Count -ne $parameters.Count) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has incomplete lexical-scope or logical-argument metadata.'
        }

        $validatedArguments = [System.Collections.Generic.List[object]]::new()
        $auditArguments = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            $argument = $call.Arguments[$i]
            if ($argument.Kind -cne 'Variable' -or [int]$argument.SymbolId -le 0) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow arguments must be direct, compiler-owned variable references.'
            }
            if ([string]$argument.OwnerFunctionId -cne $functionId -or [string]$argument.OwnerScopeId -cnotin $activeScopes) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow argument crosses a function or lexical-scope ownership boundary.'
            }
            if ([string]$argument.Type -cne [string]$parameter.type) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "C5 logical argument '$($parameter.name)' has the wrong canonical source type."
            }

            $kind = [string]$parameter.kind
            if ($kind -ceq 'native_buffer') {
                $matches = @($context.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$argument.SymbolId })
                if ($matches.Count -ne 1) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' does not resolve to exactly one C4 compiler-owned local object."
                }
                $object = $matches[0]
                if ([string]$object.owner_function_id -cne $functionId -or
                    [int]$object.owner_scope_id -ne [int]$argument.OwnerScopeId -or
                    [string]$object.owner_scope_id -cnotin $activeScopes -or
                    [string]$object.canonical_type -cne [string]$parameter.type -or
                    [string]$object.element_type -cne [string]$parameter.elementType -or
                    [int]$object.element_width_bytes -ne [int]$parameter.elementWidthBytes -or
                    [string]$object.access -cne [string]$parameter.access -or
                    [string]$object.memory_descriptor_variant_name -cne [string]$parameter.descriptor -or
                    [string]$object.borrow -cne 'synchronous_call' -or
                    [string]$object.lifetime -cne 'lexical_scope' -or
                    [bool]$object.nullable) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' violates the registered type, descriptor, access, owner, capacity or lifetime contract."
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativeBufferVariable'
                    type=[string]$object.canonical_type
                    descriptor=[string]$object.memory_descriptor_variant_name
                    elementType=[string]$object.element_type
                    elementWidthBytes=[int]$object.element_width_bytes
                    access=[string]$object.access
                    nullable=$false
                    borrow=[string]$object.borrow
                    lifetime=[string]$object.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=[int]$object.capacity_bytes
                    elementCount=[int]$object.element_count
                    symbolId=[string]$object.source_symbol_id
                    ownerFunctionId=[string]$object.owner_function_id
                    declaredScopeId=[string]$object.owner_scope_id
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance='compiler_local'
                    storageKind='NativeBufferPayload'
                    frameId=[string]$object.frame_id
                    ownerFunctionId=[string]$object.owner_function_id
                    ownerScopeId=[int]$object.owner_scope_id
                    sourceSymbolId=[int]$object.source_symbol_id
                    payloadOffset=[int]$object.payload_offset
                    descriptorOffset=[int]$object.descriptor_offset
                    descriptorPointerOffset=[int]$object.descriptor_pointer_offset
                    descriptorCapacityOffset=[int]$object.descriptor_capacity_offset
                    frameBaseRegister='RBP'
                    frameDisplacement=[int]([int]$object.payload_offset - 0xF0)
                    capacityBytes=[int]$object.capacity_bytes
                    capacitySource='same_native_buffer_local_object'
                }
            }
            elseif ($kind -ceq 'native_pointer') {
                $origin = [string]$argument.Provenance
                if ($origin -notin @('compiler_local','compiler_static_data','borrowed_parameter')) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer argument has no compiler-verified provenance.'
                }
                if ($origin -cne 'compiler_static_data' -and
                    ([string]$argument.PointeeOwnerFunctionId -cne $functionId -or
                     [string]$argument.FrameId -cne $functionId -or
                     [string]$argument.PointeeOwnerScopeId -cnotin $activeScopes)) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee escapes its owning function or lexical lifetime.'
                }
                if ($origin -ceq 'compiler_local') {
                    $pointeeOffset = 0x80 + (16 * [int]$argument.PointeeSlot)
                    if ([int]$argument.PointeeSlot -lt 0 -or ($pointeeOffset % [int]$parameter.minimumAlignment) -ne 0) {
                        Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee does not meet the registered alignment requirement.'
                    }
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativePointerVariable'
                    type=[string]$parameter.type
                    descriptor=[string]$parameter.descriptor
                    elementType=[string]$parameter.elementType
                    elementWidthBytes=[int]$parameter.elementWidthBytes
                    access=[string]$parameter.access
                    nullable=$false
                    borrow=[string]$parameter.borrow
                    lifetime=[string]$parameter.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=$null
                    elementCount=$null
                    symbolId=[string]$argument.SymbolId
                    ownerFunctionId=$functionId
                    declaredScopeId=[string]$argument.OwnerScopeId
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance=$origin
                    storageKind=if ($origin -ceq 'compiler_static_data') { 'StaticReadOnlyData' } else { 'NativePointerPointee' }
                    pointerVariableSymbolId=[int]$argument.SymbolId
                    pointerVariableSlot=[int]$argument.Slot
                    pointerVariableOwnerScopeId=[int]$argument.OwnerScopeId
                    pointeeSymbolId=[int]$argument.PointeeSymbolId
                    pointeeOwnerScopeId=[int]$argument.PointeeOwnerScopeId
                    pointeeOwnerFunctionId=[string]$argument.PointeeOwnerFunctionId
                    pointeeFrameId=[string]$argument.FrameId
                    pointeeSlot=[int]$argument.PointeeSlot
                    minimumAlignment=[int]$parameter.minimumAlignment
                }
            }
            else {
                Throw-SourceError -Line $call.Line -Column $call.Column -Message "C5 registry contains unsupported source parameter kind '$kind'."
            }

            $validatedArguments.Add($normalized)
            $auditArguments.Add([pscustomobject][ordered]@{
                astNodeKind='NativeMemoryBorrowArg'
                argumentOrdinal=$i
                sourceAstNodeKind=[string]$argument.Kind
                sourceParameter=[string]$parameter.name
                sourceSymbol=[string]$argument.Name
                sourceSymbolId=[int]$argument.SymbolId
                kind=$kind
                type=[string]$normalized.type
                descriptor=[string]$normalized.descriptor
                access=[string]$normalized.access
                elementType=[string]$normalized.elementType
                elementWidthBytes=[int]$normalized.elementWidthBytes
                minimumAlignment=[int]$normalized.minimumAlignment
                nullable=$false
                borrow=[string]$normalized.borrow
                lifetime=[string]$normalized.lifetime
                capacityBytes=$normalized.capacityBytes
                elementCount=$normalized.elementCount
                ownerFunctionId=[string]$normalized.ownerFunctionId
                declaredScopeId=[string]$normalized.declaredScopeId
                dataPointer=$dataPointer
            })
        }

        $null = Assert-SharnouNativeMemoryBorrowAstArguments -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$call.NativeMemoryBorrowModule) -Symbol ([string]$call.NativeMemoryBorrowSymbol) -AstArguments ($validatedArguments.ToArray()) -CallSiteContext ([pscustomobject]@{
            ownerFunctionId=$functionId
            activeLexicalScopeIds=@($activeScopes)
        })
        $call | Add-Member -NotePropertyName NativeMemoryBorrowArguments -NotePropertyValue ($auditArguments.ToArray())
        $records.Add([pscustomobject][ordered]@{
            astNodeKind='NativeMemoryBorrowCall'
            module=[string]$call.NativeMemoryBorrowModule
            symbol=[string]$call.NativeMemoryBorrowSymbol
            alias=[string]$call.NativeMemoryBorrowAlias
            functionId=$functionId
            sourceFile=[string]$call.File
            line=[int]$call.Line
            column=[int]$call.Column
            activeLexicalScopeIds=@($activeScopes)
            logicalArgumentCount=$validatedArguments.Count
            arguments=@($auditArguments.ToArray())
            returnContract=$signature.ReturnContract
            executionStatus='C5_AST_BOUND_NO_EMISSION'
        })
    }
    return $records.ToArray()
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
            } elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Function.Parameters[$i].Type) -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Function.Parameters[$i].Type))) {
                # HANDLE and NativePointer<T> are full-width Win64 pointer-class values.
                # Never home these through the 32-bit integer argument registers.
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'Native pointer/handle parameter exceeds Windows x64 argument registers.' }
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
    $expectedCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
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
foreach ($stalePath in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), ($outputFullPath + '.native-types.json'), ($outputFullPath + '.nc3b3a.json'), ($outputFullPath + '.unwindinfo.bin'), ($outputFullPath + '.unwindinfo.json'), ($outputFullPath + '.unwind-linkmap.json'), ($outputFullPath + '.native-buffers.json'), ($outputFullPath + '.native-buffer-guards.json'), ($outputFullPath + '.c5-borrow-ast.json'), ($outputFullPath + '.c5-borrow-calls.json'), ($outputFullPath + '.tri02b-struct-ast.json'))) {
    if (Test-Path -LiteralPath $stalePath) { Remove-Item -LiteralPath $stalePath -Force }
}

$script:OutputKind = $OutputKind
$script:EnableInternalAbiTestIntrinsics = [bool]$EnableInternalAbiTestIntrinsics
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:NativeTypeRegistry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
$script:NativeTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:NativeStructLayoutManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11StructLayouts.v1.json'))
$script:NativeStructLayoutSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11StructLayouts.v1.schema.json'))
$script:NativeStructLayoutRegistry = Read-SharnouWin64StructLayoutRegistry -ManifestPath $script:NativeStructLayoutManifestPath -SchemaPath $script:NativeStructLayoutSchemaPath
$script:NativeStructRefUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:Win64ComManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11ComContracts.v1.json'))
$script:Win64ComSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11ComContracts.v1.schema.json'))
$script:Win64ComContractValidation = Test-SharnouWin64ComContract -ManifestPath $script:Win64ComManifestPath -SchemaPath $script:Win64ComSchemaPath
if ($script:Win64ComContractValidation.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $script:Win64ComContractValidation.interface_count -ne 16 -or $script:Win64ComContractValidation.method_count -ne 26) { throw 'TRI-0.2C requires the frozen 16-interface / 26-method TRI-0.2A contract.' }
$script:Win64ComManifest = Get-Content -LiteralPath $script:Win64ComManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
$script:ComInterfaceMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$script:ComMethodMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach ($comInterface in @($script:Win64ComManifest.interfaces)) { $script:ComInterfaceMap.Add([string]$comInterface.name,$comInterface) }
foreach ($comMethod in @($script:Win64ComManifest.methods)) { $script:ComMethodMap.Add([string]$comMethod.contractId,$comMethod) }
$script:ComTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:ComMethodCallRecords = [System.Collections.Generic.List[object]]::new()
$script:ComExpressionRecords = [System.Collections.Generic.List[object]]::new()
. (Join-Path $PSScriptRoot 'SharnouC1ComMethodSyntax.ps1')
. (Join-Path $PSScriptRoot 'SharnouC1ComOwnership.ps1')
$script:ComDiagnosticOutputPath = $outputFullPath + '.tri02c-com-diagnostics.json'
if (Test-Path -LiteralPath $script:ComDiagnosticOutputPath) { Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force }
$script:C4CodeUnit = $null
$script:C4Registry = $null
$script:C4PolicyPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbePolicy.v1.json'))
$script:C4FramePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbeFrame.v4_1.json'))
if ($script:C4RuntimeProbeEnabled) {
    foreach ($requiredC4Path in @($script:C4PolicyPath,$script:C4FramePath,$script:Win64ComManifestPath)) {
        if (-not (Test-Path -LiteralPath $requiredC4Path -PathType Leaf)) { throw "Required C4 runtime-probe contract input is missing: $requiredC4Path" }
    }
    $c4DispatcherModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4ComDispatcher.ps1'))
    $c4IntrinsicsModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4Intrinsics.ps1'))
    if (-not (Test-Path -LiteralPath $c4DispatcherModule -PathType Leaf) -or -not (Test-Path -LiteralPath $c4IntrinsicsModule -PathType Leaf)) {
        throw 'C4 runtime-probe producer modules are incomplete.'
    }
    . $c4DispatcherModule
    . $c4IntrinsicsModule
    $script:C4Policy = Get-Content -LiteralPath $script:C4PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4Frame = Get-Content -LiteralPath $script:C4FramePath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4CodeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath $script:C4PolicyPath -FrameManifestPath $script:C4FramePath -ComContractsPath $script:Win64ComManifestPath
    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit
}
$script:NativeMemoryBorrowManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemoryBorrowSignatures.v1.json'))
$script:NativeMemoryBorrowRegistry = Read-SharnouNativeMemoryBorrowManifest -Path $script:NativeMemoryBorrowManifestPath
foreach ($borrowSignature in $script:NativeMemoryBorrowRegistry.Signatures.Values) {
    $borrowAlias = [string]$borrowSignature.Alias
    if ([string]::IsNullOrWhiteSpace($borrowAlias) -or $script:NativeMemoryBorrowAliases.ContainsKey($borrowAlias)) { throw "C5 native-memory borrow registry contains an empty or duplicate alias '$borrowAlias'." }
    $script:NativeMemoryBorrowAliases.Add($borrowAlias,$borrowSignature)
}
# The C5 validator imports its shared ABI dependency inside its own manifest-loader
# scope. Restore Stage0's direct Win64 ABI command exports for the main parser/emitter.
Import-Module -Name $script:Win64AbiModulePath -Force -ErrorAction Stop
$script:NativeMemoryBorrowImportOrder = @('SharnouProbeReadU8Span','SharnouProbeWriteU8Span','SharnouProbeTransformI32Span','SharnouProbeCopyU8Pair','SharnouProbeMergeThreeBuffers','SharnouProbeReadU8Single','SharnouProbeReadWriteI32Single')
for ($borrowImportIndex=0; $borrowImportIndex -lt $script:NativeMemoryBorrowImportOrder.Count; $borrowImportIndex++) {
    $borrowImportSymbol=[string]$script:NativeMemoryBorrowImportOrder[$borrowImportIndex]
    $borrowImportSignature=Resolve-SharnouNativeMemoryBorrowSignature -Registry $script:NativeMemoryBorrowRegistry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $borrowImportSymbol
    $borrowImportOffset=[int](0x1A0+($borrowImportIndex*8))
    $borrowImportEntry=[pscustomobject][ordered]@{Module=[string]$borrowImportSignature.Module;Symbol=$borrowImportSymbol;Alias=[string]$borrowImportSignature.Alias;ImportOffset=$borrowImportOffset;ImportRva=[UInt32](0x3000+$borrowImportOffset);Ordinal=$borrowImportIndex}
    $script:NativeMemoryBorrowImportEntries.Add($borrowImportEntry)
    $script:NativeMemoryBorrowImportBySymbol.Add($borrowImportSymbol,$borrowImportEntry)
}
$script:NativeAbiManifest = Load-SharnouNativeAbiManifest
$script:NativeImports = $script:NativeAbiManifest.Imports
foreach ($borrowAlias in $script:NativeMemoryBorrowAliases.Keys) {
    if (@($script:NativeImports.Values | Where-Object { [string]$_.Alias -ceq [string]$borrowAlias }).Count -gt 0) { throw "C5 borrow alias '$borrowAlias' collides with the NativeImport registry." }
}
$script:NativeA4BProbeApiNames = @()
if ($script:A4BCallBoundaryProbeEnabled -and $OutputKind -eq 'Executable') {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeName = "SharnouProbeArity$probeArity"
        $probeAlias = "sh_a4b_probe_arity$probeArity"
        $probeTypes = @()
        for ($probeArgument = 0; $probeArgument -lt $probeArity; $probeArgument++) { $probeTypes += 'DWORD' }
        $probeIatOffset = [UInt32](0x1A0 + ($probeArity * 8))
        $probeSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeName -ParameterTypeNames $probeTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
        $probeEntry = [pscustomobject]@{
            Module = 'Sharnou.dll'
            Name = $probeName
            Alias = $probeAlias
            Signature = $probeSignature
            ManifestEntry = $null
        }
        $script:NativeImports.Add('Sharnou.dll!' + $probeName, $probeEntry)
        $script:NativeA4BProbeApiNames += $probeName
    }

    # Explicit opt-in mixed-width test import: HANDLE values must remain 64-bit,
    # including when they occupy caller stack slots beyond the four argument registers.
    $probeMixedName = 'SharnouProbeMixed'
    $probeMixedAlias = 'sh_a4b_probe_mixed'
    $probeMixedTypes = @('HANDLE','DWORD','DWORD','DWORD','HANDLE','DWORD')
    $probeMixedIatOffset = [UInt32]0x228
    $probeMixedSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeMixedName -ParameterTypeNames $probeMixedTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeMixedIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
    $probeMixedEntry = [pscustomobject]@{
        Module = 'Sharnou.dll'
        Name = $probeMixedName
        Alias = $probeMixedAlias
        Signature = $probeMixedSignature
        ManifestEntry = $null
    }
    $script:NativeImports.Add('Sharnou.dll!' + $probeMixedName, $probeMixedEntry)
    $script:NativeA4BProbeApiNames += $probeMixedName
}
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_is_null'; Builtin = 'StringIsNull'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8'; Builtin = 'SpanReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8_at'; Builtin = 'SpanReadByteAt'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_write_u8'; Builtin = 'SpanWriteByte'; ParameterTypes = @('String', 'Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_read_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'read_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_write_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'write_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_i32_read_write'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<I32>'; BufferElementType = 'I32'; BufferAccess = 'read_write' }
)
if ($EnableInternalAbiTestIntrinsics) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_rbx_clobber'
        Builtin = 'AbiTestRbxClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($EnableNativeBufferGuardTestIntrinsics) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_leading'; Builtin='NativeBufferGuardCorruptLeading'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' },
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_trailing'; Builtin='NativeBufferGuardCorruptTrailing'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' }
    )
}
if ($script:C4RuntimeProbeEnabled) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='c4_probe_init_frame'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I001'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_view'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I002'; ParameterTypes=@(); ReturnType='ComRef<T>' },
        [pscustomobject]@{ Name='c4_probe_set_hresult_mode'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I003'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_fixture_ptr'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I004'; ParameterTypes=@('Integer'); ReturnType='NativeBufferDataRef<U8>' },
        [pscustomobject]@{ Name='c4_probe_trace_header'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I005'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_TRACE_HEADER_V1>' },
        [pscustomobject]@{ Name='c4_probe_diag_counters'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I006'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_DIAG_COUNTERS_V1>' }
    )
}
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
foreach($nativeEntry in $script:NativeImports.Values){
    $nativeSignature=$nativeEntry.Signature
    $nativeTypes=@($nativeSignature.Parameters|ForEach-Object{[string]$_.Type})
    if($script:Builtins.ContainsKey([string]$nativeEntry.Alias)){throw "Native alias conflicts with existing builtin: $($nativeEntry.Alias)"}
    $script:Builtins.Add([string]$nativeEntry.Alias,[pscustomobject]@{Name=[string]$nativeEntry.Alias;Builtin='NativeImport';ParameterTypes=$nativeTypes;ReturnType=[string]$nativeSignature.ReturnType;Signature=$nativeSignature})
}
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }
$exportedFunctions = @($script:Functions.Values | Where-Object { $_.Exported })
if ($script:OutputKind -eq 'Executable' -and ($exportedFunctions.Count -gt 0 -or $script:NativeSehPersonalityEnabled)) {
    Throw-SourceError -Line 1 -Column 1 -Message 'Dynamic-library exports and the native SEH personality profile require -OutputKind DynamicLibrary.'
}
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($script:C5NativeMemoryProbeEnabled) {
        if ($exportedFunctions.Count -ne 0 -or $script:C5NativeMemoryProbeDefinitions.Count -ne 7) {
            throw 'C5.4 requires exactly seven compiler-owned native exports and forbids additional language exports.'
        }
        $privateFunctions = @($script:Functions.Values | Where-Object { -not $_.Exported })
        if ($privateFunctions.Count -lt 1) { throw 'C5.4 DLL source must retain at least one private Sharnou function for the compiler-owned unwind pipeline.' }
    } elseif ($exportedFunctions.Count -eq 0) {
        throw 'DynamicLibrary output requires at least one explicit export fn declaration; the native leaf profile does not replace the owned language-function baseline.'
    }
    if ($script:NativeSehPersonalityEnabled) {
        $reservedNativeNames=@('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
        foreach ($reservedName in $reservedNativeNames) {
            if ($script:Functions.ContainsKey($reservedName)) { throw "Function symbol '$reservedName' is reserved for the NC.3B.4C.1 native SEH leaf profile." }
        }
    }
    foreach ($exported in $exportedFunctions) {
        $script:SourceDisplay = $exported.ModulePath
        if ($exported.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Throw-SourceError -Line 1 -Column 1 -Message ("Export name '{0}' is not a valid ASCII identifier." -f $exported.Name) }
        if ($exported.Parameters.Count -ne 2 -or $exported.Parameters[0].Type -ne 'String' -or $exported.Parameters[1].Type -ne 'String') { Throw-SourceError -Line 1 -Column 1 -Message ("Export '{0}' must use exactly two String parameters for the four-slot Win64 pointer/length ABI." -f $exported.Name) }
    }
}

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; FunctionId = 'entry:__entry'; RuntimeFailureLabel = '__entry_runtime_fail'; SlotCount = 0; TempSlots = 0; TempHighWaterSlots = 0; ScratchDemandBytes = 0; ScratchAlignedDemandBytes = 0; ScratchPlan = $null; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); NativeBufferRequests=[System.Collections.Generic.List[object]]::new(); NativeBufferFrameLayout=$null; NativeBufferLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeBufferGuardEvents=[System.Collections.Generic.List[object]]::new(); NativeStructRequests=[System.Collections.Generic.List[object]]::new(); NativeStructFrameLayout=$null; NativeStructLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeStructInitEvents=[System.Collections.Generic.List[object]]::new(); NativeStructStoreEvents=[System.Collections.Generic.List[object]]::new(); NativeStructAddressEvents=[System.Collections.Generic.List[object]]::new(); NativeStructActiveUnionArms=[System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal); RootScopeId=-1; NativeBufferGuardLeadingFailureLabel=''; NativeBufferGuardTrailingFailureLabel=''; NativeBufferGuardLeadingFailureOffset=-1; NativeBufferGuardTrailingFailureOffset=-1; CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
$script:MainContext.RootScopeId = Get-CurrentLexicalScopeId
foreach ($module in $script:Modules) { Parse-Module -Module $module }

if ($script:Tri02cComAstOnlyEnabled) {
    if ($script:Tri02bStructAstOnlyEnabled -or $OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02cComAstOnly is an isolated pre-emission mode and cannot be combined with other compiler profiles.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1) { throw '-Tri02cComAstOnly requires at least one registered COM type parameter.' }
    $hasNativeStructAllocations = $script:MainContext.NativeStructRequests.Count -gt 0
    foreach ($functionRecord in $script:Functions.Values) {
        if ($functionRecord.Context.NativeStructRequests.Count -gt 0) { $hasNativeStructAllocations = $true }
    }
    if ($hasNativeStructAllocations) { throw 'PRE_EMISSION_C1 does not allocate NativeStruct<T> locals or emit code.' }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'TRI-0.2C AST audit requires the exact 40-character source commit.' }
    $auditPath = $outputFullPath + '.tri02c-com-ast.json'
    $orderedComSymbols = @($script:ComTypeUsageRecords.ToArray() | Sort-Object symbol_id)
    $resolvedMethodContractCount = Assert-SharnouComMethodContractRegistry
    $orderedComMethodCalls = @($script:ComMethodCallRecords.ToArray())
    $orderedComExpressions = @($script:ComExpressionRecords.ToArray())
    $diagnosticPath = $script:ComDiagnosticOutputPath
    if (Test-Path -LiteralPath $diagnosticPath) { Remove-Item -LiteralPath $diagnosticPath -Force }
    try {
        $ownershipAnalysis = Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords $orderedComSymbols -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic = $null
        if ($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')) {
            $diagnostic = $_.Exception.Data['SharnouC1ComDiagnostic']
        }
        if ($null -ne $diagnostic) {
            $diagnosticEnvelope = [pscustomobject][ordered]@{
                schema = 'sharnou.compiler.tri-0-2c-c1-diagnostics.v1'
                sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
                semanticGate = 'PRE_EMISSION_C1'
                diagnostics = @($diagnostic)
            }
            [IO.File]::WriteAllText($diagnosticPath,($diagnosticEnvelope | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
        }
        throw
    }

    $audit = [pscustomobject][ordered]@{
        schema = 'sharnou.compiler.tri-0-2c-com-ast.v1'
        contractVersion = 1
        sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
        sourcePath = [IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256 = (Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate = 'PRE_EMISSION_C1'
        comManifestSha256 = [string]$script:Win64ComContractValidation.manifest_sha256
        comSchemaSha256 = (Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        comContractsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComContractsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        comSemanticsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComSemanticsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        interfaceCount = $script:ComInterfaceMap.Count
        methodContractCount = $script:ComMethodMap.Count
        resolvedComSymbolCount = $orderedComSymbols.Count
        registeredInterfaceIdentity = $true
        inheritedIUnknownResolution = $true
        typeIdentityDisjointness = $true
        comRefInitialState = 'borrowed'
        comOutCellBytes = 8
        comOutCellAlignmentBytes = 8
        comOutRequiredInitialValue = 'null'
        borrowedComRefReleasable = $false
        ownershipLedgerAvailable = $true
        methodContractResolverComplete = $true
        methodContractResolutionCount = $resolvedMethodContractCount
        resolvedComMethodCallCount = $orderedComMethodCalls.Count
        comMethodCalls = $orderedComMethodCalls
        comExpressions = $orderedComExpressions
        sourceCallOwnershipFlowIntegrated = [bool]$ownershipAnalysis.sourceCallOwnershipFlowIntegrated
        sourceMapLeaseFlowIntegrated = [bool]$ownershipAnalysis.sourceMapLeaseFlowIntegrated
        ownershipAnalysis = $ownershipAnalysis
        nativeStructRegistrySchema = [string]$script:NativeStructLayoutRegistry.Schema
        nativeStructLayoutCount = [int]$script:NativeStructLayoutRegistry.LayoutCount
        nativeStructManifestSha256 = [string]$script:NativeStructLayoutRegistry.ManifestSha256
        executableImportActivation = $false
        machineCodeLowering = $false
        generatedPeImage = $false
        nativeRuntimeExecuted = $false
        symbols = $orderedComSymbols
        registeredInterfaces = @($script:Win64ComManifest.interfaces | ForEach-Object { [pscustomobject]@{name=$_.name;iid=$_.iid;parent=$_.parent;inherited_slot_count=$_.inheritedSlotCount;total_slot_count=$_.totalSlotCount} })
        methodContracts = @($script:Win64ComManifest.methods | ForEach-Object { [pscustomobject]@{contract_id=$_.contractId;interface=$_.interface;slot=$_.slot;byte_offset=$_.byteOffset;return_type=$_.return.type;return_width_bits=$_.return.widthBits;return_signed=$_.return.signed;ownership_effects=@($_.ownershipEffects)} })
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw '-Tri02cComAstOnly unexpectedly produced a PE image.' }
    Write-Host "TRI-0.2C C.1 COM semantic binding completed without PE emission: $auditPath"
    Write-Host ("C.1 interfaces={0}; methods={1}; typed symbols={2}; machine-code lowering=0; PE generation=0" -f $script:ComInterfaceMap.Count,$script:ComMethodMap.Count,$orderedComSymbols.Count)
    return
}

if ($script:Tri02cComVtableLoweringEnabled) {
    if ($OutputKind -ne 'Executable' -or $script:Tri02bStructAstOnlyEnabled -or
        $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or
        $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or
        $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-EnableTri02cComVtableLowering is an isolated executable lowering profile and cannot be combined with other compiler qualification modes.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1 -or $script:ComMethodCallRecords.Count -lt 1) {
        throw '-EnableTri02cComVtableLowering requires typed COM parameters and at least one manifest-bound method call.'
    }
    $null=Assert-SharnouComMethodContractRegistry
    $sourceCommitForC2=[string]$env:SHARNOU_EXACT_HEAD_SHA
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){$sourceCommitForC2=[string]$env:EXPECTED_SOURCE_SHA}
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){throw 'C.2 qualification requires a 40-character exact source commit SHA.'}
    if(Test-Path -LiteralPath $script:ComDiagnosticOutputPath){Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force}
    $script:Tri02cComCallsiteRecords=[Collections.Generic.List[object]]::new()
    try {
        $script:Tri02cComOwnershipAnalysis=Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords @($script:ComTypeUsageRecords.ToArray()) -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic=$null
        if($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')){$diagnostic=$_.Exception.Data['SharnouC1ComDiagnostic']}
        if($null -ne $diagnostic){
            $envelope=[pscustomobject][ordered]@{
                schema='sharnou.compiler.tri-0-2c-c2-diagnostics.v1'
                source_commit=$sourceCommitForC2.ToLowerInvariant()
                semantic_gate='PRE_FRAME_ALLOCATION_C2'
                diagnostics=@($diagnostic)
            }
            [IO.File]::WriteAllText($script:ComDiagnosticOutputPath,($envelope|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
        }
        throw
    }
    if($null -eq $script:Tri02cComOwnershipAnalysis -or
       $script:Tri02cComOwnershipAnalysis.sourceCallOwnershipFlowIntegrated -ne $true -or
       $script:Tri02cComOwnershipAnalysis.sourceMapLeaseFlowIntegrated -ne $true) {
        throw 'C.2 pre-emission gate lacks integrated ownership and Map/Unmap lease evidence.'
    }
}

if ($script:Tri02bStructAstOnlyEnabled) {
    if ($OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02bStructAstOnly is an isolated pre-emission audit mode and cannot be combined with other compiler test/runtime profiles.'
    }
    if ($script:NativeStructRefUsageRecords.Count -lt 1) {
        throw '-Tri02bStructAstOnly requires at least one resolved NativeStructRef<T> parameter.'
    }
    if($script:MainContext.NativeStructRequests.Count -gt 0 -or @($script:Functions.Values|Where-Object{$_.Context.NativeStructRequests.Count -gt 0}).Count -gt 0){
        throw 'PRE_EMISSION_B4 remains strictly type-resolution only; NativeStruct<T> stack allocation belongs to B.5.'
    }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') {
        throw 'TRI-0.2B AST-only evidence requires the exact 40-character source commit environment value.'
    }
    $auditPath = $outputFullPath + '.tri02b-struct-ast.json'
    $orderedSymbols = @($script:NativeStructRefUsageRecords.ToArray() | Sort-Object symbol_id)
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2b-native-struct-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        layoutManifestSha256=[string]$script:NativeStructLayoutRegistry.ManifestSha256
        layoutSchemaSha256=[string]$script:NativeStructLayoutRegistry.SchemaSha256
        layoutModuleSha256=(Get-FileHash -LiteralPath $script:Win64StructLayoutsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate='PRE_EMISSION_B4'
        layoutRegistrySchema=[string]$script:NativeStructLayoutRegistry.Schema
        layoutRegistryLayoutCount=[int]$script:NativeStructLayoutRegistry.LayoutCount
        rootTypeCount=[int]$script:NativeStructLayoutRegistry.RootTypes.Count
        nestedTypeCount=[int]$script:NativeStructLayoutRegistry.NestedTypes.Count
        resolvedSymbolCount=$orderedSymbols.Count
        pointerOnlyAbi=$true
        byValueAllowed=$false
        compilerLayoutResolution=$true
        fieldProjectionEnabled=$false
        fieldLoadStoreLowering=$false
        executableImportActivation=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
        symbols=$orderedSymbols
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) {
        throw '-Tri02bStructAstOnly unexpectedly produced a PE image.'
    }
    Write-Host "TRI-0.2B B.4 NativeStructRef semantic binding completed without PE emission: $auditPath"
    Write-Host ("B.4 resolved symbols={0}; layouts={1}; field-load/store lowering=0; PE generation=0" -f $orderedSymbols.Count,$script:NativeStructLayoutRegistry.LayoutCount)
    return
}

Initialize-A4C4ScratchPlanningContracts
$script:FunctionContexts = [System.Collections.Generic.List[object]]::new()
if ($script:OutputKind -eq 'Executable') {
    Initialize-ContextNonvolatileClobbers -Context $script:MainContext -Statements $script:MainStatements.ToArray()
    Set-FrameSize -Context $script:MainContext -BodyStatements $script:MainStatements.ToArray()
    $script:FunctionContexts.Add($script:MainContext)
}
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Initialize-ContextNonvolatileClobbers -Context $functionObject.Context -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    Set-FrameSize -Context $functionObject.Context -BodyStatements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    $script:FunctionContexts.Add($functionObject.Context)
}

$script:C5NativeMemoryBorrowAuditCalls = @()
if ($script:NativeMemoryBorrowCalls.Count -gt 0) {
    $script:C5NativeMemoryBorrowAuditCalls = @(Bind-SharnouNativeMemoryBorrowCalls -Contexts ($script:FunctionContexts.ToArray()))
    if ($script:OutputKind -ne 'Executable' -or $script:A4BCallBoundaryProbeEnabled) {
        $firstCall = $script:NativeMemoryBorrowCalls[0]
        Throw-SourceError -Line $firstCall.Line -Column $firstCall.Column -Message 'C5.3 borrow emission requires executable output and excludes the independent A4-B test IAT profile.'
    }
    $script:C5BorrowImportsActive = $true
} elseif ($C5BorrowAstOnly) {
    throw '-C5BorrowAstOnly requires at least one registered C5 native-memory borrow call.'
}
if ($C5BorrowAstOnly) {
    $script:C5BorrowImportsActive = $false
    $auditPath = $outputFullPath + '.c5-borrow-ast.json'
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'C5 AST-only evidence requires the exact 40-character source commit environment value.' }
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        borrowManifestSha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        c5BaseCommit='a96d11d62ede18d326d9e504ac139ebca8e3c17c'
        semanticGate='PRE_EMISSION'
        astNodeKind='NativeMemoryBorrowCall'
        signatureCount=7
        callCount=$script:C5NativeMemoryBorrowAuditCalls.Count
        executableImportActivation=$false
        probeDllPeEmission=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        calls=@($script:C5NativeMemoryBorrowAuditCalls)
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw 'C5.2 AST-only mode unexpectedly produced a PE image.' }
    Write-Host "C5.2 AST semantic binding completed without PE emission: $auditPath"
    Write-Host ("C5.2 calls={0}; probe DLL PE emission=0; machine-code lowering=0" -f $script:C5NativeMemoryBorrowAuditCalls.Count)
    return
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:C5BorrowCallsiteRecords = [System.Collections.Generic.List[object]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:CodeLabelOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$script:OwnershipBranchEdges = [System.Collections.Generic.List[object]]::new()
$script:LeafCodeRanges = [System.Collections.Generic.List[object]]::new()
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
if ($script:C4RuntimeProbeEnabled) {
    Register-SharnouC4RdataFixtureBundle -Registry $script:C4Registry | Out-Null
}
$script:UniqueLabel = 0

if ($script:OutputKind -eq 'Executable') {
    $context = $script:MainContext
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label '__entry'
    Emit-Prologue -Context $context
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    Emit-ExecutableStartup
    foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0x31,0xC0))
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEntryEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEntryEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0xB8,0x01,0x00,0x00,0x00))
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $context; $script:TempDepth = 0
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # runtime failure returns zero to the host
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
if ($script:C4RuntimeProbeEnabled) {
    # C4 runtime functions are link-unit-owned, not compiler source functions.
    $script:C4AlignmentGapStart = [int]$script:Code.Count
    $script:C4AlignmentGapLength = (16 - ($script:C4AlignmentGapStart % 16)) % 16
    for ($padIndex = 0; $padIndex -lt $script:C4AlignmentGapLength; $padIndex++) {
        $script:Code.Add([byte]0x90)
    }
    $script:C4CodeBaseOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]$script:C4CodeUnit.codeBytes)
}
# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerStart = $script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0,0xC3)) # return DWORD 0
$script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__sharnou_worker'; kind='leaf_callback'; code_start_offset=$workerStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
if ($script:NativeLeafDefinitions.Count -gt 0) {
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
if ($script:OutputKind -eq 'DynamicLibrary' -and @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' }).Count -gt 0) {
    throw 'DynamicLibrary output cannot contain OS-import call fixups in EXPORTED-1; console, file, window, thread, and graphics runtime calls are not allowed.'
}
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataLength = if ($script:OutputKind -eq 'DynamicLibrary') { 0x200 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0x1000 } else { 0x800 }
$idataVirtualSpan = Align-Up -Value $idataLength -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$c4DataBytes = [byte[]]@()
$c4DataVirtualSpan = [UInt32]0
$c4DataRva = [UInt32]0
if ($script:C4RuntimeProbeEnabled) {
    $c4DataBytes = New-SharnouC4WritableDataImage -Layout $script:C4Registry.WritableDataLayout
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image must be exactly 27,044 zero-initialized bytes.' }
    $c4DataVirtualSpan = [UInt32](Align-Up -Value $c4DataBytes.Length -Alignment 0x1000)
    $c4DataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$idataRva = if ($script:C4RuntimeProbeEnabled) {
    [UInt32]([long]$c4DataRva + [long]$c4DataVirtualSpan)
} else {
    [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$edataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$edataBytes = [byte[]]@(); $edataVirtualSpan = [UInt32]0; $exportDirectorySize = [UInt32]0
if ($script:OutputKind -eq 'DynamicLibrary') {
    $exportTargets=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($exported in $exportedFunctions) { $exportTargets.Add([string]$exported.Name,[string]$exported.Label) }
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
    $moduleName = if ($script:C5NativeMemoryProbeEnabled) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }; $moduleNameOffset = $cursor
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
$script:C4CallEdges = [System.Collections.Generic.List[object]]::new()
foreach ($fixup in $script:CodeFixups) {
    $targetRva = [long]0
    $c4Body = $null
    if ($script:C4RuntimeProbeEnabled -and $fixup.Kind -in @('CodeAddress','C4Call')) {
        $c4Symbol = [string]$fixup.Target
        $c4Matches = @($script:C4CodeUnit.bodies | Where-Object { [string]$_.symbol -ceq $c4Symbol })
        if ($c4Matches.Count -eq 1) { $c4Body = $c4Matches[0] }
    }
    $isC4Fixup = $fixup.Kind -in @('WritableData','ReadOnlyData','C4Call') -or
        ($fixup.Kind -eq 'CodeAddress' -and $null -ne $c4Body)
    if ($isC4Fixup) {
        if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) {
            throw "C4-only fixup '$($fixup.Kind)' appeared outside the explicit C4 compiler profile."
        }
        if (-not $contextById.ContainsKey([string]$fixup.OwnerFunctionId)) {
            throw "C4 fixup source is not owned by a compiler function: $($fixup.OwnerFunctionId)."
        }
        $owner = $contextById[[string]$fixup.OwnerFunctionId]
        if ([int]$fixup.DispOffset -lt [int]$owner.CodeStartOffset -or
            ([int]$fixup.DispOffset + 4) -gt [int]$owner.CodeEndOffset) {
            throw "C4 fixup displacement is outside owning function $($owner.FunctionId)."
        }
        switch ($fixup.Kind) {
            'WritableData' {
                $symbol = [string]$fixup.Target.Symbol
                $baseOffset = switch -CaseSensitive ($symbol) {
                    '__c4_probe_frame' { 0 }
                    '__c4_probe_init_state' { 27040 }
                    default { throw "Unknown C4 writable-data symbol '$symbol'." }
                }
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or ($baseOffset + $addend) -ge $c4DataBytes.Length) {
                    throw "C4 writable-data addend escapes .data symbol '$symbol'."
                }
                $targetRva = [long]$c4DataRva + [long]$baseOffset + [long]$addend
            }
            'ReadOnlyData' {
                $symbol = [string]$fixup.Target.Symbol
                if (-not $script:C4Registry.RdataFixtureBundle.Symbols.ContainsKey($symbol)) {
                    throw "Unknown C4 read-only fixture symbol '$symbol'."
                }
                $descriptor = $script:C4Registry.RdataFixtureBundle.Symbols[$symbol]
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or $addend -ge [int]$descriptor.SizeBytes) {
                    throw "C4 read-only fixture addend escapes symbol '$symbol'."
                }
                $targetRva = [long]$dataRva + [long]$descriptor.Offset + [long]$addend
            }
            'CodeAddress' {
                if ($null -eq $c4Body) { throw "C4 CodeAddress target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $targetRva = [long]$textRva + [long]$script:C4CodeBaseOffset + [long]$c4Body.startOffset
            }
            'C4Call' {
                if ($null -eq $c4Body) { throw "C4Call target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $sourceOffset = [int]$fixup.SourceOffset
                if ($sourceOffset -lt [int]$owner.CodeStartOffset -or ($sourceOffset + 5) -gt [int]$owner.CodeEndOffset -or
                    $script:Code[$sourceOffset] -ne 0xE8) {
                    throw "C4Call source at .text+$sourceOffset is not an owned CALL rel32."
                }
                $targetOffset = [int]$script:C4CodeBaseOffset + [int]$c4Body.startOffset
                [void]$script:C4CallEdges.Add([pscustomobject][ordered]@{
                    source_offset=$sourceOffset
                    target_offset=$targetOffset
                    source_function_id=[string]$owner.FunctionId
                    target_symbol=[string]$fixup.Target
                    edge_kind='c4_intrinsic_runtime_call'
                })
                $targetRva = [long]$textRva + [long]$targetOffset
            }
        }
    }
    elseif ($fixup.Kind -eq 'Data') {
        $targetRva = [long]$dataRva + [long]$fixup.Target.Offset
    }
    elseif ($fixup.Kind -eq 'Iat') {
        $targetRva = [long]$idataRva + [long]$fixup.TargetOffset
    }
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
                target_function_id = if ($fixup.Kind -eq 'Call') { [string]$fixup.TargetFunctionId } else { [string]$owner.FunctionId }
                target_label = [string]$fixup.Target
                edge_kind = [string]$fixup.EdgeKind
            })
        }
    }
    else { throw "Unknown code fixup kind: $($fixup.Kind)" }

    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4
    $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
if ($script:C4RuntimeProbeEnabled) {
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image is not the frozen 27,044-byte layout.' }
    if (($script:C4CodeBaseOffset % 16) -ne 0 -or $script:C4CodeBaseOffset -le 0) { throw 'C4 runtime code-unit base is not 16-byte aligned.' }
    $manifestGapStart = if ($script:C4AlignmentGapLength -gt 0) { [int]$script:C4AlignmentGapStart } else { -1 }
    $c4SourceCommit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = [string]$env:GITHUB_SHA }
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = '' }
    $script:C4ProbeManifestPath = $outputFullPath + '.tri02c-c4-probe-manifest.json'
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:C4ProbeManifestPath)) | Out-Null
    $c4LinkedManifest = New-SharnouC4LinkedProbeManifest -Registry $script:C4Registry -CodeBaseOffset $script:C4CodeBaseOffset -FinalTextBytes $codeBytes -AlignmentGapStart $manifestGapStart -AlignmentGapLength $script:C4AlignmentGapLength -SourceCommit $c4SourceCommit -C4CallEdges @($script:C4CallEdges.ToArray())
    [IO.File]::WriteAllText($script:C4ProbeManifestPath,$c4LinkedManifest.Json,[Text.UTF8Encoding]::new($false))
}
$imageEntryRva = [UInt32]0x1000
if ($script:OutputKind -eq 'DynamicLibrary') { $imageEntryRva = [UInt32]([long]0x1000 + [long]$script:CodeLabels['__dllmain']) }
# Relocated pointer used by the linker's relocation/verification self-check: ImageBase + the actual image entrypoint.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([long]0x140000000 + [long]$imageEntryRva))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
$c4DataRawSize = if ($script:C4RuntimeProbeEnabled) { Align-Up -Value $c4DataBytes.Length -Alignment 0x200 } else { 0 }
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new($idataLength)
# DLL images have no OS imports in EXPORTED-1. The historical EXE import map is unchanged.
$descriptorBase = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0x700 }
$importDirectorySize = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0xDC } else { 0xC8 }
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
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') },
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x610; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetCurrentProcess','GetProcessId','GetCurrentProcessId','IsProcessorFeaturePresent') }
 )
if ($script:A4BCallBoundaryProbeEnabled -and $script:C5BorrowImportsActive) { throw 'A4-B probe imports and C5.3 borrow imports cannot share the closed compiler import table.' }
if ($script:A4BCallBoundaryProbeEnabled) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'Sharnou.dll'
        Names = @($script:NativeA4BProbeApiNames)
    }
} elseif ($script:C5BorrowImportsActive) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'SharnouNativeMemoryProbe.dll'
        Names = @($script:NativeMemoryBorrowImportEntries | ForEach-Object { [string]$_.Symbol })
    }
}
$apiNameRvas = @{}
$nameCursor = 0x280
foreach ($set in $importSets) {
    if ($set.Dll -eq 'Sharnou.dll') {
        # Lookup tables occupy 0x500-0x6C8 and descriptors occupy 0x700-0x7DC.
        if ($nameCursor -gt 0x7E0) { throw 'A4-B probe import-name base exceeds its reserved non-overlapping region.' }
        $nameCursor = 0x7E0
    } elseif ($set.Dll -eq 'SharnouNativeMemoryProbe.dll') {
        if ($nameCursor -gt 0x800) { throw 'C5.3 probe import-name base overlaps the closed lookup/descriptor regions.' }
        $nameCursor = 0x800
    }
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
$probeDllNameOffset = [int]0
$c5BorrowDllNameOffset = [int]0
if ($script:A4BCallBoundaryProbeEnabled -and $script:OutputKind -eq 'Executable') {
    $probeDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $probeDllNameOffset -Value 'Sharnou.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('Sharnou.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'A4-B probe import names exceed the expanded test-only .idata payload.' }
} elseif ($script:C5BorrowImportsActive -and $script:OutputKind -eq 'Executable') {
    $c5BorrowDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $c5BorrowDllNameOffset -Value 'SharnouNativeMemoryProbe.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('SharnouNativeMemoryProbe.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'C5.3 closed probe import names exceed .idata storage.' }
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
        'Sharnou.dll' {
            if (-not $script:A4BCallBoundaryProbeEnabled -or $probeDllNameOffset -le 0) { throw 'A4-B probe DLL import is not enabled.' }
            $nameOffset = $probeDllNameOffset
        }
        'SharnouNativeMemoryProbe.dll' {
            if (-not $script:C5BorrowImportsActive -or $c5BorrowDllNameOffset -le 0) { throw 'C5.3 native-memory probe DLL import is not enabled.' }
            if ($set.Names.Count -ne 7 -or (@($set.Names | Sort-Object -CaseSensitive) -join '|') -cne (@($script:NativeMemoryBorrowImportOrder | Sort-Object -CaseSensitive) -join '|')) { throw 'C5.3 probe import list differs from the closed seven-symbol registry.' }
            $nameOffset = $c5BorrowDllNameOffset
        }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetCurrentProcess' = [UInt32]0x178; 'GetProcessId' = [UInt32]0x180; 'GetCurrentProcessId' = [UInt32]0x188; 'IsProcessorFeaturePresent' = [UInt32]0x190
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
$headersSize = 0x400
$textRawPointer = $headersSize
$dataRawPointer = $textRawPointer + $textRawSize
$c4DataRawPointer = if ($script:C4RuntimeProbeEnabled) { $dataRawPointer + $dataRawSize } else { 0 }
$idataRawPointer = if ($script:C4RuntimeProbeEnabled) { $c4DataRawPointer + $c4DataRawSize } else { $dataRawPointer + $dataRawSize }
$relocRawPointer = $idataRawPointer + $idata.Length
$relocRawSize = Align-Up -Value $reloc.Length -Alignment 0x200
$edataRawSize = if ($script:OutputKind -eq 'DynamicLibrary') { Align-Up -Value $edataBytes.Length -Alignment 0x200 } else { 0 }
$edataRawPointer = $relocRawPointer + $relocRawSize
$totalSize = $edataRawPointer + $edataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes
Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes
if ($script:C4RuntimeProbeEnabled) { Set-Bytes -Buffer $image -Offset $c4DataRawPointer -Bytes $c4DataBytes }
Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata
Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
if ($script:OutputKind -eq 'DynamicLibrary') { Set-Bytes -Buffer $image -Offset $edataRawPointer -Bytes $edataBytes }

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
$sectionCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
$fileCharacteristics = if ($script:OutputKind -eq 'DynamicLibrary') { 0x2022 } else { 0x0022 }
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value ([UInt16]$sectionCount); Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value ([UInt16]$fileCharacteristics)
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
$initializedDataRaw = $dataRawSize + $c4DataRawSize + $idata.Length + $relocRawSize + $edataRawSize
$entryPointRva = $imageEntryRva
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value $initializedDataRaw; Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $entryPointRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
# PE32+ stack reserve/commit: reserve 4 MiB while committing only the initial 4 KiB.
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x400000) # SizeOfStackReserve
Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000)   # SizeOfStackCommit
Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000) # SizeOfHeapReserve
Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)   # SizeOfHeapCommit
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
if ($script:OutputKind -eq 'Executable') {
    Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
    Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70))
    Set-U32 -Buffer $image -Offset ($opt + 212) -Value $(if ($script:A4BCallBoundaryProbeEnabled) { 0x1C8 } elseif ($script:C5BorrowImportsActive) { 0x168 } else { 0x130 })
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
$sectionImport = if ($script:C4RuntimeProbeEnabled) { 0x200 } else { 0x1D8 }
if ($script:C4RuntimeProbeEnabled) {
    $sectionWritableData = 0x1D8
    Set-Ascii -Buffer $image -Offset $sectionWritableData -Value '.data'
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 8) -Value $c4DataBytes.Length
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 12) -Value $c4DataRva
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 16) -Value $c4DataRawSize
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 20) -Value $c4DataRawPointer
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 36) -Value 0xC0000040
}
$idataFlags = if ($script:OutputKind -eq 'DynamicLibrary') { [UInt32]0x40000040 } else { [UInt32]3221225536 }
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value $idataFlags
$sectionReloc = if ($script:C4RuntimeProbeEnabled) { 0x228 } else { 0x200 }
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
    if ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -RequireC5ProbeDll }
    elseif ($script:OutputKind -eq 'DynamicLibrary') { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary }
    elseif ($script:C4RuntimeProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -C4ProbeManifestPath $script:C4ProbeManifestPath }
    elseif ($script:A4BCallBoundaryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowA4BProbeImports }
    elseif ($script:C5BorrowImportsActive) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowC5BorrowImports }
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
        slot_count = [int]$context.SlotCount
        temp_slots = [int]$context.TempSlots
        temp_high_water_slots = [int]$context.TempHighWaterSlots
        scratch_position = [int]$context.ScratchPosition
        scratch_demand_bytes = [int]$context.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$context.ScratchAlignedDemandBytes
        scratch_plan = $context.ScratchPlan
        required_local_bytes = [int]$context.RequiredLocalBytes
        sub_allocation_bytes = [int]$context.SubAllocationBytes
        native_buffer_frame_layout = $context.NativeBufferFrameLayout
        native_buffer_local_objects = @($context.NativeBufferLocalObjects.ToArray())
        native_struct_frame_layout = $context.NativeStructFrameLayout
        native_struct_local_objects = @($context.NativeStructLocalObjects.ToArray())
        native_struct_init_events = @($context.NativeStructInitEvents.ToArray())
        native_struct_store_events = @($context.NativeStructStoreEvents.ToArray())
        native_struct_address_events = @($context.NativeStructAddressEvents.ToArray())
        native_buffer_guard_profile = if ($context.NativeBufferLocalObjects.Count -gt 0) { $script:NativeBufferGuardProfile } else { $null }
        native_buffer_guard_events = @($context.NativeBufferGuardEvents.ToArray())
        native_buffer_guard_failure_labels = if ($context.NativeBufferLocalObjects.Count -gt 0) {
            @(
                [pscustomobject]@{ side='leading'; label=[string]$context.NativeBufferGuardLeadingFailureLabel; code_offset=[int]$context.NativeBufferGuardLeadingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code },
                [pscustomobject]@{ side='trailing'; label=[string]$context.NativeBufferGuardTrailingFailureLabel; code_offset=[int]$context.NativeBufferGuardTrailingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code }
            )
        } else { @() }
        native_buffer_guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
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
$ledgerJson = $ledger | ConvertTo-Json -Depth 32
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
    if ($script:C4RuntimeProbeEnabled) {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath -C4ProbeManifestPath $script:C4ProbeManifestPath
    } else {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath
    }
    if (-not (Test-Path -LiteralPath $unwindBinaryPath -PathType Leaf) -or -not (Test-Path -LiteralPath $unwindManifestPath -PathType Leaf)) {
        throw 'UNWIND_INFO encoder did not produce both required sidecars.'
    }

    # NC.3B.3C assigns final image RVAs and integrates the validated records into
    # .pdata/.xdata only after NC.3B.3B has emitted relocation-independent sidecars.
    $peExceptionIntegratorPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3CPeExceptionIntegrate.ps1'))
    $unwindLinkMapPath = $outputFullPath + '.unwind-linkmap.json'
    if (-not (Test-Path -LiteralPath $peExceptionIntegratorPath -PathType Leaf)) { throw "NC.3B.3C PE exception integrator is missing: $peExceptionIntegratorPath" }
    if ($script:C4RuntimeProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
    } elseif ($script:OutputKind -eq 'Executable' -and $script:A4BCallBoundaryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowA4BProbeImports
    } elseif ($script:OutputKind -eq 'Executable' -and $script:C5BorrowImportsActive) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowC5BorrowImports
    } elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -RequireC5ProbeDll
    } else {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit
    }
    if (-not (Test-Path -LiteralPath $unwindLinkMapPath -PathType Leaf)) { throw 'NC.3B.3C integration did not produce its required function link map.' }
} catch {
    foreach ($failedOutput in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath)) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("Linked image rejected because NC.3B.3B metadata encoding failed: {0}" -f $_.Exception.Message)
}
$nativeBufferGuardSidecarPath = $outputFullPath + '.native-buffer-guards.json'
$nativeBufferGuardFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id=[string]$_.FunctionId
        root_scope_id=[int]$_.RootScopeId
        local_objects=@($_.NativeBufferLocalObjects.ToArray())
        events=@($_.NativeBufferGuardEvents.ToArray())
        failure_labels=@(
            [pscustomobject]@{side='leading';label=[string]$_.NativeBufferGuardLeadingFailureLabel;code_offset=[int]$_.NativeBufferGuardLeadingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code},
            [pscustomobject]@{side='trailing';label=[string]$_.NativeBufferGuardTrailingFailureLabel;code_offset=[int]$_.NativeBufferGuardTrailingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code}
        )
    }
})
$nativeBufferGuardRepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferGuardSourcePaths=@(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferGuardSourceHashes=@($nativeBufferGuardSourcePaths|ForEach-Object{
    [pscustomobject][ordered]@{
        path=[IO.Path]::GetRelativePath($nativeBufferGuardRepoRoot,[string]$_).Replace('\','/')
        sha256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferGuardSidecar=[pscustomobject][ordered]@{
    schema='sharnou.compiler.native-buffer-guard-lifecycle.v1'
    contract_version=1
    source_commit=$sourceCommit.ToLowerInvariant()
    output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256=$textDigest
    test_hook_enabled=[bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    profile=$script:NativeBufferGuardProfile
    source_hashes=$nativeBufferGuardSourceHashes
    functions=$nativeBufferGuardFunctions
}
[IO.File]::WriteAllText($nativeBufferGuardSidecarPath,($nativeBufferGuardSidecar|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$nativeBufferGuardSidecarSha=(Get-FileHash -LiteralPath $nativeBufferGuardSidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
$nativeBufferSidecarPath = $outputFullPath + '.native-buffers.json'
$nativeBufferFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id = [string]$_.FunctionId
        slot_count = [int]$_.SlotCount
        temp_slots = [int]$_.TempSlots
        temp_high_water_slots = [int]$_.TempHighWaterSlots
        scratch_position = [int]$_.ScratchPosition
        scratch_demand_bytes = [int]$_.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$_.ScratchAlignedDemandBytes
        scratch_plan = $_.ScratchPlan
        required_local_bytes = [int]$_.RequiredLocalBytes
        sub_allocation_bytes = [int]$_.SubAllocationBytes
        total_stack_delta_bytes = [int]$_.TotalStackDeltaBytes
        frame_layout = $_.NativeBufferFrameLayout
        local_objects = @($_.NativeBufferLocalObjects.ToArray())
    }
})
$nativeBufferRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferSourcePaths = @(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeTypeIdentity.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferLayout.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferObjectModel.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferLocalObject.v1.schema.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferSourceHashes = @($nativeBufferSourcePaths | ForEach-Object {
    [pscustomobject][ordered]@{
        path = [IO.Path]::GetRelativePath($nativeBufferRepoRoot,[string]$_).Replace('\','/')
        sha256 = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferSidecar = [pscustomobject][ordered]@{
    schema = 'sharnou.compiler.native-buffer-frame-integration.v1'
    contract_version = 1
    source_commit = $sourceCommit.ToLowerInvariant()
    image_kind = [string]$script:OutputKind
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256 = $textDigest
    ownership_ledger_sha256 = (Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_binary_sha256 = (Get-FileHash -LiteralPath $unwindBinaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256 = (Get-FileHash -LiteralPath $unwindManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_linkmap_sha256 = (Get-FileHash -LiteralPath $unwindLinkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()
    guard_lifecycle_sidecar_sha256 = $nativeBufferGuardSidecarSha
    guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    policy = [pscustomobject][ordered]@{
        element_types=@('U8','I32'); maximum_buffer_bytes=4096; guard_bytes=16
        frame_limit_bytes=0x100000; descriptor_size_bytes=16; descriptor_pass_by_value=$false
    }
    source_hashes = $nativeBufferSourceHashes
    functions = $nativeBufferFunctions
}
[IO.File]::WriteAllText($nativeBufferSidecarPath,($nativeBufferSidecar | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$c5BorrowCallsiteSidecarPath=$outputFullPath+'.c5-borrow-calls.json'
if($script:C5BorrowImportsActive){
    $contextByFunctionId=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach($context in $script:FunctionContexts){$contextByFunctionId.Add([string]$context.FunctionId,$context)}
    $c5Calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:C5BorrowCallsiteRecords){
        $ownerId=[string]$record.functionId
        if(-not $contextByFunctionId.ContainsKey($ownerId)){throw "C5.3 callsite has no compiler-owned function context: $ownerId"}
        $owner=$contextByFunctionId[$ownerId]
        foreach($offsetPair in @(
            [pscustomobject]@{Name='functionCodeStartOffset';Value=[int]$owner.CodeStartOffset},
            [pscustomobject]@{Name='functionCodeEndOffset';Value=[int]$owner.CodeEndOffset},
            [pscustomobject]@{Name='failureLabelOffset';Value=[int]$owner.FailureLabelOffset}
        )){
            $record | Add-Member -NotePropertyName $offsetPair.Name -NotePropertyValue $offsetPair.Value -Force
        }
        $record | Add-Member -NotePropertyName iatRva -NotePropertyValue ([UInt32]([long]$idataRva+[long]$record.iatOffset)) -Force
        if([int]$record.callInstructionOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.codeEndOffset -gt [int]$owner.CodeEndOffset -or
           [int]$record.failureLabelOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.failureLabelOffset -ge [int]$owner.CodeEndOffset){
            throw "C5.3 emitted callsite or failure edge escapes its owning function: $ownerId"
        }
        $c5Calls.Add($record)
    }
    if($c5Calls.Count -ne $script:NativeMemoryBorrowCalls.Count -or $c5Calls.Count -lt 1){
        throw 'C5.3 emitted callsite count differs from the semantically bound AST call count.'
    }
    $c5ImportRows=@($script:NativeMemoryBorrowImportEntries | ForEach-Object {
        [pscustomobject][ordered]@{
            module=[string]$_.Module
            symbol=[string]$_.Symbol
            alias=[string]$_.Alias
            ordinal=[int]$_.Ordinal
            iat_offset=[int]$_.ImportOffset
            iat_rva=[UInt32]([long]$idataRva+[long]$_.ImportOffset)
            canonical_import_rva=[UInt32]$_.ImportRva
        }
    })
    $c5CallsiteSidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-call-lowering.v1'
        contract_version=1
        source_commit=$sourceCommit.ToLowerInvariant()
        output_kind='Executable'
        machine='AMD64'
        optional_header_magic='PE32+'
        calling_convention='MICROSOFT_X64_UNIFIED'
        borrow_manifest_sha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        text_rva=[UInt32]0x1000
        text_size_bytes=[int]$codeBytes.Length
        text_sha256=$textDigest
        import_directory_rva=[UInt32]([long]$idataRva+[long]$descriptorBase)
        import_directory_size=[int]$importDirectorySize
        iat_directory_rva=[UInt32]([long]$idataRva+[long]0x70)
        iat_directory_size=0x168
        probe_module='SharnouNativeMemoryProbe.dll'
        allowed_probe_symbol_count=7
        import_count=36
        imports=$c5ImportRows
        callsite_count=$c5Calls.Count
        calls=@($c5Calls.ToArray())
        executable_import_activation=$true
        native_probe_runtime_executed=$false
        probe_dll_pe_emitted=$false
        machine_code_lowering=$true
    }
    [IO.File]::WriteAllText($c5BorrowCallsiteSidecarPath,($c5CallsiteSidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $c5BorrowCallsiteSidecarPath) {
    Remove-Item -LiteralPath $c5BorrowCallsiteSidecarPath -Force
}

$tri02cComCallsiteSidecarPath=$outputFullPath+'.tri02c-com-callsites.json'
if($script:Tri02cComVtableLoweringEnabled){
    if($script:Tri02cComCallsiteRecords.Count -ne $script:ComMethodCallRecords.Count -or $script:Tri02cComCallsiteRecords.Count -lt 1){
        throw 'C.2 emitted callsite count does not equal parsed manifest-bound COM call count.'
    }
    $contexts=[Collections.Generic.List[object]]::new()
    $contexts.Add($script:MainContext)
    foreach($fn in $script:Functions.Values){$contexts.Add($fn.Context)}
    $contextById=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($ctx in $contexts){if($null -ne $ctx -and -not $contextById.ContainsKey([string]$ctx.FunctionId)){$contextById.Add([string]$ctx.FunctionId,$ctx)}}
    $calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:Tri02cComCallsiteRecords){
        $fid=[string]$record.function_id
        if(-not $contextById.ContainsKey($fid)){throw "C.2 sidecar cannot resolve owning function '$fid'."}
        $owner=$contextById[$fid]
        $start=[int]$record.sequence_start_offset;$end=[int]$record.sequence_end_offset
        $callStart=[int]$record.call_instruction_offset;$callEnd=[int]$record.call_instruction_end_offset
        $vtableStart=[int]$record.vtable_load_offset
        if($start -lt [int]$owner.CodeStartOffset -or $end -gt [int]$owner.CodeEndOffset -or
           $end -le $start -or $callStart -lt $start -or $callEnd -le $callStart -or
           $callEnd -gt $end -or $vtableStart -lt $start -or $vtableStart -ge $callStart -or $end -gt $codeBytes.Length){
            throw "C.2 sidecar call range violates code/function containment for '$fid'."
        }
        $sequence=[byte[]]::new($end-$start);[Buffer]::BlockCopy($codeBytes,$start,$sequence,0,$sequence.Length)
        $call=[byte[]]::new($callEnd-$callStart);[Buffer]::BlockCopy($codeBytes,$callStart,$call,0,$call.Length)
        $dispatch=[byte[]]::new($callEnd-$vtableStart);[Buffer]::BlockCopy($codeBytes,$vtableStart,$dispatch,0,$dispatch.Length)
        $record|Add-Member -NotePropertyName function_code_start_offset -NotePropertyValue ([int]$owner.CodeStartOffset) -Force
        $record|Add-Member -NotePropertyName function_code_end_offset -NotePropertyValue ([int]$owner.CodeEndOffset) -Force
        $record|Add-Member -NotePropertyName call_instruction_rva -NotePropertyValue ([UInt32](0x1000+$callStart)) -Force
        $record|Add-Member -NotePropertyName vtable_load_rva -NotePropertyValue ([UInt32](0x1000+$vtableStart)) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_hex -NotePropertyValue (([BitConverter]::ToString($call)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $call) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_hex -NotePropertyValue (([BitConverter]::ToString($dispatch)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $dispatch) -Force
        $record|Add-Member -NotePropertyName sequence_bytes_hex -NotePropertyValue (([BitConverter]::ToString($sequence)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName sequence_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $sequence) -Force
        foreach($copy in @($record.out_cell_copybacks)){
            $copyStart=[int]$copy.copyback_start_offset;$copyEnd=[int]$copy.copyback_end_offset
            if($copyStart -lt $start -or $copyEnd -le $copyStart -or $copyEnd -gt $end){throw 'C.2 output-cell copyback escapes its callsite sequence.'}
            $copyBytes=[byte[]]::new($copyEnd-$copyStart);[Buffer]::BlockCopy($codeBytes,$copyStart,$copyBytes,0,$copyBytes.Length)
            $copy|Add-Member -NotePropertyName instruction_bytes_hex -NotePropertyValue (([BitConverter]::ToString($copyBytes)).Replace('-','').ToLowerInvariant()) -Force
            $copy|Add-Member -NotePropertyName instruction_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $copyBytes) -Force
        }
        $calls.Add($record)
    }
    $iids=[Collections.Generic.List[object]]::new()
    foreach($item in $script:DataItems){
        if($item.PSObject.Properties['Kind'] -and [string]$item.Kind -ceq 'RegisteredIID'){
            $iids.Add([pscustomobject][ordered]@{
                key=[string]$item.Value;data_offset=[int]$item.Offset;data_rva=[UInt32]([UInt64]$dataRva+[UInt64]$item.Offset)
                alignment_bytes=16;bytes_hex=([BitConverter]::ToString([byte[]]$item.Bytes)).Replace('-','').ToLowerInvariant()
                sha256=(Get-Tri02cComBytesSha256 -Bytes ([byte[]]$item.Bytes))
            })
        }
    }
    $sidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-com-vtable-callsites.v1'
        contract_version=1;qualification='C2_BOUNDED_WIN64_COM_VTABLE_LOWERING'
        source_commit=$sourceCommit.ToLowerInvariant()
        source_sha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        com_manifest_sha256=[string]$script:Win64ComContractValidation.manifest_sha256
        com_schema_sha256=(Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        abi_module_sha256=(Get-FileHash -LiteralPath $script:Win64AbiModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_kind='Executable';machine='AMD64';optional_header_magic='PE32+'
        text_rva=[UInt32]0x1000;text_size_bytes=[int]$codeBytes.Length;text_sha256=$textDigest
        data_rva=[UInt32]$dataRva;data_size_bytes=[int]$dataBytes.Length
        method_contract_count=[int]$script:ComMethodMap.Count
        parsed_call_count=[int]$script:ComMethodCallRecords.Count;emitted_call_count=$calls.Count
        ownership_analysis=$script:Tri02cComOwnershipAnalysis;registered_iids=$iids.ToArray()
        machine_code_lowering=$true;generated_pe_image=$true;native_runtime_executed=$false
        calls=$calls.ToArray()
    }
    [IO.File]::WriteAllText($tri02cComCallsiteSidecarPath,($sidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $tri02cComCallsiteSidecarPath) {
    Remove-Item -LiteralPath $tri02cComCallsiteSidecarPath -Force
}

$nativeTypeAuditPath = $outputFullPath + '.native-types.json'
$nativeTypeIdentitySummary = @($script:NativeTypeRegistry.Identities.Values | Sort-Object CanonicalType | ForEach-Object {
    [pscustomobject][ordered]@{
        canonical_type = [string]$_.CanonicalType
        kind = [string]$_.Kind
        abi_class = [string]$_.AbiClass
        width_bits = [int]$_.WidthBits
        signed = [bool]$_.Signed
        is_os_handle = [bool]$_.IsOsHandle
        pass_by_value = [bool]$_.PassByValue
        local_only = [bool]$_.LocalOnly
        permitted_access_modes = @($_.PermittedAccessModes)
        memory_descriptors = @($_.MemoryDescriptorVariants | ForEach-Object {
            [pscustomobject][ordered]@{
                name = [string]$_.Name
                access = [string]$_.Access
                capacity_bytes = if ($_.PSObject.Properties['CapacityBytes']) { $_.CapacityBytes } else { $null }
                element_count = if ($_.PSObject.Properties['ElementCount']) { $_.ElementCount } else { $null }
                nullable = $_.Nullable
                provenance = [string]$_.Provenance
                owner = [string]$_.Owner
                lifetime = [string]$_.Lifetime
                borrow = [string]$_.Borrow
            }
        })
    }
})
$nativeSignatureSummary = @($script:NativeTypeRegistry.Signatures.Values | Sort-Object Module,Symbol | ForEach-Object {
    [pscustomobject][ordered]@{
        module = [string]$_.Module
        symbol = [string]$_.Symbol
        alias = [string]$_.Alias
        execution_status = [string]$_.ExecutionStatus
        calling_convention = [string]$_.CallingConvention
        parameters = @($_.Parameters | ForEach-Object {
            [pscustomobject][ordered]@{
                ordinal = [int]$_.Ordinal
                type = [string]$_.Type
                canonical_type = [string]$_.CanonicalType
                abi_class = [string]$_.AbiClass
                width_bits = [int]$_.WidthBits
                signed = [bool]$_.Signed
            }
        })
    }
})
$nativeTypeAudit = [ordered]@{
    schema = 'sharnou.compiler.native-type-audit/1'
    source_commit = $sourceCommit.ToLowerInvariant()
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    memory_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    native_signature_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemorySignatures.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    identities = $nativeTypeIdentitySummary
    signatures = $nativeSignatureSummary
    ast_type_uses = @($script:NativeTypeUsageRecords.ToArray())
}
[IO.File]::WriteAllText($nativeTypeAuditPath,($nativeTypeAudit | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
$outputLabel = if ($script:OutputKind -eq "DynamicLibrary") { "DLL" } else { "executable" }
Write-Host "Created native x64 PE32+ ${outputLabel}: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
if ($script:OutputKind -eq 'DynamicLibrary') { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .edata, .pdata, .xdata; explicit exports; no OS imports.' }
else { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll' }
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
) {
                if(-not $script:Tri02cComVtableLoweringEnabled){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'RegisteredIID local storage is available only in explicit C.2 lowering mode.'}
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
            }
            elseif (Test-SharnouNativeStructSourceType -TypeName ([string]$Statement.Type)) {
                if($Statement.Expression.Kind -cne 'NativeStructCreate'){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct local binding must use its compiler-owned constructor.'}
                # Payload is compiler-owned frame storage and was zeroed on function entry.
            }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
                Emit-NativeBufferPayloadZeroInitialize -Object $bufferObject
                Emit-NativeBufferGuardInitialize -Object $bufferObject
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'String') { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Statement.Type)) { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Print' {
            if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression }
            else { Emit-PrintString -Node $Statement.Expression }
            Emit-NativeBufferCallCheckpoint -CheckpointKind 'statement:print'
            return
        }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }; Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ScopeId); return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ElseScopeId)
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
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
            Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.BodyScopeId)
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
            'C4Intrinsic' { if ([string]$Node.C4IntrinsicId -ceq 'C4I001') { $null = $Registers.Add('RDI') } }
            'StringEqual' { $null = $Registers.Add('RSI'); $null = $Registers.Add('RDI') }
            'MemoryFill' { $null = $Registers.Add('RDI') }
            'AbiTestRbxClobber' { $null = $Registers.Add('RBX') }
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

function Get-A4C4ContractPath {
 param([string]$Requested,[string]$RelativePath,[string]$Label)
 if(-not [string]::IsNullOrWhiteSpace($Requested)){$p=[IO.Path]::GetFullPath($Requested)}else{$p=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot $RelativePath))}
 if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required $Label is missing: $p"};return $p
}
function Assert-A4C4SortedSet {
 param([string[]]$Actual,[string[]]$Expected,[string]$Context)
 $a=@($Actual|Sort-Object -Unique -CaseSensitive);$e=@($Expected|Sort-Object -Unique -CaseSensitive)
 if(($a -join [char]31) -cne ($e -join [char]31)){$missing=@($e|Where-Object{$_ -notin $a});$extra=@($a|Where-Object{$_ -notin $e});throw "$Context identity mismatch. Missing=[$($missing -join ',')] Extra=[$($extra -join ',')]."}
}
function Initialize-A4C4ScratchPlanningContracts {
 $sp=Get-A4C4ContractPath $NativeScratchContractPath '..\Manifests\NativeScratchContract.v1.json' 'accepted R1.1 scratch contract'
 $tp=Get-A4C4ContractPath $NativeTempContractPath '..\Manifests\NativeTempContract.v1.json' 'R1.2 temporary contract'
 try{$sc=Get-Content -LiteralPath $sp -Raw -Encoding UTF8|ConvertFrom-Json;$tc=Get-Content -LiteralPath $tp -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw "Scratch-planning contract JSON invalid: $($_.Exception.Message)"}
 if([string]$sc.schema -cne 'sharnou.compiler.native-scratch-contract.v1'-or [int]$sc.contract_version -ne 1){throw 'Unsupported accepted NativeScratchContract schema/version.'}
 if([string]$sc.audit.source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$sc.audit.source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeScratchContract does not identify the accepted R1.1 source baseline.'}
 if([int]$sc.audit.frame_limit_bytes -ne 0x100000-or [int]$sc.audit.scratch_base_alignment_bytes -ne 16){throw 'Accepted scratch contract frame/alignment policy changed.'}
 if([int]$sc.maximum_intrinsic_scratch_bytes -ne 4100-or [int]$sc.maximum_aligned_intrinsic_reservation_bytes -ne 4112){throw 'Accepted scratch contract global maximum changed.'}
 if([string]$tc.schema -cne 'sharnou.compiler.native-temp-contract.v1'-or [int]$tc.contract_version -ne 1){throw 'Unsupported NativeTempContract schema/version.'}
 if([string]$tc.source_audit.base_source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$tc.source_audit.base_source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeTempContract is not pinned to the accepted pre-planner emitter source.'}
 $sm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$si=[Collections.Generic.List[string]]::new()
 foreach($e in @($sc.emitter_cases)+@($sc.special_dispatch)){
  $id=[string]$e.builtin;if([string]::IsNullOrWhiteSpace($id)-or $sm.ContainsKey($id)){throw "Duplicate/empty scratch builtin '$id'."}
  $raw=[long]$e.scratch_byte_extent;$al=[long]$e.aligned_extent_bytes;$exp=[long]0;if($raw -gt 0){$exp=[long](Align-Up -Value ([int]$raw) -Alignment 16)}
  if($raw -lt 0-or $al -lt 0-or $al -ne $exp){throw "Invalid scratch extent for '$id'."}
  $maxEnd=[long]0;$regions=@($e.regions)
  foreach($r in $regions){$st=[long]$r.start_offset_bytes;$en=[long]$r.end_offset_exclusive_bytes;if($st -lt 0-or $en -le $st-or $en -gt $raw){throw "Invalid scratch interval for '$id'."};if($en -gt $maxEnd){$maxEnd=$en}}
  if(($raw -eq 0-and $regions.Count -ne 0)-or ($raw -gt 0-and $maxEnd -ne $raw)){throw "Scratch regions do not match declared extent for '$id'."}
  $sm.Add($id,$e);$si.Add($id)
 }
 Assert-A4C4SortedSet $si.ToArray() @($sc.builtin_registry_identities|ForEach-Object{[string]$_}) 'R1.1 builtin registry'
 $tm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$ti=[Collections.Generic.List[string]]::new()
 foreach($e in @($tc.entries)){
  $id=[string]$e.builtin;$mode=[string]$e.evaluation_mode;$fixed=[long]$e.fixed_high_water_slots
  if([string]::IsNullOrWhiteSpace($id)-or $tm.ContainsKey($id)){throw "Duplicate/empty temp builtin '$id'."}
  if($mode -cnotin @('direct','direct_no_eval','staged','native_import','compile_time')){throw "Unknown temp evaluation mode '$mode' for '$id'."}
  if($fixed -lt 0-or $fixed -gt 1024){throw "Invalid temp high-water for '$id'."}
  if(($mode -ceq 'native_import') -ne ($id -ceq 'NativeImport')){throw "NativeImport temp contract rule invalid for '$id'."}
  if(($mode -ceq 'compile_time') -ne ($id -ceq 'NativeBufferCreate')){throw "NativeBufferCreate temp contract rule invalid for '$id'."}
  if([bool]$e.a4b_probe_extra_slot-and $mode -cne 'native_import'){throw "Only NativeImport may request A4-B extra temp ('$id')."}
  $tm.Add($id,$e);$ti.Add($id)
 }
 Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() 'R1.2 temporary contract versus accepted R1.1 builtin set'
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin '$id' has no scratch/temp contract."}}
 $script:A4C4ScratchContractByBuiltin=$sm;$script:A4C4TempContractByBuiltin=$tm
 $script:A4C4ScratchContractSha256=(Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash.ToLowerInvariant()
 $script:A4C4TempContractSha256=(Get-FileHash -LiteralPath $tp -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Add-A4C4ScratchCallSite {
 param([Collections.Generic.List[object]]$Rows,[object]$Node,[string]$Path,[string]$Kind,[string]$Builtin,[string]$Target,[int]$TempNeed,[long]$Raw,[long]$Aligned,[object]$Entry,[string]$SizingMode='none',[object]$LengthConstant=$null)
 $regions=[Collections.Generic.List[object]]::new()
 if($null -ne $Entry){foreach($r in @($Entry.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}}
 $Rows.Add([pscustomobject][ordered]@{ast_path=$Path;call_kind=$Kind;source_file=[string]$Node.File;line=[int]$Node.Line;column=[int]$Node.Column;source_name=[string]$Node.Name;builtin_identity=$Builtin;function_target=$Target;temp_slots_required_from_base=$TempNeed;scratch_byte_extent=[int]$Raw;scratch_aligned_extent_bytes=[int]$Aligned;scratch_sizing_mode=$SizingMode;scratch_length_constant=$LengthConstant;frame_is_separate_for_language_function=[bool]($Kind -ceq 'language_function');regions=@($regions.ToArray())})
}
function Measure-A4C4AstExpressionTempSlots {
 param([object]$Node,[int]$BaseDepth,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 if($null -eq $Node){throw "Null AST expression at $Path."}
 switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @('Integer','Float','String','Variable','AddressOf','NullPointer','NativeStructCreate','ComOutExpression','RegisteredIIDExpression')}{return 0}
  'Unary'{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+'.operand') $CallSites)}
  {$_ -in @('Binary','Comparison')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+'.left') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+'.right') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  'ComMethodCall'{
   $high=1
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites
    $high=[Math]::Max([int]$high,[int]($i+2))
    $high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   return [int]$high
  }
  'Call'{
   $builtin=[string]$Node.Builtin;$kind='language_function';$target='';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin '$builtin' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq 'NativeImport'){'native_import'}elseif($builtin -ceq 'NativeBufferCreate'){'compile_time_intrinsic'}else{'builtin_intrinsic'}
    $mode=[string]$rule.evaluation_mode
    if($mode -ceq 'compile_time'){
     if($builtin -cne 'NativeBufferCreate'-or $argc -ne 1){throw "Invalid compile-time intrinsic AST '$builtin' at $Path."}
     $c=Get-ConstantValue -Node $Node.Arguments[0];if(-not $c.Known-or $c.Type -cne 'Integer'){throw "NativeBufferCreate capacity is not a compile-time integer at $Path."}
    }elseif($mode -ceq 'direct_no_eval'){
     if($builtin -notin @('NativeBufferGuardCorruptLeading','NativeBufferGuardCorruptTrailing')-or $argc -ne 1-or $Node.Arguments[0].Kind -cne 'Variable'){throw "Invalid direct guard intrinsic AST '$builtin' at $Path."}
    }elseif($mode -ceq 'direct'){
     for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] $BaseDepth $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]$n)}
    }elseif($mode -in @('staged','native_import')){
     for($i=0;$i -lt $argc;$i++){
      $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites
      $high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))
     }
     if($mode -ceq 'native_import'){
      if($null -eq $Node.Signature-or @($Node.Signature.Parameters).Count -ne $argc){throw "NativeImport '$($Node.Name)' has no matching typed signature at $Path."}
      if($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall'){
       $c5Plan=Get-SharnouNativeMemoryBorrowCallPlan -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$Node.NativeMemoryBorrowModule) -Symbol ([string]$Node.NativeMemoryBorrowSymbol)
       if([int]$c5Plan.LogicalParameterCount -ne $argc -or [int]$c5Plan.AbiArgumentCount -lt $argc -or [int]$c5Plan.AbiArgumentCount -gt 6){throw "C5 native borrow call '$($Node.Name)' has an invalid expanded Win64 argument count at $Path."}
       $high=[Math]::Max([int]$high,[int]$c5Plan.AbiArgumentCount)
      }
      if([bool]$rule.a4b_probe_extra_slot-and $script:A4BCallBoundaryProbeEnabled-and $script:OutputKind -eq 'Executable'){$high=[Math]::Max([int]$high,[int]($argc+1))}
     }
    }else{throw "Unsupported temp evaluation mode '$mode' for '$builtin'."}
    $high=[Math]::Max([int]$high,[int]$rule.fixed_high_water_slots)
   }else{
    if(-not $script:Functions.ContainsKey([string]$Node.Name)){throw "Call '$($Node.Name)' is not a known language function at $Path."}
    $callee=$script:Functions[[string]$Node.Name];if(@($callee.Parameters).Count -ne $argc){throw "Language call '$($Node.Name)' argument count mismatch at $Path."}
    $target=[string]$callee.Context.FunctionId;if([string]::IsNullOrEmpty($target)){$target='function:'+ [string]$callee.Index+':'+[string]$callee.Name}
    for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))}
   }
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeBufferRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeStructRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   $raw=if($null -eq $entry){[long]0}else{[long]$entry.scratch_byte_extent}
   $al=if($null -eq $entry){[long]0}else{[long]$entry.aligned_extent_bytes}
   $entryForCallSite=$entry
   $sizingMode=if($null -eq $entry){'none'}else{'contract'}
   $lengthConstant=$null
   if($builtin -ceq 'MemoryFill'){
    if($argc -ne 2){throw "MemoryFill AST at $Path must have exactly two arguments."}
    if([long]$entry.scratch_byte_extent -ne 4096 -or [long]$entry.aligned_extent_bytes -ne 4096){throw 'MemoryFill scratch contract maximum must remain 4096 bytes.'}
    $lengthValue=Get-ConstantValue -Node $Node.Arguments[0]
    if($lengthValue.Known -and $lengthValue.Type -ceq 'Integer'){
     $requestedLength=[long]$lengthValue.Value
     if($requestedLength -ge 0 -and $requestedLength -le 4096){
      $lengthConstant=[int]$requestedLength
      $raw=$requestedLength
      $al=if($raw -eq 0){[long]0}else{[long](Align-Up -Value ([int]$raw) -Alignment 0x10)}
      $sizingMode='constant_length'
      $regions=[Collections.Generic.List[object]]::new()
      if($raw -gt 0){
       foreach($region in @($entry.regions)){
        $regionStart=[long]$region.start_offset_bytes
        $regionEnd=[Math]::Min([long]$region.end_offset_exclusive_bytes,$raw)
        if($regionStart -lt $regionEnd){
         $regions.Add([pscustomobject][ordered]@{name=[string]$region.name;start_offset_bytes=[int]$regionStart;end_offset_exclusive_bytes=[int]$regionEnd;operation=[string]$region.operation;alignment_bytes=[int]$region.alignment_bytes})
        }
       }
      }
      $entryForCallSite=[pscustomobject]@{regions=@($regions.ToArray())}
     }else{$sizingMode='contract_maximum'}
    }else{$sizingMode='contract_maximum'}
   }
   Add-A4C4ScratchCallSite $CallSites $Node $Path $kind $builtin $target $high $raw $al $entryForCallSite $sizingMode $lengthConstant
   return [int]$high
  }
  default{throw "Unsupported AST expression kind '$($Node.Kind)' at $Path; planner fails closed."}
 }
}
function Measure-A4C4AstStatementsTempSlots {
 param([object[]]$Statements,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 $high=0
 for($i=0;$i -lt @($Statements).Count;$i++){
  $s=$Statements[$i];$p="$Path.statements[$i]";$need=0
  switch -CaseSensitive ([string]$s.Kind){
   'NativeStructDump'{$need=3}
   {$_ -in @('Let','Assign','Print','Return','ComCallStatement')}{
    if($null -ne $s.Expression){
     if($s.Kind -eq 'Let'-and ([string]$s.Type).StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)){
      if($s.Expression.Kind -cne 'Call'-or [string]$s.Expression.Builtin -cne 'NativeBufferCreate'){throw "NativeBuffer local at $p is not a compiler-owned constructor AST."}
      $null=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites
     }else{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites}
    }
   }
   'NativeStructFieldStore'{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.field_value') $CallSites}
   'NativeStructDump'{$need=3}
   'Block'{$need=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.block') $CallSites}
   'If'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $t=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.then') $CallSites
    $e=Measure-A4C4AstStatementsTempSlots @($s.ElseStatements) $Context ($p+'.else') $CallSites
    $need=[Math]::Max([int]$c,[int]$t);$need=[Math]::Max([int]$need,[int]$e)
   }
   'While'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $b=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.body') $CallSites
    $need=[Math]::Max([int]$c,[int]$b)
   }
   default{throw "Unsupported AST statement kind '$($s.Kind)' at $p; planner fails closed."}
  }
  $high=[Math]::Max([int]$high,[int]$need)
 }
 return [int]$high
}
function Measure-FunctionScratchDemand {
 param([Parameter(Mandatory=$true)][object]$Context,[object[]]$BodyStatements,[object]$ReturnExpression=$null)
 $calls=[Collections.Generic.List[object]]::new()
 $temps=Measure-A4C4AstStatementsTempSlots $BodyStatements $Context 'body' $calls
 if($null -ne $ReturnExpression){$r=Measure-A4C4AstExpressionTempSlots $ReturnExpression 0 $Context 'return' $calls;$temps=[Math]::Max([int]$temps,[int]$r)}
 $raw=[long]0;$aligned=[long]0
 foreach($c in $calls){if([long]$c.scratch_byte_extent -gt $raw){$raw=[long]$c.scratch_byte_extent};if([long]$c.scratch_aligned_extent_bytes -gt $aligned){$aligned=[long]$c.scratch_aligned_extent_bytes}}
 if($temps -lt 0-or $temps -gt 1024){throw "AST temp high-water outside supported range: $temps."}
 $scratchPos=[long](0x80+([long]$Context.SlotCount*16)+([long]$temps*16));$scratchEnd=$scratchPos+$aligned
 if($scratchPos -lt 0x80-or $scratchPos -gt 0x100000-or $scratchEnd -gt 0x100000){throw "AST scratch extent exceeds 1 MiB: base=0x$('{0:X}'-f $scratchPos) end=0x$('{0:X}'-f $scratchEnd)."}
 $rows=[Collections.Generic.List[object]]::new()
 foreach($c in $calls){
  $regions=[Collections.Generic.List[object]]::new()
  foreach($r in @($c.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;absolute_start_offset=[long]($scratchPos+[long]$r.start_offset_bytes);absolute_end_offset_exclusive=[long]($scratchPos+[long]$r.end_offset_exclusive_bytes);operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}
  $rows.Add([pscustomobject][ordered]@{ast_path=$c.ast_path;call_kind=$c.call_kind;source_file=$c.source_file;line=$c.line;column=$c.column;source_name=$c.source_name;builtin_identity=$c.builtin_identity;function_target=$c.function_target;temp_slots_required_from_base=$c.temp_slots_required_from_base;scratch_byte_extent=$c.scratch_byte_extent;scratch_aligned_extent_bytes=$c.scratch_aligned_extent_bytes;scratch_sizing_mode=$c.scratch_sizing_mode;scratch_length_constant=$c.scratch_length_constant;frame_is_separate_for_language_function=$c.frame_is_separate_for_language_function;regions=@($regions.ToArray())})
 }
 $plan=[pscustomobject][ordered]@{
  schema='sharnou.compiler.ast-scratch-plan.v1';contract_version=1;function_id=[string]$Context.FunctionId;slot_count=[int]$Context.SlotCount
  temp_high_water_slots=[int]$temps;temporary_storage_bytes=[int]($temps*16);scratch_position=[int]$scratchPos
  scratch_byte_demand=[int]$raw;scratch_aligned_demand_bytes=[int]$aligned;scratch_end_offset=[long]$scratchEnd;frame_limit_bytes=0x100000
  native_buffer_storage_separate=$true;outgoing_call_frames_separate=$true;scratch_contract_sha256=$script:A4C4ScratchContractSha256;temporary_contract_sha256=$script:A4C4TempContractSha256
  ast_call_site_count=[int]$rows.Count;ast_call_sites=@($rows.ToArray())
 }
 $json=ConvertTo-Json -InputObject $plan -Depth 80 -Compress;$sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $plan|Add-Member -NotePropertyName plan_sha256 -NotePropertyValue $digest
 return $plan
}

function Set-FrameSize {
    param([object] $Context, [object[]] $BodyStatements, [object] $ReturnExpression = $null)
    $plan=Measure-FunctionScratchDemand -Context $Context -BodyStatements $BodyStatements -ReturnExpression $ReturnExpression
    $Context.TempSlots=[int]$plan.temp_high_water_slots
    $Context.TempHighWaterSlots=[int]$plan.temp_high_water_slots
    $Context.ScratchPosition=[int]$plan.scratch_position
    $Context.ScratchDemandBytes=[int]$plan.scratch_byte_demand
    $Context.ScratchAlignedDemandBytes=[int]$plan.scratch_aligned_demand_bytes
    $Context.ScratchPlan=$plan
    $scratchEnd=[long]$plan.scratch_end_offset
    if($Context.NativeBufferRequests.Count -gt 0){$baseRequired=[int](Align-Up -Value ([int][Math]::Max([long]0x100,$scratchEnd)) -Alignment 0x10)}
    else{$baseRequired=[int][Math]::Max([long]0xF8,$scratchEnd)}
    $required=$baseRequired
    $Context.NativeBufferFrameLayout = $null
    $Context.NativeBufferLocalObjects.Clear()
    if ($Context.NativeBufferRequests.Count -gt 0) {
        if ($script:OutputKind -ne 'Executable') { throw 'NativeBuffer guard lifecycle v1 is supported only in executable images; DLL/leaf exports are excluded.' }
        $layout = New-SharnouNativeBufferFrameLayout -FunctionId ([string]$Context.FunctionId) -FrameBaseOffset ([long]$baseRequired) -Buffers ($Context.NativeBufferRequests.ToArray())
        $null = Test-SharnouNativeBufferFrameLayout -Layout $layout
        $Context.NativeBufferFrameLayout = $layout
        foreach ($request in $Context.NativeBufferRequests) {
            $object = New-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -SymbolId ([int]$request.symbol_id)
            $null = Test-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -Object $object
            $Context.NativeBufferLocalObjects.Add($object)
        }
        $labelOwner = ([string]$Context.FunctionId -replace '[^A-Za-z0-9_]','_')
        $Context.NativeBufferGuardLeadingFailureLabel = '__nb_guard_leading_fail_' + $labelOwner
        $Context.NativeBufferGuardTrailingFailureLabel = '__nb_guard_trailing_fail_' + $labelOwner
        $required = [int][Math]::Max([long]$baseRequired,[long]$layout.frame_end_offset)
    }
    $Context.NativeStructFrameLayout=$null
    $Context.NativeStructLocalObjects.Clear()
    if($Context.NativeStructRequests.Count -gt 0){
        if($script:OutputKind -ne 'Executable'){throw 'TRI-0.2B NativeStruct stack objects are supported only in executable images.'}
        [long]$structCursor=$required
        $structStart=$structCursor
        $structRows=[Collections.Generic.List[object]]::new()
        foreach($request in @($Context.NativeStructRequests.ToArray()|Sort-Object symbol_id)){
            $size=[long]$request.size_bytes
            $alignment=[int]$request.alignment_bytes
            if($size -le 0 -or $size -gt 0x100000 -or $alignment -notin @(4,8)){
                throw "Invalid NativeStruct size/alignment for '$($request.target_struct)'."
            }
            $structCursor=[long](Align-Up -Value ([int]$structCursor) -Alignment $alignment)
            $start=[long]$structCursor
            $end=$start+$size
            if($end -gt 0x100000 -or $end -le $start){throw "NativeStruct '$($request.name)' exceeds the one-megabyte frame limit."}
            $object=[pscustomobject][ordered]@{
                source_symbol_id=[int]$request.symbol_id
                name=[string]$request.name
                target_struct=[string]$request.target_struct
                size_bytes=[int]$size
                alignment_bytes=$alignment
                frame_offset=[int]$start
                frame_end_offset=[int]$end
                frame_displacement=[int]($start-0xF0)
                owner_scope_id=[int]$request.owner_scope_id
                owner_function_id=[string]$request.owner_function_id
                zero_initialize=$true
            }
            if($object.frame_offset % $alignment -ne 0){throw "NativeStruct '$($request.name)' received a misaligned frame offset."}
            if([string]$object.owner_function_id -cne [string]$Context.FunctionId){throw "NativeStruct '$($request.name)' crossed a function frame ownership boundary."}
            $Context.NativeStructLocalObjects.Add($object)
            $structRows.Add($object)
            $structCursor=$end
        }
        $Context.NativeStructFrameLayout=[pscustomobject][ordered]@{
            schema='sharnou.compiler.native-struct-frame-layout.v1'
            function_id=[string]$Context.FunctionId
            frame_base_offset=[long]$structStart
            frame_end_offset=[long]$structCursor
            allocated_bytes=[long]($structCursor-$structStart)
            object_count=$structRows.Count
            objects=@($structRows.ToArray())
            pointer_only_abi=$true
            by_value_allowed=$false
        }
        $required=[int](Align-Up -Value ([int]$structCursor) -Alignment 16)
    }
    $extraPushCount = [int]$Context.SavedNonvolatileRegisters.Count
    $subAllocation = (Align-Up -Value ($required + (8 * $extraPushCount)) -Alignment 0x10) - (8 * $extraPushCount)
    if ($subAllocation -lt $required -or $subAllocation -le 0xF0 -or ($subAllocation % 8) -ne 0) {
        throw "Invalid unwindable stack allocation: required=$required extra_pushes=$extraPushCount allocation=$subAllocation."
    }
    if ($subAllocation -gt 0x100000) { throw "Function or main frame is too large: $subAllocation bytes." }
    if ($required -gt 0x100000) { throw "Function or main frame required-local extent exceeds 1 MiB: $required bytes." }
    $Context.RequiredLocalBytes = $required
    $Context.SubAllocationBytes = [int]$subAllocation
    $Context.FrameSize = [int]$subAllocation
    $Context.TotalStackDeltaBytes = [int](8 * (1 + $extraPushCount) + $subAllocation)
    if (($Context.TotalStackDeltaBytes % 16) -ne 8) { throw 'Windows x64 stack-alignment invariant failed after nonvolatile pushes and local allocation.' }

    if ($Context.NativeBufferLocalObjects.Count -gt 0 -and ([string]::IsNullOrEmpty($Context.NativeBufferGuardLeadingFailureLabel) -or [string]::IsNullOrEmpty($Context.NativeBufferGuardTrailingFailureLabel))) { throw 'NativeBuffer frame has no distinct leading/trailing guard-failure routes.' }
    foreach($object in $Context.NativeStructLocalObjects){
        if([int]$object.frame_end_offset -gt $Context.RequiredLocalBytes -or [int]$object.frame_end_offset -gt $Context.SubAllocationBytes){
            throw "NativeStruct '$($object.name)' escapes the final compiler-owned frame allocation."
        }
    }
}
function Bind-SharnouNativeMemoryBorrowCalls {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Contexts)

    $contextById = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($context in $Contexts) {
        $id = [string]$context.FunctionId
        if ($contextById.ContainsKey($id)) { throw "Duplicate compiler function context '$id'." }
        $contextById.Add($id,$context)
    }

    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($call in $script:NativeMemoryBorrowCalls) {
        $functionId = [string]$call.FunctionId
        if (-not $contextById.ContainsKey($functionId)) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has no owning compiler frame.'
        }
        $context = $contextById[$functionId]
        $signature = $call.NativeMemoryBorrowSignature
        $parameters = @($signature.SourceParameters)
        $activeScopes = @($call.ActiveLexicalScopeIds | ForEach-Object { [string]$_ })
        if ($activeScopes.Count -eq 0 -or @($call.Arguments).Count -ne $parameters.Count) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has incomplete lexical-scope or logical-argument metadata.'
        }

        $validatedArguments = [System.Collections.Generic.List[object]]::new()
        $auditArguments = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            $argument = $call.Arguments[$i]
            if ($argument.Kind -cne 'Variable' -or [int]$argument.SymbolId -le 0) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow arguments must be direct, compiler-owned variable references.'
            }
            if ([string]$argument.OwnerFunctionId -cne $functionId -or [string]$argument.OwnerScopeId -cnotin $activeScopes) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow argument crosses a function or lexical-scope ownership boundary.'
            }
            if ([string]$argument.Type -cne [string]$parameter.type) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "C5 logical argument '$($parameter.name)' has the wrong canonical source type."
            }

            $kind = [string]$parameter.kind
            if ($kind -ceq 'native_buffer') {
                $matches = @($context.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$argument.SymbolId })
                if ($matches.Count -ne 1) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' does not resolve to exactly one C4 compiler-owned local object."
                }
                $object = $matches[0]
                if ([string]$object.owner_function_id -cne $functionId -or
                    [int]$object.owner_scope_id -ne [int]$argument.OwnerScopeId -or
                    [string]$object.owner_scope_id -cnotin $activeScopes -or
                    [string]$object.canonical_type -cne [string]$parameter.type -or
                    [string]$object.element_type -cne [string]$parameter.elementType -or
                    [int]$object.element_width_bytes -ne [int]$parameter.elementWidthBytes -or
                    [string]$object.access -cne [string]$parameter.access -or
                    [string]$object.memory_descriptor_variant_name -cne [string]$parameter.descriptor -or
                    [string]$object.borrow -cne 'synchronous_call' -or
                    [string]$object.lifetime -cne 'lexical_scope' -or
                    [bool]$object.nullable) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' violates the registered type, descriptor, access, owner, capacity or lifetime contract."
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativeBufferVariable'
                    type=[string]$object.canonical_type
                    descriptor=[string]$object.memory_descriptor_variant_name
                    elementType=[string]$object.element_type
                    elementWidthBytes=[int]$object.element_width_bytes
                    access=[string]$object.access
                    nullable=$false
                    borrow=[string]$object.borrow
                    lifetime=[string]$object.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=[int]$object.capacity_bytes
                    elementCount=[int]$object.element_count
                    symbolId=[string]$object.source_symbol_id
                    ownerFunctionId=[string]$object.owner_function_id
                    declaredScopeId=[string]$object.owner_scope_id
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance='compiler_local'
                    storageKind='NativeBufferPayload'
                    frameId=[string]$object.frame_id
                    ownerFunctionId=[string]$object.owner_function_id
                    ownerScopeId=[int]$object.owner_scope_id
                    sourceSymbolId=[int]$object.source_symbol_id
                    payloadOffset=[int]$object.payload_offset
                    descriptorOffset=[int]$object.descriptor_offset
                    descriptorPointerOffset=[int]$object.descriptor_pointer_offset
                    descriptorCapacityOffset=[int]$object.descriptor_capacity_offset
                    frameBaseRegister='RBP'
                    frameDisplacement=[int]([int]$object.payload_offset - 0xF0)
                    capacityBytes=[int]$object.capacity_bytes
                    capacitySource='same_native_buffer_local_object'
                }
            }
            elseif ($kind -ceq 'native_pointer') {
                $origin = [string]$argument.Provenance
                if ($origin -notin @('compiler_local','compiler_static_data','borrowed_parameter')) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer argument has no compiler-verified provenance.'
                }
                if ($origin -cne 'compiler_static_data' -and
                    ([string]$argument.PointeeOwnerFunctionId -cne $functionId -or
                     [string]$argument.FrameId -cne $functionId -or
                     [string]$argument.PointeeOwnerScopeId -cnotin $activeScopes)) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee escapes its owning function or lexical lifetime.'
                }
                if ($origin -ceq 'compiler_local') {
                    $pointeeOffset = 0x80 + (16 * [int]$argument.PointeeSlot)
                    if ([int]$argument.PointeeSlot -lt 0 -or ($pointeeOffset % [int]$parameter.minimumAlignment) -ne 0) {
                        Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee does not meet the registered alignment requirement.'
                    }
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativePointerVariable'
                    type=[string]$parameter.type
                    descriptor=[string]$parameter.descriptor
                    elementType=[string]$parameter.elementType
                    elementWidthBytes=[int]$parameter.elementWidthBytes
                    access=[string]$parameter.access
                    nullable=$false
                    borrow=[string]$parameter.borrow
                    lifetime=[string]$parameter.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=$null
                    elementCount=$null
                    symbolId=[string]$argument.SymbolId
                    ownerFunctionId=$functionId
                    declaredScopeId=[string]$argument.OwnerScopeId
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance=$origin
                    storageKind=if ($origin -ceq 'compiler_static_data') { 'StaticReadOnlyData' } else { 'NativePointerPointee' }
                    pointerVariableSymbolId=[int]$argument.SymbolId
                    pointerVariableSlot=[int]$argument.Slot
                    pointerVariableOwnerScopeId=[int]$argument.OwnerScopeId
                    pointeeSymbolId=[int]$argument.PointeeSymbolId
                    pointeeOwnerScopeId=[int]$argument.PointeeOwnerScopeId
                    pointeeOwnerFunctionId=[string]$argument.PointeeOwnerFunctionId
                    pointeeFrameId=[string]$argument.FrameId
                    pointeeSlot=[int]$argument.PointeeSlot
                    minimumAlignment=[int]$parameter.minimumAlignment
                }
            }
            else {
                Throw-SourceError -Line $call.Line -Column $call.Column -Message "C5 registry contains unsupported source parameter kind '$kind'."
            }

            $validatedArguments.Add($normalized)
            $auditArguments.Add([pscustomobject][ordered]@{
                astNodeKind='NativeMemoryBorrowArg'
                argumentOrdinal=$i
                sourceAstNodeKind=[string]$argument.Kind
                sourceParameter=[string]$parameter.name
                sourceSymbol=[string]$argument.Name
                sourceSymbolId=[int]$argument.SymbolId
                kind=$kind
                type=[string]$normalized.type
                descriptor=[string]$normalized.descriptor
                access=[string]$normalized.access
                elementType=[string]$normalized.elementType
                elementWidthBytes=[int]$normalized.elementWidthBytes
                minimumAlignment=[int]$normalized.minimumAlignment
                nullable=$false
                borrow=[string]$normalized.borrow
                lifetime=[string]$normalized.lifetime
                capacityBytes=$normalized.capacityBytes
                elementCount=$normalized.elementCount
                ownerFunctionId=[string]$normalized.ownerFunctionId
                declaredScopeId=[string]$normalized.declaredScopeId
                dataPointer=$dataPointer
            })
        }

        $null = Assert-SharnouNativeMemoryBorrowAstArguments -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$call.NativeMemoryBorrowModule) -Symbol ([string]$call.NativeMemoryBorrowSymbol) -AstArguments ($validatedArguments.ToArray()) -CallSiteContext ([pscustomobject]@{
            ownerFunctionId=$functionId
            activeLexicalScopeIds=@($activeScopes)
        })
        $call | Add-Member -NotePropertyName NativeMemoryBorrowArguments -NotePropertyValue ($auditArguments.ToArray())
        $records.Add([pscustomobject][ordered]@{
            astNodeKind='NativeMemoryBorrowCall'
            module=[string]$call.NativeMemoryBorrowModule
            symbol=[string]$call.NativeMemoryBorrowSymbol
            alias=[string]$call.NativeMemoryBorrowAlias
            functionId=$functionId
            sourceFile=[string]$call.File
            line=[int]$call.Line
            column=[int]$call.Column
            activeLexicalScopeIds=@($activeScopes)
            logicalArgumentCount=$validatedArguments.Count
            arguments=@($auditArguments.ToArray())
            returnContract=$signature.ReturnContract
            executionStatus='C5_AST_BOUND_NO_EMISSION'
        })
    }
    return $records.ToArray()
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
            } elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Function.Parameters[$i].Type) -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Function.Parameters[$i].Type))) {
                # HANDLE and NativePointer<T> are full-width Win64 pointer-class values.
                # Never home these through the 32-bit integer argument registers.
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'Native pointer/handle parameter exceeds Windows x64 argument registers.' }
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
    $expectedCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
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
foreach ($stalePath in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), ($outputFullPath + '.native-types.json'), ($outputFullPath + '.nc3b3a.json'), ($outputFullPath + '.unwindinfo.bin'), ($outputFullPath + '.unwindinfo.json'), ($outputFullPath + '.unwind-linkmap.json'), ($outputFullPath + '.native-buffers.json'), ($outputFullPath + '.native-buffer-guards.json'), ($outputFullPath + '.c5-borrow-ast.json'), ($outputFullPath + '.c5-borrow-calls.json'), ($outputFullPath + '.tri02b-struct-ast.json'))) {
    if (Test-Path -LiteralPath $stalePath) { Remove-Item -LiteralPath $stalePath -Force }
}

$script:OutputKind = $OutputKind
$script:EnableInternalAbiTestIntrinsics = [bool]$EnableInternalAbiTestIntrinsics
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:NativeTypeRegistry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
$script:NativeTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:NativeStructLayoutManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11StructLayouts.v1.json'))
$script:NativeStructLayoutSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11StructLayouts.v1.schema.json'))
$script:NativeStructLayoutRegistry = Read-SharnouWin64StructLayoutRegistry -ManifestPath $script:NativeStructLayoutManifestPath -SchemaPath $script:NativeStructLayoutSchemaPath
$script:NativeStructRefUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:Win64ComManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11ComContracts.v1.json'))
$script:Win64ComSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11ComContracts.v1.schema.json'))
$script:Win64ComContractValidation = Test-SharnouWin64ComContract -ManifestPath $script:Win64ComManifestPath -SchemaPath $script:Win64ComSchemaPath
if ($script:Win64ComContractValidation.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $script:Win64ComContractValidation.interface_count -ne 16 -or $script:Win64ComContractValidation.method_count -ne 26) { throw 'TRI-0.2C requires the frozen 16-interface / 26-method TRI-0.2A contract.' }
$script:Win64ComManifest = Get-Content -LiteralPath $script:Win64ComManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
$script:ComInterfaceMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$script:ComMethodMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach ($comInterface in @($script:Win64ComManifest.interfaces)) { $script:ComInterfaceMap.Add([string]$comInterface.name,$comInterface) }
foreach ($comMethod in @($script:Win64ComManifest.methods)) { $script:ComMethodMap.Add([string]$comMethod.contractId,$comMethod) }
$script:ComTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:ComMethodCallRecords = [System.Collections.Generic.List[object]]::new()
$script:ComExpressionRecords = [System.Collections.Generic.List[object]]::new()
. (Join-Path $PSScriptRoot 'SharnouC1ComMethodSyntax.ps1')
. (Join-Path $PSScriptRoot 'SharnouC1ComOwnership.ps1')
$script:ComDiagnosticOutputPath = $outputFullPath + '.tri02c-com-diagnostics.json'
if (Test-Path -LiteralPath $script:ComDiagnosticOutputPath) { Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force }
$script:C4CodeUnit = $null
$script:C4Registry = $null
$script:C4PolicyPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbePolicy.v1.json'))
$script:C4FramePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbeFrame.v4_1.json'))
if ($script:C4RuntimeProbeEnabled) {
    foreach ($requiredC4Path in @($script:C4PolicyPath,$script:C4FramePath,$script:Win64ComManifestPath)) {
        if (-not (Test-Path -LiteralPath $requiredC4Path -PathType Leaf)) { throw "Required C4 runtime-probe contract input is missing: $requiredC4Path" }
    }
    $c4DispatcherModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4ComDispatcher.ps1'))
    $c4IntrinsicsModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4Intrinsics.ps1'))
    if (-not (Test-Path -LiteralPath $c4DispatcherModule -PathType Leaf) -or -not (Test-Path -LiteralPath $c4IntrinsicsModule -PathType Leaf)) {
        throw 'C4 runtime-probe producer modules are incomplete.'
    }
    . $c4DispatcherModule
    . $c4IntrinsicsModule
    $script:C4Policy = Get-Content -LiteralPath $script:C4PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4Frame = Get-Content -LiteralPath $script:C4FramePath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4CodeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath $script:C4PolicyPath -FrameManifestPath $script:C4FramePath -ComContractsPath $script:Win64ComManifestPath
    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit
}
$script:NativeMemoryBorrowManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemoryBorrowSignatures.v1.json'))
$script:NativeMemoryBorrowRegistry = Read-SharnouNativeMemoryBorrowManifest -Path $script:NativeMemoryBorrowManifestPath
foreach ($borrowSignature in $script:NativeMemoryBorrowRegistry.Signatures.Values) {
    $borrowAlias = [string]$borrowSignature.Alias
    if ([string]::IsNullOrWhiteSpace($borrowAlias) -or $script:NativeMemoryBorrowAliases.ContainsKey($borrowAlias)) { throw "C5 native-memory borrow registry contains an empty or duplicate alias '$borrowAlias'." }
    $script:NativeMemoryBorrowAliases.Add($borrowAlias,$borrowSignature)
}
# The C5 validator imports its shared ABI dependency inside its own manifest-loader
# scope. Restore Stage0's direct Win64 ABI command exports for the main parser/emitter.
Import-Module -Name $script:Win64AbiModulePath -Force -ErrorAction Stop
$script:NativeMemoryBorrowImportOrder = @('SharnouProbeReadU8Span','SharnouProbeWriteU8Span','SharnouProbeTransformI32Span','SharnouProbeCopyU8Pair','SharnouProbeMergeThreeBuffers','SharnouProbeReadU8Single','SharnouProbeReadWriteI32Single')
for ($borrowImportIndex=0; $borrowImportIndex -lt $script:NativeMemoryBorrowImportOrder.Count; $borrowImportIndex++) {
    $borrowImportSymbol=[string]$script:NativeMemoryBorrowImportOrder[$borrowImportIndex]
    $borrowImportSignature=Resolve-SharnouNativeMemoryBorrowSignature -Registry $script:NativeMemoryBorrowRegistry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $borrowImportSymbol
    $borrowImportOffset=[int](0x1A0+($borrowImportIndex*8))
    $borrowImportEntry=[pscustomobject][ordered]@{Module=[string]$borrowImportSignature.Module;Symbol=$borrowImportSymbol;Alias=[string]$borrowImportSignature.Alias;ImportOffset=$borrowImportOffset;ImportRva=[UInt32](0x3000+$borrowImportOffset);Ordinal=$borrowImportIndex}
    $script:NativeMemoryBorrowImportEntries.Add($borrowImportEntry)
    $script:NativeMemoryBorrowImportBySymbol.Add($borrowImportSymbol,$borrowImportEntry)
}
$script:NativeAbiManifest = Load-SharnouNativeAbiManifest
$script:NativeImports = $script:NativeAbiManifest.Imports
foreach ($borrowAlias in $script:NativeMemoryBorrowAliases.Keys) {
    if (@($script:NativeImports.Values | Where-Object { [string]$_.Alias -ceq [string]$borrowAlias }).Count -gt 0) { throw "C5 borrow alias '$borrowAlias' collides with the NativeImport registry." }
}
$script:NativeA4BProbeApiNames = @()
if ($script:A4BCallBoundaryProbeEnabled -and $OutputKind -eq 'Executable') {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeName = "SharnouProbeArity$probeArity"
        $probeAlias = "sh_a4b_probe_arity$probeArity"
        $probeTypes = @()
        for ($probeArgument = 0; $probeArgument -lt $probeArity; $probeArgument++) { $probeTypes += 'DWORD' }
        $probeIatOffset = [UInt32](0x1A0 + ($probeArity * 8))
        $probeSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeName -ParameterTypeNames $probeTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
        $probeEntry = [pscustomobject]@{
            Module = 'Sharnou.dll'
            Name = $probeName
            Alias = $probeAlias
            Signature = $probeSignature
            ManifestEntry = $null
        }
        $script:NativeImports.Add('Sharnou.dll!' + $probeName, $probeEntry)
        $script:NativeA4BProbeApiNames += $probeName
    }

    # Explicit opt-in mixed-width test import: HANDLE values must remain 64-bit,
    # including when they occupy caller stack slots beyond the four argument registers.
    $probeMixedName = 'SharnouProbeMixed'
    $probeMixedAlias = 'sh_a4b_probe_mixed'
    $probeMixedTypes = @('HANDLE','DWORD','DWORD','DWORD','HANDLE','DWORD')
    $probeMixedIatOffset = [UInt32]0x228
    $probeMixedSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeMixedName -ParameterTypeNames $probeMixedTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeMixedIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
    $probeMixedEntry = [pscustomobject]@{
        Module = 'Sharnou.dll'
        Name = $probeMixedName
        Alias = $probeMixedAlias
        Signature = $probeMixedSignature
        ManifestEntry = $null
    }
    $script:NativeImports.Add('Sharnou.dll!' + $probeMixedName, $probeMixedEntry)
    $script:NativeA4BProbeApiNames += $probeMixedName
}
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_is_null'; Builtin = 'StringIsNull'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8'; Builtin = 'SpanReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8_at'; Builtin = 'SpanReadByteAt'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_write_u8'; Builtin = 'SpanWriteByte'; ParameterTypes = @('String', 'Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_read_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'read_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_write_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'write_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_i32_read_write'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<I32>'; BufferElementType = 'I32'; BufferAccess = 'read_write' }
)
if ($EnableInternalAbiTestIntrinsics) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_rbx_clobber'
        Builtin = 'AbiTestRbxClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($EnableNativeBufferGuardTestIntrinsics) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_leading'; Builtin='NativeBufferGuardCorruptLeading'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' },
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_trailing'; Builtin='NativeBufferGuardCorruptTrailing'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' }
    )
}
if ($script:C4RuntimeProbeEnabled) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='c4_probe_init_frame'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I001'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_view'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I002'; ParameterTypes=@(); ReturnType='ComRef<T>' },
        [pscustomobject]@{ Name='c4_probe_set_hresult_mode'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I003'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_fixture_ptr'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I004'; ParameterTypes=@('Integer'); ReturnType='NativeBufferDataRef<U8>' },
        [pscustomobject]@{ Name='c4_probe_trace_header'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I005'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_TRACE_HEADER_V1>' },
        [pscustomobject]@{ Name='c4_probe_diag_counters'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I006'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_DIAG_COUNTERS_V1>' }
    )
}
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
foreach($nativeEntry in $script:NativeImports.Values){
    $nativeSignature=$nativeEntry.Signature
    $nativeTypes=@($nativeSignature.Parameters|ForEach-Object{[string]$_.Type})
    if($script:Builtins.ContainsKey([string]$nativeEntry.Alias)){throw "Native alias conflicts with existing builtin: $($nativeEntry.Alias)"}
    $script:Builtins.Add([string]$nativeEntry.Alias,[pscustomobject]@{Name=[string]$nativeEntry.Alias;Builtin='NativeImport';ParameterTypes=$nativeTypes;ReturnType=[string]$nativeSignature.ReturnType;Signature=$nativeSignature})
}
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }
$exportedFunctions = @($script:Functions.Values | Where-Object { $_.Exported })
if ($script:OutputKind -eq 'Executable' -and ($exportedFunctions.Count -gt 0 -or $script:NativeSehPersonalityEnabled)) {
    Throw-SourceError -Line 1 -Column 1 -Message 'Dynamic-library exports and the native SEH personality profile require -OutputKind DynamicLibrary.'
}
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($script:C5NativeMemoryProbeEnabled) {
        if ($exportedFunctions.Count -ne 0 -or $script:C5NativeMemoryProbeDefinitions.Count -ne 7) {
            throw 'C5.4 requires exactly seven compiler-owned native exports and forbids additional language exports.'
        }
        $privateFunctions = @($script:Functions.Values | Where-Object { -not $_.Exported })
        if ($privateFunctions.Count -lt 1) { throw 'C5.4 DLL source must retain at least one private Sharnou function for the compiler-owned unwind pipeline.' }
    } elseif ($exportedFunctions.Count -eq 0) {
        throw 'DynamicLibrary output requires at least one explicit export fn declaration; the native leaf profile does not replace the owned language-function baseline.'
    }
    if ($script:NativeSehPersonalityEnabled) {
        $reservedNativeNames=@('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
        foreach ($reservedName in $reservedNativeNames) {
            if ($script:Functions.ContainsKey($reservedName)) { throw "Function symbol '$reservedName' is reserved for the NC.3B.4C.1 native SEH leaf profile." }
        }
    }
    foreach ($exported in $exportedFunctions) {
        $script:SourceDisplay = $exported.ModulePath
        if ($exported.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Throw-SourceError -Line 1 -Column 1 -Message ("Export name '{0}' is not a valid ASCII identifier." -f $exported.Name) }
        if ($exported.Parameters.Count -ne 2 -or $exported.Parameters[0].Type -ne 'String' -or $exported.Parameters[1].Type -ne 'String') { Throw-SourceError -Line 1 -Column 1 -Message ("Export '{0}' must use exactly two String parameters for the four-slot Win64 pointer/length ABI." -f $exported.Name) }
    }
}

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; FunctionId = 'entry:__entry'; RuntimeFailureLabel = '__entry_runtime_fail'; SlotCount = 0; TempSlots = 0; TempHighWaterSlots = 0; ScratchDemandBytes = 0; ScratchAlignedDemandBytes = 0; ScratchPlan = $null; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); NativeBufferRequests=[System.Collections.Generic.List[object]]::new(); NativeBufferFrameLayout=$null; NativeBufferLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeBufferGuardEvents=[System.Collections.Generic.List[object]]::new(); NativeStructRequests=[System.Collections.Generic.List[object]]::new(); NativeStructFrameLayout=$null; NativeStructLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeStructInitEvents=[System.Collections.Generic.List[object]]::new(); NativeStructStoreEvents=[System.Collections.Generic.List[object]]::new(); NativeStructAddressEvents=[System.Collections.Generic.List[object]]::new(); NativeStructActiveUnionArms=[System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal); RootScopeId=-1; NativeBufferGuardLeadingFailureLabel=''; NativeBufferGuardTrailingFailureLabel=''; NativeBufferGuardLeadingFailureOffset=-1; NativeBufferGuardTrailingFailureOffset=-1; CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
$script:MainContext.RootScopeId = Get-CurrentLexicalScopeId
foreach ($module in $script:Modules) { Parse-Module -Module $module }

if ($script:Tri02cComAstOnlyEnabled) {
    if ($script:Tri02bStructAstOnlyEnabled -or $OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02cComAstOnly is an isolated pre-emission mode and cannot be combined with other compiler profiles.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1) { throw '-Tri02cComAstOnly requires at least one registered COM type parameter.' }
    $hasNativeStructAllocations = $script:MainContext.NativeStructRequests.Count -gt 0
    foreach ($functionRecord in $script:Functions.Values) {
        if ($functionRecord.Context.NativeStructRequests.Count -gt 0) { $hasNativeStructAllocations = $true }
    }
    if ($hasNativeStructAllocations) { throw 'PRE_EMISSION_C1 does not allocate NativeStruct<T> locals or emit code.' }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'TRI-0.2C AST audit requires the exact 40-character source commit.' }
    $auditPath = $outputFullPath + '.tri02c-com-ast.json'
    $orderedComSymbols = @($script:ComTypeUsageRecords.ToArray() | Sort-Object symbol_id)
    $resolvedMethodContractCount = Assert-SharnouComMethodContractRegistry
    $orderedComMethodCalls = @($script:ComMethodCallRecords.ToArray())
    $orderedComExpressions = @($script:ComExpressionRecords.ToArray())
    $diagnosticPath = $script:ComDiagnosticOutputPath
    if (Test-Path -LiteralPath $diagnosticPath) { Remove-Item -LiteralPath $diagnosticPath -Force }
    try {
        $ownershipAnalysis = Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords $orderedComSymbols -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic = $null
        if ($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')) {
            $diagnostic = $_.Exception.Data['SharnouC1ComDiagnostic']
        }
        if ($null -ne $diagnostic) {
            $diagnosticEnvelope = [pscustomobject][ordered]@{
                schema = 'sharnou.compiler.tri-0-2c-c1-diagnostics.v1'
                sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
                semanticGate = 'PRE_EMISSION_C1'
                diagnostics = @($diagnostic)
            }
            [IO.File]::WriteAllText($diagnosticPath,($diagnosticEnvelope | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
        }
        throw
    }

    $audit = [pscustomobject][ordered]@{
        schema = 'sharnou.compiler.tri-0-2c-com-ast.v1'
        contractVersion = 1
        sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
        sourcePath = [IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256 = (Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate = 'PRE_EMISSION_C1'
        comManifestSha256 = [string]$script:Win64ComContractValidation.manifest_sha256
        comSchemaSha256 = (Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        comContractsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComContractsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        comSemanticsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComSemanticsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        interfaceCount = $script:ComInterfaceMap.Count
        methodContractCount = $script:ComMethodMap.Count
        resolvedComSymbolCount = $orderedComSymbols.Count
        registeredInterfaceIdentity = $true
        inheritedIUnknownResolution = $true
        typeIdentityDisjointness = $true
        comRefInitialState = 'borrowed'
        comOutCellBytes = 8
        comOutCellAlignmentBytes = 8
        comOutRequiredInitialValue = 'null'
        borrowedComRefReleasable = $false
        ownershipLedgerAvailable = $true
        methodContractResolverComplete = $true
        methodContractResolutionCount = $resolvedMethodContractCount
        resolvedComMethodCallCount = $orderedComMethodCalls.Count
        comMethodCalls = $orderedComMethodCalls
        comExpressions = $orderedComExpressions
        sourceCallOwnershipFlowIntegrated = [bool]$ownershipAnalysis.sourceCallOwnershipFlowIntegrated
        sourceMapLeaseFlowIntegrated = [bool]$ownershipAnalysis.sourceMapLeaseFlowIntegrated
        ownershipAnalysis = $ownershipAnalysis
        nativeStructRegistrySchema = [string]$script:NativeStructLayoutRegistry.Schema
        nativeStructLayoutCount = [int]$script:NativeStructLayoutRegistry.LayoutCount
        nativeStructManifestSha256 = [string]$script:NativeStructLayoutRegistry.ManifestSha256
        executableImportActivation = $false
        machineCodeLowering = $false
        generatedPeImage = $false
        nativeRuntimeExecuted = $false
        symbols = $orderedComSymbols
        registeredInterfaces = @($script:Win64ComManifest.interfaces | ForEach-Object { [pscustomobject]@{name=$_.name;iid=$_.iid;parent=$_.parent;inherited_slot_count=$_.inheritedSlotCount;total_slot_count=$_.totalSlotCount} })
        methodContracts = @($script:Win64ComManifest.methods | ForEach-Object { [pscustomobject]@{contract_id=$_.contractId;interface=$_.interface;slot=$_.slot;byte_offset=$_.byteOffset;return_type=$_.return.type;return_width_bits=$_.return.widthBits;return_signed=$_.return.signed;ownership_effects=@($_.ownershipEffects)} })
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw '-Tri02cComAstOnly unexpectedly produced a PE image.' }
    Write-Host "TRI-0.2C C.1 COM semantic binding completed without PE emission: $auditPath"
    Write-Host ("C.1 interfaces={0}; methods={1}; typed symbols={2}; machine-code lowering=0; PE generation=0" -f $script:ComInterfaceMap.Count,$script:ComMethodMap.Count,$orderedComSymbols.Count)
    return
}

if ($script:Tri02cComVtableLoweringEnabled) {
    if ($OutputKind -ne 'Executable' -or $script:Tri02bStructAstOnlyEnabled -or
        $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or
        $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or
        $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-EnableTri02cComVtableLowering is an isolated executable lowering profile and cannot be combined with other compiler qualification modes.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1 -or $script:ComMethodCallRecords.Count -lt 1) {
        throw '-EnableTri02cComVtableLowering requires typed COM parameters and at least one manifest-bound method call.'
    }
    $null=Assert-SharnouComMethodContractRegistry
    $sourceCommitForC2=[string]$env:SHARNOU_EXACT_HEAD_SHA
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){$sourceCommitForC2=[string]$env:EXPECTED_SOURCE_SHA}
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){throw 'C.2 qualification requires a 40-character exact source commit SHA.'}
    if(Test-Path -LiteralPath $script:ComDiagnosticOutputPath){Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force}
    $script:Tri02cComCallsiteRecords=[Collections.Generic.List[object]]::new()
    try {
        $script:Tri02cComOwnershipAnalysis=Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords @($script:ComTypeUsageRecords.ToArray()) -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic=$null
        if($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')){$diagnostic=$_.Exception.Data['SharnouC1ComDiagnostic']}
        if($null -ne $diagnostic){
            $envelope=[pscustomobject][ordered]@{
                schema='sharnou.compiler.tri-0-2c-c2-diagnostics.v1'
                source_commit=$sourceCommitForC2.ToLowerInvariant()
                semantic_gate='PRE_FRAME_ALLOCATION_C2'
                diagnostics=@($diagnostic)
            }
            [IO.File]::WriteAllText($script:ComDiagnosticOutputPath,($envelope|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
        }
        throw
    }
    if($null -eq $script:Tri02cComOwnershipAnalysis -or
       $script:Tri02cComOwnershipAnalysis.sourceCallOwnershipFlowIntegrated -ne $true -or
       $script:Tri02cComOwnershipAnalysis.sourceMapLeaseFlowIntegrated -ne $true) {
        throw 'C.2 pre-emission gate lacks integrated ownership and Map/Unmap lease evidence.'
    }
}

if ($script:Tri02bStructAstOnlyEnabled) {
    if ($OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02bStructAstOnly is an isolated pre-emission audit mode and cannot be combined with other compiler test/runtime profiles.'
    }
    if ($script:NativeStructRefUsageRecords.Count -lt 1) {
        throw '-Tri02bStructAstOnly requires at least one resolved NativeStructRef<T> parameter.'
    }
    if($script:MainContext.NativeStructRequests.Count -gt 0 -or @($script:Functions.Values|Where-Object{$_.Context.NativeStructRequests.Count -gt 0}).Count -gt 0){
        throw 'PRE_EMISSION_B4 remains strictly type-resolution only; NativeStruct<T> stack allocation belongs to B.5.'
    }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') {
        throw 'TRI-0.2B AST-only evidence requires the exact 40-character source commit environment value.'
    }
    $auditPath = $outputFullPath + '.tri02b-struct-ast.json'
    $orderedSymbols = @($script:NativeStructRefUsageRecords.ToArray() | Sort-Object symbol_id)
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2b-native-struct-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        layoutManifestSha256=[string]$script:NativeStructLayoutRegistry.ManifestSha256
        layoutSchemaSha256=[string]$script:NativeStructLayoutRegistry.SchemaSha256
        layoutModuleSha256=(Get-FileHash -LiteralPath $script:Win64StructLayoutsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate='PRE_EMISSION_B4'
        layoutRegistrySchema=[string]$script:NativeStructLayoutRegistry.Schema
        layoutRegistryLayoutCount=[int]$script:NativeStructLayoutRegistry.LayoutCount
        rootTypeCount=[int]$script:NativeStructLayoutRegistry.RootTypes.Count
        nestedTypeCount=[int]$script:NativeStructLayoutRegistry.NestedTypes.Count
        resolvedSymbolCount=$orderedSymbols.Count
        pointerOnlyAbi=$true
        byValueAllowed=$false
        compilerLayoutResolution=$true
        fieldProjectionEnabled=$false
        fieldLoadStoreLowering=$false
        executableImportActivation=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
        symbols=$orderedSymbols
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) {
        throw '-Tri02bStructAstOnly unexpectedly produced a PE image.'
    }
    Write-Host "TRI-0.2B B.4 NativeStructRef semantic binding completed without PE emission: $auditPath"
    Write-Host ("B.4 resolved symbols={0}; layouts={1}; field-load/store lowering=0; PE generation=0" -f $orderedSymbols.Count,$script:NativeStructLayoutRegistry.LayoutCount)
    return
}

Initialize-A4C4ScratchPlanningContracts
$script:FunctionContexts = [System.Collections.Generic.List[object]]::new()
if ($script:OutputKind -eq 'Executable') {
    Initialize-ContextNonvolatileClobbers -Context $script:MainContext -Statements $script:MainStatements.ToArray()
    Set-FrameSize -Context $script:MainContext -BodyStatements $script:MainStatements.ToArray()
    $script:FunctionContexts.Add($script:MainContext)
}
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Initialize-ContextNonvolatileClobbers -Context $functionObject.Context -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    Set-FrameSize -Context $functionObject.Context -BodyStatements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    $script:FunctionContexts.Add($functionObject.Context)
}

$script:C5NativeMemoryBorrowAuditCalls = @()
if ($script:NativeMemoryBorrowCalls.Count -gt 0) {
    $script:C5NativeMemoryBorrowAuditCalls = @(Bind-SharnouNativeMemoryBorrowCalls -Contexts ($script:FunctionContexts.ToArray()))
    if ($script:OutputKind -ne 'Executable' -or $script:A4BCallBoundaryProbeEnabled) {
        $firstCall = $script:NativeMemoryBorrowCalls[0]
        Throw-SourceError -Line $firstCall.Line -Column $firstCall.Column -Message 'C5.3 borrow emission requires executable output and excludes the independent A4-B test IAT profile.'
    }
    $script:C5BorrowImportsActive = $true
} elseif ($C5BorrowAstOnly) {
    throw '-C5BorrowAstOnly requires at least one registered C5 native-memory borrow call.'
}
if ($C5BorrowAstOnly) {
    $script:C5BorrowImportsActive = $false
    $auditPath = $outputFullPath + '.c5-borrow-ast.json'
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'C5 AST-only evidence requires the exact 40-character source commit environment value.' }
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        borrowManifestSha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        c5BaseCommit='a96d11d62ede18d326d9e504ac139ebca8e3c17c'
        semanticGate='PRE_EMISSION'
        astNodeKind='NativeMemoryBorrowCall'
        signatureCount=7
        callCount=$script:C5NativeMemoryBorrowAuditCalls.Count
        executableImportActivation=$false
        probeDllPeEmission=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        calls=@($script:C5NativeMemoryBorrowAuditCalls)
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw 'C5.2 AST-only mode unexpectedly produced a PE image.' }
    Write-Host "C5.2 AST semantic binding completed without PE emission: $auditPath"
    Write-Host ("C5.2 calls={0}; probe DLL PE emission=0; machine-code lowering=0" -f $script:C5NativeMemoryBorrowAuditCalls.Count)
    return
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:C5BorrowCallsiteRecords = [System.Collections.Generic.List[object]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:CodeLabelOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$script:OwnershipBranchEdges = [System.Collections.Generic.List[object]]::new()
$script:LeafCodeRanges = [System.Collections.Generic.List[object]]::new()
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
if ($script:C4RuntimeProbeEnabled) {
    Register-SharnouC4RdataFixtureBundle -Registry $script:C4Registry | Out-Null
}
$script:UniqueLabel = 0

if ($script:OutputKind -eq 'Executable') {
    $context = $script:MainContext
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label '__entry'
    Emit-Prologue -Context $context
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    Emit-ExecutableStartup
    foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0x31,0xC0))
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEntryEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEntryEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0xB8,0x01,0x00,0x00,0x00))
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $context; $script:TempDepth = 0
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # runtime failure returns zero to the host
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
if ($script:C4RuntimeProbeEnabled) {
    # C4 runtime functions are link-unit-owned, not compiler source functions.
    $script:C4AlignmentGapStart = [int]$script:Code.Count
    $script:C4AlignmentGapLength = (16 - ($script:C4AlignmentGapStart % 16)) % 16
    for ($padIndex = 0; $padIndex -lt $script:C4AlignmentGapLength; $padIndex++) {
        $script:Code.Add([byte]0x90)
    }
    $script:C4CodeBaseOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]$script:C4CodeUnit.codeBytes)
}
# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerStart = $script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0,0xC3)) # return DWORD 0
$script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__sharnou_worker'; kind='leaf_callback'; code_start_offset=$workerStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
if ($script:NativeLeafDefinitions.Count -gt 0) {
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
if ($script:OutputKind -eq 'DynamicLibrary' -and @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' }).Count -gt 0) {
    throw 'DynamicLibrary output cannot contain OS-import call fixups in EXPORTED-1; console, file, window, thread, and graphics runtime calls are not allowed.'
}
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataLength = if ($script:OutputKind -eq 'DynamicLibrary') { 0x200 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0x1000 } else { 0x800 }
$idataVirtualSpan = Align-Up -Value $idataLength -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$c4DataBytes = [byte[]]@()
$c4DataVirtualSpan = [UInt32]0
$c4DataRva = [UInt32]0
if ($script:C4RuntimeProbeEnabled) {
    $c4DataBytes = New-SharnouC4WritableDataImage -Layout $script:C4Registry.WritableDataLayout
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image must be exactly 27,044 zero-initialized bytes.' }
    $c4DataVirtualSpan = [UInt32](Align-Up -Value $c4DataBytes.Length -Alignment 0x1000)
    $c4DataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$idataRva = if ($script:C4RuntimeProbeEnabled) {
    [UInt32]([long]$c4DataRva + [long]$c4DataVirtualSpan)
} else {
    [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$edataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$edataBytes = [byte[]]@(); $edataVirtualSpan = [UInt32]0; $exportDirectorySize = [UInt32]0
if ($script:OutputKind -eq 'DynamicLibrary') {
    $exportTargets=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($exported in $exportedFunctions) { $exportTargets.Add([string]$exported.Name,[string]$exported.Label) }
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
    $moduleName = if ($script:C5NativeMemoryProbeEnabled) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }; $moduleNameOffset = $cursor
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
$script:C4CallEdges = [System.Collections.Generic.List[object]]::new()
foreach ($fixup in $script:CodeFixups) {
    $targetRva = [long]0
    $c4Body = $null
    if ($script:C4RuntimeProbeEnabled -and $fixup.Kind -in @('CodeAddress','C4Call')) {
        $c4Symbol = [string]$fixup.Target
        $c4Matches = @($script:C4CodeUnit.bodies | Where-Object { [string]$_.symbol -ceq $c4Symbol })
        if ($c4Matches.Count -eq 1) { $c4Body = $c4Matches[0] }
    }
    $isC4Fixup = $fixup.Kind -in @('WritableData','ReadOnlyData','C4Call') -or
        ($fixup.Kind -eq 'CodeAddress' -and $null -ne $c4Body)
    if ($isC4Fixup) {
        if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) {
            throw "C4-only fixup '$($fixup.Kind)' appeared outside the explicit C4 compiler profile."
        }
        if (-not $contextById.ContainsKey([string]$fixup.OwnerFunctionId)) {
            throw "C4 fixup source is not owned by a compiler function: $($fixup.OwnerFunctionId)."
        }
        $owner = $contextById[[string]$fixup.OwnerFunctionId]
        if ([int]$fixup.DispOffset -lt [int]$owner.CodeStartOffset -or
            ([int]$fixup.DispOffset + 4) -gt [int]$owner.CodeEndOffset) {
            throw "C4 fixup displacement is outside owning function $($owner.FunctionId)."
        }
        switch ($fixup.Kind) {
            'WritableData' {
                $symbol = [string]$fixup.Target.Symbol
                $baseOffset = switch -CaseSensitive ($symbol) {
                    '__c4_probe_frame' { 0 }
                    '__c4_probe_init_state' { 27040 }
                    default { throw "Unknown C4 writable-data symbol '$symbol'." }
                }
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or ($baseOffset + $addend) -ge $c4DataBytes.Length) {
                    throw "C4 writable-data addend escapes .data symbol '$symbol'."
                }
                $targetRva = [long]$c4DataRva + [long]$baseOffset + [long]$addend
            }
            'ReadOnlyData' {
                $symbol = [string]$fixup.Target.Symbol
                if (-not $script:C4Registry.RdataFixtureBundle.Symbols.ContainsKey($symbol)) {
                    throw "Unknown C4 read-only fixture symbol '$symbol'."
                }
                $descriptor = $script:C4Registry.RdataFixtureBundle.Symbols[$symbol]
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or $addend -ge [int]$descriptor.SizeBytes) {
                    throw "C4 read-only fixture addend escapes symbol '$symbol'."
                }
                $targetRva = [long]$dataRva + [long]$descriptor.Offset + [long]$addend
            }
            'CodeAddress' {
                if ($null -eq $c4Body) { throw "C4 CodeAddress target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $targetRva = [long]$textRva + [long]$script:C4CodeBaseOffset + [long]$c4Body.startOffset
            }
            'C4Call' {
                if ($null -eq $c4Body) { throw "C4Call target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $sourceOffset = [int]$fixup.SourceOffset
                if ($sourceOffset -lt [int]$owner.CodeStartOffset -or ($sourceOffset + 5) -gt [int]$owner.CodeEndOffset -or
                    $script:Code[$sourceOffset] -ne 0xE8) {
                    throw "C4Call source at .text+$sourceOffset is not an owned CALL rel32."
                }
                $targetOffset = [int]$script:C4CodeBaseOffset + [int]$c4Body.startOffset
                [void]$script:C4CallEdges.Add([pscustomobject][ordered]@{
                    source_offset=$sourceOffset
                    target_offset=$targetOffset
                    source_function_id=[string]$owner.FunctionId
                    target_symbol=[string]$fixup.Target
                    edge_kind='c4_intrinsic_runtime_call'
                })
                $targetRva = [long]$textRva + [long]$targetOffset
            }
        }
    }
    elseif ($fixup.Kind -eq 'Data') {
        $targetRva = [long]$dataRva + [long]$fixup.Target.Offset
    }
    elseif ($fixup.Kind -eq 'Iat') {
        $targetRva = [long]$idataRva + [long]$fixup.TargetOffset
    }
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
                target_function_id = if ($fixup.Kind -eq 'Call') { [string]$fixup.TargetFunctionId } else { [string]$owner.FunctionId }
                target_label = [string]$fixup.Target
                edge_kind = [string]$fixup.EdgeKind
            })
        }
    }
    else { throw "Unknown code fixup kind: $($fixup.Kind)" }

    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4
    $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
if ($script:C4RuntimeProbeEnabled) {
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image is not the frozen 27,044-byte layout.' }
    if (($script:C4CodeBaseOffset % 16) -ne 0 -or $script:C4CodeBaseOffset -le 0) { throw 'C4 runtime code-unit base is not 16-byte aligned.' }
    $manifestGapStart = if ($script:C4AlignmentGapLength -gt 0) { [int]$script:C4AlignmentGapStart } else { -1 }
    $c4SourceCommit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = [string]$env:GITHUB_SHA }
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = '' }
    $script:C4ProbeManifestPath = $outputFullPath + '.tri02c-c4-probe-manifest.json'
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:C4ProbeManifestPath)) | Out-Null
    $c4LinkedManifest = New-SharnouC4LinkedProbeManifest -Registry $script:C4Registry -CodeBaseOffset $script:C4CodeBaseOffset -FinalTextBytes $codeBytes -AlignmentGapStart $manifestGapStart -AlignmentGapLength $script:C4AlignmentGapLength -SourceCommit $c4SourceCommit -C4CallEdges @($script:C4CallEdges.ToArray())
    [IO.File]::WriteAllText($script:C4ProbeManifestPath,$c4LinkedManifest.Json,[Text.UTF8Encoding]::new($false))
}
$imageEntryRva = [UInt32]0x1000
if ($script:OutputKind -eq 'DynamicLibrary') { $imageEntryRva = [UInt32]([long]0x1000 + [long]$script:CodeLabels['__dllmain']) }
# Relocated pointer used by the linker's relocation/verification self-check: ImageBase + the actual image entrypoint.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([long]0x140000000 + [long]$imageEntryRva))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
$c4DataRawSize = if ($script:C4RuntimeProbeEnabled) { Align-Up -Value $c4DataBytes.Length -Alignment 0x200 } else { 0 }
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new($idataLength)
# DLL images have no OS imports in EXPORTED-1. The historical EXE import map is unchanged.
$descriptorBase = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0x700 }
$importDirectorySize = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0xDC } else { 0xC8 }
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
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') },
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x610; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetCurrentProcess','GetProcessId','GetCurrentProcessId','IsProcessorFeaturePresent') }
 )
if ($script:A4BCallBoundaryProbeEnabled -and $script:C5BorrowImportsActive) { throw 'A4-B probe imports and C5.3 borrow imports cannot share the closed compiler import table.' }
if ($script:A4BCallBoundaryProbeEnabled) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'Sharnou.dll'
        Names = @($script:NativeA4BProbeApiNames)
    }
} elseif ($script:C5BorrowImportsActive) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'SharnouNativeMemoryProbe.dll'
        Names = @($script:NativeMemoryBorrowImportEntries | ForEach-Object { [string]$_.Symbol })
    }
}
$apiNameRvas = @{}
$nameCursor = 0x280
foreach ($set in $importSets) {
    if ($set.Dll -eq 'Sharnou.dll') {
        # Lookup tables occupy 0x500-0x6C8 and descriptors occupy 0x700-0x7DC.
        if ($nameCursor -gt 0x7E0) { throw 'A4-B probe import-name base exceeds its reserved non-overlapping region.' }
        $nameCursor = 0x7E0
    } elseif ($set.Dll -eq 'SharnouNativeMemoryProbe.dll') {
        if ($nameCursor -gt 0x800) { throw 'C5.3 probe import-name base overlaps the closed lookup/descriptor regions.' }
        $nameCursor = 0x800
    }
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
$probeDllNameOffset = [int]0
$c5BorrowDllNameOffset = [int]0
if ($script:A4BCallBoundaryProbeEnabled -and $script:OutputKind -eq 'Executable') {
    $probeDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $probeDllNameOffset -Value 'Sharnou.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('Sharnou.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'A4-B probe import names exceed the expanded test-only .idata payload.' }
} elseif ($script:C5BorrowImportsActive -and $script:OutputKind -eq 'Executable') {
    $c5BorrowDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $c5BorrowDllNameOffset -Value 'SharnouNativeMemoryProbe.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('SharnouNativeMemoryProbe.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'C5.3 closed probe import names exceed .idata storage.' }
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
        'Sharnou.dll' {
            if (-not $script:A4BCallBoundaryProbeEnabled -or $probeDllNameOffset -le 0) { throw 'A4-B probe DLL import is not enabled.' }
            $nameOffset = $probeDllNameOffset
        }
        'SharnouNativeMemoryProbe.dll' {
            if (-not $script:C5BorrowImportsActive -or $c5BorrowDllNameOffset -le 0) { throw 'C5.3 native-memory probe DLL import is not enabled.' }
            if ($set.Names.Count -ne 7 -or (@($set.Names | Sort-Object -CaseSensitive) -join '|') -cne (@($script:NativeMemoryBorrowImportOrder | Sort-Object -CaseSensitive) -join '|')) { throw 'C5.3 probe import list differs from the closed seven-symbol registry.' }
            $nameOffset = $c5BorrowDllNameOffset
        }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetCurrentProcess' = [UInt32]0x178; 'GetProcessId' = [UInt32]0x180; 'GetCurrentProcessId' = [UInt32]0x188; 'IsProcessorFeaturePresent' = [UInt32]0x190
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
$headersSize = 0x400
$textRawPointer = $headersSize
$dataRawPointer = $textRawPointer + $textRawSize
$c4DataRawPointer = if ($script:C4RuntimeProbeEnabled) { $dataRawPointer + $dataRawSize } else { 0 }
$idataRawPointer = if ($script:C4RuntimeProbeEnabled) { $c4DataRawPointer + $c4DataRawSize } else { $dataRawPointer + $dataRawSize }
$relocRawPointer = $idataRawPointer + $idata.Length
$relocRawSize = Align-Up -Value $reloc.Length -Alignment 0x200
$edataRawSize = if ($script:OutputKind -eq 'DynamicLibrary') { Align-Up -Value $edataBytes.Length -Alignment 0x200 } else { 0 }
$edataRawPointer = $relocRawPointer + $relocRawSize
$totalSize = $edataRawPointer + $edataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes
Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes
if ($script:C4RuntimeProbeEnabled) { Set-Bytes -Buffer $image -Offset $c4DataRawPointer -Bytes $c4DataBytes }
Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata
Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
if ($script:OutputKind -eq 'DynamicLibrary') { Set-Bytes -Buffer $image -Offset $edataRawPointer -Bytes $edataBytes }

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
$sectionCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
$fileCharacteristics = if ($script:OutputKind -eq 'DynamicLibrary') { 0x2022 } else { 0x0022 }
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value ([UInt16]$sectionCount); Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value ([UInt16]$fileCharacteristics)
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
$initializedDataRaw = $dataRawSize + $c4DataRawSize + $idata.Length + $relocRawSize + $edataRawSize
$entryPointRva = $imageEntryRva
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value $initializedDataRaw; Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $entryPointRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
# PE32+ stack reserve/commit: reserve 4 MiB while committing only the initial 4 KiB.
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x400000) # SizeOfStackReserve
Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000)   # SizeOfStackCommit
Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000) # SizeOfHeapReserve
Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)   # SizeOfHeapCommit
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
if ($script:OutputKind -eq 'Executable') {
    Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
    Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70))
    Set-U32 -Buffer $image -Offset ($opt + 212) -Value $(if ($script:A4BCallBoundaryProbeEnabled) { 0x1C8 } elseif ($script:C5BorrowImportsActive) { 0x168 } else { 0x130 })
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
$sectionImport = if ($script:C4RuntimeProbeEnabled) { 0x200 } else { 0x1D8 }
if ($script:C4RuntimeProbeEnabled) {
    $sectionWritableData = 0x1D8
    Set-Ascii -Buffer $image -Offset $sectionWritableData -Value '.data'
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 8) -Value $c4DataBytes.Length
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 12) -Value $c4DataRva
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 16) -Value $c4DataRawSize
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 20) -Value $c4DataRawPointer
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 36) -Value 0xC0000040
}
$idataFlags = if ($script:OutputKind -eq 'DynamicLibrary') { [UInt32]0x40000040 } else { [UInt32]3221225536 }
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value $idataFlags
$sectionReloc = if ($script:C4RuntimeProbeEnabled) { 0x228 } else { 0x200 }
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
    if ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -RequireC5ProbeDll }
    elseif ($script:OutputKind -eq 'DynamicLibrary') { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary }
    elseif ($script:C4RuntimeProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -C4ProbeManifestPath $script:C4ProbeManifestPath }
    elseif ($script:A4BCallBoundaryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowA4BProbeImports }
    elseif ($script:C5BorrowImportsActive) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowC5BorrowImports }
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
        slot_count = [int]$context.SlotCount
        temp_slots = [int]$context.TempSlots
        temp_high_water_slots = [int]$context.TempHighWaterSlots
        scratch_position = [int]$context.ScratchPosition
        scratch_demand_bytes = [int]$context.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$context.ScratchAlignedDemandBytes
        scratch_plan = $context.ScratchPlan
        required_local_bytes = [int]$context.RequiredLocalBytes
        sub_allocation_bytes = [int]$context.SubAllocationBytes
        native_buffer_frame_layout = $context.NativeBufferFrameLayout
        native_buffer_local_objects = @($context.NativeBufferLocalObjects.ToArray())
        native_struct_frame_layout = $context.NativeStructFrameLayout
        native_struct_local_objects = @($context.NativeStructLocalObjects.ToArray())
        native_struct_init_events = @($context.NativeStructInitEvents.ToArray())
        native_struct_store_events = @($context.NativeStructStoreEvents.ToArray())
        native_struct_address_events = @($context.NativeStructAddressEvents.ToArray())
        native_buffer_guard_profile = if ($context.NativeBufferLocalObjects.Count -gt 0) { $script:NativeBufferGuardProfile } else { $null }
        native_buffer_guard_events = @($context.NativeBufferGuardEvents.ToArray())
        native_buffer_guard_failure_labels = if ($context.NativeBufferLocalObjects.Count -gt 0) {
            @(
                [pscustomobject]@{ side='leading'; label=[string]$context.NativeBufferGuardLeadingFailureLabel; code_offset=[int]$context.NativeBufferGuardLeadingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code },
                [pscustomobject]@{ side='trailing'; label=[string]$context.NativeBufferGuardTrailingFailureLabel; code_offset=[int]$context.NativeBufferGuardTrailingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code }
            )
        } else { @() }
        native_buffer_guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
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
$ledgerJson = $ledger | ConvertTo-Json -Depth 32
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
    if ($script:C4RuntimeProbeEnabled) {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath -C4ProbeManifestPath $script:C4ProbeManifestPath
    } else {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath
    }
    if (-not (Test-Path -LiteralPath $unwindBinaryPath -PathType Leaf) -or -not (Test-Path -LiteralPath $unwindManifestPath -PathType Leaf)) {
        throw 'UNWIND_INFO encoder did not produce both required sidecars.'
    }

    # NC.3B.3C assigns final image RVAs and integrates the validated records into
    # .pdata/.xdata only after NC.3B.3B has emitted relocation-independent sidecars.
    $peExceptionIntegratorPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3CPeExceptionIntegrate.ps1'))
    $unwindLinkMapPath = $outputFullPath + '.unwind-linkmap.json'
    if (-not (Test-Path -LiteralPath $peExceptionIntegratorPath -PathType Leaf)) { throw "NC.3B.3C PE exception integrator is missing: $peExceptionIntegratorPath" }
    if ($script:C4RuntimeProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
    } elseif ($script:OutputKind -eq 'Executable' -and $script:A4BCallBoundaryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowA4BProbeImports
    } elseif ($script:OutputKind -eq 'Executable' -and $script:C5BorrowImportsActive) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowC5BorrowImports
    } elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -RequireC5ProbeDll
    } else {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit
    }
    if (-not (Test-Path -LiteralPath $unwindLinkMapPath -PathType Leaf)) { throw 'NC.3B.3C integration did not produce its required function link map.' }
} catch {
    foreach ($failedOutput in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath)) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("Linked image rejected because NC.3B.3B metadata encoding failed: {0}" -f $_.Exception.Message)
}
$nativeBufferGuardSidecarPath = $outputFullPath + '.native-buffer-guards.json'
$nativeBufferGuardFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id=[string]$_.FunctionId
        root_scope_id=[int]$_.RootScopeId
        local_objects=@($_.NativeBufferLocalObjects.ToArray())
        events=@($_.NativeBufferGuardEvents.ToArray())
        failure_labels=@(
            [pscustomobject]@{side='leading';label=[string]$_.NativeBufferGuardLeadingFailureLabel;code_offset=[int]$_.NativeBufferGuardLeadingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code},
            [pscustomobject]@{side='trailing';label=[string]$_.NativeBufferGuardTrailingFailureLabel;code_offset=[int]$_.NativeBufferGuardTrailingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code}
        )
    }
})
$nativeBufferGuardRepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferGuardSourcePaths=@(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferGuardSourceHashes=@($nativeBufferGuardSourcePaths|ForEach-Object{
    [pscustomobject][ordered]@{
        path=[IO.Path]::GetRelativePath($nativeBufferGuardRepoRoot,[string]$_).Replace('\','/')
        sha256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferGuardSidecar=[pscustomobject][ordered]@{
    schema='sharnou.compiler.native-buffer-guard-lifecycle.v1'
    contract_version=1
    source_commit=$sourceCommit.ToLowerInvariant()
    output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256=$textDigest
    test_hook_enabled=[bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    profile=$script:NativeBufferGuardProfile
    source_hashes=$nativeBufferGuardSourceHashes
    functions=$nativeBufferGuardFunctions
}
[IO.File]::WriteAllText($nativeBufferGuardSidecarPath,($nativeBufferGuardSidecar|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$nativeBufferGuardSidecarSha=(Get-FileHash -LiteralPath $nativeBufferGuardSidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
$nativeBufferSidecarPath = $outputFullPath + '.native-buffers.json'
$nativeBufferFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id = [string]$_.FunctionId
        slot_count = [int]$_.SlotCount
        temp_slots = [int]$_.TempSlots
        temp_high_water_slots = [int]$_.TempHighWaterSlots
        scratch_position = [int]$_.ScratchPosition
        scratch_demand_bytes = [int]$_.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$_.ScratchAlignedDemandBytes
        scratch_plan = $_.ScratchPlan
        required_local_bytes = [int]$_.RequiredLocalBytes
        sub_allocation_bytes = [int]$_.SubAllocationBytes
        total_stack_delta_bytes = [int]$_.TotalStackDeltaBytes
        frame_layout = $_.NativeBufferFrameLayout
        local_objects = @($_.NativeBufferLocalObjects.ToArray())
    }
})
$nativeBufferRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferSourcePaths = @(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeTypeIdentity.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferLayout.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferObjectModel.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferLocalObject.v1.schema.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferSourceHashes = @($nativeBufferSourcePaths | ForEach-Object {
    [pscustomobject][ordered]@{
        path = [IO.Path]::GetRelativePath($nativeBufferRepoRoot,[string]$_).Replace('\','/')
        sha256 = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferSidecar = [pscustomobject][ordered]@{
    schema = 'sharnou.compiler.native-buffer-frame-integration.v1'
    contract_version = 1
    source_commit = $sourceCommit.ToLowerInvariant()
    image_kind = [string]$script:OutputKind
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256 = $textDigest
    ownership_ledger_sha256 = (Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_binary_sha256 = (Get-FileHash -LiteralPath $unwindBinaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256 = (Get-FileHash -LiteralPath $unwindManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_linkmap_sha256 = (Get-FileHash -LiteralPath $unwindLinkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()
    guard_lifecycle_sidecar_sha256 = $nativeBufferGuardSidecarSha
    guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    policy = [pscustomobject][ordered]@{
        element_types=@('U8','I32'); maximum_buffer_bytes=4096; guard_bytes=16
        frame_limit_bytes=0x100000; descriptor_size_bytes=16; descriptor_pass_by_value=$false
    }
    source_hashes = $nativeBufferSourceHashes
    functions = $nativeBufferFunctions
}
[IO.File]::WriteAllText($nativeBufferSidecarPath,($nativeBufferSidecar | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$c5BorrowCallsiteSidecarPath=$outputFullPath+'.c5-borrow-calls.json'
if($script:C5BorrowImportsActive){
    $contextByFunctionId=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach($context in $script:FunctionContexts){$contextByFunctionId.Add([string]$context.FunctionId,$context)}
    $c5Calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:C5BorrowCallsiteRecords){
        $ownerId=[string]$record.functionId
        if(-not $contextByFunctionId.ContainsKey($ownerId)){throw "C5.3 callsite has no compiler-owned function context: $ownerId"}
        $owner=$contextByFunctionId[$ownerId]
        foreach($offsetPair in @(
            [pscustomobject]@{Name='functionCodeStartOffset';Value=[int]$owner.CodeStartOffset},
            [pscustomobject]@{Name='functionCodeEndOffset';Value=[int]$owner.CodeEndOffset},
            [pscustomobject]@{Name='failureLabelOffset';Value=[int]$owner.FailureLabelOffset}
        )){
            $record | Add-Member -NotePropertyName $offsetPair.Name -NotePropertyValue $offsetPair.Value -Force
        }
        $record | Add-Member -NotePropertyName iatRva -NotePropertyValue ([UInt32]([long]$idataRva+[long]$record.iatOffset)) -Force
        if([int]$record.callInstructionOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.codeEndOffset -gt [int]$owner.CodeEndOffset -or
           [int]$record.failureLabelOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.failureLabelOffset -ge [int]$owner.CodeEndOffset){
            throw "C5.3 emitted callsite or failure edge escapes its owning function: $ownerId"
        }
        $c5Calls.Add($record)
    }
    if($c5Calls.Count -ne $script:NativeMemoryBorrowCalls.Count -or $c5Calls.Count -lt 1){
        throw 'C5.3 emitted callsite count differs from the semantically bound AST call count.'
    }
    $c5ImportRows=@($script:NativeMemoryBorrowImportEntries | ForEach-Object {
        [pscustomobject][ordered]@{
            module=[string]$_.Module
            symbol=[string]$_.Symbol
            alias=[string]$_.Alias
            ordinal=[int]$_.Ordinal
            iat_offset=[int]$_.ImportOffset
            iat_rva=[UInt32]([long]$idataRva+[long]$_.ImportOffset)
            canonical_import_rva=[UInt32]$_.ImportRva
        }
    })
    $c5CallsiteSidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-call-lowering.v1'
        contract_version=1
        source_commit=$sourceCommit.ToLowerInvariant()
        output_kind='Executable'
        machine='AMD64'
        optional_header_magic='PE32+'
        calling_convention='MICROSOFT_X64_UNIFIED'
        borrow_manifest_sha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        text_rva=[UInt32]0x1000
        text_size_bytes=[int]$codeBytes.Length
        text_sha256=$textDigest
        import_directory_rva=[UInt32]([long]$idataRva+[long]$descriptorBase)
        import_directory_size=[int]$importDirectorySize
        iat_directory_rva=[UInt32]([long]$idataRva+[long]0x70)
        iat_directory_size=0x168
        probe_module='SharnouNativeMemoryProbe.dll'
        allowed_probe_symbol_count=7
        import_count=36
        imports=$c5ImportRows
        callsite_count=$c5Calls.Count
        calls=@($c5Calls.ToArray())
        executable_import_activation=$true
        native_probe_runtime_executed=$false
        probe_dll_pe_emitted=$false
        machine_code_lowering=$true
    }
    [IO.File]::WriteAllText($c5BorrowCallsiteSidecarPath,($c5CallsiteSidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $c5BorrowCallsiteSidecarPath) {
    Remove-Item -LiteralPath $c5BorrowCallsiteSidecarPath -Force
}

$tri02cComCallsiteSidecarPath=$outputFullPath+'.tri02c-com-callsites.json'
if($script:Tri02cComVtableLoweringEnabled){
    if($script:Tri02cComCallsiteRecords.Count -ne $script:ComMethodCallRecords.Count -or $script:Tri02cComCallsiteRecords.Count -lt 1){
        throw 'C.2 emitted callsite count does not equal parsed manifest-bound COM call count.'
    }
    $contexts=[Collections.Generic.List[object]]::new()
    $contexts.Add($script:MainContext)
    foreach($fn in $script:Functions.Values){$contexts.Add($fn.Context)}
    $contextById=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($ctx in $contexts){if($null -ne $ctx -and -not $contextById.ContainsKey([string]$ctx.FunctionId)){$contextById.Add([string]$ctx.FunctionId,$ctx)}}
    $calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:Tri02cComCallsiteRecords){
        $fid=[string]$record.function_id
        if(-not $contextById.ContainsKey($fid)){throw "C.2 sidecar cannot resolve owning function '$fid'."}
        $owner=$contextById[$fid]
        $start=[int]$record.sequence_start_offset;$end=[int]$record.sequence_end_offset
        $callStart=[int]$record.call_instruction_offset;$callEnd=[int]$record.call_instruction_end_offset
        $vtableStart=[int]$record.vtable_load_offset
        if($start -lt [int]$owner.CodeStartOffset -or $end -gt [int]$owner.CodeEndOffset -or
           $end -le $start -or $callStart -lt $start -or $callEnd -le $callStart -or
           $callEnd -gt $end -or $vtableStart -lt $start -or $vtableStart -ge $callStart -or $end -gt $codeBytes.Length){
            throw "C.2 sidecar call range violates code/function containment for '$fid'."
        }
        $sequence=[byte[]]::new($end-$start);[Buffer]::BlockCopy($codeBytes,$start,$sequence,0,$sequence.Length)
        $call=[byte[]]::new($callEnd-$callStart);[Buffer]::BlockCopy($codeBytes,$callStart,$call,0,$call.Length)
        $dispatch=[byte[]]::new($callEnd-$vtableStart);[Buffer]::BlockCopy($codeBytes,$vtableStart,$dispatch,0,$dispatch.Length)
        $record|Add-Member -NotePropertyName function_code_start_offset -NotePropertyValue ([int]$owner.CodeStartOffset) -Force
        $record|Add-Member -NotePropertyName function_code_end_offset -NotePropertyValue ([int]$owner.CodeEndOffset) -Force
        $record|Add-Member -NotePropertyName call_instruction_rva -NotePropertyValue ([UInt32](0x1000+$callStart)) -Force
        $record|Add-Member -NotePropertyName vtable_load_rva -NotePropertyValue ([UInt32](0x1000+$vtableStart)) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_hex -NotePropertyValue (([BitConverter]::ToString($call)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $call) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_hex -NotePropertyValue (([BitConverter]::ToString($dispatch)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $dispatch) -Force
        $record|Add-Member -NotePropertyName sequence_bytes_hex -NotePropertyValue (([BitConverter]::ToString($sequence)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName sequence_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $sequence) -Force
        foreach($copy in @($record.out_cell_copybacks)){
            $copyStart=[int]$copy.copyback_start_offset;$copyEnd=[int]$copy.copyback_end_offset
            if($copyStart -lt $start -or $copyEnd -le $copyStart -or $copyEnd -gt $end){throw 'C.2 output-cell copyback escapes its callsite sequence.'}
            $copyBytes=[byte[]]::new($copyEnd-$copyStart);[Buffer]::BlockCopy($codeBytes,$copyStart,$copyBytes,0,$copyBytes.Length)
            $copy|Add-Member -NotePropertyName instruction_bytes_hex -NotePropertyValue (([BitConverter]::ToString($copyBytes)).Replace('-','').ToLowerInvariant()) -Force
            $copy|Add-Member -NotePropertyName instruction_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $copyBytes) -Force
        }
        $calls.Add($record)
    }
    $iids=[Collections.Generic.List[object]]::new()
    foreach($item in $script:DataItems){
        if($item.PSObject.Properties['Kind'] -and [string]$item.Kind -ceq 'RegisteredIID'){
            $iids.Add([pscustomobject][ordered]@{
                key=[string]$item.Value;data_offset=[int]$item.Offset;data_rva=[UInt32]([UInt64]$dataRva+[UInt64]$item.Offset)
                alignment_bytes=16;bytes_hex=([BitConverter]::ToString([byte[]]$item.Bytes)).Replace('-','').ToLowerInvariant()
                sha256=(Get-Tri02cComBytesSha256 -Bytes ([byte[]]$item.Bytes))
            })
        }
    }
    $sidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-com-vtable-callsites.v1'
        contract_version=1;qualification='C2_BOUNDED_WIN64_COM_VTABLE_LOWERING'
        source_commit=$sourceCommit.ToLowerInvariant()
        source_sha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        com_manifest_sha256=[string]$script:Win64ComContractValidation.manifest_sha256
        com_schema_sha256=(Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        abi_module_sha256=(Get-FileHash -LiteralPath $script:Win64AbiModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_kind='Executable';machine='AMD64';optional_header_magic='PE32+'
        text_rva=[UInt32]0x1000;text_size_bytes=[int]$codeBytes.Length;text_sha256=$textDigest
        data_rva=[UInt32]$dataRva;data_size_bytes=[int]$dataBytes.Length
        method_contract_count=[int]$script:ComMethodMap.Count
        parsed_call_count=[int]$script:ComMethodCallRecords.Count;emitted_call_count=$calls.Count
        ownership_analysis=$script:Tri02cComOwnershipAnalysis;registered_iids=$iids.ToArray()
        machine_code_lowering=$true;generated_pe_image=$true;native_runtime_executed=$false
        calls=$calls.ToArray()
    }
    [IO.File]::WriteAllText($tri02cComCallsiteSidecarPath,($sidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $tri02cComCallsiteSidecarPath) {
    Remove-Item -LiteralPath $tri02cComCallsiteSidecarPath -Force
}

$nativeTypeAuditPath = $outputFullPath + '.native-types.json'
$nativeTypeIdentitySummary = @($script:NativeTypeRegistry.Identities.Values | Sort-Object CanonicalType | ForEach-Object {
    [pscustomobject][ordered]@{
        canonical_type = [string]$_.CanonicalType
        kind = [string]$_.Kind
        abi_class = [string]$_.AbiClass
        width_bits = [int]$_.WidthBits
        signed = [bool]$_.Signed
        is_os_handle = [bool]$_.IsOsHandle
        pass_by_value = [bool]$_.PassByValue
        local_only = [bool]$_.LocalOnly
        permitted_access_modes = @($_.PermittedAccessModes)
        memory_descriptors = @($_.MemoryDescriptorVariants | ForEach-Object {
            [pscustomobject][ordered]@{
                name = [string]$_.Name
                access = [string]$_.Access
                capacity_bytes = if ($_.PSObject.Properties['CapacityBytes']) { $_.CapacityBytes } else { $null }
                element_count = if ($_.PSObject.Properties['ElementCount']) { $_.ElementCount } else { $null }
                nullable = $_.Nullable
                provenance = [string]$_.Provenance
                owner = [string]$_.Owner
                lifetime = [string]$_.Lifetime
                borrow = [string]$_.Borrow
            }
        })
    }
})
$nativeSignatureSummary = @($script:NativeTypeRegistry.Signatures.Values | Sort-Object Module,Symbol | ForEach-Object {
    [pscustomobject][ordered]@{
        module = [string]$_.Module
        symbol = [string]$_.Symbol
        alias = [string]$_.Alias
        execution_status = [string]$_.ExecutionStatus
        calling_convention = [string]$_.CallingConvention
        parameters = @($_.Parameters | ForEach-Object {
            [pscustomobject][ordered]@{
                ordinal = [int]$_.Ordinal
                type = [string]$_.Type
                canonical_type = [string]$_.CanonicalType
                abi_class = [string]$_.AbiClass
                width_bits = [int]$_.WidthBits
                signed = [bool]$_.Signed
            }
        })
    }
})
$nativeTypeAudit = [ordered]@{
    schema = 'sharnou.compiler.native-type-audit/1'
    source_commit = $sourceCommit.ToLowerInvariant()
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    memory_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    native_signature_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemorySignatures.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    identities = $nativeTypeIdentitySummary
    signatures = $nativeSignatureSummary
    ast_type_uses = @($script:NativeTypeUsageRecords.ToArray())
}
[IO.File]::WriteAllText($nativeTypeAuditPath,($nativeTypeAudit | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
$outputLabel = if ($script:OutputKind -eq "DynamicLibrary") { "DLL" } else { "executable" }
Write-Host "Created native x64 PE32+ ${outputLabel}: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
if ($script:OutputKind -eq 'DynamicLibrary') { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .edata, .pdata, .xdata; explicit exports; no OS imports.' }
else { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll' }
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
) {
                if(-not $script:Tri02cComVtableLoweringEnabled){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'RegisteredIID local storage is available only in explicit C.2 lowering mode.'}
                Emit-IntegerExpression -Node $Statement.Expression
                Emit-StoreRaxFrame -SlotPosition $slot
            }
            elseif (Test-SharnouNativeStructSourceType -TypeName ([string]$Statement.Type)) {
                if($Statement.Expression.Kind -cne 'NativeStructCreate'){Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeStruct local binding must use its compiler-owned constructor.'}
                # Payload is compiler-owned frame storage and was zeroed on function entry.
            }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
                Emit-NativeBufferPayloadZeroInitialize -Object $bufferObject
                Emit-NativeBufferGuardInitialize -Object $bufferObject
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'String') { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Statement.Type)) { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            elseif ($Statement.Type.StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)) {
                if ($Statement.Expression.Kind -ne 'Call' -or $Statement.Expression.Builtin -cne 'NativeBufferCreate') {
                    Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message 'NativeBuffer code generation requires its compiler-owned constructor expression.'
                }
                $matches = @($script:ActiveContext.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$Statement.SymbolId })
                if ($matches.Count -ne 1) { throw "NativeBuffer object model does not contain exactly one record for source symbol $($Statement.SymbolId)." }
                $bufferObject = $matches[0]
                if ([string]$bufferObject.owner_function_id -cne [string]$script:ActiveContext.FunctionId -or
                    [int]$bufferObject.descriptor_offset -ne $slot -or
                    [string]$bufferObject.canonical_type -cne [string]$Statement.Type) {
                    throw "NativeBuffer descriptor ownership or slot mismatch for '$($Statement.Name)'."
                }
                Emit-LeaRaxFrame -SlotPosition ([int]$bufferObject.payload_offset)
                Emit-StoreRaxFrame -SlotPosition ([int]$bufferObject.descriptor_pointer_offset)
                Emit-StoreImm64Frame -SlotPosition ([int]$bufferObject.descriptor_capacity_offset) -Value ([UInt64]$bufferObject.capacity_bytes)
            }
            else { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message "Unsupported local storage type '$($Statement.Type)'." }
            return
        }
        'Print' {
            if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression }
            else { Emit-PrintString -Node $Statement.Expression }
            Emit-NativeBufferCallCheckpoint -CheckpointKind 'statement:print'
            return
        }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }; Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ScopeId); return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ElseScopeId)
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child }
                Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.ThenScopeId)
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
            Emit-NativeBufferScopeCleanup -ScopeId ([int]$Statement.BodyScopeId)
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
            'C4Intrinsic' { if ([string]$Node.C4IntrinsicId -ceq 'C4I001') { $null = $Registers.Add('RDI') } }
            'StringEqual' { $null = $Registers.Add('RSI'); $null = $Registers.Add('RDI') }
            'MemoryFill' { $null = $Registers.Add('RDI') }
            'AbiTestRbxClobber' { $null = $Registers.Add('RBX') }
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

function Get-A4C4ContractPath {
 param([string]$Requested,[string]$RelativePath,[string]$Label)
 if(-not [string]::IsNullOrWhiteSpace($Requested)){$p=[IO.Path]::GetFullPath($Requested)}else{$p=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot $RelativePath))}
 if(-not(Test-Path -LiteralPath $p -PathType Leaf)){throw "Required $Label is missing: $p"};return $p
}
function Assert-A4C4SortedSet {
 param([string[]]$Actual,[string[]]$Expected,[string]$Context)
 $a=@($Actual|Sort-Object -Unique -CaseSensitive);$e=@($Expected|Sort-Object -Unique -CaseSensitive)
 if(($a -join [char]31) -cne ($e -join [char]31)){$missing=@($e|Where-Object{$_ -notin $a});$extra=@($a|Where-Object{$_ -notin $e});throw "$Context identity mismatch. Missing=[$($missing -join ',')] Extra=[$($extra -join ',')]."}
}
function Initialize-A4C4ScratchPlanningContracts {
 $sp=Get-A4C4ContractPath $NativeScratchContractPath '..\Manifests\NativeScratchContract.v1.json' 'accepted R1.1 scratch contract'
 $tp=Get-A4C4ContractPath $NativeTempContractPath '..\Manifests\NativeTempContract.v1.json' 'R1.2 temporary contract'
 try{$sc=Get-Content -LiteralPath $sp -Raw -Encoding UTF8|ConvertFrom-Json;$tc=Get-Content -LiteralPath $tp -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw "Scratch-planning contract JSON invalid: $($_.Exception.Message)"}
 if([string]$sc.schema -cne 'sharnou.compiler.native-scratch-contract.v1'-or [int]$sc.contract_version -ne 1){throw 'Unsupported accepted NativeScratchContract schema/version.'}
 if([string]$sc.audit.source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$sc.audit.source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeScratchContract does not identify the accepted R1.1 source baseline.'}
 if([int]$sc.audit.frame_limit_bytes -ne 0x100000-or [int]$sc.audit.scratch_base_alignment_bytes -ne 16){throw 'Accepted scratch contract frame/alignment policy changed.'}
 if([int]$sc.maximum_intrinsic_scratch_bytes -ne 4100-or [int]$sc.maximum_aligned_intrinsic_reservation_bytes -ne 4112){throw 'Accepted scratch contract global maximum changed.'}
 if([string]$tc.schema -cne 'sharnou.compiler.native-temp-contract.v1'-or [int]$tc.contract_version -ne 1){throw 'Unsupported NativeTempContract schema/version.'}
 if([string]$tc.source_audit.base_source_commit -cne '59c2d654f81ce5ee3046bf5ae6e53ec622ac7781'-or [string]$tc.source_audit.base_source_git_blob_sha1 -cne 'f481752b79b37406369a868fa2be23422661d2b8'){throw 'NativeTempContract is not pinned to the accepted pre-planner emitter source.'}
 $sm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$si=[Collections.Generic.List[string]]::new()
 foreach($e in @($sc.emitter_cases)+@($sc.special_dispatch)){
  $id=[string]$e.builtin;if([string]::IsNullOrWhiteSpace($id)-or $sm.ContainsKey($id)){throw "Duplicate/empty scratch builtin '$id'."}
  $raw=[long]$e.scratch_byte_extent;$al=[long]$e.aligned_extent_bytes;$exp=[long]0;if($raw -gt 0){$exp=[long](Align-Up -Value ([int]$raw) -Alignment 16)}
  if($raw -lt 0-or $al -lt 0-or $al -ne $exp){throw "Invalid scratch extent for '$id'."}
  $maxEnd=[long]0;$regions=@($e.regions)
  foreach($r in $regions){$st=[long]$r.start_offset_bytes;$en=[long]$r.end_offset_exclusive_bytes;if($st -lt 0-or $en -le $st-or $en -gt $raw){throw "Invalid scratch interval for '$id'."};if($en -gt $maxEnd){$maxEnd=$en}}
  if(($raw -eq 0-and $regions.Count -ne 0)-or ($raw -gt 0-and $maxEnd -ne $raw)){throw "Scratch regions do not match declared extent for '$id'."}
  $sm.Add($id,$e);$si.Add($id)
 }
 Assert-A4C4SortedSet $si.ToArray() @($sc.builtin_registry_identities|ForEach-Object{[string]$_}) 'R1.1 builtin registry'
 $tm=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal);$ti=[Collections.Generic.List[string]]::new()
 foreach($e in @($tc.entries)){
  $id=[string]$e.builtin;$mode=[string]$e.evaluation_mode;$fixed=[long]$e.fixed_high_water_slots
  if([string]::IsNullOrWhiteSpace($id)-or $tm.ContainsKey($id)){throw "Duplicate/empty temp builtin '$id'."}
  if($mode -cnotin @('direct','direct_no_eval','staged','native_import','compile_time')){throw "Unknown temp evaluation mode '$mode' for '$id'."}
  if($fixed -lt 0-or $fixed -gt 1024){throw "Invalid temp high-water for '$id'."}
  if(($mode -ceq 'native_import') -ne ($id -ceq 'NativeImport')){throw "NativeImport temp contract rule invalid for '$id'."}
  if(($mode -ceq 'compile_time') -ne ($id -ceq 'NativeBufferCreate')){throw "NativeBufferCreate temp contract rule invalid for '$id'."}
  if([bool]$e.a4b_probe_extra_slot-and $mode -cne 'native_import'){throw "Only NativeImport may request A4-B extra temp ('$id')."}
  $tm.Add($id,$e);$ti.Add($id)
 }
 Assert-A4C4SortedSet $ti.ToArray() $si.ToArray() 'R1.2 temporary contract versus accepted R1.1 builtin set'
 foreach($id in @($script:Builtins.Values|ForEach-Object{[string]$_.Builtin}|Sort-Object -Unique -CaseSensitive)){if(-not $sm.ContainsKey($id)-or -not $tm.ContainsKey($id)){throw "Registered builtin '$id' has no scratch/temp contract."}}
 $script:A4C4ScratchContractByBuiltin=$sm;$script:A4C4TempContractByBuiltin=$tm
 $script:A4C4ScratchContractSha256=(Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash.ToLowerInvariant()
 $script:A4C4TempContractSha256=(Get-FileHash -LiteralPath $tp -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Add-A4C4ScratchCallSite {
 param([Collections.Generic.List[object]]$Rows,[object]$Node,[string]$Path,[string]$Kind,[string]$Builtin,[string]$Target,[int]$TempNeed,[long]$Raw,[long]$Aligned,[object]$Entry,[string]$SizingMode='none',[object]$LengthConstant=$null)
 $regions=[Collections.Generic.List[object]]::new()
 if($null -ne $Entry){foreach($r in @($Entry.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}}
 $Rows.Add([pscustomobject][ordered]@{ast_path=$Path;call_kind=$Kind;source_file=[string]$Node.File;line=[int]$Node.Line;column=[int]$Node.Column;source_name=[string]$Node.Name;builtin_identity=$Builtin;function_target=$Target;temp_slots_required_from_base=$TempNeed;scratch_byte_extent=[int]$Raw;scratch_aligned_extent_bytes=[int]$Aligned;scratch_sizing_mode=$SizingMode;scratch_length_constant=$LengthConstant;frame_is_separate_for_language_function=[bool]($Kind -ceq 'language_function');regions=@($regions.ToArray())})
}
function Measure-A4C4AstExpressionTempSlots {
 param([object]$Node,[int]$BaseDepth,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 if($null -eq $Node){throw "Null AST expression at $Path."}
 switch -CaseSensitive ([string]$Node.Kind){
  {$_ -in @('Integer','Float','String','Variable','AddressOf','NullPointer','NativeStructCreate','ComOutExpression','RegisteredIIDExpression')}{return 0}
  'Unary'{return [int](Measure-A4C4AstExpressionTempSlots $Node.Operand $BaseDepth $Context ($Path+'.operand') $CallSites)}
  {$_ -in @('Binary','Comparison')}{
   $l=Measure-A4C4AstExpressionTempSlots $Node.Left $BaseDepth $Context ($Path+'.left') $CallSites
   $r=Measure-A4C4AstExpressionTempSlots $Node.Right ($BaseDepth+1) $Context ($Path+'.right') $CallSites
   return [int][Math]::Max([long]$l,[long](1+$r))
  }
  'ComMethodCall'{
   $high=1
   for($i=0;$i -lt @($Node.Arguments).Count;$i++){
    $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i+1) $Context ("$Path.arguments[$i]") $CallSites
    $high=[Math]::Max([int]$high,[int]($i+2))
    $high=[Math]::Max([int]$high,[int]($i+1+$n))
   }
   return [int]$high
  }
  'Call'{
   $builtin=[string]$Node.Builtin;$kind='language_function';$target='';$entry=$null;$high=0;$argc=@($Node.Arguments).Count
   if(-not [string]::IsNullOrEmpty($builtin)){
    if(-not $script:A4C4ScratchContractByBuiltin.ContainsKey($builtin)-or -not $script:A4C4TempContractByBuiltin.ContainsKey($builtin)){throw "Unrecognized/uncontracted builtin '$builtin' at $Path."}
    $entry=$script:A4C4ScratchContractByBuiltin[$builtin];$rule=$script:A4C4TempContractByBuiltin[$builtin]
    $kind=if($builtin -ceq 'NativeImport'){'native_import'}elseif($builtin -ceq 'NativeBufferCreate'){'compile_time_intrinsic'}else{'builtin_intrinsic'}
    $mode=[string]$rule.evaluation_mode
    if($mode -ceq 'compile_time'){
     if($builtin -cne 'NativeBufferCreate'-or $argc -ne 1){throw "Invalid compile-time intrinsic AST '$builtin' at $Path."}
     $c=Get-ConstantValue -Node $Node.Arguments[0];if(-not $c.Known-or $c.Type -cne 'Integer'){throw "NativeBufferCreate capacity is not a compile-time integer at $Path."}
    }elseif($mode -ceq 'direct_no_eval'){
     if($builtin -notin @('NativeBufferGuardCorruptLeading','NativeBufferGuardCorruptTrailing')-or $argc -ne 1-or $Node.Arguments[0].Kind -cne 'Variable'){throw "Invalid direct guard intrinsic AST '$builtin' at $Path."}
    }elseif($mode -ceq 'direct'){
     for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] $BaseDepth $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]$n)}
    }elseif($mode -in @('staged','native_import')){
     for($i=0;$i -lt $argc;$i++){
      $n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites
      $high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))
     }
     if($mode -ceq 'native_import'){
      if($null -eq $Node.Signature-or @($Node.Signature.Parameters).Count -ne $argc){throw "NativeImport '$($Node.Name)' has no matching typed signature at $Path."}
      if($null -ne $Node.PSObject.Properties['AstNodeKind'] -and [string]$Node.AstNodeKind -ceq 'NativeMemoryBorrowCall'){
       $c5Plan=Get-SharnouNativeMemoryBorrowCallPlan -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$Node.NativeMemoryBorrowModule) -Symbol ([string]$Node.NativeMemoryBorrowSymbol)
       if([int]$c5Plan.LogicalParameterCount -ne $argc -or [int]$c5Plan.AbiArgumentCount -lt $argc -or [int]$c5Plan.AbiArgumentCount -gt 6){throw "C5 native borrow call '$($Node.Name)' has an invalid expanded Win64 argument count at $Path."}
       $high=[Math]::Max([int]$high,[int]$c5Plan.AbiArgumentCount)
      }
      if([bool]$rule.a4b_probe_extra_slot-and $script:A4BCallBoundaryProbeEnabled-and $script:OutputKind -eq 'Executable'){$high=[Math]::Max([int]$high,[int]($argc+1))}
     }
    }else{throw "Unsupported temp evaluation mode '$mode' for '$builtin'."}
    $high=[Math]::Max([int]$high,[int]$rule.fixed_high_water_slots)
   }else{
    if(-not $script:Functions.ContainsKey([string]$Node.Name)){throw "Call '$($Node.Name)' is not a known language function at $Path."}
    $callee=$script:Functions[[string]$Node.Name];if(@($callee.Parameters).Count -ne $argc){throw "Language call '$($Node.Name)' argument count mismatch at $Path."}
    $target=[string]$callee.Context.FunctionId;if([string]::IsNullOrEmpty($target)){$target='function:'+ [string]$callee.Index+':'+[string]$callee.Name}
    for($i=0;$i -lt $argc;$i++){$n=Measure-A4C4AstExpressionTempSlots $Node.Arguments[$i] ($BaseDepth+$i) $Context ("$Path.arguments[$i]") $CallSites;$high=[Math]::Max([int]$high,[int]($i+$n));$high=[Math]::Max([int]$high,[int]($i+1))}
   }
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeBufferRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   if($builtin -cne 'NativeBufferCreate'-and $Context.NativeStructRequests.Count -gt 0){$high=[Math]::Max([int]$high,1)}
   $raw=if($null -eq $entry){[long]0}else{[long]$entry.scratch_byte_extent}
   $al=if($null -eq $entry){[long]0}else{[long]$entry.aligned_extent_bytes}
   $entryForCallSite=$entry
   $sizingMode=if($null -eq $entry){'none'}else{'contract'}
   $lengthConstant=$null
   if($builtin -ceq 'MemoryFill'){
    if($argc -ne 2){throw "MemoryFill AST at $Path must have exactly two arguments."}
    if([long]$entry.scratch_byte_extent -ne 4096 -or [long]$entry.aligned_extent_bytes -ne 4096){throw 'MemoryFill scratch contract maximum must remain 4096 bytes.'}
    $lengthValue=Get-ConstantValue -Node $Node.Arguments[0]
    if($lengthValue.Known -and $lengthValue.Type -ceq 'Integer'){
     $requestedLength=[long]$lengthValue.Value
     if($requestedLength -ge 0 -and $requestedLength -le 4096){
      $lengthConstant=[int]$requestedLength
      $raw=$requestedLength
      $al=if($raw -eq 0){[long]0}else{[long](Align-Up -Value ([int]$raw) -Alignment 0x10)}
      $sizingMode='constant_length'
      $regions=[Collections.Generic.List[object]]::new()
      if($raw -gt 0){
       foreach($region in @($entry.regions)){
        $regionStart=[long]$region.start_offset_bytes
        $regionEnd=[Math]::Min([long]$region.end_offset_exclusive_bytes,$raw)
        if($regionStart -lt $regionEnd){
         $regions.Add([pscustomobject][ordered]@{name=[string]$region.name;start_offset_bytes=[int]$regionStart;end_offset_exclusive_bytes=[int]$regionEnd;operation=[string]$region.operation;alignment_bytes=[int]$region.alignment_bytes})
        }
       }
      }
      $entryForCallSite=[pscustomobject]@{regions=@($regions.ToArray())}
     }else{$sizingMode='contract_maximum'}
    }else{$sizingMode='contract_maximum'}
   }
   Add-A4C4ScratchCallSite $CallSites $Node $Path $kind $builtin $target $high $raw $al $entryForCallSite $sizingMode $lengthConstant
   return [int]$high
  }
  default{throw "Unsupported AST expression kind '$($Node.Kind)' at $Path; planner fails closed."}
 }
}
function Measure-A4C4AstStatementsTempSlots {
 param([object[]]$Statements,[object]$Context,[string]$Path,[Collections.Generic.List[object]]$CallSites)
 $high=0
 for($i=0;$i -lt @($Statements).Count;$i++){
  $s=$Statements[$i];$p="$Path.statements[$i]";$need=0
  switch -CaseSensitive ([string]$s.Kind){
   'NativeStructDump'{$need=3}
   {$_ -in @('Let','Assign','Print','Return','ComCallStatement')}{
    if($null -ne $s.Expression){
     if($s.Kind -eq 'Let'-and ([string]$s.Type).StartsWith('NativeBuffer<',[System.StringComparison]::Ordinal)){
      if($s.Expression.Kind -cne 'Call'-or [string]$s.Expression.Builtin -cne 'NativeBufferCreate'){throw "NativeBuffer local at $p is not a compiler-owned constructor AST."}
      $null=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites
     }else{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.expression') $CallSites}
    }
   }
   'NativeStructFieldStore'{$need=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.field_value') $CallSites}
   'NativeStructDump'{$need=3}
   'Block'{$need=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.block') $CallSites}
   'If'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $t=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.then') $CallSites
    $e=Measure-A4C4AstStatementsTempSlots @($s.ElseStatements) $Context ($p+'.else') $CallSites
    $need=[Math]::Max([int]$c,[int]$t);$need=[Math]::Max([int]$need,[int]$e)
   }
   'While'{
    $c=Measure-A4C4AstExpressionTempSlots $s.Expression 0 $Context ($p+'.condition') $CallSites
    $b=Measure-A4C4AstStatementsTempSlots @($s.Statements) $Context ($p+'.body') $CallSites
    $need=[Math]::Max([int]$c,[int]$b)
   }
   default{throw "Unsupported AST statement kind '$($s.Kind)' at $p; planner fails closed."}
  }
  $high=[Math]::Max([int]$high,[int]$need)
 }
 return [int]$high
}
function Measure-FunctionScratchDemand {
 param([Parameter(Mandatory=$true)][object]$Context,[object[]]$BodyStatements,[object]$ReturnExpression=$null)
 $calls=[Collections.Generic.List[object]]::new()
 $temps=Measure-A4C4AstStatementsTempSlots $BodyStatements $Context 'body' $calls
 if($null -ne $ReturnExpression){$r=Measure-A4C4AstExpressionTempSlots $ReturnExpression 0 $Context 'return' $calls;$temps=[Math]::Max([int]$temps,[int]$r)}
 $raw=[long]0;$aligned=[long]0
 foreach($c in $calls){if([long]$c.scratch_byte_extent -gt $raw){$raw=[long]$c.scratch_byte_extent};if([long]$c.scratch_aligned_extent_bytes -gt $aligned){$aligned=[long]$c.scratch_aligned_extent_bytes}}
 if($temps -lt 0-or $temps -gt 1024){throw "AST temp high-water outside supported range: $temps."}
 $scratchPos=[long](0x80+([long]$Context.SlotCount*16)+([long]$temps*16));$scratchEnd=$scratchPos+$aligned
 if($scratchPos -lt 0x80-or $scratchPos -gt 0x100000-or $scratchEnd -gt 0x100000){throw "AST scratch extent exceeds 1 MiB: base=0x$('{0:X}'-f $scratchPos) end=0x$('{0:X}'-f $scratchEnd)."}
 $rows=[Collections.Generic.List[object]]::new()
 foreach($c in $calls){
  $regions=[Collections.Generic.List[object]]::new()
  foreach($r in @($c.regions)){$regions.Add([pscustomobject][ordered]@{name=[string]$r.name;start_offset_bytes=[int]$r.start_offset_bytes;end_offset_exclusive_bytes=[int]$r.end_offset_exclusive_bytes;absolute_start_offset=[long]($scratchPos+[long]$r.start_offset_bytes);absolute_end_offset_exclusive=[long]($scratchPos+[long]$r.end_offset_exclusive_bytes);operation=[string]$r.operation;alignment_bytes=[int]$r.alignment_bytes})}
  $rows.Add([pscustomobject][ordered]@{ast_path=$c.ast_path;call_kind=$c.call_kind;source_file=$c.source_file;line=$c.line;column=$c.column;source_name=$c.source_name;builtin_identity=$c.builtin_identity;function_target=$c.function_target;temp_slots_required_from_base=$c.temp_slots_required_from_base;scratch_byte_extent=$c.scratch_byte_extent;scratch_aligned_extent_bytes=$c.scratch_aligned_extent_bytes;scratch_sizing_mode=$c.scratch_sizing_mode;scratch_length_constant=$c.scratch_length_constant;frame_is_separate_for_language_function=$c.frame_is_separate_for_language_function;regions=@($regions.ToArray())})
 }
 $plan=[pscustomobject][ordered]@{
  schema='sharnou.compiler.ast-scratch-plan.v1';contract_version=1;function_id=[string]$Context.FunctionId;slot_count=[int]$Context.SlotCount
  temp_high_water_slots=[int]$temps;temporary_storage_bytes=[int]($temps*16);scratch_position=[int]$scratchPos
  scratch_byte_demand=[int]$raw;scratch_aligned_demand_bytes=[int]$aligned;scratch_end_offset=[long]$scratchEnd;frame_limit_bytes=0x100000
  native_buffer_storage_separate=$true;outgoing_call_frames_separate=$true;scratch_contract_sha256=$script:A4C4ScratchContractSha256;temporary_contract_sha256=$script:A4C4TempContractSha256
  ast_call_site_count=[int]$rows.Count;ast_call_sites=@($rows.ToArray())
 }
 $json=ConvertTo-Json -InputObject $plan -Depth 80 -Compress;$sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 $plan|Add-Member -NotePropertyName plan_sha256 -NotePropertyValue $digest
 return $plan
}

function Set-FrameSize {
    param([object] $Context, [object[]] $BodyStatements, [object] $ReturnExpression = $null)
    $plan=Measure-FunctionScratchDemand -Context $Context -BodyStatements $BodyStatements -ReturnExpression $ReturnExpression
    $Context.TempSlots=[int]$plan.temp_high_water_slots
    $Context.TempHighWaterSlots=[int]$plan.temp_high_water_slots
    $Context.ScratchPosition=[int]$plan.scratch_position
    $Context.ScratchDemandBytes=[int]$plan.scratch_byte_demand
    $Context.ScratchAlignedDemandBytes=[int]$plan.scratch_aligned_demand_bytes
    $Context.ScratchPlan=$plan
    $scratchEnd=[long]$plan.scratch_end_offset
    if($Context.NativeBufferRequests.Count -gt 0){$baseRequired=[int](Align-Up -Value ([int][Math]::Max([long]0x100,$scratchEnd)) -Alignment 0x10)}
    else{$baseRequired=[int][Math]::Max([long]0xF8,$scratchEnd)}
    $required=$baseRequired
    $Context.NativeBufferFrameLayout = $null
    $Context.NativeBufferLocalObjects.Clear()
    if ($Context.NativeBufferRequests.Count -gt 0) {
        if ($script:OutputKind -ne 'Executable') { throw 'NativeBuffer guard lifecycle v1 is supported only in executable images; DLL/leaf exports are excluded.' }
        $layout = New-SharnouNativeBufferFrameLayout -FunctionId ([string]$Context.FunctionId) -FrameBaseOffset ([long]$baseRequired) -Buffers ($Context.NativeBufferRequests.ToArray())
        $null = Test-SharnouNativeBufferFrameLayout -Layout $layout
        $Context.NativeBufferFrameLayout = $layout
        foreach ($request in $Context.NativeBufferRequests) {
            $object = New-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -SymbolId ([int]$request.symbol_id)
            $null = Test-SharnouNativeBufferLocalObject -Registry $script:NativeTypeRegistry -Layout $layout -Object $object
            $Context.NativeBufferLocalObjects.Add($object)
        }
        $labelOwner = ([string]$Context.FunctionId -replace '[^A-Za-z0-9_]','_')
        $Context.NativeBufferGuardLeadingFailureLabel = '__nb_guard_leading_fail_' + $labelOwner
        $Context.NativeBufferGuardTrailingFailureLabel = '__nb_guard_trailing_fail_' + $labelOwner
        $required = [int][Math]::Max([long]$baseRequired,[long]$layout.frame_end_offset)
    }
    $Context.NativeStructFrameLayout=$null
    $Context.NativeStructLocalObjects.Clear()
    if($Context.NativeStructRequests.Count -gt 0){
        if($script:OutputKind -ne 'Executable'){throw 'TRI-0.2B NativeStruct stack objects are supported only in executable images.'}
        [long]$structCursor=$required
        $structStart=$structCursor
        $structRows=[Collections.Generic.List[object]]::new()
        foreach($request in @($Context.NativeStructRequests.ToArray()|Sort-Object symbol_id)){
            $size=[long]$request.size_bytes
            $alignment=[int]$request.alignment_bytes
            if($size -le 0 -or $size -gt 0x100000 -or $alignment -notin @(4,8)){
                throw "Invalid NativeStruct size/alignment for '$($request.target_struct)'."
            }
            $structCursor=[long](Align-Up -Value ([int]$structCursor) -Alignment $alignment)
            $start=[long]$structCursor
            $end=$start+$size
            if($end -gt 0x100000 -or $end -le $start){throw "NativeStruct '$($request.name)' exceeds the one-megabyte frame limit."}
            $object=[pscustomobject][ordered]@{
                source_symbol_id=[int]$request.symbol_id
                name=[string]$request.name
                target_struct=[string]$request.target_struct
                size_bytes=[int]$size
                alignment_bytes=$alignment
                frame_offset=[int]$start
                frame_end_offset=[int]$end
                frame_displacement=[int]($start-0xF0)
                owner_scope_id=[int]$request.owner_scope_id
                owner_function_id=[string]$request.owner_function_id
                zero_initialize=$true
            }
            if($object.frame_offset % $alignment -ne 0){throw "NativeStruct '$($request.name)' received a misaligned frame offset."}
            if([string]$object.owner_function_id -cne [string]$Context.FunctionId){throw "NativeStruct '$($request.name)' crossed a function frame ownership boundary."}
            $Context.NativeStructLocalObjects.Add($object)
            $structRows.Add($object)
            $structCursor=$end
        }
        $Context.NativeStructFrameLayout=[pscustomobject][ordered]@{
            schema='sharnou.compiler.native-struct-frame-layout.v1'
            function_id=[string]$Context.FunctionId
            frame_base_offset=[long]$structStart
            frame_end_offset=[long]$structCursor
            allocated_bytes=[long]($structCursor-$structStart)
            object_count=$structRows.Count
            objects=@($structRows.ToArray())
            pointer_only_abi=$true
            by_value_allowed=$false
        }
        $required=[int](Align-Up -Value ([int]$structCursor) -Alignment 16)
    }
    $extraPushCount = [int]$Context.SavedNonvolatileRegisters.Count
    $subAllocation = (Align-Up -Value ($required + (8 * $extraPushCount)) -Alignment 0x10) - (8 * $extraPushCount)
    if ($subAllocation -lt $required -or $subAllocation -le 0xF0 -or ($subAllocation % 8) -ne 0) {
        throw "Invalid unwindable stack allocation: required=$required extra_pushes=$extraPushCount allocation=$subAllocation."
    }
    if ($subAllocation -gt 0x100000) { throw "Function or main frame is too large: $subAllocation bytes." }
    if ($required -gt 0x100000) { throw "Function or main frame required-local extent exceeds 1 MiB: $required bytes." }
    $Context.RequiredLocalBytes = $required
    $Context.SubAllocationBytes = [int]$subAllocation
    $Context.FrameSize = [int]$subAllocation
    $Context.TotalStackDeltaBytes = [int](8 * (1 + $extraPushCount) + $subAllocation)
    if (($Context.TotalStackDeltaBytes % 16) -ne 8) { throw 'Windows x64 stack-alignment invariant failed after nonvolatile pushes and local allocation.' }

    if ($Context.NativeBufferLocalObjects.Count -gt 0 -and ([string]::IsNullOrEmpty($Context.NativeBufferGuardLeadingFailureLabel) -or [string]::IsNullOrEmpty($Context.NativeBufferGuardTrailingFailureLabel))) { throw 'NativeBuffer frame has no distinct leading/trailing guard-failure routes.' }
    foreach($object in $Context.NativeStructLocalObjects){
        if([int]$object.frame_end_offset -gt $Context.RequiredLocalBytes -or [int]$object.frame_end_offset -gt $Context.SubAllocationBytes){
            throw "NativeStruct '$($object.name)' escapes the final compiler-owned frame allocation."
        }
    }
}
function Bind-SharnouNativeMemoryBorrowCalls {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][object[]]$Contexts)

    $contextById = [System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach ($context in $Contexts) {
        $id = [string]$context.FunctionId
        if ($contextById.ContainsKey($id)) { throw "Duplicate compiler function context '$id'." }
        $contextById.Add($id,$context)
    }

    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($call in $script:NativeMemoryBorrowCalls) {
        $functionId = [string]$call.FunctionId
        if (-not $contextById.ContainsKey($functionId)) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has no owning compiler frame.'
        }
        $context = $contextById[$functionId]
        $signature = $call.NativeMemoryBorrowSignature
        $parameters = @($signature.SourceParameters)
        $activeScopes = @($call.ActiveLexicalScopeIds | ForEach-Object { [string]$_ })
        if ($activeScopes.Count -eq 0 -or @($call.Arguments).Count -ne $parameters.Count) {
            Throw-SourceError -Line $call.Line -Column $call.Column -Message 'C5 borrow call has incomplete lexical-scope or logical-argument metadata.'
        }

        $validatedArguments = [System.Collections.Generic.List[object]]::new()
        $auditArguments = [System.Collections.Generic.List[object]]::new()
        for ($i=0; $i -lt $parameters.Count; $i++) {
            $parameter = $parameters[$i]
            $argument = $call.Arguments[$i]
            if ($argument.Kind -cne 'Variable' -or [int]$argument.SymbolId -le 0) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow arguments must be direct, compiler-owned variable references.'
            }
            if ([string]$argument.OwnerFunctionId -cne $functionId -or [string]$argument.OwnerScopeId -cnotin $activeScopes) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 borrow argument crosses a function or lexical-scope ownership boundary.'
            }
            if ([string]$argument.Type -cne [string]$parameter.type) {
                Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "C5 logical argument '$($parameter.name)' has the wrong canonical source type."
            }

            $kind = [string]$parameter.kind
            if ($kind -ceq 'native_buffer') {
                $matches = @($context.NativeBufferLocalObjects | Where-Object { [int]$_.source_symbol_id -eq [int]$argument.SymbolId })
                if ($matches.Count -ne 1) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' does not resolve to exactly one C4 compiler-owned local object."
                }
                $object = $matches[0]
                if ([string]$object.owner_function_id -cne $functionId -or
                    [int]$object.owner_scope_id -ne [int]$argument.OwnerScopeId -or
                    [string]$object.owner_scope_id -cnotin $activeScopes -or
                    [string]$object.canonical_type -cne [string]$parameter.type -or
                    [string]$object.element_type -cne [string]$parameter.elementType -or
                    [int]$object.element_width_bytes -ne [int]$parameter.elementWidthBytes -or
                    [string]$object.access -cne [string]$parameter.access -or
                    [string]$object.memory_descriptor_variant_name -cne [string]$parameter.descriptor -or
                    [string]$object.borrow -cne 'synchronous_call' -or
                    [string]$object.lifetime -cne 'lexical_scope' -or
                    [bool]$object.nullable) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "NativeBuffer '$($argument.Name)' violates the registered type, descriptor, access, owner, capacity or lifetime contract."
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativeBufferVariable'
                    type=[string]$object.canonical_type
                    descriptor=[string]$object.memory_descriptor_variant_name
                    elementType=[string]$object.element_type
                    elementWidthBytes=[int]$object.element_width_bytes
                    access=[string]$object.access
                    nullable=$false
                    borrow=[string]$object.borrow
                    lifetime=[string]$object.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=[int]$object.capacity_bytes
                    elementCount=[int]$object.element_count
                    symbolId=[string]$object.source_symbol_id
                    ownerFunctionId=[string]$object.owner_function_id
                    declaredScopeId=[string]$object.owner_scope_id
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance='compiler_local'
                    storageKind='NativeBufferPayload'
                    frameId=[string]$object.frame_id
                    ownerFunctionId=[string]$object.owner_function_id
                    ownerScopeId=[int]$object.owner_scope_id
                    sourceSymbolId=[int]$object.source_symbol_id
                    payloadOffset=[int]$object.payload_offset
                    descriptorOffset=[int]$object.descriptor_offset
                    descriptorPointerOffset=[int]$object.descriptor_pointer_offset
                    descriptorCapacityOffset=[int]$object.descriptor_capacity_offset
                    frameBaseRegister='RBP'
                    frameDisplacement=[int]([int]$object.payload_offset - 0xF0)
                    capacityBytes=[int]$object.capacity_bytes
                    capacitySource='same_native_buffer_local_object'
                }
            }
            elseif ($kind -ceq 'native_pointer') {
                $origin = [string]$argument.Provenance
                if ($origin -notin @('compiler_local','compiler_static_data','borrowed_parameter')) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer argument has no compiler-verified provenance.'
                }
                if ($origin -cne 'compiler_static_data' -and
                    ([string]$argument.PointeeOwnerFunctionId -cne $functionId -or
                     [string]$argument.FrameId -cne $functionId -or
                     [string]$argument.PointeeOwnerScopeId -cnotin $activeScopes)) {
                    Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee escapes its owning function or lexical lifetime.'
                }
                if ($origin -ceq 'compiler_local') {
                    $pointeeOffset = 0x80 + (16 * [int]$argument.PointeeSlot)
                    if ([int]$argument.PointeeSlot -lt 0 -or ($pointeeOffset % [int]$parameter.minimumAlignment) -ne 0) {
                        Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'C5 NativePointer pointee does not meet the registered alignment requirement.'
                    }
                }
                $normalized = [pscustomobject][ordered]@{
                    nodeKind='NativePointerVariable'
                    type=[string]$parameter.type
                    descriptor=[string]$parameter.descriptor
                    elementType=[string]$parameter.elementType
                    elementWidthBytes=[int]$parameter.elementWidthBytes
                    access=[string]$parameter.access
                    nullable=$false
                    borrow=[string]$parameter.borrow
                    lifetime=[string]$parameter.lifetime
                    minimumAlignment=[int]$parameter.minimumAlignment
                    capacityBytes=$null
                    elementCount=$null
                    symbolId=[string]$argument.SymbolId
                    ownerFunctionId=$functionId
                    declaredScopeId=[string]$argument.OwnerScopeId
                }
                $dataPointer = [pscustomobject][ordered]@{
                    provenance=$origin
                    storageKind=if ($origin -ceq 'compiler_static_data') { 'StaticReadOnlyData' } else { 'NativePointerPointee' }
                    pointerVariableSymbolId=[int]$argument.SymbolId
                    pointerVariableSlot=[int]$argument.Slot
                    pointerVariableOwnerScopeId=[int]$argument.OwnerScopeId
                    pointeeSymbolId=[int]$argument.PointeeSymbolId
                    pointeeOwnerScopeId=[int]$argument.PointeeOwnerScopeId
                    pointeeOwnerFunctionId=[string]$argument.PointeeOwnerFunctionId
                    pointeeFrameId=[string]$argument.FrameId
                    pointeeSlot=[int]$argument.PointeeSlot
                    minimumAlignment=[int]$parameter.minimumAlignment
                }
            }
            else {
                Throw-SourceError -Line $call.Line -Column $call.Column -Message "C5 registry contains unsupported source parameter kind '$kind'."
            }

            $validatedArguments.Add($normalized)
            $auditArguments.Add([pscustomobject][ordered]@{
                astNodeKind='NativeMemoryBorrowArg'
                argumentOrdinal=$i
                sourceAstNodeKind=[string]$argument.Kind
                sourceParameter=[string]$parameter.name
                sourceSymbol=[string]$argument.Name
                sourceSymbolId=[int]$argument.SymbolId
                kind=$kind
                type=[string]$normalized.type
                descriptor=[string]$normalized.descriptor
                access=[string]$normalized.access
                elementType=[string]$normalized.elementType
                elementWidthBytes=[int]$normalized.elementWidthBytes
                minimumAlignment=[int]$normalized.minimumAlignment
                nullable=$false
                borrow=[string]$normalized.borrow
                lifetime=[string]$normalized.lifetime
                capacityBytes=$normalized.capacityBytes
                elementCount=$normalized.elementCount
                ownerFunctionId=[string]$normalized.ownerFunctionId
                declaredScopeId=[string]$normalized.declaredScopeId
                dataPointer=$dataPointer
            })
        }

        $null = Assert-SharnouNativeMemoryBorrowAstArguments -Registry $script:NativeMemoryBorrowRegistry -Module ([string]$call.NativeMemoryBorrowModule) -Symbol ([string]$call.NativeMemoryBorrowSymbol) -AstArguments ($validatedArguments.ToArray()) -CallSiteContext ([pscustomobject]@{
            ownerFunctionId=$functionId
            activeLexicalScopeIds=@($activeScopes)
        })
        $call | Add-Member -NotePropertyName NativeMemoryBorrowArguments -NotePropertyValue ($auditArguments.ToArray())
        $records.Add([pscustomobject][ordered]@{
            astNodeKind='NativeMemoryBorrowCall'
            module=[string]$call.NativeMemoryBorrowModule
            symbol=[string]$call.NativeMemoryBorrowSymbol
            alias=[string]$call.NativeMemoryBorrowAlias
            functionId=$functionId
            sourceFile=[string]$call.File
            line=[int]$call.Line
            column=[int]$call.Column
            activeLexicalScopeIds=@($activeScopes)
            logicalArgumentCount=$validatedArguments.Count
            arguments=@($auditArguments.ToArray())
            returnContract=$signature.ReturnContract
            executionStatus='C5_AST_BOUND_NO_EMISSION'
        })
    }
    return $records.ToArray()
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
            } elseif (Test-SharnouNativePointerSourceType -TypeName ([string]$Function.Parameters[$i].Type) -or (Test-SharnouNativeStructRefSourceType -TypeName ([string]$Function.Parameters[$i].Type))) {
                # HANDLE and NativePointer<T> are full-width Win64 pointer-class values.
                # Never home these through the 32-bit integer argument registers.
                switch ($registerIndex) {
                    0 { Emit-StoreRcx64Frame -SlotPosition $slotPosition }
                    1 { Emit-StoreRdx64Frame -SlotPosition $slotPosition }
                    2 { Emit-StoreR8Frame -SlotPosition $slotPosition }
                    3 { Emit-StoreR9Frame -SlotPosition $slotPosition }
                    default { throw 'Native pointer/handle parameter exceeds Windows x64 argument registers.' }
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
    $expectedCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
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
foreach ($stalePath in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), ($outputFullPath + '.native-types.json'), ($outputFullPath + '.nc3b3a.json'), ($outputFullPath + '.unwindinfo.bin'), ($outputFullPath + '.unwindinfo.json'), ($outputFullPath + '.unwind-linkmap.json'), ($outputFullPath + '.native-buffers.json'), ($outputFullPath + '.native-buffer-guards.json'), ($outputFullPath + '.c5-borrow-ast.json'), ($outputFullPath + '.c5-borrow-calls.json'), ($outputFullPath + '.tri02b-struct-ast.json'))) {
    if (Test-Path -LiteralPath $stalePath) { Remove-Item -LiteralPath $stalePath -Force }
}

$script:OutputKind = $OutputKind
$script:EnableInternalAbiTestIntrinsics = [bool]$EnableInternalAbiTestIntrinsics
$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:NativeTypeRegistry = Read-SharnouNativeTypeIdentityRegistry -RepositoryRoot ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))
$script:NativeTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:NativeStructLayoutManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11StructLayouts.v1.json'))
$script:NativeStructLayoutSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11StructLayouts.v1.schema.json'))
$script:NativeStructLayoutRegistry = Read-SharnouWin64StructLayoutRegistry -ManifestPath $script:NativeStructLayoutManifestPath -SchemaPath $script:NativeStructLayoutSchemaPath
$script:NativeStructRefUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:Win64ComManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64D3D11ComContracts.v1.json'))
$script:Win64ComSchemaPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\Win64D3D11ComContracts.v1.schema.json'))
$script:Win64ComContractValidation = Test-SharnouWin64ComContract -ManifestPath $script:Win64ComManifestPath -SchemaPath $script:Win64ComSchemaPath
if ($script:Win64ComContractValidation.result -cne 'PASS_TRI_0_2A_COM_CONTRACT' -or $script:Win64ComContractValidation.interface_count -ne 16 -or $script:Win64ComContractValidation.method_count -ne 26) { throw 'TRI-0.2C requires the frozen 16-interface / 26-method TRI-0.2A contract.' }
$script:Win64ComManifest = Get-Content -LiteralPath $script:Win64ComManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
$script:ComInterfaceMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$script:ComMethodMap = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
foreach ($comInterface in @($script:Win64ComManifest.interfaces)) { $script:ComInterfaceMap.Add([string]$comInterface.name,$comInterface) }
foreach ($comMethod in @($script:Win64ComManifest.methods)) { $script:ComMethodMap.Add([string]$comMethod.contractId,$comMethod) }
$script:ComTypeUsageRecords = [System.Collections.Generic.List[object]]::new()
$script:ComMethodCallRecords = [System.Collections.Generic.List[object]]::new()
$script:ComExpressionRecords = [System.Collections.Generic.List[object]]::new()
. (Join-Path $PSScriptRoot 'SharnouC1ComMethodSyntax.ps1')
. (Join-Path $PSScriptRoot 'SharnouC1ComOwnership.ps1')
$script:ComDiagnosticOutputPath = $outputFullPath + '.tri02c-com-diagnostics.json'
if (Test-Path -LiteralPath $script:ComDiagnosticOutputPath) { Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force }
$script:C4CodeUnit = $null
$script:C4Registry = $null
$script:C4PolicyPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbePolicy.v1.json'))
$script:C4FramePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Tri02cComRuntimeProbeFrame.v4_1.json'))
if ($script:C4RuntimeProbeEnabled) {
    foreach ($requiredC4Path in @($script:C4PolicyPath,$script:C4FramePath,$script:Win64ComManifestPath)) {
        if (-not (Test-Path -LiteralPath $requiredC4Path -PathType Leaf)) { throw "Required C4 runtime-probe contract input is missing: $requiredC4Path" }
    }
    $c4DispatcherModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4ComDispatcher.ps1'))
    $c4IntrinsicsModule = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'SharnouC4Intrinsics.ps1'))
    if (-not (Test-Path -LiteralPath $c4DispatcherModule -PathType Leaf) -or -not (Test-Path -LiteralPath $c4IntrinsicsModule -PathType Leaf)) {
        throw 'C4 runtime-probe producer modules are incomplete.'
    }
    . $c4DispatcherModule
    . $c4IntrinsicsModule
    $script:C4Policy = Get-Content -LiteralPath $script:C4PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4Frame = Get-Content -LiteralPath $script:C4FramePath -Raw -Encoding UTF8 | ConvertFrom-Json -Depth 64
    $script:C4CodeUnit = New-SharnouC4RuntimeProbeCodeUnit -PolicyPath $script:C4PolicyPath -FrameManifestPath $script:C4FramePath -ComContractsPath $script:Win64ComManifestPath
    $script:C4Registry = New-SharnouC4IntrinsicRegistry -Policy $script:C4Policy -Frame $script:C4Frame -Contracts $script:Win64ComManifest -CodeUnit $script:C4CodeUnit
}
$script:NativeMemoryBorrowManifestPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemoryBorrowSignatures.v1.json'))
$script:NativeMemoryBorrowRegistry = Read-SharnouNativeMemoryBorrowManifest -Path $script:NativeMemoryBorrowManifestPath
foreach ($borrowSignature in $script:NativeMemoryBorrowRegistry.Signatures.Values) {
    $borrowAlias = [string]$borrowSignature.Alias
    if ([string]::IsNullOrWhiteSpace($borrowAlias) -or $script:NativeMemoryBorrowAliases.ContainsKey($borrowAlias)) { throw "C5 native-memory borrow registry contains an empty or duplicate alias '$borrowAlias'." }
    $script:NativeMemoryBorrowAliases.Add($borrowAlias,$borrowSignature)
}
# The C5 validator imports its shared ABI dependency inside its own manifest-loader
# scope. Restore Stage0's direct Win64 ABI command exports for the main parser/emitter.
Import-Module -Name $script:Win64AbiModulePath -Force -ErrorAction Stop
$script:NativeMemoryBorrowImportOrder = @('SharnouProbeReadU8Span','SharnouProbeWriteU8Span','SharnouProbeTransformI32Span','SharnouProbeCopyU8Pair','SharnouProbeMergeThreeBuffers','SharnouProbeReadU8Single','SharnouProbeReadWriteI32Single')
for ($borrowImportIndex=0; $borrowImportIndex -lt $script:NativeMemoryBorrowImportOrder.Count; $borrowImportIndex++) {
    $borrowImportSymbol=[string]$script:NativeMemoryBorrowImportOrder[$borrowImportIndex]
    $borrowImportSignature=Resolve-SharnouNativeMemoryBorrowSignature -Registry $script:NativeMemoryBorrowRegistry -Module 'SharnouNativeMemoryProbe.dll' -Symbol $borrowImportSymbol
    $borrowImportOffset=[int](0x1A0+($borrowImportIndex*8))
    $borrowImportEntry=[pscustomobject][ordered]@{Module=[string]$borrowImportSignature.Module;Symbol=$borrowImportSymbol;Alias=[string]$borrowImportSignature.Alias;ImportOffset=$borrowImportOffset;ImportRva=[UInt32](0x3000+$borrowImportOffset);Ordinal=$borrowImportIndex}
    $script:NativeMemoryBorrowImportEntries.Add($borrowImportEntry)
    $script:NativeMemoryBorrowImportBySymbol.Add($borrowImportSymbol,$borrowImportEntry)
}
$script:NativeAbiManifest = Load-SharnouNativeAbiManifest
$script:NativeImports = $script:NativeAbiManifest.Imports
foreach ($borrowAlias in $script:NativeMemoryBorrowAliases.Keys) {
    if (@($script:NativeImports.Values | Where-Object { [string]$_.Alias -ceq [string]$borrowAlias }).Count -gt 0) { throw "C5 borrow alias '$borrowAlias' collides with the NativeImport registry." }
}
$script:NativeA4BProbeApiNames = @()
if ($script:A4BCallBoundaryProbeEnabled -and $OutputKind -eq 'Executable') {
    for ($probeArity = 0; $probeArity -le 16; $probeArity++) {
        $probeName = "SharnouProbeArity$probeArity"
        $probeAlias = "sh_a4b_probe_arity$probeArity"
        $probeTypes = @()
        for ($probeArgument = 0; $probeArgument -lt $probeArity; $probeArgument++) { $probeTypes += 'DWORD' }
        $probeIatOffset = [UInt32](0x1A0 + ($probeArity * 8))
        $probeSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeName -ParameterTypeNames $probeTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
        $probeEntry = [pscustomobject]@{
            Module = 'Sharnou.dll'
            Name = $probeName
            Alias = $probeAlias
            Signature = $probeSignature
            ManifestEntry = $null
        }
        $script:NativeImports.Add('Sharnou.dll!' + $probeName, $probeEntry)
        $script:NativeA4BProbeApiNames += $probeName
    }

    # Explicit opt-in mixed-width test import: HANDLE values must remain 64-bit,
    # including when they occupy caller stack slots beyond the four argument registers.
    $probeMixedName = 'SharnouProbeMixed'
    $probeMixedAlias = 'sh_a4b_probe_mixed'
    $probeMixedTypes = @('HANDLE','DWORD','DWORD','DWORD','HANDLE','DWORD')
    $probeMixedIatOffset = [UInt32]0x228
    $probeMixedSignature = New-CompilerNativeSignature -Module 'Sharnou.dll' -Name $probeMixedName -ParameterTypeNames $probeMixedTypes -ReturnTypeName 'DWORD' -ImportRva ([UInt32](0x3000 + $probeMixedIatOffset)) -Manifest $script:NativeAbiManifest.Manifest
    $probeMixedEntry = [pscustomobject]@{
        Module = 'Sharnou.dll'
        Name = $probeMixedName
        Alias = $probeMixedAlias
        Signature = $probeMixedSignature
        ManifestEntry = $null
    }
    $script:NativeImports.Add('Sharnou.dll!' + $probeMixedName, $probeMixedEntry)
    $script:NativeA4BProbeApiNames += $probeMixedName
}
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_is_null'; Builtin = 'StringIsNull'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8'; Builtin = 'SpanReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_read_u8_at'; Builtin = 'SpanReadByteAt'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_span_write_u8'; Builtin = 'SpanWriteByte'; ParameterTypes = @('String', 'Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_read_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'read_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_u8_write_only'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<U8>'; BufferElementType = 'U8'; BufferAccess = 'write_only' },
    [pscustomobject]@{ Name = 'sh_native_buffer_i32_read_write'; Builtin = 'NativeBufferCreate'; ParameterTypes = @('Integer'); ReturnType = 'NativeBuffer<I32>'; BufferElementType = 'I32'; BufferAccess = 'read_write' }
)
if ($EnableInternalAbiTestIntrinsics) {
    $builtinDefinitions += [pscustomobject]@{
        Name = 'sh_abi_test_rbx_clobber'
        Builtin = 'AbiTestRbxClobber'
        ParameterTypes = @()
        ReturnType = 'Integer'
    }
}
if ($EnableNativeBufferGuardTestIntrinsics) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_leading'; Builtin='NativeBufferGuardCorruptLeading'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' },
        [pscustomobject]@{ Name='sh_test_native_buffer_corrupt_trailing'; Builtin='NativeBufferGuardCorruptTrailing'; ParameterTypes=@('NativeBuffer'); ReturnType='Integer' }
    )
}
if ($script:C4RuntimeProbeEnabled) {
    $builtinDefinitions += @(
        [pscustomobject]@{ Name='c4_probe_init_frame'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I001'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_view'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I002'; ParameterTypes=@(); ReturnType='ComRef<T>' },
        [pscustomobject]@{ Name='c4_probe_set_hresult_mode'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I003'; ParameterTypes=@(); ReturnType='Void' },
        [pscustomobject]@{ Name='c4_probe_fixture_ptr'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I004'; ParameterTypes=@('Integer'); ReturnType='NativeBufferDataRef<U8>' },
        [pscustomobject]@{ Name='c4_probe_trace_header'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I005'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_TRACE_HEADER_V1>' },
        [pscustomobject]@{ Name='c4_probe_diag_counters'; Builtin='C4Intrinsic'; C4IntrinsicId='C4I006'; ParameterTypes=@(); ReturnType='NativeStructRef<C4_DIAG_COUNTERS_V1>' }
    )
}
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }
foreach($nativeEntry in $script:NativeImports.Values){
    $nativeSignature=$nativeEntry.Signature
    $nativeTypes=@($nativeSignature.Parameters|ForEach-Object{[string]$_.Type})
    if($script:Builtins.ContainsKey([string]$nativeEntry.Alias)){throw "Native alias conflicts with existing builtin: $($nativeEntry.Alias)"}
    $script:Builtins.Add([string]$nativeEntry.Alias,[pscustomobject]@{Name=[string]$nativeEntry.Alias;Builtin='NativeImport';ParameterTypes=$nativeTypes;ReturnType=[string]$nativeSignature.ReturnType;Signature=$nativeSignature})
}
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }
$exportedFunctions = @($script:Functions.Values | Where-Object { $_.Exported })
if ($script:OutputKind -eq 'Executable' -and ($exportedFunctions.Count -gt 0 -or $script:NativeSehPersonalityEnabled)) {
    Throw-SourceError -Line 1 -Column 1 -Message 'Dynamic-library exports and the native SEH personality profile require -OutputKind DynamicLibrary.'
}
if ($script:OutputKind -eq 'DynamicLibrary') {
    if ($script:C5NativeMemoryProbeEnabled) {
        if ($exportedFunctions.Count -ne 0 -or $script:C5NativeMemoryProbeDefinitions.Count -ne 7) {
            throw 'C5.4 requires exactly seven compiler-owned native exports and forbids additional language exports.'
        }
        $privateFunctions = @($script:Functions.Values | Where-Object { -not $_.Exported })
        if ($privateFunctions.Count -lt 1) { throw 'C5.4 DLL source must retain at least one private Sharnou function for the compiler-owned unwind pipeline.' }
    } elseif ($exportedFunctions.Count -eq 0) {
        throw 'DynamicLibrary output requires at least one explicit export fn declaration; the native leaf profile does not replace the owned language-function baseline.'
    }
    if ($script:NativeSehPersonalityEnabled) {
        $reservedNativeNames=@('SharnouSehPersonality','SharnouSehAbiProbe','SharnouSehStackProbe')
        foreach ($reservedName in $reservedNativeNames) {
            if ($script:Functions.ContainsKey($reservedName)) { throw "Function symbol '$reservedName' is reserved for the NC.3B.4C.1 native SEH leaf profile." }
        }
    }
    foreach ($exported in $exportedFunctions) {
        $script:SourceDisplay = $exported.ModulePath
        if ($exported.Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,127}$') { Throw-SourceError -Line 1 -Column 1 -Message ("Export name '{0}' is not a valid ASCII identifier." -f $exported.Name) }
        if ($exported.Parameters.Count -ne 2 -or $exported.Parameters[0].Type -ne 'String' -or $exported.Parameters[1].Type -ne 'String') { Throw-SourceError -Line 1 -Column 1 -Message ("Export '{0}' must use exactly two String parameters for the four-slot Win64 pointer/length ABI." -f $exported.Name) }
    }
}

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; FunctionId = 'entry:__entry'; RuntimeFailureLabel = '__entry_runtime_fail'; SlotCount = 0; TempSlots = 0; TempHighWaterSlots = 0; ScratchDemandBytes = 0; ScratchAlignedDemandBytes = 0; ScratchPlan = $null; ScratchPosition = 0; FrameSize = 0; SubAllocationBytes = 0; RequiredLocalBytes = 0; TotalStackDeltaBytes = 0; SavedNonvolatileRegisters = [string[]]@(); PrologueOperations = [System.Collections.Generic.List[object]]::new(); NativeBufferRequests=[System.Collections.Generic.List[object]]::new(); NativeBufferFrameLayout=$null; NativeBufferLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeBufferGuardEvents=[System.Collections.Generic.List[object]]::new(); NativeStructRequests=[System.Collections.Generic.List[object]]::new(); NativeStructFrameLayout=$null; NativeStructLocalObjects=[System.Collections.Generic.List[object]]::new(); NativeStructInitEvents=[System.Collections.Generic.List[object]]::new(); NativeStructStoreEvents=[System.Collections.Generic.List[object]]::new(); NativeStructAddressEvents=[System.Collections.Generic.List[object]]::new(); NativeStructActiveUnionArms=[System.Collections.Generic.Dictionary[string,string]]::new([System.StringComparer]::Ordinal); RootScopeId=-1; NativeBufferGuardLeadingFailureLabel=''; NativeBufferGuardTrailingFailureLabel=''; NativeBufferGuardLeadingFailureOffset=-1; NativeBufferGuardTrailingFailureOffset=-1; CodeStartOffset = -1; EntryInitializationStartOffset = -1; EntryInitializationEndOffset = -1; PrologueEndOffset = -1; NormalEpilogueStartOffset = -1; NormalEpilogueEndOffset = -1; FailureLabelOffset = -1; FailureEpilogueStartOffset = -1; FailureEpilogueEndOffset = -1; CodeEndOffset = -1; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
$script:MainContext.RootScopeId = Get-CurrentLexicalScopeId
foreach ($module in $script:Modules) { Parse-Module -Module $module }

if ($script:Tri02cComAstOnlyEnabled) {
    if ($script:Tri02bStructAstOnlyEnabled -or $OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02cComAstOnly is an isolated pre-emission mode and cannot be combined with other compiler profiles.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1) { throw '-Tri02cComAstOnly requires at least one registered COM type parameter.' }
    $hasNativeStructAllocations = $script:MainContext.NativeStructRequests.Count -gt 0
    foreach ($functionRecord in $script:Functions.Values) {
        if ($functionRecord.Context.NativeStructRequests.Count -gt 0) { $hasNativeStructAllocations = $true }
    }
    if ($hasNativeStructAllocations) { throw 'PRE_EMISSION_C1 does not allocate NativeStruct<T> locals or emit code.' }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'TRI-0.2C AST audit requires the exact 40-character source commit.' }
    $auditPath = $outputFullPath + '.tri02c-com-ast.json'
    $orderedComSymbols = @($script:ComTypeUsageRecords.ToArray() | Sort-Object symbol_id)
    $resolvedMethodContractCount = Assert-SharnouComMethodContractRegistry
    $orderedComMethodCalls = @($script:ComMethodCallRecords.ToArray())
    $orderedComExpressions = @($script:ComExpressionRecords.ToArray())
    $diagnosticPath = $script:ComDiagnosticOutputPath
    if (Test-Path -LiteralPath $diagnosticPath) { Remove-Item -LiteralPath $diagnosticPath -Force }
    try {
        $ownershipAnalysis = Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords $orderedComSymbols -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic = $null
        if ($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')) {
            $diagnostic = $_.Exception.Data['SharnouC1ComDiagnostic']
        }
        if ($null -ne $diagnostic) {
            $diagnosticEnvelope = [pscustomobject][ordered]@{
                schema = 'sharnou.compiler.tri-0-2c-c1-diagnostics.v1'
                sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
                semanticGate = 'PRE_EMISSION_C1'
                diagnostics = @($diagnostic)
            }
            [IO.File]::WriteAllText($diagnosticPath,($diagnosticEnvelope | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
        }
        throw
    }

    $audit = [pscustomobject][ordered]@{
        schema = 'sharnou.compiler.tri-0-2c-com-ast.v1'
        contractVersion = 1
        sourceCommit = $sourceCommitForAudit.ToLowerInvariant()
        sourcePath = [IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256 = (Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate = 'PRE_EMISSION_C1'
        comManifestSha256 = [string]$script:Win64ComContractValidation.manifest_sha256
        comSchemaSha256 = (Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        comContractsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComContractsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        comSemanticsModuleSha256 = (Get-FileHash -LiteralPath $script:Win64ComSemanticsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        interfaceCount = $script:ComInterfaceMap.Count
        methodContractCount = $script:ComMethodMap.Count
        resolvedComSymbolCount = $orderedComSymbols.Count
        registeredInterfaceIdentity = $true
        inheritedIUnknownResolution = $true
        typeIdentityDisjointness = $true
        comRefInitialState = 'borrowed'
        comOutCellBytes = 8
        comOutCellAlignmentBytes = 8
        comOutRequiredInitialValue = 'null'
        borrowedComRefReleasable = $false
        ownershipLedgerAvailable = $true
        methodContractResolverComplete = $true
        methodContractResolutionCount = $resolvedMethodContractCount
        resolvedComMethodCallCount = $orderedComMethodCalls.Count
        comMethodCalls = $orderedComMethodCalls
        comExpressions = $orderedComExpressions
        sourceCallOwnershipFlowIntegrated = [bool]$ownershipAnalysis.sourceCallOwnershipFlowIntegrated
        sourceMapLeaseFlowIntegrated = [bool]$ownershipAnalysis.sourceMapLeaseFlowIntegrated
        ownershipAnalysis = $ownershipAnalysis
        nativeStructRegistrySchema = [string]$script:NativeStructLayoutRegistry.Schema
        nativeStructLayoutCount = [int]$script:NativeStructLayoutRegistry.LayoutCount
        nativeStructManifestSha256 = [string]$script:NativeStructLayoutRegistry.ManifestSha256
        executableImportActivation = $false
        machineCodeLowering = $false
        generatedPeImage = $false
        nativeRuntimeExecuted = $false
        symbols = $orderedComSymbols
        registeredInterfaces = @($script:Win64ComManifest.interfaces | ForEach-Object { [pscustomobject]@{name=$_.name;iid=$_.iid;parent=$_.parent;inherited_slot_count=$_.inheritedSlotCount;total_slot_count=$_.totalSlotCount} })
        methodContracts = @($script:Win64ComManifest.methods | ForEach-Object { [pscustomobject]@{contract_id=$_.contractId;interface=$_.interface;slot=$_.slot;byte_offset=$_.byteOffset;return_type=$_.return.type;return_width_bits=$_.return.widthBits;return_signed=$_.return.signed;ownership_effects=@($_.ownershipEffects)} })
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw '-Tri02cComAstOnly unexpectedly produced a PE image.' }
    Write-Host "TRI-0.2C C.1 COM semantic binding completed without PE emission: $auditPath"
    Write-Host ("C.1 interfaces={0}; methods={1}; typed symbols={2}; machine-code lowering=0; PE generation=0" -f $script:ComInterfaceMap.Count,$script:ComMethodMap.Count,$orderedComSymbols.Count)
    return
}

if ($script:Tri02cComVtableLoweringEnabled) {
    if ($OutputKind -ne 'Executable' -or $script:Tri02bStructAstOnlyEnabled -or
        $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or
        $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or
        $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-EnableTri02cComVtableLowering is an isolated executable lowering profile and cannot be combined with other compiler qualification modes.'
    }
    if ($script:ComTypeUsageRecords.Count -lt 1 -or $script:ComMethodCallRecords.Count -lt 1) {
        throw '-EnableTri02cComVtableLowering requires typed COM parameters and at least one manifest-bound method call.'
    }
    $null=Assert-SharnouComMethodContractRegistry
    $sourceCommitForC2=[string]$env:SHARNOU_EXACT_HEAD_SHA
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){$sourceCommitForC2=[string]$env:EXPECTED_SOURCE_SHA}
    if($sourceCommitForC2 -notmatch '^[a-fA-F0-9]{40}$'){throw 'C.2 qualification requires a 40-character exact source commit SHA.'}
    if(Test-Path -LiteralPath $script:ComDiagnosticOutputPath){Remove-Item -LiteralPath $script:ComDiagnosticOutputPath -Force}
    $script:Tri02cComCallsiteRecords=[Collections.Generic.List[object]]::new()
    try {
        $script:Tri02cComOwnershipAnalysis=Invoke-SharnouC1ComOwnershipAnalysis -FunctionRecords @($script:Functions.Values) -SymbolRecords @($script:ComTypeUsageRecords.ToArray()) -MainContext $script:MainContext -MainStatements @($script:MainStatements.ToArray())
    } catch {
        $diagnostic=$null
        if($null -ne $_.Exception.Data -and $_.Exception.Data.Contains('SharnouC1ComDiagnostic')){$diagnostic=$_.Exception.Data['SharnouC1ComDiagnostic']}
        if($null -ne $diagnostic){
            $envelope=[pscustomobject][ordered]@{
                schema='sharnou.compiler.tri-0-2c-c2-diagnostics.v1'
                source_commit=$sourceCommitForC2.ToLowerInvariant()
                semantic_gate='PRE_FRAME_ALLOCATION_C2'
                diagnostics=@($diagnostic)
            }
            [IO.File]::WriteAllText($script:ComDiagnosticOutputPath,($envelope|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
        }
        throw
    }
    if($null -eq $script:Tri02cComOwnershipAnalysis -or
       $script:Tri02cComOwnershipAnalysis.sourceCallOwnershipFlowIntegrated -ne $true -or
       $script:Tri02cComOwnershipAnalysis.sourceMapLeaseFlowIntegrated -ne $true) {
        throw 'C.2 pre-emission gate lacks integrated ownership and Map/Unmap lease evidence.'
    }
}

if ($script:Tri02bStructAstOnlyEnabled) {
    if ($OutputKind -ne 'Executable' -or $EnableNativeSehPersonality -or $EnableA4BCallBoundaryProbe -or $EnableNativeBufferGuardTestIntrinsics -or $C5BorrowAstOnly -or $EnableC5NativeMemoryProbe -or $EnableInternalAbiTestIntrinsics) {
        throw '-Tri02bStructAstOnly is an isolated pre-emission audit mode and cannot be combined with other compiler test/runtime profiles.'
    }
    if ($script:NativeStructRefUsageRecords.Count -lt 1) {
        throw '-Tri02bStructAstOnly requires at least one resolved NativeStructRef<T> parameter.'
    }
    if($script:MainContext.NativeStructRequests.Count -gt 0 -or @($script:Functions.Values|Where-Object{$_.Context.NativeStructRequests.Count -gt 0}).Count -gt 0){
        throw 'PRE_EMISSION_B4 remains strictly type-resolution only; NativeStruct<T> stack allocation belongs to B.5.'
    }
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') {
        throw 'TRI-0.2B AST-only evidence requires the exact 40-character source commit environment value.'
    }
    $auditPath = $outputFullPath + '.tri02b-struct-ast.json'
    $orderedSymbols = @($script:NativeStructRefUsageRecords.ToArray() | Sort-Object symbol_id)
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2b-native-struct-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        layoutManifestSha256=[string]$script:NativeStructLayoutRegistry.ManifestSha256
        layoutSchemaSha256=[string]$script:NativeStructLayoutRegistry.SchemaSha256
        layoutModuleSha256=(Get-FileHash -LiteralPath $script:Win64StructLayoutsModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        semanticGate='PRE_EMISSION_B4'
        layoutRegistrySchema=[string]$script:NativeStructLayoutRegistry.Schema
        layoutRegistryLayoutCount=[int]$script:NativeStructLayoutRegistry.LayoutCount
        rootTypeCount=[int]$script:NativeStructLayoutRegistry.RootTypes.Count
        nestedTypeCount=[int]$script:NativeStructLayoutRegistry.NestedTypes.Count
        resolvedSymbolCount=$orderedSymbols.Count
        pointerOnlyAbi=$true
        byValueAllowed=$false
        compilerLayoutResolution=$true
        fieldProjectionEnabled=$false
        fieldLoadStoreLowering=$false
        executableImportActivation=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
        symbols=$orderedSymbols
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) {
        throw '-Tri02bStructAstOnly unexpectedly produced a PE image.'
    }
    Write-Host "TRI-0.2B B.4 NativeStructRef semantic binding completed without PE emission: $auditPath"
    Write-Host ("B.4 resolved symbols={0}; layouts={1}; field-load/store lowering=0; PE generation=0" -f $orderedSymbols.Count,$script:NativeStructLayoutRegistry.LayoutCount)
    return
}

Initialize-A4C4ScratchPlanningContracts
$script:FunctionContexts = [System.Collections.Generic.List[object]]::new()
if ($script:OutputKind -eq 'Executable') {
    Initialize-ContextNonvolatileClobbers -Context $script:MainContext -Statements $script:MainStatements.ToArray()
    Set-FrameSize -Context $script:MainContext -BodyStatements $script:MainStatements.ToArray()
    $script:FunctionContexts.Add($script:MainContext)
}
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Initialize-ContextNonvolatileClobbers -Context $functionObject.Context -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    Set-FrameSize -Context $functionObject.Context -BodyStatements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression
    $script:FunctionContexts.Add($functionObject.Context)
}

$script:C5NativeMemoryBorrowAuditCalls = @()
if ($script:NativeMemoryBorrowCalls.Count -gt 0) {
    $script:C5NativeMemoryBorrowAuditCalls = @(Bind-SharnouNativeMemoryBorrowCalls -Contexts ($script:FunctionContexts.ToArray()))
    if ($script:OutputKind -ne 'Executable' -or $script:A4BCallBoundaryProbeEnabled) {
        $firstCall = $script:NativeMemoryBorrowCalls[0]
        Throw-SourceError -Line $firstCall.Line -Column $firstCall.Column -Message 'C5.3 borrow emission requires executable output and excludes the independent A4-B test IAT profile.'
    }
    $script:C5BorrowImportsActive = $true
} elseif ($C5BorrowAstOnly) {
    throw '-C5BorrowAstOnly requires at least one registered C5 native-memory borrow call.'
}
if ($C5BorrowAstOnly) {
    $script:C5BorrowImportsActive = $false
    $auditPath = $outputFullPath + '.c5-borrow-ast.json'
    $sourceCommitForAudit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { $sourceCommitForAudit = [string]$env:EXPECTED_SOURCE_SHA }
    if ($sourceCommitForAudit -notmatch '^[a-fA-F0-9]{40}$') { throw 'C5 AST-only evidence requires the exact 40-character source commit environment value.' }
    $audit = [pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-ast.v1'
        contractVersion=1
        sourceCommit=$sourceCommitForAudit.ToLowerInvariant()
        sourcePath=[IO.Path]::GetFullPath($sourceFullPath)
        sourceSha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        borrowManifestSha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        c5BaseCommit='a96d11d62ede18d326d9e504ac139ebca8e3c17c'
        semanticGate='PRE_EMISSION'
        astNodeKind='NativeMemoryBorrowCall'
        signatureCount=7
        callCount=$script:C5NativeMemoryBorrowAuditCalls.Count
        executableImportActivation=$false
        probeDllPeEmission=$false
        machineCodeLowering=$false
        generatedPeImage=$false
        calls=@($script:C5NativeMemoryBorrowAuditCalls)
    }
    [IO.File]::WriteAllText($auditPath,($audit | ConvertTo-Json -Depth 48),[Text.UTF8Encoding]::new($false))
    if (Test-Path -LiteralPath $outputFullPath -PathType Leaf) { throw 'C5.2 AST-only mode unexpectedly produced a PE image.' }
    Write-Host "C5.2 AST semantic binding completed without PE emission: $auditPath"
    Write-Host ("C5.2 calls={0}; probe DLL PE emission=0; machine-code lowering=0" -f $script:C5NativeMemoryBorrowAuditCalls.Count)
    return
}
$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:C5BorrowCallsiteRecords = [System.Collections.Generic.List[object]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:CodeLabelOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$script:OwnershipBranchEdges = [System.Collections.Generic.List[object]]::new()
$script:LeafCodeRanges = [System.Collections.Generic.List[object]]::new()
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
if ($script:C4RuntimeProbeEnabled) {
    Register-SharnouC4RdataFixtureBundle -Registry $script:C4Registry | Out-Null
}
$script:UniqueLabel = 0

if ($script:OutputKind -eq 'Executable') {
    $context = $script:MainContext
    $context.CodeStartOffset = $script:Code.Count
    $script:ActiveContext = $context
    Mark-CodeLabel -Label '__entry'
    Emit-Prologue -Context $context
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    Emit-ExecutableStartup
    foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC9,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0x31,0xC0))
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEntryEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEntryEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0xB9,0x01,0x00,0x00,0x00,0x48,0x83,0xEC,0x20)); Emit-CallIat -TargetRva ([UInt32]0x3080); Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20,0xCC,0xB8,0x01,0x00,0x00,0x00))
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
    Emit-NativeBufferDescriptorReset -Context $context
    Emit-NativeStructZeroInitialize -Context $context
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $context; $script:TempDepth = 0
    Emit-NativeBufferScopeCleanup -ScopeId ([int]$context.RootScopeId)
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    $context.NormalEpilogueStartOffset = $script:Code.Count
    $normalEpilogue = Emit-Epilogue
    $context.NormalEpilogueEndOffset = $normalEpilogue.EndOffset
    $context.FailureLabelOffset = $script:Code.Count
    Mark-CodeLabel -Label $context.RuntimeFailureLabel
    Emit-NativeBufferVerifyAllActive
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0)) # runtime failure returns zero to the host
    $guardFailureSkip = New-UniqueLabel -Prefix 'nb_guard_failure_epilogue'
    Emit-Jump -Label $guardFailureSkip
    Emit-NativeBufferGuardFailureStubs -Context $context
    Mark-CodeLabel -Label $guardFailureSkip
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
if ($script:C4RuntimeProbeEnabled) {
    # C4 runtime functions are link-unit-owned, not compiler source functions.
    $script:C4AlignmentGapStart = [int]$script:Code.Count
    $script:C4AlignmentGapLength = (16 - ($script:C4AlignmentGapStart % 16)) % 16
    for ($padIndex = 0; $padIndex -lt $script:C4AlignmentGapLength; $padIndex++) {
        $script:Code.Add([byte]0x90)
    }
    $script:C4CodeBaseOffset = [int]$script:Code.Count
    $script:Code.AddRange([byte[]]$script:C4CodeUnit.codeBytes)
}
# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerStart = $script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0,0xC3)) # return DWORD 0
$script:LeafCodeRanges.Add([pscustomobject]@{ symbol='__sharnou_worker'; kind='leaf_callback'; code_start_offset=$workerStart; code_end_offset=$script:Code.Count; required_properties=@('no_call','no_stack_adjustment','no_nonvolatile_clobber') })
if ($script:NativeLeafDefinitions.Count -gt 0) {
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
if ($script:OutputKind -eq 'DynamicLibrary' -and @($script:CodeFixups | Where-Object { $_.Kind -eq 'Iat' }).Count -gt 0) {
    throw 'DynamicLibrary output cannot contain OS-import call fixups in EXPORTED-1; console, file, window, thread, and graphics runtime calls are not allowed.'
}
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataLength = if ($script:OutputKind -eq 'DynamicLibrary') { 0x200 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0x1000 } else { 0x800 }
$idataVirtualSpan = Align-Up -Value $idataLength -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$c4DataBytes = [byte[]]@()
$c4DataVirtualSpan = [UInt32]0
$c4DataRva = [UInt32]0
if ($script:C4RuntimeProbeEnabled) {
    $c4DataBytes = New-SharnouC4WritableDataImage -Layout $script:C4Registry.WritableDataLayout
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image must be exactly 27,044 zero-initialized bytes.' }
    $c4DataVirtualSpan = [UInt32](Align-Up -Value $c4DataBytes.Length -Alignment 0x1000)
    $c4DataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$idataRva = if ($script:C4RuntimeProbeEnabled) {
    [UInt32]([long]$c4DataRva + [long]$c4DataVirtualSpan)
} else {
    [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
}
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$edataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$edataBytes = [byte[]]@(); $edataVirtualSpan = [UInt32]0; $exportDirectorySize = [UInt32]0
if ($script:OutputKind -eq 'DynamicLibrary') {
    $exportTargets=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($exported in $exportedFunctions) { $exportTargets.Add([string]$exported.Name,[string]$exported.Label) }
    foreach ($leafDefinition in $script:NativeLeafDefinitions) {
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
    $moduleName = if ($script:C5NativeMemoryProbeEnabled) { 'SharnouNativeMemoryProbe.dll' } else { 'Sharnou.dll' }; $moduleNameOffset = $cursor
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
$script:C4CallEdges = [System.Collections.Generic.List[object]]::new()
foreach ($fixup in $script:CodeFixups) {
    $targetRva = [long]0
    $c4Body = $null
    if ($script:C4RuntimeProbeEnabled -and $fixup.Kind -in @('CodeAddress','C4Call')) {
        $c4Symbol = [string]$fixup.Target
        $c4Matches = @($script:C4CodeUnit.bodies | Where-Object { [string]$_.symbol -ceq $c4Symbol })
        if ($c4Matches.Count -eq 1) { $c4Body = $c4Matches[0] }
    }
    $isC4Fixup = $fixup.Kind -in @('WritableData','ReadOnlyData','C4Call') -or
        ($fixup.Kind -eq 'CodeAddress' -and $null -ne $c4Body)
    if ($isC4Fixup) {
        if (-not $script:C4RuntimeProbeEnabled -or $null -eq $script:C4Registry) {
            throw "C4-only fixup '$($fixup.Kind)' appeared outside the explicit C4 compiler profile."
        }
        if (-not $contextById.ContainsKey([string]$fixup.OwnerFunctionId)) {
            throw "C4 fixup source is not owned by a compiler function: $($fixup.OwnerFunctionId)."
        }
        $owner = $contextById[[string]$fixup.OwnerFunctionId]
        if ([int]$fixup.DispOffset -lt [int]$owner.CodeStartOffset -or
            ([int]$fixup.DispOffset + 4) -gt [int]$owner.CodeEndOffset) {
            throw "C4 fixup displacement is outside owning function $($owner.FunctionId)."
        }
        switch ($fixup.Kind) {
            'WritableData' {
                $symbol = [string]$fixup.Target.Symbol
                $baseOffset = switch -CaseSensitive ($symbol) {
                    '__c4_probe_frame' { 0 }
                    '__c4_probe_init_state' { 27040 }
                    default { throw "Unknown C4 writable-data symbol '$symbol'." }
                }
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or ($baseOffset + $addend) -ge $c4DataBytes.Length) {
                    throw "C4 writable-data addend escapes .data symbol '$symbol'."
                }
                $targetRva = [long]$c4DataRva + [long]$baseOffset + [long]$addend
            }
            'ReadOnlyData' {
                $symbol = [string]$fixup.Target.Symbol
                if (-not $script:C4Registry.RdataFixtureBundle.Symbols.ContainsKey($symbol)) {
                    throw "Unknown C4 read-only fixture symbol '$symbol'."
                }
                $descriptor = $script:C4Registry.RdataFixtureBundle.Symbols[$symbol]
                $addend = [int]$fixup.Target.Offset
                if ($addend -lt 0 -or $addend -ge [int]$descriptor.SizeBytes) {
                    throw "C4 read-only fixture addend escapes symbol '$symbol'."
                }
                $targetRva = [long]$dataRva + [long]$descriptor.Offset + [long]$addend
            }
            'CodeAddress' {
                if ($null -eq $c4Body) { throw "C4 CodeAddress target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $targetRva = [long]$textRva + [long]$script:C4CodeBaseOffset + [long]$c4Body.startOffset
            }
            'C4Call' {
                if ($null -eq $c4Body) { throw "C4Call target '$($fixup.Target)' is not one of the 136 runtime bodies." }
                $sourceOffset = [int]$fixup.SourceOffset
                if ($sourceOffset -lt [int]$owner.CodeStartOffset -or ($sourceOffset + 5) -gt [int]$owner.CodeEndOffset -or
                    $script:Code[$sourceOffset] -ne 0xE8) {
                    throw "C4Call source at .text+$sourceOffset is not an owned CALL rel32."
                }
                $targetOffset = [int]$script:C4CodeBaseOffset + [int]$c4Body.startOffset
                [void]$script:C4CallEdges.Add([pscustomobject][ordered]@{
                    source_offset=$sourceOffset
                    target_offset=$targetOffset
                    source_function_id=[string]$owner.FunctionId
                    target_symbol=[string]$fixup.Target
                    edge_kind='c4_intrinsic_runtime_call'
                })
                $targetRva = [long]$textRva + [long]$targetOffset
            }
        }
    }
    elseif ($fixup.Kind -eq 'Data') {
        $targetRva = [long]$dataRva + [long]$fixup.Target.Offset
    }
    elseif ($fixup.Kind -eq 'Iat') {
        $targetRva = [long]$idataRva + [long]$fixup.TargetOffset
    }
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
                target_function_id = if ($fixup.Kind -eq 'Call') { [string]$fixup.TargetFunctionId } else { [string]$owner.FunctionId }
                target_label = [string]$fixup.Target
                edge_kind = [string]$fixup.EdgeKind
            })
        }
    }
    else { throw "Unknown code fixup kind: $($fixup.Kind)" }

    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4
    $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
if ($script:C4RuntimeProbeEnabled) {
    if ($c4DataBytes.Length -ne 27044) { throw 'C4 writable .data image is not the frozen 27,044-byte layout.' }
    if (($script:C4CodeBaseOffset % 16) -ne 0 -or $script:C4CodeBaseOffset -le 0) { throw 'C4 runtime code-unit base is not 16-byte aligned.' }
    $manifestGapStart = if ($script:C4AlignmentGapLength -gt 0) { [int]$script:C4AlignmentGapStart } else { -1 }
    $c4SourceCommit = [string]$env:SHARNOU_EXACT_HEAD_SHA
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = [string]$env:GITHUB_SHA }
    if ($c4SourceCommit -notmatch '^[a-fA-F0-9]{40}$') { $c4SourceCommit = '' }
    $script:C4ProbeManifestPath = $outputFullPath + '.tri02c-c4-probe-manifest.json'
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:C4ProbeManifestPath)) | Out-Null
    $c4LinkedManifest = New-SharnouC4LinkedProbeManifest -Registry $script:C4Registry -CodeBaseOffset $script:C4CodeBaseOffset -FinalTextBytes $codeBytes -AlignmentGapStart $manifestGapStart -AlignmentGapLength $script:C4AlignmentGapLength -SourceCommit $c4SourceCommit -C4CallEdges @($script:C4CallEdges.ToArray())
    [IO.File]::WriteAllText($script:C4ProbeManifestPath,$c4LinkedManifest.Json,[Text.UTF8Encoding]::new($false))
}
$imageEntryRva = [UInt32]0x1000
if ($script:OutputKind -eq 'DynamicLibrary') { $imageEntryRva = [UInt32]([long]0x1000 + [long]$script:CodeLabels['__dllmain']) }
# Relocated pointer used by the linker's relocation/verification self-check: ImageBase + the actual image entrypoint.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([long]0x140000000 + [long]$imageEntryRva))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
$c4DataRawSize = if ($script:C4RuntimeProbeEnabled) { Align-Up -Value $c4DataBytes.Length -Alignment 0x200 } else { 0 }
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new($idataLength)
# DLL images have no OS imports in EXPORTED-1. The historical EXE import map is unchanged.
$descriptorBase = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } else { 0x700 }
$importDirectorySize = if ($script:OutputKind -eq 'DynamicLibrary') { 0 } elseif ($script:A4BCallBoundaryProbeEnabled -or $script:C5BorrowImportsActive) { 0xDC } else { 0xC8 }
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
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') },
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x610; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetCurrentProcess','GetProcessId','GetCurrentProcessId','IsProcessorFeaturePresent') }
 )
if ($script:A4BCallBoundaryProbeEnabled -and $script:C5BorrowImportsActive) { throw 'A4-B probe imports and C5.3 borrow imports cannot share the closed compiler import table.' }
if ($script:A4BCallBoundaryProbeEnabled) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'Sharnou.dll'
        Names = @($script:NativeA4BProbeApiNames)
    }
} elseif ($script:C5BorrowImportsActive) {
    $importSets += [pscustomobject]@{
        Descriptor = 0xB4
        Lookup = 0x640
        Iat = 0x1A0
        Dll = 'SharnouNativeMemoryProbe.dll'
        Names = @($script:NativeMemoryBorrowImportEntries | ForEach-Object { [string]$_.Symbol })
    }
}
$apiNameRvas = @{}
$nameCursor = 0x280
foreach ($set in $importSets) {
    if ($set.Dll -eq 'Sharnou.dll') {
        # Lookup tables occupy 0x500-0x6C8 and descriptors occupy 0x700-0x7DC.
        if ($nameCursor -gt 0x7E0) { throw 'A4-B probe import-name base exceeds its reserved non-overlapping region.' }
        $nameCursor = 0x7E0
    } elseif ($set.Dll -eq 'SharnouNativeMemoryProbe.dll') {
        if ($nameCursor -gt 0x800) { throw 'C5.3 probe import-name base overlaps the closed lookup/descriptor regions.' }
        $nameCursor = 0x800
    }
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
$probeDllNameOffset = [int]0
$c5BorrowDllNameOffset = [int]0
if ($script:A4BCallBoundaryProbeEnabled -and $script:OutputKind -eq 'Executable') {
    $probeDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $probeDllNameOffset -Value 'Sharnou.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('Sharnou.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'A4-B probe import names exceed the expanded test-only .idata payload.' }
} elseif ($script:C5BorrowImportsActive -and $script:OutputKind -eq 'Executable') {
    $c5BorrowDllNameOffset = $nameCursor
    Set-AsciiZ -Buffer $idata -Offset $c5BorrowDllNameOffset -Value 'SharnouNativeMemoryProbe.dll'
    $nameCursor += [Text.Encoding]::ASCII.GetByteCount('SharnouNativeMemoryProbe.dll') + 1
    if ($nameCursor -gt $idata.Length) { throw 'C5.3 closed probe import names exceed .idata storage.' }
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
        'Sharnou.dll' {
            if (-not $script:A4BCallBoundaryProbeEnabled -or $probeDllNameOffset -le 0) { throw 'A4-B probe DLL import is not enabled.' }
            $nameOffset = $probeDllNameOffset
        }
        'SharnouNativeMemoryProbe.dll' {
            if (-not $script:C5BorrowImportsActive -or $c5BorrowDllNameOffset -le 0) { throw 'C5.3 native-memory probe DLL import is not enabled.' }
            if ($set.Names.Count -ne 7 -or (@($set.Names | Sort-Object -CaseSensitive) -join '|') -cne (@($script:NativeMemoryBorrowImportOrder | Sort-Object -CaseSensitive) -join '|')) { throw 'C5.3 probe import list differs from the closed seven-symbol registry.' }
            $nameOffset = $c5BorrowDllNameOffset
        }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetCurrentProcess' = [UInt32]0x178; 'GetProcessId' = [UInt32]0x180; 'GetCurrentProcessId' = [UInt32]0x188; 'IsProcessorFeaturePresent' = [UInt32]0x190
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
$headersSize = 0x400
$textRawPointer = $headersSize
$dataRawPointer = $textRawPointer + $textRawSize
$c4DataRawPointer = if ($script:C4RuntimeProbeEnabled) { $dataRawPointer + $dataRawSize } else { 0 }
$idataRawPointer = if ($script:C4RuntimeProbeEnabled) { $c4DataRawPointer + $c4DataRawSize } else { $dataRawPointer + $dataRawSize }
$relocRawPointer = $idataRawPointer + $idata.Length
$relocRawSize = Align-Up -Value $reloc.Length -Alignment 0x200
$edataRawSize = if ($script:OutputKind -eq 'DynamicLibrary') { Align-Up -Value $edataBytes.Length -Alignment 0x200 } else { 0 }
$edataRawPointer = $relocRawPointer + $relocRawSize
$totalSize = $edataRawPointer + $edataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes
Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes
if ($script:C4RuntimeProbeEnabled) { Set-Bytes -Buffer $image -Offset $c4DataRawPointer -Bytes $c4DataBytes }
Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata
Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
if ($script:OutputKind -eq 'DynamicLibrary') { Set-Bytes -Buffer $image -Offset $edataRawPointer -Bytes $edataBytes }

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
$sectionCount = if ($script:OutputKind -eq 'DynamicLibrary') { 5 } elseif ($script:C4RuntimeProbeEnabled) { 5 } else { 4 }
$fileCharacteristics = if ($script:OutputKind -eq 'DynamicLibrary') { 0x2022 } else { 0x0022 }
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value ([UInt16]$sectionCount); Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value ([UInt16]$fileCharacteristics)
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
$initializedDataRaw = $dataRawSize + $c4DataRawSize + $idata.Length + $relocRawSize + $edataRawSize
$entryPointRva = $imageEntryRva
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value $initializedDataRaw; Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $entryPointRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
# PE32+ stack reserve/commit: reserve 4 MiB while committing only the initial 4 KiB.
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x400000) # SizeOfStackReserve
Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000)   # SizeOfStackCommit
Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000) # SizeOfHeapReserve
Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)   # SizeOfHeapCommit
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
if ($script:OutputKind -eq 'Executable') {
    Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
    Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70))
    Set-U32 -Buffer $image -Offset ($opt + 212) -Value $(if ($script:A4BCallBoundaryProbeEnabled) { 0x1C8 } elseif ($script:C5BorrowImportsActive) { 0x168 } else { 0x130 })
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
$sectionImport = if ($script:C4RuntimeProbeEnabled) { 0x200 } else { 0x1D8 }
if ($script:C4RuntimeProbeEnabled) {
    $sectionWritableData = 0x1D8
    Set-Ascii -Buffer $image -Offset $sectionWritableData -Value '.data'
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 8) -Value $c4DataBytes.Length
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 12) -Value $c4DataRva
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 16) -Value $c4DataRawSize
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 20) -Value $c4DataRawPointer
    Set-U32 -Buffer $image -Offset ($sectionWritableData + 36) -Value 0xC0000040
}
$idataFlags = if ($script:OutputKind -eq 'DynamicLibrary') { [UInt32]0x40000040 } else { [UInt32]3221225536 }
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value $idataFlags
$sectionReloc = if ($script:C4RuntimeProbeEnabled) { 0x228 } else { 0x200 }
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
    if ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary -RequireC5ProbeDll }
    elseif ($script:OutputKind -eq 'DynamicLibrary') { & $verifierPath -Path $outputFullPath -ImageKind DynamicLibrary }
    elseif ($script:C4RuntimeProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -C4ProbeManifestPath $script:C4ProbeManifestPath }
    elseif ($script:A4BCallBoundaryProbeEnabled) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowA4BProbeImports }
    elseif ($script:C5BorrowImportsActive) { & $verifierPath -Path $outputFullPath -ImageKind Executable -AllowC5BorrowImports }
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
        slot_count = [int]$context.SlotCount
        temp_slots = [int]$context.TempSlots
        temp_high_water_slots = [int]$context.TempHighWaterSlots
        scratch_position = [int]$context.ScratchPosition
        scratch_demand_bytes = [int]$context.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$context.ScratchAlignedDemandBytes
        scratch_plan = $context.ScratchPlan
        required_local_bytes = [int]$context.RequiredLocalBytes
        sub_allocation_bytes = [int]$context.SubAllocationBytes
        native_buffer_frame_layout = $context.NativeBufferFrameLayout
        native_buffer_local_objects = @($context.NativeBufferLocalObjects.ToArray())
        native_struct_frame_layout = $context.NativeStructFrameLayout
        native_struct_local_objects = @($context.NativeStructLocalObjects.ToArray())
        native_struct_init_events = @($context.NativeStructInitEvents.ToArray())
        native_struct_store_events = @($context.NativeStructStoreEvents.ToArray())
        native_struct_address_events = @($context.NativeStructAddressEvents.ToArray())
        native_buffer_guard_profile = if ($context.NativeBufferLocalObjects.Count -gt 0) { $script:NativeBufferGuardProfile } else { $null }
        native_buffer_guard_events = @($context.NativeBufferGuardEvents.ToArray())
        native_buffer_guard_failure_labels = if ($context.NativeBufferLocalObjects.Count -gt 0) {
            @(
                [pscustomobject]@{ side='leading'; label=[string]$context.NativeBufferGuardLeadingFailureLabel; code_offset=[int]$context.NativeBufferGuardLeadingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code },
                [pscustomobject]@{ side='trailing'; label=[string]$context.NativeBufferGuardTrailingFailureLabel; code_offset=[int]$context.NativeBufferGuardTrailingFailureOffset; exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code }
            )
        } else { @() }
        native_buffer_guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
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
$ledgerJson = $ledger | ConvertTo-Json -Depth 32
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
    if ($script:C4RuntimeProbeEnabled) {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath -C4ProbeManifestPath $script:C4ProbeManifestPath
    } else {
        & $ownershipVerifierPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -ExpectedHeadSha $sourceCommit
        & $unwindEncoderPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -BinaryOutputPath $unwindBinaryPath -ManifestOutputPath $unwindManifestPath -ExpectedHeadSha $sourceCommit -HandlerMapPath $UnwindHandlerMapPath -ScopeMapPath $UnwindScopeMapPath
    }
    if (-not (Test-Path -LiteralPath $unwindBinaryPath -PathType Leaf) -or -not (Test-Path -LiteralPath $unwindManifestPath -PathType Leaf)) {
        throw 'UNWIND_INFO encoder did not produce both required sidecars.'
    }

    # NC.3B.3C assigns final image RVAs and integrates the validated records into
    # .pdata/.xdata only after NC.3B.3B has emitted relocation-independent sidecars.
    $peExceptionIntegratorPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'NC3B3CPeExceptionIntegrate.ps1'))
    $unwindLinkMapPath = $outputFullPath + '.unwind-linkmap.json'
    if (-not (Test-Path -LiteralPath $peExceptionIntegratorPath -PathType Leaf)) { throw "NC.3B.3C PE exception integrator is missing: $peExceptionIntegratorPath" }
    if ($script:C4RuntimeProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -C4ProbeManifestPath $script:C4ProbeManifestPath
    } elseif ($script:OutputKind -eq 'Executable' -and $script:A4BCallBoundaryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowA4BProbeImports
    } elseif ($script:OutputKind -eq 'Executable' -and $script:C5BorrowImportsActive) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -AllowC5BorrowImports
    } elseif ($script:OutputKind -eq 'DynamicLibrary' -and $script:C5NativeMemoryProbeEnabled) {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit -RequireC5ProbeDll
    } else {
        & $peExceptionIntegratorPath -ImagePath $outputFullPath -LedgerPath $ownershipLedgerPath -UnwindBinaryPath $unwindBinaryPath -UnwindManifestPath $unwindManifestPath -LinkMapOutputPath $unwindLinkMapPath -ExpectedHeadSha $sourceCommit
    }
    if (-not (Test-Path -LiteralPath $unwindLinkMapPath -PathType Leaf)) { throw 'NC.3B.3C integration did not produce its required function link map.' }
} catch {
    foreach ($failedOutput in @($outputFullPath, ($outputFullPath + '.tri02c-c4-probe-manifest.json'), $ownershipLedgerPath, $unwindBinaryPath, $unwindManifestPath, ($outputFullPath + '.unwind-linkmap.json'), $nativeSehManifestPath)) {
        if (Test-Path -LiteralPath $failedOutput) { Remove-Item -LiteralPath $failedOutput -Force -ErrorAction SilentlyContinue }
    }
    throw ("Linked image rejected because NC.3B.3B metadata encoding failed: {0}" -f $_.Exception.Message)
}
$nativeBufferGuardSidecarPath = $outputFullPath + '.native-buffer-guards.json'
$nativeBufferGuardFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id=[string]$_.FunctionId
        root_scope_id=[int]$_.RootScopeId
        local_objects=@($_.NativeBufferLocalObjects.ToArray())
        events=@($_.NativeBufferGuardEvents.ToArray())
        failure_labels=@(
            [pscustomobject]@{side='leading';label=[string]$_.NativeBufferGuardLeadingFailureLabel;code_offset=[int]$_.NativeBufferGuardLeadingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.leading_failure_exit_code},
            [pscustomobject]@{side='trailing';label=[string]$_.NativeBufferGuardTrailingFailureLabel;code_offset=[int]$_.NativeBufferGuardTrailingFailureOffset;exit_code=[int]$script:NativeBufferGuardProfile.trailing_failure_exit_code}
        )
    }
})
$nativeBufferGuardRepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferGuardSourcePaths=@(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferGuardSourceHashes=@($nativeBufferGuardSourcePaths|ForEach-Object{
    [pscustomobject][ordered]@{
        path=[IO.Path]::GetRelativePath($nativeBufferGuardRepoRoot,[string]$_).Replace('\','/')
        sha256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferGuardSidecar=[pscustomobject][ordered]@{
    schema='sharnou.compiler.native-buffer-guard-lifecycle.v1'
    contract_version=1
    source_commit=$sourceCommit.ToLowerInvariant()
    output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    ownership_ledger_sha256=(Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256=$textDigest
    test_hook_enabled=[bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    profile=$script:NativeBufferGuardProfile
    source_hashes=$nativeBufferGuardSourceHashes
    functions=$nativeBufferGuardFunctions
}
[IO.File]::WriteAllText($nativeBufferGuardSidecarPath,($nativeBufferGuardSidecar|ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$nativeBufferGuardSidecarSha=(Get-FileHash -LiteralPath $nativeBufferGuardSidecarPath -Algorithm SHA256).Hash.ToLowerInvariant()
$nativeBufferSidecarPath = $outputFullPath + '.native-buffers.json'
$nativeBufferFunctions = @($script:FunctionContexts | Where-Object { $_.NativeBufferLocalObjects.Count -gt 0 } | ForEach-Object {
    [pscustomobject][ordered]@{
        function_id = [string]$_.FunctionId
        slot_count = [int]$_.SlotCount
        temp_slots = [int]$_.TempSlots
        temp_high_water_slots = [int]$_.TempHighWaterSlots
        scratch_position = [int]$_.ScratchPosition
        scratch_demand_bytes = [int]$_.ScratchDemandBytes
        scratch_aligned_demand_bytes = [int]$_.ScratchAlignedDemandBytes
        scratch_plan = $_.ScratchPlan
        required_local_bytes = [int]$_.RequiredLocalBytes
        sub_allocation_bytes = [int]$_.SubAllocationBytes
        total_stack_delta_bytes = [int]$_.TotalStackDeltaBytes
        frame_layout = $_.NativeBufferFrameLayout
        local_objects = @($_.NativeBufferLocalObjects.ToArray())
    }
})
$nativeBufferRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$nativeBufferSourcePaths = @(
    [IO.Path]::GetFullPath($MyInvocation.MyCommand.Path),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeTypeIdentity.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferLayout.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouNativeBufferObjectModel.psm1')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferLocalObject.v1.schema.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Schemas\Native\NativeBufferGuardProfile.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeScratchContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\NativeTempContract.v1.json')),
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\Verify-A4C4NativeBufferGuardLifecycle.ps1'))
)
$nativeBufferSourceHashes = @($nativeBufferSourcePaths | ForEach-Object {
    [pscustomobject][ordered]@{
        path = [IO.Path]::GetRelativePath($nativeBufferRepoRoot,[string]$_).Replace('\','/')
        sha256 = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
    }
})
$nativeBufferSidecar = [pscustomobject][ordered]@{
    schema = 'sharnou.compiler.native-buffer-frame-integration.v1'
    contract_version = 1
    source_commit = $sourceCommit.ToLowerInvariant()
    image_kind = [string]$script:OutputKind
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    text_sha256 = $textDigest
    ownership_ledger_sha256 = (Get-FileHash -LiteralPath $ownershipLedgerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_binary_sha256 = (Get-FileHash -LiteralPath $unwindBinaryPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_manifest_sha256 = (Get-FileHash -LiteralPath $unwindManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
    unwind_linkmap_sha256 = (Get-FileHash -LiteralPath $unwindLinkMapPath -Algorithm SHA256).Hash.ToLowerInvariant()
    guard_lifecycle_sidecar_sha256 = $nativeBufferGuardSidecarSha
    guard_test_intrinsics_enabled = [bool]$script:NativeBufferGuardTestIntrinsicsEnabled
    policy = [pscustomobject][ordered]@{
        element_types=@('U8','I32'); maximum_buffer_bytes=4096; guard_bytes=16
        frame_limit_bytes=0x100000; descriptor_size_bytes=16; descriptor_pass_by_value=$false
    }
    source_hashes = $nativeBufferSourceHashes
    functions = $nativeBufferFunctions
}
[IO.File]::WriteAllText($nativeBufferSidecarPath,($nativeBufferSidecar | ConvertTo-Json -Depth 40),[Text.UTF8Encoding]::new($false))
$c5BorrowCallsiteSidecarPath=$outputFullPath+'.c5-borrow-calls.json'
if($script:C5BorrowImportsActive){
    $contextByFunctionId=[System.Collections.Generic.Dictionary[string,object]]::new([System.StringComparer]::Ordinal)
    foreach($context in $script:FunctionContexts){$contextByFunctionId.Add([string]$context.FunctionId,$context)}
    $c5Calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:C5BorrowCallsiteRecords){
        $ownerId=[string]$record.functionId
        if(-not $contextByFunctionId.ContainsKey($ownerId)){throw "C5.3 callsite has no compiler-owned function context: $ownerId"}
        $owner=$contextByFunctionId[$ownerId]
        foreach($offsetPair in @(
            [pscustomobject]@{Name='functionCodeStartOffset';Value=[int]$owner.CodeStartOffset},
            [pscustomobject]@{Name='functionCodeEndOffset';Value=[int]$owner.CodeEndOffset},
            [pscustomobject]@{Name='failureLabelOffset';Value=[int]$owner.FailureLabelOffset}
        )){
            $record | Add-Member -NotePropertyName $offsetPair.Name -NotePropertyValue $offsetPair.Value -Force
        }
        $record | Add-Member -NotePropertyName iatRva -NotePropertyValue ([UInt32]([long]$idataRva+[long]$record.iatOffset)) -Force
        if([int]$record.callInstructionOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.codeEndOffset -gt [int]$owner.CodeEndOffset -or
           [int]$record.failureLabelOffset -lt [int]$owner.CodeStartOffset -or
           [int]$record.failureLabelOffset -ge [int]$owner.CodeEndOffset){
            throw "C5.3 emitted callsite or failure edge escapes its owning function: $ownerId"
        }
        $c5Calls.Add($record)
    }
    if($c5Calls.Count -ne $script:NativeMemoryBorrowCalls.Count -or $c5Calls.Count -lt 1){
        throw 'C5.3 emitted callsite count differs from the semantically bound AST call count.'
    }
    $c5ImportRows=@($script:NativeMemoryBorrowImportEntries | ForEach-Object {
        [pscustomobject][ordered]@{
            module=[string]$_.Module
            symbol=[string]$_.Symbol
            alias=[string]$_.Alias
            ordinal=[int]$_.Ordinal
            iat_offset=[int]$_.ImportOffset
            iat_rva=[UInt32]([long]$idataRva+[long]$_.ImportOffset)
            canonical_import_rva=[UInt32]$_.ImportRva
        }
    })
    $c5CallsiteSidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.native-memory-borrow-call-lowering.v1'
        contract_version=1
        source_commit=$sourceCommit.ToLowerInvariant()
        output_kind='Executable'
        machine='AMD64'
        optional_header_magic='PE32+'
        calling_convention='MICROSOFT_X64_UNIFIED'
        borrow_manifest_sha256=(Get-FileHash -LiteralPath $script:NativeMemoryBorrowManifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        text_rva=[UInt32]0x1000
        text_size_bytes=[int]$codeBytes.Length
        text_sha256=$textDigest
        import_directory_rva=[UInt32]([long]$idataRva+[long]$descriptorBase)
        import_directory_size=[int]$importDirectorySize
        iat_directory_rva=[UInt32]([long]$idataRva+[long]0x70)
        iat_directory_size=0x168
        probe_module='SharnouNativeMemoryProbe.dll'
        allowed_probe_symbol_count=7
        import_count=36
        imports=$c5ImportRows
        callsite_count=$c5Calls.Count
        calls=@($c5Calls.ToArray())
        executable_import_activation=$true
        native_probe_runtime_executed=$false
        probe_dll_pe_emitted=$false
        machine_code_lowering=$true
    }
    [IO.File]::WriteAllText($c5BorrowCallsiteSidecarPath,($c5CallsiteSidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $c5BorrowCallsiteSidecarPath) {
    Remove-Item -LiteralPath $c5BorrowCallsiteSidecarPath -Force
}

$tri02cComCallsiteSidecarPath=$outputFullPath+'.tri02c-com-callsites.json'
if($script:Tri02cComVtableLoweringEnabled){
    if($script:Tri02cComCallsiteRecords.Count -ne $script:ComMethodCallRecords.Count -or $script:Tri02cComCallsiteRecords.Count -lt 1){
        throw 'C.2 emitted callsite count does not equal parsed manifest-bound COM call count.'
    }
    $contexts=[Collections.Generic.List[object]]::new()
    $contexts.Add($script:MainContext)
    foreach($fn in $script:Functions.Values){$contexts.Add($fn.Context)}
    $contextById=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($ctx in $contexts){if($null -ne $ctx -and -not $contextById.ContainsKey([string]$ctx.FunctionId)){$contextById.Add([string]$ctx.FunctionId,$ctx)}}
    $calls=[Collections.Generic.List[object]]::new()
    foreach($record in $script:Tri02cComCallsiteRecords){
        $fid=[string]$record.function_id
        if(-not $contextById.ContainsKey($fid)){throw "C.2 sidecar cannot resolve owning function '$fid'."}
        $owner=$contextById[$fid]
        $start=[int]$record.sequence_start_offset;$end=[int]$record.sequence_end_offset
        $callStart=[int]$record.call_instruction_offset;$callEnd=[int]$record.call_instruction_end_offset
        $vtableStart=[int]$record.vtable_load_offset
        if($start -lt [int]$owner.CodeStartOffset -or $end -gt [int]$owner.CodeEndOffset -or
           $end -le $start -or $callStart -lt $start -or $callEnd -le $callStart -or
           $callEnd -gt $end -or $vtableStart -lt $start -or $vtableStart -ge $callStart -or $end -gt $codeBytes.Length){
            throw "C.2 sidecar call range violates code/function containment for '$fid'."
        }
        $sequence=[byte[]]::new($end-$start);[Buffer]::BlockCopy($codeBytes,$start,$sequence,0,$sequence.Length)
        $call=[byte[]]::new($callEnd-$callStart);[Buffer]::BlockCopy($codeBytes,$callStart,$call,0,$call.Length)
        $dispatch=[byte[]]::new($callEnd-$vtableStart);[Buffer]::BlockCopy($codeBytes,$vtableStart,$dispatch,0,$dispatch.Length)
        $record|Add-Member -NotePropertyName function_code_start_offset -NotePropertyValue ([int]$owner.CodeStartOffset) -Force
        $record|Add-Member -NotePropertyName function_code_end_offset -NotePropertyValue ([int]$owner.CodeEndOffset) -Force
        $record|Add-Member -NotePropertyName call_instruction_rva -NotePropertyValue ([UInt32](0x1000+$callStart)) -Force
        $record|Add-Member -NotePropertyName vtable_load_rva -NotePropertyValue ([UInt32](0x1000+$vtableStart)) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_hex -NotePropertyValue (([BitConverter]::ToString($call)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName exact_call_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $call) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_hex -NotePropertyValue (([BitConverter]::ToString($dispatch)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName dispatch_bytes_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $dispatch) -Force
        $record|Add-Member -NotePropertyName sequence_bytes_hex -NotePropertyValue (([BitConverter]::ToString($sequence)).Replace('-','').ToLowerInvariant()) -Force
        $record|Add-Member -NotePropertyName sequence_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $sequence) -Force
        foreach($copy in @($record.out_cell_copybacks)){
            $copyStart=[int]$copy.copyback_start_offset;$copyEnd=[int]$copy.copyback_end_offset
            if($copyStart -lt $start -or $copyEnd -le $copyStart -or $copyEnd -gt $end){throw 'C.2 output-cell copyback escapes its callsite sequence.'}
            $copyBytes=[byte[]]::new($copyEnd-$copyStart);[Buffer]::BlockCopy($codeBytes,$copyStart,$copyBytes,0,$copyBytes.Length)
            $copy|Add-Member -NotePropertyName instruction_bytes_hex -NotePropertyValue (([BitConverter]::ToString($copyBytes)).Replace('-','').ToLowerInvariant()) -Force
            $copy|Add-Member -NotePropertyName instruction_sha256 -NotePropertyValue (Get-Tri02cComBytesSha256 -Bytes $copyBytes) -Force
        }
        $calls.Add($record)
    }
    $iids=[Collections.Generic.List[object]]::new()
    foreach($item in $script:DataItems){
        if($item.PSObject.Properties['Kind'] -and [string]$item.Kind -ceq 'RegisteredIID'){
            $iids.Add([pscustomobject][ordered]@{
                key=[string]$item.Value;data_offset=[int]$item.Offset;data_rva=[UInt32]([UInt64]$dataRva+[UInt64]$item.Offset)
                alignment_bytes=16;bytes_hex=([BitConverter]::ToString([byte[]]$item.Bytes)).Replace('-','').ToLowerInvariant()
                sha256=(Get-Tri02cComBytesSha256 -Bytes ([byte[]]$item.Bytes))
            })
        }
    }
    $sidecar=[pscustomobject][ordered]@{
        schema='sharnou.compiler.tri-0-2c-com-vtable-callsites.v1'
        contract_version=1;qualification='C2_BOUNDED_WIN64_COM_VTABLE_LOWERING'
        source_commit=$sourceCommit.ToLowerInvariant()
        source_sha256=(Get-FileHash -LiteralPath $sourceFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        com_manifest_sha256=[string]$script:Win64ComContractValidation.manifest_sha256
        com_schema_sha256=(Get-FileHash -LiteralPath $script:Win64ComSchemaPath -Algorithm SHA256).Hash.ToLowerInvariant()
        abi_module_sha256=(Get-FileHash -LiteralPath $script:Win64AbiModulePath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_image_sha256=(Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
        output_kind='Executable';machine='AMD64';optional_header_magic='PE32+'
        text_rva=[UInt32]0x1000;text_size_bytes=[int]$codeBytes.Length;text_sha256=$textDigest
        data_rva=[UInt32]$dataRva;data_size_bytes=[int]$dataBytes.Length
        method_contract_count=[int]$script:ComMethodMap.Count
        parsed_call_count=[int]$script:ComMethodCallRecords.Count;emitted_call_count=$calls.Count
        ownership_analysis=$script:Tri02cComOwnershipAnalysis;registered_iids=$iids.ToArray()
        machine_code_lowering=$true;generated_pe_image=$true;native_runtime_executed=$false
        calls=$calls.ToArray()
    }
    [IO.File]::WriteAllText($tri02cComCallsiteSidecarPath,($sidecar|ConvertTo-Json -Depth 64),[Text.UTF8Encoding]::new($false))
} elseif(Test-Path -LiteralPath $tri02cComCallsiteSidecarPath) {
    Remove-Item -LiteralPath $tri02cComCallsiteSidecarPath -Force
}

$nativeTypeAuditPath = $outputFullPath + '.native-types.json'
$nativeTypeIdentitySummary = @($script:NativeTypeRegistry.Identities.Values | Sort-Object CanonicalType | ForEach-Object {
    [pscustomobject][ordered]@{
        canonical_type = [string]$_.CanonicalType
        kind = [string]$_.Kind
        abi_class = [string]$_.AbiClass
        width_bits = [int]$_.WidthBits
        signed = [bool]$_.Signed
        is_os_handle = [bool]$_.IsOsHandle
        pass_by_value = [bool]$_.PassByValue
        local_only = [bool]$_.LocalOnly
        permitted_access_modes = @($_.PermittedAccessModes)
        memory_descriptors = @($_.MemoryDescriptorVariants | ForEach-Object {
            [pscustomobject][ordered]@{
                name = [string]$_.Name
                access = [string]$_.Access
                capacity_bytes = if ($_.PSObject.Properties['CapacityBytes']) { $_.CapacityBytes } else { $null }
                element_count = if ($_.PSObject.Properties['ElementCount']) { $_.ElementCount } else { $null }
                nullable = $_.Nullable
                provenance = [string]$_.Provenance
                owner = [string]$_.Owner
                lifetime = [string]$_.Lifetime
                borrow = [string]$_.Borrow
            }
        })
    }
})
$nativeSignatureSummary = @($script:NativeTypeRegistry.Signatures.Values | Sort-Object Module,Symbol | ForEach-Object {
    [pscustomobject][ordered]@{
        module = [string]$_.Module
        symbol = [string]$_.Symbol
        alias = [string]$_.Alias
        execution_status = [string]$_.ExecutionStatus
        calling_convention = [string]$_.CallingConvention
        parameters = @($_.Parameters | ForEach-Object {
            [pscustomobject][ordered]@{
                ordinal = [int]$_.Ordinal
                type = [string]$_.Type
                canonical_type = [string]$_.CanonicalType
                abi_class = [string]$_.AbiClass
                width_bits = [int]$_.WidthBits
                signed = [bool]$_.Signed
            }
        })
    }
})
$nativeTypeAudit = [ordered]@{
    schema = 'sharnou.compiler.native-type-audit/1'
    source_commit = $sourceCommit.ToLowerInvariant()
    output_image_sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash.ToLowerInvariant()
    memory_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemory.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    native_signature_manifest_sha256 = (Get-FileHash -LiteralPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Manifests\Win64NativeMemorySignatures.v1.json'))) -Algorithm SHA256).Hash.ToLowerInvariant()
    identities = $nativeTypeIdentitySummary
    signatures = $nativeSignatureSummary
    ast_type_uses = @($script:NativeTypeUsageRecords.ToArray())
}
[IO.File]::WriteAllText($nativeTypeAuditPath,($nativeTypeAudit | ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
$outputLabel = if ($script:OutputKind -eq "DynamicLibrary") { "DLL" } else { "executable" }
Write-Host "Created native x64 PE32+ ${outputLabel}: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
if ($script:OutputKind -eq 'DynamicLibrary') { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .edata, .pdata, .xdata; explicit exports; no OS imports.' }
else { Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, and DXGI.dll' }
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.' 
