[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $Source,
    [Parameter(Mandatory = $true, Position = 1)]
    [string] $Output
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Explicit process boundary: all compiler work executes inside one child
# script scope. A terminating error escapes this scope and is converted exactly
# once into a stable stderr diagnostic and a nonzero process exit status.
$script:CompilerOutputPath = $null
$script:CompilerSourcePath = $null
$script:CompilerOutputIsSource = $false
$script:CompilerInvocationLine = [string]$MyInvocation.Line
$script:CompilerInvocationName = [string]$MyInvocation.InvocationName
$script:CompilerWasCalledFromPowerShell = (
    $script:CompilerInvocationName -eq '&' -or
    -not [string]::IsNullOrWhiteSpace($script:CompilerInvocationLine)
)
try {
    $script:CompilerOutputPath = [System.IO.Path]::GetFullPath($Output)
    $script:CompilerSourcePath = [System.IO.Path]::GetFullPath($Source)
    $script:CompilerOutputIsSource = [System.String]::Equals(
        $script:CompilerOutputPath,
        $script:CompilerSourcePath,
        [System.StringComparison]::OrdinalIgnoreCase
    )
    if ($script:CompilerOutputIsSource) {
        throw 'Source and output paths must be different.'
    }
    & {
# Bounded front-end recursion budgets: keep PowerShell stack use deterministic.
$script:MaxExpressionNesting = 24
$script:MaxUnaryOperators = 64
$script:MaxBlockNesting = 64
$script:MaxAstDepth = 64

$abiModulePath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64Abi.psm1'))
if (-not (Test-Path -LiteralPath $abiModulePath -PathType Leaf)) { throw "Required Win64 ABI module is missing: $abiModulePath" }
Import-Module -Name $abiModulePath -Force -ErrorAction Stop

$osUnwindModulePath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouWin64OsUnwind.psm1'))
if (-not (Test-Path -LiteralPath $osUnwindModulePath -PathType Leaf)) { throw "Required Win64 OS unwind diagnostic module is missing: $osUnwindModulePath" }
Import-Module -Name $osUnwindModulePath -Force -ErrorAction Stop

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
    param([string] $Kind, [string] $Type, [object] $Value = $null, [string] $Name = '', [int] $Slot = -1, [string] $Operator = '', [object] $Left = $null, [object] $Right = $null, [object] $Operand = $null, [object[]] $Arguments = @(), [object[]] $Statements = @(), [string] $Builtin = '', [object] $Signature = $null, [int] $Line = 1, [int] $Column = 1)
    return [pscustomobject]@{ Kind = $Kind; Type = $Type; Value = $Value; Name = $Name; Slot = $Slot; Operator = $Operator; Left = $Left; Right = $Right; Operand = $Operand; Arguments = $Arguments; Statements = $Statements; Builtin = $Builtin; Signature = $Signature; Line = $Line; Column = $Column }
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
    param([int] $ExpressionDepth = 0)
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
                    if ($ExpressionDepth -ge $script:MaxExpressionNesting) {
                        Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expression nesting exceeds the supported maximum of {0}." -f $script:MaxExpressionNesting)
                    }
                    $callArguments.Add((Parse-Expression -ExpressionDepth ($ExpressionDepth + 1)))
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
            else { $expectedParameters = @($target.Signature.Parameters | ForEach-Object { [string]$_.Type }) }
            if ($callArguments.Count -ne $expectedParameters.Count) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Function '{0}' expects {1} argument(s), but received {2}." -f $name, $expectedParameters.Count, $callArguments.Count) }
            for ($argIndex = 0; $argIndex -lt $callArguments.Count; $argIndex++) {
                if ($callArguments[$argIndex].Type -ne $expectedParameters[$argIndex]) { Throw-SourceError -Line $callArguments[$argIndex].Line -Column $callArguments[$argIndex].Column -Message ("Argument {0} of '{1}' must be {2}, not {3}." -f ($argIndex + 1), $name, $expectedParameters[$argIndex], $callArguments[$argIndex].Type) }
            }
            $builtinName = ''
            $returnType = 'Integer'
            $callSignature = $null
            if ($isBuiltin) {
                $builtinName = [string]$target.Builtin
                $returnType = [string]$target.ReturnType
                if ($builtinName -eq 'NativeImport') { $callSignature = $target.Signature }
            } else {
                $callSignature = $target.Signature
                $returnType = [string]$target.Signature.ReturnType
            }
            if ($returnType -eq 'Void') {
                Throw-SourceError -Line $token.Line -Column $token.Column -Message "Void native import '$name' cannot be used as a value expression."
            }
            return (New-AstNode -Kind 'Call' -Type $returnType -Name $name -Builtin $builtinName -Signature $callSignature -Arguments ($callArguments.ToArray()) -Line $token.Line -Column $token.Column)
        }
        $symbol = Find-Variable -Name $name
        if ($null -eq $symbol) { Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Undefined variable '{0}'." -f $name) }
        return (New-AstNode -Kind 'Variable' -Type $symbol.Type -Name $name -Slot $symbol.Slot -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq '(') {
        if ($ExpressionDepth -ge $script:MaxExpressionNesting) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expression nesting exceeds the supported maximum of {0}." -f $script:MaxExpressionNesting)
        }
        Move-NextToken | Out-Null
        $value = Parse-Expression -ExpressionDepth ($ExpressionDepth + 1)
        $null = Expect-Text -Text ')' -Description "')'"
        return $value
    }
    Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expected an integer, string, variable, function call, or parenthesized expression; found '{0}'." -f $token.Text)
}
function Parse-Unary {
    param([int] $UnaryDepth = 0, [int] $ExpressionDepth = 0)
    $token = Get-CurrentToken
    if ($token.Text -ceq '+' -or $token.Text -ceq '-') {
        if ($UnaryDepth -ge $script:MaxUnaryOperators) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Unary operator nesting exceeds the supported maximum of {0}." -f $script:MaxUnaryOperators)
        }
        $operator = Move-NextToken; $next = Get-CurrentToken
        if ($operator.Text -ceq '-' -and $next.Kind -eq 'Integer' -and $next.Text -ceq '2147483648') { Move-NextToken | Out-Null; return (New-IntegerNode -Value ([long]([int]::MinValue)) -Line $operator.Line -Column $operator.Column) }
        $operand = Parse-Unary -UnaryDepth ($UnaryDepth + 1) -ExpressionDepth $ExpressionDepth
        if ($operand.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Unary operator '{0}' requires an integer operand." -f $operator.Text) }
        return (New-AstNode -Kind 'Unary' -Type 'Integer' -Operator ([string]$operator.Text) -Operand $operand -Line $operator.Line -Column $operator.Column)
    }
    return (Parse-Primary -ExpressionDepth $ExpressionDepth)
}
function Parse-Term {
    param([int] $ExpressionDepth = 0)
    $value = Parse-Unary -ExpressionDepth $ExpressionDepth
    while ((Test-CurrentText '*') -or (Test-CurrentText '/')) {
        $operator = Move-NextToken; $right = Parse-Unary -ExpressionDepth $ExpressionDepth
        if ($value.Type -ne 'Integer' -or $right.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires integer operands." -f $operator.Text) }
        $value = New-AstNode -Kind 'Binary' -Type 'Integer' -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-AdditiveExpression {
    param([int] $ExpressionDepth = 0)
    $value = Parse-Term -ExpressionDepth $ExpressionDepth
    while ((Test-CurrentText '+') -or (Test-CurrentText '-')) {
        $operator = Move-NextToken; $right = Parse-Term -ExpressionDepth $ExpressionDepth
        if ($value.Type -ne 'Integer' -or $right.Type -ne 'Integer') { Throw-SourceError -Line $operator.Line -Column $operator.Column -Message ("Operator '{0}' requires integer operands." -f $operator.Text) }
        $value = New-AstNode -Kind 'Binary' -Type 'Integer' -Operator ([string]$operator.Text) -Left $value -Right $right -Line $operator.Line -Column $operator.Column
    }
    return $value
}
function Parse-Expression {
    param([int] $ExpressionDepth = 0)
    if ($ExpressionDepth -gt $script:MaxExpressionNesting) {
        $token = Get-CurrentToken
        Throw-SourceError -Line $token.Line -Column $token.Column -Message ("Expression nesting exceeds the supported maximum of {0}." -f $script:MaxExpressionNesting)
    }
    $left = Parse-AdditiveExpression -ExpressionDepth $ExpressionDepth
    $operatorToken = Get-CurrentToken
    $comparisonOperators = @('<', '>', '<=', '>=', '==', '!=')
    if ($comparisonOperators -contains $operatorToken.Text) {
        $operator = Move-NextToken
        $right = Parse-AdditiveExpression -ExpressionDepth $ExpressionDepth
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
    param([object] $Node, [int] $Depth = 0)
    if ($Depth -gt $script:MaxAstDepth) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Semantic expression depth exceeds the supported maximum of {0}." -f $script:MaxAstDepth)
    }
    if ($Node.Kind -eq 'Integer') { return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = [long]$Node.Value } }
    if ($Node.Kind -eq 'String') { return [pscustomobject]@{ Known = $true; Type = 'String'; Value = [string]$Node.Value } }
    if ($Node.Kind -eq 'Variable' -or $Node.Kind -eq 'Call') { return [pscustomobject]@{ Known = $false; Type = $Node.Type; Value = $null } }
    if ($Node.Kind -eq 'Unary') {
        $child = Get-ConstantValue -Node $Node.Operand -Depth ($Depth + 1)
        if (-not $child.Known) { return [pscustomobject]@{ Known = $false; Type = 'Integer'; Value = $null } }
        $number = [long]$child.Value; if ($Node.Operator -eq '-') { $number = -$number }
        if ($number -lt [int]::MinValue -or $number -gt [int]::MaxValue) { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Integer result is outside the supported signed 32-bit range.' }
        return [pscustomobject]@{ Known = $true; Type = 'Integer'; Value = $number }
    }
    if ($Node.Kind -eq 'Comparison') {
        $left = Get-ConstantValue -Node $Node.Left -Depth ($Depth + 1)
        $right = Get-ConstantValue -Node $Node.Right -Depth ($Depth + 1)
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
        $left = Get-ConstantValue -Node $Node.Left -Depth ($Depth + 1); $right = Get-ConstantValue -Node $Node.Right -Depth ($Depth + 1)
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

    # Explicit depth-first traversal: module-graph depth no longer consumes
    # PowerShell function-call depth. A frame is the suspended state of one
    # module while its next dependency is visited.
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($script:ModuleMap.ContainsKey($full)) {
        $existing = $script:ModuleMap[$full]
        if ($existing.State -eq 'Loading') { throw "Cyclic module import detected at: $full" }
        if ($IsRoot) { $existing.IsRoot = $true }
        return $existing
    }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Imported module was not found: $full" }

    $rootModule = [pscustomobject]@{ Path = $full; Tokens = $null; Imports = [System.Collections.Generic.List[string]]::new(); BodyStartIndex = 0; IsRoot = $IsRoot; State = 'Loading' }
    $script:ModuleMap.Add($full, $rootModule)
    $script:Modules.Add($rootModule)

    $frames = [System.Collections.Generic.List[object]]::new()
    $script:SourceDisplay = $full
    $sourceText = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)
    Initialize-Tokens -Text $sourceText
    $rootModule.Tokens = $script:Tokens.ToArray()
    $frames.Add([pscustomobject]@{ Module = $rootModule; Index = 0 })

    while ($frames.Count -gt 0) {
        $frameIndex = $frames.Count - 1
        $frame = $frames[$frameIndex]
        $module = $frame.Module
        $index = [int]$frame.Index

        if ($index -ge $module.Tokens.Length -or $module.Tokens[$index].Kind -eq 'EOF') {
            $module.BodyStartIndex = $index
            $module.State = 'Loaded'
            $frames.RemoveAt($frameIndex)
            continue
        }

        $script:SourceDisplay = $module.Path
        $token = $module.Tokens[$index]
        if ($token.Kind -ne 'Identifier' -or $token.Text -cne 'import') {
            $module.BodyStartIndex = $index
            $module.State = 'Loaded'
            $frames.RemoveAt($frameIndex)
            continue
        }
        if (($index + 2) -ge $module.Tokens.Length) {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "Expected import 'relative-module.sharnou'; at the start of a module."
        }
        if ($module.Tokens[$index + 1].Kind -ne 'String' -or $module.Tokens[$index + 2].Text -cne ';') {
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "Expected import 'relative-module.sharnou'; at the start of a module."
        }

        $importToken = $module.Tokens[$index + 1]
        $importName = [string]$importToken.Value
        if ([System.IO.Path]::IsPathRooted($importName)) {
            Throw-SourceError -Line $importToken.Line -Column $importToken.Column -Message 'Module imports must be relative paths.'
        }
        $target = [System.IO.Path]::GetFullPath((Join-Path ([System.IO.Path]::GetDirectoryName($module.Path)) $importName))
        $module.Imports.Add($target)

        # Advance the suspended parent before descending. Duplicate imports
        # preserve the Imports list but reuse the already Loaded module.
        $frame.Index = $index + 3
        if ($script:ModuleMap.ContainsKey($target)) {
            $existing = $script:ModuleMap[$target]
            if ($existing.State -eq 'Loading') { throw "Cyclic module import detected at: $target" }
            continue
        }
        if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { throw "Imported module was not found: $target" }

        $child = [pscustomobject]@{ Path = $target; Tokens = $null; Imports = [System.Collections.Generic.List[string]]::new(); BodyStartIndex = 0; IsRoot = $false; State = 'Loading' }
        $script:ModuleMap.Add($target, $child)
        $script:Modules.Add($child)
        $script:SourceDisplay = $target
        $childText = [System.IO.File]::ReadAllText($target, [System.Text.Encoding]::UTF8)
        Initialize-Tokens -Text $childText
        $child.Tokens = $script:Tokens.ToArray()
        $frames.Add([pscustomobject]@{ Module = $child; Index = 0 })
    }

    return $rootModule
}
function Collect-FunctionHeaders {
    param([object] $Module)
    $tokens = $Module.Tokens; $i = [int]$Module.BodyStartIndex; $depth = 0
    while ($i -lt $tokens.Length -and $tokens[$i].Kind -ne 'EOF') {
        $token = $tokens[$i]
        if ($depth -eq 0 -and $token.Kind -eq 'Identifier' -and $token.Text -ceq 'fn') {
            $functionStart = $i; $fnToken = $token; $i++
            if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $fnToken.Line -Column $fnToken.Column -Message 'Expected a function name after fn.' }
            $nameToken = $tokens[$i]; $name = [string]$nameToken.Text; $i++
            if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while') -contains $name) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Reserved keyword cannot be used as a function name.' }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne '(') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected '(' after function name." }; $i++
            $params = [System.Collections.Generic.List[object]]::new(); $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
            if ($i -lt $tokens.Length -and $tokens[$i].Text -cne ')') {
                while ($true) {
                    if ($i -ge $tokens.Length -or $tokens[$i].Kind -ne 'Identifier') { $script:SourceDisplay = $Module.Path; $cur = $tokens[[Math]::Min($i, $tokens.Length - 1)]; Throw-SourceError -Line $cur.Line -Column $cur.Column -Message 'Expected a parameter name.' }
                    $paramToken = $tokens[$i]
                    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while') -contains $paramToken.Text) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Reserved keyword cannot be used as a parameter name.' }
                    if (-not $seen.Add([string]$paramToken.Text)) { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message ("Duplicate parameter '{0}'." -f $paramToken.Text) }
                    $params.Add($paramToken); $i++
                    if ($i -lt $tokens.Length -and $tokens[$i].Text -ceq ',') { $i++; continue }; break
                }
            }
            if ($i -ge $tokens.Length -or $tokens[$i].Text -cne ')') { $script:SourceDisplay = $Module.Path; Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected ')' after function parameters." }; $i++
            $legacyBaselineMode = [string]::Equals([Environment]::GetEnvironmentVariable('SHARNOU_BASELINE_M1_M6'), '1', [StringComparison]::Ordinal)
            if ($params.Count -gt 16 -or ($legacyBaselineMode -and $params.Count -gt 4)) {
                $script:SourceDisplay = $Module.Path
                if ($legacyBaselineMode) {
                    Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Historical M1-M6 compatibility mode permits at most four integer function parameters.'
                }
                Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Sharnou functions support at most 16 integer parameters (four register arguments and twelve stack arguments under the Windows x64 ABI).'
            }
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
            $abiParameters = [System.Collections.Generic.List[object]]::new()
            for ($parameterIndex = 0; $parameterIndex -lt $params.Count; $parameterIndex++) {
                $parameterToken = $params[$parameterIndex]
                $abiParameters.Add([pscustomobject]@{
                    Name = [string]$parameterToken.Text
                    Type = 'Integer'
                    CanonicalType = 'i32'
                    AbiClass = 'Integer'
                    WidthBits = 32
                    Signed = $true
                    Ordinal = $parameterIndex
                    Line = [int]$parameterToken.Line
                    Column = [int]$parameterToken.Column
                })
            }
            $abiSignature = [pscustomobject]@{
                Version = 1
                Architecture = 'AMD64'
                CallingConvention = 'MicrosoftX64'
                Parameters = $abiParameters.ToArray()
                ParameterCount = $abiParameters.Count
                ReturnType = 'Integer'
                ReturnCanonicalType = 'i32'
                ReturnWidthBits = 32
                ReturnSigned = $true
                IsVariadic = $false
            }
            $functionObject = [pscustomobject]@{ Name = $name; ModulePath = $Module.Path; Module = $Module; HeaderIndex = [int]$functionStart; BodyOpenIndex = $bodyOpen; BodyCloseIndex = $bodyClose; Parameters = $params.ToArray(); Signature = $abiSignature; Label = ("__sharnou_fn_{0}_{1}" -f $index, $name); Context = $null; BodyStatements = @(); ReturnExpression = $null; Index = $index }
            $script:Functions.Add($name, $functionObject)
            continue
        }
        if ($token.Text -ceq '{') { $depth++ }
        elseif ($token.Text -ceq '}') { $depth-- }
        $i++
    }
}
function Parse-BlockStatement {
    $openingToken = Get-CurrentToken
    if ($script:BlockDepth -ge $script:MaxBlockNesting) {
        Throw-SourceError -Line $openingToken.Line -Column $openingToken.Column -Message ("Statement block nesting exceeds the supported maximum of {0}." -f $script:MaxBlockNesting)
    }
    $open = Expect-Text -Text '{' -Description "'{' to start a lexical block"
    Push-Scope
    $script:BlockDepth++
    try {
        $statements = [System.Collections.Generic.List[object]]::new()
        while (-not (Test-CurrentText '}')) {
            $token = Get-CurrentToken
            if ($token.Kind -eq 'EOF') { Throw-SourceError -Line $open.Line -Column $open.Column -Message 'Unterminated block; expected }.' }
            $statements.Add((Parse-Statement))
        }
        $null = Expect-Text -Text '}' -Description "'}' to close a lexical block"
        return (New-Statement -Kind 'Block' -Statements ($statements.ToArray()) -Line $open.Line -Column $open.Column)
    } finally {
        $script:BlockDepth--
        Pop-Scope
    }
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
        Move-NextToken | Out-Null; $null = Expect-Text -Text '(' -Description "'(' after print"; $expression = Parse-Expression; Validate-ConstantArithmetic -Node $expression; $null = Expect-Text -Text ')' -Description "')' after print expression"; $null = Expect-Text -Text ';' -Description "';' after print statement"
        return (New-Statement -Kind 'Print' -Expression $expression -Line $token.Line -Column $token.Column)
    }
    if ($token.Text -ceq 'let') {
        Move-NextToken | Out-Null; $nameToken = Get-CurrentToken
        if ($nameToken.Kind -ne 'Identifier' -or @('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while') -contains $nameToken.Text) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message "Expected a variable name after 'let'." }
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
    if (@('print', 'let', 'fn', 'return', 'import', 'if', 'else', 'while') -contains $token.Text) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Reserved keyword cannot be used as a variable name.' }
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
    $fnToken = Move-NextToken; $nameToken = Move-NextToken; $name = [string]$nameToken.Text
    if (-not $script:Functions.ContainsKey($name)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message ("Function '{0}' was not registered during declaration scan." -f $name) }
    $func = $script:Functions[$name]
    if (-not [string]::Equals($func.ModulePath, $script:CurrentModule.Path, [System.StringComparison]::OrdinalIgnoreCase)) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Internal module/function ownership mismatch.' }
    $null = Expect-Text -Text '(' -Description "'(' after function name"
    $paramNames = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-CurrentText ')')) {
        while ($true) {
            $paramToken = Get-CurrentToken
            if ($paramToken.Kind -ne 'Identifier') { Throw-SourceError -Line $paramToken.Line -Column $paramToken.Column -Message 'Expected a parameter name.' }
            $paramNames.Add([string]$paramToken.Text); Move-NextToken | Out-Null
            if (Test-CurrentText ',') { Move-NextToken | Out-Null; continue }; break
        }
    }
    $null = Expect-Text -Text ')' -Description "')' after parameters"
    if ($paramNames.Count -ne $func.Parameters.Count) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function header changed between declaration scan and parse.' }
    for ($i = 0; $i -lt $paramNames.Count; $i++) { if ($paramNames[$i] -cne $func.Parameters[$i].Text) { Throw-SourceError -Line $nameToken.Line -Column $nameToken.Column -Message 'Function parameter list changed between declaration scan and parse.' } }
    $open = Expect-Text -Text '{' -Description "'{' before function body"
    $script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope; $script:BlockDepth = 0; $script:CurrentFunction = $func
    try {
        $context = [pscustomobject]@{ Name = $name; SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; Statements = [System.Collections.Generic.List[object]]::new() }
        $script:ActiveContext = $context
        for ($i = 0; $i -lt $paramNames.Count; $i++) {
            $pt = $func.Parameters[$i]
            $symbol = Declare-Variable -Name $paramNames[$i] -Type 'Integer' -Line $pt.Line -Column $pt.Column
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
    } finally {
        $script:Scopes = $oldScopes
        $script:ActiveContext = $oldContext
        $script:CurrentFunction = $oldFunction
        $script:BlockDepth = $oldBlockDepth
    }
}
function Parse-Module {
    param([object] $Module)
    $script:CurrentModule = $Module; $script:SourceDisplay = $Module.Path; $script:Tokens = $Module.Tokens; $script:TokenIndex = [int]$Module.BodyStartIndex
    while ((Get-CurrentToken).Kind -ne 'EOF') {
        $token = Get-CurrentToken
        if ($token.Kind -eq 'Identifier' -and $token.Text -ceq 'fn') { Parse-FunctionDeclaration; continue }
        if (-not $Module.IsRoot) { Throw-SourceError -Line $token.Line -Column $token.Column -Message 'Imported modules may contain function definitions and imports only; executable statements belong in the root source.' }
        $statement = Parse-Statement
        $script:MainStatements.Add($statement)
    }
}
function Get-ExpressionNodeCount {
    param([object] $Node, [int] $Depth = 0)
    if ($null -eq $Node) { return 0 }
    if ($Depth -gt $script:MaxAstDepth) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("AST expression traversal exceeds the supported maximum depth of {0}." -f $script:MaxAstDepth)
    }
    $count = 1
    if ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') { $count += (Get-ExpressionNodeCount -Node $Node.Left -Depth ($Depth + 1)); $count += (Get-ExpressionNodeCount -Node $Node.Right -Depth ($Depth + 1)) }
    elseif ($Node.Kind -eq 'Unary') { $count += (Get-ExpressionNodeCount -Node $Node.Operand -Depth ($Depth + 1)) }
    elseif ($Node.Kind -eq 'Call') { foreach ($arg in $Node.Arguments) { $count += (Get-ExpressionNodeCount -Node $arg -Depth ($Depth + 1)) } }
    return [int]$count
}
function Get-StatementsNodeCount {
    param([object[]] $Statements, [object] $ReturnExpression = $null, [int] $Depth = 0)
    $count = 0
    foreach ($statement in $Statements) {
        if ($Depth -gt $script:MaxAstDepth) {
            Throw-SourceError -Line $statement.Line -Column $statement.Column -Message ("AST statement traversal exceeds the supported maximum depth of {0}." -f $script:MaxAstDepth)
        }
        if ($null -ne $statement.Expression) { $count += (Get-ExpressionNodeCount -Node $statement.Expression) }
        if ($null -ne $statement.Statements -and $statement.Statements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.Statements -Depth ($Depth + 1)) }
        if ($null -ne $statement.ElseStatements -and $statement.ElseStatements.Count -gt 0) { $count += (Get-StatementsNodeCount -Statements $statement.ElseStatements -Depth ($Depth + 1)) }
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
function Emit-JumpConditional {
    param([byte] $ConditionCode, [string] $Label)
    Emit-Bytes -Bytes ([byte[]]@(0x0F, $ConditionCode)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; DispOffset = $dispOffset; Target = $Label })
}
function Emit-Jump {
    param([string] $Label)
    Emit-Bytes -Bytes ([byte[]]@(0xE9)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; DispOffset = $dispOffset; Target = $Label })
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
function Emit-LeaRaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LeaR8CodeLabel {
    param([string] $Label)
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8D, 0x05)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; DispOffset = $dispOffset; Target = $Label })
}
function Emit-LeaRaxCodeLabel {
    param([string] $Label)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x05))
    $dispOffset = $script:Code.Count
    Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; DispOffset = $dispOffset; Target = $Label })
}
function Emit-CallFunction {
    param([string] $Name)
    if (-not $script:Functions.ContainsKey($Name)) { throw "Internal linker error: unresolved function symbol '$Name'." }
    Emit-Bytes -Bytes ([byte[]]@(0xE8)); $dispOffset = $script:Code.Count; Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Call'; DispOffset = $dispOffset; Target = $script:Functions[$Name].Label })
}
function Mark-CodeLabel { param([string] $Label) if ($script:CodeLabels.ContainsKey($Label)) { throw "Duplicate internal code label: $Label" }; $script:CodeLabels.Add($Label, $script:Code.Count) }
function Get-FrameDisp {
    param([int] $SlotPosition)
    $usesPostAllocationFrameBase = ($null -ne $script:ActiveContext.PSObject.Properties['UsesPostAllocationFrameBase']) -and
        [bool]$script:ActiveContext.UsesPostAllocationFrameBase
    if ($usesPostAllocationFrameBase) {
        # D.3 save frames establish RBP at the low address of the fixed
        # allocation, so all planned frame slots have positive RBP offsets.
        $disp = [long]$SlotPosition
        if ($disp -lt 0 -or $disp -gt [int]::MaxValue) { throw "Invalid post-allocation frame slot position: $SlotPosition" }
    } else {
        $disp = [long]$SlotPosition - [long]$script:ActiveContext.FrameSize
        if ($disp -ge 0 -or $disp -lt [int]::MinValue) { throw "Invalid stack-frame slot position: $SlotPosition" }
    }
    return [int32]$disp
}
function Emit-LoadEaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEaxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-LoadEdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEdxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x95)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
function Emit-StoreEcxFrame { param([int] $SlotPosition) Emit-Bytes -Bytes ([byte[]]@(0x89, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $SlotPosition) }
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
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CreateFileA' -ParameterTypes @(
        'LPCSTR','DWORD','DWORD','LPSECURITY_ATTRIBUTES','DWORD','DWORD','HANDLE'
    ) -ReturnType 'HANDLE' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$PathSlot },
        @{ Kind='Immediate'; Value=[Int64]2147483648 },
        @{ Kind='Immediate'; Value=1 },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=3 },
        @{ Kind='Immediate'; Value=0x80 },
        @{ Kind='Null' }
    )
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
function Emit-NonvolatileRegisterProbe {
    param([object] $Node, [int] $BaseDepth)
    $targetName = 'abi_nonvolatile_target'
    if (-not $script:Functions.ContainsKey($targetName)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "The ABI sentinel probe requires a zero-argument function named '$targetName'."
    }
    if ($script:Functions[$targetName].Parameters.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "The ABI sentinel target '$targetName' must not declare parameters."
    }
    $slots = @()
    for ($i = 0; $i -lt 8; $i++) { $slots += (Get-TempSlotPosition -Depth ($BaseDepth + $i)) }
    # Save the complete Windows x64 nonvolatile register set, including the
    # active RBP frame pointer, into caller-owned frame slots.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xAD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[0]) # RBP
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0x9D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[1]) # RBX
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[2]) # RSI
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[3]) # RDI
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xA5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[4]) # R12
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xAD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[5]) # R13
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[6]) # R14
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x89, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[7]) # R15

    $sentinels = @([UInt32]0x11223344, [UInt32]0x22334455, [UInt32]0x33445566, [UInt32]0x44556677, [UInt32]0x55667788, [UInt32]0x66778899, [UInt32]0x778899AA)
    $loadOpcodes = @(
        [byte[]]@(0x48, 0xBB), [byte[]]@(0x48, 0xBE), [byte[]]@(0x48, 0xBF),
        [byte[]]@(0x49, 0xBC), [byte[]]@(0x49, 0xBD), [byte[]]@(0x49, 0xBE), [byte[]]@(0x49, 0xBF)
    )
    for ($i = 0; $i -lt $sentinels.Count; $i++) {
        Emit-Bytes -Bytes $loadOpcodes[$i]
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$sentinels[$i]))
    }
    # Verify live RSP is 16-byte aligned before the call, after reserving
    # shadow space, and after return. Exercise a generated function containing
    # RSI/RDI-using intrinsics while all nonvolatile registers hold sentinels.
    $fail = New-UniqueLabel -Prefix 'abi_nonvolatile_fail'
    $done = New-UniqueLabel -Prefix 'abi_nonvolatile_done'
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xE0, 0x83, 0xE0, 0x0F, 0x85, 0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $fail
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xE0, 0x83, 0xE0, 0x0F, 0x85, 0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $fail
    Emit-CallFunction -Name $targetName
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20))
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xE0, 0x83, 0xE0, 0x0F, 0x85, 0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $fail

    $compareOpcodes = @(
        [byte[]]@(0x48, 0x81, 0xFB), [byte[]]@(0x48, 0x81, 0xFE), [byte[]]@(0x48, 0x81, 0xFF),
        [byte[]]@(0x49, 0x81, 0xFC), [byte[]]@(0x49, 0x81, 0xFD), [byte[]]@(0x49, 0x81, 0xFE), [byte[]]@(0x49, 0x81, 0xFF)
    )
    for ($i = 0; $i -lt $sentinels.Count; $i++) {
        Emit-Bytes -Bytes $compareOpcodes[$i]
        Emit-I32 -Value ([Int64]$sentinels[$i])
        Emit-JumpConditional -ConditionCode 0x85 -Label $fail
    }
    # RBP is the live frame pointer: compare it to the saved caller value.
    Emit-LoadRaxFrame -SlotPosition $slots[0]
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x39, 0xC5))
    Emit-JumpConditional -ConditionCode 0x85 -Label $fail
    Emit-Bytes -Bytes ([byte[]]@(0xB8, 0x01, 0x00, 0x00, 0x00))
    Emit-Jump -Label $done
    Mark-CodeLabel -Label $fail
    Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0))
    Mark-CodeLabel -Label $done

    # Restore the caller's original nonvolatile values before returning.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x9D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[1])
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[2])
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[3])
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8B, 0xA5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[4])
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8B, 0xAD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[5])
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8B, 0xB5)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[6])
    Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8B, 0xBD)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $slots[7])
}
function Emit-Win64OsUnwindD1CaptureProbe {
    param([object] $Node)
    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'sh_win64_capture_context_d1 takes no arguments.'
    }

    $contextSize = 0x4D0
    $contextAlignment = 16
    $guardBytes = 16
    $guardStart = [int]$script:ActiveContext.ScratchPosition
    $contextStart = $guardStart + $guardBytes
    $contextEnd = [long]$contextStart + [long]$contextSize
    $guardEnd = [long]$contextEnd
    $storageEnd = $guardEnd + $guardBytes
    $scratchLimit = [long]$script:ActiveContext.ScratchPosition + 0x1010
    if (($contextStart % $contextAlignment) -ne 0 -or $guardStart -lt 0 -or
        $storageEnd -gt $scratchLimit -or $storageEnd -gt [long]$script:ActiveContext.FrameSize) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'AMD64 CONTEXT storage is misaligned or exceeds the owning generated frame.'
    }

    $failLabel = New-UniqueLabel -Prefix 'os_unwind_d1_capture_fail'
    $doneLabel = New-UniqueLabel -Prefix 'os_unwind_d1_capture_done'
    $guardValues = @(
        [pscustomobject]@{ Slot=$guardStart; Value=[UInt64]0x111CE0015AFECAFE },
        [pscustomobject]@{ Slot=($guardStart + 8); Value=[UInt64]0x222DF0026BDFD00D },
        [pscustomobject]@{ Slot=[int]$guardEnd; Value=[UInt64]0x333EF0037CE0F11E },
        [pscustomobject]@{ Slot=([int]$guardEnd + 8); Value=[UInt64]0x444FF0040DF1022F }
    )
    foreach ($guard in $guardValues) {
        Emit-StoreImm64Frame -SlotPosition ([int]$guard.Slot) -Value ([UInt64]$guard.Value)
    }

    # RBP is 16-byte aligned after PUSH RBP in the generated x64 prologue.
    # Check the real address as well as the compile-time frame offset.
    Emit-LeaRaxFrame -SlotPosition $contextStart
    Emit-Bytes -Bytes ([byte[]]@(0xA8,0x0F)) # test al,0x0F
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    # Only CaptureContext is executed in D.1. Lookup and virtual-unwind are
    # typed/imported now and are exercised by later D.2/D.3 work.
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlCaptureContext' -ParameterTypes @('PCONTEXT') -ReturnType 'VOID' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$contextStart }
    )

    foreach ($guard in $guardValues) {
        Emit-LoadRaxFrame -SlotPosition ([int]$guard.Slot)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9)) # mov rcx,imm64
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$guard.Value))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8)) # cmp rax,rcx
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-LoadEaxFrame -SlotPosition ($contextStart + 0x30) # ContextFlags
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0x98) # Rsp
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xF8) # Rip
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Mark-CodeLabel -Label $doneLabel
}

function Emit-Win64OsUnwindD2ValidateRuntimeFunction {
    param(
        [int] $ContextStart,
        [int] $ImageBaseSlot,
        [int] $FunctionEntrySlot,
        [string] $FailLabel
    )

    # The OS-returned RUNTIME_FUNCTION pointer is non-null before dereference.
    # Validate its half-open text range against the captured ControlPc RVA.
    Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x95)) # mov r10,[rbp+disp32]
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $FunctionEntrySlot)
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x02)) # mov eax,[r10]
    Emit-StoreEaxFrame -SlotPosition ($ImageBaseSlot + 0x40) # scratch: begin RVA
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x4A,0x04)) # mov ecx,[r10+4]
    Emit-StoreEcxFrame -SlotPosition ($ImageBaseSlot + 0x44) # scratch: end RVA
    Emit-Bytes -Bytes ([byte[]]@(0x39,0xC8)) # cmp eax,ecx
    Emit-JumpConditional -ConditionCode 0x83 -Label $FailLabel # jae invalid

    Emit-LoadRaxFrame -SlotPosition ($ContextStart + 0xF8) # captured RIP
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x2B,0x85)) # sub rax,[rbp+disp32]
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $ImageBaseSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x3B,0x02)) # cmp eax,[r10]
    Emit-JumpConditional -ConditionCode 0x82 -Label $FailLabel # jb begin
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x3B,0x42,0x04)) # cmp eax,[r10+4]
    Emit-JumpConditional -ConditionCode 0x83 -Label $FailLabel # jae end
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x42,0x08,0x85,0xC0)) # test unwind RVA
    Emit-JumpConditional -ConditionCode 0x84 -Label $FailLabel
}

function Emit-Win64D2DiagnosticMarker {
    param([int] $Value)
    Emit-PrintInteger -Node ([pscustomobject]@{ Kind='Integer'; Value=$Value })
}

function Emit-Win64OsUnwindD2Probe {
    param([object] $Node)

    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'sh_win64_os_unwind_d2_probe takes no arguments.'
    }

    $contextSize = 0x4D0
    $scratch = [int]$script:ActiveContext.ScratchPosition
    $guardStart = $scratch
    $contextStart = $guardStart + 0x10
    $contextEnd = $contextStart + $contextSize
    $guardEnd = $contextEnd
    $imageBaseSlot = $scratch + 0x500
    $functionEntrySlot = $scratch + 0x508
    $expectedRipSlot = $scratch + 0x510
    $expectedRspSlot = $scratch + 0x518
    $expectedRbpSlot = $scratch + 0x520
    $establisherSlot = $scratch + 0x528
    $diagnosticValueSlot = $scratch + 0x5C0
    $liveRspSlot = $scratch + 0x530
    $moduleHandleSlot = $scratch + 0x538
    $liveRbpSlot = $scratch + 0x540
    $handlerDataSlot = $scratch + 0x550
    $contextPointersSlot = $scratch + 0x580
    $requiredEnd = $scratch + 0x1010

    if (($contextStart % 16) -ne 0 -or ($guardStart % 8) -ne 0 -or
        ($contextEnd + 0x10) -gt $requiredEnd -or
        ($imageBaseSlot + 0x50) -gt $requiredEnd -or
        ($contextEnd + 0x10) -gt [int]$script:ActiveContext.FrameSize -or
        ($contextPointersSlot + 0x100) -gt $requiredEnd -or
        ($handlerDataSlot + 8) -gt $requiredEnd -or
        ($contextPointersSlot + 0x100) -gt [int]$script:ActiveContext.FrameSize -or
        ($handlerDataSlot + 8) -gt [int]$script:ActiveContext.FrameSize) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.2 CONTEXT/oracle storage exceeds the owning frame.'
    }

    $failLabel = New-UniqueLabel -Prefix 'os_unwind_d2_fail'
    $doneLabel = New-UniqueLabel -Prefix 'os_unwind_d2_done'
    $controlPcLabel = New-UniqueLabel -Prefix 'os_unwind_d2_body_pc'
    $guards = @(
        [pscustomobject]@{ Slot=$guardStart; Value=[UInt64]0x111CE0015AFECAFE },
        [pscustomobject]@{ Slot=($guardStart + 8); Value=[UInt64]0x222DF0026BDFD00D },
        [pscustomobject]@{ Slot=$guardEnd; Value=[UInt64]0x333EF0037CE0F11E },
        [pscustomobject]@{ Slot=($guardEnd + 8); Value=[UInt64]0x444FF0040DF1022F }
    )
    foreach ($guard in $guards) {
        Emit-StoreImm64Frame -SlotPosition ([int]$guard.Slot) -Value ([UInt64]$guard.Value)
    }

    # Independent caller oracle: read the actual saved frame chain before
    # invoking the OS. For this compiler's RBP frame, the caller's return
    # address is [RBP+8], its RBP is [RBP], and post-return RSP is RBP+16.
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x45,0x08)) # mov rax,[rbp+8]
    Emit-StoreRaxFrame -SlotPosition $expectedRipSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x45,0x00)) # mov rax,[rbp]
    Emit-StoreRaxFrame -SlotPosition $expectedRbpSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x45,0x10)) # lea rax,[rbp+16]
    Emit-StoreRaxFrame -SlotPosition $expectedRspSlot

    Emit-Win64D2DiagnosticMarker -Value 10 # before CONTEXT address construction
    Emit-LeaRaxFrame -SlotPosition $contextStart
    Emit-Bytes -Bytes ([byte[]]@(0xA8,0x0F)) # test al,0x0f
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlCaptureContext' -ParameterTypes @('PCONTEXT') -ReturnType 'VOID' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$contextStart }
    )
    Emit-LoadEaxFrame -SlotPosition ($contextStart + 0x30) # ContextFlags
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 20 # capture and ContextFlags check passed
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0x98) # Rsp
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xF8) # Rip
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    Emit-Win64D2DiagnosticMarker -Value 30 # captured CONTEXT passed sanity checks

    # RtlCaptureContext returns a PC immediately after the capture call, while
    # the caller's outgoing shadow area is still reserved. Normalize RIP/RSP
    # to a real instruction boundary in this same function body and to the
    # live frame stack state. All nonvolatile state, including RBP, is retained.
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xA0)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xE8)) # cmp captured RBP,live RBP
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 65 # captured RBP matches live frame
    Mark-CodeLabel -Label $controlPcLabel
    Emit-Bytes -Bytes ([byte[]]@(0x90)) # controlled body-state instruction
    Emit-LeaRaxCodeLabel -Label $controlPcLabel
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xF8) # normalized ControlPc
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0)) # mov rax,rsp
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98) # normalized body RSP
    Emit-Win64D2DiagnosticMarker -Value 66 # context now describes a controlled body PC/RSP

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
        @{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
    Emit-Win64D2DiagnosticMarker -Value 40 # lookup returned a non-null entry
    Emit-LoadRaxFrame -SlotPosition $imageBaseSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    # The function must resolve from this loaded image, not a neighboring
    # module or an accidentally stale image-base result.
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(
        @{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $imageBaseSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 50 # loaded image identity passed

    Emit-Win64OsUnwindD2ValidateRuntimeFunction -ContextStart $contextStart -ImageBaseSlot $imageBaseSlot -FunctionEntrySlot $functionEntrySlot -FailLabel $failLabel
    Emit-Win64D2DiagnosticMarker -Value 60 # runtime-function validator completed

    # Record live RSP, then ask the Windows x64 unwinder to update only the
    # bounded CONTEXT record. No handler or context-pointer callback is used.
    # Diagnostic-only, SDK-opaque zeroed KNONVOLATILE_CONTEXT_POINTERS storage.
    # This checks the optional non-null output path without interpreting its fields.
    for($pointerIndex=0;$pointerIndex -lt 32;$pointerIndex++){
        Emit-StoreImm64Frame -SlotPosition ($contextPointersSlot+($pointerIndex*8)) -Value ([UInt64]0)
    }
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0)) # mov rax,rsp
    Emit-StoreRaxFrame -SlotPosition $liveRspSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE8)) # mov rax,rbp
    Emit-StoreRaxFrame -SlotPosition $liveRbpSlot
    # Independently read the loaded image's UNWIND_INFO through the same
    # ImageBase/UnwindData addresses supplied to RtlVirtualUnwind. This proves
    # that the OS call will see the mapped metadata, not just the file bytes.
    Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8B,0x95)) # mov r10,[rbp+FunctionEntrySlot]
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $functionEntrySlot)
    Emit-Bytes -Bytes ([byte[]]@(0x41,0x8B,0x42,0x08)) # mov eax,[r10+8] UnwindData RVA
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x8D)) # mov rcx,[rbp+ImageBaseSlot]
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $imageBaseSlot)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC8)) # add rax,rcx
    Emit-Bytes -Bytes ([byte[]]@(0x8B,0x08)) # mov ecx,[rax] UNWIND_INFO header
    Emit-Bytes -Bytes ([byte[]]@(0x81,0xF9))
    Emit-I32 -Value 0x05041501 # version=1, prolog=21, codes=4, frame=RBP
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x40,0x04)) # mov rax,[rax+4] unwind code bytes
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]0x5001030402240115))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 75 # loaded UNWIND_INFO header and code slots match PE oracle

    Emit-StoreImm64Frame -SlotPosition $establisherSlot -Value ([UInt64]0x123456789ABCDEF0) # EstablisherFrame output-slot canary
    Emit-StoreImm64Frame -SlotPosition $handlerDataSlot -Value ([UInt64]0) # HandlerData output slot
    Emit-Win64D2DiagnosticMarker -Value 70 # immediately before RtlVirtualUnwind (non-null ContextPointers)
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameQword'; SlotPosition=$functionEntrySlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextStart },
        @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
        @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0)) # UNW_FLAG_NHANDLER => no routine
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 80 # RtlVirtualUnwind returned expected no-handler result
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0)) # live RSP is unchanged
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveRspSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 85 # live RSP is unchanged after API return

    $establisherRbpMatch = New-UniqueLabel -Prefix 'os_unwind_d2_establisher_rbp'
    $establisherRspMatch = New-UniqueLabel -Prefix 'os_unwind_d2_establisher_rsp'
    $establisherCallerRbpMatch = New-UniqueLabel -Prefix 'os_unwind_d2_establisher_caller_rbp'
    $establisherCallerRspMatch = New-UniqueLabel -Prefix 'os_unwind_d2_establisher_caller_rsp'
    $establisherChecked = New-UniqueLabel -Prefix 'os_unwind_d2_establisher_checked'
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveRbpSlot)
    Emit-JumpConditional -ConditionCode 0x84 -Label $establisherRbpMatch
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveRspSlot)
    Emit-JumpConditional -ConditionCode 0x84 -Label $establisherRspMatch
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $expectedRbpSlot)
    Emit-JumpConditional -ConditionCode 0x84 -Label $establisherCallerRbpMatch
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $expectedRspSlot)
    Emit-JumpConditional -ConditionCode 0x84 -Label $establisherCallerRspMatch
    Emit-Win64D2DiagnosticMarker -Value 89 # EstablisherFrame matches none of the independent stack/frame candidates
    $diagnosticNode = [pscustomobject]@{ Kind='Variable'; Type='Integer'; Slot=[int](($diagnosticValueSlot-0x80)/16) }
    foreach($diagnosticSlot in @($establisherSlot,$liveRbpSlot,$liveRspSlot,$expectedRbpSlot,$expectedRspSlot)){
        Emit-LoadEaxFrame -SlotPosition $diagnosticSlot
        Emit-StoreEaxFrame -SlotPosition $diagnosticValueSlot
        Emit-PrintInteger -Node $diagnosticNode
    }
    Emit-Jump -Label $failLabel
    Mark-CodeLabel -Label $establisherRbpMatch
    Emit-Win64D2DiagnosticMarker -Value 86 # EstablisherFrame matches the current frame pointer
    Emit-Jump -Label $establisherChecked
    Mark-CodeLabel -Label $establisherRspMatch
    Emit-Win64D2DiagnosticMarker -Value 87 # EstablisherFrame matches the live RSP snapshot
    Emit-Jump -Label $failLabel
    Mark-CodeLabel -Label $establisherCallerRbpMatch
    Emit-Win64D2DiagnosticMarker -Value 88 # EstablisherFrame matches recovered caller RBP
    Emit-Jump -Label $failLabel
    Mark-CodeLabel -Label $establisherCallerRspMatch
    Emit-Win64D2DiagnosticMarker -Value 89 # EstablisherFrame matches recovered caller RSP
    Emit-Jump -Label $failLabel
    Mark-CodeLabel -Label $establisherChecked
    Emit-Win64D2DiagnosticMarker -Value 90 # live stack and establisher-frame checks passed

    foreach ($field in @(
        [pscustomobject]@{ Expected=$expectedRipSlot; Actual=($contextStart + 0xF8); Name='RIP' },
        [pscustomobject]@{ Expected=$expectedRspSlot; Actual=($contextStart + 0x98); Name='RSP' },
        [pscustomobject]@{ Expected=$expectedRbpSlot; Actual=($contextStart + 0xA0); Name='RBP' }
    )) {
        Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Win64D2DiagnosticMarker -Value 100 # caller RIP/RSP/RBP oracle comparisons passed
    foreach ($guard in $guards) {
        Emit-LoadRaxFrame -SlotPosition ([int]$guard.Slot)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$guard.Value))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Win64D2DiagnosticMarker -Value 110 # all four context canaries remain intact
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Mark-CodeLabel -Label $doneLabel
}

function Emit-Win64OsUnwindD3SetSentinels {
    param([string] $Kind)
    $sets = @{
        Outer = @(
            [UInt64]0x1122334455667788,[UInt64]0x2233445566778899,[UInt64]0x33445566778899AA,
            [UInt64]0x445566778899AABB,[UInt64]0x5566778899AABBCC,[UInt64]0x66778899AABBCCDD,
            [UInt64]0x778899AABBCCDDEE
        )
        Inner = @(
            [Convert]::ToUInt64('A112233445566778',16),[Convert]::ToUInt64('A223344556677889',16),[Convert]::ToUInt64('A33445566778899A',16),
            [Convert]::ToUInt64('A445566778899AAB',16),[Convert]::ToUInt64('A5566778899AABBC',16),[Convert]::ToUInt64('A66778899AABBCCD',16),
            [Convert]::ToUInt64('A778899AABBCCDDE',16)
        )
    }
    if (-not $sets.ContainsKey($Kind)) { throw "Unknown D.3 nonvolatile sentinel set '$Kind'." }
    $loadOpcodes = @(
        [byte[]]@(0x48,0xBB), # RBX
        [byte[]]@(0x48,0xBE), # RSI
        [byte[]]@(0x48,0xBF), # RDI
        [byte[]]@(0x49,0xBC), # R12
        [byte[]]@(0x49,0xBD), # R13
        [byte[]]@(0x49,0xBE), # R14
        [byte[]]@(0x49,0xBF)  # R15
    )
    for ($i=0; $i -lt $sets[$Kind].Count; $i++) {
        Emit-Bytes -Bytes $loadOpcodes[$i]
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$sets[$Kind][$i]))
    }
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
}

function Emit-Win64OsUnwindD3Runner {
    param([object] $Node)
    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'sh_win64_os_unwind_d3_runner takes no arguments.'
    }
    $targetName = 'd3_outer'
    if (-not $script:Functions.ContainsKey($targetName)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "D.3 runner requires a generated zero-argument function named '$targetName'."
    }
    if ($script:Functions[$targetName].Parameters.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "D.3 runner target '$targetName' must not declare parameters."
    }
    # The generated direct-call contract reserves the ordinary 32-byte home
    # area. The nested test frames own and restore their nonvolatile registers.
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xEC,0x20))
    Emit-CallFunction -Name $targetName
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC4,0x20))
}

function Emit-Win64OsUnwindD3Probe {
    param([object] $Node)

    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Line -Message 'sh_win64_os_unwind_d3_probe takes no arguments.'
    }
    $outerName = 'd3_outer'
    if (-not $script:Functions.ContainsKey($outerName)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "D.3 probe requires a generated function named '$outerName'."
    }
    $outerContext = $script:Functions[$outerName].Context
    if ($null -eq $outerContext -or $null -eq $outerContext.NonvolatileSaveRecords -or @($outerContext.NonvolatileSaveRecords).Count -ne 7) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 outer frame did not receive the seven-register unwind-save prologue.'
    }

    $contextSize = 0x4D0
    $scratch = [int]$script:ActiveContext.ScratchPosition
    $guardStart = $scratch
    $contextStart = $guardStart + 0x10
    $contextEnd = $contextStart + $contextSize
    $guardEnd = $contextEnd
    $imageBaseSlot = $scratch + 0x500
    $functionEntrySlot = $scratch + 0x508
    $expectedInnerRipSlot = $scratch + 0x510
    $expectedInnerRspSlot = $scratch + 0x518
    $expectedInnerRbpSlot = $scratch + 0x520
    $expectedMainRipSlot = $scratch + 0x528
    $expectedMainRspSlot = $scratch + 0x530
    $expectedMainRbpSlot = $scratch + 0x538
    $establisherSlot = $scratch + 0x540
    $liveRspSlot = $scratch + 0x548
    $moduleHandleSlot = $scratch + 0x550
    $failureCodeSlot = $scratch + 0x558
    $expectedRegisterBase = $scratch + 0x560
    $contextPointersSlot = $scratch + 0x5A0
    $handlerDataSlot = $scratch + 0x6A0
    $requiredEnd = $scratch + 0x1010
    if (($contextStart % 16) -ne 0 -or
        ($contextEnd + 0x10) -gt $requiredEnd -or
        ($expectedRegisterBase + 0x38) -gt $requiredEnd -or
        ($failureCodeSlot + 8) -gt $requiredEnd -or
        ($contextPointersSlot + 0x100) -gt $requiredEnd -or
        ($handlerDataSlot + 8) -gt $requiredEnd -or
        ($contextEnd + 0x10) -gt [int]$script:ActiveContext.FrameSize -or
        ($contextPointersSlot + 0x100) -gt [int]$script:ActiveContext.FrameSize -or
        ($handlerDataSlot + 8) -gt [int]$script:ActiveContext.FrameSize) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 CONTEXT/oracle storage exceeds the owning frame.'
    }

    $failLabel = New-UniqueLabel -Prefix 'os_unwind_d3_fail'
    $doneLabel = New-UniqueLabel -Prefix 'os_unwind_d3_done'
    $controlPcLabel = New-UniqueLabel -Prefix 'os_unwind_d3_body_pc'
    $guards = @(
        [pscustomobject]@{ Slot=$guardStart; Value=[UInt64]0x111CE0015AFECAFE },
        [pscustomobject]@{ Slot=($guardStart + 8); Value=[UInt64]0x222DF0026BDFD00D },
        [pscustomobject]@{ Slot=$guardEnd; Value=[UInt64]0x333EF0037CE0F11E },
        [pscustomobject]@{ Slot=($guardEnd + 8); Value=[UInt64]0x444FF0040DF1022F }
    )
    foreach ($guard in $guards) {
        Emit-StoreImm64Frame -SlotPosition ([int]$guard.Slot) -Value ([UInt64]$guard.Value)
    }

    # Temporary D.3 diagnostic: report the last phase reached on failure.
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]10)

    # D.3 rebases RBP to the low address of the allocated frame. The
    # caller's saved RBP and return address therefore live at
    # [RBP+FrameSize] and [RBP+FrameSize+8], not at [RBP] and [RBP+8].
    $innerFunction = $script:Functions['d3_inner']
    if ($null -eq $innerFunction -or
        -not [object]::ReferenceEquals($script:ActiveContext,$innerFunction.Context)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 live-frame oracle must be emitted inside d3_inner.'
    }
    $innerContext = $script:ActiveContext
    $innerFrameSize = [int]$innerContext.FrameSize
    $outerFrameSize = [int]$outerContext.FrameSize
    if ($innerFrameSize -le 0 -or $outerFrameSize -le 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 live-frame oracle requires finalized nonzero inner and outer frame sizes.'
    }

    # Snapshot d3_inner -> d3_outer from the physical saved-frame record.
    # R10 points to d3_inner's pushed old RBP (the d3_outer frame register).
    Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8D,0x95)) # lea r10,[rbp+innerFrameSize]
    Emit-I32 -Value $innerFrameSize
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x42,0x08)) # mov rax,[r10+8] inner caller RIP
    Emit-StoreRaxFrame -SlotPosition $expectedInnerRipSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02)) # mov rax,[r10] inner caller RBP = d3_outer frame register
    Emit-StoreRaxFrame -SlotPosition $expectedInnerRbpSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8D,0x42,0x10)) # lea rax,[r10+16] inner caller RSP
    Emit-StoreRaxFrame -SlotPosition $expectedInnerRspSlot

    # The saved value is d3_outer's post-allocation frame register. Its own
    # pushed caller RBP and return address are one outer FrameSize above it.
    Emit-Bytes -Bytes ([byte[]]@(0x4D,0x8B,0x1A)) # mov r11,[r10] (d3_outer frame register)
    Emit-Bytes -Bytes ([byte[]]@(0x4D,0x8D,0x9B)) # lea r11,[r11+outerFrameSize]
    Emit-I32 -Value $outerFrameSize
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x43,0x08)) # mov rax,[r11+8] original caller RIP
    Emit-StoreRaxFrame -SlotPosition $expectedMainRipSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x03)) # mov rax,[r11] original caller RBP
    Emit-StoreRaxFrame -SlotPosition $expectedMainRbpSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8D,0x43,0x10)) # lea rax,[r11+16] original caller RSP
    Emit-StoreRaxFrame -SlotPosition $expectedMainRspSlot

    Emit-LeaRaxFrame -SlotPosition $contextStart
    Emit-Bytes -Bytes ([byte[]]@(0xA8,0x0F))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlCaptureContext' -ParameterTypes @('PCONTEXT') -ReturnType 'VOID' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$contextStart }
    )

    Emit-LoadEaxFrame -SlotPosition ($contextStart + 0x30)
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0x98)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xF8)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    # RtlCaptureContext records the state of its call boundary, including the
    # diagnostic call's outgoing home area. Match D.2's proven normalization:
    # retain the captured nonvolatile state, but set ControlPc to a controlled
    # body instruction and RSP to the live body stack pointer before lookup.
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xA0) # captured RBP
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xE8)) # cmp rax,rbp
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 217 # captured RBP equals live D.3 frame
    Mark-CodeLabel -Label $controlPcLabel
    Emit-Bytes -Bytes ([byte[]]@(0x90)) # controlled body-state instruction
    Emit-LeaRaxCodeLabel -Label $controlPcLabel
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xF8) # normalized ControlPc
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0)) # mov rax,rsp
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98) # normalized body RSP
    Emit-Win64D2DiagnosticMarker -Value 218 # D.3 context now describes controlled body PC/RSP

    # D.3 independent live inner-frame save-slot oracle. First prove that the
    # seven physical qwords written by d3_inner's prologue are the expected
    # d3_outer sentinels. This separates a bad save/prologue address from a
    # bad UWOP_SAVE_NONVOL decode by RtlVirtualUnwind.
    $innerSaveRecords = @($innerContext.NonvolatileSaveRecords)
    $registerNames = @('RBX','RSI','RDI','R12','R13','R14','R15')
    $outerSentinels = @(
        [UInt64]0x1122334455667788,[UInt64]0x2233445566778899,[UInt64]0x33445566778899AA,
        [UInt64]0x445566778899AABB,[UInt64]0x5566778899AABBCC,[UInt64]0x66778899AABBCCDD,
        [UInt64]0x778899AABBCCDDEE
    )
    if ($innerSaveRecords.Count -ne $registerNames.Count) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 inner frame does not have exactly seven nonvolatile save records.'
    }
    for ($saveIndex=0; $saveIndex -lt $registerNames.Count; $saveIndex++) {
        $saveMatches = @($innerSaveRecords | Where-Object { $_.Register -ceq $registerNames[$saveIndex] })
        if ($saveMatches.Count -ne 1) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("D.3 inner frame has no unique save record for {0}." -f $registerNames[$saveIndex])
        }
        $saveRecord = $saveMatches[0]
        $savedFrameOffset = [long]$saveRecord.SlotPosition
        if ($savedFrameOffset -lt 0 -or ($savedFrameOffset + 8) -gt [long]$innerContext.FrameSize -or
            ($saveRecord.SlotPosition % 8) -ne 0 -or
            ($saveRecord.SlotPosition + 8) -gt $innerContext.FrameSize) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("D.3 inner {0} save-slot address is outside the live frame." -f $registerNames[$saveIndex])
        }
        Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64](130 + $saveIndex))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x85)) # mov rax,[rbp+savedFrameOffset]
        Emit-I32 -Value ([int]$savedFrameOffset)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$outerSentinels[$saveIndex]))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8)) # cmp rax,rcx
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-Win64D2DiagnosticMarker -Value 225 # all seven physical inner-frame save slots match the outer sentinels

    Emit-Win64D2DiagnosticMarker -Value 210 # CONTEXT capture and initial fields are valid
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]20)
    # First lookup/unwind: d3_inner -> d3_outer.
    Emit-Win64D2DiagnosticMarker -Value 212 # immediately before first RtlLookupFunctionEntry
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
        @{ Kind='Null' }
    )
    Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
    Emit-Win64D2DiagnosticMarker -Value 211 # RtlLookupFunctionEntry returned to generated code
    Emit-LoadRaxFrame -SlotPosition $functionEntrySlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]21)
    Emit-Win64D2DiagnosticMarker -Value 216 # immediately before first GetModuleHandleA
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(@{ Kind='Null' })
    Emit-StoreRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Win64D2DiagnosticMarker -Value 213 # GetModuleHandleA returned to generated code
    Emit-LoadRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $imageBaseSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 214 # first image identity accepted
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]22)
    Emit-Win64D2DiagnosticMarker -Value 215 # entering first bounded metadata validation
    Emit-Win64OsUnwindD2ValidateRuntimeFunction -ContextStart $contextStart -ImageBaseSlot $imageBaseSlot -FunctionEntrySlot $functionEntrySlot -FailLabel $failLabel
    Emit-Win64D2DiagnosticMarker -Value 220 # first function lookup and runtime metadata validation passed


    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]30)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0))
    Emit-StoreRaxFrame -SlotPosition $liveRspSlot
        # Pass writable, zero-initialized, bounded storage for the optional
    # 0x100-byte AMD64 KNONVOLATILE_CONTEXT_POINTERS record. The post-call
    # RBX pointer diagnostic below uses the SDK-compatible integer-union slot
    # at offset 0x98 and compares it with the independently planned frame slot.
    for($pointerIndex=0;$pointerIndex -lt 32;$pointerIndex++){
        Emit-StoreImm64Frame -SlotPosition ($contextPointersSlot+($pointerIndex*8)) -Value ([UInt64]0)
    }
Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]40)
Emit-StoreImm64Frame -SlotPosition $handlerDataSlot -Value ([UInt64]0) # HandlerData output slot
    Emit-Win64D2DiagnosticMarker -Value 230 # immediately before first RtlVirtualUnwind

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameQword'; SlotPosition=$functionEntrySlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextStart },
        @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
        @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 240 # first RtlVirtualUnwind returned
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]50)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0,0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveRspSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xE8))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    $fieldIndex = 0
    foreach ($field in @(
        [pscustomobject]@{ Expected=$expectedInnerRipSlot; Actual=($contextStart + 0xF8) },
        [pscustomobject]@{ Expected=$expectedInnerRspSlot; Actual=($contextStart + 0x98) },
        [pscustomobject]@{ Expected=$expectedInnerRbpSlot; Actual=($contextStart + 0xA0) }
    )) {
        Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64](51 + $fieldIndex))
        Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
        $fieldIndex++
    }

    Emit-Win64D2DiagnosticMarker -Value 250 # first RIP/RSP/RBP and EstablisherFrame oracle passed

    # Independently inspect the OS-produced KNONVOLATILE_CONTEXT_POINTERS map.
    # AMD64 KNONVOLATILE_CONTEXT_POINTERS begins with 16 floating-context
    # pointers (0x80 bytes), followed by IntegerContext[16]. RAX, RCX, RDX,
    # RBX therefore places the RBX pointer at 0x80 + 3*8 = 0x98.
    # This separates bad UWOP_SAVE_NONVOL address recovery from a bad CONTEXT
    # register result without deriving the expected address from the unwinder.
    $innerRbxRecord = @($innerSaveRecords | Where-Object { $_.Register -ceq 'RBX' })
    if ($innerRbxRecord.Count -ne 1) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 cannot resolve the unique inner RBX save record for ContextPointers validation.'
    }
    $innerRbxDisp = [long]$innerRbxRecord[0].SlotPosition
    $expectedRbxPointerSlot = $expectedRegisterBase
    $actualRbxPointerSlot = $expectedRegisterBase + 8
    $pointerMatchLabel = New-UniqueLabel -Prefix 'd3_context_pointers_rbx_match'
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x85)) # lea rax,[rbp+innerRbxDisp]
    Emit-I32 -Value ([int]$innerRbxDisp)
    Emit-StoreRaxFrame -SlotPosition $expectedRbxPointerSlot
    Emit-LoadRaxFrame -SlotPosition ($contextPointersSlot + 0x98)
    Emit-StoreRaxFrame -SlotPosition $actualRbxPointerSlot
    Emit-LoadRaxFrame -SlotPosition $expectedRbxPointerSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $actualRbxPointerSlot)
    Emit-JumpConditional -ConditionCode 0x84 -Label $pointerMatchLabel

    # On mismatch, print both 64-bit addresses as low/high DWORDs. This
    # identifies whether the OS points at a different in-frame slot, a caller
    # slot, or leaves the RBX pointer null; the failing phase remains 59.
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]59)
    Emit-Win64D2DiagnosticMarker -Value 251 # actual ContextPointers.Rbx low DWORD follows
    Emit-PrintFrameDword -SlotPosition $actualRbxPointerSlot
    Emit-Win64D2DiagnosticMarker -Value 252 # actual ContextPointers.Rbx high DWORD follows
    Emit-PrintFrameDword -SlotPosition ($actualRbxPointerSlot + 4)
    Emit-Win64D2DiagnosticMarker -Value 253 # expected inner RBX save-slot low DWORD follows
    Emit-PrintFrameDword -SlotPosition $expectedRbxPointerSlot
    Emit-Win64D2DiagnosticMarker -Value 254 # expected inner RBX save-slot high DWORD follows
    Emit-PrintFrameDword -SlotPosition ($expectedRbxPointerSlot + 4)
    Emit-Jump -Label $failLabel

    Mark-CodeLabel -Label $pointerMatchLabel
    Emit-Win64D2DiagnosticMarker -Value 255 # OS ContextPointers.Rbx identifies the exact inner RBX save slot

    # The first unwind must restore the outer function's saved nonvolatile
    # values, which are the explicit D.3 outer sentinels.
    $outerSentinels = @(
        [UInt64]0x1122334455667788,[UInt64]0x2233445566778899,[UInt64]0x33445566778899AA,
        [UInt64]0x445566778899AABB,[UInt64]0x5566778899AABBCC,[UInt64]0x66778899AABBCCDD,
        [UInt64]0x778899AABBCCDDEE
    )
    $contextRegisterOffsets = @(0x90,0xA8,0xB0,0xD8,0xE0,0xE8,0xF0)
    for ($i=0; $i -lt $outerSentinels.Count; $i++) {
        Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64](60 + $i))
        Emit-LoadRaxFrame -SlotPosition ($contextStart + $contextRegisterOffsets[$i])
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$outerSentinels[$i]))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Win64D2DiagnosticMarker -Value 260 # all seven outer nonvolatile sentinels passed

    # Independently read the original caller's seven nonvolatile values from
    # d3_outer's UWOP_SAVE_NONVOL locations before performing the second unwind.
    $outerFrameSize = [int]$outerContext.FrameSize
    $outerSaveBase = [int]$outerContext.ScratchPosition + 0x800
    $registerNames = @('RBX','RSI','RDI','R12','R13','R14','R15')
    if (@($outerContext.NonvolatileSaveRecords).Count -ne 7) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 outer frame has an incomplete nonvolatile save description.'
    }
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xA0)
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC2)) # mov r10,rax (outer RBP)
    for ($i=0; $i -lt 7; $i++) {
        $slotPosition = $outerSaveBase + ($i * 8)
        $disp = [long]$slotPosition
        if ($disp -lt 0 -or ($disp + 8) -gt [long]$outerFrameSize -or ($slotPosition % 8) -ne 0) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.3 saved nonvolatile oracle slot is outside the outer frame.'
        }
        $expectedSlot = $expectedRegisterBase + ($i * 8)
        Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x82)) # mov rax,[r10+disp32]
        Emit-I32 -Value $disp
        Emit-StoreRaxFrame -SlotPosition $expectedSlot
    }

    Emit-Win64D2DiagnosticMarker -Value 270 # original caller save-slot oracle is ready
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]70)
    # Second lookup/unwind: the recovered d3_outer context -> __entry.
    Emit-Win64D2DiagnosticMarker -Value 271 # immediately before second RtlLookupFunctionEntry
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
        @{ Kind='Null' }
    )
    # Preserve the native return before the diagnostic marker: marker emission
    # performs another call and is allowed to clobber volatile RAX.
    Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
    Emit-Win64D2DiagnosticMarker -Value 272 # second RtlLookupFunctionEntry returned
    Emit-LoadRaxFrame -SlotPosition $functionEntrySlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]71)
    Emit-Win64D2DiagnosticMarker -Value 273 # immediately before second GetModuleHandleA
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(@{ Kind='Null' })
    # Preserve HMODULE across the marker call before comparing it with the
    # ImageBase written by RtlLookupFunctionEntry.
    Emit-StoreRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Win64D2DiagnosticMarker -Value 274 # second GetModuleHandleA returned
    Emit-LoadRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $imageBaseSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]72)
    Emit-Win64D2DiagnosticMarker -Value 275 # second image identity comparison passed
    Emit-Win64OsUnwindD2ValidateRuntimeFunction -ContextStart $contextStart -ImageBaseSlot $imageBaseSlot -FunctionEntrySlot $functionEntrySlot -FailLabel $failLabel
    Emit-Win64D2DiagnosticMarker -Value 280 # second function lookup and runtime metadata validation passed


    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]80)
    # The second establisher frame must be the outer frame pointer recorded
    # directly from the physical RBP chain.
    Emit-LoadRaxFrame -SlotPosition $expectedInnerRbpSlot
    Emit-StoreRaxFrame -SlotPosition $expectedInnerRbpSlot # named slot now holds outer RBP oracle
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0))
    Emit-StoreRaxFrame -SlotPosition $liveRspSlot
        for($pointerIndex=0;$pointerIndex -lt 32;$pointerIndex++){
        Emit-StoreImm64Frame -SlotPosition ($contextPointersSlot+($pointerIndex*8)) -Value ([UInt64]0)
    }
Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]90)
Emit-StoreImm64Frame -SlotPosition $handlerDataSlot -Value ([UInt64]0) # HandlerData output slot
    Emit-Win64D2DiagnosticMarker -Value 290 # immediately before second RtlVirtualUnwind

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameQword'; SlotPosition=$functionEntrySlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextStart },
        @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
        @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value 300 # second RtlVirtualUnwind returned
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]100)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0,0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveRspSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $establisherSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $expectedInnerRbpSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]101)
    foreach ($field in @(
        [pscustomobject]@{ Expected=$expectedMainRipSlot; Actual=($contextStart + 0xF8) },
        [pscustomobject]@{ Expected=$expectedMainRspSlot; Actual=($contextStart + 0x98) },
        [pscustomobject]@{ Expected=$expectedMainRbpSlot; Actual=($contextStart + 0xA0) }
    )) {
        Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Win64D2DiagnosticMarker -Value 310 # second RIP/RSP/RBP and EstablisherFrame oracle passed

    # The second unwind restores the exact seven original nonvolatile values
    # that d3_outer saved in its own prologue.
    for ($i=0; $i -lt 7; $i++) {
        $expectedSlot = $expectedRegisterBase + ($i * 8)
        Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64](110 + $i))
        Emit-Win64D2DiagnosticMarker -Value (320 + $i) # final caller GPR check follows
        Emit-LoadRaxFrame -SlotPosition $expectedSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        $fieldOffset = $contextStart + $contextRegisterOffsets[$i]
        Emit-I32 -Value (Get-FrameDisp -SlotPosition $fieldOffset)
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]120)
    foreach ($guard in $guards) {
        Emit-LoadRaxFrame -SlotPosition ([int]$guard.Slot)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$guard.Value))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $failureCodeSlot
    Mark-CodeLabel -Label $doneLabel
}


function Emit-Win64OsUnwindD4Probe {
    param([object] $Node)

    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'sh_win64_os_unwind_d4_probe takes no arguments.'
    }

    $innerFunction = $script:Functions['d4_inner']
    if ($null -eq $innerFunction -or
        -not [object]::ReferenceEquals($script:ActiveContext,$innerFunction.Context)) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.4 control-PC matrix must be emitted inside d4_inner.'
    }
    $innerContext = $script:ActiveContext
    $innerFrameSize = [int]$innerContext.FrameSize
    $saveRecords = @($innerContext.NonvolatileSaveRecords)
    if ($innerContext.PrologueSize -ne 73 -or
        [int]$innerContext.StackAllocCodeOffset -ne 21 -or
        [int]$innerContext.FramePointerSetCodeOffset -ne 24 -or
        $saveRecords.Count -ne 7) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.4 requires the qualified 73-byte seven-save D.3 prologue shape.'
    }

    $registerSpecs = @(
        [pscustomobject]@{ Register='RBX'; ContextOffset=0x90; Outer=[UInt64]0x1122334455667788; Inner=[Convert]::ToUInt64('A112233445566778',16); RestoreOrder=6 },
        [pscustomobject]@{ Register='RSI'; ContextOffset=0xA8; Outer=[UInt64]0x2233445566778899; Inner=[Convert]::ToUInt64('A223344556677889',16); RestoreOrder=5 },
        [pscustomobject]@{ Register='RDI'; ContextOffset=0xB0; Outer=[UInt64]0x33445566778899AA; Inner=[Convert]::ToUInt64('A33445566778899A',16); RestoreOrder=4 },
        [pscustomobject]@{ Register='R12'; ContextOffset=0xD8; Outer=[UInt64]0x445566778899AABB; Inner=[Convert]::ToUInt64('A445566778899AAB',16); RestoreOrder=3 },
        [pscustomobject]@{ Register='R13'; ContextOffset=0xE0; Outer=[UInt64]0x5566778899AABBCC; Inner=[Convert]::ToUInt64('A5566778899AABBC',16); RestoreOrder=2 },
        [pscustomobject]@{ Register='R14'; ContextOffset=0xE8; Outer=[UInt64]0x66778899AABBCCDD; Inner=[Convert]::ToUInt64('A66778899AABBCCD',16); RestoreOrder=1 },
        [pscustomobject]@{ Register='R15'; ContextOffset=0xF0; Outer=[UInt64]0x778899AABBCCDDEE; Inner=[Convert]::ToUInt64('A778899AABBCCDDE',16); RestoreOrder=0 }
    )
    $prologueOffsets = @(0,1,4,9,14,21,24,31,38,45,52,59,66,73)
    $expectedSaveOffsets = @(31,38,45,52,59,66,73)
    for ($saveIndex=0; $saveIndex -lt 7; $saveIndex++) {
        $record = @($saveRecords | Where-Object { $_.Register -ceq $registerSpecs[$saveIndex].Register })
        if ($record.Count -ne 1 -or [int]$record[0].CodeOffset -ne $expectedSaveOffsets[$saveIndex] -or
            [int]$record[0].SlotPosition -lt 0 -or
            ([int]$record[0].SlotPosition + 8) -gt $innerFrameSize) {
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("D.4 requires one bounded {0} save at the expected prologue boundary." -f $registerSpecs[$saveIndex].Register)
        }
    }

    $contextSize = 0x4D0
    $scratch = [int]$innerContext.ScratchPosition
    $guardStart = $scratch
    $contextStart = $guardStart + 0x10
    $contextEnd = $contextStart + $contextSize
    $imageBaseSlot = $scratch + 0x500
    $functionEntrySlot = $scratch + 0x508
    $expectedRipSlot = $scratch + 0x510
    $expectedRspSlot = $scratch + 0x518
    $expectedRbpSlot = $scratch + 0x520
    $entryRspSlot = $scratch + 0x528
    $liveImageBaseSlot = $scratch + 0x530
    $handlerDataSlot = $scratch + 0x550
    $establisherSlot = $scratch + 0x558
    $contextPointersSlot = $scratch + 0x580
    $expectedRegisterBase = $scratch + 0x680
    $failureCodeSlot = $scratch + 0x6C0
    $requiredEnd = $scratch + 0x1010

    if (($contextStart % 16) -ne 0 -or ($guardStart % 8) -ne 0 -or
        ($contextEnd + 0x10) -gt $requiredEnd -or
        ($contextPointersSlot + 0x100) -gt $requiredEnd -or
        ($expectedRegisterBase + 0x38) -gt $requiredEnd -or
        ($failureCodeSlot + 8) -gt $requiredEnd -or
        ($requiredEnd) -gt $innerFrameSize) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.4 context, output and guard storage exceeds the owning frame.'
    }

    $failLabel = New-UniqueLabel -Prefix 'os_unwind_d4_fail'
    $doneLabel = New-UniqueLabel -Prefix 'os_unwind_d4_done'
    $bodyPcLabel = New-UniqueLabel -Prefix 'os_unwind_d4_body_pc'
    $guards = @(
        [pscustomobject]@{ Slot=$guardStart; Value=[Convert]::ToUInt64('D401CE0015AFECA1',16) },
        [pscustomobject]@{ Slot=($guardStart + 8); Value=[Convert]::ToUInt64('D402DF0026BDF0A2',16) },
        [pscustomobject]@{ Slot=$contextEnd; Value=[Convert]::ToUInt64('D403EF0037CEF1A3',16) },
        [pscustomobject]@{ Slot=($contextEnd + 8); Value=[Convert]::ToUInt64('D404FF0048DFF2A4',16) }
    )
    foreach ($guard in $guards) {
        Emit-StoreImm64Frame -SlotPosition ([int]$guard.Slot) -Value ([UInt64]$guard.Value)
    }

    # The current d4_inner frame is complete. Recover an independent oracle
    # directly from its physical saved RBP/return-address pair, not from the
    # CONTEXT later processed by RtlVirtualUnwind.
    Emit-Bytes -Bytes ([byte[]]@(0x4C,0x8D,0x95)) # lea r10,[rbp+innerFrameSize]
    Emit-I32 -Value $innerFrameSize
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x42,0x08)) # mov rax,[r10+8] entry RIP
    Emit-StoreRaxFrame -SlotPosition $expectedRipSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8B,0x02)) # mov rax,[r10] caller RBP
    Emit-StoreRaxFrame -SlotPosition $expectedRbpSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8D,0x42,0x10)) # lea rax,[r10+16] caller RSP after RET
    Emit-StoreRaxFrame -SlotPosition $expectedRspSlot
    Emit-Bytes -Bytes ([byte[]]@(0x49,0x8D,0x42,0x08)) # lea rax,[r10+8] function-entry RSP
    Emit-StoreRaxFrame -SlotPosition $entryRspSlot

    for ($registerIndex=0; $registerIndex -lt $registerSpecs.Count; $registerIndex++) {
        Emit-StoreImm64Frame -SlotPosition ($expectedRegisterBase + ($registerIndex * 8)) -Value ([UInt64]$registerSpecs[$registerIndex].Outer)
    }

    Emit-LeaRaxFrame -SlotPosition $contextStart
    Emit-Bytes -Bytes ([byte[]]@(0xA8,0x0F))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlCaptureContext' -ParameterTypes @('PCONTEXT') -ReturnType 'VOID' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$contextStart }
    )
    Emit-LoadEaxFrame -SlotPosition ($contextStart + 0x30)
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    # Pin the loaded image identity once. Every synthetic ControlPc below must
    # resolve through that image's static .pdata table.
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(
        @{ Kind='Null' }
    )
    Emit-StoreRaxFrame -SlotPosition $liveImageBaseSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    Mark-CodeLabel -Label $bodyPcLabel
    Emit-Bytes -Bytes ([byte[]]@(0x90)) # controlled body-state PC, after the complete prologue

    $cases = [System.Collections.Generic.List[object]]::new()
    foreach ($offset in $prologueOffsets) {
        $shape = if ($offset -eq 0) { 'Entry' }
            elseif ($offset -eq 1) { 'Pushed' }
            elseif ($offset -le 14) { 'PreAllocation' }
            elseif ($offset -eq 21) { 'AllocatedPreFramePointer' }
            else { 'Frame' }
        $cases.Add([pscustomobject]@{
            Name=("prologue+{0}" -f $offset); PcKind='FunctionOffset'; Offset=$offset
            Shape=$shape; RegisterState='Outer'; RestoredCount=0
        })
    }
    $cases.Add([pscustomobject]@{
        Name='function-body'; PcKind='Label'; Label=$bodyPcLabel
        Shape='Frame'; RegisterState='Inner'; RestoredCount=0
    })

    $restoreOrder = @('R15','R14','R13','R12','RDI','RSI','RBX')
    for ($restoreIndex=0; $restoreIndex -lt $restoreOrder.Count; $restoreIndex++) {
        $registerName = $restoreOrder[$restoreIndex]
        $epilogueLabel = "d4_inner_epilogue_mov_$($registerName.ToLowerInvariant())"
        $cases.Add([pscustomobject]@{
            Name=("epilogue-before-{0}" -f $registerName); PcKind='Label'; Label=$epilogueLabel
            Shape='Frame'; RegisterState='Epilogue'; RestoredCount=$restoreIndex
        })
    }
    $cases.Add([pscustomobject]@{
        Name='epilogue-add-rsp'; PcKind='Label'; Label='d4_inner_epilogue_add_rsp'
        Shape='Frame'; RegisterState='Epilogue'; RestoredCount=7
    })
    $cases.Add([pscustomobject]@{
        Name='epilogue-pop-rbp'; PcKind='Label'; Label='d4_inner_epilogue_pop_rbp'
        Shape='AfterAdd'; RegisterState='Epilogue'; RestoredCount=7
    })
    $cases.Add([pscustomobject]@{
        Name='epilogue-ret'; PcKind='Label'; Label='d4_inner_epilogue_ret'
        Shape='AfterPop'; RegisterState='Epilogue'; RestoredCount=7
    })

    for ($caseIndex=0; $caseIndex -lt $cases.Count; $caseIndex++) {
        $case = $cases[$caseIndex]
        Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64](700 + $caseIndex))

        if ($case.PcKind -ceq 'FunctionOffset') {
            Emit-LeaRaxCodeLabel -Label $innerFunction.Label
            if ([int]$case.Offset -ne 0) {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x05)) # add rax,imm32
                Emit-I32 -Value ([int]$case.Offset)
            }
        } else {
            Emit-LeaRaxCodeLabel -Label ([string]$case.Label)
        }
        Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xF8)

        switch ([string]$case.Shape) {
            'Entry' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $expectedRbpSlot
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'Pushed' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xE8,0x08)) # sub rax,8
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $expectedRbpSlot
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'PreAllocation' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xE8,0x08))
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xE8,0x08))
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'AllocatedPreFramePointer' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x2D)) # sub rax,frameSize+8
                Emit-I32 -Value ($innerFrameSize + 8)
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xE8,0x08))
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'Frame' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x2D))
                Emit-I32 -Value ($innerFrameSize + 8)
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x2D))
                Emit-I32 -Value ($innerFrameSize + 8)
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'AfterAdd' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xE8,0x08))
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-Bytes -Bytes ([byte[]]@(0x48,0x2D))
                Emit-I32 -Value ($innerFrameSize + 8)
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            'AfterPop' {
                Emit-LoadRaxFrame -SlotPosition $entryRspSlot
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)
                Emit-LoadRaxFrame -SlotPosition $expectedRbpSlot
                Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xA0)
            }
            default { throw "Internal D.4 test-generation error: unknown frame shape '$($case.Shape)'." }
        }

        for ($registerIndex=0; $registerIndex -lt $registerSpecs.Count; $registerIndex++) {
            $register = $registerSpecs[$registerIndex]
            $value = [UInt64]$register.Outer
            if ($case.RegisterState -ceq 'Inner') {
                $value = [UInt64]$register.Inner
            } elseif ($case.RegisterState -ceq 'Epilogue' -and [int]$register.RestoreOrder -ge [int]$case.RestoredCount) {
                $value = [UInt64]$register.Inner
            }
            Emit-StoreImm64Frame -SlotPosition ($contextStart + [int]$register.ContextOffset) -Value $value
        }

        Emit-StoreImm64Frame -SlotPosition $imageBaseSlot -Value ([UInt64]0)
        Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
            @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
            @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
            @{ Kind='Null' }
        )
        Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
        Emit-LoadRaxFrame -SlotPosition $functionEntrySlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

        Emit-LoadRaxFrame -SlotPosition $imageBaseSlot
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition $liveImageBaseSlot)
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

        Emit-Win64OsUnwindD2ValidateRuntimeFunction -ContextStart $contextStart -ImageBaseSlot $imageBaseSlot -FunctionEntrySlot $functionEntrySlot -FailLabel $failLabel

        for ($pointerIndex=0; $pointerIndex -lt 32; $pointerIndex++) {
            Emit-StoreImm64Frame -SlotPosition ($contextPointersSlot + ($pointerIndex * 8)) -Value ([UInt64]0)
        }
        Emit-StoreImm64Frame -SlotPosition $handlerDataSlot -Value ([UInt64]0)
        Emit-StoreImm64Frame -SlotPosition $establisherSlot -Value ([UInt64]0)

        Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
            @{ Kind='Immediate'; Value=0 },
            @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
            @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
            @{ Kind='FrameQword'; SlotPosition=$functionEntrySlot },
            @{ Kind='FrameAddress'; SlotPosition=$contextStart },
            @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
            @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
            @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
        )
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

        foreach ($field in @(
            [pscustomobject]@{ Expected=$expectedRipSlot; Actual=($contextStart + 0xF8) },
            [pscustomobject]@{ Expected=$expectedRspSlot; Actual=($contextStart + 0x98) },
            [pscustomobject]@{ Expected=$expectedRbpSlot; Actual=($contextStart + 0xA0) }
        )) {
            Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
            Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
        }

        for ($registerIndex=0; $registerIndex -lt $registerSpecs.Count; $registerIndex++) {
            $actualSlot = $contextStart + [int]$registerSpecs[$registerIndex].ContextOffset
            $expectedSlot = $expectedRegisterBase + ($registerIndex * 8)
            Emit-LoadRaxFrame -SlotPosition $expectedSlot
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $actualSlot)
            Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
        }

        Emit-Win64D2DiagnosticMarker -Value (500 + $caseIndex)
    }

    foreach ($guard in $guards) {
        Emit-LoadRaxFrame -SlotPosition ([int]$guard.Slot)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$guard.Value))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }

    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $failureCodeSlot
    Mark-CodeLabel -Label $doneLabel
}


function Emit-Win64OsUnwindD5Probe {
    param([object] $Node)

    if ($Node.Arguments.Count -ne 0) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'sh_win64_os_unwind_d5_probe takes no arguments.'
    }
    $context = $script:ActiveContext
    if ($null -eq $context -or [int]$context.FrameSize -le 0x1000) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.5 requires a function frame larger than one 4-KiB page.'
    }

    $frameSize = [int]$context.FrameSize
    $markerBase = if ($frameSize -gt 0x7FFF8) { 600 } else { 700 }
    $scratch = [int]$context.ScratchPosition
    $guardStart = $scratch
    $contextStart = $guardStart + 0x10
    $contextEnd = $contextStart + 0x4D0
    $imageBaseSlot = $scratch + 0x500
    $functionEntrySlot = $scratch + 0x508
    $expectedRipSlot = $scratch + 0x510
    $expectedRspSlot = $scratch + 0x518
    $expectedRbpSlot = $scratch + 0x520
    $moduleHandleSlot = $scratch + 0x528
    $handlerDataSlot = $scratch + 0x550
    $establisherSlot = $scratch + 0x558
    $contextPointersSlot = $scratch + 0x580
    $expectedRegisterBase = $scratch + 0x680
    $leafGuardBefore = $scratch + 0x6B8
    $leafReturnSlot = $scratch + 0x6C0
    $leafGuardAfter = $scratch + 0x6C8
    $expectedLeafRipSlot = $scratch + 0x6D0
    $expectedLeafRspSlot = $scratch + 0x6D8
    $failureCodeSlot = $scratch + 0x6E0
    $requiredEnd = $scratch + 0x1010

    if (($contextStart % 16) -ne 0 -or ($guardStart % 8) -ne 0 -or
        ($contextEnd + 0x10) -gt $requiredEnd -or
        ($contextPointersSlot + 0x100) -gt $requiredEnd -or
        ($expectedRegisterBase + 0x38) -gt $requiredEnd -or
        ($failureCodeSlot + 8) -gt $requiredEnd -or
        $requiredEnd -gt $frameSize) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'D.5 CONTEXT, leaf-stack and guard storage exceeds the owning frame.'
    }

    $failLabel = New-UniqueLabel -Prefix 'os_unwind_d5_fail'
    $doneLabel = New-UniqueLabel -Prefix 'os_unwind_d5_done'
    $bodyPcLabel = New-UniqueLabel -Prefix 'os_unwind_d5_body_pc'
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]($markerBase + 90))
    $guards = @(
        [pscustomobject]@{ Slot=$guardStart; Value=[Convert]::ToUInt64('D501CE0015AFECA1',16) },
        [pscustomobject]@{ Slot=($guardStart + 8); Value=[Convert]::ToUInt64('D502DF0026BDF0A2',16) },
        [pscustomobject]@{ Slot=$contextEnd; Value=[Convert]::ToUInt64('D503EF0037CEF1A3',16) },
        [pscustomobject]@{ Slot=($contextEnd + 8); Value=[Convert]::ToUInt64('D504FF0048DFF2A4',16) },
        [pscustomobject]@{ Slot=$leafGuardBefore; Value=[Convert]::ToUInt64('D505A10059AFECA5',16) },
        [pscustomobject]@{ Slot=$leafGuardAfter; Value=[Convert]::ToUInt64('D506B2006ABDF0A6',16) }
    )
    foreach ($guard in $guards) {
        Emit-StoreImm64Frame -SlotPosition ([int]$guard.Slot) -Value ([UInt64]$guard.Value)
    }

    # Independent physical caller oracle for the ordinary RBP-based frame:
    # caller RIP=[RBP+8], caller RBP=[RBP], and post-return RSP=RBP+16.
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x45,0x08))
    Emit-StoreRaxFrame -SlotPosition $expectedRipSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8B,0x45,0x00))
    Emit-StoreRaxFrame -SlotPosition $expectedRbpSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x8D,0x45,0x10))
    Emit-StoreRaxFrame -SlotPosition $expectedRspSlot

    Emit-LeaRaxFrame -SlotPosition $contextStart
    Emit-Bytes -Bytes ([byte[]]@(0xA8,0x0F))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlCaptureContext' -ParameterTypes @('PCONTEXT') -ReturnType 'VOID' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$contextStart }
    )
    Emit-LoadEaxFrame -SlotPosition ($contextStart + 0x30)
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition ($contextStart + 0xA0)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xE8))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    # Normalize to an instruction boundary in the current generated function
    # and its live post-prologue RSP. Keep the captured nonvolatile state.
    Emit-Win64D2DiagnosticMarker -Value ($markerBase + 1)
    Mark-CodeLabel -Label $bodyPcLabel
    Emit-Bytes -Bytes ([byte[]]@(0x90))
    Emit-LeaRaxCodeLabel -Label $bodyPcLabel
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xF8)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xE0))
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)

    $registerOffsets = @(0x90,0xA8,0xB0,0xD8,0xE0,0xE8,0xF0)
    for ($registerIndex=0; $registerIndex -lt $registerOffsets.Count; $registerIndex++) {
        Emit-LoadRaxFrame -SlotPosition ($contextStart + $registerOffsets[$registerIndex])
        Emit-StoreRaxFrame -SlotPosition ($expectedRegisterBase + ($registerIndex * 8))
    }

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(
        @{ Kind='Null' }
    )
    Emit-StoreRaxFrame -SlotPosition $moduleHandleSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel

    # First qualify the current large-frame function using the real Windows
    # function-table lookup. Save native return values before any diagnostics.
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
        @{ Kind='Null' }
    )
    Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
    Emit-LoadRaxFrame -SlotPosition $functionEntrySlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $imageBaseSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition $moduleHandleSlot)
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64OsUnwindD2ValidateRuntimeFunction -ContextStart $contextStart -ImageBaseSlot $imageBaseSlot -FunctionEntrySlot $functionEntrySlot -FailLabel $failLabel

    for ($pointerIndex=0; $pointerIndex -lt 32; $pointerIndex++) {
        Emit-StoreImm64Frame -SlotPosition ($contextPointersSlot + ($pointerIndex * 8)) -Value ([UInt64]0)
    }
    Emit-StoreImm64Frame -SlotPosition $handlerDataSlot -Value ([UInt64]0)
    Emit-StoreImm64Frame -SlotPosition $establisherSlot -Value ([UInt64]0)
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameQword'; SlotPosition=$functionEntrySlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextStart },
        @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
        @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    foreach ($field in @(
        [pscustomobject]@{ Expected=$expectedRipSlot; Actual=($contextStart + 0xF8) },
        [pscustomobject]@{ Expected=$expectedRspSlot; Actual=($contextStart + 0x98) },
        [pscustomobject]@{ Expected=$expectedRbpSlot; Actual=($contextStart + 0xA0) }
    )) {
        Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    for ($registerIndex=0; $registerIndex -lt $registerOffsets.Count; $registerIndex++) {
        Emit-LoadRaxFrame -SlotPosition ($expectedRegisterBase + ($registerIndex * 8))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ($contextStart + $registerOffsets[$registerIndex]))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-Win64D2DiagnosticMarker -Value ($markerBase + 2)
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]($markerBase + 91))

    # Leaf contract: __sharnou_chkstk is a real generated leaf routine that
    # has no .pdata row. RtlLookupFunctionEntry must return NULL for its PC.
    # Supply a bounded synthetic leaf stack whose top qword is a known return
    # address; the OS unwinder must emulate RET and preserve nonvolatile state.
    Emit-LeaRaxCodeLabel -Label $bodyPcLabel
    Emit-StoreRaxFrame -SlotPosition $leafReturnSlot
    Emit-LeaRaxCodeLabel -Label $bodyPcLabel
    Emit-StoreRaxFrame -SlotPosition $expectedLeafRipSlot
    Emit-LeaRaxFrame -SlotPosition $leafReturnSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x83,0xC0,0x08))
    Emit-StoreRaxFrame -SlotPosition $expectedLeafRspSlot

    Emit-StoreImm64Frame -SlotPosition ($contextStart + 0xF8) -Value ([UInt64]0)
    Emit-LeaRaxCodeLabel -Label '__sharnou_chkstk'
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0xF8)
    Emit-LeaRaxFrame -SlotPosition $leafReturnSlot
    Emit-StoreRaxFrame -SlotPosition ($contextStart + 0x98)

    $leafRegisterValues = @(
        [Convert]::ToUInt64('D511111111111111',16),
        [Convert]::ToUInt64('D522222222222222',16),
        [Convert]::ToUInt64('D533333333333333',16),
        [Convert]::ToUInt64('D544444444444444',16),
        [Convert]::ToUInt64('D555555555555555',16),
        [Convert]::ToUInt64('D566666666666666',16),
        [Convert]::ToUInt64('D577777777777777',16)
    )
    $leafRegisterOffsets = @(0x90,0xA8,0xB0,0xD8,0xE0,0xE8,0xF0)
    for ($registerIndex=0; $registerIndex -lt $leafRegisterOffsets.Count; $registerIndex++) {
        Emit-StoreImm64Frame -SlotPosition ($contextStart + $leafRegisterOffsets[$registerIndex]) -Value ([UInt64]$leafRegisterValues[$registerIndex])
    }
    Emit-StoreImm64Frame -SlotPosition ($contextStart + 0xA0) -Value ([Convert]::ToUInt64('D588888888888888',16))
    Emit-StoreImm64Frame -SlotPosition $imageBaseSlot -Value ([UInt64]0)
    Emit-StoreImm64Frame -SlotPosition $functionEntrySlot -Value ([UInt64]0)

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlLookupFunctionEntry' -ParameterTypes @('DWORD64','PDWORD64','PUNWIND_HISTORY_TABLE') -ReturnType 'PRUNTIME_FUNCTION' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='FrameAddress'; SlotPosition=$imageBaseSlot },
        @{ Kind='Null' }
    )
    Emit-StoreRaxFrame -SlotPosition $functionEntrySlot
    Emit-LoadRaxFrame -SlotPosition $functionEntrySlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-Win64D2DiagnosticMarker -Value ($markerBase + 3)
    Emit-StoreImm64Frame -SlotPosition $failureCodeSlot -Value ([UInt64]($markerBase + 92))

    # Use the explicitly verified main-module base for the NULL-function-entry
    # leaf case. The 8-position call remains lowered by the H.4.0-C planner.
    Emit-LoadRaxFrame -SlotPosition $moduleHandleSlot
    Emit-StoreRaxFrame -SlotPosition $imageBaseSlot
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'RtlVirtualUnwind' -ParameterTypes @('DWORD','DWORD64','DWORD64','PRUNTIME_FUNCTION','PCONTEXT','PVOID_PTR','PDWORD64','PKNONVOLATILE_CONTEXT_POINTERS') -ReturnType 'PEXCEPTION_ROUTINE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameQword'; SlotPosition=$imageBaseSlot },
        @{ Kind='FrameQword'; SlotPosition=($contextStart + 0xF8) },
        @{ Kind='Null' },
        @{ Kind='FrameAddress'; SlotPosition=$contextStart },
        @{ Kind='FrameAddress'; SlotPosition=$handlerDataSlot },
        @{ Kind='FrameAddress'; SlotPosition=$establisherSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextPointersSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel

    foreach ($field in @(
        [pscustomobject]@{ Expected=$expectedLeafRipSlot; Actual=($contextStart + 0xF8) },
        [pscustomobject]@{ Expected=$expectedLeafRspSlot; Actual=($contextStart + 0x98) }
    )) {
        Emit-LoadRaxFrame -SlotPosition ([int]$field.Expected)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$field.Actual))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8))
    Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]([Convert]::ToUInt64('D588888888888888',16))))
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition ($contextStart + 0xA0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    for ($registerIndex=0; $registerIndex -lt $leafRegisterOffsets.Count; $registerIndex++) {
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$leafRegisterValues[$registerIndex]))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x3B,0x85))
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ($contextStart + $leafRegisterOffsets[$registerIndex]))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-Win64D2DiagnosticMarker -Value ($markerBase + 4)

    foreach ($guard in $guards) {
        Emit-LoadRaxFrame -SlotPosition ([int]$guard.Slot)
        Emit-Bytes -Bytes ([byte[]]@(0x48,0xB9))
        Emit-Bytes -Bytes ([BitConverter]::GetBytes([UInt64]$guard.Value))
        Emit-Bytes -Bytes ([byte[]]@(0x48,0x39,0xC8))
        Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    }
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $failureCodeSlot
    Mark-CodeLabel -Label $doneLabel
}

function Emit-BuiltinCall {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $argSlots = [System.Collections.Generic.List[int]]::new()
    switch ($Node.Builtin) {
        'Win64OsUnwindD1CaptureProbe' {
            Emit-Win64OsUnwindD1CaptureProbe -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD2Probe' {
            Emit-Win64OsUnwindD2Probe -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD5Probe' {
            Emit-Win64OsUnwindD5Probe -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD4Probe' {
            Emit-Win64OsUnwindD4Probe -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD3OuterSentinels' {
            Emit-Win64OsUnwindD3SetSentinels -Kind 'Outer'
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD3InnerSentinels' {
            Emit-Win64OsUnwindD3SetSentinels -Kind 'Inner'
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD3Probe' {
            Emit-Win64OsUnwindD3Probe -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'Win64OsUnwindD3Runner' {
            Emit-Win64OsUnwindD3Runner -Node $Node
            $script:TempDepth = $baseDepth
            return
        }
        'AbiNonvolatileProbe' {
            Emit-NonvolatileRegisterProbe -Node $Node -BaseDepth $baseDepth
            $script:TempDepth = $baseDepth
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
            $saveRsiSlot = Get-TempSlotPosition -Depth ($baseDepth + 2)
            $saveRdiSlot = Get-TempSlotPosition -Depth ($baseDepth + 3)
            $notEqual = New-UniqueLabel -Prefix 'string_equal_false'
            $emptyEqual = New-UniqueLabel -Prefix 'string_equal_empty'
            $done = New-UniqueLabel -Prefix 'string_equal_done'
            Emit-LoadEaxFrame -SlotPosition ($leftSlot + 8)
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($rightSlot + 8))
            Emit-Bytes -Bytes ([byte[]]@(0x39, 0xC8)); Emit-JumpConditional -ConditionCode 0x85 -Label $notEqual
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $emptyEqual
            Emit-StoreRsiFrame -SlotPosition $saveRsiSlot; Emit-StoreRdiFrame -SlotPosition $saveRdiSlot
            Emit-LoadRsiFrame -SlotPosition $leftSlot; Emit-LoadRdiFrame -SlotPosition $rightSlot
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($leftSlot + 8))
            Emit-Bytes -Bytes ([byte[]]@(0xF3, 0xA6, 0x0F, 0x94, 0xC0, 0x0F, 0xB6, 0xC0)) # REPE CMPSB; SETE AL; MOVZX EAX,AL
            Emit-LoadRdiFrame -SlotPosition $saveRdiSlot; Emit-LoadRsiFrame -SlotPosition $saveRsiSlot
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
            Emit-StoreRdiFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + 2)) # preserve nonvolatile RDI
            Emit-LeaRaxFrame -SlotPosition $script:ActiveContext.ScratchPosition
            Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xC7)) # RDI = scratch buffer
            Emit-LoadEaxFrame -SlotPosition $lengthSlot; Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) # ECX = length
            Emit-LoadEaxFrame -SlotPosition $valueSlot
            Emit-Bytes -Bytes ([byte[]]@(0xF3, 0xAA)) # REP STOSB; runtime memory fill
            Emit-LoadRdiFrame -SlotPosition (Get-TempSlotPosition -Depth ($baseDepth + 2))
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
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot }) # CloseHandle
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
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetFileSizeEx' -ParameterTypes @('HANDLE','PLARGE_INTEGER') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot },@{ Kind='FrameAddress'; SlotPosition=$script:ActiveContext.ScratchPosition }) # GetFileSizeEx
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failHandle
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($script:ActiveContext.ScratchPosition + 4)); Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC9)); Emit-JumpConditional -ConditionCode 0x85 -Label $failHandle
            Emit-LoadEaxFrame -SlotPosition $script:ActiveContext.ScratchPosition; Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failHandle
            Emit-StoreEaxFrame -SlotPosition $sizeSlot
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot })
            Emit-LoadEaxFrame -SlotPosition $sizeSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failHandle; Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot })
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
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'ReadFile' -ParameterTypes @('HANDLE','LPVOID','DWORD','LPDWORD','LPOVERLAPPED') -ReturnType 'BOOL' -ArgumentDescriptors @(
                @{ Kind='FrameQword'; SlotPosition=$handleSlot },
                @{ Kind='FrameAddress'; SlotPosition=$script:ActiveContext.ScratchPosition },
                @{ Kind='FrameDword'; SlotPosition=$capacitySlot },
                @{ Kind='FrameAddress'; SlotPosition=($script:ActiveContext.ScratchPosition + 0x1000) },
                @{ Kind='Null' }
            )
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000)); Emit-StoreEaxFrame -SlotPosition $countSlot
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot }); Emit-LoadEaxFrame -SlotPosition $countSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failRead; Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot }); Emit-Jump -Label $failOpen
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
            $lengthSlot = Get-TempSlotPosition -Depth ($baseDepth + 4)
            Emit-LoadEaxFrame -SlotPosition $indexSlot; Emit-Bytes -Bytes ([byte[]]@(0x83, 0xC0, 0x01)); Emit-StoreEaxFrame -SlotPosition $lengthSlot # read index + 1 bytes
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'ReadFile' -ParameterTypes @('HANDLE','LPVOID','DWORD','LPDWORD','LPOVERLAPPED') -ReturnType 'BOOL' -ArgumentDescriptors @(
                @{ Kind='FrameQword'; SlotPosition=$handleSlot },
                @{ Kind='FrameAddress'; SlotPosition=$script:ActiveContext.ScratchPosition },
                @{ Kind='FrameDword'; SlotPosition=$lengthSlot },
                @{ Kind='FrameAddress'; SlotPosition=($script:ActiveContext.ScratchPosition + 0x1000) },
                @{ Kind='Null' }
            )
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failRead
            Emit-LoadEaxFrame -SlotPosition ($script:ActiveContext.ScratchPosition + 0x1000)
            Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x8D)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $indexSlot); Emit-Bytes -Bytes ([byte[]]@(0x83, 0xC1, 0x01, 0x39, 0xC8)); Emit-JumpConditional -ConditionCode 0x82 -Label $failRead # fail if read count < index + 1
            Emit-LoadEaxFrame -SlotPosition $indexSlot
            Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xB6, 0x84, 0x05)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $script:ActiveContext.ScratchPosition)
            Emit-StoreEaxFrame -SlotPosition $byteSlot
            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot })
            Emit-LoadEaxFrame -SlotPosition $byteSlot; Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failRead; Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$handleSlot }); Emit-Jump -Label $failOpen
            Mark-CodeLabel -Label $failOpen; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF)); Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $invalid; Emit-Bytes -Bytes ([byte[]]@(0xB8, 0xFF, 0xFF, 0xFF, 0xFF))
            Mark-CodeLabel -Label $doneLabel
        }
        'D3D11RenderDemo' { Emit-D3D11RenderDemo -BaseDepth $baseDepth -ArgumentSlots $argSlots }
        'WindowProbe' {
            $titleSlot = $argSlots[0]
            $instanceSlot = Get-TempSlotPosition -Depth ($baseDepth + 1)
            $windowSlot = Get-TempSlotPosition -Depth ($baseDepth + 2)
            $failLabel = New-UniqueLabel -Prefix 'window_create_fail'
            $doneLabel = New-UniqueLabel -Prefix 'window_create_done'

            Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(
                @{ Kind='Null' }
            )
            Emit-StoreRaxFrame -SlotPosition $instanceSlot

            Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'CreateWindowExA' -ParameterTypes @('DWORD','LPCSTR','LPCSTR','DWORD','INT32','INT32','INT32','INT32','HWND','HMENU','HINSTANCE','LPVOID') -ReturnType 'HWND' -ArgumentDescriptors @(
                @{ Kind='Immediate'; Value=[Int64]2147483648 },
                @{ Kind='DataAddress'; DataItem=(Register-DataConstant -Value 'STATIC') },
                @{ Kind='FrameQword'; SlotPosition=$titleSlot },
                @{ Kind='Immediate'; Value=0x00CF0000 },
                @{ Kind='Immediate'; Value=-2147483648 },
                @{ Kind='Immediate'; Value=-2147483648 },
                @{ Kind='Immediate'; Value=320 },
                @{ Kind='Immediate'; Value=240 },
                @{ Kind='Null' },
                @{ Kind='Null' },
                @{ Kind='FrameQword'; SlotPosition=$instanceSlot },
                @{ Kind='Null' }
            )
            Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
            Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
            Emit-StoreRaxFrame -SlotPosition $windowSlot

            # Keep the test window hidden, update it, and non-blockingly dispatch one queued message.
            Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'ShowWindow' -ParameterTypes @('HWND','INT32') -ReturnType 'BOOL' -ArgumentDescriptors @(
                @{ Kind='FrameQword'; SlotPosition=$windowSlot },
                @{ Kind='Immediate'; Value=0 }
            )
            Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'UpdateWindow' -ParameterTypes @('HWND') -ReturnType 'BOOL' -ArgumentDescriptors @(
                @{ Kind='FrameQword'; SlotPosition=$windowSlot }
            )
            Emit-WindowPumpCore
            Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'DestroyWindow' -ParameterTypes @('HWND') -ReturnType 'BOOL' -ArgumentDescriptors @(
                @{ Kind='FrameQword'; SlotPosition=$windowSlot }
            )
            Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
            Emit-Jump -Label $doneLabel
            Mark-CodeLabel -Label $failLabel
            Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
            Mark-CodeLabel -Label $doneLabel
        }
        'WindowPump' { Emit-WindowPumpCore }
        'ThreadSyncProbe' { Emit-ThreadSyncCore -BaseDepth $baseDepth }
        default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported standard-library intrinsic '{0}'." -f $Node.Builtin) }
    }
    $script:TempDepth = $baseDepth
}
function Emit-WindowPumpCore {
    $noneLabel = New-UniqueLabel -Prefix 'window_pump_none'
    $doneLabel = New-UniqueLabel -Prefix 'window_pump_done'
    $messageSlot = [int]$script:ActiveContext.ScratchPosition

    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'PeekMessageA' -ParameterTypes @('LPMSG','HWND','UINT','UINT','UINT') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$messageSlot },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=1 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $noneLabel

    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'TranslateMessage' -ParameterTypes @('LPMSG') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$messageSlot }
    )
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'DispatchMessageA' -ParameterTypes @('LPMSG') -ReturnType 'I64' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$messageSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $doneLabel
    Mark-CodeLabel -Label $noneLabel
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Mark-CodeLabel -Label $doneLabel
}
function Emit-D3D11MessagePump {
    param([int] $MessageSlot, [int] $WindowSlot, [string] $LoopDoneLabel)
    $checkWindow = New-UniqueLabel -Prefix 'd3d11_message_check_window'
    $dispatch = New-UniqueLabel -Prefix 'd3d11_message_dispatch'

    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'PeekMessageA' -ParameterTypes @('LPMSG','HWND','UINT','UINT','UINT') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$MessageSlot },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=1 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $checkWindow

    # MSG.message is the DWORD at offset 8 on x64. WM_QUIT terminates the demo loop.
    Emit-Bytes -Bytes ([byte[]]@(0x81,0xBD))
    Emit-I32 -Value (Get-FrameDisp -SlotPosition ($MessageSlot + 8))
    Emit-I32 -Value 0x12
    Emit-JumpConditional -ConditionCode 0x85 -Label $dispatch
    Emit-Jump -Label $LoopDoneLabel

    Mark-CodeLabel -Label $dispatch
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'TranslateMessage' -ParameterTypes @('LPMSG') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$MessageSlot }
    )
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'DispatchMessageA' -ParameterTypes @('LPMSG') -ReturnType 'I64' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$MessageSlot }
    )

    Mark-CodeLabel -Label $checkWindow
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'IsWindow' -ParameterTypes @('HWND') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$WindowSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $LoopDoneLabel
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
    $failLabel = '__runtime_fail'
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
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetModuleHandleA' -ParameterTypes @('LPCSTR') -ReturnType 'HMODULE' -ArgumentDescriptors @(@{ Kind='Null' })
    Emit-StoreRaxFrame -SlotPosition ($scratch + 0xD0) # hInstance
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'CreateWindowExA' -ParameterTypes @('DWORD','LPCSTR','LPCSTR','DWORD','INT32','INT32','INT32','INT32','HWND','HMENU','HINSTANCE','LPVOID') -ReturnType 'HWND' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=[Int64]2147483648 },
        @{ Kind='DataAddress'; DataItem=(Register-DataConstant -Value 'STATIC') },
        @{ Kind='FrameQword'; SlotPosition=$titleSlot },
        @{ Kind='Immediate'; Value=0x10CF0000 },
        @{ Kind='Immediate'; Value=-2147483648 },
        @{ Kind='Immediate'; Value=-2147483648 },
        @{ Kind='Immediate'; Value=960 },
        @{ Kind='Immediate'; Value=540 },
        @{ Kind='Null' },
        @{ Kind='Null' },
        @{ Kind='FrameQword'; SlotPosition=($scratch + 0xD0) },
        @{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $windowSlot
    Emit-LoadRaxFrame -SlotPosition $windowSlot; Emit-StoreRaxFrame -SlotPosition ($scratch + 48) # desc.OutputWindow
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'ShowWindow' -ParameterTypes @('HWND','INT32') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$windowSlot },@{ Kind='Immediate'; Value=5 })
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'UpdateWindow' -ParameterTypes @('HWND') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$windowSlot })

    # Explicit DXGI factory probe: import CreateDXGIFactory from DXGI.dll, then release it.
    Emit-Win64NativeDescriptorCall -Module 'DXGI.dll' -Name 'CreateDXGIFactory' -ParameterTypes @('REFIID','PVOID_PTR') -ReturnType 'INT32' -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$factoryGuidSlot },
        @{ Kind='FrameAddress'; SlotPosition=$factorySlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x88 -Label $failLabel
    Emit-LoadRaxFrame -SlotPosition $factorySlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xEC, 0x20)); Emit-LoadRcxFrame -SlotPosition $factorySlot; Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8B, 0x01, 0xFF, 0x50, 0x10)); Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xC4, 0x20)) # IUnknown::Release
    Emit-StoreZero64Frame -SlotPosition $factorySlot

    # Fill output slots with NULL before the device-and-swap-chain call.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Win64NativeDescriptorCall -Module 'D3D11.dll' -Name 'D3D11CreateDeviceAndSwapChain' -ParameterTypes @('LPVOID','INT32','HMODULE','DWORD','PD3D_FEATURE_LEVEL','UINT','UINT','PDXGI_SWAP_CHAIN_DESC','PPDXGI_SWAP_CHAIN','PPD3D11_DEVICE','PD3D_FEATURE_LEVEL','PPD3D11_DEVICE_CONTEXT') -ReturnType 'INT32' -ArgumentDescriptors @(
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=1 },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=7 },
        @{ Kind='FrameAddress'; SlotPosition=$scratch },
        @{ Kind='FrameAddress'; SlotPosition=$swapSlot },
        @{ Kind='FrameAddress'; SlotPosition=$deviceSlot },
        @{ Kind='FrameAddress'; SlotPosition=$featureSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x89 -Label $deviceCreated
    Mark-CodeLabel -Label $hardwareFailed
    # Retry using the built-in WARP software rasterizer when hardware initialization fails.
    foreach ($slot in @($swapSlot, $deviceSlot, $contextSlot)) { Emit-StoreZero64Frame -SlotPosition $slot }
    Emit-Win64NativeDescriptorCall -Module 'D3D11.dll' -Name 'D3D11CreateDeviceAndSwapChain' -ParameterTypes @('LPVOID','INT32','HMODULE','DWORD','PD3D_FEATURE_LEVEL','UINT','UINT','PDXGI_SWAP_CHAIN_DESC','PPDXGI_SWAP_CHAIN','PPD3D11_DEVICE','PD3D_FEATURE_LEVEL','PPD3D11_DEVICE_CONTEXT') -ReturnType 'INT32' -ArgumentDescriptors @(
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=5 },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='Immediate'; Value=7 },
        @{ Kind='FrameAddress'; SlotPosition=$scratch },
        @{ Kind='FrameAddress'; SlotPosition=$swapSlot },
        @{ Kind='FrameAddress'; SlotPosition=$deviceSlot },
        @{ Kind='FrameAddress'; SlotPosition=$featureSlot },
        @{ Kind='FrameAddress'; SlotPosition=$contextSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x89 -Label $failLabel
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
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'QueryPerformanceFrequency' -ParameterTypes @('PLARGE_INTEGER') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameAddress'; SlotPosition=$qpcFreqSlot })
    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'QueryPerformanceCounter' -ParameterTypes @('PLARGE_INTEGER') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameAddress'; SlotPosition=$qpcStartSlot })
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

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'QueryPerformanceCounter' -ParameterTypes @('PLARGE_INTEGER') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameAddress'; SlotPosition=$qpcEndSlot })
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
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'DestroyWindow' -ParameterTypes @('HWND') -ReturnType 'BOOL' -ArgumentDescriptors @(@{ Kind='FrameQword'; SlotPosition=$windowSlot })

    # Emit a machine-generated runtime report only after all checkpoints succeeded.
    $format = Register-DataConstant -Value ("D3D11: window=PASS device=PASS swapchain=PASS rtv=PASS frames=%u elapsed_ms=%u`r`n")
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'wsprintfA' -ParameterTypes @('LPSTR','LPCSTR','UINT','UINT') -ReturnType 'INT32' -ImportRva ([UInt32]0x3090) -ApiIsVariadic $true -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=$formatBufferSlot },
        @{ Kind='DataAddress'; DataItem=$format },
        @{ Kind='FrameDword'; SlotPosition=$frameCountSlot },
        @{ Kind='FrameDword'; SlotPosition=$elapsedSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x8E -Label $failLabel
    Emit-StoreEaxFrame -SlotPosition $formatLengthSlot

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetStdHandle' -ParameterTypes @('DWORD') -ReturnType 'HANDLE' -ArgumentDescriptors @(
        @{ Kind='Immediate'; Value=4294967285 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-StoreRaxFrame -SlotPosition $stdoutSlot

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'WriteFile' -ParameterTypes @('HANDLE','LPCVOID','DWORD','LPDWORD','LPOVERLAPPED') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$stdoutSlot },
        @{ Kind='FrameAddress'; SlotPosition=$formatBufferSlot },
        @{ Kind='FrameDword'; SlotPosition=$formatLengthSlot },
        @{ Kind='FrameAddress'; SlotPosition=$bytesWrittenSlot },
        @{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $bytesWrittenSlot; Emit-Bytes -Bytes ([byte[]]@(0x3B, 0x85)); Emit-I32 -Value (Get-FrameDisp -SlotPosition $formatLengthSlot); Emit-JumpConditional -ConditionCode 0x85 -Label $failLabel
    Emit-LoadEaxFrame -SlotPosition $frameCountSlot
}
function Emit-ThreadSyncCore {
    param([int] $BaseDepth)
    # Keep persistent handles outside the planner's reusable argument staging slots.
    $threadSlot = [int]$script:ActiveContext.ScratchPosition + 0x10
    $mutexSlot = [int]$script:ActiveContext.ScratchPosition + 0x18
    $threadFail = New-UniqueLabel -Prefix 'thread_sync_thread_fail'
    $mutexFail = New-UniqueLabel -Prefix 'thread_sync_mutex_fail'
    $mutexWaitFail = New-UniqueLabel -Prefix 'thread_sync_mutex_wait_fail'
    $releaseFail = New-UniqueLabel -Prefix 'thread_sync_release_fail'
    $done = New-UniqueLabel -Prefix 'thread_sync_done'

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CreateThread' -ParameterTypes @('LPSECURITY_ATTRIBUTES','SIZE_T','LPTHREAD_START_ROUTINE','LPVOID','DWORD','LPDWORD') -ReturnType 'HANDLE' -ArgumentDescriptors @(
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='CodeAddress'; Label='__sharnou_worker' },
        @{ Kind='Null' },
        @{ Kind='Immediate'; Value=0 },
        @{ Kind='FrameAddress'; SlotPosition=$script:ActiveContext.ScratchPosition }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $threadFail
    Emit-StoreRaxFrame -SlotPosition $threadSlot

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'WaitForSingleObject' -ParameterTypes @('HANDLE','DWORD') -ReturnType 'DWORD' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$threadSlot },
        @{ Kind='Immediate'; Value=5000 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $threadFail
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$threadSlot }
    )

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CreateMutexA' -ParameterTypes @('LPSECURITY_ATTRIBUTES','BOOL','LPCSTR') -ReturnType 'HANDLE' -ArgumentDescriptors @(
        @{ Kind='Null' },@{ Kind='Immediate'; Value=0 },@{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $mutexFail
    Emit-StoreRaxFrame -SlotPosition $mutexSlot

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'WaitForSingleObject' -ParameterTypes @('HANDLE','DWORD') -ReturnType 'DWORD' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$mutexSlot },
        @{ Kind='Immediate'; Value=5000 }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x85 -Label $mutexWaitFail

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'ReleaseMutex' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$mutexSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label $releaseFail

    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$mutexSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0xB8,0x01,0x00,0x00,0x00))
    Emit-Jump -Label $done

    Mark-CodeLabel -Label $threadFail
    Emit-LoadRaxFrame -SlotPosition $threadSlot
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x85,0xC0))
    $cleanupThread = New-UniqueLabel -Prefix 'thread_sync_close_thread'
    Emit-JumpConditional -ConditionCode 0x84 -Label $cleanupThread
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$threadSlot }
    )
    Mark-CodeLabel -Label $cleanupThread
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Emit-Jump -Label $done

    Mark-CodeLabel -Label $mutexWaitFail
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$mutexSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Emit-Jump -Label $done

    Mark-CodeLabel -Label $releaseFail
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'CloseHandle' -ParameterTypes @('HANDLE') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$mutexSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Emit-Jump -Label $done

    Mark-CodeLabel -Label $mutexFail
    Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
    Mark-CodeLabel -Label $done
}
function Get-Win64CallPlan {
    param([object] $Signature, [int] $ArgumentCount)
    return (Get-SharnouWin64CallPlan -Signature $Signature -ArgumentCount $ArgumentCount)
}

function Emit-Win64GeneratedCall {
    param([object] $Node)

    if ($null -eq $Node.Signature) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message 'Direct function call has no canonical ABI signature.'
    }
    $argumentCount = [int]$Node.Arguments.Count
    $plan = Get-Win64CallPlan -Signature $Node.Signature -ArgumentCount $argumentCount
    $baseDepth = [int]$script:TempDepth

    # Evaluate arguments once, left-to-right, into caller-owned frame slots.
    # Nested calls use deeper temporary slots and cannot overwrite prior values.
    for ($i = 0; $i -lt $argumentCount; $i++) {
        $argument = $Node.Arguments[$i]
        $parameter = $Node.Signature.Parameters[$i]
        if ($argument.Type -cne $parameter.Type) {
            Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "Argument $($i + 1) of '$($Node.Name)' does not match its resolved signature."
        }
        if ($argument.Type -cne 'Integer') {
            Throw-SourceError -Line $argument.Line -Column $argument.Column -Message 'The current Win64 direct-call subset supports only signed i32 scalar arguments.'
        }
        Emit-IntegerExpression -Node $argument
        Emit-StoreEaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        $script:TempDepth++
    }

    # The caller reserves home space plus the signature-derived stack area.
    # The planned frame is a multiple of 16 and preserves call-site alignment.
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC))
    Emit-I32 -Value $plan.FrameSize

    foreach ($placement in $plan.Arguments) {
        $slot = Get-TempSlotPosition -Depth ($baseDepth + [int]$placement.Ordinal)
        Emit-LoadEaxFrame -SlotPosition $slot
        if ($placement.Location -eq 'Register') {
            switch ([string]$placement.Register) {
                'RCX' { Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)) }
                'RDX' { Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC2)) }
                'R8'  { Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC0)) }
                'R9'  { Emit-Bytes -Bytes ([byte[]]@(0x41, 0x89, 0xC1)) }
                default { throw "Win64 ABI planner produced unsupported register '$($placement.Register)'." }
            }
        } elseif ($placement.Location -eq 'Stack') {
            Emit-StackArgumentRax -Offset ([int]$placement.StackOffset)
        } else {
            throw "Win64 ABI planner produced unsupported argument location '$($placement.Location)'."
        }
    }

    Emit-CallFunction -Name $Node.Name
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xC4))
    Emit-I32 -Value $plan.FrameSize
    $script:TempDepth = $baseDepth
}

function New-CompilerNativeSignature {
    param(
        [string] $Module,
        [string] $Name,
        [string[]] $ParameterTypeNames,
        [string] $ReturnTypeName,
        [UInt32] $ImportRva,
        [object] $Manifest = $null
    )

    $parameters = [System.Collections.Generic.List[object]]::new()
    for ($i = 0; $i -lt $ParameterTypeNames.Count; $i++) {
        $typeName = [string]$ParameterTypeNames[$i]
        $typeDefinition = $null
        if ($null -ne $Manifest) {
            $typeProperty = $Manifest.types.PSObject.Properties[$typeName]
            if ($null -eq $typeProperty) { throw "Native import '$Module!$Name' references unknown ABI type '$typeName'." }
            $typeDefinition = $typeProperty.Value
        }
        $descriptor = Get-SharnouWin64TypeDescriptor -TypeName $typeName -TypeDefinition $typeDefinition
        $sourceType = switch ($descriptor.AbiClass) {
            'Integer' { 'Integer' }
            'Pointer' { 'Pointer' }
            default { 'Unsupported' }
        }
        $parameters.Add([pscustomobject]@{
            Ordinal = $i
            Name = "arg$i"
            Type = $sourceType
            CanonicalType = $descriptor.CanonicalType
            TypeDescriptor = $descriptor
            AbiClass = $descriptor.AbiClass
            WidthBits = $descriptor.WidthBits
            Signed = $descriptor.Signed
        })
    }

    $returnDefinition = $null
    if ($null -ne $Manifest) {
        $returnProperty = $Manifest.types.PSObject.Properties[$ReturnTypeName]
        if ($null -eq $returnProperty) { throw "Native import '$Module!$Name' references unknown return ABI type '$ReturnTypeName'." }
        $returnDefinition = $returnProperty.Value
    }
    $returnDescriptor = Get-SharnouWin64TypeDescriptor -TypeName $ReturnTypeName -TypeDefinition $returnDefinition
    $returnSourceType = switch ($returnDescriptor.AbiClass) {
        'Integer' { 'Integer' }
        'Pointer' { 'Pointer' }
        'Void' { 'Void' }
        default { 'Unsupported' }
    }

    return [pscustomobject]@{
        Version = 1
        Architecture = 'AMD64'
        CallingConvention = 'MicrosoftX64'
        IsVariadic = $false
        Parameters = $parameters.ToArray()
        ParameterCount = $parameters.Count
        ReturnType = $returnSourceType
        ReturnCanonicalType = $returnDescriptor.CanonicalType
        ReturnWidthBits = $returnDescriptor.WidthBits
        ReturnSigned = $returnDescriptor.Signed
        ReturnDescriptor = $returnDescriptor
        ImportModule = $Module
        ImportName = $Name
        ImportRva = $ImportRva
    }
}

function Load-ManifestNativeAbi {
    $manifestPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Projects\DevAgent\Abi\GfxNativeWin64NetworkAbi.v1.json'))
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw "Required native Win64 ABI manifest is missing: $manifestPath" }
    $manifest = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    if ($manifest.schema -cne 'sharnou.devagent.win64-network-tls-abi.v1' -or
        $manifest.contractVersion -ne 1 -or $manifest.target.architecture -cne 'AMD64' -or
        $manifest.target.format -cne 'PE32+' -or $manifest.target.pointerSize -ne 8 -or
        $manifest.callingConvention.name -cne 'MICROSOFT_X64_UNIFIED') {
        throw 'Native Win64 ABI manifest version or target is incompatible with Stage0.'
    }
    if ($manifest.status -cne 'CONTRACT_ONLY_NATIVE_IMPORTER_NOT_IMPLEMENTED') {
        throw 'Native Win64 ABI manifest status changed unexpectedly; importer qualification must be separately versioned.'
    }
    $allowedModules = @('Ws2_32.dll','Secur32.dll','Crypt32.dll')
    if (@($manifest.allowedModules).Count -ne 3 -or
        @($manifest.allowedModules | Where-Object { $allowedModules -notcontains $_ }).Count -ne 0) {
        throw 'Native Win64 ABI manifest module allow-list is invalid.'
    }

    $registry = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $manifest.imports) {
        $key = [string]$entry.module + '!' + [string]$entry.name
        if ($registry.ContainsKey($key)) { throw "Duplicate native import identity in ABI manifest: $key" }
        if ([int]$entry.argumentCount -ne @($entry.arguments).Count) { throw "Native import argument count is inconsistent: $key" }
        $parameterTypes = @($entry.arguments | ForEach-Object { [string]$_.type })
        $signature = New-CompilerNativeSignature -Module ([string]$entry.module) -Name ([string]$entry.name) -ParameterTypeNames $parameterTypes -ReturnTypeName ([string]$entry.returnType) -ImportRva ([UInt32]0) -Manifest $manifest
        $registry.Add($key,[pscustomobject]@{ Module=[string]$entry.module; Name=[string]$entry.name; Signature=$signature; ManifestEntry=$entry })
    }
    return [pscustomobject]@{ Manifest=$manifest; Imports=$registry }
}

function Emit-Win64PlaceNativeCall {
    param([object] $Signature, [int] $BaseDepth, [int] $ArgumentCount)

    try { $plan = Get-Win64CallPlan -Signature $Signature -ArgumentCount $ArgumentCount }
    catch { throw ("Native Win64 call-plan rejection: {0}" -f $_.Exception.Message) }

    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xEC))
    Emit-I32 -Value $plan.FrameSize
    foreach ($placement in $plan.Arguments) {
        $slot = Get-TempSlotPosition -Depth ($BaseDepth + [int]$placement.Ordinal)
        Emit-LoadRaxFrame -SlotPosition $slot
        switch ([string]$placement.Extension) {
            'SignExtend' {
                if ($placement.WidthBits -eq 8) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0)) }
                elseif ($placement.WidthBits -eq 16) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0)) }
                elseif ($placement.WidthBits -eq 32) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0)) }
            }
            'ZeroExtend' {
                if ($placement.WidthBits -eq 8) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) }
                elseif ($placement.WidthBits -eq 16) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) }
                elseif ($placement.WidthBits -eq 32) { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) }
            }
        }
        if ($placement.Location -eq 'Register') {
            switch ([string]$placement.Register) {
                'RCX' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC1)) }
                'RDX' { Emit-Bytes -Bytes ([byte[]]@(0x48,0x89,0xC2)) }
                'R8'  { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC0)) }
                'R9'  { Emit-Bytes -Bytes ([byte[]]@(0x49,0x89,0xC1)) }
                default { throw "Win64 planner returned unsupported native argument register '$($placement.Register)'." }
            }
        } elseif ($placement.Location -eq 'Stack') {
            Emit-StackArgumentRax -Offset ([int]$placement.StackOffset)
        } else {
            throw "Win64 planner returned unsupported native argument location '$($placement.Location)'."
        }
    }

    Emit-CallIat -TargetRva ([UInt32]$Signature.ImportRva)
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x81,0xC4))
    Emit-I32 -Value $plan.FrameSize

    switch ([string]$plan.ReturnExtension) {
        'SignExtend' {
            if ($plan.ReturnWidthBits -eq 8) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBE,0xC0)) }
            elseif ($plan.ReturnWidthBits -eq 16) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x0F,0xBF,0xC0)) }
            elseif ($plan.ReturnWidthBits -eq 32) { Emit-Bytes -Bytes ([byte[]]@(0x48,0x63,0xC0)) }
        }
        'ZeroExtend' {
            if ($plan.ReturnWidthBits -eq 8) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB6,0xC0)) }
            elseif ($plan.ReturnWidthBits -eq 16) { Emit-Bytes -Bytes ([byte[]]@(0x0F,0xB7,0xC0)) }
            elseif ($plan.ReturnWidthBits -eq 32) { Emit-Bytes -Bytes ([byte[]]@(0x89,0xC0)) }
        }
    }
}

function Emit-Win64NativeImportCall {
    param([object] $Node)

    $signature = $Node.Signature
    if ($null -eq $signature -or [UInt32]$signature.ImportRva -lt 0x3000 -or [UInt32]$signature.ImportRva -ge 0x4000) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Native import '$($Node.Name)' has no canonical IAT identity."
    }
    $argumentCount = [int]$Node.Arguments.Count
    try { $null = Get-Win64CallPlan -Signature $signature -ArgumentCount $argumentCount }
    catch { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message $_.Exception.Message }

    $baseDepth = [int]$script:TempDepth
    for ($i = 0; $i -lt $argumentCount; $i++) {
        $argument = $Node.Arguments[$i]
        $parameter = $signature.Parameters[$i]
        if ($argument.Type -cne $parameter.Type) {
            Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "Argument $($i + 1) of native import '$($Node.Name)' must be $($parameter.CanonicalType), not $($argument.Type)."
        }
        if ($argument.Type -eq 'Integer' -or $argument.Type -eq 'Pointer') {
            Emit-IntegerExpression -Node $argument
        } elseif ($argument.Type -eq 'String' -and $parameter.CanonicalType -eq 'PCSTR') {
            Emit-StringExpression -Node $argument
        } else {
            Throw-SourceError -Line $argument.Line -Column $argument.Column -Message "Native import '$($Node.Name)' does not support this argument representation."
        }
        Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        $script:TempDepth++
    }

    Emit-Win64PlaceNativeCall -Signature $signature -BaseDepth $baseDepth -ArgumentCount $argumentCount
    $script:TempDepth = $baseDepth
}

function Emit-Win64NativeDescriptorCall {
    param(
        [string] $Module,
        [string] $Name,
        [string[]] $ParameterTypes,
        [string] $ReturnType,
        [object[]] $ArgumentDescriptors,
        [UInt32] $ImportRva = 0,
        [bool] $ApiIsVariadic = $false
    )

    if ($null -eq $ArgumentDescriptors) { $ArgumentDescriptors = @() }
    if ($ArgumentDescriptors.Count -ne $ParameterTypes.Count) {
        throw "Native descriptor call '$Module!$Name' has $($ArgumentDescriptors.Count) values for $($ParameterTypes.Count) typed parameters."
    }
    if ($ImportRva -eq 0) {
        $identity = $Module + '!' + $Name
        if (-not $script:NativeImports.ContainsKey($identity)) { throw "Native import identity is not registered: $identity" }
        $signature = $script:NativeImports[$identity].Signature
        if ($signature.ParameterCount -ne $ParameterTypes.Count) {
            throw "Native import '$identity' caller descriptor count differs from its registered signature."
        }
        for ($signatureIndex = 0; $signatureIndex -lt $ParameterTypes.Count; $signatureIndex++) {
            $requestedType = Get-SharnouWin64TypeDescriptor -TypeName ([string]$ParameterTypes[$signatureIndex])
            if ($requestedType.CanonicalType -cne $signature.Parameters[$signatureIndex].CanonicalType) {
                throw "Native import '$identity' parameter $signatureIndex descriptor type '$($ParameterTypes[$signatureIndex])' conflicts with registered '$($signature.Parameters[$signatureIndex].CanonicalType)'."
            }
        }
        $requestedReturn = Get-SharnouWin64TypeDescriptor -TypeName $ReturnType
        if ($requestedReturn.CanonicalType -cne $signature.ReturnCanonicalType) {
            throw "Native import '$identity' return descriptor '$ReturnType' conflicts with registered '$($signature.ReturnCanonicalType)'."
        }
    } else {
        $signature = New-CompilerNativeSignature -Module $Module -Name $Name -ParameterTypeNames $ParameterTypes -ReturnTypeName $ReturnType -ImportRva $ImportRva
        if ($ApiIsVariadic) {
            $signature | Add-Member -NotePropertyName UnderlyingApiIsVariadic -NotePropertyValue $true -Force
            $signature | Add-Member -NotePropertyName VarArgTypesPinnedAtCallSite -NotePropertyValue $true -Force
        }
    }
    if ($ImportRva -ne 0) { $signature.ImportRva = $ImportRva }
    if ($null -eq $signature -or [UInt32]$signature.ImportRva -lt 0x3000 -or [UInt32]$signature.ImportRva -ge 0x4000) {
        throw "Native descriptor call '$Module!$Name' has no valid canonical IAT target."
    }
    $argumentCount = [int]$ParameterTypes.Count
    $null = Get-Win64CallPlan -Signature $signature -ArgumentCount $argumentCount
    $baseDepth = [int]$script:TempDepth

    for ($i=0; $i -lt $argumentCount; $i++) {
        $descriptor = $ArgumentDescriptors[$i]
        $parameter = $signature.Parameters[$i]
        $kind = [string]$descriptor.Kind
        try {
            $null = Assert-SharnouWin64ArgumentDescriptor -Parameter $parameter -Descriptor $descriptor
        } catch {
            throw "Native import '$Module!$Name' argument ${i}: $($_.Exception.Message)"
        }
        if ($parameter.CanonicalType -ceq 'LPTHREAD_START_ROUTINE' -and
            [string]$descriptor.Label -cne '__sharnou_worker') {
            throw 'LPTHREAD_START_ROUTINE is restricted to the compiler-owned, ABI-reviewed __sharnou_worker callback.'
        }
        switch ($kind) {
            'Immediate' {
                Emit-Bytes -Bytes ([byte[]]@(0x48,0xB8))
                Emit-Bytes -Bytes ([BitConverter]::GetBytes([Int64]$descriptor.Value))
            }
            'Null' {
                Emit-Bytes -Bytes ([byte[]]@(0x31,0xC0))
            }
            'FrameAddress' {
                Emit-LeaRaxFrame -SlotPosition ([int]$descriptor.SlotPosition)
            }
            'FrameQword' {
                Emit-LoadRaxFrame -SlotPosition ([int]$descriptor.SlotPosition)
            }
            'FrameDword' {
                Emit-LoadEaxFrame -SlotPosition ([int]$descriptor.SlotPosition)
            }
            'DataAddress' {
                Emit-DataAddress -DataItem $descriptor.DataItem
            }
            'CodeAddress' {
                Emit-LeaRaxCodeLabel -Label ([string]$descriptor.Label)
            }
            default {
                throw "Native descriptor call '$Module!$Name' uses unsupported argument descriptor kind '$kind'."
            }
        }
        Emit-StoreRaxFrame -SlotPosition (Get-TempSlotPosition -Depth $script:TempDepth)
        $script:TempDepth++
    }

    Emit-Win64PlaceNativeCall -Signature $signature -BaseDepth $baseDepth -ArgumentCount $argumentCount
    $script:TempDepth = $baseDepth
}


function Emit-IntegerExpression {
    param([object] $Node, [int] $Depth = 0)
    if ($Depth -gt $script:MaxAstDepth) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Code-generation expression depth exceeds the supported maximum of {0}." -f $script:MaxAstDepth)
    }
    switch ($Node.Kind) {
        'Integer' { Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value ([long]$Node.Value); return }
        'Variable' {
            $slotPosition = 0x80 + ([int]$Node.Slot * 16)
            if ($Node.Type -eq 'Integer') { Emit-LoadEaxFrame -SlotPosition $slotPosition; return }
            if ($Node.Type -eq 'Pointer') { Emit-LoadRaxFrame -SlotPosition $slotPosition; return }
            Throw-SourceError -Line $Node.Line -Column $Node.Column -Message "Internal type error: unsupported scalar expression type '$($Node.Type)'."
        }
        'FrameDword' { Emit-LoadEaxFrame -SlotPosition ([int]$Node.SlotPosition); return }
        'Unary' { Emit-IntegerExpression -Node $Node.Operand -Depth ($Depth + 1); if ($Node.Operator -eq '-') { Emit-Bytes -Bytes ([byte[]]@(0xF7, 0xD8)); Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }; return }
        'Comparison' {
            Emit-IntegerExpression -Node $Node.Left -Depth ($Depth + 1)
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth
            Emit-StoreEaxFrame -SlotPosition $tempSlot
            $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right -Depth ($Depth + 1)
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
            Emit-IntegerExpression -Node $Node.Left -Depth ($Depth + 1)
            $tempSlot = Get-TempSlotPosition -Depth $script:TempDepth; Emit-StoreEaxFrame -SlotPosition $tempSlot; $script:TempDepth++
            Emit-IntegerExpression -Node $Node.Right -Depth ($Depth + 1); $script:TempDepth--
            Emit-Bytes -Bytes ([byte[]]@(0x89, 0xC1)); Emit-LoadEaxFrame -SlotPosition $tempSlot
            switch ($Node.Operator) {
                '+' { Emit-Bytes -Bytes ([byte[]]@(0x01, 0xC8)); Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }
                '-' { Emit-Bytes -Bytes ([byte[]]@(0x29, 0xC8)); Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }
                '*' { Emit-Bytes -Bytes ([byte[]]@(0x0F, 0xAF, 0xC1)); Emit-JumpConditional -ConditionCode 0x80 -Label '__runtime_fail' }
                '/' {
                    Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC9)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                    Emit-Bytes -Bytes ([byte[]]@(0x3D, 0x00, 0x00, 0x00, 0x80))
                    $continueLabel = '__divide_continue_' + [string]$script:UniqueLabel; $script:UniqueLabel++
                    Emit-JumpConditional -ConditionCode 0x85 -Label $continueLabel
                    Emit-Bytes -Bytes ([byte[]]@(0x83, 0xF9, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
                    Mark-CodeLabel -Label $continueLabel; Emit-Bytes -Bytes ([byte[]]@(0x99, 0xF7, 0xF9))
                }
                default { Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Unsupported arithmetic operator '{0}'." -f $Node.Operator) }
            }
            return
        }
        'Call' {
            if ([string]$Node.Builtin -eq 'NativeImport') { Emit-Win64NativeImportCall -Node $Node; return }
            if (-not [string]::IsNullOrEmpty([string]$Node.Builtin)) { Emit-BuiltinCall -Node $Node; return }
            Emit-Win64GeneratedCall -Node $Node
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
    param([object] $BufferDescriptor, [object] $LengthDescriptor, [int] $HandleSlot = 0x78, [int] $BytesWrittenSlot = 0x70)
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'WriteFile' -ParameterTypes @('HANDLE','LPCVOID','DWORD','LPDWORD','LPOVERLAPPED') -ReturnType 'BOOL' -ArgumentDescriptors @(
        @{ Kind='FrameQword'; SlotPosition=$HandleSlot },
        $BufferDescriptor,
        $LengthDescriptor,
        @{ Kind='FrameAddress'; SlotPosition=$BytesWrittenSlot },
        @{ Kind='Null' }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
}
function Emit-PrintString {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $bufferSlot = Get-TempSlotPosition -Depth ($baseDepth + 4)
    $lengthSlot = Get-TempSlotPosition -Depth ($baseDepth + 5)

    Emit-StringExpression -Node $Node
    Emit-StoreRaxFrame -SlotPosition $bufferSlot
    Emit-StoreEdxFrame -SlotPosition $lengthSlot
    Emit-WriteCall -BufferDescriptor @{ Kind='FrameQword'; SlotPosition=$bufferSlot } -LengthDescriptor @{ Kind='FrameDword'; SlotPosition=$lengthSlot }

    $newlineItem = Register-DataConstant -Value "`r`n"
    Emit-WriteCall -BufferDescriptor @{ Kind='DataAddress'; DataItem=$newlineItem } -LengthDescriptor @{ Kind='Immediate'; Value=2 }
}
function Emit-PrintInteger {
    param([object] $Node)
    $baseDepth = [int]$script:TempDepth
    $valueSlot = Get-TempSlotPosition -Depth ($baseDepth + 4)
    $writeLengthSlot = Get-TempSlotPosition -Depth ($baseDepth + 5)

    Emit-IntegerExpression -Node $Node
    Emit-StoreEaxFrame -SlotPosition $valueSlot
    $formatItem = Register-DataConstant -Value '%d'
    Emit-Win64NativeDescriptorCall -Module 'USER32.dll' -Name 'wsprintfA' -ParameterTypes @('LPSTR','LPCSTR','INT32') -ReturnType 'INT32' -ImportRva ([UInt32]0x3090) -ApiIsVariadic $true -ArgumentDescriptors @(
        @{ Kind='FrameAddress'; SlotPosition=0x30 },
        @{ Kind='DataAddress'; DataItem=$formatItem },
        @{ Kind='FrameDword'; SlotPosition=$valueSlot }
    )
    Emit-Bytes -Bytes ([byte[]]@(0x85,0xC0))
    Emit-JumpConditional -ConditionCode 0x8E -Label '__runtime_fail'
    Emit-StoreEaxFrame -SlotPosition 0x74

    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-Bytes -Bytes ([byte[]]@(0x83,0xC0,0x02))
    Emit-StoreEaxFrame -SlotPosition $writeLengthSlot
    Emit-LoadEaxFrame -SlotPosition 0x74
    Emit-LeaRdxFrame -SlotPosition 0x30
    Emit-Bytes -Bytes ([byte[]]@(0x48,0x01,0xC2))
    Emit-Bytes -Bytes ([byte[]]@(0xC6,0x02,0x0D,0xC6,0x42,0x01,0x0A))
    Emit-WriteCall -BufferDescriptor @{ Kind='FrameAddress'; SlotPosition=0x30 } -LengthDescriptor @{ Kind='FrameDword'; SlotPosition=$writeLengthSlot }
}
function Emit-PrintFrameDword {
    param([int] $SlotPosition)
    Emit-PrintInteger -Node ([pscustomobject]@{ Kind='FrameDword'; SlotPosition=$SlotPosition })
}
function Emit-Statement {
    param([object] $Statement, [int] $Depth = 0)
    if ($Depth -gt $script:MaxAstDepth) {
        Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message ("Code-generation statement depth exceeds the supported maximum of {0}." -f $script:MaxAstDepth)
    }
    switch ($Statement.Kind) {
        'Let' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'Pointer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            else { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            return
        }
        'Assign' {
            $slot = 0x80 + ([int]$Statement.Slot * 16)
            if ($Statement.Type -eq 'Integer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreEaxFrame -SlotPosition $slot }
            elseif ($Statement.Type -eq 'Pointer') { Emit-IntegerExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot }
            else { Emit-StringExpression -Node $Statement.Expression; Emit-StoreRaxFrame -SlotPosition $slot; Emit-StoreEdxFrame -SlotPosition ($slot + 8) }
            return
        }
        'Print' { if ($Statement.Expression.Type -eq 'Integer') { Emit-PrintInteger -Node $Statement.Expression } else { Emit-PrintString -Node $Statement.Expression }; return }
        'Block' { foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child -Depth ($Depth + 1) }; return }
        'If' {
            $elseLabel = New-UniqueLabel -Prefix 'if_else'
            $doneLabel = New-UniqueLabel -Prefix 'if_done'
            Emit-IntegerExpression -Node $Statement.Expression
            Emit-Bytes -Bytes ([byte[]]@(0x85, 0xC0)) # test eax,eax
            if ($Statement.ElseStatements.Count -gt 0) {
                Emit-JumpConditional -ConditionCode 0x84 -Label $elseLabel # jz else
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child -Depth ($Depth + 1) }
                Emit-Jump -Label $doneLabel
                Mark-CodeLabel -Label $elseLabel
                foreach ($child in $Statement.ElseStatements) { Emit-Statement -Statement $child -Depth ($Depth + 1) }
                Mark-CodeLabel -Label $doneLabel
            } else {
                Emit-JumpConditional -ConditionCode 0x84 -Label $doneLabel
                foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child -Depth ($Depth + 1) }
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
            foreach ($child in $Statement.Statements) { Emit-Statement -Statement $child -Depth ($Depth + 1) }
            Emit-Jump -Label $loopStart
            Mark-CodeLabel -Label $loopDone
            return
        }
        default { Throw-SourceError -Line $Statement.Line -Column $Statement.Column -Message ("Unsupported statement kind '{0}'." -f $Statement.Kind) }
    }
}
function Test-ExpressionContainsBuiltin {
    param([object] $Node, [string] $BuiltinName, [int] $Depth = 0)
    if ($null -eq $Node) { return $false }
    if ($Depth -gt $script:MaxAstDepth) {
        Throw-SourceError -Line $Node.Line -Column $Node.Column -Message ("Builtin scan expression depth exceeds the supported maximum of {0}." -f $script:MaxAstDepth)
    }
    if ($Node.Kind -eq 'Call' -and [string]$Node.Builtin -ceq $BuiltinName) { return $true }
    if ($Node.Kind -eq 'Call') {
        foreach ($argument in $Node.Arguments) {
            if (Test-ExpressionContainsBuiltin -Node $argument -BuiltinName $BuiltinName -Depth ($Depth + 1)) { return $true }
        }
    }
    if ($Node.Kind -eq 'Binary' -or $Node.Kind -eq 'Comparison') {
        if (Test-ExpressionContainsBuiltin -Node $Node.Left -BuiltinName $BuiltinName -Depth ($Depth + 1)) { return $true }
        if (Test-ExpressionContainsBuiltin -Node $Node.Right -BuiltinName $BuiltinName -Depth ($Depth + 1)) { return $true }
    }
    if ($Node.Kind -eq 'Unary') {
        return (Test-ExpressionContainsBuiltin -Node $Node.Operand -BuiltinName $BuiltinName -Depth ($Depth + 1))
    }
    return $false
}
function Test-StatementsContainBuiltin {
    param([object[]] $Statements, [string] $BuiltinName, [int] $Depth = 0)
    foreach ($statement in $Statements) {
        if ($Depth -gt $script:MaxAstDepth) {
            Throw-SourceError -Line $statement.Line -Column $statement.Column -Message ("Builtin scan statement depth exceeds the supported maximum of {0}." -f $script:MaxAstDepth)
        }
        if (Test-ExpressionContainsBuiltin -Node $statement.Expression -BuiltinName $BuiltinName) { return $true }
        if ($null -ne $statement.Statements -and
            (Test-StatementsContainBuiltin -Statements $statement.Statements -BuiltinName $BuiltinName -Depth ($Depth + 1))) { return $true }
        if ($null -ne $statement.ElseStatements -and
            (Test-StatementsContainBuiltin -Statements $statement.ElseStatements -BuiltinName $BuiltinName -Depth ($Depth + 1))) { return $true }
    }
    return $false
}
function Test-FunctionRequiresD3NonvolatileUnwindSaves {
    param([object] $Function)
    foreach ($name in @('Win64OsUnwindD3OuterSentinels','Win64OsUnwindD3InnerSentinels')) {
        if (Test-StatementsContainBuiltin -Statements $Function.BodyStatements -BuiltinName $name) { return $true }
        if (Test-ExpressionContainsBuiltin -Node $Function.ReturnExpression -BuiltinName $name) { return $true }
    }
    return $false
}

function Get-Win64D3NonvolatileSaveSpecs {
    return @(
        [pscustomobject]@{ Register='RBX'; Number=3; Store=[byte[]]@(0x48,0x89,0x9D); Load=[byte[]]@(0x48,0x8B,0x9D) },
        [pscustomobject]@{ Register='RSI'; Number=6; Store=[byte[]]@(0x48,0x89,0xB5); Load=[byte[]]@(0x48,0x8B,0xB5) },
        [pscustomobject]@{ Register='RDI'; Number=7; Store=[byte[]]@(0x48,0x89,0xBD); Load=[byte[]]@(0x48,0x8B,0xBD) },
        [pscustomobject]@{ Register='R12'; Number=12; Store=[byte[]]@(0x4C,0x89,0xA5); Load=[byte[]]@(0x4C,0x8B,0xA5) },
        [pscustomobject]@{ Register='R13'; Number=13; Store=[byte[]]@(0x4C,0x89,0xAD); Load=[byte[]]@(0x4C,0x8B,0xAD) },
        [pscustomobject]@{ Register='R14'; Number=14; Store=[byte[]]@(0x4C,0x89,0xB5); Load=[byte[]]@(0x4C,0x8B,0xB5) },
        [pscustomobject]@{ Register='R15'; Number=15; Store=[byte[]]@(0x4C,0x89,0xBD); Load=[byte[]]@(0x4C,0x8B,0xBD) }
    )
}
function Set-FrameSize {
    param([object] $Context, [int] $NodeCount, [object] $Function = $null)
    $Context.TempSlots = [Math]::Max(8, ($NodeCount + 8))
    $Context.ScratchPosition = [int](0x80 + ([int]$Context.SlotCount * 16) + ([int]$Context.TempSlots * 16))
    $required = [int]($Context.ScratchPosition + 0x1010)
    $Context.FrameSize = Align-Up -Value $required -Alignment 0x10
    if ($Context.FrameSize -gt 0x100000) { throw "Function or main frame is too large: $($Context.FrameSize) bytes." }

    # Plan the D.3 save locations before emitting __entry. Main's D.3 probe
    # inspects this immutable frame plan while it is being encoded, before
    # the function bodies and their prologues are emitted later in the file.
    $records = [System.Collections.Generic.List[object]]::new()
    $Context | Add-Member -NotePropertyName NonvolatileSaveRecords -NotePropertyValue $records -Force
    if ($null -ne $Function -and (Test-FunctionRequiresD3NonvolatileUnwindSaves -Function $Function)) {
        $saveSpecs = Get-Win64D3NonvolatileSaveSpecs
        for ($saveIndex=0; $saveIndex -lt $saveSpecs.Count; $saveIndex++) {
            $save = $saveSpecs[$saveIndex]
            $slotPosition = [int]$Context.ScratchPosition + 0x800 + ($saveIndex * 8)
            if (($slotPosition % 8) -ne 0 -or
                ($slotPosition + 8) -gt ([int]$Context.ScratchPosition + 0x1010) -or
                ($slotPosition + 8) -gt [int]$Context.FrameSize) {
                throw "D.3 nonvolatile save plan for $($save.Register) exceeds function '$($Function.Name)' frame bounds."
            }
            $records.Add([pscustomobject]@{
                Register=$save.Register; RegisterNumber=[int]$save.Number; SlotPosition=$slotPosition
                CodeOffset=0; Load=$save.Load
            })
        }
    }
    $Context | Add-Member -NotePropertyName UsesPostAllocationFrameBase -NotePropertyValue ($records.Count -gt 0) -Force
}
function Emit-StackProbe {
    param([int] $FrameSize)
    if ($FrameSize -le 0 -or ($FrameSize % 16) -ne 0) { throw "Invalid stack-probe frame size: $FrameSize" }
    # Windows x64 uses a special stack-probe helper contract: RAX carries the
    # allocation size; the helper preserves RAX and argument registers, and
    # may clobber only R10, R11, and flags. RSP remains unchanged until it
    # returns, after which the ordinary fixed SUB RSP is unwind-described.
    Emit-Bytes -Bytes ([byte[]]@(0xB8)); Emit-I32 -Value $FrameSize # mov eax,FrameSize
    Emit-Bytes -Bytes ([byte[]]@(0xE8))
    $dispOffset = $script:Code.Count
    Emit-I32 -Value 0
    $script:CodeFixups.Add([pscustomobject]@{ Kind = 'Code'; DispOffset = $dispOffset; Target = '__sharnou_chkstk' })
}
function Emit-Prologue {
    param([object] $Context, [object] $Function = $null)
    $script:ActiveContext = $Context; $script:TempDepth = 0
    $Context | Add-Member -NotePropertyName PrologueSize -NotePropertyValue 0 -Force
    $Context | Add-Member -NotePropertyName StackAllocCodeOffset -NotePropertyValue 0 -Force
    $Context | Add-Member -NotePropertyName FramePointerSetCodeOffset -NotePropertyValue 4 -Force
    $prologueStart = $script:Code.Count
    if ($null -eq $Context.PSObject.Properties['NonvolatileSaveRecords']) {
        throw "Frame context '$($Context.Name)' has no precomputed nonvolatile-save plan."
    }
    $requiresD3Saves = ($null -ne $Function) -and (Test-FunctionRequiresD3NonvolatileUnwindSaves -Function $Function)
    $saveSpecs = Get-Win64D3NonvolatileSaveSpecs
    $plannedSaveCount = @($Context.NonvolatileSaveRecords).Count
    if (($requiresD3Saves -and $plannedSaveCount -ne $saveSpecs.Count) -or
        ((-not $requiresD3Saves) -and $plannedSaveCount -ne 0)) {
        throw "Frame context '$($Context.Name)' has an inconsistent nonvolatile-save plan."
    }
    if ([bool]$Context.UsesPostAllocationFrameBase -ne [bool]$requiresD3Saves) {
        throw "Frame context '$($Context.Name)' has an inconsistent frame-base mode."
    }
    Emit-Bytes -Bytes ([byte[]]@(0x55, 0x48, 0x89, 0xE5)) # push rbp; provisional pre-allocation RBP
    Emit-StackProbe -FrameSize ([int]$Context.FrameSize)
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xEC)); Emit-I32 -Value $Context.FrameSize # sub rsp,imm32
    $Context.StackAllocCodeOffset = [int]($script:Code.Count - $prologueStart)
    if ($requiresD3Saves) {
        # Rebase RBP to the lowest address of the allocated frame. UWOP_SAVE_NONVOL
        # offsets are unsigned and are therefore encoded as positive offsets
        # from this post-allocation frame base.
        Emit-Bytes -Bytes ([byte[]]@(0x48, 0x89, 0xE5)) # mov rbp,rsp
        $Context.FramePointerSetCodeOffset = [int]($script:Code.Count - $prologueStart)
        for ($saveIndex=0; $saveIndex -lt $saveSpecs.Count; $saveIndex++) {
            $save = $saveSpecs[$saveIndex]
            $record = $Context.NonvolatileSaveRecords[$saveIndex]
            $slotPosition = [int]$Context.ScratchPosition + 0x800 + ($saveIndex * 8)
            if ($record.Register -cne $save.Register -or
                [int]$record.RegisterNumber -ne [int]$save.Number -or
                [int]$record.SlotPosition -ne $slotPosition -or
                ($slotPosition % 8) -ne 0 -or
                ($slotPosition + 8) -gt ([int]$Context.ScratchPosition + 0x1010) -or
                ($slotPosition + 8) -gt [int]$Context.FrameSize) {
                throw "D.3 nonvolatile save plan for $($save.Register) is inconsistent with function '$($Function.Name)' frame bounds."
            }
            Emit-Bytes -Bytes $save.Store
            Emit-I32 -Value (Get-FrameDisp -SlotPosition $slotPosition)
            $record.CodeOffset = [int]($script:Code.Count - $prologueStart)
        }
    }
    $Context.PrologueSize = [int]($script:Code.Count - $prologueStart)
    if ($Context.PrologueSize -gt 255) { throw "Generated unwind prologue exceeds 255 bytes: $($Context.PrologueSize)." }
    if ($null -ne $Function) {
        if ($Function.Parameters.Count -gt 16) {
            throw "Function '$($Function.Name)' exceeds the supported Windows x64 integer-argument limit of 16."
        }
        for ($i = 0; $i -lt [Math]::Min(4, $Function.Parameters.Count); $i++) {
            $slotPosition = 0x80 + ($i * 16)
            switch ($i) {
                0 { Emit-StoreEcxFrame -SlotPosition $slotPosition }
                1 { Emit-StoreEdxFrame -SlotPosition $slotPosition }
                2 { Emit-StoreR8dFrame -SlotPosition $slotPosition }
                3 { Emit-StoreR9dFrame -SlotPosition $slotPosition }
            }
        }
        # Windows x64 arguments 5..16 are passed in 8-byte stack slots.
        # After PUSH RBP, the first stack argument is at [old RBP+0x30].
        if ($requiresD3Saves -and $Function.Parameters.Count -gt 4) {
            # D.3 RBP names the post-allocation frame base. Recover the original
            # caller-facing base in volatile R10 for incoming stack arguments.
            Emit-Bytes -Bytes ([byte[]]@(0x4C, 0x8D, 0x95)) # lea r10,[rbp+FrameSize]
            Emit-I32 -Value ([int]$Context.FrameSize)
        }
        for ($i = 4; $i -lt $Function.Parameters.Count; $i++) {
            $slotPosition = 0x80 + ($i * 16)
            $incomingOffset = 0x30 + (($i - 4) * 8)
            if ($requiresD3Saves) {
                Emit-Bytes -Bytes ([byte[]]@(0x41, 0x8B, 0x82)) # mov eax,dword ptr [r10+disp32]
            } else {
                Emit-Bytes -Bytes ([byte[]]@(0x8B, 0x85)) # mov eax,dword ptr [rbp+disp32]
            }
            Emit-I32 -Value $incomingOffset
            Emit-StoreEaxFrame -SlotPosition $slotPosition
        }
    }
    Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'GetStdHandle' -ParameterTypes @('DWORD') -ReturnType 'HANDLE' -ArgumentDescriptors @(@{ Kind='Immediate'; Value=4294967285 })
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x85, 0xC0)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-Bytes -Bytes ([byte[]]@(0x48, 0x83, 0xF8, 0xFF)); Emit-JumpConditional -ConditionCode 0x84 -Label '__runtime_fail'
    Emit-StoreRaxFrame -SlotPosition 0x78
}
function New-UnwindInfoBytes {
    param([object] $Context)
    $frameSize = [int]$Context.FrameSize
    if ($frameSize -lt 0x1000 -or ($frameSize % 16) -ne 0) { throw "Unwind metadata received an invalid frame size: $frameSize." }
    $allocInfo = if ($frameSize -le 0x7FFF8) { 0 } else { 1 }
    $codeSlots = [System.Collections.Generic.List[byte]]::new()
    $saveRecords = @($Context.NonvolatileSaveRecords)
    $framePointerSetCodeOffset = [int]$Context.FramePointerSetCodeOffset
    if ($framePointerSetCodeOffset -le 0 -or $framePointerSetCodeOffset -gt [int]$Context.PrologueSize) {
        throw "Unwind metadata received an invalid RBP establishment offset: $framePointerSetCodeOffset."
    }
    $expectedFramePointerSetCodeOffset = if ($saveRecords.Count -gt 0) {
        [int]$Context.StackAllocCodeOffset + 3
    } else {
        4
    }
    if ($framePointerSetCodeOffset -ne $expectedFramePointerSetCodeOffset) {
        throw "Unwind metadata RBP establishment offset $framePointerSetCodeOffset does not match expected $expectedFramePointerSetCodeOffset."
    }
    foreach ($record in ($saveRecords | Sort-Object CodeOffset -Descending)) {
        if ($record.CodeOffset -le 0 -or $record.CodeOffset -gt [int]$Context.PrologueSize -or
            ($record.SlotPosition % 8) -ne 0 -or $record.SlotPosition -lt 0 -or
            ($record.SlotPosition + 8) -gt $frameSize) {
            throw "Unwind metadata contains an invalid nonvolatile save for $($record.Register)."
        }
        $scaledOffset = [UInt16]([int]$record.SlotPosition / 8)
        $codeSlots.Add([byte]$record.CodeOffset)
        $codeSlots.Add([byte](($record.RegisterNumber -shl 4) -bor 0x04)) # UWOP_SAVE_NONVOL
        $codeSlots.AddRange([BitConverter]::GetBytes($scaledOffset))
    }

    if ($framePointerSetCodeOffset -gt [int]$Context.StackAllocCodeOffset) {
        $codeSlots.Add([byte]$framePointerSetCodeOffset); $codeSlots.Add([byte]0x03) # UWOP_SET_FPREG after allocation
    }
    $codeSlots.Add([byte]$Context.StackAllocCodeOffset)
    $codeSlots.Add([byte](($allocInfo -shl 4) -bor 0x01)) # UWOP_ALLOC_LARGE
    if ($allocInfo -eq 0) {
        $scaledSize = [UInt16]($frameSize / 8)
        $codeSlots.AddRange([BitConverter]::GetBytes($scaledSize))
    } else {
        $codeSlots.AddRange([BitConverter]::GetBytes([UInt32]$frameSize))
    }
    if ($framePointerSetCodeOffset -le [int]$Context.StackAllocCodeOffset) {
        $codeSlots.Add([byte]$framePointerSetCodeOffset); $codeSlots.Add([byte]0x03) # UWOP_SET_FPREG before allocation
    }
    $codeSlots.Add([byte]1); $codeSlots.Add([byte]0x50) # UWOP_PUSH_NONVOL RBP

    $countOfCodes = [int]($codeSlots.Count / 2)
    if (($codeSlots.Count % 2) -ne 0) { throw 'Internal UNWIND_CODE slot stream is not 2-byte aligned.' }
    if (($countOfCodes % 2) -ne 0) { $codeSlots.Add([byte]0); $codeSlots.Add([byte]0) }

    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bytes.Add([byte]1) # version 1, flags 0
    $bytes.Add([byte]$Context.PrologueSize)
    $bytes.Add([byte]$countOfCodes)
    $bytes.Add([byte]0x05) # RBP frame register, offset 0; D.3 rebases it to post-allocation RSP
    $bytes.AddRange($codeSlots)
    return ,$bytes.ToArray()
}
function Emit-Epilogue {
    param([object] $Context = $script:ActiveContext)
    $saveRecords = @($Context.NonvolatileSaveRecords)
    $isD4ControlPcTarget = ([string]$Context.Name -ceq 'd4_inner')
    foreach ($record in ($saveRecords | Sort-Object RegisterNumber -Descending)) {
        if ($isD4ControlPcTarget) {
            Mark-CodeLabel -Label ("d4_inner_epilogue_mov_{0}" -f ([string]$record.Register).ToLowerInvariant())
        }
        Emit-Bytes -Bytes ([byte[]]$record.Load)
        Emit-I32 -Value (Get-FrameDisp -SlotPosition ([int]$record.SlotPosition))
    }
    if ($saveRecords.Count -gt 0) {
        # D.3 frames establish RBP at the low address of the fixed allocation.
        # Restore their positive-offset saves, then release the allocation.
        if ($isD4ControlPcTarget) { Mark-CodeLabel -Label 'd4_inner_epilogue_add_rsp' }
        Emit-Bytes -Bytes ([byte[]]@(0x48, 0x81, 0xC4)) # add rsp,FrameSize
        Emit-I32 -Value ([int]$Context.FrameSize)
        if ($isD4ControlPcTarget) { Mark-CodeLabel -Label 'd4_inner_epilogue_pop_rbp' }
        Emit-Bytes -Bytes ([byte[]]@(0x5D)) # pop rbp
        if ($isD4ControlPcTarget) { Mark-CodeLabel -Label 'd4_inner_epilogue_ret' }
        Emit-Bytes -Bytes ([byte[]]@(0xC3)) # ret
    } else {
        Emit-Bytes -Bytes ([byte[]]@(0x48, 0x8D, 0x65, 0x00, 0x5D, 0xC3)) # lea rsp,[rbp+0]; pop rbp; ret
    }
}
function Test-ImageBasic {
    param([byte[]] $Image)
    if ($Image.Length -lt 0x400 -or $Image[0] -ne 0x4D -or $Image[1] -ne 0x5A) { throw 'Internal linker validation: invalid DOS header.' }
    $pe = [BitConverter]::ToInt32($Image, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $Image.Length -or $Image[$pe] -ne 0x50 -or $Image[$pe + 1] -ne 0x45) { throw 'Internal linker validation: invalid PE header/signature.' }
    if ([BitConverter]::ToUInt16($Image, $pe + 4) -ne 0x8664) { throw 'Internal linker validation: target machine is not AMD64.' }
    if ([BitConverter]::ToUInt16($Image, $pe + 24) -ne 0x020B) { throw 'Internal linker validation: optional header is not PE32+.' }
    $count = [BitConverter]::ToUInt16($Image, $pe + 6); if ($count -ne 6) { throw "Internal linker validation: expected six sections, found $count." }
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
    $exceptionRva = [BitConverter]::ToUInt32($Image, $optional + 136); $exceptionSize = [BitConverter]::ToUInt32($Image, $optional + 140)
    if ($exceptionRva -eq 0 -or $exceptionSize -lt 12 -or ($exceptionSize % 12) -ne 0) { throw 'Internal linker validation: x64 exception/unwind directory is missing or malformed.' }
}

if (-not [Environment]::Is64BitOperatingSystem) { throw 'The Sharnou compiler emits x64 PE32+ executables and requires 64-bit Windows.' }
$sourceItem = Get-Item -LiteralPath $Source -ErrorAction Stop
if ($sourceItem.PSIsContainer) { throw "Source path is not a file: $Source" }
$sourceFullPath = $sourceItem.FullName; $outputFullPath = [System.IO.Path]::GetFullPath($Output)
if ([string]::Equals($sourceFullPath, $outputFullPath, [System.StringComparison]::OrdinalIgnoreCase)) { throw 'The output path must not overwrite the source file.' }
if (Test-Path -LiteralPath $outputFullPath) { Remove-Item -LiteralPath $outputFullPath -Force }

$script:Functions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:Builtins = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:NativeAbiManifest = Load-ManifestNativeAbi
$script:NativeImports = $script:NativeAbiManifest.Imports
$script:NativeOsUnwindManifest = Get-SharnouWin64OsUnwindAbiManifest
if ($script:NativeOsUnwindManifest.Schema -cne 'sharnou.devagent.win64-os-unwind.v2' -or
    $script:NativeOsUnwindManifest.Architecture -cne 'AMD64' -or
    $script:NativeOsUnwindManifest.CallingConvention -cne 'MicrosoftX64' -or
    @($script:NativeOsUnwindManifest.Imports).Count -ne 3) {
    throw 'Win64 OS unwind diagnostic import contract is malformed or unsupported.'
}
foreach ($osImport in $script:NativeOsUnwindManifest.Imports) {
    $identity = [string]$osImport.Module + '!' + [string]$osImport.Name
    if ($script:NativeImports.ContainsKey($identity)) { throw "Duplicate OS unwind diagnostic import identity: $identity" }
    $signature = New-CompilerNativeSignature -Module $osImport.Module -Name $osImport.Name -ParameterTypeNames $osImport.ParameterTypes -ReturnTypeName $osImport.ReturnType -ImportRva ([UInt32](0x3000 + [int]$osImport.IatOffset)) -Manifest $script:NativeOsUnwindManifest
    $script:NativeImports.Add($identity,[pscustomobject]@{ Module=$osImport.Module; Name=$osImport.Name; Signature=$signature; ManifestEntry=$osImport })
}
$builtinDefinitions = @(
    [pscustomobject]@{ Name = 'sh_abi_nonvolatile_probe'; Builtin = 'AbiNonvolatileProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_length'; Builtin = 'StringLength'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_string_equal'; Builtin = 'StringEqual'; ParameterTypes = @('String', 'String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_log'; Builtin = 'Log'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_fill'; Builtin = 'MemoryFill'; ParameterTypes = @('Integer', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_memory_byte_at'; Builtin = 'MemoryByteAt'; ParameterTypes = @('Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_exists'; Builtin = 'FileExists'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_file_size'; Builtin = 'FileSize'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_count'; Builtin = 'AssetReadCount'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_asset_read_byte'; Builtin = 'AssetReadByte'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_probe'; Builtin = 'WindowProbe'; ParameterTypes = @('String'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_window_pump_once'; Builtin = 'WindowPump'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_thread_sync_probe'; Builtin = 'ThreadSyncProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_d3d11_render_demo'; Builtin = 'D3D11RenderDemo'; ParameterTypes = @('String', 'Integer'); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_capture_context_d1'; Builtin = 'Win64OsUnwindD1CaptureProbe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_os_unwind_d2_probe'; Builtin = 'Win64OsUnwindD2Probe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_unwind_d3_outer_frame'; Builtin = 'Win64OsUnwindD3OuterSentinels'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_unwind_d3_inner_frame'; Builtin = 'Win64OsUnwindD3InnerSentinels'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_os_unwind_d3_probe'; Builtin = 'Win64OsUnwindD3Probe'; ParameterTypes = @(); ReturnType = 'Integer' },
    [pscustomobject]@{ Name = 'sh_win64_os_unwind_d3_runner'; Builtin = 'Win64OsUnwindD3Runner'; ParameterTypes = @(); ReturnType = 'Integer' }
    [pscustomobject]@{ Name = 'sh_win64_os_unwind_d4_probe'; Builtin = 'Win64OsUnwindD4Probe'; ParameterTypes = @(); ReturnType = 'Integer' }
    [pscustomobject]@{ Name = 'sh_win64_os_unwind_d5_probe'; Builtin = 'Win64OsUnwindD5Probe'; ParameterTypes = @(); ReturnType = 'Integer' }
)
foreach ($definition in $builtinDefinitions) { $script:Builtins.Add($definition.Name, $definition) }

# Native ABI smoke imports are deliberately limited to side-effect-free process
# identity queries and the Winsock thread-local error accessor. Network startup,
# name resolution, socket creation, TLS and certificate APIs are not callable here.
$nativeSmokeDefinitions = @(
    [pscustomobject]@{ Alias='native_GetCurrentProcess'; Module='KERNEL32.dll'; Name='GetCurrentProcess'; Parameters=@(); Return='HANDLE'; IatOffset=0x178 },
    [pscustomobject]@{ Alias='native_GetProcessId'; Module='KERNEL32.dll'; Name='GetProcessId'; Parameters=@('HANDLE'); Return='DWORD'; IatOffset=0x180 },
    [pscustomobject]@{ Alias='native_GetCurrentProcessId'; Module='KERNEL32.dll'; Name='GetCurrentProcessId'; Parameters=@(); Return='DWORD'; IatOffset=0x188 },
    [pscustomobject]@{ Alias='native_IsProcessorFeaturePresent'; Module='KERNEL32.dll'; Name='IsProcessorFeaturePresent'; Parameters=@('DWORD'); Return='BOOL'; IatOffset=0x190 }
)
foreach ($safeImport in $nativeSmokeDefinitions) {
    $signature = New-CompilerNativeSignature -Module $safeImport.Module -Name $safeImport.Name -ParameterTypeNames $safeImport.Parameters -ReturnTypeName $safeImport.Return -ImportRva ([UInt32](0x3000 + $safeImport.IatOffset))
    $signature.ImportRva = [UInt32](0x3000 + $safeImport.IatOffset)
    $registryKey = $safeImport.Module + '!' + $safeImport.Name
    if ($script:NativeImports.ContainsKey($registryKey)) { throw "Duplicate safe native ABI import identity: $registryKey" }
    $script:NativeImports.Add($registryKey,[pscustomobject]@{ Module=$safeImport.Module; Name=$safeImport.Name; Signature=$signature; ManifestEntry=$null })
    $parameterTypes = @($signature.Parameters | ForEach-Object { $_.Type })
    $script:Builtins.Add($safeImport.Alias,[pscustomobject]@{ Name=$safeImport.Alias; Builtin='NativeImport'; ParameterTypes=$parameterTypes; ReturnType=$signature.ReturnType; Signature=$signature })
}

$wsaEntry = $script:NativeImports['Ws2_32.dll!WSAGetLastError']
$wsaSignature = $wsaEntry.Signature
$wsaSignature.ImportRva = [UInt32]0x31A0
$script:Builtins.Add('native_WSAGetLastError',[pscustomobject]@{
    Name='native_WSAGetLastError'; Builtin='NativeImport'; ParameterTypes=@()
    ReturnType='Integer'; Signature=$wsaSignature
})

# Typed Win32 import registry used by the compiler-owned native descriptor emitter.
# Each entry is a closed DLL/symbol identity and has a manifest-style type signature.
$script:NativeWin32Specs = @(
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetStdHandle'; Types=@('DWORD'); Return='HANDLE'; Iat=0x70 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='WriteFile'; Types=@('HANDLE','LPCVOID','DWORD','LPDWORD','LPOVERLAPPED'); Return='BOOL'; Iat=0x78 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='ExitProcess'; Types=@('UINT'); Return='VOID'; Iat=0x80 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='CreateFileA'; Types=@('LPCSTR','DWORD','DWORD','LPSECURITY_ATTRIBUTES','DWORD','DWORD','HANDLE'); Return='HANDLE'; Iat=0xA0 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetFileSizeEx'; Types=@('HANDLE','PLARGE_INTEGER'); Return='BOOL'; Iat=0xA8 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='ReadFile'; Types=@('HANDLE','LPVOID','DWORD','LPDWORD','LPOVERLAPPED'); Return='BOOL'; Iat=0xB0 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='CloseHandle'; Types=@('HANDLE'); Return='BOOL'; Iat=0xB8 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetModuleHandleA'; Types=@('LPCSTR'); Return='HMODULE'; Iat=0xC0 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='CreateThread'; Types=@('LPSECURITY_ATTRIBUTES','SIZE_T','LPTHREAD_START_ROUTINE','LPVOID','DWORD','LPDWORD'); Return='HANDLE'; Iat=0xC8 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='WaitForSingleObject'; Types=@('HANDLE','DWORD'); Return='DWORD'; Iat=0xD0 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='CreateMutexA'; Types=@('LPSECURITY_ATTRIBUTES','BOOL','LPCSTR'); Return='HANDLE'; Iat=0xD8 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='ReleaseMutex'; Types=@('HANDLE'); Return='BOOL'; Iat=0xE0 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetCurrentProcess'; Types=@(); Return='HANDLE'; Iat=0x178 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetProcessId'; Types=@('HANDLE'); Return='DWORD'; Iat=0x180 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='GetCurrentProcessId'; Types=@(); Return='DWORD'; Iat=0x188 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='IsProcessorFeaturePresent'; Types=@('DWORD'); Return='BOOL'; Iat=0x190 },
    [pscustomobject]@{ Module='USER32.dll'; Name='CreateWindowExA'; Types=@('DWORD','LPCSTR','LPCSTR','DWORD','INT32','INT32','INT32','INT32','HWND','HMENU','HINSTANCE','LPVOID'); Return='HWND'; Iat=0xF0 },
    [pscustomobject]@{ Module='USER32.dll'; Name='ShowWindow'; Types=@('HWND','INT32'); Return='BOOL'; Iat=0xF8 },
    [pscustomobject]@{ Module='USER32.dll'; Name='UpdateWindow'; Types=@('HWND'); Return='BOOL'; Iat=0x100 },
    [pscustomobject]@{ Module='USER32.dll'; Name='PeekMessageA'; Types=@('LPMSG','HWND','UINT','UINT','UINT'); Return='BOOL'; Iat=0x108 },
    [pscustomobject]@{ Module='USER32.dll'; Name='TranslateMessage'; Types=@('LPMSG'); Return='BOOL'; Iat=0x110 },
    [pscustomobject]@{ Module='USER32.dll'; Name='DispatchMessageA'; Types=@('LPMSG'); Return='I64'; Iat=0x118 },
    [pscustomobject]@{ Module='USER32.dll'; Name='DestroyWindow'; Types=@('HWND'); Return='BOOL'; Iat=0x120 },
    [pscustomobject]@{ Module='USER32.dll'; Name='IsWindow'; Types=@('HWND'); Return='BOOL'; Iat=0x168 },
    [pscustomobject]@{ Module='D3D11.dll'; Name='D3D11CreateDeviceAndSwapChain'; Types=@('LPVOID','INT32','HMODULE','DWORD','PD3D_FEATURE_LEVEL','UINT','UINT','PDXGI_SWAP_CHAIN_DESC','PPDXGI_SWAP_CHAIN','PPD3D11_DEVICE','PD3D_FEATURE_LEVEL','PPD3D11_DEVICE_CONTEXT'); Return='INT32'; Iat=0x130 },
    [pscustomobject]@{ Module='DXGI.dll'; Name='CreateDXGIFactory'; Types=@('REFIID','PVOID_PTR'); Return='INT32'; Iat=0x140 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='QueryPerformanceCounter'; Types=@('PLARGE_INTEGER'); Return='BOOL'; Iat=0x150 },
    [pscustomobject]@{ Module='KERNEL32.dll'; Name='QueryPerformanceFrequency'; Types=@('PLARGE_INTEGER'); Return='BOOL'; Iat=0x158 }
)
foreach ($spec in $script:NativeWin32Specs) {
    $identity = [string]$spec.Module + '!' + [string]$spec.Name
    $signature = New-CompilerNativeSignature -Module $spec.Module -Name $spec.Name -ParameterTypeNames $spec.Types -ReturnTypeName $spec.Return -ImportRva ([UInt32](0x3000 + [int]$spec.Iat))
    if ($script:NativeImports.ContainsKey($identity)) {
        $existing = $script:NativeImports[$identity]
        if ($existing.Signature.ParameterCount -ne $signature.ParameterCount -or $existing.Signature.ReturnCanonicalType -cne $signature.ReturnCanonicalType) {
            throw "Manifest and compiler native import declarations conflict for $identity."
        }
    } else {
        $script:NativeImports.Add($identity,[pscustomobject]@{ Module=$spec.Module; Name=$spec.Name; Signature=$signature; ManifestEntry=$null })
    }
}
$script:Modules = [System.Collections.Generic.List[object]]::new()
$script:ModuleMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
$script:FunctionIndex = 0
$script:SourceDisplay = $sourceFullPath
$rootModule = Load-Module -Path $sourceFullPath -IsRoot $true
foreach ($module in $script:Modules) { $script:SourceDisplay = $module.Path; Collect-FunctionHeaders -Module $module }

$script:MainStatements = [System.Collections.Generic.List[object]]::new()
$script:MainContext = [pscustomobject]@{ Name = '__entry'; SlotCount = 0; TempSlots = 0; ScratchPosition = 0; FrameSize = 0; Statements = $script:MainStatements }
$script:Scopes = [System.Collections.Generic.List[object]]::new(); Push-Scope
$script:ActiveContext = $script:MainContext; $script:CurrentFunction = $null; $script:BlockDepth = 0
foreach ($module in $script:Modules) { Parse-Module -Module $module }

Set-FrameSize -Context $script:MainContext -NodeCount (Get-StatementsNodeCount -Statements $script:MainStatements.ToArray())
foreach ($functionObject in $script:Functions.Values) {
    if ($null -eq $functionObject.Context) { throw "Function '$($functionObject.Name)' was declared but not parsed." }
    Set-FrameSize -Context $functionObject.Context -NodeCount (Get-StatementsNodeCount -Statements $functionObject.BodyStatements -ReturnExpression $functionObject.ReturnExpression) -Function $functionObject
}

$script:Code = [System.Collections.Generic.List[byte]]::new()
$script:CodeFixups = [System.Collections.Generic.List[object]]::new()
$script:CodeLabels = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
$script:DataItems = [System.Collections.Generic.List[object]]::new()
$script:DataMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
$script:DataLength = 8 # reserved absolute entry-point anchor, patched by the base-relocation directory
$script:UniqueLabel = 0

# Entry point: main code owns a stack frame; every function gets its own frame.
Mark-CodeLabel -Label '__entry'
Emit-Prologue -Context $script:MainContext
foreach ($statement in $script:MainStatements) { Emit-Statement -Statement $statement }
Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'ExitProcess' -ParameterTypes @('UINT') -ReturnType 'VOID' -ArgumentDescriptors @(@{ Kind='Immediate'; Value=0 }); Emit-Bytes -Bytes ([byte[]]@(0xCC))
Mark-CodeLabel -Label '__runtime_fail'
Emit-Win64NativeDescriptorCall -Module 'KERNEL32.dll' -Name 'ExitProcess' -ParameterTypes @('UINT') -ReturnType 'VOID' -ArgumentDescriptors @(@{ Kind='Immediate'; Value=1 }); Emit-Bytes -Bytes ([byte[]]@(0xCC))

foreach ($functionObject in ($script:Functions.Values | Sort-Object Index)) {
    Mark-CodeLabel -Label $functionObject.Label
    Emit-Prologue -Context $functionObject.Context -Function $functionObject
    foreach ($statement in $functionObject.BodyStatements) { Emit-Statement -Statement $statement }
    $script:ActiveContext = $functionObject.Context; $script:TempDepth = 0
    Emit-IntegerExpression -Node $functionObject.ReturnExpression
    Emit-Epilogue -Context $functionObject.Context
}
# Windows x64 stack-probe helper. This is a leaf routine using only R10/R11
# and flags; RAX (the requested allocation size), argument registers, RSP, and
# all nonvolatile registers are preserved. Leaf routines require no .pdata row.
$stackProbeOffset = [int]$script:Code.Count
Mark-CodeLabel -Label '__sharnou_chkstk'
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xE2)) # mov r10,rsp (includes the call return address)
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x89, 0xC3)) # mov r11,rax
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x83, 0xEB, 0x08)) # sub r11,8 (adjust for the call return address)
$probeLoopLabel = New-UniqueLabel -Prefix 'chkstk_loop'
$probeTailLabel = New-UniqueLabel -Prefix 'chkstk_tail'
$probeDoneLabel = New-UniqueLabel -Prefix 'chkstk_done'
Mark-CodeLabel -Label $probeLoopLabel
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x81, 0xFB, 0x00, 0x10, 0x00, 0x00)) # cmp r11,1000h
Emit-JumpConditional -ConditionCode 0x82 -Label $probeTailLabel
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x81, 0xEA, 0x00, 0x10, 0x00, 0x00)) # sub r10,1000h
Emit-Bytes -Bytes ([byte[]]@(0x41, 0xF6, 0x02, 0x00)) # test byte ptr [r10],0
Emit-Bytes -Bytes ([byte[]]@(0x49, 0x81, 0xEB, 0x00, 0x10, 0x00, 0x00)) # sub r11,1000h
Emit-Jump -Label $probeLoopLabel
Mark-CodeLabel -Label $probeTailLabel
Emit-Bytes -Bytes ([byte[]]@(0x4D, 0x85, 0xDB)) # test r11,r11
Emit-JumpConditional -ConditionCode 0x84 -Label $probeDoneLabel
Emit-Bytes -Bytes ([byte[]]@(0x4D, 0x29, 0xDA)) # sub r10,r11
Emit-Bytes -Bytes ([byte[]]@(0x41, 0xF6, 0x02, 0x00)) # test byte ptr [r10],0
Mark-CodeLabel -Label $probeDoneLabel
Emit-Bytes -Bytes ([byte[]]@(0xC3)) # ret; RAX is deliberately unchanged

# WINAPI thread callback used by the thread/synchronization smoke-test intrinsic.
$workerOffset = [int]$script:Code.Count
Mark-CodeLabel -Label '__sharnou_worker'
Emit-Bytes -Bytes ([byte[]]@(0x31, 0xC0, 0xC3)) # return DWORD 0

# The stack-probe helper and worker callback are true leaf routines and need
# no RUNTIME_FUNCTION entries. Every frame-owning function gets x64 unwind data.
$orderedFunctions = @($script:Functions.Values | Sort-Object Index)
$runtimeFunctionSpecs = [System.Collections.Generic.List[object]]::new()
$entryEndOffset = if ($orderedFunctions.Count -gt 0) { [int]$script:CodeLabels[$orderedFunctions[0].Label] } else { $stackProbeOffset }
$runtimeFunctionSpecs.Add([pscustomobject]@{ StartOffset = [int]$script:CodeLabels['__entry']; EndOffset = $entryEndOffset; Context = $script:MainContext; UnwindBytes = $null; UnwindOffset = 0 })
for ($functionIndex = 0; $functionIndex -lt $orderedFunctions.Count; $functionIndex++) {
    $functionObject = $orderedFunctions[$functionIndex]
    $startOffset = [int]$script:CodeLabels[$functionObject.Label]
    $endOffset = if (($functionIndex + 1) -lt $orderedFunctions.Count) { [int]$script:CodeLabels[$orderedFunctions[$functionIndex + 1].Label] } else { $stackProbeOffset }
    if ($endOffset -le $startOffset) { throw "Invalid generated function range for '$($functionObject.Name)'." }
    $runtimeFunctionSpecs.Add([pscustomobject]@{ StartOffset = $startOffset; EndOffset = $endOffset; Context = $functionObject.Context; UnwindBytes = $null; UnwindOffset = 0 })
}
foreach ($runtimeFunction in $runtimeFunctionSpecs) {
    $runtimeFunction.UnwindBytes = New-UnwindInfoBytes -Context $runtimeFunction.Context
}
$xdataLength = 0
foreach ($runtimeFunction in $runtimeFunctionSpecs) {
    $xdataLength = Align-Up -Value $xdataLength -Alignment 4
    $runtimeFunction.UnwindOffset = $xdataLength
    $xdataLength += $runtimeFunction.UnwindBytes.Length
}
$pdataLength = $runtimeFunctionSpecs.Count * 12
if ($pdataLength -le 0 -or $xdataLength -le 0) { throw 'Generated PE unwind tables cannot be empty.' }

$codeBytes = $script:Code.ToArray()
if ($codeBytes.Length -le 0) { throw 'Generated .text section is empty.' }
if ($codeBytes.Length -gt 0x01000000) { throw "Generated .text section is too large: $($codeBytes.Length) bytes; maximum is 16777216." }

# Size each virtual section to a full 4 KiB page and place later sections after it.
# This keeps the legacy RVAs for small code while allowing .text to grow beyond 4096 bytes.
$textRva = [UInt32]0x1000
$textVirtualSpan = Align-Up -Value $codeBytes.Length -Alignment 0x1000
if ($script:DataLength -gt 0x1000) { throw "Generated .rdata section is too large: $($script:DataLength) bytes; maximum is 4096." }
$dataVirtualSpan = Align-Up -Value ([Math]::Max(8, $script:DataLength)) -Alignment 0x1000
$idataVirtualSpan = Align-Up -Value 0x800 -Alignment 0x1000
$relocVirtualSpan = Align-Up -Value 12 -Alignment 0x1000
$pdataVirtualSpan = Align-Up -Value $pdataLength -Alignment 0x1000
$xdataVirtualSpan = Align-Up -Value $xdataLength -Alignment 0x1000
$dataRva = [UInt32]([long]$textRva + [long]$textVirtualSpan)
$idataRva = [UInt32]([long]$dataRva + [long]$dataVirtualSpan)
$relocRva = [UInt32]([long]$idataRva + [long]$idataVirtualSpan)
$pdataRva = [UInt32]([long]$relocRva + [long]$relocVirtualSpan)
$xdataRva = [UInt32]([long]$pdataRva + [long]$pdataVirtualSpan)
$sizeOfImage = [UInt32]([long]$xdataRva + [long]$xdataVirtualSpan)
if ([UInt64]$sizeOfImage -gt [UInt32]::MaxValue) { throw 'Linked image exceeds the PE32+ 32-bit RVA address space.' }

# Build sorted x64 RUNTIME_FUNCTION entries and their 4-byte-aligned UNWIND_INFO records.
$pdataBytes = [byte[]]::new($pdataLength)
$xdataBytes = [byte[]]::new($xdataLength)
for ($runtimeIndex = 0; $runtimeIndex -lt $runtimeFunctionSpecs.Count; $runtimeIndex++) {
    $runtimeFunction = $runtimeFunctionSpecs[$runtimeIndex]
    $recordOffset = $runtimeIndex * 12
    Set-U32 -Buffer $pdataBytes -Offset $recordOffset -Value ([UInt32]([long]$textRva + [long]$runtimeFunction.StartOffset))
    Set-U32 -Buffer $pdataBytes -Offset ($recordOffset + 4) -Value ([UInt32]([long]$textRva + [long]$runtimeFunction.EndOffset))
    Set-U32 -Buffer $pdataBytes -Offset ($recordOffset + 8) -Value ([UInt32]([long]$xdataRva + [long]$runtimeFunction.UnwindOffset))
    [System.Buffer]::BlockCopy($runtimeFunction.UnwindBytes, 0, $xdataBytes, $runtimeFunction.UnwindOffset, $runtimeFunction.UnwindBytes.Length)
}

# Patch RIP-relative data references, IAT calls, conditional branches, and internal rel32 calls.
foreach ($fixup in $script:CodeFixups) {
    if ($fixup.Kind -eq 'Data') { $targetRva = [long]$dataRva + [long]$fixup.Target.Offset }
    elseif ($fixup.Kind -eq 'Iat') { $targetRva = [long]$idataRva + [long]$fixup.TargetOffset }
    elseif ($fixup.Kind -eq 'Code' -or $fixup.Kind -eq 'Call') {
        if (-not $script:CodeLabels.ContainsKey([string]$fixup.Target)) { throw "Unresolved internal linker symbol: $($fixup.Target)" }
        $targetRva = [long]$textRva + [long]$script:CodeLabels[[string]$fixup.Target]
    } else { throw "Unknown code fixup kind: $($fixup.Kind)" }
    $nextRva = [long]0x1000 + [long]$fixup.DispOffset + 4; $displacement = $targetRva - $nextRva
    if ($displacement -lt [int]::MinValue -or $displacement -gt [int]::MaxValue) { throw "RIP-relative/call displacement is out of range: $displacement" }
    $dispBytes = [BitConverter]::GetBytes([int32]$displacement)
    for ($j = 0; $j -lt 4; $j++) { $script:Code[$fixup.DispOffset + $j] = $dispBytes[$j] }
}
$codeBytes = $script:Code.ToArray()
$dataBytes = [byte[]]::new([Math]::Max(8, $script:DataLength))
# Relocated pointer used by the linker's relocation/verification self-check.
Set-U64 -Buffer $dataBytes -Offset 0 -Value ([UInt64]([Int64]0x140001000))
foreach ($item in $script:DataItems) { if ($item.Bytes.Length -gt 0) { Set-Bytes -Buffer $dataBytes -Offset $item.Offset -Bytes $item.Bytes } }

# Dynamically sized RVA layout and independently aligned raw file layout: .text/.rdata/.idata/.reloc.
$textRawSize = Align-Up -Value $codeBytes.Length -Alignment 0x200
$dataRawSize = Align-Up -Value $dataBytes.Length -Alignment 0x200
# Milestone 5 import builder. Existing IAT offsets (0x70, 0x78, 0x80, and 0x90)
# stay stable within .idata. Lookup tables use the disjoint 0x500-0x610 range;
# no lookup table may overlap any IAT slot or import-by-name string. Emit-CallIat rebases target RVAs after section placement.
$idata = [byte[]]::new(0xC00)
# Keep eleven reviewed 20-byte IMAGE_IMPORT_DESCRIPTOR rows and the null terminator in a dedicated region.
# Each FirstThunk allocation includes its zero qword; IsWindow at 0x168 ends at 0x178, so the
# four-entry process-query group begins at 0x178 and ends at 0x1A0 before the Ws2_32 group.
# The lookup tables end at 0x658; descriptors start at 0x680; import names start at 0x800.
$descriptorBase = 0x680
$importDirectorySize = 0xF0
if (($descriptorBase + $importDirectorySize) -gt $idata.Length) { throw 'Import descriptor table exceeds .idata storage.' }
$importSets = @(
    [pscustomobject]@{ Descriptor = 0x00; Lookup = 0x500; Iat = 0x70; Dll = 'KERNEL32.dll'; Names = @('GetStdHandle', 'WriteFile', 'ExitProcess') },
    [pscustomobject]@{ Descriptor = 0x14; Lookup = 0x520; Iat = 0x90; Dll = 'USER32.dll'; Names = @('wsprintfA') },
    [pscustomobject]@{ Descriptor = 0x28; Lookup = 0x530; Iat = 0xA0; Dll = 'KERNEL32.dll'; Names = @('CreateFileA', 'GetFileSizeEx', 'ReadFile', 'CloseHandle', 'GetModuleHandleA', 'CreateThread', 'WaitForSingleObject', 'CreateMutexA', 'ReleaseMutex') },
    [pscustomobject]@{ Descriptor = 0x3C; Lookup = 0x580; Iat = 0xF0; Dll = 'USER32.dll'; Names = @('CreateWindowExA', 'ShowWindow', 'UpdateWindow', 'PeekMessageA', 'TranslateMessage', 'DispatchMessageA', 'DestroyWindow') },
    [pscustomobject]@{ Descriptor = 0x50; Lookup = 0x5C0; Iat = 0x130; Dll = 'D3D11.dll'; Names = @('D3D11CreateDeviceAndSwapChain') },
    [pscustomobject]@{ Descriptor = 0x64; Lookup = 0x5D0; Iat = 0x140; Dll = 'DXGI.dll'; Names = @('CreateDXGIFactory') },
    [pscustomobject]@{ Descriptor = 0x78; Lookup = 0x5E0; Iat = 0x150; Dll = 'KERNEL32.dll'; Names = @('QueryPerformanceCounter', 'QueryPerformanceFrequency') },
    [pscustomobject]@{ Descriptor = 0x8C; Lookup = 0x600; Iat = 0x168; Dll = 'USER32.dll'; Names = @('IsWindow') },
    [pscustomobject]@{ Descriptor = 0xA0; Lookup = 0x610; Iat = 0x178; Dll = 'KERNEL32.dll'; Names = @('GetCurrentProcess', 'GetProcessId', 'GetCurrentProcessId', 'IsProcessorFeaturePresent') },
    [pscustomobject]@{ Descriptor = 0xB4; Lookup = 0x650; Iat = 0x1A0; Dll = 'Ws2_32.dll'; Names = @('WSAGetLastError') },
    [pscustomobject]@{ Descriptor = 0xC8; Lookup = 0x660; Iat = 0x1B0; Dll = 'KERNEL32.dll'; Names = @('RtlCaptureContext','RtlLookupFunctionEntry','RtlVirtualUnwind') }
)
$apiNameRvas = @{}
$nameCursor = 0x800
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
Set-AsciiZ -Buffer $idata -Offset 0x27B -Value 'Ws2_32.dll'
foreach ($set in $importSets) {
    switch ($set.Dll) {
        'KERNEL32.dll' { $nameOffset = 0x250 }
        'USER32.dll' { $nameOffset = 0x25D }
        'D3D11.dll' { $nameOffset = 0x268 }
        'DXGI.dll' { $nameOffset = 0x272 }
        'Ws2_32.dll' { $nameOffset = 0x27B }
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
$script:StdLibIatOffsets = @{
    'GetStdHandle' = [UInt32]0x70; 'WriteFile' = [UInt32]0x78; 'ExitProcess' = [UInt32]0x80; 'wsprintfA' = [UInt32]0x90
    'CreateFileA' = [UInt32]0xA0; 'GetFileSizeEx' = [UInt32]0xA8; 'ReadFile' = [UInt32]0xB0; 'CloseHandle' = [UInt32]0xB8
    'GetModuleHandleA' = [UInt32]0xC0; 'CreateThread' = [UInt32]0xC8; 'WaitForSingleObject' = [UInt32]0xD0; 'CreateMutexA' = [UInt32]0xD8
    'ReleaseMutex' = [UInt32]0xE0; 'CreateWindowExA' = [UInt32]0xF0; 'ShowWindow' = [UInt32]0xF8; 'UpdateWindow' = [UInt32]0x100
    'PeekMessageA' = [UInt32]0x108; 'TranslateMessage' = [UInt32]0x110; 'DispatchMessageA' = [UInt32]0x118; 'DestroyWindow' = [UInt32]0x120
    'D3D11CreateDeviceAndSwapChain' = [UInt32]0x130; 'CreateDXGIFactory' = [UInt32]0x140
    'QueryPerformanceCounter' = [UInt32]0x150; 'QueryPerformanceFrequency' = [UInt32]0x158; 'IsWindow' = [UInt32]0x168
    'GetCurrentProcess' = [UInt32]0x178; 'GetProcessId' = [UInt32]0x180; 'GetCurrentProcessId' = [UInt32]0x188; 'IsProcessorFeaturePresent' = [UInt32]0x190
    'WSAGetLastError' = [UInt32]0x1A0; 'RtlCaptureContext' = [UInt32]0x1B0; 'RtlLookupFunctionEntry' = [UInt32]0x1B8; 'RtlVirtualUnwind' = [UInt32]0x1C0
}

# One DIR64 relocation patches the absolute image-base + entry-point pointer at the dynamic .rdata RVA.
$reloc = [byte[]]::new(0x200)
Set-U32 -Buffer $reloc -Offset 0 -Value $dataRva; Set-U32 -Buffer $reloc -Offset 4 -Value 12; Set-U16 -Buffer $reloc -Offset 8 -Value 0xA000; Set-U16 -Buffer $reloc -Offset 10 -Value 0
if ($idata.Length -gt $idataVirtualSpan) { throw 'Generated .idata section exceeds its reserved virtual span.' }
if ($nameCursor -gt $idata.Length) { throw 'Native import-by-name records exceed .idata storage.' }
$headersSize = 0x400
$pdataRawSize = Align-Up -Value $pdataBytes.Length -Alignment 0x200
$xdataRawSize = Align-Up -Value $xdataBytes.Length -Alignment 0x200
$textRawPointer = $headersSize
$dataRawPointer = $textRawPointer + $textRawSize
$idataRawPointer = $dataRawPointer + $dataRawSize
$relocRawPointer = $idataRawPointer + $idata.Length
$pdataRawPointer = $relocRawPointer + $reloc.Length
$xdataRawPointer = $pdataRawPointer + $pdataRawSize
$totalSize = $xdataRawPointer + $xdataRawSize
$image = [byte[]]::new($totalSize)
Set-Bytes -Buffer $image -Offset $textRawPointer -Bytes $codeBytes
Set-Bytes -Buffer $image -Offset $dataRawPointer -Bytes $dataBytes
Set-Bytes -Buffer $image -Offset $idataRawPointer -Bytes $idata
Set-Bytes -Buffer $image -Offset $relocRawPointer -Bytes $reloc
Set-Bytes -Buffer $image -Offset $pdataRawPointer -Bytes $pdataBytes
Set-Bytes -Buffer $image -Offset $xdataRawPointer -Bytes $xdataBytes

# DOS and PE headers.
$image[0] = 0x4D; $image[1] = 0x5A; Set-U32 -Buffer $image -Offset 0x3C -Value 0x80; Set-Ascii -Buffer $image -Offset 0x80 -Value "PE`0`0"
Set-U16 -Buffer $image -Offset 0x84 -Value 0x8664; Set-U16 -Buffer $image -Offset 0x86 -Value 6; Set-U32 -Buffer $image -Offset 0x88 -Value 0; Set-U32 -Buffer $image -Offset 0x8C -Value 0; Set-U32 -Buffer $image -Offset 0x90 -Value 0; Set-U16 -Buffer $image -Offset 0x94 -Value 240; Set-U16 -Buffer $image -Offset 0x96 -Value 0x0022
$opt = 0x98
Set-U16 -Buffer $image -Offset ($opt + 0) -Value 0x020B; $image[$opt + 2] = 1; $image[$opt + 3] = 0
Set-U32 -Buffer $image -Offset ($opt + 4) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($opt + 8) -Value ($dataRawSize + $idata.Length + $reloc.Length + $pdataRawSize + $xdataRawSize); Set-U32 -Buffer $image -Offset ($opt + 12) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 16) -Value $textRva; Set-U32 -Buffer $image -Offset ($opt + 20) -Value $textRva; Set-U64 -Buffer $image -Offset ($opt + 24) -Value ([UInt64]([Int64]0x140000000))
Set-U32 -Buffer $image -Offset ($opt + 32) -Value 0x1000; Set-U32 -Buffer $image -Offset ($opt + 36) -Value 0x200
Set-U16 -Buffer $image -Offset ($opt + 40) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 42) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 44) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 46) -Value 0; Set-U16 -Buffer $image -Offset ($opt + 48) -Value 6; Set-U16 -Buffer $image -Offset ($opt + 50) -Value 0
Set-U32 -Buffer $image -Offset ($opt + 52) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 56) -Value $sizeOfImage; Set-U32 -Buffer $image -Offset ($opt + 60) -Value $headersSize; Set-U32 -Buffer $image -Offset ($opt + 64) -Value 0
Set-U16 -Buffer $image -Offset ($opt + 68) -Value 3; Set-U16 -Buffer $image -Offset ($opt + 70) -Value 0x0140
Set-U64 -Buffer $image -Offset ($opt + 72) -Value ([UInt64]0x100000); Set-U64 -Buffer $image -Offset ($opt + 80) -Value ([UInt64]0x1000); Set-U64 -Buffer $image -Offset ($opt + 88) -Value ([UInt64]0x100000); Set-U64 -Buffer $image -Offset ($opt + 96) -Value ([UInt64]0x1000)
Set-U32 -Buffer $image -Offset ($opt + 104) -Value 0; Set-U32 -Buffer $image -Offset ($opt + 108) -Value 16
Set-U32 -Buffer $image -Offset ($opt + 120) -Value ([UInt32]([long]$idataRva + [long]$descriptorBase)); Set-U32 -Buffer $image -Offset ($opt + 124) -Value $importDirectorySize
Set-U32 -Buffer $image -Offset ($opt + 136) -Value $pdataRva; Set-U32 -Buffer $image -Offset ($opt + 140) -Value $pdataBytes.Length
Set-U32 -Buffer $image -Offset ($opt + 152) -Value $relocRva; Set-U32 -Buffer $image -Offset ($opt + 156) -Value 12
Set-U32 -Buffer $image -Offset ($opt + 208) -Value ([UInt32]([long]$idataRva + 0x70)); Set-U32 -Buffer $image -Offset ($opt + 212) -Value 0x160
$sectionText = 0x188
Set-Ascii -Buffer $image -Offset $sectionText -Value '.text'; Set-U32 -Buffer $image -Offset ($sectionText + 8) -Value $codeBytes.Length; Set-U32 -Buffer $image -Offset ($sectionText + 12) -Value $textRva; Set-U32 -Buffer $image -Offset ($sectionText + 16) -Value $textRawSize; Set-U32 -Buffer $image -Offset ($sectionText + 20) -Value $textRawPointer; Set-U32 -Buffer $image -Offset ($sectionText + 36) -Value 0x60000020
$sectionData = 0x1B0
Set-Ascii -Buffer $image -Offset $sectionData -Value '.rdata'; Set-U32 -Buffer $image -Offset ($sectionData + 8) -Value $dataBytes.Length; Set-U32 -Buffer $image -Offset ($sectionData + 12) -Value $dataRva; Set-U32 -Buffer $image -Offset ($sectionData + 16) -Value $dataRawSize; Set-U32 -Buffer $image -Offset ($sectionData + 20) -Value $dataRawPointer; Set-U32 -Buffer $image -Offset ($sectionData + 36) -Value 0x40000040
$sectionImport = 0x1D8
Set-Ascii -Buffer $image -Offset $sectionImport -Value '.idata'; Set-U32 -Buffer $image -Offset ($sectionImport + 8) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 12) -Value $idataRva; Set-U32 -Buffer $image -Offset ($sectionImport + 16) -Value $idata.Length; Set-U32 -Buffer $image -Offset ($sectionImport + 20) -Value $idataRawPointer; Set-U32 -Buffer $image -Offset ($sectionImport + 36) -Value ([UInt32]([Int64]3221225536))
$sectionReloc = 0x200
Set-Ascii -Buffer $image -Offset $sectionReloc -Value '.reloc'; Set-U32 -Buffer $image -Offset ($sectionReloc + 8) -Value 12; Set-U32 -Buffer $image -Offset ($sectionReloc + 12) -Value $relocRva; Set-U32 -Buffer $image -Offset ($sectionReloc + 16) -Value $reloc.Length; Set-U32 -Buffer $image -Offset ($sectionReloc + 20) -Value $relocRawPointer; Set-U32 -Buffer $image -Offset ($sectionReloc + 36) -Value 0x42000040
$sectionPdata = 0x228
Set-Ascii -Buffer $image -Offset $sectionPdata -Value '.pdata'; Set-U32 -Buffer $image -Offset ($sectionPdata + 8) -Value $pdataBytes.Length; Set-U32 -Buffer $image -Offset ($sectionPdata + 12) -Value $pdataRva; Set-U32 -Buffer $image -Offset ($sectionPdata + 16) -Value $pdataRawSize; Set-U32 -Buffer $image -Offset ($sectionPdata + 20) -Value $pdataRawPointer; Set-U32 -Buffer $image -Offset ($sectionPdata + 36) -Value 0x40000040
$sectionXdata = 0x250
Set-Ascii -Buffer $image -Offset $sectionXdata -Value '.xdata'; Set-U32 -Buffer $image -Offset ($sectionXdata + 8) -Value $xdataBytes.Length; Set-U32 -Buffer $image -Offset ($sectionXdata + 12) -Value $xdataRva; Set-U32 -Buffer $image -Offset ($sectionXdata + 16) -Value $xdataRawSize; Set-U32 -Buffer $image -Offset ($sectionXdata + 20) -Value $xdataRawPointer; Set-U32 -Buffer $image -Offset ($sectionXdata + 36) -Value 0x40000040
Test-ImageBasic -Image $image

$outputDirectory = [System.IO.Path]::GetDirectoryName($outputFullPath)
[System.IO.Directory]::CreateDirectory($outputDirectory) | Out-Null
$verifierPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\Tools\SharnouPEVerify.ps1'))
try {
    [System.IO.File]::WriteAllBytes($outputFullPath, $image)
    if (-not (Test-Path -LiteralPath $verifierPath -PathType Leaf)) { throw "PE verifier is missing: $verifierPath" }
    & $verifierPath -Path $outputFullPath
} catch {
    if (Test-Path -LiteralPath $outputFullPath) { Remove-Item -LiteralPath $outputFullPath -Force -ErrorAction SilentlyContinue }
    throw ("Linked image failed post-write validation: {0}" -f $_.Exception.Message)
}
$sha256 = (Get-FileHash -LiteralPath $outputFullPath -Algorithm SHA256).Hash
Write-Host "Created native x64 PE32+ executable: $outputFullPath"
Write-Host ("Link result: modules={0}, functions={1}, codeBytes={2}, dataBytes={3}" -f $script:Modules.Count, $script:Functions.Count, $codeBytes.Length, $dataBytes.Length)
Write-Host 'Sections: .text, .rdata, .idata, .reloc, .pdata, .xdata; imports: KERNEL32.dll, USER32.dll, D3D11.dll, DXGI.dll, and Ws2_32.dll'
Write-Host "SHA-256: $sha256"
Write-Warning 'Milestone 6 adds a native D3D11/DXGI solid-clear demo and runtime frame timing. Native rendering must be validated on an interactive Windows desktop. Shader/geometry rendering, device-loss recovery, resize handling, and persistent window/event loops remain unsupported.'
    }
} catch {
    $failureMessage = [string]$_.Exception.GetBaseException().Message
    if ([string]::IsNullOrWhiteSpace($failureMessage)) { $failureMessage = 'Compilation failed.' }
    $failureMessage = [System.Text.RegularExpressions.Regex]::Replace($failureMessage, '\s+', ' ').Trim()
    if (-not $script:CompilerOutputIsSource -and
        -not [string]::IsNullOrWhiteSpace($script:CompilerOutputPath) -and
        (Test-Path -LiteralPath $script:CompilerOutputPath -PathType Leaf)) {
        try { Remove-Item -LiteralPath $script:CompilerOutputPath -Force -ErrorAction Stop } catch {}
    }
    [Console]::Error.WriteLine(('Sharnou compiler error: {0}' -f $failureMessage))
    [Console]::Error.Flush()
    # Preserve the script API for callers that invoke the compiler with
    # PowerShell's call operator: they receive a catchable terminating error.
    # A standalone -File invocation owns the process and must return status 1.
    if ($script:CompilerWasCalledFromPowerShell) {
        throw [System.Exception]::new($failureMessage)
    }
    $host.SetShouldExit(1)
    exit 1
}
